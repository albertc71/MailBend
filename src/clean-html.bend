import Base
import ./clean-link.bend as Link
import ./codec.bend as C
import ./html-entities.bend as Entities
import ./html-visibility.bend as Html
import ./mime.bend as M

type Bucket is Data:
  TextBytes{}
  MarkupBytes{}
  CssBytes{}
  ScriptBytes{}
  CommentBytes{}
  HiddenBytes{}

type Ledger is Data:
  Ledger{text: U32, markup: U32, css: U32, script: U32, comment: U32, hidden: U32}

def charge(kind: Bucket, n: U32, ledger: Ledger) -> Ledger:
  match kind ledger:
    case TextBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{(text + n : U32), markup, css, script, comment, hidden}
    case MarkupBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, (markup + n : U32), css, script, comment, hidden}
    case CssBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, (css + n : U32), script, comment, hidden}
    case ScriptBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, css, (script + n : U32), comment, hidden}
    case CommentBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, css, script, (comment + n : U32), hidden}
    case HiddenBytes{} Ledger{text, markup, css, script, comment, hidden}:
      Ledger{text, markup, css, script, comment, (hidden + n : U32)}

def initial() -> Ledger:
  Ledger{0, 0, 0, 0, 0, 0}

def total(ledger: Ledger) -> U32:
  Ledger{text, markup, css, script, comment, hidden} = ledger
  (text + markup + css + script + comment + hidden : U32)

def count(kind: Bucket, ledger: Ledger) -> U32:
  match kind ledger:
    case TextBytes{} Ledger{n, _, _, _, _, _}:
      n
    case MarkupBytes{} Ledger{_, n, _, _, _, _}:
      n
    case CssBytes{} Ledger{_, _, n, _, _, _}:
      n
    case ScriptBytes{} Ledger{_, _, _, n, _, _}:
      n
    case CommentBytes{} Ledger{_, _, _, _, n, _}:
      n
    case HiddenBytes{} Ledger{_, _, _, _, _, n}:
      n

type ImageCounts is Data:
  ImageCounts{all: U32, remote: U32, pixels: U32, embedded: Map<&2, U32>}

def image_counts() -> ImageCounts:
  ImageCounts{0, 0, 0, Map.new(&2, U32)}

def image.pixel_dimension(+value: String) -> Bool:
  +n = String.trim(value)
  C.is_in(n, ["0", "1", "0px", "1px"])

def image.pixel(source: String) -> Bool:
  +tag = source
  +style = Html.html_style.declarations(tag)
  width = Html.html_attribute(tag, "width")
  height = Html.html_attribute(tag, "height")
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

def open_anchor.href(value: Maybe<&2, String>, n: U32) -> Maybe<&2, Anchor>:
  match value:
    case None{}:
      None{}
    case Some{+href}:
      Some{Bool.pick(Anchor, U32.is_le(C.utf8_len(href), 4096), Anchor{Link.decode(href), n},
        OmitAnchor{})}

def open_anchor.pick(large: Bool, source: String, out: M.HtmlOut, details: Details) -> Details:
  match large details:
    case True{} Details{_, links, count, omitted, images}:
      Details{Some{OmitAnchor{}}, links, count, omitted, images}
    case False{} Details{_, links, count, omitted, images}:
      Details{open_anchor.href(Link.attribute(source, "href"), written(out)),
        links, count, omitted, images}

def update_details(inert: Bool, close: Bool, name: String, +source: String, width: U32,
  +out: M.HtmlOut, details: Details, ids: Map<&2, U32>) -> Details:
  match inert close name:
    case False{} False{} "a":
      open_anchor.pick(U32.is_gt(width, 8192), source, out, close_anchor(details, out))
    case False{} True{} "a":
      close_anchor(details, out)
    case _ False{} "img":
      Details{active, links, count, omitted, images} = details
      +url = Html.html_attribute(source, "src")
      Details{active, links, count, omitted,
        image.add(source, String.trim(Link.decode(url)), ids, images)}
    case _ _ _:
      details

type Scope is Data:
  Scope{head: Bool, templates: U32, cell: Bool, raw: Maybe<&2, Bucket>, bogus: Bucket,
    conditionals: U32}

def inert(scope: Scope) -> Bool:
  Scope{head, templates, _, _, _, mso} = scope
  head || U32.is_gt(templates, 0) || U32.is_gt(mso, 0)

