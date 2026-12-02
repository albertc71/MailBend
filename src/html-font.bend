# Inline font shorthand declarations. Font size and family are required
# except for system fonts and CSS-wide keywords (CSS Fonts 3, section 3.7).
import Base
import ./codec.bend as C

def among(s: String, values: List<&2, String>) -> Bool:
  List.contains(~String, ~String.eq, values, s)

def token_push(+current: String, rev: List<&2, String>) -> List<&2, String>:
  List.filter.put(String, String.reverse(current), rev, Bool.not(String.is_empty(current)))

def token_cut(cut: Bool, current: String, rev: List<&2, String>) -> List<&2, String>:
  match cut:
    case True{}:
      token_push(current, rev)
    case False{}:
      rev

type Scan is Data:
  Bare{}
  Quoted{quote: Char, escaped: Bool}
  Comment{}

def is_quote(+c: Char) -> Bool:
  Char.is_eq(c, '"') || Char.is_eq(c, C.chr(39))

def split.put(cut: Bool, c: Char, part: String, rev: List<&2, String>)
  -> String & List<&2, String>:
  match cut:
    case True{}:
      ("", String.reverse(part) <> rev)
    case False{}:
      (SCon{c, part}, rev)

def split.go(s: String, +sep: Char, pieces: String & List<&2, String>, at: Scan)
  -> List<&2, String>:
  match s pieces at:
    case SNil{} Tuple{part, rev} _:
      List.reverse(&2, String, String.reverse(part) <> rev)
    case SCon{'*', SCon{'/', tail}} _ Comment{}:
      split.go(tail, sep, pieces, Bare{})
    case SCon{_, tail} _ Comment{}:
      split.go(tail, sep, pieces, Comment{})
    case SCon{'/', SCon{'*', tail}} Tuple{part, rev} Bare{}:
      split.go(tail, sep, (SCon{' ', part}, rev), Comment{})
    case SCon{c, tail} Tuple{part, rev} Quoted{quote, True{}}:
      split.go(tail, sep, (SCon{c, part}, rev), Quoted{quote, False{}})
    case SCon{+c, tail} Tuple{part, rev} Quoted{+quote, False{}}:
      split.go(tail, sep, (SCon{c, part}, rev), Bool.pick(Scan, Char.is_eq(c, quote), Bare{},
        Quoted{quote, Char.is_eq(c, '\\')}))
    case SCon{+c, tail} Tuple{part, rev} Bare{}:
      split.go(tail, sep, split.put(Char.is_eq(c, sep), c, part, rev),
        Bool.pick(Scan, is_quote(c), Quoted{c, False{}}, Bare{}))

def split(s: String, separator: Char) -> List<&2, String>:
  split.go(s, separator, ("", []), Bare{})

def tokens(s: String, +current: String, rev: List<&2, String>, at: Scan) -> List<&2, String>:
  match s at:
    case SNil{} Bare{}:
      List.reverse(&2, String, token_push(current, rev))
    case SNil{} _:
      []
    case SCon{_, tail} Quoted{quote, True{}}:
      tokens(tail, current, rev, Quoted{quote, False{}})
    case SCon{'\\', tail} Quoted{quote, False{}}:
      tokens(tail, current, rev, Quoted{quote, True{}})
    case SCon{'\n', _} Quoted{_, False{}}:
      []
    case SCon{'\r', _} Quoted{_, False{}}:
      []
    case SCon{'\u{C}', _} Quoted{_, False{}}:
      []
    case SCon{+c, tail} Quoted{+quote, False{}}:
      +end = Char.is_eq(c, quote)
      tokens(tail, current, List.filter.put(String, "quoted family", rev, end),
        Bool.pick(Scan, end, Bare{}, Quoted{quote, False{}}))
    case SCon{'/', tail} Bare{}:
      tokens(tail, "", "/" <> token_push(current, rev), Bare{})
    case SCon{',', tail} Bare{}:
      tokens(tail, "", "," <> token_push(current, rev), Bare{})
    case SCon{+c, tail} Bare{}:
      +blank = Char.is_space(c) && Bool.not(Char.is_eq(c, C.chr(11)))
      +quote = is_quote(c)
      +separator = blank || quote
      tokens(tail, Bool.pick(String, separator, "", SCon{c, current}),
        token_cut(separator, current, rev),
        Bool.pick(Scan, quote, Quoted{c, False{}}, Bare{}))
    case _ Comment{}:
      []

