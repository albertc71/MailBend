import Base
import ./clean-link.bend as Link
import ./clean-ledger.bend as Ledger
import ./codec.bend as C
import ./html-entities.bend as Entities
import ./html-visibility.bend as Html
import ./mime.bend as M

type ImageCounts is Data:
  ImageCounts{all: U32, remote: U32, pixels: U32, embedded: Map<&2, U32>}

def image_counts() -> ImageCounts:
  ImageCounts{0, 0, 0, Map.new(&2, U32)}

def image.pixel_dimension(+value: String) -> Bool:
  +n = String.trim(value)
  C.is_in(n, ["0", "1", "0px", "1px"])

def image.pixel(source: String) -> Bool:
  +tag = source
  +style = Html.html_style.declarations(tag, True{})
  width = Html.html_attribute(tag, "width", True{})
  height = Html.html_attribute(tag, "height", True{})
  (image.pixel_dimension(width) || image.pixel_dimension(Html.html_style.property(style, "width"))) &&
    (image.pixel_dimension(height) || image.pixel_dimension(Html.html_style.property(style, "height")))

def image.embedded.count(index: U32, found: Map<&2, U32> & U32) -> Map<&2, U32>:
  (counts, n) = found
  Map.set(&2, U32, counts, U32.show(index), (n + 1 : U32))

def image.embedded.put(+index: U32, +counts: Map<&2, U32>) -> Map<&2, U32>:
  match index:
    case 4294967295:
      counts
    case _:
      image.embedded.count(index, Map.get(U32, 0, counts, U32.show(index)))

def image.embedded.url(decoded: Maybe<&2, String>, +ids: Map<&2, U32>, counts: Map<&2, U32>)
  -> Map<&2, U32>:
  match decoded:
    case Some{cid}:
      image.embedded.put(Pair.snd(Map<&2, U32>, U32,
        Map.get(U32, 4294967295, ids, "<" ++ cid ++ ">")), counts)
    case None{}:
      counts

def image.embedded(cid: Bool, url: String, ids: Map<&2, U32>, counts: Map<&2, U32>)
  -> Map<&2, U32>:
  match cid:
    case True{}:
      image.embedded.url(Link.percent.go(String.drop(url, 4n), "", True{}), ids, counts)
    case False{}:
      counts

def image.add(+source: String, +url: String, ids: Map<&2, U32>, counts: ImageCounts) -> ImageCounts:
  ImageCounts{all, remote, pixels, embedded} = counts
  +lower = String.to_lower(url)
  +external = String.starts_with(lower, "https://") || String.starts_with(lower, "http://") ||
    String.starts_with(lower, "//")
  ImageCounts{(all + 1 : U32),
    (remote + Bool.pick(U32, external, 1, 0) : U32),
    (pixels + Bool.pick(U32, external && image.pixel(source), 1, 0) : U32),
    image.embedded(String.starts_with(lower, "cid:"), url, ids, embedded)}

type Anchor is Data:
  Anchor{href: String, from: U32}
  OmitAnchor{}

type Row is Data:
  Row{text: String, target: Link.Link}

type Details is Data:
  Details{active: Maybe<&2, Anchor>, links: List<&2, Row>, count: U32, omitted: U32,
    images: ImageCounts}

def label(out: M.HtmlOut, n: U32) -> String:
  M.HtmlOut{text, _, _, _} = out
  String.trim(String.reverse(String.take(text, U32.to_nat(n))))

def written(out: M.HtmlOut) -> U32:
  match out:
    case M.HtmlOut{_, _, _, M.CleanHtml{_, _, n, _}}:
      n
    case _:
      0

def padding(out: M.HtmlOut) -> U32:
  match out:
    case M.HtmlOut{_, _, _, M.CleanHtml{_, _, _, n}}:
      n
    case _:
      0

def close_anchor.add(keep: Bool, href: String, out: M.HtmlOut, length: U32,
  links: List<&2, Row>, count: U32, omitted: U32, images: ImageCounts) -> Details:
  match keep:
    case True{}:
      Details{None{}, Row{label(out, length), Link.result(href)} <> links,
        (count + 1 : U32), omitted, images}
    case False{}:
      Details{None{}, links, count, (omitted + 1 : U32), images}

def close_anchor(details: Details, +out: M.HtmlOut) -> Details:
  match details:
    case Details{Some{Anchor{href, from}}, links, +count, omitted, images}:
      +n = (written(out) - from : U32)
      close_anchor.add(U32.is_lt(count, 256) && U32.is_le(n, 4096), href, out, n,
        links, count, omitted, images)
    case Details{Some{OmitAnchor{}}, links, count, omitted, images}:
      Details{None{}, links, count, (omitted + 1 : U32), images}
    case _:
      details

def open_anchor.admit(href: String, n: U32) -> Anchor:
  +decoded = Link.decode(href)
  Bool.pick(Anchor, Link.safe_href(decoded), Anchor{decoded, n}, OmitAnchor{})

def open_anchor.bounded(fit: Bool, href: String, n: U32) -> Anchor:
  match fit:
    case True{}:
      open_anchor.admit(href, n)
    case False{}:
      OmitAnchor{}

def open_anchor.href(value: Maybe<&2, String>, n: U32) -> Maybe<&2, Anchor>:
  match value:
    case None{}:
      None{}
    case Some{+href}:
      Some{open_anchor.bounded(U32.is_le(C.utf8_len(href), 4096), href, n)}

def open_anchor.large(has_href: Bool) -> Maybe<&2, Anchor>:
  match has_href:
    case True{}:
      Some{OmitAnchor{}}
    case False{}:
      None{}

