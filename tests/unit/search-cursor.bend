# Continuations are exact, bounded and tied to a folder, query and incarnation.

import Base
import ../../src/json.bend as J
import ../../src/search-cursor.bend as SC
import ../../src/search-query.bend as Query
import ../../src/ops.bend as Ops
import ../../src/imap.bend as I

def result(r: SC.ResultCursor()) -> String:
  match r:
    case Done{SC.Start{}}:
      "start"
    case Done{SC.Continue{v, b}}:
      U32.show(v) ++ ":" ++ U32.show(b)
    case Fail{m}:
      "invalid"

def parse(s: String) -> String:
  result(SC.read(Some{J.str(s)}, "[\"INBOX\",\"ALL\"]"))

def nums(xs: List<&2, U32>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case h <> t:
      J.num(h) <> nums(t)

def query_output(r: Query.Keys()) -> String:
  match r:
    case Done{keys}:
      J.show(J.str(I.search_args(keys)))
    case Fail{m}:
      m

def group_valid(checked: Query.GroupCheck()) -> Bool:
  match checked:
    case Done{_}:
      True{}
    case Fail{_}:
      False{}

def resume_query(compiled: Query.Keys(), token: String) -> String:
  match compiled:
    case Done{keys}:
      result(SC.read(Some{J.str(token)}, SC.binding("INBOX", I.search_args(keys))))
    case Fail{m}:
      m

def or_cursor() -> String:
  binding = SC.binding("INBOX", I.search_args([Query.disjunction([
    I.KFrom{"a"}, I.KAnd{I.KFrom{"b"}, I.KSubject{"b"}}, I.KNot{I.KOr{I.KFrom{"c"}, I.KFrom{"d"}}}
  ])]))
  resume_query(Query.compile("(from:a OR (from:b subject:b)) OR NOT (from:c OR from:d)"),
    SC.token(binding, 7, 2))

def fuzz_text(n: Nat, +seed: U32, out: String) -> String:
  match n:
    case 0n:
      out
    case 1n+rest:
      +next = (1664525 * seed + 1013904223 : U32)
      at = U32.to_nat((next % 11 : U32))
      c = String.take(String.drop("(:-)\\\"x 07?", at), 1n)
      fuzz_text(rest, next, c ++ out)

def fuzz_result(r: Query.Keys()) -> Bool:
  match r:
    case Done{_ <> _}:
      True{}
    case Fail{m}:
      String.starts_with(m, "query at position ")
    case _:
      False{}

def fuzz_queries(n: Nat, +seed: U32) -> Bool:
  match n:
    case 0n:
      True{}
    case 1n+rest:
      sample = fuzz_text(U32.to_nat((seed % 24 : U32)), seed, "(from:alice OR body:\"")
      fuzz_result(Query.compile(sample ++ "\")")) &&
        fuzz_queries(rest, (22695477 * seed + 1 : U32))

def main() -> IO(Unit):
  +binding = SC.binding("INBOX", "ALL")
  +oversized = String.join(List.replicate(String, 4001n, "x"), "")
  do IO<Unit>:
    IO.print(result(SC.read(None{}, oversized)))
    IO.print(result(SC.read(Some{J.str(SC.token(oversized, 7, 2))}, oversized)))
    IO.print(result(SC.read(None{}, binding)))
    IO.print(parse(SC.token(binding, 7, 4294967295)))
    IO.print(parse("s1:7:2:[\"INBOX\",\"ALL\"]"))
    IO.print(parse("s1:7:1:[\"INBOX\",\"ALL\"]"))
    IO.print(parse("s1:0:2:[\"INBOX\",\"ALL\"]"))
    IO.print(parse("s1:7:4294967296:[\"INBOX\",\"ALL\"]"))
    IO.print(parse("s1:07:2:[\"INBOX\",\"ALL\"]"))
    IO.print(parse("s2:7:2:[\"INBOX\",\"ALL\"]"))
    IO.print(parse("s1:7:2:[\"Archive\",\"ALL\"]"))
    IO.print(parse("s1:7:2:[\"INBOX\",\"UNSEEN\"]"))
    IO.print(parse(""))
    IO.print(parse("s1:7:2:[\"INBOX\",\"ALL\"]junk"))
    IO.print(parse(String.join(List.replicate(String, 4097n, "x"), "")))
    IO.print(Bool.show(SC.fits("abc", 3n)) ++ " " ++ Bool.show(SC.fits("abcd", 3n)))
    IO.print(J.show(J.arr(nums(
      SC.eligible(SC.Continue{7, 4294967295}, [4294967295, 2, 1, 0])))))
    IO.print(J.show(SC.next(False{}, binding, 7, [1])))
    IO.print(J.show(SC.next(True{}, binding, 7, [9, 5])))
    IO.print(Bool.show(SC.same(SC.Continue{7, 2}, Some{8})))
    IO.print(Bool.show(SC.same(SC.Start{}, None{})))
    IO.print(J.show(J.str(I.script(Ops.plan_search_page("INBOX", [], SC.Continue{7, 2})))))
    IO.print(query_output(Query.compile("(from:alice OR from:bob) subject:\"Team update\" -is:answered")))
    IO.print(query_output(Query.compile("NOT (subject:café body:notes)")))
    IO.print(query_output(Query.compile("from:alice NOT NOT")))
    IO.print(query_output(Query.compile("is:unread OR )")))
    IO.print(query_output(Query.compile("larger:4294967296")))
    IO.print(query_output(Query.compile("sent_since:2026-02-29")))
    IO.print(query_output(Query.compile("sent_since:2024-02-29")))
    IO.print(query_output(Query.compile(String.join(List.replicate(String, 1025n, "x"), ""))))
    IO.print(J.show(J.str(I.search_args(Query.fallback_keys(
      [I.KNot{I.KOr{I.KYounger{604800}, I.KOlder{86400}}}], 691200)))))
    IO.print(Query.cutoff(100, 86400))
    IO.print("parser fuzz " ++ Bool.show(fuzz_queries(128n, 66)))
    IO.print(query_output(Done{Query.canonical([I.KAnd{I.KFrom{"alice"}, I.KSubject{"rent"}}])}))
    IO.print(Bool.show(group_valid(Query.check_group(
      J.obj([J.kv("from", J.str("alice")), J.kv("from", J.str("bob"))])))))
    IO.print(J.show(J.str(I.script(Ops.plan_search_within(
      "INBOX", [I.KSince{"1-Feb-2026"}], SC.Start{}, False{})))))
    IO.print(or_cursor())

#|start
#|invalid
#|start
#|7:4294967295
#|7:2
#|invalid
#|invalid
#|invalid
#|invalid
#|invalid
#|invalid
#|invalid
#|invalid
#|invalid
#|invalid
#|True False
#|[2,1]
#|null
#|"s1:7:5:[\"INBOX\",\"ALL\"]"
#|False
#|False
#|"a1 EXAMINE \"INBOX\"\r\n=EXPECT * OK [UIDVALIDITY 7]\r\na2 UID SEARCH ALL\r\n"
#|"SUBJECT \"Team update\" UNANSWERED OR FROM \"alice\" FROM \"bob\""
#|"CHARSET UTF-8 NOT (SUBJECT {5}\r\ncafé BODY \"notes\")"
#|query at position 19: expected a term
#|query at position 14: unexpected )
#|query at position 1: expected a non-negative 32-bit integer
#|query at position 1: expected a date like 2026-02-01
#|"SENTSINCE 29-Feb-2024"
#|query at position 1025: query exceeds 1024 characters
#|"NOT OR SINCE 2-Jan-1970 BEFORE 8-Jan-1970"
#|31-Dec-1969
#|parser fuzz True
#|"FROM \"alice\" SUBJECT \"rent\""
#|False
#|"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES !WITHIN\r\na2 EXAMINE \"INBOX\"\r\na3 UID SEARCH SINCE 1-Feb-2026\r\n"
#|7:2
