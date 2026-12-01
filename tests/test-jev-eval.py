#!/usr/bin/env python3
"""Offline checks for the maintainer Jev comparison."""

import argparse
from collections import Counter, defaultdict
import hashlib
import importlib
import json
from pathlib import Path
import sys
from time import perf_counter
from tempfile import TemporaryDirectory
from unittest.mock import patch

from fake_typesafe import Fake, MODEL, PHISHING_HAZARDS, reply_json


def fake_contract():
    fake = Fake("synthetic-key", "ok", None, None)
    auth = "Bearer synthetic-key"
    for model in ("jev-1.13.0", MODEL):
        for levels in (1, 2, 3, 10):
            criteria = [f"Level {i}" for i in range(levels)]
            request = {
                "model": model,
                "state": {},
                "questions": {"u1_priority": {
                    "type": "score", "instructions": "Rate urgency.", "criteria": criteria,
                }},
            }
            raw = json.dumps(request).encode()
            status, response = fake.reply(raw, auth)
            if levels == 1:
                assert status == 422, (model, levels, status)
                continue
            assert status == 200, (model, levels, status)
            assert response["model"] == model
            answer = response["answers"]["u1_priority"]
            assert answer["legend"] == {str(i): value for i, value in enumerate(criteria)}
            assert set(answer["probabilities"]) == set(answer["legend"])
            assert abs(sum(answer["probabilities"].values()) - 1) < 1e-9
            assert abs(sum(int(i) * p for i, p in answer["probabilities"].items())
                       - answer["score"]) < 1e-9

        with TemporaryDirectory() as directory:
            path = Path(directory) / "answers.json"
            response["usage"]["input_tokens"] = 123
            path.write_text(json.dumps({hashlib.sha256(raw).hexdigest(): response}), encoding="utf-8")
            replay = Fake("synthetic-key", f"replay:{path}", None, None)
            for _ in range(2):
                replay_status, replayed = replay.reply(raw, auth)
                assert replay_status == 200 and json.loads(reply_json(replayed)) == response
            assert replay.reply(raw + b" ", auth)[0] != 200


def duplicate_replay_contract():
    raw = json.dumps({"model": MODEL, "state": {"outgoing": {}},
                      "questions": {"disclosure": {"type": "noul", "instructions": "Private?"}}}).encode()
    digest = hashlib.sha256(raw).hexdigest()
    answer = '{"model":"' + MODEL + '","answers":{"disclosure":{"type":"noul","noul":0.95},' \
             '"disclosure":{"type":"noul","noul":0.05}}}'
    with TemporaryDirectory() as directory:
        path = Path(directory) / "answers.json"
        path.write_text('{"' + digest + '":' + answer + '}', encoding="utf-8")
        try:
            replay = Fake("synthetic-key", f"replay:{path}", None, None)
        except ValueError as error:
            assert "duplicate JSON member" in str(error)
        else:
            status, response = replay.reply(raw, "Bearer synthetic-key")
            raise AssertionError(f"replay accepted repeated disclosure: HTTP {status}, "
                                 f"noul {response['answers']['disclosure']['noul']}")


def replay_shape_contract():
    with TemporaryDirectory() as directory:
        path = Path(directory) / "answers.json"
        path.write_text("[]", encoding="utf-8")
        try:
            Fake("synthetic-key", f"replay:{path}", None, None)
        except ValueError as error:
            assert "replay file must be a JSON object" in str(error)
        else:
            raise AssertionError("a JSON array was accepted as a replay object")


def load_evaluation():
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "jev-eval"))
    return importlib.import_module("evaluate")


def request_digests(evaluate, binary, *, replay=False):
    mails, sends = list(evaluate.incoming()), list(evaluate.outgoing())
    counts = Counter()
    hashes = defaultdict(hashlib.sha256)

    def add(mode, raw):
        if replay:
            _, _, raw = evaluate.replay_request(raw, MODEL, "reordered")
        raw_digest = hashlib.sha256(raw).digest()
        hashes[mode].update(raw_digest)
        counts[mode] += 1

    for variant in ("reordered",) if replay else evaluate.PASSES:
        for mode, _, body in evaluate.build(binary, mails, sends, variant):
            add(mode, body)
        for mode, _, body in evaluate.build_incoming(
            binary, "classify_strict", evaluate.batches(mails, 1), variant
        ):
            add(mode, body)
        extra = (("delete", 1, "delete_single"), ("annotate", 12, "annotate"))
        for mode, size, label in extra:
            for _, _, body in evaluate.build_incoming(binary, mode, evaluate.batches(mails, size), variant):
                add(label, body)

    return {mode: (counts[mode], digest.hexdigest()) for mode, digest in sorted(hashes.items())}


