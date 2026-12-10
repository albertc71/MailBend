import Base
import ../../src/clean-html.bend as Clean
import ../../src/clean-ledger.bend as Ledger
import ../../src/clean-link.bend as Link
import ../../src/clean-output.bend as Output
import ../../src/codec.bend as C
import ../../src/html-visibility.bend as Html
import ../../src/json.bend as J
import ../../src/mime.bend as M
import ../../src/otp-read.bend as OtpRead
import ../../src/response.bend as Response

def ids() -> Map<&2, U32>:
  Map.set(&2, U32, Map.new(&2, U32), "<logo@example.test>", 0)

def clean(html: String) -> Clean.View:
  Clean.render(html, ids())

def css() -> String:
  "<style>.caption { color: red; } /* café */</style>"

def script() -> String:
  "<script>var caption = 'hello';</script>"

def conditional() -> String:
  "<!--[if mso]><p>Outlook-only header</p><![endif]-->" ++
  "<![if mso]><div>Outlook-only card</div><![endif]>"

def hidden() -> String:
  "<div style='display:none'>Apple Mail preview &nbsp;</div>"

def template() -> String:
  "<template><p>Reusable block</p></template>"

def gmail() -> String:
  "<div>Weekly &amp; local</div><ul><li>Caf&#233;</li><li>Tea</li></ul>" ++
  "<table><tr><th>Drink</th><th>Count</th></tr><tr><td>Tea</td><td>2</td></tr></table>"

def img() -> String:
  "<img src='https://img.example.test/pixel.png' width='1' height='1' alt=''>" ++
  "<img src='cid:logo%40example.test' alt='Our logo'>"

def html() -> String:
  "<head>" ++ css() ++ script() ++ "</head>" ++ conditional() ++ hidden() ++ template() ++
  gmail() ++ img() ++ "<a href='https://www.google.com/url?q=https%3A%2F%2Fexample.test%2Fmenu&amp;sa=D'>" ++
  "<b>Menu</b></a>"

def text_ok(v: Clean.View) -> Bool:
  String.eq(Clean.view_text(v), "Weekly & local\n\n- Café\n- Tea\n\nDrink | Count\nTea | 2\n\nMenu")

def ledger_ok(v: Clean.View) -> Bool:
  Clean.View{_, +ledger, _, _, _} = v
  U32.is_eq(Ledger.total(ledger), C.utf8_len(html())) &&
    U32.is_eq(Ledger.count(Ledger.CssBytes{}, ledger), C.utf8_len(css())) &&
    U32.is_eq(Ledger.count(Ledger.ScriptBytes{}, ledger), C.utf8_len(script())) &&
    U32.is_eq(Ledger.count(Ledger.CommentBytes{}, ledger), C.utf8_len(conditional())) &&
    U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger),
      C.utf8_len("<head></head>" ++ hidden() ++ template()))

def linked(v: Clean.View) -> Bool:
  match v:
    case Clean.View{_, _, Clean.Row{label, Link.Link{href, kind, Some{target}}} <> Nil{}, 0, _}:
      String.eq(label, "Menu") && String.eq(kind, "unwrapped") &&
        String.eq(href, "https://www.google.com/url?q=https%3A%2F%2Fexample.test%2Fmenu&sa=D") &&
        String.eq(target, "https://example.test/menu")
    case _:
      False{}

def images_ok(v: Clean.View) -> Bool:
  match v:
    case Clean.View{_, _, _, _, Clean.ImageCounts{2, 1, 1, embedded}}:
      U32.is_eq(Pair.snd(Map<&2, U32>, U32, Map.get(U32, 0, embedded, "0")), 1)
    case _:
      False{}

def accounted(+s: String, view: Clean.View) -> Bool:
  Clean.View{_, ledger, _, _, _} = view
  U32.is_eq(Ledger.total(ledger), C.utf8_len(s))

def padding_ok(v: Clean.View) -> Bool:
  Clean.View{text, ledger, _, _, _} = v
  String.eq(text, "Café & tea") &&
    U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger), C.utf8_len("&#8203;&zwnj;"))

def target(href: String, expected: String) -> Bool:
  String.eq(Maybe.default(&2, String, Link.destination(Link.result(href)), ""), expected)

def kind(href: String, expected: String) -> Bool:
  String.eq(Link.kind(Link.classify(href)), expected)

def conversions(v: Clean.View) -> Bool:
  Clean.View{_, _, _, omitted, _} = v
  U32.is_eq(omitted, 1)

def repeated_links(n: Nat, out: String) -> String:
  match n:
    case 0n:
      out
    case 1n+t:
      repeated_links(t, "<a href='https://example.test'>Link</a>" ++ out)

def conversion_result(+source: String) -> J.Json:
  +j = J.obj([J.kv("text", J.str(M.html_text(source))), J.kv("html", J.str(source))])
  Output.project(j, j, "", False{}, "", OtpRead.empty())

def budget(r: Result<&2, &2, String, J.Json>) -> Bool:
  match r:
    case Done{+j}:
      U32.is_le(Response.bytes(j), 800) &&
        Bool.not(Maybe.is_some(&2, J.Json, J.get(j, "html"))) &&
        Maybe.is_some(&2, J.Json, J.get(j, "links")) &&
        Maybe.is_some(&2, J.Json, J.get(j, "text_conversion"))
    case _:
      False{}

