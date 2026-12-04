#!/usr/bin/env python3
"""Fail-closed two-process Bend kernel verdict runner for large Bend modules.

Bend 2.0.35's `bend <file> --verdict` keeps the Bun/JavaScriptCore driver
resident (~12.7-12.9 GiB RSS on src/tools.bend and tests/formal/tool-laws.bend)
while synchronously spawning `bendtt` (~5.4-5.9 GiB RSS), exceeding standard
15.33 GiB GitHub-hosted runners.

This runner executes the exact same checks sequentially across separate OS
processes so Bend releases all memory before `bendtt` runs:
  0. Build (or reuse by sha256) `bendtt` from Bend's `bendtt.lean` with Lean
     v4.34.0 using Bend 2.0.35's exact flags (`lean -c`, `leanc -O3 -DNDEBUG`).
  1a. `bend <file> --check-only` (fail closed on non-zero exit, stderr, or
      missing `ALL PROOFS CHECK`).
  1b. `bend <file> -o <tmp>/out.bendtt` (fail closed on non-zero exit, ANY
      stderr/out-of-scope notice, unexpected stdout, or missing/empty file).
  2. `LEAN_STACK_SIZE_KB=4194304 <bendtt> <tmp>/out.bendtt` (fail closed on
     non-zero exit, stderr, or stdout != `ALL PROOFS CHECK`).
"""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import time


EXPECTED_VERDICT = "ALL PROOFS CHECK"
LEAN_TOOLCHAIN_DIR = "leanprover--lean4---v4.34.0"
LEAN_STACK_SIZE_KB = "4194304"
LEANC_FLAGS = ("-O3", "-DNDEBUG")
TIME_BIN = "/usr/bin/time"


class VerdictError(RuntimeError):
    """Fail-closed verdict failure."""


def _resolve_executable(name_or_path, label):
    resolved = shutil.which(str(name_or_path))
    if not resolved:
        raise VerdictError(f"{label} executable not found: {name_or_path}")
    return resolved


def _resolve_lean_tool(name, home_dir):
    candidate = Path(home_dir) / ".elan" / "toolchains" / LEAN_TOOLCHAIN_DIR / "bin" / name
    if candidate.is_file() and os.access(candidate, os.X_OK):
        return str(candidate)
    return _resolve_executable(name, name)


def _locate_bendtt_lean(bend_bin, home_dir):
    bend_path = Path(bend_bin).resolve()
    candidates = (
        bend_path.parent.parent / "bend2" / "bendtt.lean",
        Path(home_dir) / ".bend" / "bend2" / "bendtt.lean",
    )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    raise VerdictError("bendtt.lean not found alongside bend installation")


def _default_log(message):
    print(message, flush=True)


def ensure_kernel_binary(
    *,
    bend_bin,
    bendtt_lean=None,
    kernel_cache_root=None,
    lean_bin=None,
    leanc_bin=None,
    home_dir=None,
    log=_default_log,
):
    """Build or reuse Bend's proven BendTT kernel binary from bendtt.lean."""
    home = Path(home_dir) if home_dir is not None else Path.home()
    lean_src = Path(bendtt_lean) if bendtt_lean is not None else _locate_bendtt_lean(bend_bin, home)
    if not lean_src.is_file():
        raise VerdictError(f"bendtt.lean is missing or not a regular file: {lean_src}")

    source_bytes = lean_src.read_bytes()
    if not source_bytes:
        raise VerdictError(f"bendtt.lean is empty: {lean_src}")
    digest16 = hashlib.sha256(source_bytes).hexdigest()[:16]

    cache_root = Path(kernel_cache_root) if kernel_cache_root is not None else (home / ".bend" / "bendtt")
    cache_dir = cache_root / digest16
    target_bin = cache_dir / "bendtt"
    if target_bin.is_file() and not target_bin.is_symlink() and os.access(target_bin, os.X_OK):
        return target_bin

    lean_exe = _resolve_executable(lean_bin, "lean") if lean_bin is not None else _resolve_lean_tool("lean", home)
    leanc_exe = _resolve_executable(leanc_bin, "leanc") if leanc_bin is not None else _resolve_lean_tool("leanc", home)

    cache_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache_dir, prefix=".bendtt-build-") as build_tmp:
        build_dir = Path(build_tmp)
        staged_lean = build_dir / "bendtt.lean"
        staged_lean.write_bytes(source_bytes)

        started = time.monotonic()
        r_lean = subprocess.run(
            [lean_exe, "-c", "bendtt.c", "bendtt.lean"],
            cwd=build_dir,
            capture_output=True,
            text=True,
        )
        if r_lean.returncode != 0:
            detail = (r_lean.stderr or r_lean.stdout).strip()[:300]
            raise VerdictError(f"kernel lean compilation failed (exit {r_lean.returncode}): {detail}")

        r_leanc = subprocess.run(
            [leanc_exe, *LEANC_FLAGS, "bendtt.c", "-o", "bendtt"],
            cwd=build_dir,
            capture_output=True,
            text=True,
        )
        if r_leanc.returncode != 0:
            detail = (r_leanc.stderr or r_leanc.stdout).strip()[:300]
            raise VerdictError(f"kernel leanc compilation failed (exit {r_leanc.returncode}): {detail}")

        built = build_dir / "bendtt"
        if not built.is_file() or built.is_symlink() or not os.access(built, os.X_OK):
            raise VerdictError("kernel build did not produce an executable bendtt binary")

        os.replace(built, target_bin)
        elapsed = time.monotonic() - started
        log(f"verdict-split: kernel-build ({digest16}) elapsed={elapsed:.2f}s")

    return target_bin


