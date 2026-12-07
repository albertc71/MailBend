# Thread reads

`mail_get_thread` links messages by Message-ID, In-Reply-To and References,
never by subject. It searches the seed's folder, INBOX, resolved Sent and
resolved Archive, in that order, with duplicate folders removed. INBOX aliases
are case-insensitive; other mailbox names keep their existing comparison rules.
An absent or ambiguous Archive role adds no folder. `\All` is not automatically
Archive; an explicit selectable `MAILBEND_ARCHIVE_FOLDER` override still works.

The existing bounds remain two rounds and at most 50 linked IDs per round.
Adding Archive can find more of a conversation within those rounds; it does not
promise the full history. Results retain INTERNALDATE/UID ordering and per-message
folder, UIDVALIDITY and parent fields. If a search or summary fetch fails
after discovery, the result keeps messages linked in earlier rounds and marks
the result with `complete: false`. The `reason` identifies the interrupted
search or fetch. The `searched` list covers folders from a completed search
session. It is empty when the seed supplies no searchable IDs or the first
search session fails. A detected UIDVALIDITY change fails the call. Jev can
still annotate messages in a partial result.

Omitting `bodies` returns those header summaries and fetches no message body.
`bodies: "condensed"` peeks at most 65536 bytes of each linked message with
`BODY.PEEK`, so the read still does not set `\Seen`. Each message then gains
`body`, `elided`, `unmatched_quote` and `body_truncated`. A quote line is
removed from `body` when its text, after quote marks, equals a line kept in an
earlier message; `elided` names the UID of the message that kept the first
removed line and how many lines were removed. A line that an earlier message
itself removed never counts as kept there, and the elision law in `LAWS.bend`
proves every removed line was kept earlier. Each message sorts its quote lines
and the earlier kept lines once and merges them, so a long thread does not
compare every quote line with every earlier line. A body larger than the cap, a missing mailbox identity, or a failed
peek sets `body_truncated`. A failed peek also sets `complete: false` when the
header read itself completed. Any other `bodies` value is refused.

This diagram describes the existing read flow with Archive added to its folder
list. It is design guidance, not an executable model or a new proof.

```mermaid
stateDiagram-v2
    [*] --> Seed
    Seed --> Refuse: Seed missing or supplied identity stale
    Seed --> Roles: Read seed headers with BODY.PEEK
    Roles --> Refuse: Discovery or explicit override fails
    Roles --> Search: Deduplicate seed, INBOX, Sent, Archive
    Search --> Refuse: Checked generation invalid or changed
    Search --> Result: Interrupted search returns linked messages so far
    Search --> Fetch: Search bounded linked IDs with EXAMINE
    Fetch --> Refuse: Checked generation changed before fetch
    Fetch --> Result: Interrupted fetch returns linked messages so far
    Fetch --> Search: One round remains and new IDs exist
    Fetch --> Result: No IDs or two rounds complete
    Result --> [*]
    Refuse --> [*]
```

All read plans use EXAMINE and BODY.PEEK, never SELECT or flag writes. The
existing `thread_plans_write_nothing` law covers arbitrary folder lists, including
Archive. Supplied seed UIDVALIDITY enables the existing per-folder identity checks
across later sessions; it does not apply the seed's identity to another folder.
See [the laws](../LAWS.bend) and [read configuration](../README.md#configure).

This implements only the thread-read part of issue #67. Destination UID reporting,
archive/write tools and Gmail move semantics are outside this change.
