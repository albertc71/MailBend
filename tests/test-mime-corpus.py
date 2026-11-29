#!/usr/bin/env python3
"""Read reviewed synthetic .eml fixtures through mail_get; independently parse compositions."""
import argparse
import base64
import copy
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

import mime_oracle as oracle
import nested_reads

ROOT = Path(__file__).resolve().parents[1]
CORPUS = ROOT / 'tests/corpus'
FIELDS = {'from', 'to', 'cc', 'reply_to', 'subject', 'date', 'message_id', 'in_reply_to',
          'references', 'text', 'html', 'html_available', 'attachments'}
MESSAGE_TYPES = {'message/rfc822', 'message/global'}
SUMMARY_KEYS = {'from', 'to', 'subject', 'date', 'message_id'}


def check_summaries(data, label):
    """attached_message_headers lists the default attachments, adding key headers to attached messages."""
    current = data['known_wrong' if data['status'] == 'known_unsupported' else 'expected']['attachments']
    attached = any(a['content_type'] in MESSAGE_TYPES for a in current)
    oracle.require(attached == ('attached_message_headers' in data),
                   label + 'attached messages need, and only they allow, attached_message_headers expectations')
    summaries = data.get('attached_message_headers', current)
    oracle.require(isinstance(summaries, list) and len(summaries) == len(current), label + 'summary count differs')
    for plain, entry in zip(current, summaries):
        oracle.require({k: v for k, v in entry.items() if k != 'message'} == plain,
                       label + 'summary changes a legacy attachment field')
        oracle.require(('message' in entry) == (plain['content_type'] in MESSAGE_TYPES),
                       label + 'only attached messages carry a summary')
        if 'message' in entry:
            message = entry['message']
            oracle.require(set(message) == SUMMARY_KEYS and all(
                isinstance(v, str) and v == v.strip() and len(v) <= 998
                and not any(ord(c) < 32 or 127 <= ord(c) <= 159 or c in '\u061c\u200e\u200f\u2028\u2029'
                            '\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069' for c in v)
                for v in message.values()), label + 'invalid attached-message summary expectation')
    return summaries


def load_cases():
    paths = sorted(CORPUS.glob('*.eml'))
    oracle.require(paths, 'the MIME corpus is empty')
    oracle.require({p.stem for p in paths} == {p.stem for p in CORPUS.glob('*.json')},
                   'every .eml needs exactly one expected JSON file, and vice versa')
    cases = []
    for path in paths:
        data = json.loads(path.with_suffix('.json').read_text())
        label = path.name + ': '
        oracle.require(data['status'] in {'conformant', 'recovery', 'known_unsupported'}, label + 'unknown status')
        oracle.require(data['wire'] in {'valid', 'malformed'}, label + 'unknown wire classification')
        oracle.require(data['source']['kind'] == 'synthetic' and data['source']['license'] == 'MIT'
                       and data['source']['description'], label + 'missing synthetic provenance/license')
        oracle.require(data['references'] and all(u.startswith('https://') for u in data['references']),
                       label + 'missing primary references')
        values = [data['expected']]
        if data['status'] == 'known_unsupported':
            oracle.require(data['issues'] and data.get('diagnostic'), label + 'missing unsupported diagnostic/issue')
            oracle.require(data['known_wrong'] != data['expected'], label + 'known wrong must differ from desired')
            values.append(data['known_wrong'])
        else:
            oracle.require('known_wrong' not in data, label + 'unexpected known-wrong pin')
        oracle.require(data['status'] != 'conformant' or data['wire'] == 'valid', label + 'malformed cannot be conformant')
        oracle.require(data['status'] != 'recovery' or data['wire'] == 'malformed', label + 'recovery needs malformed input')
        for value in values:
            oracle.require(set(value) == FIELDS, label + 'projection fields missing or unexpected')
            oracle.require(all(isinstance(value[key], str) for key in FIELDS - {'html_available', 'attachments'}),
                           label + 'text/header fields must be strings')
            oracle.require(type(value['html_available']) is bool and value['html_available'] == bool(value['html']),
                           label + 'HTML presence is inconsistent')
            oracle.require(isinstance(value['attachments'], list), label + 'attachments must be a list')
            for attachment in value['attachments']:
                oracle.require(set(attachment) == {'filename', 'content_type', 'size'} and
                               isinstance(attachment['filename'], str) and isinstance(attachment['content_type'], str)
                               and type(attachment['size']) is int and attachment['size'] >= 0,
                               label + 'invalid attachment expectation')
        data['summaries'] = check_summaries(data, label)
        cases.append((path.stem, path.read_bytes(), data))
    return cases


