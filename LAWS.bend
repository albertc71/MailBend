# MailBend: the safety laws. Each is a claim about the pure command plans
# in src/ops.bend, which are the only way the tools build IMAP commands
# (reads, moves, labels, flags, folders, deletes, Sent copies and triage);
# about the SMTP envelope in src/smtp.bend, which is built only by
# S.outbound, which with an allowlist refuses any recipient it lacks; about
# the tools each configuration lists; or about Jev's policy in
# src/jev.bend: what it sends to TypeSafe, how it reads a missing answer,
# the triage filing table, and the gates, the pure functions through which
# alone the tools reach an SMTP envelope or a delete plan. PROOF.bend proves
# every law, including read-response field selection and fitting.
# The laws also cover clean folded ranges: the kept wire lines and those
# ranges restore the original wire lines. They cover condensed threads too:
# each elided line repeats a line kept in an earlier message. They cover these values, rendering
# and SMTP outcome interpretation;
# "What the proofs cover" in README.md says what is left to tests.

import Base
import ./tests/formal/budget-observers.bend as Budget
import ./tests/formal/budget-bind-observers.bend as BindBudget
import ./tests/formal/budget-wire-observers.bend as WireBudget
import ./src/codec.bend as C
import ./src/json.bend as J
import ./src/imap.bend as I
import ./src/search-cursor.bend as SC
import ./src/search-uids.bend as SearchUids
import ./src/mime.bend as M
import ./src/content-signals.bend as Content
import ./src/sender-auth.bend as Sender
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
import ./src/policy.bend as Policy
import ./src/awaiting.bend as Await
import ./src/thread.bend as AwaitThread

import ./src/response.bend as Response
import ./src/fold.bend as Fold
import ./src/clean-ledger.bend as Ledger

# Tool classes
# ------------

# Reading is read-only, and permanent deletion is not. Exactly thirteen tools
# are read-only (MAILBEND_READ_ONLY allows and lists only them); every other
# tool can change mail, send it, or (mail_get_attachment) write a file.
# mail_classify only asks TypeSafe about messages; mail_triage asks it, then
# moves them. Both are listed only when MAILBEND_TYPESAFE is on.

# LAW: mail_get is read-only
law read_is_read_only:
  {Ops.is_read_only(Ops.OGet{}) == True{} : Bool}

# LAW: mail_search is read-only
law search_is_read_only:
  {Ops.is_read_only(Ops.OSearch{}) == True{} : Bool}

# LAW: mail_delete is not read-only
law delete_is_not_read_only:
  {Ops.is_read_only(Ops.ODelete{}) == False{} : Bool}

# LAW: mail_get_attachment is not read-only: it saves a file
law download_is_not_read_only:
  {Ops.is_read_only(Ops.OGetAttachment{}) == False{} : Bool}

# LAW: mail_trash is not destructive
law trash_is_not_destructive:
  {Ops.is_destructive(Ops.OTrash{}) == False{} : Bool}

# LAW: the read-only tools are exactly these thirteen, in this order
law read_only_tools_are_exactly_thirteen:
  {Ops.read_only_names(Ops.all_ops()) ==
    ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
      "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents", "mail_classify"]
    : List<&2, String>}

# LAW: the tools each configuration lists: with Jev on, every tool; with it
# off, all but mail_classify and mail_triage; drafts-only mode hides
# mail_send; read-only mode lists only the read-only tools, whatever
# drafts-only says
law tools_listed_per_config:
  for drafts: Bool
  ({Ops.listed_names(Ops.all_ops(), False{}, False{}, True{}) ==
      ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
       "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents", "mail_classify", "mail_triage", "mail_apply_rules",
       "mail_get_attachment",
       "mail_mark_read", "mail_mark_unread", "mail_flag", "mail_unflag", "mail_tag", "mail_untag", "mail_move",
       "mail_archive", "mail_label", "mail_trash", "mail_delete", "mail_create_folder", "mail_rename_folder",
       "mail_save_draft", "mail_send", "mail_reply", "mail_forward"] : List<&2, String>} &
   {Ops.listed_names(Ops.all_ops(), False{}, False{}, False{}) ==
      ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
       "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents", "mail_apply_rules", "mail_get_attachment",
       "mail_mark_read", "mail_mark_unread",
       "mail_flag", "mail_unflag", "mail_tag", "mail_untag", "mail_move", "mail_archive", "mail_label", "mail_trash", "mail_delete",
       "mail_create_folder", "mail_rename_folder", "mail_save_draft", "mail_send",
       "mail_reply", "mail_forward"] : List<&2, String>} &
   {Ops.listed_names(Ops.all_ops(), False{}, True{}, True{}) ==
      ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
       "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents", "mail_classify", "mail_triage", "mail_apply_rules",
       "mail_get_attachment",
       "mail_mark_read", "mail_mark_unread", "mail_flag", "mail_unflag", "mail_tag", "mail_untag", "mail_move",
       "mail_archive", "mail_label", "mail_trash", "mail_delete", "mail_create_folder", "mail_rename_folder",
       "mail_save_draft", "mail_reply", "mail_forward"] : List<&2, String>} &
   {Ops.listed_names(Ops.all_ops(), False{}, True{}, False{}) ==
      ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
       "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents", "mail_apply_rules", "mail_get_attachment",
       "mail_mark_read", "mail_mark_unread",
       "mail_flag", "mail_unflag", "mail_tag", "mail_untag", "mail_move", "mail_archive", "mail_label", "mail_trash", "mail_delete",
       "mail_create_folder", "mail_rename_folder", "mail_save_draft", "mail_reply",
       "mail_forward"] : List<&2, String>} &
   {Ops.listed_names(Ops.all_ops(), True{}, drafts, True{}) ==
      ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
       "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents", "mail_classify"] : List<&2, String>} &
   {Ops.listed_names(Ops.all_ops(), True{}, drafts, False{}) ==
      ["mail_probe", "mail_list_folders", "mail_search", "mail_get", "mail_get_many", "mail_get_new", "mail_brief", "mail_refresh",
       "mail_get_thread", "mail_awaiting_reply", "mail_contacts", "mail_correspondents"] : List<&2, String>})

# LAW: every operation's tool name resolves back to that operation.
law from_name_inverts_name:
  for op: Ops.Op
  {Ops.from_name(Ops.name(op)) == Some{op} : Maybe<&2, Ops.Op>}

# Read plans
# ----------

# Read plans open mailboxes with EXAMINE, fetch with BODY.PEEK and never
# change anything: for every mailbox, UID, size, key list and checkpoint.

# LAW: the quota plan writes nothing
law plan_quota_writes_nothing:
  {I.any_writes(Ops.plan_quota()) == False{} : Bool}

# LAW: the probe plan writes nothing
law probe_writes_nothing:
  {I.any_writes(Ops.plan_probe()) == False{} : Bool}

# LAW: the folder-list plan writes nothing
law folders_write_nothing:
  {I.any_writes(Ops.plan_folders()) == False{} : Bool}

# LAW: the special-use role plan writes nothing
law roles_write_nothing:
  {I.any_writes(Ops.plan_roles()) == False{} : Bool}

# LAW: folder status commands and their finite capability gate have no mail effect.
law folder_status_effects:
  for name: String
  for modseq: Bool
  for required: List<&2, I.Capability>
  {(I.effect(I.CStatus{name, modseq}),
    (I.effect(I.CListStatus{modseq}), I.effect(I.CExpectCapabilities{required}))) ==
    (I.ENone{}, (I.ENone{}, I.ENone{})) : I.Effect & (I.Effect & I.Effect)}

# LAW: role discovery checks SPECIAL-USE in the same session before its LIST.
law folder_status_roles_exact:
  {Ops.plan_folder_status_roles() ==
    [I.CCapability{}, I.CExpectCapabilities{[I.CapSpecialUse{}]}, I.CListRoles{}] : List<&2, I.Cmd>}

# LAW: the empty status scope opens no session and sends no command.
law folder_status_empty_exact:
  for fast: Bool
  for modseq: Bool
  {Ops.plan_folder_status([], fast, modseq) == [] : List<&2, I.Cmd>}

# LAW: the status batch has no commands for an empty mailbox list.
law folder_status_commands_empty:
  for modseq: Bool
  {Ops.folder_status_commands([], modseq) == [] : List<&2, I.Cmd>}

# LAW: each supplied mailbox adds exactly one STATUS before the remaining mailbox batch.
law folder_status_commands_exact:
  for name: String
  for rest: List<&2, String>
  for modseq: Bool
  {Ops.folder_status_commands(name <> rest, modseq) ==
    I.CStatus{name, modseq} <> Ops.folder_status_commands(rest, modseq) : List<&2, I.Cmd>}

# LAW: a nonempty fast plan has one LIST-STATUS after the exact capability conjunction.
law folder_status_fast_exact:
  for name: String
  for rest: List<&2, String>
  for modseq: Bool
  {Ops.plan_folder_status(name <> rest, True{}, modseq) ==
    [I.CCapability{}, I.CExpectCapabilities{Bool.pick(List<&2, I.Capability>, modseq,
      [I.CapListStatus{}, I.CapCondstore{}], [I.CapListStatus{}])}, I.CListStatus{modseq}] : List<&2, I.Cmd>}

# LAW: the fallback sends CAPABILITY, only the required CONDSTORE gate, then the fixed mailbox batch.
law folder_status_fallback_exact:
  for name: String
  for rest: List<&2, String>
  for modseq: Bool
  {Ops.plan_folder_status(name <> rest, False{}, modseq) ==
    I.CCapability{} <> List.append(&2, I.Cmd,
      Bool.pick(List<&2, I.Cmd>, modseq, [I.CExpectCapabilities{[I.CapCondstore{}]}], []),
      Ops.folder_status_commands(name <> rest, modseq)) : List<&2, I.Cmd>}

# LAW: STATUS renders the caller's encoded mailbox and exactly the fixed status items.
law folder_status_render_exact:
  for name: String
  for modseq: Bool
  {I.cmd_str(I.CStatus{name, modseq}) == "STATUS " ++ I.mailbox(name) ++
    " (MESSAGES UNSEEN UIDNEXT UIDVALIDITY" ++ Bool.pick(String, modseq, " HIGHESTMODSEQ", "") ++ ")" : String}

# LAW: LIST-STATUS renders only the fixed wildcard and status items.
law folder_list_status_render_exact:
  for modseq: Bool
  {I.cmd_str(I.CListStatus{modseq}) == "LIST \"\" \"*\" RETURN (STATUS (MESSAGES UNSEEN UIDNEXT UIDVALIDITY" ++
    Bool.pick(String, modseq, " HIGHESTMODSEQ", "") ++ "))" : String}

# LAW: a capability conjunction consumes no wire tag and retains its exact token order.
law folder_status_gate_render_exact:
  {I.script([I.CCapability{}, I.CExpectCapabilities{[I.CapListStatus{}, I.CapCondstore{}]},
    I.CListStatus{True{}}]) ==
    "a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS CONDSTORE\r\na2 LIST \"\" \"*\" RETURN (STATUS (MESSAGES UNSEEN UIDNEXT UIDVALIDITY HIGHESTMODSEQ))\r\n" : String}

# LAW: every overview plan contains only nonwriting commands.
law folder_status_writes_nothing:
  for names: List<&2, String>
  for fast: Bool
  for modseq: Bool
  {I.any_writes(Ops.plan_folder_status(names, fast, modseq)) == False{} : Bool}

# LAW: arrival polling uses read-only LIST-STATUS or LIST and named STATUS.
law arrival_poll_writes_nothing:
  for names: List<&2, String>
  for fast: Bool
  {I.any_writes(Ops.plan_arrival_poll(names, fast)) == False{} : Bool}

# LAW: the scan before a folder change writes nothing
law folder_scan_writes_nothing:
  {I.any_writes(Ops.plan_folder_scan()) == False{} : Bool}

# LAW: for every mailbox and keys, the search plan writes nothing
law search_writes_nothing:
  for mbox: String
  for keys: List<&2, I.Key>
  {I.any_writes(Ops.plan_search(mbox, keys)) == False{} : Bool}

# LAW: metadata discovery and selected section reads never change mail.
law parts_write_nothing:
  for mbox: String
  for uid: U32
  {I.any_writes(Ops.plan_parts(mbox, uid)) == False{} : Bool}

law part_writes_nothing:
  for mbox: String
  for uid: U32
  for uidv: U32
  for section: List<&2, U32>
  for max: U32
  {I.any_writes(Ops.plan_part(mbox, uid, uidv, section, max)) == False{} : Bool}

# LAW: a selected read checks the discovered generation before requesting
# the exact UID and numeric section; it also refetches the metadata.
law part_guarded:
  for mbox: String
  for uid: U32
  for uidv: U32
  for section: List<&2, U32>
  for max: U32
  {Ops.plan_part(mbox, uid, uidv, section, max) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
      I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{},
        I.IStructure{}, I.IPart{section, max}]}] : List<&2, I.Cmd>}

# LAW: a round pins the folder before its exact per-message selected reads.
law image_round_guarded:
  for mbox: String
  for uidv: U32
  for reads: List<&2, Ops.PartRead>
  {Ops.plan_image_round(mbox, uidv, reads) ==
    I.CExamine{mbox} <> I.CExpect{I.uidv_line(uidv)} <> Ops.image_reads(reads)
    : List<&2, I.Cmd>}

law image_round_fetch_empty:
  {Ops.image_reads([]) == [] : List<&2, I.Cmd>}

law image_round_fetch_exact:
  for uid: U32
  for ranges: List<&2, Ops.PartRange>
  for rest: List<&2, Ops.PartRead>
  {Ops.image_reads(Ops.PartRead{uid, ranges} <> rest) ==
    I.CFetch{[uid], List.append(&2, I.Item,
      [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IStructure{}],
      Ops.image_read_items(ranges))} <> Ops.image_reads(rest) : List<&2, I.Cmd>}

law image_round_section_empty:
  {Ops.image_read_items([]) == [] : List<&2, I.Item>}

law image_round_section_exact:
  for section: List<&2, U32>
  for max: U32
  for rest: List<&2, Ops.PartRange>
  {Ops.image_read_items(Ops.PartRange{section, max} <> rest) ==
    I.IPart{section, max} <> Ops.image_read_items(rest) : List<&2, I.Item>}

# A concrete classifier witness, not a universal statement about all plans.
# Keep its proof before the recursive image proof to reject a lost tail
# for a false equality, rather than only an incompatible induction term.
law any_writes_after_read:
  {I.any_writes([I.CExamine{"INBOX"}, I.CSelect{"INBOX"}]) == True{} : Bool}

law image_round_writes_nothing:
  for mbox: String
  for uidv: U32
  for reads: List<&2, Ops.PartRead>
  {I.any_writes(Ops.plan_image_round(mbox, uidv, reads)) == False{} : Bool}

# LAW: every search page is read-only, including its UIDVALIDITY expectation.
law search_page_writes_nothing:
  for mbox: String
  for keys: List<&2, I.Key>
  for cursor: SC.Cursor
  {I.any_writes(Ops.plan_search_page(mbox, keys, cursor)) == False{} : Bool}

# LAW: capability discovery for relative search writes nothing.
law search_capability_discovery_writes_nothing:
  {I.any_writes(Ops.plan_search_capabilities()) == False{} : Bool}

# LAW: relative search writes nothing with or without WITHIN.
law search_within_writes_nothing:
  for mbox: String
  for keys: List<&2, I.Key>
  for cursor: SC.Cursor
  for within: Bool
  {I.any_writes(Ops.plan_search_within(mbox, keys, cursor, within)) == False{} : Bool}

# LAW: a WITHIN search verifies the capability in its own session before opening the folder.
law search_within_checks_capability_first:
  for mbox: String
  for keys: List<&2, I.Key>
  for cursor: SC.Cursor
  {Ops.plan_search_within(mbox, keys, cursor, True{}) ==
    I.CCapability{} <> I.CExpectCapabilities{[I.CapWithin{}]} <>
      Ops.plan_search_page(mbox, keys, cursor) : List<&2, I.Cmd>}