def open_anchor.pick(large: Bool, source: String, out: M.HtmlOut, details: Details) -> Details:
  match large details:
    case True{} Details{_, links, count, omitted, images}:
      Details{open_anchor.large(Html.html_has_attribute(source, "href")),
        links, count, omitted, images}
    case False{} Details{_, links, count, omitted, images}:
      Details{open_anchor.href(Link.attribute(source, "href"), written(out)),
        links, count, omitted, images}

def update_details(hide_open: Bool, inert_close: Bool, close: Bool, name: String, +source: String,
  width: U32, +out: M.HtmlOut, details: Details, ids: Map<&2, U32>) -> Details:
  match hide_open inert_close close name:
    case False{} _ False{} "a":
      open_anchor.pick(U32.is_gt(width, 8192), source, out, close_anchor(details, out))
    case _ False{} True{} "a":
      close_anchor(details, out)
    case _ _ False{} "img":
      Details{active, links, count, omitted, images} = details
      +url = Html.html_attribute(source, "src", True{})
      Details{active, links, count, omitted,
        image.add(source, String.trim(Link.decode(url)), ids, images)}
    case _ _ _ _:
      details

# A raw text end tag, such as "</style", searched for from inside an
# Outlook-only block and kept, so it is searched for again only past what
# was found. Missing: the rest of the input does not hold it, and the rest
# only shrinks. Ahead: its next occurrence, with `endifs` <![endif]> markers
# still before it, `reopened` of them before the last <![if ...]> marker or
# start tag of the same element there, and `closes` blocks around it closed
# after it, as end_tag.closes counts.
type EndSearch is Data:
  Missing{closer: String}
  Ahead{closer: String, endifs: U32, reopened: U32, closes: U32}

# `cells` holds, for each open table, innermost first, whether its current
# row already has a cell.
type Scope is Data:
  Scope{head: Bool, templates: U32, cells: List<&2, Bool>, raw: Maybe<&2, Ledger.Bucket>,
    bogus: Ledger.Bucket, conditionals: U32, searches: List<&2, EndSearch>}

def inert(scope: Scope) -> Bool:
  Scope{head, templates, _, _, _, mso, _} = scope
  head || U32.is_gt(templates, 0) || U32.is_gt(mso, 0)

def scoped.bucket(scope: Scope, bucket: Ledger.Bucket) -> Ledger.Bucket:
  Scope{_, _, _, _, _, depth, _} = scope
  Bool.pick(Ledger.Bucket, U32.is_gt(depth, 0), Ledger.CommentBytes{}, bucket)

def dropping(name: String) -> Maybe<&2, Ledger.Bucket>:
  match name:
    case "style":
      Some{Ledger.CssBytes{}}
    case "script":
      Some{Ledger.ScriptBytes{}}
    case "title":
      Some{Ledger.HiddenBytes{}}
    case "iframe":
      Some{Ledger.HiddenBytes{}}
    case "noembed":
      Some{Ledger.HiddenBytes{}}
    case "noframes":
      Some{Ledger.HiddenBytes{}}
    case _:
      None{}

def cell_stack.top(cells: List<&2, Bool>) -> Bool:
  match cells:
    case Nil{}:
      False{}
    case top <> _:
      top

def cell_stack.set(value: Bool, cells: List<&2, Bool>) -> List<&2, Bool>:
  match cells:
    case Nil{}:
      [value]
    case _ <> rest:
      value <> rest

def cell_stack.pop(cells: List<&2, Bool>) -> List<&2, Bool>:
  match cells:
    case Nil{}:
      []
    case _ <> rest:
      rest

def cell_stack.tag(close: Bool, name: String, cells: List<&2, Bool>) -> List<&2, Bool>:
  match close name:
    case False{} "table":
      False{} <> cells
    case True{} "table":
      cell_stack.pop(cells)
    case _ "tr":
      cell_stack.set(False{}, cells)
    case False{} "td":
      cell_stack.set(True{}, cells)
    case False{} "th":
      cell_stack.set(True{}, cells)
    case _ _:
      cells

# In the head, a start tag of anything but head content, or </body>,
# </html> or </br>, ends the head, as a browser's parser ends it.
def stays_in_head(close: Bool, name: String) -> Bool:
  match close:
    case False{}:
      C.is_in(name, ["base", "basefont", "bgsound", "link", "meta", "noframes", "script", "style",
        "template", "title", "noscript", "head", "html"])
    case True{}:
      Bool.not(C.is_in(name, ["body", "html", "br"]))

# A table tag in skipped markup (head, template or an Outlook-only block)
# leaves the visible tables' cells as they were. A tag inside an
# Outlook-only block also leaves the head and template depth around the
# block as they were, so the block cannot end or open either one. Raw text
# opens only with `reads_raw`.
def scope.tag(scope: Scope, +close: Bool, +name: String, reads_raw: Bool,
  searches: List<&2, EndSearch>) -> Scope:
  Scope{+head, +templates, +cells, _, +bogus, +depth, _} = scope
  +outside = U32.is_zero(depth)
  +template = outside && String.eq(name, "template")
  +next_head = Bool.pick(Bool, outside && U32.is_zero(templates) && String.eq(name, "head"),
    Bool.not(close),
    head && (U32.is_gt(templates, 0) || Bool.not(outside) || stays_in_head(close, name)))
  +next_templates = Bool.pick(U32, template, Bool.pick(U32, close, (U32.max(templates, 1) - 1 : U32),
    (templates + 1 : U32)), templates)
  +skipped = inert(Scope{next_head, next_templates, [], None{}, bogus, depth, []})
  Scope{next_head, next_templates,
    Bool.pick(List<&2, Bool>, skipped, cells, cell_stack.tag(close, name, cells)),
    Bool.pick(Maybe<&2, Ledger.Bucket>, close || Bool.not(reads_raw), None{}, dropping(name)), bogus,
    depth, searches}

