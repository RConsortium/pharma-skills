# Reviewability checklist

Source: R Consortium Submissions WG, "Making R Submissions Reviewable for FDA"
(discussion of 5 June 2026). Not official FDA guidance. "Scan" = covered by
`scripts/scan_submission.R` / `.py` (candidates only); "Judge" = read the files.

## A. Communication
- A1 (Judge) R use and software stack discussed with FDA review team/statisticians
  before submission; any program-specific concerns resolved. Evidence: meeting
  minutes or cover-letter text. Usually *Not verified* from the package alone.
- A2 (Judge) Software testing/validation documentation available, per FDA
  Statistical Software Clarifying Statement.

## B. Environment reproducibility
- B1 (Scan) Package versions recorded (`renv.lock`, `sessionInfo()` output, or
  a documented package/version table) including R version.
- B2 (Judge) Versions match what the scripts load (`library()`/`::` calls all
  covered by the lock/list; no packages missing).
- B3 (Judge) Install instructions work without sponsor systems (public CRAN or
  dated snapshot such as Posit Package Manager; no private repos/tokens).
- B4 (Judge) System dependencies (compiler, Java, pandoc, etc.) documented.
- B5 (Not verified unless run) Tested in a clean environment resembling the
  review setting, ideally standard Windows. Evidence required: log or statement.

## C. Proprietary / internal packages
- C1 (Scan+Judge) Every non-CRAN package referenced is included in the package
  (source tarball), documented, and installable offline.
- C2 (Judge) Proprietary packages carry verification/documentation (tests,
  function docs, validation summary) comparable to CRAN-package expectations.
- C3 (Judge) Unavoidable proprietary dependencies are called out and the risk
  addressed with the review team.

## D. Hidden setup assumptions
- D1 (Scan) No reliance on `.Rprofile`/`.Renviron`, `Sys.getenv()` variables, or
  `options()` set outside the package, unless documented and included.
- D2 (Scan) No preloaded objects: scripts do not use objects they never create
  (`load()` of unseen `.RData`, `attach()`, reliance on workspace state).
- D3 (Scan) No mounted drives, network shares, or manual steps (`file.choose()`,
  `readline()`, `menu()`, GUI prompts).
- D4 (Scan) No `install.packages()`/`devtools::install_*` embedded in analysis
  scripts; no `rm(list = ls())` or `setwd()` assuming a location.

## E. Paths and portability
- E1 (Scan) No absolute or OS-specific paths (`/home/`, `/mnt/`, `/opt/`,
  `C:\`, `\\server\`, `~/`). Inputs/outputs via relative paths or a single
  documented root variable (e.g. `here::here()` or one config at the top).
- E2 (Judge) Path separators and case are portable (`file.path()`); no
  Linux-only shell calls (`system("ls")`, `/tmp`) without alternatives.
- E3 (Judge) Encoding, locale, and timezone assumptions stated if they affect
  results.

## F. Structure and readability
- F1 (Judge) A single clear entry point (e.g. `run_all.R` or README) and
  explicit run order, with inputs and outputs per script.
- F2 (Scan) Scripts call other scripts (`source()`) shallowly and visibly; flag
  chains >2 deep or dynamic `source(paste0(...))`.
- F3 (Scan+Judge) No deeply nested functions or functions defined inside
  functions; no unusually long functions or scripts.
- F4 (Judge) Code unneeded for reproducing results (cosmetic table/figure
  formatting, dead code, exploratory leftovers) is removed or isolated.
- F5 (Judge) Inputs/outputs are named and traceable (datasets read, outputs
  written, mapping to TLF numbers); limited global state.
- F6 (Judge) Methods that differ between SAS and R (defaults, algorithms,
  tie-handling, rounding) have documented options and package/function names so
  a reviewer can compare; flag undocumented non-default choices.

## G. Package documentation
- G1 (Judge) ADRG (or equivalent) states R version, package list, entry point,
  run order, and how to execute.
- G2 (Judge) Reviewer instructions are written for a reviewer laptop/workstation,
  not the sponsor compute environment.
