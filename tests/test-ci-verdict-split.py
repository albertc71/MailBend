#!/usr/bin/env python3
"""Offline and real-Bend negative controls for .github/scripts/verdict-split.py."""

import argparse
import hashlib
import importlib.util
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / ".github/scripts/verdict-split.py"
SPEC = importlib.util.spec_from_file_location("verdict_split", SCRIPT)
verdict_split = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(verdict_split)

REQUIRE_BEND = False


def write_exec(path, body):
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
    path.chmod(0o755)
    return path


class VerdictSplitStubTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        self.temp_root = self.root / "tmp"
        self.temp_root.mkdir()
        self.trace = self.root / "trace"
        self.source = self.root / "sample.bend"
        self.source.write_text("import Base\n", encoding="utf-8")

    def recorded_trace(self):
        return self.trace.read_text(encoding="ascii").splitlines() if self.trace.exists() else []

    def assert_temp_cleaned(self):
        self.assertEqual(list(self.temp_root.iterdir()), [])

    def make_fake_bend(
        self,
        *,
        check_exit=0,
        check_stdout="ALL PROOFS CHECK\nUse --verdict for mathematical validity.\n",
        check_stderr="",
        emit_exit=0,
        emit_stdout="",
        emit_stderr="",
        emit_content="(bendtt-term)\n",
        create_output=True,
        emit_symlink=False,
    ):
        body = f"""if [ "$2" = "--check-only" ]; then
  printf 'check-only\\n' >> {shlex.quote(str(self.trace))}
  [ "${{BEND_NO_TELEMETRY:-}}" = "1" ] || exit 91
  printf '%s' {shlex.quote(check_stdout)}
  printf '%s' {shlex.quote(check_stderr)} >&2
  exit {check_exit}
elif [ "$2" = "-o" ]; then
  printf 'emit\\n' >> {shlex.quote(str(self.trace))}
  [ "${{BEND_NO_TELEMETRY:-}}" = "1" ] || exit 92
  case "$3" in *.bendtt) ;; *) exit 93 ;; esac
  if [ {1 if emit_symlink else 0} -eq 1 ]; then
    ln -s /etc/hosts "$3"
  elif [ {1 if create_output else 0} -eq 1 ]; then
    printf '%s' {shlex.quote(emit_content)} > "$3"
  fi
  printf '%s' {shlex.quote(emit_stdout)}
  printf '%s' {shlex.quote(emit_stderr)} >&2
  exit {emit_exit}
else
  exit 94
fi
"""
        return write_exec(self.bin_dir / "bend", body)

    def make_fake_bendtt(
        self,
        *,
        exit_code=0,
        stdout="ALL PROOFS CHECK\n",
        stderr="",
    ):
        body = f"""printf 'bendtt\\n' >> {shlex.quote(str(self.trace))}
[ "${{LEAN_STACK_SIZE_KB:-}}" = "4194304" ] || exit 95
[ -s "$1" ] || exit 96
printf '%s' {shlex.quote(stdout)}
printf '%s' {shlex.quote(stderr)} >&2
exit {exit_code}
"""
        return write_exec(self.bin_dir / "bendtt", body)

    def test_happy_path_runs_sequentially_and_cleans_tempdir(self):
        bend = self.make_fake_bend()
        bendtt = self.make_fake_bendtt()
        logs = []
        metrics = verdict_split.run_verdict(
            self.source,
            bend_bin=str(bend),
            bendtt_bin=str(bendtt),
            time_bin=None,
            temp_root=self.temp_root,
            log=logs.append,
        )
        self.assertEqual(self.recorded_trace(), ["check-only", "emit", "bendtt"])
        self.assertEqual(logs[-1], "ALL PROOFS CHECK")
        self.assertGreater(metrics["bendtt_bytes"], 0)
        self.assert_temp_cleaned()

    def test_check_only_failures_stop_before_emit_and_kernel(self):
        cases = (
            ("syntax or type error exit 1", {"check_exit": 1, "check_stderr": "SOME PROOFS FAIL\n"},
             r"bend --check-only failed with exit code 1"),
            ("unexpected stderr on exit 0", {"check_stderr": "warning: drift\n"},
             r"bend --check-only wrote unexpected stderr"),
            ("missing ALL PROOFS CHECK", {"check_stdout": "SOME PROOFS FAIL\n"},
             r"did not report ALL PROOFS CHECK"),
        )
        bendtt = self.make_fake_bendtt()
        for label, kwargs, pattern in cases:
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                bend = self.make_fake_bend(**kwargs)
                with self.assertRaisesRegex(verdict_split.VerdictError, pattern):
                    verdict_split.run_verdict(
                        self.source,
                        bend_bin=str(bend),
                        bendtt_bin=str(bendtt),
                        time_bin=None,
                        temp_root=self.temp_root,
                        log=lambda _m: None,
                    )
                self.assertEqual(self.recorded_trace(), ["check-only"])
                self.assert_temp_cleaned()

    def test_emit_oos_stderr_and_invalid_output_fail_closed_before_kernel(self):
        # Bend 2.0.35 cli_emit writes out-of-scope notices to stderr while still exiting 0.
        cases = (
            ("out of scope stderr with exit 0",
             {"emit_exit": 0, "emit_stderr": "BendTT: out of scope, so not in out.bendtt:\n- Foo: unsupported\n"},
             r"wrote stderr or out-of-scope notice"),
            ("any stderr with exit 0",
             {"emit_exit": 0, "emit_stderr": "notice\n"},
             r"wrote stderr or out-of-scope notice"),
            ("unexpected stdout with exit 0",
             {"emit_exit": 0, "emit_stdout": "unexpected\n"},
             r"wrote unexpected stdout"),
            ("non-zero emit exit",
             {"emit_exit": 2, "emit_stderr": "SOME PROOFS FAIL\n"},
             r"bend -o \.bendtt failed with exit code 2"),
            ("missing output file",
             {"create_output": False},
             r"did not create out\.bendtt"),
            ("empty output file",
             {"emit_content": ""},
             r"out\.bendtt is empty"),
            ("symlinked output file",
             {"emit_symlink": True},
             r"not a regular file"),
        )
        bendtt = self.make_fake_bendtt()
        for label, kwargs, pattern in cases:
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                bend = self.make_fake_bend(**kwargs)
                with self.assertRaisesRegex(verdict_split.VerdictError, pattern):
                    verdict_split.run_verdict(
                        self.source,
                        bend_bin=str(bend),
                        bendtt_bin=str(bendtt),
                        time_bin=None,
                        temp_root=self.temp_root,
                        log=lambda _m: None,
                    )
                self.assertEqual(self.recorded_trace(), ["check-only", "emit"])
                self.assert_temp_cleaned()

    def test_kernel_mismatch_stderr_or_nonzero_exit_fails_closed(self):
        bend = self.make_fake_bend()
        cases = (
            ("non-zero kernel exit", {"exit_code": 1, "stdout": "SOME PROOFS FAIL\n"},
             r"bendtt kernel check failed with exit code 1"),
            ("mismatched stdout", {"stdout": "SOME PROOFS FAIL\n"},
             r"unexpected verdict"),
            ("extra stdout line", {"stdout": "ALL PROOFS CHECK\nextra\n"},
             r"unexpected verdict"),
            ("empty stdout", {"stdout": ""},
             r"unexpected verdict"),
            ("kernel stderr on exit 0", {"stderr": "warning\n"},
             r"bendtt kernel check wrote unexpected stderr"),
        )
        for label, kwargs, pattern in cases:
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                bendtt = self.make_fake_bendtt(**kwargs)
                with self.assertRaisesRegex(verdict_split.VerdictError, pattern):
                    verdict_split.run_verdict(
                        self.source,
                        bend_bin=str(bend),
                        bendtt_bin=str(bendtt),
                        time_bin=None,
                        temp_root=self.temp_root,
                        log=lambda _m: None,
                    )
                self.assertEqual(self.recorded_trace(), ["check-only", "emit", "bendtt"])
                self.assert_temp_cleaned()

    def test_kernel_build_uses_exact_lean_flags_and_caches_by_sha256(self):
        bendtt_lean = self.root / "bendtt.lean"
        content = b"-- synthetic bendtt kernel\n"
        bendtt_lean.write_bytes(content)
        digest16 = hashlib.sha256(content).hexdigest()[:16]
        cache_root = self.root / "cache"
        lean_trace = self.root / "lean-trace"

        lean = write_exec(
            self.bin_dir / "lean",
            f"""[ "$1" = "-c" ] && [ "$2" = "bendtt.c" ] && [ "$3" = "bendtt.lean" ] || exit 81
printf 'lean\\n' >> {shlex.quote(str(lean_trace))}
printf '/* c */\\n' > bendtt.c
""",
        )
        leanc = write_exec(
            self.bin_dir / "leanc",
            f"""[ "$1" = "-O3" ] && [ "$2" = "-DNDEBUG" ] && [ "$3" = "bendtt.c" ] && [ "$4" = "-o" ] && [ "$5" = "bendtt" ] || exit 82
printf 'leanc\\n' >> {shlex.quote(str(lean_trace))}
printf '#!/bin/sh\\nprintf "ALL PROOFS CHECK\\\\n"\\n' > "$5"
chmod 755 "$5"
""",
        )
        first = verdict_split.ensure_kernel_binary(
            bend_bin=str(self.make_fake_bend()),
            bendtt_lean=bendtt_lean,
            kernel_cache_root=cache_root,
            lean_bin=str(lean),
            leanc_bin=str(leanc),
            log=lambda _m: None,
        )
        self.assertEqual(first, cache_root / digest16 / "bendtt")
        self.assertEqual(lean_trace.read_text(encoding="ascii").splitlines(), ["lean", "leanc"])

        # Second call reuses the cached kernel binary without rebuilding.
        second = verdict_split.ensure_kernel_binary(
            bend_bin=str(self.make_fake_bend()),
            bendtt_lean=bendtt_lean,
            kernel_cache_root=cache_root,
            lean_bin=str(lean),
            leanc_bin=str(leanc),
            log=lambda _m: None,
        )
        self.assertEqual(second, first)
        self.assertEqual(lean_trace.read_text(encoding="ascii").splitlines(), ["lean", "leanc"])


