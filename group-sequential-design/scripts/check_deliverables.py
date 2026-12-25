#!/usr/bin/env python3
"""Delivery gate for the group-sequential-design skill.

Run before telling the user a design (or a lock recalculation) is done:

    python <skill>/scripts/check_deliverables.py <out_dir>            # new design
    python <skill>/scripts/check_deliverables.py <out_dir> --recalc   # database-lock recalculation

Exit 0 = deliverable; exit 1 = each failure printed with the fix. Paste the
output into the final message as evidence; do not summarize it.
"""
import json
import math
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
    # Unchanged template lines contain display thresholds, not trial inputs.
    template = Path(__file__).with_name("gsd_report_template.py").read_text(encoding="utf-8").splitlines()
    hits = []
    for n, line in enumerate(report_py.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if line in template:
            continue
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


def finite(x):
    return type(x) in (int, float) and math.isfinite(x)


def increasing(values):
    return all(finite(x) and x > 0 for x in values) and all(a < b for a, b in zip(values, values[1:]))


def check_verification(out, r):
    v = r.get("verification")
    if not isinstance(v, dict) or v.get("all_pass") is not True:
        return ["Missing or failed verification. Run gsd_verification.R and update the results."]
    checks = v.get("checks")
    if not isinstance(checks, list) or not checks:
        return ["verification.checks must contain simulation results"]
    fails = []
    if not finite(v.get("n_sim")) or v["n_sim"] != r.get("n_sim"):
        fails.append("Verification and design n_sim must match")
    log = (out / "gsd_verification_log.md").read_text(encoding="utf-8")
    if log.strip().splitlines()[-1:] != ["## Overall: PASS"]:
        fails.append("Verification log does not end with an overall pass")
    groups = {}
    for row in checks:
        if not isinstance(row, dict) or row.get("pass") is not True:
            fails.append("Missing or failed verification row")
            continue
        calc, sim, tol = (row.get(k) for k in ("calculated", "simulated", "tolerance"))
        if not all(map(finite, (calc, sim, tol))) or tol < 0 or abs(calc - sim) > tol + 1e-10:
            fails.append(f"Invalid or out-of-tolerance result for {row.get('metric')}")
            continue
        label, metric = row.get("hypothesis"), row.get("metric")
        if not isinstance(label, str) or not isinstance(metric, str):
            fails.append("Missing verification label or metric")
            continue
        metrics = groups.setdefault(label, set())
        if metric in metrics:
            fails.append(f"Duplicate verification metric for {label}: {metric}")
        metrics.add(metric)
        limit = {"Power (H1)": 2, "Type I error (H0)": 0.5}.get(metric)
        if metric.startswith("Events at "):
            limit = 0.05 * calc
        elif metric.startswith("Timing "):
            limit = 1
        if limit is not None and tol > limit + 1e-10:
            fails.append(f"Excessive tolerance for {metric}")
        # The single-endpoint layout stores power as a proportion and checks in pp.
        endpoint = r.get("endpoints")
        if endpoint in ("OS", "PFS", "DFS") and row.get("hypothesis") == endpoint:
            power_key = endpoint.lower() + "_power"
            key = {"Power (H1)": power_key, "Events at IA1": "events_ia", "Events at FA": "events_fa",
                   "Timing IA1 (mo)": "ia_time", "Timing FA (mo)": "fa_time"}.get(row.get("metric"))
            if key in r and (not finite(r[key]) or abs(r[key] * (100 if key == power_key else 1) - calc) > 1e-6):
                fails.append(f"{key} changed since verification")
    for label, metrics in groups.items():
        required = {"Power (H1)", "Type I error (H0)", "Events at FA"}
        if not required <= metrics:
            fails.append(f"Incomplete verification for {label}: {sorted(required - metrics)}")
    return fails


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
    for key in ("total_N", "n_sim"):
        value = r.get(key)
        if not finite(value) or value <= 0 or value != int(value):
            fails.append(f"{key} must be a positive integer")
    fails.extend(check_verification(out, r))
    tc = r.get("timing_checks") or {}
    if not isinstance(tc, dict) or not isinstance(tc.get("all_constraints_met"), bool):
        fails.append("timing_checks must include a boolean all_constraints_met flag")
    elif not tc["all_constraints_met"] and tc.get("user_accepted") is not True:
        fails.append("timing_checks show a violated constraint and no user_accepted = true: present the "
                     "options in post_design.md and record the user's decision")
    elif tc["all_constraints_met"]:
        pairs = tc.get("min_gap_pairs", [])
        if (tc.get("min_followup_met") is False or tc.get("ia_during_enrollment") is True
                or tc.get("violations_flagged") is True or not isinstance(pairs, list)
                or any(not isinstance(pair, dict) or pair.get("met") is not True for pair in pairs)):
            fails.append("Timing flags contradict all_constraints_met")
        elif any(pair.get("operational_overlap") is True for pair in pairs) and tc.get("user_accepted") is not True:
            fails.append("Record the decision on overlapping data cuts before delivery")
    if "ia_time" in r and "fa_time" in r:
        ia, fa = r["ia_time"], r["fa_time"]
        if not increasing([ia, fa]):
            fails.append("Analysis dates must be positive and strictly increasing")
        elif isinstance(tc, dict) and tc.get("all_constraints_met") is True:
            if finite(r.get("min_gap")) and fa - ia < r["min_gap"] - 1e-9:
                fails.append("Reported analysis dates violate the minimum gap")
            if (finite(r.get("enroll_duration")) and finite(r.get("min_followup"))
                    and ia < r["enroll_duration"] + r["min_followup"] - 1e-9):
                fails.append("Reported interim date violates minimum follow-up")
    hyps = r.get("hypotheses")
    if hyps is not None and (not isinstance(hyps, dict) or not hyps):
        fails.append("The report requires hypotheses keyed by name")
    split = [r[k] for k in ("alpha_os", "alpha_pfs", "alpha_dfs") if k in r]
    if isinstance(hyps, dict) and hyps and all(isinstance(v, dict) and "alpha_initial" in v for v in hyps.values()):
        split = [v["alpha_initial"] for v in hyps.values()]
    if len(split) > 1 and (not all(finite(x) and x >= 0 for x in split) or not finite(r.get("alpha"))
                           or abs(sum(split) - r["alpha"]) > 1e-10):
        fails.append("Initial allocations must be nonnegative and sum to alpha")
    diagram = out / "multiplicity_diagram.png"
    if (len(split) > 1 or isinstance(hyps, dict) and len(hyps) > 1) and not (diagram.is_file() and diagram.stat().st_size):
        fails.append("multi-hypothesis design without multiplicity_diagram.png: call plot_multiplicity()")
    if (out / "gsd_report.docx").stat().st_mtime < (out / "gsd_results.json").stat().st_mtime:
        fails.append("gsd_report.docx is older than gsd_results.json: re-run python gsd_report.py <out_dir>")
    if r.get("report_format") == "survival-v1":
        from survival_report import validate
        try:
            fails.extend(validate(out, r))
        except (KeyError, TypeError, ValueError, IndexError) as exc:
            fails.append(f"Invalid survival report data: {exc}")
        return fails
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
    if not isinstance(hyps, list) or not hyps or not all(isinstance(h, dict) for h in hyps):
        return ["Expected a nonempty list of lock hypotheses"]
    for h in hyps:
        name = h.get("name", "hypothesis")
        rows, alpha = h.get("table", []), h.get("alpha")
        if (not isinstance(rows, list) or not rows or not all(isinstance(row, dict) for row in rows)
                or not finite(alpha) or not 0 < alpha < 1 or type(h.get("final")) is not bool):
            fails.append(f"{name}: gsd_recalc.json needs 'alpha' and the lock_boundaries() 'table'")
            continue
        planned = [x.get("events_planned") for x in rows]
        observed = [x.get("events_observed") for x in rows]
        if not increasing(planned) or not increasing(observed):
            fails.append(f"{name}: planned and observed counts must be positive and increasing")
        fractions = [x.get("info_fraction") for x in rows]
        spend = [x.get("cum_alpha") for x in rows]
        if (not increasing(fractions) or any(x >= 1 for x in fractions[:-1])
                or (fractions[-1] != 1 if h["final"] else fractions[-1] >= 1)):
            fails.append(f"{name}: invalid interim or final information fractions")
        if (not all(finite(x) and 0 <= x <= alpha + 1e-10 for x in spend)
                or any(a > b for a, b in zip(spend, spend[1:]))
                or h["final"] and abs(spend[-1] - alpha) > 1e-6):
            fails.append(f"{name}: invalid cumulative alpha spending")
        if h["final"] and increasing(planned) and increasing(observed):
            for n, fraction in zip(observed[:-1], fractions[:-1]):
                if finite(fraction) and abs(fraction - n / planned[-1]) > 5.001e-5:
                    fails.append(f"{name}: interim information does not match observed events")
        for row in rows:
            if (not all(finite(row.get(k)) for k in ("z", "hr", "total_spend_check"))
                    or row["hr"] <= 0 or abs(row["total_spend_check"] - alpha) > 1e-6):
                fails.append(f"{name}: invalid lock boundary or total spend")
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
