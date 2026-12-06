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
# only shrinks. Ahead: its next occurrence, with `endifs` <![endif]>
# markers still before it, `reopened` of them before the last <![if ...]>
# marker or start tag of the same element there, and `closes` blocks
# around it the search after it saw close. `whole` says whether that
# search read to the end of the input: it stops once the blocks it was
# asked about have closed.
type EndSearch is Data:
  Missing{closer: String}
  Ahead{closer: String, endifs: U32, reopened: U32, closes: U32, whole: Bool}

# `cells` holds, for each open table, innermost first, whether its current
# row already has a cell. `budget` is one more than the characters the
# searches after raw text end tags, and past a script's escaped end tag,
# may still be charged for in the message, starting one above its length
# in UTF-8 bytes. Such a search is charged for each character it reads,
# except those a search for a nested end tag was already charged for,
# which it reads again. A search for a nested end tag is charged for every
# character it reads. It is 0 once a search failed closed, and the rest
# of the message then stays in its Outlook-only block, where no tag
# searches again.
type Scope is Data:
  Scope{head: Bool, templates: U32, cells: List<&2, Bool>, raw: Maybe<&2, Ledger.Bucket>,
    bogus: Ledger.Bucket, conditionals: U32, searches: List<&2, EndSearch>, budget: U32}

def inert(scope: Scope) -> Bool:
  Scope{head, templates, _, _, _, mso, _, _} = scope
  head || U32.is_gt(templates, 0) || U32.is_gt(mso, 0)

def scoped.bucket(scope: Scope, bucket: Ledger.Bucket) -> Ledger.Bucket:
  Scope{_, _, _, _, _, depth, _, _} = scope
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
  searches: List<&2, EndSearch>, budget: U32) -> Scope:
  Scope{+head, +templates, +cells, _, +bogus, +depth, _, _} = scope
  +outside = U32.is_zero(depth)
  +template = outside && String.eq(name, "template")
  +next_head = Bool.pick(Bool, outside && U32.is_zero(templates) && String.eq(name, "head"),
    Bool.not(close),
    head && (U32.is_gt(templates, 0) || Bool.not(outside) || stays_in_head(close, name)))
  +next_templates = Bool.pick(U32, template, Bool.pick(U32, close, (U32.max(templates, 1) - 1 : U32),
    (templates + 1 : U32)), templates)
  +skipped = inert(Scope{next_head, next_templates, [], None{}, bogus, depth, [], 1})
  Scope{next_head, next_templates,
    Bool.pick(List<&2, Bool>, skipped, cells, cell_stack.tag(close, name, cells)),
    Bool.pick(Maybe<&2, Ledger.Bucket>, close || Bool.not(reads_raw), None{}, dropping(name)), bogus,
    depth, searches, budget}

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

# Where a search for an end tag stopped: where it cannot tell where the
# element ends, at a script's first end tag written that its escapes hide
# with no <![endif]> before it, at the end of the input without the end
# tag, or at it, with the markers before it and the input from it on. Each
# character read costs `cost` of `budget`, which never drops below 1.
type Seek is Data:
  Untold{}
  Escaped{}
  Absent{budget: U32}
  Present{counts: Markers, at: String, budget: U32}

# How the tokenizer reads the text up to the end tag `closer`: script from
# plain script data through its escapes; other raw text has none.
def end_tag.mode(+closer: String) -> M.HtmlMode:
  Bool.pick(M.HtmlMode, String.eq(closer, "</script"), M.Script{M.ScriptData{}, ""},
    M.Raw{closer, M.Drop{}})

# A search stops at the '<' of an end tag, before the tokenizer could
# complete it, so script never ends at a character the search reads. The
# search for the first end tag written stops at it; one through script's
# escapes passes those written in its double escape and stops at the one
# the tokenizer completes.
def end_tag.escaped(step: M.HtmlScan & M.HtmlOut) -> M.HtmlMode:
  match step:
    case (M.InText{mode}, _):
      mode
    case _:
      M.Markup{}

# Where script's escapes stand after `c`, as html_text.script moves them.
def end_tag.escape(mode: M.HtmlMode, c: Char, rest: String) -> M.HtmlMode:
  match mode:
    case M.Script{at, seen}:
      end_tag.escaped(M.html_text.script(c, rest, at, seen,
        M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}}))
    case other:
      other

