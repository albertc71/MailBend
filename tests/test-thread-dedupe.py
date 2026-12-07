#!/usr/bin/env python3
"""Time condensed-thread line deduplication on a long thread at the read's bounds."""

import subprocess
import sys
import tempfile
import time
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
# A thread read links the seed and at most two rounds of 50 messages, and peeks
# at most 65536 bytes of each body.
MESSAGES = 101
NEW_LINES = 50
BODY_CAP = 65536
# Re-sorting the earlier lines for every quote line does not finish 15 short
# messages in this time; one sort-and-merge pass per message takes about 11
# seconds for the whole thread.
LIMIT_SECONDS = 60


def body(i, prev):
    """The same message tests/thread-dedupe-cost.bend builds."""
    lines = [f"message {i} says point {j} about the budget" for j in range(1, NEW_LINES + 1)]
    lines.append(f"On day {i}, the sender wrote:")
    lines.extend("> " + line for line in prev)
    used, kept = 0, []
    for line in lines:
        used += len(line.encode("utf-8")) + 1
        if used > BODY_CAP:
            break
        kept.append(line)
    return kept


def key(line):
    text = line.lstrip()
    while text.startswith(">"):
        text = text[2:] if text.startswith("> ") else text[1:]
    return " ".join(text.split()).lower()


def expected():
    """Elide a quote line whose key a line kept in an earlier message had."""
    kept_in, out, prev = {}, [], []
    for uid in range(1, MESSAGES + 1):
        lines = body(uid, prev)
        prev = lines
        kept, gone = [], []
        for line in lines:
            owner = kept_in.get(key(line)) if line.lstrip().startswith(">") else None
            if owner:
                gone.append(owner)
            else:
                kept.append(line)
        for line in kept:
            # Every generated line is distinct, so each key has one owner.
            assert kept_in.setdefault(key(line), uid) == uid
        pin = f"{gone[0]}:{len(gone)}" if gone else "-"
        unmatched = any(line.lstrip().startswith(">") for line in kept)
        size = len("\n".join(kept).encode("utf-8"))
        out.append(f"{uid} {pin} {unmatched} {size}")
    return "\n".join(out) + "\n"


def main():
    want = expected()
    total = sum(int(line.split()[-1]) for line in want.splitlines())
    with tempfile.TemporaryDirectory(prefix="mailbend-thread-dedupe-") as directory:
        binary = str(Path(directory) / "probe")
        subprocess.run(["bend", "tests/thread-dedupe-cost.bend", "-o", binary],
                       cwd=ROOT, check=True, timeout=300)
        start = time.monotonic()
        try:
            got = subprocess.run([binary, str(MESSAGES), str(NEW_LINES)], check=True,
                                 capture_output=True, text=True, timeout=LIMIT_SECONDS).stdout
        except subprocess.TimeoutExpired:
            print(f"{MESSAGES}-message thread deduplication exceeded {LIMIT_SECONDS} seconds",
                  flush=True)
            return 1
        elapsed = time.monotonic() - start
    if got != want:
        for line, (g, w) in enumerate(zip(got.splitlines(), want.splitlines()), 1):
            if g != w:
                print(f"message {line}: got {g!r}, expected {w!r}", flush=True)
                break
        else:
            print("thread deduplication output length differs", flush=True)
        return 1
    print(f"{MESSAGES} messages deduplicated in {elapsed:.1f}s; "
          f"{total} bytes kept", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
