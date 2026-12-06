# MailBend's operations and the IMAP command plans behind them. Tools build
# IMAP commands only through the plan_* defs here, so the laws in LAWS.bend
# (proven in PROOF.bend) are facts about the commands that actually run.

import Base
import ./imap.bend as I
import ./search-cursor.bend as SC

# Operations
# ----------

type Op is Data:
  OProbe{}
  OListFolders{}
  OSearch{}
  OGet{}
  OGetMany{}
  OGetNew{}
  OBrief{}
  ORefresh{}
  OGetThread{}
  OAwaitingReply{}
  OContacts{}
  OCorrespondents{}
  OClassify{}
  OTriage{}
  OApplyRules{}
  OGetAttachment{}
  OMarkRead{}
  OMarkUnread{}
  OFlag{}
  OUnflag{}
  OTag{}
  OUntag{}
  OMove{}
  OArchive{}
  OLabel{}
  OTrash{}
  ODelete{}
  OCreateFolder{}
  ORenameFolder{}
  OSaveDraft{}
  OSend{}
  OReply{}
  OForward{}

# Read-only operations never change the mailbox or send mail, and write
# nothing anywhere: mail_get_attachment reads like mail_get but saves a file,
# so it is not one. mail_classify only asks Jev about messages.
def is_read_only(op: Op) -> Bool:
  match op:
    case OProbe{}:
      True{}
    case OListFolders{}:
      True{}
    case OSearch{}:
      True{}
    case OGet{}:
      True{}
    case OGetMany{}:
      True{}
    case OGetNew{}:
      True{}
    case OBrief{}:
      True{}
    case ORefresh{}:
      True{}
    case OContacts{}:
      True{}
    case OCorrespondents{}:
      True{}
    case OAwaitingReply{}:
      True{}
    case OGetThread{}:
      True{}
    case OClassify{}:
      True{}
    case _:
      False{}

# Destructive operations can lose mail: only permanent deletion.
def is_destructive(op: Op) -> Bool:
  match op:
    case ODelete{}:
      True{}
    case _:
      False{}

# The name of the tool that runs an operation.
def name(op: Op) -> String:
  match op:
    case OProbe{}:
      "mail_probe"
    case OListFolders{}:
      "mail_list_folders"
    case OSearch{}:
      "mail_search"
    case OGet{}:
      "mail_get"
    case OGetMany{}:
      "mail_get_many"
    case OGetNew{}:
      "mail_get_new"
    case OBrief{}:
      "mail_brief"
    case ORefresh{}:
      "mail_refresh"
    case OContacts{}:
      "mail_contacts"
    case OCorrespondents{}:
      "mail_correspondents"
    case OAwaitingReply{}:
      "mail_awaiting_reply"
    case OGetThread{}:
      "mail_get_thread"
    case OClassify{}:
      "mail_classify"
    case OTriage{}:
      "mail_triage"
    case OApplyRules{}:
      "mail_apply_rules"
    case OGetAttachment{}:
      "mail_get_attachment"
    case OMarkRead{}:
      "mail_mark_read"
    case OMarkUnread{}:
      "mail_mark_unread"
    case OFlag{}:
      "mail_flag"
    case OUnflag{}:
      "mail_unflag"
    case OTag{}:
      "mail_tag"
    case OUntag{}:
      "mail_untag"
    case OMove{}:
      "mail_move"
    case OArchive{}:
      "mail_archive"
    case OLabel{}:
      "mail_label"
    case OTrash{}:
      "mail_trash"
    case ODelete{}:
      "mail_delete"
    case OCreateFolder{}:
      "mail_create_folder"
    case ORenameFolder{}:
      "mail_rename_folder"
    case OSaveDraft{}:
      "mail_save_draft"
    case OSend{}:
      "mail_send"
    case OReply{}:
      "mail_reply"
    case OForward{}:
      "mail_forward"

# Every operation, in the order the tools are listed.
def all_ops() -> List<&2, Op>:
  [
    OProbe{},
    OListFolders{},
    OSearch{},
    OGet{},
    OGetMany{},
    OGetNew{},
    OBrief{},
    ORefresh{},
    OGetThread{},
    OAwaitingReply{},
    OContacts{},
    OCorrespondents{},
    OClassify{},
    OTriage{},
    OApplyRules{},
    OGetAttachment{},
    OMarkRead{},
    OMarkUnread{},
    OFlag{},
    OUnflag{},
    OTag{},
    OUntag{},
    OMove{},
    OArchive{},
    OLabel{},
    OTrash{},
    ODelete{},
    OCreateFolder{},
    ORenameFolder{},
    OSaveDraft{},
    OSend{},
    OReply{},
    OForward{}
  ]

# `op`'s name before `rest` when `keep` holds, else just `rest`.
def names_if(keep: Bool, op: Op, rest: List<&2, String>) -> List<&2, String>:
  match keep:
    case True{}:
      name(op) <> rest
    case False{}:
      rest

# The names of the read-only operations among `ops`, in order.
def read_only_names(+ops: List<&2, Op>) -> List<&2, String>:
  match ops:
    case Nil{}:
      []
    case op <> t:
      names_if(is_read_only(op), op, read_only_names(t))

# Whether an operation consults TypeSafe's Jev, so it is listed and runs
# only when MAILBEND_TYPESAFE is on.
def needs_jev(op: Op) -> Bool:
  match op:
    case OClassify{}:
      True{}
    case OTriage{}:
      True{}
    case _:
      False{}

# Whether an operation always sends mail (replies and forwards may not).
def is_send(op: Op) -> Bool:
  match op:
    case OSend{}:
      True{}
    case _:
      False{}

# Whether a configuration lists `op`: read-only mode lists only the
# read-only operations, drafts-only mode hides mail_send, and the Jev
# operations need Jev on.
def listed(+op: Op, ro: Bool, drafts: Bool, jev: Bool) -> Bool:
  Bool.not(ro && Bool.not(is_read_only(op))) && Bool.not(drafts && is_send(op)) &&
    (jev || Bool.not(needs_jev(op)))

# The names of the operations among `ops` that a configuration lists, in
# order.
def listed_names(ops: List<&2, Op>, +ro: Bool, +drafts: Bool, +jev: Bool) -> List<&2, String>:
  match ops:
    case Nil{}:
      []
    case +op <> t:
      names_if(listed(op, ro, drafts, jev), op, listed_names(t, ro, drafts, jev))

# The first operation among `ops` named `n`. The list is short, so the
# search simply walks all of it.
def find_op(ops: List<&2, Op>, +n: String) -> Maybe<&2, Op>:
  match ops:
    case Nil{}:
      None{}
    case +op <> t:
      Bool.pick(Maybe<&2, Op>, String.eq(name(op), n), Some{op}, find_op(t, n))

# The operation whose tool is named `n`, if any.
def from_name(n: String) -> Maybe<&2, Op>:
  find_op(all_ops(), n)

# Read plans
# ----------

# Reads open folders with EXAMINE (read-only) and fetch only with PEEK.

def plan_quota() -> List<&2, I.Cmd>:
  [I.CGetQuotaRoot{"INBOX"}]

# Capabilities and folders.
def plan_probe() -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CList{}]

# Before a change: capabilities, folders, and the folder's UIDVALIDITY
# (EXAMINE, read-only).
def plan_preflight(mbox: String) -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CList{}, I.CExamine{mbox}]

# Capabilities and folders, for listing them.
def plan_folders() -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CList{}]

# Before a folder change: capabilities, folders and which of them are
# subscribed (LSUB, read-only).
def plan_folder_scan() -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CList{}, I.CLsub{}]

