# Architecture

## Why IMAP + SMTP

MailBend uses password-authenticated IMAP for mailboxes and SMTP for delivery.
iCloud Mail is the default and live-tested profile:

- IMAP: `imap.mail.me.com:993`, implicit TLS
- SMTP: `smtp.mail.me.com:587`, STARTTLS
- login: the iCloud address and an Apple app-specific password

Other compatible providers use the same architecture with configured IMAP
and SMTP hosts and ports. IMAP requires implicit TLS. SMTP defaults to
STARTTLS; `MAILBEND_SMTP_TLS_MODE=implicit` opts into verified TLS before
any SMTP bytes. The port is configured independently, with no mode inference
or fallback. [OAuth is unsupported](#authentication-scope-retain-password-only-support). Both SMTP modes are synthetically tested;
other provider/account combinations have not been live-tested here. Live
iCloud results are in
[CLOUD_AGENT.md](CLOUD_AGENT.md#live-icloud-record).

## Diagrams

### Components and trust boundaries

The Bend core decides everything (which commands run, how they are
rendered, what the replies mean). `mailbend-tls` is the only code that
touches the password and the mail servers; `mailbend-attach`, which holds no
credentials, is the only code that opens attachment files, writes downloaded
attachments or opens the send counter; `mailbend-typesafe`, which never holds
the password, is the only code that reads the TypeSafe key and reaches
TypeSafe. `mailbend-stdio` adapts inherited socket stdin to a bounded pipe for
the fixed core in MCP mode. It reads no credentials, creates no sockets and
makes no JSON or mail decisions; see the [native contract](../native/README.md#mcp-stdin-adapter).

```mermaid
flowchart TB
  agent["AI agent (MCP client)"]
  cli["CLI: scripts/mailbend call / tools"]
  env[["Environment or agent secrets<br/>MAILBEND_EMAIL, MAILBEND_APP_PASSWORD"]]

  subgraph core["Bend core process: never reads the password"]
    direction TB
    main["main.bend<br/>MCP JSON-RPC server and CLI<br/>8 MiB line cap, envelope check"]
    json["src/json.bend<br/>strict JSON parser"]
    tools["src/tools.bend<br/>the tools: arguments, sessions, results<br/>read-only, drafts-only and Jev switches"]
    ops["src/ops.bend<br/>plan_* command plans<br/>the only way to build IMAP commands"]
    laws["LAWS.bend + PROOF.bend<br/>laws proven over the plans, the envelope, Jev requests and gates"]
    imap["src/imap.bend<br/>render script, parse transcript"]
    mime["src/mime.bend + src/codec.bend<br/>parse and compose MIME"]
    smtp["src/smtp.bend<br/>SMTP envelope, dot-stuffing"]
    jevb["src/jev.bend<br/>Jev facts, questions, requests, answers, gates"]
    secrets["src/secrets.bend<br/>local secret scan of outgoing mail"]
  end

  subgraph helper["mailbend-tls (Rust, rustls): the only reader of the password"]
    direction TB
    validate["Validate the whole script<br/>before connecting"]
    tls["TLS 1.2+, chain and host name verified<br/>login; login replies not forwarded"]
    lock["Lock-step: one command at a time<br/>stop at the first NO/BAD or unmet =EXPECT"]
  end

  subgraph reader["mailbend-attach (Rust)"]
    attach["no credentials: re-executes with an empty environment<br/>no procfs or sysfs files<br/>openat2 beneath the directory<br/>no symlinks, no .. that leaves it<br/>regular file within the byte budget"]
    save["save: a new file in the download directory<br/>apart from the attachment directory,<br/>not where files may be run<br/>O_TMPFILE, then linkat: never replaces"]
  end

  subgraph typesafe["mailbend-typesafe (Rust): the only reader of the TypeSafe key"]
    ask["re-executes with an allow-listed environment<br/>(no mail password)<br/>one POST to the fixed endpoint, verified TLS<br/>key redacted from answers"]
  end

  imapsrv[("IMAP implicit TLS<br/>default imap.mail.me.com:993")]
  smtpsrv[("SMTP verified TLS<br/>default STARTTLS smtp.mail.me.com:587")]
  files[("MAILBEND_ATTACH_DIR<br/>attachments off without it")]
  sends[("MAILBEND_STATE_DIR/sends<br/>daily send count")]
  downloads[("MAILBEND_DOWNLOAD_DIR<br/>downloads off without it")]
  tsapi[("TypeSafe HTTPS<br/>api.typesafe.ai/v1/systemone")]
  tskey[["MAILBEND_TYPESAFE_KEY_FILE"]]

  agent -- "MCP stdin" --> stdio["mailbend-stdio (Rust)<br/>bounded socket-to-pipe relay"]
  stdio -- "unchanged bytes" --> main
  main -- "MCP stdout" --> agent
  cli --> main
  main --> json
  main --> tools
  tools --> ops
  laws -. "proves" .-> ops
  ops --> imap
  tools --> mime
  mime --> smtp
  imap -- "IMAP script on stdin" --> validate
  smtp -- "SMTP envelope on stdin" --> validate
  validate --> tls
  tls --> lock
  lock <--> imapsrv
  lock <--> smtpsrv
  lock -- "transcript on stdout" --> imap
  tools -- "dir, path, bytes left of 25 MB" --> attach
  attach --> files
  attach -- "file bytes on stdout" --> tools
  tools -- "count: state dir, limit, day" --> attach
  attach --> sends
  tools -- "save: name, file bytes on stdin" --> save
  save --> downloads
  tools --> jevb
  tools --> secrets
  tools -- "request JSON (built by jev.bend) on stdin" --> ask
  ask -- "answer JSON on stdout" --> tools
  ask <--> tsapi
  env -. "read by the helper only" .-> tls
  tskey -. "read by this helper only" .-> ask
```

The password is in the environment of both processes (the core starts the
helper, which inherits it), but only the helper reads it; see
[Credentials](#credentials).

### A read (mail_get)

```mermaid
sequenceDiagram
  autonumber
  participant A as Agent
  participant C as Bend core
  participant H as mailbend-tls
  participant S as IMAP server
  A->>C: tools/call mail_get with uid
  C->>C: plan_get gives EXAMINE and UID FETCH with BODY.PEEK
  C->>H: rendered script on stdin
  H->>S: TLS handshake, verify chain and host name
  H->>S: LOGIN (reply consumed, not forwarded)
  H->>S: EXAMINE folder (read-only, no flag changes)
  S-->>H: untagged replies, UIDVALIDITY
  H->>S: UID FETCH uid with FLAGS, sizes and BODY.PEEK[] up to max bytes
  S-->>H: message as a literal, read as raw bytes
  H->>S: LOGOUT
  H-->>C: transcript on stdout, exit 0
  C->>C: parse transcript, then MIME: headers, text, attachment list
  C-->>A: JSON result with uidvalidity
```

### A change (mail_trash)

Changes to existing messages are pinned to the caller's UIDVALIDITY inside
the changing session. Move, trash and delete first run a read-only preflight
for server capabilities and folders; the diagram shows trash with MOVE.

```mermaid
sequenceDiagram
  autonumber
  participant A as Agent
  participant C as Bend core
  participant H as mailbend-tls
  participant S as IMAP server
  A->>C: tools/call mail_trash with uids and uidvalidity
  C->>C: refuse if MAILBEND_READ_ONLY or uidvalidity missing
  C->>H: preflight: CAPABILITY, LIST, EXAMINE folder
  H->>S: login, then the commands one at a time
  S-->>H: capabilities, folders with special-use, UIDVALIDITY
  H-->>C: transcript
  opt SPECIAL-USE advertised after authentication
    C->>H: plan_roles: LIST RETURN (SPECIAL-USE)
    H->>S: login, then extended LIST
    S-->>H: folder attributes
    H-->>C: transcript
  end
  C->>C: merge folders, resolve Trash, check MOVE or UIDPLUS and UIDVALIDITY
  C->>H: plan_trash: SELECT, =EXPECT UIDVALIDITY, UID SEARCH, UID MOVE
  H->>S: SELECT folder
  S-->>H: OK [UIDVALIDITY v]
  alt the folder has another UIDVALIDITY
    H-->>C: exit 5 before any change
    C-->>A: error: the UIDs are stale
  else it matches
    H->>S: UID SEARCH UID uids (which exist)
    H->>S: UID MOVE uids Trash
    S-->>H: OK
    H-->>C: transcript
    C-->>A: result with confirmed changes and any unknown UIDs
  end
```

With UIDPLUS, the fallback first runs `UID COPY`. A valid `COPYUID` receipt
from that tagged OK COPY supplies the only source UIDs eligible for cleanup.
A separate session rechecks UIDPLUS and the source UIDVALIDITY before
marking those UIDs `\Deleted` and running `UID EXPUNGE` on them. The fallback
requires UIDPLUS.

### A send with Jev on (mail_send)

A send passes the allowlist, the local secret scan and Jev's vetoes before
its envelope exists; a delete passes the same kind of gate
(`Jev.delete_checked`) before its plan exists. With Jev off, the scan and
the request are skipped and the envelope is the allowlist's.

```mermaid
sequenceDiagram
  autonumber
  participant A as Agent
  participant C as Bend core
  participant Y as mailbend-typesafe
  participant T as TypeSafe
  participant R as mailbend-attach
  participant H as mailbend-tls
  participant S as SMTP server
  A->>C: tools/call mail_send
  C->>C: schema check, switches, compose, allowlist
  C->>C: local secret scan (src/secrets.bend)
  alt a secret, or text the scan cannot read
    C-->>A: blocked, TypeSafe not asked, nothing sent
  else clean
    C->>Y: Jev request on stdin (header fields, attachment names, body only in body mode)
    Y->>T: POST /v1/systemone over verified TLS
    T-->>Y: typed answers
    Y-->>C: answers, or a failure
    C->>C: Jev.outbound_checked: a high veto or a failure gives no envelope
    alt blocked
      C-->>A: ok false, jev with decision blocked and reasons
    else proceeded
      C->>R: count: reserve one send (when a daily limit is set)
      C->>H: SMTP envelope on stdin
      H->>S: Verified TLS (STARTTLS or implicit), AUTH, MAIL FROM, RCPT TO, DATA
      H-->>C: transcript
      C-->>A: result with secret_scan and jev
    end
  end
```

Reads with Jev on fetch first, then ask TypeSafe in batches and add each
message's `jev` notes. A TypeSafe failure leaves the read working, marked
`unchecked`.

### Where each safety rule is enforced

| Rule | Enforced in | Checked by |
| --- | --- | --- |
| TLS chain and host name always verified | `native/mailbend-net/src/tls.rs` (rustls) | transport tests (bad CA, wrong host, expired, self-signed) |
| Only the helper reads the password; no output contains it | helper (login, login replies not forwarded) | transport cases 2 and 18, e2e output scan |
| Mutating command constructors cannot disappear from the write classifiers | `src/imap.bend` `effect`, `writes`, `any_writes` | universal `*_classifies_as_writing` laws for STORE, COPY, MOVE, EXPUNGE, APPEND, CREATE, RENAME, SUBSCRIBE, UNSUBSCRIBE and SELECT; `tests/formal/check-policy.py` rejects each reclassification |
| Reads never change mail (`EXAMINE`, `BODY.PEEK`) | `src/ops.bend` read plans | laws in `LAWS.bend`, e2e server log |
| Move and trash fallback cleanup requires a valid COPYUID receipt from the first session. It marks and expunges only the receipt's source UIDs. | `plan_move`, `plan_trash`, `plan_move_cleanup` | laws `move_first_session_never_expunges`, `trash_first_session_never_expunges`, `move_cleanup_without_receipt`, `move_cleanup_receipt_only` |
| Flagging changes exactly `\Flagged` and, for a colour, its three bits (a closed set, one pure colour-to-bits mapping), never `\Deleted` or an expunge; unflagging clears all of them; `colour_kept` is `true` only with every changed message's reported flags and PERMANENTFLAGS as evidence | `plan_flag`, `plan_unflag`, `colour_bits`, `colour_kvs` | laws `flag_never_deletes`, `flag_changes_only_flag_and_colour`, `flag_changes_exactly`, `unflag_clears_flag_and_colour`, unit test per colour, e2e kept / session-only / dropped / unverified cases |
| A label is a move, and creating or renaming a folder touches no message; a rename moves each subscription, subscribing new names before unsubscribing old ones | `plan_label` is `plan_move`; `plan_create`, `plan_rename`, the read-only folder scan before them | laws `label_is_move`, `label_creates_no_folder`, `create_changes_exactly`, `rename_changes_exactly`, `create_changes_no_mail`, `rename_changes_no_mail`, `rename_subscribes_each_moved_folder`, `rename_unsubscribes_each_moved_folder`, `rename_subscribes_before_unsubscribing`, `folder_plans_destroy_nothing`, `folder_scan_writes_nothing` |
| Folder tools never touch INBOX, role folders or `To Delete`, nest under no missing parent, and fail closed when the delimiter is unknown; `inbox/` is written as the listed INBOX; only `mail_triage` moves mail into `To Delete` or a folder inside it, `mail_move` and `mail_label` may move mail out of it but `mail_trash` may not, and no role override may name it or a folder inside it | `src/tools.bend` `*_problem`, `canonical_name`, `review_move_problem`, `review_trash_problem`, `invalid_override` | e2e `folder_*` cases (both delimiters) and `triage_protections` cases |
| A move cut off after its COPY may have run is `partial`, never an error implying nothing changed | `src/tools.bend` `partial_out`, `compact_copy_warning`, `Out.Partial` | e2e interrupted-label cases, MCP `isError` case |
| A flag change stopped once a store was acknowledged or sent unanswered is `partial`, listing the acknowledged and possibly-run changes; one whose search found no UID, or that stopped before any store, is a plain error | `src/tools.bend` `flag_cut`, `store_changes` | e2e refused, cut-off, absent-UID, unflag-cleanup and read-back cases |
| A helper that never started changed nothing; one that failed after starting, or was killed by a signal, may have (one classifier for flag changes, COPY-based moves and folder changes) | `src/policy.bend` `proc_of` (`ProcRefused` for the path refusal and spawn errnos), `helper_lost` | law `refused_helper_is_not_lost`; e2e relative, missing and killed helper cases. This does not forbid structured SMTP `Out.Partial` results with `not_sent` |
| Delete needs `permanently-delete` and UIDPLUS; the first `UID EXPUNGE` names the first `\Deleted` store's UIDs | `plan_delete` | laws `delete_needs_confirmation`, `delete_checks_uidplus`, `delete_expunges_only_marked`, `delete_expunges_given_uids` |
| Changes use the caller's folder and UIDVALIDITY, so stale UIDs never touch other messages | `SELECT` and the UIDVALIDITY expectation pin each changing session. The initial guard also issues `UID SEARCH`. Receipt-backed cleanup uses the COPYUID source UIDs and rechecks UIDPLUS and UIDVALIDITY. | laws `*_opens_callers_folder`, `*_is_pinned`, `*_pins_callers_uidvalidity`, e2e stale-UIDVALIDITY cases |
| UID commands preserve the supplied UIDs, flag and add or remove operation | `src/imap.bend` `cmd_str`, `uid_set`, `store_op`, `flag_name` | laws `uid_set_is_comma_joined`, `store_renders_exactly`, `copy_renders_exactly`, `move_renders_exactly`, `fetch_renders_exactly`, `search_renders_uid_search`, `guard_search_renders_exact_uids`, `select_renders_callers_folder`; mutation checks |
| No plain `EXPUNGE` | plans use `UID EXPUNGE` only | law `expunge_renders_uid_expunge`, e2e server log |
| Read-only mode refuses and hides every tool that changes mail; drafts-only mode refuses every send; `mail_classify` and `mail_triage` are refused and hidden unless `MAILBEND_TYPESAFE` is on; unclear switch values fail | `src/policy.bend` (`config_of`, `flag_value`, `refusal`, `sends`), `src/tools.bend` (`config`, `gated`, `offered_tools`), `Ops.listed` | laws `read_only_tools_are_exactly_thirteen`, `tools_listed_per_config`, `sending_calls_are_exact`, `read_only_refuses_writes`, `drafts_only_refuses_sends`, `jev_off_refuses_jev_calls`, `malformed_switch_is_bad`, all five `bad_*_rejects_config`; e2e (every mutating tool, `mail_triage` in read-only mode, switch values, tool lists with Jev off and on) |
| The TypeSafe key never shares a process with the mail password: it is read only from `MAILBEND_TYPESAFE_KEY_FILE` by `mailbend-typesafe`, which re-executes with an allow-listed environment; `MAILBEND_TYPESAFE_API_KEY` set fails every tool; the key is redacted from answers | `native/mailbend-typesafe` (`environment`, `settings`, `api`), `mailbend-io` `secret`, `config` in `src/tools.bend`, `mailbend-tls` refusal | Rust tests (allow-list, redaction, exit codes), e2e (`/proc/<pid>/environ` of the helper, key in the environment, echoed key, output scan) |
| Jev gets header facts and attachment names, and message text only with `MAILBEND_TYPESAFE_CONTENT=body` and `MAILBEND_TYPESAFE_ZERO_RETENTION=1`. With `MAILBEND_TYPESAFE_IMAGES` on, `mail_classify` may also send in-range PNG and JPEG parts, and no other tool does. `mail_classify` changes nothing and creates no folder | `src/jev.bend` (`state_of`, `cargo_of`), `src/image.bend`, `plan_classify` and `plan_part` (`EXAMINE`, `BODY.PEEK`, `BODYSTRUCTURE`) | laws `headers_state_has_no_body`, `state_images_on_headers_is_state`, `state_images_body_without_refs_is_state`, `cargo_of_without_images` (entries with no stills send a plain request), `entry_at_sends_no_images` (every entry the requests are built from has no stills), `classify_writes_nothing`, `fetch_items_never_set_seen`; CI check, on the code flattened to one line, that `Jev.entry_images`, the only def that gives an entry stills, has one caller, in `mail_classify`'s image path, and that the send gate's request is a plain cargo; unit tests; e2e recorded requests (classify with images on and off, the reads, `mail_get`, `mail_triage`), server log and state |
| Image admission takes at most four images and 1,572,864 stripped bytes; a supplied clear reference joins the corpus | `admit`, `bind_next`, `bind_admit`, `bind_use`, `bind_run` in `src/image.bend` | `image_bind_count_cap` and `image_bind_byte_cap` bound every actual production transition trace from the real initial room, including pending images and reversed output; the byte law requires exact U32 representation of used string lengths. Kernel-checked IO-arm wiring pins the runner to those transitions. `image_used_only_with_clear_ref` pins the supplied-token pure transition, not global uniqueness. Mutations reject production room reset/refund and IO-wrapper changes. Native fetch, randomness and final request assembly remain tested boundaries |
| Triage moves each message at most once, only into `To Delete` or an existing category folder it was given (never INBOX, a role folder or the source folder), creates no folder, and expunges only what it copied; it moves nothing unless every Jev request succeeded; `To Delete` needs a body-mode message with its whole text, no code veto (flagged or answered, read again just before the moves; attachments; under 30 days old; a sender with one From field whose exact address has no observed To/Cc/Bcc occurrence in a complete stored-Sent scan) and Jev's low keep answers and high disposability, asked in a request of its own | `Jev.verdict`, `Jev.filing`, `Ops.plan_triage` (guards its own destinations and repeats; the laws restate both independently), `t_triage` | laws `triage_moves_only_to_known_folders`, `triage_creates_no_mailbox`, `triage_one_move_per_message`, `triage_first_sessions_never_expunge`, `filing_matches_table`, `uncertain_changes_nothing`, `contact_plans`, `reread_flags_writes_nothing`; unit tests over every band, verdict and category; e2e per table row with and without MOVE, a Cc-only correspondent, two From fields, a message flagged during the call |
| A missing or malformed Jev answer reads as the cautious one; a refused request is split once, any other failure stops the call; a refused `mail_classify` request that carried images is first asked again without them, built from the entries before images were bound, and its images are reported `refused` | `src/jev.bend` (bands, picks), `ask_batch` and `image_answer` in `src/tools.bend` | laws `missing_answer_is_cautious`, `cargo_of_without_images`, unit tests, e2e against `tests/fake_typesafe.py` (401, 422, 429, 529, timeout, malformed, split, later-batch failure, an image TypeSafe cannot decode, a refused request with images, its retry refused too) |
| With Jev or `MAILBEND_SECRET_SCAN` on, a send passes a local secret scan (private-key blocks, well-known token prefixes, password lines, also when quoted; header fields, text parts and the header sections of attached or forwarded messages, decoded, then every other part's bytes best effort; at most 1,048,576 characters of text, then 1,048,576 bytes shared by those other parts in the order it reads them, 3 levels of forwarded messages, 8 of multipart nesting and 10,000 parts, any text it cannot read, a NUL included, blocking), followed by Jev's veto questions only when Jev is on; a delete needs UIDPLUS, passes the keep questions and plans only the UIDs Jev was asked about; a gate only takes the action away (the allowlist's envelope or the delete plan unchanged, or none), and TypeSafe failing blocks it; drafts are never gated | `Secrets.secret_scan` in `src/secrets.bend`; `Jev.outbound_checked`, `Jev.delete_checked` in `src/jev.bend`; `send_gated`, `delete_gated` in `src/tools.bend` | laws `send_veto_only_subtracts`, `delete_veto_only_subtracts`, `failure_blocks_outbound`, `secret_scan_blocks`, `outgoing_headers_state_has_no_body` (the pure wrappers only); CI check, on the code flattened to one line, that `S.outbound` is called only in `src/jev.bend`, `smtp_run` only once, `plan_delete` only through `delete_checked`, and no expunge is made outside `src/ops.bend` and `src/imap.bend`; unit tests (true and false positives, encodings, nesting, binary parts, the 1 MB bound); e2e (scan cases, recorded headers-mode requests, vetoes, TypeSafe down, dry runs, a UID taken during a delete) |
| With Jev on, reads add a `jev` object to each message. Each TypeSafe request gets one attempt. Large reads may need several batches, and a refused batch of two or more messages is split once into two smaller requests. `suspected_injection` and `injection_reasons` appear when the screen flags a message. The read still works when TypeSafe fails, with each message `unchecked`. | `annotated`, `ask_steps` and `ask_batch` in `src/tools.bend`, `Jev.annotation_jsons` | unit tests, e2e (reads, headers-mode requests, TypeSafe down) |
| Read projections select only text/HTML/selected-part content after Jev; budgeting preserves non-body fields, every selected summary and cursor, or rejects an impossible budget | `projected` in `src/tools.bend`, `src/response.bend` | laws `projection_keeps_nonbody`, `response_body_fields_are_exact`, `response_preserves_nonbody` cover per-field selection and preservation; `prefix_is_prefix`, `prefix_fits_allowance`, `prefix_whole_when_room` prove prefix structure and exact UTF-8 JSON-escape bounds through production escaping and U32 arithmetic; `json_serialized_bytes` proves actual JSON serializer/counter correspondence modulo 2^32, not nonoverflow or a whole-response allowance; list/result assembly, UTF-8 result bounds, CLI/MCP parity, Jev input equality and cross-page retries are unit/e2e tested |
| With an allowlist, a message goes only when every envelope recipient is allowed; the envelope has no other source | `S.outbound` in `src/smtp.bend`, `send_with` in `src/tools.bend` | laws `allowlist_refuses_unlisted`, `no_allowlist_is_unchanged`, CI grep for other envelope callers, unit and e2e allowlist cases |
| The daily send limit is reserved before SMTP and fails closed; no tool reads or changes the count | `mailbend-attach count` (`flock`, openat2), `reserve` in `src/tools.bend` | Rust tests (two concurrent processes), e2e at, below and over the limit |
| A configured stop folder blocks CREATE and RENAME before connecting, including dry runs. For other mutations, a listed stop folder or an unverified listing blocks dispatch. Offline previews for mark and flag tools and for sending with Jev off skip LIST | `configured_stop_folder_problem` in `src/policy.bend` and `mutation_problem` in `src/tools.bend` | Laws `configured_stop_folder_empties_create_plan` and `configured_stop_folder_empties_rename_plan` cover the pure refusal. CLI and MCP scenarios cover server traffic, LIST parsing, and routing |
| A draft save is exactly one APPEND of the message to the resolved Drafts name, with Draft and Seen flags and no other command | `plan_draft`, role resolution in `src/policy.bend`, draft dispatch in `src/tools.bend` | law `draft_is_exact_append`, role provenance and precedence proofs; e2e draft dispatch |
| A Sent copy is one `APPEND` to the resolved Sent folder, made only when a read-only search finds no copy; a failed copy does not fail the send | `plan_sent_copy`, `sent_copy` in `src/tools.bend` | law `sent_copy_only_appends`, e2e with and without server filing |
| Malformed send settings refuse every send, never read as off | `src/tools.bend` `sending_of` | unit and e2e cases |
| Attachments only from a dedicated `MAILBEND_ATTACH_DIR`, at most 32 and 25 MB | `mailbend-attach` (openat2, broad-directory and hard-link refusal, O_PATH type check), `src/tools.bend` budget | e2e (symlink, `..`, `/proc/self/environ`, `/`, home, `.ssh`, hard link, FIFO, count, budget) |
| Downloads are new files (mode 0600, never replacing one) only in a dedicated `MAILBEND_DOWNLOAD_DIR`, apart from `MAILBEND_ATTACH_DIR` and from directories whose files may be run; never in read-only mode | `mailbend-attach save` (`O_TMPFILE` + `linkat`, device and inode lineage, `PATH` entries), `local_name` in `src/mime.bend`, law `download_is_not_read_only` | Rust tests, e2e (every byte, existing file, names, overlap and alias, `~/.config`, `autostart`, `.ssh`, `PATH` and alias, killed helper, truncated fetch) |
| Message content cannot spoof a server reply | literals as raw bytes (helper and core) | transport and unit tests |
| Malformed MCP input is refused | `src/json.bend`, `main.bend` | unit tests, e2e MCP session |
| A thread holds only messages whose Message-ID, In-Reply-To or References name one of the IDs searched for, compared exactly after the substring `SEARCH HEADER`; never grouped by subject; at most two rounds. `bodies: condensed` peeks at most 65536 bytes and drops quote lines already kept earlier | `src/thread.bend` (`is_linked`, `next_ids`, `thread_order`), `plan_thread_search`, `plan_thread_headers`, `plan_thread_body` | laws `thread_plans_write_nothing`, `thread_body_writes_nothing`, `thread_body_peeks`, unit tests (order, missing parents, cycles, shared IDs, long References, condensed quote drop), e2e case-only match, deleted reply, two-round bound, long References |
| A dry run (`dry_run: true`) runs only the read-only checks the tool makes (the flag tools make none), then shows the IMAP lines, the SMTP sender, recipients and `sent_copy` intent, or file it would use, with messages and files as `<N bytes>`; it reserves no send and does not check the daily limit, saves no file and is refused in read-only mode | `preview_or_run` in `src/tools.bend` (every tool that is not read-only), `I.preview` | law `append_preview_hides_message`, unit tests, e2e (every such tool: server state and log, download directory, send counter, `mailbend-attach` calls; every tool listed as not read-only has a `dry_run` argument, with Jev off and on) |
| Folder roles resolve independently; uncertain targets never trigger guessed writes | `src/tools.bend` discovery and `src/policy.bend` resolution (`resolved_folders`, `resolved_role`), `src/ops.bend` discovery plans | law `resolved_role_names_selectable_folder` proves exact listed, selectable provenance; proofs of the precedence for every folder list in `tests/formal/role-folders.bend` (imported by `PROOF.bend`), their mutation check `tests/formal/check-role-folders.py`; local e2e partial-role, override, ambiguity and failed-discovery cases |

## Layers

```text
main.bend            CLI and the MCP stdio server (JSON-RPC lines)
src/providers.bend   reviewed print-only iCloud setup, prerequisites, and configuration rendering
src/diagnostics.bend redacted checks (network only when requested) and local-only setup folder suggestions
src/provider-report.bend finite provider-report vocabulary and role-resolution observations
src/mcp-protocol.bend MCP version metadata, envelopes and protocol limits
src/login-budget.bend pure session login reservations and retry timing
src/tools.bend       the tools: arguments, sessions, results
src/helper-contract.bend         versioned native helper launches and refusals
src/imap-transport.bend           IMAP helper budgets and read retry
src/helper-contract-version.bend contract number shared with the Rust helpers
src/policy.bend      pure switches, helper outcomes and role resolution
src/jev.bend         Jev (TypeSafe's model): message facts, questions, requests, typed
                     answers, the triage verdict, the filing table and the gates
src/filing-tree.bend direct-child menus and bounded path selection for opt-in triage
src/secrets.bend     the local secret scan of an outgoing message
src/otp.bend         sign-in mail detection, code redaction and forwarding admission
src/otp-read.bend    readable MIME detection and final masking of tool responses
src/otp-header.bend  separates header display phrases from identifiers for masking
src/otp-output.bend  applies the detector to tool results and errors
src/thread.bend      which fetched messages form a thread
src/thread-order.bend  pure ordering and parent selection for thread messages
src/awaiting.bend    exact later replies and complete absence evidence
src/contacts.bend    bounded stored-header identities, occurrence aggregation and incomplete coverage
src/brief.bend       deterministic primary groups and delivery signals preserving selected UID identity
src/ops.bend         operations and their IMAP command plans (the only way tools build commands)
src/imap.bend        command model, wire rendering, transcript parsing, modified UTF-7
src/copyuid.bend     command-scoped COPYUID selection and bounded destination UID parsing
src/folder-status.bend strict bounded folder discovery and status evidence for opt-in counts
src/arrival-poll.bend compares per-folder UIDNEXT and UIDVALIDITY with caller checkpoints
src/refresh-delta.bend bounded UID and MODSEQ evidence for checkpointed refresh
src/mime.bend        message parsing (headers, RFC 2047/2231, multipart) and composition
src/fold.bend        folded-history ranges, reconstruction and condensed thread lines
src/content-comparison.bend   decoded alternative and Gmail image-label comparison
src/content-signals.bend  read-time content observations, safe text rendering and attachment flags
src/html-entities.bend  generated named HTML5 references and legacy attribute names
src/html-font.bend    inline CSS font shorthand parsing for the visible-text reader
src/html-tree.bend    HTML element categories and scope for the visible-text reader
src/html-visibility.bend   browser-visible text and image labels from the shared tokenizer
src/clean-html.bend  opt-in HTML rendering, source-byte ledger and image counts
src/clean-ledger.bend  source-byte buckets shared by the renderer and the accounting proof
src/clean-link.bend  decoded attributes and offline link classification
src/clean-output.bend  clean body fields, attachment references and OTP-aware result rendering
src/unicode-words.bend  generated word-character and case-fold data for content comparison
src/unicode_tags.bend valid emoji tag sequences (generated by tools/gen-unicode-tags.py)
src/sections.bend    selected MIME part validation and extraction
src/nested.bend      opt-in bounded attached-message views and summaries, importing MIME but not sections
src/image.bend       image metadata and TypeSafe image request bounds
src/search-cursor.bend search pagination cursors and query binding
src/search-uids.bend command-scoped compact search evidence from SEARCH and ESEARCH
src/search-query.bend Boolean query parsing, typed search keys and relative date fallback
src/rules.bend        Inline rule validation and first-match evaluation over fetched candidates
src/smtp.bend        the SMTP envelope (dot-stuffing) and the recipient allowlist
src/codec.bend       UTF-8, base64, quoted-printable, charsets
src/charsets.bend    WHATWG charset labels and decoding indexes (generated by tools/gen-charsets.py)
src/json.bend        JSON values, parser and serialiser
src/schema.bend      MCP tool schemas (generated by tools/gen-schema.py)
src/message-metadata.bend  pure automation, list and unsubscribe header signals
src/sender-auth.bend  outer-header authentication provenance and sender signals
src/phishing-link.bend  bounded displayed-host and destination comparison
src/phishing-screen.bend  shared link coverage for whole messages and selected MIME parts
src/unicode-scripts.bend  Unicode Script checks for sender domains (generated by tools/gen-unicode-scripts.py)
src/response.bend    body projections and shared-result UTF-8 budgeting after annotation
LAWS.bend / PROOF.bend safety laws and their proofs
native/              the Rust helpers (native/README.md):
  mailbend-tls/        verified TLS, login, lock-step command execution
  mailbend-attach/     attachment reads and downloads, the send counter (no credentials)
  mailbend-typesafe/   the TypeSafe request, with the key from its file (no mail password)
  mailbend-stdio/      inherited socket stdin, bounded pipe and core supervision
  mailbend-net/, mailbend-io/, fuzz/
                       shared network and file code, parser fuzzing
```

A tool call builds a plan (a list of IMAP commands) in `ops.bend`, renders it
to a script, and runs it through `mailbend-tls`, which logs in, sends the
commands one at a time, stops at the first rejection, logs out, and returns
the transcript. The core parses the transcript into results. Tools that need
server facts first (capabilities, role folders, the original of a reply)
run a short discovery session before the action session.

## Credentials

The core never reads `MAILBEND_APP_PASSWORD`; only `mailbend-tls` does.
The helper drops and wipes its credential buffers after authentication,
before the first plan command. It does not forward the server's login
replies. This does not erase copies in library buffers or server replies.
`MAILBEND_APP_PASSWORD` stays in the helper's process environment and is
also inherited by the core. With `MAILBEND_PASSWORD_FILE` (absolute, a
regular file owned by the user, mode 600, no symlink in any path component),
the helper reads the password from that file instead, keeping it out of
every environment. Setting both is refused.

Before reading secrets, `mailbend-tls` and `mailbend-typesafe` set both
core limits to zero and disable Linux process dumpability. TypeSafe does
this after its environment-only re-execution. If either control fails,
the helper stops without reading a secret. These process-local controls
prevent core dumps, including piped crash collectors, and deny ordinary
same-user access to the helpers' `/proc/<pid>/environ`. They do not protect
against a privileged debugger. The launcher also sets a zero core limit
inherited by the core. That limit alone does not block every piped crash
collector or same-user environment read. The credential-free attachment
helper is unchanged.

### Authentication scope: retain password-only support

MailBend retains password-only authentication. The supported need is a small,
headless Linux connector for the existing iCloud app-password profile and
compatible password-authenticated IMAP/SMTP accounts. No OAuth provider or
account/tenant class is selected for an experiment. Accounts whose provider or
tenant requires OAuth remain unsupported; do not weaken that account's
security policy to make it fit MailBend.

This is a scope decision, not a claim that OAuth is incompatible with IMAP or
SMTP. There is no accepted OAuth-specific user need sufficient to justify
owning consent, token expiry, refresh coordination and revocation alongside
the current connector. The current authentication owners are
[`creds::load`](../native/mailbend-tls/src/creds.rs),
[IMAP `login`](../native/mailbend-tls/src/imap/session.rs) and
[SMTP `authenticate`](../native/mailbend-tls/src/smtp/session.rs).
The existing password profile and native boundaries remain authoritative.

The acceptable operational burden is manual provisioning, replacement and
revocation of a provider-accepted password by the operator, using the existing
[configuration instructions](../README.md#configure). On headless Linux,
provision the credential through the host's secret configuration or the
existing protected password file; any provider-side account setup happens
separately in the provider's interface. MailBend offers no OAuth consent URL,
device-code flow, token input or refresh service. Operators grant and revoke
access through their provider's credential controls; after revocation, replace
or remove the local credential as appropriate. Do not place credentials in
prompts, mail, tool arguments or logs. An OAuth-required account needs another
connector until a new scope decision is accepted.

Alternatives rejected for the current scope:

- **Externally provisioned short-lived OAuth tokens:** avoids maintaining an
  acquisition service inside MailBend, but still needs an explicit token input,
  expiry/failure contract and an operator-owned renewal mechanism. Passing a
  token through a password setting does not implement OAuth.
- **Maintained acquisition and refresh:** could reduce repeated operator work,
  but adds consent, scopes, refresh-token custody, concurrent refresh and
  revocation responsibilities. No daemon, database, helper or credential store
  is authorized by this decision.
- **Graph/EWS mail operations:** would change the protocol and policy boundary,
  rather than settle authentication. Product/mail policy stays in Bend;
  native code must not choose mail operations.

Reopening this decision requires a concrete user need and one named
provider/account/tenant class. Before implementation, the accepted design must:

- Compare external token provisioning with maintained acquisition and refresh.
- Identify which component acquires, reads, stores and refreshes every secret.
- Specify scopes, consent, revocation, headless setup, expiry, concurrent
  refresh and failure behaviour.
- Explicitly approve any changed storage or reader boundary.

Only the TLS/auth boundary may consume mail credentials.
Tokens must never enter Bend results, Jev, attachment tooling,
prompts or logs. An authentication failure must not silently fall back to a
weaker mechanism or bypass verified TLS.

No OAuth experiment or credential-flow implementation is accepted now. If one
is accepted later, its synthetic test contract must cover:

| Scenario | Required result |
| --- | --- |
| Expired, revoked or rejected token | Fail authentication before any mail operation; redact the credential and do not fall back to password authentication. |
| Refresh denied, unavailable or malformed | Fail closed with a safe diagnostic; no stale-token reuse or mail operation after failure. |
| Simultaneous refresh attempts | Coordinate deterministically under the approved ownership design, without stale overwrites or secret leakage; test the chosen concurrency contract. |
| Server lacks the selected OAuth authentication capability | Refuse the unsupported mechanism before sending its credential; no weaker fallback. |
| Server or token service echoes secrets, including encoded forms | No access token, refresh token or client secret appears in transcripts, diagnostics, tool results or logs. |
| Existing password profile | Preserve its authentication and safety contracts through regression tests. |

These are requirements for a future proposal, not tests claimed to exist or
pass today. A later implementation must run the
[contributor checks](../CONTRIBUTING.md#checks), including native, transport
and synthetic end-to-end tests. A live-provider test requires separate explicit
authorization; this decision requires no real-account access.

## Semantics

| Operation | Protocol |
| --- | --- |
| probe / list folders | `CAPABILITY` (after login) + `LIST "" "*"`; when SPECIAL-USE is advertised, a second discovery session requests `LIST "" "*" RETURN (SPECIAL-USE)`, even if ordinary LIST already marks some roles |
| search | `EXAMINE` + `UID SEARCH` (`CHARSET UTF-8` with literals for non-ASCII) |
| message summaries | `EXAMINE` + `UID FETCH (UID FLAGS INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER.FIELDS (...)])` |
| read | `EXAMINE` + `UID FETCH (... BODY.PEEK[HEADER.FIELDS (...)] BODY.PEEK[]<0.max>)` |
| new mail | `EXAMINE` + `UID SEARCH UID n+1:*`, filtered to UIDs > n |
| changes to existing messages | `SELECT`, then `=EXPECT * OK [UIDVALIDITY v]` checked by the helper. The initial guard issues `UID SEARCH UID <uids>`. With `uid_set`, command replies identify changes, and SEARCH absence below the previously observed UIDNEXT identifies missing UIDs. |
| mark read / unread | then `UID STORE +FLAGS.SILENT (\Seen)` / `-FLAGS.SILENT` for explicit lists, or non-silent STORE for `uid_set` |
| flag / unflag | then `UID STORE` for `\Flagged`; with a colour, one STORE per `$MailFlagBit0..2`, adding the bits of its index and removing the others (red has none); without one, no bit store. Unflag removes `\Flagged`, then all three bits. Explicit lists use silent STORE, and `uid_set` requests non-silent STORE replies. Then `UID FETCH (UID FLAGS)` reports the final flags, judged for a colour with SELECT's `PERMANENTFLAGS` (`colour_kept`, `colour_not_kept`). |
| move | `UID MOVE` when advertised. With UIDPLUS, `UID COPY` and a separate cleanup session that rechecks UIDPLUS and UIDVALIDITY, then sends `UID STORE` for `\Deleted` and `UID EXPUNGE` for the COPYUID-confirmed source UIDs. With neither capability, the call refuses. With `uid_set`, MOVE uses its COPYUID or cutoff, and fallback cleanup uses mapped EXPUNGE replies or an EXPUNGE cutoff to confirm removals. |
| trash | move to the resolved Trash folder using the per-role policy below |
| label | the move plan, into an existing folder that is none of the protected ones |
| create folder | `CAPABILITY`, `CREATE`, `SUBSCRIBE`, after a discovery session (`CAPABILITY`, `LIST`, `LSUB`) |
| rename folder | `CAPABILITY`, `RENAME`, a `SUBSCRIBE` of the new name of each moved folder that was subscribed, then an `UNSUBSCRIBE` of each old name |
| delete | confirmation word, then `CAPABILITY` + `=EXPECT-WORD UIDPLUS`, the guard, `\Deleted` + `UID EXPUNGE` of exactly those UIDs; else refused. With `uid_set`, mapped EXPUNGE replies or the command's cutoff confirm removals. |
| save draft / reply-as-draft / forward-as-draft | `APPEND` to the resolved Drafts folder with `(\Draft \Seen)` |
| send / reply / forward | MIME composition + SMTP over verified TLS |
| classify | `CAPABILITY` + `LIST` (the folders to choose among), then `EXAMINE` + `UID FETCH (UID FLAGS INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER.FIELDS (...)] BODYSTRUCTURE)`, with `BODY.PEEK[]<0.max>` too in body mode; then requests to TypeSafe through `mailbend-typesafe` |
| triage | as classify, plus read-only searches of Sent for mail to each candidate's sender and a second read of the candidates' flags; then one move plan per destination folder |

### Folder discovery and resolution

The Bend core merges ordinary and extended LIST entries by decoded mailbox
identity, preserving ordinary entries and their attributes. A failed extended
LIST remains an error; it never permits fallback to guessed folder names.
The TLS helper only executes the core's discovery plans.

Each role then resolves independently, by the precedence, overrides and
conventional names in the [README](../README.md#configure). There is no
substring matching, namespace guessing or mailbox creation. Resolving Sent
does not append sent mail there: SMTP delivery and provider filing are
separate.

Local e2e tests exercise partial metadata, extended discovery, all three
draft paths, advertised-role precedence, localised/nested overrides and
refusal of ambiguous, missing, unselectable or failed-discovery targets.
These tests use the fake TLS server, not a live provider.

### Other protocol details

- Capabilities are read after authentication, never assumed. IDLE is
  reported by `mail_probe` for a future watcher.
- Folders are IMAP mailboxes; names travel in modified UTF-7 and are shown
  decoded.
- Messages are addressed by UID. `mail_get_new` checkpoints on
  `folder + UIDVALIDITY + UID`, never on read/unread state; when UIDVALIDITY
  changes it reports `uidvalidity_changed` and restarts at 0.
- Composed messages are 7-bit: RFC 2047 encoded words for headers,
  quoted-printable text, base64 attachments. For SMTP-sent messages, Bcc goes
  only into the envelope; saved drafts retain the header.
- A plain `EXPUNGE` is never sent: it would also remove messages another
  client marked `\Deleted`.
- Changes to existing messages require the folder's `uidvalidity` and are
  pinned to it in the changing session itself (`=EXPECT` after `SELECT`); move, trash and
  delete also run a read-only preflight (`CAPABILITY`, `LIST`, `EXAMINE`)
  for capabilities and folders.
- The core starts the helper only from an absolute `MAILBEND_TLS_HELPER`,
  never from a path relative to the working directory.
- Attachments come only from `MAILBEND_ATTACH_DIR` (at most 32, 25 MB in
  total, reading stops at the first failure), read by `mailbend-attach`
  (from an absolute `MAILBEND_ATTACH_HELPER`) with `openat2` beneath that
  directory (no symlinks,
  no `..` that leaves it; the directory itself is opened by its canonical path without
  following symlinks) and checked on the opened descriptor. The directory
  must be dedicated: `/`, the home directory or one containing it, and one
  holding `.ssh`, `.gnupg`, `.aws`, `.config` or `.git`, or that is or lies
  inside a directory so named, are refused, as are
  files with a second hard link, devices and FIFOs.
- `mail_get_attachment` reads the message as `mail_get` does and refuses one
  larger than 25 MB, by its reported size or because its body fills the
  25 MB fetch, rather than save part of it. `mailbend-attach save`
  writes into `MAILBEND_DOWNLOAD_DIR`, which it refuses on the same grounds
  as `MAILBEND_ATTACH_DIR`, when it is, contains or lies inside
  `MAILBEND_ATTACH_DIR`, or when its files may be run (see
  the **Downloads** item in [native/README.md](../native/README.md#contract)). `PATH` reaches it as
  an argument, because the helper drops its environment.
- A `mail_get_new` checkpoint is a UID with its UIDVALIDITY: `since_uid`
  without `uidvalidity` is refused.
- `mail_get_thread` searches the message's folder, INBOX and the resolved
  Sent folder (each once; Sent is left out when it does not resolve) for
  the IDs the thread names (`UID SEARCH HEADER ... UNDELETED`, one session
  for every folder), fetches the summaries of the new UIDs, and keeps a
  message only when its own ID, In-Reply-To or References name one of those
  IDs exactly. It runs two such rounds at most, 50 IDs each, and only the
  last 50 References of a message count, so a long header costs no more.
  An ID that is not plain ASCII or is longer than 998 bytes is not searched
  for, so that no server refuses a search. The read fails when a folder's
  UIDVALIDITY changes between its sessions. Messages are ordered by
  INTERNALDATE (set by the server) and then UID; a message's parent is the
  one its In-Reply-To names, else the last one its References names. A
  cycle of parents in broken headers is cut at its newest message, and a
  message whose Message-ID another message also has gets no parent.
- Replies read the first 256 KB of the original. The result reports
  `quoted_original_truncated`, `quoted_bytes` and `original_bytes`, and a
  larger original also gets a note in the quote that it may be incomplete,
  so a partial quote is never mistaken for the whole message.
- Optional reply marking retains the original folder, UID and UIDVALIDITY
  before composing. Only an opted-in accepted send runs `plan_answered`.
  Its single Answered STORE and flags readback use the same identity fence.
  Follow-up failures are fields on the accepted result, not send failures.
  Missing or malformed readback stays unverified. Forward marking and flag
  permanence are not implemented.
- Saved drafts keep a `Bcc:` header (a mail client sends them later); sent
  mail never carries one, Bcc goes only into the SMTP envelope.
- Every tool call (MCP or CLI) is checked against the tool's input schema
  first: a value of the wrong type, an unknown argument name, an argument
  given more than once or a missing required argument is refused, never read
  as absent or defaulted (so `"as_draft": "true"` cannot fall back to
  sending, nor a reply go out with no body, and `"dry_run": false, "dry_run":
  true` cannot run for real while a client that keeps the last member reads
  a dry run).
- The MCP server accepts request lines up to 8 MiB and answers malformed
  JSON with `-32700`, a malformed JSON-RPC envelope with `-32600`, and
  tool `arguments` that are not an object with `-32602`.
- Search and new-mail fetch in a second session and require it to report
  the same UIDVALIDITY; reply and forward require the caller's
  `uidvalidity` to match the session that fetched the original.

## Default tool posture

The maintainer chose to retain full access to the standard tools on a fresh
install, including send and delete. Both safety switches default to off, and
Jev's tools require separate opt-in. An unrecognised value for either switch
fails closed by refusing every tool call and never reads as off. See the
[maintainer's decision](https://github.com/albertc71/MailBend/issues/119#issuecomment-7250227946)
and the [configuration guide](../README.md#configure).

## Safety laws

`LAWS.bend` states the invariants and `PROOF.bend` proves them;
`bend PROOF.bend` fails if any stops holding. The
[enforcement table](#where-each-safety-rule-is-enforced) names the laws
behind each rule, and
[What the proofs cover](../README.md#what-the-proofs-cover) says what they
leave to tests.

Fetch items are a closed type with no non-PEEK body item, so a read cannot
set `\Seen` by construction; the e2e suite also checks the server log.

## Transport boundary

See [native/README.md](../native/README.md) for the helper's contract: the
TLS rules, script format, output encoding, limits and exit codes.

System DNS is the default. The cloud launcher opts into fresh
DNS-over-HTTPS per helper process (the helper's own client in
`native/mailbend-net/`), while rustls still verifies the original mail
hostname and owns mail TLS. Numeric
connection overrides likewise never change SNI or the certificate identity.
No DNS result is stored on disk or in the long-running Bend MCP core. See the
[cloud recovery guide](CLOUD_AGENT.md) for resolver configuration and rebuilds.

## Bend notes

Bend 2 is total by default: no mutual recursion, recursion must
shrink an argument, and `match` only inspects parameters. Parsers are
therefore char-by-char state machines (structural on the input) feeding
explicit stacks. The MCP read loop and its supporting loop helpers use
`@unsafe`, as in Bend's own server demos, because the client determines the
session length. Running `bend main.bend`
checks and compiles on every start (~9 s); `scripts/install.sh` compiles a
native binary once (~1 min) that starts in milliseconds.
