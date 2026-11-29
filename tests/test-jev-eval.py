#!/usr/bin/env python3
"""Offline checks for the maintainer Jev comparison."""

import argparse
import hashlib
import importlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from fake_typesafe import Fake, MODEL


def fake_contract():
    fake = Fake("synthetic-key", "ok", None, None)
    auth = "Bearer synthetic-key"
    for model in ("jev-1.13.0", MODEL):
        for levels in (1, 3, 10):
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
            assert replay.reply(raw, auth) == (200, response)
            assert replay.reply(raw, auth) == (200, response)
            assert replay.reply(raw + b" ", auth)[0] != 200


def load_evaluation():
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "jev-eval"))
    return importlib.import_module("evaluate")


def comparison_contract(evaluate):
    baseline = {
        ("classify", "keep-case", "injection"): ("low", "low"),
        ("classify", "keep-case", "verdict"): ("keep",),
        ("send", "private", "gate"): ("vetoed",),
    }
    candidate = {
        **baseline,
        ("classify", "keep-case", "injection"): ("high", "high"),
        ("classify", "keep-case", "verdict"): ("safe_to_delete",),
        ("send", "private", "gate"): ("cleared",),
    }
    comparison = evaluate.compare(baseline, candidate)
    assert comparison["questions"]["classify/injection"]["band_flips"] == 1
    assert len(comparison["decision_flips"]) == 2
    labels = {"keep-case": {"keep": True}, "private": {"veto": True}}
    assert evaluate.safety_errors(baseline, labels) == []
    assert len(evaluate.safety_errors(candidate, labels)) == 2


def bend_contract(evaluate, binary):
    corpus = list(evaluate.incoming())
    assert len(corpus) == len({case["id"] for case in corpus}) == 200
    mails = [case for case in corpus if case["id"] in {"receipt", "ja-receipt"}]
    sends = [case for case in evaluate.outgoing() if case["veto"]][:1]
    fake = Fake("synthetic-key", "ok", None, None)
    ids = {case["input"]["uid"]: case["id"] for case in mails}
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
                if ids[uid] == "ja-receipt":
                    assert "領収書" in mail["text"]
                    japanese_seen.add(body["model"])
                prefix = f"u{uid}_"
                if prefix + "disposable" in answers:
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
    assert {row["mode"] for row in report["new_false_clears"]} == {"classify", "send"}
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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path)
    args = parser.parse_args()
    fake_contract()
    print("PASS fake TypeSafe score and replay contracts for both pinned models")
    evaluate = load_evaluation()
    comparison_contract(evaluate)
    print("PASS model comparison detects band flips and new unsafe decisions")
    if args.binary:
        bend_contract(evaluate, args.binary)
        print("PASS real Bend requests and decisions, multilingual text and answering model")
