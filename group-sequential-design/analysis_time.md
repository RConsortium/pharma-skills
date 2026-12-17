# Run-Stage Boundary Recalculation (Actual Event Counts)

The design workflow computes boundaries at **planned** event targets. In practice, database
locks happen on calendar cutoff dates: the observed event count at an interim or final
analysis is almost never the planned target (events accrue during the data-cleaning lag
before lock, or accrue faster/slower than assumed). This procedure recomputes boundaries at
the **observed** event counts so the total type I error stays at alpha under the canonical
joint distribution (information proportional to event counts, non-informative analysis timing).
It applies to
standard group sequential designs only — the set of hypotheses, populations, and the spending
function must be unchanged (adaptive changes remain out of scope).

## When to use

Trigger this procedure when the user provides actual event counts from a database lock —
e.g. "the IA data cut has 290 PFS events, planned was 250 of 500", "final analysis overran
the target", "recalculate the boundary at the actual events", "events accumulated by the
cutoff date differ from the protocol plan".

## The two scenarios

Notation: total one-sided type I error `alpha`; spending function `f(.)` (LD-OBF, HSD, ...);
planned final-analysis event target `D_plan` (fixed in the protocol); observed events at
look k `d_k`; efficacy boundaries `u_k` on the log-rank Z scale; canonical joint distribution
with independent increments `B_k = Z_k * sqrt(d_k)` and

```
rho_jk = Corr(Z_j, Z_k) = sqrt( min(d_j, d_k) / max(d_j, d_k) )     <- square root of the event ratio
```

All correlations used below are built from **observed** event counts.

### Scenario 1 — interim analysis (IF anchored to the planned final target)

The trial is not over, so the information fraction at look k is measured against `D_plan`,
no matter how many events actually accrued:

```
t_k     = d_k / D_plan                    (overrun: t_k may exceed the planned IF)
alpha_k = alpha * ( f(t_k) - f(t_{k-1}) )  (incremental spend; t_0 = 0)
```

`u_k` solves the sequential equation under H0 (MVN with correlations from observed counts):

```
P_H0( Z_1 < u_1, ..., Z_{k-1} < u_{k-1}, Z_k >= u_k ) = alpha_k
```

At look 1 this is simply `u_1 = qnorm(1 - alpha * f(t_1))` (see self-check anchors below).

**Key asymmetry:** the IF uses **D_plan** in the denominator, but the MVN correlations use
the **observed** d's. Only the final analysis renormalizes information to 1.

### Scenario 2 — final analysis (t := 1, all remaining alpha)

At the actual lock the observed final event count is `D = d_K` (overrun if > D_plan,
underrun if <). The FA is at full information by definition, `t_K := 1`, and receives all
unspent alpha:

```
alpha_K = alpha - sum_{k<K} alpha_k
```

`u_K` solves the K-variate orthant equation under the MVN with observed-count correlations:

```
P_H0( Z_1 < u_1, ..., Z_{K-1} < u_{K-1}, Z_K >= u_K ) = alpha_K
```

- Overrun (D > D_plan): u_K rises slightly — the interims carry less correlation
  (rho_kK = sqrt(d_k / D_obs) shrinks as D grows), so more of the FA's marginal probability
  mass is reachable without crossing.
- Underrun (D < D_plan): u_K falls slightly — higher correlation with the interims
  conditions away more of the Z_K distribution. The underrun rule (t := 1, spend all
  remaining alpha) is valid only when the early final analysis follows a pre-specified,
  non-informative rule (not chosen after seeing the treatment effect).
- Total spend over all looks equals alpha, for either D. Verified ordering: with interim
  spend fixed at d1 = 290, u2 = 1.97438 (D = 460) < 1.97797 (D = 500) < 1.98107 (D = 540).

## gsDesign (>= 4.0) implementation

`gsDesign()` accepts observed information directly via `n.I` + `maxn.IPlan`; `sfPoints` is
the escape hatch that injects an arbitrary **cumulative** alpha-spend sequence at the FA.
Note: the old gsDesign 3.x `update()` method was removed in 4.x — do not use it.

### Recalculate the current interim boundary

Build the design with observed counts for completed looks and planned counts for future
looks, keeping `maxn.IPlan = D_plan`:

```r
# Planned: IA at 250 events, FA at 500 events, LD-OBF. Lock yields 290 events.
x_ia <- gsDesign(
  k = 2, test.type = 1, alpha = 0.025,
  sfu = sfLDOF,
  n.I = c(290, 500),        # observed at IA1, planned remaining
  maxn.IPlan = 500          # IF denominator stays D_plan
)
u1_obs <- x_ia$upper$bound[1]   # = qnorm(1 - sfLDOF(alpha=0.025, t=290/500)$spend)
```

### Recalculate the final-analysis boundary at the actual D

Convert the interim spend into cumulative alpha **fractions** and append 1:

```r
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
```

If an observed interim exceeds the *next planned* look's event count, the remaining planned
`n.I` tail is no longer monotone (e.g. `n.I = c(410, 400, 500)` errors); re-plan the future
look counts so `n.I` is strictly increasing before calling `gsDesign()`.

Gotchas (all verified against gsDesign 4.0.0):

- `sfupar` for `sfPoints` holds **cumulative** alpha fractions (like `f(t)`), NOT
  per-look increments. `sfupar = c(0.2, 0.8)` spends 0.005 then 0.015 — total 0.02, not
  0.025. For the FA use `cumulative_fraction, ..., 1.0`.
