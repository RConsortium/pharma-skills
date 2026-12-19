# gsd_lib.R: executable rules for the group-sequential-design skill.
#
# Source this file at the top of every gsd_design.R / gsd_verification.R /
# gsd_recalc.R. Each function enforces a rule that used to be prose: when a
# rule is broken it stops with a message naming the fix. Do not copy these
# functions into the design script, and do not work around an error. Fix the
# input the message names.
#
#   source(file.path(skill_dir, "scripts", "gsd_lib.R"))
#
# Tested by tests/test_gsd_lib.R.

suppressPackageStartupMessages(library(gsDesign))
if (packageVersion("gsDesign") < "4.0.0")
  stop("gsDesign >= 4.0 is required (install.packages('gsDesign')).", call. = FALSE)

gsd_stop <- function(...) stop(paste0(...), call. = FALSE)

# ---- Conversions -------------------------------------------------------------

hazard_from_median <- function(median_months) log(2) / median_months
dropout_hazard     <- function(annual_rate) -log(1 - annual_rate) / 12

# Drift per unit of information (events) for a log-rank test at allocation
# ratio r (experimental:control). For r = 1 this is log(hr0/hr)/2.
drift <- function(hr, hr0 = 1, ratio = 1) log(hr0 / hr) * sqrt(ratio) / (1 + ratio)

# HR at a Z boundary for an event-driven design (any ratio, NI margin hr0).
hr_at_bound <- function(z, events, hr0 = 1, ratio = 1)
  hr0 * exp(-z * (1 + ratio) / sqrt(ratio * events))

# ---- Enrollment --------------------------------------------------------------

# N is a top-level design parameter and must be achievable with the ramp.
# Fixes every period but the last; the last period runs K whole months.
enrollment_for_N <- function(N_target, gamma, R_prefix = numeric(0)) {
  if (length(R_prefix) != length(gamma) - 1)
    gsd_stop("enrollment_for_N: give durations for every period except the last ",
             "(length(R_prefix) must be length(gamma) - 1).")
  fixed <- sum(gamma[-length(gamma)] * R_prefix)
  K <- max(1, ceiling((N_target - fixed) / gamma[length(gamma)]))
  R <- c(R_prefix, K)
  list(R = R, N = sum(gamma * R), K = K, enroll_end = sum(R))
}

# N grid for a sensitivity table: every N is achievable with the ramp.
N_grid <- function(gamma, R_prefix, K_values) {
  do.call(rbind, lapply(K_values, function(K) {
    R <- c(R_prefix, K)
    data.frame(K = K, N = sum(gamma * R), enroll_end = sum(R))
  }))
}

# ---- Events ------------------------------------------------------------------

# Required events (Schoenfeld). Use this, not nSurv(), for multi-population
# designs and for piecewise control hazards with a constant HR.
schoenfeld_events <- function(alpha, power, hr, hr0 = 1, ratio = 1) {
  if (!(alpha > 0 && alpha < 0.5)) gsd_stop("schoenfeld_events: alpha must be in (0, 0.5).")
  if (!(power > 0.5 && power < 1)) gsd_stop("schoenfeld_events: power must be in (0.5, 1).")
  if (!(hr < hr0)) gsd_stop("schoenfeld_events: hr must be below hr0 (superiority direction).")
  ceiling((qnorm(1 - alpha) + qnorm(power))^2 / drift(hr, hr0, ratio)^2)
}

# Group sequential inflation n.I[k]/n.fix for a sizing design that uses the
# planned spending, timing and futility settings.
gs_inflation <- function(k, timing = NULL, alpha = 0.025, beta = 0.1,
                         sfu = sfLDOF, sfupar = NULL, test.type = 1,
                         sfl = sfHSD, sflpar = -2) {
  if (k == 1) return(1)
  if (is.null(timing)) timing <- seq_len(k - 1) / k
  d <- gsDesign(k = k, test.type = test.type, alpha = alpha, beta = beta,
                timing = timing, sfu = sfu, sfupar = sfupar, sfl = sfl, sflpar = sflpar)
  d$n.I[k] / d$n.fix
}

