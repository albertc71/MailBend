# UTF-8 result budgets include JSON escapes and preserve protected fields.

import Base
import ../../src/codec.bend as C
import ../../src/contacts.bend as Contacts
import ../../src/jev.bend as Jev
import ../../src/json.bend as J
import ../../src/otp.bend as Otp
import ../../src/response.bend as R
import ../../src/tools.bend as T
import ../../src/policy.bend as Policy

def fixture() -> J.Json:
  J.obj([
    J.kv("uid", J.num(7)), J.kv("uidvalidity", J.num(99)),
    J.kv("truncated", J.bool(True{})),
    J.kv("text", J.str("é😀\"\\\nquoted history")),
    J.kv("html", J.str("<p>é😀</p>")),
    J.kv("jev", J.obj([J.kv("status", J.str("unchecked")),
      J.kv("text", J.str("must survive"))])),
    J.kv("messages", J.arr([J.obj([J.kv("uid", J.num(8))])])),
    J.kv("next_since_uid", J.num(8)), J.kv("has_more", J.bool(True{}))
  ])

def fits(r: Result<&2, &2, String, J.Json>, max: U32) -> Bool:
  match r:
    case Done{j}:
      U32.is_le(C.utf8_len(J.show(j)), max)
    case _:
      False{}

def rejected(r: Result<&2, &2, String, J.Json>) -> Bool:
  match r:
    case Fail{m}:
      True{}
    case _:
      False{}

def protected(r: Result<&2, &2, String, J.Json>, original: J.Json) -> Bool:
  match r:
    case Done{j}:
      String.eq(J.show(R.empty_body(j)),
        J.show(R.with_notice(R.empty_body(original), "full", 450, True{})))
    case _:
      False{}

def say(name: String, ok: Bool) -> IO(Unit):
  IO.print(name ++ ": " ++ Bool.pick(String, ok, "true", "false"))

def default_out(o: Policy.Out, original: J.Json) -> Bool:
  match o:
    case Policy.Ok{j}:
      String.eq(J.show(j), J.show(original))
    case _:
      False{}

def budgets(n: Nat, +j: J.Json, +max: U32) -> Bool:
  match n:
    case 0n:
      True{}
    case 1n+k:
      fits(R.apply(j, "full", max), max) && budgets(k, j, (max + 1 : U32))

def error_unchanged(o: Policy.Out) -> Bool:
  match o:
    case Policy.Err{"original failure"}:
      True{}
    case _:
      False{}

def selected_fixture(media: String, encoding: String, content: String) -> J.Json:
  J.obj([J.kv("uid", J.num(7)), J.kv("uidvalidity", J.num(99)),
    J.kv("section", J.str("2.1")), J.kv("scope", J.str("selected_part")),
    J.kv("complete", J.bool(True{})), J.kv("message_complete", J.bool(False{})),
    J.kv("content_type", J.str(media)), J.kv("content_encoding", J.str(encoding)),
    J.kv("content", J.str(content)),
    J.kv("jev", J.obj([J.kv("status", J.str("unchecked"))]))])

def result(r: Result<&2, &2, String, J.Json>) -> J.Json:
  match r:
    case Done{j}:
      j
    case _:
      J.JNull{}

def selected_short(+j: J.Json, max: U32) -> Bool:
  +response = T.object_field(j, "response")
  U32.is_le(C.utf8_len(J.show(j)), max) && Policy.bool_arg(j, "complete", False{}) &&
    Bool.not(Policy.bool_arg(j, "message_complete", True{})) &&
    Policy.bool_arg(response, "output_truncated", False{}) &&
    Bool.not(Policy.bool_arg(response, "content_complete", True{})) &&
    String.eq(J.show(T.object_field(j, "jev")), "{\"status\":\"unchecked\"}")

def binary_budget(+j: J.Json, +max: U32) -> Bool:
  +out = result(R.apply(j, "full", max))
  +content = Policy.str_arg(out, "content", "?")
  U32.is_le(C.utf8_len(J.show(out)), max) &&
    (String.is_empty(content) || String.eq(content, Policy.str_arg(j, "content", "?"))) &&
    String.eq(C.b64_encode(C.b64_decode(content), False{}), content)

def binary_budgets(n: Nat, +j: J.Json, +max: U32) -> Bool:
  match n:
    case 0n:
      True{}
    case 1n+k:
      binary_budget(j, max) && binary_budgets(k, j, (max + 1 : U32))

def size_agrees(+j: J.Json) -> Bool:
  U32.is_eq(R.bytes(j), C.utf8_len(J.show(j)))

def nested_size(n: Nat, j: J.Json) -> J.Json:
  match n:
    case 0n:
      j
    case 1n+p:
      nested_size(p, J.obj([J.kv("\"\\\n\u{0}😀", J.arr([j, J.JNull{}]))]))

