"""Run a confirmed single-endpoint design, verification, Word export and checks."""
import json
import os
from pathlib import Path
import subprocess
import sys

scripts = Path(__file__).resolve().parent


def main(out):
    env = dict(os.environ, GSD_SKILL_DIR=str(scripts.parent), GSD_OUT_DIR=str(out))
    generated = {"gsd_report.py": "survival_report.py", "gsd_verification.R": "gsd_verification.R"}
    for name, template in generated.items():
        path = out / name
        if path.exists() and path.read_bytes() != (scripts / template).read_bytes():
            sys.exit(f"Refusing to overwrite customized {path}. Use a fresh output directory.")
    for name, template in generated.items():
        (out / name).write_bytes((scripts / template).read_bytes())
    rscript = os.environ.get("RSCRIPT", "Rscript")
    results = out / "gsd_results.json"
    stamp = results.stat().st_mtime_ns if results.exists() else None
    for cmd in ([rscript, "--vanilla", out / "gsd_design.R"],
                [rscript, "--vanilla", out / "gsd_verification.R"],
                [sys.executable, out / "gsd_report.py", out],
                [sys.executable, scripts / "check_deliverables.py", out]):
        rc = subprocess.run(cmd, env=env).returncode
        if rc:
            return rc
        if not results.is_file() or results.stat().st_mtime_ns == stamp:
            sys.exit("The design script did not refresh gsd_results.json in the output folder.")
    r = json.loads((out / "gsd_results.json").read_text(encoding="utf-8"))
    print(json.dumps({"N": r["total_N"], **{k: r["spec"][k] for k in ("events", "times", "power")}}))
    return 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]).resolve()))
