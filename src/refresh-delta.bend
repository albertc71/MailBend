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

def vanished_line(hit: Bool, +text: String, lits: List<&2, String>)
  -> Maybe<&2, List<&2, Span>>:
  match hit lits:
    case True{} Nil{}:
      vanished_set(String.drop(text, Bool.pick(Nat, I.upper_starts(text, "* VANISHED (EARLIER) "), 21n, 11n)))
    case True{} _:
      None{}
    case False{} _:
      Some{[]}

def vanished(lines: List<&2, I.RLine>) -> Maybe<&2, List<&2, Span>>:
  match lines:
    case Nil{}:
      Some{[]}
    case I.RLine{+text, lits} <> rest:
      do Maybe<&2, List<&2, Span>>:
        here : List<&2, Span> <- vanished_line(String.eq(String.to_upper(text), "* VANISHED") ||
          I.upper_starts(text, "* VANISHED "), text, lits)
        later : List<&2, Span> <- vanished(rest)
        return List.append(&2, Span, here, later)

def flag_atoms(vs: List<&2, I.Value>) -> Bool:
  match vs:
    case Nil{}:
      True{}
    case I.VAtom{+s} <> rest:
      Bool.not(String.is_empty(s)) && flag_atoms(rest)
    case _:
      False{}

def flag_value(v: I.Value) -> Bool:
  match v:
    case I.VList{xs}:
      flag_atoms(xs)
    case _:
      False{}

def uid_value(v: I.Value) -> Bool:
  match v:
    case I.VAtom{s}:
      Maybe.is_some(&2, U32, uid(s))
    case _:
      False{}

def modseq_value(v: I.Value) -> Bool:
  match v:
    case I.VList{I.VAtom{s} <> Nil{}}:
      Maybe.is_some(&2, String, modseq(s))
    case _:
      False{}

def fetch_items(vs: List<&2, I.Value>, +have_uid: Bool, +have_flags: Bool, +have_modseq: Bool)
  -> Bool:
  match vs:
    case Nil{}:
      have_uid && have_flags && have_modseq
    case I.VAtom{k} <> +v <> rest:
      +key = String.to_upper(k)
      +is_uid = String.eq(key, "UID")
      +is_flags = String.eq(key, "FLAGS")
      +is_modseq = String.eq(key, "MODSEQ")
      (Bool.not(is_uid) || (Bool.not(have_uid) && uid_value(v))) &&
      (Bool.not(is_flags) || (Bool.not(have_flags) && flag_value(v))) &&
      (Bool.not(is_modseq) || (Bool.not(have_modseq) && modseq_value(v))) &&
      fetch_items(rest, have_uid || is_uid, have_flags || is_flags, have_modseq || is_modseq)
    case _:
      False{}

def fetch_values(vs: List<&2, I.Value>) -> Maybe<&2, List<&2, I.Msg>>:
  match vs:
    case I.VAtom{n} <> I.VAtom{k} <> I.VList{+items} <> Nil{}:
      Bool.pick(Maybe<&2, List<&2, I.Msg>>, String.eq(String.to_upper(k), "FETCH") &&
        Maybe.is_some(&2, U32, uid(n)) && fetch_items(items, False{}, False{}, False{}),
        Some{[I.msg_pairs(items, I.msg_empty())]}, None{})
    case _:
      None{}

type FetchScan is Data:
  FetchTokens{tokenizer: I.Tokenizer, value_next: Bool, needs_gap: Bool}
  FetchFlags{stack: List<&2, List<&2, I.Value>>, word: String, atoms: List<&2, I.Value>}
  InvalidFlags{}

