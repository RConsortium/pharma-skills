#!/usr/bin/env python3
"""Lint the skill's R snippets in all markdown files.

Each rule encodes a real bug or trap this skill actually shipped (2026-12):
  R1  sfPoints(): sfupar holds CUMULATIVE alpha fractions and its final
      element must be 1 (analysis-time-update review: silently wrong spend).
  R2  Any ```r block calling gsCP( must be runnable: every free variable
      assigned in-comment only ("# z_obs = ...") is a violation unless the
      block actually assigns it (PR review: snippet copy-pasted non-runnable).
  R3  gsDesign(/gsSurv( call with test.type = 4 and no beta= AND no
      planned delta= in the same call: the futility boundary collapses onto
      the efficacy boundary (#232 review: silent design corruption).
Usage: python3 tests/lint_docs.py [skill_dir]   (default: parent of tests/)
Exit 0 = clean, 1 = violations (printed as file:line rule message)."""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent


def r_blocks(md: Path):
    """Yield (block_text, start_line) for every ```r fenced block."""
    lines = md.read_text(encoding="utf-8", errors="replace").splitlines()
    i = 0
    while i < len(lines):
        if lines[i].strip() == "```r":
            j = i + 1
            while j < len(lines) and lines[j].strip() != "```":
                j += 1
            yield "\n".join(lines[i + 1 : j]), i + 2
            i = j + 1
        else:
            i += 1
    return


def call_args(block: str, func: str):
    """Crude balanced-paren argument text for each func( occurrence."""
    for m in re.finditer(re.escape(func) + r"\s*\(", block):
        depth, k = 1, m.end()
        while k < len(block) and depth:
            if block[k] == "(":
                depth += 1
            elif block[k] == ")":
                depth -= 1
            k += 1
        yield block[m.end() : k - 1]


def violations(md: Path, text: str, base: int):
    v = []
    # R1: sfupar (used with sfu = sfPoints) must end in 1; may be an argument
    # of gsDesign()/gsSurv(), not only a direct sfPoints() call.
    for m in re.finditer(r"sfupar\s*=\s*c\(([^)]*)\)", text):
        elems = [e.strip() for e in m.group(1).split(",") if e.strip()]
        if elems and elems[-1] not in ("1", "1.0"):
            line = base + text[: m.start()].count("\n")
            v.append((line, "R1", f"sfupar must end in 1, ends in {elems[-1]!r}"))
    # R2: gsCP(zi = z_obs) requires an actual assignment, not a comment
    if re.search(r"\bgsCP\s*\(", text):
        for m in re.finditer(r"\bzi\s*=\s*([A-Za-z._][\w.]*)", text):
            var = m.group(1)
            code = "\n".join(l for l in text.splitlines() if not l.strip().startswith("#"))
            if not re.search(rf"\b{re.escape(var)}\s*(<-|=)[^=]", code):
                line = base + text[: text.find(m.group(0))].count("\n")
                v.append((line, "R2", f"gsCP uses undefined {var!r} (comment does not count)"))
    # R3: test.type = 4 without beta/delta in the same call
    for func in ("gsDesign", "gsSurv"):
        for args in call_args(text, func):
            if re.search(r"test\.type\s*=\s*4\b", args):
                if not re.search(r"\bbeta\s*=", args) and not re.search(r"\bdelta\s*=", args):
                    line = base + text[: text.find("test.type")].count("\n")
                    v.append((line, "R3", f"{func}(test.type=4) without beta= or delta= (futility collapses)"))
    return v


def main() -> int:
    bad = 0
    for md in sorted(root.glob("*.md")):
        for text, base in r_blocks(md):
            for line, rule, msg in violations(md, text, base):
                print(f"{md.name}:{line} [{rule}] {msg}")
                bad += 1
    print(f"lint_docs: {'FAIL' if bad else 'PASS'} ({bad} violation(s))")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
