"""One-shot diagnostic measurements for the two immutable Item 88 trees."""
import hashlib
import json
import os
import re
import resource
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

NULL = subprocess.DEVNULL
CAP = 8388608
FIXTURE = "tests/otp-response-cost.bend"
RESPONSE = b"masked default-size response"
REFERENCE = r"""
probe=$(mktemp)
peak=$(mktemp)
trap 'rm -f "$probe" "$peak"' EXIT
/usr/bin/time -f '%M' -o "$peak" timeout 120s bend tests/otp-response-cost.bend -o "$probe"
rss=$(cat "$peak")
echo "OTP response probe compiler peak RSS is $rss KiB"
test "$rss" -le 8388608
actual=$(timeout 5s "$probe")
test "$actual" = 'masked default-size response'
""".strip()
PROOFS = {"tool-source": "src/tools.bend", "tool-laws": "tests/formal/tool-laws.bend"}
C_FLAGS = ("-std=c11", "-O3")
TOOLS = {"bend": r"\b(\d+\.\d+\.\d+)\b", "clang": r"clang version (\d+\.\d+\.\d+)",
         "lean": r"Lean \(version (\d+\.\d+\.\d+)", "rustc": r"rustc (\d+\.\d+\.\d+)",
         "cargo": r"cargo (\d+\.\d+\.\d+)"}
FALLBACKS = ("test_bend_home_fallback_without_path_entry", "test_cli_stdin_interpreter_fallback")


def emit(stage, **data):
    print("MB_DIAG " + json.dumps({"stage": stage, **data}, sort_keys=True), flush=True)


def captured(command, cwd=None):
    return subprocess.run(command, cwd=cwd, stdout=subprocess.PIPE, stderr=NULL, check=True).stdout


