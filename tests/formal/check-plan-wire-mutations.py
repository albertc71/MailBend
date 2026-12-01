#!/usr/bin/env python3
"""Require the universal plan and wire laws to reject broken production code.

Each mutation changes one source module in a temporary copy. Rejection must
name the expected universal proof, not a parser error or an unrelated failure.
The checkout and the restored copy must both pass before this check succeeds.
"""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
GUARD = '[I.CSelect{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CSearch{[I.KUids{uids}]}]'
IMAGE_ROUND = 'I.CExamine{mbox} <> I.CExpect{I.uidv_line(uidv)} <> image_reads(reads)'
THREAD_START = 'List.append(&2, I.Cmd, plan_headers_checked(mbox, [uid], uidv), plan_probe())'
BATCH_FETCH = ('[I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},\n'
               '    I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IFull{max}]}]')
MUTATIONS = (
    ("keyword validator uses another namespace", "src/ops.bend",
     'String.starts_with(String.to_lower(keyword), "$mailbend_")',
     'String.starts_with(String.to_lower(keyword), "$mailtest_")',
     "tag_keyword_namespace.if"),
    ("keyword validator accepts Deleted", "src/ops.bend",
     '  tag_keyword.if(String.is_empty(String.drop(keyword, 64n)), keyword)',
     '  String.eq(keyword, "\\\\Deleted") || tag_keyword.if(String.is_empty(String.drop(keyword, 64n)), keyword)',
     "tag_keyword_namespace"),
    ("thread start mutates flags", "src/ops.bend", THREAD_START,
     'List.append(&2, I.Cmd, plan_headers_checked(mbox, [uid], uidv), '
     '[I.CStore{[1], True{}, I.FSeen{}}, I.CCapability{}, I.CList{}])',
     "thread_start_writes_nothing"),
    ("thread start omits identity guard", "src/ops.bend", THREAD_START,
     THREAD_START.replace('[uid], uidv)', '[uid], None{})'), "thread_start_checked_exact"),
    ("thread start fetches another UID", "src/ops.bend", THREAD_START,
     THREAD_START.replace('[uid]', '[99]'), "thread_start_checked_exact"),
    ("thread start discovers before seed guard", "src/ops.bend", THREAD_START,
     'List.append(&2, I.Cmd, plan_probe(), plan_headers_checked(mbox, [uid], uidv))',
     "thread_start_checked_exact"),
    ("batch fetch selects a writable folder", "src/ops.bend", BATCH_FETCH,
     BATCH_FETCH.replace('CExamine', 'CSelect'), "get_many_writes_nothing"),
    ("batch fetch omits the identity guard", "src/ops.bend", BATCH_FETCH,
     BATCH_FETCH.replace(' I.CExpect{I.uidv_line(uidv)},', ''), "get_many_pins_identity"),
    ("answered plan targets another UID", "src/ops.bend",
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}], uidv)',
     'plan_flag_stores(mbox, [uid], [I.CStore{[99], True{}, I.FAnswered{}}], uidv)',
     "answered_plan_exact"),
    ("answered plan stores Seen", "src/ops.bend",
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}], uidv)',
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FSeen{}}], uidv)',
     "answered_plan_exact"),
    ("answered plan drops caller identity", "src/ops.bend",
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}], uidv)',
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}], 0)',
     "answered_plan_exact"),
    ("answered plan expunges original", "src/ops.bend",
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}], uidv)',
     'plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}, I.CExpunge{[uid]}], uidv)',
     "answered_plan_exact"),
    ("image round omits identity guard", "src/ops.bend", IMAGE_ROUND,
     'I.CExamine{mbox} <> image_reads(reads)', "image_round_guarded"),
    ("image round fetches before identity guard", "src/ops.bend", IMAGE_ROUND,
     'I.CExamine{mbox} <> List.append(&2, I.Cmd, image_reads(reads), '
     '[I.CExpect{I.uidv_line(uidv)}])', "image_round_guarded"),
    ("image round selects writable folder", "src/ops.bend", IMAGE_ROUND,
     IMAGE_ROUND.replace('CExamine', 'CSelect'), "image_round_guarded"),
    ("image round appends an unchosen UID fetch", "src/ops.bend",
     'def image_reads(rs: List<&2, PartRead>) -> List<&2, I.Cmd>:\n'
     '  match rs:\n    case Nil{}:\n      []',
     'def image_reads(rs: List<&2, PartRead>) -> List<&2, I.Cmd>:\n'
     '  match rs:\n    case Nil{}:\n      [I.CFetch{[99], [I.IUid{}]}]',
     "image_round_fetch_empty"),
    ("image round appends an unchosen section", "src/ops.bend",
     'def image_read_items(rs: List<&2, PartRange>) -> List<&2, I.Item>:\n'
     '  match rs:\n    case Nil{}:\n      []',
     'def image_read_items(rs: List<&2, PartRange>) -> List<&2, I.Item>:\n'
     '  match rs:\n    case Nil{}:\n      [I.IPart{[99], 4096}]',
     "image_round_section_empty"),
    ("image round fetches another UID", "src/ops.bend",
     'I.CFetch{[uid], List.append(&2, I.Item,',
     'I.CFetch{[99], List.append(&2, I.Item,', "image_round_fetch_exact"),
    ("image round fetches another section", "src/ops.bend",
     'I.IPart{section, max} <> image_read_items(t)',
     'I.IPart{[99], max} <> image_read_items(t)', "image_round_section_exact"),
    ("quota plan mutates flags", "src/ops.bend", '[I.CGetQuotaRoot{"INBOX"}]',
     '[I.CGetQuotaRoot{"INBOX"}, I.CStore{[1], True{}, I.FSeen{}}]',
     "plan_quota_writes_nothing"),
    ("guard selects another folder", "src/ops.bend", GUARD,
     GUARD.replace('CSelect{mbox}', 'CSelect{"Other"}'), "mark_opens_callers_folder"),
    ("guard searches other UIDs", "src/ops.bend", GUARD,
     GUARD.replace('KUids{uids}', 'KUids{[99]}'), "mark_opens_callers_folder"),
    ("folder switches after guard", "src/ops.bend", GUARD,
     GUARD[:-1] + ', I.CSelect{"Other"}]', "mark_opens_callers_folder"),
    ("STORE loses UID prefix", "src/imap.bend", '"UID STORE " ++ uid_set(us)',
     '"STORE " ++ uid_set(us)', "store_renders_exactly"),
    ("Seen becomes Deleted", "src/imap.bend", 'case FSeen{}:\n      "\\\\Seen"',
     'case FSeen{}:\n      "\\\\Deleted"', "store_renders_exactly"),
    ("STORE operations swap", "src/imap.bend",
     'Bool.pick(String, add, "+FLAGS.SILENT (", "-FLAGS.SILENT (")',
     'Bool.pick(String, add, "-FLAGS.SILENT (", "+FLAGS.SILENT (")',
     "store_renders_exactly"),
    ("conditional STORE substitutes another checkpoint", "src/ops.bend",
     'I.CStoreConditional{uids, modseq, add, flags} <> conditional_stores(rest, uids, modseq)',
     'I.CStoreConditional{uids, "11", add, flags} <> conditional_stores(rest, uids, modseq)',
     "conditional_stores_only"),
    ("UID list gains a range", "src/imap.bend", 'U32.show(u) ++ "," ++ uid_set(t)',
     'U32.show(u) ++ ":" ++ uid_set(t)', "uid_set_is_comma_joined"),
    ("SELECT renders another folder", "src/imap.bend", '"SELECT " ++ mailbox(m)',
     '"SELECT " ++ mailbox("Other")', "select_renders_callers_folder"),
    ("QRESYNC renders writable SELECT", "src/imap.bend", '"EXAMINE " ++ mailbox(m) ++ " (QRESYNC ("',
     '"SELECT " ++ mailbox(m) ++ " (QRESYNC ("', "refresh_qresync_wire"),
    ("CONDSTORE renders writable SELECT", "src/imap.bend", '"EXAMINE " ++ mailbox(m) ++ " (CONDSTORE)"',
     '"SELECT " ++ mailbox(m) ++ " (CONDSTORE)"', "refresh_condstore_wire"),
    ("CHANGEDSINCE fetch loses UID prefix", "src/imap.bend",
     '"UID FETCH " ++ uid_set(us) ++ " (FLAGS) (CHANGEDSINCE "',
     '"FETCH " ++ uid_set(us) ++ " (FLAGS) (CHANGEDSINCE "', "refresh_changed_wire"),
    ("UID search renders other UIDs", "src/imap.bend",
     'case KUids{us}:\n      "UID " ++ uid_set(us)',
     'case KUids{us}:\n      "UID 99"', "guard_search_renders_exact_uids"),
    ("tool lookup returns no operation", "src/ops.bend", '  find_op(all_ops(), n)',
     '  None{}', "from_name_inverts_name"),
)


