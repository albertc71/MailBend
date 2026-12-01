import Base
import ./imap.bend as I
import ./folder-status.bend as Status

def modseq(+s: String) -> Maybe<&2, String>:
  +decimal = Status.trim_zero(s)
  Bool.pick(Maybe<&2, String>, Status.digits(s) && Bool.not(String.eq(decimal, "0")) &&
    Status.decimal_le(decimal, "9223372036854775807"), Some{decimal}, None{})

def checkpoint(s: String) -> Maybe<&2, String>:
  match s:
    case SNil{}:
      None{}
    case SCon{'0', _}:
      None{}
    case _:
      modseq(s)

def uid(+s: String) -> Maybe<&2, U32>:
  match s:
    case SCon{'0', _}:
      None{}
    case _:
      I.quota_number(I.VAtom{s})

def code_boundary(s: String) -> Bool:
  match s:
    case SCon{']', SNil{}}:
      True{}
    case SCon{']', SCon{' ', _}}:
      True{}
    case _:
      False{}

def code_matches(+text: String, +code: String) -> Bool:
  I.upper_starts(text, "* OK [" ++ String.to_upper(code)) &&
    code_boundary(String.drop(text, (6n + String.length(code) : Nat)))

def code_value(+text: String, +name: String) -> Maybe<&2, String>:
  +code = I.resp_code(String.drop(text, 5n))
  Bool.pick(Maybe<&2, String>, I.upper_starts(code, name ++ " ") && code_matches(text, code),
    Some{I.after_space(code)}, None{})

def code_once(lines: List<&2, I.RLine>, +name: String, found: Maybe<&2, String>, +seen: Bool)
  -> Maybe<&2, String>:
  match lines:
    case Nil{}:
      found
    case I.RLine{+text, Nil{}} <> rest:
      +hit = I.upper_starts(text, "* OK [" ++ name ++ " ")
      next = Bool.pick(Maybe<&2, String>, hit,
        Bool.pick(Maybe<&2, String>, seen, None{}, code_value(text, name)), found)
      code_once(rest, name, next, hit || seen)
    case _ <> rest:
      code_once(rest, name, found, seen)

def uidvalidity(lines: List<&2, I.RLine>) -> Maybe<&2, U32>:
  Maybe.bind(&2, String, U32, code_once(lines, "UIDVALIDITY", None{}, False{}), s => uid(s))

def highest(lines: List<&2, I.RLine>) -> Maybe<&2, String>:
  Maybe.bind(&2, String, String, code_once(lines, "HIGHESTMODSEQ", None{}, False{}), s => modseq(s))

def no_modseq(lines: List<&2, I.RLine>) -> Bool:
  match lines:
    case Nil{}:
      False{}
    case I.RLine{text, Nil{}} <> rest:
      code_matches(text, "NOMODSEQ") || no_modseq(rest)
    case _ <> rest:
      no_modseq(rest)

type Span is Data:
  Span{first: U32, last: U32}

def span(parts: List<&2, String>) -> Maybe<&2, Span>:
  match parts:
    case s <> Nil{}:
      do Maybe<&2, Span>:
        +n : U32 <- uid(s)
        return Span{n, n}
    case a <> b <> Nil{}:
      do Maybe<&2, Span>:
        +lo : U32 <- uid(a)
        +hi : U32 <- uid(b)
        return Bool.pick(Span, U32.is_le(lo, hi), Span{lo, hi}, Span{hi, lo})
    case _:
      None{}

def in_span(+n: U32, s: Span) -> Bool:
  match s:
    case Span{lo, hi}:
      U32.is_le(lo, n) && U32.is_le(n, hi)

def in_spans(+n: U32, spans: List<&2, Span>) -> Bool:
  match spans:
    case Nil{}:
      False{}
    case s <> rest:
      in_span(n, s) || in_spans(n, rest)

def spans(parts: List<&2, String>) -> Maybe<&2, List<&2, Span>>:
  match parts:
    case Nil{}:
      Some{[]}
    case token <> rest:
      do Maybe<&2, List<&2, Span>>:
        parsed : Span <- span(String.split(token, ':'))
        tail : List<&2, Span> <- spans(rest)
        return parsed <> tail

