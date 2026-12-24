# Group Sequential Design Skill

An [Agent Skills](https://agentskills.io)-format skill that designs group sequential clinical trials for survival endpoints (OS, PFS, DFS). It collects trial parameters through a structured conversation, computes boundaries and sample sizes in R, verifies designs via simulation, and delivers a complete Word report — all within a single session. Works with Claude Code, [Pi](https://github.com/badlogic/pi-mono), Codex, Cursor, and other compatible coding agents.

## Video Demo

https://drive.google.com/file/d/1O9-SCJEoXGJv6J3YXuZZ1eiVB4Jk6Gao/view

## What It Does

Given a clinical trial scenario, this skill:

1. **Collects inputs** — First asks whether this is a new design or a boundary recalculation at a database lock (Q0), then walks through 16 design questions (disease, endpoints, hazard ratios, enrollment, alpha spending, multiplicity strategy, etc.) one at a time
2. **Computes the design** — Writes and executes an R script using `gsDesign`/`gsSurv()` with the N-first approach: fix enrollment from a feasibility range, then derive events, timing, and power
3. **Handles multiplicity** — Builds a graphical testing strategy (Maurer-Bretz) with alpha recycling, step-down or alpha-split across populations and endpoints
4. **Checks timing constraints** — Validates IA/FA timing against minimum follow-up, minimum gap, and enrollment duration; warns and offers fixes if violated
5. **Evaluates NPH** — Optionally assesses power under non-proportional hazards (delayed effect, diminishing effect) using `gsDesign2` and `lrstat`
6. **Verifies via simulation** — Runs `lrstat::lrsim()` to confirm power (within +/-2pp), type I error (within +/-0.5pp), events (within +/-5%), and timing (within +/-1 month)
7. **Generates a Word report** — Produces a template-driven `.docx` with boundary tables, enrollment projections, sensitivity analyses, and verification results — zero hardcoded values
8. **Recalculates boundaries at database lock** — When actual event counts at an interim or final analysis differ from plan (overrun/underrun), recomputes boundaries at observed information so total type I error stays exactly alpha (`analysis_time.md`)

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
- [`gsDesign`](https://cran.r-project.org/package=gsDesign) **>= 4.0** — group sequential boundaries and sample size (3.x cannot reproduce the run-stage procedures in `analysis_time.md`)
- [`gsDesign2`](https://cran.r-project.org/package=gsDesign2) — non-proportional hazards (AHR, analytical power)
- [`lrstat`](https://cran.r-project.org/package=lrstat) — log-rank simulation for verification
- [`graphicalMCP`](https://cran.r-project.org/package=graphicalMCP) + [`igraph`](https://cran.r-project.org/package=igraph) — multiplicity diagrams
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
           ├── reference.md
           ├── examples.md
           ├── post_design.md
           ├── analysis_time.md
           ├── scripts/
           │   ├── gsd_lib.R               # executable rules (sourced by every R script)
           │   ├── check_deliverables.py   # delivery gate
           │   ├── prepare_documents.py    # optional protocol and SAP reader
           │   └── gsd_report_template.py
           ├── tests/
           └── LICENSE
   ```

2. Install the required R packages:
   ```r
   install.packages(c("gsDesign", "gsDesign2", "lrstat", "graphicalMCP", "igraph", "eventPred", "ggplot2", "jsonlite"))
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

### Starting from a long protocol or statistical analysis plan

Before starting the session, put one question per line in `questions.txt`, for example
“Which assumptions determine the target event count?” From the repository root, run
the optional reader on UTF-8 text, Markdown or MMD exports. Extract PDF text first.

```bash
python group-sequential-design/scripts/prepare_documents.py --questions questions.txt --doc "Protocol v3" protocol.md --doc "SAP v2" sap.md --out review
```

Start the agent in the new `review/` directory and give it **only `prompt.md`** as
the initial request. The reader selects up to 28,000 characters of verbatim passages.
Follow the line references into `source.md` for missing context, split tables or
lists, and conflicting amendments. `headings.txt` lists likely headings and `manifest.json`
records the selected ranges and file hashes. Check figures against the originals.
The reader uses only the Python standard library and runs locally. The output
contains the complete documents, so handle it with the same care as the originals.

## Skill File Reference

| File | Purpose |
|------|---------|
| `SKILL.md` | Entry point: Q0 (new design vs lock recalculation), the 11-step workflow, Q1–Q16, judgment calls |
| `scripts/gsd_lib.R` | Executable rules: events, boundaries, multiplicity validation, timing resolution, lrsim verification, lock recalculation, results JSON. Each stops with a message naming the fix |
| `scripts/check_deliverables.py` | Delivery gate: files, verification, timing acceptance, report freshness, no hardcoded design values (`--recalc` for locks) |
| `scripts/gsd_report_template.py` | Template-driven Word report generator |
| `scripts/prepare_documents.py` | Optional reader for question-specific excerpts and searchable full text |
| `examples.md` | One runnable recipe per design pattern (executed by the tests) |
| `reference.md` | Judgment guide: strategy choices, alpha recycling rules, N levers, NPH options, report format |
| `post_design.md` | What to show the user when a timing or verification check fails |
| `analysis_time.md` | Run-stage boundary recalculation at observed event counts, SAP checklist |
| `tests/` | `test_gsd_lib.R`, `check_anchors.R`, `run_doc_snippets.R`, `test_end_to_end.py`, `lint_docs.py`, `test_prepare_documents.py` |

Files are read lazily during execution — only loaded when the workflow reaches the corresponding step.

## Key Design Principles

- **N-first approach**: Sample size (N) is a top-level parameter determined from feasibility, not derived by the optimizer. All timing, events, and power flow from fixed enrollment.
- **Event-driven timing**: IA/FA calendar times are determined by when target events accrue, with minimum follow-up and minimum gap as lower-bound constraints.
- **Simulation-verified**: Every design must pass `lrstat::lrsim()` verification before delivery.
- **Zero hardcoded reports**: The Word report reads every value from `gsd_results.json`; `check_deliverables.py` fails on any design value typed into the report script.
- **Rules as code, prose for judgment**: Constraints the agent must not break live in `scripts/gsd_lib.R` and the tests, not in instructions; the markdown keeps only the questions, the choices to present, and the report format.

## Running the tests

From the repository root (`RSCRIPT` = your Rscript):

```bash
Rscript group-sequential-design/tests/test_gsd_lib.R
Rscript group-sequential-design/tests/check_anchors.R
Rscript group-sequential-design/tests/run_doc_snippets.R
RSCRIPT=Rscript python group-sequential-design/tests/test_end_to_end.py
python group-sequential-design/tests/lint_docs.py
python group-sequential-design/tests/test_prepare_documents.py
```

## License

[MIT](LICENSE)
