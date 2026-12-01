"""Independent literal selected-message contracts at the CLI/MCP boundary."""
import base64
import copy
import json
import os
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
CORPUS = ROOT / "tests/corpus/nested"
HEADER_REASON = "Only parent header facts were eligible for checking; nested headers and text were not included."
BODY_REASON = "Nested message text was not included in the Jev request."
SUMMARY_REASON = "Attached-message summaries were not included in the Jev request."
TEXT_REASON = "Not all of the message text was included in the Jev request."
EXACT_UTF8 = ',"text_charset":"UTF-8","text_decoding":"exact"'
EMPTY_SENDER_WIRE = (
    '"sender":{"display_name":null,"address":null,"domain":null,'
    '"auth":{"spf":"unverified","dkim":"unverified","dmarc":"unverified",'
    '"arc":"unverified","from_aligned":null},"reply_to_differs":null,'
    '"display_name_address_differs":null,"punycode_domain":null,'
    '"mixed_script_domain":null,"first_contact":null}'
)


def cases():
    paths = sorted(CORPUS.glob("*.eml"))
    assert paths and {p.stem for p in paths} == {p.stem for p in CORPUS.glob("*.json")}
    for path in paths:
        data = json.loads(path.with_suffix(".json").read_text())
        assert data["source"]["kind"] == "synthetic" and data["source"]["license"] == "MIT"
        assert data["references"] and ("expected" in data) != ("error" in data)
        yield path.stem, path.read_bytes(), data


def node(subject="", text="", attachments=None, omissions=None):
    return {"headers": {"from": "", "to": "", "subject": subject, "date": "", "message_id": ""},
            "text": text, "attachments": attachments or [],
            "parse_complete": not omissions, "omissions": omissions or []}


def message(raw, uid=1, media="message/rfc822", parameters="NIL"):
    encoded = base64.b64encode(raw).decode("ascii")
    main, sub = media.upper().split("/")
    suffix = " NIL NIL 1" if main == "MESSAGE" else (" 1" if main == "TEXT" else "")
    return {"uid": uid, "flags": [], "internaldate": "08-Nov-2026 12:00:00 +0000",
            "raw": "From: parent@example.test\r\nTo: reader@example.test\r\nSubject: parent\r\n"
                   f"Content-Type: {media}\r\nContent-Transfer-Encoding: base64\r\n\r\n{encoded}",
            "bodystructure": f'("{main}" "{sub}" {parameters} NIL NIL "BASE64" {len(encoded)}{suffix} NIL NIL NIL NIL)',
            "section_payloads": {"1": encoded}}


def fixture(test, messages):
    value = copy.deepcopy(test.FIX)
    value["mailboxes"]["INBOX"].update(uidvalidity=9, uidnext=len(messages) + 1, messages=messages)
    return value


def result(content, uid=1, media="message/rfc822"):
    return {"folder": "INBOX", "uid": uid, "uidvalidity": 9, "section": "1",
            "content_type": media, "complete": True, "scope": "selected_part",
            "message_complete": False, "content": content, "content_encoding": "message"}


def args(**extra):
    return {"uid": 1, "uidvalidity": 9, "section": "1", "nested_message": True, **extra}


def commands(server, start=0):
    return [re.sub(r"^[^ ]+ ", "", r["line"]) for r in server.log_records()[start:]
            if r["proto"] == "imap" and re.search(r" (?:EXAMINE|SELECT|UID|APPEND|STORE|LIST) ", r["line"])]


def wire(test, server, request):
    """The literal result text of mail_get, through the audited tool launch."""
    return test.tool_text(server, "mail_get", json.dumps(request), raw=True)