def scoped.bucket(scope: Scope, bucket: Bucket) -> Bucket:
  Scope{_, _, _, _, _, depth} = scope
  Bool.pick(Bucket, U32.is_gt(depth, 0), CommentBytes{}, bucket)

def dropping(name: String) -> Maybe<&2, Bucket>:
  match name:
    case "style":
      Some{CssBytes{}}
    case "script":
      Some{ScriptBytes{}}
    case "title":
      Some{HiddenBytes{}}
    case "iframe":
      Some{HiddenBytes{}}
    case "noembed":
      Some{HiddenBytes{}}
    case "noframes":
      Some{HiddenBytes{}}
    case _:
      None{}

def scope.tag(scope: Scope, +close: Bool, +name: String) -> Scope:
  Scope{+head, +templates, +cell, _, bogus, depth} = scope
  +template = String.eq(name, "template")
  Scope{Bool.pick(Bool, U32.is_zero(templates) && String.eq(name, "head"), Bool.not(close),
    head && (U32.is_gt(templates, 0) || Bool.not(String.eq(name, "body")))),
    Bool.pick(U32, template, Bool.pick(U32, close, (U32.max(templates, 1) - 1 : U32),
      (templates + 1 : U32)), templates),
    Bool.not(C.is_in(name, ["table", "tr"])) &&
      (cell || (Bool.not(close) && C.is_in(name, ["td", "th"]))),
    Bool.pick(Maybe<&2, Bucket>, close, None{}, dropping(name)), bogus, depth}

def hidden(out: M.HtmlOut) -> Bool:
  match out:
    case M.HtmlOut{_, _, _, M.CleanHtml{frames, blocked, _, _}}:
      blocked || M.html_text.frame_hidden(frames)
    case _:
      False{}

def frames.tag(blocked: Bool, frames: List<&2, M.HtmlFrame>, close: Bool, name: String,
  source: String) -> List<&2, M.HtmlFrame>:
  match blocked:
    case True{}:
      frames
    case False{}:
      Html.html_text.frames.change(frames, close, name, source)

def update_out(+old_inert: Bool, +new_inert: Bool, close: Bool, name: String, source: String,
  +out: M.HtmlOut) -> M.HtmlOut:
  match out:
    case M.HtmlOut{text, gap, pre, M.CleanHtml{frames, _, n, pads}}:
      M.HtmlOut{text, gap, pre, M.CleanHtml{
        frames.tag(old_inert || new_inert, frames, close, name, source), new_inert, n, pads}}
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
    ledger: Ledger, details: Details}

def tag.bucket(raw: Maybe<&2, Bucket>, +name: String, hide: Bool) -> Bucket:
  match raw:
    case Some{kind}:
      kind
    case None{}:
      match name:
        case "style":
          CssBytes{}
        case "script":
          ScriptBytes{}
        case _:
          Bool.pick(Bucket, hide, HiddenBytes{}, MarkupBytes{})

def tag.state(layout: M.HtmlScan & M.HtmlOut, scope: Scope, ledger: Ledger, details: Details) -> State:
  (scan, out) = layout
  State{scan, out, scope, 0, ledger, details}

def tag.finish(+close: Bool, +name: String, +source: String, +width: U32, +out: M.HtmlOut,
  +scope: Scope, ledger: Ledger, details: Details, ids: Map<&2, U32>) -> State:
  Scope{_, _, cell, raw, _, _} = scope
  +next = scope.tag(scope, close, name)
  +updated = update_out(inert(scope), inert(next), close, name, source, out)
  +hide = hidden(out) || hidden(updated)
  tag = Bool.pick(M.HtmlTag, Html.html_text.simple_tag(name), M.Other{}, M.html_text.tag(name))
  tag.state(tag.layout(Bool.not(hide), tag, close, name, cell, updated), next,
    charge(scoped.bucket(scope, tag.bucket(raw, name, hide)), width, ledger),
    update_details(inert(scope) || inert(next), close, name, source, width, out, details, ids))

def source_bucket(hidden_text: Bool, +before: M.HtmlOut, +after: M.HtmlOut) -> Bucket:
  Bool.pick(Bucket, hidden_text || U32.is_ne(padding(before), padding(after)), HiddenBytes{}, TextBytes{})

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
    case _:
      False{}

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

