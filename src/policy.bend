# Pure mail policy: switches, helper outcomes and role-folder resolution.

import Base
import ./json.bend as J
import ./imap.bend as I
import ./smtp.bend as S
import ./ops.bend as Ops
import ./jev.bend as Jev

# Results
# =======

type ErrorCode is Data:
  ConfigError{}
  ConnectError{}
  TlsVerify{}
  AuthError{}
  ServerRejected{}
  ProtocolError{}
  StaleUidValidity{}
  ReadOnly{}
  DraftsOnly{}
  JevOff{}
  InvalidArgument{}
  Credentials{}
  Temporary{}
  Limit{}
  InUse{}
  Expired{}
  ContactAdmin{}
  GreetingRefused{}
  UnknownAuth{}
  Unclassified{}

type ErrorInfo is Data:
  ErrorInfo{name: String, retryable_on_read: Bool}

# Wire names, retry hints and meanings. tools/gen-schema.py reads these rows.
def error_info(code: ErrorCode) -> ErrorInfo:
  match code:
    # Local configuration or helper startup failed.
    case ConfigError{}: ErrorInfo{"config", False{}}
    # Connection or TLS setup failed without a certificate verification diagnostic.
    case ConnectError{}: ErrorInfo{"connect", False{}}
    # TLS certificate verification failed.
    case TlsVerify{}: ErrorInfo{"tls_verify", False{}}
    # Authentication failed without a recognized refusal reason.
    case AuthError{}: ErrorInfo{"auth", False{}}
    # The server rejected a command.
    case ServerRejected{}: ErrorInfo{"server_rejected", False{}}
    # The helper or protocol exchange failed.
    case ProtocolError{}: ErrorInfo{"protocol", False{}}
    # The mailbox UIDVALIDITY differs from the supplied or previously observed value.
    case StaleUidValidity{}: ErrorInfo{"stale_uidvalidity", False{}}
    # Read-only mode forbids this operation.
    case ReadOnly{}: ErrorInfo{"read_only", False{}}
    # Drafts-only mode forbids this operation.
    case DraftsOnly{}: ErrorInfo{"drafts_only", False{}}
    # This operation requires Jev to be enabled.
    case JevOff{}: ErrorInfo{"jev_off", False{}}
    # Only refusals of caller-supplied values can carry this code.
    case InvalidArgument{}: ErrorInfo{"invalid_argument", False{}}
    # The server rejected the login credentials.
    case Credentials{}: ErrorInfo{"credentials", False{}}
    # The server reported a temporary refusal.
    case Temporary{}: ErrorInfo{"temporary", True{}}
    # The server reported a login limit.
    case Limit{}: ErrorInfo{"limit", True{}}
    # The server reported the account is in use.
    case InUse{}: ErrorInfo{"in_use", True{}}
    # The server reported expired authentication.
    case Expired{}: ErrorInfo{"expired", False{}}
    # The server requires account administrator help.
    case ContactAdmin{}: ErrorInfo{"contact_admin", False{}}
    # The server refused the greeting without a recognized reason. Retryable only on read-only tools.
    case GreetingRefused{}: ErrorInfo{"greeting_refused", True{}}
    # The authentication refusal reason was unknown or conflicting.
    case UnknownAuth{}: ErrorInfo{"unknown", False{}}
    # Discovery or the read could not complete and no more specific code applies.
    case Unclassified{}: ErrorInfo{"unclassified", False{}}

type ToolError is Data:
  ToolError{msg: String, code: ErrorCode, retryable: Bool}

# A tool's result: its JSON, or an error for the caller.
type Out is Data:
  Ok{j: J.Json}
  Err{msg: String}
  CodedErr{detail: ToolError}
  # An error for the caller that still carries a result: a change that
  # stopped part-way, or a refusal that reports what the call found.
  Partial{j: J.Json}

def error_info.name(info: ErrorInfo) -> String:
  ErrorInfo{name, _} = info
  name

def error_name(code: ErrorCode) -> String:
  error_info.name(error_info(code))

def error_fields(code: ErrorCode, retryable: Bool) -> List<&2, J.Json>:
  [J.kv("error_code", J.str(error_name(code))), J.kv("retryable", J.bool(retryable))]

def error_detail.with(msg: String, code: ErrorCode, info: ErrorInfo) -> ToolError:
  ErrorInfo{_, retryable} = info
  ToolError{msg, code, retryable}

def error_detail(msg: String, +code: ErrorCode) -> ToolError:
  error_detail.with(msg, code, error_info(code))

def error(msg: String, code: ErrorCode) -> Out:
  CodedErr{error_detail(msg, code)}

def error_evidence(e: ToolError) -> List<&2, J.Json>:
  ToolError{_, code, retryable} = e
  error_fields(code, retryable)

