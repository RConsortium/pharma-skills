# Group Sequential Design: Recipes

Read only the section for the pattern you picked in SKILL.md → "Pattern Selection".
Every block below runs as written (`tests/run_doc_snippets.R` executes them), and
every rule lives in `scripts/gsd_lib.R`. Do not copy library functions into the
design script. Source the library and call them. When a library call stops, its
message names the fix.

Set `skill_dir` to the installed skill folder once, at the top of each script:

```r
skill_dir <- Sys.getenv("GSD_SKILL_DIR", "group-sequential-design")
source(file.path(skill_dir, "scripts", "gsd_lib.R"))
out_dir <- file.path(tempdir(), "gsd_example"); dir.create(out_dir, showWarnings = FALSE)
```

---

## Pattern 1: Single-Endpoint Design with `gsSurv()`

N first: fix the enrollment from the user's ramp and feasibility range, then let
`gsSurv()` compute events, timing and boundaries at that fixed N.

```r
ramp <- enrollment_for_N(675, gamma = c(15, 30, 30), R_prefix = c(3, 3))  # K = 18 -> N = 675
schoenfeld_events(0.025, 0.90, 0.75)       # 508 fixed-design events; N must supply more
x <- gssurv_fixed_N(
  k = 2, test.type = 4, alpha = 0.025, beta = 0.1, timing = 0.6,
  sfu = sfLDOF, sfl = sfHSD, sflpar = -2,
  lambdaC = hazard_from_median(12), hr = 0.75, eta = dropout_hazard(0.012), ratio = 1,
  gamma = c(15, 30, 30), R = ramp$R)
times <- resolve_analysis_times(x$T, enroll_end = ramp$enroll_end, min_followup = 6, min_gap = 6)
tc <- check_timing(times$time, ramp$enroll_end, min_followup = 6, min_gap = 6)
times
```

If `times$binding` is anything other than `"events"`, the run-time trigger is
the event count at the later time. Recompute the events, then the boundaries:

```r
trig <- events_at(times$time, hazard_from_median(12), 0.75, dropout_hazard(0.012),
                  c(15, 30, 30), ramp$R)
b <- if (all(times$binding == "events")) bounds_from_gssurv(x) else
  gs_bounds(trig, alpha = 0.025, hr = 0.75, test.type = 4, beta = 0.1, sflpar = -2)
cbind(times, events = b$events, z = b$z, hr = b$hr)
```

Save results with the field names `scripts/gsd_report_template.py` reads:

```r
write_results(c(list(
  disease_setting = "2L metastatic NSCLC", endpoints = "OS", randomization = "1:1",
  alpha = 0.025, power_target = 90, n_sim = 10000,
  min_followup = 6, min_gap = 6, feasible_range = "600-700",
  ctrl_median_os = 12, hr_os = 0.75, dropout_annual = 0.012,
  total_N = ramp$N, N_per_arm = ramp$N / 2, enroll_duration = ramp$enroll_end,
  study_duration = times$time[2], efficacy_spending = "Lan-DeMets O'Brien-Fleming",
  futility_spending = "HSD gamma = -2", futility_type = "Non-binding",
  ia_time = times$time[1], fa_time = times$time[2], binding_constraint = times$binding,
  events_ia = b$events[1], events_fa = b$events[2], timing_checks = tc),
  report_fields("os", b, alpha = 0.025)), out_dir)
```

---

## Event-Driven Design with Known Events (`gs_bounds()`)

Use when event counts are known (protocol, or derived from a shared timeline or
from prevalence). `gs_bounds()` handles k = 1, the drift for any allocation
ratio, NI margins (`hr0`), and futility (`test.type = 4` needs `beta`).

```r
b <- gs_bounds(events = c(171, 205, 222), alpha = 0.007, hr = 0.70, sfu = sfHSD, sfupar = -4)
data.frame(events = b$events, z = b$z, p = b$p, hr = b$hr, cum_alpha = b$cum_alpha)
b$power
ni <- gs_bounds(c(352, 421, 455), alpha = 0.007, hr = 0.85, hr0 = 1.2, sfu = sfHSD, sfupar = -4)
ni$hr                       # HR at bound relative to the NI margin 1.2
```

---

## Pattern 2: Co-Primary Endpoints, Alpha Splitting (KN426 style)

