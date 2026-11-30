# Evidence for bounded refresh: absence needs a complete, strict SEARCH.

import Base
import ../../src/json.bend as J
import ../../src/imap.bend as I
import ../../src/tools.bend as T
import ../../src/policy.bend as Policy

def show(o: Policy.Out) -> String:
  match o:
    case Policy.Ok{j}:
      J.show(j)
    case Policy.Err{m}:
      "error " ++ m
    case Policy.Partial{j}:
      "partial " ++ J.show(j)

def base() -> String:
  "* OK [UIDVALIDITY 7] valid\r\na1 OK examined\r\n"

def fetch() -> String:
  "* 1 FETCH (UID 1 FLAGS (\\Seen))\r\na2 OK fetched\r\n"

def result(out: String, code: U32) -> String:
  show(T.refresh_proc(Policy.ProcOk{code, out, "failure"}, [1, 2], "INBOX", 7))

def request.put(r: T.Uids()) -> String:
  match r:
    case Done{us}:
      J.show(T.uids_json(us))
    case Fail{m}:
      "error " ++ m

def request(j: J.Json) -> String:
  request.put(T.refresh_request(j))

def delta.show(attempt: T.RefreshAttempt) -> String:
  match attempt:
    case T.RefreshAnswer{out}:
      show(out)
    case _:
      "unexpected fallback"

def delta.with_fetch(fetch: String, search: String) -> String:
  out = "* CAPABILITY IMAP4rev1 CONDSTORE\r\na1 OK capabilities\r\n" ++
    "* OK [UIDVALIDITY 7] valid\r\n* OK [HIGHESTMODSEQ 8] current\r\na2 OK examined\r\n" ++
    fetch ++ "\r\na3 OK fetched\r\n" ++ search ++ "\r\na4 OK searched\r\n"
  delta.show(T.refresh_delta_proc(Policy.ProcOk{0, out, ""}, I.Condstore{}, [1, 2], "INBOX", 7, "7"))

def delta.with_notice(notice: String, flags: String, search: String) -> String:
  delta.with_fetch(notice ++ "* 1 fEtCh (UID 1 MODSEQ (8) fLaGs (" ++ flags ++ "))", search)

def delta(flags: String, search: String) -> String:
  delta.with_notice("", flags, search)

def qresync(fetch: String) -> String:
  out = "* CAPABILITY IMAP4rev1 QRESYNC\r\na1 OK capabilities\r\n" ++
    "* ENABLED QRESYNC\r\na2 OK enabled\r\n" ++
    "* OK [UIDVALIDITY 7] valid\r\n* OK [HIGHESTMODSEQ 8] current\r\n" ++
    fetch ++ "\r\na3 OK examined\r\n"
  delta.show(T.refresh_delta_proc(Policy.ProcOk{0, out, ""}, I.Qresync{}, [1, 2], "INBOX", 7, "7"))

def no_attr_space() -> String:
  "* 1 FETCH (UID 1 MODSEQ (8) FLAGS())"

