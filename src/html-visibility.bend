# Browser-visible text, CSS visibility, and image labels.

import Base
import ./codec.bend as C
import ./content-signals.bend as Content
import ./html-entities.bend as Entities
import ./html-font.bend as Font
import ./html-tree.bend as Tree
import ./mime.bend as M
import ./unicode-words.bend as Words

type HtmlRead is Data:
  HtmlRead{text: String, hidden_bytes: U32, preheader_bytes: U32, image_labels: List<&2, String>}

type StyleScan is Data:
  StyleTag{}
  StyleBefore{}
  StyleName{key: String}
  StyleAfter{key: String}
  StyleStart{keep: Bool}
  StyleValue{keep: Bool, quote: Char, value: String}

def html_style.value_end(+quote: Char, +c: Char) -> Bool:
  Bool.pick(Bool, Char.is_eq(quote, C.chr(0)),
    M.html_text.is_space(c) || Char.is_eq(c, '>'), Char.is_eq(c, quote))

def html_style.step(at: StyleScan, +c: Char, wanted: String) -> StyleScan:
  match at:
    case StyleTag{}:
      Bool.pick(StyleScan, M.html_text.is_space(c) || Char.is_eq(c, '/'), StyleBefore{}, StyleTag{})
    case StyleBefore{}:
      Bool.pick(StyleScan, M.html_text.is_space(c) || Char.is_eq(c, '/'),
        StyleBefore{}, StyleName{SCon{Char.to_lower(c), ""}})
    case StyleName{+key}:
      Bool.pick(StyleScan, Char.is_eq(c, '='),
        StyleStart{String.eq(key, wanted)},
        Bool.pick(StyleScan, M.html_text.is_space(c), StyleAfter{key},
          StyleName{SCon{Char.to_lower(c), key}}))
    case StyleAfter{+key}:
      Bool.pick(StyleScan, Char.is_eq(c, '='), StyleStart{String.eq(key, wanted)},
        Bool.pick(StyleScan, M.html_text.is_space(c), StyleAfter{key},
          StyleName{SCon{Char.to_lower(c), ""}}))
    case StyleStart{+keep}:
      Bool.pick(StyleScan, M.html_text.is_space(c), StyleStart{keep},
        Bool.pick(StyleScan, M.html_text.is_quote(c), StyleValue{keep, c, ""},
          StyleValue{keep, C.chr(0), SCon{c, ""}}))
    case StyleValue{+keep, +quote, +value}:
      Bool.pick(StyleScan, html_style.value_end(quote, c), StyleBefore{},
        StyleValue{keep, quote, Bool.pick(String, keep, SCon{c, value}, value)})

def html_style.done.if(ended: Bool, value: String) -> Maybe<&2, String>:
  match ended:
    case True{}:
      Some{String.reverse(value)}
    case False{}:
      None{}

def html_style.done(at: StyleScan, c: Char) -> Maybe<&2, String>:
  match at:
    case StyleValue{True{}, quote, value}:
      html_style.done.if(html_style.value_end(quote, c), value)
    case _:
      None{}

def html_style.end_tag(at: StyleScan, +c: Char) -> Bool:
  match at:
    case StyleValue{keep, quote, value}:
      Char.is_eq(c, '>') && Char.is_eq(quote, C.chr(0))
    case _:
      Char.is_eq(c, '>')

def html_style.read(s: String, +at: StyleScan, found: Maybe<&2, String>, stop: Bool,
  +wanted: String) -> String:
  match s found stop:
    case _ Some{value} _:
      value
    case _ _ True{}:
      ""
    case SNil{} _ _:
      ""
    case SCon{+c, tail} None{} False{}:
      html_style.read(tail, html_style.step(at, c, wanted),
        html_style.done(at, c), html_style.end_tag(at, c), wanted)

def html_attribute(source: String, name: String) -> String:
  html_style.read(source, StyleTag{}, None{}, False{}, String.reverse(name))

type CssValue is Data:
  CssValue{value: String, important: Bool}

def html_style.choose(last: CssValue, candidate: CssValue) -> CssValue:
  CssValue{old, +important} = last
  CssValue{new, +priority} = candidate
  Bool.pick(CssValue, priority || Bool.not(important), CssValue{new, priority},
    CssValue{old, important})

def html_style.mapped(shorthand: Bool, value: String) -> Maybe<&2, String>:
  match shorthand:
    case True{}:
      Font.shorthand(String.trim(value))
    case False{}:
      Some{String.trim(value)}

