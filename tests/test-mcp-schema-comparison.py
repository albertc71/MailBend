#!/usr/bin/env python3
"""Lifecycle controls for the hosted comparison, without Bend or mail."""
import hashlib
import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("comparison", Path(__file__).with_name("compare-mcp-schema.py"))
comparison = importlib.util.module_from_spec(spec)
spec.loader.exec_module(comparison)


class ComparisonControls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        comparison.enable_subreaper()

    def test_partial_startup_line_is_deadline_bounded(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            launcher = root / "scripts/mailbend"
            launcher.write_text('#!/usr/bin/env python3\nimport sys,time\nsys.stdout.write("{"); sys.stdout.flush(); time.sleep(30)\n')
            launcher.chmod(0o755)
            real_select = comparison.select.select
            calls = 0
            def readiness(*args):
                nonlocal calls
                calls += 1
                return real_select(*args) if calls == 1 else ([], [], [])
            with patch.object(comparison.select, "select", side_effect=readiness):
                with self.assertRaisesRegex(AssertionError, "startup timeout"):
                    comparison.startup(root, comparison.clean_env(root))
            self.assertEqual(calls, 2)

    def test_startup_rejects_malformed_and_oversized_reply(self):
        for payload in ('"invalid\\n"', '"x" * (1024 * 1024 + 1)'):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "scripts").mkdir()
                launcher = root / "scripts/mailbend"
                launcher.write_text('#!/usr/bin/env python3\nimport sys,time\nsys.stdout.write(' + payload + '); sys.stdout.flush(); time.sleep(30)\n')
                launcher.chmod(0o755)
                with self.assertRaises((ValueError, AssertionError)):
                    comparison.startup(root, comparison.clean_env(root))

    def test_soak_uses_frozen_apparatus_and_checkout_launcher(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            frozen = root / "frozen"
            checkout = root / "checkout with spaces"
            apparatus = ("tests/fixtures/mailbox.json", "tests/fake_mail_server.py", "tests/gen-test-certs.sh")
            for path in apparatus:
                for tree, content in ((frozen, "frozen"), (checkout, "checkout")):
                    target = tree / path
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_text(content)
            (checkout / "bin").mkdir()
            (checkout / "bin/mailbend-core").write_text("checkout core")
            (checkout / "scripts").mkdir()
            launcher = checkout / "scripts/mailbend"
            launcher.write_text('#!/bin/sh\nprintf "%s" "$0:$1"\n')
            launcher.chmod(0o755)
            harness = frozen / "tests/test-soak.py"
            harness.write_text(
                "import subprocess\n"
                "def run(profile):\n"
                f"    for path in {apparatus!r}:\n"
                "        assert (ROOT / path).read_text() == 'frozen'\n"
                "    assert (ROOT / 'bin/mailbend-core').read_text() == 'checkout core'\n"
                "    launched = subprocess.check_output([ROOT / 'scripts/mailbend', 'mcp'], text=True)\n"
                f"    assert launched == {str(launcher) + ':mcp'!r}\n"
            )
            hashes = dict.fromkeys(apparatus, hashlib.sha256(b"frozen").hexdigest())
            with patch.object(comparison, "APPARATUS_SHA256", hashes, create=True), \
                 patch.object(comparison.signal, "signal"):
                self.assertEqual(comparison.child(checkout, harness), 0)

    def test_apparatus_mismatch_is_not_comparable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = "tests/gen-test-certs.sh"
            target = root / path
            target.parent.mkdir()
            target.write_text("changed")
            harness = root / "tests/test-soak.py"
            harness.write_text("def run(profile):\n    pass\n")
            hashes = {path: hashlib.sha256(b"frozen").hexdigest()}
            with patch.object(comparison, "APPARATUS_SHA256", hashes):
                with self.subTest(entry_point="child"), patch.object(comparison.signal, "signal"):
                    with self.assertRaisesRegex(AssertionError, "apparatus differs: tests/gen-test-certs.sh"):
                        comparison.child(root, harness)

                argv = ["compare-mcp-schema.py", "--reference", directory,
                        "--candidate", directory, "--harness", str(harness)]
                harness_hash = hashlib.sha256(harness.read_bytes()).hexdigest()
                with self.subTest(entry_point="main"), \
                     patch.object(sys, "argv", argv), \
                     patch.object(comparison, "HARNESS_SHA256", harness_hash), \
                     patch.object(comparison, "startup", side_effect=AssertionError("startup reached")):
                    with self.assertRaisesRegex(AssertionError, "apparatus differs: tests/gen-test-certs.sh"):
                        comparison.main()

    def test_candidate_failures_remain_blocking(self):
        rows = [{"side": side, "exit_code": 0} for side in ("reference", "candidate", "candidate", "reference")]
        self.assertEqual(comparison.comparison_failed(rows), 0)
        rows[0]["exit_code"] = 1
        self.assertEqual(comparison.comparison_failed(rows), 0)
        rows[2]["exit_code"] = 1
        self.assertEqual(comparison.comparison_failed(rows), 1)
        with self.assertRaisesRegex(AssertionError, "incomplete comparison"):
            comparison.comparison_failed(rows[:-1])

    def test_outer_timeout_reaps_separate_child_session(self):
        for exit_early in (False, True):
            with self.subTest(exit_early=exit_early):
                code = ('import subprocess,sys,time\n'
                        'child=subprocess.Popen([sys.executable,"-c","import time; time.sleep(60)"],start_new_session=True)\n'
                        'print(child.pid,flush=True)\n' + ('' if exit_early else 'time.sleep(60)\n'))
                proc = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE,
                                        text=True, start_new_session=True)
                child = int(proc.stdout.readline())
                try:
                    if exit_early:
                        proc.wait(timeout=5)
                    comparison.reap_timeout(proc)
                    identity = comparison.process_identity(child)
                    self.assertTrue(identity is None or identity[1] in ("Z", "X"))
                finally:
                    if proc.poll() is None:
                        proc.kill()
                        proc.wait()
                    identity = comparison.process_identity(child)
                    if identity is not None and identity[1] not in ("Z", "X"):
                        os.kill(child, 9)
                    proc.stdout.close()


if __name__ == "__main__":
    unittest.main()