- The achieved H0 crossing probabilities are read with
  `gsProbability(k = K, theta = 0, n.I = n_obs, a = rep(-Inf, K), b = u)$upper$prob[, 1]`
  (theta = 0 under H0; column 1 gives per-look crossing probabilities). Requires
  gsDesign >= 4.0: gsDesign 3.11.0 errors on `-Inf` bounds ("NA/NaN/Inf in foreign
  function call"); on 3.x use `a = rep(-20, K)`, which is numerically identical on 4.0
  (verified: both give 0.003249372 / 0.021750628).
- Non-binding futility (`test.type = 4`) leaves efficacy boundaries identical to
  `test.type = 1` (alpha computed ignoring futility) — verified. To re-derive futility
  boundaries at the observed IF in the same call you must pass `beta` **and** the planned
  design's `delta` (e.g. `delta = x_planned$delta`); without `delta` the lower bound
  collapses onto the upper bound. Verified with `delta = 0.178337`: efficacy stays
  2.7215/1.9811 while futility recomputes 1.2156 -> 1.1586 as D goes 500 -> 540.
  With **binding** futility the efficacy equation above is not exact — the lower
  boundaries must enter the crossing probability.
- `sfX$spend` is already multiplied by alpha (cumulative probability), not a fraction.

### Self-check anchors (gsDesign 4.0.0, alpha = 0.025, LD-OBF, planned 250/500)

| Case | Result |
|------|--------|
| IA observed d1 = 290 | u1 = 2.72149 = qnorm(1 - spend) |
| FA observed D = 540 | u2 = 1.98107; achieved FA spend 0.021751 = remaining alpha; total = 0.025000 |
| FA observed D = 460 | u2 = 1.97438; total spend = 0.025000 (u_K falls as sqrt(d1/D) correlation rises; 460 < 500 < 540 in u2) |
| 3-look planned 250/400/500, observed 290/370/540 | sequential IA2 boundary 2.40051 equals the FA-recompute boundary (recursion consistency) |

If your run deviates materially from these relations (total spend != alpha, interim spend
redone at a renormalized IF), stop and debug.

### Conditional power at the interim (optional, for DSMB context)

```r
# x_ia = the interim design from Scenario 1 (planned FA information)
z_obs <- 2.0  # placeholder: observed Z at the interim from the lock
gsCP(x = x_ia, theta = log(1/0.7)/2, i = 1, zi = z_obs)  # $upper$prob[1,1] = P(cross FA | Z_1 = zi)
```

Use the design drift `theta = log(1/HR)/2` (per unit information) for conditional power
under the design alternative. Use the design with the **planned** final information (the
observed D is not known at the interim); leave `r` at its default (it is the integration
grid size, default 18 — not a look index; verified exact vs closed form for k = 2).

## Multiple hypotheses at one lock

At a shared cutoff date each hypothesis has its own observed event count (per endpoint x
population) and its own `D_plan`. Recalculate each hypothesis independently with its own
`n.I` vector. If a hypothesis is rejected at the interim, update the multiplicity graph with
`graphicalMCP::graph_update()` and recompute downstream boundaries at the weights returned
by the update — do not reuse design-time alphas.

## SAP pre-specification checklist

A protocol/SAP using this procedure should state:

1. Spending functions and their parameters are fixed at design; none may change at lock.
2. IF convention: interims spend at `d_k / D_plan`; the FA is at `t = 1` and receives all
   remaining alpha (covers overrunning and underrunning the final analysis).
3. Number and target information of analyses, and the min-follow-up/min-gap constraints that
   make overruns expected.
4. Who performs the recalculation (unblinded statistician), blinded DSMB reporting format.
5. Total type I error is re-partitioned, never increased.

## Guardrails

- Do **not** renormalize the interim IF to an anticipated final count (e.g. d_k / expected
  D_obs) — only the planned FA target defines interim IF.
- Correlations are the **square root** of the event ratio: an interim at half the final
  information has rho = 0.707, not 0.5.
- Overrun with `t_k >= 1` at an interim: the spending function has been fully exhausted;
  no alpha remains for later looks. Flag it, stop, and involve a statistician.
- Recalculation preserves the design's hypotheses, populations, and looks. If the sponsor
  wants to change any of those because of interim results, that is an adaptive design —
  out of scope (see scope check in SKILL.md).
- Always report the planned-vs-actual table below; never silently substitute recalculated
  boundaries for planned ones in deliverables.

## Output table format

| Analysis | Events (planned) | Events (observed) | IF | Alpha spent (cum.) | Z boundary | HR boundary |
|----------|-----------------|-------------------|----|--------------------|------------|-------------|
| IA1      | 250             | 290               | 0.58 | 0.00325          | 2.721      | 0.726       |
| FA       | 500             | 540               | 1.00 | 0.02500          | 1.981      | 0.843       |

Show both planned and recalculated values side by side and state that total spend = alpha
by construction. For the HR column: these recalculated objects are plain
`gsDesign(n.I = ...)` designs, whose default `gsBoundSummary()` prints no HR rows (forcing
`deltaname = "HR"` on such objects emits sign-inverted values > 1) — use the canonical
1:1 superiority conversion `HR_bound = exp(-Z * 2 / sqrt(events))` (as in `examples.md` →
"Event-Driven Design with Pre-Specified Events"; for HR0 ≠ 1: `HR0 * exp(...)`). The
"always parse `gsBoundSummary()`" rule in `examples.md` applies to `gsSurv()` designs, where
the HR boundary is not a fixed function of Z and events; do not mix the two regimes.
