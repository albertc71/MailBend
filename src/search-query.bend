# Compile bounded Boolean search expressions to typed IMAP keys.

import Base
import ./codec.bend as C
import ./folder-status.bend as FolderStatus
import ./imap.bend as I
import ./json.bend as J
import ./search-cursor.bend as SC

def Keys() -> Data:
  Result<&2, &2, String, List<&2, I.Key>>

def Criterion() -> Data:
  Result<&2, &2, String, I.Key>

def negated(k: I.Key) -> I.Key:
  match k:
    case I.KNot{inner}:
      inner
    case I.KSeen{}:
      I.KUnseen{}
    case I.KUnseen{}:
      I.KSeen{}
    case I.KFlagged{}:
      I.KUnflagged{}
    case I.KUnflagged{}:
      I.KFlagged{}
    case I.KAnswered{}:
      I.KUnanswered{}
    case I.KUnanswered{}:
      I.KAnswered{}
    case I.KDraft{}:
      I.KUndraft{}
    case I.KUndraft{}:
      I.KDraft{}
    case I.KKeyword{s}:
      I.KUnkeyword{s}
    case I.KUnkeyword{s}:
      I.KKeyword{s}
    case _:
      I.KNot{k}

def conjunction(keys: List<&2, I.Key>) -> I.Key:
  match keys:
    case Nil{}:
      I.KAll{}
    case one <> Nil{}:
      one
    case first <> rest:
      I.KAnd{first, conjunction(rest)}

# Keep adjacent alternatives in wire order and leave AND and NOT operands intact.
def disjunction.onto(key: I.Key, tail: Maybe<&2, I.Key>) -> I.Key:
  match key tail:
    case I.KOr{a, b} _:
      disjunction.onto(a, Some{disjunction.onto(b, tail)})
    case _ None{}:
      key
    case _ Some{right}:
      I.KOr{key, right}

def disjunction(keys: List<&2, I.Key>) -> I.Key:
  match keys:
    case Nil{}:
      I.KAll{}
    case one <> Nil{}:
      disjunction.onto(one, None{})
    case first <> rest:
      disjunction.onto(first, Some{disjunction(rest)})

def u32_value.if(ok: Bool, s: String) -> Maybe<&2, U32>:
  match ok:
    case True{}:
      U32.read(s)
    case False{}:
      None{}

def u32_value(+s: String) -> Maybe<&2, U32>:
  u32_value.if(SC.fits(s, 10n) && C.all_digits(s), s)

def numeric(n: Maybe<&2, U32>, key: U32 -> I.Key) -> Criterion():
  match n:
    case Some{x}:
      Done{key(x)}
    case None{}:
      Fail{"expected a non-negative 32-bit integer"}

def date(d: Maybe<&2, String>, key: String -> I.Key) -> Criterion():
  match d:
    case Some{wire}:
      Done{key(wire)}
    case None{}:
      Fail{"expected a date like 2026-02-01"}

def calendar.same(civil: U32 & (U32 & U32), y: U32, m: U32, d: U32) -> Bool:
  (year, (month, day)) = civil
  U32.is_eq(year, y) && U32.is_eq(month, m) && U32.is_eq(day, d)

def calendar.numbers(y: Maybe<&2, U32>, m: Maybe<&2, U32>, d: Maybe<&2, U32>) -> Bool:
  match y m d:
    case Some{+year} Some{+month} Some{+day}:
      # The 400-year cycle preserves leap days and keeps date math unsigned.
      +shifted = (2000 + year % 400 : U32)
      C.between(year, 1, 9999) && C.between(month, 1, 12) && C.between(day, 1, 31) &&
        calendar.same(C.civil(C.days_from_civil(shifted, month, day)), shifted, month, day)
    case _ _ _:
      False{}

