# ---- Verification ------------------------------------------------------------

# One lrsim() scenario. scenario = "H1" or "H0". Encodes the futility rule:
#   H0 (nominal alpha): futility disabled (non-binding) via -6 bounds.
#   H1 (design power):  actual interim lower bounds, because the design's power
#                       assumes stopping there. Set h1_futility = FALSE only for
#                       an explicitly named no-futility power target.
run_lrsim <- function(spec, scenario = c("H1", "H0"), n_sim = 10000, seed = NULL,
                      h1_futility = TRUE) {
  scenario <- match.arg(scenario)
  suppressPackageStartupMessages(library(lrstat))
  n_sim <- getOption("gsd.n_sim_override", n_sim)
  k <- length(spec$events)
  fut <- if (k == 1) NA_real_
         else if (scenario == "H1" && h1_futility && !is.null(spec$z_lower) && !all(is.na(spec$z_lower)))
           spec$z_lower[seq_len(k - 1)]
         else rep(-6, k - 1)
  S <- if (is.null(spec$S)) 0 else c(0, spec$S)
  lam_c <- spec$lambdaC
  lam_e <- if (scenario == "H0") lam_c else lam_c * spec$hr
  ratio <- if (is.null(spec$ratio)) 1 else spec$ratio
  sim <- lrsim(kMax = k, criticalValues = spec$z_upper, futilityBounds = fut,
               allocation1 = ratio, allocation2 = 1,
               accrualTime = c(0, cumsum(spec$R)[-length(spec$R)]),
               accrualIntensity = spec$gamma * if (is.null(spec$prevalence)) 1 else spec$prevalence,
               n = round(sum(spec$gamma * spec$R) * if (is.null(spec$prevalence)) 1 else spec$prevalence),
               piecewiseSurvivalTime = S, lambda1 = lam_e, lambda2 = lam_c,
               gamma1 = spec$eta, gamma2 = spec$eta,
               plannedEvents = ceiling(spec$events), maxNumberOfIterations = n_sim,
               seed = if (is.null(seed)) if (scenario == "H1") 12345 else 67890 else seed)
  list(scenario = scenario, n_sim = n_sim, reject = sim$overview$overallReject,
       events = sim$overview$numberOfEvents, time = sim$overview$analysisTime)
}

# Pass/fail table against the fixed tolerances (power +/-2 pp, type I error
# +/-0.5 pp, events +/-5%, timing +/-1 month). spec$power and spec$times are
# the calculated values; sim_h1/sim_h0 come from run_lrsim().
verification_checks <- function(spec, sim_h1, sim_h0, label = "Design") {
  row <- function(metric, calc, sim, tol, unit)
    data.frame(hypothesis = label, metric = metric, calculated = calc, simulated = sim,
               tolerance = tol, unit = unit, pass = abs(sim - calc) <= tol)
  k <- length(spec$events)
  lab <- c(if (k > 1) paste0("IA", seq_len(k - 1)), "FA")
  out <- rbind(
    row("Power (H1)", 100 * spec$power, 100 * sim_h1$reject, 2, "pp"),
    row("Type I error (H0)", 100 * spec$alpha, 100 * sim_h0$reject, 0.5, "pp"),
    do.call(rbind, lapply(seq_len(k), function(i)
      row(paste("Events at", lab[i]), spec$events[i], sim_h1$events[i], 0.05 * spec$events[i], "events"))))
  if (!is.null(spec$times))
    out <- rbind(out, do.call(rbind, lapply(seq_len(k), function(i)
      row(paste("Timing", lab[i], "(mo)"), spec$times[i], sim_h1$time[i], 1, "months"))))
  out
}

# Writes gsd_verification_log.md and returns the `verification` JSON block.
write_verification <- function(checks, out_dir, design_label, n_sim, script = "gsd_verification.R") {
  f <- function(x) formatC(x, format = "f", digits = 2)
  lines <- c("# GSD Verification Log",
             sprintf("**Design**: %s", design_label), sprintf("**Date**: %s", Sys.Date()),
             sprintf("**Script**: %s", script), sprintf("**Simulations**: %s", format(n_sim, big.mark = ",")), "")
  for (h in unique(checks$hypothesis)) {
    c_h <- checks[checks$hypothesis == h, ]
    lines <- c(lines, sprintf("## %s", h), "",
               "| Metric | Calculated | Simulated | Criterion | Pass? |",
               "|--------|-----------|-----------|-----------|-------|",
               sprintf("| %s | %s | %s | \u00b1%s %s | %s |", c_h$metric, f(c_h$calculated), f(c_h$simulated),
                       c_h$tolerance, c_h$unit, ifelse(c_h$pass, "Y", "N")), "")
  }
  lines <- c(lines, sprintf("## Overall: %s", if (all(checks$pass)) "PASS" else "FAIL"))
  writeLines(lines, file.path(out_dir, "gsd_verification_log.md"), useBytes = TRUE)
  first <- checks[checks$hypothesis == checks$hypothesis[1], ]
  list(n_sim = n_sim, all_pass = all(checks$pass),
       # read by scripts/gsd_report_template.py (Appendix: Verification Summary)
       sim_h1 = list(power_sim = round(first$simulated[first$metric == "Power (H1)"], 2),
                     t1err_sim = round(first$simulated[first$metric == "Type I error (H0)"], 2),
                     pass = all(checks$pass)),
       checks = lapply(seq_len(nrow(checks)), function(i) as.list(checks[i, ])))
}
