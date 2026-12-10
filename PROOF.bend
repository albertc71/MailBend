# MailBend: the proofs of LAWS.bend, in its order and under its section
# names. Most laws hold by computation ({==}): a plan's structure decides
# its classifiers whatever the mailbox names, UIDs or keys. Where a plan
# branches on a Bool or a fetch item, the proof matches that parameter so
# each branch computes. A plan that branches on a computed value gets a
# lemma taking that value as a parameter, named after its law: `.if` for a
# computed Bool, `.put` for computed colour bits. Lemma parameters that
# only appear in the goal are erased.

import Base
import ./tests/formal/budget-observers.bend as Budget
import ./tests/formal/budget-proofs.bend as BudgetProof
import ./tests/formal/budget-bind-observers.bend as BindBudget
import ./tests/formal/budget-bind-proofs.bend as BindProof
import ./tests/formal/scalar-escape-proofs.bend as ScalarProof
import ./tests/formal/json-size-proofs.bend as JsonSize
import ./tests/formal/elision-proofs.bend as Elision
import ./LAWS.bend as Laws
import ./src/json.bend as J
import ./src/codec.bend as C
import ./src/imap.bend as I
import ./src/mime.bend as M
import ./src/content-signals.bend as Content
import ./src/sender-auth.bend as Sender
import ./src/sections.bend as Part

import ./src/search-cursor.bend as SC
import ./src/image.bend as Image
import ./src/jev.bend as Jev
import ./src/filing-tree.bend as Tree
import ./src/secrets.bend as Secrets
import ./src/otp.bend as Otp
import ./src/ops.bend as Ops
import ./src/login-budget.bend as Login
import ./src/brief.bend as Brief
import ./src/contacts.bend as Contacts
import ./src/smtp.bend as S
import ./src/response.bend as Response
import ./src/fold.bend as Fold
import ./src/clean-ledger.bend as Ledger
import ./src/policy.bend as Policy
import ./tests/formal/smtp-tls.bend as SmtpTls
import ./tests/formal/role-folders.bend as RoleFolders

# Tool classes
# ------------

def Laws.read_is_read_only():
  {==}

def Laws.search_is_read_only():
  {==}

def Laws.delete_is_not_read_only():
  {==}

def Laws.download_is_not_read_only():
  {==}

def Laws.trash_is_not_destructive():
  {==}

def Laws.read_only_tools_are_exactly_thirteen():
  {==}

def Laws.tools_listed_per_config(drafts):
  match drafts:
    case True{}:
      ({==}, {==}, {==}, {==}, {==}, {==})
    case False{}:
      ({==}, {==}, {==}, {==}, {==}, {==})

def Laws.from_name_inverts_name(op):
  match op:
    case Ops.OProbe{}:
      {==}
    case Ops.OListFolders{}:
      {==}
    case Ops.OSearch{}:
      {==}
    case Ops.OGet{}:
      {==}
    case Ops.OGetMany{}:
      {==}
    case Ops.OGetNew{}:
      {==}
    case Ops.OBrief{}:
      {==}
    case Ops.ORefresh{}:
      {==}
    case Ops.OGetThread{}:
      {==}
    case Ops.OAwaitingReply{}:
      {==}
    case Ops.OContacts{}:
      {==}
    case Ops.OCorrespondents{}:
      {==}
    case Ops.OClassify{}:
      {==}
    case Ops.OTriage{}:
      {==}
    case Ops.OApplyRules{}:
      {==}
    case Ops.OGetAttachment{}:
      {==}
    case Ops.OMarkRead{}:
      {==}
    case Ops.OMarkUnread{}:
      {==}
    case Ops.OFlag{}:
      {==}
    case Ops.OUnflag{}:
      {==}
    case Ops.OTag{}:
      {==}
    case Ops.OUntag{}:
      {==}
    case Ops.OMove{}:
      {==}
    case Ops.OArchive{}:
      {==}
    case Ops.OLabel{}:
      {==}
    case Ops.OTrash{}:
      {==}
    case Ops.ODelete{}:
      {==}
    case Ops.OCreateFolder{}:
      {==}
    case Ops.ORenameFolder{}:
      {==}
    case Ops.OSaveDraft{}:
      {==}
    case Ops.OSend{}:
      {==}
    case Ops.OReply{}:
      {==}
    case Ops.OForward{}:
      {==}

# Read plans
# ----------

def Laws.plan_quota_writes_nothing():
  {==}

def Laws.probe_writes_nothing():
  {==}

def Laws.folders_write_nothing():
  {==}

def Laws.roles_write_nothing():
  {==}

# Keep before folder_status_commands_write_nothing and image_reads_write_nothing: the effect-classifiers-negative-control mutant (docs/safety-claims.json) must first fail here.
def Laws.any_writes_after_read():
  {==}

def Laws.folder_status_effects(name, modseq, required):
  {==}

def Laws.folder_status_roles_exact():
  {==}

def Laws.folder_status_empty_exact(fast, modseq):
  {==}

def Laws.folder_status_commands_empty(modseq):
  {==}

def Laws.folder_status_commands_exact(name, rest, modseq):
  {==}

def Laws.folder_status_fast_exact(name, rest, modseq):
  match modseq:
    case False{}:
      {==}
    case True{}:
      {==}

def Laws.folder_status_fallback_exact(name, rest, modseq):
  match modseq:
    case False{}:
      {==}
    case True{}:
      {==}

def Laws.folder_status_render_exact(name, modseq):
  match modseq:
    case False{}:
      {==}
    case True{}:
      {==}

def Laws.folder_list_status_render_exact(modseq):
  match modseq:
    case False{}:
      {==}
    case True{}:
      {==}

def Laws.folder_status_gate_render_exact():
  {==}

def folder_status_commands_write_nothing(names: List<&2, String>, +modseq: Bool)
  -> {I.any_writes(Ops.folder_status_commands(names, modseq)) == False{} : Bool}:
  match names:
    case Nil{}:
      {==}
    case name <> rest:
      folder_status_commands_write_nothing(rest, modseq)

def folder_status_nonempty_write_nothing(name: String, rest: List<&2, String>, fast: Bool, modseq: Bool)
  -> {I.any_writes(Ops.plan_folder_status(name <> rest, fast, modseq)) == False{} : Bool}:
  match fast modseq:
    case False{} False{}:
      folder_status_commands_write_nothing(rest, False{})
    case False{} True{}:
      folder_status_commands_write_nothing(rest, True{})
    case True{} False{}:
      {==}
    case True{} True{}:
      {==}

def Laws.folder_status_writes_nothing(names, fast, modseq):
  match names:
    case Nil{}:
      {==}
    case name <> rest:
      folder_status_nonempty_write_nothing(name, rest, fast, modseq)

def Laws.arrival_poll_writes_nothing(names, fast):
  match fast:
    case True{}:
      Laws.folder_status_writes_nothing(names, True{}, False{})
    case False{}:
      folder_status_commands_write_nothing(names, False{})

def Laws.folder_scan_writes_nothing():
  {==}

def Laws.search_writes_nothing(mbox, keys):
  {==}

def Laws.parts_write_nothing(mbox, uid):
  {==}

def Laws.part_writes_nothing(mbox, uid, uidv, section, max):
  {==}

def Laws.part_guarded(mbox, uid, uidv, section, max):
  {==}

def Laws.image_round_guarded(mbox, uidv, reads):
  {==}

def Laws.image_round_fetch_empty():
  {==}

def Laws.image_round_fetch_exact(uid, ranges, rest):
  {==}

def Laws.image_round_section_empty():
  {==}

def Laws.image_round_section_exact(section, max, rest):
  {==}

def image_reads_write_nothing(reads: List<&2, Ops.PartRead>)
  -> {I.any_writes(Ops.image_reads(reads)) == False{} : Bool}:
  match reads:
    case Nil{}:
      {==}
    case Ops.PartRead{uid, ranges} <> rest:
      image_reads_write_nothing(rest)

def Laws.image_round_writes_nothing(mbox, uidv, reads):
  image_reads_write_nothing(reads)

def Laws.search_page_writes_nothing(mbox, keys, cursor):
  match cursor:
    case SC.Start{}:
      {==}
    case SC.Continue{uidv, before}:
      {==}

def Laws.search_capability_discovery_writes_nothing():
  {==}

def Laws.uid_search_writes_nothing(mbox, keys, esearch, within):
  match esearch:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.search_within_writes_nothing(mbox, keys, cursor, within):
  match cursor within:
    case SC.Start{} False{}:
      {==}
    case SC.Start{} True{}:
      {==}
    case SC.Continue{uidv, before} False{}:
      {==}
    case SC.Continue{uidv, before} True{}:
      {==}

def Laws.search_within_checks_capability_first(mbox, keys, cursor):
  {==}

def Laws.search_fallback_checks_capability_first(mbox, keys, cursor):
  {==}

def Laws.search_page_examines(mbox, keys, cursor):
  match cursor:
    case SC.Start{}:
      {==}
    case SC.Continue{uidv, before}:
      {==}

def Laws.search_continuation_pins_identity(mbox, keys, uidv, before):
  {==}

def Laws.get_writes_nothing(mbox, uid, max):
  {==}

def Laws.get_many_writes_nothing(mbox, uids, max, uidv):
  {==}

def Laws.get_many_pins_identity(mbox, uids, max, uidv):
  {==}

def Laws.get_checked_writes_nothing(mbox, uid, max, uidv):
  match uidv:
    case None{}:
      {==}
    case Some{v}:
      {==}

def Laws.get_checked_pins_identity(mbox, uid, max, uidv):
  {==}

def Laws.get_checked_without_identity_unchanged(mbox, uid, max):
  {==}

def Laws.headers_write_nothing(mbox, uids):
  {==}

def Laws.search_headers_write_nothing(mbox, uids):
  {==}

def Laws.preflight_writes_nothing(mbox):
  {==}

# plan_new branches on whether the checkpoint is the largest UID: both the
# EXAMINE-only plan there and the search plan elsewhere write nothing
def get_new_writes_nothing.if(at_end: Bool, -mbox: String, -since: U32)
  -> {I.any_writes(Ops.plan_new.if(at_end, mbox, since)) == False{} : Bool}:
  match at_end:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.get_new_writes_nothing(mbox, since):
  get_new_writes_nothing.if(U32.is_eq(since, Ops.max_uid()), mbox, since)

def Laws.get_new_now_examines_only(mbox):
  {==}

def Laws.refresh_plan(mbox, uids, uidv):
  ({==}, {==})

def Laws.refresh_qresync_plan(mbox, uids, uidv, modseq):
  ({==}, {==})

def Laws.refresh_condstore_plan(mbox, uids, uidv, modseq):
  ({==}, {==})

def Laws.refresh_enable_wire():
  {==}

def Laws.refresh_qresync_wire(mbox, uidv, modseq, uids):
  {==}

def Laws.refresh_condstore_wire(mbox):
  {==}

def Laws.refresh_changed_wire(uids, modseq):
  {==}

def Laws.thread_start_writes_nothing(mbox, uid, uidv):
  match uidv:
    case None{}:
      {==}
    case Some{v}:
      {==}

def Laws.thread_start_checked_exact(mbox, uid, uidv):
  {==}

def Laws.thread_start_unchecked_exact(mbox, uid):
  {==}

# The thread plans are lists over folders and keys, so their law rests on
# lemmas by induction over those lists: the searches add no write to what
# follows them, so neither plan writes anything.

def thread_searches_add_no_write(keys: List<&2, I.Key>, -rest: List<&2, I.Cmd>)
  -> {I.any_writes(Ops.thread_searches(keys, rest)) == I.any_writes(rest) : Bool}:
  match keys:
    case Nil{}:
      {==}
    case k <> t:
      thread_searches_add_no_write(t, rest)

def thread_search_writes_nothing(folders: List<&2, String>, +keys: List<&2, I.Key>)
  -> {I.any_writes(Ops.plan_thread_search(folders, keys)) == False{} : Bool}:
  match folders:
    case Nil{}:
      {==}
    case mbox <> t:
      Equal.trans(Bool,
        I.any_writes(Ops.thread_searches(keys, Ops.plan_thread_search(t, keys))),
        I.any_writes(Ops.plan_thread_search(t, keys)),
        False{},
        thread_searches_add_no_write(keys, Ops.plan_thread_search(t, keys)),
        thread_search_writes_nothing(t, keys))

def thread_headers_write_nothing(found: List<&2, Ops.FolderUids>)
  -> {I.any_writes(Ops.plan_thread_headers(found)) == False{} : Bool}:
  match found:
    case Nil{}:
      {==}
    case Ops.FolderUids{mbox, uids} <> t:
      thread_headers_write_nothing(t)

def Laws.thread_plans_write_nothing(folders, keys, found):
  %Equal.sym(Bool, I.any_writes(Ops.plan_thread_search(folders, keys)), False{},
    thread_search_writes_nothing(folders, keys)) :
    {Bool.or(_, I.any_writes(Ops.plan_thread_headers(found))) == False{} : Bool}
  thread_headers_write_nothing(found)

def thread_body_writes.if(empty: Bool, -mbox: String, -uid: U32, -uidv: U32, -max: U32)
  -> {I.any_writes(Ops.plan_thread_body.if(empty, mbox, uid, uidv, max)) == False{} : Bool}:
  match empty:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.thread_body_writes_nothing(mbox, uid, uidv, max):
  thread_body_writes.if(U32.is_zero(max), mbox, uid, uidv, max)

def Laws.thread_body_empty_fetches_nothing(mbox, uid, uidv, max):
  {==}

def Laws.thread_body_peeks(mbox, uid, uidv, max):
  {==}

def Laws.awaiting_sent_writes_nothing(sent, since):
  {==}

def Laws.reread_flags_writes_nothing(mbox, uids):
  {==}

def Laws.classify_writes_nothing(mbox, uids, body, max):
  match body:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.checked_headers_pin_identity(mbox, uids, uidv):
  {==}

def Laws.checked_classify_pin_identity(mbox, uids, body, max, uidv):
  {==}

def Laws.checked_reads_without_identity_unchanged(mbox, uids, body, max):
  ({==}, {==})

def Laws.checked_read_expectation(uidv):
  {==}

def Laws.checked_read_session_order(mbox, rest, ids):
  {==}

def expect_preserves_writes(v: Maybe<&2, U32>, -rest: List<&2, I.Cmd>)
  -> {I.any_writes(List.append(&2, I.Cmd, Ops.read_expect(v), rest)) ==
      I.any_writes(rest) : Bool}:
  match v:
    case None{}:
      {==}
    case Some{n}:
      {==}

def Laws.checked_read_preserves_writes(cs, ids):
  match cs:
    case Nil{}:
      {==}
    case I.CCapability{} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CGetQuotaRoot{m} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CList{} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CListRoles{} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CStatus{name, modseq} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CListStatus{modseq} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CLsub{} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExamine{f} <> t:
      Equal.trans(Bool,
        I.any_writes(List.append(&2, I.Cmd, Ops.read_expect(Ops.read_identity(ids, f)),
          Ops.plan_read_checked(t, ids))),
        I.any_writes(Ops.plan_read_checked(t, ids)), I.any_writes(t),
        expect_preserves_writes(Ops.read_identity(ids, f), Ops.plan_read_checked(t, ids)),
        Laws.checked_read_preserves_writes(t, ids))
    case I.CSelect{f} <> t:
      {==}
    case I.CSelectCondstore{f} <> t:
      {==}
    case I.CSearch{keys} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CSearchUidSet{keys} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CFetch{uids, items} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CStore{uids, add, flag} <> t:
      {==}
    case I.CStoreConditional{uids, modseq, add, flags} <> t:
      {==}
    case I.CCopy{uids, dst} <> t:
      {==}
    case I.CMove{uids, dst} <> t:
      {==}
    case I.CExpunge{uids} <> t:
      {==}
    case I.CCreate{f} <> t:
      {==}
    case I.CRename{a, b} <> t:
      {==}
    case I.CSubscribe{f} <> t:
      {==}
    case I.CUnsubscribe{f} <> t:
      {==}
    case I.CAppend{f, flags, msg} <> t:
      {==}
    case I.CExpect{text} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExpectWord{word} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExpectCapabilities{required} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CEnableQresync{} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExamineQresync{m, v, q, us} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExamineCondstore{m} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CFetchChanged{us, q} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExpectEnabledQresync{} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExpectModseqMailbox{v} <> t:
      Laws.checked_read_preserves_writes(t, ids)
    case I.CExpectPermanentFlag{_} <> t:
      Laws.checked_read_preserves_writes(t, ids)

def Laws.checked_read_without_identities_unchanged(cs):
  match cs:
    case Nil{}:
      {==}
    case I.CCapability{} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CCapability{} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CGetQuotaRoot{m} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CGetQuotaRoot{m} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CList{} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CList{} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CListRoles{} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CListRoles{} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CStatus{name, modseq} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CStatus{name, modseq} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CListStatus{modseq} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CListStatus{modseq} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CLsub{} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CLsub{} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExamine{f} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExamine{f} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CSelect{f} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CSelect{f} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CSelectCondstore{f} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CSelectCondstore{f} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CSearch{keys} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CSearch{keys} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CSearchUidSet{keys} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CSearchUidSet{keys} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CFetch{uids, items} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CFetch{uids, items} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CStore{uids, add, flag} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CStore{uids, add, flag} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CStoreConditional{uids, modseq, add, flags} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CStoreConditional{uids, modseq, add, flags} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CCopy{uids, dst} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CCopy{uids, dst} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CMove{uids, dst} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CMove{uids, dst} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpunge{uids} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpunge{uids} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CCreate{f} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CCreate{f} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CRename{a, b} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CRename{a, b} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CSubscribe{f} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CSubscribe{f} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CUnsubscribe{f} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CUnsubscribe{f} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CAppend{f, flags, msg} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CAppend{f, flags, msg} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpect{text} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpect{text} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpectWord{word} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpectWord{word} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpectCapabilities{required} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpectCapabilities{required} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CEnableQresync{} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CEnableQresync{} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExamineQresync{m, v, q, us} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExamineQresync{m, v, q, us} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExamineCondstore{m} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExamineCondstore{m} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CFetchChanged{us, q} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CFetchChanged{us, q} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpectEnabledQresync{} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpectEnabledQresync{} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpectModseqMailbox{v} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpectModseqMailbox{v} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))
    case I.CExpectPermanentFlag{keyword} <> t:
      Equal.cong(List<&2, I.Cmd>, List<&2, I.Cmd>, x => I.CExpectPermanentFlag{keyword} <> x,
        Ops.plan_read_checked(t, []), t, Laws.checked_read_without_identities_unchanged(t))

def Laws.checked_headers_write_nothing(mbox, uids, uidv):
  match uidv:
    case None{}:
      {==}
    case Some{v}:
      {==}

