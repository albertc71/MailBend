# Clean HTML projection laws: every source byte lands in exactly one ledger
# bucket across the whole conversion, and markup-free input only has its
# whitespace normalized. tests/formal/tool-laws.bend imports this file, so
# CI kernel-checks it with the tool laws.

import Base
import ../../src/clean-html.bend as Clean
import ../../src/clean-ledger.bend as Ledger
import ../../src/codec.bend as C
import ../../src/mime.bend as M
import ./json-size-arithmetic.bend as Arithmetic

# Ledger arithmetic
# -----------------

# Bytes a scanner state has accounted for: charged to a bucket, or still
# pending a decision.
def acc(state: Clean.State) -> U32:
  Clean.State{_, _, _, pending, ledger, _} = state
  U32.add(Ledger.total(ledger), pending)

def right_zero(+a: U32) -> {U32.add(a, 0) == a : U32}:
  Equal.trans(U32, U32.add(a, 0), U32.add(0, a), a, U32.add_comm(a, 0), Arithmetic.add_zero(a))

def swap_last(+a: U32, +b: U32, +c: U32)
  -> {U32.add(U32.add(a, b), c) == U32.add(U32.add(a, c), b) : U32}:
  Equal.trans(U32, U32.add(U32.add(a, b), c), U32.add(a, U32.add(b, c)),
    U32.add(U32.add(a, c), b), Arithmetic.add_assoc(a, b, c),
    Equal.trans(U32, U32.add(a, U32.add(b, c)), U32.add(a, U32.add(c, b)),
      U32.add(U32.add(a, c), b),
      Equal.cong(U32, U32, x => U32.add(a, x), U32.add(b, c), U32.add(c, b), U32.add_comm(b, c)),
      Equal.sym(U32, U32.add(U32.add(a, c), b), U32.add(a, U32.add(c, b)),
        Arithmetic.add_assoc(a, c, b))))

# A charge made inside a sum carries through every later addend.
def lift(+a: U32, +b: U32, +n: U32, +y: U32, e: {a == U32.add(b, n) : U32})
  -> {U32.add(a, y) == U32.add(U32.add(b, y), n) : U32}:
  Equal.trans(U32, U32.add(a, y), U32.add(U32.add(b, n), y), U32.add(U32.add(b, y), n),
    Equal.cong(U32, U32, x => U32.add(x, y), a, U32.add(b, n), e), swap_last(b, n, y))

def regroup(+a: U32, +b: U32, +n: U32) -> {U32.add(a, U32.add(b, n)) == U32.add(U32.add(a, b), n) : U32}:
  Equal.sym(U32, U32.add(U32.add(a, b), n), U32.add(a, U32.add(b, n)), Arithmetic.add_assoc(a, b, n))

# Charging n bytes to any bucket raises the ledger's total by exactly n.
def charge_total(kind: Ledger.Bucket, +n: U32, ledger: Ledger.Ledger)
  -> {Ledger.total(Ledger.charge(kind, n, ledger)) == U32.add(Ledger.total(ledger), n) : U32}:
  match kind ledger:
    case Ledger.TextBytes{} Ledger.Ledger{+t, +m, +c, +s, +co, +h}:
      +e1 = lift(U32.add(t, n), t, n, m, {==})
      +e2 = lift(U32.add(U32.add(t, n), m), U32.add(t, m), n, c, e1)
      +e3 = lift(U32.add(U32.add(U32.add(t, n), m), c), U32.add(U32.add(t, m), c), n, s, e2)
      +e4 = lift(U32.add(U32.add(U32.add(U32.add(t, n), m), c), s),
        U32.add(U32.add(U32.add(t, m), c), s), n, co, e3)
      lift(U32.add(U32.add(U32.add(U32.add(U32.add(t, n), m), c), s), co),
        U32.add(U32.add(U32.add(U32.add(t, m), c), s), co), n, h, e4)
    case Ledger.MarkupBytes{} Ledger.Ledger{+t, +m, +c, +s, +co, +h}:
      +e1 = lift(U32.add(t, U32.add(m, n)), U32.add(t, m), n, c, regroup(t, m, n))
      +e2 = lift(U32.add(U32.add(t, U32.add(m, n)), c), U32.add(U32.add(t, m), c), n, s, e1)
      +e3 = lift(U32.add(U32.add(U32.add(t, U32.add(m, n)), c), s),
        U32.add(U32.add(U32.add(t, m), c), s), n, co, e2)
      lift(U32.add(U32.add(U32.add(U32.add(t, U32.add(m, n)), c), s), co),
        U32.add(U32.add(U32.add(U32.add(t, m), c), s), co), n, h, e3)
    case Ledger.CssBytes{} Ledger.Ledger{+t, +m, +c, +s, +co, +h}:
      +tm = U32.add(t, m)
      +e1 = lift(U32.add(tm, U32.add(c, n)), U32.add(tm, c), n, s, regroup(tm, c, n))
      +e2 = lift(U32.add(U32.add(tm, U32.add(c, n)), s), U32.add(U32.add(tm, c), s), n, co, e1)
      lift(U32.add(U32.add(U32.add(tm, U32.add(c, n)), s), co),
        U32.add(U32.add(U32.add(tm, c), s), co), n, h, e2)
    case Ledger.ScriptBytes{} Ledger.Ledger{+t, +m, +c, +s, +co, +h}:
      +tmc = U32.add(U32.add(t, m), c)
      +e1 = lift(U32.add(tmc, U32.add(s, n)), U32.add(tmc, s), n, co, regroup(tmc, s, n))
      lift(U32.add(U32.add(tmc, U32.add(s, n)), co), U32.add(U32.add(tmc, s), co), n, h, e1)
    case Ledger.CommentBytes{} Ledger.Ledger{+t, +m, +c, +s, +co, +h}:
      +tmcs = U32.add(U32.add(U32.add(t, m), c), s)
      lift(U32.add(tmcs, U32.add(co, n)), U32.add(tmcs, co), n, h, regroup(tmcs, co, n))
    case Ledger.HiddenBytes{} Ledger.Ledger{+t, +m, +c, +s, +co, +h}:
      regroup(U32.add(U32.add(U32.add(U32.add(t, m), c), s), co), h, n)

