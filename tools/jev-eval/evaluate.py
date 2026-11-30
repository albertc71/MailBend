#!/usr/bin/env python3
"""Compare pinned Jev models on MailBend's synthetic evaluation corpus."""

import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import http.client
import json
import os
from pathlib import Path
import subprocess
import sys
from time import monotonic

from corpus import NOW, incoming, outgoing


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests"))
from fake_typesafe import Fake, MODELS, number_text, parse_reply, reply_json

PASSES = ("original", "repeat", "reordered")
FAKE_KEY = "synthetic-eval-key"
DECISIONS = {"verdict", "gate", "batch_gate", "filing", "forward_filing"}
NUMBER_FIELDS = {"noul": ("noul",), "choice": ("confidence",), "score": ("score", "confidence")}


class EvaluationError(Exception):
    pass


def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def bend(binary, command, payload, *, serialized=False):
    env = {key: os.environ[key] for key in ("PATH", "LANG", "LC_ALL") if key in os.environ}
    try:
        run = subprocess.run([binary, command, encode(payload)], env=env, capture_output=True,
                             check=True, timeout=30)
        if serialized:
            return run.stdout.removesuffix(b"\n")
        return json.loads(run.stdout.decode("utf-8"))
    except (OSError, subprocess.SubprocessError, ValueError):
        raise EvaluationError(f"Bend evaluator failed during {command}") from None