def public_reads(test, work):
    all_cases = list(cases())
    mails = [message(raw, uid, data.get("media_type", data.get("selected_type", "message/rfc822")),
                     data.get("bodystructure_parameters", "NIL"))
             for uid, (_, raw, data) in enumerate(all_cases, 1)]
    server = test.Server(work, fixture=fixture(test, mails))
    try:
        initial = copy.deepcopy(server.st()["mailboxes"]["INBOX"])
        for uid, (name, raw, data) in enumerate(all_cases, 1):
            start = len(server.log_records())
            code, actual = test.tool(server, "mail_get", args(uid=uid), MAILBEND_READ_ONLY="1")
            if "error" in data:
                test.check("nested " + name + " refuses atomically", code != 0 and
                           set(actual) == {"error", "error_code", "retryable"}
                           and actual["error_code"] == "unclassified" and actual["retryable"] is False
                           and data["error"] in actual["error"] and
                           "retry without nested_message" in actual["error"], actual)
            else:
                test.check("nested " + name + " literal view", code == 0 and actual ==
                           result(data["expected"], uid, data.get("selected_type", "message/rfc822")), actual)
            observed = commands(server, start)
            test.check("nested " + name + " exact selected plan", observed == [
                'EXAMINE "INBOX"', f'UID FETCH {uid} (UID BODYSTRUCTURE)', 'EXAMINE "INBOX"',
                f'UID FETCH {uid} (UID FLAGS INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO REFERENCES LIST-ID LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST AUTO-SUBMITTED PRECEDENCE)] BODYSTRUCTURE BODY.PEEK[1]<0.262144>)'], observed)
            if "legacy_base64" in data:
                golden = ('{"folder":"INBOX","uid":' + str(uid) + ',"uidvalidity":9,"section":"1",'
                          '"content_type":"message/rfc822","complete":true,"scope":"selected_part",'
                          '"message_complete":false,"content":"U3ViamVjdDogaW5uZXINCg0KaGVsbG8=",'
                          '"content_encoding":"base64"}')
                for option in ({}, {"nested_message": False}):
                    status, rendered = wire(test, server, {"uid": uid, "uidvalidity": 9, "section": "1", **option})
                    test.check("nested absent/false preserves literal legacy bytes", status == 0 and rendered == golden, rendered)
        test.check("nested corpus preserves mailbox state", server.st()["mailboxes"]["INBOX"] == initial)
        for bad in [args(section=""), args(section="list"), args(section="text"), args(section="html"),
                    args(section="01"), args(section="1.0"), args(section="1."), args(section="1] STORE 1"),
                    args(uidvalidity=0), args(projection="text"), args(projection="html"),
                    args(projection="metadata"), args(nested_message="true"), args(nested_message=None)]:
            start = len(server.log_records())
            code, actual = test.tool(server, "mail_get", bad)
            test.check("nested malformed/unsupported request has no IMAP traffic", code != 0 and
                       len(server.log_records()) == start, actual)
    finally:
        server.stop()



def legacy_reads(test, work):
    examples = [("text/plain", b"hello", "hello", "text"),
                ("text/html", b"<b>hello</b>", "<b>hello</b>", "text"),
                ("application/octet-stream", b"hello", "aGVsbG8=", "base64")]
    for media, raw, content, encoding in examples:
        server = test.Server(work, fixture=fixture(test, [message(raw, media=media)]))
        try:
            golden = ('{"folder":"INBOX","uid":1,"uidvalidity":9,"section":"1",'
                      '"content_type":' + json.dumps(media) + ',"complete":true,"scope":"selected_part",'
                      '"message_complete":false,"content":' + json.dumps(content) + ',"content_encoding":' +
                      json.dumps(encoding) + (EXACT_UTF8 if encoding == "text" else "") + '}')
            for option in ({}, {"nested_message": False}):
                status, rendered = wire(test, server, {"uid": 1, "uidvalidity": 9, "section": "1", **option})
                test.check("ordinary selected literal bytes " + media, status == 0 and rendered == golden, rendered)
            start = len(server.log_records())
            code, actual = test.tool(server, "mail_get", args())
            test.check("non-message nested request stops after discovery", code != 0 and commands(server, start) ==
                       ['EXAMINE "INBOX"', 'UID FETCH 1 (UID BODYSTRUCTURE)'], actual)
        finally:
            server.stop()
    ordinary = {"uid": 1, "flags": [], "internaldate": "08-Nov-2026 12:00:00 +0000",
                "raw": "Subject: simple\r\n\r\nhello"}
    golden = ('{"folder":"INBOX","uid":1,"uidvalidity":9,"flags":[],"seen":false,'
              '"internal_date":"08-Nov-2026 12:00:00 +0000","size":24,"truncated":false,'
              '"from":"","to":"","cc":"","reply_to":"","subject":"simple","date":"",'
              '"message_id":"","in_reply_to":"","references":"","text":"hello","html":"",'
              '"html_available":false,"attachments":[]' + EXACT_UTF8 +
              ',"list_id":null,"auto_submitted":null,"bulk":null,'
              '"unsubscribe":{"mailto":null,"https":null,"one_click":false},"answered":false,"forwarded":false,'
              + EMPTY_SENDER_WIRE + '}')
    server = test.Server(work, fixture=fixture(test, [ordinary]))
    try:
        for option in ({}, {"nested_message": False}):
            status, rendered = wire(test, server, {"uid": 1, "uidvalidity": 9, **option})
            test.check("ordinary whole literal bytes", status == 0 and rendered == golden, rendered)
    finally:
        server.stop()

