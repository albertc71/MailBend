import Base
import ./codec.bend as C
import ./html-visibility.bend as Html
import ./html-entities.bend as Entities
import ./message-metadata.bend as Meta
import ./mime.bend as M
import ./phishing-link.bend as Host

type Redirect is Data:
  NoRedirect{}
  SafeLinks{}
  Google{}
  Proofpoint{}
  Tracker{}

type Link is Data:
  Link{href: String, kind: String, unwrapped: Maybe<&2, String>}

type Classification is Data:
  Classification{kind: String, unwrapped: Maybe<&2, String>}

def attribute.found(at: Html.StyleScan, +c: Char, +wanted: String) -> Maybe<&2, String>:
  match at:
    case Html.StyleName{key}:
      Bool.pick(Maybe<&2, String>, (Char.is_eq(c, '>') || Char.is_eq(c, '/')) && String.eq(key, wanted),
        Some{""}, None{})
    case Html.StyleAfter{key}:
      Bool.pick(Maybe<&2, String>, Bool.not(M.html_text.is_space(c) || Char.is_eq(c, '=')) &&
        String.eq(key, wanted), Some{""}, None{})
    case Html.StyleStart{keep}:
      Bool.pick(Maybe<&2, String>, keep && Char.is_eq(c, '>'), Some{""}, None{})
    case _:
      Html.html_style.done(at, c)

def attribute.read(s: String, +at: Html.StyleScan, found: Maybe<&2, String>, stop: Bool,
  +name: String) -> Maybe<&2, String>:
  match s found stop:
    case _ Some{value} _:
      Some{value}
    case SCon{+c, tail} None{} False{}:
      attribute.read(tail, Html.html_style.step(at, c, name, True{}),
        attribute.found(at, c, name), Html.html_style.end_tag(at, c), name)
    case _ _ _:
      None{}

def attribute(source: String, name: String) -> Maybe<&2, String>:
  attribute.read(source, Html.StyleTag{}, None{}, False{}, String.reverse(name))

type Reference is Data:
  Unescaped{}
  Named{rev: String}
  NumericStart{}
  Numeric{radix: U32, value: U32, digits: Bool, rev: String}

def ascii_alnum(+c: Char) -> Bool:
  +n = C.u(c)
  C.between(n, 48, 57) || C.between(n, 65, 90) || C.between(n, 97, 122)

def decoded.put(value: Maybe<&2, String>, original: String, out: String) -> String:
  match value:
    case Some{s}:
      String.reverse(s) ++ out
    case None{}:
      original ++ out

def decoded.named(+rev: String, +semi: Bool, legacy: Bool, out: String) -> String:
  +name = String.reverse(rev)
  decoded.put(Bool.pick(Maybe<&2, String>, semi || (legacy && Entities.legacy(name)),
    Entities.lookup(name), None{}),
    Bool.pick(String, semi, SCon{';', rev ++ "&"}, rev ++ "&"), out)

def decoded.numeric(parsed: Bool, value: U32, rev: String, out: String) -> String:
  match parsed:
    case True{}:
      decoded.put(Maybe.map(&2, Char, String, c => SCon{c, ""}, M.html_text.code_point(Some{value})),
        "", out)
    case False{}:
      rev ++ "#&" ++ out

def decoded.resume(+c: Char, +out: String) -> Reference & String:
  Bool.pick(Reference & String, Char.is_eq(c, '&'), (Named{""}, out),
    (Unescaped{}, SCon{Bool.pick(Char, U32.is_zero(C.u(c)), C.repl(), c), out}))

def decoded.numeric.step(+c: Char, +radix: U32, +value: U32, +parsed: Bool, +rev: String,
  +out: String, digit: Bool) -> Reference & String:
  match digit:
    case True{}:
      (Numeric{radix, U32.min((value * radix + C.hex_val(c) : U32), 1114112),
        True{}, SCon{c, rev}}, out)
    case False{}:
      +result = decoded.numeric(parsed, value, rev, out)
      Bool.pick(Reference & String, parsed && Char.is_eq(c, ';'), (Unescaped{}, result),
        decoded.resume(c, result))

def decoded.name.next(semi: Bool, more: Bool, +c: Char, rev: String, out: String)
  -> Reference & String:
  match semi more:
    case True{} _:
      (Unescaped{}, decoded.named(rev, True{}, False{}, out))
    case False{} True{}:
      (Named{SCon{c, rev}}, out)
    case False{} False{}:
      decoded.resume(c, decoded.named(rev, False{}, Bool.not(Char.is_eq(c, '=')), out))

