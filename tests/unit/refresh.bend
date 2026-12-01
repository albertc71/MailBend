# Evidence for bounded refresh: absence needs a complete, strict SEARCH.

import Base
import ../../src/codec.bend as C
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
    case Policy.CodedErr{e}:
      "error " ++ Policy.error_message(e)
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

def fetch_mutations.drop(c: Char, line: String, rest: List<&2, String>) -> List<&2, String>:
  match c:
    case ' ':
      line <> rest
    case '(':
      line <> rest
    case ')':
      line <> rest
    case _:
      rest

# The flag lists use single-character names and a leading backslash to prevent
# delimiter edits from making a different valid list. Inserting a space next
# to a space doubles it.
def fetch_mutations.add(+prefix: String, +rest: String) -> List<&2, String>:
  [prefix ++ " " ++ rest, prefix ++ "(" ++ rest, prefix ++ ")" ++ rest, prefix ++ "]" ++ rest]

def fetch_mutations(rest: String, +prefix: String) -> List<&2, String>:
  match rest:
    case SNil{}:
      fetch_mutations.add(prefix, "")
    case SCon{+c, +tail}:
      next = fetch_mutations(tail, prefix ++ SCon{c, SNil{}})
      List.append(&2, String, fetch_mutations.add(prefix, SCon{c, tail}),
        fetch_mutations.drop(c, prefix ++ tail, next))

def delta_expected.present(present: String, absent: String) -> String:
  "{\"folder\":\"INBOX\",\"uidvalidity\":7,\"reset_required\":false,\"complete\":true," ++
    "\"present\":" ++ present ++ ",\"absent\":" ++ absent ++
    ",\"unknown\":[],\"reason\":\"\",\"highest_modseq\":\"8\"}"

def delta_expected(flags: String, absent: String) -> String:
  delta_expected.present("[{\"uid\":1,\"flags\":" ++ flags ++ "}]", absent)

def delta_incomplete() -> String:
  "partial {\"folder\":\"INBOX\",\"uidvalidity\":7,\"reset_required\":false,\"complete\":false," ++
    "\"present\":[],\"absent\":[],\"unknown\":[1,2],\"reason\":\"incomplete delta evidence\"}"

def fetch_failures(lines: List<&2, String>, +cond: String, +qres: String) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case +line <> rest:
      bad = Bool.not(String.eq(delta.with_fetch(line, "* search 1"), cond) &&
        String.eq(qresync(line), qres))
      List.filter.put(String, "[" ++ line ++ "]", fetch_failures(rest, cond, qres), bad)

def fetch_table.report(bad: List<&2, String>) -> String:
  match bad:
    case Nil{}:
      "ok"
    case _:
      String.join(bad, " ")

def fetch_table(+seed: String, +flags: String) -> String:
  # Mutate the FETCH value grammar. The response table checks the wrapper,
  # where a mutation can instead produce a different response name.
  +malformed = fetch_mutations(String.drop(seed, 11n), String.take(seed, 11n))
  bad = List.append(&2, String,
    fetch_failures([seed, String.to_lower(seed)], delta_expected(flags, "[2]"), delta_expected(flags, "[]")),
    fetch_failures(malformed, delta_incomplete(), delta_incomplete()))
  "FETCH grammar " ++ Nat.show((2n + List.length(&2, String, malformed) : Nat)) ++
    ": " ++ fetch_table.report(bad)

def fetch_other_attributes() -> String:
  valid : List<&2, String> = [
    "* 1 FETCH (UID 1 BODY[HEADER.FIELDS (SUBJECT)] \"quoted )\" X (NIL (2)) MODSEQ (8) FLAGS ())"]
  invalid : List<&2, String> = [
    "* 1 FETCH (UID 1 X (NIL (2) MODSEQ (8) FLAGS ())",
    "* 1 FETCH (UID 1 X \"value\"MODSEQ (8) FLAGS ())",
    "* 1 FETCH (UID 1 X  (NIL (2)) MODSEQ (8) FLAGS ())",
    "* 1 FETCH (UID 1 MODSEQ (9223372036854775808) FLAGS ())",
    "* 1 FETCH (UID 1 MODSEQ (\"8\") FLAGS ())",
    "* 1 FETCH (UID 1 MODSEQ (0) FLAGS ())",
    "* 1 FETCH (UID 1 MODSEQ (8) FLAGS (\"NIL\"))"]
  fetch_table.report(List.append(&2, String,
    fetch_failures(valid, delta_expected("[]", "[2]"), delta_expected("[]", "[]")),
    fetch_failures(invalid, delta_incomplete(), delta_incomplete())))

