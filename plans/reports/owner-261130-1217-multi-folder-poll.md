# Issue 64 multi-folder arrival polling

[Draft PR #511](https://github.com/albertc71/MailBend/pull/511) entered round 1 at `5484ba7ce7b901b12077b2ff8c38d42013ad96dc`.
Worktree `C:/Users/Admin/orca/workspaces/MailBend/mb-64b`. WSL mirror `/home/dmin/mb-64b` in Ubuntu-24.04.

## Scope

Folder counts shipped in #426 at `7e0cffd`. The QRESYNC and CONDSTORE refresh checkpoint shipped in #494 at `8cdf8f5`. On that head, `mail_list_folders` exposed raw counts and `mail_get_new` took a single folder. Neither accepted per-folder checkpoints for an arrival poll.

The PR adds optional `arrival_checkpoints` to `mail_list_folders`. It compares UIDNEXT only within the same UIDVALIDITY and returns each requested folder's state in order. Only `unchanged` permits skipping `mail_get_new` when the caller already handled the prior checkpoint. The LIST-STATUS route checks authenticated capability in its own session. A confirmed absence opens one fallback session for LIST and up to 20 named STATUS commands. Transport and malformed evidence withhold poll values. The poll uses the existing status record grammar and the refresh parser's response atom scanner.

The public plan law covers both routes, including exclusion of SELECT. Replacing fallback LIST with SELECT failed the new law. Conditional stores remain outside this PR because of the overlap with #508. STATUS=SIZE support on live iCloud remains unverified. All mail data in the checks was synthetic.

## Verification

- Before implementation, `python3 tests/test-output-schema.py` failed on main at the assertion accepting a valid `arrival_checkpoints` request.
- The focused Bend module and extracted tool wiring passed `--check-only`. A synthetic transcript gave the same unchanged result for LIST-STATUS and fallback. Adding a malformed STATUS alongside valid evidence returned unknown.
- The Bend schema unit matched all pinned output, and the Python output-schema suite passed 602 checks after merging main. Direct comparison against main covered tool order, every other tool definition and the existing folder-list result variants.
- The folder-status source mutation suite passed. The documentation, plan coverage, claim tests and native egress inventory passed on Linux.
- The first draft head had a Windows-generated llms index order. The Linux generator reproduced the base index, which the second commit restored. The committed head passed the Linux index check.

## Hosted checks

Main advanced through #510 at `3add5f7` during verification. The branch merged main and regenerated the schema, its length and hash, the law catalogue and proof coverage. The earlier ordinary run and paired comparison were superseded. The superseded scale run was cancelled to release the current run.

- [Ordinary CI, run 46424418328](https://github.com/albertc71/MailBend/actions/runs/46424418328). The pinned kernel reported `ALL PROOFS CHECK`. Both compiled CLI and MCP passed the 12 polling assertions. The support build stalled beyond the job timeout. Cancelling it and retrying the support job in the same run passed on attempt two. The required checks passed.
- [Paired scale comparison, run 46424418501](https://github.com/albertc71/MailBend/actions/runs/46424418501). Passed.

## Council round 1

The draft head is `96cca2c17a5b3f3ba3be91ed72ad8e909fe59a57`. Polling uses refresh's shared response-name and sequence-slot parser. Malformed STATUS, LIST and CAPABILITY evidence makes the affected poll incomplete. Fallback requires a clean, unique response to the authenticated CAPABILITY command that omits LIST-STATUS. The README uses the returned `next_since_uid` field and explains why later fallback folders may be unknown when an earlier command ends the session.

- The generated unit crosses six prefix forms, three response names and separators. On `5484ba7`, 60 generated malformed lines were accepted and all three explicit regressions failed. On the repaired parser, all 66 generated cases were rejected as expected, the explicit regressions passed, and the existing refresh unit output matched.
- In WSL, `bend src/arrival-poll.bend --check-only` passed. The generated schema, law catalogue, proof coverage and documentation index matched on an export of the committed tree. The documentation, egress inventory and plan coverage checks passed.
- The first push's source check found stale proof-coverage links after the added end-to-end cases shifted line numbers. The follow-up commit regenerated the document. Its hosted source checks, mutations and compiled MCP passed before main advanced.
- Merged main at `2551e38` (#501) and regenerated the schema, schema pins, law catalogue and proof coverage. The focused poll, refresh and schema units and all 607 output-schema assertions passed.
- [Ordinary CI](https://github.com/albertc71/MailBend/actions/runs/46442297697) passed on its first attempt. The pinned kernel reported `ALL PROOFS CHECK`, and the compiled CLI and MCP each passed 14 polling assertions.
- [Paired scale comparison](https://github.com/albertc71/MailBend/actions/runs/46442297955) passed on attempt three. The first attempt stayed in the candidate build for 31 minutes and was cancelled. The second ended when the hosted runner lost communication during the candidate build. Both retries stayed in the same run.

Follow-up for the shipped counts path. On main, `Status.kind("* STATUS(\"INBOX\" (UIDNEXT 2 UIDVALIDITY 7))")` reads `STATUS("INBOX"` as the response kind, so the counts parser can skip the malformed line. The counts parser is outside this fix.

## Council round 2

Polling now requires a nonempty response-name atom and one space before the
arguments to STATUS, LIST and CAPABILITY. The shared scanner reports where
the atom ends. A malformed untagged head makes the poll incomplete and blocks
fallback. Valid extension names can still accompany the poll, and an
unsolicited `* 0 FETCH` still makes the result unknown.

- On `96cca2c`, the poll unit accepted all nine generated quoted, empty and
  literal name variants. It also failed both reported regressions and
  accepted malformed extension names in both named and numbered responses.
- With the fix, all new cases and all 66 earlier generated cases pass.
  The existing refresh unit matches the 44 expected output lines on main
  and on this branch. The refresh classifier still uses the same name and
  sequence validity when deciding response kinds.
- Both changed Bend modules pass `--check-only`. Regeneration reproduced the
  schema, law catalogue, proof coverage and documentation index. The 607
  output-schema checks and native egress inventory check also pass.
- The [draft PR](https://github.com/albertc71/MailBend/pull/511) records the
  hosted CI and scale results for the round-two head.
