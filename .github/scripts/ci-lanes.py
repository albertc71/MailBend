#!/usr/bin/env python3
"""Write ordinary CI lane flags for the GitHub Actions changes job."""

import os
import re
import subprocess

ROOT_DOCS = {"AGENTS.md", "CONTRIBUTING.md", "GOVERNANCE.md", "README.md", "SECURITY.md", "llms.txt"}
FORMAL_DOCS = {
    "README.md", "docs/LAWS.md", "docs/PROOF-COVERAGE.md", "docs/WRITING-LAWS.md",
    "docs/law-summaries.json", "docs/safety-claims.json",
}
FORMAL_INPUTS = FORMAL_DOCS | {
    "LAWS.bend", "PROOF.bend", "tests/test-writing-laws.py",
    "tests/brief-cases.py", "tests/brief-continuation-cases.py",
    "tests/gmail-delete-cases.py", "tests/test-e2e.py",
    "tools/check-claims.py", "tools/gen-laws.py", "tools/law_catalogue.py",
    # The claim validator resolves code paths from docs/safety-claims.json.
    "native/mailbend-attach/src/main.rs", "native/mailbend-tls/src/main.rs",
}
NATIVE_INPUTS = {"Cargo.toml", "Cargo.lock", "scripts/install-rust.sh", "src/helper-contract-version.bend"}
RUST_INPUTS = {
    "rustfmt.toml", ".rustfmt.toml", "clippy.toml", ".clippy.toml",
    "tests/formal/check-folder-status.py", "tests/gen-test-certs.sh",
}
TRANSPORT_INPUTS = {
    "tests/native_contract.py", "tests/test-transport.sh",
    "tests/test-install.py", "tests/formal/check-install-swap.py",
    "tests/auth_refusal_cases.py", "tests/auth_sequence_controls.py",
    "tests/test-auth-sequence-controls.py",
    "tests/fake_mail_server.py", "tests/fake_typesafe.py", "tests/gen-test-certs.sh",
    "tests/test-process-protection.py",
}


def classify(paths):
    flags = dict.fromkeys(("core", "native", "formal", "tests", "ci", "unit", "proofs", "fuzz", "rust", "installer"), False)
    docs_only = bool(paths)
    for path in paths:
        core = path.startswith(("src/", "scripts/")) or path in {"main.bend", "LAWS.bend", "PROOF.bend"}
        native = (path.startswith(("native/", ".cargo/")) or path in NATIVE_INPUTS
                  or ("/" not in path and path.startswith("rust-toolchain")))
        formal = path.startswith(("tests/formal/", "tests/unit/")) or path in FORMAL_INPUTS
        tests = path.startswith(("tests/", "tools/"))
        ci = path.startswith(".github/")
        matches = {
            "core": core, "native": native, "formal": formal,
            "tests": tests, "ci": ci, "unit": core or native or tests or ci,
            "proofs": core or formal or ci, "fuzz": native or ci,
            "rust": native or ci or path in RUST_INPUTS,
            "installer": native or ci or path.startswith(("scripts/", "tests/fixtures/")) or path in TRANSPORT_INPUTS,
        }
        runtime = path == "docs/INCIDENTS.md" or path.startswith("examples/scheduled/")
        doc = path in ROOT_DOCS or path in FORMAL_DOCS or (
            path.startswith(("docs/", "plans/")) and path.endswith(".md") and not runtime
        )
        if (path == ".github/scripts/ci-lanes.py" or path.startswith(".github/workflows/")
                or path.rsplit("/", 1)[-1] == ".gitattributes"
                or not (any(matches.values()) or doc or runtime)):
            return {**dict.fromkeys(flags, True), "docs_only": False}
        for flag, matched in matches.items():
            flags[flag] |= matched
        docs_only &= doc
    return {**flags, "docs_only": docs_only}


def main():
    if os.environ["EVENT_NAME"] == "pull_request":
        base = os.environ["BASE_SHA"]
        head = os.environ["HEAD_SHA"]
        if not all(re.fullmatch(r"[0-9a-f]{40}", sha) for sha in (base, head)):
            raise ValueError("Expected both pull request commit SHAs")
        diff = subprocess.check_output([
            "git", "diff", "--name-only", "-z", "--no-renames", base, head, "--",
        ])
        paths = {os.fsdecode(path) for path in diff.split(b"\0") if path}
    else:
        paths = {".github/workflows/ci.yml"}

    for flag, enabled in classify(paths).items():
        print(f"{flag}={str(enabled).lower()}")


if __name__ == "__main__":
    main()
