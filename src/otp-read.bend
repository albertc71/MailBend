# Detect OTPs in readable mail and mask known values at the output boundary.

import Base
import ./otp-header.bend as Header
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

type Field is Data:
  Plain{}
  BodyText{}
  Markup{}
  HeaderPhrase{kind: Header.Header}
  JevEvidence{}
  Unchanged{}

# Display-text allowlist. Mixed headers and message containers carry their own context.
def field(key: String) -> Field:
  match key:
    case "subject":
      BodyText{}
    case "text":
      BodyText{}
    case "preview":
      BodyText{}
    case "snippet":
      BodyText{}
    case "html":
      Markup{}
    case "message_id":
      HeaderPhrase{Header.MessageIds{}}
    case "in_reply_to":
      HeaderPhrase{Header.MessageIds{}}
    case "references":
      HeaderPhrase{Header.MessageIds{}}
    case "list_id":
      HeaderPhrase{Header.ListId{}}
    case "group_key":
      HeaderPhrase{Header.ListId{}}
    case "filename":
      Plain{}
    case "display_name":
      Plain{}
    case "reasons":
      JevEvidence{}
    case "injection_reasons":
      JevEvidence{}
    case _:
      Unchanged{}

def selected.of(encoding: String, j: J.Json) -> Field:
  match encoding:
    case "text":
      Bool.pick(Field, String.eq(M.main_value(Response.text(j, "content_type")), "text/html"),
        Markup{}, BodyText{})
    case _:
      Unchanged{}

def selected(+j: J.Json) -> Field:
  selected.of(Response.text(j, "content_encoding"), j)

def selected_text(s: String, kind: Field) -> String:
  match kind:
    case Markup{}:
      M.html_text(s)
    case BodyText{}:
      s
    case _:
      ""

def scan_record(+j: J.Json, parent: String, +mask: Bool, known: Matches) -> Matches:
  +s = Otp.scan(first(subject(j), parent), False{}, mask)
  +source = body(s, Response.text(j, "text"), Response.text(j, "html"), mask, known)
  +part = selected_text(Response.text(j, "content"), selected(j))
  +with_part = add(source, Otp.scan(part, Otp.hints(s), mask))
  add(add(with_part, Otp.scan(Response.text(j, "preview"), Otp.hints(s), mask)),
    Otp.scan(Response.text(j, "snippet"), Otp.hints(s), mask))

def label(j: J.Json) -> J.Json:
  match j:
    case J.JObj{items}:
      J.obj(List.append(&2, J.Json, J.unchain(items), [J.kv("sensitive", J.str("otp"))]))
    case _:
      j

def scan_display(value: String, known: Matches) -> Matches:
  add(known, Otp.scan(value, False{}, True{}))

def scan_field(kind: Field, value: String, known: Matches) -> Matches:
  match kind:
    case Plain{}:
      scan_display(value, known)
    case HeaderPhrase{h}:
      scan_display(Header.render(value, h, Header.Evidence{}), known)
    case _:
      known

# These are parts of the current message, including its displayed attachment names.
def collect_fields(j: J.Json, known: Matches, +names: Bool) -> Matches:
  match j:
    case J.JCons{item, rest}:
      collect_fields(rest, collect_fields(item, known, names), names)
    case J.JObj{items}:
      collect_fields(items, known, False{})
    case J.JKv{key, J.JHeader{_, raw}}:
      scan_display(Header.render(raw, Header.kind(key), Header.Evidence{}), known)
    case J.JKv{key, J.JStr{s}}:
      scan_field(field(key), s, known)
    case J.JKv{"attachments", J.JArr{items}}:
      collect_fields(items, known, True{})
    case J.JKv{"headers", child}:
      collect_fields(child, known, False{})
    case J.JKv{"sender", child}:
      collect_fields(child, known, False{})
    case J.JStr{s}:
      scan_field(Bool.pick(Field, names, Plain{}, Unchanged{}), s, known)
    case _:
      known

def collect(+j: J.Json, parent: String, known: Matches) -> Matches:
  collect_fields(j, scan_record(j, parent, True{}, known), False{})

def mask_string(kind: Field, value: String, known: Map<&2, Bool>) -> J.Json:
  match kind:
    case Plain{}:
      J.str(Otp.redact_known(value, known))
    case BodyText{}:
      J.str(Otp.redact_known(value, known))
    case Markup{}:
      J.str(html_mask(value, known))
    case HeaderPhrase{h}:
      J.str(Header.render(value, h, Header.Mask{known}))
    case _:
      J.str(value)