def calendar.parts(parts: List<&2, String>) -> Bool:
  match parts:
    case +y <> +m <> +d <> Nil{}:
      Nat.is_eq(String.length(y), 4n) && Nat.is_eq(String.length(m), 2n) &&
        Nat.is_eq(String.length(d), 2n) &&
        calendar.numbers(u32_value(y), u32_value(m), u32_value(d))
    case _:
      False{}

def calendar.checked(fits: Bool, +s: String) -> Maybe<&2, String>:
  match fits:
    case True{}:
      Bool.pick(Maybe<&2, String>, calendar.parts(String.split(s, '-')), I.imap_date(s), None{})
    case False{}:
      None{}

def calendar_date(+s: String) -> Maybe<&2, String>:
  calendar.checked(SC.fits(s, 10n), s)

def keyword.if(ok: Bool, s: String, key: String -> I.Key) -> Criterion():
  match ok:
    case True{}:
      Done{key(s)}
    case False{}:
      Fail{"expected a single IMAP keyword of at most 64 ASCII characters"}

def keyword(s: String, key: String -> I.Key) -> Criterion():
  +word = String.take(s, 65n)
  keyword.if(Nat.is_le(String.length(word), 64n) && FolderStatus.atom_word(word), word, key)

def age.checked(ok: Bool, n: U32, scale: U32) -> Maybe<&2, U32>:
  match ok:
    case True{}:
      Some{(n * scale : U32)}
    case False{}:
      None{}

def age.number(n: Maybe<&2, U32>, +scale: U32) -> Maybe<&2, U32>:
  match n:
    case Some{+x}:
      age.checked(C.between(x, 1, (4294967295 / scale : U32)), x, scale)
    case None{}:
      None{}

def age.days(rev: String) -> Maybe<&2, U32>:
  match rev:
    case SCon{'d', rest}:
      age.number(u32_value(String.reverse(rest)), 86400)
    case SCon{'w', rest}:
      age.number(u32_value(String.reverse(rest)), 604800)
    case _:
      None{}

def age.put(seconds: Maybe<&2, U32>, key: U32 -> I.Key) -> Criterion():
  match seconds:
    case Some{n}:
      Done{key(n)}
    case None{}:
      Fail{"expected a positive relative age like 7d or 2w within the 32-bit seconds limit"}

def age.bounded(fits: Bool, s: String) -> Maybe<&2, U32>:
  match fits:
    case True{}:
      age.days(String.reverse(String.to_lower(s)))
    case False{}:
      None{}

def age(+s: String, key: U32 -> I.Key) -> Criterion():
  age.put(age.bounded(SC.fits(s, 11n), s), key)

def is_flag.of(i: U32) -> Criterion():
  match i:
    case 0:
      Done{I.KUnseen{}}
    case 1:
      Done{I.KSeen{}}
    case 2:
      Done{I.KFlagged{}}
    case 3:
      Done{I.KAnswered{}}
    case 4:
      Done{I.KUnanswered{}}
    case 5:
      Done{I.KDraft{}}
    case _:
      Fail{"unknown is: flag"}

def is_flag(value: String) -> Criterion():
  is_flag.of(C.index_of(value, ["unread", "read", "flagged", "answered", "unanswered", "draft"]))

def string_key.of(i: U32, value: String) -> Criterion():
  match i:
    case 0:
      Done{I.KFrom{value}}
    case 1:
      Done{I.KNot{I.KFrom{value}}}
    case 2:
      Done{I.KTo{value}}
    case 3:
      Done{I.KCc{value}}
    case 4:
      Done{I.KSubject{value}}
    case 5:
      Done{I.KBody{value}}
    case 6:
      Done{I.KText{value}}
    case 7:
      is_flag(String.to_lower(value))
    case 8:
      keyword(value, s => I.KKeyword{s})
    case 9:
      numeric(u32_value(value), n => I.KLarger{n})
    case 10:
      numeric(u32_value(value), n => I.KSmaller{n})
    case 11:
      date(calendar_date(value), s => I.KSince{s})
    case 12:
      date(calendar_date(value), s => I.KBefore{s})
    case 13:
      date(calendar_date(value), s => I.KSentSince{s})
    case 14:
      date(calendar_date(value), s => I.KSentBefore{s})
    case 15:
      age(value, n => I.KYounger{n})
    case 16:
      age(value, n => I.KOlder{n})
    case _:
      Fail{"unknown field"}

