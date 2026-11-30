# Direct-child menus and the decoded route through an eligible mailbox tree.

import Base
import ./jev.bend as Jev
import ./json.bend as J

type Prefix is Data:
  Prefix{name: String, delimiter: String}

def Path() -> Data:
  List<&2, Prefix>

type Node is Data:
  Node{prefix: Prefix, here: Bool, paths: List<&2, Path()>}

def subtree_member(+root: String, +delimiter: String, +name: String, d: String) -> Bool:
  String.eq(delimiter, d) && (String.eq(root, name) ||
    (Bool.not(String.is_empty(delimiter)) && String.starts_with(name, root ++ delimiter)))

def prefixes(parts: List<&2, String>, +delimiter: String, +prefix: String) -> Path():
  match parts:
    case Nil{}:
      []
    case part <> rest:
      +name = prefix ++ part
      Prefix{name, delimiter} <> prefixes(rest, delimiter, name ++ delimiter)

def from_within(+root: String, path: Path()) -> Path():
  match path:
    case Nil{}:
      []
    case Prefix{+name, delim} <> +rest:
      Bool.pick(Path(), String.eq(root, name), Prefix{name, delim} <> rest,
        from_within(root, rest))

def has_here(paths: List<&2, Path()>) -> Bool:
  match paths:
    case Nil{}:
      False{}
    case Nil{} <> _:
      True{}
    case _ <> rest:
      has_here(rest)

def path_head(path: Path()) -> Prefix:
  match path:
    case Nil{}:
      Prefix{"", ""}
    case h <> _:
      h

def nonempty_path(path: Path()) -> Bool:
  Bool.not(List.is_empty(&2, Prefix, path))

# Paths are sorted by their next prefix and grouped without comparing any
# later prefix. An empty tail witnesses that the child is selectable.
def prefix_order(a: Prefix, b: Prefix) -> Bool:
  Prefix{+name, d} = a
  Prefix{+other, e} = b
  Bool.pick(Bool, String.eq(name, other), String.is_le(d, e), String.is_le(name, other))

def child_matches(paths: List<&2, Path()>, prefix: Prefix) -> Bool:
  match paths:
    case (Prefix{+name, d} <> _) <> _:
      Prefix{+root, delim} = prefix
      String.eq(root, name) && subtree_member(root, delim, name, d)
    case _:
      False{}

type Partition is Data:
  Partition{tails: List<&2, Path()>, remaining: List<&2, Path()>}

def take_child(+paths: List<&2, Path()>, same: Bool, +prefix: Prefix, tails: List<&2, Path()>)
  -> Partition:
  match paths same:
    case Con{Con{_, tail}, +rest} True{}:
      take_child(rest, child_matches(rest, prefix), prefix, tail <> tails)
    case _ _:
      Partition{tails, paths}

def tail_node(prefix: Prefix, p: Partition) -> Node:
  Partition{+paths, _} = p
  Node{prefix, has_here(paths), paths}

def partition_rest(p: Partition) -> List<&2, Path()>:
  Partition{_, rest} = p
  rest

def group_children(fuel: Nat, paths: List<&2, Path()>) -> List<&2, Node>:
  match fuel paths:
    case 0n _:
      []
    case 1n+left Con{Con{+head, tail}, +rest}:
      +taken = take_child(rest, child_matches(rest, head), head, [tail])
      tail_node(head, taken) <> group_children(left, partition_rest(taken))
    case 1n+left _:
      []

def children(node: Node) -> List<&2, Node>:
  Node{_, _, paths} = node
  +nonempty = List.filter(~Path(), ~nonempty_path, paths)
  sorted = List.sort(~Path(), ~(a => b => prefix_order(path_head(a), path_head(b))), nonempty)
  group_children(List.length(&2, Path(), nonempty), sorted)

type Destination is Data:
  Child{node: Node}
  Here{folder: String}
  NoFit{}

type Option is Data:
  Option{key: String, description: String, destination: Destination}

def child_options(nodes: List<&2, Node>, +index: U32) -> List<&2, Option>:
  match nodes:
    case Nil{}:
      []
    case Node{Prefix{+name, delim}, selectable, paths} <> rest:
      Option{U32.show(index), name, Child{Node{Prefix{name, delim}, selectable, paths}}} <>
        child_options(rest, (index + 1 : U32))

def options(+node: Node) -> List<&2, Option>:
  Node{Prefix{name, _}, here, _} = node
  List.append(&2, Option, child_options(children(node), 1),
    List.filter.put(Option, Option{"here", name, Here{name}},
      [Option{"none", "No folder at this level fits the email", NoFit{}}], here))

def criteria(os: List<&2, Option>) -> List<&2, J.Json>:
  match os:
    case Nil{}:
      []
    case Option{key, description, _} <> rest:
      J.kv(key, J.str(description)) <> criteria(rest)

def question_name(index: U32) -> String:
  "folder_level_" ++ U32.show(index)

def questions(strict: Jev.Strictness, +uid: U32, +index: U32, os: List<&2, Option>)
  -> List<&2, J.Json>:
  +choices = criteria(os)
  +name = question_name(index)
  +email : Jev.QuestionEmail = Jev.QuestionEmail{uid, 0}
  +prompt = "Which branch of this mailbox tree fits the email? Choose here when the current folder " ++
    "is the best fit, or none when no listed option fits."
  Jev.choice(email, name, prompt, choices) <>
    List.filter.put(J.Json,
      Jev.choice(email, name ++ "_rev", prompt, List.reverse(&2, J.Json, choices)), [],
      Jev.category_agreement_enabled(strict))

type Weighted is Data:
  Weighted{option: Option, probability: U32}

