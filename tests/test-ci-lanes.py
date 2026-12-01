#!/usr/bin/env python3
"""Exercise the CI workflow's classifier and required check offline."""

import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/ci.yml"
LANES = {
    "source-checks", "proofs", "mutations", "claim-mutations",
    "rust", "fuzz", "installer-transport", "runtime",
}
FLAGS = {
    "core", "native", "formal", "tests", "ci", "docs_only",
    "proofs", "rust", "fuzz", "installer",
}


def run_job(job, cwd, **env):
    workflow = WORKFLOW.read_text(encoding="utf-8")
    match = re.search(rf"^  {job}:\n(.*?)(?=^  \S|\Z)", workflow, re.M | re.S)
    if match is None:
        raise AssertionError(f"CI is missing job {job}")
    command = re.search(r"^        run: \|\n((?:^ {10}[^\n]*\n|^\n)+)", match[1], re.M)
    if command is None:
        raise AssertionError(f"CI job {job} is missing its run block")
    return subprocess.run(
        ["bash", "-e", "-c", textwrap.dedent(command[1])],
        cwd=cwd, env={**os.environ, "GITHUB_WORKSPACE": str(ROOT), **env},
        text=True, capture_output=True,
    )


class Changes(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.git("init", "-q")
        self.git("config", "user.name", "CI fixture")
        self.git("config", "user.email", "ci-fixture@example.test")
        self.git("config", "commit.gpgsign", "false")
        self.base = self.commit()
        self.output = self.root / "outputs"

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.root), *args], text=True).strip()

    def commit(self):
        self.git("commit", "-qm", "Fixture", "--allow-empty")
        return self.git("rev-parse", "HEAD")

    def add(self, path):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("fixture\n", encoding="utf-8")
        self.git("add", "--", path)

    def classify(self, event, base="", head=""):
        self.output.unlink(missing_ok=True)
        run = run_job("changes", self.root, EVENT_NAME=event, BASE_SHA=base,
                      HEAD_SHA=head, GITHUB_OUTPUT=str(self.output))
        self.assertEqual(run.returncode, 0, run.stderr)
        outputs = dict(line.split("=", 1) for line in self.output.read_text().splitlines())
        self.assertEqual(set(outputs), FLAGS)
        self.assertLessEqual(set(outputs.values()), {"true", "false"})
        return {flag for flag, value in outputs.items() if value == "true"}

    def test_classifies_paths_from_the_base_and_head(self):
        cases = {
            "docs/CLI.md": {"docs_only"},
            "tests/test-output-schema.py": {"tests"},
            "src/imap.bend": {"core", "proofs"},
            "main.bend": {"core", "proofs"},
            "LAWS.bend": {"core", "formal", "proofs"},
            "PROOF.bend": {"core", "formal", "proofs"},
            "scripts/install-lean.sh": {"core", "proofs", "installer"},
            "scripts/install-rust.sh": {"core", "native", "proofs", "rust", "fuzz", "installer"},
            "native/mailbend-io/build.rs": {"native", "rust", "fuzz", "installer"},
            "src/helper-contract-version.bend": {"core", "native", "proofs", "rust", "fuzz", "installer"},
            "tests/formal/check-folder-status.py": {"tests", "formal", "proofs", "rust"},
            "tests/unit/folder-status.bend": {"tests", "formal", "proofs"},
            "tests/test-e2e.py": {"tests", "formal", "proofs"},
            "tests/fake_mail_server.py": {"tests", "installer"},
            "tests/auth_refusal_cases.py": {"tests", "installer"},
            "tests/formal/check-install-swap.py": {"tests", "formal", "proofs", "installer"},
            "tools/check-claims.py": {"tests", "formal", "proofs"},
            "README.md": {"docs_only", "formal", "proofs"},
            "docs/WRITING-LAWS.md": {"docs_only", "formal", "proofs"},
            "docs/safety-claims.json": {"docs_only", "formal", "proofs"},
            "docs/law-summaries.json": {"docs_only", "formal", "proofs"},
            "docs/PROOF-COVERAGE.md": {"docs_only", "formal", "proofs"},
            "docs/INCIDENTS.md": set(),
            "examples/scheduled/folder-counts.sh": set(),
            ".github/CODEOWNERS": {"ci", "proofs", "rust", "fuzz", "installer"},
        }
        for path, expected in cases.items():
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                actual = self.classify("pull_request", self.base, self.commit())
                self.assertEqual(actual, expected)
                if path in ("docs/CLI.md", "tests/test-output-schema.py", "src/imap.bend"):
                    print(f"{path}: true flags {', '.join(sorted(actual))}", flush=True)

    def test_ci_edits_and_other_events_enable_all_lanes(self):
        expected = FLAGS - {"docs_only"}
        for event in ("push", "workflow_dispatch", "schedule"):
            with self.subTest(event=event):
                self.assertEqual(self.classify(event), expected)
        for path in (".github/workflows/ci.yml", ".github/scripts/ci-lanes.py", ".gitattributes"):
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                self.assertEqual(self.classify("pull_request", self.base, self.commit()), expected)

    def test_rename_out_of_src_still_runs_proofs(self):
        self.add("src/example.bend")
        base = self.commit()
        (self.root / "docs").mkdir()
        self.git("mv", "src/example.bend", "docs/example.md")
        self.assertEqual(self.classify("pull_request", base, self.commit()), {"core", "proofs"})

    def test_compares_event_tips_even_when_they_have_diverged(self):
        self.add("src/base-only.bend")
        base = self.commit()
        self.git("reset", "--hard", self.base)
        self.add("docs/CLI.md")
        self.assertEqual(self.classify("pull_request", base, self.commit()), {"core", "proofs"})

    def test_invalid_diff_fails_instead_of_skipping(self):
        run = run_job("changes", self.root, EVENT_NAME="pull_request",
                      BASE_SHA="0" * 40, HEAD_SHA=self.base, GITHUB_OUTPUT=str(self.output))
        self.assertNotEqual(run.returncode, 0)
        self.assertFalse(self.output.exists())