def string_key(field: String, value: String) -> Criterion():
  string_key.of(C.index_of(field, [
    "from", "not_from", "to", "cc", "subject", "body", "text", "is", "tag", "larger",
    "smaller", "since", "before", "sent_since", "sent_before", "newer_than", "older_than"
  ]), value)

# Token positions count Unicode characters from 1.
type Token is Data:
  QWord{pos: U32, text: String}
  QOpen{pos: U32}
  QClose{pos: U32}
  QMinus{pos: U32}

type Mode is Data:
  QPlain{}
  QQuoted{}
  QEscaped{}
  QClosed{}

type Lexer is Data:
  QLex{mode: Mode, start: U32, rev: String, tokens: List<&2, Token>}
  QLexError{message: String}

def problem(pos: U32, reason: String) -> String:
  "query at position " ++ U32.show(pos) ++ ": " ++ reason

def emit_word(rev: String, start: U32, tokens: List<&2, Token>) -> List<&2, Token>:
  match rev:
    case SNil{}:
      tokens
    case _:
      QWord{start, String.reverse(rev)} <> tokens

def lex.boundary(
  token: Maybe<&2, Token>, rev: String, start: U32, tokens: List<&2, Token>
) -> Lexer:
  match token:
    case None{}:
      QLex{QPlain{}, 0, "", emit_word(rev, start, tokens)}
    case Some{t}:
      QLex{QPlain{}, 0, "", t <> emit_word(rev, start, tokens)}

def lex.quote.if(has_value: Bool, pos: U32, start: U32, tail: String,
  tokens: List<&2, Token>) -> Lexer:
  match has_value:
    case True{}:
      QLexError{problem(pos, "quote must start a field value")}
    case False{}:
      QLex{QQuoted{}, start, SCon{':', tail}, tokens}

def lex.begin_quote(rev: String, pos: U32, start: U32, tokens: List<&2, Token>) -> Lexer:
  match rev:
    case SCon{':', +t}:
      lex.quote.if(String.contains(t, ":"), pos, start, t, tokens)
    case _:
      QLexError{problem(pos, "quote must start a field value")}

def lex.plain(
  c: Char, pos: U32, start: U32, rev: String, tokens: List<&2, Token>
) -> Lexer:
  match c rev:
    case ' ' _:
      lex.boundary(None{}, rev, start, tokens)
    case '\t' _:
      lex.boundary(None{}, rev, start, tokens)
    case '\r' _:
      lex.boundary(None{}, rev, start, tokens)
    case '\n' _:
      lex.boundary(None{}, rev, start, tokens)
    case '(' _:
      lex.boundary(Some{QOpen{pos}}, rev, start, tokens)
    case ')' _:
      lex.boundary(Some{QClose{pos}}, rev, start, tokens)
    case '-' SNil{}:
      QLex{QPlain{}, 0, "", QMinus{pos} <> tokens}
    case '"' _:
      lex.begin_quote(rev, pos, start, tokens)
    case _ SNil{}:
      QLex{QPlain{}, pos, SCon{c, ""}, tokens}
    case _ _:
      QLex{QPlain{}, start, SCon{c, rev}, tokens}

def lex.closed(c: Char, pos: U32, start: U32, rev: String, tokens: List<&2, Token>)
  -> Lexer:
  match c:
    case ' ':
      lex.boundary(None{}, rev, start, tokens)
    case '\t':
      lex.boundary(None{}, rev, start, tokens)
    case '\r':
      lex.boundary(None{}, rev, start, tokens)
    case '\n':
      lex.boundary(None{}, rev, start, tokens)
    case ')':
      lex.boundary(Some{QClose{pos}}, rev, start, tokens)
    case _:
      QLexError{problem(pos, "expected whitespace or ) after quoted value")}

