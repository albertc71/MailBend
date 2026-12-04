#!/usr/bin/env python3
"""Offline checks for the CI-only managed generation transfer."""

from contextlib import contextmanager
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile


ROOT = Path(__file__).resolve().parents[1]
LAYOUT = ROOT / "scripts/install-layout.sh"
SPEC = importlib.util.spec_from_file_location(
    "runtime_generation", ROOT / ".github/scripts/runtime-generation.py")
generation = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(generation)

IDENTITY = {
    "GITHUB_REPOSITORY": "example/fixture",
    "GITHUB_RUN_ID": "100",
    "GITHUB_RUN_ATTEMPT": "1",
    "GITHUB_WORKFLOW_REF": "example/fixture/.github/workflows/ci.yml@refs/pull/1/merge",
    "head": "a" * 40,
    "checkout": "b" * 40,
    "tree": "c" * 40,
    "abi": "linux-x86_64 glibc 2.39",
    "toolchain": {"bend_binary": "d" * 64},
}
GEN = "g.LocalFixture"
STATE = "s.LocalFixture"


def write(path, contents, mode):
    path.write_bytes(contents)
    path.chmod(mode)


def install_fixture(root):
    meta = root / ".mailbend-install"
    target = meta / "generations" / GEN
    state = meta / "states" / STATE
    for path in (meta, target.parent, target, state.parent, state):
        path.mkdir(mode=0o755)
    manifest = f"mailbend-generation-v1\ngeneration={GEN}\n"
    for name in generation.MEMBERS:
        content = f"#!/bin/sh\nprintf '%s\\n' {name}\n".encode()
        write(target / name, content, 0o755)
        manifest += f"{name} {hashlib.sha256(content).hexdigest()} 0755\n"
    write(target / "MANIFEST", manifest.encode(), 0o644)
    write(state / "FORMAT",
          f"mailbend-install-state-v1\nkind=install\nactive={GEN}\nprevious=none\n".encode(),
          0o644)
    (state / "active").symlink_to(f"../../generations/{GEN}")
    (meta / "current").symlink_to(f"states/{STATE}")
    (root / "bin").symlink_to(".mailbend-install/current/active")
    (root / "bin.prev").symlink_to(".mailbend-install/current/previous")


