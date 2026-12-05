# Tool-layer laws: proofs about the orchestration in src/tools.bend, kept
# apart from PROOF.bend so the policy proofs never import tool
# orchestration. CI kernel-checks this file with `--verdict`.

import Base
import ../../src/tools.bend as Tools
import ../../src/policy.bend as Policy
import ../../src/json.bend as J
import ../../src/imap.bend as I
import ../../src/ops.bend as Ops
import ../../src/folder-status.bend as FolderStatus
import ../../src/clean-html.bend as Clean
import ../../src/clean-ledger.bend as Ledger
import ../../src/clean-link.bend as CleanLink
import ../../src/html-visibility.bend as Html
import ../../src/mime.bend as M

# Outgoing checks
# ---------------

# LAW: a refused outgoing check returns its refusal before the stamp, SMTP
# envelope builder or Drafts APPEND, for either delivery mode.
law hidden_tags_refuse_send_and_draft:
  for refusal: Policy.Out
  for w: Tools.Want
  for from: String
  {Tools.with_atts.if(Fail{refusal}, w, from) == Tools.pure_out(refusal) : IO(Policy.Out)}

def hidden_tags_refuse_send_and_draft(refusal, w, from):
  {==}

# Accepted-reply marking is a separate follow-up, never a send retry.
law original_mark_no_request_skips:
  for out: Policy.Out
  {Tools.original_mark.after(out, None{}) == Tools.pure_out(out) : IO(Policy.Out)}

def original_mark_no_request_skips(out):
  match out:
    case Policy.Ok{j}:
      {==}
    case Policy.Err{m}:
      {==}
    case Policy.CodedErr{e}:
      {==}
    case Policy.Partial{j}:
      {==}

law original_mark_errors_skip:
  for msg: String
  for j: J.Json
  for original: Tools.Original
  ({Tools.original_mark.after(Policy.Err{msg}, Some{original}) ==
    Tools.pure_out(Policy.Err{msg}) : IO(Policy.Out)} &
   {Tools.original_mark.after(Policy.Partial{j}, Some{original}) ==
    Tools.pure_out(Policy.Partial{j}) : IO(Policy.Out)})

def original_mark_errors_skip(msg, j, original):
  ({==}, {==})

# Example: empty JSON only; not a universal theorem about absent fields.
law original_mark_defaults_off:
  {Tools.original_request(J.obj([]), True{}) == None{} : Maybe<&2, Tools.Original>}

def original_mark_defaults_off():
  {==}

# Example: the displayed draft JSON only; runtime covers the public gate.
law original_mark_drafts_skip:
  {Tools.original_request(J.obj([
    J.kv("mark_answered", J.bool(True{})), J.kv("as_draft", J.bool(True{}))]), True{}) ==
    None{} : Maybe<&2, Tools.Original>}

def original_mark_drafts_skip():
  {==}

# Example: the displayed preview JSON only; runtime covers the public gate.
law original_mark_dry_runs_skip:
  {Tools.original_request(J.obj([
    J.kv("mark_answered", J.bool(True{})), J.kv("dry_run", J.bool(True{}))]), True{}) ==
    None{} : Maybe<&2, Tools.Original>}

def original_mark_dry_runs_skip():
  {==}

law original_mark_forwards_skip:
  for args: J.Json
  {Tools.original_request(args, False{}) == None{} : Maybe<&2, Tools.Original>}

def original_mark_forwards_skip(args):
  {==}

# Example: Original/7/91 only; the plan laws quantify all identities.
law original_mark_keeps_identity:
  {Tools.original_request(J.obj([J.kv("folder", J.str("Original")), J.kv("uid", J.num(7)),
    J.kv("uidvalidity", J.num(91)), J.kv("mark_answered", J.bool(True{}))]), True{}) ==
    Some{Tools.Original{"Original", 7, 91}} : Maybe<&2, Tools.Original>}

def original_mark_keeps_identity():
  {==}

def reply_evidence(outcome: String) -> Policy.Out:
  Policy.Ok{J.obj([J.kv("sent", J.bool(True{})), J.kv("smtp_outcome", J.str(outcome))])}

# Mixed scope: any original, but only these three concrete evidence objects.
law original_mark_unaccepted_skips:
  for original: Tools.Original
  ({Tools.original_mark.after(reply_evidence("not_sent"), Some{original}) ==
    Tools.pure_out(reply_evidence("not_sent")) : IO(Policy.Out)} &
   {Tools.original_mark.after(reply_evidence("unknown"), Some{original}) ==
    Tools.pure_out(reply_evidence("unknown")) : IO(Policy.Out)} &
   {Tools.original_mark.after(reply_evidence(""), Some{original}) ==
    Tools.pure_out(reply_evidence("")) : IO(Policy.Out)})

def original_mark_unaccepted_skips(original):
  ({==}, {==}, {==})

