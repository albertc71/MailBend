import Base
import ./clean-html.bend as Clean
import ./clean-ledger.bend as Ledger
import ./clean-link.bend as Link
import ./json.bend as J
import ./mime.bend as M
import ./otp.bend as Otp
import ./otp-read.bend as OtpRead
import ./response.bend as Response
import ./fold.bend as Fold

type Attachment is Data:
  Attachment{cid: String, disposition: String}

def content_id(+raw: String) -> String:
  +id = String.trim(raw)
  Bool.pick(String, String.starts_with(id, "<") && String.ends_with(id, ">") &&
    M.no_ctl(id) && String.contains(id, "@"), id, "")

def attachment_fields(ls: List<&2, M.Leaf>) -> List<&2, Attachment>:
  match ls:
    case Nil{}:
      []
    case M.Leaf{+hs, _} <> t:
      Attachment{content_id(M.header(hs, "content-id")),
        M.main_value(M.header(hs, "content-disposition"))} <> attachment_fields(t)

def ids.put(+key: String, i: U32, +ids: Map<&2, U32>) -> Map<&2, U32>:
  match key:
    case SNil{}:
      ids
    case _:
      +old = Pair.snd(Map<&2, U32>, U32, Map.get(U32, 4294967294, ids, key))
      Map.set(&2, U32, ids, key, Bool.pick(U32, U32.is_eq(old, 4294967294), i, 4294967295))

def ids(xs: List<&2, Attachment>, +i: U32, index: Map<&2, U32>) -> Map<&2, U32>:
  match xs:
    case Nil{}:
      index
    case Attachment{cid, _} <> t:
      ids(t, (i + 1 : U32), ids.put(cid, i, index))

def permitted(+s: String, +mask: Maybe<&2, Map<&2, Bool>>) -> Bool:
  match mask:
    case None{}:
      True{}
    case Some{known}:
      String.eq(s, Otp.redact_known(s, known)) &&
        Bool.not(Otp.detected(Otp.scan(s, False{}, False{})))

def attachment.json(j: J.Json, +a: Attachment, +mask: Maybe<&2, Map<&2, Bool>>) -> J.Json:
  match j:
    case J.JObj{xs}:
      Attachment{+cid, +disposition} = a
      J.obj(List.append(&2, J.Json, J.unchain(xs),
        [J.kv("content_id", J.str(Bool.pick(String, permitted(cid, mask), cid, ""))),
         J.kv("disposition", J.str(Bool.pick(String, permitted(disposition, mask), disposition, "")))]))
    case _:
      j

def attachments(xs: J.Json, atts: List<&2, Attachment>, +mask: Maybe<&2, Map<&2, Bool>>) -> J.Json:
  match xs atts:
    case J.JCons{item, t} a <> tail:
      J.JCons{attachment.json(item, a, mask), attachments(t, tail, mask)}
    case _ _:
      xs

def image_rows(keys: List<&2, String>, +counts: Map<&2, U32>) -> List<&2, J.Json>:
  match keys:
    case Nil{}:
      []
    case +key <> t:
      n = Pair.snd(Map<&2, U32>, U32, Map.get(U32, 0, counts, key))
      J.obj([J.kv("attachment_index", J.JNum{key}), J.kv("count", J.num(n))]) <> image_rows(t, counts)

def conversion(+ledger: Ledger.Ledger, +images: Clean.ImageCounts) -> J.Json:
  Ledger.Ledger{text, markup, css, script, comment, hidden} = ledger
  Clean.ImageCounts{all, remote, pixels, +embedded} = images
  J.kv("text_conversion", J.obj([J.kv("from", J.str("html")),
    J.kv("source_bytes", J.num(Ledger.total(ledger))), J.kv("text_source_bytes", J.num(text)),
    J.kv("removed", J.obj([J.kv("css_bytes", J.num(css)), J.kv("script_bytes", J.num(script)),
      J.kv("comment_bytes", J.num(comment)), J.kv("hidden_bytes", J.num(hidden)),
      J.kv("markup_bytes", J.num(markup)), J.kv("images", J.num(all)),
      J.kv("remote_images", J.num(remote)), J.kv("tracking_pixels", J.num(pixels)),
      J.kv("embedded_images", J.arr(image_rows(Map.keys(&2, U32, embedded), embedded)))]))]))

def link_json(n: U32, +text: String, +target: Link.Link) -> J.Json:
  Link.Link{+href, kind, +destination} = target
  J.obj(List.append(&2, J.Json, [
    J.kv("n", J.num(n)), J.kv("text", J.str(text)), J.kv("href", J.str(href)),
    J.kv("kind", J.str(kind)), J.kv("text_host_mismatch", J.bool(Link.host_mismatch(href, destination, text)))
  ], Maybe.default(&2, List<&2, J.Json>,
    Maybe.map(&2, String, List<&2, J.Json>, s => [J.kv("unwrapped", J.str(s))], destination), [])))