def lex.step(c: Char, pos: U32, mode: Mode, start: U32, rev: String, tokens: List<&2, Token>)
  -> Lexer:
  match c mode:
    case '\0' _:
      QLexError{problem(pos, "NUL is not allowed")}
    case _ QPlain{}:
      lex.plain(c, pos, start, rev, tokens)
    case _ QClosed{}:
      lex.closed(c, pos, start, rev, tokens)
    case '"' QQuoted{}:
      QLex{QClosed{}, start, rev, tokens}
    case '\\' QQuoted{}:
      QLex{QEscaped{}, start, rev, tokens}
    case _ QQuoted{}:
      QLex{QQuoted{}, start, SCon{c, rev}, tokens}
    case '"' QEscaped{}:
      QLex{QQuoted{}, start, SCon{'"', rev}, tokens}
    case '\\' QEscaped{}:
      QLex{QQuoted{}, start, SCon{'\\', rev}, tokens}
    case _ QEscaped{}:
      QLexError{problem(pos, "only backslash and double quote can be escaped")}

def lex.go(s: String, +pos: U32, state: Lexer)
  -> Result<&2, &2, String, List<&2, Token>>:
  match s state:
    case _ QLexError{m}:
      Fail{m}
    case SNil{} QLex{QQuoted{}, _, _, _}:
      Fail{problem(pos, "missing closing quote")}
    case SNil{} QLex{QEscaped{}, _, _, _}:
      Fail{problem(pos, "incomplete escape")}
    case SNil{} QLex{_, start, rev, tokens}:
      Done{List.reverse(&2, Token, emit_word(rev, start, tokens))}
    case SCon{c, tail} QLex{mode, start, rev, tokens}:
      lex.go(tail, (pos + 1 : U32), lex.step(c, pos, mode, start, rev, tokens))

# Match the legacy structured order for conjunctions. Preserve the order of
# alternatives and repeated fields so the normal form does not depend on sorting text values.
def rank(k: I.Key) -> U32:
  match k:
    case I.KFrom{_}:
      1
    case I.KTo{_}:
      2
    case I.KCc{_}:
      3
    case I.KSubject{_}:
      4
    case I.KBody{_}:
      5
    case I.KText{_}:
      6
    case I.KSeen{}:
      7
    case I.KUnseen{}:
      7
    case I.KFlagged{}:
      8
    case I.KUnflagged{}:
      8
    case I.KAnswered{}:
      9
    case I.KUnanswered{}:
      9
    case I.KDraft{}:
      10
    case I.KUndraft{}:
      10
    case I.KSince{_}:
      11
    case I.KBefore{_}:
      12
    case I.KNot{I.KFrom{_}}:
      13
    case I.KKeyword{_}:
      14
    case I.KUnkeyword{_}:
      15
    case I.KHeader{_, _}:
      16
    case I.KLarger{_}:
      17
    case I.KSmaller{_}:
      18
    case I.KSentSince{_}:
      19
    case I.KSentBefore{_}:
      20
    case I.KYounger{_}:
      21
    case I.KOlder{_}:
      22
    case I.KOr{_, _}:
      24
    case _:
      23

# An AND at the top level is already expressed by the search key list.
# Conjunctions under OR and NOT must still render as grouped keys.
def flatten_key(k: I.Key, tail: List<&2, I.Key>) -> List<&2, I.Key>:
  match k:
    case I.KAnd{a, b}:
      flatten_key(a, flatten_key(b, tail))
    case _:
      k <> tail

def flatten_keys(keys: List<&2, I.Key>) -> List<&2, I.Key>:
  match keys:
    case Nil{}:
      []
    case k <> rest:
      flatten_key(k, flatten_keys(rest))