# Mixed scope: all original identities, with the fixed accepted/sent=true evidence.
# Orchestration shape only: both sides reuse result/fields. Their returned
# values are independently observed by the fixed result examples below.
law original_mark_accepted_runs:
  for folder: String
  for uid: U32
  for uidv: U32
  {Tools.original_mark.after(reply_evidence("accepted"),
    Some{Tools.Original{folder, uid, uidv}}) ==
    do IO<Policy.Out>:
      p : Policy.Proc <- Tools.imap_proc(Ops.plan_answered(folder, uid, uidv))
      return Tools.with_fields(reply_evidence("accepted"),
        Tools.original_mark.fields(Tools.original_mark.result(p,
          Tools.Original{folder, uid, uidv})))
    : IO(Policy.Out)}

def original_mark_accepted_runs(folder, uid, uidv):
  {==}

# Result-evidence observers
# -------------------------
# These laws inspect production result interpretation, not native execution.
# I.has_attr and U32.is_eq are explicit premises, not claims that the server
# is honest or that flags persist. The concrete witnesses below are separate.

# Mixed scope: every original, with deliberately inconsistent accepted/false
# evidence. This pins the independent sent conjunct without sending mail.
law original_mark_sent_false_skips:
  for original: Tools.Original
  {Tools.original_mark.after(Policy.Ok{J.obj([
    J.kv("sent", J.bool(False{})), J.kv("smtp_outcome", J.str("accepted"))])},
    Some{original}) == Tools.pure_out(Policy.Ok{J.obj([
      J.kv("sent", J.bool(False{})), J.kv("smtp_outcome", J.str("accepted"))])}) : IO(Policy.Out)}

def original_mark_sent_false_skips(original):
  {==}

# Keep literal witnesses first so mutants fail on results, not rewrite motives.
# Concrete positive and negative witnesses, not universal parser proofs.
# The Answered witness rules out a classifier that always says unverified.
law original_mark_flag_examples:
  ({Tools.original_mark.flags(Some{[]}) ==
    Tools.OriginalNotMarked{"answered_absent"} : Tools.OriginalMark} &
   {Tools.original_mark.flags(Some{["\\Answered"]}) ==
    Tools.OriginalMarked{} : Tools.OriginalMark} &
   {Tools.original_mark.identity(Some{92}, 91) == "identity_changed" : String})

def original_mark_flag_examples():
  ({==}, {==}, {==})

# Universal conditional promise: a valid observed list lacking Answered
# cannot be reported marked, regardless of any other flags or list length.
law original_mark_absent_flags_not_marked:
  for flags: List<&2, String>
  for absent: {I.has_attr(flags, "\\Answered") == False{} : Bool}
  {Tools.original_mark.flags(Some{flags}) ==
    Tools.OriginalNotMarked{"answered_absent"} : Tools.OriginalMark}

def original_mark_absent_flags_not_marked(flags, absent):
  %Equal.sym(Bool, I.has_attr(flags, "\\Answered"), False{}, absent) :
    {Bool.pick(Tools.OriginalMark, _, Tools.OriginalMarked{},
      Tools.OriginalNotMarked{"answered_absent"}) ==
      Tools.OriginalNotMarked{"answered_absent"} : Tools.OriginalMark}
  {==}

law original_mark_present_flags_marked:
  for flags: List<&2, String>
  for present: {I.has_attr(flags, "\\Answered") == True{} : Bool}
  {Tools.original_mark.flags(Some{flags}) == Tools.OriginalMarked{} : Tools.OriginalMark}

def original_mark_present_flags_marked(flags, present):
  %Equal.sym(Bool, I.has_attr(flags, "\\Answered"), True{}, present) :
    {Bool.pick(Tools.OriginalMark, _, Tools.OriginalMarked{},
      Tools.OriginalNotMarked{"answered_absent"}) == Tools.OriginalMarked{} : Tools.OriginalMark}
  {==}

# Missing evidence is not a valid empty list. This is one concrete constructor.
law original_mark_missing_flags_unverified:
  {Tools.original_mark.flags(None{}) ==
    Tools.OriginalUnverified{"original_not_observed"} : Tools.OriginalMark}

def original_mark_missing_flags_unverified():
  {==}

law original_mark_changed_identity_refuses:
  for now: U32
  for want: U32
  for changed: {U32.is_eq(now, want) == False{} : Bool}
  {Tools.original_mark.identity(Some{now}, want) == "identity_changed" : String}

def original_mark_changed_identity_refuses(now, want, changed):
  %Equal.sym(Bool, U32.is_eq(now, want), False{}, changed) :
    {Bool.pick(String, _, "", "identity_changed") == "identity_changed" : String}
  {==}

law original_mark_incomplete_readback_unverified:
  for lines: List<&2, I.RLine>
  for uid: U32
  {Tools.original_mark.readback(False{}, lines, uid) ==
    Tools.OriginalUnverified{"mark_unverified"} : Tools.OriginalMark}

def original_mark_incomplete_readback_unverified(lines, uid):
  {==}

# Nonempty typed/framed refusal evidence always wins over any flag transcript.
law original_mark_refused_transcript_not_marked:
  for first: Char
  for rest: String
  for lines: List<&2, I.RLine>
  for uid: U32
  for uidv: U32
  {Tools.original_mark.transcript(SCon{first, rest}, lines, uid, uidv) ==
    Tools.OriginalNotMarked{SCon{first, rest}} : Tools.OriginalMark}

def original_mark_refused_transcript_not_marked(first, rest, lines, uid, uidv):
  {==}