def Laws.checked_classify_writes_nothing(mbox, uids, body, max, uidv):
  match uidv:
    case None{}:
      Laws.classify_writes_nothing(mbox, uids, body, max)
    case Some{v}:
      {==}

# Read rendering
# --------------

def Laws.examine_renders_examine(mbox):
  {==}

def Laws.search_script_examines(mbox, keys):
  {==}

def Laws.get_script_examines(mbox, uid, max):
  {==}

# each fetch item renders to a fixed prefix
def Laws.fetch_items_never_set_seen(item):
  match item:
    case I.IUid{}:
      {==}
    case I.IFlags{}:
      {==}
    case I.IDate{}:
      {==}
    case I.ISize{}:
      {==}
    case I.IHeaders{}:
      {==}
    case I.IAllHeaders{}:
      {==}
    case I.ISenderHeaders{}:
      {==}
    case I.IPreviewHeaders{}:
      {==}
    case I.IPreviewSenderHeaders{}:
      {==}
    case I.IPreviewText{}:
      {==}
    case I.IContactHeaders{}:
      {==}
    case I.IStructure{}:
      {==}
    case I.IFull{max}:
      {==}
    case I.IPart{section, max}:
      {==}

def Laws.search_headers_render_exactly():
  {==}

def Laws.search_sender_headers_render_exactly():
  {==}

def Laws.sender_headers_off_preserves_plan(cs):
  {==}

def sender_auth_mismatch.if(nonempty: Bool, +same: Bool, +report: Sender.Auth,
  denied: {same == False{} : Bool})
  -> {Sender.gate.if(nonempty && same, report) == Sender.unverified() : Sender.Auth}:
  match nonempty:
    case True{}:
      Equal.cong(Bool, Sender.Auth, trusted => Sender.gate.if(trusted, report),
        same, False{}, denied)
    case False{}:
      {==}

def Laws.sender_auth_requires_configured_service(configured, claimed, report, denied):
  +id = configured
  sender_auth_mismatch.if(Bool.not(String.is_empty(id)), String.eq(id, claimed), report, denied)

def Laws.sender_auth_without_config_is_unverified(claimed, report):
  {==}

def Laws.sender_auth_headers_without_config_are_unverified(hs):
  {==}

def Laws.brief_preview_items_render_exactly():
  {==}

def Laws.brief_preview_sender_items_render_exactly():
  {==}

def Laws.full_fetch_renders_exactly(max):
  {==}

def Laws.search_answered_renders_exactly():
  {==}

def Laws.search_unanswered_renders_exactly():
  {==}

def Laws.search_draft_renders_exactly():
  {==}

def Laws.search_undraft_renders_exactly():
  {==}

def Laws.search_keyword_renders_exactly(word):
  {==}

def Laws.search_unkeyword_renders_exactly(word):
  {==}

# Marking and flagging
# --------------------

# A flag law with a colour goes through a .put lemma that matches the
# colour's bits, I.colour_bits(c), as a parameter: plan_flag_bits builds
# one store from each bit.

