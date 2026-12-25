---
name: group-sequential-design
description: >
  Design group sequential clinical trials for survival endpoints (OS, PFS, DFS) with interim analyses,
  spending functions, boundaries, multiplicity, and event/enrollment prediction. Also recalculates
  interim and final-analysis boundaries when actual event counts at a database lock differ from plan
  (overrun/underrun). Triggers on: Phase 3 trial design, sample size/events for survival endpoints, alpha spending, group sequential design, interim analysis planning, enrollment/event timeline prediction, or boundary recalculation at actual event counts for clinical trials.
license: MIT
compatibility: >
  Requires R (>= 4.1) with gsDesign (>= 4.0), gsDesign2, lrstat, graphicalMCP (+ igraph),
  eventPred, ggplot2, jsonlite, and Python (>= 3.8) with python-docx.
  R packages must be installed before the design script can run; see README.md.
---

## How this skill is built

## Standard single-endpoint report

For confirmed, fixed integer event triggers (two or more looks), exponential
OS/PFS/DFS, equal allocation, and efficacy only or nonbinding HSD futility,
use this route for steps 6–10. Keep the custom workflow for other designs.
Create `out/gsd_design.R` with the following calls, substituting study inputs.

```r
source(file.path(Sys.getenv("GSD_SKILL_DIR", "skill"), "scripts", "gsd_lib.R"))
out <- Sys.getenv("GSD_OUT_DIR", "out")
dir.create(out, showWarnings = FALSE)
write_survival_design(out, setting = "Example", endpoint = "OS",
  events = c(340, 520), gamma = c(16, 30, 30), R = c(3, 3, 18),
  lambdaC = log(2)/12, hr = .75, eta = .001, alpha = .025, power = .90,
  sfu = sfLDOF, futility = NULL, min_followup = 0, min_gap = 0,
  final_followup = 0, n_sim = 10000)
```

Use monthly hazards and enrollment period lengths. For nonbinding futility,
set `futility` to the HSD gamma. Run `python <skill>/scripts/finish.py out`
from the study folder. This runs the design, generates and runs verification,
renders the Word tables and runs the delivery gate. It prints the key values.
No template edits are needed. On a timing conflict return to step 7.

Rules live in code. This file holds the workflow, the questions, and the
judgment calls.

| Layer | File | What it does |
|-------|------|--------------|
| Code | `scripts/gsd_lib.R` | Source it in every R script. Its functions stop with a message naming the fix when a rule is broken: alpha split, Rule 3 gating, drift, k = 1, futility needs beta, events N cannot supply, fixed-N `gsSurv`, power summation, timing constraints, the lrsim futility rule, lock recalculation, required JSON keys. |
| Checks | `scripts/check_deliverables.py` | The gate before delivery: required files, verification passed, timing accepted, report regenerated, no design value hardcoded in the report. |
| Checks | `tests/` | Library unit tests and every doc snippet executed. Run them after editing the skill. |
| Recipes | `examples.md` | One runnable recipe per design pattern. Read only the section you need. |
| Judgment | `reference.md`, `post_design.md`, `analysis_time.md` | Strategy choices, options to present to the user, and the lock procedure. |

Source `scripts/gsd_lib.R` once. It loads helpers on demand. For signatures use
`args(helper_name)` in R. For implementation details read only the relevant
file in `scripts/modules/` (events, boundaries, timing, multiplicity, lock,
verification or results).

If a library call stops, do what its message says. Do not copy the function into
the script, edit around it, or ask the user to accept a rule violation. The
exception is a timing constraint, where the user decides (step 7).

**Pacing: one artifact per turn.** Write a script and stop. Run it and stop.
Never bundle writing, running and reporting in one turn.

**Progress:** at step 6, create a task list using your environment's tool
(e.g. `TaskCreate`/`TodoWrite`), or a markdown checklist, with these items:
design script, timing check, verification, report, delivery gate.

**When context is compressed, keep:** settled decisions, then computed numbers
(events, boundaries, power, N), then pass/fail status. Drop tool logs.

---

## Workflow