# Universal at the parsed-evidence boundary. Parsing and the truth of a
# provider's replies remain distinct runtime/native concerns.
law original_mark_incomplete_transcript_unverified:
  for lines: List<&2, I.RLine>
  for uid: U32
  for uidv: U32
  for incomplete: {(Tools.ok_at(lines, 1) && Tools.ok_at(lines, 2) &&
    Tools.ok_at(lines, 3) && Tools.ok_at(lines, 4) &&
    Tools.uidv_is(I.ok_code(I.replies(lines, 1), "UIDVALIDITY"), uidv)) == False{} : Bool}
  {Tools.original_mark.transcript("", lines, uid, uidv) ==
    Tools.OriginalUnverified{"mark_unverified"} : Tools.OriginalMark}

def original_mark_incomplete_transcript_unverified(lines, uid, uidv, incomplete):
  %Equal.sym(Bool, Tools.ok_at(lines, 1) && Tools.ok_at(lines, 2) &&
    Tools.ok_at(lines, 3) && Tools.ok_at(lines, 4) &&
    Tools.uidv_is(I.ok_code(I.replies(lines, 1), "UIDVALIDITY"), uidv), False{}, incomplete) :
    {Tools.original_mark.readback(_, lines, uid) ==
      Tools.OriginalUnverified{"mark_unverified"} : Tools.OriginalMark}
  {==}

# An accepted, exact-command and exact-UID transcript is a non-vacuous witness.
law original_mark_complete_transcript_example:
  {Tools.original_mark.transcript("", I.frame(
    "* OK [UIDVALIDITY 91] stable\r\na1 OK selected\r\n" ++
    "* SEARCH 7\r\na2 OK searched\r\na3 OK stored\r\n" ++
    "* 1 FETCH (UID 7 FLAGS (\\Answered))\r\na4 OK fetched\r\n"), 7, 91) ==
    Tools.OriginalMarked{} : Tools.OriginalMark}

def original_mark_complete_transcript_example():
  {==}

# Fixed wire examples connect UIDVALIDITY comparison to the actual refusal
# caller. They are not universal parsing or refusal-precedence theorems.
def reply_mark_good_transcript() -> String:
  "* OK [UIDVALIDITY 91] stable\r\na1 OK selected\r\n" ++
  "* SEARCH 7\r\na2 OK searched\r\na3 OK stored\r\n" ++
  "* 1 FETCH (UID 7 FLAGS (\\Answered))\r\na4 OK fetched\r\n"

def reply_mark_changed_transcript() -> String:
  "* OK [UIDVALIDITY 92] changed\r\na1 OK selected\r\n" ++
  "* SEARCH 7\r\na2 OK searched\r\na3 OK stored\r\n" ++
  "* 1 FETCH (UID 7 FLAGS (\\Answered))\r\na4 OK fetched\r\n"

law original_mark_refusal_identity_examples:
  ({Tools.original_mark.refusal(I.frame(reply_mark_good_transcript()), 91) == "" : String} &
   {Tools.original_mark.refusal(I.frame(reply_mark_changed_transcript()), 91) ==
     "identity_changed" : String})

def original_mark_refusal_identity_examples():
  ({==}, {==})

# A fixed accepted reply includes a failed Sent-copy result. Expectations
# below are literal output objects, never derived by the helpers under test.
def reply_mark_accepted_with_failed_copy() -> Policy.Out:
  Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
    J.kv("smtp_outcome", J.str("accepted")),
    J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused"))])}

# Four concrete returned-output examples cover the result wrapper, refusal
# wiring and all three original_marked encodings together. This is not a
# theorem for arbitrary JSON/transcripts or native/storage/SMTP execution.
law original_mark_result_fields_examples:
  ({Tools.with_fields(reply_mark_accepted_with_failed_copy(),
      Tools.original_mark.fields(Tools.original_mark.result(
        Policy.ProcOk{0, reply_mark_good_transcript(), ""}, Tools.Original{"Original", 7, 91}))) ==
    Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
      J.kv("smtp_outcome", J.str("accepted")),
      J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused")),
      J.kv("original_marked", J.bool(True{})),
      J.kv("original_mark_reason", J.str("answered_observed"))])} : Policy.Out} &
   {Tools.with_fields(reply_mark_accepted_with_failed_copy(),
      Tools.original_mark.fields(Tools.original_mark.result(
        Policy.ProcOk{0, reply_mark_changed_transcript(), ""}, Tools.Original{"Original", 7, 91}))) ==
    Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
      J.kv("smtp_outcome", J.str("accepted")),
      J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused")),
      J.kv("original_marked", J.bool(False{})),
      J.kv("original_mark_reason", J.str("identity_changed"))])} : Policy.Out} &
   {Tools.with_fields(reply_mark_accepted_with_failed_copy(),
      Tools.original_mark.fields(Tools.original_mark.result(
        Policy.ProcRefused{"not started"}, Tools.Original{"Original", 7, 91}))) ==
    Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
      J.kv("smtp_outcome", J.str("accepted")),
      J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused")),
      J.kv("original_marked", J.bool(False{})),
      J.kv("original_mark_reason", J.str("helper_not_started"))])} : Policy.Out} &
   {Tools.with_fields(reply_mark_accepted_with_failed_copy(),
      Tools.original_mark.fields(Tools.original_mark.result(
        Policy.ProcFail{1, "uncertain"}, Tools.Original{"Original", 7, 91}))) ==
    Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
      J.kv("smtp_outcome", J.str("accepted")),
      J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused")),
      J.kv("original_marked", J.str("unverified")),
      J.kv("original_mark_reason", J.str("mark_unverified"))])} : Policy.Out})