def hidden(out: M.HtmlOut) -> Bool:
  match out:
    case M.HtmlOut{_, _, _, M.CleanHtml{frames, blocked, _, _}}:
      blocked || M.html_text.frame_hidden(frames)
    case _:
      False{}

def scope.inert(blocked: Bool, out: M.HtmlOut) -> M.HtmlOut:
  match out:
    case M.HtmlOut{text, gap, pre, M.CleanHtml{frames, _, n, padding}}:
      M.HtmlOut{text, gap, pre, M.CleanHtml{frames, blocked, n, padding}}
    case other:
      other

def frames.tag(blocked: Bool, frames: List<&2, M.HtmlFrame>, close: Bool, name: String,
  source: String) -> List<&2, M.HtmlFrame>:
  match blocked:
    case True{}:
      frames
    case False{}:
      Html.html_text.frames.change(frames, close, name, source, True{})

def update_out(blocked: Bool, new_inert: Bool, close: Bool, name: String, source: String,
  +out: M.HtmlOut) -> M.HtmlOut:
  match out:
    case M.HtmlOut{text, gap, pre, M.CleanHtml{frames, _, n, pads}}:
      M.HtmlOut{text, gap, pre, M.CleanHtml{
        frames.tag(blocked, frames, close, name, source), new_inert, n, pads}}
    case _:
      out

def tag.format(open: Bool, name: String, cell: Bool, out: M.HtmlOut) -> M.HtmlOut:
  match open name cell:
    case True{} "li" _:
      M.html_text.widen(1, M.html_text.write('-', out))
    case True{} "td" True{}:
      M.html_text.widen(1, M.html_text.write('|', out))
    case True{} "th" True{}:
      M.html_text.widen(1, M.html_text.write('|', out))
    case _ _ _:
      out

def tag.layout(show: Bool, tag: M.HtmlTag, +close: Bool, +name: String, cell: Bool,
  out: M.HtmlOut) -> M.HtmlScan & M.HtmlOut:
  match show tag:
    case True{} _:
      M.html_text.act(tag, close,
        tag.format(Bool.not(close), name, cell, M.html_text.widen(M.html_text.gap_of(name), out)))
    case False{} M.Opens{scan}:
      M.html_text.act(M.Opens{scan}, close, out)
    case False{} _:
      (M.InText{M.Markup{}}, out)

type State is Data:
  State{scan: M.HtmlScan, out: M.HtmlOut, scope: Scope, pending: U32,
    ledger: Ledger.Ledger, details: Details}

# What one input character does, with its bytes' accounting left as a
# ledger step, so every route reaches the ledger only through
# decision.apply.
type Decision is Data:
  Decision{scan: M.HtmlScan, out: M.HtmlOut, scope: Scope, details: Details, account: Ledger.Step}

def decision.state(scan: M.HtmlScan, out: M.HtmlOut, scope: Scope,
  accounted: Ledger.Ledger & U32, details: Details) -> State:
  (ledger, pending) = accounted
  State{scan, out, scope, pending, ledger, details}

def decision.apply(decision: Decision, ledger: Ledger.Ledger, pending: U32, width: U32) -> State:
  Decision{scan, out, scope, details, account} = decision
  decision.state(scan, out, scope, Ledger.step_apply(account, ledger, pending, width), details)

def tag.bucket(raw: Maybe<&2, Ledger.Bucket>, +name: String, hide: Bool) -> Ledger.Bucket:
  match raw:
    case Some{kind}:
      kind
    case None{}:
      match name:
        case "style":
          Ledger.CssBytes{}
        case "script":
          Ledger.ScriptBytes{}
        case _:
          Bool.pick(Ledger.Bucket, hide, Ledger.HiddenBytes{}, Ledger.MarkupBytes{})

def tag.decision(layout: M.HtmlScan & M.HtmlOut, scope: Scope, details: Details,
  account: Ledger.Step) -> Decision:
  (scan, out) = layout
  Decision{scan, out, scope, details, account}

type Conditional is Data:
  MsoStart{}
  MsoEnd{}
  OrdinaryMarkup{}

def conditional.tag(c: Char, rest: String) -> Conditional:
  match c:
    case '[':
      +prefix = String.to_lower(String.take(rest, 7n))
      Bool.pick(Conditional, String.starts_with(prefix, "if ") || String.starts_with(prefix, "if\t"),
        MsoStart{}, Bool.pick(Conditional, String.starts_with(prefix, "endif]"), MsoEnd{}, OrdinaryMarkup{}))
    case _:
      OrdinaryMarkup{}

# The conditional marker `s` starts with, read as the scanner reads one
# after "<!".
def marker.at(s: String) -> Conditional:
  match s:
    case SCon{'<', SCon{'!', SCon{c, rest}}}:
      conditional.tag(c, rest)
    case _:
      OrdinaryMarkup{}

def conditional(before: M.HtmlScan, c: Char, rest: String) -> Conditional:
  match before:
    case M.Bang{}:
      conditional.tag(c, rest)
    case _:
      OrdinaryMarkup{}

def marker.ends(marker: Conditional) -> U32:
  match marker:
    case MsoEnd{}:
      1
    case _:
      0

# Whether `s` starts with `left` in any case and then a tag delimiter, as
# the scanner matches the end tag of raw text.
def end_tag.here(left: String, s: String) -> Bool:
  match left s:
    case SNil{} SCon{c, _}:
      M.html_text.is_delimiter(c)
    case SCon{d, more} SCon{c, tail}:
      Char.is_eq(Char.to_lower(c), d) && end_tag.here(more, tail)
    case _ _:
      False{}

