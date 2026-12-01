# Detect OTPs in readable mail and mask known values at the output boundary.

import Base
import ./imap.bend as I
import ./json.bend as J
import ./mime.bend as M
import ./nested.bend as Nested
import ./otp.bend as Otp
import ./response.bend as Response

type Matches is Data:
  Matches{hit: Bool, codes: Map<&2, Bool>}

def empty() -> Matches:
  Matches{False{}, Map.new(&2, Bool)}

def with_codes(+known: Map<&2, Bool>) -> Matches:
  match known:
    case MTip{}:
      Matches{False{}, known}
    case _:
      Matches{True{}, known}

def detected(m: Matches) -> Bool:
  Matches{hit, codes} = m
  hit

def codes(m: Matches) -> Map<&2, Bool>:
  Matches{hit, known} = m
  known

def add(m: Matches, r: Otp.Reading) -> Matches:
  Matches{hit, known} = m
  Otp.Reading{sensitive, hint, text, found} = r
  Matches{hit || sensitive, Map.union(&2, Bool, known, found)}

def first(+s: String, fallback: String) -> String:
  Bool.pick(String, String.is_empty(s), fallback, s)

def object(fields: J.Json) -> J.Json:
  J.JObj{fields}

# Both the whole read and the send gate use these same readable forms.
def body(+s: Otp.Reading, text: String, markup: String, +mask: Bool, known: Matches) -> Matches:
  +hint = Otp.hints(s)
  add(add(add(known, s), Otp.scan(text, hint, mask)), Otp.scan(M.html_text(markup), hint, mask))

def subject(+j: J.Json) -> String:
  first(Response.text(j, "subject"),
    Response.text(Maybe.default(&2, J.Json, J.get(j, "headers"), J.JNull{}), "subject"))

def related(j: J.Json, +mask: Bool, known: Matches) -> Matches:
  match j:
    case J.JObj{+items}:
      +obj = object(items)
      related(items, mask, body(Otp.scan(subject(obj), False{}, mask),
        Response.text(obj, "text"), Response.text(obj, "html"), mask, known))
    case J.JArr{items}:
      related(items, mask, known)
    case J.JCons{item, rest}:
      related(rest, mask, related(item, mask, known))
    case J.JKv{"attachments", value}:
      related(value, mask, known)
    case J.JKv{"message", value}:
      related(value, mask, known)
    case J.JKv{"content", value}:
      related(value, mask, known)
    case _:
      known

def is_attached(l: M.Leaf) -> Bool:
  M.Leaf{hs, raw} = l
  Nested.is_message(M.main_value(M.header(hs, "content-type")))

def attached_view(r: Result<&2, &2, String, J.Json>, raw: String, mask: Bool, known: Matches) ->
  Matches:
  match r:
    case Done{j}:
      related(j, mask, known)
    case Fail{why}:
      # The subject can still be displayed when the nested body cannot be decoded.
      related(Nested.summary(raw), mask, known)

def attached_one(nested: Bool, +l: M.Leaf, mask: Bool, known: Matches) -> Matches:
  match nested:
    case False{}:
      known
    case True{}:
      M.Leaf{hs, body} = l
      +raw = M.leaf_bytes(hs, body)
      attached_view(Nested.view(raw), raw, mask, known)

def attached(ls: List<&2, M.Leaf>, +mask: Bool, known: Matches) -> Matches:
  match ls:
    case Nil{}:
      known
    case +l <> t:
      attached(t, mask, attached_one(is_attached(l), l, mask, known))

def sensitive.parts(s: String, +p: M.Parts, known: Matches) -> Bool:
  M.Parts{text, html, atts} = p
  detected(body(Otp.scan(s, False{}, False{}), M.readable_text(p), html, False{}, known))

def sensitive(s: String, +ls: List<&2, M.Leaf>) -> Bool:
  sensitive.parts(s, M.parts_of(ls), attached(ls, False{}, empty()))

