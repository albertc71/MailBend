#!/usr/bin/env python3
"""Interpreter fallbacks: the launcher and stdio adapter without a compiled core.

These run the uncompiled main.bend through Bend's interpreter, so they need no
managed install and CI runs them beside the other source checks.
"""
import importlib.util
import json
import pathlib
import shutil
import socket
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("stdio_tests", HERE / "test-stdio.py")
stdio = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(stdio)

ROOT = stdio.ROOT
ENV = stdio.ENV
# Without a compiled core, Bend checks and interprets main.bend before the first
# reply. Under the CI JavaScriptCore heap cap on slower shared runners, startup
# can exceed 300 s; the deadline leaves room without dropping real main.bend
# interpreter coverage.
INTERPRETER_STARTUP = 540


class FallbackTests(unittest.TestCase):
    def test_bend_home_fallback_without_path_entry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "bin").mkdir()
            helper = root / "bin/mailbend-stdio"
            shutil.copy2(ROOT / "bin/mailbend-stdio", helper)
            for name in ("main.bend", "src"):
                (root / name).symlink_to(ROOT / name)
            env = dict(ENV, PATH="/usr/bin:/bin")
            with stdio.Session(helper, env=env) as session:
                session.peer.sendall(stdio.discovery())
                self.assertEqual(session.line(timeout=INTERPRETER_STARTUP)["id"], 1)
                session.peer.shutdown(socket.SHUT_WR)
                self.assertEqual(session.proc.wait(timeout=30), 0)
                self.assertEqual(session.proc.stderr.read(), b"")

    def test_cli_stdin_interpreter_fallback(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "scripts").mkdir()
            launcher = root / "scripts/mailbend"
            shutil.copy2(ROOT / "scripts/mailbend", launcher)
            shutil.copy2(ROOT / "scripts/install-layout.sh", root / "scripts/install-layout.sh")
            for name in ("main.bend", "src"):
                (root / name).symlink_to(ROOT / name)
            payload = json.dumps({"body": "x" * (1024 * 1024),
                                  "unicode": "é 雪 🌱"}, ensure_ascii=False).encode()
            result = subprocess.run([str(launcher), "call", "nope", "-"], input=payload,
                                    capture_output=True, env=ENV, cwd="/",
                                    timeout=INTERPRETER_STARTUP)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(json.loads(result.stdout), {"error": "unknown tool: nope"})
            self.assertEqual(result.stderr, b"mailbend: the tool failed\n")


if __name__ == "__main__":
    unittest.main(verbosity=2)
