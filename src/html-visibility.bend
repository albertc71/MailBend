# Browser-visible text, CSS visibility, and image labels.

import Base
import ./codec.bend as C
import ./html-entities.bend as Entities
import ./html-font.bend as Font
import ./html-tree.bend as Tree
import ./mime.bend as M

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

# Clean reads also end an attribute name at '/', as browsers do; legacy
# reads keep their established attribute scan.
def html_style.step(at: StyleScan, +c: Char, wanted: String, clean: Bool) -> StyleScan:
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
          Bool.pick(StyleScan, clean && Char.is_eq(c, '/'), StyleBefore{},
            StyleName{SCon{Char.to_lower(c), key}})))
    case StyleAfter{+key}:
      Bool.pick(StyleScan, Char.is_eq(c, '='), StyleStart{String.eq(key, wanted)},
        Bool.pick(StyleScan, M.html_text.is_space(c), StyleAfter{key},
          Bool.pick(StyleScan, clean && Char.is_eq(c, '/'), StyleBefore{},
            StyleName{SCon{Char.to_lower(c), ""}})))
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
  +wanted: String, +clean: Bool) -> String:
  match s found stop:
    case _ Some{value} _:
      value
    case _ _ True{}:
      ""
    case SNil{} _ _:
      ""
    case SCon{+c, tail} None{} False{}:
      html_style.read(tail, html_style.step(at, c, wanted, clean),
        html_style.done(at, c), html_style.end_tag(at, c), wanted, clean)

def html_attribute(source: String, name: String, clean: Bool) -> String:
  html_style.read(source, StyleTag{}, None{}, False{}, String.reverse(name), clean)

def html_attr_present.step(at: StyleScan, +c: Char, wanted: String) -> StyleScan:
  match at:
    case StyleTag{}:
      Bool.pick(StyleScan, M.html_text.is_space(c) || Char.is_eq(c, '/'), StyleBefore{}, StyleTag{})
    case StyleBefore{}:
      Bool.pick(StyleScan, M.html_text.is_space(c) || Char.is_eq(c, '/'),
        StyleBefore{}, StyleName{SCon{Char.to_lower(c), ""}})
    case StyleName{+key}:
      Bool.pick(StyleScan, Char.is_eq(c, '='), StyleStart{String.eq(key, wanted)},
        Bool.pick(StyleScan, M.html_text.is_space(c), StyleAfter{key},
          Bool.pick(StyleScan, Char.is_eq(c, '/'), StyleBefore{},
            StyleName{SCon{Char.to_lower(c), key}})))
    case StyleAfter{+key}:
      Bool.pick(StyleScan, Char.is_eq(c, '='), StyleStart{String.eq(key, wanted)},
        Bool.pick(StyleScan, M.html_text.is_space(c), StyleAfter{key},
          Bool.pick(StyleScan, Char.is_eq(c, '/'), StyleBefore{},
            StyleName{SCon{Char.to_lower(c), ""}})))
    case StyleStart{+keep}:
      Bool.pick(StyleScan, M.html_text.is_space(c), StyleStart{keep},
        Bool.pick(StyleScan, M.html_text.is_quote(c), StyleValue{keep, c, ""},
          StyleValue{keep, C.chr(0), ""}))
    case StyleValue{keep, +quote, _}:
      Bool.pick(StyleScan, html_style.value_end(quote, c), StyleBefore{},
        StyleValue{keep, quote, ""})

def html_attr_present.hit(at: StyleScan, +c: Char, +wanted: String) -> Bool:
  match at:
    case StyleName{key}:
      (Char.is_eq(c, '=') || Char.is_eq(c, '>') || Char.is_eq(c, '/')) && String.eq(key, wanted)
    case StyleAfter{key}:
      Bool.not(M.html_text.is_space(c)) && String.eq(key, wanted)
    case StyleStart{keep}:
      keep
    case _:
      False{}