# Scanner steps
# -------------

def account_conserves(account: Ledger.Step, +scan: M.HtmlScan, +out: M.HtmlOut,
  +scope: Clean.Scope, +details: Clean.Details, +ledger: Ledger.Ledger, +pending: U32,
  +width: U32)
  -> {acc(Clean.decision.apply(Clean.Decision{scan, out, scope, details, account}, ledger, pending,
        width)) == U32.add(U32.add(Ledger.total(ledger), pending), width) : U32}:
  match account:
    case Ledger.FlushAll{+bucket}:
      +charged = Ledger.charge(bucket, U32.add(pending, width), ledger)
      Equal.trans(U32, U32.add(Ledger.total(charged), 0), Ledger.total(charged),
        U32.add(U32.add(Ledger.total(ledger), pending), width), right_zero(Ledger.total(charged)),
        Equal.trans(U32, Ledger.total(charged), U32.add(Ledger.total(ledger), U32.add(pending, width)),
          U32.add(U32.add(Ledger.total(ledger), pending), width),
          charge_total(bucket, U32.add(pending, width), ledger),
          regroup(Ledger.total(ledger), pending, width)))
    case Ledger.HoldAll{}:
      regroup(Ledger.total(ledger), pending, width)
    case Ledger.FlushPending{+bucket}:
      Equal.cong(U32, U32, x => U32.add(x, width), Ledger.total(Ledger.charge(bucket, pending, ledger)),
        U32.add(Ledger.total(ledger), pending), charge_total(bucket, pending, ledger))
    case Ledger.FlushWidth{+bucket}:
      Equal.trans(U32, U32.add(Ledger.total(Ledger.charge(bucket, width, ledger)), pending),
        U32.add(U32.add(Ledger.total(ledger), width), pending),
        U32.add(U32.add(Ledger.total(ledger), pending), width),
        Equal.cong(U32, U32, x => U32.add(x, pending), Ledger.total(Ledger.charge(bucket, width, ledger)),
          U32.add(Ledger.total(ledger), width), charge_total(bucket, width, ledger)),
        swap_last(Ledger.total(ledger), width, pending))

# Every route a character takes reaches the ledger through one decision,
# and applying a decision keeps every byte charged or pending.
def decision_conserves(decision: Clean.Decision, +ledger: Ledger.Ledger, +pending: U32, +width: U32)
  -> {acc(Clean.decision.apply(decision, ledger, pending, width)) ==
      U32.add(U32.add(Ledger.total(ledger), pending), width) : U32}:
  match decision:
    case Clean.Decision{scan, out, scope, details, account}:
      account_conserves(account, scan, out, scope, details, ledger, pending, width)