def no_fetch_space() -> String:
  "* 1 FETCH(UID 1 MODSEQ (8) FLAGS ()))"

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(request(J.obj([J.kv("uids", T.uids_json([3, 1, 3])), J.kv("uidvalidity", J.num(7))])))
    IO.print(request(J.obj([J.kv("uids", T.uids_json([])), J.kv("uidvalidity", J.num(7))])))
    IO.print(request(J.obj([J.kv("uids", T.uids_json([4294967295])),
      J.kv("uidvalidity", J.num(7))])))
    IO.print(request(J.obj([J.kv("uids", J.arr([J.JNum{"4294967296"}])),
      J.kv("uidvalidity", J.num(7))])))
    IO.print(request(J.obj([J.kv("uids", T.uids_json([0])), J.kv("uidvalidity", J.num(7))])))
    IO.print(request(J.obj([J.kv("uids", T.uids_json(List.replicate(U32, 101n, 1))),
      J.kv("uidvalidity", J.num(7))])))
    IO.print(result(base() ++ "* 1 FETCH (UID 1 FLAGS ())\r\na2 OK fetched\r\n" ++
      "* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ "* 1 FETCH (UID 1 FLAGS ()\r\na2 OK fetched\r\n" ++
      "* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ "* 1 FETCH (UID 1 FLAGS NIL)\r\na2 OK fetched\r\n" ++
      "* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ "* 1 FETCH (UID 1 FLAGS (()))\r\na2 OK fetched\r\n" ++
      "* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH 1 2\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "a3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH broken\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH 3\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH\r\n* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH\r\n", 6))
    IO.print(result(base() ++ fetch() ++ "* SEARCH\r\na3 NO failed\r\n", 5))
    IO.print(result("* OK [UIDVALIDITY 8] valid\r\na1 OK examined\r\n", 5))
    IO.print(result(base() ++ fetch() ++ "* SEARCH\r\n", 0))
    IO.print(result(base() ++ "* 1 FETCH (UID 1 MODSEQ (7))\r\na2 OK fetched\r\n" ++
      "* SEARCH 1\r\na3 OK searched\r\n", 0))
    IO.print(result(base() ++ fetch() ++ "* SEARCH 4294967296\r\na3 OK searched\r\n", 0))
    IO.print(delta("NIL", "* SEARCH 1"))
    IO.print(delta("folder[work", "* SEARCH 1"))
    IO.print(delta("\\Seen", "* sEaRcH 1"))
    IO.print(delta("\\Seen", "* sEaRcH"))
    IO.print(delta("\\rEcEnT \\Seen", "* SEARCH 1 2"))
    IO.print(delta.with_notice("* OK FETCH finished\r\n", "\\Seen", "* SEARCH 1"))
    IO.print(delta.show(T.refresh_delta_proc(
      Policy.ProcOk{4, "", "synthetic login refusal"}, I.Qresync{}, [1, 2], "INBOX", 7, "7")))
    IO.print(delta.show(T.refresh_delta_proc(Policy.ProcOk{5,
      "* CAPABILITY IMAP4rev1 QRESYNC CONDSTORE\r\na1 OK capabilities\r\na2 OK enable\r\n", ""},
      I.Qresync{}, [1, 2], "INBOX", 7, "7")))
    IO.print(delta.with_fetch("* 1 FETCH (UID 1 MODSEQ (8) FLAGS ()))", "* search 1"))
    IO.print(delta.with_fetch(no_attr_space(), "* search 1"))
    IO.print(delta.with_fetch(no_fetch_space(), "* search 1"))
    IO.print(qresync(no_attr_space()))
    IO.print(qresync(no_fetch_space()))

#|[1,3]
#|error "uids" must list at least one UID
#|[4294967295]
#|error "uids" must be an array of positive integer UIDs
#|error "uids" must be an array of positive integer UIDs
#|error mail_refresh takes at most 100 UIDs
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":[]}],"absent":[2],"unknown":[],"reason":""}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[2],"unknown":[1],"reason":""}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[2],"unknown":[1],"reason":""}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[2],"unknown":[1],"reason":""}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":["\\Seen"]}],"absent":[2],"unknown":[],"reason":""}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[{"uid":1,"flags":["\\Seen"]}],"absent":[],"unknown":[2],"reason":""}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[],"absent":[1,2],"unknown":[],"reason":""}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete SEARCH evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete SEARCH evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete SEARCH evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete SEARCH evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"mail server error: failure"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"the server rejected a command: a3 NO failed"}
#|{"folder":"INBOX","uidvalidity":8,"reset_required":true,"complete":false,"present":[],"absent":[],"unknown":[],"reason":"discard this mailbox's cached UIDs"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete protocol evidence"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[2],"unknown":[1],"reason":""}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete SEARCH evidence"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":["NIL"]}],"absent":[2],"unknown":[],"reason":"","highest_modseq":"8"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":["folder[work"]}],"absent":[2],"unknown":[],"reason":"","highest_modseq":"8"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":["\\Seen"]}],"absent":[2],"unknown":[],"reason":"","highest_modseq":"8"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[],"absent":[1,2],"unknown":[],"reason":"","highest_modseq":"8"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":["\\Seen"]}],"absent":[],"unknown":[],"reason":"","highest_modseq":"8"}
#|{"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":true,"present":[{"uid":1,"flags":["\\Seen"]}],"absent":[2],"unknown":[],"reason":"","highest_modseq":"8"}
#|partial {"folder":"INBOX","uidvalidity":null,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"authentication failed (check MAILBEND_EMAIL (or MAILBEND_LOGIN) and the app-specific password): synthetic login refusal"}
#|unexpected fallback
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete delta evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete delta evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete delta evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete delta evidence"}
#|partial {"folder":"INBOX","uidvalidity":7,"reset_required":false,"complete":false,"present":[],"absent":[],"unknown":[1,2],"reason":"incomplete delta evidence"}