def vanished_set(set: String) -> Maybe<&2, List<&2, Span>>:
  match set:
    case SNil{}:
      None{}
    case _:
      spans(String.split(set, ','))

def vanished_line(+text: String, lits: List<&2, String>)
  -> Maybe<&2, List<&2, Span>>:
  match lits:
    case Nil{}:
      Bool.pick(Maybe<&2, List<&2, Span>>, I.upper_starts(text, "VANISHED "),
        vanished_set(String.drop(text, Bool.pick(Nat, I.upper_starts(text, "VANISHED (EARLIER) "), 19n, 9n))),
        None{})
    case _:
      None{}

# Parse the wire before constructing an observation. The shared FETCH
# tokenizer intentionally allows forms that cannot establish checkpoint evidence.
type FetchWord is Data:
  FetchWord{word: String, rest: String}

def fetch_word_char(text: String, section: Bool) -> Bool:
  match text:
    case SCon{+c, _}:
      Status.atom_char(c) && Bool.not(section && Char.is_eq(c, '['))
    case SNil{}:
      False{}

def fetch_word.go(text: String, take: Bool, +section: Bool, rev: String) -> FetchWord:
  match text take:
    case SCon{c, +rest} True{}:
      fetch_word.go(rest, fetch_word_char(rest, section), section, SCon{c, rev})
    case rest _:
      FetchWord{String.reverse(rev), rest}

def fetch_word(+text: String, +section: Bool) -> FetchWord:
  fetch_word.go(text, fetch_word_char(text, section), section, "")

type FetchInput is Data:
  FetchInput{text: String, literals: List<&2, String>}

type ValueKind is Data:
  GenericValue{}
  StructureValue{}
  HeaderNames{}

type ValueMode is Data:
  NeedValue{}
  EmptyList{}
  InAtom{}
  AfterTilde{}
  AfterBackslash{}
  InQuote{}
  InEscape{}
  AfterScalar{}
  AfterList{}

type ValueScan is Data:
  ScanValue{mode: ValueMode, lists: List<&2, Unit>, literals: List<&2, String>}
  ValueDone{delimiter: String, literals: List<&2, String>}
  BadValue{}

def value_atom_char(+kind: ValueKind, +c: Char) -> Bool:
  match kind:
    case HeaderNames{}:
      Status.astring_char(c)
    case _:
      Status.atom_char(c)

def value_scalar(lists: List<&2, Unit>, literals: List<&2, String>) -> ValueScan:
  match lists:
    case Nil{}:
      ValueDone{"", literals}
    case stack:
      ScanValue{AfterScalar{}, stack, literals}

def value_close(lists: List<&2, Unit>, lits: List<&2, String>) -> ValueScan:
  match lists:
    case _ <> Nil{}:
      ValueDone{"", lits}
    case _ <> outer:
      ScanValue{AfterList{}, outer, lits}
    case Nil{}:
      BadValue{}

def value_bare_or_literal(marker: Bool, atom: Bool, open: List<&2, Unit>,
  literals: List<&2, String>) -> ValueScan:
  match marker atom literals:
    case True{} _ _ <> rest:
      value_scalar(open, rest)
    case False{} True{} rest:
      ScanValue{InAtom{}, open, rest}
    case _ _ _:
      BadValue{}

def value_backslash(open: List<&2, Unit>, lits: List<&2, String>) -> ValueScan:
  match open:
    case Nil{}:
      BadValue{}
    case _:
      ScanValue{AfterBackslash{}, open, lits}

def value_start(kind: ValueKind, +c: Char, open: List<&2, Unit>, lits: List<&2, String>) -> ValueScan:
  match kind c:
    case GenericValue{} '~':
      ScanValue{AfterTilde{}, open, lits}
    case GenericValue{} '\\':
      value_backslash(open, lits)
    case HeaderNames{} '(':
      BadValue{}
    case _ '(':
      ScanValue{EmptyList{}, Unit{} <> open, lits}
    case _ '"':
      ScanValue{InQuote{}, open, lits}
    case k +ch:
      value_bare_or_literal(Char.is_eq(ch, I.lit_mark()), value_atom_char(k, ch), open, lits)

