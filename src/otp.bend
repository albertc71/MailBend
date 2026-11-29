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

def compose_plan(restrict: Mode, sensitive: Bool, allowed: Bool) -> Maybe<&2, Unit>:
  match restrict sensitive allowed:
    case Block{} True{} False{}:
      None{}
    case _ _ _:
      Some{Unit{}}

def word(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '_')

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

def after_prefix(next: Cursor, prefix: String, ok: Bool) -> Maybe<&2, Cursor>:
  match next prefix ok:
    case _ _ False{}:
      None{}
    case Cursor{rest, used} SNil{} True{}:
      Some{Cursor{rest, used}}
    case Cursor{SCon{c, t}, n} SCon{p, rest} True{}:
      after_prefix(Cursor{t, Nat.add(n, 1n)}, rest, Char.is_eq(Char.to_lower(c), p))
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
      +next = after_prefix(Cursor{s, 0n}, p, True{})
      after_phrase(s, t, next, word_suffix(next))

def phrase(s: String, ps: List<&2, String>) -> Maybe<&2, Cursor>:
  after_phrase(s, ps, None{}, False{})

def codes(c: Char) -> List<&2, String>:
  match c:
    case 'a':
      ["apple account verification code", "apple account code", "authentication code"]
    case 'c':
      ["confirmation code"]
    case 'g':
      ["github authentication code", "google verification code"]
    case 'l':
      ["login verification code", "login code"]
    case 'o':
      ["one-time verification code", "one-time code", "one-time passcode",
        "one-time password", "one time code", "one time passcode"]
    case 'p':
      ["password reset code"]
    case 's':
      ["security code", "sign-in code", "sign in code"]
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

def code_phrase(+s: String) -> Maybe<&2, Cursor>:
  match s:
    case SNil{}:
      None{}
    case SCon{c, t}:
      phrase(s, codes(Char.to_lower(c)))

def link_phrase(+s: String) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{c, t}:
      Maybe.is_some(&2, Cursor, phrase(s, links(Char.to_lower(c))))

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

def skip_gap(cur: Cursor, left: Nat, skip: Bool) -> Cursor:
  match cur left skip:
    case Cursor{SCon{c, +t}, n} 1n+k True{}:
      skip_gap(Cursor{t, Nat.add(n, 1n)}, k, first_gap(t))
    case _ _ _:
      cur

def skip(cur: Cursor, left: Nat) -> Cursor:
  Cursor{+s, n} = cur
  # Start the recursion only when the current character is a separator.
  skip_gap(Cursor{s, n}, left, first_gap(s))

def code_start.if(next: Maybe<&2, Cursor>, bounded: Bool, unchanged: Cursor) -> Cursor:
  match next bounded:
    case Some{tail} True{}:
      skip(tail, 24n)
    case _ _:
      unchanged

def code_start(+cur: Cursor) -> Cursor:
  +tail = after_prefix(cur, "is", True{})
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

def after_code.run(next: Maybe<&2, Cursor>) -> Maybe<&2, Run>:
  match next:
    case None{}:
      None{}
    case Some{cur}:
      run(cursor_text(code_start(skip(cur, 24n))))

def code_after(s: String) -> Bool:
  Maybe.is_some(&2, Run, after_code.run(code_phrase(s)))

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

# The matching span is rendered here. In redacting modes only its marker
# reaches the result, while untouched characters are copied through.
def span(mask: Bool, code: String) -> String:
  match mask:
    case True{}:
      marker()
    case False{}:
      code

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

def remember(mask: Bool, code: String, known: Map<&2, Bool>) -> Map<&2, Bool>:
  match mask:
    case True{}:
      Map.set(&2, Bool, known, code, True{})
    case False{}:
      known

type Step is Data:
  Copy{cue: Bool, link: Bool}
  Match{skip: Nat, code: String, rest: String, cue: Bool}