def conditional(before: M.HtmlScan, c: Char, rest: String) -> Conditional:
  match before:
    case M.Bang{}:
      conditional.tag(c, rest)
    case _:
      OrdinaryMarkup{}

def bogus.kind(before: M.HtmlScan, prior: Bucket) -> Bucket:
  match before:
    case M.Bogus{_, _}:
      prior
    case _:
      MarkupBytes{}

def bogus.scope.next(marker: Conditional, before: M.HtmlScan, head: Bool, templates: U32, cell: Bool,
  raw: Maybe<&2, Bucket>, last: Bucket, depth: U32) -> Scope:
  match marker:
    case MsoStart{}:
      Scope{head, templates, cell, raw, CommentBytes{}, (depth + 1 : U32)}
    case MsoEnd{}:
      Scope{head, templates, cell, raw, CommentBytes{}, (U32.max(depth, 1) - 1 : U32)}
    case OrdinaryMarkup{}:
      Scope{head, templates, cell, raw, bogus.kind(before, last), depth}

def bogus.scope(marker: Conditional, before: M.HtmlScan, scope: Scope) -> Scope:
  Scope{head, templates, cell, raw, last, depth} = scope
  bogus.scope.next(marker, before, head, templates, cell, raw, last, depth)

def scope.inert(blocked: Bool, out: M.HtmlOut) -> M.HtmlOut:
  match out:
    case M.HtmlOut{text, gap, pre, M.CleanHtml{frames, _, n, padding}}:
      M.HtmlOut{text, gap, pre, M.CleanHtml{frames, blocked, n, padding}}
    case other:
      other

def bogus.state(+scope: Scope, scan: M.HtmlScan, out: M.HtmlOut, width: U32,
  ledger: Ledger, details: Details) -> State:
  Scope{_, _, _, _, kind, _} = scope
  State{scan, scope.inert(inert(scope), out), scope, 0,
    charge(scoped.bucket(scope, kind), width, ledger), details}

def text.bucket(before: M.HtmlScan, scope: Scope, text_bytes: Bucket) -> Bucket:
  match before:
    case M.InComment{_}:
      CommentBytes{}
    case M.Bogus{_, _}:
      Scope{_, _, _, _, kind, _} = scope
      kind
    case M.Bang{}:
      MarkupBytes{}
    case M.BangDash{}:
      MarkupBytes{}
    case M.EndTagOpen{_}:
      MarkupBytes{}
    case _:
      text_bytes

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

def ordinary.next(+after: M.HtmlScan, +before: M.HtmlScan, +out: M.HtmlOut, +previous: M.HtmlOut,
  +scope: Scope, +pending: U32, +width: U32, ledger: Ledger, details: Details) -> State:
  +hold = delayed(after)
  +restart = reopens(before, after)
  +n = (pending + width : U32)
  +charged = Bool.pick(U32, hold, Bool.pick(U32, restart, pending, 0), n)
  bucket = scoped.bucket(scope, text.bucket(before, scope,
    source_bucket(hidden(previous), previous, out)))
  State{after, out, scope, Bool.pick(U32, hold, (n - charged : U32), 0),
    charge(bucket, charged, ledger), details}

def step.routed(+after: M.HtmlScan, +raw: Maybe<&2, Bucket>, +out: M.HtmlOut,
  +before: M.HtmlScan, +old: M.HtmlOut, +scope: Scope, +n: U32,
  +pending: U32, +width: U32, ledger: Ledger, details: Details, c: Char, rest: String, ids: Map<&2, U32>)
  -> State:
  match after raw:
    case M.TagReady{close, name, source} _:
      tag.finish(close, name, source, n, out, scope, ledger, details, ids)
    case _ Some{kind}:
      State{after, out, scope, 0, charge(scoped.bucket(scope, kind), n, ledger), details}
    case M.InComment{_} None{}:
      State{after, out, scope, 0, charge(CommentBytes{}, n, ledger), details}
    case M.Bogus{_, _} None{}:
      bogus.state(bogus.scope(conditional(before, c, rest), before, scope),
        after, out, n, ledger, details)
    case M.ReferenceReady{+name, +mode} None{}:
      +resolved = M.html_text.ref.unknown(Entities.lookup(String.reverse(name)), mode, name, out)
      State{M.InText{mode}, resolved, scope, 0,
        charge(scoped.bucket(scope, source_bucket(hidden(old), old, resolved)), n, ledger), details}
    case _ None{}:
      ordinary.next(after, before, out, old, scope, pending, width, ledger, details)