def value_boundary(c: Char, open: List<&2, Unit>, lits: List<&2, String>) -> ValueScan:
  match c open:
    case ' ' Nil{}:
      ValueDone{" ", lits}
    case ')' Nil{}:
      ValueDone{")", lits}
    case ' ' lists:
      ScanValue{NeedValue{}, lists, lits}
    case ')' lists:
      value_close(lists, lits)
    case _ _:
      BadValue{}

def value_atom_step(kind: ValueKind, +c: Char, open: List<&2, Unit>, lits: List<&2, String>)
  -> ValueScan:
  match c:
    case ' ':
      value_boundary(' ', open, lits)
    case ')':
      value_boundary(')', open, lits)
    case ch:
      Bool.pick(ValueScan, value_atom_char(kind, ch), ScanValue{InAtom{}, open, lits}, BadValue{})

def value_after_tilde(literal: Bool, c: Char, open: List<&2, Unit>, lits: List<&2, String>)
  -> ValueScan:
  match literal lits:
    case True{} _ <> rest:
      value_scalar(open, rest)
    case True{} Nil{}:
      BadValue{}
    case False{} rest:
      value_atom_step(GenericValue{}, c, open, rest)

def value_step(mode: ValueMode, kind: ValueKind, +c: Char,
  open: List<&2, Unit>, lits: List<&2, String>) -> ValueScan:
  match mode kind c:
    case EmptyList{} _ ')':
      value_close(open, lits)
    case EmptyList{} flavor ch:
      value_start(flavor, ch, open, lits)
    case NeedValue{} flavor ch:
      value_start(flavor, ch, open, lits)
    case InAtom{} flavor ch:
      value_atom_step(flavor, ch, open, lits)
    case AfterTilde{} _ +ch:
      value_after_tilde(Char.is_eq(ch, I.lit_mark()), ch, open, lits)
    case AfterBackslash{} _ ch:
      Bool.pick(ValueScan, Status.atom_char(ch), ScanValue{InAtom{}, open, lits}, BadValue{})
    case InQuote{} _ '"':
      value_scalar(open, lits)
    case InQuote{} _ '\\':
      ScanValue{InEscape{}, open, lits}
    case InQuote{} _ ch:
      Bool.pick(ValueScan, Status.quoted_char(ch), ScanValue{InQuote{}, open, lits}, BadValue{})
    case InEscape{} _ ch:
      Bool.pick(ValueScan, Char.is_eq(ch, '"') || Char.is_eq(ch, '\\'), ScanValue{InQuote{}, open, lits}, BadValue{})
    case AfterList{} _ '(':
      ScanValue{EmptyList{}, Unit{} <> open, lits}
    case _ _ ch:
      value_boundary(ch, open, lits)

# Values here contribute only syntax evidence. Consume each framed literal
# exactly once and carry its tail to the next attribute.
def scan_value(text: String, state: ValueScan, +kind: ValueKind) -> Maybe<&2, FetchInput>:
  match text state:
    case rest ValueDone{delimiter, lits}:
      Some{FetchInput{delimiter ++ rest, lits}}
    case SCon{c, rest} ScanValue{mode, open, lits}:
      scan_value(rest, value_step(mode, kind, c, open, lits), kind)
    case _ _:
      None{}

def skip_value(input: FetchInput) -> Maybe<&2, FetchInput>:
  match input:
    case FetchInput{text, lits}:
      scan_value(text, ScanValue{NeedValue{}, [], lits}, GenericValue{})

def skip_structure(input: FetchInput) -> Maybe<&2, FetchInput>:
  match input:
    case FetchInput{SCon{'(', rest}, lits}:
      scan_value(rest, ScanValue{NeedValue{}, [Unit{}], lits}, StructureValue{})
    case _:
      None{}

def skip_quoted(input: FetchInput) -> Maybe<&2, FetchInput>:
  match input:
    case FetchInput{SCon{'"', rest}, lits}:
      scan_value(rest, ScanValue{InQuote{}, [], lits}, GenericValue{})
    case _:
      None{}

def skip_number(word: FetchWord, lits: List<&2, String>) -> Maybe<&2, FetchInput>:
  match word:
    case FetchWord{number, rest}:
      do Maybe<&2, FetchInput>:
        checked : U32 <- I.quota_number(I.VAtom{number})
        return FetchInput{rest, lits}