# In script's double escape, which "<!--" then "<script" open, an end tag
# written only returns script to its escape, as the tokenizer reads it.
# When no <![endif]> comes before the first such end tag, the tag's reading
# turns on where the tokenizer ends the script, if anywhere; otherwise the
# search after the end tag would start inside the script, so it cannot
# tell where the blocks close.
def end_tag.found(mode: M.HtmlMode, counts: Markers, at: String, budget: U32) -> Seek:
  match mode:
    case M.Script{M.DoubleEscaped{}, _}:
      Markers{endifs, _} = counts
      Bool.pick(Seek, U32.is_zero(endifs), Escaped{}, Untold{})
    case _:
      Present{counts, at, budget}

# Whether a search stops at an end tag written: one `through` script's
# escapes stops only where the tokenizer ends the script.
def end_tag.stops(through: Bool, mode: M.HtmlMode, here: Bool) -> Bool:
  match mode:
    case M.Script{M.DoubleEscaped{}, _}:
      here && Bool.not(through)
    case _:
      here

# The first `closer` in `s`, read as `mode` says, or with `through`, the
# first the tokenizer completes. `here` says whether the search stops where
# `s` starts, and `spends` whether `budget` covers one more character.
def end_tag.seek(s: String, here: Bool, spends: Bool, mode: M.HtmlMode, counts: Markers,
  budget: U32, +cost: U32, +closer: String, +opener: String, +through: Bool) -> Seek:
  match s here spends:
    case at True{} _:
      end_tag.found(mode, counts, at, budget)
    case SNil{} False{} _:
      Absent{budget}
    case SCon{_, _} False{} False{}:
      Untold{}
    case SCon{+c, +tail} False{} True{}:
      +left = (budget - cost : U32)
      +next = end_tag.escape(mode, c, tail)
      end_tag.seek(tail, end_tag.stops(through, next, end_tag.here(closer, tail)),
        U32.is_gt(left, cost), next,
        markers.add(marker.at(SCon{c, tail}), end_tag.here(opener, SCon{c, tail}), counts), left,
        cost, closer, opener, through)

# The search from a script's start tag through its escapes, for the end tag
# the tokenizer completes, charged for each character it reads.
def end_tag.past(+rest: String, +closer: String, +budget: U32) -> Seek:
  end_tag.seek(rest, end_tag.here(closer, rest), U32.is_gt(budget, 1), end_tag.mode(closer),
    Markers{0, 0}, budget, 1, closer, end_tag.opener(closer), True{})

# What the kept searches say about a start tag in `depth` blocks: nothing,
# whether the tag reads raw text, or that it could read either way.
type Kept is Data:
  Unkept{}
  Judged{reads: Bool}
  Unclear{}

# A start tag in `depth` blocks reads raw text when no <![endif]> comes
# before its end tag, or when all those blocks close after the end tag, as
# after_end.go counts, and no <![if ...]> marker or start tag of the
# element follows the first such <![endif]>. It reads markup when the
# blocks do not all close after the end tag, as a search that read to the
# end of the input saw. Otherwise either reading fits, or the search
# stopped before it could tell.
def end_search.kept(endifs: U32, reopened: U32, closes: U32, whole: Bool, depth: U32) -> Kept:
  +closed = Bool.not(U32.is_gt(depth, closes))
  +raw = U32.is_zero(endifs) || (closed && U32.is_zero(reopened))
  Bool.pick(Kept, raw || (Bool.not(closed) && whole), Judged{raw}, Unclear{})

def end_search.entry(search: EndSearch, +end: String, depth: U32, later: Kept) -> Kept:
  match search:
    case Missing{closer}:
      Bool.pick(Kept, String.eq(closer, end), Judged{False{}}, later)
    case Ahead{closer, endifs, reopened, closes, whole}:
      Bool.pick(Kept, String.eq(closer, end),
        end_search.kept(endifs, reopened, closes, whole, depth), later)