# P(event by follow-up f) under a piecewise exponential hazard with dropout as
# a competing risk (dropouts are not events).
.event_cdf <- function(f, lambda, S, eta) {
  if (f <= 0) return(0)
  breaks <- c(0, S, Inf)
  p <- 0; surv <- 1
  for (j in seq_along(lambda)) {
    lo <- breaks[j]; hi <- min(f, breaks[j + 1])
    if (lo >= f) break
    h <- lambda[j] + eta
    p <- p + surv * lambda[j] / h * (1 - exp(-h * (hi - lo)))
    surv <- surv * exp(-h * (hi - lo))
  }
  p
}

.check_hazards <- function(lambdaC, S, gamma, R, eta) {
  if (length(gamma) != length(R)) gsd_stop("gamma and R must have the same length.")
  if (any(!is.finite(R))) gsd_stop("R must be finite: fix N first (enrollment_for_N), then compute events.")
  if (eta < 0) gsd_stop("eta is a monthly hazard >= 0; use dropout_hazard(annual_rate).")
  if (length(lambdaC) > 1 && length(S) != length(lambdaC) - 1)
    gsd_stop("piecewise lambdaC needs length(S) == length(lambdaC) - 1 breakpoints.")
}

# Expected events at calendar time T_cal (works during enrollment, unlike
# nSurv()). prevalence scales enrollment for a nested subgroup.
expected_events <- function(T_cal, lambdaC, hr, eta, gamma, R, ratio = 1,
                            S = NULL, prevalence = 1, n_quad = 200) {
  .check_hazards(lambdaC, S, gamma, R, eta)
  starts <- c(0, cumsum(R)[-length(R)]); ends <- cumsum(R)
  pe <- ratio / (1 + ratio); pc <- 1 / (1 + ratio)
  total <- 0
  for (i in seq_along(gamma)) {
    s0 <- starts[i]; s1 <- min(ends[i], T_cal)
    if (s0 >= T_cal) next
    rate <- gamma[i] * prevalence
    if (length(lambdaC) == 1) {        # closed form
      for (arm in list(c(lambdaC, pc), c(lambdaC * hr, pe))) {
        lam <- arm[1]; h <- lam + eta
        int <- (s1 - s0) - (exp(-h * (T_cal - s1)) - exp(-h * (T_cal - s0))) / h
        total <- total + rate * arm[2] * lam / h * int
      }
    } else {                           # midpoint quadrature, exact per piece
      dt <- (s1 - s0) / n_quad
      for (q in seq_len(n_quad)) {
        f <- T_cal - (s0 + (q - 0.5) * dt)
        total <- total + rate * dt *
          (pc * .event_cdf(f, lambdaC, S, eta) + pe * .event_cdf(f, lambdaC * hr, S, eta))
      }
    }
  }
  total
}

# Run-time triggers: expected events (ceiling) at each planned calendar time.
# Use after resolve_analysis_times(): when a constraint other than events is
# binding, the trigger is the event count at the later time, not the target.
events_at <- function(times, lambdaC, hr, eta, gamma, R, ratio = 1, S = NULL, prevalence = 1)
  ceiling(vapply(times, expected_events, numeric(1), lambdaC = lambdaC, hr = hr, eta = eta,
                 gamma = gamma, R = R, ratio = ratio, S = S, prevalence = prevalence))

# Asymptotic maximum events from the enrolled patients (infinite follow-up).
max_events <- function(lambdaC, hr, eta, gamma, R, ratio = 1, S = NULL, prevalence = 1)
  expected_events(sum(R) + 1e4, lambdaC, hr, eta, gamma, R, ratio, S, prevalence, n_quad = 20)

# Calendar time when target events accrue. Stops if N cannot supply them.
find_event_time <- function(target, lambdaC, hr, eta, gamma, R, ratio = 1,
                            S = NULL, prevalence = 1, horizon = 240) {
  ev <- function(t) expected_events(t, lambdaC, hr, eta, gamma, R, ratio, S, prevalence)
  cap <- ev(sum(R) + horizon)
  if (target > 0.95 * cap)
    gsd_stop(sprintf(paste0("find_event_time: %d events requested but %s patients ",
      "yield at most ~%.0f within %d months of enrollment end. Increase N, extend ",
      "follow-up, or lower the event target."), ceiling(target),
      format(round(sum(gamma * R) * prevalence)), cap, horizon))
  uniroot(function(t) ev(t) - target, c(1e-6, sum(R) + horizon), tol = 1e-4)$root
}

