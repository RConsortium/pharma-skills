# Reference realism/traceability gate harness (ports templates/verify_realism.py). These are the
# machine realism/date gates for issues #179/#180/#181/#182/#183/#184. A NEW trial adapts them by
# setting the column/form names in gate_config(); the gate LOGIC stays identical across trials,
# which is what makes the fixes enforceable rather than re-derived each time. CATH's examples/allergy/cath/
# cath_gates.R is a worked adaptation (with 4 extra CATH causal gates); RAVE wires the shared checks into
# its own causal gates (rave_metrics.R).
#
# Two hard rules: gates read the EMITTED CSVs (never engine state); the AE<->DS gate keys on the
# emitted REASON field (DSTERM), not the disposition code. Returns per-gate lists with $pass; run_all
# reduces to $all_pass. Reads {prefix}_CRF_{form}.csv under crfs_dir.

# Per-trial adaptation layer. Set crfs_dir + nominal_days (+ nominal_by_visit); override names as needed.
gate_config <- function(crfs_dir, nominal_days = numeric(0), prefix = "",
                        visit_form = "LB", visit_col = "VISIT", visit_day_col = "LBDY",
                        ae_form = "AE", ae_day_col = "AEDY", ae_action_col = "AEACN",
                        ae_serious_col = "AESER", ae_rel_col = "AEREL",
                        ds_form = "DS", ds_reason_col = "DSTERM", ds_day_col = "DSDY",
                        dm_form = "DM", arm_col = "ARMCD",
                        ex_form = "EX", ex_visit_col = "VISIT", ex_action_col = "EXACN",
                        first_dose_visit = NULL,
                        withheld_values = c("WITHHELD", "DOSE WITHHELD", "DRUG WITHDRAWN", "NOT ADMINISTERED"),
                        related_values = c("RELATED", "POSSIBLY RELATED", "POSSIBLE", "PROBABLE", "DEFINITE"),
                        blinded = TRUE, calendar_cutoff = FALSE,
                        completed_value = "COMPLETED STUDY", ae_reason_value = "ADVERSE EVENT",
                        withdrawn_value = "DRUG WITHDRAWN", nominal_by_visit = list()) {
  list(crfs_dir = crfs_dir, nominal_days = nominal_days, prefix = prefix,
       visit_form = visit_form, visit_col = visit_col, visit_day_col = visit_day_col,
       ae_form = ae_form, ae_day_col = ae_day_col, ae_action_col = ae_action_col,
       ae_serious_col = ae_serious_col, ae_rel_col = ae_rel_col,
       ds_form = ds_form, ds_reason_col = ds_reason_col, ds_day_col = ds_day_col,
       dm_form = dm_form, arm_col = arm_col,
       ex_form = ex_form, ex_visit_col = ex_visit_col, ex_action_col = ex_action_col,
       first_dose_visit = first_dose_visit, withheld_values = withheld_values,
       related_values = related_values, blinded = blinded, calendar_cutoff = calendar_cutoff,
       completed_value = completed_value, ae_reason_value = ae_reason_value,
       withdrawn_value = withdrawn_value, nominal_by_visit = nominal_by_visit)
}

.gates_path <- function(cfg, form) {
  fn <- if (nzchar(cfg$prefix)) sprintf("%s_CRF_%s.csv", cfg$prefix, form) else sprintf("%s.csv", form)
  file.path(cfg$crfs_dir, fn)
}

.gates_load <- function(cfg, form) {
  readr::read_csv(.gates_path(cfg, form), show_col_types = FALSE, progress = FALSE)
}

# #183a — recorded visit dates must not all snap to the nominal grid
gate_visit_date_variance <- function(cfg, min_sd = 0.5) {
  df <- .gates_load(cfg, cfg$visit_form)
  if (length(cfg$nominal_by_visit)) {
    df$._nom <- unlist(cfg$nominal_by_visit[as.character(df[[cfg$visit_col]])])
    df <- df[!is.na(df$._nom), ]
    delta <- df[[cfg$visit_day_col]] - df$._nom
  } else {
    delta <- ave(df[[cfg$visit_day_col]], df[[cfg$visit_col]], FUN = function(s) s - median(s))
  }
  sd_ <- sd(delta)
  list(visit_date_sd = round(sd_, 2), pass = isTRUE(sd_ > min_sd))
}