# LAW: each clean scanner step adds exactly its character's width to the
# bytes charged or pending
law clean_step_conserves_bytes:
  for +c: Char
  for +rest: String
  for +width: U32
  for +state: Clean.State
  for +ids: Map<&2, U32>
  {acc(Clean.step(c, rest, width, state, ids)) == U32.add(acc(state), width) : U32}

def clean_step_conserves_bytes(c, rest, width, state, ids):
  match state:
    case Clean.State{+scan, +out, +scope, +pending, +ledger, +details}:
      decision_conserves(Clean.step.open(c, rest, scan,
        Clean.head.close(Clean.head.text_closes(scan, c, scope), Clean.scope.pass(c, rest, scope),
          out),
        U32.add(pending, width), details, ids), ledger, pending, width)

# LAW: the line feed of a CRLF pair adds exactly its own width
law clean_crlf_conserves_bytes:
  for +state: Clean.State
  for +width: U32
  {acc(Clean.crlf_step(state, width)) == U32.add(acc(state), width) : U32}

def clean_crlf_conserves_bytes(state, width):
  match state:
    case Clean.State{+scan, +out, +scope, +pending, +ledger, +details}:
      decision_conserves(Clean.Decision{scan, out, scope, details, Clean.crlf.account(scan, out, scope)},
        ledger, pending, width)

def go_apply_conserves(kind: Clean.CharKind, +c: Char, +rest: String, +width: U32,
  +state: Clean.State, +ids: Map<&2, U32>)
  -> {acc(Clean.go.apply(kind, c, rest, width, state, ids)) == U32.add(acc(state), width) : U32}:
  match kind:
    case Clean.CarriageReturn{}:
      clean_step_conserves_bytes('\n', rest, width, state, ids)
    case Clean.CrlfFeed{}:
      clean_crlf_conserves_bytes(state, width)
    case Clean.OtherChar{}:
      clean_step_conserves_bytes(c, rest, width, state, ids)

# LAW: the conversion loop adds the input's UTF-8 length to the bytes
# charged or pending
law clean_go_conserves_bytes:
  for s: String
  for +cr: Bool
  for +state: Clean.State
  for +ids: Map<&2, U32>
  {acc(Clean.go(s, cr, state, ids)) == C.utf8_len.go(s, acc(state)) : U32}

def clean_go_conserves_bytes(s, cr, state, ids):
  match s:
    case SNil{}:
      {==}
    case SCon{+c, +tail}:
      +width = C.utf8_width(C.u(c))
      +next = Clean.go.apply(Clean.char_kind(c, cr), c, tail, width, state, ids)
      Equal.trans(U32, acc(Clean.go(tail, Char.is_eq(c, '\r'), next, ids)),
        C.utf8_len.go(tail, acc(next)), C.utf8_len.go(tail, U32.add(acc(state), width)),
        clean_go_conserves_bytes(tail, Char.is_eq(c, '\r'), next, ids),
        Equal.cong(U32, U32, x => C.utf8_len.go(tail, x), acc(next), U32.add(acc(state), width),
          go_apply_conserves(Clean.char_kind(c, cr), c, tail, width, state, ids)))

def finish_view_ledger(details: Clean.Details, +closed: M.HtmlOut, +ledger: Ledger.Ledger)
  -> {Clean.view_ledger(Clean.finish.view(closed, ledger, details)) == ledger : Ledger.Ledger}:
  match details:
    case Clean.Details{_, _, _, _, _}:
      {==}

# LAW: finishing charges every byte still pending, so the view's total is
# every byte the scanner accounted for
law clean_finish_conserves_bytes:
  for +state: Clean.State
  {Ledger.total(Clean.view_ledger(Clean.finish(state))) == acc(state) : U32}

def clean_finish_conserves_bytes(state):
  match state:
    case Clean.State{+scan, +out, +scope, +pending, +ledger, +details}:
      +closed = M.html_text.close(scan, out)
      +charged = Ledger.charge(Clean.scoped.bucket(scope,
        Clean.finish.bucket(scan, Clean.source_bucket(Clean.hidden(out), out, closed))), pending, ledger)
      Equal.trans(U32, Ledger.total(Clean.view_ledger(Clean.finish.view(closed, charged,
          Clean.close_anchor(details, closed)))), Ledger.total(charged),
        U32.add(Ledger.total(ledger), pending),
        Equal.cong(Ledger.Ledger, U32, x => Ledger.total(x),
          Clean.view_ledger(Clean.finish.view(closed, charged, Clean.close_anchor(details, closed))),
          charged, finish_view_ledger(Clean.close_anchor(details, closed), closed, charged)),
        charge_total(Clean.scoped.bucket(scope,
          Clean.finish.bucket(scan, Clean.source_bucket(Clean.hidden(out), out, closed))),
          pending, ledger))

