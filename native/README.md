# Native boundaries

`mailbend-attach check <attach-dir> <download-dir>` reports local prerequisites
without reading credentials or file content. Either argument may be empty.
It prints exactly four records in this order:

```text
openat2 ok|unsupported
attach_dir ok|refused|unset
download_tmpfile ok|unsupported|refused|unset
arch x86_64|aarch64|other
```

`unsupported` means that a required kernel operation is unavailable to this
process or file system. Directory probes reuse the read and save checks.
Architecture records are informational, not a support or installation gate.
The download probe closes an unnamed `O_TMPFILE` without linking it. It does
not check the caller's PATH or authorize a save. Exit status is 0 when the
fixed report was produced, including failed prerequisites, or 2 on helper
failure. Bend owns interpretation and user guidance.

MailBend has four small native programs:

- `mailbend-tls/` (Rust): sockets, TLS and login, the only code that reads the
  password. Which commands to send, and what the answers mean, is decided
  by the Bend core. TLS is rustls with the ring provider; name resolution
  is the system resolver or the helper's own DNS-over-HTTPS client
  (`mailbend-net/`). It links only libc and libgcc_s.
- `mailbend-attach/` (Rust): reads one attachment file safely (Bend cannot open a
  file without following symlinks), saves downloaded attachments as new
  files, and keeps the daily send counter. It holds no credentials: it first
  re-executes itself with an empty environment (so even
  `/proc/self/environ` is empty) and opens no connection.
- `mailbend-typesafe/` (Rust): carries one request from the Bend core to
  Jev, TypeSafe's model, and its answer back, and is the only code that
  reads the TypeSafe key. It never holds the mail password: it re-executes itself
  with an allow-listed environment first. What to ask, and what the answer
  means, is decided by the core.

- `mailbend-stdio/` (Rust): adapts inherited socket stdin to a pipe for Bend's
  pathname-based input. It starts only the fixed sibling core in MCP mode,
  preserving the existing Bend interpreter fallback. It does not parse JSON,
  read credentials or create sockets; it inherits the launch environment.

```sh
(cd native && cargo build --release --locked -p mailbend-tls -p mailbend-attach -p mailbend-typesafe -p mailbend-stdio)
```