def original_mark_result_fields_examples():
  ({==}, {==}, {==}, {==})

# Fixed stopped transcripts pin refusal output, not arbitrary parsing or
# refusal precedence. SMTP acceptance and the failed Sent copy remain intact.
law original_mark_search_refusal_fields_example:
  {Tools.with_fields(reply_mark_accepted_with_failed_copy(),
      Tools.original_mark.fields(Tools.original_mark.result(
        Policy.ProcOk{0, "* OK [UIDVALIDITY 91] stable\r\na1 OK selected\r\na2 NO search refused\r\n", ""},
        Tools.Original{"Original", 7, 91}))) ==
    Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
      J.kv("smtp_outcome", J.str("accepted")),
      J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused")),
      J.kv("original_marked", J.bool(False{})),
      J.kv("original_mark_reason", J.str("search_refused"))])} : Policy.Out}

def original_mark_search_refusal_fields_example():
  {==}

law original_mark_store_refusal_fields_example:
  {Tools.with_fields(reply_mark_accepted_with_failed_copy(),
      Tools.original_mark.fields(Tools.original_mark.result(
        Policy.ProcOk{0, "* OK [UIDVALIDITY 91] stable\r\na1 OK selected\r\n" ++
          "* SEARCH 7\r\na2 OK searched\r\na3 NO store refused\r\n", ""},
        Tools.Original{"Original", 7, 91}))) ==
    Policy.Ok{J.obj([J.kv("sent", J.bool(True{})),
      J.kv("smtp_outcome", J.str("accepted")),
      J.kv("sent_copy", J.str("failed or unconfirmed (check Sent before saving again): refused")),
      J.kv("original_marked", J.bool(False{})),
      J.kv("original_mark_reason", J.str("store_refused"))])} : Policy.Out}

def original_mark_store_refusal_fields_example():
  {==}

# Unknown time refuses composition regardless of either random result.
law unknown_clock_refuses_stamp:
  for a: Result<&1, &1, U32 & String, U32>
  for b: Result<&1, &1, U32 & String, U32>
  {Tools.stamp_checked(0, a, b) ==
    Fail{"system clock is unavailable or invalid"} : Result<&2, &2, String, Tools.Stamp>}

def unknown_clock_refuses_stamp(a, b):
  {==}

# The reservation-time refusal is pure IO, with no counter or SMTP effect,
# including when the daily limit is zero.
law unknown_clock_refuses_reservation:
  for envelope: String
  for limit: U32
  for dir: String
  for s: Tools.Sent
  {Tools.send_allowed.clock(Tools.clock_checked(0), envelope, limit, dir, s) ==
    Tools.pure_out(Tools.send_not_attempted(
      Policy.Err{"system clock is unavailable or invalid; nothing was sent"})) : IO(Policy.Out)}

def unknown_clock_refuses_reservation(envelope, limit, dir, s):
  {==}

# The rejected correspondence window returns the selected page without IO.
# Runtime tests cover the clock sample, threshold and callers.
law invalid_brief_clock_keeps_selected_page:
  for p: Tools.BriefPage
  for me: String
  for now: U32
  {Tools.brief_contacts.clock(False{}, p, me, now) ==
    IO.pure(Tools.Shown, Tools.brief_output(p, Tools.contacts_failed("", Policy.error_detail(
      "not scanned: system clock cannot support the 30-day correspondence window",
      Policy.Unclassified{})), me, "")) :
    IO(Tools.Shown)}

def invalid_brief_clock_keeps_selected_page(p, me, now):
  {==}

# Structured search flag witnesses
# --------------------------------

# LAW: this validated answered Boolean selects its exact flag key.
law search_answered_true_key:
  {Tools.keys_of(J.obj([J.kv("answered", J.bool(True{}))])) ==
    Done{[I.KAnswered{}]} : Tools.Keys()}

def search_answered_true_key():
  {==}

# LAW: this validated answered Boolean selects its exact flag key.
law search_answered_false_key:
  {Tools.keys_of(J.obj([J.kv("answered", J.bool(False{}))])) ==
    Done{[I.KUnanswered{}]} : Tools.Keys()}

def search_answered_false_key():
  {==}

# LAW: this validated draft Boolean selects its exact flag key.
law search_draft_true_key:
  {Tools.keys_of(J.obj([J.kv("draft", J.bool(True{}))])) ==
    Done{[I.KDraft{}]} : Tools.Keys()}

def search_draft_true_key():
  {==}

# LAW: this validated draft Boolean selects its exact flag key.
law search_draft_false_key:
  {Tools.keys_of(J.obj([J.kv("draft", J.bool(False{}))])) ==
    Done{[I.KUndraft{}]} : Tools.Keys()}

