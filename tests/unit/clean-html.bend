import Base
import ../../src/clean-html.bend as Clean
import ../../src/clean-ledger.bend as Ledger
import ../../src/clean-link.bend as Link
import ../../src/clean-output.bend as Output
import ../../src/codec.bend as C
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
