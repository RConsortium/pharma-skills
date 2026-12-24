"""Exercise the reader through its public CLI, using only synthetic documents."""

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


READER = Path(__file__).resolve().parents[1] / "scripts" / "prepare_documents.py"


class ReaderTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.write("questions.txt", "What is the planned power?\nWhen is the interim analysis?")
        self.write("protocol.md", "## Design\r\nPlanned power is 90% with α = 0.025.\r\n")
        self.write("sap.mmd", "## Design\nThe interim analysis occurs at 150 events.")

    def write(self, name, text):
        (self.folder / name).write_bytes(text.encode("utf-8"))

    def run_reader(self, out="review", second="SAP", success=True):
        result = subprocess.run(
            [sys.executable, "-B", str(READER), "--questions", "questions.txt",
             "--doc", "Protocol v2", "protocol.md", "--doc", second, "sap.mmd", "--out", out],
            cwd=self.folder, capture_output=True,
        )
        self.assertEqual(result.returncode, 0 if success else 2, result.stderr)
        return self.folder / out

    def test_verbatim_sources_and_line_references(self):
        root = self.run_reader()
        source = (root / "source.md").read_bytes()
        prompt = (root / "prompt.md").read_bytes()
        self.assertEqual(source, b"## Protocol v2\n\n" + (self.folder / "protocol.md").read_bytes()
                         + b"\n\n## SAP\n\n" + (self.folder / "sap.mmd").read_bytes())
        self.assertIn(b"[Protocol v2 | source.md lines", prompt)
        self.assertIn(b"[SAP | source.md lines", prompt)
        self.assertIn(b"90%", prompt)
        self.assertIn(b"150 events", prompt)
        lines = source.splitlines(keepends=True)
        meta = json.loads((root / "manifest.json").read_bytes())
        for key, name in [("source", "source.md"), ("index", "headings.txt"), ("message", "prompt.md")]:
            self.assertEqual(meta[key], hashlib.sha256((root / name).read_bytes()).hexdigest())
        previous = 0
        for start, end in meta["ranges"]:
            self.assertGreater(start, previous)
            self.assertIn(f"source.md lines {start}-{end}".encode(), prompt)
            self.assertIn(b"".join(lines[start - 1:end]), prompt)
            previous = end
        for item in (root / "headings.txt").read_bytes().splitlines():
            number, title = item.split(b"\t", 1)
            self.assertEqual(lines[int(number) - 1].strip(), title)

    def test_budget_and_repeatability(self):
        self.write("protocol.md", "".join(f"Power scenario {n}: 90%.\n" for n in range(3000)))
        first, second = self.run_reader(), self.run_reader("again")
        for path in first.iterdir():
            self.assertEqual(path.read_bytes(), (second / path.name).read_bytes())
        meta = json.loads((first / "manifest.json").read_bytes())
        self.assertGreater(meta["total_chars"], 28_000)
        lines = (first / "source.md").read_bytes().decode("utf-8").splitlines(keepends=True)
        count = sum(len("".join(lines[a - 1:b])) for a, b in meta["ranges"])
        self.assertEqual(count, meta["selected_chars"])
        self.assertLessEqual(count, 28_000)
        self.assertIn(b"150 events", (first / "prompt.md").read_bytes())
        self.assertIn(b"scenario 2999", (first / "source.md").read_bytes())
        self.assertNotIn(b"scenario 2999", (first / "prompt.md").read_bytes())

    def test_utf8_bom_does_not_hide_first_heading(self):
        self.write("questions.txt", "\ufeffWhat is the planned power?")
        self.write("protocol.md", "\ufeff## Power\nTarget power is 90%.")
        root = self.run_reader()
        self.assertIn(b"3\t## Power\n", (root / "headings.txt").read_bytes())
        self.assertIn((self.folder / "protocol.md").read_bytes(), (root / "source.md").read_bytes())
        self.assertTrue((root / "prompt.md").read_bytes().startswith(b"1. What"))

    def test_labels_are_not_evidence(self):
        self.write("questions.txt", "What is the SAP stopping boundary?")
        self.write("sap.mmd", "Visit diary and administrative contacts.\n" * 100)
        root = self.run_reader()
        self.assertEqual(json.loads((root / "manifest.json").read_bytes())["ranges"], [])
        self.assertIn(b"## SAP", (root / "headings.txt").read_bytes())

    def test_multiple_questions_leave_room_for_a_second_document(self):
        self.write("questions.txt", "\n".join(f"Eventrate for cohort {n}?" for n in range(9)))
        self.write("protocol.md", "".join("eventrate " * 150 + f"{n}\n" for n in range(40)))
        self.write("sap.mmd", "eventrate " * 100 + "updated assumptions\n")
        root = self.run_reader()
        self.assertIn(b"updated assumptions", (root / "prompt.md").read_bytes())

    def test_no_match_and_oversized_row(self):
        self.write("questions.txt", "Zirconium?")
        self.write("protocol.md", "Zirconium " + "x" * 30_000)
        root = self.run_reader()
        self.assertIn(b"Search the full source", (root / "prompt.md").read_bytes())
        self.assertIn(b"Zirconium", (root / "source.md").read_bytes())
        self.assertEqual(json.loads((root / "manifest.json").read_bytes())["ranges"], [])

    def test_rejects_invalid_inputs_and_existing_output(self):
        self.assertFalse(self.run_reader(second="Protocol v2", success=False).exists())
        out = self.run_reader()
        (out / "prompt.md").write_bytes(b"Keep me")
        self.run_reader(success=False)
        self.assertEqual((out / "prompt.md").read_bytes(), b"Keep me")
        self.write("questions.txt", " \n")
        self.assertFalse(self.run_reader("empty", success=False).exists())


if __name__ == "__main__":
    unittest.main()
