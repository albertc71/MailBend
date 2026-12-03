import Base
import ../../src/codec.bend as C
import ../../src/imap.bend as I
import ../../src/jev.bend as Jev
import ../../src/phishing-screen.bend as Screen
import ../../src/filing-tree.bend as Tree
import ../../src/json.bend as J
import ../../src/mime.bend as M

def field(j: J.Json, name: String) -> String:
  Maybe.default(&2, String, J.as_str(J.get(j, name)), "")

def number(j: J.Json, name: String) -> U32:
  Maybe.default(&2, U32, J.as_u32(J.get(j, name)), 0)

def values(j: J.Json, name: String) -> List<&2, J.Json>:
  Maybe.default(&2, List<&2, J.Json>, J.as_list(J.get(j, name)), [])

def string_items(items: List<&2, J.Json>) -> List<&2, String>:
  match items:
    case Nil{}:
      []
    case item <> rest:
      Maybe.default(&2, String, J.as_str(Some{item}), "") <> string_items(rest)

def strings(j: J.Json, name: String) -> List<&2, String>:
  string_items(values(j, name))

def with_attachments(f: Jev.Facts, names: List<&2, String>) -> Jev.Facts:
  Jev.Facts{uid, fields, flags, date, size, _, whole, sender, signals} = f
  labels = J.unchain(J.str_chain(names))
  Jev.Facts{uid, fields, flags, date, size, Jev.Known{labels}, whole, sender, signals}

def fetched_msg(+j: J.Json) -> I.Msg:
  +raw = C.utf8_encode(field(j, "raw"))
  I.Msg{number(j, "uid"), I.Value.atoms(strings(j, "flags")), field(j, "date"),
    U32.from_nat(String.length(raw)), "", raw, I.VNil{}}

def fetched.put(+msg: I.Msg, attachments: List<&2, String>) -> Jev.Fetched:
  I.Msg{_, _, _, size, _, _, _} = msg
  facts = with_attachments(Jev.whole_facts(msg), attachments)
  Jev.Fetched{facts, Jev.text_of(msg, size), 0}

def fetched(+j: J.Json) -> Jev.Fetched:
  fetched.put(fetched_msg(j), strings(j, "attachments"))

def screen_fixture.put(+f: Jev.Fetched, attachments: List<&2, String>, first: Maybe<&2, Bool>)
  -> Jev.Fetched:
  Jev.Fetched{facts, text, reserve} = f
  sender = Maybe.default(&2, String, Jev.fetched_sender(f), "")
  Jev.first_contact(Jev.Fetched{with_attachments(facts, attachments), text, reserve}, sender, first)

def screen_fixture(c: Jev.Content, +j: J.Json) -> Jev.Fetched:
  match c:
    case Jev.Headers{}:
      screen_fixture.put(fetched(j), strings(j, "attachments"), J.as_bool(J.get(j, "first_contact")))
    case Jev.Body{}:
      screen_fixture.put(Screen.phishing_body(fetched_msg(j), 16777216), strings(j, "attachments"),
        J.as_bool(J.get(j, "first_contact")))

def fixture(on: Bool, c: Jev.Content, j: J.Json) -> Jev.Fetched:
  match on:
    case True{}:
      screen_fixture(c, j)
    case False{}:
      fetched(j)

def fetched_items(items: List<&2, J.Json>, +c: Jev.Content, +on: Bool) -> List<&2, Jev.Fetched>:
  match items:
    case Nil{}:
      []
    case item <> rest:
      fixture(on, c, item) <> fetched_items(rest, c, on)

def paths() -> List<&2, Jev.CategoryPath>:
  [Jev.CategoryPath{"Archive", ""}, Jev.CategoryPath{"Travel", ""},
    Jev.CategoryPath{"Receipts", ""}, Jev.CategoryPath{"Work", ""}, Jev.CategoryPath{"Junk", ""}]

def categories() -> List<&2, String>:
  Jev.path_names(paths())

def tree_paths() -> List<&2, Jev.CategoryPath>:
  List.append(&2, Jev.CategoryPath, paths(), [
    Jev.CategoryPath{"Travel/Trips", "Travel"},
    Jev.CategoryPath{"Work/Projects", "Work"},
    Jev.CategoryPath{"Work/Projects/Task042", "Work/Projects"},
    Jev.CategoryPath{"Work/Projects/Task043", "Work/Projects"}])

