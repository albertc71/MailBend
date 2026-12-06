# Folded history for the clean projection and clean reply quotes.
# Line numbers are wire lines from String.lines, starting at 1, so a
# format=flowed join never renumbers them. Dropped line text stays on the
# mark; a range names that wire line and its UTF-8 size. Reconstruction
# puts kept lines and those named lines back in order.

import Base
import ./codec.bend as C

type Mark is Data:
  Keep{}
  Drop{kind: String}

type Marked is Data:
  Marked{text: String, mark: Mark}

type Range is Data:
  Range{kind: String, first: U32, last: U32, bytes: U32}

type Span is Data:
  Span{depth: U32, text: String, wires: List<&2, String>}

type Open is Data:
  Closed{}
  Opened{depth: U32, soft: Bool, text: String, wires: List<&2, String>}

type Packed is Data:
  Packed{kept: List<&2, String>, ranges: List<&2, Range>}

type Fact is Data:
  Fact{kind: String, first: U32, last: U32, bytes: U32}

type Info is Data:
  Info{depth: U32, content: String, soft: Bool}

# Proof surface
# -------------

def lines_of(ms: List<&2, Marked>) -> List<&2, String>:
  match ms:
    case Nil{}:
      []
    case Marked{text, _} <> t:
      text <> lines_of(t)

def head_mark(marks: List<&2, Mark>) -> Mark:
  match marks:
    case Nil{}:
      Keep{}
    case m <> _:
      m

def tail_marks(marks: List<&2, Mark>) -> List<&2, Mark>:
  match marks:
    case Nil{}:
      []
    case _ <> t:
      t

def marked(mark: Mark, l: String) -> Marked:
  match mark:
    case Keep{}:
      Marked{l, Keep{}}
    case Drop{k}:
      Marked{l, Drop{k}}

def classify.go(lines: List<&2, String>, marks: List<&2, Mark>) -> List<&2, Marked>:
  match lines marks:
    case Nil{} _:
      []
    case l <> t Nil{}:
      Marked{l, Keep{}} <> classify.go(t, [])
    case l <> t m <> rest:
      marked(m, l) <> classify.go(t, rest)

def force_keep(ms: List<&2, Marked>) -> List<&2, Marked>:
  match ms:
    case Nil{}:
      []
    case Marked{text, _} <> t:
      Marked{text, Keep{}} <> force_keep(t)

def present.if(keep: Bool, ms: List<&2, Marked>) -> List<&2, Marked>:
  match keep:
    case True{}:
      ms
    case False{}:
      force_keep(ms)

def has_kept(ms: List<&2, Marked>) -> Bool:
  match ms:
    case Nil{}:
      False{}
    case Marked{text, Keep{}} <> t:
      Bool.or(Bool.not(String.is_empty(String.trim(text))), has_kept(t))
    case Marked{_, Drop{_}} <> t:
      has_kept(t)

def has_body(ms: List<&2, Marked>) -> Bool:
  has_kept(ms)

def pack.keep(text: String, p: Packed) -> Packed:
  Packed{kept, ranges} = p
  Packed{text <> kept, ranges}

def pack.drop(kind: String, +n: U32, bytes: U32, p: Packed) -> Packed:
  Packed{kept, ranges} = p
  Packed{kept, Range{kind, n, n, bytes} <> ranges}

def pack(ms: List<&2, Marked>, +n: U32) -> Packed:
  match ms:
    case Nil{}:
      Packed{[], []}
    case Marked{text, Keep{}} <> t:
      pack.keep(text, pack(t, (n + 1 : U32)))
    case Marked{text, Drop{k}} <> t:
      pack.drop(k, n, C.utf8_len(text), pack(t, (n + 1 : U32)))

def zip_back.go(ms: List<&2, Marked>, kept: List<&2, String>, ranges: List<&2, Range>)
  -> List<&2, String>:
  match ms kept ranges:
    case Nil{} Nil{} Nil{}:
      []
    case Marked{_, Keep{}} <> t h <> kt rs:
      h <> zip_back.go(t, kt, rs)
    case Marked{text, Drop{_}} <> t ks Range{_, _, _, _} <> rr:
      text <> zip_back.go(t, ks, rr)
    case _ _ _:
      []

def zip_back(ms: List<&2, Marked>, p: Packed) -> List<&2, String>:
  Packed{kept, ranges} = p
  zip_back.go(ms, kept, ranges)

def facts_of(rs: List<&2, Range>) -> List<&2, Fact>:
  match rs:
    case Nil{}:
      []
    case Range{k, a, b, n} <> t:
      Fact{k, a, b, n} <> facts_of(t)

