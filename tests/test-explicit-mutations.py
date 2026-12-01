#!/usr/bin/env python3
"""Compare the explicit-list CLI against a compiled pre-compact main checkout.

From the candidate checkout on Linux, with the prerequisites in CONTRIBUTING.md:

  git fetch origin main
  reference_dir=$(mktemp -d)/main
  git worktree add --detach "$reference_dir" 6e5a6ce598b26e40d124f95351e88bb34e7bd56c
  (cd "$reference_dir" && scripts/install.sh --install-bend --install-rust)
  scripts/install.sh --install-bend --install-rust
  python3 tests/test-explicit-mutations.py --reference "$reference_dir/scripts/mailbend"
"""

import argparse
import copy
import importlib.util
from itertools import product
import json
from pathlib import Path
import subprocess
import tempfile


spec = importlib.util.spec_from_file_location("mutation_e2e", Path(__file__).with_name("test-e2e.py"))
e2e = importlib.util.module_from_spec(spec)
spec.loader.exec_module(e2e)


def cases():
    requests = (
        ("stale", [4, 99], (4,)),
        ("duplicates-unsorted-stale", [99, 4, 98, 99], (4,)),
        ("duplicates-unsorted-present", [6, 99, 4, 6], (4, 6)),
    )
    marks = (
        ("mail_mark_read", {}),
        ("mail_mark_unread", {}),
        ("mail_flag", {}),
        ("mail_flag", {"colour": "blue"}),
        ("mail_unflag", {}),
        ("mail_tag", {"keyword": "$MailBend_handled"}),
        ("mail_untag", {"keyword": "$MailBend_handled"}),
        ("mail_delete", {"confirm": "permanently-delete"}),
    )
    for (tool, args), (request, uids, live), stop in product(
        marks, requests, (None, "tagged", "untagged", "refused")
    ):
        scenario = {"move_interleaving": {"STORE#1": {"stop": stop}}}
        yield f"{tool}{args} {request} {stop}", tool, args, uids, live, "UIDPLUS", scenario, False

    transfers = (
        ("mail_move", {"destination": "Archive"}),
        ("mail_move", {"destination_role": "junk"}),
        ("mail_archive", {}),
        ("mail_label", {"label": "Work/Projects"}),
        ("mail_trash", {}),
    )
    for (tool, args), caps, stop in product(
        transfers, ("MOVE,UIDPLUS", "MOVE", "UIDPLUS"), (None, "tagged", "untagged")
    ):
        command = "MOVE" if "MOVE" in caps else "STORE"
        scenario = {"move_interleaving": {f"{command}#1": {"stop": stop}}}
        for request, uids, live in requests:
            yield f"{tool}{args} {caps} {request} {stop}", tool, args, uids, live, caps, scenario, False

    for caps, scenario, label in (
        ("MOVE,UIDPLUS", {"move_copyuid": "7 1 10"}, "Opus 1 native COPYUID source mismatch"),
        ("UIDPLUS", {"move_interleaving": {"COPY#1": {"arrival": message(2)}}},
         "Opus 1 fallback COPYUID names UID that arrived after SEARCH"),
        ("UIDPLUS", {"move_interleaving": {"STORE#1": {"arrival": message(2)}}},
         "fallback preserves a UID that arrived after COPY"),
        ("MOVE,UIDPLUS", {"move_interleaving": {"MOVE#1": {"stop": "drop"}}}, "native MOVE drop"),
        ("UIDPLUS", {"move_interleaving": {"COPY#1": {"stop": "drop"}}}, "fallback COPY drop"),
        ("UIDPLUS", {"move_interleaving": {"COPY#1": {"stop": "refused"}}}, "fallback COPY refusal"),
        ("UIDPLUS", {"move_interleaving": {"STORE#1": {"stop": "refused"}}}, "fallback STORE refusal"),
        ("UIDPLUS", {"move_interleaving": {"EXPUNGE#1": {"stop": "refused"}}}, "fallback EXPUNGE refusal"),
    ):
        yield label, "mail_move", {"destination": "Archive"}, [1, 2], (
            (1, 2) if "native" in label else (1,)
        ), caps, scenario, False

    yield ("Astra 2 fallback preserves duplicate and unsorted missing UIDs",
           "mail_move", {"destination": "Archive"}, [99, 4, 98, 99], (4,), "UIDPLUS", {}, False)

    # Main ran STORE and EXPUNGE without a usable COPYUID. The guarded client must stop.
    for label, receipt in (
        ("copy guard: missing COPYUID", ""),
        ("copy guard: malformed COPYUID", "7 1:2 21"),
        ("copy guard: COPYUID outside the request", "7 1,4 21:22"),
    ):
        yield label, "mail_move", {"destination": "Archive"}, [1, 2], (1, 2), (
            "UIDPLUS"
        ), {"copyuid_override": receipt}, True
    # Main has no second SELECT. Only the guarded client can stop there after COPY.
    for label, select in e2e.cleanup_select_stops():
        yield (f"copy guard: {label}", "mail_move", {"destination": "Archive"}, [1], (1,),
               "UIDPLUS", {"folder_status_script": {"SELECT#2": select}}, True)