def repeat_str(n: Nat, +chunk: String, out: String) -> String:
  match n:
    case 0n:
      out
    case 1n+t:
      repeat_str(t, chunk, chunk ++ out)

# Bend 2.0.40 stops with "the machine stack overflowed" matching a view
# against two rows of string-literal patterns, so views with two rows
# compare their fields here.
def direct_row(r: Clean.Row, label: String, href: String) -> Bool:
  match r:
    case Clean.Row{text, Link.Link{target, kind, None{}}}:
      String.eq(text, label) && String.eq(target, href) && String.eq(kind, "direct")
    case _:
      False{}

def unsafe_schemes.check(v: Clean.View) -> Bool:
  match v:
    case Clean.View{_, _, ok <> rel <> Nil{}, omitted, _}:
      direct_row(ok, "Ok", "https://example.test/ok") &&
        direct_row(rel, "Rel", "/rel/path?a=1:2#s:3") && U32.is_eq(omitted, 13)
    case _:
      False{}

def unsafe_schemes_ok() -> Bool:
  doc =
    "<a href='javascript:alert(1)'>js</a>" ++
    "<a href='  JavaScript:alert(2)'>js-case</a>" ++
    "<a href='java&#x09;script:alert(3)'>js-tab</a>" ++
    "<a href='java&#x0a;script:alert(4)'>js-lf</a>" ++
    "<a href='java&#x0d;script:alert(5)'>js-cr</a>" ++
    "<a href='java&#1;script:alert(6)'>js-ctl</a>" ++
    "<a href='java script:alert(7)'>js-space</a>" ++
    "<a href='&#9;javascript:alert(8)'>js-lead</a>" ++
    "<a href='data:text/html,hi'>data</a>" ++
    "<a href='vbscript:msgbox(1)'>vbs</a>" ++
    "<a href='file:///etc/passwd'>file</a>" ++
    "<a href='ht&#9;tps://example.test/x'>ctl-https</a>" ++
    "<a href='http:missing-slashes'>bad-http</a>" ++
    "<a href='https://example.test/ok'>Ok</a>" ++
    "<a href='/rel/path?a=1:2#s:3'>Rel</a>"
  unsafe_schemes.check(clean(doc))

def hidden_anchors.check(v: Clean.View) -> Bool:
  match v:
    case Clean.View{text, _, vis <> outer <> Nil{}, omitted, _}:
      direct_row(vis, "Vis", "https://vis.example.test") &&
        direct_row(outer, "Outer", "https://outer.example.test") &&
        U32.is_eq(omitted, 0) && String.eq(text, "Vis\n\nOuter After")
    case _:
      False{}

def hidden_anchors_ok() -> Bool:
  doc =
    "<a style='display:none' href='https://self.example.test'>Self</a>" ++
    "<div style='display:none'><a href='https://anc.example.test'>Anc</a></div>" ++
    "<div style='visibility:hidden'><a style='visibility:visible' href='https://vis.example.test'>Vis</a></div>" ++
    "<p><a href='https://outer.example.test'>Outer <span style='display:none'>Secret</a> After</p>"
  hidden_anchors.check(clean(doc))

def html_hidden_attr.check(v: Clean.View, doc_len: U32, hidden_len: U32) -> Bool:
  match v:
    case Clean.View{text, +ledger, Nil{}, omitted, _}:
      String.eq(text, "Visible") && U32.is_eq(omitted, 0) &&
        U32.is_eq(Ledger.total(ledger), doc_len) &&
        U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger), hidden_len) &&
        U32.is_eq(Ledger.count(Ledger.TextBytes{}, ledger), C.utf8_len("Visible"))
    case _:
      False{}

def html_hidden_attr_ok() -> Bool:
  h1 : String = "<div hidden><p>A</p><a href='https://h1.example.test'>L1</a></div>"
  h2 : String = "<div hidden=''>B</div>"
  h3 : String = "<div hidden='hidden'>C</div>"
  h4 : String = "<div HIDDEN='until-found'>D</div>"
  h5 : String = "<div hidden/></div>"
  vis : String = "<div data-hidden='1' class='hidden'>Visible</div>"
  +hidden_part = h1 ++ h2 ++ h3 ++ h4 ++ h5
  +doc = hidden_part ++ vis
  html_hidden_attr.check(clean(doc), C.utf8_len(doc), C.utf8_len(hidden_part))

def depth_overflow.check(v: Clean.View, doc_len: U32, hidden_len: U32) -> Bool:
  match v:
    case Clean.View{text, +ledger, Nil{}, omitted, _}:
      String.eq(text, "Start") && U32.is_eq(omitted, 0) &&
        U32.is_eq(Ledger.total(ledger), doc_len) &&
        U32.is_eq(Ledger.count(Ledger.TextBytes{}, ledger), C.utf8_len("Start")) &&
        U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger), hidden_len)
    case _:
      False{}

def depth_overflow_ok() -> Bool:
  opens = repeat_str(256n, "<div>", "")
  deep : String = "<div style='display:none'>DeepSecret</div><a href='https://deep.example.test'>DeepLink</a>After"
  closes = repeat_str(257n, "</div>", "")
  tail : String = "<p>Tail</p>"
  +suppressed = deep ++ closes ++ tail
  +doc = "Start" ++ opens ++ suppressed
  depth_overflow.check(clean(doc), C.utf8_len(doc), C.utf8_len(suppressed))

