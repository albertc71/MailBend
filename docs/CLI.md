# CLI contract

Use the public `scripts/mailbend` launcher. The argv form remains supported:

```sh
scripts/mailbend call mail_search '{"from":"alice","limit":5}'
```

For long arguments or mail content that must not appear in the process argument
list, pass `-` as the JSON argument and provide one UTF-8 JSON document on stdin:

```sh
scripts/mailbend call mail_search - < arguments.json
printf '%s\n' '{"from":"alice","limit":5}' | scripts/mailbend call mail_search -
```

Stdin may be a pipe or regular file. The CLI waits for EOF before it runs any
tool. Multiline JSON and surrounding JSON whitespace are accepted. Empty input,
invalid UTF-8, malformed JSON, a second document and trailing non-whitespace are
refused. The complete input, including whitespace, must be at most 8 MiB
(8,388,608 bytes). Input over that cap is refused before tool dispatch. This is
the same byte limit as one MCP request line, but CLI input is one document,
not a stream of requests. There is no new input timeout; a producer must close
its pipe. A literal JSON string `"-"` remains an ordinary argv JSON argument.

Using stdin avoids putting the document in argv. It does not hide data from the
caller, privileged users or a file you create. Keep argument files private. Do
not put passwords in either JSON form; use the existing credential settings.

## Boolean search

`mail_search` accepts an optional query string up to 1,024 characters.

```sh
scripts/mailbend call mail_search '{"query":"is:unread (from:alice OR from:bob) -is:answered newer_than:2w"}'
```

Whitespace between terms means AND. Parentheses group terms, and prefix `NOT`
or `-` negates the next term or group. Negation binds first, then AND, then
`OR`. Use double quotes around values that contain spaces or parentheses.
Inside a quoted value, escape a double quote or backslash with a backslash.
Operator and field names are case-insensitive. Errors include a one-based
character position and a reason.

Query fields include `from`, `to`, `cc`, `subject`, `body`, `text`,
`since`, `before`, `sent_since`, `sent_before`, `larger`, `smaller`,
`newer_than`, `older_than`, and `tag` for an IMAP keyword.
Use `is:unread`, `is:read`, `is:flagged`, `is:answered`, `is:unanswered`,
or `is:draft` for flags.

Structured searches accept `not_from`, `keyword`, `unkeyword`, `unanswered`
and `header` with `name` and `value`. For example,
`{"header":{"name":"List-Id","value":"team.example.test"}}`
matches a header substring. An empty header value checks for presence.
`any_of` matches at least one branch and `none_of` excludes every matching
branch. Each array takes 1 to 16 objects. Each object combines its criteria
with AND, and the arrays allow one level of grouping. When a request supplies
both a query string and structured criteria, the search requires both.