def coded_error_json(+e: ToolError) -> J.Json:
  ToolError{msg, _, _} = e
  J.obj(J.kv("error", J.str(msg)) <> error_evidence(e))

def classify_result(-A: Data, r: Result<&2, &2, String, A>, code: ErrorCode)
  -> Result<&2, &2, ToolError, A>:
  match r:
    case Fail{m}: Fail{error_detail(m, code)}
    case Done{a}: Done{a}

def plain_result(-A: Data, r: Result<&2, &2, ToolError, A>) -> Result<&2, &2, String, A>:
  match r:
    case Fail{ToolError{msg, _, _}}: Fail{msg}
    case Done{a}: Done{a}

def error_message(e: ToolError) -> String:
  ToolError{msg, code, retryable} = e
  msg

def error_prefix(prefix: String, e: ToolError) -> ToolError:
  ToolError{msg, code, retryable} = e
  ToolError{prefix ++ msg, code, retryable}

def without_retry(o: Out) -> Out:
  match o:
    case CodedErr{ToolError{msg, code, retryable}}:
      CodedErr{ToolError{msg, code, False{}}}
    case _:
      o

# The folders, and the one resolved for each special-use role.
type Folders is Data:
  Folders{
    fs: List<&2, I.Folder>,
    drafts: Maybe<&2, String>,
    trash: Maybe<&2, String>,
    sent: Maybe<&2, String>,
    junk: Maybe<&2, String>,
    archive: Maybe<&2, String>
  }

# A check's problem ("" for none) as a Result, so checks chain in `do`.
def checked(problem: String) -> Result<&2, &2, String, Unit>:
  match problem:
    case SNil{}:
      Done{Unit{}}
    case SCon{h, t}:
      Fail{SCon{h, t}}

# The same admission rule applies to every effect behind the dispatch gate.
def admit_change(-A: Type, problem: String, denied: A, run: Unit -> A) -> A:
  match problem:
    case SNil{}:
      run(Unit{})
    case SCon{h, t}:
      denied

def stop_folder_problem(listed: Maybe<&2, String>) -> String:
  match listed:
    case None{}:
      ""
    case Some{name}:
      "MAILBEND_STOP_FOLDER is listed; remove it from your mail client to resume changes and sends"

def configured_stop_folder_refusal() -> String:
  "MAILBEND_STOP_FOLDER disables folder creation and renaming"

def configured_stop_folder_problem(op: Ops.Op) -> String:
  match op:
    case Ops.OCreateFolder{}:
      configured_stop_folder_refusal()
    case Ops.ORenameFolder{}:
      configured_stop_folder_refusal()
    case _:
      ""

def change_budget_problem.if(over: Bool) -> String:
  match over:
    case True{}:
      "the daily change limit (MAILBEND_MAX_CHANGES_PER_DAY) would be exceeded"
    case False{}:
      ""

def change_budget_problem(weight: Nat, available: Nat) -> String:
  change_budget_problem.if(Nat.is_gt(weight, available))

# Safety switches
# ---------------

# The switches every tool depends on. A value that is not clearly on or off
# is refused rather than read as off: MAILBEND_READ_ONLY=yes must not leave
# writes on. ConfigBad fails every tool.
type Config is Data:
  Config{read_only: Bool, drafts_only: Bool, jev: Jev.Switch, images: Jev.ImageMode}
  ConfigBad{msg: String}

type Flag is Data:
  FlagOn{}
  FlagOff{}
  FlagBad{msg: String}

def flag_value.if(off: Bool, on: Bool, name: String) -> Flag:
  match off on:
    case True{} _:
      FlagOff{}
    case False{} True{}:
      FlagOn{}
    case False{} False{}:
      FlagBad{name ++ " must be 1, true, 0, false or empty"}

def flag_value(name: String, +v: String) -> Flag:
  +low = String.to_lower(v)
  off = String.is_empty(v) || String.eq(v, "0") || String.eq(low, "false")
  on = String.eq(v, "1") || String.eq(low, "true")
  flag_value.if(off, on, name)

def flag_on(f: Flag) -> Result<&2, &2, String, Bool>:
  match f:
    case FlagOn{}:
      Done{True{}}
    case FlagOff{}:
      Done{False{}}
    case FlagBad{m}:
      Fail{m}

# The TypeSafe key is read only from its file, by mailbend-typesafe: in an
# environment variable it would reach every helper, mailbend-tls included.
def api_key_problem(set: Bool) -> String:
  Bool.pick(String, set,
    "MAILBEND_TYPESAFE_API_KEY must not be set: put the TypeSafe key in a file readable only " ++
      "by you and set MAILBEND_TYPESAFE_KEY_FILE to its absolute path",
    "")