def html_escape(s: String, out: String) -> String:
  match s:
    case SNil{}:
      String.reverse(out)
    case SCon{'&', t}:
      html_escape(t, String.reverse("&amp;") ++ out)
    case SCon{'<', t}:
      html_escape(t, String.reverse("&lt;") ++ out)
    case SCon{'>', t}:
      html_escape(t, String.reverse("&gt;") ++ out)
    case SCon{c, t}:
      html_escape(t, SCon{c, out})

# An identifier field may also carry display text. The MIME parser decides
# which angle-bracket spans are actual IDs, including comment and quote rules.
type IdOutput is Data:
  IdOutput{pending: String, reversed: String}

type IdMask is Data:
  MaskDisplay{known: Map<&2, Bool>}
  DisplayOnly{}

def ids_flush(pending: String, out: String, mask: IdMask) -> String:
  match mask:
    case MaskDisplay{known}:
      String.reverse(Otp.redact_known(String.reverse(pending), known)) ++ out
    case DisplayOnly{}:
      pending ++ out

def id_token(rev: String, mask: IdMask) -> String:
  match mask:
    case MaskDisplay{_}:
      ">" ++ rev ++ "<"
    case DisplayOnly{}:
      "><"

def ids_end(valid: Bool, +rev: String, pending: String, out: String, +mask: IdMask) ->
  IdOutput:
  match valid:
    case True{}:
      IdOutput{"", id_token(rev, mask) ++ ids_flush(pending, out, mask)}
    case False{}:
      IdOutput{">" ++ rev ++ "<" ++ pending, out}

def id_valid(+id: String, list: Bool) -> Bool:
  match list:
    case False{}:
      M.msg_id.parts(String.split(id, '@'))
    case True{}:
      String.contains(id, ".") && M.msg_id.atom(id)

def ids_mask(s: String, mode: M.IdMode, buf: IdOutput, +list: Bool, +mask: IdMask) -> String:
  match s mode buf:
    case SNil{} M.IdToken{rev} IdOutput{pending, out}:
      String.reverse(ids_flush(rev ++ "<" ++ pending, out, mask))
    case SNil{} _ IdOutput{pending, out}:
      String.reverse(ids_flush(pending, out, mask))
    case SCon{'<', t} M.IdText{} IdOutput{pending, out}:
      ids_mask(t, M.IdToken{""}, IdOutput{pending, out}, list, mask)
    case SCon{'"', t} M.IdText{} IdOutput{pending, out}:
      ids_mask(t, M.IdQuoted{False{}}, IdOutput{SCon{'"', pending}, out}, list, mask)
    case SCon{'(', t} M.IdText{} IdOutput{pending, out}:
      ids_mask(t, M.IdComment{1, False{}}, IdOutput{SCon{'(', pending}, out}, list, mask)
    case SCon{c, t} M.IdText{} IdOutput{pending, out}:
      ids_mask(t, M.IdText{}, IdOutput{SCon{c, pending}, out}, list, mask)
    case SCon{+c, t} M.IdQuoted{esc} IdOutput{pending, out}:
      ids_mask(t, M.id_quoted(c, esc), IdOutput{SCon{c, pending}, out}, list, mask)
    case SCon{+c, t} M.IdComment{depth, esc} IdOutput{pending, out}:
      ids_mask(t, M.id_comment(c, depth, esc), IdOutput{SCon{c, pending}, out}, list, mask)
    case SCon{'>', t} M.IdToken{+rev} IdOutput{pending, out}:
      ids_mask(t, M.IdText{}, ids_end(id_valid(String.reverse(rev), list), rev, pending, out, mask),
        list, mask)
    case SCon{c, t} M.IdToken{rev} IdOutput{pending, out}:
      ids_mask(t, M.IdToken{SCon{c, rev}}, IdOutput{pending, out}, list, mask)

def protocol_prefix(+s: String, +n: Nat, known: Map<&2, Bool>) -> String:
  String.take(s, n) ++ Otp.redact_known(String.drop(s, n), known)