def mask_header(key: String, j: J.Json, known: Map<&2, Bool>) -> J.Json:
  match j known:
    case J.JHeader{_, _} MTip{}:
      j
    case J.JHeader{_, raw} _:
      J.str(Header.render(raw, Header.kind(key), Header.Mask{known}))
    case _ _:
      j

def mask_leaf(+j: J.Json, kind: Field, +known: Map<&2, Bool>) -> J.Json:
  match j known:
    case _ MTip{}:
      j
    case J.JStr{s} _:
      mask_string(kind, s, known)
    case _ _:
      j

def mask_strings(j: J.Json, +known: Map<&2, Bool>) -> J.Json:
  match j:
    case J.JCons{item, rest}:
      J.JCons{mask_leaf(item, Plain{}, known), mask_strings(rest, known)}
    case _:
      j

def mask_values.field(+j: J.Json, kind: Field, known: Map<&2, Bool>, evidence: Bool) -> J.Json:
  match j kind evidence:
    case J.JArr{items} JevEvidence{} True{}:
      J.JArr{mask_strings(items, known)}
    case _ _ _:
      mask_leaf(j, kind, known)

type Scope is Data:
  RenderRecord{seed: Matches, parent: String, by_uid: Map<&2, Map<&2, Bool>>}
  RecordFields{known: Map<&2, Bool>, selected: Field, by_uid: Map<&2, Map<&2, Bool>>}
  ContentFields{known: Map<&2, Bool>, strings: Field}
  BriefGroups{messages: J.Json}

def child(node: J.Json, key: String) -> J.Json:
  Maybe.default(&2, J.Json, J.get(node, key), J.JNull{})

def no_codes_by_uid() -> Map<&2, Map<&2, Bool>>:
  Map.new(&2, Map<&2, Bool>)

def uid_codes(by_uid: Map<&2, Map<&2, Bool>>, uid: String) -> Map<&2, Bool>:
  Pair.snd(Map<&2, Map<&2, Bool>>, Map<&2, Bool>,
    Map.get(Map<&2, Bool>, Map.new(&2, Bool), by_uid, uid))

def listed_codes.go(rows: J.Json, +index: U32, by_uid: Map<&2, Map<&2, Bool>>)
  -> Map<&2, Map<&2, Bool>>:
  match rows:
    case J.JCons{row, rest}:
      listed_codes.go(rest, (index + 1 : U32), Map.set(&2, Map<&2, Bool>, by_uid,
        U32.show(index), codes(collect(row, "", empty()))))
    case _:
      by_uid

# Annotation facts number listed messages in response order.
def listed_codes(rows: J.Json) -> Map<&2, Map<&2, Bool>>:
  match rows:
    case J.JArr{items}:
      listed_codes.go(items, 1, no_codes_by_uid())
    case _:
      no_codes_by_uid()

def record_scope(+j: J.Json, parent: String, seed: Matches, +by_uid: Map<&2, Map<&2, Bool>>)
  -> Scope:
  uid = U32.show(Maybe.default(&2, U32, J.as_u32(J.get(j, "uid")), 0))
  initial = with_codes(Map.union(&2, Bool, codes(seed), uid_codes(by_uid, uid)))
  RecordFields{codes(collect(j, parent, initial)), selected(j), by_uid}

def group_codes.add(same: Bool, row: J.Json, known: Matches) -> Matches:
  match same:
    case True{}:
      collect(row, "", known)
    case False{}:
      known

def group_codes(j: J.Json, +key: String, known: Matches) -> Matches:
  match j:
    case J.JArr{items}:
      group_codes(items, key, known)
    case J.JCons{+row, rest}:
      same = String.eq(Response.text(row, "group_key"), key)
      group_codes(rest, key, group_codes.add(same, row, known))
    case _:
      known