```r
a0 <- c(H1 = 0.005, H2 = 0.020)                       # PFS, OS; sums to 0.025
tm <- matrix(c(0, 1, 1, 0), 2, byrow = TRUE, dimnames = list(names(a0), names(a0)))
validate_multiplicity(a0, tm, total_alpha = 0.025)
pfs <- gs_bounds(c(330, 440), alpha = a0[["H1"]], hr = 0.69)
os  <- gs_bounds(c(310, 450), alpha = a0[["H2"]], hr = 0.74, test.type = 4, beta = 0.1)
plot_multiplicity(a0, tm, file.path(out_dir, "multiplicity_diagram.png"),
                  hyp_names = c("H1\nPFS", "H2\nOS"))
c(pfs = pfs$power, os = os$power)
```

---

## Pattern 3: Co-Primary Endpoints, Fixed Sequence (KN564 style)

DFS first at full alpha; OS is tested at full alpha only after DFS is rejected.

```r
a0 <- c(H1 = 0.025, H2 = 0)
tm <- matrix(c(0, 1, 0, 0), 2, byrow = TRUE, dimnames = list(names(a0), names(a0)))
validate_multiplicity(a0, tm, 0.025, gate_prereqs = list(H2 = "H1"))
dfs <- gs_bounds(c(260, 325), alpha = 0.025, hr = 0.67, test.type = 4, beta = 0.05, sflpar = -6)
os  <- gs_bounds(c(160, 225, 290, 340), alpha = 0.025, hr = 0.67)   # gated: full alpha
c(dfs = dfs$power, os = os$power)
```

---

## Pattern 5: Multi-Population, Multi-Endpoint (KN048 style)

Events come from prevalence, not from `gsSurv()`/`nSurv()` (they would size the
subgroup as the whole trial). Steps: Schoenfeld events → inflation for the
planned looks → N from the bottleneck hypothesis → events at the shared
analysis times → boundaries per hypothesis (gated ones at full alpha).