# When SPECIAL-USE is advertised, tools explicitly request its attributes
# with this plan, even if ordinary LIST already reports some roles. Providers
# may expose only part of their role information without RETURN (SPECIAL-USE).
def plan_roles() -> List<&2, I.Cmd>:
  [I.CListRoles{}]

def plan_folder_status_roles() -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CExpectCapabilities{[I.CapSpecialUse{}]}, I.CListRoles{}]

def folder_status_commands(names: List<&2, String>, +modseq: Bool) -> List<&2, I.Cmd>:
  match names:
    case Nil{}:
      []
    case name <> t:
      I.CStatus{name, modseq} <> folder_status_commands(t, modseq)

def folder_status_required(fast: Bool, modseq: Bool) -> List<&2, I.Capability>:
  match fast modseq:
    case False{} False{}:
      []
    case False{} True{}:
      [I.CapCondstore{}]
    case True{} False{}:
      [I.CapListStatus{}]
    case True{} True{}:
      [I.CapListStatus{}, I.CapCondstore{}]

def folder_status_guard(required: List<&2, I.Capability>) -> List<&2, I.Cmd>:
  match required:
    case Nil{}:
      []
    case h <> t:
      [I.CExpectCapabilities{h <> t}]

def folder_status_count_commands(fast: Bool, names: List<&2, String>, modseq: Bool)
  -> List<&2, I.Cmd>:
  match fast:
    case True{}:
      [I.CListStatus{modseq}]
    case False{}:
      folder_status_commands(names, modseq)

def plan_folder_status(names: List<&2, String>, +fast: Bool, +modseq: Bool)
  -> List<&2, I.Cmd>:
  match names:
    case Nil{}:
      []
    case name <> t:
      I.CCapability{} <> List.append(&2, I.Cmd,
        folder_status_guard(folder_status_required(fast, modseq)),
        folder_status_count_commands(fast, name <> t, modseq))

def plan_arrival_poll(names: List<&2, String>, fast: Bool) -> List<&2, I.Cmd>:
  match fast:
    case True{}:
      plan_folder_status(names, True{}, False{})
    case False{}:
      I.CCapability{} <> I.CList{} <> folder_status_commands(names, False{})

# The UIDs in `mbox` that match every key.
def plan_search(mbox: String, keys: List<&2, I.Key>) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CSearch{keys}]

# A continuation checks the mailbox incarnation in the search session itself.
# SEARCH still enumerates every match; Bend applies the descending boundary.
def plan_search_page(mbox: String, keys: List<&2, I.Key>, cursor: SC.Cursor)
  -> List<&2, I.Cmd>:
  match cursor:
    case SC.Start{}:
      plan_search(mbox, keys)
    case SC.Continue{uidv, before}:
      [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CSearch{keys}]

def plan_search_capabilities() -> List<&2, I.Cmd>:
  [I.CCapability{}]

def plan_search_within(mbox: String, keys: List<&2, I.Key>, cursor: SC.Cursor, within: Bool)
  -> List<&2, I.Cmd>:
  gate = Bool.pick(I.Capability, within, I.CapWithin{}, I.CapWithoutWithin{})
  I.CCapability{} <> I.CExpectCapabilities{[gate]} <> plan_search_page(mbox, keys, cursor)

def uid_search_caps(gate: I.Capability, within: Maybe<&2, Bool>) -> List<&2, I.Capability>:
  match within:
    case None{}:
      [gate]
    case Some{True{}}:
      [gate, I.CapWithin{}]
    case Some{False{}}:
      [gate, I.CapWithoutWithin{}]

def plan_search_uids(mbox: String, +keys: List<&2, I.Key>, +esearch: Bool,
  within: Maybe<&2, Bool>) -> List<&2, I.Cmd>:
  gate = Bool.pick(I.Capability, esearch, I.CapEsearch{}, I.CapWithoutEsearch{})
  [I.CCapability{}, I.CExpectCapabilities{uid_search_caps(gate, within)}, I.CExamine{mbox},
   Bool.pick(I.Cmd, esearch, I.CSearchUidSet{keys}, I.CSearch{keys})]

# The largest UID, 2^32 - 1.
def max_uid() -> U32:
  4294967295

# No UID follows the largest one, so a checkpoint there only examines the
# folder (for its UIDVALIDITY): since + 1 would wrap to the invalid UID 0.
def plan_new.if(at_end: Bool, mbox: String, since: U32) -> List<&2, I.Cmd>:
  match at_end:
    case True{}:
      [I.CExamine{mbox}]
    case False{}:
      [I.CExamine{mbox}, I.CSearch{[I.KUidFrom{(since + 1 : U32)}]}]

# The UIDs in `mbox` above the checkpoint `since`.
def plan_new(mbox: String, +since: U32) -> List<&2, I.Cmd>:
  plan_new.if(U32.is_eq(since, max_uid()), mbox, since)

def plan_brief(folder: String, checkpoint: Bool, since: U32) -> List<&2, I.Cmd>:
  match checkpoint:
    case True{}:
      plan_new(folder, since)
    case False{}:
      [I.CExamine{folder}]

# Only a nonempty ascending interval may become an IMAP range. Reversed
# ranges match messages in IMAP; they are not an empty-set representation.
def plan_brief_range.if(nonempty: Bool, folder: String, uidv: U32, after: U32, high: U32)
  -> List<&2, I.Cmd>:
  match nonempty:
    case False{}:
      [I.CExamine{folder}, I.CExpect{I.uidv_line(uidv)}]
    case True{}:
      [I.CExamine{folder}, I.CExpect{I.uidv_line(uidv)},
        I.CSearch{[I.KUnseen{}, I.KUndeleted{}, I.KUidRange{(after + 1 : U32), high}]}]

def plan_brief_range(folder: String, uidv: U32, +after: U32, +high: U32)
  -> List<&2, I.Cmd>:
  plan_brief_range.if(U32.is_lt(after, high), folder, uidv, after, high)

def plan_new_now(mbox: String) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}]

# The summaries (flags, date, size, header fields) of `uids`.
def plan_headers(mbox: String, uids: List<&2, U32>) -> List<&2, I.Cmd>:
  [
    I.CExamine{mbox},
    I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}]}
  ]

def sender_header_items(items: List<&2, I.Item>) -> List<&2, I.Item>:
  match items:
    case Nil{}:
      []
    case I.IHeaders{} <> t:
      I.ISenderHeaders{} <> sender_header_items(t)
    case I.IPreviewHeaders{} <> t:
      I.IPreviewSenderHeaders{} <> sender_header_items(t)
    case item <> t:
      item <> sender_header_items(t)

def sender_header_commands(cs: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  match cs:
    case Nil{}:
      []
    case I.CFetch{uids, items} <> t:
      I.CFetch{uids, sender_header_items(items)} <> sender_header_commands(t)
    case c <> t:
      c <> sender_header_commands(t)

# Preserve the read plan and change only its summary field selection when requested.
def plan_sender_headers(needed: Bool, cs: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  match needed:
    case False{}:
      cs
    case True{}:
      sender_header_commands(cs)

# What mail_classify fetches of each message: its summary, its
# BODYSTRUCTURE (for the attachments) and, for `body`, the message itself
# cut at `max` bytes.
def classify_items(body: Bool, max: U32) -> List<&2, I.Item>:
  match body:
    case True{}:
      [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IStructure{}, I.IFull{max}]
    case False{}:
      [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IStructure{}]

# Classifying: capabilities and folders (the category options), then the
# messages of `mbox`, opened with EXAMINE.
def plan_classify(mbox: String, uids: List<&2, U32>, body: Bool, max: U32) -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CList{}, I.CExamine{mbox}, I.CFetch{uids, classify_items(body, max)}]

# One message in full, its body cut at `max` bytes.
def plan_get(mbox: String, uid: U32, max: U32) -> List<&2, I.Cmd>:
  [
    I.CExamine{mbox},
    I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IFull{max}]}
  ]