# Per-patient event probability at analysis_time (patients enrolled by then).
event_prob <- function(analysis_time, lambdaC, hr, eta, gamma, R, ratio = 1, S = NULL) {
  starts <- c(0, cumsum(R)[-length(R)])
  enrolled <- sum(gamma * pmax(0, pmin(R, analysis_time - starts)))
  if (enrolled == 0) return(0)
  expected_events(analysis_time, lambdaC, hr, eta, gamma, R, ratio, S) / enrolled
}

# N from required events in a nested population (do not use gsSurv/nSurv here:
# they size the subgroup as if it were the whole trial).
n_from_events <- function(events, analysis_time, lambdaC, hr, eta, gamma, R,
                          prevalence = 1, ratio = 1, S = NULL) {
  p <- event_prob(analysis_time, lambdaC, hr, eta, gamma, R, ratio, S)
  N_sub <- ceiling(events / p)
  list(event_prob = p, N_sub = N_sub, N_total = ceiling(N_sub / prevalence))
}

# Rough starting N (Phase A heuristic, not a hard minimum).
# hypotheses: list of list(name, events, lambdaC, hr, eta, prevalence).
estimate_min_N <- function(hypotheses, ratio = 1, median_followup) {
  rows <- lapply(hypotheses, function(h) {
    lam <- h$lambdaC / (1 + ratio) + h$lambdaC * h$hr * ratio / (1 + ratio)
    p <- lam / (lam + h$eta) * (1 - exp(-(lam + h$eta) * median_followup))
    data.frame(name = h$name, events = h$events, event_prob = round(p, 3),
               prevalence = h$prevalence, N_min = ceiling(h$events / p / h$prevalence))
  })
  d <- do.call(rbind, rows)
  list(N_min = max(d$N_min), bottleneck = d$name[which.max(d$N_min)], details = d)
}

# Minimum IF for the triggering endpoint so the IA falls after enrollment ends.
min_if_past_enrollment <- function(lambdaC, hr, eta, gamma, R, ratio = 1,
                                   total_events_at_ref, S = NULL) {
  e <- expected_events(sum(R), lambdaC, hr, eta, gamma, R, ratio, S)
  min(ceiling(e) / total_events_at_ref, 1)
}

# gsSurv() at a fixed enrollment (N-first): R is used as given. Wraps the
# T = NULL / minfup = NULL rule so gsSurv cannot re-solve the last period.
gssurv_fixed_N <- function(..., gamma, R) {
  dots <- list(...)
  if (!is.null(dots$T) || !is.null(dots$minfup))
    gsd_stop("gssurv_fixed_N: do not pass T or minfup; they make gsSurv re-solve R ",
             "and overwrite the fixed N.")
  if (any(abs(R - round(R)) > 1e-9))
    gsd_stop("gssurv_fixed_N: R must be whole months; use enrollment_for_N().")
  do.call(gsSurv, c(dots, list(gamma = gamma, R = R, T = NULL, minfup = NULL)))
}

# ---- Boundaries --------------------------------------------------------------

# Total power of a design object. gsDesign/gsProbability store per-look
# (incremental) crossing probabilities: sum them. gsDesign2 gs_power_*()
# tables store CUMULATIVE probability per row: take the last upper row.
total_power <- function(x, theta_col = 2) {
  if (inherits(x, c("gsDesign", "gsProbability"))) return(sum(x$upper$prob[, theta_col]))
  if (is.data.frame(x) && all(c("bound", "probability") %in% names(x))) {
    up <- x$probability[x$bound == "upper"]
    return(up[length(up)])
  }
  if (is.list(x) && !is.null(x$bound) && is.data.frame(x$bound)) return(total_power(x$bound))
  gsd_stop("total_power: unsupported object of class ", paste(class(x), collapse = "/"), ".")
}