# Only the list that supplies a top-level FETCH FLAGS value uses flag atoms.
def begin_flag_list(value_next: Bool, tokenizer: I.Tokenizer) -> FetchScan:
  match value_next tokenizer:
    case True{} I.Tokenizer{I.TPlain{},
      Nil{} <> (I.VAtom{+key} <> +earlier) <> (I.VAtom{+verb} <> I.VAtom{n} <> Nil{}) <> Nil{},
      Nil{}}:
      +stack : List<&2, List<&2, I.Value>> = [I.VAtom{key} <> earlier, [I.VAtom{verb}, I.VAtom{n}]]
      Bool.pick(FetchScan, String.eq(String.to_upper(verb), "FETCH") &&
        String.eq(String.to_upper(key), "FLAGS"), FetchFlags{stack, "", []},
        FetchTokens{I.Tokenizer{I.TPlain{}, [] <> stack, []}, True{}, False{}})
    case _ _:
      FetchTokens{tokenizer, value_next, False{}}

def flag_word(atom: String) -> Bool:
  match atom:
    case SCon{'\\', rest}:
      Status.atom_word(rest)
    case _:
      Status.atom_word(atom)

def persistent_flags(atoms: List<&2, I.Value>) -> List<&2, I.Value>:
  match atoms:
    case I.VAtom{+name} <> rest:
      List.filter.put(I.Value, I.VAtom{name}, persistent_flags(rest),
        Bool.not(String.eq(String.to_upper(name), "\\RECENT")))
    case _:
      []

def close_flags(stack: List<&2, List<&2, I.Value>>, atoms: List<&2, I.Value>) -> FetchScan:
  FetchTokens{I.Tokenizer{I.TPlain{}, I.tokens.close(persistent_flags(atoms) <> stack), []}, False{}, True{}}

def flag_step(+c: Char, +stack: List<&2, List<&2, I.Value>>, +word: String,
  +atoms: List<&2, I.Value>) -> FetchScan:
  match c:
    case ' ':
      +atom = String.reverse(word)
      Bool.pick(FetchScan, flag_word(atom), FetchFlags{stack, "", I.VAtom{atom} <> atoms},
        InvalidFlags{})
    case ')':
      +atom = String.reverse(word)
      Bool.pick(FetchScan, flag_word(atom), close_flags(stack, I.VAtom{atom} <> atoms),
        Bool.pick(FetchScan, String.is_empty(word) && List.is_empty(&2, I.Value, atoms),
          close_flags(stack, []), InvalidFlags{}))
    case _:
      FetchFlags{stack, SCon{c, word}, atoms}

def closes_list(mode: I.TokenMode, c: Char) -> Bool:
  match mode c:
    case I.TPlain{} ')':
      True{}
    case I.TAtom{_, 0} ')':
      True{}
    case _ _:
      False{}

def scalar_finished(mode: I.TokenMode, +c: Char) -> Bool:
  match mode:
    case I.TPlain{}:
      Char.is_eq(c, I.lit_mark())
    case I.TAtom{_, 0}:
      Char.is_eq(c, ' ') || Char.is_eq(c, '(') || Char.is_eq(c, ')')
    case I.TQuoted{_}:
      Char.is_eq(c, '"')
    case _:
      False{}

# Toggle only when a scalar or a nested list becomes an attribute item.
def finishes_attribute(stack: List<&2, List<&2, I.Value>>, mode: I.TokenMode, c: Char) -> Bool:
  match stack:
    case _ <> _ <> Nil{}:
      scalar_finished(mode, c)
    case _ <> _ <> _ <> Nil{}:
      closes_list(mode, c)
    case _:
      False{}

def invalid_attribute_gap(mode: I.TokenMode, +c: Char, needs_gap: Bool) -> Bool:
  match mode:
    case I.TPlain{}:
      Char.is_eq(c, '\t') || Bool.xor(needs_gap, Char.is_eq(c, ' ') || Char.is_eq(c, ')'))
    case I.TAtom{_, 0}:
      Char.is_eq(c, '\t') || Char.is_eq(c, '(') || Char.is_eq(c, '"')
    case _:
      False{}

