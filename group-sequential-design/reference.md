# Group Sequential Design: Judgment Guide

Read this file after the inputs are confirmed (step 4). It covers the choices
the code cannot make for you: which strategy to propose, what to show the user,
and how the report reads. The mechanical rules are enforced by `scripts/gsd_lib.R`.
This includes the drift, k = 1, fixed-N `gsSurv`, the power summation, the
Rule 3 gating, the lrsim futility rule and the lock procedure.

## Contents
1. Spending functions
2. Multiplicity strategies and multi-population design
3. Choosing the right tool
4. IA timing: design-time driver vs run-time trigger
5. N-first levers
6. Handling over-powered hypotheses
7. Design iteration guardrails
8. Beta-spending futility (what to tell the user)
9. NPH: design under PH, evaluate under NPH
10. Analysis framework
11. Report output format
12. Reference documents

---

## 1. Spending Functions

| Function | R object | Parameter | Behavior |
|----------|----------|-----------|----------|
| Hwang-Shih-DeCani | `sfHSD` | gamma | −4 conservative (OBF-like); −2 moderate; 0 Pocock-like |
| Lan-DeMets O'Brien-Fleming | `sfLDOF` | none | Very conservative early; almost all alpha at the final |
| Lan-DeMets Pocock | `sfLDPocock` | none | Uniform spending |
| Kim-DeMets | `sfPower` | rho | 3 is OBF-like; 1 is Pocock-like |

Protocol precedents:
- KN564 DFS/OS: `sfLDOF` efficacy with HSD −6 non-binding futility.
- KN426 PFS: HSD −2 with HSD −6 futility.
- KN426 OS: linear + HSD −4 (Haybittle-Peto type).

## 2. Multiplicity Strategies and Multi-Population Design

The precedent strategies:
- **Fixed sequence** (KN564): test the first hypothesis at full alpha, and the
  next only after it is rejected.
- **Alpha split with graphical reallocation** (KN426).
- **Complex graphs** (KN048): 10+ hypotheses across populations × endpoints ×
  arms, with event counts that are pre-specified.

For **non-inferiority**, the null is HR ≥ HR0 (the margin). Pass `hr0` to
`gs_bounds()`. The Z boundaries are unchanged.

### Choosing Between Step-Down and Alpha Split
- **Step-down** fits when there is strong prior belief that the subpopulation
  benefits more (a validated predictive biomarker). The subpopulation gets the
  full alpha and drives N, and the overall population is usually over-powered.
- **Alpha split** fits when that belief is uncertain. It hedges by letting each
  population succeed independently.

### Alpha Allocation in Alpha-Split Designs
Give **more alpha to the subpopulation**:
- it has fewer events because of prevalence, while the overall population can
  reach power with less alpha;
- this balances power and usually reduces the N needed by the bottleneck.

If the subgroup's HR is much stronger, a more even split may be fine. Strong
confidence in subgroup superiority, though, argues for step-down instead.

### Alpha Recycling Priority Rules (use them to propose the transition matrix)
1. **OS > PFS within a population.** PFS rejection passes alpha to OS in the
   same population. There is one clear destination, so propose a weight of 1.0.
2. **OS positive → OS in the next population.**
3. **Never route alpha to a gate prerequisite** (step-down only).
   `validate_multiplicity(gate_prereqs = ...)` rejects these. Alpha split has
   no gates.
4. **Split freed alpha** when several hypotheses could benefit (e.g. OS-ITT
   rejected → 0.5 PFS-sub + 0.5 PFS-ITT).
5. **1.0 vs 0.999/0.001.**
   - Use 1.0 when exactly one recipient is intended, or when only one is
     possible.
   - Use 0.999/0.001 when several could benefit. The epsilon keeps the graph
     connected.
   - Always confirm a 1.0 weight with the user.

**The epsilon destination is the user's call.** Present both options:
- to PFS-sub: fewer events there, so the boost matters more;
- to PFS-ITT: locks in both co-primaries in the ITT first.

In step-down designs the epsilon still matters for gated hypotheses, because it
cascades once their gates open.

