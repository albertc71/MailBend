# Inline font declarations and zero-size resolution. The font shorthand
# requires size and family except for system fonts and CSS-wide keywords.
import Base
import ./codec.bend as C
import ./mime.bend as M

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

def number.unsigned(+s: String) -> Maybe<&2, Number>:
  number.scan(String.length(s), s, False{}, False{}, True{}, False{})

def number(s: String) -> Maybe<&2, Number>:
  match s:
    case SCon{'+', tail}:
      number.unsigned(tail)
    case SCon{'-', tail}:
      number.signed(number.unsigned(tail))
    case _:
      number.unsigned(s)

type Basis is Data:
  LocalFont{}
  ParentLine{}
  RootFont{}
  RootLine{}
  Independent{}
  Unsupported{}

def length_basis(+unit: String) -> Basis:
  Bool.pick(Basis, String.eq(unit, "lh"), ParentLine{},
    Bool.pick(Basis, String.eq(unit, "rlh"), RootLine{},
      Bool.pick(Basis, among(unit, ["%", "em", "ex", "cap", "ch", "ic"]), LocalFont{},
        Bool.pick(Basis, among(unit, ["rem", "rex", "rcap", "rch", "ric"]), RootFont{},
          Bool.pick(Basis, among(unit, ["cm", "mm", "in", "pc", "pt", "px", "q",
            "vb", "vh", "vi", "vmax", "vmin", "vw", "dvb", "dvh", "dvi", "dvmax", "dvmin", "dvw",
            "lvb", "lvh", "lvi", "lvmax", "lvmin", "lvw",
            "svb", "svh", "svi", "svmax", "svmin", "svw"]),
            Independent{}, Unsupported{})))))

def basis_supported(basis: Basis) -> Bool:
  match basis:
    case Unsupported{}:
      False{}
    case _:
      True{}

def size.invalid.number(parsed: Maybe<&2, Number>, negative: Bool) -> Bool:
  match parsed negative:
    case Some{Number{"", False{}}} _:
      True{}
    case Some{Number{unit, False{}}} True{}:
      basis_supported(length_basis(unit))
    case _ _:
      False{}

# Reject known-invalid sizes while leaving unsupported syntax to resolution.
def size.invalid(value: String) -> Bool:
  match value:
    case SCon{'-', tail}:
      size.invalid.number(number.unsigned(tail), True{})
    case _:
      size.invalid.number(number(value), False{})

def keyword_basis(+s: String) -> Basis:
  Bool.pick(Basis, among(s, ["smaller", "larger"]), LocalFont{},
    Bool.pick(Basis, among(s, ["xx-small", "x-small", "small", "medium", "large",
      "x-large", "xx-large", "xxx-large"]), Independent{}, Unsupported{}))

def size.numeric(parsed: Maybe<&2, Number>, value: String) -> Maybe<&2, String>:
  match parsed:
    case Some{Number{+unit, +zero}}:
      Bool.pick(Maybe<&2, String>, basis_supported(length_basis(unit)) ||
        (zero && String.is_empty(unit)),
        Some{Bool.pick(String, zero, "0", value)}, None{})
    case None{}:
      None{}

def size.keyword(+s: String, basis: Basis) -> Maybe<&2, String>:
  match basis:
    case Unsupported{}:
      size.numeric(number(s), s)
    case _:
      Some{s}

def size(+s: String) -> Maybe<&2, String>:
  size.keyword(s, keyword_basis(s))

type Bases is Data:
  Bases{font_zero: Bool, parent_line_zero: Bool, root_font_zero: Bool, root_line_zero: Bool}

def basis_zero(basis: Basis, refs: Bases) -> Bool:
  match basis refs:
    case LocalFont{} Bases{font, _, _, _}:
      font
    case ParentLine{} Bases{_, line, _, _}:
      line
    case RootFont{} Bases{_, _, root_font, _}:
      root_font
    case RootLine{} Bases{_, _, _, root_line}:
      root_line
    case _ _:
      False{}

def size_zero.numeric(parsed: Maybe<&2, Number>, refs: Bases) -> Bool:
  match parsed:
    case Some{Number{+unit, True{}}}:
      String.is_empty(unit) || basis_supported(length_basis(unit))
    case Some{Number{unit, False{}}}:
      basis_zero(length_basis(unit), refs)
    case None{}:
      False{}

def size_zero.keyword(value: String, +basis: Basis, +refs: Bases) -> Bool:
  match basis:
    case Unsupported{}:
      size_zero.numeric(number(value), refs)
    case _:
      basis_zero(basis, refs)

def size_zero.of(i: U32, +value: String, +refs: Bases) -> Bool:
  match i:
    case 0:
      basis_zero(LocalFont{}, refs)
    case 1:
      basis_zero(LocalFont{}, refs)
    case 2:
      False{}
    case 3:
      True{}
    case _:
      size_zero.keyword(value, keyword_basis(value), refs)

def size_zero(+value: String, +refs: Bases) -> Bool:
  size_zero.of(C.index_of(value, ["", "inherit", "initial", "0"]), value, refs)

def line_height.numeric(parsed: Maybe<&2, Number>) -> Bool:
  match parsed:
    case Some{Number{+unit, _}}:
      String.is_empty(unit) || basis_supported(length_basis(unit))
    case None{}:
      False{}

