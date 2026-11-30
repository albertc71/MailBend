import Base
import ./jev.bend as Jev
import ./json.bend as J

# A path contains exact mailbox prefixes, so a dot in a slash-delimited
# name cannot masquerade as a level in a dot-delimited hierarchy.
def Path() -> Data:
  List<&2, String>

type Node is Data:
  Node{name: String, here: Bool, paths: List<&2, Path()>}

def prefixes(parts: List<&2, String>, +delimiter: String, +prefix: String) -> Path():
  match parts:
    case Nil{}:
      []
    case part <> rest:
      +name = prefix ++ part
      name <> prefixes(rest, delimiter, name ++ delimiter)

def from_within(+root: String, path: Path()) -> Path():
  match path:
    case Nil{}:
      []
    case +name <> +rest:
      Bool.pick(Path(), String.eq(root, name), name <> rest, from_within(root, rest))

def has_here(paths: List<&2, Path()>) -> Bool:
  match paths:
    case Nil{}:
      False{}
    case Nil{} <> _:
      True{}
    case _ <> rest:
      has_here(rest)

def path_head(path: Path()) -> String:
  match path:
    case Nil{}:
      ""
    case h <> _:
      h

def nonempty_path(path: Path()) -> Bool:
  Bool.not(List.is_empty(&2, String, path))

# Paths are sorted by their next prefix and grouped without comparing any
# later prefix. An empty tail witnesses that the child is selectable.
def child_matches(paths: List<&2, Path()>, name: String) -> Bool:
  match paths:
    case (head <> _) <> _:
      String.eq(head, name)
    case _:
      False{}

type Partition is Data:
  Partition{tails: List<&2, Path()>, remaining: List<&2, Path()>}

def take_child(+paths: List<&2, Path()>, same: Bool, +name: String, tails: List<&2, Path()>)
  -> Partition:
  match paths same:
    case Con{Con{_, tail}, +rest} True{}:
      take_child(rest, child_matches(rest, name), name, tail <> tails)
    case _ _:
      Partition{tails, paths}

def tail_node(name: String, p: Partition) -> Node:
  Partition{+paths, _} = p
  Node{name, has_here(paths), paths}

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
  sorted = List.sort(~Path(), ~(a => b => String.is_le(path_head(a), path_head(b))), nonempty)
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
    case Node{+name, selectable, paths} <> rest:
      Option{U32.show(index), name, Child{Node{name, selectable, paths}}} <>
        child_options(rest, (index + 1 : U32))

def options(+node: Node) -> List<&2, Option>:
  Node{+name, here, _} = node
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
      weights.put(Jev.confidence_thousandths(J.get(probs, key)), Option{key, description, dest},
        weights(rest, probs))

def weight_before(a: Weighted, b: Weighted) -> Bool:
  Weighted{_, first} = a
  Weighted{_, second} = b
  U32.is_le(second, first)

def weight_sum(ws: List<&2, Weighted>) -> U32:
  match ws:
    case Nil{}:
      0
    case Weighted{_, p} <> rest:
      (p + weight_sum(rest) : U32)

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
    case Some{+ws}:
      +total = weight_sum(ws)
      n = U32.from_nat(List.length(&2, Weighted, ws))
      Bool.pick(List<&2, Weighted>, U32.is_le(total, 1000) && U32.is_ge((total + n : U32), 1000),
        List.sort(~Weighted, ~weight_before, ws), [])

def distribution.of(ok: Bool, probs: Maybe<&2, J.Json>, +os: List<&2, Option>)
  -> List<&2, Weighted>:
  match ok probs:
    case True{} Some{J.JObj{+items}}:
      count_ok = Nat.is_eq(List.length(&2, String, Jev.member_names(items)), List.length(&2, Option, os))
      Bool.pick(List<&2, Weighted>, count_ok, distribution.put(weights(os, J.JObj{items})), [])
    case _ _:
      []

def distribution(+reply: J.Json, os: List<&2, Option>) -> List<&2, Weighted>:
  distribution.of(Jev.is_type(reply, "choice"), J.get(reply, "probabilities"), os)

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

# A weak alternative can be retained for comparison but never becomes a
# destination. A qualified route remembers its deepest selectable node.
type Route is Data:
  Route{next: Maybe<&2, Node>, fallback: Maybe<&2, String>, quality: U32, qualified: Bool}

