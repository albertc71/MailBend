#!/usr/bin/env python3
"""Fail-closed two-process Bend kernel verdict runner for large Bend modules.

Bend 2.0.35's `bend <file> --verdict` keeps the Bun/JavaScriptCore driver
resident (~12.7-12.9 GiB RSS on src/tools.bend and tests/formal/tool-laws.bend)
while synchronously spawning `bendtt` (~5.4-5.9 GiB RSS), exceeding standard
15.33 GiB GitHub-hosted runners.

This runner executes the exact same checks sequentially across separate OS
processes so Bend releases all memory before `bendtt` runs:
  0. Resolve and verify Lean v4.34.0 strictly inside the installed pinned
     toolchain directory (`~/.elan/toolchains/leanprover--lean4---v4.34.0/bin`
     with no `PATH` fallback, asserting resolved realpaths remain inside that
     pinned toolchain and running `lean --version` from the private build dir),
     then build a fresh `bendtt` binary inside this invocation's private
     temporary directory from Bend's `bendtt.lean` (`lean -c`,
     `leanc -O3 -DNDEBUG`). Pre-existing `~/.bend/bendtt` binaries are never
     reused.
  1a. `bend <file> --check-only` (raw bytes capture; fail closed on non-zero
      exit, non-empty stderr, or stdout != Bend 2.0.35's exact LF-terminated
      passing output bytes).
  1b. `bend <file> -o <tmp>/out.bendtt` (raw bytes capture; fail closed on
      non-zero exit, ANY stderr/out-of-scope notice, non-empty stdout, or
      missing/empty/symlinked file).
  2. `LEAN_STACK_SIZE_KB=4194304 <bendtt> <tmp>/out.bendtt` (raw bytes capture;
     fail closed on non-zero exit, non-empty stderr, or stdout !=
     b"ALL PROOFS CHECK\\n").
"""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time


EXPECTED_VERDICT = "ALL PROOFS CHECK"
EXPECTED_CHECK_ONLY_STDOUT = (
    b"ALL PROOFS CHECK\n"
    b"Use --verdict for mathematical validity.\n"
)
EXPECTED_KERNEL_STDOUT = b"ALL PROOFS CHECK\n"
LEAN_VERSION = "4.34.0"
LEAN_VERSION_BYTES_RE = re.compile(
    rb"Lean \(version " + re.escape(LEAN_VERSION.encode("ascii")) + rb", [^\r\n]+\)\n"
)
LEAN_TOOLCHAIN_DIR = f"leanprover--lean4---v{LEAN_VERSION}"
LEAN_STACK_SIZE_KB = "4194304"
LEANC_FLAGS = ("-O3", "-DNDEBUG")
TIME_BIN = "/usr/bin/time"


class VerdictError(RuntimeError):
    """Fail-closed verdict failure."""


def _preview(raw_bytes, limit=300):
    return raw_bytes.decode("utf-8", errors="replace").strip()[:limit]


def _resolve_executable(name_or_path, label):
    resolved = shutil.which(str(name_or_path))
    if not resolved:
        raise VerdictError(f"{label} executable not found: {name_or_path}")
    return resolved


