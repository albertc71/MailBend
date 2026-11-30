# Detect OTPs in readable mail and mask known values at the output boundary.

import Base
import ./codec.bend as C
import ./jev.bend as Jev
import ./json.bend as J
import ./mime.bend as M
import ./nested.bend as Nested
import ./otp.bend as Otp
import ./policy.bend as Policy
import ./response.bend as Response

type Matches is Data:
  Matches{hit: Bool, codes: Map<&2, Bool>}

def empty() -> Matches:
  Matches{False{}, Map.new(&2, Bool)}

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

# String-encoded identifiers, timestamps, and protocol payloads. Numbers and
# booleans already keep their types in the walk.
def identifier(key: String) -> Bool:
  match key:
    case "message_id":
      True{}
    case "in_reply_to":
      True{}
    case "references":
      True{}
    case "internal_date":
      True{}
    case "section":
      True{}
    case "folder":
      True{}
    case "category":
      True{}
    case "new_category":
      True{}
    case "flags":
      True{}
    case "assets":
      True{}
    case _:
      False{}

def html_view(+original: String) -> String:
  match original:
    case SNil{}:
      original
    case _:
      "<pre>" ++ html_escape(M.html_text(original), "") ++ "</pre>"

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
    case J.JKv{"images", J.JArr{J.JCons{J.JStr{ref}, rest}}} True{} _:
      J.kv("images", J.JArr{J.JCons{J.JStr{ref}, rest}})
    case J.JKv{"content", J.JStr{s}} True{} EncodedContent{}:
      J.kv("content", J.str(s))
    case J.JKv{"content", J.JStr{s}} True{} HtmlContent{}:
      J.kv("content", J.str(Otp.redact_known(html_view(s), known)))
    case J.JKv{"html", J.JStr{s}} True{} _:
      J.kv("html", J.str(Otp.redact_known(html_view(s), known)))
    case J.JKv{+key, child} True{} _:
      J.kv(key, mask_values(child, Bool.not(identifier(key)), known, PlainContent{}))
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
  add(nested, Otp.scan(part, Otp.hints(s), mask))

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

def show_record(j: J.Json, mask: Bool, scan: Matches) -> J.Json:
  match mask scan:
    case True{} Matches{True{}, known}:
      label(mask_display(j, Matches{True{}, known}))
    case False{} Matches{True{}, known}:
      label(j)
    case _ _:
      j

def summaries(xs: J.Json, +mask: Bool, +mark: Bool) -> J.Json:
  match xs mark:
    case J.JCons{+j, t} True{}:
      J.JCons{show_record(j, mask, scan_record(j, "", mask, empty())), summaries(t, mask, mark)}
    case J.JCons{+j, t} False{}:
      J.JCons{mask_display(j, scan_record(j, "", True{}, empty())), summaries(t, mask, mark)}
    case _ _:
      xs

def messages(xs: List<&2, J.Json>, +mask: Bool, +mark: Bool) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case J.JKv{"messages", J.JArr{items}} <> t:
      J.kv("messages", J.JArr{summaries(items, mask, mark)}) <> messages(t, mask, mark)
    case kv <> t:
      kv <> messages(t, mask, mark)

def read(o: Policy.Out, parent: String, +mask: Bool, known: Matches) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{+fields}}:
      +j = object(fields)
      Policy.Ok{show_record(J.obj(messages(J.unchain(fields), mask, True{})), mask,
        scan_record(j, parent, mask, known))}
    case _:
      o

def mask_list(o: Policy.Out, mask: Bool) -> Policy.Out:
  match o mask:
    case Policy.Ok{J.JObj{fields}} True{}:
      Policy.Ok{J.obj(messages(J.unchain(fields), True{}, False{}))}
    case _ _:
      o

# The complete request already contains state for every tool. Discover codes
# from the mail objects, then scrub all its string values in one walk.
def request_matches(j: J.Json, known: Matches) -> Matches:
  match j:
    case J.JObj{+items}:
      +obj = object(items)
      request_matches(items, body(Otp.scan(subject(obj), False{}, True{}),
        Response.text(obj, "text"), "", True{}, known))
    case J.JArr{items}:
      request_matches(items, known)
    case J.JCons{item, rest}:
      request_matches(rest, request_matches(item, known))
    case J.JKv{key, val}:
      request_matches(val, known)
    case _:
      known

def request.bounded(ok: Bool, j: J.Json) -> Result<&2, &2, String, String>:
  match ok:
    case True{}:
      Done{J.show(j)}
    case False{}:
      Fail{"the masked TypeSafe request exceeds the request budget"}

def request.sized(+j: J.Json, state: J.Json, sizes: U32 & U32) ->
  Result<&2, &2, String, String>:
  (questions, longest) = sizes
  request.bounded(Jev.fits((Jev.overhead() + C.utf8_len(J.show(state)) : U32),
    questions, longest), j)

def request.questions(q: Maybe<&2, J.Json>) -> List<&2, J.Json>:
  match q:
    case Some{J.JObj{items}}:
      J.unchain(items)
    case _:
      []

def request.checked(+j: J.Json) -> Result<&2, &2, String, String>:
  request.sized(j, Maybe.default(&2, J.Json, J.get(j, "state"), J.JNull{}),
    Jev.entry.sizes(request.questions(J.get(j, "questions")), 0, 0))

def request.scrub(raw: String, j: J.Json, found: Matches) -> Result<&2, &2, String, String>:
  match found:
    case Matches{True{}, known}:
      request.checked(mask_display(j, Matches{True{}, known}))
    case _:
      Done{raw}

def request.parse(parsed: Maybe<&2, J.Json>, raw: String, known: Matches) ->
  Result<&2, &2, String, String>:
  match parsed:
    case None{}:
      Fail{"cannot mask the local TypeSafe request"}
    case Some{+j}:
      +state = Maybe.default(&2, J.Json, J.get(j, "state"), J.JNull{})
      request.scrub(raw, j, request_matches(state, known))

def request(+raw: String, known: Matches) -> Result<&2, &2, String, String>:
  request.parse(J.parse(raw), raw, known)