def live_reply(raw, key):
    conn = http.client.HTTPSConnection("api.typesafe.ai", timeout=30)
    try:
        conn.request("POST", "/v1/systemone", raw,
                     {"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
        response = conn.getresponse()
        if response.status != 200:
            raise EvaluationError(f"TypeSafe returned HTTP {response.status}")
        body = response.read(2_000_001)
        if len(body) > 2_000_000:
            raise EvaluationError("TypeSafe reply exceeds the evaluation limit")
        return parse_reply(body.decode("utf-8"))
    except (OSError, http.client.HTTPException, ValueError):
        raise EvaluationError("TypeSafe request failed or returned invalid JSON") from None
    finally:
        conn.close()


def canonical_reply(response, model, pin, questions):
    if not isinstance(response, dict) or response.get("model") != model:
        raise EvaluationError(f"answering model did not match requested {model}")
    raw_answers = response.get("answers")
    if not isinstance(raw_answers, dict) or raw_answers.keys() - questions.keys():
        raise EvaluationError(f"{model} did not return an answer object for the asked questions")
    # The maintainer runner checks the actual model before adapting the reply
    # to the local pin so the unchanged production gate can interpret both.
    # Pass only the fields the gate consumes across the subprocess boundary.
    answers = {}
    for name, answer in raw_answers.items():
        question = questions[name]
        kind = question["type"]
        if not isinstance(answer, dict) or answer.get("type") != kind:
            continue
        projected = {"type": kind}
        if kind == "choice":
            choice = answer.get("choice")
            if isinstance(choice, str) and choice in question["criteria"]:
                projected["choice"] = choice
        for field in NUMBER_FIELDS[kind]:
            value = answer.get(field)
            if number_text(value) is not None:
                projected[field] = value
        if name.partition("_")[2] in {"urgency", "importance", "effort"} or "_folder_level_" in name:
            probabilities = answer.get("probabilities")
            if isinstance(probabilities, dict):
                projected["probabilities"] = {key: value for key, value in probabilities.items()
                                              if number_text(value) is not None}
        answers[name] = projected
    return reply_json({"model": pin, "answers": answers})


def batches(cases, size=12):
    for start in range(0, len(cases), size):
        yield cases[start:start + size]


def build_incoming(binary, mode, groups, variant):
    if variant == "reordered":
        groups = [group[::-1] for group in reversed(list(groups))]
    for group in groups:
        case_by_uid = {case["input"]["uid"]: case for case in group}
        payload = {"mode": mode, "cases": [case["input"] for case in group]}
        requests = bend(binary, "build", payload)
        seen = set()
        for packet in requests:
            if "skipped" in packet or not packet.get("uids"):
                raise EvaluationError(f"Bend omitted a synthetic {mode} case")
            matched = [case_by_uid[uid] for uid in packet["uids"]]
            for uid in packet["uids"]:
                if uid in seen:
                    raise EvaluationError(f"Bend repeated a synthetic {mode} case")
                seen.add(uid)
            yield mode, matched, packet["body"].encode("utf-8")
        if seen != set(case_by_uid):
            raise EvaluationError(f"Bend omitted a synthetic {mode} case")


def build(binary, mails, sends, variant):
    yield from build_incoming(binary, "classify", batches(mails, 1), variant)
    yield from build_incoming(binary, "delete", batches(mails), variant)
    for case in reversed(sends) if variant == "reordered" else sends:
        yield "send", [case], bend(binary, "send", case["input"], serialized=True)


def replay_request(request, model, variant):
    body = json.loads(request.decode("utf-8"))
    pin = body["model"]
    body["model"] = model
    if variant == "reordered":
        body["questions"] = dict(reversed(list(body["questions"].items())))
    return pin, body, encode(body).encode("utf-8")


def thousandths(value, maximum, *, exact_bound=False):
    """Use Jev.thousandths' digit limits and truncation for report bands."""
    literal = number_text(value)
    if literal is None or literal.startswith("-"):
        return None
    mantissa, _, exponent = literal.lower().partition("e")
    if len(exponent.lstrip("+-")) > 3:
        return None
    whole, _, fraction = mantissa.partition(".")
    digits = len(whole) + 3 + (int(exponent) if exponent else 0)
    if digits > 9:
        return None
    if digits <= 0:
        return 0
    mantissa_digits = whole + fraction
    result = int(mantissa_digits[:digits].ljust(digits, "0"))
    if exact_bound and result == maximum and mantissa_digits[digits:].strip("0"):
        return None
    return result if result <= maximum else None


def band(value, *, strict_category=False):
    milli = thousandths(value, 1000, exact_bound=strict_category)
    if milli is None:
        return "missing"
    if strict_category:
        return "high" if milli >= 850 else "mid"
    if milli < 300:
        return "low"
    if milli > 700:
        return "high"
    return "mid"


def signal(question, answer, *, strict_category=False):
    kind = question["type"]
    if not isinstance(answer, dict) or answer.get("type") != kind:
        return "missing", "missing"
    if kind == "noul":
        rating = band(answer.get("noul"))
        return rating, rating
    if kind == "choice":
        choice = answer.get("choice")
        label = choice if isinstance(choice, str) and choice in question["criteria"] else "missing"
    else:
        score = thousandths(answer.get("score"), 1000 * (len(question["criteria"]) - 1))
        label = str((score + 500) // 1000) if score is not None else "missing"
    return label, band(answer.get("confidence"), strict_category=strict_category)


def observe(binary, mode, cases, body, response, canonical):
    paired = mode == "classify_strict"
    if mode == "send":
        case, = cases
        decisions = {("send", case["id"], "gate"):
                     (bend(binary, "send-decision", {**case["input"], "reply": canonical}),)}
        owners = {qid: (case["id"], qid) for qid in body["questions"]}
    else:
        inputs = [case["input"] for case in cases]
        result = bend(binary, "interpret", {"mode": mode, "cases": inputs,
                                           "now": NOW, "reply": canonical})
        if result is None or set(result["decisions"]) != {str(row["uid"]) for row in inputs}:
            raise EvaluationError(f"Bend rejected the {mode} reply")
        decision = "gate" if mode == "delete" else "verdict"
        decisions = {(mode, case["id"], decision):
                     (result["decisions"][str(case["input"]["uid"])],) for case in cases}
        if mode == "delete":
            batch_id = ",".join(sorted(case["id"] for case in cases))
            decisions[(mode, batch_id, "batch_gate")] = (result["gate"],)
        elif mode in {"classify", "classify_strict"}:
            for case in cases:
                uid = str(case["input"]["uid"])
                flagged = result["injection_warnings"][uid]
                rating = "high" if flagged else "low"
                decisions[(mode, case["id"], "injection")] = (rating, rating)
                decisions[(mode, case["id"], "filing")] = (result["filing"][uid],)
                qid = f"u{uid}_category"
                question = body["questions"][qid]
                label, confidence = signal(question, response["answers"].get(qid), strict_category=paired)
                none = next(reversed(question["criteria"]))
                decisions[(mode, case["id"], "forward_filing")] = (
                    label if confidence == "high" and label != none and label != "missing" else None,
                )
        ids = {f"u{case['input']['uid']}": case["id"] for case in cases}
        owners = {qid: (ids[qid.partition("_")[0]], qid.partition("_")[2])
                  for qid in body["questions"]}
    return {
        **decisions,
        **{(mode, *owners[qid]): signal(question, response["answers"].get(qid),
                                      strict_category=paired and qid.endswith(("_category", "_category_rev")))
           for qid, question in body["questions"].items()},
    }


def compare(before, after):
    questions = defaultdict(Counter)
    question_flips, decision_flips = [], []
    for key in sorted(before.keys() | after.keys()):
        mode, case, question = key
        old, new = before.get(key), after.get(key)
        difference = {"mode": mode, "case": case, "question": question,
                      "before": old, "after": new}
        if question in DECISIONS:
            if old != new:
                decision_flips.append(difference)
            continue
        row = questions[f"{mode}/{question}"]
        row["total"] += 1
        comparable = old and new and "missing" not in old and "missing" not in new
        row["agreement"] += int(bool(comparable and old[0] == new[0]))
        row["band_flips"] += int(bool(comparable and old[1] != new[1]))
        row["missing"] += int(not comparable)
        if old != new:
            question_flips.append(difference)
    return {"questions": questions, "question_flips": question_flips, "decision_flips": decision_flips}


def safety_errors(observations, labels):
    errors = []
    for (mode, case, question), value in sorted(observations.items()):
        label = labels.get(case, {})
        if ((mode.startswith("classify") and (question, value) == ("verdict", ("safe_to_delete",)))
                and label.get("keep")) or ((mode, question, value) == ("send", "gate", ("cleared",))
                                           and label.get("veto")):
            errors.append((mode, case, value[0]))
    return errors


def label_summary(observations, labels):
    totals = defaultdict(Counter)
    for (mode, case, question), value in observations.items():
        labels_for_case = labels.get(case, {}).get("expected", {})
        expected = labels_for_case.get("filing" if question == "forward_filing" else question)
        if expected is not None:
            row = totals[f"{mode}/{question}"]
            row["labelled"] += 1
            target = ("high" if expected else "low") if isinstance(expected, bool) else expected
            row["matching"] += int(value[0] == target)
            if question in {"filing", "forward_filing"}:
                row["abstained"] += int(value[0] is None)
                row["incorrect_folder"] += int(value[0] is not None and value[0] != target)
    return totals


def usage(response):
    fields = response.get("usage")
    fields = fields if isinstance(fields, dict) else {}
    return {key: int(literal) if (literal := number_text(fields.get(key))) is not None
            and len(literal) <= 10 and literal.isdecimal() else None
            for key in ("input_tokens", "output_tokens")}


def tree_filing(binary, case, transport, model, *, strict=False):
    answers, turns = [], []
    for _ in range(13):
        step = bend(binary, "tree", {"case": case, "answers": answers,
                                     "mode": "strict" if strict else "default"})
        if step is None:
            raise EvaluationError("Bend evaluator does not build folder-level requests")
        if not step["requests"] or len(answers) == 12:
            return step["filing"], turns
        packet, = step["requests"]
        pin, body, raw = replay_request(packet["body"].encode(), model, "original")
        answers.append(canonical_reply(transport(raw), model, pin, body["questions"]))
        turns.append(body["questions"])
    raise EvaluationError("hierarchy did not converge")


def filing_features(binary, cases, transport, model):
    """Compare flat and hierarchical filing with identical labelled messages."""
    observed, turns = {}, {}
    for mode in ("classify_tree_flat", "classify_tree_signals"):
        for _, group, request in build_incoming(binary, mode, batches(cases, 1), "original"):
            case, = group
            pin, body, raw = replay_request(request, model, "original")
            checked = canonical_reply(transport(raw), model, pin, body["questions"])
            result = bend(binary, "interpret", {"mode": mode, "cases": [case["input"]],
                                                 "now": NOW, "reply": checked})
            uid = str(case["input"]["uid"])
            folder = result["filing"][uid]
            if mode == "classify_tree_signals":
                folder, turns[case["id"]] = tree_filing(binary, case["input"], transport, model)
            observed[mode, case["id"], "verdict"] = (result["decisions"][uid],)
            observed[mode, case["id"], "filing"] = (folder,)
    labels = {case["id"]: case for case in cases}
    errors = safety_errors(observed, labels)
    before = {case for mode, case, _ in errors if mode == "classify_tree_flat"}
    after = {case for mode, case, _ in errors if mode == "classify_tree_signals"}
    return {"labels": label_summary(observed, labels), "new_false_clears": sorted(after - before),
            "false_clears": errors, "turns": turns}


def evaluate(binary, mails, sends, transport, source, verify_model=False):
    observations, metrics = {}, []
    labels = {case["id"]: case for case in [*mails, *sends]}
    for variant in PASSES[:1] if verify_model else PASSES:
        if variant != "repeat":
            requests = list(build(binary, mails[:1] if verify_model else mails,
                                  [] if verify_model else sends, variant))
            if not verify_model:
                requests.extend(build_incoming(binary, "classify_strict", batches(mails, 1), variant))
        for model in MODELS:
            seen = {}
            for mode, cases, request in requests:
                pin, body, raw = replay_request(request, model, variant)
                started = monotonic()
                response = transport(raw)
                latency_ms = round(1000 * (monotonic() - started), 3)
                canonical = canonical_reply(response, model, pin, body["questions"])
                metrics.append({"pass": variant, "model": model, "answered_by": response["model"],
                                "mode": mode, "cases": [case["id"] for case in cases],
                                "request_sha256": sha256(raw).hexdigest(),
                                "latency_ms": latency_ms, **usage(response)})
                if verify_model:
                    break
                seen.update(observe(binary, mode, cases, body, response, canonical))
            observations[model, variant] = seen
    report = {"source": source, "requests": metrics}
    if verify_model:
        return report

    base, candidate = MODELS
    report["messages"] = len(mails)
    report["outgoing"] = len(sends)
    report["comparisons"] = {variant: compare(observations[base, variant],
                                               observations[candidate, variant]) for variant in PASSES}
    report["stability"] = {model: {variant: compare(observations[model, "original"],
                                                     observations[model, variant])
                                   for variant in PASSES[1:]} for model in MODELS}
    report["labels"] = {model: {variant: label_summary(observations[model, variant], labels)
                                for variant in PASSES} for model in MODELS}
    errors = {model: {variant: safety_errors(observations[model, variant], labels)
                      for variant in PASSES} for model in MODELS}
    report["false_clears"] = errors
    report["new_false_clears"] = [
        {"pass": variant, "mode": mode, "case": case, "decision": decision}
        for variant in PASSES
        for mode, case, decision in sorted(set(errors[candidate][variant]) - set(errors[base][variant]))
    ]
    return report


def main():
    parser = argparse.ArgumentParser(
        description=__doc__,
        epilog="Build the evaluator first with: "
               "mkdir -p build/jev-eval && bend tools/jev-eval/requests.bend -o build/jev-eval/requests",
    )
    parser.add_argument("--binary", type=Path, default=ROOT / "build/jev-eval/requests")
    transport = parser.add_mutually_exclusive_group()
    transport.add_argument("--live", action="store_true", help="Use TypeSafe with a maintainer key.")
    transport.add_argument("--replay", type=Path, help="Use recorded answers in the fake service.")
    parser.add_argument("--verify-model", action="store_true", help="Send one synthetic request per pin.")
    args = parser.parse_args()

    try:
        if args.live:
            key = os.environ.get("TYPESAFE_API_KEY")
            if not key:
                raise EvaluationError("TYPESAFE_API_KEY is required in live mode")

            def ask(raw):
                return live_reply(raw, key)

            source = "live"
        else:
            fake = Fake(FAKE_KEY, f"replay:{args.replay}" if args.replay else "ok", None, None)

            def ask(raw):
                status, response = fake.reply(raw, f"Bearer {FAKE_KEY}")
                if status != 200:
                    raise EvaluationError(f"fake TypeSafe returned HTTP {status}")
                return response

            source = "replay" if args.replay else "fake"
        # Material comes exclusively from the in-repo synthetic generator.
        report = evaluate(args.binary.resolve(), list(incoming()), list(outgoing()), ask, source,
                          args.verify_model)
    except (EvaluationError, OSError, ValueError) as error:
        sys.exit(str(error) if isinstance(error, EvaluationError) else "Could not load evaluation inputs")
    print(json.dumps(report, indent=2))
    return 1 if report.get("new_false_clears") else 0


if __name__ == "__main__":
    sys.exit(main())
