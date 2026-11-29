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
Argument or input errors print no tool result. Human diagnostics go to stderr.
`tools` and `diagnose` print JSON; `version` prints human-readable version text.
`mcp` uses its existing JSON-RPC stream and is not a one-result CLI command.

In `diagnose`, `helper_contract_mismatch` is a failed IMAP or SMTP helper
check or a failed local platform check. Reinstall MailBend or rebuild the
core and helpers together. The report uses a fixed reason and omits helper stderr.

`setup --provider <name> --email <address>` prints configuration text on success,
without connecting or applying settings. Manual-only or unknown providers,
unsupported OAuth names, and invalid or unsupported email addresses exit 2 with
a refusal message and no configuration. `setup --check` connects to the
configured servers and prints private local JSON that can include folder names.
Do not share that output.

`hook claude-pretooluse` has a separate [client-side prompt contract](CLAUDE-HOOK.md).
It accepts one event of at most 64 KiB and exits 0 with either an `ask` envelope
or no output. Invalid input also produces `ask`, not the `call` error statuses.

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
