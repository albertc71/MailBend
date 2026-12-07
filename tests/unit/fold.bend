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

# Client fixtures: the reply shapes each client writes, folded as a person
# reading the thread expects, with the wire lines still recoverable.

def apple_mail() -> List<&2, String>:
  ["Sounds good, see you then.", "", "Sent from my iPhone", "",
    "> On 4 Dec 2026, at 09:12, Ada Lovelace <ada@example.com> wrote:", ">",
    "> Are we still on for Friday?"]

def apple_forward() -> List<&2, String>:
  ["FYI", "", "Begin forwarded message:", "", "From: Ada Lovelace <ada@example.com>",
    "Subject: Budget", "Date: 4 December 2026 at 09:12:00 GMT",
    "To: Grace Hopper <grace@example.com>", "", "Can you approve the budget?"]

def outlook() -> List<&2, String>:
  ["Thanks, approved.", "", "________________________________",
    "From: Ada Lovelace <ada@example.com>", "Sent: Friday, December 4, 2026 9:12 AM",
    "To: Grace Hopper <grace@example.com>", "Subject: Budget", "",
    "Can you approve the budget?"]

def outlook_original() -> List<&2, String>:
  ["Approved.", "", "-----Original Message-----", "From: Ada Lovelace <ada@example.com>",
    "Sent: Friday, December 4, 2026 9:12 AM", "Subject: Budget", "",
    "Can you approve the budget?"]

def from_in_body() -> List<&2, String>:
  ["Who sent this?", "From: the address on the invoice", "Thanks for checking"]

def gmail() -> List<&2, String>:
  ["Yes, Friday works.", "", "On Fri, Dec 4, 2026 at 9:12 AM Ada Lovelace <ada@example.com>",
    "wrote:", "", "> Are we still on for Friday?", ">", "> --", "> Ada"]

def french() -> List<&2, String>:
  ["D'accord.", "", "Le ven. 4 déc. 2026 à 09:12, Ada Lovelace <ada@example.com> a écrit :",
    "> On se voit vendredi ?"]

def german() -> List<&2, String>:
  ["Passt.", "", "Am Fr., 4. Dez. 2026 um 09:12 Uhr schrieb Ada Lovelace <ada@example.com>:",
    "> Bleibt es bei Freitag?", "", "Mit freundlichen Grüßen", "Grace"]

def chinese() -> List<&2, String>:
  ["好的。", "", "Ada Lovelace <ada@example.com> 于2026年12月4日周五 09:12写道：",
    "> 周五还见面吗？"]

def quote_only() -> List<&2, String>:
  ["> On Fri, Dec 4, 2026 at 9:12 AM Ada Lovelace wrote:", "> Are we still on for Friday?"]

def round_trips(+lines: List<&2, String>) -> Bool:
  +wire = joined(lines)
  String.eq(joined(Fold.reconstruct(lines, False{}, False{})), wire)

def client(lines: List<&2, String>) -> IO(Unit):
  +ls = lines
  do IO<Unit>:
    IO.print(Bool.show(round_trips(ls)))
    IO.print(Fold.show_project(ls, False{}, False{}))

# A third message quotes a line the second message had already elided. The
# elision names the first message, where that line was kept.
def three_messages() -> List<&2, Fold.InMsg>:
  [Fold.InMsg{1, ["Hi", "quoted line"], False{}},
    Fold.InMsg{2, ["> quoted line", "new line"], False{}},
    Fold.InMsg{3, ["> > quoted line", "> new line", "reply"], False{}}]

def third(xs: List<&2, Fold.OutMsg>) -> Fold.OutMsg:
  match xs:
    case _ <> _ <> o <> _:
      o
    case _:
      Fold.OutMsg{0, "", [], False{}}

def main() -> IO(Unit):
  +out = second(Fold.condense(thread_sample()))
  +last = third(Fold.condense(three_messages()))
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
    client(apple_mail())
    client(apple_forward())
    client(outlook())
    client(outlook_original())
    client(from_in_body())
    client(gmail())
    client(french())
    client(german())
    client(chinese())
    client(quote_only())
    IO.print(out_text(last))
    IO.print(elided_pin(last))

#|True
#|True
#|True
#|True
#|True
#|1:1
#|True
#|Sounds good, see you then.||#signature:3:3:19|quote:5:5:64|quote:6:6:1|quote:7:7:29
#|True
#|FYI||||Can you approve the budget?#forward_header:3:3:24|forward_header:5:5:36|forward_header:6:6:15|forward_header:7:7:37|forward_header:8:8:36
#|True
#|Thanks, approved.|||Can you approve the budget?#forward_header:3:3:32|forward_header:4:4:36|forward_header:5:5:38|forward_header:6:6:36|forward_header:7:7:15
#|True
#|Approved.|||Can you approve the budget?#forward_header:3:3:26|forward_header:4:4:36|forward_header:5:5:38|forward_header:6:6:15
#|True
#|Who sent this?|From: the address on the invoice|Thanks for checking#
#|True
#|Yes, Friday works.||#attribution:3:3:61|attribution:4:4:6|quote:6:6:29|quote:7:7:1|quote:8:8:4|quote:9:9:5
#|True
#|D'accord.|#attribution:3:3:72|quote:4:4:23
#|True
#|Passt.||#attribution:3:3:73|quote:4:4:24|signature:6:6:25|signature:7:7:5
#|True
#|好的。|#attribution:3:3:71|quote:4:4:23
#|True
#|> On Fri, Dec 4, 2026 at 9:12 AM Ada Lovelace wrote:|> Are we still on for Friday?#
#|reply
#|1:2
