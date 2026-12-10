# Proofs that a condensed thread elides a line only for an earlier kept line.
# Fold's merge sort and the hit merge keep every element's property, so each
# hit carries an item from the earlier kept set; a property here is a
# Boolean def of an environment and an element, because a template argument
# must be closed.

import Base
import ../../src/fold.bend as Fold

def bool_motive(b: Bool) -> Type:
  match b:
    case True{}:
      Unit
    case False{}:
      Empty

def true_is_not_false(e: {True{} == False{} : Bool}) -> Empty:
  %e : bool_motive(_)
  Unit{}

def and_left(a: Bool, -b: Bool, e: {Bool.and(a, b) == True{} : Bool}) -> {a == True{} : Bool}:
  match a:
    case True{}:
      {==}
    case False{}:
      Empty.absurd({False{} == True{} : Bool},
        true_is_not_false(Equal.sym(Bool, False{}, True{}, e)))

def and_right(a: Bool, -b: Bool, e: {Bool.and(a, b) == True{} : Bool}) -> {b == True{} : Bool}:
  match a:
    case True{}:
      e
    case False{}:
      Empty.absurd({b == True{} : Bool}, true_is_not_false(Equal.sym(Bool, False{}, True{}, e)))

def and_true(a: Bool, -b: Bool, ea: {a == True{} : Bool}, eb: {b == True{} : Bool})
  -> {Bool.and(a, b) == True{} : Bool}:
  match a:
    case True{}:
      eb
    case False{}:
      Empty.absurd({Bool.and(False{}, b) == True{} : Bool},
        true_is_not_false(Equal.sym(Bool, False{}, True{}, ea)))

def every(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, xs: List<&2, A>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case +h <> +t:
      Bool.and(P(env, h), every(~A, ~B, ~P, env, t))

def every_append(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, xs: List<&2, A>, -ys: List<&2, A>,
  +ex: {every(~A, ~B, ~P, env, xs) == True{} : Bool}, ey: {every(~A, ~B, ~P, env, ys) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, List.append(&2, A, xs, ys)) == True{} : Bool}:
  match xs:
    case Nil{}:
      ey
    case +h <> +t:
      and_true(P(env, h), every(~A, ~B, ~P, env, List.append(&2, A, t, ys)),
        and_left(P(env, h), every(~A, ~B, ~P, env, t), ex),
        every_append(~A, ~B, ~P, env, t, ys, and_right(P(env, h), every(~A, ~B, ~P, env, t), ex), ey))

def every_revgo(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, xs: List<&2, A>, -acc: List<&2, A>,
  +ex: {every(~A, ~B, ~P, env, xs) == True{} : Bool}, ea: {every(~A, ~B, ~P, env, acc) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, List.reverse.go(&2, A, xs, acc)) == True{} : Bool}:
  match xs:
    case Nil{}:
      ea
    case +h <> +t:
      every_revgo(~A, ~B, ~P, env, t, h <> acc, and_right(P(env, h), every(~A, ~B, ~P, env, t), ex),
        and_true(P(env, h), every(~A, ~B, ~P, env, acc), and_left(P(env, h), every(~A, ~B, ~P, env, t), ex), ea))

def every3(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, st: List<&2, A> & List<&2, A> & List<&2, A>) -> Bool:
  match st:
    case (acc, xs, ys):
      Bool.and(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys)))

def every_merge_step(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, le: Bool, +acc: List<&2, A>, +x: A,
  +xt: List<&2, A>, +y: A, +yt: List<&2, A>,
  +ea: {every(~A, ~B, ~P, env, acc) == True{} : Bool},
  +ex: {every(~A, ~B, ~P, env, x <> xt) == True{} : Bool},
  +ey: {every(~A, ~B, ~P, env, y <> yt) == True{} : Bool})
  -> {every3(~A, ~B, ~P, env, List.merge.step(A, acc, x, xt, y, yt, le)) == True{} : Bool}:
  match le:
    case False{}:
      and_true(every(~A, ~B, ~P, env, y <> acc), Bool.and(every(~A, ~B, ~P, env, x <> xt), every(~A, ~B, ~P, env, yt)),
        and_true(P(env, y), every(~A, ~B, ~P, env, acc), and_left(P(env, y), every(~A, ~B, ~P, env, yt), ey), ea),
        and_true(every(~A, ~B, ~P, env, x <> xt), every(~A, ~B, ~P, env, yt), ex,
          and_right(P(env, y), every(~A, ~B, ~P, env, yt), ey)))
    case True{}:
      and_true(every(~A, ~B, ~P, env, x <> acc), Bool.and(every(~A, ~B, ~P, env, xt), every(~A, ~B, ~P, env, y <> yt)),
        and_true(P(env, x), every(~A, ~B, ~P, env, acc), and_left(P(env, x), every(~A, ~B, ~P, env, xt), ex), ea),
        and_true(every(~A, ~B, ~P, env, xt), every(~A, ~B, ~P, env, y <> yt),
          and_right(P(env, x), every(~A, ~B, ~P, env, xt), ex), ey))

