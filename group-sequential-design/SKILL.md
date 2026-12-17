---
name: group-sequential-design
description: >
  Design group sequential clinical trials for survival endpoints (OS, PFS, DFS) with interim analyses,
  spending functions, boundaries, multiplicity, and event/enrollment prediction. Also recalculates
  interim and final-analysis boundaries when actual event counts at a database lock differ from plan
  (overrun/underrun). Triggers on: Phase 3 trial design, sample size/events for survival endpoints, alpha spending, group sequential design, interim analysis planning, enrollment/event timeline prediction, or boundary recalculation at actual event counts for clinical trials.
license: MIT
compatibility: R >= 4.1 with gsDesign >= 4.0; lrstat for verification.
---

## Scope and workflow

Use for fixed hypotheses, survival endpoints, planned analyses and pre-specified spending. Stop for outcome-driven changes to sample size, arms, populations, hypotheses or randomization. Clarify ambiguous adaptation. At database lock skip design intake and use the lock procedure below.

## Planning

Ask one missing input at a time, without inventing defaults. Confirm the disease/setting, populations and hypotheses, allocation, control survival, benefit, alpha and multiplicity, analysis triggers and fractions, spending family, power, futility, accrual ramp, feasible N, dropout, follow-up and gaps. Summarize for confirmation; skip confirmation for automated or already confirmed inputs.

For fixed N derive event timing from accrual and survival, not vice versa. Enforce enrollment end plus minimum follow-up and between-look gaps; warn before accepting an interim during enrollment. Recompute actual events if calendar constraints bind. Distinguish power-driven sizing from power at fixed events. Show binding constraints and trade-offs, including any infeasible N. Keep non-proportional hazards as sensitivity analyses of the fixed PH design.

For one-sided efficacy-only 1:1 PH designs with supplied cumulative events, HR and spending function:

```r
library(gsDesign)
plan <- function(events, hr, alpha, spending) {
  k <- length(events)
  d <- gsDesign(k=k, test.type=1, alpha=alpha, sfu=spending,
                n.I=events, maxn.IPlan=events[k], delta=log(1/hr)/2)
  list(events=d$n.I, upper=d$upper$bound, power=sum(d$upper$prob[,2]))
}
```

For multiple hypotheses confirm gates, alpha allocation and recycling. Validate transitions before computing boundaries; never route alpha to a gate prerequisite. Use actual subgroup prevalence; derive non-triggering information at the shared analysis time. For a complete new design verify H1 power, H0 error, events and timing by independent lrstat simulation before delivery. Investigate discrepancies. Keep scripts, results JSON, verification and report together; source reported values from computed results.

## Database lock

Require unchanged hypotheses and pre-specified non-informative timing, independent increments and information proportional to events. Confirm the protocol spending function and alpha. Stop if an interim exhausts alpha; resolve non-increasing counts before continuing. Binding futility requires lower boundaries in crossing probabilities. Recalculate per hypothesis and update multiplicity weights after rejections.

Example for efficacy-only LD-OBF:

```r
library(gsDesign)
# Planned: IA at 250 events, FA at 500 events, LD-OBF. Lock yields 290 events.
x_ia <- gsDesign(
  k = 2, test.type = 1, alpha = 0.025,
  sfu = sfLDOF,
  n.I = c(290, 500),        # observed at IA1, planned remaining
  maxn.IPlan = 500          # IF denominator stays D_plan
)
u1_obs <- x_ia$upper$bound[1]   # = qnorm(1 - sfLDOF(alpha=0.025, t=290/500)$spend)
spend_cum <- sfLDOF(alpha = 0.025, t = 290 / 500)$spend   # cumulative spend PROBABILITY
D_obs <- 540
fa <- gsDesign(
  k = 2, test.type = 1, alpha = 0.025,
  sfu = sfPoints,
  sfupar = c(spend_cum / 0.025, 1),   # CUMULATIVE alpha fractions; last MUST be 1
  n.I = c(290, D_obs),
  maxn.IPlan = D_obs                  # FA at t = 1 by definition
)
u2_obs <- fa$upper$bound[2]
achieved <- gsProbability(k=2, theta=0, n.I=fa$n.I, a=rep(-Inf,2), b=fa$upper$bound)$upper$prob[,1]
stopifnot(abs(fa$upper$bound[1]-u1_obs)<1e-6, abs(sum(achieved)-0.025)<1e-6)
```

Common evaluation traps: total power of a fixed-boundary design is the LAST cumulative row of
the upper crossing-probability matrix (gsProbability, gs_power_ahr), never the sum of per-look
increments; interim spending keeps the planned FA denominator while the final analysis sits at
t = 1 on observed events.

Report planned and actual events, spending times, cumulative spend, Z and applicable HR boundaries side by side. Verify total spend before release.