# Boundaries + power for one hypothesis at known event counts.
#   k = 1  -> fixed-sample boundary (gsDesign(k=1) is not valid)
#   test.type 1 = efficacy only; 4 = non-binding futility (needs beta);
#   3 = binding futility (needs beta).
# Gated step-down hypotheses (initial alpha 0) are computed at full alpha.
gs_bounds <- function(events, alpha, hr, hr0 = 1, ratio = 1,
                      sfu = sfLDOF, sfupar = NULL, test.type = 1,
                      beta = NULL, sfl = sfHSD, sflpar = -2) {
  if (!(alpha > 0))
    gsd_stop("gs_bounds: alpha must be > 0. For a gated step-down hypothesis with ",
             "initial alpha 0, compute boundaries at full alpha (e.g. 0.025).")
  if (any(diff(events) <= 0)) gsd_stop("gs_bounds: events must be strictly increasing.")
  th <- drift(hr, hr0, ratio)
  k <- length(events)
  if (k == 1) {
    z <- qnorm(1 - alpha)
    return(list(k = 1, events = events, z = z, z_lower = NA_real_, p = alpha,
                hr = hr_at_bound(z, events, hr0, ratio), hr_lower = NA_real_,
                power = pnorm(th * sqrt(events) - z), power_no_futility = pnorm(th * sqrt(events) - z),
                cum_alpha = alpha, cum_power = pnorm(th * sqrt(events) - z), design = NULL))
  }
  if (test.type %in% c(3, 4) && is.null(beta))
    gsd_stop("gs_bounds: test.type ", test.type, " needs beta; without beta and the ",
             "planned delta the futility bound collapses onto the efficacy bound.")
  args <- list(k = k, test.type = test.type, alpha = alpha, sfu = sfu, sfupar = sfupar,
               n.I = events, maxn.IPlan = events[k], delta = th)
  if (test.type != 1) args <- c(args, list(beta = beta, sfl = sfl, sflpar = sflpar))
  d <- do.call(gsDesign, args)
  z <- d$upper$bound
  lower <- if (test.type == 1) rep(-20, k) else d$lower$bound
  p_h1 <- gsProbability(k = k, theta = th, n.I = events, a = lower, b = z)
  p_nf <- gsProbability(k = k, theta = th, n.I = events, a = rep(-20, k), b = z)
  spend <- if (is.null(sfupar)) sfu(alpha, events / events[k])$spend
           else sfu(alpha, events / events[k], sfupar)$spend
  list(k = k, events = events, z = z,
       z_lower = if (test.type == 1) rep(NA_real_, k) else d$lower$bound,
       p = pnorm(-z), hr = hr_at_bound(z, events, hr0, ratio),
       hr_lower = if (test.type == 1) rep(NA_real_, k) else hr_at_bound(d$lower$bound, events, hr0, ratio),
       power = total_power(p_h1, 1), power_no_futility = total_power(p_nf, 1),
       cum_alpha = spend,                               # nominal spend, not futility-adjusted
       cum_power = cumsum(p_h1$upper$prob[, 1]), design = d)
}

# HR boundaries for a gsSurv() design: parse gsBoundSummary (not a function
# of Z and events alone for gsSurv objects).
hr_bounds_gssurv <- function(x) {
  tab <- as.data.frame(gsBoundSummary(x, deltaname = "HR", logdelta = TRUE, Nname = "Events"))
  names(tab) <- trimws(names(tab))
  rows <- grepl("HR at bound", tab$Value)
  list(efficacy = as.numeric(as.character(tab$Efficacy[rows])),
       futility = if ("Futility" %in% names(tab)) as.numeric(as.character(tab$Futility[rows])) else NULL)
}

# A gsSurv() design in the same shape as gs_bounds() output.
bounds_from_gssurv <- function(x) {
  hb <- hr_bounds_gssurv(x)
  fut <- x$test.type %in% c(3, 4)
  list(k = x$k, events = ceiling(x$n.I), z = x$upper$bound,
       z_lower = if (fut) x$lower$bound else rep(NA_real_, x$k),
       p = pnorm(-x$upper$bound), hr = hb$efficacy,
       hr_lower = if (fut) hb$futility else rep(NA_real_, x$k),
       power = total_power(x), cum_alpha = x$upper$sf(x$alpha, x$timing, x$upper$param)$spend,
       cum_power = cumsum(x$upper$prob[, 2]), design = x)
}

