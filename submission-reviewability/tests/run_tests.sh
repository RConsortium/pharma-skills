#!/usr/bin/env bash
# Checks that the R and Python scanners agree on tests/fixture.
# Run from the repository root: bash submission-reviewability/tests/run_tests.sh
set -euo pipefail
d=submission-reviewability
fx=$d/tests/fixture
py=$(python3 $d/scripts/scan_submission.py $fx)
r=$(Rscript --vanilla $d/scripts/scan_submission.R $fx)
for out in "$py" "$r"; do
  [ "$(grep -c 'E1 Absolute' <<<"$out")" -eq 2 ] || { echo "FAIL: expected 2 E1 hits"; echo "$out"; exit 1; }
  grep -q 'analysis.R:2' <<<"$out" || { echo "FAIL: UNC path (line 2) not flagged"; exit 1; }
  grep -q 'analysis.R:3' <<<"$out" || { echo "FAIL: path after escaped quote (line 3) not flagged"; exit 1; }
  grep -q 'dplyr' <<<"$out" || { echo "FAIL: package = dplyr not detected"; exit 1; }
done
echo "PASS"