def skip_nil(word: FetchWord, lits: List<&2, String>) -> Maybe<&2, FetchInput>:
  match word:
    case FetchWord{name, rest}:
      Bool.pick(Maybe<&2, FetchInput>, String.eq(String.to_upper(name), "NIL"),
        Some{FetchInput{rest, lits}}, None{})

def skip_nstring.other(marker: Bool, text: String, lits: List<&2, String>) -> Maybe<&2, FetchInput>:
  match marker text lits:
    case True{} SCon{_, rest} _ <> remaining:
      Some{FetchInput{rest, remaining}}
    case False{} rest remaining:
      skip_nil(fetch_word(rest, False{}), remaining)
    case _ _ _:
      None{}

def skip_nstring(input: FetchInput) -> Maybe<&2, FetchInput>:
  match input:
    case FetchInput{SCon{'"', rest}, lits}:
      scan_value(rest, ScanValue{InQuote{}, [], lits}, GenericValue{})
    case FetchInput{SCon{+c, +rest}, lits}:
      skip_nstring.other(Char.is_eq(c, I.lit_mark()), SCon{c, rest}, lits)
    case _:
      None{}

def skip_binary(input: FetchInput) -> Maybe<&2, FetchInput>:
  match input:
    case FetchInput{SCon{'~', SCon{c, rest}}, _ <> remaining}:
      Bool.pick(Maybe<&2, FetchInput>, Char.is_eq(c, I.lit_mark()),
        Some{FetchInput{rest, remaining}}, None{})
    case value:
      skip_nstring(value)

type SectionKind is Data:
  SimpleSection{}
  FieldSection{}
  InvalidSection{}

def section_kind(words: List<&2, String>, part: Bool, valid: Bool, +parts_only: Bool) -> SectionKind:
  match words valid parts_only:
    case _ False{} _:
      InvalidSection{}
    case Nil{} True{} _:
      Bool.pick(SectionKind, part, SimpleSection{}, InvalidSection{})
    case "HEADER" <> Nil{} True{} False{}:
      SimpleSection{}
    case "TEXT" <> Nil{} True{} False{}:
      SimpleSection{}
    case "MIME" <> Nil{} True{} False{}:
      Bool.pick(SectionKind, part, SimpleSection{}, InvalidSection{})
    case "HEADER" <> "FIELDS" <> Nil{} True{} False{}:
      FieldSection{}
    case "HEADER" <> "FIELDS" <> "NOT" <> Nil{} True{} False{}:
      FieldSection{}
    case n <> rest True{} binary:
      section_kind(rest, True{}, Maybe.is_some(&2, U32, uid(n)), binary)

def partial_syntax(offset: List<&2, String>, rest: String, lits: List<&2, String>)
  -> Maybe<&2, FetchInput>:
  match offset:
    case n <> "" <> Nil{}:
      skip_number(FetchWord{n, rest}, lits)
    case _:
      None{}

def section_partial(word: FetchWord, lits: List<&2, String>) -> Maybe<&2, FetchInput>:
  match word:
    case FetchWord{offset, rest}:
      partial_syntax(String.split(offset, '>'), rest, lits)

def section_close(input: FetchInput, parts_only: Bool) -> Maybe<&2, FetchInput>:
  match input parts_only:
    case FetchInput{SCon{']', SCon{'<', rest}}, lits} False{}:
      section_partial(fetch_word(rest, False{}), lits)
    case FetchInput{SCon{']', rest}, lits} _:
      Some{FetchInput{rest, lits}}
    case _ _:
      None{}

def section_value(kind: SectionKind, text: String, lits: List<&2, String>, parts_only: Bool)
  -> Maybe<&2, FetchInput>:
  match kind text:
    case SimpleSection{} rest:
      section_close(FetchInput{rest, lits}, parts_only)
    case FieldSection{} SCon{' ', SCon{'(', rest}}:
      do Maybe<&2, FetchInput>:
        after : FetchInput <- scan_value(rest, ScanValue{NeedValue{}, [Unit{}], lits}, HeaderNames{})
        section_close(after, parts_only)
    case _ _:
      None{}