def weights.put(p: Maybe<&2, U32>, option: Option, rest: Maybe<&2, List<&2, Weighted>>)
  -> Maybe<&2, List<&2, Weighted>>:
  match p rest:
    case Some{n} Some{ws}:
      Some{Weighted{option, n} <> ws}
    case _ _:
      None{}

def weights(os: List<&2, Option>, +probs: J.Json) -> Maybe<&2, List<&2, Weighted>>:
  match os:
    case Nil{}:
      Some{[]}
    case Option{+key, description, dest} <> rest:
      weights.put(J.as_u32(J.get(probs, key)), Option{key, description, dest},
        weights(rest, probs))

def weight_before(a: Weighted, b: Weighted) -> Bool:
  Weighted{_, first} = a
  Weighted{_, second} = b
  U32.is_le(second, first)

def weight_head(ws: List<&2, Weighted>) -> U32:
  match ws:
    case Nil{}:
      0
    case Weighted{_, p} <> _:
      p

def distribution.put(decoded: Maybe<&2, List<&2, Weighted>>) -> List<&2, Weighted>:
  match decoded:
    case None{}:
      []
    case Some{ws}:
      List.sort(~Weighted, ~weight_before, ws)

def distribution.of(p: Maybe<&2, Jev.Distribution>, os: List<&2, Option>)
  -> List<&2, Weighted>:
  match p:
    case Some{Jev.Distribution{_, ps}}:
      distribution.put(weights(os, ps))
    case None{}:
      []

def distribution(+reply: J.Json, +os: List<&2, Option>) -> List<&2, Weighted>:
  distribution.of(Jev.probability_distribution.of(Jev.is_type(reply, "choice"),
    J.get(reply, "probabilities"), List.length(&2, Option, os)), os)

def clear_pick.put(conf: Maybe<&2, U32>, pick: Maybe<&2, String>, strict: Jev.Strictness,
  ws: List<&2, Weighted>) -> Bool:
  match conf pick ws:
    case Some{p} Some{key} Weighted{Option{top, _, _}, +prob} <> rest:
      String.eq(key, top) && Jev.is_high(Jev.category_band(strict, p)) &&
        U32.is_gt(prob, 700) && U32.is_ge(prob, (weight_head(rest) + 150 : U32))
    case _ _ _:
      False{}

def clear_pick(+reply: J.Json, strict: Jev.Strictness, ws: List<&2, Weighted>) -> Bool:
  clear_pick.put(Jev.confidence_thousandths(J.get(reply, "confidence")),
    J.as_str(J.get(reply, "choice")), strict, ws)

def same_pick(a: Maybe<&2, String>, b: Maybe<&2, String>) -> Bool:
  match a b:
    case Some{x} Some{y}:
      String.eq(x, y)
    case _ _:
      False{}

def agreed(strict: Jev.Strictness, +forward: J.Json, +reverse: J.Json, os: List<&2, Option>) -> Bool:
  match strict:
    case Jev.DefaultStrictness{}:
      True{}
    case Jev.Strict{}:
      same_pick(J.as_str(J.get(forward, "choice")), J.as_str(J.get(reverse, "choice"))) &&
        clear_pick(reverse, Jev.Strict{}, distribution(reverse, os))

type Route is Data:
  Route{next: Maybe<&2, Node>, folder: Maybe<&2, String>}

def advance(dest: Destination, previous: Maybe<&2, String>) -> Route:
  match dest:
    case Child{Node{Prefix{+name, delim}, +here, +paths}}:
      fallback = Bool.pick(Maybe<&2, String>, here, Some{name}, previous)
      next = Bool.pick(Maybe<&2, Node>, List.any(~&2, ~Path(), ~nonempty_path, paths),
        Some{Node{Prefix{name, delim}, here, paths}}, None{})
      Route{next, fallback}
    case Here{folder}:
      Route{None{}, Some{folder}}
    case NoFit{}:
      Route{None{}, None{}}

def expand.clear(ok: Bool, ws: List<&2, Weighted>, fallback: Maybe<&2, String>) -> Route:
  match ok ws:
    case True{} Weighted{Option{_, _, dest}, _} <> _:
      advance(dest, fallback)
    case _ _:
      Route{None{}, fallback}

def expand(+forward: J.Json, reverse: J.Json, +strict: Jev.Strictness,
  +os: List<&2, Option>, fallback: Maybe<&2, String>) -> Route:
  +ws = distribution(forward, os)
  expand.clear(clear_pick(forward, strict, ws) && agreed(strict, forward, reverse, os), ws, fallback)

def winner(route: Route) -> Maybe<&2, String>:
  match route:
    case Route{None{}, folder}:
      folder
    case _:
      None{}

type Menu is Data:
  Menu{options: List<&2, Option>, fallback: Maybe<&2, String>}

def menu(route: Route) -> Maybe<&2, Menu>:
  match route:
    case Route{Some{node}, fallback}:
      Some{Menu{options(node), fallback}}
    case Route{None{}, _}:
      None{}

def menu_fits(m: Menu) -> Bool:
  Menu{os, _} = m
  Nat.is_le(List.length(&2, Option, os), 255n)

def level_questions(m: Menu, strict: Jev.Strictness, uid: U32) -> List<&2, J.Json>:
  Menu{os, _} = m
  questions(strict, uid, 0, os)

def level_route(m: Menu, strict: Jev.Strictness, +uid: U32, +answers: J.Json) -> Route:
  Menu{os, fallback} = m
  +qid = question_name(0)
  expand(Jev.answer(answers, uid, qid), Jev.answer(answers, uid, qid ++ "_rev"), strict, os, fallback)

def root(paths: List<&2, Path()>) -> Route:
  match paths:
    case Nil{}:
      Route{None{}, None{}}
    case head <> rest:
      Route{Some{Node{Prefix{"", ""}, False{}, head <> rest}}, None{}}
