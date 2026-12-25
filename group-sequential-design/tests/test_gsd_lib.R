# Rscript group-sequential-design/tests/test_gsd_lib.R
# Unit tests for scripts/gsd_lib.R. Every rule the skill relies on is pinned
# here; if a test fails, fix the library, not the test.
path <- sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE))
skill <- normalizePath(file.path(dirname(normalizePath(path)), '..'))
source(file.path(skill, 'scripts', 'gsd_lib.R'))

near <- function(x, y, tol = 1e-6) {
  ok <- length(x) == length(y) && all(is.finite(x)) && all(abs(x - y) <= tol)
  if (!ok) stop(sprintf('near(): got %s, want %s (tol %g)',
                        paste(signif(x, 8), collapse = ', '), paste(signif(y, 8), collapse = ', '), tol),
                call. = FALSE)
}
fails <- function(expr, pattern) {
  msg <- tryCatch({ force(expr); NA_character_ }, error = function(e) conditionMessage(e))
  if (is.na(msg) || !grepl(pattern, msg))
    stop(sprintf('expected error matching %s, got: %s', pattern, msg), call. = FALSE)
}

# conversions and drift
near(drift(0.75), log(1 / 0.75) / 2)
near(hr_at_bound(1.96, 400), exp(-1.96 * 2 / sqrt(400)))
near(hr_at_bound(1.96, 400, hr0 = 1.2), 1.2 * exp(-1.96 * 2 / sqrt(400)))
near(drift(0.75, ratio = 2), log(1 / 0.75) * sqrt(2) / 3)

# enrollment: N must follow the ramp
e <- enrollment_for_N(520, gamma = c(5, 20, 30), R_prefix = c(2, 3))
near(c(e$K, e$N, e$enroll_end), c(15, 520, 20))
near(N_grid(c(5, 20, 30), c(2, 3), 15:18)$N, c(520, 550, 580, 610))
fails(enrollment_for_N(500, c(5, 20, 30), 2), 'every period except the last')

# Schoenfeld and inflation
near(schoenfeld_events(0.025, 0.9, 0.75), 508)
near(gs_inflation(2, alpha = .025, beta = .1, test.type = 4), 1.03771, 5e-5)
near(gs_inflation(2, alpha = .025, beta = .1, test.type = 1), 1.00342, 5e-5)
fails(schoenfeld_events(0.025, 0.9, 1.1), 'below hr0')

# expected events: constant-hazard closed form == old examples.md helper
old_calc <- function(T_cal, lambdaC, hr, eta, gamma_vec, R_vec, ratio_val) {
  lambda_exp <- lambdaC * hr; st <- c(0, cumsum(R_vec[-length(R_vec)])); en <- cumsum(R_vec); tot <- 0
  for (i in seq_along(gamma_vec)) {
    s0 <- st[i]; s1 <- min(en[i], T_cal); if (s0 >= T_cal) next
    dur <- s1 - s0; fe <- T_cal - s1; fs <- T_cal - s0
    for (a in list(c(lambdaC, 1 / (1 + ratio_val)), c(lambda_exp, ratio_val / (1 + ratio_val)))) {
      h <- a[1] + eta
      tot <- tot + gamma_vec[i] * a[2] * a[1] / h * (dur - (exp(-h * fe) - exp(-h * fs)) / h)
    }
  }
  tot
}
args <- list(lambdaC = log(2) / 12, hr = 0.75, eta = dropout_hazard(0.05),
             gamma = c(15, 30, 30), R = c(3, 3, 18), ratio = 1)
for (t in c(5, 24, 40))
  near(do.call(expected_events, c(list(T_cal = t), args)),
       old_calc(t, args$lambdaC, args$hr, args$eta, args$gamma, args$R, 1), 1e-8)
# piecewise with equal pieces reduces to constant hazard
near(expected_events(30, c(log(2) / 12, log(2) / 12), 0.75, 0.001, c(15, 30), c(3, 21), S = 6),
     expected_events(30, log(2) / 12, 0.75, 0.001, c(15, 30), c(3, 21)), 1e-3)
fails(expected_events(30, c(.1, .05), .75, .001, 20, 24), 'breakpoints')
fails(expected_events(30, .1, .75, .001, c(5, 20), c(3, Inf)), 'R must be finite')

