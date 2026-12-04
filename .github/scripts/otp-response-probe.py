#!/usr/bin/env python3
"""Compile and run the default-size OTP response probe in two sequential processes."""

import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time

FIXTURE = Path("tests/otp-response-cost.bend")
MAX_RSS_KIB = 8_388_608
COMPILE_BUDGET_SECONDS = 120.0
RUN_TIMEOUT_SECONDS = 5.0
EXPECTED_OUTPUT = b"masked default-size response"
CLANG_FLAGS = ("-std=c11", "-O3")
CLANG_LIBS = ("-lpthread", "-lm")
TIME_BIN = "/usr/bin/time"


class ProbeError(RuntimeError):
    """Raised when any compile, memory, timing, or masking invariant fails."""


def _kill_process_group(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def _run_bounded(command, *, timeout, cwd, env, stdout, stderr):
    if timeout <= 0:
        raise subprocess.TimeoutExpired(command, 0.0)
    proc = subprocess.Popen(
        command,
        cwd=cwd,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=stdout,
        stderr=stderr,
        start_new_session=True,
    )
    try:
        output, _ = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        _kill_process_group(proc)
        proc.communicate()
        raise
    except BaseException:
        if proc.poll() is None:
            _kill_process_group(proc)
            proc.wait()
        raise
    return proc.returncode, output


def parse_peak_rss_kib(path):
    if not path.is_file() or path.is_symlink():
        raise ProbeError(f"missing peak RSS file {path.name}")
    try:
        text = path.read_text(encoding="ascii").strip()
    except (OSError, UnicodeDecodeError) as exc:
        raise ProbeError(f"unreadable peak RSS file {path.name}") from exc
    if not re.fullmatch(r"[0-9]+", text):
        raise ProbeError(f"invalid peak RSS value in {path.name}")
    return int(text)


def _require_regular_nonempty(path, description):
    if not path.is_file() or path.is_symlink():
        raise ProbeError(f"{description} was not created as a regular file")
    if path.stat().st_size <= 0:
        raise ProbeError(f"{description} is empty")


def _run_measured(stage, command, *, peak_path, timeout, time_bin, cwd, env):
    try:
        returncode, _ = _run_bounded(
            [time_bin, "-f", "%M", "-o", str(peak_path), *command],
            timeout=timeout,
            cwd=cwd,
            env=env,
            stdout=subprocess.DEVNULL,
            stderr=None,
        )
    except subprocess.TimeoutExpired as exc:
        raise ProbeError(f"{stage} timed out after {timeout:.2f}s") from exc
    except OSError as exc:
        detail = exc.strerror or type(exc).__name__
        raise ProbeError(f"{stage} could not start: {detail}") from exc
    if returncode != 0:
        raise ProbeError(f"{stage} failed with exit code {returncode}")
    return parse_peak_rss_kib(peak_path)


def _log_line(message):
    print(message, flush=True)


def run_probe(
    *,
    fixture=FIXTURE,
    max_rss_kib=MAX_RSS_KIB,
    compile_budget_seconds=COMPILE_BUDGET_SECONDS,
    run_timeout_seconds=RUN_TIMEOUT_SECONDS,
    expected_output=EXPECTED_OUTPUT,
    bend_bin="bend",
    clang_bin="clang",
    time_bin=TIME_BIN,
    cwd=None,
    env=None,
    clock=time.monotonic,
    temp_root=None,
    log=_log_line,
):
    with tempfile.TemporaryDirectory(prefix="mailbend-otp-probe-", dir=temp_root) as directory:
        tmpdir = Path(directory)
        c_file = tmpdir / "otp-response-cost.c"
        probe_bin = tmpdir / "otp-response-cost"
        bend_peak = tmpdir / "bend.rss"
        clang_peak = tmpdir / "clang.rss"

        compile_start = clock()
        bend_rss = _run_measured(
            "Bend C emission",
            [bend_bin, str(fixture), "-o", str(c_file)],
            peak_path=bend_peak,
            timeout=compile_budget_seconds,
            time_bin=time_bin,
            cwd=cwd,
            env=env,
        )
        after_bend = clock()
        bend_elapsed = after_bend - compile_start
        log(f"OTP response probe Bend C emission: {bend_elapsed:.2f}s, peak RSS {bend_rss} KiB")
        if bend_rss > max_rss_kib:
            raise ProbeError(
                f"Bend C emission peak RSS {bend_rss} KiB exceeded {max_rss_kib} KiB cap"
            )
        _require_regular_nonempty(c_file, "Bend C emission output")
        remaining = compile_budget_seconds - bend_elapsed
        if bend_elapsed < 0 or remaining <= 0:
            raise ProbeError(
                f"Combined compile budget exceeded after Bend C emission "
                f"({bend_elapsed:.2f}s / {compile_budget_seconds:.2f}s)"
            )

        clang_rss = _run_measured(
            "Clang compilation",
            [clang_bin, *CLANG_FLAGS, str(c_file), *CLANG_LIBS, "-o", str(probe_bin)],
            peak_path=clang_peak,
            timeout=remaining,
            time_bin=time_bin,
            cwd=cwd,
            env=env,
        )
        after_clang = clock()
        clang_elapsed = after_clang - after_bend
        compile_elapsed = after_clang - compile_start
        log(
            f"OTP response probe Clang compile: {clang_elapsed:.2f}s, "
            f"peak RSS {clang_rss} KiB (combined {compile_elapsed:.2f}s)"
        )
        if clang_rss > max_rss_kib:
            raise ProbeError(
                f"Clang compilation peak RSS {clang_rss} KiB exceeded {max_rss_kib} KiB cap"
            )
        if clang_elapsed < 0 or compile_elapsed < 0 or compile_elapsed > compile_budget_seconds:
            raise ProbeError(
                f"Combined compile time {compile_elapsed:.2f}s exceeded "
                f"{compile_budget_seconds:.2f}s budget"
            )
        _require_regular_nonempty(probe_bin, "Clang compiled probe")
        if not os.access(probe_bin, os.X_OK):
            raise ProbeError("Clang compiled probe is not executable")
        c_file.unlink()

        try:
            returncode, output = _run_bounded(
                [str(probe_bin)],
                timeout=run_timeout_seconds,
                cwd=cwd,
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
            )
        except subprocess.TimeoutExpired as exc:
            raise ProbeError(
                f"OTP response probe timed out after {run_timeout_seconds:.2f}s"
            ) from exc
        except OSError as exc:
            detail = exc.strerror or type(exc).__name__
            raise ProbeError(f"OTP response probe could not start: {detail}") from exc
        if returncode != 0:
            raise ProbeError(f"OTP response probe exited with code {returncode}")
        if output not in (expected_output, expected_output + b"\n"):
            raise ProbeError("OTP response probe masking assertion failed")
        log("OTP response probe masking assertion passed")
        return {
            "bend_elapsed": bend_elapsed,
            "bend_rss_kib": bend_rss,
            "clang_elapsed": clang_elapsed,
            "clang_rss_kib": clang_rss,
            "compile_elapsed": compile_elapsed,
        }


def main(argv=None):
    args = sys.argv[1:] if argv is None else list(argv)
    if args:
        print("OTP response probe takes no arguments", file=sys.stderr)
        return 2
    try:
        run_probe()
    except ProbeError as exc:
        print(f"OTP response probe failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
