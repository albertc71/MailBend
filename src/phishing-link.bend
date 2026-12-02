import Base
import ./codec.bend as C
import ./message-metadata.bend as Meta
import ./mime.bend as M
import ./sender-auth.bend as Sender

def first(xs: List<&2, String>) -> String:
  match xs:
    case h <> _:
      h
    case Nil{}:
      ""

def host.put(+authority: String, +name: String) -> String:
  +dns = String.to_lower(name)
  plain = Bool.not(String.contains(authority, "@") || String.contains(authority, "\\") ||
    String.contains(authority, "%") || String.contains(authority, "&"))
  valid = plain && String.contains(dns, ".") && Sender.valid_domain(dns) &&
    Meta.port(String.drop(authority, String.length(name)))
  Bool.pick(String, valid, dns, "")

def host(value: String) -> String:
  +a = Meta.authority(value)
  host.put(a, first(String.split(a, ':')))

def absolute(+url: String, +lower: String) -> String:
  Bool.pick(String, String.starts_with(lower, "https://"), host(String.drop(url, 8n)),
    Bool.pick(String, String.starts_with(lower, "http://"), host(String.drop(url, 7n)), ""))

def registrable_labels(labels: List<&2, String>) -> String:
  match labels:
    case +suffix <> name <> _:
      # Keep the inference to known one-label suffixes. A dotted file name
      # or an unfamiliar public suffix is insufficient to corroborate a hazard.
      known = C.is_in(suffix,
        ["com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "app", "dev", "test"])
      Bool.pick(String, known, name ++ "." ++ suffix, "")
    case _:
      ""

def registrable(dns: String) -> String:
  registrable_labels(List.reverse(&2, String, M.header_split(dns, '.')))

def visible(+label: String) -> String:
  +shown = String.trim(label)
  +lower = String.to_lower(shown)
  Bool.pick(String, Meta.uri_chars(shown),
    Bool.pick(String, String.contains(shown, "://"), absolute(shown, lower), host(shown)), "")

def skip_space.go(s: String, found: Bool, saved: String) -> String:
  match s found:
    case _ True{}:
      saved
    case SCon{+c, +t} False{}:
      skip_space.go(t, Bool.not(M.html_text.is_space(c)), SCon{c, t})
    case SNil{} False{}:
      ""

def skip_space(s: String) -> String:
  skip_space.go(s, False{}, "")

def take_value(s: String, +end: Char, found: Bool, +rev: String, remaining: Nat)
  -> String & String:
  match s found remaining:
    case _ True{} _:
      (rev, s)
    case SCon{+c, t} False{} 1n+n:
      +stop = Char.is_eq(c, end)
      take_value(t, end, stop, Bool.pick(String, stop, rev, SCon{c, rev}), n)
    case _ _ _:
      ("", "")

type AttrToken is Data:
  Token{text: String, rest: String}

def quoted_value(parsed: String & String) -> Maybe<&2, AttrToken>:
  (rev, +rest) = parsed
  Bool.pick(Maybe<&2, AttrToken>, String.is_empty(rest),
    None{}, Some{Token{String.reverse(rev), rest}})

type TokenChar is Data:
  KeepChar{}
  EndToken{}
  InvalidChar{}

def token_char(s: String, +name: Bool) -> TokenChar:
  match s:
    case SNil{}:
      InvalidChar{}
    case SCon{+c, _}:
      end = M.html_text.is_space(c) || Char.is_eq(c, '>') || (name && M.char_in(c, "/="))
      invalid = M.char_in(c, "\"'<") || Char.is_eq(c, C.chr(0)) ||
        (name && (U32.is_le(C.u(c), 31) || U32.is_eq(C.u(c), 127))) ||
        (Bool.not(name) && M.char_in(c, "`="))
      Bool.pick(TokenChar, end, EndToken{}, Bool.pick(TokenChar, invalid, InvalidChar{}, KeepChar{}))

def attr_token(+s: String, +rev: String, remaining: Nat, +name: Bool, kind: TokenChar)
  -> Maybe<&2, AttrToken>:
  match s remaining kind:
    case _ _ EndToken{}:
      Bool.pick(Maybe<&2, AttrToken>, String.is_empty(rev),
        None{}, Some{Token{String.reverse(rev), s}})
    case SCon{c, +t} 1n+n KeepChar{}:
      attr_token(t, SCon{c, rev}, n, name, token_char(t, name))
    case _ _ _:
      None{}

def attr_value(+s: String) -> Maybe<&2, AttrToken>:
  match s:
    case SCon{'"', rest}:
      quoted_value(take_value(rest, '"', False{}, "", 4096n))
    case SCon{'\'', rest}:
      quoted_value(take_value(rest, C.chr(39), False{}, "", 4096n))
    case _:
      attr_token(s, "", 4096n, False{}, token_char(s, False{}))

type AnchorAttr is Data:
  Attr{name: String, value: String, rest: String}
  EndAttrs{}
  BadAttr{}

def attribute.value(name: String, v: Maybe<&2, AttrToken>) -> AnchorAttr:
  match v:
    case Some{Token{value, SCon{+c, rest}}}:
      Bool.pick(AnchorAttr, M.html_text.is_space(c) || M.char_in(c, "/>"),
        Attr{name, value, SCon{c, rest}}, BadAttr{})
    case _:
      BadAttr{}

def attribute.equals(name: String, tail: String, trimmed: String) -> AnchorAttr:
  match trimmed:
    case SCon{'=', t}:
      attribute.value(name, attr_value(skip_space(t)))
    case _:
      Attr{name, "", tail}

def attribute.name(parts: Maybe<&2, AttrToken>) -> AnchorAttr:
  match parts:
    case Some{Token{name, +tail}}:
      attribute.equals(String.to_lower(name), tail, skip_space(tail))
    case None{}:
      BadAttr{}

def attribute(+s: String) -> AnchorAttr:
  match s:
    case SCon{'>', _}:
      EndAttrs{}
    case SCon{'/', SCon{'>', _}}:
      EndAttrs{}
    case _:
      attribute.name(attr_token(s, "", 256n, True{}, token_char(s, True{})))

type AnchorAttrs is Data:
  Parsed{href: Maybe<&2, String>}
  Unparsed{}

def anchor_attrs(remaining: Nat, attr: AnchorAttr, href: Maybe<&2, String>) -> AnchorAttrs:
  match remaining attr href:
    case _ EndAttrs{} saved:
      Parsed{saved}
    case 1n+n Attr{"href", value, rest} None{}:
      anchor_attrs(n, attribute(skip_space(rest)), Some{value})
    case _ Attr{"href", _, _} Some{_}:
      Unparsed{}
    case 1n+n Attr{_, _, rest} saved:
      anchor_attrs(n, attribute(skip_space(rest)), saved)
    case _ _ _:
      Unparsed{}

def differing(+link: String, +label: String) -> Bool:
  Bool.not(String.is_empty(link) || String.is_empty(label) || String.eq(link, label))

def closes_anchor(after: String) -> Bool:
  match after:
    case SCon{'/', SCon{+a, tail}}:
      Char.is_eq(Char.to_lower(a), 'a') && String.starts_with(skip_space(tail), ">")
    case _:
      False{}

def anchor_label(parts: String & String, +link: String) -> Maybe<&2, Bool>:
  (+text, after) = parts
  valid = closes_anchor(after) && Bool.not(String.contains(text, "&") || String.is_empty(link))
  Bool.pick(Maybe<&2, Bool>, valid,
    Some{differing(link, registrable(visible(String.reverse(text))))}, None{})

def anchor(attrs: AnchorAttrs, rest: String) -> Maybe<&2, Bool>:
  match attrs:
    case Parsed{None{}}:
      Some{False{}}
    case Parsed{Some{+href}}:
      link = registrable(absolute(href, String.to_lower(href)))
      anchor_label(take_value(rest, '<', False{}, "", 260n), link)
    case Unparsed{}:
      None{}

def anchor_end(next: Maybe<&2, M.HtmlAttr>, tail: String, rest: String) -> Maybe<&2, Bool>:
  match next:
    case None{}:
      anchor(anchor_attrs(128n, attribute(skip_space(String.drop(tail, 2n))), None{}), rest)
    case Some{_}:
      Some{False{}}

def uninspected(s: M.HtmlScan) -> Bool:
  match s:
    case M.InTag{False{}, "a", _, _}:
      True{}
    case M.InText{M.Loose{}}:
      True{}
    case M.InText{M.Cdata{_}}:
      True{}
    case _:
      False{}

def at_anchor(s: M.HtmlScan, c: Char, rest: String) -> Maybe<&2, Bool>:
  match s:
    case M.InTag{False{}, "a", at, tail}:
      anchor_end(M.html_text.attr(at, c, True{}), tail, rest)
    case other:
      Bool.pick(Maybe<&2, Bool>, uninspected(other), None{}, Some{False{}})

def scan(s: String, found: Bool, +complete: Bool, st: M.HtmlScan & M.HtmlOut) -> Maybe<&2, Bool>:
  match s found:
    case _ True{}:
      Some{True{}}
    case SNil{} False{}:
      (state, _) = st
      Bool.pick(Maybe<&2, Bool>, complete && Bool.not(uninspected(state)),
        Some{False{}}, None{})
    case SCon{+c, +rest} False{}:
      (+state, out) = st
      +checked = at_anchor(state, c, rest)
      scan(rest, Maybe.default(&2, Bool, checked, False{}),
        complete && Maybe.is_some(&2, Bool, checked),
        M.html_text.resume(M.html_text.step(c, rest, True{}, state, out)))

def evidence(+html: String) -> Maybe<&2, Bool>:
  +cap : Nat = 65536n
  scan(String.take(html, cap), False{}, String.is_empty(String.drop(html, cap)),
    (M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}, M.OriginalHtml{}}))

def coverage.result(scan: Maybe<&2, Bool>, complete: Bool) -> Maybe<&2, Bool>:
  match scan complete:
    case Some{True{}} _:
      Some{True{}}
    case Some{False{}} True{}:
      Some{False{}}
    case _ _:
      None{}

def coverage(html: String, complete: Bool) -> Maybe<&2, Bool>:
  coverage.result(evidence(html), complete)
