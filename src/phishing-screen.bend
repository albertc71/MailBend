import Base
import ./codec.bend as C
import ./imap.bend as I
import ./jev.bend as Jev
import ./mime.bend as M
import ./phishing-link.bend as Link
import ./sections.bend as Part

def html_decode.result(decoded: C.Decoded, complete: Bool) -> String & Bool:
  C.Decoded{html, decoding} = decoded
  C.TextDecoding{_, status} = decoding
  (html, complete && String.eq(C.decoding_name(status), "exact"))

def html_decode.base64(r: Result<&2, &2, String, String>, ct: String, raw: String) -> String & Bool:
  match r:
    case Done{bytes}:
      html_decode.result(M.leaf.decoded(ct, bytes), True{})
    case Fail{_}:
      html_decode.result(M.leaf.decoded(ct, C.b64_decode(raw)), False{})

def html_decode(ct: String, encoding: String, +raw: String, known: Bool) -> String & Bool:
  match encoding known:
    case "base64" _:
      html_decode.base64(Part.decode.if(True{}, False{}, raw), ct, raw)
    case "quoted-printable" _:
      html_decode.result(M.leaf.decoded(ct, C.qp_decode(raw, False{})), Part.qp_complete(raw))
    case _ True{}:
      html_decode.result(M.leaf.decoded(ct, raw), True{})
    case _ False{}:
      ("", False{})

# Keep the first nonempty inline HTML, as the body reader does. A further
# nonempty HTML part or an HTML attachment then leaves coverage incomplete.
def phishing_html.keep(part: String & Bool, +html: String, complete: Bool) -> String & Bool:
  (+text, decoded) = part
  (Bool.pick(String, String.is_empty(html), text, html),
    complete && decoded && Bool.not(M.both_filled(html, text)))

type LinkSource is Data:
  WireHtml{cte: String, raw: String}
  SectionHtml{decoded: Maybe<&2, C.Decoded>, transfer_covered: Bool}
  UnavailableHtml{}

type LinkLeaf is Data:
  LinkLeaf{kind: M.PartKind, source: LinkSource}

def phishing_html.load(source: LinkSource, file: Bool, ct: String) -> String & Bool:
  match source file:
    case WireHtml{cte, raw} False{}:
      +encoding = String.to_lower(cte)
      html_decode(ct, encoding, raw, String.is_empty(encoding) || Part.encoding_ok(encoding))
    case SectionHtml{Some{decoded}, covered} _:
      html_decode.result(decoded, covered)
    case _ _:
      ("", False{})

def phishing_html.part.if(is_html: Bool, source: LinkSource, file: Bool, +ct: String,
  +other: String, html: String, complete: Bool) -> String & Bool:
  match is_html:
    case True{}:
      phishing_html.keep(phishing_html.load(source, file, ct), html,
        complete && M.screening_charset(ct))
    case False{}:
      (html, complete && (String.eq(other, "text/plain") || String.starts_with(other, "image/") ||
        String.starts_with(other, "audio/") || String.starts_with(other, "video/")))

def phishing_html.part(leaf: LinkLeaf, html: String, complete: Bool)
  -> String & Bool:
  LinkLeaf{kind, source} = leaf
  M.PartKind{ct, +media, _, file} = kind
  phishing_html.part.if(String.eq(media, "text/html"), source, file, ct, media, html, complete)

def phishing_html(~A: Data, ~Context: Data, ~describe: A -> Context -> LinkLeaf,
  leaves: List<&2, A>, +context: Context, kept: String & Bool) -> String & Bool:
  match leaves:
    case Nil{}:
      kept
    case leaf <> rest:
      (html, complete) = kept
      phishing_html(~A, ~Context, ~describe, rest, context,
        phishing_html.part(describe(leaf, context), html, complete))

def wire_link_leaf(leaf: M.Leaf, unused: Unit) -> LinkLeaf:
  M.Leaf{+hs, raw} = leaf
  LinkLeaf{M.part_kind(hs), WireHtml{M.header(hs, "content-transfer-encoding"), raw}}

def phishing_body.covered(evidence: String & Bool, f: Jev.Fetched) -> Jev.Fetched:
  (html, covered) = evidence
  Jev.Fetched{facts, text, reserve} = f
  Jev.Fetched{Jev.with_link_evidence(facts, Link.coverage(html, covered)), text, reserve}

def phishing_body.walk(walk: List<&2, M.Leaf> & Bool, complete: Bool, f: Jev.Fetched) -> Jev.Fetched:
  (leaves, parse_cut) = walk
  phishing_body.covered(phishing_html(~M.Leaf, ~Unit, ~wire_link_leaf, leaves, Unit{},
    ("", complete && Bool.not(parse_cut))), f)

def phishing_body.with_fetched(m: I.Msg, max: U32, f: Jev.Fetched) -> Jev.Fetched:
  I.Msg{_, _, _, +size, _, +body, _} = m
  phishing_body.walk(M.screen_leaves.cut(body),
    U32.is_le(size, max) && U32.is_eq(C.byte_len(body), size), f)

def phishing_body(+m: I.Msg, +max: U32) -> Jev.Fetched:
  phishing_body.with_fetched(m, max, Jev.Fetched{Jev.whole_facts(m), Jev.text_of(m, max), 0})

type SelectedLink is Data:
  SelectedLink{structure: I.Value, section: String, media: String,
    decoded: Maybe<&2, C.Decoded>, transfer_covered: Bool}

type SectionLinkSource is Data:
  SectionLinkSource{section: String, source: LinkSource}

def section_link_leaf(+part: Part.Part, context: SectionLinkSource) -> LinkLeaf:
  SectionLinkSource{section, source} = context
  selected = String.eq(I.section_str(Part.path(part)), section)
  LinkLeaf{Part.kind(part), Bool.pick(LinkSource, selected, source, UnavailableHtml{})}

def selected_for_screen.catalog(catalog: Result<&2, &2, String, Part.Catalog>,
  section: String, text_read: Bool, source: LinkSource) -> String & Bool:
  match catalog:
    case Done{Part.Catalog{parts, complete}}:
      phishing_html(~Part.Part, ~SectionLinkSource, ~(part => metadata => section_link_leaf(part, metadata)),
        parts, SectionLinkSource{section, source}, ("", complete && text_read))
    case Fail{_}:
      ("", False{})

def selected_for_screen(input: Maybe<&2, SelectedLink>, f: Jev.Fetched) -> Jev.Fetched:
  match input:
    case Some{SelectedLink{structure, section, media, decoded, transfer_covered}}:
      phishing_body.covered(selected_for_screen.catalog(Part.catalog(structure), section,
        String.starts_with(media, "text/"), SectionHtml{decoded, transfer_covered}), f)
    case None{}:
      phishing_body.covered(("", False{}), f)