class VerdictSplitRealBendTests(unittest.TestCase):
    @staticmethod
    def _find_bend():
        found = shutil.which("bend")
        if found:
            return found
        fallback = Path.home() / ".bend" / "bin" / "bend"
        return str(fallback) if fallback.is_file() and os.access(fallback, os.X_OK) else None

    def setUp(self):
        self.bend = self._find_bend()
        if self.bend is None:
            if REQUIRE_BEND:
                self.fail("bend executable is required (--require-bend) but not found")
            self.skipTest("bend executable not installed")
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.temp_root = self.root / "tmp"
        self.temp_root.mkdir()

    def test_real_broken_proof_fails_closed_before_kernel(self):
        broken = self.root / "broken.bend"
        broken.write_text(
            "import Base\n\ndef bad() -> {1 == 2 : U32}:\n  {==}\n",
            encoding="utf-8",
        )
        kernel_called = self.root / "kernel-called"
        fake_bendtt = write_exec(
            self.root / "bendtt",
            f"touch {shlex.quote(str(kernel_called))}\nprintf 'ALL PROOFS CHECK\\n'\n",
        )
        with self.assertRaisesRegex(verdict_split.VerdictError, r"bend --check-only failed"):
            verdict_split.run_verdict(
                broken,
                bend_bin=self.bend,
                bendtt_bin=str(fake_bendtt),
                time_bin=None,
                temp_root=self.temp_root,
                log=lambda _m: None,
            )
        self.assertFalse(kernel_called.exists())
        self.assertEqual(list(self.temp_root.iterdir()), [])

    def test_real_valid_proof_emits_nonempty_bendtt_without_stderr(self):
        valid = self.root / "valid.bend"
        valid.write_text(
            "import Base\n\ndef id(x: U32) -> U32:\n  x\n\ndef ok(x: U32) -> {id(x) == x : U32}:\n  {==}\n",
            encoding="utf-8",
        )
        # Use real cached bendtt if present; otherwise a stub verifying the emitted file.
        cached = sorted((Path.home() / ".bend" / "bendtt").glob("*/bendtt"))
        if cached:
            kernel = str(cached[0])
        else:
            kernel = str(
                write_exec(
                    self.root / "bendtt",
                    '[ -s "$1" ] || exit 1\nprintf "ALL PROOFS CHECK\\n"\n',
                )
            )
        logs = []
        metrics = verdict_split.run_verdict(
            valid,
            bend_bin=self.bend,
            bendtt_bin=kernel,
            time_bin=None,
            temp_root=self.temp_root,
            log=logs.append,
        )
        self.assertEqual(logs[-1], "ALL PROOFS CHECK")
        self.assertGreater(metrics["bendtt_bytes"], 0)
        self.assertEqual(list(self.temp_root.iterdir()), [])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--require-bend", action="store_true")
    known, remaining = parser.parse_known_args()
    REQUIRE_BEND = known.require_bend
    unittest.main(argv=[sys.argv[0], *remaining])