def advance(dest: Destination, +previous: Maybe<&2, String>, +quality: U32, +qualified: Bool)
  -> Route:
  match dest:
    case Child{Node{+name, +here, +paths}}:
      +fallback = Bool.pick(Maybe<&2, String>, qualified && here, Some{name}, previous)
      next = Bool.pick(Maybe<&2, Node>, List.any(~&2, ~Path(), ~nonempty_path, paths),
        Some{Node{name, here, paths}}, None{})
      Route{next, fallback, quality, qualified}
    case Here{folder}:
      Route{None{}, Bool.pick(Maybe<&2, String>, qualified, Some{folder}, previous), quality, qualified}
    case NoFit{}:
      Route{None{}, previous, quality, qualified}

def second_route(ws: List<&2, Weighted>, quality: U32) -> List<&2, Route>:
  match ws:
    case Weighted{Option{_, _, dest}, +p} <> _:
      List.filter.put(Route, advance(dest, None{}, U32.min(quality, p), False{}), [], U32.is_gt(p, 0))
    case Nil{}:
      []

def expand.clear(ok: Bool, ws: List<&2, Weighted>, route: Route) -> List<&2, Route>:
  match ok ws route:
    case True{} Con{Weighted{Option{_, _, dest}, p}, rest} Route{_, fallback, +quality, qualified}:
      advance(dest, fallback, U32.min(quality, p), qualified) <> second_route(rest, quality)
    case _ _ Route{_, fallback, quality, qualified}:
      [Route{None{}, fallback, quality, qualified}]

def expand(+forward: J.Json, reverse: J.Json, +strict: Jev.Strictness,
  +os: List<&2, Option>, route: Route) -> List<&2, Route>:
  +ws = distribution(forward, os)
  expand.clear(clear_pick(forward, strict, ws) && agreed(strict, forward, reverse, os), ws, route)

def route_before(a: Route, b: Route) -> Bool:
  Route{_, _, x, _} = a
  Route{_, _, y, _} = b
  U32.is_ge(x, y)

def beam(routes: List<&2, Route>) -> List<&2, Route>:
  List.take(&2, Route, List.sort(~Route, ~route_before, routes), 2n)

def winner(routes: List<&2, Route>) -> Maybe<&2, String>:
  match routes:
    case Route{_, fallback, _, True{}} <> _:
      fallback
    case _:
      None{}

type Menu is Data:
  Menu{index: U32, options: List<&2, Option>, route: Route}

def menus(routes: List<&2, Route>, +index: U32) -> List<&2, Menu>:
  match routes:
    case Nil{}:
      []
    case Route{None{}, _, _, _} <> rest:
      menus(rest, index)
    case Route{Some{+node}, fallback, quality, qualified} <> rest:
      Menu{index, options(node), Route{Some{node}, fallback, quality, qualified}} <>
        menus(rest, (index + 1 : U32))

def finished(routes: List<&2, Route>) -> List<&2, Route>:
  match routes:
    case Nil{}:
      []
    case Route{None{}, fallback, q, pass} <> rest:
      Route{None{}, fallback, q, pass} <> finished(rest)
    case _ <> rest:
      finished(rest)

def menu_fits(m: Menu) -> Bool:
  Menu{_, os, _} = m
  Nat.is_le(List.length(&2, Option, os), 255n)

def level_questions(ms: List<&2, Menu>, +strict: Jev.Strictness, +uid: U32) -> List<&2, J.Json>:
  match ms:
    case Nil{}:
      []
    case Menu{idx, os, _} <> rest:
      List.append(&2, J.Json, questions(strict, uid, idx, os), level_questions(rest, strict, uid))

def level_routes(ms: List<&2, Menu>, +strict: Jev.Strictness, +uid: U32, +answers: J.Json)
  -> List<&2, Route>:
  match ms:
    case Nil{}:
      []
    case Menu{idx, os, route} <> rest:
      +qid = question_name(idx)
      List.append(&2, Route, expand(Jev.answer(answers, uid, qid),
        Jev.answer(answers, uid, qid ++ "_rev"), strict, os, route),
        level_routes(rest, strict, uid, answers))

def root(paths: List<&2, Path()>) -> List<&2, Route>:
  match paths:
    case Nil{}:
      []
    case head <> rest:
      [Route{Some{Node{"", False{}, head <> rest}}, None{}, 1000, True{}}]