def selected_decoding_for_jev(test, server, work, args, status, label):
    ts = test.TypeSafe(work, 'ok')
    try:
        code, result = test.tool(server, 'mail_get', args, MAILBEND_READ_ONLY='1',
                                 **test.jev_env(ts, test.typesafe_key_file(work), MAILBEND_TYPESAFE_CONTENT='body'))
        emails = [email for request in ts.requests() for email in request['body']['state']['emails']]
        test.check(label + ' Jev sees incomplete selected decoding', code == 0
                   and result.get('jev', {}).get('coverage') == 'partial'
                   and emails and all(f'text decoding {status}]' in email.get('text', '') for email in emails),
                   {'jev': result.get('jev'), 'emails': emails})
    finally:
        ts.stop()


def public_reads(cases, test, work):
    fixture = copy.deepcopy(test.FIX)
    inbox = fixture['mailboxes']['INBOX']
    inbox['messages'] = [{'uid': uid, 'flags': [], 'internaldate': '31-Oct-2026 12:00:00 +0000',
                          'raw': raw.decode('latin-1')}
                         for uid, (_, raw, _) in enumerate(cases, 1)]
    inbox['uidnext'] = len(cases) + 1
    counts = {'conformant': 0, 'recovery': 0, 'known_unsupported': 0}
    for mode in ('cli', 'mcp'):
        os.environ['MAILBEND_TEST_MCP'] = '1' if mode == 'mcp' else '0'
        server = test.Server(work, fixture=fixture)
        try:
            before = server.st()['mailboxes']['INBOX']
            for uid, (name, _, data) in enumerate(cases, 1):
                code, result = test.tool(server, 'mail_get', {'uid': uid, 'uidvalidity': inbox['uidvalidity']},
                                         MAILBEND_READ_ONLY='1')
                actual = {key: result.get(key) for key in FIELDS}
                label = f'{mode} corpus {name}'
                if data['status'] == 'known_unsupported':
                    if code == 0 and actual == data['known_wrong']:
                        counts['known_unsupported'] += 1
                        print(f'KNOWN-UNSUPPORTED {label}: {data["diagnostic"]} '
                              f'{", ".join(data["issues"])} (pin verified, not a conformance pass)')
                    else:
                        test.check(label + ' unsupported pin changed; review and update deliberately', False,
                                   {'exit': code, 'expected_current': data['known_wrong'], 'actual': actual,
                                    'now_matches_desired': actual == data['expected']})
                else:
                    ok = code == 0 and actual == data['expected']
                    test.check(label + (' conformance' if data['status'] == 'conformant' else ' malformed-input recovery'),
                               ok, {'exit': code, 'expected': data['expected'], 'actual': actual})
                    counts[data['status']] += int(ok)
                if 'text_decoding' in data:
                    decoding = {key: result.get(key) for key in ('text_charset', 'text_decoding')}
                    test.check(label + ' whole-message text decoding',
                               decoding == data['text_decoding'], decoding)
                code, opted = test.tool(server, 'mail_get', {'uid': uid, 'uidvalidity': inbox['uidvalidity'],
                                        'attached_message_headers': True}, MAILBEND_READ_ONLY='1')
                test.check(label + ' attached_message_headers changes only attached-message entries',
                           code == 0 and {k: v for k, v in opted.items() if k != 'attachments'}
                           == {k: v for k, v in result.items() if k != 'attachments'}
                           and opted.get('attachments') == data['summaries'],
                           {'exit': code, 'expected': data['summaries'], 'actual': opted.get('attachments')})
                for selected in data.get('selected', []):
                    args = {'uid': uid, 'uidvalidity': inbox['uidvalidity'], 'section': selected['section']}
                    code, result = test.tool(server, 'mail_get', args, MAILBEND_READ_ONLY='1')
                    if 'error' in selected:
                        test.check(label + ' selected transfer refusal', code != 0 and
                                   selected['error'] in result.get('error', ''), result)
                    else:
                        test.check(label + ' selected transfer content', code == 0 and result.get('complete') is True
                                   and result.get('content') == selected['content'], result)
                        if 'text_decoding' in selected:
                            decoding = {key: result.get(key) for key in ('text_charset', 'text_decoding')}
                            test.check(label + ' selected text decoding',
                                       decoding == selected['text_decoding'], decoding)
                            status = selected['text_decoding']['text_decoding']
                            if status != 'exact':
                                selected_decoding_for_jev(test, server, work, args, status, label)
                if 'reply' in data:
                    code, result = test.tool(server, 'mail_reply', {'uid': uid, 'uidvalidity': inbox['uidvalidity'],
                                             'body': 'My answer', 'as_draft': True})
                    draft = next((m['raw'] for m in server.st()['mailboxes']['Drafts']['messages']
                                  if m['uid'] == result.get('uid')), '')
                    message = oracle.parse(draft.encode('latin-1'))
                    expected = data['reply']
                    text = message.get_body(preferencelist=('plain',))
                    test.check(label + ' reply preserves literal subject, selected recipient and quoting',
                               code == 0 and str(message['Subject']) == expected['subject']
                               and str(message['To']) == expected['to']
                               and ' '.join(str(message['In-Reply-To']).split()) == expected['in_reply_to']
                               and ' '.join(str(message['References']).split()) == expected['references']
                               and text is not None
                               and text.get_content().splitlines() == expected['lines'], result)
            test.check(mode + ' corpus leaves original messages and flags unchanged',
                       server.st()['mailboxes']['INBOX'] == before)
            test.check(mode + ' corpus reads use EXAMINE and BODY.PEEK',
                       not any(' SELECT ' in line or ' BODY[' in line for line in server.log_lines()))
        finally:
            server.stop()
    print('corpus fixture outcomes (both CLI and MCP): ' + ', '.join(f'{n} {k}' for k, n in counts.items()))