0. **Scope check, then Q0.**

   In scope:
   - a fixed set of hypotheses;
   - survival endpoints (OS, PFS, DFS, EFS);
   - one or more nested populations;
   - pre-specified spending, futility and multiplicity graphs;
   - NPH as a sensitivity analysis of a PH design;
   - boundary recalculation at a database lock.

   Out of scope: stop and use the reply template below.

   | Pattern | Signals |
   |---------|---------|
   | Adaptive enrichment | "narrow the population if the subgroup responds", population selection at interim |
   | Sample size re-estimation | "increase N based on interim results", blinded/unblinded SSR |
   | Dose selection / seamless 2/3 | "pick the winner dose", "drop losing arms" |
   | Platform / master protocol | arms added or removed dynamically |
   | Non-survival primary endpoint | binary/continuous/count primary. If it sits alongside a survival co-primary, ask which endpoint drives the GSD |
   | Adaptive randomization | allocation updated from interim data |

   When it is ambiguous, ask: *"Will the set of populations or hypotheses
   being tested change based on unblinded interim data?"* Yes means out of
   scope. A biomarker subgroup plus ITT, both tested at fixed analyses, is in
   scope.

   > **This request is outside the scope of the group-sequential-design skill.** It supports standard GSD for survival endpoints with a fixed set of hypotheses, pre-planned analyses and pre-specified alpha spending. Your request appears to involve **[design type]**, which needs a different framework (inverse-normal combination tests, closed testing with combination functions, or platform-trial methods; tools: `rpact`, `ADDPLAN`, simulation). If I've misread and the hypotheses and analyses are fixed, tell me and I'll proceed.

   Then ask **Q0** (see Questions). If the answer is B (recalculation), skip
   steps 1–11 and follow "Run-Stage Recalculation" below.

1. **Create output subfolder.** Use the user's path if they give one.
   Otherwise, right after Q1, create
   `output/gsd_{disease}_{endpoints}_{YYYYMMDD}/` (rename it once the endpoints
   are known). Every output goes in it, including exploratory plots.
2. **Collect inputs.** Ask Q1–Q16 one at a time, in order.
3. **Summarize and confirm** using the confirmation table. Skip this step if
   the prompt says the inputs are confirmed or the run is automated.
4. **Read `reference.md`** for the strategy guidance on the user's choices.
5. **Read the matching section of `examples.md`** (see Pattern Selection).
6. **Write and run `gsd_design.R`.** Source `gsd_lib.R`. Follow the recipe
   with N first: fix N on the user's ramp (`enrollment_for_N`), derive event
   times, resolve each analysis time with `resolve_analysis_times()`, take the
   run-time triggers from `events_at()`, then compute boundaries. For
   multi-hypothesis designs, call `validate_multiplicity()` before any
   boundary and `plot_multiplicity()` for `multiplicity_diagram.png`. Save with
   `write_results()`.

   6b. **Over-powered hypotheses.** Flag any hypothesis more than 3 pp above
   its power target. Suggest moving alpha **from** it **to** the hypothesis
   with the least margin. Show a current-vs-proposed table at the same N:
   alpha, power per hypothesis, Z boundaries, events, IA/FA timing. Store it
   in `gsd_results.json` as `alpha_reallocation_comparison`. The options are
   in `reference.md` → "Handling Over-Powered Hypotheses".
7. **Timing check.** `check_timing()` returns `timing_checks`. If any check
   fails (IA during enrollment, min follow-up, min gap, late first IA), present
   the options in `post_design.md` and wait for the user. Record their
   decision as `timing_checks$user_accepted` or re-run with their adjustment.

   7b. **NPH evaluation** (only if the user asked for one): keep the PH
   design, then evaluate timing, AHR and power under NPH (`examples.md` →
   "NPH Evaluation"). If the power loss is unacceptable, discuss the options in
   `reference.md` → "NPH options".
8. **Verify by simulation** with `gsd_verification.R`. Run one `run_lrsim()`
   scenario per shell call, then `verification_checks()` →
   `write_verification()` → `update_results(out_dir, verification = ver, n_sim = ver$n_sim)`.
   - Cover every hypothesis, including gated ones at full alpha.
   - With NPH, also verify H1 power and H0 type I error under NPH.
   - If anything fails, fix the design. Never loosen the tolerance.
9. **Report.** Copy `scripts/gsd_report_template.py` to `gsd_report.py`, extend
   it with `j("key")` lookups only, then run it until `gsd_report.docx` exists.
10. **Delivery gate.** Run `python <skill>/scripts/check_deliverables.py <out_dir>`
    and fix every FAIL line.