# LAW: a date fallback verifies WITHIN is absent before opening the folder.
law search_fallback_checks_capability_first:
  for mbox: String
  for keys: List<&2, I.Key>
  for cursor: SC.Cursor
  {Ops.plan_search_within(mbox, keys, cursor, False{}) ==
    I.CCapability{} <> I.CExpectCapabilities{[I.CapWithoutWithin{}]} <>
      Ops.plan_search_page(mbox, keys, cursor) : List<&2, I.Cmd>}

# LAW: every search page starts by opening the folder read-only.
law search_page_examines:
  for mbox: String
  for keys: List<&2, I.Key>
  for cursor: SC.Cursor
  {Ops.has_prefix("a1 EXAMINE ", I.script(Ops.plan_search_page(mbox, keys, cursor))) ==
    True{} : Bool}

# LAW: continuation searches pin UIDVALIDITY before searching with the unchanged keys.
law search_continuation_pins_identity:
  for mbox: String
  for keys: List<&2, I.Key>
  for uidv: U32
  for before: U32
  {Ops.plan_search_page(mbox, keys, SC.Continue{uidv, before}) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CSearch{keys}] : List<&2, I.Cmd>}

# LAW: for every mailbox, UID and size limit, the get plan writes nothing
law get_writes_nothing:
  for mbox: String
  for uid: U32
  for max: U32
  {I.any_writes(Ops.plan_get(mbox, uid, max)) == False{} : Bool}

# LAW: the optional identity guard never makes a whole-message read write.
law get_checked_writes_nothing:
  for mbox: String
  for uid: U32
  for max: U32
  for uidv: Maybe<&2, U32>
  {I.any_writes(Ops.plan_get_checked(mbox, uid, max, uidv)) == False{} : Bool}

# LAW: a batch of whole-message prefixes never changes mail.
law get_many_writes_nothing:
  for mbox: String
  for uids: List<&2, U32>
  for max: U32
  for uidv: U32
  {I.any_writes(Ops.plan_get_many(mbox, uids, max, uidv)) == False{} : Bool}

# LAW: a batch checks the mailbox identity before its only FETCH command.
law get_many_pins_identity:
  for mbox: String
  for uids: List<&2, U32>
  for max: U32
  for uidv: U32
  {Ops.plan_get_many(mbox, uids, max, uidv) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
     I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IFull{max}]}]
    : List<&2, I.Cmd>}

# LAW: a supplied identity is checked after EXAMINE and before the exact
# UID's full-message PEEK fetch; omitting it preserves the original plan.
law get_checked_pins_identity:
  for mbox: String
  for uid: U32
  for max: U32
  for uidv: U32
  {Ops.plan_get_checked(mbox, uid, max, Some{uidv}) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
      I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}, I.IFull{max}]}]
    : List<&2, I.Cmd>}

law get_checked_without_identity_unchanged:
  for mbox: String
  for uid: U32
  for max: U32
  {Ops.plan_get_checked(mbox, uid, max, None{}) == Ops.plan_get(mbox, uid, max)
    : List<&2, I.Cmd>}

# LAW: for every mailbox and UIDs, the headers plan writes nothing
law headers_write_nothing:
  for mbox: String
  for uids: List<&2, U32>
  {I.any_writes(Ops.plan_headers(mbox, uids)) == False{} : Bool}

# LAW: for every mailbox and UID set, neither search summaries nor their discovery writes mail
law search_headers_write_nothing:
  for mbox: String
  for uids: List<&2, U32>
  {(I.any_writes(Ops.plan_headers(mbox, uids)) || I.any_writes(Ops.plan_folders())) ==
    False{} : Bool}

# LAW: for every mailbox, the preflight before a change writes nothing
law preflight_writes_nothing:
  for mbox: String
  {I.any_writes(Ops.plan_preflight(mbox)) == False{} : Bool}

# LAW: for every mailbox and checkpoint, the get-new plan writes nothing,
# the largest UID included
law get_new_writes_nothing:
  for mbox: String
  for since: U32
  {I.any_writes(Ops.plan_new(mbox, since)) == False{} : Bool}

# LAW: taking a current-end checkpoint only examines the folder, without
# searching, fetching messages, selecting for writes, or changing mail.
law get_new_now_examines_only:
  for mbox: String
  {Ops.plan_new_now(mbox) == [I.CExamine{mbox}] : List<&2, I.Cmd>}

# LAW: refresh is read-only, pins identity before reading UIDs, and uses
# only metadata FETCH followed by a caller-bounded UID SEARCH.
law refresh_plan:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  ({I.any_writes(Ops.plan_refresh(mbox, uids, uidv)) == False{} : Bool} &
   {Ops.plan_refresh(mbox, uids, uidv) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
     I.CFetch{uids, [I.IUid{}, I.IFlags{}]}, I.CSearch{[I.KUids{uids}]}]
    : List<&2, I.Cmd>})

# LAW: QRESYNC refresh checks the capability and ENABLE acknowledgement before
# a read-only EXAMINE carrying the expected UIDVALIDITY and exact UID set.
law refresh_qresync_plan:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  for modseq: String
  ({I.any_writes(Ops.plan_refresh_delta(I.Qresync{}, mbox, uids, uidv, modseq)) == False{} : Bool} &
   {Ops.plan_refresh_delta(I.Qresync{}, mbox, uids, uidv, modseq) ==
    [I.CCapability{}, I.CExpectCapabilities{[I.CapQresync{}]}, I.CEnableQresync{},
     I.CExpectEnabledQresync{}, I.CExamineQresync{mbox, uidv, modseq, uids}] : List<&2, I.Cmd>})

# LAW: CONDSTORE refresh requires persistent mod-sequences and the expected
# mailbox identity before reading any UIDs.
law refresh_condstore_plan:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  for modseq: String
  ({I.any_writes(Ops.plan_refresh_delta(I.Condstore{}, mbox, uids, uidv, modseq)) == False{} : Bool} &
   {Ops.plan_refresh_delta(I.Condstore{}, mbox, uids, uidv, modseq) ==
    [I.CCapability{}, I.CExpectCapabilities{[I.CapCondstore{}]}, I.CExamineCondstore{mbox},
     I.CExpectModseqMailbox{uidv}, I.CFetchChanged{uids, modseq}, I.CSearch{[I.KUids{uids}]}]
     : List<&2, I.Cmd>})

# LAW: ENABLE sends exactly the QRESYNC extension name.
law refresh_enable_wire:
  {I.cmd_str(I.CEnableQresync{}) == "ENABLE QRESYNC" : String}

# LAW: QRESYNC opens the caller's mailbox read-only with the exact identity and UID set.
law refresh_qresync_wire:
  for mbox: String
  for uidv: U32
  for modseq: String
  for uids: List<&2, U32>
  {I.cmd_str(I.CExamineQresync{mbox, uidv, modseq, uids}) ==
    "EXAMINE " ++ I.mailbox(mbox) ++ " (QRESYNC (" ++ U32.show(uidv) ++ " " ++
      I.modseq_wire(modseq) ++ " " ++ I.uid_set(uids) ++ "))" : String}

# LAW: CONDSTORE opens the caller's mailbox read-only.
law refresh_condstore_wire:
  for mbox: String
  {I.cmd_str(I.CExamineCondstore{mbox}) == "EXAMINE " ++ I.mailbox(mbox) ++ " (CONDSTORE)" : String}

# LAW: CHANGEDSINCE fetches only FLAGS for the exact caller UIDs.
law refresh_changed_wire:
  for uids: List<&2, U32>
  for modseq: String
  {I.cmd_str(I.CFetchChanged{uids, modseq}) ==
    "UID FETCH " ++ I.uid_set(uids) ++ " (FLAGS) (CHANGEDSINCE " ++ I.modseq_wire(modseq) ++ ")" : String}

# LAW: a thread seed and its folder discovery never change mail.
law thread_start_writes_nothing:
  for mbox: String
  for uid: U32
  for uidv: Maybe<&2, U32>
  {I.any_writes(Ops.plan_thread_start(mbox, uid, uidv)) == False{} : Bool}

# LAW: a checked thread start guards its exact folder and UID before discovery.
law thread_start_checked_exact:
  for mbox: String
  for uid: U32
  for uidv: U32
  {Ops.plan_thread_start(mbox, uid, Some{uidv}) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
      I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}]},
      I.CCapability{}, I.CList{}] : List<&2, I.Cmd>}

# LAW: an unchecked thread start fetches its exact seed before discovery.
law thread_start_unchecked_exact:
  for mbox: String
  for uid: U32
  {Ops.plan_thread_start(mbox, uid, None{}) ==
    [I.CExamine{mbox},
      I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}]},
      I.CCapability{}, I.CList{}] : List<&2, I.Cmd>}

# LAW: for every folder list, key list and UIDs per folder, the plans that
# read a thread write nothing
law thread_plans_write_nothing:
  for folders: List<&2, String>
  for keys: List<&2, I.Key>
  for found: List<&2, Ops.FolderUids>
  {Bool.or(
    I.any_writes(Ops.plan_thread_search(folders, keys)),
    I.any_writes(Ops.plan_thread_headers(found))) == False{} : Bool}

# LAW: a condensed-thread body fetch writes nothing, including when the cap
# is empty and the plan fetches nothing.
law thread_body_writes_nothing:
  for mbox: String
  for uid: U32
  for uidv: U32
  for max: U32
  {I.any_writes(Ops.plan_thread_body(mbox, uid, uidv, max)) == False{} : Bool}

# LAW: a zero body cap fetches nothing.
law thread_body_empty_fetches_nothing:
  for mbox: String
  for uid: U32
  for uidv: U32
  for max: U32
  {Ops.plan_thread_body.if(True{}, mbox, uid, uidv, max) == [] : List<&2, I.Cmd>}

# LAW: a nonzero condensed-thread body fetch examines the mailbox, checks its
# identity, and peeks the body. It never uses a write fetch.
law thread_body_peeks:
  for mbox: String
  for uid: U32
  for uidv: U32
  for max: U32
  {Ops.plan_thread_body.if(False{}, mbox, uid, uidv, max) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
      I.CFetch{[uid], [I.IUid{}, I.IFull{max}]}] : List<&2, I.Cmd>}

# LAW: awaiting reply Sent selection never writes.
law awaiting_sent_writes_nothing:
  for sent: String
  for since: String
  {I.any_writes(Ops.plan_awaiting_sent(sent, since)) == False{} : Bool}

# LAW: for every mailbox and UIDs, reading their flags again writes nothing
law reread_flags_writes_nothing:
  for mbox: String
  for uids: List<&2, U32>
  {I.any_writes(Ops.plan_reread_flags(mbox, uids)) == False{} : Bool}

# LAW: for every mailbox, UIDs, content and size limit, the classify plan
# writes nothing
law classify_writes_nothing:
  for mbox: String
  for uids: List<&2, U32>
  for body: Bool
  for max: U32
  {I.any_writes(Ops.plan_classify(mbox, uids, body, max)) == False{} : Bool}

# LAW: optional identities preserve legacy plans; supplied identities precede
# the exact requested header/classification fetch in the same read-only session.
law checked_headers_pin_identity:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  {Ops.plan_headers_checked(mbox, uids, Some{uidv}) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
     I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{}]}]
    : List<&2, I.Cmd>}

law checked_classify_pin_identity:
  for mbox: String
  for uids: List<&2, U32>
  for body: Bool
  for max: U32
  for uidv: U32
  {Ops.plan_classify_checked(mbox, uids, body, max, Some{uidv}) ==
    [I.CCapability{}, I.CList{}, I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
     I.CFetch{uids, Ops.classify_items(body, max)}] : List<&2, I.Cmd>}

law checked_reads_without_identity_unchanged:
  for mbox: String
  for uids: List<&2, U32>
  for body: Bool
  for max: U32
  ({Ops.plan_headers_checked(mbox, uids, None{}) == Ops.plan_headers(mbox, uids)
    : List<&2, I.Cmd>} &
   {Ops.plan_classify_checked(mbox, uids, body, max, None{}) ==
    Ops.plan_classify(mbox, uids, body, max) : List<&2, I.Cmd>})

law checked_read_expectation:
  for uidv: U32
  {Ops.read_expect(Some{uidv}) == [I.CExpect{I.uidv_line(uidv)}] : List<&2, I.Cmd>}

law checked_read_session_order:
  for mbox: String
  for rest: List<&2, I.Cmd>
  for ids: List<&2, Ops.ReadIdentity>
  {Ops.plan_read_checked(I.CExamine{mbox} <> rest, ids) ==
    I.CExamine{mbox} <> List.append(&2, I.Cmd,
      Ops.read_expect(Ops.read_identity(ids, mbox)), Ops.plan_read_checked(rest, ids))
    : List<&2, I.Cmd>}

# LAW: inserting read expectations never adds a mailbox write, for any plan.
law checked_read_preserves_writes:
  for cs: List<&2, I.Cmd>
  for +ids: List<&2, Ops.ReadIdentity>
  {I.any_writes(Ops.plan_read_checked(cs, ids)) == I.any_writes(cs) : Bool}

law checked_read_without_identities_unchanged:
  for cs: List<&2, I.Cmd>
  {Ops.plan_read_checked(cs, []) == cs : List<&2, I.Cmd>}

law checked_headers_write_nothing:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: Maybe<&2, U32>
  {I.any_writes(Ops.plan_headers_checked(mbox, uids, uidv)) == False{} : Bool}

law checked_classify_writes_nothing:
  for mbox: String
  for uids: List<&2, U32>
  for body: Bool
  for max: U32
  for uidv: Maybe<&2, U32>
  {I.any_writes(Ops.plan_classify_checked(mbox, uids, body, max, uidv)) == False{} : Bool}

# Read rendering
# --------------

# What reaches the wire: read plans open the folder with EXAMINE, and every
# fetch item renders as BODY.PEEK or metadata, so no read can set \Seen.

# LAW: an EXAMINE command renders as EXAMINE
law examine_renders_examine:
  for mbox: String
  {Ops.has_prefix("EXAMINE ", I.cmd_str(I.CExamine{mbox})) == True{} : Bool}

# LAW: the search script's first command is EXAMINE
law search_script_examines:
  for mbox: String
  for keys: List<&2, I.Key>
  {Ops.has_prefix("a1 EXAMINE ", I.script(Ops.plan_search(mbox, keys))) ==
    True{} : Bool}

# LAW: the get script's first command is EXAMINE
law get_script_examines:
  for mbox: String
  for uid: U32
  for max: U32
  {Ops.has_prefix("a1 EXAMINE ", I.script(Ops.plan_get(mbox, uid, max))) ==
    True{} : Bool}

# LAW: every fetch item renders as BODY.PEEK or metadata
law fetch_items_never_set_seen:
  for item: I.Item
  {Ops.peek_safe(I.item_str(item)) == True{} : Bool}

# LAW: summary headers render only the exact read-only header section.
law search_headers_render_exactly:
  {I.item_str(I.IHeaders{}) ==
    "BODY.PEEK[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO " ++
      "REFERENCES LIST-ID LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST " ++
      "AUTO-SUBMITTED PRECEDENCE)]" : String}

# LAW: explicitly requested sender headers render only the exact expanded section.
law search_sender_headers_render_exactly:
  {I.item_str(I.ISenderHeaders{}) ==
    "BODY.PEEK[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO " ++
      "REFERENCES LIST-ID LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST " ++
      "AUTO-SUBMITTED PRECEDENCE RECEIVED AUTHENTICATION-RESULTS)]" : String}

# LAW: with sender headers off, the planned commands are exactly the original commands.
law sender_headers_off_preserves_plan:
  for cs: List<&2, I.Cmd>
  {Ops.plan_sender_headers(False{}, cs) == cs : List<&2, I.Cmd>}

# LAW: a result from an unconfigured or different authentication service contributes no verdict.
law sender_auth_requires_configured_service:
  for +configured: String
  for +claimed: String
  for report: Sender.Auth
  for denied: {String.eq(configured, claimed) == False{} : Bool}
  {Sender.gate(configured, claimed, report) == Sender.unverified() : Sender.Auth}

# LAW: no authentication service is trusted when the setting is empty.
law sender_auth_without_config_is_unverified:
  for claimed: String
  for report: Sender.Auth
  {Sender.gate("", claimed, report) == Sender.unverified() : Sender.Auth}