# What a kept search says about `end`'s tag.
def end_search.answer(+end: String, +depth: U32, searches: List<&2, EndSearch>) -> Kept:
  match searches:
    case Nil{}:
      Unkept{}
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
    case Ahead{+closer, +endifs, +reopened, closes, whole}:
      Bool.pick(List<&2, EndSearch>, end_tag.here(closer, s), rest,
        Ahead{closer, (U32.max(endifs, ends) - ends : U32), (U32.max(reopened, ends) - ends : U32),
          closes, whole} <> rest)

# At each '<' of the input an Ahead search is dropped once its end tag is
# reached, and counts down each <![endif]> marker before it.
def end_search.pass(+s: String, +ends: U32, searches: List<&2, EndSearch>) -> List<&2, EndSearch>:
  match searches:
    case Nil{}:
      []
    case search <> rest:
      end_search.pass.one(search, s, ends, end_search.pass(s, ends, rest))

def searches.pass(c: Char, rest: String, searches: List<&2, EndSearch>) -> List<&2, EndSearch>:
  match c:
    case '<':
      +s : String = SCon{'<', rest}
      end_search.pass(s, marker.ends(marker.at(s)), searches)
    case _:
      searches

def scope.pass(c: Char, rest: String, scope: Scope) -> Scope:
  Scope{head, templates, cells, raw, bogus, depth, searches, budget} = scope
  Scope{head, templates, cells, raw, bogus, depth, searches.pass(c, rest, searches), budget}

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

# What the search after a raw text end tag does at a place: stop with the
# blocks around the end tag that closed, whether it read to the end of the
# input, and the budget left; fail closed; or read on with the scanner in
# `scan`, `open` blocks opened since the end tag still open, `closed`
# blocks around it closed, `paid` characters ahead already paid for, and
# `kept` searches for the end tags of the raw text elements it met.
type EndStep is Data:
  Settled{closed: U32, whole: Bool, budget: U32}
  Failed{}
  ReadOn{scan: M.HtmlScan, open: U32, closed: U32, budget: U32, paid: U32,
    kept: List<&2, EndSearch>}

# How the search reads on after a character: with the scanner in `scan`,
# or not at all.
type Resumed is Data:
  Read{scan: M.HtmlScan, budget: U32, paid: U32, kept: List<&2, EndSearch>}
  Undecided{}

def after_end.scanned(step: M.HtmlScan & M.HtmlOut) -> M.HtmlScan:
  (next, _) = step
  next

def after_end.opens(tag: M.HtmlTag) -> M.HtmlScan:
  match tag:
    case M.Opens{scan}:
      scan
    case _:
      M.InText{M.Markup{}}

# The scanner after a start tag of raw text in a block, as tag.read leaves
# it.
def after_end.opened(reads: Bool, name: String) -> M.HtmlScan:
  Bool.pick(M.HtmlScan, reads, after_end.opens(M.html_text.tag(name)), M.InText{M.Markup{}})

def after_end.judged(known: Kept, name: String, budget: U32, paid: U32,
  kept: List<&2, EndSearch>) -> Resumed:
  match known:
    case Judged{reads}:
      Read{after_end.opened(reads, name), budget, paid, kept}
    case _:
      Undecided{}

# A search for a nested end tag is charged for each character it reads,
# even those an earlier search paid for: a tag whose search keeps nothing
# would otherwise let each later tag search the same characters again for
# free. The search after the end tag reads again, for free, the characters
# any such search paid for.
def after_end.paid(paid: U32, before: U32, budget: U32) -> U32:
  U32.max(paid, (before - budget : U32))

# A script whose first end tag written is escaped, with no <![endif]>
# before it, reads as after_end.found reads a tag at the end tag the
# tokenizer completes: raw text when no <![endif]> comes before that end
# tag, and markup when nothing ends the script. Any other script would need
# a search of its own, and is left undecided.
def after_end.through(seek: Seek, name: String, kept: List<&2, EndSearch>, before: U32,
  paid: U32) -> Resumed:
  match seek:
    case Present{counts, _, +budget}:
      Markers{endifs, _} = counts
      Bool.pick(Resumed, U32.is_zero(endifs),
        Read{after_end.opened(True{}, name), budget, after_end.paid(paid, before, budget), kept},
        Undecided{})
    case Absent{+budget}:
      Read{M.InText{M.Markup{}}, budget, after_end.paid(paid, before, budget), kept}
    case _:
      Undecided{}