def resolve_verified_lean_toolchain(*, build_dir, lean_bin=None, leanc_bin=None, home_dir=None):
    """Resolve lean/leanc strictly from the pinned toolchain dir and assert Lean v4.34.0."""
    home = Path(home_dir) if home_dir is not None else Path.home()

    if lean_bin is None and leanc_bin is None:
        toolchain_root = home / ".elan" / "toolchains" / LEAN_TOOLCHAIN_DIR
        toolchain_bin = toolchain_root / "bin"
        if not toolchain_root.is_dir() or not toolchain_bin.is_dir():
            raise VerdictError(f"pinned Lean {LEAN_VERSION} toolchain directory not found: {toolchain_bin}")
        try:
            toolchain_root_real = toolchain_root.resolve(strict=True)
            toolchain_bin_real = toolchain_bin.resolve(strict=True)
        except OSError as exc:
            raise VerdictError(f"unable to resolve pinned Lean toolchain directory: {exc}") from exc
        if not toolchain_bin_real.is_relative_to(toolchain_root_real):
            raise VerdictError(f"pinned Lean bin directory escapes toolchain root: {toolchain_bin_real}")

        lean_candidate = toolchain_bin / "lean"
        leanc_candidate = toolchain_bin / "leanc"
        if not lean_candidate.is_file() or not os.access(lean_candidate, os.X_OK):
            raise VerdictError(f"pinned lean executable not found: {lean_candidate}")
        if not leanc_candidate.is_file() or not os.access(leanc_candidate, os.X_OK):
            raise VerdictError(f"pinned leanc executable not found: {leanc_candidate}")

        try:
            lean_real = lean_candidate.resolve(strict=True)
            leanc_real = leanc_candidate.resolve(strict=True)
        except OSError as exc:
            raise VerdictError(f"unable to resolve pinned lean/leanc realpaths: {exc}") from exc

        if not lean_real.is_file() or not os.access(lean_real, os.X_OK):
            raise VerdictError(f"resolved lean is not an executable file: {lean_real}")
        if not leanc_real.is_file() or not os.access(leanc_real, os.X_OK):
            raise VerdictError(f"resolved leanc is not an executable file: {leanc_real}")
        if not lean_real.is_relative_to(toolchain_root_real) or not leanc_real.is_relative_to(toolchain_root_real):
            raise VerdictError(
                f"pinned lean/leanc realpaths must stay inside {toolchain_root_real} "
                f"(got {lean_real}, {leanc_real})"
            )
        if lean_real.parent != toolchain_bin_real or leanc_real.parent != toolchain_bin_real:
            raise VerdictError(
                f"lean and leanc must resolve inside {toolchain_bin_real} "
                f"(got {lean_real.parent}, {leanc_real.parent})"
            )
    else:
        if lean_bin is None or leanc_bin is None:
            raise VerdictError("both lean_bin and leanc_bin must be provided when overriding toolchain paths")
        lean_candidate = Path(lean_bin)
        leanc_candidate = Path(leanc_bin)
        if not lean_candidate.is_file() or not os.access(lean_candidate, os.X_OK):
            raise VerdictError(f"lean executable not found: {lean_candidate}")
        if not leanc_candidate.is_file() or not os.access(leanc_candidate, os.X_OK):
            raise VerdictError(f"leanc executable not found: {leanc_candidate}")
        try:
            lean_real = lean_candidate.resolve(strict=True)
            leanc_real = leanc_candidate.resolve(strict=True)
        except OSError as exc:
            raise VerdictError(f"unable to resolve lean/leanc realpaths: {exc}") from exc
        if lean_real.parent != leanc_real.parent:
            raise VerdictError(
                f"lean and leanc must come from the same toolchain directory "
                f"({lean_real.parent} != {leanc_real.parent})"
            )

    proc = subprocess.run(
        [str(lean_real), "--version"],
        cwd=build_dir,
        capture_output=True,
    )
    if proc.returncode != 0:
        detail = _preview(proc.stderr or proc.stdout)
        raise VerdictError(f"lean --version failed (exit {proc.returncode}): {detail}")
    if proc.stderr != b"":
        raise VerdictError(f"lean --version wrote unexpected stderr: {_preview(proc.stderr)}")
    if not LEAN_VERSION_BYTES_RE.fullmatch(proc.stdout):
        raise VerdictError(
            f"unexpected Lean version (expected {LEAN_VERSION}): {proc.stdout[:200]!r}"
        )

    return str(lean_real), str(leanc_real)


def _locate_bendtt_lean(bend_bin, home_dir):
    bend_path = Path(bend_bin).resolve()
    candidates = (
        bend_path.parent.parent / "bend2" / "bendtt.lean",
        Path(home_dir) / ".bend" / "bend2" / "bendtt.lean",
    )
    for candidate in candidates:
        if candidate.is_file() and not candidate.is_symlink():
            return candidate
    raise VerdictError("bendtt.lean not found alongside bend installation")


def _default_log(message):
    print(message, flush=True)


def build_kernel_binary(
    *,
    bend_bin,
    build_dir,
    bendtt_lean=None,
    lean_bin=None,
    leanc_bin=None,
    home_dir=None,
    log=_default_log,
):
    """Build a fresh BendTT kernel binary inside a private build directory."""
    home = Path(home_dir) if home_dir is not None else Path.home()
    build_path = Path(build_dir)
    lean_exe, leanc_exe = resolve_verified_lean_toolchain(
        build_dir=build_path,
        lean_bin=lean_bin,
        leanc_bin=leanc_bin,
        home_dir=home,
    )

    lean_src = Path(bendtt_lean) if bendtt_lean is not None else _locate_bendtt_lean(bend_bin, home)
    if lean_src.is_symlink() or not lean_src.is_file():
        raise VerdictError(f"bendtt.lean is missing or not a regular file: {lean_src}")

    source_bytes = lean_src.read_bytes()
    if not source_bytes:
        raise VerdictError(f"bendtt.lean is empty: {lean_src}")
    digest16 = hashlib.sha256(source_bytes).hexdigest()[:16]

    staged_lean = build_path / "bendtt.lean"
    staged_lean.write_bytes(source_bytes)

    started = time.monotonic()
    r_lean = subprocess.run(
        [lean_exe, "-c", "bendtt.c", "bendtt.lean"],
        cwd=build_path,
        capture_output=True,
    )
    if r_lean.returncode != 0:
        detail = _preview(r_lean.stderr or r_lean.stdout)
        raise VerdictError(f"kernel lean compilation failed (exit {r_lean.returncode}): {detail}")

    r_leanc = subprocess.run(
        [leanc_exe, *LEANC_FLAGS, "bendtt.c", "-o", "bendtt"],
        cwd=build_path,
        capture_output=True,
    )
    if r_leanc.returncode != 0:
        detail = _preview(r_leanc.stderr or r_leanc.stdout)
        raise VerdictError(f"kernel leanc compilation failed (exit {r_leanc.returncode}): {detail}")

    built = build_path / "bendtt"
    if not built.is_file() or built.is_symlink() or not os.access(built, os.X_OK):
        raise VerdictError("kernel build did not produce an executable bendtt binary")

    elapsed = time.monotonic() - started
    log(f"verdict-split: kernel-build ({digest16}) elapsed={elapsed:.2f}s")
    return built


