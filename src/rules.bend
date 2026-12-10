# Inline rules compile to search keys. Date and size keys use server evidence;
# other keys match fetched samples before resolved actions reach the planner.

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
  RuleReady{name: String, keys: List<&2, I.Key>, action_name: String, action: Ops.RuleAction}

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
    case RuleReady{_, ks, _, _} <> t:
      List.any(~&2, ~I.Key, ~needs_body, ks) || needs_bodies(t)

def needs_clock(rs: List<&2, Ready>) -> Bool:
  match rs:
    case Nil{}:
      False{}
    case RuleReady{_, ks, _, _} <> t:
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

def server_key(k: I.Key) -> Bool:
  match k:
    case I.KLarger{_}:
      True{}
    case I.KSmaller{_}:
      True{}
    case I.KSince{_}:
      True{}
    case I.KBefore{_}:
      True{}
    case I.KSentSince{_}:
      True{}
    case I.KSentBefore{_}:
      True{}
    case I.KYounger{_}:
      True{}
    case I.KOlder{_}:
      True{}
    case _:
      False{}

def same_key(a: I.Key, b: I.Key) -> Bool:
  String.eq(I.key_str(a), I.key_str(b))

def server_keys.add(+k: I.Key, +found: List<&2, I.Key>) -> List<&2, I.Key>:
  match k:
    case I.KAnd{a, b}:
      server_keys.add(a, server_keys.add(b, found))
    case I.KOr{a, b}:
      server_keys.add(a, server_keys.add(b, found))
    case I.KNot{a}:
      server_keys.add(a, found)
    case _:
      +seen = List.contains(~I.Key, ~same_key, found, k)
      List.filter.put(I.Key, k, found, server_key(k) && Bool.not(seen))

def server_keys.collect(ks: List<&2, I.Key>, found: List<&2, I.Key>) -> List<&2, I.Key>:
  match ks:
    case Nil{}:
      found
    case k <> t:
      server_keys.add(k, server_keys.collect(t, found))

def server_keys(rs: List<&2, Ready>) -> List<&2, I.Key>:
  match rs:
    case Nil{}:
      []
    case RuleReady{_, ks, _, _} <> t:
      server_keys.collect(ks, server_keys(t))

type ServerMatch is Data:
  ServerMatch{key: String, uids: List<&2, U32>}

def server_matched(matches: List<&2, ServerMatch>, +key: String, +uid: U32) -> Bool:
  match matches:
    case Nil{}:
      False{}
    case ServerMatch{value, uids} <> t:
      (String.eq(value, key) && List.contains(~U32, ~U32.is_eq, uids, uid)) ||
        server_matched(t, key, uid)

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

def key_matches(+sample: Sample, +k: I.Key, +remote: List<&2, ServerMatch>) -> Bool:
  Sample{I.Msg{+uid, flags, _, _, _, _, _}, headers, body} = sample
  match k:
    case I.KAll{}:
      True{}
    case I.KAnd{a, b}:
      key_matches(sample, a, remote) && key_matches(sample, b, remote)
    case I.KOr{a, b}:
      key_matches(sample, a, remote) || key_matches(sample, b, remote)
    case I.KNot{a}:
      Bool.not(key_matches(sample, a, remote))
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
    case I.KUidFrom{u}:
      U32.is_ge(uid, u)
    case I.KUidRange{a, b}:
      U32.is_ge(uid, a) && U32.is_le(uid, b)
    case I.KUids{us}:
      List.contains(~U32, ~U32.is_eq, us, uid)
    case _:
      server_matched(remote, I.key_str(k), uid)

def keys_match(keys: List<&2, I.Key>, +m: Sample, +remote: List<&2, ServerMatch>) -> Bool:
  match keys:
    case Nil{}:
      True{}
    case k <> t:
      key_matches(m, k, remote) && keys_match(t, m, remote)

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

def partition(ms: List<&2, Sample>, +keys: List<&2, I.Key>, +remote: List<&2, ServerMatch>) -> RulePartition:
  match ms:
    case Nil{}:
      RulePartition{[], []}
    case +m <> t:
      partition.put(partition(t, keys, remote), keys_match(keys, m, remote), m)

def partition_matched(p: RulePartition) -> List<&2, U32>:
  RulePartition{matched, _} = p
  matched

def partition_remaining(p: RulePartition) -> List<&2, Sample>:
  RulePartition{_, remaining} = p
  remaining

def match_rules(rs: List<&2, Ready>, ms: List<&2, Sample>, +remote: List<&2, ServerMatch>)
  -> List<&2, Ops.RuleMatch>:
  match rs:
    case Nil{}:
      []
    case RuleReady{name, keys, label, operation} <> t:
      +split = partition(ms, keys, remote)
      Ops.RuleMatch{name, label, operation, partition_matched(split)} <>
        match_rules(t, partition_remaining(split), remote)
