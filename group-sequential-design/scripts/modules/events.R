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

.check_prevalence <- function(p) {
  if (!.finite_scalar(p) || p <= 0 || p > 1) gsd_stop("prevalence must be in (0, 1].")
}

.check_hazards <- function(lambdaC, S, gamma, R, eta) {
  if (length(gamma) != length(R)) gsd_stop("gamma and R must have the same length.")
  if (!is.numeric(lambdaC) || !length(lambdaC) || any(!is.finite(lambdaC)) || any(lambdaC < 0))
    gsd_stop("lambdaC must contain finite nonnegative hazards.")
  if (!is.numeric(gamma) || !length(gamma) || any(!is.finite(gamma)) || any(gamma < 0))
    gsd_stop("gamma must contain finite nonnegative enrollment rates.")
  if (!is.numeric(R) || any(!is.finite(R)) || !length(R) || any(R <= 0))
    gsd_stop("R must be finite with a positive duration for each enrollment period. Remove zero-length periods and their rates.")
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
  # With dropout, even the eventual event count can be below enrollment.
  # Work backwards through the hazard intervals to get lifetime event probability.
  if (tail(lambdaC, 1) > 0 && abs(target - cap) <= tol) {
    lifetime <- function(h) {
      p <- tail(h, 1) / (tail(h, 1) + eta)
      widths <- diff(c(0, S))
      for (i in rev(seq_along(widths))) {
        rate <- h[i] + eta
        if (rate > 0) p <- p + (h[i] / rate - p) * (-expm1(-rate * widths[i]))
      }
      p
    }
    limit <- sum(gamma * R) * prevalence *
      (lifetime(lambdaC) + ratio * lifetime(lambdaC * hr)) / (1 + ratio)
    if (target >= limit - tol) gsd_stop("Target is only reached at infinite follow-up.")
  }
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
  root <- uniroot(function(t) ev(t) - target, c(0, end), tol = 1e-10, check.conv = TRUE)$root
  # Keep numerical overshoot from adding an event when events_at applies ceiling.
  if (ev(root) > target) max(0, root - 1e-10) else root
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