def facts_of_packed(p: Packed) -> List<&2, Fact>:
  Packed{_, ranges} = p
  facts_of(ranges)

def range_facts(ms: List<&2, Marked>, n: U32) -> List<&2, Fact>:
  facts_of_packed(pack(ms, n))

def drop_facts(ms: List<&2, Marked>, +n: U32) -> List<&2, Fact>:
  match ms:
    case Nil{}:
      []
    case Marked{_, Keep{}} <> t:
      drop_facts(t, (n + 1 : U32))
    case Marked{text, Drop{k}} <> t:
      Fact{k, n, n, C.utf8_len(text)} <> drop_facts(t, (n + 1 : U32))

# Detection
# ---------

def is_space(+c: Char) -> Bool:
  Char.is_eq(c, ' ') || Char.is_eq(c, '\t') || Char.is_eq(c, '\r') || Char.is_eq(c, '\n')

def depth_and_rest.more(found: U32 & String) -> U32 & String:
  (d, rest) = found
  ((d + 1 : U32), rest)

def depth_and_rest(s: String) -> U32 & String:
  match s:
    case SCon{'>', t}:
      depth_and_rest.more(depth_and_rest(t))
    case _:
      (0, s)

def unstuff(s: String) -> String:
  match s:
    case SCon{' ', t}:
      t
    case _:
      s

def parse_flowed.from(found: U32 & String) -> Info:
  (d, rest) = found
  +content = unstuff(rest)
  Info{d, content, String.ends_with(content, " ")}

def parse_flowed(line: String) -> Info:
  parse_flowed.from(depth_and_rest(line))

def plain_depth.if(quoted: Bool) -> U32:
  match quoted:
    case True{}:
      1
    case False{}:
      0

def plain_depth(line: String) -> U32:
  plain_depth.if(String.starts_with(String.trim_start(line), ">"))

def parse_line.if(flowed: Bool, +line: String) -> Info:
  match flowed:
    case True{}:
      parse_flowed(line)
    case False{}:
      Info{plain_depth(line), String.trim(line), False{}}

def parse_line(line: String, flowed: Bool) -> Info:
  parse_line.if(flowed, line)

def parse_all(lines: List<&2, String>, +flowed: Bool) -> List<&2, Info>:
  match lines:
    case Nil{}:
      []
    case l <> t:
      parse_line(l, flowed) <> parse_all(t, flowed)

def attr_tail(+lower: String) -> Bool:
  String.ends_with(lower, "wrote:") || String.ends_with(lower, "a écrit :") ||
    String.ends_with(lower, "a écrit:") || String.ends_with(lower, "schrieb:") ||
    String.ends_with(lower, "escribió:") || String.ends_with(lower, "escreveu:") ||
    String.ends_with(lower, "ha scritto:") || String.ends_with(lower, "schreef:") ||
    String.ends_with(lower, "napisał:") || String.ends_with(lower, "napisała:") ||
    String.ends_with(lower, "skrev:") || String.ends_with(lower, "写道：") ||
    String.ends_with(lower, "写道:") || String.ends_with(lower, "書きました:")

def attr_head(+lower: String) -> Bool:
  String.starts_with(lower, "on ") || String.starts_with(lower, "le ") ||
    String.starts_with(lower, "am ") || String.starts_with(lower, "el ") ||
    String.starts_with(lower, "em ") || String.starts_with(lower, "il ") ||
    String.starts_with(lower, "op ")

def forward_line(+lower: String) -> Bool:
  String.contains(lower, "original message") || String.contains(lower, "forwarded message") ||
    String.starts_with(lower, "begin forwarded")

def signoff(+lower: String) -> Bool:
  C.is_in(lower, ["regards", "best", "thanks", "thank you", "cheers", "sincerely",
    "cordialement", "saludos", "best regards", "kind regards"]) ||
    String.starts_with(lower, "sent from my") || String.starts_with(lower, "get outlook") ||
    String.contains(lower, "mit freundlichen")

def disclaimer(+lower: String) -> Bool:
  String.contains(lower, "this email and any attachments") ||
    String.contains(lower, "intended recipient") ||
    String.contains(lower, "received this email in error") ||
    String.contains(lower, "this message is intended") ||
    String.contains(lower, "confidential") && String.contains(lower, "recipient")

def sig_delim(+line: String) -> Bool:
  String.eq(line, "-- ") || String.eq(String.trim(line), "--")

def lower_trim(line: String) -> String:
  String.to_lower(String.trim(line))

