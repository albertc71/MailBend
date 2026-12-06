import copy
import json
import subprocess


def run(t, work):
    """Synthetic byte/character measurements; no tokenizer or token-saving claim."""
    text = ('Caf\u00e9 \u65e5\u672c \U0001f600 "quoted" \\ history\r\n> older message\r\n' * 100)
    html = '<p>' + text + '</p><a href="https://example.com">link</a>'
    decoded_html = html.replace('\r\n', '\n')
    def part(kind, body):
        return (f'Content-Type: text/{kind}; charset=utf-8\r\n'
                'Content-Transfer-Encoding: base64\r\n\r\n' + t.base64.b64encode(body.encode()).decode())
    variants = {'plain': part('plain', text), 'html': part('html', html),
                'multipart': ('Content-Type: multipart/alternative; boundary=b\r\n\r\n--b\r\n' +
                              part('plain', text) + '\r\n--b\r\n' + part('html', html) + '\r\n--b--\r\n')}
    for name, raw in variants.items():
        fixture = copy.deepcopy(t.FIX)
        fixture['mailboxes']['INBOX']['messages'][0]['raw'] = raw
        srv = t.Server(work, fixture=fixture)
        try:
            before = srv.st()['mailboxes']
            c, original = t.tool(srv, 'mail_get', {'uid': 1})
            t.check(f'projection {name}: legacy default', c == 0 and 'text' in original and
                    'html' in original and 'response' not in original, original)
            baseline = t.outputs[-2].strip()
            print('MEASURE', name, 'default', len(baseline.encode()), len(baseline))
            code, selected = t.tool(srv, 'mail_get', {'uid': 1, 'projection': 'text'})
            t.check(f'projection {name}: selection without budget is unbounded', code == 0 and
                    selected.get('text') == original['text'] and 'html' not in selected and
                    selected.get('response', {}).get('max_bytes') == 0 and
                    selected['response']['output_truncated'] is False, selected)
            c, cleaned = t.tool(srv, 'mail_get', {'uid': 1, 'projection': 'clean'})
            conversion = cleaned.get('text_conversion', {})
            only_body = {'text', 'html', 'response', 'text_conversion', 'links', 'links_omitted',
                          'folded'}
            folded = cleaned.get('folded')
            folded_ok = isinstance(folded, list) and all(
                isinstance(item, dict) and {'kind', 'first_line', 'last_line', 'bytes'} <= set(item)
                and item['kind'] in {'quote', 'attribution', 'signature', 'disclaimer', 'forward_header'}
                for item in folded)
            t.check(f'projection {name}: clean preserves other fields', c == 0 and
                    'html' not in cleaned and cleaned['response']['projection'] == 'clean' and
                    folded_ok and
                    {k: v for k, v in cleaned.items() if k not in only_body} ==
                    {k: v for k, v in original.items() if k not in only_body}, cleaned)
            if name == 'plain':
                t.check('clean plain text drops folded quotes', not conversion and
                        'Café' in cleaned.get('text', '') and '> older message' not in cleaned.get('text', '') and
                        any(item.get('kind') == 'quote' for item in folded), cleaned)
            else:
                t.check(f'projection {name}: source bytes and preserved links',
                        conversion.get('source_bytes') == len(decoded_html.encode()) and
                        conversion.get('removed', {}).get('markup_bytes') == 41 and
                        cleaned.get('links') == [{'n': 1, 'text': 'link', 'href': 'https://example.com',
                                                 'kind': 'direct', 'text_host_mismatch': False}] and
                        original.get('html') == decoded_html, cleaned)
                code, limited = t.tool(srv, 'mail_get',
                    {'uid': 1, 'projection': 'clean', 'max_response_bytes': 1500})
                t.check(f'projection {name}: budget preserves full evidence', code == 0 and
                        limited.get('links') == cleaned.get('links') and
                        limited.get('text_conversion') == conversion and
                        cleaned['text'].startswith(limited['text']) and
                        limited['response']['output_truncated'] and not limited['truncated'], limited)
            if name == 'html':
                section = {'uid': 1, 'uidvalidity': t.INBOX_VALIDITY, 'section': 'html'}
                legacy_code, original_part = t.tool(srv, 'mail_get', section)
                code, part_result = t.tool(srv, 'mail_get', {**section, 'projection': 'clean'})
                t.check('clean selected part uses content', legacy_code == 0 and code == 0 and
                        original_part.get('content') == decoded_html and 'links' not in original_part and
                        part_result.get('content') == cleaned.get('text') and
                        part_result.get('links') == cleaned.get('links') and
                        part_result.get('response', {}).get('content_complete') is True, part_result)
                code, batch = t.tool(srv, 'mail_get_many',
                    {'uids': [1], 'uidvalidity': t.INBOX_VALIDITY, 'projection': 'clean'})
                t.check('clean batch uses the same conversion', code == 0 and
                        batch.get('response', {}).get('projection') == 'clean' and
                        [r.get('text_conversion') for r in batch.get('messages', [])] ==
                        [conversion], batch)
            for mode in ('full', 'text', 'html', 'metadata'):
                args = {'uid': 1, 'projection': mode, 'max_response_bytes': 1200}
                p = subprocess.run([t.LAUNCHER, 'call', 'mail_get', json.dumps(args)],
                                   capture_output=True, text=True, env=srv.env(), timeout=120)
                t.outputs.extend([p.stdout, p.stderr])
                line = p.stdout.strip()
                r = json.loads(line)
                t.check(f'projection {name}/{mode}: byte budget', p.returncode == 0 and
                        len(line.encode()) <= 1200, r)
                if p.returncode:
                    continue
                t.check(f'projection {name}/{mode}: protected metadata',
                        {k: v for k, v in r.items() if k not in ('text', 'html', 'response')} ==
                        {k: v for k, v in original.items() if k not in ('text', 'html')}, r)
                t.check(f'projection {name}/{mode}: selection',
                        ('text' in r) == (mode in ('full', 'text')) and
                        ('html' in r) == (mode in ('full', 'html')), r)
                cut = any(k in r and r[k] != original[k] for k in ('text', 'html'))
                t.check(f'projection {name}/{mode}: scalar prefixes and completeness',
                        all(original[k].startswith(r[k]) and '\ufffd' not in r[k]
                            for k in ('text', 'html') if k in r) and
                        r['response']['output_truncated'] == cut and r['truncated'] is False, r)
                request = {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/call',
                           'params': {'name': 'mail_get', 'arguments': args}}
                initialize = {'jsonrpc': '2.0', 'id': 0, 'method': 'initialize',
                              'params': {'protocolVersion': '2025-06-18', 'capabilities': {},
                                         'clientInfo': {'name': 'projection-test', 'version': '1'}}}
                initialized = {'jsonrpc': '2.0', 'method': 'notifications/initialized'}
                requests = '\n'.join(json.dumps(x) for x in (initialize, initialized, request)) + '\n'
                m = subprocess.run([t.LAUNCHER, 'mcp'], input=requests,
                                   capture_output=True, text=True, env=srv.env(), timeout=120)
                t.outputs.extend([m.stdout, m.stderr])
                # Measure only the tools/call response; the handshake is separate.
                tool_wire = next(line for line in m.stdout.splitlines() if json.loads(line).get('id') == 1)
                inner = json.loads(tool_wire)['result']['content'][0]['text']
                t.check(f'projection {name}/{mode}: MCP/CLI parity', json.loads(inner) == r and
                        len(inner.encode()) <= 1200)
                print('MEASURE', name, mode, len(line.encode()), len(line), len(tool_wire.encode()) + 1)
            c, r = t.tool(srv, 'mail_get', {'uid': 1, 'projection': 'metadata',
                                          'max_bytes': 1024, 'max_response_bytes': 1200})
            t.check(f'projection {name}: fetched truncation survives', c == 0 and r.get('truncated') is True, r)
            c, r = t.tool(srv, 'mail_get', {'uid': 1, 'max_response_bytes': 1})
            t.check(f'projection {name}: impossible budget rejected', c != 0 and
                    'too small' in r.get('error', '') and 'retry' in r['error'], r)
            t.check(f'projection {name}: mailbox unchanged', srv.st()['mailboxes'] == before)
        finally:
            srv.stop()
    srv = t.Server(work)
    try:
        for invalid in ({'projection': 'jsonpath'}, {'max_response_bytes': 0},
                        {'projection': 'clean', 'view': 'safe'},
                        {'max_response_bytes': -1}, {'max_response_bytes': 16777217},
                        {'max_response_bytes': 4294967296}):
            before = len(srv.log_records())
            code, error = t.tool(srv, 'mail_get', dict(uid=1, **invalid))
            t.check('projection: invalid argument refused before connecting',
                    code != 0 and 'error' in error and len(srv.log_records()) == before, error)
        c, r = t.tool(srv, 'mail_get_new', {'max_response_bytes': 800})
        t.check('projection cursor: rejected page never advances', c != 0 and
                'next_since_uid' not in r and 'same checkpoint' in r.get('error', ''), r)
        since, validity, got = 0, 0, []
        for _ in range(10):
            c, r = t.tool(srv, 'mail_get_new', {'since_uid': since, 'uidvalidity': validity,
                                              'limit': 1, 'max_response_bytes': 1500})
            t.check('projection cursor: bounded page', c == 0, r)
            if c:
                break
            got.extend(m['uid'] for m in r['messages'])
            since, validity = r['next_since_uid'], r['uidvalidity']
            if not r['has_more']:
                break
        t.check('projection cursor: all arrivals retrieved', got == [1, 2, 3, 4, 5, 6], got)
        c, r = t.tool(srv, 'mail_get_new', {'since_uid': since, 'uidvalidity': 1,
                                          'max_response_bytes': 800})
        t.check('projection cursor: reset retained', c == 0 and r.get('uidvalidity_changed') is True
                and r.get('next_since_uid') == 0 and r.get('has_more') is True, r)
    finally:
        srv.stop()
    clean_hardening(t, work)