**Example: step-down, 2 populations, PFS + OS.** Initial alpha is H1 (PFS-sub)
0.005 and H3 (OS-sub) 0.020, with H2 and H4 at 0. The gates: H4 needs H3; H2
needs H3 and H4.

| From \ To | H1 | H2 | H3 | H4 |
|-----------|----|----|----|----|
| H1 (PFS-sub) | — | 0 | 1.0 | 0 |
| H2 (PFS-ITT) | 1.0 | — | 0 | 0 |
| H3 (OS-sub) | 0 | 0 | — | 1.0 |
| H4 (OS-ITT) | 0.5 | 0.5 | 0 | — |

**Example: alpha split, 2 populations, PFS + OS.** Initial alpha is H1 0.003,
H2 0.002, H3 0.015, H4 0.005. There are no gates.

| From \ To | H1 | H2 | H3 | H4 |
|-----------|----|----|----|----|
| H1 (PFS-sub) | — | 0 | 1.0 | 0 |
| H2 (PFS-ITT) | 0 | — | 0 | 1.0 |
| H3 (OS-sub) | 0.001 | 0 | — | 0.999 |
| H4 (OS-ITT) | 0 | 0.001 | 0.999 | — |

**Multiplicity diagram:** show all weights, including 1. For 10+ hypotheses,
place labels 30% or 70% of the way along the arrows to avoid overlaps.

## 3. Choosing the Right Tool

| Need | Use | Why |
|------|-----|-----|
| Events and N from survival assumptions, single population | `gssurv_fixed_N()` | N stays the user's choice |
| Boundaries at known events | `gs_bounds()` | Any k, NI, futility |
| Subgroup events and N | `schoenfeld_events()` + `gs_inflation()` + `n_from_events()` | `gsSurv`/`nSurv` size the subgroup as the whole trial (up to 1/prevalence too large) |
| Piecewise control hazard with a constant HR | `schoenfeld_events()` | Lachin-Foulkes in `nSurv` can badly overestimate events (782 vs 477) |
| Events at any calendar time | `expected_events()` / `events_at()` | Uses `eEvents()` per arm, including during enrollment. Supply absolute hazard breakpoints in `S` |
| HR bounds of a `gsSurv` design | `hr_bounds_gssurv()` | Uses `gsHR()` with fitted information and allocation before rounding |

## 4. IA Timing: Design-Time Driver vs Run-Time Trigger

An analysis happens at the **latest** of these constraints:
- the trigger endpoint's event target;
- min follow-up (IA1 only);
- the min gap from the previous analysis;
- a non-triggering endpoint's power target at its last look.

`resolve_analysis_times()` returns that time and the binding constraint.

- **Design-time driver:** why the analysis is planned when it is. It goes in
  the report narrative.
- **Run-time trigger:** the event count at that time (`events_at()`). It goes
  in the protocol and in the IA/FA plan table. Example: "IA triggered by 609
  PFS events (exceeds the 80% IF target of 559 because min follow-up is
  binding)."

An IF applies only to a multi-look **triggering** endpoint. When a trigger
changes, ask for a new IF.

## 5. N-First Levers

- **Phase A:** use Schoenfeld events per hypothesis (`estimate_min_N()` is a
  rough guide only), then pick a starting N inside the user's range.
- **Phase B:** design at that fixed N.
- **Phase C:** if power, timing, OS IF or the N range fail, present N
  alongside the other levers: alpha reallocation, power target, enrollment
  rate.

Two effects to explain to the user:
- **High OS IF at the IA (> 85%):** raising N lowers it. The PFS-triggered IA
  comes earlier, so fewer OS events have accrued, and the FA adds real
  information. In short-survival diseases this effect is large. Example from
  2L SCLC: +17% patients (520 → 610) moved the FA from 47.8 to 35.0 months.
- **Gaps too short** (events accrue faster than the min gap allows): *reducing*
  N widens the gaps. Show the power cost in a sensitivity table.

Soft constraint: a design that exceeds the N limit by under 5% but gives much
better timing should be presented as the recommended option, next to the
constrained one.

## 6. Handling Over-Powered Hypotheses

- **A) Increase its alpha** by taking it from a donor. Best when the hypothesis
  is close to target (91–93%).