# Per-endpoint fields read by scripts/gsd_report_template.py, from a
# gs_bounds() / bounds_from_gssurv() result. prefix = "os", "pfs" or "dfs".
report_fields <- function(prefix, b, alpha) {
  f <- list(z_upper = b$z, z_lower = b$z_lower, p_upper = b$p, hr_upper = b$hr,
            hr_lower = b$hr_lower, info_frac = b$events / b$events[length(b$events)],
            cum_power = b$cum_power, cum_alpha = b$cum_alpha, power = b$power, alpha = alpha,
            events = b$events)
  f <- lapply(f, function(v) if (all(is.na(v))) NULL else v)
  f <- f[!vapply(f, is.null, logical(1))]
  setNames(f, paste0(prefix, "_", names(f)))
}

# ---- Multiplicity ------------------------------------------------------------

# Validates initial alpha and the transition matrix. Stops on:
#   - alpha that does not sum to total_alpha
#   - negative weights, nonzero diagonal, row sums > 1
#   - Rule 3 (step-down): alpha routed to a hypothesis that must already be
#     rejected for the sender to be testable (gate_prereqs).
validate_multiplicity <- function(alpha_initial, tm, total_alpha = 0.025,
                                  gate_prereqs = NULL) {
  h <- names(alpha_initial)
  if (is.null(h)) gsd_stop("validate_multiplicity: alpha_initial must be a named vector.")
  if (is.null(rownames(tm))) rownames(tm) <- colnames(tm) <- h
  if (!identical(rownames(tm), h) || !identical(colnames(tm), h))
    gsd_stop("validate_multiplicity: tm dimnames must match names(alpha_initial).")
  if (abs(sum(alpha_initial) - total_alpha) > 1e-10)
    gsd_stop(sprintf("Initial alpha sums to %.6g, not the total %.6g. Ask the user to correct the split.",
                     sum(alpha_initial), total_alpha))
  if (any(tm < 0)) gsd_stop("Transition weights must be >= 0.")
  if (any(diag(tm) != 0)) gsd_stop("Transition matrix diagonal must be 0.")
  if (any(rowSums(tm) > 1 + 1e-10)) gsd_stop("Transition matrix rows must sum to <= 1: ",
                                              paste(h[rowSums(tm) > 1 + 1e-10], collapse = ", "))
  bad <- character(0)
  for (from in names(gate_prereqs)) for (to in gate_prereqs[[from]])
    if (tm[from, to] > 0)
      bad <- c(bad, sprintf("  %s -> %s (weight %.3f): %s must already be rejected for %s to be testable",
                            from, to, tm[from, to], to, from))
  if (length(bad))
    gsd_stop("Transition matrix Rule 3 violations:\n", paste(bad, collapse = "\n"),
             "\nFix: route this alpha to an eligible recipient instead.")
  invisible(TRUE)
}

# Multiplicity diagram with the actual initial alpha on each node.
plot_multiplicity <- function(alpha_initial, tm, path, hyp_names = names(alpha_initial),
                              layout = NULL, width = NULL, height = NULL) {
  suppressPackageStartupMessages(library(graphicalMCP))
  validate_multiplicity(alpha_initial, tm, sum(alpha_initial))
  g <- graph_create(hypotheses = unname(alpha_initial), transitions = unname(tm),
                    hyp_names = hyp_names)
  n <- length(alpha_initial)
  if (is.null(width))  width  <- c(8, 8, 7, 10)[min(n, 4)] + 2 * (n >= 6)
  if (is.null(height)) height <- c(4, 4, 5, 8)[min(n, 4)] + 1 * (n >= 6)
  labels <- paste0(hyp_names, "\n", format(unname(alpha_initial), scientific = FALSE, drop0trailing = TRUE))
  png(path, width = width, height = height, units = "in", res = 300)
  on.exit(dev.off())
  args <- list(g, vertex.size = 40, vertex.label = labels, vertex.label.cex = 1.2,
               edge.label.cex = 1.1, edge.arrow.size = 1.2, eps = 0.001, precision = 4)
  if (!is.null(layout)) args$layout <- layout
  do.call(plot, args)
  invisible(path)
}

# ---- Timing ------------------------------------------------------------------