def internal_sizes() -> Bool:
  size_agrees(J.JCons{J.JEnd{}, J.JEnd{}}) &&
    size_agrees(J.JCons{J.JEnd{}, J.JNull{}}) &&
    size_agrees(J.JCons{J.JNull{}, J.JStr{"tail"}}) &&
    size_agrees(J.JArr{J.JNum{"raw\"\n😀"}}) &&
    size_agrees(J.JObj{J.JCons{J.JStr{"x"}, J.JEnd{}}}) &&
    size_agrees(J.JKv{"\"\n", J.JCons{J.JBool{False{}}, J.JNum{"raw"}}})

def interrupted_thread(budget: U32) -> IO(Policy.Out):
  fs : Policy.Folders = Policy.Folders{[], None{}, None{}, None{}, None{}, None{}}
  failure = Policy.error_detail("thread search stopped: fixture refusal", Policy.ServerRejected{})
  T.projected(J.obj([J.kv("max_response_bytes", J.num(budget))]), Jev.Off{},
    _ => IO.pure(T.Shown, T.thread_out(T.ThreadStopped{failure, [], False{}},
      fs, ["INBOX"], "INBOX", 7)), Otp.Show{})

def legacy_thread_fields() -> J.Json:
  J.obj([J.kv("folder", J.str("INBOX")), J.kv("uid", J.num(7)),
    J.kv("searched", J.arr([])), J.kv("messages", J.arr([])),
    J.kv("complete", J.bool(False{})), J.kv("reason", J.str("thread search stopped: fixture refusal"))])

def legacy_thread(budget: U32) -> J.Json:
  R.with_notice(legacy_thread_fields(), "full", budget, False{})

def out_value(o: Policy.Out) -> J.Json:
  match o:
    case Policy.Ok{j}: j
    case _: J.JNull{}

def same_failure(o: Policy.Out, r: Result<&2, &2, String, J.Json>) -> Bool:
  match o r:
    case Policy.Err{actual} Fail{expected}: String.eq(actual, expected)
    case _ _: False{}

def contact_budget(+n: U32) -> J.Json:
  display = String.repeat("x", U32.to_nat((n % 64 : U32))) ++
    String.repeat("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
      U32.to_nat((n / 64 : U32)))
  failure = Policy.error_detail("fixture refusal", Policy.ServerRejected{})
  sent : T.ContactScan = T.ContactScan{"Sent", Some{9}, [Contacts.Contact{"a@example.test",
    display, 1, 0, True{}}], 1, False{}, Some{failure}}
  out_value(T.contacts_out(sent, [], True{}, [], "1-Oct-2026", 1793462400, False{}))

def contact_coverage(j: J.Json) -> J.Json:
  fields = Maybe.default(&2, List<&2, J.Json>, J.as_list(J.get(j, "coverage")), [])
  Maybe.default(&2, J.Json, List.get(&2, J.Json, fields, 0n), J.JNull{})

def contacts_at_cap() -> Bool:
  +small = contact_budget(0)
  +evidence = J.obj(Policy.error_fields(Policy.ServerRejected{}, False{}))
  +size = (262144 - R.bytes(small) + R.bytes(evidence) - 1 : U32)
  +at_cap = contact_budget(size)
  U32.is_eq(R.bytes(at_cap), 262144) &&
    String.eq(Policy.str_arg(contact_coverage(small), "error_code", ""), "server_rejected") &&
    Maybe.is_none(&2, J.Json, J.get(contact_coverage(at_cap), "error_code"))