# The search cannot tell how many blocks will be open at a start tag it
# meets, nor whether they close after the tag's end tag, so the tag reads
# raw text only when no <![endif]> comes before its end tag, and markup
# when its end tag is missing. Any other tag would need a search of its
# own, and is left undecided.
def after_end.found(seek: Seek, rest: String, end: String, name: String,
  kept: List<&2, EndSearch>, +before: U32, +paid: U32) -> Resumed:
  match seek:
    case Untold{}:
      Undecided{}
    case Escaped{}:
      after_end.through(end_tag.past(rest, end, before), name, kept, before, paid)
    case Absent{+budget}:
      Read{M.InText{M.Markup{}}, budget, after_end.paid(paid, before, budget),
        Missing{end} <> kept}
    case Present{counts, _, +budget}:
      Markers{endifs, _} = counts
      Bool.pick(Resumed, U32.is_zero(endifs),
        Read{after_end.opened(True{}, name), budget, after_end.paid(paid, before, budget), kept},
        Undecided{})

def after_end.nested(known: Kept, +end: String, name: String, +rest: String, +budget: U32,
  +paid: U32, kept: List<&2, EndSearch>) -> Resumed:
  match known:
    case Unkept{}:
      after_end.found(end_tag.seek(rest, end_tag.here(end, rest), U32.is_gt(budget, 1),
        end_tag.mode(end), Markers{0, 0}, budget, 1, end, end_tag.opener(end), False{}), rest, end,
        name, kept, budget, paid)
    case other:
      after_end.judged(other, name, budget, paid, kept)

# A start tag of raw text reads as tag.read reads it in a block; any other
# tag leaves the scanner reading markup.
def after_end.tag(closer: Maybe<&2, String>, name: String, rest: String, budget: U32, paid: U32,
  +kept: List<&2, EndSearch>) -> Resumed:
  match closer:
    case None{}:
      Read{M.InText{M.Markup{}}, budget, paid, kept}
    case Some{+end}:
      after_end.nested(end_search.answer(end, 1, kept), end, name, rest, budget, paid, kept)

def after_end.resume(next: M.HtmlScan, rest: String, budget: U32, paid: U32,
  kept: List<&2, EndSearch>) -> Resumed:
  match next:
    case M.TagReady{close, +name, _}:
      after_end.tag(Bool.pick(Maybe<&2, String>, close, None{}, raw_closer(M.html_text.tag(name))),
        name, rest, budget, paid, kept)
    case M.ReferenceReady{_, mode}:
      Read{M.InText{mode}, budget, paid, kept}
    case other:
      Read{other, budget, paid, kept}

def after_end.closes(outer: Bool, scan: M.HtmlScan, open: U32, +closed: U32, depth: U32,
  +budget: U32, paid: U32, kept: List<&2, EndSearch>) -> EndStep:
  match outer:
    case False{}:
      ReadOn{scan, (open - 1 : U32), closed, budget, paid, kept}
    case True{}:
      Bool.pick(EndStep, U32.is_gt(depth, (closed + 1 : U32)),
        ReadOn{scan, 0, (closed + 1 : U32), budget, paid, kept},
        Settled{(closed + 1 : U32), False{}, budget})

# An <![endif]> the scanner reads closes the innermost block opened since
# the end tag, or else one more block around it; the search stops once the
# `depth` blocks asked about have closed.
def after_end.counted(read: Resumed, marker: Conditional, +open: U32, closed: U32, depth: U32)
  -> EndStep:
  match read:
    case Undecided{}:
      Failed{}
    case Read{scan, budget, paid, kept}:
      match marker:
        case MsoStart{}:
          ReadOn{scan, (open + 1 : U32), closed, budget, paid, kept}
        case MsoEnd{}:
          after_end.closes(U32.is_zero(open), scan, open, closed, depth, budget, paid, kept)
        case OrdinaryMarkup{}:
          ReadOn{scan, open, closed, budget, paid, kept}

