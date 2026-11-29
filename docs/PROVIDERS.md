# Provider setup and evidence

Only the [existing iCloud profile](#icloud-mail) has a recorded live MailBend
run. This guide separates provider documentation from tests of MailBend itself.
Sources were checked on 2026-11-05; no provider was contacted with account
credentials for this guide. A source-check date is not a live-test date.

## Evidence tiers

| Tier | Evidence required |
| --- | --- |
| Live-tested | A recorded, authorized MailBend run with a date, account profile, and tested operations. New records must also name the MailBend version or commit. |
| Fake-tested | Named provider behavior reproduced in the synthetic server with a linked passing test. This establishes only that behavior, not access to that provider. |
| Community-reported | A redacted user report with a date, commit, issue link, and successful IMAP and SMTP diagnostic stages. Individual mail operations remain unverified unless the report tests them. |
| Unverified | Documented settings or a candidate configuration without a qualifying MailBend run or provider-specific conformance test. |
| Unsupported | The described profile requires authentication or transport that MailBend cannot use. |

The unverified tier prevents a settings page from being mistaken for a test.
The existing [iCloud record](CLOUD_AGENT.md#live-icloud-record) is dated but
does not name a MailBend revision. Its historical live-tested status does not
establish a live pass for every later commit.
The [synthetic transport suite](../tests/test-transport.sh) covers verified
TLS and both SMTP modes. It does not make every provider below fake-tested.
No provider has a community-reported entry in this guide yet.

Collect evidence with `mailbend diagnose --imap --smtp --report` and the
[provider-report form](../.github/ISSUE_TEMPLATE/provider-report.yml).
Promote a provider to community-reported only when a linked report shows
`ok` for every applicable IMAP and SMTP stage. Protocol-inapplicable skipped
stages do not establish a check. See [report interpretation and the separate
write checklist](PROVIDER-REPORTS.md). No tier changes without a recorded
qualifying report or authorized live run.

## Shared setup rules

Start with `MAILBEND_READ_ONLY=1`. The print-only
[setup command](../README.md#print-a-provider-configuration) supplies the iCloud
settings. For other servers, obtain the settings below from your provider or
server operator.

- Put the credential only in an owner-only file with mode `600`, referenced by
  `MAILBEND_PASSWORD_FILE`. Use an absolute path outside attachment directories.
  Do not put a password in command arguments, JSON, a report, or this repository.
  Follow the [password-file instructions](../README.md#print-a-provider-configuration).
- `MAILBEND_EMAIL` is the full sending address. Leave `MAILBEND_LOGIN` unset
  when both protocols use that address. A nonempty login is used for both IMAP
  and SMTP; it does not change the From address.
- Set `MAILBEND_IMAP_HOST` and `MAILBEND_IMAP_PORT` explicitly. IMAP requires
  implicit TLS. Set `MAILBEND_SMTP_HOST`, `MAILBEND_SMTP_PORT`, and
  `MAILBEND_SMTP_TLS_MODE` together. The mode is `implicit` or `starttls`;
  a port number never selects it. There is no plaintext fallback or
  certificate-verification bypass.
- After the account owner authorizes a connection,
  `mailbend diagnose --imap --smtp --report` checks the configured transports without reading messages. Share
  only its redacted output. `mailbend setup --check` and `mail_probe` can expose
  local folder names, so their output is not a public report.
- Discover folders before choosing overrides. MailBend uses an explicit
  override, a unique selectable advertised role, then a unique conventional
  name. See [role resolution](../README.md#role-folder-resolution).
  `MAILBEND_DRAFTS_FOLDER`, `MAILBEND_TRASH_FOLDER`, `MAILBEND_SENT_FOLDER`,
  `MAILBEND_JUNK_FOLDER`, and `MAILBEND_ARCHIVE_FOLDER` must name existing,
  selectable folders exactly. Do not copy a guessed English name or create a
  folder to make an unresolved role disappear.
- `MAILBEND_SAVE_SENT=0` is the conservative starting setting outside the
  recorded iCloud profile. It can leave no Sent copy when the provider does
  not save one. Before enabling writes, establish the account's behavior with
  an authorized disposable message, then use `1` if a MailBend copy is needed.
  A failed Sent copy is never a reason to send an accepted message again.

Provider send and login limits belong in the
[operator runbook](OPERATIONS.md#set-a-cap-below-provider-limits). Its limits
guidance applies to every entry below. A local cap does not replace a provider's
limits or grant permission to send.

## iCloud Mail

Tier: **live-tested**, for the existing IMAP implicit-TLS and SMTP STARTTLS
profile. Sources checked 2026-11-05. The recorded Rust-helper live checklist
completed on 2026-10-06, not on this guide's review date.

| Setting | Value |
| --- | --- |
| IMAP | `imap.mail.me.com`, port `993`, implicit TLS |
| SMTP | `smtp.mail.me.com`, port `587`, `MAILBEND_SMTP_TLS_MODE=starttls` |
| Login | Full primary iCloud Mail address for both protocols |
| Sent copy | `MAILBEND_SAVE_SENT=1` |

[Apple's settings](https://support.apple.com/en-us/102525) permit the full
address for IMAP and require it for SMTP. An
[app-specific password](https://support.apple.com/en-us/102654) requires
two-factor authentication. Alias, custom-domain, and Hide My Email sending
are not established by this profile.

The [live record](CLOUD_AGENT.md#live-icloud-record) found that SMTP did not
save a Sent copy. Sent and Trash had advertised roles; Drafts, Junk, and
Archive resolved by name. Those observations are not names to hard-code on
another account. IPv6 and the remaining gaps stay listed in that record.

## Gmail mailbox behavior

[Gmail's IMAP extensions](https://developers.google.com/workspace/gmail/imap/imap-extensions)
expose labels as folders. MailBend's `mail_label` moves between folders;
do not assume it adds a tag while retaining INBOX membership. That distinction
is tracked in [#176](https://github.com/albertc71/MailBend/issues/176).
An expunge outside Trash and Spam removes only that folder's label, and the
account's IMAP settings decide whether the message stays in All Mail. So on
Gmail, `mail_delete` refuses before any change unless exactly one selectable
LIST row names the folder and carries `\Trash` or `\Junk`. If the server
advertises `UIDPLUS` and exactly one LIST row carries `\Trash`, for a
selectable mailbox listed once and outside `To Delete`, the refusal names
it: to delete messages permanently, move them there with `mail_move`, find
them with `mail_search`, then run `mail_delete` there. This behaviour is
tested only against the fake server, not on a live Gmail account.

Google's example advertises Drafts, Sent, Junk, Trash, All Mail, and
`[Gmail]/Important`, but no Archive role. MailBend reserves every folder
advertising a recognized special-use role, including `\Important`
(see [#123](https://github.com/albertc71/MailBend/issues/123)), `\All`, and
`\Flagged` (Starred), and their descendants. These are excluded from
classification and triage categories,
[Jev read-annotation categories](../README.md#jev-optional), and `mail_label`
destinations. MailBend refuses create/rename destinations there and refuses
renaming a reserved folder or any parent containing it. `mail_move`
can still use such a folder when explicitly named, subject to the normal
move checks.
Choose `MAILBEND_ARCHIVE_FOLDER` only after reviewing the actual folder list and
intended archive semantics. Do not silently substitute All Mail. Names and
visibility can differ by account.

## Self-hosted Dovecot

Tier: **unverified**, for each individual deployment. Sources checked 2026-11-05.

There is no universal Dovecot host, login form, app-password workflow, or
SMTP service. Obtain those from the operator. A compatible deployment needs
IMAP with implicit TLS, password authentication, and a separately configured
SMTP submission service with STARTTLS or implicit TLS.

For example, an operator might provide `imap.example.com:993` with implicit
TLS and `smtp.example.com:587` with `MAILBEND_SMTP_TLS_MODE=starttls`. These
are placeholders, not discoverable endpoints. Each certificate must match
the configured host and chain to the configured trust store. Keep
`MAILBEND_EMAIL` as the sending address; use `MAILBEND_LOGIN` only when the
operator provides a different, compatible login for both protocols.

[Dovecot's submission service](https://doc.dovecot.org/2.4.5/core/config/submission.html)
requires configuration and a relay MTA; an IMAP installation alone does not
establish SMTP availability. Its [TLS guide](https://doc.dovecot.org/2.4.5/howto/ssl/)
distinguishes implicit TLS from STARTTLS. A private-CA deployment requires
separate trust-store review, not a verification bypass.

[Namespaces and special-use roles](https://doc.dovecot.org/latest/core/config/namespaces.html)
are operator-configurable. Discover the account's actual selectable folders
before setting overrides. Start with `MAILBEND_SAVE_SENT=0`; automatic Sent
filing depends on the deployment. Establish that behavior before enabling
writes, then use `1` if MailBend must save the copy. Obtain a dedicated
credential under the operator's policy and keep it only in
`MAILBEND_PASSWORD_FILE`.

## Outlook.com and Microsoft 365

Tier: **unsupported**. Sources checked 2026-11-05.

[Outlook.com requires OAuth2](https://support.microsoft.com/en-gb/outlook/pop-imap-and-smtp-settings-for-outlook-com)
for IMAP and SMTP. Its documented endpoints are `outlook.office365.com:993`
with implicit TLS and `smtp-mail.outlook.com:587` with STARTTLS, using the full
email address. These are reference facts, not a MailBend configuration.
An app password does not add OAuth support to MailBend.

[Exchange Online removed Basic authentication for IMAP](https://learn.microsoft.com/en-us/exchange/clients-and-mobile-in-exchange-online/deprecation-of-basic-authentication-exchange-online).
The separate [SMTP AUTH timeline](https://techcommunity.microsoft.com/blog/exchange/updated-exchange-online-smtp-auth-basic-authentication-deprecation-timeline/4489835)
says behavior remains unchanged through December 2026, then Basic SMTP AUTH
is disabled by default for existing tenants. Administrators can still enable
it then. New tenants after December 2026 default to OAuth. Microsoft plans
to announce the final removal date in the second half of 2027; that is not
an announced removal date. This SMTP exception does not restore IMAP access.

MailBend retains password-only authentication under
[#28](https://github.com/albertc71/MailBend/issues/28). Do not weaken tenant
security or generate credentials for this unsupported integration. Folder
overrides and `MAILBEND_SAVE_SENT` are not applicable until authentication
support changes.

## Reporting a new provider result

An endpoint list or a successful TCP connection cannot promote a provider's
tier. A community report needs the MailBend commit, date, public provider
profile, and redacted `mailbend diagnose --imap --smtp --report` output with every
applicable IMAP and SMTP stage `ok`. Read-only operation results should be
reported without mail, addresses, or folder names.

Use the [provider-report form](../.github/ISSUE_TEMPLATE/provider-report.yml)
and follow [report interpretation](PROVIDER-REPORTS.md). A maintainer must review
and link the evidence before changing this guide.
A read-only report does not establish Sent filing, label behavior,
drafts, or deletion semantics. Test those only with separately authorized
disposable accounts, messages, and recipients. The
[live checklist](CLOUD_AGENT.md#live-icloud-checklist) identifies those boundaries.
