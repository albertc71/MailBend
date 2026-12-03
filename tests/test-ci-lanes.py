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
MUTATION_LANES = {"mutations", "mutations-wire-reply", "mutations-search-budgets"}
ALWAYS_LANES = {"source-checks", "unit"}
RUNTIME_ARTIFACT_LANES = {"runtime-generation", "runtime-mcp"}
LANES = ALWAYS_LANES | {
    "proofs", "claim-mutations",
    "rust", "fuzz", "installer-transport", "runtime",
} | MUTATION_LANES | RUNTIME_ARTIFACT_LANES
FLAGS = {
    "core", "native", "formal", "tests", "ci", "docs_only",
    "proofs", "rust", "fuzz", "installer",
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
            "tests/test-output-schema.py": {"tests"},
            "src/imap.bend": {"core", "proofs"},
            "main.bend": {"core", "proofs"},
            "LAWS.bend": {"core", "formal", "proofs"},
            "PROOF.bend": {"core", "formal", "proofs"},
            "scripts/install-lean.sh": {"core", "proofs", "installer"},
            "scripts/install-rust.sh": {"core", "native", "proofs", "rust", "fuzz", "installer"},
            "native/mailbend-io/build.rs": {"native", "rust", "fuzz", "installer"},
            "src/helper-contract-version.bend": {"core", "native", "proofs", "rust", "fuzz", "installer"},
            "tests/formal/check-folder-status.py": {"tests", "formal", "proofs", "rust"},
            "tests/unit/folder-status.bend": {"tests", "formal", "proofs"},
            "tests/test-e2e.py": {"tests", "formal", "proofs"},
            "tests/fake_mail_server.py": {"tests", "installer"},
            "tests/gen-test-certs.sh": {"tests", "rust", "installer"},
            "tests/auth_refusal_cases.py": {"tests", "installer"},
            "tests/formal/check-install-swap.py": {"tests", "formal", "proofs", "installer"},
            "tools/check-claims.py": {"tests", "formal", "proofs"},
            "README.md": {"docs_only", "formal", "proofs"},
            "docs/WRITING-LAWS.md": {"docs_only", "formal", "proofs"},
            "docs/safety-claims.json": {"docs_only", "formal", "proofs"},
            "docs/law-summaries.json": {"docs_only", "formal", "proofs"},
            "docs/PROOF-COVERAGE.md": {"docs_only", "formal", "proofs"},
            "docs/INCIDENTS.md": set(),
            "examples/scheduled/folder-counts.sh": set(),
            ".github/CODEOWNERS": {"ci", "proofs", "rust", "fuzz", "installer"},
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
                                 {"native", "rust", "fuzz", "installer"})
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
        self.assertEqual(self.classify("pull_request", base, self.commit()), {"core", "proofs"})

    def test_compares_event_tips_even_when_they_have_diverged(self):
        self.add("src/base-only.bend")
        base = self.commit()
        self.git("reset", "--hard", self.base)
        self.add("docs/CLI.md")
        self.assertEqual(self.classify("pull_request", base, self.commit()), {"core", "proofs"})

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
        complete = partial + "core=false\nnative=false\nformal=false\ntests=false\nci=false\n"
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
        job = workflow_jobs()["mutations-wire-reply"]
        command = next(step["run"] for step in job["steps"]
                       if step.get("name") == "Run mutation checks serially")
        first, second = job["env"]["MUTATION_SCRIPTS"].split()
        with tempfile.TemporaryDirectory() as directory:
            scripts = Path(directory) / "tests" / "formal"
            scripts.mkdir(parents=True)
            (scripts / f"{first}.py").write_text("print('first')\nraise SystemExit(7)\n",
                                                encoding="utf-8")
            (scripts / f"{second}.py").write_text("print('second')\n", encoding="utf-8")
            result = subprocess.run(
                ["bash", "-e", "-c", command],
                cwd=directory, env={**os.environ, **job["env"]},
                text=True, capture_output=True, timeout=30,
            )
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            f"::group::{first}", "first", "::endgroup::",
            f"::group::{second}", "second", "::endgroup::",
        ])


