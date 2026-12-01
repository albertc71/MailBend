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

def target(end: String, +href: String) -> String:
  Bool.pick(String, String.starts_with(skip_space(end), ">"),
    absolute(href, String.to_lower(href)), "")

def quoted_target(parts: String & String) -> String:
  (href, end) = parts
  target(end, String.reverse(href))

def attr_value(s: String) -> String:
  match s:
    case SCon{'"', rest}:
      quoted_target(take_value(rest, '"', False{}, "", 512n))
    case SCon{'\'', rest}:
      quoted_target(take_value(rest, '\'', False{}, "", 512n))
    case _:
      ""

def href_equals(s: String) -> String:
  match s:
    case SCon{'=', t}:
      attr_value(skip_space(t))
    case _:
      ""

def href(valid: Bool, attrs: String) -> String:
  match valid:
    case True{}:
      href_equals(skip_space(String.drop(attrs, 4n)))
    case False{}:
      ""

def differing(+link: String, +label: String) -> Bool:
  Bool.not(String.is_empty(link) || String.is_empty(label) || String.eq(link, label))

def anchor_parts(parts: String & String, +link: String) -> Bool:
  # Only recognize a single, quoted href and a plain host label ending at </a>.
  # The tokenizer identifies the actual tag, skipping comments and raw text.
  (text, after) = parts
  String.eq(String.to_lower(String.take(after, 3n)), "/a>") &&
    differing(registrable(link), registrable(visible(String.reverse(text))))

def anchor_label(link: String, rest: String) -> Bool:
  match link:
    case SNil{}:
      False{}
    case _:
      anchor_parts(take_value(rest, '<', False{}, "", 260n), link)

def anchor(tail: String, rest: String) -> Bool:
  +attrs = skip_space(String.drop(tail, 2n))
  anchor_label(href(String.eq(String.to_lower(String.take(attrs, 4n)), "href"), attrs), rest)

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

def evidence.put(found: Bool, rest: String) -> Maybe<&2, Bool>:
  match found rest:
    case True{} _:
      Some{True{}}
    case False{} SNil{}:
      Some{False{}}
    case False{} _:
      None{}

def evidence(+html: String) -> Maybe<&2, Bool>:
  +cap : Nat = 65536n
  found = scan(String.take(html, cap), False{}, (M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}}))
  evidence.put(found, String.drop(html, cap))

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
