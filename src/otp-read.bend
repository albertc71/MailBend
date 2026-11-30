# Present local sign-in mail detection in read results before projection.

import Base
import ./json.bend as J
import ./jev.bend as Jev
import ./mime.bend as M
import ./otp.bend as Otp
import ./policy.bend as Policy
import ./response.bend as Response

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

def display_field(k: String) -> Bool:
  match k:
    case "subject":
      True{}
    case "text":
      True{}
    case "from":
      True{}
    case "to":
      True{}
    case "cc":
      True{}
    case "reply_to":
      True{}
    case "filename":
      True{}
    case _:
      False{}

def redact_field(key: String, value: String, known: Map<&2, Bool>, display: Bool) -> J.Json:
  match display:
    case True{}:
      J.kv(key, J.str(Otp.redact_known(value, known)))
    case False{}:
      J.kv(key, J.str(value))

def metadata(j: J.Json, +known: Map<&2, Bool>) -> J.Json:
  match j:
    case J.JObj{fields}:
      J.JObj{metadata(fields, known)}
    case J.JArr{items}:
      J.JArr{metadata(items, known)}
    case J.JCons{item, rest}:
      J.JCons{metadata(item, known), metadata(rest, known)}
    case J.JKv{+key, J.JStr{value}}:
      redact_field(key, value, known, display_field(key))
    case J.JKv{key, child}:
      J.kv(key, metadata(child, known))
    case _:
      j

type OtpView is Data:
  OtpView{subject: String, text: String, html: String, content: Maybe<&2, String>,
    codes: Map<&2, Bool>}

def content_field(old: J.Json, content: Maybe<&2, String>, known: Map<&2, Bool>) -> J.Json:
  match content:
    case None{}:
      metadata(old, known)
    case Some{safe}:
      J.str(safe)

def field(kv: J.Json, view: OtpView) -> J.Json:
  match kv view:
    case J.JKv{"subject", old} OtpView{subject, text, html, content, codes}:
      J.kv("subject", J.str(subject))
    case J.JKv{"text", old} OtpView{subject, text, html, content, codes}:
      J.kv("text", J.str(text))
    case J.JKv{"html", old} OtpView{subject, text, html, content, codes}:
      J.kv("html", J.str(html))
    case J.JKv{"content", old} OtpView{subject, text, html, content, codes}:
      J.kv("content", content_field(old, content, codes))
    case _ OtpView{subject, text, html, content, codes}:
      metadata(kv, codes)

def fields(xs: List<&2, J.Json>, +view: OtpView) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      [J.kv("sensitive", J.str("otp"))]
    case kv <> t:
      field(kv, view) <> fields(t, view)

def html_view(mask: Bool, +original: String, text: String) -> String:
  match mask original:
    case True{} SCon{c, t}:
      "<pre>" ++ html_escape(text, "") ++ "</pre>"
    case _ _:
      original

def normalize(html: Bool, original: String) -> String:
  match html:
    case True{}:
      M.html_text(original)
    case False{}:
      original

def message.put(j: J.Json, view: OtpView, hit: Bool) -> J.Json:
  match j hit:
    case J.JObj{items} True{}:
      J.obj(fields(J.unchain(items), view))
    case _ _:
      j

type Matches is Data:
  Matches{hit: Bool, codes: Map<&2, Bool>}

def gather_reads(m: Matches, +subject: Otp.Reading, +body: Otp.Reading) -> Matches:
  Matches{hit, codes} = m
  Matches{hit || Otp.detected(subject) || Otp.detected(body),
    Map.union(&2, Bool, codes, Map.union(&2, Bool, Otp.matched(subject), Otp.matched(body)))}

def first(+s: String, fallback: String) -> String:
  Bool.pick(String, String.is_empty(s), fallback, s)

def inner_matches(+j: J.Json, +mask: Bool, known: Matches) -> Matches:
  +subj = Otp.scan(first(Response.text(j, "subject"), Response.text(
    Maybe.default(&2, J.Json, J.get(j, "headers"), J.JNull{}), "subject")), False{}, mask)
  gather_reads(known, subj, Otp.scan(Response.text(j, "text"), Otp.hints(subj), mask))

# Traverse only the containers that expose attached-message data.
def related(j: J.Json, +mask: Bool, known: Matches) -> Matches:
  match j:
    case J.JObj{+items}:
      related(items, mask, inner_matches(J.JObj{items}, mask, known))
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

type RecordScan is Data:
  RecordScan{subject: Otp.Reading, body: Otp.Reading, html: Otp.Reading,
    section: Otp.Reading, matches: Matches}

def collect.finish(+subject: Otp.Reading, +body: Otp.Reading, +html: Otp.Reading,
  +section: Otp.Reading, known: Matches) -> RecordScan:
  RecordScan{subject, body, html, section,
    gather_reads(gather_reads(known, subject, body), html, section)}

def collect(+j: J.Json, subject: String, html: String, part: String,
  part_html: Bool, +mask: Bool) -> RecordScan:
  +subj = Otp.scan(subject, False{}, mask)
  +hint = Otp.hints(subj)
  collect.finish(subj, Otp.scan(Response.text(j, "text"), hint, mask),
    Otp.scan(M.html_text(html), hint, mask), Otp.scan(normalize(part_html, part), hint, mask),
    related(J.JCons{J.kv("attachments", Maybe.default(&2, J.Json, J.get(j, "attachments"), J.JNull{})),
      J.JCons{J.kv("content", Maybe.default(&2, J.Json, J.get(j, "content"), J.JNull{})), J.JEnd{}}},
      mask, Matches{False{}, Map.new(&2, Bool)}))