def large_shift_jis(test, work):
    size = 1024 * 1024
    payload = base64.encodebytes(b'\x82\xb1' * (size // 2)).decode('ascii').replace('\n', '\r\n')
    raw = ('From: sender@example.invalid\r\nTo: reader@example.invalid\r\n'
           'MIME-Version: 1.0\r\nContent-Type: text/plain; charset=Shift_JIS\r\n'
           'Content-Transfer-Encoding: base64\r\n\r\n' + payload)
    fixture = copy.deepcopy(test.FIX)
    inbox = fixture['mailboxes']['INBOX']
    inbox['messages'] = [{'uid': 1, 'flags': [], 'internaldate': '31-Oct-2026 12:00:00 +0000', 'raw': raw}]
    inbox['uidnext'] = 2
    expected = 'こ' * (size // 2)
    os.environ['MAILBEND_TEST_MCP'] = '0'
    server = test.Server(work, fixture=fixture)
    try:
        code, result = test.tool(server, 'mail_get',
                                 {'uid': 1, 'uidvalidity': inbox['uidvalidity'], 'max_bytes': size * 2},
                                 MAILBEND_READ_ONLY='1')
        actual = result.get('text', '')
        test.check('CLI decodes every character of a 1 MiB Shift_JIS body within the normal read limits',
                   code == 0 and actual == expected, {'exit': code, 'characters': len(actual)})
    finally:
        server.stop()


def encoded_word_cost(check):
    oracle.bend_executable()
    elapsed = {}
    for charset, word, char in (('koi8-r', b'8A==', 'П'), ('shift_jis', b'grE=', 'こ')):
        encoded = b'=?' + charset.encode('ascii') + b'?B?' + word + b'?='
        raw = b'Subject: ' + b'\r\n '.join([encoded] * 4000) + b'\r\n\r\n'
        start = time.perf_counter()
        record, = oracle.bend_records([raw], timeout=20)
        elapsed[charset] = time.perf_counter() - start
        check(f'4000 {charset} encoded words decode intact',
              record['headers'] == [{'name': 'subject', 'value': char * 4000}])
    print(f"4000 encoded words: Shift_JIS {elapsed['shift_jis']:.3f}s, KOI8-R {elapsed['koi8-r']:.3f}s")
    check('4000 Shift_JIS encoded words stay within the KOI8-R time budget',
          elapsed['shift_jis'] <= max(2.0, 8 * elapsed['koi8-r']), elapsed)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--validate-only', action='store_true', help='metadata and oracle controls only; no Bend or public reads')
    group.add_argument('--reads-only', action='store_true', help='diagnose public corpus reads only; not the full required check')
    group.add_argument('--compositions-only', action='store_true', help='diagnose named unit compositions only')
    parser.add_argument("--nested-resources", action="store_true",
                        help="also exercise the 16 MiB nested-view parse and view admission limits")
    args = parser.parse_args()
    cases = load_cases()
    count = (oracle.self_test() + oracle.input_self_test() + oracle.header_self_test()
             + oracle.attached_self_test() + oracle.filename_self_test()
             + oracle.composition_sites_self_test() + oracle.untransmitted_self_test())
    oracle.check_registry()
    oracle.check_composition_sites()
    subprocess.run([sys.executable, str(ROOT / 'tests/test-mime-capture.py')], check=True)
    # Its negative controls print the harness's own FAIL lines; show them only on failure.
    harness = subprocess.run([sys.executable, str(ROOT / 'tests/test-harness-output.py')],
                             capture_output=True, text=True)
    if harness.returncode:
        sys.stdout.write(harness.stdout + harness.stderr)
        raise SystemExit('test-harness-output.py failed')
    print('harness output controls: ' + harness.stderr.strip().splitlines()[-1])
    print(f'corpus metadata: {len(cases)} synthetic MIT fixtures; oracle rejected {count} negative controls')
    if args.validate_only:
        return 0
    spec = importlib.util.spec_from_file_location('corpus_e2e', ROOT / 'tests/test-e2e.py')
    test = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = test
    spec.loader.exec_module(test)
    if not args.compositions_only:
        encoded_word_cost(test.check)
        with tempfile.TemporaryDirectory(prefix='mailbend-corpus-') as work:
            subprocess.run(['sh', str(ROOT / 'tests/gen-test-certs.sh'), str(Path(work) / 'certs')],
                           check=True, capture_output=True)
            public_reads(cases, test, work)
            large_shift_jis(test, work)
            nested_reads.run(test, work, resources=args.nested_resources)
    if not args.reads_only:
        oracle.check_unit_compositions(test.check)
        oracle.check_captured(test.composed_messages, test.check)
        oracle.check_untransmitted(test.untransmitted_messages, test.check)
        test.check('corpus composing calls were transmitted, replayed or refused before composing',
                   'unaudited' not in test.composition_outcomes, test.composition_outcomes)
    failed = [name for name, ok in test.results if not ok]
    print(f'MIME checks: {len(failed)} failed; known-unsupported fixture diagnostics are not conformance passes')
    return int(bool(failed))


if __name__ == '__main__':
    raise SystemExit(main())