# #182 — symptomatic AE onsets fall between visits (many distinct off-grid days), not all on the grid
gate_ae_onset_dispersion <- function(cfg, min_ratio = 2.0) {
  ae <- .gates_load(cfg, cfg$ae_form)
  distinct <- length(unique(ae[[cfg$ae_day_col]]))
  off_grid <- mean(!(ae[[cfg$ae_day_col]] %in% cfg$nominal_days))
  n_visits <- max(1L, length(cfg$nominal_days))
  list(distinct_onset_days = distinct, n_nominal_visits = n_visits, frac_off_grid = round(off_grid, 2),
       pass = isTRUE(distinct > min_ratio * n_visits && off_grid > 0.3))
}

# #183b — discontinuation falls on off-grid days AND cannot come before its cause
gate_discontinuation_continuous <- function(cfg, min_off_grid = 0.3) {
  ds <- .gates_load(cfg, cfg$ds_form)
  disc <- ds[toupper(trimws(as.character(ds[[cfg$ds_reason_col]]))) != toupper(cfg$completed_value), ]
  off_grid <- if (nrow(disc)) mean(!(disc[[cfg$ds_day_col]] %in% cfg$nominal_days)) else 1.0
  ae <- .gates_load(cfg, cfg$ae_form)
  wd <- ae[toupper(as.character(ae[[cfg$ae_action_col]])) == toupper(cfg$withdrawn_value), ]
  before_cause <- 0L
  if (nrow(wd) && nrow(disc)) {
    trig <- tapply(wd[[cfg$ae_day_col]], wd$USUBJID, max); exitd <- tapply(disc[[cfg$ds_day_col]], disc$USUBJID, max)
    common <- intersect(names(trig), names(exitd))
    if (length(common)) before_cause <- sum(vapply(common, function(u) exitd[[u]] < trig[[u]], logical(1)))
  }
  list(frac_disc_off_grid = round(off_grid, 2), exits_before_their_cause = before_cause,
       pass = isTRUE(off_grid > min_off_grid && before_cause == 0L))
}

# #184 — AE<->DS traceability (keyed on the emitted reason field)
gate_ae_ds_traceability <- function(cfg) {
  ds <- .gates_load(cfg, cfg$ds_form); ae <- .gates_load(cfg, cfg$ae_form)
  D <- unique(ds$USUBJID[toupper(as.character(ds[[cfg$ds_reason_col]])) == toupper(cfg$ae_reason_value)])
  wd <- ae[toupper(as.character(ae[[cfg$ae_action_col]])) == toupper(cfg$withdrawn_value), ]
  W <- unique(wd$USUBJID); per <- table(wd$USUBJID)
  list(n_ds_ae = length(D), n_ae_withdrawn = length(W),
       missing_withdrawn = sort(setdiff(D, W)), stray_withdrawn = sort(setdiff(W, D)),
       multi_withdrawn = sort(D[vapply(D, function(u) (per[u] %||% 0) > 1, logical(1))]),
       pass = isTRUE(setequal(D, W) && all(vapply(D, function(u) (as.integer(per[u]) %||% 0L) == 1L, logical(1)))))
}