def date_width(+s: String) -> Nat:
  Bool.pick(Nat, U32.is_zero(I.internal_seconds(String.take(s, 26n))),
    Bool.pick(Nat, U32.is_zero(I.internal_seconds(String.take(s, 25n))), 0n, 25n), 26n)

def token_char(+c: Char, section: Bool) -> Bool:
  match section:
    case True{}:
      Char.is_digit(c) || Char.is_eq(c, '.')
    case False{}:
      Bool.not(Char.is_space(c) || Char.is_eq(c, '(') || Char.is_eq(c, ')'))

def token_more(s: String, section: Bool) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{c, t}:
      token_char(c, section)

def token_width(s: String, +section: Bool, n: Nat, more: Bool) -> Nat:
  match s more:
    case SCon{c, +t} True{}:
      token_width(t, section, Nat.add(n, 1n), token_more(t, section))
    case _ _:
      n

def token_mask(+s: String, +section: Bool, known: Map<&2, Bool>) -> String:
  protocol_prefix(s, token_width(s, section, 0n, token_more(s, section)), known)

def flags_mask(j: J.Json, +known: Map<&2, Bool>) -> J.Json:
  match j:
    case J.JCons{J.JStr{s}, rest}:
      J.JCons{J.str(token_mask(s, False{}, known)), flags_mask(rest, known)}
    case _:
      j

# Numbers already pass through the JSON walker unchanged. Classify the
# remaining identifier fields here, including fields with mixed content.
type Field is Data:
  Identifier{}
  MessageIds{}
  ListId{}
  InternalDate{}
  Section{}
  Keyword{}
  DisplayText{}

def field(key: String) -> Field:
  match key:
    case "folder":
      Identifier{}
    case "folders":
      Identifier{}
    case "destination":
      Identifier{}
    case "saved_to":
      Identifier{}
    case "next_cursor":
      Identifier{}
    case "next_continuation":
      Identifier{}
    case "category":
      Identifier{}
    case "new_category":
      Identifier{}
    case "assets":
      Identifier{}
    case "imap":
      Identifier{}
    case "smtp":
      Identifier{}
    case "address":
      Identifier{}
    case "domain":
      Identifier{}
    case "account":
      Identifier{}
    case "imap_host":
      Identifier{}
    case "special_use":
      Identifier{}
    case "allowlist_suggestion":
      Identifier{}
    case "path":
      Identifier{}
    case "uid_set":
      Identifier{}
    case "highest_modseq":
      Identifier{}
    case "parent":
      Identifier{}
    case "children":
      Identifier{}
    case "searched":
      Identifier{}
    case "candidates":
      Identifier{}
    case "categories":
      Identifier{}
    case "rcpt":
      Identifier{}
    case "mailto":
      Identifier{}
    case "https":
      Identifier{}
    case "message_id":
      MessageIds{}
    case "in_reply_to":
      MessageIds{}
    case "references":
      MessageIds{}
    case "list_id":
      ListId{}
    case "list-id":
      ListId{}
    case "group_key":
      ListId{}
    case "internal_date":
      InternalDate{}
    case "section":
      Section{}
    case "keyword":
      Keyword{}
    case _:
      DisplayText{}

def opaque(kind: Field) -> Bool:
  match kind:
    case Identifier{}:
      True{}
    case _:
      False{}

def field_mask(kind: Field, +value: String, known: Map<&2, Bool>) -> String:
  match kind:
    case Identifier{}:
      value
    case MessageIds{}:
      ids_mask(value, M.IdText{}, IdOutput{"", ""}, False{}, MaskDisplay{known})
    case ListId{}:
      ids_mask(value, M.IdText{}, IdOutput{"", ""}, True{}, MaskDisplay{known})
    case InternalDate{}:
      protocol_prefix(value, date_width(value), known)
    case Section{}:
      token_mask(value, True{}, known)
    case Keyword{}:
      token_mask(value, False{}, known)
    case DisplayText{}:
      Otp.redact_known(value, known)

