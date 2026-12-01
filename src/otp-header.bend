# Separate display phrases from mail identifiers before decoding the phrases.

import Base
import ./json.bend as J
import ./mime.bend as M
import ./otp.bend as Otp

type Header is Data:
  Address{}
  ListId{}
  MessageIds{}
  Date{}

type Rendering is Data:
  Evidence{}
  Mask{known: Map<&2, Bool>}
  LineMask{known: Map<&2, Bool>}

def text(s: String, mode: Rendering) -> String:
  match mode:
    case Evidence{}:
      s
    case Mask{known}:
      Otp.redact_known(s, known)
    case LineMask{known}:
      Otp.redact_known(M.header_line.clean(s), known)

def token(s: String, mode: Rendering) -> String:
  match mode:
    case Evidence{}:
      " "
    case _:
      s

def phrase(s: String, mode: Rendering) -> String:
  text(M.decode_header(s), mode)

# Quoted local parts and comment-delimited addresses keep their raw spelling.
def address_comments(s: String, lex: M.IdMode, rev: String, out: String, +mode: Rendering) -> String:
  match s lex:
    case SNil{} M.IdComment{_, _}:
      String.reverse(out) ++ phrase(String.reverse(rev), mode)
    case SNil{} _:
      String.reverse(out) ++ token(String.reverse(rev), mode)
    case SCon{'(', t} M.IdText{}:
      address_comments(t, M.IdComment{1, False{}}, "(",
        String.reverse.go(token(String.reverse(rev), mode), out), mode)
    case SCon{')', t} M.IdComment{1, False{}}:
      span = phrase(String.reverse(SCon{')', rev}), mode)
      address_comments(t, M.IdText{}, "", String.reverse.go(span, out), mode)
    case SCon{'"', t} M.IdText{}:
      address_comments(t, M.IdQuoted{False{}}, SCon{'"', rev}, out, mode)
    case SCon{+c, t} M.IdComment{depth, esc}:
      address_comments(t, M.id_comment(c, depth, esc), SCon{c, rev}, out, mode)
    case SCon{+c, t} M.IdQuoted{esc}:
      address_comments(t, M.id_quoted(c, esc), SCon{c, rev}, out, mode)
    case SCon{c, t} _:
      address_comments(t, M.IdText{}, SCon{c, rev}, out, mode)

def address_tail(has_address: Bool, s: String, mode: Rendering) -> String:
  match has_address:
    case True{}:
      address_comments(s, M.IdText{}, "", "", mode)
    case False{}:
      phrase(s, mode)

def display(+s: String, kind: Header, mode: Rendering, before_angle: Bool) -> String:
  match kind before_angle:
    case Address{} False{}:
      address_tail(String.contains(M.strip_comments(s, 0, False{}), "@"), s, mode)
    case MessageIds{} _:
      token(s, mode)
    case _ _:
      phrase(s, mode)