def main() -> IO(Unit):
  +j = fixture()
  +mixed = J.arr([j, J.JNull{}, J.bool(False{}), J.num(12), J.obj([]), J.arr([])])
  +part = selected_fixture("Text/Plain; charset=utf-8", "text", "é😀quoted history")
  +html = selected_fixture("text/html; charset=utf-8", "text", "<p>é😀quoted</p>")
  +binary = selected_fixture("application/octet-stream", "base64",
    C.b64_encode("abcdefghijklmnopqrstuvwxyz0123456789", False{}))
  +small = (R.bytes(R.with_notice(R.empty_body(part), "full", 1000, False{})) + 1 : U32)
  +binary_small = (R.bytes(R.with_notice(R.empty_body(binary), "full", 1000, False{})) + 1 : U32)
  +metadata = result(R.apply(part, "metadata", 0))
  do IO<Unit>:
    say("exact escaped UTF-8 size", U32.is_eq(R.bytes(mixed), C.utf8_len(J.show(mixed))))
    say("nested escaped key sizes", size_agrees(nested_size(12n, mixed)))
    say("internal JSON constructor sizes", internal_sizes())
    say("default untouched", default_out(T.projected.if(False{}, Policy.Ok{j}, J.obj([])), j))
    say("text projection", Maybe.is_none(&2, J.Json, J.get(R.select(j, "text"), "html")))
    say("HTML projection", Maybe.is_none(&2, J.Json, J.get(R.select(j, "html"), "text")))
    say("metadata projection", Maybe.is_none(&2, J.Json,
      J.get(R.select(j, "metadata"), "text")) && Maybe.is_none(&2, J.Json,
      J.get(R.select(j, "metadata"), "html")))
    say("tiny rejected", rejected(R.apply(j, "full", 1)))
    say("UTF-8 bounded", fits(R.apply(j, "full", 450), 450))
    say("escape boundary", fits(R.apply(j, "full", 440), 440))
    say("protected fields", protected(R.apply(j, "full", 450), j))
    say("all byte boundaries", budgets(80n, j, 436))
    say("errors untouched", error_unchanged(T.projected.out(
      Policy.Err{"original failure"}, "metadata", 1)))
    say("zero budget rejected", Bool.not(String.is_empty(T.call_problem(
      "mail_get", J.obj([J.kv("uid", J.num(1)),
        J.kv("max_response_bytes", J.num(0))])))))
    say("unknown projection rejected", Bool.not(String.is_empty(T.call_problem(
      "mail_get", J.obj([J.kv("uid", J.num(1)),
        J.kv("projection", J.str("jsonpath"))])))))
    say("selected metadata omits content", Maybe.is_none(&2, J.Json,
      J.get(metadata, "content")) && Bool.not(Policy.bool_arg(T.object_field(metadata, "response"),
        "content_complete", True{})) && Bool.not(Policy.bool_arg(T.object_field(metadata, "response"),
        "output_truncated", True{})))
    say("selected text projection", Maybe.is_some(&2, J.Json,
      J.get(R.select(part, "text"), "content")) &&
      Maybe.is_none(&2, J.Json, J.get(R.select(html, "text"), "content")))
    say("selected HTML projection", Maybe.is_some(&2, J.Json,
      J.get(R.select(html, "html"), "content")) &&
      Maybe.is_none(&2, J.Json, J.get(R.select(part, "html"), "content")))
    say("binary excluded from text and HTML", Maybe.is_none(&2, J.Json,
      J.get(R.select(binary, "text"), "content")) &&
      Maybe.is_none(&2, J.Json, J.get(R.select(binary, "html"), "content")))
    say("selected text completeness", selected_short(result(R.apply(part, "full", small)), small))
    say("selected binary completeness", selected_short(
      result(R.apply(binary, "full", binary_small)), binary_small))
    say("binary budgets preserve valid base64", binary_budgets(100n, binary, binary_small))
    say("selected text byte boundaries", budgets(80n, part, small))
    say("selected default untouched", default_out(T.projected.if(False{},
      Policy.Ok{part}, J.obj([])), part))
    say("binary full content complete", Policy.bool_arg(T.object_field(
      result(R.apply(binary, "full", 65536)), "response"), "content_complete", False{}) &&
      String.eq(Policy.str_arg(result(R.apply(binary, "full", 65536)), "content", "?"),
        Policy.str_arg(binary, "content", "")))
    say("contacts preserve the original byte cap", contacts_at_cap())
    tiny : Policy.Out <- interrupted_thread(1)
    say("thread budget diagnostic matches the legacy result", same_failure(tiny,
      R.apply(legacy_thread_fields(), "full", 1)))
    +minimum : U32 = R.bytes(legacy_thread(100))
    at_min : Policy.Out <- interrupted_thread(minimum)
    +roomy : Policy.Out <- interrupted_thread(4096)
    say("thread succeeds at the original minimum and includes evidence when it fits",
      default_out(at_min, legacy_thread(minimum)) &&
      String.eq(Policy.str_arg(out_value(roomy), "error_code", ""), "server_rejected") &&
      Bool.not(Policy.bool_arg(out_value(roomy), "retryable", True{})))

#|exact escaped UTF-8 size: true
#|nested escaped key sizes: true
#|internal JSON constructor sizes: true
#|default untouched: true
#|text projection: true
#|HTML projection: true
#|metadata projection: true
#|tiny rejected: true
#|UTF-8 bounded: true
#|escape boundary: true
#|protected fields: true
#|all byte boundaries: true
#|errors untouched: true
#|zero budget rejected: true
#|unknown projection rejected: true
#|selected metadata omits content: true
#|selected text projection: true
#|selected HTML projection: true
#|binary excluded from text and HTML: true
#|selected text completeness: true
#|selected binary completeness: true
#|binary budgets preserve valid base64: true
#|selected text byte boundaries: true
#|selected default untouched: true
#|binary full content complete: true
#|contacts preserve the original byte cap: true
#|thread budget diagnostic matches the legacy result: true
#|thread succeeds at the original minimum and includes evidence when it fits: true