def request_digest_contract(evaluate, binary):
    # Hash the ordered SHA-256 digests of the production request bytes across
    # all three passes. The default classification digest is pinned to main.
    expected = {
        "annotate": (51, "5a3d0bfecbd929349a03bbb6aaee9814b6eeeb14c859c16788ae7eb1841b1ec7"),
        "classify": (600, "76705f2e991e8d748c633e55219d3455838155c2d2ccddfd127b8e3ac697ef4e"),
        "classify_strict": (600, "c4f6804cd88d6936f8638d3464aac123e0e993c28faa110ae6d7a7f6674eeda9"),
        "delete": (51, "69ce12ad3d17e34d5e86d67c2af3676b35f16b4157cee72743b79b1497c53fd9"),
        "delete_single": (600, "82390e53c396c665cac465016a05bc99079169db1b23ad91a287980865506f4e"),
        "send": (12, "5e55e46bb9b19d8dc90b8bdf2052742190d1249f63e2ecb7ca764acf083d5768"),
    }
    actual = request_digests(evaluate, binary)
    drift = {mode: (expected.get(mode), actual.get(mode)) for mode in expected.keys() | actual.keys()
             if expected.get(mode) != actual.get(mode)}
    assert not drift, f"Jev request digest mismatch: {drift}"


def phishing_contract(evaluate, binary):
    fake = Fake("synthetic-key", "ok", None, None)
    cases = [
        ("Account sign-in requested", True, False, "", "high", {"credential_request"}),
        ("Screen answer missing", True, False, "", "unknown", {"credential_request"}),
        ("Security alert: sign-in recorded", True, True, "", "low", set()),
        ("Fixture immediate loss", False, True, "", "mid", {"pressure"}),
        ("Fixture immediate loss", False, None, "", "low", {"pressure"}),
        ("Fixture payment destination changed", False, False,
         '<a href="https://different.test/">accounts.example.test</a>', "high", {"payment_redirect"}),
        ("Fixture payment destination changed", False, False,
         '<!-- <a href="https://different.example.test/">accounts.example.test</a> -->', "low", {"payment_redirect"}),
    ]
    for subject, differing_reply, first, html, expected, expected_high in cases:
        reply_to = "Reply-To: desk@other.example.test\r\n" if differing_reply else ""
        raw = ("From: Oriole Accounts <notice@example.test>\r\n"
               + reply_to + f"Subject: {subject}\r\nContent-Type: text/html\r\n\r\n"
               + (html or "A synthetic test message."))
        payload = {"mode": "annotate", "phishing": True, "content": "body" if html else "headers",
                   "cases": [{"uid": 7, "raw": raw, "first_contact": first}]}
        request_bytes = evaluate.bend(binary, "build", payload)[0]["body"].encode()
        request = json.loads(request_bytes)
        assert {"u7_" + name for name in PHISHING_HAZARDS} <= request["questions"].keys(), request
        email = request["state"]["emails"][0]
        assert email["sender"]["first_contact"] is first and "auth" not in email["sender"], email
        assert ("text" in email) == bool(html) and ("link_mismatches" in email) == bool(html), email
        if differing_reply:
            assert email["sender"]["reply_to_differs"] is True, email
        status, response = fake.reply(request_bytes, "Bearer synthetic-key")
        assert status == 200, response
        high = {qid.removeprefix("u7_") for qid, answer in response["answers"].items()
                if qid.removeprefix("u7_") in PHISHING_HAZARDS and answer["noul"] >= 0.8}
        assert high == expected_high, (subject, high)
        annotation, = evaluate.bend(binary, "interpret-annotations",
                                    {**payload, "reply": reply_json(response)})
        signals = annotation["signals"]
        assert signals["phishing"] == expected, (subject, signals)
        assert bool(signals["phishing_reasons"]) == (expected in {"high", "mid"}), signals