def canonical(keys: List<&2, I.Key>) -> List<&2, I.Key>:
  List.sort(~I.Key, ~(a => b => U32.is_le(rank(a), rank(b))), flatten_keys(keys))

def ordered(reverse_keys: List<&2, I.Key>) -> List<&2, I.Key>:
  canonical(List.reverse(&2, I.Key, reverse_keys))

type QFrame is Data:
  QFrame{start: U32, invert: Maybe<&2, Bool>, pending: Maybe<&2, Bool>, ands: List<&2, I.Key>,
    ors: List<&2, I.Key>}

type Parse is Data:
  QIn{frame: QFrame, parents: List<&2, QFrame>}
  QBad{message: String}

def frame_keys(ands: List<&2, I.Key>, ors: List<&2, I.Key>) -> List<&2, I.Key>:
  match ors:
    case Nil{}:
      ordered(ands)
    case _:
      [disjunction(List.reverse(&2, I.Key, conjunction(ordered(ands)) <> ors))]

def add_negation(invert: Maybe<&2, Bool>, k: I.Key) -> I.Key:
  match invert:
    case Some{True{}}:
      negated(k)
    case _:
      k

def frame_add(f: QFrame, k: I.Key) -> QFrame:
  QFrame{start, invert, pending, ands, ors} = f
  QFrame{start, invert, None{}, add_negation(pending, k) <> ands, ors}

def missing(pending: Maybe<&2, Bool>, ands: List<&2, I.Key>) -> Bool:
  match pending ands:
    case None{} _ <> _:
      False{}
    case _ _:
      True{}

def parse.or(incomplete: Bool, pos: U32, frame: QFrame, parents: List<&2, QFrame>) -> Parse:
  match incomplete:
    case True{}:
      QBad{problem(pos, "OR needs a term before it")}
    case False{}:
      QFrame{start, invert, _, ands, ors} = frame
      QIn{QFrame{start, invert, None{}, [], conjunction(ordered(ands)) <> ors}, parents}

def toggle(pending: Maybe<&2, Bool>) -> Maybe<&2, Bool>:
  match pending:
    case None{}:
      Some{True{}}
    case Some{b}:
      Some{Bool.not(b)}

def parse.not(f: QFrame, parents: List<&2, QFrame>) -> Parse:
  QFrame{start, invert, pending, ands, ors} = f
  QIn{QFrame{start, invert, toggle(pending), ands, ors}, parents}

def frame_group(invert: Maybe<&2, Bool>, f: QFrame, keys: List<&2, I.Key>) -> QFrame:
  match invert f:
    case Some{True{}} _:
      frame_add(f, negated(conjunction(keys)))
    case _ QFrame{start, outer, pending, ands, ors}:
      QFrame{start, outer, pending,
        List.append(&2, I.Key, List.reverse(&2, I.Key, keys), ands), ors}

def parse.close(
  incomplete: Bool, pos: U32, frame: QFrame, parents: List<&2, QFrame>
) -> Parse:
  match incomplete frame parents:
    case _ _ Nil{}:
      QBad{problem(pos, "unexpected )")}
    case True{} _ _:
      QBad{problem(pos, "expected a term before )")}
    case False{} QFrame{_, invert, _, ands, ors} parent <> rest:
      QIn{frame_group(invert, parent, frame_keys(ands, ors)), rest}

def word_key.value(empty: Bool, field: String, value: String) -> Criterion():
  match empty:
    case True{}:
      Fail{"missing field value"}
    case False{}:
      string_key(String.to_lower(field), value)

def word_key(parts: List<&2, String>) -> Criterion():
  match parts:
    case field <> v <> rest:
      +value = String.join(v <> rest, ":")
      word_key.value(String.is_empty(value), field, value)
    case _:
      Fail{"expected a field:value term"}

def parse.word(k: Criterion(), pos: U32, frame: QFrame, parents: List<&2, QFrame>) -> Parse:
  match k:
    case Fail{m}:
      QBad{problem(pos, m)}
    case Done{key}:
      QIn{frame_add(frame, key), parents}