def section_word(word: FetchWord, lits: List<&2, String>, +parts_only: Bool)
  -> Maybe<&2, FetchInput>:
  match word:
    case FetchWord{"", rest}:
      section_close(FetchInput{rest, lits}, parts_only)
    case FetchWord{name, rest}:
      kind = section_kind(String.split(String.to_upper(name), '.'), False{}, True{}, parts_only)
      section_value(kind, rest, lits, parts_only)

type FetchAttribute is Data:
  FetchUid{}
  FetchModseq{}
  FetchFlagList{}
  FetchSize{}
  FetchString{}
  FetchBinary{}
  FetchDate{}
  FetchStructure{}
  FetchOther{}

def fetch_attribute_kind(+name: String) -> FetchAttribute:
  Bool.pick(FetchAttribute, String.eq(name, "UID"), FetchUid{},
    Bool.pick(FetchAttribute, String.eq(name, "MODSEQ"), FetchModseq{},
      Bool.pick(FetchAttribute, String.eq(name, "FLAGS"), FetchFlagList{},
        Bool.pick(FetchAttribute, String.eq(name, "RFC822.SIZE"), FetchSize{},
          Bool.pick(FetchAttribute, String.eq(name, "RFC822") || String.eq(name, "RFC822.HEADER") ||
            String.eq(name, "RFC822.TEXT"), FetchString{},
            Bool.pick(FetchAttribute, String.eq(name, "INTERNALDATE"), FetchDate{},
              Bool.pick(FetchAttribute, String.eq(name, "BODY") || String.eq(name, "BODYSTRUCTURE") ||
                String.eq(name, "ENVELOPE"), FetchStructure{}, FetchOther{})))))))

type FetchKey is Data:
  FetchKey{kind: FetchAttribute, input: FetchInput}

def fetch_key.section_value(kind: FetchAttribute, +name: String, text: String, lits: List<&2, String>)
  -> Maybe<&2, FetchKey>:
  match kind:
    case FetchUid{}:
      None{}
    case FetchModseq{}:
      None{}
    case FetchFlagList{}:
      None{}
    case _:
      +binary_size = String.eq(name, "BINARY.SIZE")
      do Maybe<&2, FetchKey>:
        after : FetchInput <- section_word(fetch_word(text, False{}), lits, binary_size)
        return FetchKey{Bool.pick(FetchAttribute, binary_size, FetchSize{},
          Bool.pick(FetchAttribute, String.eq(name, "BODY"), FetchString{},
            Bool.pick(FetchAttribute, String.eq(name, "BINARY"), FetchBinary{}, FetchOther{}))),
          after}

# All names use the same optional section and origin grammar. Standard
# attributes keep their value types, and evidence keys must be bare.
def fetch_key.section(+name: String, text: String, lits: List<&2, String>)
  -> Maybe<&2, FetchKey>:
  match text:
    case SCon{'[', rest}:
      fetch_key.section_value(fetch_attribute_kind(name), name, rest, lits)
    case rest:
      Bool.pick(Maybe<&2, FetchKey>, String.eq(name, "BINARY.SIZE"), None{},
        Some{FetchKey{fetch_attribute_kind(name), FetchInput{rest, lits}}})

def fetch_key.word(word: FetchWord, lits: List<&2, String>) -> Maybe<&2, FetchKey>:
  match word:
    case FetchWord{"", _}:
      None{}
    case FetchWord{raw, rest}:
      +name = String.to_upper(raw)
      # '<' is an atom character, so an origin without a section stays in the word.
      Bool.pick(Maybe<&2, FetchKey>, String.starts_with(name, "UID<") ||
        String.starts_with(name, "FLAGS<") || String.starts_with(name, "MODSEQ<"),
        None{}, fetch_key.section(name, rest, lits))

def fetch_key(input: FetchInput) -> Maybe<&2, FetchKey>:
  match input:
    case FetchInput{text, lits}:
      fetch_key.word(fetch_word(text, True{}), lits)

def flag_word(atom: String) -> Bool:
  match atom:
    case SCon{'\\', rest}:
      Status.atom_word(rest)
    case _:
      Status.atom_word(atom)

