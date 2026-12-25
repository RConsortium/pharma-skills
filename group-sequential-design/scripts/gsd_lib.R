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
# zn2hr uses the ordering of hr1 and hr0 to set the favorable direction.
hr_at_bound <- function(z, events, hr0 = 1, ratio = 1)
  gsDesign::zn2hr(z, events, ratio = ratio, hr0 = hr0, hr1 = hr0 / 2)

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
  if (!.finite_scalar(ratio) || ratio <= 0) gsd_stop("ratio must be positive and finite.")
  ceiling(gsDesign::nEvents(hr = hr, alpha = alpha, beta = 1 - power,
                            ratio = ratio, sided = 1, hr0 = hr0))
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

.finite_scalar <- function(x) is.numeric(x) && length(x) == 1 && is.finite(x)

.check_prevalence <- function(p) {
  if (!.finite_scalar(p) || p <= 0 || p > 1) gsd_stop("prevalence must be in (0, 1].")
}

.check_hazards <- function(lambdaC, S, gamma, R, eta) {
  if (length(gamma) != length(R)) gsd_stop("gamma and R must have the same length.")
  if (!is.numeric(lambdaC) || !length(lambdaC) || any(!is.finite(lambdaC)) || any(lambdaC < 0))
    gsd_stop("lambdaC must contain finite nonnegative hazards.")
  if (!is.numeric(gamma) || !length(gamma) || any(!is.finite(gamma)) || any(gamma < 0))
    gsd_stop("gamma must contain finite nonnegative enrollment rates.")
  if (!is.numeric(R) || any(!is.finite(R)) || any(R < 0) || sum(R) <= 0)
    gsd_stop("R must be finite and nonnegative with positive duration: fix N first (enrollment_for_N), then compute events.")
  if (!.finite_scalar(eta) || eta < 0) gsd_stop("eta is a monthly hazard >= 0; use dropout_hazard(annual_rate).")
  if (length(S) != length(lambdaC) - 1 || (length(S) && !is.numeric(S)))
    gsd_stop("piecewise lambdaC needs length(S) == length(lambdaC) - 1 breakpoints.")
}

# The skill takes absolute hazard breakpoints. eEvents takes interval lengths.
.event_counts <- function(T_cal, lambdaC, hr, eta, gamma, R, ratio, S, prevalence) {
  .check_hazards(lambdaC, S, gamma, R, eta)
  if (!.finite_scalar(ratio) || ratio <= 0) gsd_stop("ratio must be positive and finite.")
  if (!.finite_scalar(hr) || hr <= 0) gsd_stop("hr must be a positive finite scalar.")
  .check_prevalence(prevalence)
  if (!.finite_scalar(T_cal) || T_cal < 0) gsd_stop("Calendar time must be finite and nonnegative.")
  durations <- if (length(S)) diff(c(0, S)) else NULL
  if (any(!is.finite(durations)) || any(durations <= 0))
    gsd_stop("Hazard breakpoints must be finite, positive and increasing.")
  if (T_cal == 0) return(c(events = 0, enrolled = 0))
  arm <- function(lambda, fraction) {
    x <- gsDesign::eEvents(lambda = lambda, eta = eta, gamma = gamma * prevalence * fraction,
                           R = R, S = durations, T = T_cal, minfup = 0)
    c(events = sum(x$d), enrolled = sum(x$n))
  }
  arm(lambdaC, 1 / (1 + ratio)) + arm(lambdaC * hr, ratio / (1 + ratio))
}

# n_quad remains accepted for scripts written before analytical integration.
expected_events <- function(T_cal, lambdaC, hr, eta, gamma, R, ratio = 1,
                            S = NULL, prevalence = 1, n_quad = 200) {
  .event_counts(T_cal, lambdaC, hr, eta, gamma, R, ratio, S, prevalence)[["events"]]
}

# Run-time triggers: expected events (ceiling) at each planned calendar time.
# Use after resolve_analysis_times(): when a constraint other than events is
# binding, the trigger is the event count at the later time, not the target.
events_at <- function(times, lambdaC, hr, eta, gamma, R, ratio = 1, S = NULL, prevalence = 1)
  ceiling(vapply(times, expected_events, numeric(1), lambdaC = lambdaC, hr = hr, eta = eta,
                 gamma = gamma, R = R, ratio = ratio, S = S, prevalence = prevalence))

# Retain the long-horizon estimate for existing scripts.
max_events <- function(lambdaC, hr, eta, gamma, R, ratio = 1, S = NULL, prevalence = 1)
  expected_events(sum(R) + 1e4, lambdaC, hr, eta, gamma, R, ratio, S, prevalence)