def every3_acc(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, acc: List<&2, A>, -xs: List<&2, A>, -ys: List<&2, A>,
  e: {Bool.and(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys))) == True{} : Bool}) -> {every(~A, ~B, ~P, env, acc) == True{} : Bool}:
  and_left(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys)), e)

def every3_xs(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, +acc: List<&2, A>, +xs: List<&2, A>, -ys: List<&2, A>,
  e: {Bool.and(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys))) == True{} : Bool}) -> {every(~A, ~B, ~P, env, xs) == True{} : Bool}:
  and_left(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys),
    and_right(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys)), e))

def every3_ys(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, +acc: List<&2, A>, +xs: List<&2, A>, +ys: List<&2, A>,
  e: {Bool.and(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys))) == True{} : Bool}) -> {every(~A, ~B, ~P, env, ys) == True{} : Bool}:
  and_right(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys),
    and_right(every(~A, ~B, ~P, env, acc), Bool.and(every(~A, ~B, ~P, env, xs), every(~A, ~B, ~P, env, ys)), e))

def every_merge(~A: Data, ~B: Data, ~P: B -> A -> Bool, ~le: A -> A -> Bool, +env: B, fuel: Nat,
  st: List<&2, A> & List<&2, A> & List<&2, A>, +est: {every3(~A, ~B, ~P, env, st) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, List.merge.go(~A, ~le, fuel, st)) == True{} : Bool}:
  match fuel:
    case 0n:
      match st:
        case (acc0, rest):
          match rest:
            case (xs0, ys0):
              +acc = {acc0 : List<&2, A>}
              +xs = {xs0 : List<&2, A>}
              +ys = {ys0 : List<&2, A>}
              every_revgo(~A, ~B, ~P, env, acc, List.append(&2, A, xs, ys),
                every3_acc(~A, ~B, ~P, env, acc, xs, ys, est),
                every_append(~A, ~B, ~P, env, xs, ys, every3_xs(~A, ~B, ~P, env, acc, xs, ys, est),
                  every3_ys(~A, ~B, ~P, env, acc, xs, ys, est)))
    case 1n+f:
      match st:
        case (acc0, rest):
          match rest:
            case (xs, ys):
              match xs ys:
                case Nil{} Nil{}:
                  +acc = {acc0 : List<&2, A>}
                  every_revgo(~A, ~B, ~P, env, acc, Nil{}, every3_acc(~A, ~B, ~P, env, acc, Nil{}, Nil{}, est), {==})
                case Nil{} +y <> +yt:
                  +acc = {acc0 : List<&2, A>}
                  every_revgo(~A, ~B, ~P, env, acc, y <> yt, every3_acc(~A, ~B, ~P, env, acc, Nil{}, y <> yt, est),
                    every3_ys(~A, ~B, ~P, env, acc, Nil{}, y <> yt, est))
                case +x <> +xt Nil{}:
                  +acc = {acc0 : List<&2, A>}
                  every_revgo(~A, ~B, ~P, env, acc, x <> xt, every3_acc(~A, ~B, ~P, env, acc, x <> xt, Nil{}, est),
                    every3_xs(~A, ~B, ~P, env, acc, x <> xt, Nil{}, est))
                case +x <> +xt +y <> +yt:
                  +acc = {acc0 : List<&2, A>}
                  every_merge(~A, ~B, ~P, ~le, env, f, List.merge.step(A, acc, x, xt, y, yt, le(x, y)),
                    every_merge_step(~A, ~B, ~P, env, le(x, y), acc, x, xt, y, yt,
                      every3_acc(~A, ~B, ~P, env, acc, x <> xt, y <> yt, est),
                      every3_xs(~A, ~B, ~P, env, acc, x <> xt, y <> yt, est),
                      every3_ys(~A, ~B, ~P, env, acc, x <> xt, y <> yt, est)))