def picked(found: Maybe<&2, Run>, skip: Nat, cue: Bool, link: Bool, keep: Bool) -> Step:
  match found keep:
    case Some{Digits{code, rest}} True{}:
      Match{skip, code, rest, cue}
    case _ _:
      Copy{cue, link}

def at_word.code(cur: Cursor, link: Bool) -> Step:
  Cursor{rest, n} = cur
  picked(run(rest), n, True{}, link, True{})

def at_word(s: String, cue: Maybe<&2, Cursor>, leading: Bool, link: Bool) -> Step:
  match cue:
    case Some{cur}:
      at_word.code(code_start(skip(cur, 24n)), link)
    case None{}:
      +found = run(s)
      picked(found, 0n, False{}, link, before_code.if(found, leading))

def next_step(at: Bool, +s: String, leading: Bool) -> Step:
  match at:
    case True{}:
      at_word(s, code_phrase(s), leading, link_phrase(s))
    case False{}:
      Copy{False{}, False{}}

def scan.go(
  +s: String, step: Step, +leading: Bool, +mask: Bool, +hit: Bool, +hint: Bool, out: String,
  fuel: Nat, known: Map<&2, Bool>
) -> Reading:
  match s step fuel:
    case SNil{} _ _:
      Reading{hit, hint, String.reverse(out), known}
    case _ _ 0n:
      Reading{hit, hint, String.reverse(out), known}
    case SCon{h, t} Match{n, +value, +rest, cue} 1n+left:
      prefix = String.take(s, n)
      scan.go(rest, at_word(rest, code_phrase(rest), False{}, link_phrase(rest)),
        False{}, mask, True{}, hint || cue, String.reverse(prefix ++ span(mask, value)) ++ out,
        left, remember(mask, value, known))
    case SCon{+c, +t} Copy{cue, link} 1n+left:
      +first = leading && gap(c)
      scan.go(t, next_step(Bool.not(word(c)), t, first), first, mask,
        hit || link, hint || cue, SCon{c, out}, left, known)

def scan(+s: String, +leading: Bool, mask: Bool) -> Reading:
  scan.go(s, next_step(True{}, s, leading), leading, mask, False{}, False{}, "", String.length(s),
    Map.new(&2, Bool))

def repeats.run(found: Maybe<&2, Run>, known: Map<&2, Bool>) -> Maybe<&2, Run>:
  match found:
    case None{}:
      None{}
    case Some{Digits{+code, rest}}:
      Bool.pick(Maybe<&2, Run>, Pair.snd(Map<&2, Bool>, Bool, Map.has(&2, Bool, known, code)),
        Some{Digits{code, rest}}, None{})

def repeats.at(at_word: Bool, s: String, known: Map<&2, Bool>) -> Maybe<&2, Run>:
  match at_word:
    case True{}:
      repeats.run(run(s), known)
    case False{}:
      None{}

def repeats.go(s: String, pick: Maybe<&2, Run>, +known: Map<&2, Bool>, out: String, fuel: Nat) ->
  String:
  match s pick fuel:
    case SNil{} _ _:
      String.reverse(out)
    case _ _ 0n:
      String.reverse(out)
    case SCon{c, t} Some{Digits{code, +rest}} 1n+left:
      repeats.go(rest, repeats.at(True{}, rest, known), known,
        String.reverse(span(True{}, code)) ++ out, left)
    case SCon{+c, +t} None{} 1n+left:
      repeats.go(t, repeats.at(Bool.not(word(c)), t, known), known, SCon{c, out}, left)

# A known code can occur in another alternative without its surrounding phrase.
def shown_with(r: Reading, +known: Map<&2, Bool>) -> String:
  Reading{hit, hint, +text, codes} = r
  match known:
    case MTip{}:
      text
    case _:
      repeats.go(text, repeats.at(True{}, text, known), known, "", String.length(text))

def shown(+r: Reading) -> String:
  shown_with(r, matched(r))
