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

type DisplayChild is Data:
  AttachmentNames{}
  SenderAddresses{}
  DisplayRecord{}
  OtherChild{}

def display_child.name(key: String) -> DisplayChild:
  match key:
    case "attachments":
      AttachmentNames{}
    case "sender_addresses":
      SenderAddresses{}
    case "headers":
      DisplayRecord{}
    case "sender":
      DisplayRecord{}
    case _:
      OtherChild{}

def display_child(j: J.Json) -> DisplayChild:
  match j:
    case J.JKv{key, _}:
      display_child.name(key)
    case _:
      OtherChild{}

# Classify the key before matching JSON so recursive cases use small patterns.
def collect_fields.go(j: J.Json, known: Matches, +names: Bool, child: DisplayChild) -> Matches:
  match j child:
    case J.JCons{+item, +rest} _:
      collect_fields.go(rest, collect_fields.go(item, known, names, display_child(item)),
        names, display_child(rest))
    case J.JObj{+items} _:
      collect_fields.go(items, known, False{}, display_child(items))
    case J.JKv{key, J.JHeader{_, raw}} _:
      scan_display(Header.render(raw, Header.kind(key), Header.Evidence{}), known)
    case J.JKv{key, J.JStr{s}} _:
      scan_field(field(key), s, known)
    case J.JKv{_, J.JArr{+items}} AttachmentNames{}:
      collect_fields.go(items, known, True{}, display_child(items))
    case J.JKv{_, J.JArr{+items}} SenderAddresses{}:
      collect_fields.go(items, known, False{}, display_child(items))
    case J.JKv{_, +record} DisplayRecord{}:
      collect_fields.go(record, known, False{}, display_child(record))
    case J.JStr{s} _:
      scan_field(Bool.pick(Field, names, Plain{}, Unchanged{}), s, known)
    case _ _:
      known

def collect(+j: J.Json, parent: String, known: Matches) -> Matches:
  collect_fields.go(j, scan_record(j, parent, True{}, known), False{}, display_child(j))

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

def mask_header(key: String, j: J.Json, known: Map<&2, Bool>, line: Bool) -> J.Json:
  match j known line:
    case _ MTip{} _:
      j
    case J.JHeader{shown, raw} _ True{}:
      J.str(Header.mask_line(shown, raw, Header.kind(key), known))
    case J.JHeader{_, raw} _ False{}:
      J.str(Header.render(raw, Header.kind(key), Header.Mask{known}))
    case _ _ _:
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

type RecordKey is Data:
  MessageRows{}
  ContactRows{}
  PartRows{}
  SelectedContent{}
  NestedMessage{}
  AttachmentRows{}
  RecordData{}
  JevData{}
  OtherKey{}

def record_key.name(key: String) -> RecordKey:
  match key:
    case "messages":
      MessageRows{}
    case "contacts":
      ContactRows{}
    case "parts":
      PartRows{}
    case "content":
      SelectedContent{}
    case "message":
      NestedMessage{}
    case "attachments":
      AttachmentRows{}
    case "headers":
      RecordData{}
    case "sender":
      RecordData{}
    case "sender_addresses":
      RecordData{}
    case "signals":
      RecordData{}
    case "jev":
      JevData{}
    case _:
      OtherKey{}

def record_key(j: J.Json) -> RecordKey:
  match j:
    case J.JKv{key, _}:
      record_key.name(key)
    case _:
      OtherKey{}

