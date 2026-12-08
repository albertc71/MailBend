#!/usr/bin/env python3
"""Exercise workflow triggers, the CI classifier and the required check offline."""

import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/ci.yml"
MUTATION_LANES = {"mutations", "mutations-wire", "mutations-reply", "mutations-search-budgets"}
ALWAYS_LANES = {"source-checks", "source-probes"}
RUNTIME_ARTIFACT_LANES = {"runtime-generation", "mime-oracle"}
LANES = ALWAYS_LANES | {
    "unit", "proofs", "claim-mutations",
    "rust", "fuzz", "installer-transport", "stdio-fallback", "runtime",
} | MUTATION_LANES | RUNTIME_ARTIFACT_LANES
FLAGS = {
    "core", "native", "formal", "tests", "ci", "docs_only",
    "unit", "proofs", "rust", "fuzz", "installer",
}
MATRIX_LEGS = {
    "source-probes": ("otp-brief", "html", "images", "jev-eval"),
    "unit": ("shard-1", "shard-2", "shard-3", "shard-4"),
    "proofs": ("root", "tools", "tool-laws"),
    "stdio-fallback": ("cli-stdin", "bend-home"),
    "runtime": ("cli", "mcp", "support"),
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


class MutationLanes(unittest.TestCase):
    def test_isolated_lanes_cover_each_mutation_script_once(self):
        jobs = workflow_jobs()
        scripts = []
        for lane in sorted(MUTATION_LANES):
            with self.subTest(lane=lane):
                job = jobs[lane]
                self.assertEqual(job["needs"], "changes")
                self.assertEqual(job["if"], "${{ needs.changes.outputs.proofs == 'true' }}")
                self.assertEqual(job["runs-on"], "ubuntu-24.04")
                self.assertNotIn("strategy", job)
                group = job["env"]["MUTATION_SCRIPTS"].split()
                self.assertTrue(group)
                scripts.extend(group)
        self.assertCountEqual(scripts, [
            "check-policy", "check-plan-wire-mutations", "check-reply-marking",
            "check-search-contract-mutations", "check-response-image-budgets",
            "search-pagination-model", "check-folder-status",
        ])

    def test_runner_reports_failure_and_finishes_the_group(self):
        job = workflow_jobs()["mutations-search-budgets"]
        command = next(step["run"] for step in job["steps"]
                       if step.get("name") == "Run mutation checks serially")
        first, *rest = job["env"]["MUTATION_SCRIPTS"].split()
        self.assertTrue(rest)
        with tempfile.TemporaryDirectory() as directory:
            scripts = Path(directory) / "tests" / "formal"
            scripts.mkdir(parents=True)
            (scripts / f"{first}.py").write_text("print('first')\nraise SystemExit(7)\n",
                                                encoding="utf-8")
            for name in rest:
                (scripts / f"{name}.py").write_text(f"print({name!r})\n", encoding="utf-8")
            result = subprocess.run(
                ["bash", "-e", "-c", command],
                cwd=directory, env={**os.environ, **job["env"]},
                text=True, capture_output=True, timeout=30,
            )
        self.assertEqual(result.returncode, 1, result.stderr)
        expected = [f"::group::{first}", "first", "::endgroup::"]
        for name in rest:
            expected += [f"::group::{name}", name, "::endgroup::"]
        self.assertEqual(result.stdout.splitlines(), expected)


class RuntimeGenerationLanes(unittest.TestCase):
    def test_single_clean_producer_feeds_all_three_runtime_suites(self):
        jobs = workflow_jobs()
        producer, runtime = jobs["runtime-generation"], jobs["runtime"]
        self.assertEqual(producer["needs"], "changes")
        self.assertEqual(producer["if"], "${{ needs.changes.outputs.docs_only == 'false' }}")
        self.assertEqual(producer["runs-on"], "ubuntu-24.04")
        self.assertIn({"name": "Clean managed install", "run": "scripts/install.sh"}, producer["steps"])
        self.assertIn(
            {"name": "Installed native ELF hardening", "run": "python3 scripts/check-native-hardening.py"},
            producer["steps"],
        )

        oracle = jobs["mime-oracle"]
        self.assertEqual(oracle["needs"], "changes")
        self.assertEqual(oracle["if"], producer["if"])
        self.assertEqual(oracle["outputs"], {"artifact-id": "${{ steps.upload.outputs.artifact-id }}",
                                             "sha256": "${{ steps.build.outputs.sha256 }}"})
        build = next(step for step in oracle["steps"] if step.get("id") == "build")
        self.assertIn('python3 tests/mime_oracle.py build "$oracle"', build["run"])
        self.assertIn('sha256sum "$oracle"', build["run"])

        self.assertEqual(runtime["needs"], ["changes", "runtime-generation", "mime-oracle"])
        self.assertEqual(runtime["if"], producer["if"])
        self.assertEqual(runtime["runs-on"], "ubuntu-24.04")
        self.assertEqual(runtime["strategy"]["matrix"]["include"],
                         [{"leg": "cli"}, {"leg": "mcp"}, {"leg": "support"}])
        self.assertFalse(any(step.get("run") == "scripts/install.sh" for step in runtime["steps"]))

        for job in (producer, oracle, runtime):
            self.assertNotIn("permissions", job)
            self.assertFalse(any(step.get("uses", "").startswith("actions/cache@")
                                 for step in job["steps"]))

        downloads = [(name, step) for name, job in jobs.items() for step in job["steps"]
                     if step.get("uses", "").startswith("actions/download-artifact@")]
        self.assertEqual([name for name, _ in downloads], ["runtime", "runtime"])
        for (_, download), source in zip(downloads, ("runtime-generation", "mime-oracle")):
            with self.subTest(download=source):
                self.assertNotIn("if", download)
                self.assertRegex(download["uses"], r"^actions/download-artifact@[0-9a-f]{40}$")
                self.assertEqual(download["with"]["artifact-ids"],
                                 "${{ needs.%s.outputs.artifact-id }}" % source)
                self.assertEqual(download["with"]["digest-mismatch"], "error")
                self.assertTrue(download["with"]["skip-decompress"])
                self.assertFalse({"name", "pattern", "github-token", "run-id", "repository"}
                                 & download["with"].keys())

        for job in (producer, oracle):
            upload = next(step for step in job["steps"] if step.get("id") == "upload")
            self.assertRegex(upload["uses"], r"^actions/upload-artifact@[0-9a-f]{40}$")
            self.assertEqual(upload["with"]["if-no-files-found"], "error")
            self.assertFalse(upload["with"]["archive"])
            self.assertEqual(upload["with"]["retention-days"], 1)
            self.assertIn("github.run_attempt", upload["with"]["path"])

    def test_missing_or_invalid_identity_stops_before_download(self):
        steps = workflow_jobs()["runtime"]["steps"]
        for gate_name, download_name in (
                ("Require producer artifact identity", "Download only the producer artifact"),
                ("Require MIME oracle artifact identity", "Download only the MIME oracle artifact")):
            gate = next(step for step in steps if step.get("name") == gate_name)
            self.assertNotIn("if", gate)
            self.assertEqual(steps[steps.index(gate) + 1]["name"], download_name)
            for artifact_id, digest, expected in (("17", "a" * 64, 0), ("", "a" * 64, 1),
                                                  ("17,18", "a" * 64, 1), ("17", "", 1),
                                                  ("17", "z" * 64, 1)):
                with self.subTest(gate=gate_name, artifact_id=artifact_id, digest=digest):
                    run = subprocess.run(["bash", "-eo", "pipefail", "-c", gate["run"]],
                                         env={**os.environ, "ARTIFACT_ID": artifact_id,
                                              "ARTIFACT_SHA256": digest}, capture_output=True)
                    self.assertEqual(run.returncode, expected)
                    self.assertEqual(run.stdout + run.stderr, b"")

    def test_runtime_legs_reuse_the_verified_oracle_before_any_test(self):
        steps = workflow_jobs()["runtime"]["steps"]
        names = [step.get("name") for step in steps]
        verify = steps[names.index("Verify the MIME oracle before use")]
        self.assertNotIn("if", verify)
        self.assertEqual(verify["env"], {"ORACLE_SHA256": "${{ needs.mime-oracle.outputs.sha256 }}"})
        self.assertIn('echo "MAILBEND_MIME_ORACLE_BIN=$oracle" >> "$GITHUB_ENV"', verify["run"])
        self.assertIn('echo "MAILBEND_MIME_ORACLE_SHA256=$ORACLE_SHA256" >> "$GITHUB_ENV"', verify["run"])
        self.assertIn("mime_oracle.bend_executable()", verify["run"])
        oracle_users = ("MIME and internationalisation corpus", "CLI end-to-end tests",
                        "Structured MCP tool scenarios")
        for name in oracle_users:
            with self.subTest(step=name):
                self.assertLess(names.index("Verify the MIME oracle before use"), names.index(name))

    def test_mcp_soak_runs_first_after_the_restored_generation(self):
        steps = workflow_jobs()["runtime"]["steps"]
        restore = next(i for i, step in enumerate(steps)
                       if step.get("name") == "Verify and restore managed generation")
        soak = steps[restore + 1]
        self.assertEqual(soak["name"], "Short synthetic MCP soak")
        self.assertEqual(soak["if"], "matrix.leg == 'mcp'")
        self.assertEqual(soak["run"], "python3 tests/test-soak.py --profile short")


class ProofLanes(unittest.TestCase):
    def test_proofs_matrix_separates_root_tool_source_and_tool_laws(self):
        job = workflow_jobs()["proofs"]
        self.assertEqual(job["needs"], "changes")
        self.assertEqual(job["if"], "${{ needs.changes.outputs.proofs == 'true' }}")
        self.assertEqual(job["runs-on"], "ubuntu-24.04")
        self.assertEqual(job["timeout-minutes"], "${{ matrix.timeout }}")
        self.assertEqual(job["strategy"]["matrix"]["include"], [
            {"leg": "root", "name": "proofs", "source": "PROOF.bend", "mode": "direct", "timeout": 40},
            {"leg": "tools", "name": "proofs (tool source)", "source": "src/tools.bend",
             "mode": "split", "timeout": 60},
            {"leg": "tool-laws", "name": "proofs (tool laws)", "source": "tests/formal/tool-laws.bend",
             "mode": "split", "timeout": 60},
        ])
        verdict_step = next(
            step for step in job["steps"]
            if step.get("name") == "Safety proofs, rechecked by the proven kernel"
        )
        self.assertEqual(verdict_step["env"]["PROOF_SOURCE"], "${{ matrix.source }}")
        self.assertEqual(verdict_step["env"]["PROOF_MODE"], "${{ matrix.mode }}")
        self.assertEqual(verdict_step["env"]["BUN_JSC_forceRAMSize"], "4294967296")
        self.assertEqual(verdict_step["env"]["BUN_JSC_largeHeapGrowthFactor"], "1.08")
        self.assertIn('bend "$PROOF_SOURCE" --verdict', verdict_step["run"])
        self.assertIn("export BUN_JSC_forceRAMSize=8589934592", verdict_step["run"])
        self.assertIn('python3 -u .github/scripts/verdict-split.py "$PROOF_SOURCE"', verdict_step["run"])
        self.assertNotIn("continue-on-error", verdict_step)


def check_time_limits(jobs):
    """Map each check name GitHub shows for ordinary CI to its timeout-minutes."""
    limits = {}
    for job_id, job in jobs.items():
        if job.get("if") == "inputs.scale":
            continue
        matrix = dict(job.get("strategy", {}).get("matrix", {}))
        entries = matrix.pop("include", None)
        if entries is None:
            if len(matrix) > 1:
                raise AssertionError(f"CI job {job_id} has a matrix this reader cannot expand")
            entries = [{key: value} for key, values in matrix.items() for value in values] or [{}]
        elif matrix:
            raise AssertionError(f"CI job {job_id} mixes include with other matrix keys")
        for entry in entries:
            name, timeout = job.get("name", job_id), job["timeout-minutes"]
            for key, value in entry.items():
                placeholder = "${{ matrix.%s }}" % key
                name = name.replace(placeholder, str(value))
                if timeout == placeholder:
                    timeout = value
            limits[name] = timeout
    return limits


class TimeLimits(unittest.TestCase):
    # Fastest duration of each check (minutes:seconds) over eight CI runs with
    # every lane enabled, 4 to 7 December 2026: main runs 47395794954,
    # 47666276752, 47715738046 and 47840881938, and pull request runs
    # 47647488273, 47687527332, 47760908676 and 47785863356. Checks whose work
    # was split or moved on 8 December 2026 (source-checks, source-probes,
    # Unit tests, mutations-wire, mutations-reply, mime-oracle, stdio-fallback
    # and the runtime legs) and mutations-search-budgets come from pull request
    # run 47951107361. In those runs the same work took up to 1.7 times as long
    # on slower hosted runners, and a lane cancelled at its limit fails the
    # required check.
    FASTEST = {
        "changes": "0:04",
        "source-checks": "3:23",
        "source-probes (otp-brief)": "3:22",
        "source-probes (html)": "2:47",
        "source-probes (images)": "4:33",
        "source-probes (jev-eval)": "6:15",
        "Unit tests (1/4)": "17:26",
        "Unit tests (2/4)": "12:44",
        "Unit tests (3/4)": "12:55",
        "Unit tests (4/4)": "15:45",
        "proofs": "11:47",
        "proofs (tool source)": "14:27",
        "proofs (tool laws)": "15:55",
        "mutations": "14:14",
        "mutations-wire": "11:11",
        "mutations-reply": "18:54",
        "mutations-search-budgets": "10:06",
        "claim-mutations": "7:23",
        "installer-transport": "4:54",
        "runtime-generation": "39:29",
        "mime-oracle": "3:54",
        "stdio-fallback (bend-home)": "5:25",
        "stdio-fallback (cli-stdin)": "5:40",
        "runtime (cli)": "8:38",
        "runtime (mcp)": "4:58",
        "runtime (support)": "4:37",
        "rust": "0:49",
        "fuzz": "7:34",
        "checks": "0:03",
    }

    def test_each_check_allows_twice_its_fastest_measured_run(self):
        limits = check_time_limits(workflow_jobs())
        self.assertLessEqual(self.FASTEST.keys(), limits.keys())
        for name, fastest in self.FASTEST.items():
            with self.subTest(check=name):
                minutes, seconds = map(int, fastest.split(":"))
                self.assertIsInstance(limits[name], int)
                self.assertGreaterEqual(limits[name] * 60, 2 * (minutes * 60 + seconds))


class Checks(unittest.TestCase):
    def assert_failures_cannot_be_masked(self, jobs):
        for name, job in jobs.items():
            self.assertNotIn("continue-on-error", job, f"CI job {name} sets continue-on-error")
        protected = ({"checks", "changes", "unit", "proofs", "source-probes", "stdio-fallback", "runtime"}
                     | MUTATION_LANES | RUNTIME_ARTIFACT_LANES)
        for name in protected & jobs.keys():
            for index, step in enumerate(jobs[name]["steps"], start=1):
                self.assertNotIn("continue-on-error", step,
                                 f"CI job {name} step {index} sets continue-on-error")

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

    def test_unit_inventory_is_sharded_across_independent_runners(self):
        job = workflow_jobs()["unit"]
        self.assertEqual(job["needs"], "changes")
        self.assertEqual(job["if"], "${{ needs.changes.outputs.unit == 'true' }}")
        self.assertFalse(job["strategy"]["fail-fast"])
        self.assertEqual(job["strategy"]["matrix"]["include"], [
            {"leg": f"shard-{index}", "shard": f"{index}/4"} for index in range(1, 5)])
        step = next(step for step in job["steps"]
                    if step.get("name") == "Run the assigned unit files serially")
        self.assertEqual(step["env"], {"UNIT_SHARD": "${{ matrix.shard }}",
                                       "BUN_JSC_forceRAMSize": "8589934592",
                                       "BUN_JSC_largeHeapGrowthFactor": "1.08"})
        self.assertEqual(step["run"], 'sh tests/run-unit.sh --balanced-shard "$UNIT_SHARD"')

    def test_unit_durations_list_exactly_the_unit_files(self):
        # A stale table would misplace files; an unlisted file weighs the median.
        durations = json.loads((ROOT / "tests/unit-durations.json").read_text(encoding="utf-8"))
        inventory = {path.relative_to(ROOT).as_posix() for path in (ROOT / "tests/unit").glob("*.bend")
                     if not path.name.startswith(".")}
        self.assertEqual(set(durations), inventory)

    def test_runtime_support_stdio_step_caps_jsc_heap_without_loosening_limits(self):
        job = workflow_jobs()["runtime"]
        self.assertEqual(job["runs-on"], "ubuntu-24.04")
        self.assertIn({"leg": "support"}, job["strategy"]["matrix"]["include"])
        step = next(
            s for s in job["steps"]
            if s.get("name") == "MCP inherited-descriptor and lifecycle tests"
        )
        self.assertEqual(step["if"], "matrix.leg == 'support'")
        self.assertEqual(step["run"], "python3 tests/test-stdio.py")
        self.assertEqual(step["env"], {
            "BUN_JSC_forceRAMSize": "4294967296",
            "BUN_JSC_largeHeapGrowthFactor": "1.08",
        })
        self.assertNotIn("continue-on-error", step)

    def test_interpreter_fallbacks_run_without_the_runtime_generation(self):
        job = workflow_jobs()["stdio-fallback"]
        self.assertEqual(job["needs"], "changes")
        self.assertEqual(job["if"], "${{ needs.changes.outputs.docs_only == 'false' }}")
        self.assertEqual(job["strategy"]["matrix"]["include"], [
            {"leg": "cli-stdin", "test": "test_cli_stdin_interpreter_fallback"},
            {"leg": "bend-home", "test": "test_bend_home_fallback_without_path_entry"},
        ])
        step = next(s for s in job["steps"] if s.get("name") == "Interpreter fallback test")
        self.assertEqual(step["env"], {"FALLBACK_TEST": "${{ matrix.test }}",
                                       "BUN_JSC_forceRAMSize": "8589934592",
                                       "BUN_JSC_largeHeapGrowthFactor": "1.08"})
        self.assertEqual(step["run"], 'python3 tests/test-stdio-fallback.py -v "FallbackTests.$FALLBACK_TEST"')
        fallback = (ROOT / "tests/test-stdio-fallback.py").read_text(encoding="utf-8")
        self.assertIn("INTERPRETER_STARTUP = 540", fallback)
        for entry in job["strategy"]["matrix"]["include"]:
            with self.subTest(test=entry["test"]):
                self.assertIn(f"    def {entry['test']}(self):", fallback)
                stdio = (ROOT / "tests/test-stdio.py").read_text(encoding="utf-8")
                self.assertNotIn(f"def {entry['test']}(", stdio)

    def test_matrix_legs_publish_success_separately(self):
        jobs = workflow_jobs()
        for lane, legs in MATRIX_LEGS.items():
            with self.subTest(lane=lane):
                job = jobs[lane]
                self.assertFalse(job["strategy"]["fail-fast"])
                self.assertCountEqual([entry["leg"] for entry in job["strategy"]["matrix"]["include"]], legs)
                self.assertEqual(set(job["outputs"]), set(legs))
                for leg in legs:
                    self.assertEqual(job["outputs"][leg],
                                     f"${{{{ matrix.leg == '{leg}' && steps.complete.outputs.passed || '' }}}}")
                final_step = job["steps"][-1]
                self.assertEqual(final_step["id"], "complete")
                self.assertNotIn("if", final_step)
                self.assertEqual(final_step["run"], 'echo "passed=true" >> "$GITHUB_OUTPUT"')

    def test_e2e_workers_partition_the_scenario_groups(self):
        """Spreading the end-to-end groups over workers must neither drop nor repeat one."""
        steps = workflow_jobs()["runtime"]["steps"]
        commands = {step["name"]: step["run"] for step in steps
                    if step.get("name") in ("CLI end-to-end tests", "Structured MCP tool scenarios")}
        self.assertEqual(commands, {
            "CLI end-to-end tests": "python3 tests/test-e2e.py --workers 4",
            "Structured MCP tool scenarios":
                "MAILBEND_TEST_MCP=1 python3 tests/test-e2e.py --tool-scenarios-only --workers 4",
        })

        def workers(count):
            return json.loads(subprocess.check_output(
                [sys.executable, "tests/test-e2e.py", "--list-workers", "--workers", str(count)],
                cwd=ROOT, text=True))

        single = workers(1)
        for transport in ("cli", "mcp"):
            full = single[transport][0]
            self.assertEqual(len(full), len(set(full)))
            selected = workers(4)[transport]
            with self.subTest(transport=transport):
                self.assertEqual(len(selected), 4)
                self.assertTrue(all(selected))
                self.assertCountEqual([group for worker in selected for group in worker], full)
                for worker in selected:
                    self.assertEqual(worker, [group for group in full if group in worker])

    def results(self, enabled):
        flags = {flag: str(enabled).lower() for flag in FLAGS}
        flags["docs_only"] = str(not enabled).lower()
        needs = dict.fromkeys(LANES, {"result": "success" if enabled else "skipped"})
        for lane in ALWAYS_LANES:
            needs[lane] = {"result": "success"}
        for lane, legs in MATRIX_LEGS.items():
            if enabled or lane in ALWAYS_LANES:
                needs[lane] = {"result": "success", "outputs": dict.fromkeys(legs, "true")}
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

    def test_rejects_failure_cancellation_and_wrongly_skipped_lanes(self):
        for lane in LANES | {"changes"}:
            for result in ("failure", "cancelled", "skipped"):
                with self.subTest(lane=lane, result=result):
                    needs = self.results(True)
                    needs[lane] = {**needs[lane], "result": result}
                    self.check(needs, False, lane)
        for lane in LANES - ALWAYS_LANES:
            for result in ("failure", "cancelled"):
                with self.subTest(lane=lane, disabled_result=result):
                    needs = self.results(False)
                    needs[lane] = {"result": result}
                    self.check(needs, False, lane)

    def test_matrix_success_without_every_leg_cannot_pass(self):
        for lane, legs in MATRIX_LEGS.items():
            for leg in legs:
                for output in (None, "", "false"):
                    with self.subTest(lane=lane, leg=leg, output=output):
                        needs = self.results(True)
                        if output is None:
                            del needs[lane]["outputs"][leg]
                        else:
                            needs[lane]["outputs"][leg] = output
                        self.check(needs, False, f"{lane} ({leg}): missing successful completion")

    def test_missing_required_result_cannot_pass(self):
        for lane in sorted(MUTATION_LANES | RUNTIME_ARTIFACT_LANES):
            for enabled in (True, False):
                with self.subTest(lane=lane, enabled=enabled):
                    needs = self.results(enabled)
                    del needs[lane]
                    self.check(needs, False, f"{lane}: missing result")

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
            "proofs": {"proofs", "claim-mutations"} | MUTATION_LANES,
            "installer": ("installer-transport",),
            "fuzz": ("fuzz",),
            "rust": ("rust",),
            "docs_only": {"runtime", "stdio-fallback"} | RUNTIME_ARTIFACT_LANES,
        }.items():
            with self.subTest(flag=flag):
                needs = self.results(False)
                needs["changes"]["outputs"][flag] = "false" if flag == "docs_only" else "true"
                for lane in lanes:
                    needs[lane] = self.results(True)[lane]
                self.check(needs, True)
                for lane in lanes:
                    self.check({**needs, lane: {"result": "skipped"}}, False, lane)


