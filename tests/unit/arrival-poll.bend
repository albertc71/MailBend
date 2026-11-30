import Base
import ../../src/arrival-poll.bend as Poll
import ../../src/json.bend as J
import ../../src/policy.bend as Policy

def observed(capability: String, listing: String) -> Poll.ResultRows:
  Poll.result(Policy.ProcOk{0, "* CAPABILITY IMAP4rev1 LIST-STATUS\r\n" ++ capability ++
    "a1 OK done\r\n* LIST () \"/\" INBOX\r\n" ++
    "* STATUS INBOX (MESSAGES 0 UNSEEN 0 UIDNEXT 1 UIDVALIDITY 7)\r\n" ++ listing ++
    "a2 OK done\r\n", ""}, True{}, [Poll.Checkpoint{"INBOX", 1, 7}])

def fallback(extra: String) -> Bool:
  Poll.should_fallback(Policy.ProcOk{5, "* CAPABILITY IMAP4rev1\r\n" ++ extra ++ "a1 OK done\r\n", ""})

def rejected(out: Poll.ResultRows) -> Bool:
  match out:
    case Poll.ResultRows{row <> Nil{}, False{}}:
      String.eq(J.show(row), "{\"folder\":\"INBOX\",\"state\":\"unknown\",\"reason\":\"invalid_response\"}")
    case _:
      False{}

def rejected_line(capability: Bool, +line: String) -> Bool:
  match capability:
    case True{}:
      rejected(observed(line, "")) && Bool.not(fallback(line))
    case False{}:
      rejected(observed("", line))

def separators(+prefix: String, +name: String, +body: String, seps: List<&2, String>) -> String:
  match seps:
    case Nil{}:
      ""
    case +sep <> tail:
      +capability = String.eq(name, "CAPABILITY")
      argument = Bool.pick(String, capability && String.is_empty(sep), "(LIST-STATUS)", body)
      +line = "* " ++ prefix ++ name ++ sep ++ argument
      Bool.pick(String, rejected_line(capability, line ++ "\r\n"), "", line ++ ";") ++
        separators(prefix, name, body, tail)

def names(+prefix: String, +seps: List<&2, String>) -> String:
  separators(prefix, "STATUS", "\"INBOX\" (MESSAGES 1 UNSEEN 1 UIDNEXT 2 UIDVALIDITY 7)", seps) ++
  separators(prefix, "LIST", "() \"/\" Archive", seps) ++
  separators(prefix, "CAPABILITY", "IMAP4rev1 LIST-STATUS", seps)

def numbered(prefixes: List<&2, String>) -> String:
  match prefixes:
    case Nil{}:
      ""
    case prefix <> tail:
      names(prefix, [" ", "  ", "\t", ""]) ++ numbered(tail)

def accepted_name(label: String, capability: Bool, line: String) -> String:
  Bool.pick(String, rejected_line(capability, line), "", label ++ ";")

def non_atom_names(+name: String, +arg: String, +capability: Bool) -> String:
  accepted_name("quoted " ++ name, capability, "* \"" ++ name ++ "\" " ++ arg ++ "\r\n") ++
  accepted_name("empty " ++ name, capability, "* \r\n") ++
  accepted_name("literal " ++ name, capability,
    "* {" ++ Nat.show(String.length(name)) ++ "}\r\n" ++ name ++ " " ++ arg ++ "\r\n")

def complete(out: Poll.ResultRows) -> Bool:
  Poll.ResultRows{_, done} = out
  done

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print("Malformed lines accepted: [" ++
      names("", ["  ", "\t"]) ++ numbered(["0 ", "01 ", "1 ", "1", "1 1 "]) ++ "]")
    IO.print(Bool.show(rejected_line(True{}, "* CAPABILITY(LIST-STATUS)\r\n")))
    IO.print(Bool.show(rejected_line(False{},
      "* 0 STATUS INBOX (MESSAGES 1 UNSEEN 1 UIDNEXT 2 UIDVALIDITY 7)\r\n")))
    IO.print(Bool.show(Bool.not(Poll.should_fallback(Policy.ProcOk{5,
      "* CAPABILITY IMAP4rev1\r\na1 OK done\r\n* CAPABILITY IMAP4rev1 LIST-STATUS\r\n", ""}))))
    IO.print(Bool.show(fallback("")))
    IO.print(Bool.show(complete(observed("", "* 0 EXISTS\r\n* XNOTICE STATUS\r\n"))))
    IO.print("Non-atom names accepted: [" ++
      non_atom_names("STATUS", "INBOX (MESSAGES 1 UNSEEN 1 UIDNEXT 2 UIDVALIDITY 7)", False{}) ++
      non_atom_names("LIST", "() \"/\" Archive", False{}) ++
      non_atom_names("CAPABILITY", "LIST-STATUS", True{}) ++ "]")
    IO.print(Bool.show(rejected_line(False{},
      "* \"STATUS\" INBOX (MESSAGES 1 UNSEEN 1 UIDNEXT 2 UIDVALIDITY 7)\r\n")))
    IO.print(Bool.show(Bool.not(fallback("* \"CAPABILITY\" LIST-STATUS\r\n"))))
    IO.print(Bool.show(rejected_line(True{}, "* XNOTICE] CAPABILITY\r\n")))
    IO.print(Bool.show(rejected_line(True{}, "* 1 XNOTICE] CAPABILITY\r\n")))

#|Malformed lines accepted: []
#|True
#|True
#|True
#|True
#|True
#|Non-atom names accepted: []
#|True
#|True
#|True
#|True