def tag_changes_exactly.if(valid: Bool, -mbox: String, -uids: List<&2, U32>,
  -add: Bool, -uidv: U32, -keyword: String) ->
  {Ops.plan_tag.if(valid, mbox, uids, add, uidv, keyword) ==
    Bool.pick(List<&2, I.Cmd>, valid,
      [I.CSelect{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CExpectPermanentFlag{keyword},
        I.CSearch{[I.KUids{uids}]}, I.CStore{uids, add, I.FKeyword{keyword}},
        I.CFetch{uids, [I.IUid{}, I.IFlags{}]}], []) : List<&2, I.Cmd>}:
  match valid:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.tag_changes_exactly(mbox, uids, add, uidv, keyword):
  +name = keyword
  tag_changes_exactly.if(Ops.tag_keyword(name), mbox, uids, add, uidv, name)

def tag_never_deletes.if(valid: Bool, -mbox: String, -uids: List<&2, U32>,
  add: Bool, -uidv: U32, -keyword: String) ->
  {Bool.or(I.any_marks_deleted(Ops.plan_tag.if(valid, mbox, uids, add, uidv, keyword)),
    I.any_expunges(Ops.plan_tag.if(valid, mbox, uids, add, uidv, keyword))) == False{} : Bool}:
  match valid add:
    case True{} True{}:
      {==}
    case True{} False{}:
      {==}
    case False{} _:
      {==}

def Laws.tag_never_deletes(mbox, uids, add, uidv, keyword):
  +name = keyword
  tag_never_deletes.if(Ops.tag_keyword(name), mbox, uids, add, uidv, name)

def Laws.mark_never_deletes(mbox, uids, seen, uidv):
  match seen:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.mark_changes_only_seen(mbox, uids, seen, uidv):
  {==}

def flag_never_deletes.put(
  -mbox: String, -uids: List<&2, U32>, bits: I.Bits, -uidv: U32)
  -> {Bool.or(
       I.any_marks_deleted(Ops.plan_flag_bits(mbox, uids, bits, uidv)),
       I.any_expunges(Ops.plan_flag_bits(mbox, uids, bits, uidv))) == False{} : Bool}:
  match bits:
    case I.Bits{b0, b1, b2}:
      {==}

def Laws.flag_never_deletes(mbox, uids, colour, uidv):
  match colour:
    case None{}:
      ({==}, {==})
    case Some{c}:
      (flag_never_deletes.put(mbox, uids, I.colour_bits(c), uidv), {==})

def flag_changes_only_flag_and_colour.put(
  -mbox: String, -uids: List<&2, U32>, bits: I.Bits, -uidv: U32)
  -> {Ops.only_flag_stores(Ops.mail_changes(Ops.plan_flag_bits(mbox, uids, bits, uidv))) ==
       True{} : Bool}:
  match bits:
    case I.Bits{b0, b1, b2}:
      {==}

def Laws.flag_changes_only_flag_and_colour(mbox, uids, colour, uidv):
  match colour:
    case None{}:
      ({==}, {==})
    case Some{c}:
      (flag_changes_only_flag_and_colour.put(mbox, uids, I.colour_bits(c), uidv), {==})

# e names the bits: rewrite them to that literal, then compute
def flag_changes_exactly.put(
  -mbox: String, -uids: List<&2, U32>, bits: I.Bits,
  -b0: Bool, -b1: Bool, -b2: Bool, -uidv: U32,
  e: {bits == I.Bits{b0, b1, b2} : I.Bits})
  -> {Ops.mail_changes(Ops.plan_flag_bits(mbox, uids, bits, uidv)) == [
       I.CStore{uids, True{}, I.FFlagged{}},
       I.CStore{uids, b0, I.FColourBit0{}},
       I.CStore{uids, b1, I.FColourBit1{}},
       I.CStore{uids, b2, I.FColourBit2{}}
     ] : List<&2, I.Cmd>}:
  %Equal.sym(I.Bits, bits, I.Bits{b0, b1, b2}, e) :
    {Ops.mail_changes(Ops.plan_flag_bits(mbox, uids, _, uidv)) == [
      I.CStore{uids, True{}, I.FFlagged{}},
      I.CStore{uids, b0, I.FColourBit0{}},
      I.CStore{uids, b1, I.FColourBit1{}},
      I.CStore{uids, b2, I.FColourBit2{}}
    ] : List<&2, I.Cmd>}
  {==}

def Laws.flag_changes_exactly(mbox, uids, colour, b0, b1, b2, uidv):
  ({==},
   e => flag_changes_exactly.put(mbox, uids, I.colour_bits(colour), b0, b1, b2, uidv, e))

def Laws.unflag_clears_flag_and_colour(mbox, uids, uidv):
  {==}

# Moving, trashing and deleting
# -----------------------------

# A move or trash plan branches on MOVE, then on UIDPLUS: the proofs match
# both. A delete plan branches on whether the confirmation matches, so each
# of its laws goes through a .if lemma that takes that verdict.

def Laws.move_never_loses_mail(mbox, uids, dest, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def Laws.trash_never_loses_mail(mbox, uids, trash, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def Laws.move_first_session_never_expunges(mbox, uids, dest, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def Laws.trash_first_session_never_expunges(mbox, uids, trash, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def delete_expunges_only_marked.if(
  confirm: Bool, -mbox: String, -uids: List<&2, U32>, uidplus: Bool, -uidv: U32)
  -> {Ops.expunged(Ops.plan_delete.if(confirm, mbox, uids, uidplus, uidv)) ==
       Ops.marked_deleted(Ops.plan_delete.if(confirm, mbox, uids, uidplus, uidv))
       : Maybe<&2, List<&2, U32>>}:
  match confirm:
    case True{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}
    case False{}:
      {==}

def Laws.delete_expunges_only_marked(mbox, uids, confirm, uidplus, uidv):
  delete_expunges_only_marked.if(
    String.eq(confirm, Ops.confirm_word()), mbox, uids, uidplus, uidv)

def Laws.move_cleanup_without_receipt(mbox, uidv):
  {==}

def Laws.move_cleanup_receipt_only(mbox, uidv, dest_uidv, sources, targets):
  {==}

def Laws.delete_expunges_given_uids(mbox, uids, uidv):
  {==}

def Laws.move_changes_exactly(mbox, uids, dest, uidplus, uidv):
  {==}

def Laws.copy_move_changes_exactly(mbox, uids, dest, uidv):
  {==}

def Laws.trash_changes_exactly(mbox, uids, trash, uidplus, uidv):
  {==}

def Laws.copy_trash_changes_exactly(mbox, uids, trash, uidv):
  {==}

def Laws.delete_changes_exactly(mbox, uids, uidv):
  {==}

def Laws.expunge_renders_uid_expunge(uids):
  {==}

# the premise `wrong` rewrites the confirmation's verdict to False{}
def Laws.delete_needs_confirmation(mbox, uids, confirm, wrong, uidplus, uidv):
  %Equal.sym(Bool, String.eq(confirm, Ops.confirm_word()), False{}, wrong) :
    {Ops.plan_delete.if(_, mbox, uids, uidplus, uidv) == [] : List<&2, I.Cmd>}
  {==}

def delete_checks_uidplus.if(
  confirm: Bool, -mbox: String, -uids: List<&2, U32>, uidplus: Bool, -uidv: U32)
  -> {Ops.checks_uidplus_or_empty(Ops.plan_delete.if(confirm, mbox, uids, uidplus, uidv)) ==
       True{} : Bool}:
  match confirm:
    case True{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}
    case False{}:
      {==}

def Laws.delete_checks_uidplus(mbox, uids, confirm, uidplus, uidv):
  delete_checks_uidplus.if(
    String.eq(confirm, Ops.confirm_word()), mbox, uids, uidplus, uidv)

def gmail_deletes_only_in_trash_or_junk.if(
  confirm: Bool, -mbox: String, -uids: List<&2, U32>, -uidv: U32)
  -> {Ops.plan_delete.if(confirm, mbox, uids, False{}, uidv) == [] : List<&2, I.Cmd>}:
  match confirm:
    case True{}:
      {==}
    case False{}:
      {==}

# the premises rewrite the Gmail capability to True{} and the attribute
# check to False{}, so the plan's uidplus computes to False{}
def Laws.gmail_deletes_only_in_trash_or_junk(mbox, uids, confirm, caps, gmail, attrs, unmarked,
  uidv):
  %Equal.sym(Bool, I.has_cap(caps, "X-GM-EXT-1"), True{}, gmail) :
    {Ops.plan_delete(mbox, uids, confirm,
      Bool.not(_ && Bool.not(I.has_attr(attrs, "\\Trash") || I.has_attr(attrs, "\\Junk"))) &&
        I.has_cap(caps, "UIDPLUS"), uidv) == [] : List<&2, I.Cmd>}
  %Equal.sym(Bool, I.has_attr(attrs, "\\Trash") || I.has_attr(attrs, "\\Junk"), False{},
    unmarked) :
    {Ops.plan_delete(mbox, uids, confirm,
      Bool.not(True{} && Bool.not(_)) && I.has_cap(caps, "UIDPLUS"), uidv) == [] :
        List<&2, I.Cmd>}
  gmail_deletes_only_in_trash_or_junk.if(String.eq(confirm, Ops.confirm_word()), mbox, uids, uidv)

def maybe_motive(m: Maybe<&2, String>) -> Type:
  match m:
    case Some{x}:
      Unit
    case None{}:
      Empty

def some_is_not_none(-name: String, e: {Some{name} == None{} : Maybe<&2, String>}) -> Empty:
  %e : maybe_motive(_)
  Unit{}

def unlisted_attrs.if(
  sel: Bool,
  -name: String,
  -attrs: List<&2, String>,
  none: {Bool.pick(Maybe<&2, String>, sel, Some{name}, None{}) == None{} : Maybe<&2, String>}
) -> {Bool.pick(List<&2, String>, sel, attrs, []) == [] : List<&2, String>}:
  match sel:
    case True{}:
      Empty.absurd({attrs == [] : List<&2, String>}, some_is_not_none(name, none))
    case False{}:
      {==}

# Where unique_folder finds no folder, unique_attrs finds no attributes.
def unlisted_attrs(
  fs: List<&2, I.Folder>,
  none: {Policy.unique_folder(fs) == None{} : Maybe<&2, String>}
) -> {Policy.unique_attrs(fs) == [] : List<&2, String>}:
  match fs:
    case Nil{}:
      {==}
    case I.Folder{n, d, attrs} <> Nil{}:
      unlisted_attrs.if(Policy.selectable(attrs), n, attrs, none)
    case h <> j <> rest:
      {==}

# With no attributes the folder is unmarked, so the law above applies.
def Laws.gmail_deletes_need_one_listed_folder(mbox, uids, confirm, caps, gmail, fs, unlisted,
  uidv):
  +m = mbox
  %Equal.sym(List<&2, String>, Policy.named_attrs(fs, m), [],
    unlisted_attrs(Policy.override_candidates(fs, m), unlisted)) :
    {Ops.plan_delete(m, uids, confirm, Ops.delete_uidplus(Ops.expunge_keeps(caps, _), caps),
      uidv) == [] : List<&2, I.Cmd>}
  Laws.gmail_deletes_only_in_trash_or_junk(m, uids, confirm, caps, gmail, [], {==}, uidv)

def Laws.copy_move_checks_uidplus(mbox, uids, dest, uidv):
  {==}

# Exact command rendering
# -----------------------

def Laws.uid_set_is_comma_joined(uids):
  match uids:
    case Nil{}:
      {==}
    case u <> Nil{}:
      {==}
    case u <> v <> t:
      %Laws.uid_set_is_comma_joined(v <> t) :
        {U32.show(u) ++ "," ++ I.uid_set(v <> t) == U32.show(u) ++ "," ++ _ : String}
      {==}

def Laws.select_renders_callers_folder(mbox):
  {==}

def Laws.copy_renders_exactly(uids, dest):
  {==}

def Laws.move_renders_exactly(uids, dest):
  {==}

def Laws.fetch_renders_exactly(uids, items):
  {==}

def Laws.search_renders_uid_search(keys):
  {==}

def Laws.guard_search_renders_exact_uids(uids):
  {==}

def Laws.store_renders_exactly(uids):
  ({==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==}, {==})

def Laws.conditional_store_renders_exactly(uids, modseq, flags):
  ({==}, {==})

def Laws.conditional_stores_only(stores, uids, modseq, add, flags):
  ({==}, {==})

def Laws.conditional_flags_plan(folder, uids, uidv, modseq, stores, keyword):
  match keyword:
    case None{}:
      {==}
    case Some{_}:
      {==}

def Laws.conditional_keyword_guard(keyword):
  ({==}, {==})

def Laws.tag_store_renders_exactly(uids, add, keyword):
  match add:
    case True{}:
      {==}
    case False{}:
      {==}

# UIDVALIDITY pinning
# -------------------

def Laws.mark_is_pinned(mbox, uids, seen, uidv):
  {==}

def Laws.flag_is_pinned(mbox, uids, colour, uidv):
  match colour:
    case None{}:
      ({==}, {==})
    case Some{c}:
      ({==}, {==})

def Laws.move_is_pinned(mbox, uids, dest, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def Laws.trash_is_pinned(mbox, uids, trash, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def delete_is_pinned.if(
  confirm: Bool, -mbox: String, -uids: List<&2, U32>, uidplus: Bool, -uidv: U32)
  -> {Ops.pinned_or_empty(Ops.plan_delete.if(confirm, mbox, uids, uidplus, uidv)) ==
       True{} : Bool}:
  match confirm:
    case True{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}
    case False{}:
      {==}

def Laws.delete_is_pinned(mbox, uids, confirm, uidplus, uidv):
  delete_is_pinned.if(
    String.eq(confirm, Ops.confirm_word()), mbox, uids, uidplus, uidv)

def Laws.mark_pins_callers_uidvalidity(mbox, uids, seen, uidv):
  {==}

def Laws.flag_pins_callers_uidvalidity(mbox, uids, colour, uidv):
  match colour:
    case None{}:
      ({==}, {==})
    case Some{c}:
      ({==}, {==})

def Laws.move_pins_callers_uidvalidity(mbox, uids, dest, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def Laws.trash_pins_callers_uidvalidity(mbox, uids, trash, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

def delete_pins_callers_uidvalidity.if(
  confirm: Bool, -mbox: String, -uids: List<&2, U32>, uidplus: Bool, -uidv: U32)
  -> {Ops.pin_line_or(
         Ops.plan_delete.if(confirm, mbox, uids, uidplus, uidv), I.uidv_line(uidv)) ==
       I.uidv_line(uidv) : String}:
  match confirm:
    case True{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}
    case False{}:
      {==}

def Laws.delete_pins_callers_uidvalidity(mbox, uids, confirm, uidplus, uidv):
  delete_pins_callers_uidvalidity.if(
    String.eq(confirm, Ops.confirm_word()), mbox, uids, uidplus, uidv)

def Laws.mark_opens_callers_folder(mbox, uids, seen, uidv):
  {==}

def flag_opens_callers_folder.put(
  -mbox: String, -uids: List<&2, U32>, bits: I.Bits,
  -b0: Bool, -b1: Bool, -b2: Bool, -uidv: U32,
  e: {bits == I.Bits{b0, b1, b2} : I.Bits})
  -> {Ops.plan_flag_bits(mbox, uids, bits, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, True{}, I.FFlagged{}},
      I.CStore{uids, b0, I.FColourBit0{}},
      I.CStore{uids, b1, I.FColourBit1{}},
      I.CStore{uids, b2, I.FColourBit2{}},
      I.CFetch{uids, [I.IUid{}, I.IFlags{}]}
    ] : List<&2, I.Cmd>}:
  %Equal.sym(I.Bits, bits, I.Bits{b0, b1, b2}, e) :
    {Ops.plan_flag_bits(mbox, uids, _, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, True{}, I.FFlagged{}},
      I.CStore{uids, b0, I.FColourBit0{}},
      I.CStore{uids, b1, I.FColourBit1{}},
      I.CStore{uids, b2, I.FColourBit2{}},
      I.CFetch{uids, [I.IUid{}, I.IFlags{}]}
    ] : List<&2, I.Cmd>}
  {==}

def Laws.flag_opens_callers_folder(mbox, uids, colour, b0, b1, b2, uidv):
  ({==},
   e => flag_opens_callers_folder.put(mbox, uids, I.colour_bits(colour), b0, b1, b2, uidv, e))

def Laws.unflag_opens_callers_folder(mbox, uids, uidv):
  {==}

def Laws.move_opens_callers_folder(mbox, uids, dest, uidplus, uidv):
  ({==}, {==}, {==})

def Laws.trash_opens_callers_folder(mbox, uids, trash, uidplus, uidv):
  ({==}, {==}, {==})

def Laws.label_opens_callers_folder(mbox, uids, label, uidplus, uidv):
  ({==}, {==}, {==})

def Laws.delete_opens_callers_folder(mbox, uids, uidv):
  ({==}, {==})

# Keep shared-guard diagnostics before the reply-specific exact-plan proofs.
def Laws.answered_plan_exact(folder, uid, uidv):
  {==}

def Laws.answered_changes_only_original(folder, uid, uidv):
  {==}

# Drafts
# ------

def Laws.draft_never_removes(drafts, msg):
  {==}

# Sending
# -------

# outbound branches on S.all_allowed, which walks the recipients: a lemma
# shows by induction over the recipients before the unlisted one that it is
# False there (and True for every recipient without an allowlist), and the
# law rewrites the verdict to that.

def and_false(b: Bool) -> {Bool.and(b, False{}) == False{} : Bool}:
  match b:
    case True{}:
      {==}
    case False{}:
      {==}

def all_allowed_refuses(
  +allow: List<&2, String>, before: List<&2, String>, -rcpt: String,
  -after: List<&2, String>, unlisted: {S.allowed(allow, rcpt) == False{} : Bool})
  -> {S.all_allowed(allow, List.append(&2, String, before, Con{rcpt, after})) ==
       False{} : Bool}:
  match before:
    case Nil{}:
      %Equal.sym(Bool, S.allowed(allow, rcpt), False{}, unlisted) :
        {Bool.and(_, S.all_allowed(allow, after)) == False{} : Bool}
      {==}
    case b <> bs:
      %Equal.sym(Bool,
        S.all_allowed(allow, List.append(&2, String, bs, Con{rcpt, after})), False{},
        all_allowed_refuses(allow, bs, rcpt, after, unlisted)) :
        {Bool.and(S.allowed(allow, b), _) == False{} : Bool}
      and_false(S.allowed(allow, b))

def all_allowed_without_allowlist(rcpts: List<&2, String>)
  -> {S.all_allowed([], rcpts) == True{} : Bool}:
  match rcpts:
    case Nil{}:
      {==}
    case rcpt <> rest:
      %Equal.sym(Bool, S.all_allowed([], rest), True{}, all_allowed_without_allowlist(rest)) :
        {_ == True{} : Bool}
      {==}

def Laws.allowlist_refuses_unlisted(allow, before, rcpt, after, from, msg, unlisted):
  +a = allow
  +bs = before
  +r = rcpt
  +rs = after
  %Equal.sym(Bool, S.all_allowed(a, List.append(&2, String, bs, Con{r, rs})), False{},
    all_allowed_refuses(a, bs, r, rs, unlisted)) :
    {S.outbound.if(_, List.append(&2, String, bs, Con{r, rs}), from, msg) ==
      None{} : Maybe<&2, String>}
  {==}

def Laws.no_allowlist_is_unchanged(rcpts, from, msg):
  +rs = rcpts
  %Equal.sym(Bool, S.all_allowed([], rs), True{}, all_allowed_without_allowlist(rs)) :
    {S.outbound.if(_, rs, from, msg) == Some{S.envelope(from, rs, msg)}
      : Maybe<&2, String>}
  {==}

def Laws.sent_copy_only_appends(sent, msg):
  ({==}, {==})

# Folders
# -------

# A rename plan's subscriptions run over the moved folders, so its laws
# rest on lemmas about subscribe_moved and unsubscribe_old, each by
# induction over that list: they change only folders, change no mail and
# expunge nothing. A law proof that hands `moved` to two lemmas binds a
# reusable copy, `+m = moved`, since the law's own parameter is affine.

def unsubscribe_old_changes_only_folders(moved: List<&2, String>)
  -> {Ops.unsubscribe_old(moved) == Ops.mailbox_changes(Ops.unsubscribe_old(moved))
       : List<&2, I.Cmd>}:
  match moved:
    case Nil{}:
      {==}
    case name <> t:
      %unsubscribe_old_changes_only_folders(t) :
        {Con{I.CUnsubscribe{name}, Ops.unsubscribe_old(t)} ==
          Con{I.CUnsubscribe{name}, _} : List<&2, I.Cmd>}
      {==}

def subscribe_moved_changes_only_folders(
  -from: String, -to: String, moved: List<&2, String>, -rest: List<&2, I.Cmd>)
  -> {Ops.subscribe_moved(from, to, moved, Ops.mailbox_changes(rest)) ==
       Ops.mailbox_changes(Ops.subscribe_moved(from, to, moved, rest)) : List<&2, I.Cmd>}:
  match moved:
    case Nil{}:
      {==}
    case name <> t:
      %subscribe_moved_changes_only_folders(from, to, t, rest) :
        {Con{I.CSubscribe{Ops.renamed_to(from, to, name)},
            Ops.subscribe_moved(from, to, t, Ops.mailbox_changes(rest))} ==
          Con{I.CSubscribe{Ops.renamed_to(from, to, name)}, _} : List<&2, I.Cmd>}
      {==}

def unsubscribe_old_changes_no_mail(moved: List<&2, String>)
  -> {Ops.mail_changes(Ops.unsubscribe_old(moved)) == [] : List<&2, I.Cmd>}:
  match moved:
    case Nil{}:
      {==}
    case name <> t:
      %unsubscribe_old_changes_no_mail(t) :
        {Ops.mail_changes(Ops.unsubscribe_old(t)) == _ : List<&2, I.Cmd>}
      {==}

def subscribe_moved_changes_no_mail(
  -from: String, -to: String, moved: List<&2, String>, -rest: List<&2, I.Cmd>)
  -> {Ops.mail_changes(Ops.subscribe_moved(from, to, moved, rest)) ==
       Ops.mail_changes(rest) : List<&2, I.Cmd>}:
  match moved:
    case Nil{}:
      {==}
    case name <> t:
      %subscribe_moved_changes_no_mail(from, to, t, rest) :
        {Ops.mail_changes(Ops.subscribe_moved(from, to, t, rest)) == _ : List<&2, I.Cmd>}
      {==}

def unsubscribe_old_expunges_nothing(moved: List<&2, String>)
  -> {I.any_expunges(Ops.unsubscribe_old(moved)) == False{} : Bool}:
  match moved:
    case Nil{}:
      {==}
    case name <> t:
      %unsubscribe_old_expunges_nothing(t) :
        {I.any_expunges(Ops.unsubscribe_old(t)) == _ : Bool}
      {==}

def subscribe_moved_expunges_nothing(
  -from: String, -to: String, moved: List<&2, String>, -rest: List<&2, I.Cmd>)
  -> {I.any_expunges(Ops.subscribe_moved(from, to, moved, rest)) ==
       I.any_expunges(rest) : Bool}:
  match moved:
    case Nil{}:
      {==}
    case name <> t:
      %subscribe_moved_expunges_nothing(from, to, t, rest) :
        {I.any_expunges(Ops.subscribe_moved(from, to, t, rest)) == _ : Bool}
      {==}

def Laws.create_changes_exactly(mbox):
  {==}

def Laws.create_changes_no_mail(mbox):
  {==}

# the subscriptions are folder changes: rewrite mailbox_changes away from
# subscribe_moved, then from unsubscribe_old
def Laws.rename_changes_exactly(from, to, moved):
  +m = moved
  %subscribe_moved_changes_only_folders(from, to, m, Ops.unsubscribe_old(m)) :
    {Con{I.CRename{from, to}, _} ==
      Con{I.CRename{from, to}, Ops.subscribe_moved(from, to, m, Ops.unsubscribe_old(m))}
      : List<&2, I.Cmd>}
  %unsubscribe_old_changes_only_folders(m) :
    {Con{I.CRename{from, to}, Ops.subscribe_moved(from, to, m, _)} ==
      Con{I.CRename{from, to}, Ops.subscribe_moved(from, to, m, Ops.unsubscribe_old(m))}
      : List<&2, I.Cmd>}
  {==}

def Laws.rename_subscribes_each_moved_folder(from, to, name, moved, rest):
  {==}

def Laws.rename_unsubscribes_each_moved_folder(name, moved):
  {==}

def Laws.rename_subscribes_before_unsubscribing(from, to, moved):
  {==}

# no mail through the subscriptions, then none through the unsubscriptions
def Laws.rename_changes_no_mail(from, to, moved):
  +m = moved
  Equal.trans(List<&2, I.Cmd>,
    Ops.mail_changes(Ops.subscribe_moved(from, to, m, Ops.unsubscribe_old(m))),
    Ops.mail_changes(Ops.unsubscribe_old(m)),
    [],
    subscribe_moved_changes_no_mail(from, to, m, Ops.unsubscribe_old(m)),
    unsubscribe_old_changes_no_mail(m))

# CREATE expunges nothing by computation; a rename's expunges are its
# subscriptions', then its unsubscriptions'
def Laws.folder_plans_destroy_nothing(mbox, from, to, moved):
  +m = moved
  Equal.trans(Bool,
    I.any_expunges(Ops.subscribe_moved(from, to, m, Ops.unsubscribe_old(m))),
    I.any_expunges(Ops.unsubscribe_old(m)),
    False{},
    subscribe_moved_expunges_nothing(from, to, m, Ops.unsubscribe_old(m)),
    unsubscribe_old_expunges_nothing(m))

# Labels
# ------

def Laws.label_is_move(mbox, uids, label, move, uidplus, uidv):
  {==}

def Laws.label_creates_no_folder(mbox, uids, label, move, uidplus, uidv):
  match move:
    case True{}:
      {==}
    case False{}:
      match uidplus:
        case True{}:
          {==}
        case False{}:
          {==}

# Triage
# ------

# A triage plan is the move plans of its moves, or none when the plan's
# own check of the moves fails: each law goes through a .if lemma that
# takes that check's verdict, `ok`, and (where the law needs what the check
# found) `e`, the verdict's equation. The laws state their promises on their
# own, so a lemma derives each from the check, part by part. The move plans
# are a list over the moves, so the lemmas about them go by induction over
# it, using a fact about one plan_move at each step. A failed premise
# True == False is refuted through a motive that sends True to Unit and
# False to Empty.

def bool_motive(b: Bool) -> Type:
  match b:
    case True{}:
      Unit
    case False{}:
      Empty

def true_is_not_false(e: {True{} == False{} : Bool}) -> Empty:
  %e : bool_motive(_)
  Unit{}

def tag_namespace_goal(+keyword: String) -> Type:
  {(String.starts_with(String.to_lower(keyword), "$mailbend_") &&
    Bool.not(String.is_empty(String.drop(keyword, 10n))) &&
    I.atom_word(keyword) && Bool.not(String.starts_with(keyword, "\\"))) == True{} : Bool}

def tag_keyword_namespace.if(within_limit: Bool, -keyword: String,
  accepted: {Ops.tag_keyword.if(within_limit, keyword) == True{} : Bool}) -> tag_namespace_goal(keyword):
  match within_limit:
    case True{}:
      accepted
    case False{}:
      Empty.absurd(tag_namespace_goal(keyword), true_is_not_false(Equal.sym(Bool, False{}, True{}, accepted)))

def Laws.tag_keyword_namespace(keyword, accepted):
  +name = keyword
  tag_keyword_namespace.if(String.is_empty(String.drop(name, 64n)), name, accepted)

def and_left(a: Bool, -b: Bool, e: {Bool.and(a, b) == True{} : Bool}) -> {a == True{} : Bool}:
  match a:
    case True{}:
      {==}
    case False{}:
      Empty.absurd({False{} == True{} : Bool},
        true_is_not_false(Equal.sym(Bool, False{}, True{}, e)))

def and_right(a: Bool, -b: Bool, e: {Bool.and(a, b) == True{} : Bool}) -> {b == True{} : Bool}:
  match a:
    case True{}:
      e
    case False{}:
      Empty.absurd({b == True{} : Bool}, true_is_not_false(Equal.sym(Bool, False{}, True{}, e)))

def or_false_left(a: Bool, -b: Bool, e: {Bool.or(a, b) == False{} : Bool}) -> {a == False{} : Bool}:
  match a:
    case True{}:
      Empty.absurd({True{} == False{} : Bool}, true_is_not_false(e))
    case False{}:
      {==}

def or_false_right(a: Bool, -b: Bool, e: {Bool.or(a, b) == False{} : Bool})
  -> {b == False{} : Bool}:
  match a:
    case True{}:
      Empty.absurd({b == False{} : Bool}, true_is_not_false(e))
    case False{}:
      e

def not_true(b: Bool, e: {Bool.not(b) == True{} : Bool}) -> {b == False{} : Bool}:
  match b:
    case True{}:
      Empty.absurd({True{} == False{} : Bool},
        true_is_not_false(Equal.sym(Bool, False{}, True{}, e)))
    case False{}:
      {==}

# The guard's verdict on the moves.
def triage_ok(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  +ms: List<&2, Ops.FolderUids>
) -> Bool:
  Ops.dests_ok(mbox, cats, reserved, ms) && Bool.not(Ops.repeats(Ops.uids_per_move(ms)))

# The folders the moves go into, in order.
def move_dests(ms: List<&2, Ops.FolderUids>) -> List<&2, String>:
  match ms:
    case Nil{}:
      []
    case Ops.FolderUids{dest, uids} <> t:
      dest <> move_dests(t)

# With MOVE, or by copy with UIDPLUS, the plans move or copy into the
# moves' folders, in order; with neither there are no plans to do so.
def dests_by_move(-mbox: String, ms: List<&2, Ops.FolderUids>, -uidplus: Bool, -uidv: U32)
  -> {Ops.plans_dests(Ops.move_plans(mbox, ms, True{}, uidplus, uidv)) == move_dests(ms)
       : List<&2, String>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      %dests_by_move(mbox, t, uidplus, uidv) :
        {Con{dest, Ops.plans_dests(Ops.move_plans(mbox, t, True{}, uidplus, uidv))} ==
          Con{dest, _} : List<&2, String>}
      {==}

def dests_by_copy(-mbox: String, ms: List<&2, Ops.FolderUids>, -uidv: U32)
  -> {Ops.plans_dests(Ops.move_plans(mbox, ms, False{}, True{}, uidv)) == move_dests(ms)
       : List<&2, String>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      %dests_by_copy(mbox, t, uidv) :
        {Con{dest, Ops.plans_dests(Ops.move_plans(mbox, t, False{}, True{}, uidv))} ==
          Con{dest, _} : List<&2, String>}
      {==}

def dests_by_none(-mbox: String, ms: List<&2, Ops.FolderUids>, -uidv: U32)
  -> {Ops.plans_dests(Ops.move_plans(mbox, ms, False{}, False{}, uidv)) == []
       : List<&2, String>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      dests_by_none(mbox, t, uidv)

# The parts of the check of one destination.
def unreserved(+reserved: List<&2, String>, +dest: String) -> Bool:
  Bool.not(Ops.named_in("INBOX" <> reserved, dest))

def offered(+cats: List<&2, String>, +dest: String) -> Bool:
  String.eq(dest, Ops.review_folder()) || List.contains(~String, ~String.eq, cats, dest)

def dest_not_source(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>, +dest: String,
  e: {Ops.triage_dest(mbox, cats, reserved, dest) == True{} : Bool})
  -> {Bool.not(I.same_name(dest, mbox)) == True{} : Bool}:
  and_left(Bool.not(I.same_name(dest, mbox)),
    Bool.and(unreserved(reserved, dest), offered(cats, dest)), e)

def dest_unreserved(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>, +dest: String,
  e: {Ops.triage_dest(mbox, cats, reserved, dest) == True{} : Bool})
  -> {unreserved(reserved, dest) == True{} : Bool}:
  and_left(unreserved(reserved, dest), offered(cats, dest),
    and_right(Bool.not(I.same_name(dest, mbox)),
      Bool.and(unreserved(reserved, dest), offered(cats, dest)), e))

def dest_offered(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>, +dest: String,
  e: {Ops.triage_dest(mbox, cats, reserved, dest) == True{} : Bool})
  -> {offered(cats, dest) == True{} : Bool}:
  and_right(unreserved(reserved, dest), offered(cats, dest),
    and_right(Bool.not(I.same_name(dest, mbox)),
      Bool.and(unreserved(reserved, dest), offered(cats, dest)), e))

# The laws compare names on their own; these tie them to the check's.
def contains_named(names: List<&2, String>, +d: String)
  -> {Ops.named_in(names, d) == List.contains(~String, ~Ops.lower_eq, names, d) : Bool}:
  {==}

def not_same_not_eq.go(+exact: Bool, a: String, b: String,
  e: {Bool.not(I.same_name.if(exact, a, b)) == True{} : Bool})
  -> {Bool.not(exact) == True{} : Bool}:
  match exact:
    case True{}:
      e
    case False{}:
      {==}

def not_same_not_eq(+a: String, +b: String, e: {Bool.not(I.same_name(a, b)) == True{} : Bool})
  -> {Bool.not(String.eq(a, b)) == True{} : Bool}:
  not_same_not_eq.go(String.eq(a, b), a, b, e)

# Each part, for every move the check passed.
def offered_moves(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  ms: List<&2, Ops.FolderUids>,
  +e: {Ops.dests_ok(mbox, cats, reserved, ms) == True{} : Bool})
  -> {Ops.all_offered(cats, move_dests(ms)) == True{} : Bool}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{+dest, uids} <> +t:
      %Equal.sym(Bool, offered(cats, dest), True{},
        dest_offered(mbox, cats, reserved, dest,
          and_left(Ops.triage_dest(mbox, cats, reserved, dest),
            Ops.dests_ok(mbox, cats, reserved, t), e))) :
        {Bool.and(_, Ops.all_offered(cats, move_dests(t))) == True{} : Bool}
      offered_moves(mbox, cats, reserved, t,
        and_right(Ops.triage_dest(mbox, cats, reserved, dest),
          Ops.dests_ok(mbox, cats, reserved, t), e))

def unreserved_moves(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  ms: List<&2, Ops.FolderUids>,
  +e: {Ops.dests_ok(mbox, cats, reserved, ms) == True{} : Bool})
  -> {Ops.none_named("INBOX" <> reserved, move_dests(ms)) == True{} : Bool}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{+dest, uids} <> +t:
      %contains_named("INBOX" <> reserved, dest) :
        {Bool.and(Bool.not(_), Ops.none_named("INBOX" <> reserved, move_dests(t))) == True{}
          : Bool}
      %Equal.sym(Bool, unreserved(reserved, dest), True{},
        dest_unreserved(mbox, cats, reserved, dest,
          and_left(Ops.triage_dest(mbox, cats, reserved, dest),
            Ops.dests_ok(mbox, cats, reserved, t), e))) :
        {Bool.and(_, Ops.none_named("INBOX" <> reserved, move_dests(t))) == True{} : Bool}
      unreserved_moves(mbox, cats, reserved, t,
        and_right(Ops.triage_dest(mbox, cats, reserved, dest),
          Ops.dests_ok(mbox, cats, reserved, t), e))

def not_source_moves(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  ms: List<&2, Ops.FolderUids>,
  +e: {Ops.dests_ok(mbox, cats, reserved, ms) == True{} : Bool})
  -> {Ops.none_same(mbox, move_dests(ms)) == True{} : Bool}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{+dest, uids} <> +t:
      %Equal.sym(Bool, Bool.not(String.eq(dest, mbox)), True{},
        not_same_not_eq(dest, mbox, dest_not_source(mbox, cats, reserved, dest,
          and_left(Ops.triage_dest(mbox, cats, reserved, dest),
            Ops.dests_ok(mbox, cats, reserved, t), e)))) :
        {Bool.and(_, Ops.none_same(mbox, move_dests(t))) == True{} : Bool}
      not_source_moves(mbox, cats, reserved, t,
        and_right(Ops.triage_dest(mbox, cats, reserved, dest),
          Ops.dests_ok(mbox, cats, reserved, t), e))

# What triage_moves_only_to_known_folders says of the folders `ds`.
def known(+mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  +ds: List<&2, String>) -> Type:
  ({Ops.all_offered(cats, ds) == True{} : Bool} &
   {Ops.none_named("INBOX" <> reserved, ds) == True{} : Bool} &
   {Ops.none_same(mbox, ds) == True{} : Bool})

def known_dests(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  +ms: List<&2, Ops.FolderUids>,
  +e: {Ops.dests_ok(mbox, cats, reserved, ms) == True{} : Bool})
  -> known(mbox, cats, reserved, move_dests(ms)):
  (offered_moves(mbox, cats, reserved, ms, e), unreserved_moves(mbox, cats, reserved, ms, e),
   not_source_moves(mbox, cats, reserved, ms, e))

def known_plans(
  +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  +ms: List<&2, Ops.FolderUids>, move: Bool, uidplus: Bool, +uidv: U32,
  e: {Ops.dests_ok(mbox, cats, reserved, ms) == True{} : Bool})
  -> known(mbox, cats, reserved, Ops.plans_dests(Ops.move_plans(mbox, ms, move, uidplus, uidv))):
  match move:
    case True{}:
      %Equal.sym(List<&2, String>,
        Ops.plans_dests(Ops.move_plans(mbox, ms, True{}, uidplus, uidv)), move_dests(ms),
        dests_by_move(mbox, ms, uidplus, uidv)) :
        known(mbox, cats, reserved, _)
      known_dests(mbox, cats, reserved, ms, e)
    case False{}:
      match uidplus:
        case True{}:
          %Equal.sym(List<&2, String>,
            Ops.plans_dests(Ops.move_plans(mbox, ms, False{}, True{}, uidv)), move_dests(ms),
            dests_by_copy(mbox, ms, uidv)) :
            known(mbox, cats, reserved, _)
          known_dests(mbox, cats, reserved, ms, e)
        case False{}:
          %Equal.sym(List<&2, String>,
            Ops.plans_dests(Ops.move_plans(mbox, ms, False{}, False{}, uidv)), [],
            dests_by_none(mbox, ms, uidv)) :
            known(mbox, cats, reserved, _)
          ({==}, {==}, {==})

def triage_moves_only_to_known_folders.if(
  ok: Bool, +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  +ms: List<&2, Ops.FolderUids>, move: Bool, uidplus: Bool, uidv: U32,
  e: {triage_ok(mbox, cats, reserved, ms) == ok : Bool})
  -> known(mbox, cats, reserved,
       Ops.plans_dests(Ops.plan_triage.if(ok, mbox, ms, move, uidplus, uidv))):
  match ok:
    case True{}:
      known_plans(mbox, cats, reserved, ms, move, uidplus, uidv,
        and_left(Ops.dests_ok(mbox, cats, reserved, ms),
          Bool.not(Ops.repeats(Ops.uids_per_move(ms))), e))
    case False{}:
      ({==}, {==}, {==})

def Laws.triage_moves_only_to_known_folders(mbox, cats, reserved, ms, move, uidplus, uidv):
  +m = mbox
  +cs = cats
  +rs = reserved
  +xs = ms
  triage_moves_only_to_known_folders.if(triage_ok(m, cs, rs, xs), m, cs, rs, xs, move, uidplus,
    uidv, {==})

def move_plans_change_no_mailbox(
  +mbox: String, ms: List<&2, Ops.FolderUids>, +move: Bool, +uidplus: Bool, +uidv: U32)
  -> {Ops.plans_mailbox_changes(Ops.move_plans(mbox, ms, move, uidplus, uidv)) == []
       : List<&2, I.Cmd>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      %Equal.sym(List<&2, I.Cmd>,
        Ops.mailbox_changes(Ops.plan_move(mbox, uids, dest, move, uidplus, uidv)), [],
        Laws.label_creates_no_folder(mbox, uids, dest, move, uidplus, uidv)) :
        {List.append(&2, I.Cmd, _,
          Ops.plans_mailbox_changes(Ops.move_plans(mbox, t, move, uidplus, uidv))) == []
          : List<&2, I.Cmd>}
      move_plans_change_no_mailbox(mbox, t, move, uidplus, uidv)

def triage_creates_no_mailbox.if(
  ok: Bool, mbox: String, ms: List<&2, Ops.FolderUids>, move: Bool, uidplus: Bool, uidv: U32)
  -> {Ops.plans_mailbox_changes(Ops.plan_triage.if(ok, mbox, ms, move, uidplus, uidv)) == []
       : List<&2, I.Cmd>}:
  match ok:
    case True{}:
      move_plans_change_no_mailbox(mbox, ms, move, uidplus, uidv)
    case False{}:
      {==}

def Laws.triage_creates_no_mailbox(mbox, cats, reserved, ms, move, uidplus, uidv):
  +m = mbox
  +xs = ms
  triage_creates_no_mailbox.if(triage_ok(m, cats, reserved, xs), m, xs, move, uidplus, uidv)

# With MOVE, or by copy with UIDPLUS, the plans move exactly the UIDs of the
# moves, in order; with neither there are no plans to move anything.
def moved_by_move(
  -mbox: String, ms: List<&2, Ops.FolderUids>, -uidplus: Bool, -uidv: U32)
  -> {Ops.plans_moved_uids(Ops.move_plans(mbox, ms, True{}, uidplus, uidv)) ==
       Ops.uids_per_move(ms) : List<&2, List<&2, U32>>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      %moved_by_move(mbox, t, uidplus, uidv) :
        {Con{uids, Ops.plans_moved_uids(Ops.move_plans(mbox, t, True{}, uidplus, uidv))} ==
          Con{uids, _} : List<&2, List<&2, U32>>}
      {==}

def moved_by_copy(-mbox: String, ms: List<&2, Ops.FolderUids>, -uidv: U32)
  -> {Ops.plans_moved_uids(Ops.move_plans(mbox, ms, False{}, True{}, uidv)) ==
       Ops.uids_per_move(ms) : List<&2, List<&2, U32>>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      %moved_by_copy(mbox, t, uidv) :
        {Con{uids, Ops.plans_moved_uids(Ops.move_plans(mbox, t, False{}, True{}, uidv))} ==
          Con{uids, _} : List<&2, List<&2, U32>>}
      {==}

def moved_by_none(-mbox: String, ms: List<&2, Ops.FolderUids>, -uidv: U32)
  -> {Ops.plans_moved_uids(Ops.move_plans(mbox, ms, False{}, False{}, uidv)) == []
       : List<&2, List<&2, U32>>}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      moved_by_none(mbox, t, uidv)

# UIDs the check found unrepeated are distinct, UID by UID.
def distinct_if_unrepeated(xs: List<&2, U32>, +e: {Ops.repeated(xs) == False{} : Bool})
  -> {Ops.distinct(xs) == True{} : Bool}:
  match xs:
    case Nil{}:
      {==}
    case +x <> +t:
      %Equal.sym(Bool, List.contains(~U32, ~U32.is_eq, t, x), False{},
        or_false_left(List.contains(~U32, ~U32.is_eq, t, x), Ops.repeated(t), e)) :
        {Bool.and(Bool.not(_), Ops.distinct(t)) == True{} : Bool}
      distinct_if_unrepeated(t,
        or_false_right(List.contains(~U32, ~U32.is_eq, t, x), Ops.repeated(t), e))

def moves_are_distinct(
  -mbox: String, +ms: List<&2, Ops.FolderUids>, move: Bool, uidplus: Bool, -uidv: U32,
  r: {Ops.repeats(Ops.uids_per_move(ms)) == False{} : Bool})
  -> {Ops.distinct(List.concat(&2, U32,
       Ops.plans_moved_uids(Ops.move_plans(mbox, ms, move, uidplus, uidv)))) == True{} : Bool}:
  match move:
    case True{}:
      %Equal.sym(List<&2, List<&2, U32>>,
        Ops.plans_moved_uids(Ops.move_plans(mbox, ms, True{}, uidplus, uidv)),
        Ops.uids_per_move(ms), moved_by_move(mbox, ms, uidplus, uidv)) :
        {Ops.distinct(List.concat(&2, U32, _)) == True{} : Bool}
      distinct_if_unrepeated(List.concat(&2, U32, Ops.uids_per_move(ms)), r)
    case False{}:
      match uidplus:
        case True{}:
          %Equal.sym(List<&2, List<&2, U32>>,
            Ops.plans_moved_uids(Ops.move_plans(mbox, ms, False{}, True{}, uidv)),
            Ops.uids_per_move(ms), moved_by_copy(mbox, ms, uidv)) :
            {Ops.distinct(List.concat(&2, U32, _)) == True{} : Bool}
          distinct_if_unrepeated(List.concat(&2, U32, Ops.uids_per_move(ms)), r)
        case False{}:
          %Equal.sym(List<&2, List<&2, U32>>,
            Ops.plans_moved_uids(Ops.move_plans(mbox, ms, False{}, False{}, uidv)), [],
            moved_by_none(mbox, ms, uidv)) :
            {Ops.distinct(List.concat(&2, U32, _)) == True{} : Bool}
          {==}

def triage_one_move_per_message.if(
  ok: Bool, +mbox: String, +cats: List<&2, String>, +reserved: List<&2, String>,
  +ms: List<&2, Ops.FolderUids>, move: Bool, uidplus: Bool, uidv: U32,
  e: {triage_ok(mbox, cats, reserved, ms) == ok : Bool})
  -> {Ops.distinct(List.concat(&2, U32,
       Ops.plans_moved_uids(Ops.plan_triage.if(ok, mbox, ms, move, uidplus, uidv)))) ==
       True{} : Bool}:
  match ok:
    case True{}:
      +unique = Bool.not(Ops.repeats(Ops.uids_per_move(ms)))
      moves_are_distinct(mbox, ms, move, uidplus, uidv,
        not_true(Ops.repeats(Ops.uids_per_move(ms)),
          and_right(Ops.dests_ok(mbox, cats, reserved, ms), unique, e)))
    case False{}:
      {==}

def Laws.triage_one_move_per_message(mbox, cats, reserved, ms, move, uidplus, uidv):
  +m = mbox
  +cs = cats
  +rs = reserved
  +xs = ms
  triage_one_move_per_message.if(triage_ok(m, cs, rs, xs), m, cs, rs, xs, move, uidplus, uidv,
    {==})

# Splitting on move and uidplus lets the head plan's expunge test compute to
# False, so this does not depend on how Base's List.any is written, which
# changed in Bend 2.0.38.
def move_plan_cons_never_expunges(
  -mbox: String, -dest: String, -uids: List<&2, U32>, -t: List<&2, Ops.FolderUids>,
  move: Bool, uidplus: Bool, -uidv: U32,
  et: {List.any(~&2, ~List<&2, I.Cmd>, ~I.any_expunges,
    Ops.move_plans(mbox, t, move, uidplus, uidv)) == False{} : Bool})
  -> {List.any(~&2, ~List<&2, I.Cmd>, ~I.any_expunges,
       Ops.move_plans(mbox, Ops.FolderUids{dest, uids} <> t, move, uidplus, uidv)) == False{} : Bool}:
  match move:
    case True{}:
      et
    case False{}:
      match uidplus:
        case True{}:
          et
        case False{}:
          et

def move_plans_never_expunge(
  -mbox: String, ms: List<&2, Ops.FolderUids>, +move: Bool, +uidplus: Bool, -uidv: U32)
  -> {List.any(~&2, ~List<&2, I.Cmd>, ~I.any_expunges,
       Ops.move_plans(mbox, ms, move, uidplus, uidv)) == False{} : Bool}:
  match ms:
    case Nil{}:
      {==}
    case Ops.FolderUids{dest, uids} <> t:
      move_plan_cons_never_expunges(mbox, dest, uids, t, move, uidplus, uidv,
        move_plans_never_expunge(mbox, t, move, uidplus, uidv))

def triage_first_sessions_never_expunge.if(
  ok: Bool, -mbox: String, ms: List<&2, Ops.FolderUids>, move: Bool, uidplus: Bool, -uidv: U32)
  -> {List.any(~&2, ~List<&2, I.Cmd>, ~I.any_expunges,
       Ops.plan_triage.if(ok, mbox, ms, move, uidplus, uidv)) == False{} : Bool}:
  match ok:
    case True{}:
      move_plans_never_expunge(mbox, ms, move, uidplus, uidv)
    case False{}:
      {==}

def Laws.triage_first_sessions_never_expunge(mbox, cats, reserved, ms, move, uidplus, uidv):
  +m = mbox
  +xs = ms
  triage_first_sessions_never_expunge.if(triage_ok(m, cats, reserved, xs), m, xs, move, uidplus, uidv)

# filing a message that is not safe to delete, case by case over its verdict
def unsafe_filing_matches_table(
  v: Jev.Verdict, unsafe: {Jev.is_safe(v) == False{} : Bool}, -folder: String)
  -> ({Jev.filing(v, Jev.Filed{folder}) == Ops.ToFolder{folder} : Ops.Action} &
      {Jev.filing(v, Jev.Proposed{folder}) == Ops.Stay{} : Ops.Action} &
      {Jev.filing(v, Jev.NeedsNew{}) == Ops.Stay{} : Ops.Action} &
      {Jev.filing(v, Jev.Uncategorised{}) == Ops.Stay{} : Ops.Action}):
  match v:
    case Jev.SafeToDelete{}:
      Empty.absurd(
        ({Jev.filing(Jev.SafeToDelete{}, Jev.Filed{folder}) == Ops.ToFolder{folder}
            : Ops.Action} &
         {Jev.filing(Jev.SafeToDelete{}, Jev.Proposed{folder}) == Ops.Stay{} : Ops.Action} &
         {Jev.filing(Jev.SafeToDelete{}, Jev.NeedsNew{}) == Ops.Stay{} : Ops.Action} &
         {Jev.filing(Jev.SafeToDelete{}, Jev.Uncategorised{}) == Ops.Stay{} : Ops.Action}),
        true_is_not_false(unsafe))
    case Jev.Keep{}:
      ({==}, {==}, {==}, {==})
    case Jev.Review{}:
      ({==}, {==}, {==}, {==})
    case Jev.Unanswered{}:
      ({==}, {==}, {==}, {==})

def Laws.filing_matches_table(cat, v, unsafe, folder):
  ({==}, unsafe_filing_matches_table(v, unsafe, folder))

# A message that stays is in no plan: it has no move, and no moves pass the
# check, which leaves no plan.
def stays_unplanned(
  -mbox: String, -cats: List<&2, String>, -reserved: List<&2, String>, -uid: U32, -move: Bool,
  -uidplus: Bool, -uidv: U32)
  -> {Ops.plan_triage(mbox, cats, reserved,
       Ops.triage_moves(mbox, [Ops.Placement{uid, Ops.Stay{}}]), move, uidplus, uidv) == []
       : List<&2, List<&2, I.Cmd>>}:
  {==}

# A message whose action `act` is Stay is in no plan.
def stay_unplanned(
  -mbox: String, -cats: List<&2, String>, -reserved: List<&2, String>, -uid: U32,
  -act: Ops.Action, e: {act == Ops.Stay{} : Ops.Action}, -move: Bool, -uidplus: Bool,
  -uidv: U32)
  -> {Ops.plan_triage(mbox, cats, reserved,
       Ops.triage_moves(mbox, [Ops.Placement{uid, act}]), move, uidplus, uidv) == []
       : List<&2, List<&2, I.Cmd>>}:
  %Equal.sym(Ops.Action, act, Ops.Stay{}, e) :
    {Ops.plan_triage(mbox, cats, reserved, Ops.triage_moves(mbox, [Ops.Placement{uid, _}]),
      move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>}
  stays_unplanned(mbox, cats, reserved, uid, move, uidplus, uidv)

def paired_filing(
  +same: Bool, +high: Bool, +key: String, +candidates: List<&2, String>, +none: String
) -> {Jev.filed(Jev.category_of(Bool.pick(Jev.Pick, same,
         Jev.Picked{key, Bool.pick(Jev.Band, high, Jev.High{}, Jev.Mid{})}, Jev.NoPick{}),
       candidates, none)) ==
      Bool.pick(Ops.Action, same && high,
        Jev.filed(Jev.category_of(Jev.Picked{key, Jev.High{}}, candidates, none)), Ops.Stay{})
      : Ops.Action}:
  match same high:
    case True{} True{}:
      {==}
    case True{} False{}:
      {==}
    case False{} _:
      {==}

def Laws.filing_requires_category_agreement(first, second, a, b, candidates, none):
  +key = first
  (paired_filing(String.eq(key, second), Jev.is_high(a) && Jev.is_high(b),
     key, candidates, none), {==}, {==})

def Laws.strict_jev_preserves_default_veto(concerns, reasons, veto):
  +cs = concerns
  Equal.cong(Jev.Gate, Jev.Gate, gate => Jev.gate_of.strict(gate, cs),
    Jev.gate_of(Jev.DefaultStrictness{}, cs), Jev.Vetoed{reasons}, veto)

# A category below High confidence, or none, files nothing: case by case
# over the verdict, then the confidence.
def unsure_files_nothing(
  v: Jev.Verdict, unsafe: {Jev.is_safe(v) == False{} : Bool}, -cat: Jev.Category,
  e: {Jev.filed(cat) == Ops.Stay{} : Ops.Action})
  -> {Jev.filing(v, cat) == Ops.Stay{} : Ops.Action}:
  match v:
    case Jev.SafeToDelete{}:
      Empty.absurd({Ops.ToReview{} == Ops.Stay{} : Ops.Action}, true_is_not_false(unsafe))
    case Jev.Keep{}:
      e
    case Jev.Review{}:
      e
    case Jev.Unanswered{}:
      e

def unsure_is_unfiled(
  -key: String, conf: Jev.Band, unsure: {Jev.is_high(conf) == False{} : Bool},
  -candidates: List<&2, String>, -none: String)
  -> {Jev.filed(Jev.category_of(Jev.Picked{key, conf}, candidates, none)) == Ops.Stay{}
       : Ops.Action}:
  match conf:
    case Jev.Low{}:
      {==}
    case Jev.Mid{}:
      {==}
    case Jev.High{}:
      Empty.absurd(
        {Jev.filed(Jev.category_of(Jev.Picked{key, Jev.High{}}, candidates, none)) == Ops.Stay{}
          : Ops.Action},
        true_is_not_false(unsure))
    case Jev.Missing{}:
      {==}

# With every answer missing, a code veto keeps the message and otherwise it
# is Unanswered; either way it has no category, so it stays.
def missing_stays(
  -c: Jev.Content, -whole: Jev.Completeness, vetoes: List<&2, String>, -uid: U32,
  -keys: List<&2, String>, -candidates: List<&2, String>, -none: String)
  -> {Jev.filing(Jev.verdict(c, whole, vetoes, Jev.answers_for(J.JNull{}, uid, keys)),
       Jev.category_of(Jev.answers_category(Jev.answers_for(J.JNull{}, uid, keys)),
         candidates, none)) == Ops.Stay{} : Ops.Action}:
  match vetoes:
    case Nil{}:
      {==}
    case h <> t:
      {==}

def Laws.uncertain_changes_nothing(
  v, unsafe, key, conf, unsure, candidates, none, c, whole, vetoes, uid, keys, mbox, cats,
  reserved, move, uidplus, uidv):
  +u = uid
  +a = v
  +no = unsafe
  (stay_unplanned(mbox, cats, reserved, u,
     Jev.filing(a, Jev.category_of(Jev.Picked{key, conf}, candidates, none)),
     unsure_files_nothing(a, no, Jev.category_of(Jev.Picked{key, conf}, candidates, none),
       unsure_is_unfiled(key, conf, unsure, candidates, none)), move, uidplus, uidv),
   stay_unplanned(mbox, cats, reserved, u,
     Jev.filing(a, Jev.category_of(Jev.NoPick{}, candidates, none)),
     unsure_files_nothing(a, no, Jev.category_of(Jev.NoPick{}, candidates, none), {==}),
     move, uidplus, uidv),
   stay_unplanned(mbox, cats, reserved, u,
     Jev.filing(Jev.verdict(c, whole, vetoes, Jev.answers_for(J.JNull{}, u, keys)),
       Jev.category_of(Jev.answers_category(Jev.answers_for(J.JNull{}, u, keys)),
         candidates, none)),
     missing_stays(c, whole, vetoes, u, keys, candidates, none), move, uidplus, uidv))

# Dry runs
# --------

def Laws.append_preview_hides_message(mbox, flags, msg, n):
  {==}

# Jev
# ---

def Laws.phishing_without_serious_hazard_is_not_high(missing, corroborated, first_hazard):
  match missing first_hazard:
    case True{} _:
      {==}
    case False{} True{}:
      {==}
    case False{} False{}:
      {==}

def Laws.phishing_with_missing_answer_is_unknown(serious, corroborated, first_hazard):
  {==}

def Laws.headers_state_has_no_body(uid, fields, flags, date, size, atts, body, sender, signals, text):
  {==}

def Laws.sender_off_drops_jev_evidence(uid, fields, flags, date, size, atts, body, sender, signals, text, reserve):
  {==}

def completeness_motive(c: Jev.Completeness) -> Type:
  match c:
    case Jev.Complete{}:
      Empty
    case _:
      Unit

def partial_is_not_complete(-reasons: List<&2, String>,
  e: {Jev.Partial{reasons} == Jev.Complete{} : Jev.Completeness}) -> Empty:
  %e : completeness_motive(_)
  Unit{}

# text_of.put's verdict is Complete only when nothing was cut, the cap kept
# the text whole (`same`) and no U+FFFD was found (`replaced`).
def complete_text_is_whole.if(
  cut: Bool, same: Bool, replaced: Bool,
  e: {Bool.pick(Jev.Completeness, cut || Bool.not(same), Jev.Partial{[Jev.text_reason()]},
    Bool.pick(Jev.Completeness, replaced, Jev.Partial{[Jev.replaced_reason()]}, Jev.Complete{})) == Jev.Complete{}
    : Jev.Completeness}
) -> {cut == False{} : Bool} & {same == True{} : Bool} & {replaced == False{} : Bool}:
  match cut:
    case True{}:
      Empty.absurd({True{} == False{} : Bool} & {same == True{} : Bool} &
        {replaced == False{} : Bool}, partial_is_not_complete([Jev.text_reason()], e))
    case False{}:
      match same:
        case False{}:
          Empty.absurd({False{} == False{} : Bool} & {False{} == True{} : Bool} &
            {replaced == False{} : Bool}, partial_is_not_complete([Jev.text_reason()], e))
        case True{}:
          match replaced:
            case True{}:
              Empty.absurd({False{} == False{} : Bool} & {True{} == True{} : Bool} &
                {True{} == False{} : Bool}, partial_is_not_complete([Jev.replaced_reason()], e))
            case False{}:
              ({==}, {==}, {==})

# No U+FFFD was found only when the HTML part, markup included, held none
# (`marked`).
def complete_text_is_whole.fin(lost: Bool, same: Bool, +marked: Bool, -found: Bool,
  e: {lost == False{} : Bool} & {same == True{} : Bool} & {Bool.or(marked, found) == False{} : Bool}
) -> {lost == False{} : Bool} & {marked == False{} : Bool} & {same == True{} : Bool}:
  (whole, fits, clean) = e
  (whole, or_false_left(marked, found, clean), fits)

def Laws.complete_text_is_whole(text, html, atts, left_out, cut, complete):
  +parts : M.Parts = M.Parts{text, html, atts}
  +shown = Jev.seen_text(parts)
  +lost = cut || left_out
  +marked = Jev.html_replaced(parts)
  +same = String.eq(M.utf8_prefix(shown, Jev.max_text()), shown)
  +found = String.contains(shown, SCon{C.repl(), SNil{}})
  complete_text_is_whole.fin(lost, same, marked, found,
    complete_text_is_whole.if(lost, same, marked || found, complete))

def Laws.partial_text_annotation_says_so(uid, fields, flags, date, size, atts, sender, signals, a, none):
  ({==}, {==})

def Laws.state_images_on_headers_is_state(uid, fields, flags, date, size, atts, body, sender, signals, text, refs):
  {==}

def Laws.state_images_body_without_refs_is_state(uid, fields, flags, date, size, atts, body, sender, signals, text):
  {==}

# clear_used puts [] in every used list, so the concatenated sent list is
# empty, and cargo_of then takes the plain-body branch.
def sent_cleared(es: List<&2, Jev.Entry>)
  -> {Jev.sent_list(Jev.clear_used(es)) == [] : List<&2, Image.Sent>}:
  match es:
    case Nil{}:
      {==}
    case Jev.Entry{f, s, qs, n, q, l, u} <> t:
      sent_cleared(t)

def cargo_cong(
  +xs: List<&2, Jev.Entry>,
  e: {Jev.sent_list(xs) == [] : List<&2, Image.Sent>}
) -> {Jev.cargo_of(xs) == Jev.plain_cargo(Jev.request_body(xs)) : Jev.Cargo}:
  Equal.cong(List<&2, Image.Sent>, Jev.Cargo, x => Jev.cargo_from(xs, x), Jev.sent_list(xs), [], e)

def cargo_from_clear(+es: List<&2, Jev.Entry>)
  -> {Jev.cargo_of(Jev.clear_used(es)) ==
    Jev.plain_cargo(Jev.request_body(Jev.clear_used(es))) : Jev.Cargo}:
  cargo_cong(Jev.clear_used(es), sent_cleared(es))

def Laws.cargo_of_without_images(es):
  cargo_from_clear(es)

def entry_put_no_images(f: Jev.Facts, state: J.Json, opts: Jev.Options, sizes: U32 & U32,
  reserve: U32) -> {Jev.sent_list([Jev.entry.put(f, state, opts, sizes, reserve)]) ==
    [] : List<&2, Image.Sent>}:
  match sizes:
    case (total, longest):
      {==}

def entry_at_no_images(c: Jev.Content, +f: Jev.Facts, text: String, +opts: Jev.Options, reserve: U32)
  -> {Jev.sent_list([Jev.entry_at(c, f, text, opts, reserve)]) == [] : List<&2, Image.Sent>}:
  entry_put_no_images(f, Jev.state_of.masked(c, f, text, Map.new(&2, Bool)), opts,
    Jev.entry.sizes(Jev.questions_for_entry(f, opts, 0), 0, 0), reserve)

def Laws.entry_at_sends_no_images(c, f, text, opts, reserve):
  entry_at_no_images(c, f, text, opts, reserve)

def Laws.missing_answer_is_cautious(key, candidates, none):
  ({==}, {==}, {==}, {==}, {==}, {==})

def Laws.ranking_requires_all_three_components(u, i, e, penalty):
  match u i:
    case None{} None{}:
      ({==}, {==}, {==})
    case None{} Some{_}:
      ({==}, {==}, {==})
    case Some{_} None{}:
      ({==}, {==}, {==})
    case Some{_} Some{_}:
      ({==}, {==}, {==})

def filing_menu_child_names(children: List<&2, Tree.Node>, +first: U32)
  -> {Laws.child_menu_names(Tree.criteria(Tree.child_options(children, first))) ==
    Laws.child_node_names(children) : List<&2, String>}:
  match children:
    case Nil{}:
      {==}
    case Tree.Node{Tree.Prefix{name, _}, _, _} <> +rest:
      Equal.cong(List<&2, String>, List<&2, String>, xs => name <> xs,
        Laws.child_menu_names(Tree.criteria(Tree.child_options(rest, (first + 1 : U32)))),
        Laws.child_node_names(rest),
        filing_menu_child_names(rest, (first + 1 : U32)))

def Laws.filing_menu_lists_immediate_children(children, first):
  filing_menu_child_names(children, first)

# answered_by_pin matches its parameter, so each kind computes; another
# string rewrites its String.eq to False first.
def Laws.only_the_pinned_model_answers(s, other, b, n, items):
  ({==},
   %Equal.sym(Bool, String.eq(s, Jev.model()), False{}, other) :
     {_ == False{} : Bool}
   {==},
   {==}, {==}, {==}, {==}, {==}, {==})

# pinned branches on answered_by_pin of the reply's model, which the
# hypothesis rewrites to False; pinned.if then gives None, and both readers
# give None for None.
def unpinned_reply(
  -j: J.Json,
  -es: List<&2, Jev.Entry>,
  -categories: List<&2, String>,
  unpinned: {Jev.answered_by_pin(J.get(j, "model")) == False{} : Bool}
) -> {Jev.reply_of(Jev.pinned(Some{j}), es, categories) == None{} : Maybe<&2, Jev.Reply>}:
  %Equal.sym(Bool, Jev.answered_by_pin(J.get(j, "model")), False{}, unpinned) :
    {Jev.reply_of(Jev.pinned.if(_, j), es, categories) == None{} : Maybe<&2, Jev.Reply>}
  {==}

def unpinned_outgoing(
  -j: J.Json,
  -asked: Nat,
  unpinned: {Jev.answered_by_pin(J.get(j, "model")) == False{} : Bool}
) -> {Jev.outgoing_answers.put(Jev.pinned(Some{j}), asked) == None{} : Maybe<&2, J.Json>}:
  %Equal.sym(Bool, Jev.answered_by_pin(J.get(j, "model")), False{}, unpinned) :
    {Jev.outgoing_answers.put(Jev.pinned.if(_, j), asked) == None{} : Maybe<&2, J.Json>}
  {==}

def Laws.unpinned_reply_is_no_answer(j, es, categories, asked, unpinned):
  +u = unpinned
  (unpinned_reply(j, es, categories, u), unpinned_outgoing(j, asked, u))

# Gates
# -----

# The gates branch only on their own parameters, so each law computes;
# failure_blocks_outbound matches the scan, which outbound_checked reads
# first.

def Laws.send_veto_only_subtracts(allow, rcpts, from, msg, reasons):
  ({==}, {==}, {==})

def Laws.delete_veto_only_subtracts(plan, reasons):
  ({==}, {==}, {==})

def Laws.failure_blocks_outbound(scan, allow, rcpts, from, msg, reason, plan):
  match scan:
    case Secrets.Found{part}:
      ({==}, {==})
    case Secrets.Incomplete{why}:
      ({==}, {==})
    case Secrets.Clean{}:
      ({==}, {==})

def Laws.secret_scan_blocks(part, reason, gate, allow, rcpts, from, msg):
  ({==}, {==})

def Laws.outgoing_headers_state_has_no_body(fields, attachments, about, vetoes, text):
  {==}

def Laws.phishing_reply_headers_ignore_original_text(all, original, text):
  {==}

# SMTP outcome evidence
# ---------------------

def Laws.smtp_unconfirmed_is_unknown(code, out, err):
  ({==}, {==})

def Laws.smtp_acceptance_survives_exit(code, out, err):
  {==}

def Laws.expunge_renders_exact_uid_set(uids):
  {==}

# Read response projections
# -------------------------

def Laws.projection_keeps_nonbody(mode, key, not_text, not_html, not_content):
  %Equal.sym(Bool, String.eq(key, "text"), False{}, not_text) :
    {Bool.not((_ && (String.eq(mode, "html") || String.eq(mode, "metadata"))) ||
      (String.eq(key, "html") &&
        (String.eq(mode, "text") || String.eq(mode, "metadata") || String.eq(mode, "clean"))) ||
      (String.eq(key, "content") && String.eq(mode, "metadata"))) == True{} : Bool}
  %Equal.sym(Bool, String.eq(key, "html"), False{}, not_html) :
    {Bool.not((_ && (String.eq(mode, "text") || String.eq(mode, "metadata") || String.eq(mode, "clean"))) ||
      (String.eq(key, "content") && String.eq(mode, "metadata"))) == True{} : Bool}
  %Equal.sym(Bool, String.eq(key, "content"), False{}, not_content) :
    {Bool.not(_ && String.eq(mode, "metadata")) == True{} : Bool}
  {==}

def Laws.response_body_fields_are_exact(key):
  {==}

def Laws.response_preserves_nonbody(key, value, left, nonbody):
  match value:
    case J.JStr{s}:
      %Equal.sym(Bool, Response.body_key(key), False{}, nonbody) :
        {Response.fit_field.if(_, key, s, left) ==
          Response.Field{J.kv(key, J.str(s)), left, False{}} : Response.Field}
      {==}
    case J.JHeader{shown, raw}:
      {==}
    case J.JNull{}:
      {==}
    case J.JBool{b}:
      {==}
    case J.JNum{s}:
      {==}
    case J.JArr{xs}:
      {==}
    case J.JObj{xs}:
      {==}
    case J.JCons{h, t}:
      {==}
    case J.JEnd{}:
      {==}
    case J.JKv{k, v}:
      {==}

def prefix_is_prefix.put(enough: Bool, p: Response.Prefix, c: Char, left: U32,
  tail: String, e: &suffix: String -> {Budget.prefix_text(p) ++ suffix == tail : String})
  -> &suffix: String ->
    {Budget.prefix_text(Response.prefix.put(p, enough, c, left)) ++ suffix ==
      SCon{c, tail} : String}:
  match enough p:
    case False{} Response.Prefix{part, remain}:
      (SCon{c, tail}, {==})
    case True{} Response.Prefix{part, remain}:
      (suffix, eq) = e
      (suffix, Equal.cong(String, String, s => SCon{c, s},
        Budget.prefix_text(p) ++ suffix, tail, eq))

def prefix_is_prefix.go(s: String, +left: U32, run: Bool)
  -> &suffix: String ->
    {Budget.prefix_text(Response.prefix.go(s, left, run)) ++ suffix == s : String}:
  match s run:
    case _ False{}:
      (s, {==})
    case SNil{} True{}:
      ("", {==})
    case SCon{+c, +t} True{}:
      +n = C.utf8_len(J.esc_char(c))
      +enough = U32.is_ge(left, n)
      +next = Bool.pick(U32, enough, (left - n : U32), 0)
      prefix_is_prefix.put(enough, Response.prefix.go(t, next, enough), c, left, t,
        prefix_is_prefix.go(t, next, enough))

def Laws.prefix_is_prefix(s, left):
  prefix_is_prefix.go(s, left, True{})

def Laws.prefix_conserves_scalar_allowance(s, left):
  BudgetProof.prefix_conserves(s, left)

def Laws.prefix_whole_when_scalar_room(s, left, extra, enough):
  BudgetProof.prefix_whole(s, left, extra, enough)

# Image admission budgets
# -----------------------

def image_used_only_with_clear_ref.if(ok: Bool, -token: String, -left: Nat,
  -corpus: String, -still: Image.Still, -room: Image.Room,
  -rest: List<&2, Image.Verdict>, -acc: List<&2, Image.Fate>)
  -> {Image.bind_use.clear(ok, token, left, corpus, still, room, rest, acc) ==
    Bool.pick(Image.Bind, ok,
      Image.BWalk{rest, corpus ++ "\n" ++ token, room,
        Image.Used{Image.Sent{still, Image.Ref{token}}} <> acc},
      Image.BMint{left, corpus, still, room, rest, acc}) : Image.Bind}:
  match ok:
    case False{}:
      {==}
    case True{}:
      {==}

def Laws.image_used_only_with_clear_ref(token, left, corpus, still, room, rest, acc):
  image_used_only_with_clear_ref.if(Image.ref_clear(token, corpus), token, left, corpus,
    still, room, rest, acc)

def image_admission_count_cap.put(-before: Image.Room, +a: Budget.Admission,
  proof: BudgetProof.all_conserved(before, a))
  -> {Nat.is_le(List.length(&2, Image.Still, Budget.stills(a)),
    U32.to_nat(Budget.count(before))) == True{} : Bool}:
  (count, bytes) = proof
  BudgetProof.conserved_bound(U32.to_nat(Budget.count(before)),
    List.length(&2, Image.Still, Budget.stills(a)),
    U32.to_nat(Budget.count(Budget.remaining(a))), count)

def Laws.image_admission_count_cap(vs):
  +items = vs
  image_admission_count_cap.put(Image.room_new(), Budget.admit_all(items, Image.room_new()),
    BudgetProof.admit_all_conserves(items, Image.room_new()))

def image_admission_byte_cap.put(-before: Image.Room, +a: Budget.Admission,
  exact: Budget.lengths_exact(Budget.stills(a)),
  proof: BudgetProof.all_conserved(before, a))
  -> Budget.Within<Budget.exact_bytes(Budget.stills(a)), Budget.bytes(before)>:
  (count, bytes) = proof
  %BudgetProof.measured_exact(Budget.stills(a), exact) : Budget.Within<_, Budget.bytes(before)>
  Budget.Within{U32.to_nat(Budget.bytes(Budget.remaining(a))), bytes}

def Laws.image_admission_byte_cap(vs, exact):
  +items = vs
  image_admission_byte_cap.put(Image.room_new(), Budget.admit_all(items, Image.room_new()), exact,
    BudgetProof.admit_all_conserves(items, Image.room_new()))
# Policy and classifier soundness
# -------------------------------

def Laws.store_classifies_as_writing(uids, add, flag):
  ({==}, {==}, {==})

def Laws.copy_classifies_as_writing(uids, dest):
  ({==}, {==}, {==})

def Laws.move_classifies_as_writing(uids, dest):
  ({==}, {==}, {==})

def Laws.expunge_classifies_as_writing(uids):
  ({==}, {==}, {==})

def Laws.append_classifies_as_writing(mbox, flags, msg):
  ({==}, {==}, {==})

def Laws.create_classifies_as_writing(mbox):
  ({==}, {==}, {==})

def Laws.rename_classifies_as_writing(from, to):
  ({==}, {==}, {==})

def Laws.subscribe_classifies_as_writing(mbox):
  ({==}, {==}, {==})

def Laws.unsubscribe_classifies_as_writing(mbox):
  ({==}, {==}, {==})

def Laws.select_classifies_as_writing(mbox):
  ({==}, {==}, {==})

def Laws.any_writes_checks_each_command(command, rest):
  ({==}, {==})

def Laws.draft_is_exact_append(drafts, msg):
  {==}

def Laws.refused_helper_is_not_lost(msg):
  {==}

def Laws.sending_calls_are_exact(op, args):
  match op:
    case Ops.OProbe{}:
      {==}
    case Ops.OListFolders{}:
      {==}
    case Ops.OSearch{}:
      {==}
    case Ops.OGet{}:
      {==}
    case Ops.OGetMany{}:
      {==}
    case Ops.OGetNew{}:
      {==}
    case Ops.OBrief{}:
      {==}
    case Ops.ORefresh{}:
      {==}
    case Ops.OGetThread{}:
      {==}
    case Ops.OAwaitingReply{}:
      {==}
    case Ops.OContacts{}:
      {==}
    case Ops.OCorrespondents{}:
      {==}
    case Ops.OClassify{}:
      {==}
    case Ops.OTriage{}:
      {==}
    case Ops.OApplyRules{}:
      {==}
    case Ops.OGetAttachment{}:
      {==}
    case Ops.OMarkRead{}:
      {==}
    case Ops.OMarkUnread{}:
      {==}
    case Ops.OFlag{}:
      {==}
    case Ops.OUnflag{}:
      {==}
    case Ops.OTag{}:
      {==}
    case Ops.OUntag{}:
      {==}
    case Ops.OMove{}:
      {==}
    case Ops.OArchive{}:
      {==}
    case Ops.OLabel{}:
      {==}
    case Ops.OTrash{}:
      {==}
    case Ops.ODelete{}:
      {==}
    case Ops.OCreateFolder{}:
      {==}
    case Ops.ORenameFolder{}:
      {==}
    case Ops.OSaveDraft{}:
      {==}
    case Ops.OSend{}:
      {==}
    case Ops.OReply{}:
      {==}
    case Ops.OForward{}:
      {==}
def append_nonempty(a: String, -b: String, e: {String.is_empty(b) == False{} : Bool})
  -> {String.is_empty(a ++ b) == False{} : Bool}:
  match a:
    case SNil{}:
      e
    case SCon{h, t}:
      {==}

def pick_nonempty(
  pick: Bool,
  -left: String,
  -right: String,
  l: {String.is_empty(left) == False{} : Bool},
  r: {String.is_empty(right) == False{} : Bool}
) -> {String.is_empty(Bool.pick(String, pick, left, right)) == False{} : Bool}:
  match pick:
    case True{}:
      l
    case False{}:
      r

def Laws.read_only_refuses_writes(op, args, drafts, jev, write):
  %Equal.sym(Bool, Ops.is_read_only(op), False{}, write) :
    {String.is_empty(Bool.pick(String, Bool.not(_),
      Ops.name(op) ++ " is disabled: MAILBEND_READ_ONLY is set",
      Bool.pick(String, drafts && Policy.sends(op, args),
        Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
          "mail_save_draft, or as_draft for a reply or forward",
        Bool.pick(String, Bool.not(jev) && Ops.needs_jev(op),
          Policy.jev_off(Ops.name(op)), "")))) == False{} : Bool}
  append_nonempty(Ops.name(op), " is disabled: MAILBEND_READ_ONLY is set", {==})

def Laws.drafts_only_refuses_sends(op, args, ro, jev, sending):
  %Equal.sym(Bool, Policy.sends(op, args), True{}, sending) :
    {String.is_empty(Bool.pick(String, ro && Bool.not(Ops.is_read_only(op)),
      Ops.name(op) ++ " is disabled: MAILBEND_READ_ONLY is set",
      Bool.pick(String, _,
        Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
          "mail_save_draft, or as_draft for a reply or forward",
        Bool.pick(String, Bool.not(jev) && Ops.needs_jev(op),
          Policy.jev_off(Ops.name(op)), "")))) == False{} : Bool}
  pick_nonempty(ro && Bool.not(Ops.is_read_only(op)),
    Ops.name(op) ++ " is disabled: MAILBEND_READ_ONLY is set",
    Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
      "mail_save_draft, or as_draft for a reply or forward",
    append_nonempty(Ops.name(op), " is disabled: MAILBEND_READ_ONLY is set", {==}),
    append_nonempty(Ops.name(op),
      " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
        "mail_save_draft, or as_draft for a reply or forward", {==}))

def Laws.jev_off_refuses_jev_calls(op, args, ro, drafts, needs):
  %Equal.sym(Bool, Ops.needs_jev(op), True{}, needs) :
    {String.is_empty(Bool.pick(String, ro && Bool.not(Ops.is_read_only(op)),
      Ops.name(op) ++ " is disabled: MAILBEND_READ_ONLY is set",
      Bool.pick(String, drafts && Policy.sends(op, args),
        Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
          "mail_save_draft, or as_draft for a reply or forward",
        Bool.pick(String, _, Policy.jev_off(Ops.name(op)), "")))) == False{} : Bool}
  pick_nonempty(ro && Bool.not(Ops.is_read_only(op)),
    Ops.name(op) ++ " is disabled: MAILBEND_READ_ONLY is set",
    Bool.pick(String, drafts && Policy.sends(op, args),
      Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
        "mail_save_draft, or as_draft for a reply or forward", Policy.jev_off(Ops.name(op))),
    append_nonempty(Ops.name(op), " is disabled: MAILBEND_READ_ONLY is set", {==}),
    pick_nonempty(drafts && Policy.sends(op, args),
      Ops.name(op) ++ " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
        "mail_save_draft, or as_draft for a reply or forward", Policy.jev_off(Ops.name(op)),
      append_nonempty(Ops.name(op),
        " would send mail, which MAILBEND_DRAFTS_ONLY forbids: use " ++
          "mail_save_draft, or as_draft for a reply or forward", {==}),
      append_nonempty(Ops.name(op),
        " is disabled: it consults TypeSafe's Jev, and MAILBEND_TYPESAFE is off", {==})))

def Laws.malformed_switch_is_bad(name, value, not_empty, not_zero, not_false, not_one, not_true):
  %Equal.sym(Bool, String.is_empty(value), False{}, not_empty) :
    {Policy.flag_value.if(_ || String.eq(value, "0") || String.eq(String.to_lower(value),
      "false"), String.eq(value, "1") || String.eq(String.to_lower(value), "true"), name) ==
      Policy.FlagBad{name ++ " must be 1, true, 0, false or empty"} : Policy.Flag}
  %Equal.sym(Bool, String.eq(value, "0"), False{}, not_zero) :
    {Policy.flag_value.if(False{} || _ || String.eq(String.to_lower(value), "false"),
      String.eq(value, "1") || String.eq(String.to_lower(value), "true"), name) ==
      Policy.FlagBad{name ++ " must be 1, true, 0, false or empty"} : Policy.Flag}
  %Equal.sym(Bool, String.eq(String.to_lower(value), "false"), False{}, not_false) :
    {Policy.flag_value.if(False{} || False{} || _, String.eq(value,
      "1") || String.eq(String.to_lower(value), "true"), name) ==
      Policy.FlagBad{name ++ " must be 1, true, 0, false or empty"} : Policy.Flag}
  %Equal.sym(Bool, String.eq(value, "1"), False{}, not_one) :
    {Policy.flag_value.if(False{} || False{} || False{}, _ || String.eq(String.to_lower(value),
      "true"), name) ==
      Policy.FlagBad{name ++ " must be 1, true, 0, false or empty"} : Policy.Flag}
  %Equal.sym(Bool, String.eq(String.to_lower(value), "true"), False{}, not_true) :
    {Policy.flag_value.if(False{} || False{} || False{}, False{} || _, name) ==
      Policy.FlagBad{name ++ " must be 1, true, 0, false or empty"} : Policy.Flag}
  {==}


def bind_fails(
  -A: Data,
  -B: Data,
  r: Result<&2, &2, String, A>,
  -f: A -> Result<&2, &2, String, B>,
  p: @x: A -> {Result.is_done(&2, &2, String, B, f(x)) == False{} : Bool}
) -> {Result.is_done(&2, &2, String, B, Result.bind(&2, &2, String, A, B, r, f)) ==
  False{} : Bool}:
  match r:
    case Fail{e}:
      {==}
    case Done{x}:
      p(x)

def Laws.bad_read_only_rejects_config(
  drafts_only, api_key_set, typesafe, content, zero_retention, images, key_file, msg):
  {==}

def Laws.bad_drafts_only_rejects_config(
  read_only, api_key_set, typesafe, content, zero_retention, images, key_file, msg):
  bind_fails(Bool, Policy.Config, Policy.flag_on(read_only),
    ro => Fail{msg},
    ro => {==})

def Laws.bad_typesafe_rejects_config(
  read_only, drafts_only, api_key_set, content, zero_retention, images, key_file, msg):
  bind_fails(Bool, Policy.Config, Policy.flag_on(read_only),
    ro => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(drafts_only), drafts => Result.bind(&2, &2, String, Unit, Policy.Config,
    Policy.checked(Policy.api_key_problem(api_key_set)), key_ok => Fail{msg})),
    ro => bind_fails(Bool, Policy.Config, Policy.flag_on(drafts_only),
    drafts => Result.bind(&2, &2, String, Unit, Policy.Config,
    Policy.checked(Policy.api_key_problem(api_key_set)), key_ok => Fail{msg}),
    drafts => bind_fails(Unit, Policy.Config, Policy.checked(Policy.api_key_problem(api_key_set)),
    key_ok => Fail{msg},
    key_ok => {==})))

def Laws.bad_zero_retention_rejects_config(
  read_only, drafts_only, api_key_set, typesafe, content, images, key_file, msg):
  bind_fails(Bool, Policy.Config, Policy.flag_on(read_only),
    ro => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(drafts_only), drafts => Result.bind(&2, &2, String, Unit, Policy.Config,
    Policy.checked(Policy.api_key_problem(api_key_set)), key_ok => Result.bind(&2, &2, String,
      Bool, Policy.Config,
    Policy.flag_on(typesafe), on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Fail{msg})))),
    ro => bind_fails(Bool, Policy.Config, Policy.flag_on(drafts_only),
    drafts => Result.bind(&2, &2, String, Unit, Policy.Config,
    Policy.checked(Policy.api_key_problem(api_key_set)), key_ok => Result.bind(&2, &2, String,
      Bool, Policy.Config,
    Policy.flag_on(typesafe), on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Fail{msg}))),
    drafts => bind_fails(Unit, Policy.Config, Policy.checked(Policy.api_key_problem(api_key_set)),
    key_ok => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(typesafe), on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Fail{msg})),
    key_ok => bind_fails(Bool, Policy.Config, Policy.flag_on(typesafe),
    on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Fail{msg}),
    on => bind_fails(Jev.Content, Policy.Config, Policy.content_of(content),
    wanted => Fail{msg},
    wanted => {==})))))

# The kernel retains the reusable Content binder here. A direct case split
# avoids passing that continuation through an affine function argument.
def bad_images_attested(
  r: Result<&2, &2, String, Jev.Content>,
  -ro: Bool,
  -drafts: Bool,
  -on: Bool,
  -key_file: String,
  -msg: String
) -> {Result.is_done(&2, &2, String, Policy.Config,
  Result.bind(&2, &2, String, Jev.Content, Policy.Config,
  r, +c => Result.bind(&2, &2, String, Bool, Policy.Config,
  Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
    Policy.Config,
  Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
  Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
    drafts, jev, mode}}))))) == False{} : Bool}:
  match r:
    case Fail{e}:
      {==}
    case Done{c}:
      {==}

def Laws.bad_images_rejects_config(
  read_only, drafts_only, api_key_set, typesafe, content, zero_retention, key_file, msg):
  bind_fails(Bool, Policy.Config, Policy.flag_on(read_only),
    ro => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(drafts_only), drafts => Result.bind(&2, &2, String, Unit, Policy.Config,
    Policy.checked(Policy.api_key_problem(api_key_set)), key_ok => Result.bind(&2, &2, String,
      Bool, Policy.Config,
    Policy.flag_on(typesafe), on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(zero_retention), zr => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.attested(wanted, zr), +c => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
      Policy.Config,
    Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
    Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
      drafts, jev, mode}}))))))))),
    ro => bind_fails(Bool, Policy.Config, Policy.flag_on(drafts_only),
    drafts => Result.bind(&2, &2, String, Unit, Policy.Config,
    Policy.checked(Policy.api_key_problem(api_key_set)), key_ok => Result.bind(&2, &2, String,
      Bool, Policy.Config,
    Policy.flag_on(typesafe), on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(zero_retention), zr => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.attested(wanted, zr), +c => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
      Policy.Config,
    Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
    Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
      drafts, jev, mode}})))))))),
    drafts => bind_fails(Unit, Policy.Config, Policy.checked(Policy.api_key_problem(api_key_set)),
    key_ok => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(typesafe), on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(zero_retention), zr => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.attested(wanted, zr), +c => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
      Policy.Config,
    Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
    Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
      drafts, jev, mode}}))))))),
    key_ok => bind_fails(Bool, Policy.Config, Policy.flag_on(typesafe),
    on => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.content_of(content), wanted => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(zero_retention), zr => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.attested(wanted, zr), +c => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
      Policy.Config,
    Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
    Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
      drafts, jev, mode}})))))),
    on => bind_fails(Jev.Content, Policy.Config, Policy.content_of(content),
    wanted => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(zero_retention), zr => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.attested(wanted, zr), +c => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
      Policy.Config,
    Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
    Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
      drafts, jev, mode}}))))),
    wanted => bind_fails(Bool, Policy.Config, Policy.flag_on(zero_retention),
    zr => Result.bind(&2, &2, String, Jev.Content, Policy.Config,
    Policy.attested(wanted, zr), +c => Result.bind(&2, &2, String, Bool, Policy.Config,
    Policy.flag_on(Policy.FlagBad{msg}), images_on => Result.bind(&2, &2, String, Jev.ImageMode,
      Policy.Config,
    Policy.image_mode(images_on, c), mode => Result.bind(&2, &2, String, Jev.Switch, Policy.Config,
    Policy.jev_switch(on, c, String.starts_with(key_file, "/")), jev => Done{Policy.Config{ro,
      drafts, jev, mode}})))),
    zr => bad_images_attested(Policy.attested(wanted, zr), ro, drafts, on, key_file, msg)))))))

