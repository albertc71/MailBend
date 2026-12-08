# Byte-level codecs. A "byte string" is a String whose characters are all
# in 0..255, one per byte: that is how mailbend-tls hands over server data,
# and how composed messages are built before they go to the wire.

import Base
import ./charsets.bend as CS

def u(c: Char) -> U32:
  Char.to_u32(c)

def chr(n: U32) -> Char:
  Char.from_u32(n)

def between(+x: U32, lo: U32, hi: U32) -> Bool:
  U32.is_ge(x, lo) && U32.is_le(x, hi)

# MIME tokens exclude whitespace, controls and RFC 2045 tspecials.
def mime_token_chars(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{+c, t}:
      +n = u(c)
      U32.is_gt(n, 32) && U32.is_lt(n, 127) &&
        Bool.not(String.contains("()<>@,;:\\\"/[]?=", SCon{c, ""})) && mime_token_chars(t)

def mime_token(+s: String) -> Bool:
  Bool.not(String.is_empty(s)) && mime_token_chars(s)

# The replacement character U+FFFD, for input that cannot be decoded.
def repl() -> Char:
  chr(65533)

# Byte strings
# ------------

# The byte string of these byte values.
def bytes_str(xs: List<&2, U32>) -> String:
  match xs:
    case Nil{}:
      ""
    case x <> t:
      SCon{chr(x), bytes_str(t)}

# The number of bytes in a byte string.
def byte_len(s: String) -> U32:
  U32.from_nat(String.length(s))

# How a dry run shows `n` bytes of a message or file instead of the bytes.
def size_note(n: U32) -> String:
  "<" ++ U32.show(n) ++ " bytes>"

# UTF-8 encoding
# --------------

# Number of UTF-8 bytes code point n takes.
def utf8_width(+n: U32) -> U32:
  Bool.pick(U32, U32.is_lt(n, 128), 1,
    Bool.pick(U32, U32.is_lt(n, 2048), 2,
      Bool.pick(U32, U32.is_lt(n, 65536), 3, 4)))

# A continuation byte carrying the low six bits of x.
def utf8_encode.cont(x: U32) -> Char:
  chr((128 + (x .&. 63) : U32))

# Code point n as its `width` UTF-8 bytes, in front of `rest`.
def utf8_encode.put(width: U32, +n: U32, rest: String) -> String:
  match width:
    case 1:
      SCon{chr(n), rest}
    case 2:
      SCon{chr((192 + (n >> 6n) : U32)), SCon{utf8_encode.cont(n), rest}}
    case 3:
      SCon{chr((224 + (n >> 12n) : U32)),
        SCon{utf8_encode.cont((n >> 6n : U32)),
          SCon{utf8_encode.cont(n), rest}}}
    case _:
      SCon{chr((240 + (n >> 18n) : U32)),
        SCon{utf8_encode.cont((n >> 12n : U32)),
          SCon{utf8_encode.cont((n >> 6n : U32)),
            SCon{utf8_encode.cont(n), rest}}}}

# Text to UTF-8 bytes.
def utf8_encode(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{c, t}:
      +n = u(c)
      utf8_encode.put(utf8_width(n), n, utf8_encode(t))

def utf8_len.go(s: String, acc: U32) -> U32:
  match s:
    case SNil{}:
      acc
    case SCon{c, t}:
      utf8_len.go(t, (acc + utf8_width(u(c)) : U32))

# Number of UTF-8 bytes the text takes on the wire, counted in a loop: a
# message to append may run to megabytes.
def utf8_len(s: String) -> U32:
  utf8_len.go(s, 0)

# UTF-8 decoding
# --------------

# Decoder state: the code point so far, how many continuation bytes are
# still expected, the least value the open sequence must reach, and the
# text so far, reversed.
type Utf8State is Data:
  Utf8State{cp: U32, need: U32, min: U32, out: String}

# How many continuation bytes follow lead byte b; 4 marks a byte that
# cannot start a sequence.
def utf8_decode.need(+b: U32) -> U32:
  Bool.pick(U32, U32.is_lt(b, 128), 0,
    Bool.pick(U32, between(b, 194, 223), 1,
      Bool.pick(U32, between(b, 224, 239), 2,
        Bool.pick(U32, between(b, 240, 244), 3, 4))))

def utf8_decode.lower(+lead: U32) -> U32:
  Bool.pick(U32, U32.is_eq(lead, 224), 160, Bool.pick(U32, U32.is_eq(lead, 240), 144, 128))

def utf8_decode.upper(+lead: U32) -> U32:
  Bool.pick(U32, U32.is_eq(lead, 237), 159, Bool.pick(U32, U32.is_eq(lead, 244), 143, 191))

# Opens the sequence lead byte b starts, given how many bytes it needs.
# The least value is U+0080 for 2 bytes, U+0800 for 3, U+10000 for 4:
# anything below is overlong.
def utf8_decode.lead.put(need: U32, b: U32, out: String) -> Utf8State:
  match need:
    case 0:
      Utf8State{0, 0, 0, SCon{chr(b), out}}
    case 1:
      Utf8State{(b .&. 31 : U32), 1, 128, out}
    case 2:
      Utf8State{(b .&. 15 : U32), 2, 2048, out}
    case 3:
      Utf8State{(b .&. 7 : U32), 3, 65536, out}
    case _:
      Utf8State{0, 0, 0, SCon{repl(), out}}

def utf8_decode.lead(+b: U32, out: String) -> Utf8State:
  utf8_decode.lead.put(utf8_decode.need(b), b, out)

# A match, not a Bool.pick: an argument is built before the call, and the
# runtime refuses a Char that is a surrogate or out of range.
def utf8_decode.char.if(bad: Bool, cp: U32) -> Char:
  match bad:
    case True{}:
      repl()
    case False{}:
      chr(cp)

# The char a finished sequence decodes to: U+FFFD when it is overlong (below
# `min`), a surrogate or out of range.
def utf8_decode.char(+cp: U32, min: U32) -> Char:
  bad = between(cp, 55296, 57343) || U32.is_gt(cp, 1114111)
    || U32.is_lt(cp, min)
  utf8_decode.char.if(bad, cp)

# Adds a continuation byte's bits; `last` ends the sequence.
def utf8_decode.more(
  last: Bool, cp: U32, need: U32, min: U32, out: String
) -> Utf8State:
  match last:
    case True{}:
      Utf8State{0, 0, 0, SCon{utf8_decode.char(cp, min), out}}
    case False{}:
      Utf8State{cp, (need - 1 : U32), min, out}

# Byte b inside an open sequence: a continuation byte when `ok`; otherwise
# the sequence is cut short, becomes U+FFFD, and b starts afresh.
def utf8_decode.cont(
  ok: Bool, b: U32, cp: U32, +need: U32, min: U32, out: String
) -> Utf8State:
  match ok:
    case True{}:
      utf8_decode.more(U32.is_eq(need, 1),
        ((cp << 6n) .|. (b .&. 63) : U32), need, min, out)
    case False{}:
      utf8_decode.lead(b, SCon{repl(), out})

# Recover the original lead only before the first continuation of a
# three- or four-byte sequence, where WHATWG restricts the byte range.
def utf8_decode.first_lead(need: U32, min: U32, +cp: U32) -> U32:
  match need:
    case 2:
      Bool.pick(U32, U32.is_eq(min, 2048), (224 + cp : U32), 0)
    case 3:
      (240 + cp : U32)
    case _:
      0

def utf8_decode.cont_ok(strict: Bool, b: U32, cp: U32, need: U32, min: U32) -> Bool:
  match strict:
    case True{}:
      +lead = utf8_decode.first_lead(need, min, cp)
      between(b, utf8_decode.lower(lead), utf8_decode.upper(lead))
    case False{}:
      between(b, 128, 191)

# Byte b, with no sequence open when `idle`.
def utf8_decode.next(
  idle: Bool, strict: Bool, +b: U32, +cp: U32, +need: U32, +min: U32, out: String
) -> Utf8State:
  match idle:
    case True{}:
      utf8_decode.lead(b, out)
    case False{}:
      utf8_decode.cont(utf8_decode.cont_ok(strict, b, cp, need, min), b, cp, need, min, out)

def utf8_decode.step.mode(st: Utf8State, b: U32, strict: Bool) -> Utf8State:
  Utf8State{cp, +need, min, out} = st
  utf8_decode.next(U32.is_zero(need), strict, b, cp, need, min, out)

def utf8_decode.step(st: Utf8State, b: U32) -> Utf8State:
  utf8_decode.step.mode(st, b, False{})

def utf8_decode.go(s: String, st: Utf8State, +strict: Bool) -> Utf8State:
  match s:
    case SNil{}:
      st
    case SCon{c, t}:
      utf8_decode.go(t, utf8_decode.step.mode(st, u(c), strict), strict)

# The decoded text; a sequence still open at the end becomes U+FFFD.
def utf8_decode.fin(st: Utf8State) -> String:
  Utf8State{_, need, _, +out} = st
  String.reverse(Bool.pick(String, U32.is_zero(need), out, SCon{repl(), out}))

def utf8_decode.as(bytes: String, strict: Bool) -> String:
  utf8_decode.fin(utf8_decode.go(bytes, Utf8State{0, 0, 0, ""}, strict))

# UTF-8 bytes to text, with the existing grouping of malformed sequences.
def utf8_decode(bytes: String) -> String:
  utf8_decode.as(bytes, False{})

# Valid UTF-8, with a flag distinguishing ASCII from non-ASCII text.
def utf8_scan.go(
  s: String, +need: U32, lo: U32, hi: U32, ascii: Bool, ok: Bool
) -> Maybe<&2, Bool>:
  match s ok:
    case _ False{}:
      None{}
    case SNil{} True{}:
      Bool.pick(Maybe<&2, Bool>, U32.is_zero(need), Some{ascii}, None{})
    case SCon{c, t} True{}:
      +n = u(c)
      +lead = U32.is_zero(need)
      +more = utf8_decode.need(n)
      plain = U32.is_lt(n, 128)
      valid = Bool.pick(Bool, lead, U32.is_lt(more, 4), between(n, lo, hi))
      utf8_scan.go(t, Bool.pick(U32, lead, more, (need - 1 : U32)),
        Bool.pick(U32, lead, utf8_decode.lower(n), 128),
        Bool.pick(U32, lead, utf8_decode.upper(n), 191),
        ascii && plain, valid)

def utf8_scan(bytes: String) -> Maybe<&2, Bool>:
  utf8_scan.go(bytes, 0, 128, 191, True{}, True{})

# UTF-16 decoding
# ---------------

# Whether UTF-16 unit n is a high surrogate, the first half of a pair.
def utf16_high(n: U32) -> Bool:
  between(n, 55296, 56319)

# The reversed text `out` with U+FFFD for the unpaired high surrogate `hi`,
# if any (0 is none).
def utf16_unpaired(hi: U32, +out: String) -> String:
  Bool.pick(String, U32.is_zero(hi), out, SCon{repl(), out})

def utf16_unit.char(bad: Bool, n: U32, out: String) -> String:
  match bad:
    case True{}:
      SCon{repl(), out}
    case False{}:
      SCon{chr(n), out}

def utf16_unit.pair(pair: Bool, +n: U32, hi: U32, out: String) -> String:
  match pair:
    case True{}:
      SCon{chr((65536 + (hi - 55296) * 1024 + (n - 56320) : U32)), out}
    case False{}:
      utf16_unit.char(between(n, 55296, 57343), n, utf16_unpaired(hi, out))

def utf16_unit.if(high: Bool, +n: U32, +hi: U32, out: String) -> String:
  match high:
    case True{}:
      utf16_unpaired(hi, out)
    case False{}:
      utf16_unit.pair(between(n, 56320, 57343) && Bool.not(U32.is_zero(hi)),
        n, hi, out)

# The reversed text `out` after UTF-16 unit n, given the pending high
# surrogate `hi` (0 for none). A low surrogate completes `hi`, and a lone
# surrogate becomes U+FFFD. A high surrogate n only settles an older `hi`:
# the caller keeps n pending (see utf16_high).
def utf16_unit(+n: U32, hi: U32, out: String) -> String:
  utf16_unit.if(utf16_high(n), n, hi, out)

def utf16_decode.go(bytes: String, +be: Bool, +hi: U32, out: String, lossy: Bool)
  -> String & Bool:
  match bytes:
    case SNil{}:
      (String.reverse(utf16_unpaired(hi, out)), lossy || Bool.not(U32.is_zero(hi)))
    case SCon{_, SNil{}}:
      (String.reverse(SCon{repl(), out}), True{})
    case SCon{a, SCon{b, rest}}:
      +x = u(a)
      +y = u(b)
      +unit = Bool.pick(U32, be, (x * 256 + y : U32), (y * 256 + x : U32))
      bad = Bool.xor(Bool.not(U32.is_zero(hi)), between(unit, 56320, 57343))
      utf16_decode.go(rest, be, Bool.pick(U32, utf16_high(unit), unit, 0),
        utf16_unit(unit, hi, out), lossy || bad)

# Other charsets
# --------------

# A single-byte index as a binary tree, so that a byte finds its code point
# in seven steps instead of a walk along the table.
type Lookup is Data:
  Leaf{c: Char}
  Node{lo: Lookup, hi: Lookup}

def lookup.leaves(s: String) -> List<&2, Lookup>:
  match s:
    case SNil{}:
      []
    case SCon{c, t}:
      Leaf{c} <> lookup.leaves(t)

def lookup.pairs(ts: List<&2, Lookup>) -> List<&2, Lookup>:
  match ts:
    case a <> b <> t:
      Node{a, b} <> lookup.pairs(t)
    case _:
      []

def lookup.top(ts: List<&2, Lookup>) -> Lookup:
  match ts:
    case t <> _:
      t
    case Nil{}:
      Leaf{repl()}

# The tree of 2^n leaves: each round pairs neighbours, so the root splits on
# the highest bit of an entry's position.
def lookup.fold(n: Nat, ts: List<&2, Lookup>) -> Lookup:
  match n:
    case 0n:
      lookup.top(ts)
    case 1n+p:
      lookup.fold(p, lookup.pairs(ts))

# Entry k of a tree folded from 2^n leaves.
def lookup.find(+n: Nat, t: Lookup, +k: U32) -> Char:
  match n t:
    case 1n+p Node{lo, hi}:
      bit = ((k >> p) .&. 1 : U32)
      lookup.find(p, Bool.pick(Lookup, U32.is_zero(bit), lo, hi), k)
    case _ Leaf{c}:
      c
    case 0n Node{_, _}:
      repl()

def single_byte_decode.char(high: Bool, +t: Lookup, c: Char) -> Char:
  match high:
    case True{}:
      lookup.find(7n, t, (u(c) - 128 : U32))
    case False{}:
      c

# Bytes in a single-byte charset to text: ASCII stays, and each byte from
# 0x80 reads through the index tree t.
def single_byte_decode.go(bytes: String, +t: Lookup, out: String) -> String:
  match bytes:
    case SNil{}:
      String.reverse(out)
    case SCon{+c, rest}:
      ch = single_byte_decode.char(U32.is_ge(u(c), 128), t, c)
      single_byte_decode.go(rest, t, SCon{ch, out})

def single_byte_decode(i: CS.Index, bytes: String) -> String:
  single_byte_decode.go(bytes, lookup.fold(7n, lookup.leaves(CS.Index.table(i))), "")

def cp1252_code.if(c1: Bool, +n: U32) -> U32:
  match c1:
    case True{}:
      u(lookup.find(7n, lookup.fold(7n, lookup.leaves(CS.windows_1252())), (n - 128 : U32)))
    case False{}:
      n

# The code point of the Windows-1252 byte n, which is also how HTML reads a
# numeric reference from 128 to 159. Only 0x80 to 0x9F differ from Latin-1,
# so any other n stays as it is.
def cp1252_code(+n: U32) -> U32:
  cp1252_code.if(between(n, 128, 159), n)

# The unsupported multibyte fallback keeps ASCII and replaces other bytes.
def multi_byte_decode.go(bytes: String, out: String) -> String:
  match bytes:
    case SNil{}:
      String.reverse(out)
    case SCon{+c, t}:
      ch = Bool.pick(Char, U32.is_lt(u(c), 128), c, repl())
      multi_byte_decode.go(t, SCon{ch, out})

def user_defined_decode.go(bytes: String, out: String) -> String:
  match bytes:
    case SNil{}:
      String.reverse(out)
    case SCon{c, rest}:
      +b = u(c)
      n = Bool.pick(U32, U32.is_lt(b, 128), b, (b + 63232 : U32))
      user_defined_decode.go(rest, SCon{chr(n), out})

# Japanese legacy encodings
# -------------------------

def jis0208() -> Lookup:
  lookup.fold(CS.jis0208.depth(), lookup.leaves(CS.jis0208()))

def jis0212() -> Lookup:
  lookup.fold(CS.jis0212.depth(), lookup.leaves(CS.jis0212()))

type JisTables is Data:
  JisTables{standard: Maybe<&2, Lookup>, supplementary: Maybe<&2, Lookup>}

def jis_tables() -> JisTables:
  JisTables{None{}, None{}}

def jis0208.cached(table: Maybe<&2, Lookup>) -> Lookup:
  match table:
    case Some{value}:
      value
    case None{}:
      jis0208()

def jis0212.cached(table: Maybe<&2, Lookup>) -> Lookup:
  match table:
    case Some{value}:
      value
    case None{}:
      jis0212()

def katakana(b: U32, start: U32) -> Char:
  chr((65377 + b - start : U32))

# Shift_JIS interprets a range of pointers as Windows private-use characters.
def shift_jis_decode.index(private: Bool, +p: U32, table: Lookup) -> Char:
  match private:
    case True{}:
      chr((57344 + p - 8836 : U32))
    case False{}:
      lookup.find(CS.jis0208.depth(), table, p)

def shift_jis_decode.pair(valid: Bool, +a: U32, +b: U32, table: Lookup) -> Char:
  match valid:
    case True{}:
      row = Bool.pick(U32, U32.is_lt(a, 160), (a - 129 : U32), (a - 193 : U32))
      col = Bool.pick(U32, U32.is_lt(b, 127), (b - 64 : U32), (b - 65 : U32))
      +p = (row * 188 + col : U32)
      shift_jis_decode.index(between(p, 8836, 10715), p, table)
    case False{}:
      repl()

def shift_jis_decode.single(+b: U32) -> Char:
  Bool.pick(Char, U32.is_le(b, 128), chr(b),
    Bool.pick(Char, between(b, 161, 223), katakana(b, 161), repl()))

def shift_jis_decode.go(bytes: String, +table: Lookup, lead: U32, +out: String) -> String:
  match bytes lead:
    case SNil{} _:
      String.reverse(Bool.pick(String, U32.is_zero(lead), out, SCon{repl(), out}))
    case SCon{c, rest} 0:
      +b = u(c)
      +start = between(b, 129, 159) || between(b, 224, 252)
      shift_jis_decode.go(rest, table, Bool.pick(U32, start, b, 0),
        Bool.pick(String, start, out, SCon{shift_jis_decode.single(b), out}))
    case SCon{+c, rest} _:
      +b = u(c)
      +ch = shift_jis_decode.pair(between(b, 64, 126) || between(b, 128, 252),
        lead, b, table)
      retry = U32.is_eq(u(ch), 65533) && U32.is_lt(b, 128)
      +acc : String = SCon{ch, out}
      shift_jis_decode.go(rest, table, 0, Bool.pick(String, retry, SCon{c, acc}, acc))

def euc_jp_decode.index(jis212: Bool, +p: U32, a: Lookup, b: Maybe<&2, Lookup>) -> Char:
  match jis212 b:
    case True{} Some{table}:
      Bool.pick(Char, U32.is_lt(p, (1 << CS.jis0212.depth() : U32)),
        lookup.find(CS.jis0212.depth(), table, p), repl())
    case True{} None{}:
      repl()
    case False{} _:
      lookup.find(CS.jis0208.depth(), a, p)

def euc_jp_decode.pair(kana: Bool, valid: Bool, +lead: U32, +b: U32,
  jis212: Bool, a: Lookup, alt: Maybe<&2, Lookup>) -> Char:
  match kana valid:
    case True{} _:
      katakana(b, 161)
    case False{} True{}:
      euc_jp_decode.index(jis212, ((lead - 161) * 94 + b - 161 : U32), a, alt)
    case False{} False{}:
      repl()

type EucState is Data:
  EucState{lead: U32, jis212: Bool, out: String, alt: Maybe<&2, Lookup>}

def euc_jp_decode.pending(
  switch: Bool, +b: U32, c: Char, out: String, +lead: U32,
  jis212: Bool, a: Lookup, +alt: Maybe<&2, Lookup>
) -> EucState:
  match switch:
    case True{}:
      EucState{b, True{}, out, Some{jis0212.cached(alt)}}
    case False{}:
      ch = euc_jp_decode.pair(U32.is_eq(lead, 142) && between(b, 161, 223),
        between(lead, 161, 254) && between(b, 161, 254), lead, b, jis212, a, alt)
      +acc : String = SCon{ch, out}
      EucState{0, False{}, Bool.pick(String, U32.is_lt(b, 128), SCon{c, acc}, acc), alt}

def euc_jp_decode.go(bytes: String, state: EucState, +a: Lookup)
  -> String & Maybe<&2, Lookup>:
  match bytes state:
    case SNil{} EucState{lead, _, +out, alt}:
      (String.reverse(Bool.pick(String, U32.is_zero(lead), out, SCon{repl(), out})), alt)
    case SCon{+c, rest} EucState{0, _, +out, alt}:
      +b = u(c)
      +start = between(b, 142, 143) || between(b, 161, 254)
      ch = Bool.pick(Char, U32.is_lt(b, 128), c, repl())
      euc_jp_decode.go(rest, EucState{Bool.pick(U32, start, b, 0), False{},
        Bool.pick(String, start, out, SCon{ch, out}), alt}, a)
    case SCon{+c, rest} EucState{+lead, jis212, out, alt}:
      +b = u(c)
      euc_jp_decode.go(rest, euc_jp_decode.pending(U32.is_eq(lead, 143) && between(b, 161, 254),
        b, c, out, lead, jis212, a, alt), a)

type IsoMode is Data:
  Ascii{}
  Roman{}
  Katakana{}
  Jis0208{}

type IsoStep is Data:
  IsoStep{mode: IsoMode, shifted: Bool, rest: String, out: String}

def iso2022jp_decode.mode(bytes: String) -> Maybe<&2, IsoMode> & String:
  match bytes:
    case SCon{'(', SCon{'B', rest}}:
      (Some{Ascii{}}, rest)
    case SCon{'(', SCon{'J', rest}}:
      (Some{Roman{}}, rest)
    case SCon{'(', SCon{'I', rest}}:
      (Some{Katakana{}}, rest)
    case SCon{'$', SCon{'@', rest}}:
      (Some{Jis0208{}}, rest)
    case SCon{'$', SCon{'B', rest}}:
      (Some{Jis0208{}}, rest)
    case _:
      (None{}, bytes)

def iso2022jp_decode.escape(
  change: Maybe<&2, IsoMode> & String, mode: IsoMode, shifted: Bool, +out: String
) -> IsoStep:
  match change:
    case (Some{new}, rest):
      IsoStep{new, True{}, rest, Bool.pick(String, shifted, SCon{repl(), out}, out)}
    case (None{}, rest):
      IsoStep{mode, False{}, rest, SCon{repl(), out}}

def iso2022jp_decode.jis(valid: Bool, p: U32, table: Lookup) -> Char:
  match valid:
    case True{}:
      lookup.find(CS.jis0208.depth(), table, p)
    case False{}:
      repl()

def iso2022jp_decode.pair(rest: String, a: U32, table: Lookup) -> Char & String:
  match rest:
    case SNil{}:
      (repl(), "")
    case SCon{'\u{1b}', tail}:
      (repl(), SCon{'\u{1b}', tail})
    case SCon{b, tail}:
      +n = u(b)
      (iso2022jp_decode.jis(between(n, 33, 126), ((a - 33) * 94 + n - 33 : U32),
        table), tail)

def iso2022jp_decode.ascii(+b: U32) -> Char:
  Bool.pick(Char, U32.is_lt(b, 128) && Bool.not(between(b, 14, 15)), chr(b), repl())

def iso2022jp_decode.lead(valid: Bool, b: U32, rest: String, table: Lookup)
  -> Char & String:
  match valid:
    case True{}:
      iso2022jp_decode.pair(rest, b, table)
    case False{}:
      (repl(), rest)

def iso2022jp_decode.read(mode: IsoMode, +b: U32, rest: String, table: Lookup)
  -> Char & String:
  match mode:
    case Ascii{}:
      (iso2022jp_decode.ascii(b), rest)
    case Roman{}:
      (Bool.pick(Char, U32.is_eq(b, 92), '¥',
        Bool.pick(Char, U32.is_eq(b, 126), '‾', iso2022jp_decode.ascii(b))), rest)
    case Katakana{}:
      (Bool.pick(Char, between(b, 33, 95), katakana(b, 33), repl()), rest)
    case Jis0208{}:
      iso2022jp_decode.lead(between(b, 33, 126), b, rest, table)

def iso2022jp_decode.emit(mode: IsoMode, result: Char & String, out: String) -> IsoStep:
  (ch, rest) = result
  IsoStep{mode, False{}, rest, SCon{ch, out}}

# Each step consumes at least one byte. Lookahead can consume the rest of
# a valid escape or pair, so the initial byte length bounds all steps.
def iso2022jp_decode.go(left: Nat, step: IsoStep, +table: Lookup) -> String:
  match left step:
    case 0n IsoStep{_, _, _, out}:
      String.reverse(out)
    case 1n+_ IsoStep{_, _, SNil{}, out}:
      String.reverse(out)
    case 1n+n IsoStep{mode, shifted, SCon{'\u{1b}', rest}, out}:
      iso2022jp_decode.go(n, iso2022jp_decode.escape(
        iso2022jp_decode.mode(rest), mode, shifted, out), table)
    case 1n+n IsoStep{+mode, _, SCon{c, rest}, out}:
      iso2022jp_decode.go(n, iso2022jp_decode.emit(
        mode, iso2022jp_decode.read(mode, u(c), rest, table), out), table)

def iso2022jp_decode(+bytes: String, table: Lookup) -> String:
  iso2022jp_decode.go(String.length(bytes), IsoStep{Ascii{}, False{}, bytes, ""}, table)

# Text labelled with the WHATWG replacement encoding reads as one U+FFFD.
def replacement_decode(bytes: String) -> String:
  match bytes:
    case SNil{}:
      ""
    case SCon{_, _}:
      SCon{repl(), SNil{}}

# Encoding labels trim ASCII whitespace (not vertical tab or Unicode spaces).
def charset_decode.trim_start(s: String) -> String:
  match s:
    case SCon{' ', t}:
      charset_decode.trim_start(t)
    case SCon{'\t', t}:
      charset_decode.trim_start(t)
    case SCon{'\n', t}:
      charset_decode.trim_start(t)
    case SCon{'\u{c}', t}:
      charset_decode.trim_start(t)
    case SCon{'\r', t}:
      charset_decode.trim_start(t)
    case _:
      s

def charset_decode.lower(s: String, out: String) -> String:
  match s:
    case SNil{}:
      String.reverse(out)
    case SCon{c, t}:
      charset_decode.lower(t, SCon{Char.to_lower(c), out})

# Look up the trimmed, lower-case charset label in the WHATWG table.
def charset_of(labels: List<&2, CS.Label>, +name: String) -> Maybe<&2, CS.Label>:
  match labels:
    case Nil{}:
      None{}
    case +entry <> t:
      CS.Label{label, _, _} = entry
      Bool.pick(Maybe<&2, CS.Label>, String.eq(label, name), Some{entry}, charset_of(t, name))

def charset_label(cs: String) -> Maybe<&2, CS.Label>:
  name = charset_decode.lower(String.reverse(charset_decode.trim_start(
    String.reverse(charset_decode.trim_start(cs)))), "")
  charset_of(CS.labels(), name)

def charset_named.of(label: Maybe<&2, CS.Label>) -> CS.Charset:
  match label:
    case Some{CS.Label{_, _, cs}}:
      cs
    case None{}:
      CS.Unknown{}

# Resolve a label to its WHATWG charset, or Unknown for an unrecognized label.
def charset_named(cs: String) -> CS.Charset:
  charset_named.of(charset_label(cs))

def charset_replaced.of(cs: CS.Charset) -> Bool:
  match cs:
    case CS.Replacement{}:
      True{}
    case CS.Utf16Be{}:
      True{}
    case CS.Utf16Le{}:
      True{}
    case _:
      False{}

# The ASCII-preserving secret scan cannot interpret these encoded words.
def charset_replaced(cs: String) -> Bool:
  charset_replaced.of(charset_named(cs))

type Decoding is Data:
  Exact{}
  Lossy{}
  Unsupported{}

type TextDecoding is Data:
  TextDecoding{charset: String, status: Decoding}

type Decoded is Data:
  Decoded{text: String, decoding: TextDecoding}

def decoding_inexact(status: Decoding) -> Bool:
  match status:
    case Exact{}:
      False{}
    case _:
      True{}

def decoding_name(status: Decoding) -> String:
  match status:
    case Exact{}:
      "exact"
    case Lossy{}:
      "lossy"
    case Unsupported{}:
      "unsupported"

type CachedDecode is Data:
  CachedDecode{text: String, status: Decoding, tables: JisTables}

def charset_read.has_replacement(text: String) -> Bool:
  match text:
    case SNil{}:
      False{}
    case SCon{'\u{fffd}', _}:
      True{}
    case SCon{_, t}:
      charset_read.has_replacement(t)

def charset_read.result(text: String, lossy: Bool, tables: JisTables) -> CachedDecode:
  CachedDecode{text, Bool.pick(Decoding, lossy, Lossy{}, Exact{}), tables}

def charset_read.text(track: Bool, +text: String, tables: JisTables) -> CachedDecode:
  match track:
    case True{}:
      charset_read.result(text, charset_read.has_replacement(text), tables)
    case False{}:
      CachedDecode{text, Exact{}, tables}

def charset_read.utf8_loss(replacement_present: Bool, bytes: String) -> Bool:
  match replacement_present:
    case True{}:
      Maybe.is_none(&2, Bool, utf8_scan(bytes))
    case False{}:
      False{}

def charset_read.utf8(track: Bool, strict: Bool, +bytes: String, tables: JisTables) -> CachedDecode:
  match track:
    case True{}:
      +text = utf8_decode.as(bytes, strict)
      charset_read.result(text, charset_read.utf8_loss(charset_read.has_replacement(text), bytes),
        tables)
    case False{}:
      CachedDecode{utf8_decode.as(bytes, strict), Exact{}, tables}

def charset_read.utf16(result: String & Bool, tables: JisTables) -> CachedDecode:
  (text, lossy) = result
  charset_read.result(text, lossy, tables)

def charset_read.euc(result: String & Maybe<&2, Lookup>, table: Lookup, track: Bool)
  -> CachedDecode:
  (text, alt) = result
  charset_read.text(track, text, JisTables{Some{table}, alt})

type CharsetInput is Data:
  CharsetInput{encoding: CS.Charset, bytes: String}
  Utf8Bom{bytes: String}

# For UTF-16 labels, a WHATWG BOM takes priority over the labelled encoding.
def charset_input.bom(bytes: String, fallback: CS.Charset) -> CharsetInput:
  match bytes:
    case SCon{'\u{ef}', SCon{'\u{bb}', SCon{'\u{bf}', rest}}}:
      Utf8Bom{rest}
    case SCon{'\u{fe}', SCon{'\u{ff}', rest}}:
      CharsetInput{CS.Utf16Be{}, rest}
    case SCon{'\u{ff}', SCon{'\u{fe}', rest}}:
      CharsetInput{CS.Utf16Le{}, rest}
    case _:
      CharsetInput{fallback, bytes}

def charset_input(cs: CS.Charset, bytes: String) -> CharsetInput:
  match cs:
    case CS.Utf16Be{}:
      charset_input.bom(bytes, CS.Utf16Be{})
    case CS.Utf16Le{}:
      charset_input.bom(bytes, CS.Utf16Le{})
    case _:
      CharsetInput{cs, bytes}

# The plain text entry point skips the status-only scan of the decoded text.
def charset_read.input(input: CharsetInput, track: Bool, tables: JisTables) -> CachedDecode:
  match input tables:
    case CharsetInput{CS.Unknown{}, bytes} _:
      CachedDecode{utf8_decode(bytes), Unsupported{}, tables}
    case CharsetInput{CS.MultiByte{}, bytes} _:
      CachedDecode{multi_byte_decode.go(bytes, ""), Unsupported{}, tables}
    case CharsetInput{CS.Replacement{}, bytes} _:
      CachedDecode{replacement_decode(bytes), Unsupported{}, tables}
    case CharsetInput{CS.Utf8{}, bytes} _:
      charset_read.utf8(track, False{}, bytes, tables)
    case Utf8Bom{bytes} _:
      charset_read.utf8(track, True{}, bytes, tables)
    case CharsetInput{CS.SingleByte{i}, bytes} _:
      charset_read.text(track, single_byte_decode(i, bytes), tables)
    case CharsetInput{CS.Utf16Be{}, bytes} _:
      charset_read.utf16(utf16_decode.go(bytes, True{}, 0, "", False{}), tables)
    case CharsetInput{CS.Utf16Le{}, bytes} _:
      charset_read.utf16(utf16_decode.go(bytes, False{}, 0, "", False{}), tables)
    case CharsetInput{CS.Iso2022Jp{}, bytes} JisTables{standard, alt}:
      +table = jis0208.cached(standard)
      charset_read.text(track, iso2022jp_decode(bytes, table), JisTables{Some{table}, alt})
    case CharsetInput{CS.ShiftJis{}, bytes} JisTables{standard, alt}:
      +table = jis0208.cached(standard)
      charset_read.text(track, shift_jis_decode.go(bytes, table, 0, ""),
        JisTables{Some{table}, alt})
    case CharsetInput{CS.EucJp{}, bytes} JisTables{standard, alt}:
      +table = jis0208.cached(standard)
      charset_read.euc(euc_jp_decode.go(bytes, EucState{0, False{}, "", alt}, table),
        table, track)
    case CharsetInput{CS.UserDefined{}, bytes} _:
      CachedDecode{user_defined_decode.go(bytes, ""), Exact{}, tables}

def charset_read.run(cs: String, bytes: String, track: Bool, tables: JisTables) -> CachedDecode:
  charset_read.input(charset_input(charset_named(cs), bytes), track, tables)

def charset_read.finish(decoded: CachedDecode, name: String) -> Decoded:
  CachedDecode{text, status, _} = decoded
  Decoded{text, TextDecoding{name, status}}

def charset_read.name(label: Maybe<&2, CS.Label>, raw: String) -> String:
  match label:
    case Some{CS.Label{_, name, _}}:
      name
    case None{}:
      raw

def charset_read(+cs: String, bytes: String) -> Decoded:
  +label = charset_label(cs)
  input = charset_input(charset_named.of(label), bytes)
  charset_read.finish(charset_read.input(input, True{}, jis_tables()), charset_read.name(label, cs))

def utf8_prefix.valid(+b: U32, st: Utf8State) -> Bool:
  Utf8State{cp, +need, min, _} = st
  Bool.pick(Bool, U32.is_zero(need), U32.is_lt(utf8_decode.need(b), 4),
    utf8_decode.cont_ok(True{}, b, cp, need, min))

def utf8_prefix.finish(st: Utf8State, invalid: Bool, name: String) -> Decoded:
  Utf8State{_, need, _, out} = st
  status = Bool.pick(Decoding, invalid || Bool.not(U32.is_zero(need)), Lossy{}, Exact{})
  Decoded{String.reverse(out), TextDecoding{name, status}}

# The decoder accumulator contains only finished characters. Stop before
# feeding an invalid byte and discard any open sequence at the end.
def utf8_prefix.go(s: String, +st: Utf8State, valid: Bool, name: String) -> Decoded:
  match s valid:
    case _ False{}:
      utf8_prefix.finish(st, True{}, name)
    case SNil{} True{}:
      utf8_prefix.finish(st, False{}, name)
    case SCon{c, t} True{}:
      +b = u(c)
      +ok = utf8_prefix.valid(b, st)
      utf8_prefix.go(t, Bool.pick(Utf8State, ok, utf8_decode.step.mode(st, b, True{}), st), ok, name)

def utf8_prefix(bytes: String, name: String) -> Decoded:
  utf8_prefix.go(bytes, Utf8State{0, 0, 0, ""}, True{}, name)

def charset_prefix.legacy(d: Decoded) -> Decoded:
  match d:
    case Decoded{text, TextDecoding{name, Lossy{}}}:
      prefix = Maybe.default(&2, String, List.get(&2, String, String.split(text, '\u{FFFD}'), 0n), "")
      Decoded{prefix, TextDecoding{name, Lossy{}}}
    case _:
      d

def charset_prefix.input(input: CharsetInput, name: String) -> Decoded:
  match input:
    case CharsetInput{CS.Utf8{}, bytes}:
      utf8_prefix(bytes, name)
    case Utf8Bom{bytes}:
      utf8_prefix(bytes, name)
    case _:
      charset_prefix.legacy(charset_read.finish(charset_read.input(input, True{}, jis_tables()), name))

def charset_prefix(+cs: String, bytes: String) -> Decoded:
  +label = charset_label(cs)
  input = charset_input(charset_named.of(label), bytes)
  charset_prefix.input(input, charset_read.name(label, cs))

def charset_decode.finish(decoded: CachedDecode) -> String & JisTables:
  CachedDecode{text, _, tables} = decoded
  (text, tables)

def charset_decode.cached(cs: String, bytes: String, tables: JisTables) -> String & JisTables:
  charset_decode.finish(charset_read.run(cs, bytes, False{}, tables))

# Bytes in a named charset to text. Unknown labels fall back to UTF-8.
def charset_decode(cs: String, bytes: String) -> String:
  Pair.fst(String, JisTables, charset_decode.cached(cs, bytes, jis_tables()))

def ascii_preserving_decode.as(cs: CS.Charset, bytes: String) -> String:
  match cs:
    case CS.SingleByte{CS.Windows1252{}}:
      single_byte_decode(CS.Windows1252{}, bytes)
    case _:
      utf8_decode(bytes)

# Bytes under the label `cs` read so that every ASCII byte stays that
# character, whatever the label says: in Windows-1252 when the label names
# it, otherwise as UTF-8. Text that decides how a message is parsed or what
# the secret scan finds is read so: a wrong or legacy label cannot turn its
# ASCII into other characters, and how mail is displayed never changes it.
def ascii_preserving_decode(cs: String, bytes: String) -> String:
  ascii_preserving_decode.as(charset_named(cs), bytes)

# Base64
# ------

# The digit for six bits n. `imap` selects the IMAP mailbox alphabet, which
# has ',' for '/'.
def b64_encode.digit(+n: U32, imap: Bool) -> Char:
  chr(Bool.pick(U32, U32.is_lt(n, 26), (n + 65 : U32),
    Bool.pick(U32, U32.is_lt(n, 52), (n + 71 : U32),
      Bool.pick(U32, U32.is_lt(n, 62), (n - 4 : U32),
        Bool.pick(U32, U32.is_eq(n, 62), 43, Bool.pick(U32, imap, 44, 47))))))

# Bytes a, b and c as four digits, in front of `rest`.
def b64_encode.group(
  a: U32, b: U32, c: U32, +imap: Bool, rest: String
) -> String:
  +n = ((a << 16n) .|. (b << 8n) .|. c : U32)
  SCon{b64_encode.digit((n >> 18n : U32), imap),
    SCon{b64_encode.digit(((n >> 12n) .&. 63 : U32), imap),
      SCon{b64_encode.digit(((n >> 6n) .&. 63 : U32), imap),
        SCon{b64_encode.digit((n .&. 63 : U32), imap), rest}}}}

# The first `keep` digits of a short final group, padded with '=' to four
# unless `imap`.
def b64_encode.pad(s: String, +keep: U32, imap: Bool) -> String:
  String.take(s, U32.to_nat(keep))
    ++ Bool.pick(String, imap, "",
      String.repeat("=", U32.to_nat((4 - keep : U32))))

# Digits of one group, reversed onto `acc`, so a long body stays a loop.
def b64_encode.push(a: U32, b: U32, c: U32, +imap: Bool, acc: String) -> String:
  +n = ((a << 16n) .|. (b << 8n) .|. c : U32)
  SCon{b64_encode.digit((n .&. 63 : U32), imap),
    SCon{b64_encode.digit(((n >> 6n) .&. 63 : U32), imap),
      SCon{b64_encode.digit(((n >> 12n) .&. 63 : U32), imap),
        SCon{b64_encode.digit((n >> 18n : U32), imap), acc}}}}

def b64_encode.rev_onto(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      acc
    case SCon{h, t}:
      b64_encode.rev_onto(t, SCon{h, acc})

def b64_encode.end(a: U32, b: U32, c: U32, keep: U32, +imap: Bool, acc: String) -> String:
  +part = b64_encode.pad(b64_encode.group(a, b, c, imap, ""), keep, imap)
  String.reverse(b64_encode.rev_onto(part, acc))

def b64_encode.go(bytes: String, +imap: Bool, acc: String) -> String:
  match bytes:
    case SNil{}:
      String.reverse(acc)
    case SCon{a, SNil{}}:
      b64_encode.end(u(a), 0, 0, 2, imap, acc)
    case SCon{a, SCon{b, SNil{}}}:
      b64_encode.end(u(a), u(b), 0, 3, imap, acc)
    case SCon{a, SCon{b, SCon{c, rest}}}:
      b64_encode.go(rest, imap, b64_encode.push(u(a), u(b), u(c), imap, acc))

# Base64 of a byte string. `imap` selects the IMAP mailbox alphabet
# (',' for '/') without padding. The walk is a loop: a full-size image is
# past what a cons-recursive encode can hold on the stack.
def b64_encode(bytes: String, +imap: Bool) -> String:
  b64_encode.go(bytes, imap, "")

# Decoder state: the bits not yet output, how many there are, and the bytes
# so far, reversed.
type B64State is Data:
  B64State{acc: U32, bits: U32, out: String}

# The six bits digit c stands for, in either alphabet; 64 marks a char
# that is not a digit.
def b64_decode.value(c: Char) -> U32:
  +n = u(c)
  Bool.pick(U32, between(n, 65, 90), (n - 65 : U32),
    Bool.pick(U32, between(n, 97, 122), (n - 71 : U32),
      Bool.pick(U32, between(n, 48, 57), (n + 4 : U32),
        Bool.pick(U32, U32.is_eq(n, 43), 62,
          Bool.pick(U32, U32.is_eq(n, 47) || U32.is_eq(n, 44), 63, 64)))))

# Outputs the byte above the low `left` bits of acc, and keeps those bits.
def b64_decode.byte(+acc: U32, +left: U32, out: String) -> B64State:
  +shift = U32.to_nat(left)
  B64State{(acc .&. ((1 << shift) - 1) : U32), left,
    SCon{chr(((acc >> shift) .&. 255 : U32)), out}}

# Outputs a byte once eight bits have gathered.
def b64_decode.emit(
  full: Bool, acc: U32, bits: U32, out: String
) -> B64State:
  match full:
    case True{}:
      b64_decode.byte(acc, (bits - 8 : U32), out)
    case False{}:
      B64State{acc, bits, out}

def b64_decode.push(v: U32, st: B64State) -> B64State:
  B64State{acc, bits, out} = st
  +more = (bits + 6 : U32)
  b64_decode.emit(U32.is_ge(more, 8), ((acc << 6n) .|. v : U32), more, out)

# Takes in the six bits v, or skips a char that is not a digit.
def b64_decode.step(digit: Bool, v: U32, st: B64State) -> B64State:
  match digit:
    case True{}:
      b64_decode.push(v, st)
    case False{}:
      st

def b64_decode.go(s: String, st: B64State) -> B64State:
  match s:
    case SNil{}:
      st
    case SCon{c, t}:
      +v = b64_decode.value(c)
      b64_decode.go(t, b64_decode.step(U32.is_lt(v, 64), v, st))

def b64_decode.fin(st: B64State) -> String:
  B64State{_, _, out} = st
  String.reverse(out)

# Base64 (either alphabet) to bytes; whitespace, padding and junk are skipped.
def b64_decode(s: String) -> String:
  b64_decode.fin(b64_decode.go(s, B64State{0, 0, ""}))

# Breaks a line of ASCII into CRLF-terminated lines of at most 76 chars,
# starting at column `col`.
def wrap76(s: String, +col: U32) -> String:
  match s:
    case SNil{}:
      Bool.pick(String, U32.is_zero(col), "", "\r\n")
    case SCon{c, t}:
      +full = U32.is_eq(col, 76)
      Bool.pick(String, full, "\r\n", "")
        ++ SCon{c, wrap76(t, Bool.pick(U32, full, 1, (col + 1 : U32)))}

# Hex digits
# ----------

# The value of hex digit c, either case; 16 marks a char that is not one.
def hex_val(c: Char) -> U32:
  +n = u(c)
  Bool.pick(U32, between(n, 48, 57), (n - 48 : U32),
    Bool.pick(U32, between(n, 65, 70), (n - 55 : U32),
      Bool.pick(U32, between(n, 97, 102), (n - 87 : U32), 16)))

# The upper-case hex digit for n in 0..15.
def hex_up(+n: U32) -> Char:
  chr(Bool.pick(U32, U32.is_lt(n, 10), (n + 48 : U32), (n + 55 : U32)))

# The lower-case hex digit for n in 0..15.
def hex_low(+n: U32) -> Char:
  chr(Bool.pick(U32, U32.is_lt(n, 10), (n + 48 : U32), (n + 87 : U32)))

# The low k hex digits of n, lower case, in front of `rest`.
def hex8.go(k: Nat, +n: U32, rest: String) -> String:
  match k:
    case 0n:
      rest
    case 1n+p:
      hex8.go(p, (n >> 4n : U32), SCon{hex_low((n .&. 15 : U32)), rest})

# n as eight lower-case hex digits.
def hex8(n: U32) -> String:
  hex8.go(8n, n, "")

# Quoted-printable
# ----------------

# The byte an "=XX" escape stands for, onto the reversed output `acc`; when
# the digits are not hex (`ok` is false), the escape text "=ab" is kept as
# it is.
def qp_decode.pair(
  ok: Bool, h: U32, l: U32, acc: String, a: Char, b: Char
) -> String:
  match ok:
    case True{}:
      SCon{chr((h * 16 + l : U32)), acc}
    case False{}:
      SCon{b, SCon{a, SCon{'=', acc}}}

def qp_unpad.trim(s: String) -> String:
  match s:
    case SCon{' ', t}:
      qp_unpad.trim(t)
    case SCon{'\t', t}:
      qp_unpad.trim(t)
    case _:
      s

def qp_unpad.go(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      String.reverse(qp_unpad.trim(acc))
    case SCon{'\r', SCon{'\n', t}}:
      qp_unpad.go(t, SCon{'\n', SCon{'\r', qp_unpad.trim(acc)}})
    case SCon{'\n', t}:
      qp_unpad.go(t, SCon{'\n', qp_unpad.trim(acc)})
    case SCon{c, t}:
      qp_unpad.go(t, SCon{c, acc})

# RFC 2045 transport padding is removed before interpreting body escapes.
def qp_unpad(s: String) -> String:
  qp_unpad.go(s, "")

# The output is built reversed, so a long body stays a loop.
def qp_decode.go(s: String, +q: Bool, +acc: String) -> String:
  match s:
    case SNil{}:
      String.reverse(acc)
    case SCon{'=', SNil{}}:
      String.reverse(Bool.pick(String, q, SCon{'=', acc}, acc))
    case SCon{'=', SCon{'\r', SCon{'\n', t}}}:
      qp_decode.go(t, q, acc)
    case SCon{'=', SCon{'\n', t}}:
      qp_decode.go(t, q, acc)
    case SCon{'=', SCon{+a, SCon{+b, t}}}:
      +high = hex_val(a)
      +low = hex_val(b)
      qp_decode.go(t, q,
        qp_decode.pair(U32.is_lt(high, 16) && U32.is_lt(low, 16), high, low, acc, a, b))
    case SCon{'_', t}:
      qp_decode.go(t, q, SCon{Bool.pick(Char, q, ' ', '_'), acc})
    case SCon{c, t}:
      qp_decode.go(t, q, SCon{c, acc})

# Quoted-printable to bytes. With `q` (RFC 2047 "Q" encoding) '_' is a space.
def qp_decode(s: String, q: Bool) -> String:
  match q:
    case True{}:
      qp_decode.go(s, True{}, "")
    case False{}:
      qp_decode.go(qp_unpad(s), False{}, "")

# The "=XX" escape of byte n.
def qp_encode.escape(+n: U32) -> String:
  SCon{'=',
    SCon{hex_up((n >> 4n : U32)), SCon{hex_up((n .&. 15 : U32)), SNil{}}}}

# Whether byte n must be escaped in quoted-printable body text.
def qp_encode.needs(+n: U32) -> Bool:
  U32.is_gt(n, 126) || U32.is_eq(n, 61) || (U32.is_lt(n, 32) && U32.is_ne(n, 9))

def qp_encode.token.if(escape: Bool, c: Char) -> String:
  match escape:
    case True{}:
      qp_encode.escape(u(c))
    case False{}:
      SCon{c, SNil{}}

# One output token for a byte: the byte itself or its "=XX" escape.
def qp_encode.token(+c: Char) -> String:
  qp_encode.token.if(qp_encode.needs(u(c)), c)

# The soft break to put before `w` more chars at column `col`, if any.
def qp_encode.soft_break(col: U32, w: U32) -> String:
  Bool.pick(String, U32.is_gt((col + w : U32), 75), "=\r\n", "")

# The column after putting `w` chars at column `col`.
def qp_encode.col(+col: U32, +w: U32) -> U32:
  Bool.pick(U32, U32.is_gt((col + w : U32), 75), w, (col + w : U32))

# Bytes to quoted-printable, keeping CRLF line breaks, escaping a space or
# tab before a break, and inserting soft breaks so no line passes 76 chars.
def qp_encode(bytes: String, +col: U32) -> String:
  match bytes:
    case SNil{}:
      ""
    case SCon{'\r', SCon{'\n', t}}:
      "\r\n" ++ qp_encode(t, 0)
    case SCon{' ', SCon{'\r', SCon{'\n', t}}}:
      qp_encode.soft_break(col, 3) ++ "=20\r\n" ++ qp_encode(t, 0)
    case SCon{'\t', SCon{'\r', SCon{'\n', t}}}:
      qp_encode.soft_break(col, 3) ++ "=09\r\n" ++ qp_encode(t, 0)
    case SCon{' ', SNil{}}:
      qp_encode.soft_break(col, 3) ++ "=20"
    case SCon{'\t', SNil{}}:
      qp_encode.soft_break(col, 3) ++ "=09"
    case SCon{c, t}:
      +token = qp_encode.token(c)
      +width = U32.from_nat(String.length(token))
      qp_encode.soft_break(col, width) ++ token
        ++ qp_encode(t, qp_encode.col(col, width))

# Plain text
# ----------

# Whether byte n is printable ASCII or a tab.
def is_plain.char(+n: U32) -> Bool:
  between(n, 32, 126) || U32.is_eq(n, 9)

# Whether s is plain, given that every char before it is (`ok`). The scan
# stops at the first char that is not.
def is_plain.go(s: String, ok: Bool) -> Bool:
  match s ok:
    case _ False{}:
      False{}
    case SNil{} True{}:
      True{}
    case SCon{c, t} True{}:
      is_plain.go(t, is_plain.char(u(c)))

# Whether every char is printable ASCII or a tab (no CR, LF or 8-bit).
def is_plain(s: String) -> Bool:
  is_plain.go(s, True{})

# Text
# ----

# Whether `s` is one of `xs`, compared exactly.
def is_in.go(+s: String, xs: List<&2, String>, found: Bool) -> Bool:
  match xs found:
    case _ True{}:
      True{}
    case Nil{} False{}:
      False{}
    case x <> t False{}:
      is_in.go(s, t, String.eq(x, s))

def is_in(s: String, xs: List<&2, String>) -> Bool:
  is_in.go(s, xs, False{})

def index_of.go(+s: String, xs: List<&2, String>, +i: U32, found: Bool) -> U32:
  match xs found:
    case _ True{}:
      i
    case Nil{} False{}:
      i
    case x <> t False{}:
      +hit = String.eq(x, s)
      index_of.go(s, t, Bool.pick(U32, hit, i, (i + 1 : U32)), hit)

# The position of the first of `xs` equal to `s`, or the length of `xs` when
# none is. Where a string selects among several costly branches, match on
# this number instead of on string literals: Bend 2.0.35 compiles each
# string-literal case to a per-character decision tree that repeats the
# fallback case at every character, which multiplies C emission time and code
# size. A caller's list and its numbered cases stay in the same order.
def index_of(s: String, xs: List<&2, String>) -> U32:
  index_of.go(s, xs, 0, False{})

# Whether every char is an ASCII digit; true for "".
def all_digits(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{c, t}:
      Char.is_digit(c) && all_digits(t)

# s with '"' and '\' backslash-escaped.
def quoted.escape(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'"', t}:
      "\\\"" ++ quoted.escape(t)
    case SCon{'\\', t}:
      "\\\\" ++ quoted.escape(t)
    case SCon{c, t}:
      SCon{c, quoted.escape(t)}

# A quoted string (IMAP and RFC 5322 alike), with '"' and '\' escaped.
def quoted(s: String) -> String:
  "\"" ++ quoted.escape(s) ++ "\""

# Dates
# -----

# The English abbreviation of month m, "Jan" to "Dec"; "" outside 1..12.
def month_name(m: U32) -> String:
  match m:
    case 1:
      "Jan"
    case 2:
      "Feb"
    case 3:
      "Mar"
    case 4:
      "Apr"
    case 5:
      "May"
    case 6:
      "Jun"
    case 7:
      "Jul"
    case 8:
      "Aug"
    case 9:
      "Sep"
    case 10:
      "Oct"
    case 11:
      "Nov"
    case 12:
      "Dec"
    case _:
      ""

# Days since 1970-01-01 to (year, month, day) (civil-from-days, H. Hinnant),
# shifted by 719468 days so all arithmetic stays unsigned.
def civil(days: U32) -> U32 & (U32 & U32):
  +z = (days + 719468 : U32)
  +era = (z / 146097 : U32)
  +doe = (z - era * 146097 : U32)
  +yoe = ((doe - doe / 1460 + doe / 36524 - doe / 146096) / 365 : U32)
  +doy = (doe - (365 * yoe + yoe / 4 - yoe / 100) : U32)
  +mp = ((5 * doy + 2) / 153 : U32)
  d = (doy - (153 * mp + 2) / 5 + 1 : U32)
  +m = Bool.pick(U32, U32.is_lt(mp, 10), (mp + 3 : U32), (mp - 9 : U32))
  y = (yoe + era * 400 + Bool.to_u32(U32.is_le(m, 2)) : U32)
  (y, (m, d))

# Days from 1970-01-01 to a civil date (days-from-civil, H. Hinnant), the
# inverse of civil. The year starts in March, so leap days come last, and
# every step stays unsigned for dates from 1970 on.
def days_from_civil(y: U32, +m: U32, d: U32) -> U32:
  +early = U32.is_le(m, 2)
  +yy = (y - Bool.to_u32(early) : U32)
  +era = (yy / 400 : U32)
  +yoe = (yy - era * 400 : U32)
  mp = Bool.pick(U32, early, (m + 9 : U32), (m - 3 : U32))
  doy = ((153 * mp + 2) / 5 + d - 1 : U32)
  doe = (yoe * 365 + yoe / 4 - yoe / 100 + doy : U32)
  (era * 146097 + doe - 719468 : U32)
