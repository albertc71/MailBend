#!/usr/bin/env python3
"""Exercise workflow triggers, the CI classifier and the required check offline."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/ci.yml"
LANES = {
    "source-checks", "unit", "proofs", "mutations", "claim-mutations",
    "rust", "fuzz", "installer-transport", "runtime",
}
FLAGS = {
    "core", "native", "formal", "tests", "ci", "docs_only",
    "unit", "proofs", "rust", "fuzz", "installer",
}
MATRIX_LEGS = {
    "unit": ("shard-1", "shard-2"),
    "proofs": ("root", "tools", "tool-laws"),
    "runtime": ("cli-1", "cli-2", "mcp", "support"),
}


def workflow_jobs():
    return yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))["jobs"]


def run_job(job, cwd, **env):
    command = next((step["run"] for step in workflow_jobs()[job]["steps"] if "run" in step), None)
    if command is None:
        raise AssertionError(f"CI job {job} is missing its run block")
    return subprocess.run(
        ["bash", "-e", "-c", command],
        cwd=cwd, env={**os.environ, "GITHUB_WORKSPACE": str(ROOT), **env},
        text=True, capture_output=True,
    )


def workflow_triggers(path):
    return yaml.load(path.read_text(encoding="utf-8"), Loader=yaml.BaseLoader)["on"]


class Triggers(unittest.TestCase):
    def test_workflows_have_no_schedule(self):
        for path in sorted(WORKFLOW.parent.iterdir()):
            if path.suffix in {".yml", ".yaml"}:
                with self.subTest(workflow=path.name):
                    self.assertNotIn("schedule", workflow_triggers(path))

    def test_ci_runs_on_main_push_and_pull_requests(self):
        triggers = workflow_triggers(WORKFLOW)
        self.assertEqual(triggers.get("push"), {"branches": ["main"]})
        self.assertIn("pull_request", triggers)
        self.assertIn("workflow_dispatch", triggers)

    def test_scale_requires_the_explicit_input(self):
        self.assertEqual(workflow_jobs()["scale"]["if"], "inputs.scale")
        triggers = workflow_triggers(WORKFLOW)
        self.assertEqual(triggers["workflow_dispatch"]["inputs"]["scale"]["default"], "false")
        self.assertEqual(triggers["workflow_call"]["inputs"]["scale"]["required"], "true")


class CargoCaches(unittest.TestCase):
    cache_action = re.compile(r"actions/cache(?:/(?:restore|save))?@")
    # StepsContext uses OrdinalIgnoreCase for output names. Fold the ASCII identifiers used here.
    output_name_case = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")
    jobs = {
        "installer-transport": "native/target",
        "runtime": "native/target",
        "rust": "native/target",
        "fuzz": "native/fuzz/target",
    }

    def cache_steps(self, job):
        return {step["id"]: step for step in job["steps"]
                if self.cache_action.match(step.get("uses", ""))}

    def assert_cache_key_outputs(self, job, steps):
        earlier_steps = {}
        references = []
        for index, step in enumerate(steps):
            if self.cache_action.match(step.get("uses", "")):
                cache = step.get("id", step.get("name", step["uses"]))
                for field in ("key", "restore-keys"):
                    value = step["with"].get(field, "")
                    expressions = re.findall(r"\$\{\{(.*?)\}\}", value, re.DOTALL)
                    for producer, output in re.findall(
                        r"\bsteps\.([\w-]+)\.outputs\.([\w-]+)", "\n".join(expressions)
                    ):
                        reference = f"{job}: {cache} {field} references {producer}.{output}"
                        self.assertIn(producer, earlier_steps,
                                      f"{reference} without an earlier step in this job")
                        references.append((earlier_steps[producer], output, reference))
            if "id" in step:
                earlier_steps[step["id"]] = index

        outputs_by_step = {}
        for producer_index, output, reference in references:
            if producer_index not in outputs_by_step:
                outputs_by_step[producer_index] = self.run_output_producer(job, steps[producer_index])
            values = outputs_by_step[producer_index].get(output.translate(self.output_name_case), [])
            self.assertTrue(values, f"{reference} without a write to $GITHUB_OUTPUT")
            self.assertEqual(len(values), 1, f"{reference} with multiple writes to $GITHUB_OUTPUT")
            self.assertTrue(values[0].strip(), f"{reference} with an empty value in $GITHUB_OUTPUT")

    def parse_output_file(self, label, text):
        # FileCommandManager on Linux splits only at LF and uses the first separator.
        lines = iter(text.split("\n"))
        outputs = {}
        for line in lines:
            if not line:
                continue
            name, separator, delimiter = line.partition("<<")
            if "=" in name:
                name, value = line.split("=", 1)
            elif separator and name and delimiter:
                payload = []
                for payload_line in lines:
                    if payload_line == delimiter:
                        break
                    payload.append(payload_line)
                else:
                    self.fail(f"{label}: unterminated $GITHUB_OUTPUT record for {name!r}")
                value = "\n".join(payload)
            else:
                self.fail(f"{label}: invalid $GITHUB_OUTPUT record {line!r}")
            outputs.setdefault(name.translate(self.output_name_case), []).append(value)
        return outputs

    def run_output_producer(self, job, step):
        label = f"{job}: {step['id']}"
        self.assertIn("run", step, f"{label} has no shell script to run")
        bash = shutil.which("bash")
        if bash is None:
            message = "bash is unavailable; cannot execute cache output producers"
            print(f"Skipping: {message}", file=sys.stderr)
            self.skipTest(message)

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tools = root / "bin"
            tools.mkdir()
            for name, result in {
                "rustc": "rustc 1.99.0 (fixture)",
                "cargo": "cargo 1.99.0 (fixture)",
                "dpkg-query": "fixture-package=1",
            }.items():
                tool = tools / name
                tool.write_text(f"#!/bin/sh\nprintf '%s\\n' '{result}'\n", encoding="utf-8")
                tool.chmod(0o755)

            native = root / "native"
            native.mkdir()
            (native / "Cargo.lock").write_text("version = 4\n", encoding="utf-8")
            command_files = {name: root / name for name in ("GITHUB_OUTPUT", "GITHUB_ENV", "GITHUB_PATH")}
            for path in command_files.values():
                path.touch()
            run = subprocess.run(
                [bash, "--noprofile", "--norc", "-eo", "pipefail", "-c", step["run"]],
                cwd=root / step.get("working-directory", "."),
                env={
                    "PATH": os.pathsep.join((str(tools), os.environ.get("PATH", os.defpath))),
                    "HOME": str(root),
                    **{name: str(path) for name, path in command_files.items()},
                    "GITHUB_WORKSPACE": str(root),
                    "RUNNER_TEMP": str(root),
                    "RUNNER_OS": "Linux",
                    "RUNNER_ARCH": "X64",
                    "ImageOS": "ubuntu24",
                    "ImageVersion": "fixture",
                },
                text=True, capture_output=True, timeout=30,
            )
            self.assertEqual(run.returncode, 0, f"{label} failed in bash: {run.stderr}")
            output = command_files["GITHUB_OUTPUT"].read_bytes().decode("utf-8-sig")
            return self.parse_output_file(label, output)

    def assert_key_inputs(self, step, paths, contexts):
        key = step["with"]["key"]
        hash_args = set()
        for args in re.findall(r"\bhashFiles\(([^)]*)\)", key):
            hash_args.update(re.findall(r"'([^']+)'", args))
        self.assertLessEqual(set(paths), hash_args)
        for context in contexts:
            self.assertIn(f"${{{{ {context} }}}}", key)
        self.assertNotIn("restore-keys", step["with"])

    def test_cache_key_outputs_have_earlier_producers(self):
        for job, body in workflow_jobs().items():
            with self.subTest(job=job):
                self.assert_cache_key_outputs(job, body["steps"])

    def test_cargo_cache_paths_and_keys_follow_their_build_inputs(self):
        jobs = workflow_jobs()
        toolchain = ("runner.os", "runner.arch", "steps.cargo-inputs.outputs.rust")
        for job, target in self.jobs.items():
            with self.subTest(job=job):
                caches = self.cache_steps(jobs[job])
                self.assertEqual(set(caches), {"cargo-registry", "cargo-target"} |
                                 ({"cargo-fuzz"} if job == "fuzz" else set()))
                registry = caches["cargo-registry"]
                self.assertEqual(set(registry["with"]["path"].split()), {
                    "~/.cargo/registry/index", "~/.cargo/registry/cache",
                })
                locks = {"native/Cargo.lock", "native/fuzz/Cargo.lock"}
                self.assert_key_inputs(registry, locks, toolchain + ("env.CARGO_FUZZ_VERSION",))
                build = caches["cargo-target"]
                self.assertEqual(build["with"]["path"], target)
                self.assert_key_inputs(build, locks | {
                    "native/**", "!native/target/**", "!native/fuzz/target/**",
                    "src/helper-contract-version.bend", "scripts/install-rust.sh",
                    ".github/workflows/ci.yml", ".cargo/**", "rust-toolchain*",
                }, toolchain + ("github.job", "steps.cargo-inputs.outputs.host"))
                clean = next(step for step in jobs[job]["steps"]
                             if step.get("name") == "Discard partial Cargo cache matches")
                for cache in ("cargo-registry", "cargo-target"):
                    self.assertIn(f"steps.{cache}.outputs.cache-hit == 'false'", clean["if"])
                    self.assertLess(jobs[job]["steps"].index(caches[cache]),
                                    jobs[job]["steps"].index(clean))
        self.assertIn("cargo-fuzz", self.cache_steps(jobs["fuzz"]))
        fuzz = self.cache_steps(jobs["fuzz"])["cargo-fuzz"]
        self.assertEqual(fuzz["with"]["path"], "~/.cargo/bin/cargo-fuzz")
        self.assertEqual(jobs["fuzz"]["env"]["CARGO_FUZZ_VERSION"], "0.13.2")
        self.assert_key_inputs(fuzz, (), toolchain + (
            "steps.cargo-inputs.outputs.host", "env.CARGO_FUZZ_VERSION",
        ))

    def test_cache_keys_reject_missing_fingerprint_outputs(self):
        fingerprint = {
            "id": "cargo-inputs",
            "run": 'echo "rust=fingerprint" >> "$GITHUB_OUTPUT"\n',
        }
        cache = {
            "uses": "actions/cache@pinned",
            "with": {"key": "cargo-${{ steps.cargo-inputs.outputs.rust }}"},
        }
        self.assert_cache_key_outputs("rust", [fingerprint, cache])
        cases = (
            ([{**fingerprint, "id": "cargo-toolchain"}, cache], "without an earlier step"),
            ([{**fingerprint, "run": 'echo "host=fingerprint" >> "$GITHUB_OUTPUT"'},
              cache], r"without a write to \$GITHUB_OUTPUT"),
            ([{**fingerprint, "run": "exit 0\n" + fingerprint["run"]},
              cache], r"without a write to \$GITHUB_OUTPUT"),
            ([{**fingerprint, "run": (
                'echo "fingerprints<<END" >> "$GITHUB_OUTPUT"\n'
                + fingerprint["run"]
                + 'echo "host=fingerprint" >> "$GITHUB_OUTPUT"\n'
                'echo END >> "$GITHUB_OUTPUT"'
            )}, cache], r"without a write to \$GITHUB_OUTPUT"),
            ([{**fingerprint, "run": fingerprint["run"] * 2},
              cache], r"multiple writes to \$GITHUB_OUTPUT"),
            ([{**fingerprint, "run": fingerprint["run"] +
                'echo "RuSt=another-fingerprint" >> "$GITHUB_OUTPUT"'},
              cache], r"multiple writes to \$GITHUB_OUTPUT"),
            ([{**fingerprint, "run": 'echo "rust=" >> "$GITHUB_OUTPUT"'},
              cache], r"empty value in \$GITHUB_OUTPUT"),
            ([{**fingerprint, "run": fingerprint["run"] + 'echo invalid >> "$GITHUB_OUTPUT"'},
              cache], r"invalid \$GITHUB_OUTPUT record"),
            ([{**fingerprint, "run": fingerprint["run"] +
                'printf "extra<<END\\npayload\\nEND trailing\\n" >> "$GITHUB_OUTPUT"'},
              cache], r"unterminated \$GITHUB_OUTPUT record for 'extra'"),
            ([cache, fingerprint], "without an earlier step"),
            ([fingerprint, {**cache, "with": {
                **cache["with"],
                "restore-keys": "cargo-${{ steps.cargo-inputs.outputs.host }}",
            }}], r"restore-keys references cargo-inputs\.host"),
        )
        for steps, error in cases:
            with self.subTest(steps=steps), self.assertRaisesRegex(AssertionError, error):
                self.assert_cache_key_outputs("rust", steps)

    def test_cache_keys_accept_equivalent_fingerprint_writes(self):
        cache = {
            "uses": "actions/cache@pinned",
            "with": {"key": "cargo-${{ steps.cargo-inputs.outputs.rust }}"},
        }
        for script in (
            'echo "rust=fingerprint" >> "$GITHUB_OUTPUT" # record version',
            'printf \'rust=%s\\n\' fingerprint >> "$GITHUB_OUTPUT"',
            'printf "rust<<tag=END\\nrustc=fixture\\ncargo=fixture\\ntag=END\\n" >> "$GITHUB_OUTPUT"',
            'echo "rust=<<fixture" >> "$GITHUB_OUTPUT"',
            'echo "version=fixture" >> "$GITHUB_ENV"\n'
            'echo "$HOME/bin" >> "$GITHUB_PATH"\n'
            'echo "rust=fingerprint" >> "$GITHUB_OUTPUT"',
        ):
            with self.subTest(script=script):
                self.assert_cache_key_outputs("rust", [{"id": "cargo-inputs", "run": script}, cache])

    def test_cache_keys_accept_differently_cased_fingerprint_outputs(self):
        for written, referenced in (("RuSt", "rust"), ("rust", "RuSt")):
            with self.subTest(written=written, referenced=referenced):
                self.assert_cache_key_outputs("rust", [
                    {"id": "cargo-inputs", "run": f'echo "{written}=fingerprint" >> "$GITHUB_OUTPUT"'},
                    {"uses": "actions/cache@pinned",
                     "with": {"key": f"cargo-${{{{ steps.cargo-inputs.outputs.{referenced} }}}}"}},
                ])

    def test_cache_actions_are_pinned(self):
        jobs = workflow_jobs()
        for job in self.jobs:
            self.assertTrue(self.cache_steps(jobs[job]), job)
        for job, body in jobs.items():
            for step in body["steps"]:
                uses = step.get("uses")
                if uses and not uses.startswith("./"):
                    self.assertRegex(uses, r"@[0-9a-f]{40}$", job)

    def test_only_main_pushes_and_isolated_pr_merge_refs_can_save(self):
        triggers = workflow_triggers(WORKFLOW)
        self.assertIn("pull_request", triggers)
        self.assertNotIn("pull_request_target", triggers)
        jobs = workflow_jobs()
        for job in self.jobs:
            caches = self.cache_steps(jobs[job])
            self.assertTrue(caches, job)
            for step in caches.values():
                self.assertEqual(step["if"], "\n".join((
                    "(github.event_name == 'push' && github.ref == 'refs/heads/main')",
                    "|| (github.event_name == 'pull_request' && startsWith(github.ref, 'refs/pull/') && endsWith(github.ref, '/merge'))",
                )))
        self.assertEqual({job for job, body in jobs.items() if self.cache_steps(body)}, set(self.jobs))


class Changes(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.git("init", "-q")
        self.git("config", "user.name", "CI fixture")
        self.git("config", "user.email", "ci-fixture@example.test")
        self.git("config", "commit.gpgsign", "false")
        self.base = self.commit()
        self.output = self.root / "outputs"

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.root), *args], text=True).strip()

    def commit(self):
        self.git("commit", "-qm", "Fixture", "--allow-empty")
        return self.git("rev-parse", "HEAD")

    def add(self, path):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("fixture\n", encoding="utf-8")
        self.git("add", "--", path)

    def classify(self, event, base="", head="", **env):
        self.output.unlink(missing_ok=True)
        run = run_job("changes", self.root, EVENT_NAME=event, BASE_SHA=base,
                      HEAD_SHA=head, GITHUB_OUTPUT=str(self.output), **env)
        self.assertEqual(run.returncode, 0, run.stderr)
        lines = self.output.read_text().splitlines()
        self.assertEqual(len(lines), len(FLAGS))
        outputs = dict(line.split("=", 1) for line in lines)
        self.assertEqual(set(outputs), FLAGS)
        self.assertLessEqual(set(outputs.values()), {"true", "false"})
        return {flag for flag, value in outputs.items() if value == "true"}

    def test_classifies_paths_from_the_base_and_head(self):
        cases = {
            "docs/CLI.md": {"docs_only"},
            "tests/test-output-schema.py": {"unit", "tests"},
            "src/imap.bend": {"unit", "core", "proofs"},
            "main.bend": {"unit", "core", "proofs"},
            "LAWS.bend": {"unit", "core", "formal", "proofs"},
            "PROOF.bend": {"unit", "core", "formal", "proofs"},
            "scripts/install-lean.sh": {"unit", "core", "proofs", "installer"},
            "scripts/install-rust.sh": {"unit", "core", "native", "proofs", "rust", "fuzz", "installer"},
            "native/mailbend-io/build.rs": {"unit", "native", "rust", "fuzz", "installer"},
            "src/helper-contract-version.bend": {"unit", "core", "native", "proofs", "rust", "fuzz", "installer"},
            "tests/formal/check-folder-status.py": {"unit", "tests", "formal", "proofs", "rust"},
            "tests/unit/folder-status.bend": {"unit", "tests", "formal", "proofs"},
            "tests/test-e2e.py": {"unit", "tests", "formal", "proofs"},
            "tests/fake_mail_server.py": {"unit", "tests", "installer"},
            "tests/gen-test-certs.sh": {"unit", "tests", "rust", "installer"},
            "tests/auth_refusal_cases.py": {"unit", "tests", "installer"},
            "tests/formal/check-install-swap.py": {"unit", "tests", "formal", "proofs", "installer"},
            "tools/check-claims.py": {"unit", "tests", "formal", "proofs"},
            "README.md": {"docs_only", "formal", "proofs"},
            "docs/WRITING-LAWS.md": {"docs_only", "formal", "proofs"},
            "docs/safety-claims.json": {"docs_only", "formal", "proofs"},
            "docs/law-summaries.json": {"docs_only", "formal", "proofs"},
            "docs/PROOF-COVERAGE.md": {"docs_only", "formal", "proofs"},
            "docs/INCIDENTS.md": set(),
            "examples/scheduled/folder-counts.sh": set(),
            ".github/CODEOWNERS": {"unit", "ci", "proofs", "rust", "fuzz", "installer"},
        }
        for path, expected in cases.items():
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                actual = self.classify("pull_request", self.base, self.commit())
                self.assertEqual(actual, expected)
                if path in ("docs/CLI.md", "tests/test-output-schema.py", "src/imap.bend"):
                    print(f"{path}: true flags {', '.join(sorted(actual))}", flush=True)

    def test_root_rust_configuration_enables_its_consumers(self):
        for path in ("Cargo.toml", "Cargo.lock", "rust-toolchain", "rust-toolchain.toml", ".cargo/config.toml"):
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                self.assertEqual(self.classify("pull_request", self.base, self.commit()),
                                 {"unit", "native", "rust", "fuzz", "installer"})
        for path in ("rustfmt.toml", ".rustfmt.toml", "clippy.toml", ".clippy.toml"):
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                self.assertEqual(self.classify("pull_request", self.base, self.commit()), {"rust"})

    def test_unknown_paths_enable_all_lanes_even_with_known_changes(self):
        for path in ("new-build-input", "new-build-input.md", "unclassified/config.toml"):
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add("docs/CLI.md")
                self.add(path)
                self.assertEqual(self.classify("pull_request", self.base, self.commit()), FLAGS - {"docs_only"})

    def test_ci_edits_and_other_events_enable_all_lanes(self):
        expected = FLAGS - {"docs_only"}
        for event in ("push", "workflow_dispatch", "schedule"):
            with self.subTest(event=event):
                self.assertEqual(self.classify(event), expected)
        for path in (".github/workflows/ci.yml", ".github/scripts/ci-lanes.py",
                     ".gitattributes", "tests/.gitattributes"):
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                self.assertEqual(self.classify("pull_request", self.base, self.commit()), expected)

    def test_deleting_claim_sources_still_runs_claim_mutations(self):
        for path in ("native/mailbend-attach/src/main.rs", "native/mailbend-tls/src/main.rs"):
            with self.subTest(path=path):
                self.git("reset", "--hard", self.base)
                self.add(path)
                base = self.commit()
                self.git("rm", "--", path)
                flags = self.classify("pull_request", base, self.commit())
                self.assertIn("proofs", flags)

    def test_rename_out_of_src_still_runs_proofs(self):
        self.add("src/example.bend")
        base = self.commit()
        (self.root / "docs").mkdir()
        self.git("mv", "src/example.bend", "docs/example.md")
        self.assertEqual(self.classify("pull_request", base, self.commit()), {"unit", "core", "proofs"})

    def test_compares_event_tips_even_when_they_have_diverged(self):
        self.add("src/base-only.bend")
        base = self.commit()
        self.git("reset", "--hard", self.base)
        self.add("docs/CLI.md")
        self.assertEqual(self.classify("pull_request", base, self.commit()), {"unit", "core", "proofs"})

    def test_invalid_diff_enables_all_lanes(self):
        for base in ("", "0" * 40, "HEAD"):
            with self.subTest(base=base):
                self.assertEqual(self.classify("pull_request", base, self.base), FLAGS - {"docs_only"})

    def test_classifier_error_enables_all_lanes(self):
        classifier = self.root / ".github/scripts/ci-lanes.py"
        classifier.parent.mkdir(parents=True)
        for failure in ("missing script", "partial output"):
            with self.subTest(failure=failure):
                if failure == "partial output":
                    classifier.write_text("print('rust=false')\nraise RuntimeError('classifier failed')\n")
                flags = self.classify("pull_request", self.base, self.base, GITHUB_WORKSPACE=str(self.root))
                self.assertEqual(flags, FLAGS - {"docs_only"})

    def test_malformed_classifier_output_enables_all_lanes(self):
        classifier = self.root / ".github/scripts/ci-lanes.py"
        classifier.parent.mkdir(parents=True)
        partial = "proofs=false\nrust=false\nfuzz=false\ninstaller=false\ndocs_only=true\n"
        complete = partial + "unit=false\ncore=false\nnative=false\nformal=false\ntests=false\nci=false\n"
        for defect, output in {
            "missing flags": partial,
            "truncated value": complete[:-3],
            "unknown flag": complete.replace("core=false", "unknown=false"),
            "duplicate flag": complete + "core=false\n",
            "invalid value": complete.replace("core=false", "core=maybe"),
        }.items():
            with self.subTest(defect=defect):
                classifier.write_text(f"print({output!r}, end='')\n", encoding="utf-8")
                flags = self.classify("pull_request", self.base, self.base, GITHUB_WORKSPACE=str(self.root))
                self.assertEqual(flags, FLAGS - {"docs_only"})


class Checks(unittest.TestCase):
    def assert_failures_cannot_be_masked(self, jobs):
        for name, job in jobs.items():
            self.assertNotIn("continue-on-error", job, f"CI job {name} sets continue-on-error")
        for name in ("checks", "changes"):
            for index, step in enumerate(jobs[name]["steps"], start=1):
                self.assertNotIn("continue-on-error", step,
                                 f"CI job {name} step {index} sets continue-on-error")

    def test_matrix_legs_publish_success_separately(self):
        jobs = workflow_jobs()
        for lane, legs in MATRIX_LEGS.items():
            with self.subTest(lane=lane):
                job = jobs[lane]
                self.assertFalse(job["strategy"]["fail-fast"])
                matrix = job["strategy"]["matrix"]["include"]
                self.assertCountEqual([entry["leg"] for entry in matrix], legs)
                self.assertEqual(set(job["outputs"]), set(legs))
                for leg in legs:
                    self.assertEqual(job["outputs"][leg],
                                     f"${{{{ matrix.leg == '{leg}' && steps.complete.outputs.passed || '' }}}}")
                final_step = job["steps"][-1]
                self.assertEqual(final_step["id"], "complete")
                self.assertNotIn("if", final_step)
                self.assertEqual(final_step["run"], 'echo "passed=true" >> "$GITHUB_OUTPUT"')

    def test_cli_shards_partition_the_unsharded_groups(self):
        runtime = workflow_jobs()["runtime"]
        step = next(step for step in runtime["steps"] if step.get("name") == "CLI end-to-end tests")
        self.assertEqual(step["if"], "matrix.leg == 'cli-1' || matrix.leg == 'cli-2'")
        command = step["run"].split()
        self.assertEqual(command, ["python3", "tests/test-e2e.py", "--shard", '"$CLI_SHARD"'])
        self.assertEqual(step["env"]["CLI_SHARD"], "${{ matrix.shard }}")
        shards = {entry["leg"]: entry["shard"] for entry in runtime["strategy"]["matrix"]["include"]
                  if "shard" in entry}
        self.assertEqual(shards, {"cli-1": "1/2", "cli-2": "2/2"})

        def groups(*args):
            return subprocess.check_output(
                [sys.executable, command[1], "--list-groups", *args], cwd=ROOT, text=True,
            ).splitlines()

        full = groups()
        self.assertEqual(len(full), len(set(full)))
        selected = [groups("--shard", shard) for shard in shards.values()]
        self.assertTrue(all(selected))
        self.assertCountEqual([group for shard in selected for group in shard], full)

    def test_unit_matrix_runs_both_shards(self):
        unit = workflow_jobs()["unit"]
        self.assertEqual(unit["needs"], "changes")
        self.assertEqual(unit["if"], "${{ needs.changes.outputs.unit == 'true' }}")
        self.assertCountEqual(unit["strategy"]["matrix"]["include"], [
            {"leg": "shard-1", "shard": "1/2"}, {"leg": "shard-2", "shard": "2/2"},
        ])
        step = next(step for step in unit["steps"] if step.get("name") == "Unit tests")
        self.assertNotIn("if", step)
        self.assertEqual(step["env"]["UNIT_SHARD"], "${{ matrix.shard }}")
        self.assertEqual(step["run"], 'sh tests/run-unit.sh --jobs 2 --shard "$UNIT_SHARD"')

    def test_mcp_soak_runs_immediately_after_the_build(self):
        steps = workflow_jobs()["runtime"]["steps"]
        build = next(i for i, step in enumerate(steps) if step.get("name") == "Build")
        soak = steps[build + 1]
        self.assertEqual(soak["if"], "matrix.leg == 'mcp'")
        self.assertEqual(soak["run"], "python3 tests/test-soak.py --profile short")

    def test_jobs_and_required_steps_cannot_mask_failures(self):
        self.assert_failures_cannot_be_masked(workflow_jobs())

    def test_failure_masking_contract_rejects_quoted_plain_and_flow_keys(self):
        cases = (
            ('checks:\n  "continue-on-error": true', "checks sets continue-on-error"),
            ("changes:\n  continue-on-error: true", "changes sets continue-on-error"),
            ("checks:\n  steps: [{run: exit 1, continue-on-error: true}]", "checks step 1 sets continue-on-error"),
            ("changes:\n  steps: [{run: exit 1, continue-on-error: true}]", "changes step 1 sets continue-on-error"),
        )
        for mutation, message in cases:
            with self.subTest(mutation=mutation):
                jobs = {"checks": {"steps": []}, "changes": {"steps": []}}
                jobs.update(yaml.safe_load(mutation))
                with self.assertRaisesRegex(AssertionError, message):
                    self.assert_failures_cannot_be_masked(jobs)

    def test_required_job_runs_even_when_dependencies_do_not_succeed(self):
        job = workflow_jobs()["checks"]
        self.assertEqual(job["if"], "${{ always() && !inputs.scale }}")
        self.assertCountEqual(job["needs"], LANES | {"changes"})
        for step in job["steps"]:
            self.assertNotIn("if", step)
        run_step = next(step for step in job["steps"] if "run" in step)
        self.assertEqual(run_step["env"]["CI_NEEDS"], "${{ toJSON(needs) }}")

    def results(self, enabled):
        flags = {flag: str(enabled).lower() for flag in FLAGS}
        flags["docs_only"] = str(not enabled).lower()
        needs = dict.fromkeys(LANES, {"result": "success" if enabled else "skipped"})
        if enabled:
            for lane, legs in MATRIX_LEGS.items():
                needs[lane] = {"result": "success", "outputs": dict.fromkeys(legs, "true")}
        needs["source-checks"] = {"result": "success"}
        needs["changes"] = {"result": "success", "outputs": flags}
        return needs

    def check(self, needs, ok, detail=""):
        run = run_job("checks", ROOT, CI_NEEDS=json.dumps(needs))
        self.assertEqual(run.returncode == 0, ok, run.stderr)
        if detail:
            self.assertIn(detail, run.stderr)

    def test_accepts_success_and_expected_skips(self):
        self.check(self.results(True), True)
        self.check(self.results(False), True)

    def test_matrix_success_without_every_leg_cannot_pass(self):
        for lane, legs in MATRIX_LEGS.items():
            for leg in legs:
                with self.subTest(lane=lane, leg=leg):
                    needs = self.results(True)
                    del needs[lane]["outputs"][leg]
                    self.check(needs, False, f"{lane} ({leg})")

    def test_rejects_failure_cancellation_and_wrongly_skipped_lanes(self):
        for lane in LANES | {"changes"}:
            for result in ("failure", "cancelled", "skipped"):
                with self.subTest(lane=lane, result=result):
                    needs = self.results(True)
                    needs[lane] = {**needs[lane], "result": result}
                    self.check(needs, False, lane)
        for lane in LANES - {"source-checks"}:
            for result in ("failure", "cancelled"):
                with self.subTest(lane=lane, disabled_result=result):
                    needs = self.results(False)
                    needs[lane] = {"result": result}
                    self.check(needs, False, lane)

    def test_missing_or_invalid_flag_cannot_authorize_a_skip(self):
        for flag in ("docs_only", "unit", "proofs", "installer", "rust", "fuzz"):
            with self.subTest(flag=flag):
                needs = self.results(False)
                outputs = needs["changes"]["outputs"]
                del outputs[flag]
                self.check(needs, False, f"invalid {flag} output")
                outputs[flag] = "maybe"
                self.check(needs, False, f"invalid {flag} output")

    def test_each_gate_uses_its_own_output(self):
        for flag, lanes in {
            "unit": ("unit",),
            "proofs": ("proofs", "mutations", "claim-mutations"),
            "installer": ("installer-transport",),
            "fuzz": ("fuzz",),
            "rust": ("rust",),
            "docs_only": ("runtime",),
        }.items():
            with self.subTest(flag=flag):
                needs = self.results(False)
                needs["changes"]["outputs"][flag] = "false" if flag == "docs_only" else "true"
                for lane in lanes:
                    needs[lane] = self.results(True)[lane]
                self.check(needs, True)
                for lane in lanes:
                    self.check({**needs, lane: {"result": "skipped"}}, False, lane)


if __name__ == "__main__":
    unittest.main()