def blank_line(line: String) -> Bool:
  String.is_empty(String.trim(line))

def info_depth(info: Info) -> U32:
  Info{depth, _, _} = info
  depth

def base_kind.if(plain: Bool) -> String:
  match plain:
    case True{}:
      ""
    case False{}:
      "quote"

def base_kind(info: Info) -> String:
  base_kind.if(U32.is_zero(info_depth(info)))

def base_kinds(infos: List<&2, Info>) -> List<&2, String>:
  match infos:
    case Nil{}:
      []
    case i <> t:
      base_kind(i) <> base_kinds(t)

def attr_span.look(rest: List<&2, String>, seen: U32) -> U32:
  match rest seen:
    case Nil{} _:
      0
    case _ 3:
      0
    case +h <> t +n:
      Bool.pick(U32, attr_tail(lower_trim(h)), (n + 1 : U32), attr_span.look(t, (n + 1 : U32)))

def attr_span.head(is_head: Bool, rest: List<&2, String>) -> U32:
  match is_head:
    case False{}:
      0
    case True{}:
      attr_span.look(rest, 1)

def attr_span.tail(is_tail: Bool, lower: String, rest: List<&2, String>) -> U32:
  match is_tail:
    case True{}:
      1
    case False{}:
      attr_span.head(attr_head(lower), rest)

def attr_span(line: String, rest: List<&2, String>) -> U32:
  +lower = lower_trim(line)
  attr_span.tail(attr_tail(lower), lower, rest)

def span_kind.n(n: U32) -> String:
  match n:
    case 0:
      ""
    case _:
      "attribution"

def span_kind.zero(open: Bool, k: String, n: U32) -> String:
  match open:
    case False{}:
      k
    case True{}:
      span_kind.n(n)

def span_kind.cont(open: Bool, k: String) -> String:
  match open:
    case True{}:
      "attribution"
    case False{}:
      k

def span_kind(+left: U32, open: Bool, k: String, n: U32) -> String:
  match left:
    case 0:
      span_kind.zero(open, k, n)
    case _:
      span_kind.cont(open, k)

def next_left.n(n: U32) -> U32:
  match n:
    case 0:
      0
    case _:
      (n - 1 : U32)

def next_left.zero(open: Bool, n: U32) -> U32:
  match open:
    case False{}:
      0
    case True{}:
      next_left.n(n)

def next_left(+left: U32, open: Bool, n: U32) -> U32:
  match left:
    case 0:
      next_left.zero(open, n)
    case _:
      (left - 1 : U32)

def mark_attr.go(lines: List<&2, String>, kinds: List<&2, String>, +left: U32) -> List<&2, String>:
  match lines kinds:
    case Nil{} _:
      []
    case +l <> +lt Nil{}:
      +n = attr_span(l, lt)
      span_kind(left, True{}, "", n) <> mark_attr.go(lt, [], next_left(left, True{}, n))
    case +l <> +lt +k <> kt:
      +open = String.is_empty(k)
      +n = attr_span(l, lt)
      span_kind(left, open, k, n) <> mark_attr.go(lt, kt, next_left(left, open, n))

def mark_attr(lines: List<&2, String>, kinds: List<&2, String>) -> List<&2, String>:
  mark_attr.go(lines, kinds, 0)

def block_kind.open(open: Bool, k: String, kind: String) -> String:
  match open:
    case True{}:
      kind
    case False{}:
      k

def block_kind.inside(blank: Bool, open: Bool, k: String, kind: String) -> String:
  match blank:
    case True{}:
      k
    case False{}:
      block_kind.open(open, k, kind)

def block_kind.outside(start: Bool, k: String, kind: String) -> String:
  match start:
    case True{}:
      kind
    case False{}:
      k

def block_kind(in_block: Bool, start: Bool, blank: Bool, open: Bool, k: String, kind: String) -> String:
  match in_block:
    case True{}:
      block_kind.inside(blank, open, k, kind)
    case False{}:
      block_kind.outside(start, k, kind)

def block_next(in_block: Bool, start: Bool, blank: Bool) -> Bool:
  match in_block:
    case True{}:
      Bool.not(blank)
    case False{}:
      start