# The start tag, such as "<style", of the element `closer` ends.
def end_tag.opener(closer: String) -> String:
  "<" ++ String.drop(closer, 2n)

# The <![endif]> markers met so far, and how many of them come before the
# last <![if ...]> marker or start tag of the element met.
type Markers is Data:
  Markers{endifs: U32, reopened: U32}

# Where a search found an end tag: the markers before it and the input
# from it on.
type Found is Data:
  Found{counts: Markers, at: String}

def markers.reopen(reopens: Bool, +counts: Markers) -> Markers:
  match reopens:
    case True{}:
      Markers{+endifs, _} = counts
      Markers{endifs, endifs}
    case False{}:
      counts

def markers.add(marker: Conditional, opens: Bool, +counts: Markers) -> Markers:
  match marker:
    case MsoStart{}:
      markers.reopen(True{}, counts)
    case MsoEnd{}:
      Markers{endifs, reopened} = counts
      Markers{(endifs + 1 : U32), reopened}
    case OrdinaryMarkup{}:
      markers.reopen(opens, counts)

# The first `closer` in `s`, as the markers before it and the input from it
# on, or None. `here` says whether `s` starts with it.
def end_tag.find(s: String, here: Bool, counts: Markers, +closer: String, +opener: String)
  -> Maybe<&2, Found>:
  match s here:
    case at True{}:
      Some{Found{counts, at}}
    case SNil{} False{}:
      None{}
    case SCon{+c, +tail} False{}:
      end_tag.find(tail, end_tag.here(closer, tail),
        markers.add(marker.at(SCon{c, tail}), end_tag.here(opener, SCon{c, tail}), counts), closer,
        opener)

# What the search after a raw text end tag does at a place: stop with the
# number of blocks around the end tag that closed, or read on with the
# scanner in `scan`, `open` blocks opened since the end tag still open and
# `closed` blocks around it closed.
type EndStep is Data:
  Settled{closed: U32}
  ReadOn{scan: M.HtmlScan, open: U32, closed: U32}

# The search reads every tag as one that opens no raw text, as a tag in an
# Outlook-only block whose end tag does not follow it is read.
def after_end.resume(scan: M.HtmlScan) -> M.HtmlScan:
  match scan:
    case M.TagReady{_, _, _}:
      M.InText{M.Markup{}}
    case M.ReferenceReady{_, mode}:
      M.InText{mode}
    case other:
      other

def after_end.scanned(step: M.HtmlScan & M.HtmlOut) -> M.HtmlScan:
  (next, _) = step
  after_end.resume(next)

# An <![endif]> the scanner reads closes the innermost block opened since
# the end tag, or else one more block around the end tag.
def after_end.counted(+scan: M.HtmlScan, marker: Conditional, +open: U32, +closed: U32) -> EndStep:
  match marker:
    case MsoStart{}:
      ReadOn{scan, (open + 1 : U32), closed}
    case MsoEnd{}:
      Bool.pick(EndStep, U32.is_zero(open), ReadOn{scan, open, (closed + 1 : U32)},
        ReadOn{scan, (U32.max(open, 1) - 1 : U32), closed})
    case OrdinaryMarkup{}:
      ReadOn{scan, open, closed}

def after_end.read(stops: Bool, marker: Conditional, c: Char, rest: String, scan: M.HtmlScan,
  open: U32, closed: U32) -> EndStep:
  match stops:
    case True{}:
      Settled{closed}
    case False{}:
      after_end.counted(after_end.scanned(M.html_text.step(c, rest, True{}, scan,
        M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}})), marker, open, closed)

# The step at the start of `s`. A start tag of the element there, as
# written, ends the search.
def after_end.step(s: String, +scan: M.HtmlScan, open: U32, closed: U32, opener: String) -> EndStep:
  match s:
    case SNil{}:
      Settled{closed}
    case SCon{+c, +rest}:
      after_end.read(end_tag.here(opener, SCon{c, rest}), conditional(scan, c, rest), c, rest, scan,
        open, closed)

# How many of the blocks around an end tag close after it, if the end tag
# stays in them: the <![endif]> markers that `s`, read by the scanner as
# markup in those blocks from `step` on, holds beyond the blocks it opens,
# before any start tag of the element. Markers inside comments, tags and
# nested blocks close none of them. The start tag stops the search as
# written, in any state, so each stretch is read once: the next search for
# this end tag starts at a start tag no earlier.
def end_tag.closes(s: String, step: EndStep, +opener: String) -> U32:
  match s step:
    case _ Settled{closed}:
      closed
    case SNil{} ReadOn{_, _, closed}:
      closed
    case SCon{_, +tail} ReadOn{scan, open, closed}:
      end_tag.closes(tail, after_end.step(tail, scan, open, closed, opener), opener)

# An end tag stays in the `depth` blocks open at its start tag when no
# <![endif]> comes before it, or when no <![if ...]> marker or start tag of
# the element follows the first of them and all those blocks close after
# the end tag, as end_tag.closes counts.
def end_tag.stays(endifs: U32, reopened: U32, closes: U32, depth: U32) -> Bool:
  U32.is_zero(endifs) || (U32.is_zero(reopened) && Bool.not(U32.is_gt(depth, closes)))

def end_tag.marked(clear: Bool, +endifs: U32, +reopened: U32, +at: String, +closer: String,
  depth: U32, +searches: List<&2, EndSearch>) -> Bool & List<&2, EndSearch>:
  match clear:
    case True{}:
      (True{}, searches)
    case False{}:
      +opener = end_tag.opener(closer)
      +closes = end_tag.closes(at, after_end.step(at, M.InText{M.Markup{}}, 0, 0, opener), opener)
      (end_tag.stays(endifs, reopened, closes, depth),
        Ahead{closer, endifs, reopened, closes} <> searches)

