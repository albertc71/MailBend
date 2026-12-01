# Selected reads reject stale identity, changed metadata and incomplete bytes.

import Base
import ../../src/imap.bend as I
import ../../src/policy.bend as Policy
import ../../src/sections.bend as P
import ../../src/tools.bend as T
import ../../src/jev.bend as Jev

def part() -> P.Part:
  P.Part{[1], "text/plain", "", "7bit", 5}

def transcript(uidv: U32, uid: U32, size: U32, origin: U32, +body: String) -> String:
  "* OK [UIDVALIDITY " ++ U32.show(uidv) ++ "] ok\r\n" ++
  "* 1 FETCH (UID " ++ U32.show(uid) ++
  " BODYSTRUCTURE (\"TEXT\" \"PLAIN\" NIL NIL NIL \"7BIT\" " ++
  U32.show(size) ++ " 1) BODY[1]<" ++ U32.show(origin) ++ "> {" ++
  Nat.show(String.length(body)) ++ "}\r\n" ++ body ++ ")\r\na1 OK done\r\n"

def show(r: Result<&2, &2, Policy.ToolError, String>) -> String:
  match r:
    case Done{s}:
      s
    case Fail{why}:
      "error"

def read(raw: String) -> String:
  show(T.part_bytes(Done{I.frame(raw)}, 7, 9, part(), 1024))

def annotation(+t: Jev.Text) -> String:
  +text = Jev.text_shown(t)
  Bool.pick(String, Jev.is_complete(Jev.text_whole(t)), "unexpected complete message",
    "partial " ++ Bool.show(String.contains(text, "hello")) ++ " " ++
      Bool.show(String.contains(text, "message incomplete")) ++ " " ++
      Bool.show(String.contains(text, "text decoding unsupported")))

def selected_annotation(s: T.Shown) -> String:
  match s:
    case T.Selected{_, Jev.Fetched{_, text, _}, _}:
      annotation(text)
    case _:
      "missing selected text"

def selected(p: P.Part) -> String:
  msg : I.Msg = I.Msg{7, [], "", 5, "", "", I.VNil{}}
  selected_annotation(T.part_get.shown(Done{T.SectionBytes{"hello", True{}}}, [msg], p, "INBOX", 7, 9))

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(read(transcript(9, 7, 5, 0, "hello")))
    IO.print(read(transcript(8, 7, 5, 0, "hello")))
    IO.print(read(transcript(9, 8, 5, 0, "hello")))
    IO.print(read(transcript(9, 7, 6, 0, "hello")))
    IO.print(read(transcript(9, 7, 5, 1, "hello")))
    IO.print(read(transcript(9, 7, 5, 0, "hell")))
    IO.print(read("* 1 FETCH (UID 7 FLAGS ())\r\n" ++ transcript(9, 7, 5, 0, "hello")))
    IO.print(selected(part()))
    IO.print(selected(P.Part{[1], "text/plain", "attachment", "7bit", 5}))
    IO.print(selected(P.Part{[1], "application/octet-stream", "attachment", "binary", 5}))
    IO.print(selected(P.Part{[1], "text/plain; charset=x-unknown", "", "7bit", 5}))

#|hello
#|error
#|error
#|error
#|error
#|error
#|hello
#|partial True True False
#|partial True True False
#|partial False False False
#|partial True True True