def html_style.value.apply(parsed: Maybe<&2, String>, important: Bool, last: CssValue) -> CssValue:
  match parsed:
    case Some{value}:
      html_style.choose(last, CssValue{value, important})
    case None{}:
      last

def html_style.value.parts(parts: List<&2, String>, +last: CssValue, shorthand: Bool) -> CssValue:
  match parts:
    case first <> Nil{}:
      html_style.value.apply(html_style.mapped(shorthand, first), False{}, last)
    case first <> suffix <> Nil{}:
      Bool.pick(CssValue, String.eq(String.trim(suffix), "important"),
        html_style.value.apply(html_style.mapped(shorthand, first), True{}, last), last)
    case _:
      last

def html_style.declaration(parts: List<&2, String>, +key: String, +last: CssValue) -> CssValue:
  match parts:
    case name <> value <> Nil{}:
      +property = String.trim(name)
      +shorthand = String.eq(key, "font-size") && String.eq(property, "font")
      Bool.pick(CssValue, String.eq(property, key) || shorthand,
        html_style.value.parts(Font.split(value, '!'), last, shorthand), last)
    case _:
      last

def html_style.property.go(declarations: List<&2, String>, +key: String, last: CssValue) -> CssValue:
  match declarations:
    case Nil{}:
      last
    case decl <> tail:
      html_style.property.go(tail, key, html_style.declaration(Font.split(decl, ':'), key, last))

def html_style.property.value(property: CssValue) -> String:
  CssValue{value, priority} = property
  value

def html_style.property(declarations: List<&2, String>, key: String) -> String:
  html_style.property.value(html_style.property.go(declarations, key, CssValue{"", False{}}))

def html_style.pixels(s: String) -> Bool:
  match s:
    case "px":
      True{}
    case SCon{c, t}:
      Char.is_digit(c) && html_style.pixels(t)
    case SNil{}:
      False{}

def html_style.offscreen(s: String) -> Bool:
  match s:
    case SCon{'-', SCon{+a, SCon{b, SCon{c, SCon{d, rest}}}}}:
      Char.is_digit(a) && Bool.not(Char.is_eq(a, '0')) &&
        Char.is_digit(b) && Char.is_digit(c) && Char.is_digit(d) &&
        html_style.pixels(rest)
    case _:
      False{}

def html_style.inherits(+value: String) -> Bool:
  String.is_empty(value) || String.eq(value, "inherit") || String.eq(value, "unset")

def html_style.zero_font(+value: String, inherited: Bool) -> Bool:
  Bool.pick(Bool, html_style.inherits(value), inherited,
    List.contains(~String, ~String.eq, ["0", "0px", "0pt", "0em", "0rem", "0%"], value))

def html_style.hidden_visibility(+value: String, inherited: Bool) -> Bool:
  Bool.pick(Bool, html_style.inherits(value), inherited, String.eq(value, "hidden"))

def html_style.frame(+declarations: List<&2, String>, tag: String, depth: U32,
  parent_hidden: Bool, parent_zero: Bool, parent_invisible: Bool, simple: Bool) -> M.HtmlFrame:
  opacity = html_style.property(declarations, "opacity")
  +position = html_style.property(declarations, "position")
  hidden = parent_hidden || String.eq(html_style.property(declarations, "display"), "none") ||
    List.contains(~String, ~String.eq, ["0", "0.0", "0%"], opacity)
  offscreen = (String.eq(position, "absolute") || String.eq(position, "fixed")) &&
    (html_style.offscreen(html_style.property(declarations, "left")) ||
      html_style.offscreen(html_style.property(declarations, "top")))
  M.HtmlFrame{tag, depth, hidden,
    html_style.zero_font(html_style.property(declarations, "font-size"), parent_zero),
    html_style.hidden_visibility(html_style.property(declarations, "visibility"), parent_invisible),
    offscreen, simple}

def html_style.declarations(source: String) -> List<&2, String>:
  Font.split(String.to_lower(html_attribute(source, "style")), ';')

def html_text.void_tag(name: String) -> Bool:
  Tree.contains(["area", "base", "basefont", "bgsound", "br", "col", "embed", "frame",
    "hr", "img", "input", "keygen", "link", "meta", "param", "source", "track", "wbr"], name)