def filtered_membership(
  keep: Bool,
  head: I.Folder,
  -rest: List<&2, I.Folder>,
  -filtered: List<&2, I.Folder>,
  -name: String,
  witness: Laws.listed_selectable(List.filter.put(I.Folder, head, filtered, keep), name),
  lift: Laws.listed_selectable(filtered, name) -> Laws.listed_selectable(rest, name)
) -> Laws.listed_selectable(head <> rest, name):
  match keep head:
    case False{} I.Folder{n, d, attrs}:
      Inr{lift(witness)}
    case True{} I.Folder{n, d, attrs}:
      match witness:
        case Inl{here}:
          Inl{here}
        case Inr{later}:
          Inr{lift(later)}

def candidates_membership(
  fs: List<&2, I.Folder>,
  +attr: String,
  +a: String,
  +b: String,
  +advertised: Bool,
  +name: String,
  witness: Laws.listed_selectable(Policy.role_candidates(fs, attr, a, b, advertised), name)
) -> Laws.listed_selectable(fs, name):
  match fs:
    case Nil{}:
      witness
    case I.Folder{+n, d, +attrs} <> rest:
      filtered_membership(Policy.role_match(advertised, n, attrs, attr, a, b),
        I.Folder{n, d, attrs}, rest, Policy.role_candidates(rest, attr, a, b, advertised),
        name, witness, w => candidates_membership(rest, attr, a, b, advertised, name, w))