def content_of.if(headers: Bool, body: Bool) -> Result<&2, &2, String, Jev.Content>:
  match headers body:
    case True{} _:
      Done{Jev.Headers{}}
    case False{} True{}:
      Done{Jev.Body{}}
    case False{} False{}:
      Fail{"MAILBEND_TYPESAFE_CONTENT must be headers, body or empty"}

# MAILBEND_TYPESAFE_CONTENT: what Jev may see, headers (the default) or body.
def content_of(+v: String) -> Result<&2, &2, String, Jev.Content>:
  +low = String.to_lower(v)
  content_of.if(String.is_empty(v) || String.eq(low, "headers"), String.eq(low, "body"))

# Body content sends message text to TypeSafe, so it needs the operator's
# MAILBEND_TYPESAFE_ZERO_RETENTION=1 (MailBend cannot verify the plan).
def attested(c: Jev.Content, zero_retention: Bool) -> Result<&2, &2, String, Jev.Content>:
  match c zero_retention:
    case Jev.Headers{} _:
      Done{Jev.Headers{}}
    case Jev.Body{} True{}:
      Done{Jev.Body{}}
    case Jev.Body{} False{}:
      Fail{"MAILBEND_TYPESAFE_CONTENT=body sends message text to TypeSafe and needs " ++
        "MAILBEND_TYPESAFE_ZERO_RETENTION=1, the operator's statement that the TypeSafe " ++
        "account has a zero-retention plan"}

# Jev on needs the absolute path of the key file (which only
# mailbend-typesafe reads).
def jev_switch(on: Bool, c: Jev.Content, absolute: Bool) -> Result<&2, &2, String, Jev.Switch>:
  match on absolute:
    case False{} _:
      Done{Jev.Off{}}
    case True{} True{}:
      Done{Jev.On{c}}
    case True{} False{}:
      Fail{"MAILBEND_TYPESAFE_KEY_FILE must be the absolute path of the TypeSafe key file " ++
        "when MAILBEND_TYPESAFE is on"}

# The switches, checked in this order; the first bad value fails every tool,
# including a TypeSafe setting while Jev is off.
# Off, or on together with body content. On in headers mode, or without
# the zero-retention statement, is refused. attested still fails first when
# body mode lacks that statement.
def image_mode(on: Bool, c: Jev.Content) -> Result<&2, &2, String, Jev.ImageMode>:
  match on c:
    case False{} _:
      Done{Jev.ImagesOff{}}
    case True{} Jev.Body{}:
      Done{Jev.ImagesOn{}}
    case True{} Jev.Headers{}:
      Fail{"MAILBEND_TYPESAFE_IMAGES needs MAILBEND_TYPESAFE_CONTENT=body and " ++
        "MAILBEND_TYPESAFE_ZERO_RETENTION=1"}

def config_of(
  read_only: Flag,
  drafts_only: Flag,
  api_key_set: Bool,
  typesafe: Flag,
  content: String,
  zero_retention: Flag,
  images: Flag,
  key_file: String
) -> Result<&2, &2, String, Config>:
  do Result<&2, &2, String, Config>:
    ro : Bool <- flag_on(read_only)
    drafts : Bool <- flag_on(drafts_only)
    key_ok : Unit <- checked(api_key_problem(api_key_set))
    on : Bool <- flag_on(typesafe)
    wanted : Jev.Content <- content_of(content)
    zr : Bool <- flag_on(zero_retention)
    +c : Jev.Content <- attested(wanted, zr)
    images_on : Bool <- flag_on(images)
    mode : Jev.ImageMode <- image_mode(images_on, c)
    jev : Jev.Switch <- jev_switch(on, c, String.starts_with(key_file, "/"))
    return Config{ro, drafts, jev, mode}

def config.put(r: Result<&2, &2, String, Config>) -> Config:
  match r:
    case Done{c}:
      c
    case Fail{m}:
      ConfigBad{m}

# Running the helper
# ------------------

# How a helper run ended: it exited with `code`; it refused the contract;
# it never started (path refusal or spawn failure); or it failed with errno `code`
# after it started, or when that is not known, so what it did is unknown.
type Proc is Data:
  ProcOk{code: U32, out: String, err: String}
  ProcContractRefused{msg: String}
  ProcRefused{msg: String}
  ProcFail{code: U32, msg: String}

# Errnos only spawning can give (Process.run: the pipes, posix_spawnp), with
# the values Linux and macOS share: EPERM, ENOENT, E2BIG, ENOEXEC, EACCES,
# ENOTDIR, EISDIR, ENFILE, EMFILE, ETXTBSY. Once the helper runs, Process.run
# fails only with others (timeout, output cap, poll, read, write, waitpid).
def spawn_errnos() -> List<&2, U32>:
  [1, 2, 7, 8, 13, 20, 21, 23, 24, 26]

