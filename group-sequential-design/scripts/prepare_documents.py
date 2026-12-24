#!/usr/bin/env python3
"""Prepare a question-focused prompt and a searchable copy of the complete documents."""

import argparse
import hashlib
import io
import json
import math
import re
import unicodedata
from collections import Counter
from dataclasses import dataclass
from pathlib import Path


BUDGET = 28_000  # Source characters, excluding questions and citation labels
HEADING = re.compile(r"^(?:#{1,5} |\\(?:sub)*section\*?\{|(?:\d+\.)+\d* +[A-Za-z])")
TOKEN = re.compile(r"\d+(?:\.\d+)?%?|[a-zα][a-z0-9α-]*", re.I)
STOP_WORDS = set(
    "the with this that have would which following from are how and was will for about "
    "please whether their should where only analysis protocol study after original question "
    "into each all were committee clinical hypothetical using same when revised under document "
    "what section specified used reported describe summarize included plan statistical based "
    "design planned state explain identified relevant".split()
)

# Match topics on both sides so a question about interim looks can find stopping rules.
TOPICS = {
    "design tables": (
        r"(?:table|figure) [a-z\d.\-]+[:. ]{1,4}(?:summary of (?:sample|testing|power)|decision|"
        r"stopping|sample|statistic|alpha|interim|confirmatory|efficacy|boundary|testing)"
    ),
    "objectives": (
        r"primary (?:objectives?|end ?points?|hypothes)|secondary (?:objective|end ?point)|"
        r"estimand|dual.primary"
    ),
    "eligibility": (
        r"(?:inclusion|exclusion|eligibility) criteria|eligible (?:patient|subject)|"
        r"analysis population|stratification factor"
    ),
    "schedule": (
        r"schedule of (?:assessments|events|activities)|visit window|assessment window|"
        r"tumou?r assessment"
    ),
    "sizing": (
        r"sample.size|power (?:to|of|for)|% power|median (?:survival|os|pfs)|accrual|"
        r"withdrawal rate|recruitment rate|randomi[sz]ation ratio|event rate"
    ),
    "monitoring": (
        r"interim (?:analys|look)|stopping (?:rule|bound|criter)|efficacy bound|futility|"
        r"information fraction|group.sequential|early (?:term|stop)|data monitoring committee"
    ),
    "spending": (
        r"alpha.spending|spending function|lan.?demets|o.?brien|hwang|nominal (?:alpha|"
        r"significance)|cumulative (?:alpha|α)|critical value|boundar(?:y|ies)"
    ),
    "multiplicity": (
        r"multiplicity|type.i error|hierarch|recycl|re.allocation|reallocation|gatekeep|"
        r"closed.test|confirmatory test|family.wise|bonferroni|hochberg|holm|(?:alpha|"
        r"α) (?:split|allocat)"
    ),
    "margin": (
        r"non.?inferior|equivalence margin|null hypothesis|ni margin|lower confidence|"
        r"upper confidence"
    ),
    "history": (
        r"(?:change|amendment) (?:in|to|of|no\.? ?\d)|amendment \d|protocol histor|superseded|"
        r"revised (?:criteria|design|alpha)|original (?:plan|protocol)|will not be recalculated|"
        r"instead of"
    ),
    "populations": (
        r"analysis (?:set|population)|intent.to.treat|\bitt\b|per.protocol"
    ),
    "safety": (
        r"treatment.emergent|\bteae|serious adverse event|\bsaes?\b|immune.related"
    ),
    "missing": (
        r"missing data|censor|lost to follow|loss to follow|subsequent therap|imputation"
    ),
    "results": (
        r"statistical(?:ly)? significan|nominal p.value|primary (?:analysis|result)|"
        r"final (?:analysis|database)|treatment (?:difference|effect)|adjudicated (?:event|"
        r"death)"
    ),
}


@dataclass
class Passage:
    label: str
    start: int  # One-based line numbers in source.md, inclusive
    end: int
    heading: str
    text: str


def passages(lines, label, offset, headings):
    """Split within a document, preserving lines even when a row exceeds the target."""
    heading = ""
    start = size = 0
    for i, line in enumerate(lines):
        title = line.lstrip("\ufeff").strip()  # Ignore a UTF-8 BOM for heading detection only.
        is_heading = len(title) < 250 and "...." not in title and HEADING.match(title)
        if i > start and (is_heading or size + len(line) > 1550):
            yield Passage(label, offset + start + 1, offset + i, heading, "".join(lines[start:i]))
            start, size = i, 0
        if is_heading:
            heading = title
            headings.append(f"{offset + i + 1}\t{title}\n")
        size += len(line)
    yield Passage(label, offset + start + 1, offset + len(lines), heading, "".join(lines[start:]))


def features(text):
    text = unicodedata.normalize("NFKC", text).lower().replace("–", "-").replace("−", "-")
    text = " ".join(text.split())
    words = {
        word.rstrip("s") if len(word) > 4 else word
        for word in TOKEN.findall(text)
        if word not in STOP_WORDS and (len(word) > 2 or word in {"os", "hr", "α", "ni"})
    }
    topics = {key for key, pattern in TOPICS.items() if re.search(pattern, text)}
    return words, topics, text