def search_draft_false_key():
  {==}

# LAW: the empty argument object adds no structured search flag.
law search_flags_omitted:
  {Tools.keys_of(J.obj([])) == Done{[]} : Tools.Keys()}

def search_flags_omitted():
  {==}

# Opt-in folder overview: dispatch and public evidence shape.
# These laws do not prove native resource enforcement or server behavior.
law folder_counts_absent_keeps_legacy:
  for args: J.Json
  {Tools.t_folders.choice(None{}, args) == Tools.t_folders_legacy(args) : IO(Policy.Out)}

def folder_counts_absent_keeps_legacy(args):
  {==}

law folder_counts_false_keeps_legacy:
  for args: J.Json
  {Tools.t_folders.choice(Some{J.JBool{False{}}}, args) ==
    Tools.t_folders_legacy(args) : IO(Policy.Out)}

def folder_counts_false_keeps_legacy(args):
  {==}

law folder_counts_true_uses_overview:
  for args: J.Json
  {Tools.t_folders.choice(Some{J.JBool{True{}}}, args) == Tools.t_folder_status() : IO(Policy.Out)}

def folder_counts_true_uses_overview(args):
  {==}

law folder_counts_null_refuses:
  for args: J.Json
  {Tools.t_folders.choice(Some{J.JNull{}}, args) ==
    Tools.pure_out(Policy.Err{"counts must be a Boolean"}) : IO(Policy.Out)}

def folder_counts_null_refuses(args):
  {==}

law folder_unknown_has_no_numeric_fields:
  for reason: FolderStatus.UnknownReason
  {Tools.folder_status_count(FolderStatus.Unknown{reason}) ==
    J.obj([J.kv("state", J.str("unknown")), J.kv("reason", J.str(FolderStatus.unknown_name(reason)))]) : J.Json}

def folder_unknown_has_no_numeric_fields(reason):
  {==}

law folder_highest_modseq_stays_text:
  for decimal: String
  {Tools.folder_status_modseq(FolderStatus.Highest{decimal}) ==
    [J.kv("highest_modseq", J.str(decimal)), J.kv("modseq_state", J.str("known"))] : List<&2, J.Json>}

def folder_highest_modseq_stays_text(decimal):
  {==}

law folder_oversized_fallback_refuses:
  for complete: Bool
  for json: J.Json
  {Tools.folder_status_out.bounded(False{}, complete, json) ==
    Policy.Err{"folder overview exceeds the 262144-byte result limit"} : Policy.Out}

def folder_oversized_fallback_refuses(complete, json):
  {==}

law folder_incomplete_result_is_partial:
  for json: J.Json
  {Tools.folder_status_out.bounded(True{}, False{}, json) == Policy.Partial{json} : Policy.Out}

def folder_incomplete_result_is_partial(json):
  {==}

# Clean HTML rendering
# --------------------

# LAW: input without a markup or reference opener uses plain whitespace normalization
law clean_markup_free_is_plain:
  for +s: String
  for ids: Map<&2, U32>
  for no_markup: {Clean.has_markup(s) == False{} : Bool}
  {Clean.view_text(Clean.render(s, ids)) == Clean.view_text(Clean.plain(s)) : String}

def clean_markup_free_is_plain(s, ids, no_markup):
  %Equal.sym(Bool, Clean.has_markup(s), False{}, no_markup) :
    {Clean.view_text(Clean.render.if(_, s, ids)) == Clean.view_text(Clean.plain(s)) : String}
  {==}

# LAW: a reported href is exactly its decoded attribute value
law clean_link_preserves_href:
  for raw: String
  {CleanLink.original(CleanLink.result(CleanLink.decode(raw))) == CleanLink.decode(raw) : String}

def clean_link_preserves_href(raw):
  {==}

# LAW: the optional unwrapped URL depends only on the reported href
law clean_unwrap_depends_on_href:
  for raw: String
  {CleanLink.destination(CleanLink.result(CleanLink.decode(raw))) ==
    CleanLink.unwrapped(CleanLink.classify(CleanLink.original(CleanLink.result(CleanLink.decode(raw)))))
      : Maybe<&2, String>}

def clean_unwrap_depends_on_href(raw):
  {==}

def clean_ordinary_conserves(hold: Bool, overflow: Bool, restart: Bool, -after: M.HtmlScan,
  -out: M.HtmlOut, -scope: Clean.Scope, -pending: U32, -width: U32, -ledger: Ledger.Ledger,
  -details: Clean.Details, -bucket: Ledger.Bucket)
  -> {Clean.state_accounting(Clean.ordinary.state(after, out, scope,
        Ledger.step_apply(Clean.ordinary.step(hold, overflow, restart, bucket), ledger, pending, width),
        details)) ==
      Ledger.step_apply(Clean.ordinary.step(hold, overflow, restart, bucket), ledger, pending, width)
      : Ledger.Ledger & U32}:
  match hold overflow restart:
    case False{} _ _:
      {==}
    case True{} True{} _:
      {==}
    case True{} False{} True{}:
      {==}
    case True{} False{} False{}:
      {==}

