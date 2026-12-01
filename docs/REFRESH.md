# Bounded refresh experiment

## Outcome and scope

A polling caller keeps arrival cursors with `mail_get_new`, then refreshes a
bounded cache with `mail_refresh`. Bend owns input checks, the read plan,
interpretation and output. There is no database, watcher, IDLE, full mailbox
mirror or automatic action.

The full refresh accepts 100 supplied UIDs per call (duplicates count),
positive 32-bit UID and UIDVALIDITY values, one session, three planned commands,
256 KiB helper output and serialized tool result, 1024 UTF-8 bytes per folder
name and a 30-second helper deadline. The process output cap is
enforced before the core materializes parsed responses. Normal work scales with
the bounded caller set, not the size of the entire mailbox; a server's own search
implementation and TLS/login overhead remain outside the client's control.

The public result and cache reconciliation rules are in
[README.md](../README.md#polling-known-messages). Evidence distinguishes a UID
absent from this mailbox at SEARCH from incomplete observations and from global
deletion. Flags precede the presence check; this is not a snapshot. A UIDVALIDITY
reset stops the plan before either UID operation and invalidates the old cache.

## Checkpointed refresh

The optional `modseq` uses exact positive 63-bit decimal strings. An
authenticated QRESYNC session checks its capability, enables it, then sends
the known UIDVALIDITY, checkpoint and exact UID set in one EXAMINE. It applies
FETCH and VANISHED evidence only after confirming the selected UIDVALIDITY.
VANISHED ranges are intersected with the requested UIDs without expanding them.

If the server omits the QRESYNC capability or does not acknowledge ENABLE,
MailBend tries CONDSTORE when it was advertised. That session checks its own
capability and opens the folder with EXAMINE (CONDSTORE). The helper checks
the expected UIDVALIDITY and a positive HIGHESTMODSEQ before issuing
CHANGEDSINCE and UID SEARCH. If neither extension is advertised or the mailbox reports NOMODSEQ,
the call uses a full refresh. A successful fallback after an unacknowledged ENABLE
puts that cause in `reason`. The bounded
sequence uses at most three sessions, each with the same response cap and
deadline. The selected mailbox's HIGHESTMODSEQ is a conservative checkpoint.
Concurrent changes after EXAMINE may appear again in a later result.

## Conditional flag changes

Supply that folder's `highest_modseq` as `modseq`, along with its
`uidvalidity`, to `mail_mark_read`, `mail_mark_unread`, `mail_flag`,
`mail_unflag`, `mail_tag` or `mail_untag`. The server and selected folder
must support persistent CONDSTORE. An unavailable checkpoint or a changed
UIDVALIDITY stops the call before STORE.

Before STORE, the regular flag-tool error handling applies. When the
server does not confirm CONDSTORE or the mailbox does not confirm a
positive HIGHESTMODSEQ, MailBend reports the missing support and changes
no flags. If the helper is lost without a transcript, explicit `mail_flag`
retains its ordinary partial result listing unconfirmed flag names, without
claiming any changed or unknown UIDs.

The result lists `changed`, `conflicted`, `missing`, `not_changed` and
`unknown` UIDs. A UID reported in MODIFIED is a conflict, even if the message
was expunged. A MESSAGELIMIT cutoff can identify UIDs skipped by the first
STORE. Once STORE may have been sent, UIDs without enough evidence to confirm
the requested change appear in `unknown`. The call returns a partial result
if it cannot confirm completion.
Refresh the mailbox before deciding what to do about a conflict.

MailBend refuses `mail_flag` with both `colour` and `modseq` before login or
writes. Setting a colour uses multiple STOREs, and the first can advance the
message's MODSEQ so that the next STORE conflicts with the caller's checkpoint.
Colour changes without `modseq` use the existing plan. This change leaves a
single guarded FLAGS replacement for a separate design.

## Validation and measurements

`refresh_known` in [the e2e suite](../tests/test-e2e.py) exercises a caller cache:
get arrivals, change flags and move one message elsewhere, refresh known UIDs,
then obtain later arrivals with the original cursor. It also covers empty,
duplicate, invalid, maximum and excessive UIDs, stale UIDVALIDITY, concurrent
removal after FETCH, omitted/malformed flags, authentication failures,
missing/malformed/duplicate SEARCH, rejected
commands, connection loss and output overflow. The synthetic server records
response byte counts without logging mail content for the cost cases.

[Unit evidence tests](../tests/unit/refresh.bend) cover incomplete and malformed
transcripts independently of the server. [Transport tests](../tests/test-transport.sh)
verify the guarded sequence and refusal before stale UID operations.

The `refresh_plan`, `refresh_qresync_plan` and `refresh_condstore_plan` laws in
[LAWS.bend](../LAWS.bend) pin the exact read-only plans for all arguments.
`refresh_checkpoint` in the end-to-end suite tests wire order, decimal
precision, removals, fallback and stale mailbox identities.

Synthetic results from the [validated prototype CI run](https://github.com/albertc71/MailBend/actions/runs/40107360295)
(2026-10-24), using one `\Seen` flag per present UID:

| Requested UIDs | Wire commands | IMAP response bytes | Result JSON bytes |
| ---: | ---: | ---: | ---: |
| 1 | 5 | 489 | 160 |
| 10 | 5 | 809 | 422 |
| 100 | 5 | 4234 | 3123 |

The five commands include LOGIN and LOGOUT. Response bytes include the greeting
and authentication responses, but exclude TLS record overhead. Result JSON is
UTF-8 serialized without whitespace, excluding CLI/MCP envelopes. The same test
suite passes the 256 KiB helper-output and JSON-expansion failure controls.

## Decision

Retain the bounded stateless prototype: the synthetic measurements keep command
count constant and the 100-UID response small relative to the fixed caps. The cost
experiment measures client command count and response size, not provider latency,
rate limits or a claim that polling an entire large mailbox is cheap. There is
no automatic polling schedule. Larger-scale or event-driven synchronization
requires a separate product decision supported by actual polling costs.
