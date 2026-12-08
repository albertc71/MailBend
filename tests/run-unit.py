#!/usr/bin/env python3
"""Run sorted unit files in bounded batches, with private on-disk output."""
from dataclasses import dataclass
from pathlib import Path
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time


@dataclass
class Job:
    source: Path
    expected: Path
    actual: Path
    process: subprocess.Popen


class Supervisor:
    def __init__(self):
        self.processes = []
        self.stop = 0

    def cancel(self, signum, _frame):
        self.stop = signum

    def check(self):
        if self.stop:
            raise InterruptedError(f"interrupted by signal {self.stop}")

    def launch(self, argv, **kwargs):
        self.check()
        process = subprocess.Popen(argv, start_new_session=True, **kwargs)
        self.processes.append(process)
        return process

    def wait(self, process):
        while True:
            self.check()
            exited = os.waitid(os.P_PID, process.pid,
                               os.WEXITED | os.WNOHANG | os.WNOWAIT)
            if exited is not None:
                return self.finish(process)
            time.sleep(.01)

    def group_alive(self, pgid):
        for entry in Path("/proc").iterdir():
            if not entry.name.isdecimal():
                continue
            try:
                data = (entry / "stat").read_bytes()
            except (FileNotFoundError, ProcessLookupError):
                continue
            try:
                fields = data.rsplit(b")", 1)[1].split()
                member_group = int(fields[2])
            except (IndexError, ValueError) as error:
                raise OSError(f"cannot read process state for {entry.name}") from error
            if member_group == pgid and fields[0] not in (b"Z", b"X"):
                return True
        return False

    def finish(self, process):
        try:
            os.killpg(process.pid, signal.SIGTERM)
            deadline = time.monotonic() + .5
            while self.group_alive(process.pid) and time.monotonic() < deadline:
                time.sleep(.01)
            os.killpg(process.pid, signal.SIGKILL)
            deadline = time.monotonic() + 1
            while self.group_alive(process.pid):
                if time.monotonic() >= deadline:
                    raise OSError(f"process group {process.pid} did not stop")
                time.sleep(.01)
        except OSError:
            os.killpg(process.pid, signal.SIGKILL)
            raise
        finally:
            status = process.wait()
            self.processes.remove(process)
        return status

    def cleanup(self):
        error = None
        for process in tuple(self.processes):
            try:
                self.finish(process)
            except OSError as failure:
                error = failure
        if error is not None:
            raise error


DURATIONS = Path("tests/unit-durations.json")


def options(args):
    if not args:
        return 1, 1, 1, False
    if len(args) == 2:
        flag, value = args
        if flag == "--jobs" and re.fullmatch(r"0*[1-8]", value):
            return int(value[-1]), 1, 1, False
        sharded = flag in ("--shard", "--balanced-shard")
        match = re.fullmatch(r"([1-8])/([1-8])", value) if sharded else None
        if match:
            shard, count = map(int, match.groups())
            if shard <= count:
                return 1, shard, count, flag == "--balanced-shard"
    raise ValueError("usage: sh tests/run-unit.sh "
                     "[--jobs N | --shard INDEX/COUNT | --balanced-shard INDEX/COUNT] (1..8)")


def durations():
    """Measured seconds per unit file, from tests/unit-durations.json."""
    table = json.loads(DURATIONS.read_text(encoding="utf-8"))
    if not isinstance(table, dict) or not all(
            isinstance(name, str) and type(seconds) in (int, float) and seconds >= 0
            for name, seconds in table.items()):
        raise ValueError(f"{DURATIONS} must map unit file paths to nonnegative seconds")
    return table