# Logical consistency — a subject's demographics/characteristics must map to the data. This is the
# general guardrail behind "some measurements don't exist for some people, and impossible combinations
# must never appear". A trial declares rules keyed to its demographics (the DM form); this reads the
# emitted CSVs, joins each governed form to DM by USUBJID, and fails closed on any violation. Two kinds:
#   applicability  list(form, cols, applicable, label): each col must be FILLED when applicable(dm) is
#                  TRUE and BLANK otherwise (dm = DM covariates aligned to the form's rows; applicable
#                  returns a logical vector). Catches a value where the measurement can't exist AND a
#                  blank where it should. These same rules drive enforce_applicability() in the engine.
#   consistency    list(form, ok, label): ok(rows) must hold for every row (rows = the form joined to
#                  its DM covariates) — e.g. age within eligibility, no pregnancy record for a male.
gate_logical_consistency <- function(crfs_dir, prefix, applicability = list(), consistency = list()) {
  load <- function(form) {
    f <- file.path(crfs_dir, sprintf("%s_CRF_%s.csv", prefix, form))
    if (file.exists(f)) readr::read_csv(f, show_col_types = FALSE, progress = FALSE) else NULL
  }
  is_blank <- function(x) is.na(x) | trimws(as.character(x)) == ""
  dm <- load("DM")
  with_dm <- function(f) {                        # add the DM covariates this form doesn't already carry
    if (is.null(dm)) return(f)
    add <- setdiff(names(dm), names(f))
    cbind(f, dm[match(f$USUBJID, dm$USUBJID), add, drop = FALSE])
  }
  detail <- list(); violations <- 0L
  for (r in applicability) {
    f <- load(r$form); if (is.null(f) || is.null(dm)) next
    applies <- r$applicable(dm[match(f$USUBJID, dm$USUBJID), , drop = FALSE])
    value_where_inapplicable <- 0L; blank_where_applicable <- 0L
    for (col in r$cols) if (col %in% names(f)) {
      b <- is_blank(f[[col]])
      value_where_inapplicable <- value_where_inapplicable + sum(!applies & !b)
      blank_where_applicable   <- blank_where_applicable   + sum(applies & b)
    }
    violations <- violations + value_where_inapplicable + blank_where_applicable
    detail[[r$label]] <- list(kind = "applicability", form = r$form,
                              value_where_inapplicable = value_where_inapplicable,
                              blank_where_applicable = blank_where_applicable)
  }
  for (r in consistency) {
    f <- load(r$form); if (is.null(f)) next
    ok <- r$ok(with_dm(f)); n <- sum(!ok, na.rm = TRUE)
    violations <- violations + n
    detail[[r$label]] <- list(kind = "consistency", form = r$form, violations = n)
  }
  list(n_rules = length(applicability) + length(consistency),
       violations = violations, detail = detail, pass = isTRUE(violations == 0L))
}

# #181 — first-dose invariant: every randomized/as-treated patient in DM has an EX record and
# never has their first dose (Cycle 1 Day 1 / first_dose_visit) withheld or reduced.
gate_first_dose_guarantee <- function(cfg) {
  dm <- .gates_load(cfg, cfg$dm_form)
  ex <- .gates_load(cfg, cfg$ex_form)
  dm_ids <- unique(as.character(dm$USUBJID))
  ex_ids <- unique(as.character(ex$USUBJID))
  missing_ex <- sort(setdiff(dm_ids, ex_ids))

  n_first_withheld <- 0L
  n_missing_start  <- 0L
  if (nrow(ex) > 0L) {
    first_rows <- if (!is.null(cfg$first_dose_visit) && cfg$ex_visit_col %in% names(ex)) {
      ex[as.character(ex[[cfg$ex_visit_col]]) == as.character(cfg$first_dose_visit), , drop = FALSE]
    } else {
      ord <- if ("EXSTDTC" %in% names(ex)) order(ex$USUBJID, ex$EXSTDTC) else seq_len(nrow(ex))
      ex_ord <- ex[ord, , drop = FALSE]
      ex_ord[!duplicated(ex_ord$USUBJID), , drop = FALSE]
    }
    if (cfg$ex_action_col %in% names(first_rows)) {
      act <- toupper(trimws(as.character(first_rows[[cfg$ex_action_col]])))
      n_first_withheld <- sum(act %in% toupper(cfg$withheld_values), na.rm = TRUE)
    }
    if ("EXSTDTC" %in% names(first_rows)) {
      s <- trimws(as.character(first_rows$EXSTDTC))
      n_missing_start <- sum(is.na(s) | !nzchar(s))
    }
  }
  list(n_dm = length(dm_ids), n_with_ex = length(ex_ids),
       missing_ex = missing_ex, n_first_dose_withheld = as.integer(n_first_withheld),
       n_missing_start = as.integer(n_missing_start),
       pass = isTRUE(length(missing_ex) == 0L && n_first_withheld == 0L && n_missing_start == 0L))
}