- **B) Accept derived power:** stop targeting it and let other hypotheses drive
  the timing. Best when it is well above target (95%+).
- The two can be combined.

Only hypotheses that have initial alpha own alpha to give. Never flag a gated
hypothesis (initial alpha 0) as over-powered. Always show the current-vs-proposed
table at the same N (SKILL.md step 6b).

## 7. Design Iteration Guardrails

A structural change can turn a derived parameter into a free one. Ask before
re-deriving:
- **An endpoint loses looks** (e.g. merged IAs leave PFS with one look): its
  power becomes the user's choice. Offer 80/85/90% or "let it be derived".
- **The trigger changes:** re-confirm the IF targets.
- **The set of hypotheses changes:** re-confirm the alpha split and the
  transitions.

## 8. Beta-Spending Futility (what to tell the user)

- **Binding futility (test.type 3):** events are inflated. HSD −2 adds about
  6%, −6 about 1%, −20 about 0%.
- **Non-binding futility (test.type 4):** alpha is computed ignoring futility,
  but power assumes futility stopping. Events still rise, by about 5% at −2,
  3% at −4 and 0.5% at −20. Actual alpha is slightly below nominal, which is
  conservative.
- **Futility boundary set under the null:** no inflation.
- `gs_bounds()` reports both `power` (with futility) and `power_no_futility`.
  Compare a simulation only with the matching one.

## 9. NPH: Design Under PH, Evaluate Under NPH

Never size directly under NPH (e.g. with `gs_design_ahr()` or
`lrsamplesize()`). Doing so changes events and N together and can collapse the
IA plan.

- **What stays fixed from the PH design:** the event targets, Z boundaries and
  N.
- **What changes:** timing, the AHR (an event-weighted geometric mean of the
  piecewise HRs), and power.

Use `expected_time()` at the exact PH event targets. Present analytical values
in the comparison table and simulation only as verification. Show only what
changes: timing, AHR and power.

**Power assessment:**

| Power loss vs PH | Meaning |
|------------------|---------|
| Within 2 pp | Robust |
| 2–5 pp | Flag it and present options |
| Over 5 pp | The PH design does not fit these NPH assumptions |

**NPH options** (SKILL.md 7b):
- **Add a look for the NPH endpoint.** This suits a large gap between analyses
  when the AHR improves over time. Choose the timing by the NPH endpoint's
  power: compare events, AHR and power at each candidate time. Example: PFS
  54% → 72% when also tested at IA2.
- **Reallocate alpha** from an over-powered endpoint.
- **Increase N.** This has a modest effect.
- **Reduce N to push analyses later.** This is effective for a short delay
  with a much better late HR. Example: N 700 → 620 moved the FA 6–12 months
  later and gained 5–8 pp of power.
- **Relax binding min follow-up or min gap constraints.**
- **Accept lower power** when NPH is only a sensitivity analysis.

**Piecewise control median:** solve S(t) = 0.5. Example: λ = 0.05 on [0, 12)
and 0.03 after gives S(12) = 0.549, so the median is 12 + log(0.549/0.5)/0.03
= 15.1 months.

## 10. Analysis Framework

Use this both for interpreting a protocol and for a new design. Work through
the five perspectives in order:
1. **Hypotheses and assumptions.** For each hypothesis: endpoint, population,
   superiority or NI, control median, HR, HR0, dropout. Also the population
   structure, prevalences and allocation.
2. **Multiplicity.** Initial alpha, fixed-sequence chains, cross-chain weights,
   and the diagram.
3. **IA plan.** Analyses, endpoints tested at each, triggers, timing, events
   per endpoint × population, and the decisions made at each.
4. **Boundaries.** Spending per hypothesis, futility, and Z/p/HR at each look.
   Give these at initial alpha and at gated or full alpha. An efficacy HR above
   1 means something is wrong.
5. **Sample size and power.** Power at allocated and full alpha, final events,
   N vs required events, and sensitivity to a worse HR.

## 11. Report Output Format

