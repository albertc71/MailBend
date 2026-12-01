import Base
import ./smtp.bend as S

type Mode is Data:
  Show{}
  Redact{}
  Block{}

def mode(value: String) -> Result<&2, &2, String, Mode>:
  match value:
    case "":
      Done{Show{}}
    case "show":
      Done{Show{}}
    case "redact":
      Done{Redact{}}
    case "block":
      Done{Block{}}
    case _:
      Fail{"MAILBEND_OTP must be show, redact, block or empty"}

def masks(m: Mode) -> Bool:
  match m:
    case Show{}:
      False{}
    case _:
      True{}

def explicitly_allowed(+allow: List<&2, String>, +recipients: List<&2, String>) -> Bool:
  Bool.not(List.is_empty(&2, String, allow)) && Bool.not(List.is_empty(&2, String, recipients)) &&
    S.all_allowed(allow, recipients)

def compose_plan(allowed: Bool) -> Maybe<&2, Unit>:
  match allowed:
    case False{}:
      None{}
    case True{}:
      Some{Unit{}}

def word(c: Char) -> Bool:
  +n = Char.to_u32(c)
  # ASCII case fold and unsigned ranges keep the common in-word step cheap.
  U32.is_lt((U32.or(n, 32) - 97 : U32), 26) ||
    U32.is_lt((n - 48 : U32), 10) || U32.is_eq(n, 95)