# Calendar time when target events accrue. Stops if N cannot supply them.
find_event_time <- function(target, lambdaC, hr, eta, gamma, R, ratio = 1,
                            S = NULL, prevalence = 1, horizon = 240) {
  if (!is.numeric(target) || length(target) != 1 || !is.finite(target) || target <= 0)
    gsd_stop("find_event_time: target must be a positive finite event count.")
  if (!is.numeric(horizon) || length(horizon) != 1 || !is.finite(horizon) || horizon < 0)
    gsd_stop("find_event_time: horizon must be finite and nonnegative.")
  ev <- function(t) expected_events(t, lambdaC, hr, eta, gamma, R, ratio, S, prevalence)
  end <- sum(R) + horizon
  cap <- ev(end)
  tol <- 32 * .Machine$double.eps * max(target, cap)
  if (target > cap + tol)
    gsd_stop(sprintf(paste0("find_event_time: %g events requested but %s patients ",
      "yield at most ~%.8g within %g months of enrollment end. Increase N, extend ",
      "follow-up, or lower the event target."), target,
      format(round(sum(gamma * R) * prevalence)), cap, horizon))
  # Finite hazards leave positive survival at every finite date, even when
  # floating point arithmetic rounds the event expectation up to enrollment.
  if (target >= sum(gamma * R) * prevalence)
    gsd_stop("A finite analysis time requires fewer expected events than enrolled patients.")
  if (any(lambdaC == 0) || abs(target - cap) <= tol) {
    # A flat event curve can have many roots. Locate the first crossing.
    lo <- 0
    hi <- end
    while (hi - lo > 1e-5) {
      mid <- lo + (hi - lo) / 2
      if (mid == lo || mid == hi) break
      if (ev(mid) >= target - tol) hi <- mid else lo <- mid
    }
    return(hi)
  }
  uniroot(function(t) ev(t) - target, c(0, end), tol = 1e-4, check.conv = TRUE)$root
}

# Per-patient event probability at analysis_time (patients enrolled by then).
event_prob <- function(analysis_time, lambdaC, hr, eta, gamma, R, ratio = 1, S = NULL) {
  counts <- .event_counts(analysis_time, lambdaC, hr, eta, gamma, R, ratio, S, 1)
  if (counts[["enrolled"]] == 0) return(0)
  counts[["events"]] / counts[["enrolled"]]
}

# N from required events in a nested population (do not use gsSurv/nSurv here:
# they size the subgroup as if it were the whole trial).
n_from_events <- function(events, analysis_time, lambdaC, hr, eta, gamma, R,
                          prevalence = 1, ratio = 1, S = NULL) {
  p <- event_prob(analysis_time, lambdaC, hr, eta, gamma, R, ratio, S)
  .check_prevalence(prevalence)
  if (!.finite_scalar(events) || events <= 0) gsd_stop("events must be positive and finite.")
  if (!is.finite(p) || p <= 0) gsd_stop("A positive event probability is required for sizing.")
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
  if (!.finite_scalar(total_events_at_ref) || total_events_at_ref <= 0)
    gsd_stop("total_events_at_ref must be positive and finite.")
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
  if (d$k != k || !isTRUE(all.equal(as.numeric(d$n.I), as.numeric(events))))
    gsd_stop("gs_bounds: gsDesign changed the requested analysis schedule.")
  # Stored crossing probabilities are incremental and indexed by drift.
  col <- match(th, d$theta)
  if (is.na(col)) gsd_stop("gs_bounds: design does not contain the requested drift.")
  cum_power <- cumsum(d$upper$prob[, col])
  power_nf <- if (test.type == 1) cum_power[k] else {
    total_power(gsProbability(k = k, theta = th, n.I = events, a = rep(-20, k), b = z), 1)
  }
  list(k = k, events = events, z = z,
       z_lower = if (test.type == 1) rep(NA_real_, k) else d$lower$bound,
       p = pnorm(-z), hr = hr_at_bound(z, events, hr0, ratio),
       hr_lower = if (test.type == 1) rep(NA_real_, k) else hr_at_bound(d$lower$bound, events, hr0, ratio),
       power = cum_power[k], power_no_futility = power_nf,
       cum_alpha = cumsum(d$upper$spend), cum_power = cum_power, design = d)
}

# Use fitted information and allocation before any reporting rounding.
hr_bounds_gssurv <- function(x) {
  convert <- function(z) {
    value <- gsDesign::gsHR(z, seq_len(x$k), x, ratio = x$ratio)
    value[!is.finite(z)] <- NA_real_  # No HR threshold at a skipped look.
    value
  }
  list(efficacy = convert(x$upper$bound),
       futility = if (x$test.type %in% c(3, 4)) convert(x$lower$bound) else NULL)
}