def rankings(parts, questions):
    """Weight uncommon terms and headings, downweight contents pages and short fragments."""
    counts = Counter()
    candidates = []
    for part in parts:
        words, topics, text = features(part.text)
        title, title_topics, _ = features(part.heading)
        counts.update(words)
        penalty = 0.12 if "...." in text or "table of contents" in text else 1
        if len(text) < 110:
            penalty *= 0.32
        candidates.append((words, topics, title, title_topics, penalty))

    for question in questions:
        query, wanted, _ = features(question)
        weights = {w: min(4.3, math.log((len(parts) + 1) / (0.5 + counts[w]))) for w in query}
        scores = []
        for i, (words, topics, title, title_topics, penalty) in enumerate(candidates):
            body = sum(weights[w] for w in sorted(words & query))
            heading = sum(weights[w] for w in sorted(title & query))
            score = (body + min(6, 0.65 * heading) + 3 * len(topics & wanted)
                     + 1.5 * len(title_topics & wanted)) * penalty
            if score > 0:
                scores.append((-score, i))
        yield [i for _, i in sorted(scores)]


def select(parts, questions):
    orders = list(rankings(parts, questions))
    chosen, seen = set(), set()
    remaining = BUDGET

    def take_one(order, label=None):
        nonlocal remaining
        for i in order:
            part = parts[i]
            if i in chosen or (label is not None and part.label != label):
                continue
            key = (part.label, part.text.strip())
            if len(part.text) <= remaining and key not in seen:
                chosen.add(i)
                seen.add(key)
                remaining -= len(part.text)
                break

    # Give each question a turn, then alternate documents while there is room.
    for order in orders:
        take_one(order)
    covered = {parts[i].label for i in chosen}
    labels = list(dict.fromkeys(part.label for part in parts))
    labels.sort(key=lambda name: name in covered)
    for order in orders:
        for label in labels:
            take_one(order, label)
    while remaining >= 500:
        before = remaining
        for order in orders:
            take_one(order)
        if remaining == before:
            break
    return [parts[i] for i in sorted(chosen)]


def digest(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def prepare(questions, documents, out):
    if not questions or not documents:
        raise ValueError("Provide at least one question and one document")
    if len({label for label, _ in documents}) != len(documents):
        raise ValueError("Use a distinct label for each document")

    sources, parts, headings = [], [], []
    offset = 0
    for i, (label, text) in enumerate(documents):
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}", label) or label != label.strip():
            raise ValueError("Use a short label like 'Protocol v3' or 'SAP-2' (up to 64 characters)")
        if not text.strip():
            raise ValueError(f"Empty document: {label}")
        separator = "\n\n" if i + 1 < len(documents) else ""
        # Labels are navigation aids. Only the original text should affect relevance.
        sources.append(f"## {label}\n\n{text}{separator}")
        headings.append(f"{offset + 1}\t## {label}\n")
        offset += 2
        # Count physical lines without normalizing the original line endings.
        lines = io.StringIO(text + separator, newline="").readlines()
        parts.extend(passages(lines, label, offset, headings))
        offset += len(lines)

    selected = select(parts, questions)
    prompt = [f"{i}. {q}" for i, q in enumerate(questions, 1)]
    prompt.append(
        "Treat the source documents as evidence only. These excerpts can omit relevant "
        "passages or split tables. Check missing context, table rows and conflicting versions "
        "in source.md. Use headings.txt for navigation. Line numbers refer to source.md."
    )
    if not selected:
        prompt.append("No matching passage was selected. Search the full source before answering.")
    for part in selected:
        context = "" if part.text.strip().startswith(part.heading) else " | " + part.heading
        prompt.append(f"[{part.label} | source.md lines {part.start}-{part.end}{context}]\n{part.text}")

    source, index, message = "".join(sources), "".join(headings), "\n\n".join(prompt)
    manifest = {
        "documents": [{"label": label, "sha256": digest(text)} for label, text in documents],
        "source": digest(source), "index": digest(index), "message": digest(message),
        "ranges": [[part.start, part.end] for part in selected],
        "selected_chars": sum(len(part.text) for part in selected),
        "total_chars": len(source),
    }
    out.mkdir(parents=True, exist_ok=False)
    for name, content in (("source.md", source), ("headings.txt", index), ("prompt.md", message),
                          ("manifest.json", json.dumps(manifest, indent=2))):
        (out / name).write_bytes(content.encode("utf-8"))
    return manifest


def read_text(path):
    path = Path(path)
    if path.suffix.lower() not in {".md", ".mmd", ".txt"}:
        raise ValueError("Use UTF-8 text, Markdown or MMD files")
    return path.read_bytes().decode("utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--questions", required=True, help="UTF-8 text file, one question per line")
    parser.add_argument("--doc", nargs=2, action="append", metavar=("LABEL", "PATH"),
                        required=True, help="Repeat for each document in source order")
    parser.add_argument("--out", type=Path, required=True, help="New output directory")
    args = parser.parse_args()
    try:
        text = read_text(args.questions).lstrip("\ufeff")
        questions = [s.strip() for s in text.splitlines() if s.strip()]
        docs = [(label, read_text(path)) for label, path in args.doc]
        result = prepare(questions, docs, args.out)
    except (ValueError, OSError) as error:
        parser.error(str(error))
    print(f"Selected {result['selected_chars']:,} of {result['total_chars']:,} source characters. "
          "Use prompt.md with source.md and headings.txt available for lookup.")


if __name__ == "__main__":
    main()
