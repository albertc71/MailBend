import Base
import ../src/content-signals.bend as Signals
import ../src/mime.bend as Mime

def image_cost.compare(plain: String, read: Mime.HtmlRead) -> Bool:
  Mime.HtmlRead{text, hidden, preheader, labels} = read
  Signals.alternatives_differ.images(True{}, plain, text, labels)

def visible(read: Mime.HtmlRead) -> String:
  Mime.HtmlRead{text, hidden, preheader, labels} = read
  text

def render(fragments: List<String>) -> IO(Unit):
  match fragments:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case html <> rest:
      do IO<Unit>:
        IO.print(visible(Mime.html_read(html)))
        render(rest)

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> "--image-cost" <> plain <> html_first <> html_last <> Nil{}:
      result = image_cost.compare(plain, Mime.html_read(html_first ++ html_last))
      IO.print(Bool.pick(String, result, "different", "equal"))
    case _ <> fragments:
      render(fragments)
    case Nil{}:
      IO.pure(Unit, Unit{})

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