# events_at matches gsSurv's own event counts at its analysis times
xs <- gsSurv(k = 2, test.type = 1, alpha = .025, beta = .1, sfu = sfLDOF, lambdaC = log(2) / 12,
             hr = .75, eta = .001, gamma = c(15, 30, 30), R = c(3, 3, 18), T = NULL, minfup = NULL)
near(events_at(xs$T, log(2) / 12, .75, .001, c(15, 30, 30), c(3, 3, 18)), ceiling(xs$n.I), 1)

# event time inverts expected events; impossible targets stop
t_ev <- do.call(find_event_time, c(list(target = 400), args))
near(do.call(expected_events, c(list(T_cal = t_ev), args)), 400, 0.05)
fails(do.call(find_event_time, c(list(target = 700), args)), 'yield at most')

# A small remaining event margin is not proof of infeasibility.
# For uniform enrollment integrate the competing-risk CDF over entry times.
project <- function(t) {
  arm <- function(h) integrate(function(u) -expm1(-(h + .001) * (t - u)) *
    h / (h + .001), 0, 23)$value
  12.5 * (arm(.05) + arm(.05 * .75))
}
near(project(find_event_time(539, .05, .75, .001, 25, 23)), 539, 1e-4)
fails(find_event_time(539, .05, .75, .001, 25, 23, horizon = 60), 'yield at most')
near(find_event_time(expected_events(23, .05, .75, .001, 25, 23),
                     .05, .75, .001, 25, 23, horizon = 0), 23)
fails(find_event_time(NA_real_, .05, .75, .001, 25, 23), 'positive finite')
fails(find_event_time(100, .05, .75, .001, 25, 23, horizon = -1), 'horizon')

# The last patient has 12 months of follow-up at month 36. No events occur later.
fails(find_event_time(490, .15, .8, .03, 25, 24), "infinite follow-up")
near(events_at(find_event_time(539, .05, .75, .001, 25, 23), .05, .75, .001, 25, 23), 539)
fails(expected_events(30, .05, .75, .001, c(20, 30, 40), c(3, 0, 12)), "positive duration")
fails(gs_bounds(c(200, 400, 500), .025, .65, test.type = 4, beta = .1, sflpar = -2),
      "No continuation region")
plateau <- expected_events(264, c(.08, 0), .7, 0, 25, 24, S = 12)
near(find_event_time(plateau, c(.08, 0), .7, 0, 25, 24, S = 12), 36, 1e-4)
fails(find_event_time(500, log(2), .75, 0, 25, 20), 'fewer expected events')
fails(expected_events(30, Inf, .75, 0, 25, 23), 'hazards')
fails(expected_events(30, .04, c(.7, .8), 0, 25, 23), 'scalar')
fails(expected_events(30, .04, .75, 0, 25, 23, prevalence = -1), 'prevalence')
fails(n_from_events(100, 0, .04, .75, 0, 25, 23), 'positive event probability')

# event probability == old scripts/compute_event_prob.R (constant and piecewise)
old_prob <- function(analysis_time, lambdaC, hr, eta, gamma_vec, R_vec, ratio = 1, S = NULL, n_quad = 2000) {
  cdf <- function(t, lam, S) { b <- if (is.null(S) || length(lam) == 1) c(0, Inf) else c(0, S, Inf)
    p <- 0; s <- 1
    for (j in seq_along(lam)) { lo <- b[j]; hi <- min(t, b[j + 1]); if (lo >= t) break
      h <- lam[j] + eta; p <- p + s * lam[j] / h * (1 - exp(-h * (hi - lo))); s <- s * exp(-h * (hi - lo)) }
    p }
  st <- c(0, cumsum(R_vec[-length(R_vec)])); en <- cumsum(R_vec); w_tot <- 0; wp <- 0
  for (i in seq_along(gamma_vec)) { s0 <- st[i]; s1 <- min(en[i], analysis_time); if (s0 >= analysis_time) next
    te <- seq(s0, s1, length.out = n_quad + 1); tm <- (te[-1] + te[-(n_quad + 1)]) / 2; w <- gamma_vec[i] * (s1 - s0) / n_quad
    for (x in tm) { f <- analysis_time - x
      wp <- wp + w * (cdf(f, lambdaC, S) / (1 + ratio) + cdf(f, lambdaC * hr, S) * ratio / (1 + ratio)); w_tot <- w_tot + w } }
  wp / w_tot
}
near(event_prob(35, log(2) / 8, 0.69, dropout_hazard(.02), c(5, 20, 30), c(2, 3, 18)),
     old_prob(35, log(2) / 8, 0.69, dropout_hazard(.02), c(5, 20, 30), c(2, 3, 18)), 1e-5)