def fetch_name_forms(verbs: List<&2, String>) -> List<&2, String>:
  match verbs:
    case Nil{}:
      []
    case +verb <> rest:
      +items : String = " (UID 1 MODSEQ (8) FLAGS ())"
      ("* " ++ verb ++ items) <>
        ("* " ++ verb ++ " 1" ++ items) <>
        fetch_name_forms(rest)

def fetch_value_forms() -> String:
  +tail : String = " UID 1 MODSEQ (8) FLAGS ())"
  bad : List<&2, String> = [
    "* 1 FETCH (RFC822.SIZE 0] UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (RFC822.SIZE NIL UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (X (0] NIL) UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (X (0(NIL)) UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (BODY[]wrong \"x\" UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (BODY[BOGUS] \"x\" UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (BINARY.SIZE[HEADER] 42" ++ tail,
    "* 1 FETCH (BINARY.SIZE[1]<0> 42" ++ tail,
    "* 1 FETCH (BINARY.SIZE[1] NIL" ++ tail,
    "* 1 FETCH (X (\\)" ++ tail,
    "* 1 FETCH (BODY[]<oops> \"x\" UID 1 MODSEQ (8) FLAGS ())"]
  good : List<&2, String> = [
    "* X-UNKNOWN FETCH\r\n* STATUS FETCH (MESSAGES 1)\r\n* 1 FETCH (BODY[] {1}\r\nx" ++ tail,
    "* 1 FETCH (BODY[1.HEADER.FIELDS.NOT (SUBJECT)]<0> {1}\r\n)" ++ tail,
    "* 1 FETCH (BINARY.SIZE[1] 42" ++ tail,
    "* 1 FETCH (BINARY.SIZE[1.2] 42 BINARY.SIZE[] 0" ++ tail,
    "* 1 FETCH (X-GM-LABELS (\\Inbox)" ++ tail,
    "* 1 FETCH (X ((a)(b))" ++ tail,
    "* 1 FETCH (X (NIL (atom {3}\r\n[)) \"a\\\"b\")) UID 1 MODSEQ (8) FLAGS ())",
    "* 1 FETCH (UID 1 MODSEQ (8) FLAGS () BODY[] {2}\r\nx))"]
  fetch_table.report(List.append(&2, String,
    fetch_failures(bad, delta_incomplete(), delta_incomplete()),
    fetch_failures(good, delta_expected("[]", "[2]"), delta_expected("[]", "[]"))))

# A reference for the generated subset of RFC 3501 section 9, RFC 3516
# section 7 and RFC 7162 section 7. It uses token lengths, decimal comparison
# and delimiter splits and calls no production lexer or parser.
def reference.atom_char(+c: Char) -> Bool:
  (C.u(c) >= 33 : U32) && (C.u(c) <= 126 : U32) &&
    Bool.not(String.contains("(){%*\"\\]", SCon{c, SNil{}}))

def reference.atom_length(s: String) -> Nat:
  match s:
    case SNil{}:
      0n
    case SCon{c, rest}:
      Bool.pick(Nat, reference.atom_char(c), (1n + reference.atom_length(rest) : Nat), 0n)

def reference.atom(+s: String) -> Bool:
  Bool.not(String.is_empty(s)) && List.all(~&2, ~Char, ~(c => reference.atom_char(c)), String.to_list(s))

def reference.number(+s: String) -> Bool:
  +len = String.length(s)
  Bool.not(String.is_empty(s)) && List.all(~&2, ~Char, ~(c => Char.is_digit(c)), String.to_list(s)) &&
    ((len < 10n : Nat) || (Nat.is_eq(len, 10n) && String.is_le(s, "4294967295")))

def reference.nz(+s: String) -> Bool:
  reference.number(s) && Bool.not(String.starts_with(s, "0"))