def invalid_fetch_step(
  stack: List<&2, List<&2, I.Value>>, mode: I.TokenMode, c: Char, needs_gap: Bool
) -> Bool:
  match stack:
    case (I.VList{_} <> _) <> Nil{}:
      True{}
    case _ <> Nil{}:
      closes_list(mode, c)
    case _ <> _ <> Nil{}:
      invalid_attribute_gap(mode, c, needs_gap)
    case _:
      False{}

def fetch_step_result(invalid: Bool, c: Char, tokenizer: I.Tokenizer, value_next: Bool,
  needs_gap: Bool) -> FetchScan:
  match invalid c:
    case True{} _:
      InvalidFlags{}
    case False{} '(':
      begin_flag_list(value_next, tokenizer)
    case _ _:
      FetchTokens{tokenizer, value_next, needs_gap}

def fetch_step_token(+c: Char, tokenizer: I.Tokenizer, value_next: Bool, needs_gap: Bool) -> FetchScan:
  match tokenizer:
    case I.Tokenizer{+mode, +stack, lits}:
      +finished = finishes_attribute(stack, mode, c)
      fetch_step_result(invalid_fetch_step(stack, mode, c, needs_gap), c,
        I.tokens.step(c, I.Tokenizer{mode, stack, lits}),
        Bool.xor(value_next, finished), finished && Bool.not(Char.is_eq(c, ' ')))

def fetch_step(+c: Char, scan: FetchScan) -> FetchScan:
  match scan:
    case FetchTokens{tokenizer, value_next, needs_gap}:
      fetch_step_token(c, tokenizer, value_next, needs_gap)
    case FetchFlags{stack, word, atoms}:
      flag_step(c, stack, word, atoms)
    case InvalidFlags{}:
      InvalidFlags{}

def fetch_tokenized(scan: FetchScan) -> Maybe<&2, List<&2, I.Msg>>:
  match scan:
    case FetchTokens{I.Tokenizer{I.TPlain{}, vs <> Nil{}, Nil{}}, _, _}:
      fetch_values(List.reverse(&2, I.Value, vs))
    case _:
      None{}

def fetch_tokens(text: String, scan: FetchScan) -> Maybe<&2, List<&2, I.Msg>>:
  match text:
    case SNil{}:
      fetch_tokenized(scan)
    case SCon{c, rest}:
      fetch_tokens(rest, fetch_step(c, scan))

def fetch_verb_tail(+text: String) -> String:
  String.drop(text, String.length(Status.first_word(text)))

def fetch_wire(valid_prefix: Bool, text: String) -> Maybe<&2, List<&2, I.Msg>>:
  match valid_prefix:
    case True{}:
      fetch_tokens(text, FetchTokens{I.Tokenizer{I.TPlain{}, [[]], []}, False{}, False{}})
    case False{}:
      None{}

def fetch_line(hit: Bool, +text: String, lits: List<&2, String>) -> Maybe<&2, List<&2, I.Msg>>:
  match hit lits:
    case True{} Nil{}:
      fetch_wire(I.upper_starts(String.take(fetch_verb_tail(text), 8n), " FETCH ("), text)
    case True{} _:
      None{}
    case False{} _:
      Some{[]}

def is_fetch_line(+text: String) -> Bool:
  +body = String.trim(text)
  +sequence = Status.first_word(body)
  Bool.not(String.is_empty(sequence)) && Status.digits(sequence) &&
    I.upper_starts(String.take(String.trim(fetch_verb_tail(body)), 5n), "FETCH")

def fetched(lines: List<&2, I.RLine>) -> Maybe<&2, List<&2, I.Msg>>:
  match lines:
    case Nil{}:
      Some{[]}
    case I.RLine{SCon{'*', SCon{' ', +text}}, lits} <> rest:
      do Maybe<&2, List<&2, I.Msg>>:
        here : List<&2, I.Msg> <- fetch_line(is_fetch_line(text), text, lits)
        later : List<&2, I.Msg> <- fetched(rest)
        return List.append(&2, I.Msg, here, later)
    case _:
      None{}