def persistent_flags(atoms: List<&2, String>) -> List<&2, String>:
  match atoms:
    case Nil{}:
      []
    case +name <> rest:
      List.filter.put(String, name, persistent_flags(rest), Bool.not(String.eq(String.to_upper(name), "\\RECENT")))

type FetchFlags is Data:
  FetchFlags{flags: List<&2, String>, rest: String}

def scan_flags(text: String, valid: Bool, +rev: String, atoms: List<&2, String>) -> Maybe<&2, FetchFlags>:
  match text valid:
    case SCon{' ', rest} True{}:
      +name = String.reverse(rev)
      scan_flags(rest, flag_word(name), "", name <> atoms)
    case SCon{')', rest} True{}:
      +name = String.reverse(rev)
      flags = List.reverse(&2, String, persistent_flags(name <> atoms))
      Bool.pick(Maybe<&2, FetchFlags>, flag_word(name), Some{FetchFlags{flags, rest}}, None{})
    case SCon{c, rest} True{}:
      scan_flags(rest, True{}, SCon{c, rev}, atoms)
    case _ _:
      None{}

def fetch_flags(text: String) -> Maybe<&2, FetchFlags>:
  match text:
    case SCon{'(', SCon{')', rest}}:
      Some{FetchFlags{[], rest}}
    case SCon{'(', rest}:
      scan_flags(rest, True{}, "", [])
    case _:
      None{}

# Unlike a generic parenthesized value, MODSEQ is exactly "(" 1*DIGIT ")".
def fetch_modseq.finish(result: FetchWord) -> Maybe<&2, String>:
  match result:
    case FetchWord{decimal, SCon{')', rest}}:
      do Maybe<&2, String>:
        checked : String <- modseq(decimal)
        return rest
    case _:
      None{}

def fetch_modseq(text: String) -> Maybe<&2, String>:
  match text:
    case SCon{'(', rest}:
      fetch_modseq.finish(fetch_word(rest, False{}))
    case _:
      None{}

type FetchEvidence is Data:
  FetchEvidence{uid: U32, modseq_seen: Bool, flags: Maybe<&2, List<&2, String>>}

type FetchItem is Data:
  FetchItem{evidence: FetchEvidence, input: FetchInput}

def fetch_flags.item(parsed: FetchFlags, uid: U32, seen: Bool, lits: List<&2, String>) -> FetchItem:
  match parsed:
    case FetchFlags{flags, rest}:
      FetchItem{FetchEvidence{uid, seen, Some{flags}}, FetchInput{rest, lits}}

def fetch_uid.item(word: FetchWord, seen: Bool, flags: Maybe<&2, List<&2, String>>,
  lits: List<&2, String>) -> Maybe<&2, FetchItem>:
  match word:
    case FetchWord{number, rest}:
      do Maybe<&2, FetchItem>:
        id : U32 <- uid(number)
        return FetchItem{FetchEvidence{id, seen, flags}, FetchInput{rest, lits}}

def skipped_value(kind: FetchAttribute, input: FetchInput) -> Maybe<&2, FetchInput>:
  match kind input:
    case FetchSize{} FetchInput{text, lits}:
      skip_number(fetch_word(text, False{}), lits)
    case FetchString{} value:
      skip_nstring(value)
    case FetchBinary{} value:
      skip_binary(value)
    case FetchDate{} value:
      skip_quoted(value)
    case FetchStructure{} value:
      skip_structure(value)
    case FetchOther{} value:
      skip_value(value)
    case _ _:
      None{}

def fetch_attribute(kind: FetchAttribute, text: String, lits: List<&2, String>, evidence: FetchEvidence)
  -> Maybe<&2, FetchItem>:
  match kind evidence:
    case FetchUid{} FetchEvidence{0, seen, flags}:
      fetch_uid.item(fetch_word(text, False{}), seen, flags, lits)
    case FetchModseq{} FetchEvidence{id, False{}, flags}:
      do Maybe<&2, FetchItem>:
        next : String <- fetch_modseq(text)
        return FetchItem{FetchEvidence{id, True{}, flags}, FetchInput{next, lits}}
    case FetchFlagList{} FetchEvidence{id, seen, None{}}:
      do Maybe<&2, FetchItem>:
        parsed : FetchFlags <- fetch_flags(text)
        return fetch_flags.item(parsed, id, seen, lits)
    case other state:
      do Maybe<&2, FetchItem>:
        next : FetchInput <- skipped_value(other, FetchInput{text, lits})
        return FetchItem{state, next}