def overrides_membership(
  fs: List<&2, I.Folder>,
  +want: String,
  +name: String,
  witness: Laws.listed_selectable(Policy.override_candidates(fs, want), name)
) -> Laws.listed_selectable(fs, name):
  match fs:
    case Nil{}:
      witness
    case I.Folder{+n, d, +attrs} <> rest:
      filtered_membership(I.same_name(n, want), I.Folder{n, d, attrs}, rest,
        Policy.override_candidates(rest, want), name, witness,
        w => overrides_membership(rest, want, name, w))

def unique_membership.if(
  sel: Bool,
  -name: String,
  -delimiter: String,
  -attrs: List<&2, String>,
  selected: {Policy.selectable(attrs) == sel : Bool}
) -> Laws.resolved_in_listing([I.Folder{name, delimiter, attrs}],
  Bool.pick(Maybe<&2, String>, sel, Some{name}, None{})):
  match sel:
    case False{}:
      Unit{}
    case True{}:
      Inl{({==}, selected)}

def unique_membership(fs: List<&2, I.Folder>) ->
  Laws.resolved_in_listing(fs, Policy.unique_folder(fs)):
  match fs:
    case Nil{}:
      Unit{}
    case I.Folder{n, d, attrs} <> Nil{}:
      unique_membership.if(Policy.selectable(attrs), n, d, attrs, {==})
    case h <> j <> rest:
      Unit{}

