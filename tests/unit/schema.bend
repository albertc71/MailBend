# The generated MCP tool list: each tool's name, true hints, required
# arguments and typed parameters with their enums, then the length and a
# rolling hash of the whole JSON text, so any changed byte shows.

import Base
import ../../src/json.bend as J
import ../../src/schema.bend as Schema
import ../../src/ops.bend as Ops

def text_or(m: Maybe<&2, String>) -> String:
  Maybe.default(&2, String, m, "?")

def items_of(m: Maybe<&2, J.Json>) -> List<&2, J.Json>:
  Maybe.default(&2, List<&2, J.Json>, J.as_list(m), [])

def texts(xs: List<&2, J.Json>) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case h <> t:
      text_or(J.as_str(Some{h})) <> texts(t)

# The items joined by sep, or "-" when there are none.
def listed(xs: List<&2, String>, sep: String) -> String:
  match xs:
    case Nil{}:
      "-"
    case _:
      String.join(xs, sep)

def hint_names() -> List<&2, String>:
  ["readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint"]

def hints.put(set: Maybe<&2, Bool>, name: String, rest: List<&2, String>)
  -> List<&2, String>:
  match set:
    case Some{True{}}:
      name <> rest
    case _:
      rest

# The names of the annotations that are true.
def hints(+a: J.Json, names: List<&2, String>) -> List<&2, String>:
  match names:
    case Nil{}:
      []
    case +h <> t:
      hints.put(J.as_bool(J.get(a, h)), h, hints(a, t))

def enum_suffix(m: Maybe<&2, List<&2, J.Json>>) -> String:
  match m:
    case Some{xs}:
      "[" ++ String.join(texts(xs), "|") ++ "]"
    case None{}:
      ""

# One property as name:type, with its enum values when it has any.
def param(p: J.Json) -> String:
  match p:
    case J.JKv{k, +v}:
      kind = text_or(J.as_str(J.get(v, "type")))
      k ++ ":" ++ kind ++ enum_suffix(J.as_list(J.get(v, "enum")))
    case _:
      "?"

def params(items: J.Json) -> List<&2, String>:
  match items:
    case J.JCons{h, t}:
      param(h) <> params(t)
    case _:
      []

def properties(m: Maybe<&2, J.Json>) -> J.Json:
  match m:
    case Some{J.JObj{items}}:
      items
    case _:
      J.JEnd{}

def tool_line(+t: J.Json) -> String:
  +input = Maybe.default(&2, J.Json, J.get(t, "inputSchema"), J.JNull{})
  annotations = Maybe.default(&2, J.Json, J.get(t, "annotations"), J.JNull{})
  String.join([
    text_or(J.as_str(J.get(t, "name"))),
    listed(hints(annotations, hint_names()), ","),
    "required " ++ listed(texts(items_of(J.get(input, "required"))), ","),
    listed(params(properties(J.get(input, "properties"))), " ")], " | ")

def tool_lines(ts: List<&2, J.Json>) -> List<&2, String>:
  match ts:
    case Nil{}:
      []
    case h <> t:
      tool_line(h) <> tool_lines(t)

def policy_matches.op(op: Maybe<&2, Ops.Op>, +ann: J.Json) -> Bool:
  match op:
    case None{}:
      False{}
    case Some{+known}:
      ro = Maybe.default(&2, Bool, J.as_bool(J.get(ann, "readOnlyHint")), False{})
      destructive = Maybe.default(&2, Bool, J.as_bool(J.get(ann, "destructiveHint")), False{})
      Bool.not(Bool.xor(ro, Ops.is_read_only(known))) &&
        (Bool.not(Ops.is_destructive(known)) || destructive)

def policy_matches(ts: List<&2, J.Json>) -> Bool:
  match ts:
    case Nil{}:
      True{}
    case +t <> rest:
      name = text_or(J.as_str(J.get(t, "name")))
      ann = Maybe.default(&2, J.Json, J.get(t, "annotations"), J.JNull{})
      policy_matches.op(Ops.from_name(name), ann) && policy_matches(rest)

# h * 31 + c over every character, wrapping at 2^32.
def text_hash(s: String, h: U32) -> U32:
  match s:
    case SNil{}:
      h
    case SCon{c, t}:
      text_hash(t, ((h * 31 : U32) + Char.to_u32(c) : U32))

def main() -> IO(Unit):
  +text = Schema.tool_defs()
  +tools = items_of(J.parse(text))
  do IO<Unit>:
    IO.print(Nat.show(List.length(&2, J.Json, tools)) ++ " tools")
    IO.print(String.join(tool_lines(tools), "\n"))
    IO.print("operation policy agrees " ++ Bool.show(policy_matches(tools)))
    IO.print(Nat.show(String.length(text)) ++ " characters")
    IO.print("hash " ++ U32.show(text_hash(text, 0)))