def decoded.step(+c: Char, ref: Reference, +out: String) -> Reference & String:
  match ref:
    case Unescaped{}:
      decoded.resume(c, out)
    case Named{""}:
      Bool.pick(Reference & String, Char.is_eq(c, '#'), (NumericStart{}, out),
        Bool.pick(Reference & String, ascii_alnum(c), (Named{SCon{c, ""}}, out),
          decoded.resume(c, SCon{'&', out})))
    case Named{+rev}:
      decoded.name.next(Char.is_eq(c, ';'), ascii_alnum(c), c, rev, out)
    case NumericStart{}:
      Bool.pick(Reference & String, Char.is_eq(Char.to_lower(c), 'x'),
        (Numeric{16, 0, False{}, SCon{c, ""}}, out),
        decoded.numeric.step(c, 10, 0, False{}, "", out, U32.is_lt(C.hex_val(c), 10)))
    case Numeric{+radix, value, parsed, rev}:
      decoded.numeric.step(c, radix, value, parsed, rev, out, U32.is_lt(C.hex_val(c), radix))

def decoded.finish(ref: Reference, out: String) -> String:
  match ref:
    case Unescaped{}:
      out
    case Named{rev}:
      decoded.named(rev, False{}, True{}, out)
    case NumericStart{}:
      "#&" ++ out
    case Numeric{_, value, parsed, rev}:
      decoded.numeric(parsed, value, rev, out)

def decoded.go(s: String, state: Reference & String) -> String:
  match s state:
    case SNil{} Tuple{ref, out}:
      String.reverse(decoded.finish(ref, out))
    case SCon{c, tail} Tuple{ref, out}:
      decoded.go(tail, decoded.step(c, ref, out))

def decode(value: String) -> String:
  decoded.go(value, (Unescaped{}, ""))

def safe_scheme(scheme: String, tail: String) -> Bool:
  match scheme:
    case "http":
      String.starts_with(tail, "//")
    case "https":
      String.starts_with(tail, "//")
    case "mailto":
      True{}
    case "tel":
      True{}
    case _:
      False{}

def has_control(s: String) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{c, tail}:
      +cp = C.u(c)
      Bool.pick(Bool, U32.is_le(cp, 31) || U32.is_eq(cp, 127), True{}, has_control(tail))