def sha(path):
    with open(path, "rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def identify(mode):
    commit = captured(["git", "rev-parse", "HEAD"]).decode().strip()
    tree = captured(["git", "rev-parse", "HEAD^{tree}"]).decode().strip()
    if (commit, tree) != (os.environ["EXPECTED_COMMIT"], os.environ["EXPECTED_TREE"]):
        raise ValueError("checkout mismatch")
    if captured(["git", "status", "--porcelain"]):
        raise ValueError("dirty diagnostic input")
    image = os.environ.get("ImageVersion", "")
    emit("identity", mode=mode, commit=commit, tree=tree,
         image=image if re.fullmatch(r"\d+\.\d+\.\d+", image) else "unavailable",
         cpus=os.cpu_count())
    names = ["bend", "clang"] + {"otp": [], "proof": ["lean"], "support": ["rustc", "cargo"]}[mode]
    for name in names:
        directory = "native" if name in ("rustc", "cargo") else None
        flag = "version" if name == "bend" else "--version"
        executable = (Path.home() / ".elan/toolchains/leanprover--lean4---v4.34.0/bin/lean"
                      if name == "lean" else name)
        version = re.search(TOOLS[name], captured([executable, flag], directory).decode())
        if not version:
            raise ValueError("unexpected tool version")
        emit("tool", tool=name, version=version[1],
             **({"binary_sha256": sha(shutil.which(name))} if name in ("bend", "clang") else {}))
    resources("start")


def resources(point):
    values = {}
    try:
        values["host_memory_kib"] = int(re.search(
            r"(?m)^MemTotal:\s+(\d+)", Path("/proc/meminfo").read_text())[1])
        cgroup = next(row[3:] for row in Path("/proc/self/cgroup").read_text().splitlines()
                      if row.startswith("0::"))
        path = Path("/sys/fs/cgroup") / cgroup.lstrip("/")
        memory_limit = (path / "memory.max").read_text().strip()
        values["cgroup_memory_max"] = int(memory_limit) if memory_limit.isdecimal() else "max"
        events = dict(row.split() for row in (path / "memory.events").read_text().splitlines())
        values.update({key: int(events[key]) for key in ("oom", "oom_kill")})
    except (OSError, ValueError, KeyError, TypeError, StopIteration):
        pass
    emit("resources", point=point, **values)


def measured(command, *, stdout=NULL, stderr=NULL, env=None, monitor=None):
    with tempfile.TemporaryDirectory() as directory:
        stats = Path(directory) / "time"
        start = time.monotonic()
        with subprocess.Popen(["/usr/bin/time", "-f", "%e %M", "-o", stats, *command],
                              stdout=stdout, stderr=stderr, env=env) as child:
            while monitor is not None and child.poll() is None:
                monitor(child.pid, time.monotonic() - start)
                try:
                    child.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    continue
            status = child.wait()
        result = {"exit": status, "wall_seconds": round(time.monotonic() - start, 3)}
        row = stats.read_text().splitlines()
        if row and (match := re.fullmatch(r"[\d.]+\s+(\d+)", row[-1])):
            result["peak_kib"] = int(match[1])
        return result


def run_otp():
    env = {**os.environ, "BUN_JSC_forceRAMSize": "6442450944", "BUN_JSC_largeHeapGrowthFactor": "1.08"}
    with tempfile.TemporaryDirectory() as directory:
        result_log = Path(directory) / "reference"
        with result_log.open("wb") as stream:
            reference = measured(["bash", "--noprofile", "--norc", "-e", "-o", "pipefail",
                                  "-c", REFERENCE], stdout=stream, env=env)
        line = re.search(rb"(?m)^OTP response probe compiler peak RSS is (\d+) KiB$", result_log.read_bytes())
        emit("otp-reference", **reference, compiler_peak_kib=int(line[1]) if line else None,
             outcome=("passed" if reference["exit"] == 0 else
                      "over-cap" if line and int(line[1]) > CAP else "failed"))
        resources("after-reference")

        c_file = Path(directory) / "otp.c"
        binary = Path(directory) / "otp"
        start = time.monotonic()
        emission = measured(["timeout", "120s", "bend", FIXTURE, "-o", c_file], env=env)
        emit("otp-c-emission", **emission)
        if emission["exit"] or not c_file.is_file():
            return 1
        c_source = c_file.read_bytes()
        libs = [flag for tag, flag in ((b"#include <X11/", "-lX11"), (b"#include <alsa/", "-lasound"))
                if tag in c_source]
        emit("otp-generated-c", size_bytes=len(c_source), sha256=hashlib.sha256(c_source).hexdigest())
        remaining = 120 - (time.monotonic() - start)
        if remaining <= 0:
            emit("otp-clang", outcome="no-compile-budget")
            return 1
        compiler = os.environ.get("CC") or "clang"
        build = measured(["timeout", f"{remaining:.3f}s", compiler, *C_FLAGS, c_file,
                          "-lpthread", "-lm", *libs, "-o", binary], env=env)
        emit("otp-clang", **build)
        if build["exit"] or max(emission.get("peak_kib", CAP + 1), build.get("peak_kib", CAP + 1)) > CAP:
            emit("otp-split-assertion", outcome="blocked-by-compile-or-cap")
            return 1
        checked = subprocess.run(["timeout", "5s", binary], stdout=subprocess.PIPE, stderr=NULL)
        passed = checked.returncode == 0 and checked.stdout.rstrip(b"\n") == RESPONSE
        emit("otp-split-assertion", exit=checked.returncode, outcome="passed" if passed else "failed")
        return int(reference["exit"] != 0 or not passed)


def family(root_pid):
    todo = [root_pid]
    visited = set()
    while todo:
        pid = todo.pop()
        if pid in visited:
            continue
        visited.add(pid)
        proc = Path("/proc") / str(pid)
        try:
            args = (proc / "cmdline").read_bytes().split(b"\0")
            peak = re.search(r"(?m)^VmHWM:\s+(\d+)", (proc / "status").read_text())
            yield args, int(peak[1]) if peak else 0
            for task in (proc / "task").iterdir():
                try:
                    todo.extend(map(int, (task / "children").read_text().split()))
                except OSError:
                    continue
        except OSError:
            continue


def run_proof():
    proof = os.environ["PROOF"]
    env = {**os.environ, "BUN_JSC_forceRAMSize": "4294967296",
           "BUN_JSC_largeHeapGrowthFactor": "1.08", "BUN_JSC_maxPerThreadStackUsage": "33554432"}
    _, hard = resource.getrlimit(resource.RLIMIT_STACK)
    resource.setrlimit(resource.RLIMIT_STACK, (65536 * 1024, hard))
    first, last, peaks = {}, {}, {}
    heartbeat = -30.0

    def sample(pid, elapsed):
        nonlocal heartbeat
        for args, peak in family(pid):
            name = os.path.basename(args[0])
            if name == b"bendtt":
                stage = "kernel-check"
            elif name in (b"lean", b"leanc") and any(
                    os.path.basename(arg) in (b"bendtt.lean", b"bendtt.c") for arg in args[1:]):
                stage = "kernel-build"
            elif name == b"bend":
                stage = "bend-driver"
            else:
                continue
            if stage not in first:
                first[stage] = elapsed
                emit("proof-phase-start", proof=proof, phase=stage, elapsed=round(elapsed, 3))
            last[stage] = elapsed
            peaks[stage] = max(peaks.get(stage, 0), peak)
        if elapsed - heartbeat >= 30:
            heartbeat = elapsed
            emit("proof-progress", proof=proof, elapsed=round(elapsed, 3), sampled_peaks_kib=peaks)

    with tempfile.TemporaryFile() as output:
        result = measured(["bend", PROOFS[proof], "--verdict"], stdout=output, env=env, monitor=sample)
        output.seek(0)
        marked = any(row.strip() == b"ALL PROOFS CHECK" for row in output)
    for stage in first:
        emit("proof-phase-sample", proof=proof, phase=stage, first=round(first[stage], 3),
             last=round(last[stage], 3), peak_kib=peaks[stage])
    emit("proof-verdict", proof=proof, marker=marked, **result)
    return int(result["exit"] != 0 or not marked)


def wrap_tool(name, args):
    original = os.environ[f"DIAG_TOOL_{name.upper()}"]
    stage = None
    if name == "cargo" and args[:1] == ["build"]:
        stage = "native-build"
    elif name == "bend" and args[:2] == ["main.bend", "-o"]:
        stage = "core-c-emission"
    elif name == "bend" and args == ["PROOF.bend"]:
        stage = "installer-safety-laws"
    elif name == "clang" and args[:2] == list(C_FLAGS):
        stage = "core-clang"
    if stage is None:
        os.execv(original, [original, *args])
    started = time.monotonic()
    clock = float(os.environ["DIAG_INSTALL_CLOCK"])

    def record(**data):
        with open(os.environ["DIAG_INSTALL_METRICS"], "a") as stream:
            stream.write(json.dumps({"phase": stage, **data}) + "\n")

    record(event="start", elapsed=round(started - clock, 3))
    result = measured([original, *args], stdout=None, stderr=None)
    record(event="finish", elapsed=round(time.monotonic() - clock, 3), **result)
    return result["exit"]


def run_support():
    with tempfile.TemporaryDirectory() as directory:
        wrappers = Path(directory)
        phases = wrappers / "phases.jsonl"
        phases.touch()
        started = time.monotonic()
        env = {**os.environ, "DIAG_INSTALL_METRICS": str(phases), "DIAG_INSTALL_CLOCK": str(started),
               "DIAG_PYTHON": sys.executable, "DIAG_SCRIPT": str(Path(__file__).resolve())}
        for name in ("bend", "clang", "cargo"):
            env[f"DIAG_TOOL_{name.upper()}"] = shutil.which(name)
            script = wrappers / name
            script.write_text(f'#!/bin/sh\nexec "$DIAG_PYTHON" "$DIAG_SCRIPT" wrapped {name} "$@"\n')
            script.chmod(0o755)
        env["PATH"] = str(wrappers) + os.pathsep + os.environ["PATH"]

        with phases.open() as stream:
            def report(_pid, _elapsed):
                for row in stream:
                    emit("support-install-phase", **json.loads(row))

            result = measured(["scripts/install.sh"], env=env, monitor=report)
            report(None, None)
    emit("support-install", **result)
    if result["exit"]:
        return 1

    with tempfile.TemporaryFile() as output:
        heartbeat = -30.0

        def lifecycle_progress(_pid, elapsed):
            nonlocal heartbeat
            if elapsed - heartbeat >= 30:
                heartbeat = elapsed
                emit("support-lifecycle-progress", elapsed=round(elapsed, 3))

        suite = measured([sys.executable, "tests/test-stdio.py", "--durations", "0"],
                         stderr=output, monitor=lifecycle_progress)
        output.seek(0)
        lines = output.read().decode(errors="replace").splitlines()
    for name in FALLBACKS:
        label = re.escape(f"{name} (__main__.StdioTests.{name})")
        duration = next((m[1] for row in lines if (m := re.fullmatch(rf"(\d+\.\d+)s\s+{label}", row))), None)
        outcome = next((m[1] for row in lines if (m := re.fullmatch(rf"{label} \.\.\. (ok|FAIL|ERROR|skipped .*)", row))), None)
        emit("support-fallback", test=name, wall_seconds=float(duration) if duration else None,
             outcome="skipped" if outcome and outcome.startswith("skipped") else outcome)
    emit("support-lifecycle", **suite)
    return int(suite["exit"] != 0)


def main():
    mode = sys.argv[1]
    try:
        if mode == "wrapped":
            return wrap_tool(sys.argv[2], sys.argv[3:])
        identify(mode)
        try:
            return {"otp": run_otp, "proof": run_proof, "support": run_support}[mode]()
        finally:
            resources("end")
    except Exception as exc:
        # Tracebacks and child output can include unapproved data.
        emit("harness-error", error=type(exc).__name__)
        return 1


if __name__ == "__main__":
    sys.exit(main())
