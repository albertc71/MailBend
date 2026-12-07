#!/usr/bin/env python3
"""The prebuilt MIME oracle is used only when its path and producer digest agree.

CI compiles tests/mime-oracle.bend once and hands every runtime lane the binary
with its SHA-256. A wrong, replaced or half-named binary must stop the audit,
never fall back to a fresh compile; without either variable, a local run still
compiles the oracle itself.
"""
import hashlib
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import mime_oracle  # noqa: E402

BIN, SHA = mime_oracle.ORACLE_BIN, mime_oracle.ORACLE_SHA256


class PrebuiltOracle(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.binary = self.root / "mime-oracle"
        self.binary.write_bytes(b"#!/bin/sh\nexit 0\n")
        self.binary.chmod(0o755)
        self.digest = hashlib.sha256(self.binary.read_bytes()).hexdigest()
        mime_oracle.bend_executable.cache_clear()
        self.addCleanup(mime_oracle.bend_executable.cache_clear)

    def oracle(self, **env):
        clean = {k: v for k, v in os.environ.items() if k not in (BIN, SHA)}
        # A named prebuilt oracle must never fall back to compiling.
        with mock.patch.dict(os.environ, {**clean, **env}, clear=True), \
                mock.patch.object(mime_oracle, "compile_oracle",
                                  side_effect=AssertionError("compiled instead of reusing")):
            return mime_oracle.bend_executable()

    def test_matching_binary_is_used_as_is(self):
        self.assertEqual(self.oracle(**{BIN: str(self.binary), SHA: self.digest}), str(self.binary))

    def test_every_mismatch_refuses(self):
        link = self.root / "link"
        link.symlink_to(self.binary)
        plain = self.root / "plain"
        plain.write_bytes(self.binary.read_bytes())
        plain.chmod(0o644)
        empty = self.root / "empty"
        empty.touch()
        empty.chmod(0o755)
        empty_digest = hashlib.sha256(b"").hexdigest()
        cases = {
            "symlink to the binary": ({BIN: str(link), SHA: self.digest}, "regular file"),
            "another binary's digest": ({BIN: str(self.binary), SHA: "0" * 64}, "does not match"),
            "uppercase digest": ({BIN: str(self.binary), SHA: self.digest.upper()}, "64-digit"),
            "short digest": ({BIN: str(self.binary), SHA: self.digest[:63]}, "64-digit"),
            "not executable": ({BIN: str(plain), SHA: self.digest}, "not executable"),
            "empty file": ({BIN: str(empty), SHA: empty_digest}, "nonempty regular file"),
            "directory": ({BIN: str(self.root), SHA: self.digest}, "nonempty regular file"),
            "missing file": ({BIN: str(self.root / "absent"), SHA: self.digest}, "regular file"),
            "relative path": ({BIN: "mime-oracle", SHA: self.digest}, "absolute path"),
            "path without digest": ({BIN: str(self.binary)}, "set together"),
            "digest without path": ({SHA: self.digest}, "set together"),
            "empty path": ({BIN: "", SHA: self.digest}, "absolute path"),
        }
        for label, (env, message) in cases.items():
            with self.subTest(case=label):
                mime_oracle.bend_executable.cache_clear()
                with self.assertRaisesRegex(AssertionError, message):
                    self.oracle(**env)

    def test_without_either_variable_a_local_run_compiles(self):
        clean = {k: v for k, v in os.environ.items() if k not in (BIN, SHA)}
        built = self.root / "built"
        with mock.patch.dict(os.environ, clean, clear=True), \
                mock.patch.object(mime_oracle, "compile_oracle", return_value=built) as compiled:
            self.assertEqual(mime_oracle.bend_executable(), str(built))
        self.assertEqual(compiled.call_count, 1)


if __name__ == "__main__":
    unittest.main()