#|33 tools
#|mail_probe | readOnlyHint,idempotentHint,openWorldHint | required - | -
#|mail_list_folders | readOnlyHint,idempotentHint,openWorldHint | required - | counts:boolean arrival_checkpoints:array
#|mail_search | readOnlyHint,idempotentHint,openWorldHint | required - | folder:string from:string to:string cc:string subject:string body:string text:string since:string before:string unseen:boolean seen:boolean flagged:boolean answered:boolean draft:boolean unanswered:boolean not_from:string keyword:string unkeyword:string header:object larger:integer smaller:integer sent_since:string sent_before:string newer_than:string older_than:string any_of:array none_of:array query:string cursor:string limit:integer projection:string[full|text|html|metadata|uids] max_response_bytes:integer include_sender:boolean
#|mail_get | readOnlyHint,idempotentHint,openWorldHint | required uid | folder:string uid:integer uidvalidity:integer view:string[safe] section:string nested_message:boolean attached_message_headers:boolean max_bytes:integer projection:string[full|text|html|metadata|clean] max_response_bytes:integer
#|mail_get_many | readOnlyHint,idempotentHint,openWorldHint | required uids,uidvalidity | folder:string uids:array uidvalidity:integer max_bytes:integer projection:string[full|text|html|metadata|clean] max_response_bytes:integer
#|mail_get_new | readOnlyHint,idempotentHint,openWorldHint | required - | folder:string start:string[now] since_uid:integer uidvalidity:integer limit:integer projection:string[full|text|html|metadata] max_response_bytes:integer include_sender:boolean
#|mail_brief | readOnlyHint,idempotentHint,openWorldHint | required - | folder:string continuation:object since_uid:integer uidvalidity:integer limit:integer preview:boolean projection:string[full|text|html|metadata] max_response_bytes:integer include_sender:boolean
#|mail_refresh | readOnlyHint,idempotentHint,openWorldHint | required uids,uidvalidity | folder:string uids:array uidvalidity:integer modseq:string
#|mail_get_thread | readOnlyHint,idempotentHint,openWorldHint | required uid | folder:string uid:integer uidvalidity:integer bodies:string[condensed] projection:string[full|text|html|metadata] max_response_bytes:integer include_sender:boolean
#|mail_awaiting_reply | readOnlyHint,idempotentHint,openWorldHint | required - | window_days:integer min_age_days:integer limit:integer exclude_lists:boolean exclude_automated:boolean
#|mail_contacts | readOnlyHint,idempotentHint,openWorldHint | required - | query:string window_days:integer limit:integer
#|mail_correspondents | readOnlyHint,idempotentHint,openWorldHint | required addresses | addresses:array window_days:integer limit:integer
#|mail_classify | readOnlyHint,openWorldHint | required uids | folder:string uids:array uidvalidity:integer within:string rank:boolean candidates:array
#|mail_triage | destructiveHint,openWorldHint | required uids,uidvalidity | folder:string uids:array uidvalidity:integer within:string hierarchical:boolean dry_run:boolean
#|mail_apply_rules | destructiveHint,openWorldHint | required rules | folder:string since_uid:integer query:string uidvalidity:integer rules:array dry_run:boolean
#|mail_get_attachment | openWorldHint | required uid | folder:string uid:integer uidvalidity:integer section:string index:integer filename:string dry_run:boolean
#|mail_mark_read | destructiveHint,idempotentHint,openWorldHint | required uidvalidity | folder:string uids:array uidvalidity:integer dry_run:boolean modseq:string uid_set:string
#|mail_mark_unread | destructiveHint,idempotentHint,openWorldHint | required uidvalidity | folder:string uids:array uidvalidity:integer dry_run:boolean modseq:string uid_set:string
#|mail_flag | destructiveHint,idempotentHint,openWorldHint | required uidvalidity | folder:string uids:array uidvalidity:integer colour:string[red|orange|yellow|green|blue|purple|grey] dry_run:boolean modseq:string uid_set:string
#|mail_unflag | destructiveHint,idempotentHint,openWorldHint | required uidvalidity | folder:string uids:array uidvalidity:integer dry_run:boolean modseq:string uid_set:string
#|mail_tag | destructiveHint,idempotentHint,openWorldHint | required uids,uidvalidity,keyword | folder:string uids:array uidvalidity:integer keyword:string dry_run:boolean modseq:string
#|mail_untag | destructiveHint,idempotentHint,openWorldHint | required uids,uidvalidity,keyword | folder:string uids:array uidvalidity:integer keyword:string dry_run:boolean modseq:string
#|mail_move | destructiveHint,openWorldHint | required uidvalidity | folder:string uids:array destination:string destination_role:string[archive|junk] uidvalidity:integer dry_run:boolean uid_set:string
#|mail_archive | destructiveHint,openWorldHint | required uidvalidity | folder:string uids:array uidvalidity:integer dry_run:boolean uid_set:string
#|mail_label | destructiveHint,openWorldHint | required label,uidvalidity | folder:string uids:array label:string uidvalidity:integer dry_run:boolean uid_set:string
#|mail_trash | destructiveHint,openWorldHint | required uidvalidity | folder:string uids:array uidvalidity:integer dry_run:boolean uid_set:string
#|mail_delete | destructiveHint,openWorldHint | required uidvalidity,confirm | folder:string uids:array uidvalidity:integer confirm:string[permanently-delete] dry_run:boolean uid_set:string
#|mail_create_folder | openWorldHint | required name | name:string dry_run:boolean
#|mail_rename_folder | destructiveHint,openWorldHint | required from,to | from:string to:string dry_run:boolean
#|mail_save_draft | openWorldHint | required - | to:array cc:array bcc:array subject:string body:string in_reply_to:string references:string attachments:array dry_run:boolean
#|mail_send | openWorldHint | required - | to:array cc:array bcc:array subject:string body:string in_reply_to:string references:string attachments:array dry_run:boolean
#|mail_reply | openWorldHint | required uid,uidvalidity,body | folder:string uid:integer uidvalidity:integer body:string reply_all:boolean mark_answered:boolean bcc:array attachments:array quote:string[clean|full|none] as_draft:boolean dry_run:boolean
#|mail_forward | openWorldHint | required uid,uidvalidity,to | folder:string uid:integer uidvalidity:integer to:array cc:array bcc:array body:string attachments:array as_draft:boolean dry_run:boolean
#|operation policy agrees True
#|785468 characters
#|hash 4029366743
