#!/usr/bin/env python3
"""Transfer a verified managed generation within ordinary CI."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile


MEMBERS = ("mailbend-core", "mailbend-tls", "mailbend-attach",
           "mailbend-typesafe", "mailbend-stdio")
MODES = {**dict.fromkeys(MEMBERS, 0o755), "MANIFEST": 0o644, "provenance.json": 0o644}
MAX_SIZE = 128 * 1024 * 1024
METADATA_SIZE = 4096
SHA256 = re.compile(r"[0-9a-f]{64}")
GIT_SHA = re.compile(r"[0-9a-f]{40}")
GENERATION = re.compile(r"g\.[A-Za-z0-9]{12}")


class InvalidGeneration(ValueError):
    """Validation failure with a fixed diagnostic."""


def require(condition, message):
    if not condition:
        raise InvalidGeneration(message)


def sha256(file):
    return hashlib.file_digest(file, "sha256").hexdigest()


def provenance(root):
    def command(*args, cwd=root):
        env = {**os.environ, "LC_ALL": "C", "BEND_NO_TELEMETRY": "1"}
        return subprocess.check_output(args, cwd=cwd, env=env, stderr=subprocess.PIPE)

    checkout = command("git", "rev-parse", "HEAD").decode().strip()
    tree = command("git", "rev-parse", "HEAD^{tree}").decode().strip()
    command("git", "diff", "--quiet", "HEAD", "--")
    head = os.environ["MAILBEND_CI_HEAD"]
    require(all(GIT_SHA.fullmatch(value) for value in (checkout, tree, head))
            and checkout == os.environ["GITHUB_SHA"], "unexpected checkout")
    identity = {key: os.environ[key] for key in
                ("GITHUB_REPOSITORY", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT", "GITHUB_WORKFLOW_REF")}
    require(all(identity.values()), "missing workflow provenance")
    require(platform.system() == "Linux" and platform.machine() == "x86_64",
            "unsupported runtime ABI")
    abi = command("getconf", "GNU_LIBC_VERSION").decode().strip()
    require(re.fullmatch(r"glibc [0-9]+\.[0-9]+", abi), "unsupported libc")
    # The installer resolves rustup's proxies from native/ for rust-toolchain.toml.
    versions = ((root, "bend", "version"), (root, "clang", "--version"),
                (root / "native", "rustc", "-vV"), (root / "native", "cargo", "--version"))
    toolchain = {tool: hashlib.sha256(command(tool, version, cwd=cwd)).hexdigest()
                 for cwd, tool, version in versions}
    with Path(shutil.which("bend")).open("rb") as binary:
        toolchain["bend_binary"] = sha256(binary)
    return {**identity, "head": head, "checkout": checkout, "tree": tree,
            "abi": f"linux-x86_64 {abi}", "toolchain": toolchain}


def layout(root, layout_file, *, clean=False):
    command = '''
root=$1
. "$2"
mb_root_open
mb_capture
test "$MB_KIND" = install
test "$MB_PREVIOUS" = none
mb_hash_selected
printf '%s\n' "$MB_ACTIVE"
'''
    result = subprocess.run(["sh", "-ec", command, "sh", str(root), str(layout_file)],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    generation = result.stdout.strip()
    require(result.returncode == 0 and GENERATION.fullmatch(generation),
            "managed generation validation failed")
    if clean:
        require({path.name for path in (root / ".mailbend-install/generations").iterdir()}
                == {generation}, "expected a single clean generation")
    return generation


def pack(root, bundle, identity):
    generation = layout(root, root / "scripts/install-layout.sh", clean=True)
    selected = root / ".mailbend-install/generations" / generation
    metadata = json.dumps({"generation": generation, "provenance": identity},
                          sort_keys=True).encode("ascii")
    require(len(metadata) <= METADATA_SIZE, "oversized provenance")
    names = (*MEMBERS, "MANIFEST")
    require(sum((selected / name).stat().st_size for name in names) + len(metadata)
            <= MAX_SIZE, "oversized installed generation")
    with bundle.open("xb") as file, zipfile.ZipFile(file, "w", zipfile.ZIP_DEFLATED) as archive:
        info = zipfile.ZipInfo("provenance.json")
        info.create_system = 3
        info.external_attr = (stat.S_IFREG | MODES[info.filename]) << 16
        archive.writestr(info, metadata)
        for name in names:
            archive.write(selected / name, name)
    with bundle.open("rb") as file:
        return sha256(file)


def stage_generation(archive, stage, identity):
    entries = archive.infolist()
    require(len(entries) == len(MODES) and {entry.filename for entry in entries} == MODES.keys(),
            "unexpected artifact inventory")
    require(sum(entry.file_size for entry in entries) <= MAX_SIZE, "oversized artifact contents")
    for entry in entries:
        require(entry.create_system == 3
                and entry.external_attr >> 16 == (stat.S_IFREG | MODES[entry.filename])
                and entry.file_size > 0, "invalid artifact file type, mode or size")
    require(archive.getinfo("provenance.json").file_size <= METADATA_SIZE, "oversized provenance")
    metadata = json.loads(archive.read("provenance.json"))
    require(isinstance(metadata, dict) and metadata.keys() == {"generation", "provenance"}
            and metadata["provenance"] == identity, "artifact provenance mismatch")
    generation = metadata["generation"]
    require(isinstance(generation, str) and GENERATION.fullmatch(generation), "invalid generation ID")
    require(archive.getinfo("MANIFEST").file_size <= 1024, "oversized manifest")

    meta = stage / ".mailbend-install"
    target = meta / "generations" / generation
    state = meta / "states/s.CiArtifactV1"
    for directory in (meta, target.parent, target, state.parent, state):
        directory.mkdir()
        directory.chmod(0o755)
    for name in (*MEMBERS, "MANIFEST"):
        with archive.open(name) as source, (target / name).open("xb") as output:
            shutil.copyfileobj(source, output)
        (target / name).chmod(MODES[name])
    (state / "FORMAT").write_text(
        f"mailbend-install-state-v1\nkind=install\nactive={generation}\nprevious=none\n",
        encoding="ascii")
    (state / "FORMAT").chmod(0o644)
    (state / "active").symlink_to(f"../../generations/{generation}")
    (meta / "current").symlink_to(f"states/{state.name}")
    for name, selector in (("bin", "active"), ("bin.prev", "previous")):
        (stage / name).symlink_to(f".mailbend-install/current/{selector}")


def restore(root, bundle, identity, expected):
    require(SHA256.fullmatch(expected), "missing or invalid producer digest")
    names = (".mailbend-install", "bin.prev", "bin")
    require(not any(os.path.lexists(root / name) for name in names), "restore requires a clean checkout")
    require(stat.S_ISREG(bundle.lstat().st_mode), "artifact is not a direct regular file")
    with bundle.open("rb") as file:
        require(os.fstat(file.fileno()).st_size <= MAX_SIZE, "oversized artifact")
        require(sha256(file) == expected, "artifact digest mismatch")
        file.seek(0)
        with tempfile.TemporaryDirectory(dir=root, prefix=".ci-generation-") as directory:
            stage = Path(directory)
            with zipfile.ZipFile(file) as archive:
                stage_generation(archive, stage, identity)
            layout_file = root / "scripts/install-layout.sh"
            layout(stage, layout_file)
            for name in names:
                (stage / name).rename(root / name)
            layout(root, layout_file)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("pack", "restore"))
    parser.add_argument("bundle", type=Path)
    args = parser.parse_args()
    try:
        root = Path.cwd()
        identity = provenance(root)
        if args.operation == "pack":
            digest = pack(root, args.bundle, identity)
            with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="ascii") as output:
                output.write(f"sha256={digest}\n")
        else:
            restore(root, args.bundle, identity, os.environ["MAILBEND_ARTIFACT_SHA256"])
    except (OSError, ValueError, TypeError, KeyError, RuntimeError,
            subprocess.CalledProcessError, zipfile.BadZipFile) as exc:
        # Validation errors are fixed text. Avoid printing paths or artifact contents.
        message = str(exc) if isinstance(exc, InvalidGeneration) else "invalid or unavailable generation artifact"
        parser.exit(1, f"runtime generation: {message}\n")


if __name__ == "__main__":
    main()