def fetch_attribute.read(key: FetchKey, evidence: FetchEvidence) -> Maybe<&2, FetchItem>:
  match key:
    case FetchKey{kind, FetchInput{SCon{' ', rest}, lits}}:
      fetch_attribute(kind, rest, lits, evidence)
    case _:
      None{}

def fetch_item(input: FetchInput, evidence: FetchEvidence) -> Maybe<&2, FetchItem>:
  do Maybe<&2, FetchItem>:
    key : FetchKey <- fetch_key(input)
    fetch_attribute.read(key, evidence)

def fetch_attributes(fuel: Nat, item: Maybe<&2, FetchItem>) -> Maybe<&2, List<&2, I.Msg>>:
  match fuel item:
    case 1n+left Some{FetchItem{evidence, FetchInput{SCon{' ', rest}, lits}}}:
      fetch_attributes(left, fetch_item(FetchInput{rest, lits}, evidence))
    case _ Some{FetchItem{FetchEvidence{+id, True{}, Some{flags}}, FetchInput{SCon{')', SNil{}}, Nil{}}}}:
      # FLAGS keywords are atoms, including NIL, so keep their wire spelling.
      Bool.pick(Maybe<&2, List<&2, I.Msg>>, U32.is_zero(id), None{},
        Some{[I.Msg{id, I.Value.atoms(flags), "", 0, "", "", I.VNil{}}]})
    case _ _:
      None{}

def fetch_wire.start(valid: Bool, +text: String, lits: List<&2, String>) -> Maybe<&2, List<&2, I.Msg>>:
  match valid:
    case True{}:
      fetch_attributes(String.length(text), fetch_item(FetchInput{text, lits}, FetchEvidence{0, False{}, None{}}))
    case False{}:
      None{}

def fetch_wire(word: FetchWord, lits: List<&2, String>) -> Maybe<&2, List<&2, I.Msg>>:
  match word:
    case FetchWord{n, +rest}:
      fetch_wire.start(Maybe.is_some(&2, U32, uid(n)) &&
        I.upper_starts(String.take(rest, 8n), " FETCH ("), String.drop(rest, 8n), lits)

type ResponseKind is Data:
  FetchResponse{}
  VanishedResponse{}
  OtherResponse{}
  MalformedResponse{}

def response.numbered(name: String, valid: Bool) -> ResponseKind:
  match name valid:
    # EXISTS and RECENT carry counts, and refresh does not read EXPUNGE.
    case "EXISTS" _:
      OtherResponse{}
    case "RECENT" _:
      OtherResponse{}
    case "EXPUNGE" _:
      OtherResponse{}
    case "FETCH" True{}:
      FetchResponse{}
    case "VANISHED" _:
      MalformedResponse{}
    case "" _:
      MalformedResponse{}
    case _ True{}:
      OtherResponse{}
    case _ False{}:
      MalformedResponse{}

def response.single_space(text: String) -> Bool:
  match text:
    case SCon{' ', SCon{+c, _}}:
      Status.atom_char(c) && Bool.not(Char.is_digit(c))
    case _:
      False{}

type ResponseNameEnd is Data:
  BareName{}
  NameWithArguments{}
  InvalidName{}

def response.name_end(name: String, rest: String, unpadded: Bool) -> ResponseNameEnd:
  match name rest unpadded:
    case SNil{} _ _:
      InvalidName{}
    case _ SNil{} True{}:
      BareName{}
    case _ SCon{' ', SCon{c, _}} True{}:
      Bool.pick(ResponseNameEnd, Char.is_space(c), InvalidName{}, NameWithArguments{})
    case _ _ _:
      InvalidName{}

type ResponseHead is Data:
  NamedResponse{name: String, name_end: ResponseNameEnd}
  NumberedResponse{name: String, valid: Bool, zero: Bool, name_end: ResponseNameEnd}

def response.sequence_name(word: FetchWord, valid: Bool, zero: Bool) -> ResponseHead:
  FetchWord{+name, rest} = word
  NumberedResponse{String.to_upper(name), valid, zero, response.name_end(name, rest, True{})}

