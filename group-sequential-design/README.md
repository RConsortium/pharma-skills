# Group Sequential Design Skill

An [Agent Skills](https://agentskills.io)-format skill that designs group sequential clinical trials for survival endpoints (OS, PFS, DFS). It collects trial parameters through a structured conversation, computes boundaries and sample sizes in R, verifies designs via simulation, and delivers a complete Word report — all within a single session. Works with Claude Code, [Pi](https://github.com/badlogic/pi-mono), Codex, Cursor, and other compatible coding agents.

## Video Demo

https://drive.google.com/file/d/1O9-SCJEoXGJv6J3YXuZZ1eiVB4Jk6Gao/view

## What It Does

Given a clinical trial scenario, this skill:

1. **Collects inputs** — Walks through 16 design questions (disease, endpoints, hazard ratios, enrollment, alpha spending, multiplicity strategy, etc.) one at a time
2. **Computes the design** — Writes and executes an R script using `gsDesign`/`gsSurv()` with the N-first approach: fix enrollment from a feasibility range, then derive events, timing, and power
3. **Handles multiplicity** — Builds a graphical testing strategy (Maurer-Bretz) with alpha recycling, step-down or alpha-split across populations and endpoints
4. **Checks timing constraints** — Validates IA/FA timing against minimum follow-up, minimum gap, and enrollment duration; warns and offers fixes if violated
5. **Evaluates NPH** — Optionally assesses power under non-proportional hazards (delayed effect, diminishing effect) using `gsDesign2` and `lrstat`
6. **Verifies via simulation** — Runs `lrstat::lrsim()` to confirm power (within +/-2pp), type I error (within +/-0.5pp), events (within +/-5%), and timing (within +/-1 month)
7. **Generates a Word report** — Produces a template-driven `.docx` with boundary tables, enrollment projections, sensitivity analyses, and verification results — zero hardcoded values
8. **Recalculates boundaries at database lock** — When actual event counts at an interim or final analysis differ from plan (overrun/underrun), recomputes boundaries at observed information so total type I error stays exactly alpha (Lock procedure in `SKILL.md`)

## Supported Design Patterns

**Endpoints:** OS, PFS, DFS, or any time-to-event endpoint

**Populations:** Single population, or nested subgroups (2-3 levels)

**Multiplicity strategies:**
- Alpha splitting with bidirectional recycling
- Fixed-sequence (gatekeeping) testing
- Step-down across populations
- Full graphical multiplicity (Maurer-Bretz) for any number of hypotheses

**Analysis structures:**
- Single-look, or 1-3 interim analyses per endpoint
- Cross-endpoint triggers (one endpoint's events drive another's analysis timing)
- Mixed: some endpoints tested once, others tested at multiple looks

**Hazard assumptions:**
- Proportional hazards (primary design basis)
- Non-proportional hazards evaluation (delayed effect, diminishing effect) as sensitivity analysis

## Output Structure

Each design produces a complete output folder:

```
output/gsd_{disease}_{endpoints}_{YYYYMMDD}/
├── gsd_design.R              # R design script (boundaries, events, timing)
├── gsd_results.json           # All results as structured JSON (drives the report)
├── multiplicity_diagram.png   # Graphical testing diagram (Maurer-Bretz)
├── gsd_verification.R         # lrstat simulation script
├── gsd_verification_log.md    # Pass/fail verification results
├── gsd_report.py              # Python report generator (reads from JSON)
└── gsd_report.docx            # Final Word report
```

## Requirements

### R (>= 4.1)
- [`gsDesign`](https://cran.r-project.org/package=gsDesign) **>= 4.0** — group sequential boundaries and sample size (3.x cannot reproduce the run-stage procedures in `SKILL.md`)
- [`gsDesign2`](https://cran.r-project.org/package=gsDesign2) — non-proportional hazards (AHR, analytical power)
- [`lrstat`](https://cran.r-project.org/package=lrstat) — log-rank simulation for verification
- [`graphicalMCP`](https://cran.r-project.org/package=graphicalMCP) — multiplicity diagrams
- [`eventPred`](https://cran.r-project.org/package=eventPred) — enrollment and event timeline prediction
- [`ggplot2`](https://cran.r-project.org/package=ggplot2) — plots used in examples
- [`jsonlite`](https://cran.r-project.org/package=jsonlite) — JSON I/O

### Python (>= 3.8)
- [`python-docx`](https://pypi.org/project/python-docx/) — Word report generation

## Installation

1. Install with `npx skills add RConsortium/pharma-skills --skill group-sequential-design --agent <your-agent>`, or copy the `group-sequential-design/` folder into your agent's skills directory (Claude Code: `.claude/skills/`; Pi and other Agent Skills-compatible agents: `.agents/skills/` in a project or `~/.agents/skills/` globally):
   ```
   your-project/
   └── .claude/skills/          # or .agents/skills/ for Pi and others
       └── group-sequential-design/
           ├── SKILL.md
           ├── scripts/
           │   ├── compute_event_prob.R
           │   └── gsd_report_template.py
           ├── tests/
           │   ├── check_anchors.R
           │   └── lint_docs.py
           └── LICENSE
   ```

2. Install the required R packages:
   ```r
   install.packages(c("gsDesign", "gsDesign2", "lrstat", "graphicalMCP", "eventPred", "ggplot2", "jsonlite"))
   ```

3. Install the required Python package:
   ```bash
   pip install python-docx
   ```

4. Tell your agent where `Rscript` lives — e.g., in your project's `CLAUDE.md`, `AGENTS.md`, or equivalent instructions file:
   ```markdown
   **Rscript path**: /path/to/Rscript
   ```

## Usage

Invoke the skill by either:

- Using your agent's skill command (e.g., `/group-sequential-design` in Claude Code, `/skill:group-sequential-design` in Pi)
- Describing a trial design task naturally, e.g.:

> "Design a Phase 3 trial for first-line metastatic NSCLC with co-primary PFS and OS, 1:1 randomization, target HR 0.70 for OS"

The skill will guide you through the remaining parameters interactively.

## Skill File Reference

| File | Purpose |
|------|---------|
| `SKILL.md` | Complete guidance — workflow, decision rules, executable boundary and lock-recalculation recipes |
| `tests/check_anchors.R` | Executable verification: runs the SKILL.md recipes and asserts every documented numeric anchor |
| `tests/lint_docs.py` | Lints R snippets for known trap classes |
| `scripts/compute_event_prob.R` | Event probability computation helper |
| `scripts/gsd_report_template.py` | Template-driven Word report generator |

Files are read lazily during execution — only loaded when the workflow reaches the corresponding step.

## Key Design Principles

- **N-first approach**: Sample size (N) is a top-level parameter determined from feasibility, not derived by the optimizer. All timing, events, and power flow from fixed enrollment.
- **Event-driven timing**: IA/FA calendar times are determined by when target events accrue, with minimum follow-up and minimum gap as lower-bound constraints.
- **Simulation-verified**: Every design must pass `lrstat::lrsim()` verification before delivery.
- **Zero hardcoded reports**: The Word report reads every value from `gsd_results.json` — no numbers are typed into the report template.

## License

[MIT](LICENSE)

## Token and cost model (hypothetical)

If this slim variant is confirmed on par with the full documentation (see the eval data in
RConsortium/pharma-skills#235), the saving is not one-time — agentic sessions re-prefill the
loaded context on **every model call**. Inputs measured from the 30-run battery
(10 task classes, same prompts, single runner model):

| Measured | FAT (full docs) | SLIM (this branch) |
|---|---:|---:|
| Documentation loaded per design task | 66,429 B (SKILL.md + analysis_time.md) | 4,371 B (SKILL.md) |
| ≈ tokens at ~3.5 bytes/token | ~19,000 | ~1,250 |
| Assistant turns per task (= prefill multiplier) | 18.4 | 12.8 |
| Doc-attributable prefill tokens per task | ~349,600 | ~16,000 |

Delta ≈ **333,000 fewer prefill tokens per design task** — and the slim variant also took
~5.6 fewer model calls (heavy doc reading costs turns, not just bytes). Output tokens are
comparable (evals show identical answers), so the delta is prefill-side.

Illustrative enterprise-tier pricing (adjust to your rate card; rates below are
list-price placeholders, cache-hit at 10% of input price):

| Model (list, USD/MTok input) | FAT prefill/task | SLIM prefill/task | Saving/task | Cached-read saving/task |
|---|---:|---:|---:|---:|
| Fable 5.2 ($8 in / $40 out; cache read $0.20) | $2.80 | $0.13 | **$2.67** | $0.067 |
| Opus 5.5 ($4 in / $20 out; cache read $0.20) | $1.40 | $0.06 | **$1.33** | $0.067 |
| Sonnet 5.5 ($2 in / $10 out; cache read $0.10) | $0.70 | $0.03 | **$0.67** | $0.033 |

Per 1,000 design tasks/year at Fable 5.2 uncached: ~$2,670/yr (cached-read steady state: ~$67/yr).
Batch processing (published −50%) halves every figure. Cache write of the 19,000-token
doc block is a one-time ~$0.19 at Fable write rate, i.e. negligible against the per-call read
delta. Rates scraped from https://www.anthropic.com/pricing on 2026-12-17; substitute your
enterprise/committed-use rate card (not public) by scaling linearly — the token delta
(~333,600 prefill tokens/task) is the load-bearing number.

Scale scenario (typical GSD workflow): hundreds of trials x dozens of candidate designs
each (sizing, timing, spending sensitivity sweeps). Candidate sweeps are the conservative
case for FAT and the amplifying case for the delta: the doc block is loaded once per session
and then re-prefilled by EVERY call across ALL candidates. At 300 trials x 30 candidates
x ~12 calls/candidate, FAT carries 66 KB of docs through ~108,000 model calls
(~2.0B extra prefill tokens org-wide/yr) vs ~$16k at Fable list uncached; the measured
+5.6-call overhead adds ~50,000 extra frontier-model calls/yr at that volume (latency and
rate-limit headroom, not just dollars). Prompt caching softens this by ~10x when the doc
block sits early in the prefix (cache hits survive conversation growth), but batch/sweep
sessions with interleaved tool results see lower hit rates in practice - treat $0.1-2k/yr
cached and ~$16k/yr uncached-list as the envelope; enterprise rate card scales it linearly.

Assumptions and caveats: ~3.5 bytes/token approximation; byte counts from `git show` on the
evaluated heads; turn counts measured with one runner model on specified prompts (the +5.6
turn difference for FAT is measured under held-constant prompts but not isolated from
model-side variance); single-task savings scale with session length, not task count alone;
no claim that output quality differs. Numbers are engineering estimates, not a vendor quote.
