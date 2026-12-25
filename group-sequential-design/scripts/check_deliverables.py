#!/usr/bin/env python3
"""Delivery gate for the group-sequential-design skill.

Run before telling the user a design (or a lock recalculation) is done:

    python <skill>/scripts/check_deliverables.py <out_dir>            # new design
    python <skill>/scripts/check_deliverables.py <out_dir> --recalc   # database-lock recalculation

Exit 0 = deliverable; exit 1 = each failure printed with the fix. Paste the
output into the final message as evidence; do not summarize it.
"""
import json
import re
import sys
from pathlib import Path

DESIGN_FILES = ["gsd_design.R", "gsd_results.json", "gsd_verification.R",
                "gsd_verification_log.md", "gsd_report.py", "gsd_report.docx"]
REQUIRED_KEYS = ["disease_setting", "endpoints", "total_N", "min_followup", "min_gap",
                 "feasible_range", "power_target", "n_sim", "timing_checks"]


def numbers(obj):
    """All numeric leaves of a JSON object."""
    if isinstance(obj, bool):
        return
    if isinstance(obj, (int, float)):
        yield float(obj)
    elif isinstance(obj, dict):
        for v in obj.values():
            yield from numbers(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from numbers(v)


def hardcoded_values(report_py: Path, results: dict):
    """Numeric literals in the report script that equal a design value.

    Ignores default arguments of j(...)/.get(...), format specs, and small
    integers (<= 12: indices, widths, months of a ramp are too ambiguous).
    """
    design = {round(v, 4) for v in numbers(results) if v != 0}
    design |= {round(v * 100, 2) for v in numbers(results) if 0 < abs(v) < 1}  # 0.904 -> 90.4
    hits = []
    for n, line in enumerate(report_py.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        code = line.split("#", 1)[0]
        code = re.sub(r"\bj\([^()]*\)|\.get\([^()]*\)", "", code)
        code = re.sub(r"\{[^{}]*:[^{}]*\}", "", code)          # f-string format specs
        for m in re.finditer(r"(?<![\w.])(\d+\.\d+|\d+)(?![\w.])", code):
            v = float(m.group(1))
            if v.is_integer() and v <= 12:
                continue
            if round(v, 4) in design or round(v, 2) in design:
                hits.append((n, m.group(1)))
    return hits


def check_design(out: Path):
    fails = []
    for f in DESIGN_FILES:
        if not (out / f).exists():
            fails.append(f"missing {f}: produce it (workflow step that writes it) before delivering")
    if fails:
        return fails
    r = json.loads((out / "gsd_results.json").read_text(encoding="utf-8"))
    miss = [k for k in REQUIRED_KEYS if k not in r]
    if miss:
        fails.append(f"gsd_results.json lacks {', '.join(miss)}: write it with write_results() from gsd_lib.R")
    nulls = [k for k in REQUIRED_KEYS if k != "feasible_range" and k in r and r[k] is None]
    if nulls:
        fails.append(f"gsd_results.json has null required keys: {', '.join(nulls)}")
    design_src = (out / "gsd_design.R").read_text(encoding="utf-8", errors="replace")
    if "gsd_lib.R" not in design_src:
        fails.append("gsd_design.R does not source scripts/gsd_lib.R: use the library, do not re-implement it")
    v = r.get("verification")
    if not isinstance(v, dict):
        fails.append("gsd_results.json has no 'verification' block: run gsd_verification.R and "
                     "update_results(out_dir, verification = write_verification(...))")
    elif not v.get("all_pass", False):
        bad = [c.get("metric") for c in v.get("checks", []) if not c.get("pass")]
        fails.append(f"verification FAILED ({', '.join(map(str, bad)) or 'see log'}): fix the design, "
                     "do not deliver")
    if isinstance(v, dict) and v.get("n_sim") is not None and r.get("n_sim") != v.get("n_sim"):
        fails.append(f"n_sim is {r.get('n_sim')} but verification ran {v.get('n_sim')}: "
                     "update_results(out_dir, verification = ver, n_sim = ver$n_sim)")
    tc = r.get("timing_checks") or {}
    if not isinstance(tc, dict) or not isinstance(tc.get("all_constraints_met"), bool):
        fails.append("timing_checks must include a boolean all_constraints_met flag")
    elif not tc["all_constraints_met"] and tc.get("user_accepted") is not True:
        fails.append("timing_checks show a violated constraint and no user_accepted = true: present the "
                     "options in post_design.md and record the user's decision")
    hyps = r.get("hypotheses")
    if isinstance(hyps, (list, dict)) and len(hyps) > 1 and not (out / "multiplicity_diagram.png").exists():
        fails.append("multi-hypothesis design without multiplicity_diagram.png: call plot_multiplicity()")
    if (out / "gsd_report.docx").stat().st_mtime < (out / "gsd_results.json").stat().st_mtime:
        fails.append("gsd_report.docx is older than gsd_results.json: re-run python gsd_report.py <out_dir>")
    for line, lit in hardcoded_values(out / "gsd_report.py", r):
        fails.append(f"gsd_report.py:{line} hardcodes {lit}, a design value: put it in gsd_results.json "
                     "and read it with j('key')")
    return fails


def check_recalc(out: Path):
    fails = []
    for f in ["gsd_recalc.R", "gsd_recalc.json"]:
        if not (out / f).exists():
            fails.append(f"missing {f}")
    if fails:
        return fails
    if "gsd_lib.R" not in (out / "gsd_recalc.R").read_text(encoding="utf-8", errors="replace"):
        fails.append("gsd_recalc.R does not source scripts/gsd_lib.R: use lock_boundaries()")
    r = json.loads((out / "gsd_recalc.json").read_text(encoding="utf-8"))
    hyps = r.get("hypotheses", [r])
    for h in hyps:
        name = h.get("name", "hypothesis")
        rows, alpha = h.get("table", []), h.get("alpha")
        if not rows or alpha is None:
            fails.append(f"{name}: gsd_recalc.json needs 'alpha' and the lock_boundaries() 'table'")
            continue
        planned = [x.get("events_planned") for x in rows]
        observed = [x.get("events_observed") for x in rows]
        if None in planned or None in observed:
            fails.append(f"{name}: table must show planned and observed events side by side")
        if h.get("final") and abs(rows[-1]["cum_alpha"] - alpha) > 1e-6:
            fails.append(f"{name}: final cumulative spend {rows[-1]['cum_alpha']} != alpha {alpha}")
    return fails


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    out = Path(argv[1])
    fails = check_recalc(out) if "--recalc" in argv else check_design(out)
    for f in fails:
        print(f"FAIL  {f}")
    print(f"check_deliverables: {'FAIL' if fails else 'PASS'} ({len(fails)} problem(s)) in {out}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