# Each character the search reads costs 1 of its budget, unless it is
# already paid for.
def after_end.read(spends: Bool, marker: Conditional, +c: Char, +rest: String, scan: M.HtmlScan,
  open: U32, closed: U32, budget: U32, +paid: U32, kept: List<&2, EndSearch>, depth: U32)
  -> EndStep:
  match spends:
    case False{}:
      Failed{}
    case True{}:
      after_end.counted(after_end.resume(after_end.scanned(M.html_text.step(c, rest, True{}, scan,
        M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}})), rest,
        (budget - Bool.pick(U32, U32.is_zero(paid), 1, 0) : U32), (U32.max(paid, 1) - 1 : U32),
        searches.pass(c, rest, kept)), marker, open, closed, depth)

def after_end.step(s: String, +scan: M.HtmlScan, open: U32, closed: U32, +budget: U32,
  +paid: U32, kept: List<&2, EndSearch>, depth: U32) -> EndStep:
  match s:
    case SNil{}:
      Settled{closed, True{}, budget}
    case SCon{+c, +rest}:
      after_end.read(U32.is_gt(paid, 0) || U32.is_gt(budget, 1), conditional(scan, c, rest), c,
        rest, scan, open, closed, budget, paid, kept, depth)

# How many of the `depth` blocks around a raw text end tag close after it,
# if the end tag stays in them: the <![endif]> markers the scanner reads in
# `s`, from `step` on, beyond the blocks it opens there. The search reads
# `s` as the converter reads it in those blocks: comments, tag attributes
# and the raw text of an element whose end tag follows with no <![endif]>
# before it hold no markers, and a start tag of raw text whose end tag is
# missing reads as markup. Any other start tag of raw text would need a
# search of its own, and a search that has spent the budget cannot tell,
# so either fails the search closed.
def after_end.go(s: String, step: EndStep, +depth: U32) -> EndStep:
  match s step:
    case SCon{_, +tail} ReadOn{scan, open, closed, budget, paid, kept}:
      after_end.go(tail, after_end.step(tail, scan, open, closed, budget, paid, kept, depth),
        depth)
    case SNil{} ReadOn{_, _, closed, budget, _, _}:
      Settled{closed, True{}, budget}
    case _ done:
      done

# A tag's reading: whether it opens the raw text html_text.tag gives it,
# the searches then kept, and the search budget left, 0 once a search
# failed closed.
type Reading is Data:
  Reading{reads: Bool, searches: List<&2, EndSearch>, budget: U32}

# A tag reads as the kept search judges it. One that could read either way
# fails the search closed.
def end_tag.read(known: Kept, searches: List<&2, EndSearch>, budget: U32) -> Reading:
  match known:
    case Judged{reads}:
      Reading{reads, searches, budget}
    case _:
      Reading{False{}, searches, 0}

def end_tag.searched(step: EndStep, +endifs: U32, +reopened: U32, closer: String, depth: U32,
  keep: Bool, +searches: List<&2, EndSearch>) -> Reading:
  match step:
    case Settled{+closes, +whole, budget}:
      end_tag.read(end_search.kept(endifs, reopened, closes, whole, depth),
        Bool.pick(List<&2, EndSearch>, keep, Ahead{closer, endifs, reopened, closes, whole} <> searches,
          searches), budget)
    case _:
      end_tag.read(Unclear{}, searches, 0)

# A tag whose end tag follows an <![endif]> reads as the search after the
# end tag lets end_search.kept judge it.
def end_tag.marked(clear: Bool, endifs: U32, reopened: U32, +at: String, closer: String,
  +depth: U32, keep: Bool, searches: List<&2, EndSearch>, budget: U32) -> Reading:
  match clear:
    case True{}:
      Reading{True{}, searches, budget}
    case False{}:
      end_tag.searched(after_end.go(at,
        after_end.step(at, M.InText{M.Markup{}}, 0, 0, budget, 0, [], depth), depth), endifs,
        reopened, closer, depth, keep, searches)