def html_mask.view(changed: Bool, original: String, text: String) -> String:
  match changed:
    case False{}:
      original
    case True{}:
      "<pre>" ++ html_escape(text, "") ++ "</pre>"

def html_mask(+original: String, +known: Map<&2, Bool>) -> String:
  +text = M.html_text(original)
  +safe = Otp.redact_known(text, known)
  html_mask.view(Bool.not(String.eq(text, safe)) ||
    Bool.not(String.eq(original, Otp.redact_known(original, known))), original, safe)

def content_type(j: J.Json) -> Bool:
  String.eq(M.main_value(Response.text(j, "content_type")), "text/html")

type Content is Data:
  PlainContent{}
  HtmlContent{}
  EncodedContent{}

def content.of(encoding: String, j: J.Json) -> Content:
  match encoding:
    case "base64":
      EncodedContent{}
    case "text":
      Bool.pick(Content, content_type(j), HtmlContent{}, PlainContent{})
    case _:
      PlainContent{}

def content(+j: J.Json) -> Content:
  content.of(Response.text(j, "content_encoding"), j)

def text_form(+s: String, markup: Bool) -> String:
  match markup:
    case True{}:
      M.html_text(s)
    case False{}:
      s

def string_content(html: Bool, body: Bool, kind: Content) -> Content:
  match html body:
    case True{} _:
      HtmlContent{}
    case False{} True{}:
      kind
    case False{} False{}:
      PlainContent{}

def mask_string(kind: Content, key: String, value: String, known: Map<&2, Bool>) -> String:
  match kind:
    case EncodedContent{}:
      value
    case HtmlContent{}:
      html_mask(value, known)
    case PlainContent{}:
      field_mask(field(key), value, known)

def image_refs(items: J.Json) -> Bool:
  match items:
    case J.JCons{J.JStr{_}, _}:
      True{}
    case _:
      False{}

def mask_flags(flag_list: Bool, items: J.Json, known: Map<&2, Bool>) -> J.Json:
  match flag_list:
    case True{}:
      flags_mask(items, known)
    case False{}:
      items

def mask_values(+j: J.Json, mask: Bool, +known: Map<&2, Bool>, +kind: Content) -> J.Json:
  match j mask kind:
    case _ False{} _:
      j
    case J.JObj{+items} True{} _:
      J.JObj{mask_values(items, True{}, known, content(J.JObj{items}))}
    case J.JArr{items} True{} _:
      J.JArr{mask_values(items, True{}, known, PlainContent{})}
    case J.JCons{item, rest} True{} _:
      J.JCons{mask_values(item, True{}, known, kind), mask_values(rest, True{}, known, kind)}
    case J.JKv{+key, J.JArr{+items}} True{} _:
      +flags = String.eq(key, "flags") || String.eq(key, "keywords")
      keep = flags || opaque(field(key)) || (String.eq(key, "images") && image_refs(items))
      rows = mask_values(items, Bool.not(keep), known, PlainContent{})
      J.kv(key, J.JArr{mask_flags(flags, rows, known)})
    case J.JKv{+key, J.JStr{value}} True{} _:
      text = string_content(String.eq(key, "html"), String.eq(key, "content"), kind)
      J.kv(key, J.str(mask_string(text, key, value, known)))
    case J.JKv{+key, +child} True{} _:
      J.kv(key, mask_values(child, Bool.not(opaque(field(key))), known, PlainContent{}))
    case J.JStr{s} True{} _:
      J.str(Otp.redact_known(s, known))
    case _ _ _:
      j

def scan_record(+j: J.Json, parent: String, +mask: Bool, known: Matches) -> Matches:
  +encoding = Response.text(j, "content_encoding")
  +selected = String.eq(encoding, "text")
  +s = Otp.scan(first(subject(j), parent), False{}, mask)
  +part = Bool.pick(String, selected, text_form(Response.text(j, "content"),
    selected && content_type(j)), "")
  +source = body(s, Response.text(j, "text"), Response.text(j, "html"), mask, known)
  +nested = related(J.JCons{J.kv("attachments",
      Maybe.default(&2, J.Json, J.get(j, "attachments"), J.JNull{})),
    J.JCons{J.kv("content", Maybe.default(&2, J.Json, J.get(j, "content"), J.JNull{})), J.JEnd{}}},
    mask, source)
  add(add(nested, Otp.scan(part, Otp.hints(s), mask)),
    Otp.scan(Response.text(j, "preview"), Otp.hints(s), mask))

