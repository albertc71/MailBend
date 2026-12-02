import Base
import ../src/content-comparison.bend as Comparison

def share(labels: List<String>) -> List<&2, String>:
  match labels:
    case Nil{}:
      []
    case label <> rest:
      label <> share(rest)

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> plain <> visible <> labels:
      result = Comparison.alternatives_differ.images(~(s => s), True{}, plain, visible, share(labels))
      IO.print(Bool.pick(String, result, "different", "equal"))
    case _:
      IO.print("missing image fixture")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