def every2(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, xss: List<&2, List<&2, A>>) -> Bool:
  match xss:
    case Nil{}:
      True{}
    case +h <> +t:
      Bool.and(every(~A, ~B, ~P, env, h), every2(~A, ~B, ~P, env, t))

def every_pair(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, le: Bool, +x: A, +y: A,
  px: {P(env, x) == True{} : Bool}, py: {P(env, y) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, Fold.sort.pair(A, x, y, le)) == True{} : Bool}:
  match le:
    case True{}:
      and_true(P(env, x), every(~A, ~B, ~P, env, [y]), px, and_true(P(env, y), True{}, py, {==}))
    case False{}:
      and_true(P(env, y), every(~A, ~B, ~P, env, [x]), py, and_true(P(env, x), True{}, px, {==}))

def every_pairs(~A: Data, ~B: Data, ~P: B -> A -> Bool, ~le: A -> A -> Bool, +env: B, xs: List<&2, A>,
  +ex: {every(~A, ~B, ~P, env, xs) == True{} : Bool})
  -> {every2(~A, ~B, ~P, env, Fold.sort.pairs(~A, ~le, xs)) == True{} : Bool}:
  match xs:
    case Nil{}:
      {==}
    case +x <> Nil{}:
      and_true(every(~A, ~B, ~P, env, [x]), True{}, ex, {==})
    case +x <> +y <> +t:
      +ey = and_right(P(env, x), every(~A, ~B, ~P, env, y <> t), ex)
      and_true(every(~A, ~B, ~P, env, Fold.sort.pair(A, x, y, le(x, y))),
        every2(~A, ~B, ~P, env, Fold.sort.pairs(~A, ~le, t)),
        every_pair(~A, ~B, ~P, env, le(x, y), x, y,
          and_left(P(env, x), every(~A, ~B, ~P, env, y <> t), ex),
          and_left(P(env, y), every(~A, ~B, ~P, env, t), ey)),
        every_pairs(~A, ~B, ~P, ~le, env, t, and_right(P(env, y), every(~A, ~B, ~P, env, t), ey)))

def every_pass(~A: Data, ~B: Data, ~P: B -> A -> Bool, ~le: A -> A -> Bool, +env: B, +n: Nat,
  runs: List<&2, List<&2, A>>, +er: {every2(~A, ~B, ~P, env, runs) == True{} : Bool})
  -> {every2(~A, ~B, ~P, env, List.sort.pass(~A, ~le, n, runs)) == True{} : Bool}:
  match runs:
    case Nil{}:
      {==}
    case r <> Nil{}:
      er
    case +r1 <> +r2 <> +rest:
      +e2 = and_right(every(~A, ~B, ~P, env, r1), Bool.and(every(~A, ~B, ~P, env, r2), every2(~A, ~B, ~P, env, rest)), er)
      and_true(every(~A, ~B, ~P, env, List.merge.go(~A, ~le, n, {(Nil{}, r1, r2) : List<&2, A> & List<&2, A> & List<&2, A>})),
        every2(~A, ~B, ~P, env, List.sort.pass(~A, ~le, n, rest)),
        every_merge(~A, ~B, ~P, ~le, env, n, {(Nil{}, r1, r2) : List<&2, A> & List<&2, A> & List<&2, A>},
          and_true(True{}, Bool.and(every(~A, ~B, ~P, env, r1), every(~A, ~B, ~P, env, r2)), {==},
            and_true(every(~A, ~B, ~P, env, r1), every(~A, ~B, ~P, env, r2),
              and_left(every(~A, ~B, ~P, env, r1), Bool.and(every(~A, ~B, ~P, env, r2), every2(~A, ~B, ~P, env, rest)), er),
              and_left(every(~A, ~B, ~P, env, r2), every2(~A, ~B, ~P, env, rest), e2)))),
        every_pass(~A, ~B, ~P, ~le, env, n, rest, and_right(every(~A, ~B, ~P, env, r2), every2(~A, ~B, ~P, env, rest), e2)))