def html_attr_present.read(s: String, +at: StyleScan, found: Bool, stop: Bool,
  +wanted: String) -> Bool:
  match s found stop:
    case _ True{} _:
      True{}
    case _ _ True{}:
      False{}
    case SNil{} _ _:
      False{}
    case SCon{+c, tail} False{} False{}:
      html_attr_present.read(tail, html_attr_present.step(at, c, wanted),
        html_attr_present.hit(at, c, wanted), html_style.end_tag(at, c), wanted)

def html_has_attribute(source: String, name: String) -> Bool:
  html_attr_present.read(source, StyleTag{}, False{}, False{}, String.reverse(name))

def html_style.reference.value(name: String) -> Maybe<&2, String>:
  match name:
    case SCon{'#', _}:
      Maybe.map(&2, Char, String, c => SCon{c, ""}, M.html_text.decode(name))
    case _:
      Entities.lookup(name)

def html_style.reference.append(decoded: Maybe<&2, String>, name: String, rev: String) -> String:
  match decoded:
    case Some{text}:
      String.reverse(text) ++ rev
    case None{}:
      SCon{';', name ++ SCon{'&', rev}}

def html_style.reference.flush(pending: Maybe<&2, String>, rev: String) -> String:
  match pending:
    case Some{name}:
      name ++ SCon{'&', rev}
    case None{}:
      rev

def html_style.reference.step(more: Bool, c: Char, name: String, rev: String)
  -> Maybe<&2, String> & String:
  match more:
    case True{}:
      (Some{SCon{c, name}}, rev)
    case False{}:
      (None{}, SCon{c, name ++ SCon{'&', rev}})

# Decode the raw attribute once, after HTML quoting and before CSS quoting.
def html_style.decode.go(s: String, state: Maybe<&2, String> & String) -> String:
  match s state:
    case SNil{} Tuple{pending, rev}:
      String.reverse(html_style.reference.flush(pending, rev))
    case SCon{'&', tail} Tuple{pending, rev}:
      html_style.decode.go(tail, (Some{""}, html_style.reference.flush(pending, rev)))
    case SCon{';', tail} Tuple{Some{+name}, rev}:
      html_style.decode.go(tail, (None{},
        html_style.reference.append(html_style.reference.value(String.reverse(name)), name, rev)))
    case SCon{+c, tail} Tuple{Some{name}, rev}:
      html_style.decode.go(tail, html_style.reference.step(
        Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '#'), c, name, rev))
    case SCon{c, tail} Tuple{None{}, rev}:
      html_style.decode.go(tail, (None{}, SCon{c, rev}))

def html_style.decode(encoded: Bool, s: String) -> String:
  match encoded:
    case True{}:
      html_style.decode.go(s, (None{}, ""))
    case False{}:
      s

type CssValue is Data:
  CssValue{value: String, important: Bool}

def html_style.choose(last: CssValue, candidate: CssValue) -> CssValue:
  CssValue{old, +important} = last
  CssValue{new, +priority} = candidate
  Bool.pick(CssValue, priority || Bool.not(important), CssValue{new, priority},
    CssValue{old, important})

def html_style.shorthand(parsed: Maybe<&2, Font.Shorthand>, key: String) -> Maybe<&2, String>:
  match parsed key:
    case Some{Font.Shorthand{size, _}} "font-size":
      Some{size}
    case Some{Font.Shorthand{_, line}} "line-height":
      Some{line}
    case _ _:
      None{}

def html_style.longhand.of(i: U32, +value: String) -> Maybe<&2, String>:
  match i:
    case 0:
      Bool.pick(Maybe<&2, String>, Font.size.invalid(value), None{}, Some{value})
    case 1:
      Bool.pick(Maybe<&2, String>, Font.css_wide(value) || Font.line_height(value),
        Some{value}, None{})
    case _:
      Some{value}

