#!/usr/bin/env python3
"""Heuristic reviewability scan of an R submission package (stdlib only).

Usage: scan_submission.py <package_dir> [--json]
Hits are candidates for manual confirmation, not verdicts.
"""
import json
import re
import sys
from pathlib import Path

R_EXT = {".r", ".rmd", ".qmd", ".rnw"}
SKIP_DIRS = {".git", "renv", ".Rproj.user", "node_modules"}

# (id, severity, description, regex)
RULES = [
    ("E1", "Blocker", "Absolute/OS-specific path",
     re.compile(r"""["'](?:/(?:home|mnt|opt|usr|data|projects?|net|nas|u\d*|Users)/|[A-Za-z]:[\\/]|(?:\\\\){1,2}[\w.-]+\\|~/)""")),
    ("E2", "Major", "Shell/OS-specific call or /tmp",
     re.compile(r"""\bsystem2?\s*\(|\bshell\s*\(|["']/tmp\b""")),
    ("D1", "Major", "Environment variable / option dependency",
     re.compile(r"\bSys\.getenv\s*\(|\bSys\.setenv\s*\(|\.Renviron|\.Rprofile")),
    ("D2", "Major", "Workspace state (load/attach/rm all)",
     re.compile(r"\battach\s*\(|\bload\s*\(|\brm\s*\(\s*list\s*=\s*ls\s*\(")),
    ("D3", "Major", "Interactive/manual step",
     re.compile(r"\bfile\.choose\s*\(|\breadline\s*\(|\bmenu\s*\(|\bView\s*\(|\bbrowser\s*\(")),
    ("D4", "Major", "Install or setwd inside script",
     re.compile(r"\binstall\.packages\s*\(|\b(?:devtools|remotes|pak)::install\w*\s*\(|\bsetwd\s*\(")),
    ("F2", "Minor", "source() call (check chain depth / dynamic args)",
     re.compile(r"\bsource\s*\(")),
    ("F2", "Major", "Dynamic source() path",
     re.compile(r"\bsource\s*\(\s*(?:paste0?|file\.path|sprintf)\s*\(")),
]

FUNC_DEF = re.compile(r"(?:<-|=)\s*function\s*\(")
LIB = re.compile(r"\b(?:library|require|requireNamespace)\s*\(\s*(?:package\s*=\s*)?[\"']?([A-Za-z][\w.]*)")
NS = re.compile(r"\b([A-Za-z][\w.]*):::?[A-Za-z_.]")
BASE_PKGS = {"base", "stats", "utils", "graphics", "grDevices", "methods",
             "datasets", "tools", "parallel", "grid", "splines", "stats4", "compiler"}


def strip_comment(line, mask=False):
    """Drop a trailing comment. With mask=True, also blank out string contents."""
    out, q, escaped = [], None, False
    for ch in line:
        if q:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == q:
                q = None
            if mask and q:
                ch = " "
        elif ch in "\"'":
            q = ch
        elif ch == "#":
            break
        out.append(ch)
    return "".join(out)


def body_kind(code):
    """Classify what follows the parameter list of the first function(...) on a line.

    "brace": body opens with { on this line (or params continue onto later lines);
    "pending": nothing follows, so a { may open on a later line;
    "expr": unbraced expression body, which opens no scope.
    """
    m = FUNC_DEF.search(code)
    level = 1
    for j in range(m.end(), len(code)):
        if code[j] == "(":
            level += 1
        elif code[j] == ")":
            level -= 1
            if level == 0:
                rest = code[j + 1:].strip()
                return "brace" if rest.startswith("{") else "pending" if not rest else "expr"
    return "brace"


def nesting_findings(lines, rel):
    """Flag functions defined inside other function bodies (brace-depth heuristic).

    Braces in strings/comments are ignored, and unbraced (expression-bodied)
    functions do not open a scope.
    """
    found, stack, depth, pending = [], [], 0, False  # stack: brace depth at which each function body opened
    for n, raw in enumerate(lines, 1):
        code = strip_comment(raw, mask=True)
        if pending and code.strip():
            if code.lstrip().startswith("{"):
                stack.append(depth + 1)
            pending = False
        if FUNC_DEF.search(code):
            if stack:
                found.append(("F3", "Major", "Function defined inside a function", rel, n, raw.strip()))
            kind = body_kind(code)
            if kind == "brace":
                stack.append(depth + 1)
            elif kind == "pending":
                pending = True
        for ch in code:
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                while stack and depth < stack[-1]:
                    stack.pop()
    return found