def oversized_anchors.check(d1: Clean.Details, d2: Clean.Details) -> Bool:
  match d1 d2:
    case Clean.Details{None{}, Nil{}, 0, 0, _} Clean.Details{None{}, Nil{}, 0, 1, _}:
      True{}
    case _ _:
      False{}

def oversized_anchors_ok() -> Bool:
  +empty : Clean.Details = Clean.Details{None{}, [], 0, 0, Clean.image_counts()}
  +out = Clean.empty_out()
  d1 = Clean.close_anchor(Clean.open_anchor.pick(True{}, "<a id='top' data-pad='x'>", out, empty), out)
  d2 = Clean.close_anchor(Clean.open_anchor.pick(True{}, "<a data-pad='x' href='https://big.example.test'>", out, empty), out)
  oversized_anchors.check(d1, d2)

def clean_otp_propagation_ok() -> Bool:
  source : String = "<p>Your verification code is 482&#8203;603</p><a href='https://example.test/?c=482603'>Open</a>"
  +fields : J.Json = J.JCons{J.kv("subject", J.str("Reference 482603")),
    J.JCons{J.kv("text", J.str("")),
      J.JCons{J.kv("html", J.str(source)),
        J.JCons{J.kv("attachments", J.arr([J.obj([J.kv("filename", J.str("receipt-482603.txt"))])])),
          J.JEnd{}}}}}
  +original : J.Json = J.JObj{fields}
  +prepared = Output.prepare(original, "", True{}, "", OtpRead.empty())
  masked = OtpRead.read(fields, "", True{}, Output.matches(prepared))
  +final = Output.apply(prepared, original, masked, True{}, "")
  rendered = J.show(final)
  Bool.not(String.contains(rendered, "482603")) &&
    String.eq(Response.text(final, "sensitive"), "otp") &&
    U32.is_eq(Maybe.default(&2, U32, J.as_u32(J.get(final, "links_omitted")), 0), 1)

def cdata_ledger.check(v1: Clean.View, v2: Clean.View, v3: Clean.View) -> Bool:
  Clean.View{t1, +l1, _, _, _} = v1
  Clean.View{t2, +l2, _, _, _} = v2
  Clean.View{t3, +l3, _, _, _} = v3
  String.eq(t1, "a]]]b") &&
    U32.is_eq(Ledger.count(Ledger.MarkupBytes{}, l1), 12) &&
    U32.is_eq(Ledger.count(Ledger.TextBytes{}, l1), 5) &&
    U32.is_eq(Ledger.count(Ledger.CssBytes{}, l1), 0) &&
    U32.is_eq(Ledger.count(Ledger.ScriptBytes{}, l1), 0) &&
    U32.is_eq(Ledger.count(Ledger.CommentBytes{}, l1), 0) &&
    U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, l1), 0) &&
    String.eq(t2, "a]>b") &&
    U32.is_eq(Ledger.count(Ledger.MarkupBytes{}, l2), 12) &&
    U32.is_eq(Ledger.count(Ledger.TextBytes{}, l2), 4) &&
    String.eq(t3, "a]]") &&
    U32.is_eq(Ledger.count(Ledger.MarkupBytes{}, l3), 9) &&
    U32.is_eq(Ledger.count(Ledger.TextBytes{}, l3), 3)

def cdata_ledger_ok() -> Bool:
  cdata_ledger.check(clean("<![CDATA[a]]]b]]>"), clean("<![CDATA[a]>b]]>"), clean("<![CDATA[a]]"))

# Issue #68 asks for readable body text: a start tag that is not head
# content ends an unclosed head, and that tag's own hiding still applies.
def head_close_tag.check(v: Clean.View, doc_len: U32, hidden_len: U32) -> Bool:
  match v:
    case Clean.View{text, +ledger,
         Clean.Row{"there", Link.Link{"https://example.test/a", "direct", None{}}} <> Nil{}, 0, _}:
      String.eq(text, "Hello there") && U32.is_eq(Ledger.total(ledger), doc_len) &&
        U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger), hidden_len)
    case _:
      False{}

def head_close_tag_ok() -> Bool:
  head : String = "<head><title>Offer</title><meta charset='utf-8'>"
  secret : String = "<div style='display:none'>Secret</div>"
  +hidden_part = head ++ secret
  +doc = hidden_part ++ "<p>Hello <a href='https://example.test/a'>there</a></p>"
  head_close_tag.check(clean(doc), C.utf8_len(doc), C.utf8_len(hidden_part))

# Issue #68: text other than whitespace in an unclosed head starts the body.
def head_close_text.check(v: Clean.View) -> Bool:
  Clean.View{text, +ledger, _, _, _} = v
  String.eq(text, "Hello world") &&
    U32.is_eq(Ledger.count(Ledger.TextBytes{}, ledger), C.utf8_len("Hello world")) &&
    U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger), C.utf8_len("<head><title>Offer</title>"))

def head_close_text_ok() -> Bool:
  head_close_text.check(clean("<head><title>Offer</title>Hello <b>world</b>"))

# Issue #68 asks for table structure: the cell after a nested table is
# still separated from the cell before it.
def nested_table_ok() -> Bool:
  inner : String = "<table><tr><td>A</td><td>B</td></tr></table>"
  String.eq(Clean.view_text(clean("<table><tr><td>Name</td><td>" ++ inner ++
    "</td><td>Total</td></tr></table>")), "Name |\n\nA | B\n\n| Total")

