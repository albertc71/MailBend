#!/usr/bin/env python3
"""Offline and real-Bend negative controls for .github/scripts/verdict-split.py."""

import argparse
import hashlib
import importlib.util
import os
from pathlib import Path
import shlex
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / ".github/scripts/verdict-split.py"
SPEC = importlib.util.spec_from_file_location("verdict_split", SCRIPT)
verdict_split = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(verdict_split)

REQUIRE_BEND = False
VALID_LEAN_VERSION = (
    b"Lean (version 4.34.0, x86_64-unknown-linux-gnu, "
    b"commit 293d5d0c0c3f3dded4688b3ccd6a33939ac5102b, Release)\n"
)


def write_exec(path, body):
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
    path.chmod(0o755)
    return path


def printf_bytes(data):
    if isinstance(data, str):
        data = data.encode("utf-8")
    escaped = "".join(f"\\{byte:03o}" for byte in data)
    return f"printf '{escaped}'"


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
        check_stdout=b"ALL PROOFS CHECK\nUse --verdict for mathematical validity.\n",
        check_stderr=b"",
        emit_exit=0,
        emit_stdout=b"",
        emit_stderr=b"",
        emit_content=b"(bendtt-term)\n",
        create_output=True,
        emit_symlink=False,
    ):
        body = f"""if [ "$2" = "--check-only" ]; then
  printf 'check-only\\n' >> {shlex.quote(str(self.trace))}
  [ "${{BEND_NO_TELEMETRY:-}}" = "1" ] || exit 91
  {printf_bytes(check_stdout)}
  {printf_bytes(check_stderr)} >&2
  exit {check_exit}
elif [ "$2" = "-o" ]; then
  printf 'emit\\n' >> {shlex.quote(str(self.trace))}
  [ "${{BEND_NO_TELEMETRY:-}}" = "1" ] || exit 92
  case "$3" in *.bendtt) ;; *) exit 93 ;; esac
  if [ {1 if emit_symlink else 0} -eq 1 ]; then
    ln -s /etc/hosts "$3"
  elif [ {1 if create_output else 0} -eq 1 ]; then
    {printf_bytes(emit_content)} > "$3"
  fi
  {printf_bytes(emit_stdout)}
  {printf_bytes(emit_stderr)} >&2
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
        stdout=b"ALL PROOFS CHECK\n",
        stderr=b"",
    ):
        body = f"""printf 'bendtt\\n' >> {shlex.quote(str(self.trace))}
[ "${{LEAN_STACK_SIZE_KB:-}}" = "4194304" ] || exit 95
[ -s "$1" ] || exit 96
{printf_bytes(stdout)}
{printf_bytes(stderr)} >&2
exit {exit_code}
"""
        return write_exec(self.bin_dir / "bendtt", body)

    def make_fake_lean_pair(
        self,
        *,
        lean_dir=None,
        leanc_dir=None,
        version_stdout=VALID_LEAN_VERSION,
        version_stderr=b"",
        version_exit=0,
        trace_file=None,
        record_version_cwd=None,
    ):
        lean_parent = lean_dir if lean_dir is not None else self.bin_dir
        leanc_parent = leanc_dir if leanc_dir is not None else lean_parent
        lean_parent.mkdir(parents=True, exist_ok=True)
        leanc_parent.mkdir(parents=True, exist_ok=True)
        trace_target = trace_file if trace_file is not None else self.trace
        cwd_line = (
            f"pwd >> {shlex.quote(str(record_version_cwd))}\n"
            if record_version_cwd is not None
            else ""
        )

        lean = write_exec(
            lean_parent / "lean",
            f"""if [ "$1" = "--version" ]; then
  {cwd_line}{printf_bytes(version_stdout)}
  {printf_bytes(version_stderr)} >&2
  exit {version_exit}
fi
[ "$1" = "-c" ] && [ "$2" = "bendtt.c" ] && [ "$3" = "bendtt.lean" ] || exit 81
{cwd_line}printf 'lean\\n' >> {shlex.quote(str(trace_target))}
printf '/* c */\\n' > bendtt.c
""",
        )
        leanc = write_exec(
            leanc_parent / "leanc",
            f"""[ "$1" = "-O3" ] && [ "$2" = "-DNDEBUG" ] && [ "$3" = "bendtt.c" ] && [ "$4" = "-o" ] && [ "$5" = "bendtt" ] || exit 82