# A script whose first end tag written is escaped, with no <![endif]>
# before it, reads as end_tag.marked reads a tag at the end tag the
# tokenizer completes, and as markup when nothing ends it before the end of
# the input, as an unclosed tag does. The script's later tags before that
# end tag may sit in its escapes, where their own first end tag reads
# otherwise, so no search is kept for them. A search the budget cannot pay
# for fails closed.
def end_tag.through(seek: Seek, closer: String, depth: U32, searches: List<&2, EndSearch>)
  -> Reading:
  match seek:
    case Present{counts, at, budget}:
      Markers{+endifs, reopened} = counts
      end_tag.marked(U32.is_zero(endifs), endifs, reopened, at, closer, depth, False{}, searches,
        budget)
    case Absent{budget}:
      Reading{False{}, searches, budget}
    case _:
      end_tag.read(Unclear{}, searches, 0)

def end_tag.judge(seek: Seek, rest: String, +closer: String, depth: U32,
  searches: List<&2, EndSearch>, budget: U32) -> Reading:
  match seek:
    case Present{counts, at, _}:
      Markers{+endifs, reopened} = counts
      end_tag.marked(U32.is_zero(endifs), endifs, reopened, at, closer, depth, True{}, searches,
        budget)
    case Escaped{}:
      end_tag.through(end_tag.past(rest, closer, budget), closer, depth, searches)
    case Absent{_}:
      Reading{False{}, Missing{closer} <> searches, budget}
    case Untold{}:
      end_tag.read(Unclear{}, searches, 0)

# The search for the first end tag written spends no budget: it reads up to
# that end tag, and the search kept serves every later tag of the element
# before it. When script's escapes hide that end tag, the search on to the
# end tag the tokenizer completes, and the search after it, are charged to
# the budget instead, as end_tag.through keeps nothing for later tags.
def block.answer(known: Kept, +end: String, +rest: String, depth: U32,
  searches: List<&2, EndSearch>, budget: U32) -> Reading:
  match known:
    case Unkept{}:
      end_tag.judge(end_tag.seek(rest, end_tag.here(end, rest), True{}, end_tag.mode(end),
        Markers{0, 0}, 1, 0, end, end_tag.opener(end), False{}), rest, end, depth, searches,
        budget)
    case other:
      end_tag.read(other, searches, budget)

def block.search(closer: Maybe<&2, String>, rest: String, +depth: U32,
  +searches: List<&2, EndSearch>, budget: U32) -> Reading:
  match closer:
    case None{}:
      Reading{False{}, searches, budget}
    case Some{+end}:
      block.answer(end_search.answer(end, depth, searches), end, rest, depth, searches, budget)

# Whether a tag may open the raw text html_text.tag gives it. Inside
# `depth` Outlook-only blocks a start tag opens raw text only when its end
# tag follows and stays in the blocks, as end_search.kept judges. An unclosed
# tag would read the block's <![endif]> and the rest of the message as raw
# text, and an end tag after the block belongs to later markup; a closed
# one keeps an <![endif]> written inside it as raw text. Up to the first
# end tag written the search reads text as raw text is read, following
# script's escapes, as end_tag.found says, and through them as
# end_tag.through says. After the end tag it reads as
# after_end.go says. An end tag with no start tag of its element between
# it and the block's <![endif]> before it reads as the element's own: an
# unclosed tag before such a stray end tag reads raw text to it when the
# blocks close after it. When such a start tag or an <![if ...]> marker
# comes between and the blocks close after the end tag, either could own
# it, so the search fails closed.
# Once a search fails closed, the rest of the message stays in its block,
# where nothing shows whichever way a tag reads, so a tag there reads
# markup without a search.
def block.read(inside: Bool, failed: Bool, depth: U32, closer: Maybe<&2, String>, rest: String,
  searches: List<&2, EndSearch>, budget: U32) -> Reading:
  match inside failed:
    case False{} _:
      Reading{True{}, searches, budget}
    case True{} True{}:
      Reading{False{}, searches, budget}
    case True{} False{}:
      block.search(closer, rest, depth, searches, budget)

# A start tag that ends the head opens the body: it is read as body markup,
# so its own frame, hiding and link count from the start. A tag inside an
# Outlook-only block that opens no raw text leaves the scanner reading
# markup.
def tag.read(reading: Reading, +close: Bool, +name: String, +source: String,
  +n: U32, +out: M.HtmlOut, +scope: Scope, details: Details, ids: Map<&2, U32>) -> Decision:
  Reading{+reads_raw, known, budget} = reading
  Scope{_, _, cells, raw, _, _, _, _} = scope
  +next = scope.tag(scope, close, name, reads_raw, known, budget)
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
  Scope{_, _, _, _, _, +depth, searches, +budget} = scope
  tag.read(block.read(U32.is_gt(depth, 0), U32.is_zero(budget), depth,
    Bool.pick(Maybe<&2, String>, close, None{}, raw_closer(M.html_text.tag(name))), rest, searches,
    budget), close, name, source, n, out, scope, details, ids)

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