# Issue #68 asks for table structure: a row inside a skipped template or
# Outlook-only block does not reset the visible row's separators.
def inert_table_ok() -> Bool:
  String.eq(Clean.view_text(clean("<table><tr><td>A</td><template><tr><td>X</td></tr></template>" ++
    "<td>B</td></tr></table>")), "A | B") &&
    String.eq(Clean.view_text(clean("<table><tr><td>A</td><![if mso]><tr><td>Y</td></tr><![endif]>" ++
      "<td>B</td></tr></table>")), "A | B") &&
    String.eq(Clean.view_text(clean("<table><tr><td>A</td><template></table></template>" ++
      "<td>B</td></tr></table>")), "A | B")

# Issue #68 skips Outlook-only blocks: a tag or text inside one neither ends
# nor opens the template or head around it, so text and links still inside
# a template stay hidden after the block ends.
def conditional_template.check(v: Clean.View) -> Bool:
  match v:
    case Clean.View{text, _, Nil{}, _, _}:
      String.eq(text, "C")
    case _:
      False{}

def conditional_head.check(v: Clean.View, hidden_len: U32) -> Bool:
  Clean.View{text, +ledger, _, _, _} = v
  String.eq(text, "A") && U32.is_eq(Ledger.count(Ledger.HiddenBytes{}, ledger), hidden_len)

def conditional_scope_ok() -> Bool:
  conditional_template.check(clean("<template><![if mso]></template><![endif]>" ++
    "<a href='https://example.test/t'>B</a></template>C")) &&
    String.eq(Clean.view_text(clean("<![if mso]><template><![endif]>A")), "A") &&
    conditional_head.check(clean("<head><![if mso]><p>x</p><![endif]><meta name='a'></head><p>A</p>"),
      C.utf8_len("<head><meta name='a'></head>")) &&
    conditional_head.check(clean("<![if mso]><head><![endif]><meta name='a'><p>A</p>"), 0)

# Issue #68 skips an Outlook-only block, not the rest of the message: after
# a block holding an unclosed tag that switches how HTML text is read, the
# visible text and link still show, and only the block is charged as a
# comment.
def conditional_end.check(v: Clean.View, block: String) -> Bool:
  match v:
    case Clean.View{text, ledger, Clean.Row{"B", Link.Link{"https://example.test/a", "direct", None{}}} <> Nil{},
         _, _}:
      String.eq(text, "A B") && U32.is_eq(Ledger.count(Ledger.CommentBytes{}, ledger), C.utf8_len(block))
    case _:
      False{}

def conditional_end_ok(names: List<&2, String>) -> Bool:
  match names:
    case Nil{}:
      True{}
    case name <> rest:
      +block : String = "<![if mso]><" ++ name ++ "><![endif]>"
      conditional_end.check(clean(block ++ "<p>A <a href='https://example.test/a'>B</a></p>"), block) &&
        conditional_end_ok(rest)

# Issue #68 also skips scripts and styles: an <![endif]> written inside a
# raw text element that closes in the block is raw text, so the block and
# what it holds stay hidden until the block's own <![endif]>.
def conditional_raw.check(+block: String) -> Bool:
  conditional_end.check(clean(block ++ "<p>A <a href='https://example.test/a'>B</a></p>"), block)

def conditional_raw_ok(names: List<&2, String>) -> Bool:
  match names:
    case Nil{}:
      True{}
    case name <> rest:
      +tag : String = name
      conditional_raw.check("<![if mso]><" ++ tag ++ ">a <![endif]> b</" ++ tag ++ "><p>X</p><![endif]>") &&
        conditional_raw_ok(rest)

# Issue #68 skips an Outlook-only block, not the rest of the message: an
# end tag after the block belongs to a separate, empty element there, so a
# tag left unclosed in the block still ends at the block's <![endif]>.
def conditional_after_ok(names: List<&2, String>) -> Bool:
  match names:
    case Nil{}:
      True{}
    case name <> rest:
      +tag : String = name
      +block : String = "<![if mso]><" ++ tag ++ ">a<![endif]>"
      +tail : String = "<p>A <a href='https://example.test/a'>B</a></p><" ++ tag ++ "></" ++ tag ++ ">"
      conditional_end.check(clean(block ++ tail), block) &&
        conditional_end.check(clean(block ++ block ++ tail), block ++ block) &&
        conditional_after_ok(rest)

# Issue #68 skips Outlook-only blocks without losing the visible body, so
# only markers the scanner reads count after an end tag: an <![endif]> in
# a commented Outlook block or an attribute value, or ending a nested
# block, does not make a later or stray </style> end a style left unclosed
# in an earlier block, nor does a later block's <![endif]> after a separate
# style; a nested block after the end tag of a closed style holding an
# <![endif]> does not end the enclosing block at that <![endif]>; and a
# style in a nested block does not read to an end tag after which only the
# nested block closes.
def conditional_boundary_ok() -> Bool:
  +block : String = "<![if mso]><style>a<![endif]>"
  +para : String = "<p>A <a href='https://example.test/a'>B</a></p>"
  +commented : String = "<!--[if mso]><p>x</p><![endif]-->"
  +later : String = "<![if mso]><p>x</p><![endif]>"
  +nested : String = "<![if mso]><style>a<![endif]>b</style><![if mso]>c<![endif]>d<![endif]>"
  +deeper : String = "<![if mso]><![if mso]><style>a<![endif]>b</style><![endif]>"
  conditional_end.check(clean(block ++ para ++ "<style>c</style>" ++ commented), block ++ commented) &&
    conditional_end.check(clean(block ++ para ++ "</style>" ++ commented), block ++ commented) &&
    conditional_end.check(clean(block ++ para ++ "</style><b title='<![endif]>'></b>"), block) &&
    conditional_end.check(clean(block ++ para ++ "<style>c</style>" ++ later), block ++ later) &&
    conditional_end.check(clean(block ++ para ++ "</style>" ++ later), block ++ later) &&
    conditional_end.check(clean(nested ++ para), nested) &&
    conditional_end.check(clean(deeper ++ para), deeper)