type Number is Data:
  Number{unit: String, zero: Bool}

def number.scan(fuel: Nat, +s: String, +dot: Bool, +digit: Bool, +zero: Bool, done: Bool)
  -> Maybe<&2, Number>:
  match fuel s done:
    case 0n _ _:
      Bool.pick(Maybe<&2, Number>, digit, Some{Number{s, zero}}, None{})
    case _ _ True{}:
      Bool.pick(Maybe<&2, Number>, digit, Some{Number{s, zero}}, None{})
    case 1n+left SCon{'.', SCon{+next, +rest}} False{}:
      +decimal = Bool.not(dot) && Char.is_digit(next)
      number.scan(left, Bool.pick(String, decimal, SCon{next, rest}, s), True{}, digit, zero,
        Bool.not(decimal))
    case 1n+left SCon{+c, tail} False{}:
      +numeric = Char.is_digit(c)
      number.scan(left, Bool.pick(String, numeric, tail, s), dot, digit || numeric,
        zero && (Bool.not(numeric) || Char.is_eq(c, '0')), Bool.not(numeric))
    case _ SNil{} False{}:
      Bool.pick(Maybe<&2, Number>, digit, Some{Number{"", zero}}, None{})

def number.signed(parsed: Maybe<&2, Number>) -> Maybe<&2, Number>:
  match parsed:
    case Some{Number{unit, True{}}}:
      Some{Number{unit, True{}}}
    case _:
      None{}

def number(+s: String) -> Maybe<&2, Number>:
  match s:
    case SCon{'+', +tail}:
      number.scan(String.length(tail), tail, False{}, False{}, True{}, False{})
    case SCon{'-', +tail}:
      number.signed(number.scan(String.length(tail), tail, False{}, False{}, True{}, False{}))
    case _:
      number.scan(String.length(s), s, False{}, False{}, True{}, False{})

def length(unit: String) -> Bool:
  among(unit, ["%", "cap", "ch", "cm", "dvb", "dvh", "dvi", "dvmax", "dvmin", "dvw",
    "em", "ex", "ic", "in", "lh", "lvb", "lvh", "lvi", "lvmax", "lvmin", "lvw",
    "mm", "pc", "pt", "px", "q", "rcap", "rch", "rem", "rex", "ric", "rlh",
    "svb", "svh", "svi", "svmax", "svmin", "svw", "vb", "vh", "vi", "vmax", "vmin", "vw"])

def size.numeric(parsed: Maybe<&2, Number>, value: String) -> Maybe<&2, String>:
  match parsed:
    case Some{Number{+unit, +zero}}:
      Bool.pick(Maybe<&2, String>, length(unit) || (zero && String.is_empty(unit)),
        Some{Bool.pick(String, zero, "0", value)}, None{})
    case None{}:
      None{}

def size(+s: String) -> Maybe<&2, String>:
  Bool.pick(Maybe<&2, String>, among(s, ["xx-small", "x-small", "small", "medium", "large",
    "x-large", "xx-large", "xxx-large", "smaller", "larger"]), Some{s}, size.numeric(number(s), s))

# In font-size, these units use the parent's size or glyph metrics.
# Root-relative lengths and line-height units use a different basis.
def size_zero.numeric(parsed: Maybe<&2, Number>, parent_zero: Bool) -> Bool:
  match parsed:
    case Some{Number{+unit, True{}}}:
      String.is_empty(unit) || length(unit)
    case Some{Number{unit, False{}}}:
      parent_zero && among(unit, ["%", "em", "ex", "cap", "ch", "ic"])
    case None{}:
      False{}

