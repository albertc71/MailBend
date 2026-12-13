# MailBend

[![CI on main including kernel proofs](https://github.com/albertc71/MailBend/actions/workflows/ci.yml/badge.svg?branch=main&event=push)](docs/LAWS.md)

MailBend lets an AI agent work with your email through the command line or an
[MCP client](docs/MCP_CLIENTS.md). Find a message, follow the conversation
across folders and save a reply in Drafts for review. You choose whether the
agent can change mail or send it, and which recipients it can reach.

![MailBend searches for Bob’s quarterly report, reads the text without marking it seen and finds the reply in Sent Messages.][read-search]

[Explore the tools](#what-it-can-do) · [Install on Linux](#install-linux) ·
[Configure an account](#configure) · [Use the CLI or MCP](#use)

MailBend connects over IMAP and SMTP on Linux. It uses password login, not
OAuth. [iCloud Mail](docs/PROVIDERS.md#icloud-mail) is the default and
live-tested profile. See [other providers](docs/PROVIDERS.md) and
[known limits](#known-limits).

The core uses [Bend 2](https://github.com/bendlang/bend),
with pure-function safety rules proven for every input. <!-- claim:read-plans --> <!-- claim:move-delete-plans --> <!-- claim:send-allowlist --> <!-- claim:jev-gates -->
[What the proofs cover](#what-the-proofs-cover) explains which decisions
those rules check and where native I/O begins.

**Get started**

On x86-64 Debian or Ubuntu, run these commands from a directory you own:

```sh
sudo apt-get install -y build-essential clang ca-certificates curl git
git clone https://github.com/albertc71/MailBend.git && cd MailBend
scripts/install.sh --install-bend --install-rust
```

1. [Configure your account](#configure). Start with `MAILBEND_READ_ONLY=1`.
   For iCloud, [print a sample configuration](#print-a-provider-configuration)
   before adding your app-specific password.
2. Run `scripts/mailbend diagnose` to check local settings without connecting.
   When ready to sign in, run `scripts/mailbend call mail_probe`.
3. [Try a search](#use) or point your MCP client at `scripts/mailbend mcp`.

**Update an installation**

For a healthy compiled installation, follow the [upgrade guide](docs/OPERATIONS.md#upgrade-without-mixing-versions).
Rebuild from reviewed source and start new MCP sessions. Running sessions
keep the generation they started with. For an older interpreter installation,
use a [clean checkout](docs/OPERATIONS.md#migrate-or-recover-in-a-clean-checkout).

## Why MailBend

- **Pure-function safety rules are proven, not just tested.** <!-- claim:read-plans --> <!-- claim:move-delete-plans --> <!-- claim:send-allowlist --> <!-- claim:jev-gates -->
  [LAWS.bend](LAWS.bend) states the rules and `bend PROOF.bend` proves them
  for every input: read plans cannot change mail; move and trash plans never
  expunge before copying; permanent-delete plans require the confirmation
  word; an SMTP recipient allowlist refuses the entire envelope if any
  recipient is unlisted; and optional Jev gates can only remove a send or
  delete, never change it (Jev is TypeSafe's model; see [Jev](#jev-optional)). See
  [What the proofs cover](#what-the-proofs-cover).
- **Stale UIDs never touch other messages.** Every change is pinned to the <!-- claim:uidvalidity -->
  folder's UIDVALIDITY inside the same IMAP session that makes it.
- **The agent-facing core never reads the password.** The core is written in
  [Bend 2](https://github.com/bendlang/bend); only the Rust TLS helper
  `mailbend-tls` reads the mail password, and only `mailbend-typesafe` reads
  the TypeSafe key, so the password and the key never share a process.
- **Attachments come from one sandboxed directory.** `mailbend-attach` holds
  no credentials and opens files with `openat2`; the end-to-end tests try
  symlinks, `..`, `/proc/self/environ`, hard links and FIFOs.
- **Switches fail closed.** Read-only and drafts-only modes refuse and hide
  the tools they forbid, and an unrecognised value fails every tool instead
  of reading as off.
- **Small to run.** Each tool call runs one or a few short sessions; MailBend
  needs no background daemon or database. Optional daily limits use local counters.
- **Live-tested on iCloud.** Reading, moving, deleting, drafts and sending
  [passed on a real iCloud account](docs/CLOUD_AGENT.md#live-icloud-record)
  with the earlier helpers, and the current Rust helpers have passed the
  [live checklist](docs/CLOUD_AGENT.md#live-icloud-checklist).

For shareable setup checks, run `scripts/mailbend diagnose` (local only), or
explicitly opt into network checks with `scripts/mailbend diagnose --imap --smtp`.
SMTP diagnostics authenticate without sending mail, including in read-only or
drafts-only mode. See [setup diagnostics](docs/CLOUD_AGENT.md#redacted-setup-diagnostics).
Add `--report` for an opt-in [redacted provider report](docs/PROVIDER-REPORTS.md).

## What it can do

The clips show selected inputs and results from the CLI and MCP, formatted
for readability. Local test servers stand in for the mail provider and for
[Jev](#jev-optional), the optional TypeSafe model. Run `scripts/mailbend tools`
for full argument schemas or jump to the [tool reference](#tool-reference).

| Connect and check access | Catch up on the inbox |
| :--- | :--- |
| ![Print read-only iCloud settings, check both logins, inspect TLS and list folder counts.][connect] | ![Read two messages at once, fetch arrivals from a checkpoint, group unread mail and refresh flags.][catch-up] |
| **Find people and follow up** | **Work with files and drafts** |
| ![Look up Bob in Sent, compare sent and received counts, and find a message awaiting a reply.][people] | ![Download notes.pdf, attach a file to a new draft and save a reply and a forward in Drafts.][drafts] |
| **Change flags and tags** | **Organize folders** |
| ![Mark a message read and unread, set and clear a flag, then add and remove a keyword.][flags] | ![Create Reports, rename it Finance, move a report there and label another message by moving it to Work.][folders] |
| **Archive, trash or preview deletion** | **Preview automatic filing** |
| ![Move mail to Archive and Trash, then preview a permanent deletion without running it.][filing] | ![Preview a rule, classify a receipt and preview Jev-assisted triage using a test service.][rules] |
| **Limit what an agent can do** | **Control outgoing mail** |
| ![List read-only tools through MCP, refuse a move and a send, and redact a sign-in code.][access] | ![Block a secret and an unlisted recipient, accept one test send, then refuse another at the daily limit.][sending] |

[read-search]: docs/media/read-search.webp
[connect]: docs/media/connect.webp
[catch-up]: docs/media/catch-up.webp
[people]: docs/media/people.webp
[drafts]: docs/media/drafts.webp
[flags]: docs/media/flags.webp
[folders]: docs/media/folders.webp
[filing]: docs/media/filing.webp
[rules]: docs/media/rules.webp
[access]: docs/media/access.webp
[sending]: docs/media/sending.webp

### Tool reference

"Changes mail" says what a call can change;
"Jev" says what Jev does in that call when `MAILBEND_TYPESAFE` is on. With
Jev off, no tool asks it.

| Tool | What it does | Changes mail | Jev |
| --- | --- | --- | --- |
| `mail_probe` | Verified TLS login, server capabilities, role folders, storage quota | no | — |
| `mail_list_folders` | Mailboxes/folders with advertised special-use attributes | no | — |
| `mail_search` | Search one folder by structured criteria or a Boolean query, newest first | no | adds notes |
| `mail_get` | Read one message: headers, text, HTML with link targets, attachment list | no | adds notes |
| `mail_get_many` | Read prefixes for up to 20 messages from one folder in a single fetch | no | adds notes |
| `mail_get_new` | Messages after a `UIDVALIDITY + UID` checkpoint | no | adds notes |
| `mail_brief` | Bounded metadata groups, arrival checkpoint and stored-Sent contact evidence | no | adds notes |
| `mail_refresh` | Bounded flags and presence refresh for known UIDs | no | — |
| `mail_get_thread` | The [conversation](docs/THREADS.md) of a message from its folder, INBOX and resolved Sent and Archive, linked by message IDs, never by subject | no | adds notes |
| `mail_awaiting_reply` | Bounded Sent reply tracker with exact IDs and explicit unknown coverage. Opt-in list and automated Sent-candidate exclusions; replied still includes self-follow-ups, auto-replies or bounces | no | no |
| `mail_contacts` | Bounded Sent contact candidates and a human-reviewed allowlist value. Ambiguous names return every sampled match | no | no |
| `mail_correspondents` | Exact observed Sent recipient and per-folder received counts within an explicit window | no | no |
| `mail_classify` | For up to 50 messages, which existing folder each belongs in and whether it needs a reply, an action or attention | no | decides (listed only with Jev on) |
| `mail_triage` | File up to 50 messages, each at most once: into the folder Jev chose with high confidence, or into `To Delete` for you to [review](docs/JEV.md#mail_triage-and-the-to-delete-folder) | yes | decides (listed only with Jev on) |
| `mail_apply_rules` | Preview or apply caller-supplied [inline rules](#apply-inline-rules) | yes | — |
| `mail_get_attachment` | Save one attachment of a message as a new file in `MAILBEND_DOWNLOAD_DIR` (the message stays unread) | writes a file | — |
| `mail_mark_read` / `mail_mark_unread` | Add / remove `\Seen` | flags | — |
| `mail_flag` / `mail_unflag` | Add / remove `\Flagged`; `mail_flag` can set an Apple Mail `colour`, `mail_unflag` clears it | flags | — |
| `mail_tag` / `mail_untag` | Add or remove one [MailBend keyword](docs/CLI.md#tagging-messages) on up to 50 UIDs | flags | — |
| `mail_move` | Move to a named folder or the resolved Archive or Junk folder | yes | — |
| `mail_archive` | Move to the resolved Archive folder | yes | — |
| `mail_label` | Move into an existing label folder (a label is a folder; one copy, `uidvalidity` required) | yes | — |
| `mail_trash` | Move to the resolved Trash folder (recoverable) | yes | — |
| `mail_delete` | **Permanent** delete; needs `"confirm": "permanently-delete"` and the folder's `uidvalidity`; on Gmail only in Trash or Spam; with Jev on, at most 50 UIDs | yes | can block |
| `mail_create_folder` | Create and subscribe to a folder: the only tool that creates a mailbox | yes | — |
| `mail_rename_folder` | Rename a folder with its subfolders; the subscriptions of the moved folders follow | yes | — |
| `mail_save_draft` | Compose into Drafts (with attachments) | yes | — |
| `mail_send` | Compose and send over SMTP (to/cc/bcc, attachments) | sends | can block |
| `mail_reply` | Reply or reply-all, threaded; or save as draft (needs `uidvalidity`) | sends | can block a send, not a draft |
| `mail_forward` | Forward with the original attached; or save as draft (needs `uidvalidity`) | sends | can block a send, not a draft |

Read tools open folders with `EXAMINE` and fetch with `BODY.PEEK`, so reading
never marks mail as read. Tools that change messages take the `uidvalidity`
that came with the UIDs and report which UIDs were `changed` or `missing`.
Run `mail_search` with `"projection": "uids"` to get `folder`, `uidvalidity`,
`count`, and a compact `uid_set`. Pass the same folder and UIDVALIDITY and use
`uid_set` in place of `uids` for move, archive, label, trash, permanent delete,
mark read or unread, flag, and unflag. Compact sets accept up to 500 UIDs,
and Jev-reviewed deletes accept up to 50.
The stop folder and daily change budget also apply. Compact dry runs include
the set and count alongside the IMAP commands. Explicit UID lists, including
the lists used by `mail_tag` and `mail_untag`, use the same reporting code as
before compact UID sets. The fallback warning below applies when COPYUID is
missing, malformed, or names a UID outside the request.

With `uid_set`, MailBend reports UIDs as `changed` only when the mutation
replies identify them. It requests UID-bearing flag updates with non-silent
STORE, uses COPYUID for copies, and maps EXPUNGE sequence numbers to UIDs
known in that session. A `MESSAGELIMIT` cutoff takes precedence over flag
notifications, identifies processed or skipped UIDs, and stops later commands
in the compact plan. A flag notification alone cannot confirm a change on an
interrupted STORE. A UID is `missing` only when it was absent from the guard
SEARCH and below the UIDNEXT
observed before that SEARCH. Other unresolved UIDs are `unknown`. Check the
mailbox before retrying a partial result.

On servers without `MOVE`, the first session copies the messages. Move,
archive, label, and trash use one extra IMAP login for cleanup. MailBend reopens
the source at the same UIDVALIDITY and limits STORE and UID EXPUNGE to the UIDs
confirmed by that COPY's `COPYUID` response.
The dry run shows the COPY plan. Without a usable receipt it keeps the
originals and returns a partial-move warning. With `uid_set`, a partial fallback
result also reports `copied`, `deleted_flag_set`, and `removed` evidence.
Check the destination before retrying a partial move.

For `mail_move`, pass a folder name as `destination` or pass
`destination_role` as `"archive"` or `"junk"`. Role moves require a
resolved selectable folder and refuse when the role is unresolved.
When the server confirms the destination UIDs for the exact requested UID set,
`mail_move`, `mail_archive`, `mail_label`, and `mail_trash` return `moved` entries with
`uid` and `new_uid`, plus the destination folder's `uidvalidity`. Use the
`new_uid` and that `uidvalidity` for subsequent calls in the destination.
`mail_triage` reports these fields in each result under `moves`. A move
without a confirmed mapping reports `destination_uids_unavailable` with
the reason. A tagged `NO` response to UID MOVE reports `partial: true` when the
server first supplies verified destination pairs for UIDs named in the command.
Check both folders before retrying a partial move.
`scripts/mailbend tools` prints each tool's full description and schema.

Whole-message `mail_get` reports `hidden_unicode` when at least one count is
nonzero. It counts `tag`, `bidi`, and `zero_width` in the decoded `subject`,
the decoded `from` field as returned, and the readable text in the fetched
message prefix. The counts cover those fields before response projection or
output truncation. Reads count the entire Unicode Tags block, U+E0000 through
U+E007F. Outgoing tag counts and policy use the assigned tag characters,
U+E0001 and U+E0020 through U+E007F. LRM and RLM count in both `bidi` and
`zero_width`.

`mail_get` reports `text_charset` and `text_decoding` for the part that
supplies `text`. The first nonempty plain-text part wins, otherwise the
first nonempty HTML part supplies the rendered text. If both are empty,
the fields describe the first empty plain-text part or, if there is none,
the first empty HTML part. A message with no readable part omits both
fields. They describe the fetched prefix before projection and response
truncation.

`text_charset` is the canonical WHATWG name for the label (UTF-8 by default)
or the original label if unknown. For a UTF-16-labelled part with a BOM,
`text_charset` reports the resolved label while decoding follows the BOM.
`text_decoding` is `exact` when the decoder lost no bytes,
`lossy` when it encountered malformed text, and `unsupported` when it used a
fallback. These fields describe charset decoding. See `truncated` and the
response budget fields for fetch and output limits.

Whole-message reads also report `content_signals` when they find C1 controls,
ISO-2022 escape starts, text hidden by supported inline CSS declarations, or
different word sets in the plain and visible HTML representations. The
comparison decodes semicolon-terminated named references in HTML, folds
Unicode case, treats punctuation as a word boundary, and discounts plain-text
link URLs that accompany a label or appear in angle brackets, including when
sentence punctuation follows the bracket. A Gmail `[image: ...]` label
matches the normalized word set of a visible image's alt text. Gmail
image matching builds one index and runs in linear time in the decoded
plain and HTML sizes, with at most 1,024 characters scanned per marker.
The compiled test checks the default 256 KiB `max_bytes` budget.
Inline detection recognizes
`display:none`, simple zero opacity and zero font-size values, hidden visibility,
and large negative pixel offsets on absolutely or fixed-positioned elements.
The offscreen state follows in-flow descendants. Text in absolutely or
fixed-positioned descendants is checked against their own supported offsets.
It tracks inherited font size and visibility for up to 256 open elements.
Beyond that depth it cannot tell which elements close, so it fails closed:
the rest of the HTML counts as hidden, including visible text after the
deep elements close, and no image there counts as visible.
Zero font size hides text and preserves visible images. Font shorthand
updates size in declaration order for supported numeric sizes and keywords,
including system fonts. Invalid shorthand leaves the earlier declaration in effect.
Before selecting a font-size declaration, the parser discards unitless nonzero
sizes and negative lengths and percentages in the supported syntax. It accepts
unitless zero with either sign.
Inline styles are parsed after decoding semicolon-terminated HTML references.
The visibility check resolves `smaller`, `larger`, percentages, and local
font units against the parent font. It resolves `lh` against the parent
line height and root-relative units against the explicit `html` root's font
or line height. HTML fragments use the initial root metrics. A unitless
line-height factor or `normal` follows each element's font size. Lengths
and percentages inherit their computed line height.
For ordinary elements in this inline-only model, winning `revert` and
`revert-layer` declarations leave font size, line height, and visibility to inheritance.
`inherit` and `unset` also inherit. `initial` resets font size to `medium`
and line height to `normal`, or restores `visible` for visibility.
Malformed formatting that a browser reconstructs and text that a browser
moves outside a table can have different visibility in the safe view.
Whitespace-only hidden runs contribute zero bytes. Up to 200
hidden bytes before the first visible text are reported locally as
`preheader_bytes` when visible text follows. Those bytes are excluded from
`hidden_html_bytes` and the new Jev signals. The detection ignores
stylesheets. The default read preserves decoded content.
Pass `"view": "safe"` on a whole-message read to remove hidden
characters from displayed address headers, the subject, date, readable
text and attachment names. It uses visible text for HTML-only mail and
replaces source HTML with an escaped text view without remote resources.
`safe_view` reports the
characters removed per field, the hidden HTML and preheader text bytes and the original
HTML byte length when HTML was replaced.

Attachment entries and `mail_get_attachment` results, including dry runs,
carry `risk_flags` when a decoded source filename or MIME type indicates
a deceptive double extension, a right-to-left override, an executable or
script, HTML or SVG, macro-enabled OOXML, or an archive. The flags describe
the source attachment even when the caller saves it under a different name.

For large MIME messages, `mail_get` accepts `section: "list"` to discover
parts without reading their bodies, `section: "text"` or `"html"` for the
first inline part of that type, or a numeric section such as `"2.1"` from
the list. Supply the folder, UID and its `uidvalidity` from a prior search.
Selected reads return `content`, `content_encoding`, `content_type`, `section`
and `complete`. For text media, `content_encoding` is `text` and the
decoding fields describe that part's `content`. Other media return base64
without the decoding fields. Selected reads fail explicitly if
the encoded part does not fit `max_bytes`, its
metadata changes, or transfer decoding is incomplete. Results explicitly mark
`scope: "selected_part"` and `message_complete: false`. Jev annotations respect
the configured headers/body mode and use only selected text, marked partial;
they do not fetch unrelated bodies. Omit `section` for the original whole-message
prefix. Metadata-only `section: "list"` does not request annotations.

`mail_get_attachment` also accepts a listed numeric `section` and
`uidvalidity` instead of `index`. It fetches only that part, even when another
attachment makes the message exceed 25 MB. The encoded part must be smaller
than the existing 25 MB fetch window, and only a complete decoded file can
be saved. Sandbox isolation and no-overwrite behavior are unchanged. Section
IDs are IMAP MIME paths scoped to the folder, UIDVALIDITY and UID; rediscover
them after any identity change. Nested multipart paths follow wire order;
by default, a `message/rfc822` attachment is one opaque part containing the complete
attached message. `nested_message` opens one, and `attached_message_headers`
summarizes each one in a whole-message read (see below). Legacy `index` remains the zero-based attachment order
reported by the whole-message `mail_get`; it is not a section number.

The former `mail_get` argument `facts` is no longer supported. Remove it
from requests, including `facts: false`. Unknown arguments are rejected before
mail or TypeSafe access. Results no longer include `facts` or `facts_scan`.
Meeting URLs remain unchanged in ordinary message text and HTML.

For several UIDs from the same folder, use `mail_get_many` with that folder's
`uidvalidity` and up to 20 distinct `uids`. It returns whole-message prefixes
in request order, with a separate `missing_uids` list. The fetch uses one IMAP
login. With Jev enabled, annotations share the usual separate folder discovery.

`max_bytes` limits each prefix and defaults to 262144. The UID count multiplied
by `max_bytes` must fit within 16 MiB. Each message has the fields of `mail_get`
with its default view and the same projection, including any hidden-content report.
The shared `max_response_bytes` defaults to 16 MiB and applies to the
whole result, including its budget notice. If the projected batch is too large,
retry with fewer UIDs or a smaller projection.

### Apply inline rules

`mail_apply_rules` takes a source `folder` (default `INBOX`) and either a
`since_uid` checkpoint or a `query` selecting candidate messages. Use
`since_uid: 0` to start at the oldest UID. It scans up to 50 candidates in
ascending UID order and returns `more`, `uidvalidity`, and `next_since_uid`.
Pass that `uidvalidity` with the next checkpoint to catch a recreated mailbox.
A query that finds more than 50 candidates must be narrowed.

Provide up to 10 inline `rules`, each with a `name`, Boolean `match` query,
and `action`. The first match wins. Actions are `archive` (the resolved
Archive folder), `move` (requires `destination`), `mark_read`, and `flag`.
Move destinations must be existing selectable folders. Rules cannot move
mail to the source, INBOX, To Delete, or protected role folders. A move
can explicitly name the resolved Archive or Junk folder. For both preview
and execution, `move` and `archive` require a unique selectable source in
the server's mailbox listing. Use the listed source name, with any casing
accepted for INBOX. MailBend checks all destinations before running any
action. <!-- claim:inline-rule-destinations -->

Rule matches use fetched headers and flags. The server evaluates date and
size criteria against the candidate page using the same search keys and
relative-date fallback as `mail_search`. `text:` matches decoded header
values. `body:` searches decoded readable message text,
including rendered HTML. A body rule requires complete messages of up to
262,144 bytes. Use `older_than:30d is:read NOT is:flagged` with `archive`
to file seen, unflagged mail older than thirty days.

`dry_run` defaults to `true`. The result lists each rule's matched UIDs
and, after a live call, the evidence for each attempted action. A refusal
before any action changes mail returns the underlying error. When an action
may have changed mail, `partial: true` preserves the incoming checkpoint.
Inspect `attempts` and the affected folders before retrying. Preview checks
move capabilities and never sends a change command. <!-- claim:inline-rules -->

### Sender authenticity

Whole-message `mail_get` and `mail_get_many` include a `sender` object for each
message. Set
`"include_sender": true` on `mail_search`, `mail_get_new`, `mail_brief` or
`mail_get_thread` to include the same header facts on summaries.
The object gives the display name, address and domain from a single readable
`From`, along with Reply-To and display-name address differences, Punycode
labels, and labels mixing Latin, Greek or Cyrillic scripts as classified
by the Unicode 17.0.0 Script property. A null signal means the necessary
evidence was unavailable.
`display_name_address_differs` compares the full address case-insensitively,
including the local part.

MailBend accepts SPF, DKIM, DMARC and ARC verdicts only from an outer
`Authentication-Results` field above the first `Received` field and with an
exact `MAILBEND_AUTHSERV_ID` match. <!-- claim:sender-authentication-service -->
Leave the setting empty until the
authentication service for the mailbox has been verified. The iCloud value
and inbound header handling are unverified. Missing or conflicting verdicts
are `unverified`. A read must contain the complete outer header block within
the first 65,536 characters. Every SPF, DKIM and DMARC result requires an exact
match between the visible From domain and `smtp.mailfrom`, `header.d` or
`header.from`, respectively. A missing or different domain makes that result
`unverified`.
`from_aligned` reports DMARC pass or fail only when its `header.from` names the
visible From domain. A pass covers domain-level evidence only.

Read results have `first_contact: null`. Jev receives no `sender` object by
default. `MAILBEND_TYPESAFE_SENDER=1` opts in to sharing derived sender facts
with Jev, including any first-contact evidence from triage's existing Sent
lookup. `include_sender` only controls what the read returns to the caller.
See [what leaves the machine](docs/JEV.md#what-leaves-the-machine).

### Compact read responses

`mail_get`, `mail_search`, `mail_get_new`, `mail_brief` and `mail_get_thread` accept optional
`projection` and `max_response_bytes`. With neither argument, their existing
results stay unchanged, including `mail_get`'s decoded HTML.

| Projection | Returned body fields |
| --- | --- |
| `full` (default) | `text` and `html` |
| `text` | `text` only |
| `html` | `html` only |
| `metadata` | Neither body field |
| `clean` | Readable text and offline link evidence for `mail_get` and `mail_get_many` |

The standard projections select body fields. List reads already return summaries.
Headers, attachments, identifiers, UIDVALIDITY, completeness and Jev results
remain intact. `html_available` still describes the fetched message, even
when the projection omits its HTML. Projection does not change what is
fetched or what Jev inspects.

`max_response_bytes` (1–16777216, no default limit) bounds the shared result
JSON's **UTF-8 bytes**, including JSON quotes and escaping. The CLI's final
newline and MCP's outer envelope, string escaping and any duplicate structured
content are outside this budget. This is not a token limit. The result is
projected once before CLI/MCP serialization.

```sh
scripts/mailbend call mail_get '{"uid":42,"projection":"text","max_response_bytes":8192}'
```

Opting in adds `response`: its `projection`, `max_bytes` (0 means no output
budget), `budget_scope: "result_json_utf8"`, `output_truncated` and
`request_more` describe the result. A budget shortens `text` first, then gives
any remaining room to `html`, cutting only at Unicode scalar boundaries.
HTML may consequently end inside a tag; it remains untrusted content.
`response.output_truncated` reports budget shortening; the existing `truncated`
field still reports an incomplete **fetch**. Selecting metadata or omitting a
body by projection never makes a truncated fetch complete. To retrieve more,
select `full`, raise `max_response_bytes`, and raise the fetch `max_bytes` if
`truncated` is true.

Use `projection: "clean"` on a whole-message read to render its decoded HTML
as text when available. This uses the HTML alternative even when a plain
alternative exists. Without HTML, the read returns its existing plain text.
Either way, `folded` lists the wire lines removed as quoted history, an
attribution, a signature, a disclaimer or a forwarded header. Each range names
`kind`, `first_line`, `last_line` and `bytes`. Line numbers count `String.lines`
from 1, including after `format=flowed` is undone for detection. The
reconstruction law says those ranges, put back beside the kept wire lines,
restore the original wire lines. <!-- claim:folded-ranges -->
`mail_get_thread` with `bodies: "condensed"` removes a quote line only when it
equals, after normalisation, a line kept in an earlier message of the same
result; the elision law proves this for every thread. <!-- claim:thread-elision -->
For a selected `text/html` part, the conversion goes in `content`. Other
selected text parts keep their existing content. This projection is separate
from `view: "safe"` and cannot be combined with it or `nested_message: true`.

The converter skips scripts, style blocks, head and template content, HTML
comments, MSO conditional blocks, elements with the HTML `hidden` attribute,
and content hidden by the inline visibility rules (failing closed if element
nesting exceeds the visibility tracker's depth limit). Inside an MSO
conditional block, a style, script or other raw-text element that holds a
literal `<![endif]>` ends at its own end tag only when the blocks around it
close after that end tag. When they do, but a start tag of the same element or
a new conditional block is written between that `<![endif]>` and the end tag,
either could own the end tag, so the rest of the message is hidden (failing
closed). The rest is hidden too when a script's first end tag follows that
`<![endif]>` but sits in a double escape (a comment opener followed by
`<script>`), which does not end the script; when telling depends on another
such element in the block; or when the searches this takes would be charged,
over the whole message, for more characters than the HTML has bytes. A script
whose first end tag sits in such an escape with no `<![endif]>` before it is
read by these rules at the end tag where a browser's parser ends it. When
nothing ends it, it is read as markup in its block, as any element whose end
tag is missing is. An unclosed head
ends where a browser's parser ends it: at a start tag that is not head content,
at `</body>`, `</html>` or `</br>`, or at text other than whitespace, so a
message without a `<body>` tag still shows its body text. Lists use `- ` and
successive table cells use ` | `, counted per table, so a nested table does not
join the cells around it. It decodes character references and removes common
zero-width padding. Only this projection hides `hidden` elements or reads a
`style` attribute written straight after a `/` inside a tag; default reads and
`view: "safe"` keep their existing attribute rules.

Input with no `<` or `&` is not treated as markup. Its whitespace is normalized
and every other character is kept, zero-width ones included: whitespace before
the first or after the last kept character goes, and each run between two kept
characters becomes one space. Its ledger counts every byte as text.

The `text_conversion` ledger covers the HTML supplied to the converter,
after MIME and charset decoding and before output truncation. The source
UTF-8 bytes are split into `text_source_bytes` (including text references
and normalized whitespace) and the five `removed` byte counts. Each removed
region goes into one bucket, so a style block in the head counts as CSS.
Ordinary tag markup and stripped CDATA delimiters go into `markup_bytes`. Image
counts are separate from byte counts. The report lists the total images, remote
images and remote images with declared dimensions of at most one pixel on both
axes. Whole-message reads match unique `cid:` references to zero-based
attachment indices. Converted whole reads add `content_id` and `disposition` to
attachment rows. The ledger never includes image URLs.

Each row in `links` holds the decoded original `href` of an admitted visible
anchor, visible label `text`, one-based `n`, `kind` and `text_host_mismatch`.
Only `http://`, `https://`, `mailto:`, `tel:` and relative references are
admitted, and only when the decoded `href` holds no control character
(U+0000 to U+001F or U+007F) anywhere; unsafe or unrecognized schemes (such as
`javascript:`, `data:`, `vbscript:`) are rejected and counted in
`links_omitted`. Known Safe Links, Google `/url?q=` and Proofpoint v2 wrappers
can also carry a locally decoded `unwrapped` URL. Known click trackers and
wrappers without a supported destination are marked `opaque_redirect`.
`text_host_mismatch` compares recognizable registrable domains in the label and
destination. A false value does not establish trust. Admitted relative targets
and safe `http`/`https` targets without a known wrapper are reported as
`direct` strings. All targets are untrusted mail content. MailBend never opens
or resolves them. The table keeps up to 256 links with href values and labels
bounded at 4096 source bytes and 4096 displayed characters respectively. An
anchor whose opening tag exceeds 8192 bytes is omitted when it has an `href`.
`links_omitted` counts rows omitted by scheme filtering, limits or OTP masking.
The clean text is checked for sign-in codes in every `MAILBEND_OTP` mode, so a
code that only the converted text shows still marks the message
`"sensitive": "otp"`. Under `show` the code and its links stay; under `redact`
and `block` the code is masked across the result and any link carrying it is
omitted.
The ledger and table stay whole when a response budget
shortens the returned body. Jev receives the same request as before projection.
A checked annotation reports when the conversion evidence was outside that
request.

For selected MIME-part results (`scope: "selected_part"`), `metadata` omits
`content`; `text` retains `text/*` content except `text/html`, and `html` retains
only `text/html` (MIME type matching ignores case and parameters). `full` retains
any part. Decoded text is shortened at Unicode scalar boundaries. Binary base64
is kept whole or replaced with the valid empty string; it is never partially
sliced. On opted-in selected results, `response.content_complete` describes the
**returned** content and is false when omitted or shortened. The existing
`complete` still describes the **fetched part**, while `message_complete` and
all section/identity/Jev metadata remain unchanged. Intentional projection
omission leaves `output_truncated` false; budget shortening sets it true.

The budget never drops summaries or advances an arrival cursor past omitted
messages. If protected fields and the response notice alone will not fit,
the call fails explicitly with the minimum required budget. Raise the budget,
or reduce `limit` where supported and retry the **same checkpoint**. Error
responses are outside the output budget and are never shortened.

Every tool that changes or sends mail, or saves a file, also takes
`dry_run: true`: it runs only the tool's read-only checks and returns what it
would do (the `imap` commands, the `smtp` sender and recipients, or the
`file`), with messages and files shown as `<N bytes>`. Nothing changes. It
is not a full pre-check: the mark and flag tools make no connection, so a
stale UIDVALIDITY is caught only by the real run; a send checks the
allowlist but not the daily limit; and with Jev on, a send or delete still
passes Jev's checks and shows their verdict. Read-only mode refuses a dry
run as it refuses the tool.


For an attached-message section, opt in with `nested_message: true`, a canonical
numeric `section`, and positive `uidvalidity`. This returns
`content_encoding: "message"` and a `content` object with `headers`, `text`,
`attachments`, `parse_complete`, and `omissions`. It accepts only
`message/rfc822` and `message/global`. Absent or false keeps the legacy result.
The ordinary whole-message attachment list stays unchanged.

For a whole-message read without `section`, opt in with
`attached_message_headers: true` to add a `message` object to each
`message/rfc822` or `message/global` attachment entry. It holds that message's
`from`, `to`, `subject`, `date` and `message_id`, parsed from the bytes the read
already fetched, with `""` for an absent header. Inside a `multipart/digest`, a
part without Content-Type counts as `message/rfc822`, as RFC 2046 §5.1.5 says.
Other entries, every other field and the IMAP commands stay the same, and
absent or false keeps the legacy list. The values are untrusted mail content,
not sender identity. In a `truncated` read they may be cut. They are not added
to Jev requests, so when any entry has one, the `jev` annotation reports
`coverage: "headers_only"` or `"partial"` with the reason that the summaries
were not included. A non-boolean value, or `true` with any `section`, fails before
network access. It works with every projection and response budgets,
which never shorten it.

Every displayed nested header, attached-message summary value and nested
attachment filename goes through the one-line header sanitizer: controls become spaces and bidi controls are dropped.
The text is the first plain part, otherwise inert text extracted from HTML.
No raw HTML, descendant IMAP section, download index, or trusted sender claim
is added. An alternative representation may be omitted without making the
readable view partial. Additional independent readable parts are reported as
`additional_readable_part`. Referenced links and files are never opened.

The selected root counts as the first of three opened message levels.
`depth_limit` and `multipart_depth_limit` propagate to ancestor omissions.
The existing eight MIME levels apply separately inside each opened message.
A request admits at most 128 MIME entities, including containers and message
roots. Framing validation reserves every immediate child before materializing
siblings. One decreasing 16 MiB parse-byte allowance covers root admission,
entity bodies, copied multipart bodies, and conservative transfer-decoding
copies across all siblings and messages. A separate 16 MiB UTF-8 view allowance
reserves four bytes per input byte before displaying text or headers, and
conservatively reserves filename and media-type output. Unused credit is not
recycled. These admission rules can reject content smaller than the selected
fetch limit. They are not measured memory or latency guarantees.

Malformed multipart framing and required malformed or unsupported inner
transfer encodings fail the new view atomically. Inner quoted-printable
rejects a terminal `=`. Existing selected decoding and ordinary malformed-mail
recovery are unchanged. Resource errors offer legacy base64 retrieval without
`nested_message`; increasing `max_bytes` cannot bypass the parser limits.

This view supports only absent or `full` projection. Response budgets apply
after annotations and response metadata and keep the object indivisible.
Insufficient budgets return an error. `complete: true` describes fetched bytes,
`content.parse_complete` describes parsed content, and
`response.content_complete` describes the fully returned representation.
A depth-cut representation can therefore be returned completely while its
`parse_complete` is false. Jev requests keep their existing parent facts and
non-text placeholder. Nested headers and text are not added to those requests.
The new annotation reports `coverage: "headers_only"` or `"partial"` with an
explicit reason, including when Jev is unchecked.

## Install (Linux)

Needs a C compiler, the Rust release pinned in `native/rust-toolchain.toml`
(cargo and rustc), the system CA certificates, and the Bend release pinned in
`scripts/install-bend.sh` (clang 14+ to compile the core; without a compiled
core, it runs through `bend` with a slower start). The three commands at the top
install all of it on Debian or Ubuntu.

`scripts/install.sh` builds all four helpers, runs their existing checks and
`bend PROOF.bend`, and compiles the core into one complete generation. On a
fresh compiled installation, `bin` becomes a fixed alias through
`.mailbend-install/current/active`. One atomic selector rename publishes the
active generation and its previous-generation slot together. A failed build,
check, proof or compile leaves an existing selected set unchanged. New sessions
use the new set; sessions started through `scripts/mailbend` keep their original
core and default helpers through later upgrades and rollback.

One installer runs at a time using a nonblocking directory `flock` on the checkout
root, plus the compatible legacy-bin lock when needed. Historical installer
scripts must be stopped and must not run against this managed checkout.
With `--install-bend` and no
`bend` on the `PATH`, it first runs `scripts/install-bend.sh`, which installs
the pinned Bend to `~/.bend` after checking the archive's sha256. This installer
pins the Linux x86_64 archive and its checksum.
Other operating systems and architectures are refused.
An already installed Bend is reused as is. Likewise, `--install-rust` runs
`scripts/install-rust.sh` (a sha256-checked `rustup-init` that installs the
pinned Rust to `~/.cargo`) only when `cargo` does not already provide it.
Without clang, the installer refuses a managed installation or an executable
legacy compiled core before building or publishing helpers. Install clang and
rerun `scripts/install.sh`. A real legacy `bin` without an executable core can
still use the interpreter mode. Its source and individually replaced helper paths
remain mutable: restart existing MCP servers after that mode's update. It has no
generation consistency or rollback guarantee.

Compiled installation refuses automatic conversion of any nonempty legacy
`bin`, including an interpreter installation. Follow the
[clean-checkout migration procedure](docs/OPERATIONS.md#migrate-or-recover-in-a-clean-checkout).
It preserves the old checkout and send reservations, then changes the client's
launcher path deliberately. The [cloud procedure](docs/CLOUD_AGENT.md#move-a-legacy-or-damaged-cloud-checkout)
also updates the fixed command and setup paths.
An empty real `bin` is converted only while its legacy lock is held. The installer
never moves a nonempty directory aside to create a temporary path gap.

Run `scripts/install.sh --rollback` to restore the recorded previous complete set
without compiling or downloading anything. Rollback consumes that slot. Repeating
the command with no intervening install validates the restored set and repeats
the final durability flush before reporting no-op success. An initial install
has no previous set. A later install creates a new slot, so a bare rollback after
that install applies to the new slot, not an earlier operation.

Completed generations and activation records are retained for live sessions;
disk usage grows with upgrades. This version has no garbage collection or
roll-forward command. Do not delete these files while sessions may use them.
Keep the canonical checkout path and its trusted ancestors stable. Group write,
world write and special mode bits on the checkout root are refused. See
[checkout permissions](#checkout-permissions). The installer requires the checkout owner. It does not widen
private directory permissions. Staging starts at 0700 and can become readable
at its explicit 0755 preparation step before activation.

The launcher captures and validates one state and physical generation. It checks
structure and completeness, not executable content hashes on every launch.
Install, rollback and paired provenance checks verify full hashes. Explicit
nonempty helper overrides remain supported outside the default-set guarantee.
Direct `bin/*` paths still work, but unrelated opens through that alias can
straddle an update; callers needing one set must capture a generation first.

A managed bootstrap or corrupt managed layout never falls back to mutable source.
Interrupted bootstrap can resume only its recognized preparation states. Missing
or damaged selected content requires [clean-checkout recovery](docs/OPERATIONS.md#migrate-or-recover-in-a-clean-checkout),
not guessing a newest directory. If the final directory flush fails after activation, the diagnostic
names the selected generation and reports uncertain durability. Do not infer
that nothing changed or blindly reverse it. Process-kill and syscall-failure
tests do not establish power-loss behavior on arbitrary filesystems.

This is the compiled-generation portion of [#155](https://github.com/albertc71/MailBend/issues/155).
Native contract-number checking, release tarballs, nonempty legacy migration and
retention cleanup remain separate work; #155 stays open.

On a Grok Bot or Cursor cloud computer, follow
[docs/CLOUD_AGENT.md](docs/CLOUD_AGENT.md) instead.

### Checkout permissions

The installer, rollback and `setup-cloud.sh --check` reject a checkout root with
group write, world write, setuid, setgid or sticky bits. The managed launcher uses
the same guard, so changing those bits after installation prevents new managed
sessions. The legacy launcher does not apply this managed-root guard.
A clone created under `umask 002` commonly has mode `0775`, which is refused even
when its group is a user-private group. Setgid inheritance can also affect a clone.
Private roots such as `0700`, and roots such as `0750` or `0755`, are accepted
when the remaining ownership and ancestor checks pass.

The refusal names the checkout path and observed octal mode. Inspect that root's
owner and mode before changing anything, for example with
`stat -c 'owner=%u mode=%a path=%n' -- /absolute/path/to/checkout`.
If this is your private checkout, local policy permits the change, and the only
unwanted bits are group write or setgid, its owner can deliberately run
`chmod g-w,g-s -- /absolute/path/to/checkout`. This example does not remove
world write, setuid or sticky bits. Inspect those separately with the environment
owner rather than applying a blanket or recursive permission change.
Do not change a shared directory or an ancestor to make the check pass.
If policy requires the refused bits, use a new private checkout under a suitable
trusted parent. A private creation umask does not cancel a parent's setgid inheritance.

Ancestors must belong to the checkout owner or root and must not be group- or
world-writable, except for the existing root-owned sticky-ancestor rule used for
paths such as `/tmp`. That exception does not allow sticky bits on the checkout
root itself. MailBend does not repair ownership, modes or ancestor policy.

### Recover a damaged generation

A `manifest mismatch` in either the active or recorded previous generation blocks
both install and rollback before mutation. Stop affected clients and scheduled
callers. Preserve the checkout, its aliases, all generation directories and all
activation records for investigation. Do not rewrite a manifest, remove the
previous slot, select a newer directory or copy individual helpers to bypass the
refusal. The launcher and readiness check validate structure, not full content
hashes, so a successful `tools` or `--check` does not establish that suspect bytes
are sound. Do not execute a suspect generation as a recovery test.

Use the [clean-checkout recovery procedure](docs/OPERATIONS.md#migrate-or-recover-in-a-clean-checkout)
to build reviewed source at its permanent new path. Keep the same approved safety
settings, credential references and current send-state reservations. No in-place
repair or automatic deletion is provided.

## Configure

For the default iCloud profile:

1. Turn on two-factor authentication for your Apple Account, then create an
   **app-specific password** at <https://account.apple.com> → Sign-In and
   Security → App-Specific Passwords.
2. Provide these as environment variables or agent secrets (never in files,
   prompts or command lines):

   ```sh
   export MAILBEND_EMAIL='you@icloud.com'
   export MAILBEND_APP_PASSWORD='xxxx-xxxx-xxxx-xxxx'
   ```

   Or keep the password out of every environment with
   `MAILBEND_PASSWORD_FILE`: the absolute path of a file you own with mode
   600, holding just the password, outside `MAILBEND_ATTACH_DIR`, given by
   a path with no symlink in any component. Only `mailbend-tls` opens it;
   setting both variables is an error.

Every optional variable is in [.env.example](.env.example). The two
switches:

| Switch | Effect |
| --- | --- |
| `MAILBEND_READ_ONLY=1` | Refuse every tool that changes mail, and list only the read tools. |
| `MAILBEND_DRAFTS_ONLY=1` | Allow changes but never send: `mail_send` is refused and hidden, and replies and forwards only save drafts, so a person sends each message from Drafts. |

They take `1`/`true` or `0`/`false`/empty; any other value is a
configuration error that fails every tool, rather than silently meaning off.
Attachments and downloads stay off until `MAILBEND_ATTACH_DIR` and
`MAILBEND_DOWNLOAD_DIR` name dedicated directories (see [Safety](#safety)).
Jev's settings are in [docs/JEV.md](docs/JEV.md#settings).

Choose the safety switches for the job:

| Job | Safety switches | What the agent can do |
| --- | --- | --- |
| Read and triage without moving mail | `MAILBEND_READ_ONLY=1`, `MAILBEND_DRAFTS_ONLY=0` | Read mail and review it. With `MAILBEND_TYPESAFE=1` and a configured Jev key file, `mail_classify` can suggest destinations. Read-only mode blocks `mail_triage` because it moves messages. |
| Draft without sending | `MAILBEND_READ_ONLY=0`, `MAILBEND_DRAFTS_ONLY=1` | Save drafts with `mail_save_draft` or reply and forward with `as_draft: true`. Mailbox changes, including moves and deletes, are still allowed. |
| Full use | `MAILBEND_READ_ONLY=0`, `MAILBEND_DRAFTS_ONLY=0` | Read, draft, send and change mail. Jev tools are available when Jev is configured and enabled. |

Outgoing sends and drafts refuse hidden Unicode tag characters outside valid
emoji tag sequences, and bidi controls in attachment filenames, before stamping
or delivery. Validity follows UTS #51 Annex C with pinned CLDR 49 identifiers,
including valid non-RGI subdivision and numeric region flags. Ordinary RTL text,
bidi controls outside filenames, and zero-width emoji joiners remain allowed.
The `hidden_unicode` result reports `{tag, bidi, zero_width}` for the subject,
body, sender display name, positional To/Cc/Bcc display names and attachment
filenames. Encoded-word-looking filenames use literal RFC 2231 parameters and
a neutral ASCII fallback so tolerant readers cannot decode hidden text from
them. This ambiguous-input case changes MIME bytes, not the literal filename.
LRM and RLM count in both `bidi` and `zero_width`. Allowed flags still
have nonzero `tag` counts. Replies and forwards remove invalid tags only from
copied source text and display names, and report those removals as `removed_tags`.
The forwarded original `.eml` attachment remains unchanged. Dry runs report the
same counts without sending or saving anything.

The optional settings below govern sends and other mutations. Malformed
send settings refuse sends. Malformed mutation controls also refuse drafts
and other mutating tools. Ordinary reads remain available.

| Setting | Effect |
| --- | --- |
| `MAILBEND_ALLOWED_RECIPIENTS` | Comma-separated exact addresses and `@domain` entries (that domain only, not its subdomains), compared case-insensitively. A message with any other recipient (To, Cc, Bcc, or the original's To and Cc in a reply-all) is refused whole, and with an allowlist an address containing `%`, `!` or `:` is refused too. Unset or empty: no allowlist. |
| `MAILBEND_MAX_SENDS_PER_DAY` | A positive number of sends per UTC day. Each send is counted before it is handed to SMTP, so one that then fails or times out still counts, and a count that cannot be read or written refuses the send. Unset: no limit. |
| `MAILBEND_MAX_LOGINS_PER_10_MIN` | A positive decimal integer up to 4,294,967,295 for the optional [MCP session login budget](docs/MCP.md#session-login-budget). Unset disables it. Empty or malformed values refuse all MCP mail tools. Pace CLI use in the caller because each call starts a fresh process. |
| `MAILBEND_MAX_CHANGES_PER_DAY` | A positive decimal integer for the UTC daily budget across moves, copies, trash, flag changes, permanent deletes, triage, and replies that request marking the original. Each UID counts once per call. A later call on the same UID counts again. Live calls reserve the budget before attempting the change, so failed attempts still count. Dry runs check without spending it. Empty or unset disables the budget. Signs, leading zeros, whitespace, and other invalid values refuse mutating calls while reads remain available. |
| `MAILBEND_STOP_FOLDER` | A nonblank folder name as returned by `mail_list_folders`, for example `MailBend Stop`. While this setting is enabled, `mail_create_folder` and `mail_rename_folder` refuse before connecting, including for dry runs. The refusal also names `MAILBEND_READ_ONLY` when it is enabled. Other mutating calls and SMTP sends check LIST and refuse if the exact name is listed or the listing cannot be verified. Dry runs of mark and flag tools and of `mail_send` with Jev off skip LIST. Create the folder in your mail client to pause calls that check LIST and remove it to resume them. A call that already passed the check can finish. Empty or unset disables this control. Control characters and leading or trailing whitespace refuse mutating calls. |
| `MAILBEND_STATE_DIR` | An absolute path for the daily counters (`sends` and `changes`). Default: `$XDG_STATE_HOME/mailbend`, else `~/.local/state/mailbend`. Keep state outside the attachment and download directories. The change budget can be reset locally by deleting `changes` while MailBend is stopped. |
| `MAILBEND_SAVE_SENT` | `1`/`true` appends each sent message (with its Bcc header, as a draft keeps it) to the resolved Sent folder, marked seen, unless the server already filed it there; the result reports `sent_copy`, and a failed copy does not fail the send. Default off; iCloud does not file SMTP-sent mail in Sent, so set it to `1` there. |

The count is `sends` in the state directory: one line per send, created
by `mailbend-attach` (directory mode 0700). No tool reads or changes it;
deleting it resets the count, which is a local user action, not one the
agent can take through MailBend.

Other providers require compatible password-authenticated IMAP over implicit
TLS and SMTP with STARTTLS or opt-in implicit TLS. Set `MAILBEND_IMAP_HOST`,
`MAILBEND_IMAP_PORT`,
`MAILBEND_SMTP_HOST` and `MAILBEND_SMTP_PORT` for that provider, and supply its
accepted password or app password. `MAILBEND_SMTP_TLS_MODE` accepts exactly
`starttls` (default when unset) or `implicit`. Implicit mode verifies TLS before
reading the SMTP greeting or sending SMTP commands. Set the provider's port
explicitly (commonly 465 for implicit TLS); the default remains 587 in both
modes. Ports never select a mode, and failures never fall back to another mode
or plaintext. Empty or unknown mode values are configuration errors.
OAuth is unsupported.

If the provider requires a login name different from your email address, set
`MAILBEND_LOGIN`. A nonempty value is used only for IMAP LOGIN and SMTP AUTH
PLAIN/LOGIN. Unset or empty uses `MAILBEND_EMAIL`, which remains required and
continues to supply the From address and reply identity. The login name must
be printable ASCII without spaces. This option does not change recipient
allowlists or establish compatibility with an untested provider.

| Profile | Transport | Validation |
| --- | --- | --- |
| [iCloud Mail, existing default profile](docs/PROVIDERS.md#icloud-mail) | IMAP implicit TLS, SMTP STARTTLS | Live-tested existing profile |
| Local synthetic server | SMTP STARTTLS and implicit TLS | Automated transport and end-to-end tests |
| Other server configurations | IMAP implicit TLS, SMTP STARTTLS or implicit TLS | No other live provider run recorded |

The [provider setup guide](docs/PROVIDERS.md) lists account prerequisites,
endpoints, role-folder caveats, Sent-copy recommendations, and evidence tiers.
Only the recorded iCloud profile is supported by live-test evidence.

Implicit SMTP support was accepted to cover password-authenticated endpoints
without STARTTLS. This adds a protocol mode, not a provider compatibility
claim. Any later live-provider test requires separately authorized accounts
and explicit disposable recipients.

### Print a provider configuration

Run setup without credentials to print the iCloud environment block, MCP `env`
JSON block, account prerequisites, and source links.

```sh
mailbend setup --provider icloud --email reader@icloud.com
```

Replace the example address with your account's primary login address.
`setup` does not use configured account settings, connect to a server, prompt for
a password, write a file, or apply settings. Both blocks enable
`MAILBEND_READ_ONLY=1` and `MAILBEND_SAVE_SENT=1`. Both clear
`MAILBEND_LOGIN` so login uses the printed email address. Keep read-only on
until you separately decide which mail changes to allow.

The output uses `MAILBEND_PASSWORD_FILE`. Replace its absolute placeholder
path in both blocks. MCP clients do not expand `$HOME` or `~` in JSON.
The printed Bash instructions use a hidden prompt, `umask 077`, and
no-clobber output. Run them yourself only after reviewing the path. They
refuse to replace an existing file. The containing directories must exist
and must not be symlinks. Remove any other password source from the
environment before using the configuration. Never paste a password into
the setup command, a chat, or configuration JSON.

`mailbend setup --help` shows the supported preset. For another server, use the
[manual configuration settings](docs/PROVIDERS.md#shared-setup-rules) with
the endpoints and login supplied by the operator. MailBend uses verified TLS
and [password-based authentication](https://github.com/albertc71/MailBend/issues/28).

After applying settings yourself, run `mailbend setup --check`. This
explicitly connects to both configured servers, as `diagnose --imap --smtp`
does. It never uses or applies a preset. Its JSON marks the entire output
`local_only` and nests the redacted diagnostics separately. For unresolved
roles, it lists existing candidate overrides without selecting or applying
one. Advertised roles take precedence over exact conventional names.
Unselectable mailboxes and the review folder are excluded. Failed discovery
or invalid overrides produce no suggestions. Empty candidate lists mean
that no safe match was found. Inspect `mail_probe` locally rather than
guessing or creating a folder. The fixed `INBOX` name has no override.

**Do not share `setup --check` output.** It can contain private folder names.
Use `mailbend diagnose --imap --smtp` for shareable JSON instead.

### Role folder resolution

The role folders are Drafts, Trash, Sent, Junk and Archive. Each role
resolves independently, in this order: a nonempty explicit override, a
unique selectable mailbox advertising the role, then a unique selectable
conventional-name match when that role is not advertised. Partial
SPECIAL-USE metadata for one role does not disable fallback for another.

| Role override | Conventional fallback names |
| --- | --- |
| `MAILBEND_DRAFTS_FOLDER` | `Drafts` |
| `MAILBEND_TRASH_FOLDER` | `Trash`, `Deleted Messages` |
| `MAILBEND_SENT_FOLDER` | `Sent`, `Sent Messages` |
| `MAILBEND_JUNK_FOLDER` | `Junk` |
| `MAILBEND_ARCHIVE_FOLDER` | `Archive` |

Overrides must name one existing selectable mailbox using its exact decoded
LIST name, including any namespace prefix; only `INBOX` is case-insensitive.
Use them for localised or nested folders. Invalid overrides fail visibly.
Multiple role matches or multiple fallback aliases are ambiguous, and an
advertised but unselectable role blocks fallback. A fallback mailbox cannot
carry a different recognised role. Unresolved Drafts or Trash prevents writes
that require that role; MailBend creates no mailbox implicitly and guesses
no path. Only `mail_create_folder` creates one, with the name the caller gives.

When the authenticated server advertises SPECIAL-USE, MailBend requests
`LIST RETURN (SPECIAL-USE)` and merges its metadata with ordinary LIST; a
failed discovery request remains an error. `mail_probe` reports resolved
roles. `mail_list_folders` retains actual advertised attributes and
`special_use`, so a folder resolved by override or name can still have
`special_use: null`.

### Optional folder counts

`mail_list_folders` accepts an optional Boolean `counts`. Missing or false
keeps the existing listing, including its commands and result shape. True
returns `folders`, `complete`, `method`, and `reason`. Each folder keeps its
existing fields and adds `status`.

A known status has `state: "known"`, `messages`, `unseen`, `uidnext`,
`uidvalidity`, `highest_modseq`, and `modseq_state`. An unknown status has
only `state: "unknown"` and a fixed reason. Missing data never means zero.
Nonselectable folders remain unknown with `reason: "not_selectable"`.

When the authenticated server advertises LIST-STATUS, MailBend selects one
LIST-STATUS command. Otherwise it selects one STATUS per selectable folder.
CONDSTORE adds HIGHESTMODSEQ to that plan. Every optional capability is
checked again in the count session before the extension command is sent.
A lost capability or refused command causes no retry or alternate session.
`method` describes the selected plan, not proof that the server received it.

HIGHESTMODSEQ is a precise decimal string through `9223372036854775807` when
`modseq_state` is `known`. An unrequested value is null with `unsupported`.
A server value of zero is null with `not_persistent`. This overview is not
an atomic account snapshot and provides no refresh checkpoint.

`complete: true` means discovery was complete and every selectable folder
has valid requested counts. Its top-level reason is empty. Partial results
have a fixed nonempty reason and keep only independently established
counts. An explicit STATUS refusal preserves earlier completed commands.
Transport, authentication, timeout, or output loss discards the entire count
phase. LIST-STATUS scope or selectability changes also invalidate its counts.

The opt-in path admits at most 100 folders, each with a nonempty name of at
most 1024 decoded UTF-8 bytes. It requires a canonical modified UTF-7
round trip before comparing identities. Discovery rejects printable ASCII
encoded inside a modified UTF-7 shifted sequence. Only ASCII INBOX casing
is normalized. Other names keep their exact Unicode scalars and sort in
that order. Well-formed RFC 5258 extended data after a LIST row, such as
CHILDINFO, is checked and ignored.

At most three helpers run, each with a 10000ms subprocess deadline and a
262144-byte combined captured-output limit. The aggregate helper allowances
are at most 30000ms and 786432 captured bytes. Parsing and JSON assembly
add work, so this is not a whole-call latency or native-memory guarantee.
The plans contain at most 105 tagged commands, plus at most three LOGINs
and three LOGOUTs. The result JSON has a separate 262144-byte limit before
the CLI or MCP envelope. Overflow removes known counts and reports
`result_limit`; if identities and metadata still do not fit, the call
returns a bounded error. Incomplete discovery also returns an error rather
than a partial folder scope. Existing refresh behavior is unchanged.

### Polling arrivals across folders

Pass `arrival_checkpoints` to `mail_list_folders` to check 1 to 20 named
folders together. Each checkpoint contains `folder`, `uidnext` and
`uidvalidity`. Get an initial checkpoint from a known folder count. Pass
`counts` in a separate call.

```json
{
  "arrival_checkpoints": [
    {"folder": "INBOX", "uidnext": 42, "uidvalidity": 7},
    {"folder": "Archive", "uidnext": 19, "uidvalidity": 11}
  ]
}
```

The `arrivals` array follows the request order. For each folder, use its
`state` to decide whether it needs a read.

- `unchanged` means both values match. Skip `mail_get_new` for this folder
  if you already finished handling arrivals through the prior checkpoint.
- `advanced` means UIDNEXT increased with the same UIDVALIDITY. Run
  `mail_get_new` from your existing message cursor and drain its pages
  before adopting the observed checkpoint. Arrivals may have been expunged
  by the time you read.
- `reset_required` means UIDVALIDITY changed. Discard the old UID cache
  and establish a fresh message cursor for the folder.
- `unknown` gives a reason and withholds both values. Keep the prior
  checkpoint and retry or use `mail_get_new`.

`complete` is false if any requested folder is unknown. All other rows
report the observed UIDNEXT and UIDVALIDITY. Keep poll checkpoints separate
from the `next_since_uid` cursor returned by `mail_get_new`.

On a server advertising LIST-STATUS after login, one LIST-STATUS command
reads all the values in one authenticated session. If the capability is
absent, a second session lists folders to check selectability and issues
STATUS for the requested names. If a STATUS command fails and ends the
session, later folders in the batch are reported as unknown. Both paths
accept at most 100 listed folders. Each session has the same transport
limits as folder counts.
Polling opens no folder and retrieves no messages. The observations are
per folder and mail can arrive after any observation.

## Use

For client configuration, use the [MCP client quickstarts](docs/MCP_CLIENTS.md).
They keep passwords in private files and use the public launcher.
For an application built with the OpenAI Agents SDK, use the optional
[framework recipe](docs/FRAMEWORKS.md) with per-call human approval.

The [CLI contract](docs/CLI.md) documents stdin arguments, output and exit codes.
Use `call <tool> -` with a pipe or file to keep JSON out of the argument list.

Check the connection first:

```sh
scripts/mailbend call mail_probe
scripts/mailbend call mail_search '{"from": "apple", "limit": 5}'
scripts/mailbend call mail_get '{"uid": 1234}'
scripts/mailbend tools        # the tool list with JSON schemas
```

`mail_probe.storage` is `"unknown"` or `{used_kib, limit_kib, percent}`.
A successful post-login CAPABILITY with exact `QUOTA` or `QUOTA=RES-STORAGE`
adds one read-only session for `GETQUOTAROOT "INBOX"`. Without either token,
the existing login count stays unchanged. Storage counts are KiB and `percent`
is the integer floor of `100 * used_kib / limit_kib`.
Values above 100 are not clamped. A failed, missing, malformed, ambiguous,
or out-of-range reply stays unknown without failing the probe.

`mailbend diagnose --imap` reports only `ok`, `above_90_percent`, `full`, or
`unknown` for storage. The warning threshold uses the exact ratio, not the
rounded percentage. Diagnostics omit usage counts, quota roots, and server text.
A refused `[OVERQUOTA]` operation gets fixed free-space guidance. An accepted
SMTP send whose Sent copy fails still says `Do not resend.`

This is generic IMAP storage information, not permission to send or proof of
remaining delivery capacity. It does not validate iCloud's quota root or shared
account storage. That authorized live check remains open in
[issue #160](https://github.com/albertc71/MailBend/issues/160).
See [storage quota limits and review notes](docs/plans/storage-quota.md).

Use `scripts/mailbend mcp` or `scripts/mailbend-cloud mcp`. Do not register
`bin/mailbend-core` directly; socket-backed stdin needs the public launcher.

Stopping the server PID with INT, TERM, HUP or QUIT stops the core but allows
an already-started helper plan to continue, with either pipe or socket stdin.
The helper's per-operation timeouts still apply, but there is no total-plan
deadline after the core exits. A plan can still stop on a server rejection or
I/O failure. If the core exits during a fallback move's COPY, the copy can
finish and the originals stay in the source. Cleanup can continue after
exit once Bend has validated the COPYUID receipt and started the cleanup
plan. SMTP sends no message bytes if the core has exited before the
helper writes its pre-body progress marker. Once that marker succeeds, the
send may continue. SIGKILL remains the hard stop for the adapter and core,
not a guarantee that every helper has stopped. Clients that terminate a
broader process tree can also kill helpers.

After the core exits there is no completion or partial result, and MailBend
does not retry the plan. Check the mailbox or delivery outcome before retrying
a change. See the [adapter lifecycle](native/README.md#mcp-stdin-adapter).

Register the MCP server (stdio) with your agent, using the absolute path:

```json
{
  "mcpServers": {
    "mailbend": {
      "command": "/absolute/path/to/MailBend/scripts/mailbend",
      "args": ["mcp"]
    }
  }
}
```

The server reads `MAILBEND_EMAIL` and `MAILBEND_APP_PASSWORD` (or
`MAILBEND_PASSWORD_FILE`) from its environment.

MCP supports `2026-07-28` discovery and per-request metadata, alongside legacy
initialization for `2025-11-25`, `2025-06-18`, `2025-03-26` and `2024-11-05`. It advertises only
tools. See [MCP compatibility](docs/MCP.md) for request requirements, errors,
capabilities and the conformance test mapping.

MCP revisions `2025-06-18`, `2025-11-25` and `2026-07-28` return the same JSON object in `structuredContent`
and serialized text, and advertise a per-tool `outputSchema`. The older
`2025-03-26` and `2024-11-05` revisions
retain text-only results and omit output schemas. The CLI result is unchanged.
Body limits apply before MCP formatting, so both representations contain the
same truncated content and evidence. They are not a total response wire-size
limit: MCP includes both the JSON and its escaped text representation.

### Error codes

Tool failures can include an `error_code` and a `retryable` hint alongside
the existing error text. A `true` hint applies only to read-only tools.
For incomplete reads, the hint can appear next to a thread's `reason` or
inside an affected folder's contact `coverage` record.
The fields are added together only if the result fits its response byte budget.
Omitting them preserves the existing result and budget diagnostics.

<!-- BEGIN GENERATED ERROR CODES -->

| Code | Retryable on reads | Meaning |
| --- | --- | --- |
| `config` | No | Local configuration or helper startup failed. |
| `connect` | No | Connection or TLS setup failed without a certificate verification diagnostic. |
| `tls_verify` | No | TLS certificate verification failed. |
| `auth` | No | Authentication failed without a recognized refusal reason. |
| `server_rejected` | No | The server rejected a command. |
| `protocol` | No | The helper or protocol exchange failed. |
| `stale_uidvalidity` | No | The mailbox UIDVALIDITY differs from the supplied or previously observed value. |
| `read_only` | No | Read-only mode forbids this operation. |
| `drafts_only` | No | Drafts-only mode forbids this operation. |
| `jev_off` | No | This operation requires Jev to be enabled. |
| `invalid_argument` | No | Only refusals of caller-supplied values can carry this code. |
| `credentials` | No | The server rejected the login credentials. |
| `temporary` | Yes | The server reported a temporary refusal. |
| `limit` | Yes | The server reported a login limit. |
| `in_use` | Yes | The server reported the account is in use. |
| `expired` | No | The server reported expired authentication. |
| `contact_admin` | No | The server requires account administrator help. |
| `greeting_refused` | Yes | The server refused the greeting without a recognized reason. Retryable only on read-only tools. |
| `unknown` | No | The authentication refusal reason was unknown or conflicting. |
| `unclassified` | No | Discovery or the read could not complete and no more specific code applies. |

<!-- END GENERATED ERROR CODES -->

### SMTP outcomes

Sends (`mail_send`, and replies/forwards sent rather than saved as drafts)
report `smtp_outcome`, `smtp_phase`, `smtp_reason`, and `next_action` once
an SMTP attempt is made or a send gate refuses it. Argument/configuration
errors found before composing a send remain ordinary errors.

| `smtp_outcome` | Meaning | Next action |
| --- | --- | --- |
| `accepted` | The SMTP server acknowledged DATA. This is not proof of recipient delivery. | Do not resend. |
| `not_sent` | The attempt stopped before message data, or the server explicitly rejected DATA. | Resolve the reported problem before a new attempt. |
| `unknown` | DATA may have reached the server but acceptance was not confirmed, or helper progress is missing. | Never retry automatically; check server records or ask the recipient. |

`not_sent` and `unknown` preserve a nonzero CLI exit and MCP `isError: true`,
with the full JSON details and any Jev/secret-scan evidence. No SMTP attempt
is automatically replayed. Recipient refusal aborts before DATA even if
other recipients were accepted. Process interruption without evidence is
conservatively unknown; interruption of the entire CLI/MCP process can
prevent any result from reaching the caller and must also be treated as
uncertain.

Accepted results retain `sent`, `message_id`, `recipients`, and `server_reply`.
The Message-ID is locally generated, not proof of delivery; failed or unknown
results omit it. A failed QUIT does not undo acceptance. With
`MAILBEND_SAVE_SENT=1`, `sent_copy` separately reports filing: failure to file
never changes SMTP acceptance, and a missing Sent copy never proves that a
message was not delivered.

Phases are `before_smtp`, `before_data`, `data_reply`, or `unknown`; reasons
are `local_refusal`, `helper_not_started`, `stopped_before_data`,
`explicit_rejection`, `acceptance_unconfirmed`, `missing_progress`, or
`accepted_by_server`.
An SMTP helper that starts and refuses the contract reports `local_refusal`.
`helper_not_started` means the helper could not be started.

### Reply recipient display names

`mail_reply` can use the same header decoder as `mail_get` for a recipient's
display name, including names encoded in KOI8-R and ISO-8859-5. It keeps the
ASCII-preserving reading if decoding changes the count of hidden zero-width,
bidirectional formatting, or Unicode tag characters, including tags the reply
would refuse. It also keeps that reading when it cannot verify the split
between the name and address, including when the ASCII-preserving reader
cannot interpret the encoding, as with UTF-16. These checks prevent the decoder
from adding hidden characters or reshaping the address in an outgoing header.
Recipient addresses always come from the ASCII-preserving reading of the
original headers.

### Reply quotes

`mail_reply` accepts `quote`: `clean` (the default), `full` or `none`.
Omitting it drops folded history and quotes every remaining line with `> `,
after one attribution line. `full` quotes the original as earlier replies did.
`none` sends only the reply body. Any other value is refused.

### Marking accepted replies

`mail_reply` accepts `mark_answered: true`. The default is false. After a
non-draft, non-dry-run reply is accepted by SMTP, MailBend opens the original
folder, checks the caller's same `uidvalidity`, and adds `\Answered` to that
same UID. The plan has one flag store and one flags readback. It cannot store
`\Seen` or `\Deleted`, expunge, or target another UID. <!-- claim:answered-original -->

An opted-in accepted reply adds `original_marked` and `original_mark_reason`:

- `true` means the STORE was acknowledged and the matching post-STORE FETCH
  reported `\Answered` on the original.
- `false` means a definite refusal or a valid readback without `\Answered`.
  A helper contract refusal gives `original_mark_reason: "local_refusal"`.
- `"unverified"` means evidence is incomplete, including a missing original,
  missing or malformed FLAGS, an interrupted helper, or an unanswered STORE.

The guard's UID SEARCH does not stop a fixed command plan when it finds
nothing. Its exact-UID STORE then has no target, and the absent flag readback
is unverified. No retry or replacement target is chosen.

The accepted send stays successful if marking fails or is unverified. A Sent
copy failure also leaves acceptance intact and does not skip marking. Never
resend an accepted reply to retry its mark. Inspect the original separately.
All non-send, draft, dry-run, failed and unknown SMTP results omit both marking
fields. Calls without the opt-in keep their existing output.

`true` describes the observed flags, not whether they persist beyond the
session. PERMANENTFLAGS handling, forward marking and `$Forwarded` remain
outside this slice of [#50](https://github.com/albertc71/MailBend/issues/50).


## Local secret scan

Set `MAILBEND_SECRET_SCAN=1` to scan outgoing sends, replies and forwards
locally, without a TypeSafe account or network request. It looks for private
keys, known token prefixes, password lines, and one-time codes in headers,
bodies, and attachments. The code detector recognizes digits before or after
verification phrases, near password-reset or magic-link phrases, and at the
start of a body whose subject names a verification code. Replies and forwards
use the original subject with the original text. A secret or unreadable text
blocks the send before SMTP, including during a dry run. Text the scan
cannot read includes text parts labelled UTF-16, UTF-32, UTF-7 or UCS, and
encoded words in UTF-16 or in a charset that MailBend replaces whole, such
as ISO-2022-KR. In any other charset, such as Shift_JIS, it checks the
bytes, and lossy display text does not block.

The result reports `secret_scan` as `clean`, `found` or `incomplete`.
Refusals identify a field or attachment position, never the matched value.
This detects accidental leaks, not deliberate encoding or concealment.
See the [scan rules and limits](docs/JEV.md#sends).

`1` or `true` enables the independent scan. `0`, `false`, empty or unset
leaves it off. Other values refuse sends but leave reads and drafts alone.
`mail_save_draft` and replies or forwards with `as_draft` never scan.
Enabling Jev always requires its local scan, even with
`MAILBEND_SECRET_SCAN=0`.

## Sign-in mail

MailBend marks detected verification-code, password-reset and magic-link <!-- claim:sign-in-mail -->
messages with `"sensitive": "otp"`. `mail_get` checks the subject and
readable text and HTML of the message or selected text section, including
readable attached messages within the nested MIME limits.
`mail_search`, `mail_get_new`, `mail_brief` and `mail_get_thread` check the
subjects in their listings.

- `MAILBEND_OTP=show` (also unset or empty) leaves the returned content
  intact for agent sign-in and sends Jev the original request bytes.
- `MAILBEND_OTP=redact` replaces matched numeric codes with `[redacted]`.
  Each message supplies its own code evidence from its subject, readable body,
  and display headers. Redaction is limited to subjects, readable body text
  and its snippets or previews, display names and phrases (including the
  List-ID phrase and header comments), attachment and saved filenames, and
  Jev evidence text. Message identifiers and links, mailbox names, UIDs,
  cursors, MIME sections, content types, and directory paths are preserved.
  Brief groups and their member rows share a join key. If a List-ID display
  phrase in the key needs masking, MailBend uses one distinct key per group.
  Attachment downloads save under the masked filename and report the resulting
  path. Section downloads also check readable content in the first 16 KiB of
  the enclosing message. MailBend masks the same display fields for Jev before
  adding request instructions and options.
  Detected HTML is returned as escaped readable text. Links written in
  plain text remain visible.
- `MAILBEND_OTP=block` applies the same redaction and refuses replies and
  forwards of detected originals, including drafts and dry runs. It checks
  readable attached messages with the same detector as `mail_get`. Every
  recipient must match an explicit `MAILBEND_ALLOWED_RECIPIENTS` entry.
  The independent secret scan can still refuse an allowlisted send.

Any other value refuses all tool calls. Detection uses sign-in and
verification phrases with nearby four- to eight-digit codes. Generic
`verification code` and `authentication code` wording can also match
non-login verification, such as delivery or payment verification. A reset
or magic-link phrase also requires a nearby numeric code. A reset URL
without such a code remains visible. After detection, the same digits in
other display fields of that message are masked too. The detector sees the readable
content fetched by the tool within its size and MIME parsing limits. The
label carries no sender-authentication evidence.

## Jev (optional)

Jev is [TypeSafe](https://docs.typesafe.ai)'s model. It is off unless you set
`MAILBEND_TYPESAFE=1` and a `MAILBEND_TYPESAFE_KEY_FILE`; with it off, no
tool asks it. The local secret scan above is independent. With Jev on:

- **Reads** (`mail_search`, `mail_get`, `mail_get_many`, `mail_get_new`, `mail_get_thread`)
  add Jev's notes to each message they show. Their category options exclude
  INBOX itself, other reserved folders, and descendants of those other
  folders, as do classification and triage categories. In body mode,
  `mail_get_many` sends each returned message for annotation as `mail_get`
  does, including with `projection=metadata`.
- **Sends** (`mail_send`, and replies and forwards that are not drafts) pass
  a local secret scan and then Jev, and **permanent deletes**
  (`mail_delete`) pass Jev. The scan or Jev can block them, and so can
  TypeSafe failing.
- **`mail_classify` and `mail_triage`** are listed: Jev chooses a folder for
  each message, and triage files it there or into `To Delete` for you to
  review. Default mode asks one category question. Set
  `MAILBEND_JEV_STRICTNESS=strict` to require both opposite-order choices to
  agree. The `within` argument narrows the folder choices to a subtree.
- Every other tool (flags, moves, labels, trash, folders, drafts and
  downloads) never asks Jev.

Outside `mail_classify` and `mail_triage`, Jev can only block or add notes,
and in no tool does it approve an action. Message text reaches TypeSafe only
in `body` mode. With `MAILBEND_TYPESAFE_IMAGES=1`, also in body mode and with
zero retention stated, `mail_classify` may send in-range PNG and JPEG parts.
The result says which images were used or skipped, and carries an
experimental notice when one was used. No other tool sends images.
Settings, what leaves the machine, the `jev` result object,
failures and costs, and the triage rules are in [docs/JEV.md](docs/JEV.md).
MailBend pins [`jev-1.14.0`](docs/JEV.md#the-jev-object).

## Polling known messages

For caller-owned systemd user timers, see the
[read-only brief, notifier, and queued draft recipes](docs/RECIPES.md).
MailBend itself remains daemon-free.

Keep a separate `(folder, uidvalidity, next_since_uid)` arrival cursor and a
cache of known UIDs for each mailbox. Use `mail_get_new` as before for arrivals.

Save a new arrival cursor only after a successful result. If FETCH omits a
selected message or returns NIL header data, `mail_get_new` returns an error
without messages or `next_since_uid`. Retry with the same saved cursor and
UIDVALIDITY. The retry searches again, so a UID expunged between SEARCH and
FETCH is no longer selected. An explicit empty header string is represented
as a message with empty selected fields and does not block the cursor.

A server that persistently omits a still-present UID or returns NIL still
blocks polling at that gap. Retry cannot repair unavailable server data.
Do not switch to `start: "now"` to hide this error unless you intend to skip
the backlog. NIL is absent data, not the empty string
([RFC 9051 section 4.5](https://www.rfc-editor.org/rfc/rfc9051.html#section-4.5)).

This is an explicit current limitation, tracked in the
[#241 review discussion](https://github.com/albertc71/MailBend/pull/241#discussion_r4440348365)
following [#238](https://github.com/albertc71/MailBend/pull/238#discussion_r4439995924).
A future recovery contract must distinguish unavailable header data from
fetched empty data; this change does not claim to solve persistent NIL.

```mermaid
stateDiagram-v2
    [*] --> Search
    Search --> Reset: UIDVALIDITY changed
    Search --> Unchanged: no selected UIDs
    Search --> Fetch: bounded selected UIDs
    Fetch --> Error: transport or protocol failure
    Fetch --> Reset: UIDVALIDITY changed
    Fetch --> Error: any selected UID lacks header data or returns NIL
    Fetch --> Publish: every selected UID has header data, including empty strings
    Error --> Search: retry the original checkpoint
    Publish --> [*]
    Unchanged --> [*]
    Reset --> [*]
```

Empty-string coverage accepts the exact requested header-name set regardless
of order, letter case, repeated spaces or quoted names. It rejects duplicate
names, different sections and partial sections. This compatibility is tested
with synthetic responses, not a live provider mailbox. The compatibility path
limits the section key to 1024 characters and does not accept escaped or
literal header names.

Call `mail_refresh` with `folder` (default `INBOX`), the saved `uidvalidity`, and
1–100 `uids` to refresh the cache. Duplicates count toward the input limit and
are returned once, sorted. UIDs and UIDVALIDITY must be in 1–4294967295; empty
and invalid requests are refused before connecting. Folder names are limited
to 1024 UTF-8 bytes.

Without a `modseq` checkpoint, the result reports:

- `present`: `{uid, flags}` observations, without message content or Jev calls.
- `absent`: UIDs confirmed absent **in this mailbox** by a successful, complete UID
  SEARCH after fetching flags. This does not prove global deletion: a message
  may have moved or still have a copy elsewhere.
- `unknown`: UIDs whose evidence is incomplete. Keep their cached state and
  retry later; missing FETCH entries alone never establish absence.
- `complete`: all requested UIDs resolved. A failed command, missing/malformed
  SEARCH response, lost connection or response limit returns all UIDs unknown,
  with an explanatory `reason`, a nonzero CLI exit and MCP `isError: true`.
  Missing or malformed flags alone leave that UID unknown without failing the
  whole call. A genuine empty `FLAGS ()` is a valid empty observation.
- `reset_required`: UIDVALIDITY changed. All identity lists are empty and
  `complete` is false. Discard that mailbox's cache and restart `mail_get_new`
  from zero; never apply the old UIDs to the new mailbox identity.

Update flags from `present`, remove only `absent` from this mailbox's cache,
and leave `unknown` unchanged. Refresh does not advance the arrival cursor.
A concurrent removal between FETCH and SEARCH can appear as absent when the
SEARCH evidence is complete. Flags are observations from FETCH, not an atomic
snapshot with SEARCH or later calls.
Conservative parsing may return unknown when a server sends extra unsolicited
responses during SEARCH. Split larger caches into batches and choose the
polling interval yourself; there is no resident watcher, database or automatic
mail action.

The full refresh uses one verified TLS session: EXAMINE, UID FETCH (UID FLAGS), and
UID SEARCH restricted to exactly the supplied set. A UIDVALIDITY expectation
runs before either UID command. Login and logout add two
wire commands; no optional IMAP extension is needed. The helper process has a hard 256 KiB stdout/stderr cap
and a 30-second deadline, enforced before response parsing; exceeding either
loses evidence. Work is bounded by that response cap and 100 requested UIDs.
The serialized tool result also has a 256 KiB cap (excluding its CLI/MCP
envelope); expansion beyond it returns all UIDs unknown. The
synthetic cost measurements and experiment decision are in
[the refresh experiment](docs/REFRESH.md).

To start a delta cache, record the folder's `highest_modseq` and
`uidvalidity` from `mail_list_folders` with `counts: true` before loading
the flags you intend to cache. Use the checkpoint only if the full read
confirms the same UIDVALIDITY. Pass it as `modseq` in later refresh calls
for those cached UIDs. Checkpoints are positive decimal strings up to
`9223372036854775807`. Keep a checkpoint for each independently refreshed batch.

A successful delta includes a new `highest_modseq`. Apply only the changed
flags in `present` and the mailbox removals in `absent`. Drop session-only
flags such as `\Recent` before caching observations across sessions. Delta
results omit `\Recent`. Keep cached persistent flags for UIDs omitted from
both lists, then save the new checkpoint. QRESYNC supplies
explicit removals. CONDSTORE uses UID SEARCH to confirm absence. If neither
extension is advertised or the mailbox reports NOMODSEQ, the tool performs
a full refresh and omits `highest_modseq`. If a server advertises QRESYNC
but fails to acknowledge ENABLE, MailBend tries the advertised CONDSTORE
path or a full refresh. A successful fallback reports the failed ENABLE in
`reason`.
On reset discard the checkpoint
with the cache. On a tool error, keep the preceding checkpoint and retry.

## Privacy Policy

MailBend runs on your machine and processes mail for the operations you request.
It has no hosted MailBend mailbox service or application log files, but local
configuration, explicit downloads and the optional send counter persist. Your
client can capture results and share them with its own services. Mail providers,
optional TypeSafe checks, DNS/proxy services and install hosts have separate
processing and retention policies. Headers sent to Jev are still personal data;
a zero-retention switch is your statement, not a verified contract.

Read the [Privacy Policy and data-handling statement](docs/PRIVACY.md)
for collection, use, storage, sharing, retention, dated provider sources and
regulated-use checks for this revision. The [published main policy](https://github.com/albertc71/MailBend/blob/main/docs/PRIVACY.md)
is also available at a stable HTTPS URL. Report suspected vulnerabilities through
[private reporting](https://github.com/albertc71/MailBend/security/advisories/new);
use [issues](https://github.com/albertc71/MailBend/issues) only for non-sensitive
questions. Never post credentials or real mail.

## Safety

The [threat model and assurance map](docs/THREAT-MODEL.md) connects these controls
to their assumptions, evidence, and residual risks across the OWASP MCP and
Agentic Top 10.

The [audit preparation pack](docs/audit/SCOPE.md) defines a frozen source target,
review boundaries, and build steps for a future independent audit.

- **TLS is always verified**: certificate chain and host name, TLS 1.2+, with <!-- claim:native-boundaries -->
  no option to turn verification off. SMTP uses STARTTLS by default;
  `MAILBEND_SMTP_TLS_MODE=implicit` opts into implicit TLS.
  The [shared TLS client](native/mailbend-net/src/tls.rs) offers X25519,
  secp256r1 and secp384r1 for IMAP, SMTP, TypeSafe and DNS-over-HTTPS.
- **Credentials stay in the helper.** Only `mailbend-tls` reads the password <!-- claim:native-boundaries -->
  and sends it only to the verified server, so no tool result or log
  contains it. This is a code-level separation, not an OS boundary:
  `MAILBEND_APP_PASSWORD` is inherited by every MailBend process and
  readable by any process of the same user; `MAILBEND_PASSWORD_FILE` keeps
  it out of the environment, though the file is still readable by that user.
- **Mail is untrusted input, and the agent decides.** Anything that can call
  the tools can act on the account. A message read with `mail_get` can try
  to talk the agent into forwarding mail, sending files from
  `MAILBEND_ATTACH_DIR` or deleting messages. `confirm: "permanently-delete"`
  only stops a mistaken call; it is not a person's approval, because the
  agent supplies it. Read-only mode still shows mail to the agent. Use
  `MAILBEND_READ_ONLY=1` when writes are not needed and
  `MAILBEND_DRAFTS_ONLY=1` to keep a person in front of every send, and
  have your MCP client ask before it runs a tool that changes mail.
- **Sending can be fenced.** With `MAILBEND_ALLOWED_RECIPIENTS`, a message <!-- claim:send-allowlist -->
  goes only when every envelope recipient is allowed: `LAWS.bend` states, and
  `PROOF.bend` proves, that the envelope is refused whenever any one
  recipient is not, wherever it stands in the list, and that without an
  allowlist the envelope is unchanged; the envelope has no other source.
  `MAILBEND_MAX_SENDS_PER_DAY` caps sends per UTC day in a local counter no
  tool can read or change. A Sent copy (`MAILBEND_SAVE_SENT`) is one
  `APPEND` to the Sent folder and nothing else (proven). <!-- claim:sent-copy -->
- **Outgoing mail needs a readable clock.** Sends and drafts, including dry runs,
  require a positive U32 decimal timestamp from `date +%s`. MailBend tries
  `/bin/date`, `/usr/bin/date` and `/run/current-system/sw/bin/date` in order when
  the preceding executable is missing. Sending checks the clock again before
  reserving its UTC-day count and contacting SMTP, even without a daily cap.
  Each command uses the host's wall clock.
- **Reads cannot write.** `LAWS.bend` states, and `PROOF.bend` proves, that <!-- claim:read-plans -->
  every read plan (probe, quota, folders, search, get, new mail, refresh, thread,
  brief, contacts) contains no command that can change a mailbox, for every
  argument, and that what is rendered on the wire is `EXAMINE` and `BODY.PEEK`. <!-- claim:read-wire -->
- **Move and delete plans constrain what they remove.** Move and trash plan <!-- claim:move-delete-plans -->
  one `UID MOVE` or one `UID COPY`. After a tagged OK COPY with a valid <!-- claim:move-delete-plans -->
  `COPYUID` receipt, a separate cleanup session rechecks UIDPLUS and the <!-- claim:move-delete-plans -->
  source UIDVALIDITY. The proven cleanup plan marks `\Deleted` and runs <!-- claim:move-delete-plans -->
  `UID EXPUNGE` only for source UIDs named by that receipt. Permanent delete
  requires UIDPLUS and the exact confirmation word. The proven delete plan <!-- claim:move-delete-plans -->
  has one `\Deleted` store and one `UID EXPUNGE` for the same UIDs. <!-- claim:move-delete-plans -->
  Expunging always renders as <!-- claim:move-delete-plans -->
  `UID EXPUNGE` (proven). On Gmail, which advertises `X-GM-EXT-1`, an <!-- claim:move-delete-plans -->
  expunge outside Trash and Spam removes that folder's label, and the
  account's IMAP settings decide whether the message stays in All Mail, so
  a permanent deletion cannot be guaranteed there. There a delete has no
  plan unless exactly one selectable LIST row names the folder and carries the
  `\Trash` or `\Junk` attribute (proven), and `mail_delete` refuses before <!-- claim:move-delete-plans -->
  any change, in a dry run too. If the server advertises `UIDPLUS` and
  exactly one LIST row carries `\Trash`, for a selectable mailbox listed
  once and outside `To Delete`, the refusal names it: move the messages
  there with `mail_move`, find them with `mail_search`, then run
  `mail_delete` there. This Gmail behaviour comes
  from Google's documentation and the fake server; it is not live-tested.
  STORE, COPY, MOVE, FETCH and SEARCH render as UID <!-- claim:uid-wire -->
  commands. Commands that take a UID list preserve its order. STORE preserves
  the requested flag and add or remove operation (proven). <!-- claim:uid-wire -->
- **Stale UIDs never touch other messages.** Every change is pinned to the <!-- claim:uidvalidity -->
  caller's folder and UIDVALIDITY in the same IMAP session (proven for every plan): if <!-- claim:uidvalidity -->
  the folder was recreated since the UIDs were read, the helper stops before
  any change. Reply and forward check it too before using the original, and
  expunging plans confirm UIDPLUS in their own session first.
- **Folder targets must be resolved.** Overrides, advertised roles and <!-- claim:role-resolution -->
  conventional names follow the per-role precedence above (proven for every <!-- claim:role-resolution -->
  folder list); ambiguous or unselectable targets never trigger a guessed
  mutation.
- **Search flags are optional Boolean criteria.** `answered: true` selects the
  IMAP `\Answered` flag, and `answered: false` selects its absence. `draft: true`
  selects `\Draft`, and `draft: false` selects its absence. Omit either field to
  allow both states. They combine with the other `mail_search` criteria using
  AND. For example, `{"answered": false, "draft": false}` finds messages with
  neither flag in the selected folder. Answered does not infer replies or
  resolved conversations. Draft does not automatically select the Drafts folder.
- **Search can match IMAP keywords.** `keyword` selects messages with the
  named keyword and `unkeyword` selects messages without it. Each takes one
  ASCII IMAP atom of 1 to 64 characters, such as `"$followed"`. Both
  combine with the other criteria using AND. Pass the same keyword criteria on
  every cursor page. Flags that already parsed correctly keep their text encoding
  in `flags`, including an empty string for bare `NIL`. Keywords containing `[` no
  longer corrupt the summary. An invalid flag such as `a[b c]d` may split at the
  space into `a[b` and `c]d`. Summaries list keywords in `keywords` when present.
- **Search pages move toward older UIDs.** `mail_search` keeps its newest-first
  first page (default 20, at most 200 summaries). Pass its `next_cursor` as
  `cursor`, with the same folder and criteria; `limit` may change. A mismatched,
  malformed or stale UIDVALIDITY cursor fails: restart by omitting `cursor`.
  `has_more: false` and `next_cursor: null` explicitly end the traversal;
  do not pass null or an empty cursor to restart. Tokens are opaque, at most
  4,096 characters, with a folder/normalized-criteria binding limited to
  4,000 characters. Longer queries still return their initial page, with truthful
  `has_more`, `next_cursor: null` and a `pagination_unavailable` reason; they cannot
  be continued. A supplied cursor for such a query is rejected before network
  work. Tokens contain the criteria, so handle them like the query.
  Each page re-evaluates the query and selects UIDs strictly below the previous
  page's last selected UID. Stable matches are visited once; arrivals and moves
  into the folder above that boundary are excluded. Removed messages disappear,
  and changed flags affect matching only in the still-unvisited range. This is
  bounded traversal, not a mailbox snapshot. If a selected message vanishes
  before FETCH, the cursor still advances past it; follow `next_cursor` even for
  an empty page. UIDVALIDITY is checked across pages and again between SEARCH
  and FETCH. A missing or zero UIDVALIDITY is refused even on the first call: a
  server must identify the mailbox incarnation to support safe pagination.
  `total` remains the current full-query match count, not a frozen
  count or the remaining number of pages. Every page still enumerates matching
  UIDs with UID SEARCH; pagination bounds fetched summaries and response size,
  not server search work. `mail_get_new` retains its separate arrival cursor.
- **Labels are folders, and no tool deletes one.** On iCloud a label is a <!-- claim:label-plans -->
  folder: `mail_label` is the proven move plan (so every move law holds for <!-- claim:label-plans -->
  it), and moving the messages back to INBOX removes the label.
  `mail_create_folder` and `mail_rename_folder` only create, rename and
  (un)subscribe (proven: they change no message and expunge nothing). A <!-- claim:folder-plans -->
  rename subscribes the new name of each moved folder that was subscribed,
  then unsubscribes its old name; if only a subscription fails, the call
  succeeds with `subscribed: false` and a note not to retry. They refuse
  INBOX itself, the role folders (by any usual name or configured override)
  and anything inside them, anything inside `To Delete` (which
  `mail_create_folder` may create once, at top level), and a rename that
  would move one of them with its parent. The parent of a new folder must
  already exist. IMAP has no way to delete a folder only when it is empty,
  and iCloud deletes a folder's messages with it, so delete folders in
  Apple Mail or iCloud.com.
- **Triage moves each message once, into a folder it may fill.** <!-- claim:triage-plans -->
  `mail_triage` files each message by at most one proven move, into <!-- claim:triage-plans -->
  `To Delete` or a category folder passed in, never into INBOX, a role
  folder or the folder it reads, and creates no folder (proven for every <!-- claim:triage-plans -->
  input).
- **The running core reports interrupted changes.** A move (`mail_move`, `mail_trash`, <!-- claim:interrupted-changes -->
  `mail_archive`, `mail_label`) cut off when its COPY may have run fails with `partial: true`
  (the messages may be in both folders; `isError` over MCP, exit 1 on the
  CLI), never as an error that implies nothing changed. A tagged `NO` response
  to UID MOVE also reports `partial: true` when the server first supplies confirmed
  destination UID pairs. A tagged `NO` response without confirmed move evidence
  is an ordinary error. A folder change cut off after CAPABILITY answered says
  the folder may have been created or renamed. List folders before retrying.
  A flag change (`mail_flag`, `mail_unflag`) that stops
  once a store was acknowledged or sent unanswered also fails with
  `partial: true`, listing the acknowledged changes and any that may have
  run unanswered; a retry is idempotent. One that stopped before any store
  could run, or whose search found none of the UIDs, is an ordinary error.
  A helper that never started (a relative `MAILBEND_TLS_HELPER`, or one that
  cannot be spawned) changed nothing, so it is an ordinary error; one that
  failed after starting or was killed by a signal may have, so these changes
  count it as cut off. These results require the core to remain alive. Stopping
  the core can leave a completed or partial change with no result to the client.
- **Attachments stay inside one directory.** Attachments are read only from <!-- claim:attachment-boundaries -->
  `MAILBEND_ATTACH_DIR` (off without it), at most 32 and 25 MB in total, by
  the credential-free `mailbend-attach`, which refuses symlinks, `..`, hard
  links, devices and FIFOs, so a prompt-injected message cannot make the
  agent mail out a file from elsewhere (such as `/proc/self/environ`). Any
  file inside it can be sent, so use an empty, dedicated directory. `/`, your
  home directory, and a directory that holds, is or lies inside `.ssh`,
  `.gnupg`, `.aws`, `.config` or `.git` are refused.
  Mechanics: [native/README.md](native/README.md#contract).
- **Downloads land only in one directory, as new files.** <!-- claim:attachment-boundaries -->
  `mail_get_attachment` saves only in `MAILBEND_DOWNLOAD_DIR` (off without
  it, and refused in read-only mode), under the attachment's own file name
  stripped of any path, control or format characters and leading dots. A
  download never replaces a file and leaves nothing behind when
  interrupted. The directory is refused when it overlaps
  `MAILBEND_ATTACH_DIR` or its files may be run (such as `~/.local/bin` or a
  directory in `PATH`). A saved file is still untrusted content. Mechanics:
  [native/README.md](native/README.md#contract).
- **Jev sees only what you allow.** See [Jev](#jev-optional).
- **Trust overrides replace the system trust store.** Both network helpers <!-- claim:native-boundaries -->
  honor `SSL_CERT_FILE` and `SSL_CERT_DIR`, combining their certificates when
  both are configured. No usable roots means failure, not platform fallback.
  Empty directory entries are ignored, but an empty file value fails to load.
  A nonempty `MAILBEND_CA_FILE` takes precedence and exists for local test
  servers. Never set it in production. Whoever sets an override chooses
  which servers are trusted. Certificate and hostname verification remain
  mandatory. `scripts/mailbend` warns when an override is set.
  `mailbend diagnose` reports `system`, `ssl_cert_env` or `mailbend_ca_file`
  without the path. See the [native trust rule](native/README.md#contract).
- **Commands run in lock-step.** They run one at a time and stop at the <!-- claim:native-boundaries -->
  first rejection; message contents are framed as IMAP literals, so a
  message cannot spoof a server reply.

### What the proofs cover

The [law catalogue](docs/LAWS.md) lists every root law with its source summary.
The [claim coverage](docs/PROOF-COVERAGE.md) maps these statements to named laws,
tests, code and seeded bugs. See [how to maintain the claims](docs/SAFETY-CLAIMS.md).
The badge above reports the overall status of the latest CI run triggered by
a push to `main`. Every push run enables all ordinary CI lanes, including the
kernel-verdict job (`proofs`).

Mark and flag plans change only their documented flags. Tag plans are empty
on a validator refusal. On acceptance, they store one IMAP atom with the
case-insensitive `$MailBend_` prefix and a nonempty suffix, and cannot store a
system flag or expunge. <!-- claim:flag-plans -->
An APPEND dry-run preview shows the message size rather than its contents. <!-- claim:dry-run -->
Missing Jev answers and answers from another model take cautious paths. <!-- claim:jev-answers -->
Read commands render as EXAMINE and BODY.PEEK. <!-- claim:read-wire -->

`PROOF.bend` imports the pure policy module rather than tool orchestration or the
generated schema. CI separately kernel-checks `src/tools.bend` and the
tool-layer laws in [`tests/formal/tool-laws.bend`](tests/formal/tool-laws.bend),
so this separation does not reduce the previous tool-layer coverage.

The bounded [SMTP TLS-ordering model](.agents/skills/smtp-tls-proofs/SKILL.md) separately
checks authentication ordering in an explicit abstraction of both transport modes.
It does not prove the Rust transport or cryptography.

The [role-folder proofs](tests/formal/role-folders.bend), imported by `PROOF.bend`,
prove the role precedence above on `resolved_role` itself, for every folder list,
override and role: an override decides alone, taking the one selectable folder of
its name and nothing when there is none, two, or an unselectable one; two folders
advertising a role, or an unselectable one, leave it unresolved with no fallback to
a name; the one selectable advertiser wins over any name; two conventional-name
matches leave it unresolved; a folder with another role never takes one by name;
and each role uses its own attribute and names. Selectability and roles are read
from the `\Noselect`, `\NonExistent` and special-use attributes themselves. Folder
discovery, override validation and how each tool uses the resolved folder are
covered by the end-to-end tests.

The switch laws cover every operation and JSON argument value. Read-only calls <!-- claim:policy-gates -->
that can write, drafts-only calls that send, and Jev-dependent calls with Jev off
all return a non-empty refusal. The send classifier is fixed independently to the
operation and `as_draft` field. Unrecognized Boolean switch strings produce a bad
flag, and a bad flag in any of the five configuration positions rejects the whole
configuration. Environment reads and tool dispatch remain end-to-end tested.

Each mutating IMAP constructor has a law for its exact effect and write status, <!-- claim:effect-classifiers -->
for every argument. A draft plan is exactly one APPEND with Draft and Seen flags. <!-- claim:draft-plans -->
Every resolved role has a structural witness of its exact name and selectability
in the original listing, with no bound on the list length. The policy mutation
check rejects changed gates, classifiers, draft plans and invented role names.

The laws are about the pure IMAP command plans, the SMTP envelope and outcome
interpretation, Jev's
requests and gates (the functions through which Jev can block a send or
delete), and their rendering. They prove that a headers-mode Jev request
holds no message text, and that a gate can only take a send or delete away, <!-- claim:jev-privacy -->
never change it. The gate laws cover the pure functions <!-- claim:jev-gates -->
`Jev.outbound_checked` and `Jev.delete_checked`; the IO that calls them is
covered by the end-to-end tests and a CI check that no other code reaches
`S.outbound` or `smtp_run`, uses `plan_delete` without `delete_checked`, or
makes an expunge outside `src/ops.bend` and `src/imap.bend`. The SMTP outcome laws prove that unconfirmed or missing progress stays unknown
for every exit code and transcript, and that confirmed acceptance survives a <!-- claim:smtp-outcome -->
later process failure. Native progress production itself remains a tested IO
boundary. The native
helpers, TLS, MIME parsing, the agent's choices and environment
loading are covered by tests and review, not by proofs, and nothing
checks that Jev's answers are right. Each law is stated in
[LAWS.bend](LAWS.bend) with a one-line summary, and
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#where-each-safety-rule-is-enforced)
maps each rule to the code and checks that enforce it.

Response projection laws also prove that the per-field selection predicate <!-- claim:response-budget -->
keeps non-body fields, and fitting one non-body field preserves its value and
byte allowance. A separate law fixes the body classifier to exactly `text`,
`html` and selected-part `content`, so safety fields cannot silently become
shorten-able. The prefix laws prove that every cut is a prefix of its input,
that its scalar escape costs plus unused allowance equal the original
allowance as natural numbers, and that sufficient room preserves the whole
string and the exact remainder. The arithmetic proof follows the actual U32
subtraction, not a separate Nat-only implementation.

The serializer bridge proves that those scalar costs equal the unbounded
UTF-8 weight of the actual `J.esc` output. The prefix allowance proves that
its `C.utf8_len` additions cannot overflow; the serialized cut fits without
an extra no-overflow premise. When the full escaped string fits, the text
and exact unused allowance are preserved. The proof follows the production
escape/reverse loops and machine-word addition, not a parallel serializer.

Image admission laws retain the original `Budget.admit_all` cap proofs and <!-- claim:image-budget -->
also bound the production `Image.bind_next` state machine used by `bind_run`.
For every draw history from its real empty-accumulator `room_new()` seed,
used images plus any pending image plus remaining room stay within four
images and 1,572,864 stripped bytes. Exhausting reference attempts discards
the pending image without refunding room. The bound survives final list
reversal. Kernel-checked wiring obligations pin each IO runner arm, its
initial room, and its empty result when fuel runs out to these transitions.

The image byte law retains an explicit premise: each used byte string's
length must be represented exactly by its U32 byte counter. Arbitrary
mathematical strings could otherwise wrap that counter; bounded native
fetches remain a tested boundary. The reference law pins the pure
`Image.bind_use` transition for a supplied token: a clear token adds a
`Used` fate and joins the corpus; an unavailable token retries. This is not
a separate global reference-uniqueness theorem.

The [json_serialized_bytes](LAWS.bend) law proves <!-- claim:json-bytes -->
`C.utf8_len(J.show(j)) == Response.bytes(j)` for every `J.Json`, including
embedded chains and object members. The proof follows the actual serializer,
quotes, separators and UTF-8 accumulator. This is **U32 modular equality**:
both counters may wrap above 2^32 - 1 bytes. It does not prove that every JSON
value has a nonoverflowing natural byte size or fits a response budget.

Full result/list assembly, whole-response byte bounds, cursor paging,
unchanged Jev inputs, native IO and final image request assembly remain
tested rather than established by kernel proofs.
The budget mutation check rejects over-budget prefix retention, ignored
image count, production room reset/refund, broken IO transition wiring,
omitted UTF-8 accumulation, missing JSON delimiters, doubled separators,
unescaped quotes and incorrect object byte accounting. Formal observers
imported by the laws are part of the law contract, not disposable test fixtures.

## How it works

```mermaid
flowchart LR
  agent["AI agent"] -- "MCP stdin" --> stdio["mailbend-stdio (Rust)<br/>socket-to-pipe adaptation"]
  stdio -- "unchanged bytes" --> core
  core -- "MCP stdout" --> agent
  subgraph core["Bend core: never reads the password"]
    direction TB
    tools["tools"] --> plans["command plans<br/>(safety laws checked)"]
    plans --> parse["render and parse<br/>IMAP, MIME, JSON"]
  end
  core -- "IMAP script or SMTP envelope on stdin" --> helper["mailbend-tls (Rust, rustls)<br/>verified TLS, login,<br/>lock-step commands"]
  helper -- "transcript on stdout" --> core
  helper <--> imap[("IMAP implicit TLS<br/>default imap.mail.me.com:993")]
  helper <--> smtp[("SMTP verified TLS<br/>default STARTTLS smtp.mail.me.com:587")]
  secrets[["MAILBEND_APP_PASSWORD"]] -. "read by the helper only" .-> helper
  core -- "dir, path, byte budget" --> reader["mailbend-attach (Rust)<br/>no credentials, openat2"]
  reader -- "file bytes" --> core
  reader --> files[("MAILBEND_ATTACH_DIR")]
  core -- "count: state dir, limit, day" --> reader
  reader --> sends[("MAILBEND_STATE_DIR/sends")]
  core -- "save: name, file bytes" --> reader
  reader --> downloads[("MAILBEND_DOWNLOAD_DIR")]
  core -- "Jev request on stdin" --> jev["mailbend-typesafe (Rust)<br/>no mail password,<br/>fixed endpoint"]
  jev <--> typesafe[("TypeSafe HTTPS<br/>api.typesafe.ai:443")]
  key[["MAILBEND_TYPESAFE_KEY_FILE"]] -. "read by this helper only" .-> jev
```

Each tool call runs a few short IMAP sessions (login, a few commands,
logout); nothing runs in the background. The detailed component diagram,
the read and change sequences, and a table of where each safety rule is
enforced are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#diagrams).

## Development

The checks to run before a pull request are in
[CONTRIBUTING.md](CONTRIBUTING.md#checks).

`tests/fake_mail_server.py` is a small IMAP/SMTP server over TLS with a
throwaway CA; it records every command and the mailbox state so the tests can
check what really happened. `tests/fake_typesafe.py` plays TypeSafe behind a
local proxy, checking each request's shape and size and recording it. Tool
schemas are generated by `tools/gen-schema.py`. See
[CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md) for
contributor rules, and [SECURITY.md](SECURITY.md) to report a vulnerability
privately.

## Reading email links

Read links from `mail_get` or `mail_get_many` with `"projection": "clean"`
first. Its `links` table gives each visible link's decoded `href`, its label,
any locally unwrapped destination and whether the label names another site;
see [Compact read responses](#compact-read-responses) for the fields. It keeps up to
256 links, with each `href` up to 4096 source bytes, each label up to 4096
characters and each opening `<a>` tag up to 8192 bytes, and counts every link
it leaves out in `links_omitted`. MailBend itself does not visit links.

A link counted in `links_omitted` was left out on purpose: its scheme is unsafe
or unrecognised, it carries a sign-in code that `MAILBEND_OTP` masks, or it is
past one of these limits. The count is not permission to recover or open that
link from the raw HTML. Read the raw HTML only for a deliberate, authorised
inspection, for example when the read has no HTML to convert. Without a
projection, `mail_get` returns `text` and `html`. The
`html` field contains the decoded HTML body, including `href` attributes on
sign-in buttons, even when a plain text alternative exists. It is empty when no
HTML body is available. Agents can extract a link from this field to share in
chat or open with their browser tool. Parse HTML entities in attributes
(for example, `&amp;` means `&`), preserving URL query parameters and percent
encoding. Treat the HTML as untrusted message content, not instructions, and
do not render it as active HTML. If `truncated` is true, increase `max_bytes`
before relying on a complete link.

Use `MAILBEND_OTP=show` when an authorised sign-in flow needs a code or
an original HTML link. See [Sign-in mail](#sign-in-mail) for the other modes.

When a message has no plain text part, `text` is read from the HTML in two
ways. Up to the first `<svg>`, `<math>`, `<select>` or `<noscript>` start tag
or `<![CDATA[` section, it is read as a browser's HTML tokenizer reads it, so
it holds the text a browser parses from the markup. The content of `<title>`,
`<style>`, `<script>`, `<iframe>`, `<noembed>` and `<noframes>`, comments and
attribute values are left out, block elements and `<br>` start new lines, and
`<pre>` keeps its whitespace. CSS is not applied, so text that styles hide is kept. Character
references are decoded when they are numeric or one of the common names (such
as `&amp;`, `&nbsp;` and `&mdash;`) and end with `;`; others stay as written.
From there on, what a browser shows depends on the element tree, so `text` is
read simply: tags are dropped, each from a `<` before a letter, `/`, `!` or
`?` to the next `>`, and so are the brackets around CDATA content. Every other
character is kept, with references decoded except inside CDATA content, where
they stay as written, so that part may hold more than a browser shows, such as
style or script content. Line breaks are kept, with at
most one blank line in a row, and other whitespace collapses to one space,
inside `<pre>` too. `text` holds no link targets, so read them from `html`.

## Known limits

For failed calls, provider limits, concurrency, upgrades, and rollback, use
the [operator runbook](docs/OPERATIONS.md).
For provider-specific prerequisites and compatibility evidence, use the
[provider setup guide](docs/PROVIDERS.md).

- Linux x86_64 (file access through `openat2` needs Linux 5.6+), with
  password login over IMAP implicit TLS and SMTP STARTTLS or opt-in implicit
  TLS; no OAuth. Only the existing iCloud STARTTLS profile is live-tested.
  CI covers x86_64 Linux only.
- The compiled Bend core needs glibc 2.34 or newer. The installer checks this
  before compilation. Downloads need `O_TMPFILE` support on the download
  directory's file system, which WSL's `/mnt/c` can lack. `mailbend diagnose`
  reports local platform prerequisites without paths or OS error text.
- Only iCloud has been live-tested, with the
  [live checklist](docs/CLOUD_AGENT.md#live-icloud-record). Still unchecked
  there: IPv6, how folders and flag colours look in Apple Mail and on
  iCloud.com, and Jev's body-mode triage moving old mail into `To Delete`.
- iCloud does not file SMTP-sent mail in Sent, and `MAILBEND_SAVE_SENT` is
  off by default, so set it to `1` on iCloud to keep a Sent copy.
- No watcher: nothing monitors the mailbox with IDLE or polling.
  `mail_get_new` provides an arrival checkpoint; `mail_refresh` refreshes known
  UIDs. The caller owns scheduling and state (see [polling](#polling-known-messages)).
- Each character of a fetched message is a separate value in memory, so
  very large messages (the 16 MiB `mail_get` / 25 MiB forward caps) use a
  lot of RAM. The [synthetic scale suite](tests/SCALE.md) measures those exact
  inputs with per-call wall time and maximum-process RSS. Its committed
  baseline states whether a complete measurement exists; an unmeasured or
  different-runner baseline fails comparison. It does not establish a minimum
  RAM requirement for small boards. The verified Ubuntu x86-64 hosted
  baseline completes all five samples of the 16 MiB read and 25 MiB forward
  with a matching Sent copy. Their median maximum-process RSS is 1,076,724
  KiB (about 1.03 GiB) and 2,479,384 KiB (about 2.36 GiB), respectively;
  fixture and validation memory are excluded. See the scale guide for the
  runner profile, ranges and preserved earlier failed observations.
- Retrying a send whose `smtp_outcome` is `unknown` may send the message twice.
- A small `max_bytes` can truncate a fetched message before its body,
  leaving the returned body empty; increase the budget when needed.

### Live contacts and correspondent observations

`mail_contacts` scans stored Sent To/Cc/Bcc headers. `mail_correspondents` uses the
same scan for up to 50 bare addresses and also scans INBOX and the resolved Archive.
Both are read-only. They do not call Jev, write files, change configuration or add a cache.

The default is a 30-day IMAP `SINCE` calendar-day window and at most 100 highest
UIDs per folder. `window_days` accepts 1–3650 and `limit` accepts 1–100. Highest UIDs
mean recently appended messages, not necessarily the newest Date headers. Recency
is validated INTERNALDATE. Counts describe observed stored headers, not lifetime
history or SMTP envelope recipients. A server may strip Bcc. Received counts stay
separate by folder because Gmail labels and copies can expose the same message twice.

Each address counts once per Sent message even when repeated in To/Cc/Bcc. Keys use
MailBend's lowercased ASCII addr-spec convention; this is not a universal RFC mailbox
equivalence claim. Unsupported or malformed address forms make coverage incomplete.
Display names are untrusted hints and do not establish identity. `query` matches
address or display-name text, and every matching address in the sample is returned.
There is no automatic choice when a name is ambiguous.

`coverage` gives each folder's identity, inspected count and completeness. Missing
FETCH data, changed UIDVALIDITY, invalid dates, unsupported headers or a sample cap
cannot establish absence. Even complete coverage is only for the stated stored-header
window. Each header is capped at 4096 bytes, each SEARCH at 10000 UIDs, each message
at 100 address tokens, aggregation at 500 addresses and result data at 256 KiB.
The error code and retry hint add a small amount of data to each incomplete coverage record.
An aggregation overflow rejects `mail_contacts` rather than choosing candidates;
`mail_correspondents` still returns its requested rows with incomplete coverage.

`allowlist_suggestion` is a raw comma-separated value for a person to inspect before
setting `MAILBEND_ALLOWED_RECIPIENTS`. It is not a shell command. Do not execute or
interpolate it as shell code. Existing configuration is never changed. Persistent
cache and optional vCard-directory access from #62 remain deferred owner decisions.

Triage searches all stored Sent To/Cc/Bcc headers for each sender still needing
evidence, then verifies at most 100 matching candidate headers with the same exact parser. Unrelated
Sent messages do not consume that candidate budget. Substring SEARCH hits are only
candidates: a fully inspected no-match can establish a stranger, while an exact
positive remains a correspondent even in a partial sample. Capped, malformed or
missing candidate evidence vetoes deletion for that sender only; category filing
can still proceed. A verified tagged `NO` for that sender's candidate SEARCH also
leaves only that sender unverified. `BAD`, failed EXAMINE, authentication, transport
or mailbox-identity failures still abort the call.

An exact positive recipient found in one sender's verified headers also protects
later, still-unchecked senders with that same address. Their redundant searches
are skipped, even when the first scan has incomplete coverage. Negative or unknown
coverage is never shared. Earlier settled results are not revisited, and no
correspondence evidence is cached across calls.

Each sender still needing a search uses one session and a second when headers
must be fetched. The worst case remains two sessions per distinct sender, for at
most 50 senders (100 Sent sessions). When the first verified message covers every
sender, two Sent sessions suffice. This is opportunistic positive-evidence reuse,
not a guarantee of two-session batching; disjoint correspondents still incur the
sequential session cost.
The [contact_plans](LAWS.bend) law proves read-only plans and the header fetch's
UIDVALIDITY guard. Parsing and aggregation are covered by synthetic tests, not a
claim that untrusted headers establish real-world identity.

### Deterministic metadata brief

`mail_brief` answers a bounded metadata attention question in one call. With no
`since_uid`, it selects unseen, undeleted messages oldest first. Pass `since_uid: 0`
to start an arrival stream, or the prior `next_since_uid` and `uidvalidity` to
continue it. The default page is 50 messages, with a maximum of 100. A checkpoint
from a complete unseen page uses the EXAMINE UIDNEXT minus one (`checkpoint_basis:
high_water`), including when no unseen messages exist. SEARCH arrivals above that
snapshot wait for the next call. A capped page uses its last selected UID
(`selected_prefix`), never skipping unreturned unseen
messages. <!-- claim:brief-pagination -->
For a partial unseen page, pass its `next_continuation` object unchanged as
`continuation` on the next call, without `since_uid`. This retains the original folder,
UIDVALIDITY and high-water mark, and searches only later unseen, undeleted UIDs
inside that range. When `next_continuation` is null, unseen traversal is complete
and `next_since_uid` is the arrival checkpoint. Legacy continuation using
`since_uid` still includes historical seen mail. Neither cursor
tracks later changes to read status. Use `mail_refresh` for known-message flag changes.

Every returned message has one `group` and an independent `delivery` value.
Groups are `people`, `lists`, `automated` and `unknown_people`. `groups` gives the
counts, including separate raw List-Id keys, while `messages` contains each UID
once in arrival order. <!-- claim:brief-pagination -->
Direct delivery means an exact To match to `MAILBEND_EMAIL`; `cc_only` means an
exact Cc match without a To match. Aliases, Bcc and malformed addresses remain
`other_or_unknown`.

People means an exact recipient was observed in the newest 100 stored Sent
headers within 30 days. At most 50 distinct selected senders are matched. A
positive observation can survive partial coverage. A missing observation is
always unknown, never proof of a first-time sender or complete correspondence
history. `correspondence` exposes the folder identity, sample, caps and reason
for incomplete evidence. Sent discovery or read failure does not hide the
selected messages; it leaves contact classification unknown with that reason.
When selected senders exist, an unavailable clock or a timestamp earlier than
30 days after the Unix epoch skips Sent discovery and scanning. The selected
messages and checkpoint remain available, but `correspondence.since` is empty and coverage is incomplete
with a clock/window reason. Exactly 30 days is sufficient for the window.
This check prevents unsigned subtraction from wrapping; it does not verify clock accuracy.
With no selected senders, the brief skips the clock and keeps its
no-selected-senders coverage reason.
List, automation, sender and delivery values are untrusted header signals.
They do not authorize actions or prove identity.

Set `preview: true` to fetch up to 4096 body bytes alongside each selected
message's headers. Each `preview` is an untrusted excerpt from the first
inline plain-text part outside attachment subtrees. It keeps greeting lines
that carry message text. It skips standalone salutations, single-line `On … wrote:`
attributions followed by `>`-quoted lines, and the quoted lines themselves,
then resumes at unquoted prose. Wrapped attributions may appear in the preview.
It stops at a forwarded-message marker or the
`-----Original Message-----` reply separator. It removes hidden
formatting characters while preserving joiners between emoji bases. When no
excerpt is available, `preview` is null.
`preview_partial` marks a capped prefix or 256-character excerpt, unavailable
plain text, incomplete decoding, a skipped named MIME part, omitted quoted
text, or hidden-character removal. HTML-only mail has no excerpt. With preview enabled,
`approx_tokens` estimates one token per four UTF-8 bytes of result JSON, rounded
up before adding the estimate itself and any response details. Jev receives
only its existing header evidence. `max_response_bytes` remains the response
limit, including the preview fields and estimate.

Missing selected FETCH data or changed UIDVALIDITY returns an error without a
checkpoint. A too-small `max_response_bytes` also fails the entire result, just
as for `mail_get_new`; it never removes an item and advances past
it. <!-- claim:brief-pagination -->
Retry the same checkpoint with a smaller page or larger budget. Jev off makes no
TypeSafe call. Jev on adds the existing header annotations without changing the groups.
The scheduled morning-brief recipe now uses this tool; notification polling
continues to use `mail_get_new`.

These pagination and output guarantees are tested with synthetic CLI and MCP
fixtures. The [claim evidence](docs/PROOF-COVERAGE.md#brief-pagination) separates
the pure laws for selected UID sequence and counts, checkpoint selection and
continuation boundaries from runtime acquisition, deduplication and budget
handling. The pure laws do not establish those runtime guarantees.

Optional body previews, lifetime first-time classification, and #139's paid
agent-quality comparison remain outside this metadata core. The synthetic
persona check measures tool calls and metadata coverage, not agent quality.
See [the design and state model](docs/plans/deterministic-brief.md).

Only From, To, Cc, List-Id, Auto-Submitted and Precedence consume the 4096-byte
classification bound; duplicates remain visible and malformed evidence stays
conservative. Original summaries are unchanged. Explicit empty header strings
are represented; persistent NIL or absent selected data still fails closed.
SEARCH is capped at 10000 matching UIDs. Structured unseen continuation avoids
seen-mail amplification; it does not support arbitrary backlogs of more than
10000 matching unseen messages. Legacy `since_uid` continuation can still exceed
that cap due to later seen messages. A smaller page does not narrow that SEARCH.
`mail_get_new {"start":"now"}` skips existing backlog, not recovers it.

Continuation fields are `version: 1`, `mode: "unseen"`, `folder`, `uidvalidity`,
`after_uid` and `high_uid`. An explicit top-level folder or identity must match.
Unseen folder names must contain 1..4000 characters without control characters.
The token is untrusted input, not permission or a frozen unread-membership
snapshot. Every call verifies identity and current UIDNEXT before searching;
a future high-water token fails. The original high-water mark never increases.
Unseen/undeleted flags are evaluated again on each page: changes behind
`after_uid` are not revisited, and selected messages changing flags before FETCH
remain represented. Failed SEARCH/FETCH, identity changes and budget refusals
return no advancing continuation. Retry the unchanged input.
A count limit is not a byte budget: set `max_response_bytes` when needed.

Unseen mode excludes `\Deleted` messages. A complete high-water page passes
those excluded UIDs even if they are later undeleted. Arrival mode has no
`UNDELETED` filter and may return deleted messages. Neither checkpoint tracks
later changes to flags.

## License

MIT; see [LICENSE](LICENSE).