# Once a search failed closed, an <![endif]> closes no block.
def bogus.scope.next(marker: Conditional, before: M.HtmlScan, head: Bool, templates: U32,
  cells: List<&2, Bool>, raw: Maybe<&2, Ledger.Bucket>, last: Ledger.Bucket, depth: U32,
  searches: List<&2, EndSearch>, +budget: U32) -> Scope:
  match marker:
    case MsoStart{}:
      Scope{head, templates, cells, raw, Ledger.CommentBytes{}, (depth + 1 : U32), searches, budget}
    case MsoEnd{}:
      Scope{head, templates, cells, raw, Ledger.CommentBytes{},
        (U32.max(depth, 1) - Bool.pick(U32, U32.is_zero(budget), 0, 1) : U32), searches, budget}
    case OrdinaryMarkup{}:
      Scope{head, templates, cells, raw, bogus.kind(before, last), depth, searches, budget}

def bogus.scope(marker: Conditional, before: M.HtmlScan, scope: Scope) -> Scope:
  Scope{head, templates, cells, raw, last, depth, searches, budget} = scope
  bogus.scope.next(marker, before, head, templates, cells, raw, last, depth, searches, budget)

def bogus.decision(+scope: Scope, scan: M.HtmlScan, out: M.HtmlOut, details: Details) -> Decision:
  Scope{_, _, _, _, kind, _, _, _} = scope
  Decision{scan, scope.inert(inert(scope), out), scope, details,
    Ledger.FlushAll{scoped.bucket(scope, kind)}}

def text.bucket.base(before: M.HtmlScan, scope: Scope, text_bytes: Ledger.Bucket) -> Ledger.Bucket:
  match before:
    case M.InComment{_}:
      Ledger.CommentBytes{}
    case M.Bogus{_, _}:
      Scope{_, _, _, _, kind, _, _, _} = scope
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
  Scope{_, _, _, raw, _, _, _, _} = scope
  step.routed(scan_kind(after), after, raw, out, before, old, scope, n, details, c, rest, ids)

# Text other than whitespace in the head ends it, as a browser's parser
# ends it, so the body after it is read even without a <body> tag. Text
# inside an Outlook-only block is skipped and leaves the head open.
def head.text_closes(scan: M.HtmlScan, +c: Char, scope: Scope) -> Bool:
  match scan:
    case M.InText{M.Markup{}}:
      Scope{head, templates, _, _, _, depth, _, _} = scope
      head && U32.is_zero(templates) && U32.is_zero(depth) &&
        Bool.not(M.html_text.is_space(c) || Char.is_eq(c, '<'))
    case _:
      False{}

def head.close(closes: Bool, scope: Scope, out: M.HtmlOut) -> Scope & M.HtmlOut:
  match closes:
    case False{}:
      (scope, out)
    case True{}:
      Scope{_, templates, cells, raw, bogus, depth, searches, budget} = scope
      +next : Scope = Scope{False{}, templates, cells, raw, bogus, depth, searches, budget}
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
  Scope{_, _, _, +raw, _, _, _, _} = scope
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

def start(budget: U32) -> State:
  State{M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}},
    Scope{False{}, 0, [], None{}, Ledger.MarkupBytes{}, 0, [], budget}, 0, Ledger.initial(),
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

# The searches after raw text end tags may be charged for as many
# characters as the input has bytes.
def budget.of(html: String) -> U32:
  (C.utf8_len(html) + 1 : U32)

def render.if(markup: Bool, +html: String, ids: Map<&2, U32>) -> View:
  match markup:
    case False{}:
      plain(html)
    case True{}:
      finish(go(html, False{}, start(budget.of(html)), ids))

def render(+html: String, ids: Map<&2, U32>) -> View:
  render.if(has_markup(html), html, ids)