printf 'leanc\\n' >> {shlex.quote(str(trace_target))}
printf '#!/bin/sh\\nprintf "fresh-bendtt\\\\n" >> %s\\nprintf "ALL PROOFS CHECK\\\\n"\\n' {shlex.quote(str(trace_target))} > "$5"
chmod 755 "$5"
""",
        )
        return lean, leanc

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

    def test_check_only_failures_extra_stdout_and_cr_crlf_stop_before_emit(self):
        cases = (
            ("syntax or type error exit 1", {"check_exit": 1, "check_stderr": b"SOME PROOFS FAIL\n"},
             r"bend --check-only failed with exit code 1"),
            ("unexpected stderr on exit 0", {"check_stderr": b"warning: drift\n"},
             r"bend --check-only wrote unexpected stderr"),
            ("missing ALL PROOFS CHECK", {"check_stdout": b"SOME PROOFS FAIL\n"},
             r"returned unexpected stdout"),
            ("missing verdict hint line", {"check_stdout": b"ALL PROOFS CHECK\n"},
             r"returned unexpected stdout"),
            ("missing trailing LF",
             {"check_stdout": b"ALL PROOFS CHECK\nUse --verdict for mathematical validity."},
             r"returned unexpected stdout"),
            ("bare CR between lines",
             {"check_stdout": b"ALL PROOFS CHECK\rUse --verdict for mathematical validity.\n"},
             r"returned unexpected stdout"),
            ("bare CR terminator",
             {"check_stdout": b"ALL PROOFS CHECK\nUse --verdict for mathematical validity.\r"},
             r"returned unexpected stdout"),
            ("CRLF terminators",
             {"check_stdout": b"ALL PROOFS CHECK\r\nUse --verdict for mathematical validity.\r\n"},
             r"returned unexpected stdout"),
            ("arbitrary trailing line without SOME PROOFS FAIL",
             {"check_stdout": b"ALL PROOFS CHECK\nUse --verdict for mathematical validity.\nextra trailing line\n"},
             r"returned unexpected stdout"),
            ("trailing text on first line without SOME PROOFS FAIL",
             {"check_stdout": b"ALL PROOFS CHECK (warning)\nUse --verdict for mathematical validity.\n"},
             r"returned unexpected stdout"),
            ("trailing non-hint line after ALL PROOFS CHECK",
             {"check_stdout": b"ALL PROOFS CHECK\nunexpected second line\n"},
             r"returned unexpected stdout"),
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
             {"emit_exit": 0, "emit_stderr": b"BendTT: out of scope, so not in out.bendtt:\n- Foo: unsupported\n"},
             r"wrote stderr or out-of-scope notice"),
            ("any stderr with exit 0",
             {"emit_exit": 0, "emit_stderr": b"notice\n"},
             r"wrote stderr or out-of-scope notice"),
            ("unexpected stdout with exit 0",
             {"emit_exit": 0, "emit_stdout": b"unexpected\n"},
             r"wrote unexpected stdout"),
            ("non-zero emit exit",
             {"emit_exit": 2, "emit_stderr": b"SOME PROOFS FAIL\n"},
             r"bend -o \.bendtt failed with exit code 2"),
            ("missing output file",
             {"create_output": False},
             r"did not create out\.bendtt"),
            ("empty output file",
             {"emit_content": b""},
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

    def test_kernel_mismatch_cr_crlf_stderr_or_nonzero_exit_fails_closed(self):
        bend = self.make_fake_bend()
        cases = (
            ("non-zero kernel exit", {"exit_code": 1, "stdout": b"SOME PROOFS FAIL\n"},
             r"bendtt kernel check failed with exit code 1"),
            ("mismatched stdout", {"stdout": b"SOME PROOFS FAIL\n"},
             r"unexpected verdict"),
            ("extra stdout line", {"stdout": b"ALL PROOFS CHECK\nextra\n"},
             r"unexpected verdict"),
            ("bare CR terminator", {"stdout": b"ALL PROOFS CHECK\r"},
             r"unexpected verdict"),
            ("CRLF terminator", {"stdout": b"ALL PROOFS CHECK\r\n"},
             r"unexpected verdict"),
            ("missing trailing LF", {"stdout": b"ALL PROOFS CHECK"},
             r"unexpected verdict"),
            ("empty stdout", {"stdout": b""},
             r"unexpected verdict"),
            ("kernel stderr on exit 0", {"stderr": b"warning\n"},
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

    def test_fresh_private_kernel_build_ignores_poisoned_cached_bendtt_and_uses_build_dir_cwd(self):
        fake_home = self.root / "fake-home"
        bend_root = fake_home / ".bend"
        bendtt_lean = bend_root / "bend2" / "bendtt.lean"
        bendtt_lean.parent.mkdir(parents=True)
        content = b"-- synthetic bendtt kernel\n"
        bendtt_lean.write_bytes(content)
        digest16 = hashlib.sha256(content).hexdigest()[:16]

        # Plant a poisoned pre-existing ~/.bend/bendtt/<hash>/bendtt binary.
        poison_marker = self.root / "poison-executed"
        poison_bin = bend_root / "bendtt" / digest16 / "bendtt"
        poison_bin.parent.mkdir(parents=True)
        write_exec(
            poison_bin,
            f"touch {shlex.quote(str(poison_marker))}\nprintf 'ALL PROOFS CHECK\\n'\n",
        )

        cwd_log = self.root / "lean-cwds"
        toolchain_bin = fake_home / ".elan" / "toolchains" / verdict_split.LEAN_TOOLCHAIN_DIR / "bin"
        self.make_fake_lean_pair(
            lean_dir=toolchain_bin,
            leanc_dir=toolchain_bin,
            record_version_cwd=cwd_log,
        )
        bend = self.make_fake_bend()

        metrics = verdict_split.run_verdict(
            self.source,
            bend_bin=str(bend),
            bendtt_lean=bendtt_lean,
            time_bin=None,
            temp_root=self.temp_root,
            home_dir=fake_home,
            log=lambda _m: None,
        )
        self.assertGreater(metrics["bendtt_bytes"], 0)
        self.assertFalse(poison_marker.exists(), "pre-existing ~/.bend/bendtt binary must never run")
        self.assertEqual(
            self.recorded_trace(),
            ["lean", "leanc", "check-only", "emit", "fresh-bendtt"],
        )
        cwds = cwd_log.read_text(encoding="utf-8").splitlines()
        self.assertEqual(len(cwds), 2)
        self.assertEqual(cwds[0], cwds[1], "lean --version and lean -c must run from the same private build dir")
        self.assertTrue(Path(cwds[0]).is_relative_to(self.temp_root.resolve()))
        self.assert_temp_cleaned()

    def test_missing_pinned_lean_fails_closed_even_with_valid_path_proxies(self):
        fake_home = self.root / "empty-home"
        fake_home.mkdir()
        bendtt_lean = fake_home / ".bend" / "bend2" / "bendtt.lean"
        bendtt_lean.parent.mkdir(parents=True)
        bendtt_lean.write_bytes(b"-- synthetic bendtt kernel\n")

        # Put valid same-directory lean/leanc proxies reporting 4.34.0 on PATH.
        path_proxies = self.root / "path-proxies"
        self.make_fake_lean_pair(lean_dir=path_proxies, leanc_dir=path_proxies)
        bend = self.make_fake_bend()

        with patch.dict(os.environ, {"PATH": f"{path_proxies}:{os.environ.get('PATH', os.defpath)}"}):
            with self.assertRaisesRegex(
                verdict_split.VerdictError,
                r"pinned Lean 4\.34\.0 toolchain directory not found",
            ):
                verdict_split.run_verdict(
                    self.source,
                    bend_bin=str(bend),
                    bendtt_lean=bendtt_lean,
                    time_bin=None,
                    temp_root=self.temp_root,
                    home_dir=fake_home,
                    log=lambda _m: None,
                )
        self.assertEqual(self.recorded_trace(), [])
        self.assert_temp_cleaned()

    def test_symlink_escaping_pinned_toolchain_dir_fails_closed(self):
        fake_home = self.root / "symlink-home"
        bendtt_lean = fake_home / ".bend" / "bend2" / "bendtt.lean"
        bendtt_lean.parent.mkdir(parents=True)
        bendtt_lean.write_bytes(b"-- synthetic bendtt kernel\n")

        outside = self.root / "outside-bin"
        outside_lean, outside_leanc = self.make_fake_lean_pair(lean_dir=outside, leanc_dir=outside)
        toolchain_bin = fake_home / ".elan" / "toolchains" / verdict_split.LEAN_TOOLCHAIN_DIR / "bin"
        toolchain_bin.mkdir(parents=True)
        (toolchain_bin / "lean").symlink_to(outside_lean)
        (toolchain_bin / "leanc").symlink_to(outside_leanc)
        bend = self.make_fake_bend()

        with self.assertRaisesRegex(verdict_split.VerdictError, r"must stay inside"):
            verdict_split.run_verdict(
                self.source,
                bend_bin=str(bend),
                bendtt_lean=bendtt_lean,
                time_bin=None,
                temp_root=self.temp_root,
                home_dir=fake_home,
                log=lambda _m: None,
            )
        self.assertEqual(self.recorded_trace(), [])
        self.assert_temp_cleaned()

    def test_wrong_lean_version_fails_closed(self):
        bendtt_lean = self.root / "bendtt.lean"
        bendtt_lean.write_bytes(b"-- synthetic bendtt kernel\n")
        bend = self.make_fake_bend()

        for label, lean_kwargs, pattern in (
            ("wrong version 4.33.0",
             {"version_stdout": b"Lean (version 4.33.0, x86_64-unknown-linux-gnu, commit deadbeef, Release)\n"},
             r"unexpected Lean version \(expected 4\.34\.0\)"),
            ("CRLF in lean --version",
             {"version_stdout": VALID_LEAN_VERSION.replace(b"\n", b"\r\n")},
             r"unexpected Lean version \(expected 4\.34\.0\)"),
            ("non-zero lean --version",
             {"version_exit": 1, "version_stderr": b"toolchain error\n"},
             r"lean --version failed \(exit 1\)"),
            ("unexpected stderr on lean --version",
             {"version_stderr": b"warning\n"},
             r"lean --version wrote unexpected stderr"),
            ("extra line on lean --version",
             {"version_stdout": VALID_LEAN_VERSION + b"extra\n"},
             r"unexpected Lean version \(expected 4\.34\.0\)"),
        ):
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                lean, leanc = self.make_fake_lean_pair(**lean_kwargs)
                with self.assertRaisesRegex(verdict_split.VerdictError, pattern):
                    verdict_split.run_verdict(
                        self.source,
                        bend_bin=str(bend),
                        bendtt_lean=bendtt_lean,
                        lean_bin=str(lean),
                        leanc_bin=str(leanc),
                        time_bin=None,
                        temp_root=self.temp_root,
                        log=lambda _m: None,
                    )
                self.assertEqual(self.recorded_trace(), [])
                self.assert_temp_cleaned()

    def test_mismatched_lean_and_leanc_directories_fail_closed(self):
        bendtt_lean = self.root / "bendtt.lean"
        bendtt_lean.write_bytes(b"-- synthetic bendtt kernel\n")
        bend = self.make_fake_bend()
        lean, leanc = self.make_fake_lean_pair(
            lean_dir=self.root / "toolchain-a" / "bin",
            leanc_dir=self.root / "toolchain-b" / "bin",
        )
        with self.assertRaisesRegex(
            verdict_split.VerdictError,
            r"lean and leanc must come from the same toolchain directory",
        ):
            verdict_split.run_verdict(
                self.source,
                bend_bin=str(bend),
                bendtt_lean=bendtt_lean,
                lean_bin=str(lean),
                leanc_bin=str(leanc),
                time_bin=None,
                temp_root=self.temp_root,
                log=lambda _m: None,
            )
        self.assertEqual(self.recorded_trace(), [])
        self.assert_temp_cleaned()


class VerdictSplitRealBendTests(unittest.TestCase):
    @staticmethod
    def _find_bend():
        found = shutil.which("bend")
        if found:
            return found
        fallback = Path.home() / ".bend" / "bin" / "bend"
        return str(fallback) if fallback.is_file() and os.access(fallback, os.X_OK) else None

    @staticmethod
    def _has_pinned_lean():
        bin_dir = Path.home() / ".elan" / "toolchains" / verdict_split.LEAN_TOOLCHAIN_DIR / "bin"
        return (bin_dir / "lean").is_file() and (bin_dir / "leanc").is_file()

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
        # When pinned Lean v4.34.0 is installed locally, exercise the fresh private kernel build;
        # otherwise (e.g., source-checks without Lean), use a stub verifying the emitted file.
        kernel = None
        if not self._has_pinned_lean():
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
