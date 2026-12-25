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
  if (test.type %in% c(3, 4) && any(d$lower$bound[-k] >= z[-k]))
    gsd_stop("No continuation region at an interim. Review event targets and futility spending.")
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
