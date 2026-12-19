# Run-Stage Boundary Recalculation (Actual Event Counts)

Use this when the user answered Q0 with **B) recalculate boundaries at a
database lock**. Database locks fall on calendar cutoff dates, so observed
event counts almost never equal the planned targets. This procedure recomputes
boundaries at the **observed** counts so that total type I error stays exactly
alpha. It applies only when hypotheses, populations, looks and spending
functions are unchanged. An outcome-driven change is an adaptive design and out
of scope.

## The method (what `lock_boundaries()` computes)

Notation: one-sided `alpha`, spending function `f(.)`, planned final target
`D_plan`, observed events at look k `d_k`, efficacy bounds `u_k` (log-rank Z).
Correlations always use observed counts: `rho_jk = sqrt(min(d_j, d_k) / max(d_j, d_k))`.

- **Interim (Scenario 1):** `t_k = d_k / D_plan`. The trial is not over, so the
  IF stays anchored to the planned final target, and an overrun can push `t_k`
  above the planned IF. The incremental spend is `alpha * (f(t_k) - f(t_{k-1}))`.
- **Final (Scenario 2):** `t_K := 1` and the FA spends all remaining alpha.
  - Overrun (`D > D_plan`): `u_K` rises slightly.
  - Underrun (`D < D_plan`): `u_K` falls slightly. This is valid only if the
    early final analysis followed a pre-specified, non-informative rule.

`lock_boundaries()` refuses the cases where this is not valid, and its error
message is the answer to give the user:
- an interim at `t_k >= 1`, which exhausts the spending;
- an observed interim above a later planned look, which means re-planning the
  future targets;
- binding futility, where the lower bounds enter the crossing probabilities;
- H0 crossing probabilities that do not reproduce the spend.

## Inputs to collect (one at a time, after Q0 = B)

1. Hypothesis(es) at this lock, with each one's planned event targets for every
   analysis.
2. The observed event count at each completed look, including this lock.
3. Whether this lock is an interim or the final analysis.
4. Alpha for each hypothesis at this lock. Use the protocol's initial alpha, or
   the alpha after graph updates if a hypothesis was already rejected.
5. The protocol's spending function and its parameter.
6. Futility: none, non-binding, or binding.
7. Allocation ratio, and HR0 if this is a non-inferiority test.

Confirm them in a table before computing.

## `gsd_recalc.R`

```r
skill_dir <- Sys.getenv("GSD_SKILL_DIR", "group-sequential-design")
source(file.path(skill_dir, "scripts", "gsd_lib.R"))
out_dir <- file.path(tempdir(), "gsd_recalc"); dir.create(out_dir, showWarnings = FALSE)

# Planned: IA at 250 events, FA at 500 (LD-OBF, one-sided 0.025).
ia <- lock_boundaries(planned = c(250, 500), observed = 290, alpha = 0.025, sfu = sfLDOF)
fa <- lock_boundaries(planned = c(250, 500), observed = c(290, 540), alpha = 0.025,
                      sfu = sfLDOF, final = TRUE)
writeLines(format_lock_table(fa))
jsonlite::write_json(list(hypotheses = list(list(name = "OS", alpha = 0.025, final = TRUE, table = fa))),
                     file.path(out_dir, "gsd_recalc.json"), pretty = TRUE, auto_unbox = TRUE, digits = NA)
```

For HSD spending, pass `sfu = sfHSD, sfupar = -4`. Then run
`python <skill_dir>/scripts/check_deliverables.py <out_dir> --recalc`.

**Multiple hypotheses at one lock:** each hypothesis has its own observed count
and its own `D_plan`, so call `lock_boundaries()` once per hypothesis. If a
hypothesis is rejected, update the graph with `graphicalMCP::graph_update()`
and recompute the downstream hypotheses at the updated alpha. Never reuse the
design-time alphas.

**Conditional power for the DSMB (optional):** call
`gsCP(x = <planned design>, theta = drift(hr), i = k, zi = <observed Z>)` on
the design with the **planned** final information.

## Output table format

| Analysis | Events (planned) | Events (observed) | IF | Alpha spent (cum.) | Z boundary | HR boundary |
|----------|-----------------|-------------------|----|--------------------|------------|-------------|
| IA1      | 250             | 290               | 0.58 | 0.00325          | 2.721      | 0.726       |
| FA       | 500             | 540               | 1.00 | 0.02500          | 1.981      | 0.843       |

`format_lock_table()` prints this table. Show planned and recalculated values
side by side, and state that total spend = alpha (checked inside
`lock_boundaries()`). Never silently replace the planned boundaries in a
deliverable.

## SAP pre-specification checklist

1. Spending functions and their parameters are fixed at design time and do not
   change at lock.
2. IF convention: interims spend at `d_k / D_plan`. The FA is at `t = 1` and
   receives all remaining alpha, which covers both overrun and underrun.
3. The number of analyses, their target information, and the
   min-follow-up/min-gap constraints that make overruns expected.
4. Who does the recalculation (the unblinded statistician) and the blinded
   DSMB reporting format.
5. Total type I error is re-partitioned, never increased.