def balanced(inventory, shard, count):
    """The shard's files when each file goes to the least-loaded shard, longest first.

    A file the table does not list yet weighs as much as its median entry, so
    a new file lands somewhere sensible until its time is measured.
    """
    table = durations()
    known = sorted(table[str(path)] for path in inventory if str(path) in table)
    default = known[len(known) // 2] if known else 1
    weight = {path: table.get(str(path), default) for path in inventory}
    loads = [0] * count
    owner = {}
    for path in sorted(inventory, key=lambda path: (-weight[path], path)):
        index = loads.index(min(loads))
        loads[index] += weight[path]
        owner[path] = index + 1
    return [path for path in inventory if owner[path] == shard]


def main():
    try:
        jobs, shard, count, by_duration = options(sys.argv[1:])
    except ValueError as error:
        print(error, file=sys.stderr)
        return 2
    try:
        if sys.platform != "linux" or not all(hasattr(os, name) for name in
                                             ("waitid", "P_PID", "WEXITED", "WNOHANG", "WNOWAIT")):
            raise OSError("Linux waitid(WNOWAIT) is required")
        Path("/proc/self/stat").read_bytes()
        try:
            os.waitid(os.P_PID, os.getpid(), os.WEXITED | os.WNOHANG | os.WNOWAIT)
        except ChildProcessError:
            pass
    except OSError as error:
        print(f"unit runner: {error}", file=sys.stderr)
        return 2
    for command in ("bend", "sed", "cmp", "diff"):
        if shutil.which(command) is None:
            print(f"unit runner: missing {command}", file=sys.stderr)
            return 2
    inventory = sorted(path for path in Path("tests/unit").glob("*.bend")
                       if not path.name.startswith("."))
    if not inventory:
        print("unit runner: no tests/unit/*.bend files", file=sys.stderr)
        return 2
    try:
        inventory = (balanced(inventory, shard, count) if by_duration
                     else inventory[shard - 1::count])
    except (OSError, ValueError) as error:
        print(f"unit runner: {error}", file=sys.stderr)
        return 2
    if not inventory:
        print(f"unit runner: no files in shard {shard}/{count}", file=sys.stderr)
        return 2
    signal.signal(signal.SIGCHLD, signal.SIG_DFL)
    supervisor = Supervisor()
    for signum in (signal.SIGINT, signal.SIGTERM):
        signal.signal(signum, supervisor.cancel)
    passed = failed = 0
    try:
        with tempfile.TemporaryDirectory(prefix="mailbend-unit-") as directory:
            try:
                for offset in range(0, len(inventory), jobs):
                    batch = []
                    for index, source in enumerate(inventory[offset:offset + jobs], offset):
                        expected = Path(directory) / f"{index}.expected"
                        actual = Path(directory) / f"{index}.actual"
                        with expected.open("wb") as output:
                            extract = supervisor.launch(["sed", "-n", "s/^#|//p", str(source)], stdout=output)
                            if supervisor.wait(extract) != 0:
                                raise OSError(f"cannot extract expectations from {source}")
                        with actual.open("wb") as output:
                            process = supervisor.launch(["bend", str(source)], stdout=output, stderr=subprocess.STDOUT)
                        batch.append(Job(source, expected, actual, process))
                    for job in batch:
                        status = supervisor.wait(job.process)
                        comparison = supervisor.launch(["cmp", "-s", str(job.expected), str(job.actual)])
                        equal = supervisor.wait(comparison)
                        if equal > 1 or equal < 0:
                            raise OSError(f"cannot compare output for {job.source}")
                        if status == 0 and equal == 0:
                            print(f"PASS {job.source}", flush=True)
                            passed += 1
                        else:
                            print(f"FAIL {job.source}", flush=True)
                            difference = Path(directory) / "diff"
                            with difference.open("wb") as output:
                                diff = supervisor.launch(["diff", str(job.expected), str(job.actual)], stdout=output)
                                if supervisor.wait(diff) not in (0, 1):
                                    raise OSError(f"cannot display difference for {job.source}")
                            with difference.open("rb") as output:
                                lines = 0
                                while lines < 20:
                                    supervisor.check()
                                    chunk = output.read(4096)
                                    if not chunk:
                                        break
                                    pieces = chunk.split(b"\n")
                                    remaining = 20 - lines
                                    if len(pieces) > remaining:
                                        chunk = b"\n".join(pieces[:remaining]) + b"\n"
                                    lines += chunk.count(b"\n")
                                    sys.stdout.buffer.write(chunk)
                                sys.stdout.buffer.flush()
                            failed += 1
            finally:
                supervisor.cleanup()
        supervisor.check()
        print(f"unit: {passed} passed, {failed} failed")
        return int(failed != 0)
    except (OSError, ValueError) as error:
        print(f"unit runner: {error}", file=sys.stderr)
        return 128 + supervisor.stop if supervisor.stop else 2


if __name__ == "__main__":
    sys.exit(main())
