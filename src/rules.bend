# Inline rules compile to the search language's keys and run against one read
# of the candidates. Only resolved, typed actions can reach the change planner.

import Base
import ./codec.bend as C
import ./imap.bend as I
import ./json.bend as J
import ./mime.bend as M
import ./ops.bend as Ops
import ./search-query.bend as Query

type Action is Data:
  RuleArchiveRequest{}
  RuleMoveRequest{destination: String}
  RuleMarkRequest{}
  RuleFlagRequest{}

type Rule is Data:
  Rule{name: String, keys: List<&2, I.Key>, action: Action}

type Ready is Data:
  Ready{name: String, keys: List<&2, I.Key>, action_name: String, action: Ops.RuleAction}

def rule_limit() -> Nat:
  10n

def candidate_limit() -> Nat:
  50n

def action(name: String, dest: Maybe<&2, J.Json>) -> Result<&2, &2, String, Action>:
  match name dest:
    case "archive" None{}:
      Done{RuleArchiveRequest{}}
    case "mark_read" None{}:
      Done{RuleMarkRequest{}}
    case "flag" None{}:
      Done{RuleFlagRequest{}}
    case "move" Some{J.JStr{+s}}:
      Bool.pick(Result<&2, &2, String, Action>,
        Bool.not(String.is_empty(String.trim(s))) && M.no_ctl(s) &&
          Nat.is_le(String.length(String.take(s, 256n)), 255n),
        Done{RuleMoveRequest{s}}, Fail{"a move destination must be a nonblank folder name"})
    case _ _:
      Fail{"use archive, move with a destination, mark_read, or flag"}

def nonblank(+s: String, max: Nat) -> Bool:
  Bool.not(String.is_empty(String.trim(s))) && Nat.is_le(String.length(s), max)

def fields(kvs: J.Json, +seen: List<&2, String>) -> Bool:
  match kvs:
    case J.JEnd{}:
      True{}
    case J.JCons{J.JKv{+name, _}, t}:
      C.is_in(name, ["name", "match", "action", "destination"]) &&
        Bool.not(C.is_in(name, seen)) && fields(t, name <> seen)
    case _:
      False{}

def read_rule.checked(valid: Bool, name: String, query: String,
  a: Result<&2, &2, String, Action>) -> Result<&2, &2, String, Rule>:
  match valid:
    case False{}:
      Fail{"each rule needs a nonblank name and match string, with no unknown or repeated fields"}
    case True{}:
      do Result<&2, &2, String, Rule>:
        keys : List<&2, I.Key> <- Query.compile(query)
        operation : Action <- a
        return Rule{name, keys, operation}

def read_rule(+r: J.Json) -> Result<&2, &2, String, Rule>:
  match r:
    case J.JObj{+kvs}:
      +name = Maybe.default(&2, String, J.as_str(J.get(r, "name")), "")
      +query = Maybe.default(&2, String, J.as_str(J.get(r, "match")), "")
      op = Maybe.default(&2, String, J.as_str(J.get(r, "action")), "")
      read_rule.checked(fields(kvs, []) && nonblank(name, 100n) && M.no_ctl(name) &&
        nonblank(query, 2048n), name, query, action(op, J.get(r, "destination")))
    case _:
      Fail{"each rule must be an object"}

def read_rules(rs: List<&2, J.Json>) -> Result<&2, &2, String, List<&2, Rule>>:
  match rs:
    case Nil{}:
      Done{[]}
    case r <> t:
      do Result<&2, &2, String, List<&2, Rule>>:
        rule : Rule <- read_rule(r)
        rest : List<&2, Rule> <- read_rules(t)
        return rule <> rest

def needs_body(k: I.Key) -> Bool:
  match k:
    case I.KBody{_}:
      True{}
    case I.KAnd{a, b}:
      needs_body(a) || needs_body(b)
    case I.KOr{a, b}:
      needs_body(a) || needs_body(b)
    case I.KNot{a}:
      needs_body(a)
    case _:
      False{}

def needs_bodies(rs: List<&2, Ready>) -> Bool:
  match rs:
    case Nil{}:
      False{}
    case Ready{_, ks, _, _} <> t:
      List.any(~&2, ~I.Key, ~needs_body, ks) || needs_bodies(t)