def scan(root):
    findings, pkgs, files = [], set(), []
    for p in sorted(root.rglob("*")):
        if any(part in SKIP_DIRS for part in p.relative_to(root).parts[:-1]) or not p.is_file():
            continue
        files.append(p)
    r_files = [p for p in files if p.suffix.lower() in R_EXT]
    names = {p.name.lower() for p in files}

    for p in r_files:
        rel = str(p.relative_to(root))
        try:
            lines = p.read_text(errors="replace").splitlines()
        except OSError as exc:
            raise OSError(f"Cannot scan {rel}: {exc}") from exc
        if len(lines) > 1000:
            findings.append(("F3", "Minor", f"Long file ({len(lines)} lines)", rel, 1, ""))
        for n, raw in enumerate(lines, 1):
            line = strip_comment(raw)
            for rid, sev, desc, rx in RULES:
                if rx.search(line):
                    findings.append((rid, sev, desc, rel, n, raw.strip()))
            for m in LIB.finditer(line):
                pkgs.add(m.group(1))
            for m in NS.finditer(line):
                pkgs.add(m.group(1))
        findings += nesting_findings(lines, rel)

    # Dynamic source() is also reported as plain source(); drop the duplicate.
    dyn = {(f[3], f[4]) for f in findings if f[2] == "Dynamic source() path"}
    findings = [f for f in findings if not (f[2].startswith("source() call") and (f[3], f[4]) in dyn)]

    env = {
        "renv.lock": "renv.lock" in names,
        "DESCRIPTION": "description" in names,
        "sessionInfo/package list": any("sessioninfo" in n or "session_info" in n or
                                        "packages" in n for n in names),
        "README": any(n.startswith("readme") for n in names),
        "entry point (run_all/main/master)": any(
            re.match(r"(run[_-]?all|main|master|run|00[_-]?run)\.r$", n) for n in names),
        ".Rprofile/.Renviron in package": bool({".rprofile", ".renviron"} & names),
        "R files found": len(r_files),
    }
    if not env["renv.lock"] and not env["sessionInfo/package list"]:
        findings.append(("B1", "Blocker", "No renv.lock or package/version record found", ".", 0, ""))
    if not env["entry point (run_all/main/master)"] and not env["README"]:
        findings.append(("F1", "Major", "No obvious entry point or README", ".", 0, ""))
    if env[".Rprofile/.Renviron in package"]:
        findings.append(("D1", "Major", "Startup file in package: confirm documented", ".", 0, ""))
    return findings, sorted(pkgs - BASE_PKGS), env


def main():
    args = [a for a in sys.argv[1:] if a != "--json"]
    if len(args) != 1 or not Path(args[0]).is_dir():
        sys.exit("usage: scan_submission.py <package_dir> [--json]")
    root = Path(args[0])
    try:
        findings, pkgs, env = scan(root)
    except OSError as exc:
        sys.exit(str(exc))
    if "--json" in sys.argv:
        print(json.dumps({"environment": env, "packages_referenced": pkgs,
                          "findings": [dict(zip(("id", "severity", "desc", "file", "line", "text"), f))
                                       for f in findings]}, indent=2))
        return
    print(f"Package: {root}\n\nPackage-level signals:")
    for k, v in env.items():
        print(f"  {k}: {v}")
    print(f"\nPackages referenced ({len(pkgs)}), compare against lock file / CRAN:\n  " + ", ".join(pkgs))
    print(f"\nCandidate findings ({len(findings)}) -- confirm each manually:")
    order = {"Blocker": 0, "Major": 1, "Minor": 2}
    for rid, sev, desc, f, n, text in sorted(findings, key=lambda x: (order[x[1]], x[3], x[4])):
        print(f"  [{sev}] {rid} {desc} -- {f}:{n}  {text[:100]}")


if __name__ == "__main__":
    main()
