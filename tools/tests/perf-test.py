"""Offline acceptance checks; the gh stub never opens a socket."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import sys

sys.dont_write_bytecode = True

TOOLS = Path(__file__).resolve().parents[1]


class PerfTests(unittest.TestCase):
    def test_one_issue_is_idempotent_and_closed_issues_are_ignored(self):
        # Keep test fixtures in the worktree, including the executable gh stub.
        with tempfile.TemporaryDirectory(dir=TOOLS / "tests") as directory:
            root = Path(directory)
            fixture = root / "issues.json"
            fixture.write_text((TOOLS / "tests/fixtures/perf/open.json").read_text())
            stub = root / "gh"
            stub.write_text('#!/bin/sh\ncat "$(dirname "$0")/issues.json"\n')
            stub.chmod(0o755)
            (root / "bites.json").write_text('{"bites": []}\n')
            environment = {**os.environ, "PATH": str(root) + os.pathsep + os.defpath}

            def run():
                return subprocess.run(
                    ["/usr/bin/python3", str(TOOLS / "perf.py"), "--root", str(root)],
                    env=environment, text=True, capture_output=True, check=True,
                ).stdout.strip()

            self.assertNotEqual(run(), "NOCHANGE")
            bites = json.loads((root / "bites.json").read_text())["bites"]
            self.assertEqual(len(bites), 1)
            self.assertEqual(bites[0]["id"], "PERF.launchMs-2026-11-04")
            self.assertEqual(bites[0]["tier"], "T2")
            ledger = root / "perf/app-nightly.md"
            self.assertEqual(len(ledger.read_text().splitlines()), 1)
            self.assertEqual(run(), "NOCHANGE")
            self.assertEqual(len(json.loads((root / "bites.json").read_text())["bites"]), 1)
            self.assertEqual(len(ledger.read_text().splitlines()), 1)
            fixture.write_text((TOOLS / "tests/fixtures/perf/closed.json").read_text())
            self.assertEqual(run(), "NOCHANGE")

    def test_closed_issue_creates_nothing(self):
        spec = importlib.util.spec_from_file_location("perf", TOOLS / "perf.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory(dir=TOOLS / "tests") as directory:
            root = Path(directory)
            issues = json.loads((TOOLS / "tests/fixtures/perf/closed.json").read_text())
            self.assertEqual(module.process(root, issues), 0)
            self.assertFalse((root / "bites.json").exists())


if __name__ == "__main__":
    unittest.main()