def line_height(+s: String) -> Bool:
  String.eq(s, "normal") || line_height.numeric(number(s))

# In the inline-only cascade, rollback leaves inherited properties without
# a declaration on the element.
def css_wide.inherits(s: String) -> Bool:
  among(s, ["inherit", "unset", "revert", "revert-layer"])

def css_wide(+s: String) -> Bool:
  String.eq(s, "initial") || css_wide.inherits(s)

def css_wide.defaulted(+value: String) -> String:
  Bool.pick(String, css_wide.inherits(value), "inherit", value)

def line_height.compute(parsed: Maybe<&2, Number>, refs: Bases) -> M.HtmlLineHeight:
  match parsed:
    case Some{Number{_, True{}}}:
      M.FixedLineHeight{True{}}
    case Some{Number{"", False{}}}:
      M.FontLineHeight{}
    case Some{Number{unit, False{}}}:
      M.FixedLineHeight{basis_zero(length_basis(unit), refs)}
    case None{}:
      M.FontLineHeight{}

def line_height.resolve.of(i: U32, value: String, +inherited: M.HtmlLineHeight, refs: Bases)
  -> M.HtmlLineHeight:
  match i:
    case 0:
      inherited
    case 1:
      inherited
    case 2:
      M.FontLineHeight{}
    case _:
      line_height.compute(number(value), refs)

def line_height.resolve(+value: String, +inherited: M.HtmlLineHeight, refs: Bases)
  -> M.HtmlLineHeight:
  line_height.resolve.of(C.index_of(value, ["", "inherit", "initial"]), value, inherited, refs)

def line_height.zero(line: M.HtmlLineHeight, font_zero: Bool) -> Bool:
  match line:
    case M.FontLineHeight{}:
      font_zero
    case M.FixedLineHeight{zero}:
      zero

def initial_metrics() -> M.HtmlFont:
  M.HtmlFont{False{}, M.FontLineHeight{}}

# A unitless factor or normal scales with the descendant's font. A computed
# length, including a percentage resolved at its declaration, inherits as-is.
def metrics(size: String, line: String, parent: M.HtmlFont, root: M.HtmlFont, is_root: Bool)
  -> M.HtmlFont:
  match size line parent root:
    case "" "" _ _:
      parent
    case _ _ M.HtmlFont{+parent_size, +parent_line} M.HtmlFont{+root_size, root_line}:
      +parent_line_zero = line_height.zero(parent_line, parent_size)
      +root_line_zero = line_height.zero(root_line, root_size)
      +size_zero = size_zero(css_wide.defaulted(size),
        Bases{parent_size, parent_line_zero, root_size, root_line_zero})
      # The root's own line height can use its new font size, but lh and rlh
      # on the root use the initial line-height metric to avoid a cycle.
      line_root_size = Bool.pick(Bool, is_root, size_zero, root_size)
      M.HtmlFont{size_zero, line_height.resolve(css_wide.defaulted(line), parent_line,
        Bases{size_zero, parent_line_zero, line_root_size, root_line_zero})}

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
    case +word <> tail:
      +comma = String.eq(word, ",")
      +quoted = String.eq(word, "quoted family")
      Bool.pick(Bool, comma, have_name,
        Bool.pick(Bool, quoted, Bool.not(have_name),
          Bool.not(quoted_name || css_wide(word) || String.eq(word, "default")) &&
            ident(word))) &&
        family(tail, Bool.not(comma), quoted)

type Shorthand is Data:
  Shorthand{size: String, line_height: String}

def after_size(+value: String, words: List<&2, String>) -> Maybe<&2, Shorthand>:
  match words:
    case "/" <> +line <> rest:
      Bool.pick(Maybe<&2, Shorthand>, line_height(line) && family(rest, False{}, False{}),
        Some{Shorthand{value, line}}, None{})
    case _:
      Bool.pick(Maybe<&2, Shorthand>, family(words, False{}, False{}),
        Some{Shorthand{value, "normal"}}, None{})

# Each named slot can occur once. "normal" can occupy any unused slot.
def prefix_bit(+s: String) -> U32:
  Bool.pick(U32, among(s, ["italic", "oblique"]), 1,
    Bool.pick(U32, String.eq(s, "small-caps"), 2,
      Bool.pick(U32, String.eq(s, "normal"), 16,
        Bool.pick(U32, among(s, ["bold", "bolder", "lighter", "100", "200", "300", "400",
          "500", "600", "700", "800", "900"]), 4,
          Bool.pick(U32, among(s, ["ultra-condensed", "extra-condensed", "condensed",
            "semi-condensed", "semi-expanded", "expanded", "extra-expanded", "ultra-expanded"]),
            8, 0)))))

def take(words: List<&2, String>, +used: U32, +slots: U32, parsed: Maybe<&2, String>,
  valid: Bool) -> Maybe<&2, Shorthand>:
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

def shorthand(+s: String) -> Maybe<&2, Shorthand>:
  Bool.pick(Maybe<&2, Shorthand>, css_wide(s), Some{Shorthand{s, s}},
    Bool.pick(Maybe<&2, Shorthand>, among(s, ["caption", "icon", "menu", "message-box",
      "small-caption", "status-bar"]), Some{Shorthand{"initial", "normal"}},
      take(tokens(s, "", [], Bare{}), 0, 4, None{}, True{})))