def mark_fwd.go(lines: List<&2, String>, kinds: List<&2, String>, +in_block: Bool) -> List<&2, String>:
  match lines kinds:
    case Nil{} _:
      []
    case +l <> lt Nil{}:
      +blank = blank_line(l)
      +start = forward_line(lower_trim(l))
      block_kind(in_block, start, blank, True{}, "", "forward_header") <>
        mark_fwd.go(lt, [], block_next(in_block, start, blank))
    case +l <> lt +k <> kt:
      +blank = blank_line(l)
      +open = String.is_empty(k)
      +start = open && forward_line(lower_trim(l))
      block_kind(in_block, start, blank, open, k, "forward_header") <>
        mark_fwd.go(lt, kt, block_next(in_block, start, blank))

def mark_fwd(lines: List<&2, String>, kinds: List<&2, String>) -> List<&2, String>:
  mark_fwd.go(lines, kinds, False{})

def sig_left.dec(zero: Bool, left: U32) -> U32:
  match zero:
    case True{}:
      0
    case False{}:
      (left - 1 : U32)

def sig_left(blank: Bool, +left: U32) -> U32:
  match blank:
    case True{}:
      left
    case False{}:
      sig_left.dec(U32.is_zero(left), left)

def sig_next.inside(blank: Bool, left: U32) -> U32:
  match blank:
    case True{}:
      left
    case False{}:
      sig_left(False{}, left)

def sig_next.outside(start: Bool, blank: Bool, left: U32) -> U32:
  match start:
    case True{}:
      sig_left(False{}, left)
    case False{}:
      sig_left(blank, left)

def sig_next(in_block: Bool, start: Bool, blank: Bool, left: U32) -> U32:
  match in_block:
    case True{}:
      sig_next.inside(blank, left)
    case False{}:
      sig_next.outside(start, blank, left)

def count_nonblank(lines: List<&2, String>) -> U32:
  match lines:
    case Nil{}:
      0
    case l <> t:
      (Bool.pick(U32, blank_line(l), 0, 1) + count_nonblank(t) : U32)

def mark_sig.go(lines: List<&2, String>, kinds: List<&2, String>, +left: U32, +in_block: Bool)
  -> List<&2, String>:
  match lines kinds:
    case Nil{} _:
      []
    case +l <> lt Nil{}:
      +blank = blank_line(l)
      +start = sig_delim(l) || (U32.is_lt(left, 5) && signoff(lower_trim(l)))
      block_kind(in_block, start, blank, True{}, "", "signature") <>
        mark_sig.go(lt, [], sig_next(in_block, start, blank, left), block_next(in_block, start, blank))
    case +l <> lt +k <> kt:
      +blank = blank_line(l)
      +open = String.is_empty(k)
      +start = open && (sig_delim(l) || (U32.is_lt(left, 5) && signoff(lower_trim(l))))
      block_kind(in_block, start, blank, open, k, "signature") <>
        mark_sig.go(lt, kt, sig_next(in_block, start, blank, left), block_next(in_block, start, blank))

def mark_sig(+lines: List<&2, String>, kinds: List<&2, String>) -> List<&2, String>:
  mark_sig.go(lines, kinds, count_nonblank(lines), False{})

def mark_disc.go(lines: List<&2, String>, kinds: List<&2, String>, +in_block: Bool) -> List<&2, String>:
  match lines kinds:
    case Nil{} _:
      []
    case +l <> lt Nil{}:
      +blank = blank_line(l)
      +start = disclaimer(lower_trim(l))
      block_kind(in_block, start, blank, True{}, "", "disclaimer") <>
        mark_disc.go(lt, [], block_next(in_block, start, blank))
    case +l <> lt +k <> kt:
      +blank = blank_line(l)
      +open = String.is_empty(k)
      +start = open && disclaimer(lower_trim(l))
      block_kind(in_block, start, blank, open, k, "disclaimer") <>
        mark_disc.go(lt, kt, block_next(in_block, start, blank))

def mark_disc(lines: List<&2, String>, kinds: List<&2, String>) -> List<&2, String>:
  mark_disc.go(lines, kinds, False{})

def to_mark(keep: Bool, k: String) -> Mark:
  match keep:
    case True{}:
      Keep{}
    case False{}:
      Drop{k}

def to_marks(kinds: List<&2, String>) -> List<&2, Mark>:
  match kinds:
    case Nil{}:
      []
    case +k <> t:
      to_mark(String.is_empty(k), k) <> to_marks(t)

def all_keep(lines: List<&2, String>) -> List<&2, Mark>:
  match lines:
    case Nil{}:
      []
    case _ <> t:
      Keep{} <> all_keep(t)

def kept_kind(lines: List<&2, String>, kinds: List<&2, String>) -> Bool:
  match lines kinds:
    case Nil{} _:
      False{}
    case l <> lt Nil{}:
      Bool.or(Bool.not(blank_line(l)), kept_kind(lt, []))
    case l <> lt k <> kt:
      Bool.or(String.is_empty(k) && Bool.not(blank_line(l)), kept_kind(lt, kt))

