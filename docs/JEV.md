# Jev: optional checks by TypeSafe

Jev is [TypeSafe](https://docs.typesafe.ai)'s model. With `MAILBEND_TYPESAFE`
on, MailBend asks Jev typed questions about messages, and MailBend's own code
decides what the answers mean. The [README](../README.md#jev-optional) lists
which tools ask Jev. With Jev off, no tool asks it. The independent
[local secret scan](../README.md#local-secret-scan) can still block sends.

Read the [privacy and data-handling statement](PRIVACY.md) before enabling Jev.
It covers provider terms, retention statements and unresolved account checks.

## What Jev can and cannot do

In every tool except `mail_classify` and `mail_triage`, Jev can only block an
action or add notes; it never approves one. In those two tools Jev's answers
are the result, but they can only choose among existing folders and
`To Delete`. In no tool can Jev delete mail, create a mailbox, add a
recipient, resolve a folder role or approve an action.

A block only takes an action away: a send that goes ahead keeps exactly the
envelope the allowlist gives, and a delete exactly its plan. Which of these
rules are proven and which are tested is in
[What the proofs cover](../README.md#what-the-proofs-cover).

## Settings

These settings are checked even when Jev is off, and any bad value fails
every tool:

| Setting | Effect |
| --- | --- |
| `MAILBEND_TYPESAFE` | `1`/`true` turns Jev on; `0`/`false`/empty keeps it off. Read-only mode still hides `mail_triage`. |
| `MAILBEND_TYPESAFE_KEY_FILE` | Required when on: the absolute path of a file you own with mode 600 holding only the TypeSafe key, with the same rules as `MAILBEND_PASSWORD_FILE`. Only `mailbend-typesafe` reads it. |
| `MAILBEND_TYPESAFE_CONTENT` | `headers` (the default) or `body`; see [What leaves the machine](#what-leaves-the-machine). |
| `MAILBEND_TYPESAFE_SENDER` | `1`/`true` shares derived sender evidence in read annotations, classification and triage. `0`/`false`/empty leaves it out by default. Any other value fails every tool. |
| `MAILBEND_TYPESAFE_PHISHING` | `1`/`true` enables the [phishing screen](#phishing-screen) for read annotations and replies when Jev is on. `0`/`false`/empty leaves it off. Any other value fails every tool. |
| `MAILBEND_JEV_STRICTNESS` | Unset or `default` asks one category question. `strict` opts in to two opposite-order category questions with folder path and parent descriptions and requires at least 0.85 confidence on both answers. It also blocks a send or permanent delete when a veto answer is Mid. Any other value, including an empty value, fails every tool. |
| `MAILBEND_TYPESAFE_IMAGES` | `1`/`true` lets `mail_classify` send in-range PNG and JPEG parts. `0`/`false`/empty leaves them out. Any other value fails every tool. On requires `MAILBEND_TYPESAFE_CONTENT=body` and `MAILBEND_TYPESAFE_ZERO_RETENTION=1`. |
| `MAILBEND_TYPESAFE_ZERO_RETENTION` | `1`/`true` is your statement that the TypeSafe account has a zero-retention plan; `body` mode is refused without it. MailBend cannot check this statement. |

Leave TypeSafe's query-sharing opt-in off. It is off by default and is
separate from your account's zero-retention terms.
[TypeSafe's Jev 1.14 announcement](https://typesafe.ai/blog/jev-1-14#opt-in-to-help-us)
describes the opt-in.

Never put the key in `MAILBEND_TYPESAFE_API_KEY`: when that variable is set,
even empty, every tool fails with a configuration error, so the key never
reaches a process that holds the mail password. On a cloud computer, see
[how to write the key file](CLOUD_AGENT.md#optional-jev).

## What leaves the machine

Folder names and category options can accompany TypeSafe requests, including
in headers mode. In strict mode, classification and triage send each folder's
full path and parent path as its option description. A top-level option has
a null parent.

Requests go only to `https://api.typesafe.ai/v1/systemone`, a constant in
`mailbend-typesafe`, over verified TLS.

- For reads, classification, triage and deletion in `headers` mode, a
  message is sent as its UID, its decoded From, To, Cc,
  Subject, Date, List-Id, List-Unsubscribe, Auto-Submitted and Precedence
  headers, and its attachment names. MailBend counts Unicode tags, bidi
  controls and zero-width characters in those decoded headers and sends the
  counts for affected fields in `header_hidden_unicode`.
- With `MAILBEND_TYPESAFE_SENDER` on, read annotations, classification and
  triage also send a `sender` object in both content modes:
  the display name, address, domain, SPF, DKIM, DMARC and ARC verdicts,
  From-domain alignment, Reply-To and display-name address differences,
  and Punycode or Latin/Greek/Cyrillic mixed-script indicators. Triage
  includes `first_contact` from its existing Sent lookup when it can
  establish the result. True means that a complete candidate scan found
  no exact match in stored Sent mail. False means it observed a match.
  Other cases are null. `include_sender` only affects the read response to
  the caller. MailBend keeps raw `Authentication-Results` and `Received`
  fields local. Every SPF, DKIM and DMARC result requires an exact From-domain
  match. MailBend reports `unverified` when the result has a missing or
  different domain.
  See [sender authenticity](../README.md#sender-authenticity).
- With the phishing screen on, read annotations and replies also send the
  derived sender identity, Reply-To difference and lookalike indicators.
  A From field with several mailboxes sends these facts for each parsed address.
  Read annotations include the first-contact result when the Sent lookup
  can establish one. Authentication verdicts are sent only with the separate
  sender-sharing setting on. Raw Reply-To and Authentication-Results headers
  stay local. In body mode, the request includes a link-mismatch value.
  A detected mismatch is true even on a partial read. The value is false
  only when the fetch and MIME tree establish full link coverage. A selected
  text read uses its complete section and BODYSTRUCTURE, including valid
  parameter pairs. Both paths apply the same rule to the parsed MIME tree.
  Media types are case-folded after removing parameters and RFC 2045 comments.
  The leaf allowlist is `text/plain`, `text/html` (which must be scanned),
  `image/*`, `audio/*`, and `video/*`. Any other leaf type or a multipart
  the reader cannot parse or inspect leaves coverage incomplete. Every HTML
  part must decode successfully with a known transfer encoding and exact
  charset conversion, and every anchor must be evaluated within the
  65,536-character scan limit. Incomplete coverage gives null when no
  mismatch was observed. Examples include malformed BODYSTRUCTURE
  parameters, omitted HTML attachments, additional nonempty HTML bodies,
  anchors the scanner cannot evaluate, and HTML regions it cannot inspect.
  A reply may also send a locally scanned excerpt of the original, capped at
  4,096 escaped bytes. If the original excerpt or its headers trip the secret
  scan, the reply uses its ordinary outgoing checks.
- In `body` mode, `mail_get`, `mail_get_many`, `mail_classify`, `mail_triage` and
  `mail_delete` also send up to 16 KB of each message's text: its whole
  text/plain part, quoted lines and lines after a `-- ` signature delimiter
  included, then the text MailBend converts its HTML part to. This covers
  the `text` that `mail_get` returns. Like `mail_get`, `mail_get_many` sends
  each returned message for annotation, including with `projection=metadata`.
  Jev never receives the raw HTML that
  `mail_get` returns in `html`, and this document makes no promise about
  which parts of the markup the conversion leaves out. A message whose text
  is longer, or that had a second text or HTML part left out, counts as
  only partly seen. This also applies if decoding a text or HTML part
  loses bytes or uses a fallback for an unsupported charset, or if the
  text or HTML still holds a replacement character (U+FFFD). See
  [what `checked` covers](#what-checked-covers).
  With `MAILBEND_OTP=redact` or `block`, each message's text is limited to
  16,384 bytes after JSON escaping, including messages without a matched code.
  Cutting text to fit this limit gives partial coverage.
  When the text sent contains hidden Unicode, `text_hidden_unicode` reports
  its counts after the text cap and request budget have been applied.
  When present, `content_signals` counts C1 controls and ISO-2022 escape
  starts in decoded headers. After a whole-message `mail_get` or `mail_get_many`,
  it can also carry counts and an alternative-part mismatch flag from content
  already fetched for the caller. Requests add this field only when a signal is
  present. The local preheader byte count is excluded from the request.
  Headers-mode requests retain their existing serialization. Body-mode
  requests add a decoding notice when decoding is inexact and it fits.
- With `MAILBEND_TYPESAFE_IMAGES` on, `mail_classify` also sends PNG and JPEG
  parts that are within TypeSafe's pixel rules and MailBend's own cap (at
  most four images and 1,572,864 decoded bytes in one request). Other tools
  do not. A part outside those rules is skipped and reported; it is not
  resized or re-encoded. MailBend removes JPEG APP1 through APP13, APP15,
  and COM segments locally before sending, including EXIF, XMP, and ICC
  profiles. APP0 and APP14 remain. APP0 is retained in full, including
  JFIF/JFXX thumbnails, which can contain an uncropped version of the image.
  It copies the scan bytes unchanged and
  drops bytes after EOI. JPEGs with metadata between scans or unsupported
  frame changes are skipped as `unreadable`.
  For PNG, it removes `tEXt`, `zTXt`, `iTXt`, `eXIf`, and `tIME` chunks
  before and after IDAT. All other chunks and their CRCs remain unchanged.
  A truncated walk, missing image terminator, or PNG with trailing bytes
  is skipped as `unreadable`, never sent unstripped. The request budget
  counts the stripped bytes. The original file and fetch caps still apply.
  The production Bind transitions' count and byte caps are kernel-proven,
  including pending images, failed reference draws and final list reversal.
  The IO runner's arms are pinned to those transitions. The byte law requires
  each used string's length to fit its U32 counter exactly. Native fetches
  and complete request assembly remain tested IO boundaries. The reference
  law covers the supplied-token pure transition, not global uniqueness.
  These checks validate framing, not compressed pixels. TypeSafe still
  handles decoding failures.
  The request carries `TypeSafe-Danger-Zone-Images: true` only when an image is
  actually sent. TypeSafe refuses a whole request when it cannot
  use one of its images (a damaged file, for example), so a refused request
  that carried images is asked once more without them; see
  [`mail_classify`](#mail_classify).
- List reads (`mail_search`, `mail_get_new`, `mail_get_thread`) send header
  facts only, even in `body` mode, and number messages by position instead
  of UID.
- A send is described by its header fields (from, to, cc, bcc, subject), its
  attachment names and the header facts of the original it answers or
  forwards; its body only in `body` mode.

Selected `mail_get` content keeps this annotation policy: parent header facts
are available in either mode; body mode adds only the selected part's readable
text, explicitly identified as a selected, incomplete view of the message.
Binary parts do not contribute binary data to Jev, except the PNG and JPEG
parts an opted-in `mail_classify` sends. The read result's
`scope: "selected_part"` and `message_complete: false` prevent a section's
`complete: true` from implying the whole message was checked. Unrelated MIME
bodies are not fetched. A metadata-only section list does not ask Jev.


With `mail_get(nested_message=true)`, the readable nested content is not added
to a TypeSafe request. Headers mode keeps only parent facts and returns
`coverage: "headers_only"`. Body mode keeps the existing selected non-text
placeholder and returns `coverage: "partial"`. Both add an explicit scope
reason to the final annotation. Option, folder, request-size, and transport
failures preserve their original reason as well. Jev off makes no request
and adds no annotation. These fields describe coverage, not authentication or
approval, and do not change the nested content.

`mail_get(attached_message_headers=true)` leaves the TypeSafe request
unchanged: the attached-message summaries it adds to the result are not sent.
When the result shows at least one summary, the final annotation is scoped the
same way: `coverage: "headers_only"` in headers mode or `"partial"` in body
mode, plus the reason "Attached-message summaries were not included in the Jev
request.", whatever the status. A read with no attached message, or without
the option, keeps the annotation it always had.

## The `jev` object

Every message or call Jev was asked about carries a `jev` object: `status`
(`checked`, or `unchecked` when Jev was not asked or did not answer), the
pinned `model`, the `content` mode, `derived_from_untrusted_content` (always
`true`), `decision` (`proceeded` or `blocked`), `reasons`, and `signals`,
Jev's answers, mostly as `low`, `mid`, `high` or `unknown`. A missing or
malformed answer reads as the cautious one. The answers come from untrusted
mail: treat them as hints, not facts. A reply is read only when its `model`
names the pinned model as the one that answered; a reply from any other
model, or one that does not say, counts as no answer, as when TypeSafe
fails.

### What `checked` covers

`status: "checked"` means the result rests on Jev's answers about what it
was sent. A `mail_delete` that Jev vetoes is checked even when the reply
gave no answer for another message. It is never an approval. In body mode,
`mail_get` and `mail_delete` add `coverage: "partial"` when the text they sent
to TypeSafe was incomplete or could not be confirmed. These results give a
reason for each applicable case:

- "Not all of the message text was included in the Jev request." The
  fetch was cut, a second text or HTML part was left out, parts were nested
  too deep, or the text hit the 16 KB cap or the request budget. A selected-part
  request always gives this reason because it covers only that part's text,
  or a placeholder if no text was fetched. A notice in the request also gives
  this reason when the retained text decoded with loss or used an unsupported
  charset. In a selected text part, the notice appears in the section heading.
- "Text decoding was lossy or unsupported, and its notice did not fit in the
  Jev request." MailBend sends the original text within the request budget
  when it cannot fit the complete notice. Any other reason for incomplete text
  still applies, including selected-part scope or a cut to the fallback text.
- "Message text or HTML holds a replacement character (U+FFFD), so
  MailBend cannot confirm that every byte decoded." Before request packing,
  the readable text was otherwise complete, but a text or HTML part, markup
  included, or the text produced by HTML conversion held a U+FFFD. HTML
  conversion can introduce U+FFFD for a NUL in an element such as
  `<textarea>`. A later request-budget cut adds the text-cut reason.
- "MailBend converts HTML to text before applying Jev's request limits;
  the request did not include the raw HTML." The read returns raw HTML: the
  `html` of a whole message, or the `content` of a selected `text/html`
  part, under the `full` or `html` projection. The reason says nothing about
  how much of the converted text reached Jev: a long text/plain part can
  fill the request before the HTML's text begins, which the first reason
  reports. The `text` and `metadata` projections return no HTML and do
  not give it. The reason is set before a `max_response_bytes` budget
  shortens the result, so it stays when the budget leaves the HTML empty.
  `mail_delete` returns no message text and never gives it.

A delete retains each distinct reason across the messages it sent.
Text coverage comes from the sent requests, including those that gave no
usable answer. An `unchecked` result also says why it is unchecked, for
example a folder-discovery failure or an unusable reply. Only a checked
read gives the reason about raw HTML it returns.
When a message is skipped, a reply is unusable, or a request fails,
`mail_delete` gives a reason for each affected UID. It retains valid keep
signals and any veto from earlier replies.

Reasons add up, together with the nested-message and attached-message
reasons above, and `coverage` appears once. A body-mode `mail_get` whose
`status` is `checked` and that has no `coverage` returns no message text
that Jev was not sent. This covers the message text only: Jev sees the
header facts listed under [what leaves the machine](#what-leaves-the-machine),
while `mail_get` also returns Reply-To, Message-ID, In-Reply-To and
References. In headers mode, `content: "headers"` already says that Jev was
sent no text, and none of these reasons is given. `mail_classify` and
`mail_triage` report either of the first two cases as `body_truncated`
instead, and sends report a text cut at the cap that way. There, an HTML
part read as converted text still counts as fully seen, so the markup alone
does not keep a message out of review.

The pinned model is `jev-1.14.0`, never `jev-latest`. The 0.30 and 0.70 cuts
are TypeSafe's suggested starting points, not measured on MailBend mail for
any model. The request budgets are unchanged because the price and the
default context match `jev-1.13.0`.

To stay on this pin, keep using the same MailBend release and check the
model pin before upgrading.

## When TypeSafe fails, and what it costs

- A send or delete is blocked when TypeSafe fails or leaves an answer out,
  after two retries (1 s, then 2 s) of an overloaded or timed-out TypeSafe.
- A read attempts each request once, with `MAILBEND_TIMEOUT_MS` applying
  per request. A large read can need several batches. A refused batch of
  two or more messages is split once into halves. If a half is refused
  or another request fails, the read still returns its messages, each
  marked `unchecked` with the reason.
- `mail_classify` and `mail_triage` split a request TypeSafe refuses once
  into halves; any other failure stops the call, and triage then moves
  nothing. The error result retains the per-message outcomes collected so
  far and gives a reason for messages without a usable reply. Read
  annotations also retain earlier outcomes when a later request fails.
  An otherwise usable reply that omits a UID leaves that message unchecked
  and lets the call continue.
  A refused `mail_classify` request that carried images is first
  asked again without them, and is split only if that is refused too.

A call can make several requests to your TypeSafe account. A read with
notes lists the folders in one more read-only IMAP session (two when the
server has SPECIAL-USE; `mail_get_thread` reuses its own). The
[`requests` report](#mail_classify), when present, gives the `messages`,
`bytes` and TypeSafe's `input_tokens` for each sent or possibly sent request.
In `mail_get_many`, each report belongs to the message that contains it.

With `MAILBEND_TYPESAFE_IMAGES` on, `mail_classify` fetches image candidates
in rounds shared by all messages in one TypeSafe request. Each round takes
at most the smaller of the remaining four image slots and eight fetch
attempts. It opens the folder with `EXAMINE`, checks UIDVALIDITY, and fetches
each participating message's selected `BODY.PEEK` sections together.
Bend checks and admits the returned parts in their original order. Rejected
images leave room for another round.

| Image survey within one TypeSafe request | Extra IMAP logins |
| --- | --- |
| Images off, no eligible candidates, or no remaining budget | 0 |
| First eligible candidates all accepted | 1 |
| Rejected candidates require replacement rounds | At most 5 |

A classify call can contain several TypeSafe requests. Each has its own
quota and login budget. At most eight image parts are fetched per request.
Nothing is fetched after its fourth accepted image, and no new round starts
when its count, bytes or fetch budget is exhausted. Remaining parts keep
their existing `over_count` or `over_budget` reason, even when downloading
them would have found a different reason such as `dimensions`.

If the byte budget becomes exactly zero during a round, later parts in that
already-issued round may have been downloaded. They are reported
`over_budget` without being judged or sent to TypeSafe. No further round
runs. A single round requests at most four encoded parts of 2,162,689 bytes
each. The helper's existing 60 MiB transcript cap includes metadata and
protocol overhead and fails closed if the response exceeds it. Its encoded
stdout is at most 120 MiB, below Bend's unchanged 128 MiB process limit.

The [round model](plans/image-rounds.md) records the state transitions and
the bounded session-count check.

## Compare pinned Jev models

Maintainers can compare the two model IDs on synthetic mail. From the
repository root, build the request generator with the project's pinned Bend
and run the evaluation.

```sh
mkdir -p build/jev-eval
bend tools/jev-eval/requests.bend -o build/jev-eval/requests
python3 tools/jev-eval/evaluate.py
```

The default run uses the local fake. For deterministic replay, pass
`--replay PATH` with a JSON object keyed by the SHA-256 of each exact
request body. Each value is a recorded synthetic response. The
[replay test](../tests/test-jev-eval.py) shows how to produce these records.

Add `--live --verify-model` to verify the answering model with one
synthetic request per model. Use `--live` alone for a full comparison.
Live runs read the maintainer key from `TYPESAFE_API_KEY` and work with
query sharing off. The JSON report shows agreement, probability band
changes, gate decisions, repeat and reorder stability, token usage, and
request latency. The evaluator sends both the default request (`classify`)
and the strict request (`classify_strict`). It counts correct folders,
incorrect folders and abstentions on six labelled examples. The default
files above 0.70 after rounding down to thousandths. The strict filing
score requires both answers at 0.85 or higher. Its forward-only score uses
the same 0.85 cutoff on the forward answer from the strict response.
Review the reported differences before changing a pin.

## Sends

`mail_send`, and `mail_reply` and `mail_forward` without `as_draft`, pass a
local secret scan when Jev is on or `MAILBEND_SECRET_SCAN=1` is set. The
independent setting accepts `1`/`true` and defaults to off with
`0`/`false`/empty. A malformed value refuses sends, not reads or drafts. It
never disables the scan that Jev requires. The scan runs in either content
mode without asking TypeSafe. It looks for private-key blocks (PEM or PGP armour), tokens with a
well-known prefix (AWS, Google, GitHub, GitLab, Slack, Stripe, Anthropic,
OpenAI, npm), password lines (`Password: ...` with a digit, also when
quoted with `>`), and four- to eight-digit codes in sign-in, verification,
or authentication mail. Reads and the send scan recognize codes before or
after named code phrases, near password-reset or magic-link phrases, or at
the start of a body when its subject names a verification code.
It reads the header fields, the body, attachment names,
every text part of the attachments and of a forwarded original, the headers
of attached or forwarded messages, and, best effort, every other part's
bytes; compressed data is read as it is and is not unpacked. Its ASCII
patterns are checked in the text bytes. The code detector also checks
rendered HTML and uses the original subject with quoted or forwarded text.
In the header of an attached or forwarded message it reads an encoded word under a label that
WHATWG gives to
windows-1252, such as `iso-8859-1` or `us-ascii`, in Windows-1252, and a
word under any other label as UTF-8. An encoded word in UTF-16 or in a
WHATWG replacement encoding such as ISO-2022-KR or HZ-GB-2312, which
MailBend replaces whole, is text it cannot read. The scan also treats a text
part as unreadable if its charset label begins with `utf-16`, `utf-32`,
`utf-7` or `ucs-`, ignoring case, or if it holds a NUL character. In any
other charset the scan checks the bytes for its patterns. Errors in the
display decoder alone do not make that scan incomplete.

The scan reads a reply's body as it is sent, with the original quoted as
MailBend shows it. It also checks the outgoing subject after display decoding,
including when it copies UTF-16 text from a forwarded message. A quoted part
using a WHATWG replacement encoding shows as one U+FFFD when it is nonempty.
That character alone does not block the reply.

An attached message, including an implicit `multipart/digest` child, must use
a supported Content-Transfer-Encoding before the scan opens it. An unsupported
wrapper encoding prevents a clean scan. Charset parameters on a message
wrapper do not describe its enclosed parts; each inner text part keeps its own
charset check.

A secret found blocks the send, and so does text the scan cannot read in
full. The scan checks up to 1,048,576 characters of text. It then checks up
to 1,048,576 bytes shared by the parts it reads as bytes, in the order it
reads them; bytes past that are not checked and do not block. Its other
limits are in the
[enforcement table](ARCHITECTURE.md#where-each-safety-rule-is-enforced).
A block names the part by position (`attachment 1 > text/plain`), never by
file name, and TypeSafe is not asked. The scan catches mistakes; it is not a
boundary against an agent set on leaking.

With Jev on, a clean message then goes to Jev, which is asked whether a recipient does
not belong and whether the message shares confidential information; for
reply-all, whether it should go only to the sender; for a forward, whether
the original asks not to be shared. The result holds `secret_scan`
(`clean`, `found` or `incomplete`), and the `jev` object only when Jev is on.
The independent scan makes no TypeSafe request. A blocked send says
so and suggests `mail_save_draft`, which is never checked.

## Deletes

A delete always needs UIDPLUS; with Jev on, nothing is asked without it.
`mail_delete` then takes at most 50 UIDs and asks Jev the keep questions
(record, account security, personally written, open action, needed again)
about every message first; any high answer blocks the whole delete. Only the
messages Jev was asked about are deleted: a UID that did not exist then is
reported in `missing`, even if a message took it meanwhile.

Delete veto questions retain the UID wording for both single-message and
batch requests. In the live comparison, switching to state paths cleared
two individual delete vetoes on two passes. Read and classification questions
use state paths. See the [owner report in PR #488](https://github.com/albertc71/MailBend/pull/488#user-content-owner-report).

## Reads

`mail_search`, `mail_get`, `mail_get_many`, `mail_get_new`, `mail_brief` and `mail_get_thread` add the `jev`
object to each message shown.
Its `signals` are `reply_needed`, `action_required`, `priority`, `category`
(chosen from the folder list), and `suggested_action`. Jev also checks whether
the message addresses an AI, claims authority over an agent's rules, or seeks
private data. When any of the three answers is medium, high, or missing,
MailBend sets `suspected_injection` and adds `injection_reasons` to `signals`.
The array contains the fixed names `addresses_an_ai`, `claims_authority`, and
`requests_exfiltration` for medium or high answers. A warning based entirely on
missing answers has an empty array.

### Phishing screen

With `MAILBEND_TYPESAFE_PHISHING=1`, Jev answers four Noul questions about
the original message. The questions cover a claimed identity conflicting
with the sender address, a request for credentials, a payment or change of
payment details, and a threat of loss unless the reader acts immediately.
The criteria distinguish ordinary security notifications or receipts from
requests to act.

MailBend writes `signals.phishing` and `signals.phishing_reasons` on read
annotations. High requires a High credential or payment hazard plus an
identity conflict, a trusted SPF, DKIM or DMARC failure for a From domain,
a differing Reply-To address, or a displayed link domain that differs from
its destination. A conflict for any From address counts. In body mode,
MailBend checks the first nonempty inline HTML body in a whole read or the
HTML in a selected part.
It parses anchor attributes, including single-quoted, double-quoted and
unquoted values. An anchor without an href has no link to compare. For an
HTTP(S) href under a recognised one-label suffix, it checks a plain-text
label for a comparable domain and compares registrable domains when one
is present. Unsupported hrefs, markup within a linked label, and malformed
or over-limit anchors leave coverage incomplete.
Mid means a High hazard on first contact without the evidence required
for High. First contact comes from the read-only Sent candidate search, bounded to eight
distinct senders per annotation batch. An unresolved or incomplete lookup
leaves first contact unknown unless an exact Sent match was found.

A missing or malformed hazard answer yields `unknown`. High alone adds a
reply veto to the existing outgoing checks, even in default strictness. Mid,
Low and unknown leave the existing checks to decide. The screen applies to
reply-all as well. Forwarding and saving a reply as a draft keep their
existing checks.

## `mail_classify`

`mail_classify` changes nothing: no flag, no move, no folder. It reads with
`EXAMINE`, `BODY.PEEK` and `BODYSTRUCTURE`, so messages stay unread (proven:
its plan contains no command that can change a mailbox). For each
message it returns `category` (the existing folder Jev chose among the
selectable folders other than INBOX, the role folders and `To Delete`, or
`null`) and the `jev` object, whose `signals` are `reply_needed`,
`action_required`, `deadline_present`, `priority`, `suggested_action`,
`keep`, `disposable` and, when suspected, `suspected_injection` and
`injection_reasons` as described under [Reads](#reads).

Default mode asks one `category` question with null descriptions for folder
options. A usable folder pick with a confidence greater than 700 thousandths
after rounding down selects the folder. A usable no-fit answer or a
below-threshold answer sets `needs_new_category`.

Strict mode asks `category` and `category_rev`, with the same described
options in opposite orders. MailBend validates both confidence values
against the range 0 through 1 before rounding down to thousandths. Both
answers must pick the same folder with at least 850 thousandths of
confidence. When both choose the no-fit option, or both pick the same folder
and at least one has lower confidence, `needs_new_category` is `true`.
Disagreement or a missing or malformed answer leaves `category` null.
A message is `checked` when at least one answer is usable. On a checked
message, `jev.reasons` reports disagreement or an unusable reverse answer.

Call again with `candidates` to offer proposed folder names. Classification
and `mail_create_folder` use the same hierarchy checks. A selected candidate
returns `new_category`. Creating that folder requires `mail_create_folder`.

`within` limits the offered folders to an exact name returned by LIST and
its descendants in the same hierarchy, subject to the usual category
exclusions. Only the standalone `INBOX` name matches regardless of case.
In strict mode, MailBend uses each LIST entry's delimiter for folder descriptions.
In either mode, descendants must share the root's delimiter. Candidates must be
inside that subtree. Use `within` when the account has more than 254
selectable category folders. The 254-folder and candidate limit applies
to the resulting choices.

The two described option lists in strict mode take more of the TypeSafe
request budget. With many or long folder names, they can leave less room
for body text, reduce batch size, or exhaust the budget before any message
fits. Use `within` to narrow the choices. In body mode, reduced text
coverage can prevent triage from finding a message safe to delete.

A message whose header facts alone exceed a request is `unchecked`. The
result also lists `not_found` UIDs. Classify, triage, delete and read
annotations report sent or possibly sent requests in order under `requests`.
With Jev enabled, `mail_get_many` annotates messages before checking
`max_response_bytes` against the projected batch. If the batch exceeds that
budget, callers receive only an error and lose the receipts for the whole
batch. An ordinary read also returns only a budget error if `max_response_bytes`
is below its minimum response size, even if Jev was already asked. For a nested
`mail_get`, the budget must hold the complete response or the call returns only
an error. A refusal before calling the helper leaves no receipt. Once
MailBend calls the helper, a helper error or unusable reply leaves the request
possibly sent. Its message count and byte size stay in the report, with
`input_tokens` set to null.
Requests refused before a split or before retrying without images remain
in the report. Coverage uses the same request log.

Set `rank: true` to add three Score questions for urgency, importance and
effort. The result keeps its usual message order and adds `brief_score`,
`rank`, `why` and `ranking_probabilities` to each message. Each probability
must be between 0 and 1, and the original probabilities must sum to within
0.001 of 1. MailBend rounds each probability down to thousandths, multiplies
it by its level (0, 1 or 2), and sums those values. It caps each component
at 2,000 thousandths before weighting urgency at 45%, importance at 40%
and lower effort at 15%. It deducts 100 points from the resulting 0–1000
score for bulk mail identified by the existing header rules and floors the
result at zero. Ranks start at 1 and equal scores share a rank. A missing
or invalid distribution leaves the score and rank null.

With `MAILBEND_TYPESAFE_IMAGES` on, each message Jev was asked about has an
`images` array. A used image reports its section, name, format, pixel width
and height, `bytes` as the decoded size actually sent after metadata
removal, and `metadata_removed_bytes` as the number removed locally. The
removed count includes any JPEG data after EOI. A skipped image reports a reason:
`format`, `animated`, `dimensions`, `file_size`, `over_count`,
`over_budget`, `unreadable`, `ref`, or `refused`. TypeSafe answers no part
of a request in which it rejects an image, and does not say which image it
rejected, so when it refuses a request that carried images, the same
messages are asked once more in a request without images (the request
`mail_classify` sends with images off), and every image of the refused
request is reported `refused`. When any image was used in an answered
request, the call also has `image_notice`:

`Image classification is experimental. Jev's answers on a message with a used image may depend on that image.`

## `mail_triage` and the To Delete folder

`mail_triage(folder, uids, uidvalidity, within?, hierarchical?, dry_run?)` reads the messages as
`mail_classify` does, asks Jev about every one of them before anything
moves, and then moves each message at most once, following one table
(`filing` in `src/jev.bend`):

| Delete review | Category answer | Action |
| --- | --- | --- |
| safe to delete | any | move into `To Delete` |
| keep, review, or unanswered | the mode's confidence and agreement rules select an existing folder | move into that folder |
| keep, review, or unanswered | a candidate, no fitting folder, a lower confidence, or none | stay |

`within` narrows the category choices. The delete review still uses
`To Delete` when its checks pass. Triage refuses sources in `To Delete`,
reserved role folders, and their descendants.

Set `hierarchical: true` to ask about the hierarchy one level at a time.
Each menu offers direct children, `here` for an eligible current folder,
and `none` when no listed choice fits. Paths use the delimiters returned by LIST. A
branch can lead to a listed folder even when its parent is missing from
LIST or cannot be selected.

MailBend follows one path. Each step requires a consistent top choice with
High confidence, probability above 0.70, and a lead of at least 0.15 over
the second choice. Choice distributions follow the same probability bounds
as ranking. Strict mode requires
both orders to meet its 0.85 confidence threshold and agree at every
selected level. When a deeper answer is unclear, MailBend uses the deepest
selectable folder already reached in that hierarchy. A clear `none` ends
the route with no destination, including when the menu offered `here`.
Without a filing destination, the message stays unless the separate delete
review sends it to `To Delete`.

Hierarchical triage can handle more than 254 folders in total. Each
menu still has TypeSafe's 255-choice limit and the request size limits
above. Use `within` to narrow a wide level. The traversal asks about one
message per request and stops after at most 12 rounds per message.

A message is safe to delete only when every check passes:

- the content mode is `body` and Jev saw the whole text (a `body_truncated`
  message never is);
- it is not flagged or answered, has no attachments (and they can be told),
  and is at least 30 days old;
- it has one From field with one readable address, and you have never
  written to that sender in To or Cc (two read-only searches of the Sent
  folder per sender; Bcc is not searched);
- every keep answer is low, and the disposability score is high with high
  confidence.

Such a message is asked about in a request of its own, and only those
answers can send it to `To Delete`; the others are asked in batches, as
`mail_classify` asks. Just before the moves, a short read-only session reads
the flags of the messages bound for `To Delete` again: one you flagged or
answered meanwhile is kept, and filed like any kept message. Each message's
result gives its `verdict` (`safe_to_delete`, `keep`, `review` or
`unanswered`), the code's `vetoes`, its `destination` (or `null`) and the
`jev` object; `moves` lists one move per destination folder.

Triage never deletes: `To Delete` is a folder for you to review, and
`mail_delete` remains the only way to remove mail permanently. Create it
once with `mail_create_folder`. When a message is safe to delete but
`To Delete` is missing (or is a role folder), the call is refused and moves
nothing, but its error still lists every message's verdict and proposed
destination. If any TypeSafe request fails, nothing moves. A move cut off
part way fails the call with `partial: true` and leaves the later moves
unmade.

Only `mail_triage` moves mail into `To Delete` or a folder inside it.
`mail_move` and `mail_label` may move a message you keep out of it;
`mail_trash` does not, and triage never files mail out of it. No folder tool
renames it or creates a folder inside it, and no `MAILBEND_*_FOLDER`
override may name it or a folder inside it.