def clean_tag_conserves(layout: M.HtmlScan & M.HtmlOut, -scope: Clean.Scope,
  -ledger: Ledger.Ledger, -details: Clean.Details)
  -> {Clean.state_accounting(Clean.tag.state(layout, scope, ledger, details)) == (ledger, 0)
      : Ledger.Ledger & U32}:
  match layout:
    case Tuple{_, _}:
      {==}

def clean_bogus_conserves(scope: Clean.Scope, -scan: M.HtmlScan, -out: M.HtmlOut,
  -pending: U32, -width: U32, -ledger: Ledger.Ledger, -details: Clean.Details)
  -> {Clean.state_accounting(Clean.bogus.state(scope, scan, out, (pending + width : U32),
        ledger, details)) ==
      Ledger.step_apply(Clean.step.account.bogus(scope), ledger, pending, width)
      : Ledger.Ledger & U32}:
  match scope:
    case Clean.Scope{_, _, _, _, _, _}:
      {==}

def clean_tag_finish_conserves(+close: Bool, +name: String, +source: String,
  +raw: Maybe<&2, Ledger.Bucket>, +out: M.HtmlOut, +head: Bool, +templates: U32, +cell: Bool,
  +bogus: Ledger.Bucket, +depth: U32, +pending: U32, +width: U32, +ledger: Ledger.Ledger,
  +details: Clean.Details, +ids: Map<&2, U32>)
  -> {Clean.state_accounting(Clean.tag.finish(close, name, source, (pending + width : U32), out,
        Clean.Scope{head, templates, cell, raw, bogus, depth}, ledger, details, ids)) ==
      (Ledger.charge(Clean.scoped.bucket(Clean.Scope{head, templates, cell, raw, bogus, depth},
        Clean.tag.bucket(raw, name, Clean.hidden(out) ||
          Clean.hidden(Clean.update_out(
            Clean.inert(Clean.Scope{head, templates, cell, raw, bogus, depth}),
            Clean.inert(Clean.scope.tag(Clean.Scope{head, templates, cell, raw, bogus, depth}, close, name)),
            close, name, source, out)))), (pending + width : U32), ledger), 0)
      : Ledger.Ledger & U32}:
  +scope : Clean.Scope = Clean.Scope{head, templates, cell, raw, bogus, depth}
  +next = Clean.scope.tag(scope, close, name)
  +updated = Clean.update_out(Clean.inert(scope), Clean.inert(next), close, name, source, out)
  +hide = Clean.hidden(out) || Clean.hidden(updated)
  tag = Bool.pick(M.HtmlTag, Html.html_text.simple_tag(name), M.Other{}, M.html_text.tag(name))
  clean_tag_conserves(Clean.tag.layout(Bool.not(hide), tag, close, name, cell, updated), next,
    Ledger.charge(Clean.scoped.bucket(scope, Clean.tag.bucket(raw, name, hide)),
      (pending + width : U32), ledger),
    Clean.update_details(Clean.inert(scope) || Clean.inert(next) || Clean.hidden(updated),
      Clean.inert(scope) || Clean.inert(next), close, name, source,
      (pending + width : U32), out, details, ids))

def clean_ordinary_call(+after: M.HtmlScan, +before: M.HtmlScan, +out: M.HtmlOut,
  +old: M.HtmlOut, +scope: Clean.Scope, +pending: U32, +width: U32, +ledger: Ledger.Ledger,
  +details: Clean.Details)
  -> {Clean.state_accounting(Clean.ordinary.next(after, before, out, old, scope, pending, width,
        ledger, details)) ==
      Ledger.step_apply(Clean.ordinary.step(Clean.delayed(after), Clean.cdata_overflow(before, after),
        Clean.reopens(before, after), Clean.scoped.bucket(scope, Clean.text.bucket(before, after,
          scope, Clean.source_bucket(Clean.hidden(old), old, out)))), ledger, pending, width)
      : Ledger.Ledger & U32}:
  bucket = Clean.scoped.bucket(scope, Clean.text.bucket(before, after, scope,
    Clean.source_bucket(Clean.hidden(old), old, out)))
  clean_ordinary_conserves(Clean.delayed(after), Clean.cdata_overflow(before, after),
    Clean.reopens(before, after), after, out, scope, pending, width, ledger, details, bucket)

def clean_step_non_tag_conserves(kind: Clean.StepKind, +after: M.HtmlScan, +out: M.HtmlOut,
  +before: M.HtmlScan, +old: M.HtmlOut, +scope: Clean.Scope, +pending: U32, +width: U32,
  +ledger: Ledger.Ledger, +details: Clean.Details, +c: Char, +rest: String)
  -> {Clean.state_accounting(Clean.step.non_tag(kind, after, out, before, old, scope,
        (pending + width : U32), pending, width, ledger, details, c, rest)) ==
      Ledger.step_apply(Clean.step.account.non_tag(kind, after, out, before, old, scope, c, rest),
        ledger, pending, width) : Ledger.Ledger & U32}:
  match kind:
    case Clean.CommentStep{}:
      {==}
    case Clean.BogusStep{}:
      clean_bogus_conserves(Clean.bogus.scope(Clean.conditional(before, c, rest), before, scope),
        after, out, pending, width, ledger, details)
    case Clean.RefStep{_, _}:
      {==}
    case Clean.TagStep{_, _, _}:
      clean_ordinary_call(after, before, out, old, scope, pending, width, ledger, details)
    case Clean.OrdinaryStep{}:
      clean_ordinary_call(after, before, out, old, scope, pending, width, ledger, details)