class Transfer(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.temp = Path(temporary.name)
        self.producer = self.checkout("producer")
        self.consumer = self.checkout("consumer")
        install_fixture(self.producer)
        self.bundle = self.temp / "fixture.zip"
        self.digest = generation.pack(self.producer, self.bundle, IDENTITY)

    def checkout(self, name):
        checkout = self.temp / name
        (checkout / "scripts").mkdir(parents=True)
        (checkout / "scripts/install-layout.sh").write_text(LAYOUT.read_text(), newline="\n")
        return checkout

    def assert_clean(self):
        for name in (".mailbend-install", "bin", "bin.prev"):
            self.assertFalse(os.path.lexists(self.consumer / name))
        self.assertEqual(list(self.consumer.glob(".ci-generation-*")), [])

    @contextmanager
    def rewrite(self, changed):
        alternate = self.temp / "changed.zip"
        with zipfile.ZipFile(self.bundle) as source, zipfile.ZipFile(alternate, "w") as target:
            for item in source.infolist():
                data = source.read(item)
                if item.filename == "mailbend-core":
                    if changed == "missing":
                        continue
                    if changed == "mode":
                        item.external_attr = (stat.S_IFREG | 0o644) << 16
                    if changed == "symlink":
                        item.external_attr = (stat.S_IFLNK | 0o755) << 16
                    if changed == "bytes":
                        data = b"synthetic different bytes"
                target.writestr(item, data)
            if changed == "extra":
                target.writestr("unexpected.txt", b"synthetic extra member")
        try:
            yield alternate, hashlib.sha256(alternate.read_bytes()).hexdigest()
        finally:
            alternate.unlink()

    def test_verified_producer_round_trip(self):
        generation.restore(self.consumer, self.bundle, IDENTITY, self.digest)
        self.assertEqual(generation.layout(self.consumer, self.consumer / "scripts/install-layout.sh"), GEN)
        self.assertEqual((self.consumer / "bin/mailbend-core").read_bytes(),
                         (self.producer / "bin/mailbend-core").read_bytes())
        run = subprocess.run([self.consumer / "bin/mailbend-core"], capture_output=True, check=True)
        self.assertEqual(run.stdout, b"mailbend-core\n")

    def test_wrong_or_missing_digest_stops_before_publication(self):
        for digest in ("", "f" * 64):
            with self.subTest(digest=digest):
                with self.assertRaisesRegex(generation.InvalidGeneration, "digest"):
                    generation.restore(self.consumer, self.bundle, IDENTITY, digest)
                self.assert_clean()

    def test_missing_bundle_stops_before_publication(self):
        with self.assertRaises(FileNotFoundError):
            generation.restore(self.consumer, self.temp / "missing.zip", IDENTITY, self.digest)
        self.assert_clean()

    def test_each_provenance_field_is_checked(self):
        for field in IDENTITY:
            with self.subTest(field=field):
                with self.assertRaisesRegex(generation.InvalidGeneration, "provenance"):
                    generation.restore(self.consumer, self.bundle, {**IDENTITY, field: "different"}, self.digest)
                self.assert_clean()

    def test_inventory_mode_and_per_file_hash_are_independent_of_outer_digest(self):
        for case, error in (("missing", "inventory"), ("extra", "inventory"), ("mode", "mode"),
                            ("symlink", "type"), ("bytes", "managed generation validation")):
            with self.subTest(case=case), self.rewrite(case) as (alternate, digest):
                with self.assertRaisesRegex(generation.InvalidGeneration, error):
                    generation.restore(self.consumer, alternate, IDENTITY, digest)
                self.assert_clean()

    def test_existing_selector_is_left_alone(self):
        (self.consumer / "bin").symlink_to("synthetic-existing")
        with self.assertRaisesRegex(generation.InvalidGeneration, "clean checkout"):
            generation.restore(self.consumer, self.bundle, IDENTITY, self.digest)
        self.assertEqual(os.readlink(self.consumer / "bin"), "synthetic-existing")

    def test_pack_refuses_drift_in_producer_install(self):
        (self.producer / "bin/mailbend-core").write_bytes(b"synthetic different bytes")
        with self.assertRaisesRegex(generation.InvalidGeneration, "managed generation validation"):
            generation.pack(self.producer, self.temp / "should-not-exist.zip", IDENTITY)
        self.assertFalse((self.temp / "should-not-exist.zip").exists())

    def test_fresh_job_measures_checkout_and_toolchain(self):
        subprocess.run(["git", "init", "-q", self.consumer], check=True)
        tracked = self.consumer / "source.txt"
        tracked.write_text("fixture source", encoding="ascii")
        subprocess.run(["git", "-C", self.consumer, "add", "source.txt"], check=True)
        subprocess.run(["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                        "-C", self.consumer, "commit", "-qm", "Fixture"], check=True)
        head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=self.consumer, text=True).strip()
        tree = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], cwd=self.consumer, text=True).strip()
        tools = self.temp / "tools"
        tools.mkdir()
        for name in ("bend", "clang"):
            write(tools / name, f"#!/bin/sh\nprintf '%s\\n' {name}-fixture\n".encode(), 0o755)
        (self.consumer / "native").mkdir()
        for name in ("rustc", "cargo"):
            write(tools / name, (
                '#!/bin/sh\ncase "$PWD" in\n'
                f"  */native) echo {name}-native-fixture ;;\n"
                f"  *) echo {name}-root-fixture ;;\n"
                "esac\n").encode(), 0o755)
        env = {key: value for key, value in IDENTITY.items() if key.startswith("GITHUB_")}
        env.update(GITHUB_SHA=head, MAILBEND_CI_HEAD="a" * 40, PATH=f"{tools}:{os.defpath}")
        with patch.dict(os.environ, env, clear=True):
            identity = generation.provenance(self.consumer)
            self.assertEqual(identity["tree"], tree)
            self.assertEqual(identity["checkout"], head)
            self.assertEqual(identity["head"], "a" * 40)
            for name in ("rustc", "cargo"):
                with self.subTest(tool=name):
                    native = hashlib.sha256(f"{name}-native-fixture\n".encode()).hexdigest()
                    root = hashlib.sha256(f"{name}-root-fixture\n".encode()).hexdigest()
                    self.assertEqual(identity["toolchain"][name], native)
                    self.assertNotEqual(identity["toolchain"][name], root)
            write(tools / "clang", b"#!/bin/sh\necho newer-clang-fixture\n", 0o755)
            self.assertNotEqual(generation.provenance(self.consumer)["toolchain"], identity["toolchain"])
            with patch.dict(os.environ, {"GITHUB_SHA": "b" * 40}):
                with self.assertRaisesRegex(generation.InvalidGeneration, "unexpected checkout"):
                    generation.provenance(self.consumer)
            tracked.write_text("changed fixture source", encoding="ascii")
            with self.assertRaises(subprocess.CalledProcessError):
                generation.provenance(self.consumer)


if __name__ == "__main__":
    unittest.main()