def boundary(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{c, t}:
      Bool.not(word(c))

type Cursor is Data:
  Cursor{rest: String, used: Nat}

def cursor_text(cur: Cursor) -> String:
  Cursor{rest, n} = cur
  rest

def after_prefix(prefix: String, next: Cursor, ok: Bool) -> Maybe<&2, Cursor>:
  match prefix next ok:
    case _ _ False{}:
      None{}
    case SNil{} Cursor{rest, used} True{}:
      Some{Cursor{rest, used}}
    case SCon{p, rest} Cursor{SCon{c, t}, n} True{}:
      after_prefix(rest, Cursor{t, Nat.add(n, 1n)}, Char.is_eq(Char.to_lower(c), p))
    case _ _ _:
      None{}

def word_suffix(next: Maybe<&2, Cursor>) -> Bool:
  match next:
    case Some{Cursor{s, n}}:
      boundary(s)
    case None{}:
      False{}

def after_phrase(+s: String, ps: List<&2, String>, found: Maybe<&2, Cursor>, done: Bool) ->
  Maybe<&2, Cursor>:
  match ps done:
    case _ True{}:
      found
    case Nil{} False{}:
      None{}
    case p <> t False{}:
      +next = after_prefix(p, Cursor{s, 0n}, True{})
      after_phrase(s, t, next, word_suffix(next))

def phrase(s: String, ps: List<&2, String>) -> Maybe<&2, Cursor>:
  after_phrase(s, ps, None{}, False{})

def codes(c: Char) -> List<&2, String>:
  match c:
    case 'a':
      ["apple account verification code", "apple account code", "authentication code"]
    case 'g':
      ["github authentication code", "google verification code"]
    case 'l':
      ["login verification code", "login code"]
    case 'o':
      ["one-time verification code"]
    case 'p':
      ["password reset code"]
    case 's':
      ["sign-in code", "sign in code"]
    case 'v':
      ["verification code"]
    case _:
      []

def links(c: Char) -> List<&2, String>:
  match c:
    case 'm':
      ["magic link"]
    case 'p':
      ["password reset"]
    case 'r':
      ["reset your password", "reset password"]
    case 's':
      ["sign-in link", "sign in link"]
    case _:
      []

# A transition can start on a digit, the standalone word "code", or the
# first character of a named cue. Most ordinary words need no lookahead.
def candidate_start(+c: Char) -> Bool:
  +lower = Char.to_lower(c)
  Char.is_digit(c) || Char.is_eq(lower, 'c') ||
    Bool.not(List.is_empty(&2, String, codes(lower))) ||
    Bool.not(List.is_empty(&2, String, links(lower)))

def code_phrase(+s: String) -> Maybe<&2, Cursor>:
  match s:
    case SNil{}:
      None{}
    case SCon{c, t}:
      phrase(s, codes(Char.to_lower(c)))

def link_phrase(+s: String) -> Maybe<&2, Cursor>:
  match s:
    case SNil{}:
      None{}
    case SCon{c, t}:
      phrase(s, links(Char.to_lower(c)))

def gap(+c: Char) -> Bool:
  Char.is_space(c) || Char.is_eq(c, ':') || Char.is_eq(c, '=') || Char.is_eq(c, '>')

def first_gap(s: String) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{c, t}:
      gap(c)

def first_digit(s: String) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{c, t}:
      Char.is_digit(c)

def skip_gap(left: Nat, cur: Cursor, skip: Bool) -> Cursor:
  match left cur skip:
    case 1n+k Cursor{SCon{c, +t}, n} True{}:
      skip_gap(k, Cursor{t, Nat.add(n, 1n)}, first_gap(t))
    case _ _ _:
      cur

def skip(cur: Cursor, left: Nat) -> Cursor:
  Cursor{+s, n} = cur
  # Start the recursion only when the current character is a separator.
  skip_gap(left, Cursor{s, n}, first_gap(s))

def code_start.if(next: Maybe<&2, Cursor>, bounded: Bool, unchanged: Cursor) -> Cursor:
  match next bounded:
    case Some{tail} True{}:
      skip(tail, 24n)
    case _ _:
      unchanged

def code_start(+cur: Cursor) -> Cursor:
  +tail = after_prefix("is", cur, True{})
  code_start.if(tail, word_suffix(tail), cur)

type Run is Data:
  Digits{value: String, rest: String}

def run.fin(s: String, reversed: String, valid: Bool) -> Maybe<&2, Run>:
  match valid:
    case True{}:
      Some{Digits{String.reverse(reversed), s}}
    case False{}:
      None{}

def run.go(+s: String, left: Nat, +n: Nat, reversed: String, digit: Bool) -> Maybe<&2, Run>:
  match s left digit:
    case _ 0n _:
      None{}
    case SCon{+c, +t} 1n+k True{}:
      run.go(t, k, Nat.add(n, 1n), SCon{c, reversed}, first_digit(t))
    case _ _ _:
      run.fin(s, reversed, Nat.is_ge(n, 4n) && boundary(s))

def run(+s: String) -> Maybe<&2, Run>:
  run.go(s, 9n, 0n, "", first_digit(s))

def purpose(s: String) -> Bool:
  Maybe.is_some(&2, Cursor, phrase(cursor_text(skip(Cursor{s, 0n}, 12n)),
    ["to reset your password", "to reset password", "to sign in", "to log in",
      "to verify your account"]))

def reset_code.keep(r: Maybe<&2, Run>) -> Maybe<&2, Run>:
  match r:
    case Some{Digits{code, +rest}}:
      Bool.pick(Maybe<&2, Run>, purpose(rest), Some{Digits{code, rest}}, None{})
    case None{}:
      None{}

type Positioned is Data:
  CodeAt{prefix: Nat, run: Run}

def reset_code.at(start: Cursor, r: Maybe<&2, Run>) -> Maybe<&2, Positioned>:
  match start r:
    case Cursor{rest, n} Some{code}:
      Some{CodeAt{n, code}}
    case _ None{}:
      None{}

def reset_code(r: Maybe<&2, Cursor>) -> Maybe<&2, Positioned>:
  match r:
    case None{}:
      None{}
    case Some{cur}:
      +start = code_start(skip(cur, 24n))
      reset_code.at(start, reset_code.keep(run(cursor_text(start))))

def names_code(next: Maybe<&2, Cursor>) -> Bool:
  match next:
    case Some{tail}:
      Maybe.is_some(&2, Cursor, code_phrase(cursor_text(skip(tail, 12n))))
    case None{}:
      False{}

def named_after(s: String) -> Bool:
  names_code(phrase(cursor_text(skip(Cursor{s, 0n}, 12n)), ["is your", "is the", "is a"]))

def before_code.if(found: Maybe<&2, Run>, leading: Bool) -> Bool:
  match found:
    case None{}:
      False{}
    case Some{Digits{code, rest}}:
      leading || named_after(rest)

def marker() -> String:
  "[redacted]"

type Reading is Data:
  Reading{sensitive: Bool, hint: Bool, text: String, codes: Map<&2, Bool>}

def detected(r: Reading) -> Bool:
  Reading{hit, hint, text, codes} = r
  hit

def hints(r: Reading) -> Bool:
  Reading{hit, hint, text, codes} = r
  hint

def matched(r: Reading) -> Map<&2, Bool>:
  Reading{hit, hint, text, codes} = r
  codes

type Step is Data:
  Copy{cue: Bool}
  Match{skip: Nat, code: String, rest: String, cue: Bool}

def picked(found: Maybe<&2, Run>, skip: Nat, cue: Bool, keep: Bool) -> Step:
  match found keep:
    case Some{Digits{code, rest}} True{}:
      Match{skip, code, rest, cue}
    case _ _:
      Copy{cue}

def at_word.code(cur: Cursor, cue: Bool) -> Step:
  Cursor{rest, n} = cur
  picked(run(rest), n, cue, True{})

def at_word.fallback(s: String, purpose_code: Maybe<&2, Positioned>, leading: Bool)
  -> Step:
  match purpose_code:
    case Some{CodeAt{n, Digits{value, rest}}}:
      Match{n, value, rest, False{}}
    case None{}:
      +found = run(s)
      picked(found, 0n, False{}, before_code.if(found, leading))

def at_word.link(+s: String, link: Maybe<&2, Cursor>, leading: Bool) -> Step:
  match link:
    case Some{cur}:
      at_word.code(code_start(skip(cur, 24n)), False{})
    case None{}:
      at_word.fallback(s, reset_code(phrase(s, ["code"])), leading)

def at_word(+s: String, cue: Maybe<&2, Cursor>, leading: Bool) -> Step:
  match cue:
    case Some{cur}:
      at_word.code(code_start(skip(cur, 24n)), True{})
    case None{}:
      at_word.link(s, link_phrase(s), leading)

def next_step.candidate(candidate: Bool, +s: String, leading: Bool) -> Step:
  match candidate:
    case True{}:
      at_word(s, code_phrase(s), leading)
    case False{}:
      Copy{False{}}

def next_step(at: Bool, +s: String, leading: Bool) -> Step:
  match at s:
    case True{} SCon{c, t}:
      next_step.candidate(candidate_start(c), s, leading)
    case _ _:
      Copy{False{}}

type Evidence is Data:
  Evidence{hit: Bool, hint: Bool}

def evidence.add(found: Evidence, step: Step) -> Evidence:
  match found step:
    case Evidence{hit, hint} Match{skip, code, rest, cue}:
      Evidence{True{}, hint || cue}
    case Evidence{hit, hint} Copy{cue}:
      Evidence{hit, hint || cue}

def inspect.candidate(can_start: Bool, s: String, leading: Bool, found: Evidence) -> Evidence:
  match can_start:
    case True{}:
      evidence.add(found, next_step.candidate(True{}, s, leading))
    case False{}:
      found

# Most reads need only classification. Walk their original strings at the
# same word boundaries, without measuring or rebuilding them.
def inspect(+s: String, at_word: Bool, +leading: Bool, found: Evidence) -> Evidence:
  match s at_word found:
    case _ _ Evidence{True{}, True{}}:
      Evidence{True{}, True{}}
    case SNil{} _ _:
      found
    case SCon{c, t} False{} _:
      inspect(t, Bool.not(word(c)), False{}, found)
    case SCon{+c, t} True{} _:
      inspect(t, Bool.not(word(c)), leading && gap(c),
        inspect.candidate(candidate_start(c), s, leading, found))

def scan.go(
  fuel: Nat, +s: String, step: Step, +leading: Bool, out: String, known: Map<&2, Bool>
) -> String & Map<&2, Bool>:
  match fuel s step:
    case _ SNil{} _:
      (String.reverse(out), known)
    case 0n _ _:
      (String.reverse(out), known)
    case 1n+left SCon{h, t} Match{n, +value, +rest, cue}:
      prefix = String.take(s, n)
      scan.go(left, rest, next_step(True{}, rest, False{}),
        False{}, String.reverse(prefix ++ marker()) ++ out,
        Map.set(&2, Bool, known, value, True{}))
    case 1n+left SCon{+c, +t} Copy{cue}:
      +first = leading && gap(c)
      scan.go(left, t, next_step(Bool.not(word(c)), t, first), first, SCon{c, out}, known)

def masked(hint: Bool, result: String & Map<&2, Bool>) -> Reading:
  (text, codes) = result
  Reading{True{}, hint, text, codes}

def scan.mask(+s: String, +leading: Bool, mask: Bool, found: Evidence) -> Reading:
  match mask found:
    case True{} Evidence{True{}, hint}:
      masked(hint, scan.go(String.length(s), s, next_step(True{}, s, leading), leading, "",
        Map.new(&2, Bool)))
    case _ Evidence{hit, hint}:
      Reading{hit, hint, s, Map.new(&2, Bool)}

def scan(+s: String, +leading: Bool, mask: Bool) -> Reading:
  scan.mask(s, leading, mask, inspect(s, True{}, leading, Evidence{False{}, False{}}))

def mail_codes(+subject: Reading, text: String, known: Map<&2, Bool>) -> Map<&2, Bool>:
  Map.union(&2, Bool, known, Map.union(&2, Bool, matched(subject),
    matched(scan(text, hints(subject), True{}))))

def repeats.probe(
  left: Nat, s: String, +known: Map<&2, Bool>, prefix: String, digit: Bool,
  found: Maybe<&2, String>
) -> Maybe<&2, String>:
  match left s digit:
    case 1n+n SCon{c, +tail} True{}:
      +next = prefix ++ SCon{c, ""}
      present = Pair.snd(Map<&2, Bool>, Bool, Map.has(&2, Bool, known, next))
      repeats.probe(n, tail, known, next, first_digit(tail),
        Bool.pick(Maybe<&2, String>, present, Some{tail}, found))
    case _ _ _:
      found

def repeats.at(+s: String, known: Map<&2, Bool>) -> Maybe<&2, String>:
  repeats.probe(8n, s, known, "", first_digit(s), None{})

def repeats.go(fuel: Nat, s: String, pick: Maybe<&2, String>, +known: Map<&2, Bool>, out: String) ->
  String:
  match fuel s pick:
    case _ SNil{} _:
      String.reverse(out)
    case 0n _ _:
      String.reverse(out)
    case 1n+left SCon{c, t} Some{+rest}:
      repeats.go(left, rest, repeats.at(rest, known), known, String.reverse(marker()) ++ out)
    case 1n+left SCon{c, +t} None{}:
      repeats.go(left, t, repeats.at(t, known), known, SCon{c, out})

def redact_known(+text: String, +known: Map<&2, Bool>) -> String:
  match known:
    case MTip{}:
      text
    case _:
      repeats.go(String.length(text), text, repeats.at(text, known), known, "")

# A known code can occur in another alternative without its surrounding phrase.
def shown_with(r: Reading, known: Map<&2, Bool>) -> String:
  Reading{hit, hint, text, codes} = r
  redact_known(text, known)

def shown(+r: Reading) -> String:
  shown_with(r, matched(r))
