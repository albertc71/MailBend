# Present local sign-in mail detection in read results before projection.

import Base
import ./json.bend as J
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

type OtpView is Data:
  OtpView{subject: String, text: String, html: String, content: Maybe<&2, String>}

def content_field(old: J.Json, content: Maybe<&2, String>) -> J.Json:
  match content:
    case None{}:
      old
    case Some{safe}:
      J.str(safe)

def field(kv: J.Json, view: OtpView) -> J.Json:
  match kv view:
    case J.JKv{"subject", old} OtpView{subject, text, html, content}:
      J.kv("subject", J.str(subject))
    case J.JKv{"text", old} OtpView{subject, text, html, content}:
      J.kv("text", J.str(text))
    case J.JKv{"html", old} OtpView{subject, text, html, content}:
      J.kv("html", J.str(html))
    case J.JKv{"content", old} OtpView{subject, text, html, content}:
      J.kv("content", content_field(old, content))
    case _ _:
      kv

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

def message(
  +j: J.Json, +subject: String, +text: String, +html: String, +part: String,
  +part_html: Bool, +selected: Bool, +mask: Bool
) -> J.Json:
  +subj = Otp.scan(subject, False{}, mask)
  +hint = Otp.hints(subj)
  +body = Otp.scan(text, hint, mask)
  +markup = Otp.scan(M.html_text(html), hint, mask)
  +section = Otp.scan(normalize(part_html, part), hint, mask)
  +hit = Otp.detected(subj) || Otp.detected(body) || Otp.detected(markup) || Otp.detected(section)
  +redact = mask && hit
  +known = Map.union(&2, Bool, Map.union(&2, Bool, Otp.matched(subj), Otp.matched(body)),
    Map.union(&2, Bool, Otp.matched(markup), Otp.matched(section)))
  +safe_part = Otp.shown_with(section, known)
  content = Bool.pick(String, part_html, html_view(redact, part, safe_part), safe_part)
  view : OtpView = OtpView{Otp.shown_with(subj, known), Otp.shown_with(body, known),
    html_view(redact, html, Otp.shown_with(markup, known)),
    Bool.pick(Maybe<&2, String>, selected, Some{content}, None{})}
  message.put(j, view, hit)

def scan_record(+j: J.Json, parent: String, mask: Bool) -> J.Json:
  +selected = String.eq(Response.text(j, "content_encoding"), "text")
  html = String.eq(M.main_value(Response.text(j, "content_type")), "text/html")
  +subject = Response.text(j, "subject")
  fallback = Bool.pick(String, selected, parent, "")
  message(j, Bool.pick(String, String.is_empty(subject), fallback, subject),
    Response.text(j, "text"),
    Response.text(j, "html"), Bool.pick(String, selected, Response.text(j, "content"), ""),
    selected && html, selected, mask)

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