# #179 — investigator AEREL realism: treatment-related AEs must be a proper subset of all AEs,
# and in blinded trials AEREL must not be deterministically assigned by true arm.
gate_aerel_realism <- function(cfg, min_related_frac = 0.05, max_related_frac = 0.95,
                               max_arm_gap = 0.35, min_n_per_arm = 10L) {
  ae <- .gates_load(cfg, cfg$ae_form)
  dm <- .gates_load(cfg, cfg$dm_form)
  if (nrow(ae) == 0L || !(cfg$ae_rel_col %in% names(ae))) {
    return(list(n_ae = nrow(ae), related_frac = NA,
                note = "no AE rows to evaluate AEREL realism; confirm at high N", pass = TRUE))
  }
  if (!(cfg$arm_col %in% names(ae))) {
    ae[[cfg$arm_col]] <- dm[[cfg$arm_col]][match(ae$USUBJID, dm$USUBJID)]
  }
  is_rel <- toupper(trimws(as.character(ae[[cfg$ae_rel_col]]))) %in% toupper(cfg$related_values)
  overall_rate <- mean(is_rel)
  arm_vals <- as.character(ae[[cfg$arm_col]])
  arm_counts <- table(arm_vals)
  eligible_arms <- names(arm_counts)[arm_counts >= min_n_per_arm]
  if (length(eligible_arms) < 2L) {
    return(list(n_ae = nrow(ae), related_frac = round(overall_rate, 3),
                arm_counts = as.list(as.integer(arm_counts)),
                note = sprintf("fewer than 2 arms with >= %d AE rows at this N; confirm at high N", min_n_per_arm),
                pass = TRUE))
  }
  arm_rates <- vapply(eligible_arms, function(a) mean(is_rel[arm_vals == a]), numeric(1))
  arm_gap <- max(arm_rates) - min(arm_rates)
  deterministic_by_arm <- isTRUE(min(arm_rates) == 0 && max(arm_rates) == 1)
  overall_ok <- isTRUE(overall_rate > min_related_frac && overall_rate < max_related_frac)
  blinded_ok <- if (isTRUE(cfg$blinded)) isTRUE(!deterministic_by_arm && arm_gap <= max_arm_gap) else TRUE
  list(n_ae = nrow(ae), related_frac = round(overall_rate, 3),
       per_arm_related = as.list(round(arm_rates, 3)),
       arm_gap = round(arm_gap, 3), deterministic_by_arm = deterministic_by_arm,
       pass = isTRUE(overall_ok && blinded_ok))
}

# #180 — administrative censoring dispersion for calendar-cutoff TTE trials: censored subjects
# must not collapse onto a single identical follow-up day (point mass).
gate_censoring_dispersion <- function(cfg, min_sd = 1.0, min_distinct = 5L) {
  ds <- .gates_load(cfg, cfg$ds_form)
  cens <- ds[toupper(trimws(as.character(ds[[cfg$ds_reason_col]]))) == toupper(cfg$completed_value), , drop = FALSE]
  days <- as.numeric(cens[[cfg$ds_day_col]])
  days <- days[!is.na(days)]
  if (length(days) < 2L) {
    return(list(n_censored = length(days), censor_day_sd = NA, distinct_censor_days = length(unique(days)),
                note = "fewer than 2 administratively censored subjects", pass = TRUE))
  }
  sd_ <- sd(days)
  distinct <- length(unique(days))
  req_distinct <- min(as.integer(min_distinct), length(days))
  list(n_censored = length(days), censor_day_sd = round(sd_, 2),
       distinct_censor_days = distinct,
       censor_day_range = c(min(days), max(days)),
       pass = isTRUE(sd_ > min_sd && distinct >= req_distinct))
}

run_realism_gates <- function(cfg) {
  gates <- list(
    g_visit_date_variance        = gate_visit_date_variance(cfg),
    g_ae_onset_dispersion        = gate_ae_onset_dispersion(cfg),
    g_discontinuation_continuous = gate_discontinuation_continuous(cfg),
    g_ae_ds_traceability         = gate_ae_ds_traceability(cfg))
  if (file.exists(.gates_path(cfg, cfg$ex_form)) && file.exists(.gates_path(cfg, cfg$dm_form))) {
    gates$g_first_dose_guarantee <- gate_first_dose_guarantee(cfg)
  }
  if (file.exists(.gates_path(cfg, cfg$ae_form)) && file.exists(.gates_path(cfg, cfg$dm_form))) {
    gates$g_aerel_realism <- gate_aerel_realism(cfg)
  }
  if (isTRUE(cfg$calendar_cutoff)) {
    gates$g_censoring_dispersion <- gate_censoring_dispersion(cfg)
  }
  gates$all_pass <- all(vapply(gates, function(g) isTRUE(g$pass), logical(1)))
  gates
}