def never_started(code: U32) -> Bool:
  List.contains(~U32, ~U32.is_eq, spawn_errnos(), code)

def proc_fail.if(refused: Bool, code: U32, msg: String) -> Proc:
  match refused:
    case True{}:
      ProcRefused{msg}
    case False{}:
      ProcFail{code, msg}

def proc_fail(+code: U32, msg: String) -> Proc:
  proc_fail.if(never_started(code), code, msg)

def proc_of(r: Result<&1, &1, U32 & String, U32 & (String & String)>) -> Proc:
  match r:
    case Done{(code, (out, err))}:
      ProcOk{code, out, err}
    case Fail{(code, msg)}:
      proc_fail(code, msg)

# A refusal before the operation, or why a helper run gave no exit status.
def proc_failure(p: Proc) -> String:
  match p:
    case ProcOk{code, out, err}:
      ""
    case ProcContractRefused{m}:
      m
    case ProcRefused{m}:
      m
    case ProcFail{code, m}:
      m

# Helper results
# --------------

def strip_prefix.if(has: Bool, s: String, p: String) -> String:
  match has:
    case True{}:
      String.drop(s, String.length(p))
    case False{}:
      s

def strip_prefix(+s: String, +p: String) -> String:
  strip_prefix.if(String.starts_with(s, p), s, p)

# A helper's own message, from its stderr (which never holds credentials):
# its lines, last first, without the program's `prefix`.
def stderr_msg(err: String, prefix: String) -> String:
  lines = List.reverse(&2, String, String.lines(String.trim(err)))
  strip_prefix(String.trim(String.join(lines, " | ")), prefix)

def helper_msg(err: String) -> String:
  stderr_msg(err, "mailbend-tls: ")

# Process.run reports a helper killed by a signal as exit status 128 plus the
# signal; mailbend-tls itself exits with at most 6.
def signalled(code: U32) -> Bool:
  U32.is_gt(code, 128)

# What a helper's exit status means, as the start of its error.
def helper_cause(code: U32) -> String:
  match code:
    case 2:
      "configuration error: "
    case 3:
      "connection or TLS verification failed: "
    case 4:
      "authentication failed (check MAILBEND_EMAIL (or MAILBEND_LOGIN) " ++
      "and the app-specific password): "
    case _:
      Bool.pick(String, signalled(code), "the TLS helper was killed by a signal: ",
        "mail server error: ")

# Authentication evidence is a separate fixed-token channel. Unknown strings
# never become a reason; conflicting valid markers become "unknown".
def auth_code.find(+token: String, codes: List<&2, ErrorCode>) -> Maybe<&2, ErrorCode>:
  match codes:
    case Nil{}:
      None{}
    case +code <> rest:
      Bool.pick(Maybe<&2, ErrorCode>, String.eq(token, error_name(code)),
        Some{code}, auth_code.find(token, rest))

def auth_code(token: String) -> Maybe<&2, ErrorCode>:
  auth_code.find(token, [Credentials{}, Temporary{}, Limit{}, InUse{},
    Expired{}, ContactAdmin{}, GreetingRefused{}, UnknownAuth{}])

def auth_token.validated(code: Maybe<&2, ErrorCode>) -> String:
  match code:
    case None{}: ""
    case Some{e}: error_name(e)

def auth_token(token: String) -> String:
  auth_token.validated(auth_code(token))

def auth_reason.line(prefix: String, line: String, has: Bool) -> String:
  match has:
    case True{}:
      auth_token(String.drop(line, String.length(prefix)))
    case False{}:
      ""

def auth_reason.step(+current: String, +next: String) -> String:
  Bool.pick(String, String.eq(next, ""), current,
    Bool.pick(String, String.eq(current, "") || String.eq(current, next), next, error_name(UnknownAuth{})))

def auth_reason.go(+prefix: String, lines: List<&2, String>, current: String) -> String:
  match lines:
    case Nil{}:
      current
    case +line <> rest:
      next = auth_reason.line(prefix, line, String.starts_with(line, prefix))
      auth_reason.go(prefix, rest, auth_reason.step(current, next))

def auth_reason(prefix: String, lines: List<&2, String>) -> String:
  auth_reason.go(prefix, lines, "")

# Guidance stays in Bend. Waiting for another login never authorizes retrying
# a mail operation, and this evidence never changes the SMTP outcome fields.
def auth_guidance.code(code: Maybe<&2, ErrorCode>) -> String:
  match code:
    case Some{Credentials{}}:
      "authentication failed (check MAILBEND_EMAIL (or MAILBEND_LOGIN) " ++
        "and the app-specific password)"
    case Some{Temporary{}}:
      "the server refused for now; wait before another login; do not change the password"
    case Some{Limit{}}:
      "the server reported a limit; wait before another login; do not change the password"
    case Some{InUse{}}:
      "the account is in use; wait before another login; do not change the password"
    case Some{Expired{}}:
      "authentication expired; check the provider's app-password renewal instructions"
    case Some{ContactAdmin{}}:
      "the server requires account administrator help; do not repeatedly retry login"
    case Some{GreetingRefused{}}:
      "the server refused the connection; wait before another login; do not change the password"
    case Some{UnknownAuth{}}:
      "the server refused authentication for an unrecognized reason; " ++
        "check provider availability and password-login support before another login"
    case _:
      ""