def render(j: J.Json, html: String, part: String, +part_html: Bool, selected: Bool,
  +mask: Bool, scanned: RecordScan) -> J.Json:
  match scanned:
    case RecordScan{subj, body, markup, section, Matches{False{}, codes}}:
      j
    case RecordScan{subj, body, markup, section, Matches{True{}, +codes}}:
      +safe_part = Otp.shown_with(section, codes)
      content = Bool.pick(String, part_html, html_view(mask, part, safe_part), safe_part)
      message.put(j, OtpView{Otp.shown_with(subj, codes), Otp.shown_with(body, codes),
        html_view(mask, html, Otp.shown_with(markup, codes)),
        Bool.pick(Maybe<&2, String>, selected, Some{content}, None{}), codes}, True{})

def scan_record(+j: J.Json, parent: String, +mask: Bool) -> J.Json:
  +encoding = Response.text(j, "content_encoding")
  +selected = String.eq(encoding, "text")
  +part_html = selected && String.eq(M.main_value(Response.text(j, "content_type")), "text/html")
  +html = Response.text(j, "html")
  +part = Bool.pick(String, selected, Response.text(j, "content"), "")
  subject = first(Response.text(j, "subject"),
    Bool.pick(String, selected || String.eq(encoding, "message"), parent, ""))
  render(j, html, part, part_html, selected, mask,
    collect(j, subject, html, part, part_html, mask))

def scan_codes(r: RecordScan) -> Map<&2, Bool>:
  RecordScan{subj, body, html, section, Matches{hit, codes}} = r
  codes

def view_codes(+j: J.Json, parent: String) -> Map<&2, Bool>:
  +selected = String.eq(Response.text(j, "content_encoding"), "text")
  part_html = selected && String.eq(M.main_value(Response.text(j, "content_type")), "text/html")
  scan_codes(collect(j, first(Response.text(j, "subject"), parent), Response.text(j, "html"),
    Bool.pick(String, selected, Response.text(j, "content"), ""), part_html, True{}))

def redact_header(k: String, value: String, known: Map<&2, Bool>, display: Bool) -> M.Hdr:
  match display:
    case True{}:
      M.Hdr{k, Otp.redact_known(value, known)}
    case False{}:
      M.Hdr{k, value}

def redact_headers(hs: List<&2, M.Hdr>, +known: Map<&2, Bool>) -> List<&2, M.Hdr>:
  match hs:
    case Nil{}:
      []
    case M.Hdr{+k, value} <> rest:
      redact_header(k, value, known, display_field(k)) <> redact_headers(rest, known)

def redact_names(names: List<&2, String>, +known: Map<&2, Bool>) -> List<&2, String>:
  match names:
    case Nil{}:
      []
    case name <> rest:
      Otp.redact_known(name, known) <> redact_names(rest, known)

def redact_attachments(atts: Jev.Attachments, known: Map<&2, Bool>) -> Jev.Attachments:
  match atts:
    case Jev.Unknown{}:
      Jev.Unknown{}
    case Jev.Known{names}:
      Jev.Known{redact_names(names, known)}

def redact_fetched(f: Jev.Fetched, extra: Map<&2, Bool>) -> Jev.Fetched:
  Jev.Fetched{Jev.Facts{uid, +hs, flags, date, size, atts, body},
    Jev.MessageText{+text, whole}, reserve} = f
  +subj = Otp.scan(M.header(hs, "subject"), False{}, True{})
  +safe = Otp.scan(text, Otp.hints(subj), True{})
  +known = Map.union(&2, Bool, extra, Map.union(&2, Bool, Otp.matched(subj), Otp.matched(safe)))
  Jev.Fetched{Jev.Facts{uid, redact_headers(hs, known), flags, date, size,
    redact_attachments(atts, known), body}, Jev.MessageText{Otp.shown_with(safe, known), whole}, reserve}

def annotation(mask: Bool, fields: J.Json, +f: Jev.Fetched) -> Jev.Fetched:
  match mask:
    case False{}:
      f
    case True{}:
      Jev.Fetched{Jev.Facts{uid, hs, flags, date, size, atts, body}, text, reserve} = f
      redact_fetched(f, view_codes(J.JObj{fields}, M.header(hs, "subject")))

def summaries(xs: J.Json, +mask: Bool) -> J.Json:
  match xs:
    case J.JCons{j, t}:
      J.JCons{scan_record(j, "", mask), summaries(t, mask)}
    case _:
      xs

def messages(xs: List<&2, J.Json>, +mask: Bool) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case J.JKv{"messages", J.JArr{items}} <> t:
      J.kv("messages", J.JArr{summaries(items, mask)}) <> messages(t, mask)
    case kv <> t:
      kv <> messages(t, mask)

def read(o: Policy.Out, parent: String, +mask: Bool) -> Policy.Out:
  match o:
    case Policy.Ok{J.JObj{fields}}:
      Policy.Ok{scan_record(J.obj(messages(J.unchain(fields), mask)), parent, mask)}
    case _:
      o