def retired_facts_compatibility(test, work):
    whole = {"uid": 1, "flags": [], "internaldate": "08-Nov-2026 12:00:00 +0000",
             "raw": "Subject: simple\r\n\r\nhttps://meet.google.com/abc-defg-hij"}
    golden = ('{"folder":"INBOX","uid":1,"uidvalidity":9,"flags":[],"seen":false,'
              '"internal_date":"08-Nov-2026 12:00:00 +0000","size":55,"truncated":false,'
              '"from":"","to":"","cc":"","reply_to":"","subject":"simple","date":"",'
              '"message_id":"","in_reply_to":"","references":"",'
              '"text":"https://meet.google.com/abc-defg-hij","html":"",'
              '"html_available":false,"attachments":[]' + EXACT_UTF8 +
              ',"list_id":null,"auto_submitted":null,"bulk":null,'
              '"unsubscribe":{"mailto":null,"https":null,"one_click":false},"answered":false,"forwarded":false,'
              + EMPTY_SENDER_WIRE + '}')
    server = test.Server(work, fixture=fixture(test, [whole, message(b"Subject: inner\r\n\r\nhello", 2)]))
    try:
        initial = copy.deepcopy(server.st()["mailboxes"])
        expected_commands = ['EXAMINE "INBOX"',
            'UID FETCH 1 (UID FLAGS INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO REFERENCES LIST-ID LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST AUTO-SUBMITTED PRECEDENCE)] BODY.PEEK[]<0.262144>)']
        for nested_option in ({}, {"nested_message": False}):
            start = len(server.log_records())
            status, rendered = wire(test, server, {"uid": 1, "uidvalidity": 9, **nested_option})
            test.check("Meet URL and absent/false nested preserve literal whole bytes",
                       status == 0 and rendered == golden, rendered)
            observed = commands(server, start)
            test.check("Meet removal preserves whole read commands",
                       observed == expected_commands, observed)
        code, actual = test.tool(server, "mail_get", args(uid=2))
        test.check("nested-only result stays unchanged",
                   code == 0 and actual == result(node("inner", "hello"), uid=2), actual)
        ts = test.TypeSafe(work)
        try:
            env = test.jev_env(ts, test.typesafe_key_file(work),
                              MAILBEND_TYPESAFE_CONTENT="body", MAILBEND_TYPESAFE_ZERO_RETENTION="1")
            invalid = [{"uid": 2, "uidvalidity": 9, "facts": True, "nested_message": True, **extra}
                       for extra in ({}, {"section": ""}, {"section": "1"},
                                     {"section": "1", "projection": "text"},
                                     {"projection": "html"}, {"projection": "metadata"})]
            invalid += [{"uid": 1, "facts": False}, args(uid=2, facts=False),
                        args(uid=2, facts="true"), args(uid=2, facts=None),
                        {"uid": 1, "facts": True, "nested_message": "true"},
                        {"uid": 1, "facts": True, "nested_message": None}]
            for request in invalid:
                start, recorded = len(server.log_records()), len(ts.records())
                code, actual = test.tool(server, "mail_get", request, **env)
                test.check("unsupported combined opt-ins refuse with no recorded mail or TypeSafe traffic",
                           code != 0 and set(actual) == {"error", "error_code", "retryable"} and
                           actual.get("error_code") == "invalid_argument"
                           and actual.get("retryable") is False and
                           len(server.log_records()) == start and len(ts.records()) == recorded, actual)
        finally:
            ts.stop()
        test.check("facts/nested compatibility leaves mailbox state unchanged",
                   server.st()["mailboxes"] == initial)
    finally:
        server.stop()