def mode_categories(mode: String) -> List<&2, String>:
  match mode:
    case "classify_tree_flat":
      Jev.path_names(tree_paths())
    case "classify_tree_signals":
      []
    case _:
      categories()

def opts(mode: String) -> Jev.Options:
  match mode:
    case "delete":
      Jev.options_for(Jev.Deleting{}, [])
    case "annotate":
      Jev.options_for(Jev.Annotating{}, categories())
    case "classify_strict":
      Jev.classification_options(Jev.Strict{}, paths())
    case "classify_ranked":
      Jev.ranked_options(True{}, Jev.DefaultStrictness{}, paths())
    case "classify_tree_flat":
      Jev.classification_options(Jev.DefaultStrictness{}, tree_paths())
    case "classify_tree_signals":
      Jev.signal_options()
    case _:
      Jev.classification_options(Jev.DefaultStrictness{}, paths())

def sender_mode(+j: J.Json, mode: String) -> Jev.SenderMode:
  include = Maybe.default(&2, Bool, J.as_bool(J.get(j, "include_sender")), False{})
  Bool.pick(Jev.SenderMode, include && Bool.not(String.eq(mode, "delete")),
    Jev.SenderOn{field(j, "authserv_id")}, Jev.SenderOff{})

def annotation_content(mode: String) -> Jev.Content:
  match mode:
    case "headers":
      Jev.Headers{}
    case _:
      Jev.Body{}

def screen_mode(on: Bool, +j: J.Json, mode: String) -> Jev.SenderMode:
  match on:
    case True{}:
      include = Maybe.default(&2, Bool, J.as_bool(J.get(j, "include_sender")), False{})
      Jev.PhishingOn{field(j, "authserv_id"), include}
    case False{}:
      sender_mode(j, mode)

def screen_requested(+mode: String, input: J.Json) -> Bool:
  String.eq(mode, "annotate") &&
    Maybe.default(&2, Bool, J.as_bool(J.get(input, "phishing")), False{})

def steps.put(+on: Bool, +c: Jev.Content, +mode: String, +input: J.Json) -> List<&2, Jev.Step>:
  Jev.requests(c, Jev.prepare_senders(fetched_items(values(input, "cases"), c, on),
    screen_mode(on, input, mode)), opts(mode))

def steps(+mode: String, +input: J.Json) -> List<&2, Jev.Step>:
  steps.put(screen_requested(mode, input), annotation_content(field(input, "content")), mode, input)

def uids(entries: List<&2, Jev.Entry>) -> List<&2, J.Json>:
  match entries:
    case Nil{}:
      []
    case item <> rest:
      J.num(Jev.facts_uid(Jev.entry_facts(item))) <> uids(rest)