def clean_hardening(t, work):
    def html_msg(uid, subject, body):
        raw = (f'From: sender@example.test\r\nSubject: {subject}\r\n'
               'Content-Type: text/html; charset=utf-8\r\n'
               'Content-Transfer-Encoding: base64\r\n\r\n'
               + t.base64.b64encode(body.encode()).decode())
        return {'uid': uid, 'flags': [], 'internaldate': '01-Jan-2026 00:00:00 +0000', 'raw': raw}

    pad = 'x' * 9000
    links_html = (
        '<a href="javascript:alert(1)">js</a>'
        '<a href="java&#x09;script:alert(2)">jstab</a>'
        '<a href="data:text/html,x">data</a>'
        '<a href="vbscript:msgbox(1)">vbs</a>'
        '<a style="display:none" href="https://hidden-self.example.test">HiddenSelf</a>'
        '<div style="display:none"><a href="https://hidden-anc.example.test">HiddenAnc</a></div>'
        '<div hidden>AttrHidden<a href="https://hidden-attr.example.test">HiddenAttr</a></div>'
        '<div hidden="until-found">UntilFound</div>'
        '<div data-hidden="1" class="hidden">VisibleAttr</div>'
        f'<a id="bm" data-pad="{pad}">NoHref</a>'
        f'<a data-pad="{pad}" href="https://oversized.example.test">BigHref</a>'
        '<a href="https://example.com/ok">Safe</a>'
        '<a href="/rel/path">Rel</a>'
        '<a href="https://outer.example.test">Outer <span style="display:none">Secret</a> Tail'
    )
    deep_html = (
        'Start' + ('<div>' * 256)
        + '<div style="display:none">DeepHidden</div>'
        + '<a href="https://deep.example.test">DeepLink</a>After'
        + ('</div>' * 257) + '<p>Tail</p>'
    )
    cdata_html = '<![CDATA[a]]]b]]>'
    otp_html = ('<p>Your verification code is 482&#8203;603</p>'
                '<a href="https://example.com/?c=482603">Verify</a>')
    otp_raw = (
        'From: sender@example.test\r\nSubject: Reference 482603\r\n'
        'Content-Type: multipart/mixed; boundary=otpb\r\n\r\n'
        '--otpb\r\nContent-Type: text/html; charset=utf-8\r\n'
        'Content-Transfer-Encoding: base64\r\n\r\n'
        + t.base64.b64encode(otp_html.encode()).decode() + '\r\n'
        '--otpb\r\nContent-Type: text/plain\r\n'
        'Content-Disposition: attachment; filename="receipt-482603.txt"\r\n\r\nhello\r\n'
        '--otpb--\r\n'
    )
    # The CID image is the second file part, so its zero-based attachment
    # index is 1; an index counted from the HTML part or from 1 differs.
    cid_html = '<p>Logo</p><img src="cid:logo@example.test" alt="logo">'
    cid_raw = (
        'From: sender@example.test\r\nSubject: Clean CID index\r\n'
        'Content-Type: multipart/related; boundary=relb\r\n\r\n'
        '--relb\r\nContent-Type: text/html; charset=utf-8\r\n\r\n' + cid_html + '\r\n'
        '--relb\r\nContent-Type: application/pdf\r\n'
        'Content-Disposition: attachment; filename="terms.pdf"\r\n'
        'Content-ID: <terms@example.test>\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERi0=\r\n'
        '--relb\r\nContent-Type: image/png\r\n'
        'Content-Disposition: inline; filename="logo.png"\r\n'
        'Content-ID: <logo@example.test>\r\nContent-Transfer-Encoding: base64\r\n\r\niVBORw0K\r\n'
        '--relb--\r\n'
    )
    # The code is split by a zero-width space that only the clean text
    # removes, and the link does not carry it.
    late_otp_html = ('<p>Your verification code is 482&#8203;603</p>'
                     '<a href="https://example.test/verify">Verify</a>')
    head = "<head><title>Offer</title><meta charset='utf-8'>"
    secret = "<div style='display:none'>Secret</div>"
    head_html = head + secret + "<p>Hello <a href='https://example.test/a'>there</a></p>"
    nested_html = ('<table><tr><td>Name</td><td><table><tr><td>A</td><td>B</td></tr></table>'
                   '</td><td>Total</td></tr></table>')
    plain_html = '  Tea⁠​ and\t\tcake '
    fixture = copy.deepcopy(t.FIX)
    fixture['mailboxes']['INBOX']['messages'] = [
        html_msg(1, 'Clean hardening', links_html),
        html_msg(2, 'Clean depth overflow', deep_html),
        html_msg(3, 'Clean CDATA ledger', cdata_html),
        {'uid': 4, 'flags': [], 'internaldate': '01-Jan-2026 00:00:00 +0000', 'raw': otp_raw},
        {'uid': 5, 'flags': [], 'internaldate': '01-Jan-2026 00:00:00 +0000', 'raw': cid_raw},
        html_msg(6, 'Reference', late_otp_html),
        html_msg(7, 'Clean head close', head_html),
        html_msg(8, 'Clean nested table', nested_html),
        html_msg(9, 'Clean markup-free', plain_html),
    ]
    srv = t.Server(work, fixture=fixture)
    try:
        c, r = t.tool(srv, 'mail_get', {'uid': 1, 'projection': 'clean'})
        hrefs = [row['href'] for row in r.get('links', [])]
        labels = [row['text'] for row in r.get('links', [])]
        t.check('clean hardening: unsafe schemes, hidden anchors, hidden attr and oversized anchors',
                c == 0 and hrefs == ['https://example.com/ok', '/rel/path', 'https://outer.example.test']
                and labels == ['Safe', 'Rel', 'Outer']
                and r.get('links_omitted') == 5
                and 'VisibleAttr' in r.get('text', '')
                and all(secret not in r.get('text', '') for secret in
                        ('HiddenSelf', 'HiddenAnc', 'AttrHidden', 'UntilFound', 'Secret')), r)

        c, deep = t.tool(srv, 'mail_get', {'uid': 2, 'projection': 'clean'})
        conv = deep.get('text_conversion', {})
        rem = conv.get('removed', {})
        t.check('clean hardening: visibility depth overflow fails closed',
                c == 0 and deep.get('text') == 'Start'
                and deep.get('links') == [] and deep.get('links_omitted') == 0
                and conv.get('source_bytes') == len(deep_html.encode())
                and rem.get('hidden_bytes', 0) > 0, deep)

        c, cdata = t.tool(srv, 'mail_get', {'uid': 3, 'projection': 'clean'})
        cconv = cdata.get('text_conversion', {})
        crem = cconv.get('removed', {})
        t.check('clean hardening: CDATA closing delimiter charged to markup bucket',
                c == 0 and cdata.get('text') == 'a]]]b'
                and cconv.get('source_bytes') == 17 and cconv.get('text_source_bytes') == 5
                and crem.get('markup_bytes') == 12
                and all(crem.get(k) == 0 for k in ('css_bytes', 'script_bytes', 'comment_bytes', 'hidden_bytes')),
                cdata)

        c, otp_single = t.tool(srv, 'mail_get', {'uid': 4, 'projection': 'clean'},
                               MAILBEND_OTP='redact')
        t.check('clean hardening: clean-body OTP propagates to subject and attachments on mail_get',
                c == 0 and otp_single.get('sensitive') == 'otp'
                and otp_single.get('subject') == 'Reference [redacted]'
                and (otp_single.get('attachments') or [{}])[0].get('filename') == 'receipt-[redacted].txt'
                and '482603' not in json.dumps(otp_single)
                and otp_single.get('links') == [] and otp_single.get('links_omitted') == 1, otp_single)

        c, otp_batch = t.tool(srv, 'mail_get_many',
                              {'uids': [4], 'uidvalidity': t.INBOX_VALIDITY, 'projection': 'clean'},
                              MAILBEND_OTP='redact')
        item = (otp_batch.get('messages') or [{}])[0]
        t.check('clean hardening: clean-body OTP propagates to subject and attachments on mail_get_many',
                c == 0 and item.get('sensitive') == 'otp'
                and item.get('subject') == 'Reference [redacted]'
                and (item.get('attachments') or [{}])[0].get('filename') == 'receipt-[redacted].txt'
                and '482603' not in json.dumps(otp_batch)
                and item.get('links') == [] and item.get('links_omitted') == 1, otp_batch)

        # Issue #68's owner asked for cid: images mapped to attachment rows.
        embedded = [{'attachment_index': 1, 'count': 1}]
        c, cid = t.tool(srv, 'mail_get', {'uid': 5, 'projection': 'clean'})
        rows = [(a.get('filename'), a.get('content_id'), a.get('disposition'))
                for a in cid.get('attachments', [])]
        t.check('clean hardening: cid image maps to its nonzero attachment index on mail_get',
                c == 0 and cid.get('text_conversion', {}).get('removed', {}).get('embedded_images') == embedded
                and rows == [('terms.pdf', '<terms@example.test>', 'attachment'),
                             ('logo.png', '<logo@example.test>', 'inline')], cid)
        c, cid_batch = t.tool(srv, 'mail_get_many',
                              {'uids': [5], 'uidvalidity': t.INBOX_VALIDITY, 'projection': 'clean'})
        cid_item = (cid_batch.get('messages') or [{}])[0]
        t.check('clean hardening: cid image maps to its nonzero attachment index on mail_get_many',
                c == 0 and cid_item.get('text_conversion', {}).get('removed', {}).get('embedded_images')
                == embedded, cid_batch)

        # README's OTP modes: a code only the clean text shows still labels
        # the read; show keeps it, redact masks it.
        c, late_default = t.tool(srv, 'mail_get', {'uid': 6}, MAILBEND_OTP='show')
        c2, late_show = t.tool(srv, 'mail_get', {'uid': 6, 'projection': 'clean'}, MAILBEND_OTP='show')
        verify = [{'n': 1, 'text': 'Verify', 'href': 'https://example.test/verify', 'kind': 'direct',
                   'text_host_mismatch': False}]
        t.check('clean hardening: code shown only by the clean text labels the read under show',
                c == 0 and 'sensitive' not in late_default and c2 == 0
                and late_show.get('sensitive') == 'otp' and '482603' in late_show.get('text', '')
                and late_show.get('links') == verify and late_show.get('links_omitted') == 0, late_show)
        c, late_redact = t.tool(srv, 'mail_get', {'uid': 6, 'projection': 'clean'}, MAILBEND_OTP='redact')
        t.check('clean hardening: code shown only by the clean text is masked under redact',
                c == 0 and late_redact.get('sensitive') == 'otp' and '482603' not in json.dumps(late_redact)
                and late_redact.get('links') == verify, late_redact)

        # Issue #68 asks for readable structure; each ledger bucket is
        # measured here from the fixture's own regions.
        c, headed = t.tool(srv, 'mail_get', {'uid': 7, 'projection': 'clean'})
        hconv = headed.get('text_conversion', {})
        hidden = len((head + secret).encode())
        t.check('clean hardening: start tag after head content opens the body',
                c == 0 and headed.get('text') == 'Hello there'
                and headed.get('links') == [{'n': 1, 'text': 'there', 'href': 'https://example.test/a',
                                             'kind': 'direct', 'text_host_mismatch': False}]
                and hconv.get('source_bytes') == len(head_html.encode())
                and hconv.get('text_source_bytes') == len('Hello there')
                and hconv.get('removed', {}).get('hidden_bytes') == hidden
                and hconv.get('removed', {}).get('markup_bytes')
                == len(head_html.encode()) - hidden - len('Hello there'), headed)
        c, nested = t.tool(srv, 'mail_get', {'uid': 8, 'projection': 'clean'})
        t.check('clean hardening: nested table keeps the outer row separators',
                c == 0 and nested.get('text') == 'Name |\n\nA | B\n\n| Total'
                and nested.get('text_conversion', {}).get('source_bytes') == len(nested_html.encode()), nested)
        c, plain = t.tool(srv, 'mail_get', {'uid': 9, 'projection': 'clean'})
        pconv = plain.get('text_conversion', {})
        t.check('clean hardening: markup-free HTML keeps every character but whitespace',
                c == 0 and plain.get('text') == 'Tea⁠​ and cake'
                and pconv.get('source_bytes') == len(plain_html.encode())
                and pconv.get('text_source_bytes') == len(plain_html.encode()), plain)
    finally:
        srv.stop()
