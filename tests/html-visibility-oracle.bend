import Base
import ../src/html-visibility.bend as Html

def render(fragments: List<String>) -> IO(Unit):
  match fragments:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case html <> rest:
      do IO<Unit>:
        IO.print(Html.visible_text(Html.read(html)))
        render(rest)

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> fragments:
      render(fragments)
    case Nil{}:
      IO.pure(Unit, Unit{})

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