def step.route(next: M.HtmlScan & M.HtmlOut, before: M.HtmlScan, old: M.HtmlOut, +scope: Scope,
  +pending: U32, +width: U32, ledger: Ledger, details: Details, c: Char, rest: String, ids: Map<&2, U32>)
  -> State:
  (after, out) = next
  Scope{_, _, _, raw, _, _} = scope
  step.routed(after, raw, out, before, old, scope, (pending + width : U32),
    pending, width, ledger, details, c, rest, ids)

def step(+c: Char, +rest: String, width: U32, state: State, ids: Map<&2, U32>) -> State:
  State{+scan, +out, scope, pending, ledger, details} = state
  step.route(M.html_text.step(c, rest, True{}, scan, out), scan, out, scope,
    pending, width, ledger, details, c, rest, ids)

def go(s: String, cr: Bool, state: State, +ids: Map<&2, U32>) -> State:
  match s cr:
    case SNil{} _:
      state
    case SCon{'\r', +tail} _:
      go(tail, True{}, step('\n', tail, 1, state, ids), ids)
    case SCon{'\n', tail} True{}:
      State{+scan, +out, +scope, pending, ledger, details} = state
      Scope{_, _, _, +raw, _, _} = scope
      +hold = delayed(scan) && Bool.not(Maybe.is_some(&2, Bucket, raw))
      kind = scoped.bucket(scope, Maybe.default(&2, Bucket, raw, text.bucket(scan, scope,
        Bool.pick(Bucket, hidden(out), HiddenBytes{}, TextBytes{}))))
      go(tail, False{}, State{scan, out, scope, (pending + Bool.pick(U32, hold, 1, 0) : U32),
        charge(kind, Bool.pick(U32, hold, 0, 1), ledger), details}, ids)
    case SCon{+c, +tail} _:
      go(tail, False{}, step(c, tail, C.utf8_width(C.u(c)), state, ids), ids)

type View is Data:
  View{text: String, ledger: Ledger, links: List<&2, Row>, omitted: U32, images: ImageCounts}

def finish.bucket(scan: M.HtmlScan, +fallback: Bucket) -> Bucket:
  match scan:
    case M.InTag{_, _, _, _}:
      MarkupBytes{}
    case M.Bang{}:
      MarkupBytes{}
    case M.BangDash{}:
      MarkupBytes{}
    case _:
      fallback

def finish.view(closed: M.HtmlOut, ledger: Ledger, details: Details) -> View:
  Details{_, links, _, omitted, images} = details
  View{M.html_text.written(closed), ledger, List.reverse(&2, Row, links), omitted, images}

def finish(state: State) -> View:
  State{+scan, +out, scope, pending, ledger, details} = state
  +closed = M.html_text.close(scan, out)
  finish.view(closed,
    charge(scoped.bucket(scope,
      finish.bucket(scan, source_bucket(hidden(out), out, closed))), pending, ledger),
    close_anchor(details, closed))

def start() -> State:
  State{M.InText{M.Markup{}}, M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}},
    Scope{False{}, 0, False{}, None{}, MarkupBytes{}, 0}, 0, initial(),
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

def plain.go(text: String, +out: M.HtmlOut, +ledger: Ledger) -> View:
  match text:
    case SNil{}:
      View{M.html_text.written(out), ledger, [], 0, image_counts()}
    case SCon{+c, tail}:
      +next = M.html_text.put(c, out)
      plain.go(tail, next, charge(source_bucket(False{}, out, next), C.utf8_width(C.u(c)), ledger))

def empty_out() -> M.HtmlOut:
  M.HtmlOut{"", 0, False{}, M.CleanHtml{[], False{}, 0, 0}}

def plain(html: String) -> View:
  plain.go(html, empty_out(), initial())

def view_text(view: View) -> String:
  View{text, _, _, _, _} = view
  text

def render.if(markup: Bool, html: String, ids: Map<&2, U32>) -> View:
  match markup:
    case False{}:
      plain(html)
    case True{}:
      finish(go(html, False{}, start(), ids))

def render(+html: String, ids: Map<&2, U32>) -> View:
  render.if(has_markup(html), html, ids)