# README: after a style left unclosed in an Outlook-only block, a later
# block or style written after the block's <![endif]> could own the end
# tag the style would read to. When the blocks close after that end tag,
# either reading fits, so the rest of the message is hidden from the
# style on, while the text before it shows. When they do not close after
# it, the style ends at its block's <![endif]>, a style in a later block
# still reads to that end tag, and a long style may follow a stray end tag
# after the block.
def conditional_later_ok() -> Bool:
  +first : String = "<![if mso]><style>a<![endif]>"
  +para : String = "<p>A <a href='https://example.test/a'>B</a></p>"
  +other : String = "<p>C <a href='https://example.test/c'>D</a></p>"
  +later : String = first ++ other ++ "<![if mso]><style>c</style><![endif]>" ++ other
  +marked : String = first ++ "<![if mso]><style>c<![endif]>d</style><![endif]>" ++ other
  +outside : String = first ++ other ++ "<style>c</style><![endif]>" ++ other
  +after : String = "<![if a]><![if b]><style>x<![endif]><![endif]><![if c]><style>y</style><![endif]>"
  +deeper : String = first ++ "<![if b]><![if c]><style>y<![endif]>z</style><![endif]>E<![endif]>" ++
    other
  long : String = "<style>" ++ String.concat(List.replicate(String, 20n, "p { margin: 0; } ")) ++ "</style>"
  conditional_end.check(clean(para ++ later), later) &&
    conditional_end.check(clean(para ++ marked), marked) &&
    conditional_end.check(clean(para ++ outside), outside) &&
    conditional_end.check(clean(para ++ deeper), deeper) &&
    conditional_end.check(clean(after ++ para), after) &&
    conditional_end.check(clean(first ++ "</style>" ++ long ++ para), first)

# Issue #68 skips an Outlook-only block, not the rest of the message, and
# shows nothing it holds: after a closed style holding an <![endif]>, the
# block ends at its own <![endif]> when another style follows in the same
# block, when a <style> is written inside a comment there, and when an
# <![if ...]> or <!-- is written inside a script there.
def conditional_nested_ok() -> Bool:
  +styled : String = "<![if mso]><style>a<![endif]>b</style>"
  conditional_raw.check(styled ++ "<style>c</style><![endif]>") &&
    conditional_raw.check(styled ++ "<!--<style>--><![endif]>") &&
    conditional_raw.check(styled ++ "<script>x<![if y]></script><![endif]>") &&
    conditional_raw.check(styled ++ "<script>x<!--</script><![endif]>")

# README: inside an Outlook-only block, a script's end tag counts where
# the tokenizer ends the script, not where a <!--<script> escape in it
# hides the first end tag written. When that hidden end tag follows an
# <![endif]>, where the script ends cannot be told, so the rest of the
# message is hidden while the text before it shows. When no <![endif]>
# comes before it, the script reads to its own end tag, also for the
# search after a closed style's end tag, and the block ends at its own
# <![endif]>. A script nothing ends reads as markup, as a tag whose end
# tag is missing does, so its block ends at its own <![endif]>, and no text
# of a closed style before it shows. A script the tokenizer ends only in a
# later script after its block's <![endif]> reads as a tag whose end tag
# follows the block does: as markup, so the block ends at its <![endif]>
# and the text after it shows. After a closed style, telling that would
# take a search of its own, so the rest of the message is hidden. A script
# start tag inside such a script read as markup is searched on its own:
# its end tag comes before the <![endif]>, so it reads raw text and the
# block ends at its <![endif]>.
def conditional_script_ok() -> Bool:
  +para : String = "<p>A <a href='https://example.test/a'>B</a></p>"
  +hidden : String = "<![if mso]><script><a title='<!--<script '><![endif]>C <a href='https://example.test/c'>D</a></script><!--</script><![endif]><p>E</p>"
  +escaped : String = "<![if mso]><script><!--<script></script><![endif]>--></script><![endif]>"
  +nested : String = "<![if mso]><style>a<![endif]>b</style><script><!--<script></script>--></script><![endif]>"
  +unclosed : String = "<![if mso]><script><a title='<!--<script '></script><![endif]>"
  +styled : String = "<![if mso]><style>a<![endif]>b</style><script><a title='<!--<script '></script><![endif]>"
  +later : String = "<script><!--x--></script>"
  +inner : String = "<![if mso]><script><a title='<!--'><script>y<!--</script><![endif]>"
  conditional_end.check(clean(para ++ hidden), hidden) &&
    conditional_end.check(clean(escaped ++ para), escaped) &&
    conditional_end.check(clean(nested ++ para), nested) &&
    conditional_end.check(clean(unclosed ++ para), unclosed) &&
    conditional_end.check(clean(para ++ styled), styled) &&
    conditional_end.check(clean(unclosed ++ para ++ later), unclosed) &&
    conditional_end.check(clean(para ++ styled ++ later), styled ++ later) &&
    conditional_end.check(clean(inner ++ para ++ "</script>"), inner)

