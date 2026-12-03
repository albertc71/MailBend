import Base
import ../src/clean-html.bend as Clean
import ../src/clean-ledger.bend as Ledger
import ../src/codec.bend as C
import ../src/html-visibility.bend as Html

def block() -> String:
  "<div style='display:none'>Preview</div>" ++
  "<h2>North Street Community Garden</h2><p>Rainwater collection &amp; Sunday seed exchange. " ++
  "We will meet beside the greenhouse at noon. Bring gloves and a mug for tea.</p>" ++
  "<table><tr><td>Seed exchange</td><td>12:00</td></tr></table>" ++
  "<a href='https://example.test/calendar?day=sun&amp;event=seeds'>Calendar</a>"

def repeat(n: Nat, +chunk: String, out: String) -> String:
  match n:
    case 0n:
      out
    case 1n+tail:
      repeat(tail, chunk, chunk ++ out)

def measure.clean(view: Clean.View) -> String:
  Clean.View{text, ledger, links, omitted, _} = view
  "source=" ++ U32.show(Ledger.total(ledger)) ++
    " text=" ++ U32.show(C.utf8_len(text)) ++
    " links=" ++ Nat.show(List.length(&2, Clean.Row, links)) ++ " omitted=" ++ U32.show(omitted)

def measure.legacy(view: Html.HtmlRead) -> String:
  Html.HtmlRead{text, hidden, preheader, _} = view
  "text=" ++ U32.show(C.utf8_len(text)) ++ " hidden=" ++ U32.show((hidden + preheader : U32))

def measure(mode: String, html: String) -> String:
  match mode:
    case "clean":
      measure.clean(Clean.render(html, Map.new(&2, U32)))
    case "legacy":
      measure.legacy(Html.read(html))
    case _:
      "Expected clean or legacy."

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> mode <> count <> Nil{}:
      n = Maybe.default(&2, U32, U32.read(count), 0)
      IO.print(measure(mode, repeat(U32.to_nat(n), block(), "")))
    case _:
      IO.print("Supply clean or legacy and the number of repeated fixtures.")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
