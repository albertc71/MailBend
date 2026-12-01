#!/usr/bin/env python3
"""Write ordinary CI lane flags for the GitHub Actions changes job."""

import os
import subprocess

FULL_CI_PATHS = {".github/scripts/ci-lanes.py", ".gitattributes"}
FORMAL_DOCS = {
    "README.md", "docs/LAWS.md", "docs/PROOF-COVERAGE.md", "docs/WRITING-LAWS.md",
    "docs/law-summaries.json", "docs/safety-claims.json",
}
FORMAL_INPUTS = FORMAL_DOCS | {
    "LAWS.bend", "PROOF.bend", "tests/test-writing-laws.py",
    "tests/brief-cases.py", "tests/brief-continuation-cases.py",
    "tests/gmail-delete-cases.py", "tests/test-e2e.py",
    "tools/check-claims.py", "tools/gen-laws.py", "tools/law_catalogue.py",
}
SHARED_NATIVE_CONTRACT = "src/helper-contract-version.bend"
TRANSPORT_INPUTS = {
    "tests/native_contract.py", "tests/test-transport.sh",
    "tests/test-install.py", "tests/formal/check-install-swap.py",
    "tests/auth_refusal_cases.py", "tests/auth_sequence_controls.py",
    "tests/test-auth-sequence-controls.py",
    "tests/fake_mail_server.py", "tests/fake_typesafe.py", "tests/gen-test-certs.sh",
    "tests/test-process-protection.py",
}


def classify(paths):
    def touches(*prefixes):
        return any(path.startswith(prefixes) for path in paths)

    full = bool(paths & FULL_CI_PATHS) or touches(".github/workflows/")
    core = full or touches("src/", "scripts/") or bool(paths & {"main.bend", "LAWS.bend", "PROOF.bend"})
    native = full or touches("native/") or bool(paths & {
        "scripts/install-rust.sh", SHARED_NATIVE_CONTRACT,
    })
    formal = full or touches("tests/formal/", "tests/unit/") or bool(paths & FORMAL_INPUTS)
    tests = full or touches("tests/", "tools/")
    ci = full or touches(".github/")
    # The runtime incident matrix compares its output with the checked-in report.
    docs_only = not full and "docs/INCIDENTS.md" not in paths and bool(paths) and all(
        path in FORMAL_DOCS or path == "llms.txt"
        or (path.endswith(".md") and ("/" not in path or path.startswith(("docs/", "plans/"))))
        for path in paths
    )
    return {
        "core": core, "native": native, "formal": formal, "tests": tests,
        "ci": ci, "docs_only": docs_only,
        "proofs": core or formal or ci,
        "fuzz": native or ci,
        "rust": native or ci or "tests/formal/check-folder-status.py" in paths,
        "installer": native or ci or touches("scripts/", "tests/fixtures/") or bool(paths & TRANSPORT_INPUTS),
    }


def main():
    if os.environ["EVENT_NAME"] == "pull_request":
        diff = subprocess.check_output([
            "git", "diff", "--name-only", "-z", "--no-renames",
            os.environ["BASE_SHA"], os.environ["HEAD_SHA"], "--",
        ])
        paths = {os.fsdecode(path) for path in diff.split(b"\0") if path}
    else:
        paths = {".github/workflows/ci.yml"}

    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        for flag, enabled in classify(paths).items():
            value = str(enabled).lower()
            print(f"{flag}={value}", file=output)
            print(f"{flag}={value}")


if __name__ == "__main__":
    main()