def analyze.if(keep: Bool, lines: List<&2, String>, kinds: List<&2, String>) -> List<&2, Mark>:
  match keep:
    case True{}:
      to_marks(kinds)
    case False{}:
      all_keep(lines)

def drop_one_space.go(rev: String) -> String:
  match rev:
    case SCon{' ', t}:
      String.reverse(t)
    case _:
      String.reverse(rev)

def drop_one_space(s: String) -> String:
  drop_one_space.go(String.reverse(s))

def append_flow(delsp: Bool, left: String, right: String) -> String:
  match delsp:
    case True{}:
      drop_one_space(left) ++ right
    case False{}:
      left ++ right

def close_span(st: Open) -> List<&2, Span>:
  match st:
    case Closed{}:
      []
    case Opened{depth, _, text, wires}:
      [Span{depth, text, wires}]

def opened_next(cont: Bool, d: U32, +content: String, soft: Bool, +l: String, text: String,
  wires: List<&2, String>, delsp: Bool) -> Open:
  match cont:
    case True{}:
      Opened{d, soft, append_flow(delsp, text, content), List.append(&2, String, wires, [l])}
    case False{}:
      Opened{d, soft, content, [l]}

def was_open(st: Open) -> Bool:
  match st:
    case Closed{}:
      False{}
    case Opened{_, _, _, _}:
      True{}

def open_depth(st: Open) -> U32:
  match st:
    case Closed{}:
      0
    case Opened{depth, _, _, _}:
      depth

def open_text(st: Open) -> String:
  match st:
    case Closed{}:
      ""
    case Opened{_, _, text, _}:
      text

def open_wires(st: Open) -> List<&2, String>:
  match st:
    case Closed{}:
      []
    case Opened{_, _, _, wires}:
      wires

def join_cont(st: Open, d: U32) -> Bool:
  match st:
    case Closed{}:
      False{}
    case Opened{depth, prev, _, _}:
      prev && U32.is_eq(depth, d)

def done_close(open: Bool, done: List<&2, Span>, depth: U32, text: String, wires: List<&2, String>)
  -> List<&2, Span>:
  match open:
    case False{}:
      done
    case True{}:
      List.append(&2, Span, done, [Span{depth, text, wires}])

def done_next(cont: Bool, open: Bool, done: List<&2, Span>, depth: U32, text: String,
  wires: List<&2, String>) -> List<&2, Span>:
  match cont:
    case True{}:
      done
    case False{}:
      done_close(open, done, depth, text, wires)

def join_spans.go(lines: List<&2, String>, infos: List<&2, Info>, +delsp: Bool, +st: Open,
  +done: List<&2, Span>) -> List<&2, Span>:
  match lines infos:
    case Nil{} _:
      List.append(&2, Span, done, close_span(st))
    case +l <> lt i <> it:
      Info{+d, +content, +soft} = i
      join_spans.go(lt, it, delsp, opened_next(join_cont(st, d), d, content, soft, l,
        open_text(st), open_wires(st), delsp), done_next(join_cont(st, d), was_open(st), done,
        open_depth(st), open_text(st), open_wires(st)))
    case +l <> lt Nil{}:
      join_spans.go(lt, [], delsp, Closed{},
        List.append(&2, Span, List.append(&2, Span, done, close_span(st)), [Span{0, l, [l]}]))

def join_spans(lines: List<&2, String>, infos: List<&2, Info>, delsp: Bool) -> List<&2, Span>:
  join_spans.go(lines, infos, delsp, Closed{}, [])

def span_texts(ss: List<&2, Span>) -> List<&2, String>:
  match ss:
    case Nil{}:
      []
    case Span{_, text, _} <> t:
      text <> span_texts(t)

def span_base(ss: List<&2, Span>) -> List<&2, String>:
  match ss:
    case Nil{}:
      []
    case Span{d, _, _} <> t:
      base_kind.if(U32.is_zero(d)) <> span_base(t)

def marked_kinds(+lines: List<&2, String>, infos: List<&2, Info>) -> List<&2, String>:
  mark_disc(lines, mark_sig(lines, mark_fwd(lines, mark_attr(lines, base_kinds(infos)))))

def marked_span_kinds(+logical: List<&2, String>, spans: List<&2, Span>) -> List<&2, String>:
  mark_disc(logical, mark_sig(logical, mark_fwd(logical, mark_attr(logical, span_base(spans)))))