def every_concat(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, rs: List<&2, List<&2, A>>,
  +er: {every2(~A, ~B, ~P, env, rs) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, List.concat(&2, A, rs)) == True{} : Bool}:
  match rs:
    case Nil{}:
      {==}
    case +h <> +t:
      every_append(~A, ~B, ~P, env, h, List.concat(&2, A, t),
        and_left(every(~A, ~B, ~P, env, h), every2(~A, ~B, ~P, env, t), er),
        every_concat(~A, ~B, ~P, env, t, and_right(every(~A, ~B, ~P, env, h), every2(~A, ~B, ~P, env, t), er)))

def every_sort_go(~A: Data, ~B: Data, ~P: B -> A -> Bool, ~le: A -> A -> Bool, +env: B, fuel: Nat, +n: Nat,
  runs: List<&2, List<&2, A>>, +er: {every2(~A, ~B, ~P, env, runs) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, List.sort.go(~A, ~le, fuel, n, runs)) == True{} : Bool}:
  match fuel:
    case 0n:
      every_concat(~A, ~B, ~P, env, runs, er)
    case 1n+f:
      match runs:
        case Nil{}:
          {==}
        case +r <> Nil{}:
          and_left(every(~A, ~B, ~P, env, r), True{}, er)
        case +r1 <> +r2 <> +rest:
          every_sort_go(~A, ~B, ~P, ~le, env, f, n, List.sort.pass(~A, ~le, n, r1 <> r2 <> rest),
            every_pass(~A, ~B, ~P, ~le, env, n, r1 <> r2 <> rest, er))

def every_sort(~A: Data, ~B: Data, ~P: B -> A -> Bool, ~le: A -> A -> Bool, +env: B, xs: List<&2, A>,
  +ex: {every(~A, ~B, ~P, env, xs) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, Fold.sort(~A, ~le, xs)) == True{} : Bool}:
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      every_sort_go(~A, ~B, ~P, ~le, env, List.length(&2, A, h <> t), List.length(&2, A, h <> t),
        Fold.sort.pairs(~A, ~le, h <> t), every_pairs(~A, ~B, ~P, ~le, env, h <> t, ex))

def every_pick(~A: Data, ~B: Data, ~P: B -> A -> Bool, +env: B, c: Bool, -a: List<&2, A>, -b: List<&2, A>,
  ea: {every(~A, ~B, ~P, env, a) == True{} : Bool}, eb: {every(~A, ~B, ~P, env, b) == True{} : Bool})
  -> {every(~A, ~B, ~P, env, Bool.pick(List<&2, A>, c, a, b)) == True{} : Bool}:
  match c:
    case True{}:
      ea
    case False{}:
      eb

def kept_has(e: List<&2, Fold.Item>, x: Fold.Item) -> Bool:
  Fold.has_norm(Fold.item_norm(x), e)

def hit_has(e: List<&2, Fold.Item>, h: Fold.Hit) -> Bool:
  kept_has(e, Fold.hit_item(h))

def hits_put_ok(+env: List<&2, Fold.Item>, found: Bool, -idx: U32, +e: Fold.Item,
  -rest: List<&2, Fold.Hit>, pe: {kept_has(env, e) == True{} : Bool},
  er: {every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, env, rest) == True{} : Bool})
  -> {every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, env, Fold.hits.put(found, idx, e, rest)) == True{} : Bool}:
  match found:
    case True{}:
      and_true(kept_has(env, e), every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, env, rest), pe, er)
    case False{}:
      er

def hits_from(+env: List<&2, Fold.Item>, fuel: Nat, qs: List<&2, Fold.Query>, es: List<&2, Fold.Item>,
  +ee: {every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, env, es) == True{} : Bool})
  -> {every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, env, Fold.hits.go(fuel, qs, es)) == True{} : Bool}:
  match fuel:
    case 0n:
      {==}
    case 1n+f:
      match qs es:
        case Nil{} Nil{}:
          {==}
        case Nil{} _ <> _:
          {==}
        case _ <> _ Nil{}:
          {==}
        case Fold.Query{+key, +idx} <> +qt +e <> +et:
          +eq = Fold.key_eq(key, Fold.item_norm(e))
          +step = Fold.before(key, Fold.item_norm(e)) || eq
          hits_put_ok(env, eq, idx, e,
            Fold.hits.go(f, Bool.pick(List<&2, Fold.Query>, step, qt, Fold.Query{key, idx} <> qt),
              Bool.pick(List<&2, Fold.Item>, step, e <> et, et)),
            and_left(kept_has(env, e), every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, env, et), ee),
            hits_from(env, f, Bool.pick(List<&2, Fold.Query>, step, qt, Fold.Query{key, idx} <> qt),
              Bool.pick(List<&2, Fold.Item>, step, e <> et, et),
              every_pick(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, env, step, e <> et, et, ee,
                and_right(kept_has(env, e), every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, env, et), ee))))