near(event_prob(40, c(log(2) / 4, log(2) / 8), 0.75, dropout_hazard(.03), c(5, 20), c(3, 34), S = 3),
     old_prob(40, c(log(2) / 4, log(2) / 8), 0.75, dropout_hazard(.03), c(5, 20), c(3, 34), S = 3), 1e-4)
nf <- n_from_events(350, 35, log(2) / 8, 0.69, dropout_hazard(.02), c(5, 20, 30), c(2, 3, 18), prevalence = 0.7)
stopifnot(nf$N_total == ceiling(nf$N_sub / 0.7))

# gssurv_fixed_N refuses T/minfup and fractional R
fails(gssurv_fixed_N(k = 2, lambdaC = .05, hr = .75, gamma = 30, R = 20, minfup = 12), 'do not pass T or minfup')
fails(gssurv_fixed_N(k = 2, lambdaC = .05, hr = .75, gamma = 30, R = 20.5), 'whole months')

# boundaries: power is the SUM of per-look gsDesign probabilities
b <- gs_bounds(c(324, 432, 540), alpha = .025, hr = .75)
near(b$z, c(2.668630, 2.288719, 2.030702))
near(b$power, .910748)
near(b$hr, exp(-b$z * 2 / sqrt(c(324, 432, 540))))
near(b$cum_alpha[3], .025)
b1 <- gs_bounds(540, alpha = .002, hr = .69)        # k = 1 closed form
near(b1$z, qnorm(1 - .002)); near(b1$power, pnorm(log(1 / .69) / 2 * sqrt(540) - qnorm(1 - .002)))
b4 <- gs_bounds(c(250, 500), alpha = .025, hr = .75, test.type = 4, beta = .1, sflpar = -2)
near(b4$z_lower, c(0.3457888, 1.8821908), 1e-6)
near(b4$power, 0.8863229, 1e-6)
stopifnot(b4$power_no_futility > b4$power)
fails(gs_bounds(c(250, 500), alpha = 0, hr = .75), 'full alpha')
fails(gs_bounds(c(250, 500), alpha = .025, hr = .75, test.type = 4), 'needs beta')
ni <- gs_bounds(c(352, 421, 455), alpha = .007, hr = .85, hr0 = 1.2, sfu = sfHSD, sfupar = -4)
near(ni$hr[3], 1.2 * exp(-ni$z[3] * 2 / sqrt(455)))

# gsSurv designs convert to the gs_bounds shape; report fields carry the template keys
bg <- bounds_from_gssurv(xs)
near(bg$cum_alpha[2], .025); near(bg$power, sum(xs$upper$prob[, 2]))
rf <- report_fields("os", b4, alpha = .025)
stopifnot(all(c('os_z_upper', 'os_z_lower', 'os_hr_upper', 'os_cum_power', 'os_cum_alpha',
                'os_power', 'os_info_frac', 'os_alpha') %in% names(rf)))
stopifnot(!'pfs_z_lower' %in% names(report_fields("pfs", b1, alpha = .002)))

# total_power on gsDesign2-style cumulative tables takes the last upper row
near(total_power(data.frame(bound = c('upper', 'upper', 'lower'), probability = c(.4, .85, .01))), .85)
fails(total_power(42), 'unsupported')

# Check native calculations against independent formulas and integration.
near(hr_at_bound(1.96, 400, hr0 = .5, ratio = 2), .5 * exp(-1.96 * 3 / sqrt(800)))
near(schoenfeld_events(.025, .9, .75, ratio = 2),
     ceiling((qnorm(.975) + qnorm(.9))^2 * 9 / (2 * log(.75)^2)))
early <- old_prob(5, .04, .75, .001, c(15, 30), c(3, 21), 2)
near(event_prob(5, .04, .75, .001, c(15, 30), c(3, 21), 2), early)
near(expected_events(5, .04, .75, .001, c(15, 30), c(3, 21), 2, prevalence = .3),
     105 * .3 * early)
near(event_prob(0, .04, .75, .001, 30, 24), 0)
lam <- c(.04, .1, .02)
near(expected_events(29, lam, .75, .001, c(15, 30, 30), c(3, 3, 18), S = c(4, 12)),
     675 * old_prob(29, lam, .75, .001, c(15, 30, 30), c(3, 3, 18), S = c(4, 12)), 1e-4)