def require(condition, detail):
    if not condition:
        raise AssertionError(detail)


def check(root):
    return subprocess.run(
        ["bend", "PROOF.bend"], cwd=root, capture_output=True, text=True,
        env=dict(os.environ, BEND_NO_TELEMETRY="1"), timeout=300)


def require_checks(root, label):
    result = check(root)
    require(result.returncode == 0 and "ALL PROOFS CHECK" in result.stdout,
            (label, result.stdout, result.stderr))
    print(f"PASS {label}: ALL PROOFS CHECK", flush=True)


def main():
    require_checks(ROOT, "checkout")
    sources = {path: (ROOT / path).read_text(encoding="utf-8")
               for _, path, _, _, _ in MUTATIONS}
    with tempfile.TemporaryDirectory(prefix="mailbend-plan-wire-mutation-") as directory:
        root = Path(directory)
        shutil.copytree(ROOT / "src", root / "src")
        shutil.copytree(ROOT / "tests/formal", root / "tests/formal",
                        ignore=shutil.ignore_patterns("__pycache__", "mailbend-*-mutation-*"))
        for name in ("LAWS.bend", "PROOF.bend"):
            shutil.copy2(ROOT / name, root / name)
        require_checks(root, "copied checkout")
        for name, path, original, broken, law in MUTATIONS:
            source = sources[path]
            require(source.count(original) == 1, (name, "mutation target not found once"))
            target = root / path
            target.write_text(source.replace(original, broken), encoding="utf-8")
            result = check(root)
            output = result.stdout + result.stderr
            location = re.search(r"^Location: (\S+)", output, re.MULTILINE)
            require(result.returncode != 0 and "SOME PROOFS FAIL" in output
                    and location is not None and location.group(1) in (law, f"Laws.{law}")
                    and re.search(r"^- expected\s*:", output, re.MULTILINE)
                    and re.search(r"^- observed\s*:", output, re.MULTILINE),
                    (name, law, result.returncode, output))
            print(f"PASS rejected {name}: {location.group(1)}", flush=True)
            target.write_text(source, encoding="utf-8")
        require_checks(root, "restored copy")
    for path, source in sources.items():
        require((ROOT / path).read_text(encoding="utf-8") == source,
                (path, "checkout changed during mutation checks"))
    print("PASS checkout unchanged", flush=True)


if __name__ == "__main__":
    main()