def auth_guidance(reason: String) -> String:
  auth_guidance.code(auth_code(reason))

def helper_error.reason(code: U32, err: String, reason: String) -> String:
  match reason:
    case "":
      helper_cause(code) ++ helper_msg(err)
    case _:
      auth_guidance(reason)

def helper_auth_reason(+code: U32, err: String) -> String:
  Bool.pick(String, U32.is_eq(code, 4) || U32.is_eq(code, 6),
    auth_reason("mailbend-auth: ", String.lines(err)), "")

def helper_error(+code: U32, +err: String) -> String:
  helper_error.reason(code, err, helper_auth_reason(code, err))

def helper_error_code.exit(code: U32, err: String) -> ErrorCode:
  match code:
    case 2: ConfigError{}
    case 3:
      Bool.pick(ErrorCode, String.starts_with(err, "mailbend-tls: TLS verification failed: "),
        TlsVerify{}, ConnectError{})
    case 4: AuthError{}
    case 5: ServerRejected{}
    case _: ProtocolError{}

def helper_error_code(code: U32, err: String, reason: String) -> ErrorCode:
  Maybe.default(&2, ErrorCode, auth_code(reason), helper_error_code.exit(code, err))

def helper_tool_error(+code: U32, +err: String) -> ToolError:
  +reason = helper_auth_reason(code, err)
  error_detail(helper_error.reason(code, err, reason), helper_error_code(code, err, reason))

# Whether the helper may have acted on the mailbox without leaving a whole
# transcript: it failed after it started (or may have), or a signal killed
# it. The one classifier for flag changes, COPY-based moves and folder
# changes. A helper that never started did nothing.
def helper_lost(p: Proc) -> Bool:
  match p:
    case ProcOk{code, out, err}:
      signalled(code)
    case ProcContractRefused{m}:
      False{}
    case ProcRefused{m}:
      False{}
    case ProcFail{code, m}:
      True{}

def smtp_phase.step(line: String, phase: String) -> String:
  match line:
    case "mailbend-smtp: before_data":
      "before_data"
    case "mailbend-smtp: data_started":
      "data_started"
    case "mailbend-smtp: data_accepted":
      "data_accepted"
    case "mailbend-smtp: data_rejected":
      "data_rejected"
    case _:
      phase

# Outcome and bounded protocol phase/reason; guidance belongs to Bend.
def smtp_fields(outcome: String, phase: String, reason: String, next: String) ->
  List<&2, J.Json>:
  [J.kv("smtp_outcome", J.str(outcome)), J.kv("smtp_phase", J.str(phase)),
    J.kv("smtp_reason", J.str(reason)), J.kv("next_action", J.str(next))]

def smtp_failure.with(msg: String, +outcome: String, phase: String, reason: String,
  fields: List<&2, J.Json>) -> Out:
  next = Bool.pick(String, String.eq(outcome, "unknown"),
    "Do not retry automatically. Check server records or ask the recipient; a missing " ++
      "Sent copy does not prove non-delivery.",
    "SMTP did not accept this message. Resolve the reported problem before a new attempt.")
  evidence = List.append(&2, J.Json, smtp_fields(outcome, phase, reason, next), fields)
  Partial{J.obj(J.kv("error", J.str(msg)) <> evidence)}

def smtp_failure(msg: String, outcome: String, phase: String, reason: String) -> Out:
  smtp_failure.with(msg, outcome, phase, reason, [])

def smtp_helper_failure(msg: String, outcome: String, phase: String, reason: String,
  code: ErrorCode) -> Out:
  smtp_failure.with(msg, outcome, phase, reason, error_fields(code, False{}))

# Fixed native progress comes only from stderr, never from server replies.
# Keep the latest marker; absence is not proof that DATA was never sent.
def smtp_phase(lines: List<&2, String>, phase: String) -> String:
  match lines:
    case Nil{}:
      phase
    case line <> rest:
      smtp_phase(rest, smtp_phase.step(String.trim(line), phase))