def mask_values(+j: J.Json, +scope: Scope, +evidence: Bool) -> J.Json:
  match j scope:
    case J.JObj{+items} RenderRecord{seed, parent, by_uid}:
      J.JObj{mask_values(items, record_scope(J.JObj{items}, parent, seed, by_uid), evidence)}
    case J.JObj{items} BriefGroups{messages}:
      known = codes(group_codes(messages, Response.text(j, "group_key"), empty()))
      J.JObj{mask_values(items, RecordFields{known, Unchanged{}, no_codes_by_uid()}, evidence)}
    case J.JObj{items} ContentFields{known, strings}:
      J.JObj{mask_values(items, RecordFields{known, Unchanged{}, no_codes_by_uid()}, evidence)}
    case J.JObj{items} RecordFields{_, _, _}:
      J.JObj{mask_values(items, scope, evidence)}
    case J.JArr{items} _:
      J.JArr{mask_values(items, scope, evidence)}
    case J.JCons{item, rest} _:
      J.JCons{mask_values(item, scope, evidence), mask_values(rest, scope, evidence)}
    case J.JKv{"messages", value} RecordFields{_, _, by_uid}:
      J.kv("messages", mask_values(value, RenderRecord{empty(), "", by_uid}, evidence))
    case J.JKv{"contacts", value} RecordFields{_, _, _}:
      J.kv("contacts", mask_values(value, RenderRecord{empty(), "", no_codes_by_uid()}, evidence))
    case J.JKv{"parts", value} RecordFields{known, _, _}:
      J.kv("parts",
        mask_values(value, RenderRecord{with_codes(known), "", no_codes_by_uid()}, evidence))
    case J.JKv{"content", J.JObj{fields}} RecordFields{_, _, _}:
      J.kv("content",
        mask_values(J.JObj{fields}, RenderRecord{empty(), "", no_codes_by_uid()}, evidence))
    case J.JKv{"message", J.JObj{fields}} RecordFields{_, _, _}:
      J.kv("message",
        mask_values(J.JObj{fields}, RenderRecord{empty(), "", no_codes_by_uid()}, evidence))
    case J.JKv{"content", value} RecordFields{known, part, _}:
      J.kv("content", mask_leaf(value, part, known))
    case J.JKv{"attachments", J.JArr{items}} RecordFields{known, _, _}:
      J.kv("attachments", J.JArr{mask_values(items, ContentFields{known, Plain{}}, evidence)})
    case J.JKv{"headers", value} RecordFields{_, _, _}:
      J.kv("headers", mask_values(value, scope, evidence))
    case J.JKv{"sender", value} RecordFields{_, _, _}:
      J.kv("sender", mask_values(value, scope, evidence))
    case J.JKv{"jev", value} RecordFields{_, _, _}:
      J.kv("jev", mask_values(value, scope, True{}))
    case J.JKv{"signals", value} RecordFields{_, _, _}:
      J.kv("signals", mask_values(value, scope, evidence))
    case J.JKv{+key, J.JHeader{shown, raw}} RecordFields{known, _, _}:
      J.kv(key, mask_header(key, J.JHeader{shown, raw}, known))
    case J.JKv{+key, value} RecordFields{known, _, _}:
      J.kv(key, mask_values.field(value, field(key), known, evidence))
    case J.JStr{s} ContentFields{known, strings}:
      mask_leaf(J.str(s), strings, known)
    case _ _:
      j

def mask_display(j: J.Json, scan: Matches) -> J.Json:
  mask_values(j, RecordFields{codes(scan), Unchanged{}, no_codes_by_uid()}, False{})

def finish_fields(fs: J.Json, +messages: J.Json, +scope: Scope) -> J.Json:
  match fs:
    case J.JCons{J.JKv{"groups", value}, rest}:
      J.JCons{J.kv("groups", mask_values(value, BriefGroups{messages}, False{})),
        finish_fields(rest, messages, scope)}
    case J.JCons{field, rest}:
      J.JCons{mask_values(field, scope, False{}), finish_fields(rest, messages, scope)}
    case _:
      fs

def finish_json_with(+j: J.Json, parent: String, known: Matches,
  by_uid: Map<&2, Map<&2, Bool>>) -> J.Json:
  match j:
    case J.JObj{items}:
      J.JObj{finish_fields(items, child(j, "messages"), record_scope(j, parent, known, by_uid))}
    case _:
      mask_values(j, RenderRecord{known, parent, by_uid}, False{})

def finish_json(j: J.Json, parent: String, known: Matches) -> J.Json:
  finish_json_with(j, parent, known, no_codes_by_uid())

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
  root = related(fields, False{}, scan_record(J.JObj{fields}, parent, False{}, known))
  read_json(maybe_label(J.obj(messages(J.unchain(fields))), detected(root)), parent, mask, known)
