#!/usr/bin/env python3
"""End-to-end: Pattern 1 design -> verification -> Word report -> delivery gate.

    RSCRIPT=/path/to/Rscript python group-sequential-design/tests/test_end_to_end.py

Uses Rscript from $RSCRIPT or PATH and the standard simulation tolerances.
"""
import json
from zipfile import ZipFile
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

skill = Path(__file__).resolve().parent.parent
rscript = os.environ.get("RSCRIPT") or shutil.which("Rscript")
if not rscript:
    sys.exit("set RSCRIPT to your Rscript executable")
out = Path(tempfile.mkdtemp(prefix="gsd_e2e_"))
env = dict(os.environ, GSD_SKILL_DIR=str(skill))


def run(cmd, expect=0):
    p = subprocess.run(cmd, cwd=out, env=env, capture_output=True, text=True)
    if p.returncode != expect:
        sys.exit(f"FAILED {cmd}\n{p.stdout}\n{p.stderr}")
    return p.stdout


md = (skill / "examples.md").read_text(encoding="utf-8").splitlines()
blocks, i = [], 0
while i < len(md):
    if md[i] == "```r":
        j = md.index("```", i + 1)
        blocks.append("\n".join(md[i + 1:j]))
        i = j
    i += 1
setup = blocks[0].replace('out_dir <- file.path(tempdir(), "gsd_example")', f'out_dir <- "{out.as_posix()}"')
pattern1 = "\n".join(blocks[1:4])   # design, run-time triggers, write_results
(out / "gsd_design.R").write_text(setup + "\n" + pattern1 + "\n", encoding="utf-8")
run([rscript, "gsd_design.R"])

verify = setup + """
r <- jsonlite::read_json(file.path(out_dir, "gsd_results.json"), simplifyVector = TRUE)
spec <- list(events = c(r$events_ia, r$events_fa), z_upper = r$os_z_upper, z_lower = r$os_z_lower,
             lambdaC = hazard_from_median(12), hr = 0.75, eta = dropout_hazard(0.012),
             gamma = c(15, 30, 30), R = c(3, 3, r$enroll_duration - 6), alpha = 0.025,
             power = r$os_power, times = c(r$ia_time, r$fa_time))
h1 <- run_lrsim(spec, "H1"); h0 <- run_lrsim(spec, "H0")
chk <- verification_checks(spec, h1, h0, "OS")

ver <- write_verification(chk, out_dir, "OS, 1 IA + FA", h1$n_sim)
update_results(out_dir, verification = ver, n_sim = ver$n_sim)
print(chk)
"""
(out / "gsd_verification.R").write_text(verify, encoding="utf-8")
print(run([rscript, "gsd_verification.R"]))

shutil.copy(skill / "scripts" / "gsd_report_template.py", out / "gsd_report.py")
gate = [sys.executable, str(skill / "scripts" / "check_deliverables.py"), str(out)]
print(run(gate, expect=1))                # docx missing -> gate must fail
run([sys.executable, "gsd_report.py", str(out)])
print(run(gate))                          # complete -> gate must pass

# A direct JSON edit must not bypass the R writer's checks.
results = out / "gsd_results.json"
original = results.read_bytes()
failed = json.loads(original)["verification"]
failed["checks"][0]["pass"] = False
inconsistent = json.loads(original)["verification"]
inconsistent["checks"][0]["simulated"] = 0
for edit in ({"total_N": None}, {"total_N": -50}, {"timing_checks": {}},
             {"verification": {"all_pass": True}}, {"verification": failed},
             {"min_gap": 20}, {"min_followup": 12}, {"verification": inconsistent}, {"events_ia": 210}, {"os_power": .935},
             {"ia_time": 18, "fa_time": 21}, {"alpha_os": .02, "alpha_pfs": .015},
             {"timing_checks": {"all_constraints_met": True, "min_followup_met": False}},
             {"timing_checks": {"all_constraints_met": False, "user_accepted": "false"}}):
    payload = json.loads(original)
    payload.update(edit)
    results.write_text(json.dumps(payload), encoding="utf-8")
    (out / "gsd_report.docx").touch()  # Isolate content checks from the staleness check.
    run(gate, expect=1)
payload = json.loads(original)
payload["os_z_upper"][0] = "Inf"
payload["os_hr_upper"][0] = None
results.write_text(json.dumps(payload), encoding="utf-8")
run([sys.executable, "gsd_report.py", str(out)])
with ZipFile(out / "gsd_report.docx") as doc:
    assert b"Not tested" in doc.read("word/document.xml")
    assert b"meets all targets" not in doc.read("word/document.xml")