def label(j: J.Json) -> J.Json:
  match j:
    case J.JObj{items}:
      J.obj(List.append(&2, J.Json, J.unchain(items), [J.kv("sensitive", J.str("otp"))]))
    case _:
      j

def mask_display(j: J.Json, scan: Matches) -> J.Json:
  match scan:
    case Matches{True{}, known}:
      mask_values(j, True{}, known, PlainContent{})
    case _:
      j

def scanned_field(key: String) -> Bool:
  match key:
    case "subject":
      True{}
    case "text":
      True{}
    case "html":
      True{}
    case "content":
      True{}
    case "preview":
      True{}
    case _:
      False{}

def collect_value(scanned: Bool, kind: Field, value: String, known: Matches) -> Matches:
  match scanned kind:
    case True{} _:
      known
    case False{} Identifier{}:
      known
    case False{} MessageIds{}:
      add(known, Otp.scan(ids_mask(value, M.IdText{}, IdOutput{"", ""}, False{}, DisplayOnly{}),
        False{}, True{}))
    case False{} ListId{}:
      add(known, Otp.scan(ids_mask(value, M.IdText{}, IdOutput{"", ""}, True{}, DisplayOnly{}),
        False{}, True{}))
    case False{} _:
      add(known, Otp.scan(value, False{}, True{}))

# Discover every candidate before masking display fields at any depth.
def collect.go(j: J.Json, +parent: String, known: Matches, skip: Bool) -> Matches:
  match j skip:
    case _ True{}:
      known
    case J.JObj{+items} False{}:
      collect.go(items, "", scan_record(J.JObj{items}, parent, True{}, known), False{})
    case J.JArr{items} False{}:
      collect.go(items, parent, known, False{})
    case J.JCons{item, rest} False{}:
      collect.go(rest, parent, collect.go(item, parent, known, False{}), False{})
    case J.JKv{+key, J.JStr{value}} False{}:
      collect_value(scanned_field(key), field(key), value, known)
    case J.JKv{key, child} False{}:
      collect.go(child, "", known, opaque(field(key)))
    case J.JStr{value} False{}:
      add(known, Otp.scan(value, False{}, True{}))
    case _ False{}:
      known

def collect(j: J.Json, parent: String, known: Matches) -> Matches:
  collect.go(j, parent, known, False{})

def finish_json(+j: J.Json, parent: String, known: Matches) -> J.Json:
  mask_display(j, collect(j, parent, known))

def maybe_label(j: J.Json, hit: Bool) -> J.Json:
  match hit:
    case True{}:
      label(j)
    case False{}:
      j

def summaries(xs: J.Json) -> J.Json:
  match xs:
    case J.JCons{+j, t}:
      J.JCons{maybe_label(j, detected(scan_record(j, "", False{}, empty()))), summaries(t)}
    case _:
      xs

def messages(xs: List<&2, J.Json>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case J.JKv{"messages", J.JArr{items}} <> t:
      J.kv("messages", J.JArr{summaries(items)}) <> messages(t)
    case kv <> t:
      kv <> messages(t)

def read_json(j: J.Json, parent: String, mask: Bool, known: Matches) -> J.Json:
  match mask:
    case True{}:
      finish_json(j, parent, known)
    case False{}:
      j

def read(+fields: J.Json, +parent: String, mask: Bool, +known: Matches) -> J.Json:
  root = scan_record(J.JObj{fields}, parent, False{}, known)
  read_json(maybe_label(J.obj(messages(J.unchain(fields))), detected(root)), parent, mask, known)