# LAW: an empty configuration leaves every verdict unverified for any outer header block.
law sender_auth_headers_without_config_are_unverified:
  for hs: List<&2, M.Hdr>
  {Sender.auth("", hs) == Sender.unverified() : Sender.Auth}

law brief_preview_items_render_exactly:
  {I.items_str([I.IPreviewHeaders{}, I.IPreviewText{}]) ==
    "BODY.PEEK[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO " ++
      "REFERENCES LIST-ID LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST AUTO-SUBMITTED PRECEDENCE " ++
      "CONTENT-TYPE CONTENT-TRANSFER-ENCODING CONTENT-DISPOSITION)] BODY.PEEK[TEXT]<0.4096>" : String}

# LAW: with sender evidence requested, a brief preview adds only the two trace fields.
law brief_preview_sender_items_render_exactly:
  {I.items_str(Ops.sender_header_items([I.IPreviewHeaders{}, I.IPreviewText{}])) ==
    "BODY.PEEK[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO " ++
      "REFERENCES LIST-ID LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST AUTO-SUBMITTED PRECEDENCE " ++
      "CONTENT-TYPE CONTENT-TRANSFER-ENCODING CONTENT-DISPOSITION " ++
      "RECEIVED AUTHENTICATION-RESULTS)] BODY.PEEK[TEXT]<0.4096>" : String}

# LAW: a full-message read renders exactly its caller's byte bound, with no suffix command.
law full_fetch_renders_exactly:
  for max: U32
  {I.item_str(I.IFull{max}) == "BODY.PEEK[]<0." ++ U32.show(max) ++ ">" : String}

# LAW: the ANSWERED search key renders exactly its fixed IMAP atom.
law search_answered_renders_exactly:
  {I.key_str(I.KAnswered{}) == "ANSWERED" : String}

# LAW: the UNANSWERED search key renders exactly its fixed IMAP atom.
law search_unanswered_renders_exactly:
  {I.key_str(I.KUnanswered{}) == "UNANSWERED" : String}

# LAW: the DRAFT search key renders exactly its fixed IMAP atom.
law search_draft_renders_exactly:
  {I.key_str(I.KDraft{}) == "DRAFT" : String}

# LAW: the UNDRAFT search key renders exactly its fixed IMAP atom.
law search_undraft_renders_exactly:
  {I.key_str(I.KUndraft{}) == "UNDRAFT" : String}

# LAW: KEYWORD search renders exactly the caller's keyword with its fixed key.
law search_keyword_renders_exactly:
  for word: String
  {I.key_str(I.KKeyword{word}) == "KEYWORD " ++ word : String}

# LAW: UNKEYWORD search renders exactly the caller's keyword with its fixed key.
law search_unkeyword_renders_exactly:
  for word: String
  {I.key_str(I.KUnkeyword{word}) == "UNKEYWORD " ++ word : String}

# Marking and flagging
# --------------------

# Marking read/unread only touches \Seen. Flagging and unflagging touch only
# \Flagged and the colour bits. Neither marks \Deleted or expunges. Each
# flag law states the flag plan (with or without a colour), then the unflag
# plan.

# LAW: the keyword validator admits only an IMAP atom with the case-insensitive
# $MailBend_ prefix, a nonempty suffix and no system-flag prefix.
law tag_keyword_namespace:
  for keyword: String
  for accepted: {Ops.tag_keyword(keyword) == True{} : Bool}
  {(String.starts_with(String.to_lower(keyword), "$mailbend_") &&
    Bool.not(String.is_empty(String.drop(keyword, 10n))) &&
    I.atom_word(keyword) && Bool.not(String.starts_with(keyword, "\\"))) == True{} : Bool}

# LAW: tagging returns an empty plan on a validator refusal. On acceptance it
# stores just that keyword after checking the caller's UIDVALIDITY and server permission.
law tag_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for add: Bool
  for uidv: U32
  for keyword: String
  {Ops.plan_tag(mbox, uids, add, uidv, keyword) ==
    Bool.pick(List<&2, I.Cmd>, Ops.tag_keyword(keyword),
      [I.CSelect{mbox}, I.CExpect{I.uidv_line(uidv)}, I.CExpectPermanentFlag{keyword},
        I.CSearch{[I.KUids{uids}]}, I.CStore{uids, add, I.FKeyword{keyword}},
        I.CFetch{uids, [I.IUid{}, I.IFlags{}]}], []) : List<&2, I.Cmd>}

# LAW: tagging emits neither an explicit Deleted flag command nor an expunge.
law tag_never_deletes:
  for mbox: String
  for uids: List<&2, U32>
  for add: Bool
  for uidv: U32
  for keyword: String
  {Bool.or(I.any_marks_deleted(Ops.plan_tag(mbox, uids, add, uidv, keyword)),
    I.any_expunges(Ops.plan_tag(mbox, uids, add, uidv, keyword))) == False{} : Bool}

# LAW: marking never marks \Deleted and never expunges
law mark_never_deletes:
  for mbox: String
  for uids: List<&2, U32>
  for seen: Bool
  for uidv: U32
  {Bool.or(
    I.any_marks_deleted(Ops.plan_mark(mbox, uids, seen, uidv)),
    I.any_expunges(Ops.plan_mark(mbox, uids, seen, uidv))) == False{} : Bool}

# LAW: flagging and unflagging never mark \Deleted and never expunge
law flag_never_deletes:
  for mbox: String
  for uids: List<&2, U32>
  for colour: Maybe<&2, I.Colour>
  for uidv: U32
  ({Bool.or(
      I.any_marks_deleted(Ops.plan_flag(mbox, uids, colour, uidv)),
      I.any_expunges(Ops.plan_flag(mbox, uids, colour, uidv))) == False{} : Bool} &
   {Bool.or(
      I.any_marks_deleted(Ops.plan_unflag(mbox, uids, uidv)),
      I.any_expunges(Ops.plan_unflag(mbox, uids, uidv))) == False{} : Bool})

# LAW: the accepted-reply follow-up pins one original and adds only Answered.
law answered_plan_exact:
  for folder: String
  for uid: U32
  for uidv: U32
  {Ops.plan_answered(folder, uid, uidv) == [
    I.CSelect{folder}, I.CExpect{I.uidv_line(uidv)}, I.CSearch{[I.KUids{[uid]}]},
    I.CStore{[uid], True{}, I.FAnswered{}}, I.CFetch{[uid], [I.IUid{}, I.IFlags{}]}
  ] : List<&2, I.Cmd>}

# LAW: the only mail change is one Answered store on the caller's original UID.
law answered_changes_only_original:
  for folder: String
  for uid: U32
  for uidv: U32
  {Ops.mail_changes(Ops.plan_answered(folder, uid, uidv)) ==
    [I.CStore{[uid], True{}, I.FAnswered{}}] : List<&2, I.Cmd>}

# LAW: marking read or unread changes mail only by one store of the
# caller's Seen value, for exactly the caller's UIDs; no other flag changes.
law mark_changes_only_seen:
  for mbox: String
  for uids: List<&2, U32>
  for seen: Bool
  for uidv: U32
  {Ops.mail_changes(Ops.plan_mark(mbox, uids, seen, uidv)) ==
    [I.CStore{uids, seen, I.FSeen{}}] : List<&2, I.Cmd>}

# LAW: every store that flagging and unflagging make is on \Flagged or a
# colour bit
law flag_changes_only_flag_and_colour:
  for mbox: String
  for uids: List<&2, U32>
  for colour: Maybe<&2, I.Colour>
  for uidv: U32
  ({Ops.only_flag_stores(Ops.mail_changes(Ops.plan_flag(mbox, uids, colour, uidv))) ==
      True{} : Bool} &
   {Ops.only_flag_stores(Ops.mail_changes(Ops.plan_unflag(mbox, uids, uidv))) ==
      True{} : Bool})

# LAW: flagging changes exactly what was asked, in order: without a colour,
# one store adding \Flagged (the colour bits stay as they are); with a
# colour, \Flagged, then each colour bit added or removed as colour_bits
# gives it
law flag_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for colour: I.Colour
  for b0: Bool
  for b1: Bool
  for b2: Bool
  for uidv: U32
  ({Ops.mail_changes(Ops.plan_flag(mbox, uids, None{}, uidv)) ==
      [I.CStore{uids, True{}, I.FFlagged{}}] : List<&2, I.Cmd>} &
   ({I.colour_bits(colour) == I.Bits{b0, b1, b2} : I.Bits} ->
    {Ops.mail_changes(Ops.plan_flag(mbox, uids, Some{colour}, uidv)) == [
      I.CStore{uids, True{}, I.FFlagged{}},
      I.CStore{uids, b0, I.FColourBit0{}},
      I.CStore{uids, b1, I.FColourBit1{}},
      I.CStore{uids, b2, I.FColourBit2{}}
    ] : List<&2, I.Cmd>}))

# LAW: unflagging removes \Flagged, then all three colour bits
law unflag_clears_flag_and_colour:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  {Ops.mail_changes(Ops.plan_unflag(mbox, uids, uidv)) == [
    I.CStore{uids, False{}, I.FFlagged{}},
    I.CStore{uids, False{}, I.FColourBit0{}},
    I.CStore{uids, False{}, I.FColourBit1{}},
    I.CStore{uids, False{}, I.FColourBit2{}}
  ] : List<&2, I.Cmd>}

# Moving, trashing and deleting
# -----------------------------

# Moving and trashing never lose mail: whatever the server capabilities, no
# message is expunged before it has been copied.
#
# A move or trash plan's first UID EXPUNGE names the same UIDs as its first
# UID COPY, and a delete plan's first UID EXPUNGE names the same UIDs as its
# first \Deleted store; with the confirmation and UIDPLUS those are the
# caller's UIDs. Only the first matching commands are compared: on their own
# these laws do not bind move/trash's \Deleted store or any later command.
# The *_changes_exactly laws close that gap.
#
# Every command that changes mail, in order, is exactly this: UID MOVE of the
# caller's UIDs; or, without MOVE but with UIDPLUS, one UID COPY. The
# separate cleanup plan requires a COPYUID receipt and removes only its source
# UIDs. A confirmed delete with UIDPLUS uses one \Deleted store and one UID
# EXPUNGE of the caller's UIDs.
#
# Plans that expunge confirm UIDPLUS in their own session before marking
# anything \Deleted, so a session without it never leaves marked messages.

# LAW: a move plan never expunges before it has copied
law move_never_loses_mail:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.loses_mail(Ops.plan_move(mbox, uids, dest, move, uidplus, uidv)) ==
    False{} : Bool}

# LAW: a trash plan never expunges before it has copied
law trash_never_loses_mail:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.loses_mail(Ops.plan_trash(mbox, uids, trash, move, uidplus, uidv)) ==
    False{} : Bool}

# LAW: the first move session never expunges
law move_first_session_never_expunges:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.expunged(Ops.plan_move(mbox, uids, dest, move, uidplus, uidv)) ==
    None{} : Maybe<&2, List<&2, U32>>}

# LAW: the first trash session never expunges
law trash_first_session_never_expunges:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.expunged(Ops.plan_trash(mbox, uids, trash, move, uidplus, uidv)) ==
    None{} : Maybe<&2, List<&2, U32>>}

# LAW: a cleanup without a COPYUID receipt sends no commands
law move_cleanup_without_receipt:
  for mbox: String
  for uidv: U32
  {Ops.plan_move_cleanup(mbox, uidv, None{}) == [] : List<&2, I.Cmd>}

# LAW: cleanup rechecks UIDPLUS and the source UIDVALIDITY, then flags and
# expunges exactly the source UIDs from the COPYUID receipt
law move_cleanup_receipt_only:
  for mbox: String
  for uidv: U32
  for dest_uidv: U32
  for sources: List<&2, U32>
  for targets: List<&2, U32>
  {Ops.plan_move_cleanup(mbox, uidv, Some{I.CopyUid{dest_uidv, sources, targets}}) ==
    [I.CCapability{}, I.CExpectWord{"UIDPLUS"}, I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)}, I.CStore{sources, True{}, I.FDeleted{}},
      I.CExpunge{sources}] : List<&2, I.Cmd>}

# LAW: a delete plan's first UID EXPUNGE names its first \Deleted store's
# UIDs
law delete_expunges_only_marked:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for uidplus: Bool
  for uidv: U32
  {Ops.expunged(Ops.plan_delete(mbox, uids, confirm, uidplus, uidv)) ==
    Ops.marked_deleted(Ops.plan_delete(mbox, uids, confirm, uidplus, uidv))
    : Maybe<&2, List<&2, U32>>}

# LAW: a confirmed delete with UIDPLUS expunges exactly the caller's UIDs
law delete_expunges_given_uids:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  {Ops.expunged(Ops.plan_delete(mbox, uids, Ops.confirm_word(), True{}, uidv)) ==
    Some{uids} : Maybe<&2, List<&2, U32>>}

# LAW: with MOVE, a move changes mail only by one UID MOVE
law move_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for uidplus: Bool
  for uidv: U32
  {Ops.mail_changes(Ops.plan_move(mbox, uids, dest, True{}, uidplus, uidv)) ==
    [I.CMove{uids, dest}] : List<&2, I.Cmd>}

# LAW: without MOVE but with UIDPLUS, a move changes mail only by one UID
# COPY in the first session
law copy_move_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for uidv: U32
  {Ops.mail_changes(Ops.plan_move(mbox, uids, dest, False{}, True{}, uidv)) ==
    [I.CCopy{uids, dest}]
    : List<&2, I.Cmd>}

# LAW: with MOVE, trashing changes mail only by one UID MOVE
law trash_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for uidplus: Bool
  for uidv: U32
  {Ops.mail_changes(Ops.plan_trash(mbox, uids, trash, True{}, uidplus, uidv)) ==
    [I.CMove{uids, trash}] : List<&2, I.Cmd>}

# LAW: without MOVE but with UIDPLUS, trashing changes mail only by one UID
# COPY in the first session
law copy_trash_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for uidv: U32
  {Ops.mail_changes(Ops.plan_trash(mbox, uids, trash, False{}, True{}, uidv)) ==
    [I.CCopy{uids, trash}]
    : List<&2, I.Cmd>}

# LAW: a confirmed delete with UIDPLUS changes mail only by one \Deleted
# store and one UID EXPUNGE, both of the caller's UIDs
law delete_changes_exactly:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  {Ops.mail_changes(Ops.plan_delete(mbox, uids, Ops.confirm_word(), True{}, uidv)) ==
    [I.CStore{uids, True{}, I.FDeleted{}}, I.CExpunge{uids}] : List<&2, I.Cmd>}

# LAW: expunging always renders as UID EXPUNGE, never a plain EXPUNGE
law expunge_renders_uid_expunge:
  for uids: List<&2, U32>
  {Ops.has_prefix("UID EXPUNGE ", I.cmd_str(I.CExpunge{uids})) == True{} : Bool}

# LAW: UID EXPUNGE renders exactly the supplied set, with no suffix command.
law expunge_renders_exact_uid_set:
  for uids: List<&2, U32>
  {I.cmd_str(I.CExpunge{uids}) == "UID EXPUNGE " ++ I.uid_set(uids) : String}

# LAW: unless the confirmation is exactly "permanently-delete", deletion
# does nothing at all
law delete_needs_confirmation:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for wrong: {String.eq(confirm, Ops.confirm_word()) == False{} : Bool}
  for uidplus: Bool
  for uidv: U32
  {Ops.plan_delete(mbox, uids, confirm, uidplus, uidv) == [] : List<&2, I.Cmd>}

# LAW: a delete plan, if any, confirms UIDPLUS in its own session first
law delete_checks_uidplus:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for uidplus: Bool
  for uidv: U32
  {Ops.checks_uidplus_or_empty(Ops.plan_delete(mbox, uids, confirm, uidplus, uidv)) ==
    True{} : Bool}