results.write_bytes(original)
run([sys.executable, "gsd_report.py", str(out)])
run(gate)

# the gate catches a hardcoded design value
with open(out / "gsd_report.py", "a", encoding="utf-8") as f:
    f.write('\nNOTE = "N = 675 patients"\n')
print(run(gate, expect=1))
# Q0 = B: lock recalculation recipe from analysis_time.md, then the --recalc gate
at = (skill / "analysis_time.md").read_text(encoding="utf-8").splitlines()
i = at.index("```r"); j = at.index("```", i + 1)
recalc = "\n".join(at[i + 1:j]).replace('out_dir <- file.path(tempdir(), "gsd_recalc")', f'out_dir <- "{out.as_posix()}"')
(out / "gsd_recalc.R").write_text(recalc, encoding="utf-8")
table = run([rscript, "gsd_recalc.R"])
assert "| FA | 500 | 540 | 1.00 | 0.02500 | 1.981 | 0.843 |" in table, table
print(run([sys.executable, str(skill / "scripts" / "check_deliverables.py"), str(out), "--recalc"]))
lock = out / "gsd_recalc.json"
saved = lock.read_bytes()
for edit in ({"events_observed": 200}, {"info_fraction": .56}, {"total_spend_check": .05}):
    data = json.loads(saved)
    data["hypotheses"][0]["table"][-1].update(edit)
    lock.write_text(json.dumps(data), encoding="utf-8")
    run(gate + ["--recalc"], expect=1)
lock.write_text('{"hypotheses":[]}', encoding="utf-8")
run(gate + ["--recalc"], expect=1)
lock.write_bytes(saved)
# Standard workflow, including stale results and edited Word tables.
from docx import Document

standard = out / "standard"
standard.mkdir()
design = standard / "gsd_design.R"
finish = [sys.executable, str(skill / "scripts" / "finish.py"), str(standard)]
standard_gate = gate[:-1] + [str(standard)]
for args in ('"PFS", c(234,334), 24, 20, log(2)/7.5, .70, .01, sfu=sfHSD, sfupar=-3',
             '"PFS", c(234,334), 24, 20, log(2)/7.5, .70, .01',
             '"OS", c(218,335), c(8,16,24,32,40), c(1,1,1,1,11), log(2)/14, .70, .006, futility=-6'):
    design.write_text('source(file.path(Sys.getenv("GSD_SKILL_DIR"),"scripts","gsd_lib.R"))\n'
                      f'write_survival_design(Sys.getenv("GSD_OUT_DIR"), "Test", {args})\n')
    assert "check_deliverables: PASS" in run(finish)
    document = standard / "gsd_report.docx"
    doc = Document(document)
    prose = "\n".join(p.text for p in doc.paragraphs)
    results = json.loads((standard / "gsd_results.json").read_text(encoding="utf-8"))
    prefix = results["endpoints"].lower() + "_"
    share = results[prefix + "cum_alpha"][0] / results["spec"]["alpha"]
    assert f"{share:.1%} of the one-sided alpha budget" in prose
    assert f"{results[prefix + 'cum_power'][0]:.1%}" in prose
    assert ("may continue despite a futility signal" in prose) == ("futility=" in args)
    if "sfupar=" in args:
        assert "sfupar = -3" in results["spending"]
        assert abs(results["pfs_z_upper"][0] - 2.349230) < 1e-6
    assert prose.count("percentage points") == 1
    result_file = standard / "gsd_results.json"
    for change in ("missing", "tolerance", "hr"):
        changed = json.loads(result_file.read_text(encoding="utf-8"))
        rows = changed["verification"]["checks"]
        if change == "missing":
            rows.pop(1)
        elif change == "tolerance":
            rows[1].update(simulated=10, tolerance=10)
        else:
            changed["spec"]["hr"] = .99
        result_file.write_text(json.dumps(changed), encoding="utf-8")
        run([sys.executable, str(standard / "gsd_report.py"), str(standard)])
        run(standard_gate, expect=1)
        result_file.write_text(json.dumps(results), encoding="utf-8")
    doc.tables[1].cell(1, 1).text = "999"
    doc.save(document)
    assert "Word tables differ" in run(standard_gate, expect=1)
design.write_text("# no design written")
run(finish, expect=1)
custom = standard / "gsd_report.py"
custom.write_text("# customized")
run(finish, expect=1)
assert custom.read_text() == "# customized"
print(f"test_end_to_end: PASS ({out})")
