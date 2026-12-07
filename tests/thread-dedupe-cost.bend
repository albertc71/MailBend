import Base
import ../src/codec.bend as C
import ../src/fold.bend as Fold

# A long reply chain at the thread read's bounds: each message adds a few new
# lines, an attribution line, and quotes the whole previous message, capped at
# the 65536 bytes a condensed thread peeks. Most quote lines repeat lines kept
# many messages earlier, so every message searches the whole earlier set.

def cap() -> U32:
  65536

def new_lines(k: Nat, +i: U32, +j: U32) -> List<&2, String>:
  match k:
    case 0n:
      []
    case 1n+f:
      ("message " ++ U32.show(i) ++ " says point " ++ U32.show(j) ++ " about the budget") <>
        new_lines(f, i, (j + 1 : U32))

def quoted(lines: List<&2, String>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case l <> t:
      ("> " ++ l) <> quoted(t)

def line_bytes(l: String) -> U32:
  (C.utf8_len(l) + 1 : U32)

def fitting.put(fits: Bool, rest: Nat) -> Nat:
  match fits:
    case False{}:
      0n
    case True{}:
      (1n + rest : Nat)

# Each line counts its newline.
def fitting(lines: List<&2, String>, +used: U32) -> Nat:
  match lines:
    case Nil{}:
      0n
    case +l <> t:
      +next = (used + line_bytes(l) : U32)
      fitting.put(U32.is_le(next, cap()), fitting(t, next))

def capped(+lines: List<&2, String>) -> List<&2, String>:
  List.take(&2, String, lines, fitting(lines, 0))

def body(+i: U32, k: Nat, prev: List<&2, String>) -> List<&2, String>:
  +said = "On day " ++ U32.show(i) ++ ", the sender wrote:"
  capped(List.append(&2, String, new_lines(k, i, 1), said <> quoted(prev)))

def thread.go(fuel: Nat, +i: U32, +k: Nat, prev: List<&2, String>) -> List<&2, Fold.InMsg>:
  match fuel:
    case 0n:
      []
    case 1n+f:
      +lines = body(i, k, prev)
      Fold.InMsg{i, lines, False{}} <> thread.go(f, (i + 1 : U32), k, lines)

def elided_pin(es: List<&2, Fold.Elided>) -> String:
  match es:
    case Nil{}:
      "-"
    case Fold.Elided{uid, lines} <> _:
      U32.show(uid) ++ ":" ++ U32.show(lines)

def show_out(o: Fold.OutMsg) -> String:
  Fold.OutMsg{uid, text, elided, unmatched} = o
  U32.show(uid) ++ " " ++ elided_pin(elided) ++ " " ++ Bool.show(unmatched) ++ " " ++
    U32.show(C.utf8_len(text))

def show_all(os: List<&2, Fold.OutMsg>) -> List<&2, String>:
  match os:
    case Nil{}:
      []
    case o <> t:
      show_out(o) <> show_all(t)

def number(s: String) -> Nat:
  U32.to_nat(Maybe.default(&2, U32, U32.read(s), 0))

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> n <> k <> _:
      IO.print(String.join(show_all(Fold.condense(thread.go(number(n), 1, number(k), []))), "\n"))
    case _:
      IO.print("usage: thread-dedupe-cost MESSAGES NEW_LINES")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