def end_tag.judge(found: Maybe<&2, Found>, +closer: String, depth: U32,
  +searches: List<&2, EndSearch>) -> Bool & List<&2, EndSearch>:
  match found:
    case None{}:
      (False{}, Missing{closer} <> searches)
    case Some{place}:
      Found{counts, at} = place
      Markers{+endifs, reopened} = counts
      end_tag.marked(U32.is_zero(endifs), endifs, reopened, at, closer, depth, searches)

def end_search.entry(search: EndSearch, +end: String, depth: U32, later: Maybe<&2, Bool>)
  -> Maybe<&2, Bool>:
  match search:
    case Missing{closer}:
      Bool.pick(Maybe<&2, Bool>, String.eq(closer, end), Some{False{}}, later)
    case Ahead{closer, endifs, reopened, closes}:
      Bool.pick(Maybe<&2, Bool>, String.eq(closer, end),
        Some{end_tag.stays(endifs, reopened, closes, depth)}, later)

# Whether a kept search lets `end`'s tag read raw text, if one is kept.
def end_search.answer(+end: String, +depth: U32, searches: List<&2, EndSearch>) -> Maybe<&2, Bool>:
  match searches:
    case Nil{}:
      None{}
    case search <> rest:
      end_search.entry(search, end, depth, end_search.answer(end, depth, rest))

# An <![endif]> passed is the first one before the end tag, so it comes
# before the last <![if ...]> marker or start tag of the element there
# whenever one is left.
def end_search.pass.one(search: EndSearch, +s: String, +ends: U32, +rest: List<&2, EndSearch>)
  -> List<&2, EndSearch>:
  match search:
    case Missing{closer}:
      Missing{closer} <> rest
    case Ahead{+closer, +endifs, +reopened, closes}:
      Bool.pick(List<&2, EndSearch>, end_tag.here(closer, s), rest,
        Ahead{closer, (U32.max(endifs, ends) - ends : U32), (U32.max(reopened, ends) - ends : U32),
          closes} <> rest)

# At each '<' of the input an Ahead search is dropped once its end tag is
# reached, and counts down each <![endif]> marker before it.
def end_search.pass(+s: String, +ends: U32, searches: List<&2, EndSearch>) -> List<&2, EndSearch>:
  match searches:
    case Nil{}:
      []
    case search <> rest:
      end_search.pass.one(search, s, ends, end_search.pass(s, ends, rest))

def scope.pass(c: Char, rest: String, scope: Scope) -> Scope:
  match c:
    case '<':
      Scope{head, templates, cells, raw, bogus, depth, searches} = scope
      +s : String = SCon{'<', rest}
      Scope{head, templates, cells, raw, bogus, depth,
        end_search.pass(s, marker.ends(marker.at(s)), searches)}
    case _:
      scope

def block.answer(known: Maybe<&2, Bool>, +end: String, +rest: String, depth: U32,
  +searches: List<&2, EndSearch>) -> Bool & List<&2, EndSearch>:
  match known:
    case Some{reads}:
      (reads, searches)
    case None{}:
      end_tag.judge(
        end_tag.find(rest, end_tag.here(end, rest), Markers{0, 0}, end, end_tag.opener(end)),
        end, depth, searches)

def block.search(closer: Maybe<&2, String>, rest: String, +depth: U32,
  +searches: List<&2, EndSearch>) -> Bool & List<&2, EndSearch>:
  match closer:
    case None{}:
      (False{}, searches)
    case Some{+end}:
      block.answer(end_search.answer(end, depth, searches), end, rest, depth, searches)

# Whether a tag may open the raw text html_text.tag gives it, and the
# searches then kept. Inside `depth` Outlook-only blocks a start tag opens
# raw text only when its end tag follows and stays in the blocks, as
# end_tag.stays judges. An unclosed tag would read the block's <![endif]>
# and the rest of the message as raw text, and an end tag after the block
# belongs to later markup; a closed one keeps an <![endif]> written inside
# it as raw text. Up to the end tag the search reads text as written, as
# raw text is read: it does not follow script's escaped states, so a
# script whose only end tag is escaped is read as script, as it is outside
# a block. After the end tag it reads markup as the scanner does, with
# every tag opening no raw text, and passes nested blocks. An end tag with
# no start tag of its element between it and the block's <![endif]> before
# it reads as the element's own: an unclosed tag before such a stray end
# tag reads raw text to it when the blocks close after it, and a closed
# element holding an <![endif]>, followed in its block by another element
# of the same type, reads as ending at that <![endif]>.
def block.read(inside: Bool, depth: U32, closer: Maybe<&2, String>, rest: String,
  searches: List<&2, EndSearch>) -> Bool & List<&2, EndSearch>:
  match inside:
    case False{}:
      (True{}, searches)
    case True{}:
      block.search(closer, rest, depth, searches)

def raw_closer(tag: M.HtmlTag) -> Maybe<&2, String>:
  match tag:
    case M.Opens{M.InText{M.Raw{closer, _}}}:
      Some{closer}
    case M.Opens{M.LineStart{M.Raw{closer, _}}}:
      Some{closer}
    case M.Opens{M.InText{M.Script{_, _}}}:
      Some{"</script"}
    case _:
      None{}