# Planned calendar time of each analysis = latest of its constraints.
# event_times: time each analysis' trigger reaches its event target.
# power_times: optional time a non-triggering endpoint reaches its power target.
resolve_analysis_times <- function(event_times, enroll_end, min_followup, min_gap,
                                   power_times = NULL) {
  k <- length(event_times)
  if (is.null(power_times)) power_times <- rep(NA_real_, k)
  out <- data.frame(analysis = seq_len(k), event_time = event_times,
                    time = NA_real_, binding = NA_character_)
  prev <- -Inf
  for (i in seq_len(k)) {
    cands <- c(events = event_times[i],
               `min follow-up` = if (i == 1 && !is.null(min_followup)) enroll_end + min_followup else -Inf,
               `min gap` = if (i > 1 && !is.null(min_gap)) prev + min_gap else -Inf,
               `co-primary power` = if (is.na(power_times[i])) -Inf else power_times[i])
    out$time[i] <- max(cands)
    out$binding[i] <- names(cands)[which.max(cands)]
    prev <- out$time[i]
  }
  out
}

# Post-design timing checks. Returns the `timing_checks` object for
# gsd_results.json; any failed check must be shown to the user with options
# (post_design.md) before verification.
check_timing <- function(times, enroll_end, min_followup = NULL, min_gap = NULL,
                         labels = NULL, late_ia_gap = 9) {
  k <- length(times)
  if (is.null(labels)) labels <- c(if (k > 1) paste0("IA", seq_len(k - 1)), "FA")
  pairs <- if (k > 1) lapply(2:k, function(i) {
    g <- times[i] - times[i - 1]
    list(pair = paste0(labels[i - 1], "-", labels[i]), gap = round(g, 2),
         met = is.null(min_gap) || g >= min_gap - 1e-9, operational_overlap = g < 6)
  }) else list()
  fu <- if (k > 1) times[1] - enroll_end else NA_real_
  ia_during_enrollment <- k > 1 && any(times[-k] < enroll_end)
  out <- list(
    min_followup_required = min_followup,
    min_followup_actual = round(fu, 2),
    min_followup_met = k == 1 || is.null(min_followup) || fu >= min_followup - 1e-9,
    min_gap_required = min_gap,
    min_gap_pairs = pairs,
    ia_during_enrollment = ia_during_enrollment,
    late_first_ia = k > 1 && !is.na(fu) && fu > late_ia_gap
  )
  out$all_constraints_met <- out$min_followup_met &&
    all(vapply(pairs, `[[`, logical(1), "met")) && !ia_during_enrollment
  out$violations_flagged <- !out$all_constraints_met
  out
}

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
               sprintf("| %s | %s | %s | ±%s %s | %s |", c_h$metric, f(c_h$calculated), f(c_h$simulated),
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

# ---- Run-stage recalculation (database lock) ---------------------------------

# Boundaries at observed event counts. Interims spend at d_k / D_plan; the
# final analysis (final = TRUE) sits at t = 1 and spends all remaining alpha.
# Correlations come from observed counts. Efficacy only (non-binding futility
# leaves efficacy bounds unchanged); binding futility is refused.
lock_boundaries <- function(planned, observed, alpha = 0.025, sfu = sfLDOF,
                            sfupar = NULL, final = FALSE, hr0 = 1, ratio = 1,
                            binding_futility = FALSE) {
  K <- length(planned); m <- length(observed)
  if (binding_futility)
    gsd_stop("lock_boundaries: with binding futility the lower bounds enter the crossing ",
             "probabilities; this procedure is not exact. Involve the trial statistician.")
  if (m > K) gsd_stop("lock_boundaries: more observed looks than planned analyses.")
  if (any(diff(observed) <= 0)) gsd_stop("lock_boundaries: observed counts must be strictly increasing.")
  if (final && m != K) gsd_stop("lock_boundaries: final = TRUE needs an observed count for every analysis.")
  D_plan <- planned[K]
  t_int <- observed[seq_len(if (final) m - 1 else m)] / D_plan
  if (any(t_int >= 1))
    gsd_stop("lock_boundaries: an interim reached IF >= 1 against the planned final target; ",
             "the spending function is exhausted and no alpha remains. Stop and involve the statistician.")
  spend_fun <- function(t) if (is.null(sfupar)) sfu(alpha, t)$spend else sfu(alpha, t, sfupar)$spend
  if (final) {
    cum <- spend_fun(t_int)
    d <- gsDesign(k = K, test.type = 1, alpha = alpha, sfu = sfPoints,
                  sfupar = c(cum / alpha, 1), n.I = observed, maxn.IPlan = observed[K])
    n_used <- observed; t_used <- c(t_int, 1)
  } else {
    n_used <- c(observed, planned[(m + 1):K][seq_len(K - m)])
    if (m < K && any(diff(n_used) <= 0))
      gsd_stop("lock_boundaries: observed interim count exceeds a later planned look; ",
               "re-plan the future event targets so counts are strictly increasing.")
    d <- gsDesign(k = K, test.type = 1, alpha = alpha, sfu = sfu, sfupar = sfupar,
                  n.I = n_used, maxn.IPlan = D_plan)
    t_used <- n_used / D_plan
  }
  z <- d$upper$bound
  cross <- gsProbability(k = K, theta = 0, n.I = n_used, a = rep(-Inf, K), b = z)$upper$prob[, 1]
  cum_spend <- c(spend_fun(t_used[seq_len(K - 1)]), if (final) alpha else spend_fun(1))
  if (any(abs(cumsum(cross) - cum_spend) > 1e-6))
    gsd_stop("lock_boundaries: H0 crossing probabilities do not match the spending; debug before release.")
  looks <- seq_len(m)
  data.frame(analysis = c(if (K > 1) paste0("IA", seq_len(K - 1)), "FA")[looks],
             events_planned = planned[looks], events_observed = observed,
             info_fraction = round(t_used[looks], 4), cum_alpha = cum_spend[looks],
             z = z[looks], hr = hr_at_bound(z[looks], observed, hr0, ratio),
             total_spend_check = sum(cross))
}

# ---- Results -----------------------------------------------------------------

# Planned-vs-actual table in the analysis_time.md output format.
format_lock_table <- function(tab) {
  c("| Analysis | Events (planned) | Events (observed) | IF | Alpha spent (cum.) | Z boundary | HR boundary |",
    "|----------|-----------------|-------------------|----|--------------------|------------|-------------|",
    sprintf("| %s | %d | %d | %.2f | %.5f | %.3f | %.3f |", tab$analysis, as.integer(tab$events_planned),
            as.integer(tab$events_observed), tab$info_fraction, tab$cum_alpha, tab$z, tab$hr))
}

# ---- Results -----------------------------------------------------------------

# Keys every gsd_results.json must carry so the report reads them instead of
# hardcoding. Only feasible_range may be NULL (user gave no range); for a
# design without interims pass min_followup = 0 and min_gap = 0.
GSD_REQUIRED_KEYS <- c("disease_setting", "endpoints", "total_N", "min_followup", "min_gap",
                       "feasible_range", "power_target", "n_sim", "timing_checks")

write_results <- function(results, out_dir) {
  missing <- setdiff(GSD_REQUIRED_KEYS, names(results))
  if (length(missing))
    gsd_stop("write_results: gsd_results.json is missing required keys: ",
             paste(missing, collapse = ", "), ". Add them (feasible_range = NULL if the user gave none).")
  nulls <- setdiff(names(results)[vapply(results, function(v) is.null(v) || all(is.na(v)), logical(1))],
                   "feasible_range")
  nulls <- intersect(nulls, GSD_REQUIRED_KEYS)
  if (length(nulls))
    gsd_stop("write_results: required keys are null: ", paste(nulls, collapse = ", "),
             ". Use 0 for min_followup/min_gap when the design has no interim.")
  results <- lapply(results, function(v) if (is.null(v)) NA else v)
  jsonlite::write_json(results, file.path(out_dir, "gsd_results.json"),
                       pretty = TRUE, auto_unbox = TRUE, digits = NA, null = "null", na = "null")
  invisible(file.path(out_dir, "gsd_results.json"))
}

# Merge a block (e.g. verification) into an existing gsd_results.json.
update_results <- function(out_dir, ...) {
  p <- file.path(out_dir, "gsd_results.json")
  r <- jsonlite::read_json(p)
  r[names(list(...))] <- list(...)
  jsonlite::write_json(r, p, pretty = TRUE, auto_unbox = TRUE, digits = NA, null = "null", na = "null")
  invisible(p)
}