def reference.range(parts: List<&2, String>) -> Bool:
  match parts:
    case a <> Nil{}:
      reference.nz(a)
    case a <> b <> Nil{}:
      reference.nz(a) && reference.nz(b)
    case _:
      False{}

def reference.uid_set(s: String) -> Bool:
  List.all(~&2, ~String, ~(range => reference.range(String.split(range, ':'))), String.split(s, ','))

def reference.origin(parts: List<&2, String>) -> Bool:
  match parts:
    case n <> "" <> Nil{}:
      reference.number(n)
    case _:
      False{}

def reference.section(+s: String) -> Bool:
  String.is_empty(s) || String.eq(s, "TEXT") ||
    List.all(~&2, ~String, ~(s => reference.nz(s)), String.split(s, '.'))

def reference.evidence_atom(atom: String) -> Bool:
  match atom:
    case "UID":
      True{}
    case "FLAGS":
      True{}
    case "MODSEQ":
      True{}
    case _:
      False{}

def reference.section_key(+atom: String, tail: List<&2, String>) -> Bool:
  match tail:
    case section <> "" <> Nil{}:
      reference.atom(atom) && Bool.not(reference.evidence_atom(atom)) && reference.section(section)
    case _:
      False{}

def reference.key_base(parts: List<&2, String>) -> Bool:
  match parts:
    case atom <> Nil{}:
      reference.atom(atom)
    case atom <> section <> Nil{}:
      reference.section_key(atom, String.split(section, ']'))
    case _:
      False{}

def reference.key(parts: List<&2, String>) -> Bool:
  match parts:
    case base <> Nil{}:
      reference.key_base(String.split(base, '['))
    case +base <> origin <> Nil{}:
      Bool.not(reference.evidence_atom(base)) && reference.key_base(String.split(base, '[')) &&
        reference.origin(String.split(origin, '>'))
    case _:
      False{}

# These are the complete values used by the item generator. The earlier
# value table exercises quoted escapes, lists and literals.
def reference.value(value: String, binary: Bool) -> Bool:
  match value binary:
    case "\"a\")" _:
      True{}
    case "42)" False{}:
      True{}
    case "(\\Inbox))" False{}:
      True{}
    case "((a)(b)))" False{}:
      True{}
    case "nil)" _:
      True{}
    case "{1}\r\na)" _:
      True{}
    case "~{1}\r\na)" _:
      True{}
    case _ _:
      False{}

def reference.item(parts: List<&2, String>) -> Bool:
  match parts:
    case key <> value <> Nil{}:
      +upper = String.to_upper(key)
      reference.key(String.split(upper, '<')) &&
        reference.value(value, String.starts_with(upper, "BINARY["))
    case _:
      False{}
def reference.fetch.items(rest: String, prefix_ok: Bool) -> Bool:
  match rest prefix_ok:
    case SCon{')', SNil{}} True{}:
      True{}
    case SCon{' ', extra} True{}:
      reference.item(String.split(extra, ' '))
    case _ _:
      False{}

def reference.fetch(+suffix: String) -> Bool:
  +prefix : String = " (UID 1 MODSEQ (8) FLAGS ()"
  reference.fetch.items(String.drop(suffix, String.length(prefix)), String.starts_with(suffix, prefix))

def reference.vanished.uids(earlier: Bool, spaced: Bool, suffix: String) -> Bool:
  match earlier spaced:
    case True{} _:
      reference.uid_set(String.drop(suffix, 11n))
    case False{} True{}:
      reference.uid_set(String.drop(suffix, 1n))
    case _ _:
      False{}

def reference.vanished(+suffix: String) -> Bool:
  reference.vanished.uids(String.starts_with(suffix, " (EARLIER) "), String.starts_with(suffix, " "), suffix)
type ReferenceEffect is Data:
  ReferenceFetch{}
  ReferenceVanished{}
  ReferenceIgnore{}
  ReferenceIncomplete{}

def reference.named(name: String, numbered: Bool, suffix: String) -> ReferenceEffect:
  match name:
    case "FETCH":
      Bool.pick(ReferenceEffect, numbered && reference.fetch(suffix),
        ReferenceFetch{}, ReferenceIncomplete{})
    case "VANISHED":
      Bool.pick(ReferenceEffect, Bool.not(numbered) && reference.vanished(suffix),
        ReferenceVanished{}, ReferenceIncomplete{})
    case _:
      ReferenceIgnore{}