11. **Deliver.** Give the subfolder path, the key results table, strengths and
    limitations, and paste the `check_deliverables` output and the
    verification table as evidence. Show the evidence rather than describing
    the design as verified.

### Design Iteration

- For any change the user asks for, show a before/after table of every metric
  that changed, with improved values in bold, before re-verifying.
- When a structural change frees a parameter (e.g. a merge leaves an endpoint
  with one look, so its power becomes a free choice; the trigger changes; or
  the hypothesis set changes), ask the user before re-deriving it. See
  `reference.md` → "Design Iteration Guardrails".

### Sample Size and Study Duration

- N is a design parameter. Every N in a table comes from the ramp
  (`N_grid()` over the last period's length K).
- Center sensitivity tables on the user's feasible range, not on the computed
  minimum.
- Include one "what-if" row up to 5% above the constraint, labelled. If it buys
  a disproportionate gain (e.g. ≥ 6 months shorter, or a borderline gap made
  comfortable), recommend it explicitly.
- Columns: `K | N | Events_IA | Events_FA | Enroll | IA | FA | Study | MinFU | IA-FA Gap | Power`.
  Store the table in `gsd_results.json` as `sensitivity_table`.
- Fewer patients means a longer study. In short-survival diseases (median OS
  8–10 months), and when OS IF at the IA is above 85%, raising N is often the
  strongest lever. Lowering N can widen inter-analysis gaps that are too short,
  and push NPH analyses later. See `reference.md`.
- If the minimum N exceeds the user's limit, say so and offer the options:
  relax N, lower power, revisit the HR, or reallocate alpha. Never exceed the
  limit silently.

### Run-Stage Recalculation (Q0 = B)

Read `analysis_time.md`. Collect its inputs one at a time and confirm them.
Write `gsd_recalc.R` using `lock_boundaries()`, which enforces the IF
convention, the remaining-alpha rule and the total-spend check. Deliver the
planned-vs-actual table from `format_lock_table()`, then run
`check_deliverables.py <out_dir> --recalc`.

---

## Collecting User Inputs

Ask **one question per message** and wait for the answer. Offer lettered
options, with no defaults or recommendations, and keep each question to one
short paragraph. Write in plain English for a smart 16-year-old: "how far along
the study is when you peek" instead of "information fraction", and no R names.
Use a structured question tool (e.g. `AskUserQuestion`) if one is available.

### Questions (ask in this order)

0. "Are we designing a new trial, or recalculating boundaries for a trial that has reached a database lock?"
   - A) **New design**: plan the hypotheses, analyses, boundaries and sample size
   - B) **Recalculate at a database lock**: the event counts observed at an interim or final lock differ from the planned targets (overrun/underrun)

   Skip Q0 if the user's message already makes it clear (e.g. "the IA lock has 290 events, planned 250").

1. "What disease are you studying, and what line of therapy? (e.g., first-line metastatic NSCLC, second-line bladder cancer)"

2. "How many patient populations will be tested in this trial?"
   - A) **One population**: everyone is analyzed together
   - B) **Two nested populations**: a biomarker-positive subgroup AND the overall/ITT population
   - C) **Three nested populations**: two biomarker subgroups AND the overall population
   - D) Other: describe

   2b. *(multi-population)* "What is the biomarker and what defines each subgroup?"

   2c. *(multi-population)* "What fraction of enrolled patients do you expect in each subgroup? The broadest population is always 100%."

3. "What's the main thing you're measuring?"
   - A) Overall survival (OS)
   - B) Progression-free survival (PFS)
   - C) Disease-free survival (DFS)
   - D) Co-primary: two endpoints tested together (e.g., PFS + OS)
   - E) Other: specify

   *(multi-population)* "Are the same endpoints tested in every population?" A) Yes. B) No, specify.

   Then list every hypothesis, e.g. "H1 (PFS-sub), H2 (PFS-ITT), H3 (OS-sub), H4 (OS-ITT)."