class OtpResponseProbe(unittest.TestCase):
    PROBE_SCRIPT = ROOT / ".github/scripts/otp-response-probe.py"

    @classmethod
    def load_probe(cls):
        spec = importlib.util.spec_from_file_location("otp_response_probe", cls.PROBE_SCRIPT)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def setUp(self):
        self.probe = self.load_probe()
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        self.temp_root = self.root / "tmp"
        self.temp_root.mkdir()
        self.trace = self.root / "trace"
        self.clock_file = self.root / "clock"
        self.clock_file.write_text("0.0\n", encoding="ascii")

    def write_script(self, name, body):
        path = self.bin_dir / name
        path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
        path.chmod(0o755)
        return path

    def fake_clock(self):
        return float(self.clock_file.read_text(encoding="ascii").strip())

    def make_fake_time(self, bend_rss="5828228", clang_rss="599288"):
        return self.write_script(
            "fake-time",
            f"""[ "$1" = "-f" ] && [ "$2" = "%M" ] && [ "$3" = "-o" ] || exit 99
peak=$4
shift 4
"$@"
rc=$?
case "$peak" in
  *bend.rss) val={bend_rss!r} ;;
  *clang.rss) val={clang_rss!r} ;;
  *) exit 98 ;;
esac
if [ "$val" != "__MISSING__" ]; then
  printf '%s\\n' "$val" > "$peak"
fi
exit "$rc"
""",
        )

    def make_fake_bend(self, *, exit_code=0, c_content="/* generated C */\n",
                       create_output=True, clock_after=None, sleep_seconds=None):
        lines = [
            '[ "$#" -eq 3 ] && [ "$1" = "tests/otp-response-cost.bend" ] && [ "$2" = "-o" ] || exit 91',
            'case "$3" in *.c) ;; *) exit 92 ;; esac',
            f'printf "bend\\n" >> {shlex.quote(str(self.trace))}',
        ]
        if sleep_seconds is not None:
            lines.append(f"sleep {sleep_seconds}")
        if clock_after is not None:
            lines.append(f'printf "%s\\n" {shlex.quote(str(clock_after))} > {shlex.quote(str(self.clock_file))}')
        if create_output:
            lines.append(f'printf "%s" {shlex.quote(c_content)} > "$3"')
        lines.append(f"exit {exit_code}")
        return self.write_script("bend", "\n".join(lines) + "\n")

    def make_fake_clang(self, *, exit_code=0, probe_stdout="masked default-size response\n",
                        probe_exit=0, probe_sleep=None, create_output=True,
                        executable=True, clock_after=None, sleep_seconds=None):
        probe_lines = [f'printf "probe\\n" >> {shlex.quote(str(self.trace))}']
        if probe_sleep is not None:
            probe_lines.append(f"sleep {probe_sleep}")
        probe_lines.append(f'printf "%s" {shlex.quote(probe_stdout)}')
        probe_lines.append(f"exit {probe_exit}")
        probe_body = "#!/bin/sh\n" + "\n".join(probe_lines) + "\n"
        lines = [
            '[ "$#" -eq 7 ] && [ "$1" = "-std=c11" ] && [ "$2" = "-O3" ] '
            '&& [ "$4" = "-lpthread" ] && [ "$5" = "-lm" ] && [ "$6" = "-o" ] || exit 93',
            '[ -s "$3" ] || exit 94',
            f'printf "clang\\n" >> {shlex.quote(str(self.trace))}',
        ]
        if sleep_seconds is not None:
            lines.append(f"sleep {sleep_seconds}")
        if clock_after is not None:
            lines.append(f'printf "%s\\n" {shlex.quote(str(clock_after))} > {shlex.quote(str(self.clock_file))}')
        if create_output:
            lines.append(f'cat <<\'__PROBE_EOF__\' > "$7"\n{probe_body}__PROBE_EOF__')
            if executable:
                lines.append('chmod 755 "$7"')
            else:
                lines.append('chmod 644 "$7"')
        lines.append(f"exit {exit_code}")
        return self.write_script("clang", "\n".join(lines) + "\n")

    def recorded_trace(self):
        return self.trace.read_text(encoding="ascii").splitlines() if self.trace.exists() else []

    def assert_temp_cleaned(self):
        self.assertEqual(list(self.temp_root.iterdir()), [])

    def test_workflow_step_preserves_env_and_split_probe_contract(self):
        step = next(
            s for s in workflow_jobs()["source-probes"]["steps"]
            if s.get("name") == "Compiled default-size OTP response cost"
        )
        self.assertNotIn("continue-on-error", step)
        self.assertEqual(step["env"], {
            "BUN_JSC_forceRAMSize": "4294967296",
            "BUN_JSC_largeHeapGrowthFactor": "1.08",
        })
        self.assertEqual(step["run"].strip(), "python3 .github/scripts/otp-response-probe.py")
        self.assertEqual(self.probe.FIXTURE, Path("tests/otp-response-cost.bend"))
        self.assertEqual(self.probe.MAX_RSS_KIB, 8_388_608)
        self.assertEqual(self.probe.COMPILE_BUDGET_SECONDS, 120.0)
        self.assertEqual(self.probe.RUN_TIMEOUT_SECONDS, 5.0)
        self.assertEqual(self.probe.EXPECTED_OUTPUT, b"masked default-size response")
        self.assertEqual(self.probe.CLANG_FLAGS, ("-std=c11", "-O3"))
        self.assertEqual(self.probe.CLANG_LIBS, ("-lpthread", "-lm"))
        self.assertEqual(self.probe.TIME_BIN, "/usr/bin/time")
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            self.assertEqual(self.probe.main(["--max-rss", "99999999"]), 2)
        self.assertIn("takes no arguments", err.getvalue())

    def test_workflow_step_runs_split_probe_and_cleans_tempdir(self):
        step = next(
            s for s in workflow_jobs()["source-probes"]["steps"]
            if s.get("name") == "Compiled default-size OTP response cost"
        )
        self.make_fake_bend()
        self.make_fake_clang()
        env = {
            **os.environ,
            **step["env"],
            "PATH": os.pathsep.join((str(self.bin_dir), os.environ.get("PATH", os.defpath))),
            "TMPDIR": str(self.temp_root),
        }
        result = subprocess.run(
            ["bash", "-e", "-c", step["run"]],
            cwd=ROOT, env=env, text=True, capture_output=True, timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.recorded_trace(), ["bend", "clang", "probe"])
        self.assertIn("OTP response probe Bend C emission:", result.stdout)
        self.assertIn("OTP response probe Clang compile:", result.stdout)
        self.assertIn("OTP response probe masking assertion passed", result.stdout)
        self.assert_temp_cleaned()

    def test_bend_failure_and_bad_output_fail_closed_before_clang(self):
        cases = (
            ("non-zero exit", {"exit_code": 7}, "Bend C emission failed with exit code 7"),
            ("missing C file", {"create_output": False}, "not created as a regular file"),
            ("empty C file", {"c_content": ""}, "is empty"),
        )
        for label, bend_kwargs, pattern in cases:
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                bend = self.make_fake_bend(**bend_kwargs)
                clang = self.make_fake_clang()
                time_bin = self.make_fake_time()
                with self.assertRaisesRegex(self.probe.ProbeError, pattern):
                    self.probe.run_probe(
                        bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
                        temp_root=self.temp_root, log=lambda _msg: None,
                    )
                self.assertEqual(self.recorded_trace(), ["bend"])
                self.assert_temp_cleaned()

    def test_bend_rss_cap_and_invalid_rss_fail_closed_before_clang(self):
        bend = self.make_fake_bend()
        clang = self.make_fake_clang()
        for label, rss, pattern in (
            ("over cap", "8388609", r"Bend C emission peak RSS 8388609 KiB exceeded 8388608 KiB cap"),
            ("missing rss", "__MISSING__", r"missing peak RSS file"),
            ("empty rss", "", r"invalid peak RSS value"),
            ("non-numeric rss", "NaN", r"invalid peak RSS value"),
        ):
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                time_bin = self.make_fake_time(bend_rss=rss)
                with self.assertRaisesRegex(self.probe.ProbeError, pattern):
                    self.probe.run_probe(
                        bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
                        temp_root=self.temp_root, log=lambda _msg: None,
                    )
                self.assertEqual(self.recorded_trace(), ["bend"])
                self.assert_temp_cleaned()

        self.trace.unlink(missing_ok=True)
        time_bin = self.make_fake_time(bend_rss="8388608", clang_rss="599288")
        metrics = self.probe.run_probe(
            bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
            temp_root=self.temp_root, log=lambda _msg: None,
        )
        self.assertEqual(metrics["bend_rss_kib"], 8_388_608)
        self.assertEqual(self.recorded_trace(), ["bend", "clang", "probe"])
        self.assert_temp_cleaned()

    def test_clang_failure_and_rss_cap_fail_closed_before_probe(self):
        bend = self.make_fake_bend()
        cases = (
            ("non-zero exit", {"exit_code": 1}, "599288", r"Clang compilation failed with exit code 1"),
            ("missing binary", {"create_output": False}, "599288", r"not created as a regular file"),
            ("non-executable binary", {"executable": False}, "599288", r"not executable"),
            ("over cap", {}, "8388609", r"Clang compilation peak RSS 8388609 KiB exceeded 8388608 KiB cap"),
            ("missing rss", {}, "__MISSING__", r"missing peak RSS file"),
            ("non-numeric rss", {}, "bogus", r"invalid peak RSS value"),
        )
        for label, clang_kwargs, clang_rss, pattern in cases:
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                clang = self.make_fake_clang(**clang_kwargs)
                time_bin = self.make_fake_time(bend_rss="5828228", clang_rss=clang_rss)
                with self.assertRaisesRegex(self.probe.ProbeError, pattern):
                    self.probe.run_probe(
                        bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
                        temp_root=self.temp_root, log=lambda _msg: None,
                    )
                self.assertEqual(self.recorded_trace(), ["bend", "clang"])
                self.assert_temp_cleaned()

        self.trace.unlink(missing_ok=True)
        clang = self.make_fake_clang()
        time_bin = self.make_fake_time(bend_rss="5828228", clang_rss="8388608")
        metrics = self.probe.run_probe(
            bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
            temp_root=self.temp_root, log=lambda _msg: None,
        )
        self.assertEqual(metrics["clang_rss_kib"], 8_388_608)
        self.assertEqual(self.recorded_trace(), ["bend", "clang", "probe"])
        self.assert_temp_cleaned()

    def test_combined_compile_budget_and_step_timeouts_fail_closed(self):
        time_bin = self.make_fake_time()
        for label, bend_t, clang_t, expected_trace, pattern in (
            ("bend exhausts exact budget", "120.0", "120.0", ["bend"], r"Combined compile budget exceeded"),
            ("bend exceeds budget", "120.01", "120.01", ["bend"], r"Combined compile budget exceeded"),
            ("combined exceeds budget", "70.0", "120.01", ["bend", "clang"], r"Combined compile time 120\.01s exceeded 120\.00s"),
        ):
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                self.clock_file.write_text("0.0\n", encoding="ascii")
                bend = self.make_fake_bend(clock_after=bend_t)
                clang = self.make_fake_clang(clock_after=clang_t)
                with self.assertRaisesRegex(self.probe.ProbeError, pattern):
                    self.probe.run_probe(
                        bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
                        clock=self.fake_clock, temp_root=self.temp_root, log=lambda _msg: None,
                    )
                self.assertEqual(self.recorded_trace(), expected_trace)
                self.assert_temp_cleaned()

        self.trace.unlink(missing_ok=True)
        self.clock_file.write_text("0.0\n", encoding="ascii")
        bend = self.make_fake_bend(clock_after="70.0")
        clang = self.make_fake_clang(clock_after="120.0")
        metrics = self.probe.run_probe(
            bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
            clock=self.fake_clock, temp_root=self.temp_root, log=lambda _msg: None,
        )
        self.assertAlmostEqual(metrics["compile_elapsed"], 120.0)
        self.assertEqual(self.recorded_trace(), ["bend", "clang", "probe"])
        self.assert_temp_cleaned()

        # Real process timeout enforcement for each compile stage.
        self.trace.unlink(missing_ok=True)
        slow_bend = self.make_fake_bend(sleep_seconds=10)
        fast_clang = self.make_fake_clang()
        with self.assertRaisesRegex(self.probe.ProbeError, r"Bend C emission timed out"):
            self.probe.run_probe(
                compile_budget_seconds=0.35,
                bend_bin=str(slow_bend), clang_bin=str(fast_clang), time_bin=str(time_bin),
                temp_root=self.temp_root, log=lambda _msg: None,
            )
        self.assertEqual(self.recorded_trace(), ["bend"])
        self.assert_temp_cleaned()

        self.trace.unlink(missing_ok=True)
        fast_bend = self.make_fake_bend()
        slow_clang = self.make_fake_clang(sleep_seconds=10)
        with self.assertRaisesRegex(self.probe.ProbeError, r"Clang compilation timed out"):
            self.probe.run_probe(
                compile_budget_seconds=0.35,
                bend_bin=str(fast_bend), clang_bin=str(slow_clang), time_bin=str(time_bin),
                temp_root=self.temp_root, log=lambda _msg: None,
            )
        self.assertEqual(self.recorded_trace(), ["bend", "clang"])
        self.assert_temp_cleaned()

    def test_masking_assertion_failure_and_timeout_fail_closed_without_leaking_output(self):
        bend = self.make_fake_bend()
        time_bin = self.make_fake_time()
        logs = []
        clang = self.make_fake_clang(probe_stdout="verification code: 482603\n")
        with self.assertRaisesRegex(self.probe.ProbeError, r"masking assertion failed") as ctx:
            self.probe.run_probe(
                bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
                temp_root=self.temp_root, log=logs.append,
            )
        self.assertNotIn("482603", str(ctx.exception))
        self.assertNotIn("482603", "\n".join(logs))
        self.assert_temp_cleaned()

        for label, clang_kwargs, pattern, run_timeout in (
            ("extra trailing newline", {"probe_stdout": "masked default-size response\n\n"},
             r"masking assertion failed", 5.0),
            ("non-zero probe exit", {"probe_exit": 2},
             r"OTP response probe exited with code 2", 5.0),
            ("probe timeout", {"probe_sleep": 10},
             r"OTP response probe timed out", 0.3),
        ):
            with self.subTest(case=label):
                self.trace.unlink(missing_ok=True)
                clang = self.make_fake_clang(**clang_kwargs)
                with self.assertRaisesRegex(self.probe.ProbeError, pattern):
                    self.probe.run_probe(
                        run_timeout_seconds=run_timeout,
                        bend_bin=str(bend), clang_bin=str(clang), time_bin=str(time_bin),
                        temp_root=self.temp_root, log=lambda _msg: None,
                    )
                self.assertEqual(self.recorded_trace(), ["bend", "clang", "probe"])
                self.assert_temp_cleaned()


if __name__ == "__main__":
    unittest.main()