def size_zero(value: String, +parent_zero: Bool) -> Bool:
  match value:
    case "":
      parent_zero
    case "inherit":
      parent_zero
    case "unset":
      parent_zero
    case "0":
      True{}
    case _:
      size_zero.numeric(number(value), parent_zero)

def line_height.numeric(parsed: Maybe<&2, Number>) -> Bool:
  match parsed:
    case Some{Number{+unit, _}}:
      String.is_empty(unit) || length(unit)
    case None{}:
      False{}

def line_height(+s: String) -> Bool:
  String.eq(s, "normal") || line_height.numeric(number(s))

def css_wide(s: String) -> Bool:
  among(s, ["inherit", "initial", "unset", "revert", "revert-layer"])

def ident.start(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_eq(c, '_') || U32.is_ge(C.u(c), 128)

def ident.rest(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{+c, tail}:
      (ident.start(c) || Char.is_digit(c) || Char.is_eq(c, '-')) && ident.rest(tail)

def ident(s: String) -> Bool:
  match s:
    case SCon{'-', SCon{+c, tail}}:
      (ident.start(c) || Char.is_eq(c, '-')) && ident.rest(tail)
    case SCon{+c, tail}:
      ident.start(c) && ident.rest(tail)
    case SNil{}:
      False{}

def family(words: List<&2, String>, +have_name: Bool, +quoted_name: Bool) -> Bool:
  match words:
    case Nil{}:
      have_name
    case "," <> tail:
      have_name && family(tail, False{}, False{})
    case "quoted family" <> tail:
      Bool.not(have_name) && family(tail, True{}, True{})
    case +word <> tail:
      Bool.not(quoted_name || css_wide(word) || String.eq(word, "default")) &&
        ident(word) && family(tail, True{}, False{})

def after_size(+value: String, words: List<&2, String>) -> Maybe<&2, String>:
  match words:
    case "/" <> line <> rest:
      Bool.pick(Maybe<&2, String>, line_height(line) && family(rest, False{}, False{}),
        Some{value}, None{})
    case _:
      Bool.pick(Maybe<&2, String>, family(words, False{}, False{}), Some{value}, None{})

# Each named slot can occur once. "normal" can occupy any unused slot.
def prefix_bit(+s: String) -> U32:
  match s:
    case "italic":
      1
    case "oblique":
      1
    case "small-caps":
      2
    case "normal":
      16
    case _:
      Bool.pick(U32, among(s, ["bold", "bolder", "lighter", "100", "200", "300", "400",
        "500", "600", "700", "800", "900"]), 4,
        Bool.pick(U32, among(s, ["ultra-condensed", "extra-condensed", "condensed",
          "semi-condensed", "semi-expanded", "expanded", "extra-expanded", "ultra-expanded"]), 8, 0))

def take(words: List<&2, String>, +used: U32, +slots: U32, parsed: Maybe<&2, String>,
  valid: Bool) -> Maybe<&2, String>:
  match words parsed valid:
    case _ _ False{}:
      None{}
    case _ Some{value} True{}:
      after_size(value, words)
    case +word <> rest None{} True{}:
      +bit = prefix_bit(word)
      +is_prefix = U32.is_ne(bit, 0) && U32.is_zero(U32.and(used, bit)) && U32.is_ne(slots, 0)
      +value = size(word)
      take(rest, U32.or(used, U32.and(bit, 15)), (slots - 1 : U32), value,
        is_prefix || Maybe.is_some(&2, String, value))
    case Nil{} None{} True{}:
      None{}

def shorthand(+s: String) -> Maybe<&2, String>:
  Bool.pick(Maybe<&2, String>, css_wide(s), Some{s},
    Bool.pick(Maybe<&2, String>, among(s, ["caption", "icon", "menu", "message-box",
      "small-caption", "status-bar"]), Some{"initial"},
      take(tokens(s, "", [], Bare{}), 0, 4, None{}, True{})))