# An optional mailbox identity is checked in the very session that fetches
# the message. With no identity, keep the existing whole-message plan.
def plan_get_checked(mbox: String, uid: U32, max: U32, uidv: Maybe<&2, U32>)
  -> List<&2, I.Cmd>:
  match uidv:
    case None{}:
      plan_get(mbox, uid, max)
    case Some{v}:
      [I.CExamine{mbox}, I.CExpect{I.uidv_line(v)},
        I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IFull{max}]}]

def plan_get_many(mbox: String, uids: List<&2, U32>, max: U32, uidv: U32)
  -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
    I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IFull{max}]}]

# Identities discovered for read-only multi-folder sessions. A generation
# belongs only to its own folder, never to every folder in a thread.
type ReadIdentity is Data:
  ReadIdentity{folder: String, uidv: U32}

def read_identity.if(found: Bool, v: U32, rest: Maybe<&2, U32>) -> Maybe<&2, U32>:
  match found:
    case True{}:
      Some{v}
    case False{}:
      rest

def read_identity(ids: List<&2, ReadIdentity>, +folder: String) -> Maybe<&2, U32>:
  match ids:
    case Nil{}:
      None{}
    case ReadIdentity{f, v} <> t:
      read_identity.if(I.same_name(f, folder), v, read_identity(t, folder))

def read_expect(v: Maybe<&2, U32>) -> List<&2, I.Cmd>:
  match v:
    case None{}:
      []
    case Some{n}:
      [I.CExpect{I.uidv_line(n)}]

# Insert each known folder's expectation immediately after its EXAMINE.
# With no identities this leaves every command unchanged.
def plan_read_checked(cs: List<&2, I.Cmd>, +ids: List<&2, ReadIdentity>) -> List<&2, I.Cmd>:
  match cs:
    case Nil{}:
      []
    case I.CExamine{+f} <> t:
      I.CExamine{f} <> List.append(&2, I.Cmd, read_expect(read_identity(ids, f)),
        plan_read_checked(t, ids))
    case c <> t:
      c <> plan_read_checked(t, ids)

def plan_headers_checked(mbox: String, uids: List<&2, U32>, uidv: Maybe<&2, U32>)
  -> List<&2, I.Cmd>:
  match uidv:
    case None{}:
      plan_headers(mbox, uids)
    case Some{v}:
      [I.CExamine{mbox}, I.CExpect{I.uidv_line(v)},
        I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}]}]

def rules_body_limit() -> U32:
  262144

def rules_body_items(body: Bool) -> List<&2, I.Item>:
  match body:
    case False{}:
      []
    case True{}:
      [I.IFull{rules_body_limit()}]

def rules_searches(+uids: List<&2, U32>, keys: List<&2, I.Key>) -> List<&2, I.Cmd>:
  match keys:
    case Nil{}:
      []
    case key <> rest:
      I.CSearch{[I.KUids{uids}, key]} <> rules_searches(uids, rest)

def rules_search_guard(within: Maybe<&2, Bool>, searches: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  match within:
    case None{}:
      searches
    case Some{enabled}:
      gate = Bool.pick(I.Capability, enabled, I.CapWithin{}, I.CapWithoutWithin{})
      I.CCapability{} <> I.CExpectCapabilities{[gate]} <> searches

def plan_rules_search(folder: String, uids: List<&2, U32>, uidv: U32, keys: List<&2, I.Key>,
  within: Maybe<&2, Bool>) -> List<&2, I.Cmd>:
  rules_search_guard(within, I.CExamine{folder} <> I.CExpect{I.uidv_line(uidv)} <>
    rules_searches(uids, keys))

def plan_rules_read(folder: String, uids: List<&2, U32>, uidv: U32, body: Bool)
  -> List<&2, I.Cmd>:
  [I.CExamine{folder}, I.CExpect{I.uidv_line(uidv)},
    I.CFetch{uids, I.IUid{} <> I.IFlags{} <> I.ISize{} <>
      I.IAllHeaders{} <> rules_body_items(body)}]

def plan_brief_preview(mbox: String, uids: List<&2, U32>, uidv: U32) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
    I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IPreviewHeaders{}, I.IPreviewText{}]}]

def plan_thread_start(mbox: String, uid: U32, uidv: Maybe<&2, U32>) -> List<&2, I.Cmd>:
  List.append(&2, I.Cmd, plan_headers_checked(mbox, [uid], uidv), plan_probe())

def plan_classify_checked(mbox: String, uids: List<&2, U32>, body: Bool, max: U32,
  uidv: Maybe<&2, U32>) -> List<&2, I.Cmd>:
  match uidv:
    case None{}:
      plan_classify(mbox, uids, body, max)
    case Some{v}:
      [I.CCapability{}, I.CList{}, I.CExamine{mbox}, I.CExpect{I.uidv_line(v)},
        I.CFetch{uids, classify_items(body, max)}]

# Discover metadata without message content. The caller checks UIDVALIDITY;
# the selected read then guards that generation before requesting content.
def plan_parts(mbox: String, uid: U32) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CFetch{[uid], [I.IUid{}, I.IStructure{}]}]

def plan_part.items(
  mbox: String, uid: U32, uidv: U32, section: List<&2, U32>, max: U32, extra: List<&2, I.Item>
) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
    I.CFetch{[uid], I.IUid{} <> I.IFlags{} <> I.IDate{} <> I.ISize{} <> I.IHeaders{} <>
        I.IStructure{} <> I.IPart{section, max} <> extra}]

def plan_part(mbox: String, uid: U32, uidv: U32, section: List<&2, U32>, max: U32)
  -> List<&2, I.Cmd>:
  plan_part.items(mbox, uid, uidv, section, max, [])

def attachment_evidence_limit() -> U32:
  16384

def plan_part_download(mbox: String, uid: U32, uidv: U32, section: List<&2, U32>, max: U32)
  -> List<&2, I.Cmd>:
  plan_part.items(mbox, uid, uidv, section, max, [I.IFull{attachment_evidence_limit()}])

type PartRange is Data:
  PartRange{section: List<&2, U32>, max: U32}

type PartRead is Data:
  PartRead{uid: U32, ranges: List<&2, PartRange>}

def image_read_items(rs: List<&2, PartRange>) -> List<&2, I.Item>:
  match rs:
    case Nil{}:
      []
    case PartRange{section, max} <> t:
      I.IPart{section, max} <> image_read_items(t)

def image_reads(rs: List<&2, PartRead>) -> List<&2, I.Cmd>:
  match rs:
    case Nil{}:
      []
    case PartRead{uid, ranges} <> t:
      I.CFetch{[uid], List.append(&2, I.Item,
        [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IStructure{}],
        image_read_items(ranges))} <> image_reads(t)

def plan_image_round(mbox: String, uidv: U32, reads: List<&2, PartRead>) -> List<&2, I.Cmd>:
  I.CExamine{mbox} <> I.CExpect{I.uidv_line(uidv)} <> image_reads(reads)

# A conversation is read in sessions of several folders each: one searches
# every folder for the thread's message IDs, the next fetches the summaries
# of what it found.