def render_if_conserves(markup: Bool, +html: String, +ids: Map<&2, U32>)
  -> {Ledger.total(Clean.view_ledger(Clean.render.if(markup, html, ids))) == C.utf8_len(html) : U32}:
  match markup:
    case False{}:
      Equal.trans(U32, Ledger.total(Ledger.charge(Ledger.TextBytes{}, C.utf8_len(html), Ledger.initial())),
        U32.add(0, C.utf8_len(html)), C.utf8_len(html),
        charge_total(Ledger.TextBytes{}, C.utf8_len(html), Ledger.initial()),
        Arithmetic.add_zero(C.utf8_len(html)))
    case True{}:
      +run = Clean.go(html, False{}, Clean.start(Clean.budget.of(html)), ids)
      Equal.trans(U32, Ledger.total(Clean.view_ledger(Clean.finish(run))), acc(run), C.utf8_len(html),
        clean_finish_conserves_bytes(run),
        clean_go_conserves_bytes(html, False{}, Clean.start(Clean.budget.of(html)), ids))

# LAW: the clean ledger's buckets add up to the HTML's UTF-8 length, for
# every input
law clean_render_counts_every_byte:
  for +html: String
  for +ids: Map<&2, U32>
  {Ledger.total(Clean.view_ledger(Clean.render(html, ids))) == C.utf8_len(html) : U32}

def clean_render_counts_every_byte(html, ids):
  render_if_conserves(Clean.has_markup(html), html, ids)

# CDATA
# -----

def clean_cdata_vis(vis: M.HtmlVisibility, -text: String, -gap: U32, -pre: Bool,
  -rest: String, -width: U32, -head: Bool, -templates: U32, -cells: List<&2, Bool>,
  -bogus: Ledger.Bucket, -searches: List<&2, Clean.EndSearch>, -budget: U32, -pending: U32,
  -ledger: Ledger.Ledger, -details: Clean.Details, -ids: Map<&2, U32>)
  -> {Clean.state_accounting(Clean.step('>', rest, width,
        Clean.State{M.InText{M.Cdata{2}}, M.HtmlOut{text, gap, pre, vis},
          Clean.Scope{head, templates, cells, None{}, bogus, 0, searches, budget},
          pending, ledger, details}, ids)) ==
      (Ledger.charge(Ledger.MarkupBytes{}, (pending + width : U32), ledger), 0)
      : Ledger.Ledger & U32}:
  match vis:
    case M.OriginalHtml{}:
      {==}
    case M.VisibleHtml{_, _}:
      {==}
    case M.CleanHtml{_, _, _, _}:
      {==}

# LAW: closing a CDATA section with ']]>' charges the held brackets and '>' to markup
law clean_cdata_close_charges_markup:
  for +rest: String
  for +width: U32
  for +out: M.HtmlOut
  for +head: Bool
  for +templates: U32
  for +cells: List<&2, Bool>
  for +bogus: Ledger.Bucket
  for +searches: List<&2, Clean.EndSearch>
  for +budget: U32
  for +pending: U32
  for +ledger: Ledger.Ledger
  for +details: Clean.Details
  for +ids: Map<&2, U32>
  {Clean.state_accounting(Clean.step('>', rest, width,
    Clean.State{M.InText{M.Cdata{2}}, out,
      Clean.Scope{head, templates, cells, None{}, bogus, 0, searches, budget},
      pending, ledger, details}, ids)) ==
    (Ledger.charge(Ledger.MarkupBytes{}, (pending + width : U32), ledger), 0)
    : Ledger.Ledger & U32}

def clean_cdata_close_charges_markup(rest, width, out, head, templates, cells, bogus, searches,
  budget, pending, ledger, details, ids):
  match out:
    case M.HtmlOut{text, gap, pre, vis}:
      clean_cdata_vis(vis, text, gap, pre, rest, width, head, templates, cells, bogus, searches,
        budget, pending, ledger, details, ids)

# Markup-free text
# ----------------

# Where a reader of markup-free text stands: before the first kept
# character, just after one, or in whitespace after one.
type PlainMode is Data:
  Lead{}
  Word{}
  Gap{}

def plain_spec.head(space: Bool, c: Char, mode: PlainMode, rest: String) -> String:
  match space mode:
    case True{} _:
      rest
    case False{} Gap{}:
      SCon{' ', SCon{c, rest}}
    case False{} _:
      SCon{c, rest}