class Checks(unittest.TestCase):
    def results(self, enabled):
        flags = {flag: str(enabled).lower() for flag in FLAGS}
        flags["docs_only"] = str(not enabled).lower()
        needs = dict.fromkeys(LANES, {"result": "success" if enabled else "skipped"})
        needs["source-checks"] = {"result": "success"}
        needs["changes"] = {"result": "success", "outputs": flags}
        return needs

    def check(self, needs, ok, detail=""):
        run = run_job("checks", ROOT, CI_NEEDS=json.dumps(needs))
        self.assertEqual(run.returncode == 0, ok, run.stderr)
        if detail:
            self.assertIn(detail, run.stderr)

    def test_accepts_success_and_expected_skips(self):
        self.check(self.results(True), True)
        self.check(self.results(False), True)

    def test_rejects_failure_cancellation_and_wrongly_skipped_lanes(self):
        for lane in LANES | {"changes"}:
            for result in ("failure", "cancelled", "skipped"):
                with self.subTest(lane=lane, result=result):
                    needs = self.results(True)
                    needs[lane] = {**needs[lane], "result": result}
                    self.check(needs, False, lane)
        for lane in LANES - {"source-checks"}:
            for result in ("failure", "cancelled"):
                with self.subTest(lane=lane, disabled_result=result):
                    needs = self.results(False)
                    needs[lane] = {"result": result}
                    self.check(needs, False, lane)

    def test_missing_or_invalid_flag_cannot_authorize_a_skip(self):
        needs = self.results(False)
        del needs["changes"]["outputs"]["rust"]
        self.check(needs, False, "rust")
        needs["changes"]["outputs"]["rust"] = "maybe"
        self.check(needs, False, "rust")

    def test_each_gate_uses_its_own_output(self):
        for flag, lanes in {
            "proofs": ("proofs", "mutations", "claim-mutations"),
            "installer": ("installer-transport",),
            "fuzz": ("fuzz",),
            "rust": ("rust",),
            "docs_only": ("runtime",),
        }.items():
            with self.subTest(flag=flag):
                needs = self.results(False)
                needs["changes"]["outputs"][flag] = "false" if flag == "docs_only" else "true"
                for lane in lanes:
                    needs[lane] = {"result": "success"}
                self.check(needs, True)
                for lane in lanes:
                    self.check({**needs, lane: {"result": "skipped"}}, False, lane)


if __name__ == "__main__":
    unittest.main()