# A start tag that ends the head opens the body: it is read as body markup,
# so its own frame, hiding and link count from the start. A tag inside an
# Outlook-only block that opens no raw text leaves the scanner reading
# markup.
def tag.read(reading: Bool & List<&2, EndSearch>, +close: Bool, +name: String, +source: String,
  +n: U32, +out: M.HtmlOut, +scope: Scope, details: Details, ids: Map<&2, U32>) -> Decision:
  (+reads_raw, known) = reading
  Scope{_, _, cells, raw, _, _, _} = scope
  +next = scope.tag(scope, close, name, reads_raw, known)
  +opens_body = Bool.not(close) && inert(scope) && Bool.not(inert(next))
  +blocked = inert(next) || (inert(scope) && Bool.not(opens_body))
  +updated = update_out(blocked, inert(next), close, name, source, out)
  +hide = hidden(Bool.pick(M.HtmlOut, opens_body, scope.inert(False{}, out), out)) || hidden(updated)
  tag = Bool.pick(M.HtmlTag, Html.html_text.simple_tag(name) || Bool.not(reads_raw), M.Other{},
    M.html_text.tag(name))
  tag.decision(tag.layout(Bool.not(hide), tag, close, name, cell_stack.top(cells), updated), next,
    update_details(blocked || hidden(updated), blocked, close, name, source, n, out, details, ids),
    Ledger.FlushAll{scoped.bucket(scope, tag.bucket(raw, name, hide))})

# `rest` is the input after the tag's '>'.
def tag.finish(+close: Bool, +name: String, +source: String, +n: U32, +out: M.HtmlOut,
  +scope: Scope, details: Details, ids: Map<&2, U32>, rest: String) -> Decision:
  Scope{_, _, _, _, _, +depth, searches} = scope
  tag.read(block.read(U32.is_gt(depth, 0), depth,
    Bool.pick(Maybe<&2, String>, close, None{}, raw_closer(M.html_text.tag(name))), rest, searches),
    close, name, source, n, out, scope, details, ids)

def source_bucket(hidden_text: Bool, +before: M.HtmlOut, +after: M.HtmlOut) -> Ledger.Bucket:
  Bool.pick(Ledger.Bucket, hidden_text || U32.is_ne(padding(before), padding(after)), Ledger.HiddenBytes{}, Ledger.TextBytes{})

def delayed(scan: M.HtmlScan) -> Bool:
  match scan:
    case M.TagOpen{_}:
      True{}
    case M.EndTagOpen{_}:
      True{}
    case M.InTag{_, _, _, _}:
      True{}
    case M.InRef{_, _}:
      True{}
    case M.Bang{}:
      True{}
    case M.BangDash{}:
      True{}
    case M.RawEnd{_, _, _, _}:
      True{}
    case M.LooseOpen{}:
      True{}
    case M.InText{M.Cdata{1}}:
      True{}
    case M.InText{M.Cdata{2}}:
      True{}
    case _:
      False{}

def cdata_overflow(before: M.HtmlScan, after: M.HtmlScan) -> Bool:
  match before after:
    case M.InText{M.Cdata{2}} M.InText{M.Cdata{2}}:
      True{}
    case _ _:
      False{}

def cdata_closed(before: M.HtmlScan, after: M.HtmlScan) -> Bool:
  match before after:
    case M.InText{M.Cdata{2}} M.InText{M.Cdata{_}}:
      False{}
    case M.InText{M.Cdata{2}} _:
      True{}
    case _ _:
      False{}

def bogus.kind(before: M.HtmlScan, prior: Ledger.Bucket) -> Ledger.Bucket:
  match before:
    case M.Bogus{_, _}:
      prior
    case _:
      Ledger.MarkupBytes{}

def bogus.scope.next(marker: Conditional, before: M.HtmlScan, head: Bool, templates: U32,
  cells: List<&2, Bool>, raw: Maybe<&2, Ledger.Bucket>, last: Ledger.Bucket, depth: U32,
  searches: List<&2, EndSearch>) -> Scope:
  match marker:
    case MsoStart{}:
      Scope{head, templates, cells, raw, Ledger.CommentBytes{}, (depth + 1 : U32), searches}
    case MsoEnd{}:
      Scope{head, templates, cells, raw, Ledger.CommentBytes{}, (U32.max(depth, 1) - 1 : U32),
        searches}
    case OrdinaryMarkup{}:
      Scope{head, templates, cells, raw, bogus.kind(before, last), depth, searches}

def bogus.scope(marker: Conditional, before: M.HtmlScan, scope: Scope) -> Scope:
  Scope{head, templates, cells, raw, last, depth, searches} = scope
  bogus.scope.next(marker, before, head, templates, cells, raw, last, depth, searches)

def bogus.decision(+scope: Scope, scan: M.HtmlScan, out: M.HtmlOut, details: Details) -> Decision:
  Scope{_, _, _, _, kind, _, _} = scope
  Decision{scan, scope.inert(inert(scope), out), scope, details,
    Ledger.FlushAll{scoped.bucket(scope, kind)}}

def text.bucket.base(before: M.HtmlScan, scope: Scope, text_bytes: Ledger.Bucket) -> Ledger.Bucket:
  match before:
    case M.InComment{_}:
      Ledger.CommentBytes{}
    case M.Bogus{_, _}:
      Scope{_, _, _, _, kind, _, _} = scope
      kind
    case M.Bang{}:
      Ledger.MarkupBytes{}
    case M.BangDash{}:
      Ledger.MarkupBytes{}
    case M.EndTagOpen{_}:
      Ledger.MarkupBytes{}
    case _:
      text_bytes

def text.bucket(+before: M.HtmlScan, after: M.HtmlScan, scope: Scope,
  text_bytes: Ledger.Bucket) -> Ledger.Bucket:
  Bool.pick(Ledger.Bucket, cdata_closed(before, after), Ledger.MarkupBytes{},
    text.bucket.base(before, scope, text_bytes))

def reopens(before: M.HtmlScan, after: M.HtmlScan) -> Bool:
  match before after:
    case _ M.TagOpen{_}:
      True{}
    case _ M.InRef{"", _}:
      True{}
    case _ M.RawEnd{_, _, "<", _}:
      True{}
    case _ _:
      False{}