def resolved_membership(
  role: Maybe<&2, String>,
  -filtered: List<&2, I.Folder>,
  -fs: List<&2, I.Folder>,
  witness: Laws.resolved_in_listing(filtered, role),
  lift: @name: String -> Laws.listed_selectable(filtered, name) ->
    Laws.listed_selectable(fs, name)
) -> Laws.resolved_in_listing(fs, role):
  match role:
    case None{}:
      Unit{}
    case Some{name}:
      lift(name, witness)

def role_membership.if(
  marked: List<&2, I.Folder>,
  +fs: List<&2, I.Folder>,
  +attr: String,
  +a: String,
  +b: String,
  lift: @name: String -> Laws.listed_selectable(marked, name) -> Laws.listed_selectable(fs, name)
) -> Laws.resolved_in_listing(fs, Policy.role_fallback(marked, fs, attr, a, b)):
  match marked:
    case Nil{}:
      resolved_membership(Policy.unique_folder(Policy.role_candidates(fs, attr, a, b, False{})),
        Policy.role_candidates(fs, attr, a, b, False{}), fs,
        unique_membership(Policy.role_candidates(fs, attr, a, b, False{})),
        name => witness => candidates_membership(fs, attr, a, b, False{}, name, witness))
    case +h <> +rest:
      resolved_membership(Policy.unique_folder(h <> rest), h <> rest, fs,
        unique_membership(h <> rest), lift)

