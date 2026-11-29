# Security policy

MailBend handles mail credentials and mailbox contents, so please report
vulnerabilities privately.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting:
[Report a vulnerability](https://github.com/albertc71/MailBend/security/advisories/new)
(the **Security** tab, then **Report a vulnerability**). Do not open a public
issue, pull request or discussion for a suspected vulnerability.

Include the MailBend commit, your Linux distribution, and the smallest steps
that reproduce the problem. Use the local fake server (`tests/fake_mail_server.py`) or a throwaway mailbox when you can.

**Never include real credentials or mail.** Leave out app passwords
(`MAILBEND_APP_PASSWORD`), account addresses, message contents and
unredacted IMAP/SMTP transcripts. If a credential may have been exposed,
revoke it with your provider first (for iCloud: account.apple.com, Sign-In
and Security, App-Specific Passwords).

## Response and fix targets

These are a single maintainer's targets, measured from receipt of the report.
The maintainer will tell the reporter if a target is expected to slip and
share a revised estimate.

| Step | Target |
| --- | --- |
| Acknowledge the report | Within 7 days |
| Triage | Within 14 days, with a decision to confirm or decline and a severity for confirmed reports |
| Fix critical and high severity vulnerabilities | Within 30 days |
| Fix medium severity vulnerabilities | Within 60 days |

## Severity

Severity reflects the impact, the affected configuration and the access an
attacker needs. These examples illustrate the four levels.

| Level | MailBend example |
| --- | --- |
| Critical | A mail sender can cause MailBend to expose the app password or TypeSafe key, or a network attacker can bypass TLS verification and capture mail credentials. |
| High | A caller bypasses `MAILBEND_READ_ONLY` to change a mailbox or `MAILBEND_DRAFTS_ONLY` to send mail. A plain `EXPUNGE` or an operation affecting UIDs outside the requested set can cause unintended loss or modification of mail. |
| Medium | In a particular configuration, a read tool marks a message as seen or sends a message image to TypeSafe outside the documented conditions. |
| Low | A diagnostic exposes a configured proxy hostname to a caller that is allowed to see only a connectivity status. |

## Disclosure and credit

Publish details when the fix is available or 90 days after receiving the
report, whichever comes first. The maintainer and reporter can agree to
extend the window. Reporters are credited by default and can decline credit.

For each fixed vulnerability rated medium or higher, the maintainer publishes
a GitHub security advisory and requests a CVE ID through GitHub. The
advisory records the CVE ID once assigned. Fixes land on `main`, the only
maintained branch for security fixes. Until tagged releases exist, advisories
identify the affected commit range and the fixing commit. Once tagged releases
exist, advisories identify affected and fixed versions. Use the
[advisory template](docs/security-advisory-template.md).

## Scope

The [threat model and assurance map](docs/THREAT-MODEL.md) describes the assets,
trust boundaries, evidence, and residual risks behind this scope.

The [audit preparation pack](docs/audit/SCOPE.md) gives prospective reviewers a
frozen source target, build steps, and fake-server-only testing rules. It is not
an independent audit report or a change to this reporting policy.

In scope: anything that breaks the guarantees in the README's
[Safety](README.md#safety) section and [AGENTS.md](AGENTS.md), for example

- a way to skip or weaken TLS peer or host name verification;
- the app password reaching a tool result, log or error message, or being
  read by the Bend core, `mailbend-attach`, `mailbend-typesafe` or `mailbend-stdio`;
- the TypeSafe key reaching a tool result, log or error message, or a
  process that holds the mail password; or message text reaching TypeSafe
  without `MAILBEND_TYPESAFE_CONTENT=body` and
  `MAILBEND_TYPESAFE_ZERO_RETENTION=1`, or a request going to an endpoint
  other than `https://api.typesafe.ai/v1/systemone`;
- an image reaching TypeSafe when `MAILBEND_TYPESAFE_IMAGES` is off,
  when either body mode or the operator's zero-retention statement is missing,
  or from a tool other than `mail_classify`; see
  [image settings](docs/JEV.md#settings);
- a MailBend runtime connection to a destination outside the configured IMAP
  or SMTP routes, the configured DNS-over-HTTPS resolver, a configured HTTPS
  proxy or `api.typesafe.ai`. The configured mail routes include any explicit
  numeric connection overrides. The system resolver may also perform DNS
  lookups as described in the [threat model](docs/THREAT-MODEL.md);
- with Jev on, a send or permanent delete that goes ahead although the
  secret scan or Jev blocked it, or TypeSafe failed;
- a Jev check that changes an action instead of only blocking it;
- a read tool changing mailbox state (flags, `SELECT`, `EXPUNGE`);
- a plain `EXPUNGE`, or a change hitting messages other than the given UIDs;
- a way around `MAILBEND_READ_ONLY` or `MAILBEND_DRAFTS_ONLY`;
- reading an attachment from outside `MAILBEND_ATTACH_DIR`, or through a
  symlink, hard link, device or FIFO; or a download written outside
  `MAILBEND_DOWNLOAD_DIR` or over an existing file;
- IMAP, SMTP or MIME command or header injection.

Out of scope:

- an agent following instructions found in mail it was allowed to read
  (treat mail as untrusted input; use `MAILBEND_READ_ONLY=1` where writes are
  not needed and `MAILBEND_DRAFTS_ONLY=1` to review every send);
- regular files that `MAILBEND_ATTACH_DIR` itself holds;
- a wrong or missed answer from Jev;
- a secret the best-effort scan does not recognise (it catches mistakes; it
  is not a boundary against an agent set on leaking);
- problems that need control of MailBend's own configuration, binaries or
  trust store (`MAILBEND_CA_FILE` replaces the trust store by design and is
  for tests only).