def ordinary.step(hold: Bool, overflow: Bool, restart: Bool, bucket: Ledger.Bucket) -> Ledger.Step:
  match hold overflow restart:
    case False{} _ _:
      Ledger.FlushAll{bucket}
    case True{} True{} _:
      Ledger.FlushWidth{bucket}
    case True{} False{} True{}:
      Ledger.FlushPending{bucket}
    case True{} False{} False{}:
      Ledger.HoldAll{}

def ordinary.decision(+after: M.HtmlScan, +before: M.HtmlScan, +out: M.HtmlOut,
  +previous: M.HtmlOut, +scope: Scope, details: Details) -> Decision:
  bucket = scoped.bucket(scope, text.bucket(before, after, scope,
    source_bucket(hidden(previous), previous, out)))
  Decision{after, out, scope, details, ordinary.step(delayed(after), cdata_overflow(before, after),
    reopens(before, after), bucket)}

type StepKind is Data:
  TagStep{close: Bool, name: String, source: String}
  CommentStep{}
  BogusStep{}
  RefStep{name: String, mode: M.HtmlMode}
  OrdinaryStep{}

def scan_kind(scan: M.HtmlScan) -> StepKind:
  match scan:
    case M.TagReady{close, name, source}:
      TagStep{close, name, source}
    case M.InComment{_}:
      CommentStep{}
    case M.Bogus{_, _}:
      BogusStep{}
    case M.ReferenceReady{name, mode}:
      RefStep{name, mode}
    case _:
      OrdinaryStep{}

def step.non_tag(kind: StepKind, +after: M.HtmlScan, +out: M.HtmlOut, +before: M.HtmlScan,
  +old: M.HtmlOut, +scope: Scope, details: Details, c: Char, rest: String) -> Decision:
  match kind:
    case CommentStep{}:
      Decision{after, out, scope, details, Ledger.FlushAll{Ledger.CommentBytes{}}}
    case BogusStep{}:
      bogus.decision(bogus.scope(conditional(before, c, rest), before, scope), after, out, details)
    case RefStep{+name, +mode}:
      +resolved = M.html_text.ref.unknown(Entities.lookup(String.reverse(name)), mode, name, out)
      Decision{M.InText{mode}, resolved, scope, details,
        Ledger.FlushAll{scoped.bucket(scope, source_bucket(hidden(old), old, resolved))}}
    case _:
      ordinary.decision(after, before, out, old, scope, details)

def step.by_raw(raw: Maybe<&2, Ledger.Bucket>, kind: StepKind, +after: M.HtmlScan, +out: M.HtmlOut,
  +before: M.HtmlScan, +old: M.HtmlOut, +scope: Scope, details: Details, c: Char, rest: String)
  -> Decision:
  match raw:
    case Some{bucket}:
      Decision{after, out, scope, details, Ledger.FlushAll{scoped.bucket(scope, bucket)}}
    case None{}:
      step.non_tag(kind, after, out, before, old, scope, details, c, rest)

def step.routed(kind: StepKind, +after: M.HtmlScan, +raw: Maybe<&2, Ledger.Bucket>, +out: M.HtmlOut,
  +before: M.HtmlScan, +old: M.HtmlOut, +scope: Scope, n: U32, details: Details, c: Char,
  rest: String, ids: Map<&2, U32>) -> Decision:
  match kind:
    case TagStep{close, name, source}:
      tag.finish(close, name, source, n, out, scope, details, ids, rest)
    case other:
      step.by_raw(raw, other, after, out, before, old, scope, details, c, rest)

def step.route(next: M.HtmlScan & M.HtmlOut, before: M.HtmlScan, old: M.HtmlOut, +scope: Scope,
  n: U32, details: Details, c: Char, rest: String, ids: Map<&2, U32>) -> Decision:
  (+after, out) = next
  Scope{_, _, _, raw, _, _, _} = scope
  step.routed(scan_kind(after), after, raw, out, before, old, scope, n, details, c, rest, ids)

# Text other than whitespace in the head ends it, as a browser's parser
# ends it, so the body after it is read even without a <body> tag. Text
# inside an Outlook-only block is skipped and leaves the head open.
def head.text_closes(scan: M.HtmlScan, +c: Char, scope: Scope) -> Bool:
  match scan:
    case M.InText{M.Markup{}}:
      Scope{head, templates, _, _, _, depth, _} = scope
      head && U32.is_zero(templates) && U32.is_zero(depth) &&
        Bool.not(M.html_text.is_space(c) || Char.is_eq(c, '<'))
    case _:
      False{}

def head.close(closes: Bool, scope: Scope, out: M.HtmlOut) -> Scope & M.HtmlOut:
  match closes:
    case False{}:
      (scope, out)
    case True{}:
      Scope{_, templates, cells, raw, bogus, depth, searches} = scope
      +next : Scope = Scope{False{}, templates, cells, raw, bogus, depth, searches}
      (next, scope.inert(inert(next), out))

def step.open(+c: Char, +rest: String, +scan: M.HtmlScan, opened: Scope & M.HtmlOut, n: U32,
  details: Details, ids: Map<&2, U32>) -> Decision:
  (scope, +out) = opened
  step.route(M.html_text.step(c, rest, True{}, scan, out), scan, out, scope, n, details, c, rest, ids)

def step(+c: Char, +rest: String, +width: U32, state: State, ids: Map<&2, U32>) -> State:
  State{+scan, out, +scope, +pending, ledger, details} = state
  decision.apply(step.open(c, rest, scan,
    head.close(head.text_closes(scan, c, scope), scope.pass(c, rest, scope), out),
    (pending + width : U32), details, ids), ledger, pending, width)