### Output Directory
Name it `output/gsd_{disease}_{endpoints}_{YYYYMMDD}/` (e.g.
`gsd_1l_mnsclc_pfs_os_20260327`). Every output goes in it:
- `gsd_design.R`: the design script (sources `gsd_lib.R`)
- `gsd_results.json`: the R → Python bridge, written by `write_results()`
- `multiplicity_diagram.png`: written by `plot_multiplicity()`
- `gsd_verification.R`, and `verify_*.R` for each scenario
- `gsd_verification_log.md`: written by `write_verification()`
- `gsd_report.py` and `gsd_report.docx`
- optional: `boundary_plot.png`, `enrollment_prediction.png`, `event_prediction.png`

### Report Sections (in order)
Use flat numbering (1, 2, 3, ...). Put the title in a plain formatted paragraph.
1. **Design Assumptions:** a Parameter | Value table.
2. **Interim/Final Analysis Plan.**
3. **Multiplicity Strategy:** description, diagram, reallocation rules.
4. **Efficacy and Futility Boundaries:** one subsection per endpoint.
5. **Sample Size and Power Summary:** narrative, sample size table, power table.
6. **Design Assessment:** Strengths / Limitations and Considerations /
   Potential Improvements. Derive it entirely from the JSON with conditional
   logic. Checks to include:
   - IA spacing over 6 months.
   - Power balance. Only hypotheses with initial alpha can donate.
   - Whether the futility thresholds are actionable.
   - Whether enrollment is a bottleneck.
   - The cascade benefit.
   - Do not suggest "a later IA to improve OS IF" when a different endpoint
     triggers the IA.
   - Do not report algorithm intermediates (e.g. `estimate_min_N`) as
     limitations.
   - IA boundary stringency: stringent if HR < 0.70 or cumulative IA power
     < 50%; lenient if HR > 0.85 or power > 80%; otherwise moderate. List it as
     a limitation only if it is stringent (`classify_ia_stringency()` in the
     template).

### Boundary Table Format
- **Efficacy only:** Analysis | IF | N | Events | Z boundary | p eff. (1-sided) | HR at boundary | Cum. power (H1) | Cum. alpha (H0)
- **With futility:** Analysis | IF | N | Events | Z eff. | Z fut. | p eff. (1-sided) | HR eff. | HR fut. | Cum. power (H1) | Cum. alpha (H0)

Cum. alpha (H0) is the nominal spend (`gs_bounds()$cum_alpha`), not the
futility-adjusted crossing probability.

### IA/FA Plan Table Format
Use one combined table:

| Analysis | Endpoints Tested | Trigger (run-time) | PFS Events | OS Events | OS IF | Timing (months) | Design-time Driver | Purpose |

Add a footnote whenever the driver is not the trigger's IF target.

### Sample Size and Power Summary
- **Narrative:** N, N per arm, enrollment schedule and duration, study
  duration, min follow-up.
- **Sample size table:** for multi-population designs, add the subgroup N
  (= N × prevalence).
- **Power table:** Endpoint | Total Events | Allocated Alpha | Power at
  Allocated Alpha | Power at Full Alpha (0.025).

### JSON Fields the Template Reads
- **Required (`write_results()`):** `disease_setting`, `endpoints`, `total_N`,
  `min_followup`, `min_gap`, `feasible_range`, `power_target`, `n_sim`,
  `timing_checks`.
- **Read when present:** `randomization`, `alpha`, `ctrl_median_{os,pfs,dfs}`,
  `hr_{os,pfs,dfs}`, `N_per_arm`, `enroll_duration`, `study_duration`,
  `efficacy_spending`, `futility_spending`, `futility_type`, `dropout_annual`,
  `hypotheses`, the per-endpoint boundary arrays (`os_z_upper`, `os_hr_upper`,
  `os_cum_power`, `pfs_*`, ...), `sensitivity_table`,
  `alpha_reallocation_comparison` and `verification`.
- **Named R vectors become JSON arrays:** index them by position in Python.

## 12. Reference Documents

These are not distributed, because of publisher terms. Keep them locally under
`references/` if needed:
- the gsDesign Technical Manual;
- the KN426 / KN564 / KN407 / KN048 protocol text;
- the gsDesign, gsDesign2, lrstat and eventPred documentation.
