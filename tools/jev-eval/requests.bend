import Base
import ../../src/codec.bend as C
import ../../src/imap.bend as I
import ../../src/jev.bend as Jev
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
  Jev.Facts{uid, fields, flags, date, size, _, whole} = f
  Jev.Facts{uid, fields, flags, date, size, Jev.Known{names}, whole}

def fetched(+j: J.Json) -> Jev.Fetched:
  +raw = C.utf8_encode(field(j, "raw"))
  +size = U32.from_nat(String.length(raw))
  +msg : I.Msg = I.Msg{number(j, "uid"), strings(j, "flags"), field(j, "date"), size, "", raw, I.VNil{}}
  facts = with_attachments(Jev.whole_facts(msg), strings(j, "attachments"))
  Jev.Fetched{facts, Jev.text_of(msg, size), 0}

def fetched_items(items: List<&2, J.Json>) -> List<&2, Jev.Fetched>:
  match items:
    case Nil{}:
      []
    case item <> rest:
      fetched(item) <> fetched_items(rest)

def categories() -> List<&2, String>:
  ["Archive", "Travel", "Receipts", "Work", "Junk"]

def opts(mode: String) -> Jev.Options:
  match mode:
    case "delete":
      Jev.options_for(Jev.Deleting{}, [])
    case _:
      Jev.options_for(Jev.Classifying{}, categories())

def steps(mode: String, items: List<&2, J.Json>) -> List<&2, Jev.Step>:
  Jev.requests(Jev.Body{}, fetched_items(items), opts(mode))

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
    case Jev.Skip{facts} <> rest:
      J.obj([J.kv("skipped", J.num(Jev.facts_uid(facts)))]) <> wire(rest)
    case Jev.Ask{+entries} <> rest:
      J.obj([
        J.kv("uids", J.arr(uids(entries))),
        J.kv("body", Jev.request_obj(entries))
      ]) <> wire(rest)

def gate(d: Jev.Decision) -> String:
  match d:
    case Jev.Decision{Jev.Cleared{}, _}:
      "cleared"
    case Jev.Decision{Jev.Vetoed{_}, _}:
      "vetoed"
    case _:
      "failed"

def verdict(+x: Jev.Answered, now: U32) -> String:
  +facts = Jev.answered_facts(x)
  Jev.verdict_name(Jev.verdict(Jev.Body{}, Jev.facts_body(facts),
    Jev.code_vetoes(facts, now), Jev.answers_of(x)))

def outcomes(xs: List<&2, Jev.Answered>, +mode: String, +now: U32) -> List<&2, J.Json>:
  match xs:
    case Nil{}:
      []
    case +x <> rest:
      decision = Bool.pick(String, String.eq(mode, "delete"),
        gate(Jev.delete_decision(Jev.Body{}, [x])), verdict(x, now))
      J.kv(U32.show(Jev.facts_uid(Jev.answered_facts(x))), J.str(decision)) <>
        outcomes(rest, mode, now)

def interpret.reply(reply: Maybe<&2, Jev.Reply>, mode: String, now: U32) -> J.Json:
  match reply:
    case Some{Jev.Reply{+answered, _}}:
      J.obj(J.kv("decisions", J.obj(outcomes(answered, mode, now))) <>
        [J.kv("gate", J.str(gate(Jev.delete_decision(Jev.Body{}, answered))))])
    case None{}:
      J.JNull{}

def interpret(es: List<&2, Jev.Step>, +input: J.Json, +mode: String) -> J.Json:
  match es:
    case Jev.Ask{entries} <> Nil{}:
      reply = Jev.reply(field(input, "reply"), entries, Jev.option_keys(categories(), opts(mode)))
      interpret.reply(reply, mode, number(input, "now"))
    case _:
      J.JNull{}

def outgoing(+j: J.Json) -> Jev.Outgoing:
  Jev.Outgoing{[
    M.Hdr{"from", field(j, "from")}, M.Hdr{"to", field(j, "to")},
    M.Hdr{"subject", field(j, "subject")}
  ], [], Jev.Fresh{}}

def send_request(+j: J.Json) -> String:
  Jev.outgoing_request(Jev.Body{}, outgoing(j), Jev.outgoing_vetoes(Jev.Fresh{}),
    Jev.text_shown(Jev.outgoing_text(Jev.Body{}, field(j, "text"))))

def send_decision(+j: J.Json) -> J.Json:
  whole = Jev.text_whole(Jev.outgoing_text(Jev.Body{}, field(j, "text")))
  J.str(gate(Jev.outgoing_decision(Jev.Body{}, Jev.outgoing_vetoes(Jev.Fresh{}),
    whole, field(j, "reply"))))

def dispatch(command: String, +j: J.Json) -> String:
  match command:
    case "send":
      send_request(j)
    case "send-decision":
      J.show(send_decision(j))
    case "build":
      J.show(J.arr(wire(steps(field(j, "mode"), values(j, "cases")))))
    case "interpret":
      +mode = field(j, "mode")
      J.show(interpret(steps(mode, values(j, "cases")), j, mode))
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