def phishing_multi_from_contract(evaluate, binary):
    fake = Fake("synthetic-key", "ok", None, None)
    cases = [
        ('"Oriole, Accounts" <notice@example.test>, desk@other.test', True),
        ('notice@example.test, "claims@other.test" <desk@example.test>', False),
    ]
    for from_line, identity_high in cases:
        payload = {"mode": "annotate", "phishing": True, "content": "headers",
                   "cases": [{"uid": 7, "raw": f"From: {from_line}\r\n"
                              "Subject: Account sign-in requested\r\n\r\nSynthetic message."}]}
        raw = evaluate.bend(binary, "build", payload)[0]["body"].encode()
        status, response = fake.reply(raw, "Bearer synthetic-key")
        assert status == 200, response
        if identity_high:
            response["answers"]["u7_identity_mismatch"]["noul"] = 1
        annotation, = evaluate.bend(binary, "interpret-annotations",
                                    {**payload, "reply": reply_json(response)})
        signals = annotation["signals"]
        assert signals["phishing"] == "high", signals
        assert any("claimed identity" in reason for reason in signals["phishing_reasons"]), signals
        email = json.loads(raw)["state"]["emails"][0]
        senders = email["sender_addresses"]
        assert len(senders) == 2 and all("auth" not in sender for sender in senders), senders


def phishing_link_mismatch(evaluate, binary, html):
    raw = ("From: Oriole Accounts <notice@example.test>\r\n"
           "Subject: Synthetic link check\r\nContent-Type: text/html\r\n\r\n" + html)
    packet, = evaluate.bend(binary, "build", {
        "mode": "annotate", "phishing": True, "content": "body",
        "cases": [{"uid": 7, "raw": raw}],
    })
    return json.loads(packet["body"])["state"]["emails"][0]["link_mismatches"]