# README: inside an Outlook-only block, a style holding an <![endif]> fails
# closed, hiding the rest of the message but not the text before it, when
# its reading depends on a script there whose end tag also follows an
# <![endif]>, or once the searches after end tags have been charged for as
# many characters as the HTML has bytes. Each search below reads to the end of
# the message, inside a comment opened after its end tag: the searches for
# two such blocks fit, and a third does not. A search for a nested end tag
# is charged even for characters an earlier search read: after a closed
# style's end tag, four scripts that nothing ends are each searched to the
# end of the message, and those searches do not fit.
def conditional_closed_ok() -> Bool:
  +para : String = "<p>A <a href='https://example.test/a'>B</a></p>"
  +block : String = "<![if mso]><style>a<![endif]>"
  +unit : String = block ++ "<p title='</style><!--'>"
  +ambiguous : String = block ++ "b</style><script>x<![endif]>y</script><![endif]><p>end</p>"
  +scripts : String = block ++ "b</style>" ++
    String.concat(List.replicate(String, 4n, "<script><a title='<!--<script '></script>"))
  conditional_end.check(clean(para ++ ambiguous), ambiguous) &&
    conditional_end.check(clean(para ++ scripts), scripts) &&
    conditional_end.check(clean(para ++ unit ++ unit ++ unit ++ "<p>end</p>"),
      block ++ block ++ unit ++ "<p>end</p>") &&
    String.eq(Clean.view_text(clean(para ++ unit ++ unit ++ "<p>end</p>")), "A B

end")

# README: once a search fails closed, the rest of the message is hidden,
# whatever it holds. Bounded check: every suffix of up to three of these
# fragments, after a style whose end tag a later style could own and after
# searches charged for more characters than the HTML has bytes, adds no
# text or link. Those searches fail by reading to the end of the message
# inside a comment, which a "-->" would end, so it follows only the first.
def conditional_latch.fragments() -> List<&2, String>:
  ["<![if mso]>", "<![endif]>", "<p>x <a href='https://example.test/x'>y</a></p>", "<style>",
    "</style>", "<script>"]

def conditional_latch.extensions(+suffix: String, fragments: List<&2, String>) -> List<&2, String>:
  match fragments:
    case Nil{}:
      []
    case fragment <> rest:
      (suffix ++ fragment) <> conditional_latch.extensions(suffix, rest)

def conditional_latch.level(level: List<&2, String>, +fragments: List<&2, String>)
  -> List<&2, String>:
  match level:
    case Nil{}:
      []
    case suffix <> rest:
      List.append(&2, String, conditional_latch.extensions(suffix, fragments),
        conditional_latch.level(rest, fragments))

def conditional_latch.suffixes(+fragments: List<&2, String>) -> List<&2, String>:
  +one = conditional_latch.level([""], fragments)
  +two = conditional_latch.level(one, fragments)
  List.append(&2, String, "" <> one, List.append(&2, String, two, conditional_latch.level(two, fragments)))

def conditional_latch.check(v: Clean.View) -> Bool:
  match v:
    case Clean.View{text, _, Clean.Row{"B", Link.Link{"https://example.test/a", "direct", None{}}} <> Nil{},
         _, _}:
      String.eq(text, "A B")
    case _:
      False{}

def conditional_latch.go(+before: String, suffixes: List<&2, String>) -> Bool:
  match suffixes:
    case Nil{}:
      True{}
    case suffix <> rest:
      conditional_latch.check(clean(before ++ suffix)) && conditional_latch.go(before, rest)

def conditional_latch_ok() -> Bool:
  +para : String = "<p>A <a href='https://example.test/a'>B</a></p>"
  +block : String = "<![if mso]><style>a<![endif]>"
  +unit : String = block ++ "<p title='</style><!--'>"
  +fragments : List<&2, String> = conditional_latch.fragments()
  conditional_latch.go(para ++ block ++ "<style>c</style><![endif]>",
    conditional_latch.suffixes("-->" <> fragments)) &&
    conditional_latch.go(para ++ unit ++ unit ++ unit ++ "<p>end</p>",
      conditional_latch.suffixes(fragments))

# README: a link is kept only when its decoded href has no control
# character anywhere, not only before the scheme.
def href_controls.check(v: Clean.View) -> Bool:
  match v:
    case Clean.View{_, _, Clean.Row{"Ok", Link.Link{"https://example.test/ok", "direct", None{}}} <> Nil{},
         omitted, _}:
      U32.is_eq(omitted, 3)
    case _:
      False{}

def href_controls_ok() -> Bool:
  href_controls.check(clean("<a href='https://example.test/a&#1;b'>c1</a>" ++
    "<a href='/rel&#10;x'>c2</a><a href='https://example.test/q?x=&#127;'>c3</a>" ++
    "<a href='https://example.test/ok'>Ok</a>"))

# Issue #68: input with no markup only has its whitespace normalized, so
# zero-width characters stay and every byte counts as text.
def markup_free.check(v: Clean.View, expected: String, +doc_len: U32) -> Bool:
  Clean.View{text, +ledger, _, _, _} = v
  String.eq(text, expected) && U32.is_eq(Ledger.count(Ledger.TextBytes{}, ledger), doc_len) &&
    U32.is_eq(Ledger.total(ledger), doc_len)

def markup_free_ok() -> Bool:
  +joined : String = "Tea" ++ SCon{C.chr(8288), SCon{C.chr(8203), ""}}
  +doc = "  " ++ joined ++ " and\t\tcake "
  markup_free.check(clean(doc), joined ++ " and cake", C.utf8_len(doc))

# The clean projection is opt-in: default and safe reads keep main's
# attribute scan, and only clean hides `hidden` or reads a style after '/'.
def legacy_attribute_scan.check(view: String & U32, cleaned: String) -> Bool:
  (text, hidden) = view
  String.eq(String.trim(text), "Note\n\nItem\n\nTotal") && U32.is_eq(hidden, 0) &&
    String.eq(cleaned, "Total")

def legacy_attribute_scan_ok() -> Bool:
  +doc : String = "<div hidden>Note</div><p data-x/style='display:none'>Item</p><p>Total</p>"
  legacy_attribute_scan.check(Html.visible(doc), Clean.view_text(clean(doc)))

# README's OTP modes: show keeps the code and its link, yet a code that only
# the clean text reveals still labels the read sensitive.
def clean_otp_show_label_ok() -> Bool:
  source : String = "<p>Your verification code is 482&#8203;603</p>" ++
    "<a href='https://example.test/?c=482603'>Open</a>"
  +fields : J.Json = J.JCons{J.kv("subject", J.str("Reference")),
    J.JCons{J.kv("text", J.str("")), J.JCons{J.kv("html", J.str(source)), J.JEnd{}}}}
  +original : J.Json = J.JObj{fields}
  legacy = OtpRead.read(fields, "", False{}, OtpRead.empty())
  +prepared = Output.prepare(original, "", False{}, "", OtpRead.empty())
  labelled = OtpRead.read(fields, "", False{}, Output.matches(prepared))
  +final = Output.apply(prepared, original, labelled, False{}, "")
  Bool.not(Maybe.is_some(&2, J.Json, J.get(legacy, "sensitive"))) &&
    String.contains(J.show(final), "482603") &&
    String.eq(Response.text(final, "sensitive"), "otp") &&
    U32.is_eq(Maybe.default(&2, U32, J.as_u32(J.get(final, "links_omitted")), 1), 0)

# Issue #68's owner asked for cid: images mapped to attachment rows. The
# logo is the second file part of the MIME message, so its zero-based
# attachment index is 1.
def cid_index_ok() -> Bool:
  +html : String = "<p>Logo</p><img src=\"cid:logo@example.test\">"
  +body : String = "Content-Type: multipart/related; boundary=relb\r\n\r\n" ++
    "--relb\r\nContent-Type: text/html; charset=utf-8\r\n\r\n" ++ html ++ "\r\n" ++
    "--relb\r\nContent-Type: application/pdf\r\n" ++
    "Content-Disposition: attachment; filename=\"terms.pdf\"\r\n" ++
    "Content-ID: <terms@example.test>\r\n\r\nJVBERi0=\r\n" ++
    "--relb\r\nContent-Type: image/png\r\nContent-Disposition: inline; filename=\"logo.png\"\r\n" ++
    "Content-ID: <logo@example.test>\r\n\r\niVBORw0K\r\n--relb--\r\n"
  +fields : J.Json = J.JCons{J.kv("subject", J.str("Logo")), J.JCons{J.kv("text", J.str("")),
    J.JCons{J.kv("html", J.str(html)), J.JCons{J.kv("attachments", J.arr([
      J.obj([J.kv("filename", J.str("terms.pdf"))]), J.obj([J.kv("filename", J.str("logo.png"))])])),
      J.JEnd{}}}}}
  +original : J.Json = J.JObj{fields}
  +shown = J.show(Output.apply(Output.prepare(original, body, False{}, "", OtpRead.empty()), original,
    original, False{}, ""))
  String.contains(shown, "\"embedded_images\":[{\"attachment_index\":1,\"count\":1}]") &&
    String.contains(shown,
      "{\"filename\":\"terms.pdf\",\"content_id\":\"<terms@example.test>\",\"disposition\":\"attachment\"}") &&
    String.contains(shown,
      "{\"filename\":\"logo.png\",\"content_id\":\"<logo@example.test>\",\"disposition\":\"inline\"}")

def say(name: String, ok: Bool) -> IO(Unit):
  IO.print(name ++ ": " ++ Bool.pick(String, ok, "true", "false"))

def main() -> IO(Unit):
  do IO<Unit>:
    +view : Clean.View = clean(html())
    say("newsletter formatting", text_ok(view))
    say("source ledger with exact regions", ledger_ok(view))
    say("decoded href and Google redirect", linked(view))
    say("remote pixel and embedded image", images_ok(view))
    say("zero width reference padding", padding_ok(clean("&#8203;&zwnj; Café &amp; tea")))
    say("plain whitespace", String.eq(Clean.view_text(clean(" \tCafé\r\n and   tea ")), "Café and tea"))
    +unfinished : String = "Café\r\n<p>tea &amp; milk</p><!-- note\r\n"
    say("account for partial fragment", accounted(unfinished, clean(unfinished)))
    say("Safe Links", target("https://x.safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.test%2Ftea", "https://example.test/tea"))
    say("Proofpoint v2", target("https://urldefense.proofpoint.com/v2/url?u=https-3A__example.test_tea", "https://example.test/tea"))
    say("opaque redirect", kind("https://click.mailchimp.com/example", "opaque_redirect"))
    say("duplicate redirect parameters", kind("https://www.google.com/url?q=https://example.test&q=https://example.test/tea", "opaque_redirect"))
    say("mailto and tel", kind("mailto:tea@example.test", "mailto") && kind("tel:+123", "tel"))
    say("attribute reference boundaries",
      String.eq(Link.decode("a?x=&#65!&amp=preserved&amp;visible&copy"), "a?x=A!&amp=preserved&visible©"))
    say("label host mismatch", Link.host_mismatch("https://example.test/tea", None{}, "shop.example.org"))
    say("link row bound counts omission", conversions(clean(repeated_links(257n, ""))))
    say("budget keeps ledger and links", budget(Response.apply(conversion_result("<p>Tea</p>"), "clean", 800)))
    say("unsafe URI schemes rejected", unsafe_schemes_ok())
    say("hidden anchors gated and closed", hidden_anchors_ok())
    say("HTML hidden attribute suppressed", html_hidden_attr_ok())
    say("visibility depth overflow fails closed", depth_overflow_ok())
    say("oversized anchor checks href presence", oversized_anchors_ok())
    say("clean OTP propagates result-wide", clean_otp_propagation_ok())
    say("CDATA closing delimiter charged to markup", cdata_ledger_ok())
    say("start tag after head content opens the body", head_close_tag_ok())
    say("text in the head opens the body", head_close_text_ok())
    say("nested table keeps the outer row's separators", nested_table_ok())
    say("skipped markup keeps the visible row's separators", inert_table_ok())
    say("an Outlook-only block keeps the template and head around it", conditional_scope_ok())
    say("an Outlook-only block ends after an unclosed tag that switches text reading",
      conditional_end_ok(["title", "style", "script", "textarea", "xmp", "iframe", "noembed", "noframes",
        "plaintext", "svg", "math", "select", "noscript"]))
    say("raw text closed in an Outlook-only block keeps an <![endif]> inside it",
      conditional_raw_ok(["title", "style", "script", "textarea", "xmp", "iframe", "noembed", "noframes"]) &&
        conditional_raw.check("<![if mso]><Style>a <![endif]> b</STYLE ><p>X</p><![endif]>"))
    say("an end tag after an Outlook-only block does not close a tag inside it",
      conditional_after_ok(["title", "style", "script", "textarea", "xmp", "iframe", "noembed", "noframes"]) &&
        String.eq(Clean.view_text(clean("<![if mso]><style>a<![endif]><p>A</p><style>c</style>")), "A"))
    say("an Outlook-only block fails closed when a later element could own a style's end tag",
      conditional_later_ok())
    say("only markers the scanner reads decide where an Outlook-only block ends",
      conditional_boundary_ok())
    say("an Outlook-only block ends at its own <![endif]> after a closed style holding one",
      conditional_nested_ok())
    say("an Outlook-only block fails closed when its end cannot be told within the budget",
      conditional_closed_ok())
    say("nothing after an Outlook-only block that failed closed shows", conditional_latch_ok())
    say("a script's end tag in an Outlook-only block counts where the tokenizer ends it",
      conditional_script_ok())
    say("control characters anywhere in an href", href_controls_ok())
    say("markup-free text keeps every visible character", markup_free_ok())
    say("legacy view keeps its attribute scan", legacy_attribute_scan_ok())
    say("clean OTP labels the read in show mode", clean_otp_show_label_ok())
    say("cid image maps to its nonzero attachment index", cid_index_ok())

#|newsletter formatting: true
#|source ledger with exact regions: true
#|decoded href and Google redirect: true
#|remote pixel and embedded image: true
#|zero width reference padding: true
#|plain whitespace: true
#|account for partial fragment: true
#|Safe Links: true
#|Proofpoint v2: true
#|opaque redirect: true
#|duplicate redirect parameters: true
#|mailto and tel: true
#|attribute reference boundaries: true
#|label host mismatch: true
#|link row bound counts omission: true
#|budget keeps ledger and links: true
#|unsafe URI schemes rejected: true
#|hidden anchors gated and closed: true
#|HTML hidden attribute suppressed: true
#|visibility depth overflow fails closed: true
#|oversized anchor checks href presence: true
#|clean OTP propagates result-wide: true
#|CDATA closing delimiter charged to markup: true
#|start tag after head content opens the body: true
#|text in the head opens the body: true
#|nested table keeps the outer row's separators: true
#|skipped markup keeps the visible row's separators: true
#|an Outlook-only block keeps the template and head around it: true
#|an Outlook-only block ends after an unclosed tag that switches text reading: true
#|raw text closed in an Outlook-only block keeps an <![endif]> inside it: true
#|an end tag after an Outlook-only block does not close a tag inside it: true
#|an Outlook-only block fails closed when a later element could own a style's end tag: true
#|only markers the scanner reads decide where an Outlook-only block ends: true
#|an Outlook-only block ends at its own <![endif]> after a closed style holding one: true
#|an Outlook-only block fails closed when its end cannot be told within the budget: true
#|nothing after an Outlook-only block that failed closed shows: true
#|a script's end tag in an Outlook-only block counts where the tokenizer ends it: true
#|control characters anywhere in an href: true
#|markup-free text keeps every visible character: true
#|legacy view keeps its attribute scan: true
#|clean OTP labels the read in show mode: true
#|cid image maps to its nonzero attachment index: true
