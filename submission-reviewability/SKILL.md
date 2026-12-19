---
name: submission-reviewability
description: >
  Check whether an R-based regulatory submission package (ADaM/TLF programs,
  analysis scripts, renv/package lists, ADRG) can be reproduced and inspected by
  an FDA reviewer. Use whenever the user asks to review, audit, pre-check, or
  harden an R submission package for reviewability, reproducibility, or
  "SAS-equivalent code" requests; mentions eCTD, ADRG/cSDRG software sections,
  renv.lock, hard-coded paths, setwd, proprietary or internal R packages,
  clean-environment or Windows testing, entry-point/run-order, or nested
  scripts; or asks "will the FDA be able to run this R code".
license: MIT
metadata:
  author: Pharma Skills community
  version: "0.1"
  source: "R Consortium Submissions WG, 'Making R Submissions Reviewable for FDA'"
---

# Submission reviewability check

Audit an R submission package from the reviewer's seat: can someone with no
access to the sponsor's systems install, run, read, and trust it? The output is
an advisory findings report. Do not edit the package unless asked.

Basis: R Consortium Submissions Working Group discussion (5 June 2026) and
FDA's Statistical Software Clarifying Statement. This is **not official FDA
guidance**; say so in the report. Do not claim FDA requires any item below.
Requests for SAS-equivalent code usually trace to: (1) the R code would not run,
(2) SAS/R methodological differences, (3) reviewer familiarity with SAS. This
skill addresses (1) and the readability part of (3); for (2), only flag where
documentation of method and options is missing.

## Workflow

1. **Locate the package.** Get the directory (and ADRG/cover documents if any).
   List files. If there is no obvious package, ask for the path rather than guess.
2. **Run the static scan** from the repository root (or wherever the skill is
   installed). Prefer R, since the user is an R user; fall back to Python if R
   is unavailable. Both scripts apply identical rules (base R / stdlib only):
   `Rscript --vanilla submission-reviewability/scripts/scan_submission.R <package_dir>`
   `python3 submission-reviewability/scripts/scan_submission.py <package_dir> [--json]`
   (Only the Python version offers `--json`.) It is a heuristic text scan.
   Treat hits as candidates: open each file/line and confirm before reporting.
   Missing hits do not prove absence.
3. **Do the judgment checks** in [references/checklist.md](references/checklist.md)
   that a scan cannot do (entry point and run order, proprietary packages,
   documentation, nesting and unnecessary code, early FDA communication).
   Read the actual files; do not infer from names.
4. **Do not run the submitted code** unless the user asks; if they do, run it in
   a clean directory/container, never against sponsor data paths, and report
   exactly what failed. State clearly when a clean-environment or Windows run
   was *not* performed — never mark those items passed from reading alone.
5. **Write the report** in the format below.

## Report format

- **Verdict** — one of: *Ready for reviewer*, *Fixable gaps*, *Likely to trigger
  reproduction problems*. Base it on the findings, not on a score.
- **Findings table** — columns: ID, area, severity (Blocker / Major / Minor),
  evidence (`file:line` or document section), why a reviewer is affected, fix.
- **Not verified** — items needing sponsor action or an environment you did not
  have (clean install, Windows test, FDA contact, proprietary package contents).
- **Checklist status** — every item in the checklist marked Pass / Fail /
  Not verified / N/A with a one-line evidence note.

Severity: **Blocker** = reviewer cannot run it (missing package, sponsor-only
path, unreproducible environment, no entry point). **Major** = runs only with
undocumented knowledge (hidden env var, run order, mounted drive) or heavy
nesting. **Minor** = readability/burden (cosmetic-only code, unclear naming).

## Rules

- Cite evidence for every finding; quote the line. No evidence, no finding.
- Distinguish "found a problem" from "could not verify".
- Proprietary/internal packages: require inclusion, installability, and
  verification/documentation at the level expected of CRAN packages. Flag
  absence as a Blocker, absence of docs/tests as Major.
- Recommend early dialogue with the FDA review team and statisticians; the
  report cannot replace it.
- Keep fixes minimal: favour a clear entry point, explicit run order, pinned
  versions, relative paths, flat readable scripts.
- LLM-assisted code is especially prone to deep nesting and hidden setup; look
  for it, but judge the code, not its origin.