def _run_measured(cmd, *, env, rss_file, time_bin):
    started = time.monotonic()
    use_time = time_bin is not None and os.path.isfile(time_bin) and os.access(time_bin, os.X_OK)
    full_cmd = [time_bin, "-f", "%M", "-o", str(rss_file), *cmd] if use_time else list(cmd)
    # Capture raw bytes (never text=True) so CR/CRLF bytes are never translated.
    proc = subprocess.run(full_cmd, env=env, capture_output=True)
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
    bend_env = {**os.environ, "BEND_NO_TELEMETRY": "1"}
    kernel_env = {**os.environ, "LEAN_STACK_SIZE_KB": LEAN_STACK_SIZE_KB}

    with tempfile.TemporaryDirectory(
        dir=str(temp_root) if temp_root is not None else None,
        prefix="mailbend-verdict-split-",
    ) as tmp:
        tmp_dir = Path(tmp)
        out_bendtt = tmp_dir / "out.bendtt"

        if bendtt_bin is not None:
            kernel_exe = Path(_resolve_executable(bendtt_bin, "bendtt"))
        else:
            kernel_build_dir = tmp_dir / "kernel"
            kernel_build_dir.mkdir(mode=0o700)
            kernel_exe = build_kernel_binary(
                bend_bin=bend_exe,
                build_dir=kernel_build_dir,
                bendtt_lean=bendtt_lean,
                lean_bin=lean_bin,
                leanc_bin=leanc_bin,
                home_dir=home_dir,
                log=log,
            )

        # Step 1a: check-only (byte-exact stdout and empty stderr required)
        log(f"verdict-split: start check-only {source_path}")
        check_proc, check_elapsed, check_rss = _run_measured(
            [bend_exe, str(source_path), "--check-only"],
            env=bend_env,
            rss_file=tmp_dir / "check.rss",
            time_bin=time_bin,
        )
        if check_proc.returncode != 0:
            detail = _preview(check_proc.stderr or check_proc.stdout, limit=400)
            raise VerdictError(f"bend --check-only failed with exit code {check_proc.returncode}: {detail}")
        if check_proc.stderr != b"":
            raise VerdictError(f"bend --check-only wrote unexpected stderr: {_preview(check_proc.stderr, limit=400)}")
        if check_proc.stdout != EXPECTED_CHECK_ONLY_STDOUT:
            raise VerdictError(
                f"bend --check-only returned unexpected stdout: {check_proc.stdout[:200]!r}"
            )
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
            detail = _preview(emit_proc.stderr or emit_proc.stdout, limit=400)
            raise VerdictError(f"bend -o .bendtt failed with exit code {emit_proc.returncode}: {detail}")
        if emit_proc.stderr != b"":
            raise VerdictError(
                f"bend -o .bendtt wrote stderr or out-of-scope notice: {_preview(emit_proc.stderr, limit=400)}"
            )
        if emit_proc.stdout != b"":
            raise VerdictError(f"bend -o .bendtt wrote unexpected stdout: {_preview(emit_proc.stdout, limit=400)}")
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
            detail = _preview(kernel_proc.stderr or kernel_proc.stdout, limit=400)
            raise VerdictError(f"bendtt kernel check failed with exit code {kernel_proc.returncode}: {detail}")
        if kernel_proc.stderr != b"":
            raise VerdictError(
                f"bendtt kernel check wrote unexpected stderr: {_preview(kernel_proc.stderr, limit=400)}"
            )
        if kernel_proc.stdout != EXPECTED_KERNEL_STDOUT:
            raise VerdictError(
                f"bendtt kernel check returned unexpected verdict: {kernel_proc.stdout[:200]!r}"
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
