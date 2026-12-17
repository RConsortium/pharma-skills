# Rscript group-sequential-design/tests/check_anchors.R
suppressPackageStartupMessages(library(gsDesign))
stopifnot(packageVersion('gsDesign') >= '4.0.0')
near <- function(x, y, tol = 1e-6) {
  stopifnot(length(x) == length(y), all(is.finite(x)), all(abs(x - y) <= tol))
}
# Fixed-event scenario, not a sample size solution. Assume second interim at 80%.
events <- 540 * c(.6, .8, 1)
near(events, c(324, 432, 540))
plan <- gsDesign(k = 3, test.type = 1, alpha = .025, sfu = sfLDOF,
                 n.I = events, maxn.IPlan = 540, delta = -log(.75) / 2)
near(plan$upper$bound, c(2.668630, 2.288719, 2.030702))
near(colSums(plan$upper$prob), c(.025, .910748))

# Exercise the two lock snippets, not just an independent reconstruction.
path <- sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE))
md <- readLines(file.path(dirname(normalizePath(path)), '..', 'analysis_time.md'),
                encoding = 'UTF-8')
run_example <- function(header) {
  h <- which(startsWith(md, header))
  stopifnot(length(h) == 1)
  begin <- min(which(seq_along(md) > h & md == '```r'))
  end <- min(which(seq_along(md) > begin & md == '```'))
  eval(parse(text = md[(begin + 1):(end - 1)]), envir = parent.frame())
}
run_example('### Recalculate the current interim')
run_example('### Recalculate the final-analysis')
near(x_ia$n.I, c(290, 500))
near(x_ia$timing[1], .58)
near(fa$n.I, c(290, 540))
near(fa$timing[2], 1)
near(c(u1_obs, u2_obs), c(2.72149, 1.98107), 5e-6)
near(fa$upper$bound[1], u1_obs)
near(fa$upper$param, c(.003249371736 / .025, 1))
# Independently integrate the final first-crossing probability under H0.
rho <- sqrt(290 / 540)
p2 <- integrate(function(z) dnorm(z) * pnorm((rho*z - u2_obs) / sqrt(1 - rho^2)),
                -Inf, u1_obs, abs.tol = 1e-11)$value
spend <- c(pnorm(-u1_obs), p2)
near(spend, c(.003249372, .021750628))
near(sum(spend), .025)
near(fa$upper$spend, spend)

# Vary observed final information without changing past spending times.
lock <- function(interims, final) {
  gsDesign(k = length(interims) + 1, test.type = 1, alpha = .025,
           n.I = c(interims, final), maxn.IPlan = final,
           sfu = sfLDOF, usTime = c(interims / 500, 1))$upper$bound
}
z <- vapply(c(460, 500, 540), function(d) lock(290, d), numeric(2))
near(z[1, ], rep(u1_obs, 3))
near(z[2, ], c(1.97438, 1.97797, 1.98107), 5e-6)
stopifnot(all(diff(z[2, ]) > 0))
near(lock(c(290, 370), 500)[2], 2.40051, 5e-6)
near(lock(c(290, 370), 540)[1:2], lock(c(290, 370), 500)[1:2])

# Two-look inflation relative to the same design's fixed-sample information.
two_look <- gsDesign(k = 2, test.type = 4, alpha = .025, beta = .1, sfu = sfLDOF)
near(two_look$n.I[2] / two_look$n.fix, 1.03771, 5e-5)
efficacy_only <- gsDesign(k = 2, test.type = 1, alpha = .025, beta = .1, sfu = sfLDOF)
near(efficacy_only$n.I[2] / efficacy_only$n.fix, 1.00342, 5e-5)
one_look <- gsSurv(k = 1)
stopifnot(inherits(one_look, 'gsSurv'), length(one_look$n.I) == 1L)