fails(expected_events(29, lam, .75, .001, 30, 24, S = c(4, 3)), 'increasing')

for (type in c(1, 3, 4)) {
  fit <- gs_bounds(c(250, 500), alpha = .025, hr = .75, ratio = 2, test.type = type, beta = .1)
  cross <- gsProbability(k = 2, theta = drift(.75, ratio = 2), n.I = fit$events,
                         a = if (type == 1) rep(-20, 2) else fit$z_lower, b = fit$z)
  near(fit$cum_power, cumsum(cross$upper$prob))
}
custom <- gsSurv(k = 2, ratio = 2, timing = .6, usTime = c(.4, 1), sfu = sfLDOF, hr = .75)
near(bounds_from_gssurv(custom)$cum_alpha, sfLDOF(custom$alpha, c(.4, 1))$spend)
near(report_fields("os", bounds_from_gssurv(custom), custom$alpha)$os_info_frac, c(.6, 1))
skips <- gsSurv(k = 3, ratio = 2, testUpper = c(FALSE, TRUE, TRUE), testLower = c(TRUE, FALSE, TRUE))
hb <- hr_bounds_gssurv(skips)
stopifnot(is.na(hb$efficacy[1]), is.na(hb$futility[2]))
near(hb$efficacy[2:3], hr_at_bound(skips$upper$bound[2:3], skips$n.I[2:3], ratio = 2))

# multiplicity validation
a0 <- c(H1 = .005, H2 = 0, H3 = .02, H4 = 0)
tm <- matrix(c(0, 0, 1, 0,  1, 0, 0, 0,  0, 0, 0, 1,  .5, .5, 0, 0), 4, byrow = TRUE,
             dimnames = list(names(a0), names(a0)))
gates <- list(H2 = c('H3', 'H4'), H4 = 'H3')
stopifnot(validate_multiplicity(a0, tm, .025, gates))
leak <- tm
leak["H1", ] <- c(0, 0, 0, 1)
fails(validate_multiplicity(a0, leak, gate_prereqs = gates), "before H3")
fails(validate_multiplicity(a0, tm, gate_prereqs = list("H3")), "named list")
fails(validate_multiplicity(a0, tm, gate_prereqs = list(H2 = "H4", H4 = "H2")), "cycles")
fails(validate_multiplicity(a0, tm, gate_prereqs = list(H1 = "H4")), "before")
back <- tm
back["H2", ] <- c(0, 0, 1, 0)
fails(validate_multiplicity(a0, back, gate_prereqs = list(H2 = "H4", H4 = "H3")), "Rule 3")
bad <- tm; bad['H4', ] <- c(0, 0, 1, 0)
fails(validate_multiplicity(a0, bad, .025, gates), 'Rule 3')
fails(validate_multiplicity(c(H1 = .005, H2 = .015), matrix(c(0, 1, 1, 0), 2), .025), 'sums to')
fails(validate_multiplicity(a0, tm * 2, .025), 'sum to <= 1')

for (v in c(-.005, NA_real_, Inf))
  fails(validate_multiplicity(c(A = v, B = .025 - v), matrix(0, 2, 2)), 'finite and nonnegative')
fails(validate_multiplicity(c(A = .025, A = 0), matrix(0, 2, 2)), 'unique')
fails(validate_multiplicity(a0, tm * Inf), 'finite weights')
stopifnot(validate_multiplicity(c(A = .025, B = 0), matrix(c(0, 0, 1, 0), 2)))

# timing: latest constraint wins and is named
rt <- resolve_analysis_times(c(30, 40), enroll_end = 28, min_followup = 6, min_gap = 12)
near(rt$time, c(34, 46)); stopifnot(identical(rt$binding, c('min follow-up', 'min gap')))
tc <- check_timing(c(25, 29), enroll_end = 27, min_followup = 3, min_gap = 6)
stopifnot(!tc$all_constraints_met, tc$ia_during_enrollment, !tc$min_followup_met, tc$violations_flagged)
stopifnot(check_timing(c(40, 52), 30, 3, 6)$late_first_ia)

for (dates in list(c(35, 30), c(30, 30), c(30, NA), c(30, Inf), numeric()))
  fails(check_timing(dates, 24), 'strictly increasing')