# Progress is a separate machine channel, not part of the human error.
def smtp_diagnostics(lines: List<&2, String>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case +line <> rest:
      List.filter.put(String, line, smtp_diagnostics(rest),
        Bool.not(String.starts_with(line, "mailbend-smtp: ")))

def smtp_error(code: U32, out: String, err: String) -> String:
  match code:
    case 0:
      "the helper reported completion without acceptance evidence"
    case 5:
      "the SMTP server refused the message: " ++ S.last_error(String.lines(out), "")
    case _:
      helper_error(code, err)

# Native data_started/data_accepted/data_rejected map to public data_reply;
# before_data stays before_data, and missing progress is unknown. Only the
# data_accepted marker is acceptance evidence, regardless of process exit.
def smtp_code.phase(phase: String, +code: U32, out: String, +err: String) -> Out:
  match phase:
    case "data_accepted":
      Ok{J.str(S.last_ok(String.lines(out), ""))}
    case "before_data":
      smtp_helper_failure(smtp_error(code, out, err), "not_sent", "before_data",
        "stopped_before_data", helper_error_code(code, err, helper_auth_reason(code, err)))
    case "data_rejected":
      smtp_helper_failure("the SMTP server refused the message: " ++
        S.last_error(String.lines(out), ""), "not_sent", "data_reply", "explicit_rejection",
        ServerRejected{})
    case "data_started":
      smtp_helper_failure(helper_error(code, err), "unknown", "data_reply",
        "acceptance_unconfirmed", helper_error_code(code, err, helper_auth_reason(code, err)))
    case _:
      smtp_helper_failure("SMTP progress is missing; acceptance is unknown: " ++
        smtp_error(code, out, err), "unknown", "unknown", "missing_progress",
        helper_error_code(code, err, helper_auth_reason(code, err)))

def smtp_code(code: U32, out: String, +err: String) -> Out:
  smtp_code.phase(smtp_phase(String.lines(err), ""), code, out,
    String.join(smtp_diagnostics(String.lines(err)), "\n"))

def smtp_result(p: Proc) -> Out:
  match p:
    case ProcOk{code, out, err}:
      smtp_code(code, out, err)
    case ProcContractRefused{m}:
      smtp_helper_failure("cannot run the TLS helper: " ++ m,
        "not_sent", "before_smtp", "local_refusal", ConfigError{})
    case ProcRefused{m}:
      smtp_helper_failure("cannot run the TLS helper: " ++ m,
        "not_sent", "before_smtp", "helper_not_started", ConfigError{})
    case ProcFail{code, m}:
      smtp_helper_failure("cannot run the TLS helper: " ++ m,
        "unknown", "unknown", "missing_progress", ProtocolError{})

# Arguments and JSON
# ==================

# Arguments
# ---------

def str_arg(args: J.Json, key: String, d: String) -> String:
  Maybe.default(&2, String, J.as_str(J.get(args, key)), d)

def bool_arg(args: J.Json, key: String, d: Bool) -> Bool:
  Maybe.default(&2, Bool, J.as_bool(J.get(args, key)), d)

# Special-use attributes
# ----------------------

# A special-use attribute and the role name the tools report for it.
type RoleAttr is Data:
  RoleAttr{attr: String, name: String}

# The special-use roles MailBend recognises, in the order role_of reports them.
def role_attrs() -> List<&2, RoleAttr>:
  [
    RoleAttr{"\\Drafts", "drafts"},
    RoleAttr{"\\Sent", "sent"},
    RoleAttr{"\\Trash", "trash"},
    RoleAttr{"\\Junk", "junk"},
    RoleAttr{"\\Archive", "archive"},
    RoleAttr{"\\All", "all"},
    RoleAttr{"\\Flagged", "flagged"},
    RoleAttr{"\\Important", "important"}
  ]

# The first of `roles` that `attrs` advertises.
def role_in(roles: List<&2, RoleAttr>, +attrs: List<&2, String>) -> Maybe<&2, String>:
  match roles:
    case Nil{}:
      None{}
    case RoleAttr{attr, name} <> t:
      Bool.pick(Maybe<&2, String>, I.has_attr(attrs, attr), Some{name}, role_in(t, attrs))

# Attribute checks retain the server's actual LIST metadata. Role resolution
# never adds attributes to a conventionally named or overridden mailbox.
def recognized_role(attrs: List<&2, String>) -> Bool:
  Maybe.is_some(&2, String, role_in(role_attrs(), attrs))

def selectable(+attrs: List<&2, String>) -> Bool:
  Bool.not(I.has_attr(attrs, "\\Noselect") || I.has_attr(attrs, "\\NonExistent"))

# Role resolution
# ---------------

# Whether a folder may take the role: with `advertised`, it carries the
# role's attribute; otherwise it has one of the conventional names `a` and
# `b`, can be selected, and advertises no role of its own.
def role_match(
  advertised: Bool,
  +name: String,
  +attrs: List<&2, String>,
  attr: String,
  a: String,
  b: String
) -> Bool:
  match advertised:
    case True{}:
      I.has_attr(attrs, attr)
    case False{}:
      (I.same_name(name, a) || I.same_name(name, b)) && selectable(attrs) &&
        Bool.not(recognized_role(attrs))

# Keep all matches until uniqueness has been established. An advertised but
# unselectable role still blocks fallback to a different mailbox.
def role_candidates(
  fs: List<&2, I.Folder>,
  +attr: String,
  +a: String,
  +b: String,
  +advertised: Bool
) -> List<&2, I.Folder>:
  match fs:
    case Nil{}:
      []
    case I.Folder{+name, delimiter, +attrs} <> t:
      List.filter.put(I.Folder, I.Folder{name, delimiter, attrs},
        role_candidates(t, attr, a, b, advertised),
        role_match(advertised, name, attrs, attr, a, b))

def unique_folder(fs: List<&2, I.Folder>) -> Maybe<&2, String>:
  match fs:
    case I.Folder{name, d, attrs} <> Nil{}:
      Bool.pick(Maybe<&2, String>, selectable(attrs), Some{name}, None{})
    case _:
      None{}

def role_fallback(
  marked: List<&2, I.Folder>,
  fs: List<&2, I.Folder>,
  attr: String,
  a: String,
  b: String
) -> Maybe<&2, String>:
  match marked:
    case Nil{}:
      unique_folder(role_candidates(fs, attr, a, b, False{}))
    case _:
      unique_folder(marked)

def role(+fs: List<&2, I.Folder>, +attr: String, +a: String, +b: String) -> Maybe<&2, String>:
  role_fallback(role_candidates(fs, attr, a, b, True{}), fs, attr, a, b)

def override_candidates(fs: List<&2, I.Folder>, +want: String) -> List<&2, I.Folder>:
  match fs:
    case Nil{}:
      []
    case +f <> t:
      I.Folder{name, d, attrs} = f
      List.filter.put(I.Folder, f, override_candidates(t, want), I.same_name(name, want))

# The one selectable folder named `name`, if there is exactly one.
def named_folder(fs: List<&2, I.Folder>, name: String) -> Maybe<&2, String>:
  unique_folder(override_candidates(fs, name))

# The attributes of the one selectable folder in `fs`, if there is exactly
# one; none otherwise.
def unique_attrs(fs: List<&2, I.Folder>) -> List<&2, String>:
  match fs:
    case I.Folder{name, d, +attrs} <> Nil{}:
      Bool.pick(List<&2, String>, selectable(attrs), attrs, [])
    case _:
      []

# The attributes of the folder named_folder finds; none when it finds none,
# so a folder listed twice takes no attribute from either row.
def named_attrs(fs: List<&2, I.Folder>, name: String) -> List<&2, String>:
  unique_attrs(override_candidates(fs, name))

def resolved_role.if(
  unset: Bool,
  fs: List<&2, I.Folder>,
  override: String,
  attr: String,
  a: String,
  b: String
) -> Maybe<&2, String>:
  match unset:
    case True{}:
      role(fs, attr, a, b)
    case False{}:
      named_folder(fs, override)

# A role's folder: the configured `override`, else the role resolved.
def resolved_role(
  fs: List<&2, I.Folder>,
  +override: String,
  attr: String,
  a: String,
  b: String
) -> Maybe<&2, String>:
  resolved_role.if(String.is_empty(override), fs, override, attr, a, b)

# The conventional names role resolution falls back to. reserved_names uses
# the same list, so a name added here is protected as well.
def drafts_name() -> String:
  "Drafts"

def trash_name() -> String:
  "Trash"

def deleted_messages_name() -> String:
  "Deleted Messages"

def sent_name() -> String:
  "Sent"

def sent_messages_name() -> String:
  "Sent Messages"

def junk_name() -> String:
  "Junk"

def archive_name() -> String:
  "Archive"

def conventional_names() -> List<&2, String>:
  [
    drafts_name(),
    trash_name(),
    deleted_messages_name(),
    sent_name(),
    sent_messages_name(),
    junk_name(),
    archive_name()
  ]

def resolved_folders(
  +fs: List<&2, I.Folder>,
  drafts: String,
  trash: String,
  sent: String,
  junk: String,
  archive: String
) -> Folders:
  Folders{
    fs,
    resolved_role(fs, drafts, "\\Drafts", drafts_name(), drafts_name()),
    resolved_role(fs, trash, "\\Trash", trash_name(), deleted_messages_name()),
    resolved_role(fs, sent, "\\Sent", sent_name(), sent_messages_name()),
    resolved_role(fs, junk, "\\Junk", junk_name(), junk_name()),
    resolved_role(fs, archive, "\\Archive", archive_name(), archive_name())
  }

def rule_role_names.add(role: Maybe<&2, String>, names: List<&2, String>) -> List<&2, String>:
  match role:
    case None{}:
      names
    case Some{name}:
      name <> names

def rule_role_names(roles: List<&2, Maybe<&2, String>>) -> List<&2, String>:
  match roles:
    case Nil{}:
      []
    case role <> rest:
      rule_role_names.add(role, rule_role_names(rest))

def rule_advertised_names(fs: List<&2, I.Folder>) -> List<&2, String>:
  match fs:
    case Nil{}:
      []
    case I.Folder{name, _, attrs} <> t:
      List.filter.put(String, name, rule_advertised_names(t), recognized_role(attrs))

def rules_special_attrs(roles: List<&2, RoleAttr>, +attrs: List<&2, String>,
  +exception: String) -> Bool:
  match roles:
    case Nil{}:
      True{}
    case RoleAttr{attr, role} <> t:
      (String.eq(role, exception) || Bool.not(I.has_attr(attrs, attr))) &&
        rules_special_attrs(t, attrs, exception)

def rules_other_names(names: List<&2, String>, +own: String) -> List<&2, String>:
  match names:
    case Nil{}:
      []
    case +name <> t:
      List.filter.put(String, name, rules_other_names(t, own), Bool.not(String.eq(name, own)))

def rules_special_ok(+folders: Folders, +dest: String, +role: String) -> Bool:
  Folders{fs, drafts, trash, sent, junk, archive} = folders
  +is_archive = String.eq(role, "archive")
  own = Bool.pick(String, is_archive, archive_name(), junk_name())
  other = Bool.pick(Maybe<&2, String>, is_archive, junk, archive)
  configured = rule_role_names.add(drafts, rule_role_names.add(trash,
    rule_role_names.add(sent, rule_role_names.add(other, []))))
  blocked = rules_other_names(conventional_names(), own)
  rules_special_attrs(role_attrs(), named_attrs(fs, dest), role) &&
    Bool.not(Ops.rule_named(configured, dest) || Ops.named_in(blocked, dest))

def rule_exception(+folders: Folders, role: Maybe<&2, String>, which: String,
  rest: List<&2, String>) -> List<&2, String>:
  match role:
    case None{}:
      rest
    case Some{+name}:
      List.filter.put(String, name, rest, rules_special_ok(folders, name, which))

def rule_folders(+folders: Folders) -> Ops.RuleFolders:
  Folders{+fs, drafts, trash, sent, +junk, +archive} = folders
  roles = rule_role_names([drafts, trash, sent, junk, archive])
  exceptions = rule_exception(folders, archive, "archive",
    rule_exception(folders, junk, "junk", []))
  Ops.RuleFolders{fs, roles, rule_advertised_names(fs), conventional_names(), exceptions}

# Asking Jev
# ==========

# With MAILBEND_TYPESAFE on, tools ask TypeSafe's Jev through these:
# mail_classify and mail_triage, the gates before a send or a permanent
# delete, and the annotations of reads.

# One request
# -----------

def jev_off(name: String) -> String:
  name ++ " is disabled: it consults TypeSafe's Jev, and MAILBEND_TYPESAFE is off"

# Whether this call would send mail over SMTP.
def sends(op: Ops.Op, args: J.Json) -> Bool:
  match op:
    case Ops.OSend{}:
      True{}
    case Ops.OReply{}:
      Bool.not(bool_arg(args, "as_draft", False{}))
    case Ops.OForward{}:
      Bool.not(bool_arg(args, "as_draft", False{}))
    case _:
      False{}

def refuses_write(op: Ops.Op, ro: Bool) -> Bool:
  ro && Bool.not(Ops.is_read_only(op))

def refuses_send(op: Ops.Op, args: J.Json, drafts: Bool) -> Bool:
  drafts && sends(op, args)

def refuses_jev(op: Ops.Op, jev: Bool) -> Bool:
  Bool.not(jev) && Ops.needs_jev(op)

def refusal(+op: Ops.Op, args: J.Json, ro: Bool, drafts: Bool, jev: Bool) -> String:
  Bool.pick(String, refuses_write(op, ro),
    Ops.name(op) ++ " is disabled: MAILBEND_READ_ONLY is set",
    Bool.pick(String, refuses_send(op, args, drafts),
      Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
        "mail_save_draft, or as_draft for a reply or forward",
      Bool.pick(String, refuses_jev(op, jev),
        jev_off(Ops.name(op)),
        "")))

def refusal_code(+op: Ops.Op, args: J.Json, ro: Bool, drafts: Bool, jev: Bool) -> ErrorCode:
  Bool.pick(ErrorCode, refuses_write(op, ro), ReadOnly{},
    Bool.pick(ErrorCode, refuses_send(op, args, drafts), DraftsOnly{},
      Bool.pick(ErrorCode, refuses_jev(op, jev), JevOff{}, Unclassified{})))
