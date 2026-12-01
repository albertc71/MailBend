#!/usr/bin/env python3
"""Compare the visibility of individually marked text tokens in HTML fragments."""

import itertools
import re
import subprocess
import tempfile
import time
from pathlib import Path

import html5lib


ROOT = Path(__file__).resolve().parents[1]
TOKEN = re.compile(r"\bToken[0-9]+\b")
DISPLAY_NONE = ' style="display:none"'
INVISIBLE = ' style="visibility:hidden"'
VISIBLE = ' style="visibility:visible"'
ZERO_FONT = ' style="font-size:0"'
LARGE_FONT = ' style="font-size:14px"'
HIDDEN_STYLES = (DISPLAY_NONE, INVISIBLE, ZERO_FONT)
VISIBLE_STYLES = ("", VISIBLE, LARGE_FONT)
STYLES = HIDDEN_STYLES + VISIBLE_STYLES


def reference(fragment):
    visible = set()

    def visit(node, display_hidden=False, invisible=False, zero_font=False):
        style = dict(rule.split(":", 1) for rule in node.get("style", "").split(";") if rule)
        display_hidden |= style.get("display") == "none"
        invisible = style.get("visibility", "hidden" if invisible else "visible") == "hidden"
        zero_font = style.get("font-size", "0" if zero_font else "14px") == "0"
        if not (display_hidden or invisible or zero_font):
            visible.update(TOKEN.findall(node.text or ""))
        for child in node:
            visit(child, display_hidden, invisible, zero_font)
            if not (display_hidden or invisible or zero_font):
                visible.update(TOKEN.findall(child.tail or ""))

    visit(html5lib.parseFragment(fragment))
    return visible


def generated():
    templates = {
        "nested": "<div{a}>Token0 <span{b}>Token1</span> Token2</div> Token3",
        "formatting": "<div{a}>Token0 <b{b}>Token1</b> Token2</div> Token3",
        "ordinary-close": "<span{a}>Token0 <div{b}>Token1</span> Token2</div></span> Token3",
        "paragraph": "<p{a}>Token0 <span>Token1<p{b}>Token2</p> Token3",
        "definition": "<dl><dt{a}>Token0 <span>Token1<dd{b}>Token2</dl> Token3",
        "list-item": "<ul><li{a}>Token0 <span>Token1<li{b}>Token2</ul> Token3",
        "nested-list": "<ul><li{a}>Token0 <ul><li{b}>Token1</ul> Token2</ul> Token3",
        "table": "<table><tr><td{a}>Token0 <span>Token1<td{b}>Token2</table> Token3",
        "table-row": "<table><tr{a}><td>Token0 <tr{b}><td>Token1</table> Token2",
        "definition-in-cell": "<dl><dt{a}>Token0 <table><tr><td><dd{b}>Token1</table> Token2</dl> Token3",
        "item-in-cell": "<ul><li{a}>Token0 <table><tr><td><li{b}>Token1</table> Token2</ul> Token3",
        "select": "<select{a}><option{b}>Token0 <option>Token1</select> Token2",
        "select-close": "<div{a}>Token0 <select{b}></div>Token1</select> Token2</div> Token3",
        "cell-close": "<div{a}>Token0 <table><tr><td{b}></div>Token1</table> Token2</div> Token3",
        "formatting-reconstruction": "<p><b{a}>Token0<p{b}>Token1</b> Token2",
        "table-foster-parenting": "<table{a}>Token0<tr><td{b}>Token1</table> Token2",
    }
    for name, template in templates.items():
        for a, b in itertools.product(STYLES, repeat=2):
            yield (name, a, b), template.format(a=a, b=b)


# Each entry names the exact generated text token and expected reference
# decision. Any new difference, changed decision or stale exception fails.
EXCEPTIONS = {
    # The tree builder reconstructs the still-active <b> inside the new <p>
    # after the first paragraph closes. The streaming visibility stack does
    # not rebuild formatting elements.
    **{("formatting-reconstruction", a, b, "Token1"): False
       for a, b in itertools.product(HIDDEN_STYLES, VISIBLE_STYLES)},
    ("formatting-reconstruction", VISIBLE, INVISIBLE, "Token1"): True,
    ("formatting-reconstruction", LARGE_FONT, ZERO_FONT, "Token1"): True,
    # The tree builder moves non-whitespace table text before <table>.
    # The streaming stack evaluates it inside the table that contains it.
    **{("table-foster-parenting", a, b, "Token0"): True
       for a, b in itertools.product(HIDDEN_STYLES, STYLES)},
}


def compare(timeout):
    mismatches = {}
    cases = list(generated())
    # Separators are visible tokens outside each fragment, so embedded
    # line breaks still belong to the fragment that produced them.
    fragments = [f"Case{index}End {fragment}" for index, (_, fragment) in enumerate(cases)]
    command = ["bend", "tests/html-visibility-oracle.bend", *fragments]
    try:
        probe = subprocess.run(command, cwd=ROOT, capture_output=True,
                               text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise AssertionError("Bend visibility oracle timed out") from None
    if probe.returncode:
        raise AssertionError(probe.stderr.strip() or probe.stdout[-2000:])
    results = re.split(r"\bCase[0-9]+End\b", probe.stdout)
    if results[0] or len(results) != len(cases) + 1:
        raise AssertionError(f"unexpected probe framing for {len(cases)} fragments")
    for (case, fragment), result in zip(cases, results[1:], strict=True):
        expected = reference(fragment)
        actual = set(TOKEN.findall(result))
        for token in expected ^ actual:
            mismatches[(*case, token)] = token in expected

    unexpected = {key for key, decision in mismatches.items() if EXCEPTIONS.get(key) != decision}
    stale = EXCEPTIONS.keys() - mismatches.keys()
    for key in sorted(unexpected):
        print(f"visibility differs: {key!r}, html5lib visible={mismatches[key]}", flush=True)
    for key in sorted(stale):
        print(f"stale exception: {key!r}", flush=True)
    print(f"{len(cases)} fragments, {len(mismatches) - len(unexpected)} documented differences",
          flush=True)
    return not (unexpected or stale)


def image_cost(binary):
    # A distinct alt per marker keeps a deduplicated linear search quadratic.
    plain = "[image: b] " * 10082 + "Text"
    labels = [str(value) for value in range(10000, 20082)]
    html = "".join(f"<img alt={label}>" for label in labels) + "Text    "
    assert len((plain + html).encode("ascii")) == 262144
    # The ASCII attributes need no entity decoding. Time the real matcher on
    # those labels and the visible text so parsing cannot dominate the guard.
    args = [binary, plain, "Text", *labels]
    try:
        output = subprocess.run(args, check=True, capture_output=True, text=True, timeout=4).stdout
    except subprocess.TimeoutExpired:
        print("262144-byte Gmail image comparison exceeded four seconds", flush=True)
        return False
    if output != "different\n":
        raise AssertionError(f"nonmatching Gmail labels lost: {output!r}")
    return True


def main():
    deadline = time.monotonic() + 300
    parity = compare(timeout=300)
    with tempfile.TemporaryDirectory(prefix="mailbend-html-visibility-") as directory:
        binary = str(Path(directory) / "probe")
        subprocess.run(["bend", "tests/html-image-matching-cost.bend", "-o", binary],
                       cwd=ROOT, check=True, timeout=max(0, deadline - time.monotonic()))
        cost = image_cost(binary)
    return 0 if parity and cost else 1


if __name__ == "__main__":
    raise SystemExit(main())