def crlf.account(+scan: M.HtmlScan, +out: M.HtmlOut, +scope: Scope) -> Ledger.Step:
  Scope{_, _, _, +raw, _, _, _} = scope
  hold = delayed(scan) && Bool.not(Maybe.is_some(&2, Ledger.Bucket, raw))
  kind = scoped.bucket(scope, Maybe.default(&2, Ledger.Bucket, raw, text.bucket(scan, scan, scope,
    Bool.pick(Ledger.Bucket, hidden(out), Ledger.HiddenBytes{}, Ledger.TextBytes{}))))
  Bool.pick(Ledger.Step, hold, Ledger.HoldAll{}, Ledger.FlushWidth{kind})

def crlf_step(state: State, width: U32) -> State:
  State{+scan, +out, +scope, pending, ledger, details} = state
  decision.apply(Decision{scan, out, scope, details, crlf.account(scan, out, scope)}, ledger, pending,
    width)

type CharKind is Data:
  CarriageReturn{}
  CrlfFeed{}
  OtherChar{}

# A carriage return reads as a line feed, and the line feed of a CRLF pair
# counts only its byte.
def char_kind(c: Char, cr: Bool) -> CharKind:
  match c cr:
    case '\r' _:
      CarriageReturn{}
    case '\n' True{}:
      CrlfFeed{}
    case _ _:
      OtherChar{}

def go.apply(kind: CharKind, c: Char, rest: String, width: U32, state: State, ids: Map<&2, U32>)
  -> State:
  match kind:
    case CarriageReturn{}:
      step('\n', rest, width, state, ids)
    case CrlfFeed{}:
      crlf_step(state, width)
    case OtherChar{}:
      step(c, rest, width, state, ids)

# Every kind of character is charged its own UTF-8 width.
def go(s: String, cr: Bool, state: State, +ids: Map<&2, U32>) -> State:
  match s:
    case SNil{}:
      state
    case SCon{+c, +tail}:
      go(tail, Char.is_eq(c, '\r'),
        go.apply(char_kind(c, cr), c, tail, C.utf8_width(C.u(c)), state, ids), ids)

type View is Data:
  View{text: String, ledger: Ledger.Ledger, links: List<&2, Row>, omitted: U32, images: ImageCounts}

def finish.bucket(scan: M.HtmlScan, +fallback: Ledger.Bucket) -> Ledger.Bucket:
  match scan:
    case M.InTag{_, _, _, _}:
      Ledger.MarkupBytes{}
    case M.Bang{}:
      Ledger.MarkupBytes{}
    case M.BangDash{}:
      Ledger.MarkupBytes{}
    case _:
      fallback

def finish.view(closed: M.HtmlOut, ledger: Ledger.Ledger, details: Details) -> View:
  Details{_, links, _, omitted, images} = details
  View{M.html_text.written(closed), ledger, List.reverse(&2, Row, links), omitted, images}

def finish(state: State) -> View:
  State{+scan, +out, scope, pending, ledger, details} = state
  +closed = M.html_text.close(scan, out)
  finish.view(closed,
    Ledger.charge(scoped.bucket(scope,
      finish.bucket(scan, source_bucket(hidden(out), out, closed))), pending, ledger),
    close_anchor(details, closed))

def start() -> State:
  State{M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}},
    Scope{False{}, 0, [], None{}, Ledger.MarkupBytes{}, 0, []}, 0, Ledger.initial(),
    Details{None{}, [], 0, 0, image_counts()}}

def has_markup(html: String) -> Bool:
  match html:
    case SNil{}:
      False{}
    case SCon{'<', _}:
      True{}
    case SCon{'&', _}:
      True{}
    case SCon{_, tail}:
      has_markup(tail)

# `kept` holds the output so far in reverse.
def plain.text.push(space: Bool, c: Char, gap: Bool, kept: String) -> String:
  match space gap:
    case True{} _:
      kept
    case False{} True{}:
      SCon{c, SCon{' ', kept}}
    case False{} False{}:
      SCon{c, kept}

def plain.text.unwind(kept: String, out: String) -> String:
  match kept:
    case SNil{}:
      out
    case SCon{c, tail}:
      plain.text.unwind(tail, SCon{c, out})

# Markup-free text keeps every character that is not whitespace. Each run of
# whitespace between two of them becomes one space, and whitespace before
# the first or after the last goes. `gap` says whitespace came since the
# last kept character, and `started` that one was kept. The loop is a tail
# call over the input, so a body of many megabytes holds no pending call
# per character.
def plain.text(s: String, gap: Bool, +started: Bool, kept: String) -> String:
  match s:
    case SNil{}:
      plain.text.unwind(kept, "")
    case SCon{+c, tail}:
      +space = Char.is_space(c)
      plain.text(tail, space, started || Bool.not(space), plain.text.push(space, c, gap && started, kept))

def empty_out() -> M.HtmlOut:
  M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}}

def plain(+html: String) -> View:
  View{plain.text(html, False{}, False{}, ""),
    Ledger.charge(Ledger.TextBytes{}, C.utf8_len(html), Ledger.initial()), [], 0, image_counts()}

def view_text(view: View) -> String:
  View{text, _, _, _, _} = view
  text

def view_ledger(view: View) -> Ledger.Ledger:
  View{_, ledger, _, _, _} = view
  ledger

def state_accounting(state: State) -> Ledger.Ledger & U32:
  State{_, _, _, pending, ledger, _} = state
  (ledger, pending)

def render.if(markup: Bool, html: String, ids: Map<&2, U32>) -> View:
  match markup:
    case False{}:
      plain(html)
    case True{}:
      finish(go(html, False{}, start(), ids))

def render(+html: String, ids: Map<&2, U32>) -> View:
  render.if(has_markup(html), html, ids)
