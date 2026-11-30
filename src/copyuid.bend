# Command-scoped COPYUID evidence for IMAP moves.

import Base
import ./imap.bend as I

type UidRange is Data:
  UidRange{first: U32, last: U32}

def copyuid_number.read(value: Maybe<&2, U32>, raw: String) -> Maybe<&2, U32>:
  match value:
    case None{}:
      None{}
    case Some{+n}:
      Bool.pick(Maybe<&2, U32>, U32.is_gt(n, 0) && String.eq(raw, U32.show(n)), Some{n}, None{})

def copyuid_number(+raw: String) -> Maybe<&2, U32>:
  copyuid_number.read(U32.read(raw), raw)

def uid_range(parts: List<&2, String>) -> Maybe<&2, UidRange>:
  match parts:
    case a <> Nil{}:
      do Maybe<&2, UidRange>:
        +n : U32 <- copyuid_number(a)
        return UidRange{n, n}
    case a <> b <> Nil{}:
      do Maybe<&2, UidRange>:
        +lo : U32 <- copyuid_number(a)
        +hi : U32 <- copyuid_number(b)
        return UidRange{U32.min(lo, hi), U32.max(lo, hi)}
    case _:
      None{}

def uid_ranges(parts: List<&2, String>) -> Maybe<&2, List<&2, UidRange>>:
  match parts:
    case Nil{}:
      Some{[]}
    case h <> t:
      do Maybe<&2, List<&2, UidRange>>:
        range : UidRange <- uid_range(String.split(h, ':'))
        tail : List<&2, UidRange> <- uid_ranges(t)
        return range <> tail

# The guard bounds expansion, even when the server sends a range of billions.
def copyuid_expand(limit: Nat, ranges: List<&2, UidRange>, acc: List<&2, U32>)
  -> Maybe<&2, List<&2, U32>>:
  match limit ranges:
    case _ Nil{}:
      Some{List.reverse(&2, U32, acc)}
    case 0n _:
      None{}
    case 1n+left UidRange{+first, +last} <> +tail:
      next = Bool.pick(List<&2, UidRange>, U32.is_eq(first, last), tail,
        UidRange{(first + 1 : U32), last} <> tail)
      copyuid_expand(left, next, first <> acc)

def copyuid_set(s: String, limit: Nat) -> Maybe<&2, List<&2, U32>>:
  Maybe.bind(&2, List<&2, UidRange>, List<&2, U32>, uid_ranges(String.split(s, ',')),
    ranges => copyuid_expand(limit, ranges, []))

def copyuid_increasing(xs: List<&2, U32>, previous: U32) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case +h <> t:
      U32.is_gt(h, previous) && copyuid_increasing(t, h)

def copyuid_unique(xs: List<&2, U32>) -> Bool:
  copyuid_increasing(I.copyuid_sorted(xs), 0)

def parse.words(ws: List<&2, String>, +limit: Nat) -> Maybe<&2, I.CopyUid>:
  match ws:
    case v <> s <> d <> Nil{}:
      do Maybe<&2, I.CopyUid>:
        uidv : U32 <- copyuid_number(v)
        +src : List<&2, U32> <- copyuid_set(s, limit)
        +dst : List<&2, U32> <- copyuid_set(d, limit)
        copy : I.CopyUid <- Bool.pick(Maybe<&2, I.CopyUid>,
          Nat.is_eq(List.length(&2, U32, src), List.length(&2, U32, dst)) &&
            copyuid_unique(src) && copyuid_unique(dst),
          Some{I.CopyUid{uidv, src, dst}}, None{})
        return copy
    case _:
      None{}

def code_ends(suffix: String) -> Bool:
  match suffix:
    case SCon{']', SNil{}}:
      True{}
    case SCon{']', SCon{' ', rest}}:
      True{}
    case _:
      False{}

def parse(+status: String, limit: Nat) -> Maybe<&2, I.CopyUid>:
  +body = I.resp_code(status)
  Bool.pick(Maybe<&2, I.CopyUid>,
    I.upper_starts(status, "[COPYUID ") &&
      code_ends(String.drop(status, Nat.add(String.length(body), 1n))),
    parse.words(String.split(I.after_space(body), ' '), limit), None{})

