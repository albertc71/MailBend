# Differential tests for the filing destination and triage source guards.

import Base
import ../../src/filing-tree.bend as Tree
import ../../src/imap.bend as I
import ../../src/jev.bend as Jev
import ../../src/json.bend as J
import ../../src/tools.bend as T

def aliases() -> List<&2, String>:
  ["Draft eBox", "Bin", "Outgoing eMail", "Spam", "#shared.Archive"]

def roots() -> List<&2, String>:
  List.append(&2, String,
    ["To Delete", "Drafts", "Trash", "Deleted Messages", "Sent", "Sent Messages", "Junk", "Archive"],
    aliases())

def folder(name: String, delim: String) -> I.Folder:
  I.Folder{name, delim, []}

# Reference rule: split each row using its own delimiter. Compare reserved
# root segments case-insensitively and retain the original delimiter tokens.
# An unlisted root is split with the candidate's delimiter. Each proper
# prefix can name a LIST parent, whose own delimiter governs the next step.
# A parent that is a reserved root may be found by folding its segments.
def split(delim: String, name: String) -> List<&2, String>:
  match delim:
    case SCon{ch, SNil{}}:
      String.split(name, ch)
    case _:
      [name]

def folded_prefix(root: List<&2, String>, path: List<&2, String>) -> Bool:
  match root path:
    case Nil{} _:
      True{}
    case r <> more p <> tail:
      String.eq(String.to_lower(r), String.to_lower(p)) && folded_prefix(more, tail)
    case _ _:
      False{}

def named(+name: String, rows: List<&2, I.Folder>, +fold: Bool) -> List<&2, I.Folder>:
  match rows:
    case Nil{}:
      []
    case +row <> rest:
      I.Folder{+actual, _, _} = row
      eq = Bool.pick(Bool, fold, String.eq(String.to_lower(actual), String.to_lower(name)),
        String.eq(actual, name))
      List.filter.put(I.Folder, row, named(name, rest, fold), eq)

def same_folded(a: String, b: String) -> Bool:
  String.eq(String.to_lower(a), String.to_lower(b))

def oracle.listed(rows: List<&2, I.Folder>, +parts: List<&2, String>) -> Bool:
  match rows:
    case Nil{}:
      False{}
    case I.Folder{name, d, _} <> rest:
      folded_prefix(split(d, name), parts) || oracle.listed(rest, parts)

def oracle.root(name: String, d: String, matches: List<&2, I.Folder>, parts: List<&2, String>) -> Bool:
  match matches:
    case Nil{}:
      folded_prefix(split(d, name), parts)
    case _ <> _:
      oracle.listed(matches, parts)

def oracle.direct(+rows: List<&2, I.Folder>, +d: String, +parts: List<&2, String>,
  names: List<&2, String>) -> Bool:
  match names:
    case Nil{}:
      False{}
    case +r <> rest:
      oracle.root(r, d, named(r, rows, True{}), parts) || oracle.direct(rows, d, parts, rest)

def oracle.parent(+path: String, +delimiter: String, row: I.Folder) -> Bool:
  I.Folder{+name, +parent_delim, _} = row
  +prefix = String.take(path, String.length(name))
  root = List.contains(~String, ~same_folded, roots(), name)
  +parent_parts = split(parent_delim, name)
  +prefix_parts = split(parent_delim, prefix)
  Bool.not(String.is_empty(delimiter)) && String.starts_with(path, prefix ++ delimiter) &&
    (String.eq(prefix, name) ||
      (root && folded_prefix(parent_parts, prefix_parts) && folded_prefix(prefix_parts, parent_parts)))

def oracle.has_parent(+name: String, +d: String, reserved: List<&2, I.Folder>) -> Bool:
  match reserved:
    case Nil{}:
      False{}
    case row <> rest:
      oracle.parent(name, d, row) || oracle.has_parent(name, d, rest)

