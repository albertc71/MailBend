import Base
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

def visible(+label: String) -> String:
  +shown = String.trim(label)
  Bool.pick(String, String.contains(shown, "://"), absolute(shown, String.to_lower(shown)),
    host(shown))

def skip_space(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{+c, +t}:
      Bool.pick(String, M.html_text.is_space(c), skip_space(t), SCon{c, t})

def value(s: String, +end: Char, +rev: String) -> String & String:
  match s:
    case SNil{}:
      ("", "")
    case SCon{+c, +t}:
      Bool.pick(String & String, Char.is_eq(c, end), (rev, t), value(t, end, SCon{c, rev}))

def target(end: String, +href: String) -> String:
  Bool.pick(String, String.starts_with(skip_space(end), ">"),
    absolute(href, String.to_lower(href)), "")

def quoted_target(parts: String & String) -> String:
  (href, end) = parts
  target(end, String.reverse(href))

def attr_value(s: String) -> String:
  match s:
    case SCon{'"', rest}:
      quoted_target(value(rest, '"', ""))
    case SCon{'\'', rest}:
      quoted_target(value(rest, '\'', ""))
    case _:
      ""

def href_equals(s: String) -> String:
  match s:
    case SCon{'=', t}:
      attr_value(skip_space(t))
    case _:
      ""

def href(+attrs: String) -> String:
  Bool.pick(String, String.starts_with(String.to_lower(attrs), "href"),
    href_equals(skip_space(String.drop(attrs, 4n))), "")

def differing(+link: String, +label: String) -> Bool:
  Bool.not(String.is_empty(link) || String.is_empty(label) || String.eq(link, label))

def anchor_parts(parts: String & String, tail: String) -> Bool:
  # Only recognize a single, quoted href and a plain host label ending at </a>.
  # The tokenizer identifies the actual tag, skipping comments and raw text.
  (text, after) = parts
  Bool.pick(Bool, String.starts_with(String.to_lower(after), "/a>"),
    differing(href(skip_space(String.take(String.drop(tail, 2n), 512n))),
      visible(String.reverse(text))), False{})

def anchor(tail: String, rest: String) -> Bool:
  anchor_parts(value(String.take(rest, 260n), '<', ""), tail)

def anchor_end(next: Maybe<&2, M.HtmlAttr>, tail: String, rest: String) -> Bool:
  match next:
    case None{}:
      anchor(tail, rest)
    case Some{_}:
      False{}

def at_anchor(s: M.HtmlScan, c: Char, rest: String) -> Bool:
  match s:
    case M.InTag{False{}, "a", at, tail}:
      anchor_end(M.html_text.attr(at, c, True{}), tail, rest)
    case _:
      False{}

def scan(s: String, found: Bool, st: M.HtmlScan & M.HtmlOut) -> Bool:
  match s found:
    case _ True{}:
      True{}
    case SNil{} False{}:
      False{}
    case SCon{+c, +rest} False{}:
      (+state, out) = st
      scan(rest, at_anchor(state, c, rest), M.html_text.step(c, rest, True{}, state, out))

def mismatch(html: String) -> Bool:
  scan(String.take(html, 65536n), False{}, (M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}}))