def needs_clock(rs: List<&2, Ready>) -> Bool:
  match rs:
    case Nil{}:
      False{}
    case Ready{_, ks, _, _} <> t:
      List.any(~&2, ~I.Key, ~Query.relative, ks) || needs_clock(t)

def contains(haystack: String, needle: String) -> Bool:
  String.contains(String.to_lower(haystack), String.to_lower(needle))

def header_contains(hs: List<&2, M.Hdr>, +name: String, +needle: String) -> Bool:
  match hs:
    case Nil{}:
      False{}
    case M.Hdr{key, value} <> t:
      ((String.is_empty(name) || String.eq(name, key)) && contains(M.decode_header(value), needle)) ||
        header_contains(t, name, needle)

def flag_present(flags: List<&2, I.Value>, +name: String) -> Bool:
  match flags:
    case Nil{}:
      False{}
    case v <> t:
      Ops.lower_eq(I.Value.text(v), name) || flag_present(t, name)

def day.if(ok: Bool, y: U32, m: U32, d: U32) -> Maybe<&2, U32>:
  match ok:
    case False{}:
      None{}
    case True{}:
      Some{(y * 10000 + m * 100 + d : U32)}

def day(d: String, m: String, y: String) -> Maybe<&2, U32>:
  +yr = I.date_num(y)
  +mon = I.month_number(m)
  +date = I.date_num(d)
  day.if(U32.is_ge(yr, 1) && U32.is_le(yr, 10000) && Bool.not(U32.is_zero(mon)) &&
    U32.is_ge(date, 1) && U32.is_le(date, 31), yr, mon, date)

def imap_day.parts(parts: List<&2, String>) -> Maybe<&2, U32>:
  match parts:
    case d <> m <> y <> Nil{}:
      day(d, m, y)
    case _:
      None{}

def imap_day(s: String) -> Maybe<&2, U32>:
  imap_day.parts(String.split(s, '-'))

def first_word.parts(words: List<&2, String>) -> String:
  match words:
    case x <> _:
      x
    case Nil{}:
      ""

def first_word(s: String) -> String:
  first_word.parts(String.split(String.trim(s), ' '))

def date_text(s: String, +depth: U32, +escaped: Bool, +out: String) -> String:
  match s:
    case SNil{}:
      Bool.pick(String, U32.is_zero(depth), String.reverse(out), "")
    case SCon{+c, t}:
      +outside = U32.is_zero(depth)
      +open = Bool.not(escaped) && Char.is_eq(c, '(')
      close = Bool.not(escaped) && Bool.not(outside) && Char.is_eq(c, ')')
      next = Bool.pick(U32, open, (depth + 1 : U32),
        Bool.pick(U32, close, (depth - 1 : U32), depth))
      slash = Bool.not(outside) && Bool.not(escaped) && Char.is_eq(c, '\\')
      space = open || Char.is_space(c)
      date_text(t, next, slash, Bool.pick(String, outside,
        SCon{Bool.pick(Char, space, ' ', c), out}, out))

def sent_day.words(words: List<&2, String>) -> Maybe<&2, U32>:
  match words:
    case +d <> m <> +y <> _ <> _:
      +year = Maybe.default(&2, U32, I.quota_number(I.VAtom{y}), 10000)
      +width = String.length(y)
      +full = Bool.pick(U32, Nat.is_eq(width, 2n),
        (year + Bool.pick(U32, U32.is_lt(year, 50), 2000, 1900) : U32),
        Bool.pick(U32, Nat.is_eq(width, 3n), (year + 1900 : U32), year))
      # Search dates have four-digit years. All later years sort after them.
      Bool.pick(Maybe<&2, U32>, C.all_digits(y) && Nat.is_ge(width, 2n) && U32.is_ge(full, 1900) &&
        C.all_digits(d) && Nat.is_le(String.length(d), 2n),
        day(d, m, U32.show(U32.min(full, 10000))), None{})
    case _:
      None{}

def sent_day.parts(parts: List<&2, String>) -> String:
  match parts:
    case _ <> rest <> _:
      rest
    case s <> _:
      s
    case Nil{}:
      ""

