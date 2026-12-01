# Each selected message has one primary group. Header evidence is not trust.
import Base
import ./imap.bend as I
import ./json.bend as J
import ./mime.bend as M
import ./contacts.bend as C
import ./codec.bend as Codec
import ./message-metadata.bend as Meta
import ./sections.bend as Section

type Group is Data:
  People{}
  Lists{}
  Automated{}
  UnknownPeople{}

type Delivery is Data:
  Direct{}
  CcOnly{}
  OtherOrUnknown{}

type Item is Data:
  Item{message: I.Msg, group: Group, delivery: Delivery, list_key: String}

def preview_name_tail(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{c, t}:
      Char.is_lower(c) && preview_name_tail(t)

def preview_name(s: String) -> Bool:
  match s:
    case SCon{c, +t}:
      Char.is_upper(c) && Nat.is_le(String.length(t), 23n) && preview_name_tail(t)
    case SNil{}:
      False{}

def preview_named_greeting(words: List<&2, String>, +line: String, +lower: String) -> Bool:
  match words:
    case Nil{}:
      False{}
    case +word <> rest:
      (String.starts_with(lower, word ++ " ") &&
        preview_name(String.drop(line, Nat.add(String.length(word), 1n)))) ||
        preview_named_greeting(rest, line, lower)

def preview_greeting_content(+line: String, named: Bool) -> Bool:
  +lower = String.to_lower(line)
  +words = {["hi", "hello", "hey", "good morning", "good afternoon", "good evening"] : List<&2, String>}
  Codec.is_in(lower, words) || (named && preview_named_greeting("dear" <> words, line, lower))

def preview_greeting_end(rev: String) -> Bool:
  match rev:
    case SCon{',', t}:
      preview_greeting_content(String.reverse(t), True{})
    case SCon{'!', t}:
      preview_greeting_content(String.reverse(t), True{})
    case SCon{'.', t}:
      preview_greeting_content(String.reverse(t), False{})
    case _:
      preview_greeting_content(String.reverse(rev), False{})

def preview_greeting(leading: Bool, line: String) -> Bool:
  match leading:
    case True{}:
      preview_greeting_end(String.reverse(line))
    case False{}:
      False{}

def preview_next_quoted(lines: List<&2, String>, line: String) -> Bool:
  match lines line:
    case _ SCon{'>', _}:
      True{}
    case h <> t SNil{}:
      preview_next_quoted(t, String.trim(h))
    case _ _:
      False{}

def preview_quote_reply(marker: Bool, rest: List<&2, String>) -> Bool:
  match marker:
    case True{}:
      preview_next_quoted(rest, "")
    case False{}:
      False{}

def preview_tail_marker(line: String) -> Bool:
  Codec.is_in(line, ["-----original message-----", "---------- forwarded message ---------",
    "begin forwarded message:"])

def preview_lines(lines: List<&2, String>, +leading: Bool, stopped: Bool,
  +partial: Bool, +out: List<&2, String>) -> String & Bool:
  match lines stopped:
    case _ True{}:
      (String.join(List.reverse(&2, String, out), " "), True{})
    case Nil{} False{}:
      (String.join(List.reverse(&2, String, out), " "), partial)
    case h <> +t False{}:
      +s = String.trim(M.header_line.clean(h))
      +lower = String.to_lower(s)
      +stop = preview_tail_marker(lower)
      +reply = preview_quote_reply(String.starts_with(lower, "on ") && String.ends_with(lower, " wrote:"), t)
      +quoted = String.starts_with(s, ">")
      +skip = String.is_empty(s) || quoted || reply || preview_greeting(leading, s)
      preview_lines(t, leading && skip, stop, partial || quoted || reply,
        List.filter.put(String, s, out, Bool.not(skip || stop)))

# Bases used in Unicode 17's emoji-zwj-sequences.txt. Use these only for the
# ZWJ exception; the read-side hidden-character ranges still come from MIME.
def preview_emoji_base(c: Char) -> Bool:
  M.char_in(c, "🌈🌫🌾🍄🍋🍳🍼🎄🎓🎤🎨🏃🏄🏊🏋🏌🏫🏭🏳🏴🐈🐕🐦🐰🐻👁👦👧👨👩👮👯👰👱👳👷" ++
    "💁💂💆💇💋💥💨💫💻💼🔥🔧🔬🕵🗨😮😵😶🙂🙅🙆🙇🙋🙍🙎🚀🚒🚣🚴🚵🚶🟩🟫🤝🤦🤵🤷🤸🤹🤼🤽🤾" ++
    "🦯🦰🦱🦲🦳🦸🦹🦺🦼🦽🧍🧎🧏🧑🧒🧔🧖🧗🧘🧙🧚🧛🧜🧝🧞🧟🩰🩹🫯🫱🫲↔↕☠♀♂⚕⚖⚧⛓⛹✈❄❤➡⬛")

def preview_emoji_join(prev: Char, next: String) -> Bool:
  match next:
    case SCon{c, _}:
      preview_emoji_base(prev) && preview_emoji_base(c)
    case SNil{}:
      False{}

def preview_visible(s: String, +prev: Char, out: String, +partial: Bool,
  +formats: List<&2, M.Range>) -> String & Bool:
  match s:
    case SNil{}:
      (String.reverse(out), partial)
    case SCon{'\u{200D}', +t}:
      +keep = preview_emoji_join(prev, t)
      preview_visible(t, '\u{0}', M.header_line.clean.put(Bool.not(keep), '\u{200D}', out),
        partial || Bool.not(keep), formats)
    case SCon{+c, t}:
      +drop = Bool.not(M.char_in(c, "\t\r\n")) && M.is_hidden.in(c, formats)
      modifier = Char.is_eq(c, '\u{FE0F}') || Codec.between(Codec.u(c), 127995, 127999)
      preview_visible(t, Bool.pick(Char, modifier, prev, c),
        M.header_line.clean.put(drop, c, out), partial || drop, formats)

def preview_clip(rev: String) -> String:
  match rev:
    case SCon{'\u{200D}', t}:
      String.reverse(t)
    case _:
      String.reverse(rev)

def preview_json(text: Maybe<&2, String>, partial: Bool) -> List<&2, J.Json>:
  +value = Maybe.default(&2, String, text, "")
  +too_long = Nat.is_gt(String.length(value), 256n)
  clipped = preview_clip(String.reverse(String.trim(String.take(value, 256n))))
  [J.kv("preview", Meta.nullable(clipped)),
   J.kv("preview_partial", J.bool(partial || too_long))]

def bound_preview_pair(found: Bool, text_key: String, text: String, partial_key: String,
  partial: Bool, rest: J.Json) -> J.Json:
  match found:
    case True{}:
      J.chain(List.append(&2, J.Json, preview_json(Some{text}, partial), J.unchain(rest)))
    case False{}:
      J.JCons{J.kv(text_key, J.str(text)), J.JCons{J.kv(partial_key, J.bool(partial)), rest}}

# A redaction can expand the preview. Reapply its bound at the field pair.
def bound_preview_fields(fs: J.Json) -> J.Json:
  match fs:
    case J.JCons{J.JKv{+key, J.JStr{text}}, J.JCons{J.JKv{+flag, J.JBool{partial}}, rest}}:
      bound_preview_pair(String.eq(key, "preview") && String.eq(flag, "preview_partial"),
        key, text, flag, partial, bound_preview_fields(rest))
    case J.JCons{field, rest}:
      J.JCons{field, bound_preview_fields(rest)}
    case _:
      fs

def bound_preview_rows(rows: J.Json) -> J.Json:
  match rows:
    case J.JCons{J.JObj{fields}, rest}:
      J.JCons{J.JObj{bound_preview_fields(fields)}, bound_preview_rows(rest)}
    case _:
      rows

def bound_preview_array(messages: Bool, rows: J.Json) -> J.Json:
  match messages:
    case True{}:
      bound_preview_rows(rows)
    case False{}:
      rows

def bound_preview_list(fields: J.Json) -> J.Json:
  match fields:
    case J.JCons{J.JKv{+key, J.JArr{rows}}, rest}:
      J.JCons{J.kv(key, J.JArr{bound_preview_array(String.eq(key, "messages"), rows)}),
        bound_preview_list(rest)}
    case J.JCons{field, rest}:
      J.JCons{field, bound_preview_list(rest)}
    case _:
      fields

def bound_previews(j: J.Json) -> J.Json:
  match j:
    case J.JObj{fields}:
      J.JObj{bound_preview_list(fields)}
    case _:
      j

def preview_exact(status: Codec.Decoding) -> Bool:
  match status:
    case Codec.Exact{}:
      True{}
    case _:
      False{}

def preview_render(excerpt: String & Bool) -> List<&2, J.Json>:
  (text, partial) = excerpt
  preview_json(Some{text}, partial)

def preview_display(visible: String & Bool) -> List<&2, J.Json>:
  (text, partial) = visible
  preview_render(preview_lines(String.split(text, '\n'), True{}, False{}, partial, []))

def preview_decoded(d: Codec.Decoded, partial: Bool) -> List<&2, J.Json>:
  match d:
    case Codec.Decoded{_, Codec.TextDecoding{_, Codec.Unsupported{}}}:
      preview_json(None{}, True{})
    case Codec.Decoded{text, Codec.TextDecoding{_, status}}:
      formats = List.append(&2, M.Range, M.format_ranges(), M.read_tag_ranges())
      preview_display(preview_visible(text, '\u{0}', "", partial || Bool.not(preview_exact(status)), formats))

def preview_qp(s: String, +out: String, valid: Bool) -> String & Bool:
  match s valid:
    case _ False{}:
      (String.reverse(out), True{})
    case SNil{} True{}:
      (String.reverse(out), False{})
    case SCon{'=', SCon{'\r', SCon{'\n', t}}} True{}:
      preview_qp(t, out, True{})
    case SCon{'=', SCon{'\n', t}} True{}:
      preview_qp(t, out, True{})
    case SCon{'=', SCon{a, SCon{b, t}}} True{}:
      +hi = Codec.hex_val(a)
      +lo = Codec.hex_val(b)
      +hex = U32.is_lt(hi, 16) && U32.is_lt(lo, 16)
      preview_qp(t, Bool.pick(String, hex, SCon{Codec.chr((hi * 16 + lo : U32)), out}, out), hex)
    case SCon{'=', _} True{}:
      (String.reverse(out), True{})
    case SCon{'\r', SCon{'\n', t}} True{}:
      preview_qp(t, SCon{'\n', SCon{'\r', out}}, True{})
    case SCon{+c, t} True{}:
      +plain = Codec.between(Codec.u(c), 32, 126) || M.char_in(c, "\t\n")
      preview_qp(t, Bool.pick(String, plain, SCon{c, out}, out), plain)

# A padded quartet is terminal, even when further input follows it.
def preview_base64(s: String, group: Result<&2, &2, String, String>, out: String, last: Bool)
  -> String & Bool:
  match s group last:
    case _ Fail{_} _:
      (String.reverse(out), True{})
    case SNil{} Done{bytes} _:
      (String.reverse(String.reverse.go(bytes, out)), False{})
    case SCon{a, SCon{b, SCon{c, SCon{+d, t}}}} Done{bytes} False{}:
      preview_base64(t, Section.decode.if(True{}, False{}, SCon{a, SCon{b, SCon{c, SCon{d, SNil{}}}}}),
        String.reverse.go(bytes, out), Char.is_eq(d, '='))
    case _ Done{bytes} _:
      (String.reverse(String.reverse.go(bytes, out)), True{})

def preview_identity(s: String, +seven_bit: Bool, +out: String, valid: Bool) -> String & Bool:
  match s valid:
    case _ False{}:
      (String.reverse(out), True{})
    case SNil{} True{}:
      (String.reverse(out), False{})
    case SCon{'\r', SCon{'\n', t}} True{}:
      preview_identity(t, seven_bit, SCon{'\n', SCon{'\r', out}}, True{})
    case SCon{+c, t} True{}:
      +byte_ok = Bool.not(Char.is_eq(c, '\u{0}')) &&
        (Bool.not(seven_bit) || (U32.is_le(Codec.u(c), 127) && Bool.not(M.char_in(c, "\r\n"))))
      preview_identity(t, seven_bit, Bool.pick(String, byte_ok, SCon{c, out}, out), byte_ok)

def preview_transfer(encoding: String, raw: String) -> String & Bool:
  match encoding:
    case "base64":
      preview_base64(Section.compact(raw), Done{""}, "", False{})
    case "quoted-printable":
      preview_qp(Codec.qp_unpad(raw), "", True{})
    case "7bit":
      preview_identity(raw, True{}, "", True{})
    case "8bit":
      preview_identity(raw, False{}, "", True{})
    case _:
      (raw, False{})

type PreviewLeaf is Data:
  PreviewLeaf{decoded: Codec.Decoded, transfer_partial: Bool}

def preview_leaf_decoded(ct: String, transfer: String & Bool) -> PreviewLeaf:
  (bytes, partial) = transfer
  PreviewLeaf{M.leaf.decoded.lines(Codec.charset_prefix(M.leaf.charset(ct), bytes)), partial}

def preview_leaf_decode(ready: Bool, ct: String, encoding: String, raw: String)
  -> Maybe<&2, PreviewLeaf>:
  match ready:
    case True{}:
      Some{preview_leaf_decoded(ct, preview_transfer(encoding, raw))}
    case False{}:
      None{}

def preview_leaf_kind(k: M.PartKind, hs: List<&2, M.Hdr>, raw: String)
  -> Maybe<&2, PreviewLeaf>:
  M.PartKind{ct, typ, _, file} = k
  +encoding = M.main_value(M.header(hs, "content-transfer-encoding"))
  preview_leaf_decode(Bool.not(file) && String.eq(typ, "text/plain") &&
    Codec.is_in(encoding, ["", "7bit", "8bit", "binary", "base64", "quoted-printable"]),
    ct, encoding, raw)

def preview_leaf(ls: List<&2, M.Leaf>, found: Maybe<&2, PreviewLeaf>)
  -> Maybe<&2, PreviewLeaf>:
  match ls found:
    case _ Some{d}:
      Some{d}
    case Nil{} None{}:
      None{}
    case M.Leaf{+hs, body} <> t None{}:
      preview_leaf(t, preview_leaf_kind(M.part_kind(hs), hs, body))

def preview_mime.result(d: Maybe<&2, PreviewLeaf>, partial: Bool) -> List<&2, J.Json>:
  match d:
    case None{}:
      preview_json(None{}, True{})
    case Some{PreviewLeaf{decoded, transfer_partial}}:
      preview_decoded(decoded, partial || transfer_partial)

def preview_mime(leaves: List<&2, M.Leaf> & Bool, capped: Bool, empty: Bool) -> List<&2, J.Json>:
  (ls, cut) = leaves
  match empty:
    case True{}:
      preview_json(None{}, cut)
    case False{}:
      preview_mime.result(preview_leaf(ls, None{}), capped || cut)

def preview_bounded(ok: Bool, +raw: String, headers: String, +capped: Bool) -> List<&2, J.Json>:
  match ok:
    case True{}:
      leaves = M.inline_leaves.cut(M.head_of(M.split(headers)) ++ "\r\n\r\n" ++ raw, capped)
      preview_mime(leaves, capped, String.is_empty(raw))
    case False{}:
      preview_json(None{}, True{})

def preview(raw: Maybe<&2, String>, headers: String) -> List<&2, J.Json>:
  match raw:
    case None{}:
      preview_json(None{}, True{})
    case Some{+s}:
      +n = String.length(String.take(s, 4097n))
      preview_bounded(Nat.is_le(n, 4096n), s, headers, Nat.is_eq(n, 4096n))

type SelectionWindow is Data:
  ArrivalWindow{since: U32}
  UnseenWindow{after: U32, high: U32}

def window_mode(w: SelectionWindow) -> String:
  match w:
    case ArrivalWindow{s}:
      "arrivals"
    case UnseenWindow{l, h}:
      "unseen"

def window_floor(w: SelectionWindow) -> U32:
  match w:
    case ArrivalWindow{s}:
      s
    case UnseenWindow{l, h}:
      l

def window_contains(w: SelectionWindow, +u: U32) -> Bool:
  match w:
    case ArrivalWindow{s}:
      U32.is_gt(u, s)
    case UnseenWindow{l, h}:
      U32.is_gt(u, l) && U32.is_le(u, h)

def window_uids(xs: List<&2, U32>, +w: SelectionWindow) -> List<&2, U32>:
  match xs:
    case Nil{}:
      []
    case +u <> t:
      List.filter.put(U32, u, window_uids(t, w), window_contains(w, u))

def checkpoint(w: SelectionWindow, more: Bool, last: U32) -> U32:
  match w:
    case ArrivalWindow{s}:
      last
    case UnseenWindow{l, h}:
      Bool.pick(U32, more, last, h)

def checkpoint_basis(w: SelectionWindow, more: Bool) -> String:
  match w:
    case ArrivalWindow{s}:
      "selected_prefix"
    case UnseenWindow{l, h}:
      Bool.pick(String, more, "selected_prefix", "high_water")

# This is an untrusted consistency token, not authority or a frozen flag snapshot.
type UnseenCursor is Data:
  UnseenCursor{folder: String, uidv: U32, after: U32, high: U32}

def CursorResult() -> Data:
  Result<&2, &2, String, UnseenCursor>

def cursor_invalid() -> CursorResult():
  Fail{"invalid brief continuation: use next_continuation unchanged, without since_uid"}

def cursor_number.value(n: Maybe<&2, U32>, raw: String) -> Maybe<&2, U32>:
  match n:
    case Some{+v}:
      Bool.pick(Maybe<&2, U32>, String.eq(raw, U32.show(v)), Some{v}, None{})
    case None{}:
      None{}

def cursor_number(m: Maybe<&2, J.Json>) -> Maybe<&2, U32>:
  match m:
    case Some{J.JNum{+raw}}:
      cursor_number.value(U32.read(raw), raw)
    case _:
      None{}

# Six required fields plus an exact bounded member count reject unknown and
# duplicate members too: any such member displaces a required one.
def cursor_members(xs: J.Json, left: Nat) -> Bool:
  match xs left:
    case J.JEnd{} 0n:
      True{}
    case J.JCons{J.JKv{k, v}, t} 1n+n:
      cursor_members(t, n)
    case _ _:
      False{}

def cursor_checked(valid: Bool, f: String, v: U32, l: U32, h: U32) -> CursorResult():
  match valid:
    case True{}:
      Done{UnseenCursor{f, v, l, h}}
    case False{}:
      cursor_invalid()

def cursor_folder_valid(+f: String) -> Bool:
  Bool.not(String.is_empty(f)) && M.no_ctl(f) &&
    Nat.is_le(String.length(String.take(f, 4001n)), 4000n)

def cursor_values(version: Maybe<&2, U32>, mode: Maybe<&2, String>, folder: Maybe<&2, String>,
  uidv: Maybe<&2, U32>, after: Maybe<&2, U32>, high: Maybe<&2, U32>, members: Bool) -> CursorResult():
  match version mode folder uidv after high:
    case Some{ver} Some{m} Some{+f} Some{+v} Some{+l} Some{+h}:
      cursor_checked(members && U32.is_eq(ver, 1) && String.eq(m, "unseen") &&
        cursor_folder_valid(f) &&
        U32.is_gt(v, 0) && U32.is_le(l, h), f, v, l, h)
    case _ _ _ _ _ _:
      cursor_invalid()

def cursor_read(+j: J.Json) -> CursorResult():
  match j:
    case J.JObj{xs}:
      cursor_values(cursor_number(J.get(j, "version")), J.as_str(J.get(j, "mode")),
        J.as_str(J.get(j, "folder")), cursor_number(J.get(j, "uidvalidity")),
        cursor_number(J.get(j, "after_uid")), cursor_number(J.get(j, "high_uid")),
        cursor_members(xs, 6n))
    case _:
      cursor_invalid()

def cursor_json(c: UnseenCursor) -> J.Json:
  UnseenCursor{f, v, l, h} = c
  J.obj([J.kv("version", J.num(1)), J.kv("mode", J.str("unseen")),
    J.kv("folder", J.str(f)), J.kv("uidvalidity", J.num(v)),
    J.kv("after_uid", J.num(l)), J.kv("high_uid", J.num(h))])

def next_cursor(w: SelectionWindow, more: Bool, folder: String, uidv: U32, last: U32) -> J.Json:
  match w more:
    case UnseenWindow{l, h} True{}:
      cursor_json(UnseenCursor{folder, uidv, last, h})
    case _ _:
      J.JNull{}

def group_name(g: Group) -> String:
  match g:
    case People{}:
      "people"
    case Lists{}:
      "lists"
    case Automated{}:
      "automated"
    case UnknownPeople{}:
      "unknown_people"

def delivery_name(d: Delivery) -> String:
  match d:
    case Direct{}:
      "direct"
    case CcOnly{}:
      "cc_only"
    case OtherOrUnknown{}:
      "other_or_unknown"

def uid(m: I.Msg) -> U32:
  I.Msg{u, flags, date, size, hs, body, st} = m
  u

def classification_field(+name: String) -> Bool:
  String.eq(name, "from") || String.eq(name, "to") || String.eq(name, "cc") ||
    String.eq(name, "list-id") || String.eq(name, "auto-submitted") || String.eq(name, "precedence")

# Retain duplicate relevant fields; irrelevant header size is not classification evidence.
def classification_fields(xs: List<&2, M.Hdr>) -> List<&2, M.Hdr>:
  match xs:
    case Nil{}:
      []
    case +h <> t:
      M.Hdr{name, value} = h
      List.filter.put(M.Hdr, h, classification_fields(t), classification_field(name))

def evidence(hs: String) -> List<&2, M.Hdr>:
  classification_fields(M.headers(hs))

def fields_bytes(xs: List<&2, M.Hdr>) -> U32:
  match xs:
    case Nil{}:
      0
    case M.Hdr{+name, value} <> t:
      # Saturation also bounds the work on a single oversized value.
      +tail = fields_bytes(t)
      +size = (Codec.utf8_len(String.take(value, 4097n)) + Codec.utf8_len(name) + 4 : U32)
      Bool.pick(U32, U32.is_gt(size, 4096) || U32.is_gt(tail, 4096), 4097,
        (size + tail : U32))

def headers_bytes(complete: Bool, hs: String) -> Bool:
  match complete:
    case False{}:
      False{}
    case True{}:
      U32.is_le(fields_bytes(evidence(hs)), 4096)

def headers_small(m: I.Msg) -> Bool:
  I.Msg{u, flags, date, size, +hs, body, st} = m
  headers_bytes(String.ends_with(hs, "\r\n\r\n") || String.eq(hs, "\r\n"), hs)

def sender.one(xs: List<&2, String>) -> Maybe<&2, String>:
  match xs:
    case +s <> Nil{}:
      Bool.pick(Maybe<&2, String>, C.address_ok(s), Some{C.key(s)}, None{})
    case _:
      None{}

def sender.fields(valid: Bool, hs: List<&2, M.Hdr>) -> Maybe<&2, String>:
  match valid:
    case False{}:
      None{}
    case True{}:
      sender.one(C.tokens(C.values(hs, False{})))

def sender.small(small: Bool, m: I.Msg) -> Maybe<&2, String>:
  match small:
    case False{}:
      None{}
    case True{}:
      I.Msg{u, flags, date, size, hs, body, st} = m
      +fields = evidence(hs)
      sender.fields(Nat.is_eq(C.field_count(fields, "from"), 1n) &&
        C.valid_fields(C.values(fields, False{})), fields)

def sender(+m: I.Msg) -> Maybe<&2, String>:
  sender.small(headers_small(m), m)

def senders.put(a: Maybe<&2, String>, +seen: List<&2, String>)
  -> List<&2, String>:
  match a:
    case None{}:
      seen
    case Some{+s}:
      Bool.pick(List<&2, String>, List.contains(~String, ~String.eq, seen, s), seen,
        List.append(&2, String, seen, [s]))

def senders.go(ms: List<&2, I.Msg>, seen: List<&2, String>) -> List<&2, String>:
  match ms:
    case Nil{}:
      seen
    case m <> t:
      senders.go(t, senders.put(sender(m), seen))

def senders(ms: List<&2, I.Msg>) -> List<&2, String>:
  senders.go(ms, [])

def positive(c: C.Contact) -> Bool:
  C.Contact{address, name, count, latest, matches} = c
  U32.is_gt(count, 0)

def known.sender(a: Maybe<&2, String>, cs: List<&2, C.Contact>, allowed: List<&2, String>) -> Bool:
  match a:
    case None{}:
      False{}
    case Some{+s}:
      List.contains(~String, ~String.eq, allowed, s) && positive(C.find(cs, s))

def recipients_ok(xs: List<&2, String>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case x <> t:
      C.address_ok(x) && recipients_ok(t)

def recipient(xs: List<&2, String>, +me: String) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case x <> t:
      String.eq(C.key(x), me) || recipient(t, me)

def delivery.checked(valid: Bool, to: List<&2, String>, cc: List<&2, String>, +me: String)
  -> Delivery:
  match valid:
    case False{}:
      OtherOrUnknown{}
    case True{}:
      Bool.pick(Delivery, recipient(to, me), Direct{},
        Bool.pick(Delivery, recipient(cc, me), CcOnly{}, OtherOrUnknown{}))

def delivery(+hs: List<&2, M.Hdr>, +me: String) -> Delivery:
  +to = M.addr_list(M.header(hs, "to"))
  +cc = M.addr_list(M.header(hs, "cc"))
  delivery.checked(C.bare(me) && Nat.is_le(C.field_count(hs, "to"), 1n) &&
    Nat.is_le(C.field_count(hs, "cc"), 1n) && C.syntax(M.header(hs, "to")) &&
    C.syntax(M.header(hs, "cc")) && recipients_ok(to) && recipients_ok(cc), to, cc, me)

def bulk(+hs: List<&2, M.Hdr>) -> Meta.Bulk:
  Bool.pick(Meta.Bulk, Nat.is_le(C.field_count(hs, "list-id"), 1n) &&
    Nat.is_le(C.field_count(hs, "auto-submitted"), 1n) &&
    Nat.is_le(C.field_count(hs, "precedence"), 1n),
    Meta.bulk(M.header(hs, "list-id"), M.header(hs, "auto-submitted"),
      M.header(hs, "precedence")), Meta.Unspecified{})

def group(b: Meta.Bulk, known: Bool) -> Group:
  match b:
    case Meta.ListMail{}:
      Lists{}
    case Meta.AutoMail{}:
      Automated{}
    case Meta.PrecedenceBulk{}:
      Automated{}
    case Meta.Unspecified{}:
      Bool.pick(Group, known, People{}, UnknownPeople{})

def list_key(b: Meta.Bulk, s: String) -> String:
  match b:
    case Meta.ListMail{}:
      s
    case _:
      ""

def item.small(small: Bool, +m: I.Msg, cs: List<&2, C.Contact>,
  allowed: List<&2, String>, me: String) -> Item:
  match small:
    case False{}:
      Item{m, UnknownPeople{}, OtherOrUnknown{}, ""}
    case True{}:
      I.Msg{u, flags, date, size, hs, body, st} = m
      +fields = evidence(hs)
      +list_id = M.header(fields, "list-id")
      Item{m, group(bulk(fields), known.sender(sender(m), cs, allowed)),
        delivery(fields, me), list_key(bulk(fields), list_id)}

def item(+m: I.Msg, cs: List<&2, C.Contact>, allowed: List<&2, String>, me: String) -> Item:
  item.small(headers_small(m), m, cs, allowed, me)

def items(ms: List<&2, I.Msg>, +cs: List<&2, C.Contact>, +allowed: List<&2, String>, +me: String)
  -> List<&2, Item>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      item(m, cs, allowed, me) <> items(t, cs, allowed, me)

def item_uid(i: Item) -> U32:
  Item{m, g, d, k} = i
  uid(m)

def uids(xs: List<&2, Item>) -> List<&2, U32>:
  match xs:
    case Nil{}:
      []
    case i <> t:
      item_uid(i) <> uids(t)

def message_uids(ms: List<&2, I.Msg>) -> List<&2, U32>:
  match ms:
    case Nil{}:
      []
    case m <> t:
      uid(m) <> message_uids(t)

def occurrences(xs: List<&2, U32>, +u: U32) -> Nat:
  match xs:
    case Nil{}:
      0n
    case x <> t:
      (Bool.pick(Nat, U32.is_eq(x, u), 1n, 0n) + occurrences(t, u) : Nat)

def same_uids(xs: List<&2, U32>, ys: List<&2, U32>) -> Bool:
  match xs ys:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      U32.is_eq(x, y) && same_uids(xt, yt)
    case _ _:
      False{}
