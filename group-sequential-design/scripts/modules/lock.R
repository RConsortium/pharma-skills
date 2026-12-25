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