def fill_kind(+k: String, wires: List<&2, String>) -> List<&2, String>:
  match wires:
    case Nil{}:
      []
    case _ <> t:
      k <> fill_kind(k, t)

def expand_kinds(kinds: List<&2, String>, spans: List<&2, Span>) -> List<&2, String>:
  match kinds spans:
    case Nil{} _:
      []
    case k <> kt Span{_, _, wires} <> st:
      List.append(&2, String, fill_kind(k, wires), expand_kinds(kt, st))
    case _ Nil{}:
      []

def analyze.plain(+lines: List<&2, String>) -> List<&2, Mark>:
  +kinds = marked_kinds(lines, parse_all(lines, False{}))
  analyze.if(kept_kind(lines, kinds), lines, kinds)

def analyze.flowed(+lines: List<&2, String>, +delsp: Bool) -> List<&2, Mark>:
  +spans = join_spans(lines, parse_all(lines, True{}), delsp)
  +logical = span_texts(spans)
  +kinds = marked_span_kinds(logical, spans)
  analyze.if(kept_kind(logical, kinds), lines, expand_kinds(kinds, spans))

def analyze.pick(flowed: Bool, +lines: List<&2, String>, +delsp: Bool) -> List<&2, Mark>:
  match flowed:
    case True{}:
      analyze.flowed(lines, delsp)
    case False{}:
      analyze.plain(lines)

def analyze(+lines: List<&2, String>, +flowed: Bool, +delsp: Bool) -> List<&2, Mark>:
  analyze.pick(flowed, lines, delsp)

def shown(+lines: List<&2, String>, flowed: Bool, delsp: Bool) -> List<&2, Marked>:
  +marks = analyze(lines, flowed, delsp)
  +ms = classify.go(lines, marks)
  present.if(has_body(ms), ms)

def project(lines: List<&2, String>, flowed: Bool, delsp: Bool) -> Packed:
  pack(shown(lines, flowed, delsp), 1)

def reconstruct(lines: List<&2, String>, flowed: Bool, delsp: Bool) -> List<&2, String>:
  +s = shown(lines, flowed, delsp)
  zip_back(s, pack(s, 1))

def kept_of(p: Packed) -> List<&2, String>:
  Packed{kept, _} = p
  kept

def ranges_of(p: Packed) -> List<&2, Range>:
  Packed{_, ranges} = p
  ranges

def shown_text.if(empty: Bool, text: String, kept: List<&2, String>) -> String:
  match empty:
    case True{}:
      text
    case False{}:
      String.join(kept, "\n")

def shown_text(text: String, +p: Packed) -> String:
  shown_text.if(List.is_empty(&2, Range, ranges_of(p)), text, kept_of(p))

def show_range(r: Range) -> String:
  Range{k, a, b, n} = r
  k ++ ":" ++ U32.show(a) ++ ":" ++ U32.show(b) ++ ":" ++ U32.show(n)

def show_ranges(rs: List<&2, Range>) -> String:
  match rs:
    case Nil{}:
      ""
    case r <> Nil{}:
      show_range(r)
    case r <> t:
      show_range(r) ++ "|" ++ show_ranges(t)

def show_project(lines: List<&2, String>, flowed: Bool, delsp: Bool) -> String:
  +p = project(lines, flowed, delsp)
  String.join(kept_of(p), "|") ++ "#" ++ show_ranges(ranges_of(p))

# The historical quote and signature splitter, moved out of Jev. Jev's
# complete text still includes quoted and signature lines; this joiner is
# for callers that want the old cut, not for what Jev is sent.
def plain_text.go(ls: List<&2, String>, acc: List<&2, String>, ended: Bool) -> List<&2, String>:
  match ls ended:
    case _ True{}:
      List.reverse(&2, String, acc)
    case Nil{} False{}:
      List.reverse(&2, String, acc)
    case +l <> t False{}:
      +sig = String.eq(l, "-- ")
      keep = Bool.not(sig || String.starts_with(l, ">"))
      plain_text.go(t, List.filter.put(String, l, acc, keep), sig)

def plain_text(text: String) -> String:
  String.join(plain_text.go(String.lines(text), [], False{}), "\n")

# Thread elision
# --------------
# A quote line is elided when its normalized text already appears in an
# earlier message. An elided line's text also appears as a kept line earlier,
# so matching every earlier line is the same as matching kept lines.

type Item is Data:
  Item{norm: String, uid: U32}

type InMsg is Data:
  InMsg{uid: U32, lines: List<&2, String>, flowed: Bool}