class RuntimeGenerationLanes(unittest.TestCase):
    def test_mcp_alone_consumes_the_required_producer(self):
        jobs = workflow_jobs()
        runtime, producer, mcp = (jobs[name] for name in ("runtime", "runtime-generation", "runtime-mcp"))
        self.assertEqual(runtime["needs"], "changes")
        self.assertEqual(runtime["strategy"]["matrix"]["include"],
                         [{"suite": "cli", "timeout": 75}, {"suite": "support", "timeout": 70}])
        self.assertIn({"name": "Build", "run": "scripts/install.sh"}, runtime["steps"])
        self.assertIn({"name": "Clean managed install", "run": "scripts/install.sh"}, producer["steps"])
        self.assertEqual(producer["needs"], "changes")
        self.assertEqual(mcp["needs"], ["changes", "runtime-generation"])
        for job in (producer, mcp):
            self.assertEqual(job["if"], runtime["if"])
            self.assertEqual(job["timeout-minutes"], 55)
            self.assertEqual(job["runs-on"], runtime["runs-on"])
            self.assertNotIn("permissions", job)
            self.assertFalse(any(step.get("uses", "").startswith("actions/cache@")
                                 for step in job["steps"]))
        downloads = [(name, step) for name, job in jobs.items() for step in job["steps"]
                     if step.get("uses", "").startswith("actions/download-artifact@")]
        self.assertEqual([name for name, _ in downloads], ["runtime-mcp"])
        download = downloads[0][1]
        self.assertRegex(download["uses"], r"^actions/download-artifact@[0-9a-f]{40}$")
        self.assertEqual(download["with"]["artifact-ids"], "${{ needs.runtime-generation.outputs.artifact-id }}")
        self.assertEqual(download["with"]["digest-mismatch"], "error")
        self.assertTrue(download["with"]["skip-decompress"])
        self.assertFalse({"name", "pattern", "github-token", "run-id", "repository"} & download["with"].keys())
        upload = next(step for step in producer["steps"] if step.get("id") == "upload")
        self.assertRegex(upload["uses"], r"^actions/upload-artifact@[0-9a-f]{40}$")
        self.assertEqual(upload["with"]["if-no-files-found"], "error")
        self.assertFalse(upload["with"]["archive"])
        self.assertIn("github.run_attempt", upload["with"]["path"])
        self.assertEqual(mcp["steps"][-4]["timeout-minutes"], 6)
        self.assertIn("elapsed < 2580", mcp["steps"][-4]["run"])
        self.assertEqual([step["run"] for step in mcp["steps"][-3:]], [
            "MAILBEND_TEST_MCP=1 python3 tests/test-meet-removal.py",
            "MAILBEND_TEST_MCP=1 python3 tests/test-search-flags.py",
            "MAILBEND_TEST_MCP=1 python3 tests/test-e2e.py --tool-scenarios-only",
        ])

    def test_missing_or_invalid_identity_stops_before_download(self):
        steps = workflow_jobs()["runtime-mcp"]["steps"]
        gate = next(step for step in steps if step.get("name") == "Require producer artifact identity")
        self.assertNotIn("if", gate)
        self.assertEqual(steps[steps.index(gate) + 1]["name"], "Download only the producer artifact")
        for artifact_id, digest, expected in (("17", "a" * 64, 0), ("", "a" * 64, 1),
                                               ("17,18", "a" * 64, 1), ("17", "", 1),
                                               ("17", "z" * 64, 1)):
            with self.subTest(artifact_id=artifact_id, digest=digest):
                run = subprocess.run(["bash", "-eo", "pipefail", "-c", gate["run"]],
                                     env={**os.environ, "ARTIFACT_ID": artifact_id,
                                          "ARTIFACT_SHA256": digest}, capture_output=True)
                self.assertEqual(run.returncode, expected)
                self.assertEqual(run.stdout + run.stderr, b"")


class Checks(unittest.TestCase):
    def assert_failures_cannot_be_masked(self, jobs):
        for name, job in jobs.items():
            self.assertNotIn("continue-on-error", job, f"CI job {name} sets continue-on-error")
        for name in {"checks", "changes"} | ((MUTATION_LANES | RUNTIME_ARTIFACT_LANES) & jobs.keys()):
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
        self.assertEqual(job["if"], "${{ !inputs.scale }}")
        self.assertFalse(job["strategy"]["fail-fast"])
        shards = job["strategy"]["matrix"]["shard"]
        self.assertCountEqual(shards, ["1/2", "2/2"])
        step = next(step for step in job["steps"]
                    if step.get("name") == "Run the assigned unit files serially")
        self.assertEqual(step["env"]["UNIT_SHARD"], "${{ matrix.shard }}")
        self.assertEqual(step["run"], 'sh tests/run-unit.sh --shard "$UNIT_SHARD"')

    def results(self, enabled):
        flags = {flag: str(enabled).lower() for flag in FLAGS}
        flags["docs_only"] = str(not enabled).lower()
        needs = dict.fromkeys(LANES, {"result": "success" if enabled else "skipped"})
        for lane in ALWAYS_LANES:
            needs[lane] = {"result": "success"}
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

    def test_missing_required_result_cannot_pass(self):
        for lane in sorted(MUTATION_LANES | RUNTIME_ARTIFACT_LANES):
            for enabled in (True, False):
                with self.subTest(lane=lane, enabled=enabled):
                    needs = self.results(enabled)
                    del needs[lane]
                    self.check(needs, False, f"{lane}: missing result")

    def test_missing_or_invalid_flag_cannot_authorize_a_skip(self):
        for flag in ("docs_only", "proofs", "installer", "rust", "fuzz"):
            with self.subTest(flag=flag):
                needs = self.results(False)
                outputs = needs["changes"]["outputs"]
                del outputs[flag]
                self.check(needs, False, f"invalid {flag} output")
                outputs[flag] = "maybe"
                self.check(needs, False, f"invalid {flag} output")

    def test_each_gate_uses_its_own_output(self):
        for flag, lanes in {
            "proofs": {"proofs", "claim-mutations"} | MUTATION_LANES,
            "installer": ("installer-transport",),
            "fuzz": ("fuzz",),
            "rust": ("rust",),
            "docs_only": {"runtime"} | RUNTIME_ARTIFACT_LANES,
        }.items():
            with self.subTest(flag=flag):
                needs = self.results(False)
                needs["changes"]["outputs"][flag] = "false" if flag == "docs_only" else "true"
                for lane in lanes:
                    needs[lane] = {"result": "success"}
                self.check(needs, True)
                for lane in lanes:
                    self.check({**needs, lane: {"result": "skipped"}}, False, lane)


if __name__ == "__main__":
    unittest.main()