# Check for the target before applying the boundary. Popping through the
# target also removes any intervening implied end tags.
def html_text.frames.find(frames: List<&2, M.HtmlFrame>, +tags: List<&2, String>,
  +scope: Tree.Scope, found: Bool, blocked: Bool) -> Maybe<&2, List<&2, M.HtmlFrame>>:
  match frames found blocked:
    case _ True{} _:
      Some{frames}
    case _ _ True{}:
      None{}
    case Nil{} _ _:
      None{}
    case M.HtmlFrame{+tag, depth, subtree, zero, invisible, offscreen, simple} <> tail False{} False{}:
      html_text.frames.find(tail, tags, scope,
        Tree.contains(tags, tag), Tree.boundary(scope, tag))

def html_text.frames.pop(+frames: List<&2, M.HtmlFrame>, tags: List<&2, String>,
  scope: Tree.Scope) -> List<&2, M.HtmlFrame>:
  Maybe.default(&2, List<&2, M.HtmlFrame>,
    html_text.frames.find(frames, tags, scope, False{}, False{}), frames)

def html_text.frames.paragraph(closes: Bool, frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  match closes:
    case True{}:
      html_text.frames.pop(frames, ["p"], Tree.Button{})
    case False{}:
      frames

def html_text.frames.section(opens: Bool, frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  match opens:
    case True{}:
      html_text.frames.pop(frames, Tree.table_sections(), Tree.Table{})
    case False{}:
      frames

def html_text.frames.implied.tag(+name: String, frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  match name:
    case "li":
      html_text.frames.pop(frames, ["li"], Tree.ItemStart{})
    case "dt":
      html_text.frames.pop(frames, ["dt", "dd"], Tree.ItemStart{})
    case "dd":
      html_text.frames.pop(frames, ["dt", "dd"], Tree.ItemStart{})
    case "button":
      html_text.frames.pop(frames, ["button"], Tree.Default{})
    case "td":
      html_text.frames.pop(frames, Tree.table_cells(), Tree.Table{})
    case "th":
      html_text.frames.pop(frames, Tree.table_cells(), Tree.Table{})
    case "tr":
      html_text.frames.pop(frames, ["tr"], Tree.Table{})
    case "option":
      html_text.frames.pop(frames, ["option"], Tree.Current{})
    case "optgroup":
      html_text.frames.pop(html_text.frames.pop(frames, ["option"], Tree.Current{}),
        ["optgroup"], Tree.Current{})
    case _:
      html_text.frames.section(Tree.contains(Tree.table_sections(), name), frames)

def html_text.frames.implied(+name: String, frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  html_text.frames.paragraph(Tree.closes_paragraph(name), html_text.frames.implied.tag(name, frames))

def html_text.frames.push(+frames: List<&2, M.HtmlFrame>, +name: String, source: String,
  +simple: Bool) -> List<&2, M.HtmlFrame>:
  match frames:
    case Nil{}:
      [html_style.frame(html_style.declarations(source), name, 1,
        False{}, False{}, False{}, simple)]
    case M.HtmlFrame{tag, 256, subtree, zero, invisible, offscreen, in_simple} <> tail:
      M.HtmlFrame{tag, 257, subtree, zero, invisible, offscreen, in_simple} <> tail
    case M.HtmlFrame{tag, depth, subtree, zero, invisible, offscreen, in_simple} <> tail:
      html_style.frame(html_style.declarations(source), name, (depth + 1 : U32),
        subtree, zero, invisible, simple || in_simple) <> frames

def html_text.frames.insert(void: Bool, simple: Bool, name: String, source: String,
  frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  match void:
    case True{}:
      frames
    case False{}:
      html_text.frames.push(frames, name, source, simple)

def html_text.simple_tag(name: String) -> Bool:
  Tree.contains(["svg", "math", "select", "noscript"], name)

def html_text.frames.parent(frames: List<&2, M.HtmlFrame>) -> String:
  match frames:
    case M.HtmlFrame{tag, _, _, _, _, _, _} <> _:
      tag
    case Nil{}:
      ""

def html_text.frames.open(+ns: String, +name: String, source: String, +frames: List<&2, M.HtmlFrame>)
  -> List<&2, M.HtmlFrame>:
  match ns:
    case "":
      html_text.frames.insert(html_text.void_tag(name), html_text.simple_tag(name), name,
        source, html_text.frames.implied(name, frames))
    case _:
      html_text.frames.push(frames, ns ++ name, source, True{})

def html_text.frames.close(+name: String, +frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  match name:
    case "li":
      html_text.frames.pop(frames, [name], Tree.ListItem{})
    case "p":
      html_text.frames.pop(frames, [name], Tree.Button{})
    case "select":
      html_text.frames.pop(frames, [name], Tree.Default{})
    case "option":
      html_text.frames.pop(frames, [name], Tree.Current{})
    case "optgroup":
      html_text.frames.pop(frames, [name], Tree.Select{})
    case _:
      +table = Tree.contains(["table", "tr"], name) ||
        Tree.contains(Tree.table_sections(), name) || Tree.contains(Tree.table_cells(), name)
      scope = Bool.pick(Tree.Scope, table, Tree.Table{},
        Bool.pick(Tree.Scope, Tree.scoped_end(name) || Tree.contains(Tree.headings(), name),
          Tree.Default{}, Tree.OrdinaryEnd{}))
      targets = Bool.pick(List<&2, String>, Tree.contains(Tree.headings(), name),
        Tree.headings(), [name])
      html_text.frames.pop(frames, targets, scope)

def html_text.frames.end(+name: String, frames: List<&2, M.HtmlFrame>, ns: String)
  -> List<&2, M.HtmlFrame>:
  match ns:
    case "":
      html_text.frames.close(name, frames)
    case _:
      html_text.frames.pop(frames, [ns ++ name], Tree.Default{})

def html_text.end_namespace(name: String, +parent: String) -> String:
  Bool.pick(String, String.starts_with(parent, "svg/"), "svg/",
    Bool.pick(String, String.starts_with(parent, "math/"), "math/", Tree.html_namespace(name)))

def html_text.frames.change(+frames: List<&2, M.HtmlFrame>, close: Bool, +name: String,
  source: String) -> List<&2, M.HtmlFrame>:
  match frames close:
    # Without the deeper element names, a close cannot safely undo a frame.
    case M.HtmlFrame{tag, 257, subtree, zero, invisible, offscreen, simple} <> tail _:
      frames
    case _ True{}:
      html_text.frames.end(name, frames, html_text.end_namespace(name, html_text.frames.parent(frames)))
    case _ False{}:
      html_text.frames.open(Tree.namespace(name, html_text.frames.parent(frames)), name, source, frames)

def html_text.image_frame_visible(frame: M.HtmlFrame) -> Bool:
  M.HtmlFrame{tag, depth, subtree, zero, invisible, offscreen, simple} = frame
  Bool.not(subtree || invisible || offscreen)

def html_text.image_visible(frames: List<&2, M.HtmlFrame>, source: String) -> Bool:
  match frames:
    case Nil{}:
      html_text.image_frame_visible(html_style.frame(html_style.declarations(source), "img", 0,
        False{}, False{}, False{}, False{}))
    case M.HtmlFrame{tag, depth, subtree, zero, invisible, offscreen, simple} <> rest:
      Bool.not(offscreen) &&
        html_text.image_frame_visible(html_style.frame(html_style.declarations(source), "img", 0,
          subtree, zero, invisible, simple))

def html_text.image.add(visible: Bool, source: String, labels: List<&2, String>) -> List<&2, String>:
  match visible:
    case True{}:
      +label = String.trim(html_attribute(source, "alt"))
      List.filter.put(String, label, labels, Bool.not(String.is_empty(label)))
    case False{}:
      labels

def html_text.images(is_image: Bool, frames: List<&2, M.HtmlFrame>, +source: String,
  labels: List<&2, String>) -> List<&2, String>:
  match is_image:
    case True{}:
      html_text.image.add(html_text.image_visible(frames, source), source, labels)
    case False{}:
      labels

def html_text.visibility.tag(v: M.HtmlVisibility, +close: Bool, +name: String,
  +source: String) -> M.HtmlVisibility:
  match v:
    case M.OriginalHtml{}:
      M.OriginalHtml{}
    case M.VisibleHtml{+frames, M.HtmlHiddenRun{bytes, _, _, preheader, labels}}:
      M.VisibleHtml{html_text.frames.change(frames, close, name, source),
        M.HtmlHiddenRun{bytes, 0, False{}, preheader,
          html_text.images(Bool.not(close) && String.eq(name, "img"), frames, source, labels)}}

def html_text.visibility.end(+close: Bool, +name: String, source: String, out: M.HtmlOut)
  -> M.HtmlScan & M.HtmlOut:
  M.HtmlOut{text, gap, pre, +visibility} = out
  tag = Bool.pick(M.HtmlTag, M.html_text.tracks_frames(visibility) && html_text.simple_tag(name),
    M.Other{}, M.html_text.tag(name))
  M.html_text.act(tag, close, M.html_text.widen(M.html_text.gap_of(name),
    M.HtmlOut{text, gap, pre, html_text.visibility.tag(visibility, close, name, source)}))

def html_visible.resume(st: M.HtmlScan & M.HtmlOut) -> M.HtmlScan & M.HtmlOut:
  (scan, out) = st
  match scan:
    case M.TagReady{close, name, source}:
      html_text.visibility.end(close, name, source, out)
    case M.ReferenceReady{+name, +mode}:
      (M.InText{mode}, M.html_text.ref.unknown(Entities.lookup(String.reverse(name)), mode, name, out))
    case _:
      (scan, out)

def html_visible.go(s: String, +quotes: Bool, cr: Bool, st: M.HtmlScan & M.HtmlOut)
  -> M.HtmlScan & M.HtmlOut:
  match s cr:
    case SNil{} _:
      st
    case SCon{'\r', +t} _:
      html_visible.go(t, quotes, True{}, html_visible.resume(M.html_text.feed('\n', t, quotes, st)))
    case SCon{'\n', +t} True{}:
      html_visible.go(t, quotes, False{}, st)
    case SCon{c, +t} _:
      html_visible.go(t, quotes, False{}, html_visible.resume(M.html_text.feed(c, t, quotes, st)))

def html_visible.fin(out: M.HtmlOut) -> HtmlRead:
  M.HtmlOut{text, gap, pre, visibility} = out
  match visibility:
    case M.OriginalHtml{}:
      HtmlRead{String.reverse(text), 0, 0, []}
    case M.VisibleHtml{frames, M.HtmlHiddenRun{bytes, _, _, first, labels}}:
      +preheader = Maybe.default(&2, U32, first, 0)
      HtmlRead{String.reverse(text), (bytes - preheader : U32), preheader, labels}

def html_visible.close(+scan: M.HtmlScan, out: M.HtmlOut) -> M.HtmlOut:
  match scan:
    case M.InTag{_, _, _, tail}:
      M.html_text.close.st(html_visible.go(tail, False{}, False{}, (M.InText{M.Markup{}}, out)))
    case _:
      M.html_text.close(scan, out)

def html_visible.finish(st: M.HtmlScan & M.HtmlOut) -> HtmlRead:
  (scan, out) = st
  html_visible.fin(html_visible.close(scan, out))

def read(html: String) -> HtmlRead:
  html_visible.finish(html_visible.go(html, True{}, False{},
    (M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}, M.VisibleHtml{[],
      M.HtmlHiddenRun{0, 0, False{}, None{}, []}}})))

def html_visible.total(read: HtmlRead) -> String & U32:
  HtmlRead{text, hidden, preheader, _} = read
  (text, (hidden + preheader : U32))

def visible(html: String) -> String & U32:
  html_visible.total(read(html))

# Comparing the decoded alternatives and Gmail image markers.

def word_char.ascii(ascii: Bool, +c: Char) -> Bool:
  match ascii:
    case True{}:
      Char.is_alpha(c) || Char.is_digit(c)
    case False{}:
      Words.word(C.u(c))

def word_char(+c: Char) -> Bool:
  word_char.ascii(U32.is_lt(C.u(c), 128), c)

def words.put(word: String, rest: List<&2, String>) -> List<&2, String>:
  match word:
    case SNil{}:
      rest
    case _:
      String.reverse(word) <> rest

def word_fold(ascii: Bool, c: Char, word: String) -> String:
  match ascii:
    case True{}:
      SCon{Char.to_lower(c), word}
    case False{}:
      String.reverse(Words.fold(c)) ++ word

def words.step(keep: Bool, +c: Char, word: String, words: List<&2, String>)
  -> String & List<&2, String>:
  match keep:
    case True{}:
      (word_fold(U32.is_lt(C.u(c), 128), c, word), words)
    case False{}:
      ("", words.put(word, words))

def words.go(~keep: Char -> Bool, text: String, state: String & List<&2, String>) -> List<&2, String>:
  match text:
    case SNil{}:
      (word, words) = state
      words.put(word, words)
    case SCon{+c, tail}:
      (word, words) = state
      words.go(~keep, tail, words.step(keep(c), c, word, words))

def distinct(xs: List<&2, String>, +previous: String) -> List<&2, String>:
  match xs:
    case Nil{}:
      []
    case +word <> tail:
      List.filter.put(String, word, distinct(tail, word), Bool.not(String.eq(word, previous)))

def word_set(text: String) -> List<&2, String>:
  distinct(List.sort(~String, ~String.is_le, words.go(~(c => word_char(c)), text, ("", []))), "")

def same_words(left: List<&2, String>, right: List<&2, String>) -> Bool:
  match left right:
    case Nil{} Nil{}:
      True{}
    case a <> left_tail b <> right_tail:
      String.eq(a, b) && same_words(left_tail, right_tail)
    case _ _:
      False{}

def nonspace(c: Char) -> Bool:
  Bool.not(Char.is_space(c))

def web_url(+token: String) -> Bool:
  (String.starts_with(token, "http://") && Bool.not(String.is_empty(String.drop(token, 7n)))) ||
    (String.starts_with(token, "https://") && Bool.not(String.is_empty(String.drop(token, 8n))))

def trim_link_punctuation(reversed: String) -> String:
  match reversed:
    case SCon{'.', t}:
      trim_link_punctuation(t)
    case SCon{',', t}:
      trim_link_punctuation(t)
    case SCon{';', t}:
      trim_link_punctuation(t)
    case SCon{':', t}:
      trim_link_punctuation(t)
    case SCon{'!', t}:
      trim_link_punctuation(t)
    case SCon{'?', t}:
      trim_link_punctuation(t)
    case SCon{'…', t}:
      trim_link_punctuation(t)
    case _:
      String.reverse(reversed)

def plain_url.trimmed(+token: String, +after_label: Bool) -> Bool:
  +wrapped = (String.starts_with(token, "<") && String.ends_with(token, ">")) ||
    (String.starts_with(token, "(") && String.ends_with(token, ")") && after_label)
  (wrapped && web_url(String.drop(token, 1n))) || (after_label && web_url(token))

def plain_url(token: String, after_label: Bool) -> Bool:
  plain_url.trimmed(trim_link_punctuation(String.reverse(token)), after_label)

def without_link_urls(tokens: List<&2, String>, +after_label: Bool)
  -> List<&2, String>:
  match tokens:
    case Nil{}:
      []
    case +token <> tail:
      +link = plain_url(token, after_label)
      List.filter.put(String, token, without_link_urls(tail, after_label || Bool.not(link)),
        Bool.not(link))

type ImageMarker is Data:
  ImageMarker{label: String, rest: String}

def image_marker.scan(s: String, fuel: Nat, label: String) -> Maybe<&2, ImageMarker>:
  match s fuel:
    case SCon{']', t} _:
      Some{ImageMarker{String.reverse(label), t}}
    case SCon{'\n', _} _:
      None{}
    case SCon{c, t} 1n+left:
      image_marker.scan(t, left, SCon{c, label})
    case _ _:
      None{}

def escape_label_markup(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'<', tail}:
      "&lt;" ++ escape_label_markup(tail)
    case SCon{c, tail}:
      SCon{c, escape_label_markup(tail)}

# A 1024-character marker can contribute at most 3072 distinct word
# characters (Unicode case folding expands one character into at most three).
# Larger sets cannot match. Capping keys keeps radix lookup work independent
# of the number of markers and the number and size of unrelated labels.
def image_key.store(+word: String, used: Nat, state: Map<&2, Bool> & Bool)
  -> Map<&2, Bool> & Nat & Bool:
  match state:
    case Tuple{map, True{}}:
      (map, used, True{})
    case Tuple{map, False{}}:
      +total = Nat.add(used, String.length(word))
      (Map.set(&2, Bool, map, word, True{}), total, Nat.is_le(total, 3072n))

def image_key.words(words: List<&2, String>, state: Map<&2, Bool> & Nat & Bool) -> Maybe<&2, String>:
  match words state:
    case _ Tuple{_, Tuple{_, False{}}}:
      None{}
    case Nil{} Tuple{seen, Tuple{_, True{}}}:
      Some{String.join(Map.keys(&2, Bool, seen), " ")}
    case +word <> tail Tuple{seen, Tuple{used, True{}}}:
      image_key.words(tail, image_key.store(word, used, Map.has(&2, Bool, seen, word)))

def image_key(s: String) -> Maybe<&2, String>:
  image_key.words(words.go(~(c => word_char(c)), s, ("", [])), (Map.new(&2, Bool), 0n, True{}))

def normalized_image_label(read: HtmlRead) -> Maybe<&2, String>:
  HtmlRead{text, _, _, _} = read
  image_key(text)

def image_index.add(key: Maybe<&2, String>, labels: Map<&2, Bool>) -> Map<&2, Bool>:
  match key:
    case Some{value}:
      Map.set(&2, Bool, labels, value, True{})
    case None{}:
      labels

def image_index(labels: List<&2, String>, index: Map<&2, Bool>) -> Map<&2, Bool>:
  match labels:
    case Nil{}:
      index
    case label <> tail:
      key = normalized_image_label(read(escape_label_markup(label)))
      image_index(tail, image_index.add(key, index))

def image_marker.matched(state: Map<&2, Bool> & Bool, rest: String)
  -> Map<&2, Bool> & Maybe<&2, String>:
  (index, hits) = state
  (index, Bool.pick(Maybe<&2, String>, hits, Some{rest}, None{}))

def image_marker.lookup(key: Maybe<&2, String>, labels: Map<&2, Bool>, rest: String)
  -> Map<&2, Bool> & Maybe<&2, String>:
  match key:
    case None{}:
      (labels, None{})
    case Some{value}:
      image_marker.matched(Map.has(&2, Bool, labels, value), rest)

def image_marker.after(marker: Maybe<&2, ImageMarker>, labels: Map<&2, Bool>)
  -> Map<&2, Bool> & Maybe<&2, String>:
  match marker:
    case None{}:
      (labels, None{})
    case Some{ImageMarker{label, rest}}:
      image_marker.lookup(image_key(label), labels, rest)

def image_marker.at(prefix: Bool, s: String, labels: Map<&2, Bool>)
  -> Map<&2, Bool> & Maybe<&2, String>:
  match prefix:
    case True{}:
      image_marker.after(image_marker.scan(String.drop(s, 7n), 1024n, ""), labels)
    case False{}:
      (labels, None{})

def images_omitted.go(fuel: Nat, +s: String, state: Map<&2, Bool> & Maybe<&2, String>,
  out: String) -> String:
  match fuel s state:
    case 0n _ _:
      String.reverse(out) ++ s
    case 1n+left _ Tuple{labels, Some{+rest}}:
      images_omitted.go(left, rest, image_marker.at(String.starts_with(rest, "[image:"), rest, labels),
        SCon{' ', out})
    case 1n+left SNil{} Tuple{_, None{}}:
      String.reverse(out)
    case 1n+left SCon{c, +t} Tuple{labels, None{}}:
      images_omitted.go(left, t, image_marker.at(String.starts_with(t, "[image:"), t, labels),
        SCon{c, out})

def images_omitted(+s: String, labels: List<&2, String>) -> String:
  match labels:
    case Nil{}:
      s
    case _:
      index = image_index(labels, Map.new(&2, Bool))
      images_omitted.go(String.length(s), s, image_marker.at(String.starts_with(s, "[image:"), s, index), "")

def alternatives_differ.compare(match_original: Bool, plain: String, visible_words: List<&2, String>,
  labels: List<&2, String>)
  -> Bool:
  match match_original:
    case True{}:
      False{}
    case False{}:
      normalized = images_omitted(plain, labels)
      tokens = List.reverse(&2, String, words.go(~nonspace, normalized, ("", [])))
      Bool.not(same_words(word_set(String.join(without_link_urls(tokens, False{}), " ")),
        visible_words))

def alternatives_differ.images(available: Bool, +plain: String, html: String,
  labels: List<&2, String>) -> Bool:
  match available:
    case True{}:
      +visible = word_set(html)
      alternatives_differ.compare(same_words(word_set(plain), visible), plain, visible, labels)
    case False{}:
      False{}

def alternatives_differ(available: Bool, plain: String, html: String) -> Bool:
  alternatives_differ.images(available, plain, html, [])

def body_signals(+plain: String, text: String, +html: String,
  visible: String, hidden_bytes: U32, image_labels: List<&2, String>) -> Content.BodySignals:
  Content.BodySignals{Content.controls(text), Content.controls(html), hidden_bytes,
    alternatives_differ.images(M.both_filled(plain, html), plain, visible, image_labels)}
