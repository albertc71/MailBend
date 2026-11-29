# COPYUID response parsing for completed IMAP moves.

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

def parse(+status: String, limit: Nat) -> Maybe<&2, I.CopyUid>:
  Bool.pick(Maybe<&2, I.CopyUid>, I.upper_starts(status, "[COPYUID ") && String.contains(status, "]"),
    parse.words(String.split(I.after_space(I.resp_code(status)), ' '), limit), None{})

def move_copyuid_line(line: I.RLine) -> Bool:
  I.RLine{text, lits} = line
  I.upper_starts(text, "* OK [COPYUID ")

def move_status(lines: List<&2, I.RLine>) -> String:
  match lines:
    case I.RLine{text, Nil{}} <> Nil{}:
      String.drop(text, 5n)
    case _:
      ""

# Only the tagged COPY answer, or a unique untagged OK in the MOVE answer.
def status(+lines: List<&2, I.RLine>, +n: U32, move: Bool) -> String:
  match move:
    case True{}:
      move_status(List.filter(~I.RLine, ~move_copyuid_line, I.replies(lines, n)))
    case False{}:
      Bool.pick(String, String.eq(I.status(lines, n), "OK"), I.status_text(lines, n), "")