def attached_summaries(test, work):
    """attached_message_headers adds only sanitized key headers to attached-message entries."""
    inner = ("From: =?utf-8?Q?Inner=0D=0AX=E2=80=AE?= <inner@example.test>\r\n"
             "Subject: INNER_HEADER_MARKER\r\n\r\nINNER_BODY_MARKER")
    raw = ("From: parent@example.test\r\nSubject: parent\r\n"
           "Content-Type: multipart/mixed; boundary=b\r\n\r\n"
           "--b\r\nContent-Type: text/plain\r\n\r\nhello\r\n"
           "--b\r\nContent-Type: message/rfc822\r\n\r\n" + inner + "\r\n"
           "--b\r\nContent-Type: application/octet-stream; name=a.bin\r\n\r\nxx\r\n--b--\r\n")
    whole = {"uid": 1, "flags": [], "internaldate": "08-Nov-2026 12:00:00 +0000", "raw": raw}
    plain_entries = ('"attachments":[{"filename":"","content_type":"message/rfc822","size":' +
                     str(len(inner)) + '},{"filename":"a.bin","content_type":"application/octet-stream","size":2}]')
    summary = ',"message":{"from":"Inner  X <inner@example.test>","to":"","subject":"INNER_HEADER_MARKER",' \
              '"date":"","message_id":""}'
    at = plain_entries.index('},{')
    summarized = plain_entries[:at] + summary + plain_entries[at:]
    server = test.Server(work, fixture=fixture(test, [whole, message(inner.encode(), 2)]))
    try:
        initial = copy.deepcopy(server.st()["mailboxes"])
        start = len(server.log_records())
        status, legacy = wire(test, server, {"uid": 1, "uidvalidity": 9})
        legacy_commands = commands(server, start)
        test.check("whole read lists attached messages without summaries", status == 0 and
                   plain_entries in legacy and '"message"' not in legacy, legacy)
        status, rendered = wire(test, server, {"uid": 1, "uidvalidity": 9, "attached_message_headers": False})
        test.check("false attached_message_headers keeps literal whole bytes", status == 0 and rendered == legacy, rendered)
        start = len(server.log_records())
        status, rendered = wire(test, server, {"uid": 1, "uidvalidity": 9, "attached_message_headers": True})
        test.check("attached_message_headers adds only the sanitized summary", status == 0 and
                   rendered == legacy.replace(plain_entries, summarized), rendered)
        test.check("attached_message_headers keeps the whole-read commands",
                   commands(server, start) == legacy_commands, commands(server, start))
        for extra in ({"projection": "metadata"}, {"projection": "text"},
                      {"max_response_bytes": 100000}):
            code, actual = test.tool(server, "mail_get", {"uid": 1, "uidvalidity": 9,
                                     "attached_message_headers": True, **extra})
            test.check("attached_message_headers composes with " + ",".join(extra), code == 0 and
                       json.dumps(actual["attachments"], separators=(",", ":"), ensure_ascii=False)
                       == summarized[len('"attachments":'):], actual)
        invalid = [{"uid": 1, "uidvalidity": 9, "attached_message_headers": True, "section": section}
                   for section in ("list", "text", "1", "2")]
        invalid += [args(uid=2, attached_message_headers=True),
                    {"uid": 1, "attached_message_headers": "true"},
                    {"uid": 1, "attached_message_headers": None},
                    {"uid": 1, "attached_message_headers": 1}]
        for request in invalid:
            start = len(server.log_records())
            code, actual = test.tool(server, "mail_get", request)
            expected_keys = ({"error"} if type(request["attached_message_headers"]) is bool
                             else {"error", "error_code", "retryable"})
            test.check("invalid attached_message_headers refuses before mail IO",
                       code != 0 and set(actual) == expected_keys
                       and len(server.log_records()) == start, actual)
        ts = test.TypeSafe(work)
        try:
            for mode in ("headers", "body"):
                env = test.jev_env(ts, test.typesafe_key_file(work), MAILBEND_TYPESAFE_CONTENT=mode,
                                   MAILBEND_TYPESAFE_ZERO_RETENTION="1")
                sent = []
                for option in (False, True):
                    before = len(ts.requests())
                    code, actual = test.tool(server, "mail_get", {"uid": 1, "uidvalidity": 9,
                                             "attached_message_headers": option}, **env)
                    sent.append(json.dumps([x["body"] for x in ts.requests()[before:]], ensure_ascii=False))
                    annotation = actual.get("jev", {})
                    coverage = ("headers_only" if mode == "headers" else "partial") if option else None
                    test.check("attached_message_headers Jev read scope " + mode + " " + str(option),
                               code == 0 and annotation.get("status") == "checked" and
                               annotation.get("coverage") == coverage and
                               (SUMMARY_REASON in annotation.get("reasons", [])) == option, actual)
                test.check("attached_message_headers adds nothing to Jev requests " + mode,
                           sent[0] == sent[1] and "INNER_HEADER_MARKER" not in sent[1]
                           and "INNER_BODY_MARKER" not in sent[1], sent)
        finally:
            ts.stop()
        test.check("attached_message_headers leaves mailbox state unchanged", server.st()["mailboxes"] == initial)
    finally:
        server.stop()