4. *(Only with 2+ hypotheses)* **Multiplicity.**

   4a. "What is the overall one-sided significance level (alpha)? Most Phase 3 trials use 0.025 one-sided (0.05 two-sided)." A) 0.025. B) Other.

   4b. *(multi-population)* "How should the populations be tested?" (`reference.md` → "Choosing Between Step-Down and Alpha Split")
   - A) **Step-down**: subpopulation first at full alpha; the overall population only if it is positive
   - B) **Alpha split**: alpha divided between populations upfront; each tested independently

   4c. "How do you want to distribute the initial alpha across your hypotheses? The amounts must sum to the total alpha." Give an example that fits the structure. For step-down, all initial alpha goes to the subpopulation. For alpha split, give the subpopulation more. `validate_multiplicity()` rejects a split that doesn't sum to the total.

   4d. *(step-down only)* "What is the testing order within each chain?" Present the gates for confirmation (a subpopulation before its overall population; OS in a population before PFS in a broader one). Skip for alpha split.

   4e. "When a hypothesis is rejected, where should its freed alpha flow?" Build the proposal from `reference.md` → "Alpha Recycling Priority Rules", present the transition matrix, and ask "Does this alpha flow look right?". Always confirm any weight of 1.0. Where the epsilon goes is the user's call. *(Single-population co-primary)* offer: A) Full bidirectional. B) PFS → OS only. C) OS → PFS only. D) No reallocation.

5. "How are patients split between the new treatment and the standard?" A) 1:1. B) 2:1. C) 3:1. D) Other.

6. "On the standard treatment, how long until half the patients have an event (median, months)?" Accept a piecewise hazard (e.g. "log(2)/4 for 3 months, then log(2)/8"). *(multi-population)* Ask per population × endpoint, with the shortcut "one number per endpoint if they're the same".

7. "How much better do you expect the new treatment to be (hazard ratio; lower = bigger benefit)?" A) 0.80. B) 0.75. C) 0.70. D) 0.65. E) Other. *(multi-population)* Ask per population × endpoint.

   7b–7c. **NPH: do not ask proactively.** Collect piecewise control hazards and HRs per endpoint only if the user asks for an NPH evaluation. Q6 and Q7 stay the PH design basis.

8. *(co-primary only)* "Are the interim analyses at the same time for both endpoints, or does each endpoint have its own schedule?" A) Same time. B) Separate schedules.

   8a. *(same time)* "How many total analyses (interims + final)?" A) 1 IA + FA. B) 2 IAs + FA. C) 3 IAs + FA. D) No interim. E) Other. Then: "Which endpoint triggers each analysis?" and "Which endpoints are tested at which analysis?" Confirm with an analysis × endpoint (or hypothesis) table. Whether an endpoint has one look or several decides whether it has an IF.

   8b. *(separate schedules)* Ask per endpoint.

   *(Single endpoint)* "How many times do you want to peek at the data before the final analysis?" Same options as 8a.

9. *(Skip if no interims)* "When should the interim peek(s) happen, as a fraction of the total expected events?" Ask only for a **multi-look triggering** endpoint; a non-triggering endpoint's IF is calculated. Skip entirely when the trigger has a single look (its events come from its own test). Common choices: 50%, 60% or 75% for one IA; 33%/67% or 50%/75% for two. *(multi-population)* After computing, show the event table per hypothesis × analysis and ask "Do these event counts look reasonable?"

10. *(Skip if no interims)* "How do you want to spend your alpha (false-positive budget) across the analyses?" A) Conservative early: Lan-DeMets O'Brien-Fleming. B) HSD γ = −4. C) HSD γ = −2. D) Lan-DeMets Pocock. E) Other. *(multi-population)* "Same spending function for all hypotheses?"

11. "How sure do you need to be that the trial detects a real benefit (power)?" A) 80%. B) 85%. C) 90%. D) Other.
    - *(co-primary)* Ask power only for an endpoint whose **last look it triggers itself**; otherwise the power is derived. Example: IA1→PFS, IA2→OS, FA→OS means ask only for OS.
    - *(multi-population)* Ask only for the lead hypothesis; gated hypotheses' power is calculated.

12. *(Skip if no interims)* "Should the study be able to stop early for futility?" A) Yes, non-binding. B) Yes, binding. C) No. *(co-primary / multi-population)* Ask which hypotheses. If yes: "Beta spending or a boundary under the null?" With beta spending: A) HSD γ = −2. B) γ = −4. C) γ = −6. D) γ = −20. E) Other. Tell the user that beta-spending futility, binding or not, modestly increases the required events (`reference.md` → "Beta spending futility").

13. "How fast do you expect to enroll patients?" A steady rate, or a ramp ("5/month for 3 months, then 10/month, then 15/month").