def oracle.pass(+rows: List<&2, I.Folder>, +reserved: List<&2, I.Folder>,
  remaining: List<&2, I.Folder>) -> List<&2, I.Folder>:
  match remaining:
    case Nil{}:
      []
    case +row <> rest:
      I.Folder{+name, +d, _} = row
      found = oracle.direct(rows, d, split(d, name), roots()) || oracle.has_parent(name, d, reserved)
      List.filter.put(I.Folder, row, oracle.pass(rows, reserved, rest), found)

# Mark direct matches, then spread the mark to children. Each iteration can
# traverse one LIST parent, so the row count suffices for every possible chain.
def oracle.close(fuel: Nat, +rows: List<&2, I.Folder>, reserved: List<&2, I.Folder>) ->
  List<&2, I.Folder>:
  match fuel:
    case 0n:
      reserved
    case 1n+rest:
      oracle.close(rest, rows, oracle.pass(rows, reserved, rows))

# Main folds the entire mailbox name and uses the account-wide delimiter.
def legacy(+name: String, +d: String, root: String) -> Bool:
  +r = String.to_lower(root)
  String.eq(name, r) || (Bool.not(String.is_empty(d)) && String.starts_with(name, r ++ d))

def legacy_any(+name: String, +d: String, names: List<&2, String>) -> Bool:
  match names:
    case Nil{}:
      False{}
    case r <> rest:
      legacy(name, d, r) || legacy_any(name, d, rest)

def same_row(a: I.Folder, b: I.Folder) -> Bool:
  I.Folder{an, ad, _} = a
  I.Folder{bn, bd, _} = b
  String.eq(an, bn) && String.eq(ad, bd)

def mailbox_check(reserved_rows: List<&2, I.Folder>, +eligible: List<&2, String>,
  destinations: List<&2, String>, +g: T.Guard,
  +d: String, +row: I.Folder) -> String:
  I.Folder{+name, +row_delim, _} = row
  +lower = String.to_lower(name)
  +reserved = List.contains(~I.Folder, ~same_row, reserved_rows, row)
  +filing = reserved || String.eq(lower, "inbox") || legacy_any(lower, d, roots())
  +triage = reserved || legacy(lower, d, "To Delete")
  +excluded = Bool.not(List.contains(~String, ~String.eq, eligible, name))
  +tree_excluded = Bool.not(List.contains(~String, ~String.eq, destinations, name))
  +refused = Bool.not(String.is_empty(T.source_review_problem(g, name)))
  Bool.pick(String, String.eq(Bool.show(excluded), Bool.show(filing)) &&
    String.eq(Bool.show(tree_excluded), Bool.show(filing)) &&
    String.eq(Bool.show(refused), Bool.show(triage)), "",
    name ++ " [" ++ row_delim ++ "] expected " ++ Bool.show(filing) ++ "/" ++ Bool.show(triage) ++
      " got " ++ Bool.show(excluded) ++ "/" ++ Bool.show(refused) ++
      " hierarchy excluded=" ++ Bool.show(tree_excluded))

def check_rows(+reserved: List<&2, I.Folder>, +eligible: List<&2, String>,
  +destinations: List<&2, String>, +g: T.Guard,
  +d: String, remaining: List<&2, I.Folder>) -> List<&2, String>:
  match remaining:
    case Nil{}:
      []
    case row <> rest:
      mailbox_check(reserved, eligible, destinations, g, d, row) <>
        check_rows(reserved, eligible, destinations, g, d, rest)

def walk_options(fuel: Nat, opts: List<&2, Tree.Option>) -> List<&2, String>:
  match fuel opts:
    case 1n+left Con{Tree.Option{_, _, Tree.Child{node}}, rest}:
      walk_options(left, List.append(&2, Tree.Option, Tree.options(node), rest))
    case 1n+left Con{Tree.Option{_, _, Tree.Here{folder}}, rest}:
      folder <> walk_options(left, rest)
    case 1n+left Con{_, rest}:
      walk_options(left, rest)
    case _ _:
      []