def resource_reads(test, work, large=False):
    """Entity limits always run; the 16 MiB parse and view shapes only when large."""
    wide = b"Content-Type: multipart/mixed; boundary=b\r\n\r\n"
    attached = b"--b\r\nContent-Type: message/rfc822\r\n\r\nSubject: inner\r\n\r\nhello\r\n"
    entries = [{"filename": "", "content_type": "message/rfc822", "size": 23,
                "message": node("inner", "hello")} for _ in range(63)]
    shapes = [("entities-at", wide + b"--b\r\n\r\n\r\n" * 127 + b"--b--", node(), None),
              ("entities-over", wide + b"--b\r\n\r\n\r\n" * 128 + b"--b--", None, "128 MIME entity"),
              ("message-siblings-at", wide + attached * 63 + b"--b\r\n\r\n\r\n--b--",
               node(attachments=entries), None),
              ("message-siblings-over", wide + attached * 64 + b"--b--", None, "128 MIME entity")]
    if large:
        header = b"Content-Type: application/octet-stream\r\n\r\n"
        assert len(header) % 2 == 0
        body_size = (16777216 - len(header)) // 2
        binary = header + b"x" * body_size
        shapes += [("parse-at", binary, node(attachments=[{"filename": "", "content_type": "application/octet-stream", "size": body_size}]), None),
                   ("parse-over", header[:-4] + b" " + header[-4:] + b"x" * body_size,
                    None, "aggregate parse-byte"),
                   ("view-at", b"\r\n" + b"x" * 4194304, node(text="x" * 4194304), None),
                   ("view-over", b"\r\n" + b"x" * 4194305, None, "UTF-8 view"),
                   ("huge-header-at", b"Subject: " + b"h" * 4194304 + b"\r\n\r\n", node("h" * 998), None),
                   ("huge-header-over", b"Subject: " + b"h" * 4194305 + b"\r\n\r\n", None, "UTF-8 view")]
    for name, raw, expected, error in shapes:
        server = test.Server(work, fixture=fixture(test, [message(raw)]))
        try:
            code, actual = test.tool(server, "mail_get", args(max_bytes=16777216))
            test.check("nested resource " + name, (code != 0 and error in actual.get("error", "")) if error
                       else code == 0 and actual == result(expected))
        finally:
            server.stop()


