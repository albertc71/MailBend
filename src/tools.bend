# The mail tools: JSON arguments in, JSON results out. IMAP work goes
# through the plans in ops.bend and the TLS helper; this module never reads
# MAILBEND_APP_PASSWORD (only the helper does), so no tool result can hold it.

import Base
import ./codec.bend as C
import ./json.bend as J
import ./imap.bend as I
import ./imap-transport.bend as ImapTransport
import ./copyuid.bend as CopyUid
import ./content-comparison.bend as Comparison
import ./html-visibility.bend as Html
import ./mime.bend as M
import ./content-signals.bend as Content
import ./sender-auth.bend as Sender
import ./nested.bend as Nested
import ./sections.bend as Part
import ./smtp.bend as S
import ./ops.bend as Ops
import ./schema.bend as Schema
import ./thread.bend as T
import ./awaiting.bend as Await
import ./contacts.bend as Contacts
import ./brief.bend as Brief
import ./search-cursor.bend as SC
import ./search-query.bend as Query
import ./rules.bend as Rules
import ./search-uids.bend as SearchUids
import ./image.bend as Image
import ./jev.bend as Jev
import ./phishing-screen.bend as Screen
import ./filing-tree.bend as Tree
import ./secrets.bend as Secrets
import ./otp.bend as Otp
import ./otp-header.bend as OtpHeader
import ./otp-read.bend as OtpRead
import ./otp-output.bend as OtpOut
import ./clean-output.bend as Clean
import ./fold.bend as Fold
import ./response.bend as Response
import ./policy.bend as Policy
import ./message-metadata.bend as Metadata
import ./folder-status.bend as FolderStatus
import ./arrival-poll.bend as ArrivalPoll
import ./refresh-delta.bend as RefreshDelta
import ./helper-contract.bend as Helper

# The steps of a tool answer Base's Result: a value, or the message of the
# tool's error.

# The reply lines of a helper session.
def Run() -> Data:
  Result<&2, &2, Policy.ToolError, List<&2, I.RLine>>

# The UIDs a tool is asked to act on.
def Uids() -> Data:
  Result<&2, &2, String, List<&2, U32>>

# The keys of a search.
def Keys() -> Data:
  Result<&2, &2, String, List<&2, I.Key>>

# The folders, or why their special-use roles could not be read.
def Fs() -> Data:
  Result<&2, &2, Policy.ToolError, Policy.Folders>

# An attachment read from disk, and all of a message's attachments.
def Attachment() -> Data:
  Result<&2, &2, Policy.Out, M.Attach>

def Attachments() -> Data:
  Result<&2, &2, Policy.Out, List<&2, M.Attach>>

def ok_obj(kvs: List<&2, J.Json>) -> Policy.Out:
  Policy.Ok{J.obj(kvs)}

def pure_out(o: Policy.Out) -> IO(Policy.Out):
  IO.pure(Policy.Out, o)

def pure_str(s: String) -> IO(String):
  IO.pure(String, s)

def invalid_argument(msg: String) -> Policy.Out:
  Policy.error(msg, Policy.InvalidArgument{})

# Adds fields to a successful result object.
def with_fields(o: Policy.Out, extra: List<&2, J.Json>) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{items}}:
      Policy.Ok{J.JObj{J.chain(List.append(&2, J.Json, J.unchain(items), extra))}}
    case _:
      o

# Puts fields before those of a result object, also of a partial one (where
# with_fields adds them after, to a successful one only).
def with_fields_first(o: Policy.Out, first: List<&2, J.Json>) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{items}}:
      Policy.Ok{J.JObj{J.chain(List.append(&2, J.Json, first, J.unchain(items)))}}
    case Policy.Partial{J.JObj{items}}:
      Policy.Partial{J.JObj{J.chain(List.append(&2, J.Json, first, J.unchain(items)))}}
    case _:
      o

# `a`, unless it is empty: the first of two problems.
def first_of(+a: String, b: String) -> String:
  Bool.pick(String, String.is_empty(a), b, a)

# The environment and the TLS helper
# ==================================

# Environment
# -----------

def env_pick(r: Result<&1, &1, U32 & String, String>, d: String) -> String:
  match r:
    case Done{+v}:
      Bool.pick(String, String.is_empty(v), d, v)
    case Fail{e}:
      d

# An environment variable, or `d` when it is unset or empty.
def env_or(name: String, d: String) -> IO(String):
  do IO<String>:
    r : Result<&1, &1, U32 & String, String> <- IO.get_env(name)
    return env_pick(r, d)

def flag(+name: String) -> IO(Policy.Flag):
  do IO<Policy.Flag>:
    v : String <- env_or(name, "")
    return Policy.flag_value(name, v)

def sender_flag_on(f: Policy.Flag) -> Bool:
  match f:
    case Policy.FlagOn{}:
      True{}
    case _:
      False{}

def sender_opted_in() -> IO(Bool):
  do IO<Bool>:
    f : Policy.Flag <- flag("MAILBEND_TYPESAFE_SENDER")
    return sender_flag_on(f)

def phishing_opted_in() -> IO(Bool):
  do IO<Bool>:
    f : Policy.Flag <- flag("MAILBEND_TYPESAFE_PHISHING")
    return sender_flag_on(f)

def phishing_sender_mode() -> IO(Jev.SenderMode):
  do IO<Jev.SenderMode>:
    share : Bool <- sender_opted_in()
    authserv : String <- env_or("MAILBEND_AUTHSERV_ID", "")
    return Jev.PhishingOn{authserv, share}

def jev_sender_mode.on(on: Bool) -> IO(Jev.SenderMode):
  match on:
    case False{}:
      IO.pure(Jev.SenderMode, Jev.SenderOff{})
    case True{}:
      do IO<Jev.SenderMode>:
        authserv : String <- env_or("MAILBEND_AUTHSERV_ID", "")
        return Jev.SenderOn{authserv}

def jev_sender_mode() -> IO(Jev.SenderMode):
  do IO<Jev.SenderMode>:
    on : Bool <- sender_opted_in()
    jev_sender_mode.on(on)

def config.sender(c: Policy.Config, sharing: Policy.Flag) -> Policy.Config:
  match c sharing:
    case Policy.ConfigBad{m} _:
      Policy.ConfigBad{m}
    case _ Policy.FlagBad{m}:
      Policy.ConfigBad{m}
    case _ _:
      c

# Whether a variable is set at all, even to "".
def is_set(r: Result<&1, &1, U32 & String, String>) -> Bool:
  match r:
    case Done{v}:
      True{}
    case Fail{e}:
      False{}

def jev_strictness_of(r: Result<&1, &1, U32 & String, String>) -> Maybe<&2, Jev.Strictness>:
  match r:
    case Done{value}:
      Jev.strictness(value)
    case Fail{_}:
      Some{Jev.DefaultStrictness{}}

def jev_strictness() -> IO(Maybe<&2, Jev.Strictness>):
  do IO<Maybe<&2, Jev.Strictness>>:
    r : Result<&1, &1, U32 & String, String> <- IO.get_env("MAILBEND_JEV_STRICTNESS")
    return jev_strictness_of(r)

def config_strictness(s: Maybe<&2, Jev.Strictness>, cfg: Policy.Config) -> Policy.Config:
  match s:
    case Some{_}:
      cfg
    case None{}:
      Policy.ConfigBad{"MAILBEND_JEV_STRICTNESS must be default or strict"}

def configured_strictness() -> IO(Jev.Strictness):
  do IO<Jev.Strictness>:
    s : Maybe<&2, Jev.Strictness> <- jev_strictness()
    return Maybe.default(&2, Jev.Strictness, s, Jev.Strict{})

# MAILBEND_READ_ONLY=1 refuses every tool that could change the mailbox or
# send mail, for trying MailBend safely against a real account.
# MAILBEND_DRAFTS_ONLY=1 still allows changes but refuses to send: mail_send,
# and replies or forwards without as_draft, so a person reviews every
# outgoing message in Drafts first. MAILBEND_TYPESAFE=1 turns on the tools
# that consult TypeSafe's Jev.
def configured_otp(c: Policy.Config, parsed: Result<&2, &2, String, Otp.Mode>) ->
  Policy.Config & Otp.Mode:
  match c parsed:
    case Policy.ConfigBad{msg} _:
      (Policy.ConfigBad{msg}, Otp.Show{})
    case _ Fail{msg}:
      (Policy.ConfigBad{msg}, Otp.Show{})
    case _ Done{mode}:
      (c, mode)

def config_with_otp() -> IO(Policy.Config & Otp.Mode):
  do IO<Policy.Config & Otp.Mode>:
    r : Policy.Flag <- flag("MAILBEND_READ_ONLY")
    d : Policy.Flag <- flag("MAILBEND_DRAFTS_ONLY")
    key : Result<&1, &1, U32 & String, String> <- IO.get_env("MAILBEND_TYPESAFE_API_KEY")
    t : Policy.Flag <- flag("MAILBEND_TYPESAFE")
    c : String <- env_or("MAILBEND_TYPESAFE_CONTENT", "")
    z : Policy.Flag <- flag("MAILBEND_TYPESAFE_ZERO_RETENTION")
    images : Policy.Flag <- flag("MAILBEND_TYPESAFE_IMAGES")
    sharing : Policy.Flag <- flag("MAILBEND_TYPESAFE_SENDER")
    phishing : Policy.Flag <- flag("MAILBEND_TYPESAFE_PHISHING")
    k : String <- env_or("MAILBEND_TYPESAFE_KEY_FILE", "")
    strict : Maybe<&2, Jev.Strictness> <- jev_strictness()
    otp : String <- env_or("MAILBEND_OTP", "")
    cfg : Policy.Config = Policy.config.put(Policy.config_of(r, d, is_set(key), t, c, z, images, k))
    return configured_otp(config_strictness(strict, config.sender(config.sender(cfg, sharing), phishing)),
      Otp.mode(otp))

def config() -> IO(Policy.Config):
  do IO<Policy.Config>:
    cfg : Policy.Config & Otp.Mode <- config_with_otp()
    return Pair.fst(Policy.Config, Otp.Mode, cfg)

# Send settings
# -------------

# Send settings cover the Sent copy, recipient allowlist, daily limit and
# independent local secret scan. An empty allowlist and a zero limit mean
# unrestricted. Only sending reads them, so a bad value refuses every send
# and leaves drafts and reads alone.
type Sending is Data:
  Sending{save_sent: Bool, allow: List<&2, String>, limit: U32, state_dir: String, scan: Bool}

def Sends() -> Data:
  Result<&2, &2, String, Sending>

# A bare address, or "@" and a domain (written as the domain of an address).
def allow_entry_ok(+entry: String) -> Bool:
  match entry:
    case SCon{'@', domain}:
      M.addr_ok("x" ++ entry) && String.eq(M.addr_spec("x" ++ entry), "x" ++ entry)
    case _:
      M.addr_ok(entry) && String.eq(M.addr_spec(entry), entry)

def allow_entry.if(ok: Bool, entry: String) -> Result<&2, &2, String, String>:
  match ok:
    case True{}:
      Done{entry}
    case False{}:
      Fail{"MAILBEND_ALLOWED_RECIPIENTS: \"" ++ entry ++ "\" is neither an address like " ++
        "name@example.com nor a domain like @example.com"}

def allow_entry(+entry: String) -> Result<&2, &2, String, String>:
  allow_entry.if(allow_entry_ok(entry), entry)

def allow_entries(es: List<&2, String>) -> Result<&2, &2, String, List<&2, String>>:
  match es:
    case Nil{}:
      Done{[]}
    case e <> rest:
      do Result<&2, &2, String, List<&2, String>>:
        entry : String <- allow_entry(String.to_lower(String.trim(e)))
        entries : List<&2, String> <- allow_entries(rest)
        return entry <> entries

# MAILBEND_ALLOWED_RECIPIENTS: comma-separated entries, lower-cased; empty
# for no allowlist. One malformed entry (an empty one too) refuses it all.
def allowlist(+v: String) -> Result<&2, &2, String, List<&2, String>>:
  match v:
    case SNil{}:
      Done{[]}
    case _:
      allow_entries(String.split(v, ','))

def bad_limit() -> String:
  "MAILBEND_MAX_SENDS_PER_DAY must be a positive whole number"

def send_limit.put(n: Maybe<&2, U32>) -> Result<&2, &2, String, U32>:
  match n:
    case Some{+k}:
      Bool.pick(Result<&2, &2, String, U32>, U32.is_zero(k), Fail{bad_limit()}, Done{k})
    case None{}:
      Fail{bad_limit()}

# MAILBEND_MAX_SENDS_PER_DAY: a positive number; empty for no limit (0).
def send_limit(+v: String) -> Result<&2, &2, String, U32>:
  match v:
    case SNil{}:
      Done{0}
    case _:
      send_limit.put(U32.read(v))

# $XDG_STATE_HOME/mailbend, else ~/.local/state/mailbend; a relative
# XDG_STATE_HOME or HOME is ignored, as the XDG base directory spec says.
# "" when neither is usable.
def state_home(+xdg: String, +home: String) -> String:
  match xdg:
    case SCon{'/', t}:
      xdg ++ "/mailbend"
    case _:
      match home:
        case SCon{'/', t}:
          home ++ "/.local/state/mailbend"
        case _:
          ""

# The directory of the send counter: MAILBEND_STATE_DIR, else state_home.
def state_dir(+dir: String, xdg: String, home: String) -> Result<&2, &2, String, String>:
  match dir:
    case SNil{}:
      Done{state_home(xdg, home)}
    case SCon{'/', t}:
      Done{dir}
    case _:
      Fail{"MAILBEND_STATE_DIR must be an absolute path"}

def sending_of(
  save: String,
  allow: String,
  max: String,
  dir: String,
  xdg: String,
  home: String,
  scan: String
) -> Sends():
  do Result<&2, &2, String, Sending>:
    save_sent : Bool <- Policy.flag_on(Policy.flag_value("MAILBEND_SAVE_SENT", save))
    scan_on : Bool <- Policy.flag_on(Policy.flag_value("MAILBEND_SECRET_SCAN", scan))
    entries : List<&2, String> <- allowlist(allow)
    limit : U32 <- send_limit(max)
    state : String <- state_dir(dir, xdg, home)
    return Sending{save_sent, entries, limit, state, scan_on}

def sending() -> IO(Sends()):
  do IO<Sends()>:
    save : String <- env_or("MAILBEND_SAVE_SENT", "")
    allow : String <- env_or("MAILBEND_ALLOWED_RECIPIENTS", "")
    max : String <- env_or("MAILBEND_MAX_SENDS_PER_DAY", "")
    dir : String <- env_or("MAILBEND_STATE_DIR", "")
    xdg : String <- env_or("XDG_STATE_HOME", "")
    home : String <- env_or("HOME", "")
    scan : String <- env_or("MAILBEND_SECRET_SCAN", "")
    return sending_of(save, allow, max, dir, xdg, home, scan)

# Every helper is started only from an absolute path, which
# scripts/mailbend sets, never from a path relative to the working
# directory.
def helper_refusal(variable: String, program: String) -> String:
  variable ++ " must be the absolute path of " ++ program ++ " (scripts/mailbend sets it)"

def helper_path(+path: String, variable: String, program: String) -> Result<&2, &2, String, String>:
  match path:
    case SCon{'/', t}:
      Done{path}
    case _:
      Fail{helper_refusal(variable, program)}

def smtp_proc.at(path: String, input: String) -> IO(Policy.Proc):
  match path:
    case SCon{'/', t}:
      Helper.run(SCon{'/', t}, "mailbend-tls", ["smtp"], input, 134217728, 300000)
    case _:
      IO.pure(Policy.Proc, Policy.ProcRefused{helper_refusal("MAILBEND_TLS_HELPER",
        "mailbend-tls")})

def stale_msg() -> String:
  "the folder's UIDVALIDITY changed since these UIDs were read, so they may name other " ++
    "messages; nothing was changed: search again"

# Why the server refused a command: the folder's UIDVALIDITY changed
# (`stale`), or the status line of the first command it refused.
def imap_refusal(stale: Bool, +lines: List<&2, I.RLine>) -> Policy.ToolError:
  match stale:
    case True{}:
      Policy.error_detail(stale_msg(), Policy.StaleUidValidity{})
    case False{}:
      msg = Bool.pick(String, I.overquota(lines),
        "the mailbox is over its storage quota; ask the account owner to free storage before retrying the refused operation",
        "the server rejected a command: " ++ String.trim(I.first_failure(lines)))
      Policy.error_detail(msg, Policy.ServerRejected{})

# A session's reply lines, or why it failed: the helper exits with 5 when
# the server refused a command.
def imap_code(code: U32, lines: List<&2, I.RLine>, +err: String) -> Run():
  match code:
    case 0:
      Done{lines}
    case 5:
      Bool.pick(Run(), String.contains(err, "lacked PERMANENTFLAGS permission"),
        Fail{Policy.error_detail("the server's PERMANENTFLAGS did not permit this keyword; " ++
          "nothing was changed", Policy.ServerRejected{})},
        Fail{imap_refusal(String.contains(err, "[UIDVALIDITY "), lines)})
    case _:
      Fail{Policy.helper_tool_error(code, err)}

def imap_result(p: Policy.Proc) -> Run():
  match p:
    case Policy.ProcOk{code, out, err}:
      imap_code(code, I.frame(out), err)
    case Policy.ProcContractRefused{m}:
      Fail{Policy.error_detail("cannot run the TLS helper: " ++ m, Policy.ConfigError{})}
    case Policy.ProcRefused{m}:
      Fail{Policy.error_detail("cannot run the TLS helper: " ++ m, Policy.ConfigError{})}
    case Policy.ProcFail{code, m}:
      Fail{Policy.error_detail("cannot run the TLS helper: " ++ m, Policy.ProtocolError{})}

def imap_proc.at(path: String, plan: List<&2, I.Cmd>,
  budget: Maybe<&2, ImapTransport.Budget>) -> IO(Policy.Proc):
  match path:
    case SCon{'/', t}:
      ImapTransport.run(SCon{'/', t}, plan, budget)
    case _:
      IO.pure(Policy.Proc, Policy.ProcRefused{helper_refusal("MAILBEND_TLS_HELPER",
        "mailbend-tls")})

def imap_proc.with(plan: List<&2, I.Cmd>, budget: Maybe<&2, ImapTransport.Budget>)
  -> IO(Policy.Proc):
  do IO<Policy.Proc>:
    path : String <- env_or("MAILBEND_TLS_HELPER", "")
    imap_proc.at(path, plan, budget)

def imap_proc(cmds: List<&2, I.Cmd>) -> IO(Policy.Proc):
  imap_proc.with(cmds, None{})

def imap_mutation.at(path: String, script: String) -> IO(Policy.Proc):
  match path:
    case SCon{'/', t}:
      ImapTransport.run_mutation(SCon{'/', t}, script)
    case _:
      IO.pure(Policy.Proc, Policy.ProcRefused{helper_refusal("MAILBEND_TLS_HELPER",
        "mailbend-tls")})

def imap_mutation.script(script: String) -> IO(Policy.Proc):
  do IO<Policy.Proc>:
    path : String <- env_or("MAILBEND_TLS_HELPER", "")
    imap_mutation.at(path, script)

def imap_mutation(plan: List<&2, I.Cmd>) -> IO(Policy.Proc):
  imap_mutation.script(I.mutation_script(plan))

# Runs one IMAP session: the helper logs in, runs the plan, logs out.
def imap_run(cmds: List<&2, I.Cmd>) -> IO(Run()):
  do IO<Run()>:
    p : Policy.Proc <- imap_proc(cmds)
    return imap_result(p)

def sender_fetch(needed: Bool, cmds: List<&2, I.Cmd>) -> IO(Run()):
  imap_run(Ops.plan_sender_headers(needed, cmds))

def proc_lines(p: Policy.Proc) -> List<&2, I.RLine>:
  match p:
    case Policy.ProcOk{code, out, err}:
      I.frame(out)
    case _:
      []

def run_failure(r: Run()) -> String:
  match r:
    case Fail{m}:
      Policy.error_message(m)
    case Done{lines}:
      ""

def run_lines(r: Run()) -> Result<&2, &2, String, List<&2, I.RLine>>:
  match r:
    case Fail{e}:
      Fail{Policy.error_message(e)}
    case Done{lines}:
      Done{lines}

# Whether command `n` was answered OK.
def ok_at(lines: List<&2, I.RLine>, n: U32) -> Bool:
  String.eq(I.status(lines, n), "OK")

# A local refusal before the SMTP attempt, retaining any Jev/scan evidence.
def send_not_attempted(o: Policy.Out) -> Policy.Out:
  match o:
    case Policy.Err{m}:
      Policy.smtp_failure(m, "not_sent", "before_smtp", "local_refusal")
    case Policy.CodedErr{Policy.ToolError{m, code, retryable}}:
      Policy.smtp_helper_failure(m, "not_sent", "before_smtp", "local_refusal", code)
    case Policy.Partial{j}:
      with_fields_first(Policy.Partial{j}, Policy.smtp_fields("not_sent", "before_smtp",
        "local_refusal",
        "Resolve the reported refusal before a new attempt."))
    case Policy.Ok{j}:
      Policy.Ok{j}

def smtp_run(envelope: String) -> IO(Policy.Out):
  do IO<Policy.Out>:
    path : String <- env_or("MAILBEND_TLS_HELPER", "")
    p : Policy.Proc <- smtp_proc.at(path, envelope)
    return Policy.smtp_result(p)

# Dry runs
# --------

# The change a tool is about to make, as a dry run shows it: run an IMAP
# plan, send `msg` from `from` to `rcpts` (the values the envelope is built
# from) and save a Sent copy when `sent_copy` is set, or save `data` as the
# file `path`.
type Preview is Data:
  ImapPreview{plan: List<&2, I.Cmd>}
  ImapChangePreview{plan: List<&2, I.Cmd>, compact: Bool}
  ImapPlans{plans: List<&2, List<&2, I.Cmd>>}
  SmtpPreview{from: String, rcpts: List<&2, String>, msg: String, sent_copy: Bool}
  FilePreview{path: String, data: String, risks: List<&2, String>}

def preview.result(kind: String, j: J.Json) -> Policy.Out:
  ok_obj([J.kv("dry_run", J.bool(True{})), J.kv(kind, j)])

# The preview of plans that each run in a session of their own, one after
# the other.
def plans_preview(ps: List<&2, List<&2, I.Cmd>>) -> List<&2, String>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      List.append(&2, String, I.preview(p), plans_preview(t))

# What a dry run returns instead of making the change: the IMAP commands as
# the TLS helper would get them, the SMTP envelope or the file. A message or
# file shows only its size, and no line holds a credential: the helper logs
# in by itself. `sent_copy` states the intent under MAILBEND_SAVE_SENT; the
# real send still skips the copy when the server has filed one itself.
def preview(p: Preview) -> Policy.Out:
  match p:
    case ImapPreview{plan}:
      preview.result("imap", J.strs(I.preview(plan)))
    case ImapChangePreview{+plan, compact}:
      preview.result("imap", J.strs(I.change_preview(plan, I.mutation_start(plan), compact)))
    case ImapPlans{plans}:
      preview.result("imap", J.strs(plans_preview(plans)))
    case SmtpPreview{from, rcpts, msg, sent_copy}:
      preview.result("smtp", J.obj([
        J.kv("from", J.str(from)),
        J.kv("rcpt", J.strs(rcpts)),
        J.kv("data", J.str(C.size_note(C.byte_len(msg)))),
        J.kv("sent_copy", J.bool(sent_copy))
      ]))
    case FilePreview{path, data, risks}:
      preview.result("file", J.obj(Content.risk_fields(risks, [
        J.kv("path", J.str(path)),
        J.kv("data", J.str(C.size_note(C.byte_len(data))))
      ])))

# Every tool that changes or sends mail, or saves a file, makes its change
# here, once its read-only checks have passed: `run` makes it, and a dry
# run only shows it. `run` is an IO action, so a dry run never performs it.
def preview_or_run(dry: Bool, p: Preview, run: IO(Policy.Out)) -> IO(Policy.Out):
  match dry:
    case True{}:
      pure_out(preview(p))
    case False{}:
      run

def u32_arg(args: J.Json, key: String, d: U32) -> U32:
  Maybe.default(&2, U32, J.as_u32(J.get(args, key)), d)

# Whether a tool that changes or sends mail is only to show the change.
def dry_arg(args: J.Json) -> Bool:
  Policy.bool_arg(args, "dry_run", False{})

def folder_arg(args: J.Json) -> String:
  Policy.str_arg(args, "folder", "INBOX")

def clamp(n: U32, lo: U32, hi: U32) -> U32:
  U32.max(lo, U32.min(n, hi))

def json_strs(xs: List<&2, J.Json>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case J.JStr{s} <> t:
      s <> json_strs(t)
    case x <> t:
      json_strs(t)

def strs_of(m: Maybe<&2, J.Json>) -> List<&2, String>:
  match m:
    case Some{J.JStr{+s}}:
      Bool.pick(List<&2, String>, String.is_empty(String.trim(s)), [], [s])
    case Some{J.JArr{items}}:
      json_strs(J.unchain(items))
    case _:
      []

# A list of strings; a single string counts as a one-element list.
def strs_arg(args: J.Json, key: String) -> List<&2, String>:
  strs_of(J.get(args, key))

# The attachments argument: [{path, filename?, content_type?}].
def attachments_arg(args: J.Json) -> List<&2, J.Json>:
  Maybe.default(&2, List<&2, J.Json>, J.as_list(J.get(args, "attachments")), [])

# A UID: a positive number.
def positive(m: Maybe<&2, U32>) -> Maybe<&2, U32>:
  match m:
    case Some{+u}:
      Bool.pick(Maybe<&2, U32>, U32.is_zero(u), None{}, Some{u})
    case None{}:
      None{}

# The UIDs of a JSON array; None when one of them is not a UID.
def uids_from.go(xs: List<&2, J.Json>) -> Maybe<&2, List<&2, U32>>:
  match xs:
    case Nil{}:
      Some{[]}
    case x <> t:
      do Maybe<&2, List<&2, U32>>:
        u : U32 <- positive(J.as_u32(Some{x}))
        rest : List<&2, U32> <- uids_from.go(t)
        return u <> rest

def uids_of(m: Maybe<&2, List<&2, U32>>) -> Uids():
  match m:
    case Some{Nil{}}:
      Fail{"\"uids\" must list at least one UID"}
    case Some{xs}:
      Done{xs}
    case None{}:
      Fail{"\"uids\" must be an array of positive integer UIDs"}

def one_uid(m: Maybe<&2, J.Json>) -> List<&2, J.Json>:
  match m:
    case Some{x}:
      [x]
    case None{}:
      []

def uids_from(m: Maybe<&2, List<&2, J.Json>>, args: J.Json) -> Uids():
  match m:
    case Some{xs}:
      uids_of(uids_from.go(xs))
    case None{}:
      uids_of(uids_from.go(one_uid(J.get(args, "uid"))))

# The "uids" argument (an array), or "uid" (one number).
def uids_arg(+args: J.Json) -> Uids():
  uids_from(J.as_list(J.get(args, "uids")), args)

def uidv_arg(args: J.Json) -> U32:
  u32_arg(args, "uidvalidity", 0)

def change_uids.compact(m: Maybe<&2, List<&2, U32>>) -> Uids():
  match m:
    case Some{uids}:
      Done{uids}
    case None{}:
      Fail{"\"uid_set\" must be a compact set of 1 to 500 positive UIDs from mail_search"}

def change_uids.from(set: Maybe<&2, String>, args: J.Json) -> Uids():
  match set:
    case Some{s}:
      change_uids.compact(SearchUids.mutation_set(s))
    case None{}:
      uids_arg(args)

def change_uids_arg(+args: J.Json) -> Uids():
  change_uids.from(J.as_str(J.get(args, "uid_set")), args)

def uses_uid_set(args: J.Json) -> Bool:
  Maybe.is_some(&2, String, J.as_str(J.get(args, "uid_set")))

# JSON helpers
# ------------

def uids_items(xs: List<&2, U32>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      J.num(x) <> uids_items(t)

def uids_json(xs: List<&2, U32>) -> J.Json:
  J.arr(uids_items(xs))

def maybe_str(m: Maybe<&2, String>) -> J.Json:
  match m:
    case Some{s}:
      J.str(s)
    case None{}:
      J.JNull{}

def maybe_strs(m: Maybe<&2, List<&2, String>>) -> J.Json:
  match m:
    case Some{xs}:
      J.strs(xs)
    case None{}:
      J.JNull{}

def maybe_num(m: Maybe<&2, U32>) -> J.Json:
  match m:
    case Some{n}:
      J.num(n)
    case None{}:
      J.JNull{}

# Folders and their roles
# =======================

# Folder names
# ------------

def is_inbox(name: String) -> Bool:
  I.same_name(name, "INBOX")

# The delimiter LIST reports for INBOX; "" when INBOX is not listed or has none.
def inbox_delim(fs: List<&2, I.Folder>) -> String:
  match fs:
    case Nil{}:
      ""
    case I.Folder{n, d, a} <> t:
      Bool.pick(String, is_inbox(n), d, inbox_delim(t))

# The first delimiter LIST reports for any folder; "" when it reports none.
def any_delim(fs: List<&2, I.Folder>) -> String:
  match fs:
    case Nil{}:
      ""
    case I.Folder{n, d, a} <> t:
      first_of(d, any_delim(t))

# The hierarchy delimiter: INBOX's, else any folder's. "" means none is known.
def delim_of(+fs: List<&2, I.Folder>) -> String:
  first_of(inbox_delim(fs), any_delim(fs))

# Whether `name` lies inside the folder `ancestor` (and is not that folder):
# "Mail/Sent" lies inside "Mail" when the delimiter is "/". A server with no
# delimiter has no nesting.
def inside(+delim: String, ancestor: String, name: String) -> Bool:
  Bool.not(String.is_empty(delim)) && String.starts_with(name, ancestor ++ delim)

def at_or_inside(delim: String, +ancestor: String, +name: String) -> Bool:
  String.eq(ancestor, name) || inside(delim, ancestor, name)

# The review folder
# -----------------

# Only mail_triage moves mail into the review folder (see
# Ops.review_folder), or into any folder inside it, and never out of it:
# the user reviews what is there. mail_move and mail_label may take a
# message out of it, when the user keeps it; mail_trash may not, and
# mail_delete removes messages from it only on its confirmation. Names are
# compared in lower case, as the reserved names are.

def in_review(delim: String, name: String) -> Bool:
  at_or_inside(delim, String.to_lower(Ops.review_folder()), String.to_lower(name))

# Why mail_move or mail_label cannot move mail into `dest` ("" when it can).
def review_move_problem(delim: String, dest: String) -> String:
  Bool.pick(String, in_review(delim, dest),
    "only mail_triage moves mail into \"" ++ Ops.review_folder() ++ "\", which the user reviews",
    "")

# The mailbox the server marks as Trash: the one selectable LIST row with
# the \Trash attribute (`t`), if mail_delete may run there and it is not
# the review folder.
def marked_trash.if(
  t: Maybe<&2, String>,
  caps: List<&2, String>,
  +fs: List<&2, I.Folder>
) -> Maybe<&2, String>:
  match t:
    case None{}:
      None{}
    case Some{+n}:
      Bool.pick(Maybe<&2, String>,
        Bool.not(Ops.expunge_keeps(caps, Policy.named_attrs(fs, n)) || in_review(delim_of(fs), n)),
        Some{n}, None{})

def marked_trash(caps: List<&2, String>, +fs: List<&2, I.Folder>) -> Maybe<&2, String>:
  marked_trash.if(Policy.unique_folder(Policy.role_candidates(fs, "\\Trash", "", "", True{})),
    caps, fs)

# What a refused Gmail delete says about deleting the messages
# permanently. It names calls only when MailBend accepts them: mail_delete
# needs UIDPLUS, which also gives mail_move a plan, and mail_delete then
# runs in the mailbox the server marks as Trash (`trash`).
def delete_advice.if(uidplus: Bool, trash: Maybe<&2, String>) -> String:
  match uidplus trash:
    case False{} _:
      "mail_delete cannot run on this server, which does not advertise UIDPLUS"
    case True{} Some{+t}:
      "to remove these messages permanently, move them into \"" ++ t ++ "\" with mail_move, " ++
        "find them there with mail_search (the move gives them new UIDs), then run mail_delete " ++
        "in \"" ++ t ++ "\""
    case True{} None{}:
      "there is no single Trash mailbox MailBend may move mail into on this server"

# The advice above, from a session's capabilities and LIST (`lines`).
def delete_advice(+lines: List<&2, I.RLine>) -> String:
  +caps = I.caps(lines)
  delete_advice.if(I.has_cap(caps, "UIDPLUS"), marked_trash(caps, I.folders(lines)))

# Why mail_trash cannot move mail out of `folder` into `trash` ("" when it
# can).
def review_trash_problem(+delim: String, folder: String, trash: String) -> String:
  Bool.pick(String, in_review(delim, folder) || in_review(delim, trash),
    "mail_trash never moves mail into or out of \"" ++ Ops.review_folder() ++
      "\", which the user reviews; nothing was changed",
    "")

def role_of(attrs: List<&2, String>) -> J.Json:
  maybe_str(Policy.role_in(Policy.role_attrs(), attrs))

# Why the override `value` of `variable` cannot be used; "" when it is unset
# or names one existing selectable mailbox outside the review folder, which
# is never a role folder, nor holds one.
def invalid_override(+fs: List<&2, I.Folder>, +value: String, +variable: String) -> String:
  Bool.pick(String, in_review(delim_of(fs), value),
    variable ++ " cannot name the review folder \"" ++ Ops.review_folder() ++
      "\" or a folder inside it",
    Bool.pick(String,
      String.is_empty(value) || Maybe.is_some(&2, String, Policy.named_folder(fs, value)), "",
      variable ++ " must name one existing selectable mailbox"))

# The roles resolved, once every override names a usable mailbox; the first
# that does not is reported.
def validate_overrides.checked(
  +fs: List<&2, I.Folder>,
  +drafts: String,
  +trash: String,
  +sent: String,
  +junk: String,
  +archive: String
) -> Result<&2, &2, String, Policy.Folders>:
  do Result<&2, &2, String, Policy.Folders>:
    drafts_ok : Unit <- Policy.checked(invalid_override(fs, drafts, "MAILBEND_DRAFTS_FOLDER"))
    trash_ok : Unit <- Policy.checked(invalid_override(fs, trash, "MAILBEND_TRASH_FOLDER"))
    sent_ok : Unit <- Policy.checked(invalid_override(fs, sent, "MAILBEND_SENT_FOLDER"))
    junk_ok : Unit <- Policy.checked(invalid_override(fs, junk, "MAILBEND_JUNK_FOLDER"))
    archive_ok : Unit <- Policy.checked(invalid_override(fs, archive, "MAILBEND_ARCHIVE_FOLDER"))
    return Policy.resolved_folders(fs, drafts, trash, sent, junk, archive)

def validate_overrides(fs: List<&2, I.Folder>, drafts: String, trash: String,
  sent: String, junk: String, archive: String) -> Fs():
  Policy.classify_result(Policy.Folders,
    validate_overrides.checked(fs, drafts, trash, sent, junk, archive), Policy.Unclassified{})

def folders_overrides(fs: List<&2, I.Folder>) -> IO(Fs()):
  do IO<Fs()>:
    drafts : String <- env_or("MAILBEND_DRAFTS_FOLDER", "")
    trash : String <- env_or("MAILBEND_TRASH_FOLDER", "")
    sent : String <- env_or("MAILBEND_SENT_FOLDER", "")
    junk : String <- env_or("MAILBEND_JUNK_FOLDER", "")
    archive : String <- env_or("MAILBEND_ARCHIVE_FOLDER", "")
    return validate_overrides(fs, drafts, trash, sent, junk, archive)

# Listing the folders
# -------------------

def merge_attrs(xs: List<&2, String>, +ys: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      ys
    case +x <> t:
      merge_attrs(t, Bool.pick(List<&2, String>, I.has_attr(ys, x), ys, x <> ys))

# Folder `f` with `entry`'s attributes added.
def merge_folder.into(f: I.Folder, entry: I.Folder) -> I.Folder:
  I.Folder{name, delimiter, attrs} = f
  I.Folder{other, d, extra} = entry
  I.Folder{name, delimiter, merge_attrs(extra, attrs)}

def merge_folders.key(f: I.Folder) -> String:
  I.Folder{+name, _, _} = f
  Bool.pick(String, is_inbox(name), "INBOX", name)

# Seed in reverse so extra attributes go to the first ordinary row of a name.
def merge_folders.seed(reversed: List<&2, I.Folder>, index: Map<&2, I.Folder>)
  -> Map<&2, I.Folder>:
  match reversed:
    case Nil{}:
      index
    case +f <> t:
      merge_folders.seed(t, Map.set(&2, I.Folder, index, merge_folders.key(f), f))

def merge_folders.put(+entry: I.Folder, key: String, added: List<&2, I.Folder>,
  hit: Map<&2, I.Folder> & Maybe<&2, I.Folder>)
  -> Map<&2, I.Folder> & List<&2, I.Folder>:
  match hit:
    case Tuple{index, Some{f}}:
      (Map.set(&2, I.Folder, index, key, merge_folder.into(f, entry)), added)
    case Tuple{index, None{}}:
      (Map.set(&2, I.Folder, index, key, entry), entry <> added)

def merge_folders.collect(extra: List<&2, I.Folder>,
  state: Map<&2, I.Folder> & List<&2, I.Folder>)
  -> Map<&2, I.Folder> & List<&2, I.Folder>:
  match extra:
    case Nil{}:
      state
    case +entry <> t:
      (index, added) = state
      +key = merge_folders.key(entry)
      merge_folders.collect(t, merge_folders.put(entry, key, added, Map.pop(&2, I.Folder, index, key)))

# Popping each name lets a later ordinary row with that name keep its original data.
def merge_folders.prepend(f: I.Folder, tail: Map<&2, I.Folder> -> List<&2, I.Folder>,
  hit: Map<&2, I.Folder> & Maybe<&2, I.Folder>) -> List<&2, I.Folder>:
  (index, found) = hit
  Maybe.default(&2, I.Folder, found, f) <> tail(index)

def merge_folders.finish(order: List<&2, I.Folder>, index: Map<&2, I.Folder>) -> List<&2, I.Folder>:
  match order:
    case Nil{}:
      []
    case +f <> t:
      merge_folders.prepend(f, m => merge_folders.finish(t, m),
        Map.pop(&2, I.Folder, index, merge_folders.key(f)))

def merge_folders.ordered(ordinary: List<&2, I.Folder>,
  state: Map<&2, I.Folder> & List<&2, I.Folder>) -> List<&2, I.Folder>:
  (merged, added) = state
  merge_folders.finish(List.append(&2, I.Folder, ordinary, List.reverse(&2, I.Folder, added)), merged)

def merge_folders(extra: List<&2, I.Folder>, +ordinary: List<&2, I.Folder>) -> List<&2, I.Folder>:
  match extra:
    case Nil{}:
      ordinary
    case _:
      index = merge_folders.seed(List.reverse(&2, I.Folder, ordinary), Map.new(&2, I.Folder))
      merge_folders.ordered(ordinary, merge_folders.collect(extra, (index, [])))

def roles_of(r: Run(), ordinary: List<&2, I.Folder>) -> IO(Fs()):
  match r:
    case Fail{m}:
      IO.pure(Fs(), Fail{Policy.error_prefix(
        "cannot read the special-use folder roles the server advertises: ", m)})
    case Done{lines}:
      folders_overrides(merge_folders(I.folders(lines), ordinary))

def folders_io.if(ask: Bool, fs: List<&2, I.Folder>) -> IO(Fs()):
  match ask:
    case False{}:
      folders_overrides(fs)
    case True{}:
      do IO<Fs()>:
        r : Run() <- imap_run(Ops.plan_roles())
        roles_of(r, fs)

# SPECIAL-USE may be partial even in ordinary LIST: always request the
# extended metadata when the authenticated capability advertises it.
def folders_io(+lines: List<&2, I.RLine>) -> IO(Fs()):
  folders_io.if(I.has_cap(I.caps(lines), "SPECIAL-USE"), merge_folders(I.folders(lines), []))

def special_json(f: Policy.Folders) -> J.Json:
  Policy.Folders{fs, drafts, trash, sent, junk, archive} = f
  J.obj([
    J.kv("inbox", maybe_str(Policy.named_folder(fs, "INBOX"))),
    J.kv("drafts", maybe_str(drafts)),
    J.kv("sent", maybe_str(sent)),
    J.kv("trash", maybe_str(trash)),
    J.kv("junk", maybe_str(junk)),
    J.kv("archive", maybe_str(archive))
  ])

def folder_json(f: I.Folder) -> J.Json:
  I.Folder{name, delim, +attrs} = f
  J.obj([
    J.kv("name", J.str(name)),
    J.kv("delimiter", J.str(delim)),
    J.kv("attributes", J.strs(attrs)),
    J.kv("special_use", role_of(attrs)),
    J.kv("selectable", J.bool(Policy.selectable(attrs)))
  ])

def folders_json(fs: List<&2, I.Folder>) -> List<&2, J.Json>:
  match fs:
    case Nil{}:
      []
    case f <> t:
      folder_json(f) <> folders_json(t)

# Reading mail
# ============

# Message summaries
# -----------------

def hdr_text(hs: List<&2, M.Hdr>, name: String) -> String:
  M.decode_header(M.header(hs, name))

def hdr_value(hs: List<&2, M.Hdr>, key: String, name: String) -> J.Json:
  +raw = M.header(hs, name)
  OtpHeader.value(key, M.decode_header(raw), raw)

def summary_keywords(keywords: List<&2, String>) -> List<&2, J.Json>:
  match keywords:
    case Nil{}:
      []
    case _:
      [J.kv("keywords", J.strs(keywords))]

def summary_kvs(m: I.Msg) -> List<&2, J.Json>:
  I.Msg{uid, +flag_values, date, size, headers, body, _} = m
  +flags = I.Value.texts(flag_values)
  +hs = M.headers(headers)
  keywords = I.fetch_keywords(flag_values)
  List.append(&2, J.Json, [
    J.kv("uid", J.num(uid)),
    J.kv("date", hdr_value(hs, "date", "date")),
    J.kv("from", hdr_value(hs, "from", "from")),
    J.kv("to", hdr_value(hs, "to", "to")),
    J.kv("cc", hdr_value(hs, "cc", "cc")),
    J.kv("subject", J.str(hdr_text(hs, "subject"))),
    J.kv("message_id", J.str(M.header(hs, "message-id"))),
    J.kv("internal_date", J.str(date)),
    J.kv("size", J.num(size)),
    J.kv("flags", J.strs(flags)),
    J.kv("seen", J.bool(I.has_attr(flags, "\\Seen"))),
    J.kv("flagged", J.bool(I.has_attr(flags, "\\Flagged")))
  ], List.append(&2, J.Json, Metadata.fields(hs, flags), summary_keywords(keywords)))

def summary(m: I.Msg) -> J.Json:
  J.obj(summary_kvs(m))

def summaries(ms: List<&2, I.Msg>) -> List<&2, J.Json>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      summary(m) <> summaries(t)

def msg_uid(m: I.Msg) -> U32:
  I.Msg{uid, flags, date, size, headers, body, _} = m
  uid

def newest_first(ms: List<&2, I.Msg>) -> List<&2, I.Msg>:
  List.sort(~I.Msg, ~(a => b => U32.is_ge(msg_uid(a), msg_uid(b))), ms)

def oldest_first(ms: List<&2, I.Msg>) -> List<&2, I.Msg>:
  List.sort(~I.Msg, ~(a => b => U32.is_le(msg_uid(a), msg_uid(b))), ms)

def desc(xs: List<&2, U32>) -> List<&2, U32>:
  List.sort(~U32, ~(a => b => U32.is_ge(a, b)), xs)

def asc(xs: List<&2, U32>) -> List<&2, U32>:
  List.sort(~U32, ~(a => b => U32.is_le(a, b)), xs)

# UIDs and UIDVALIDITY
# --------------------

def uid_in.go(+u: U32, uids: List<&2, U32>, found: Bool) -> Bool:
  match uids found:
    case _ True{}:
      True{}
    case Nil{} False{}:
      False{}
    case v <> t False{}:
      uid_in.go(u, t, U32.is_eq(u, v))

def uid_in(u: U32, uids: List<&2, U32>) -> Bool:
  uid_in.go(u, uids, False{})

# The FETCH responses for the requested UIDs only (a server may add
# unsolicited ones, e.g. flag updates).
def requested(ms: List<&2, I.Msg>, +uids: List<&2, U32>) -> List<&2, I.Msg>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      List.filter.put(I.Msg, m, requested(t, uids), uid_in(msg_uid(m), uids))

# Whether a FETCH response carries the message data fetched: the message
# itself for a `whole` fetch, else its header fields. An unsolicited update
# (RFC 9051 7.5.2), such as FLAGS alone, carries neither.
def has_data(m: I.Msg, whole: Bool) -> Bool:
  I.Msg{uid, flags, date, size, headers, body, _} = m
  Bool.not(String.is_empty(Bool.pick(String, whole, body, headers)))

# Whether a FETCH response carries the selected headers and, with `body`,
# the message too.
def has_facts(+m: I.Msg, body: Bool) -> Bool:
  has_data(m, False{}) && (Bool.not(body) || has_data(m, True{}))

# `ms` in UID order, each UID once: its first response that carries what
# was fetched (a server may answer twice, or add updates). A UID with none
# is left out, so it counts as missing.
def first_uids(ms: List<&2, I.Msg>, +prev: U32, +body: Bool) -> List<&2, I.Msg>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      +u = msg_uid(m)
      +keep = has_facts(m, body) && Bool.not(U32.is_eq(u, prev))
      List.filter.put(I.Msg, m, first_uids(t, Bool.pick(U32, keep, u, prev), body), keep)

# The messages of `uids` a session fetched, in UID order, each once. `body`
# says the fetch took the messages whole as well as their header fields.
def fetched_msgs(lines: List<&2, I.RLine>, uids: List<&2, U32>, body: Bool) -> List<&2, I.Msg>:
  first_uids(oldest_first(requested(I.fetched(lines), uids)), 0, body)

def msg_uids(ms: List<&2, I.Msg>) -> List<&2, U32>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      msg_uid(m) <> msg_uids(t)

def unseen.seed(us: List<&2, U32>, seen: Set()) -> Set():
  match us:
    case Nil{}:
      seen
    case u <> t:
      unseen.seed(t, Set.add(seen, U32.show(u)))

def unseen.put(u: U32, key: String, rest: Set() -> List<&2, U32>, checked: Set() & Bool)
  -> List<&2, U32>:
  match checked:
    case Tuple{seen, True{}}:
      rest(seen)
    case Tuple{seen, False{}}:
      u <> rest(Set.add(seen, key))

def unseen.go(us: List<&2, U32>, seen: Set()) -> List<&2, U32>:
  match us:
    case Nil{}:
      []
    case +u <> t:
      +key = U32.show(u)
      unseen.put(u, key, s => unseen.go(t, s), Set.has(seen, key))

# The UIDs of `us` that are not in `seen`, each once, in order.
def unseen(us: List<&2, U32>, seen: List<&2, U32>) -> List<&2, U32>:
  match us:
    case Nil{}:
      []
    case u <> t:
      unseen.go(u <> t, unseen.seed(seen, Set.new()))

def uidv_is(have: Maybe<&2, U32>, want: U32) -> Bool:
  match have:
    case Some{n}:
      U32.is_eq(n, want)
    case None{}:
      False{}

def same_uidv(a: Maybe<&2, U32>, b: Maybe<&2, U32>) -> Bool:
  match a:
    case Some{x}:
      uidv_is(b, x)
    case None{}:
      Maybe.is_none(&2, U32, b)

def moved_msg() -> String:
  "the folder's UIDVALIDITY changed between the search and the fetch, so these UIDs may " ++
    "name other messages; search again"

# The preflight's early check (the plans check again in the changing session).
def uidv_problem(lines: List<&2, I.RLine>, want: U32) -> String:
  Bool.pick(String, uidv_is(I.ok_code(lines, "UIDVALIDITY"), want), "", stale_msg())

def uidv_missing() -> String:
  "\"uidvalidity\" is required: pass the value mail_search or mail_get returned with " ++
    "these UIDs, so stale UIDs can never change other messages"

# mail_probe and mail_list_folders
# --------------------------------

def quota_result(r: Run()) -> I.Storage:
  match r:
    case Fail{m}:
      I.StorageUnknown{}
    case Done{lines}:
      I.storage(lines)

def probe_quota(advertised: Bool) -> IO(I.Storage):
  match advertised:
    case False{}:
      IO.pure(I.Storage, I.StorageUnknown{})
    case True{}:
      do IO<I.Storage>:
        r : Run() <- imap_run(Ops.plan_quota())
        return quota_result(r)

def storage_json(s: I.Storage) -> J.Json:
  match s:
    case I.StorageUnknown{}:
      J.str("unknown")
    case I.StorageKnown{used, limit, percent}:
      J.obj([J.kv("used_kib", J.num(used)), J.kv("limit_kib", J.num(limit)),
        J.kv("percent", J.num(percent))])

def probe_json(
  lines: List<&2, I.RLine>,
  +f: Policy.Folders,
  host: String,
  email: String,
  storage: I.Storage
) -> Policy.Out:
  Policy.Folders{fs, drafts, trash, sent, junk, archive} = f
  +caps = I.caps(lines)
  ok_obj([
    J.kv("ok", J.bool(True{})),
    J.kv("account", J.str(email)),
    J.kv("imap_host", J.str(host)),
    J.kv("tls_verified", J.bool(True{})),
    J.kv("capabilities", J.strs(caps)),
    J.kv("idle", J.bool(I.has_cap(caps, "IDLE"))),
    J.kv("move", J.bool(I.has_cap(caps, "MOVE"))),
    J.kv("uidplus", J.bool(I.has_cap(caps, "UIDPLUS"))),
    J.kv("special_use", special_json(f)),
    J.kv("folder_count", J.num(U32.from_nat(List.length(&2, I.Folder, fs)))),
    J.kv("storage", storage_json(storage))
  ])

def probe_fs(f: Fs(), lines: List<&2, I.RLine>, host: String, email: String,
  storage: I.Storage) -> Policy.Out:
  match f:
    case Fail{m}:
      Policy.Err{Policy.error_message(m)}
    case Done{folders}:
      probe_json(lines, folders, host, email, storage)

def probe_out(r: Run(), host: String, email: String) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        storage : I.Storage <- probe_quota(I.quota_advertised(lines))
        return probe_fs(f, lines, host, email, storage)

def t_probe(args: J.Json) -> IO(Policy.Out):
  do IO<Policy.Out>:
    r : Run() <- imap_run(Ops.plan_probe())
    host : String <- env_or("MAILBEND_IMAP_HOST", "imap.mail.me.com")
    email : String <- env_or("MAILBEND_EMAIL", "")
    probe_out(r, host, email)

def folders_fs(f: Fs()) -> Policy.Out:
  match f:
    case Fail{m}:
      Policy.Err{Policy.error_message(m)}
    case Done{Policy.Folders{fs, drafts, trash, sent, junk, archive}}:
      ok_obj([J.kv("folders", J.arr(folders_json(fs)))])

def folders_out(r: Run()) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{lines}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        return folders_fs(f)

def t_folders_legacy(args: J.Json) -> IO(Policy.Out):
  do IO<Policy.Out>:
    r : Run() <- imap_run(Ops.plan_folders())
    folders_out(r)

def folder_status_run(cmds: List<&2, I.Cmd>) -> IO(Policy.Proc):
  imap_proc.with(cmds, Some{ImapTransport.Budget{262144, 10000}})

def folder_status_modseq(modseq: FolderStatus.Modseq) -> List<&2, J.Json>:
  match modseq:
    case FolderStatus.Unsupported{}:
      [J.kv("highest_modseq", J.JNull{}), J.kv("modseq_state", J.str("unsupported"))]
    case FolderStatus.NotPersistent{}:
      [J.kv("highest_modseq", J.JNull{}), J.kv("modseq_state", J.str("not_persistent"))]
    case FolderStatus.Highest{decimal}:
      [J.kv("highest_modseq", J.str(decimal)), J.kv("modseq_state", J.str("known"))]

def folder_status_count(count: FolderStatus.Count) -> J.Json:
  match count:
    case FolderStatus.Unknown{reason}:
      J.obj([J.kv("state", J.str("unknown")), J.kv("reason", J.str(FolderStatus.unknown_name(reason)))])
    case FolderStatus.Known{messages, unseen, uidnext, uidvalidity, modseq}:
      J.obj(List.append(&2, J.Json, [J.kv("state", J.str("known")),
        J.kv("messages", J.num(messages)), J.kv("unseen", J.num(unseen)),
        J.kv("uidnext", J.num(uidnext)), J.kv("uidvalidity", J.num(uidvalidity))],
        folder_status_modseq(modseq)))

def folder_status_object(base: J.Json, count: FolderStatus.Count) -> J.Json:
  match base:
    case J.JObj{items}:
      J.obj(List.append(&2, J.Json, J.unchain(items), [J.kv("status", folder_status_count(count))]))
    case _:
      base

def folder_status_entries(entries: List<&2, FolderStatus.Entry>) -> List<&2, J.Json>:
  match entries:
    case Nil{}:
      []
    case FolderStatus.Entry{folder, count} <> t:
      folder_status_object(folder_json(folder), count) <> folder_status_entries(t)

def folder_status_json(result: FolderStatus.Overview) -> J.Json:
  FolderStatus.Overview{entries, method, +reason} = result
  J.obj([J.kv("folders", J.arr(folder_status_entries(entries))),
    J.kv("complete", J.bool(FolderStatus.complete(reason))),
    J.kv("method", J.str(FolderStatus.method_name(method))),
    J.kv("reason", J.str(FolderStatus.reason_name(reason)))])

def folder_status_out.bounded(fits: Bool, complete: Bool, +json: J.Json) -> Policy.Out:
  match fits:
    case False{}:
      Policy.Err{"folder overview exceeds the 262144-byte result limit"}
    case True{}:
      Bool.pick(Policy.Out, complete, Policy.Ok{json}, Policy.Partial{json})

def folder_status_out.fallback(fits: Bool, complete: Bool, +json: J.Json,
  fallback: FolderStatus.Overview) -> Policy.Out:
  match fits:
    case True{}:
      Bool.pick(Policy.Out, complete, Policy.Ok{json}, Policy.Partial{json})
    case False{}:
      +bounded = folder_status_json(fallback)
      folder_status_out.bounded(U32.is_le(C.utf8_len(J.show(bounded)), 262144), False{}, bounded)

def folder_status_out(+result: FolderStatus.Overview) -> Policy.Out:
  FolderStatus.Overview{_, _, reason} = result
  +json = folder_status_json(result)
  folder_status_out.fallback(U32.is_le(C.utf8_len(J.show(json)), 262144), FolderStatus.complete(reason),
    json, FolderStatus.result_limit(result))

def FolderDiscovery() -> Data:
  Result<&2, &2, String, FolderStatus.Discovery>

def folder_status_discovery.checked(found: FolderDiscovery(), roles: Bool) -> FolderDiscovery():
  match found:
    case Fail{m}:
      Fail{m}
    case Done{FolderStatus.Discovery{+caps, fs}}:
      Bool.pick(FolderDiscovery(), Bool.not(roles) || I.has_cap(caps, "SPECIAL-USE"),
        Done{FolderStatus.Discovery{caps, fs}}, Fail{"folder overview special-use capability changed"})

def folder_status_discovery(p: Policy.Proc, roles: Bool) -> FolderDiscovery():
  match p:
    case Policy.ProcOk{0, out, err}:
      folder_status_discovery.checked(FolderStatus.discovery(I.frame(out)), roles)
    case _:
      Fail{"folder overview could not complete folder discovery"}

def folder_status_merged(extra: FolderDiscovery(), caps: List<&2, String>, fs: List<&2, I.Folder>)
  -> FolderDiscovery():
  match extra:
    case Fail{m}:
      Fail{m}
    case Done{FolderStatus.Discovery{_, roles}}:
      +merged = merge_folders(roles, fs)
      Bool.pick(FolderDiscovery(), U32.is_le(U32.from_nat(List.length(&2, I.Folder, merged)), 100),
        Done{FolderStatus.Discovery{caps, FolderStatus.sorted(merged)}},
        Fail{FolderStatus.too_many()})

def folder_status_roles(ask: Bool, caps: List<&2, String>, fs: List<&2, I.Folder>)
  -> IO(FolderDiscovery()):
  match ask:
    case False{}:
      IO.pure(FolderDiscovery(), Done{FolderStatus.Discovery{caps, FolderStatus.sorted(fs)}})
    case True{}:
      do IO<FolderDiscovery()>:
        p : Policy.Proc <- folder_status_run(Ops.plan_folder_status_roles())
        return folder_status_merged(folder_status_discovery(p, True{}), caps, fs)

def folder_status_counts(names: List<&2, String>, fs: List<&2, I.Folder>, +fast: Bool, +modseq: Bool)
  -> IO(Policy.Out):
  match names:
    case Nil{}:
      pure_out(folder_status_out(FolderStatus.overview(
        FolderStatus.unknown_entries(fs, FolderStatus.NotReturned{}), FolderStatus.NoCounts{})))
    case name <> t:
      do IO<Policy.Out>:
        p : Policy.Proc <- folder_status_run(Ops.plan_folder_status(name <> t, fast, modseq))
        return folder_status_out(FolderStatus.count_result(p, fs, fast, modseq))

def folder_status_overrides(checked: Fs(), +caps: List<&2, String>) -> IO(Policy.Out):
  match checked:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m)})
    case Done{Policy.Folders{+fs, _, _, _, _, _}}:
      folder_status_counts(FolderStatus.selectable_names(fs), fs,
        I.has_cap(caps, "LIST-STATUS"), I.has_cap(caps, "CONDSTORE"))

def folder_status_admitted(found: FolderDiscovery()) -> IO(Policy.Out):
  match found:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{FolderStatus.Discovery{caps, fs}}:
      do IO<Policy.Out>:
        checked : Fs() <- folders_overrides(fs)
        folder_status_overrides(checked, caps)

def folder_status_discovered(found: FolderDiscovery()) -> IO(Policy.Out):
  match found:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{FolderStatus.Discovery{+caps, fs}}:
      do IO<Policy.Out>:
        admitted : FolderDiscovery() <- folder_status_roles(I.has_cap(caps, "SPECIAL-USE"), caps, fs)
        folder_status_admitted(admitted)

def t_folder_status() -> IO(Policy.Out):
  do IO<Policy.Out>:
    p : Policy.Proc <- folder_status_run(Ops.plan_folders())
    folder_status_discovered(folder_status_discovery(p, False{}))

def t_folders.choice(counts: Maybe<&2, J.Json>, args: J.Json) -> IO(Policy.Out):
  match counts:
    case None{}:
      t_folders_legacy(args)
    case Some{J.JBool{False{}}}:
      t_folders_legacy(args)
    case Some{J.JBool{True{}}}:
      t_folder_status()
    case _:
      pure_out(Policy.Err{"counts must be a Boolean"})

def arrival_poll_json(out: ArrivalPoll.ResultRows) -> Policy.Out:
  ArrivalPoll.ResultRows{rows, complete} = out
  ok_obj([J.kv("arrivals", J.arr(rows)), J.kv("complete", J.bool(complete))])

def arrival_poll_fallback(retry: Bool, p: Policy.Proc, cps: List<&2, ArrivalPoll.Checkpoint>,
  names: List<&2, String>) -> IO(Policy.Out):
  match retry:
    case True{}:
      do IO<Policy.Out>:
        fallback : Policy.Proc <- folder_status_run(Ops.plan_arrival_poll(names, False{}))
        return arrival_poll_json(ArrivalPoll.result(fallback, False{}, cps))
    case False{}:
      pure_out(arrival_poll_json(ArrivalPoll.result(p, True{}, cps)))

def arrival_poll_run(request: Result<&2, &2, String, List<&2, ArrivalPoll.Checkpoint>>) -> IO(Policy.Out):
  match request:
    case Fail{problem}:
      pure_out(invalid_argument(problem))
    case Done{+cps}:
      +names = ArrivalPoll.folder_names(cps)
      do IO<Policy.Out>:
        +p : Policy.Proc <- folder_status_run(Ops.plan_arrival_poll(names, True{}))
        arrival_poll_fallback(ArrivalPoll.should_fallback(p), p, cps, names)

def t_folders.poll(poll: Maybe<&2, J.Json>, +counts: Maybe<&2, J.Json>, args: J.Json) -> IO(Policy.Out):
  match poll counts:
    case None{} _:
      t_folders.choice(counts, args)
    case Some{request} None{}:
      arrival_poll_run(ArrivalPoll.request(request))
    case Some{_} Some{_}:
      pure_out(invalid_argument("arrival_checkpoints and counts cannot be combined"))

def t_folders(+args: J.Json) -> IO(Policy.Out):
  t_folders.poll(J.get(args, "arrival_checkpoints"), J.get(args, "counts"), args)

# What reads show
# ---------------

# What a read shows: its result, and the messages it shows, in order (none
# when it failed): those of its "messages" list, with the folders a thread
# read has resolved, or the one message mail_get read whole, up to `max`
# bytes. With Jev on, each message gets a jev object (see Read
# annotations).
type Shown is Data:
  Listed{out: Policy.Out, msgs: List<&2, I.Msg>}
  Threaded{out: Policy.Out, msgs: List<&2, I.Msg>, folders: Policy.Folders,
    failure: Maybe<&2, Policy.ToolError>}
  Whole{out: Policy.Out, msg: I.Msg, max: U32, signals: Content.BodySignals,
    attached: List<&2, M.Leaf>, source_otp: OtpRead.Matches}
  Selected{out: Policy.Out, fetched: Jev.Fetched, link_input: Maybe<&2, Screen.SelectedLink>}

def pure_shown(o: Policy.Out) -> IO(Shown):
  IO.pure(Shown, Listed{o, []})

# mail_search
# -----------

def text_key.if(empty: Bool, v: String, key: String -> I.Key) -> List<&2, I.Key>:
  match empty:
    case True{}:
      []
    case False{}:
      [key(v)]

# The search key `key` makes of the string argument `name`, if it is given.
def text_key(args: J.Json, name: String, key: String -> I.Key) -> List<&2, I.Key>:
  +v = Policy.str_arg(args, name, "")
  text_key.if(String.is_empty(v), v, key)

def text_keys(+args: J.Json) -> List<&2, I.Key>:
  List.concat(&2, I.Key, [
    text_key(args, "from", v => I.KFrom{v}),
    text_key(args, "to", v => I.KTo{v}),
    text_key(args, "cc", v => I.KCc{v}),
    text_key(args, "subject", v => I.KSubject{v}),
    text_key(args, "body", v => I.KBody{v}),
    text_key(args, "text", v => I.KText{v})
  ])

def flag_key(value: Maybe<&2, Bool>, yes: I.Key, no: I.Key) -> List<&2, I.Key>:
  match value:
    case None{}:
      []
    case Some{b}:
      [Bool.pick(I.Key, b, yes, no)]

def seen_with_unseen(seen: Maybe<&2, Bool>, +unseen: Bool) -> Keys():
  match seen:
    case None{}:
      Done{[Bool.pick(I.Key, unseen, I.KUnseen{}, I.KSeen{})]}
    case Some{s}:
      Bool.pick(Keys(), Bool.not(Bool.xor(s, unseen)),
        Fail{"\"seen\" and \"unseen\" contradict each other; use opposite values or omit one"},
        Done{[Bool.pick(I.Key, unseen, I.KUnseen{}, I.KSeen{})]})

def seen_keys(seen: Maybe<&2, Bool>, unseen: Maybe<&2, Bool>) -> Keys():
  match unseen:
    case None{}:
      Done{flag_key(seen, I.KSeen{}, I.KUnseen{})}
    case Some{u}:
      seen_with_unseen(seen, u)

def flag_keys(+args: J.Json) -> Keys():
  do Result<&2, &2, String, List<&2, I.Key>>:
    seen : List<&2, I.Key> <- seen_keys(J.as_bool(J.get(args, "seen")),
      J.as_bool(J.get(args, "unseen")))
    return List.concat(&2, I.Key, [seen,
      flag_key(J.as_bool(J.get(args, "flagged")), I.KFlagged{}, I.KUnflagged{}),
      flag_key(J.as_bool(J.get(args, "answered")), I.KAnswered{}, I.KUnanswered{}),
      flag_key(J.as_bool(J.get(args, "draft")), I.KDraft{}, I.KUndraft{})])

def date_key_of(m: Maybe<&2, String>, name: String) -> Keys():
  match m:
    case Some{+d}:
      Done{Bool.pick(List<&2, I.Key>, String.eq(name, "since"), [I.KSince{d}], [I.KBefore{d}])}
    case None{}:
      Fail{"\"" ++ name ++ "\" must be a date like 2026-02-01"}

def date_key.if(empty: Bool, v: String, name: String) -> Keys():
  match empty:
    case True{}:
      Done{[]}
    case False{}:
      date_key_of(I.imap_date(v), name)

# The key of the date argument `name` ("since" or "before"), if it is given.
def date_key(args: J.Json, +name: String) -> Keys():
  +v = Policy.str_arg(args, name, "")
  date_key.if(String.is_empty(v), v, name)

# The search keys; a bad "since" is reported before a bad "before".
def keys_of(+args: J.Json) -> Keys():
  do Result<&2, &2, String, List<&2, I.Key>>:
    since : List<&2, I.Key> <- date_key(args, "since")
    before : List<&2, I.Key> <- date_key(args, "before")
    flags : List<&2, I.Key> <- flag_keys(args)
    return List.concat(&2, I.Key, [text_keys(args), flags, since, before])

def search_answers(known: Maybe<&2, Bool>, unanswered: Bool, args: J.Json)
  -> Result<&2, &2, String, J.Json>:
  match known args:
    case Some{answered} _:
      Bool.pick(Result<&2, &2, String, J.Json>, Bool.xor(answered, unanswered), Done{args},
        Fail{"answered and unanswered contradict each other; use opposite values or omit one"})
    case None{} J.JObj{items}:
      Done{J.JObj{J.JCons{J.kv("answered", J.bool(Bool.not(unanswered))), items}}}
    case _ _:
      Done{args}

def search_answer_alias(value: Maybe<&2, Bool>, +args: J.Json)
  -> Result<&2, &2, String, J.Json>:
  match value:
    case None{}:
      Done{args}
    case Some{unanswered}:
      search_answers(J.as_bool(J.get(args, "answered")), unanswered, args)

def search_atoms(+args: J.Json) -> Keys():
  do Result<&2, &2, String, List<&2, I.Key>>:
    filters : J.Json <- search_answer_alias(J.as_bool(J.get(args, "unanswered")), args)
    legacy : List<&2, I.Key> <- keys_of(filters)
    extra : List<&2, I.Key> <- Query.extra_keys(args)
    return List.append(&2, I.Key, legacy, extra)

def search_branch.put(checked: Query.GroupCheck(), args: J.Json) -> Keys():
  match checked:
    case Done{_}:
      search_atoms(args)
    case Fail{problem}:
      Fail{problem}

def search_branch.key(keys: List<&2, I.Key>) -> Query.Criterion():
  match keys:
    case Nil{}:
      Fail{"each branch must supply a search criterion"}
    case _:
      Done{Query.conjunction(keys)}

def search_branches(xs: List<&2, J.Json>) -> Keys():
  match xs:
    case Nil{}:
      Done{[]}
    case +x <> rest:
      do Result<&2, &2, String, List<&2, I.Key>>:
        branch : List<&2, I.Key> <- search_branch.put(Query.check_group(x), x)
        key : I.Key <- search_branch.key(branch)
        others : List<&2, I.Key> <- search_branches(rest)
        return key <> others

def search_group.put(count: Bool, xs: List<&2, J.Json>, exclude: Bool) -> Keys():
  match count:
    case False{}:
      Fail{"expected 1 to 16 branches"}
    case True{}:
      do Result<&2, &2, String, List<&2, I.Key>>:
        keys : List<&2, I.Key> <- search_branches(xs)
        return [Query.add_negation(Some{exclude}, Query.disjunction(keys))]

def search_group.array(list: Maybe<&2, List<&2, J.Json>>, exclude: Bool) -> Keys():
  match list:
    case Some{+xs}:
      +count = List.length(&2, J.Json, xs)
      search_group.put(Nat.is_le(1n, count) && Nat.is_le(count, 16n), xs, exclude)
    case None{}:
      Fail{"expected an array of branches"}

def search_group(v: Maybe<&2, J.Json>, exclude: Bool) -> Keys():
  match v:
    case None{}:
      Done{[]}
    case _:
      search_group.array(J.as_list(v), exclude)

def search_criteria(+args: J.Json) -> Keys():
  do Result<&2, &2, String, List<&2, I.Key>>:
    query : List<&2, I.Key> <- Query.query_key(J.get(args, "query"))
    atoms : List<&2, I.Key> <- search_atoms(args)
    any : List<&2, I.Key> <- search_group(J.get(args, "any_of"), False{})
    none : List<&2, I.Key> <- search_group(J.get(args, "none_of"), True{})
    return Query.canonical(List.concat(&2, I.Key, [atoms, query, any, none]))

def list_out(folder: String, uidv: Maybe<&2, U32>, total: U32, ms: List<&2, J.Json>) -> Policy.Out:
  ok_obj([
    J.kv("folder", J.str(folder)),
    J.kv("uidvalidity", maybe_num(uidv)),
    J.kv("total", J.num(total)),
    J.kv("messages", J.arr(ms))
  ])

def search_headers.if(
  same: Bool,
  lines: List<&2, I.RLine>,
  folder: String,
  uidv: Maybe<&2, U32>,
  total: U32,
  uids: List<&2, U32>,
  page: List<&2, J.Json>
) -> Shown:
  match same:
    case True{}:
      +ms = newest_first(fetched_msgs(lines, uids, False{}))
      Listed{with_fields(list_out(folder, uidv, total, summaries(ms)), page), ms}
    case False{}:
      Listed{Policy.error(moved_msg(), Policy.StaleUidValidity{}), []}

# The fetch runs in a second session: its EXAMINE must report the same
# UIDVALIDITY as the search, or the UIDs may name other messages.
def search_headers(
  r: Run(),
  folder: String,
  +uidv: Maybe<&2, U32>,
  total: U32,
  uids: List<&2, U32>,
  page: List<&2, J.Json>
) -> Shown:
  match r:
    case Fail{m}:
      Listed{Policy.CodedErr{m}, []}
    case Done{+lines}:
      search_headers.if(same_uidv(uidv, I.ok_code(lines, "UIDVALIDITY")), lines, folder, uidv,
        total, uids, page)

def search_fetch(senders: Bool,
  +uids: List<&2, U32>,
  +folder: String,
  uidv: Maybe<&2, U32>,
  total: U32,
  page: List<&2, J.Json>
) -> IO(Shown):
  match uids:
    case Nil{}:
      pure_shown(with_fields(list_out(folder, uidv, total, []), page))
    case h <> t:
      do IO<Shown>:
        r : Run() <- sender_fetch(senders, Ops.plan_headers(folder, uids))
        return search_headers(r, folder, uidv, total, uids, page)

def search_page.fields(
  bounded: Bool, +more: Bool, binding: String, uidv: U32, selected: List<&2, U32>
) -> List<&2, J.Json>:
  match bounded:
    case False{}:
      [J.kv("has_more", J.bool(more)), J.kv("next_cursor", J.JNull{}),
       J.kv("pagination_unavailable", J.str("search folder and criteria exceed the " ++
         Nat.show(SC.max_binding_chars()) ++ "-character cursor binding limit"))]
    case True{}:
      [J.kv("has_more", J.bool(more)),
       J.kv("next_cursor", SC.next(more, binding, uidv, selected))]

# Advance by the last selected UID even if a message disappears before FETCH.
# Otherwise an empty FETCH could strand a caller on the same page forever.
def search_page(senders: Bool,
  +uids: List<&2, U32>, folder: String, +uidv: Maybe<&2, U32>, total: U32,
  +limit: U32, +binding: String
) -> IO(Shown):
  +selected = SC.newest(uids, U32.to_nat(limit))
  +more = Nat.is_gt(List.length(&2, U32, uids), U32.to_nat(limit))
  page = search_page.fields(SC.fits(binding, SC.max_binding_chars()), more, binding,
    Maybe.default(&2, U32, uidv, 0), selected)
  search_fetch(senders, selected, folder, uidv, total, page)

def search_found.if(senders: Bool,
  same: Bool, +lines: List<&2, I.RLine>, folder: String, limit: U32,
  cursor: SC.Cursor, binding: String
) -> IO(Shown):
  match same:
    case False{}:
      pure_shown(Policy.Err{SC.identity_problem(cursor)})
    case True{}:
      +uids = I.search_uids(lines)
      search_page(senders, SC.eligible(cursor, uids), folder, I.ok_code(lines, "UIDVALIDITY"),
        U32.from_nat(List.length(&2, U32, uids)), limit, binding)

def search_found(senders: Bool,
  r: Run(), folder: String, limit: U32, +cursor: SC.Cursor, binding: String
) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      search_found.if(senders, SC.same(cursor, I.ok_code(lines, "UIDVALIDITY")), lines,
        folder, limit, cursor, binding)

def search_run(senders: Bool,
  +cursor: SC.Cursor, +folder: String, keys: List<&2, I.Key>, limit: U32, binding: String
) -> IO(Shown):
  do IO<Shown>:
    r : Run() <- imap_run(Ops.plan_search_page(folder, keys, cursor))
    search_found(senders, r, folder, limit, cursor, binding)

# mail_get
# --------

def attachment_fields(+name: String, +media: String, size: U32, safe: Bool) -> List<&2, J.Json>:
  Content.risk_fields(Content.attachment(name, media),
    [J.kv("filename", J.str(Content.safe_text.if(safe, name))),
      J.kv("content_type", J.str(media)), J.kv("size", J.num(size))])

def atts_json(xs: List<&2, M.Att>, +safe: Bool) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case M.Att{n, t, s} <> r:
      J.obj(attachment_fields(n, t, s, safe)) <> atts_json(r, safe)

def att_summary.if(message: Bool, base: List<&2, J.Json>, l: M.Leaf) -> J.Json:
  match message:
    case True{}:
      M.Leaf{hs, body} = l
      J.obj(List.append(&2, J.Json, base,
        [J.kv("message", Nested.summary(M.leaf_bytes(hs, body)))]))
    case False{}:
      J.obj(base)

# The attachment list with each attached message's key headers. Attachments
# and the message's file leaves come in the same order (see M.attachment_at).
def atts_summarized(xs: List<&2, M.Att>, ls: List<&2, M.Leaf>, +safe: Bool) -> List<&2, J.Json>:
  match xs ls:
    case Nil{} _:
      []
    case M.Att{n, t, s} <> r Nil{}:
      J.obj(attachment_fields(n, t, s, safe)) <> atts_summarized(r, [], safe)
    case M.Att{n, +t, s} <> r l <> lt:
      att_summary.if(Nested.is_message(t), attachment_fields(n, t, s, safe), l) <>
        atts_summarized(r, lt, safe)

# Without attached_message_headers, the legacy attachment list.
def get_atts(summary: Bool, atts: List<&2, M.Att>, body: String, safe: Bool) -> List<&2, J.Json>:
  match summary:
    case False{}:
      atts_json(atts, safe)
    case True{}:
      atts_summarized(atts, List.filter(~M.Leaf, ~M.is_file, M.message_leaves(body)), safe)

def hidden_json(h: M.Hidden) -> J.Json:
  M.Hidden{tag, bidi, zw} = h
  J.obj([J.kv("tag", J.num(tag)), J.kv("bidi", J.num(bidi)),
    J.kv("zero_width", J.num(zw))])

def hidden_zero(h: M.Hidden) -> Bool:
  M.Hidden{tag, bidi, zw} = h
  U32.is_zero(tag) && U32.is_zero(bidi) && U32.is_zero(zw)

def read_hidden_fields.if(
  clean: Bool,
  subject: M.Hidden,
  body: M.Hidden,
  sender: M.Hidden,
  fields: List<&2, J.Json>
) -> List<&2, J.Json>:
  match clean:
    case True{}:
      fields
    case False{}:
      J.kv("hidden_unicode", J.obj([
        J.kv("subject", hidden_json(subject)),
        J.kv("body", hidden_json(body)),
        J.kv("from", hidden_json(sender))
      ])) <> fields

def read_hidden_fields(
  subject: String,
  body: String,
  sender: String,
  fields: List<&2, J.Json>
) -> List<&2, J.Json>:
  +subject_counts = M.read_hidden_count(subject)
  +body_counts = M.read_hidden_count(body)
  +sender_counts = M.read_hidden_count(sender)
  clean = hidden_zero(subject_counts) && hidden_zero(body_counts) && hidden_zero(sender_counts)
  read_hidden_fields.if(clean, subject_counts, body_counts, sender_counts, fields)

def decoding_fields(info: Maybe<&2, C.TextDecoding>) -> List<&2, J.Json>:
  match info:
    case Some{C.TextDecoding{charset, status}}:
      [J.kv("text_charset", J.str(charset)), J.kv("text_decoding", J.str(C.decoding_name(status)))]
    case None{}:
      []

def get_json.visible(
  visibility: Html.HtmlRead,
  m: I.Msg,
  folder: String,
  uidv: Maybe<&2, U32>,
  max: U32,
  +hs: List<&2, M.Hdr>,
  +read: M.BodyParts,
  summary: Bool,
  +safe: Bool
) -> Policy.Out & Content.BodySignals:
  Html.HtmlRead{+visible, +hidden_bytes, +preheader_bytes, image_labels} = visibility
  I.Msg{uid, flag_values, date, +size, headers, body, _} = m
  M.BodyParts{+p, _, _, _} = read
  M.Parts{+plain, +html, +atts} = p
  +flags = I.Value.texts(flag_values)
  +subject = hdr_text(hs, "subject")
  +text = M.readable_text(p)
  +sender = hdr_text(hs, "from")
  +body_signals = Comparison.body_signals(~Html.label_text, plain, text, html,
    visible, hidden_bytes, image_labels)
  signals = Content.message_fields(subject, sender, body_signals, preheader_bytes)
  shown_text = Bool.pick(String, safe && String.is_empty(plain), visible, text)
  out = ok_obj(List.append(&2, J.Json, Content.safe_view(safe, [
    J.kv("folder", J.str(folder)),
    J.kv("uid", J.num(uid)),
    J.kv("uidvalidity", maybe_num(uidv)),
    J.kv("flags", J.strs(flags)),
    J.kv("seen", J.bool(I.has_attr(flags, "\\Seen"))),
    J.kv("internal_date", J.str(date)),
    J.kv("size", J.num(size)),
    J.kv("truncated", J.bool(U32.is_gt(size, max))),
    J.kv("from", OtpHeader.value("from", sender, M.header(hs, "from"))),
    J.kv("to", hdr_value(hs, "to", "to")),
    J.kv("cc", hdr_value(hs, "cc", "cc")),
    J.kv("reply_to", hdr_value(hs, "reply_to", "reply-to")),
    J.kv("subject", J.str(subject)),
    J.kv("date", hdr_value(hs, "date", "date")),
    J.kv("message_id", J.str(M.header(hs, "message-id"))),
    J.kv("in_reply_to", J.str(M.header(hs, "in-reply-to"))),
    J.kv("references", J.str(M.header(hs, "references"))),
    J.kv("text", J.str(shown_text)),
    J.kv("html", J.str(html)),
    J.kv("html_available", J.bool(Bool.not(String.is_empty(html)))),
    J.kv("attachments", J.arr(get_atts(summary, atts, body, safe)))
  ], visible, html, hidden_bytes, preheader_bytes, atts),
    List.append(&2, J.Json, decoding_fields(M.readable_decoding(read)),
      read_hidden_fields(subject, text, sender,
        Content.fields(signals, Metadata.fields(M.headers(headers), flags))))))
  (out, body_signals)

def msg_body(m: I.Msg) -> String:
  I.Msg{uid, flags, date, size, headers, body, _} = m
  body

# The headers of a whole message.
def body_headers(body: String) -> List<&2, M.Hdr>:
  M.headers(M.head_of(M.split(body)))

def get_json(m: I.Msg, folder: String, uidv: Maybe<&2, U32>, max: U32,
  hs: List<&2, M.Hdr>, +read: M.BodyParts, summary: Bool, safe: Bool
) -> Policy.Out & Content.BodySignals:
  M.BodyParts{M.Parts{_, html, _}, _, _, _} = read
  get_json.visible(Html.read(html), m, folder, uidv, max, hs, read, summary, safe)

# The first FETCH response for `uid` that carries the data fetched (see
# has_data): a server may also send unsolicited FETCHes, such as FLAGS alone.
def with_uid(ms: List<&2, I.Msg>, +uid: U32, +whole: Bool) -> List<&2, I.Msg>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      Bool.pick(List<&2, I.Msg>, U32.is_eq(msg_uid(m), uid) && has_data(m, whole), [m],
        with_uid(t, uid, whole))

def no_message(uid: U32, folder: String) -> String:
  "no message with UID " ++ U32.show(uid) ++ " in " ++ folder

def safe_otp_evidence(safe: Bool, hs: List<&2, M.Hdr>, read: M.BodyParts) -> OtpRead.Matches:
  match safe:
    case True{}:
      M.BodyParts{+parts, _, _, _} = read
      M.Parts{_, html, _} = parts
      subject = Otp.scan(hdr_text(hs, "subject"), False{}, True{})
      OtpRead.body(subject, M.readable_text(parts), html, True{}, OtpRead.empty())
    case False{}:
      OtpRead.empty()

def get_msg.whole(output: Policy.Out & Content.BodySignals, msg: I.Msg, max: U32,
  attached: List<&2, M.Leaf>, source_otp: OtpRead.Matches) -> Shown:
  (out, signals) = output
  Whole{out, msg, max, signals, attached, source_otp}

def get_msg(
  ms: List<&2, I.Msg>,
  folder: String,
  uid: U32,
  uidv: Maybe<&2, U32>,
  +max: U32,
  summary: Bool,
  +safe: Bool
) -> Shown:
  match ms:
    case Nil{}:
      Listed{Policy.Err{no_message(uid, folder)}, []}
    case +m <> t:
      +body = msg_body(m)
      +leaves = M.message_leaves(body)
      +read = M.parts_kept(leaves, True{})
      +hs = body_headers(body)
      get_msg.whole(get_json(m, folder, uidv, max, hs, read, summary, safe),
        m, max, List.filter(~M.Leaf, ~OtpRead.is_attached, leaves), safe_otp_evidence(safe, hs, read))

def get_out(r: Run(), folder: String, +uid: U32, max: U32, summary: Bool, safe: Bool) -> Shown:
  match r:
    case Fail{m}:
      Listed{Policy.CodedErr{m}, []}
    case Done{+lines}:
      get_msg(fetched_msgs(lines, [uid], True{}), folder, uid,
        I.ok_code(lines, "UIDVALIDITY"), max, summary, safe)

# The one UID a tool that reads a single message is given.
def single_uid(u: Uids(), tool: String) -> Result<&2, &2, String, U32>:
  match u:
    case Done{uid <> Nil{}}:
      Done{uid}
    case Done{xs}:
      Fail{tool ++ " reads one message: pass a single \"uid\""}
    case Fail{m}:
      Fail{m}

# Read refusals explain that UIDs can also belong to another folder, rather
# than describing a change that these read-only plans never attempted.
def checked_read.refusal(r: Run()) -> Run():
  match r:
    case Fail{Policy.ToolError{_, Policy.StaleUidValidity{}, _}}:
      Fail{Policy.error_detail("the folder changed, or these UIDs came from another folder: " ++
        "pass the folder they were read from", Policy.StaleUidValidity{})}
    case _:
      r

# Without a supplied identity, preserve errors as well as successful output.
def checked_read(r: Run(), uidv: Maybe<&2, U32>) -> Run():
  match uidv:
    case None{}:
      r
    case Some{v}:
      checked_read.refusal(r)

# A supplied value that cannot be a mailbox identity must never turn into
# the absent case, even when it passes the schema's integer type check.
def read_uidv.value(n: Maybe<&2, U32>) -> Result<&2, &2, String, Maybe<&2, U32>>:
  match n:
    case Some{v}:
      Done{Some{v}}
    case None{}:
      Fail{"\"uidvalidity\" must be an integer from 1 to 4294967295"}

def read_uidv(m: Maybe<&2, J.Json>) -> Result<&2, &2, String, Maybe<&2, U32>>:
  match m:
    case None{}:
      Done{None{}}
    case Some{v}:
      read_uidv.value(positive(J.as_u32(Some{v})))

def get_uid(u: Result<&2, &2, String, U32>, +folder: String, +max: U32,
  v: Result<&2, &2, String, Maybe<&2, U32>>, summary: Bool, safe: Bool) -> IO(Shown):
  match u v:
    case Done{+uid} Done{+uidv}:
      do IO<Shown>:
        r : Run() <- imap_run(Ops.plan_get_checked(folder, uid, max, uidv))
        return get_out(checked_read(r, uidv), folder, uid, max, summary, safe)
    case Fail{m} _:
      pure_shown(invalid_argument(m))
    case _ Fail{m}:
      pure_shown(invalid_argument(m))

# Explicit selected reads leave the legacy whole-message rendering unchanged.
def part_metadata.first(ms: List<&2, I.Msg>) -> Result<&2, &2, String, List<&2, Part.Part>>:
  match ms:
    case Nil{}:
      Fail{"no BODYSTRUCTURE for the requested UID"}
    case I.Msg{id, flags, date, size, headers, body, st} <> t:
      Part.parts(st)

def part_metadata.present(m: I.Msg) -> Bool:
  match m:
    case I.Msg{id, flags, date, size, headers, body, I.VList{xs}}:
      True{}
    case _:
      False{}

def part_metadata.filter(ms: List<&2, I.Msg>, +uid: U32) -> List<&2, I.Msg>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      List.filter.put(I.Msg, m, part_metadata.filter(t, uid),
        U32.is_eq(msg_uid(m), uid) && part_metadata.present(m))

def part_metadata(lines: List<&2, I.RLine>, uid: U32)
  -> Result<&2, &2, String, List<&2, Part.Part>>:
  part_metadata.first(part_metadata.filter(I.fetched(lines), uid))

def part_found(p: Maybe<&2, Part.Part>) -> Result<&2, &2, String, Part.Part>:
  match p:
    case Some{p}:
      Done{p}
    case None{}:
      Fail{"no matching MIME section"}

def part_json(p: Part.Part) -> J.Json:
  Part.Part{+path, +ct, +cd, +encoding, +size} = p
  J.obj([J.kv("section", J.str(I.section_str(path))),
    J.kv("content_type", J.str(ct)), J.kv("filename", J.str(M.file_name(ct, cd))),
    J.kv("transfer_encoding", J.str(encoding)), J.kv("encoded_size", J.num(size)),
    J.kv("attachment", J.bool(Part.is_file(Part.Part{path, ct, cd, encoding, size})))])

def parts_json(ps: List<&2, Part.Part>) -> List<&2, J.Json>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      part_json(p) <> parts_json(t)

def section_lines.identity(valid: Bool, lines: List<&2, I.RLine>) -> Run():
  match valid:
    case False{}: Fail{Policy.error_detail(stale_msg(), Policy.StaleUidValidity{})}
    case True{}: Done{lines}

def section_lines(r: Run(), uidv: U32) -> Run():
  match r:
    case Fail{e}: Fail{e}
    case Done{+lines}:
      section_lines.identity(uidv_is(I.ok_code(lines, "UIDVALIDITY"), uidv), lines)

# One discovery validator serves metadata listing and selected content reads.
def part_listed(r: Run(), uid: U32, uidv: U32)
  -> Result<&2, &2, Policy.ToolError, List<&2, Part.Part>>:
  do Result<&2, &2, Policy.ToolError, List<&2, Part.Part>>:
    lines : List<&2, I.RLine> <- section_lines(r, uidv)
    Policy.classify_result(List<&2, Part.Part>, part_metadata(lines, uid), Policy.Unclassified{})

def part_discovered(r: Run(), uid: U32, uidv: U32, wanted: String)
  -> Result<&2, &2, Policy.ToolError, Part.Part>:
  do Result<&2, &2, Policy.ToolError, Part.Part>:
    ps : List<&2, Part.Part> <- part_listed(r, uid, uidv)
    Policy.classify_result(Part.Part, part_found(Part.select(ps, wanted)), Policy.Unclassified{})

def part_same(a: Part.Part, b: Part.Part) -> Bool:
  Part.Part{ap, ac, ad, ae, az} = a
  Part.Part{bp, bc, bd, be, bz} = b
  String.eq(I.section_str(ap), I.section_str(bp)) && String.eq(ac, bc) &&
    String.eq(ad, bd) && String.eq(ae, be) && U32.is_eq(az, bz)

def part_raw(v: Maybe<&2, String>) -> Result<&2, &2, String, String>:
  match v:
    case Some{s}:
      Done{s}
    case None{}:
      Fail{"missing selected section or unexpected partial origin"}

type PartReply is Data:
  PartReply{messages: List<&2, I.Msg>, values: List<&2, List<&2, I.Value>>}

def part_tokens(lines: List<&2, I.RLine>) -> List<&2, List<&2, I.Value>>:
  match lines:
    case Nil{}:
      []
    case I.RLine{text, lits} <> rest:
      I.tokens(String.drop(text, 2n), lits) <> part_tokens(rest)

def part_prepare(r: Run(), uidv: U32) -> Result<&2, &2, Policy.ToolError, PartReply>:
  do Result<&2, &2, Policy.ToolError, PartReply>:
    +lines : List<&2, I.RLine> <- section_lines(r, uidv)
    return PartReply{I.fetched(lines), part_tokens(lines)}

def part_values(vs: List<&2, List<&2, I.Value>>, +uid: U32, +key: String) ->
  Maybe<&2, String>:
  match vs:
    case Nil{}:
      None{}
    case row <> rest:
      Part.fetched.put(Part.response(row, uid, key), part_values(rest, uid, key))

type SectionBytes is Data:
  SectionBytes{bytes: String, transfer_covered: Bool}

def section_bytes(part: SectionBytes) -> String:
  SectionBytes{bytes, _} = part
  bytes

def part_prepared.read(reply: PartReply, +uid: U32, +p: Part.Part, max: U32)
  -> Result<&2, &2, String, SectionBytes>:
  PartReply{messages, values} = reply
  Part.Part{_, ct, _, encoding, _} = p
  do Result<&2, &2, String, SectionBytes>:
    ps : List<&2, Part.Part> <- part_metadata.first(part_metadata.filter(messages, uid))
    current : Part.Part <- part_found(Part.select(ps, I.section_str(Part.path(p))))
    Part.check(part_same(p, current), "MIME section metadata changed between sessions")
    +raw : String <- part_raw(part_values(values, uid,
      "BODY[" ++ I.section_str(Part.path(p)) ++ "]<0>"))
    bytes : String <- Part.decode(p, raw, max)
    return SectionBytes{bytes, Bool.not(String.eq(M.media_type(ct), "text/html") &&
      String.eq(encoding, "quoted-printable")) || Part.qp_complete(raw)}

def part_prepared.covered(r: Result<&2, &2, Policy.ToolError, PartReply>, uid: U32, p: Part.Part, max: U32)
  -> Result<&2, &2, Policy.ToolError, SectionBytes>:
  do Result<&2, &2, Policy.ToolError, SectionBytes>:
    reply : PartReply <- r
    Policy.classify_result(SectionBytes, part_prepared.read(reply, uid, p, max), Policy.Unclassified{})

def part_prepared.bytes(r: Result<&2, &2, Policy.ToolError, SectionBytes>)
  -> Result<&2, &2, Policy.ToolError, String>:
  match r:
    case Done{part}:
      Done{section_bytes(part)}
    case Fail{why}:
      Fail{why}

def part_prepared(r: Result<&2, &2, Policy.ToolError, PartReply>, uid: U32, p: Part.Part, max: U32)
  -> Result<&2, &2, Policy.ToolError, String>:
  part_prepared.bytes(part_prepared.covered(r, uid, p, max))

def part_bytes(r: Run(), uid: U32, uidv: U32, p: Part.Part, max: U32)
  -> Result<&2, &2, Policy.ToolError, String>:
  part_prepared(part_prepare(r, uidv), uid, p, max)

def part_content.fields(decoded: Maybe<&2, C.Decoded>, bytes: String) -> List<&2, J.Json>:
  match decoded:
    case Some{C.Decoded{text, info}}:
      J.kv("content", J.str(text)) <> J.kv("content_encoding", J.str("text")) <>
        decoding_fields(Some{info})
    case None{}:
      [J.kv("content", J.str(C.b64_encode(bytes, False{}))),
        J.kv("content_encoding", J.str("base64"))]

def part_content(p: Part.Part, folder: String, uid: U32, uidv: U32, bytes: String,
  decoded: Maybe<&2, C.Decoded>) -> Policy.Out:
  Part.Part{path, ct, _, _, _} = p
  ok_obj(List.append(&2, J.Json,
    [J.kv("folder", J.str(folder)), J.kv("uid", J.num(uid)),
      J.kv("uidvalidity", J.num(uidv)), J.kv("section", J.str(I.section_str(path))),
      J.kv("content_type", J.str(ct)), J.kv("complete", J.bool(True{})),
      J.kv("scope", J.str("selected_part")), J.kv("message_complete", J.bool(False{}))],
    part_content.fields(decoded, bytes)))

def part_get.decoded(is_text: Bool, ct: String, bytes: String) -> Maybe<&2, C.Decoded>:
  match is_text:
    case True{}:
      Some{M.leaf.decoded(ct, bytes)}
    case False{}:
      None{}

# The whole message was not read: Jev may annotate only the selected text,
# marked partial, plus independently fetched parent headers and metadata.
def part_get.shown(
  r: Result<&2, &2, Policy.ToolError, SectionBytes>, ms: List<&2, I.Msg>, +p: Part.Part,
  folder: String, uid: U32, uidv: U32
) -> Shown:
  match r ms:
    case Fail{why} _:
      Listed{Policy.CodedErr{why}, []}
    case _ Nil{}:
      Listed{Policy.error("missing selected message metadata", Policy.Unclassified{}), []}
    case Done{SectionBytes{+bytes, transfer_covered}} +m <> t:
      I.Msg{_, _, _, _, _, _, structure} = m
      Part.Part{path, +ct, _, _, _} = p
      +section = I.section_str(path)
      +media = M.main_value(ct)
      +decoded = part_get.decoded(String.starts_with(media, "text/"), ct, bytes)
      text = Jev.selected_text(section, String.eq(media, "text/html"), decoded)
      Selected{part_content(p, folder, uid, uidv, bytes, decoded),
        Jev.Fetched{Jev.facts_of(m), text, 0},
        Some{Screen.SelectedLink{structure, section, media, decoded, transfer_covered}}}

def part_get.fetched(r: Run(), +p: Part.Part, folder: String,
  +uid: U32, +uidv: U32, max: U32) -> Shown:
  match r:
    case Fail{why}:
      Listed{Policy.CodedErr{why}, []}
    case Done{+lines}:
      part_get.shown(part_prepared.covered(part_prepare(Done{lines}, uidv), uid, p, max),
        part_metadata.filter(I.fetched(lines), uid), p, folder, uid, uidv)

def part_get.fetch(senders: Bool, r: Result<&2, &2, Policy.ToolError, Part.Part>, +folder: String,
  +uid: U32, +uidv: U32, +max: U32) -> IO(Shown):
  match r:
    case Fail{why}:
      pure_shown(Policy.CodedErr{why})
    case Done{+p}:
      do IO<Shown>:
        lines : Run() <- sender_fetch(senders, Ops.plan_part(folder, uid, uidv, Part.path(p), max))
        return part_get.fetched(lines, p, folder, uid, uidv, max)

def part_get.list(r: Result<&2, &2, Policy.ToolError, List<&2, Part.Part>>,
  folder: String, uid: U32, uidv: U32) -> Policy.Out:
  match r:
    case Fail{why}:
      Policy.CodedErr{why}
    case Done{ps}:
      ok_obj([J.kv("folder", J.str(folder)), J.kv("uid", J.num(uid)),
        J.kv("uidvalidity", J.num(uidv)), J.kv("parts", J.arr(parts_json(ps)))])

def part_get.after(senders: Bool, list: Bool, r: Run(), +folder: String, +uid: U32, +uidv: U32,
  wanted: String, max: U32) -> IO(Shown):
  match list:
    case True{}:
      pure_shown(part_get.list(part_listed(r, uid, uidv), folder, uid, uidv))
    case False{}:
      part_get.fetch(senders, part_discovered(r, uid, uidv, wanted), folder, uid, uidv, max)

def part_get.run(senders: Bool, list: Bool, +folder: String, +uid: U32, uidv: U32,
  wanted: String, max: U32) -> IO(Shown):
  do IO<Shown>:
    r : Run() <- imap_run(Ops.plan_parts(folder, uid))
    part_get.after(senders, list, r, folder, uid, uidv, wanted, max)

def part_get(senders: Bool, u: Result<&2, &2, String, U32>, folder: String, uidv: U32,
  +wanted: String, max: U32) -> IO(Shown):
  match u uidv:
    case Fail{why} _:
      pure_shown(Policy.error(why, Policy.InvalidArgument{}))
    case _ 0:
      pure_shown(Policy.error(uidv_missing(), Policy.InvalidArgument{}))
    case Done{uid} _:
      part_get.run(senders, String.eq(wanted, "list"), folder, uid, uidv, wanted, max)

def t_get.if(senders: Bool, whole: Bool, safe: Bool, +args: J.Json, max: U32,
  wanted: String, summary: Bool)
  -> IO(Shown):
  match whole safe:
    case True{} _:
      get_uid(single_uid(uids_arg(args), "mail_get"), folder_arg(args), max,
        read_uidv(J.get(args, "uidvalidity")), summary, safe)
    case False{} True{}:
      pure_shown(invalid_argument("view=safe requires a whole-message read without section"))
    case False{} False{}:
      part_get(senders, single_uid(uids_arg(args), "mail_get"), folder_arg(args), uidv_arg(args),
        wanted, max)

def t_get.legacy(senders: Bool, +args: J.Json, summary: Bool) -> IO(Shown):
  +wanted = Policy.str_arg(args, "section", "")
  t_get.if(senders, String.is_empty(wanted), String.eq(Policy.str_arg(args, "view", ""), "safe"), args,
    clamp(u32_arg(args, "max_bytes", 262144), 1024, 16777216), wanted, summary)

def nested_content(r: Result<&2, &2, String, J.Json>, p: Part.Part,
  folder: String, uid: U32, uidv: U32) -> Policy.Out:
  match r:
    case Fail{why}:
      Policy.error(why, Policy.Unclassified{})
    case Done{node}:
      Part.Part{path, ct, cd, encoding, size} = p
      ok_obj([J.kv("folder", J.str(folder)), J.kv("uid", J.num(uid)),
        J.kv("uidvalidity", J.num(uidv)), J.kv("section", J.str(I.section_str(path))),
        J.kv("content_type", J.str(ct)), J.kv("complete", J.bool(True{})),
        J.kv("scope", J.str("selected_part")), J.kv("message_complete", J.bool(False{})),
        J.kv("content", node), J.kv("content_encoding", J.str("message"))])

def nested_get.shown(r: Result<&2, &2, Policy.ToolError, String>, ms: List<&2, I.Msg>,
  +p: Part.Part, folder: String, uid: U32, uidv: U32) -> Shown:
  match r ms:
    case Fail{why} _:
      Listed{Policy.CodedErr{why}, []}
    case _ Nil{}:
      Listed{Policy.error("missing selected message metadata", Policy.Unclassified{}), []}
    case Done{bytes} m <> t:
      text = Jev.selected_text(I.section_str(Part.path(p)), False{}, None{})
      Selected{nested_content(Nested.view(bytes), p, folder, uid, uidv),
        Jev.Fetched{Jev.facts_of(m), text, 0}, None{}}

def nested_get.fetched(r: Run(), +p: Part.Part, folder: String,
  +uid: U32, +uidv: U32, max: U32) -> Shown:
  match r:
    case Fail{why}:
      Listed{Policy.CodedErr{why}, []}
    case Done{+lines}:
      nested_get.shown(part_bytes(Done{lines}, uid, uidv, p, max),
        part_metadata.filter(I.fetched(lines), uid), p, folder, uid, uidv)

def nested_get.message(+p: Part.Part) -> Result<&2, &2, String, Part.Part>:
  Part.Part{path, ct, cd, encoding, size} = p
  do Result<&2, &2, String, Part.Part>:
    Part.check(Nested.is_message(M.main_value(ct)),
      "nested_message requires a message/rfc822 or message/global section")
    return p

def nested_get.discovered(r: Run(), uid: U32, uidv: U32, wanted: String)
  -> Result<&2, &2, Policy.ToolError, Part.Part>:
  do Result<&2, &2, Policy.ToolError, Part.Part>:
    p : Part.Part <- part_discovered(r, uid, uidv, wanted)
    Policy.classify_result(Part.Part, nested_get.message(p), Policy.Unclassified{})

def nested_get.fetch(senders: Bool, r: Result<&2, &2, Policy.ToolError, Part.Part>, +folder: String,
  +uid: U32, +uidv: U32, +max: U32) -> IO(Shown):
  match r:
    case Fail{why}:
      pure_shown(Policy.CodedErr{why})
    case Done{+p}:
      do IO<Shown>:
        lines : Run() <- sender_fetch(senders, Ops.plan_part(folder, uid, uidv, Part.path(p), max))
        return nested_get.fetched(lines, p, folder, uid, uidv, max)

def nested_get(senders: Bool, u: Result<&2, &2, String, U32>, +folder: String, +uidv: U32,
  wanted: String, max: U32) -> IO(Shown):
  match u uidv:
    case Fail{why} _:
      pure_shown(Policy.error(why, Policy.InvalidArgument{}))
    case _ 0:
      pure_shown(Policy.error(uidv_missing(), Policy.InvalidArgument{}))
    case Done{+uid} _:
      do IO<Shown>:
        lines : Run() <- imap_run(Ops.plan_parts(folder, uid))
        nested_get.fetch(senders, nested_get.discovered(lines, uid, uidv, wanted),
          folder, uid, uidv, max)

def nested_section(s: String, start: Bool, ok: Bool) -> Bool:
  match s start ok:
    case _ _ False{}:
      False{}
    case SNil{} _ True{}:
      Bool.not(start)
    case SCon{c, t} True{} True{}:
      nested_section(t, False{}, M.char_in(c, "123456789"))
    case SCon{'.', t} False{} True{}:
      nested_section(t, True{}, True{})
    case SCon{c, t} False{} True{}:
      nested_section(t, False{}, M.char_in(c, "0123456789"))

def nested_projection(value: Maybe<&2, J.Json>) -> Bool:
  match value:
    case None{}:
      True{}
    case Some{J.JStr{"full"}}:
      True{}
    case _:
      False{}

def nested_request.option(option: Maybe<&2, J.Json>, +args: J.Json)
  -> Result<&2, &2, String, Bool>:
  match option:
    case None{}:
      Done{False{}}
    case Some{J.JBool{False{}}}:
      Done{False{}}
    case Some{J.JBool{True{}}}:
      do Result<&2, &2, String, Bool>:
        Part.check(Bool.not(String.eq(Policy.str_arg(args, "view", ""), "safe")),
          "view=safe requires a whole-message read without section")
        Part.check(nested_section(Policy.str_arg(args, "section", ""), True{}, True{}),
          "nested_message requires a canonical numeric section")
        Part.check(nested_projection(J.get(args, "projection")),
          "nested_message supports only projection=full")
        Part.check(U32.is_gt(uidv_arg(args), 0), uidv_missing())
        return True{}
    case _:
      Fail{"nested_message must be a boolean"}

def nested_request(+args: J.Json) -> Result<&2, &2, String, Bool>:
  nested_request.option(J.get(args, "nested_message"), args)

def t_get.nested(senders: Bool, mode: Result<&2, &2, String, Bool>, +args: J.Json, summary: Bool)
  -> IO(Shown):
  match mode:
    case Fail{why}:
      pure_shown(Policy.error(why, Policy.InvalidArgument{}))
    case Done{False{}}:
      t_get.legacy(senders, args, summary)
    case Done{True{}}:
      nested_get(senders, single_uid(uids_arg(args), "mail_get"), folder_arg(args), uidv_arg(args),
        Policy.str_arg(args, "section", ""),
        clamp(u32_arg(args, "max_bytes", 262144), 1024, 16777216))

# attached_message_headers adds key headers to attached-message entries of
# a whole-message read. Absent or false keeps the legacy attachment list.
def summary_request.option(option: Maybe<&2, J.Json>, +args: J.Json)
  -> Result<&2, &2, String, Bool>:
  match option:
    case None{}:
      Done{False{}}
    case Some{J.JBool{False{}}}:
      Done{False{}}
    case Some{J.JBool{True{}}}:
      do Result<&2, &2, String, Bool>:
        Part.check(String.is_empty(Policy.str_arg(args, "section", "")),
          "attached_message_headers requires a whole-message read without section")
        return True{}
    case _:
      Fail{"attached_message_headers must be a boolean"}

def t_get.summary(senders: Bool, r: Result<&2, &2, String, Bool>, +args: J.Json) -> IO(Shown):
  match r:
    case Fail{why}:
      pure_shown(invalid_argument(why))
    case Done{summary}:
      t_get.nested(senders, nested_request(args), args, summary)

def t_get.view(senders: Bool, view: Maybe<&2, J.Json>, +args: J.Json) -> IO(Shown):
  match view:
    case None{}:
      t_get.summary(senders, summary_request.option(J.get(args, "attached_message_headers"), args), args)
    case Some{J.JStr{"safe"}}:
      t_get.summary(senders, summary_request.option(J.get(args, "attached_message_headers"), args), args)
    case _:
      pure_shown(invalid_argument("view must be safe"))

def t_get(senders: Bool, +args: J.Json) -> IO(Shown):
  t_get.view(senders, J.get(args, "view"), args)

# mail_get_new
# ------------

def above(xs: List<&2, U32>, +since: U32) -> List<&2, U32>:
  match xs:
    case Nil{}:
      []
    case +x <> t:
      List.filter.put(U32, x, above(t, since), U32.is_gt(x, since))

def last_or(xs: List<&2, U32>, d: U32) -> U32:
  Maybe.default(&2, U32, List.last(&2, U32, xs), d)

def new_out(
  folder: String,
  uidv: U32,
  changed: Bool,
  next: U32,
  more: Bool,
  ms: List<&2, J.Json>
) -> Policy.Out:
  ok_obj([
    J.kv("folder", J.str(folder)),
    J.kv("uidvalidity", J.num(uidv)),
    J.kv("uidvalidity_changed", J.bool(changed)),
    J.kv("next_since_uid", J.num(next)),
    J.kv("has_more", J.bool(more)),
    J.kv("messages", J.arr(ms))
  ])

def new_now.code.number(n: Maybe<&2, U32>, raw: String) -> Maybe<&2, U32>:
  match n:
    case Some{+v}:
      Bool.pick(Maybe<&2, U32>, U32.is_gt(v, 0) && String.eq(raw, U32.show(v)), Some{v},
        None{})
    case None{}:
      None{}

def new_now.code.value(+raw: String) -> Maybe<&2, U32>:
  new_now.code.number(U32.read(raw), raw)

def new_now.code(lines: List<&2, I.RLine>, name: String) -> Maybe<&2, U32>:
  Maybe.bind(&2, String, U32, I.ok_code_text(lines, name),
    raw => new_now.code.value(raw))

def new_now.codes(next: Maybe<&2, U32>, uidv: Maybe<&2, U32>, folder: String) -> Policy.Out:
  match next uidv:
    case None{} _:
      Policy.Err{"EXAMINE did not report a valid UIDNEXT; no checkpoint was created"}
    case Some{n} None{}:
      Policy.Err{"EXAMINE did not report a valid UIDVALIDITY; no checkpoint was created"}
    case Some{n} Some{v}:
      new_out(folder, v, False{}, (n - 1 : U32), False{}, [])

def new_now(r: Run(), folder: String) -> Policy.Out:
  match r:
    case Fail{m}:
      Policy.CodedErr{m}
    case Done{+lines}:
      new_now.codes(new_now.code(lines, "UIDNEXT"), new_now.code(lines, "UIDVALIDITY"), folder)

# An explicit empty string is fetched data; NIL is absent data (RFC 9051 4.5).
# Keep this compatibility path separate from the normal nonempty FETCH path.
def new_empty.value(v: I.Value) -> Bool:
  match v:
    case I.VStr{s}:
      String.is_empty(s)
    case _:
      False{}

def new_empty.uid(v: I.Value) -> Bool:
  match v:
    case I.VAtom{+s}:
      Maybe.is_some(&2, U32, new_now.code.number(U32.read(s), s))
    case _:
      False{}

# Match the requested field set, not one provider's order or quoting.
# Every expected name must occur once, with no additional nonempty names.
def new_empty.name(+s: String) -> String:
  Bool.pick(String, String.starts_with(s, "\"") && String.ends_with(s, "\""),
    String.reverse(String.drop(String.reverse(String.drop(s, 1n)), 1n)), s)

def new_empty.words(parts: List<&2, String>) -> List<&2, String>:
  match parts:
    case Nil{}:
      []
    case +h <> t:
      List.filter.put(String, new_empty.name(h), new_empty.words(t), Bool.not(String.is_empty(h)))

def new_empty.count(+name: String, parts: List<&2, String>) -> Nat:
  match parts:
    case Nil{}:
      0n
    case h <> t:
      Nat.add(Bool.pick(Nat, String.eq(name, h), 1n, 0n), new_empty.count(name, t))

def new_empty.names(+parts: List<&2, String>, expected: List<&2, String>) -> Bool:
  match expected:
    case Nil{}:
      True{}
    case h <> t:
      Nat.is_eq(new_empty.count(h, parts), 1n) && new_empty.names(parts, t)

def new_empty.same_names(+parts: List<&2, String>, +expected: List<&2, String>) -> Bool:
  Nat.is_eq(List.length(&2, String, parts), List.length(&2, String, expected)) &&
    new_empty.names(parts, expected)

def new_empty.section_list(+s: String, fields: String) -> Bool:
  String.starts_with(s, "(") && String.ends_with(s, ")]") &&
    new_empty.same_names(new_empty.words(String.split(
      String.reverse(String.drop(String.reverse(String.drop(s, 1n)), 2n)), ' ')),
      String.split(fields, ' '))

def new_empty.section.if(bounded: Bool, +key: String, fields: String) -> Bool:
  match bounded:
    case True{}:
      String.starts_with(key, "BODY[HEADER.FIELDS ") &&
        new_empty.section_list(String.trim_start(String.drop(key, 19n)), fields)
    case False{}:
      False{}

def header_section_matches(+key: String, fields: String) -> Bool:
  # Bound normalization even for a hostile, space-heavy raw section key.
  new_empty.section.if(Nat.is_le(String.length(String.take(key, 1025n)), 1024n), key, fields)

def new_empty.pairs(+senders: Bool,
  vs: List<&2, I.Value>,
  +uid: Bool,
  +header: Bool
) -> Bool:
  match vs:
    case Nil{}:
      uid && header
    case I.VAtom{k} <> +v <> rest:
      +key = String.to_upper(k)
      +is_uid = String.eq(key, "UID")
      +is_header = String.starts_with(key, "BODY[HEADER")
      valid = Bool.pick(Bool, is_uid, Bool.not(uid) && new_empty.uid(v),
        Bool.not(is_header) || (Bool.not(header) && new_empty.value(v) &&
          header_section_matches(key, Bool.pick(String, senders,
            I.sender_header_fields(), I.header_fields()))))
      valid && new_empty.pairs(senders, rest, uid || is_uid, header || is_header)
    case _:
      False{}

def new_empty.msg(senders: Bool, vs: List<&2, I.Value>) -> List<&2, I.Msg>:
  match vs:
    case I.VAtom{+n} <> I.VAtom{f} <> I.VList{+items} <> Nil{}:
      I.msg_of.if(String.eq(String.to_upper(f), "FETCH") &&
        Maybe.is_some(&2, U32, new_now.code.number(U32.read(n), n)) &&
        new_empty.pairs(senders, items, False{}, False{}), items)
    case _:
      []

def new_empty.tokens(senders: Bool, t: I.Tokenizer) -> List<&2, I.Msg>:
  match t:
    case I.Tokenizer{I.TPlain{}, vs <> Nil{}, Nil{}}:
      new_empty.msg(senders, List.reverse(&2, I.Value, vs))
    case _:
      []

def new_empty.line(senders: Bool, untagged: Bool, text: String, lits: List<&2, String>) -> List<&2, I.Msg>:
  match untagged:
    case True{}:
      new_empty.tokens(senders, I.tokens.go(String.drop(text, 2n), I.Tokenizer{I.TPlain{}, [[]], lits}))
    case False{}:
      []

def new_empty.lines(+senders: Bool, lines: List<&2, I.RLine>) -> List<&2, I.Msg>:
  match lines:
    case Nil{}:
      []
    case I.RLine{+text, lits} <> t:
      List.append(&2, I.Msg, new_empty.line(senders, String.starts_with(text, "* "), text, lits),
        new_empty.lines(senders, t))

def new_empty.unique(ms: List<&2, I.Msg>, +seen: List<&2, U32>) -> List<&2, I.Msg>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      +u = msg_uid(m)
      List.filter.put(I.Msg, m, new_empty.unique(t, u <> seen), Bool.not(uid_in(u, seen)))

# Only tokenize empty-header candidates when a requested UID is missing.
# A separate branch avoids evaluating the fallback on the complete path.
def new_messages.finish(senders: Bool,
  missing: List<&2, U32>,
  +lines: List<&2, I.RLine>,
  +uids: List<&2, U32>,
  +ms: List<&2, I.Msg>
) -> List<&2, I.Msg>:
  match missing:
    case Nil{}:
      ms
    case _:
      oldest_first(List.append(&2, I.Msg, ms,
        new_empty.unique(requested(new_empty.lines(senders, lines), uids), msg_uids(ms))))

# Keep the post-fallback missing set with the messages for cursor validation.
type NewCoverage is Data:
  NewCoverage{messages: List<&2, I.Msg>, missing: List<&2, U32>}

def new_messages.coverage_finish(senders: Bool,
  missing: List<&2, U32>, +lines: List<&2, I.RLine>,
  +uids: List<&2, U32>, +ms: List<&2, I.Msg>
) -> NewCoverage:
  match missing:
    case Nil{}:
      NewCoverage{ms, []}
    case _:
      +all = new_messages.finish(senders, missing, lines, uids, ms)
      NewCoverage{all, unseen(uids, msg_uids(all))}

def new_messages.coverage(senders: Bool, +lines: List<&2, I.RLine>, +uids: List<&2, U32>) -> NewCoverage:
  +ms = fetched_msgs(lines, uids, False{})
  new_messages.coverage_finish(senders, unseen(uids, msg_uids(ms)), lines, uids, ms)

# Brief computes the missing set once to select the fallback, then checks
# exact UID sequence equality; it does not need a post-fallback missing set.
def new_messages(senders: Bool, +lines: List<&2, I.RLine>, +uids: List<&2, U32>) -> List<&2, I.Msg>:
  +ms = fetched_msgs(lines, uids, False{})
  new_messages.finish(senders, unseen(uids, msg_uids(ms)), lines, uids, ms)

# Incomplete FETCH data must not publish a cursor past an unreturned UID.
# A retry searches again, so a message expunged between sessions cannot stall it.
def new_headers.complete(
  missing: List<&2, U32>,
  +ms: List<&2, I.Msg>,
  folder: String,
  uidv: U32,
  next: U32,
  more: Bool
) -> Shown:
  match missing:
    case Nil{}:
      Listed{new_out(folder, uidv, False{}, next, more, summaries(ms)), ms}
    case h <> t:
      Listed{Policy.Err{"FETCH did not return every requested message; retry the same checkpoint"}, []}

def new_headers.coverage(coverage: NewCoverage, folder: String, uidv: U32,
  next: U32, more: Bool) -> Shown:
  NewCoverage{ms, missing} = coverage
  new_headers.complete(missing, ms, folder, uidv, next, more)

def new_headers.if(senders: Bool,
  same: Bool,
  lines: List<&2, I.RLine>,
  now: Maybe<&2, U32>,
  folder: String,
  uidv: U32,
  next: U32,
  more: Bool,
  +uids: List<&2, U32>
) -> Shown:
  match same:
    case True{}:
      new_headers.coverage(new_messages.coverage(senders, lines, uids), folder, uidv, next, more)
    case False{}:
      Listed{new_out(folder, Maybe.default(&2, U32, now, 0), True{}, 0, True{}, []), []}

# As for search: a UIDVALIDITY change between the two sessions resets the
# checkpoint instead of returning messages under stale UIDs.
def new_headers(senders: Bool,
  r: Run(),
  folder: String,
  +uidv: U32,
  next: U32,
  more: Bool,
  uids: List<&2, U32>
) -> Shown:
  match r:
    case Fail{m}:
      Listed{Policy.CodedErr{m}, []}
    case Done{+lines}:
      +now = I.ok_code(lines, "UIDVALIDITY")
      new_headers.if(senders, uidv_is(now, uidv), lines, now, folder, uidv, next, more, uids)

def new_fetch(+senders: Bool,
  +uids: List<&2, U32>,
  +folder: String,
  uidv: U32,
  since: U32,
  more: Bool
) -> IO(Shown):
  match uids:
    case Nil{}:
      pure_shown(new_out(folder, uidv, False{}, since, False{}, []))
    case h <> t:
      do IO<Shown>:
        r : Run() <- sender_fetch(senders, Ops.plan_headers(folder, uids))
        return new_headers(senders, r, folder, uidv, last_or(uids, since), more, uids)

def new_reset(senders: Bool,
  changed: Bool,
  uidv: U32,
  +uids: List<&2, U32>,
  folder: String,
  since: U32,
  +limit: U32
) -> IO(Shown):
  match changed:
    case True{}:
      pure_shown(new_out(folder, uidv, True{}, 0, True{}, []))
    case False{}:
      new_fetch(senders, List.take(&2, U32, uids, U32.to_nat(limit)), folder, uidv, since,
        Nat.is_gt(List.length(&2, U32, uids), U32.to_nat(limit)))

def new_check(senders: Bool,
  +uidv: U32,
  uids: List<&2, U32>,
  folder: String,
  since: U32,
  +known: U32,
  limit: U32
) -> IO(Shown):
  new_reset(senders, Bool.not(U32.is_zero(known)) && Bool.not(U32.is_eq(known, uidv)), uidv, uids,
    folder, since, limit)

# When UIDVALIDITY changed, every stored UID is void: report it and restart
# the checkpoint at 0 instead of guessing which messages are new.
def new_found(senders: Bool, r: Run(), folder: String, +since: U32, known: U32, limit: U32) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      new_check(senders, Maybe.default(&2, U32, I.ok_code(lines, "UIDVALIDITY"), 0),
        asc(above(I.search_uids(lines), since)), folder, since, known, limit)

# A checkpoint is a UID together with its UIDVALIDITY: a UID alone could
# belong to a recreated folder and skip or repeat messages.
def new_request(since: U32, known: U32) -> String:
  Bool.pick(String, Bool.not(U32.is_zero(since)) && U32.is_zero(known),
    "\"uidvalidity\" is required with \"since_uid\": pass the uidvalidity returned with " ++
      "that checkpoint",
    "")

def t_get_new.if(senders: Bool, problem: String, +args: J.Json) -> IO(Shown):
  match problem:
    case SCon{h, t}:
      pure_shown(invalid_argument(SCon{h, t}))
    case SNil{}:
      +folder = folder_arg(args)
      +since = u32_arg(args, "since_uid", 0)
      do IO<Shown>:
        r : Run() <- imap_run(Ops.plan_new(folder, since))
        new_found(senders, r, folder, since, uidv_arg(args), clamp(u32_arg(args, "limit", 50), 1, 500))

def new_start_request(+args: J.Json) -> Result<&2, &2, String, Unit>:
  do Result<&2, &2, String, Unit>:
    value : Unit <- Policy.checked(Bool.pick(String,
      String.eq(Policy.str_arg(args, "start", ""), "now"), "", "\"start\" must be \"now\""))
    Policy.checked(Bool.pick(String, Maybe.is_some(&2, J.Json, J.get(args, "since_uid")),
      "\"start\" cannot be combined with \"since_uid\"", ""))

def t_get_new.now(request: Result<&2, &2, String, Unit>, +folder: String) -> IO(Shown):
  match request:
    case Fail{m}:
      pure_shown(invalid_argument(m))
    case Done{u}:
      do IO<Shown>:
        r : Run() <- imap_run(Ops.plan_new_now(folder))
        return Listed{new_now(r, folder), []}

def t_get_new.start(senders: Bool, start: Maybe<&2, J.Json>, +args: J.Json) -> IO(Shown):
  match start:
    case None{}:
      t_get_new.if(senders, new_request(u32_arg(args, "since_uid", 0), uidv_arg(args)), args)
    case Some{v}:
      t_get_new.now(new_start_request(args), folder_arg(args))

def t_get_new(senders: Bool, +args: J.Json) -> IO(Shown):
  t_get_new.start(senders, J.get(args, "start"), args)

# mail_get_thread
# ---------------

# A conversation is read without changing anything: the message's summary,
# the folders (to resolve Sent and Archive), then two rounds. A round searches
# the message's folder, INBOX, Sent and Archive, in one session, for the IDs
# the thread names so far (thread.bend). A second session fetches the summaries
# of the UIDs not seen yet, and only the messages whose headers name one of
# those IDs exactly are kept, since SEARCH HEADER matches substrings. There
# is no third round, so a long thread can be cut short.

# What a session found in each folder it opened, in plan order: the
# UIDVALIDITY its EXAMINE reported, the UIDs its searches found and the
# messages its fetches returned.
type Found is Data:
  Found{folder: String, uidv: Maybe<&2, U32>, uids: List<&2, U32>, msgs: List<&2, I.Msg>}

# Where a thread read stands: the IDs to search for next, those searched
# for already, the messages kept, and what each session found in each
# folder (for the UIDVALIDITY it reported).
type Threading is Data:
  Threading{
    ids: List<&2, String>,
    searched: List<&2, String>,
    nodes: List<&2, T.Node>,
    opened: List<&2, Found>
  }

# A thread read so far, or why it stopped.
type Thread is Data:
  ThreadReady{state: Threading}
  ThreadFailed{reason: Policy.ToolError}
  ThreadStopped{reason: Policy.ToolError, nodes: List<&2, T.Node>, searched: Bool}

type ThreadSession is Data:
  ThreadFound{folders: List<&2, Found>}
  ThreadInterrupted{reason: Policy.ToolError}
  ThreadUnsafe{reason: Policy.ToolError}

# Command `c`'s replies `rs` added to what its folder found: an EXAMINE
# opens the next folder, and a fetch keeps only the UIDs it asked for, each
# once, with its summary.
def thread_found.step(
  c: I.Cmd, rs: List<&2, I.RLine>, acc: List<&2, Found>
) -> List<&2, Found>:
  match c acc:
    case I.CExamine{mbox} _:
      Found{mbox, I.ok_code(rs, "UIDVALIDITY"), [], []} <> acc
    case I.CSearch{_} Found{f, v, us, ms} <> t:
      Found{f, v, List.append(&2, U32, us, I.search_uids(rs)), ms} <> t
    case I.CFetch{uids, _} Found{f, v, us, ms} <> t:
      Found{f, v, us, List.append(&2, I.Msg, ms, fetched_msgs(rs, uids, False{}))} <> t
    case _ _:
      acc

def thread_found.go(
  cs: List<&2, I.Cmd>, +lines: List<&2, I.RLine>, +n: U32, acc: List<&2, Found>
) -> List<&2, Found>:
  match cs:
    case Nil{}:
      List.reverse(&2, Found, acc)
    case +c <> t:
      thread_found.go(t, lines, I.next_tag(c, n),
        thread_found.step(c, I.replies(lines, n), acc))

# What the session that ran `plan` found, folder by folder.
def thread_found(plan: List<&2, I.Cmd>, lines: List<&2, I.RLine>) -> List<&2, Found>:
  thread_found.go(plan, lines, 1, [])

# Whether `before` has the folder `mbox` with another UIDVALIDITY.
def uidv_moved(before: List<&2, Found>, +mbox: String, +uidv: Maybe<&2, U32>) -> Bool:
  match before:
    case Nil{}:
      False{}
    case Found{f, v, us, ms} <> t:
      (String.eq(f, mbox) && Bool.not(same_uidv(v, uidv))) || uidv_moved(t, mbox, uidv)

# Whether a folder of `fs` reports another UIDVALIDITY than before, so
# that its UIDs may now name other messages.
def any_uidv_moved(fs: List<&2, Found>, +before: List<&2, Found>) -> Bool:
  match fs:
    case Nil{}:
      False{}
    case Found{f, v, us, ms} <> t:
      uidv_moved(before, f, v) || any_uidv_moved(t, before)

def thread_moved_msg() -> String:
  "a folder's UIDVALIDITY changed while the thread was read, so its UIDs may name " ++
    "other messages: read the thread again"

def session_found.if(moved: Bool, fs: List<&2, Found>) -> Result<&2, &2, Policy.ToolError, List<&2, Found>>:
  match moved:
    case True{}:
      Fail{Policy.error_detail(thread_moved_msg(), Policy.StaleUidValidity{})}
    case False{}:
      Done{fs}

# What a session found, unless it failed or a folder reported another
# UIDVALIDITY than in an earlier session (`before`).
def session_found(
  r: Run(), plan: List<&2, I.Cmd>, before: List<&2, Found>
) -> Result<&2, &2, Policy.ToolError, List<&2, Found>>:
  match r:
    case Fail{m}:
      Fail{m}
    case Done{lines}:
      +fs = thread_found(plan, lines)
      session_found.if(any_uidv_moved(fs, before), fs)

# The UIDs of the kept messages in `mbox`.
def kept_uids(ns: List<&2, T.Node>, +mbox: String) -> List<&2, U32>:
  match ns:
    case Nil{}:
      []
    case +n <> t:
      List.filter.put(U32, T.node_uid(n), kept_uids(t, mbox), String.eq(T.node_folder(n), mbox))

def thread_wants.put(
  mbox: String, uids: List<&2, U32>, rest: List<&2, Ops.FolderUids>
) -> List<&2, Ops.FolderUids>:
  match uids:
    case Nil{}:
      rest
    case h <> t:
      Ops.FolderUids{mbox, h <> t} <> rest

# The UIDs each folder's searches found that no kept message has, each
# once; a folder with none is left out.
def thread_wants(fs: List<&2, Found>, +ns: List<&2, T.Node>) -> List<&2, Ops.FolderUids>:
  match fs:
    case Nil{}:
      []
    case Found{+f, v, us, ms} <> t:
      thread_wants.put(f, unseen(us, kept_uids(ns, f)), thread_wants(t, ns))

def msg_nodes(+mbox: String, +uidv: Maybe<&2, U32>, ms: List<&2, I.Msg>) -> List<&2, T.Node>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      T.node(mbox, uidv, m) <> msg_nodes(mbox, uidv, t)

def found_nodes(fs: List<&2, Found>) -> List<&2, T.Node>:
  match fs:
    case Nil{}:
      []
    case Found{f, v, us, ms} <> t:
      List.append(&2, T.Node, msg_nodes(f, v, ms), found_nodes(t))

# A round's end, once its fetch found `fs`: the messages that name one of
# the round's IDs are kept, and the IDs they name are searched for next.
def thread_grown(st: Threading, +fs: List<&2, Found>) -> Threading:
  Threading{+ids, searched, nodes, opened} = st
  +kept = T.linked(found_nodes(fs), ids)
  +done = List.append(&2, String, searched, ids)
  Threading{
    T.next_ids(kept, done),
    done,
    List.append(&2, T.Node, nodes, kept),
    List.append(&2, Found, opened, fs)
  }

def thread_fetch.put(found: ThreadSession, st: Threading) -> Thread:
  match found:
    case ThreadUnsafe{m}:
      ThreadFailed{m}
    case ThreadInterrupted{m}:
      Threading{ids, searched, nodes, opened} = st
      ThreadStopped{Policy.error_prefix("thread fetch failed: ", m), nodes, True{}}
    case ThreadFound{fs}:
      ThreadReady{thread_grown(st, fs)}

# Checked threads carry each folder's own discovered generation into the
# next session. Missing generation evidence must not permit a UID fetch.
def thread_identities(fs: List<&2, Found>)
  -> Result<&2, &2, String, List<&2, Ops.ReadIdentity>>:
  match fs:
    case Nil{}:
      Done{[]}
    case Found{f, None{}, us, ms} <> t:
      Fail{"a folder did not report valid UIDVALIDITY while the thread was read: " ++
        "read the thread again"}
    case Found{f, Some{0}, us, ms} <> t:
      Fail{"a folder did not report valid UIDVALIDITY while the thread was read: " ++
        "read the thread again"}
    case Found{f, Some{v}, us, ms} <> t:
      do Result<&2, &2, String, List<&2, Ops.ReadIdentity>>:
        rest : List<&2, Ops.ReadIdentity> <- thread_identities(t)
        return Ops.ReadIdentity{f, v} <> rest

def thread_plan(Policy.checked: Bool, cs: List<&2, I.Cmd>, opened: List<&2, Found>)
  -> Result<&2, &2, String, List<&2, I.Cmd>>:
  match Policy.checked:
    case False{}:
      Done{cs}
    case True{}:
      do Result<&2, &2, String, List<&2, I.Cmd>>:
        ids : List<&2, Ops.ReadIdentity> <- thread_identities(opened)
        return Ops.plan_read_checked(cs, ids)

def thread_session.found(r: Result<&2, &2, Policy.ToolError, List<&2, Found>>) -> ThreadSession:
  match r:
    case Fail{m}:
      ThreadUnsafe{m}
    case Done{fs}:
      ThreadFound{fs}

def thread_session.failed(moved: Bool, error: Policy.ToolError) -> ThreadSession:
  match moved error:
    case True{} _:
      ThreadUnsafe{Policy.error_detail(thread_moved_msg(), Policy.StaleUidValidity{})}
    case False{} Policy.ToolError{_, Policy.StaleUidValidity{}, _}:
      ThreadUnsafe{Policy.error_detail(thread_moved_msg(), Policy.StaleUidValidity{})}
    case False{} _:
      ThreadInterrupted{error}

# A later failure can leave earlier EXAMINE replies in the transcript.
def thread_changed(plan: List<&2, I.Cmd>, +lines: List<&2, I.RLine>, +tag: U32,
  +opened: List<&2, Found>) -> Bool:
  match plan:
    case Nil{}:
      False{}
    case I.CExamine{folder} <> t:
      (ok_at(lines, tag) &&
        uidv_moved(opened, folder, I.ok_code(I.replies(lines, tag), "UIDVALIDITY"))) ||
        thread_changed(t, lines, (tag + 1 : U32), opened)
    case +cmd <> t:
      thread_changed(t, lines, I.next_tag(cmd, tag), opened)

def thread_session.result(r: Run(), +transcript: List<&2, I.RLine>,
  +plan: List<&2, I.Cmd>, +opened: List<&2, Found>) -> ThreadSession:
  match r:
    case Done{lines}:
      thread_session.found(session_found(Done{lines}, plan, opened))
    case Fail{why}:
      thread_session.failed(thread_changed(plan, transcript, 1, opened), why)

def thread_session.lines(code: U32, +lines: List<&2, I.RLine>, err: String,
  plan: List<&2, I.Cmd>, opened: List<&2, Found>) -> ThreadSession:
  thread_session.result(imap_code(code, lines, err), lines, plan, opened)

def thread_session(p: Policy.Proc, plan: List<&2, I.Cmd>, opened: List<&2, Found>)
  -> ThreadSession:
  match p:
    case Policy.ProcOk{code, out, err}:
      thread_session.lines(code, I.frame(out), err, plan, opened)
    case _:
      thread_session.result(imap_result(p), [], plan, opened)

def thread_run(p: Result<&2, &2, String, List<&2, I.Cmd>>, opened: List<&2, Found>)
  -> IO(ThreadSession):
  match p:
    case Fail{m}:
      IO.pure(ThreadSession, ThreadUnsafe{Policy.error_detail(m, Policy.Unclassified{})})
    case Done{+plan}:
      do IO<ThreadSession>:
        r : Policy.Proc <- imap_proc(plan)
        return thread_session(r, plan, opened)

# Fetches the summaries of the UIDs a round wants and keeps the linked
# messages. When it wants none, the round ends there.
def thread_fetch(senders: Bool, wants: List<&2, Ops.FolderUids>, st: Threading, check: Bool)
  -> IO(Thread):
  match wants st:
    case Nil{} _:
      IO.pure(Thread, ThreadReady{thread_grown(st, [])})
    case h <> t Threading{ids, searched, nodes, +opened}:
      do IO<Thread>:
        plan : List<&2, I.Cmd> = Ops.plan_sender_headers(senders, Ops.plan_thread_headers(h <> t))
        found : ThreadSession <- thread_run(
          thread_plan(check, plan, opened), opened)
        return thread_fetch.put(found, Threading{ids, searched, nodes, opened})

def thread_round.put(senders: Bool, found: ThreadSession, st: Threading, check: Bool) -> IO(Thread):
  match found:
    case ThreadUnsafe{m}:
      IO.pure(Thread, ThreadFailed{m})
    case ThreadInterrupted{m}:
      Threading{ids, searched, nodes, opened} = st
      IO.pure(Thread, ThreadStopped{Policy.error_prefix("thread search failed: ", m), nodes,
        Bool.not(List.is_empty(&2, String, searched))})
    case ThreadFound{+fs}:
      Threading{ids, searched, +nodes, opened} = st
      thread_fetch(senders, thread_wants(fs, nodes),
        Threading{ids, searched, nodes, List.append(&2, Found, opened, fs)}, check)

# One round: every folder searched for the IDs, then what is new fetched. A
# read with no IDs left to search for does nothing.
def thread_round(senders: Bool, g: Thread, folders: List<&2, String>, +Policy.checked: Bool)
  -> IO(Thread):
  match g:
    case ThreadReady{Threading{h <> t, searched, nodes, +opened}}:
      +ids : List<&2, String> = h <> t
      do IO<Thread>:
        found : ThreadSession <- thread_run(
          thread_plan(Policy.checked, Ops.plan_thread_search(folders, T.search_keys(ids)),
            opened), opened)
        thread_round.put(senders, found, Threading{ids, searched, nodes, opened}, Policy.checked)
    case _:
      IO.pure(Thread, g)

# A message's parent as JSON: its Message-ID, or null for none.
def parent_json(id: String) -> J.Json:
  match id:
    case SNil{}:
      J.JNull{}
    case SCon{h, t}:
      J.str(SCon{h, t})

def placed_json(p: T.Placed) -> J.Json:
  T.Placed{n, parent} = p
  T.Node{folder, uidv, msg, time, id, replies_to, refs} = n
  J.obj(List.concat(&2, J.Json, [
    [J.kv("folder", J.str(folder)), J.kv("uidvalidity", maybe_num(uidv))],
    summary_kvs(msg),
    [J.kv("parent", parent_json(parent))]
  ]))

def placed_jsons(ps: List<&2, T.Placed>) -> List<&2, J.Json>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      placed_json(p) <> placed_jsons(t)

def placed_msgs(ps: List<&2, T.Placed>) -> List<&2, I.Msg>:
  match ps:
    case Nil{}:
      []
    case T.Placed{T.Node{folder, uidv, msg, time, id, replies_to, refs}, parent} <> t:
      msg <> placed_msgs(t)

def thread_failure_fields(failure: Maybe<&2, Policy.ToolError>) -> List<&2, J.Json>:
  match failure:
    case None{}: []
    case Some{reason}:
      [J.kv("complete", J.bool(False{})), J.kv("reason", J.str(Policy.error_message(reason)))]

def thread_out.messages(nodes: List<&2, T.Node>, fs: Policy.Folders, folders: List<&2, String>,
  mbox: String, uid: U32, +failure: Maybe<&2, Policy.ToolError>) -> Shown:
  +placed = T.thread_order(nodes)
  Threaded{ok_obj(List.append(&2, J.Json, [
    J.kv("folder", J.str(mbox)),
    J.kv("uid", J.num(uid)),
    J.kv("searched", J.strs(folders)),
    J.kv("messages", J.arr(placed_jsons(placed)))
  ], thread_failure_fields(failure))), placed_msgs(placed), fs, failure}

def thread_out(
  g: Thread,
  fs: Policy.Folders,
  folders: List<&2, String>,
  mbox: String,
  uid: U32
) -> Shown:
  match g:
    case ThreadFailed{m}:
      Listed{Policy.CodedErr{m}, []}
    case ThreadReady{Threading{ids, searched, nodes, opened}}:
      thread_out.messages(nodes, fs,
        Bool.pick(List<&2, String>, List.is_empty(&2, String, searched), [], folders),
        mbox, uid, None{})
    case ThreadStopped{+reason, nodes, searched}:
      thread_out.messages(nodes, fs, Bool.pick(List<&2, String>, searched, folders, []), mbox,
        uid, Some{reason})

# Whether the folder names `fs` include `f`.
def lists_folder(fs: List<&2, String>, +f: String) -> Bool:
  match fs:
    case Nil{}:
      False{}
    case x <> t:
      I.same_name(x, f) || lists_folder(t, f)

# `fs`, then the folder `f` unless `fs` lists it.
def folder_added(+fs: List<&2, String>, +f: String) -> List<&2, String>:
  List.append(&2, String, fs, List.filter.put(String, f, [], Bool.not(lists_folder(fs, f))))

def thread_folders.put(fs: List<&2, String>, sent: Maybe<&2, String>) -> List<&2, String>:
  match sent:
    case None{}:
      fs
    case Some{s}:
      folder_added(fs, s)

# The folders a thread is searched in, each once: the message's own, INBOX,
# where answers arrive, then the resolved Sent and Archive folders.
def thread_folders(mbox: String, sent: Maybe<&2, String>, archive: Maybe<&2, String>)
  -> List<&2, String>:
  thread_folders.put(thread_folders.put(folder_added([mbox], "INBOX"), sent), archive)

def thread_rounds(+senders: Bool, f: Fs(), st: Threading, +mbox: String, uid: U32,
  +Policy.checked: Bool) -> IO(Shown):
  match f:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+fs}:
      Policy.Folders{all, drafts, trash, sent, junk, archive} = fs
      +folders = thread_folders(mbox, sent, archive)
      do IO<Shown>:
        one : Thread <- thread_round(senders, ThreadReady{st}, folders, Policy.checked)
        two : Thread <- thread_round(senders, one, folders, Policy.checked)
        return thread_out(two, fs, folders, mbox, uid)

# A read that starts at the message `start`, which its session found in
# `mbox`: the IDs it names are searched for first.
def first_threading(+start: T.Node, mbox: String, uidv: Maybe<&2, U32>) -> Threading:
  Threading{T.next_ids([start], []), [], [start], [Found{mbox, uidv, [], []}]}

def thread_start.put(senders: Bool,
  ms: List<&2, I.Msg>, +lines: List<&2, I.RLine>, +uidv: Maybe<&2, U32>,
  +mbox: String, uid: U32, Policy.checked: Bool
) -> IO(Shown):
  match ms:
    case Nil{}:
      pure_shown(Policy.error(no_message(uid, mbox), Policy.Unclassified{}))
    case m <> t:
      do IO<Shown>:
        f : Fs() <- folders_io.if(I.has_cap(I.caps(I.replies(lines, 3)), "SPECIAL-USE"),
          merge_folders(I.folders(I.replies(lines, 4)), []))
        thread_rounds(senders, f, first_threading(T.node(mbox, uidv, m), mbox, uidv), mbox, uid,
          Policy.checked)

def thread_start(senders: Bool, r: Run(), mbox: String, +uid: U32, Policy.checked: Bool) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      thread_start.put(senders, with_uid(I.fetched(I.replies(lines, 2)), uid, False{}), lines,
        I.ok_code(I.replies(lines, 1), "UIDVALIDITY"), mbox, uid, Policy.checked)

def thread_uid(+senders: Bool, u: Result<&2, &2, String, U32>, +mbox: String,
  v: Result<&2, &2, String, Maybe<&2, U32>>) -> IO(Shown):
  match u v:
    case Done{+uid} Done{+uidv}:
      do IO<Shown>:
        r : Run() <- sender_fetch(senders, Ops.plan_thread_start(mbox, uid, uidv))
        thread_start(senders, checked_read(r, uidv), mbox, uid, Maybe.is_some(&2, U32, uidv))
    case Fail{m} _:
      pure_shown(Policy.error(m, Policy.InvalidArgument{}))
    case _ Fail{m}:
      pure_shown(Policy.error(m, Policy.InvalidArgument{}))

# Condensed thread bodies
# -----------------------
# bodies omitted keeps the header summary. "condensed" peeks each body and
# drops quote lines whose text already appeared earlier. Any other value is
# refused. A failed peek keeps the headers and marks that message truncated.

def bodies_mode.str(s: String) -> Result<&2, &2, String, Bool>:
  match s:
    case "condensed":
      Done{True{}}
    case _:
      Fail{"bodies must be condensed"}

def bodies_mode.value(j: J.Json) -> Result<&2, &2, String, Bool>:
  match j:
    case J.JStr{s}:
      bodies_mode.str(s)
    case _:
      Fail{"bodies must be condensed"}

def bodies_mode.missing(m: Maybe<&2, J.Json>) -> Result<&2, &2, String, Bool>:
  match m:
    case None{}:
      Done{False{}}
    case Some{j}:
      bodies_mode.value(j)

def bodies_mode(args: J.Json) -> Result<&2, &2, String, Bool>:
  bodies_mode.missing(J.get(args, "bodies"))

def thread_body_max() -> U32:
  65536

type ThreadBody is Data:
  ThreadBody{text: String, flowed: Bool, truncated: Bool, failed: Bool}

def empty_body(failed: Bool) -> ThreadBody:
  ThreadBody{"", False{}, True{}, failed}

def text_flow_flag(flow: Bool & Bool) -> Bool:
  (flowed, _) = flow
  flowed

def read_fetched(ms: List<&2, I.Msg>, over: Bool) -> ThreadBody:
  match ms:
    case Nil{}:
      empty_body(False{})
    case m <> _:
      +body = msg_body(m)
      ThreadBody{M.readable_text(M.parts(body)), text_flow_flag(M.text_flow(body)), over, False{}}

def read_run(r: Run(), uid: U32, over: Bool) -> ThreadBody:
  match r:
    case Fail{_}:
      empty_body(True{})
    case Done{lines}:
      read_fetched(with_uid(I.fetched(I.replies(lines, 3)), uid, True{}), over)

def fetch_message.go(folder: String, +uid: U32, +uidv: U32, over: Bool) -> IO(ThreadBody):
  do IO<ThreadBody>:
    r : Run() <- imap_run(Ops.plan_thread_body(folder, uid, uidv, thread_body_max()))
    return read_run(checked_read(r, Some{uidv}), uid, over)

def fetch_message.v(folder: String, uid: U32, v: Maybe<&2, U32>, size: U32) -> IO(ThreadBody):
  match v:
    case None{}:
      IO.pure(ThreadBody, empty_body(False{}))
    case Some{n}:
      fetch_message.go(folder, uid, n, U32.is_gt(size, thread_body_max()))

def fetch_message.u(folder: String, u: Maybe<&2, U32>, v: Maybe<&2, U32>, size: U32)
  -> IO(ThreadBody):
  match u:
    case None{}:
      IO.pure(ThreadBody, empty_body(False{}))
    case Some{n}:
      fetch_message.v(folder, n, v, size)

def msg_str(j: J.Json, key: String) -> String:
  Maybe.default(&2, String, J.as_str(J.get(j, key)), "")

def msg_num(j: J.Json, key: String) -> Maybe<&2, U32>:
  J.as_u32(J.get(j, key))

def fetch_message.skip(folder: String, j: J.Json) -> IO(ThreadBody):
  match folder j:
    case _ _:
      IO.pure(ThreadBody, empty_body(False{}))

def fetch_message.if(empty: Bool, folder: String, +j: J.Json) -> IO(ThreadBody):
  match empty:
    case True{}:
      fetch_message.skip(folder, j)
    case False{}:
      fetch_message.u(folder, msg_num(j, "uid"), msg_num(j, "uidvalidity"),
        Maybe.default(&2, U32, msg_num(j, "size"), 0))

def fetch_message(+j: J.Json) -> IO(ThreadBody):
  +folder = msg_str(j, "folder")
  fetch_message.if(String.is_empty(folder), folder, j)

def fetch_messages(js: List<&2, J.Json>) -> IO(List<&2, ThreadBody>):
  match js:
    case Nil{}:
      IO.pure(List<&2, ThreadBody>, [])
    case j <> t:
      do IO<List<&2, ThreadBody>>:
        one : ThreadBody <- fetch_message(j)
        rest : List<&2, ThreadBody> <- fetch_messages(t)
        return one <> rest

def any_failed(xs: List<&2, ThreadBody>) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case ThreadBody{_, _, _, failed} <> t:
      failed || any_failed(t)

def in_msgs(js: List<&2, J.Json>, bodies: List<&2, ThreadBody>) -> List<&2, Fold.InMsg>:
  match js bodies:
    case +j <> jt ThreadBody{+text, +flowed, _, _} <> bt:
      Fold.InMsg{Maybe.default(&2, U32, msg_num(j, "uid"), 0), String.lines(text), flowed} <>
        in_msgs(jt, bt)
    case _ _:
      []

def elided_items(xs: List<&2, Fold.Elided>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case Fold.Elided{uid, lines} <> t:
      J.obj([J.kv("uid", J.num(uid)), J.kv("lines", J.num(lines))]) <> elided_items(t)

def object_kvs(j: J.Json) -> List<&2, J.Json>:
  match j:
    case J.JObj{items}:
      J.unchain(items)
    case _:
      []

def apply_one(+j: J.Json, b: ThreadBody, o: Fold.OutMsg) -> J.Json:
  ThreadBody{_, _, truncated, _} = b
  Fold.OutMsg{_, kept, elided, unmatched} = o
  J.obj(List.append(&2, J.Json, object_kvs(j), [
    J.kv("body", J.str(kept)),
    J.kv("elided", J.arr(elided_items(elided))),
    J.kv("unmatched_quote", J.bool(unmatched)),
    J.kv("body_truncated", J.bool(truncated))
  ]))

def apply_bodies(js: List<&2, J.Json>, bodies: List<&2, ThreadBody>, outs: List<&2, Fold.OutMsg>)
  -> List<&2, J.Json>:
  match js bodies outs:
    case j <> jt b <> bt o <> ot:
      apply_one(j, b, o) <> apply_bodies(jt, bt, ot)
    case _ _ _:
      []

def messages_of(j: J.Json) -> List<&2, J.Json>:
  Maybe.default(&2, List<&2, J.Json>, J.as_list(J.get(j, "messages")), [])

def object_chain(j: J.Json) -> J.Json:
  match j:
    case J.JObj{items}:
      items
    case _:
      J.JEnd{}

def swap_one.if(hit: Bool, key: String, val: J.Json, msgs: List<&2, J.Json>) -> J.Json:
  match hit:
    case True{}:
      J.JKv{key, J.arr(msgs)}
    case False{}:
      J.JKv{key, val}

def swap_one(item: J.Json, msgs: List<&2, J.Json>) -> J.Json:
  match item:
    case J.JKv{+key, val}:
      swap_one.if(String.eq(key, "messages"), key, val, msgs)
    case _:
      item

def swap_messages(+msgs: List<&2, J.Json>, fields: J.Json) -> J.Json:
  match fields:
    case J.JCons{h, t}:
      J.JCons{swap_one(h, msgs), swap_messages(msgs, t)}
    case _:
      fields

def body_failure.if(failed: Bool, existing: Maybe<&2, Policy.ToolError>)
  -> Maybe<&2, Policy.ToolError>:
  match failed existing:
    case True{} None{}:
      Some{Policy.ToolError{"a thread body could not be read", Policy.Unclassified{}, False{}}}
    case _ _:
      existing

def body_failure(failed: Bool, existing: Maybe<&2, Policy.ToolError>)
  -> Maybe<&2, Policy.ToolError>:
  body_failure.if(failed, existing)

def thread_bodies.attach(+items: List<&2, J.Json>, +fetched: List<&2, ThreadBody>, +j: J.Json,
  msgs: List<&2, I.Msg>, fs: Policy.Folders, failure: Maybe<&2, Policy.ToolError>) -> Shown:
  Threaded{Policy.Ok{J.JObj{swap_messages(
    apply_bodies(items, fetched, Fold.condense(in_msgs(items, fetched))), object_chain(j))}},
    msgs, fs, body_failure(any_failed(fetched), failure)}

def thread_bodies.fetch(+items: List<&2, J.Json>, j: J.Json, msgs: List<&2, I.Msg>,
  fs: Policy.Folders, failure: Maybe<&2, Policy.ToolError>) -> IO(Shown):
  do IO<Shown>:
    raw : List<&2, ThreadBody> <- fetch_messages(items)
    return thread_bodies.attach(items, raw, j, msgs, fs, failure)

def thread_bodies.ok(+j: J.Json, msgs: List<&2, I.Msg>, fs: Policy.Folders,
  failure: Maybe<&2, Policy.ToolError>) -> IO(Shown):
  thread_bodies.fetch(messages_of(j), j, msgs, fs, failure)

def thread_bodies.on(s: Shown) -> IO(Shown):
  match s:
    case Threaded{Policy.Ok{j}, msgs, fs, failure}:
      thread_bodies.ok(j, msgs, fs, failure)
    case Listed{o, ms}:
      IO.pure(Shown, Listed{o, ms})
    case Threaded{o, ms, fs, failure}:
      IO.pure(Shown, Threaded{o, ms, fs, failure})
    case Whole{o, msg, max, signals, attached, source_otp}:
      IO.pure(Shown, Whole{o, msg, max, signals, attached, source_otp})
    case Selected{o, fetched, link_input}:
      IO.pure(Shown, Selected{o, fetched, link_input})

def thread_bodies.if(on: Bool, s: Shown) -> IO(Shown):
  match on:
    case False{}:
      IO.pure(Shown, s)
    case True{}:
      thread_bodies.on(s)

def thread_bodies(on: Bool, s: Shown) -> IO(Shown):
  thread_bodies.if(on, s)

def t_get_thread.mode(mode: Result<&2, &2, String, Bool>, senders: Bool, +args: J.Json)
  -> IO(Shown):
  match mode:
    case Fail{m}:
      pure_shown(Policy.error(m, Policy.InvalidArgument{}))
    case Done{on}:
      do IO<Shown>:
        shown : Shown <- thread_uid(senders, single_uid(uids_arg(args), "mail_get_thread"),
          folder_arg(args), read_uidv(J.get(args, "uidvalidity")))
        thread_bodies(on, shown)

def t_get_thread(senders: Bool, +args: J.Json) -> IO(Shown):
  t_get_thread.mode(bodies_mode(args), senders, args)

# How one TypeSafe request ended: its answer, a refusal that a smaller
# request may cure, a failure with uncertain delivery, or a known unsent
# request.
type Asked is Data:
  AskAnswered{body: String}
  AskRefused{msg: String}
  AskFailed{msg: String}
  AskNotSent{msg: String}

def refusal_detail.put(m: Maybe<&2, J.Json>, out: String) -> String:
  match m:
    case Some{J.JStr{s}}:
      s
    case Some{d}:
      J.show(d)
    case None{}:
      out

# TypeSafe's reason for a refusal: the "detail" of its answer (as JSON
# unless it is text), else the answer itself, cut to 1000 characters.
def refusal_detail(+out: String) -> String:
  detail = Maybe.bind(&2, J.Json, J.Json, J.parse(out), j => J.get(j, "detail"))
  String.take(String.trim(refusal_detail.put(detail, out)), 1000n)

# What the exit status of mailbend-typesafe means, as the start of its
# error.
def typesafe_cause(code: U32) -> String:
  match code:
    case 2:
      "configuration error: "
    case 3:
      "cannot reach TypeSafe: "
    case 7:
      "check MAILBEND_TYPESAFE_KEY_FILE: "
    case 9:
      "try again later: "
    case _:
      Bool.pick(String, Policy.signalled(code), "the TypeSafe helper was killed by a signal: ",
        "TypeSafe error: ")

def typesafe_msg(err: String) -> String:
  Policy.stderr_msg(err, "mailbend-typesafe: ")

def asked_code(+code: U32, out: String, err: String) -> Asked:
  match code:
    case 0:
      AskAnswered{out}
    case 8:
      AskRefused{typesafe_msg(err) ++ ": " ++ refusal_detail(out)}
    case _:
      AskFailed{typesafe_cause(code) ++ typesafe_msg(err)}

def asked(p: Policy.Proc) -> Asked:
  match p:
    case Policy.ProcOk{code, out, err}:
      asked_code(code, out, err)
    case _:
      AskFailed{"cannot run the TypeSafe helper: " ++ Policy.proc_failure(p)}

# How often a request is tried: once, or again after an overload or a
# timeout; the helper only follows this choice. Read annotations try once,
# so a hung TypeSafe delays a read by one MAILBEND_TIMEOUT_MS at most; the
# gates, mail_classify and mail_triage retry, since a failure there stops
# the work.
type Tries is Data:
  Once{known: OtpRead.Matches}
  Retried{}

def ask_once_flag(t: Tries, args: List<&1, String>) -> List<&1, String>:
  match t:
    case Once{known}:
      List.append(&1, String, args, ["--once"])
    case Retried{}:
      args

def ask_images_flag(h: Jev.ImageHeader, args: List<&1, String>) -> List<&1, String>:
  match h:
    case Jev.NoImageHeader{}:
      args
    case Jev.DangerZone{}:
      List.append(&1, String, args, ["--images"])

# ask, then --once, then --images. The helper accepts either flag order.
def ask_args(t: Tries, h: Jev.ImageHeader) -> List<&1, String>:
  ask_images_flag(h, ask_once_flag(t, ["ask"]))

# The helper may print up to 8 MiB (it caps TypeSafe's answer at 4 MiB) and
# take up to five minutes (it may retry an overloaded service twice).
# Only a refusal before invoking the helper is known to be unsent.
def typesafe_run(path: Result<&2, &2, String, String>, t: Tries, header: Jev.ImageHeader,
  body: String) -> IO(Asked):
  match path:
    case Done{p}:
      do IO<Asked>:
        result : Policy.Proc <-
          Helper.run(p, "mailbend-typesafe", ask_args(t, header), body, 8388608, 300000)
        return asked(result)
    case Fail{m}:
      IO.pure(Asked, AskNotSent{"cannot run the TypeSafe helper: " ++ m})

def ask_jev.known(t: Tries) -> OtpRead.Matches:
  match t:
    case Once{known}:
      known
    case Retried{}:
      OtpRead.empty()

def otp_jev_mask(mode: Result<&2, &2, String, Otp.Mode>) -> Bool:
  match mode:
    case Done{otp}:
      Otp.masks(otp)
    case Fail{why}:
      True{}

def otp_jev() -> IO(Bool):
  do IO<Bool>:
    otp : String <- env_or("MAILBEND_OTP", "")
    return otp_jev_mask(Otp.mode(otp))

# Egress accepts completed requests from the typed Jev builders.
def ask_jev(t: Tries, cargo: Jev.Cargo) -> IO(Asked):
  Jev.Cargo{body, header} = cargo
  do IO<Asked>:
    path : String <- env_or("MAILBEND_TYPESAFE_HELPER", "")
    typesafe_run(helper_path(path, "MAILBEND_TYPESAFE_HELPER", "mailbend-typesafe"), t, header, body)

def ask_outgoing(built: Result<&2, &2, String, Jev.OutgoingInput>,
  questions: List<&2, J.Json>) -> IO(Asked):
  match built:
    case Fail{why}:
      IO.pure(Asked, AskRefused{why})
    case Done{Jev.OutgoingInput{state, _}}:
      ask_jev(Retried{}, Jev.plain_cargo(Jev.outgoing_request(state, questions)))

def outgoing_whole(built: Result<&2, &2, String, Jev.OutgoingInput>) -> Jev.Completeness:
  match built:
    case Done{Jev.OutgoingInput{o, text}}:
      Jev.text_whole(text)
    case Fail{why}:
      Jev.Complete{}

# Requests in turn
# ----------------

type Exposure is Data:
  Exposure{uid: U32, whole: Jev.Completeness}

type Receipt is Data:
  Delivered{tokens: Maybe<&2, U32>}
  NotSent{}

type RequestLog is Data:
  RequestLog{messages: List<&2, Exposure>, bytes: U32, receipt: Receipt}

# Outcomes and the request log, both newest first. A request enters the
# log with unknown tokens before the helper runs. A failure from the
# helper call leaves the request possibly sent.
type Progress is Data:
  Progress{answered: List<&2, Jev.Answered>, requests: List<&2, RequestLog>}

type Stopped is Data:
  Stopped{reason: String, progress: Progress}

def Tally() -> Data:
  Result<&2, &2, Stopped, Progress>

def progress_add(p: Progress, xs: List<&2, Jev.Answered>) -> Progress:
  Progress{done, reqs} = p
  Progress{List.append(&2, Jev.Answered, List.reverse(&2, Jev.Answered, xs), done), reqs}

def exposures(es: List<&2, Jev.Entry>) -> List<&2, Exposure>:
  match es:
    case Nil{}:
      []
    case e <> rest:
      +f = Jev.entry_facts(e)
      Exposure{Jev.facts_uid(f), Jev.facts_body(f)} <> exposures(rest)

def begin_request(p: Progress, es: List<&2, Jev.Entry>, bytes: U32) -> Progress:
  Progress{xs, rs} = p
  Progress{xs, RequestLog{exposures(es), bytes, Delivered{None{}}} <> rs}

def receipt(p: Progress, r: Receipt) -> Progress:
  match p:
    case Progress{xs, RequestLog{ms, bytes, _} <> rest}:
      Progress{xs, RequestLog{ms, bytes, r} <> rest}
    case _:
      p

type RequestResult is Data:
  RequestResult{answer: Asked, progress: Progress}

def logged_ask(tries: Tries, cargo: Jev.Cargo, es: List<&2, Jev.Entry>, p: Progress)
  -> IO(RequestResult):
  Jev.Cargo{+body, header} = cargo
  pending = begin_request(p, es, C.utf8_len(body))
  do IO<RequestResult>:
    r : Asked <- ask_jev(tries, Jev.Cargo{body, header})
    return RequestResult{r, pending}

def request_json(n: Nat, bytes: U32, tokens: Maybe<&2, U32>) -> J.Json:
  J.obj([
    J.kv("messages", J.num(U32.from_nat(n))),
    J.kv("bytes", J.num(bytes)),
    J.kv("input_tokens", maybe_num(tokens))
  ])

# All sent or possibly sent entries, in the log's order. The result renderers reverse them.
def request_reports(rs: List<&2, RequestLog>) -> List<&2, J.Json>:
  match rs:
    case Nil{}:
      []
    case RequestLog{ms, bytes, Delivered{tokens}} <> rest:
      request_json(List.length(&2, Exposure, ms), bytes, tokens) <> request_reports(rest)
    case RequestLog{_, _, NotSent{}} <> rest:
      request_reports(rest)

def request_field(rs: List<&2, RequestLog>) -> J.Json:
  J.kv("requests", J.arr(List.reverse(&2, J.Json, request_reports(rs))))

def exposed_whole(ms: List<&2, Exposure>, +uid: U32) -> Jev.Completeness:
  match ms:
    case Nil{}:
      Jev.Complete{}
    case Exposure{u, b} <> rest:
      Bool.pick(Jev.Completeness, U32.is_eq(u, uid), b, exposed_whole(rest, uid))

def logged_whole(rs: List<&2, RequestLog>, +uid: U32) -> Jev.Completeness:
  match rs:
    case Nil{}:
      Jev.Complete{}
    case RequestLog{ms, _, Delivered{_}} <> rest:
      Jev.least(exposed_whole(ms, uid), logged_whole(rest, uid))
    case RequestLog{_, _, NotSent{}} <> rest:
      logged_whole(rest, uid)

def covered_answer(x: Jev.Answered, rs: List<&2, RequestLog>) -> Jev.Answered:
  match x:
    case Jev.Answered{+f, a}:
      Jev.Answered{Jev.with_body(f, logged_whole(rs, Jev.facts_uid(f))), a}
    case Jev.NoReply{+f, issue}:
      Jev.NoReply{Jev.with_body(f, logged_whole(rs, Jev.facts_uid(f))), issue}
    case _:
      x

def progress_answers(xs: List<&2, Jev.Answered>, +rs: List<&2, RequestLog>)
  -> List<&2, Jev.Answered>:
  match xs:
    case Nil{}:
      []
    case x <> rest:
      covered_answer(x, rs) <> progress_answers(rest, rs)

def entries_unchecked(es: List<&2, Jev.Entry>, +reason: String) -> List<&2, Jev.Answered>:
  match es:
    case Nil{}:
      []
    case e <> t:
      Jev.NoReply{Jev.entry_facts(e), Jev.RequestFailed{reason}} <> entries_unchecked(t, reason)

def batch_failed(+reason: String, es: List<&2, Jev.Entry>, p: Progress) -> Tally():
  Fail{Stopped{reason, progress_add(p, entries_unchecked(es, reason))}}

def answered.put(r: Maybe<&2, Jev.Reply>, es: List<&2, Jev.Entry>, p: Progress) -> Tally():
  match r:
    case None{}:
      batch_failed("TypeSafe's answer is not the JSON MailBend asked for", es, p)
    case Some{Jev.Reply{xs, tokens}}:
      Done{progress_add(receipt(p, Delivered{tokens}), xs)}

def answered(r: Asked, +es: List<&2, Jev.Entry>, keys: List<&2, String>, p: Progress)
  -> Tally():
  match r:
    case AskAnswered{body}:
      answered.put(Jev.reply(body, es, keys), es, p)
    case AskRefused{m}:
      batch_failed(m, es, p)
    case AskFailed{m}:
      batch_failed(m, es, p)
    case AskNotSent{m}:
      batch_failed(m, es, receipt(p, NotSent{}))

def answered_request(r: RequestResult, es: List<&2, Jev.Entry>, keys: List<&2, String>)
  -> Tally():
  RequestResult{a, p} = r
  answered(a, es, keys, p)

def not_asked(reason: String) -> String:
  "No request was sent after an earlier failure: " ++ reason

def stopped_step(s: Jev.Step, stop: Stopped) -> Tally():
  match s stop:
    case Jev.Skip{f, why} Stopped{reason, p}:
      Fail{Stopped{reason, progress_add(p, [Jev.Skipped{f, why}])}}
    case Jev.Ask{es} Stopped{+reason, p}:
      Fail{Stopped{reason, progress_add(p, entries_unchecked(es, not_asked(reason)))}}

def ask_once.send(
  cargo: Jev.Cargo,
  tries: Tries,
  +es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress
) -> IO(Tally()):
  do IO<Tally()>:
    r : RequestResult <- logged_ask(tries, cargo, es, p)
    return answered_request(r, es, keys)

# Sends the request for `es`, unless the call has already stopped.
def ask_once(
  tries: Tries,
  +es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  t: Tally()
) -> IO(Tally()):
  match t:
    case Fail{m}:
      IO.pure(Tally(), stopped_step(Jev.Ask{es}, m))
    case Done{p}:
      ask_once.send(Jev.cargo_of(es), tries, es, keys, p)

# A refused request split once into halves, each asked on its own; a
# refusal of either stops the call.
def ask_halves(
  +tries: Tries,
  +es: List<&2, Jev.Entry>,
  +keys: List<&2, String>,
  p: Progress
) -> IO(Tally()):
  +half = Nat.div(List.length(&2, Jev.Entry, es), 2n)
  start : Tally() = Done{p}
  do IO<Tally()>:
    first : Tally() <- ask_once(tries, List.take(&2, Jev.Entry, es, half), keys, start)
    ask_once(tries, List.drop(&2, Jev.Entry, es, half), keys, first)

def ask_batch.if(
  split: Bool,
  m: String,
  tries: Tries,
  es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress
) -> IO(Tally()):
  match split:
    case True{}:
      ask_halves(tries, es, keys, p)
    case False{}:
      IO.pure(Tally(), batch_failed(m, es, p))

def ask_batch.put(
  r: Asked,
  tries: Tries,
  +es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress
) -> IO(Tally()):
  match r:
    case AskRefused{m}:
      ask_batch.if(Nat.is_gt(List.length(&2, Jev.Entry, es), 1n), m, tries, es, keys, p)
    case _:
      IO.pure(Tally(), answered(r, es, keys, p))

def ask_batch.result(r: RequestResult, tries: Tries, es: List<&2, Jev.Entry>,
  keys: List<&2, String>) -> IO(Tally()):
  RequestResult{a, p} = r
  ask_batch.put(a, tries, es, keys, p)

# TypeSafe's 422 is a general validation error, so a refused request of two
# or more messages is split once, in case it was too large; a refusal of a
# half, or of a single message, stops the call with TypeSafe's reason.
def ask_batch.send(
  cargo: Jev.Cargo,
  +tries: Tries,
  +es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress
) -> IO(Tally()):
  do IO<Tally()>:
    r : RequestResult <- logged_ask(tries, cargo, es, p)
    ask_batch.result(r, tries, es, keys)

def ask_batch(
  +tries: Tries,
  +es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress
) -> IO(Tally()):
  ask_batch.send(Jev.cargo_of(es), tries, es, keys, p)

def ask_step.put(tries: Tries, s: Jev.Step, keys: List<&2, String>, p: Progress) -> IO(Tally()):
  match s:
    case Jev.Skip{f, reason}:
      IO.pure(Tally(), Done{progress_add(p, [Jev.Skipped{f, reason}])})
    case Jev.Ask{es}:
      ask_batch(tries, es, keys, p)

def ask_step(tries: Tries, s: Jev.Step, keys: List<&2, String>, t: Tally()) -> IO(Tally()):
  match t:
    case Fail{m}:
      IO.pure(Tally(), stopped_step(s, m))
    case Done{p}:
      ask_step.put(tries, s, keys, p)

# Takes the steps in order; once the call has stopped, no further request
# is sent.
def ask_steps(
  ss: List<&2, Jev.Step>,
  +tries: Tries,
  +keys: List<&2, String>,
  t: Tally()
) -> IO(Tally()):
  match ss:
    case Nil{}:
      IO.pure(Tally(), t)
    case s <> rest:
      do IO<Tally()>:
        next : Tally() <- ask_step(tries, s, keys, t)
        ask_steps(rest, tries, keys, next)

# Every request of `steps`, from no progress; `keys` are the category
# option keys Jev may choose.
def ask_all(tries: Tries, steps: List<&2, Jev.Step>, keys: List<&2, String>) -> IO(Tally()):
  ask_steps(steps, tries, keys, Done{Progress{[], []}})

# Asks about the messages `ms` with the options `opts`, whose categories
# are `names`.
def ask_options(
  +tries: Tries,
  c: Jev.Content,
  +ms: List<&2, Jev.Fetched>,
  names: List<&2, String>,
  +opts: Jev.Options,
  rows: J.Json
) -> IO(Tally()):
  do IO<Tally()>:
    mask : Bool <- otp_jev()
    redaction : Jev.Redaction =
      Jev.annotated_redaction(mask, ms, OtpRead.codes(ask_jev.known(tries)), rows)
    ask_all(tries, Jev.requests_masked(c, ms, opts, redaction), Jev.option_keys(names, opts))

# Messages to ask about
# ---------------------

# The most UIDs one call of a Jev tool asks about.
def jev_limit() -> U32:
  50

# In body mode each message is fetched up to this many bytes, of which Jev
# sees at most Jev.max_text bytes of text (see Jev.seen_text).
def jev_max() -> U32:
  262144

def jev_uids.if(over: Bool, tool: String, us: List<&2, U32>) -> Uids():
  match over:
    case True{}:
      Fail{tool ++ " takes at most " ++ U32.show(jev_limit()) ++ " UIDs per call"}
    case False{}:
      Done{asc(unseen(us, []))}

# The UIDs of a call of the Jev tool `tool`: each once, ascending.
def jev_uids(tool: String, u: Uids()) -> Uids():
  match u:
    case Fail{m}:
      Fail{m}
    case Done{+us}:
      jev_uids.if(Nat.is_gt(List.length(&2, U32, us), U32.to_nat(jev_limit())), tool, us)

def fetched_list(ms: List<&2, I.Msg>, +max: U32) -> List<&2, Jev.Fetched>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      Jev.Fetched{Jev.facts_of(m), Jev.text_of(m, max), 0} <> fetched_list(t, max)

# Changing mail
# =============

# A change or send the gates blocked: why, and what they found.
def gate_blocked(reason: String, report: List<&2, J.Json>) -> Policy.Out:
  Policy.Partial{J.obj(J.kv("ok", J.bool(False{})) <> J.kv("error", J.str(reason)) <> report)}

def gate_blocked.coded(reason: String, code: Policy.ErrorCode, report: List<&2, J.Json>) -> Policy.Out:
  gate_blocked(reason, List.append(&2, J.Json, Policy.error_fields(code, False{}), report))

# Change results
# --------------

def minus(xs: List<&2, U32>, +ys: List<&2, U32>) -> List<&2, U32>:
  match xs:
    case Nil{}:
      []
    case +x <> t:
      List.filter.put(U32, x, minus(t, ys), Bool.not(uid_in(x, ys)))

def none_exist(folder: String) -> String:
  "none of these UIDs exist in " ++ folder ++ "; nothing was changed"

def changed_found.if(
  none: Bool,
  +found: List<&2, U32>,
  uids: List<&2, U32>,
  folder: String,
  kvs: List<&2, J.Json>
) -> Policy.Out:
  match none:
    case True{}:
      Policy.Err{none_exist(folder)}
    case False{}:
      ok_obj(List.append(&2, J.Json, kvs, [
        J.kv("changed", uids_json(found)),
        J.kv("missing", uids_json(minus(uids, found)))
      ]))

# The result of a change: which requested UIDs existed when it ran (`found`,
# from the guard's UID SEARCH) and which did not. If none existed, nothing
# changed.
def changed_found(
  +found: List<&2, U32>,
  uids: List<&2, U32>,
  folder: String,
  kvs: List<&2, J.Json>
) -> Policy.Out:
  changed_found.if(List.is_empty(&2, U32, found), found, uids, folder, kvs)

def changed_of(
  lines: List<&2, I.RLine>,
  uids: List<&2, U32>,
  folder: String,
  kvs: List<&2, J.Json>
) -> Policy.Out:
  changed_found(asc(I.search_uids(lines)), uids, folder, kvs)

def changed_out(r: Run(), uids: List<&2, U32>, folder: String, kvs: List<&2, J.Json>) -> Policy.Out:
  match r:
    case Fail{m}:
      Policy.CodedErr{m}
    case Done{lines}:
      changed_of(lines, uids, folder, kvs)

def limit_done(found: List<&2, U32>, +lowest: U32) -> List<&2, U32>:
  match found:
    case Nil{}:
      []
    case +uid <> tail:
      List.filter.put(U32, uid, limit_done(tail, lowest), U32.is_ge(uid, lowest))

def limit_completed(evidence: Maybe<&2, SearchUids.Limit>, +found: List<&2, U32>)
  -> Maybe<&2, List<&2, U32>>:
  match evidence:
    case None{}:
      None{}
    case Some{SearchUids.Limit{count, +lowest}}:
      +done = limit_done(found, lowest)
      Bool.pick(Maybe<&2, List<&2, U32>>,
        uid_in(lowest, done) && Nat.is_eq(List.length(&2, U32, done), U32.to_nat(count)),
        Some{done}, None{})

# A tagged OK with a valid cutoff proves that UID was processed. When every
# candidate at or above it is required to reach the reported count, it
# identifies the whole suffix. A SEARCH snapshot never supplies candidates.
def limit_processed.partial(exact: Maybe<&2, List<&2, U32>>, +lowest: U32,
  uids: List<&2, U32>) -> List<&2, U32>:
  match exact:
    case Some{done}:
      done
    case None{}:
      List.filter.put(U32, lowest, [], uid_in(lowest, uids))

def limit_processed(boundary: Maybe<&2, SearchUids.Limit>, +uids: List<&2, U32>)
  -> List<&2, U32>:
  match boundary:
    case None{}:
      []
    case Some{SearchUids.Limit{count, +lowest}}:
      limit_processed.partial(limit_completed(Some{SearchUids.Limit{count, lowest}}, uids),
        lowest, uids)

def limit_skipped(boundary: Maybe<&2, SearchUids.Limit>, +uids: List<&2, U32>)
  -> List<&2, U32>:
  match boundary:
    case None{}:
      []
    case Some{SearchUids.Limit{count, lowest}}:
      minus(uids, limit_done(uids, lowest))

type MutationPartition is Data:
  MutationPartition{done: List<&2, U32>, missing: List<&2, U32>, skipped: List<&2, U32>,
    unknown: List<&2, U32>}

# Only UIDs already allocated before SEARCH can be proved missing by its reply.
def guard_missing.below(uids: List<&2, U32>, +next: U32) -> List<&2, U32>:
  match uids:
    case Nil{}:
      []
    case +uid <> rest:
      List.filter.put(U32, uid, guard_missing.below(rest, next), U32.is_lt(uid, next))

def guard_missing.found(found: Maybe<&2, List<&2, U32>>, next: Maybe<&2, U32>,
  uids: List<&2, U32>) -> List<&2, U32>:
  match found next:
    case Some{present} Some{uidnext}:
      guard_missing.below(minus(uids, present), uidnext)
    case _ _:
      []

def guard_missing(+lines: List<&2, I.RLine>, select: U32, search: U32,
  uids: List<&2, U32>) -> List<&2, U32>:
  guard_missing.found(Await.search(I.replies(lines, search)),
    new_now.code(I.replies(lines, select), "UIDNEXT"), uids)

def common_uids(uids: List<&2, U32>, +other: List<&2, U32>) -> List<&2, U32>:
  match uids:
    case Nil{}:
      []
    case +uid <> rest:
      List.filter.put(U32, uid, common_uids(rest, other), uid_in(uid, other))

def mutation_partition(
  +uids: List<&2, U32>, observed: List<&2, U32>, missing: List<&2, U32>, skipped: List<&2, U32>
) -> MutationPartition:
  +done = common_uids(uids, observed)
  +remaining = minus(uids, done)
  +absent = minus(missing, done)
  +not_changed = minus(common_uids(remaining, skipped), absent)
  MutationPartition{done, absent, not_changed, minus(minus(remaining, absent), not_changed)}

def partition_fields(p: MutationPartition) -> List<&2, J.Json>:
  MutationPartition{done, missing, skipped, unknown} = p
  [J.kv("changed", uids_json(done)), J.kv("missing", uids_json(missing)),
    J.kv("not_changed", uids_json(skipped)), J.kv("unknown", uids_json(unknown))]

def mutation_partial(folder: String, message: String, p: MutationPartition) -> Policy.Out:
  Policy.Partial{J.obj(List.append(&2, J.Json, [
    J.kv("ok", J.bool(False{})),
    J.kv("partial", J.bool(True{})),
    J.kv("folder", J.str(folder)),
    J.kv("message", J.str(message))
  ], partition_fields(p)))}

def command_cutoff(+lines: List<&2, I.RLine>, +n: U32) -> Maybe<&2, SearchUids.Limit>:
  Bool.pick(Maybe<&2, SearchUids.Limit>, ok_at(lines, n),
    SearchUids.limit_boundary(SearchUids.command_limits(lines, n)), None{})

def guard_failure(+lines: List<&2, I.RLine>, +n: U32, p: Policy.Proc) -> String:
  Bool.pick(String, List.is_empty(&2, String, SearchUids.command_limits(lines, n)),
    first_of(run_failure(imap_result(p)), "the UID guard did not complete"),
    Bool.pick(String, String.is_empty(I.status(lines, n)),
      "the connection failed during the UID guard SEARCH; nothing was changed",
      "the UID guard SEARCH returned MESSAGELIMIT; nothing was changed"))

# Flags
# -----

# What mark_uids changes: \Seen; \Flagged, with a colour or keeping the
# current one; or \Flagged and every colour bit cleared.
type Mark is Data:
  MarkSeen{seen: Bool}
  MarkFlag{colour: Maybe<&2, I.Colour>}
  MarkUnflag{}
  MarkKeyword{keyword: String, add: Bool}

# A changed message's flags as a flag change's trailing FETCH last reported
# them; None when no FETCH with FLAGS named its UID.
type Observed is Data:
  Observed{uid: U32, flags: Maybe<&2, List<&2, String>>}

# Which of a plan's stores store_changes picks: those answered OK, or those
# that may have run unanswered (with `lost`, the transcript is not whole).
type Answer is Data:
  Acked{}
  Unanswered{lost: Bool}

# Where a stopped flag change got to: the store changes acknowledged, those
# that may have run unanswered, and whether every store was acknowledged.
type Cut is Data:
  Cut{acked: List<&2, String>, unconfirmed: List<&2, String>, all_acked: Bool}

def mark_plan(uids: List<&2, U32>, folder: String, mark: Mark, uidv: U32) -> List<&2, I.Cmd>:
  match mark:
    case MarkSeen{seen}:
      Ops.plan_mark(folder, uids, seen, uidv)
    case MarkFlag{colour}:
      Ops.plan_flag(folder, uids, colour, uidv)
    case MarkUnflag{}:
      Ops.plan_unflag(folder, uids, uidv)
    case MarkKeyword{keyword, add}:
      Ops.plan_tag(folder, uids, add, uidv, keyword)

def mark_fields(folder: String, key: String, b: Bool) -> List<&2, J.Json>:
  [J.kv("ok", J.bool(True{})), J.kv("folder", J.str(folder)), J.kv(key, J.bool(b))]

# The fields a mark result opens with: the folder and what was set.
def mark_kvs(folder: String, mark: Mark) -> List<&2, J.Json>:
  match mark:
    case MarkSeen{seen}:
      mark_fields(folder, "seen", seen)
    case MarkFlag{colour}:
      mark_fields(folder, "flagged", True{})
    case MarkUnflag{}:
      mark_fields(folder, "flagged", False{})
    case MarkKeyword{keyword, add}:
      J.kv("keyword", J.str(keyword)) <> mark_fields(folder, "tagged", add)

# The colour a mark sets explicitly, if any.
def mark_colour(mark: Mark) -> Maybe<&2, I.Colour>:
  match mark:
    case MarkFlag{colour}:
      colour
    case _:
      None{}

def last_flags.put(
  matched: Bool, values: List<&2, I.Value>, last: Maybe<&2, List<&2, String>>
) -> Maybe<&2, List<&2, String>>:
  match matched:
    case True{}:
      Some{I.Value.texts(values)}
    case False{}:
      last

# The flags of the last FETCH for `uid` in `ms`, which are in wire order.
def last_flags(
  ms: List<&2, I.Msg>,
  +uid: U32,
  last: Maybe<&2, List<&2, String>>
) -> Maybe<&2, List<&2, String>>:
  match ms:
    case Nil{}:
      last
    case I.Msg{u, flags, date, size, headers, body, _} <> t:
      last_flags(t, uid, last_flags.put(U32.is_eq(u, uid), flags, last))

def observed(uids: List<&2, U32>, +ms: List<&2, I.Msg>) -> List<&2, Observed>:
  match uids:
    case Nil{}:
      []
    case +u <> t:
      Observed{u, last_flags(ms, u, None{})} <> observed(t, ms)

def observed_json(os: List<&2, Observed>) -> List<&2, J.Json>:
  match os:
    case Nil{}:
      []
    case Observed{uid, flags} <> t:
      J.obj([J.kv("uid", J.num(uid)), J.kv("flags", maybe_strs(flags))]) <> observed_json(t)

# mail_refresh
# ------------

def unique_sorted_uids(xs: List<&2, U32>, prev: U32) -> List<&2, U32>:
  match xs:
    case Nil{}:
      []
    case +u <> t:
      List.filter.put(U32, u, unique_sorted_uids(t, u), Bool.not(U32.is_eq(u, prev)))

# Duplicates count against the input bound before deduplication.
def refresh_request(+args: J.Json) -> Uids():
  do Result<&2, &2, String, List<&2, U32>>:
    +us : List<&2, U32> <- uids_arg(args)
    bound : Unit <- Policy.checked(Bool.pick(String,
      Nat.is_gt(List.length(&2, U32, us), 100n), "mail_refresh takes at most 100 UIDs", ""))
    pinned : Unit <- Policy.checked(Bool.pick(String, U32.is_zero(uidv_arg(args)),
      uidv_missing(), ""))
    folder : Unit <- Policy.checked(Bool.pick(String, U32.is_gt(C.utf8_len(folder_arg(args)), 1024),
      "mail_refresh folder exceeds 1024 UTF-8 bytes", ""))
    return unique_sorted_uids(asc(us), 0)

# A complete SEARCH is exactly one canonical response, containing only
# requested positive UIDs. Reject malformed/overflowing tokens, extra
# lines, literals and unsolicited UIDs rather than interpreting them as empty.
def refresh_search.numbers(ws: List<&2, String>, +asked: List<&2, U32>)
  -> Maybe<&2, List<&2, U32>>:
  match ws:
    case Nil{}:
      Some{[]}
    case +w <> t:
      do Maybe<&2, List<&2, U32>>:
        +u : U32 <- U32.read(w)
        valid : Unit <- Bool.pick(Maybe<&2, Unit>,
          String.eq(U32.show(u), w) && uid_in(u, asked), Some{Unit{}}, None{})
        rest : List<&2, U32> <- refresh_search.numbers(t, asked)
        return u <> rest

def refresh_search.line(text: String, asked: List<&2, U32>)
  -> Maybe<&2, List<&2, U32>>:
  match text:
    case "* SEARCH":
      Some{[]}
    case _:
      refresh_search.numbers(String.split(String.drop(text, 9n), ' '), asked)

def refresh_search(~normalize_line: String -> String, lines: List<&2, I.RLine>, asked: List<&2, U32>)
  -> Maybe<&2, List<&2, U32>>:
  match lines:
    case I.RLine{text, Nil{}} <> Nil{}:
      +line = normalize_line(text)
      do Maybe<&2, List<&2, U32>>:
        prefix : Unit <- Bool.pick(Maybe<&2, Unit>,
          String.eq(line, "* SEARCH") || String.starts_with(line, "* SEARCH "),
          Some{Unit{}}, None{})
        return_from : List<&2, U32> <- refresh_search.line(line, asked)
        return return_from
    case _:
      None{}

# Tag readback can treat the tokenizer's bare NIL as a keyword inside a list.
# A scalar FLAGS NIL gives no flag evidence for any caller.
def refresh_flags.atoms(vs: List<&2, I.Value>, allow_nil: Bool) -> Bool:
  match vs allow_nil:
    case Nil{} _:
      True{}
    case I.VAtom{+s} <> t allow_nil:
      Bool.not(String.is_empty(s)) && refresh_flags.atoms(t, allow_nil)
    case I.VNil{} <> t True{}:
      refresh_flags.atoms(t, True{})
    case _ _:
      False{}

def refresh_flags.value(v: I.Value, allow_nil: Bool) -> Bool:
  match v:
    case I.VList{vs}:
      refresh_flags.atoms(vs, allow_nil)
    case _:
      False{}

def refresh_flags.pairs(vs: List<&2, I.Value>, +seen: Bool, +allow_nil: Bool) -> Bool:
  match vs:
    case Nil{}:
      seen
    case I.VAtom{k} <> v <> rest:
      +flags = String.eq(String.to_upper(k), "FLAGS")
      (Bool.not(flags && seen) && (Bool.not(flags) || refresh_flags.value(v, allow_nil)) &&
        refresh_flags.pairs(rest, seen || flags, allow_nil))
    case _:
      False{}

def refresh_flags.msg(vs: List<&2, I.Value>, allow_nil: Bool) -> List<&2, I.Msg>:
  match vs:
    case I.VAtom{n} <> I.VAtom{f} <> I.VList{+items} <> Nil{}:
      I.msg_of.if(String.eq(String.to_upper(f), "FETCH") &&
        Maybe.is_some(&2, U32, positive(U32.read(n))) && refresh_flags.pairs(items, False{}, allow_nil),
        items)
    case _:
      []

# The general parser closes unfinished lists for partial-message recovery.
# Metadata evidence must instead end outside every list, string and literal.
def refresh_flags.tokens(t: I.Tokenizer, allow_nil: Bool) -> List<&2, I.Msg>:
  match t:
    case I.Tokenizer{I.TPlain{}, vs <> Nil{}, Nil{}}:
      refresh_flags.msg(List.reverse(&2, I.Value, vs), allow_nil)
    case _:
      []

def refresh_flags.go(lines: List<&2, I.RLine>, +allow_nil: Bool) -> List<&2, I.Msg>:
  match lines:
    case Nil{}:
      []
    case I.RLine{text, lits} <> t:
      List.append(&2, I.Msg, refresh_flags.tokens(
        I.tokens.go(String.drop(text, 2n), I.Tokenizer{I.TPlain{}, [[]], lits}), allow_nil),
        refresh_flags.go(t, allow_nil))

def refresh_flags(lines: List<&2, I.RLine>) -> List<&2, I.Msg>:
  refresh_flags.go(lines, False{})

# Partition only the caller's identities. Null flags mean unknown, even
# when SEARCH found the UID. Absence is local to this mailbox at SEARCH.
def refresh_partition(us: List<&2, U32>, +found: List<&2, U32>, +ms: List<&2, I.Msg>)
  -> List<&2, Observed>:
  match us:
    case Nil{}:
      []
    case +u <> t:
      List.filter.put(Observed, Observed{u, last_flags(ms, u, None{})},
        refresh_partition(t, found, ms), uid_in(u, found))

def refresh_absent(us: List<&2, U32>, +found: List<&2, U32>) -> List<&2, U32>:
  match us:
    case Nil{}:
      []
    case +u <> t:
      List.filter.put(U32, u, refresh_absent(t, found), Bool.not(uid_in(u, found)))

def refresh_unknown(os: List<&2, Observed>) -> List<&2, U32>:
  match os:
    case Nil{}:
      []
    case Observed{u, None{}} <> t:
      u <> refresh_unknown(t)
    case _ <> t:
      refresh_unknown(t)

def refresh_present(os: List<&2, Observed>) -> List<&2, Observed>:
  match os:
    case Nil{}:
      []
    case Observed{u, Some{fs}} <> t:
      Observed{u, Some{fs}} <> refresh_present(t)
    case _ <> t:
      refresh_present(t)

def refresh_out(
  folder: String, uidv: Maybe<&2, U32>, +reset: Bool, +unknown: List<&2, U32>,
  absent: List<&2, U32>, present: List<&2, Observed>, reason: String
) -> Policy.Out:
  ok_obj([
    J.kv("folder", J.str(folder)), J.kv("uidvalidity", maybe_num(uidv)),
    J.kv("reset_required", J.bool(reset)),
    J.kv("complete", J.bool(Bool.not(reset) && List.is_empty(&2, U32, unknown))),
    J.kv("present", J.arr(observed_json(present))),
    J.kv("absent", uids_json(absent)), J.kv("unknown", uids_json(unknown)),
    J.kv("reason", J.str(reason))
  ])

def refresh_failed.put(out: Policy.Out) -> Policy.Out:
  match out:
    case Policy.Ok{j}:
      Policy.Partial{j}
    case _:
      out

# Protocol failures retain bounded evidence but remain visible as tool errors.
def refresh_failed(
  folder: String, uidv: Maybe<&2, U32>, us: List<&2, U32>, reason: String
) -> Policy.Out:
  refresh_failed.put(refresh_out(folder, uidv, False{}, us, [], [], reason))

def refresh_found(
  search: Maybe<&2, List<&2, U32>>, lines: List<&2, I.RLine>,
  +us: List<&2, U32>, folder: String, uidv: Maybe<&2, U32>
) -> Policy.Out:
  match search:
    case None{}:
      refresh_failed(folder, uidv, us, "incomplete SEARCH evidence")
    case Some{+found}:
      +os = refresh_partition(us, found, refresh_flags(I.replies(lines, 2)))
      refresh_out(folder, uidv, False{}, refresh_unknown(os), refresh_absent(us, found),
        refresh_present(os), "")

def refresh_result.if(
  complete: Bool, +lines: List<&2, I.RLine>, +us: List<&2, U32>,
  folder: String, uidv: Maybe<&2, U32>
) -> Policy.Out:
  match complete:
    case False{}:
      refresh_failed(folder, uidv, us, "incomplete protocol evidence")
    case True{}:
      refresh_found(refresh_search(s => s, I.replies(lines, 3), us), lines, us, folder, uidv)

def refresh_result(
  r: Run(), us: List<&2, U32>, folder: String, +uidv: Maybe<&2, U32>
) -> Policy.Out:
  match r:
    case Fail{m}:
      refresh_failed(folder, uidv, us, Policy.error_message(m))
    case Done{+lines}:
      refresh_result.if(Maybe.is_some(&2, U32, uidv) &&
        ok_at(lines, 1) && ok_at(lines, 2) && ok_at(lines, 3),
        lines, us, folder, uidv)

def refresh_proc.if(
  reset: Bool, p: Policy.Proc, us: List<&2, U32>, folder: String, uidv: Maybe<&2, U32>
) -> Policy.Out:
  match reset:
    case True{}:
      refresh_out(folder, uidv, True{}, [], [], [], "discard this mailbox's cached UIDs")
    case False{}:
      refresh_result(imap_result(p), us, folder, uidv)

def refresh_proc(+p: Policy.Proc, us: List<&2, U32>, folder: String, want: U32) -> Policy.Out:
  +lines = proc_lines(p)
  +now = positive(I.ok_code(I.replies(lines, 1), "UIDVALIDITY"))
  reset = ok_at(lines, 1) && Maybe.is_some(&2, U32, now) && Bool.not(uidv_is(now, want))
  refresh_proc.if(reset, p, us, folder, now)

# JSON escaping can expand flags. Bound the tool result too, with no
# identity decisions retained when rendering would exceed the result cap.
def refresh_bounded.if(
  over: Bool, out: Policy.Out, us: List<&2, U32>, folder: String, uidv: U32
) -> Policy.Out:
  match over:
    case True{}:
      refresh_failed(folder, Some{uidv}, us, "result exceeds 256 KiB")
    case False{}:
      out

def refresh_bounded(out: Policy.Out, us: List<&2, U32>, folder: String, uidv: U32) -> Policy.Out:
  match out:
    case Policy.Ok{+j}:
      refresh_bounded.if(U32.is_gt(C.utf8_len(J.show(j)), 262144), Policy.Ok{j}, us, folder, uidv)
    case Policy.Partial{+j}:
      refresh_bounded.if(U32.is_gt(C.utf8_len(J.show(j)), 262144), Policy.Partial{j}, us,
        folder, uidv)
    case _:
      out

def refresh_full(+path: String, +us: List<&2, U32>, +folder: String, +uidv: U32) -> IO(Policy.Out):
  do IO<Policy.Out>:
    p : Policy.Proc <- imap_proc.at(path, Ops.plan_refresh(folder, us, uidv),
      Some{ImapTransport.Budget{262144, 30000}})
    return refresh_bounded(refresh_proc(p, us, folder, uidv), us, folder, uidv)

type RefreshAttempt is Data:
  RefreshFallback{}
  RefreshTryCondstore{}
  RefreshEnableRefused{condstore: Bool}
  RefreshAnswer{out: Policy.Out}

type RefreshEvidence is Data:
  RefreshEvidence{absent: List<&2, U32>, messages: List<&2, I.Msg>}

def refresh_delta_absent(us: List<&2, U32>, +spans: List<&2, RefreshDelta.Span>) -> List<&2, U32>:
  match us:
    case Nil{}:
      []
    case +u <> rest:
      List.filter.put(U32, u, refresh_delta_absent(rest, spans), RefreshDelta.in_spans(u, spans))

def refresh_delta_present(us: List<&2, U32>, +absent: List<&2, U32>, +ms: List<&2, I.Msg>)
  -> List<&2, Observed>:
  match us:
    case Nil{}:
      []
    case +u <> rest:
      List.filter.put(Observed, Observed{u, last_flags(ms, u, None{})},
        refresh_delta_present(rest, absent, ms), Bool.not(uid_in(u, absent)))

def refresh_delta_out(folder: String, uidv: U32, highest: String, +us: List<&2, U32>,
  +absent: List<&2, U32>, ms: List<&2, I.Msg>) -> Policy.Out:
  present = refresh_present(refresh_delta_present(us, absent, ms))
  ok_obj([J.kv("folder", J.str(folder)), J.kv("uidvalidity", J.num(uidv)),
    J.kv("reset_required", J.bool(False{})), J.kv("complete", J.bool(True{})),
    J.kv("present", J.arr(observed_json(present))), J.kv("absent", uids_json(absent)),
    J.kv("unknown", J.arr([])), J.kv("reason", J.str("")),
    J.kv("highest_modseq", J.str(highest))])

def refresh_delta_evidence(mode: I.RefreshMode, +lines: List<&2, I.RLine>, +us: List<&2, U32>)
  -> Maybe<&2, RefreshEvidence>:
  match mode:
    case I.Qresync{}:
      +examined = FolderStatus.replies(lines, 3)
      do Maybe<&2, RefreshEvidence>:
        spans : List<&2, RefreshDelta.Span> <- RefreshDelta.vanished(examined)
        messages : List<&2, I.Msg> <- RefreshDelta.fetched(examined, False{})
        return RefreshEvidence{refresh_delta_absent(us, spans), messages}
    case I.Condstore{}:
      do Maybe<&2, RefreshEvidence>:
        found : List<&2, U32> <- refresh_search(
          s => String.to_upper(s), FolderStatus.replies(lines, 4), us)
        messages : List<&2, I.Msg> <- RefreshDelta.fetched(FolderStatus.replies(lines, 3), True{})
        return RefreshEvidence{refresh_absent(us, found), messages}

def refresh_delta_result(highest: Maybe<&2, String>,
  evidence: Maybe<&2, RefreshEvidence>, +us: List<&2, U32>,
  +folder: String, +uidv: U32) -> RefreshAttempt:
  match highest evidence:
    case Some{next} Some{RefreshEvidence{absent, msgs}}:
      RefreshAnswer{refresh_bounded(refresh_delta_out(folder, uidv, next, us, absent, msgs),
        us, folder, uidv)}
    case _ _:
      RefreshAnswer{refresh_failed(folder, Some{uidv}, us, "incomplete delta evidence")}

def refresh_delta_ready(+mode: I.RefreshMode, +lines: List<&2, I.RLine>,
  +select: List<&2, I.RLine>, +us: List<&2, U32>, folder: String, +want: U32,
  +checkpoint: String) -> RefreshAttempt:
  +highest = RefreshDelta.highest(select)
  +valid = Maybe.default(&2, Bool, Maybe.map(&2, String, Bool,
    next => FolderStatus.decimal_le(checkpoint, next), highest), False{})
  refresh_delta_result(Bool.pick(Maybe<&2, String>, valid, highest, None{}),
    refresh_delta_evidence(mode, lines, us), us, folder, want)

def refresh_delta_selected.uid(same: Bool, no_modseq: Bool, code: U32, +uidv: U32,
  mode: I.RefreshMode, lines: List<&2, I.RLine>, select: List<&2, I.RLine>,
  us: List<&2, U32>, folder: String, checkpoint: String) -> RefreshAttempt:
  match same no_modseq code:
    case False{} _ _:
      RefreshAnswer{refresh_out(folder, Some{uidv}, True{}, [], [], [], "discard this mailbox's cached UIDs")}
    case True{} True{} 0:
      RefreshFallback{}
    case True{} True{} 5:
      RefreshFallback{}
    case True{} False{} 0:
      refresh_delta_ready(mode, lines, select, us, folder, uidv, checkpoint)
    case _ _ _:
      RefreshAnswer{refresh_failed(folder, Some{uidv}, us, "incomplete delta session")}

def refresh_delta_selected(+ok: Bool, +no_modseq: Bool, +code: U32, now: Maybe<&2, U32>,
  mode: I.RefreshMode, +lines: List<&2, I.RLine>, select: List<&2, I.RLine>,
  +us: List<&2, U32>, +folder: String, +want: U32, checkpoint: String) -> RefreshAttempt:
  match ok now:
    case True{} Some{+uidv}:
      refresh_delta_selected.uid(U32.is_eq(uidv, want), no_modseq, code, uidv, mode,
        lines, select, us, folder, checkpoint)
    case _ _:
      RefreshAnswer{refresh_failed(folder, None{}, us, "mailbox identity could not be verified")}

def refresh_delta_unavailable(+mode: I.RefreshMode, +caps: List<&2, String>) -> RefreshAttempt:
  match mode:
    case I.Qresync{}:
      Bool.pick(RefreshAttempt, I.has_cap(caps, "CONDSTORE"), RefreshTryCondstore{}, RefreshFallback{})
    case I.Condstore{}:
      RefreshFallback{}

def refresh_delta_supported(mode: I.RefreshMode, caps: List<&2, String>) -> Bool:
  match mode:
    case I.Qresync{}:
      I.has_cap(caps, "QRESYNC")
    case I.Condstore{}:
      I.has_cap(caps, "CONDSTORE")

def refresh_delta_examine_tag(mode: I.RefreshMode) -> U32:
  match mode:
    case I.Qresync{}:
      3
    case I.Condstore{}:
      2

def refresh_delta_mailbox(+mode: I.RefreshMode, +lines: List<&2, I.RLine>, code: U32,
  us: List<&2, U32>, folder: String, want: U32, checkpoint: String) -> RefreshAttempt:
  +tag = refresh_delta_examine_tag(mode)
  +select = FolderStatus.replies(lines, tag)
  refresh_delta_selected(ok_at(lines, tag), RefreshDelta.no_modseq(select), code,
    RefreshDelta.uidvalidity(select), mode, lines, select, us, folder, want, checkpoint)

# Exit 5 with a completed ENABLE and no EXAMINE reply means the helper
# stopped at ENABLE. A transport error or EXAMINE refusal has other evidence.
def refresh_enable_refused(mode: I.RefreshMode, +lines: List<&2, I.RLine>, code: U32) -> Bool:
  match mode code:
    case I.Qresync{} 5:
      +enable = I.status(lines, 2)
      (String.eq(enable, "OK") || I.is_refusal(enable)) && String.is_empty(I.status(lines, 3))
    case _ _:
      False{}

def refresh_delta_capability(supported: Bool, enable_refused: Bool,
  mode: I.RefreshMode, caps: List<&2, String>,
  lines: List<&2, I.RLine>, +code: U32, us: List<&2, U32>,
  folder: String, want: U32, checkpoint: String) -> RefreshAttempt:
  match supported enable_refused:
    case True{} True{}:
      RefreshEnableRefused{I.has_cap(caps, "CONDSTORE")}
    case True{} False{}:
      refresh_delta_mailbox(mode, lines, code, us, folder, want, checkpoint)
    case False{} _:
      Bool.pick(RefreshAttempt, U32.is_eq(code, 5), refresh_delta_unavailable(mode, caps),
        RefreshAnswer{refresh_failed(folder, None{}, us, "incomplete capability session")})

def refresh_delta_proc.cap(caps: Maybe<&2, List<&2, String>>, +mode: I.RefreshMode,
  +lines: List<&2, I.RLine>, +code: U32, us: List<&2, U32>, folder: String,
  want: U32, checkpoint: String) -> RefreshAttempt:
  match caps:
    case Some{+cs}:
      refresh_delta_capability(refresh_delta_supported(mode, cs),
        refresh_enable_refused(mode, lines, code), mode, cs, lines, code, us, folder, want, checkpoint)
    case None{}:
      RefreshAnswer{refresh_failed(folder, None{}, us, "incomplete capability evidence")}

def refresh_delta_transcript(out: String, mode: I.RefreshMode, code: U32, us: List<&2, U32>,
  folder: String, want: U32, checkpoint: String) -> RefreshAttempt:
  +lines = I.frame(out)
  refresh_delta_proc.cap(FolderStatus.caps(lines), mode, lines, code, us, folder, want, checkpoint)

def refresh_delta_proc(p: Policy.Proc, mode: I.RefreshMode, us: List<&2, U32>,
  folder: String, want: U32, checkpoint: String) -> RefreshAttempt:
  match p:
    case Policy.ProcOk{0, out, _}:
      refresh_delta_transcript(out, mode, 0, us, folder, want, checkpoint)
    case Policy.ProcOk{5, out, _}:
      refresh_delta_transcript(out, mode, 5, us, folder, want, checkpoint)
    case _:
      RefreshAnswer{refresh_failed(folder, None{}, us, run_failure(imap_result(p)))}

def refresh_delta_run(+mode: I.RefreshMode, path: String, +us: List<&2, U32>, +folder: String,
  +uidv: U32, +checkpoint: String) -> IO(RefreshAttempt):
  do IO<RefreshAttempt>:
    p : Policy.Proc <- imap_proc.at(path, Ops.plan_refresh_delta(mode, folder, us, uidv, checkpoint),
      Some{ImapTransport.Budget{262144, 30000}})
    return refresh_delta_proc(p, mode, us, folder, uidv, checkpoint)

def refresh_delta_fallback(attempt: RefreshAttempt, path: String, us: List<&2, U32>,
  folder: String, uidv: U32) -> IO(Policy.Out):
  match attempt:
    case RefreshAnswer{out}:
      pure_out(out)
    case _:
      refresh_full(path, us, folder, uidv)

def refresh_retry_condstore(try_condstore: Bool, +path: String, +us: List<&2, U32>,
  +folder: String, +uidv: U32, checkpoint: String) -> IO(Policy.Out):
  match try_condstore:
    case True{}:
      do IO<Policy.Out>:
        next : RefreshAttempt <- refresh_delta_run(I.Condstore{}, path, us, folder, uidv, checkpoint)
        refresh_delta_fallback(next, path, us, folder, uidv)
    case False{}:
      refresh_full(path, us, folder, uidv)

def refresh_enable_note(fields: J.Json) -> J.Json:
  match fields:
    case J.JCons{J.JKv{"reason", J.JStr{""}}, rest}:
      J.JCons{J.kv("reason", J.str("QRESYNC ENABLE was not acknowledged")), rest}
    case J.JCons{field, rest}:
      J.JCons{field, refresh_enable_note(rest)}
    case _:
      fields

def refresh_enable_result(out: Policy.Out, us: List<&2, U32>, folder: String, uidv: U32) -> Policy.Out:
  match out:
    case Policy.Ok{J.JObj{fields}}:
      refresh_bounded(Policy.Ok{J.JObj{refresh_enable_note(fields)}}, us, folder, uidv)
    case _:
      out

def refresh_delta_continue(attempt: RefreshAttempt, path: String, +us: List<&2, U32>,
  +folder: String, +uidv: U32, checkpoint: String) -> IO(Policy.Out):
  match attempt:
    case RefreshTryCondstore{}:
      refresh_retry_condstore(True{}, path, us, folder, uidv, checkpoint)
    case RefreshEnableRefused{condstore}:
      do IO<Policy.Out>:
        out : Policy.Out <- refresh_retry_condstore(condstore, path, us, folder, uidv, checkpoint)
        return refresh_enable_result(out, us, folder, uidv)
    case _:
      refresh_delta_fallback(attempt, path, us, folder, uidv)

def refresh_with_checkpoint.checked(modseq: Maybe<&2, String>, +path: String, +us: List<&2, U32>,
  +folder: String, +uidv: U32) -> IO(Policy.Out):
  match modseq:
    case None{}:
      pure_out(invalid_argument("modseq must be a positive 63-bit decimal string"))
    case Some{+checkpoint}:
      do IO<Policy.Out>:
        first : RefreshAttempt <- refresh_delta_run(I.Qresync{}, path, us, folder, uidv, checkpoint)
        refresh_delta_continue(first, path, us, folder, uidv, checkpoint)

def refresh_with_checkpoint(arg: Maybe<&2, J.Json>, +path: String, +us: List<&2, U32>,
  +folder: String, +uidv: U32) -> IO(Policy.Out):
  match arg:
    case None{}:
      refresh_full(path, us, folder, uidv)
    case Some{J.JStr{s}}:
      refresh_with_checkpoint.checked(RefreshDelta.checkpoint(s), path, us, folder, uidv)
    case Some{_}:
      pure_out(Policy.Err{"modseq must be a positive 63-bit decimal string"})

def t_refresh.put(req: Uids(), +folder: String, +uidv: U32, modseq: Maybe<&2, J.Json>) -> IO(Policy.Out):
  match req:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{+us}:
      do IO<Policy.Out>:
        path : String <- env_or("MAILBEND_TLS_HELPER", "")
        refresh_with_checkpoint(modseq, path, us, folder, uidv)

def t_refresh(+args: J.Json) -> IO(Policy.Out):
  t_refresh.put(refresh_request(args), folder_arg(args), uidv_arg(args), J.get(args, "modseq"))

# Whether a message has a colour bit exactly when the colour sets it.
def bit_shown(flags: List<&2, String>, want: Bool, f: I.Flag) -> Bool:
  Bool.not(Bool.xor(want, I.has_attr(flags, I.flag_name(f))))

# Whether a message's flags show the colour: Apple Mail reads it from
# $MailFlagBit0..2 while \Flagged is set.
def shows_colour(+flags: List<&2, String>, bits: I.Bits) -> Bool:
  I.Bits{b0, b1, b2} = bits
  (I.has_attr(flags, "\\Flagged") && bit_shown(flags, b0, I.FColourBit0{}) &&
    bit_shown(flags, b1, I.FColourBit1{}) && bit_shown(flags, b2, I.FColourBit2{}))

# The UIDs whose reported flags do not show the colour.
def colour_misses(os: List<&2, Observed>, +bits: I.Bits) -> List<&2, U32>:
  match os:
    case Nil{}:
      []
    case Observed{uid, Some{flags}} <> t:
      List.filter.put(U32, uid, colour_misses(t, bits), Bool.not(shows_colour(flags, bits)))
    case Observed{uid, None{}} <> t:
      colour_misses(t, bits)

def any_unobserved(os: List<&2, Observed>) -> Bool:
  match os:
    case Nil{}:
      False{}
    case Observed{uid, Some{flags}} <> t:
      any_unobserved(t)
    case Observed{uid, None{}} <> t:
      True{}

def keyword_permanent(ps: List<&2, String>, any: Bool, f: I.Flag) -> Bool:
  any || I.has_attr(ps, I.flag_name(f))

# Whether PERMANENTFLAGS `ps` lets every flag a colour stores last beyond
# this session: \Flagged must be listed, and each colour keyword listed or
# covered by \* (any new keyword). A cleared bit counts too: clearing a
# session-only keyword may not last either.
def colour_permanent(+ps: List<&2, String>) -> Bool:
  +any = I.has_attr(ps, "\\*")
  (I.has_attr(ps, "\\Flagged") && keyword_permanent(ps, any, I.FColourBit0{}) &&
    keyword_permanent(ps, any, I.FColourBit1{}) && keyword_permanent(ps, any, I.FColourBit2{}))

# Whether the colour's changes are known to last only for this session (not
# known without PERMANENTFLAGS).
def session_only(perm: Maybe<&2, List<&2, String>>) -> Bool:
  match perm:
    case Some{ps}:
      Bool.not(colour_permanent(ps))
    case None{}:
      False{}

# The changed UIDs known not to keep the colour: all of them when its changes
# last only for this session, else those whose reported flags differ.
def colour_not_kept(
  session: Bool,
  found: List<&2, U32>,
  os: List<&2, Observed>,
  bits: I.Bits
) -> List<&2, U32>:
  match session:
    case True{}:
      found
    case False{}:
      colour_misses(os, bits)

# colour_kept: false on a known failure, "unverified" when the evidence is
# incomplete (no PERMANENTFLAGS, or a changed UID without reported flags),
# else true.
def kept_json(failed: Bool, unknown: Bool) -> J.Json:
  Bool.pick(J.Json, failed, J.bool(False{}),
    Bool.pick(J.Json, unknown, J.str("unverified"), J.bool(True{})))

# For an explicit colour: which one, whether the server kept it, and the
# changed UIDs known not to have kept it.
def colour_kvs(
  colour: Maybe<&2, I.Colour>,
  found: List<&2, U32>,
  +os: List<&2, Observed>,
  +perm: Maybe<&2, List<&2, String>>
) -> List<&2, J.Json>:
  match colour:
    case None{}:
      []
    case Some{+c}:
      +not_kept = colour_not_kept(session_only(perm), found, os, I.colour_bits(c))
      unknown = Maybe.is_none(&2, List<&2, String>, perm) || any_unobserved(os)
      [
        J.kv("colour", J.str(I.colour_name(c))),
        J.kv("colour_kept", kept_json(Bool.not(List.is_empty(&2, U32, not_kept)), unknown)),
        J.kv("colour_not_kept", uids_json(not_kept))
      ]

def keyword_misses(os: List<&2, Observed>, +keyword: String, +add: Bool) -> List<&2, U32>:
  match os:
    case Nil{}:
      []
    case Observed{uid, Some{flags}} <> t:
      +present = I.has_attr(flags, keyword)
      List.filter.put(U32, uid, keyword_misses(t, keyword, add),
        Bool.pick(Bool, add, Bool.not(present), present))
    case Observed{_, None{}} <> t:
      keyword_misses(t, keyword, add)

def mark_evidence(mark: Mark, found: List<&2, U32>, +os: List<&2, Observed>,
  perm: Maybe<&2, List<&2, String>>) -> List<&2, J.Json>:
  match mark:
    case MarkKeyword{keyword, add}:
      +misses = keyword_misses(os, keyword, add)
      [
        J.kv("tag_kept", kept_json(Bool.not(List.is_empty(&2, U32, misses)), any_unobserved(os))),
        J.kv("tag_not_kept", uids_json(misses))
      ]
    case _:
      colour_kvs(mark_colour(mark), found, os, perm)

def mark_flags(mark: Mark, lines: List<&2, I.RLine>) -> List<&2, I.Msg>:
  match mark:
    case MarkKeyword{_, _}:
      refresh_flags.go(lines, True{})
    case _:
      I.flag_fetches(lines)

# A finished flag change: the flags the trailing FETCH (the plan's last
# command) reported for each changed message, and for an explicit colour
# whether the server kept it, judged with the PERMANENTFLAGS that SELECT
# (command 1) reported.
def flag_done(
  +lines: List<&2, I.RLine>,
  plan: List<&2, I.Cmd>,
  uids: List<&2, U32>,
  +folder: String,
  +mark: Mark
) -> Policy.Out:
  +found = asc(I.search_uids(lines))
  +os = observed(found, mark_flags(mark, I.replies(lines, I.tag_count(plan))))
  perm = I.permanent_flags(I.replies(lines, 1))
  changed_found(found, uids, folder, List.concat(&2, J.Json, [
    mark_kvs(folder, mark),
    [J.kv("flags", J.arr(observed_json(os)))],
    mark_evidence(mark, found, os, perm)
  ]))

def flag_run(
  r: Run(),
  plan: List<&2, I.Cmd>,
  uids: List<&2, U32>,
  folder: String,
  mark: Mark
) -> Policy.Out:
  match r:
    case Fail{m}:
      Policy.CodedErr{m}
    case Done{lines}:
      flag_done(lines, plan, uids, folder, mark)

# A store as the change it asks for, such as "+\Flagged" or "-$MailFlagBit0".
def store_changes.if(keep: Bool, add: Bool, f: I.Flag, rest: List<&2, String>) -> List<&2, String>:
  match keep:
    case True{}:
      (Bool.pick(String, add, "+", "-") ++ I.flag_name(f)) <> rest
    case False{}:
      rest

# Whether store `n` is one `which` picks. A store may have run unanswered
# when it got no answer and it was sent (the command before it was answered
# OK), or the transcript is not whole, so whether it was sent is unknown.
def store_is(which: Answer, +lines: List<&2, I.RLine>, +n: U32) -> Bool:
  match which:
    case Acked{}:
      ok_at(lines, n)
    case Unanswered{lost}:
      String.is_empty(I.status(lines, n)) && (lost || ok_at(lines, (n - 1 : U32)))

# The changes of the plan's stores, from tag `n` on, that `which` picks.
def store_changes(
  cs: List<&2, I.Cmd>,
  +n: U32,
  +lines: List<&2, I.RLine>,
  +which: Answer
) -> List<&2, String>:
  match cs:
    case Nil{}:
      []
    case I.CStore{u, add, f} <> t:
      store_changes.if(store_is(which, lines, n), add, f,
        store_changes(t, (n + 1 : U32), lines, which))
    case c <> t:
      store_changes(t, Bool.pick(U32, I.is_expect(c), n, (n + 1 : U32)), lines, which)

def changes_text(xs: List<&2, String>) -> String:
  match xs:
    case Nil{}:
      "nothing"
    case h <> t:
      String.join(h <> t, ", ")

def cut_text(all_acked: Bool, acked: List<&2, String>, unconfirmed: List<&2, String>) -> String:
  match all_acked:
    case True{}:
      "the server acknowledged every flag and colour change, but the run did not finish, " ++
        "so the flags were not read back. A retry is idempotent"
    case False{}:
      "the flag change stopped part-way, so the flag and colour changes may be incomplete " ++
        "(acknowledged: " ++ changes_text(acked) ++
        "; may have run unanswered: " ++ changes_text(unconfirmed) ++
        "). A retry is idempotent, but a server that refused a store may refuse it again"

# A flag change that stopped where it may have changed something. It is an
# error for the caller, but not one that implies nothing changed.
def flag_partial(reason: String, folder: String, c: Cut) -> Policy.Out:
  Cut{+acked, +unconfirmed, all_acked} = c
  Policy.Partial{J.obj([
    J.kv("ok", J.bool(False{})),
    J.kv("partial", J.bool(True{})),
    J.kv("folder", J.str(folder)),
    J.kv("acknowledged", J.strs(acked)),
    J.kv("unconfirmed", J.strs(unconfirmed)),
    J.kv("message", J.str(cut_text(all_acked, acked, unconfirmed) ++ " (" ++ reason ++ ")"))
  ])}

# Whether the guard's UID SEARCH (command 2) was answered and found none of
# the UIDs, so no store could change anything.
def searched_none(+lines: List<&2, I.RLine>) -> Bool:
  Bool.not(String.is_empty(I.status(lines, 2))) && List.is_empty(&2, U32, I.search_uids(lines))

# Where a flag change stopped, if it may have changed something: it did not
# finish (or its transcript is not whole), a store was acknowledged or may
# have run unanswered, and the search did not show that no UID exists. None
# for a finished run, or one that stopped before any store could run.
def flag_cut(+p: Policy.Proc, +plan: List<&2, I.Cmd>) -> Maybe<&2, Cut>:
  +lines = proc_lines(p)
  +lost = Policy.helper_lost(p)
  +last = I.tag_count(plan)
  +acked = store_changes(plan, 1, lines, Acked{})
  +unconfirmed = store_changes(plan, 1, lines, Unanswered{lost})
  stopped = (lost || Bool.not(ok_at(lines, last))) && Bool.not(searched_none(lines)) &&
    Bool.not(List.is_empty(&2, String, List.append(&2, String, acked, unconfirmed)))
  Bool.pick(Maybe<&2, Cut>, stopped,
    Some{Cut{acked, unconfirmed, ok_at(lines, (last - 1 : U32))}}, None{})

def flag_out.put(
  cut: Maybe<&2, Cut>,
  p: Policy.Proc,
  plan: List<&2, I.Cmd>,
  uids: List<&2, U32>,
  folder: String,
  mark: Mark
) -> Policy.Out:
  match cut:
    case Some{c}:
      flag_partial(run_failure(imap_result(p)), folder, c)
    case None{}:
      flag_run(imap_result(p), plan, uids, folder, mark)

# A flag change's result: partial when it stopped where it may have changed
# something, else the finished result or a plain error.
def flag_out(
  +p: Policy.Proc,
  +plan: List<&2, I.Cmd>,
  uids: List<&2, U32>,
  folder: String,
  mark: Mark
) -> Policy.Out:
  flag_out.put(flag_cut(p, plan), p, plan, uids, folder, mark)

def mark_result(
  p: Policy.Proc,
  plan: List<&2, I.Cmd>,
  uids: List<&2, U32>,
  +folder: String,
  +mark: Mark
) -> Policy.Out:
  match mark:
    case MarkSeen{seen}:
      changed_out(imap_result(p), uids, folder, mark_kvs(folder, mark))
    case _:
      flag_out(p, plan, uids, folder, mark)

type CleanupPosition is Data:
  UnseenPosition{}
  AtPosition{seq: U32}
  RemovedPosition{}

type CleanupEvent is Data:
  ObservedPosition{uid: U32, seq: U32}
  ExpungedPosition{seq: U32}

def cleanup_position.expunge(position: CleanupPosition, +seq: U32) -> CleanupPosition:
  match position:
    case AtPosition{+current}:
      Bool.pick(CleanupPosition, U32.is_eq(seq, current), RemovedPosition{},
        AtPosition{Bool.pick(U32, U32.is_lt(seq, current), (current - 1 : U32), current)})
    case _:
      position

def cleanup_position.fetch(matches_uid: Bool, seq: U32, position: CleanupPosition)
  -> CleanupPosition:
  match matches_uid:
    case True{}:
      AtPosition{seq}
    case False{}:
      position

def cleanup_event.fetch(results: List<&2, I.Msg>, seq: U32) -> List<&2, CleanupEvent>:
  match results:
    case I.Msg{+uid, flags, date, size, headers, body, reply} <> Nil{}:
      List.filter.put(CleanupEvent, ObservedPosition{uid, seq}, [], Bool.not(U32.is_zero(uid)))
    case _:
      []

def is_expunge_line(text: String) -> Bool:
  String.eq(String.to_upper(I.after_space(I.after_space(text))), "EXPUNGE")

def cleanup_event.line(+line: I.RLine) -> List<&2, CleanupEvent>:
  I.RLine{+text, lits} = line
  +seq = Maybe.default(&2, U32, CopyUid.copyuid_number(I.before_space(I.after_space(text))), 0)
  Bool.pick(List<&2, CleanupEvent>, U32.is_zero(seq), [],
    Bool.pick(List<&2, CleanupEvent>, is_expunge_line(text),
      [ExpungedPosition{seq}], cleanup_event.fetch(I.fetched([line]), seq)))

def cleanup_events(lines: List<&2, I.RLine>) -> List<&2, CleanupEvent>:
  match lines:
    case Nil{}:
      []
    case line <> rest:
      List.append(&2, CleanupEvent, cleanup_event.line(line), cleanup_events(rest))

def cleanup_position.event(event: CleanupEvent, uid: U32, last: CleanupPosition)
  -> CleanupPosition:
  match event:
    case ObservedPosition{found, seq}:
      cleanup_position.fetch(U32.is_eq(found, uid), seq, last)
    case ExpungedPosition{seq}:
      cleanup_position.expunge(last, seq)

def cleanup_position(events: List<&2, CleanupEvent>, +uid: U32, last: CleanupPosition)
  -> CleanupPosition:
  match events:
    case Nil{}:
      last
    case event <> rest:
      cleanup_position(rest, uid, cleanup_position.event(event, uid, last))

def cleanup_position.removed(position: CleanupPosition) -> Bool:
  match position:
    case RemovedPosition{}:
      True{}
    case _:
      False{}

def command_removed.from(uids: List<&2, U32>, +prior: List<&2, CleanupEvent>,
  +events: List<&2, CleanupEvent>) -> List<&2, U32>:
  match uids:
    case Nil{}:
      []
    case +uid <> rest:
      +last = cleanup_position(prior, uid, UnseenPosition{})
      removed = Bool.not(cleanup_position.removed(last)) &&
        cleanup_position.removed(cleanup_position(events, uid, last))
      List.filter.put(U32, uid, command_removed.from(rest, prior, events), removed)

# FETCH can also be unsolicited. On an interrupted STORE use only the
# command's own cutoff, when it has one.
def store_evidence.reported(+lines: List<&2, I.RLine>, +n: U32,
  observed: List<&2, U32>, eligible: List<&2, U32>) -> List<&2, U32>:
  Bool.pick(List<&2, U32>, SearchUids.complete(lines, n), observed,
    limit_processed(command_cutoff(lines, n), eligible))

# A completed non-silent STORE reports the resulting flags.
def store_evidence.fetches(fetches: List<&2, I.Msg>, +flag: String, +add: Bool)
  -> List<&2, U32>:
  match fetches:
    case Nil{}:
      []
    case I.Msg{uid, flags, date, size, headers, body, structure} <> rest:
      +has = I.has_attr(I.Value.texts(flags), flag)
      List.filter.put(U32, uid, store_evidence.fetches(rest, flag, add),
        Bool.pick(Bool, add, has, Bool.not(has)))

def store_expunge(line: I.RLine) -> Bool:
  I.RLine{text, lits} = line
  is_expunge_line(text)

# A FETCH is ambiguous if an EXPUNGE subsequently removes that message.
# Track sequence renumbering using only replies from this STORE.
def store_evidence.live(expunged: Bool, +observed: List<&2, U32>, replies: List<&2, I.RLine>)
  -> List<&2, U32>:
  match expunged:
    case True{}:
      minus(observed, command_removed.from(observed, [], cleanup_events(replies)))
    case False{}:
      observed

def store_evidence(
  plan: List<&2, I.Cmd>, +n: U32, +lines: List<&2, I.RLine>, +missing: List<&2, U32>,
  finished: List<&2, U32>
) -> List<&2, U32>:
  match plan:
    case Nil{}:
      finished
    case I.CStore{+uids, add, f} <> t:
      +replies = I.replies(lines, n)
      observed = store_evidence.live(List.any(~&2, ~I.RLine, ~store_expunge, replies),
        store_evidence.fetches(I.flag_fetches(replies), I.flag_name(f), add), replies)
      reported = store_evidence.reported(lines, n, observed, minus(uids, missing))
      store_evidence(t, (n + 1 : U32), lines, missing, minus(finished, minus(uids, reported)))
    case c <> t:
      store_evidence(t, I.next_tag(c, n), lines, missing, finished)

def mark_compact.fields(mark: Mark) -> List<&2, J.Json>:
  match mark:
    case MarkSeen{seen}:
      [J.kv("seen", J.bool(seen))]
    case MarkFlag{colour}:
      [J.kv("flagged", J.bool(True{}))]
    case _:
      [J.kv("flagged", J.bool(False{}))]

def compact_changed(folder: String, done: List<&2, U32>, missing: List<&2, U32>,
  fields: List<&2, J.Json>, details: List<&2, J.Json>) -> Policy.Out:
  match done:
    case Nil{}:
      Policy.Err{"none of these UIDs exist in " ++ folder ++ "; nothing was changed"}
    case uid <> rest:
      ok_obj(List.concat(&2, J.Json, [
        [J.kv("ok", J.bool(True{})), J.kv("folder", J.str(folder))],
        fields,
        [J.kv("changed", uids_json(uid <> rest)), J.kv("missing", uids_json(missing))],
        details
      ]))

def mark_compact.flags(os: List<&2, Observed>) -> List<&2, J.Json>:
  match os:
    case Nil{}:
      []
    case Observed{uid, flags} <> t:
      J.obj([J.kv("uid", J.num(uid)), J.kv("flags", maybe_strs(flags))]) <> mark_compact.flags(t)

def mark_compact.colour_misses(os: List<&2, Observed>, +bits: I.Bits) -> List<&2, U32>:
  match os:
    case Nil{}:
      []
    case Observed{uid, Some{flags}} <> t:
      List.filter.put(U32, uid, mark_compact.colour_misses(t, bits),
        Bool.not(shows_colour(flags, bits)))
    case Observed{uid, None{}} <> t:
      mark_compact.colour_misses(t, bits)

def mark_compact.colour_kept(missed: Bool, unknown: Bool) -> J.Json:
  match missed unknown:
    case True{} _:
      J.bool(False{})
    case False{} True{}:
      J.str("unverified")
    case False{} False{}:
      J.bool(True{})

def mark_compact.colour(colour: Maybe<&2, I.Colour>, done: List<&2, U32>,
  +os: List<&2, Observed>, +perm: Maybe<&2, List<&2, String>>) -> List<&2, J.Json>:
  match colour:
    case None{}:
      []
    case Some{+c}:
      +misses = Bool.pick(List<&2, U32>, session_only(perm),
        done, mark_compact.colour_misses(os, I.colour_bits(c)))
      kept = mark_compact.colour_kept(Bool.not(List.is_empty(&2, U32, misses)),
        Maybe.is_none(&2, List<&2, String>, perm) || any_unobserved(os))
      [
        J.kv("colour", J.str(I.colour_name(c))),
        J.kv("colour_kept", kept),
        J.kv("colour_not_kept", uids_json(misses))
      ]

def mark_compact.done(+mark: Mark, +lines: List<&2, I.RLine>, plan: List<&2, I.Cmd>,
  folder: String, +done: List<&2, U32>, missing: List<&2, U32>) -> Policy.Out:
  match mark:
    case MarkSeen{seen}:
      compact_changed(folder, done, missing, mark_compact.fields(MarkSeen{seen}), [])
    case _:
      +os = observed(done, I.flag_fetches(I.replies(lines, I.tag_count(plan))))
      compact_changed(folder, done, missing, List.concat(&2, J.Json, [
        mark_compact.fields(mark), [J.kv("flags", J.arr(mark_compact.flags(os)))],
        mark_compact.colour(mark_colour(mark), done, os, I.permanent_flags(I.replies(lines, 1)))
      ]), [])

def mark_compact.finish(p: MutationPartition, r: Run(), plan: List<&2, I.Cmd>,
  +folder: String, mark: Mark) -> Policy.Out:
  match p r:
    case MutationPartition{done, missing, Nil{}, Nil{}} Done{lines}:
      mark_compact.done(mark, lines, plan, folder, done, missing)
    case _ _:
      mutation_partial(folder, "the server did not confirm the flag change for every UID; " ++
        "check the mailbox before retrying", p)

def mark_compact(guard_ok: Bool, +p: Policy.Proc, +plan: List<&2, I.Cmd>,
  +lines: List<&2, I.RLine>, +uids: List<&2, U32>, +folder: String, mark: Mark)
  -> Policy.Out:
  match guard_ok:
    case False{}:
      Policy.Err{guard_failure(lines, 2, p)}
    case True{}:
      +missing = guard_missing(lines, 1, 2, uids)
      skipped = limit_skipped(command_cutoff(lines, 3), uids)
      mark_compact.finish(
        mutation_partition(uids, store_evidence(plan, 1, lines, missing, uids), missing, skipped),
        imap_result(p), plan, folder, mark)

def conditional_colour_problem() -> String:
  "conditional colour changes are not supported"

def conditional_mark_plan(mark: Mark, folder: String, uids: List<&2, U32>, uidv: U32,
  modseq: String) -> Result<&2, &2, String, List<&2, I.Cmd>>:
  match mark:
    case MarkSeen{seen}:
      Done{Ops.plan_conditional_flags(folder, uids, uidv, modseq,
        [Ops.FlagStore{seen, [I.FSeen{}]}], None{})}
    case MarkFlag{None{}}:
      Done{Ops.plan_conditional_flags(folder, uids, uidv, modseq,
        [Ops.FlagStore{True{}, [I.FFlagged{}]}], None{})}
    case MarkFlag{Some{_}}:
      Fail{conditional_colour_problem()}
    case MarkUnflag{}:
      Done{Ops.plan_conditional_flags(folder, uids, uidv, modseq,
        [Ops.FlagStore{False{}, [I.FFlagged{}, I.FColourBit0{}, I.FColourBit1{}, I.FColourBit2{}]}],
        None{})}
    case MarkKeyword{+keyword, add}:
      Done{Ops.plan_conditional_flags(folder, uids, uidv, modseq,
        [Ops.FlagStore{add, [I.FKeyword{keyword}]}], Some{keyword})}

def store_conflicts(+status: String) -> Maybe<&2, List<&2, RefreshDelta.Span>>:
  Bool.pick(Maybe<&2, List<&2, RefreshDelta.Span>>, I.mentions_code(status, "MODIFIED"),
    RefreshDelta.vanished_set(String.drop(I.resp_code(status), 9n)), Some{[]})

def conflict_uids(uids: List<&2, U32>, +spans: List<&2, RefreshDelta.Span>) -> List<&2, U32>:
  match uids:
    case Nil{}:
      []
    case +u <> rest:
      List.filter.put(U32, u, conflict_uids(rest, spans), RefreshDelta.in_spans(u, spans))

def conditional_flags_match(wanted: List<&2, I.Flag>, +actual: List<&2, String>, +add: Bool)
  -> Bool:
  match wanted:
    case Nil{}:
      True{}
    case flag <> rest:
      +has = I.has_attr(actual, I.flag_name(flag))
      Bool.pick(Bool, add, has, Bool.not(has)) &&
        conditional_flags_match(rest, actual, add)

def conditional_fetch_uid(fetches: Maybe<&2, List<&2, I.Msg>>,
  wanted: List<&2, I.Flag>, add: Bool, rest: List<&2, U32>) -> List<&2, U32>:
  match fetches:
    case Some{I.Msg{uid, flags, _, _, _, _, _} <> Nil{}}:
      List.filter.put(U32, uid, rest,
        conditional_flags_match(wanted, I.Value.texts(flags), add))
    case _:
      rest

def conditional_fetch_uids(lines: List<&2, I.RLine>, +wanted: List<&2, I.Flag>, +add: Bool)
  -> List<&2, U32>:
  match lines:
    case Nil{}:
      []
    case line <> rest:
      conditional_fetch_uid(RefreshDelta.fetched([line], True{}), wanted, add,
        conditional_fetch_uids(rest, wanted, add))

def conditional_ack.limited(cutoff: Maybe<&2, SearchUids.Limit>, observed: List<&2, U32>)
  -> List<&2, U32>:
  match cutoff:
    case None{}:
      []
    case Some{SearchUids.Limit{_, lowest}}:
      limit_done(observed, lowest)

def conditional_ack(+lines: List<&2, I.RLine>, +n: U32,
  conflicts: List<&2, U32>, wanted: List<&2, I.Flag>, add: Bool) -> List<&2, U32>:
  +replies = I.replies(lines, n)
  +observed = store_evidence.live(List.any(~&2, ~I.RLine, ~store_expunge, replies),
    conditional_fetch_uids(replies, wanted, add), replies)
  +limit = SearchUids.command_limits(lines, n)
  # A tagged NO with MODIFIED may acknowledge changes before an expunge.
  Bool.pick(List<&2, U32>, List.is_empty(&2, String, limit),
    Bool.pick(List<&2, U32>, ok_at(lines, n) ||
      (String.eq(I.status(lines, n), "NO") && Bool.not(List.is_empty(&2, U32, conflicts))),
      observed, []),
    # The cutoff proves processing. Without MODSEQ evidence it does not
    # establish a successful conditional STORE.
    conditional_ack.limited(command_cutoff(lines, n), observed))

type ConditionalEvidence is Data:
  ConditionalEvidence{done: List<&2, U32>, conflicted: List<&2, U32>, skipped: List<&2, U32>}

def conditional_evidence.step(conflicts: Maybe<&2, List<&2, RefreshDelta.Span>>,
  +lines: List<&2, I.RLine>, +n: U32, +uids: List<&2, U32>, flags: List<&2, I.Flag>, add: Bool,
  +pending: ConditionalEvidence) -> ConditionalEvidence:
  match conflicts pending:
    case None{} ConditionalEvidence{_, earlier, skipped}:
      ConditionalEvidence{[], earlier, skipped}
    case Some{spans} ConditionalEvidence{done, earlier, skipped}:
      +rejected = conflict_uids(uids, spans)
      ConditionalEvidence{common_uids(done, conditional_ack(lines, n, rejected, flags, add)),
        List.append(&2, U32, earlier, rejected),
        Bool.pick(List<&2, U32>, U32.is_eq(n, 3),
          limit_skipped(command_cutoff(lines, n), uids), skipped)}

def conditional_evidence(plan: List<&2, I.Cmd>, +n: U32, +lines: List<&2, I.RLine>,
  pending: ConditionalEvidence) -> ConditionalEvidence:
  match plan:
    case Nil{}:
      pending
    case I.CStoreConditional{uids, _, add, flags} <> rest:
      conditional_evidence(rest, (n + 1 : U32), lines,
        conditional_evidence.step(store_conflicts(I.status_text(lines, n)),
          lines, n, uids, flags, add, pending))
    case c <> rest:
      conditional_evidence(rest, I.next_tag(c, n), lines, pending)

def conditional_result.out(helper_ok: Bool, folder: String, partition: MutationPartition,
  +conflicts: List<&2, U32>) -> Policy.Out:
  match partition:
    case MutationPartition{done, missing, +skipped, +unknown}:
      +complete = helper_ok && List.is_empty(&2, U32, conflicts) &&
        List.is_empty(&2, U32, skipped) && List.is_empty(&2, U32, unknown)
      +fields = J.obj(List.append(&2, J.Json, [
        J.kv("ok", J.bool(complete)), J.kv("partial", J.bool(Bool.not(complete))),
        J.kv("folder", J.str(folder)), J.kv("conflicted", uids_json(conflicts))
      ], partition_fields(MutationPartition{done, missing, skipped, unknown})))
      Bool.pick(Policy.Out, complete, Policy.Ok{fields}, Policy.Partial{fields})

def conditional_result.partition(+p: Policy.Proc, +uids: List<&2, U32>, +folder: String,
  +missing: List<&2, U32>, evidence: ConditionalEvidence) -> Policy.Out:
  ConditionalEvidence{done, rejected, skipped} = evidence
  +conflicts = common_uids(uids, rejected)
  +remaining = minus(uids, conflicts)
  partition = mutation_partition(remaining, minus(done, missing), minus(missing, conflicts), skipped)
  conditional_result.out(String.is_empty(run_failure(imap_result(p))), folder, partition, conflicts)

def conditional_capability_problem(caps: Maybe<&2, List<&2, String>>) -> String:
  match caps:
    case Some{cs}:
      Bool.pick(String, I.has_cap(cs, "CONDSTORE"),
        "the server did not confirm CONDSTORE support; no flags changed",
        "the server does not advertise CONDSTORE; no flags changed")
    case None{}:
      "the server did not confirm CONDSTORE support; no flags changed"

def conditional_support_problem.at(capability: Bool, checkpoint: Bool, lines: List<&2, I.RLine>)
  -> String:
  match capability checkpoint:
    case True{} _:
      conditional_capability_problem(FolderStatus.caps_go(
        I.untagged_until(lines, I.tag(0) ++ " ", False{}), None{}, False{}))
    case _ True{}:
      Bool.pick(String, RefreshDelta.no_modseq(I.replies(
        I.after_line(lines, I.tag(0) ++ " ", False{}), 1)),
        "this mailbox reports NOMODSEQ and cannot use CONDSTORE; no flags changed",
        "this mailbox did not confirm a positive HIGHESTMODSEQ for CONDSTORE; no flags changed")
    case _ _:
      ""

def conditional_support_problem(p: Policy.Proc, +lines: List<&2, I.RLine>) -> String:
  match p:
    case Policy.ProcOk{5, _, err}:
      +reason = String.trim(err)
      conditional_support_problem.at(
        String.eq(reason, "mailbend-tls: command a0 lacked the expected response \"CONDSTORE\"; later commands skipped"),
        String.eq(reason, "mailbend-tls: command a1 lacked positive HIGHESTMODSEQ; later commands skipped"),
        lines)
    case _:
      ""

def conditional_progress_marker() -> String:
  "mailbend-imap: command_started\n"

def conditional_progress(left: Nat, more: Bool, err: String, started: U32, code: U32, out: String)
  -> U32 & Policy.Proc:
  match left more:
    case 1n+rest_count True{}:
      +rest = String.drop(err, String.length(conditional_progress_marker()))
      conditional_progress(rest_count, String.starts_with(rest, conditional_progress_marker()), rest,
        (started + 1 : U32), code, out)
    case _ _:
      (started, Policy.ProcOk{code, out, err})

def conditional_session(p: Policy.Proc, commands: Nat) -> U32 & Policy.Proc:
  match p:
    case Policy.ProcOk{code, out, +err}:
      conditional_progress(commands, String.starts_with(err, conditional_progress_marker()),
        err, 0, code, out)
    case _:
      (0, p)

# The number of started commands proves which prefix passed its checks. A
# successful terminal status also establishes that the whole plan ran.
def conditional_store_started(p: Policy.Proc, started: U32) -> Bool:
  match p:
    case Policy.ProcOk{0, _, _}:
      True{}
    case _:
      U32.is_gt(started, 3)

# Once SEARCH started, a terminal rejection before STORE with SEARCH OK
# means the native MESSAGELIMIT guard stopped the plan.
def conditional_search_stopped(p: Policy.Proc, lines: List<&2, I.RLine>) -> Bool:
  match p:
    case Policy.ProcOk{5, _, _}:
      ok_at(lines, 2)
    case _:
      False{}

def conditional_pre_store(guard_error: Bool, lost_empty: Bool, p: Policy.Proc,
  ordinary: List<&2, I.Cmd>, lines: List<&2, I.RLine>, uids: List<&2, U32>,
  +folder: String, mark: Mark) -> Policy.Out:
  match guard_error lost_empty:
    case True{} _:
      Policy.Err{guard_failure(lines, 2, p)}
    case _ True{}:
      # Preserve the ordinary flag-name result when the helper left no transcript.
      mark_result(p, ordinary, uids, folder, mark)
    case _ _:
      changed_out(imap_result(p), uids, folder, mark_kvs(folder, mark))

def conditional_result(
  problem: String, may_store: Bool, +compact: Bool, started: U32, +p: Policy.Proc,
  plan: List<&2, I.Cmd>, ordinary: List<&2, I.Cmd>, +lines: List<&2, I.RLine>,
  +uids: List<&2, U32>, folder: String, mark: Mark
) -> Policy.Out:
  match problem may_store:
    case SNil{} False{}:
      +search_started = U32.is_gt(started, 2)
      +search_lines = Bool.pick(List<&2, I.RLine>, search_started, lines, [])
      conditional_pre_store(compact || conditional_search_stopped(p, search_lines),
        Policy.helper_lost(p) && List.is_empty(&2, I.RLine, lines),
        p, ordinary, search_lines, uids, folder, mark)
    case SNil{} True{}:
      conditional_result.partition(p, uids, folder,
        guard_missing(I.after_line(lines, I.tag(0) ++ " ", False{}), 1, 2, uids),
        conditional_evidence(plan, 0, lines, ConditionalEvidence{uids, [], []}))
    case _ _:
      Policy.Err{problem}

def mark_session(compact: Bool, start: U32, plan: List<&2, I.Cmd>) -> IO(Policy.Proc):
  match compact start:
    case False{} 1:
      imap_proc(plan)
    case _ _:
      imap_mutation.script(I.mutation_script.go(plan, start, compact))

def conditional_mark.result(session: U32 & Policy.Proc, plan: List<&2, I.Cmd>,
  ordinary: List<&2, I.Cmd>, uids: List<&2, U32>, folder: String, mark: Mark, compact: Bool)
  -> Policy.Out:
  (+started, +p) = session
  +lines = proc_lines(p)
  conditional_result(conditional_support_problem(p, lines),
    conditional_store_started(p, started), compact, started, p, plan, ordinary, lines, uids, folder, mark)

def conditional_mark.run(
  +plan: List<&2, I.Cmd>, ordinary: List<&2, I.Cmd>, uids: List<&2, U32>,
  folder: String, mark: Mark, +compact: Bool
) -> IO(Policy.Out):
  do IO<Policy.Out>:
    raw : Policy.Proc <- mark_session(compact, I.mutation_start(plan), plan)
    return conditional_mark.result(conditional_session(raw, U32.to_nat(I.tag_count(plan))),
      plan, ordinary, uids, folder, mark, compact)

def conditional_mark.preview(p: Result<&2, &2, String, List<&2, I.Cmd>>,
  +uids: List<&2, U32>, +folder: String, +mark: Mark, uidv: U32,
  dry: Bool, compact: Bool) -> IO(Policy.Out):
  match p:
    case Fail{problem}:
      pure_out(invalid_argument(problem))
    case Done{+plan}:
      preview_or_run(dry, ImapChangePreview{plan, False{}},
        conditional_mark.run(plan, mark_plan(uids, folder, mark, uidv), uids, folder, mark, compact))

def conditional_mark(checkpoint: Maybe<&2, String>, req: Uids(), +folder: String, +mark: Mark,
  +uidv: U32, dry: Bool, compact: Bool) -> IO(Policy.Out):
  match checkpoint req uidv:
    case None{} _ _:
      pure_out(invalid_argument("modseq must be a positive 63-bit decimal string"))
    case _ Fail{m} _:
      pure_out(invalid_argument(m))
    case _ _ 0:
      pure_out(invalid_argument(uidv_missing()))
    case Some{modseq} Done{raw} +v:
      +uids = unique_sorted_uids(asc(raw), 0)
      conditional_mark.preview(conditional_mark_plan(mark, folder, uids, v, modseq),
        uids, folder, mark, v, dry, compact)

def mark_uids.run(
  compact: Bool, +plan: List<&2, I.Cmd>, uids: List<&2, U32>, folder: String, mark: Mark
) -> IO(Policy.Out):
  match compact:
    case False{}:
      do IO<Policy.Out>:
        p : Policy.Proc <- mark_session(False{}, 1, plan)
        return mark_result(p, plan, uids, folder, mark)
    case True{}:
      do IO<Policy.Out>:
        +p : Policy.Proc <- mark_session(True{}, 1, plan)
        +lines : List<&2, I.RLine> = proc_lines(p)
        return mark_compact(SearchUids.complete(lines, 2), p, plan, lines, uids, folder, mark)

def mark_uids.if(
  missing: Bool,
  +uids: List<&2, U32>,
  +folder: String,
  +mark: Mark,
  uidv: U32,
  dry: Bool, +compact: Bool
) -> IO(Policy.Out):
  match missing:
    case True{}:
      pure_out(invalid_argument(uidv_missing()))
    case False{}:
      +plan = mark_plan(uids, folder, mark, uidv)
      preview_or_run(dry, ImapChangePreview{plan, compact},
        mark_uids.run(compact, plan, uids, folder, mark))

def mark_uids(u: Uids(), folder: String, mark: Mark, +uidv: U32, dry: Bool, compact: Bool)
  -> IO(Policy.Out):
  match u:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{uids}:
      mark_uids.if(U32.is_zero(uidv), uids, folder, mark, uidv, dry, compact)

def mark_with_checkpoint(checkpoint: Maybe<&2, J.Json>, uids: Uids(), folder: String,
  mark: Mark, uidv: U32, dry: Bool, compact: Bool) -> IO(Policy.Out):
  match checkpoint:
    case None{}:
      mark_uids(uids, folder, mark, uidv, dry, compact)
    case Some{value}:
      conditional_mark(Maybe.bind(&2, String, String, J.as_str(Some{value}),
        RefreshDelta.checkpoint), uids, folder, mark, uidv, dry, compact)

def t_mark(+args: J.Json, mark: Mark) -> IO(Policy.Out):
  mark_with_checkpoint(J.get(args, "modseq"), change_uids_arg(args), folder_arg(args), mark,
    uidv_arg(args), dry_arg(args), uses_uid_set(args))

def flag_colour(m: Maybe<&2, I.Colour>, args: J.Json) -> IO(Policy.Out):
  match m:
    case Some{c}:
      t_mark(args, MarkFlag{Some{c}})
    case None{}:
      pure_out(invalid_argument(
        "\"colour\" must be one of " ++ String.join(I.colour_names(), ", ")))

# Without a "colour", flagging leaves the message's colour bits as they are.
def flag_named(m: Maybe<&2, String>, args: J.Json) -> IO(Policy.Out):
  match m:
    case None{}:
      t_mark(args, MarkFlag{None{}})
    case Some{n}:
      flag_colour(I.colour_from_name(n), args)

def t_flag(+args: J.Json) -> IO(Policy.Out):
  flag_named(J.as_str(J.get(args, "colour")), args)

def t_tag(+args: J.Json, add: Bool) -> IO(Policy.Out):
  mark_with_checkpoint(J.get(args, "modseq"), uids_arg(args), folder_arg(args),
    MarkKeyword{Policy.str_arg(args, "keyword", ""), add}, uidv_arg(args), dry_arg(args), False{})

# Move, trash and delete
# ----------------------

type MoveMethod is Data:
  MoveMethod{native: Bool, uidplus: Bool}

def method_name(move: Bool) -> String:
  Bool.pick(String, move, "UID MOVE", "UID COPY + UID EXPUNGE")

# Whether a plan has a UID COPY (a UID MOVE plan has none).
def has_copy(plan: List<&2, I.Cmd>) -> Bool:
  U32.is_gt(I.copy_tag(plan, 1), 0)

# Whether a session's transcript shows a UID COPY that may have run without
# the plan finishing: the command before it was answered, the server did not
# refuse it, and the last command did not finish. A COPY the server dropped
# unanswered and one the helper never got to send look the same, so both
# count.
def copy_unfinished(+plan: List<&2, I.Cmd>, +lines: List<&2, I.RLine>) -> Bool:
  +c = I.copy_tag(plan, 1)
  has_copy(plan) && ok_at(lines, (c - 1 : U32)) && Bool.not(I.refused(lines, c)) &&
    Bool.not(ok_at(lines, I.tag_count(plan)))

# A COPY-based move that may have copied without finishing.
def interrupted(+plan: List<&2, I.Cmd>, +p: Policy.Proc) -> Bool:
  (Policy.helper_lost(p) && has_copy(plan)) || copy_unfinished(plan, proc_lines(p))

# The fields a finished move or label opens with.
def moved_kvs(folder: String, dest: String, move: Bool) -> List<&2, J.Json>:
  [
    J.kv("ok", J.bool(True{})),
    J.kv("folder", J.str(folder)),
    J.kv("destination", J.str(dest)),
    J.kv("method", J.str(method_name(move)))
  ]

def destination_uids_unavailable(reason: String) -> J.Json:
  J.kv("destination_uids_unavailable", J.str(reason))

def moved_pairs(src: List<&2, U32>, dst: List<&2, U32>) -> List<&2, J.Json>:
  match src dst:
    case u <> us v <> vs:
      J.obj([J.kv("uid", J.num(u)), J.kv("new_uid", J.num(v))]) <> moved_pairs(us, vs)
    case _ _:
      []

def copyuid_fields(copy: I.CopyUid) -> List<&2, J.Json>:
  I.CopyUid{uidv, src, dst} = copy
  [J.kv("moved", J.arr(moved_pairs(src, dst))), J.kv("uidvalidity", J.num(uidv))]

def move_uid_fields.checked(copy: Maybe<&2, I.CopyUid>, all_requested: Bool) -> List<&2, J.Json>:
  match copy all_requested:
    case Some{c} True{}:
      copyuid_fields(c)
    case Some{_} False{}:
      [destination_uids_unavailable("COPYUID did not cover all requested UIDs")]
    case None{} _:
      [destination_uids_unavailable("COPYUID source UIDs differ from the moved UIDs")]

def move_uid_fields.parsed(copy: Maybe<&2, I.CopyUid>, found: List<&2, U32>, all_requested: Bool)
  -> List<&2, J.Json>:
  match copy:
    case Some{c}:
      move_uid_fields.checked(I.checked_copyuid(c, found), all_requested)
    case None{}:
      [destination_uids_unavailable("the server supplied no usable COPYUID for the move")]

def move_tag(+plan: List<&2, I.Cmd>, move: Bool) -> U32:
  Bool.pick(U32, move, I.tag_count(plan), I.copy_tag(plan, 1))

def move_found.requested(found: List<&2, U32>, +asked: List<&2, U32>) -> List<&2, U32>:
  match found:
    case Nil{}:
      []
    case +u <> rest:
      List.filter.put(U32, u, move_found.requested(rest, asked), uid_in(u, asked))

# The guard SEARCH is the command immediately before UID MOVE or UID COPY.
def move_found(lines: List<&2, I.RLine>, n: U32, +asked: List<&2, U32>) -> List<&2, U32>:
  found = I.search_uids(I.replies(lines, (n - 1 : U32)))
  unique_sorted_uids(asc(move_found.requested(found, asked)), 0)

def move_uid_fields(
  method: MoveMethod,
  n: U32,
  lines: List<&2, I.RLine>,
  +found: List<&2, U32>,
  +asked: List<&2, U32>
) -> List<&2, J.Json>:
  match method:
    case MoveMethod{move, False{}}:
      [destination_uids_unavailable("the server did not advertise UIDPLUS")]
    case MoveMethod{move, True{}}:
      move_uid_fields.parsed(
        CopyUid.evidence(lines, n, move, List.length(&2, U32, asked)), found,
        I.copyuid_lists_equal(found, asked))

def partial_move_result(
  folder: String, dest: String, move: Bool, message: String, evidence: List<&2, J.Json>
) -> Policy.Out:
  Policy.Partial{J.obj(List.append(&2, J.Json, [
    J.kv("ok", J.bool(False{})),
    J.kv("partial", J.bool(True{})),
    J.kv("folder", J.str(folder)),
    J.kv("destination", J.str(dest)),
    J.kv("method", J.str(method_name(move))),
    J.kv("message", J.str(message))
  ], evidence))}

def partial_out(reason: String, +folder: String, +dest: String, move: Bool) -> Policy.Out:
  partial_move_result(folder, dest, move,
    "the move was cut off and may have copied the messages to " ++ dest ++
      ": they may now be in both " ++ folder ++ " and " ++ dest ++
      "; check the destination before retrying (" ++ reason ++ ")",
    [destination_uids_unavailable("the move did not complete")])

def move_refused.report(
  receipt: Maybe<&2, I.CopyUid>, asked: List<&2, U32>, +reason: Policy.ToolError,
  folder: String, dest: String
) -> Policy.Out:
  match receipt:
    case None{}:
      Policy.CodedErr{reason}
    case Some{I.CopyUid{v, +sources, destinations}}:
      Bool.pick(Policy.Out, List.is_empty(&2, U32, minus(sources, asked)),
        partial_move_result(folder, dest, True{},
          "the server reported destination UIDs before refusing the move; check both folders before retrying (" ++
            Policy.error_message(reason) ++ ")",
          copyuid_fields(I.CopyUid{v, sources, destinations})), Policy.CodedErr{reason})

def move_refused(
  method: MoveMethod, plan: List<&2, I.Cmd>, +lines: List<&2, I.RLine>,
  reason: Policy.ToolError, uids: List<&2, U32>, folder: String, dest: String
) -> Policy.Out:
  match method:
    case MoveMethod{True{}, True{}}:
      +n = I.tag_count(plan)
      +asked = unique_sorted_uids(asc(uids), 0)
      evidence = Bool.pick(Maybe<&2, I.CopyUid>, String.eq(I.status(lines, n), "NO"),
        CopyUid.evidence(lines, n, True{}, List.length(&2, U32, asked)), None{})
      # The guard SEARCH is an earlier snapshot. MOVE receives the full requested set.
      move_refused.report(evidence, asked, reason, folder, dest)
    case _:
      Policy.CodedErr{reason}

def moved_out.if(
  cut: Bool,
  r: Run(),
  plan: List<&2, I.Cmd>,
  proc: Policy.Proc,
  +folder: String,
  +uids: List<&2, U32>,
  dest: String,
  method: MoveMethod
) -> Policy.Out:
  match cut:
    case True{}:
      MoveMethod{move, uidplus} = method
      partial_out(run_failure(r), folder, dest, move)
    case False{}:
      match r:
        case Fail{m}:
          move_refused(method, plan, proc_lines(proc), m, uids, folder, dest)
        case Done{+lines}:
          MoveMethod{+move, uidplus} = method
          +n = move_tag(plan, move)
          +asked = unique_sorted_uids(asc(uids), 0)
          +found = move_found(lines, n, asked)
          with_fields(changed_found(found, uids, folder, moved_kvs(folder, dest, move)),
            move_uid_fields(MoveMethod{move, uidplus}, n, lines, found, asked))

def moved_out(
  +p: Policy.Proc,
  +plan: List<&2, I.Cmd>,
  folder: String,
  uids: List<&2, U32>,
  dest: String,
  method: MoveMethod
) -> Policy.Out:
  moved_out.if(interrupted(plan, p), imap_result(p), plan, p, folder, uids, dest, method)

def command_removed(+lines: List<&2, I.RLine>, +n: U32, uids: List<&2, U32>) -> List<&2, U32>:
  prior = I.untagged_until(lines, I.tag((n - 1 : U32)) ++ " ", False{})
  command_removed.from(uids, cleanup_events(prior),
    cleanup_events(I.replies(lines, n)))

def compact_method_name(move: Bool) -> String:
  Bool.pick(String, move, "UID MOVE", "UID COPY + UID EXPUNGE")

def compact_moved_kvs(dest: String, move: Bool) -> List<&2, J.Json>:
  [
    J.kv("destination", J.str(dest)),
    J.kv("method", J.str(compact_method_name(move)))
  ]

def compact_destination_uids_unavailable(reason: String) -> J.Json:
  J.kv("destination_uids_unavailable", J.str(reason))

def compact_moved_pairs(src: List<&2, U32>, dst: List<&2, U32>) -> List<&2, J.Json>:
  match src dst:
    case u <> us v <> vs:
      J.obj([J.kv("uid", J.num(u)), J.kv("new_uid", J.num(v))]) <> compact_moved_pairs(us, vs)
    case _ _:
      []

def compact_copyuid_fields(copy: I.CopyUid) -> List<&2, J.Json>:
  I.CopyUid{uidv, src, dst} = copy
  [J.kv("moved", J.arr(compact_moved_pairs(src, dst))), J.kv("uidvalidity", J.num(uidv))]

def compact_partial_move_result(
  folder: String, dest: String, move: Bool, message: String, evidence: List<&2, J.Json>
) -> Policy.Out:
  Policy.Partial{J.obj(List.append(&2, J.Json, [
    J.kv("ok", J.bool(False{})),
    J.kv("partial", J.bool(True{})),
    J.kv("folder", J.str(folder)),
    J.kv("destination", J.str(dest)),
    J.kv("method", J.str(compact_method_name(move))),
    J.kv("message", J.str(message))
  ], evidence))}

def receipt_sources(copy: Maybe<&2, I.CopyUid>) -> List<&2, U32>:
  match copy:
    case None{}:
      []
    case Some{I.CopyUid{v, sources, targets}}:
      asc(sources)

def receipt_fields(copy: Maybe<&2, I.CopyUid>) -> List<&2, J.Json>:
  match copy:
    case None{}:
      [compact_destination_uids_unavailable("the server supplied no usable COPYUID for the move")]
    case Some{receipt}:
      compact_copyuid_fields(receipt)

def native_move_destination.receipt(receipt: Maybe<&2, I.CopyUid>, all_requested: Bool)
  -> List<&2, J.Json>:
  match receipt all_requested:
    case Some{copy} True{}:
      compact_copyuid_fields(copy)
    case Some{_} False{}:
      [compact_destination_uids_unavailable("COPYUID did not cover all requested UIDs")]
    case None{} _:
      [compact_destination_uids_unavailable("the server supplied no usable COPYUID for the move")]

def native_move_destination(
  uidplus: Bool, receipt: Maybe<&2, I.CopyUid>, all_requested: Bool
) -> List<&2, J.Json>:
  match uidplus:
    case True{}:
      native_move_destination.receipt(receipt, all_requested)
    case False{}:
      [compact_destination_uids_unavailable("the server did not advertise UIDPLUS")]

def native_move_finished(
  p: MutationPartition, +folder: String, dest: String,
  receipt: Maybe<&2, I.CopyUid>, uidplus: Bool
) -> Policy.Out:
  match p:
    case MutationPartition{done, +missing, Nil{}, Nil{}}:
      compact_changed(folder, done, missing, compact_moved_kvs(dest, True{}),
        native_move_destination(uidplus, receipt, List.is_empty(&2, U32, missing)))
    case _:
      compact_partial_move_result(folder, dest, True{},
        "the server acknowledged MOVE without identifying every moved UID; check both folders",
        List.append(&2, J.Json, partition_fields(p),
          native_move_destination(uidplus, receipt, False{})))

def native_move_stopped(
  receipt: Maybe<&2, I.CopyUid>, folder: String, dest: String, p: MutationPartition, reason: String
) -> Policy.Out:
  compact_partial_move_result(folder, dest, True{},
    "the move stopped; check both folders before retrying (" ++ reason ++ ")",
    List.append(&2, J.Json, partition_fields(p), receipt_fields(receipt)))

def native_move_result(
  status: String, codes: List<&2, String>, +receipt: Maybe<&2, I.CopyUid>,
  p: Policy.Proc, folder: String, +asked: List<&2, U32>, dest: String, uidplus: Bool,
  +missing: List<&2, U32>
) -> Policy.Out:
  match status codes:
    case SNil{} _:
      native_move_stopped(receipt, folder, dest, mutation_partition(asked, [], missing, []),
        "the connection failed before MOVE completed")
    case "OK" Nil{}:
      native_move_finished(mutation_partition(asked, receipt_sources(receipt), missing, []),
        folder, dest, receipt, uidplus)
    case "OK" code <> rest:
      +boundary = SearchUids.limit_boundary(code <> rest)
      # MOVE can report unrelated EXPUNGEs. Use its COPYUID or its own cutoff.
      observed = List.append(&2, U32, receipt_sources(receipt),
        limit_processed(boundary, minus(asked, missing)))
      native_move_stopped(receipt, folder, dest,
        mutation_partition(asked, observed, missing, limit_skipped(boundary, asked)),
        "MESSAGELIMIT")
    case _ _ <> _:
      native_move_stopped(receipt, folder, dest, mutation_partition(asked, [], missing, []),
        "MESSAGELIMIT")
    case _ Nil{}:
      native_move_stopped(receipt, folder, dest, mutation_partition(asked, [], missing, []),
        run_failure(imap_result(p)))

def native_move_out.receipt(method: MoveMethod, lines: List<&2, I.RLine>, n: U32,
  uids: List<&2, U32>) -> Maybe<&2, I.CopyUid>:
  match method:
    case MoveMethod{move, False{}}:
      None{}
    case MoveMethod{move, True{}}:
      CopyUid.for_request(lines, n, True{}, uids)

def move_uidplus(method: MoveMethod) -> Bool:
  MoveMethod{native, uidplus} = method
  uidplus

def native_move_out.at(
  complete_guard: Bool, p: Policy.Proc, folder: String, +uids: List<&2, U32>,
  dest: String, +method: MoveMethod, +lines: List<&2, I.RLine>, +n: U32
) -> Policy.Out:
  match complete_guard:
    case False{}:
      Policy.Err{guard_failure(lines, (n - 1 : U32), p)}
    case True{}:
      native_move_result(I.status(lines, n), SearchUids.command_limits(lines, n),
        native_move_out.receipt(method, lines, n, uids), p, folder, uids,
        dest, move_uidplus(method), guard_missing(lines, 1, (n - 1 : U32), uids))

def native_move_out(
  +p: Policy.Proc, plan: List<&2, I.Cmd>, folder: String, uids: List<&2, U32>,
  dest: String, method: MoveMethod
) -> Policy.Out:
  +lines = proc_lines(p)
  +n = I.tag_count(plan)
  native_move_out.at(SearchUids.complete(lines, (n - 1 : U32)), p, folder, uids,
    dest, method, lines, n)

def cleanup_marked.flag(flags: Maybe<&2, List<&2, String>>) -> Bool:
  match flags:
    case None{}:
      False{}
    case Some{names}:
      List.any(~&2, ~String, ~(name => String.eq(String.to_upper(name), "\\DELETED")), names)

def cleanup_marked(copied: List<&2, U32>, +fetches: List<&2, I.Msg>) -> List<&2, U32>:
  match copied:
    case Nil{}:
      []
    case +uid <> rest:
      List.filter.put(U32, uid, cleanup_marked(rest, fetches),
        cleanup_marked.flag(last_flags(fetches, uid, None{})))

# The helper emits each tagged reply before sending the next command.
# A command refusal with no STORE status stopped at a guard. On a protocol
# failure, a successful SELECT leaves it possible that STORE was sent.
def cleanup_stopped_before_store(p: Policy.Proc, +select: U32) -> Bool:
  match p:
    case Policy.ProcOk{+code, out, err}:
      +lines = I.frame(out)
      (U32.is_le(2, code) && U32.is_le(code, 4)) ||
        (U32.is_eq(code, 5) && String.is_empty(I.status(lines, (select + 1 : U32)))) ||
        (U32.is_eq(code, 6) && Bool.not(ok_at(lines, select)))
    case Policy.ProcFail{code, msg}:
      False{}
    case _:
      True{}

def cleanup_reason(+p: Policy.Proc, +lines: List<&2, I.RLine>) -> String:
  +limited = Bool.not(List.is_empty(&2, String, SearchUids.command_limits(lines, 3))) ||
    Bool.not(List.is_empty(&2, String, SearchUids.command_limits(lines, 4)))
  +lost = (String.is_empty(I.status(lines, 3)) || (SearchUids.complete(lines, 3) &&
    String.is_empty(I.status(lines, 4))))
  Bool.pick(String, limited && lost, "the connection failed before cleanup completed",
    Bool.pick(String, limited, "MESSAGELIMIT", first_of(run_failure(imap_result(p)),
      "the server did not confirm all cleanup effects")))

def cleanup_result.at(
  complete: Bool,
  +p: Policy.Proc, +folder: String, +dest: String, asked: List<&2, U32>,
  +receipt: I.CopyUid, +copied: List<&2, U32>, marked: List<&2, U32>,
  partition: MutationPartition
) -> Policy.Out:
  match complete partition:
    case True{} MutationPartition{removed, +missing, Nil{}, Nil{}}:
      compact_changed(folder, removed, missing, compact_moved_kvs(dest, False{}),
        native_move_destination.receipt(Some{receipt}, I.copyuid_lists_equal(copied, asked)))
    case _ MutationPartition{+removed, missing, skipped, unknown}:
      +reason = cleanup_reason(p, proc_lines(p))
      message = Bool.pick(String, cleanup_stopped_before_store(p, 2),
        "the destination copy succeeded and cleanup stopped before modifying the source; " ++
          "check the destination before retrying (" ++ Bool.pick(String, String.eq(reason, stale_msg()),
            "the source UIDVALIDITY check failed; search again", reason) ++ ")",
        "the move was cut off after COPY; messages may be in both " ++ folder ++ " and " ++ dest ++
          "; check the destination before retrying (" ++ reason ++ ")")
      compact_partial_move_result(folder, dest, False{},
        message,
        List.append(&2, J.Json,
          partition_fields(MutationPartition{removed, missing, skipped, unknown}), [
            compact_destination_uids_unavailable("the move did not complete"),
            J.kv("copied", uids_json(copied)), J.kv("deleted_flag_set", uids_json(marked)),
            J.kv("removed", uids_json(removed))]))

def cleanup_result(+p: Policy.Proc, folder: String, dest: String, +asked: List<&2, U32>,
  +receipt: I.CopyUid, missing: List<&2, U32>) -> Policy.Out:
  +lines = proc_lines(p)
  +copied = receipt_sources(Some{receipt})
  # Report the observed flag state separately from the removal partition.
  marked = common_uids(copied, List.append(&2, U32,
    cleanup_marked(copied, I.flag_fetches(I.replies(lines, 3))),
    limit_processed(command_cutoff(lines, 3), copied)))
  +previous = command_removed(lines, 3, copied)
  removed = List.concat(&2, U32, [
    previous, command_removed(lines, 4, copied),
    limit_processed(command_cutoff(lines, 4), minus(copied, previous))
  ])
  partition = mutation_partition(asked, removed, missing, [])
  cleanup_result.at(SearchUids.complete(lines, 4), p, folder, dest, asked, receipt, copied,
    marked, partition)

def compact_copy_warning(
  +folder: String, +dest: String, asked: List<&2, U32>, missing: List<&2, U32>,
  +copied: Maybe<&2, I.CopyUid>, reason: String
) -> Policy.Out:
  compact_partial_move_result(folder, dest, False{}, reason ++ "; messages may be in both " ++
    folder ++ " and " ++ dest ++ "; check the destination before retrying",
    List.append(&2, J.Json, partition_fields(mutation_partition(asked, [], missing, [])), [
      compact_destination_uids_unavailable("the move did not complete"),
      J.kv("copied", Bool.pick(J.Json, Maybe.is_some(&2, I.CopyUid, copied),
        uids_json(receipt_sources(copied)), J.JNull{})),
      J.kv("deleted_flag_set", uids_json([])),
      J.kv("removed", uids_json([]))]))

def compact_copy_cleanup(
  receipt: Maybe<&2, I.CopyUid>, +folder: String, dest: String,
  asked: List<&2, U32>, missing: List<&2, U32>, uidv: U32
) -> IO(Policy.Out):
  match receipt:
    case None{}:
      pure_out(compact_copy_warning(folder, dest, asked, missing, None{},
        "the server acknowledged COPY without a usable COPYUID and kept the originals"))
    case Some{+confirmed}:
      do IO<Policy.Out>:
        plan : List<&2, I.Cmd> = Ops.plan_move_cleanup(folder, uidv, Some{confirmed})
        p : Policy.Proc <- imap_mutation.script(I.mutation_script.go(plan, 1, True{}))
        return cleanup_result(p, folder, dest, asked, confirmed, missing)

def compact_copy_stopped(
  status: String, receipt: Maybe<&2, I.CopyUid>, p: Policy.Proc,
  folder: String, dest: String, asked: List<&2, U32>, missing: List<&2, U32>
) -> Policy.Out:
  match status:
    case SNil{}:
      compact_copy_warning(folder, dest, asked, missing, receipt,
        "the connection failed before COPY completed (" ++ run_failure(imap_result(p)) ++ ")")
    case "OK":
      compact_copy_warning(folder, dest, asked, missing, receipt,
        "the server acknowledged COPY with MESSAGELIMIT and kept the originals")
    case _:
      Policy.Err{run_failure(imap_result(p))}

def compact_copy_move.at(
  complete: Bool, guard_complete: Bool, +p: Policy.Proc, +folder: String,
  +uids: List<&2, U32>, +dest: String, uidv: U32, +lines: List<&2, I.RLine>, +n: U32
) -> IO(Policy.Out):
  match complete guard_complete:
    case True{} _:
      compact_copy_cleanup(CopyUid.for_request(lines, n, False{}, uids),
        folder, dest, uids, guard_missing(lines, 2, (n - 1 : U32), uids), uidv)
    case False{} True{}:
      pure_out(compact_copy_stopped(I.status(lines, n),
        CopyUid.for_request(lines, n, False{}, uids), p, folder, dest, uids,
        guard_missing(lines, 2, (n - 1 : U32), uids)))
    case False{} False{}:
      pure_out(Bool.pick(Policy.Out, Policy.helper_lost(p),
        compact_copy_stopped("", None{}, p, folder, dest, uids, []),
        Policy.Err{guard_failure(lines, (n - 1 : U32), p)}))

def compact_copy_move(
  +p: Policy.Proc, plan: List<&2, I.Cmd>, folder: String, uids: List<&2, U32>,
  dest: String, uidv: U32
) -> IO(Policy.Out):
  +lines = proc_lines(p)
  +n = I.tag_count(plan)
  compact_copy_move.at(SearchUids.complete(lines, n), SearchUids.complete(lines, (n - 1 : U32)),
    p, folder, unique_sorted_uids(asc(uids), 0), dest, uidv, lines, n)

# A successful cleanup uses the original COPY transcript for main's report.
# Receipt validation uses the normalized set and reporting uses the original list.
def explicit_copy_cleanup.result(
  cleanup: Run(), stopped: Bool, copy: Policy.Proc, plan: List<&2, I.Cmd>, folder: String,
  uids: List<&2, U32>, dest: String, method: MoveMethod
) -> Policy.Out:
  match cleanup stopped:
    case Done{lines} _:
      moved_out(copy, plan, folder, uids, dest, method)
    case Fail{error} True{}:
      +reason = Policy.error_message(error)
      partial_move_result(folder, dest, False{},
        "the destination copy succeeded and cleanup stopped before modifying the source; " ++
          "check the destination before retrying (" ++ Bool.pick(String, String.eq(reason, stale_msg()),
            "the source UIDVALIDITY check failed; search again", reason) ++ ")",
        [destination_uids_unavailable("the move did not complete")])
    case Fail{reason} False{}:
      partial_out(Policy.error_message(reason), folder, dest, False{})

def explicit_copy_cleanup(
  receipt: Maybe<&2, I.CopyUid>, copy: Policy.Proc, +plan: List<&2, I.Cmd>, +folder: String,
  uids: List<&2, U32>, dest: String, method: MoveMethod, uidv: U32
) -> IO(Policy.Out):
  match receipt:
    case None{}:
      pure_out(partial_out("the server acknowledged COPY without a usable COPYUID and kept " ++
        "the originals", folder, dest, False{}))
    case Some{confirmed}:
      do IO<Policy.Out>:
        cleanup : List<&2, I.Cmd> = Ops.plan_move_cleanup(folder, uidv, Some{confirmed})
        # Keep the STORE and EXPUNGE tags used in main's refusal text.
        +first : U32 = (move_tag(plan, False{}) - 1 : U32)
        +p : Policy.Proc <- imap_mutation.script(I.script.go(cleanup, first))
        return explicit_copy_cleanup.result(imap_result(p),
          cleanup_stopped_before_store(p, (first + 1 : U32)), copy, plan, folder, uids, dest, method)

def explicit_copy_move(
  result: Run(), copy: Policy.Proc, +plan: List<&2, I.Cmd>, folder: String,
  +uids: List<&2, U32>, dest: String, method: MoveMethod, uidv: U32
) -> IO(Policy.Out):
  match result:
    case Fail{reason}:
      pure_out(moved_out(copy, plan, folder, uids, dest, method))
    case Done{lines}:
      +asked = unique_sorted_uids(asc(uids), 0)
      explicit_copy_cleanup(CopyUid.for_request(lines, move_tag(plan, False{}), False{}, asked),
        copy, plan, folder, uids, dest, method, uidv)

def move_plan.run(
  +plan: List<&2, I.Cmd>, folder: String, uids: List<&2, U32>, dest: String,
  method: MoveMethod, uidv: U32, compact: Bool
) -> IO(Policy.Out):
  match method compact:
    case MoveMethod{True{}, uidplus} False{}:
      do IO<Policy.Out>:
        p : Policy.Proc <- imap_proc(plan)
        return moved_out(p, plan, folder, uids, dest, MoveMethod{True{}, uidplus})
    case MoveMethod{True{}, uidplus} True{}:
      do IO<Policy.Out>:
        p : Policy.Proc <- imap_mutation(plan)
        return native_move_out(p, plan, folder, uids, dest, MoveMethod{True{}, uidplus})
    case MoveMethod{False{}, uidplus} False{}:
      do IO<Policy.Out>:
        +p : Policy.Proc <- imap_proc(plan)
        result : Policy.Out <- explicit_copy_move(imap_result(p), p, plan, folder, uids, dest,
          MoveMethod{False{}, uidplus}, uidv)
        return result
    case MoveMethod{False{}, uidplus} True{}:
      do IO<Policy.Out>:
        p : Policy.Proc <- imap_mutation(plan)
        compact_copy_move(p, plan, folder, uids, dest, uidv)

# Why a server can take no move plan (see Ops.plan_move).
def no_move_problem() -> String:
  "the server supports neither MOVE nor UIDPLUS; refusing to move with a plain EXPUNGE, " ++
    "which could remove other messages"

def move_plan(
  +plan: List<&2, I.Cmd>,
  folder: String,
  uids: List<&2, U32>,
  dest: String,
  method: MoveMethod,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match plan:
    case Nil{}:
      pure_out(Policy.Err{no_move_problem()})
    case h <> t:
      preview_or_run(dry, ImapPreview{plan},
        move_plan.run(plan, folder, uids, dest, method, uidv, compact))

def move_caps.if(
  stale: Bool,
  problem: String,
  +caps: List<&2, String>,
  +folder: String,
  +uids: List<&2, U32>,
  +dest: String,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match stale problem:
    case True{} _:
      pure_out(Policy.error(stale_msg(), Policy.StaleUidValidity{}))
    case False{} SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case False{} SNil{}:
      +move = I.has_cap(caps, "MOVE")
      +uidplus = I.has_cap(caps, "UIDPLUS")
      move_plan(Ops.plan_move(folder, uids, dest, move, uidplus, uidv),
        folder, uids, dest, MoveMethod{move, uidplus}, uidv, dry, compact)

def move_caps(
  r: Run(),
  folder: String,
  uids: List<&2, U32>,
  +dest: String,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      move_caps.if(
        Bool.not(uidv_is(I.ok_code(lines, "UIDVALIDITY"), uidv)),
        review_move_problem(delim_of(I.folders(lines)), dest),
        I.caps(lines), folder, uids, dest, uidv, dry, compact)

def move_request(uidv: U32, folder: String, +dest: String) -> String:
  Bool.pick(String, String.is_empty(dest) || I.same_name(dest, folder),
    "\"destination\" must name a different folder",
    Bool.pick(String, U32.is_zero(uidv), uidv_missing(), ""))

def move_uids.if(
  problem: String,
  +folder: String,
  uids: List<&2, U32>,
  dest: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(invalid_argument(SCon{h, t}))
    case SNil{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_preflight(folder))
        move_caps(r, folder, uids, dest, uidv, dry, compact)

def move_uids(u: Uids(), +folder: String, +dest: String, +uidv: U32, dry: Bool, compact: Bool)
  -> IO(Policy.Out):
  match u:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{uids}:
      move_uids.if(move_request(uidv, folder, dest), folder, uids, dest, uidv, dry, compact)

type MoveRole is Data:
  MoveArchive{}
  MoveJunk{}

def move_role_name(role: MoveRole) -> String:
  match role:
    case MoveArchive{}:
      "Archive"
    case MoveJunk{}:
      "Junk"

def move_role_folder(role: MoveRole, archive: Maybe<&2, String>, junk: Maybe<&2, String>)
  -> Maybe<&2, String>:
  match role:
    case MoveArchive{}:
      archive
    case MoveJunk{}:
      junk

def role_move_into(
  problem: String, +dest: String, +caps: List<&2, String>, +folder: String,
  +uids: List<&2, U32>, +uidv: U32, dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      +move = I.has_cap(caps, "MOVE")
      +uidplus = I.has_cap(caps, "UIDPLUS")
      move_plan(Ops.plan_role_move(folder, uids, Some{dest}, move, uidplus, uidv),
        folder, uids, dest, MoveMethod{move, uidplus}, uidv, dry, compact)

def role_move_request(role: MoveRole, +uidv: U32, +folder: String, +dest: String) -> String:
  Bool.pick(String, I.same_name(folder, dest),
    "these messages are already in the " ++ move_role_name(role) ++ " folder \"" ++
      dest ++ "\"; nothing was changed",
    move_request(uidv, folder, dest))

def role_move_to(
  target: Maybe<&2, String>, role: MoveRole, delim: String, caps: List<&2, String>,
  +folder: String, uids: List<&2, U32>, +uidv: U32, dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match target:
    case None{}:
      +name = move_role_name(role)
      pure_out(Policy.Err{"no unique selectable " ++ name ++ " folder: configure MAILBEND_" ++
        String.to_upper(name) ++ "_FOLDER"})
    case Some{+dest}:
      role_move_into(first_of(role_move_request(role, uidv, folder, dest), review_move_problem(delim, dest)),
        dest, caps, folder, uids, uidv, dry, compact)

def role_move_folders(
  f: Fs(), +role: MoveRole, caps: List<&2, String>, folder: String, uids: List<&2, U32>,
  uidv: U32, dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m) ++ "; nothing was changed"})
    case Done{Policy.Folders{fs, drafts, trash, sent, junk, archive}}:
      role_move_to(move_role_folder(role, archive, junk), role, delim_of(fs), caps, folder,
        uids, uidv, dry, compact)

def role_move_found.if(
  problem: String, +lines: List<&2, I.RLine>, role: MoveRole, folder: String, uids: List<&2, U32>,
  uidv: U32, dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.error(SCon{h, t}, Policy.StaleUidValidity{}))
    case SNil{}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        role_move_folders(f, role, I.caps(lines), folder, uids, uidv, dry, compact)

def role_move_found(
  r: Run(), role: MoveRole, folder: String, uids: List<&2, U32>, +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      role_move_found.if(uidv_problem(lines, uidv), lines, role, folder, uids, uidv, dry, compact)

def role_move_uids(
  u: Uids(), missing: Bool, role: MoveRole, +folder: String, uidv: U32, dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match u missing:
    case Fail{m} _:
      pure_out(invalid_argument(m))
    case Done{uids} True{}:
      pure_out(invalid_argument(uidv_missing()))
    case Done{uids} False{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_preflight(folder))
        role_move_found(r, role, folder, uids, uidv, dry, compact)

def t_role_move(role: MoveRole, +args: J.Json) -> IO(Policy.Out):
  +uidv = uidv_arg(args)
  role_move_uids(change_uids_arg(args), U32.is_zero(uidv), role, folder_arg(args), uidv,
    dry_arg(args), uses_uid_set(args))

def t_move.to(role: Maybe<&2, J.Json>, dest: Maybe<&2, J.Json>, +args: J.Json) -> IO(Policy.Out):
  match role dest:
    case None{} None{}:
      pure_out(invalid_argument("\"destination\" is required"))
    case None{} Some{_}:
      move_uids(change_uids_arg(args), folder_arg(args), Policy.str_arg(args, "destination", ""),
        uidv_arg(args), dry_arg(args), uses_uid_set(args))
    case Some{_} Some{_}:
      pure_out(invalid_argument("pass exactly one of \"destination\" and \"destination_role\""))
    case Some{J.JStr{"archive"}} None{}:
      t_role_move(MoveArchive{}, args)
    case Some{J.JStr{"junk"}} None{}:
      t_role_move(MoveJunk{}, args)
    case _ _:
      pure_out(invalid_argument("\"destination_role\" must be \"archive\" or \"junk\""))

def t_move(+args: J.Json) -> IO(Policy.Out):
  t_move.to(J.get(args, "destination_role"), J.get(args, "destination"), args)

def trash_into(
  same: Bool,
  +trash: String,
  +caps: List<&2, String>,
  +folder: String,
  +uids: List<&2, U32>,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match same:
    case True{}:
      pure_out(Policy.Err{"these messages are already in the trash folder \"" ++ trash ++
        "\"; nothing was changed"})
    case False{}:
      +move = I.has_cap(caps, "MOVE")
      +uidplus = I.has_cap(caps, "UIDPLUS")
      move_plan(Ops.plan_trash(folder, uids, trash, move, uidplus, uidv),
        folder, uids, trash, MoveMethod{move, uidplus}, uidv, dry, compact)

def trash_to.if(
  problem: String,
  +trash: String,
  caps: List<&2, String>,
  +folder: String,
  uids: List<&2, U32>,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      trash_into(I.same_name(trash, folder), trash, caps, folder, uids, uidv, dry, compact)

def trash_to(
  trash: Maybe<&2, String>,
  delim: String,
  caps: List<&2, String>,
  +folder: String,
  uids: List<&2, U32>,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match trash:
    case None{}:
      pure_out(Policy.Err{"no unique selectable Trash folder: configure MAILBEND_TRASH_FOLDER"})
    case Some{+t}:
      trash_to.if(review_trash_problem(delim, folder, t), t, caps, folder, uids, uidv, dry, compact)

def trash_fs(
  f: Fs(),
  caps: List<&2, String>,
  folder: String,
  uids: List<&2, U32>,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m) ++ "; nothing was changed"})
    case Done{Policy.Folders{fs, drafts, trash, sent, junk, archive}}:
      trash_to(trash, delim_of(fs), caps, folder, uids, uidv, dry, compact)

def trash_found.if(
  problem: String,
  +lines: List<&2, I.RLine>,
  folder: String,
  uids: List<&2, U32>,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.error(SCon{h, t}, Policy.StaleUidValidity{}))
    case SNil{}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        trash_fs(f, I.caps(lines), folder, uids, uidv, dry, compact)

def trash_found(
  r: Run(),
  folder: String,
  uids: List<&2, U32>,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      trash_found.if(uidv_problem(lines, uidv), lines, folder, uids, uidv, dry, compact)

def trash_uids.if(
  missing: Bool,
  +folder: String,
  uids: List<&2, U32>,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match missing:
    case True{}:
      pure_out(invalid_argument(uidv_missing()))
    case False{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_preflight(folder))
        trash_found(r, folder, uids, uidv, dry, compact)

def trash_uids(u: Uids(), folder: String, +uidv: U32, dry: Bool, compact: Bool) -> IO(Policy.Out):
  match u:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{uids}:
      trash_uids.if(U32.is_zero(uidv), folder, uids, uidv, dry, compact)

def t_trash(+args: J.Json) -> IO(Policy.Out):
  trash_uids(change_uids_arg(args), folder_arg(args), uidv_arg(args), dry_arg(args),
    uses_uid_set(args))

def delete_kvs(folder: String) -> List<&2, J.Json>:
  [J.kv("ok", J.bool(True{})), J.kv("folder", J.str(folder)),
    J.kv("permanently_deleted", J.bool(True{}))]

def delete_result.partition(
  complete: Bool, p: MutationPartition, +folder: String, reason: String
) -> Policy.Out:
  match complete p:
    case True{} MutationPartition{done, missing, Nil{}, Nil{}}:
      compact_changed(folder, done, missing, [J.kv("permanently_deleted", J.bool(True{}))], [])
    case _ _:
      mutation_partial(folder, reason ++ "; check the mailbox before retrying the delete", p)

def delete_result(
  guard_ok: Bool, +lines: List<&2, I.RLine>, +n: U32, +p: Policy.Proc,
  folder: String, +asked: List<&2, U32>, +planned: List<&2, U32>
) -> Policy.Out:
  match guard_ok:
    case True{}:
      +complete = SearchUids.complete(lines, n)
      +missing = guard_missing(lines, 2, 3, planned)
      +previous = command_removed(lines, (n - 1 : U32), planned)
      removed = List.concat(&2, U32, [
        previous, command_removed(lines, n, planned),
        limit_processed(command_cutoff(lines, n), minus(minus(planned, missing), previous))
      ])
      delete_result.partition(complete, mutation_partition(asked, removed, missing, []),
        folder, Bool.pick(String, complete,
          "the server acknowledged UID EXPUNGE without identifying every removed UID",
          first_of(run_failure(imap_result(p)), "the server did not confirm the delete")))
    case False{}:
      Policy.Err{guard_failure(lines, 3, p)}

def delete_plan.run(
  compact: Bool, +plan: List<&2, I.Cmd>, +folder: String, uids: List<&2, U32>,
  planned: List<&2, U32>
) -> IO(Policy.Out):
  match compact:
    case False{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(plan)
        return changed_out(r, uids, folder, delete_kvs(folder))
    case True{}:
      do IO<Policy.Out>:
        +p : Policy.Proc <- imap_mutation.script(I.mutation_script.go(plan, 1, True{}))
        +lines : List<&2, I.RLine> = proc_lines(p)
        return delete_result(SearchUids.complete(lines, 3), lines, I.tag_count(plan), p,
          folder, uids, planned)

def delete_refused(blocked: String, report: List<&2, J.Json>) -> Policy.Out:
  match blocked:
    case SNil{}:
      Policy.Err{
        "the server lacks UIDPLUS; refusing a plain EXPUNGE, which could remove other messages"}
    case SCon{h, t}:
      gate_blocked(SCon{h, t} ++ "; nothing was deleted", report)

def delete_report(o: Policy.Out, report: List<&2, J.Json>) -> Policy.Out:
  match o report:
    case Policy.Err{m} h <> rest:
      gate_blocked(m, h <> rest)
    case Policy.CodedErr{Policy.ToolError{m, code, retryable}} h <> rest:
      gate_blocked.coded(m, code, h <> rest)
    case _ _:
      with_fields(o, report)

# No plan means the gate blocked the delete (`blocked` says why) or the
# server lacks UIDPLUS. `report` is what the gate found, with Jev on.
def delete_plan(
  +plan: List<&2, I.Cmd>,
  blocked: String,
  report: List<&2, J.Json>,
  folder: String,
  uids: List<&2, U32>,
  planned: List<&2, U32>,
  dry: Bool, +compact: Bool
) -> IO(Policy.Out):
  match plan:
    case Nil{}:
      pure_out(delete_refused(blocked, report))
    case h <> t:
      do IO<Policy.Out>:
        o : Policy.Out <- preview_or_run(dry, ImapChangePreview{plan, compact},
          delete_plan.run(compact, plan, folder, uids, planned))
        return delete_report(o, report)

# The delete once the gate has decided: its plan, over the UIDs `planned`,
# comes only through Jev.delete_checked, so a veto or a failed check leaves
# it none. Of the requested `uids`, those it did not delete are reported
# missing.
def delete_decided(
  d: Jev.Decision,
  uidplus: Bool,
  +folder: String,
  +planned: List<&2, U32>,
  uids: List<&2, U32>,
  confirm: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  Jev.Decision{+g, report} = d
  delete_plan(Jev.delete_checked(g, Ops.plan_delete(folder, planned, confirm, uidplus, uidv)),
    Jev.gate_reason(g), report, folder, uids, planned, dry, compact)

# What Jev's answers to the keep questions decide; TypeSafe failing blocks.
def delete_answered.report(d: Jev.Decision, rs: List<&2, RequestLog>) -> Jev.Decision:
  Jev.Decision{g, fields} = d
  Jev.Decision{g, List.append(&2, J.Json, fields, [request_field(rs)])}

def delete_answered.put(c: Jev.Content, strict: Jev.Strictness, error: Maybe<&2, String>, p: Progress)
  -> Jev.Decision:
  Progress{xs, +rs} = p
  answers = List.reverse(&2, Jev.Answered, progress_answers(xs, rs))
  delete_answered.report(Jev.delete_with_error(c, strict, answers, error), rs)

def delete_answered(t: Tally(), c: Jev.Content, strict: Jev.Strictness) -> Jev.Decision:
  match t:
    case Fail{Stopped{m, p}}:
      delete_answered.put(c, strict, Some{m}, p)
    case Done{p}:
      delete_answered.put(c, strict, None{}, p)

# With Jev on, the keep questions are asked about each message the
# preflight fetched (`ms`) before anything is deleted; one that would keep
# a message vetoes the delete. Only those messages are deleted: a requested
# UID the preflight did not find is reported missing, so a message that
# takes it meanwhile is never deleted unseen.
def delete_ask(
  ms: List<&2, I.Msg>,
  +c: Jev.Content,
  folder: String,
  uids: List<&2, U32>,
  confirm: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match ms:
    case Nil{}:
      pure_out(Policy.Err{none_exist(folder)})
    case m <> t:
      +asked : List<&2, I.Msg> = m <> t
      +fetched = fetched_list(asked, jev_max())
      do IO<Policy.Out>:
        strict : Jev.Strictness <- configured_strictness()
        mask : Bool <- otp_jev()
        redaction : Jev.Redaction = Jev.fetched_redaction(mask, fetched, Map.new(&2, Bool))
        steps : List<&2, Jev.Step> = Jev.requests_masked(c, fetched,
          Jev.options_for(Jev.Deleting{}, []), redaction)
        tally : Tally() <- ask_all(Retried{}, steps, [])
        delete_decided(delete_answered(tally, c, strict), True{}, folder, msg_uids(asked), uids,
          confirm, uidv, dry, compact)

# Jev is asked only when the server has UIDPLUS: without it there is no
# plan, whatever a gate decides, so nothing about the messages leaves the
# machine for a delete that cannot run.
def delete_gated(
  jev: Jev.Switch,
  lines: List<&2, I.RLine>,
  uidplus: Bool,
  folder: String,
  +uids: List<&2, U32>,
  confirm: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match jev uidplus:
    case Jev.On{+c} True{}:
      delete_ask(fetched_msgs(lines, uids, Jev.is_body(c)), c, folder, uids, confirm, uidv,
        dry, compact)
    case Jev.On{c} False{}:
      delete_decided(Jev.Decision{Jev.JevOff{}, []}, False{}, folder, uids, uids, confirm, uidv,
        dry, compact)
    case Jev.Off{} _:
      delete_decided(Jev.Decision{Jev.JevOff{}, []}, uidplus, folder, uids, uids, confirm, uidv,
        dry, compact)

# Gmail may keep what an expunge in this folder removes (see
# Ops.expunge_keeps), so the delete is refused before Jev is asked. The plan
# would be empty anyway: `uidplus` is then False (a proven law).
def delete_kept.if(
  kept: Bool,
  jev: Jev.Switch,
  lines: List<&2, I.RLine>,
  uidplus: Bool,
  folder: String,
  uids: List<&2, U32>,
  confirm: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match kept:
    case True{}:
      pure_out(Policy.Err{
        "on Gmail a permanent delete is certain only in Trash or Spam, and the server did not " ++
          "confirm that this folder is either (by one selectable LIST row with the \\Trash or " ++
          "\\Junk attribute); nothing was deleted. Elsewhere an expunge removes the folder's " ++
          "label, and the account's IMAP settings decide whether the messages stay in All " ++
          "Mail; " ++ delete_advice(lines)})
    case False{}:
      delete_gated(jev, lines, uidplus, folder, uids, confirm, uidv, dry, compact)

def delete_caps.if(
  problem: String,
  jev: Jev.Switch,
  +lines: List<&2, I.RLine>,
  +folder: String,
  uids: List<&2, U32>,
  confirm: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.error(SCon{h, t}, Policy.StaleUidValidity{}))
    case SNil{}:
      +caps = I.caps(lines)
      +kept = Ops.expunge_keeps(caps, Policy.named_attrs(I.folders(lines), folder))
      delete_kept.if(kept, jev, lines, Ops.delete_uidplus(kept, caps), folder, uids, confirm, uidv,
        dry, compact)

def delete_caps(
  r: Run(),
  jev: Jev.Switch,
  folder: String,
  uids: List<&2, U32>,
  confirm: String,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      delete_caps.if(uidv_problem(lines, uidv), jev, lines, folder, uids, confirm, uidv,
        dry, compact)

# The session before a delete; with Jev on it also fetches what Jev may see
# of each message.
def delete_preflight(jev: Jev.Switch, folder: String, uids: List<&2, U32>) -> List<&2, I.Cmd>:
  match jev:
    case Jev.Off{}:
      Ops.plan_preflight(folder)
    case Jev.On{c}:
      Ops.plan_classify(folder, uids, Jev.is_body(c), jev_max())

def delete_uids.if(
  problem: String,
  +jev: Jev.Switch,
  +folder: String,
  +uids: List<&2, U32>,
  confirm: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(invalid_argument(SCon{h, t}))
    case SNil{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(delete_preflight(jev, folder, uids))
        delete_caps(r, jev, folder, uids, confirm, uidv, dry, compact)

# The plan itself refuses without the confirmation word (a proven law);
# these checks only explain why before connecting.
def delete_request(confirm: String, uidv: U32) -> String:
  Bool.pick(String, Bool.not(String.eq(confirm, Ops.confirm_word())),
    "mail_delete permanently removes messages and cannot be undone; pass \"confirm\": " ++
      "\"permanently-delete\" to proceed (use mail_trash to move them to Trash instead)",
    Bool.pick(String, U32.is_zero(uidv), uidv_missing(), ""))

def delete_uids(
  u: Uids(),
  jev: Jev.Switch,
  folder: String,
  +confirm: String,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match u:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{uids}:
      delete_uids.if(delete_request(confirm, uidv), jev, folder, uids, confirm, uidv, dry, compact)

# With Jev on, a delete asks Jev about each message, so it takes no more
# UIDs than a Jev tool does.
def delete_uids_of(jev: Jev.Switch, u: Uids()) -> Uids():
  match jev:
    case Jev.Off{}:
      u
    case Jev.On{c}:
      jev_uids("mail_delete", u)

def t_delete(+args: J.Json, +jev: Jev.Switch) -> IO(Policy.Out):
  delete_uids(delete_uids_of(jev, change_uids_arg(args)), jev, folder_arg(args),
    Policy.str_arg(args, "confirm", ""), uidv_arg(args), dry_arg(args), uses_uid_set(args))

# Folders: create, rename, label
# ------------------------------

# A label is a folder. The rules below keep these tools from touching the
# folders MailBend relies on, directly or through a parent, a child or a
# rename that moves a whole subtree. They are decided here, before any
# command is sent; the plans themselves only create, rename, subscribe and
# unsubscribe.

# LIST rows supply their own delimiter. NIL leaves the name in one piece.
def levels(delim: String, name: String) -> List<&2, String>:
  match delim:
    case SCon{c, SNil{}}:
      String.split(name, c)
    case _:
      [name]

type MailboxPath is Data:
  MailboxPath{name: String, delim: String, parts: List<&2, String>, attrs: List<&2, String>}

type ReservedPath is Data:
  ReservedPath{name: String, listed: Maybe<&2, MailboxPath>}

type Guard is Data:
  Guard{
    fs: List<&2, I.Folder>,
    paths: List<&2, MailboxPath>,
    reserved: List<&2, ReservedPath>,
    filing_roots: List<&2, ReservedPath>,
    delim: String
  }

# A folder tool's request: create `name`, or rename `from` to `to`.
type FolderChange is Data:
  FolderCreate{name: String}
  FolderRename{from: String, to: String}

# Names reserved whether or not the server advertises them: the review folder,
# and the conventional role names that role resolution falls back to.
def reserved_names() -> List<&2, String>:
  Ops.review_folder() <> Policy.conventional_names()

def reserved_note() -> String:
  "INBOX, Drafts, Sent, Trash, Junk, Archive (also under their usual names), To Delete, " ++
    "and any folder configured for one of those roles or advertised with any special-use role"

def maybe_name(m: Maybe<&2, String>, rest: List<&2, String>) -> List<&2, String>:
  match m:
    case Some{n}:
      n <> rest
    case None{}:
      rest

# The folders that advertise a role.
def advertised_names(fs: List<&2, I.Folder>) -> List<&2, String>:
  match fs:
    case Nil{}:
      []
    case I.Folder{name, d, attrs} <> t:
      List.filter.put(String, name, advertised_names(t), Policy.recognized_role(attrs))

# Kept by hand: List.map takes only affine lists.
def lowered(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      String.to_lower(x) <> lowered(t)

# The role folders: those resolved for a role, and those that advertise one.
def role_names(
  fs: List<&2, I.Folder>,
  drafts: Maybe<&2, String>,
  trash: Maybe<&2, String>,
  sent: Maybe<&2, String>,
  junk: Maybe<&2, String>,
  archive: Maybe<&2, String>
) -> List<&2, String>:
  List.append(&2, String,
    maybe_name(drafts, maybe_name(trash, maybe_name(sent, maybe_name(junk,
      maybe_name(archive, []))))),
    advertised_names(fs))

def mailbox_paths(fs: List<&2, I.Folder>) -> List<&2, MailboxPath>:
  match fs:
    case Nil{}:
      []
    case I.Folder{+name, +delim, attrs} <> rest:
      MailboxPath{name, delim, levels(delim, name), attrs} <> mailbox_paths(rest)

def same_root(a: String, b: String) -> Bool:
  String.eq(String.to_lower(a), String.to_lower(b))

def named_reserved_root(parts: List<&2, String>, name: String) -> Bool:
  match parts:
    case root <> Nil{}:
      same_root(root, name)
    case _:
      False{}

def listed_reserved_paths(paths: List<&2, MailboxPath>, +want: String, +filing: Bool) ->
  List<&2, ReservedPath>:
  match paths:
    case Nil{}:
      []
    case +path <> rest:
      MailboxPath{name, _, parts, _} = path
      List.filter.put(ReservedPath, ReservedPath{want, Some{path}},
        listed_reserved_paths(rest, want, filing),
        Bool.pick(Bool, filing, same_root(name, want),
          String.eq(name, want) || named_reserved_root(parts, want)))

def reserved_paths.fallback(paths: List<&2, ReservedPath>, name: String) -> List<&2, ReservedPath>:
  match paths:
    case Nil{}:
      [ReservedPath{name, None{}}]
    case path <> rest:
      path <> rest

def reserved_paths(+paths: List<&2, MailboxPath>, names: List<&2, String>, +filing: Bool) ->
  List<&2, ReservedPath>:
  match names:
    case Nil{}:
      []
    case +name <> rest:
      List.append(&2, ReservedPath,
        reserved_paths.fallback(listed_reserved_paths(paths, name, filing), name),
        reserved_paths(paths, rest, filing))

# Keep each reserved root's delimiter when LIST reports one.
def guard_of(
  +fs: List<&2, I.Folder>,
  drafts: Maybe<&2, String>,
  trash: Maybe<&2, String>,
  sent: Maybe<&2, String>,
  junk: Maybe<&2, String>,
  archive: Maybe<&2, String>
) -> Guard:
  roles = role_names(fs, drafts, trash, sent, junk, archive)
  +paths = mailbox_paths(fs)
  +names = List.append(&2, String, roles, reserved_names())
  Guard{fs, paths, reserved_paths(paths, names, False{}), reserved_paths(paths, names, True{}),
    delim_of(fs)}

# The guard for the folders and their resolved roles.
def guard_for(f: Policy.Folders) -> Guard:
  Policy.Folders{fs, drafts, trash, sent, junk, archive} = f
  guard_of(fs, drafts, trash, sent, junk, archive)

def guard_fs(g: Guard) -> List<&2, I.Folder>:
  Guard{fs, _, _, _, _} = g
  fs

def guard_paths(g: Guard) -> List<&2, MailboxPath>:
  Guard{_, paths, _, _, _} = g
  paths

def guard_reserved_paths(g: Guard) -> List<&2, ReservedPath>:
  Guard{_, _, reserved, _, _} = g
  reserved

def guard_filing_roots(g: Guard) -> List<&2, ReservedPath>:
  Guard{_, _, _, roots, _} = g
  roots

def reserved_path_names(paths: List<&2, ReservedPath>) -> List<&2, String>:
  match paths:
    case Nil{}:
      []
    case ReservedPath{name, _} <> rest:
      String.to_lower(name) <> reserved_path_names(rest)

def guard_reserved(g: Guard) -> List<&2, String>:
  reserved_path_names(guard_reserved_paths(g))

def guard_delim(g: Guard) -> String:
  Guard{_, _, _, _, delim} = g
  delim

def has_folder(g: Guard, name: String) -> Bool:
  Maybe.is_some(&2, String, I.named(guard_fs(g), name))

def has_empty_level(ls: List<&2, String>) -> Bool:
  List.any(~&2, ~String, ~(l => String.is_empty(l)), ls)

# `ls` without its last level, given the level `h` that precedes it.
def without_last(ls: List<&2, String>, h: String) -> List<&2, String>:
  match ls:
    case Nil{}:
      []
    case n <> rest:
      h <> without_last(rest, n)

def init_of(ls: List<&2, String>) -> List<&2, String>:
  match ls:
    case Nil{}:
      []
    case h <> t:
      without_last(t, h)

def segment_prefix(root: List<&2, String>, parts: List<&2, String>) -> Bool:
  match root parts:
    case Nil{} _:
      True{}
    case a <> more b <> tail:
      String.eq(a, b) && segment_prefix(more, tail)
    case _ _:
      False{}

def path_prefix(root: List<&2, String>, parts: List<&2, String>) -> Bool:
  match root parts:
    case a <> more b <> tail:
      same_root(a, b) && segment_prefix(more, tail)
    case _ _:
      False{}

def path_in_root.listed(
  listed: Maybe<&2, MailboxPath>, root: String, name: String, delim: String, parts: List<&2, String>
) -> Bool:
  match listed:
    case None{}:
      path_prefix([root], parts)
    case Some{MailboxPath{n, d, root_parts, _}}:
      String.eq(n, name) || (String.eq(d, delim) && path_prefix(root_parts, parts))

def folded_root_prefix(root: List<&2, String>, parts: List<&2, String>) -> Bool:
  match root parts:
    case Nil{} _:
      True{}
    case a <> more b <> tail:
      same_root(a, b) && folded_root_prefix(more, tail)
    case _ _:
      False{}

# A proper prefix ending at a delimiter can reach the listed root, even
# when the parent's casing or delimiter differs from the child's.
def is_root_parent(root: MailboxPath, +name: String, delim: String) -> Bool:
  MailboxPath{root_name, root_delim, +root_parts, _} = root
  +prefix = String.take(name, String.length(root_name))
  +parts = levels(root_delim, prefix)
  inside(delim, prefix, name) &&
    Nat.is_eq(List.length(&2, String, root_parts), List.length(&2, String, parts)) &&
    folded_root_prefix(root_parts, parts)

def path_in_filing_root(
  listed: Maybe<&2, MailboxPath>, root: String, name: String, +delim: String, parts: List<&2, String>
) -> Bool:
  match listed:
    case None{}:
      folded_root_prefix(levels(delim, root), parts)
    case Some{+parent}:
      MailboxPath{_, _, root_parts, _} = parent
      folded_root_prefix(root_parts, parts) || is_root_parent(parent, name, delim)

def path_in_root(root: ReservedPath, path: MailboxPath, filing: Bool) -> Bool:
  ReservedPath{r, listed} = root
  MailboxPath{name, delim, parts, _} = path
  match filing:
    case True{}:
      path_in_filing_root(listed, r, name, delim, parts)
    case False{}:
      path_in_root.listed(listed, r, name, delim, parts)

def rules_path_in_root(root: ReservedPath, path: MailboxPath) -> Bool:
  match root path:
    case ReservedPath{name, None{}} MailboxPath{_, _, parts, _}:
      path_prefix([name], parts)
    case ReservedPath{name, Some{MailboxPath{n, d, +levels, _}}} MailboxPath{dest, delim, +parts, _}:
      I.same_name(n, dest) || (String.eq(d, delim) &&
        Bool.pick(Bool, Ops.named_in(reserved_names(), name),
          path_prefix(levels, parts), segment_prefix(levels, parts)))

type RootMatch is Data:
  FilingRoot{}
  FolderRoot{}
  RuleRoleRoot{}

def root_matches(mode: RootMatch, root: ReservedPath, path: MailboxPath) -> Bool:
  match mode:
    case FilingRoot{}:
      path_in_root(root, path, True{})
    case FolderRoot{}:
      path_in_root(root, path, False{})
    case RuleRoleRoot{}:
      rules_path_in_root(root, path)

def any_reserved_root(roots: List<&2, ReservedPath>, +path: MailboxPath,
  +mode: RootMatch) -> Bool:
  match roots:
    case Nil{}:
      False{}
    case root <> rest:
      root_matches(mode, root, path) || any_reserved_root(rest, path, mode)

def same_path_row(a: MailboxPath, b: MailboxPath) -> Bool:
  MailboxPath{an, ad, _, _} = a
  MailboxPath{bn, bd, _, _} = b
  String.eq(an, bn) && String.eq(ad, bd)

# Select rows by their original spelling. A caller may use an alias on a
# case-insensitive server, so a triage source with no exact row checks all
# case-equivalent LIST names. Ancestry always uses the original row's tokens.
def case_alias(a: String, b: String) -> Bool:
  match a b:
    case SNil{} SNil{}:
      True{}
    case SCon{ac, at} SCon{bc, bt}:
      Char.is_eq(Char.to_lower(ac), Char.to_lower(bc)) && case_alias(at, bt)
    case _ _:
      False{}

def path_name_matches(aliases: Bool, listed: String, name: String) -> Bool:
  match aliases:
    case True{}:
      case_alias(listed, name)
    case False{}:
      String.eq(listed, name)

def paths_named(
  paths: List<&2, MailboxPath>, +name: String, +aliases: Bool
) -> List<&2, MailboxPath>:
  match paths:
    case Nil{}:
      []
    case +path <> rest:
      MailboxPath{listed, _, _, _} = path
      List.filter.put(MailboxPath, path, paths_named(rest, name, aliases),
        path_name_matches(aliases, listed, name))

# Each proper segment prefix can name a listed parent. Its own row
# determines how that parent is split, even when the delimiter changes.
def listed_parents(
  +paths: List<&2, MailboxPath>, +delim: String, parts: List<&2, String>, prefix: String
) -> List<&2, MailboxPath>:
  match parts:
    case Nil{}:
      []
    case _ <> Nil{}:
      []
    case head <> rest:
      +parent = prefix ++ head
      List.append(&2, MailboxPath, paths_named(paths, parent, False{}),
        listed_parents(paths, delim, rest, parent ++ delim))

def enqueue_parents(
  parents: List<&2, MailboxPath>, +pending: List<&2, MailboxPath>, +seen: List<&2, MailboxPath>
) -> List<&2, MailboxPath>:
  match parents:
    case Nil{}:
      pending
    case +p <> rest:
      fresh = Bool.not(List.contains(~MailboxPath, ~same_path_row, pending, p) ||
        List.contains(~MailboxPath, ~same_path_row, seen, p))
      enqueue_parents(rest, List.filter.put(MailboxPath, p, pending, fresh), seen)

# The queue starts with the target rows and adds each listed row at most
# once. The two list lengths bound traversal even with duplicate LIST rows.
def inside_reserved(
  fuel: Nat, +paths: List<&2, MailboxPath>, +roots: List<&2, ReservedPath>,
  pending: List<&2, MailboxPath>, +seen: List<&2, MailboxPath>,
  +mode: RootMatch
) -> Bool:
  match fuel pending:
    case 1n+left +path <> rest:
      MailboxPath{_, delim, parts, _} = path
      found = any_reserved_root(roots, path, mode)
      +visited : List<&2, MailboxPath> = path <> seen
      parents = listed_parents(paths, delim, parts, "")
      found || inside_reserved(left, paths, roots, enqueue_parents(parents, rest, visited),
        visited, mode)
    case _ _:
      False{}

# Preserve main's review refusal even if LIST gives the root a different
# delimiter. Compare the root and the boundary separately. Only the
# boundary token needs main's folding for a lower-case alphabetic delimiter.
def main_review_path(+delim: String, +name: String) -> Bool:
  +root = Ops.review_folder()
  +root_size = String.length(root)
  +tail = String.drop(name, root_size)
  boundary = String.take(tail, String.length(delim))
  same_root(String.take(name, root_size), root) && (String.is_empty(tail) ||
    (Bool.not(String.is_empty(delim)) && String.eq(String.to_lower(boundary), delim)))

def reserved_path_problem.with(
  +g: Guard, roots: List<&2, ReservedPath>, +paths: List<&2, MailboxPath>,
  mode: RootMatch
) -> Bool:
  +listed = guard_paths(g)
  fuel = (List.length(&2, MailboxPath, paths) + List.length(&2, MailboxPath, listed) : Nat)
  inside_reserved(fuel, listed, roots, paths, [], mode)

def reserved_path_problem(
  g: Guard, roots: List<&2, ReservedPath>, paths: List<&2, MailboxPath>, +filing: Bool
) -> Bool:
  reserved_path_problem.with(g, roots, paths, Bool.pick(RootMatch, filing, FilingRoot{}, FolderRoot{}))

# Main used the account-wide delimiter and folded the whole mailbox name.
# Keep those destination exclusions when the LIST path would allow filing.
def main_filing_path(+d: String, +name: String, roots: List<&2, String>) -> Bool:
  match roots:
    case Nil{}:
      False{}
    case root <> rest:
      at_or_inside(d, root, name) || main_filing_path(d, name, rest)

def rename_root_delimiter(listed: Maybe<&2, MailboxPath>, delim: String) -> String:
  match listed:
    case None{}:
      delim
    case Some{MailboxPath{_, d, _, _}}:
      d

# Rename sources retain the guard against containers of reserved folders.
def holds_reserved(reserved: List<&2, ReservedPath>, +delim: String, +name: String) -> Bool:
  match reserved:
    case Nil{}:
      False{}
    case ReservedPath{r, listed} <> t:
      at_or_inside(rename_root_delimiter(listed, delim), name, String.to_lower(r)) ||
        holds_reserved(t, delim, name)

def reserved_source(+g: Guard, +name: String) -> Bool:
  is_inbox(name) || holds_reserved(guard_reserved_paths(g), guard_delim(g), String.to_lower(name))

# The folder `name` sits in; "" for a top-level name.
def parent_of(+delim: String, name: String) -> String:
  String.join(init_of(levels(delim, name)), delim)

# `ls` with a first level spelled "inbox" in any case replaced by `inbox`.
def with_inbox(inbox: String, ls: List<&2, String>) -> List<&2, String>:
  match ls:
    case Nil{}:
      []
    case +h <> +t:
      Bool.pick(List<&2, String>, is_inbox(h), inbox <> t, h <> t)

# Only the exact name INBOX is case-insensitive, so a server could take
# "inbox/x" for a new top-level folder: the first level is rewritten to the
# INBOX name LIST gives.
def canonical_name(+g: Guard, name: String) -> String:
  +delim = guard_delim(g)
  inbox = Maybe.default(&2, String, I.named(guard_fs(g), "INBOX"), "INBOX")
  String.join(with_inbox(inbox, levels(delim, name)), delim)

def listed_hierarchy(
  fs: List<&2, I.Folder>, +name: String, +longest: Nat, +found: Maybe<&2, String>
) -> Maybe<&2, String>:
  match fs:
    case Nil{}:
      found
    case I.Folder{+parent, +delim, _} <> rest:
      +length = String.length(parent)
      +closer = Nat.is_gt(length, longest) && at_or_inside(delim, parent, name)
      listed_hierarchy(rest, name, Bool.pick(Nat, closer, length, longest),
        Bool.pick(Maybe<&2, String>, closer, Some{delim}, found))

def creation_hierarchy(g: Guard, name: String) -> Maybe<&2, String>:
  listed_hierarchy(guard_fs(g), name, 0n, None{})

def creation_name(+g: Guard, +name: String) -> String:
  Bool.pick(String, Maybe.is_some(&2, String, creation_hierarchy(g, name)), name,
    canonical_name(g, name))

def creation_delimiter(+g: Guard, name: String) -> String:
  Maybe.default(&2, String, creation_hierarchy(g, name), guard_delim(g))

def paths_or_inferred(paths: List<&2, MailboxPath>, +g: Guard, +name: String) ->
  List<&2, MailboxPath>:
  match paths:
    case Nil{}:
      +delim = creation_delimiter(g, name)
      [MailboxPath{name, delim, levels(delim, name), []}]
    case p <> rest:
      p <> rest

def source_paths(+paths: List<&2, MailboxPath>, +name: String, exact: List<&2, MailboxPath>) ->
  List<&2, MailboxPath>:
  match exact:
    case Nil{}:
      paths_named(paths, name, True{})
    case p <> rest:
      p <> rest

def reserved_target(+g: Guard, +name: String) -> Bool:
  paths = paths_or_inferred(paths_named(guard_paths(g), name, False{}), g, name)
  is_inbox(name) || main_review_path(guard_delim(g), name) ||
    reserved_path_problem(g, guard_reserved_paths(g), paths, False{})

# Why mail_triage cannot file mail out of `folder` ("" when it can).
def source_review_problem(+g: Guard, +folder: String) -> String:
  +listed = guard_paths(g)
  review = reserved_paths(listed, [Ops.review_folder()], True{})
  matches = source_paths(listed, folder, paths_named(listed, folder, False{}))
  +paths = paths_or_inferred(matches, g, folder)
  Bool.pick(String, main_review_path(guard_delim(g), folder) ||
    reserved_path_problem(g, review, paths, True{}),
    "mail_triage files mail out of other folders, never out of \"" ++ Ops.review_folder() ++
      "\", which the user reviews",
    Bool.pick(String, reserved_path_problem(g, guard_filing_roots(g), paths, True{}),
      "mail_triage cannot file mail out of a reserved role folder or its descendants", ""))

def guard_with_delimiter(g: Guard, delim: String) -> Guard:
  Guard{fs, paths, reserved, roots, _} = g
  Guard{fs, paths, reserved, roots, delim}

# Checks that need no connection.
def raw_name_problem(+name: String) -> String:
  Bool.pick(String, String.is_empty(name), "a folder name cannot be empty",
    Bool.pick(String, M.no_ctl(name), "", "a folder name cannot contain control characters"))

# With no known delimiter a nested-looking name is refused, not guessed at.
def shape_problem(g: Guard, +name: String) -> String:
  +delim = guard_delim(g)
  unknown = String.is_empty(delim) && (String.contains(name, "/") || String.contains(name, "."))
  Bool.pick(String, unknown,
    "cannot tell the server's hierarchy delimiter (LIST reports none), so \"" ++ name ++
      "\" cannot be checked as a nested name",
    Bool.pick(String, has_empty_level(levels(delim, name)),
      "\"" ++ name ++ "\" has an empty level: a folder name cannot start or end with the " ++
        "delimiter \"" ++ delim ++ "\" or repeat it",
      ""))

def reserved_problem(g: Guard, +name: String) -> String:
  Bool.pick(String, reserved_target(g, name),
    "\"" ++ name ++ "\" is, or lies inside, a folder MailBend relies on: " ++ reserved_note(), "")

def exists_problem(g: Guard, +name: String) -> String:
  Bool.pick(String, has_folder(g, name), "a folder named \"" ++ name ++ "\" already exists", "")

def parent_problem(+g: Guard, name: String) -> String:
  +parent = parent_of(guard_delim(g), name)
  Bool.pick(String, String.is_empty(parent) || has_folder(g, parent), "",
    "the parent folder \"" ++ parent ++ "\" does not exist; create it first")

# A new folder name: well formed, not reserved or inside a reserved folder,
# not taken, and directly under a folder that exists (no implicit parents).
def target_problem(+g: Guard, +name: String) -> String:
  first_of(shape_problem(g, name), first_of(reserved_problem(g, name),
    first_of(exists_problem(g, name), parent_problem(g, name))))

def creation_target_problem(+g: Guard, +name: String) -> String:
  target_problem(guard_with_delimiter(g, creation_delimiter(g, name)), name)

def create_problem.if(review: Bool, g: Guard, name: String) -> String:
  match review:
    case True{}:
      exists_problem(g, name)
    case False{}:
      creation_target_problem(g, name)

# mail_create_folder may also create the review folder, once and at top level.
def create_problem(g: Guard, +name: String) -> String:
  create_problem.if(String.eq(name, Ops.review_folder()), g, name)

def source_problem(+g: Guard, +name: String) -> String:
  first_of(Bool.pick(String, has_folder(g, name), "", "no folder is named \"" ++ name ++ "\""),
    Bool.pick(String, reserved_source(g, name),
      "\"" ++ name ++ "\" is, or contains, a folder MailBend relies on, so it cannot be " ++
        "renamed: " ++ reserved_note(),
      ""))

def nesting_problem(g: Guard, from: String, to: String) -> String:
  Bool.pick(String, at_or_inside(guard_delim(g), from, to),
    "a folder cannot be renamed to itself or into itself", "")

def moved_problem(name: String, moved: String, +problem: String) -> String:
  Bool.pick(String, String.is_empty(problem), "",
    "renaming would turn the subfolder \"" ++ name ++ "\" into \"" ++ moved ++ "\": " ++ problem)

def child_problem.if(child: Bool, +g: Guard, name: String, +moved: String) -> String:
  match child:
    case True{}:
      moved_problem(name, moved, first_of(reserved_problem(g, moved), exists_problem(g, moved)))
    case False{}:
      ""

# A subfolder follows its parent to the new path, which must be as free as a
# new folder's. Its parent comes from the rename itself, so only the
# destination's own parent has to exist already.
def child_problem(+g: Guard, +from: String, to: String, +name: String) -> String:
  child_problem.if(inside(guard_delim(g), from, name), g, name, Ops.renamed_to(from, to, name))

def children_problem(+g: Guard, +from: String, +to: String, fs: List<&2, I.Folder>) -> String:
  match fs:
    case Nil{}:
      ""
    case I.Folder{name, d, a} <> t:
      first_of(child_problem(g, from, to, name), children_problem(g, from, to, t))

def rename_problem(+g: Guard, +from: String, +to: String) -> String:
  first_of(source_problem(g, from), first_of(target_problem(g, to),
    first_of(nesting_problem(g, from, to), children_problem(g, from, to, guard_fs(g)))))

# A label folder: it exists, can be opened, and is none of the folders
# MailBend relies on, nor inside one (use mail_move or mail_trash for those).
def label_problem(+g: Guard, +label: String) -> String:
  first_of(
    Bool.pick(String, has_folder(g, label), "",
      "the label folder \"" ++ label ++ "\" does not exist: create it with mail_create_folder"),
    first_of(
      Bool.pick(String, Maybe.is_none(&2, String, Policy.named_folder(guard_fs(g), label)),
        "the label folder \"" ++ label ++ "\" cannot be selected", ""),
      reserved_problem(g, label)))

# What each kind of folder change checks, plans and reports.
def change_raw_problem(c: FolderChange) -> String:
  match c:
    case FolderCreate{name}:
      raw_name_problem(name)
    case FolderRename{from, to}:
      first_of(raw_name_problem(from), raw_name_problem(to))

def change_problem(g: Guard, c: FolderChange) -> String:
  match c:
    case FolderCreate{name}:
      create_problem(g, name)
    case FolderRename{from, to}:
      rename_problem(g, from, to)

def change_canonical(g: Guard, c: FolderChange) -> FolderChange:
  match c:
    case FolderCreate{name}:
      FolderCreate{creation_name(g, name)}
    case FolderRename{from, to}:
      FolderRename{from, canonical_name(g, to)}

# The folders of `fs` that are `root` or inside it, exist, and are among the
# subscribed folders `subs`: the ones whose subscription a rename moves.
def subscribed_tree(
  +delim: String,
  +root: String,
  fs: List<&2, I.Folder>,
  +subs: List<&2, I.Folder>
) -> List<&2, String>:
  match fs:
    case Nil{}:
      []
    case I.Folder{+name, d, attrs} <> t:
      moves = at_or_inside(delim, root, name) && Bool.not(I.has_attr(attrs, "\\NonExistent")) &&
        Maybe.is_some(&2, String, I.named(subs, name))
      List.filter.put(String, name, subscribed_tree(delim, root, t, subs), moves)

def change_plan(+g: Guard, subs: List<&2, I.Folder>, c: FolderChange) -> List<&2, I.Cmd>:
  match c:
    case FolderCreate{name}:
      Ops.plan_create(name)
    case FolderRename{+from, to}:
      Ops.plan_rename(from, to, subscribed_tree(guard_delim(g), from, guard_fs(g), subs))

def change_verb(c: FolderChange) -> String:
  match c:
    case FolderCreate{name}:
      "created"
    case FolderRename{from, to}:
      "renamed"

def change_result(c: FolderChange) -> List<&2, J.Json>:
  match c:
    case FolderCreate{name}:
      [J.kv("ok", J.bool(True{})), J.kv("folder", J.str(name))]
    case FolderRename{from, to}:
      [J.kv("ok", J.bool(True{})), J.kv("from", J.str(from)), J.kv("to", J.str(to))]

# Why updating the subscriptions failed: with `names_ok` every new name got
# subscribed, so only dropping the old names failed.
def subscription_failure(names_ok: Bool, reason: String) -> String:
  match names_ok:
    case True{}:
      "dropping its old subscriptions failed (" ++ reason ++
        "); the old names may still be listed as subscribed"
    case False{}:
      "updating its subscriptions failed (" ++ reason ++
        "); some clients may not show it until it is subscribed"

def subscription_kvs(
  all_ok: Bool,
  names_ok: Bool,
  c: FolderChange,
  reason: String
) -> List<&2, J.Json>:
  match all_ok:
    case True{}:
      [J.kv("subscribed", J.bool(True{}))]
    case False{}:
      [
        J.kv("subscribed", J.bool(False{})),
        J.kv("note", J.str("the folder was " ++ change_verb(c) ++ ", but " ++
          subscription_failure(names_ok, reason) ++ ". Do not retry"))
      ]

# The change went through; only the subscriptions may have failed, which a
# retry would not fix (the folder now exists, or the old name is gone).
def folder_done(names_ok: Bool, all_ok: Bool, +c: FolderChange, reason: String) -> Policy.Out:
  ok_obj(List.append(&2, J.Json, change_result(c), subscription_kvs(all_ok, names_ok, c, reason)))

# Whether the change (tag 2, after the CAPABILITY anchor) may have run
# unanswered: the session got past the anchor and the change got no answer,
# or the helper was lost. Anything earlier changed nothing.
def folder_unanswered(+p: Policy.Proc) -> Bool:
  +lines = proc_lines(p)
  Policy.helper_lost(p) || (ok_at(lines, 1) && String.is_empty(I.status(lines, 2)))

def folder_out.if(
  changed: Bool,
  p: Policy.Proc,
  +plan: List<&2, I.Cmd>,
  c: FolderChange,
  +reason: String
) -> Policy.Out:
  match changed:
    case True{}:
      +lines = proc_lines(p)
      +last = I.tag_count(plan)
      folder_done(ok_at(lines, (last - I.unsubscribe_count(plan) : U32)), ok_at(lines, last), c,
        reason)
    case False{}:
      Bool.pick(Policy.Out, folder_unanswered(p),
        Policy.Err{"the folder may have been " ++ change_verb(c) ++
          "; list the folders before retrying (" ++ reason ++ ")"},
        Policy.Err{reason})

# The plan is CAPABILITY, the change, then its subscriptions. A refused change
# or one that never started is a plain error; one that may have run
# unanswered tells the agent to look before retrying.
def folder_out(+p: Policy.Proc, plan: List<&2, I.Cmd>, c: FolderChange) -> Policy.Out:
  folder_out.if(ok_at(proc_lines(p), 2), p, plan, c, run_failure(imap_result(p)))

def folder_guarded.run(+plan: List<&2, I.Cmd>, c: FolderChange) -> IO(Policy.Out):
  do IO<Policy.Out>:
    p : Policy.Proc <- imap_proc(plan)
    return folder_out(p, plan, c)

def folder_guarded.if(
  problem: String,
  +plan: List<&2, I.Cmd>,
  c: FolderChange,
  dry: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      preview_or_run(dry, ImapPreview{plan}, folder_guarded.run(plan, c))

def folder_guarded(+g: Guard, subs: List<&2, I.Folder>, c: FolderChange,
  dry: Bool) -> IO(Policy.Out):
  +canonical = change_canonical(g, c)
  folder_guarded.if(change_problem(g, canonical), change_plan(g, subs, canonical), canonical,
    dry)

def folder_fs(f: Fs(), subs: List<&2, I.Folder>, c: FolderChange, dry: Bool) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m) ++ "; nothing was changed"})
    case Done{folders}:
      folder_guarded(guard_for(folders), subs, c, dry)

def folder_found(r: Run(), c: FolderChange, dry: Bool) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        folder_fs(f, I.subscribed(lines), c, dry)

def folder_change.if(problem: String, c: FolderChange, dry: Bool) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(invalid_argument(SCon{h, t}))
    case SNil{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_folder_scan())
        folder_found(r, c, dry)

def folder_change(+c: FolderChange, dry: Bool) -> IO(Policy.Out):
  folder_change.if(change_raw_problem(c), c, dry)

def t_create_folder(+args: J.Json) -> IO(Policy.Out):
  folder_change(FolderCreate{Policy.str_arg(args, "name", "")}, dry_arg(args))

def t_rename_folder(+args: J.Json) -> IO(Policy.Out):
  folder_change(FolderRename{Policy.str_arg(args, "from", ""), Policy.str_arg(args, "to", "")},
    dry_arg(args))

# Runs the label plan unless `problem` rules it out.
def label_fs.if(
  problem: String,
  plan: List<&2, I.Cmd>,
  folder: String,
  uids: List<&2, U32>,
  label: String,
  method: MoveMethod,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      move_plan(plan, folder, uids, label, method, uidv, dry, compact)

def label_fs(
  f: Fs(),
  +caps: List<&2, String>,
  +folder: String,
  +uids: List<&2, U32>,
  +label: String,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m) ++ "; nothing was changed"})
    case Done{folders}:
      +move = I.has_cap(caps, "MOVE")
      +uidplus = I.has_cap(caps, "UIDPLUS")
      label_fs.if(label_problem(guard_for(folders), label),
        Ops.plan_label(folder, uids, label, move, uidplus, uidv),
        folder, uids, label, MoveMethod{move, uidplus}, uidv, dry, compact)

def label_found.if(
  problem: String,
  +lines: List<&2, I.RLine>,
  folder: String,
  uids: List<&2, U32>,
  label: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.error(SCon{h, t}, Policy.StaleUidValidity{}))
    case SNil{}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        label_fs(f, I.caps(lines), folder, uids, label, uidv, dry, compact)

def label_found(
  r: Run(),
  folder: String,
  uids: List<&2, U32>,
  label: String,
  +uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      label_found.if(uidv_problem(lines, uidv), lines, folder, uids, label, uidv, dry, compact)

def label_uids.if(
  problem: String,
  +folder: String,
  uids: List<&2, U32>,
  label: String,
  uidv: U32,
  dry: Bool, compact: Bool
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(invalid_argument(SCon{h, t}))
    case SNil{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_preflight(folder))
        label_found(r, folder, uids, label, uidv, dry, compact)

def label_request(uidv: U32, folder: String, +label: String) -> String:
  Bool.pick(String, String.is_empty(label) || I.same_name(label, folder),
    "\"label\" must name a folder other than the one the messages are in",
    Bool.pick(String, U32.is_zero(uidv), uidv_missing(), ""))

def label_uids(u: Uids(), +folder: String, +label: String, +uidv: U32, dry: Bool, compact: Bool)
  -> IO(Policy.Out):
  match u:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{uids}:
      label_uids.if(label_request(uidv, folder, label), folder, uids, label, uidv, dry, compact)

def t_label(+args: J.Json) -> IO(Policy.Out):
  label_uids(change_uids_arg(args), folder_arg(args), Policy.str_arg(args, "label", ""), uidv_arg(args),
    dry_arg(args), uses_uid_set(args))

# Composing
# =========

# Attachments
# -----------

def basename(+path: String) -> String:
  Maybe.default(&2, String, List.last(&2, String, String.split(path, '/')), path)

# A file name ending and the content type it implies.
type Suffix is Data:
  Suffix{ending: String, ctype: String}

def suffix_types() -> List<&2, Suffix>:
  [
    Suffix{".pdf", "application/pdf"},
    Suffix{".txt", "text/plain"},
    Suffix{".md", "text/plain"},
    Suffix{".log", "text/plain"},
    Suffix{".csv", "text/csv"},
    Suffix{".html", "text/html"},
    Suffix{".htm", "text/html"},
    Suffix{".json", "application/json"},
    Suffix{".png", "image/png"},
    Suffix{".jpg", "image/jpeg"},
    Suffix{".jpeg", "image/jpeg"},
    Suffix{".gif", "image/gif"},
    Suffix{".zip", "application/zip"},
    Suffix{".eml", "message/rfc822"}
  ]

# The content type of the first of `ss` that the lower-case `name` ends with.
def suffix_type(ss: List<&2, Suffix>, +name: String) -> String:
  match ss:
    case Nil{}:
      "application/octet-stream"
    case Suffix{ending, ctype} <> t:
      Bool.pick(String, String.ends_with(name, ending), ctype, suffix_type(t, name))

def ext_type(name: String) -> String:
  suffix_type(suffix_types(), String.to_lower(name))

def max_attachment() -> U32:
  26214400

def pure_att(a: Attachment()) -> IO(Attachment()):
  IO.pure(Attachment(), a)

# mailbend-attach's own message.
def attach_msg(err: String) -> String:
  Policy.strip_prefix(Policy.helper_msg(err), "mailbend-attach: ")

def att_proc(p: Policy.Proc, name: String, ctype: String) -> Attachment():
  match p:
    case Policy.ProcOk{code, out, err}:
      match code:
        case 0:
          Done{M.Attach{name, ctype, out}}
        case 3:
          Fail{invalid_argument(attach_msg(err))}
        case _:
          Fail{Policy.Err{attach_msg(err)}}
    case _:
      Fail{Policy.Err{"cannot run mailbend-attach: " ++ Policy.proc_failure(p)}}

# `budget` is what is left of the 25 MB all attachments may take together;
# the reader refuses a file larger than that before reading it.
def att_read(
  helper: String,
  dir: String,
  path: String,
  name: String,
  ctype: String,
  budget: U32
) -> IO(Attachment()):
  do IO<Attachment()>:
    p : Policy.Proc <-
      Helper.run(helper, "mailbend-attach",
        ["--file-refusal-status", dir, path, U32.show(budget)], "", 60000000, 60000)
    return att_proc(p, name, ctype)

def att_at(
  helper: String,
  dir: String,
  path: String,
  name: String,
  ctype: String,
  budget: U32
) -> IO(Attachment()):
  match helper:
    case SCon{'/', t}:
      att_read(helper, dir, path, name, ctype, budget)
    case _:
      pure_att(Fail{Policy.Err{helper_refusal("MAILBEND_ATTACH_HELPER", "mailbend-attach")}})

# Attachments come only from MAILBEND_ATTACH_DIR and are off without it: an
# agent tricked by a message must not mail out files such as
# /proc/self/environ (which holds the app password) or ~/.ssh keys. They are
# read by mailbend-attach, a separate program that holds no credentials: it
# opens the file beneath that directory with no symlinks allowed and checks
# the opened descriptor itself, so a path swapped mid-way cannot redirect
# the read.
def att_dir(
  dir: String,
  path: String,
  name: String,
  ctype: String,
  budget: U32
) -> IO(Attachment()):
  match dir:
    case SNil{}:
      pure_att(Fail{Policy.Err{
        "attachments are disabled: set MAILBEND_ATTACH_DIR to the directory whose files " ++
          "may be attached"}})
    case SCon{h, t}:
      do IO<Attachment()>:
        helper : String <- env_or("MAILBEND_ATTACH_HELPER", "")
        att_at(helper, dir, path, name, ctype, budget)

def att_path(
  missing: Bool,
  path: String,
  name: String,
  ctype: String,
  budget: U32
) -> IO(Attachment()):
  match missing:
    case True{}:
      pure_att(Fail{invalid_argument("each attachment needs a \"path\"")})
    case False{}:
      do IO<Attachment()>:
        dir : String <- env_or("MAILBEND_ATTACH_DIR", "")
        att_dir(dir, path, name, ctype, budget)

def att_one(+a: J.Json, budget: U32) -> IO(Attachment()):
  +path = Policy.str_arg(a, "path", "")
  +name = Policy.str_arg(a, "filename", basename(path))
  att_path(String.is_empty(path), path, name, Policy.str_arg(a, "content_type", ext_type(name)),
    budget)

def max_attachments() -> U32:
  32

def att_size(a: Attachment()) -> U32:
  match a:
    case Done{M.Attach{n, c, data}}:
      C.byte_len(data)
    case Fail{m}:
      0

def att_ok(a: Attachment()) -> Bool:
  Result.is_done(&2, &2, Policy.Out, M.Attach, a)

def att_gated(too_many: Bool, spent: Bool, a: J.Json, budget: U32) -> IO(Attachment()):
  match too_many:
    case True{}:
      pure_att(Fail{invalid_argument("at most 32 attachments")})
    case False{}:
      match spent:
        case True{}:
          pure_att(Fail{
            invalid_argument("attachments (with a forwarded original) may total at most 25 MB")})
        case False{}:
          att_one(a, budget)

# Reads the next attachment only while everything before it was read, the
# 25 MB total budget is not spent and there are at most 32; once one fails
# the rest are never read (a placeholder keeps the first error first).
def att_gate(go: Bool, n: U32, a: J.Json, +budget: U32) -> IO(Attachment()):
  match go:
    case False{}:
      pure_att(Fail{Policy.Err{"not read"}})
    case True{}:
      att_gated(U32.is_ge(n, max_attachments()), U32.is_zero(budget), a, budget)

def atts_read_within.go(
  xs: List<&2, J.Json>,
  +go: Bool,
  +n: U32,
  +budget: U32
) -> IO(List<&2, Attachment()>):
  match xs:
    case Nil{}:
      IO.pure(List<&2, Attachment()>, [])
    case a <> t:
      do IO<List<&2, Attachment()>>:
        +o : Attachment() <- att_gate(go, n, a, budget)
        rest : List<&2, Attachment()> <-
          atts_read_within.go(t, go && att_ok(o), (n + 1 : U32), (budget - att_size(o) : U32))
        return o <> rest

def atts_read_within(xs: List<&2, J.Json>, budget: U32) -> IO(List<&2, Attachment()>):
  atts_read_within.go(xs, True{}, 0, budget)

def atts_read(xs: List<&2, J.Json>) -> IO(List<&2, Attachment()>):
  atts_read_within(xs, max_attachment())

def atts_cons(a: M.Attach, rest: Attachments()) -> Attachments():
  match rest:
    case Done{xs}:
      Done{a <> xs}
    case Fail{m}:
      Fail{m}

def atts_collect(rs: List<&2, Attachment()>) -> Attachments():
  match rs:
    case Nil{}:
      Done{[]}
    case Fail{m} <> t:
      Fail{m}
    case Done{a} <> t:
      atts_cons(a, atts_collect(t))

# Stamps and drafts
# -----------------

# A date and a unique token (for Message-ID and the MIME boundary).
type Stamp is Data:
  Stamp{date: String, token: String}

# What the tools want composed; Bcc goes only into the SMTP envelope. With
# `draft` the message is saved instead of sent; with `dry` that is only shown.
# `about` is what the message answers, and `jev` whether TypeSafe checks a
# send.
type Want is Data:
  Want{
    to: List<&2, String>,
    cc: List<&2, String>,
    bcc: List<&2, String>,
    subject: String,
    text: String,
    irt: String,
    refs: String,
    atts: List<&2, M.Attach>,
    draft: Bool,
    dry: Bool,
    about: Jev.Context,
    jev: Jev.Switch,
    quote: Maybe<&2, Secrets.Quote>
  }

def secs_of.number(n: Maybe<&2, U32>, raw: String) -> U32:
  match n:
    case Some{+v}:
      Bool.pick(U32, U32.is_gt(v, 0) && String.eq(raw, U32.show(v)), v, 0)
    case None{}:
      0

def secs_of(p: Policy.Proc) -> U32:
  match p:
    case Policy.ProcOk{code, out, err}:
      +raw = String.trim(out)
      Bool.pick(U32, U32.is_eq(code, 0), secs_of.number(U32.read(raw), raw), 0)
    case _:
      0

def clock_checked(+secs: U32) -> Result<&2, &2, String, U32>:
  Bool.pick(Result<&2, &2, String, U32>, U32.is_eq(secs, 0),
    Fail{"system clock is unavailable or invalid"}, Done{secs})

def rand_of(r: Result<&1, &1, U32 & String, U32>) -> Result<&2, &2, String, U32>:
  match r:
    case Done{n}:
      Done{n}
    case Fail{e}:
      Fail{"cannot compose message: random identifier generation failed"}

def stamp_of(+secs: U32, a: U32, b: U32) -> Stamp:
  Stamp{M.rfc5322_date(secs), C.hex8(secs) ++ "." ++ C.hex8(a) ++ C.hex8(b)}

def stamp_checked(
  secs: U32,
  a: Result<&1, &1, U32 & String, U32>,
  b: Result<&1, &1, U32 & String, U32>
) -> Result<&2, &2, String, Stamp>:
  do Result<&2, &2, String, Stamp>:
    now : U32 <- clock_checked(secs)
    x : U32 <- rand_of(a)
    y : U32 <- rand_of(b)
    return stamp_of(now, x, y)

def now_seconds.put(r: Result<&1, &1, U32 & String, U32 & (String & String)>, next: IO(U32))
  -> IO(U32):
  match r:
    case Fail{(2, _)}:
      next
    case Fail{(20, _)}:
      next
    case _:
      IO.pure(U32, secs_of(Policy.proc_of(r)))

def now_seconds.from(paths: List<&2, String>) -> IO(U32):
  match paths:
    case Nil{}:
      IO.pure(U32, 0)
    case path <> rest:
      do IO<U32>:
        r : Result<&1, &1, U32 & String, U32 & (String & String)> <-
          Process.run(path, ["+%s"], "", 64, 5000)
        now_seconds.put(r, now_seconds.from(rest))

# A missing executable can use another system path. A failed clock read
# must still be refused rather than masked by another process.
def now_seconds() -> IO(U32):
  now_seconds.from(["/bin/date", "/usr/bin/date", "/run/current-system/sw/bin/date"])

type AgePage is Data:
  AgePage{
    cursor: SC.Cursor,
    folder: String,
    keys: List<&2, I.Key>,
    limit: U32,
    binding: String,
    senders: Bool
  }

type AgeReply is Data:
  AgeFinished{reply: Run()}
  AgeChanged{within: Bool}
  AgeClockUnavailable{}

def search_age.changed(caps: Maybe<&2, List<&2, String>>, expected: Bool, r: Run())
  -> AgeReply:
  match caps:
    case Some{cs}:
      +within = I.has_cap(cs, "WITHIN")
      Bool.pick(AgeReply, Bool.xor(within, expected), AgeChanged{within}, AgeFinished{r})
    case None{}:
      AgeFinished{r}

def search_age.reply(p: Policy.Proc, expected: Bool) -> AgeReply:
  match p:
    case Policy.ProcOk{5, out, err}:
      # Only complete CAPABILITY evidence of the opposite mode permits a retry.
      +lines = I.frame(out)
      search_age.changed(FolderStatus.caps(lines), expected, imap_code(5, lines, err))
    case _:
      AgeFinished{imap_result(p)}

def search_age.issue(+within: Bool, cursor: SC.Cursor, folder: String, keys: List<&2, I.Key>)
  -> IO(AgeReply):
  do IO<AgeReply>:
    p : Policy.Proc <- imap_proc(Ops.plan_search_within(folder, keys, cursor, within))
    return search_age.reply(p, within)

def search_age.fallback(now: U32, page: AgePage) -> IO(AgeReply):
  match now page:
    case 0 _:
      IO.pure(AgeReply, AgeClockUnavailable{})
    case _ AgePage{cursor, folder, keys, _, _, _}:
      search_age.issue(False{}, cursor, folder, Query.fallback_keys(keys, now))

def search_age.attempt(within: Bool, page: AgePage) -> IO(AgeReply):
  match within page:
    case True{} AgePage{cursor, folder, keys, _, _, _}:
      search_age.issue(True{}, cursor, folder, keys)
    case False{} _:
      do IO<AgeReply>:
        now : U32 <- now_seconds()
        search_age.fallback(now, page)

def search_age.finish(reply: AgeReply, page: AgePage) -> IO(Shown):
  match reply page:
    case AgeClockUnavailable{} _:
      pure_shown(Policy.Err{"cannot read the clock for a relative search"})
    case AgeChanged{_} _:
      pure_shown(Policy.Err{"the server changed its WITHIN capability twice; retry the search"})
    case AgeFinished{r} AgePage{cursor, folder, _, limit, binding, senders}:
      search_found(senders, r, folder, limit, cursor, binding)

def search_age.retry(reply: AgeReply, +page: AgePage) -> IO(Shown):
  match reply:
    case AgeChanged{within}:
      do IO<Shown>:
        next : AgeReply <- search_age.attempt(within, page)
        search_age.finish(next, page)
    case _:
      search_age.finish(reply, page)

def search_age.run(within: Bool, +page: AgePage) -> IO(Shown):
  do IO<Shown>:
    reply : AgeReply <- search_age.attempt(within, page)
    search_age.retry(reply, page)

def search_age.caps(caps: Maybe<&2, List<&2, String>>, page: AgePage) -> IO(Shown):
  match caps:
    case Some{cs}:
      search_age.run(I.has_cap(cs, "WITHIN"), page)
    case None{}:
      pure_shown(Policy.Err{"relative search requires a valid CAPABILITY response after login"})

def search_age.probed(r: Run(), page: AgePage) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{lines}:
      search_age.caps(FolderStatus.caps(lines), page)

def search_dispatch(senders: Bool, relative: Bool, c: SC.ResultCursor(), folder: String,
  keys: List<&2, I.Key>, limit: U32, binding: String) -> IO(Shown):
  match relative c:
    case _ Fail{m}:
      pure_shown(invalid_argument(m))
    case False{} Done{cursor}:
      search_run(senders, cursor, folder, keys, limit, binding)
    case True{} Done{cursor}:
      do IO<Shown>:
        probe : Run() <- imap_run(Ops.plan_search_capabilities())
        search_age.probed(probe, AgePage{cursor, folder, keys, limit, binding, senders})

def search_keys(senders: Bool, ks: Keys(), args: J.Json, +folder: String, limit: U32) -> IO(Shown):
  match ks:
    case Fail{m}:
      pure_shown(invalid_argument(m))
    case Done{+keys}:
      +binding = SC.binding(folder, I.search_args(keys))
      search_dispatch(senders, List.any(~&2, ~I.Key, ~Query.relative, keys),
        SC.read(J.get(args, "cursor"), binding), folder, keys, limit, binding)

def t_search(senders: Bool, +args: J.Json) -> IO(Shown):
  search_keys(senders, search_criteria(args), args, folder_arg(args),
    clamp(u32_arg(args, "limit", 20), 1, 200))

def search_uids.out(complete: Bool, uidv: Maybe<&2, U32>, found: Maybe<&2, SearchUids.Matches>,
  folder: String) -> Policy.Out:
  match complete uidv found:
    case True{} Some{v} Some{SearchUids.Matches{count, set}}:
      ok_obj([J.kv("folder", J.str(folder)), J.kv("uidvalidity", J.num(v)),
        J.kv("count", J.num(count)), J.kv("uid_set", J.str(set))])
    case _ _ _:
      Policy.Err{"UID search did not return complete matches and a valid UIDVALIDITY"}

def search_uids.result(r: Run(), folder: String, esearch: Bool) -> Policy.Out:
  match r:
    case Fail{m}:
      Policy.CodedErr{m}
    case Done{+lines}:
      search_uids.out(ok_at(lines, 2) && SearchUids.complete(lines, 3),
        SearchUids.uidvalidity(lines, 2, 3),
        SearchUids.read(esearch, I.replies(lines, 3), 3), folder)

def search_uids.run(+folder: String, keys: List<&2, I.Key>, +esearch: Bool,
  within: Maybe<&2, Bool>) -> IO(Policy.Out):
  do IO<Policy.Out>:
    r : Run() <- imap_run(Ops.plan_search_uids(folder, keys, esearch, within))
    return search_uids.result(r, folder, esearch)

def search_uids.fallback(now: U32, folder: String, keys: List<&2, I.Key>, esearch: Bool)
  -> IO(Policy.Out):
  match now:
    case 0:
      pure_out(Policy.Err{"cannot read the clock for a relative search"})
    case _:
      search_uids.run(folder, Query.fallback_keys(keys, now), esearch, Some{False{}})

def search_uids.choose(relative: Bool, within: Bool, folder: String, keys: List<&2, I.Key>,
  esearch: Bool) -> IO(Policy.Out):
  match relative within:
    case False{} _:
      search_uids.run(folder, keys, esearch, None{})
    case True{} True{}:
      search_uids.run(folder, keys, esearch, Some{True{}})
    case True{} False{}:
      do IO<Policy.Out>:
        now : U32 <- now_seconds()
        search_uids.fallback(now, folder, keys, esearch)

def search_uids.caps(caps: Maybe<&2, List<&2, String>>, folder: String,
  +keys: List<&2, I.Key>) -> IO(Policy.Out):
  match caps:
    case Some{+cs}:
      search_uids.choose(List.any(~&2, ~I.Key, ~Query.relative, keys), I.has_cap(cs, "WITHIN"),
        folder, keys, I.has_cap(cs, "ESEARCH"))
    case None{}:
      pure_out(Policy.Err{"UID search requires a valid CAPABILITY response after login"})

def search_uids.probed(r: Run(), folder: String, keys: List<&2, I.Key>) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{lines}:
      search_uids.caps(FolderStatus.caps(lines), folder, keys)

def search_uids.keys(ks: Keys(), folder: String) -> IO(Policy.Out):
  match ks:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{keys}:
      do IO<Policy.Out>:
        probe : Run() <- imap_run(Ops.plan_search_capabilities())
        search_uids.probed(probe, folder, keys)

def t_search_uids(paged: Bool, +args: J.Json) -> IO(Policy.Out):
  match paged:
    case True{}:
      pure_out(invalid_argument("projection=uids cannot be combined with cursor or limit"))
    case False{}:
      search_uids.keys(search_criteria(args), folder_arg(args))

# Awaiting replies
# ----------------

type AwaitRead is Data:
  AwaitRead{found: List<&2, Found>, complete: Bool, reason: String}

def await_evidence(c: I.Cmd, +lines: List<&2, I.RLine>, +n: U32) -> Bool:
  match c:
    case I.CSearch{keys}:
      ok_at(lines, n) && Maybe.is_some(&2, List<&2, U32>, Await.search(I.replies(lines, n)))
    case I.CExamine{f}:
      ok_at(lines, n) &&
        Maybe.is_some(&2, U32, positive(I.ok_code(I.replies(lines, n), "UIDVALIDITY")))
    case I.CExpect{line}:
      True{}
    case _:
      ok_at(lines, n)

def await_evidence.all(cs: List<&2, I.Cmd>, +lines: List<&2, I.RLine>, +tag: U32) -> Bool:
  match cs:
    case Nil{}:
      True{}
    case +c <> t:
      await_evidence(c, lines, tag) && await_evidence.all(t, lines, I.next_tag(c, tag))

def await_found.step(c: I.Cmd, rs: List<&2, I.RLine>, acc: List<&2, Found>)
  -> List<&2, Found>:
  match c acc:
    case I.CSearch{_} Found{f, v, us, ms} <> t:
      found = Maybe.default(&2, List<&2, U32>, Await.search(rs), [])
      Found{f, v, Await.append(us, found), ms} <> t
    case _ _:
      thread_found.step(c, rs, acc)

def await_found.go(cs: List<&2, I.Cmd>, +lines: List<&2, I.RLine>, +tag: U32,
  acc: List<&2, Found>) -> List<&2, Found>:
  match cs:
    case Nil{}:
      List.reverse(&2, Found, acc)
    case +c <> t:
      await_found.go(t, lines, I.next_tag(c, tag),
        await_found.step(c, I.replies(lines, tag), acc))

def await_session.if(valid: Bool, r: Run(), plan: List<&2, I.Cmd>, before: List<&2, Found>)
  -> Result<&2, &2, Policy.ToolError, List<&2, Found>>:
  match valid:
    case False{}:
      Fail{Policy.error_detail("incomplete SEARCH or mailbox identity evidence", Policy.Unclassified{})}
    case True{}:
      match r:
        case Fail{m}:
          Fail{m}
        case Done{lines}:
          +fs = await_found.go(plan, lines, 1, [])
          session_found.if(any_uidv_moved(fs, before), fs)

def await_session(r: Run(), +plan: List<&2, I.Cmd>, before: List<&2, Found>)
  -> Result<&2, &2, Policy.ToolError, List<&2, Found>>:
  match r:
    case Fail{m}:
      Fail{m}
    case Done{+lines}:
      await_session.if(await_evidence.all(plan, lines, 1), Done{lines}, plan, before)

def await_raw(plan: List<&2, I.Cmd>) -> IO(Run()):
  do IO<Run()>:
    p : Policy.Proc <- imap_proc.with(plan, Some{ImapTransport.Budget{262144, 30000}})
    return imap_result(p)

def await_run(p: Result<&2, &2, String, List<&2, I.Cmd>>, before: List<&2, Found>)
  -> IO(Result<&2, &2, Policy.ToolError, List<&2, Found>>):
  match p:
    case Fail{m}:
      IO.pure(Result<&2, &2, Policy.ToolError, List<&2, Found>>, Fail{Policy.error_detail(m, Policy.Unclassified{})})
    case Done{+plan}:
      do IO<Result<&2, &2, Policy.ToolError, List<&2, Found>>>:
        r : Run() <- await_raw(plan)
        return await_session(r, plan, before)

def await_wants(fs: List<&2, Found>, +cap: Nat) -> List<&2, Ops.FolderUids>:
  match fs:
    case Nil{}:
      []
    case Found{f, v, us, ms} <> t:
      thread_wants.put(f, List.take(&2, U32, Await.smallest(us), cap), await_wants(t, cap))

def await_count(fs: List<&2, Found>) -> Nat:
  match fs:
    case Nil{}:
      0n
    case Found{f, v, us, ms} <> t:
      (List.length(&2, U32, Await.smallest(us)) + await_count(t) : Nat)

def await_fetch_complete(wants: List<&2, Ops.FolderUids>, +nodes: List<&2, T.Node>) -> Bool:
  match wants:
    case Nil{}:
      True{}
    case Ops.FolderUids{f, us} <> t:
      Nat.is_eq(List.length(&2, U32, unseen(us, kept_uids(nodes, f))), 0n) &&
        await_fetch_complete(t, nodes)

def await_wanted_count(wants: List<&2, Ops.FolderUids>) -> Nat:
  match wants:
    case Nil{}:
      0n
    case Ops.FolderUids{f, us} <> t:
      (List.length(&2, U32, us) + await_wanted_count(t) : Nat)

def await_fetched(
  r: Result<&2, &2, Policy.ToolError, List<&2, Found>>,
  +wants: List<&2, Ops.FolderUids>, count: Nat
) -> AwaitRead:
  match r:
    case Fail{m}:
      AwaitRead{[], False{}, Policy.error_message(m)}
    case Done{+fs}:
      +complete = Nat.is_eq(await_wanted_count(wants), count) &&
        await_fetch_complete(wants, found_nodes(fs))
      AwaitRead{fs, complete, Bool.pick(String, complete, "", "header cap or missing FETCH data")}

def await_fetch(+fs: List<&2, Found>, wants: List<&2, Ops.FolderUids>) -> IO(AwaitRead):
  match wants:
    case Nil{}:
      IO.pure(AwaitRead, AwaitRead{fs, True{}, ""})
    case +h <> +t:
      do IO<AwaitRead>:
        r : Result<&2, &2, Policy.ToolError, List<&2, Found>> <- await_run(
          thread_plan(True{}, Ops.plan_thread_headers(h <> t), fs), fs)
        return await_fetched(r, h <> t, await_count(fs))

def await_searched(r: Result<&2, &2, Policy.ToolError, List<&2, Found>>, cap: Nat) -> IO(AwaitRead):
  match r:
    case Fail{m}:
      IO.pure(AwaitRead, AwaitRead{[], False{}, Policy.error_message(m)})
    case Done{+fs}:
      await_fetch(fs, await_wants(fs, cap))

def await_read(plan: List<&2, I.Cmd>, cap: Nat) -> IO(AwaitRead):
  do IO<AwaitRead>:
    r : Result<&2, &2, Policy.ToolError, List<&2, Found>> <- await_run(Done{plan}, [])
    await_searched(r, cap)

def await_item(+n: T.Node, status: Await.Status, +now: U32) -> J.Json:
  T.Node{folder, uidv, I.Msg{uid, flags, date, size, headers, body, st}, +time,
    id, parents, refs} = n
  +hs = M.headers(headers)
  J.obj([
    J.kv("status", J.str(Await.status_name(status))),
    J.kv("age_days", Bool.pick(J.Json, Await.date_valid(n) && U32.is_le(time, now),
      J.num(((now - time) / 86400 : U32)), J.JNull{})),
    J.kv("to", hdr_value(hs, "to", "to")),
    J.kv("cc", hdr_value(hs, "cc", "cc")),
    J.kv("subject", J.str(hdr_text(hs, "subject"))),
    J.kv("anchor", J.obj([
      J.kv("folder", J.str(folder)), J.kv("uidvalidity", maybe_num(uidv)),
      J.kv("uid", J.num(uid)), J.kv("message_id", parent_json(id))
    ]))
  ])

def await_items(ns: List<&2, T.Node>, +replies: List<&2, T.Node>, +complete: Bool, +now: U32)
  -> List<&2, J.Json>:
  match ns:
    case Nil{}:
      []
    case +n <> t:
      await_item(n, Await.classify(n, replies, complete, now), now) <>
        await_items(t, replies, complete, now)

def await_bounded.if(over: Bool, j: J.Json, folders: List<&2, String>,
  archive: Bool, now: U32) -> Policy.Out:
  match over:
    case False{}:
      Policy.Ok{j}
    case True{}:
      ok_obj([
        J.kv("complete", J.bool(False{})), J.kv("reason", J.str("result exceeds 256 KiB")),
        J.kv("searched", J.strs(folders)), J.kv("archive_resolved", J.bool(archive)),
        J.kv("as_of", J.num(now)), J.kv("messages", J.arr([]))
      ])

def await_bounded(out: Policy.Out, folders: List<&2, String>, archive: Bool, now: U32)
  -> Policy.Out:
  match out:
    case Policy.Ok{+j}:
      await_bounded.if(U32.is_gt(C.utf8_len(J.show(j)), 262144), j, folders, archive, now)
    case _:
      out

def await_out(
  sent: AwaitRead, replies: AwaitRead, folders: List<&2, String>,
  archive: Maybe<&2, String>, +now: U32, min_age: U32, filters: Await.Filters
) -> Policy.Out:
  AwaitRead{sf, +sc, sr} = sent
  AwaitRead{+rf, rc, rr} = replies
  +ns = List.sort(~T.Node, ~(a => b => T.no_later(a, b)),
    Await.candidates(found_nodes(sf), now, min_age, filters))
  +reply_complete = rc && Await.valid_dates(found_nodes(rf), now)
  +complete = sc && reply_complete && Await.valid_candidates(ns)
  ok_obj([
    J.kv("complete", J.bool(complete)),
    J.kv("reason", J.str(Bool.pick(String, complete, "",
      "incomplete candidate or reply evidence; " ++ sr ++ rr))),
    J.kv("searched", J.strs(folders)),
    J.kv("archive_resolved", J.bool(Maybe.is_some(&2, String, archive))),
    J.kv("as_of", J.num(now)),
    J.kv("messages", J.arr(await_items(ns, found_nodes(rf), reply_complete, now)))
  ])

def await_replies(+sent: AwaitRead, +folders: List<&2, String>, +archive: Maybe<&2, String>,
  +now: U32, +min_age: U32, +filters: Await.Filters, mask: Bool) -> IO(Policy.Out):
  AwaitRead{sf, sc, sr} = sent
  keys = Await.batches(Await.ids(Await.candidates(found_nodes(sf), now, min_age, filters)))
  do IO<Policy.Out>:
    replies : AwaitRead <- await_read(Ops.plan_thread_search(folders, keys), 100n)
    return await_bounded(OtpOut.finish(await_out(sent, replies, folders, archive, now, min_age, filters), mask,
      OtpRead.empty()),
      folders, Maybe.is_some(&2, String, archive), now)

def await_folders(f: Fs(), since: String, now: U32, min_age: U32, limit: U32,
  filters: Await.Filters, mask: Bool) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m)})
    case Done{Policy.Folders{all, drafts, trash, None{}, junk, archive}}:
      pure_out(Policy.Err{"Sent folder is unresolved"})
    case Done{Policy.Folders{all, drafts, trash, Some{sent}, junk, +archive}}:
      do IO<Policy.Out>:
        r : AwaitRead <- await_read(Ops.plan_awaiting_sent(sent, since), U32.to_nat(limit))
        await_replies(r, thread_folders.put(["INBOX"], archive), archive, now, min_age, filters, mask)

def await_roles(ask: Bool, fs: List<&2, I.Folder>) -> IO(Fs()):
  match ask:
    case False{}:
      folders_overrides(fs)
    case True{}:
      do IO<Fs()>:
        r : Run() <- await_raw(Ops.plan_roles())
        roles_of(r, fs)

def await_probe(r: Run(), since: String, now: U32, min_age: U32, limit: U32,
  filters: Await.Filters, mask: Bool) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      do IO<Policy.Out>:
        fs : Fs() <- await_roles(I.has_cap(I.caps(lines), "SPECIAL-USE"),
          merge_folders(I.folders(lines), []))
        await_folders(fs, since, now, min_age, limit, filters, mask)

def await_problem() -> String:
  "invalid awaiting-reply bounds or clock: " ++
    "window 1..3650, age 0..window, limit 1..50; exclusions must be Boolean"

def await_start(valid: Bool, clock_ok: Bool, since: String, now: U32, min_age: U32, limit: U32,
  filters: Await.Filters, mask: Bool) -> IO(Policy.Out):
  match valid clock_ok:
    case False{} _:
      pure_out(invalid_argument(await_problem()))
    case True{} False{}:
      pure_out(Policy.Err{await_problem()})
    case True{} True{}:
      do IO<Policy.Out>:
        r : Run() <- await_raw(Ops.plan_probe())
        await_probe(r, since, now, min_age, limit, filters, mask)

def await_arg_valid(v: Maybe<&2, J.Json>) -> Bool:
  match v:
    case None{}:
      True{}
    case Some{J.JNum{+raw}}:
      Await.digits(raw) && Bool.not(String.is_empty(raw)) &&
        Maybe.is_some(&2, U32, U32.read(raw))
    case _:
      False{}

def await_bool_valid(v: Maybe<&2, J.Json>) -> Bool:
  match v:
    case None{}:
      True{}
    case Some{J.JBool{b}}:
      True{}
    case _:
      False{}

def t_awaiting(+args: J.Json, mask: Bool) -> IO(Policy.Out):
  +window = u32_arg(args, "window_days", 30)
  +age = u32_arg(args, "min_age_days", 3)
  +limit = u32_arg(args, "limit", 50)
  filters : Await.Filters = Await.Filters{Policy.bool_arg(args, "exclude_lists", False{}),
    Policy.bool_arg(args, "exclude_automated", False{})}
  do IO<Policy.Out>:
    +now : U32 <- now_seconds()
    since : String = Maybe.default(&2, String,
      I.imap_date(M.iso_date((now - window * 86400 : U32))), "")
    await_start(await_bool_valid(J.get(args, "exclude_lists")) &&
      await_bool_valid(J.get(args, "exclude_automated")) &&
      await_arg_valid(J.get(args, "window_days")) &&
      await_arg_valid(J.get(args, "min_age_days")) && await_arg_valid(J.get(args, "limit")) &&
      U32.is_ge(window, 1) && U32.is_le(window, 3650) && U32.is_le(age, window) &&
      U32.is_ge(limit, 1) && U32.is_le(limit, 50), U32.is_ge(now, (window * 86400 : U32)),
      since, now, age, limit, filters, mask)

# Live stored-header contacts
# ---------------------------

type ContactScan is Data:
  ContactScan{folder: String, uidv: Maybe<&2, U32>, contacts: List<&2, Contacts.Contact>,
    sampled: U32, complete: Bool, failure: Maybe<&2, Policy.ToolError>}

def contacts_failed(folder: String, reason: Policy.ToolError) -> ContactScan:
  ContactScan{folder, None{}, [], 0, False{}, Some{reason}}

def contacts_observed(o: Contacts.Observed, folder: String, uidv: U32, sampled: U32)
  -> ContactScan:
  Contacts.Observed{+cs, parsed} = o
  +bounded = parsed && Nat.is_le(List.length(&2, Contacts.Contact, cs), 500n)
  ContactScan{folder, Some{uidv}, cs, sampled, bounded,
    Bool.pick(Maybe<&2, Policy.ToolError>, bounded, None{},
      Some{Policy.error_detail("sample/aggregation cap, missing FETCH or unsupported header/date evidence",
        Policy.Unclassified{})})}

def contacts_header_bytes(short: Bool, hs: String) -> Bool:
  match short:
    case False{}:
      False{}
    case True{}:
      U32.is_le(C.utf8_len(hs), 4096)

def contacts_raw_small(m: I.Msg) -> Bool:
  I.Msg{u, flags, +date, size, +hs, body, st} = m
  contacts_header_bytes(Nat.is_le(String.length(String.take(hs, 4097n)), 4096n), hs) &&
    Nat.is_le(String.length(String.take(date, 65n)), 64n)

def contacts_node.if(valid: Bool, f: String, v: Maybe<&2, U32>, m: I.Msg,
  rest: List<&2, T.Node>) -> List<&2, T.Node>:
  match valid:
    case False{}:
      rest
    case True{}:
      T.node(f, v, m) <> rest

def contacts_nodes(ms: List<&2, I.Msg>, +f: String, +v: Maybe<&2, U32>) -> List<&2, T.Node>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      contacts_node.if(contacts_raw_small(m), f, v, m, contacts_nodes(t, f, v))

def contacts_found_nodes(fs: List<&2, Found>) -> List<&2, T.Node>:
  match fs:
    case Nil{}:
      []
    case Found{f, v, us, ms} <> t:
      List.append(&2, T.Node, contacts_nodes(ms, f, v), contacts_found_nodes(t))

def contacts_fetched(r: Result<&2, &2, Policy.ToolError, List<&2, Found>>, +folder: String,
  +uids: List<&2, U32>, uidv: U32, total: Nat, sent: Bool, query: String, now: U32)
  -> ContactScan:
  match r:
    case Fail{m}:
      contacts_failed(folder, m)
    case Done{+fs}:
      +nodes = contacts_found_nodes(fs)
      +complete = Nat.is_eq(List.length(&2, U32, uids), total) &&
        await_fetch_complete([Ops.FolderUids{folder, uids}], nodes)
      contacts_observed(Contacts.observe(nodes, sent, query, now, Contacts.Observed{[], complete}),
        folder, uidv, U32.from_nat(List.length(&2, T.Node, nodes)))

def contacts_selected(uids: List<&2, U32>, +f: String, +v: U32, fs: List<&2, Found>,
  total: Nat, sent: Bool, query: String, now: U32) -> IO(ContactScan):
  match uids:
    case Nil{}:
      IO.pure(ContactScan, ContactScan{f, Some{v}, [], 0, True{}, None{}})
    case +h <> +t:
      do IO<ContactScan>:
        fetched : Result<&2, &2, Policy.ToolError, List<&2, Found>> <- await_run(
          Done{Ops.plan_contacts_headers(f, h <> t, v)}, fs)
        return contacts_fetched(fetched, f, h <> t, v, total, sent, query, now)

def contacts_searched(r: Result<&2, &2, Policy.ToolError, List<&2, Found>>, folder: String,
  limit: U32, sent: Bool, query: String, now: U32) -> IO(ContactScan):
  match r:
    case Done{Found{+f, Some{+v}, +us, +ms} <> Nil{}}:
      +selected = Contacts.largest(us)
      contacts_selected(List.take(&2, U32, selected, U32.to_nat(limit)), f, v,
        [Found{f, Some{v}, us, ms}], List.length(&2, U32, selected), sent, query, now)
    case Done{_}:
      IO.pure(ContactScan, contacts_failed(folder, Policy.error_detail("missing folder identity", Policy.Unclassified{})))
    case Fail{m}:
      IO.pure(ContactScan, contacts_failed(folder, m))

def contacts_scan(+folder: String, since: String, limit: U32, sent: Bool,
  query: String, now: U32) -> IO(ContactScan):
  do IO<ContactScan>:
    r : Result<&2, &2, Policy.ToolError, List<&2, Found>> <- await_run(
      Done{Ops.plan_contacts_search(folder, since)}, [])
    contacts_searched(r, folder, limit, sent, query, now)

def contacts_candidates.parsed(us: Maybe<&2, List<&2, U32>>, +folder: String,
  uidv: U32, now: U32) -> IO(ContactScan):
  match us:
    case None{}:
      IO.pure(ContactScan, ContactScan{folder, Some{uidv}, [], 0, False{},
        Some{Policy.error_detail("candidate SEARCH exceeds the cap or is incomplete", Policy.Unclassified{})}})
    case Some{xs}:
      contacts_searched(Done{[Found{folder, Some{uidv}, xs, []}]}, folder, 100, True{}, "", now)

def contacts_candidates.identity(valid: Bool, uidv: Maybe<&2, U32>,
  lines: List<&2, I.RLine>, folder: String, now: U32) -> IO(ContactScan):
  match valid uidv:
    case True{} Some{v}:
      contacts_candidates.parsed(Await.search(I.replies(lines, 2)), folder, v, now)
    case _ _:
      IO.pure(ContactScan, contacts_failed(folder, Policy.error_detail("candidate SEARCH or mailbox identity failed", Policy.Unclassified{})))

def contacts_candidates.reply(r: Run(), folder: String, now: U32) -> IO(ContactScan):
  match r:
    case Fail{m}:
      IO.pure(ContactScan, contacts_failed(folder, m))
    case Done{+lines}:
      contacts_candidates.identity(ok_at(lines, 1) && ok_at(lines, 2),
        positive(I.ok_code(I.replies(lines, 1), "UIDVALIDITY")), lines, folder, now)

def contacts_candidates.tag_count(lines: List<&2, I.RLine>, +prefix: String, count: U32)
  -> U32:
  match lines:
    case Nil{}:
      count
    case I.RLine{text, lits} <> rest:
      contacts_candidates.tag_count(rest, prefix, U32.min(2,
        (count + Bool.pick(U32, String.starts_with(text, prefix), 1, 0) : U32)))

def contacts_candidates.no_identity(valid: Bool, lines: List<&2, I.RLine>)
  -> Maybe<&2, U32>:
  match valid:
    case False{}:
      None{}
    case True{}:
      positive(I.ok_code(I.replies(lines, 1), "UIDVALIDITY"))

def contacts_candidates.no_lines(+lines: List<&2, I.RLine>) -> Maybe<&2, U32>:
  contacts_candidates.no_identity(ok_at(lines, 1) && String.eq(I.status(lines, 2), "NO") &&
    U32.is_eq(contacts_candidates.tag_count(lines, "a1 ", 0), 1) &&
    U32.is_eq(contacts_candidates.tag_count(lines, "a2 ", 0), 1), lines)

def contacts_candidates.no_uidv(p: Policy.Proc) -> Maybe<&2, U32>:
  match p:
    case Policy.ProcOk{5, out, err}:
      contacts_candidates.no_lines(I.frame(out))
    case _:
      None{}

def contacts_candidates.proc_reply(no: Maybe<&2, U32>, p: Policy.Proc,
  folder: String, now: U32) -> IO(ContactScan):
  match no:
    case Some{v}:
      IO.pure(ContactScan, ContactScan{folder, Some{v}, [], 0, False{},
        Some{Policy.error_detail("server refused this sender's candidate SEARCH", Policy.ServerRejected{})}})
    case None{}:
      contacts_candidates.reply(imap_result(p), folder, now)

def contacts_candidates(+folder: String, address: String, now: U32) -> IO(ContactScan):
  do IO<ContactScan>:
    +p : Policy.Proc <- imap_proc.with(Ops.plan_contact_candidates(folder, address),
      Some{ImapTransport.Budget{262144, 30000}})
    contacts_candidates.proc_reply(contacts_candidates.no_uidv(p), p, folder, now)

def contacts_received(folders: List<&2, String>, +since: String, +limit: U32, +now: U32)
  -> IO(List<&2, ContactScan>):
  match folders:
    case Nil{}:
      IO.pure(List<&2, ContactScan>, [])
    case f <> t:
      do IO<List<&2, ContactScan>>:
        scan : ContactScan <- contacts_scan(f, since, limit, False{}, "", now)
        rest : List<&2, ContactScan> <- contacts_received(t, since, limit, now)
        return scan <> rest

def contacts_evidence(c: Contacts.Contact) -> List<&2, J.Json>:
  Contacts.Contact{a, n, count, +latest, matched} = c
  [J.kv("observed_count", J.num(count)),
   J.kv("latest_internaldate", Bool.pick(J.Json, U32.is_zero(latest), J.JNull{}, J.num(latest)))]

def contacts_item(+c: Contacts.Contact) -> J.Json:
  Contacts.Contact{address, name, count, latest, matched} = c
  J.obj(List.append(&2, J.Json,
    [J.kv("address", J.str(address)), J.kv("display_name", J.str(name))], contacts_evidence(c)))

def contacts_items(cs: List<&2, Contacts.Contact>) -> List<&2, J.Json>:
  match cs:
    case Nil{}:
      []
    case c <> t:
      contacts_item(c) <> contacts_items(t)

def contacts_failure_fields(failure: Maybe<&2, Policy.ToolError>, coded: Bool) -> List<&2, J.Json>:
  match failure:
    case None{}:
      [J.kv("reason", J.str(""))]
    case Some{+e}:
      J.kv("reason", J.str(Policy.error_message(e))) <>
        Bool.pick(List<&2, J.Json>, coded, Policy.error_evidence(e), [])

def contacts_coverage(s: ContactScan, coded: Bool) -> J.Json:
  ContactScan{f, v, cs, n, complete, reason} = s
  J.obj(List.append(&2, J.Json, [J.kv("folder", J.str(f)), J.kv("uidvalidity", maybe_num(v)),
    J.kv("sampled_headers", J.num(n)), J.kv("complete", J.bool(complete))],
    contacts_failure_fields(reason, coded)))

def contacts_coverages(xs: List<&2, ContactScan>, +coded: Bool) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      contacts_coverage(x, coded) <> contacts_coverages(t, coded)

def contacts_complete(xs: List<&2, ContactScan>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case ContactScan{f, v, cs, n, complete, reason} <> t:
      complete && contacts_complete(t)

def contacts_received_item(s: ContactScan, address: String) -> J.Json:
  ContactScan{f, v, cs, n, complete, reason} = s
  J.obj(J.kv("folder", J.str(f)) <> contacts_evidence(Contacts.find(cs, address)))

def contacts_received_items(xs: List<&2, ContactScan>, +address: String) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case s <> t:
      contacts_received_item(s, address) <> contacts_received_items(t, address)

def correspondents_items(addrs: List<&2, String>, +sent: List<&2, Contacts.Contact>,
  +received: List<&2, ContactScan>) -> List<&2, J.Json>:
  match addrs:
    case Nil{}:
      []
    case +a <> t:
      J.obj([J.kv("address", J.str(a)),
        J.kv("sent", J.obj(contacts_evidence(Contacts.find(sent, a)))),
        J.kv("received", J.arr(contacts_received_items(received, a)))]) <>
        correspondents_items(t, sent, received)

def contacts_result(+scans: List<&2, ContactScan>, common: List<&2, J.Json>,
  fields: List<&2, J.Json>, coded: Bool) -> J.Json:
  J.obj(List.append(&2, J.Json, common,
    J.kv("coverage", J.arr(contacts_coverages(scans, coded))) <> fields))

def contacts_bounded(valid: Bool, original: J.Json, scans: List<&2, ContactScan>,
  common: List<&2, J.Json>, fields: List<&2, J.Json>) -> Policy.Out:
  match valid:
    case True{}:
      Policy.Ok{Response.optional(original, contacts_result(scans, common, fields, True{}), 262144)}
    case False{}:
      Policy.error("contact result exceeds 500 addresses or 256 KiB; lower the header limit; no candidate selected",
        Policy.Unclassified{})

def contacts_out(+sent: ContactScan, +received: List<&2, ContactScan>, +contacts: Bool,
  addrs: List<&2, String>, +since: String, +now: U32, +archive: Bool) -> Policy.Out:
  ContactScan{f, v, +cs, n, complete, reason} = sent
  +ranked = List.sort(~Contacts.Contact, ~(a => b => Contacts.before(a, b)), Contacts.matching(cs))
  +scans : List<&2, ContactScan> = sent <> received
  +common : List<&2, J.Json> = [J.kv("complete", J.bool(contacts_complete(scans))),
    J.kv("as_of", J.num(now)), J.kv("since", J.str(since)),
    J.kv("archive_resolved", J.bool(archive))]
  +fields = Bool.pick(List<&2, J.Json>, contacts,
    [J.kv("contacts", J.arr(contacts_items(ranked))),
      J.kv("allowlist_suggestion", J.str(String.join(Contacts.keys(ranked), ",")))],
    [J.kv("correspondents", J.arr(correspondents_items(addrs, cs, received)))])
  # Apply the existing limit to the original response fields.
  +original = contacts_result(scans, common, fields, False{})
  bytes = C.utf8_len(J.show(original))
  contacts_bounded(U32.is_le(bytes, 262144) &&
    (Bool.not(contacts) || Nat.is_le(List.length(&2, Contacts.Contact, cs), 500n)),
    original, scans, common, fields)

def contacts_folders(fs: Fs(), +contacts: Bool, addrs: List<&2, String>, query: String,
  +since: String, +limit: U32, +now: U32) -> IO(Policy.Out):
  match fs:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{Policy.Folders{all, drafts, trash, None{}, junk, archive}}:
      pure_out(Policy.error("Sent folder is unresolved", Policy.Unclassified{}))
    case Done{Policy.Folders{all, drafts, trash, Some{f}, junk, +archive}}:
      do IO<Policy.Out>:
        sent : ContactScan <- contacts_scan(f, since, limit, True{}, query, now)
        received : List<&2, ContactScan> <- contacts_received(
          Bool.pick(List<&2, String>, contacts, [], thread_folders.put(["INBOX"], archive)),
          since, limit, now)
        return contacts_out(sent, received, contacts, addrs, since, now,
          Maybe.is_some(&2, String, archive))

def contacts_probe(r: Run(), contacts: Bool, addrs: List<&2, String>, query: String,
  since: String, limit: U32, now: U32) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      do IO<Policy.Out>:
        fs : Fs() <- await_roles(I.has_cap(I.caps(lines), "SPECIAL-USE"),
          merge_folders(I.folders(lines), []))
        contacts_folders(fs, contacts, addrs, query, since, limit, now)

def contacts_addresses(xs: J.Json, left: Nat, nonempty: Bool) -> Bool:
  match xs left:
    case J.JEnd{} _:
      nonempty
    case J.JCons{J.JStr{s}, t} 1n+rest:
      Contacts.bare(s) && contacts_addresses(t, rest, True{})
    case _ _:
      False{}

def contacts_query_small(short: Bool, s: String) -> Bool:
  match short:
    case False{}:
      False{}
    case True{}:
      M.no_ctl(s)

def contacts_query_arg(v: Maybe<&2, J.Json>) -> Bool:
  match v:
    case None{}:
      True{}
    case Some{J.JStr{+s}}:
      contacts_query_small(Nat.is_le(String.length(String.take(s, 129n)), 128n), s)
    case _:
      False{}

def contacts_address_arg(v: Maybe<&2, J.Json>) -> Bool:
  match v:
    case Some{J.JArr{xs}}:
      contacts_addresses(xs, 50n, False{})
    case _:
      False{}

def contacts_args(+args: J.Json, contacts: Bool) -> Bool:
  Bool.pick(Bool, contacts, contacts_query_arg(J.get(args, "query")),
    contacts_address_arg(J.get(args, "addresses")))

def contacts_start(valid: Bool, +args: J.Json, contacts: Bool, since: String,
  limit: U32, now: U32) -> IO(Policy.Out):
  match valid:
    case False{}:
      pure_out(Policy.error("invalid contacts arguments: window 1..3650, limit 1..100, " ++
        "1..50 bare addresses or query up to 128 characters", Policy.InvalidArgument{}))
    case True{}:
      do IO<Policy.Out>:
        r : Run() <- await_raw(Ops.plan_probe())
        contacts_probe(r, contacts, lowered(strs_arg(args, "addresses")), String.to_lower(Policy.str_arg(args, "query", "")),
          since, limit, now)

def t_contacts(+args: J.Json, +contacts: Bool) -> IO(Policy.Out):
  +window = u32_arg(args, "window_days", 30)
  +limit = u32_arg(args, "limit", 100)
  do IO<Policy.Out>:
    +now : U32 <- now_seconds()
    since : String = Maybe.default(&2, String,
      I.imap_date(M.iso_date((now - window * 86400 : U32))), "")
    contacts_start(contacts_args(args, contacts) && await_arg_valid(J.get(args, "window_days")) &&
      await_arg_valid(J.get(args, "limit")) && U32.is_ge(window, 1) && U32.is_le(window, 3650) &&
      U32.is_ge(limit, 1) && U32.is_le(limit, 100) && U32.is_ge(now, (window * 86400 : U32)),
      args, contacts, since, limit, now)

# Deterministic metadata brief
# ----------------------------

type BriefOptions is Data:
  BriefOptions{limit: U32, preview: Bool, sender_headers: Bool}

type BriefFetched is Data:
  BriefFetched{msg: I.Msg, prefix: Maybe<&2, String>}

type BriefPage is Data:
  BriefPage{folder: String, uidv: U32, next: U32, more: Bool, window: Brief.SelectionWindow,
    messages: List<&2, I.Msg>, previews: Maybe<&2, List<&2, BriefFetched>>}

type BriefCount is Data:
  BriefCount{group: String, key: String, count: U32}

def brief_preview_lookup(rows: List<&2, BriefFetched>, +uid: U32, hit: Bool, body: Maybe<&2, String>)
  -> Maybe<&2, String>:
  match rows hit:
    case _ True{}:
      body
    case Nil{} False{}:
      None{}
    case BriefFetched{m, prefix} <> t False{}:
      brief_preview_lookup(t, uid, U32.is_eq(msg_uid(m), uid), prefix)

def brief_preview_fields(rows: Maybe<&2, List<&2, BriefFetched>>, m: I.Msg) -> List<&2, J.Json>:
  match rows:
    case None{}:
      []
    case Some{xs}:
      I.Msg{uid, _, _, _, headers, _, _} = m
      Brief.preview(brief_preview_lookup(xs, uid, False{}, None{}), headers)

def brief_item(i: Brief.Item, previews: Maybe<&2, List<&2, BriefFetched>>) -> J.Json:
  Brief.Item{+m, g, d, key} = i
  J.obj(List.append(&2, J.Json, summary_kvs(m),
    J.kv("group", J.str(Brief.group_name(g))) <>
     J.kv("group_key", Metadata.nullable(key)) <>
     J.kv("delivery", J.str(Brief.delivery_name(d))) <> brief_preview_fields(previews, m)))

def brief_items(xs: List<&2, Brief.Item>, +previews: Maybe<&2, List<&2, BriefFetched>>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      brief_item(x, previews) <> brief_items(t, previews)

def brief_count.add(xs: List<&2, BriefCount>, +group: String, +key: String)
  -> List<&2, BriefCount>:
  match xs:
    case Nil{}:
      [BriefCount{group, key, 1}]
    case BriefCount{+g, +k, +n} <> +t:
      Bool.pick(List<&2, BriefCount>, String.eq(g, group) && String.eq(k, key),
        BriefCount{g, k, (n + 1 : U32)} <> t,
        BriefCount{g, k, n} <> brief_count.add(t, group, key))

def brief_counts(xs: List<&2, Brief.Item>, acc: List<&2, BriefCount>) -> List<&2, BriefCount>:
  match xs:
    case Nil{}:
      acc
    case Brief.Item{m, g, d, key} <> t:
      brief_counts(t, brief_count.add(acc, Brief.group_name(g), key))

def brief_counts_json(xs: List<&2, BriefCount>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case BriefCount{g, k, n} <> t:
      J.obj([J.kv("group", J.str(g)), J.kv("group_key", Metadata.nullable(k)),
        J.kv("count", J.num(n))]) <> brief_counts_json(t)

def brief_output(p: BriefPage, +scan: ContactScan, me: String, since: String) -> Shown:
  BriefPage{+folder, +uidv, +next, +more, +window, +ms, previews} = p
  ContactScan{f, v, cs, sampled, complete, reason} = scan
  +senders = Brief.senders(ms)
  +allowed = List.take(&2, String, senders, 50n)
  +items = Brief.items(ms, cs, allowed, String.to_lower(me))
  Listed{ok_obj([J.kv("folder", J.str(folder)), J.kv("uidvalidity", J.num(uidv)),
    J.kv("mode", J.str(Brief.window_mode(window))),
    J.kv("checkpoint_basis", J.str(Brief.checkpoint_basis(window, more))), J.kv("next_since_uid", J.num(next)),
    J.kv("has_more", J.bool(more)), J.kv("selected_complete", J.bool(True{})),
    J.kv("next_continuation", Brief.next_cursor(window, more, folder, uidv, next)),
    J.kv("messages", J.arr(brief_items(items, previews))),
    J.kv("groups", J.arr(brief_counts_json(brief_counts(items, [])))),
    J.kv("correspondence", J.obj([
      J.kv("scope", J.str("stored_sent_headers_window")), J.kv("since", J.str(since)),
      J.kv("window_days", J.num(30)), J.kv("header_limit", J.num(100)),
      J.kv("sender_limit", J.num(50)),
      J.kv("selected_senders", J.num(U32.from_nat(List.length(&2, String, allowed)))),
      J.kv("total_senders", J.num(U32.from_nat(List.length(&2, String, senders)))),
      J.kv("coverage", contacts_coverage(scan, False{}))]))]), ms}

def brief_sent_role(fs: Fs(), p: BriefPage, me: String, +since: String, now: U32)
  -> IO(Shown):
  match fs:
    case Fail{m}:
      IO.pure(Shown, brief_output(p, contacts_failed("", m), me, since))
    case Done{Policy.Folders{all, drafts, trash, None{}, junk, archive}}:
      IO.pure(Shown, brief_output(p, contacts_failed("", Policy.error_detail("Sent folder is unresolved", Policy.Unclassified{})), me, since))
    case Done{Policy.Folders{all, drafts, trash, Some{f}, junk, archive}}:
      do IO<Shown>:
        scan : ContactScan <- contacts_scan(f, since, 100, True{}, "", now)
        return brief_output(p, scan, me, since)

def brief_roles(r: Run(), p: BriefPage, me: String, since: String, now: U32) -> IO(Shown):
  match r:
    case Fail{m}:
      IO.pure(Shown, brief_output(p, contacts_failed("", m), me, since))
    case Done{+lines}:
      do IO<Shown>:
        fs : Fs() <- await_roles(I.has_cap(I.caps(lines), "SPECIAL-USE"),
          merge_folders(I.folders(lines), []))
        brief_sent_role(fs, p, me, since, now)

def brief_contacts.clock(valid: Bool, p: BriefPage, me: String, +now: U32) -> IO(Shown):
  match valid:
    case False{}:
      IO.pure(Shown, brief_output(p, contacts_failed("", Policy.error_detail(
        "not scanned: system clock cannot support the 30-day correspondence window", Policy.Unclassified{})), me, ""))
    case True{}:
      do IO<Shown>:
        r : Run() <- await_raw(Ops.plan_probe())
        brief_roles(r, p, me, Maybe.default(&2, String,
          I.imap_date(M.iso_date((now - 2592000 : U32))), ""), now)

def brief_contacts.if(empty: Bool, p: BriefPage, me: String) -> IO(Shown):
  match empty:
    case True{}:
      IO.pure(Shown, brief_output(p, contacts_failed("", Policy.error_detail("not scanned: no selected senders", Policy.Unclassified{})), me, ""))
    case False{}:
      do IO<Shown>:
        +now : U32 <- now_seconds()
        brief_contacts.clock(U32.is_ge(now, 2592000), p, me, now)

def brief_contacts(+p: BriefPage) -> IO(Shown):
  BriefPage{folder, uidv, next, more, window, ms, previews} = p
  do IO<Shown>:
    me : String <- env_or("MAILBEND_EMAIL", "")
    brief_contacts.if(List.is_empty(&2, String, Brief.senders(ms)), p, me)

def brief_headers.complete(complete: Bool, p: BriefPage) -> IO(Shown):
  match complete:
    case False{}:
      pure_shown(Policy.Err{"brief FETCH omitted selected messages; retry the same checkpoint"})
    case True{}:
      brief_contacts(p)

def brief_fetch_item(
  vs: List<&2, I.Value>, +name: String, +found: Maybe<&2, I.Value>, duplicate: Bool
) -> Maybe<&2, I.Value>:
  match vs duplicate:
    case _ True{}:
      None{}
    case Nil{} False{}:
      found
    case I.VAtom{k} <> v <> t False{}:
      +hit = String.eq(String.to_upper(k), name)
      brief_fetch_item(t, name, Bool.pick(Maybe<&2, I.Value>, hit, Some{v}, found),
        hit && Maybe.is_some(&2, I.Value, found))
    case _ False{}:
      None{}

def brief_fetch_header_valid(header: Bool, have: Bool, v: I.Value, key: String, fields: String)
  -> Bool:
  match header have v:
    case False{} _ _:
      True{}
    case True{} False{} I.VStr{_}:
      header_section_matches(key, fields)
    case _ _ _:
      False{}

def brief_fetch_headers(vs: List<&2, I.Value>, +have: Bool, +fields: String) -> Bool:
  match vs:
    case Nil{}:
      have
    case I.VAtom{k} <> v <> t:
      +key = String.to_upper(k)
      +header = String.starts_with(key, "BODY[HEADER")
      brief_fetch_header_valid(header, have, v, key, fields) &&
        brief_fetch_headers(t, have || header, fields)
    case _:
      False{}

def brief_fetch_prefix(v: Maybe<&2, I.Value>) -> Maybe<&2, String>:
  match v:
    case Some{I.VStr{s}}:
      Some{s}
    case _:
      None{}

def brief_fetch_row(+items: List<&2, I.Value>, valid: Bool) -> List<&2, BriefFetched>:
  match valid:
    case True{}:
      [BriefFetched{I.msg_pairs(items, I.msg_empty()),
        brief_fetch_prefix(brief_fetch_item(items, "BODY[TEXT]<0>", None{}, False{}))}]
    case False{}:
      []

def brief_fetch_tokens(s: I.Tokenizer, fields: String) -> List<&2, BriefFetched>:
  match s:
    case I.Tokenizer{I.TPlain{}, (I.VList{+items} <> I.VAtom{f} <> I.VAtom{n} <> Nil{}) <> Nil{}, Nil{}}:
      brief_fetch_row(items, String.eq(String.to_upper(f), "FETCH") && new_empty.uid(I.VAtom{n}) &&
        new_empty.uid(Maybe.default(&2, I.Value, brief_fetch_item(items, "UID", None{}, False{}), I.VNil{})) &&
        brief_fetch_headers(items, False{}, fields))
    case _:
      []

def brief_fetch_line(fetch: Bool, text: String, lits: List<&2, String>, fields: String)
  -> List<&2, BriefFetched>:
  match fetch:
    case True{}:
      brief_fetch_tokens(I.tokens.go(String.drop(text, 2n), I.Tokenizer{I.TPlain{}, [[]], lits}),
        fields)
    case False{}:
      []

def brief_fetch_rows(lines: List<&2, I.RLine>, +fields: String) -> List<&2, BriefFetched>:
  match lines:
    case Nil{}:
      []
    case I.RLine{+text, lits} <> t:
      fetch = String.starts_with(text, "* ") &&
        String.contains(String.to_upper(I.before_paren(text)), " FETCH ")
      List.append(&2, BriefFetched, brief_fetch_line(fetch, text, lits, fields),
        brief_fetch_rows(t, fields))

def brief_fetch_messages(rows: List<&2, BriefFetched>) -> List<&2, I.Msg>:
  match rows:
    case Nil{}:
      []
    case BriefFetched{m, _} <> t:
      m <> brief_fetch_messages(t)

def brief_page_messages(preview: Bool, senders: Bool, lines: List<&2, I.RLine>, uids: List<&2, U32>)
  -> List<&2, I.Msg> & Maybe<&2, List<&2, BriefFetched>>:
  match preview:
    case False{}:
      (new_messages(senders, lines, uids), None{})
    case True{}:
      +rows = brief_fetch_rows(lines, Bool.pick(String, senders,
        I.preview_sender_fields(), I.preview_fields()))
      ms = brief_fetch_messages(rows)
      (oldest_first(new_empty.unique(requested(ms, uids), [])), Some{rows})

def brief_headers.page(
  page: List<&2, I.Msg> & Maybe<&2, List<&2, BriefFetched>>,
  identity: Bool, folder: String, uidv: U32, next: U32, more: Bool,
  window: Brief.SelectionWindow, uids: List<&2, U32>
) -> IO(Shown):
  (+ms, previews) = page
  brief_headers.complete(identity && Brief.same_uids(msg_uids(ms), uids),
    BriefPage{folder, uidv, next, more, window, ms, previews})

def brief_headers(r: Run(), folder: String, +uidv: U32, next: U32, more: Bool,
  window: Brief.SelectionWindow, +uids: List<&2, U32>, options: BriefOptions) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      BriefOptions{_, preview, senders} = options
      brief_headers.page(brief_page_messages(preview, senders, lines, uids),
        uidv_is(I.ok_code(lines, "UIDVALIDITY"), uidv), folder, uidv, next, more, window, uids)

def brief_fetch(uids: List<&2, U32>, +folder: String, +uidv: U32,
  +more: Bool, +window: Brief.SelectionWindow, +options: BriefOptions) -> IO(Shown):
  match uids:
    case Nil{}:
      brief_contacts(BriefPage{folder, uidv,
        Brief.checkpoint(window, False{}, Brief.window_floor(window)), False{}, window, [], None{}})
    case +h <> +t:
      BriefOptions{_, preview, senders} = options
      do IO<Shown>:
        r : Run() <- sender_fetch(senders, Bool.pick(List<&2, I.Cmd>, preview,
          Ops.plan_brief_preview(folder, h <> t, uidv), Ops.plan_headers_checked(folder, h <> t, Some{uidv})))
        brief_headers(r, folder, uidv,
          Brief.checkpoint(window, more, last_or(h <> t, Brief.window_floor(window))),
          more, window, h <> t, options)

def brief_selected(uids: Maybe<&2, List<&2, U32>>, folder: String, uidv: U32,
  +options: BriefOptions, +window: Brief.SelectionWindow) -> IO(Shown):
  match uids:
    case None{}:
      pure_shown(Policy.Err{"brief SEARCH is incomplete or exceeds 10000 matching UIDs; no checkpoint or continuation returned; arbitrary larger unseen backlogs are not supported"})
    case Some{xs}:
      BriefOptions{+limit, _, _} = options
      +eligible = asc(unseen(Brief.window_uids(xs, window), []))
      brief_fetch(List.take(&2, U32, eligible, U32.to_nat(limit)), folder, uidv,
        Nat.is_gt(List.length(&2, U32, eligible), U32.to_nat(limit)), window, options)

# UIDNEXT values reach this gate only through strict positive parsing.
def brief_high_valid(next: Maybe<&2, U32>, high: U32) -> Bool:
  match next:
    case None{}:
      False{}
    case Some{+n}:
      U32.is_gt(n, 0) && U32.is_le(high, (n - 1 : U32))

def brief_range_complete(valid: Bool, lines: List<&2, I.RLine>, folder: String,
  uidv: U32, after: U32, high: U32, options: BriefOptions) -> IO(Shown):
  match valid:
    case False{}:
      pure_shown(Policy.Err{"brief snapshot identity or UIDNEXT changed; no checkpoint or continuation returned"})
    case True{}:
      brief_selected(Await.search(I.replies(lines, 2)), folder, uidv, options,
        Brief.UnseenWindow{after, high})

def brief_range_result(r: Run(), folder: String, +uidv: U32, after: U32, +high: U32,
  options: BriefOptions) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      brief_range_complete(uidv_is(I.ok_code(I.replies(lines, 1), "UIDVALIDITY"), uidv) &&
        brief_high_valid(new_now.code(I.replies(lines, 1), "UIDNEXT"), high),
        lines, folder, uidv, after, high, options)

def brief_range(empty: Bool, +folder: String, +uidv: U32, +after: U32, +high: U32,
  options: BriefOptions) -> IO(Shown):
  match empty:
    case True{}:
      brief_fetch([], folder, uidv, False{}, Brief.UnseenWindow{after, high}, options)
    case False{}:
      do IO<Shown>:
        r : Run() <- imap_run(Ops.plan_brief_range(folder, uidv, after, high))
        brief_range_result(r, folder, uidv, after, high, options)

def brief_snapshot_valid(valid: Bool, folder: String, uidv: U32, +after: U32,
  +high: U32, options: BriefOptions) -> IO(Shown):
  match valid:
    case False{}:
      pure_shown(Policy.Err{"brief UIDVALIDITY changed or continuation exceeds current UIDNEXT; no checkpoint returned"})
    case True{}:
      brief_range(U32.is_eq(after, high), folder, uidv, after, high, options)

def brief_snapshot_codes(next: Maybe<&2, U32>, uidv: Maybe<&2, U32>, folder: String,
  +known: U32, +after: U32, requested: Maybe<&2, U32>, options: BriefOptions) -> IO(Shown):
  match next uidv:
    case Some{+n} Some{+v}:
      +high = Maybe.default(&2, U32, requested, (n - 1 : U32))
      brief_snapshot_valid((U32.is_zero(known) || U32.is_eq(known, v)) &&
        U32.is_le(after, high) && U32.is_le(high, (n - 1 : U32)), folder, v, after, high, options)
    case _ _:
      pure_shown(Policy.Err{"brief EXAMINE did not report valid positive UIDNEXT and UIDVALIDITY; no checkpoint returned"})

def brief_snapshot(r: Run(), folder: String, known: U32, after: U32,
  high: Maybe<&2, U32>, options: BriefOptions) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      brief_snapshot_codes(new_now.code(I.replies(lines, 1), "UIDNEXT"),
        new_now.code(I.replies(lines, 1), "UIDVALIDITY"), folder, known, after, high, options)

def brief_open(+folder: String, known: U32, after: U32, high: Maybe<&2, U32>, options: BriefOptions)
  -> IO(Shown):
  do IO<Shown>:
    r : Run() <- imap_run(Ops.plan_brief(folder, False{}, 0))
    brief_snapshot(r, folder, known, after, high, options)

def brief_arrivals_valid(valid: Bool, lines: List<&2, I.RLine>, folder: String,
  uidv: U32, +since: U32, options: BriefOptions) -> IO(Shown):
  match valid:
    case False{}:
      pure_shown(Policy.Err{"brief UIDVALIDITY missing or changed; discard the old checkpoint and restart"})
    case True{}:
      brief_selected(Bool.pick(Maybe<&2, List<&2, U32>>, U32.is_eq(since, Ops.max_uid()),
        Some{[]}, Await.search(I.replies(lines, 2))), folder, uidv, options, Brief.ArrivalWindow{since})

def brief_arrivals(r: Run(), folder: String, since: U32, +known: U32, options: BriefOptions) -> IO(Shown):
  match r:
    case Fail{m}:
      pure_shown(Policy.CodedErr{m})
    case Done{+lines}:
      +v = Maybe.default(&2, U32, positive(I.ok_code(lines, "UIDVALIDITY")), 0)
      brief_arrivals_valid(Bool.not(U32.is_zero(v)) &&
        (U32.is_zero(known) || U32.is_eq(known, v)), lines, folder, v, since, options)

def brief_initial_unseen(valid: Bool, folder: String, known: U32, options: BriefOptions) -> IO(Shown):
  match valid:
    case False{}:
      pure_shown(invalid_argument(
        "unseen brief folder must contain 1..4000 characters without control characters"))
    case True{}:
      brief_open(folder, known, 0, None{}, options)

def brief_initial(checkpoint: Bool, +args: J.Json, +since: U32, options: BriefOptions) -> IO(Shown):
  match checkpoint:
    case False{}:
      +folder = folder_arg(args)
      brief_initial_unseen(Brief.cursor_folder_valid(folder), folder, uidv_arg(args), options)
    case True{}:
      +folder = folder_arg(args)
      do IO<Shown>:
        r : Run() <- imap_run(Ops.plan_brief(folder, True{}, since))
        brief_arrivals(r, folder, since, uidv_arg(args), options)

def brief_cursor_folder(m: Maybe<&2, J.Json>, folder: String) -> Bool:
  match m:
    case None{}:
      True{}
    case Some{J.JStr{f}}:
      String.eq(f, folder)
    case _:
      False{}

def brief_cursor_uidv(m: Maybe<&2, J.Json>, v: U32) -> Bool:
  match m:
    case None{}:
      True{}
    case Some{j}:
      uidv_is(Brief.cursor_number(Some{j}), v)

def brief_continue_valid(valid: Bool, c: Brief.UnseenCursor, options: BriefOptions) -> IO(Shown):
  match valid:
    case False{}:
      pure_shown(invalid_argument(
        "brief continuation conflicts with since_uid, folder or uidvalidity"))
    case True{}:
      Brief.UnseenCursor{f, v, l, h} = c
      brief_open(f, v, l, Some{h}, options)

def brief_continue(c: Brief.CursorResult(), +args: J.Json, options: BriefOptions) -> IO(Shown):
  match c:
    case Fail{m}:
      pure_shown(invalid_argument(m))
    case Done{+cursor}:
      Brief.UnseenCursor{f, v, l, h} = cursor
      brief_continue_valid(Bool.not(Maybe.is_some(&2, J.Json, J.get(args, "since_uid"))) &&
        brief_cursor_folder(J.get(args, "folder"), f) && brief_cursor_uidv(J.get(args, "uidvalidity"), v),
        cursor, options)

def brief_request(c: Maybe<&2, J.Json>, +args: J.Json, since: U32, options: BriefOptions) -> IO(Shown):
  match c:
    case None{}:
      brief_initial(Maybe.is_some(&2, J.Json, J.get(args, "since_uid")), args, since, options)
    case Some{j}:
      brief_continue(Brief.cursor_read(j), args, options)

def brief_start(valid: Bool, +args: J.Json, since: U32, options: BriefOptions) -> IO(Shown):
  match valid:
    case False{}:
      pure_shown(invalid_argument(
        "invalid brief checkpoint or limit (1..100); since_uid above 0 requires uidvalidity"))
    case True{}:
      brief_request(J.get(args, "continuation"), args, since, options)

def brief_wants_preview(args: J.Json) -> Bool:
  Policy.bool_arg(args, "preview", False{})

def t_brief(senders: Bool, +args: J.Json) -> IO(Shown):
  +since = u32_arg(args, "since_uid", 0)
  +limit = u32_arg(args, "limit", 50)
  brief_start(await_arg_valid(J.get(args, "since_uid")) && await_arg_valid(J.get(args, "uidvalidity")) &&
    await_arg_valid(J.get(args, "limit")) && U32.is_ge(limit, 1) && U32.is_le(limit, 100) &&
    String.is_empty(new_request(since, uidv_arg(args))), args, since,
    BriefOptions{limit, brief_wants_preview(args), senders})

def stamp() -> IO(Result<&2, &2, String, Stamp>):
  do IO<Result<&2, &2, String, Stamp>>:
    secs : U32 <- now_seconds()
    a : Result<&1, &1, U32 & String, U32> <- IO.random_u32()
    b : Result<&1, &1, U32 & String, U32> <- IO.random_u32()
    return stamp_checked(secs, a, b)

def domain_of(addr: String) -> String:
  Maybe.default(&2, String, List.last(&2, String, String.split(M.addr_spec(addr), '@')),
    "mailbend.invalid")

# A saved draft keeps its Bcc header (a mail client sends it later and drops
# the header); a sent message never carries one, Bcc goes only into the
# SMTP envelope.
def draft_of(w: Want, +from: String, st: Stamp, keep_bcc: Bool) -> M.Draft:
  Want{to, cc, bcc, subject, text, irt, refs, atts, draft, dry, about, jev, quote} = w
  Stamp{date, token} = st
  msgid = "<" ++ token ++ "@" ++ domain_of(from) ++ ">"
  M.Draft{from, to, cc, Bool.pick(List<&2, String>, keep_bcc, bcc, []), subject, text, date,
    msgid, irt, refs, atts}

def msgid_of(d: M.Draft) -> String:
  M.Draft{f, t, c, bc, s, x, dt, msgid, i, r, a} = d
  msgid

def boundary_of(st: Stamp) -> String:
  Stamp{date, token} = st
  "mailbend-" ++ token

def all_rcpts(w: Want) -> List<&2, String>:
  Want{to, cc, bcc, s, x, i, r, a, d, y, o, j, quote} = w
  List.concat(&2, String, [to, cc, bcc])

def is_draft(w: Want) -> Bool:
  Want{t, c, b, s, x, i, r, a, draft, y, o, j, quote} = w
  draft

def want_jev(w: Want) -> Jev.Switch:
  Want{t, c, b, s, x, i, r, a, d, y, o, jev, quote} = w
  jev

def is_dry(w: Want) -> Bool:
  Want{t, c, b, s, x, i, r, a, d, dry, o, j, quote} = w
  dry

def specs(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      M.addr_spec(x) <> specs(t)

# Outgoing hidden Unicode
# -----------------------

def display_name(+a: String) -> String:
  Bool.pick(String, String.contains(a, "<"), M.unquote(String.trim(M.display_part(a))), "")

def hidden_names(xs: List<&2, String>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      hidden_json(M.hidden_count(display_name(x))) <> hidden_names(t)

def hidden_attachments(xs: List<&2, M.Attach>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case M.Attach{name, typ, data} <> t:
      hidden_json(M.hidden_count(name)) <> hidden_attachments(t)

def hidden_fields(w: Want, from: String) -> List<&2, J.Json>:
  Want{to, cc, bcc, subject, text, i, r, atts, d, y, o, j, quote} = w
  [J.kv("hidden_unicode", J.obj([
    J.kv("subject", hidden_json(M.hidden_count(subject))),
    J.kv("body", hidden_json(M.hidden_count(text))),
    J.kv("from", hidden_json(M.hidden_count(display_name(from)))),
    J.kv("to", J.arr(hidden_names(to))), J.kv("cc", J.arr(hidden_names(cc))),
    J.kv("bcc", J.arr(hidden_names(bcc))),
    J.kv("attachment_filenames", J.arr(hidden_attachments(atts)))
  ]))]

def tag_problem(field: String, text: String) -> String:
  Bool.pick(String, U32.is_zero(M.refused_tags(text)), "",
    "hidden Unicode tag characters in " ++ field ++ "; nothing was sent or saved")

def hidden_names.check(xs: List<&2, String>, +field: String, +i: U32) ->
  Result<&2, &2, String, Unit>:
  match xs:
    case Nil{}:
      Done{Unit{}}
    case x <> t:
      do Result<&2, &2, String, Unit>:
        ok : Unit <- Policy.checked(
          tag_problem(field ++ "[" ++ U32.show(i) ++ "]", display_name(x)))
        hidden_names.check(t, field, (i + 1 : U32))

def attachment_bidi_problem(field: String, h: M.Hidden) -> String:
  M.Hidden{tag, bidi, zw} = h
  Bool.pick(String, U32.is_zero(bidi), "",
    "hidden Unicode bidi controls in " ++ field ++ "; nothing was sent or saved")

def attachment_hidden.check(xs: List<&2, M.Attach>, +i: U32) ->
  Result<&2, &2, String, Unit>:
  match xs:
    case Nil{}:
      Done{Unit{}}
    case M.Attach{+name, typ, data} <> t:
      +field = "attachments[" ++ U32.show(i) ++ "].filename"
      do Result<&2, &2, String, Unit>:
        tags_ok : Unit <- Policy.checked(tag_problem(field, name))
        bidi_ok : Unit <- Policy.checked(attachment_bidi_problem(field, M.hidden_count(name)))
        attachment_hidden.check(t, (i + 1 : U32))

def hidden_check(w: Want, from: String) -> Result<&2, &2, String, Unit>:
  Want{to, cc, bcc, subject, text, i, r, atts, d, y, o, j, quote} = w
  do Result<&2, &2, String, Unit>:
    subject_ok : Unit <- Policy.checked(tag_problem("subject", subject))
    body_ok : Unit <- Policy.checked(tag_problem("body", text))
    from_ok : Unit <- Policy.checked(tag_problem("from", display_name(from)))
    to_ok : Unit <- hidden_names.check(to, "to", 0)
    cc_ok : Unit <- hidden_names.check(cc, "cc", 0)
    bcc_ok : Unit <- hidden_names.check(bcc, "bcc", 0)
    attachment_hidden.check(atts, 0)

def caller_attachments(xs: List<&2, J.Json>) -> List<&2, M.Attach>:
  match xs:
    case Nil{}:
      []
    case +x <> t:
      name = Policy.str_arg(x, "filename", basename(Policy.str_arg(x, "path", "")))
      M.Attach{name, "", ""} <> caller_attachments(t)

def caller_hidden(+args: J.Json, +reply: Bool) -> Result<&2, &2, String, Unit>:
  hidden_check(Want{
    Bool.pick(List<&2, String>, reply, [], strs_arg(args, "to")),
    Bool.pick(List<&2, String>, reply, [], strs_arg(args, "cc")),
    strs_arg(args, "bcc"), Policy.str_arg(args, "subject", ""), Policy.str_arg(args, "body", ""),
    "", "", caller_attachments(attachments_arg(args)), False{}, False{}, Jev.Fresh{}, Jev.Off{}, None{}
  }, "")

def hidden_problem(r: Result<&2, &2, String, Unit>) -> String:
  match r:
    case Done{u}:
      ""
    case Fail{m}:
      m

# Saving drafts
# -------------

# "[APPENDUID <uidvalidity> <uid>]" in the APPEND's tagged OK.
def appenduid(ws: List<&2, String>) -> J.Json:
  match ws:
    case code <> v <> uid <> Nil{}:
      Bool.pick(J.Json, String.eq(String.to_upper(code), "APPENDUID"), maybe_num(U32.read(uid)),
        J.JNull{})
    case _:
      J.JNull{}

def appended_uid(lines: List<&2, I.RLine>) -> J.Json:
  appenduid(String.split(I.resp_code(I.status_text(lines, 1)), ' '))

def draft_saved(r: Run(), drafts: String, msgid: String) -> Policy.Out:
  match r:
    case Fail{m}:
      Policy.CodedErr{Policy.error_prefix(
        "failed or unconfirmed (check " ++ drafts ++ " before saving again): ", m)}
    case Done{lines}:
      ok_obj([
        J.kv("ok", J.bool(True{})),
        J.kv("saved_to", J.str(drafts)),
        J.kv("uid", appended_uid(lines)),
        J.kv("message_id", J.str(msgid))
      ])

def draft_append.run(plan: List<&2, I.Cmd>, drafts: String, msgid: String) -> IO(Policy.Out):
  do IO<Policy.Out>:
    r : Run() <- imap_run(plan)
    return draft_saved(r, drafts, msgid)

def draft_append(m: Maybe<&2, String>, msg: String, msgid: String, dry: Bool) -> IO(Policy.Out):
  match m:
    case None{}:
      pure_out(Policy.Err{"no unique selectable Drafts folder: configure MAILBEND_DRAFTS_FOLDER"})
    case Some{+drafts}:
      +plan = Ops.plan_draft(drafts, msg)
      preview_or_run(dry, ImapPreview{plan}, draft_append.run(plan, drafts, msgid))

def draft_fs(f: Fs(), msg: String, msgid: String, dry: Bool) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m) ++ "; no draft was saved"})
    case Done{Policy.Folders{fs, drafts, trash, sent, junk, archive}}:
      draft_append(drafts, msg, msgid, dry)

def draft_folder(r: Run(), msg: String, msgid: String, dry: Bool) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{lines}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        draft_fs(f, msg, msgid, dry)

def sent_out(o: Policy.Out, msgid: String, n: U32) -> Policy.Out:
  match o:
    case Policy.Ok{reply}:
      ok_obj([
        J.kv("ok", J.bool(True{})),
        J.kv("sent", J.bool(True{})),
        J.kv("message_id", J.str(msgid)),
        J.kv("recipients", J.num(n)),
        J.kv("server_reply", reply),
        J.kv("smtp_outcome", J.str("accepted")),
        J.kv("smtp_phase", J.str("data_reply")),
        J.kv("smtp_reason", J.str("accepted_by_server")),
        J.kv("next_action", J.str("Do not resend. SMTP acceptance is not recipient delivery."))
      ])
    case _:
      o

# The Sent copy
# -------------

# With MAILBEND_SAVE_SENT=1, a sent message is appended to the Sent folder,
# unless the server already filed it there: a read-only search for its
# Message-ID, then an exact comparison of the fetched Message-ID headers
# (SEARCH HEADER matches substrings). What happened is reported beside the
# successful send as `sent_copy`; a failed copy does not make the send fail.

def sent_copy.fin(r: Run(), sent: String) -> String:
  match r:
    case Fail{m}:
      "failed or unconfirmed (check " ++ sent ++ " before saving again): " ++ Policy.error_message(m)
    case Done{lines}:
      "saved to " ++ sent

def sent_copy.run(+sent: String, msg: String) -> IO(String):
  do IO<String>:
    r : Run() <- imap_run(Ops.plan_sent_copy(sent, msg))
    return sent_copy.fin(r, sent)

def msg_id(m: I.Msg) -> String:
  I.Msg{uid, flags, date, size, headers, body, _} = m
  String.trim(M.header(M.headers(headers), "message-id"))

def has_msg_id(ms: List<&2, I.Msg>, +msgid: String) -> Bool:
  match ms:
    case Nil{}:
      False{}
    case m <> t:
      String.eq(msg_id(m), msgid) || has_msg_id(t, msgid)

def sent_copy.if(filed: Bool, sent: String, msg: String) -> IO(String):
  match filed:
    case True{}:
      pure_str("already in " ++ sent)
    case False{}:
      sent_copy.run(sent, msg)

def sent_copy.headers(r: Run(), sent: String, msgid: String, msg: String) -> IO(String):
  match r:
    case Fail{m}:
      pure_str("failed: " ++ Policy.error_message(m))
    case Done{lines}:
      sent_copy.if(has_msg_id(I.fetched(lines), msgid), sent, msg)

def sent_copy.matches(
  +uids: List<&2, U32>,
  +sent: String,
  msgid: String,
  msg: String
) -> IO(String):
  match uids:
    case Nil{}:
      sent_copy.run(sent, msg)
    case h <> t:
      do IO<String>:
        r : Run() <- imap_run(Ops.plan_headers(sent, uids))
        sent_copy.headers(r, sent, msgid, msg)

def sent_copy.search(r: Run(), sent: String, msgid: String, msg: String) -> IO(String):
  match r:
    case Fail{m}:
      pure_str("failed: " ++ Policy.error_message(m))
    case Done{lines}:
      sent_copy.matches(I.search_uids(lines), sent, msgid, msg)

def sent_copy.folder(f: Fs(), +msgid: String, msg: String) -> IO(String):
  match f:
    case Fail{m}:
      pure_str("failed: " ++ Policy.error_message(m))
    case Done{Policy.Folders{fs, drafts, trash, sent, junk, archive}}:
      match sent:
        case None{}:
          pure_str(
            "not saved: no unique selectable Sent folder: configure MAILBEND_SENT_FOLDER")
        case Some{+s}:
          do IO<String>:
            r : Run() <- imap_run(Ops.plan_search(s, [I.KHeader{"Message-ID", msgid}]))
            sent_copy.search(r, s, msgid, msg)

def sent_copy.folders(r: Run(), msgid: String, msg: String) -> IO(String):
  match r:
    case Fail{m}:
      pure_str("failed: " ++ Policy.error_message(m))
    case Done{lines}:
      do IO<String>:
        f : Fs() <- folders_io(lines)
        sent_copy.folder(f, msgid, msg)

# What became of the Sent copy of the message `msgid`, as `sent_copy` says it.
def sent_copy(msgid: String, msg: String) -> IO(String):
  do IO<String>:
    r : Run() <- imap_run(Ops.plan_probe())
    sent_copy.folders(r, msgid, msg)

# The daily limit
# ---------------

# With MAILBEND_MAX_SENDS_PER_DAY, each send first reserves one place in
# the day's count (UTC), kept by mailbend-attach in `<state dir>/sends`,
# which no tool reads or writes. The reservation comes before SMTP, so a
# send that then fails or times out still counts, and a count that cannot
# be read refuses the send.

def limit_reached(limit: U32) -> String:
  "the daily send limit is reached: MAILBEND_MAX_SENDS_PER_DAY allows " ++ U32.show(limit) ++
    " per day (UTC)"

# The helper's answer, "ok <n>" or "full <n>", as a problem.
def reservation.answer(+out: String, limit: U32) -> String:
  Bool.pick(String, String.starts_with(out, "ok "), "",
    Bool.pick(String, String.starts_with(out, "full "), limit_reached(limit),
      "mailbend-attach gave an unexpected count"))

# Why the reservation refuses the send ("" when it may go).
def reservation(p: Policy.Proc, limit: U32) -> String:
  match p:
    case Policy.ProcOk{code, out, err}:
      match code:
        case 0:
          reservation.answer(String.trim(out), limit)
        case _:
          "cannot count this send for MAILBEND_MAX_SENDS_PER_DAY: " ++ attach_msg(err)
    case _:
      "cannot run mailbend-attach: " ++ Policy.proc_failure(p)

def reserve.run(helper: String, dir: String, +limit: U32, day: String) -> IO(String):
  match helper:
    case SCon{'/', t}:
      do IO<String>:
        p : Policy.Proc <-
          Helper.run(helper, "mailbend-attach", ["count", dir, U32.show(limit), day], "", 4096, 60000)
        return reservation(p, limit)
    case _:
      pure_str(helper_refusal("MAILBEND_ATTACH_HELPER", "mailbend-attach"))

def reserve.dir(+dir: String, limit: U32, day: String) -> IO(String):
  match dir:
    case SNil{}:
      pure_str("MAILBEND_MAX_SENDS_PER_DAY needs a state directory: set MAILBEND_STATE_DIR " ++
        "(or HOME)")
    case _:
      do IO<String>:
        helper : String <- env_or("MAILBEND_ATTACH_HELPER", "")
        reserve.run(helper, dir, limit, day)

# Why the daily limit refuses this send ("" when it may go, or there is no
# limit).
def reserve(+limit: U32, dir: String, day: String) -> IO(String):
  match limit:
    case 0:
      pure_str("")
    case _:
      reserve.dir(dir, limit, day)

# Sending
# -------

# What a sent message reports: its Message-ID and recipient count; and, with
# `save`, the copy to keep in Sent, which keeps the Bcc header as a saved
# draft does. The copy is composed only once the send has succeeded.
type Sent is Data:
  Sent{msgid: String, rcpts: U32, save: Bool, copy: M.Draft, boundary: String}

def send_allowed.copy(o: Policy.Out, save: Bool, msgid: String, copy: M.Draft, boundary: String) ->
  IO(Policy.Out):
  match o save:
    case Policy.Ok{j} True{}:
      do IO<Policy.Out>:
        c : String <- sent_copy(msgid, M.compose(copy, boundary))
        return with_fields(Policy.Ok{j}, [J.kv("sent_copy", J.str(c))])
    case Policy.Ok{j} False{}:
      pure_out(Policy.Ok{j})
    case _ _:
      pure_out(o)

# An SMTP-accepted message's result, with what became of its Sent copy.
def send_allowed.fin(o: Policy.Out, s: Sent) -> IO(Policy.Out):
  Sent{+msgid, n, save, copy, boundary} = s
  send_allowed.copy(sent_out(o, msgid, n), save, msgid, copy, boundary)

def send_allowed.if(problem: String, envelope: String, s: Sent) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(send_not_attempted(Policy.Err{SCon{h, t} ++ "; nothing was sent"}))
    case SNil{}:
      do IO<Policy.Out>:
        o : Policy.Out <- smtp_run(envelope)
        send_allowed.fin(o, s)

def unlisted_msg(refused: List<&2, String>) -> String:
  "MAILBEND_ALLOWED_RECIPIENTS does not allow sending to " ++ String.join(refused, ", ") ++
    "; nothing was sent"

def send_allowed.clock(
  clock: Result<&2, &2, String, U32>,
  envelope: String,
  limit: U32,
  dir: String,
  s: Sent
) -> IO(Policy.Out):
  match clock:
    case Fail{problem}:
      send_allowed.if(problem, envelope, s)
    case Done{secs}:
      do IO<Policy.Out>:
        problem : String <- reserve(limit, dir, M.iso_date(secs))
        send_allowed.if(problem, envelope, s)

# The send counts against the UTC day read just before its reservation,
# after the gates, which may take a while.
def send_allowed.run(envelope: String, limit: U32, dir: String, s: Sent) -> IO(Policy.Out):
  do IO<Policy.Out>:
    secs : U32 <- now_seconds()
    send_allowed.clock(clock_checked(secs), envelope, limit, dir, s)

# A message ready to send once the gates pass it: the bare sender and
# recipients, the message, the allowlist and daily limit it goes under,
# what its result reports, and its dry run.
type Ready is Data:
  SendReady{
    from: String,
    rcpts: List<&2, String>,
    msg: String,
    allow: List<&2, String>,
    limit: U32,
    dir: String,
    sent: Sent,
    dry: Bool,
    preview: Preview
  }

# Why a send got no envelope: the gates blocked it (`blocked` says why), or
# else the allowlist refused a recipient.
def send_refused(
  blocked: String,
  allow: List<&2, String>,
  rcpts: List<&2, String>,
  report: List<&2, J.Json>
) -> Policy.Out:
  match blocked:
    case SNil{}:
      Policy.Err{unlisted_msg(S.refused(allow, rcpts))}
    case SCon{h, t}:
      gate_blocked(SCon{h, t} ++ "; nothing was sent (mail_save_draft can still save it as a " ++
        "draft)", report)

# The send itself: only an envelope lets it go, and only then is a place in
# the daily count reserved. A dry run reserves none and shows what the
# envelope is built from. `report` is what the enabled gates found.
def send_allowed(
  envelope: Maybe<&2, String>,
  blocked: String,
  report: List<&2, J.Json>,
  r: Ready
) -> IO(Policy.Out):
  match envelope:
    case None{}:
      SendReady{from, rcpts, msg, allow, limit, dir, s, dry, p} = r
      pure_out(send_not_attempted(send_refused(blocked, allow, rcpts, report)))
    case Some{e}:
      SendReady{from, rcpts, msg, allow, limit, dir, s, dry, p} = r
      do IO<Policy.Out>:
        o : Policy.Out <- preview_or_run(dry, p, send_allowed.run(e, limit, dir, s))
        return with_fields_first(o, report)

# The send once the gates have decided: the envelope comes only from
# Jev.outbound_checked, which gives S.outbound's only when the secret scan
# is Clean and Jev is off or vetoed nothing.
def send_checked(
  +scan: Secrets.Scan,
  +g: Jev.Gate,
  report: List<&2, J.Json>,
  +r: Ready
) -> IO(Policy.Out):
  SendReady{from, rcpts, msg, allow, l, dr, s, y, p} = r
  send_allowed(Jev.outbound_checked(scan, allow, g, rcpts, from, msg),
    Jev.blocked_reason(scan, g), report, r)

# The secret scan's result field.
def scan_kvs(s: Secrets.Scan) -> List<&2, J.Json>:
  [J.kv("secret_scan", J.str(Secrets.scan_name(s)))]

# With Jev on, a send reports the secret scan's result and Jev's decision.
def send_decided(+scan: Secrets.Scan, d: Jev.Decision, r: Ready) -> IO(Policy.Out):
  Jev.Decision{g, report} = d
  send_checked(scan, g, List.append(&2, J.Json, scan_kvs(scan), report), r)

def outgoing_answered(
  a: Asked,
  c: Jev.Content,
  strict: Jev.Strictness,
  outgoing: Jev.Outgoing,
  vs: List<&2, Jev.Veto>,
  whole: Jev.Completeness
) -> Jev.Decision:
  match a:
    case AskAnswered{body}:
      Jev.outgoing_decision_for(c, strict, outgoing, vs, whole, body)
    case AskRefused{m}:
      Jev.undecided(c, m)
    case AskFailed{m}:
      Jev.undecided(c, m)
    case AskNotSent{m}:
      Jev.undecided(c, m)

# Asks Jev the veto questions `vs` about a message the secret scan passed,
# with the text `t` it may see of it.
def send_ask(
  t: Jev.Text,
  +c: Jev.Content,
  +o: Jev.Outgoing,
  +vs: List<&2, Jev.Veto>,
  r: Ready
) -> IO(Policy.Out):
  do IO<Policy.Out>:
    strict : Jev.Strictness <- configured_strictness()
    mask : Bool <- otp_jev()
    +questions : List<&2, J.Json> = Jev.outgoing_questions(o, vs)
    +built : Result<&2, &2, String, Jev.OutgoingInput> = Jev.prepare_outgoing(mask, c, o, questions, t)
    a : Asked <- ask_outgoing(built, questions)
    send_decided(Secrets.Clean{}, outgoing_answered(a, c, strict, o, vs, outgoing_whole(built)), r)

# Jev is asked only about a message the local secret scan passed.
def send_scanned(
  scan: Secrets.Scan,
  +c: Jev.Content,
  o: Jev.Outgoing,
  vs: List<&2, Jev.Veto>,
  text: String,
  r: Ready
) -> IO(Policy.Out):
  match scan:
    case Secrets.Clean{}:
      send_ask(Jev.outgoing_text(c, text), c, o, vs, r)
    case _:
      send_decided(scan, Jev.undecided(c, "Jev was not asked: the local secret scan blocked " ++
        "the send"), r)

def attach_names(atts: List<&2, M.Attach>) -> List<&2, String>:
  match atts:
    case Nil{}:
      []
    case M.Attach{name, ctype, data} <> t:
      name <> attach_names(t)

# The header fields Jev may see of an outgoing message.
def outgoing_fields(
  from: String,
  to: List<&2, String>,
  cc: List<&2, String>,
  bcc: List<&2, String>,
  subject: String
) -> List<&2, M.Hdr>:
  [
    M.Hdr{"from", from},
    M.Hdr{"to", String.join(to, ", ")},
    M.Hdr{"cc", String.join(cc, ", ")},
    M.Hdr{"bcc", String.join(bcc, ", ")},
    M.Hdr{"subject", subject}
  ]

# The secret scan reads the header fields Jev may see, the In-Reply-To
# and References a caller may give, the body and the attachments.
def send_jev.put(
  refused: List<&2, String>,
  c: Jev.Content,
  w: Want,
  from: String,
  r: Ready
) -> IO(Policy.Out):
  match refused:
    case Nil{}:
      Want{to, cc, bcc, subject, +text, irt, refs, +atts, draft, dry, +about, jev, quote} = w
      +fields = outgoing_fields(from, to, cc, bcc, subject)
      scan = Secrets.secret_scan.quoted(List.append(&2, M.Hdr, fields,
        [M.Hdr{"in-reply-to", irt}, M.Hdr{"references", refs}]), text, atts, quote)
      send_scanned(scan, c, Jev.Outgoing{fields, attach_names(atts), about},
        Jev.outgoing_vetoes(about), text, r)
    case h <> t:
      pure_out(send_not_attempted(Policy.Err{unlisted_msg(h <> t)}))

# With Jev on, a send passes the allowlist, then the local secret scan of
# its content, then Jev's veto questions, before its envelope is built.
def send_jev(c: Jev.Content, w: Want, from: String, +r: Ready) -> IO(Policy.Out):
  SendReady{f, rcpts, m, allow, l, dr, s, y, p} = r
  send_jev.put(S.refused(allow, rcpts), c, w, from, r)

def send_local(on: Bool, w: Want, from: String, r: Ready) -> IO(Policy.Out):
  match on:
    case False{}:
      send_checked(Secrets.Clean{}, Jev.JevOff{}, [], r)
    case True{}:
      Want{to, cc, bcc, subject, text, irt, refs, atts, draft, dry, about, jev, quote} = w
      fields = outgoing_fields(from, to, cc, bcc, subject)
      +scan = Secrets.secret_scan.quoted(List.append(&2, M.Hdr, fields,
        [M.Hdr{"in-reply-to", irt}, M.Hdr{"references", refs}]), text, atts, quote)
      send_checked(scan, Jev.JevOff{}, scan_kvs(scan), r)

def send_gated(jev: Jev.Switch, scan: Bool, w: Want, from: String, r: Ready) -> IO(Policy.Out):
  match jev:
    case Jev.Off{}:
      send_local(scan, w, from, r)
    case Jev.On{c}:
      send_jev(c, w, from, r)

def send_with(cfg: Sends(), +w: Want, +from: String, +st: Stamp) -> IO(Policy.Out):
  match cfg:
    case Fail{m}:
      pure_out(Policy.Err{"configuration error: " ++ m})
    case Done{Sending{+save, allow, limit, dir, scan}}:
      +d = draft_of(w, from, st, False{})
      +rcpts = specs(all_rcpts(w))
      +sender = M.addr_spec(from)
      +msg = M.compose(d, boundary_of(st))
      send_gated(want_jev(w), scan, w, from, SendReady{sender, rcpts, msg, allow, limit, dir,
        Sent{msgid_of(d), U32.from_nat(List.length(&2, String, rcpts)), save,
          draft_of(w, from, st, True{}), boundary_of(st)},
        is_dry(w), SmtpPreview{sender, rcpts, msg, save}})

def deliver_as(draft: Bool, +w: Want, +from: String, +st: Stamp) -> IO(Policy.Out):
  match draft:
    case True{}:
      +d = draft_of(w, from, st, True{})
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_probe())
        draft_folder(r, M.compose(d, boundary_of(st)), msgid_of(d), is_dry(w))
    case False{}:
      do IO<Policy.Out>:
        cfg : Sends() <- sending()
        send_with(cfg, w, from, st)

def deliver(+w: Want, from: String, st: Stamp) -> IO(Policy.Out):
  deliver_as(is_draft(w), w, from, st)

def recipient_problem(+w: Want) -> String:
  +rcpts = all_rcpts(w)
  Bool.pick(String, Bool.not(M.all_addrs_ok(rcpts)),
    "every recipient must be an address like name@example.com or " ++
      "\"Name <name@example.com>\"",
    Bool.pick(String, List.is_empty(&2, String, rcpts) && Bool.not(is_draft(w)),
      "at least one recipient (to, cc or bcc) is needed", ""))

def deliver_stamped(w: Want, from: String, st: Result<&2, &2, String, Stamp>) -> IO(Policy.Out):
  match st:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{s}:
      deliver(w, from, s)

def check_want.checked(problem: String, code: Maybe<&2, Policy.ErrorCode>)
  -> Result<&2, &2, Policy.Out, Unit>:
  match problem:
    case SNil{}:
      Done{Unit{}}
    case SCon{h, t}:
      match code:
        case Some{c}:
          Fail{Policy.error(SCon{h, t}, c)}
        case None{}:
          Fail{Policy.Err{SCon{h, t}}}

def recipient_error_code(w: Want, from_original: Bool) -> Policy.ErrorCode:
  Want{to, cc, bcc, s, x, i, r, a, d, y, o, j, _} = w
  Bool.pick(Policy.ErrorCode, from_original && M.all_addrs_ok(bcc),
    Policy.Unclassified{}, Policy.InvalidArgument{})

def check_want(+w: Want, +from: String, from_original: Bool) -> Result<&2, &2, Policy.Out, Unit>:
  do Result<&2, &2, Policy.Out, Unit>:
    sender_ok : Unit <- check_want.checked(
      Bool.pick(String, M.addr_ok(from), "", "MAILBEND_EMAIL is not a valid address"), None{})
    recipients_ok : Unit <- check_want.checked(recipient_problem(w),
      Some{recipient_error_code(w, from_original)})
    check_want.checked(hidden_problem(hidden_check(w, from)), None{})

def with_atts.if(check: Result<&2, &2, Policy.Out, Unit>, w: Want, from: String) -> IO(Policy.Out):
  match check:
    case Fail{o}:
      pure_out(o)
    case Done{_}:
      do IO<Policy.Out>:
        st : Result<&2, &2, String, Stamp> <- stamp()
        deliver_stamped(w, from, st)

def with_atts.want(+w: Want, +from: String, from_original: Bool) -> IO(Policy.Out):
  do IO<Policy.Out>:
    o : Policy.Out <- with_atts.if(check_want(w, from, from_original), w, from)
    return with_fields_first(o, hidden_fields(w, from))

def with_atts(
  a: Attachments(),
  to: List<&2, String>,
  cc: List<&2, String>,
  bcc: List<&2, String>,
  subject: String,
  text: String,
  irt: String,
  refs: String,
  draft: Bool,
  dry: Bool,
  from_original: Bool,
  about: Jev.Context,
  jev: Jev.Switch,
  quote: Maybe<&2, Secrets.Quote>
) -> IO(Policy.Out):
  match a:
    case Fail{m}:
      pure_out(m)
    case Done{xs}:
      do IO<Policy.Out>:
        from : String <- env_or("MAILBEND_EMAIL", "")
        with_atts.want(Want{to, cc, bcc, subject, text, irt, refs, xs, draft, dry, about, jev, quote},
          from, from_original)

# Composes from the common arguments: to, cc, bcc, subject, body,
# in_reply_to, references and attachments ([{path, filename?, content_type?}]).
def t_compose.run(+args: J.Json, draft: Bool, jev: Jev.Switch) -> IO(Policy.Out):
  do IO<Policy.Out>:
    rs : List<&2, Attachment()> <- atts_read(attachments_arg(args))
    with_atts(atts_collect(rs), strs_arg(args, "to"), strs_arg(args, "cc"),
      strs_arg(args, "bcc"), Policy.str_arg(args, "subject", ""), Policy.str_arg(args, "body", ""),
      Policy.str_arg(args, "in_reply_to", ""), Policy.str_arg(args, "references", ""), draft,
        dry_arg(args), False{},
      Jev.Fresh{}, jev, None{})

def t_compose.if(problem: String, args: J.Json, draft: Bool, jev: Jev.Switch) -> IO(Policy.Out):
  match problem:
    case SNil{}:
      t_compose.run(args, draft, jev)
    case SCon{h, t}:
      pure_out(invalid_argument(SCon{h, t}))

def t_compose(+args: J.Json, draft: Bool, jev: Jev.Switch) -> IO(Policy.Out):
  t_compose.if(hidden_problem(caller_hidden(args, False{})), args, draft, jev)

# Reply and forward
# -----------------

type SubjectHead is Data:
  SubjectPrefix{rest: String}
  SubjectTag{tag: String, rest: String}
  SubjectText{text: String}

def prefixed.known(token: String) -> Bool:
  C.is_in(token, ["re", "fwd", "fw", "aw", "wg", "sv", "vb", "vs", "vl", "ref", "tr",
    "r", "rif", "i", "rv", "res", "enc", "odp", "pd", "ynt", "ilt", "回复", "转发"])

def prefixed.colon(ok: Bool, s: String, original: String) -> SubjectHead:
  match ok s:
    case True{} SCon{':', t}:
      SubjectPrefix{t}
    case True{} SCon{'：', t}:
      SubjectPrefix{t}
    case _ _:
      SubjectText{original}

def prefixed.counter(s: String, close: Char, valid: Bool, original: String) -> SubjectHead:
  match s valid:
    case SCon{']', t} True{}:
      prefixed.colon(Char.is_eq(close, ']'), t, original)
    case SCon{')', t} True{}:
      prefixed.colon(Char.is_eq(close, ')'), t, original)
    case SCon{c, t} True{}:
      prefixed.counter(t, close, Char.is_digit(c), original)
    case _ _:
      SubjectText{original}

def prefixed.counted(ok: Bool, s: String, close: Char, original: String) -> SubjectHead:
  match ok s:
    case True{} SCon{c, t}:
      prefixed.counter(t, close, Char.is_digit(c), original)
    case _ _:
      SubjectText{original}

def prefixed.lower(+c: Char) -> Char:
  Bool.pick(Char, Char.is_eq(c, 'İ'), 'i', Char.to_lower(c))

def prefixed.token(s: String, left: Nat, token: String, original: String) -> SubjectHead:
  match s left:
    case SCon{':', t} _:
      prefixed.colon(prefixed.known(String.reverse(token)), SCon{':', t}, original)
    case SCon{'：', t} _:
      prefixed.colon(prefixed.known(String.reverse(token)), SCon{'：', t}, original)
    case SCon{'[', t} _:
      prefixed.counted(prefixed.known(String.reverse(token)), t, ']', original)
    case SCon{'(', t} _:
      prefixed.counted(prefixed.known(String.reverse(token)), t, ')', original)
    case SCon{c, t} 1n+n:
      prefixed.token(t, n, SCon{prefixed.lower(c), token}, original)
    case _ _:
      SubjectText{original}

def prefixed.tag(s: String, rev: String, original: String) -> SubjectHead:
  match s:
    case SCon{']', t}:
      SubjectTag{String.reverse(SCon{']', rev}), t}
    case SCon{'[', t}:
      SubjectText{original}
    case SCon{c, t}:
      prefixed.tag(t, SCon{c, rev}, original)
    case SNil{}:
      SubjectText{original}

def prefixed.head(+s: String) -> SubjectHead:
  match s:
    case SCon{'[', t}:
      prefixed.tag(t, "[", s)
    case _:
      prefixed.token(s, 3n, "", s)

def prefixed.go(left: Nat, head: SubjectHead, +tags: List<&2, String>, count: U32) ->
  String & U32:
  match left head:
    case 1n+n SubjectPrefix{rest}:
      prefixed.go(n, prefixed.head(String.trim_start(rest)), tags, (count + 1 : U32))
    case 1n+n SubjectTag{tag, rest}:
      prefixed.go(n, prefixed.head(String.trim_start(rest)), tag <> tags, count)
    case _ SubjectText{+s}:
      gap = Bool.pick(String, List.is_empty(&2, String, tags) || String.is_empty(s), "", " ")
      (String.join(List.reverse(&2, String, tags), " ") ++ gap ++ s, count)
    case 0n _:
      ("", 0)

def prefixed.fin(+p: String, +original: String, result: String & U32) -> String:
  match result:
    case (s, 0):
      p ++ " " ++ original
    case (s, 1):
      Bool.pick(String, String.starts_with(original, p ++ " "), original, p ++ " " ++ s)
    case (s, n):
      p ++ " " ++ s

def prefixed(p: String, +subject: String) -> String:
  prefixed.fin(p, subject,
    prefixed.go(String.length(subject), prefixed.head(String.trim_start(subject)), [], 0))

def quote_lines(ls: List<&2, String>) -> String:
  match ls:
    case Nil{}:
      ""
    case l <> t:
      "> " ++ l ++ "\n" ++ quote_lines(t)

# Match the line boundaries that a rendered quote may display, including
# Unicode separators. Normalize only quoting, preserving read projections.
def quote_text.boundary(+u: U32) -> Bool:
  C.between(u, 10, 13) || C.between(u, 28, 30) || U32.is_eq(u, 133)
    || U32.is_eq(u, 8232) || U32.is_eq(u, 8233)

def quote_text.lines(s: String, out: String) -> String:
  match s:
    case SNil{}:
      String.reverse(out)
    case SCon{'\r', SCon{'\n', t}}:
      quote_text.lines(t, SCon{'\n', out})
    case SCon{+c, t}:
      quote_text.lines(t, SCon{Bool.pick(Char, quote_text.boundary(C.u(c)), '\n', c), out})

def quote_text(s: String) -> String:
  quote_lines(String.lines(quote_text.lines(s, "")))

# Header text copied into an attribution or forward note stays on one line.
def hdr_line(hs: List<&2, M.Hdr>, name: String) -> String:
  M.header_line(M.header(hs, name))

# An address as a comparison key: its addr-spec, lower-cased.
def spec_key(a: String) -> String:
  String.to_lower(M.addr_spec(a))

def spec_keys(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      spec_key(x) <> spec_keys(t)

# The addresses whose addr-spec is not in `seen` and not repeated, in order.
def fresh(xs: List<&2, String>, +seen: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case +x <> t:
      +k = spec_key(x)
      +repeated = C.is_in(k, seen)
      List.filter.put(String, x,
        fresh(t, Bool.pick(List<&2, String>, repeated, seen, k <> seen)), Bool.not(repeated))

# An address with its encoded words decoded and every ASCII byte kept (see
# M.labelled_text), so no charset label hides a character that an address
# check looks for.
def addr_text(raw: String) -> String:
  M.decode_words(raw, True{})

def reply_name_flags_same(before: M.Hidden, after: M.Hidden) -> Bool:
  M.Hidden{tag1, bidi1, zw1} = before
  M.Hidden{tag2, bidi2, zw2} = after
  U32.is_eq(tag1, tag2) && U32.is_eq(bidi1, bidi2) && U32.is_eq(zw1, zw2)

def decoded_addr.render(separate: Bool, raw_name: String, name: String, +suffix: String) -> String:
  match separate:
    case False{}:
      name ++ " " ++ suffix
    case True{}:
      +original_display = name ++ " "
      +original = original_display ++ suffix
      +display = M.header_line(raw_name) ++ " "
      +candidate = display ++ suffix
      +before = display_name(original)
      +after = display_name(candidate)
      Bool.pick(String, String.eq(M.display_part(original), original_display) &&
        String.eq(M.display_part(candidate), display) &&
        reply_name_flags_same(M.hidden_count(before), M.hidden_count(after)) &&
        U32.is_eq(M.refused_tags(before), M.refused_tags(after)), candidate, original)

def decoded_addr.if(angle: Bool, raw: String, +a: String) -> String:
  match angle:
    case True{}:
      +name = M.display_part(a)
      +suffix = String.drop(a, String.length(name))
      +raw_name = M.display_part(raw)
      # An encoded word can contain address syntax. Only decode the raw name
      # for display when its boundary agrees with the ASCII-preserving parse.
      separate = String.starts_with(suffix, "<") && String.contains(raw_name, "=?") &&
        Bool.not(M.replaced_words(raw_name)) &&
        String.eq(String.trim(addr_text(raw_name)), String.trim(name))
      decoded_addr.render(separate, raw_name, M.header_line.text(name), suffix)
    case False{}:
      a

def decoded_addr(+raw: String) -> String:
  +a = addr_text(raw)
  decoded_addr.if(String.contains(a, "<"), raw, a)

# Keep decoded source text intact for identity checks such as sender_in:
# a control character must still make that sender unverified.
def decoded(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      addr_text(x) <> decoded(t)

# Only recipient presentation uses sanitized display names.
def decoded_recipients(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      decoded_addr(x) <> decoded_recipients(t)

# The addresses of a header, split before RFC 2047 decoding (a decoded name
# may contain commas).
def hdr_addrs(hs: List<&2, M.Hdr>, name: String) -> List<&2, String>:
  decoded_recipients(M.addr_list(M.header(hs, name)))

def reply_to(+hs: List<&2, M.Hdr>) -> List<&2, String>:
  hdr_addrs(hs, Bool.pick(String, String.is_empty(M.header(hs, "reply-to")), "from", "reply-to"))

# Replies read only the first 256 KB of the original; when it is larger the
# quote says so instead of silently quoting a truncated copy.
def cut_note(cut: Bool) -> String:
  Bool.pick(String, cut,
    "> [the original is larger than 256 KB and only its start was read, so this quote may " ++
      "be incomplete]\n",
    "")

# A reply also says whether its quote covers the whole original: how many
# bytes of the original were read and quoted, and how large it is.
def quote_fields(cut: Bool, quoted: U32, size: U32) -> List<&2, J.Json>:
  [
    J.kv("quoted_original_truncated", J.bool(cut)),
    J.kv("quoted_bytes", J.num(quoted)),
    J.kv("original_bytes", J.num(size))
  ]

# With reply_all, the original's To and Cc, less me, the replied-to
# addresses and repeats.
def reply_cc(all: Bool, +hs: List<&2, M.Hdr>, me: String, replied: List<&2, String>) ->
  List<&2, String>:
  match all:
    case True{}:
      fresh(List.append(&2, String, hdr_addrs(hs, "to"), hdr_addrs(hs, "cc")),
        spec_key(me) <> spec_keys(replied))
    case False{}:
      []

def reply_original(+hs: List<&2, M.Hdr>, p: M.Parts, cut: Bool) -> String:
  "\n\nOn " ++ hdr_line(hs, "date") ++ ", " ++ hdr_line(hs, "from") ++
    " wrote:\n" ++ quote_text(M.readable_text(p)) ++ cut_note(cut)

def reply_clean(+hs: List<&2, M.Hdr>, p: M.Parts, cut: Bool, flowed: Bool, delsp: Bool) -> String:
  +text = M.readable_text(p)
  +packed = Fold.project(String.lines(text), flowed, delsp)
  "\n\nOn " ++ hdr_line(hs, "date") ++ ", " ++ hdr_line(hs, "from") ++
    " wrote:\n" ++ quote_text(Fold.shown_text(text, packed)) ++ cut_note(cut)

def reply_quoted(mode: String, +hs: List<&2, M.Hdr>, p: M.Parts, cut: Bool, flowed: Bool,
  delsp: Bool) -> String:
  match mode:
    case "none":
      ""
    case "clean":
      reply_clean(hs, p, cut, flowed, delsp)
    case _:
      reply_original(hs, p, cut)

def reply_body(args: J.Json, hs: List<&2, M.Hdr>, p: M.Parts, cut: Bool) -> String:
  Policy.str_arg(args, "body", "") ++ M.strip_tags(reply_quoted("full", hs, p, cut, False{}, False{}))

def strip_name_tags.if(+a: String, named: Bool) -> String:
  match named:
    case True{}:
      name = M.display_part(a)
      C.quoted(M.strip_tags(display_name(a))) ++ " " ++ String.drop(a, String.length(name))
    case False{}:
      a

def strip_name_tags(+a: String) -> String:
  strip_name_tags.if(a, Bool.not(U32.is_zero(M.refused_tags(display_name(a)))))

def strip_names(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      strip_name_tags(x) <> strip_names(t)

def removed_names(xs: List<&2, String>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      J.num(M.refused_tags(display_name(x))) <> removed_names(t)

def removed_fields(subject: String, text: String, to: List<&2, String>, cc: List<&2, String>) ->
  List<&2, J.Json>:
  [J.kv("removed_tags", J.obj([
    J.kv("subject", J.num(M.refused_tags(subject))),
    J.kv("body", J.num(M.refused_tags(text))),
    J.kv("to", J.arr(removed_names(to))), J.kv("cc", J.arr(removed_names(cc)))
  ]))]

def reply_want(
  +hs: List<&2, M.Hdr>,
  +p: M.Parts,
  +cut: Bool,
  quoted: U32,
  size: U32,
  +args: J.Json,
  me: String,
  about: Jev.Context,
  jev: Jev.Switch,
  +mode: String,
  flowed: Bool,
  delsp: Bool
) -> IO(Policy.Out):
  +replied = reply_to(hs)
  +to = fresh(replied, [])
  +cc = reply_cc(Policy.bool_arg(args, "reply_all", False{}), hs, me, replied)
  +raw_subject = hdr_line(hs, "subject")
  +subject = prefixed("Re:", M.strip_tags(raw_subject))
  +quoted_text = reply_quoted(mode, hs, p, cut, flowed, delsp)
  source = removed_fields(raw_subject, quoted_text, to, cc)
  do IO<Policy.Out>:
    rs : List<&2, Attachment()> <- atts_read(attachments_arg(args))
    o : Policy.Out <- with_atts(atts_collect(rs),
      strip_names(to),
      strip_names(cc),
      strs_arg(args, "bcc"),
      subject,
      Policy.str_arg(args, "body", "") ++ M.strip_tags(quoted_text),
      M.header(hs, "message-id"),
      String.trim(M.header(hs, "references") ++ " " ++ M.header(hs, "message-id")),
      Policy.bool_arg(args, "as_draft", False{}),
      dry_arg(args),
      True{},
      about,
      jev,
      Some{Secrets.Quoted{hdr_text(hs, "subject"), M.strip_tags(M.readable_text(p))}})
    return with_fields_first(with_fields(o, quote_fields(cut, quoted, size)), source)

def fwd_note(+hs: List<&2, M.Hdr>) -> String:
  "\n\n---------- Forwarded message ----------\nFrom: " ++ hdr_line(hs, "from") ++
    "\nDate: " ++ hdr_line(hs, "date") ++ "\nSubject: " ++ hdr_line(hs, "subject") ++
    "\nTo: " ++ hdr_line(hs, "to") ++ "\n"

def fwd_want(
  +hs: List<&2, M.Hdr>,
  +raw: String,
  +args: J.Json,
  about: Jev.Context,
  jev: Jev.Switch
) -> IO(Policy.Out):
  +raw_subject = hdr_line(hs, "subject")
  +subject = prefixed("Fwd:", M.strip_tags(raw_subject))
  +note = fwd_note(hs)
  source = removed_fields(raw_subject, note, [], [])
  do IO<Policy.Out>:
    rs : List<&2, Attachment()> <-
      atts_read_within(attachments_arg(args), (max_attachment() - C.byte_len(raw) : U32))
    o : Policy.Out <- with_atts(
      atts_cons(M.Attach{"forwarded-message.eml", "message/rfc822", raw}, atts_collect(rs)),
      strs_arg(args, "to"), strs_arg(args, "cc"), strs_arg(args, "bcc"),
      subject,
      Policy.str_arg(args, "body", "") ++ M.strip_tags(note),
      "", "", Policy.bool_arg(args, "as_draft", False{}), dry_arg(args), False{}, about, jev, None{})
    return with_fields_first(o, source)

def quote_known(+s: String) -> Bool:
  String.eq(s, "clean") || String.eq(s, "full") || String.eq(s, "none")

def quote_mode.if(ok: Bool, s: String) -> Result<&2, &2, String, String>:
  match ok:
    case True{}:
      Done{s}
    case False{}:
      Fail{"quote must be clean, full or none"}

def quote_mode.missing(m: Maybe<&2, J.Json>) -> Result<&2, &2, String, String>:
  match m:
    case None{}:
      Done{"clean"}
    case Some{J.JStr{+s}}:
      quote_mode.if(quote_known(s), s)
    case Some{_}:
      Fail{"quote must be clean, full or none"}

def quote_mode(args: J.Json) -> Result<&2, &2, String, String>:
  quote_mode.missing(J.get(args, "quote"))

def reply_flow.from(found: Bool & Bool, +hs: List<&2, M.Hdr>, +p: M.Parts, +cut: Bool,
  quoted: U32, size: U32, +args: J.Json, me: String, about: Jev.Context, jev: Jev.Switch,
  +mode: String) -> IO(Policy.Out):
  (flowed, delsp) = found
  reply_want(hs, p, cut, quoted, size, args, me, about, jev, mode, flowed, delsp)

def respond_reply(mode: Result<&2, &2, String, String>, too_big: Bool, size: U32, +body: String,
  args: J.Json, me: String, about: Jev.Context, jev: Jev.Switch) -> IO(Policy.Out):
  match mode:
    case Fail{m}:
      pure_out(Policy.error(m, Policy.InvalidArgument{}))
    case Done{q}:
      reply_flow.from(M.text_flow(body), body_headers(body), M.parts(body), too_big,
        C.byte_len(body), size, args, me, about, jev, q)

def respond_to(
  reply: Bool,
  too_big: Bool,
  size: U32,
  +body: String,
  +args: J.Json,
  me: String,
  about: Jev.Context,
  jev: Jev.Switch
) -> IO(Policy.Out):
  match reply:
    case True{}:
      respond_reply(quote_mode(args), too_big, size, body, args, me, about, jev)
    case False{}:
      match too_big:
        case True{}:
          pure_out(Policy.Err{"the original is larger than 25 MB and cannot be forwarded whole"})
        case False{}:
          fwd_want(body_headers(body), body, args, about, jev)

def respond_allowed(
  plan: Maybe<&2, Unit>, send: Unit -> IO(Policy.Out)
) -> IO(Policy.Out):
  match plan:
    case None{}:
      pure_out(Policy.Err{"MAILBEND_OTP=block requires every recipient of a sensitive " ++
        "reply or forward to be explicitly allowlisted"})
    case Some{unit}:
      send(unit)

def respond_sensitive(
  s: Result<&2, &2, String, List<&2, String>>, recipients: List<&2, String>,
  send: Unit -> IO(Policy.Out)
) -> IO(Policy.Out):
  match s:
    case Fail{why}:
      pure_out(Policy.Err{why})
    case Done{allow}:
      respond_allowed(Otp.compose_plan(Otp.explicitly_allowed(allow, recipients)), send)

def respond_otp.if(sensitive: Bool, recipients: List<&2, String>, send: Unit -> IO(Policy.Out)) ->
  IO(Policy.Out):
  match sensitive:
    case False{}:
      send(Unit{})
    case True{}:
      do IO<Policy.Out>:
        allow : String <- env_or("MAILBEND_ALLOWED_RECIPIENTS", "")
        respond_sensitive(allowlist(allow), recipients, send)

def respond_recipients(
  reply: Bool, +hs: List<&2, M.Hdr>, +args: J.Json, me: String
) -> List<&2, String>:
  match reply:
    case False{}:
      List.concat(&2, String, [strs_arg(args, "to"), strs_arg(args, "cc"), strs_arg(args, "bcc")])
    case True{}:
      +replied = reply_to(hs)
      cc = reply_cc(Policy.bool_arg(args, "reply_all", False{}), hs, me, replied)
      List.concat(&2, String, [strip_names(fresh(replied, [])), strip_names(cc), strs_arg(args, "bcc")])

def respond_otp(
  mode: Otp.Mode, +reply: Bool, +raw: String, +args: J.Json, me: String,
  send: Unit -> IO(Policy.Out)
) -> IO(Policy.Out):
  match mode:
    case Otp.Block{}:
      +hs = body_headers(raw)
      respond_otp.if(OtpRead.sensitive(hdr_text(hs, "subject"), M.message_leaves(raw)),
        specs(respond_recipients(reply, hs, args, me)), send)
    case _:
      send(Unit{})

# What a reply or forward answers, for the gates: the original's header
# facts, read only with Jev on.
def respond_context(jev: Jev.Switch, reply: Bool, all: Bool, m: I.Msg) -> Jev.Context:
  match jev:
    case Jev.Off{}:
      Jev.Fresh{}
    case Jev.On{c}:
      Jev.original_context(reply, all, Jev.whole_facts(m))

def phishing_original(c: Jev.Content, m: I.Msg, max: U32) -> Jev.Fetched:
  match c:
    case Jev.Headers{}:
      Jev.Fetched{Jev.whole_facts(m), Jev.MessageText{"", Jev.Complete{}}, 0}
    case Jev.Body{}:
      Screen.phishing_body(m, max)

def reply_screened.clean(scan: Secrets.Scan, +all: Bool, f: Jev.Fetched, text: String)
  -> Jev.Context:
  match scan f:
    case Secrets.Clean{} Jev.Fetched{facts, _, _}:
      Jev.ScreenReply{all, facts, text}
    case _ Jev.Fetched{facts, _, _}:
      Jev.Replying{all, Jev.with_sender_evidence(facts, Jev.NoSenderEvidence{})}

def reply_screened.prepare(+found: Jev.Fetched, mode: Jev.SenderMode, all: Bool) -> Jev.Context:
  Jev.Fetched{facts, excerpt, _} = found
  Jev.Facts{_, fields, _, _, _, _, _, _, _} = facts
  +text = Jev.escaped_prefix(Jev.text_shown(excerpt), 4096)
  reply_screened.clean(Secrets.secret_scan(fields, text, []), all,
    Jev.prepare_sender(mode, found), text)

def reply_screened.if(on: Bool, +c: Jev.Content, all: Bool, +m: I.Msg, max: U32)
  -> IO(Jev.Context):
  match on:
    case False{}:
      IO.pure(Jev.Context, respond_context(Jev.On{c}, True{}, all, m))
    case True{}:
      do IO<Jev.Context>:
        mode : Jev.SenderMode <- phishing_sender_mode()
        return reply_screened.prepare(phishing_original(c, m, max), mode, all)

def reply_screened(eligible: Bool, +jev: Jev.Switch, reply: Bool, all: Bool, +m: I.Msg, max: U32)
  -> IO(Jev.Context):
  match eligible jev:
    case True{} Jev.On{c}:
      do IO<Jev.Context>:
        on : Bool <- phishing_opted_in()
        reply_screened.if(on, c, all, m, max)
    case _ _:
      IO.pure(Jev.Context, respond_context(jev, reply, all, m))

def respond_screened(+reply: Bool, +size: U32, +max: U32, body: String, +args: J.Json,
  me: String, +jev: Jev.Switch, m: I.Msg) -> IO(Policy.Out):
  do IO<Policy.Out>:
    about : Jev.Context <- reply_screened(reply && Bool.not(Policy.bool_arg(args, "as_draft", False{})),
      jev, reply, Policy.bool_arg(args, "reply_all", False{}), m, max)
    respond_to(reply, U32.is_gt(size, max), size, body, args, me, about, jev)

# Optional post-acceptance marking
# -------------------------------

type Original is Data:
  Original{folder: String, uid: U32, uidv: U32}

type OriginalMark is Data:
  OriginalMarked{}
  OriginalNotMarked{reason: String}
  OriginalUnverified{reason: String}

def original_mark_requested(+args: J.Json, reply: Bool) -> Bool:
  reply && Policy.bool_arg(args, "mark_answered", False{}) &&
    Bool.not(Policy.bool_arg(args, "as_draft", False{}))

def original_request(+args: J.Json, reply: Bool) -> Maybe<&2, Original>:
  Bool.pick(Maybe<&2, Original>, original_mark_requested(args, reply) && Bool.not(dry_arg(args)),
    Some{Original{folder_arg(args), u32_arg(args, "uid", 0), uidv_arg(args)}}, None{})

def original_mark.fields(r: OriginalMark) -> List<&2, J.Json>:
  match r:
    case OriginalMarked{}:
      [J.kv("original_marked", J.bool(True{})),
       J.kv("original_mark_reason", J.str("answered_observed"))]
    case OriginalNotMarked{reason}:
      [J.kv("original_marked", J.bool(False{})), J.kv("original_mark_reason", J.str(reason))]
    case OriginalUnverified{reason}:
      [J.kv("original_marked", J.str("unverified")), J.kv("original_mark_reason", J.str(reason))]

def original_mark.flags(flags: Maybe<&2, List<&2, String>>) -> OriginalMark:
  match flags:
    case Some{fs}:
      Bool.pick(OriginalMark, I.has_attr(fs, "\\Answered"), OriginalMarked{},
        OriginalNotMarked{"answered_absent"})
    case None{}:
      OriginalUnverified{"original_not_observed"}

def original_mark.readback(complete: Bool, lines: List<&2, I.RLine>, uid: U32) -> OriginalMark:
  match complete:
    case True{}:
      original_mark.flags(last_flags(refresh_flags(I.replies(lines, 4)), uid, None{}))
    case False{}:
      OriginalUnverified{"mark_unverified"}

def original_mark.identity(now: Maybe<&2, U32>, want: U32) -> String:
  match now:
    case Some{n}:
      Bool.pick(String, U32.is_eq(n, want), "", "identity_changed")
    case None{}:
      ""

def original_mark.refusal(+lines: List<&2, I.RLine>, uidv: U32) -> String:
  first_of(Bool.pick(String, I.refused(lines, 1), "selection_refused", ""),
    first_of(Bool.pick(String, ok_at(lines, 1),
      original_mark.identity(positive(I.ok_code(I.replies(lines, 1), "UIDVALIDITY")), uidv), ""),
      first_of(Bool.pick(String, I.refused(lines, 2), "search_refused", ""),
        Bool.pick(String, I.refused(lines, 3), "store_refused", ""))))

def original_mark.transcript(
  problem: String, +lines: List<&2, I.RLine>, uid: U32, uidv: U32
) -> OriginalMark:
  match problem:
    case SCon{h, t}:
      OriginalNotMarked{SCon{h, t}}
    case SNil{}:
      original_mark.readback(ok_at(lines, 1) && ok_at(lines, 2) && ok_at(lines, 3) &&
        ok_at(lines, 4) && uidv_is(I.ok_code(I.replies(lines, 1), "UIDVALIDITY"), uidv), lines, uid)

def original_mark.result(p: Policy.Proc, original: Original) -> OriginalMark:
  match p:
    case Policy.ProcContractRefused{msg}:
      OriginalNotMarked{"local_refusal"}
    case Policy.ProcRefused{msg}:
      OriginalNotMarked{"helper_not_started"}
    case Policy.ProcFail{code, msg}:
      OriginalUnverified{"mark_unverified"}
    case Policy.ProcOk{code, out, err}:
      Original{folder, uid, +uidv} = original
      +lines = I.frame(out)
      original_mark.transcript(original_mark.refusal(lines, uidv), lines, uid, uidv)

def original_mark.if(accepted: Bool, out: Policy.Out, +original: Original) -> IO(Policy.Out):
  match accepted:
    case False{}:
      pure_out(out)
    case True{}:
      Original{folder, uid, uidv} = original
      do IO<Policy.Out>:
        p : Policy.Proc <- imap_proc(Ops.plan_answered(folder, uid, uidv))
        return with_fields(out, original_mark.fields(original_mark.result(p, original)))

def original_mark.after(out: Policy.Out, request: Maybe<&2, Original>) -> IO(Policy.Out):
  match out request:
    case Policy.Ok{+j} Some{original}:
      original_mark.if(String.eq(Policy.str_arg(j, "smtp_outcome", ""), "accepted") &&
        Policy.bool_arg(j, "sent", False{}), Policy.Ok{j}, original)
    case _ _:
      pure_out(out)

# Fetches the original (read-only, PEEK), then replies (mode 0) or
# forwards (mode 1).
def orig_msg(
  ms: List<&2, I.Msg>,
  +args: J.Json,
  mode: U32,
  +max: U32,
  +me: String,
  +jev: Jev.Switch,
  otp: Otp.Mode
) -> IO(Policy.Out):
  match ms:
    case Nil{}:
      pure_out(Policy.Err{
        "no message with UID " ++ U32.show(u32_arg(args, "uid", 0)) ++ " in " ++
          folder_arg(args)})
    case +m <> t:
      I.Msg{uid, flags, date, +size, headers, +body, _} = m
      +reply = U32.is_eq(mode, 0)
      original = original_request(args, reply)
      do IO<Policy.Out>:
        out : Policy.Out <- respond_otp(otp, reply, body, args, me,
          _ => respond_screened(reply, size, max, body, args, me, jev, m))
        original_mark.after(out, original)

def orig_found.if(
  stale: Bool,
  lines: List<&2, I.RLine>,
  +args: J.Json,
  mode: U32,
  max: U32,
  me: String,
  jev: Jev.Switch,
  otp: Otp.Mode
) -> IO(Policy.Out):
  match stale:
    case True{}:
      pure_out(Policy.error(stale_msg(), Policy.StaleUidValidity{}))
    case False{}:
      orig_msg(with_uid(I.fetched(lines), u32_arg(args, "uid", 0), True{}), args, mode, max,
        me, jev, otp)

# The original is used only if its folder still has the caller's
# UIDVALIDITY (checked in the same session that fetched it).
def orig_found(
  r: Run(),
  +args: J.Json,
  mode: U32,
  max: U32,
  me: String,
  jev: Jev.Switch,
  otp: Otp.Mode
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      orig_found.if(Bool.not(uidv_is(I.ok_code(lines, "UIDVALIDITY"), uidv_arg(args))), lines,
        args, mode, max, me, jev, otp)

def respond_request(+args: J.Json) -> String:
  Bool.pick(String, U32.is_zero(u32_arg(args, "uid", 0)),
    "\"uid\" (the message to answer) is required",
    Bool.pick(String, U32.is_zero(uidv_arg(args)), uidv_missing(), ""))

def t_respond.if(
  problem: String,
  +args: J.Json,
  mode: U32,
  +max: U32,
  jev: Jev.Switch,
  otp: Otp.Mode
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(invalid_argument(SCon{h, t}))
    case SNil{}:
      do IO<Policy.Out>:
        me : String <- env_or("MAILBEND_EMAIL", "")
        r : Run() <- imap_run(Ops.plan_get(folder_arg(args), u32_arg(args, "uid", 0), max))
        orig_found(r, args, mode, max, me, jev, otp)

def respond_check(+args: J.Json, reply: Bool) -> Result<&2, &2, String, Unit>:
  do Result<&2, &2, String, Unit>:
    request_ok : Unit <- Policy.checked(respond_request(args))
    caller_hidden(args, reply)

def t_respond(+args: J.Json, +mode: U32, jev: Jev.Switch, otp: Otp.Mode) -> IO(Policy.Out):
  t_respond.if(hidden_problem(respond_check(args, U32.is_eq(mode, 0))), args, mode,
    Bool.pick(U32, U32.is_eq(mode, 0), 262144, max_attachment()), jev, otp)

# Downloading attachments
# =======================

# Download settings
# -----------------

# Where mail_get_attachment saves files (MAILBEND_DOWNLOAD_DIR), what
# mailbend-attach keeps them apart from (MAILBEND_ATTACH_DIR, "" when unset,
# and the directories of PATH, which the helper no longer sees once it has
# dropped its environment), and the helper. Only downloads read them.
type Downloads is Data:
  Downloads{dir: String, attach_dir: String, path: String, helper: String}

# MAILBEND_DOWNLOAD_DIR: an absolute path; downloads are off without it.
def download_dir(+dir: String) -> Result<&2, &2, String, String>:
  match dir:
    case SNil{}:
      Fail{"downloads are disabled: set MAILBEND_DOWNLOAD_DIR to the directory attachments " ++
        "may be saved in"}
    case SCon{'/', t}:
      Done{dir}
    case _:
      Fail{"configuration error: MAILBEND_DOWNLOAD_DIR must be an absolute path"}

def downloads_of(
  dir: String,
  attach_dir: String,
  path: String,
  helper: String
) -> Result<&2, &2, String, Downloads>:
  do Result<&2, &2, String, Downloads>:
    d : String <- download_dir(dir)
    h : String <- helper_path(helper, "MAILBEND_ATTACH_HELPER", "mailbend-attach")
    return Downloads{d, attach_dir, path, h}

def downloads() -> IO(Result<&2, &2, String, Downloads>):
  do IO<Result<&2, &2, String, Downloads>>:
    dir : String <- env_or("MAILBEND_DOWNLOAD_DIR", "")
    attach_dir : String <- env_or("MAILBEND_ATTACH_DIR", "")
    path : String <- env_or("PATH", "")
    helper : String <- env_or("MAILBEND_ATTACH_HELPER", "")
    return downloads_of(dir, attach_dir, path, helper)

# mail_get_attachment
# -------------------

# Saves one attachment of a message as a new file in MAILBEND_DOWNLOAD_DIR.
# The message is read as mail_get reads it (EXAMINE, BODY.PEEK), whole and
# within the 25 MB that attachments may take. mailbend-attach, which holds
# no credentials, writes the file unnamed and names it only once it is
# complete, never replacing an existing file.

# What mail_get_attachment is asked: where to save, the message, which of
# its attachments (from 0, in mail_get's order), the file name to save it as
# ("" for the attachment's own), and whether only to show the file.
type Download is Data:
  Download{to: Downloads, folder: String, uid: U32, index: U32, filename: String,
    dry: Bool, uidv: Maybe<&2, U32>}

type SavedFile is Data:
  SavedFile{name: String, ctype: String, data: String, risks: List<&2, String>}

def index_arg(m: Maybe<&2, U32>) -> Result<&2, &2, String, U32>:
  match m:
    case Some{n}:
      Done{n}
    case None{}:
      Fail{"\"index\" must be a whole number from 0: the attachment's position in mail_get"}

def download_request(d: Downloads, +args: J.Json) -> Result<&2, &2, String, Download>:
  do Result<&2, &2, String, Download>:
    uid : U32 <- single_uid(uids_arg(args), "mail_get_attachment")
    index : U32 <- index_arg(J.as_u32(J.get(args, "index")))
    uidv : Maybe<&2, U32> <- read_uidv(J.get(args, "uidvalidity"))
    return Download{d, folder_arg(args), uid, index, Policy.str_arg(args, "filename", ""),
      dry_arg(args),
      uidv}

def whole_body.if(cut: Bool, body: String) -> Result<&2, &2, String, String>:
  match cut:
    case True{}:
      Fail{"the message is larger than 25 MB, so its attachments cannot be saved"}
    case False{}:
      Done{body}

# The fetched message's body, if it was read whole. A body that fills the
# whole fetch window may have been cut, whatever size the server reported.
def whole_body(ms: List<&2, I.Msg>, uid: U32, folder: String) -> Result<&2, &2, String, String>:
  match ms:
    case Nil{}:
      Fail{no_message(uid, folder)}
    case m <> t:
      I.Msg{id, flags, date, size, headers, +body, _} = m
      +max = max_attachment()
      whole_body.if(U32.is_gt(size, max) || U32.is_ge(C.byte_len(body), max), body)

def attachment_found(m: Maybe<&2, M.Attach>, index: U32) -> Result<&2, &2, String, M.Attach>:
  match m:
    case Some{a}:
      Done{a}
    case None{}:
      Fail{"the message has no attachment " ++ U32.show(index) ++
        " (mail_get lists them, counting from 0)"}

def save_as.put(+name: String, ctype: String, data: String, risks: List<&2, String>)
  -> Result<&2, &2, String, SavedFile>:
  match name:
    case SNil{}:
      Fail{"the attachment's file name has no usable characters: pass \"filename\""}
    case _:
      Done{SavedFile{name, ctype, data, risks}}

# The attachment under the name to save it as: `filename`, else its own
# name, made safe by M.local_name.
def save_as.mask(mask: Bool, +name: String, ctype: String, data: String, known: Map<&2, Bool>,
  risks: List<&2, String>) -> Result<&2, &2, String, SavedFile>:
  match mask:
    case False{}:
      save_as.put(name, ctype, data, risks)
    case True{}:
      evidence = OtpRead.scan_display(name, OtpRead.with_codes(known))
      save_as.put(M.local_name(Otp.redact_known(name, OtpRead.codes(evidence))), ctype, data, risks)

def save_as(a: M.Attach, +filename: String, mask: Bool, known: Map<&2, Bool>)
  -> Result<&2, &2, String, SavedFile>:
  M.Attach{+name, +ctype, data} = a
  wanted = Bool.pick(String, String.is_empty(filename), name, filename)
  save_as.mask(mask, M.local_name(wanted), ctype, data, known, Content.attachment(name, ctype))

def download_codes.body(+body: M.Parts, headers: List<&2, M.Hdr>, known: Map<&2, Bool>)
  -> Map<&2, Bool>:
  M.Parts{_, html, _} = body
  fields = Jev.field_kvs(Jev.fact_fields(headers, Jev.fact_names()))
  reading = J.obj(J.kv("text", J.str(M.readable_text(body))) <>
    J.kv("html", J.str(html)) <> fields)
  OtpRead.codes(OtpRead.collect(reading, "", OtpRead.with_codes(known)))

def download_codes.index(mask: Bool, +raw: String) -> Map<&2, Bool>:
  match mask:
    case False{}:
      Map.new(&2, Bool)
    case True{}:
      download_codes.body(M.parts_of(M.message_leaves(raw)), body_headers(raw), Map.new(&2, Bool))

type DownloadFile is Data:
  DownloadFile{part: M.Attach, codes: Map<&2, Bool>}

def attachment_in(lines: List<&2, I.RLine>, +uid: U32, folder: String,
  +index: U32, mask: Bool) -> Result<&2, &2, String, DownloadFile>:
  do Result<&2, &2, String, DownloadFile>:
    +body : String <- whole_body(with_uid(I.fetched(lines), uid, True{}), uid, folder)
    attachment : M.Attach <- attachment_found(M.attachment_at(body, index), index)
    return DownloadFile{attachment, download_codes.index(mask, body)}

def file_path(+dir: String, +name: String) -> String:
  Bool.pick(String, String.ends_with(dir, "/"), dir ++ name, dir ++ "/" ++ name)

# mailbend-attach's answer to a save, as the tool's result.
def saved_out(p: Policy.Proc, kvs: List<&2, J.Json>, caller_named: Bool) -> Policy.Out:
  match p:
    case Policy.ProcOk{0, out, err}:
      ok_obj(kvs)
    case Policy.ProcOk{code, out, err}:
      +msg = "cannot save the attachment: " ++ attach_msg(err)
      Bool.pick(Policy.Out, U32.is_eq(code, 3) && caller_named, invalid_argument(msg), Policy.Err{msg})
    case _:
      Policy.Err{"cannot run mailbend-attach: " ++ Policy.proc_failure(p)}

def download.run(d: Downloads, a: SavedFile, folder: String, uid: U32, caller_named: Bool)
  -> IO(Policy.Out):
  Downloads{+dir, attach_dir, path, helper} = d
  SavedFile{+name, ctype, +data, risks} = a
  do IO<Policy.Out>:
    p : Policy.Proc <- Helper.run(helper, "mailbend-attach",
      ["--file-refusal-status", "save", attach_dir, dir, name, U32.show(max_attachment()), path],
      data, 4096, 60000)
    return saved_out(p, Content.risk_fields(risks, [
      J.kv("folder", J.str(folder)),
      J.kv("uid", J.num(uid)),
      J.kv("filename", J.str(name)),
      J.kv("content_type", J.str(ctype)),
      J.kv("size", J.num(C.byte_len(data))),
      J.kv("path", J.str(file_path(dir, name)))
    ]), caller_named)

# The file a download saves: the attachment under its name in the directory.
def download.file(d: Downloads, a: SavedFile) -> Preview:
  Downloads{dir, attach_dir, path, helper} = d
  SavedFile{name, ctype, data, risks} = a
  FilePreview{file_path(dir, name), data, risks}

def download.put_named(
  r: Result<&2, &2, String, SavedFile>,
  +d: Downloads,
  folder: String,
  uid: U32,
  dry: Bool,
  +caller_named: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{+m}:
      pure_out(Bool.pick(Policy.Out, caller_named, invalid_argument(m), Policy.Err{m}))
    case Done{+a}:
      preview_or_run(dry, download.file(d, a), download.run(d, a, folder, uid, caller_named))

def download.put(r: Result<&2, &2, String, DownloadFile>, d: Downloads,
  folder: String, uid: U32, dry: Bool, +filename: String, mask: Bool) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{DownloadFile{a, known}}:
      download.put_named(save_as(a, filename, mask, known), d, folder, uid, dry,
        Bool.not(String.is_empty(filename)))

def download.fetched(r: Run(), q: Download, +mask: Bool) -> IO(Policy.Out):
  match r:
    case Fail{e}:
      pure_out(Policy.CodedErr{e})
    case Done{lines}:
      Download{d, +folder, +uid, index, filename, dry, uidv} = q
      download.put(attachment_in(lines, uid, folder, index, mask), d, folder, uid, dry,
        filename, mask)

def download.fetch(+q: Download, mask: Bool) -> IO(Policy.Out):
  Download{d, folder, uid, index, filename, dry, +uidv} = q
  do IO<Policy.Out>:
    r : Run() <- imap_run(Ops.plan_get_checked(folder, uid, max_attachment(), uidv))
    download.fetched(checked_read(r, uidv), q, mask)

def download(r: Result<&2, &2, String, Download>, mask: Bool) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{q}:
      download.fetch(q, mask)

def download_codes.section_text(decoded: Maybe<&2, C.Decoded>, ct: String) -> String:
  match decoded:
    case None{}:
      ""
    case Some{C.Decoded{text, _}}:
      OtpRead.selected_text(text, Bool.pick(OtpRead.Field, String.eq(ct, "text/html"),
        OtpRead.Markup{}, OtpRead.BodyText{}))

def download_codes.prefix_body(allowed: Bool, capped: Bool, raw: String,
  headers: List<&2, M.Hdr>, known: Map<&2, Bool>) -> Map<&2, Bool>:
  match allowed:
    case False{}:
      known
    case True{}:
      leaves = Pair.fst(List<&2, M.Leaf>, Bool, M.inline_leaves.cut(raw, capped))
      download_codes.body(M.parts_of(leaves), headers, known)

def download_codes.prefix(prefix: Maybe<&2, String>, headers: List<&2, M.Hdr>, known: Map<&2, Bool>)
  -> Map<&2, Bool>:
  match prefix:
    case None{}:
      known
    case Some{+raw}:
      +limit = Ops.attachment_evidence_limit()
      +size = C.byte_len(String.take(raw, Nat.add(U32.to_nat(limit), 1n)))
      download_codes.prefix_body(U32.is_le(size, limit), U32.is_eq(size, limit), raw, headers, known)

def download_codes.section_message(ms: List<&2, I.Msg>, +ct: String, bytes: String,
  prefix: Maybe<&2, String>)
  -> Map<&2, Bool>:
  match ms:
    case Nil{}:
      Map.new(&2, Bool)
    case +m <> _:
      I.Msg{_, _, _, _, headers, _, _} = m
      +media = M.main_value(ct)
      readable = part_get.decoded(String.starts_with(media, "text/"), ct, bytes)
      known = Jev.fact_codes(Jev.facts_of(m), download_codes.section_text(readable, media),
        Map.new(&2, Bool))
      download_codes.prefix(prefix, M.headers(headers), known)

def download_codes.section(mask: Bool, reply: PartReply, +uid: U32, ct: String, bytes: String)
  -> Map<&2, Bool>:
  match mask:
    case False{}:
      Map.new(&2, Bool)
    case True{}:
      PartReply{messages, values} = reply
      download_codes.section_message(part_metadata.filter(messages, uid), ct, bytes,
        part_values(values, uid, "BODY[]<0>"))

def part_download.attach(r: Result<&2, &2, String, PartReply>, +p: Part.Part,
  +uid: U32, mask: Bool) -> Result<&2, &2, String, DownloadFile>:
  Part.Part{+path, +ct, +cd, +encoding, +size} = p
  do Result<&2, &2, String, DownloadFile>:
    +reply : PartReply <- r
    part : SectionBytes <- part_prepared.read(reply, uid, Part.Part{path, ct, cd, encoding, size},
      max_attachment())
    +bytes : String = section_bytes(part)
    known : Map<&2, Bool> = download_codes.section(mask, reply, uid, ct, bytes)
    return DownloadFile{M.Attach{M.file_name(ct, cd), M.main_value(ct), bytes}, known}

def part_download.fetch(r: Result<&2, &2, Policy.ToolError, Part.Part>, d: Downloads,
  +folder: String, +uid: U32, +uidv: U32, filename: String, dry: Bool, +mask: Bool)
  -> IO(Policy.Out):
  match r:
    case Fail{why}:
      pure_out(Policy.Err{Policy.error_message(why)})
    case Done{+p}:
      do IO<Policy.Out>:
        lines : Run() <- imap_run(Bool.pick(List<&2, I.Cmd>, mask,
          Ops.plan_part_download(folder, uid, uidv, Part.path(p), max_attachment()),
          Ops.plan_part(folder, uid, uidv, Part.path(p), max_attachment())))
        reply : Result<&2, &2, String, PartReply> = Policy.plain_result(PartReply,
          part_prepare(lines, uidv))
        download.put(part_download.attach(reply, p, uid, mask), d, folder, uid, dry,
          filename, mask)

type PartDownload is Data:
  PartDownload{downloads: Downloads, uid: U32}

def part_download.request(d: Downloads, +args: J.Json)
  -> Result<&2, &2, String, PartDownload>:
  do Result<&2, &2, String, PartDownload>:
    uid : U32 <- single_uid(uids_arg(args), "mail_get_attachment")
    Part.check(Bool.not(U32.is_zero(uidv_arg(args))), uidv_missing())
    return PartDownload{d, uid}

def part_download(r: Result<&2, &2, String, PartDownload>, +args: J.Json, mask: Bool)
  -> IO(Policy.Out):
  match r:
    case Fail{why}:
      pure_out(invalid_argument(why))
    case Done{PartDownload{d, +uid}}:
      +folder = folder_arg(args)
      +uidv = uidv_arg(args)
      do IO<Policy.Out>:
        lines : Run() <- imap_run(Ops.plan_parts(folder, uid))
        part_download.fetch(part_discovered(lines, uid, uidv, Policy.str_arg(args, "section", "")),
          d, folder, uid, uidv, Policy.str_arg(args, "filename", ""), dry_arg(args), mask)

def t_get_attachment.if(whole: Bool, d: Downloads, +args: J.Json, mask: Bool) -> IO(Policy.Out):
  match whole:
    case True{}:
      download(download_request(d, args), mask)
    case False{}:
      part_download(part_download.request(d, args), args, mask)

def t_get_attachment.config(s: Result<&2, &2, String, Downloads>, +args: J.Json, mask: Bool)
  -> IO(Policy.Out):
  match s:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{d}:
      t_get_attachment.if(String.is_empty(Policy.str_arg(args, "section", "")), d, args, mask)

def t_get_attachment(+args: J.Json, mask: Bool) -> IO(Policy.Out):
  do IO<Policy.Out>:
    s : Result<&2, &2, String, Downloads> <- downloads()
    t_get_attachment.config(s, args, mask)

# Classifying with Jev
# ====================

# mail_classify
# -------------

# TypeSafe's choice takes at most 255 options, and one is the none key.
def option_limit() -> U32:
  254

# The arguments of a call: the folder, its UIDs (each once, ascending) and
# the caller's candidate folder names.
type Classify is Data:
  Classify{folder: String, uids: List<&2, U32>, candidates: List<&2, String>,
    uidv: Maybe<&2, U32>, within: Maybe<&2, String>, rank: Bool}

def options_problem(+n: Nat) -> String:
  Bool.pick(String, Nat.is_gt(n, U32.to_nat(option_limit())),
    "Jev chooses among at most " ++ U32.show(option_limit()) ++ " folders and candidates " ++
      "(TypeSafe takes 255 options, and one is \"none\"); there are " ++ Nat.show(n),
    "")

def candidate_note(c: String, +problem: String) -> String:
  Bool.pick(String, String.is_empty(problem), "", "candidate \"" ++ c ++ "\": " ++ problem)

def raw_candidates_problem(cs: List<&2, String>) -> String:
  match cs:
    case Nil{}:
      ""
    case +c <> t:
      first_of(candidate_note(c, raw_name_problem(c)), raw_candidates_problem(t))

# The count is checked first, so an overlong list is refused before its
# names are.
def classify_candidates(+cs: List<&2, String>) -> Result<&2, &2, String, List<&2, String>>:
  do Result<&2, &2, String, List<&2, String>>:
    counted : Unit <- Policy.checked(options_problem(List.length(&2, String, cs)))
    named : Unit <- Policy.checked(raw_candidates_problem(cs))
    return cs

def classify_request(+args: J.Json) -> Result<&2, &2, String, Classify>:
  do Result<&2, &2, String, Classify>:
    uids : List<&2, U32> <- jev_uids("mail_classify", uids_arg(args))
    cands : List<&2, String> <- classify_candidates(strs_arg(args, "candidates"))
    uidv : Maybe<&2, U32> <- read_uidv(J.get(args, "uidvalidity"))
    return Classify{folder_arg(args), uids, cands, uidv, J.as_str(J.get(args, "within")),
      Policy.bool_arg(args, "rank", False{})}

# The folders a message can be filed in: those that can be selected and
# are none MailBend relies on, nor inside one (as for mail_label).
def category_eligible(+g: Guard, +path: MailboxPath) -> Bool:
  MailboxPath{+name, _, _, attrs} = path
  Policy.selectable(attrs) && Bool.not(is_inbox(name) ||
    main_filing_path(guard_delim(g), String.to_lower(name), guard_reserved(g)) ||
    reserved_path_problem(g, guard_filing_roots(g), [path], True{}))

def category_names(+g: Guard, paths: List<&2, MailboxPath>) -> List<&2, String>:
  match paths:
    case Nil{}:
      []
    case +path <> t:
      MailboxPath{name, _, _, _} = path
      List.filter.put(String, name, category_names(g, t), category_eligible(g, path))

# The category folders, sorted.
def categories(+g: Guard) -> List<&2, String>:
  List.sort(~String, ~(a => b => String.is_le(a, b)), category_names(g, guard_paths(g)))

def candidate_paths(+g: Guard, names: List<&2, String>) -> List<&2, Jev.CategoryPath>:
  match names:
    case Nil{}:
      []
    case +name <> rest:
      Jev.CategoryPath{name, parent_of(creation_delimiter(g, name), name)} <>
        candidate_paths(g, rest)

type CategoryRoot is Data:
  CategoryRoot{name: String, delim: String}

def category_root(+name: String, fs: List<&2, I.Folder>) -> Maybe<&2, CategoryRoot>:
  match fs:
    case Nil{}:
      None{}
    case I.Folder{+listed, delim, _} <> rest:
      Bool.pick(Maybe<&2, CategoryRoot>, I.same_name(listed, name),
        Some{CategoryRoot{listed, delim}}, category_root(name, rest))

def subtree_member(scope: Maybe<&2, CategoryRoot>, name: String, delim: String) -> Bool:
  match scope:
    case None{}:
      True{}
    case Some{CategoryRoot{root, root_delim}}:
      Tree.subtree_member(root, root_delim, name, delim)

def listed_category_paths(
  +g: Guard, +scope: Maybe<&2, CategoryRoot>, paths: List<&2, MailboxPath>
) -> List<&2, Jev.CategoryPath>:
  match paths:
    case Nil{}:
      []
    case +path <> rest:
      MailboxPath{+name, +delim, parts, _} = path
      List.filter.put(Jev.CategoryPath, Jev.CategoryPath{name, String.join(init_of(parts), delim)},
        listed_category_paths(g, scope, rest),
        category_eligible(g, path) && subtree_member(scope, name, delim))

def category_path_before(a: Jev.CategoryPath, b: Jev.CategoryPath) -> Bool:
  Jev.CategoryPath{first, _} = a
  Jev.CategoryPath{second, _} = b
  String.is_le(first, second)

def category_paths(+g: Guard, scope: Maybe<&2, CategoryRoot>) -> List<&2, Jev.CategoryPath>:
  List.sort(~Jev.CategoryPath, ~category_path_before, listed_category_paths(g, scope, guard_paths(g)))

def scope_root(
  root: Maybe<&2, CategoryRoot>, input: String
) -> Result<&2, &2, String, Maybe<&2, CategoryRoot>>:
  match root:
    case None{}:
      Fail{"within must name an existing folder: " ++ input}
    case Some{found}:
      Done{Some{found}}

def category_scope(
  within: Maybe<&2, String>, g: Guard
) -> Result<&2, &2, String, Maybe<&2, CategoryRoot>>:
  match within:
    case None{}:
      Done{None{}}
    case Some{+input}:
      do Result<&2, &2, String, Maybe<&2, CategoryRoot>>:
        valid : Unit <- Policy.checked(raw_name_problem(input))
        scope_root(category_root(input, guard_fs(g)), input)

def canonical_names(+g: Guard, cs: List<&2, String>) -> List<&2, String>:
  match cs:
    case Nil{}:
      []
    case c <> t:
      creation_name(g, c) <> canonical_names(g, t)

def outside_scope(+scope: Maybe<&2, CategoryRoot>, +g: Guard, names: List<&2, String>) ->
  Bool:
  match names:
    case Nil{}:
      False{}
    case +name <> rest:
      Bool.not(subtree_member(scope, name, creation_delimiter(g, name))) ||
        outside_scope(scope, g, rest)

# The category question holds every folder and candidate name, and must
# leave room for a message beside it in one TypeSafe request.
def room_problem(fits: Bool) -> String:
  Bool.pick(String, fits, "",
    "the folder and candidate names are too long for a TypeSafe request. Use within to " ++
      "limit the folder choices, or pass fewer or shorter candidates. In strict mode the " ++
      "second set of choices can displace body text or exhaust the request budget.")

# Why Jev cannot be asked with the options `opts` for the categories
# `names` ("" when it can); `more` is checked between the number of
# options and their room.
def jev_options_problem(
  c: Jev.Content,
  names: List<&2, String>,
  opts: Jev.Options,
  more: String
) -> String:
  first_of(first_of(options_problem(List.length(&2, String, names)), more),
    room_problem(Jev.leaves_room(c, opts)))

# A candidate is a folder the caller could create: each must pass the
# checks of mail_create_folder, and appear once.
def candidates_problem(+g: Guard, cs: List<&2, String>, +seen: List<&2, String>) -> String:
  match cs:
    case Nil{}:
      ""
    case +c <> t:
      first_of(
        Bool.pick(String, List.contains(~String, ~String.eq, seen, c),
          "candidate \"" ++ c ++ "\" is listed twice",
          candidate_note(c, creation_target_problem(g, c))),
        candidates_problem(g, t, c <> seen))

def image_kind(ct: String, cd: String) -> M.PartKind:
  M.part_kind([M.Hdr{"content-type", ct}, M.Hdr{"content-disposition", cd}])

def image_typ.of(k: M.PartKind) -> String:
  M.PartKind{c, typ, name, file} = k
  typ

def image_typ(ct: String, cd: String) -> String:
  image_typ.of(image_kind(ct, cd))

def image_name(ct: String, cd: String) -> String:
  M.part_label(image_kind(ct, cd))

def image_name_of(p: Part.Part) -> String:
  Part.Part{path, ct, cd, encoding, size} = p
  image_name(ct, cd)

def msg_parts.of(r: Result<&2, &2, String, List<&2, Part.Part>>) -> List<&2, Part.Part>:
  match r:
    case Done{ps}:
      ps
    case Fail{m}:
      []

def msg_parts(m: I.Msg) -> List<&2, Part.Part>:
  I.Msg{uid, flags, date, size, headers, body, st} = m
  msg_parts.of(Part.parts(st))

def is_fetch(pre: Image.Pre) -> Bool:
  match pre:
    case Image.Fetch{f, max}:
      True{}
    case Image.Omit{r}:
      False{}

def part_pre(p: Part.Part) -> Image.Pre:
  Part.Part{path, ct, cd, encoding, size} = p
  Image.screen(image_typ(ct, cd), encoding, size)

def wants_fetch(ps: List<&2, Part.Part>, yes: Bool) -> Bool:
  match ps yes:
    case _ True{}:
      True{}
    case Nil{} False{}:
      False{}
    case p <> t False{}:
      wants_fetch(t, is_fetch(part_pre(p)))

def reserve_of(ps: List<&2, Part.Part>) -> U32:
  Bool.pick(U32, wants_fetch(ps, False{}), Image.ref_slot(), 0)

def fetched_on(ms: List<&2, I.Msg>, +max: U32) -> List<&2, Jev.Fetched>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      Jev.Fetched{Jev.facts_of(m), Jev.text_of(m, max), reserve_of(msg_parts(m))} <>
        fetched_on(t, max)

def classify_fetched(mode: Jev.ImageMode, ms: List<&2, I.Msg>, max: U32) -> List<&2, Jev.Fetched>:
  match mode:
    case Jev.ImagesOff{}:
      fetched_list(ms, max)
    case Jev.ImagesOn{}:
      fetched_on(ms, max)

def entry_uid(e: Jev.Entry) -> U32:
  Jev.Entry{f, s, qs, n, q, l, u} = e
  Jev.facts_uid(f)

# What the agent is told of the image parts of one message asked about.
type Survey is Data:
  Survey{uid: U32, notes: List<&2, Image.Note>}

type Look is Data:
  LookScan{ss: List<&2, Survey>}
  LookHit{eq: Bool, fs: List<&2, Image.Note>, rest: List<&2, Survey>}

def lookup_go(fuel: Nat, +uid: U32, st: Look) -> Maybe<&2, List<&2, Image.Note>>:
  match fuel st:
    case 0n _:
      None{}
    case 1n+f LookScan{Nil{}}:
      None{}
    case 1n+f LookScan{Survey{u, fs} <> t}:
      lookup_go(f, uid, LookHit{U32.is_eq(uid, u), fs, t})
    case 1n+f LookHit{True{}, fs, rest}:
      Some{fs}
    case 1n+f LookHit{False{}, fs, rest}:
      lookup_go(f, uid, LookScan{rest})

def lookup_survey(uid: U32, +ss: List<&2, Survey>) -> Maybe<&2, List<&2, Image.Note>>:
  # Each survey needs a scan and a hit test; leave one step for the empty tail.
  lookup_go(Nat.add(Nat.mul(List.length(&2, Survey, ss), 2n), 1n), uid, LookScan{ss})

def note_jsons(ns: List<&2, Image.Note>) -> List<&2, J.Json>:
  match ns:
    case Nil{}:
      []
    case n <> t:
      Image.note_json(n) <> note_jsons(t)

def image_extra.some(m: Maybe<&2, List<&2, Image.Note>>) -> List<&2, J.Json>:
  match m:
    case None{}:
      []
    case Some{ns}:
      [J.kv("images", J.arr(note_jsons(ns)))]

def image_extra(x: Jev.Answered, surveys: List<&2, Survey>) -> List<&2, J.Json>:
  match x:
    case Jev.Skipped{_, _}:
      []
    case _:
      image_extra.some(lookup_survey(Jev.facts_uid(Jev.answered_facts(x)), surveys))

def classify_messages(
  xs: List<&2, Jev.Answered>,
  +c: Jev.Content,
  +cands: List<&2, String>,
  +none: String,
  +surveys: List<&2, Survey>,
  +scores: Maybe<&2, List<&2, U32>>
) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case +x <> t:
      ranking = Maybe.default(&2, List<&2, J.Json>,
        Maybe.map(&2, List<&2, U32>, List<&2, J.Json>, s => Jev.brief_kvs(x, s), scores), [])
      J.obj(Jev.answered_kvs(x, c, cands, none,
        List.append(&2, J.Json, image_extra(x, surveys), ranking))) <>
        classify_messages(t, c, cands, none, surveys, scores)

def any_used(ns: List<&2, Image.Note>) -> Bool:
  match ns:
    case Nil{}:
      False{}
    case Image.NoteUsed{section, name, format, bytes, px, removed} <> t:
      True{}
    case Image.NoteSkipped{section, name, reason} <> t:
      any_used(t)

def any_survey(ss: List<&2, Survey>, yes: Bool) -> Bool:
  match ss yes:
    case _ True{}:
      True{}
    case Nil{} False{}:
      False{}
    case Survey{u, ns} <> t False{}:
      any_survey(t, any_used(ns))

def find_keep(eq: Bool, m: I.Msg) -> Maybe<&2, I.Msg>:
  match eq:
    case True{}:
      Some{m}
    case False{}:
      None{}

def find_go(fuel: Nat, +uid: U32, ms: List<&2, I.Msg>, hold: Maybe<&2, I.Msg>) -> Maybe<&2, I.Msg>:
  match fuel ms hold:
    case 0n _ _:
      None{}
    case _ _ Some{m}:
      Some{m}
    case 1n+f Nil{} None{}:
      None{}
    case 1n+f +m <> t None{}:
      find_go(f, uid, t, find_keep(U32.is_eq(msg_uid(m), uid), m))

def find_msg(uid: U32, +ms: List<&2, I.Msg>) -> Maybe<&2, I.Msg>:
  find_go(Nat.add(List.length(&2, I.Msg, ms), 1n), uid, ms, None{})

type ImgPart is Data:
  ImgPart{uid: U32, part: Part.Part}

type ImgQueue is Data:
  ImgQueue{counts: List<&2, Nat>, parts: List<&2, ImgPart>}

def image_parts.keep(yes: Bool, uid: U32, p: Part.Part, rest: List<&2, ImgPart>) ->
  List<&2, ImgPart>:
  match yes:
    case True{}:
      ImgPart{uid, p} <> rest
    case False{}:
      rest

def image_parts(+uid: U32, ps: List<&2, Part.Part>) -> List<&2, ImgPart>:
  match ps:
    case Nil{}:
      []
    case +p <> t:
      Part.Part{path, ct, cd, encoding, size} = p
      image_parts.keep(String.starts_with(image_typ(ct, cd), "image/"), uid, p,
        image_parts(uid, t))

def image_queue.parts(m: Maybe<&2, I.Msg>, uid: U32) -> List<&2, ImgPart>:
  match m:
    case None{}:
      []
    case Some{msg}:
      image_parts(uid, msg_parts(msg))

def image_queue.join(+ps: List<&2, ImgPart>, q: ImgQueue) -> ImgQueue:
  ImgQueue{counts, rest} = q
  ImgQueue{List.length(&2, ImgPart, ps) <> counts, List.append(&2, ImgPart, ps, rest)}

def image_queue(es: List<&2, Jev.Entry>, +ms: List<&2, I.Msg>) -> ImgQueue:
  match es:
    case Nil{}:
      ImgQueue{[], []}
    case e <> t:
      +uid = entry_uid(e)
      image_queue.join(image_queue.parts(find_msg(uid, ms), uid), image_queue(t, ms))

# A request's ordered parts share one quota. The cached reply belongs to
# a round no wider than the remaining image slots and fetch attempts.
type ImgSee is Data:
  SeeParts{rest: List<&2, ImgPart>, acc: List<&2, Image.Verdict>, quota: Image.Quota}
  SeeFetch{rest: List<&2, ImgPart>, acc: List<&2, Image.Verdict>, quota: Image.Quota,
    uid: U32, part: Part.Part, format: Image.Format, max: U32}
  SeeStop{msg: String}
  SeeDone{vs: List<&2, Image.Verdict>, quota: Image.Quota}

def image_pre(p: Part.Part) -> Image.Pre:
  Part.Part{path, ct, cd, encoding, size} = p
  Image.screen(image_typ(ct, cd), encoding, size)

def see_ahead(m: Maybe<&2, Image.Reason>, rest: List<&2, ImgPart>,
  acc: List<&2, Image.Verdict>, quota: Image.Quota, uid: U32, +p: Part.Part, name: String,
  format: Image.Format, max: U32) -> ImgSee:
  match m:
    case Some{reason}:
      SeeParts{rest, Image.VDrop{Part.path(p), name, reason} <> acc, quota}
    case None{}:
      SeeFetch{rest, acc, quota, uid, p, format, max}

def see_screen(pre: Image.Pre, rest: List<&2, ImgPart>, acc: List<&2, Image.Verdict>,
  +quota: Image.Quota, uid: U32, +p: Part.Part, name: String) -> ImgSee:
  match pre:
    case Image.Omit{reason}:
      SeeParts{rest, Image.VDrop{Part.path(p), name, reason} <> acc, quota}
    case Image.Fetch{format, max}:
      see_ahead(Image.ahead(quota), rest, acc, quota, uid, p, name, format, max)

def skip_fetch(+m: String) -> Bool:
  String.eq(m, "MIME section metadata changed between sessions") ||
    String.eq(m, "missing selected section or unexpected partial origin") ||
    String.eq(m, "no matching MIME section") ||
    String.eq(m, "no BODYSTRUCTURE for the requested UID") ||
    String.starts_with(m, "incomplete ") ||
    String.eq(m, "malformed or unsupported BODYSTRUCTURE") ||
    String.eq(m, "BODYSTRUCTURE exceeds 128 parts or levels")

def fetch_fail(stop: Bool, m: String, rest: List<&2, ImgPart>, acc: List<&2, Image.Verdict>,
  quota: Image.Quota, path: List<&2, U32>, name: String) -> ImgSee:
  match stop:
    case True{}:
      SeeStop{m}
    case False{}:
      SeeParts{rest, Image.VDrop{path, name, Image.Unreadable{}} <> acc, quota}

def see_judged(j: Image.Judged, rest: List<&2, ImgPart>, acc: List<&2, Image.Verdict>) ->
  ImgSee:
  Image.Judged{v, quota} = j
  SeeParts{rest, v <> acc, quota}

def fetch_end(r: Result<&2, &2, String, String>, rest: List<&2, ImgPart>,
  acc: List<&2, Image.Verdict>, quota: Image.Quota, path: List<&2, U32>, name: String,
  format: Image.Format) -> ImgSee:
  match r:
    case Done{bytes}:
      see_judged(Image.quota_admit(quota, Image.judge(path, name, format, bytes)), rest, acc)
    case Fail{+m}:
      fetch_fail(Bool.not(skip_fetch(m)), m, rest, acc, quota, path, name)

type ImgFetch is Data:
  ImgFetch{uid: U32, part: Part.Part, max: U32}

def round_part(pre: Image.Pre, uid: U32, p: Part.Part) -> List<&2, ImgFetch>:
  match pre:
    case Image.Omit{reason}:
      []
    case Image.Fetch{format, max}:
      [ImgFetch{uid, p, max}]

def round_parts(ps: List<&2, ImgPart>, left: Nat) -> List<&2, ImgFetch>:
  match ps left:
    case _ 0n:
      []
    case Nil{} _:
      []
    case ImgPart{uid, +p} <> rest 1n+n:
      +one = round_part(image_pre(p), uid, p)
      List.append(&2, ImgFetch, one,
        round_parts(rest, Nat.sub(1n+n, List.length(&2, ImgFetch, one))))

def round_reads.put(same: Bool, uid: U32, range: Ops.PartRange,
  other: U32, ranges: List<&2, Ops.PartRange>, rest: List<&2, Ops.PartRead>) ->
  List<&2, Ops.PartRead>:
  match same:
    case True{}:
      Ops.PartRead{uid, range <> ranges} <> rest
    case False{}:
      Ops.PartRead{uid, [range]} <> Ops.PartRead{other, ranges} <> rest

def round_reads.add(+uid: U32, range: Ops.PartRange, reads: List<&2, Ops.PartRead>) ->
  List<&2, Ops.PartRead>:
  match reads:
    case Nil{}:
      [Ops.PartRead{uid, [range]}]
    case Ops.PartRead{+other, ranges} <> rest:
      round_reads.put(U32.is_eq(uid, other), uid, range, other, ranges, rest)

def round_reads(ps: List<&2, ImgFetch>) -> List<&2, Ops.PartRead>:
  match ps:
    case Nil{}:
      []
    case ImgFetch{uid, p, max} <> rest:
      round_reads.add(uid, Ops.PartRange{Part.path(p), max}, round_reads(rest))

def see_fuel(ps: List<&2, ImgPart>) -> Nat:
  Nat.add(Nat.mul(List.length(&2, ImgPart, ps), 4n), 2n)

def see_run(fuel: Nat, +folder: String, +uidv: U32, cached: Nat,
  +run: Result<&2, &2, Policy.ToolError, PartReply>, st: ImgSee) -> IO(ImgSee):
  match fuel cached st:
    case 0n _ _:
      IO.pure(ImgSee, SeeStop{"image survey exceeded its part budget"})
    case 1n+f _ SeeStop{m}:
      IO.pure(ImgSee, SeeStop{m})
    case 1n+f _ SeeDone{vs, quota}:
      IO.pure(ImgSee, SeeDone{vs, quota})
    case 1n+f _ SeeParts{Nil{}, acc, quota}:
      IO.pure(ImgSee, SeeDone{List.reverse(&2, Image.Verdict, acc), quota})
    case 1n+f _ SeeParts{ImgPart{uid, +p} <> rest, acc, quota}:
      see_run(f, folder, uidv, cached, run,
        see_screen(image_pre(p), rest, acc, quota, uid, p, image_name_of(p)))
    case 1n+f 0n SeeFetch{+rest, acc, +quota, +uid, +p, format, max}:
      +ps = round_parts(ImgPart{uid, p} <> rest, U32.to_nat(Image.quota_round(quota)))
      do IO<ImgSee>:
        reply : Run() <- imap_run(Ops.plan_image_round(folder, uidv, round_reads(ps)))
        see_run(f, folder, uidv, List.length(&2, ImgFetch, ps), part_prepare(reply, uidv),
          SeeFetch{rest, acc, quota, uid, p, format, max})
    case 1n+f 1n+n SeeFetch{rest, acc, quota, uid, +p, format, max}:
      see_run(f, folder, uidv, n, run,
        fetch_end(Policy.plain_result(String, part_prepared(run, uid, p, max)),
          rest, acc, Image.quota_fetched(quota),
          Part.path(p), image_name_of(p), format))

type Bat is Data:
  BatNo{msg: String}
  BatOk{counts: List<&2, Nat>, vs: List<&2, Image.Verdict>}

def batch_seen(seen: ImgSee, counts: List<&2, Nat>) -> Bat:
  match seen:
    case SeeDone{vs, quota}:
      BatOk{counts, vs}
    case SeeStop{m}:
      BatNo{m}
    case _:
      BatNo{"image survey stopped between parts"}

def batch_run(folder: String, uidv: U32, q: ImgQueue) -> IO(Bat):
  ImgQueue{counts, +ps} = q
  do IO<Bat>:
    seen : ImgSee <- see_run(see_fuel(ps), folder, uidv, 0n, Done{PartReply{[], []}},
      SeeParts{ps, [], Image.quota_new()})
    return batch_seen(seen, counts)

def corpus_entries(es: List<&2, Jev.Entry>, +index: U32) -> String:
  match es:
    case Nil{}:
      ""
    case Jev.Entry{f, state, opts, n, q, l, u} <> t:
      questions = Jev.questions_for_entry(f, opts, index)
      J.show(state) ++ "\n" ++ J.show(J.obj(questions)) ++ "\n" ++
        corpus_entries(t, (index + 1 : U32))

def batch_corpus(folder: String, names: List<&2, String>, es: List<&2, Jev.Entry>) -> String:
  folder ++ "\n" ++ String.join(names, "\n") ++ "\n" ++ corpus_entries(es, 0)

type Zipped is Data:
  Zipped{entries: List<&2, Jev.Entry>, surveys: List<&2, Survey>}

def zip_go(
  +c: Jev.Content,
  es: List<&2, Jev.Entry>,
  counts: List<&2, Nat>,
  +fates: List<&2, Image.Fate>,
  ents: List<&2, Jev.Entry>,
  surveys: List<&2, Survey>
) -> Zipped:
  match es counts:
    case Nil{} _:
      Zipped{List.reverse(&2, Jev.Entry, ents), List.reverse(&2, Survey, surveys)}
    case _ Nil{}:
      Zipped{List.reverse(&2, Jev.Entry, ents), List.reverse(&2, Survey, surveys)}
    case +e <> et, +n <> ct:
      +chunk = List.take(&2, Image.Fate, fates, n)
      zip_go(c, et, ct, List.drop(&2, Image.Fate, fates, n),
        Jev.entry_images(c, e, chunk) <> ents,
        Survey{entry_uid(e), Image.notes_of(chunk)} <> surveys)

def zip_images(
  c: Jev.Content,
  es: List<&2, Jev.Entry>,
  counts: List<&2, Nat>,
  fates: List<&2, Image.Fate>
) -> Zipped:
  zip_go(c, es, counts, fates, [], [])

# A refused request's surveys: every still it carried is reported refused.
def refused_surveys(ss: List<&2, Survey>) -> List<&2, Survey>:
  match ss:
    case Nil{}:
      []
    case Survey{u, ns} <> t:
      Survey{u, Image.refused_all(ns)} <> refused_surveys(t)

# What the requests have given so far, or why the call stopped, and the
# survey of each message asked about.
type Gathered is Data:
  Gathered{tally: Tally(), surveys: List<&2, Survey>}

def danger(h: Jev.ImageHeader) -> Bool:
  match h:
    case Jev.NoImageHeader{}:
      False{}
    case Jev.DangerZone{}:
      True{}

# One batch's answer. TypeSafe refuses a whole request when it rejects any
# image in it, so a refused request that carried stills is asked once more
# without them, from the entries as they were before images were bound:
# that request is the one classify sends with images off, and its stills
# are reported refused. A refusal of that request, or of a request that
# carried no still, takes the usual path: split once, then stop.
def image_answer(
  r: Asked,
  carried: Bool,
  es: List<&2, Jev.Entry>,
  nes: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress,
  ss: List<&2, Survey>,
  more: List<&2, Survey>
) -> IO(Gathered):
  match r carried:
    case AskRefused{m} True{}:
      do IO<Gathered>:
        t : Tally() <- ask_batch(Retried{}, Jev.clear_used(es), keys, p)
        return Gathered{t, List.append(&2, Survey, ss, refused_surveys(more))}
    case _ _:
      do IO<Gathered>:
        t : Tally() <- ask_batch.put(r, Retried{}, nes, keys, p)
        return Gathered{t, List.append(&2, Survey, ss, more)}

def image_send.result(r: RequestResult, carried: Bool, es: List<&2, Jev.Entry>,
  nes: List<&2, Jev.Entry>, keys: List<&2, String>, ss: List<&2, Survey>,
  more: List<&2, Survey>) -> IO(Gathered):
  RequestResult{a, p} = r
  image_answer(a, carried, es, nes, keys, p, ss, more)

def image_send(
  cargo: Jev.Cargo,
  es: List<&2, Jev.Entry>,
  +nes: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress,
  ss: List<&2, Survey>,
  more: List<&2, Survey>
) -> IO(Gathered):
  Jev.Cargo{body, +header} = cargo
  do IO<Gathered>:
    r : RequestResult <- logged_ask(Retried{}, Jev.Cargo{body, header}, nes, p)
    image_send.result(r, danger(header), es, nes, keys, ss, more)

def image_bound(
  z: Zipped,
  es: List<&2, Jev.Entry>,
  keys: List<&2, String>,
  p: Progress,
  ss: List<&2, Survey>
) -> IO(Gathered):
  Zipped{+nes, more} = z
  image_send(Jev.cargo_of(nes), es, nes, keys, p, ss, more)

def image_seen(
  c: Jev.Content,
  folder: String,
  names: List<&2, String>,
  keys: List<&2, String>,
  +es: List<&2, Jev.Entry>,
  p: Progress,
  ss: List<&2, Survey>,
  seen: Bat
) -> IO(Gathered):
  match seen:
    case BatNo{m}:
      IO.pure(Gathered, Gathered{batch_failed(m, es, p), ss})
    case BatOk{counts, vs}:
      do IO<Gathered>:
        fates : List<&2, Image.Fate> <- Image.bind_io(vs, batch_corpus(folder, names, es))
        image_bound(zip_images(c, es, counts, fates), es, keys, p, ss)

# One batch, surveyed, bound and asked before the next is surveyed, so only
# its stills are held, and only until its request is answered.
def image_batch(
  c: Jev.Content,
  +folder: String,
  uidv: U32,
  names: List<&2, String>,
  ms: List<&2, I.Msg>,
  keys: List<&2, String>,
  +es: List<&2, Jev.Entry>,
  p: Progress,
  ss: List<&2, Survey>
) -> IO(Gathered):
  do IO<Gathered>:
    seen : Bat <- batch_run(folder, uidv, image_queue(es, ms))
    image_seen(c, folder, names, keys, es, p, ss, seen)

def image_step.put(
  s: Jev.Step,
  c: Jev.Content,
  folder: String,
  uidv: U32,
  names: List<&2, String>,
  ms: List<&2, I.Msg>,
  keys: List<&2, String>,
  p: Progress,
  ss: List<&2, Survey>
) -> IO(Gathered):
  match s:
    case Jev.Skip{f, reason}:
      IO.pure(Gathered, Gathered{Done{progress_add(p, [Jev.Skipped{f, reason}])}, ss})
    case Jev.Ask{es}:
      image_batch(c, folder, uidv, names, ms, keys, es, p, ss)

def image_step(
  s: Jev.Step,
  c: Jev.Content,
  folder: String,
  uidv: U32,
  names: List<&2, String>,
  ms: List<&2, I.Msg>,
  keys: List<&2, String>,
  g: Gathered
) -> IO(Gathered):
  match g:
    case Gathered{Fail{m}, ss}:
      IO.pure(Gathered, Gathered{stopped_step(s, m), ss})
    case Gathered{Done{p}, ss}:
      image_step.put(s, c, folder, uidv, names, ms, keys, p, ss)

# Takes the steps in order; once the call has stopped, nothing more is
# fetched or sent.
def image_steps(
  steps: List<&2, Jev.Step>,
  +c: Jev.Content,
  +folder: String,
  +uidv: U32,
  +names: List<&2, String>,
  +ms: List<&2, I.Msg>,
  +keys: List<&2, String>,
  g: Gathered
) -> IO(Gathered):
  match steps:
    case Nil{}:
      IO.pure(Gathered, g)
    case s <> rest:
      do IO<Gathered>:
        next : Gathered <- image_step(s, c, folder, uidv, names, ms, keys, g)
        image_steps(rest, c, folder, uidv, names, ms, keys, next)

def classify_asked(
  mode: Jev.ImageMode,
  c: Jev.Content,
  folder: String,
  uidv: U32,
  names: List<&2, String>,
  steps: List<&2, Jev.Step>,
  ms: List<&2, I.Msg>,
  keys: List<&2, String>
) -> IO(Gathered):
  match mode:
    case Jev.ImagesOff{}:
      do IO<Gathered>:
        t : Tally() <- ask_all(Retried{}, steps, keys)
        return Gathered{t, []}
    case Jev.ImagesOn{}:
      image_steps(steps, c, folder, uidv, names, ms, keys, Gathered{Done{Progress{[], []}}, []})

def uidv_or(m: Maybe<&2, U32>) -> U32:
  Maybe.default(&2, U32, m, 0)

def classify_scores(rank: Bool, xs: List<&2, Jev.Answered>) -> Maybe<&2, List<&2, U32>>:
  match rank:
    case True{}:
      Some{Jev.brief_scores(xs)}
    case False{}:
      None{}

def classify_fields(
  p: Progress,
  c: Jev.Content,
  cands: List<&2, String>,
  none: String,
  head: List<&2, J.Json>,
  not_found: List<&2, U32>,
  +surveys: List<&2, Survey>,
  rank: Bool
) -> List<&2, J.Json>:
  Progress{xs, +reqs} = p
  +answers = List.reverse(&2, Jev.Answered, progress_answers(xs, reqs))
  scores = classify_scores(rank, answers)
  List.append(&2, J.Json, head, List.append(&2, J.Json, [
    J.kv("messages", J.arr(classify_messages(answers, c, cands, none, surveys, scores))),
    J.kv("not_found", uids_json(not_found)),
    request_field(reqs)
  ], Image.notice_kv(any_survey(surveys, False{}))))

def classify_out(
  t: Tally(),
  c: Jev.Content,
  cands: List<&2, String>,
  none: String,
  head: List<&2, J.Json>,
  not_found: List<&2, U32>,
  +surveys: List<&2, Survey>,
  rank: Bool
) -> Policy.Out:
  match t:
    case Fail{Stopped{m, p}}:
      gate_blocked(m, classify_fields(p, c, cands, none, head, not_found, surveys, rank))
    case Done{p}:
      ok_obj(classify_fields(p, c, cands, none, head, not_found, surveys, rank))

def classify_gathered(
  g: Gathered,
  c: Jev.Content,
  cands: List<&2, String>,
  none: String,
  head: List<&2, J.Json>,
  not_found: List<&2, U32>,
  opts: Jev.Options
) -> Policy.Out:
  Gathered{t, surveys} = g
  classify_out(t, c, cands, none, head, not_found, surveys, Jev.ranking_enabled(opts))

# Asks Jev about the messages found, choosing among `names` (the folders,
# then the candidates) with the options `opts`.
def classify_ask(
  +c: Jev.Content,
  +names: List<&2, String>,
  +opts: Jev.Options,
  cands: List<&2, String>,
  +ms: List<&2, I.Msg>,
  head: List<&2, J.Json>,
  not_found: List<&2, U32>,
  folder: String,
  uidv: U32,
  +images: Jev.ImageMode
) -> IO(Policy.Out):
  do IO<Policy.Out>:
    sender_mode : Jev.SenderMode <- jev_sender_mode()
    +fetched : List<&2, Jev.Fetched> =
      Jev.prepare_senders(classify_fetched(images, ms, jev_max()), sender_mode)
    +mask : Bool <- otp_jev()
    +redaction : Jev.Redaction = Jev.fetched_redaction(mask, fetched, Map.new(&2, Bool))
    steps : List<&2, Jev.Step> = Jev.requests_masked(c, fetched, opts, redaction)
    g : Gathered <- classify_asked(images, c, folder, uidv, names, steps, ms,
      Jev.option_keys(names, opts))
    return OtpOut.finish_with(
      classify_gathered(g, c, cands, Jev.options_none(opts), head, not_found, opts),
      mask, OtpRead.empty(), Jev.redaction_codes(redaction))

def classify_folders.if(
  problem: String,
  c: Jev.Content,
  names: List<&2, String>,
  opts: Jev.Options,
  cands: List<&2, String>,
  ms: List<&2, I.Msg>,
  head: List<&2, J.Json>,
  not_found: List<&2, U32>,
  folder: String,
  uidv: U32,
  images: Jev.ImageMode
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      classify_ask(c, names, opts, cands, ms, head, not_found, folder, uidv, images)

# The options come from the folders LIST gave in the same session as the
# fetch; the candidates are checked against them.
def classify_scoped(
  scoped: Result<&2, &2, String, Maybe<&2, CategoryRoot>>,
  +g: Guard,
  +lines: List<&2, I.RLine>,
  +folder: String,
  +uids: List<&2, U32>,
  candidates: List<&2, String>,
  +c: Jev.Content,
  images: Jev.ImageMode,
  strict: Jev.Strictness,
  rank: Bool
) -> IO(Policy.Out):
  match scoped:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{+scope}:
      +paths = category_paths(g, scope)
      +cats = Jev.path_names(paths)
      +canon = canonical_names(g, candidates)
      +ms = fetched_msgs(lines, uids, Jev.is_body(c))
      head : List<&2, J.Json> = [
        J.kv("folder", J.str(folder)),
        J.kv("uidvalidity", maybe_num(I.ok_code(lines, "UIDVALIDITY"))),
        J.kv("content", J.str(Jev.content_name(c))),
        J.kv("categories", J.strs(cats)),
        J.kv("candidates", J.strs(canon))
      ]
      +names = List.append(&2, String, cats, canon)
      +opts = Jev.ranked_options(rank, strict,
        List.append(&2, Jev.CategoryPath, paths, candidate_paths(g, canon)))
      outside = Bool.pick(String, outside_scope(scope, g, canon),
        "every candidate must be inside the within subtree", "")
      problem = jev_options_problem(c, names, opts,
        first_of(outside, candidates_problem(g, canon, [])))
      classify_folders.if(problem, c, names, opts, canon, ms, head, minus(uids, msg_uids(ms)),
        folder, uidv_or(I.ok_code(lines, "UIDVALIDITY")), images)

def classify_folders(
  f: Fs(),
  lines: List<&2, I.RLine>,
  folder: String,
  uids: List<&2, U32>,
  cands: List<&2, String>,
  c: Jev.Content,
  images: Jev.ImageMode,
  strict: Jev.Strictness,
  within: Maybe<&2, String>,
  rank: Bool
) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m)})
    case Done{folders}:
      +g = guard_for(folders)
      classify_scoped(category_scope(within, g), g, lines, folder, uids, cands, c,
        images, strict, rank)

def classify_found(
  r: Run(),
  folder: String,
  uids: List<&2, U32>,
  cands: List<&2, String>,
  c: Jev.Content,
  images: Jev.ImageMode,
  within: Maybe<&2, String>,
  rank: Bool
) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      do IO<Policy.Out>:
        strict : Jev.Strictness <- configured_strictness()
        f : Fs() <- folders_io(lines)
        classify_folders(f, lines, folder, uids, cands, c, images, strict, within, rank)

def classify_run(r: Result<&2, &2, String, Classify>, +c: Jev.Content, images: Jev.ImageMode) ->
  IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{Classify{+folder, +uids, cands, +uidv, within, rank}}:
      do IO<Policy.Out>:
        senders : Bool <- sender_opted_in()
        run : Run() <- sender_fetch(senders,
          Ops.plan_classify_checked(folder, uids, Jev.is_body(c), jev_max(), uidv))
        classify_found(checked_read(run, uidv), folder, uids, cands, c, images, within, rank)

# mail_classify changes nothing: one session examines the folder and
# fetches the messages' facts with BODY.PEEK, and Jev's answers are
# reported, never acted on.
def t_classify(+args: J.Json, jev: Jev.Switch, images: Jev.ImageMode) -> IO(Policy.Out):
  match jev:
    case Jev.On{c}:
      classify_run(classify_request(args), c, images)
    case Jev.Off{}:
      pure_out(Policy.Err{Policy.jev_off("mail_classify")})

# mail_triage
# -----------

# mail_triage files messages by the filing table (Jev.filing). It reads the
# messages and the folders as mail_classify does, adds the code's own
# vetoes (Jev.code_vetoes, and a read-only search of the Sent folder for
# mail to each sender still in question), then asks Jev about every message
# before anything moves, so a failed request moves nothing. A message that
# can still be found safe to delete (Jev.may_review) is asked about in a
# request of its own, and only those answers can send it to the review
# folder; the others are asked in batches, as mail_classify asks. Just
# before the moves, the flags of the messages bound for review are read
# again, so one flagged or answered meanwhile is kept. Each message then
# moves at most once, by the proven triage plans.

# The arguments of a call: the folder, its UIDs (each once, ascending), its
# UIDVALIDITY, and whether only to show the moves.
type Triage is Data:
  Triage{folder: String, uids: List<&2, U32>, uidv: U32, dry: Bool, within: Maybe<&2, String>,
    hierarchical: Bool}

type Hierarchy is Data:
  Hierarchy{strict: Jev.Strictness, root: Tree.Route}

type TriageOptions is Data:
  TriageOptions{signals: Jev.Options, hierarchy: Maybe<&2, Hierarchy>}

# A message to triage: what Jev may see of it, the code's vetoes, and its
# sender's address while the Sent folder is still to be searched for it.
type Pending is Data:
  Pending{fetched: Jev.Fetched, vetoes: List<&2, String>, sender: Maybe<&2, String>}

# What a call has settled before asking Jev: the call, the content sent,
# the categories and their options, the role folders (which triage never
# moves into), the server's capabilities, why the review folder cannot
# take mail ("" when it can), the messages found and the UIDs not found.
type Triaging is Data:
  Triaging{
    call: Triage,
    content: Jev.Content,
    cats: List<&2, String>,
    opts: TriageOptions,
    roles: List<&2, String>,
    caps: List<&2, String>,
    review: String,
    found: List<&2, Pending>,
    not_found: List<&2, U32>
  }

# A message as filed: what Jev answered, the delete review's verdict, the
# code's vetoes, and the action filing chose.
type Filing is Data:
  Filing{
    answered: Jev.Answered,
    verdict: Jev.Verdict,
    vetoes: List<&2, String>,
    action: Ops.Action
  }

def triage_request(+args: J.Json) -> Result<&2, &2, String, Triage>:
  +uidv = uidv_arg(args)
  do Result<&2, &2, String, Triage>:
    uids : List<&2, U32> <- jev_uids("mail_triage", uids_arg(args))
    pinned : Unit <- Policy.checked(Bool.pick(String, U32.is_zero(uidv), uidv_missing(), ""))
    return Triage{folder_arg(args), uids, uidv, dry_arg(args), J.as_str(J.get(args, "within")),
      Policy.bool_arg(args, "hierarchical", False{})}

# The role folders of `f` (see role_names).
def role_folders(f: Policy.Folders) -> List<&2, String>:
  Policy.Folders{fs, drafts, trash, sent, junk, archive} = f
  role_names(fs, drafts, trash, sent, junk, archive)

# The review folder can take mail when it exists, can be selected and is
# none of the role folders `roles`. Unlike the rules under "The review
# folder", this one needs role_names, so it comes after it.
def review_problem(f: Policy.Folders, roles: List<&2, String>) -> String:
  Policy.Folders{fs, drafts, trash, sent, junk, archive} = f
  +review = Ops.review_folder()
  Bool.pick(String, Maybe.is_none(&2, String, Policy.named_folder(fs, review)),
    "it does not exist or cannot be selected: create it with mail_create_folder",
    Bool.pick(String, Ops.named_in(roles, review),
      "it is also a special folder, which MailBend never fills", ""))

def sent_of(f: Policy.Folders) -> Maybe<&2, String>:
  Policy.Folders{fs, drafts, trash, sent, junk, archive} = f
  sent

# The values of every header field `name` (lower-case), in order.
def fields_named(hs: List<&2, M.Hdr>, +name: String) -> List<&2, String>:
  match hs:
    case Nil{}:
      []
    case M.Hdr{n, v} <> t:
      List.filter.put(String, v, fields_named(t, name), String.eq(n, name))

# The address of a message's sender, when it has exactly one that reads.
def only_sender(xs: List<&2, String>) -> Maybe<&2, String>:
  match xs:
    case +a <> Nil{}:
      Bool.pick(Maybe<&2, String>, M.addr_ok(a), Some{spec_key(a)}, None{})
    case _:
      None{}

# A message with several From fields has no sender that can be told, as
# clients may show any of them.
def sender_in(froms: List<&2, String>) -> Maybe<&2, String>:
  match froms:
    case v <> Nil{}:
      only_sender(decoded(M.addr_list(v)))
    case _:
      None{}

def sender_of(m: I.Msg) -> Maybe<&2, String>:
  I.Msg{uid, flags, date, size, headers, body, structure} = m
  sender_in(fields_named(M.headers(headers), "from"))

def pending_of.put(
  f: Jev.Fetched,
  vetoes: List<&2, String>,
  sender: Maybe<&2, String>
) -> Pending:
  match sender:
    case Some{a}:
      Pending{f, vetoes, Some{a}}
    case None{}:
      Pending{f, List.append(&2, String, vetoes, Jev.correspondence_vetoes(Jev.Unverified{})),
        None{}}

def pending_of.if(ask: Bool, f: Jev.Fetched, vetoes: List<&2, String>, m: I.Msg) -> Pending:
  match ask:
    case True{}:
      pending_of.put(f, vetoes, sender_of(m))
    case False{}:
      Pending{f, vetoes, None{}}

def pending_of.text(
  c: Jev.Content,
  f: Jev.Facts,
  +t: Jev.Text,
  +vetoes: List<&2, String>,
  m: I.Msg
) -> Pending:
  pending_of.if(Jev.may_review(c, Jev.text_whole(t), vetoes), Jev.Fetched{f, t, 0}, vetoes, m)

# A message with its code vetoes; its sender is looked up only while it
# can still be found safe to delete.
def pending_of(c: Jev.Content, now: U32, +m: I.Msg) -> Pending:
  +f = Jev.facts_of(m)
  pending_of.text(c, f, Jev.text_of(m, jev_max()), Jev.code_vetoes(f, now), m)

def pendings(+c: Jev.Content, +now: U32, ms: List<&2, I.Msg>) -> List<&2, Pending>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      pending_of(c, now, m) <> pendings(c, now, t)

def pending_uid(p: Pending) -> U32:
  Pending{Jev.Fetched{f, t, r}, vetoes, sender} = p
  Jev.facts_uid(f)

# The senders still in question, each once, in order.
def senders(ps: List<&2, Pending>, +seen: List<&2, String>) -> List<&2, String>:
  match ps:
    case Nil{}:
      []
    case Pending{f, vetoes, Some{+a}} <> t:
      +fresh = Bool.not(C.is_in(a, seen))
      List.filter.put(String, a, senders(t, Bool.pick(List<&2, String>, fresh, a <> seen, seen)),
        fresh)
    case _ <> t:
      senders(t, seen)

# What the Sent search found for a sender: None when no Sent folder is
# known, else the addresses it found mail to.
def correspondence(written: Maybe<&2, List<&2, String>>, a: String) -> Jev.Correspondence:
  match written:
    case None{}:
      Jev.Unverified{}
    case Some{ws}:
      Bool.pick(Jev.Correspondence, C.is_in(a, ws), Jev.Correspondent{}, Jev.Stranger{})

def first_contact(c: Jev.Correspondence) -> Maybe<&2, Bool>:
  match c:
    case Jev.Correspondent{}:
      Some{False{}}
    case Jev.Stranger{}:
      Some{True{}}
    case Jev.Unverified{}:
      None{}

def settled.put(
  sender: Maybe<&2, String>,
  f: Jev.Fetched,
  vetoes: List<&2, String>,
  written: Maybe<&2, List<&2, String>>
) -> Pending:
  match sender:
    case Some{+a}:
      +state = correspondence(written, a)
      Pending{Jev.first_contact(f, a, first_contact(state)),
        List.append(&2, String, vetoes, Jev.correspondence_vetoes(state)), None{}}
    case None{}:
      Pending{f, vetoes, None{}}

def settled(ps: List<&2, Pending>, +written: Maybe<&2, List<&2, String>>) -> List<&2, Pending>:
  match ps:
    case Nil{}:
      []
    case Pending{f, vetoes, sender} <> t:
      settled.put(sender, f, vetoes, written) <> settled(t, written)

def settle(t: Triaging, written: Maybe<&2, List<&2, String>>) -> Triaging:
  Triaging{call, c, cats, opts, roles, caps, review, found, not_found} = t
  Triaging{call, c, cats, opts, roles, caps, review, settled(found, written), not_found}

# Whether a message is asked about in a request of its own.
def asked_alone(c: Jev.Content, p: Pending) -> Bool:
  Pending{Jev.Fetched{_, text, _}, vetoes, _} = p
  Jev.may_review(c, Jev.text_whole(text), vetoes)

# The messages asked about together (`alone` False) or one per request.
def asked_messages(+c: Jev.Content, ps: List<&2, Pending>, +alone: Bool)
  -> List<&2, Jev.Fetched>:
  match ps:
    case Nil{}:
      []
    case +p <> t:
      Pending{f, vetoes, sender} = p
      List.filter.put(Jev.Fetched, f, asked_messages(c, t, alone),
        Bool.not(Bool.xor(asked_alone(c, p), alone)))

def requests_alone(+c: Jev.Content, fs: List<&2, Jev.Fetched>, +opts: Jev.Options,
  +redaction: Jev.Redaction)
  -> List<&2, Jev.Step>:
  match fs:
    case Nil{}:
      []
    case f <> t:
      List.append(&2, Jev.Step, Jev.requests_masked(c, [f], opts, redaction),
        requests_alone(c, t, opts, redaction))

# The code's vetoes of the message `uid`; a message the call did not check
# (which does not happen) counts as vetoed.
def vetoes_of(ps: List<&2, Pending>, +uid: U32) -> List<&2, String>:
  match ps:
    case Nil{}:
      ["it was not checked"]
    case +p <> t:
      Pending{f, vetoes, sender} = p
      Bool.pick(List<&2, String>, U32.is_eq(pending_uid(p), uid), vetoes, vetoes_of(t, uid))

def rechecked.put(flags: Maybe<&2, List<&2, String>>, p: Pending) -> Pending:
  match flags:
    case None{}:
      p
    case Some{fs}:
      Pending{f, vetoes, sender} = p
      Pending{f, List.append(&2, String, vetoes, Jev.flag_vetoes(fs)), sender}

# The messages with the vetoes of the flags read again (`ms`, the messages
# bound for review): one flagged or answered since the first read is kept.
# The last FETCH of a message counts, as a later unsolicited one may report
# a flag set since.
def rechecked(ps: List<&2, Pending>, +ms: List<&2, I.Msg>) -> List<&2, Pending>:
  match ps:
    case Nil{}:
      []
    case +p <> t:
      rechecked.put(last_flags(ms, pending_uid(p), None{}), p) <> rechecked(t, ms)

def filing_of(+x: Jev.Answered, c: Jev.Content, none: String, found: List<&2, Pending>)
  -> Filing:
  +f = Jev.answered_facts(x)
  +vetoes = vetoes_of(found, Jev.facts_uid(f))
  +a = Jev.answers_of(x)
  +v = Jev.verdict(c, Jev.facts_body(f), vetoes, a)
  Filing{x, v, vetoes, Jev.filing(v, Jev.category_of(Jev.answers_category(a), [], none))}

def answered_uid(x: Jev.Answered) -> U32:
  Jev.facts_uid(Jev.answered_facts(x))

def filings(
  xs: List<&2, Jev.Answered>,
  +c: Jev.Content,
  +none: String,
  +found: List<&2, Pending>
) -> List<&2, Filing>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      filing_of(x, c, none, found) <> filings(t, c, none, found)

def placements(fs: List<&2, Filing>) -> List<&2, Ops.Placement>:
  match fs:
    case Nil{}:
      []
    case Filing{x, v, vetoes, action} <> t:
      Ops.Placement{answered_uid(x), action} <> placements(t)

# The UIDs filing sends to review.
def to_review(fs: List<&2, Filing>) -> List<&2, U32>:
  match fs:
    case Nil{}:
      []
    case Filing{x, v, vetoes, Ops.ToReview{}} <> t:
      answered_uid(x) <> to_review(t)
    case _ <> t:
      to_review(t)

def filing_jsons(
  fs: List<&2, Filing>,
  +c: Jev.Content,
  +none: String,
  +folder: String
) -> List<&2, J.Json>:
  match fs:
    case Nil{}:
      []
    case Filing{x, v, vetoes, action} <> t:
      J.obj(Jev.answered_kvs(x, c, [], none, [
        J.kv("verdict", J.str(Jev.verdict_name(v))),
        J.kv("vetoes", J.strs(vetoes)),
        J.kv("destination", maybe_str(Ops.destination(folder, action)))
      ])) <> filing_jsons(t, c, none, folder)

def uids_text(xs: List<&2, U32>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case x <> t:
      ("UID " ++ U32.show(x)) <> uids_text(t)

def review_needed_problem.if(fine: Bool, uids: List<&2, U32>, review: String) -> String:
  match fine:
    case True{}:
      ""
    case False{}:
      "Jev found " ++ String.join(uids_text(uids), ", ") ++ " safe to delete, but \"" ++
        Ops.review_folder() ++ "\" cannot take them: " ++ review

# Why the messages sent to review (`uids`) cannot go there: `review`, why
# the review folder cannot take mail.
def review_needed_problem(+uids: List<&2, U32>, +review: String) -> String:
  review_needed_problem.if(List.is_empty(&2, U32, uids) || String.is_empty(review), uids, review)

# The moves need MOVE or UIDPLUS (see plan_move), and the plan's own check
# of them must pass, which leaves no plan at all when it fails.
def moves_problem(+moving: Bool, move: Bool, uidplus: Bool, planned: Bool) -> String:
  Bool.pick(String, moving && Bool.not(move || uidplus), no_move_problem(),
    Bool.pick(String, moving && Bool.not(planned),
      "the moves failed the triage plan's own check", ""))

# Where the moves stand: the result of each move made so far (newest
# first), and whether one did not finish, which stops the rest.
type Moved is Data:
  Moved{results: List<&2, J.Json>, stopped: Bool}

def moved_error(dest: String, m: String) -> J.Json:
  J.obj([J.kv("ok", J.bool(False{})), J.kv("destination", J.str(dest)), J.kv("error", J.str(m))])

def moved_add(o: Policy.Out, dest: String, results: List<&2, J.Json>) -> Moved:
  match o:
    case Policy.Ok{j}:
      Moved{j <> results, False{}}
    case Policy.Err{m}:
      Moved{moved_error(dest, m) <> results, True{}}
    case Policy.CodedErr{e}:
      Moved{moved_error(dest, Policy.error_message(e)) <> results, True{}}
    case Policy.Partial{j}:
      Moved{j <> results, True{}}

# One move, unless an earlier one did not finish.
def triage_moving.step(
  m: Ops.FolderUids,
  p: List<&2, I.Cmd>,
  folder: String,
  method: MoveMethod,
  uidv: U32,
  s: Moved
) -> IO(Moved):
  Ops.FolderUids{+dest, uids} = m
  match s:
    case Moved{results, True{}}:
      IO.pure(Moved, Moved{results, True{}})
    case Moved{results, False{}}:
      do IO<Moved>:
        o : Policy.Out <- move_plan.run(p, folder, uids, dest, method, uidv, False{})
        return moved_add(o, dest, results)

# Runs each move's plan in turn, each in a session of its own.
def triage_moving(
  ms: List<&2, Ops.FolderUids>,
  ps: List<&2, List<&2, I.Cmd>>,
  +folder: String,
  +method: MoveMethod,
  +uidv: U32,
  s: Moved
) -> IO(Moved):
  match ms:
    case Nil{}:
      IO.pure(Moved, s)
    case m <> mt:
      match ps:
        case Nil{}:
          IO.pure(Moved, s)
        case p <> pt:
          do IO<Moved>:
            next : Moved <- triage_moving.step(m, p, folder, method, uidv, s)
            triage_moving(mt, pt, folder, method, uidv, next)

# The moves' result. A move that did not finish stopped the rest: those
# before it are done, so the call is partial.
def triage_result(s: Moved) -> Policy.Out:
  match s:
    case Moved{results, False{}}:
      ok_obj([J.kv("moves", J.arr(List.reverse(&2, J.Json, results)))])
    case Moved{results, True{}}:
      Policy.Partial{J.obj([
        J.kv("ok", J.bool(False{})),
        J.kv("partial", J.bool(True{})),
        J.kv("message", J.str("a move did not finish, so the moves after it were not made; " ++
          "see moves, and check its destination before running mail_triage again")),
        J.kv("moves", J.arr(List.reverse(&2, J.Json, results)))
      ])}

def triage_filed.run(
  ms: List<&2, Ops.FolderUids>,
  ps: List<&2, List<&2, I.Cmd>>,
  folder: String,
  method: MoveMethod,
  uidv: U32
) -> IO(Policy.Out):
  do IO<Policy.Out>:
    s : Moved <- triage_moving(ms, ps, folder, method, uidv, Moved{[], False{}})
    return triage_result(s)

# The call's own fields come first in its result. A refusal still reports
# them, every message's verdict and destination included, though nothing
# moved.
def triage_filed.if(
  problem: String,
  kvs: List<&2, J.Json>,
  dry: Bool,
  ms: List<&2, Ops.FolderUids>,
  +plans: List<&2, List<&2, I.Cmd>>,
  folder: String,
  method: MoveMethod,
  uidv: U32
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(with_fields_first(Policy.Partial{J.obj([
        J.kv("ok", J.bool(False{})),
        J.kv("error", J.str(SCon{h, t} ++ "; nothing was moved"))
      ])}, kvs))
    case SNil{}:
      do IO<Policy.Out>:
        o : Policy.Out <- preview_or_run(dry, ImapPlans{plans}, triage_filed.run(ms, plans,
          folder, method, uidv))
        return with_fields_first(o, kvs)

def triage_fields(
  +folder: String, uidv: U32, +c: Jev.Content, cats: List<&2, String>, none: String,
  fs: List<&2, Filing>, not_found: List<&2, U32>, reqs: List<&2, J.Json>
) -> List<&2, J.Json>:
  [
    J.kv("folder", J.str(folder)),
    J.kv("uidvalidity", J.num(uidv)),
    J.kv("content", J.str(Jev.content_name(c))),
    J.kv("categories", J.strs(cats)),
    J.kv("messages", J.arr(filing_jsons(fs, c, none, folder))),
    J.kv("not_found", uids_json(not_found)),
    J.kv("requests", J.arr(List.reverse(&2, J.Json, reqs)))
  ]

# Files the messages Jev answered about (`xs`, in UID order), with the
# vetoes of the flags read again (`reread`): the review folder must be able
# to take any message sent to review, and the server must be able to move.
def triage_filed(
  xs: List<&2, Jev.Answered>,
  reqs: List<&2, J.Json>,
  reread: List<&2, I.Msg>,
  t: Triaging
) -> IO(Policy.Out):
  Triaging{Triage{+folder, uids, +uidv, dry, _, _}, +c, +cats, opts, roles, +caps, review, found,
    not_found} = t
  TriageOptions{Jev.Options{purpose, json, +none}, _} = opts
  +fs = filings(xs, c, none, rechecked(found, reread))
  +moves = Ops.triage_moves(folder, placements(fs))
  +move = I.has_cap(caps, "MOVE")
  +uidplus = I.has_cap(caps, "UIDPLUS")
  +plans = Ops.plan_triage(folder, cats, roles, moves, move, uidplus, uidv)
  kvs = triage_fields(folder, uidv, c, cats, none, fs, not_found, reqs)
  problem = first_of(review_needed_problem(to_review(fs), review),
    moves_problem(Bool.not(List.is_empty(&2, Ops.FolderUids, moves)), move, uidplus,
      Bool.not(List.is_empty(&2, List<&2, I.Cmd>, plans))))
  triage_filed.if(problem, kvs, dry, moves, plans, folder, MoveMethod{move, uidplus}, uidv)

def triage_reread(r: Run(), xs: List<&2, Jev.Answered>, reqs: List<&2, J.Json>, t: Triaging)
  -> IO(Policy.Out):
  match r:
    case Fail{m}:
      Policy.ToolError{msg, code, _} = m
      Triaging{Triage{folder, _, uidv, _, _, _}, +c, cats, TriageOptions{opts, _}, _, _, _, found,
        not_found} = t
      +none = Jev.options_none(opts)
      fs = filings(xs, c, none, found)
      pure_out(gate_blocked.coded("cannot read the flags of the messages for review again (" ++
        msg ++ "); nothing was moved", code,
        triage_fields(folder, uidv, c, cats, none, fs, not_found, reqs)))
    case Done{lines}:
      triage_filed(xs, reqs, I.flag_fetches(lines), t)

def triage_review.if(
  skip: Bool,
  folder: String,
  uids: List<&2, U32>,
  xs: List<&2, Jev.Answered>,
  reqs: List<&2, J.Json>,
  t: Triaging
) -> IO(Policy.Out):
  match skip:
    case True{}:
      triage_filed(xs, reqs, [], t)
    case False{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_reread_flags(folder, uids))
        triage_reread(r, xs, reqs, t)

# Reads the flags of the messages bound for review again, in a short
# read-only session of their own just before the moves; there is nothing to
# read when none is, or when the review folder cannot take them (the call
# is then refused).
def triage_review(+xs: List<&2, Jev.Answered>, reqs: List<&2, J.Json>, +t: Triaging)
  -> IO(Policy.Out):
  Triaging{Triage{folder, uids, uidv, dry, _, _}, c, cats, TriageOptions{Jev.Options{p, json, none}, _}, roles, caps,
    review, found, not_found} = t
  +bound = to_review(filings(xs, c, none, found))
  triage_review.if(List.is_empty(&2, U32, bound) || Bool.not(String.is_empty(review)), folder,
    bound, xs, reqs, t)

def sort_answers(xs: List<&2, Jev.Answered>) -> List<&2, Jev.Answered>:
  List.sort(~Jev.Answered, ~(a => b => U32.is_le(answered_uid(a), answered_uid(b))), xs)

def triage_stopped(stopped: Stopped, t: Triaging) -> Policy.Out:
  Stopped{m, Progress{xs, +reqs}} = stopped
  Triaging{Triage{+folder, _, uidv, _, _, _}, +c, cats, TriageOptions{opts, _}, _, _, _, found, not_found} = t
  +none = Jev.options_none(opts)
  fs = filings(sort_answers(progress_answers(xs, reqs)), c, none, found)
  gate_blocked(m ++ "; nothing was moved", triage_fields(folder, uidv, c, cats, none, fs,
    not_found, request_reports(reqs)))

def triage_answered(r: Tally(), t: Triaging) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(triage_stopped(m, t))
    case Done{Progress{xs, +reqs}}:
      triage_review(sort_answers(progress_answers(xs, reqs)), request_reports(reqs), t)

type FilingLevel is Data:
  FilingLevel{route: Tree.Route, menu: Maybe<&2, Tree.Menu>, requests: List<&2, RequestLog>}

def LevelResult() -> Data:
  Result<&2, &2, Stopped, FilingLevel>

def filing_level(+route: Tree.Route, reqs: List<&2, RequestLog>) -> FilingLevel:
  FilingLevel{route, Tree.menu(route), reqs}

def filing_level_recorded(route: Tree.Route, p: Progress) -> FilingLevel:
  Progress{_, reqs} = p
  filing_level(route, reqs)

def filing_level_reply(
  answer: Maybe<&2, J.Json> & Maybe<&2, U32>,
  menu: Tree.Menu,
  strict: Jev.Strictness,
  uid: U32,
  p: Progress
) -> LevelResult():
  match answer:
    case (None{}, _):
      Fail{Stopped{"TypeSafe's answer is not the JSON MailBend asked for", p}}
    case (Some{answers}, tokens):
      next = Tree.level_route(menu, strict, uid, answers)
      Done{filing_level_recorded(next, receipt(p, Delivered{tokens}))}

def filing_level_answer(result: RequestResult, count: Nat, menu: Tree.Menu,
  strict: Jev.Strictness, uid: U32) -> LevelResult():
  RequestResult{r, p} = result
  match r:
    case AskAnswered{body}:
      filing_level_reply(Jev.raw_reply(body, count), menu, strict, uid, p)
    case AskFailed{m}:
      Fail{Stopped{m, p}}
    case AskRefused{m}:
      Fail{Stopped{m, p}}
    case AskNotSent{m}:
      Fail{Stopped{m, receipt(p, NotSent{})}}

def filing_level_request(steps: List<&2, Jev.Step>, count: Nat, menu: Tree.Menu,
  strict: Jev.Strictness, uid: U32, reqs: List<&2, RequestLog>) -> IO(LevelResult()):
  match steps:
    case Jev.Ask{+entries} <> Nil{}:
      do IO<LevelResult()>:
        reply : RequestResult <- logged_ask(Retried{}, Jev.plain_cargo(Jev.request_body(entries)),
          entries, Progress{[], reqs})
        return filing_level_answer(reply, count, menu, strict, uid)
    case _:
      IO.pure(LevelResult(), Done{filing_level(Tree.Route{None{}, None{}}, reqs)})

def ask_filing_level(fits: Bool, +menu: Tree.Menu, +strict: Jev.Strictness,
  +uid: U32, c: Jev.Content, f: Jev.Fetched, reqs: List<&2, RequestLog>,
  redaction: Jev.Redaction) -> IO(LevelResult()):
  match fits:
    case False{}:
      IO.pure(LevelResult(), Fail{Stopped{"a hierarchy level exceeds TypeSafe's 255 choices; use within",
        Progress{[], reqs}}})
    case True{}:
      +qs = Tree.level_questions(menu, strict, uid)
      opts : Jev.Options = Jev.Options{Jev.Choosing{qs}, [], ""}
      filing_level_request(Jev.requests_masked(c, [f], opts, redaction),
        List.length(&2, J.Json, qs), menu, strict, uid, reqs)

def follow_filing_tree(fuel: Nat, state: LevelResult(), +strict: Jev.Strictness,
  +uid: U32, +c: Jev.Content, +f: Jev.Fetched, +redaction: Jev.Redaction) -> IO(LevelResult()):
  match fuel state:
    case 1n+left Done{+level}:
      FilingLevel{_, menu, reqs} = level
      match menu:
        case None{}:
          IO.pure(LevelResult(), Done{level})
        case Some{+active}:
          do IO<LevelResult()>:
            next : LevelResult() <- ask_filing_level(Tree.menu_fits(active),
              active, strict, uid, c, f, reqs, redaction)
            follow_filing_tree(left, next, strict, uid, c, f, redaction)
    case _ _:
      IO.pure(LevelResult(), state)

def fetched_by_uid(fs: List<&2, Jev.Fetched>, +uid: U32) -> Maybe<&2, Jev.Fetched>:
  match fs:
    case Nil{}:
      None{}
    case Jev.Fetched{+facts, text, reserve} <> rest:
      Bool.pick(Maybe<&2, Jev.Fetched>, U32.is_eq(Jev.facts_uid(facts), uid),
        Some{Jev.Fetched{facts, text, reserve}}, fetched_by_uid(rest, uid))

def hierarchy_pick(folder: Maybe<&2, String>) -> Jev.Pick:
  match folder:
    case None{}:
      Jev.NoPick{}
    case Some{name}:
      Jev.Picked{name, Jev.High{}}

def hierarchy_message.put(level: LevelResult(), x: Jev.Answered, done: List<&2, Jev.Answered>)
  -> Tally():
  match level:
    case Fail{Stopped{m, Progress{_, reqs}}}:
      Fail{Stopped{m, Progress{x <> done, reqs}}}
    case Done{FilingLevel{route, _, reqs}}:
      Done{Progress{Jev.assign_category(x, hierarchy_pick(Tree.winner(route))) <> done, reqs}}

def hierarchy_message(x: Jev.Answered, f: Maybe<&2, Jev.Fetched>, h: Hierarchy,
  c: Jev.Content, progress: Progress, redaction: Jev.Redaction) -> IO(Tally()):
  match x f:
    case Jev.Answered{+facts, +a} Some{fetched}:
      Hierarchy{strict, root} = h
      Progress{done, reqs} = progress
      start : LevelResult() = Done{filing_level(root, reqs)}
      do IO<Tally()>:
        level : LevelResult() <-
          follow_filing_tree(12n, start, strict, Jev.facts_uid(facts), c, fetched, redaction)
        return hierarchy_message.put(level, Jev.Answered{facts, a}, done)
    case _ _:
      IO.pure(Tally(), Done{progress_add(progress, [x])})

def hierarchy_messages(xs: List<&2, Jev.Answered>, +found: List<&2, Jev.Fetched>,
  +h: Hierarchy, +c: Jev.Content, r: Tally(), +redaction: Jev.Redaction) -> IO(Tally()):
  match xs r:
    case Con{+x, rest} Done{p}:
      do IO<Tally()>:
        next : Tally() <-
          hierarchy_message(x, fetched_by_uid(found, answered_uid(x)), h, c, p, redaction)
        hierarchy_messages(rest, found, h, c, next, redaction)
    case _ Fail{Stopped{m, p}}:
      IO.pure(Tally(), Fail{Stopped{m, progress_add(p, xs)}})
    case _ _:
      IO.pure(Tally(), r)

def triage_hierarchy(h: Maybe<&2, Hierarchy>, r: Tally(), c: Jev.Content,
  found: List<&2, Jev.Fetched>, redaction: Jev.Redaction) -> IO(Tally()):
  match h r:
    case Some{tree} Done{Progress{xs, reqs}}:
      hierarchy_messages(xs, found, tree, c, Done{Progress{[], reqs}}, redaction)
    case _ _:
      IO.pure(Tally(), r)

# Asks Jev about every message: those that can still be found safe to
# delete one per request, the others in batches.
def triage_ask(+t: Triaging) -> IO(Policy.Out):
  Triaging{call, +c, cats, TriageOptions{+opts, +hierarchy}, roles, caps, review, +found, not_found} = t
  names = Bool.pick(List<&2, String>, Maybe.is_none(&2, Hierarchy, hierarchy), cats, [])
  do IO<Policy.Out>:
    +sender_mode : Jev.SenderMode <- jev_sender_mode()
    +mask : Bool <- otp_jev()
    +batched : List<&2, Jev.Fetched> =
      Jev.prepare_senders(asked_messages(c, found, False{}), sender_mode)
    +singles : List<&2, Jev.Fetched> =
      Jev.prepare_senders(asked_messages(c, found, True{}), sender_mode)
    +all_fetched : List<&2, Jev.Fetched> = List.append(&2, Jev.Fetched, batched, singles)
    +redaction : Jev.Redaction = Jev.fetched_redaction(mask, all_fetched, Map.new(&2, Bool))
    steps : List<&2, Jev.Step> = List.append(&2, Jev.Step,
      Jev.requests_masked(c, batched, opts, redaction), requests_alone(c, singles, opts, redaction))
    r : Tally() <- ask_all(Retried{}, steps, Jev.option_keys(names, opts))
    routed : Tally() <- triage_hierarchy(hierarchy, r, c, all_fetched, redaction)
    out : Policy.Out <- triage_answered(routed, t)
    return OtpOut.finish_with(out, mask, OtpRead.empty(), Jev.redaction_codes(redaction))

def triage_contact_state(+known: List<&2, String>, complete: Bool, p: Pending) -> Pending:
  match p:
    case Pending{f, vetoes, None{}}:
      Pending{f, vetoes, None{}}
    case Pending{f, vetoes, Some{+a}}:
      state = Bool.pick(Maybe<&2, List<&2, String>>, complete || C.is_in(a, known),
        Some{known}, None{})
      settled.put(Some{a}, f, vetoes, state)

def triage_candidate_state(+p: Pending, +address: String, +known: List<&2, String>,
  complete: Bool) -> Pending:
  match p:
    case Pending{f, vetoes, Some{+a}}:
      Bool.pick(Pending, String.eq(a, address) || C.is_in(a, known),
        triage_contact_state(known, complete && String.eq(a, address), p), p)
    case _:
      p

def triage_candidate_states(ps: List<&2, Pending>, +address: String,
  +known: List<&2, String>, +complete: Bool) -> List<&2, Pending>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      triage_candidate_state(p, address, known, complete) <>
        triage_candidate_states(t, address, known, complete)

def triage_candidates_put(scan: ContactScan, address: String, t: Triaging) -> Triaging:
  ContactScan{f, v, cs, n, complete, reason} = scan
  Triaging{call, c, cats, opts, roles, caps, review, found, missing} = t
  Triaging{call, c, cats, opts, roles, caps, review,
    triage_candidate_states(found, address, Contacts.keys(cs), complete), missing}

def triage_candidate_uidv(expected: Maybe<&2, U32>, uidv: U32) -> Bool:
  match expected:
    case None{}:
      True{}
    case Some{v}:
      U32.is_eq(v, uidv)

type CandidateState is Data:
  CandidateState{uidv: Maybe<&2, U32>, triage: Triaging}

def triage_candidates.accept(valid: Bool, scan: ContactScan, address: String,
  uidv: U32, t: Triaging) -> Result<&2, &2, String, CandidateState>:
  match valid:
    case False{}:
      Fail{"Sent UIDVALIDITY changed between candidate searches"}
    case True{}:
      Done{CandidateState{Some{uidv}, triage_candidates_put(scan, address, t)}}

def triage_candidates.set(scan: ContactScan, address: String, expected: Maybe<&2, U32>,
  t: Triaging) -> Result<&2, &2, String, CandidateState>:
  match scan:
    case ContactScan{f, None{}, cs, n, complete, Some{reason}}:
      Fail{Policy.error_message(reason)}
    case ContactScan{f, None{}, cs, n, complete, None{}}:
      Fail{""}
    case ContactScan{f, Some{+v}, cs, n, complete, reason}:
      triage_candidates.accept(triage_candidate_uidv(expected, v),
        ContactScan{f, Some{v}, cs, n, complete, reason}, address, v, t)

# Settled messages no longer carry a sender. Exact positives can therefore
# skip later searches without sharing another sender's negative coverage.
def triage_candidates.needed(address: String, t: Triaging) -> Bool:
  Triaging{call, c, cats, opts, roles, caps, review, found, missing} = t
  C.is_in(address, senders(found, []))

def triage_candidates.scan(needed: Bool, +address: String,
  expected: Maybe<&2, U32>, t: Triaging, folder: String, now: U32)
  -> IO(Result<&2, &2, String, CandidateState>):
  match needed:
    case False{}:
      IO.pure(Result<&2, &2, String, CandidateState>, Done{CandidateState{expected, t}})
    case True{}:
      do IO<Result<&2, &2, String, CandidateState>>:
        scan : ContactScan <- contacts_candidates(folder, address, now)
        return triage_candidates.set(scan, address, expected, t)

def triage_candidates(addrs: List<&2, String>,
  state: Result<&2, &2, String, CandidateState>, +folder: String, +now: U32) -> IO(Policy.Out):
  match addrs state:
    case _ Fail{reason}:
      pure_out(Policy.Err{"cannot verify Sent correspondence (" ++ reason ++ "); nothing was moved"})
    case Nil{} Done{CandidateState{expected, t}}:
      triage_ask(t)
    case +a <> rest Done{CandidateState{expected, +t}}:
      do IO<Policy.Out>:
        next : Result<&2, &2, String, CandidateState> <- triage_candidates.scan(
          triage_candidates.needed(a, t), a, expected, t, folder, now)
        triage_candidates(rest, next, folder, now)

def triage_sent.put(sent: Maybe<&2, String>, addrs: List<&2, String>,
  t: Triaging) -> IO(Policy.Out):
  match sent:
    case None{}:
      triage_ask(settle(t, None{}))
    case Some{box}:
      do IO<Policy.Out>:
        now : U32 <- now_seconds()
        triage_candidates(addrs, Done{CandidateState{None{}, t}}, box, now)

def triage_sent.if(
  no_senders: Bool,
  sent: Maybe<&2, String>,
  addrs: List<&2, String>,
  t: Triaging
) -> IO(Policy.Out):
  match no_senders:
    case True{}:
      triage_ask(t)
    case False{}:
      triage_sent.put(sent, addrs, t)

# Searches the Sent folder, read-only, for mail to each sender still in
# question; without a known Sent folder, whether the user wrote to them
# cannot be told, which vetoes the review.
def triage_sent(+t: Triaging, sent: Maybe<&2, String>) -> IO(Policy.Out):
  Triaging{call, c, cats, opts, roles, caps, review, found, not_found} = t
  +addrs = senders(found, [])
  triage_sent.if(List.is_empty(&2, String, addrs), sent, addrs, t)

def triage_folders.if(
  problem: String,
  +folders: Policy.Folders,
  +lines: List<&2, I.RLine>,
  +call: Triage,
  +c: Jev.Content,
  now: U32,
  cats: List<&2, String>,
  opts: TriageOptions
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      Triage{folder, +uids, uidv, dry, _, _} = call
      +ms = fetched_msgs(lines, uids, Jev.is_body(c))
      +roles = role_folders(folders)
      triage_sent(Triaging{call, c, cats, opts, roles, I.caps(lines),
        review_problem(folders, roles), pendings(c, now, ms), minus(uids, msg_uids(ms))},
        sent_of(folders))

def hierarchy_path(scope: Maybe<&2, CategoryRoot>, delim: String,
  parts: List<&2, String>) -> Tree.Path():
  match scope:
    case None{}:
      Tree.prefixes(parts, delim, "")
    case Some{CategoryRoot{root, _}}:
      Tree.from_within(root, Tree.prefixes(parts, delim, ""))

def hierarchy_paths(+g: Guard, +scope: Maybe<&2, CategoryRoot>, paths: List<&2, MailboxPath>)
  -> List<&2, Tree.Path()>:
  match paths:
    case Nil{}:
      []
    case +path <> rest:
      MailboxPath{+name, +delim, parts, _} = path
      List.filter.put(Tree.Path(), hierarchy_path(scope, delim, parts),
        hierarchy_paths(g, scope, rest), category_eligible(g, path) && subtree_member(scope, name, delim))

def triage_options(hierarchical: Bool, +strict: Jev.Strictness, paths: List<&2, Jev.CategoryPath>,
  +g: Guard, scope: Maybe<&2, CategoryRoot>) -> TriageOptions:
  match hierarchical:
    case False{}:
      TriageOptions{Jev.classification_options(strict, paths), None{}}
    case True{}:
      root = Tree.root(hierarchy_paths(g, scope, guard_paths(g)))
      TriageOptions{Jev.signal_options(), Some{Hierarchy{strict, root}}}

def triage_options_problem(c: Jev.Content, cats: List<&2, String>, opts: TriageOptions) -> String:
  match opts:
    case TriageOptions{signals, None{}}:
      jev_options_problem(c, cats, signals, "")
    case TriageOptions{signals, Some{_}}:
      jev_options_problem(c, [], signals, "")

# The categories come from the folders LIST gave in the same session as the
# fetch, as for mail_classify; triage takes no candidates.
def triage_scoped(
  scoped: Result<&2, &2, String, Maybe<&2, CategoryRoot>>,
  +g: Guard,
  folders: Policy.Folders,
  lines: List<&2, I.RLine>,
  +call: Triage,
  +c: Jev.Content,
  now: U32,
  strict: Jev.Strictness
) -> IO(Policy.Out):
  match scoped:
    case Fail{m}:
      pure_out(Policy.Err{m ++ "; nothing was moved"})
    case Done{+scope}:
      Triage{folder, _, _, _, _, hierarchical} = call
      +paths = category_paths(g, scope)
      +cats = Jev.path_names(paths)
      +opts = triage_options(hierarchical, strict, paths, g, scope)
      problem = first_of(source_review_problem(g, folder),
        triage_options_problem(c, cats, opts))
      triage_folders.if(problem, folders, lines, call, c, now, cats, opts)

def triage_folders(
  f: Fs(),
  lines: List<&2, I.RLine>,
  +call: Triage,
  +c: Jev.Content,
  now: U32,
  strict: Jev.Strictness
) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      pure_out(Policy.Err{Policy.error_message(m) ++ "; nothing was moved"})
    case Done{+folders}:
      Triage{_, _, _, _, within, _} = call
      +g = guard_for(folders)
      triage_scoped(category_scope(within, g), g, folders, lines, call, c, now, strict)

def triage_found.if(problem: String, +lines: List<&2, I.RLine>, call: Triage, c: Jev.Content)
  -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.error(SCon{h, t}, Policy.StaleUidValidity{}))
    case SNil{}:
      do IO<Policy.Out>:
        strict : Jev.Strictness <- configured_strictness()
        f : Fs() <- folders_io(lines)
        now : U32 <- now_seconds()
        triage_folders(f, lines, call, c, now, strict)

def triage_found(r: Run(), +call: Triage, c: Jev.Content) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      Triage{_, _, uidv, _, _, _} = call
      triage_found.if(uidv_problem(lines, uidv), lines, call, c)

def triage_run(r: Result<&2, &2, String, Triage>, +c: Jev.Content) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{+call}:
      Triage{folder, uids, _, _, _, _} = call
      do IO<Policy.Out>:
        senders : Bool <- sender_opted_in()
        run : Run() <- sender_fetch(senders,
          Ops.plan_classify(folder, uids, Jev.is_body(c), jev_max()))
        triage_found(run, call, c)

# mail_triage reads like mail_classify (EXAMINE, BODY.PEEK) and then only
# moves, each message at most once, through Ops.plan_triage.
def t_triage(args: J.Json, jev: Jev.Switch) -> IO(Policy.Out):
  match jev:
    case Jev.On{c}:
      triage_run(triage_request(args), c)
    case Jev.Off{}:
      pure_out(Policy.Err{Policy.jev_off("mail_triage")})

# Read annotations
# ================

# With Jev on, mail_get, mail_search, mail_get_new and mail_get_thread add a
# jev object to each message they show, once it has been read (see Jev's
# Annotations). A list read asks in headers mode, numbering its messages by
# position, since a thread's may come from several folders and share UIDs;
# mail_get asks with the configured content. The category options are the
# folders, as for mail_classify, read in a session of their own. Whatever
# fails, the read's result is still returned, its messages unchecked.

# A read to annotate: its result's fields, whether they list the messages
# (else they are the one message read whole), the content Jev is asked
# with, and the messages as Jev may see them.
type Annotation is Data:
  Annotation{fields: J.Json, listed: Bool, content: Jev.Content, msgs: List<&2, Jev.Fetched>,
    known: OtpRead.Matches}

# The messages of a list read in headers mode, numbered from `n`.
def listed_fetched(ms: List<&2, I.Msg>, +n: U32) -> List<&2, Jev.Fetched>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      Jev.Fetched{Jev.numbered(Jev.facts_of(m), n), Jev.MessageText{"", Jev.Complete{}}, 0} <>
        listed_fetched(t, (n + 1 : U32))

# The message mail_get read whole; its text only in body mode.
def whole_fetched(c: Jev.Content, +m: I.Msg, max: U32, signals: Content.BodySignals) -> Jev.Fetched:
  match c:
    case Jev.Headers{}:
      Jev.Fetched{Jev.whole_facts(m),
        Jev.MessageText{"", Jev.Complete{}}, 0}
    case Jev.Body{}:
      Jev.Fetched{Jev.with_read_signals(Jev.whole_facts(m), signals), Jev.text_of(m, max), 0}

def whole_for_annotation(on: Bool, c: Jev.Content, +m: I.Msg, +max: U32, signals: Content.BodySignals)
  -> Jev.Fetched:
  match on c:
    case True{} Jev.Body{}:
      Screen.phishing_body.with_fetched(m, max, whole_fetched(Jev.Body{}, m, max, signals))
    case _ _:
      whole_fetched(c, m, max, signals)

def with_jev(item: J.Json, j: J.Json) -> J.Json:
  match item:
    case J.JObj{kvs}:
      J.JObj{J.chain(List.append(&2, J.Json, J.unchain(kvs), [J.kv("jev", j)]))}
    case _:
      item

# Each item with the next jev object.
def jev_items(items: List<&2, J.Json>, js: List<&2, J.Json>) -> List<&2, J.Json>:
  match items:
    case Nil{}:
      []
    case i <> t:
      match js:
        case Nil{}:
          i <> t
        case j <> u:
          with_jev(i, j) <> jev_items(t, u)

def messages_jevs.if(messages: Bool, k: String, items: J.Json, js: List<&2, J.Json>) -> J.Json:
  match messages:
    case True{}:
      J.kv(k, J.JArr{J.chain(jev_items(J.unchain(items), js))})
    case False{}:
      J.kv(k, J.JArr{items})

# A result's fields, with the jev objects `js` added in order to the items
# of its "messages" list.
def messages_jevs(kvs: List<&2, J.Json>, +js: List<&2, J.Json>) -> List<&2, J.Json>:
  match kvs:
    case Nil{}:
      []
    case J.JKv{+k, J.JArr{items}} <> t:
      messages_jevs.if(String.eq(k, "messages"), k, items, js) <> messages_jevs(t, js)
    case kv <> t:
      kv <> messages_jevs(t, js)

def jev_field(js: List<&2, J.Json>) -> List<&2, J.Json>:
  match js:
    case Nil{}:
      []
    case j <> t:
      [J.kv("jev", j)]

# The read's result with the jev objects `js` of the messages it shows.
def annotation_out(a: Annotation, js: List<&2, J.Json>) -> Policy.Out:
  Annotation{fields, listed, c, ms, known} = a
  match listed:
    case True{}:
      Policy.Ok{J.JObj{J.chain(messages_jevs(J.unchain(fields), js))}}
    case False{}:
      with_fields(Policy.Ok{J.JObj{fields}}, jev_field(js))

def unchecked_jsons(n: Nat, +c: Jev.Content, +reason: String, +screen: Bool) -> List<&2, J.Json>:
  match n:
    case 0n:
      []
    case 1n+k:
      Jev.annotation_not_asked(screen, c, reason) <> unchecked_jsons(k, c, reason, screen)

# Every message of the read unchecked, and why.
def annotation_unchecked(+a: Annotation, reason: String) -> IO(Policy.Out):
  Annotation{fields, listed, c, ms, known} = a
  do IO<Policy.Out>:
    screen : Bool <- phishing_opted_in()
    return annotation_out(a, unchecked_jsons(List.length(&2, Jev.Fetched, ms), c, reason, screen))

def tally_progress(t: Tally()) -> Progress:
  match t:
    case Fail{Stopped{_, p}}:
      p
    case Done{p}:
      p

def annotation_answered.put(p: Progress, none: String, +a: Annotation) -> Policy.Out:
  Progress{xs, +reqs} = p
  Annotation{fields, listed, c, ms, known} = a
  answers = List.reverse(&2, Jev.Answered, progress_answers(xs, reqs))
  with_fields(annotation_out(a, Jev.annotation_jsons(answers, c, none)), [request_field(reqs)])

def annotation_answered(t: Tally(), none: String, a: Annotation) -> Policy.Out:
  annotation_answered.put(tally_progress(t), none, a)

def screen_addresses.put(key: Maybe<&2, String>, +rest: List<&2, String>) -> List<&2, String>:
  match key:
    case Some{+address}:
      List.filter.put(String, address, rest, Bool.not(C.is_in(address, rest)))
    case None{}:
      rest

def screen_addresses(ms: List<&2, Jev.Fetched>) -> List<&2, String>:
  match ms:
    case Nil{}:
      []
    case f <> t:
      screen_addresses.put(Jev.fetched_sender(f), screen_addresses(t))

def screen_contacts.put(scan: ContactScan, +address: String) -> Maybe<&2, Bool>:
  ContactScan{_, _, contacts, _, complete, _} = scan
  +known = Contacts.keys(contacts)
  first_contact(correspondence(Bool.pick(Maybe<&2, List<&2, String>>,
    complete || C.is_in(address, known), Some{known}, None{}), address))

def screen_contact_apply(ms: List<&2, Jev.Fetched>, +address: String, +first: Maybe<&2, Bool>)
  -> List<&2, Jev.Fetched>:
  match ms:
    case Nil{}:
      []
    case +f <> t:
      +key = Maybe.default(&2, String, Jev.fetched_sender(f), "")
      updated = Bool.pick(Jev.Fetched, String.eq(key, address), Jev.first_contact(f, key, first), f)
      updated <> screen_contact_apply(t, address, first)

def screen_contacts(addrs: List<&2, String>, +folder: String, +now: U32,
  ms: List<&2, Jev.Fetched>) -> IO(List<&2, Jev.Fetched>):
  match addrs:
    case Nil{}:
      IO.pure(List<&2, Jev.Fetched>, ms)
    case +address <> rest:
      do IO<List<&2, Jev.Fetched>>:
        scan : ContactScan <- contacts_candidates(folder, address, now)
        screen_contacts(rest, folder, now, screen_contact_apply(ms, address,
          screen_contacts.put(scan, address)))

def screen_lookup_cap() -> Nat:
  8n

def annotation_contacts(sent: Maybe<&2, String>, +ms: List<&2, Jev.Fetched>)
  -> IO(List<&2, Jev.Fetched>):
  match sent:
    case None{}:
      IO.pure(List<&2, Jev.Fetched>, ms)
    case Some{folder}:
      do IO<List<&2, Jev.Fetched>>:
        now : U32 <- now_seconds()
        screen_contacts(List.take(&2, String, screen_addresses(ms), screen_lookup_cap()),
          folder, now, ms)

def annotation_prepare(on: Bool, sent: Maybe<&2, String>, ms: List<&2, Jev.Fetched>)
  -> IO(List<&2, Jev.Fetched>):
  match on:
    case True{}:
      do IO<List<&2, Jev.Fetched>>:
        settled : List<&2, Jev.Fetched> <- annotation_contacts(sent, ms)
        mode : Jev.SenderMode <- phishing_sender_mode()
        return Jev.prepare_senders(settled, mode)
    case False{}:
      do IO<List<&2, Jev.Fetched>>:
        mode : Jev.SenderMode <- jev_sender_mode()
        return Jev.prepare_senders(ms, mode)

# Asks once, so a hung TypeSafe holds the read up for one timeout only.
def annotate.run(
  problem: String,
  names: List<&2, String>,
  +opts: Jev.Options,
  sent: Maybe<&2, String>,
  +a: Annotation
) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      annotation_unchecked(a, SCon{h, t})
    case SNil{}:
      Annotation{fields, listed, c, ms, known} = a
      do IO<Policy.Out>:
        screen : Bool <- phishing_opted_in()
        prepared : List<&2, Jev.Fetched> <- annotation_prepare(screen, sent, ms)
        t : Tally() <- ask_options(Once{known}, c, prepared, names, opts,
          OtpRead.child(J.JObj{fields}, "messages"))
        return annotation_answered(t, Jev.options_none(opts), a)

def annotate.ask(f: Fs(), +a: Annotation) -> IO(Policy.Out):
  match f:
    case Fail{m}:
      annotation_unchecked(a, Policy.error_message(m))
    case Done{+folders}:
      Policy.Folders{_, _, _, sent, _, _} = folders
      Annotation{fields, listed, c, ms, known} = a
      +names = categories(guard_for(folders))
      +opts = Jev.options_for(Jev.Annotating{}, names)
      annotate.run(jev_options_problem(c, names, opts, ""), names, opts, sent, a)

def annotate.folders(r: Run(), a: Annotation) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      annotation_unchecked(a, Policy.error_message(m))
    case Done{lines}:
      do IO<Policy.Out>:
        f : Fs() <- folders_io(lines)
        annotate.ask(f, a)

# The categories come from the folders, listed in a session of their own.
def annotate.list(a: Annotation) -> IO(Policy.Out):
  do IO<Policy.Out>:
    r : Run() <- imap_run(Ops.plan_folders())
    annotate.folders(r, a)

def selected_for_annotation(screen: Bool, content: Jev.Content,
  input: Maybe<&2, Screen.SelectedLink>, f: Jev.Fetched)
  -> Jev.Fetched:
  match screen content:
    case True{} Jev.Body{}:
      Screen.selected_for_screen(input, f)
    case _ _:
      f

# A read's result, annotated with Jev on when it shows any message. A
# thread read has listed the folders already.
def annotate_known(mask: Bool, fields: J.Json, parent: String, known: OtpRead.Matches)
  -> OtpRead.Matches:
  match mask:
    case True{}:
      OtpRead.collect(J.JObj{fields}, parent, known)
    case False{}:
      OtpRead.empty()

def annotate(jev: Jev.Switch, s: Shown, mask: Bool, parent: String, known: OtpRead.Matches)
  -> IO(Policy.Out):
  match jev s:
    case Jev.On{c} Listed{Policy.Ok{J.JObj{+fields}}, m <> t}:
      annotate.list(Annotation{fields, True{}, Jev.Headers{}, listed_fetched(m <> t, 1),
        annotate_known(mask, fields, parent, known)})
    case Jev.On{c} Threaded{Policy.Ok{J.JObj{+fields}}, m <> t, folders, _}:
      annotate.ask(Done{folders},
        Annotation{fields, True{}, Jev.Headers{}, listed_fetched(m <> t, 1),
          annotate_known(mask, fields, parent, known)})
    case Jev.On{+c} Selected{Policy.Ok{J.JObj{+fields}}, fetched, input}:
      do IO<Policy.Out>:
        screen : Bool <- phishing_opted_in()
        annotate.list(Annotation{fields, False{}, c, [selected_for_annotation(screen, c, input, fetched)],
          annotate_known(mask, fields, parent, known)})
    case Jev.On{+c} Whole{Policy.Ok{J.JObj{+fields}}, m, max, signals, _, _}:
      do IO<Policy.Out>:
        screen : Bool <- phishing_opted_in()
        annotate.list(Annotation{fields, False{}, c, [whole_for_annotation(screen, c, m, max, signals)],
          annotate_known(mask, fields, parent, known)})
    case _ Listed{o, ms}:
      pure_out(o)
    case _ Threaded{o, ms, folders, _}:
      pure_out(o)
    case _ Whole{o, _, _, _, _, _}:
      pure_out(o)
    case _ Selected{o, fetched, _}:
      pure_out(o)

def sender_kv(headers: String, configured: String) -> J.Json:
  J.kv("sender", Sender.json(Sender.from_message(headers), configured, None{}))

def sender_items(items: List<&2, J.Json>, ms: List<&2, I.Msg>, +configured: String)
  -> List<&2, J.Json>:
  match items ms:
    case item <> rest I.Msg{uid, flags, date, size, headers, body, structure} <> t:
      Jev.obj_add(item, sender_kv(headers, configured)) <> sender_items(rest, t, configured)
    case _ _:
      items

def summary_sender_fields(fields: List<&2, J.Json>, ms: List<&2, I.Msg>, configured: String)
  -> List<&2, J.Json>:
  match fields:
    case J.JKv{"messages", J.JArr{items}} <> t:
      J.kv("messages", J.arr(sender_items(J.unchain(items), ms, configured))) <> t
    case h <> t:
      h <> summary_sender_fields(t, ms, configured)
    case Nil{}:
      []

def read_sender(s: Shown, include: Bool) -> IO(Shown):
  match s include:
    case Whole{out, +m, max, signals, attached, source_otp} _:
      do IO<Shown>:
        configured : String <- env_or("MAILBEND_AUTHSERV_ID", "")
        return Whole{with_fields(out, [sender_kv(msg_body(m), configured)]), m, max,
          signals, attached, source_otp}
    case Listed{Policy.Ok{J.JObj{fields}}, +ms} True{}:
      do IO<Shown>:
        configured : String <- env_or("MAILBEND_AUTHSERV_ID", "")
        return Listed{ok_obj(summary_sender_fields(J.unchain(fields), ms, configured)), ms}
    case Threaded{Policy.Ok{J.JObj{fields}}, +ms, fs, failure} True{}:
      do IO<Shown>:
        configured : String <- env_or("MAILBEND_AUTHSERV_ID", "")
        return Threaded{ok_obj(summary_sender_fields(J.unchain(fields), ms, configured)),
          ms, fs, failure}
    case _ _:
      IO.pure(Shown, s)

# Apply projection after annotation and redaction.
def projected.result(r: Result<&2, &2, String, J.Json>) -> Policy.Out:
  match r:
    case Done{v}:
      Policy.Ok{v}
    case Fail{m}:
      Policy.Err{m}

def projected.out(o: Policy.Out, mode: String, max: U32) -> Policy.Out:
  match o:
    case Policy.Ok{j}:
      projected.result(Response.apply(j, mode, max))
    case _:
      o

def projected.if(enabled: Bool, o: Policy.Out, +args: J.Json) -> Policy.Out:
  match enabled:
    case False{}:
      o
    case True{}:
      projected.out(o, Policy.str_arg(args, "projection", "full"),
        u32_arg(args, "max_response_bytes", 0))

# A read's result, its jev object with the reason `why` (see Jev.scoped).
def scoped_result(j: J.Json, +c: Jev.Content, +why: String) -> J.Json:
  match j:
    case J.JObj{fields}:
      J.obj(Jev.scoped_fields(J.unchain(fields), c, why))
    case _:
      j

# Whether a whole read's attachment list carries an attached-message summary.
def summarized.any(xs: List<&2, J.Json>) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case +x <> t:
      Maybe.is_some(&2, J.Json, J.get(x, "message")) || summarized.any(t)

def summarized.list(m: Maybe<&2, J.Json>) -> Bool:
  match m:
    case Some{J.JArr{items}}:
      summarized.any(J.unchain(items))
    case _:
      False{}

def summarized(j: J.Json) -> Bool:
  summarized.list(J.get(j, "attachments"))

# attached_message_headers summaries are never sent to TypeSafe either.
def summarized_coverage.if(summary: Bool, j: J.Json, +c: Jev.Content) -> J.Json:
  match summary:
    case True{}:
      scoped_result(j, c, "Attached-message summaries were not included in the Jev request.")
    case False{}:
      j

def nested_coverage.if(nested: Bool, +j: J.Json, +c: Jev.Content) -> J.Json:
  match nested:
    case True{}:
      scoped_result(j, c, Bool.pick(String, Jev.is_body(c),
        "Nested message text was not included in the Jev request.",
        "Only parent header facts were eligible for checking; " ++
          "nested headers and text were not included."))
    case False{}:
      summarized_coverage.if(summarized(j), j, c)

def nested_coverage(o: Policy.Out, jev: Jev.Switch) -> Policy.Out:
  match o jev:
    case Policy.Ok{+j} Jev.On{c}:
      Policy.Ok{nested_coverage.if(
        String.eq(Response.text(j, "content_encoding"), "message"), j, c)}
    case _ _:
      o

# Whether a result, once projected by `mode`, shows raw HTML: its html, or
# the content of a selected text/html part.
def raw_html(+j: J.Json, +mode: String) -> Bool:
  +media = M.main_value(Response.text(j, "content_type"))
  (Response.keep(mode, "html") && Bool.not(String.is_empty(Response.text(j, "html")))) ||
    (Bool.not(String.eq(mode, "clean")) && Response.selected(j) && String.eq(media, "text/html") &&
      Response.content_allowed(mode, media) &&
      Bool.not(String.is_empty(Response.text(j, "content"))))

def markup_coverage.if(raw: Bool, j: J.Json) -> J.Json:
  match raw:
    case True{}:
      scoped_result(j, Jev.Body{}, Jev.markup_reason())
    case False{}:
      j

# Whether Jev answered about the read `j`; only then does its jev object
# describe a request.
def jev_checked(j: J.Json) -> Bool:
  String.eq(Response.text(Maybe.default(&2, J.Json, J.get(j, "jev"), J.JNull{}), "status"),
    Jev.status_name(Jev.Checked{}))

# In body mode Jev reads an HTML part only as converted text, so a checked
# read that shows raw HTML says so.
def markup_coverage(o: Policy.Out, jev: Jev.Switch, +mode: String) -> Policy.Out:
  match o jev:
    case Policy.Ok{+j} Jev.On{Jev.Body{}}:
      Policy.Ok{markup_coverage.if(jev_checked(j) && raw_html(j, mode), j)}
    case _ _:
      o

def otp_parent(s: Shown) -> String:
  match s:
    case Selected{_, Jev.Fetched{Jev.Facts{_, fields, _, _, _, _, _, _, _}, _, _}, _}:
      M.header(fields, "subject")
    case _:
      ""

def otp_attached(s: Shown, mask: Bool) -> OtpRead.Matches:
  match s mask:
    case Whole{_, _, _, _, ls, source_otp} _:
      OtpRead.attached(ls, mask, source_otp)
    case Selected{_, Jev.Fetched{facts, _, _}, _} True{}:
      OtpRead.with_codes(Jev.fact_codes(facts, "", Map.new(&2, Bool)))
    case _ _:
      OtpRead.empty()

def projected.preview(masked: Bool, j: J.Json) -> J.Json:
  match masked:
    case True{}:
      Brief.bound_previews(j)
    case False{}:
      j

def projected.estimate(enabled: Bool, masked: Bool, o: Policy.Out) -> Policy.Out:
  match enabled o:
    case True{} Policy.Ok{j}:
      +shown = projected.preview(masked, j)
      +n = Response.bytes(shown)
      with_fields(Policy.Ok{shown}, [J.kv("approx_tokens",
        J.num((n / 4 + Bool.pick(U32, U32.is_zero((n % 4 : U32)), 0, 1) : U32)))])
    case _ _:
      o

def projected.evidence(s: Shown, o: Policy.Out, max: U32) -> Policy.Out:
  match s o:
    case Threaded{_, _, _, Some{e}} Policy.Ok{J.JObj{+fields}}:
      Policy.Ok{Response.optional(J.JObj{fields},
        J.obj(List.append(&2, J.Json, J.unchain(fields), Policy.error_evidence(e))), max)}
    case _ _:
      o

def projected.safe_headers(safe: Bool, o: Policy.Out) -> Policy.Out:
  match safe o:
    case True{} Policy.Ok{J.JObj{fields}}:
      Policy.Ok{J.obj(Content.safe_view.masked_headers(J.unchain(fields)))}
    case _ _:
      o

def clean.body(s: Shown) -> String:
  match s:
    case Whole{_, m, _, _, _, _}:
      msg_body(m)
    case _:
      ""

def clean.prepare(mode: String, original: Policy.Out, body: String, mask: Bool,
  parent: String, known: OtpRead.Matches) -> Clean.Prepared:
  match mode original:
    case "clean" Policy.Ok{raw}:
      Clean.prepare(raw, body, mask, parent, known)
    case _ _:
      Clean.Unchanged{known}

def clean.apply(prepared: Clean.Prepared, original: Policy.Out, +masked: Policy.Out,
  mask: Bool, parent: String) -> Policy.Out:
  match original masked:
    case Policy.Ok{raw} Policy.Ok{view}:
      Policy.Ok{Clean.apply(prepared, raw, view, mask, parent)}
    case _ _:
      masked

def clean.folded(mode: String, prepared: Clean.Prepared, o: Policy.Out, body: String) -> Policy.Out:
  match mode o:
    case "clean" Policy.Ok{j}:
      Policy.Ok{Clean.with_folded(True{}, prepared, j, body)}
    case _ _:
      o

def clean.coverage.if(show: Bool, j: J.Json, c: Jev.Content) -> J.Json:
  match show:
    case True{}:
      scoped_result(j, c, "The clean rendering, removal ledger and link table were not included in the Jev request.")
    case False{}:
      j

def clean.coverage(o: Policy.Out, jev: Jev.Switch) -> Policy.Out:
  match o jev:
    case Policy.Ok{+j} Jev.On{c}:
      Policy.Ok{clean.coverage.if(jev_checked(j) &&
        Maybe.is_some(&2, J.Json, J.get(j, "text_conversion")), j, c)}
    case _ _:
      o

def projected.read(+args: J.Json, +jev: Jev.Switch, read: Bool -> IO(Shown), brief: Bool,
  estimate: Bool, otp: Otp.Mode) -> IO(Policy.Out):
  do IO<Policy.Out>:
    share : Bool <- sender_opted_in()
    screen : Bool <- phishing_opted_in()
    +include : Bool = Policy.bool_arg(args, "include_sender", False{})
    +original : Shown <- read(include || (Jev.is_on(jev) && (share || screen)))
    +shown : Shown <- read_sender(original, include)
    +mask : Bool = Otp.masks(otp)
    +parent : String = otp_parent(shown)
    +known : OtpRead.Matches = otp_attached(shown, mask)
    +raw : Policy.Out <- annotate(jev, shown, mask, parent, known)
    +mode : String = Policy.str_arg(args, "projection", "full")
    +prepared : Clean.Prepared = clean.prepare(mode, raw, clean.body(shown), mask, parent, known)
    +combined : OtpRead.Matches = Clean.matches(prepared)
    masked : Policy.Out = OtpOut.read(OtpOut.brief_keys(raw, brief && mask), parent, mask, combined)
    safe : Bool = String.eq(Policy.str_arg(args, "view", ""), "safe")
    clean : Policy.Out = clean.folded(mode, prepared, clean.apply(prepared, raw, masked, mask, parent),
      clean.body(shown))
    o : Policy.Out = projected.safe_headers(mask && safe, clean)
    m : Policy.Out = clean.coverage(markup_coverage(o, jev, mode), jev)
    presented : Policy.Out = projected.if(Maybe.is_some(&2, J.Json, J.get(args, "projection")) ||
      Maybe.is_some(&2, J.Json, J.get(args, "max_response_bytes")),
      projected.estimate(estimate, mask, nested_coverage(m, jev)), args)
    return projected.evidence(original, presented, u32_arg(args, "max_response_bytes", 0))

def projected(args: J.Json, jev: Jev.Switch, read: Bool -> IO(Shown), otp: Otp.Mode) -> IO(Policy.Out):
  projected.read(args, jev, read, False{}, False{}, otp)

def get_many.discovery(r: Run()) -> IO(Fs()):
  match r:
    case Fail{m}:
      IO.pure(Fs(), Fail{m})
    case Done{lines}:
      folders_io(lines)

def get_many.folders(jev: Jev.Switch, present: List<&2, I.Msg>) -> IO(Fs()):
  match jev present:
    case Jev.On{_} _ <> _:
      do IO<Fs()>:
        r : Run() <- imap_run(Ops.plan_folders())
        get_many.discovery(r)
    case _ _:
      IO.pure(Fs(), Fail{Policy.error_detail("", Policy.Unclassified{})})

type BatchRead is Data:
  BatchRead{out: Policy.Out, msg: I.Msg, signals: Content.BodySignals, attached: List<&2, M.Leaf>}

def get_many.view(output: Policy.Out & Content.BodySignals, m: I.Msg, leaves: List<&2, M.Leaf>,
  body: String, authserv: String) -> BatchRead:
  (shown, signals) = output
  BatchRead{with_fields(shown, [sender_kv(body, authserv)]), m, signals,
    List.filter(~M.Leaf, ~OtpRead.is_attached, leaves)}

def get_many.views(ms: List<&2, I.Msg>, +folder: String, +uidv: U32, +max: U32, +authserv: String)
  -> List<&2, BatchRead>:
  match ms:
    case Nil{}:
      []
    case +m <> t:
      +body = msg_body(m)
      +leaves = M.message_leaves(body)
      read = M.parts_kept(leaves, True{})
      get_many.view(get_json(m, folder, Some{uidv}, max, body_headers(body), read, False{}, False{}),
        m, leaves, body, authserv) <>
        get_many.views(t, folder, uidv, max, authserv)

def get_many.known(mask: Bool, o: Policy.Out, leaves: List<&2, M.Leaf>)
  -> OtpRead.Matches:
  match mask o:
    case True{} Policy.Ok{j}:
      OtpRead.collect(j, "", OtpRead.attached(leaves, True{}, OtpRead.empty()))
    case False{} Policy.Ok{_}:
      OtpRead.attached(leaves, False{}, OtpRead.empty())
    case _ _:
      OtpRead.empty()

def get_many.annotation(o: Policy.Out, jev: Jev.Switch, f: Fs(), m: I.Msg, max: U32,
  signals: Content.BodySignals, known: OtpRead.Matches)
  -> IO(Policy.Out):
  match o jev:
    case Policy.Ok{J.JObj{fields}} Jev.On{+c}:
      do IO<Policy.Out>:
        on : Bool <- phishing_opted_in()
        annotate.ask(f, Annotation{fields, False{}, c, [whole_for_annotation(on, c, m, max, signals)],
          known})
    case _ _:
      pure_out(o)

def get_many.item(o: Policy.Out, rest: Result<&2, &2, String, List<&2, J.Json>>)
  -> Result<&2, &2, String, List<&2, J.Json>>:
  match o:
    case Policy.Ok{j}:
      do Result<&2, &2, String, List<&2, J.Json>>:
        items : List<&2, J.Json> <- rest
        return j <> items
    case Policy.Err{m}:
      Fail{m}
    case Policy.CodedErr{e}:
      Fail{Policy.error_message(e)}
    case Policy.Partial{_}:
      Fail{"cannot render a complete batch"}

def get_many.render(views: List<&2, BatchRead>, +max: U32, +jev: Jev.Switch, +f: Fs(),
  +mode: String, +mask: Bool) -> IO(Result<&2, &2, String, List<&2, J.Json>>):
  match views:
    case Nil{}:
      IO.pure(Result<&2, &2, String, List<&2, J.Json>>, Done{[]})
    case BatchRead{+o, +m, signals, leaves} <> t:
      do IO<Result<&2, &2, String, List<&2, J.Json>>>:
        +known : OtpRead.Matches = get_many.known(mask, o, leaves)
        +a : Policy.Out <- get_many.annotation(o, jev, f, m, max, signals, known)
        rest : Result<&2, &2, String, List<&2, J.Json>> <-
          get_many.render(t, max, jev, f, mode, mask)
        +prepared : Clean.Prepared = clean.prepare(mode, a, msg_body(m), mask, "", known)
        +combined : OtpRead.Matches = Clean.matches(prepared)
        labelled : Policy.Out = OtpOut.read(a, "", mask, combined)
        clean : Policy.Out = clean.folded(mode, prepared, clean.apply(prepared, a, labelled, mask, ""),
          msg_body(m))
        return get_many.item(clean.coverage(markup_coverage(clean, jev, mode), jev), rest)

def get_many.select(uids: List<&2, U32>, +ms: List<&2, I.Msg>) -> List<&2, I.Msg>:
  match uids:
    case Nil{}:
      []
    case uid <> t:
      List.append(&2, I.Msg, with_uid(ms, uid, True{}), get_many.select(t, ms))

def get_many.bounded(fits: Bool, j: J.Json, need: U32) -> Policy.Out:
  match fits:
    case True{}:
      Policy.Ok{j}
    case False{}:
      Policy.Err{"max_response_bytes is too small: need " ++ U32.show(need) ++
        " bytes for the projected batch; raise the budget or request fewer UIDs"}

def get_many.projected(items: J.Json, +mode: String) -> J.Json:
  match items:
    case J.JArr{xs}:
      J.JArr{get_many.projected(xs, mode)}
    case J.JCons{j, t}:
      J.JCons{Response.select(j, mode), get_many.projected(t, mode)}
    case _:
      items

def get_many.result(items: Result<&2, &2, String, List<&2, J.Json>>, missing: List<&2, U32>, +mode: String,
  +budget: U32) -> Policy.Out:
  match items:
    case Fail{m}:
      Policy.Err{m}
    case Done{ms}:
      +j = J.obj([J.kv("messages", get_many.projected(J.arr(ms), mode)),
        J.kv("missing_uids", uids_json(missing)),
        J.kv("response", J.obj([J.kv("projection", J.str(mode)), J.kv("max_bytes", J.num(budget)),
          J.kv("budget_scope", J.str("result_json_utf8"))]))])
      +need = Response.bytes(j)
      get_many.bounded(U32.is_le(need, budget), j, need)

def get_many.fetched(r: Run(), +uids: List<&2, U32>, folder: String, uidv: U32,
  +max: U32, +jev: Jev.Switch, +mode: String, budget: U32, +mask: Bool) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{lines}:
      +present = get_many.select(uids, List.filter(~I.Msg, ~(m => has_facts(m, True{})),
        I.prefix_fetches(I.replies(lines, 2), max)))
      do IO<Policy.Out>:
        f : Fs() <- get_many.folders(jev, present)
        authserv : String <- env_or("MAILBEND_AUTHSERV_ID", "")
        +views : List<&2, BatchRead> = get_many.views(present, folder, uidv, max, authserv)
        items : Result<&2, &2, String, List<&2, J.Json>> <-
          get_many.render(views, max, jev, f, mode, mask)
        return get_many.result(items, minus(uids, msg_uids(present)), mode, budget)

def get_many.run(valid: Bool, +uids: List<&2, U32>, +folder: String, +uidv: U32,
  +max: U32, jev: Jev.Switch, mode: String, budget: U32, mask: Bool) -> IO(Policy.Out):
  match valid:
    case False{}:
      pure_out(invalid_argument(
        "mail_get_many requires 1 to 20 distinct UIDs and at most 16777216 " ++
        "fetched body bytes (UID count times max_bytes)"))
    case True{}:
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_get_many(folder, uids, max, uidv))
        get_many.fetched(checked_read(r, Some{uidv}), uids, folder, uidv, max, jev, mode, budget, mask)

def get_many.max_bytes(value: Maybe<&2, J.Json>) -> U32:
  match value:
    case None{}:
      262144
    case Some{raw}:
      Maybe.default(&2, U32, J.as_u32(Some{raw}), 0)

def get_many_uid_cap() -> Nat:
  20n

def get_many.args(u: Uids(), v: Result<&2, &2, String, Maybe<&2, U32>>,
  +args: J.Json, jev: Jev.Switch, mask: Bool) -> IO(Policy.Out):
  match u v:
    case Done{+uids} Done{Some{uidv}}:
      +max = get_many.max_bytes(J.get(args, "max_bytes"))
      +bounded = List.take(&2, U32, uids, Nat.add(get_many_uid_cap(), 1n))
      +count = List.length(&2, U32, bounded)
      get_many.run(Nat.is_le(count, get_many_uid_cap()) && Ops.distinct(bounded) &&
        U32.is_ge(max, 1024) && U32.is_le(max, 16777216) &&
        Nat.is_le(Nat.mul(count, U32.to_nat(max)), 16777216n),
        bounded, folder_arg(args), uidv, max, jev, Policy.str_arg(args, "projection", "full"),
         u32_arg(args, "max_response_bytes", 16777216), mask)
    case Fail{m} _:
      pure_out(invalid_argument(m))
    case _ Fail{m}:
      pure_out(invalid_argument(m))
    case _ _:
      pure_out(Policy.Err{"mail_get_many requires uidvalidity"})

def t_get_many(+args: J.Json, jev: Jev.Switch, mask: Bool) -> IO(Policy.Out):
  get_many.args(uids_arg(args), read_uidv(J.get(args, "uidvalidity")), args, jev, mask)

# Dispatch
# ========

type RuleSelection is Data:
  RulesSince{uid: U32}
  RulesQuery{keys: List<&2, I.Key>}

type RulesCall is Data:
  RulesCall{folder: String, dry: Bool, selection: RuleSelection, identity: Maybe<&2, U32>}

def rules_selection.since(n: Maybe<&2, U32>) -> Result<&2, &2, String, RuleSelection>:
  match n:
    case Some{u}:
      Done{RulesSince{u}}
    case None{}:
      Fail{"since_uid must be an integer from 0 to 4294967295"}

def rules_selection.query(valid: Bool, s: String) -> Result<&2, &2, String, RuleSelection>:
  match valid:
    case False{}:
      Fail{"query must be a nonblank search expression of at most 2048 characters"}
    case True{}:
      do Result<&2, &2, String, RuleSelection>:
        keys : List<&2, I.Key> <- Query.compile(s)
        return RulesQuery{keys}

def rules_selection(since: Maybe<&2, J.Json>, query: Maybe<&2, J.Json>)
  -> Result<&2, &2, String, RuleSelection>:
  match since query:
    case Some{j} None{}:
      rules_selection.since(J.as_u32(Some{j}))
    case None{} Some{J.JStr{+s}}:
      rules_selection.query(Rules.nonblank(s, 2048n), s)
    case _ _:
      Fail{"pass exactly one of since_uid and query"}

def rules_other_root(path: ReservedPath, dest: String) -> Bool:
  match path:
    case ReservedPath{_, Some{MailboxPath{listed, _, _, _}}}:
      Bool.not(I.same_name(listed, dest))
    case ReservedPath{name, None{}}:
      Bool.not(Ops.lower_eq(name, dest))

def rules_other_roots(paths: List<&2, ReservedPath>, +dest: String) -> List<&2, ReservedPath>:
  match paths:
    case Nil{}:
      []
    case +path <> t:
      List.filter.put(ReservedPath, path, rules_other_roots(t, dest), rules_other_root(path, dest))

def rules_guard(exception: Bool, g: Guard, +dest: String) -> Guard:
  match exception:
    case False{}:
      g
    case True{}:
      Guard{fs, paths, reserved, filing, delim} = g
      Guard{fs, paths, rules_other_roots(reserved, dest), filing, delim}

def rules_exception(folders: Ops.RuleFolders, dest: String) -> Bool:
  Ops.RuleFolders{_, _, _, _, exceptions} = folders
  Ops.rule_named(exceptions, dest)

def rules_role_roots(paths: List<&2, MailboxPath>, +roles: List<&2, String>)
  -> List<&2, ReservedPath>:
  match paths:
    case Nil{}:
      []
    case +path <> rest:
      MailboxPath{+name, _, _, _} = path
      List.filter.put(ReservedPath, ReservedPath{name, Some{path}},
        rules_role_roots(rest, roles), Ops.rule_named(roles, name))

def rules_folder_guard(folders: Ops.RuleFolders) -> Guard:
  Ops.RuleFolders{+fs, resolved, advertised, _, _} = folders
  +paths = mailbox_paths(fs)
  roles = List.append(&2, String, resolved, advertised)
  roots = List.append(&2, ReservedPath, rules_role_roots(paths, roles),
    reserved_paths(paths, reserved_names(), False{}))
  Guard{fs, paths, roots, [], delim_of(fs)}

def rules_reserved_target(+g: Guard, +dest: String) -> Bool:
  paths = paths_named(guard_paths(g), dest, False{})
  main_review_path(guard_delim(g), dest) ||
    reserved_path_problem.with(g, guard_reserved_paths(g), paths, RuleRoleRoot{})

def rules_destination(found: Maybe<&2, String>, folder: String, g: Guard,
  +folders: Ops.RuleFolders)
  -> Result<&2, &2, String, Ops.RuleAction>:
  match found:
    case None{}:
      Fail{"a rule destination is missing, ambiguous, or not selectable"}
    case Some{+dest}:
      Bool.pick(Result<&2, &2, String, Ops.RuleAction>,
        Ops.rule_destination(folder, folders, dest) && Bool.not(rules_reserved_target(
          rules_guard(rules_exception(folders, dest), g, dest), dest)),
        Done{Ops.RuleMove{dest}}, Fail{"forbidden rule destination: " ++ dest})

type ResolvedRuleAction is Data:
  ResolvedRuleAction{label: String, action: Ops.RuleAction}

def rules_resolve(f: Policy.Folders, a: Rules.Action, g: Guard, folder: String,
  folders: Ops.RuleFolders)
  -> Result<&2, &2, String, ResolvedRuleAction>:
  Policy.Folders{fs, _, _, _, _, archive} = f
  match a:
    case Rules.RuleArchiveRequest{}:
      do Result<&2, &2, String, ResolvedRuleAction>:
        action : Ops.RuleAction <- rules_destination(archive, folder, g, folders)
        return ResolvedRuleAction{"archive", action}
    case Rules.RuleMoveRequest{name}:
      do Result<&2, &2, String, ResolvedRuleAction>:
        action : Ops.RuleAction <- rules_destination(Policy.named_folder(fs, name),
          folder, g, folders)
        return ResolvedRuleAction{"move", action}
    case Rules.RuleMarkRequest{}:
      Done{ResolvedRuleAction{"mark_read", Ops.RuleMarkRead{}}}
    case Rules.RuleFlagRequest{}:
      Done{ResolvedRuleAction{"flag", Ops.RuleFlag{}}}

def rules_ready(resolved: ResolvedRuleAction, name: String, keys: List<&2, I.Key>) -> Rules.Ready:
  ResolvedRuleAction{label, action} = resolved
  Rules.RuleReady{name, keys, label, action}

def rules_resolve_all(rs: List<&2, Rules.Rule>, +f: Policy.Folders, +g: Guard, +folder: String,
  +folders: Ops.RuleFolders)
  -> Result<&2, &2, String, List<&2, Rules.Ready>>:
  match rs:
    case Nil{}:
      Done{[]}
    case Rules.Rule{name, keys, action} <> t:
      do Result<&2, &2, String, List<&2, Rules.Ready>>:
        resolved : ResolvedRuleAction <- rules_resolve(f, action, g, folder, folders)
        rest : List<&2, Rules.Ready> <- rules_resolve_all(t, f, g, folder, folders)
        return rules_ready(resolved, name, keys) <> rest

def rules_attempt_json(o: Policy.Out) -> J.Json:
  match o:
    case Policy.Ok{j}:
      j
    case Policy.Partial{j}:
      j
    case Policy.Err{m}:
      J.obj([J.kv("error", J.str(m))])
    case Policy.CodedErr{e}:
      Policy.coded_error_json(e)

def rules_attempt_complete(o: Policy.Out) -> Bool:
  match o:
    case Policy.Ok{_}:
      True{}
    case _:
      False{}

def rules_reported_uids(value: Maybe<&2, J.Json>) -> List<&2, U32>:
  items = Maybe.default(&2, List<&2, J.Json>, J.as_list(value), [])
  Maybe.default(&2, List<&2, U32>, uids_from.go(items), [])

def rules_mark_changed(+reported: List<&2, U32>, +flag: String, ms: List<&2, I.Msg>)
  -> List<&2, U32>:
  match ms:
    case Nil{}:
      []
    case I.Msg{+uid, flags, _, _, _, _, _} <> rest:
      confirmed = List.contains(~U32, ~U32.is_eq, reported, uid)
      List.filter.put(U32, uid, rules_mark_changed(reported, flag, rest),
        confirmed && Bool.not(Rules.flag_present(flags, flag)))

def rules_mark_fields(fields: J.Json, changes: J.Json) -> J.Json:
  match fields:
    case J.JCons{J.JKv{"changed", _}, rest}:
      J.JCons{J.kv("changed", changes), rest}
    case J.JCons{field, rest}:
      J.JCons{field, rules_mark_fields(rest, changes)}
    case _:
      fields

def rules_mark_result(o: Policy.Out, flag: String, ms: List<&2, I.Msg>) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{+kvs}}:
      reported = rules_reported_uids(J.find(kvs, "changed"))
      changes = rules_mark_changed(reported, flag, ms)
      Policy.Ok{J.JObj{rules_mark_fields(kvs, uids_json(changes))}}
    case _:
      o

def rules_run_mark(plan: List<&2, I.Cmd>, uids: List<&2, U32>, folder: String, mark: Mark,
  flag: String, ms: List<&2, I.Msg>) -> IO(Policy.Out):
  do IO<Policy.Out>:
    out : Policy.Out <- mark_uids.run(True{}, plan, uids, folder, mark)
    return rules_mark_result(out, flag, ms)

def rules_run_step(action: Ops.RuleAction, plan: List<&2, I.Cmd>, folder: String,
  uids: List<&2, U32>, method: MoveMethod, uidv: U32, ms: List<&2, I.Msg>) -> IO(Policy.Out):
  match action:
    case Ops.RuleMove{dest}:
      move_plan.run(plan, folder, uids, dest, method, uidv, True{})
    case Ops.RuleMarkRead{}:
      rules_run_mark(plan, uids, folder, MarkSeen{True{}}, "\\Seen", ms)
    case Ops.RuleFlag{}:
      rules_run_mark(plan, uids, folder, MarkFlag{None{}}, "\\Flagged", ms)

def rules_attempt_changed(o: Policy.Out, action: Ops.RuleAction) -> Bool:
  match o action:
    case Policy.Ok{_} Ops.RuleMove{_}:
      True{}
    case Policy.Ok{j} _:
      Bool.not(List.is_empty(&2, U32, rules_reported_uids(J.get(j, "changed"))))
    case _ _:
      False{}

type RuleProgress is Data:
  RuleProgress{attempts: List<&2, J.Json>, failure: Maybe<&2, Policy.Out>, changed: Bool}

def rules_progress_add(+out: Policy.Out, p: RuleProgress, name: String, uids: List<&2, U32>,
  action: Ops.RuleAction)
  -> RuleProgress:
  RuleProgress{rest, failure, changed} = p
  +complete = rules_attempt_complete(out)
  RuleProgress{J.obj([J.kv("name", J.str(name)), J.kv("uids", uids_json(uids)),
    J.kv("result", rules_attempt_json(out))]) <> rest,
    Bool.pick(Maybe<&2, Policy.Out>, complete, failure, Some{out}), rules_attempt_changed(out, action) || changed}

def rules_attempts(steps: List<&2, List<&2, I.Cmd>>, changes: List<&2, Ops.RuleMatch>,
  +folder: String, +method: MoveMethod, +uidv: U32, +ms: List<&2, I.Msg>,
  run: Bool) -> IO(RuleProgress):
  match steps changes run:
    case plan <> t Ops.RuleMatch{name, _, +action, +uids} <> rest True{}:
      do IO<RuleProgress>:
        +out : Policy.Out <- rules_run_step(action, plan, folder, uids, method, uidv, ms)
        tail : RuleProgress <- rules_attempts(t, rest, folder, method, uidv, ms,
          rules_attempt_complete(out))
        return rules_progress_add(out, tail, name, uids, action)
    case Nil{} Nil{} _:
      IO.pure(RuleProgress, RuleProgress{[], None{}, False{}})
    case _ _ False{}:
      IO.pure(RuleProgress, RuleProgress{[], None{}, False{}})
    case _ _ True{}:
      IO.pure(RuleProgress, RuleProgress{[],
        Some{Policy.Err{"rule plan and matched actions did not align"}}, False{}})

def rules_destination_json(action: Ops.RuleAction) -> List<&2, J.Json>:
  match action:
    case Ops.RuleMove{dest}:
      [J.kv("destination", J.str(dest))]
    case _:
      []

def rules_rows(ms: List<&2, Ops.RuleMatch>) -> List<&2, J.Json>:
  match ms:
    case Nil{}:
      []
    case Ops.RuleMatch{name, label, action, uids} <> t:
      J.obj(J.kv("name", J.str(name)) <> J.kv("action", J.str(label)) <>
        J.kv("uids", uids_json(uids)) <> rules_destination_json(action)) <> rules_rows(t)

def rules_partial(message: String, fields: List<&2, J.Json>) -> Policy.Out:
  Policy.Partial{J.obj(J.kv("ok", J.bool(False{})) <> J.kv("partial", J.bool(True{})) <>
    J.kv("message", J.str(message)) <> fields)}

def rules_result(failure: Maybe<&2, Policy.Out>, changed: Bool, fields: List<&2, J.Json>)
  -> Policy.Out:
  match failure changed:
    case None{} _:
      Policy.Ok{J.obj(J.kv("ok", J.bool(True{})) <> fields)}
    case Some{Policy.Partial{result}} _:
      rules_partial(Response.text(result, "message"), fields)
    case Some{out} False{}:
      out
    case Some{_} True{}:
      rules_partial("earlier rule actions changed mail; inspect attempts before retrying", fields)

type PreparedRules is Data:
  PreparedRules{rules: List<&2, Rules.Ready>, folders: Ops.RuleFolders}

type RulesSession is Data:
  RulesSession{call: RulesCall, uidv: U32, method: MoveMethod, prepared: PreparedRules,
    baseline: U32, next: U32, more: Bool}

def rules_result.progress(p: RuleProgress, matches: List<&2, Ops.RuleMatch>,
  session: RulesSession) -> Policy.Out:
  RuleProgress{attempts, +failure, changed} = p
  RulesSession{RulesCall{folder, dry, _, _}, uidv, _, _, baseline, next, more} = session
  rules_result(failure, changed, [
    J.kv("folder", J.str(folder)), J.kv("uidvalidity", J.num(uidv)), J.kv("dry_run", J.bool(dry)),
    J.kv("next_since_uid", J.num(Bool.pick(U32,
      Maybe.is_none(&2, Policy.Out, failure), next, baseline))),
    J.kv("more", J.bool(more)), J.kv("rules", J.arr(rules_rows(matches))),
    J.kv("attempts", J.arr(attempts))])

def rules_execute.admitted(problem: String, steps: List<&2, List<&2, I.Cmd>>,
  matches: List<&2, Ops.RuleMatch>, active: List<&2, Ops.RuleMatch>, +session: RulesSession,
  ms: List<&2, I.Msg>) -> IO(Policy.Out):
  match problem:
    case SCon{h, t}:
      pure_out(Policy.Err{SCon{h, t}})
    case SNil{}:
      RulesSession{RulesCall{folder, _, _, _}, uidv, method, _, _, _, _} = session
      do IO<Policy.Out>:
        progress : RuleProgress <- rules_attempts(steps, active, folder, method, uidv, ms, True{})
        return rules_result.progress(progress, matches, session)

def rules_execute.if(valid: Bool, unavailable: Bool, steps: List<&2, List<&2, I.Cmd>>,
  matches: List<&2, Ops.RuleMatch>, active: List<&2, Ops.RuleMatch>, +session: RulesSession,
  budget: Nat -> Bool -> IO(String), weight: Nat, ms: List<&2, I.Msg>) -> IO(Policy.Out):
  match valid:
    case False{}:
      pure_out(Policy.Err{"rule destinations or UID assignments failed planning"})
    case True{}:
      RulesSession{RulesCall{_, dry, _, _}, _, _, _, _, _, _} = session
      do IO<Policy.Out>:
        problem : String <- Policy.admit_change(IO(String),
          Bool.pick(String, unavailable, no_move_problem(), ""),
          pure_str(no_move_problem()), _ => budget(weight, dry))
        rules_execute.admitted(problem, steps, matches, active, session, ms)

def rules_nonempty(r: Ops.RuleMatch) -> Bool:
  Ops.RuleMatch{_, _, _, us} = r
  Bool.not(List.is_empty(&2, U32, us))

def rules_wants_move(r: Ops.RuleMatch) -> Bool:
  match r:
    case Ops.RuleMatch{_, _, Ops.RuleMove{_}, _ <> _}:
      True{}
    case _:
      False{}

def rules_execute(+matches: List<&2, Ops.RuleMatch>, +session: RulesSession,
  ms: List<&2, I.Msg>, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  RulesSession{RulesCall{+folder, +dry, _, _}, uidv, MoveMethod{+move, +uidplus},
    PreparedRules{_, +folders}, _, _, _} = session
  +active = Bool.pick(List<&2, Ops.RuleMatch>, dry, [],
    List.filter(~Ops.RuleMatch, ~rules_nonempty, matches))
  unavailable = Bool.not(move || uidplus) && List.any(~&2, ~Ops.RuleMatch, ~rules_wants_move,
    matches)
  rules_execute.if(Ops.rule_plan_admits(matches, folder, folders), unavailable,
    Ops.plan_rules(dry, active, folder, folders, move, uidplus, uidv), matches, active, session,
    budget, List.length(&2, U32, List.concat(&2, U32, Ops.rule_uids(matches))), ms)

def rules_fetch_full(body: Bool, +items: List<&2, I.Value>, size: U32) -> Bool:
  match body:
    case False{}:
      True{}
    case True{}:
      I.prefix_body(items, False{}, True{}) && U32.is_le(size, Ops.rules_body_limit())

def rules_fetch_message.numbers(uid: Maybe<&2, U32>, size: Maybe<&2, U32>, fs: List<&2, I.Value>,
  header: String, +raw: String, +body: Bool, items: List<&2, I.Value>)
  -> List<&2, I.Msg>:
  match uid size:
    case Some{u} Some{+s}:
      valid = rules_fetch_full(body, items, s) && (Bool.not(body) || U32.is_eq(C.byte_len(raw), s))
      Bool.pick(List<&2, I.Msg>, valid, [I.Msg{u, fs, "", s, header, raw, I.VNil{}}], [])
    case _ _:
      []

def rules_fetch_message(
  uid: Maybe<&2, I.Value>, flags: Maybe<&2, I.Value>, size: Maybe<&2, I.Value>,
  header: Maybe<&2, String>, raw: String, +body: Bool,
  +items: List<&2, I.Value>
) -> List<&2, I.Msg>:
  match uid flags size header:
    case Some{I.VAtom{u}} Some{I.VList{fs}} Some{I.VAtom{s}} Some{headers}:
      rules_fetch_message.numbers(new_now.code.value(u), I.quota_number(I.VAtom{s}), fs,
        headers, raw, body, items)
    case _ _ _ _:
      []

def rules_fetch_items(+items: List<&2, I.Value>, +body: Bool) -> List<&2, I.Msg>:
  rules_fetch_message(brief_fetch_item(items, "UID", None{}, False{}),
    brief_fetch_item(items, "FLAGS", None{}, False{}),
    brief_fetch_item(items, "RFC822.SIZE", None{}, False{}),
    brief_fetch_prefix(brief_fetch_item(items, "BODY[HEADER]", None{}, False{})),
    msg_body(I.msg_pairs(items, I.msg_empty())), body, items)

def rules_fetch_tokens(s: I.Tokenizer, body: Bool) -> List<&2, I.Msg>:
  match s:
    case I.Tokenizer{I.TPlain{}, (I.VList{items} <> I.VAtom{f} <> I.VAtom{n} <> Nil{}) <>
      Nil{}, Nil{}}:
      Bool.pick(List<&2, I.Msg>, String.eq(String.to_upper(f), "FETCH") &&
        new_empty.uid(I.VAtom{n}), rules_fetch_items(items, body), [])
    case _:
      []

def rules_fetch_line(untagged: Bool, text: String, lits: List<&2, String>, body: Bool)
  -> List<&2, I.Msg>:
  match untagged:
    case True{}:
      rules_fetch_tokens(I.tokens.go(String.drop(text, 2n), I.Tokenizer{I.TPlain{}, [[]], lits}),
        body)
    case False{}:
      []

def rules_fetch_rows(lines: List<&2, I.RLine>, +body: Bool) -> List<&2, I.Msg>:
  match lines:
    case Nil{}:
      []
    case I.RLine{+text, lits} <> t:
      List.append(&2, I.Msg, rules_fetch_line(String.starts_with(text, "* "), text, lits, body),
        rules_fetch_rows(t, body))

def rules_match_samples(ss: Result<&2, &2, String, List<&2, Rules.Sample>>, ms: List<&2, I.Msg>,
  remote: List<&2, Rules.ServerMatch>,
  +session: RulesSession, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match ss:
    case Fail{m}:
      pure_out(Policy.Err{m})
    case Done{samples}:
      RulesSession{_, _, _, PreparedRules{ready, _}, _, _, _} = session
      rules_execute(Rules.match_rules(ready, samples, remote), session, ms, budget)

def rules_matched(complete: Bool, +uids: List<&2, U32>, ms: List<&2, I.Msg>,
  body: Bool, remote: List<&2, Rules.ServerMatch>, +session: RulesSession, budget: Nat -> Bool -> IO(String))
  -> IO(Policy.Out):
  match complete:
    case False{}:
      pure_out(Policy.Err{"rule FETCH omitted a candidate or returned incomplete content; " ++
        "nothing was changed (body matches require a complete message of at most 262144 bytes)"})
    case True{}:
      +selected = oldest_first(requested(ms, uids))
      rules_match_samples(Rules.samples(selected, body), selected, remote, session, budget)

def rules_fetched(r: Run(), +uids: List<&2, U32>, +body: Bool, remote: List<&2, Rules.ServerMatch>,
  +session: RulesSession, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      RulesSession{_, uidv, _, _, _, _, _} = session
      +ms = rules_fetch_rows(I.replies(lines, 2), body)
      +actual = msg_uids(ms)
      rules_matched(SearchUids.complete(lines, 2) && Ops.distinct(actual) &&
        uidv_is(SearchUids.uidvalidity(lines, 1, 2), uidv) &&
        List.is_empty(&2, U32, minus(uids, actual)), uids, ms, body, remote, session, budget)

def rules_fetch(uids: List<&2, U32>, remote: List<&2, Rules.ServerMatch>, +session: RulesSession,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match uids:
    case Nil{}:
      rules_matched(True{}, [], [], False{}, remote, session, budget)
    case +h <> t:
      RulesSession{RulesCall{folder, _, _, _}, uidv, _, PreparedRules{ready, _}, _, _, _} = session
      +body = Rules.needs_bodies(ready)
      +wanted : List<&2, U32> = h <> t
      do IO<Policy.Out>:
        read : Run() <- imap_run(Ops.plan_rules_read(folder, wanted, uidv, body))
        rules_fetched(read, wanted, body, remote, session, budget)

def rules_search_evidence(+lines: List<&2, I.RLine>, keys: List<&2, I.Key>, +exam: U32,
  +tag: U32, +uidv: U32) -> Maybe<&2, List<&2, Rules.ServerMatch>>:
  match keys:
    case Nil{}:
      Some{[]}
    case key <> rest:
      do Maybe<&2, List<&2, Rules.ServerMatch>>:
        uids : List<&2, U32> <- Bool.pick(Maybe<&2, List<&2, U32>>,
          SearchUids.complete(lines, tag) && uidv_is(SearchUids.uidvalidity(lines, exam, tag), uidv),
          Await.search(I.replies(lines, tag)), None{})
        tail : List<&2, Rules.ServerMatch> <- rules_search_evidence(lines, rest, exam,
          (tag + 1 : U32), uidv)
        return Rules.ServerMatch{I.key_str(key), uids} <> tail

def rules_search_found(evidence: Maybe<&2, List<&2, Rules.ServerMatch>>, uids: List<&2, U32>,
  session: RulesSession, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match evidence:
    case None{}:
      pure_out(Policy.Err{"incomplete rule criteria SEARCH or mailbox identity evidence"})
    case Some{remote}:
      rules_fetch(uids, remote, session, budget)

def rules_search_result(r: Run(), +exam: U32, keys: List<&2, I.Key>, uids: List<&2, U32>,
  +session: RulesSession, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{lines}:
      RulesSession{_, uidv, _, _, _, _, _} = session
      rules_search_found(rules_search_evidence(lines, keys, exam, (exam + 1 : U32), uidv),
        uids, session, budget)

type RuleSearchMode is Data:
  RuleSearchMode{within: Bool, now: U32}

def rules_search(keys: List<&2, I.Key>, uids: List<&2, U32>, mode: RuleSearchMode,
  +session: RulesSession, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match keys uids:
    case Nil{} _:
      rules_fetch(uids, [], session, budget)
    case _ Nil{}:
      rules_fetch([], [], session, budget)
    case k <> rest u <> tail:
      RuleSearchMode{+within, now} = mode
      RulesSession{RulesCall{folder, _, _, _}, uidv, _, _, _, _, _} = session
      +criteria : List<&2, I.Key> = k <> rest
      +wanted : List<&2, U32> = u <> tail
      +relative = List.any(~&2, ~I.Key, ~Query.relative, criteria)
      guard = Bool.pick(Maybe<&2, Bool>, relative, Some{within}, None{})
      translated = Bool.pick(List<&2, I.Key>, within, criteria, Query.fallback_keys(criteria, now))
      exam = Bool.pick(U32, relative, 2, 1)
      do IO<Policy.Out>:
        result : Run() <- imap_run(Ops.plan_rules_search(folder, wanted, uidv, translated, guard))
        rules_search_result(result, exam, criteria, wanted, session, budget)

def rules_uid_high(uids: List<&2, U32>, +high: U32) -> U32:
  match uids:
    case Nil{}:
      high
    case u <> t:
      rules_uid_high(t, U32.max(u, high))

def rules_prepared_keys(ready: PreparedRules) -> List<&2, I.Key>:
  PreparedRules{rules, _} = ready
  Rules.server_keys(rules)

def rules_candidates.page(session: RulesSession, +too_many: Bool, uids: List<&2, U32>,
  mode: RuleSearchMode, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  RulesSession{+call, uidv, method, +ready, +baseline, _, _} = session
  RulesCall{_, _, selection, _} = call
  match selection too_many:
    case RulesQuery{_} True{}:
      pure_out(invalid_argument("the query matched more than 50 messages; narrow the query"))
    case _ _:
      +batch = List.take(&2, U32, asc(uids), Rules.candidate_limit())
      rules_search(rules_prepared_keys(ready), batch, mode,
        RulesSession{call, uidv, method, ready, baseline, rules_uid_high(batch, baseline),
          too_many}, budget)

def rules_after_checkpoint(uids: List<&2, U32>, +baseline: U32) -> List<&2, U32>:
  match uids:
    case Nil{}:
      []
    case +uid <> t:
      List.filter.put(U32, uid, rules_after_checkpoint(t, baseline), U32.is_gt(uid, baseline))

def rules_candidates.found(evidence: Maybe<&2, List<&2, U32>>, baseline: U32, mode: RuleSearchMode,
  session: RulesSession, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match evidence:
    case None{}:
      pure_out(Policy.Err{"incomplete rule SEARCH or mailbox identity evidence"})
    case Some{us}:
      +eligible = rules_after_checkpoint(unseen(us, []), baseline)
      rules_candidates.page(session,
        Nat.is_gt(List.length(&2, U32, eligible), Rules.candidate_limit()), eligible, mode, budget)

def rules_candidates(r: Run(), +exam: U32, +tag: U32, mode: RuleSearchMode, +session: RulesSession,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      RulesSession{_, uidv, _, _, baseline, _, _} = session
      evidence = Bool.pick(Maybe<&2, List<&2, U32>>, SearchUids.complete(lines, tag) &&
        uidv_is(SearchUids.uidvalidity(lines, exam, tag), uidv),
        Await.search(I.replies(lines, tag)), None{})
      rules_candidates.found(evidence, baseline, mode, session, budget)

def rules_scan.plan(plan: List<&2, I.Cmd>, exam: U32, tag: U32, mode: RuleSearchMode, session: RulesSession,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  do IO<Policy.Out>:
    r : Run() <- imap_run(plan)
    rules_candidates(r, exam, tag, mode, session, budget)

def rules_scan.since(at_end: Bool, +session: RulesSession, mode: RuleSearchMode,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match at_end:
    case True{}:
      rules_fetch([], [], session, budget)
    case False{}:
      RulesSession{RulesCall{+folder, _, _, _}, uidv, _, _, baseline, _, _} = session
      rules_scan.plan(Ops.plan_read_checked(Ops.plan_new(folder, baseline),
        [Ops.ReadIdentity{folder, uidv}]), 1, 2, mode, session, budget)

def rules_scan.query(+session: RulesSession, relative: Bool, +keys: List<&2, I.Key>,
  +mode: RuleSearchMode, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  RulesSession{RulesCall{folder, _, _, _}, uidv, _, _, _, _, _} = session
  match relative:
    case False{}:
      rules_scan.plan(Ops.plan_search_page(folder, keys, SC.Continue{uidv, 0}), 1, 2,
        mode, session, budget)
    case True{}:
      RuleSearchMode{+within, now} = mode
      rules_scan.plan(Ops.plan_search_within(folder,
        Bool.pick(List<&2, I.Key>, within, keys, Query.fallback_keys(keys, now)),
        SC.Continue{uidv, 0}, within), 2, 3, mode, session, budget)

def rules_scan(+session: RulesSession, mode: RuleSearchMode, budget: Nat -> Bool -> IO(String))
  -> IO(Policy.Out):
  RulesSession{RulesCall{_, _, selection, _}, _, _, _, _, _, _} = session
  match selection:
    case RulesSince{since}:
      rules_scan.since(U32.is_eq(since, Ops.max_uid()), session, mode, budget)
    case RulesQuery{+keys}:
      rules_scan.query(session, List.any(~&2, ~I.Key, ~Query.relative, keys), keys,
        mode, budget)

def rules_baseline(selection: RuleSelection) -> U32:
  match selection:
    case RulesSince{since}:
      since
    case RulesQuery{_}:
      0

def rules_selection_clock(selection: RuleSelection) -> Bool:
  match selection:
    case RulesSince{_}:
      False{}
    case RulesQuery{keys}:
      List.any(~&2, ~I.Key, ~Query.relative, keys)

def rules_scan.clock_ready(valid: Bool, session: RulesSession, within: Bool, now: U32,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match valid:
    case True{}:
      rules_scan(session, RuleSearchMode{within, now}, budget)
    case False{}:
      pure_out(Policy.Err{"relative rule criteria need a reliable UTC clock"})

def rules_scan.clock(needed: Bool, session: RulesSession, within: Bool,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match needed:
    case False{}:
      rules_scan(session, RuleSearchMode{within, 0}, budget)
    case True{}:
      do IO<Policy.Out>:
        +now : U32 <- now_seconds()
        rules_scan.clock_ready(Bool.not(U32.is_zero(now)), session, within, now, budget)

def rules_discovered.ready(ready: Result<&2, &2, String, List<&2, Rules.Ready>>, +call: RulesCall,
  uidv: U32, +caps: List<&2, String>, folders: Ops.RuleFolders,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match ready:
    case Fail{m}:
      pure_out(invalid_argument(m))
    case Done{+resolved}:
      RulesCall{_, _, +selection, _} = call
      +since = rules_baseline(selection)
      method : MoveMethod = MoveMethod{I.has_cap(caps, "MOVE"), I.has_cap(caps, "UIDPLUS")}
      +within = I.has_cap(caps, "WITHIN")
      rules_scan.clock(Bool.not(within) &&
          (rules_selection_clock(selection) || Rules.needs_clock(resolved)),
        RulesSession{call, uidv, method, PreparedRules{resolved, folders}, since, since, False{}},
        within, budget)

def rules_requests_move(rule: Rules.Rule) -> Bool:
  match rule:
    case Rules.Rule{_, _, Rules.RuleMoveRequest{_}}:
      True{}
    case Rules.Rule{_, _, Rules.RuleArchiveRequest{}}:
      True{}
    case _:
      False{}

def rules_source(moves: Bool, listed: List<&2, I.Folder>, discovered: Policy.Folders,
  folder: String) -> Maybe<&2, String>:
  match moves:
    case False{}:
      Some{folder}
    case True{}:
      Policy.Folders{resolved, _, _, _, _, _} = discovered
      # Role discovery merges LIST rows by name, so check uniqueness before that merge.
      Maybe.bind(&2, String, String, Policy.named_folder(listed, folder),
        name => Policy.named_folder(resolved, name))

def rules_discovered.source(source: Maybe<&2, String>, +discovered: Policy.Folders, call: RulesCall,
  uidv: U32, caps: List<&2, String>, rules: List<&2, Rules.Rule>,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match source:
    case None{}:
      pure_out(invalid_argument("the rule source is missing, ambiguous, or not selectable"))
    case Some{+folder}:
      RulesCall{_, dry, selection, identity} = call
      +scope = Policy.rule_folders(discovered)
      rules_discovered.ready(
        rules_resolve_all(rules, discovered, rules_folder_guard(scope), folder, scope),
        RulesCall{folder, dry, selection, identity}, uidv, caps, scope, budget)

def rules_discovered(folders: Fs(), listed: List<&2, I.Folder>, caps: List<&2, String>,
  +call: RulesCall, uidv: U32, +rules: List<&2, Rules.Rule>,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match folders:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+f}:
      RulesCall{folder, _, _, _} = call
      source = rules_source(List.any(~&2, ~Rules.Rule, ~rules_requests_move, rules), listed, f, folder)
      rules_discovered.source(source, f, call, uidv, caps, rules, budget)

def rules_preflight.checked(identity: Maybe<&2, U32>, checked: Bool, +lines: List<&2, I.RLine>,
  call: RulesCall, rules: List<&2, Rules.Rule>, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match identity checked:
    case Some{uidv} True{}:
      +listed = I.folders(I.replies(lines, 2))
      +caps = I.caps(lines)
      do IO<Policy.Out>:
        folders : Fs() <- folders_io.if(I.has_cap(caps, "SPECIAL-USE"), merge_folders(listed, []))
        rules_discovered(folders, listed, caps, call, uidv, rules, budget)
    case _ _:
      pure_out(Policy.error("could not verify the rules source UIDVALIDITY",
        Policy.StaleUidValidity{}))

def rules_preflight(r: Run(), +call: RulesCall, rules: List<&2, Rules.Rule>,
  budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match r:
    case Fail{m}:
      pure_out(Policy.CodedErr{m})
    case Done{+lines}:
      RulesCall{_, _, _, +expected} = call
      +uidv = new_now.code(I.replies(lines, 3), "UIDVALIDITY")
      rules_preflight.checked(uidv, Maybe.is_none(&2, U32, expected) ||
        same_uidv(uidv, expected), lines, call, rules, budget)

def rules_start(rules: Result<&2, &2, String, List<&2, Rules.Rule>>,
  r: Result<&2, &2, String, RulesCall>, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match rules r:
    case Fail{m} _:
      pure_out(invalid_argument(m))
    case _ Fail{m}:
      pure_out(invalid_argument(m))
    case Done{rs} Done{+call}:
      RulesCall{folder, _, _, _} = call
      do IO<Policy.Out>:
        r : Run() <- imap_run(Ops.plan_preflight(folder))
        rules_preflight(r, call, rs, budget)

def rules_list(valid: Bool, rs: List<&2, J.Json>) -> Result<&2, &2, String, List<&2, Rules.Rule>>:
  match valid:
    case True{}:
      Rules.read_rules(rs)
    case False{}:
      Fail{"rules must contain 1 to 10 inline rules"}

def rules_dry(raw: Maybe<&2, J.Json>) -> Result<&2, &2, String, Bool>:
  match raw:
    case None{}:
      Done{True{}}
    case Some{J.JBool{b}}:
      Done{b}
    case _:
      Fail{"dry_run must be a Boolean"}

def rules_call(+args: J.Json) -> Result<&2, &2, String, RulesCall>:
  +folder = folder_arg(args)
  do Result<&2, &2, String, RulesCall>:
    selection : RuleSelection <- rules_selection(J.get(args, "since_uid"), J.get(args, "query"))
    identity : Maybe<&2, U32> <- read_uidv(J.get(args, "uidvalidity"))
    dry : Bool <- rules_dry(J.get(args, "dry_run"))
    return RulesCall{folder, dry, selection, identity}

def t_apply_rules(+args: J.Json, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  +rs = Maybe.default(&2, List<&2, J.Json>, J.as_list(J.get(args, "rules")), [])
  rules_start(rules_list(Bool.not(List.is_empty(&2, J.Json, rs)) &&
    Nat.is_le(List.length(&2, J.Json, rs), Rules.rule_limit()), rs), rules_call(args), budget)

def projected_search(compact: Bool, +args: J.Json, jev: Jev.Switch, otp: Otp.Mode) -> IO(Policy.Out):
  match compact:
    case False{}:
      projected(args, jev, senders => t_search(senders, args), otp)
    case True{}:
      do IO<Policy.Out>:
        result : Policy.Out <- t_search_uids(
          Maybe.is_some(&2, J.Json, J.get(args, "cursor")) ||
          Maybe.is_some(&2, J.Json, J.get(args, "limit")), args)
        return projected.if(Maybe.is_some(&2, J.Json, J.get(args, "max_response_bytes")),
          OtpOut.finish(result, Otp.masks(otp), OtpRead.empty()), args)

def search_uids_projection(args: J.Json) -> Bool:
  String.eq(Policy.str_arg(args, "projection", "full"), "uids")

# Running a tool
# --------------

# Maximum helper starts per call. An ordinary read can retry once before
# login, a write or explicitly time-bounded read starts at most once.
# For mutations, include any separate stop-folder LIST (two starts).
def classify_login_cost(images: Jev.ImageMode) -> Nat:
  match images:
    case Jev.ImagesOff{}:
      4n
    case Jev.ImagesOn{}:
      # One batch per requested UID in the worst case, with one image per round.
      Nat.add(4n, Nat.mul(U32.to_nat(jev_limit()),
        Nat.mul(2n, U32.to_nat(Image.fetch_cap()))))

def screen_lookup_logins(+senders: Nat) -> Nat:
  # A candidate SEARCH and its optional header FETCH each start once.
  +cap = screen_lookup_cap()
  Nat.mul(2n, Bool.pick(Nat, Nat.is_le(senders, cap), senders, cap))

def screen_batch_logins(uids: Uids()) -> Nat:
  match uids:
    case Fail{_}:
      0n
    case Done{us}:
      count = List.length(&2, U32, List.take(&2, U32, us, get_many_uid_cap()))
      # Each item creates a separate, single-message annotation.
      Nat.mul(count, screen_lookup_logins(1n))

def screen_login_cost(op: Ops.Op, args: J.Json) -> Nat:
  match op:
    case Ops.OGet{}:
      screen_lookup_logins(1n)
    case Ops.OGetMany{}:
      screen_batch_logins(uids_arg(args))
    case Ops.OSearch{}:
      Bool.pick(Nat, search_uids_projection(args), 0n, screen_lookup_logins(screen_lookup_cap()))
    case Ops.OGetNew{}:
      screen_lookup_logins(screen_lookup_cap())
    case Ops.OBrief{}:
      screen_lookup_logins(screen_lookup_cap())
    case Ops.OGetThread{}:
      screen_lookup_logins(screen_lookup_cap())
    case _:
      0n

def base_login_cost(op: Ops.Op, images: Jev.ImageMode, args: J.Json) -> Nat:
  match op:
    case Ops.OProbe{}:
      6n  # probe, roles, quota
    case Ops.OListFolders{}:
      # Polling uses at most two single-attempt sessions. Ordinary listing
      # retries before login, and the count path uses up to three sessions.
      Bool.pick(Nat, Maybe.is_some(&2, J.Json, J.get(args, "arrival_checkpoints")), 2n, 4n)
    case Ops.OSearch{}:
      12n  # capability probe, two search attempts, fetch, annotation listing and roles
    case Ops.OGet{}:
      8n  # part discovery, part fetch, annotation listing and roles
    case Ops.OGetMany{}:
      6n  # batch fetch, annotation listing and roles can each retry once
    case Ops.OGetNew{}:
      8n  # search, fetch, annotation listing and roles
    case Ops.OBrief{}:
      14n  # three ordinary reads, four bounded contacts reads, annotation and roles
    case Ops.ORefresh{}:
      # A checkpoint can try QRESYNC, CONDSTORE, and then a full refresh.
      Bool.pick(Nat, Maybe.is_some(&2, J.Json, J.get(args, "modseq")), 3n, 1n)
    case Ops.OGetThread{}:
      12n  # start, roles, two rounds of search and fetch
    case Ops.OAwaitingReply{}:
      6n  # probe and roles, then search and fetch twice, all bounded
    case Ops.OContacts{}:
      4n  # probe and roles, Sent search and fetch, all bounded
    case Ops.OCorrespondents{}:
      8n  # contacts plus INBOX and Archive search and fetch
    case Ops.OClassify{}:
      classify_login_cost(images)
    case Ops.OTriage{}:
      # Initial read, roles, re-read flags, stop LIST, two candidate reads
      # per sender and at most one COPY and cleanup per requested UID.
      Nat.add(8n, Nat.mul(4n, U32.to_nat(jev_limit())))
    case Ops.OApplyRules{}:
      # Stop-folder listing, preflight, role listing, SEARCH and FETCH can
      # retry before login. Each rule can COPY then clean up in a new session.
      Nat.add(10n, Nat.mul(2n, Rules.rule_limit()))
    case Ops.OGetAttachment{}:
      6n  # part discovery, part fetch and stop LIST
    case Ops.OMarkRead{}:
      3n
    case Ops.OMarkUnread{}:
      3n
    case Ops.OFlag{}:
      3n
    case Ops.OUnflag{}:
      3n
    case Ops.OTag{}:
      3n
    case Ops.OUntag{}:
      3n
    case Ops.OMove{}:
      8n  # role move can need preflight, role discovery and fallback cleanup
    case Ops.OArchive{}:
      8n
    case Ops.OLabel{}:
      8n
    case Ops.OTrash{}:
      8n
    case Ops.ODelete{}:
      5n  # read preflight, deletion and stop LIST
    case Ops.OCreateFolder{}:
      5n  # scan, roles and write
    case Ops.ORenameFolder{}:
      5n
    case Ops.OSaveDraft{}:
      7n  # probe, roles, APPEND and stop LIST
    case Ops.OSend{}:
      12n  # SMTP, probe, roles, search, fetch, APPEND and stop LIST
    case Ops.OReply{}:
      15n  # send plus original FETCH and optional marking
    case Ops.OForward{}:
      14n  # send plus original FETCH

def login_cost(+op: Ops.Op, images: Jev.ImageMode, +args: J.Json, screen: Bool) -> Nat:
  match screen:
    case True{}:
      Nat.add(base_login_cost(op, images, args), screen_login_cost(op, args))
    case False{}:
      base_login_cost(op, images, args)

def run_op.raw(op: Ops.Op, +args: J.Json, jev: Jev.Switch, images: Jev.ImageMode,
  otp: Otp.Mode, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  match op:
    case Ops.OProbe{}:
      t_probe(args)
    case Ops.OListFolders{}:
      t_folders(args)
    case Ops.OSearch{}:
      projected_search(search_uids_projection(args), args, jev, otp)
    case Ops.OGet{}:
      projected(args, jev, senders => t_get(senders, args), otp)
    case Ops.OGetMany{}:
      t_get_many(args, jev, Otp.masks(otp))
    case Ops.OGetNew{}:
      projected(args, jev, senders => t_get_new(senders, args), otp)
    case Ops.OBrief{}:
      projected.read(args, jev, senders => t_brief(senders, args), True{}, brief_wants_preview(args), otp)
    case Ops.ORefresh{}:
      t_refresh(args)
    case Ops.OGetThread{}:
      projected(args, jev, senders => t_get_thread(senders, args), otp)
    case Ops.OAwaitingReply{}:
      t_awaiting(args, Otp.masks(otp))
    case Ops.OContacts{}:
      t_contacts(args, True{})
    case Ops.OCorrespondents{}:
      t_contacts(args, False{})
    case Ops.OClassify{}:
      t_classify(args, jev, images)
    case Ops.OTriage{}:
      t_triage(args, jev)
    case Ops.OApplyRules{}:
      t_apply_rules(args, budget)
    case Ops.OGetAttachment{}:
      t_get_attachment(args, Otp.masks(otp))
    case Ops.OMarkRead{}:
      t_mark(args, MarkSeen{True{}})
    case Ops.OMarkUnread{}:
      t_mark(args, MarkSeen{False{}})
    case Ops.OFlag{}:
      t_flag(args)
    case Ops.OUnflag{}:
      t_mark(args, MarkUnflag{})
    case Ops.OTag{}:
      t_tag(args, True{})
    case Ops.OUntag{}:
      t_tag(args, False{})
    case Ops.OMove{}:
      t_move(args)
    case Ops.OArchive{}:
      t_role_move(MoveArchive{}, args)
    case Ops.OLabel{}:
      t_label(args)
    case Ops.OTrash{}:
      t_trash(args)
    case Ops.ODelete{}:
      t_delete(args, jev)
    case Ops.OCreateFolder{}:
      t_create_folder(args)
    case Ops.ORenameFolder{}:
      t_rename_folder(args)
    case Ops.OSaveDraft{}:
      t_compose(args, True{}, jev)
    case Ops.OSend{}:
      t_compose(args, False{}, jev)
    case Ops.OReply{}:
      t_respond(args, 0, jev, otp)
    case Ops.OForward{}:
      t_respond(args, 1, jev, otp)

# These operations finish with evidence available before a projection or
# size limit, or with codes from fetched mail that does not appear in JSON.
def otp_finished(op: Ops.Op) -> Bool:
  match op:
    case Ops.OSearch{}:
      True{}
    case Ops.OGet{}:
      True{}
    case Ops.OGetMany{}:
      True{}
    case Ops.OGetNew{}:
      True{}
    case Ops.OBrief{}:
      True{}
    case Ops.OGetThread{}:
      True{}
    case Ops.OGetAttachment{}:
      True{}
    case Ops.OAwaitingReply{}:
      True{}
    case Ops.OClassify{}:
      True{}
    case Ops.OTriage{}:
      True{}
    case _:
      False{}

def run_op(+op: Ops.Op, args: J.Json, jev: Jev.Switch, images: Jev.ImageMode,
  +otp: Otp.Mode, budget: Nat -> Bool -> IO(String)) -> IO(Policy.Out):
  do IO<Policy.Out>:
    out : Policy.Out <- run_op.raw(op, args, jev, images, otp, budget)
    return OtpOut.finish(out, Otp.masks(otp) && Bool.not(otp_finished(op)), OtpRead.empty())

def StopListing() -> Data:
  Result<&2, &2, String, List<&2, I.Folder>>

def stop_listing_error() -> String:
  "cannot verify MAILBEND_STOP_FOLDER: incomplete folder listing"

def stop_listing_row(row: Maybe<&2, I.Folder>, fs: List<&2, I.Folder>) -> StopListing():
  match row:
    case Some{f}:
      Done{f <> fs}
    case None{}:
      Fail{stop_listing_error()}

def stop_listing_add(hit: Bool, text: String, lits: List<&2, String>, fs: List<&2, I.Folder>) -> StopListing():
  match hit:
    case False{}:
      Done{fs}
    case True{}:
      stop_listing_row(FolderStatus.list_line(text, lits), fs)

def stop_listing_rows(rows: List<&2, I.RLine>, found: StopListing()) -> StopListing():
  match rows found:
    case Nil{} Done{fs}:
      Done{fs}
    case I.RLine{+text, lits} <> rest Done{fs}:
      stop_listing_rows(rest, stop_listing_add(String.eq(FolderStatus.kind(text), "LIST"),
        text, lits, fs))
    case _ Fail{m}:
      Fail{m}

def stop_listing.checked(ok: Bool, lines: List<&2, I.RLine>) -> StopListing():
  match ok:
    case False{}:
      Fail{stop_listing_error()}
    case True{}:
      stop_listing_rows(FolderStatus.replies(lines, 2), Done{[]})

def stop_listing(+lines: List<&2, I.RLine>) -> StopListing():
  stop_listing.checked(ok_at(lines, 2), lines)

def stop_folder_listed.parsed(listing: StopListing(), folder: String) -> String:
  match listing:
    case Fail{m}:
      m
    case Done{fs}:
      Policy.stop_folder_problem(I.named(fs, folder))

def stop_folder_listed(r: Run(), folder: String) -> String:
  match r:
    case Fail{m}:
      "cannot verify MAILBEND_STOP_FOLDER: " ++ Policy.error_message(m)
    case Done{lines}:
      stop_folder_listed.parsed(stop_listing(lines), folder)

def check_stop_folder_listing(offline: Bool, folder: String) -> IO(String):
  match offline:
    case True{}:
      pure_str("")
    case False{}:
      do IO<String>:
        listing : Run() <- imap_run(Ops.plan_folders())
        return stop_folder_listed(listing, folder)

def stop_folder_problem.if(valid: Bool, folder: String, op: Ops.Op, offline: Bool) -> IO(String):
  match valid:
    case False{}:
      pure_str("MAILBEND_STOP_FOLDER must be a nonblank folder name without control characters or surrounding whitespace")
    case True{}:
      +problem = Policy.configured_stop_folder_problem(op)
      Policy.admit_change(IO(String), problem, pure_str(problem),
        _ => check_stop_folder_listing(offline, folder))

# Whitespace scalars that can pass the folder parser's scalar check.
def stop_folder_edge_ok(name: String) -> Bool:
  match name:
    case SNil{}:
      False{}
    case SCon{c, _}:
      +n = C.u(c)
      Bool.not(U32.is_eq(n, 32) || U32.is_eq(n, 160) || U32.is_eq(n, 5760) ||
        C.between(n, 8192, 8202) || C.between(n, 8232, 8233) || U32.is_eq(n, 8239) ||
        U32.is_eq(n, 8287) || U32.is_eq(n, 12288))

def stop_folder_problem(+folder: String, op: Ops.Op, offline: Bool) -> IO(String):
  match folder:
    case SNil{}:
      pure_str("")
    case _:
      stop_folder_problem.if(FolderStatus.scalars_valid(folder) && stop_folder_edge_ok(folder) &&
        stop_folder_edge_ok(String.reverse(folder)),
        folder, op, offline)

def offline_preview(dry: Bool, op: Ops.Op, jev: Bool) -> Bool:
  match dry op:
    case True{} Ops.OMarkRead{}:
      True{}
    case True{} Ops.OMarkUnread{}:
      True{}
    case True{} Ops.OFlag{}:
      True{}
    case True{} Ops.OUnflag{}:
      True{}
    case True{} Ops.OTag{}:
      True{}
    case True{} Ops.OUntag{}:
      True{}
    case True{} Ops.OSend{}:
      Bool.not(jev)
    case _ _:
      False{}

def change_uid_call(op: Ops.Op, args: J.Json) -> Bool:
  match op:
    case Ops.OMarkRead{}:
      True{}
    case Ops.OMarkUnread{}:
      True{}
    case Ops.OFlag{}:
      True{}
    case Ops.OUnflag{}:
      True{}
    case Ops.OTag{}:
      True{}
    case Ops.OUntag{}:
      True{}
    case Ops.OMove{}:
      True{}
    case Ops.OArchive{}:
      True{}
    case Ops.OLabel{}:
      True{}
    case Ops.OTrash{}:
      True{}
    case Ops.ODelete{}:
      True{}
    case Ops.OTriage{}:
      True{}
    case Ops.OReply{}:
      original_mark_requested(args, True{})
    case _:
      False{}

def change_budget_reply.ok(answer: String, weight: Nat) -> String:
  match answer:
    case "ok":
      ""
    case "full":
      Policy.change_budget_problem(weight, 0n)
    case _:
      "mailbend-attach gave an unexpected change budget answer"

def change_budget_reply(p: Policy.Proc, weight: Nat) -> String:
  match p:
    case Policy.ProcOk{0, out, err}:
      change_budget_reply.ok(String.trim(out), weight)
    case Policy.ProcOk{code, out, err}:
      "cannot check MAILBEND_MAX_CHANGES_PER_DAY: " ++ attach_msg(err)
    case _:
      "cannot check MAILBEND_MAX_CHANGES_PER_DAY: " ++ Policy.proc_failure(p)

def change_budget_run(path: Result<&2, &2, String, String>, dir: String, limit: U32, +weight: Nat,
  dry: Bool) -> IO(String):
  match path:
    case Fail{m}:
      pure_str(m)
    case Done{helper}:
      action = Bool.pick(String, dry, "check", "reserve")
      do IO<String>:
        p : Policy.Proc <- Helper.run(helper, "mailbend-attach",
          ["count-changes", dir, U32.show(limit), Nat.show(weight), action], "", 4096, 60000)
        return change_budget_reply(p, weight)

def change_budget_state(state: Result<&2, &2, String, String>, limit: U32, weight: Nat,
  dry: Bool) -> IO(String):
  match state:
    case Fail{m}:
      pure_str(m)
    case Done{SNil{}}:
      pure_str("MAILBEND_MAX_CHANGES_PER_DAY needs a state directory: set MAILBEND_STATE_DIR (or HOME)")
    case Done{SCon{h, t}}:
      do IO<String>:
        helper : String <- env_or("MAILBEND_ATTACH_HELPER", "")
        change_budget_run(helper_path(helper, "MAILBEND_ATTACH_HELPER", "mailbend-attach"),
          SCon{h, t}, limit, weight, dry)

def change_budget_admitted(problem: String, limit: U32, weight: Nat, dry: Bool) -> IO(String):
  match problem:
    case SCon{h, t}:
      pure_str(SCon{h, t})
    case SNil{}:
      do IO<String>:
        dir : String <- env_or("MAILBEND_STATE_DIR", "")
        xdg : String <- env_or("XDG_STATE_HOME", "")
        home : String <- env_or("HOME", "")
        change_budget_state(state_dir(dir, xdg, home), limit, weight, dry)

def change_budget_uids(uids: Uids(), +limit: U32, dry: Bool) -> IO(String & Bool):
  match uids:
    case Fail{m}:
      IO.pure(String & Bool, (m, True{}))
    case Done{uids}:
      +weight = List.length(&2, U32, unseen(uids, []))
      do IO<String & Bool>:
        problem : String <- change_budget_admitted(
          Policy.change_budget_problem(weight, U32.to_nat(limit)), limit, weight, dry)
        return (problem, False{})

def change_budget_limit(limit: Maybe<&2, U32>, uid_call: Bool, +args: J.Json) -> IO(String & Bool):
  match limit uid_call:
    case None{} _:
      IO.pure(String & Bool,
        ("MAILBEND_MAX_CHANGES_PER_DAY must be a positive whole number", False{}))
    case Some{0} _:
      IO.pure(String & Bool,
        ("MAILBEND_MAX_CHANGES_PER_DAY must be a positive whole number", False{}))
    case Some{n} True{}:
      change_budget_uids(change_uids_arg(args), n, dry_arg(args))
    case Some{n} False{}:
      IO.pure(String & Bool, ("", False{}))

def canonical_change_limit(limit: Maybe<&2, U32>, value: String) -> Maybe<&2, U32>:
  match limit:
    case Some{+n}:
      Bool.pick(Maybe<&2, U32>, String.eq(U32.show(n), value), Some{n}, None{})
    case None{}:
      None{}

def change_budget_problem(+value: String, op: Ops.Op, +args: J.Json) -> IO(String & Bool):
  match value:
    case SNil{}:
      IO.pure(String & Bool, ("", False{}))
    case _:
      change_budget_limit(canonical_change_limit(U32.read(value), value),
        change_uid_call(op, args), args)

def mutation_problem.if(problem: String, op: Ops.Op, args: J.Json) -> IO(String & Bool):
  match problem:
    case SCon{h, t}:
      IO.pure(String & Bool, (SCon{h, t}, False{}))
    case SNil{}:
      do IO<String & Bool>:
        budget : String <- env_or("MAILBEND_MAX_CHANGES_PER_DAY", "")
        change_budget_problem(budget, op, args)

# The Boolean distinguishes malformed UIDs from stop-folder and budget refusals.
def mutation_problem(read_only: Bool, +op: Ops.Op, args: J.Json, offline: Bool)
  -> IO(String & Bool):
  match read_only:
    case True{}:
      IO.pure(String & Bool, ("", False{}))
    case False{}:
      do IO<String & Bool>:
        stop : String <- env_or("MAILBEND_STOP_FOLDER", "")
        problem : String <- stop_folder_problem(stop, op, offline)
        mutation_problem.if(problem, op, args)

def gated.refused(+problem: String, code: Policy.ErrorCode, stop_problem: String) -> IO(Policy.Out):
  match stop_problem:
    case SNil{}:
      pure_out(Policy.error(problem, code))
    case _:
      do IO<Policy.Out>:
        stop : String <- env_or("MAILBEND_STOP_FOLDER", "")
        return Policy.error(Bool.pick(String, String.eq(stop, ""), problem,
          problem ++ ". " ++ stop_problem), code)

def compact_preview.count(o: Policy.Out, s: String, u: Uids()) -> Policy.Out:
  match u:
    case Done{uids}:
      with_fields(o, [J.kv("count", J.num(U32.from_nat(List.length(&2, U32, uids)))),
        J.kv("uid_set", J.str(s))])
    case Fail{m}:
      o

def compact_preview(o: Policy.Out, dry: Bool, set: Maybe<&2, String>) -> Policy.Out:
  match dry set:
    case True{} Some{+s}:
      compact_preview.count(o, s, change_uids.compact(SearchUids.mutation_set(s)))
    case _ _:
      o

def rules_budget.limit(use: Bool, limit: Maybe<&2, U32>, +weight: Nat, dry: Bool) -> IO(String):
  match use limit:
    case True{} Some{+n}:
      change_budget_admitted(Policy.change_budget_problem(weight, U32.to_nat(n)), n, weight, dry)
    case _ _:
      pure_str("")

def rules_budget(+weight: Nat, dry: Bool) -> IO(String):
  do IO<String>:
    +value : String <- env_or("MAILBEND_MAX_CHANGES_PER_DAY", "")
    rules_budget.limit(Nat.is_gt(weight, 0n), canonical_change_limit(U32.read(value), value),
      weight, dry)

def run_with_compact_preview(op: Ops.Op, +args: J.Json, jev: Jev.Switch, images: Jev.ImageMode,
  otp: Otp.Mode) -> IO(Policy.Out):
  do IO<Policy.Out>:
    o : Policy.Out <- run_op(op, args, jev, images, otp, weight => dry => rules_budget(weight, dry))
    return compact_preview(o, dry_arg(args), J.as_str(J.get(args, "uid_set")))

def tag_input_problem(+args: J.Json) -> String:
  items = Maybe.default(&2, List<&2, J.Json>, J.as_list(J.get(args, "uids")), [])
  Bool.pick(String, Ops.tag_keyword(Policy.str_arg(args, "keyword", "")),
    Bool.pick(String, Nat.is_gt(List.length(&2, J.Json, items), 50n),
      "tagging takes at most 50 UIDs per call", ""),
    "\"keyword\" must be a single IMAP atom of at most 64 ASCII characters starting with $MailBend_ and a nonempty suffix")

def mutation_input_problem(op: Ops.Op, +args: J.Json) -> String:
  match op:
    case Ops.OFlag{}:
      Bool.pick(String, Maybe.is_some(&2, J.Json, J.get(args, "colour")) &&
        Maybe.is_some(&2, J.Json, J.get(args, "modseq")),
        conditional_colour_problem(), "")
    case Ops.OTag{}:
      tag_input_problem(args)
    case Ops.OUntag{}:
      tag_input_problem(args)
    case _:
      ""

def cap_error_evidence(o: Policy.Out, max: U32) -> Policy.Out:
  match o max:
    case _ 0:
      o
    case Policy.CodedErr{+e} +n:
      Bool.pick(Policy.Out, Response.fits(Policy.coded_error_json(e), n),
        Policy.CodedErr{e}, Policy.Err{Policy.error_message(e)})
    case _ _:
      o

def run_admitted(check: String & Bool, op: Ops.Op, args: J.Json, jev: Jev.Switch,
  images: Jev.ImageMode, otp: Otp.Mode) -> IO(Policy.Out):
  (+problem, argument) = check
  denied = Bool.pick(Policy.Out, argument, invalid_argument(problem), Policy.Err{problem})
  Policy.admit_change(IO(Policy.Out), problem, pure_out(denied),
    _ => run_with_compact_preview(op, args, jev, images, otp))

def run_prepared(+op: Ops.Op, +args: J.Json, +jev: Jev.Switch, images: Jev.ImageMode,
  otp: Otp.Mode) -> IO(Policy.Out):
  do IO<Policy.Out>:
    check : String & Bool <- mutation_problem(Ops.is_read_only(op), op, args,
      offline_preview(dry_arg(args), op, Jev.is_on(jev)))
    +out : Policy.Out <- run_admitted(check, op, args, jev, images, otp)
    return cap_error_evidence(
      Bool.pick(Policy.Out, Ops.is_read_only(op), out, Policy.without_retry(out)),
      u32_arg(args, "max_response_bytes", 0))

type PreparedTool is Data:
  ToolRefused{out: Policy.Out}
  ToolReady{op: Ops.Op, args: J.Json, jev: Jev.Switch, images: Jev.ImageMode, otp: Otp.Mode}

def prepared.refused(out: Policy.Out) -> IO(PreparedTool):
  IO.pure(PreparedTool, ToolRefused{out})

def prepare_input(problem: String, op: Ops.Op, args: J.Json, jev: Jev.Switch,
  images: Jev.ImageMode, otp: Otp.Mode) -> IO(PreparedTool):
  match problem:
    case SCon{h, t}:
      prepared.refused(Policy.error(SCon{h, t}, Policy.InvalidArgument{}))
    case SNil{}:
      IO.pure(PreparedTool, ToolReady{op, args, jev, images, otp})

def prepare_gate.if(problem: String, code: Policy.ErrorCode, +op: Ops.Op, +args: J.Json,
  jev: Jev.Switch, images: Jev.ImageMode, otp: Otp.Mode) -> IO(PreparedTool):
  match problem:
    case SCon{h, t}:
      do IO<PreparedTool>:
        out : Policy.Out <- gated.refused(SCon{h, t}, code, Policy.configured_stop_folder_problem(op))
        return ToolRefused{out}
    case SNil{}:
      prepare_input(mutation_input_problem(op, args), op, args, jev, images, otp)

def prepare_gate(+op: Ops.Op, +args: J.Json, c: Policy.Config, otp: Otp.Mode)
  -> IO(PreparedTool):
  match c:
    case Policy.Config{+ro, +drafts, +jev, images}:
      +on = Jev.is_on(jev)
      prepare_gate.if(Policy.refusal(op, args, ro, drafts, on),
        Policy.refusal_code(op, args, ro, drafts, on), op, args, jev, images, otp)
    case Policy.ConfigBad{msg}:
      prepared.refused(Policy.error("configuration error: " ++ msg, Policy.ConfigError{}))

def prepare_configured(op: Ops.Op, args: J.Json, configured: Policy.Config & Otp.Mode)
  -> IO(PreparedTool):
  (config, otp) = configured
  prepare_gate(op, args, config, otp)

def prepare_op(m: Maybe<&2, Ops.Op>, name: String, args: J.Json) -> IO(PreparedTool):
  match m:
    case None{}:
      prepared.refused(Policy.Err{"unknown tool: " ++ name})
    case Some{op}:
      do IO<PreparedTool>:
        cfg : Policy.Config & Otp.Mode <- config_with_otp()
        prepare_configured(op, args, cfg)

# The tools offered
# -----------------

# The configuration decides the tools listed (Ops.listed_names): read-only
# mode lists only the read-only tools, also when a switch is misconfigured,
# since every call then fails; drafts-only mode hides mail_send; the Jev
# tools need Jev on. Hidden tools are refused anyway if called.

def offered_items.if(keep: Bool, t: J.Json, rest: J.Json) -> J.Json:
  match keep:
    case True{}:
      J.JCons{t, rest}
    case False{}:
      rest

def offered_items(ts: J.Json, +names: List<&2, String>) -> J.Json:
  match ts:
    case J.JCons{+t, rest}:
      offered_items.if(C.is_in(Policy.str_arg(t, "name", ""), names), t, offered_items(rest, names))
    case _:
      J.JEnd{}

# The tool definitions in `ts` (a JSON array) named in `names`.
def offered_in(ts: J.Json, names: List<&2, String>) -> J.Json:
  match ts:
    case J.JArr{xs}:
      J.JArr{offered_items(xs, names)}
    case _:
      ts

# Both parsed and generated-JSON listings use this same fail-closed policy.
def offered_names(c: Policy.Config) -> List<&2, String>:
  match c:
    case Policy.Config{ro, drafts, jev, images}:
      Ops.listed_names(Ops.all_ops(), ro, drafts, Jev.is_on(jev))
    case Policy.ConfigBad{msg}:
      Ops.listed_names(Ops.all_ops(), True{}, False{}, False{})

def offered_for(ts: J.Json, c: Policy.Config) -> J.Json:
  offered_in(ts, offered_names(c))

# The tool definitions `ts` (a JSON array) that this configuration offers.
def offered_tools(ts: J.Json) -> IO(J.Json):
  do IO<J.Json>:
    c : Policy.Config <- config()
    return offered_for(ts, c)

# Arguments checked against the tool's input schema
# -------------------------------------------------

# A value of the wrong type, or a misspelt name, is refused rather than read as
# absent: "as_draft": "true" must not fall back to false and send the mail.

# Retained as the full-list selection oracle for tests; keep out of the call hot path.
def tool_named(ts: J.Json, +name: String) -> Maybe<&2, J.Json>:
  match ts:
    case J.JCons{+t, rest}:
      Bool.pick(Maybe<&2, J.Json>, String.eq(Policy.str_arg(t, "name", ""), name), Some{t},
        tool_named(rest, name))
    case _:
      None{}

# The items of a JSON array; none for anything else.
def array_items(m: Maybe<&2, J.Json>) -> J.Json:
  match m:
    case Some{J.JArr{xs}}:
      xs
    case _:
      J.JEnd{}

def input_of(m: Maybe<&2, J.Json>) -> Maybe<&2, J.Json>:
  match m:
    case Some{t}:
      J.get(t, "inputSchema")
    case None{}:
      None{}

# The tool's inputSchema (properties and required list); None for no tool.
def tool_input(name: String) -> Maybe<&2, J.Json>:
  input_of(J.parse(Schema.tool_defs.named(name)))

def int_raw(s: String) -> Bool:
  match s:
    case SCon{'-', t}:
      C.all_digits(t)
    case _:
      C.all_digits(s)

def prim_ok(want: String, v: J.Json) -> Bool:
  match v:
    case J.JStr{x}:
      String.eq(want, "string")
    case J.JNum{raw}:
      String.eq(want, "integer") && int_raw(raw)
    case J.JBool{b}:
      String.eq(want, "boolean")
    case J.JObj{i}:
      String.eq(want, "object")
    case J.JArr{i}:
      String.eq(want, "array")
    case _:
      False{}

def items_all(+want: String, xs: J.Json) -> Bool:
  match xs:
    case J.JCons{v, t}:
      prim_ok(want, v) && items_all(want, t)
    case _:
      True{}

# Address lists also take one address as a plain string.
def value_ok(+want: String, item: String, v: J.Json) -> Bool:
  match v:
    case J.JArr{xs}:
      String.eq(want, "array") && items_all(item, xs)
    case J.JStr{x}:
      String.eq(want, "string") || (String.eq(want, "array") && String.eq(item, "string"))
    case _:
      prim_ok(want, v)

def type_words(+want: String, +item: String) -> String:
  Bool.pick(String, String.eq(want, "boolean"), "true or false",
    Bool.pick(String, String.eq(want, "integer"), "an integer",
      Bool.pick(String, String.eq(want, "string"), "a string",
        Bool.pick(String, String.eq(want, "object"), "an object",
          Bool.pick(String, String.eq(item, "string"), "a string or an array of strings",
            "an array of " ++ item ++ "s")))))

def want_of(s: J.Json) -> String:
  Policy.str_arg(s, "type", "")

def item_of(s: J.Json) -> String:
  Policy.str_arg(Maybe.default(&2, J.Json, J.get(s, "items"), J.JNull{}), "type", "")

def prop_problem(p: Maybe<&2, J.Json>, k: String, v: J.Json, tool: String) -> String:
  match p:
    case None{}:
      "unknown argument \"" ++ k ++ "\" for " ++ tool
    case Some{+s}:
      +want = want_of(s)
      +item = item_of(s)
      Bool.pick(String, value_ok(want, item, v), "",
        "\"" ++ k ++ "\" must be " ++ type_words(want, item))

def args_problem(+props: J.Json, kvs: J.Json, +tool: String) -> String:
  match kvs:
    case J.JCons{J.JKv{+k, v}, t}:
      first_of(prop_problem(J.get(props, k), k, v, tool), args_problem(props, t, tool))
    case _:
      ""

def elems_problem(+props: J.Json, xs: J.Json, +tool: String) -> String:
  match xs:
    case J.JCons{J.JObj{kvs}, t}:
      first_of(args_problem(props, kvs, tool ++ " attachments"), elems_problem(props, t, tool))
    case J.JCons{v, t}:
      elems_problem(props, t, tool)
    case _:
      ""

def object_field(object: J.Json, key: String) -> J.Json:
  Maybe.default(&2, J.Json, J.get(object, key), J.JNull{})

def item_props(props: J.Json) -> J.Json:
  object_field(object_field(object_field(props, "attachments"), "items"), "properties")

def att_check(m: Maybe<&2, J.Json>, props: J.Json, tool: String) -> String:
  match m:
    case Some{J.JArr{xs}}:
      elems_problem(item_props(props), xs, tool)
    case _:
      ""

def required_msg(+k: String) -> String:
  Bool.pick(String, String.eq(k, "uidvalidity"), uidv_missing(),
    Bool.pick(String, String.eq(k, "confirm"),
      "\"confirm\" is required: it must be exactly \"permanently-delete\"",
      "\"" ++ k ++ "\" is required"))

# The first required argument that is missing; an omitted field must not
# be read as its default (a reply with no body would still send).
def missing_problem(req: J.Json, +kvs: J.Json) -> String:
  match req:
    case J.JCons{J.JStr{+k}, t}:
      first_of(Bool.pick(String, Maybe.is_some(&2, J.Json, J.find(kvs, k)), "", required_msg(k)),
        missing_problem(t, kvs))
    case J.JCons{v, t}:
      missing_problem(t, kvs)
    case _:
      ""

def key_count(kvs: J.Json, +key: String) -> U32:
  match kvs:
    case J.JCons{J.JKv{k, v}, t}:
      (Bool.pick(U32, String.eq(k, key), 1, 0) + key_count(t, key) : U32)
    case J.JCons{v, t}:
      key_count(t, key)
    case _:
      0

def repeat_problem.go(names: J.Json, +kvs: J.Json) -> String:
  match names:
    case J.JCons{J.JKv{+k, v}, t}:
      first_of(Bool.pick(String, U32.is_gt(key_count(kvs, k), 1),
        "\"" ++ k ++ "\" is given more than once", ""), repeat_problem.go(t, kvs))
    case _:
      ""

# The first property that more than one argument names. MailBend reads the
# first of repeated members, but many JSON libraries keep the last, so a
# client could read `"dry_run": false, "dry_run": true` as a dry run that
# MailBend would run for real. Only the properties are counted, which keeps
# the work linear in the arguments; an unknown name is refused before this.
def repeat_problem(props: J.Json, kvs: J.Json) -> String:
  match props:
    case J.JObj{names}:
      repeat_problem.go(names, kvs)
    case _:
      ""

def compact_selection(u: Uids(), uidv: U32) -> String:
  match u:
    case Fail{m}:
      m
    case Done{uids}:
      Bool.pick(String, U32.is_zero(uidv), uidv_missing(), "")

def change_selection.problem(explicit: Bool, compact: Bool, +args: J.Json) -> String:
  match explicit compact:
    case True{} True{}:
      "pass exactly one of \"uids\" and \"uid_set\""
    case False{} False{}:
      required_msg("uids")
    case False{} True{}:
      compact_selection(change_uids_arg(args), uidv_arg(args))
    case True{} False{}:
      ""

def change_selection(option: Maybe<&2, J.Json>, +args: J.Json) -> String:
  match option:
    case None{}:
      ""
    case Some{schema}:
      change_selection.problem(Maybe.is_some(&2, J.Json, J.get(args, "uids")),
        Maybe.is_some(&2, J.Json, J.get(args, "uid_set")), args)

def args_obj_problem(+args: J.Json, +input: J.Json, +tool: String) -> String:
  match args:
    case J.JObj{+kvs}:
      +props = object_field(input, "properties")
      first_of(args_problem(props, kvs, tool),
        first_of(repeat_problem(props, kvs),
          first_of(change_selection(J.get(props, "uid_set"), args),
            first_of(missing_problem(array_items(J.get(input, "required")), kvs),
              att_check(J.find(kvs, "attachments"), props, tool)))))
    case _:
      "the arguments must be a JSON object"

def schema_problem(input: Maybe<&2, J.Json>, args: J.Json, tool: String) -> String:
  match input:
    case None{}:
      ""
    case Some{i}:
      args_obj_problem(args, i, tool)

def prepare_call.capped(p: PreparedTool, max: U32) -> IO(PreparedTool):
  match p:
    case ToolRefused{out}:
      prepared.refused(cap_error_evidence(out, max))
    case _:
      IO.pure(PreparedTool, p)

def prepare_call.if(problem: String, +name: String, args: J.Json, max: U32) -> IO(PreparedTool):
  match problem:
    case SCon{h, t}:
      prepared.refused(cap_error_evidence(Policy.error(SCon{h, t}, Policy.InvalidArgument{}), max))
    case SNil{}:
      do IO<PreparedTool>:
        p : PreparedTool <- prepare_op(Ops.from_name(name), name, args)
        prepare_call.capped(p, max)

def response_budget.value(n: Maybe<&2, U32>) -> String:
  match n:
    case Some{+v}:
      Bool.pick(String, U32.is_ge(v, 1) && U32.is_le(v, 16777216), "",
        "max_response_bytes must be an integer from 1 to 16777216")
    case None{}:
      "max_response_bytes must be an integer from 1 to 16777216"

def response_budget(m: Maybe<&2, J.Json>) -> String:
  match m:
    case None{}:
      ""
    case Some{v}:
      response_budget.value(J.as_u32(Some{v}))

def projection_problem(+name: String, +args: J.Json) -> String:
  +mode = Policy.str_arg(args, "projection", "full")
  +can_clean = C.is_in(name, ["mail_get", "mail_get_many"])
  first_of(Bool.pick(String,
    C.is_in(mode, ["full", "text", "html", "metadata"]) ||
      (String.eq(name, "mail_search") && String.eq(mode, "uids")) ||
      (can_clean && String.eq(mode, "clean")), "",
    Bool.pick(String, String.eq(name, "mail_search"),
      "projection must be full, text, html, metadata or uids",
      Bool.pick(String, can_clean, "projection must be full, text, html, metadata or clean",
        "projection must be full, text, html or metadata"))),
    first_of(Bool.pick(String, String.eq(mode, "clean") &&
      String.eq(Policy.str_arg(args, "view", ""), "safe"),
      "projection=clean cannot be combined with view=safe", ""),
      response_budget(J.get(args, "max_response_bytes"))))

def has_response_budget(name: String) -> Bool:
  C.is_in(name, ["mail_get", "mail_get_many", "mail_search", "mail_get_new", "mail_brief", "mail_get_thread"])

def call_problem(+name: String, +args: J.Json) -> String:
  first_of(schema_problem(tool_input(name), args, name),
    Bool.pick(String, has_response_budget(name),
      projection_problem(name, args), ""))

def prepare_call(+name: String, +args: J.Json) -> IO(PreparedTool):
  +max = u32_arg(args, "max_response_bytes", 0)
  prepare_call.if(call_problem(name, args), name, args,
    Bool.pick(U32, has_response_budget(name) && U32.is_le(max, 16777216), max, 0))

def dispatch_prepared(tool: PreparedTool) -> IO(Policy.Out):
  match tool:
    case ToolRefused{out}:
      pure_out(out)
    case ToolReady{op, args, jev, images, otp}:
      run_prepared(op, args, jev, images, otp)

# Runs the named tool with its JSON arguments, once they match its schema.
def call(name: String, args: J.Json) -> IO(Policy.Out):
  do IO<Policy.Out>:
    tool : PreparedTool <- prepare_call(name, args)
    dispatch_prepared(tool)