# LAW: on Gmail (X-GM-EXT-1) a delete has no plan unless the folder carries
# the \Trash or \Junk attribute: anywhere else its expunge may only remove a
# label
law gmail_deletes_only_in_trash_or_junk:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for caps: List<&2, String>
  for gmail: {I.has_cap(caps, "X-GM-EXT-1") == True{} : Bool}
  for attrs: List<&2, String>
  for unmarked: {(I.has_attr(attrs, "\\Trash") || I.has_attr(attrs, "\\Junk")) == False{} : Bool}
  for uidv: U32
  {Ops.plan_delete(mbox, uids, confirm, Ops.delete_uidplus(Ops.expunge_keeps(caps, attrs), caps),
    uidv) == [] : List<&2, I.Cmd>}

# LAW: on Gmail a delete has no plan unless exactly one selectable LIST row
# names its folder, whatever attributes the rows carry: a folder listed
# twice, unselectable or not at all is never Trash or Spam
law gmail_deletes_need_one_listed_folder:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for caps: List<&2, String>
  for gmail: {I.has_cap(caps, "X-GM-EXT-1") == True{} : Bool}
  for fs: List<&2, I.Folder>
  for unlisted: {Policy.named_folder(fs, mbox) == None{} : Maybe<&2, String>}
  for uidv: U32
  {Ops.plan_delete(mbox, uids, confirm,
    Ops.delete_uidplus(Ops.expunge_keeps(caps, Policy.named_attrs(fs, mbox)), caps), uidv) == [] :
    List<&2, I.Cmd>}

# LAW: a move by copy confirms UIDPLUS in its own session first
law copy_move_checks_uidplus:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for uidv: U32
  {Ops.checks_uidplus(Ops.plan_move(mbox, uids, dest, False{}, True{}, uidv)) ==
    True{} : Bool}

# Exact command rendering
# -----------------------

# Base's List.map accepts affine lists, while command UIDs use Data lists.
def uid_decimal_strings(uids: List<&2, U32>) -> List<&2, String>:
  match uids:
    case Nil{}:
      []
    case u <> t:
      U32.show(u) <> uid_decimal_strings(t)

law uid_set_is_comma_joined:
  for uids: List<&2, U32>
  {I.uid_set(uids) == String.join(uid_decimal_strings(uids), ",") : String}

law select_renders_callers_folder:
  for mbox: String
  {I.cmd_str(I.CSelect{mbox}) == "SELECT " ++ I.mailbox(mbox) : String}

law copy_renders_exactly:
  for uids: List<&2, U32>
  for dest: String
  {I.cmd_str(I.CCopy{uids, dest}) == "UID COPY " ++ I.uid_set(uids) ++ " " ++
    I.mailbox(dest) : String}

law move_renders_exactly:
  for uids: List<&2, U32>
  for dest: String
  {I.cmd_str(I.CMove{uids, dest}) == "UID MOVE " ++ I.uid_set(uids) ++ " " ++
    I.mailbox(dest) : String}

law fetch_renders_exactly:
  for uids: List<&2, U32>
  for items: List<&2, I.Item>
  {I.cmd_str(I.CFetch{uids, items}) == "UID FETCH " ++ I.uid_set(uids) ++ " (" ++
    I.items_str(items) ++ ")" : String}

law search_renders_uid_search:
  for keys: List<&2, I.Key>
  {I.cmd_str(I.CSearch{keys}) == "UID SEARCH " ++ I.search_args(keys) : String}

law guard_search_renders_exact_uids:
  for uids: List<&2, U32>
  {I.cmd_str(I.CSearch{[I.KUids{uids}]}) == "UID SEARCH UID " ++ I.uid_set(uids) : String}