# Classify keys before matching JSON structure so Bend does not expand strings
# into each path through the recursive match.
def mask_values.go(+j: J.Json, +scope: Scope, +evidence: Bool, +line: Bool, name: RecordKey) -> J.Json:
  match j scope name:
    case J.JObj{+items} RenderRecord{seed, parent, by_uid} _:
      J.JObj{mask_values.go(items, record_scope(J.JObj{items}, parent, seed, by_uid), evidence,
        line, record_key(items))}
    case J.JObj{+items} ContentFields{known, strings} _:
      J.JObj{mask_values.go(items, RecordFields{known, Unchanged{}, no_codes_by_uid()},
        evidence, line, record_key(items))}
    case J.JObj{+items} RecordFields{_, _, _} _:
      J.JObj{mask_values.go(items, scope, evidence, line, record_key(items))}
    case J.JArr{+items} _ _:
      J.JArr{mask_values.go(items, scope, evidence, line, record_key(items))}
    case J.JCons{+item, +rest} _ _:
      J.JCons{mask_values.go(item, scope, evidence, line, record_key(item)),
        mask_values.go(rest, scope, evidence, line, record_key(rest))}
    case J.JKv{key, +value} RecordFields{_, _, by_uid} MessageRows{}:
      J.kv(key, mask_values.go(value, RenderRecord{empty(), "", by_uid}, evidence, line, record_key(value)))
    case J.JKv{key, +value} RecordFields{_, _, _} ContactRows{}:
      J.kv(key, mask_values.go(value, RenderRecord{empty(), "", no_codes_by_uid()}, evidence,
        line, record_key(value)))
    case J.JKv{key, +value} RecordFields{known, _, _} PartRows{}:
      J.kv(key, mask_values.go(value, RenderRecord{with_codes(known), "", no_codes_by_uid()},
        evidence, line, record_key(value)))
    case J.JKv{key, J.JObj{fields}} RecordFields{known, _, _} SelectedContent{}:
      J.kv(key, mask_values.go(J.JObj{fields}, RenderRecord{with_codes(known), "", no_codes_by_uid()},
        evidence, True{}, OtherKey{}))
    case J.JKv{key, J.JObj{fields}} RecordFields{known, _, _} NestedMessage{}:
      J.kv(key, mask_values.go(J.JObj{fields}, RenderRecord{with_codes(known), "", no_codes_by_uid()},
        evidence, True{}, OtherKey{}))
    case J.JKv{key, value} RecordFields{known, part, _} SelectedContent{}:
      J.kv(key, mask_leaf(value, part, known))
    case J.JKv{key, J.JArr{+items}} RecordFields{known, _, _} AttachmentRows{}:
      J.kv(key, J.JArr{mask_values.go(items, ContentFields{known, Plain{}}, evidence, line,
        record_key(items))})
    case J.JKv{key, +value} RecordFields{_, _, _} RecordData{}:
      J.kv(key, mask_values.go(value, scope, evidence, line, record_key(value)))
    case J.JKv{key, +value} RecordFields{_, _, _} JevData{}:
      J.kv(key, mask_values.go(value, scope, True{}, line, record_key(value)))
    case J.JKv{+key, J.JHeader{shown, raw}} RecordFields{known, _, _} _:
      J.kv(key, mask_header(key, J.JHeader{shown, raw}, known, line))
    case J.JKv{+key, value} RecordFields{known, _, _} _:
      J.kv(key, mask_values.field(value, field(key), known, evidence))
    case J.JStr{s} ContentFields{known, strings} _:
      mask_leaf(J.str(s), strings, known)
    case _ _ _:
      j

def mask_values(+j: J.Json, scope: Scope, evidence: Bool) -> J.Json:
  mask_values.go(j, scope, evidence, False{}, record_key(j))

def mask_display(j: J.Json, scan: Matches) -> J.Json:
  mask_values(j, RecordFields{codes(scan), Unchanged{}, no_codes_by_uid()}, False{})

def brief_evidence.put(+key: String, row: J.Json,
  +groups: Map<&2, Map<&2, Bool>>) -> Map<&2, Map<&2, Bool>>:
  match key:
    case SNil{}:
      groups
    case _:
      seed = with_codes(uid_codes(groups, key))
      Map.set(&2, Map<&2, Bool>, groups, key, codes(collect(row, "", seed)))

def brief_evidence(rows: J.Json,
  groups: Map<&2, Map<&2, Bool>>) -> Map<&2, Map<&2, Bool>>:
  match rows:
    case J.JArr{items}:
      brief_evidence(items, groups)
    case J.JCons{+row, rest}:
      brief_evidence(rest, brief_evidence.put(Response.text(row, "group_key"), row, groups))
    case _:
      groups

def brief_key.has(keys: Map<&2, Bool>, key: String) -> Bool:
  Pair.snd(Map<&2, Bool>, Bool, Map.has(&2, Bool, keys, key))

# Reserve all raw keys before assigning changed keys. Two list phrases can
# mask to the same text, even though the builder counted them separately.
def brief_keys.reserve(rows: J.Json, keys: Map<&2, Bool>) -> Map<&2, Bool>:
  match rows:
    case J.JCons{row, rest}:
      brief_keys.reserve(rest, Map.set(&2, Bool, keys, Response.text(row, "group_key"), True{}))
    case _:
      keys