def html_style.longhand(+value: String, key: String) -> Maybe<&2, String>:
  html_style.longhand.of(C.index_of(key, ["font-size", "line-height"]), value)

def html_style.mapped(shorthand: Bool, value: String, key: String) -> Maybe<&2, String>:
  match shorthand:
    case True{}:
      html_style.shorthand(Font.shorthand(String.trim(value)), key)
    case False{}:
      html_style.longhand(String.trim(value), key)

def html_style.value.apply(parsed: Maybe<&2, String>, important: Bool, last: CssValue) -> CssValue:
  match parsed:
    case Some{value}:
      html_style.choose(last, CssValue{value, important})
    case None{}:
      last

def html_style.value.parts(parts: List<&2, String>, +last: CssValue, shorthand: Bool,
  key: String) -> CssValue:
  match parts:
    case first <> Nil{}:
      html_style.value.apply(html_style.mapped(shorthand, first, key), False{}, last)
    case first <> suffix <> Nil{}:
      Bool.pick(CssValue, String.eq(String.trim(suffix), "important"),
        html_style.value.apply(html_style.mapped(shorthand, first, key), True{}, last), last)
    case _:
      last

def html_style.declaration.apply(active: Bool, shorthand: Bool, key: String, value: String,
  last: CssValue) -> CssValue:
  match active:
    case True{}:
      html_style.value.parts(Font.split(value, '!'), last, shorthand, key)
    case False{}:
      last

def html_style.declaration(parts: List<&2, String>, +key: String, +last: CssValue) -> CssValue:
  match parts:
    case name <> value <> Nil{}:
      +property = String.trim(name)
      +shorthand = String.eq(property, "font") && Font.among(key, ["font-size", "line-height"])
      html_style.declaration.apply(String.eq(property, key) || shorthand, shorthand,
        key, value, last)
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
  String.is_empty(value) || Font.css_wide.inherits(value)

def html_style.hidden_visibility(+value: String, inherited: Bool) -> Bool:
  Bool.pick(Bool, html_style.inherits(value), inherited, String.eq(value, "hidden"))

def html_style.offscreen.effective(out_of_flow: Bool, +declarations: List<&2, String>,
  inherited: Bool) -> Bool:
  match out_of_flow:
    case True{}:
      html_style.offscreen(html_style.property(declarations, "left")) ||
        html_style.offscreen(html_style.property(declarations, "top"))
    case False{}:
      inherited

def html_style.frame(+declarations: List<&2, String>, tag: String, depth: U32,
  parent_hidden: Bool, parent_invisible: Bool, parent_offscreen: Bool, simple: Bool,
  parent_font: M.HtmlFont, +root_font: M.HtmlFont, +is_root: Bool) -> M.HtmlFrame:
  opacity = html_style.property(declarations, "opacity")
  +position = html_style.property(declarations, "position")
  hidden = parent_hidden || String.eq(html_style.property(declarations, "display"), "none") ||
    List.contains(~String, ~String.eq, ["0", "0.0", "0%"], opacity)
  out_of_flow = String.eq(position, "absolute") || String.eq(position, "fixed")
  offscreen = html_style.offscreen.effective(out_of_flow, declarations, parent_offscreen)
  +font = Font.metrics(html_style.property(declarations, "font-size"),
    html_style.property(declarations, "line-height"), parent_font, root_font, is_root)
  M.HtmlFrame{tag, depth, hidden, font, Bool.pick(M.HtmlFont, is_root, font, root_font),
    html_style.hidden_visibility(html_style.property(declarations, "visibility"), parent_invisible),
    offscreen, simple}

def html_style.declarations(source: String, clean: Bool) -> List<&2, String>:
  +style = html_attribute(source, "style", clean)
  Font.split(String.to_lower(html_style.decode(String.contains(style, "&"), style)), ';')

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
    case M.HtmlFrame{+tag, _, _, _, _, _, _, _} <> tail False{} False{}:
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

