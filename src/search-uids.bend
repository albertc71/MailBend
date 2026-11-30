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

def closed_range(adjacent: Bool, first: U32, last: U32, parts: List<&2, String>)
  -> List<&2, String>:
  match adjacent:
    case True{}:
      parts
    case False{}:
      range_text(first, last) <> parts

# Intervals are ascending and disjoint. Subtraction cannot wrap after the
# order check, and the total cannot exceed the number of positive U32s.
def compact_go(ranges: List<&2, CopyUid.UidRange>, +first: U32, +last: U32,
  +count: U32, parts: List<&2, String>) -> Maybe<&2, Matches>:
  match ranges:
    case Nil{}:
      Some{Matches{count, String.join(List.reverse(&2, String, range_text(first, last) <> parts), ",")}}
    case CopyUid.UidRange{+lo, +hi} <> t:
      do Maybe<&2, Matches>:
        guard : Unit <- Bool.pick(Maybe<&2, Unit>, U32.is_gt(lo, last), Some{Unit{}}, None{})
        +adjacent : Bool = U32.is_eq((lo - last : U32), 1)
        found : Matches <- compact_go(t, Bool.pick(U32, adjacent, first, lo), hi,
          (count + (hi - lo + 1 : U32) : U32),
          closed_range(adjacent, first, last, parts))
        return found

def compact_sorted(ranges: List<&2, CopyUid.UidRange>) -> Maybe<&2, Matches>:
  match ranges:
    case Nil{}:
      Some{Matches{0, ""}}
    case CopyUid.UidRange{+lo, +hi} <> t:
      compact_go(t, lo, hi, (hi - lo + 1 : U32), [])

def compact(ranges: List<&2, CopyUid.UidRange>) -> Maybe<&2, Matches>:
  compact_sorted(List.sort(~CopyUid.UidRange, ~range_le, ranges))

def single_uid_ranges(uids: List<&2, U32>) -> List<&2, CopyUid.UidRange>:
  match uids:
    case Nil{}:
      []
    case +uid <> tail:
      CopyUid.UidRange{uid, uid} <> single_uid_ranges(tail)

def plain(lines: List<&2, I.RLine>) -> Maybe<&2, Matches>:
  do Maybe<&2, Matches>:
    found : List<&2, U32> <- Await.search(lines)
    result : Matches <- compact(single_uid_ranges(found))
    return result

def counted(+wanted: String, result: Matches) -> Maybe<&2, Matches>:
  Matches{+n, set} = result
  Bool.pick(Maybe<&2, Matches>, String.eq(wanted, U32.show(n)), Some{Matches{n, set}}, None{})

def esearch_set(wanted: String, raw: String) -> Maybe<&2, Matches>:
  do Maybe<&2, Matches>:
    ranges : List<&2, CopyUid.UidRange> <- CopyUid.uid_ranges(String.split(raw, ','))
    result : Matches <- compact(ranges)
    final : Matches <- counted(wanted, result)
    return final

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
    case Status.VAtom{k} <> Status.VAtom{n} <> Nil{}:
      Bool.pick(Maybe<&2, Matches>, keyword(k, "COUNT") && String.eq(n, "0"),
        Some{Matches{0, ""}}, None{})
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

def esearch_tag(values: List<&2, Status.Value>, expected: String) -> Maybe<&2, Matches>:
  match values:
    case Status.VList{Status.VAtom{k} <> Status.VQuoted{actual} <> Nil{}} <> t:
      do Maybe<&2, Matches>:
        guard : Unit <- Bool.pick(Maybe<&2, Unit>, keyword(k, "TAG") && String.eq(expected, actual),
          Some{Unit{}}, None{})
        result : Matches <- esearch_uid(t)
        return result
    case _:
      esearch_uid(values)

def data_lines(lines: List<&2, I.RLine>) -> List<&2, I.RLine>:
  match lines:
    case Nil{}:
      []
    case +r <> t:
      I.RLine{text, _} = r
      List.filter.put(I.RLine, r, data_lines(t),
        keyword(I.before_space(String.drop(text, 2n)), "ESEARCH"))

def esearch_one(lines: List<&2, I.RLine>, tag: String) -> Maybe<&2, Matches>:
  match lines:
    case I.RLine{text, Nil{}} <> Nil{}:
      do Maybe<&2, Matches>:
        values : List<&2, Status.Value> <- Status.tokens(String.drop(text, 10n), [])
        result : Matches <- esearch_tag(values, tag)
        return result
    case _:
      None{}

def esearch(lines: List<&2, I.RLine>, tag: String) -> Maybe<&2, Matches>:
  esearch_one(data_lines(lines), tag)

def complete(+lines: List<&2, I.RLine>, +n: U32) -> Bool:
  String.eq(I.status(lines, n), "OK") && Bool.not(keyword(
    I.before_space(I.resp_code(I.status_text(lines, n))), "MESSAGELIMIT"))

def read(esearch_used: Bool, lines: List<&2, I.RLine>, n: U32) -> Maybe<&2, Matches>:
  match esearch_used:
    case True{}:
      esearch(lines, I.tag(n))
    case False{}:
      plain(lines)