# Both operations and every flag name are literals, independent of their renderers.
law store_renders_exactly:
  for uids: List<&2, U32>
  ({I.cmd_str(I.CStore{uids, True{}, I.FSeen{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT (\\Seen)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FSeen{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT (\\Seen)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FDeleted{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT (\\Deleted)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FDeleted{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT (\\Deleted)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FDraft{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT (\\Draft)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FDraft{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT (\\Draft)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FFlagged{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT (\\Flagged)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FFlagged{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT (\\Flagged)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FAnswered{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT (\\Answered)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FAnswered{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT (\\Answered)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FColourBit0{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT ($MailFlagBit0)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FColourBit0{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT ($MailFlagBit0)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FColourBit1{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT ($MailFlagBit1)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FColourBit1{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT ($MailFlagBit1)" : String} &
   {I.cmd_str(I.CStore{uids, True{}, I.FColourBit2{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " +FLAGS.SILENT ($MailFlagBit2)" : String} &
   {I.cmd_str(I.CStore{uids, False{}, I.FColourBit2{}}) ==
      "UID STORE " ++ I.uid_set(uids) ++ " -FLAGS.SILENT ($MailFlagBit2)" : String})

# LAW: Conditional STORE preserves its UID list, checkpoint, operation and flags on the wire.
law conditional_store_renders_exactly:
  for uids: List<&2, U32>
  for modseq: String
  for flags: List<&2, I.Flag>
  ({I.cmd_str(I.CStoreConditional{uids, modseq, True{}, flags}) ==
    "UID STORE " ++ I.uid_set(uids) ++ " (UNCHANGEDSINCE " ++ I.modseq_wire(modseq) ++
      ") +FLAGS (" ++ I.flag_list(flags) ++ ")" : String} &
   {I.cmd_str(I.CStoreConditional{uids, modseq, False{}, flags}) ==
    "UID STORE " ++ I.uid_set(uids) ++ " (UNCHANGEDSINCE " ++ I.modseq_wire(modseq) ++
      ") -FLAGS (" ++ I.flag_list(flags) ++ ")" : String})

# LAW: Every STORE in the conditional suffix carries the caller's checkpoint.
law conditional_stores_only:
  for stores: List<&2, Ops.FlagStore>
  for uids: List<&2, U32>
  for modseq: String
  for add: Bool
  for flags: List<&2, I.Flag>
  ({Ops.conditional_stores([], uids, modseq) == [] : List<&2, I.Cmd>} &
   {Ops.conditional_stores(Ops.FlagStore{add, flags} <> stores, uids, modseq) ==
     I.CStoreConditional{uids, modseq, add, flags} <> Ops.conditional_stores(stores, uids, modseq)
     : List<&2, I.Cmd>})

# LAW: The conditional flag plan checks the capability and mailbox before SEARCH and the STORE suffix.
law conditional_flags_plan:
  for folder: String
  for uids: List<&2, U32>
  for uidv: U32
  for modseq: String
  for stores: List<&2, Ops.FlagStore>
  for keyword: Maybe<&2, String>
  {Ops.plan_conditional_flags(folder, uids, uidv, modseq, stores, keyword) ==
    List.append(&2, I.Cmd,
      [I.CCapability{}, I.CExpectCapabilities{[I.CapCondstore{}]},
        I.CSelectCondstore{folder}, I.CExpectModseqMailbox{uidv}],
      List.append(&2, I.Cmd, Ops.conditional_keyword(keyword),
        I.CSearch{[I.KUids{uids}]} <> Ops.conditional_stores(stores, uids, modseq)))
    : List<&2, I.Cmd>}

# LAW: The optional keyword guard only checks PERMANENTFLAGS.
law conditional_keyword_guard:
  for keyword: String
  ({Ops.conditional_keyword(Some{keyword}) == [I.CExpectPermanentFlag{keyword}] : List<&2, I.Cmd>} &
   {Ops.conditional_keyword(None{}) == [] : List<&2, I.Cmd>})

# LAW: a tag STORE renders only the specified keyword and never replaces flags.
law tag_store_renders_exactly:
  for uids: List<&2, U32>
  for add: Bool
  for keyword: String
  {I.cmd_str(I.CStore{uids, add, I.FKeyword{keyword}}) ==
    "UID STORE " ++ I.uid_set(uids) ++
      Bool.pick(String, add, " +FLAGS.SILENT (", " -FLAGS.SILENT (") ++ keyword ++ ")" : String}

# UIDVALIDITY pinning
# -------------------

# Every change to existing messages is pinned to the folder's UIDVALIDITY in
# the same session (SELECT, then the expectation the helper enforces), so
# UIDs read before the folder was recreated can never touch other messages.
# The guard expects the caller's exact UIDVALIDITY, not just any value.

# LAW: marking is pinned
law mark_is_pinned:
  for mbox: String
  for uids: List<&2, U32>
  for seen: Bool
  for uidv: U32
  {Ops.pinned(Ops.plan_mark(mbox, uids, seen, uidv)) == True{} : Bool}

# LAW: flagging and unflagging are pinned
law flag_is_pinned:
  for mbox: String
  for uids: List<&2, U32>
  for colour: Maybe<&2, I.Colour>
  for uidv: U32
  ({Ops.pinned(Ops.plan_flag(mbox, uids, colour, uidv)) == True{} : Bool} &
   {Ops.pinned(Ops.plan_unflag(mbox, uids, uidv)) == True{} : Bool})

# LAW: a move plan, if any, is pinned
law move_is_pinned:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.pinned_or_empty(Ops.plan_move(mbox, uids, dest, move, uidplus, uidv)) ==
    True{} : Bool}

# LAW: a trash plan, if any, is pinned
law trash_is_pinned:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.pinned_or_empty(Ops.plan_trash(mbox, uids, trash, move, uidplus, uidv)) ==
    True{} : Bool}

# LAW: a delete plan, if any, is pinned
law delete_is_pinned:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for uidplus: Bool
  for uidv: U32
  {Ops.pinned_or_empty(Ops.plan_delete(mbox, uids, confirm, uidplus, uidv)) ==
    True{} : Bool}

# LAW: marking expects the caller's UIDVALIDITY
law mark_pins_callers_uidvalidity:
  for mbox: String
  for uids: List<&2, U32>
  for seen: Bool
  for uidv: U32
  {Ops.pin_line_or(Ops.plan_mark(mbox, uids, seen, uidv), I.uidv_line(uidv)) ==
    I.uidv_line(uidv) : String}

# LAW: flagging and unflagging expect the caller's UIDVALIDITY
law flag_pins_callers_uidvalidity:
  for mbox: String
  for uids: List<&2, U32>
  for colour: Maybe<&2, I.Colour>
  for uidv: U32
  ({Ops.pin_line_or(Ops.plan_flag(mbox, uids, colour, uidv), I.uidv_line(uidv)) ==
      I.uidv_line(uidv) : String} &
   {Ops.pin_line_or(Ops.plan_unflag(mbox, uids, uidv), I.uidv_line(uidv)) ==
      I.uidv_line(uidv) : String})

# LAW: a move plan, if any, expects the caller's UIDVALIDITY
law move_pins_callers_uidvalidity:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.pin_line_or(
    Ops.plan_move(mbox, uids, dest, move, uidplus, uidv), I.uidv_line(uidv)) ==
    I.uidv_line(uidv) : String}

# LAW: a trash plan, if any, expects the caller's UIDVALIDITY
law trash_pins_callers_uidvalidity:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.pin_line_or(
    Ops.plan_trash(mbox, uids, trash, move, uidplus, uidv), I.uidv_line(uidv)) ==
    I.uidv_line(uidv) : String}

# LAW: a delete plan, if any, expects the caller's UIDVALIDITY
law delete_pins_callers_uidvalidity:
  for mbox: String
  for uids: List<&2, U32>
  for confirm: String
  for uidplus: Bool
  for uidv: U32
  {Ops.pin_line_or(
    Ops.plan_delete(mbox, uids, confirm, uidplus, uidv), I.uidv_line(uidv)) ==
    I.uidv_line(uidv) : String}

# These equalities retain every command, so no later mailbox switch is hidden.
law mark_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for seen: Bool
  for uidv: U32
  {Ops.plan_mark(mbox, uids, seen, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, seen, I.FSeen{}}
    ] : List<&2, I.Cmd>}

law flag_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for colour: I.Colour
  for b0: Bool
  for b1: Bool
  for b2: Bool
  for uidv: U32
  ({Ops.plan_flag(mbox, uids, None{}, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, True{}, I.FFlagged{}},
      I.CFetch{uids, [I.IUid{}, I.IFlags{}]}
    ] : List<&2, I.Cmd>} &
   ({I.colour_bits(colour) == I.Bits{b0, b1, b2} : I.Bits} ->
    {Ops.plan_flag(mbox, uids, Some{colour}, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, True{}, I.FFlagged{}},
      I.CStore{uids, b0, I.FColourBit0{}},
      I.CStore{uids, b1, I.FColourBit1{}},
      I.CStore{uids, b2, I.FColourBit2{}},
      I.CFetch{uids, [I.IUid{}, I.IFlags{}]}
    ] : List<&2, I.Cmd>}))

law unflag_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  {Ops.plan_unflag(mbox, uids, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, False{}, I.FFlagged{}},
      I.CStore{uids, False{}, I.FColourBit0{}},
      I.CStore{uids, False{}, I.FColourBit1{}},
      I.CStore{uids, False{}, I.FColourBit2{}},
      I.CFetch{uids, [I.IUid{}, I.IFlags{}]}
    ] : List<&2, I.Cmd>}

law move_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for dest: String
  for uidplus: Bool
  for uidv: U32
  ({Ops.plan_move(mbox, uids, dest, True{}, uidplus, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CMove{uids, dest}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_move(mbox, uids, dest, False{}, True{}, uidv) == [
      I.CCapability{},
      I.CExpectWord{"UIDPLUS"},
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CCopy{uids, dest}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_move(mbox, uids, dest, False{}, False{}, uidv) == [] : List<&2, I.Cmd>})

law trash_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for trash: String
  for uidplus: Bool
  for uidv: U32
  ({Ops.plan_trash(mbox, uids, trash, True{}, uidplus, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CMove{uids, trash}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_trash(mbox, uids, trash, False{}, True{}, uidv) == [
      I.CCapability{},
      I.CExpectWord{"UIDPLUS"},
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CCopy{uids, trash}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_trash(mbox, uids, trash, False{}, False{}, uidv) == [] : List<&2, I.Cmd>})

law label_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for label: String
  for uidplus: Bool
  for uidv: U32
  ({Ops.plan_label(mbox, uids, label, True{}, uidplus, uidv) == [
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CMove{uids, label}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_label(mbox, uids, label, False{}, True{}, uidv) == [
      I.CCapability{},
      I.CExpectWord{"UIDPLUS"},
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CCopy{uids, label}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_label(mbox, uids, label, False{}, False{}, uidv) == [] : List<&2, I.Cmd>})

law delete_opens_callers_folder:
  for mbox: String
  for uids: List<&2, U32>
  for uidv: U32
  ({Ops.plan_delete(mbox, uids, "permanently-delete", True{}, uidv) == [
      I.CCapability{},
      I.CExpectWord{"UIDPLUS"},
      I.CSelect{mbox},
      I.CExpect{I.uidv_line(uidv)},
      I.CSearch{[I.KUids{uids}]},
      I.CStore{uids, True{}, I.FDeleted{}},
      I.CExpunge{uids}
    ] : List<&2, I.Cmd>} &
   {Ops.plan_delete(mbox, uids, "permanently-delete", False{}, uidv) == [] : List<&2, I.Cmd>})

# Drafts
# ------

# LAW: saving a draft only appends: it never expunges or marks \Deleted
law draft_never_removes:
  for drafts: String
  for msg: String
  {Bool.or(
    I.any_expunges(Ops.plan_draft(drafts, msg)),
    I.any_marks_deleted(Ops.plan_draft(drafts, msg))) == False{} : Bool}

# Sending
# -------

# The SMTP envelope is built only by S.outbound. With an allowlist, it is
# refused whenever any recipient is not allowed, wherever that recipient
# stands in the list; without one, it is the plain envelope. A Sent copy is
# one APPEND of the sent message, seen, to the Sent folder, and nothing else.

# LAW: for every allowlist, recipient list and position, an unlisted
# recipient means no envelope at all
law allowlist_refuses_unlisted:
  for allow: List<&2, String>
  for before: List<&2, String>
  for rcpt: String
  for after: List<&2, String>
  for from: String
  for msg: String
  for unlisted: {S.allowed(allow, rcpt) == False{} : Bool}
  {S.outbound(allow, List.append(&2, String, before, Con{rcpt, after}), from, msg) ==
    None{} : Maybe<&2, String>}

# LAW: without an allowlist, the envelope is the plain one for every
# recipient list
law no_allowlist_is_unchanged:
  for rcpts: List<&2, String>
  for from: String
  for msg: String
  {S.outbound([], rcpts, from, msg) == Some{S.envelope(from, rcpts, msg)}
    : Maybe<&2, String>}

# LAW: a Sent copy changes mail only by one APPEND of the message to Sent,
# marked seen, and changes no folder
law sent_copy_only_appends:
  for sent: String
  for msg: String
  ({Ops.mail_changes(Ops.plan_sent_copy(sent, msg)) ==
      [I.CAppend{sent, [I.FSeen{}], msg}] : List<&2, I.Cmd>} &
   {Ops.mailbox_changes(Ops.plan_sent_copy(sent, msg)) == [] : List<&2, I.Cmd>})

# Folders
# -------

# Folder plans change folders and nothing else: CREATE then SUBSCRIBE, or
# RENAME, then a SUBSCRIBE of each moved folder's new name, then an
# UNSUBSCRIBE of each old name; no message command, and never anything that
# removes mail. Each starts with CAPABILITY, which changes nothing. There is
# no plan, and no command, that deletes a folder.

# LAW: creating changes folders only by CREATE, then SUBSCRIBE, of the name
law create_changes_exactly:
  for mbox: String
  {Ops.mailbox_changes(Ops.plan_create(mbox)) ==
    [I.CCreate{mbox}, I.CSubscribe{mbox}] : List<&2, I.Cmd>}

# LAW: creating changes no mail
law create_changes_no_mail:
  for mbox: String
  {Ops.mail_changes(Ops.plan_create(mbox)) == [] : List<&2, I.Cmd>}

# LAW: renaming changes folders only by RENAME, then the subscriptions
law rename_changes_exactly:
  for from: String
  for to: String
  for moved: List<&2, String>
  {Ops.mailbox_changes(Ops.plan_rename(from, to, moved)) ==
    Con{I.CRename{from, to},
      Ops.subscribe_moved(from, to, moved, Ops.unsubscribe_old(moved))}
    : List<&2, I.Cmd>}

# LAW: each moved folder is subscribed under its new name, in order
law rename_subscribes_each_moved_folder:
  for from: String
  for to: String
  for name: String
  for moved: List<&2, String>
  for rest: List<&2, I.Cmd>
  {Ops.subscribe_moved(from, to, Con{name, moved}, rest) ==
    Con{I.CSubscribe{Ops.renamed_to(from, to, name)},
      Ops.subscribe_moved(from, to, moved, rest)}
    : List<&2, I.Cmd>}

# LAW: each moved folder's old name is unsubscribed, in order
law rename_unsubscribes_each_moved_folder:
  for name: String
  for moved: List<&2, String>
  {Ops.unsubscribe_old(Con{name, moved}) ==
    Con{I.CUnsubscribe{name}, Ops.unsubscribe_old(moved)} : List<&2, I.Cmd>}

# LAW: a rename plan is CAPABILITY, RENAME, every new subscription, then
# every old unsubscription
law rename_subscribes_before_unsubscribing:
  for from: String
  for to: String
  for moved: List<&2, String>
  {Ops.plan_rename(from, to, moved) ==
    Con{I.CCapability{}, Con{I.CRename{from, to},
      Ops.subscribe_moved(from, to, moved, Ops.unsubscribe_old(moved))}}
    : List<&2, I.Cmd>}

# LAW: renaming changes no mail
law rename_changes_no_mail:
  for from: String
  for to: String
  for moved: List<&2, String>
  {Ops.mail_changes(Ops.plan_rename(from, to, moved)) == [] : List<&2, I.Cmd>}

# LAW: neither creating nor renaming expunges
law folder_plans_destroy_nothing:
  for mbox: String
  for from: String
  for to: String
  for moved: List<&2, String>
  {Bool.or(
    I.any_expunges(Ops.plan_create(mbox)),
    I.any_expunges(Ops.plan_rename(from, to, moved))) == False{} : Bool}

# Labels
# ------

# A label is a move: the very same plan, so the move laws above (never loses
# mail, expunges only the copied UIDs, changes exactly those commands, pinned
# to the caller's UIDVALIDITY) cover labels, and labelling creates no folder.

# LAW: a label plan is the move plan into the label
law label_is_move:
  for mbox: String
  for uids: List<&2, U32>
  for label: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.plan_label(mbox, uids, label, move, uidplus, uidv) ==
    Ops.plan_move(mbox, uids, label, move, uidplus, uidv) : List<&2, I.Cmd>}

# LAW: labelling changes no folder
law label_creates_no_folder:
  for mbox: String
  for uids: List<&2, U32>
  for label: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.mailbox_changes(Ops.plan_label(mbox, uids, label, move, uidplus, uidv)) ==
    [] : List<&2, I.Cmd>}

# Triage
# ------

# mail_triage files each message by at most one move (Jev.filing): into the
# review folder "To Delete" when the delete review finds it safe to delete,
# or into the existing folder Jev chose for it with High confidence; any
# other message stays. The moves into one folder are one plan_move, in a
# session of its own, so the move laws above hold for each plan. These laws
# hold for every source folder, category list, reserved (role) folder list,
# list of moves, capabilities and UIDVALIDITY.

# LAW: every UID MOVE and UID COPY of a triage plan goes into the review
# folder or one of the categories passed in; never into INBOX or one of the
# reserved (role) folders passed in, in any case; and never into the
# source folder
law triage_moves_only_to_known_folders:
  for mbox: String
  for cats: List<&2, String>
  for reserved: List<&2, String>
  for ms: List<&2, Ops.FolderUids>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  ({Ops.all_offered(cats,
      Ops.plans_dests(Ops.plan_triage(mbox, cats, reserved, ms, move, uidplus, uidv))) ==
      True{} : Bool} &
   {Ops.none_named("INBOX" <> reserved,
      Ops.plans_dests(Ops.plan_triage(mbox, cats, reserved, ms, move, uidplus, uidv))) ==
      True{} : Bool} &
   {Ops.none_same(mbox,
      Ops.plans_dests(Ops.plan_triage(mbox, cats, reserved, ms, move, uidplus, uidv))) ==
      True{} : Bool})

# LAW: triage changes no folder: a new category exists only through
# mail_create_folder
law triage_creates_no_mailbox:
  for mbox: String
  for cats: List<&2, String>
  for reserved: List<&2, String>
  for ms: List<&2, Ops.FolderUids>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.plans_mailbox_changes(Ops.plan_triage(mbox, cats, reserved, ms, move, uidplus, uidv)) ==
    [] : List<&2, I.Cmd>}

# LAW: no UID is moved or copied twice, within one triage plan or across two
law triage_one_move_per_message:
  for mbox: String
  for cats: List<&2, String>
  for reserved: List<&2, String>
  for ms: List<&2, Ops.FolderUids>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.distinct(List.concat(&2, U32,
    Ops.plans_moved_uids(Ops.plan_triage(mbox, cats, reserved, ms, move, uidplus, uidv)))) ==
    True{} : Bool}

# LAW: triage's initial plans cannot expunge before obtaining a receipt
law triage_first_sessions_never_expunge:
  for mbox: String
  for cats: List<&2, String>
  for reserved: List<&2, String>
  for ms: List<&2, Ops.FolderUids>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {List.any(~&2, ~List<&2, I.Cmd>, ~I.any_expunges,
    Ops.plan_triage(mbox, cats, reserved, ms, move, uidplus, uidv)) == False{} : Bool}

# LAW: filing follows its table for every verdict and category: a message
# safe to delete goes to review whatever its category; with any other
# verdict (Keep, Review, or Unanswered when the delete answers are missing),
# an existing folder chosen with High confidence files it, and a candidate,
# no fitting folder, a lower confidence or no category answer leaves it
law filing_matches_table:
  for cat: Jev.Category
  for v: Jev.Verdict
  for unsafe: {Jev.is_safe(v) == False{} : Bool}
  for folder: String
  ({Jev.filing(Jev.SafeToDelete{}, cat) == Ops.ToReview{} : Ops.Action} &
   {Jev.filing(v, Jev.Filed{folder}) == Ops.ToFolder{folder} : Ops.Action} &
   {Jev.filing(v, Jev.Proposed{folder}) == Ops.Stay{} : Ops.Action} &
   {Jev.filing(v, Jev.NeedsNew{}) == Ops.Stay{} : Ops.Action} &
   {Jev.filing(v, Jev.Uncategorised{}) == Ops.Stay{} : Ops.Action})

# LAW: only agreeing High-confidence choices can file into a category.
law filing_requires_category_agreement:
  for first: String
  for second: String
  for a: Jev.Band
  for b: Jev.Band
  for candidates: List<&2, String>
  for none: String
  ({Jev.filed(Jev.category_of(Jev.category_agreement(Jev.Picked{first, a}, Jev.Picked{second, b}),
      candidates, none)) ==
    Bool.pick(Ops.Action, String.eq(first, second) && (Jev.is_high(a) && Jev.is_high(b)),
      Jev.filed(Jev.category_of(Jev.Picked{first, Jev.High{}}, candidates, none)), Ops.Stay{})
    : Ops.Action} &
   {Jev.category_agreement(Jev.Picked{first, a}, Jev.NoPick{}) == Jev.NoPick{} : Jev.Pick} &
   {Jev.category_agreement(Jev.NoPick{}, Jev.Picked{second, b}) == Jev.NoPick{} : Jev.Pick})

# LAW: strict Jev preserves every default veto and its reasons.
law strict_jev_preserves_default_veto:
  for concerns: List<&2, Jev.Concern>
  for reasons: List<&2, String>
  for veto: {Jev.gate_of(Jev.DefaultStrictness{}, concerns) == Jev.Vetoed{reasons} : Jev.Gate}
  {Jev.gate_of(Jev.Strict{}, concerns) == Jev.Vetoed{reasons} : Jev.Gate}

# LAW: a message that is not safe to delete, with a category answer below
# High confidence or none at all, is in no triage plan; nor is a message
# whose answers are all missing (an empty reply), whatever its content,
# completeness and code vetoes
law uncertain_changes_nothing:
  for v: Jev.Verdict
  for unsafe: {Jev.is_safe(v) == False{} : Bool}
  for key: String
  for conf: Jev.Band
  for unsure: {Jev.is_high(conf) == False{} : Bool}
  for candidates: List<&2, String>
  for none: String
  for c: Jev.Content
  for whole: Jev.Completeness
  for vetoes: List<&2, String>
  for uid: U32
  for keys: List<&2, String>
  for mbox: String
  for cats: List<&2, String>
  for reserved: List<&2, String>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  ({Ops.plan_triage(mbox, cats, reserved, Ops.triage_moves(mbox, [Ops.Placement{uid,
       Jev.filing(v, Jev.category_of(Jev.Picked{key, conf}, candidates, none))}]),
       move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>} &
   {Ops.plan_triage(mbox, cats, reserved, Ops.triage_moves(mbox, [Ops.Placement{uid,
       Jev.filing(v, Jev.category_of(Jev.NoPick{}, candidates, none))}]),
       move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>} &
   {Ops.plan_triage(mbox, cats, reserved, Ops.triage_moves(mbox, [Ops.Placement{uid,
       Jev.filing(Jev.verdict(c, whole, vetoes, Jev.answers_for(J.JNull{}, uid, keys)),
         Jev.category_of(Jev.answers_category(Jev.answers_for(J.JNull{}, uid, keys)),
           candidates, none))}]),
       move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>})

# Dry runs
# --------

# A dry run shows a plan as its script, one line per command, but no message
# it would append: an APPEND shows the size of the message instead.

# LAW: for every mailbox, flags, message and tag, a dry run shows an APPEND
# as its command with the size of its message, never the message
law append_preview_hides_message:
  for mbox: String
  for flags: List<&2, I.Flag>
  for msg: String
  for n: U32
  {I.preview.line(I.CAppend{mbox, flags, msg}, n) ==
    I.tag(n) ++ " " ++ I.append_head(mbox, flags) ++ C.size_note(C.utf8_len(msg)) : String}

# Jev
# ---

# In headers mode a message's state, what TypeSafe sees of it, is its UID,
# its fact fields, attachment names and optional typed sender signals. The
# message text, flags, date and size are excluded. A missing or malformed
# answer is read as the cautious one: keep the
# message, flag it as a suspected injection, suggest nothing, and file it
# nowhere. A reply that does not name the pinned model as the model that
# answered gives no answer at all.

# LAW: a credential or payment hazard is necessary for High phishing
law phishing_without_serious_hazard_is_not_high:
  for missing: Bool
  for corroborated: Bool
  for first_hazard: Bool
  {Jev.is_high(Jev.phishing_band(missing, False{}, corroborated, first_hazard)) == False{} : Bool}

# LAW: any missing phishing answer makes the result unknown
law phishing_with_missing_answer_is_unknown:
  for serious: Bool
  for corroborated: Bool
  for first_hazard: Bool
  {Jev.phishing_band(True{}, serious, corroborated, first_hazard) == Jev.Missing{} : Jev.Band}

# LAW: for every message, body text and read signals, the headers-mode
# state is the header facts alone
law headers_state_has_no_body:
  for uid: U32
  for +fields: List<&2, M.Hdr>
  for flags: List<&2, String>
  for date: String
  for size: U32
  for atts: Jev.Attachments
  for body: Jev.Completeness
  for sender: Jev.SenderEvidence
  for signals: Maybe<&2, Content.BodySignals>
  for text: String
  {Jev.state_of(Jev.Headers{},
      Jev.Facts{uid, fields, flags, date, size, atts, body, sender, signals}, text) ==
    J.obj(List.append(&2, J.Json, J.kv("uid", J.num(uid)) <>
      List.append(&2, J.Json, Jev.field_kvs(fields), [J.kv("attachments", Jev.attachments_json(atts))]),
      List.append(&2, J.Json, Jev.header_hidden_kvs(Jev.header_hidden(fields)),
        Jev.sender_kvs(sender))))
    : J.Json}

# LAW: sender sharing off strips every kind of sender evidence before packing
law sender_off_drops_jev_evidence:
  for uid: U32
  for fields: List<&2, M.Hdr>
  for flags: List<&2, String>
  for date: String
  for size: U32
  for atts: Jev.Attachments
  for body: Jev.Completeness
  for sender: Jev.SenderEvidence
  for signals: Maybe<&2, Content.BodySignals>
  for text: Jev.Text
  for reserve: U32
  {Jev.prepare_sender(Jev.SenderOff{},
    Jev.Fetched{Jev.Facts{uid, fields, flags, date, size, atts, body, sender, signals},
      text, reserve}) ==
    Jev.Fetched{Jev.Facts{uid, fields, flags, date, size, atts, body, Jev.NoSenderEvidence{}, signals},
      text, reserve}: Jev.Fetched}

# LAW: for every message content, Jev's text is Complete only when no part
# was left out, the fetch was whole and the HTML part, markup included,
# holds no U+FFFD, and then it is the whole text/plain part, quoted and
# post-signature lines included, followed by the whole HTML part as text
law complete_text_is_whole:
  for text: String
  for html: String
  for atts: List<&2, M.Att>
  for left_out: Bool
  for cut: Bool
  for complete: {Jev.text_whole(Jev.text_of.fin((M.Parts{text, html, atts}, left_out), cut)) ==
    Jev.Complete{} : Jev.Completeness}
  ({cut || left_out == False{} : Bool} &
   {String.contains(html, SCon{C.repl(), SNil{}}) == False{} : Bool} &
   {String.eq(Jev.text_shown(Jev.text_of.fin((M.Parts{text, html, atts}, left_out), cut)),
      text ++ Jev.html_heading(text, html) ++ M.html_text(html)) == True{} : Bool})

# LAW: for every message whose text Jev saw only in part and every answer,
# its body-mode read annotation says coverage is partial, with the text
# reason as its only reason
law partial_text_annotation_says_so:
  for uid: U32
  for fields: List<&2, M.Hdr>
  for flags: List<&2, String>
  for date: String
  for size: U32
  for atts: Jev.Attachments
  for +sender: Jev.SenderEvidence
  for signals: Maybe<&2, Content.BodySignals>
  for a: Jev.Answers
  for none: String
  ({J.get(Jev.annotation_json(Jev.Answered{Jev.Facts{uid, fields, flags, date, size, atts,
      Jev.Partial{[Jev.text_reason()]}, sender, signals}, a}, Jev.Body{}, none), "coverage") ==
      Some{J.str("partial")}
    : Maybe<&2, J.Json>} &
   {J.get(Jev.annotation_json(Jev.Answered{Jev.Facts{uid, fields, flags, date, size, atts,
      Jev.Partial{[Jev.text_reason()]}, sender, signals}, a}, Jev.Body{}, none), "reasons") ==
      Some{J.arr([J.str(Jev.text_reason())])}
    : Maybe<&2, J.Json>})

# LAW: for every ref list, adding images to a headers-mode state leaves it
# equal to state_of on headers
law state_images_on_headers_is_state:
  for uid: U32
  for fields: List<&2, M.Hdr>
  for flags: List<&2, String>
  for date: String
  for size: U32
  for atts: Jev.Attachments
  for body: Jev.Completeness
  for sender: Jev.SenderEvidence
  for signals: Maybe<&2, Content.BodySignals>
  for text: String
  for refs: List<&2, Image.Ref>
  {Jev.state_images(Jev.Headers{},
      Jev.state_of(Jev.Headers{},
        Jev.Facts{uid, fields, flags, date, size, atts, body, sender, signals}, text),
      refs) ==
    Jev.state_of(Jev.Headers{},
      Jev.Facts{uid, fields, flags, date, size, atts, body, sender, signals}, text)
    : J.Json}

# LAW: a body-mode state with no image refs is state_of on body
law state_images_body_without_refs_is_state:
  for uid: U32
  for fields: List<&2, M.Hdr>
  for flags: List<&2, String>
  for date: String
  for size: U32
  for atts: Jev.Attachments
  for body: Jev.Completeness
  for sender: Jev.SenderEvidence
  for signals: Maybe<&2, Content.BodySignals>
  for text: String
  {Jev.state_images(Jev.Body{},
      Jev.state_of(Jev.Body{},
        Jev.Facts{uid, fields, flags, date, size, atts, body, sender, signals}, text),
      []) ==
    Jev.state_of(Jev.Body{},
      Jev.Facts{uid, fields, flags, date, size, atts, body, sender, signals}, text)
    : J.Json}

# LAW: entries whose used lists are empty build the plain request and no
# danger-zone header
law cargo_of_without_images:
  for es: List<&2, Jev.Entry>
  {Jev.cargo_of(Jev.clear_used(es)) ==
    Jev.plain_cargo(Jev.request_body(Jev.clear_used(es))) : Jev.Cargo}

# LAW: an entry as the requests are built sends no still, for every content
# mode, message, text, question set and reserve; only Jev.entry_images,
# which classify alone calls, gives an entry stills
law entry_at_sends_no_images:
  for c: Jev.Content
  for f: Jev.Facts
  for text: String
  for opts: Jev.Options
  for reserve: U32
  {Jev.sent_list([Jev.entry_at(c, f, text, opts, reserve)]) == [] : List<&2, Image.Sent>}

# LAW: a missing answer reads as Missing, which the injection screen flags
# (Jev.suspects), suggests nothing and files it nowhere, whatever the key,
# candidates and none key
law missing_answer_is_cautious:
  for key: String
  for candidates: List<&2, String>
  for none: String
  ({Jev.noul_band(J.JNull{}) == Jev.Missing{} : Jev.Band} &
   {Jev.suspects(Jev.Missing{}) == True{} : Bool} &
   {Jev.suggestion(Jev.NoPick{}) == "none" : String} &
   {Jev.suggestion(Jev.Picked{key, Jev.Missing{}}) == "none" : String} &
   {Jev.category_of(Jev.NoPick{}, candidates, none) == Jev.Uncategorised{} : Jev.Category} &
   {Jev.category_of(Jev.Picked{key, Jev.Missing{}}, candidates, none) == Jev.NeedsNew{}
     : Jev.Category})

# LAW: each of the three ranking answers is required to make a score
law ranking_requires_all_three_components:
  for u: Maybe<&2, Jev.RankSignal>
  for i: Maybe<&2, Jev.RankSignal>
  for e: Maybe<&2, Jev.RankSignal>
  for penalty: U32
  ({Jev.brief_score(Jev.rank_factors(None{}, i, e), penalty) == None{} : Maybe<&2, U32>} &
   {Jev.brief_score(Jev.rank_factors(u, None{}, e), penalty) == None{} : Maybe<&2, U32>} &
   {Jev.brief_score(Jev.rank_factors(u, i, None{}), penalty) == None{} : Maybe<&2, U32>})

def child_node_names(nodes: List<&2, Tree.Node>) -> List<&2, String>:
  match nodes:
    case Nil{}:
      []
    case Tree.Node{Tree.Prefix{name, _}, _, _} <> rest:
      name <> child_node_names(rest)

def child_menu_names(items: List<&2, J.Json>) -> List<&2, String>:
  match items:
    case Nil{}:
      []
    case J.JKv{_, J.JStr{name}} <> rest:
      name <> child_menu_names(rest)
    case _ <> rest:
      child_menu_names(rest)

# LAW: the child menu lists exactly the names on the current node's edges
law filing_menu_lists_immediate_children:
  for children: List<&2, Tree.Node>
  for first: U32
  {child_menu_names(Tree.criteria(Tree.child_options(children, first))) ==
    child_node_names(children) : List<&2, String>}

# LAW: only the pinned model's name counts as the model that answered: a
# reply with no model, with a model that is not a string, or with any
# other string does not, whatever that string is
law only_the_pinned_model_answers:
  for s: String
  for other: {String.eq(s, Jev.model()) == False{} : Bool}
  for b: Bool
  for n: String
  for items: J.Json
  ({Jev.answered_by_pin(Some{J.JStr{Jev.model()}}) == True{} : Bool} &
   {Jev.answered_by_pin(Some{J.JStr{s}}) == False{} : Bool} &
   {Jev.answered_by_pin(None{}) == False{} : Bool} &
   {Jev.answered_by_pin(Some{J.JNull{}}) == False{} : Bool} &
   {Jev.answered_by_pin(Some{J.JBool{b}}) == False{} : Bool} &
   {Jev.answered_by_pin(Some{J.JNum{n}}) == False{} : Bool} &
   {Jev.answered_by_pin(Some{J.JArr{items}}) == False{} : Bool} &
   {Jev.answered_by_pin(Some{J.JObj{items}}) == False{} : Bool})

# LAW: for every reply that the pinned model did not answer, and every
# entry list, category list and question count, the answers of mail_classify,
# mail_triage, deletes and reads (reply_of) and those of the send gate
# (outgoing_answers.put) are none, so each takes its cautious path
law unpinned_reply_is_no_answer:
  for j: J.Json
  for es: List<&2, Jev.Entry>
  for categories: List<&2, String>
  for asked: Nat
  for unpinned: {Jev.answered_by_pin(J.get(j, "model")) == False{} : Bool}
  ({Jev.reply_of(Jev.pinned(Some{j}), es, categories) == None{} : Maybe<&2, Jev.Reply>} &
   {Jev.outgoing_answers.put(Jev.pinned(Some{j}), asked) == None{} : Maybe<&2, J.Json>})

# Gates
# -----

# With Jev on, a send passes a local secret scan and Jev's veto questions,
# and a permanent delete passes the delete vetoes. A gate can only take
# the action away: the send keeps exactly the allowlist's envelope and the
# delete exactly its plan, or gets none. A scan that found a secret or
# could not read the whole message, and a check Jev could not decide
# (TypeSafe failed, or an answer is missing), block it.

# LAW: for every allowlist, recipient list, sender and message, a send the
# secret scan found clean gets the allowlist's envelope unchanged when Jev
# is off or vetoed nothing, and no envelope when Jev vetoed it
law send_veto_only_subtracts:
  for allow: List<&2, String>
  for rcpts: List<&2, String>
  for from: String
  for msg: String
  for reasons: List<&2, String>
  ({Jev.outbound_checked(Secrets.Clean{}, allow, Jev.JevOff{}, rcpts, from, msg) ==
     S.outbound(allow, rcpts, from, msg) : Maybe<&2, String>} &
   {Jev.outbound_checked(Secrets.Clean{}, allow, Jev.Cleared{}, rcpts, from, msg) ==
     S.outbound(allow, rcpts, from, msg) : Maybe<&2, String>} &
   {Jev.outbound_checked(Secrets.Clean{}, allow, Jev.Vetoed{reasons}, rcpts, from, msg) ==
     None{} : Maybe<&2, String>})

# LAW: for every plan, a delete keeps its plan unchanged when Jev is off or
# vetoed nothing, and runs no command when Jev vetoed it
law delete_veto_only_subtracts:
  for plan: List<&2, I.Cmd>
  for reasons: List<&2, String>
  ({Jev.delete_checked(Jev.JevOff{}, plan) == plan : List<&2, I.Cmd>} &
   {Jev.delete_checked(Jev.Cleared{}, plan) == plan : List<&2, I.Cmd>} &
   {Jev.delete_checked(Jev.Vetoed{reasons}, plan) == [] : List<&2, I.Cmd>})

# LAW: when Jev could not decide, for every scan result, allowlist,
# recipient list, sender, message and plan, a send gets no envelope and a
# delete runs no command
law failure_blocks_outbound:
  for scan: Secrets.Scan
  for allow: List<&2, String>
  for rcpts: List<&2, String>
  for from: String
  for msg: String
  for reason: String
  for plan: List<&2, I.Cmd>
  ({Jev.outbound_checked(scan, allow, Jev.Failed{reason}, rcpts, from, msg) ==
     None{} : Maybe<&2, String>} &
   {Jev.delete_checked(Jev.Failed{reason}, plan) == [] : List<&2, I.Cmd>})

# LAW: a send in which the secret scan found a secret, or which it could
# not read in full, gets no envelope, whatever Jev decided and for every
# allowlist, recipient list, sender and message: only a clean scan can
# give one
law secret_scan_blocks:
  for part: String
  for reason: String
  for gate: Jev.Gate
  for allow: List<&2, String>
  for rcpts: List<&2, String>
  for from: String
  for msg: String
  ({Jev.outbound_checked(Secrets.Found{part}, allow, gate, rcpts, from, msg) ==
     None{} : Maybe<&2, String>} &
   {Jev.outbound_checked(Secrets.Incomplete{reason}, allow, gate, rcpts, from, msg) ==
     None{} : Maybe<&2, String>})

# LAW: in headers mode, the request about an outgoing message is the same
# whatever its text, for every header field, attachment name, original and
# list of veto questions: TypeSafe never sees the body
law outgoing_headers_state_has_no_body:
  for fields: List<&2, M.Hdr>
  for attachments: List<&2, String>
  for about: Jev.Context
  for vetoes: List<&2, Jev.Veto>
  for text: String
  {Jev.outgoing_request(
      Jev.outgoing_state(Jev.Headers{}, Jev.Outgoing{fields, attachments, about}, text),
      Jev.outgoing_questions(Jev.Outgoing{fields, attachments, about}, vetoes)) ==
    Jev.outgoing_request(
      Jev.outgoing_state(Jev.Headers{}, Jev.Outgoing{fields, attachments, about}, ""),
      Jev.outgoing_questions(Jev.Outgoing{fields, attachments, about}, vetoes))
    : String}

# LAW: the screened original also sends no body in headers mode
law phishing_reply_headers_ignore_original_text:
  for all: Bool
  for original: Jev.Facts
  for text: String
  {Jev.original_kvs(Jev.Headers{}, Jev.ScreenReply{all, original, text}) ==
    Jev.original_kvs(Jev.Headers{}, Jev.ScreenReply{all, original, ""}) : List<&2, J.Json>}

# SMTP outcome evidence
# ---------------------

# The observable SMTP outcome, including the successful internal result.
def smtp_outcome(o: Policy.Out) -> String:
  match o:
    case Policy.Ok{j}:
      "accepted"
    case Policy.Partial{j}:
      Policy.str_arg(j, "smtp_outcome", "missing")
    case _:
      "error"

# LAW: once DATA started without a final acknowledgement, or progress is
# missing, every exit code and server transcript remains unknown.
law smtp_unconfirmed_is_unknown:
  for code: U32
  for out: String
  for err: String
  ({smtp_outcome(Policy.smtp_code.phase("data_started", code, out, err)) == "unknown" : String} &
   {smtp_outcome(Policy.smtp_code.phase("", code, out, err)) == "unknown" : String})

# LAW: a final DATA acceptance stays successful for every later process
# exit code; a failed QUIT or interruption cannot turn it into a refusal.
law smtp_acceptance_survives_exit:
  for code: U32
  for out: String
  for err: String
  {Policy.smtp_code.phase("data_accepted", code, out, err) ==
    Policy.Ok{J.str(S.last_ok(String.lines(out), ""))} : Policy.Out}

# Read response projections
# -------------------------

# LAW: projection cannot omit a field other than body text, HTML or selected content.
law projection_keeps_nonbody:
  for mode: String
  for key: String
  for not_text: {String.eq(key, "text") == False{} : Bool}
  for not_html: {String.eq(key, "html") == False{} : Bool}
  for not_content: {String.eq(key, "content") == False{} : Bool}
  {Response.keep(mode, key) == True{} : Bool}

# LAW: the budget's body classifier cannot expand to safety or identity fields.
law response_body_fields_are_exact:
  for key: String
  {Response.body_key(key) ==
    (String.eq(key, "text") || String.eq(key, "html") || String.eq(key, "content")) : Bool}

# LAW: fitting a non-body field preserves its complete value, consumes no
# allowance and never claims it was shortened. This includes Jev and cursor data.
law response_preserves_nonbody:
  for key: String
  for value: J.Json
  for left: U32
  for nonbody: {Response.body_key(key) == False{} : Bool}
  {Response.fit_field(J.kv(key, value), left) ==
    Response.Field{J.kv(key, value), left, False{}} : Response.Field}

# LAW: every cut is an initial segment of the original scalar string.
law prefix_is_prefix:
  for s: String
  for +left: U32
  exs suffix: String
  {Budget.prefix_text(Response.prefix(s, left)) ++ suffix == s : String}

# LAW: the actual cut conserves its allowance as natural numbers. This
# bounds the sum of each emitted scalar's JSON-escaped UTF-8 byte cost.
law prefix_conserves_scalar_allowance:
  for s: String
  for left: U32
  {U32.to_nat(left) == Nat.add(Budget.escaped_bytes(Budget.prefix_text(Response.prefix(s, left))),
    U32.to_nat(Budget.prefix_left(Response.prefix(s, left)))) : Nat}

# LAW: enough room for all scalar escapes preserves the entire text and
# leaves exactly the unused natural-number allowance.
# Intermediate scalar-cost contract; see prefix_whole_when_room for wire weight.
law prefix_whole_when_scalar_room:
  for s: String
  for left: U32
  for extra: Nat
  for enough: {U32.to_nat(left) == Nat.add(Budget.escaped_bytes(s), extra) : Nat}
  ({Budget.prefix_text(Response.prefix(s, left)) == s : String} &
   {U32.to_nat(Budget.prefix_left(Response.prefix(s, left))) == extra : Nat})

# Image admission budgets
# -----------------------

# LAW: binding a token either records it in both the corpus and Used fate,
# when absent from the corpus, or retries without changing either value.
law image_used_only_with_clear_ref:
  for token: String
  for left: Nat
  for corpus: String
  for still: Image.Still
  for room: Image.Room
  for rest: List<&2, Image.Verdict>
  for acc: List<&2, Image.Fate>
  {Image.bind_use(Some{token}, left, corpus, still, room, rest, acc) ==
    Bool.pick(Image.Bind, Image.ref_clear(token, corpus),
      Image.BWalk{rest, corpus ++ "\n" ++ token, room,
        Image.Used{Image.Sent{still, Image.Ref{token}}} <> acc},
      Image.BMint{left, corpus, still, room, rest, acc}) : Image.Bind}

# LAW: a pure fold of the real admission step takes no more than four stills.
law image_admission_count_cap:
  for vs: List<&2, Image.Verdict>
  {Nat.is_le(List.length(&2, Image.Still, Budget.stills(Budget.admit_all(vs,
    Image.room_new()))), U32.to_nat(Image.image_count_cap())) == True{} : Bool}

# LAW: the taken byte strings fit the request cap when their lengths are
# represented exactly by the U32 byte counter. The premise is explicit.
law image_admission_byte_cap:
  for vs: List<&2, Image.Verdict>
  for exact: Budget.lengths_exact(Budget.stills(Budget.admit_all(vs, Image.room_new())))
  Budget.Within<Budget.exact_bytes(Budget.stills(Budget.admit_all(vs, Image.room_new()))),
    Image.image_request_cap()>
# Policy and classifier soundness
# -------------------------------

# LAW: STORE has its exact mutating effect and is always classified as writing
law store_classifies_as_writing:
  for uids: List<&2, U32>
  for add: Bool
  for flag: I.Flag
  ({I.effect(I.CStore{uids, add, flag}) == I.EMail{} : I.Effect} &
   {I.writes(I.effect(I.CStore{uids, add, flag})) == True{} : Bool} &
   {I.any_writes([I.CStore{uids, add, flag}]) == True{} : Bool})

# LAW: COPY has its exact mutating effect and is always classified as writing
law copy_classifies_as_writing:
  for uids: List<&2, U32>
  for dest: String
  ({I.effect(I.CCopy{uids, dest}) == I.ECopy{} : I.Effect} &
   {I.writes(I.effect(I.CCopy{uids, dest})) == True{} : Bool} &
   {I.any_writes([I.CCopy{uids, dest}]) == True{} : Bool})

# LAW: MOVE has its exact mutating effect and is always classified as writing
law move_classifies_as_writing:
  for uids: List<&2, U32>
  for dest: String
  ({I.effect(I.CMove{uids, dest}) == I.EMail{} : I.Effect} &
   {I.writes(I.effect(I.CMove{uids, dest})) == True{} : Bool} &
   {I.any_writes([I.CMove{uids, dest}]) == True{} : Bool})

# LAW: EXPUNGE has its exact mutating effect and is always classified as writing
law expunge_classifies_as_writing:
  for uids: List<&2, U32>
  ({I.effect(I.CExpunge{uids}) == I.EExpunge{} : I.Effect} &
   {I.writes(I.effect(I.CExpunge{uids})) == True{} : Bool} &
   {I.any_writes([I.CExpunge{uids}]) == True{} : Bool})

# LAW: APPEND has its exact mutating effect and is always classified as writing
law append_classifies_as_writing:
  for mbox: String
  for flags: List<&2, I.Flag>
  for msg: String
  ({I.effect(I.CAppend{mbox, flags, msg}) == I.EMail{} : I.Effect} &
   {I.writes(I.effect(I.CAppend{mbox, flags, msg})) == True{} : Bool} &
   {I.any_writes([I.CAppend{mbox, flags, msg}]) == True{} : Bool})

# LAW: CREATE has its exact mutating effect and is always classified as writing
law create_classifies_as_writing:
  for mbox: String
  ({I.effect(I.CCreate{mbox}) == I.EFolder{} : I.Effect} &
   {I.writes(I.effect(I.CCreate{mbox})) == True{} : Bool} &
   {I.any_writes([I.CCreate{mbox}]) == True{} : Bool})

# LAW: RENAME has its exact mutating effect and is always classified as writing
law rename_classifies_as_writing:
  for from: String
  for to: String
  ({I.effect(I.CRename{from, to}) == I.EFolder{} : I.Effect} &
   {I.writes(I.effect(I.CRename{from, to})) == True{} : Bool} &
   {I.any_writes([I.CRename{from, to}]) == True{} : Bool})

# LAW: SUBSCRIBE has its exact mutating effect and is always classified as writing
law subscribe_classifies_as_writing:
  for mbox: String
  ({I.effect(I.CSubscribe{mbox}) == I.EFolder{} : I.Effect} &
   {I.writes(I.effect(I.CSubscribe{mbox})) == True{} : Bool} &
   {I.any_writes([I.CSubscribe{mbox}]) == True{} : Bool})

# LAW: UNSUBSCRIBE has its exact mutating effect and is always classified as writing
law unsubscribe_classifies_as_writing:
  for mbox: String
  ({I.effect(I.CUnsubscribe{mbox}) == I.EFolder{} : I.Effect} &
   {I.writes(I.effect(I.CUnsubscribe{mbox})) == True{} : Bool} &
   {I.any_writes([I.CUnsubscribe{mbox}]) == True{} : Bool})

# LAW: SELECT has its exact mutating effect and is always classified as writing
law select_classifies_as_writing:
  for mbox: String
  ({I.effect(I.CSelect{mbox}) == I.ESelect{} : I.Effect} &
   {I.writes(I.effect(I.CSelect{mbox})) == True{} : Bool} &
   {I.any_writes([I.CSelect{mbox}]) == True{} : Bool})

# LAW: the plan classifier checks every command, not only the first one
law any_writes_checks_each_command:
  for command: I.Cmd
  for rest: List<&2, I.Cmd>
  ({I.any_writes([]) == False{} : Bool} &
   {I.any_writes(command <> rest) ==
     (I.writes(I.effect(command)) || I.any_writes(rest)) : Bool})

# LAW: saving a draft is exactly one APPEND of its message, marked Draft and Seen
law draft_is_exact_append:
  for drafts: String
  for msg: String
  {Ops.plan_draft(drafts, msg) ==
    [I.CAppend{drafts, [I.FDraft{}, I.FSeen{}], msg}] : List<&2, I.Cmd>}

# LAW: a helper that never started is not an uncertain mailbox change
law refused_helper_is_not_lost:
  for msg: String
  {Policy.helper_lost(Policy.ProcRefused{msg}) == False{} : Bool}

def sending_call(op: Ops.Op, args: J.Json) -> Bool:
  match op:
    case Ops.OSend{}:
      True{}
    case Ops.OReply{}:
      Bool.not(Maybe.default(&2, Bool, J.as_bool(J.get(args, "as_draft")), False{}))
    case Ops.OForward{}:
      Bool.not(Maybe.default(&2, Bool, J.as_bool(J.get(args, "as_draft")), False{}))
    case _:
      False{}

# LAW: only Send and non-draft Reply or Forward calls send over SMTP
law sending_calls_are_exact:
  for op: Ops.Op
  for args: J.Json
  {Policy.sends(op, args) == sending_call(op, args) : Bool}

# LAW: read-only refuses every call whose operation is not read-only
law read_only_refuses_writes:
  for +op: Ops.Op
  for args: J.Json
  for drafts: Bool
  for jev: Bool
  for write: {Ops.is_read_only(op) == False{} : Bool}
  {String.is_empty(Policy.refusal(op, args, True{}, drafts, jev)) == False{} : Bool}

# LAW: drafts-only refuses every call that sends over SMTP
law drafts_only_refuses_sends:
  for +op: Ops.Op
  for args: J.Json
  for +ro: Bool
  for +jev: Bool
  for sending: {Policy.sends(op, args) == True{} : Bool}
  {String.is_empty(Policy.refusal(op, args, ro, True{}, jev)) == False{} : Bool}

# LAW: Jev-off refuses every operation that needs Jev
law jev_off_refuses_jev_calls:
  for +op: Ops.Op
  for +args: J.Json
  for +ro: Bool
  for +drafts: Bool
  for needs: {Ops.needs_jev(op) == True{} : Bool}
  {String.is_empty(Policy.refusal(op, args, ro, drafts, False{})) == False{} : Bool}

# LAW: a Boolean switch outside the documented on and off values is bad
law malformed_switch_is_bad:
  for name: String
  for value: String
  for not_empty: {String.is_empty(value) == False{} : Bool}
  for not_zero: {String.eq(value, "0") == False{} : Bool}
  for not_false: {String.eq(String.to_lower(value), "false") == False{} : Bool}
  for not_one: {String.eq(value, "1") == False{} : Bool}
  for not_true: {String.eq(String.to_lower(value), "true") == False{} : Bool}
  {Policy.flag_value(name, value) ==
    Policy.FlagBad{name ++ " must be 1, true, 0, false or empty"} : Policy.Flag}

# LAW: a bad read-only switch rejects config, whatever the other settings are
law bad_read_only_rejects_config:
  for drafts_only: Policy.Flag
  for api_key_set: Bool
  for typesafe: Policy.Flag
  for content: String
  for zero_retention: Policy.Flag
  for images: Policy.Flag
  for key_file: String
  for msg: String
  {Result.is_done(&2, &2, String, Policy.Config,
    Policy.config_of(Policy.FlagBad{msg}, drafts_only, api_key_set, typesafe, content,
      zero_retention, images, key_file)) == False{} : Bool}

# LAW: a bad drafts-only switch rejects config, whatever the other settings are
law bad_drafts_only_rejects_config:
  for read_only: Policy.Flag
  for api_key_set: Bool
  for typesafe: Policy.Flag
  for content: String
  for zero_retention: Policy.Flag
  for images: Policy.Flag
  for key_file: String
  for msg: String
  {Result.is_done(&2, &2, String, Policy.Config,
    Policy.config_of(read_only, Policy.FlagBad{msg}, api_key_set, typesafe, content,
      zero_retention, images, key_file)) == False{} : Bool}

# LAW: a bad typesafe switch rejects config, whatever the other settings are
law bad_typesafe_rejects_config:
  for read_only: Policy.Flag
  for drafts_only: Policy.Flag
  for api_key_set: Bool
  for content: String
  for zero_retention: Policy.Flag
  for images: Policy.Flag
  for key_file: String
  for msg: String
  {Result.is_done(&2, &2, String, Policy.Config,
    Policy.config_of(read_only, drafts_only, api_key_set, Policy.FlagBad{msg}, content,
      zero_retention, images, key_file)) == False{} : Bool}

# LAW: a bad zero-retention switch rejects config, whatever the other settings are
law bad_zero_retention_rejects_config:
  for read_only: Policy.Flag
  for drafts_only: Policy.Flag
  for api_key_set: Bool
  for typesafe: Policy.Flag
  for content: String
  for images: Policy.Flag
  for key_file: String
  for msg: String
  {Result.is_done(&2, &2, String, Policy.Config,
    Policy.config_of(read_only, drafts_only, api_key_set, typesafe, content,
      Policy.FlagBad{msg}, images, key_file)) == False{} : Bool}

# LAW: a bad images switch rejects config, whatever the other settings are
law bad_images_rejects_config:
  for read_only: Policy.Flag
  for drafts_only: Policy.Flag
  for api_key_set: Bool
  for typesafe: Policy.Flag
  for content: String
  for zero_retention: Policy.Flag
  for key_file: String
  for msg: String
  {Result.is_done(&2, &2, String, Policy.Config,
    Policy.config_of(read_only, drafts_only, api_key_set, typesafe, content, zero_retention,
      Policy.FlagBad{msg}, key_file)) == False{} : Bool}
# A witness keeps the exact listed name and the folder's selectability,
# rather than assuming a name comparison or a bounded example is sound.
def listed_selectable(fs: List<&2, I.Folder>, +name: String) -> Type:
  match fs:
    case Nil{}:
      Empty
    case I.Folder{n, d, attrs} <> rest:
      Either<&1, &1,
        ({name == n : String} & {Policy.selectable(attrs) == True{} : Bool}),
        listed_selectable(rest, name)>

def resolved_in_listing(fs: List<&2, I.Folder>, role: Maybe<&2, String>) -> Type:
  match role:
    case None{}:
      Unit
    case Some{name}:
      listed_selectable(fs, name)

# LAW: every resolved role names a selectable folder in the original listing
law resolved_role_names_selectable_folder:
  for fs: List<&2, I.Folder>
  for +override: String
  for attr: String
  for a: String
  for b: String
  resolved_in_listing(fs, Policy.resolved_role(fs, override, attr, a, b))

# Mutation settings can prevent dispatch of the effect.

# LAW: a configured stop folder empties any folder creation plan
law configured_stop_folder_empties_create_plan:
  for plan: List<&2, I.Cmd>
  {Policy.admit_change(List<&2, I.Cmd>, Policy.configured_stop_folder_problem(Ops.OCreateFolder{}),
      [], _ => plan) == [] : List<&2, I.Cmd>}

# LAW: a configured stop folder empties any folder rename plan
law configured_stop_folder_empties_rename_plan:
  for plan: List<&2, I.Cmd>
  {Policy.admit_change(List<&2, I.Cmd>, Policy.configured_stop_folder_problem(Ops.ORenameFolder{}),
      [], _ => plan) == [] : List<&2, I.Cmd>}

# LAW: a listed stop folder empties any candidate mutation plan
law stop_folder_empties_change_plan:
  for folder: String
  for plan: List<&2, I.Cmd>
  {Policy.admit_change(List<&2, I.Cmd>, Policy.stop_folder_problem(Some{folder}), [],
      _ => plan) == [] : List<&2, I.Cmd>}

# LAW: a listed stop folder empties any candidate SMTP envelope
law stop_folder_empties_send_envelope:
  for folder: String
  for envelope: String
  {Policy.admit_change(String, Policy.stop_folder_problem(Some{folder}), "",
      _ => envelope) == "" : String}

# LAW: a change exceeding the available UID budget has an empty plan
law change_budget_empties_overweight_plan:
  for weight: Nat
  for available: Nat
  for plan: List<&2, I.Cmd>
  for over: {Nat.is_gt(weight, available) == True{} : Bool}
  {Policy.admit_change(List<&2, I.Cmd>, Policy.change_budget_problem(weight, available), [],
      _ => plan) == [] : List<&2, I.Cmd>}

def reserved_login_plan(-A: Type, r: Login.Reservation<A>) -> Maybe<&1, A>:
  match r:
    case Login.Refused{why}:
      None{}
    case Login.Reserved{plan, charges}:
      Some{plan}

# LAW: an over-budget request cannot produce the payload that would run its tool.
law over_budget_has_no_login_plan:
  for -A: Type
  for +cost: Nat
  for +budget: Nat
  for +now: Nat
  for +charges: Login.Charges()
  for plan: A
  for over: {Nat.is_gt(Nat.add(cost, Login.spent(Login.active(now, charges))), budget) == True{} : Bool}
  {reserved_login_plan(A, Login.reserve(A, cost, budget, now, charges, plan)) == None{} : Maybe<&1, A>}

# End policy and classifier soundness
# LAW: incomplete evidence without a positive reply never confirms absence.
law awaiting_incomplete_is_unknown:
  for valid: Bool
  {Await.classify.if(valid, False{}, False{}) == Await.Unknown{} : Await.Status}

# LAW: contact scans read only, and header fetches pin the discovered generation.
law contact_plans:
  for folder: String
  for since: String
  for address: String
  for uids: List<&2, U32>
  for uidv: U32
  ({I.any_writes(Ops.plan_contact_candidates(folder, address)) == False{} : Bool} &
   {I.any_writes(Ops.plan_contacts_search(folder, since)) == False{} : Bool} &
   {I.any_writes(Ops.plan_contacts_headers(folder, uids, uidv)) == False{} : Bool} &
   {Ops.plan_contacts_headers(folder, uids, uidv) ==
    [I.CExamine{folder}, I.CExpect{I.uidv_line(uidv)},
     I.CFetch{uids, [I.IUid{}, I.IDate{}, I.IContactHeaders{}]}] : List<&2, I.Cmd>})

# Scalar wire bytes, and production image state-machine budgets
# -------------------------------------------------------------
# The scalar law is unconditional: overflow safety follows from the cut's
# natural-number allowance, not an assumed U32 counter correspondence.
law prefix_fits_allowance:
  for s: String
  for left: U32
  Budget.Within<U32.to_nat(C.utf8_len(J.esc(Budget.prefix_text(Response.prefix(s, left))))), left>

# Every arbitrary draw history through the same transition used by bind_run
# bounds Used fates, including its pending image and final list reversal.
law image_bind_count_cap:
  for draws: List<&2, Maybe<&2, String>>
  for vs: List<&2, Image.Verdict>
  for corpus: String
  Budget.Within<BindBudget.used(False{}, List.reverse(&2, Image.Fate,
    BindBudget.accumulator(BindBudget.trace(draws,
      Image.BWalk{vs, corpus, Image.room_new(), []})))), Image.image_count_cap()>

law image_bind_byte_cap:
  for draws: List<&2, Maybe<&2, String>>
  for vs: List<&2, Image.Verdict>
  for corpus: String
  for exact: BindBudget.lengths_exact(List.reverse(&2, Image.Fate,
    BindBudget.accumulator(BindBudget.trace(draws,
      Image.BWalk{vs, corpus, Image.room_new(), []}))))
  Budget.Within<BindBudget.exact_used(List.reverse(&2, Image.Fate,
    BindBudget.accumulator(BindBudget.trace(draws,
      Image.BWalk{vs, corpus, Image.room_new(), []})))), Image.image_request_cap()>

# The whole-string premise uses unbounded wire weight, not a possibly wrapped
# U32 serialization counter for arbitrary mathematical strings.
law prefix_whole_when_room:
  for s: String
  for left: U32
  for extra: Nat
  for enough: {U32.to_nat(left) == Nat.add(WireBudget.utf8_weight(J.esc(s)), extra) : Nat}
  ({Budget.prefix_text(Response.prefix(s, left)) == s : String} &
   {U32.to_nat(Budget.prefix_left(Response.prefix(s, left))) == extra : Nat})

# The tagged representation assigns one group per item; UID identity and
# multiplicity survive the production classifier, not just the list length.
law brief_preserves_selected_uids:
  for ms: List<&2, I.Msg>
  for cs: List<&2, Contacts.Contact>
  for allowed: List<&2, String>
  for me: String
  {Brief.uids(Brief.items(ms, cs, allowed, me)) == Brief.message_uids(ms) : List<&2, U32>}

law brief_partitions_selected_uids:
  for ms: List<&2, I.Msg>
  for cs: List<&2, Contacts.Contact>
  for allowed: List<&2, String>
  for me: String
  for uid: U32
  {Brief.occurrences(Brief.uids(Brief.items(ms, cs, allowed, me)), uid) ==
   Brief.occurrences(Brief.message_uids(ms), uid) : Nat}

law brief_plans_write_nothing:
  for folder: String
  for checkpoint: Bool
  for since: U32
  {I.any_writes(Ops.plan_brief(folder, checkpoint, since)) == False{} : Bool}

law brief_preview_plan_writes_nothing:
  for folder: String
  for uids: List<&2, U32>
  for uidv: U32
  {I.any_writes(Ops.plan_brief_preview(folder, uids, uidv)) == False{} : Bool}

# Disabled candidate filters never hide a sampled message.
law awaiting_disabled_filters_keep_candidate:
  for n: AwaitThread.Node
  {Await.excluded(n, Await.Filters{False{}, False{}}) == False{} : Bool}

# An unseen snapshot is sealed only after its entire eligible selection fits.
law brief_complete_unseen_highwater:
  for after: U32
  for high: U32
  for last: U32
  {Brief.checkpoint(Brief.UnseenWindow{after, high}, False{}, last) == high : U32}

law brief_partial_unseen_prefix:
  for after: U32
  for high: U32
  for last: U32
  {Brief.checkpoint(Brief.UnseenWindow{after, high}, True{}, last) == last : U32}

law brief_arrivals_keep_prefix:
  for since: U32
  for more: Bool
  for last: U32
  {Brief.checkpoint(Brief.ArrivalWindow{since}, more, last) == last : U32}

# This equality is modulo 2^32, like both production counters. It does not
# establish that an arbitrary JSON value fits a natural byte allowance.
law json_serialized_bytes:
  for j: J.Json
  {C.utf8_len(J.show(j)) == Response.bytes(j) : U32}


law brief_range_writes_nothing:
  for folder: String
  for uidv: U32
  for after: U32
  for high: U32
  {I.any_writes(Ops.plan_brief_range(folder, uidv, after, high)) == False{} : Bool}

law brief_range_wire:
  for first: U32
  for last: U32
  {I.key_str(I.KUidRange{first, last}) == "UID " ++ U32.show(first) ++ ":" ++ U32.show(last) : String}

law brief_completed_has_no_continuation:
  for window: Brief.SelectionWindow
  for folder: String
  for uidv: U32
  for last: U32
  {Brief.next_cursor(window, False{}, folder, uidv, last) == J.JNull{} : J.Json}

law brief_unseen_filter_interval:
  for after: U32
  for high: U32
  for uid: U32
  {Brief.window_contains(Brief.UnseenWindow{after, high}, uid) ==
    (U32.is_gt(uid, after) && U32.is_le(uid, high)) : Bool}

# Destination UID evidence
# ------------------------

def reported_copyuid_sources(copy: Maybe<&2, I.CopyUid>, moved: List<&2, U32>) -> Bool:
  match copy:
    case None{}:
      True{}
    case Some{c}:
      I.copyuid_sources_match(c, moved)

# LAW: a reported COPYUID has exactly the source UIDs of the move
law copyuid_requires_matching_sources:
  for +copy: I.CopyUid
  for +moved: List<&2, U32>
  {reported_copyuid_sources(I.checked_copyuid(copy, moved), moved) == True{} : Bool}

# LAW: a role move uses the exact move plan into the resolved role, or no plan
law role_move_uses_resolved_destination:
  for mbox: String
  for uids: List<&2, U32>
  for resolved: String
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  ({Ops.plan_role_move(mbox, uids, Some{resolved}, move, uidplus, uidv) ==
      Ops.plan_move(mbox, uids, resolved, move, uidplus, uidv) : List<&2, I.Cmd>} &
    {Ops.plan_role_move(mbox, uids, None{}, move, uidplus, uidv) == [] : List<&2, I.Cmd>})

# Safe read text
# --------------

# LAW: the safe text transform removes every member of the hidden character class
law safe_read_text_has_no_hidden_characters:
  for text: String
  {Content.has_hidden(Content.safe_text(text)) == False{} : Bool}

# LAW: a zero removal count is equivalent to the absence of hidden characters
law safe_read_count_zero_iff_clean:
  for +text: String
  {Content.count_is_zero(Content.removed_count(text)) ==
    Bool.not(Content.has_hidden(text)) : Bool}

# Sign-in mail
# ------------

# LAW: a sensitive forward in block mode has no composition plan when any recipient lacks an explicit match
law sensitive_forward_needs_explicit_recipients:
  for +allow: List<&2, String>
  for +recipients: List<&2, String>
  for proof: {Otp.explicitly_allowed(allow, recipients) == False{} : Bool}
  {Otp.compose_plan(Otp.explicitly_allowed(allow, recipients)) ==
    None{} : Maybe<&2, Unit>}

# LAW: a matched scan step appends the prefix and marker and continues after the code
law matched_code_is_replaced:
  for +left: Nat
  for +c: Char
  for +tail: String
  for +n: Nat
  for +code: String
  for +rest: String
  for cue: Bool
  for leading: Bool
  for +out: String
  for +known: Map<&2, Bool>
  {Otp.scan.go(1n+left, SCon{c, tail}, Otp.Match{n, code, rest, cue}, leading, out, known) ==
    Otp.scan.go(left, rest, Otp.next_step(True{}, rest, False{}),
      False{}, String.reverse(String.take(SCon{c, tail}, n) ++ "[redacted]") ++ out,
      Map.set(&2, Bool, known, code, True{})) : String & Map<&2, Bool>}

# Compact UID search
# ------------------

# LAW: compact UID search is read-only in both capability modes.
law uid_search_writes_nothing:
  for mbox: String
  for keys: List<&2, I.Key>
  for esearch: Bool
  for within: Maybe<&2, Bool>
  {I.any_writes(Ops.plan_search_uids(mbox, keys, esearch, within)) == False{} : Bool}

# LAW: a guarded mark requires complete search evidence before the store.
law mark_script_requires_complete_search:
  for mbox: String
  for uids: List<&2, U32>
  for seen: Bool
  for uidv: U32
  {I.mutation_script(Ops.plan_mark(mbox, uids, seen, uidv)) ==
    I.script.line(I.CSelect{mbox}, 1) ++ I.crlf() ++
    I.script.line(I.CExpect{I.uidv_line(uidv)}, 2) ++ I.crlf() ++
    I.script.line(I.CSearch{[I.KUids{uids}]}, 2) ++ I.crlf() ++
    "=EXPECT-NO-CODE MESSAGELIMIT" ++ I.crlf() ++
    I.script.line(I.CStore{uids, seen, I.FSeen{}}, 3) ++ I.crlf() ++
    "=EXPECT-NO-CODE MESSAGELIMIT" ++ I.crlf() : String}

# LAW: the highest valid UID range round-trips while an overflowing bound fails.
law compact_mutation_uid_boundaries:
  ({SearchUids.mutation_set("4294967294:4294967295") ==
    Some{[4294967294, 4294967295]} : Maybe<&2, List<&2, U32>>} &
   {SearchUids.mutation_set("4294967295:4294967296") == None{} : Maybe<&2, List<&2, U32>>})

# Inline rule plans
# -----------------

# LAW: a rule preview has no change plan
law rules_preview_has_no_change_plan:
  for matches: List<&2, Ops.RuleMatch>
  for folder: String
  for folders: Ops.RuleFolders
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  {Ops.plan_rules(True{}, matches, folder, folders, move, uidplus, uidv) == []
    : List<&2, List<&2, I.Cmd>>}

# LAW: searching rule candidates writes nothing
law rules_search_writes_nothing:
  for folder: String
  for uids: List<&2, U32>
  for uidv: U32
  for keys: List<&2, I.Key>
  for within: Maybe<&2, Bool>
  {I.any_writes(Ops.plan_rules_search(folder, uids, uidv, keys, within)) == False{} : Bool}

# LAW: reading rule candidates writes nothing
law rules_read_writes_nothing:
  for folder: String
  for uids: List<&2, U32>
  for uidv: U32
  for body: Bool
  {I.any_writes(Ops.plan_rules_read(folder, uids, uidv, body)) == False{} : Bool}

# LAW: header-only rules never fetch a body
law rules_read_without_body_fetches_only_headers_and_metadata:
  for folder: String
  for uids: List<&2, U32>
  for uidv: U32
  {Ops.plan_rules_read(folder, uids, uidv, False{}) == [
    I.CExamine{folder}, I.CExpect{I.uidv_line(uidv)},
    I.CFetch{uids, [I.IUid{}, I.IFlags{}, I.ISize{}, I.IAllHeaders{}]}] : List<&2, I.Cmd>}

def rules_listed(fs: List<&2, I.Folder>, +dest: String) -> Bool:
  match fs:
    case Nil{}:
      False{}
    case I.Folder{name, _, attrs} <> tail:
      (I.same_name(name, dest) && Policy.selectable(attrs)) || rules_listed(tail, dest)

def rules_resolved(roles: List<&2, Maybe<&2, String>>, +dest: String) -> Bool:
  match roles:
    case Nil{}:
      False{}
    case None{} <> rest:
      rules_resolved(rest, dest)
    case Some{name} <> rest:
      I.same_name(name, dest) || rules_resolved(rest, dest)

def rules_advertised(fs: List<&2, I.Folder>, +dest: String) -> Bool:
  match fs:
    case Nil{}:
      False{}
    case I.Folder{name, _, attrs} <> rest:
      (Policy.recognized_role(attrs) && I.same_name(name, dest)) || rules_advertised(rest, dest)

def rules_role_exception(+folders: Policy.Folders, role: Maybe<&2, String>, which: String,
  dest: String) -> Bool:
  match role:
    case None{}:
      False{}
    case Some{+name}:
      Policy.rules_special_ok(folders, name, which) && I.same_name(name, dest)

def rules_forbidden(source: String, +dest: String, +folders: Policy.Folders) -> Bool:
  Policy.Folders{+listed, drafts, trash, sent, +junk, +archive} = folders
  (I.same_name(source, dest) || I.same_name("INBOX", dest) ||
    Ops.lower_eq(Ops.review_folder(), dest)) ||
    ((rules_resolved([drafts, trash, sent, junk, archive], dest) ||
      rules_advertised(listed, dest) || Ops.named_in(Policy.conventional_names(), dest)) &&
      Bool.not(rules_role_exception(folders, archive, "archive", dest) ||
        rules_role_exception(folders, junk, "junk", dest))) ||
    Bool.not(rules_listed(listed, dest))

# LAW: a forbidden move destination prevents the entire inline rule plan
law rules_forbidden_destinations_have_no_plan:
  for before: List<&2, Ops.RuleMatch>
  for after: List<&2, Ops.RuleMatch>
  for +folder: String
  for +discovered: Policy.Folders
  for name: String
  for label: String
  for +dest: String
  for uids: List<&2, U32>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  for forbidden: {rules_forbidden(folder, dest, discovered) == True{} : Bool}
  {Ops.plan_rules(False{}, List.append(&2, Ops.RuleMatch, before,
    Ops.RuleMatch{name, label, Ops.RuleMove{dest}, uids} <> after), folder,
    Policy.rule_folders(discovered), move, uidplus, uidv) == [] : List<&2, List<&2, I.Cmd>>}

# LAW: a UID assigned to two actions prevents the entire change plan
law rules_repeated_uids_have_no_plan:
  for matches: List<&2, Ops.RuleMatch>
  for folder: String
  for folders: Ops.RuleFolders
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  for repeated: {Ops.repeats(Ops.rule_uids(matches)) == True{} : Bool}
  {Ops.plan_rules(False{}, matches, folder, folders, move, uidplus, uidv) == []
    : List<&2, List<&2, I.Cmd>>}

# LAW: the first session for an inline rule action cannot delete or make folders
law rules_initial_actions_cannot_delete_or_make_folders:
  for action: Ops.RuleAction
  for folder: String
  for uids: List<&2, U32>
  for move: Bool
  for uidplus: Bool
  for uidv: U32
  ({I.any_expunges(Ops.plan_rule_action(action, folder, uids, move, uidplus, uidv))
      == False{} : Bool} &
   {I.any_marks_deleted(Ops.plan_rule_action(action, folder, uids, move, uidplus, uidv))
      == False{} : Bool} &
   {Ops.mailbox_changes(Ops.plan_rule_action(action, folder, uids, move, uidplus, uidv))
      == [] : List<&2, I.Cmd>})

# LAW: a section download requests its exact section and a bounded parent prefix
# together, after verifying the generation in a read-only mailbox.
law part_download_guarded:
  for mbox: String
  for uid: U32
  for uidv: U32
  for section: List<&2, U32>
  for max: U32
  {Ops.plan_part_download(mbox, uid, uidv, section, max) ==
    [I.CExamine{mbox}, I.CExpect{I.uidv_line(uidv)},
      I.CFetch{[uid], [I.IUid{}, I.IFlags{}, I.IDate{}, I.ISize{}, I.IHeaders{},
        I.IStructure{}, I.IPart{section, max}, I.IFull{16384}]}] : List<&2, I.Cmd>}

# Clean HTML projection
# ---------------------

# LAW: the assigned removal bucket gains the entire source span
law clean_ledger_charges_whole_span:
  for +bucket: Ledger.Bucket
  for +size: U32
  for +ledger: Ledger.Ledger
  {Ledger.count(bucket, Ledger.charge(bucket, size, ledger)) ==
    U32.add(Ledger.count(bucket, ledger), size) : U32}

# LAW: holding a pending span leaves every ledger bucket unchanged and carries both spans
law clean_ledger_hold_carries_span:
  for +ledger: Ledger.Ledger
  for +pending: U32
  for +width: U32
  {Ledger.step_apply(Ledger.HoldAll{}, ledger, pending, width) ==
    (ledger, (pending + width : U32)) : Ledger.Ledger & U32}

# Clean folded ranges
# -------------------

# LAW: putting the kept wire lines back beside the folded ranges restores the original wire lines
law clean_fold_reconstructs:
  for lines: List<&2, String>
  for flowed: Bool
  for delsp: Bool
  {Fold.reconstruct(lines, flowed, delsp) == lines : List<&2, String>}

# Condensed thread elision
# ------------------------

# LAW: every elided thread line equals, after normalisation, a line kept in an earlier message of the same result
law thread_elided_lines_were_kept:
  for msgs: List<&2, Fold.InMsg>
  {Fold.elisions_kept(msgs) == True{} : Bool}