def split(s: String, lex: M.IdMode, rev: String, out: String, +kind: Header,
  +mode: Rendering) -> String:
  match s lex kind:
    case SNil{} M.IdToken{inside} _:
      String.reverse(out) ++ token("<" ++ String.reverse(inside), mode)
    case SNil{} _ _:
      String.reverse(out) ++ display(String.reverse(rev), kind, mode, False{})
    case SCon{'<', t} M.IdText{} _:
      span = display(String.reverse(rev), kind, mode, True{})
      split(t, M.IdToken{""}, "", String.reverse.go(span, out), kind, mode)
    case SCon{'>', t} M.IdToken{inside} _:
      span = token("<" ++ String.reverse(inside) ++ ">", mode)
      split(t, M.IdText{}, rev, String.reverse.go(span, out), kind, mode)
    case SCon{c, t} M.IdToken{inside} _:
      split(t, M.IdToken{SCon{c, inside}}, rev, out, kind, mode)
    case SCon{'"', t} M.IdText{} _:
      split(t, M.IdQuoted{False{}}, SCon{'"', rev}, out, kind, mode)
    case SCon{'(', t} M.IdText{} MessageIds{}:
      split(t, M.IdComment{1, False{}}, "(", String.reverse.go(token(String.reverse(rev), mode),
        out), MessageIds{}, mode)
    case SCon{'(', t} M.IdText{} _:
      split(t, M.IdComment{1, False{}}, SCon{'(', rev}, out, kind, mode)
    case SCon{',', t} M.IdText{} Address{}:
      span = display(String.reverse(rev), Address{}, mode, False{})
      split(t, M.IdText{}, "", SCon{',', String.reverse.go(span, out)}, Address{}, mode)
    case SCon{';', t} M.IdText{} Address{}:
      span = display(String.reverse(rev), Address{}, mode, False{})
      split(t, M.IdText{}, "", SCon{';', String.reverse.go(span, out)}, Address{}, mode)
    case SCon{':', t} M.IdText{} Address{}:
      +s = String.reverse(rev)
      +out = out
      +bare = String.contains(M.strip_comments(s, 0, False{}), "@")
      pending = Bool.pick(String, bare, SCon{':', String.reverse(s)}, "")
      rendered = Bool.pick(String, bare, out, SCon{':', String.reverse.go(phrase(s, mode), out)})
      split(t, M.IdText{}, pending, rendered, Address{}, mode)
    case SCon{+c, t} M.IdQuoted{esc} _:
      split(t, M.id_quoted(c, esc), SCon{c, rev}, out, kind, mode)
    case SCon{')', t} M.IdComment{1, False{}} MessageIds{}:
      span = text(String.reverse(SCon{')', rev}), mode)
      split(t, M.IdText{}, "", String.reverse.go(span, out), MessageIds{}, mode)
    case SCon{+c, t} M.IdComment{depth, esc} _:
      split(t, M.id_comment(c, depth, esc), SCon{c, rev}, out, kind, mode)
    case SCon{c, t} _ _:
      split(t, M.IdText{}, SCon{c, rev}, out, kind, mode)

def render(raw: String, kind: Header, mode: Rendering) -> String:
  match kind:
    case Date{}:
      address_comments(raw, M.IdText{}, "", "", mode)
    case _:
      split(raw, M.IdText{}, "", "", kind, mode)

def mask_line(+shown: String, +raw: String, +kind: Header, known: Map<&2, Bool>) -> String:
  +masked = render(raw, kind, LineMask{known})
  original = render(raw, kind, LineMask{Map.new(&2, Bool)})
  Bool.pick(String, String.eq(masked, original), shown, M.header_line.text(masked))

def type_of(key: String) -> Maybe<&2, Header>:
  match key:
    case "from":
      Some{Address{}}
    case "to":
      Some{Address{}}
    case "cc":
      Some{Address{}}
    case "bcc":
      Some{Address{}}
    case "reply_to":
      Some{Address{}}
    case "list-id":
      Some{ListId{}}
    case "date":
      Some{Date{}}
    case _:
      None{}

def value.put(kind: Maybe<&2, Header>, shown: String, raw: String) -> J.Json:
  match kind:
    case Some{_}:
      J.JHeader{shown, raw}
    case None{}:
      J.str(shown)

def value(key: String, shown: String, raw: String) -> J.Json:
  value.put(type_of(key), shown, raw)

def shown.put(kind: Maybe<&2, Header>, raw: String) -> String:
  match kind:
    case Some{_}:
      M.decode_header(raw)
    case None{}:
      raw

def shown(key: String, raw: String) -> String:
  shown.put(type_of(key), raw)

def retain(kind: Maybe<&2, Header>, raw: String) -> String:
  match kind:
    case Some{_}:
      raw
    case None{}:
      M.decode_header(raw)

def kind(key: String) -> Header:
  Maybe.default(&2, Header, type_of(key), Address{})