def test_guard(rows: List<&2, I.Folder>) -> T.Guard:
  T.guard_of(rows, Some{"Draft eBox"}, Some{"Bin"}, Some{"Outgoing eMail"}, Some{"Spam"},
    Some{"#shared.Archive"})

def checks(+rows: List<&2, I.Folder>) -> List<&2, String>:
  +g = test_guard(rows)
  reserved = oracle.close(List.length(&2, I.Folder, rows), rows, [])
  root : Tree.Node = Tree.Node{Tree.Prefix{"", ""}, False{}, T.hierarchy_paths(g, None{}, T.guard_paths(g))}
  check_rows(reserved, T.categories(g), walk_options(128n, Tree.options(root)), g, T.delim_of(rows), rows)

def delims() -> List<&2, String>:
  ["/", ".", " ", "e", "X", ""]

def child(+parent: String, +d: String, leaf: String) -> String:
  parent ++ Bool.pick(String, String.is_empty(d), ".", d) ++ leaf

def generated_rows(
  root: String, +listed: String, +first: String, +second: String, root_delim: String
) -> List<&2, I.Folder>:
  +sub = child(root, first, "Pending")
  base : List<&2, I.Folder> = [
    folder("INBOX", first), folder("Work", "/"), folder("#shared.Archive.OtherNamespace", "/"),
    folder(sub, first), folder(child(sub, second, "Leaf"), second)]
  List.filter.put(I.Folder, folder(listed, root_delim), base, Bool.not(String.is_empty(listed)))

def with_second(+root: String, +first: String, ds: List<&2, String>) -> List<&2, List<&2, I.Folder>>:
  match ds:
    case Nil{}:
      []
    case +d <> rest:
      +lower = String.to_lower(root)
      generated_rows(root, "", first, d, d) <>
      generated_rows(root, root, first, d, d) <>
      generated_rows(root, lower, first, d, d) <>
      generated_rows(lower, "", first, d, d) <>
      generated_rows(lower, root, first, d, d) <>
      generated_rows(lower, lower, first, d, d) <>
      with_second(root, first, rest)

def with_first(+root: String, ds: List<&2, String>) -> List<&2, List<&2, I.Folder>>:
  match ds:
    case Nil{}:
      []
    case d <> rest:
      List.append(&2, List<&2, I.Folder>, with_second(root, d, delims()), with_first(root, rest))

def table(names: List<&2, String>) -> List<&2, List<&2, I.Folder>>:
  match names:
    case Nil{}:
      []
    case +n <> rest:
      generated_rows(n, n, "/", ".", " ") <>
      List.append(&2, List<&2, I.Folder>, with_first(n, delims()), table(rest))

def regressions() -> List<&2, List<&2, I.Folder>>:
  [
    [folder("INBOX", "/"), folder("SenteX", "e")],
    [folder("INBOX", "/"), folder("Deleted Messages X", " ")],
    [folder("INBOX", "/"), folder("To Delete Pending", " ")],
    [folder("INBOX", "/"), folder("To Delete", "/"), folder("to delete.Pending", ".")],
    [folder("INBOX", "/"), folder("To Delete/Flat", "")],
    [folder("INBOX", "/"), folder("#shared.Archive", "."), folder("#shared.Archive.2026", "."),
      folder("#shared.Archive.OtherNamespace", "/")]
  ]

def check_table(rows: List<&2, List<&2, I.Folder>>) -> List<&2, String>:
  match rows:
    case Nil{}:
      []
    case fs <> rest:
      List.append(&2, String, checks(fs), check_table(rest))

def failures(results: List<&2, String>) -> List<&2, String>:
  match results:
    case Nil{}:
      []
    case +s <> rest:
      List.filter.put(String, s, failures(rest), Bool.not(String.is_empty(s)))