type Elided is Data:
  Elided{uid: U32, lines: U32}

type OutMsg is Data:
  OutMsg{uid: U32, text: String, elided: List<&2, Elided>, unmatched: Bool}

def norm.acc.space(spaced: Bool, acc: String) -> String:
  match spaced:
    case True{}:
      acc
    case False{}:
      SCon{' ', acc}

def norm.acc(space: Bool, c: Char, spaced: Bool, acc: String) -> String:
  match space:
    case True{}:
      norm.acc.space(spaced, acc)
    case False{}:
      SCon{Char.to_lower(c), acc}

def norm.spaced(space: Bool, +spaced: Bool) -> Bool:
  match space:
    case True{}:
      True{}
    case False{}:
      False{}

def norm.finish(acc: String) -> String:
  match acc:
    case SCon{' ', t}:
      String.reverse(t)
    case _:
      String.reverse(acc)

def norm.collapse(s: String, +spaced: Bool, acc: String) -> String:
  match s:
    case SNil{}:
      norm.finish(acc)
    case SCon{+c, t}:
      +space = is_space(c)
      norm.collapse(t, norm.spaced(space, spaced), norm.acc(space, c, spaced, acc))

def norm(s: String) -> String:
  norm.collapse(String.trim(s), True{}, "")

def quote_line(line: String, flowed: Bool) -> Bool:
  Bool.not(U32.is_zero(info_depth(parse_line(line, flowed))))

def before.go(a: String, b: String) -> Bool:
  match a b:
    case SNil{} SNil{}:
      False{}
    case SNil{} _:
      True{}
    case _ SNil{}:
      False{}
    case SCon{+c, t} SCon{+d, u}:
      +cu = C.u(c)
      +du = C.u(d)
      Bool.pick(Bool, U32.is_eq(cu, du), before.go(t, u), U32.is_lt(cu, du))

def before(a: String, b: String) -> Bool:
  before.go(a, b)

def item_norm(item: Item) -> String:
  Item{norm, _} = item
  norm

def insert(+item: Item, xs: List<&2, Item>) -> List<&2, Item>:
  match xs:
    case Nil{}:
      [item]
    case +h <> +t:
      Bool.pick(List<&2, Item>, before(item_norm(item), item_norm(h)),
        item <> (h <> t), h <> insert(item, t))

def sort(xs: List<&2, Item>) -> List<&2, Item>:
  match xs:
    case Nil{}:
      []
    case h <> t:
      insert(h, sort(t))

def member_linear(+key: String, xs: List<&2, Item>) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Item{norm, _} <> t:
      Bool.or(String.eq(key, norm), member_linear(key, t))

def member_sorted(+key: String, xs: List<&2, Item>) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Item{norm, _} <> t:
      Bool.or(String.eq(key, norm), member_sorted(key, t))

def found_sorted(key: String, xs: List<&2, Item>) -> Bool:
  member_sorted(key, sort(xs))

# Quote marks are not part of the text a later message repeats. Strip every
# leading mark, and one space after a mark, so "> Hello" matches "Hello".
def quote_content.go(s: String) -> String:
  match s:
    case SCon{'>', SCon{' ', t}}:
      quote_content.go(t)
    case SCon{'>', t}:
      quote_content.go(t)
    case _:
      s

def quote_content(line: String) -> String:
  quote_content.go(String.trim_start(line))

def line_key(line: String) -> String:
  norm(quote_content(line))

def add_line(line: String, uid: U32, xs: List<&2, Item>) -> List<&2, Item>:
  Item{line_key(line), uid} <> xs

def add_lines(lines: List<&2, String>, +uid: U32, xs: List<&2, Item>) -> List<&2, Item>:
  match lines:
    case Nil{}:
      xs
    case l <> t:
      add_lines(t, uid, add_line(l, uid, xs))

def elided_one.found(found: Bool, line: String) -> List<&2, String>:
  match found:
    case True{}:
      [line]
    case False{}:
      []

def elided_one(quoted: Bool, found: Bool, line: String) -> List<&2, String>:
  match quoted:
    case False{}:
      []
    case True{}:
      elided_one.found(found, line)