def allowed(+row: Clean.Row, +mask: Maybe<&2, Map<&2, Bool>>) -> Bool:
  Clean.Row{text, Link.Link{href, _, unwrapped}} = row
  permitted(text, mask) && permitted(href, mask) &&
    permitted(Maybe.default(&2, String, unwrapped, ""), mask)

type Links is Data:
  Links{items: List<&2, J.Json>, omitted: U32}

def links.add(show: Bool, row: Clean.Row, n: U32, tail: Links) -> Links:
  match show:
    case True{}:
      Clean.Row{text, target} = row
      Links{items, omitted} = tail
      Links{link_json(n, text, target) <> items, omitted}
    case False{}:
      Links{items, omitted} = tail
      Links{items, (omitted + 1 : U32)}

def links(rows: List<&2, Clean.Row>, +n: U32, +mask: Maybe<&2, Map<&2, Bool>>) -> Links:
  match rows:
    case Nil{}:
      Links{[], 0}
    case +row <> t:
      +show = allowed(row, mask)
      links.add(show, row, n, links(t, (n + Bool.pick(U32, show, 1, 0) : U32), mask))

def attachments.json.rows(item: J.Json) -> Maybe<&2, J.Json>:
  match item:
    case J.JKv{key, J.JArr{rows}}:
      Bool.pick(Maybe<&2, J.Json>, String.eq(key, "attachments"), Some{rows}, None{})
    case _:
      None{}

# `later` is the rest with its own rows rewritten; only the first "attachments"
# row is rewritten, so a hit keeps the rest as it was.
def attachments.json.item(rows: Maybe<&2, J.Json>, item: J.Json, t: J.Json, later: J.Json,
  +atts: List<&2, Attachment>, +mask: Maybe<&2, Map<&2, Bool>>) -> J.Json:
  match rows:
    case Some{r}:
      J.JCons{J.kv("attachments", J.JArr{attachments(r, atts, mask)}), t}
    case None{}:
      J.JCons{item, later}

def attachments.json(fields: J.Json, +atts: List<&2, Attachment>, +mask: Maybe<&2, Map<&2, Bool>>)
  -> J.Json:
  match fields:
    case J.JCons{+item, +t}:
      attachments.json.item(attachments.json.rows(item), item, t, attachments.json(t, atts, mask),
        atts, mask)
    case _:
      fields

def emitted.text(fields: J.Json, +key: String, +replacement: Maybe<&2, String>) -> J.Json:
  match fields:
    case J.JCons{J.JKv{+name, +value}, t}:
      +shown = Bool.pick(Maybe<&2, String>, String.eq(name, key), replacement, None{})
      J.JCons{J.kv(name, Maybe.default(&2, J.Json, Maybe.map(&2, String, J.Json, J.str, shown), value)),
        emitted.text(t, key, replacement)}
    case _:
      fields

def mask_text(text: String, mask: Maybe<&2, Map<&2, Bool>>) -> String:
  match mask:
    case Some{known}:
      Otp.redact_known(text, known)
    case None{}:
      text

def rendered.json(rows: Links, +fields: J.Json, key: String, text: String, ledger: Ledger.Ledger,
  images: Clean.ImageCounts, omitted: U32, atts: List<&2, Attachment>,
  +mask: Maybe<&2, Map<&2, Bool>>, new_label: Bool) -> J.Json:
  Links{items, hidden} = rows
  +result = J.obj(List.append(&2, J.Json,
    J.unchain(attachments.json(emitted.text(fields, key, Some{mask_text(text, mask)}), atts, mask)),
    [conversion(ledger, images), J.kv("links", J.arr(items)),
      J.kv("links_omitted", J.num((omitted + hidden : U32)))]))
  OtpRead.maybe_label(result, new_label &&
    Bool.not(Maybe.is_some(&2, J.Json, J.get(J.JObj{fields}, "sensitive"))))

def rendered(view: Clean.View, fields: J.Json, key: String, atts: List<&2, Attachment>,
  +mask: Maybe<&2, Map<&2, Bool>>, new_label: Bool) -> J.Json:
  Clean.View{text, ledger, rows, omitted, images} = view
  rendered.json(links(rows, 1, mask), fields, key, text, ledger, images, omitted, atts, mask, new_label)

type Prepared is Data:
  Unchanged{known: OtpRead.Matches}
  Converted{key: String, view: Clean.View, atts: List<&2, Attachment>, known: OtpRead.Matches}

def matches(p: Prepared) -> OtpRead.Matches:
  match p:
    case Unchanged{known}:
      known
    case Converted{_, _, _, known}:
      known

# The clean text can show a code the legacy text hid, so it is scanned in
# both modes: show labels the read, and only mask also collects the codes.
def prepare.scan(+view: Clean.View, original: J.Json, parent: String,
  known: OtpRead.Matches, +mask: Bool) -> OtpRead.Matches:
  Clean.View{text, _, _, _, _} = view
  hint = Otp.hints(Otp.scan(OtpRead.first(OtpRead.subject(original), parent), False{}, mask))
  OtpRead.add(known, Otp.scan(text, hint, mask))

