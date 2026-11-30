# Command-scoped compact search results, with no expansion of server ranges.

import Base
import ./imap.bend as I
import ./copyuid.bend as CopyUid
import ./awaiting.bend as Await
import ./folder-status.bend as Status

type Matches is Data:
  Matches{count: U32, uid_set: String}

def range_text(+first: U32, +last: U32) -> String:
  U32.show(first) ++ Bool.pick(String, U32.is_eq(first, last), "", ":" ++ U32.show(last))

def range_le(a: CopyUid.UidRange, b: CopyUid.UidRange) -> Bool:
  CopyUid.UidRange{first, _} = a
  CopyUid.UidRange{other, _} = b
  U32.is_le(first, other)

def closed_range(merged: Bool, first: U32, last: U32, parts: List<&2, String>)
  -> List<&2, String>:
  match merged:
    case True{}:
      parts
    case False{}:
      range_text(first, last) <> parts

# The ranges have sorted positive bounds. Count only the suffix outside the
# current interval so overlapping ranges never count a UID twice.
def compact_go(ranges: List<&2, CopyUid.UidRange>, +first: U32, +last: U32,
  count: U32, parts: List<&2, String>) -> Matches:
  match ranges:
    case Nil{}:
      Matches{count, String.join(List.reverse(&2, String, range_text(first, last) <> parts), ",")}
    case CopyUid.UidRange{+lo, +hi} <> t:
      +before = (lo - 1 : U32)
      +end = U32.max(hi, last)
      +merged = U32.is_le(before, last)
      added = (end - U32.max(before, last) : U32)
      compact_go(t, Bool.pick(U32, merged, first, lo), end, (count + added : U32),
        closed_range(merged, first, last, parts))

def compact_sorted(ranges: List<&2, CopyUid.UidRange>) -> Matches:
  match ranges:
    case Nil{}:
      Matches{0, ""}
    case CopyUid.UidRange{+lo, +hi} <> t:
      compact_go(t, lo, hi, (hi - lo + 1 : U32), [])

def compact(ranges: List<&2, CopyUid.UidRange>) -> Matches:
  compact_sorted(List.sort(~CopyUid.UidRange, ~range_le, ranges))

def single_uid_ranges(uids: List<&2, U32>) -> List<&2, CopyUid.UidRange>:
  match uids:
    case Nil{}:
      []
    case +uid <> tail:
      CopyUid.UidRange{uid, uid} <> single_uid_ranges(tail)

def counted(wanted: U32, result: Matches) -> Maybe<&2, Matches>:
  Matches{+n, set} = result
  Bool.pick(Maybe<&2, Matches>, U32.is_eq(wanted, n), Some{Matches{n, set}}, None{})

def plain(lines: List<&2, I.RLine>) -> Maybe<&2, Matches>:
  do Maybe<&2, Matches>:
    +found : List<&2, U32> <- Await.search(lines)
    counted(U32.from_nat(List.length(&2, U32, found)), compact(single_uid_ranges(found)))

def count_number(ok: Bool, raw: String) -> Maybe<&2, U32>:
  match ok:
    case True{}:
      U32.read(Status.trim_zero(raw))
    case False{}:
      None{}

def esearch_set(+wanted: String, raw: String) -> Maybe<&2, Matches>:
  do Maybe<&2, Matches>:
    count : U32 <- count_number(Status.number(wanted), wanted)
    ranges : List<&2, CopyUid.UidRange> <- CopyUid.uid_ranges(String.split(raw, ','))
    counted(count, compact(ranges))

def keyword(s: String, expected: String) -> Bool:
  String.eq(String.to_upper(s), expected)

def esearch_order(count_first: Bool, a: String, x: String, b: String, y: String)
  -> Maybe<&2, Matches>:
  match count_first:
    case True{}:
      esearch_set(x, y)
    case False{}:
      do Maybe<&2, Matches>:
        guard : Unit <- Bool.pick(Maybe<&2, Unit>, keyword(a, "ALL") && keyword(b, "COUNT"),
          Some{Unit{}}, None{})
        result : Matches <- esearch_set(y, x)
        return result

def esearch_pairs(values: List<&2, Status.Value>) -> Maybe<&2, Matches>:
  match values:
    case Status.VAtom{k} <> Status.VAtom{+n} <> Nil{}:
      do Maybe<&2, Matches>:
        count : U32 <- count_number(keyword(k, "COUNT") && Status.number(n), n)
        counted(count, Matches{0, ""})
    case Status.VAtom{+a} <> Status.VAtom{+x} <> Status.VAtom{+b} <> Status.VAtom{+y} <> Nil{}:
      esearch_order(keyword(a, "COUNT") && keyword(b, "ALL"), a, x, b, y)
    case _:
      None{}

def esearch_uid(values: List<&2, Status.Value>) -> Maybe<&2, Matches>:
  match values:
    case Status.VAtom{k} <> t:
      do Maybe<&2, Matches>:
        guard : Unit <- Bool.pick(Maybe<&2, Unit>, keyword(k, "UID"), Some{Unit{}}, None{})
        result : Matches <- esearch_pairs(t)
        return result
    case _:
      None{}