def reference.numbered(+name: String, suffix: String, valid: Bool) -> ReferenceEffect:
  match name:
    case "EXISTS":
      ReferenceIgnore{}
    case "RECENT":
      ReferenceIgnore{}
    case "EXPUNGE":
      ReferenceIgnore{}
    case _:
      Bool.pick(ReferenceEffect, valid,
        reference.named(name, True{}, suffix), ReferenceIncomplete{})

def reference.starts_digit(s: String) -> Bool:
  match s:
    case SCon{c, _}:
      Char.is_digit(c)
    case SNil{}:
      False{}

def reference.sequence.name(+rest: String, +length: Nat, valid: Bool) -> ReferenceEffect:
  reference.numbered(String.to_upper(String.take(rest, length)), String.drop(rest, length),
    valid && (length > 0n : Nat) && Bool.not(reference.starts_digit(rest)))

def reference.sequence(sequence: String, +suffix: String, unpadded: Bool) -> ReferenceEffect:
  +rest = String.trim_start(suffix)
  reference.sequence.name(rest, reference.atom_length(rest),
    reference.nz(sequence) && unpadded && String.eq(suffix, " " ++ rest))

def reference.response.body(+body: String, first: Bool, unpadded: Bool, +length: Nat) -> ReferenceEffect:
  match first unpadded:
    case True{} _:
      reference.sequence(String.take(body, length), String.drop(body, length), unpadded)
    case False{} True{}:
      reference.named(String.to_upper(String.take(body, length)), False{}, String.drop(body, length))
    case False{} False{}:
      ReferenceIncomplete{}

def reference.response(line: String) -> ReferenceEffect:
  match line:
    case SCon{'*', SCon{' ', +raw}}:
      +body = String.trim_start(raw)
      reference.response.body(body, reference.starts_digit(body), String.eq(raw, body), reference.atom_length(body))
    case _:
      ReferenceIncomplete{}

def reference.expected(effect: ReferenceEffect, qres: Bool) -> String:
  match effect qres:
    case ReferenceFetch{} _:
      delta_expected("[]", "[]")
    case ReferenceVanished{} True{}:
      delta_expected.present("[]", "[2]")
    case ReferenceIncomplete{} _:
      delta_incomplete()
    case _ _:
      delta_expected.present("[]", "[]")

