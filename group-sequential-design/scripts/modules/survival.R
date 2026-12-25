# Standard report contract for equally allocated PH trials with fixed triggers.
write_survival_design <- function(out_dir, setting, endpoint, events, gamma, R, lambdaC, hr,
                                  eta, alpha = .025, power = .90, sfu = sfLDOF,
                                  futility = NULL, min_followup = 0, min_gap = 0,
                                  final_followup = 0, n_sim = 10000, sfupar = NULL) {
  stopifnot(endpoint %in% c("OS", "PFS", "DFS"), length(events) >= 2,
            all(is.finite(events)), all(events > 0), all(events == floor(events)),
            length(lambdaC) == 1, hr > 0, hr < 1, alpha > 0, alpha < .5,
            power > .5, power < 1, final_followup >= 0,
            is.null(futility) || .finite_scalar(futility))
  k <- length(events)
  n <- sum(gamma * R)
  if (abs(n - round(n)) > 1e-8) gsd_stop("Accrual must yield a whole number of participants.")
  n <- round(n)
  times <- vapply(events, find_event_time, numeric(1), lambdaC = lambdaC, hr = hr,
                  eta = eta, gamma = gamma, R = R)
  tc <- check_timing(times, sum(R), min_followup, min_gap)
  if (!tc$all_constraints_met || times[k] - sum(R) < final_followup - 1e-9 ||
      any(diff(times) < 6))
    gsd_stop("Review timing before delivery. Projected months: ", paste(round(times, 3), collapse = ", "))
  b <- gs_bounds(events, alpha, hr, sfu = sfu, sfupar = sfupar, test.type = if (is.null(futility)) 1 else 4,
                 beta = 1 - power, sflpar = futility)
  spec <- list(events = events, times = times, lambdaC = lambdaC, hr = hr, eta = eta,
               gamma = gamma, R = R, alpha = alpha, z_upper = b$z, power = b$power)
  if (!is.null(futility)) spec$z_lower <- b$z_lower
  spending <- b$design$upper$name
  if (!is.null(sfupar))
    spending <- paste0(spending, " (sfupar = ", paste(sfupar, collapse = ", "), ")")
  results <- c(list(report_format = "survival-v1", disease_setting = setting, endpoints = endpoint,
                    total_N = n, power_target = power, alpha = alpha, n_sim = n_sim,
                    min_followup = min_followup, final_followup = final_followup, min_gap = min_gap,
                    feasible_range = NULL, enroll_duration = sum(R), timing_checks = tc,
                    ia_time = times[1], fa_time = times[k], events_ia = events[1], events_fa = events[k],
                    spending = spending, futility = futility, spec = spec),
               report_fields(tolower(endpoint), b, alpha))
  write_results(results, out_dir)
}