fails(resolve_analysis_times(c(30, 35), 28, 8, NULL), 'strictly increasing')
fails(check_timing(c(30, 35), 24, min_gap = -1), 'nonnegative')
stopifnot(check_timing(35, 24)$all_constraints_met)
stopifnot(!check_timing(18, 24, 6)$all_constraints_met)
fails(lock_boundaries(500, 540, final = TRUE), "two looks")
fails(lock_boundaries(c(250, 500), c(200, 450)), "final = TRUE")
fails(lock_boundaries(c(250, 500), NA_real_), "finite")
stopifnot(!check_timing(c(30, 35), 24, min_gap = 6)$all_constraints_met)

# run-stage recalculation reproduces the analysis_time.md anchors
ia <- lock_boundaries(c(250, 500), 290)
near(ia$z, 2.72149, 5e-6); near(ia$info_fraction, .58); near(ia$cum_alpha, .003249372, 1e-9)
fa <- lock_boundaries(c(250, 500), c(290, 540), final = TRUE)
near(fa$z, c(2.72149, 1.98107), 5e-6); near(fa$total_spend_check[1], .025)
near(fa$hr, exp(-fa$z * 2 / sqrt(c(290, 540))))
near(lock_boundaries(c(250, 500), c(290, 460), final = TRUE)$z[2], 1.97438, 5e-6)
fails(lock_boundaries(c(250, 500), 510), 'exhausted')
fails(lock_boundaries(c(200, 400, 600), 410), 're-plan')
fails(lock_boundaries(c(250, 500), 290, binding_futility = TRUE), 'binding futility')

# results: required keys are enforced
fails(write_results(list(disease_setting = 'x'), tempdir()), 'missing required keys')

out <- tempfile()
dir.create(out)
results <- list(disease_setting = 'test', endpoints = 'OS', total_N = 575,
                min_followup = 0, min_gap = 0, feasible_range = NULL,
                power_target = .9, n_sim = 1000, timing_checks = check_timing(35, 24))
path <- write_results(results, out)
before <- readLines(path)
fails(update_results(out, total_N = NULL), 'required keys are null')
fails(update_results(out, total_N = NA_real_), 'required keys are null')
fails(update_results(out, timing_checks = list(all_constraints_met = 'true')), 'logical')
stopifnot(identical(before, readLines(path)))
update_results(out, verification = list(all_pass = TRUE))
update_results(out, total_N = 576)
stopifnot(is.null(jsonlite::read_json(path)$verification))
saved <- jsonlite::read_json(path)
stopifnot(saved$total_N == 576, 'feasible_range' %in% names(saved), is.null(saved$feasible_range))

# A boundary calculation needs no unrelated files. The second call uses
# another function from the same module after its source has gone away.
local({
  folder <- tempfile()
  dir.create(file.path(folder, "modules"), recursive = TRUE)
  loader <- file.path(folder, "gsd_lib.R")
  module <- file.path(folder, "modules", "boundaries.R")
  stopifnot(file.copy(file.path(skill, "scripts", "gsd_lib.R"), loader))
  e <- new.env(parent = globalenv())
  source(loader, local = e)
  stopifnot(file.copy(file.path(skill, "scripts", "modules", "boundaries.R"), module))
  fit <- e$gs_bounds(c(324, 432, 540), alpha = .025, hr = .75)
  near(fit$z, b$z)
  stopifnot(file.remove(module), is.function(e$report_fields))
  # Every module symbol must be exposed by the loader.
  for (file in list.files(file.path(skill, "scripts", "modules"), full.names = TRUE)) {
    exports <- new.env()
    source(file, local = exports, encoding = "UTF-8")
    for (key in ls(exports, all.names = TRUE))
      stopifnot(exists(key, globalenv(), inherits = FALSE))
  }
})

# verification: futility rule and tolerances (small run)
options(gsd.n_sim_override = 400)
x <- gs_bounds(c(260, 520), alpha = .025, hr = .75, test.type = 4, beta = .1)
spec <- list(events = x$events, z_upper = x$z, z_lower = x$z_lower, lambdaC = log(2) / 12, hr = .75,
             eta = .001, gamma = c(15, 30, 30), R = c(3, 3, 18), alpha = .025, power = x$power)
h1 <- run_lrsim(spec, 'H1'); h0 <- run_lrsim(spec, 'H0')
chk <- verification_checks(spec, h1, h0)
stopifnot(nrow(chk) == 4, all(c('Power (H1)', 'Type I error (H0)') %in% chk$metric))

cat('test_gsd_lib: PASS\n')