def role_membership(+fs: List<&2, I.Folder>, +attr: String, +a: String, +b: String) ->
  Laws.resolved_in_listing(fs, Policy.role(fs, attr, a, b)):
  role_membership.if(Policy.role_candidates(fs, attr, a, b, True{}), fs, attr, a, b,
    name => witness => candidates_membership(fs, attr, a, b, True{}, name, witness))

def named_membership(+fs: List<&2, I.Folder>, +want: String) ->
  Laws.resolved_in_listing(fs, Policy.named_folder(fs, want)):
  resolved_membership(Policy.unique_folder(Policy.override_candidates(fs, want)),
    Policy.override_candidates(fs, want), fs, unique_membership(Policy.override_candidates(fs,
      want)),
    name => witness => overrides_membership(fs, want, name, witness))

def resolved_role_membership.if(
  unset: Bool,
  fs: List<&2, I.Folder>,
  override: String,
  attr: String,
  a: String,
  b: String
) -> Laws.resolved_in_listing(fs, Policy.resolved_role.if(unset, fs, override, attr, a, b)):
  match unset:
    case True{}:
      role_membership(fs, attr, a, b)
    case False{}:
      named_membership(fs, override)

def Laws.resolved_role_names_selectable_folder(fs, override, attr, a, b):
  resolved_role_membership.if(String.is_empty(override), fs, override, attr, a, b)

def Laws.configured_stop_folder_empties_create_plan(plan):
  {==}

def Laws.configured_stop_folder_empties_rename_plan(plan):
  {==}

def Laws.stop_folder_empties_change_plan(folder, plan):
  {==}

def Laws.stop_folder_empties_send_envelope(folder, envelope):
  {==}

def Laws.change_budget_empties_overweight_plan(weight, available, plan, over):
  %Equal.sym(Bool, Nat.is_gt(weight, available), True{}, over) :
    {Policy.admit_change(List<&2, I.Cmd>, Policy.change_budget_problem.if(_), [],
        unit => plan) == [] : List<&2, I.Cmd>}
  {==}

def Laws.over_budget_has_no_login_plan(A, cost, budget, now, charges, plan, over):
  %Equal.sym(Bool, Nat.is_gt(Nat.add(cost, Login.spent(Login.active(now, charges))), budget),
    True{}, over) :
    {Laws.reserved_login_plan(A, Login.admit.if(A, _, plan, Login.active(now, charges),
      unit => Login.refusal(Nat.is_gt(cost, budget), Login.active(now, charges),
        Nat.sub(budget, cost), now))) == None{} : Maybe<&1, A>}
  {==}

# End policy and classifier soundness
def Laws.awaiting_incomplete_is_unknown(valid):
  match valid:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.contact_plans(folder, since, address, uids, uidv):
  ({==}, ({==}, ({==}, {==})))

def Laws.prefix_fits_allowance(s, left):
  ScalarProof.prefix_fits_allowance(s, left)

def Laws.image_bind_count_cap(draws, vs, corpus):
  BindProof.returned_cap(draws, False{}, vs, corpus)

def Laws.image_bind_byte_cap(draws, vs, corpus, exact):
  +draws = draws
  +vs = vs
  +corpus = corpus
  +fs = List.reverse(&2, Image.Fate, BindBudget.accumulator(BindBudget.trace(draws,
    Image.BWalk{vs, corpus, Image.room_new(), []})))
  BindProof.within_equal(BindBudget.used(True{}, fs), BindBudget.exact_used(fs),
    Image.image_request_cap(), BindProof.used_exact(fs, exact),
    BindProof.returned_cap(draws, True{}, vs, corpus))

def Laws.prefix_whole_when_room(s, left, extra, enough):
  ScalarProof.prefix_whole_when_wire_room(s, left, extra, enough)

def brief_item_uid(small: Bool, m: I.Msg, cs: List<&2, Contacts.Contact>,
  allowed: List<&2, String>, me: String)
  -> {Brief.item_uid(Brief.item.small(small, m, cs, allowed, me)) == Brief.uid(m) : U32}:
  match small m:
    case False{} _:
      {==}
    case True{} I.Msg{u, flags, date, size, hs, body, st}:
      {==}

def Laws.brief_preserves_selected_uids(ms, cs, allowed, me):
  match ms:
    case Nil{}:
      {==}
    case +m <> t:
      +cs = cs
      +allowed = allowed
      +me = me
      %Equal.sym(U32, Brief.item_uid(Brief.item(m, cs, allowed, me)), Brief.uid(m),
        brief_item_uid(Brief.headers_small(m), m, cs, allowed, me)) :
        {_ <> Brief.uids(Brief.items(t, cs, allowed, me)) == Brief.uid(m) <> Brief.message_uids(t) : List<&2, U32>}
      Equal.cong(List<&2, U32>, List<&2, U32>, xs => Brief.uid(m) <> xs,
        Brief.uids(Brief.items(t, cs, allowed, me)), Brief.message_uids(t),
        Laws.brief_preserves_selected_uids(t, cs, allowed, me))

def Laws.brief_partitions_selected_uids(ms, cs, allowed, me, uid):
  Equal.cong(List<&2, U32>, Nat, xs => Brief.occurrences(xs, uid),
    Brief.uids(Brief.items(ms, cs, allowed, me)), Brief.message_uids(ms),
    Laws.brief_preserves_selected_uids(ms, cs, allowed, me))

def Laws.brief_plans_write_nothing(folder, checkpoint, since):
  match checkpoint:
    case False{}:
      {==}
    case True{}:
      Laws.get_new_writes_nothing(folder, since)

def Laws.brief_preview_plan_writes_nothing(folder, uids, uidv):
  {==}

def Laws.awaiting_disabled_filters_keep_candidate(n):
  {==}

def Laws.brief_complete_unseen_highwater(after, high, last):
  {==}

def Laws.brief_partial_unseen_prefix(after, high, last):
  {==}

def Laws.brief_arrivals_keep_prefix(since, more, last):
  {==}

def Laws.json_serialized_bytes(j):
  JsonSize.show_bytes(j)


def brief_range_readonly(nonempty: Bool, folder: String, uidv: U32, after: U32, high: U32)
  -> {I.any_writes(Ops.plan_brief_range.if(nonempty, folder, uidv, after, high)) == False{} : Bool}:
  match nonempty:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.brief_range_writes_nothing(folder, uidv, after, high):
  +l = after
  +h = high
  brief_range_readonly(U32.is_lt(l, h), folder, uidv, l, h)

def Laws.brief_range_wire(first, last):
  {==}

def Laws.brief_completed_has_no_continuation(window, folder, uidv, last):
  match window:
    case Brief.ArrivalWindow{s}:
      {==}
    case Brief.UnseenWindow{l, h}:
      {==}

def Laws.brief_unseen_filter_interval(after, high, uid):
  {==}

# Destination UID evidence
# ------------------------

def copyuid_requires_matching_sources.if(
  +same: Bool, -copy: I.CopyUid, -moved: List<&2, U32>,
  equality: {I.copyuid_sources_match(copy, moved) == same : Bool}
) -> {Laws.reported_copyuid_sources(I.checked_copyuid.if(same, copy), moved) == True{} : Bool}:
  match same:
    case False{}:
      {==}
    case True{}:
      equality

def Laws.copyuid_requires_matching_sources(copy, moved):
  copyuid_requires_matching_sources.if(I.copyuid_sources_match(copy, moved), copy, moved, {==})

def Laws.role_move_uses_resolved_destination(mbox, uids, resolved, move, uidplus, uidv):
  ({==}, {==})

# Safe read text
# --------------

def safe_read_text_has_no_hidden_characters.put(
  +hidden: Bool, -c: Char, -tail: String, seen: {Content.safe_hidden(c) == hidden : Bool},
  clean: {Content.has_hidden(Content.safe_text(tail)) == False{} : Bool}
) -> {Content.has_hidden(Content.safe_text.put(hidden, c, Content.safe_text(tail))) == False{} : Bool}:
  match hidden:
    case True{}:
      clean
    case False{}:
      Equal.trans(Bool,
        Content.has_hidden(SCon{c, Content.safe_text(tail)}),
        Content.has_hidden(Content.safe_text(tail)), False{},
        Equal.cong(Bool, Bool, b => b || Content.has_hidden(Content.safe_text(tail)),
          Content.safe_hidden(c), False{}, seen), clean)

def Laws.safe_read_text_has_no_hidden_characters(text):
  match text:
    case SNil{}:
      {==}
    case SCon{+c, +tail}:
      safe_read_text_has_no_hidden_characters.put(Content.safe_hidden(c), c, tail, {==},
        Laws.safe_read_text_has_no_hidden_characters(tail))

def safe_read_count_zero_iff_clean.put(
  +hidden: Bool, -tail: String,
  clean: {Content.count_is_zero(Content.removed_count(tail)) ==
    Bool.not(Content.has_hidden(tail)) : Bool}
) -> {Content.count_is_zero(Content.removed_count.put(hidden, Content.removed_count(tail))) ==
  Bool.not(hidden || Content.has_hidden(tail)) : Bool}:
  match hidden:
    case True{}:
      {==}
    case False{}:
      clean

def Laws.safe_read_count_zero_iff_clean(text):
  match text:
    case SNil{}:
      {==}
    case SCon{c, +tail}:
      safe_read_count_zero_iff_clean.put(Content.safe_hidden(c), tail,
        Laws.safe_read_count_zero_iff_clean(tail))

# Sign-in mail
# ------------

def sensitive_forward_needs_explicit_recipients.if(
  +allowed: Bool, proof: {allowed == False{} : Bool}
) -> {Otp.compose_plan(allowed) == None{} : Maybe<&2, Unit>}:
  %Equal.sym(Bool, allowed, False{}, proof) :
    {Otp.compose_plan(_) == None{} : Maybe<&2, Unit>}
  {==}

def Laws.sensitive_forward_needs_explicit_recipients(allow, recipients, proof):
  sensitive_forward_needs_explicit_recipients.if(Otp.explicitly_allowed(allow, recipients), proof)

def Laws.matched_code_is_replaced(left, c, tail, n, code, rest, cue, leading, out, known):
  {==}

def Laws.mark_script_requires_complete_search(mbox, uids, seen, uidv):
  {==}

def Laws.compact_mutation_uid_boundaries():
  ({==}, {==})

# Inline rule plans
# -----------------

def Laws.rules_preview_has_no_change_plan(matches, folder, folders, move, uidplus, uidv):
  {==}

def rules_searches_write_nothing(-uids: List<&2, U32>, keys: List<&2, I.Key>)
  -> {I.any_writes(Ops.rules_searches(uids, keys)) == False{} : Bool}:
  match keys:
    case Nil{}:
      {==}
    case k <> rest:
      rules_searches_write_nothing(uids, rest)

def Laws.rules_search_writes_nothing(folder, uids, uidv, keys, within):
  match within:
    case None{}:
      rules_searches_write_nothing(uids, keys)
    case Some{enabled}:
      rules_searches_write_nothing(uids, keys)

def Laws.rules_read_writes_nothing(folder, uids, uidv, body):
  {==}

def Laws.rules_read_without_body_fetches_only_headers_and_metadata(folder, uids, uidv):
  {==}

def rules_listing_agrees(fs: List<&2, I.Folder>, -dest: String)
  -> {Ops.rule_listed(fs, dest) == Laws.rules_listed(fs, dest) : Bool}:
  match fs:
    case Nil{}:
      {==}
    case I.Folder{name, delimiter, attrs} <> tail:
      %Equal.sym(Bool, Ops.rule_listed(tail, dest), Laws.rules_listed(tail, dest),
        rules_listing_agrees(tail, dest)) :
        {((I.same_name(name, dest) && Policy.selectable(attrs)) || _) ==
          Laws.rules_listed(I.Folder{name, delimiter, attrs} <> tail, dest) : Bool}
      {==}

def rules_resolved_agrees(roles: List<&2, Maybe<&2, String>>, -dest: String)
  -> {Ops.rule_named(Policy.rule_role_names(roles), dest) == Laws.rules_resolved(roles, dest) : Bool}:
  match roles:
    case Nil{}:
      {==}
    case None{} <> rest:
      rules_resolved_agrees(rest, dest)
    case Some{name} <> rest:
      %Equal.sym(Bool, Ops.rule_named(Policy.rule_role_names(rest), dest),
        Laws.rules_resolved(rest, dest), rules_resolved_agrees(rest, dest)) :
        {(I.same_name(name, dest) || _) == Laws.rules_resolved(Some{name} <> rest, dest) : Bool}
      {==}

def rules_named_filter(keep: Bool, -name: String, -names: List<&2, String>, -dest: String)
  -> {Ops.rule_named(List.filter.put(String, name, names, keep), dest) ==
    ((keep && I.same_name(name, dest)) || Ops.rule_named(names, dest)) : Bool}:
  match keep:
    case False{}:
      {==}
    case True{}:
      {==}

def rules_advertised_agrees(fs: List<&2, I.Folder>, -dest: String)
  -> {Ops.rule_named(Policy.rule_advertised_names(fs), dest) == Laws.rules_advertised(fs, dest) : Bool}:
  match fs:
    case Nil{}:
      {==}
    case I.Folder{name, delim, attrs} <> rest:
      Equal.trans(Bool, Ops.rule_named(Policy.rule_advertised_names(I.Folder{name, delim, attrs} <>
        rest), dest), (Policy.recognized_role(attrs) && I.same_name(name, dest)) ||
        Ops.rule_named(Policy.rule_advertised_names(rest), dest),
        Laws.rules_advertised(I.Folder{name, delim, attrs} <> rest, dest),
        rules_named_filter(Policy.recognized_role(attrs), name, Policy.rule_advertised_names(rest), dest),
        %Equal.sym(Bool, Ops.rule_named(Policy.rule_advertised_names(rest), dest),
          Laws.rules_advertised(rest, dest), rules_advertised_agrees(rest, dest)) :
          {((Policy.recognized_role(attrs) && I.same_name(name, dest)) || _) ==
            Laws.rules_advertised(I.Folder{name, delim, attrs} <> rest, dest) : Bool}
        {==})

def rules_exception_agrees(folders: Policy.Folders, role: Maybe<&2, String>, which: String,
  -rest: List<&2, String>, -dest: String)
  -> {Ops.rule_named(Policy.rule_exception(folders, role, which, rest), dest) ==
    (Laws.rules_role_exception(folders, role, which, dest) || Ops.rule_named(rest, dest)) : Bool}:
  match role:
    case None{}:
      {==}
    case Some{name}:
      rules_named_filter(Policy.rules_special_ok(folders, name, which), name, rest, dest)

def rules_or_false(b: Bool) -> {(b || False{}) == b : Bool}:
  match b:
    case True{}:
      {==}
    case False{}:
      {==}

def rules_exceptions_agree(+folders: Policy.Folders, +archive: Maybe<&2, String>,
  +junk: Maybe<&2, String>, +dest: String)
  -> {Ops.rule_named(Policy.rule_exception(folders, archive, "archive",
      Policy.rule_exception(folders, junk, "junk", [])), dest) ==
    (Laws.rules_role_exception(folders, archive, "archive", dest) ||
      Laws.rules_role_exception(folders, junk, "junk", dest)) : Bool}:
  +tail = Policy.rule_exception(folders, junk, "junk", [])
  +archive_hit = Laws.rules_role_exception(folders, archive, "archive", dest)
  +junk_hit = Laws.rules_role_exception(folders, junk, "junk", dest)
  Equal.trans(Bool, Ops.rule_named(Policy.rule_exception(folders, archive, "archive", tail), dest),
    archive_hit || Ops.rule_named(tail, dest), archive_hit || junk_hit,
    rules_exception_agrees(folders, archive, "archive", tail, dest),
    %Equal.sym(Bool, Ops.rule_named(tail, dest), junk_hit,
      Equal.trans(Bool, Ops.rule_named(tail, dest), junk_hit || False{}, junk_hit,
        rules_exception_agrees(folders, junk, "junk", [], dest), rules_or_false(junk_hit))) :
      {(archive_hit || _) == (archive_hit || junk_hit) : Bool}
    {==})