def message(uid):
    return dict(e2e.original_message(1), uid=uid, flags=[])


def replay(launcher, work, tool, args, caps, fixture, **env_overrides):
    server = e2e.Server(work, caps=caps, fixture=fixture, capture=False)
    try:
        env = server.env(**env_overrides)
        call = subprocess.run([launcher, "call", tool, json.dumps(args)], env=env,
                              capture_output=True, timeout=120, check=False)
        stdout, stderr = call.stdout.decode("utf-8"), call.stderr.decode("utf-8")
        e2e.outputs.extend((stdout, stderr))
        value = e2e.cli_value(stdout, call.returncode, stderr, e2e.transport_secrets(env))
        writes = [line.split(" UID ", 1)[1] for line in server.log_lines()
                  if any(f" UID {verb} " in line for verb in ("COPY", "MOVE", "STORE", "EXPUNGE"))]
        return (call.returncode, call.stdout), value, writes, server.st()
    finally:
        server.stop()


def compare_contracts(reference, candidate, work):
    candidate_version = e2e.CONTRACT_ARG.removeprefix("--contract=")
    for core, helper, supplied, expected in (
        (candidate, reference, candidate_version, "3"),
        (reference, candidate, "3", candidate_version),
    ):
        tls = helper.parent.parent / "bin" / "mailbend-tls"
        actual, result, writes, _ = replay(core, work, "mail_probe", {}, "UIDPLUS", e2e.FIX,
                                          MAILBEND_TLS_HELPER=str(tls))
        error = {
            "error": f"cannot run the TLS helper: configuration error: helper contract mismatch: "
                     f"helper expects {expected}, core supplied {supplied}; reinstall MailBend "
                     "with scripts/install.sh or rebuild the core and helpers together",
            "error_code": "config",
            "retryable": False,
        }
        expected_stdout = (json.dumps(error, separators=(",", ":")) + "\n").encode("utf-8")
        e2e.check(f"contract {supplied} core refuses contract {expected} helper",
                  actual == (1, expected_stdout) and not writes, result)


def compare(main, candidate, work, label, tool, extra, uids, live, caps, scenario, guard):
    fixture = copy.deepcopy(e2e.FIX)
    fixture["mailboxes"]["INBOX"].update(messages=[message(uid) for uid in live],
                                         uidnext=max(live) + 1)
    fixture.update(scenario)
    args = {"uids": uids, "uidvalidity": e2e.INBOX_VALIDITY, **extra}
    baseline, before, old_writes, old_state = replay(main, work, tool, args, caps, fixture)
    current, after, writes, state = replay(candidate, work, tool, args, caps, fixture)
    e2e.validate_output(tool, after)
    if guard:
        retained = e2e.msgs(state, "INBOX")
        warning = after.get("message", "")
        expected = ("the destination copy succeeded and cleanup stopped before modifying the source"
                    if "folder_status_script" in scenario else
                    "without a usable COPYUID and kept the originals")
        e2e.check(label, baseline[0] == 0 and current[0] != 0
                  and not e2e.msgs(old_state, "INBOX") and set(retained) == set(live)
                  and all("\\Deleted" not in msg["flags"] for msg in retained.values())
                  and len(e2e.msgs(state, "Archive")) == len(live)
                  and len(writes) == 1 and writes[0].startswith("COPY ")
                  and after.get("partial") is True
                  and expected in warning and "nothing was changed" not in warning,
                  (before, after, writes))
    else:
        e2e.check(f"{label} matches main byte for byte", baseline == current, (before, after))
        if not old_writes or not old_writes[0].startswith("COPY "):
            e2e.check(f"{label} preserves main's writes", old_writes == writes, (old_writes, writes))
        if label == "fallback preserves a UID that arrived after COPY":
            e2e.check(label, set(e2e.msgs(state, "INBOX")) == {2}
                      and "\\Deleted" not in e2e.flags(state, "INBOX", 2)
                      and writes[1:] == ["STORE 1 +FLAGS.SILENT (\\Deleted)", "EXPUNGE 1"], writes)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, default=Path(e2e.LAUNCHER))
    parser.add_argument("--case", help="run cases whose names include this text")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="explicit-mutations-") as work:
        subprocess.run(["sh", e2e.ROOT / "tests/gen-test-certs.sh", Path(work) / "certs"],
                       check=True, capture_output=True)
        selected = [case for case in cases() if not args.case or args.case in case[0]]
        if not selected:
            parser.error("no matching cases")
        if not args.case:
            compare_contracts(args.reference.resolve(), args.candidate.resolve(), work)
        for case in selected:
            compare(args.reference.resolve(), args.candidate.resolve(), work, *case)
    e2e.check("synthetic password never appeared in tool output",
              all(e2e.PASSWORD not in output for output in e2e.outputs))
    return 0 if all(passed for _, passed in e2e.results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
