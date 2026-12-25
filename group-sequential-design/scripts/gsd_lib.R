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


.finite_scalar <- function(x) is.numeric(x) && length(x) == 1 && is.finite(x)

# Each group is sourced once, on first use. Keep source()'s caller environment
# as the parent so functions can use helpers from other groups.
local({
  target <- parent.env(environment())
  paths <- lapply(rev(sys.frames()), function(frame) frame$ofile)
  paths <- Filter(is.character, paths)
  if (!length(paths)) stop("Load gsd_lib.R with source() using a file path.")
  folder <- file.path(dirname(normalizePath(paths[[1]])), "modules")
  register <- function(module, symbols) {
    path <- file.path(folder, paste0(module, ".R"))
    cache <- new.env(parent = target)
    lookup <- function(name) {
      if (!exists(name, cache, inherits = FALSE)) {
        source(path, local = cache, encoding = "UTF-8")
      }
      get(name, cache, inherits = FALSE)
    }
    for (name in symbols) {
      local({
        key <- name
        delayedAssign(key, lookup(key), assign.env = target)
      })
    }
  }
  register("survival", "write_survival_design")
  register("events", c("schoenfeld_events", "gs_inflation", ".check_prevalence", ".check_hazards",
    ".event_counts", "expected_events", "events_at", "max_events", "find_event_time",
    "event_prob", "n_from_events", "estimate_min_N", "min_if_past_enrollment", "gssurv_fixed_N"))
  register("boundaries", c("total_power", "gs_bounds", "hr_bounds_gssurv", "bounds_from_gssurv",
    "report_fields"))
  register("multiplicity", c("validate_multiplicity", "plot_multiplicity"))
  register("timing", c(".check_dates", "resolve_analysis_times", "check_timing"))
  register("verification", c("run_lrsim", "verification_checks", "write_verification"))
  register("lock", c("lock_boundaries", "format_lock_table"))
  register("results", c("GSD_REQUIRED_KEYS", "write_results", "update_results"))
})