def is_copyuid(status: String) -> Bool:
  String.eq(String.to_upper(I.before_space(I.resp_code(status))), "COPYUID")

def move_codes(lines: List<&2, I.RLine>, tail: List<&2, String>) -> List<&2, String>:
  match lines:
    case Nil{}:
      tail
    case I.RLine{+text, lits} <> rest:
      +status = String.drop(text, 5n)
      code = Bool.pick(String, List.is_empty(&2, String, lits), status, "")
      List.filter.put(String, code, move_codes(rest, tail),
        I.upper_starts(text, "* OK ") && is_copyuid(status))

def tagged_codes(+lines: List<&2, I.RLine>, +n: U32) -> List<&2, String>:
  +status = I.status_text(lines, n)
  List.filter.put(String, status, [], String.eq(I.status(lines, n), "OK") && is_copyuid(status))

def response_codes(move: Bool, +lines: List<&2, I.RLine>, +n: U32) -> List<&2, String>:
  match move:
    case True{}:
      move_codes(I.replies(lines, n), tagged_codes(lines, n))
    case False{}:
      tagged_codes(lines, n)

def extend(acc: I.CopyUid, part: I.CopyUid) -> Maybe<&2, I.CopyUid>:
  I.CopyUid{+v, sources, destinations} = acc
  I.CopyUid{+next_v, next_sources, next_destinations} = part
  Bool.pick(Maybe<&2, I.CopyUid>, U32.is_zero(v) || U32.is_eq(v, next_v),
    Some{I.CopyUid{next_v, List.reverse.go(&2, U32, next_sources, sources),
      List.reverse.go(&2, U32, next_destinations, destinations)}}, None{})

def count(copy: I.CopyUid) -> Nat:
  I.CopyUid{v, sources, destinations} = copy
  List.length(&2, U32, sources)

def finish(acc: I.CopyUid) -> Maybe<&2, I.CopyUid>:
  I.CopyUid{+v, +sources, +destinations} = acc
  Bool.pick(Maybe<&2, I.CopyUid>,
    U32.is_gt(v, 0) && copyuid_unique(sources) && copyuid_unique(destinations),
    Some{I.CopyUid{v, List.reverse(&2, U32, sources), List.reverse(&2, U32, destinations)}}, None{})

def collect(codes: List<&2, String>, +room: Nat, acc: I.CopyUid) -> Maybe<&2, I.CopyUid>:
  match codes:
    case Nil{}:
      finish(acc)
    case raw <> rest:
      do Maybe<&2, I.CopyUid>:
        +part : I.CopyUid <- parse(raw, room)
        next : I.CopyUid <- extend(acc, part)
        combined : I.CopyUid <- collect(rest, Nat.sub(room, count(part)), next)
        return combined

# All parts share one generation and one total UID budget.
def evidence(lines: List<&2, I.RLine>, n: U32, move: Bool, limit: Nat) -> Maybe<&2, I.CopyUid>:
  collect(response_codes(move, lines, n), limit, I.CopyUid{0, [], []})

def is_subset(source: List<&2, U32>, +requested: List<&2, U32>) -> Bool:
  match source:
    case Nil{}:
      True{}
    case uid <> rest:
      List.contains(~U32, ~U32.is_eq, requested, uid) && is_subset(rest, requested)

def checked(receipt: Maybe<&2, I.CopyUid>, requested: List<&2, U32>)
  -> Maybe<&2, I.CopyUid>:
  match receipt:
    case None{}:
      None{}
    case Some{I.CopyUid{v, +sources, targets}}:
      Bool.pick(Maybe<&2, I.CopyUid>, is_subset(sources, requested),
        Some{I.CopyUid{v, sources, targets}}, None{})

def for_request(lines: List<&2, I.RLine>, n: U32, move: Bool, +requested: List<&2, U32>)
  -> Maybe<&2, I.CopyUid>:
  checked(evidence(lines, n, move, List.length(&2, U32, requested)), requested)