def wire(xs: List<&2, Jev.Step>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case Jev.Skip{facts, _} <> rest:
      J.obj([J.kv("skipped", J.num(Jev.facts_uid(facts)))]) <> wire(rest)
    case Jev.Ask{+entries} <> rest:
      J.obj([
        J.kv("uids", J.arr(uids(entries))),
        J.kv("body", J.str(Jev.request_body(entries)))
      ]) <> wire(rest)

def tree_roots(paths: List<&2, Jev.CategoryPath>) -> List<&2, Tree.Path()>:
  match paths:
    case Nil{}:
      []
    case Jev.CategoryPath{path, _} <> rest:
      Tree.prefixes(String.split(path, '/'), "/", "") <> tree_roots(rest)

def tree_answer(top: Maybe<&2, J.Json> & Maybe<&2, U32>) -> J.Json:
  (answers, _) = top
  Maybe.default(&2, J.Json, answers, J.JNull{})

def tree_apply(reply: String, +menu: Tree.Menu, +strict: Jev.Strictness, +uid: U32) -> Tree.Route:
  count = List.length(&2, J.Json, Tree.level_questions(menu, strict, uid))
  Tree.level_route(menu, strict, uid, tree_answer(Jev.raw_reply(reply, count)))

def tree_replay(replies: List<&2, String>, menu: Maybe<&2, Tree.Menu>, +route: Tree.Route,
  +strict: Jev.Strictness, +uid: U32) -> Tree.Route:
  match replies menu:
    case Con{reply, rest} Some{m}:
      +next = tree_apply(reply, m, strict, uid)
      tree_replay(rest, Tree.menu(next), next, strict, uid)
    case _ _:
      route

def filed_folder(f: Maybe<&2, String>) -> J.Json:
  match f:
    case None{}:
      J.JNull{}
    case Some{name}:
      J.str(name)

def tree_round.put(menu: Maybe<&2, Tree.Menu>, strict: Jev.Strictness, uid: U32, f: Jev.Fetched)
  -> List<&2, J.Json>:
  match menu:
    case None{}:
      []
    case Some{m}:
      qs = Tree.level_questions(m, strict, uid)
      wire(Jev.requests(Jev.Body{}, [f], Jev.Options{Jev.Choosing{qs}, [], ""}))

def fixture_paths(rows: List<&2, J.Json>) -> List<&2, Jev.CategoryPath>:
  match rows:
    case Nil{}:
      []
    case row <> rest:
      Jev.CategoryPath{field(row, "path"), ""} <> fixture_paths(rest)

def tree_fixture(folders: Maybe<&2, List<&2, J.Json>>) -> List<&2, Jev.CategoryPath>:
  match folders:
    case None{}:
      tree_paths()
    case Some{rows}:
      fixture_paths(rows)

def tree_round(+input: J.Json, +item: J.Json) -> J.Json:
  +uid = number(item, "uid")
  +strict = Bool.pick(Jev.Strictness, String.eq(field(input, "mode"), "strict"),
    Jev.Strict{}, Jev.DefaultStrictness{})
  +root = Tree.root(tree_roots(tree_fixture(J.as_list(J.get(input, "folders")))))
  +route = tree_replay(strings(input, "answers"), Tree.menu(root), root, strict, uid)
  J.obj([J.kv("requests", J.arr(tree_round.put(Tree.menu(route), strict, uid, fetched(item)))),
    J.kv("filing", filed_folder(Tree.winner(route)))])

def gate(d: Jev.Decision) -> String:
  match d:
    case Jev.Decision{Jev.Cleared{}, _}:
      "cleared"
    case Jev.Decision{Jev.Vetoed{_}, _}:
      "vetoed"
    case _:
      "failed"

def correspondence(name: String) -> Jev.Correspondence:
  match name:
    case "correspondent":
      Jev.Correspondent{}
    case "stranger":
      Jev.Stranger{}
    case _:
      Jev.Unverified{}

def case_correspondence(cases: List<&2, J.Json>, +uid: U32) -> Jev.Correspondence:
  match cases:
    case Nil{}:
      Jev.Unverified{}
    case +item <> rest:
      Bool.pick(Jev.Correspondence, U32.is_eq(number(item, "uid"), uid),
        correspondence(field(item, "correspondence")), case_correspondence(rest, uid))

def verdict(+x: Jev.Answered, now: U32, cases: List<&2, J.Json>) -> String:
  +facts = Jev.answered_facts(x)
  sent = case_correspondence(cases, Jev.facts_uid(facts))
  vetoes = List.append(&2, String, Jev.code_vetoes(facts, now), Jev.correspondence_vetoes(sent))
  Jev.verdict_name(Jev.verdict(Jev.Body{}, Jev.facts_body(facts),
    vetoes, Jev.answers_of(x)))

def decision(mode: String, x: Jev.Answered, now: U32, cases: List<&2, J.Json>) -> String:
  match mode:
    case "delete":
      gate(Jev.delete_decision(Jev.Body{}, Jev.DefaultStrictness{}, [x]))
    case _:
      verdict(x, now, cases)

def outcomes(xs: List<&2, Jev.Answered>, +mode: String, +now: U32, +cases: List<&2, J.Json>) ->
  List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case +x <> rest:
      J.kv(U32.show(Jev.facts_uid(Jev.answered_facts(x))), J.str(decision(mode, x, now, cases))) <>
        outcomes(rest, mode, now, cases)

def injection_warnings(xs: List<&2, Jev.Answered>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case +x <> rest:
      uid = U32.show(Jev.facts_uid(Jev.answered_facts(x)))
      signals = Jev.signals_json(Jev.answers_of(x))
      flagged = Maybe.is_some(&2, J.Json, J.get(signals, "suspected_injection"))
      J.kv(uid, J.bool(flagged)) <> injection_warnings(rest)

def filing_categories(xs: List<&2, Jev.Answered>, +none: String) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case +x <> rest:
      uid = U32.show(Jev.facts_uid(Jev.answered_facts(x)))
      pick = Jev.answers_category(Jev.answers_of(x))
      fields = J.obj(Jev.category_kvs(Jev.category_of(pick, [], none)))
      category = Maybe.default(&2, J.Json, J.get(fields, "category"), J.JNull{})
      J.kv(uid, category) <> filing_categories(rest, none)

def ranking_rows(xs: List<&2, Jev.Answered>, +scores: List<&2, U32>) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case +x <> rest:
      uid = U32.show(Jev.facts_uid(Jev.answered_facts(x)))
      J.kv(uid, J.obj(Jev.brief_kvs(x, scores))) <> ranking_rows(rest, scores)

def ranking_output(mode: String, +xs: List<&2, Jev.Answered>) -> List<&2, J.Json>:
  match mode:
    case "classify_ranked":
      [J.kv("ranking", J.obj(ranking_rows(xs, Jev.brief_scores(xs))))]
    case _:
      []

def interpret.reply(reply: Maybe<&2, Jev.Reply>, +mode: String, now: U32, cases: List<&2, J.Json>) ->
  J.Json:
  match reply:
    case Some{Jev.Reply{+answered, _}}:
      J.obj(J.kv("decisions", J.obj(outcomes(answered, mode, now, cases))) <>
        List.append(&2, J.Json, [J.kv("gate", J.str(gate(Jev.delete_decision(Jev.Body{}, Jev.DefaultStrictness{}, answered)))),
          J.kv("injection_warnings", J.obj(injection_warnings(answered))),
          J.kv("filing", J.obj(filing_categories(answered, Jev.options_none(opts(mode)))))],
          ranking_output(mode, answered)))
    case None{}:
      J.JNull{}

def interpret(es: List<&2, Jev.Step>, +input: J.Json, +mode: String) -> J.Json:
  match es:
    case Jev.Ask{entries} <> Nil{}:
      reply = Jev.reply(field(input, "reply"), entries, Jev.option_keys(mode_categories(mode), opts(mode)))
      interpret.reply(reply, mode, number(input, "now"), values(input, "cases"))
    case _:
      J.JNull{}

def interpreted_annotations(reply: Maybe<&2, Jev.Reply>, c: Jev.Content, none: String) -> J.Json:
  match reply:
    case Some{Jev.Reply{answers, _}}:
      J.arr(Jev.annotation_jsons(answers, c, none))
    case None{}:
      J.JNull{}

def screen_interpret(es: List<&2, Jev.Step>, +input: J.Json) -> J.Json:
  match es:
    case Jev.Ask{entries} <> Nil{}:
      +options = opts("annotate")
      interpreted_annotations(Jev.reply(field(input, "reply"), entries,
        Jev.option_keys(categories(), options)), annotation_content(field(input, "content")),
        Jev.options_none(options))
    case _:
      J.JNull{}

def outgoing(+j: J.Json) -> Jev.Outgoing:
  Jev.Outgoing{[
    M.Hdr{"from", field(j, "from")}, M.Hdr{"to", field(j, "to")},
    M.Hdr{"subject", field(j, "subject")}
  ], [], Jev.Fresh{}}

def send_request(+j: J.Json) -> String:
  +message = outgoing(j)
  text = Jev.text_shown(Jev.outgoing_text(Jev.Body{}, field(j, "text")))
  Jev.outgoing_request(Jev.outgoing_state(Jev.Body{}, message, text),
    Jev.outgoing_questions(message, Jev.outgoing_vetoes(Jev.Fresh{})))

def send_decision(+j: J.Json) -> J.Json:
  whole = Jev.text_whole(Jev.outgoing_text(Jev.Body{}, field(j, "text")))
  J.str(gate(Jev.outgoing_decision(Jev.Body{}, Jev.DefaultStrictness{}, Jev.outgoing_vetoes(Jev.Fresh{}),
    whole, field(j, "reply"))))

def dispatch(command: String, +j: J.Json) -> String:
  match command:
    case "send":
      send_request(j)
    case "send-decision":
      J.show(send_decision(j))
    case "build":
      J.show(J.arr(wire(steps(field(j, "mode"), j))))
    case "interpret":
      +mode = field(j, "mode")
      J.show(interpret(steps(mode, j), j, mode))
    case "interpret-annotations":
      J.show(screen_interpret(steps("annotate", j), j))
    case "tree":
      J.show(tree_round(j, Maybe.default(&2, J.Json, J.get(j, "case"), J.JNull{})))
    case _:
      "null"

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> command <> data <> Nil{}:
      IO.print(dispatch(command, Maybe.default(&2, J.Json, J.parse(data), J.JNull{})))
    case _:
      IO.die(Unit, 1, "usage: requests COMMAND JSON")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