def show_checks(+results: List<&2, String>) -> IO(Unit):
  do IO<Unit>:
    IO.print(Nat.show(List.length(&2, String, results)) ++ " mailbox comparisons")
    IO.print(String.join(failures(results), "\n"))

def same_destination(a: Maybe<&2, String>, b: Maybe<&2, String>) -> Bool:
  match a b:
    case Some{x} Some{y}:
      String.eq(x, y)
    case None{} None{}:
      True{}
    case _ _:
      False{}

def choice_probabilities(+key: String, options: List<&2, Tree.Option>) -> List<&2, J.Json>:
  match options:
    case Nil{}:
      []
    case Tree.Option{+k, _, _} <> rest:
      J.kv(k, J.num(Bool.pick(U32, String.eq(k, key), 1, 0))) <> choice_probabilities(key, rest)

def route_choice(+menu: Tree.Menu, +key: String, confidence: String) -> Tree.Route:
  Tree.Menu{options, _} = menu
  +reply = J.obj([J.kv("type", J.str("choice")), J.kv("choice", J.str(key)),
    J.kv("confidence", J.JNum{confidence}), J.kv("probabilities", J.obj(choice_probabilities(key, options)))])
  Tree.level_route(menu, Jev.Strict{}, 7, J.obj([
    J.kv("u7_folder_level_0", reply), J.kv("u7_folder_level_0_rev", reply)]))

def route_ancestors(+name: String, +delim: String, picks: List<&2, Tree.Prefix>) -> Bool:
  match picks:
    case Nil{}:
      True{}
    case Tree.Prefix{+root, +d} <> rest:
      (T.subtree_member(Some{T.CategoryRoot{root, d}}, name, delim) ||
        T.subtree_member(Some{T.CategoryRoot{name, delim}}, root, d)) && route_ancestors(name, delim, rest)

def eligible_prefix(+name: String, +delim: String, eligible: List<&2, I.Folder>) -> Bool:
  match eligible:
    case Nil{}:
      False{}
    case I.Folder{n, d, _} <> rest:
      (String.eq(n, name) && String.eq(d, delim)) || eligible_prefix(name, delim, rest)

def route_fallback(+picks: List<&2, Tree.Prefix>, scan: List<&2, Tree.Prefix>, +eligible: List<&2, I.Folder>)
  -> Maybe<&2, String>:
  match scan:
    case Nil{}:
      None{}
    case Tree.Prefix{+name, +d} <> rest:
      Bool.pick(Maybe<&2, String>, eligible_prefix(name, d, eligible) && route_ancestors(name, d, picks),
        Some{name}, route_fallback(picks, rest, eligible))

type RouteCell is Data:
  RouteCell{route: Tree.Route, picks: List<&2, Tree.Prefix>}

def route_cells(options: List<&2, Tree.Option>, +menu: Tree.Menu, +picks: List<&2, Tree.Prefix>,
  tail: List<&2, RouteCell>) -> List<&2, RouteCell>:
  match options:
    case Nil{}:
      tail
    case Tree.Option{key, _, Tree.Child{Tree.Node{prefix, _, _}}} <> rest:
      RouteCell{route_choice(menu, key, "0.95"), prefix <> picks} <> route_cells(rest, menu, picks, tail)
    case _ <> rest:
      route_cells(rest, menu, picks, tail)

def check_here(options: List<&2, Tree.Option>, +menu: Tree.Menu, +picks: List<&2, Tree.Prefix>,
  +eligible: List<&2, I.Folder>) -> Bool:
  match options:
    case Nil{}:
      True{}
    case Tree.Option{key, _, Tree.Here{+folder}} <> rest:
      same_destination(Tree.winner(route_choice(menu, key, "0.95")), Some{folder}) &&
        same_destination(Some{folder}, route_fallback(picks, picks, eligible)) &&
        check_here(rest, menu, picks, eligible)
    case _ <> rest:
      check_here(rest, menu, picks, eligible)