def safe_href.go(s: String, +seen: Bool, +had_space: Bool, +rev: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{':', tail}:
      Bool.not(had_space) && safe_scheme(String.reverse(rev), tail)
    case SCon{'/', _}:
      True{}
    case SCon{'?', _}:
      True{}
    case SCon{'#', _}:
      True{}
    case SCon{+c, tail}:
      +space = Char.is_eq(c, ' ')
      safe_href.go(tail,
        seen || Bool.not(space),
        had_space || (space && seen),
        Bool.pick(String, space, rev, SCon{Char.to_lower(c), rev}))

# The scheme scan stops at the first delimiter, so controls are checked
# across the whole decoded value separately.
def safe_href(+href: String) -> Bool:
  Bool.not(has_control(href)) && safe_href.go(href, False{}, False{}, "")

def url_shape(+url: String, +lower: String) -> String:
  Bool.pick(String, String.starts_with(lower, "https://"), String.drop(url, 8n),
    Bool.pick(String, String.starts_with(lower, "http://"), String.drop(url, 7n), ""))

def redirect(+host: String, +path: String) -> Redirect:
  safe = String.ends_with(host, ".safelinks.protection.outlook.com") ||
    String.eq(host, "safelinks.protection.outlook.com")
  google = String.eq(path, "/url") && C.is_in(host, ["google.com", "www.google.com"])
  +proofpoint = C.is_in(host, ["urldefense.proofpoint.com", "urldefense.com"])
  opaque = proofpoint || String.ends_with(host, ".sendgrid.net") ||
    String.ends_with(host, ".list-manage.com") || String.ends_with(host, ".mandrillapp.com") ||
    String.eq(host, "click.mailchimp.com")
  Bool.pick(Redirect, safe, SafeLinks{}, Bool.pick(Redirect, google, Google{},
    Bool.pick(Redirect, proofpoint && String.eq(path, "/v2/url"), Proofpoint{},
      Bool.pick(Redirect, opaque, Tracker{}, NoRedirect{}))))

def proofpoint(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'_', tail}:
      SCon{'/', proofpoint(tail)}
    case SCon{'-', SCon{+a, SCon{+b, tail}}}:
      mark = Bool.pick(Char, U32.is_lt(C.hex_val(a), 16) && U32.is_lt(C.hex_val(b), 16), '%', '-')
      SCon{mark, SCon{a, SCon{b, proofpoint(tail)}}}
    case SCon{c, tail}:
      SCon{c, proofpoint(tail)}

def percent.go(s: String, out: String, valid: Bool) -> Maybe<&2, String>:
  match s valid:
    case _ False{}:
      None{}
    case SNil{} True{}:
      Some{String.reverse(out)}
    case SCon{'%', SCon{+a, SCon{+b, tail}}} True{}:
      +x = C.hex_val(a)
      +y = C.hex_val(b)
      percent.go(tail, SCon{C.chr((x * 16 + y : U32)), out},
        U32.is_lt(x, 16) && U32.is_lt(y, 16))
    case SCon{'%', _} True{}:
      None{}
    case SCon{c, tail} True{}:
      percent.go(tail, SCon{c, out}, True{})

def parameter.put(+pair: String, +key: String, found: Maybe<&2, String>) -> Maybe<&2, String>:
  match found:
    case None{}:
      Some{String.drop(pair, Nat.add(String.length(key), 1n))}
    case Some{_}:
      None{}

def parameter(rows: List<&2, String>, +key: String, +found: Maybe<&2, String>, +seen: Bool)
  -> Maybe<&2, String>:
  match rows:
    case Nil{}:
      found
    case +pair <> tail:
      +hit = String.starts_with(pair, key ++ "=")
      parameter(tail, key,
        Bool.pick(Maybe<&2, String>, hit && seen, None{},
          Bool.pick(Maybe<&2, String>, hit, parameter.put(pair, key, found), found)), hit || seen)

def web_target(+value: String) -> Bool:
  Meta.uri_chars(value) && Bool.not(String.is_empty(Host.absolute(value, String.to_lower(value))))

def unwrapped.value(value: Maybe<&2, String>) -> Maybe<&2, String>:
  match value:
    case Some{+url}:
      Bool.pick(Maybe<&2, String>, web_target(url), Some{url}, None{})
    case None{}:
      None{}

def unwrapped.param(value: Maybe<&2, String>, v2: Bool) -> Maybe<&2, String>:
  match value:
    case None{}:
      None{}
    case Some{+s}:
      unwrapped.value(percent.go(Bool.pick(String, v2, proofpoint(s), s), "", True{}))

def unwrapped.query(kind: Redirect, query: String) -> Maybe<&2, String>:
  match kind:
    case SafeLinks{}:
      unwrapped.param(parameter(String.split(query, '&'), "url", None{}, False{}), False{})
    case Google{}:
      unwrapped.param(parameter(String.split(query, '&'), "q", None{}, False{}), False{})
    case Proofpoint{}:
      unwrapped.param(parameter(String.split(query, '&'), "u", None{}, False{}), True{})
    case _:
      None{}

def classify.redirect(kind: Redirect, query: String) -> Classification:
  match kind:
    case NoRedirect{}:
      Classification{"direct", None{}}
    case _:
      +target = unwrapped.query(kind, query)
      Classification{Bool.pick(String, Maybe.is_some(&2, String, target), "unwrapped", "opaque_redirect"),
        target}

def query_tail(xs: List<&2, String>) -> String:
  match xs:
    case _ <> t:
      String.join(t, "?")
    case Nil{}:
      ""

def classify.web(+tail: String) -> Classification:
  +components = String.split(Meta.first(String.split(tail, '#')), '?')
  path = String.drop(Meta.first(components), String.length(Meta.authority(tail)))
  classify.redirect(redirect(Host.host(tail), path), query_tail(components))

def classify.kind(url: String, +lower: String, web: Bool) -> Classification:
  match web:
    case True{}:
      classify.web(url_shape(url, lower))
    case False{}:
      kind = Bool.pick(String, String.starts_with(lower, "mailto:"), "mailto",
        Bool.pick(String, String.starts_with(lower, "tel:"), "tel", "direct"))
      Classification{kind, None{}}

def classify(href: String) -> Classification:
  +url = String.trim(href)
  +lower = String.to_lower(url)
  classify.kind(url, lower, web_target(url))

def kind(c: Classification) -> String:
  Classification{name, _} = c
  name

def unwrapped(c: Classification) -> Maybe<&2, String>:
  Classification{_, target} = c
  target

def result(+href: String) -> Link:
  +classification = classify(href)
  Link{href, kind(classification), unwrapped(classification)}

def original(link: Link) -> String:
  Link{href, _, _} = link
  href

def destination(link: Link) -> Maybe<&2, String>:
  Link{_, _, unwrapped} = link
  unwrapped

def host_mismatch(+href: String, unwrapped: Maybe<&2, String>, label: String) -> Bool:
  +target = String.trim(Maybe.default(&2, String, unwrapped, href))
  Host.differing(Host.registrable(Host.absolute(target, String.to_lower(target))),
    Host.registrable(Host.visible(label)))