def plain_spec.next(space: Bool, mode: PlainMode) -> PlainMode:
  match space mode:
    case True{} Lead{}:
      Lead{}
    case True{} _:
      Gap{}
    case False{} _:
      Word{}

# Every character that is not whitespace is kept in order; whitespace
# between two kept characters becomes one space, and whitespace before the
# first or after the last is dropped.
def plain_spec(s: String, +mode: PlainMode) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{+c, tail}:
      +space = Char.is_space(c)
      plain_spec.head(space, c, mode, plain_spec(tail, plain_spec.next(space, mode)))

def plain_mode(gap: Bool, started: Bool) -> PlainMode:
  match gap started:
    case False{} False{}:
      Lead{}
    case True{} False{}:
      Lead{}
    case False{} True{}:
      Word{}
    case True{} True{}:
      Gap{}

def plain_next_eq(space: Bool, gap: Bool, started: Bool)
  -> {plain_mode(space, started || Bool.not(space)) ==
      plain_spec.next(space, plain_mode(gap, started)) : PlainMode}:
  match space gap started:
    case True{} False{} False{}:
      {==}
    case True{} True{} False{}:
      {==}
    case True{} False{} True{}:
      {==}
    case True{} True{} True{}:
      {==}
    case False{} False{} False{}:
      {==}
    case False{} True{} False{}:
      {==}
    case False{} False{} True{}:
      {==}
    case False{} True{} True{}:
      {==}

# Pushing a character onto the reversed output and unwinding it later gives
# what the spec puts before the rest of the text.
def plain_push_eq(space: Bool, +c: Char, gap: Bool, started: Bool, +kept: String, +rest: String)
  -> {Clean.plain.text.unwind(Clean.plain.text.push(space, c, gap && started, kept), rest) ==
      Clean.plain.text.unwind(kept, plain_spec.head(space, c, plain_mode(gap, started), rest)) : String}:
  match space gap started:
    case True{} False{} False{}:
      {==}
    case True{} True{} False{}:
      {==}
    case True{} False{} True{}:
      {==}
    case True{} True{} True{}:
      {==}
    case False{} False{} False{}:
      {==}
    case False{} True{} False{}:
      {==}
    case False{} False{} True{}:
      {==}
    case False{} True{} True{}:
      {==}

def plain_text_spec(s: String, +gap: Bool, +started: Bool, +kept: String)
  -> {Clean.plain.text(s, gap, started, kept) ==
      Clean.plain.text.unwind(kept, plain_spec(s, plain_mode(gap, started))) : String}:
  match s:
    case SNil{}:
      {==}
    case SCon{+c, +tail}:
      +space = Char.is_space(c)
      +mode = plain_mode(gap, started)
      +pushed = Clean.plain.text.push(space, c, gap && started, kept)
      +later = plain_spec(tail, plain_spec.next(space, mode))
      Equal.trans(String, Clean.plain.text(tail, space, started || Bool.not(space), pushed),
        Clean.plain.text.unwind(pushed, later),
        Clean.plain.text.unwind(kept, plain_spec.head(space, c, mode, later)),
        Equal.trans(String, Clean.plain.text(tail, space, started || Bool.not(space), pushed),
          Clean.plain.text.unwind(pushed, plain_spec(tail, plain_mode(space, started || Bool.not(space)))),
          Clean.plain.text.unwind(pushed, later),
          plain_text_spec(tail, space, started || Bool.not(space), pushed),
          Equal.cong(PlainMode, String, m => Clean.plain.text.unwind(pushed, plain_spec(tail, m)),
            plain_mode(space, started || Bool.not(space)), plain_spec.next(space, mode),
            plain_next_eq(space, gap, started))),
        plain_push_eq(space, c, gap, started, kept, later))

# LAW: input with no markup or reference opener keeps every character that
# is not whitespace, in order, with whitespace runs between them as one space
law clean_markup_free_keeps_text:
  for +s: String
  for ids: Map<&2, U32>
  for no_markup: {Clean.has_markup(s) == False{} : Bool}
  {Clean.view_text(Clean.render(s, ids)) == plain_spec(s, Lead{}) : String}

def clean_markup_free_keeps_text(s, ids, no_markup):
  %Equal.sym(Bool, Clean.has_markup(s), False{}, no_markup) :
    {Clean.view_text(Clean.render.if(_, s, ids)) == plain_spec(s, Lead{}) : String}
  plain_text_spec(s, False{}, False{}, "")