def route_check(menu: Maybe<&2, Tree.Menu>, route: Tree.Route,
  +picks: List<&2, Tree.Prefix>, +eligible: List<&2, I.Folder>) -> Bool:
  match menu:
    case None{}:
      same_destination(Tree.winner(route), route_fallback(picks, picks, eligible))
    case Some{+m}:
      Tree.Menu{options, _} = m
      same_destination(Tree.winner(route_choice(m, "none", "0.95")), None{}) &&
        same_destination(Tree.winner(route_choice(m, "none", "0.50")),
          route_fallback(picks, picks, eligible)) &&
        check_here(options, m, picks, eligible)

def next_route_cells(menu: Maybe<&2, Tree.Menu>, picks: List<&2, Tree.Prefix>,
  rest: List<&2, RouteCell>) -> List<&2, RouteCell>:
  match menu:
    case None{}:
      rest
    case Some{+m}:
      Tree.Menu{options, _} = m
      route_cells(options, m, picks, rest)

def check_routes(fuel: Nat, cells: List<&2, RouteCell>, +eligible: List<&2, I.Folder>) -> Bool:
  match fuel cells:
    case 1n+left RouteCell{+route, +picks} <> rest:
      +menu = Tree.menu(route)
      route_check(menu, route, picks, eligible) &&
        check_routes(left, next_route_cells(menu, picks, rest), eligible)
    case _ Nil{}:
      True{}
    case _ _:
      False{}

def route_table.case(+listed: String, +branch: String) -> Bool:
  parents : List<&2, I.Folder> = [folder("Work", listed), folder("Side", branch)]
  +middle = "Work" ++ branch ++ "Mid"
  eligible : List<&2, I.Folder> = [folder(middle ++ branch ++ "Tip", branch),
    folder(middle ++ branch ++ "End", branch)]
  +rows = List.append(&2, I.Folder, parents, eligible)
  +g = test_guard(rows)
  start = Tree.root(T.hierarchy_paths(g, None{}, T.guard_paths(g)))
  check_routes(24n, [RouteCell{start, []}], rows)

def route_table.row(+listed: String, branches: List<&2, String>) -> Bool:
  match branches:
    case Nil{}:
      True{}
    case d <> rest:
      route_table.case(listed, d) && route_table.row(listed, rest)

def route_table(listed: List<&2, String>) -> Bool:
  match listed:
    case Nil{}:
      True{}
    case d <> rest:
      route_table.row(d, ["/", ".", " ", "e", "X"]) && route_table(rest)

def show_guards(root: I.Folder, +candidate: I.Folder) -> IO(Unit):
  I.Folder{+name, _, _} = candidate
  +g = test_guard([folder("INBOX", "/"), root, candidate])
  offered = List.contains(~String, ~String.eq, T.categories(g), name)
  allowed = String.is_empty(T.source_review_problem(g, name))
  IO.print(name ++ " offered=" ++ Bool.show(offered) ++ " allowed=" ++ Bool.show(allowed))

def main() -> IO(Unit):
  do IO<Unit>:
    show_guards(folder("Sent", "e"), folder("SEnteQ", "e"))
    show_guards(folder("Sent", "e"), folder("SEnt.Q", "."))
    show_guards(folder("Sent", "e"), folder("SEnt Q", " "))
    show_guards(folder("#shared.Archive", "."), folder("#SHARED.ARCHIVE Q", " "))
    show_guards(folder("Deleted Messages", " "), folder("DELETED MESSAGES.Q", "."))
    show_checks(check_table(regressions()))
    show_checks(check_table(table(roots())))
    IO.print("Route oracle: " ++ Bool.show(route_table(delims())))

#|SEnteQ offered=True allowed=True
#|SEnt.Q offered=True allowed=True
#|SEnt Q offered=True allowed=True
#|#SHARED.ARCHIVE Q offered=False allowed=False
#|DELETED MESSAGES.Q offered=False allowed=False
#|15 mailbox comparisons
#|
#|15990 mailbox comparisons
#|
#|Route oracle: True