def clean_step_by_raw_conserves(raw: Maybe<&2, Ledger.Bucket>, kind: Clean.StepKind,
  +after: M.HtmlScan, +out: M.HtmlOut, +before: M.HtmlScan, +old: M.HtmlOut, +scope: Clean.Scope,
  +pending: U32, +width: U32, +ledger: Ledger.Ledger, +details: Clean.Details,
  +c: Char, +rest: String)
  -> {Clean.state_accounting(Clean.step.by_raw(raw, kind, after, out, before, old, scope,
        (pending + width : U32), pending, width, ledger, details, c, rest)) ==
      Ledger.step_apply(Clean.step.account.by_raw(raw, kind, after, out, before, old, scope, c, rest),
        ledger, pending, width) : Ledger.Ledger & U32}:
  match raw:
    case Some{_}:
      {==}
    case None{}:
      clean_step_non_tag_conserves(kind, after, out, before, old, scope, pending, width, ledger,
        details, c, rest)

def clean_step_routed_conserves(kind: Clean.StepKind, +after: M.HtmlScan,
  +raw: Maybe<&2, Ledger.Bucket>, +out: M.HtmlOut, +before: M.HtmlScan, +old: M.HtmlOut,
  +head: Bool, +templates: U32, +cell: Bool, +bogus: Ledger.Bucket, +depth: U32,
  +pending: U32, +width: U32, +ledger: Ledger.Ledger, +details: Clean.Details,
  +c: Char, +rest: String, +ids: Map<&2, U32>)
  -> {Clean.state_accounting(Clean.step.routed(kind, after, raw, out, before, old,
        Clean.Scope{head, templates, cell, raw, bogus, depth},
        (pending + width : U32), pending, width, ledger, details, c, rest, ids)) ==
      Ledger.step_apply(Clean.step.account.routed(kind, after, raw, out, before, old,
        Clean.Scope{head, templates, cell, raw, bogus, depth}, c, rest),
        ledger, pending, width) : Ledger.Ledger & U32}:
  match kind:
    case Clean.TagStep{close, name, source}:
      clean_tag_finish_conserves(close, name, source, raw, out, head, templates, cell,
        bogus, depth, pending, width, ledger, details, ids)
    case Clean.CommentStep{}:
      clean_step_by_raw_conserves(raw, Clean.CommentStep{}, after, out, before, old,
        Clean.Scope{head, templates, cell, raw, bogus, depth},
        pending, width, ledger, details, c, rest)
    case Clean.BogusStep{}:
      clean_step_by_raw_conserves(raw, Clean.BogusStep{}, after, out, before, old,
        Clean.Scope{head, templates, cell, raw, bogus, depth},
        pending, width, ledger, details, c, rest)
    case Clean.RefStep{name, mode}:
      clean_step_by_raw_conserves(raw, Clean.RefStep{name, mode}, after, out, before, old,
        Clean.Scope{head, templates, cell, raw, bogus, depth},
        pending, width, ledger, details, c, rest)
    case Clean.OrdinaryStep{}:
      clean_step_by_raw_conserves(raw, Clean.OrdinaryStep{}, after, out, before, old,
        Clean.Scope{head, templates, cell, raw, bogus, depth},
        pending, width, ledger, details, c, rest)

def clean_step_route_conserves(next: M.HtmlScan & M.HtmlOut, scope: Clean.Scope,
  +before: M.HtmlScan, +old: M.HtmlOut, +pending: U32, +width: U32, +ledger: Ledger.Ledger,
  +details: Clean.Details, +c: Char, +rest: String, +ids: Map<&2, U32>)
  -> {Clean.state_accounting(Clean.step.route(next, before, old, scope, pending, width, ledger,
        details, c, rest, ids)) ==
      Ledger.step_apply(Clean.step.account.route(next, before, old, scope, c, rest),
        ledger, pending, width) : Ledger.Ledger & U32}:
  match next scope:
    case Tuple{+after, out} Clean.Scope{head, templates, cell, raw, bogus, depth}:
      clean_step_routed_conserves(Clean.scan_kind(after), after, raw, out, before, old, head,
        templates, cell, bogus, depth, pending, width, ledger, details, c, rest, ids)

# LAW: every clean scanner step accounts for pending plus width via a conservative ledger step
law clean_step_conserves_bytes:
  for +c: Char
  for +rest: String
  for +width: U32
  for +state: Clean.State
  for +ids: Map<&2, U32>
  {Clean.state_accounting(Clean.step(c, rest, width, state, ids)) ==
    Ledger.step_apply(Clean.step_account(c, rest, state),
      Pair.fst(Ledger.Ledger, U32, Clean.state_accounting(state)),
      Pair.snd(Ledger.Ledger, U32, Clean.state_accounting(state)), width) : Ledger.Ledger & U32}

