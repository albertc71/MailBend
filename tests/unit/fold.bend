# Folded ranges restore the original wire lines, and clean text drops them.

import Base
import ../../src/fold.bend as Fold

def joined(lines: List<&2, String>) -> String:
  String.join(lines, "\n")

def plain() -> List<&2, String>:
  ["Hello there", "> older", "-- ", "Ada"]

def flowed() -> List<&2, String>:
  ["Hello", "On Saturday, Ada ", "wrote:", "> older"]

def thread_sample() -> List<&2, Fold.InMsg>:
  [Fold.InMsg{1, ["Hello", "quoted line"], False{}},
    Fold.InMsg{2, ["> quoted line", "new"], False{}}]

def second(xs: List<&2, Fold.OutMsg>) -> Fold.OutMsg:
  match xs:
    case _ <> o <> _:
      o
    case o <> _:
      o
    case Nil{}:
      Fold.OutMsg{0, "", [], False{}}

def out_text(o: Fold.OutMsg) -> String:
  Fold.OutMsg{_, text, _, _} = o
  text

def elided_pin(o: Fold.OutMsg) -> String:
  Fold.OutMsg{_, _, elided, _} = o
  match elided:
    case Fold.Elided{uid, lines} <> _:
      U32.show(uid) ++ ":" ++ U32.show(lines)
    case Nil{}:
      "none"

def main() -> IO(Unit):
  +out = second(Fold.condense(thread_sample()))
  do IO<Unit>:
    IO.print(Bool.show(String.eq(joined(Fold.reconstruct(plain(), False{}, False{})),
      "Hello there\n> older\n-- \nAda")))
    IO.print(Bool.show(String.eq(Fold.shown_text(joined(plain()),
      Fold.project(plain(), False{}, False{})), "Hello there")))
    IO.print(Bool.show(String.eq(joined(Fold.reconstruct(flowed(), True{}, False{})),
      "Hello\nOn Saturday, Ada \nwrote:\n> older")))
    IO.print(Bool.show(String.eq(Fold.shown_text(joined(flowed()),
      Fold.project(flowed(), True{}, False{})), "Hello")))
    IO.print(Bool.show(String.eq(out_text(out), "new")))
    IO.print(elided_pin(out))

#|True
#|True
#|True
#|True
#|True
#|1:1