def correlated(lead: String, actual: String, expected: String,
  rest: List<&2, Status.Value>) -> Maybe<&2, List<&2, Status.Value>>:
  Bool.pick(Maybe<&2, List<&2, Status.Value>>,
    keyword(lead, "TAG") && String.eq(expected, actual), Some{rest}, None{})

def esearch_tag(values: List<&2, Status.Value>, expected: String)
  -> Maybe<&2, List<&2, Status.Value>>:
  match values:
    case Status.VList{Status.VAtom{k} <> Status.VQuoted{actual} <> Nil{}} <> t:
      correlated(k, actual, expected, t)
    case Status.VList{Status.VAtom{k} <> Status.VLiteral{actual} <> Nil{}} <> t:
      correlated(k, actual, expected, t)
    case _:
      None{}

def esearch_values(hit: Bool, text: String, literals: List<&2, String>)
  -> Maybe<&2, List<&2, Status.Value>>:
  match hit:
    case True{}:
      Status.tokens(String.drop(text, 10n), literals)
    case False{}:
      Some{[]}

def esearch_rows_push(row: Maybe<&2, List<&2, Status.Value>>, rest: List<&2, List<&2, Status.Value>>)
  -> List<&2, List<&2, Status.Value>>:
  match row:
    case Some{values}:
      values <> rest
    case None{}:
      rest

def esearch_rows(lines: List<&2, I.RLine>, +tag: String) -> Maybe<&2, List<&2, List<&2, Status.Value>>>:
  match lines:
    case Nil{}:
      Some{[]}
    case I.RLine{+text, literals} <> t:
      do Maybe<&2, List<&2, List<&2, Status.Value>>>:
        values : List<&2, Status.Value> <- esearch_values(I.upper_starts(text, "* ESEARCH "), text, literals)
        rest : List<&2, List<&2, Status.Value>> <- esearch_rows(t, tag)
        return esearch_rows_push(esearch_tag(values, tag), rest)

def esearch_one(rows: List<&2, List<&2, Status.Value>>) -> Maybe<&2, Matches>:
  match rows:
    case values <> Nil{}:
      esearch_uid(values)
    case _:
      None{}

def esearch(lines: List<&2, I.RLine>, tag: String) -> Maybe<&2, Matches>:
  do Maybe<&2, Matches>:
    rows : List<&2, List<&2, Status.Value>> <- esearch_rows(lines, tag)
    esearch_one(rows)

def code_name(code: String) -> String:
  String.to_upper(I.before_space(code))

def untagged_status(+text: String) -> String:
  +status = I.after_space(text)
  +word = String.to_upper(I.before_space(status))
  Bool.pick(String, I.upper_starts(text, "* ") &&
    (String.eq(word, "OK") || String.eq(word, "NO") || String.eq(word, "BAD")),
    I.after_space(status), "")

def limited(line: I.RLine) -> Bool:
  I.RLine{text, _} = line
  String.eq(code_name(I.resp_code(untagged_status(text))), "MESSAGELIMIT")

def complete(+lines: List<&2, I.RLine>, +n: U32) -> Bool:
  String.eq(I.status(lines, n), "OK") &&
    Bool.not(String.eq(code_name(I.resp_code(I.status_text(lines, n))), "MESSAGELIMIT")) &&
    Bool.not(List.any(~&2, ~I.RLine, ~limited, I.replies(lines, n)))

def same_identity(+status: String, expected: U32) -> Bool:
  +code = I.resp_code(status)
  Bool.not(String.eq(code_name(code), "UIDVALIDITY")) ||
    (CopyUid.code_ends(String.drop(status, Nat.add(String.length(code), 1n))) &&
      String.eq(I.after_space(code), U32.show(expected)))

def identities_match(lines: List<&2, I.RLine>, +expected: U32) -> Bool:
  match lines:
    case Nil{}:
      True{}
    case I.RLine{text, _} <> t:
      same_identity(untagged_status(text), expected) && identities_match(t, expected)

def uidvalidity(+lines: List<&2, I.RLine>, +examine: U32, +search: U32) -> Maybe<&2, U32>:
  do Maybe<&2, U32>:
    value : String <- I.ok_code_text(I.replies(lines, examine), "UIDVALIDITY")
    +uidv : U32 <- CopyUid.copyuid_number(value)
    Bool.pick(Maybe<&2, U32>, identities_match(I.replies(lines, examine), uidv) &&
      same_identity(I.status_text(lines, examine), uidv) &&
      identities_match(I.replies(lines, search), uidv) &&
      same_identity(I.status_text(lines, search), uidv), Some{uidv}, None{})

def read(esearch_used: Bool, lines: List<&2, I.RLine>, n: U32) -> Maybe<&2, Matches>:
  match esearch_used:
    case True{}:
      esearch(lines, I.tag(n))
    case False{}:
      plain(lines)