def parse.or.start(pos: U32, frame: QFrame, parents: List<&2, QFrame>) -> Parse:
  QFrame{start, invert, +pending, +ands, ors} = frame
  parse.or(missing(pending, ands), pos, QFrame{start, invert, pending, ands, ors}, parents)

def parse.term.of(
  i: U32, raw: String, pos: U32, frame: QFrame, parents: List<&2, QFrame>
) -> Parse:
  match i:
    case 0:
      parse.or.start(pos, frame, parents)
    case 1:
      parse.not(frame, parents)
    case _:
      parse.word(word_key(String.split(raw, ':')), pos, frame, parents)

def parse.term(
  word: String, raw: String, pos: U32, frame: QFrame, parents: List<&2, QFrame>
) -> Parse:
  parse.term.of(C.index_of(word, ["or", "not"]), raw, pos, frame, parents)

def parse.step(t: Token, frame: QFrame, parents: List<&2, QFrame>) -> Parse:
  match t frame:
    case QOpen{pos} QFrame{start, invert, pending, ands, ors}:
      QIn{QFrame{pos, pending, None{}, [], []}, QFrame{start, invert, None{}, ands, ors} <> parents}
    case QClose{pos} QFrame{start, invert, +pending, +ands, ors}:
      parse.close(missing(pending, ands), pos, QFrame{start, invert, pending, ands, ors}, parents)
    case QMinus{_} _:
      parse.not(frame, parents)
    case QWord{pos, +raw} _:
      parse.term(String.to_lower(raw), raw, pos, frame, parents)

def parse.finish(incomplete: Bool, end: U32, ands: List<&2, I.Key>, ors: List<&2, I.Key>)
  -> Keys():
  match incomplete:
    case True{}:
      Fail{problem(end, "expected a term")}
    case False{}:
      Done{frame_keys(ands, ors)}

def parse.go(ts: List<&2, Token>, state: Parse, end: U32) -> Keys():
  match ts state:
    case _ QBad{m}:
      Fail{m}
    case Nil{} QIn{QFrame{start, _, _, _, _}, _ <> _}:
      Fail{problem(start, "missing closing parenthesis")}
    case Nil{} QIn{QFrame{_, _, pending, +ands, ors}, Nil{}}:
      parse.finish(missing(pending, ands), end, ands, ors)
    case first <> rest QIn{frame, parents}:
      parse.go(rest, parse.step(first, frame, parents), end)

def compile.if(fits: Bool, +query: String) -> Keys():
  match fits:
    case False{}:
      Fail{problem(1025, "query exceeds 1024 characters")}
    case True{}:
      do Result<&2, &2, String, List<&2, I.Key>>:
        tokens : List<&2, Token> <- lex.go(query, 1, QLex{QPlain{}, 0, "", []})
        parse.go(tokens, QIn{QFrame{0, None{}, None{}, [], []}, []},
          (U32.from_nat(String.length(query)) + 1 : U32))

def compile(+query: String) -> Keys():
  compile.if(SC.fits(query, 1024n), query)

# Structured criteria use the same constructors as the query language.
# The legacy fields stay in Tools.keys_of to preserve their input behavior.

def optional_key.named(k: Criterion(), name: String) -> Keys():
  match k:
    case Done{key}:
      Done{[key]}
    case Fail{m}:
      Fail{name ++ ": " ++ m}

def optional_key(v: Maybe<&2, J.Json>, +name: String) -> Keys():
  match v:
    case None{}:
      Done{[]}
    case Some{J.JStr{s}}:
      optional_key.named(string_key(name, s), name)
    case Some{J.JNum{s}}:
      optional_key.named(string_key(name, s), name)
    case _:
      Fail{name ++ ": invalid criterion"}