def _run_measured(cmd, *, env, rss_file, time_bin):
    started = time.monotonic()
    use_time = time_bin is not None and os.path.isfile(time_bin) and os.access(time_bin, os.X_OK)
    full_cmd = [time_bin, "-f", "%M", "-o", str(rss_file), *cmd] if use_time else list(cmd)
    proc = subprocess.run(full_cmd, env=env, capture_output=True, text=True)
    elapsed = time.monotonic() - started
    rss_kib = None
    if use_time and rss_file.is_file():
        raw = rss_file.read_text(encoding="ascii", errors="replace").strip()
        if raw.isdigit():
            rss_kib = int(raw)
    return proc, elapsed, rss_kib


def _format_rss(rss_kib):
    return f"{rss_kib} KiB" if rss_kib is not None else "unavailable"


def run_verdict(
    source,
    *,
    bend_bin="bend",
    bendtt_bin=None,
    bendtt_lean=None,
    kernel_cache_root=None,
    lean_bin=None,
    leanc_bin=None,
    time_bin=TIME_BIN,
    temp_root=None,
    home_dir=None,
    log=_default_log,
):
    """Run the two-process Bend verdict and return timing/RSS metrics."""
    source_path = Path(source)
    if not source_path.is_file():
        raise VerdictError(f"source file not found: {source_path}")

    bend_exe = _resolve_executable(bend_bin, "bend")
    if bendtt_bin is not None:
        kernel_exe = Path(_resolve_executable(bendtt_bin, "bendtt"))
    else:
        kernel_exe = ensure_kernel_binary(
            bend_bin=bend_exe,
            bendtt_lean=bendtt_lean,
            kernel_cache_root=kernel_cache_root,
            lean_bin=lean_bin,
            leanc_bin=leanc_bin,
            home_dir=home_dir,
            log=log,
        )

    bend_env = {**os.environ, "BEND_NO_TELEMETRY": "1"}
    kernel_env = {**os.environ, "LEAN_STACK_SIZE_KB": LEAN_STACK_SIZE_KB}

    with tempfile.TemporaryDirectory(
        dir=str(temp_root) if temp_root is not None else None,
        prefix="mailbend-verdict-split-",
    ) as tmp:
        tmp_dir = Path(tmp)
        out_bendtt = tmp_dir / "out.bendtt"

        # Step 1a: check-only
        log(f"verdict-split: start check-only {source_path}")
        check_proc, check_elapsed, check_rss = _run_measured(
            [bend_exe, str(source_path), "--check-only"],
            env=bend_env,
            rss_file=tmp_dir / "check.rss",
            time_bin=time_bin,
        )
        if check_proc.returncode != 0:
            detail = (check_proc.stderr or check_proc.stdout).strip()[:400]
            raise VerdictError(f"bend --check-only failed with exit code {check_proc.returncode}: {detail}")
        if check_proc.stderr:
            raise VerdictError(f"bend --check-only wrote unexpected stderr: {check_proc.stderr.strip()[:400]}")
        check_lines = check_proc.stdout.splitlines()
        if not check_lines or check_lines[0].strip() != EXPECTED_VERDICT or "SOME PROOFS FAIL" in check_proc.stdout:
            raise VerdictError(f"bend --check-only did not report {EXPECTED_VERDICT}")
        log(
            f"verdict-split: check-only {source_path} elapsed={check_elapsed:.2f}s "
            f"peak_rss={_format_rss(check_rss)}"
        )

        # Step 1b: emit .bendtt and exit so Bend releases its entire heap before bendtt runs.
        log(f"verdict-split: start emit {source_path}")
        emit_proc, emit_elapsed, emit_rss = _run_measured(
            [bend_exe, str(source_path), "-o", str(out_bendtt)],
            env=bend_env,
            rss_file=tmp_dir / "emit.rss",
            time_bin=time_bin,
        )
        if emit_proc.returncode != 0:
            detail = (emit_proc.stderr or emit_proc.stdout).strip()[:400]
            raise VerdictError(f"bend -o .bendtt failed with exit code {emit_proc.returncode}: {detail}")
        if emit_proc.stderr:
            raise VerdictError(f"bend -o .bendtt wrote stderr or out-of-scope notice: {emit_proc.stderr.strip()[:400]}")
        if emit_proc.stdout:
            raise VerdictError(f"bend -o .bendtt wrote unexpected stdout: {emit_proc.stdout.strip()[:400]}")
        try:
            st = out_bendtt.lstat()
        except FileNotFoundError as exc:
            raise VerdictError("bend -o .bendtt did not create out.bendtt") from exc
        if not stat.S_ISREG(st.st_mode):
            raise VerdictError("out.bendtt is not a regular file")
        if st.st_size <= 0:
            raise VerdictError("out.bendtt is empty")
        log(
            f"verdict-split: emit {source_path} bytes={st.st_size} "
            f"elapsed={emit_elapsed:.2f}s peak_rss={_format_rss(emit_rss)}"
        )

        # Step 2: run the proven BendTT kernel in a fresh process with no Bend parent resident.
        log(f"verdict-split: start kernel-check {source_path}")
        kernel_proc, kernel_elapsed, kernel_rss = _run_measured(
            [str(kernel_exe), str(out_bendtt)],
            env=kernel_env,
            rss_file=tmp_dir / "kernel.rss",
            time_bin=time_bin,
        )
        if kernel_proc.returncode != 0:
            detail = (kernel_proc.stderr or kernel_proc.stdout).strip()[:400]
            raise VerdictError(f"bendtt kernel check failed with exit code {kernel_proc.returncode}: {detail}")
        if kernel_proc.stderr:
            raise VerdictError(f"bendtt kernel check wrote unexpected stderr: {kernel_proc.stderr.strip()[:400]}")
        if kernel_proc.stdout.splitlines() != [EXPECTED_VERDICT]:
            raise VerdictError(
                f"bendtt kernel check returned unexpected verdict: {kernel_proc.stdout.strip()[:200]!r}"
            )
        log(
            f"verdict-split: kernel-check {source_path} elapsed={kernel_elapsed:.2f}s "
            f"peak_rss={_format_rss(kernel_rss)}"
        )
        log(EXPECTED_VERDICT)

    return {
        "source": str(source_path),
        "bendtt_bytes": st.st_size,
        "check_elapsed": check_elapsed,
        "check_rss_kib": check_rss,
        "emit_elapsed": emit_elapsed,
        "emit_rss_kib": emit_rss,
        "kernel_elapsed": kernel_elapsed,
        "kernel_rss_kib": kernel_rss,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description="Fail-closed two-process Bend kernel verdict runner.")
    parser.add_argument("source", help="Path to the .bend file to check and kernel-verify")
    args = parser.parse_args(argv)
    try:
        run_verdict(args.source)
    except VerdictError as exc:
        print(f"verdict-split: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