def html_text.frames.implied.tag.of(i: U32, name: String, frames: List<&2, M.HtmlFrame>)
  -> List<&2, M.HtmlFrame>:
  match i:
    case 0:
      html_text.frames.pop(frames, ["li"], Tree.ItemStart{})
    case 1:
      html_text.frames.pop(frames, ["dt", "dd"], Tree.ItemStart{})
    case 2:
      html_text.frames.pop(frames, ["dt", "dd"], Tree.ItemStart{})
    case 3:
      html_text.frames.pop(frames, ["button"], Tree.Default{})
    case 4:
      html_text.frames.pop(frames, Tree.table_cells(), Tree.Table{})
    case 5:
      html_text.frames.pop(frames, Tree.table_cells(), Tree.Table{})
    case 6:
      html_text.frames.pop(frames, ["tr"], Tree.Table{})
    case 7:
      html_text.frames.pop(frames, ["option"], Tree.Current{})
    case 8:
      html_text.frames.pop(html_text.frames.pop(frames, ["option"], Tree.Current{}),
        ["optgroup"], Tree.Current{})
    case _:
      html_text.frames.section(Tree.contains(Tree.table_sections(), name), frames)

def html_text.frames.implied.tag(+name: String, frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  html_text.frames.implied.tag.of(C.index_of(name,
    ["li", "dt", "dd", "button", "td", "th", "tr", "option", "optgroup"]), name, frames)

def html_text.frames.implied(+name: String, frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  html_text.frames.paragraph(Tree.closes_paragraph(name), html_text.frames.implied.tag(name, frames))

# Only clean reads hide an element for its HTML `hidden` attribute.
def html_text.frames.attr_hidden(clean: Bool, source: String) -> Bool:
  match clean:
    case True{}:
      html_has_attribute(source, "hidden")
    case False{}:
      False{}

# A 257th open element freezes the stack instead of growing it, which keeps
# each scope search within 256 frames. The frozen top's depth, 257, tells
# readers that the tree is no longer tracked, so they hide what follows.
def html_text.frames.push(+frames: List<&2, M.HtmlFrame>, +name: String, +source: String,
  +simple: Bool, +clean: Bool) -> List<&2, M.HtmlFrame>:
  match frames:
    case Nil{}:
      [html_style.frame(html_style.declarations(source, clean), name, 1,
        html_text.frames.attr_hidden(clean, source), False{}, False{}, simple, Font.initial_metrics(), Font.initial_metrics(),
        String.eq(name, "html"))]
    case M.HtmlFrame{tag, 256, subtree, font, root, invisible, offscreen, in_simple} <> tail:
      M.HtmlFrame{tag, 257, subtree, font, root, invisible, offscreen, in_simple} <> tail
    case M.HtmlFrame{tag, depth, subtree, font, root, invisible, offscreen, in_simple} <> tail:
      html_style.frame(html_style.declarations(source, clean), name, (depth + 1 : U32),
        subtree || html_text.frames.attr_hidden(clean, source), invisible, offscreen,
        simple || in_simple, font, root, False{}) <> frames

def html_text.frames.insert(void: Bool, simple: Bool, name: String, source: String,
  frames: List<&2, M.HtmlFrame>, clean: Bool) -> List<&2, M.HtmlFrame>:
  match void:
    case True{}:
      frames
    case False{}:
      html_text.frames.push(frames, name, source, simple, clean)

def html_text.simple_tag(name: String) -> Bool:
  Tree.contains(["svg", "math", "select", "noscript"], name)

def html_text.frames.parent(frames: List<&2, M.HtmlFrame>) -> String:
  match frames:
    case M.HtmlFrame{tag, _, _, _, _, _, _, _} <> _:
      tag
    case Nil{}:
      ""

def html_text.frames.open(+ns: String, +name: String, source: String, +frames: List<&2, M.HtmlFrame>,
  clean: Bool) -> List<&2, M.HtmlFrame>:
  match ns:
    case "":
      html_text.frames.insert(html_text.void_tag(name), html_text.simple_tag(name), name,
        source, html_text.frames.implied(name, frames), clean)
    case _:
      html_text.frames.push(frames, ns ++ name, source, True{}, clean)

def html_text.frames.close.of(i: U32, +name: String, +frames: List<&2, M.HtmlFrame>)
  -> List<&2, M.HtmlFrame>:
  match i:
    case 0:
      html_text.frames.pop(frames, [name], Tree.ListItem{})
    case 1:
      html_text.frames.pop(frames, [name], Tree.Button{})
    case 2:
      html_text.frames.pop(frames, [name], Tree.Default{})
    case 3:
      html_text.frames.pop(frames, [name], Tree.Current{})
    case 4:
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

def html_text.frames.close(+name: String, +frames: List<&2, M.HtmlFrame>) -> List<&2, M.HtmlFrame>:
  html_text.frames.close.of(C.index_of(name, ["li", "p", "select", "option", "optgroup"]),
    name, frames)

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
  source: String, clean: Bool) -> List<&2, M.HtmlFrame>:
  match frames close:
    # Without the deeper element names, a close cannot safely undo a frame.
    case M.HtmlFrame{_, 257, _, _, _, _, _, _} <> _ _:
      frames
    case _ True{}:
      html_text.frames.end(name, frames, html_text.end_namespace(name, html_text.frames.parent(frames)))
    case _ False{}:
      html_text.frames.open(Tree.namespace(name, html_text.frames.parent(frames)), name, source, frames,
        clean)

def html_text.image_frame_visible(frame: M.HtmlFrame) -> Bool:
  M.HtmlFrame{_, _, subtree, _, _, invisible, offscreen, _} = frame
  Bool.not(subtree || invisible || offscreen)

def html_text.image_visible(frames: List<&2, M.HtmlFrame>, source: String) -> Bool:
  match frames:
    case Nil{}:
      html_text.image_frame_visible(html_style.frame(html_style.declarations(source, False{}), "img", 0,
        False{}, False{}, False{}, False{},
        Font.initial_metrics(), Font.initial_metrics(), False{}))
    case M.HtmlFrame{_, depth, subtree, font, root, invisible, offscreen, simple} <> _:
      Bool.not(U32.is_ge(depth, 257) || offscreen) &&
        html_text.image_frame_visible(html_style.frame(html_style.declarations(source, False{}), "img", 0,
          subtree, invisible, False{}, simple, font, root, False{}))

def html_text.image.add(visible: Bool, source: String, labels: List<&2, String>) -> List<&2, String>:
  match visible:
    case True{}:
      +label = String.trim(html_attribute(source, "alt", False{}))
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
    case M.VisibleHtml{+frames, M.HtmlHiddenRun{bytes, _, _, preheader, labels}}:
      M.VisibleHtml{html_text.frames.change(frames, close, name, source, False{}),
        M.HtmlHiddenRun{bytes, 0, False{}, preheader,
          html_text.images(Bool.not(close) && String.eq(name, "img"), frames, source, labels)}}
    case _:
      v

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
    case M.VisibleHtml{frames, M.HtmlHiddenRun{bytes, _, _, first, labels}}:
      +preheader = Maybe.default(&2, U32, first, 0)
      HtmlRead{String.reverse(text), (bytes - preheader : U32), preheader, labels}
    case _:
      HtmlRead{String.reverse(text), 0, 0, []}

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

def escape_label_markup(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'<', tail}:
      "&lt;" ++ escape_label_markup(tail)
    case SCon{c, tail}:
      SCon{c, escape_label_markup(tail)}

def visible_text(view: HtmlRead) -> String:
  HtmlRead{text, _, _, _} = view
  text

def label_text(raw: String) -> String:
  visible_text(read(escape_label_markup(raw)))