def clean_step_conserves_bytes(c, rest, width, state, ids):
  match state:
    case Clean.State{scan, out, scope, pending, ledger, details}:
      clean_step_route_conserves(M.html_text.step(c, rest, True{}, scan, out), scope, scan, out,
        pending, width, ledger, details, c, rest, ids)

def clean_finish_view_conserves(details: Clean.Details, -closed: M.HtmlOut, -ledger: Ledger.Ledger)
  -> {Clean.view_ledger(Clean.finish.view(closed, ledger, details)) == ledger : Ledger.Ledger}:
  match details:
    case Clean.Details{_, _, _, _, _}:
      {==}

# LAW: finishing the clean scanner charges all remaining pending bytes to one bucket
law clean_finish_conserves_bytes:
  for +state: Clean.State
  {Clean.view_ledger(Clean.finish(state)) ==
    Ledger.charge(Clean.finish_bucket(state),
      Pair.snd(Ledger.Ledger, U32, Clean.state_accounting(state)),
      Pair.fst(Ledger.Ledger, U32, Clean.state_accounting(state))) : Ledger.Ledger}

def clean_finish_conserves_bytes(state):
  match state:
    case Clean.State{+scan, +out, scope, pending, ledger, details}:
      +closed = M.html_text.close(scan, out)
      clean_finish_view_conserves(Clean.close_anchor(details, closed), closed,
        Ledger.charge(Clean.scoped.bucket(scope,
          Clean.finish.bucket(scan, Clean.source_bucket(Clean.hidden(out), out, closed))),
          pending, ledger))

def clean_crlf_step_conserves(account: Ledger.Step, -scan: M.HtmlScan, -out: M.HtmlOut,
  -scope: Clean.Scope, -pending: U32, -ledger: Ledger.Ledger, -details: Clean.Details)
  -> {Clean.state_accounting(Clean.ordinary.state(scan, out, scope,
        Ledger.step_apply(account, ledger, pending, 1), details)) ==
      Ledger.step_apply(account, ledger, pending, 1) : Ledger.Ledger & U32}:
  match account:
    case Ledger.FlushAll{_}:
      {==}
    case Ledger.HoldAll{}:
      {==}
    case Ledger.FlushPending{_}:
      {==}
    case Ledger.FlushWidth{_}:
      {==}

# LAW: a CRLF line feed step either holds or charges its single byte
law clean_crlf_conserves_bytes:
  for +state: Clean.State
  {Clean.state_accounting(Clean.crlf_step(state)) ==
    Ledger.step_apply(Clean.crlf_account(state),
      Pair.fst(Ledger.Ledger, U32, Clean.state_accounting(state)),
      Pair.snd(Ledger.Ledger, U32, Clean.state_accounting(state)), 1) : Ledger.Ledger & U32}

def clean_crlf_conserves_bytes(state):
  match state:
    case Clean.State{scan, out, scope, pending, ledger, details}:
      clean_crlf_step_conserves(Clean.crlf.account(scan, out, scope), scan, out, scope,
        pending, ledger, details)

def clean_cdata_vis(vis: M.HtmlVisibility, -text: String, -gap: U32, -pre: Bool,
  -rest: String, -width: U32, -head: Bool, -templates: U32, -cell: Bool, -bogus: Ledger.Bucket,
  -pending: U32, -ledger: Ledger.Ledger, -details: Clean.Details, -ids: Map<&2, U32>)
  -> {Clean.state_accounting(Clean.step('>', rest, width,
        Clean.State{M.InText{M.Cdata{2}}, M.HtmlOut{text, gap, pre, vis},
          Clean.Scope{head, templates, cell, None{}, bogus, 0},
          pending, ledger, details}, ids)) ==
      (Ledger.charge(Ledger.MarkupBytes{}, (pending + width : U32), ledger), 0)
      : Ledger.Ledger & U32}:
  match vis:
    case M.OriginalHtml{}:
      {==}
    case M.VisibleHtml{_, _}:
      {==}
    case M.CleanHtml{_, _, _, _}:
      {==}

# LAW: closing a CDATA section with ']]>' charges the held brackets and '>' to markup
law clean_cdata_close_charges_markup:
  for +rest: String
  for +width: U32
  for +out: M.HtmlOut
  for +head: Bool
  for +templates: U32
  for +cell: Bool
  for +bogus: Ledger.Bucket
  for +pending: U32
  for +ledger: Ledger.Ledger
  for +details: Clean.Details
  for +ids: Map<&2, U32>
  {Clean.state_accounting(Clean.step('>', rest, width,
    Clean.State{M.InText{M.Cdata{2}}, out,
      Clean.Scope{head, templates, cell, None{}, bogus, 0},
      pending, ledger, details}, ids)) ==
    (Ledger.charge(Ledger.MarkupBytes{}, (pending + width : U32), ledger), 0)
    : Ledger.Ledger & U32}

def clean_cdata_close_charges_markup(rest, width, out, head, templates, cell, bogus, pending,
  ledger, details, ids):
  match out:
    case M.HtmlOut{text, gap, pre, vis}:
      clean_cdata_vis(vis, text, gap, pre, rest, width, head, templates, cell, bogus, pending,
        ledger, details, ids)