After `scripts/install.sh`, run `python3 scripts/check-native-hardening.py`.
It inspects the four installed native helpers in `bin/` for ELF hardening
and unexpected shared-library dependencies. See the
[contributor checks](../CONTRIBUTING.md#native-elf-checks) for the exact
policy and real-ELF negative controls. This metadata check does not prove
memory safety, exploit resistance or the trustworthiness of a library.

The Rust workspace (`native/Cargo.toml`) pins its Rust release, the MSRV, in
`native/rust-toolchain.toml`; build from inside `native/` so rustup picks it
up. Our crates forbid `unsafe` code. `native/deny.toml` bans the
`openssl`, `openssl-sys`, `native-tls`, `aws-lc-sys`, `aws-lc-rs`,
`webpki-roots`, `rustls-pemfile` and `curl-sys` crates, and rustls's aws-lc
and FIPS features.

`mailbend-attach` depends only on `nix` and the local, network-free
`mailbend-io` crate (environment settings, `openat2` helpers, stderr reports
and the byte encoding shared with the core). `mailbend-typesafe` reuses
`mailbend-net` for TLS, DoH and the proxy, and `mailbend-io` for its
settings and the key file. The checks, including the cargo ones, are in
[CONTRIBUTING.md](../CONTRIBUTING.md#checks).

## Layout

- `mailbend-io/`: `env` (environment settings), `fs` (`openat2` helpers),
  `secret` (the mail password and TypeSafe key files, and the refusal of a
  key in the environment), `report` (stderr reports) and `core_bytes` (the
  byte encoding of what the helpers and the core pass each other); no
  network, shared by all four programs.
- `mailbend-net/`: `connect` (deadline, system DNS, address fallback),
  `tls` (the one verified client configuration), `http` (bounded HTTP/1.1
  responses), `proxy` (HTTP `CONNECT`), and the DoH client: `doh` built on
  `dns`, `http`, `url` and `proxy`.
- `mailbend-tls/`: the binary is a thin `main.rs` over the library.
  `settings`, `creds` and `route` are read and checked before connecting;
  `connection` owns the socket and the transcript; `imap/` and `smtp/` each
  hold the input validator (`script`, `envelope`), the response parser
  (`response`, `reply`) and the `session` that drives them.
- `mailbend-attach/`: the attachment reader (`read`), the send counter
  (`count`) and the download writer (`save`), on the directory checks they
  share (`dirs`).
- `mailbend-typesafe/`: `environment` (the allow-listed re-execution),
  `settings` (key, request, time budget and route, checked before
  connecting), `api` (the fixed endpoint, retries, redaction) and `exit`
  (the exit statuses).
- `fuzz/`: one cargo-fuzz target per parser (its own workspace, nightly).

## MCP stdin adapter

The public launchers route MCP through `mailbend-stdio`. Non-socket stdin
executes the core in place and requires blocking stdout. MCP stream-socket
input uses one 64 KiB buffer and a pipe. Blocking stdout stays inherited.
When inherited stdout is nonblocking, a second pipe gives the core blocking
output. The adapter relays those bytes with a separate 64 KiB buffer, retrying
partial writes and temporary backpressure. Only the adapter's private pipe
ends are made nonblocking. Inherited descriptor flags stay unchanged,
including sockets shared between stdin and stdout. Stderr stays inherited.
The adapter writes no protocol content of its own.

Polling observes input, output backpressure, child exit and signals without a
reader thread. Input EOF drains pending input and closes the core's input
pipe, then waits for its existing work. Normal numeric core exit drains
pending output to EOF before returning its status. An output disconnect closes
the private pipe ends and waits for the core without killing its helpers.
Lost output makes an otherwise successful exit fail. There is no new request
or output timeout.

With socket stdin, the adapter forwards INT, TERM, HUP and QUIT to the
core's PID. With pipe stdin, the core retains the launcher PID and the TLS
helper runs plans in its own process group. A started TLS plan can continue
even if the client sends SIGKILL to the core's process group in pipe mode.
Rejection, protocol failure and per-operation I/O timeouts still stop the
helper. There is no total-plan deadline after the core exits. SMTP requires
a successful progress write before sending message bytes. If the core's
progress pipe closes first, the helper stops before sending the body.
A helper cannot report a new plan result after the core exits, and shutdown
does not retry the plan. Numeric exit codes are preserved and the direct child is reaped.
A nonzero core exit after a forwarded termination signal, or a signalled core
exit, does not wait for blocked output or descendants that retain its output
pipe. A successful core exit still drains output, even if the core ignored or
handled a forwarded signal and continued running.
A termination signal during post-exit draining also stops the adapter.
The adapter never signals a core PID after reaping it.
The adapter re-raises termination signals where possible; an ignored signal
uses shell-equivalent `128 + signal` (including Rust's ignored SIGPIPE,
reported as 141).
Before exec, a guarded child mode
sets Linux's parent-death signal and checks its expected parent, so killing the
adapter with SIGKILL also kills the direct core. This does not promise to kill
descendants already spawned by the core after an uncatchable parent kill.
An unexpected adapter failure still kills an unreaped core's entire process
group with SIGKILL. Output disconnects do not use this cleanup.
Clients that terminate a broader process tree can also kill helpers; these
PID-signal semantics do not establish compatibility with a particular client.
Bend retains all framing, UTF-8 validation, request limits and mail policy.
The raw compiled core still cannot reopen socket stdin; clients must use the public launcher.

`python3 tests/test-stdio.py` exercises the real compiled core, including a
raw-core negative control that reproduces the original `ENXIO` failure.

## Contract

The Bend core passes `--contract=N` as the first argument whenever it starts
`mailbend-tls`, `mailbend-attach` or `mailbend-typesafe`. Each helper compares
that number to the one built into its binary before entering any operating
mode. A missing or different number exits 2 before credential reads, sockets
or mail and file operations. The error gives the expected and supplied
numbers (or says that the number is missing or invalid) and explains how to
reinstall a matching set. Use `scripts/install.sh` or rebuild the core and all
helpers from the same checkout. Check hand-set `MAILBEND_*_HELPER` paths when
upgrading, including in legacy `bin/` installs.

Before any SMTP I/O, a contract refusal reports `local_refusal`. Redacted
diagnostics report `helper_contract_mismatch` for a transport or local platform
check refused on this basis.

For direct use, insert `--contract=N` before the arguments shown below. The
TLS and TypeSafe helpers still accept a bare `--check` for credential-free
installer readiness. The stdio adapter is started by the launcher and runs
its fixed sibling core. It has no core-to-helper invocation to version.

For an incompatible change to these argument, input, output or exit-status
formats, increment the decimal string (1–65535) in
[`src/helper-contract-version.bend`](../src/helper-contract-version.bend).
Cargo reads the same source when building the shared `mailbend-io` crate.
Rebuild the entire set and run the [contributor checks](../CONTRIBUTING.md#checks).

Contract 4 combines the TypeSafe and attachment exit statuses described
below with `=EXPECT-NO-CODE <name>` in IMAP scripts. The directive stops the script
after the command if the server returns that status response code. MailBend
uses it to stop dependent commands after `MESSAGELIMIT`.

Contract 5 lets the directive list several response code names. It also
allows the mailbox MODSEQ expectation after SELECT and lets it run alongside
the existing PERMANENTFLAGS check. Conditional STORE stops on either
MESSAGELIMIT or MODIFIED.

For a script with a `=EXPECT-NO-CODE` directive naming MODIFIED, stderr emits
one fixed `mailbend-imap: command_started` line per command. The helper flushes
it after the preceding command passes its checks and before starting to write
the next command. If the marker cannot be written, the command is skipped and
the helper exits 6. Bend consumes these lines before mapping the normal
diagnostic. Server replies remain on stdout and do not supply progress.

For MCP with pipe stdin, `mailbend-stdio` sets the internal
`MB_STDIO_ISOLATE_TLS=1` opt-in on the core. Before executing an IMAP or
SMTP plan, `mailbend-tls` enters its own process group and re-executes itself
with its original arguments and the opt-in removed. It exits if either step
fails. A group signal can end the helper before mail I/O begins if it arrives
before the helper changes groups. Socket MCP clears the opt-in so fatal
adapter errors can still kill the core group.
Direct helper runs use their inherited process group by default.

Normal diagnostic modes emit only fixed `stage reason` lines, with `ok`, `invalid`,
`failed`, `skipped`, `unsupported_tls` or `unsupported_auth` reasons; they exit
0 when the diagnostic itself runs, even when a check fails. They never emit
server transcripts or error messages. Bend allow-lists the tokens, renders the
public JSON, decides which checks run and bounds each invocation to 30 seconds
and 1 MiB. Local modes check settings, credentials and CA loading without a
socket. Network modes authenticate with an empty operation plan and disconnect;
they cannot parse an SMTP envelope or reserve a send. Folder discovery remains
in Bend using its existing read-only plans and separate bounded sessions.

`diagnose-smtp-report` adds fixed `smtp_auth PLAIN`, `smtp_auth LOGIN`,
`smtp_auth XOAUTH2` and `smtp_auth OAUTHBEARER` lines for offered mechanisms,
plus `smtp_auth_other N` for the count of other nonempty mechanism occurrences.
These facts come only from EHLO after verified TLS, even when authentication
subsequently fails. Unknown bytes are never emitted. This mode uses the same
empty SMTP plan and wire commands as `diagnose-smtp`. Bend chooses whether to
request these facts, allow-lists them again and renders the public report.

```text
mailbend-tls imap   < tagged IMAP commands   > server transcript
mailbend-tls smtp   < SMTP envelope + DATA   > server transcript
mailbend-tls --check  # credential-free local runtime check; no network
mailbend-tls diagnose-config-imap|diagnose-config-smtp  # local settings/credentials/CA
mailbend-tls diagnose-imap|diagnose-smtp  # explicit TLS/authentication only, no mail
mailbend-attach <dir> <path> <max-bytes>    > the file's bytes
mailbend-attach count <state-dir> <limit> <utc-day>   > ok <n> | full <n>
mailbend-attach count-changes <state-dir> <limit> <weight> <check|reserve>
                                                    > ok | full
mailbend-attach save <attach-dir> <download-dir> <name> <max-bytes> <path-list>
                                            < the file's bytes
mailbend-typesafe ask [--once] [--images]   < Jev request JSON   > TypeSafe's answer JSON
mailbend-typesafe --check  # credential-free local runtime check; no network
```

- **TLS**: rustls (ring provider), TLS 1.2+, peer certificate required,
  chain verified against the selected trust store, host name verified
  (DNS names against the certificate's DNS
  names, numeric hosts against its IP addresses), SNI sent for DNS names.
  There is no way to skip verification: one function builds every TLS
  configuration, clippy forbids rustls's `dangerous()` API, and CI greps for
  it. Certificates must carry subjectAltName entries (no CN-only
  certificates).
  Both network helpers use the same trust rule. A nonempty `MAILBEND_CA_FILE`
  replaces all other roots and is intended for local tests. Otherwise,
  `SSL_CERT_FILE` or nonempty entries in the colon-separated `SSL_CERT_DIR`
  replace platform roots. When both are configured, their certificates are
  combined. Unusable entries are skipped, but no usable roots means failure,
  never fallback. An empty `SSL_CERT_FILE` fails to load. Empty directory
  entries are ignored, so an empty `SSL_CERT_DIR` alone uses platform roots.
  With neither override, the system trust store applies.
  `mailbend diagnose` reports `system`, `ssl_cert_env` or `mailbend_ca_file`
  as the trust-store reason, never a file path. The native diagnostic line
  is `trust_store ok <token>`.
  SMTP defaults to mandatory STARTTLS, with EHLO repeated after the upgrade.
  `MAILBEND_SMTP_TLS_MODE=implicit` instead verifies TLS before the greeting.
  Only `starttls` and `implicit` are accepted; unset defaults to `starttls`.
  The port remains independently configured (default 587), with no mode
  inference or fallback. Neither mode authenticates before verified TLS.
- **Resolution**: system DNS by default; a nonempty `MAILBEND_DOH_URL`
  selects an HTTPS DNS resolver without fallback to system DNS for the mail
  hostname. The helper asks for A and AAAA records (RFC 8484 POST) and uses
  whichever answers; it then tries each address in turn within the time
  budget. The default cloud resolver, `cloudflare-dns.com:443`, is
  bootstrapped with Cloudflare's `1.1.1.1` and `1.0.0.1` anycast addresses.
  Other resolver hostnames use system DNS for bootstrap. DoH verifies both
  its peer and hostname, using the same selected trust store.
  Every helper process resolves anew; no addresses or credentials are cached
  on disk. The resolver sees only DNS queries, never mail credentials/content.
- **Connection overrides**: `MAILBEND_IMAP_CONNECT_IP` and
  `MAILBEND_SMTP_CONNECT_IP` each accept one bare numeric IPv4/IPv6 address.
  They take precedence over DoH for that service, without changing `*_HOST`,
  SNI, the certificate name, port, or command plan. They are manual overrides,
  not refreshed DNS. Invalid nonempty values fail with exit 2, as do an
  invalid or non-HTTPS DoH URL, an invalid host name or port, and any set
  setting that is not UTF-8.
- **No proxy for mail**: the raw mail socket is never routed through a
  proxy. Only the DoH requests may use an `http://` proxy (HTTP `CONNECT`)
  from `https_proxy`/`HTTPS_PROXY`/`all_proxy`/`ALL_PROXY`, honouring
  `no_proxy`; another proxy scheme, or an unreadable proxy setting, is a
  usage error (exit 2) when DoH is configured. A TLS/protocol
  failure after TCP connects stops the session rather than replaying
  commands on another address.
- **TypeSafe key**: if `MAILBEND_TYPESAFE_API_KEY` is set, `imap` and `smtp`
  exit 2 before reading anything: the TypeSafe key must never share a
  process with the mail password.
- **Credentials**: `MAILBEND_EMAIL` remains required. A nonempty optional
  `MAILBEND_LOGIN` replaces it only for IMAP LOGIN and SMTP AUTH PLAIN/LOGIN;
  unset or empty keeps the email login. The selected login must use printable
  ASCII without spaces. The login override never changes the From or reply identity.
  `MAILBEND_EMAIL` and `MAILBEND_APP_PASSWORD` come from the
  environment, or the password from `MAILBEND_PASSWORD_FILE` (an absolute
  path to a regular file owned by the user, mode 600, opened with
  `openat2(RESOLVE_NO_SYMLINKS | RESOLVE_NO_MAGICLINKS)`, so no component
  of the path may be a symlink: give its real path; needs Linux 5.6+; one
  trailing LF or CRLF is ignored; setting both is
  refused). The helper sends `L LOGIN` (IMAP) or `AUTH PLAIN`/`LOGIN`
  (SMTP) itself, wipes temporary password-bearing buffers, and never writes
  credentials to stdout or stderr.
  The server's replies to the login are checked but not forwarded either, so
  a server that echoes the credentials cannot pass them to the core.
- **IMAP script**: CRLF lines in IMAP wire form; a line ending in `{N}` is
  followed by N literal bytes. Tags `L` and `Z` are reserved, and LOGIN,
  AUTHENTICATE, STARTTLS and LOGOUT are refused. Each command waits for its
  tagged answer; the first `NO`/`BAD` stops the run (later commands are never
  sent), then the helper logs out. A line `=EXPECT <text>` right after a
  command is not sent: the run stops (exit 5) unless one of that command's
  untagged replies starts with `<text>` (case-insensitive). The core uses it
  to pin a folder's UIDVALIDITY after `SELECT`, in the same session that
  changes messages.
  `=EXPECT-WORD <word>` asks for `<word>` as a whole word (any case) in one
  of those lines; the core uses it to confirm UIDPLUS before anything is
  marked `\Deleted`.
  `=EXPECT-CAPABILITIES` requires the named capabilities in a single
  CAPABILITY reply. `=EXPECT-ENABLED QRESYNC` follows ENABLE and requires
  the QRESYNC token in an ENABLED reply. `=EXPECT-MODSEQ-MAILBOX <uidvalidity>`
  follows EXAMINE or SELECT. It requires the expected UIDVALIDITY and a
  positive HIGHESTMODSEQ and refuses NOMODSEQ and duplicate identity or
  checkpoint codes. Missing or invalid identity evidence uses the same
  exit status and UIDVALIDITY diagnostic as the ordinary guard.

  `=EXPECT-PERMANENTFLAG <atom>` follows `SELECT` and its `=EXPECT` line.
  The helper also requires one untagged OK `PERMANENTFLAGS` response listing
  the supplied atom or `\*` before it sends later commands.
  The helper requires CRLF for server lines outside the literals it recognises.
  A bare LF in such a line during the greeting, login, or a command stops the
  session with exit 6. The helper reads recognised literals by byte count,
  including during best-effort LOGOUT.
  Literal recognition uses a `{N}` suffix on untagged responses, so status
  text with that suffix can cause later bytes to be read as a literal.
- **Attachments** (`mailbend-attach`): re-executes itself with an empty
  environment, refuses files on procfs or sysfs, resolves
  `<dir>` once with `realpath` and opens
  that canonical path with `RESOLVE_NO_SYMLINKS` (so swapping a component
  for a symlink afterwards fails), then opens `<path>` (relative to `<dir>`,
  or absolute inside it) with `openat2(RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS |
  RESOLVE_NO_MAGICLINKS)`, so no symlink or `..` leads outside `<dir>`. It
  refuses a `<dir>` that is `/`, the user's home directory (from the
  password database) or a directory containing it, or one holding `.ssh`,
  `.gnupg`, `.aws`, `.config` or `.git`, or one that is or lies inside a
  directory so named. It checks the file's type through
  an `O_PATH` descriptor first, so a device or FIFO found there is not
  opened; it then reopens that same inode for reading through
  `/proc/self/fd/<descriptor>` (not by walking the path again) and confirms
  the inode once more, so a file a concurrent local writer substitutes
  under the name is never opened. What can still change after the checks
  is that same file's contents and links. It
  refuses a file with more than one hard link, and
  checks the opened descriptor is a regular file of at most `<max-bytes>`
  (capped at 25 MiB; the core passes what remains of the 25 MiB total budget)
  before reading it, and enforces that limit while reading if the file grows.
  Exit 2 with the reason on stderr when refused. Needs Linux 5.6+.
  The core adds `--file-refusal-status` immediately after the contract argument
  for attachment reads and download saves. With that flag, a refused input file
  or destination name exits 3 with the same diagnostic. Directory configuration
  and I/O failures still exit 2. Bend decides whether the refused value came
  from the caller or from the mailbox.
- **Send counter** (`mailbend-attach count <state-dir> <limit> <utc-day>`):
  creates `<state-dir>` with mode 0700 if it is missing, resolves it once
  with `realpath` and opens it with `RESOLVE_NO_SYMLINKS`, then opens or
  creates `sends` (mode 0600) beneath it with `openat2(RESOLVE_BENEATH |
  RESOLVE_NO_SYMLINKS | RESOLVE_NO_MAGICLINKS)` and refuses anything but a
  regular file. Under an exclusive `flock` it counts the lines equal to
  `<utc-day>` (`YYYY-MM-DD`); below `<limit>` it appends one, syncs it and
  prints `ok <n>` (counting this send), else it appends nothing and prints
  `full <n>`. It only compares the number the core supplies; the core
  decides to refuse. Exit 2 with the reason on stderr when the directory or
  file cannot be used.
- **Change counter** (`mailbend-attach count-changes`): opens the fixed file
  `changes` with the same path and file checks. Under an exclusive lock it
  samples the UTC day and sums its weights using bounded buffering. It prints
  `ok` if the proposed weight fits, or `full` if it exceeds the remaining budget. `reserve`
  appends and syncs one `YYYY-MM-DD <weight>` record on success. `check`
  leaves the filesystem unchanged and treats an absent counter as empty.
  Malformed records and file errors refuse with exit 2.
- **Downloads** (`mailbend-attach save <attach-dir> <download-dir> <name>
  <max-bytes> <path-list>`): `<attach-dir>` is `MAILBEND_ATTACH_DIR` (empty
  when unset) and `<path-list>` the caller's `PATH`, passed as arguments
  because the helper drops its environment; nothing else from the
  environment is passed. `<name>` must be one path component of at most
  255 bytes, not `.` or `..`. `<download-dir>` is resolved and opened as
  `<dir>` is for attachments and refused on the same grounds; it is also
  refused when it is, contains or lies inside `<attach-dir>` (a set
  `<attach-dir>` that cannot be opened is refused too), when it is or lies
  inside `~/.config`, `~/.local/bin` or `~/.local/share/applications` (home
  from the password database; refused when it has none), when any of its components is named
  `autostart` or `systemd`, or when it is a directory in `<path-list>`.
  Directories are compared by device and inode, walking `..` up from the
  opened descriptors, so a symlink alias or another spelling of the same
  directory is refused too. Only then does it read stdin, in the byte
  encoding above (stdin is decoded from it; any other character is
  refused), into an unnamed file (`O_TMPFILE`, mode 0600) in
  `<download-dir>`, refuses more than `<max-bytes>` (capped at 25 MiB),
  syncs it and names it `<name>` with `linkat`, which fails rather than
  replace an existing file. A helper stopped before that, even by SIGKILL,
  leaves no file. Prints nothing; exit 2 with the reason on stderr when
  refused. Needs a file system with `O_TMPFILE` support.
- **SMTP envelope**: `MAIL FROM`, `RCPT TO`, ..., `DATA`, the dot-stuffed
  message, `.`. EHLO, HELO, STARTTLS, AUTH and QUIT are refused in the
  envelope. The helper owns greeting, TLS negotiation, authentication and QUIT.
  Envelope commands and final message acceptance require 2xx replies; DATA
  requires a 354 continuation before the message is sent. A rejection stops
  the run.
- **Output**: the server's bytes; bytes 0x80-0xFF are written as the UTF-8
  encoding of U+0080-U+00FF, so the core reads one character per byte and
  literal lengths stay exact. IMAP literals are consumed by byte count and
  emitted with the same encoding, so message content can never be mistaken
  for a tagged reply. IMAP `+` continuation requests are consumed, not
  copied. Attachment output uses this encoding too, and a download's
  bytes arrive on stdin in it.
- **Limits**: DNS plus TCP connect budget and per-read timeout
  `MAILBEND_TIMEOUT_MS` (default 30 s), which also bounds system DNS (run on
  its own thread), the DoH exchange and any proxy reply. Size limits are 32 MiB per line, 64 MiB per literal and per script,
  and 60 MiB per transcript before stdout's byte-to-UTF-8 encoding
  (at most 120 MiB after encoding); one SMTP reply is held to 60 MiB too,
  also during authentication, when it is not copied to the transcript.
- **IMAP read plans**: general sessions have a 128 MiB output cap and a
  five-minute deadline in the core. SEARCH can return all matches, header
  literals can be large, and untagged replies can fill the helper transcript
  even when a plan requests a short page or body range. Tools with explicit
  bounds keep their smaller allowances. On exit 3 before any transcript,
  the helper can emit a fixed
  `mailbend-connect: transient` stderr line for an elapsed DNS or TCP
  connection budget or a temporary TCP connection failure. An IMAP read
  using the general session budget may retry once, with up to 10 seconds for
  the second attempt. Each explicitly bounded read plan gets one attempt.
  TLS verification failures, authentication refusals, mutations and SMTP
  do not qualify for the retry.
- **SMTP progress**: stderr contains fixed `mailbend-smtp: <phase>` lines,
  separate from server text and authentication. Phases are `before_data`
  before setup, `data_started` flushed before any message bytes are written,
  and `data_accepted` or `data_rejected` after a complete, consistent final
  DATA reply (250 or 4xx/5xx). No AUTH payload or response is recorded.
  Failure to write/flush progress stops the session before proceeding.
  Bend interprets the latest marker even after process interruption; absent
  evidence is unknown. Exit status alone never proves SMTP acceptance.
  QUIT remains best effort after acceptance or refusal.
- **Authentication refusal evidence**: after a refused login or greeting,
  stderr adds one fixed `mailbend-auth: <token>` line. Tokens are
  `credentials`, `temporary`, `limit`, `in_use`, `expired`, `contact_admin`,
  `greeting_refused` and `unknown`. IMAP reads only a bracketed response code
  immediately after an exact `NO`, `BAD` or login-time `BYE`; it never searches
  the server's prose. `AUTHENTICATIONFAILED` and a bare LOGIN `NO` mean
  `credentials`; `UNAVAILABLE`, `LIMIT`, `INUSE`, `EXPIRED` and `CONTACTADMIN`
  have their corresponding fixed tokens. Unknown codes mean `unknown`.
  SMTP AUTH 432 means `unknown`: RFC 4954 defines a transition to the selected
  authentication mechanism, not password expiry or a temporary server failure.
  Other AUTH 4xx replies mean `temporary`, 535 means `credentials`, and other
  rejections mean `unknown`, including either AUTH LOGIN challenge. Only the
  primary numeric reply code determines the token, not enhanced status codes
  or server prose. A 4xx
  SMTP greeting is temporary; other refused greetings use `greeting_refused`.
  Auth exchanges and refused greetings are not copied to the transcript.
  Diagnostic modes print the failed stage and that same fixed token instead
  of stderr evidence. Bend maps tokens to guidance; no server prose, address,
  credential or AUTH payload enters the token. Older helpers with no token
  retain the existing exit-code fallback. Authentication tokens give guidance
  and preserve the SMTP acceptance evidence.
- **Transport exit status**: 0 ok, 2 usage/config, 3 connect/TLS/verification,
  4 authentication rejected, 5 command rejected, 6 protocol/timeout/limit.

## TypeSafe (`mailbend-typesafe ask`)

- **Environment**: if `MAILBEND_TYPESAFE_API_KEY` is set (even empty) it
  exits 2. Otherwise it re-executes itself with only
  `MAILBEND_TYPESAFE_KEY_FILE`, `MAILBEND_TIMEOUT_MS`, `MAILBEND_DOH_URL`,
  `MAILBEND_CA_FILE`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `https_proxy`, `HTTPS_PROXY`, `all_proxy`,
  `ALL_PROXY`, `no_proxy` and `NO_PROXY`, so `/proc/<pid>/environ` holds no
  mail password or other setting.
- **Key**: read from `MAILBEND_TYPESAFE_KEY_FILE` with the same rules as
  `MAILBEND_PASSWORD_FILE` (absolute, a regular file owned by the user, not
  readable by group or others, no symlink in any component); it must be one
  line of at least 8 characters of RFC 6750's Bearer token grammar (letters,
  digits and `. _ ~ + / -`, then optional `=` padding). It is kept in a
  buffer wiped on drop, sent only as the `Authorization: Bearer` header,
  never formatted into a message, and every copy of it in an answer, also
  the JSON spelling with `\/` for `/`, is replaced by `[redacted]`.
- **Request**: stdin, nonempty UTF-8 of at most 2,157,679 bytes, sent unchanged as
  `POST /v1/systemone` to `api.typesafe.ai:443`; host, port and path are
  constants. The `User-Agent` is `mailbend`. `--images` adds the header
  `TypeSafe-Danger-Zone-Images: true`. `--once` and `--images` are
  independent. The helper does not read the JSON to decide the header.
- **Route and TLS**: through an `http://` proxy from `https_proxy`,
  `HTTPS_PROXY`, `all_proxy` or `ALL_PROXY`, the first set (HTTP `CONNECT`,
  unless `no_proxy` or `NO_PROXY` lists the host), else the DoH resolver of
  `MAILBEND_DOH_URL`, else system DNS; then the same verified TLS as the
  mail helper, including the trust rule above. Each attempt
  has `MAILBEND_TIMEOUT_MS` from connecting to the end of the answer, whose
  size is capped at 4 MiB.
- **Retries**: HTTP 429 and 5xx answers, and timeouts, are tried again after
  1 s and 2 s (three attempts at most); nothing else is retried. With
  `--once`, which the core passes for reads, there is a single attempt.
- **Output**: a 2xx answer on stdout, exit 0. A refusal's answer (TypeSafe's
  reason) is written to stdout too, redacted, with the exit status; the
  reason for any failure is on stderr.
- **Exit status**: 0 answered, 2 key file, input or setting problem, 3
  no attempt opened a verified connection to TypeSafe, 6 unexpected answer, 7 key
  rejected (401, 403), 8 request refused (400, 413, 422), 9 overloaded or
  timed out after a verified connection. A failed write or read after
  connecting cannot produce exit 3, even if a later attempt never connects.