```r
eta <- dropout_hazard(0.02); gamma <- c(5, 20, 30); prev <- 0.5
ev_os_sub <- ceiling(schoenfeld_events(0.020, 0.90, 0.65) * gs_inflation(2, timing = 0.7, alpha = 0.020))
size <- n_from_events(ev_os_sub, analysis_time = 40, lambdaC = hazard_from_median(18), hr = 0.65,
                      eta = eta, gamma = gamma, R = c(2, 3, 25), prevalence = prev)
ramp <- enrollment_for_N(size$N_total, gamma, R_prefix = c(2, 3))
fa_time <- find_event_time(ev_os_sub, hazard_from_median(18), 0.65, eta, gamma, ramp$R, prevalence = prev)
ia_time <- find_event_time(0.7 * ev_os_sub, hazard_from_median(18), 0.65, eta, gamma, ramp$R, prevalence = prev)
ev <- function(t, med, hr, p) events_at(t, hazard_from_median(med), hr, eta, gamma, ramp$R, prevalence = p)
events <- list(
  H1 = ev(ia_time, 8, 0.60, prev),                                   # PFS-sub, single look at IA
  H2 = ev(ia_time, 6, 0.70, 1),                                      # PFS-ITT, single look at IA
  H3 = c(ev(ia_time, 18, 0.65, prev), ev(fa_time, 18, 0.65, prev)),  # OS-sub
  H4 = c(ev(ia_time, 14, 0.75, 1), ev(fa_time, 14, 0.75, 1)))        # OS-ITT
a0 <- c(H1 = 0.005, H2 = 0, H3 = 0.020, H4 = 0)                      # step-down
tm <- matrix(c(0, 0, 1, 0,  1, 0, 0, 0,  0, 0, 0, 1,  0.5, 0.5, 0, 0), 4, byrow = TRUE,
             dimnames = list(names(a0), names(a0)))
validate_multiplicity(a0, tm, 0.025, gate_prereqs = list(H2 = c("H3", "H4"), H4 = "H3"))
hr <- c(H1 = 0.60, H2 = 0.70, H3 = 0.65, H4 = 0.75)
alpha_basis <- ifelse(a0 > 0, a0, 0.025)                             # gated: full alpha
res <- lapply(names(a0), function(h) gs_bounds(events[[h]], alpha_basis[[h]], hr[[h]]))
names(res) <- names(a0)
sapply(res, `[[`, "power")
```

Nested populations at a shared analysis: the subgroup's events use
`prevalence`, the ITT uses everyone. Present the derived event table (SKILL.md Q9)
before computing boundaries.

---

## Pattern 6: Co-Primary Shared Timing, Cross-Endpoint Triggers

IA1 is PFS-triggered, IA2 and FA are OS-triggered. Design the FA-triggering
endpoint (OS) first, then derive everything else from its timeline.

```r
eta <- dropout_hazard(0.05); gamma <- c(5, 20); ramp <- enrollment_for_N(700, gamma, 3)
lc_pfs <- hazard_from_median(8); lc_os <- hazard_from_median(20)
os_fa <- ceiling(schoenfeld_events(0.020, 0.90, 0.74) * gs_inflation(3, timing = c(0.5, 0.8), alpha = 0.020))
t_fa  <- find_event_time(os_fa, lc_os, 0.74, eta, gamma, ramp$R)
t_ia2 <- find_event_time(0.8 * os_fa, lc_os, 0.74, eta, gamma, ramp$R)
pfs_ia2 <- ceiling(expected_events(t_ia2, lc_pfs, 0.69, eta, gamma, ramp$R))
t_ia1 <- find_event_time(0.8 * pfs_ia2, lc_pfs, 0.69, eta, gamma, ramp$R)     # PFS IF 80% (Q9)
times <- resolve_analysis_times(c(t_ia1, t_ia2, t_fa), ramp$enroll_end, min_followup = 3, min_gap = 6)
os_ev  <- events_at(times$time, lc_os, 0.74, eta, gamma, ramp$R)
pfs_ev <- events_at(times$time[1:2], lc_pfs, 0.69, eta, gamma, ramp$R)
os  <- gs_bounds(os_ev, alpha = 0.020, hr = 0.74)
pfs <- gs_bounds(pfs_ev, alpha = 0.005, hr = 0.69)      # PFS power is derived, not targeted
cbind(times, os_events = os_ev, os_if = round(os_ev / os_ev[3], 3))
c(os = os$power, pfs = pfs$power)
```

If `os$power` misses the target, or a constraint other than events is binding,
go back to N (SKILL.md "Sample Size and Study Duration"). Do not quietly change
the IF targets.

---

## Pattern 7 (and 5+7): Co-Primary with a Single-Look Endpoint

PFS is tested only at the IA (k = 1, so there is no IF to ask for). OS is tested
at IA + FA. For the multi-population variant, add `prevalence` to every events
call and follow Pattern 5 for the multiplicity part.

```r
eta_pfs <- dropout_hazard(0.05); eta_os <- dropout_hazard(0.02); gamma <- c(5, 20)
lc_pfs <- hazard_from_median(8); lc_os <- hazard_from_median(20)
ev_pfs <- schoenfeld_events(0.002, 0.90, 0.69)
ev_os  <- schoenfeld_events(0.023, 0.90, 0.74)
est <- estimate_min_N(list(
  list(name = "PFS", events = ev_pfs, lambdaC = lc_pfs, hr = 0.69, eta = eta_pfs, prevalence = 1),
  list(name = "OS",  events = ev_os,  lambdaC = lc_os,  hr = 0.74, eta = eta_os,  prevalence = 1)),
  ratio = 1, median_followup = 15)
est$bottleneck                                     # heuristic only; start inside the user's range
ramp <- enrollment_for_N(660, gamma, R_prefix = 3)
t_ia <- find_event_time(ev_pfs, lc_pfs, 0.69, eta_pfs, gamma, ramp$R)
os_ia <- ceiling(expected_events(max(t_ia, ramp$enroll_end + 3), lc_os, 0.74, eta_os, gamma, ramp$R))
os_fa <- ceiling(ev_os * gs_inflation(2, timing = min(0.95, os_ia / ev_os), alpha = 0.023))
t_fa <- find_event_time(os_fa, lc_os, 0.74, eta_os, gamma, ramp$R)
times <- resolve_analysis_times(c(t_ia, t_fa), ramp$enroll_end, min_followup = 3, min_gap = 6)
pfs_ia <- events_at(times$time[1], lc_pfs, 0.69, eta_pfs, gamma, ramp$R)
os_ev  <- events_at(times$time, lc_os, 0.74, eta_os, gamma, ramp$R)
pfs <- gs_bounds(pfs_ia, alpha = 0.002, hr = 0.69)   # k = 1
os  <- gs_bounds(os_ev, alpha = 0.023, hr = 0.74)
check_timing(times$time, ramp$enroll_end, min_followup = 3, min_gap = 6)$all_constraints_met
c(N = ramp$N, pfs_power = pfs$power, os_power = os$power, os_if_ia = os_ev[1] / os_ev[2])
```

Phase C: if power, timing or the OS IF at IA (> 85%) is off, present an N
sensitivity table from `N_grid()` alongside the other levers, then re-run.

---

## NPH Evaluation (design under PH, evaluate under NPH)

Events, boundaries and N come from the PH design. Only timing, AHR and power
change. Example PH design: OS events 395/478, efficacy Z 2.23/2.05, N = 835.

```r
suppressPackageStartupMessages(library(gsDesign2))
eta_os <- dropout_hazard(0.02)
enroll_rate <- define_enroll_rate(duration = c(3, 41), rate = c(5, 20))
fail_rate <- define_fail_rate(duration = c(3, Inf), fail_rate = c(0.05, 0.03),
                              hr = c(1.0, 0.7), dropout_rate = rep(eta_os, 2))
nph <- lapply(c(395, 478), function(d)
  expected_time(enroll_rate = enroll_rate, fail_rate = fail_rate, ratio = 1, target_event = d))
pw <- gs_power_npe(theta = -log(sapply(nph, `[[`, "ahr")),
                   info = sapply(nph, `[[`, "info"), info0 = sapply(nph, `[[`, "info0"),
                   upper = gs_b, upar = c(2.23, 2.05), lower = gs_b, lpar = c(-Inf, -Inf))
data.frame(events = c(395, 478), time = sapply(nph, `[[`, "time"), ahr = sapply(nph, `[[`, "ahr"))
total_power(pw)                 # cumulative table: last upper row, never the sum
```

`define_fail_rate(duration = ...)` takes interval lengths. When the control and
HR breakpoints differ, merge them into one set of intervals.

---

## Verification (`gsd_verification.R`)

One scenario per shell call (each `lrsim()` takes 30–120 s), for example
`Rscript verify_h1.R` then `Rscript verify_h0.R`. Each call saves its result
with `saveRDS`, and a final call builds the log. `run_lrsim()` applies the
futility rule for you: under H0 futility is disabled, and under H1 the design's
lower bounds are used.

```r
x <- gs_bounds(c(260, 520), alpha = 0.025, hr = 0.75, test.type = 4, beta = 0.1)
spec <- list(events = x$events, z_upper = x$z, z_lower = x$z_lower,
             lambdaC = hazard_from_median(12), hr = 0.75, eta = 0.001,
             gamma = c(15, 30, 30), R = c(3, 3, 18), ratio = 1,
             alpha = 0.025, power = x$power, times = NULL)
sim_h1 <- run_lrsim(spec, "H1", n_sim = 10000)      # verify_h1.R
sim_h0 <- run_lrsim(spec, "H0", n_sim = 10000)      # verify_h0.R
checks <- verification_checks(spec, sim_h1, sim_h0, label = "OS")
ver <- write_verification(checks, out_dir, "OS, 1 IA + FA", n_sim = sim_h1$n_sim)
ver$all_pass
```

Multi-hypothesis designs need one `spec` per hypothesis (gated ones at full
alpha, subgroup ones with `prevalence`). `rbind` their checks before
`write_verification()`. For NPH, add a spec with `S` and piecewise `lambdaC`
and compare it to the analytical NPH power. Then store the result with
`update_results(out_dir, verification = ver, n_sim = ver$n_sim)`, so the report
shows the number of simulations actually run.

---

## Report and Delivery Gate

```bash
cp <skill_dir>/scripts/gsd_report_template.py <out_dir>/gsd_report.py
python <out_dir>/gsd_report.py <out_dir>
python <skill_dir>/scripts/check_deliverables.py <out_dir>
```

Extend `gsd_report.py` for design-specific sections with `j("key")` lookups
only. `check_deliverables.py` fails on any design value typed into the script.

---

## Optional: Event and Enrollment Prediction with `eventPred`

`eventPred` works in days (`daily = monthly / 30.4375`). `predictEvent()` takes
the arms from `newSubjects` and the per-arm `event_fit` list. It does not accept
`ngroups`/`alloc`, which belong to `predictEnrollment()`. See the package
documentation for the full call.
