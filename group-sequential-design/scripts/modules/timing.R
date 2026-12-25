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