def elided_lines(lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case +l <> t:
      List.append(&2, String, elided_one(quote_line(l, flowed), found_sorted(line_key(l), earlier), l),
        elided_lines(t, flowed, earlier))

def matched_lines(lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case +l <> t:
      List.append(&2, String,
        elided_one(quote_line(l, flowed), member_linear(line_key(l), earlier), l),
        matched_lines(t, flowed, earlier))

def elided_texts.go(msgs: List<&2, InMsg>, earlier: List<&2, Item>) -> List<&2, String>:
  match msgs:
    case Nil{}:
      []
    case InMsg{+uid, +lines, +flowed} <> t:
      +prior = earlier
      List.append(&2, String, elided_lines(lines, flowed, prior),
        elided_texts.go(t, add_lines(lines, uid, prior)))

def matched_texts.go(msgs: List<&2, InMsg>, earlier: List<&2, Item>) -> List<&2, String>:
  match msgs:
    case Nil{}:
      []
    case InMsg{+uid, +lines, +flowed} <> t:
      +prior = earlier
      List.append(&2, String, matched_lines(lines, flowed, prior),
        matched_texts.go(t, add_lines(lines, uid, prior)))

def elided_texts(msgs: List<&2, InMsg>) -> List<&2, String>:
  elided_texts.go(msgs, [])

def matched_texts(msgs: List<&2, InMsg>) -> List<&2, String>:
  matched_texts.go(msgs, [])

def count_elided(lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> U32:
  match lines:
    case Nil{}:
      0
    case +l <> t:
      (Bool.pick(U32, quote_line(l, flowed) && found_sorted(line_key(l), earlier), 1, 0) +
        count_elided(t, flowed, earlier) : U32)

def unmatched_quote(lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> Bool:
  match lines:
    case Nil{}:
      False{}
    case +l <> t:
      Bool.or(quote_line(l, flowed) && Bool.not(found_sorted(line_key(l), earlier)),
        unmatched_quote(t, flowed, earlier))

def kept_add(drop: Bool, l: String, rest: List<&2, String>) -> List<&2, String>:
  match drop:
    case True{}:
      rest
    case False{}:
      l <> rest

def kept_body(lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case +l <> t:
      kept_add(quote_line(l, flowed) && found_sorted(line_key(l), earlier), l,
        kept_body(t, flowed, earlier))

def find_uid(+key: String, xs: List<&2, Item>) -> U32:
  match xs:
    case Nil{}:
      0
    case Item{norm, uid} <> t:
      Bool.pick(U32, String.eq(key, norm), uid, find_uid(key, t))

def first_match(lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> String:
  match lines:
    case Nil{}:
      ""
    case +l <> t:
      Bool.pick(String, quote_line(l, flowed) && found_sorted(line_key(l), earlier), line_key(l),
        first_match(t, flowed, earlier))

def elision_of.if(none: Bool, owner: U32, +lines: List<&2, String>, +flowed: Bool,
  +earlier: List<&2, Item>) -> List<&2, Elided>:
  match none:
    case True{}:
      []
    case False{}:
      [Elided{owner, count_elided(lines, flowed, earlier)}]

def elision_of(+lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Item>) -> List<&2, Elided>:
  +owner = find_uid(first_match(lines, flowed, earlier), earlier)
  elision_of.if(U32.is_zero(count_elided(lines, flowed, earlier)), owner, lines, flowed, earlier)

def condense.go(msgs: List<&2, InMsg>, earlier: List<&2, Item>) -> List<&2, OutMsg>:
  match msgs:
    case Nil{}:
      []
    case InMsg{+uid, +lines, +flowed} <> t:
      +prior = earlier
      OutMsg{uid, String.join(kept_body(lines, flowed, prior), "\n"),
        elision_of(lines, flowed, prior), unmatched_quote(lines, flowed, prior)} <>
        condense.go(t, add_lines(lines, uid, prior))

def condense(msgs: List<&2, InMsg>) -> List<&2, OutMsg>:
  condense.go(msgs, [])

# The sort-and-scan cost grows with the square of the earlier-line count,
# instead of nesting an unsorted scan of the same lines.
def sort_cost(xs: List<&2, Item>, +n: U32) -> U32:
  match xs:
    case Nil{}:
      0
    case _ <> t:
      (n + sort_cost(t, (n + 1 : U32)) : U32)

def scan_cost(queries: U32, sorted_len: U32) -> U32:
  (queries * sorted_len : U32)

def sort_cost_nat(n: Nat) -> U32:
  match n:
    case 0n:
      0
    case 1n++k:
      (U32.from_nat(k) + sort_cost_nat(k) : U32)

def sort_cost_n(n: U32) -> U32:
  sort_cost_nat(U32.to_nat(n))

def dedupe_cost(+earlier: U32, +queries: U32) -> U32:
  (sort_cost_n(earlier) + scan_cost(queries, earlier) : U32)