def rules_destination_agrees(+folder: String, discovered: Policy.Folders, +dest: String)
  -> {Ops.rule_destination(folder, Policy.rule_folders(discovered), dest) ==
    Bool.not(Laws.rules_forbidden(folder, dest, discovered)) : Bool}:
  match discovered:
    case Policy.Folders{+listed, +drafts, +trash, +sent, +junk, +archive}:
      +f : Policy.Folders = Policy.Folders{listed, drafts, trash, sent, junk, archive}
      +roles : List<&2, Maybe<&2, String>> = [drafts, trash, sent, junk, archive]
      +prefix = I.same_name(folder, dest) || I.same_name("INBOX", dest) ||
        Ops.lower_eq(Ops.review_folder(), dest)
      +conventional = Ops.named_in(Policy.conventional_names(), dest)
      +resolved = Laws.rules_resolved(roles, dest)
      +advertised = Laws.rules_advertised(listed, dest)
      +exceptions = Policy.rule_exception(f, archive, "archive", Policy.rule_exception(f, junk, "junk", []))
      +exempt = Laws.rules_role_exception(f, archive, "archive", dest) ||
        Laws.rules_role_exception(f, junk, "junk", dest)
      %Equal.sym(Bool, Ops.rule_named(Policy.rule_role_names(roles), dest), resolved,
        rules_resolved_agrees(roles, dest)) :
        {Bool.not(prefix || ((_ || Ops.rule_named(Policy.rule_advertised_names(listed), dest) ||
            conventional) && Bool.not(Ops.rule_named(exceptions, dest))) ||
          Bool.not(Ops.rule_listed(listed, dest))) == Bool.not(Laws.rules_forbidden(folder, dest, f)) : Bool}
      %Equal.sym(Bool, Ops.rule_named(Policy.rule_advertised_names(listed), dest), advertised,
        rules_advertised_agrees(listed, dest)) :
        {Bool.not(prefix || ((resolved || _ || conventional) && Bool.not(Ops.rule_named(exceptions, dest))) ||
          Bool.not(Ops.rule_listed(listed, dest))) == Bool.not(Laws.rules_forbidden(folder, dest, f)) : Bool}
      %Equal.sym(Bool, Ops.rule_named(exceptions, dest), exempt,
        rules_exceptions_agree(f, archive, junk, dest)) :
        {Bool.not(prefix || ((resolved || advertised || conventional) && Bool.not(_)) ||
          Bool.not(Ops.rule_listed(listed, dest))) == Bool.not(Laws.rules_forbidden(folder, dest, f)) : Bool}
      %Equal.sym(Bool, Ops.rule_listed(listed, dest), Laws.rules_listed(listed, dest),
        rules_listing_agrees(listed, dest)) :
        {Bool.not(prefix || ((resolved || advertised || conventional) && Bool.not(exempt)) ||
          Bool.not(_)) == Bool.not(Laws.rules_forbidden(folder, dest, f)) : Bool}
      {==}

def rules_destination_refused(folder: String, dest: String, discovered: Policy.Folders,
  forbidden: {Laws.rules_forbidden(folder, dest, discovered) == True{} : Bool})
  -> {Ops.rule_destination(folder, Policy.rule_folders(discovered), dest) == False{} : Bool}:
  %Equal.sym(Bool, Ops.rule_destination(folder, Policy.rule_folders(discovered), dest),
    Bool.not(Laws.rules_forbidden(folder, dest, discovered)), rules_destination_agrees(folder, discovered, dest)) :
    {_ == False{} : Bool}
  %Equal.sym(Bool, Laws.rules_forbidden(folder, dest, discovered), True{}, forbidden) :
    {Bool.not(_) == False{} : Bool}
  {==}

def rules_prepend_refusal(before: List<&2, Ops.RuleMatch>, -bad: Ops.RuleMatch,
  -after: List<&2, Ops.RuleMatch>, +folder: String, +folders: Ops.RuleFolders,
  refused: {Ops.rule_destinations(bad <> after, folder, folders) == False{} : Bool})
  -> {Ops.rule_destinations(List.append(&2, Ops.RuleMatch, before, bad <> after),
    folder, folders) == False{} : Bool}:
  match before:
    case Nil{}:
      refused
    case Ops.RuleMatch{_, _, Ops.RuleMove{dest}, _} <> tail:
      %Equal.sym(Bool, Ops.rule_destinations(List.append(&2, Ops.RuleMatch, tail, bad <> after),
        folder, folders), False{}, rules_prepend_refusal(tail, bad, after, folder, folders, refused))
        : {Ops.rule_destination(folder, folders, dest) && _ == False{} : Bool}
      and_false(Ops.rule_destination(folder, folders, dest))
    case Ops.RuleMatch{_, _, Ops.RuleMarkRead{}, _} <> tail:
      rules_prepend_refusal(tail, bad, after, folder, folders, refused)
    case Ops.RuleMatch{_, _, Ops.RuleFlag{}, _} <> tail:
      rules_prepend_refusal(tail, bad, after, folder, folders, refused)

def rules_head_refused(-name: String, -label: String, -uids: List<&2, U32>,
  -after: List<&2, Ops.RuleMatch>, -folder: String, -dest: String, -folders: Ops.RuleFolders,
  refused: {Ops.rule_destination(folder, folders, dest) == False{} : Bool})
  -> {Ops.rule_destinations(Ops.RuleMatch{name, label, Ops.RuleMove{dest}, uids} <> after,
    folder, folders) == False{} : Bool}:
  %Equal.sym(Bool, Ops.rule_destination(folder, folders, dest), False{}, refused) :
    {_ && Ops.rule_destinations(after, folder, folders) == False{} : Bool}
  {==}

def rules_refusal_empties_plan(-matches: List<&2, Ops.RuleMatch>, -folder: String,
  -folders: Ops.RuleFolders, -move: Bool, -uidplus: Bool, -uidv: U32,
  forbidden: {Ops.rule_destinations(matches, folder, folders) == False{} : Bool})
  -> {Ops.plan_rules(False{}, matches, folder, folders, move, uidplus, uidv) == []
    : List<&2, List<&2, I.Cmd>>}:
  %Equal.sym(Bool, Ops.rule_destinations(matches, folder, folders), False{}, forbidden) :
    {Ops.plan_rules.if(_ && Bool.not(Ops.repeats(Ops.rule_uids(matches))),
      matches, folder, move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>}
  {==}

def Laws.rules_forbidden_destinations_have_no_plan(before, after, folder, discovered,
  name, label, dest, uids, move, uidplus, uidv, forbidden):
  +folders = Policy.rule_folders(discovered)
  bad : Ops.RuleMatch = Ops.RuleMatch{name, label, Ops.RuleMove{dest}, uids}
  head = rules_head_refused(name, label, uids, after, folder, dest, folders,
    rules_destination_refused(folder, dest, discovered, forbidden))
  rules_refusal_empties_plan(List.append(&2, Ops.RuleMatch, before, bad <> after), folder,
    folders, move, uidplus, uidv, rules_prepend_refusal(before, bad, after, folder, folders, head))

def rules_example_plan(dest: String) -> List<&2, List<&2, I.Cmd>>:
  discovered = Policy.resolved_folders([
    I.Folder{"INBOX", "/", []},
    I.Folder{"Work", "/", []},
    I.Folder{"Sent", "/", ["\\Sent"]},
    I.Folder{"Outbox", "/", []},
    I.Folder{"Favourite", "/", ["\\Flagged"]},
    I.Folder{"Filed", "/", []},
    I.Folder{"Hidden", "/", ["\\Noselect"]}], "", "", "Outbox", "", "Filed")
  Ops.plan_rules(False{}, [Ops.RuleMatch{"file", "move", Ops.RuleMove{dest}, [1]}],
    "Work", Policy.rule_folders(discovered), True{}, False{}, 42)

def rules_discovered_destinations_example() ->
  ({rules_example_plan("Sent") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("Outbox") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("Favourite") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("inbox") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("Work") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("Missing") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("Hidden") == [] : List<&2, List<&2, I.Cmd>>} &
   {rules_example_plan("Filed") == [Ops.plan_move("Work", [1], "Filed", True{}, False{}, 42)]
     : List<&2, List<&2, I.Cmd>>}):
  ({==}, {==}, {==}, {==}, {==}, {==}, {==}, {==})

def rules_repeated.refuse(safe: Bool, -matches: List<&2, Ops.RuleMatch>, -folder: String,
  -move: Bool, -uidplus: Bool, -uidv: U32)
  -> {Ops.plan_rules.if(safe && False{}, matches, folder, move, uidplus, uidv) == []
    : List<&2, List<&2, I.Cmd>>}:
  match safe:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.rules_repeated_uids_have_no_plan(matches, folder, folders, move, uidplus, uidv,
  repeated):
  %Equal.sym(Bool, Ops.repeats(Ops.rule_uids(matches)), True{}, repeated) :
    {Ops.plan_rules.if(Ops.rule_destinations(matches, folder, folders) && Bool.not(_),
      matches, folder, move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>}
  rules_repeated.refuse(Ops.rule_destinations(matches, folder, folders), matches, folder,
    move, uidplus, uidv)

def Laws.rules_initial_actions_cannot_delete_or_make_folders(action, folder, uids, move, uidplus,
  uidv):
  match action:
    case Ops.RuleMarkRead{}:
      ({==}, {==}, {==})
    case Ops.RuleFlag{}:
      ({==}, {==}, {==})
    case Ops.RuleMove{dest}:
      match move:
        case True{}:
          ({==}, {==}, {==})
        case False{}:
          match uidplus:
            case True{}:
              ({==}, {==}, {==})
            case False{}:
              ({==}, {==}, {==})

def Laws.part_download_guarded(mbox, uid, uidv, section, max):
  {==}

# Clean HTML projection
# ---------------------

def Laws.clean_ledger_charges_whole_span(bucket, size, ledger):
  match bucket ledger:
    case Ledger.TextBytes{} Ledger.Ledger{_, _, _, _, _, _}:
      {==}
    case Ledger.MarkupBytes{} Ledger.Ledger{_, _, _, _, _, _}:
      {==}
    case Ledger.CssBytes{} Ledger.Ledger{_, _, _, _, _, _}:
      {==}
    case Ledger.ScriptBytes{} Ledger.Ledger{_, _, _, _, _, _}:
      {==}
    case Ledger.CommentBytes{} Ledger.Ledger{_, _, _, _, _, _}:
      {==}
    case Ledger.HiddenBytes{} Ledger.Ledger{_, _, _, _, _, _}:
      {==}

def Laws.clean_ledger_hold_carries_span(ledger, pending, width):
  {==}

# Clean folded ranges
# -------------------

def fold_marked_text(m: Fold.Marked) -> String:
  Fold.Marked{text, _} = m
  text

def fold_texts(ms: List<&2, Fold.Marked>) -> List<&2, String>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      fold_marked_text(m) <> fold_texts(t)

def fold_cons_texts(text: String, tail: List<&2, String>, got: List<&2, String>,
  e: {got == tail : List<&2, String>})
  -> {text <> got == text <> tail : List<&2, String>}:
  Equal.cong(List<&2, String>, List<&2, String>, xs => text <> xs, got, tail, e)

def fold_marked_is_line(m: Fold.Mark, l: String) -> {fold_marked_text(Fold.marked(m, l)) == l : String}:
  match m:
    case Fold.Keep{}:
      {==}
    case Fold.Drop{_}:
      {==}

def fold_cons_marked(+m: Fold.Mark, +l: String, +tail: List<&2, String>, +got: List<&2, String>,
  e: {got == tail : List<&2, String>})
  -> {fold_marked_text(Fold.marked(m, l)) <> got == l <> tail : List<&2, String>}:
  Equal.trans(List<&2, String>,
    fold_marked_text(Fold.marked(m, l)) <> got,
    l <> got,
    l <> tail,
    Equal.cong(String, List<&2, String>, x => x <> got, fold_marked_text(Fold.marked(m, l)), l,
      fold_marked_is_line(m, l)),
    fold_cons_texts(l, tail, got, e))

def fold_classify_keeps(lines: List<&2, String>, marks: List<&2, Fold.Mark>)
  -> {fold_texts(Fold.classify.go(lines, marks)) == lines : List<&2, String>}:
  match lines marks:
    case Nil{} _:
      {==}
    case +l <> +t Nil{}:
      Equal.trans(List<&2, String>,
        fold_texts(Fold.classify.go(l <> t, [])),
        l <> fold_texts(Fold.classify.go(t, [])),
        l <> t,
        {==},
        fold_cons_texts(l, t, fold_texts(Fold.classify.go(t, [])), fold_classify_keeps(t, [])))
    case +l <> +t +m <> +rest:
      Equal.trans(List<&2, String>,
        fold_texts(Fold.classify.go(l <> t, m <> rest)),
        fold_marked_text(Fold.marked(m, l)) <> fold_texts(Fold.classify.go(t, rest)),
        l <> t,
        {==},
        fold_cons_marked(m, l, t, fold_texts(Fold.classify.go(t, rest)), fold_classify_keeps(t, rest)))

def fold_force_keeps(ms: List<&2, Fold.Marked>)
  -> {fold_texts(Fold.force_keep(ms)) == fold_texts(ms) : List<&2, String>}:
  match ms:
    case Nil{}:
      {==}
    case Fold.Marked{+text, +mark} <> +t:
      Equal.trans(List<&2, String>,
        fold_texts(Fold.force_keep(Fold.Marked{text, mark} <> t)),
        text <> fold_texts(Fold.force_keep(t)),
        text <> fold_texts(t),
        {==},
        fold_cons_texts(text, fold_texts(t), fold_texts(Fold.force_keep(t)), fold_force_keeps(t)))

def fold_present_keeps(keep: Bool, ms: List<&2, Fold.Marked>)
  -> {fold_texts(Fold.present.if(keep, ms)) == fold_texts(ms) : List<&2, String>}:
  match keep:
    case True{}:
      {==}
    case False{}:
      fold_force_keeps(ms)

def fold_shown_texts(+lines: List<&2, String>, +flowed: Bool, +delsp: Bool)
  -> {fold_texts(Fold.shown(lines, flowed, delsp)) == lines : List<&2, String>}:
  +marks = Fold.analyze(lines, flowed, delsp)
  +ms = Fold.classify.go(lines, marks)
  Equal.trans(List<&2, String>,
    fold_texts(Fold.shown(lines, flowed, delsp)),
    fold_texts(Fold.present.if(Fold.has_body(ms), ms)),
    lines,
    {==},
    Equal.trans(List<&2, String>,
      fold_texts(Fold.present.if(Fold.has_body(ms), ms)),
      fold_texts(ms),
      lines,
      fold_present_keeps(Fold.has_body(ms), ms),
      fold_classify_keeps(lines, marks)))

def fold_zip_keep_step(+text: String, +t: List<&2, Fold.Marked>, tail: Fold.Packed)
  -> {Fold.zip_back(Fold.Marked{text, Fold.Keep{}} <> t, Fold.pack.keep(text, tail)) ==
    text <> Fold.zip_back(t, tail) : List<&2, String>}:
  match tail:
    case Fold.Packed{+kept, +ranges}:
      Equal.trans(List<&2, String>,
        Fold.zip_back(Fold.Marked{text, Fold.Keep{}} <> t,
          Fold.pack.keep(text, Fold.Packed{kept, ranges})),
        text <> Fold.zip_back.go(t, kept, ranges),
        text <> Fold.zip_back(t, Fold.Packed{kept, ranges}),
        {==},
        {==})

def fold_zip_drop_step(+text: String, +k: String, +n: U32, +t: List<&2, Fold.Marked>,
  tail: Fold.Packed)
  -> {Fold.zip_back(Fold.Marked{text, Fold.Drop{k}} <> t,
    Fold.pack.drop(k, n, C.utf8_len(text), tail)) ==
    text <> Fold.zip_back(t, tail) : List<&2, String>}:
  match tail:
    case Fold.Packed{+kept, +ranges}:
      Equal.trans(List<&2, String>,
        Fold.zip_back(Fold.Marked{text, Fold.Drop{k}} <> t,
          Fold.pack.drop(k, n, C.utf8_len(text), Fold.Packed{kept, ranges})),
        text <> Fold.zip_back.go(t, kept, ranges),
        text <> Fold.zip_back(t, Fold.Packed{kept, ranges}),
        {==},
        {==})

def fold_zip_keeps(ms: List<&2, Fold.Marked>, +n: U32)
  -> {Fold.zip_back(ms, Fold.pack(ms, n)) == fold_texts(ms) : List<&2, String>}:
  match ms:
    case Nil{}:
      {==}
    case Fold.Marked{+text, Fold.Keep{}} <> +t:
      Equal.trans(List<&2, String>,
        Fold.zip_back(Fold.Marked{text, Fold.Keep{}} <> t, Fold.pack(Fold.Marked{text, Fold.Keep{}} <> t, n)),
        text <> Fold.zip_back(t, Fold.pack(t, (n + 1 : U32))),
        text <> fold_texts(t),
        Equal.trans(List<&2, String>,
          Fold.zip_back(Fold.Marked{text, Fold.Keep{}} <> t, Fold.pack(Fold.Marked{text, Fold.Keep{}} <> t, n)),
          Fold.zip_back(Fold.Marked{text, Fold.Keep{}} <> t, Fold.pack.keep(text, Fold.pack(t, (n + 1 : U32)))),
          text <> Fold.zip_back(t, Fold.pack(t, (n + 1 : U32))),
          {==},
          fold_zip_keep_step(text, t, Fold.pack(t, (n + 1 : U32)))),
        fold_cons_texts(text, fold_texts(t), Fold.zip_back(t, Fold.pack(t, (n + 1 : U32))),
          fold_zip_keeps(t, (n + 1 : U32))))
    case Fold.Marked{+text, Fold.Drop{+k}} <> +t:
      Equal.trans(List<&2, String>,
        Fold.zip_back(Fold.Marked{text, Fold.Drop{k}} <> t,
          Fold.pack(Fold.Marked{text, Fold.Drop{k}} <> t, n)),
        text <> Fold.zip_back(t, Fold.pack(t, (n + 1 : U32))),
        text <> fold_texts(t),
        Equal.trans(List<&2, String>,
          Fold.zip_back(Fold.Marked{text, Fold.Drop{k}} <> t,
            Fold.pack(Fold.Marked{text, Fold.Drop{k}} <> t, n)),
          Fold.zip_back(Fold.Marked{text, Fold.Drop{k}} <> t,
            Fold.pack.drop(k, n, C.utf8_len(text), Fold.pack(t, (n + 1 : U32)))),
          text <> Fold.zip_back(t, Fold.pack(t, (n + 1 : U32))),
          {==},
          fold_zip_drop_step(text, k, n, t, Fold.pack(t, (n + 1 : U32)))),
        fold_cons_texts(text, fold_texts(t), Fold.zip_back(t, Fold.pack(t, (n + 1 : U32))),
          fold_zip_keeps(t, (n + 1 : U32))))

def fold_reconstructs(+lines: List<&2, String>, +flowed: Bool, +delsp: Bool)
  -> {Fold.reconstruct(lines, flowed, delsp) == lines : List<&2, String>}:
  +s = Fold.shown(lines, flowed, delsp)
  Equal.trans(List<&2, String>,
    Fold.reconstruct(lines, flowed, delsp),
    fold_texts(s),
    lines,
    Equal.trans(List<&2, String>,
      Fold.reconstruct(lines, flowed, delsp),
      Fold.zip_back(s, Fold.pack(s, 1)),
      fold_texts(s),
      {==},
      fold_zip_keeps(s, 1)),
    fold_shown_texts(lines, flowed, delsp))

def Laws.clean_fold_reconstructs(lines, flowed, delsp):
  fold_reconstructs(lines, flowed, delsp)

# Condensed thread elision
# ------------------------
# The sort and merge lemmas in tests/formal/elision-proofs.bend show that
# every hit carries an item from the earlier kept set; the walk keeps a hit's
# item only for a line whose key equals the item's key.

def Laws.thread_elided_lines_were_kept(msgs):
  Elision.elisions_kept_holds(msgs)