def reference.failures(lines: List<&2, String>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case +line <> rest:
      +effect = reference.response(line)
      bad = Bool.not(String.eq(qresync(line), reference.expected(effect, True{})) &&
        String.eq(delta.with_fetch(line, "* search 1 2"), reference.expected(effect, False{})))
      List.filter.put(String, "[" ++ line ++ "]", reference.failures(rest), bad)

def response_mutations.separators(+prefix: String, +body: String, separators: List<&2, String>)
  -> List<&2, String>:
  match separators:
    case Nil{}:
      []
    case sep <> rest:
      (prefix ++ sep ++ body) <> response_mutations.separators(prefix, body, rest)

def response_mutations.prefixed(+name: String, +body: String, prefixes: List<&2, String>)
  -> List<&2, String>:
  match prefixes:
    case Nil{}:
      []
    case prefix <> rest:
      List.append(&2, String,
        response_mutations.separators("* " ++ prefix ++ name, body, [" ", "\t", "  ", ""]),
        response_mutations.prefixed(name, body, rest))

# Cross each seed with sequence slots and separators instead of pinning the
# expected outcomes to individual spellings.
def response_mutations(+name: String, bodies: List<&2, String>) -> List<&2, String>:
  match bodies:
    case Nil{}:
      []
    case body <> rest:
      List.append(&2, String, response_mutations.prefixed(name, body,
        ["1 ", "4294967295 ", "0 ", "01 ", "4294967296 ", "1", "1 1 ", "1\t", "1  ", " 1 ", ""]),
        response_mutations(name, rest))

def item_mutations(items: List<&2, String>) -> List<&2, String>:
  match items:
    case Nil{}:
      []
    case item <> rest:
      List.append(&2, String, response_mutations.prefixed("FETCH", "(UID 1 MODSEQ (8) FLAGS () " ++ item ++ ")",
        ["1 ", "01 ", "1\t", "1", ""]), item_mutations(rest))
def response_table() -> String:
  malformed : List<&2, String> = ["* 0 FETCH", "* 01 FETCH", "* 4294967296 FETCH",
    "* 0 FETCH (UID 1 MODSEQ (8) FLAGS (\\Seen))", "* 0 VANISHED 2",
    "* VANISHED\t1", "* VANISHED 2 ", "* VANISHED 2,", "* VANISHED 2::3",
    "* VANISHED 0", "* VANISHED 4294967296", "* VANISHED\t(EARLIER) 2",
    "* VANISHED  (EARLIER) 2", "* VANISHED ( EARLIER) 2"]
  matrix = List.concat(&2, String, [
    response_mutations("FETCH", ["(UID 1 MODSEQ (8) FLAGS ())", "(UID 1 MODSEQ (8) FLAGS())"]),
    response_mutations("VANISHED", ["2", "2,*", "(EARLIER) 2:3", "(EARLIER) 2:"]),
    response_mutations.separators("*", "VANISHED 2", [" ", "  ", " \t"]),
    response_mutations.separators("*", "VANISHED (EARLIER) 2", [" ", "  ", " \t"]),
    item_mutations(["BINARY[1] \"a\"", "BINARY[1] ~{1}\r\na", "BINARY.SIZE[1] 42", "BODY[1.2]<0> \"a\"",
      "BINARY[1] {1}\r\na", "BINARY[1]<0> nil", "binary[1]<0> ~{1}\r\na",
      "BINARY[1] ((a)(b))", "BINARY[1]<0> 42", "BINARY[1] atom", "BINARY[1] ~NIL",
      "FLAGS<0> (\\Inbox)", "UID[1] 42", "modseq<0> ((a)(b))",
      "BODY[TEXT]<4294967295> \"a\"", "X-TEST[1] 42", "X-TEST[1]<0> ((a)(b))",
      "X-TEST<0> 42", "X-GM-LABELS (\\Inbox)", "X ((a)(b))", "X[1 42", "X[01] 42",
      "X[1]<4294967296> 42", "BODY[]<oops> \"a\"", "X[1]42", "X[1]  42"]),
    ["* x1 FETCH", "* 1 XNOTICE FETCH", "* XNOTICE FETCH", "* OK FETCH", "* NO FETCH",
      "* BAD FETCH", "* X-1 FETCH", "* CAPABILITY IMAP4rev1", "* STATUS INBOX (MESSAGES 1)",
      "* 0 EXISTS", "* 0 RECENT", "* 1 EXPUNGE"]])
  fetch_table.report(List.append(&2, String, reference.failures(matrix),
    fetch_failures(malformed, delta_incomplete(), delta_incomplete())))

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
    IO.print(fetch_table("* 1 FETCH (UID 1 MODSEQ (8) FLAGS ())", "[]"))
    IO.print(fetch_table("* 2 FETCH (FLAGS (a \\b) MODSEQ (0008) UID 1)", "[\"a\",\"\\\\b\"]"))
    IO.print(fetch_table("* 3 FETCH (RFC822.SIZE 0 UID 1 MODSEQ (9223372036854775807) FLAGS (z))", "[\"z\"]"))
    IO.print(fetch_table("* 4 FETCH (UID 1 X (0 (a)) MODSEQ (8) FLAGS ())", "[]"))
    IO.print("FETCH value forms: " ++ fetch_other_attributes())
    IO.print("FETCH name forms: " ++ fetch_table.report(fetch_failures(
      fetch_name_forms(["FETCH", "fEtCh", "fetch"]), delta_incomplete(), delta_incomplete())))
    IO.print("FETCH skipped value forms: " ++ fetch_value_forms())
    IO.print("Response name and separator table: " ++ response_table())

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
#|FETCH grammar 120: ok
#|FETCH grammar 149: ok
#|FETCH grammar 254: ok
#|FETCH grammar 167: ok
#|FETCH value forms: ok
#|FETCH name forms: ok
#|FETCH skipped value forms: ok
#|Response name and separator table: ok