Sizes are exclusive byte thresholds. `sent_since` and `sent_before` compare
the message's Date header. Relative ages such as `7d` and `2w` compare the
internal delivery date. When the server advertises WITHIN after login, they
use second-resolution comparison. Otherwise they use the UTC day of the
cutoff with SINCE or BEFORE. The search session checks the capability before
searching. If it has changed since discovery, MailBend retries once using the
observed mode. Each page re-evaluates relative ages. Reuse
`next_cursor` with the original folder and normalized criteria.
The interval comparison follows [RFC 5032](https://www.rfc-editor.org/rfc/rfc5032.html).

### Compact UID search

```sh
scripts/mailbend call mail_search '{"query":"is:unread from:news@example.test","projection":"uids"}'
```

The result contains `folder`, `uidvalidity`, `count`, and an ascending
`uid_set` such as `3:90,112`. An empty match has `count: 0` and `uid_set: ""`.
MailBend requests `RETURN (ALL COUNT)` when the server advertises ESEARCH and
compacts ordinary SEARCH responses of up to 10,000 UIDs otherwise. This mode
returns the whole set at once, so omit `cursor` and `limit`. It fetches no
summaries and makes no Jev request. An incomplete result or a byte budget too
small for the whole set returns an error.

## Tagging messages

Use `mail_tag` to add a workflow marker and `mail_untag` to remove it.
Both accept one keyword and up to 50 UIDs from one folder. Supply that
folder's `uidvalidity` from a read, and pass `"dry_run":true` to preview
the commands offline.

```sh
scripts/mailbend call mail_tag '{"folder":"INBOX","uids":[42],"uidvalidity":123,"keyword":"$MailBend_handled"}'
```

Use a single ASCII IMAP atom of at most 64 characters. The prefix
`$MailBend_` is case-insensitive and needs a nonempty suffix. The server
must list the keyword or `\*` in `PERMANENTFLAGS` in the selected mailbox.
If the server gives no permission, MailBend stops before STORE.

`tag_kept` is `true` when the flags read back for every changed UID show
the requested presence or absence. It is `false` when any readback disagrees
and `"unverified"` when evidence is incomplete. `tag_not_kept` lists UIDs
whose readback disagreed. Use `keyword` or `unkeyword` in `mail_search`
to find tagged or untagged mail.

In a 30 November 2026 iCloud check, one synthetic message retained the new
keyword after a fresh IMAP connection. The keyword was also absent after
removal and another fresh connection. Persistence across a UIDVALIDITY reset
remains untested.

## Tool discovery

```sh
scripts/mailbend tools
scripts/mailbend tools --names
scripts/mailbend tools mail_get
```

`tools` prints the available tool definitions as a JSON array. `tools --names`
prints only their names as a JSON string array, in the same order. `tools <tool>`
prints one JSON object identical to that tool's entry in the full array. Both
schema forms keep the existing CLI format, which omits `outputSchema`.

All three forms honor the current configuration. Read-only mode hides mutating
tools. Drafts-only mode hides `mail_send` but keeps `mail_reply` and
`mail_forward`, which can save drafts. Jev tools are available only when Jev is
enabled. Invalid `MAILBEND_READ_ONLY`, `MAILBEND_DRAFTS_ONLY`, or TypeSafe settings
conservatively list the read-only tools with Jev off, even though tool execution
would fail.

Discovery reads configuration without running tools, starting mail helpers,
reading credential files, or contacting servers. Enabling Jev still requires
an absolute `MAILBEND_TYPESAFE_KEY_FILE` path in the configuration, but discovery
does not open that file.

An unknown or unavailable tool name exits 2 with empty stdout and the fixed
stderr message `mailbend: unknown or unavailable tool`. Extra arguments are
usage errors. `--names` cannot be combined with a tool name.

## Output and status

`call` prints one JSON tool result on stdout after dispatch, followed by a
newline. A failed or partial tool prints its JSON result and exits nonzero.
CLI usage and input decoding errors print no tool result. Human diagnostics go to stderr.
`tools` and `diagnose` print JSON; `version` prints human-readable version text.
`mcp` uses its existing JSON-RPC stream and is not a one-result CLI command.

Tool results can add `error_code` and `retryable` beside the human-readable
`error`. The fields cover TLS helper failures, stale UIDVALIDITY, switch
refusals, and input schema or projection validation. `tls_verify` identifies a
mail server certificate verification failure. Other failures in the helper's
connection or TLS exit class use `connect`. Both have `retryable: false`.
A temporary authentication refusal can have `retryable: true` on a read.
Wait before trying the read again.
Treat a missing retry hint as a reason to inspect the result before retrying.
Numeric arguments that were clamped still use the same bounds.

Message summaries add `keywords` when present. Flags that already parsed
correctly keep their text encoding in `flags`, including an empty string for
bare `NIL`. Keywords containing `[` no longer corrupt the summary. A malformed
bracketed flag with a space, such as `a[b c]d`, may appear as two entries, `a[b`
and `c]d`.

In `diagnose`, `helper_contract_mismatch` is a failed IMAP or SMTP helper
check or a failed local platform check. Reinstall MailBend or rebuild the
core and helpers together. The report uses a fixed reason and omits helper stderr.

`setup --provider icloud --email <address>` prints iCloud configuration without
connecting or applying settings. Other provider names or an invalid email
address cause exit 2 with a refusal message. `setup --check` connects to the
configured servers and prints private local JSON that can include folder names.
Do not share that output.

| Exit | Meaning |
| --- | --- |
| 0 | The command completed successfully. Inspect the JSON result where applicable. |
| 1 | A tool failed or returned a partial result. This does **not** mean that nothing changed. |
| 2 | Usage, JSON, UTF-8, stdin size/read/open error, or a launcher with no available core/runtime. |
| 6 | The core cannot open inherited socket stdin. For `call`, use a pipe or file. For MCP, use the public launcher. |

These are the existing success/tool/usage/socket classes; no exit 3 is added.
Signals and other process/runtime failures can produce other nonzero statuses.
Never retry a write just because its exit status is nonzero. In particular,
`partial: true`, SMTP `smtp_outcome: "unknown"`, or interruption without a final
result can mean that a change happened. Check the mailbox or delivery outcome
before retrying. The separate never-retry exit class proposed in #116 remains
undecided pending the #81 error taxonomy.

## Input lifecycle

```mermaid
stateDiagram-v2
    [*] --> Opening
    Opening --> Refused: stdin cannot open
    Opening --> Collecting: pipe or file opened
    Collecting --> Collecting: bounded valid UTF-8 bytes
    Collecting --> Refused: read error, invalid UTF-8 or size above cap
    Collecting --> Validating: EOF and handle closed
    Validating --> Refused: unfinished UTF-8 or invalid JSON
    Validating --> Dispatch: one valid JSON document
    Dispatch --> Done: unchanged tool result and exit status
    Refused --> [*]
    Done --> [*]
```

This chart describes the CLI input adapter. It does not model the tool's mail
operations or prove the parser. Behavioral tests drive the actual launcher with
pipes, files, sockets, malformed inputs and the byte-cap boundaries.
