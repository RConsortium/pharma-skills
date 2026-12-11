# submission-reviewability

Pre-submission check that an R-based regulatory submission package is easy for an FDA reviewer to reproduce, inspect, and trust.

Based on the R Consortium Submissions Working Group post [Making R Submissions Reviewable for FDA](https://r-consortium.org/posts/making-r-submissions-reviewable-for-fda/) (discussion of 5 June 2026). This is **not official FDA guidance**.

## What it does

1. Runs a heuristic static scan (`scripts/scan_submission.R` in base R, or the equivalent `scripts/scan_submission.py` using only the Python standard library; same rules and output) for hard-coded/OS-specific paths, hidden setup (env vars, startup files, `load()`/`attach()`, interactive prompts), in-script installs and `setwd()`, dynamic `source()` chains, nested function definitions, and missing lock file / entry point.
2. Walks the judgment checklist in `references/checklist.md`: early FDA communication, environment reproducibility, proprietary packages, structure and readability, SAS/R method documentation, reviewer instructions.
3. Produces an advisory report with a verdict, evidenced findings (Blocker / Major / Minor), a "Not verified" list (e.g., clean-environment or Windows test not performed), and per-item checklist status.

It does not edit the package or execute submitted code unless asked.

## Example prompts

- *"Check whether this R submission package in `submission/adam-programs` is reviewable by FDA."*
- *"We got a request for SAS-equivalent code. Audit our R package for reproducibility problems."*
- *"Pre-check our ADRG and scripts for hard-coded paths, hidden setup, and unsubmitted internal packages."*
