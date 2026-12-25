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