def sent_day(s: String) -> Maybe<&2, U32>:
  text = sent_day.parts(String.split(date_text(s, 0, False{}, ""), ','))
  sent_day.words(List.filter(~String, ~(s => Bool.not(String.is_empty(s))),
    String.split(String.trim(text), ' ')))

def day_compare(a: Maybe<&2, U32>, b: Maybe<&2, U32>, before: Bool) -> Bool:
  match a b:
    case Some{x} Some{y}:
      Bool.not(Bool.xor(U32.is_lt(x, y), before))
    case _ _:
      False{}

def age_compare(date: String, +now: U32, +seconds: U32, +older: Bool) -> Bool:
  +arrival = I.internal_seconds(date)
  +cutoff = (now - seconds : U32)
  Bool.not(U32.is_zero(arrival)) && Bool.pick(Bool, U32.is_gt(seconds, now), Bool.not(older),
    Bool.pick(Bool, older, U32.is_le(arrival, cutoff), U32.is_ge(arrival, cutoff)))

type Sample is Data:
  Sample{msg: I.Msg, headers: List<&2, M.Hdr>, body: List<&2, String>}

def body_text.parts(omitted: Bool, p: M.Parts)
  -> Result<&2, &2, String, List<&2, String>>:
  match omitted:
    case True{}:
      Fail{"a rule body match needs readable text in every inline part"}
    case False{}:
      M.Parts{text, html, _} = p
      Done{[text, M.html_text(html)]}

def body_text.leaf(read: M.BodyParts) -> Result<&2, &2, String, List<&2, String>>:
  M.BodyParts{parts, _, _, partial} = read
  body_text.parts(partial, parts)

def body_text(ls: List<&2, M.Leaf>) -> Result<&2, &2, String, List<&2, String>>:
  match ls:
    case Nil{}:
      Done{[]}
    case leaf <> t:
      do Result<&2, &2, String, List<&2, String>>:
        here : List<&2, String> <- body_text.leaf(M.leaf(leaf, True{}))
        rest : List<&2, String> <- body_text(t)
        return List.append(&2, String, here, rest)

def body_checked.parts(omitted: Bool, leaves: List<&2, M.Leaf>)
  -> Result<&2, &2, String, List<&2, String>>:
  match omitted:
    case True{}:
      Fail{"a rule body match needs a complete MIME message"}
    case False{}:
      body_text(leaves)

def body_checked(read: List<&2, M.Leaf> & Bool)
  -> Result<&2, &2, String, List<&2, String>>:
  (leaves, omitted) = read
  body_checked.parts(omitted, leaves)

def sample(+m: I.Msg, body: Bool) -> Result<&2, &2, String, Sample>:
  I.Msg{_, _, _, _, h, raw, _} = m
  match body:
    case False{}:
      Done{Sample{m, M.headers(h), []}}
    case True{}:
      do Result<&2, &2, String, Sample>:
        text : List<&2, String> <- body_checked(M.inline_leaves.cut(raw, False{}))
        return Sample{m, M.headers(h), text}

def samples(ms: List<&2, I.Msg>, +body: Bool) -> Result<&2, &2, String, List<&2, Sample>>:
  match ms:
    case Nil{}:
      Done{[]}
    case h <> t:
      do Result<&2, &2, String, List<&2, Sample>>:
        first : Sample <- sample(h, body)
        rest : List<&2, Sample> <- samples(t, body)
        return first <> rest

def body_contains(parts: List<&2, String>, +needle: String) -> Bool:
  match parts:
    case Nil{}:
      False{}
    case text <> t:
      contains(text, needle) || body_contains(t, needle)