# One UID SEARCH per key, each for undeleted messages only, then `rest`.
def thread_searches(keys: List<&2, I.Key>, rest: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  match keys:
    case Nil{}:
      rest
    case k <> t:
      I.CSearch{[k, I.KUndeleted{}]} <> thread_searches(t, rest)

# Each folder opened with EXAMINE, then searched once per key.
def plan_thread_search(folders: List<&2, String>, +keys: List<&2, I.Key>) -> List<&2, I.Cmd>:
  match folders:
    case Nil{}:
      []
    case mbox <> t:
      I.CExamine{mbox} <> thread_searches(keys, plan_thread_search(t, keys))

def plan_awaiting_sent(sent: String, since: String) -> List<&2, I.Cmd>:
  [I.CExamine{sent}, I.CSearch{[I.KSentSince{since}, I.KUndeleted{}]}]

# Empty since scans the whole stored folder, still with a fetch cap.
def plan_contacts_search(folder: String, +since: String) -> List<&2, I.Cmd>:
  [I.CExamine{folder}, I.CSearch{Bool.pick(List<&2, I.Key>, String.is_empty(since),
    [I.KUndeleted{}], [I.KSince{since}, I.KUndeleted{}])}]

def plan_contact_candidates(folder: String, +address: String) -> List<&2, I.Cmd>:
  [I.CExamine{folder}, I.CSearch{[I.KOr{I.KTo{address},
    I.KOr{I.KCc{address}, I.KHeader{"BCC", address}}}, I.KUndeleted{}]}]

def plan_contacts_headers(folder: String, uids: List<&2, U32>, uidv: U32) -> List<&2, I.Cmd>:
  [I.CExamine{folder}, I.CExpect{I.uidv_line(uidv)},
    I.CFetch{uids, [I.IUid{}, I.IDate{}, I.IContactHeaders{}]}]

# The flags of some messages, read again: the folder opened with EXAMINE,
# then a UID FETCH of FLAGS.
def plan_reread_flags(mbox: String, uids: List<&2, U32>) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CFetch{uids, [I.IUid{}, I.IFlags{}]}]

# Refresh known UIDs in one read-only session. Search after fetching so a
# concurrent removal is absent, while an omitted FETCH is never absence.
def plan_refresh(mbox: String, +uids: List<&2, U32>, uidv: U32) -> List<&2, I.Cmd>:
  [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
   I.CFetch{uids, [I.IUid{}, I.IFlags{}]}, I.CSearch{[I.KUids{uids}]}]

def plan_refresh_delta(mode: I.RefreshMode, mbox: String, +uids: List<&2, U32>, uidv: U32,
  modseq: String) -> List<&2, I.Cmd>:
  match mode:
    case I.Qresync{}:
      [I.CCapability{}, I.CExpectCapabilities{[I.CapQresync{}]}, I.CEnableQresync{},
       I.CExpectEnabledQresync{}, I.CExamineQresync{mbox, uidv, modseq, uids}]
    case I.Condstore{}:
      [I.CCapability{}, I.CExpectCapabilities{[I.CapCondstore{}]}, I.CExamineCondstore{mbox},
       I.CExpectModseqMailbox{uidv}, I.CFetchChanged{uids, modseq}, I.CSearch{[I.KUids{uids}]}]

# Some UIDs in one folder: those to fetch there, or to move there.
type FolderUids is Data:
  FolderUids{mbox: String, uids: List<&2, U32>}

# The summaries of the UIDs in each folder, as plan_headers fetches them.
def plan_thread_headers(found: List<&2, FolderUids>) -> List<&2, I.Cmd>:
  match found:
    case Nil{}:
      []
    case FolderUids{mbox, uids} <> t:
      List.append(&2, I.Cmd, plan_headers(mbox, uids), plan_thread_headers(t))

# One condensed-thread body, read without setting \Seen. An empty cap fetches
# nothing, so a spent byte budget cannot open a message.
def plan_thread_body.if(empty: Bool, mbox: String, uid: U32, uidv: U32, max: U32)
  -> List<&2, I.Cmd>:
  match empty:
    case True{}:
      []
    case False{}:
      [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
        I.CFetch{[uid], [I.IUid{}, I.IFull{max}]}]

def plan_thread_body(mbox: String, uid: U32, uidv: U32, +max: U32) -> List<&2, I.Cmd>:
  plan_thread_body.if(U32.is_zero(max), mbox, uid, uidv, max)

def thread_body_shape(empty: Bool, mbox: String, uid: U32, uidv: U32, max: U32)
  -> List<&2, I.Cmd>:
  plan_thread_body.if(empty, mbox, uid, uidv, max)

# Change plans
# ------------