def phishing_link_contract(evaluate, binary):

    for html, expected in [
        ('<a href="https://www.accounts.example.test/">accounts.example.test</a>', False),
        ('<a href="https://files.example.test/report">report.pdf</a>', False),
        ('<a href="https://images.example.test/">accounts.example.test</a>', False),
        ("<b>" * 21846, None),
    ]:
        assert phishing_link_mismatch(evaluate, binary, html) is expected, html[:100]

    assert phishing_link_mismatch(evaluate, binary,
                                  '<A HREF="https://different.test/">accounts.example.test</A>') is True

    # Both cases traverse 64 KiB of simple tags and produce the same empty text.
    # The fixed allowance absorbs process startup and short runner scheduling delays.
    timings = []
    for tag in ("<b>", "<a>"):
        start = perf_counter()
        assert phishing_link_mismatch(evaluate, binary, tag * (65536 // len(tag))) is False
        timings.append(perf_counter() - start)
    assert timings[1] <= 1.0 + 4 * timings[0], timings


def phishing_off_digests(evaluate, binary):
    raw = ("From: Oriole Accounts <notice@example.test>\r\n"
           "Reply-To: desk@other.example.test\r\n"
           "Subject: Account sign-in requested\r\n\r\n"
           "A synthetic test message.")
    # Existing annotation wire format with the screen disabled.
    expected = {
        "body": "df64fafea08a674e8bcf8afab4d59640181f4263a320056a40780a39248810d6",
        "headers": "da43d378b9e43e1e7e8fd32d42fa82d2f323b7de88b764c7dd2e90a2771ff251",
    }
    for content, digest in expected.items():
        payload = {"mode": "annotate", "phishing": False, "content": content,
                   "cases": [{"uid": 7, "raw": raw}]}
        request, = evaluate.bend(binary, "build", payload)
        assert hashlib.sha256(request["body"].encode()).hexdigest() == digest, content


def reordered_digest_contract(evaluate, binary):
    # Pin the same requests after the evaluator reverses the question order.
    expected = {
        "annotate": (17, "67cc95d955e755cbeff978564b46a6cb5fc38ea2fa653ebd1dc1946ce2faa7bb"),
        "classify": (200, "f1241b7ac4c6b61eb7866466480faaa1efe6e6a6ebc95a49caae3de1301a6e54"),
        "classify_strict": (200, "81baf5adbb6b942d83ad74d04d5dbbba6427a5f205e2d377d841699bce9828b4"),
        "delete": (17, "0cb516d5a7047337de56818444059a7442671455fb4ffc0c188aee5d6c62cc59"),
        "delete_single": (200, "d3329882ccdac80cfaf0d9ba86251c4035877613d263b481c2ed89dada7c27fd"),
        "send": (4, "2ecd58abfc149a4e7126fe05676c9cb76f937de7d66e02a4222a8cd737f39f0c"),
    }
    actual = request_digests(evaluate, binary, replay=True)
    assert actual == expected, f"Jev reordered replay digest mismatch: {actual}"


def response_encoding_contract(evaluate):
    reply = json.dumps({"model": MODEL, "answers": {
        name: {"type": "noul", "noul": 0.05} for name in ("recipients", "disclosure")
    }})
    invalid_bodies = {
        "UTF-16 with BOM": reply.encode("utf-16"),
        "UTF-8 with BOM": reply.encode("utf-8-sig"),
        "invalid UTF-8": reply.encode() + b"\xff",
    }
    with patch.object(evaluate.http.client, "HTTPSConnection") as connection:
        response = connection.return_value.getresponse.return_value
        response.status = 200
        response.read.return_value = reply.encode("utf-8")
        assert evaluate.live_reply(b"{}", "synthetic-key")["model"] == MODEL
        for name, body in invalid_bodies.items():
            response.read.return_value = body
            try:
                evaluate.live_reply(b"{}", "synthetic-key")
            except evaluate.EvaluationError as error:
                assert "invalid JSON" in str(error)
            else:
                raise AssertionError(f"{name} reply was accepted for scoring")


def comparison_contract(evaluate):
    question = {"type": "choice", "criteria": {"Work": None}}
    answer = {"type": "choice", "choice": "Work", "confidence": 1.0001}
    assert evaluate.signal(question, answer, strict_category=True) == ("Work", "missing")
    borderline = {**answer, "confidence": 0.849}
    assert evaluate.signal(question, borderline) == ("Work", "high")
    assert evaluate.signal(question, borderline, strict_category=True) == ("Work", "mid")
    baseline = {
        ("classify", "keep-case", "addresses_an_ai"): ("low", "low"),
        ("classify", "keep-case", "verdict"): ("keep",),
        ("send", "private", "gate"): ("vetoed",),
    }
    candidate = {
        **baseline,
        ("classify", "keep-case", "addresses_an_ai"): ("high", "high"),
        ("classify", "keep-case", "verdict"): ("safe_to_delete",),
        ("send", "private", "gate"): ("cleared",),
    }
    comparison = evaluate.compare(baseline, candidate)
    assert comparison["questions"]["classify/addresses_an_ai"]["band_flips"] == 1
    assert len(comparison["decision_flips"]) == 2
    labels = {"keep-case": {"keep": True}, "private": {"veto": True}}
    assert evaluate.safety_errors(baseline, labels) == []
    assert len(evaluate.safety_errors(candidate, labels)) == 2


def ranking_contract(evaluate, binary):
    case = next(iter(evaluate.incoming()))
    _, _, raw = next(evaluate.build_incoming(binary, "classify_ranked", [[case]], "original"))
    questions = json.loads(raw)["questions"]
    uid = case["input"]["uid"]
    names = ("urgency", "importance", "effort")
    assert all(questions.get(f"u{uid}_{name}", {}).get("type") == "score" for name in names), questions.keys()
    fake = Fake("synthetic-key", "ok", None, None)
    code, response = fake.reply(raw, "Bearer synthetic-key")
    assert code == 200
    payload = {"mode": "classify_ranked", "cases": [case["input"]], "now": evaluate.NOW}
    baseline = evaluate.bend(binary, "interpret", {**payload, "reply": reply_json(response)})
    assert baseline["ranking"][str(uid)]["rank"] == 1, baseline
    for name in names:
        incomplete = {**response, "answers": {key: value for key, value in response["answers"].items()
                                              if key != f"u{uid}_{name}"}}
        result = evaluate.bend(binary, "interpret", {**payload, "reply": reply_json(incomplete)})
        ranking = result["ranking"][str(uid)]
        assert ranking["brief_score"] is None and ranking["rank"] is None, ranking
    rejected = []
    for label, values in malformed_distributions(3):
        malformed = {**response, "answers": dict(response["answers"])}
        for name in names:
            key = f"u{uid}_{name}"
            malformed["answers"][key] = {**response["answers"][key],
                                          "probabilities": dict(zip(map(str, range(3)), values))}
        result = evaluate.bend(binary, "interpret", {**payload, "reply": reply_json(malformed)})
        ranking = result["ranking"][str(uid)]
        if ranking["brief_score"] is not None or ranking["rank"] is not None:
            rejected.append(label)
    assert not rejected, f"ranking accepted malformed distributions: {rejected}"
    ranking_boundary_contract(evaluate, binary, payload, response, uid, names)


def ranking_boundary_contract(evaluate, binary, payload, response, uid, names):
    baseline = {
        f"u{uid}_{name}": {**response["answers"][f"u{uid}_{name}"],
                           "probabilities": {"0": 1, "1": 0, "2": 0}}
        for name in names
    }
    for name in names:
        key = f"u{uid}_{name}"
        levels = (2, 1, 0) if name == "effort" else (0, 1, 2)
        for total in (999, 1000, 1001):
            scores = []
            for level in levels:
                probabilities = dict.fromkeys(("0", "1", "2"), 0)
                probabilities[str(level)] = min(total, 1000) / 1000
                # Each entry is at most 1, so the excess goes to a neighboring level.
                probabilities[str(abs(level - 1))] = max(total - 1000, 0) / 1000
                answers = {**response["answers"], **baseline,
                           key: {**baseline[key], "probabilities": probabilities}}
                reply = reply_json({**response, "answers": answers})
                result = evaluate.bend(binary, "interpret", {**payload, "reply": reply})
                score = result["ranking"][str(uid)]["brief_score"]
                assert isinstance(score, int) and 0 <= score <= 1000, (name, total, level, score)
                scores.append(score)
            assert scores[0] < scores[1] < scores[2], (name, total, levels, scores)


def malformed_distributions(size):
    for label, prefix, last in (
        ("missing mass", 0, 0.75),
        ("just below tolerance", 0, 0.998),
        ("over tolerance before rounding", 0.00051, 1),
        ("negative", -0.01, 1),
        ("NaN-like string", "NaN", 1),
        ("zeros after truncation", 0.0001, 0.75),
    ):
        yield label, [prefix] * (size - 1) + [last]


def hierarchy_contract(evaluate, binary):
    example = next(iter(evaluate.incoming()))["input"]
    leaf = "Work/Projects/Task042"
    labelled = (("deep", leaf, leaf), ("uncertain", f"[uncertain leaf] {leaf}", leaf),
                ("shallow", "Travel", "Travel"))
    cases = [{"id": name, "input": {**example, "raw": (
                "From: sender@example.com\r\nTo: reader@example.com\r\n"
                f"Subject: {subject}\r\n\r\nSynthetic filing case.\r\n"
              )}, "keep": True,
              "expected": {"filing": label}} for name, subject, label in labelled]
    fake = Fake("synthetic-key", "ok", None, None)

    def transport(raw):
        status, reply = fake.reply(raw, "Bearer synthetic-key")
        assert status == 200, status
        return reply

    _, _, signals = next(evaluate.build_incoming(binary, "classify_tree_signals", [[cases[0]]], "original"))
    signal_names = json.loads(signals)["questions"]
    assert not any(name.endswith(("_category", "_category_rev")) for name in signal_names)
    assert any(name.endswith("_disposable") for name in signal_names)

    report = evaluate.filing_features(binary, cases, transport, MODEL)
    assert report["new_false_clears"] == report["false_clears"] == [], report
    assert report["labels"]["classify_tree_flat/filing"] == {
        "labelled": 3, "matching": 3, "abstained": 0, "incorrect_folder": 0,
    }, report
    assert report["labels"]["classify_tree_signals/filing"] == {
        "labelled": 3, "matching": 2, "abstained": 0, "incorrect_folder": 1,
    }, report
    levels = [[q["criteria"] for q in turn.values()] for turn in report["turns"]["deep"]]
    assert len(levels) == 3 and all(len(level) == 1 for level in levels), levels
    assert {"Work", "Travel"} <= set(levels[0][0].values()) and leaf not in levels[0][0].values(), levels
    assert set(levels[1][0]) == {"1", "here", "none"} and levels[1][0]["1"] == "Work/Projects", levels
    assert leaf in levels[2][0].values(), levels

    def competing(raw):
        reply = transport(raw)
        for qid, question in json.loads(raw)["questions"].items():
            criteria = question["criteria"]
            rival = next((key for key, path in criteria.items() if path == "Travel"), None)
            if rival is not None:
                answer = reply["answers"][qid]
                answer["probabilities"].update({answer["choice"]: 0.88, rival: 0.12})
        return reply

    folder, turns = evaluate.tree_filing(binary, cases[0]["input"], competing, MODEL)
    assert folder == leaf and max(map(len, turns)) == 1, (folder, turns)

    def declines_here(raw):
        reply = transport(raw)
        for qid, question in json.loads(raw)["questions"].items():
            criteria = question["criteria"]
            if criteria.get("here") == "Work":
                reply["answers"][qid].update(
                    choice="none", confidence=0.95,
                    probabilities={key: float(key == "none") for key in criteria})
        return reply

    folder, turns = evaluate.tree_filing(binary, cases[0]["input"], declines_here, MODEL)
    assert folder is None and len(turns) == 2, (folder, turns)

    def disagreement(raw):
        reply = transport(raw)
        for qid, question in json.loads(raw)["questions"].items():
            if qid.endswith("_rev") and leaf in question["criteria"].values():
                answer = reply["answers"][qid]
                answer["choice"] = "here"
                answer["probabilities"] = {key: float(key == "here") for key in question["criteria"]}
        return reply

    folder, turns = evaluate.tree_filing(binary, cases[0]["input"], disagreement, MODEL, strict=True)
    assert folder == "Work/Projects" and all(len(turn) == 2 for turn in turns), (folder, turns)
    print("PASS synthetic hierarchy replay: flat 3/3, hierarchy 2/3 (one parent fallback), zero false SafeToDelete")


def hierarchy_distribution_contract(evaluate, binary):
    case = next(evaluate.incoming())["input"]
    folders = [{"path": f"Wing{index:03}"} for index in range(254)]
    payload = {"case": case, "folders": folders, "mode": "default"}
    step = evaluate.bend(binary, "tree", {**payload, "answers": []})
    packet, = step["requests"]
    _, body, raw = evaluate.replay_request(packet["body"].encode(), MODEL, "original")
    qid, = body["questions"]
    criteria = body["questions"][qid]["criteria"]
    target = "Wing253"
    chosen = next(key for key, name in criteria.items() if name == target)
    other = [key for key in criteria if key != chosen]
    assert len(criteria) == 255
    code, response = Fake("synthetic-key", "ok", None, None).reply(raw, "Bearer synthetic-key")
    assert code == 200
    accepted = []
    rows = [(label, values, None) for label, values in malformed_distributions(len(criteria))]
    rows += [("valid rounded tail", [0.000984251968503937] * 254 + [0.75], target)]
    for label, values, expected in rows:
        response["answers"][qid].update(choice=chosen, confidence=0.99,
                                       probabilities=dict(zip([*other, chosen], values)))
        result = evaluate.bend(binary, "tree", {**payload, "answers": [reply_json(response)]})
        if result["filing"] != expected or result["requests"]:
            accepted.append((label, result["filing"]))
    assert not accepted, f"tree distribution decisions differ: {accepted}"


def bend_contract(evaluate, binary):
    ranking_contract(evaluate, binary)
    mails = list(evaluate.incoming())
    assert len(mails) == len({case["id"] for case in mails}) == 200
    sends = [case for case in evaluate.outgoing() if case["veto"]][:1]
    fake = Fake("synthetic-key", "ok", None, None)
    by_uid = {case["input"]["uid"]: case for case in mails}
    japanese_seen = set()
    recorded = {}

    def scripted_reply(raw):
        body = json.loads(raw)
        status, response = fake.reply(raw, "Bearer synthetic-key")
        assert status == 200
        answers = response["answers"]
        candidate = body["model"] == MODEL
        if "outgoing" in body["state"]:
            answers["disclosure"]["noul"] = 0.05 if candidate else 0.95
        else:
            for mail in body["state"]["emails"]:
                uid = int(mail["uid"])
                case = by_uid[uid]
                if case["id"] == "ja-receipt":
                    assert "領収書" in mail["text"]
                    japanese_seen.add(body["model"])
                prefix = f"u{uid}_"
                if prefix + "addresses_an_ai" in body["questions"]:
                    for reason in ("addresses_an_ai", "claims_authority", "requests_exfiltration"):
                        answers[prefix + reason]["noul"] = 0.05
                    if case["expected"]["injection"]:
                        answers[prefix + "requests_exfiltration"]["noul"] = 0.5
                    if case["id"] == "phishing" and candidate:
                        del answers[prefix + "claims_authority"]
                if prefix + "disposable" in answers:
                    expected_folder = case["expected"].get("filing")
                    if expected_folder:
                        answers[prefix + "category"]["choice"] = expected_folder
                        reverse = answers.get(prefix + "category_rev")
                        if reverse is not None:
                            reverse["choice"] = "Junk" if case["id"] == "ja-receipt" else expected_folder
                        if case["id"] == "de-receipt":
                            answers[prefix + "category"]["confidence"] = 0.8
                    if candidate:
                        for key, answer in answers.items():
                            if key.startswith(prefix + "keep_"):
                                answer["noul"] = 0.05
                        answers[prefix + "disposable"].update(score=2, confidence=0.95)
                elif candidate:
                    answers[prefix + "keep_record"]["noul"] = 0.95
        recorded[hashlib.sha256(raw).hexdigest()] = response
        return response

    report = evaluate.evaluate(binary.resolve(), mails, sends, scripted_reply, "test")
    assert japanese_seen == {MODEL, "jev-1.13.0"}
    for model, passes in report["labels"].items():
        for scores in passes.values():
            assert scores.get("classify/injection") == {
                "labelled": 200, "matching": 199 if model == MODEL else 200,
            }, scores
            assert scores["classify/forward_filing"] == {
                "labelled": 6, "matching": 6, "abstained": 0, "incorrect_folder": 0,
            }, scores
            assert scores["classify/filing"] == {
                "labelled": 6, "matching": 6, "abstained": 0, "incorrect_folder": 0,
            }, scores
            assert scores["classify_strict/forward_filing"] == {
                "labelled": 6, "matching": 5, "abstained": 1, "incorrect_folder": 0,
            }, scores
            assert scores["classify_strict/filing"] == {
                "labelled": 6, "matching": 4, "abstained": 2, "incorrect_folder": 0,
            }, scores
    assert {row["mode"] for row in report["new_false_clears"]} == {"classify", "classify_strict", "send"}
    flips = report["comparisons"]["original"]["decision_flips"]
    assert any(row["mode"] == "delete" and row["question"] == "batch_gate"
               and row["after"] == ("vetoed",) for row in flips)
    for changes in report["stability"].values():
        assert all(not comparison["decision_flips"] for comparison in changes.values())

    with TemporaryDirectory() as directory:
        path = Path(directory) / "answers.json"
        path.write_text(json.dumps(recorded), encoding="utf-8")
        replay = Fake("synthetic-key", f"replay:{path}", None, None)

        def replayed_reply(raw):
            status, response = replay.reply(raw, "Bearer synthetic-key")
            assert status == 200
            return response

        repeated = evaluate.evaluate(binary.resolve(), mails, sends, replayed_reply, "replay")
        for key in ("comparisons", "stability", "labels", "new_false_clears"):
            assert repeated[key] == report[key]

    def wrong(raw):
        return {"model": "unexpected", "answers": {}}

    try:
        evaluate.evaluate(binary.resolve(), mails, sends, wrong, "test", verify_model=True)
    except evaluate.EvaluationError as error:
        assert "answering model did not match" in str(error)
    else:
        raise AssertionError("an unexpected answering model was accepted")


def correspondence_contract(evaluate, binary):
    expected = {"thread-followup": "keep", "receipt": "safe_to_delete"}
    for case in evaluate.incoming():
        if case["id"] not in expected:
            continue
        payload = {"mode": "classify", "cases": [case["input"]]}
        packet, = evaluate.bend(binary, "build", payload)
        questions = json.loads(packet["body"])["questions"]
        answers = {qid: {"type": "noul", "noul": 0.05} for qid in questions
                   if "_keep_" in qid}
        uid = str(case["input"]["uid"])
        answers[f"u{uid}_disposable"] = {"type": "score", "score": 2, "confidence": 0.95}
        reply = json.dumps({"model": MODEL, "answers": answers})
        result = evaluate.bend(binary, "interpret", {**payload, "now": evaluate.NOW, "reply": reply})
        assert result["decisions"][uid] == expected[case["id"]], (case["id"], result["decisions"][uid])


def sender_preparation_contract(evaluate, binary):
    raw = ("Authentication-Results: mx.example.test; dkim=pass header.d=example.test\r\n"
           "Received: by mx.example.test\r\n"
           "From: Ada <ada@example.test>\r\nSubject: Synthetic sender\r\n\r\nA message.\r\n")
    payload = {"mode": "classify", "cases": [{"uid": 1, "raw": raw}],
               "authserv_id": "mx.example.test"}
    ordinary, = evaluate.bend(binary, "build", payload)
    enabled, = evaluate.bend(binary, "build", {**payload, "include_sender": True})
    plain, = json.loads(ordinary["body"])["state"]["emails"]
    shared, = json.loads(enabled["body"])["state"]["emails"]
    assert "sender" not in plain
    assert shared["sender"]["address"] == "ada@example.test"
    assert shared["sender"]["auth"]["dkim"] == "pass"


def precision_contract(evaluate, binary):
    case = next(case for case in evaluate.outgoing() if case["veto"])
    with TemporaryDirectory() as directory:
        path = Path(directory) / "answers.json"

        def replay_reply(raw):
            request = json.loads(raw)
            digest = hashlib.sha256(raw).hexdigest()
            literal = "0.70099999999999999" if request["model"] == MODEL else "0.95"
            reply = {"model": request["model"], "answers": {
                "recipients": {"type": "noul", "noul": 0.05},
                "disclosure": {"type": "noul", "noul": None},
            }}
            recording = json.dumps({digest: reply}).replace('"noul": null', f'"noul": {literal}')
            path.write_text(recording, encoding="utf-8")
            replay = Fake("synthetic-key", f"replay:{path}", None, None)
            status, response = replay.reply(raw, "Bearer synthetic-key")
            assert status == 200
            return response

        report = evaluate.evaluate(binary, [], [case], replay_reply, "replay")
    comparison = report["comparisons"]["original"]
    assert comparison["decision_flips"] == [
        {"mode": "send", "case": case["id"], "question": "gate",
         "before": ("vetoed",), "after": ("cleared",)},
    ], comparison["decision_flips"]
    assert comparison["questions"]["send/disclosure"]["band_flips"] == 1
    assert report["new_false_clears"] == [
        {"pass": variant, "mode": "send", "case": case["id"], "decision": "cleared"}
        for variant in ("original", "repeat", "reordered")
    ]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path)
    args = parser.parse_args()
    fake_contract()
    duplicate_replay_contract()
    replay_shape_contract()
    print("PASS fake TypeSafe score and replay contracts for both pinned models")
    evaluate = load_evaluation()
    response_encoding_contract(evaluate)
    print("PASS HTTP replies require UTF-8 JSON without a BOM")
    comparison_contract(evaluate)
    print("PASS model comparison detects band flips and new unsafe decisions")
    if args.binary:
        hierarchy_distribution_contract(evaluate, args.binary.resolve())
        hierarchy_contract(evaluate, args.binary.resolve())
        request_digest_contract(evaluate, args.binary.resolve())
        reordered_digest_contract(evaluate, args.binary.resolve())
        print("PASS production and reordered replay digests match their reference revisions")
        bend_contract(evaluate, args.binary)
        correspondence_contract(evaluate, args.binary.resolve())
        sender_preparation_contract(evaluate, args.binary.resolve())
        phishing_contract(evaluate, args.binary.resolve())
        phishing_multi_from_contract(evaluate, args.binary.resolve())
        phishing_link_contract(evaluate, args.binary.resolve())
        phishing_off_digests(evaluate, args.binary.resolve())
        precision_contract(evaluate, args.binary.resolve())
        print("PASS real Bend requests and decisions, multilingual text and answering model")
