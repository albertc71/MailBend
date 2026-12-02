# Visibility stack boundaries from https://html.spec.whatwg.org/multipage/parsing.html
import Base

def contains(tags: List<&2, String>, tag: String) -> Bool:
  List.contains(~String, ~String.eq, tags, tag)

def special(tag: String) -> Bool:
  contains(["address", "applet", "area", "article", "aside", "base", "basefont",
    "bgsound", "blockquote", "body", "br", "button", "caption", "center", "col",
    "colgroup", "dd", "details", "dir", "div", "dl", "dt", "embed", "fieldset",
    "figcaption", "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3",
    "h4", "h5", "h6", "head", "header", "hgroup", "hr", "html", "iframe", "img",
    "input", "keygen", "li", "link", "listing", "main", "marquee", "menu", "meta",
    "nav", "noembed", "noframes", "noscript", "object", "ol", "p", "param",
    "plaintext", "pre", "script", "search", "section", "select", "source", "style",
    "summary", "table", "tbody", "td", "template", "textarea", "tfoot", "th",
    "thead", "title", "tr", "track", "ul", "wbr", "xmp",
    "math/mi", "math/mo", "math/mn", "math/ms", "math/mtext", "math/annotation-xml",
    "svg/foreignobject", "svg/desc", "svg/title"], tag)

type Scope is Data:
  Default{}
  ListItem{}
  Button{}
  Table{}
  Select{}
  OrdinaryEnd{}
  ItemStart{}
  Current{}

def in_scope_boundary(tag: String) -> Bool:
  contains(["applet", "caption", "html", "table", "td", "th", "marquee", "object",
    "select", "template", "math/mi", "math/mo", "math/mn", "math/ms", "math/mtext",
    "math/annotation-xml", "svg/foreignobject", "svg/desc", "svg/title"], tag)

def boundary(scope: Scope, +tag: String) -> Bool:
  match scope:
    case Default{}:
      in_scope_boundary(tag)
    case ListItem{}:
      in_scope_boundary(tag) || contains(["ol", "ul"], tag)
    case Button{}:
      in_scope_boundary(tag) || contains(["button"], tag)
    case Table{}:
      contains(["html", "table", "template"], tag)
    # The legacy select insertion mode, also used by html5lib 1.1, walks
    # past only option and optgroup. The current standard uses default scope.
    case Select{}:
      Bool.not(contains(["optgroup", "option"], tag))
    case OrdinaryEnd{}:
      special(tag)
    case ItemStart{}:
      special(tag) && Bool.not(contains(["address", "div", "p"], tag))
    case Current{}:
      True{}

def headings() -> List<&2, String>:
  ["h1", "h2", "h3", "h4", "h5", "h6"]

def table_sections() -> List<&2, String>:
  ["tbody", "tfoot", "thead"]

def table_cells() -> List<&2, String>:
  ["td", "th"]

def scoped_end(tag: String) -> Bool:
  contains(["address", "applet", "article", "aside", "blockquote", "button", "caption",
    "center", "details", "dialog", "dir", "div", "dl", "dd", "dt", "fieldset",
    "figcaption", "figure", "footer", "form", "header", "hgroup", "listing", "main",
    "marquee", "menu", "nav", "object", "ol", "pre", "search", "section", "summary",
    "template", "ul"], tag)

def closes_paragraph(tag: String) -> Bool:
  contains(["address", "article", "aside", "blockquote", "center", "dd", "details",
    "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer",
    "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "li",
    "listing", "main", "menu", "nav", "ol", "p", "plaintext", "pre", "search",
    "section", "table", "ul", "xmp"], tag)

def html_namespace(+tag: String) -> String:
  Bool.pick(String, contains(["svg", "math"], tag), tag ++ "/", "")

def namespace(+tag: String, +parent: String) -> String:
  match parent:
    case "svg/desc":
      html_namespace(tag)
    case "svg/title":
      html_namespace(tag)
    case "svg/foreignobject":
      html_namespace(tag)
    case _:
      Bool.pick(String, String.starts_with(parent, "svg/"), "svg/",
        Bool.pick(String, String.starts_with(parent, "math/"),
          Bool.pick(String, contains(["math/mi", "math/mo", "math/mn", "math/ms", "math/mtext"], parent)
            && Bool.not(contains(["mglyph", "malignmark"], tag)), html_namespace(tag), "math/"),
          html_namespace(tag)))