# A gsSurv() design in the same shape as gs_bounds() output.
bounds_from_gssurv <- function(x) {
  hb <- hr_bounds_gssurv(x)
  fut <- x$test.type %in% c(3, 4)
  list(k = x$k, events = ceiling(x$n.I), info_frac = x$timing, z = x$upper$bound,
       z_lower = if (fut) x$lower$bound else rep(NA_real_, x$k),
       p = pnorm(-x$upper$bound), hr = hb$efficacy,
       hr_lower = if (fut) hb$futility else rep(NA_real_, x$k),
       power = total_power(x), cum_alpha = cumsum(x$upper$spend),
       cum_power = cumsum(x$upper$prob[, 2]), design = x)
}

# Per-endpoint fields read by scripts/gsd_report_template.py, from a
# gs_bounds() / bounds_from_gssurv() result. prefix = "os", "pfs" or "dfs".
report_fields <- function(prefix, b, alpha) {
  f <- list(z_upper = b$z, z_lower = b$z_lower, p_upper = b$p, hr_upper = b$hr,
            hr_lower = b$hr_lower, info_frac = if (is.null(b$info_frac)) b$events / tail(b$events, 1) else b$info_frac,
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
  if (!is.numeric(alpha_initial) || !length(h) || anyNA(h) || any(!nzchar(h)) || anyDuplicated(h))
    gsd_stop("alpha_initial must be a numeric vector with unique hypothesis names.")
  if (any(!is.finite(alpha_initial)) || any(alpha_initial < 0))
    gsd_stop("Initial alpha allocations must be finite and nonnegative.")
  if (!is.numeric(total_alpha) || length(total_alpha) != 1 || !is.finite(total_alpha) ||
      total_alpha <= 0 || total_alpha >= 1)
    gsd_stop("total_alpha must be strictly between 0 and 1.")
  if (!is.matrix(tm) || !is.numeric(tm) || any(dim(tm) != length(h)) || any(!is.finite(tm)))
    gsd_stop("Transition matrix must have finite weights and one row and column per hypothesis.")
  if (is.null(dimnames(tm))) dimnames(tm) <- list(h, h)
  if (!identical(rownames(tm), h) || !identical(colnames(tm), h))
    gsd_stop("validate_multiplicity: tm dimnames must match names(alpha_initial).")
  if (abs(sum(alpha_initial) - total_alpha) > 1e-10)
    gsd_stop(sprintf("Initial alpha sums to %.6g, not the total %.6g. Ask the user to correct the split.",
                     sum(alpha_initial), total_alpha))
  if (any(tm < 0)) gsd_stop("Transition weights must be >= 0.")
  if (any(diag(tm) != 0)) gsd_stop("Transition matrix diagonal must be 0.")
  if (any(rowSums(tm) > 1 + 1e-10)) gsd_stop("Transition matrix rows must sum to <= 1: ",
                                              paste(h[rowSums(tm) > 1 + 1e-10], collapse = ", "))
  if (length(gate_prereqs)) {
    gated <- names(gate_prereqs)
    if (!is.list(gate_prereqs) || is.null(gated) || anyDuplicated(gated) ||
        !all(gated %in% h) || !all(vapply(gate_prereqs, is.character, logical(1))) ||
        !all(unlist(gate_prereqs) %in% h))
      gsd_stop("gate_prereqs must be a named list of known hypotheses.")
    # A gate is bypassed if positive alpha can reach its recipient without
    # passing through each prerequisite, including via an indirect transfer.
    needs <- matrix(FALSE, length(h), length(h), dimnames = list(h, h))
    for (g in gated) needs[g, gate_prereqs[[g]]] <- TRUE
    for (via in h) needs <- needs | outer(needs[, via], needs[via, ], "&")
    if (any(diag(needs))) gsd_stop("Gate prerequisites cannot contain cycles.")
    if (any(needs & tm > 0)) gsd_stop("Rule 3: cannot transfer alpha back to a prerequisite.")
    for (required in h[colSums(needs) > 0]) {
      reached <- setdiff(h[alpha_initial > 0], required)
      repeat {
        next_h <- h[colSums(tm[reached, , drop = FALSE] > 0) > 0]
        added <- setdiff(next_h, c(reached, required))
        if (!length(added)) break
        reached <- c(reached, added)
      }
      leak <- intersect(reached, h[needs[, required]])
      if (length(leak))
        gsd_stop("Alpha can reach ", paste(leak, collapse = ", "), " before ", required, ".")
    }
  }
  invisible(TRUE)
}

# Multiplicity diagram with the actual initial alpha on each node.
plot_multiplicity <- function(alpha_initial, tm, path, hyp_names = names(alpha_initial),
                              layout = NULL, width = NULL, height = NULL,
                              total_alpha = sum(alpha_initial), gate_prereqs = NULL) {
  suppressPackageStartupMessages(library(graphicalMCP))
  validate_multiplicity(alpha_initial, tm, total_alpha, gate_prereqs)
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

.check_dates <- function(times, enroll_end, min_followup, min_gap) {
  if (!is.numeric(times) || !length(times) || any(!is.finite(times)) ||
      any(times <= 0) || any(diff(times) <= 0))
    gsd_stop("Analysis times must be finite, positive and strictly increasing.")
  for (v in list(enroll_end, min_followup, min_gap)) {
    if (!is.null(v) && (!is.numeric(v) || length(v) != 1 || !is.finite(v) || v < 0))
      gsd_stop("Enrollment end, minimum follow-up and gap must be finite and nonnegative.")
  }
  if (is.null(enroll_end)) gsd_stop("Enrollment end is required.")
}

# Planned calendar time of each analysis = latest of its constraints.
# event_times: time each analysis' trigger reaches its event target.
# power_times: optional time a non-triggering endpoint reaches its power target.
resolve_analysis_times <- function(event_times, enroll_end, min_followup, min_gap,
                                   power_times = NULL) {
  .check_dates(event_times, enroll_end, min_followup, min_gap)
  k <- length(event_times)
  if (is.null(power_times)) power_times <- rep(NA_real_, k)
  if (length(power_times) != k || any(is.nan(power_times)) ||
      any(!is.na(power_times) & (!is.finite(power_times) | power_times < 0)))
    gsd_stop("Supply one nonnegative finite power time or NA per analysis.")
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
  .check_dates(out$time, enroll_end, min_followup, min_gap)
  out
}

# Post-design timing checks. Returns the `timing_checks` object for
# gsd_results.json; any failed check must be shown to the user with options
# (post_design.md) before verification.
check_timing <- function(times, enroll_end, min_followup = NULL, min_gap = NULL,
                         labels = NULL, late_ia_gap = 9) {
  .check_dates(times, enroll_end, min_followup, min_gap)
  k <- length(times)
  if (is.null(labels)) labels <- c(if (k > 1) paste0("IA", seq_len(k - 1)), "FA")
  pairs <- if (k > 1) lapply(2:k, function(i) {
    g <- times[i] - times[i - 1]
    list(pair = paste0(labels[i - 1], "-", labels[i]), gap = round(g, 2),
         met = is.null(min_gap) || g >= min_gap - 1e-9, operational_overlap = g < 6)
  }) else list()
  fu <- times[1] - enroll_end
  ia_during_enrollment <- k > 1 && any(times[-k] < enroll_end)
  out <- list(
    min_followup_required = min_followup,
    min_followup_actual = round(fu, 2),
    min_followup_met = (k > 1 && is.null(min_followup)) ||
      fu >= (if (is.null(min_followup)) 0 else min_followup) - 1e-9,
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
  if (K < 2) gsd_stop("lock_boundaries: specify a sequential plan with at least two looks.")
  if (!is.numeric(planned) || any(!is.finite(planned)) || any(planned <= 0) || any(diff(planned) <= 0))
    gsd_stop("Planned counts must be finite, positive and increasing.")
  if (!m || !is.numeric(observed) || any(!is.finite(observed)) || any(observed <= 0))
    gsd_stop("Observed counts must be finite and positive.")
  if (!final && m == K) gsd_stop("All planned looks are present. Confirm the final lock with final = TRUE.")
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
  for (key in c("total_N", "n_sim")) {
    v <- results[[key]]
    if (!.finite_scalar(v) || v <= 0 || v != floor(v)) gsd_stop(key, " must be a positive integer.")
  }
  if (!is.list(results$timing_checks) || !is.logical(results$timing_checks$all_constraints_met) ||
      length(results$timing_checks$all_constraints_met) != 1 || is.na(results$timing_checks$all_constraints_met))
    gsd_stop("timing_checks must include a logical all_constraints_met flag.")
  results <- lapply(results, function(v) if (is.null(v)) NA else v)
  jsonlite::write_json(results, file.path(out_dir, "gsd_results.json"),
                       pretty = TRUE, auto_unbox = TRUE, digits = NA, null = "null", na = "null")
  invisible(file.path(out_dir, "gsd_results.json"))
}

# Merge a block (e.g. verification) into an existing gsd_results.json.
update_results <- function(out_dir, ...) {
  p <- file.path(out_dir, "gsd_results.json")
  r <- jsonlite::read_json(p)
  edits <- list(...)
  if (length(edits) && (is.null(names(edits)) || any(!nzchar(names(edits))) || anyDuplicated(names(edits))))
    gsd_stop("update_results: supply uniquely named edits.")
  if (!is.null(r$verification) && !"verification" %in% names(edits) &&
      any(!names(edits) %in% c("timing_checks", "disease_setting", "feasible_range")))
    r$verification <- NULL  # Design edits require a fresh verification.
  r[names(edits)] <- edits
  write_results(r, out_dir)
}