def prepare.render.with(key: String, +view: Clean.View, original: J.Json, files: List<&2, Attachment>,
  mask: Bool, parent: String, known: OtpRead.Matches) -> Prepared:
  Converted{key, view, files, prepare.scan(view, original, parent, known, mask)}

def prepare.render(key: String, html: String, original: J.Json, +atts: List<&2, Attachment>,
  mask: Bool, parent: String, known: OtpRead.Matches) -> Prepared:
  prepare.render.with(key, Clean.render(html, ids(atts, 0, Map.new(&2, U32))),
    original, atts, mask, parent, known)

def prepare.whole(original: J.Json, body: String, mask: Bool, parent: String,
  known: OtpRead.Matches, +html: String) -> Prepared:
  match html:
    case SNil{}:
      Unchanged{known}
    case _:
      files = attachment_fields(List.filter(~M.Leaf, ~M.is_file, M.message_leaves(body)))
      prepare.render("text", html, original, files, mask, parent, known)

def prepare.if(is_html: Bool, +original: J.Json, body: String, mask: Bool, parent: String,
  known: OtpRead.Matches) -> Prepared:
  match is_html:
    case True{}:
      prepare.render("content", Response.text(original, "content"), original, [], mask, parent, known)
    case False{}:
      prepare.whole(original, body, mask, parent, known, Response.text(original, "html"))

def prepare(+original: J.Json, body: String, mask: Bool, parent: String,
  known: OtpRead.Matches) -> Prepared:
  +is_html = String.eq(M.main_value(Response.text(original, "content_type")), "text/html") &&
    String.eq(Response.text(original, "content_encoding"), "text")
  prepare.if(is_html, original, body, mask, parent, known)

def apply(p: Prepared, original: J.Json, masked: J.Json, mask: Bool, parent: String) -> J.Json:
  match p masked mask:
    case Converted{key, view, atts, combined} J.JObj{fields} True{}:
      +all = OtpRead.collect(original, parent, combined)
      rendered(view, fields, key, atts, Some{OtpRead.codes(all)}, OtpRead.detected(all))
    case Converted{key, view, atts, _} J.JObj{fields} False{}:
      rendered(view, fields, key, atts, None{}, False{})
    case _ _ _:
      masked

def project(+original: J.Json, masked: J.Json, body: String, +mask: Bool, +parent: String,
  known: OtpRead.Matches) -> J.Json:
  apply(prepare(original, body, mask, parent, known), original, masked, mask, parent)

def range_json(r: Fold.Range) -> J.Json:
  Fold.Range{k, a, b, n} = r
  J.obj([J.kv("kind", J.str(k)), J.kv("first_line", J.num(a)),
    J.kv("last_line", J.num(b)), J.kv("bytes", J.num(n))])

def ranges_json(rs: List<&2, Fold.Range>) -> List<&2, J.Json>:
  match rs:
    case Nil{}:
      []
    case r <> t:
      range_json(r) <> ranges_json(t)

def fold_key.plain(selected: Bool) -> String:
  match selected:
    case True{}:
      "content"
    case False{}:
      "text"

def fold_key(p: Prepared, j: J.Json) -> String:
  match p:
    case Converted{key, _, _, _}:
      key
    case Unchanged{_}:
      fold_key.plain(Response.selected(j))

def flow_of(p: Prepared, body: String) -> Bool & Bool:
  match p:
    case Converted{_, _, _, _}:
      (False{}, False{})
    case Unchanged{_}:
      M.text_flow(body)

def attach_folded(j: J.Json, +key: String, +text: String, flowed: Bool, delsp: Bool) -> J.Json:
  match j:
    case J.JObj{fields}:
      +packed = Fold.project(String.lines(text), flowed, delsp)
      J.obj(List.append(&2, J.Json,
        J.unchain(emitted.text(fields, key, Some{Fold.shown_text(text, packed)})),
        [J.kv("folded", J.arr(ranges_json(Fold.ranges_of(packed))))]))
    case _:
      j

def with_folded.from(found: Bool & Bool, p: Prepared, +j: J.Json) -> J.Json:
  (flowed, delsp) = found
  +key = fold_key(p, j)
  attach_folded(j, key, Response.text(j, key), flowed, delsp)

def with_folded.go(+p: Prepared, j: J.Json, body: String) -> J.Json:
  with_folded.from(flow_of(p, body), p, j)

def with_folded.off(p: Prepared, body: String, j: J.Json) -> J.Json:
  match p body:
    case _ _:
      j

def with_folded(on: Bool, p: Prepared, j: J.Json, body: String) -> J.Json:
  match on:
    case True{}:
      with_folded.go(p, j, body)
    case False{}:
      with_folded.off(p, body, j)