def brief_key.available(fuel: Nat, +base: String, +candidate: String, +used: Map<&2, Bool>, +n: U32,
  taken: Bool) -> String:
  match fuel taken:
    case 0n _:
      candidate
    case _ False{}:
      candidate
    case 1n+left True{}:
      +next = base ++ " [" ++ U32.show(n) ++ "]"
      brief_key.available(left, base, next, used, (n + 1 : U32), brief_key.has(used, next))

def brief_key.mask(+raw: String, known: Map<&2, Bool>) -> String:
  match known:
    case MTip{}:
      raw
    case _:
      +masked = Header.render(raw, Header.ListId{}, Header.Mask{known})
      original = Header.render(raw, Header.ListId{}, Header.Mask{Map.new(&2, Bool)})
      Bool.pick(String, String.eq(masked, original), raw, masked)

def brief_keys.go(rows: J.Json, +attempts: Nat, +evidence: Map<&2, Map<&2, Bool>>,
  +used: Map<&2, Bool>, +aliases: Map<&2, String>) -> Map<&2, String>:
  match rows:
    case J.JCons{row, +rest}:
      +key = Response.text(row, "group_key")
      +masked = brief_key.mask(key, uid_codes(evidence, key))
      +alias = brief_key.available(attempts, masked, masked, used, 1,
        Bool.not(String.eq(key, masked)) && brief_key.has(used, masked))
      brief_keys.go(rest, attempts, evidence, Map.set(&2, Bool, used, alias, True{}),
        Map.set(&2, String, aliases, key, alias))
    case _:
      aliases

def brief_keys(group_rows: J.Json, messages: J.Json) -> Map<&2, String>:
  match group_rows:
    case J.JArr{+rows}:
      # At most one raw and one emitted key are reserved per group.
      count = List.length(&2, J.Json, J.unchain(rows))
      attempts = Nat.add(Nat.mul(2n, count), 1n)
      brief_keys.go(rows, attempts, brief_evidence(messages, no_codes_by_uid()),
        brief_keys.reserve(rows, Map.new(&2, Bool)), Map.new(&2, String))
    case _:
      Map.new(&2, String)

def brief_key.apply(fields: J.Json, +aliases: Map<&2, String>) -> J.Json:
  match fields:
    case J.JCons{J.JKv{"group_key", J.JStr{+key}}, rest}:
      alias = Pair.snd(Map<&2, String>, String, Map.get(String, key, aliases, key))
      J.JCons{J.kv("group_key", J.str(alias)), rest}
    case J.JCons{field, rest}:
      J.JCons{field, brief_key.apply(rest, aliases)}
    case _:
      fields

def brief_keys.apply(rows: J.Json, +aliases: Map<&2, String>) -> J.Json:
  match rows:
    case J.JArr{items}:
      J.JArr{brief_keys.apply(items, aliases)}
    case J.JCons{J.JObj{fields}, rest}:
      J.JCons{J.JObj{brief_key.apply(fields, aliases)}, brief_keys.apply(rest, aliases)}
    case _:
      rows

def brief_fields.kv(keyed: Bool, key: String, value: J.Json, +aliases: Map<&2, String>) -> J.Json:
  match keyed:
    case True{}:
      J.kv(key, brief_keys.apply(value, aliases))
    case False{}:
      J.JKv{key, value}

def brief_fields.field(field: J.Json, +aliases: Map<&2, String>) -> J.Json:
  match field:
    case J.JKv{+key, value}:
      brief_fields.kv(String.eq(key, "groups") || String.eq(key, "messages"), key, value, aliases)
    case _:
      field

def brief_fields(fs: J.Json, +aliases: Map<&2, String>) -> J.Json:
  match fs:
    case J.JCons{field, rest}:
      J.JCons{brief_fields.field(field, aliases), brief_fields(rest, aliases)}
    case _:
      fs

def brief_aliases(j: J.Json, aliases: Map<&2, String>) -> J.Json:
  match j aliases:
    case _ MTip{}:
      j
    case J.JObj{items} _:
      J.JObj{brief_fields(items, aliases)}
    case _ _:
      j

def brief_rekey(+j: J.Json) -> J.Json:
  brief_aliases(j, brief_keys(child(j, "groups"), child(j, "messages")))

def finish_json_with(j: J.Json, parent: String, known: Matches,
  by_uid: Map<&2, Map<&2, Bool>>) -> J.Json:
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