def walk_take_ok(+earlier: List<&2, Fold.Item>, at: Bool, eq: Bool, +l: String,
  +item: Fold.Item, -rest: List<&2, Fold.Verdict>,
  eeq: {Fold.key_eq(Fold.line_key(l), Fold.item_norm(item)) == eq : Bool},
  pi: {Fold.has_norm(Fold.item_norm(item), earlier) == True{} : Bool},
  er: {Fold.gone_ok(earlier, rest) == True{} : Bool})
  -> {Fold.gone_ok(earlier, Fold.verdict(Bool.and(at, eq), l, item) <> rest) == True{} : Bool}:
  match at:
    case False{}:
      er
    case True{}:
      match eq:
        case True{}:
          and_true(Bool.and(Fold.key_eq(Fold.line_key(l), Fold.item_norm(item)),
            Fold.has_norm(Fold.item_norm(item), earlier)), Fold.gone_ok(earlier, rest),
            and_true(Fold.key_eq(Fold.line_key(l), Fold.item_norm(item)),
              Fold.has_norm(Fold.item_norm(item), earlier), eeq, pi), er)
        case False{}:
          er

def walk_ok(+earlier: List<&2, Fold.Item>, lines: List<&2, String>, +i: U32,
  hits: List<&2, Fold.Hit>,
  +eh: {every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, earlier, hits)
    == True{} : Bool})
  -> {Fold.gone_ok(earlier, Fold.walk(lines, i, hits)) == True{} : Bool}:
  match lines hits:
    case Nil{} Nil{}:
      {==}
    case Nil{} _ <> _:
      {==}
    case +l <> +t Nil{}:
      walk_ok(earlier, t, (i + 1 : U32), [], {==})
    case +l <> +t Fold.Hit{+j, +item} <> +hs:
      +at = U32.is_eq(i, j)
      walk_take_ok(earlier, at, Fold.key_eq(Fold.line_key(l), Fold.item_norm(item)), l, item,
        Fold.walk(t, (i + 1 : U32), Bool.pick(List<&2, Fold.Hit>, at, hs, Fold.Hit{j, item} <> hs)),
        {==},
        and_left(Fold.has_norm(Fold.item_norm(item), earlier),
          every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, earlier, hs), eh),
        walk_ok(earlier, t, (i + 1 : U32), Bool.pick(List<&2, Fold.Hit>, at, hs, Fold.Hit{j, item} <> hs),
          every_pick(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, earlier,
            at, hs, Fold.Hit{j, item} <> hs,
            and_right(Fold.has_norm(Fold.item_norm(item), earlier),
              every(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has, earlier, hs), eh),
            eh)))

def scan_ok(+lines: List<&2, String>, +flowed: Bool, +earlier: List<&2, Fold.Item>,
  +ee: {every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, earlier, earlier) == True{} : Bool})
  -> {Fold.gone_ok(earlier, Fold.scan(lines, flowed, earlier)) == True{} : Bool}:
  +qs = Fold.sort(~Fold.Query, ~Fold.query_le, Fold.queries(lines, flowed, 1))
  +es = Fold.sort(~Fold.Item, ~Fold.item_le, earlier)
  +fuel = Nat.add(List.length(&2, Fold.Query, qs), List.length(&2, Fold.Item, es))
  walk_ok(earlier, lines, 1, Fold.sort(~Fold.Hit, ~Fold.hit_le, Fold.hits.go(fuel, qs, es)),
    every_sort(~Fold.Hit, ~List<&2, Fold.Item>, ~hit_has,
      ~Fold.hit_le, earlier, Fold.hits.go(fuel, qs, es),
      hits_from(earlier, fuel, qs, es,
        every_sort(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, ~Fold.item_le, earlier, earlier, ee))))

def bool_cmp_refl(b: Bool) -> {Bool.cmp(b, b) == EQ{} : Cmp}:
  match b:
    case True{}:
      {==}
    case False{}:
      {==}

def word_cmp_refl(n: Nat, w: Word(n)) -> {Word.cmp(n, w, w) == EQ{} : Cmp}:
  match n:
    case 0n:
      {==}
    case 1n+p:
      match w:
        case WCon{+b, +t}:
          %Equal.sym(Cmp, Word.cmp(p, t, t), EQ{}, word_cmp_refl(p, t)) :
            {Word.cmp.fin(b, b, _) == EQ{} : Cmp}
          bool_cmp_refl(b)