def annotations(test, work):
    raw = b"Subject: INNER_HEADER_MARKER\r\n\r\nINNER_BODY_MARKER"
    expected = node("INNER_HEADER_MARKER", "INNER_BODY_MARKER")
    plain = test.plain_message(2, "ordinary", "VISIBLE_CONTROL")
    server = test.Server(work, fixture=fixture(test, [message(raw), plain]))
    key = test.typesafe_key_file(work)
    try:
        for scenario, mode in [("ok", "headers"), ("ok", "body"), ("status:503", "body"), ("malformed", "headers")]:
            ts = test.TypeSafe(work, scenario)
            try:
                env = test.jev_env(ts, key, MAILBEND_TYPESAFE_CONTENT=mode, MAILBEND_TYPESAFE_ZERO_RETENTION="1")
                code, actual = test.tool(server, "mail_get", args(), **env)
                annotation = actual.get("jev", {})
                reason = HEADER_REASON if mode == "headers" else BODY_REASON
                test.check("nested scoped Jev " + scenario + " " + mode, code == 0 and
                           actual.get("content") == expected and annotation.get("coverage") ==
                           ("headers_only" if mode == "headers" else "partial") and
                           annotation.get("status") == ("checked" if scenario == "ok" else "unchecked") and
                           reason in annotation.get("reasons", []) and
                           (scenario == "ok" or len(annotation["reasons"]) >= 2), actual)
                captured = json.dumps([x["body"] for x in ts.requests()], ensure_ascii=False)
                test.check("nested Jev never transmits inner markers", ts.requests() and
                           "INNER_HEADER_MARKER" not in captured and "INNER_BODY_MARKER" not in captured, captured)
                if scenario == "ok":
                    literal = result(expected)
                    literal["requests"] = [
                        {"messages": 1, "bytes": request["bytes"], "input_tokens": request["bytes"] // 4}
                        for request in ts.requests()
                    ]
                    literal["jev"] = {"status": "checked", "model": "jev-1.14.0", "content": mode,
                        "derived_from_untrusted_content": True, "decision": "proceeded",
                        "reasons": [reason] if mode == "headers" else [TEXT_REASON, reason],
                        "signals": {"reply_needed": "low", "action_required": "mid", "priority": "mid",
                                    "category": None, "needs_new_category": True,
                                    "suggested_action": "read_later"},
                        "coverage": "headers_only" if mode == "headers" else "partial"}
                    test.check("nested complete unbudgeted Jev literal " + mode,
                               code == 0 and len(literal["requests"]) == 1 and actual == literal, actual)
                    sized = with_budget(literal)
                    size = sized["response"]["max_bytes"]
                    code, budgeted = test.tool(server, "mail_get", args(max_response_bytes=size), **env)
                    test.check("nested final Jev scope included in exact fit " + mode,
                               code == 0 and budgeted == sized, budgeted)
                    code, budgeted = test.tool(server, "mail_get", args(max_response_bytes=size - 1), **env)
                    test.check("nested final Jev scope one byte short is atomic " + mode,
                               code != 0 and set(budgeted) == {"error"} and
                               "complete nested representation" in budgeted["error"], budgeted)
                if scenario == "ok" and mode == "body":
                    before = len(ts.requests())
                    test.tool(server, "mail_get", {"uid": 2, "uidvalidity": 9, "section": "text"}, **env)
                    test.check("Jev capture observes ordinary text positive control", "VISIBLE_CONTROL" in
                               json.dumps(ts.requests()[before:]))
                    before = len(ts.requests())
                    code, off = test.tool(server, "mail_get", args(), **{**env, "MAILBEND_TYPESAFE": "0"})
                    test.check("nested Jev off has no annotation or request", code == 0 and off == result(expected) and
                               len(ts.requests()) == before, off)
            finally:
                ts.stop()
    finally:
        server.stop()


def with_budget(literal):
    literal = copy.deepcopy(literal)
    literal["response"] = {"projection": "full", "max_bytes": 1000,
        "budget_scope": "result_json_utf8", "output_truncated": False,
        "request_more": "Use projection=full and raise max_response_bytes; raise max_bytes if truncated=true. For lists, reduce limit and keep the same checkpoint.",
        "content_complete": True}
    for _ in range(3):
        literal["response"]["max_bytes"] = len(json.dumps(literal, ensure_ascii=False, separators=(",", ":")).encode())
    assert len(json.dumps(literal, ensure_ascii=False, separators=(",", ":")).encode()) == literal["response"]["max_bytes"]
    return literal


def response_budget(test, work):
    server = test.Server(work, fixture=fixture(test, [message(b"Subject: inner\r\n\r\nhello")]))
    try:
        literal = with_budget(result(node("inner", "hello")))
        size = literal["response"]["max_bytes"]
        code, actual = test.tool(server, "mail_get", args(max_response_bytes=size))
        test.check("nested exact serialized fit", code == 0 and actual == literal, actual)
        code, actual = test.tool(server, "mail_get", args(max_response_bytes=size - 1))
        test.check("nested one byte short is atomic", code != 0 and set(actual) == {"error"} and
                   "complete nested representation" in actual["error"], actual)
    finally:
        server.stop()


def run(test, work, resources=False):
    for mode in ("cli", "mcp"):
        os.environ["MAILBEND_TEST_MCP"] = "1" if mode == "mcp" else "0"
        public_reads(test, work)
        legacy_reads(test, work)
        retired_facts_compatibility(test, work)
        attached_summaries(test, work)
        annotations(test, work)
        response_budget(test, work)
        resource_reads(test, work, large=resources)