def extra_keys.each(+args: J.Json, names: List<&2, String>) -> Keys():
  match names:
    case Nil{}:
      Done{[]}
    case +name <> tail:
      do Result<&2, &2, String, List<&2, I.Key>>:
        head : List<&2, I.Key> <- optional_key(J.get(args, name), name)
        rest : List<&2, I.Key> <- extra_keys.each(args, tail)
        return List.append(&2, I.Key, head, rest)

def header_chars(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{':', _}:
      False{}
    case SCon{c, tail}:
      C.between(C.u(c), 33, 126) && header_chars(tail)

def no_nul(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{'\0', _}:
      False{}
    case SCon{_, tail}:
      no_nul(tail)

def header.checked(valid: Bool, name: String, value: String) -> Criterion():
  match valid:
    case True{}:
      Done{I.KHeader{name, value}}
    case False{}:
      Fail{"expected an ASCII field name and a value without NUL"}

def header.fields(name: Maybe<&2, String>, value: Maybe<&2, String>) -> Criterion():
  match name value:
    case Some{+n} Some{+v}:
      header.checked(Bool.not(String.is_empty(n)) && SC.fits(n, 78n) &&
        header_chars(n) && no_nul(v), n, v)
    case _ _:
      Fail{"expected name and value strings"}

def header.read(v: J.Json) -> Criterion():
  match v:
    case J.JObj{J.JCons{a, J.JCons{b, J.JEnd{}}}}:
      +obj = J.obj([a, b])
      header.fields(J.as_str(J.get(obj, "name")), J.as_str(J.get(obj, "value")))
    case _:
      Fail{"expected an object containing only name and value"}

def header(v: Maybe<&2, J.Json>) -> Keys():
  match v:
    case None{}:
      Done{[]}
    case Some{v}:
      optional_key.named(header.read(v), "header")

def extra_text(name: String, v: Maybe<&2, J.Json>, key: String -> I.Key) -> Keys():
  match v:
    case None{}:
      Done{[]}
    case Some{J.JStr{s}}:
      optional_key.named(keyword(s, key), name)
    case _:
      Fail{name ++ ": expected a keyword string"}

def not_from(v: Maybe<&2, J.Json>) -> Keys():
  match v:
    case None{}:
      Done{[]}
    case Some{J.JStr{+s}}:
      Bool.pick(Keys(), no_nul(s) && Bool.not(String.is_empty(s)), Done{[I.KNot{I.KFrom{s}}]},
        Fail{"not_from: expected a nonempty sender without NUL"})
    case _:
      Fail{"not_from: expected a sender string"}

def extra_keys(+args: J.Json) -> Keys():
  do Result<&2, &2, String, List<&2, I.Key>>:
    sender : List<&2, I.Key> <- not_from(J.get(args, "not_from"))
    yes : List<&2, I.Key> <- extra_text("keyword", J.get(args, "keyword"), s => I.KKeyword{s})
    no : List<&2, I.Key> <- extra_text("unkeyword", J.get(args, "unkeyword"), s => I.KUnkeyword{s})
    hdr : List<&2, I.Key> <- header(J.get(args, "header"))
    rest : List<&2, I.Key> <- extra_keys.each(args,
      ["larger", "smaller", "sent_since", "sent_before", "newer_than", "older_than"])
    return List.concat(&2, I.Key, [sender, yes, no, hdr, rest])

def group_field.of(kind: U32, v: J.Json) -> Bool:
  match kind v:
    case 0 J.JStr{s}:
      no_nul(s)
    case 1 J.JStr{_}:
      True{}
    case 2 J.JBool{_}:
      True{}
    case 3 J.JObj{_}:
      True{}
    case 4 J.JNum{_}:
      True{}
    case _ _:
      False{}

# The value kind each criterion takes: 0 a string without NUL, 1 any string,
# 2 a Boolean, 3 an object, 4 a number, 5 none.
def group_field.kind(+name: String) -> U32:
  Bool.pick(U32, C.is_in(name, ["from", "to", "cc", "subject", "body", "text"]), 0,
    Bool.pick(U32, C.is_in(name, [
      "since", "before", "not_from", "keyword", "unkeyword", "sent_since", "sent_before",
      "newer_than", "older_than"
    ]), 1,
      Bool.pick(U32, C.is_in(name, ["seen", "unseen", "flagged", "answered", "unanswered", "draft"]), 2,
        Bool.pick(U32, C.is_in(name, ["header"]), 3,
          Bool.pick(U32, C.is_in(name, ["larger", "smaller"]), 4, 5)))))

def group_field(name: String, v: J.Json) -> Bool:
  group_field.of(group_field.kind(name), v)

def group_shape_problem() -> String:
  "expected an object containing only supported search criteria"

def GroupCheck() -> Data:
  Result<&2, &2, String, Unit>

def group_field.check(valid: Bool, repeated: Bool, name: String) -> GroupCheck():
  match valid repeated:
    case False{} _:
      Fail{group_shape_problem()}
    case True{} True{}:
      Fail{"\"" ++ name ++ "\" is given more than once"}
    case True{} False{}:
      Done{Unit{}}

def group_fields(xs: J.Json) -> GroupCheck():
  match xs:
    case J.JEnd{}:
      Done{Unit{}}
    case J.JCons{J.JKv{+name, value}, +tail}:
      do Result<&2, &2, String, Unit>:
        group_field.check(group_field(name, value), Maybe.is_some(&2, J.Json, J.find(tail, name)),
          name)
        group_fields(tail)
    case _:
      Fail{group_shape_problem()}

def check_group(v: J.Json) -> GroupCheck():
  match v:
    case J.JObj{fields}:
      group_fields(fields)
    case _:
      Fail{group_shape_problem()}

def query_key(v: Maybe<&2, J.Json>) -> Keys():
  match v:
    case None{}:
      Done{[]}
    case Some{J.JStr{s}}:
      compile(s)
    case _:
      Fail{problem(1, "expected a string")}

# Relative criteria retain their normalised interval for cursor binding. The
# fallback converts the boundary to a UTC day for date-only IMAP SEARCH.
def relative(k: I.Key) -> Bool:
  match k:
    case I.KYounger{_}:
      True{}
    case I.KOlder{_}:
      True{}
    case I.KAnd{a, b}:
      relative(a) || relative(b)
    case I.KOr{a, b}:
      relative(a) || relative(b)
    case I.KNot{inner}:
      relative(inner)
    case _:
      False{}

def cutoff.wire(civil: U32 & (U32 & U32)) -> String:
  (y, (m, d)) = civil
  U32.show(d) ++ "-" ++ C.month_name(m) ++ "-" ++ U32.show((y - 400 : U32))

def cutoff(+now: U32, +age: U32) -> String:
  # One Gregorian cycle keeps the unsigned day count valid even before 1970.
  early = U32.is_lt((now % 86400 : U32), (age % 86400 : U32))
  day = (146097 + now / 86400 - age / 86400 - Bool.to_u32(early) : U32)
  cutoff.wire(C.civil(day))

def date_fallback(k: I.Key, +now: U32) -> I.Key:
  match k:
    case I.KYounger{age}:
      I.KSince{cutoff(now, age)}
    case I.KOlder{age}:
      I.KBefore{cutoff(now, age)}
    case I.KAnd{a, b}:
      I.KAnd{date_fallback(a, now), date_fallback(b, now)}
    case I.KOr{a, b}:
      I.KOr{date_fallback(a, now), date_fallback(b, now)}
    case I.KNot{inner}:
      I.KNot{date_fallback(inner, now)}
    case _:
      k

def fallback_keys(keys: List<&2, I.Key>, +now: U32) -> List<&2, I.Key>:
  match keys:
    case Nil{}:
      []
    case k <> rest:
      date_fallback(k, now) <> fallback_keys(rest, now)