def word_cmp_refl_u32(x: U32) -> {U32.cmp(x, x) == EQ{} : Cmp}:
  match x:
    case U32{w}:
      word_cmp_refl(32n, w)

def key_cmp_refl(s: String) -> {Fold.key_cmp.go(s, s, EQ{}) == EQ{} : Cmp}:
  match s:
    case SNil{}:
      {==}
    case SCon{Chr{+x}, +t}:
      %Equal.sym(Cmp, U32.cmp(x, x), EQ{}, word_cmp_refl_u32(x)) :
        {Fold.key_cmp.go(t, t, _) == EQ{} : Cmp}
      key_cmp_refl(t)

def key_eq_refl(+s: String) -> {Fold.key_eq(s, s) == True{} : Bool}:
  %Equal.sym(Cmp, Fold.key_cmp.go(s, s, EQ{}), EQ{}, key_cmp_refl(s)) :
    {Cmp.is_eq(_) == True{} : Bool}
  {==}

def or_true_right(a: Bool) -> {Bool.or(a, True{}) == True{} : Bool}:
  match a:
    case True{}:
      {==}
    case False{}:
      {==}

def has_norm_cons(+key: String, h: Fold.Item, +t: List<&2, Fold.Item>,
  e: {Fold.has_norm(key, t) == True{} : Bool})
  -> {Fold.has_norm(key, h <> t) == True{} : Bool}:
  match h:
    case Fold.Item{+n, _}:
      %Equal.sym(Bool, Fold.has_norm(key, t), True{}, e) :
        {Bool.or(Fold.key_eq(key, n), _) == True{} : Bool}
      or_true_right(Fold.key_eq(key, n))

def kept_has_more(+h: Fold.Item, +earlier: List<&2, Fold.Item>, xs: List<&2, Fold.Item>,
  +e: {every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, earlier, xs) == True{} : Bool})
  -> {every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, h <> earlier, xs) == True{} : Bool}:
  match xs:
    case Nil{}:
      {==}
    case +x <> +t:
      and_true(kept_has(h <> earlier, x),
        every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, h <> earlier, t),
        has_norm_cons(Fold.item_norm(x), h, earlier,
          and_left(kept_has(earlier, x), every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, earlier, t), e)),
        kept_has_more(h, earlier, t,
          and_right(kept_has(earlier, x), every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, earlier, t), e)))

def kept_has_self(xs: List<&2, Fold.Item>)
  -> {every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, xs, xs) == True{} : Bool}:
  match xs:
    case Nil{}:
      {==}
    case Fold.Item{+n, +u} <> +t:
      %Equal.sym(Bool, Fold.key_eq(n, n), True{}, key_eq_refl(n)) :
        {Bool.and(Bool.or(_, Fold.has_norm(n, t)),
          every(~Fold.Item, ~List<&2, Fold.Item>, ~kept_has, Fold.Item{n, u} <> t, t)) == True{} : Bool}
      kept_has_more(Fold.Item{n, u}, t, t, kept_has_self(t))

def elisions_kept_ok(msgs: List<&2, Fold.InMsg>, +earlier: List<&2, Fold.Item>)
  -> {Fold.elisions_kept.go(Fold.steps.go(msgs, earlier), earlier) == True{} : Bool}:
  match msgs:
    case Nil{}:
      {==}
    case Fold.InMsg{+uid, +lines, +flowed} <> +t:
      and_true(Fold.gone_ok(earlier, Fold.scan(lines, flowed, earlier)),
        Fold.elisions_kept.go(
          Fold.steps.go(t, Fold.add_lines(Fold.kept_texts(Fold.scan(lines, flowed, earlier)), uid, earlier)),
          Fold.add_lines(Fold.kept_texts(Fold.scan(lines, flowed, earlier)), uid, earlier)),
        scan_ok(lines, flowed, earlier, kept_has_self(earlier)),
        elisions_kept_ok(t,
          Fold.add_lines(Fold.kept_texts(Fold.scan(lines, flowed, earlier)), uid, earlier)))

def elisions_kept_holds(msgs: List<&2, Fold.InMsg>) -> {Fold.elisions_kept(msgs) == True{} : Bool}:
  elisions_kept_ok(msgs, [])