# Every change to existing messages opens with the same guard, in the same
# session as the change: SELECT, then an expectation that the folder still
# has the caller's UIDVALIDITY (the helper stops the run otherwise, so stale
# UIDs never touch other messages), then a read-only UID SEARCH that reports
# which of the UIDs exist. `changes` follow the guard.
def guarded(
  mbox: String, uids: List<&2, U32>, uidv: U32, changes: List<&2, I.Cmd>
) -> List<&2, I.Cmd>:
  List.append(&2, I.Cmd,
    [I.CSelect{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CSearch{[I.KUids{uids}]}],
    changes)

# Expunging exactly some UIDs needs UIDPLUS (a plain EXPUNGE could remove
# other messages marked \Deleted). With it, the plan first confirms UIDPLUS
# in its own session, before anything is marked; without it, there is no plan.
def with_uidplus(uidplus: Bool, plan: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  match uidplus:
    case True{}:
      I.CCapability{} <> (I.CExpectWord{"UIDPLUS"} <> plan)
    case False{}:
      []

# Marks `uids` \Deleted, then expunges exactly them with UID EXPUNGE.
def delete_uids(+uids: List<&2, U32>) -> List<&2, I.Cmd>:
  [I.CStore{uids, True{}, I.FDeleted{}}, I.CExpunge{uids}]

# Marking read or unread: the guard, then one store of \Seen.
def plan_mark(
  mbox: String, +uids: List<&2, U32>, seen: Bool, uidv: U32
) -> List<&2, I.Cmd>:
  guarded(mbox, uids, uidv, [I.CStore{uids, seen, I.FSeen{}}])

def tag_keyword.if(within_limit: Bool, +keyword: String) -> Bool:
  match within_limit:
    case False{}:
      False{}
    case True{}:
      String.starts_with(String.to_lower(keyword), "$mailbend_") &&
        Bool.not(String.is_empty(String.drop(keyword, 10n))) &&
        I.atom_word(keyword) && Bool.not(String.starts_with(keyword, "\\"))

def tag_keyword(+keyword: String) -> Bool:
  tag_keyword.if(String.is_empty(String.drop(keyword, 64n)), keyword)

def plan_tag.if(
  valid: Bool, mbox: String, +uids: List<&2, U32>, add: Bool, uidv: U32, +keyword: String
) -> List<&2, I.Cmd>:
  match valid:
    case False{}:
      []
    case True{}:
      [I.CSelect{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CExpectPermanentFlag{keyword},
        I.CSearch{[I.KUids{uids}]}, I.CStore{uids, add, I.FKeyword{keyword}},
        I.CFetch{uids, [I.IUid{}, I.IFlags{}]}]

def plan_tag(
  mbox: String, uids: List<&2, U32>, add: Bool, uidv: U32, +keyword: String
) -> List<&2, I.Cmd>:
  plan_tag.if(tag_keyword(keyword), mbox, uids, add, uidv, keyword)

# A flag change: the guard, its `stores`, then a UID FETCH of the flags,
# whose answer shows which flags the server kept.
def plan_flag_stores(
  mbox: String, +uids: List<&2, U32>, stores: List<&2, I.Cmd>, uidv: U32
) -> List<&2, I.Cmd>:
  guarded(mbox, uids, uidv,
    List.append(&2, I.Cmd, stores, [I.CFetch{uids, [I.IUid{}, I.IFlags{}]}]))

# One original, one Answered store, then the exact UID's flag readback.
def plan_answered(mbox: String, +uid: U32, uidv: U32) -> List<&2, I.Cmd>:
  plan_flag_stores(mbox, [uid], [I.CStore{[uid], True{}, I.FAnswered{}}], uidv)

# One store per colour bit, setting or clearing it.
def colour_stores(+uids: List<&2, U32>, bits: I.Bits) -> List<&2, I.Cmd>:
  I.Bits{b0, b1, b2} = bits
  [
    I.CStore{uids, b0, I.FColourBit0{}},
    I.CStore{uids, b1, I.FColourBit1{}},
    I.CStore{uids, b2, I.FColourBit2{}}
  ]

# Flagging with a colour: \Flagged, then each of the colour's bits set or
# cleared, so a recolour leaves no stale bit.
def plan_flag_bits(
  mbox: String, +uids: List<&2, U32>, bits: I.Bits, uidv: U32
) -> List<&2, I.Cmd>:
  plan_flag_stores(mbox, uids,
    I.CStore{uids, True{}, I.FFlagged{}} <> colour_stores(uids, bits), uidv)

# Flagging without a colour stores only \Flagged, so the colour bits a
# message already has stay as they are.
def plan_flag(
  mbox: String, +uids: List<&2, U32>, colour: Maybe<&2, I.Colour>, uidv: U32
) -> List<&2, I.Cmd>:
  match colour:
    case None{}:
      plan_flag_stores(mbox, uids, [I.CStore{uids, True{}, I.FFlagged{}}], uidv)
    case Some{c}:
      plan_flag_bits(mbox, uids, I.colour_bits(c), uidv)

# Unflagging clears \Flagged, then all three colour bits.
def plan_unflag(
  mbox: String, +uids: List<&2, U32>, uidv: U32
) -> List<&2, I.Cmd>:
  plan_flag_stores(mbox, uids,
    I.CStore{uids, False{}, I.FFlagged{}}
      <> colour_stores(uids, I.Bits{False{}, False{}, False{}}),
    uidv)

type FlagStore is Data:
  FlagStore{add: Bool, flags: List<&2, I.Flag>}

def conditional_stores(stores: List<&2, FlagStore>, +uids: List<&2, U32>, +modseq: String)
  -> List<&2, I.Cmd>:
  match stores:
    case Nil{}:
      []
    case FlagStore{add, flags} <> rest:
      I.CStoreConditional{uids, modseq, add, flags} <> conditional_stores(rest, uids, modseq)

def conditional_keyword(keyword: Maybe<&2, String>) -> List<&2, I.Cmd>:
  match keyword:
    case None{}:
      []
    case Some{s}:
      [I.CExpectPermanentFlag{s}]

def plan_conditional_flags(mbox: String, +uids: List<&2, U32>, uidv: U32, modseq: String,
  stores: List<&2, FlagStore>, keyword: Maybe<&2, String>) -> List<&2, I.Cmd>:
  List.append(&2, I.Cmd,
    [I.CCapability{}, I.CExpectCapabilities{[I.CapCondstore{}]},
      I.CSelectCondstore{mbox}, I.CExpectModseqMailbox{uidv}],
    List.append(&2, I.Cmd, conditional_keyword(keyword),
      I.CSearch{[I.KUids{uids}]} <> conditional_stores(stores, uids, modseq)))

# The first session either moves or copies. Only a validated receipt from
# that COPY can supply UIDs to the separate cleanup plan.
def plan_move(
  mbox: String,
  +uids: List<&2, U32>,
  dest: String,
  move: Bool,
  uidplus: Bool,
  uidv: U32
) -> List<&2, I.Cmd>:
  match move:
    case True{}:
      guarded(mbox, uids, uidv, [I.CMove{uids, dest}])
    case False{}:
      with_uidplus(uidplus, guarded(mbox, uids, uidv, [I.CCopy{uids, dest}]))

# Reopen the same source generation before removing any proven copies.
def plan_move_cleanup(mbox: String, uidv: U32, receipt: Maybe<&2, I.CopyUid>)
  -> List<&2, I.Cmd>:
  match receipt:
    case None{}:
      []
    case Some{I.CopyUid{dest_uidv, source, dest}}:
      with_uidplus(True{}, List.append(&2, I.Cmd,
        [I.CSelect{mbox}, I.CExpect{I.uidv_line(uidv)}], delete_uids(source)))

def plan_role_move(
  mbox: String, uids: List<&2, U32>, dest: Maybe<&2, String>, move: Bool, uidplus: Bool, uidv: U32
) -> List<&2, I.Cmd>:
  match dest:
    case None{}:
      []
    case Some{folder}:
      plan_move(mbox, uids, folder, move, uidplus, uidv)

# Trash is a move into the Trash mailbox; it never deletes on its own.
def plan_trash(
  mbox: String,
  uids: List<&2, U32>,
  trash: String,
  move: Bool,
  uidplus: Bool,
  uidv: U32
) -> List<&2, I.Cmd>:
  plan_move(mbox, uids, trash, move, uidplus, uidv)

# The word that confirms a permanent deletion.
def confirm_word() -> String:
  "permanently-delete"

# Permanent deletion of `uids` once `confirm` holds; without it, no plan.
def plan_delete.if(
  confirm: Bool,
  mbox: String,
  +uids: List<&2, U32>,
  uidplus: Bool,
  uidv: U32
) -> List<&2, I.Cmd>:
  match confirm:
    case True{}:
      with_uidplus(uidplus, guarded(mbox, uids, uidv, delete_uids(uids)))
    case False{}:
      []

# Permanent deletion needs the caller's confirmation, exactly the word
# "permanently-delete", and `uidplus`: UIDPLUS (to expunge only these UIDs),
# confirmed again in the deleting session before anything is marked, and an
# expunge that destroys them (see delete_uidplus). Without both there is no
# plan.
def plan_delete(
  mbox: String,
  uids: List<&2, U32>,
  confirm: String,
  uidplus: Bool,
  uidv: U32
) -> List<&2, I.Cmd>:
  plan_delete.if(String.eq(confirm, confirm_word()), mbox, uids, uidplus, uidv)

# Gmail (X-GM-EXT-1) shows labels as folders, and its expunge surely
# destroys a message only in Trash or Spam, the folders with the \Trash or
# \Junk attribute. Anywhere else an expunge removes that folder's label, and
# the account's IMAP settings decide whether the message stays in All Mail.
def expunge_keeps(caps: List<&2, String>, +attrs: List<&2, String>) -> Bool:
  I.has_cap(caps, "X-GM-EXT-1") &&
    Bool.not(I.has_attr(attrs, "\\Trash") || I.has_attr(attrs, "\\Junk"))

# What plan_delete takes as `uidplus`: the server expunges exactly the given
# UIDs (UIDPLUS), and the expunge destroys them, which it may not do in a
# folder where expunge_keeps holds (`kept`).
def delete_uidplus(kept: Bool, caps: List<&2, String>) -> Bool:
  Bool.not(kept) && I.has_cap(caps, "UIDPLUS")

# A label is an iCloud folder, so labelling is moving: every law about
# plan_move holds for it unchanged.
def plan_label(
  mbox: String,
  uids: List<&2, U32>,
  label: String,
  move: Bool,
  uidplus: Bool,
  uidv: U32
) -> List<&2, I.Cmd>:
  plan_move(mbox, uids, label, move, uidplus, uidv)

# Triage plans
# ------------

# mail_triage files each message by at most one move (see Jev.filing): into
# the review folder or into a category folder. The moves into one folder
# are one plan_move, run in a session of its own, so every move law holds
# for each of them. The plan checks the moves itself: if one goes into a
# folder other than the review folder and the categories, into INBOX or a
# reserved (role) folder, or into the folder the messages are in, or a UID
# is in two moves, there is no plan.

# The folder that mail Jev finds safe to delete is moved into, for the user
# to review. Jev never deletes; the folder must already exist.
def review_folder() -> String:
  "To Delete"

# What triage does with a message: move it into the review folder or into
# a category folder, or leave it where it is.
type Action is Data:
  ToReview{}
  ToFolder{folder: String}
  Stay{}

# A message and what filing chose for it.
type Placement is Data:
  Placement{uid: U32, action: Action}

def destination.if(here: Bool, dest: String) -> Maybe<&2, String>:
  match here:
    case True{}:
      None{}
    case False{}:
      Some{dest}

# Where an action moves a message out of `mbox`: None when it stays there.
def destination(+mbox: String, a: Action) -> Maybe<&2, String>:
  match a:
    case ToReview{}:
      destination.if(I.same_name(review_folder(), mbox), review_folder())
    case ToFolder{+folder}:
      destination.if(I.same_name(folder, mbox), folder)
    case Stay{}:
      None{}

def moving.put(
  m: Maybe<&2, String>,
  uid: U32,
  rest: List<&2, FolderUids>
) -> List<&2, FolderUids>:
  match m:
    case Some{dest}:
      FolderUids{dest, [uid]} <> rest
    case None{}:
      rest

# One move of a single message per placement that moves.
def moving(+mbox: String, ps: List<&2, Placement>) -> List<&2, FolderUids>:
  match ps:
    case Nil{}:
      []
    case Placement{uid, a} <> t:
      moving.put(destination(mbox, a), uid, moving(mbox, t))

def folder_of(m: FolderUids) -> String:
  FolderUids{mbox, uids} = m
  mbox

def joined.if(
  same: Bool,
  +dest: String,
  uids: List<&2, U32>,
  next: String,
  more: List<&2, U32>,
  rest: List<&2, FolderUids>
) -> List<&2, FolderUids>:
  match same:
    case True{}:
      FolderUids{dest, List.append(&2, U32, uids, more)} <> rest
    case False{}:
      FolderUids{dest, uids} <> (FolderUids{next, more} <> rest)

# A move put before `ms`, joined to the first of them when it has the same
# folder.
def joined(m: FolderUids, ms: List<&2, FolderUids>) -> List<&2, FolderUids>:
  FolderUids{+dest, uids} = m
  match ms:
    case Nil{}:
      [FolderUids{dest, uids}]
    case FolderUids{+next, more} <> rest:
      joined.if(String.eq(dest, next), dest, uids, next, more, rest)

def grouped(ms: List<&2, FolderUids>) -> List<&2, FolderUids>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      joined(m, grouped(t))

# The moves out of `mbox` that the placements ask for: one per folder, in
# folder order, each with its UIDs in placement order.
def triage_moves(mbox: String, ps: List<&2, Placement>) -> List<&2, FolderUids>:
  grouped(List.sort(~FolderUids, ~(a => b => String.is_le(folder_of(a), folder_of(b))),
    moving(mbox, ps)))

# Whether two names are equal in lower case.
def lower_eq(a: String, b: String) -> Bool:
  String.eq(String.to_lower(a), String.to_lower(b))

# Whether `name` is one of `names`, compared in lower case.
def named_in(names: List<&2, String>, name: String) -> Bool:
  List.contains(~String, ~lower_eq, names, name)

# Whether triage may move mail out of `mbox` into `dest`: never into `mbox`
# itself, nor into INBOX or one of the `reserved` folders (in any case), and
# only into the review folder or one of the categories `cats`.
def triage_dest(
  mbox: String,
  cats: List<&2, String>,
  reserved: List<&2, String>,
  +dest: String
) -> Bool:
  Bool.not(I.same_name(dest, mbox)) &&
    (Bool.not(named_in("INBOX" <> reserved, dest)) &&
      (String.eq(dest, review_folder()) || List.contains(~String, ~String.eq, cats, dest)))

def dests_ok(
  +mbox: String,
  +cats: List<&2, String>,
  +reserved: List<&2, String>,
  ms: List<&2, FolderUids>
) -> Bool:
  match ms:
    case Nil{}:
      True{}
    case FolderUids{dest, uids} <> t:
      triage_dest(mbox, cats, reserved, dest) && dests_ok(mbox, cats, reserved, t)

# The UIDs of each move, in order.
def uids_per_move(ms: List<&2, FolderUids>) -> List<&2, List<&2, U32>>:
  match ms:
    case Nil{}:
      []
    case FolderUids{dest, uids} <> t:
      uids <> uids_per_move(t)

def repeated(xs: List<&2, U32>) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case +x <> +t:
      List.contains(~U32, ~U32.is_eq, t, x) || repeated(t)

# Whether a UID appears twice in the lists, within one or across two.
def repeats(xss: List<&2, List<&2, U32>>) -> Bool:
  repeated(List.concat(&2, U32, xss))

def move_plans(
  +mbox: String,
  ms: List<&2, FolderUids>,
  +move: Bool,
  +uidplus: Bool,
  +uidv: U32
) -> List<&2, List<&2, I.Cmd>>:
  match ms:
    case Nil{}:
      []
    case FolderUids{dest, uids} <> t:
      plan_move(mbox, uids, dest, move, uidplus, uidv) <> move_plans(mbox, t, move, uidplus, uidv)

def plan_triage.if(
  ok: Bool,
  mbox: String,
  ms: List<&2, FolderUids>,
  move: Bool,
  uidplus: Bool,
  uidv: U32
) -> List<&2, List<&2, I.Cmd>>:
  match ok:
    case True{}:
      move_plans(mbox, ms, move, uidplus, uidv)
    case False{}:
      []

# One move plan per move, in order; none at all when a move goes into a
# folder triage may not move into (see triage_dest) or a UID is in two
# moves. `reserved` names the role folders. With neither MOVE nor UIDPLUS
# each plan is empty (see plan_move).
def plan_triage(
  +mbox: String,
  cats: List<&2, String>,
  reserved: List<&2, String>,
  +ms: List<&2, FolderUids>,
  move: Bool,
  uidplus: Bool,
  uidv: U32
) -> List<&2, List<&2, I.Cmd>>:
  plan_triage.if(dests_ok(mbox, cats, reserved, ms) && Bool.not(repeats(uids_per_move(ms))),
    mbox, ms, move, uidplus, uidv)

type RuleAction is Data:
  RuleMove{destination: String}
  RuleMarkRead{}
  RuleFlag{}

type RuleMatch is Data:
  RuleMatch{name: String, action_name: String, action: RuleAction, uids: List<&2, U32>}

type RuleFolders is Data:
  RuleFolders{listed: List<&2, I.Folder>, resolved: List<&2, String>, advertised: List<&2, String>,
    conventional: List<&2, String>, exceptions: List<&2, String>}

def rule_named(names: List<&2, String>, +dest: String) -> Bool:
  match names:
    case Nil{}:
      False{}
    case name <> rest:
      I.same_name(name, dest) || rule_named(rest, dest)

def rule_uids(matches: List<&2, RuleMatch>) -> List<&2, List<&2, U32>>:
  match matches:
    case Nil{}:
      []
    case RuleMatch{_, _, _, uids} <> t:
      uids <> rule_uids(t)

def rule_listed(fs: List<&2, I.Folder>, +dest: String) -> Bool:
  match fs:
    case Nil{}:
      False{}
    case I.Folder{name, _, +attrs} <> t:
      (I.same_name(name, dest) && Bool.not(I.has_attr(attrs, "\\Noselect") ||
        I.has_attr(attrs, "\\NonExistent"))) || rule_listed(t, dest)

def rule_destination(source: String, folders: RuleFolders, +dest: String) -> Bool:
  RuleFolders{listed, resolved, advertised, conventional, exceptions} = folders
  Bool.not((I.same_name(source, dest) || I.same_name("INBOX", dest) ||
    lower_eq(review_folder(), dest)) ||
    ((rule_named(resolved, dest) || rule_named(advertised, dest) || named_in(conventional, dest)) &&
      Bool.not(rule_named(exceptions, dest))) ||
    Bool.not(rule_listed(listed, dest)))

def rule_destinations(matches: List<&2, RuleMatch>, +source: String,
  +folders: RuleFolders) -> Bool:
  match matches:
    case Nil{}:
      True{}
    case RuleMatch{_, _, RuleMove{dest}, _} <> t:
      rule_destination(source, folders, dest) && rule_destinations(t, source, folders)
    case _ <> t:
      rule_destinations(t, source, folders)

def plan_rule_action(action: RuleAction, folder: String, uids: List<&2, U32>,
  move: Bool, uidplus: Bool, uidv: U32) -> List<&2, I.Cmd>:
  match action:
    case RuleMove{dest}:
      plan_move(folder, uids, dest, move, uidplus, uidv)
    case RuleMarkRead{}:
      plan_mark(folder, uids, True{}, uidv)
    case RuleFlag{}:
      plan_flag(folder, uids, None{}, uidv)

def plan_rule_steps(matches: List<&2, RuleMatch>, +folder: String,
  +move: Bool, +uidplus: Bool, +uidv: U32) -> List<&2, List<&2, I.Cmd>>:
  match matches:
    case Nil{}:
      []
    case RuleMatch{_, _, action, uids} <> t:
      plan_rule_action(action, folder, uids, move, uidplus, uidv) <>
        plan_rule_steps(t, folder, move, uidplus, uidv)

def rule_plan_admits(+matches: List<&2, RuleMatch>, folder: String, folders: RuleFolders)
  -> Bool:
  rule_destinations(matches, folder, folders) && Bool.not(repeats(rule_uids(matches)))

def plan_rules.if(admitted: Bool, matches: List<&2, RuleMatch>, folder: String,
  move: Bool, uidplus: Bool, uidv: U32) -> List<&2, List<&2, I.Cmd>>:
  match admitted:
    case False{}:
      []
    case True{}:
      plan_rule_steps(matches, folder, move, uidplus, uidv)

def plan_rules(dry: Bool, +matches: List<&2, RuleMatch>, +folder: String,
  folders: RuleFolders, move: Bool, uidplus: Bool, uidv: U32)
  -> List<&2, List<&2, I.Cmd>>:
  match dry:
    case True{}:
      []
    case False{}:
      plan_rules.if(rule_plan_admits(matches, folder, folders),
        matches, folder, move, uidplus, uidv)

# Saving a draft appends `msg` to `drafts`, marked as a draft and seen.
def plan_draft(drafts: String, msg: String) -> List<&2, I.Cmd>:
  [I.CAppend{drafts, [I.FDraft{}, I.FSeen{}], msg}]

# The copy of a sent message appends `msg` to `sent`, marked seen. The tool
# appends it only after the read-only search plans found no copy there.
def plan_sent_copy(sent: String, msg: String) -> List<&2, I.Cmd>:
  [I.CAppend{sent, [I.FSeen{}], msg}]

# Folder plans
# ------------

# Folder plans touch no message. Each starts with CAPABILITY, which changes
# nothing: once it is answered, a session that dies before the change is
# answered may have made it, and one that dies earlier has not. There is no
# plan that deletes a folder: IMAP has no way to delete a folder only when it
# is empty, and iCloud deletes a folder's messages with it.

# A new folder is subscribed to straight away, so that clients which list
# only subscribed folders still show it.
def plan_create(+mbox: String) -> List<&2, I.Cmd>:
  [I.CCapability{}, I.CCreate{mbox}, I.CSubscribe{mbox}]

# The name a folder of a renamed tree gets: `from` becomes `to`, and a folder
# inside `from` keeps its path below it.
def renamed_to(from: String, to: String, name: String) -> String:
  to ++ String.drop(name, String.length(from))

# SUBSCRIBE of the new name of each moved folder, then `rest`.
def subscribe_moved(
  +from: String, +to: String, moved: List<&2, String>, rest: List<&2, I.Cmd>
) -> List<&2, I.Cmd>:
  match moved:
    case Nil{}:
      rest
    case name <> t:
      I.CSubscribe{renamed_to(from, to, name)}
        <> subscribe_moved(from, to, t, rest)

# UNSUBSCRIBE of the old name of each moved folder.
def unsubscribe_old(moved: List<&2, String>) -> List<&2, I.Cmd>:
  match moved:
    case Nil{}:
      []
    case name <> t:
      I.CUnsubscribe{name} <> unsubscribe_old(t)

# RENAME leaves subscriptions alone (RFC 3501 6.3.5), so each folder that
# moved and was subscribed (`moved`: its old name, inside `from` or `from`
# itself) is subscribed under its new name, and only then are the old names
# dropped: a failure part-way leaves every folder subscribed under at least
# one name.
def plan_rename(
  +from: String, +to: String, +moved: List<&2, String>
) -> List<&2, I.Cmd>:
  subscriptions = subscribe_moved(from, to, moved, unsubscribe_old(moved))
  I.CCapability{} <> (I.CRename{from, to} <> subscriptions)

# Plan classifiers
# ----------------

# What the laws say about plans, as computations over their commands.

# Whether a plan expunges before it has copied anything: the first command
# that copies or destroys mail decides. On its own this says nothing about
# which UIDs were copied; `copied` and `expunged` below let the laws tie the
# expunged set to the copied (or marked) one.
def loses_mail(cs: List<&2, I.Cmd>) -> Bool:
  match cs:
    case Nil{}:
      False{}
    case c <> t:
      +e = I.effect(c)
      +destroys = I.destroys_mail(e)
      Bool.pick(Bool, I.copies_mail(e) || destroys, destroys, loses_mail(t))

# The UIDs of a plan's first UID EXPUNGE, if it has one.
def expunged(cs: List<&2, I.Cmd>) -> Maybe<&2, List<&2, U32>>:
  match cs:
    case Nil{}:
      None{}
    case I.CExpunge{u} <> _:
      Some{u}
    case _ <> t:
      expunged(t)

# The UIDs of a plan's first UID COPY, if it has one.
def copied(cs: List<&2, I.Cmd>) -> Maybe<&2, List<&2, U32>>:
  match cs:
    case Nil{}:
      None{}
    case I.CCopy{u, _} <> _:
      Some{u}
    case _ <> t:
      copied(t)

# The UIDs a plan first marks \Deleted, if any.
def marked_deleted(cs: List<&2, I.Cmd>) -> Maybe<&2, List<&2, U32>>:
  match cs:
    case Nil{}:
      None{}
    case I.CStore{u, True{}, I.FDeleted{}} <> _:
      Some{u}
    case _ <> t:
      marked_deleted(t)

# The commands of a plan that change mail (store, copy, move, expunge,
# append), in order. Unlike the first-match helpers above, it keeps every
# such command, so a law about it also binds any second or later one.
def mail_changes(cs: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  List.filter(~I.Cmd, ~(c => I.changes_mail(I.effect(c))), cs)

# The commands of a plan that change folders (create, rename, subscribe,
# unsubscribe), in order.
def mailbox_changes(cs: List<&2, I.Cmd>) -> List<&2, I.Cmd>:
  List.filter(~I.Cmd, ~(c => I.changes_mailbox(I.effect(c))), cs)

# Whether a flag is \Flagged or one of the colour bits.
def is_flag_or_colour(f: I.Flag) -> Bool:
  match f:
    case I.FFlagged{}:
      True{}
    case I.FColourBit0{}:
      True{}
    case I.FColourBit1{}:
      True{}
    case I.FColourBit2{}:
      True{}
    case _:
      False{}

# Whether every command is a store on \Flagged or a colour bit.
def only_flag_stores(cs: List<&2, I.Cmd>) -> Bool:
  match cs:
    case Nil{}:
      True{}
    case I.CStore{_, _, f} <> t:
      is_flag_or_colour(f) && only_flag_stores(t)
    case _:
      False{}

# Whether `s` starts with `p`. Unlike String.starts_with it looks at `p`
# first, so it decides as soon as a known prefix is matched even when the
# rest of `s` is unknown (which is what the laws about rendering need).
def has_prefix(p: String, s: String) -> Bool:
  match p:
    case SNil{}:
      True{}
    case SCon{c, pt}:
      match s:
        case SNil{}:
          False{}
        case SCon{d, st}:
          Char.is_eq(c, d) && has_prefix(pt, st)

# Whether a rendered fetch item leaves \Seen alone: a BODY.PEEK section or
# pure metadata, BODYSTRUCTURE included (non-PEEK BODY[...] or
# RFC822/RFC822.TEXT would set \Seen).
def peek_safe(+s: String) -> Bool:
  has_prefix("BODY.PEEK[", s) || String.eq(s, "UID") || String.eq(s, "FLAGS")
    || String.eq(s, "INTERNALDATE") || String.eq(s, "RFC822.SIZE")
    || String.eq(s, "BODYSTRUCTURE")

# Whether a plan opens with the UIDVALIDITY guard (after any UIDPLUS check):
# SELECT, then an expectation of the folder's UIDVALIDITY reply.
def pinned(cs: List<&2, I.Cmd>) -> Bool:
  match cs:
    case I.CSelect{_} <> I.CExpect{e} <> _:
      has_prefix("* OK [UIDVALIDITY ", e)
    case I.CCapability{} <> I.CExpectWord{_} <> t:
      pinned(t)
    case _:
      False{}

# The exact UIDVALIDITY line a plan's guard expects: `empty` for no plan at
# all, and "" for a plan that changes messages without the guard.
def pin_line_or(cs: List<&2, I.Cmd>, empty: String) -> String:
  match cs:
    case Nil{}:
      empty
    case I.CSelect{_} <> I.CExpect{e} <> _:
      e
    case I.CCapability{} <> I.CExpectWord{_} <> t:
      pin_line_or(t, "")
    case _:
      ""

# Whether a plan confirms UIDPLUS in its own session before anything else:
# CAPABILITY, then the expectation of the word UIDPLUS.
def checks_uidplus(cs: List<&2, I.Cmd>) -> Bool:
  match cs:
    case I.CCapability{} <> I.CExpectWord{w} <> _:
      String.eq(w, "UIDPLUS")
    case _:
      False{}

# Checks UIDPLUS, or no plan at all (a refused operation sends nothing).
def checks_uidplus_or_empty(cs: List<&2, I.Cmd>) -> Bool:
  match cs:
    case Nil{}:
      True{}
    case _ <> _:
      checks_uidplus(cs)

# Pinned, or no plan at all (a refused operation sends nothing).
def pinned_or_empty(cs: List<&2, I.Cmd>) -> Bool:
  match cs:
    case Nil{}:
      True{}
    case _ <> _:
      pinned(cs)

# What the triage laws say about a list of plans, each run in its own
# session, as computations over their commands. They state each promise on
# their own, never through the plan's own check (triage_dest, repeats), so
# that a broken check fails the proofs instead of proving itself.

# The folder of every UID MOVE and UID COPY of a plan, in order.
def dests(cs: List<&2, I.Cmd>) -> List<&2, String>:
  match cs:
    case Nil{}:
      []
    case I.CMove{u, dest} <> t:
      dest <> dests(t)
    case I.CCopy{u, dest} <> t:
      dest <> dests(t)
    case _ <> t:
      dests(t)

def plans_dests(ps: List<&2, List<&2, I.Cmd>>) -> List<&2, String>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      List.append(&2, String, dests(p), plans_dests(t))

# Whether every folder is the review folder or one of `cats`.
def all_offered(+cats: List<&2, String>, ds: List<&2, String>) -> Bool:
  match ds:
    case Nil{}:
      True{}
    case +d <> t:
      (String.eq(d, review_folder()) || List.contains(~String, ~String.eq, cats, d)) &&
        all_offered(cats, t)

# Whether no folder is one of `names`, compared in lower case.
def none_named(+names: List<&2, String>, ds: List<&2, String>) -> Bool:
  match ds:
    case Nil{}:
      True{}
    case +d <> t:
      Bool.not(List.contains(~String, ~lower_eq, names, d)) && none_named(names, t)

# Whether no folder is exactly `mbox`.
def none_same(+mbox: String, ds: List<&2, String>) -> Bool:
  match ds:
    case Nil{}:
      True{}
    case d <> t:
      Bool.not(String.eq(d, mbox)) && none_same(mbox, t)

# Whether no UID appears twice.
def distinct(xs: List<&2, U32>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case +x <> +t:
      Bool.not(List.contains(~U32, ~U32.is_eq, t, x)) && distinct(t)

# The folder changes of all the plans, in order.
def plans_mailbox_changes(ps: List<&2, List<&2, I.Cmd>>) -> List<&2, I.Cmd>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      List.append(&2, I.Cmd, mailbox_changes(p), plans_mailbox_changes(t))

# The UIDs of every UID MOVE and UID COPY of a plan, in order.
def moved_uids(cs: List<&2, I.Cmd>) -> List<&2, List<&2, U32>>:
  match cs:
    case Nil{}:
      []
    case I.CMove{u, dest} <> t:
      u <> moved_uids(t)
    case I.CCopy{u, dest} <> t:
      u <> moved_uids(t)
    case _ <> t:
      moved_uids(t)

def plans_moved_uids(ps: List<&2, List<&2, I.Cmd>>) -> List<&2, List<&2, U32>>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      List.append(&2, List<&2, U32>, moved_uids(p), plans_moved_uids(t))

# The UIDs of every UID EXPUNGE of a plan, in order.
def expunged_uids(cs: List<&2, I.Cmd>) -> List<&2, List<&2, U32>>:
  match cs:
    case Nil{}:
      []
    case I.CExpunge{u} <> t:
      u <> expunged_uids(t)
    case _ <> t:
      expunged_uids(t)

# The UIDs of every UID COPY of a plan, in order.
def copied_uids(cs: List<&2, I.Cmd>) -> List<&2, List<&2, U32>>:
  match cs:
    case Nil{}:
      []
    case I.CCopy{u, dest} <> t:
      u <> copied_uids(t)
    case _ <> t:
      copied_uids(t)

# Each plan's expunged UIDs, and each plan's copied UIDs.
def plans_expunged(ps: List<&2, List<&2, I.Cmd>>) -> List<&2, List<&2, List<&2, U32>>>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      expunged_uids(p) <> plans_expunged(t)

def plans_copied(ps: List<&2, List<&2, I.Cmd>>) -> List<&2, List<&2, List<&2, U32>>>:
  match ps:
    case Nil{}:
      []
    case p <> t:
      copied_uids(p) <> plans_copied(t)