13b. "What range of total sample size is feasible? (e.g., '600–900' or 'no more than 800')" Store it as `feasible_range`, and use it to center the N exploration. If the user has no constraint, skip it and write `feasible_range = NULL`.

14. "What percentage of patients drop out per year?" A) ~2%. B) ~5%. C) ~10%. D) Other. *(co-primary)* Ask per endpoint.

15. *(Skip if no interims)* "What is the minimum follow-up after the last patient enrolls before the first interim?" A) 3 months. B) 6 months. C) Other.

16. *(Skip if no interims)* "What is the minimum gap between consecutive analyses (including IA→FA), for data cleaning and lock?" A) 6 months. B) 9 months. C) 12 months. D) Other.

Q15 and Q16 are lower bounds, not fixed times. `resolve_analysis_times()`
applies them only when the event-driven time is earlier, and reports which
constraint is binding.

### Confirmation Table Template (Single Population)

| Parameter | Value |
|-----------|-------|
| Disease / Setting | 1L metastatic NSCLC |
| Endpoints | Co-primary PFS + OS |
| Randomization | 1:1 |
| Control median PFS / OS | 8 mo / 20 mo |
| Target HR (PFS / OS) | 0.69 / 0.74 |
| Total alpha | 0.025 (one-sided) |
| Alpha split | PFS: 0.005, OS: 0.020 |
| Alpha reallocation | Full bidirectional |
| Analysis schedule | IA (PFS-triggered), FA (OS-triggered) |
| Alpha spending | Lan-DeMets OBF (both) |
| OS Power | 90% |
| Futility | Non-binding, OS only, HSD gamma=-20 |
| Enrollment | 5/mo × 3 mo, then 20/mo |
| Annual dropout | PFS: 5%, OS: 2% |

### Confirmation Table Template (Multi-Population)

| Parameter | Value |
|-----------|-------|
| Disease / Setting | 1L metastatic NSCLC |
| Populations | BM+ (PD-L1 TPS ≥ 50%, prevalence 50%), ITT |
| Endpoints | PFS + OS in both populations |
| Hypotheses | H1: PFS-BM+, H2: PFS-ITT, H3: OS-BM+, H4: OS-ITT |
| Population strategy | Step-down (subpop → overall) |
| Total alpha | 0.025 (one-sided) |
| Initial alpha | H1: 0.005, H3: 0.020, H2: 0, H4: 0 |
| Gating | H3→H4→H2; H1 tested initially |
| Transition matrix | H1→H3(1), H3→H4(1), H4→H1(0.5)+H2(0.5), H2→H1(1) |
| Randomization | 1:1 |
| Control median PFS (BM+ / ITT) | 8 / 6 mo |
| Control median OS (BM+ / ITT) | 18 / 14 mo |
| Target HR PFS (BM+ / ITT) | 0.60 / 0.70 |
| Target HR OS (BM+ / ITT) | 0.65 / 0.75 |
| Analysis schedule | IA1 + FA |
| Events per hypothesis at each analysis | [computed table] |
| Alpha spending | HSD gamma=-4 (all hypotheses) |
| Power (OS-BM+ at alpha 0.020) | 90% |
| Futility | Non-binding, OS-ITT only |
| Enrollment | 20/mo steady state |
| Annual dropout | PFS: 5%, OS: 2% |

### Pattern Selection

| Condition | `examples.md` section |
|-----------|-----------------------|
| Single endpoint (OS, PFS or DFS) | Pattern 1 |
| Known event counts (protocol, shared timeline, prevalence) | Event-Driven Design with Known Events |
| Co-primary, alpha split, same triggers | Pattern 2 |
| Co-primary, fixed sequence (e.g. DFS → OS) | Pattern 3 |
| 2+ populations (any endpoints) | Pattern 5 |
| Co-primary, cross-endpoint triggers | Pattern 6 |
| Co-primary, one endpoint tested at a single look | Pattern 7 (5+7 for multi-population) |
| NPH | Not a pattern: design under PH, then "NPH Evaluation" |

Real designs often combine patterns. Compose them using `reference.md` →
"Analysis Framework" (hypotheses → multiplicity → IA plan → boundaries →
power). The design-specific judgment calls are:
- design the FA-triggering endpoint first;
- the subgroup's events come from prevalence, never from `gsSurv()`;
- gated step-down hypotheses use full alpha.