def response.sequence(word: FetchWord, unpadded: Bool) -> ResponseHead:
  match word:
    case FetchWord{+n, +rest}:
      +separated = unpadded && response.single_space(rest)
      response.sequence_name(fetch_word(String.trim_start(rest), False{}),
        separated && Maybe.is_some(&2, U32, uid(n)), separated && String.eq(n, "0"))

def response.named(name: String) -> ResponseKind:
  match name:
    case "VANISHED":
      VanishedResponse{}
    case "FETCH":
      MalformedResponse{}
    case _:
      OtherResponse{}

def response.first(word: FetchWord, digit: Bool, unpadded: Bool) -> ResponseHead:
  match word digit:
    case FetchWord{_, _} True{}:
      response.sequence(word, unpadded)
    case FetchWord{+name, rest} False{}:
      NamedResponse{String.to_upper(name), response.name_end(name, rest, unpadded)}

def response.body(+body: String, unpadded: Bool) -> ResponseHead:
  match body:
    case SCon{c, _}:
      response.first(fetch_word(body, False{}), Char.is_digit(c), unpadded)
    case SNil{}:
      NamedResponse{"", InvalidName{}}

# The first digit commits the line to the sequence slot. Read the atom
# before validating the body so FETCH( and VANISHED<TAB> remain recognizable.
def response_head(+wire: String, after_space: Bool) -> ResponseHead:
  match wire:
    case SCon{+c, _}:
      +padded = Char.is_space(c)
      response.body(Bool.pick(String, padded, String.trim_start(wire), wire), after_space && Bool.not(padded))
    case SNil{}:
      NamedResponse{"", InvalidName{}}

def response.kind(head: ResponseHead) -> ResponseKind:
  match head:
    case NamedResponse{name, _}:
      response.named(name)
    case NumberedResponse{name, valid, _, _}:
      response.numbered(name, valid)

def response_kind(wire: String) -> ResponseKind:
  response.kind(response_head(wire, True{}))

def vanished_line.read(kind: ResponseKind, wire: String, lits: List<&2, String>)
  -> Maybe<&2, List<&2, Span>>:
  match kind:
    case VanishedResponse{}:
      vanished_line(wire, lits)
    case MalformedResponse{}:
      None{}
    case _:
      Some{[]}

def vanished(lines: List<&2, I.RLine>) -> Maybe<&2, List<&2, Span>>:
  match lines:
    case Nil{}:
      Some{[]}
    case I.RLine{SCon{'*', SCon{' ', +wire}}, lits} <> rest:
      do Maybe<&2, List<&2, Span>>:
        here : List<&2, Span> <- vanished_line.read(response_kind(wire), wire, lits)
        later : List<&2, Span> <- vanished(rest)
        return List.append(&2, Span, here, later)
    case _:
      None{}

# CONDSTORE takes removals from SEARCH, but malformed VANISHED still
# invalidates the delta. QRESYNC validates VANISHED in its removal pass.
def fetch_line.read(kind: ResponseKind, check_vanished: Bool, wire: String, lits: List<&2, String>)
  -> Maybe<&2, List<&2, I.Msg>>:
  match kind check_vanished:
    case FetchResponse{} _:
      fetch_wire(fetch_word(wire, False{}), lits)
    case VanishedResponse{} True{}:
      do Maybe<&2, List<&2, I.Msg>>:
        checked : List<&2, Span> <- vanished_line(wire, lits)
        return []
    case MalformedResponse{} _:
      None{}
    case _ _:
      Some{[]}

def fetched(lines: List<&2, I.RLine>, +check_vanished: Bool) -> Maybe<&2, List<&2, I.Msg>>:
  match lines:
    case Nil{}:
      Some{[]}
    case I.RLine{SCon{'*', SCon{' ', +wire}}, lits} <> rest:
      do Maybe<&2, List<&2, I.Msg>>:
        here : List<&2, I.Msg> <- fetch_line.read(response_kind(wire), check_vanished, wire, lits)
        later : List<&2, I.Msg> <- fetched(rest, check_vanished)
        return List.append(&2, I.Msg, here, later)
    case _:
      None{}