def key_matches(+sample: Sample, k: I.Key, +now: U32) -> Bool:
  Sample{I.Msg{uid, flags, date, size, _, _, _}, headers, body} = sample
  match k:
    case I.KAll{}:
      True{}
    case I.KAnd{a, b}:
      key_matches(sample, a, now) && key_matches(sample, b, now)
    case I.KOr{a, b}:
      key_matches(sample, a, now) || key_matches(sample, b, now)
    case I.KNot{a}:
      Bool.not(key_matches(sample, a, now))
    case I.KFrom{s}:
      header_contains(headers, "from", s)
    case I.KTo{s}:
      header_contains(headers, "to", s)
    case I.KCc{s}:
      header_contains(headers, "cc", s)
    case I.KSubject{s}:
      header_contains(headers, "subject", s)
    case I.KHeader{n, s}:
      header_contains(headers, String.to_lower(n), s)
    case I.KText{s}:
      header_contains(headers, "", s)
    case I.KBody{s}:
      body_contains(body, s)
    case I.KSeen{}:
      flag_present(flags, "\\Seen")
    case I.KUnseen{}:
      Bool.not(flag_present(flags, "\\Seen"))
    case I.KFlagged{}:
      flag_present(flags, "\\Flagged")
    case I.KUnflagged{}:
      Bool.not(flag_present(flags, "\\Flagged"))
    case I.KAnswered{}:
      flag_present(flags, "\\Answered")
    case I.KUnanswered{}:
      Bool.not(flag_present(flags, "\\Answered"))
    case I.KDraft{}:
      flag_present(flags, "\\Draft")
    case I.KUndraft{}:
      Bool.not(flag_present(flags, "\\Draft"))
    case I.KUndeleted{}:
      Bool.not(flag_present(flags, "\\Deleted"))
    case I.KKeyword{s}:
      flag_present(flags, s)
    case I.KUnkeyword{s}:
      Bool.not(flag_present(flags, s))
    case I.KLarger{n}:
      U32.is_gt(size, n)
    case I.KSmaller{n}:
      U32.is_lt(size, n)
    case I.KSince{s}:
      day_compare(imap_day(first_word(date)), imap_day(s), False{})
    case I.KBefore{s}:
      day_compare(imap_day(first_word(date)), imap_day(s), True{})
    case I.KSentSince{s}:
      day_compare(sent_day(M.header(headers, "date")), imap_day(s), False{})
    case I.KSentBefore{s}:
      day_compare(sent_day(M.header(headers, "date")), imap_day(s), True{})
    case I.KYounger{s}:
      age_compare(date, now, s, False{})
    case I.KOlder{s}:
      age_compare(date, now, s, True{})
    case I.KUidFrom{u}:
      U32.is_ge(uid, u)
    case I.KUidRange{a, b}:
      U32.is_ge(uid, a) && U32.is_le(uid, b)
    case I.KUids{us}:
      List.contains(~U32, ~U32.is_eq, us, uid)

def keys_match(keys: List<&2, I.Key>, +m: Sample, +now: U32) -> Bool:
  match keys:
    case Nil{}:
      True{}
    case k <> t:
      key_matches(m, k, now) && keys_match(t, m, now)

def uid(s: Sample) -> U32:
  Sample{I.Msg{u, _, _, _, _, _, _}, _, _} = s
  u

type RulePartition is Data:
  RulePartition{matched: List<&2, U32>, remaining: List<&2, Sample>}

def partition.put(previous: RulePartition, hit: Bool, m: Sample) -> RulePartition:
  RulePartition{matched, rest} = previous
  match hit:
    case True{}:
      RulePartition{uid(m) <> matched, rest}
    case False{}:
      RulePartition{matched, m <> rest}

def partition(ms: List<&2, Sample>, +keys: List<&2, I.Key>, +now: U32) -> RulePartition:
  match ms:
    case Nil{}:
      RulePartition{[], []}
    case +m <> t:
      partition.put(partition(t, keys, now), keys_match(keys, m, now), m)

def partition_matched(p: RulePartition) -> List<&2, U32>:
  RulePartition{matched, _} = p
  matched

def partition_remaining(p: RulePartition) -> List<&2, Sample>:
  RulePartition{_, remaining} = p
  remaining

def match_rules(rs: List<&2, Ready>, ms: List<&2, Sample>, +now: U32)
  -> List<&2, Ops.RuleMatch>:
  match rs:
    case Nil{}:
      []
    case Ready{name, keys, label, operation} <> t:
      +split = partition(ms, keys, now)
      Ops.RuleMatch{name, label, operation, partition_matched(split)} <>
        match_rules(t, partition_remaining(split), now)
