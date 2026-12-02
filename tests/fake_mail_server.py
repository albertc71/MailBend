#!/usr/bin/env python3
"""A fake IMAP+SMTP server over TLS, used to exercise mailbend-tls (and the
Bend core above it) without touching a real mail account.

Usage:
    python3 fake_mail_server.py --certdir DIR --fixture FILE --state FILE \\
        --log FILE [--caps MOVE,UIDPLUS,SPECIAL-USE,IDLE] [--no-starttls] \\
        [--cert-name server] [--silent-port] [--delim /] [--nil-delim INBOX]
        [--drop-after COPY] [--drop-unanswered COPY] [--reject SUBSCRIBE]
        [--permanent-flags '\\Seen,\\Flagged' [--session-flags] | --no-permanent-flags]
        [--noisy-store] [--flags-first] [--fetch-no-flags UID[,UID]] [--file-sent MAILBOX]
        [--bodystructure real|omit|corrupt]

Binds IMAP (implicit TLS) and SMTP (STARTTLS, unless --no-starttls; implicit TLS with --smtp-implicit) on
127.0.0.1 with OS-assigned ports, prints one line

    READY imap=<port> smtp=<port> [silent=<port>]

and then serves until it receives SIGTERM/SIGINT. Every client command is
logged to --log as JSONL, and the mailbox/sent state is written to --state
after every mutation (see State.save below for the exact shape).

--delim sets the hierarchy delimiter LIST reports ("/" by default).
--drop-after VERB[,VERB] closes the IMAP connection right after answering
the named command (COPY, STORE, ...), to test a session that is cut off
part-way through a plan. --drop-unanswered does the same but runs the command
and never answers it; --reject answers it NO without running it. A fault
name VERB#N applies only to the Nth such command since the server started.
--nil-delim NAME[,NAME] (or *) reports a NIL delimiter for those mailboxes.
The fixture's "list_delimiters" can override the delimiter of individual LIST entries.
Its "case_insensitive_select" flag lets EXAMINE and SELECT resolve unique case aliases.
SELECT announces PERMANENTFLAGS with \\* (any keyword) unless
--permanent-flags FLAG[,FLAG] announces only those flags and silently keeps
only them on STORE; with --session-flags it still stores the others, as a
server that keeps them for the session only may (RFC 3501 7.1).
--no-permanent-flags announces none. --noisy-store answers every STORE with
FETCH updates (one by sequence number only, one with the UID twice) and
follows each FETCH answer with a duplicate, an update without FLAGS and an
update by sequence number only, with no flags. --flags-first precedes each
FETCH answer with an unsolicited update holding only UID and FLAGS (RFC 9051
7.5.2). --fetch-no-flags UID[,UID]
leaves FLAGS out of the FETCH answers for those UIDs. --file-sent MAILBOX
appends every message accepted over SMTP to MAILBOX, seen, as a provider
that files sent mail itself does.

FETCH BODYSTRUCTURE answers a message's "bodystructure" fixture text when it
has one, else the structure computed from its raw text (RFC 3501 7.4.2).
--bodystructure omit leaves the item out of the answer, as a server that
does not support it may; corrupt answers a malformed one.

A fixture's "list_rows" maps a mailbox to the attributes of each LIST row
that names it, in order, so a server can list one mailbox more than once.

With X-GM-EXT-1 in --caps, ordinary LIST shows the role attributes with or
without SPECIAL-USE, as Gmail's does: "All LIST responses contain these
Special-Use attributes"
(https://developers.google.com/workspace/gmail/imap/imap-extensions).

This file speaks just enough of IMAP4rev1 and ESMTP to drive the MailBend
transport and Bend parser; it is not a general-purpose mail server.
"""
import argparse
import email
import email.message
import email.utils
import base64
import json
import os
import re
import signal
import socket
import ssl
import sys
import threading
import time
from datetime import datetime, timezone
from email.header import decode_header
from urllib.parse import quote_from_bytes

# --------------------------------------------------------------------------
# Modified UTF-7 (RFC 3501 5.1.3), used for IMAP mailbox names on the wire.
# --------------------------------------------------------------------------


def mutf7_encode(name: str) -> str:
    """Encodes a mailbox name (unicode) to modified UTF-7 (ASCII str)."""
    out = []
    i, n = 0, len(name)
    while i < n:
        c = name[i]
        if 0x20 <= ord(c) <= 0x7E and c != '&':
            out.append(c)
            i += 1
        elif c == '&':
            out.append('&-')
            i += 1
        else:
            j = i
            while j < n and not (0x20 <= ord(name[j]) <= 0x7E):
                j += 1
            chunk = name[i:j].encode('utf-16-be')
            b64 = base64.b64encode(chunk).decode('ascii').rstrip('=').replace('/', ',')
            out.append('&' + b64 + '-')
            i = j
    return ''.join(out)


def mutf7_decode(wire: str) -> str:
    """Decodes a modified-UTF-7 ASCII string back to a unicode mailbox name."""
    out = []
    i, n = 0, len(wire)
    while i < n:
        c = wire[i]
        if c != '&':
            out.append(c)
            i += 1
            continue
        j = i + 1
        if j < n and wire[j] == '-':
            out.append('&')
            i = j + 1
            continue
        k = j
        while k < n and wire[k] != '-':
            k += 1
        b64 = wire[j:k].replace(',', '/')
        b64 += '=' * (-len(b64) % 4)
        try:
            out.append(base64.b64decode(b64).decode('utf-16-be'))
        except Exception:
            out.append(wire[i:k])
        i = k + 1 if k < n else k
    return ''.join(out)


# --------------------------------------------------------------------------
# Small exceptions used to control the per-connection command loop.
# --------------------------------------------------------------------------


class ConnectionClosed(Exception):
    """The peer closed the connection (cleanly or otherwise)."""


class ProtocolError(Exception):
    """The peer sent something that does not fit the wire grammar."""


class CommandAborted(Exception):
    """A command was rejected before its literal was requested/read."""


class UnknownSearchKey(Exception):
    """A SEARCH key this server does not implement (answered with BAD)."""


# --------------------------------------------------------------------------
# Buffered line/byte reader shared by IMAP and SMTP, over a plain or TLS
# socket (both expose recv()/sendall()).
# --------------------------------------------------------------------------


class Conn:
    def __init__(self, sock):
        self.sock = sock
        self.buf = b''

    def _fill(self):
        try:
            chunk = self.sock.recv(65536)
        except (OSError, ValueError):
            raise ConnectionClosed()
        if not chunk:
            raise ConnectionClosed()
        self.buf += chunk

    def readline(self):
        """Returns one line including its trailing \\n, or None at a clean EOF."""
        while b'\n' not in self.buf:
            try:
                self._fill()
            except ConnectionClosed:
                if self.buf:
                    raise ProtocolError('connection closed mid-line')
                return None
        idx = self.buf.index(b'\n')
        line, self.buf = self.buf[:idx + 1], self.buf[idx + 1:]
        return line

    def readexact(self, n):
        while len(self.buf) < n:
            self._fill()
        data, self.buf = self.buf[:n], self.buf[n:]
        return data

    def write(self, data: bytes):
        try:
            self.sock.sendall(data)
        except (OSError, ValueError):
            raise ConnectionClosed()


# --------------------------------------------------------------------------
# Shared mutable state: mailboxes/messages/sent, guarded by one lock and
# persisted to --state after every mutation.
# --------------------------------------------------------------------------


class State:
    def __init__(self, fixture: dict, state_path: str):
        self.lock = threading.RLock()
        self.state_path = state_path
        self.echo_login = False
        self.lowercase_codes = False
        self.special_on_request = False
        self.special_return_fails = False
        self.omit_special_use = set()
        self.special_plain_roles = None
        self.delim = '/'
        self.nil_delim = set()
        self.drop_after = set()
        self.drop_unanswered = set()
        self.reject = set()
        self.permanent_flags = DEFAULT_PERMANENT_FLAGS
        self.session_flags = False
        self.noisy_store = False
        self.fetch_no_flags = set()
        self.fetch_bad_flags = set()
        self.search_response = "normal"
        self.candidate_search_faults = fixture.get("candidate_search_faults", {})
        self.search_responses = fixture.get("search_responses", {})
        self.untagged_replies = fixture.get("untagged_replies", {})
        self.move_copyuid = fixture.get("move_copyuid")
        self.move_tagged_copyuid = fixture.get("move_tagged_copyuid")
        self.move_limit = fixture.get("move_limit")
        self.move_skip = set(fixture.get("move_skip", []))
        self.move_message_limit = fixture.get("move_message_limit")
        self.move_interleaving = fixture.get("move_interleaving", {})
        self.copyuid_override = fixture.get("copyuid_override")
        self.folder_status_script = fixture.get("folder_status_script", {})
        self.folder_modseq = {name: str(mb.get("highest_modseq", "1"))
                             for name, mb in fixture['mailboxes'].items()}
        self.remove_after_fetch = set()
        self.measure_responses = False
        self.flags_first = False
        self.cut_goodbye = False
        self.file_sent = None
        self.bodystructure = 'real'
        self.quota_reply = fixture.get('quota_reply', '')
        self.quota_status = fixture.get('quota_status', 'OK')
        self.quota_refusals = fixture.get('quota_refusals', {})
        self.smtp_auth = fixture.get('smtp_auth', 'PLAIN LOGIN')
        self.smtp_auth_before_tls = fixture.get('smtp_auth_before_tls', '')
        self.smtp_greeting = fixture.get('smtp_greeting', 'fake ESMTP')
        # Synthetic protocol refusals, including deliberately hostile server text.
        self.imap_auth_refusal = fixture.get('imap_auth_refusal', '')
        self.imap_auth_bye = fixture.get('imap_auth_bye', '')
        self.imap_greeting_refusal = fixture.get('imap_greeting_refusal', '')
        self.imap_greeting = fixture.get('imap_greeting', '* OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] fake ready\r\n')
        self.smtp_auth_refusal = fixture.get('smtp_auth_refusal', '')
        self.smtp_auth_refusal_stage = fixture.get('smtp_auth_refusal_stage', 'command')
        self.smtp_greeting_refusal = fixture.get('smtp_greeting_refusal', '')
        self.seen = {}
        self.examine_count = 0
        self.examine_changes = fixture.get("examine_changes", [])
        self.select_uidvalidity = fixture.get("select_uidvalidity", {})
        self.uidnext_response = fixture.get("uidnext_response", {})
        self.list_rows = fixture.get("list_rows", {})
        self.list_delimiters = fixture.get("list_delimiters", {})
        self.case_insensitive_select = fixture.get("case_insensitive_select", False)
        mailboxes = {}
        for name, mb in fixture['mailboxes'].items():
            messages = [dict(m) for m in mb.get('messages', [])]
            uidnext = max([m['uid'] for m in messages], default=0) + 1
            mailboxes[name] = {
                'uidvalidity': mb['uidvalidity'],
                'special': list(mb.get('special', [])),
                'messages': messages,
                'uidnext': uidnext,
            }
        self.data = {
            'user': fixture['user'],
            'password': fixture['password'],
            'mailboxes': mailboxes,
            'subscribed': list(fixture.get('subscribed', [])),
            'sent': [],
        }
        self.save()

    def add_mailbox(self, name: str):
        """Creates an empty mailbox with a UIDVALIDITY no other mailbox has."""
        mailboxes = self.data['mailboxes']
        mailboxes[name] = {
            'uidvalidity': max(mb['uidvalidity'] for mb in mailboxes.values()) + 1,
            'special': [],
            'messages': [],
            'uidnext': 1,
        }

    def exists(self, name: str) -> bool:
        """Whether a mailbox has this name; only INBOX is case-insensitive."""
        return name in self.data['mailboxes'] or (
            name.upper() == 'INBOX' and any(n.upper() == 'INBOX' for n in self.data['mailboxes']))

    def superiors(self, name: str):
        """The names of the folders above `name`, outermost first."""
        levels = name.split(self.delim)
        return [self.delim.join(levels[:n]) for n in range(1, len(levels))]

    def save(self):
        """Atomically (write-temp + rename) persists the full current state."""
        tmp = self.state_path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(self.data, f, ensure_ascii=False, indent=1)
        os.replace(tmp, self.state_path)


class Logger:
    def __init__(self, path: str, composed: str | None = None):
        self.composed = composed
        if composed:
            open(composed, 'w', encoding='utf-8').close()
        self.lock = threading.Lock()
        self.path = path
        open(path, 'w', encoding='utf-8').close()

    def log(self, proto: str, line: str):
        with self.lock:
            with open(self.path, 'a', encoding='utf-8') as f:
                f.write(json.dumps({'proto': proto, 'line': line}, ensure_ascii=False) + '\n')


    def composition(self, protocol: str, raw: str):
        if self.composed:
            with self.lock, open(self.composed, 'a', encoding='utf-8') as stream:
                stream.write(json.dumps({'protocol': protocol, 'raw': raw}) + '\n')


# --------------------------------------------------------------------------
# IMAP wire tokenizer: builds a tree of atoms (bytes), quoted strings
# (bytes, unescaped) and parenthesized lists (python lists), with literal
# content spliced in as a single already-resolved bytes token.
# --------------------------------------------------------------------------


class Tokenizer:
    def __init__(self):
        self.stack = [[]]

    def feed_text(self, data: bytes):
        i, n = 0, len(data)
        while i < n:
            c = data[i]
            if c in (0x20, 0x0D, 0x0A):
                i += 1
                continue
            if c == 0x28:  # '('
                new = []
                self.stack[-1].append(new)
                self.stack.append(new)
                i += 1
                continue
            if c == 0x29:  # ')'
                if len(self.stack) > 1:
                    self.stack.pop()
                i += 1
                continue
            if c == 0x22:  # '"'
                j = i + 1
                out = bytearray()
                while j < n and data[j] != 0x22:
                    if data[j] == 0x5C and j + 1 < n:  # backslash escape
                        j += 1
                    out.append(data[j])
                    j += 1
                self.stack[-1].append(bytes(out))
                i = j + 1
                continue
            j = i
            while j < n and data[j] not in (0x20, 0x28, 0x29, 0x0D, 0x0A):
                j += 1
            self.stack[-1].append(data[i:j])
            i = j

    def feed_literal(self, data: bytes):
        self.stack[-1].append(data)


def astring_val(tok) -> str:
    return tok.decode('latin-1') if isinstance(tok, bytes) else ''


def imap_quote(s: str) -> str:
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


LIT_RE = re.compile(rb'\{(\d+)\+?\}\r\n$')

# LIST attributes such as \\Noselect describe mailbox structure, not roles.
SPECIAL_USE_ROLES = {'all', 'archive', 'drafts', 'flagged', 'junk', 'sent', 'trash'}


def parse_role_names(value: str) -> set:
    """Accept comma-separated role names, with optional leading backslashes."""
    return {name.strip().lstrip('\\').lower() for name in value.split(',') if name.strip()}


def parse_upper_names(value: str) -> set:
    """Accept comma-separated names in upper case, such as COPY,STORE or MOVE,UIDPLUS."""
    return {name.strip().upper() for name in value.split(',') if name.strip()}


DEFAULT_PERMANENT_FLAGS = ['\\Answered', '\\Flagged', '\\Deleted', '\\Seen', '\\Draft', '\\*']


def parse_names(value: str) -> set:
    """Accept comma-separated names as given, such as INBOX,Work."""
    return {name.strip() for name in value.split(',') if name.strip()}


def list_attributes(attributes, state: State, roles_available: bool, requested: bool):
    """Filter role advertisements without hiding structural LIST attributes."""
    visible = []
    for attribute in attributes:
        role = attribute.lstrip('\\').lower()
        if role not in SPECIAL_USE_ROLES:
            visible.append(attribute)
            continue
        if not roles_available or role in state.omit_special_use:
            continue
        if not requested:
            if state.special_on_request:
                continue
            if state.special_plain_roles is not None and role not in state.special_plain_roles:
                continue
        visible.append(attribute)
    return visible


# --------------------------------------------------------------------------
# UID sets, search predicates, and header/body section helpers.
# --------------------------------------------------------------------------


def parse_uid_set(spec, uids_sorted):
    if spec is None or not uids_sorted:
        return []
    highest = uids_sorted[-1]
    existing = set(uids_sorted)
    result = set()
    for part in spec.split(','):
        part = part.strip()
        if not part:
            continue
        if ':' in part:
            a_s, b_s = part.split(':', 1)
            a = highest if a_s == '*' else int(a_s)
            b = highest if b_s == '*' else int(b_s)
            lo, hi = (a, b) if a <= b else (b, a)
            for u in uids_sorted:
                if lo <= u <= hi:
                    result.add(u)
        else:
            v = highest if part == '*' else int(part)
            if v in existing:
                result.add(v)
    return sorted(result)


def split_header_lines(header_block: str):
    """Splits a raw header block (ending in the blank line) into logical
    header lines, each keeping any folded (indented) continuation lines."""
    text = header_block[:-4] if header_block.endswith('\r\n\r\n') else header_block.rstrip('\r\n')
    if not text:
        return []
    merged = []
    for ln in text.split('\r\n'):
        if ln and ln[0] in (' ', '\t') and merged:
            merged[-1] += '\r\n' + ln
        else:
            merged.append(ln)
    return merged


def to_unicode(s: str) -> str:
    """Our 'raw'/wire strings are latin-1-per-byte (one char per byte). A
    search needle or a message header/body may actually hold UTF-8 bytes in
    that form; decoding to real Unicode before case-folding avoids corrupting
    multi-byte sequences (naively .lower()-ing a mojibake string mismatches
    a leading UTF-8 byte's case fold against its unrelated Latin-1 letter,
    which changes its byte value while continuation bytes stay put)."""
    try:
        return s.encode('latin-1').decode('utf-8')
    except (UnicodeDecodeError, UnicodeEncodeError):
        return s


def header_body_split(raw: str):
    sep = raw.find('\r\n\r\n')
    if sep == -1:
        return raw + '\r\n\r\n', ''
    return raw[:sep + 4], raw[sep + 4:]


def get_header_value(raw: str, name: str):
    header_block, _ = header_body_split(raw)
    for line in split_header_lines(header_block):
        k, _, v = line.partition(':')
        if k.strip().lower() == name.lower():
            return v.strip()
    return None


def rfc2047_decode(s: str) -> str:
    try:
        parts = decode_header(s)
    except Exception:
        return s
    out = []
    for part, enc in parts:
        if isinstance(part, bytes):
            try:
                out.append(part.decode(enc or 'utf-8', errors='replace'))
            except (LookupError, TypeError):
                out.append(part.decode('utf-8', errors='replace'))
        else:
            out.append(part)
    return ''.join(out)


def msg_date(m):
    date_part = m['internaldate'].split(' ')[0]
    return datetime.strptime(date_part, '%d-%b-%Y').date()


def parse_imap_date(s: str):
    return datetime.strptime(s.strip(), '%d-%b-%Y').date()


def parse_search_key(args, i, uids_sorted, caps):
    """Parses one search key at args[i]; returns (predicate, next_index)."""
    t = args[i]
    if isinstance(t, list):
        preds = []
        j = 0
        while j < len(t):
            p, j = parse_search_key(t, j, uids_sorted, caps)
            preds.append(p)
        return (lambda m, ps=preds: all(p(m) for p in ps)), i + 1

    word = t.decode('ascii', 'replace').upper() if isinstance(t, bytes) else ''
    if word == 'OR':
        left, j = parse_search_key(args, i + 1, uids_sorted, caps)
        right, j = parse_search_key(args, j, uids_sorted, caps)
        return (lambda m, a=left, b=right: a(m) or b(m)), j
    if word == 'ALL':
        return (lambda m: True), i + 1
    if word == 'UID':
        wanted = set(parse_uid_set(astring_val(args[i + 1]), uids_sorted))
        return (lambda m, w=wanted: m['uid'] in w), i + 2
    if word == 'SEEN':
        return (lambda m: '\\Seen' in m['flags']), i + 1
    if word == 'UNSEEN':
        return (lambda m: '\\Seen' not in m['flags']), i + 1
    if word == 'FLAGGED':
        return (lambda m: '\\Flagged' in m['flags']), i + 1
    if word == 'UNFLAGGED':
        return (lambda m: '\\Flagged' not in m['flags']), i + 1
    if word == 'ANSWERED':
        return (lambda m: '\\Answered' in m['flags']), i + 1
    if word == 'UNANSWERED':
        return (lambda m: '\\Answered' not in m['flags']), i + 1
    if word == 'DRAFT':
        return (lambda m: '\\Draft' in m['flags']), i + 1
    if word == 'UNDRAFT':
        return (lambda m: '\\Draft' not in m['flags']), i + 1
    if word == 'DELETED':
        return (lambda m: '\\Deleted' in m['flags']), i + 1
    if word == 'UNDELETED':
        return (lambda m: '\\Deleted' not in m['flags']), i + 1
    if word in ('KEYWORD', 'UNKEYWORD'):
        keyword = astring_val(args[i + 1]).lower()
        return (lambda m: (keyword in {flag.lower() for flag in m['flags']})
                == (word == 'KEYWORD')), i + 2
    if word in ('LARGER', 'SMALLER'):
        threshold = int(astring_val(args[i + 1]))
        def size_match(m):
            size = m.get('reported_size', len(m['raw'].encode('utf-8')))
            return size > threshold if word == 'LARGER' else size < threshold
        return size_match, i + 2
    if word in ('YOUNGER', 'OLDER') and 'WITHIN' in caps:
        cutoff = int(time.time()) - int(astring_val(args[i + 1]))
        def age_match(m):
            received = datetime.strptime(m['internaldate'], '%d-%b-%Y %H:%M:%S %z').timestamp()
            return received >= cutoff if word == 'YOUNGER' else received <= cutoff
        return age_match, i + 2
    if word == 'HEADER':
        field = astring_val(args[i + 1])
        needle = to_unicode(astring_val(args[i + 2])).lower()

        def pred(m, f=field, nd=needle):
            val = get_header_value(m['raw'], f)
            return val is not None and nd in to_unicode(val).lower()
        return pred, i + 3
    if word in ('FROM', 'TO', 'CC', 'SUBJECT'):
        needle = to_unicode(astring_val(args[i + 1])).lower()

        def pred(m, hn=word, nd=needle):
            val = get_header_value(m['raw'], hn)
            if val is None:
                return False
            if nd in to_unicode(val).lower():
                return True
            return nd in rfc2047_decode(val).lower()
        return pred, i + 2
    if word in ('BODY', 'TEXT'):
        needle = to_unicode(astring_val(args[i + 1])).lower()

        def pred(m, nd=needle, w=word):
            if w == 'TEXT':
                return nd in to_unicode(m['raw']).lower()
            _, body = header_body_split(m['raw'])
            return nd in to_unicode(body).lower()
        return pred, i + 2
    if word in ('SINCE', 'SENTSINCE', 'SENTBEFORE', 'BEFORE', 'ON'):
        d = parse_imap_date(astring_val(args[i + 1]))

        def pred(m, w=word, d=d):
            if w in ('SENTSINCE', 'SENTBEFORE'):
                from email.utils import parsedate_to_datetime
                try:
                    header = to_unicode(get_header_value(m['raw'], 'Date'))
                    # email.utils does not separate a day and named month in obs-date.
                    header = re.sub(r'(?<!\d)(\d{1,2})([A-Za-z]{3})(\d{4})(?=\s)', r'\1 \2 \3', header)
                    md = parsedate_to_datetime(header).date()
                except (TypeError, ValueError, AttributeError):
                    return False
            else:
                md = msg_date(m)
            if w in ('SINCE', 'SENTSINCE'):
                return md >= d
            if w in ('BEFORE', 'SENTBEFORE'):
                return md < d
            return md == d
        return pred, i + 2
    if word == 'NOT':
        p, ni = parse_search_key(args, i + 1, uids_sorted, caps)
        return (lambda m, p=p: not p(m)), ni
    if word == 'CHARSET':
        # a stray CHARSET not at the very front; skip it and its value
        return (lambda m: True), i + 2
    raise UnknownSearchKey(word)


SECTION_RE = re.compile(rb'^(BODY\.PEEK|BODY)\[([^\]]*)\](?:<(\d+)(?:\.(\d+))?>)?$', re.IGNORECASE)
FIELDS_RE = re.compile(r'^HEADER\.FIELDS\s*\((.*)\)$', re.IGNORECASE | re.DOTALL)


def normalize_fetch_items(raw_items):
    """Recombines the tokenizer's split of e.g.
    BODY.PEEK[HEADER.FIELDS (FROM TO)] into one ('SECTION', spec) entry;
    other FETCH item atoms become ('ATOM', token)."""
    out = []
    i, n = 0, len(raw_items)
    while i < n:
        t = raw_items[i]
        if isinstance(t, bytes):
            up = t.upper()
            if up.endswith(b'HEADER.FIELDS') and (up.startswith(b'BODY[') or up.startswith(b'BODY.PEEK[')):
                fields_list = raw_items[i + 1] if i + 1 < n and isinstance(raw_items[i + 1], list) else []
                closer = raw_items[i + 2] if i + 2 < n and isinstance(raw_items[i + 2], bytes) else b']'
                fields_text = ' '.join(x.decode('latin-1') for x in fields_list if isinstance(x, bytes))
                combined = t + b' (' + fields_text.encode('latin-1') + b')' + closer
                out.append(('SECTION', combined))
                i += 3
            elif b'BODY' in up and b'[' in up:
                out.append(('SECTION', t))
                i += 1
            else:
                out.append(('ATOM', t))
                i += 1
        else:
            i += 1  # a stray top-level list; not a valid FETCH item, skip it
    return out


def structure_params(params):
    """A BODYSTRUCTURE parameter list from (name, value) pairs; NIL for none."""
    if not params:
        return 'NIL'
    items = []
    for name, value in params:
        if isinstance(value, tuple):
            # Keep the charset and original octets in an ASCII IMAP quoted value.
            charset, language, octets = value
            name += '*'
            value = f"{charset or ''}'{language or ''}'{quote_from_bytes(octets.encode('latin-1'), safe='')}"
        items += [imap_quote(name.upper()), imap_quote(str(value))]
    return '(' + ' '.join(items) + ')'


def structure_disposition(part):
    """A part's body disposition, "(type (params))", or NIL."""
    params = part.get_params(header='content-disposition')
    if not params:
        return 'NIL'
    kind = params[0][0]
    return '(' + imap_quote(kind.upper()) + ' ' + structure_params(params[1:]) + ')'


def body_structure(part) -> str:
    """The BODYSTRUCTURE of a parsed message or part, with extension data."""
    if part.get_content_maintype() == "multipart":
        subparts = ''.join(body_structure(p) for p in part.get_payload())
        return '(' + subparts + ' ' + imap_quote(part.get_content_subtype().upper()) + ' ' + \
            structure_params(part.get_params()[1:]) + ' NIL NIL NIL)'
    maintype, subtype = part.get_content_maintype(), part.get_content_subtype()
    payload = part.get_payload()
    text = payload if isinstance(payload, str) else ''.join(p.as_string() for p in payload)
    encoding = (part.get('Content-Transfer-Encoding') or '7BIT').strip().upper()
    params = part.get_params()[1:] if part.get('Content-Type') else [('charset', 'us-ascii')]
    fields = [imap_quote(maintype.upper()), imap_quote(subtype.upper()), structure_params(params),
              'NIL', 'NIL', imap_quote(encoding), str(len(text))]
    if maintype == 'text':
        fields.append(str(text.count('\n')))
    elif maintype == 'message' and subtype == 'rfc822':
        inner = payload[0] if isinstance(payload, list) and payload else email.message.Message()
        fields += ['NIL', body_structure(inner), str(inner.as_string().count('\n'))]
    fields += ['NIL', structure_disposition(part), 'NIL', 'NIL']
    return '(' + ' '.join(fields) + ')'


def render_section(spec: bytes, m: dict):
    """Returns (response_item_name, content, sets_seen) for one BODY[...]
    or BODY.PEEK[...] fetch item."""
    mm = SECTION_RE.match(spec)
    if not mm:
        return spec.decode('latin-1'), '', False
    peek = mm.group(1).upper() == b'BODY.PEEK'
    inside = mm.group(2).decode('latin-1')
    start = mm.group(3)
    count = mm.group(4)
    header_block, body_block = header_body_split(m['raw'])
    inside_upper = inside.upper()
    if inside == '':
        content = m['raw']
    elif inside_upper == 'HEADER':
        content = header_block
    elif inside_upper == 'TEXT':
        content = body_block
    elif inside_upper.startswith('HEADER.FIELDS'):
        fm = FIELDS_RE.match(inside)
        names = [x.strip().lower() for x in fm.group(1).split()] if fm else []
        lines = split_header_lines(header_block)
        kept = [ln for ln in lines if ln.split(':', 1)[0].strip().lower() in names]
        content = ''.join(ln + '\r\n' for ln in kept) + '\r\n'
    elif re.fullmatch(r"[1-9][0-9]*(?:\.[1-9][0-9]*)*", inside):
        part = email.message_from_string(m['raw'])
        for component in map(int, inside.split('.')):
            if part.get_content_maintype() == 'multipart':
                payload = part.get_payload()
                part = payload[component - 1] if component <= len(payload) else None
            elif component != 1:
                part = None
            if part is None:
                break
        payload = part.get_payload() if part is not None else ''
        content = m.get("section_payloads", {}).get(inside,
            payload if isinstance(payload, str) else ''.join(p.as_string() for p in payload))
    else:
        content = ''
    if m.get("section_truncate") and inside and inside[0].isdigit():
        content = content[:-1]
    if start is not None:
        s = int(start)
        if not (m.get("ignore_header_partial") and inside_upper.startswith("HEADER.FIELDS")):
            content = content[s:s + int(count)] if count is not None else content[s:]
        name = f'BODY[{inside}]<{s}>'
        if inside == '' and "whole_fetch_origin" in m:
            name = f'BODY[]<{m["whole_fetch_origin"]}>'
    else:
        name = f'BODY[{inside}]'
    return name, content, not peek


def parse_store_action(tok: bytes):
    s = tok.decode('ascii', 'replace').upper()
    silent = s.endswith('.SILENT')
    if silent:
        s = s[:-len('.SILENT')]
    if s == '+FLAGS':
        return 'add', silent
    if s == '-FLAGS':
        return 'remove', silent
    if s == 'FLAGS':
        return 'replace', silent
    return None, silent


# --------------------------------------------------------------------------
# IMAP session
# --------------------------------------------------------------------------


class IMAPSession:
    FLAGS_LINE = '* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)\r\n'

    def __init__(self, sock, state: State, logger: Logger, caps: set):
        self.conn = Conn(sock)
        self.state = state
        self.logger = logger
        self.caps = caps
        self.authenticated = False
        self.mailbox = None
        self.readonly = False
        self.done = False
        self.muted = False
        self.mutation_stop = None

    def send(self, text: str):
        if not self.muted:
            self.conn.write(text.encode('latin-1'))
            if self.state.measure_responses:
                self.logger.log('imap-bytes', str(len(text)))

    def run(self):
        if self.state.imap_greeting_refusal:
            self.logger.log('imap-refusal', 'greeting')
            self.send('* ' + self.state.imap_greeting_refusal + '\r\n')
            return
        self.send(self.state.imap_greeting)
        while not self.done:
            try:
                result = self.read_command()
            except CommandAborted:
                continue
            if result is None:
                return
            tokens, log_line = result
            self.logger.log('imap', log_line)
            self.run_command(tokens)

    def run_command(self, tokens):
        """Runs one command, applying the --reject and --drop-* faults."""
        verb = self.verb_of(tokens)
        if verb == 'APPEND' and len(tokens) >= 4 and isinstance(tokens[-1], bytes):
            self.logger.composition('append', tokens[-1].decode('latin-1'))
        self.state.seen[verb] = self.state.seen.get(verb, 0) + 1
        names = {verb, f'{verb}#{self.state.seen[verb]}'}
        scenario = getattr(self.state, "move_interleaving", {}).get(
            f'{verb}#{self.state.seen[verb]}', {})
        self.apply_interleaving(scenario)
        script = getattr(self.state, 'folder_status_script', {})
        if not isinstance(script, dict):
            raise ValueError('folder_status_script must be a map')
        scripted = script.get(f'{verb}#{self.state.seen[verb]}')
        if scripted is not None:
            delay = scripted.get('delay_ms', 0)
            if not isinstance(delay, int) or not 0 <= delay <= 40000:
                raise ValueError('fixture delay must be at most 40000ms')
            if delay:
                time.sleep(delay / 1000)
            self.send(scripted.get('responses', ''))
            completion = scripted.get('completion', 'OK')
            if completion is not None:
                if completion not in ('OK', 'NO', 'BAD'):
                    raise ValueError('invalid folder status fixture completion')
                self.send(f'{tokens[0].decode("latin-1")} {completion} fixture completed\r\n')
            if scripted.get('close'):
                self.done = True
            return
        if names & self.state.reject and tokens and isinstance(tokens[0], bytes):
            self.send(f'{tokens[0].decode("latin-1")} NO refused by the test server\r\n')
            return
        if verb in self.state.quota_refusals:
            self.send(f'{tokens[0].decode("latin-1")} NO '
                      f'{self.state.quota_refusals[verb]}\r\n')
            return
        self.muted = bool(names & self.state.drop_unanswered)
        for reply in self.state.untagged_replies.get(f'{verb}#{self.state.seen[verb]}', []):
            self.send(reply + '\r\n')
        self.mutation_scenario = scenario
        self.mutation_stop = scenario.get("stop")
        if self.mutation_stop in ("refused", "refused_limit"):
            code = "[MESSAGELIMIT 1] " if self.mutation_stop == "refused_limit" else ""
            self.send(f'{astring_val(tokens[0])} NO {code}refused\r\n')
        else:
            self.dispatch(tokens)
        self.mutation_stop = None
        self.muted = False
        if names & (self.state.drop_after | self.state.drop_unanswered):
            self.done = True  # cut the connection without a LOGOUT

    def apply_interleaving(self, scenario):
        if not scenario.get("expunge") and scenario.get("arrival") is None:
            return
        with self.state.lock:
            box = self.state.data["mailboxes"][self.mailbox]
            messages = box["messages"]
            removed = next((i for i, m in enumerate(messages, start=1)
                            if m["uid"] == scenario.get("expunge")), None)
            box["messages"] = [m for m in messages if m["uid"] != scenario.get("expunge")]
            arrival = scenario.get("arrival")
            if arrival is not None:
                box["messages"].append(arrival)
                box["uidnext"] = arrival["uid"] + 1
            self.state.save()
        if removed is not None:
            self.send(f'* {removed} EXPUNGE\r\n')

    def mutation_targets(self, wanted):
        if self.mutation_stop in ("tagged", "tagged_no_cutoff", "untagged", "drop", "limit_drop"):
            return set(sorted(wanted, reverse=True)[:self.mutation_scenario.get("limit_count", 1)])
        return wanted

    def mutation_completion(self, tag, verb, acted, modified=()):
        conflict_code = f'[MODIFIED {",".join(map(str, modified))}] ' if modified else ''
        if self.mutation_stop == "tagged_no_cutoff":
            self.send(f'{tag} OK [MESSAGELIMIT 1] {verb} limited\r\n')
            return
        if self.mutation_stop in ("tagged", "untagged", "limit_drop"):
            cutoff = f' {min(acted)}' if acted else ''
            code = f'[MESSAGELIMIT {self.mutation_scenario.get("limit_count", 1)}{cutoff}]'
            if self.mutation_stop == "tagged":
                self.send(f'{tag} OK {code} {verb} limited\r\n')
                return
            self.send(f'* NO {code} {verb} limited\r\n')
        if self.mutation_stop in ("drop", "limit_drop"):
            self.done = True
        else:
            code = conflict_code or ('[EXPUNGEISSUED] ' if self.mutation_scenario.get("expunge_issued") else '')
            status = 'NO' if self.mutation_scenario.get("conditional_no") else 'OK'
            self.send(f'{tag} {status} {code}{verb} completed\r\n')

    @staticmethod
    def verb_of(tokens) -> str:
        """The command name in upper case, without a UID prefix."""
        words = [t.decode('latin-1').upper() for t in tokens[1:3] if isinstance(t, bytes)]
        return words[1] if len(words) > 1 and words[0] == 'UID' else (words[0] if words else '')

    # -- reading one full command, including any literals -----------------

    def decode_mailbox_token(self, tok) -> str:
        return mutf7_decode(astring_val(tok))

    def check_literal(self, cur_tokens, n):
        """Runs before requesting a literal's bytes; lets APPEND answer a
        bad destination with a tagged NO instead of "+", so the client never
        sends bytes the server won't read."""
        if len(cur_tokens) >= 2 and isinstance(cur_tokens[1], bytes) and cur_tokens[1].upper() == b'APPEND':
            if len(cur_tokens) < 3:
                return True, None
            mbox = self.decode_mailbox_token(cur_tokens[2])
            with self.state.lock:
                exists = mbox in self.state.data['mailboxes']
            if not exists:
                tag = astring_val(cur_tokens[0])
                return False, f'{tag} NO [TRYCREATE] mailbox does not exist\r\n'
        return True, None

    def finish_log(self, tokens, log_parts, first_line_text):
        verb = tokens[1].upper() if len(tokens) > 1 and isinstance(tokens[1], bytes) else b''
        if verb == b'LOGIN':
            tag = tokens[0].decode('latin-1') if isinstance(tokens[0], bytes) else '?'
            return f'{tag} LOGIN <redacted>'
        if verb == b'APPEND':
            return first_line_text if first_line_text is not None else ''.join(log_parts)
        return ''.join(log_parts)

    def read_command(self):
        tok = Tokenizer()
        log_parts = []
        first_line_text = None
        while True:
            raw = self.conn.readline()
            if raw is None:
                if log_parts:
                    raise ProtocolError('client closed mid-command')
                return None
            m = LIT_RE.search(raw)
            if m:
                n = int(m.group(1))
                text_before = raw[:m.start()]
                tok.feed_text(text_before)
                seg_text = text_before.decode('latin-1') + '{%d}' % n
                if first_line_text is None:
                    first_line_text = seg_text
                log_parts.append(seg_text)
                cur_tokens = list(tok.stack[0])
                ok, reason = self.check_literal(cur_tokens, n)
                if not ok:
                    self.logger.log('imap', self.finish_log(cur_tokens, log_parts, first_line_text))
                    self.send(reason)
                    raise CommandAborted()
                self.send('+ go ahead\r\n')
                literal = self.conn.readexact(n)
                tok.feed_literal(literal)
                log_parts.append(literal.decode('latin-1'))
                continue
            tok.feed_text(raw)
            text = raw[:-2] if raw.endswith(b'\r\n') else raw.rstrip(b'\n')
            seg_text = text.decode('latin-1')
            if first_line_text is None:
                first_line_text = seg_text
            log_parts.append(seg_text)
            break
        tokens = tok.stack[0]
        return tokens, self.finish_log(tokens, log_parts, first_line_text)

    # -- dispatch -----------------------------------------------------------

    def require_selected(self, tag):
        if self.mailbox is None:
            self.send(f'{tag} BAD no mailbox selected\r\n')
            return None
        return self.mailbox

    def dispatch(self, tokens):
        if not tokens or not isinstance(tokens[0], bytes):
            return
        tag = tokens[0].decode('latin-1')
        if len(tokens) < 2 or not isinstance(tokens[1], bytes):
            self.send(f'{tag} BAD missing command\r\n')
            return
        verb = tokens[1].upper()
        args = tokens[2:]
        uid_mode = False
        if verb == b'UID':
            if not args or not isinstance(args[0], bytes):
                self.send(f'{tag} BAD malformed UID command\r\n')
                return
            uid_mode = True
            verb = args[0].upper()
            args = args[1:]

        if not self.authenticated and verb not in (b'CAPABILITY', b'NOOP', b'LOGOUT', b'LOGIN'):
            self.send(f'{tag} NO authentication required\r\n')
            return

        if verb == b'CAPABILITY':
            self.cmd_capability(tag)
        elif verb == b'LOGIN':
            self.cmd_login(tag, args)
        elif verb == b'LOGOUT':
            self.cmd_logout(tag)
        elif verb == b'NOOP':
            self.send(f'{tag} OK NOOP completed\r\n')
        elif verb == b'GETQUOTAROOT':
            if len(args) != 1 or astring_val(args[0]).upper() != 'INBOX':
                self.send(f'{tag} BAD expected INBOX\r\n')
                return
            self.send(self.state.quota_reply)
            self.send(f'{tag} {self.state.quota_status} quota fixture completed\r\n')
        elif verb == b'LIST':
            self.cmd_list(tag, args)
        elif verb == b'STATUS':
            self.cmd_status(tag, args)
        elif verb in (b'SELECT', b'EXAMINE'):
            self.cmd_select(tag, args, readonly=(verb == b'EXAMINE'))
        elif uid_mode and verb == b'SEARCH':
            self.cmd_search(tag, args)
        elif uid_mode and verb == b'FETCH':
            self.cmd_fetch(tag, args)
        elif uid_mode and verb == b'STORE':
            self.cmd_store(tag, args)
        elif uid_mode and verb == b'COPY':
            self.cmd_copy(tag, args)
        elif uid_mode and verb == b'MOVE':
            self.cmd_move(tag, args)
        elif uid_mode and verb == b'EXPUNGE':
            self.cmd_uid_expunge(tag, args)
        elif verb == b'EXPUNGE' and not uid_mode:
            self.cmd_expunge(tag)
        elif verb == b'APPEND':
            self.cmd_append(tag, args)
        elif verb == b'CREATE':
            self.cmd_create(tag, args)
        elif verb == b'RENAME':
            self.cmd_rename(tag, args)
        elif verb == b'LSUB':
            self.cmd_lsub(tag)
        elif verb == b'SUBSCRIBE':
            self.cmd_subscribe(tag, args)
        elif verb == b'UNSUBSCRIBE':
            self.cmd_unsubscribe(tag, args)
        else:
            self.send(f'{tag} BAD unknown command\r\n')

    # -- commands -----------------------------------------------------------

    def cmd_capability(self, tag):
        if self.authenticated:
            extra = ' '.join(sorted(self.caps))
            self.send(f'* CAPABILITY IMAP4rev1{(" " + extra) if extra else ""}\r\n')
        else:
            self.send('* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n')
        self.send(f'{tag} OK CAPABILITY completed\r\n')

    def cmd_login(self, tag, args):
        if self.state.imap_auth_bye:
            self.send('* ' + self.state.imap_auth_bye + '\r\n')
            if not self.state.imap_auth_refusal:
                self.done = True
                return
        if self.state.imap_auth_refusal:
            self.send(f'{tag} {self.state.imap_auth_refusal}\r\n')
            return
        if len(args) < 2:
            self.send(f'{tag} BAD malformed LOGIN\r\n')
            return
        user, pw = astring_val(args[0]), astring_val(args[1])
        with self.state.lock:
            ok = user == self.state.data['user'] and pw == self.state.data['password']
        if ok:
            self.authenticated = True
            echo = f' as {user} with {pw}' if self.state.echo_login else ''
            self.send(f'{tag} OK LOGIN completed{echo}\r\n')
        else:
            self.send(f'{tag} NO [AUTHENTICATIONFAILED] invalid credentials\r\n')

    def cmd_logout(self, tag):
        if self.state.cut_goodbye:
            self.send('* BYE by')
            self.done = True
            return
        self.send('* BYE fake logging out\r\n')
        self.send(f'{tag} OK LOGOUT completed\r\n')
        self.done = True

    def cmd_list(self, tag, args):
        with self.state.lock:
            names = list(self.state.data['mailboxes'].keys())
            specials = {n: list(self.state.data['mailboxes'][n]['special']) for n in names}
        status_items = None
        if len(args) == 4 and args[2] == b'RETURN' and isinstance(args[3], list) \
                and len(args[3]) == 2 and args[3][0] == b'STATUS':
            status_items = args[3][1]
            if 'LIST-STATUS' not in self.caps:
                self.send(f'{tag} BAD LIST-STATUS not supported\r\n')
                return
            if b'HIGHESTMODSEQ' in status_items and 'CONDSTORE' not in self.caps:
                self.send(f'{tag} BAD CONDSTORE not supported\r\n')
                return
        requested = status_items is None and any(astring_val(arg).upper() == 'RETURN' for arg in args)
        if requested and self.state.special_return_fails:
            self.send(f'{tag} NO [UNAVAILABLE] special-use lookup failed\r\n')
            return
        roles_available = bool({'SPECIAL-USE', 'X-GM-EXT-1'} & set(self.caps))
        for name in names:
            delim = self.state.list_delimiters.get(name, self.state.delim)
            has_children = delim and any(other.startswith(name + delim) for other in names)
            nil = '*' in self.state.nil_delim or name in self.state.nil_delim
            shown = 'NIL' if nil else f'"{delim}"'
            selectable = True
            for row in self.state.list_rows.get(name, [specials[name]]):
                attrs = ['\\HasChildren' if has_children else '\\HasNoChildren']
                attrs.extend(list_attributes(row, self.state, roles_available, requested))
                self.send(f'* LIST ({" ".join(attrs)}) {shown} {imap_quote(mutf7_encode(name))}\r\n')
                selectable = selectable and not {'\\NOSELECT', '\\NONEXISTENT'}.intersection(
                    attr.upper() for attr in attrs)
            if status_items is not None and selectable:
                self.send_status(name, status_items)
        self.send(f'{tag} OK LIST completed\r\n')

    def send_status(self, name, items):
        expected = [b'MESSAGES', b'UNSEEN', b'UIDNEXT', b'UIDVALIDITY']
        if items not in (expected, expected + [b'HIGHESTMODSEQ']):
            raise ValueError('folder status must use the fixed item order')
        with self.state.lock:
            box = self.state.data['mailboxes'][name]
            values = {'MESSAGES': len(box['messages']),
                      'UNSEEN': sum('\\Seen' not in m['flags'] for m in box['messages']),
                      'UIDNEXT': box['uidnext'], 'UIDVALIDITY': box['uidvalidity'],
                      'HIGHESTMODSEQ': self.state.folder_modseq.get(name, '1')}
            fields = ' '.join(f'{item.decode()} {values[item.decode()]}' for item in items)
        self.send(f'* STATUS {imap_quote(mutf7_encode(name))} ({fields})\r\n')

    def cmd_status(self, tag, args):
        if len(args) != 2 or not isinstance(args[1], list):
            self.send(f'{tag} BAD malformed STATUS\r\n')
            return
        name = self.decode_mailbox_token(args[0])
        if not self.state.exists(name):
            self.send(f'{tag} NO unknown mailbox\r\n')
            return
        if b'HIGHESTMODSEQ' in args[1] and 'CONDSTORE' not in self.caps:
            self.send(f'{tag} BAD CONDSTORE not supported\r\n')
            return
        self.send_status(name, args[1])
        self.send(f'{tag} OK STATUS completed\r\n')

    def cmd_select(self, tag, args, readonly):
        if not args:
            self.send(f'{tag} BAD missing mailbox\r\n')
            return
        name = self.decode_mailbox_token(args[0])
        with self.state.lock:
            if self.state.case_insensitive_select and name not in self.state.data['mailboxes']:
                matches = [key for key in self.state.data['mailboxes'] if key.casefold() == name.casefold()]
                if len(matches) == 1:
                    name = matches[0]
            mb = self.state.data['mailboxes'].get(name)
            if mb is None:
                self.mailbox = None
                self.send(f'{tag} NO [NONEXISTENT] no such mailbox\r\n')
                return
            if not readonly and name in self.state.select_uidvalidity:
                mb['uidvalidity'] = self.state.select_uidvalidity[name]
                self.state.save()
            if readonly:
                self.state.examine_count += 1
                for change in self.state.examine_changes:
                    if change['at'] == self.state.examine_count:
                        if 'uidvalidity' in change:
                            mb['uidvalidity'] = change['uidvalidity']
                        removed = change.get('remove_uids', [])
                        replacements = {m['uid']: m for m in change.get('replace_messages', [])}
                        mb['messages'] = [replacements.get(m['uid'], m) for m in mb['messages']
                                          if m['uid'] not in removed]
                        self.state.save()
            count, uidvalidity, uidnext = len(mb['messages']), mb['uidvalidity'], mb['uidnext']
            modseq = self.state.folder_modseq.get(name, '1')
        self.mailbox, self.readonly = name, readonly
        self.send(self.FLAGS_LINE)
        self.send(f'* {count} EXISTS\r\n')
        self.send('* 0 RECENT\r\n')
        ok = '* ok [uidvalidity' if self.state.lowercase_codes else '* OK [UIDVALIDITY'
        self.send(f'{ok} {uidvalidity}] UIDs valid\r\n')
        uidnext = self.state.uidnext_response.get(name, uidnext)
        if isinstance(uidnext, dict):
            self.send(uidnext['line'] + '\r\n')
        elif uidnext is not None:
            self.send(f'* OK [UIDNEXT {uidnext}] Predicted next UID\r\n')
        if self.state.permanent_flags is not None:
            self.send(f'* OK [PERMANENTFLAGS ({" ".join(self.state.permanent_flags)})] Permanent flags\r\n')
        if len(args) > 1 and args[1] == [b'CONDSTORE']:
            if 'CONDSTORE' not in self.caps:
                self.send(f'{tag} BAD CONDSTORE unavailable\r\n')
                return
            code = 'NOMODSEQ' if modseq == '0' else f'HIGHESTMODSEQ {modseq}'
            self.send(f'* OK [{code}] mailbox checkpoint\r\n')
        mode, verb_name = ('READ-ONLY', 'EXAMINE') if readonly else ('READ-WRITE', 'SELECT')
        self.send(f'{tag} OK [{mode}] {verb_name} completed\r\n')

    def cmd_search(self, tag, args):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        candidate = len(args) >= 2 and args[0] == b'OR' and args[1] == b'TO'
        needle = astring_val(args[2]).lower() if candidate and len(args) > 2 else ''
        fault = self.state.candidate_search_faults.get(needle)
        if fault:
            if fault == 'drop':
                self.done = True
            else:
                self.send(f'{tag} {fault} candidate search test refusal\r\n')
            return
        i = 0
        if len(args) >= 2 and isinstance(args[0], bytes) and args[0].upper() == b'CHARSET':
            i = 2
        with self.state.lock:
            messages = self.state.data['mailboxes'][mbox]['messages']
            uids_sorted = sorted(m['uid'] for m in messages)
            preds = []
            j = i
            try:
                while j < len(args):
                    p, j = parse_search_key(args, j, uids_sorted, self.caps)
                    preds.append(p)
            except UnknownSearchKey as unknown:
                self.send(f'{tag} BAD unknown search key {unknown}\r\n')
                return
            matched = sorted(m['uid'] for m in messages if all(p(m) for p in preds))
        mode = self.state.search_responses.get(mbox, self.state.search_response)
        if mode == 'duplicate-uids':
            matched = [uid for uid in matched for _ in range(2)]
        response = '* SEARCH' + (' ' + ' '.join(str(u) for u in matched) if matched else '') + '\r\n'
        if mode == 'malformed':
            self.send('* SEARCH invalid\r\n')
        elif mode != 'missing':
            self.send(response)
            if mode == 'duplicate-uids' and not self.muted:
                self.logger.log('imap-search-response', response)
            if mode == 'duplicate':
                self.send(response)
        self.mutation_completion(tag, 'SEARCH', matched)

    def build_fetch_response(self, seq, m, items):
        parts = []
        have_uid = False
        seen_added = False
        for kind, spec in items:
            if kind == 'ATOM':
                word = spec.decode('ascii', 'replace').upper() if isinstance(spec, bytes) else ''
                if word == 'UID':
                    parts.append(f'UID {m["uid"]}')
                    have_uid = True
                elif word == 'FLAGS' and m['uid'] in self.state.fetch_bad_flags:
                    parts.append('FLAGS NIL')
                elif word == 'FLAGS' and m['uid'] not in self.state.fetch_no_flags:
                    flags = 'FLAGS (' + ' '.join(m['flags']) + ')'
                    if m.get("flags_before_uid"):
                        parts.insert(0, flags)
                    else:
                        parts.append(flags)
                elif word == 'INTERNALDATE':
                    parts.append(f'INTERNALDATE "{m["internaldate"]}"')
                elif word == 'RFC822.SIZE':
                    # A fixture may claim a larger size, as for a message
                    # too big to fetch whole.
                    parts.append(f'RFC822.SIZE {m.get("reported_size", len(m["raw"]))}')
                elif word == 'BODYSTRUCTURE' and self.state.bodystructure == 'corrupt':
                    parts.append('BODYSTRUCTURE ("TEXT")')
                elif word == 'BODYSTRUCTURE' and self.state.bodystructure == 'real':
                    structure = m.get('bodystructure') or body_structure(email.message_from_string(m['raw']))
                    parts.append('BODYSTRUCTURE ' + structure)
            else:
                if m.get("omit_fetch_data"):
                    continue
                name, content, sets_seen = render_section(spec, m)
                header_value = m.get("header_fetch_value")
                if name.startswith("BODY[HEADER.FIELDS") and header_value in (
                        "empty-literal", "empty-quoted", "nil"):
                    value = {"empty-literal": "{0}\r\n", "empty-quoted": '""', "nil": "NIL"}[header_value]
                    parts.append(f"{name} {value}")
                    continue
                if m.get("measure_sections") and not name.startswith("BODY[HEADER"):
                    self.logger.log("imap-section-bytes", f"{name} {len(content)}")
                if sets_seen and not self.readonly and '\\Seen' not in m['flags']:
                    m['flags'].append('\\Seen')
                    seen_added = True
                parts.append(f'{name} {{{len(content)}}}\r\n{content}')
        if not have_uid:
            parts.insert(0, f'UID {m["uid"]}')
        return f'* {seq} FETCH (' + ' '.join(parts) + ')\r\n', seen_added

    def cmd_fetch(self, tag, args):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        if len(args) < 2:
            self.send(f'{tag} BAD malformed FETCH\r\n')
            return
        spec = astring_val(args[0])
        items_raw = args[1] if isinstance(args[1], list) else [args[1]]
        items = normalize_fetch_items(items_raw)
        out_lines = []
        cut_literal = False
        with self.state.lock:
            messages = self.state.data['mailboxes'][mbox]['messages']
            messages.sort(key=lambda m: m['uid'])
            wanted = set(parse_uid_set(spec, [m['uid'] for m in messages]))
            mutated = False
            for seq, m in enumerate(messages, start=1):
                if m['uid'] not in wanted:
                    continue
                if self.state.flags_first:
                    out_lines.append(f'* {seq} FETCH (UID {m["uid"]} FLAGS ({" ".join(m["flags"])}))\r\n')
                line, seen_added = self.build_fetch_response(seq, m, items)
                literal = re.search(r"BODY\[[0-9.]+\]<0> \{[0-9]+\}\r\n", line)
                if m.get("cut_section_literal") and literal:
                    line = line[:literal.end() + 1]
                    cut_literal = True
                mutated = mutated or seen_added
                out_lines.append(line)
                if self.state.noisy_store:
                    out_lines += [line, f'* {seq} FETCH (UID {m["uid"]} MODSEQ (7))\r\n', f'* {seq} FETCH (FLAGS ())\r\n']
            if mutated:
                self.state.save()
        for line in out_lines:
            self.send(line)
        if cut_literal:
            self.done = True
            return
        self.send(f'{tag} OK FETCH completed\r\n')
        if self.state.remove_after_fetch:
            with self.state.lock:
                mb = self.state.data['mailboxes'][mbox]
                mb['messages'] = [m for m in mb['messages']
                                  if m['uid'] not in self.state.remove_after_fetch]
                self.state.save()

    def cmd_store(self, tag, args):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        if self.readonly:
            self.send(f'{tag} NO mailbox is read-only\r\n')
            return
        checkpoint = None
        if len(args) == 4 and isinstance(args[1], list):
            if ('CONDSTORE' not in self.caps or len(args[1]) != 2
                    or args[1][0] != b'UNCHANGEDSINCE' or not args[1][1].isdigit()):
                self.send(f'{tag} BAD malformed conditional STORE\r\n')
                return
            checkpoint = int(args[1][1])
            args = [args[0], *args[2:]]
        if len(args) < 3 or not isinstance(args[1], bytes):
            self.send(f'{tag} BAD malformed STORE\r\n')
            return
        spec = astring_val(args[0])
        action, silent = parse_store_action(args[1])
        if action is None:
            self.send(f'{tag} BAD malformed STORE\r\n')
            return
        flags_list = args[2] if isinstance(args[2], list) else [args[2]]
        flag_names = [f.decode('ascii', 'replace') for f in flags_list if isinstance(f, bytes)]
        permanent = {f.lower() for f in self.state.permanent_flags or []}
        if self.state.permanent_flags is not None and '\\*' not in permanent and not self.state.session_flags:
            flag_names = [f for f in flag_names if f.lower() in permanent]
        self.apply_interleaving({"expunge": self.mutation_scenario.get("expunge_before_store")})
        out_lines, modified = [], []
        with self.state.lock:
            mailbox = self.state.data['mailboxes'][mbox]
            messages = mailbox['messages']
            messages.sort(key=lambda m: m['uid'])
            wanted = set(parse_uid_set(spec, [m['uid'] for m in messages]))
            wanted = self.mutation_targets(wanted)
            for seq, m in enumerate(messages, start=1):
                if m['uid'] not in wanted:
                    continue
                if checkpoint is not None and m.get('modseq', 1) > checkpoint:
                    modified.append(m['uid'])
                    continue
                if action == 'add':
                    for fl in flag_names:
                        if fl not in m['flags']:
                            m['flags'].append(fl)
                elif action == 'remove':
                    m['flags'] = [f for f in m['flags'] if f not in flag_names]
                else:
                    m['flags'] = list(flag_names)
                flags = ' '.join(m['flags'])
                if checkpoint is not None:
                    next_modseq = int(self.state.folder_modseq.get(mbox, '1')) + 1
                    self.state.folder_modseq[mbox] = str(next_modseq)
                    m['modseq'] = next_modseq
                    out_lines.append(f'* {seq} FETCH (UID {m["uid"]} FLAGS ({flags}) '
                                     f'MODSEQ ({next_modseq}))\r\n')
                elif self.state.noisy_store:
                    update = f'* {seq} FETCH (UID {m["uid"]} FLAGS ({flags}))\r\n'
                    out_lines += [f'* {seq} FETCH (FLAGS ({flags}))\r\n', update, update]
                elif not silent:
                    out_lines.append(f'* {seq} FETCH (UID {m["uid"]} FLAGS ({flags}))\r\n')
            self.state.save()
        if not self.mutation_scenario.get("omit_store_fetch"):
            for line in out_lines:
                self.send(line)
        self.apply_interleaving({"expunge": self.mutation_scenario.get("expunge_after_store")})
        self.mutation_completion(tag, 'STORE', wanted, modified)

    def cmd_copy(self, tag, args):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        if len(args) < 2:
            self.send(f'{tag} BAD malformed COPY\r\n')
            return
        if self.mutation_stop in ("tagged", "untagged"):
            code = '[MESSAGELIMIT 1]'
            if self.mutation_stop == "tagged":
                self.send(f'{tag} NO {code} COPY refused\r\n')
            else:
                self.send(f'* NO {code} COPY refused\r\n{tag} NO COPY refused\r\n')
            return
        spec = astring_val(args[0])
        dest = self.decode_mailbox_token(args[1])
        with self.state.lock:
            mailboxes = self.state.data['mailboxes']
            if dest not in mailboxes:
                self.send(f'{tag} NO [TRYCREATE] destination does not exist\r\n')
                return
            src_msgs = mailboxes[mbox]['messages']
            src_msgs.sort(key=lambda m: m['uid'])
            wanted = set(parse_uid_set(spec, [m['uid'] for m in src_msgs]))
            dst = mailboxes[dest]
            src_uids, dst_uids = [], []
            for m in src_msgs:
                if m['uid'] not in wanted:
                    continue
                new_uid = dst['uidnext']
                dst['uidnext'] += 1
                dst['messages'].append({'uid': new_uid, 'flags': list(m['flags']),
                                         'internaldate': m['internaldate'], 'raw': m['raw']})
                src_uids.append(m['uid'])
                dst_uids.append(new_uid)
            dst_validity = dst['uidvalidity']
            self.state.save()
        copyuid_override = getattr(self.state, "copyuid_override", None)
        if self.mutation_stop in ("drop", "limit_drop"):
            self.mutation_completion(tag, 'COPY', src_uids)
        elif copyuid_override is not None:
            code = f'[COPYUID {copyuid_override}] ' if copyuid_override else ''
            self.send(f'{tag} OK {code}COPY completed\r\n')
        elif 'UIDPLUS' in self.caps and src_uids:
            srcset, dstset = ','.join(map(str, src_uids)), ','.join(map(str, dst_uids))
            self.send(f'{tag} OK [COPYUID {dst_validity} {srcset} {dstset}] COPY completed\r\n')
        else:
            self.send(f'{tag} OK COPY completed\r\n')

    def cmd_move(self, tag, args):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        if 'MOVE' not in self.caps:
            self.send(f'{tag} BAD MOVE not supported\r\n')
            return
        if len(args) < 2:
            self.send(f'{tag} BAD malformed MOVE\r\n')
            return
        spec = astring_val(args[0])
        dest = self.decode_mailbox_token(args[1])
        with self.state.lock:
            mailboxes = self.state.data['mailboxes']
            if dest not in mailboxes:
                self.send(f'{tag} NO [TRYCREATE] destination does not exist\r\n')
                return
            src_msgs = mailboxes[mbox]['messages']
            src_msgs.sort(key=lambda m: m['uid'])
            wanted = set(parse_uid_set(spec, [m['uid'] for m in src_msgs]))
            wanted = self.mutation_targets(wanted)
            dst = mailboxes[dest]
            src_uids, dst_uids, remaining, expunge_seqs = [], [], [], []
            for seq, m in enumerate(src_msgs, start=1):
                if m['uid'] in wanted and m['uid'] not in self.state.move_skip and (
                    self.state.move_limit is None or len(src_uids) < self.state.move_limit
                ):
                    new_uid = dst['uidnext']
                    dst['uidnext'] += 1
                    dst['messages'].append({'uid': new_uid, 'flags': list(m['flags']),
                                             'internaldate': m['internaldate'], 'raw': m['raw']})
                    src_uids.append(m['uid'])
                    dst_uids.append(new_uid)
                    expunge_seqs.append(seq)
                else:
                    remaining.append(m)
            mailboxes[mbox]['messages'] = remaining
            dst_validity = dst['uidvalidity']
            self.state.save()
        if src_uids:
            if 'UIDPLUS' in self.caps:
                srcset, dstset = ','.join(map(str, src_uids)), ','.join(map(str, dst_uids))
                copyuid = self.state.move_copyuid
                if copyuid is None:
                    copyuid = f'{dst_validity} {srcset} {dstset}'
                for code in [copyuid] if isinstance(copyuid, str) else copyuid:
                    if code:
                        self.send(f'* OK [COPYUID {code}] MOVE completed\r\n')
            for seq in sorted(expunge_seqs, reverse=True):
                self.send(f'* {seq} EXPUNGE\r\n')
        if self.mutation_stop is not None:
            self.mutation_completion(tag, 'MOVE', src_uids)
        elif self.state.move_message_limit and src_uids and len(src_uids) < len(wanted):
            self.send(f'{tag} OK [MESSAGELIMIT {self.state.move_message_limit} '
                      f'{min(src_uids)}] MOVE partly completed\r\n')
        elif (self.state.move_limit is not None or self.state.move_skip) and len(src_uids) < len(wanted):
            self.send(f'{tag} NO MOVE stopped\r\n')
        else:
            copyuid = self.state.move_tagged_copyuid
            code = f'[COPYUID {copyuid}] ' if copyuid else ''
            self.send(f'{tag} OK {code}MOVE completed\r\n')

    def _expunge(self, tag, mbox, spec):
        with self.state.lock:
            messages = self.state.data['mailboxes'][mbox]['messages']
            messages.sort(key=lambda m: m['uid'])
            uids_sorted = [m['uid'] for m in messages]
            wanted = set(parse_uid_set(spec, uids_sorted)) if spec is not None else set(uids_sorted)
            acted = self.mutation_targets({m['uid'] for m in messages
                                           if m['uid'] in wanted and '\\Deleted' in m['flags']})
            remaining, expunge_seqs = [], []
            for seq, m in enumerate(messages, start=1):
                if m['uid'] in acted:
                    expunge_seqs.append(seq)
                else:
                    remaining.append(m)
            self.state.data['mailboxes'][mbox]['messages'] = remaining
            self.state.save()
        for seq in sorted(expunge_seqs, reverse=True):
            self.send(f'* {seq} EXPUNGE\r\n')
        self.mutation_completion(tag, 'EXPUNGE', acted)

    def cmd_uid_expunge(self, tag, args):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        if 'UIDPLUS' not in self.caps:
            self.send(f'{tag} BAD UIDPLUS not supported\r\n')
            return
        if not args:
            self.send(f'{tag} BAD malformed EXPUNGE\r\n')
            return
        self._expunge(tag, mbox, astring_val(args[0]))

    def cmd_expunge(self, tag):
        mbox = self.require_selected(tag)
        if mbox is None:
            return
        self._expunge(tag, mbox, None)

    def cmd_create(self, tag, args):
        if not args:
            self.send(f'{tag} BAD missing mailbox\r\n')
            return
        name = self.decode_mailbox_token(args[0])
        with self.state.lock:
            if self.state.exists(name):
                self.send(f'{tag} NO [ALREADYEXISTS] mailbox already exists\r\n')
                return
            if not name or name.endswith(self.state.delim):
                self.send(f'{tag} NO invalid mailbox name\r\n')
                return
            # RFC 3501 6.3.3: a server may create the missing superior folders.
            for folder in self.state.superiors(name) + [name]:
                if not self.state.exists(folder):
                    self.state.add_mailbox(folder)
            self.state.save()
        self.send(f'{tag} OK CREATE completed\r\n')

    def cmd_rename(self, tag, args):
        if len(args) < 2:
            self.send(f'{tag} BAD malformed RENAME\r\n')
            return
        old, new = self.decode_mailbox_token(args[0]), self.decode_mailbox_token(args[1])
        delim = self.state.delim
        with self.state.lock:
            mailboxes = self.state.data['mailboxes']
            if old.upper() == 'INBOX':
                self.send(f'{tag} NO renaming INBOX is not supported by this server\r\n')
                return
            if not self.state.exists(old):
                self.send(f'{tag} NO [NONEXISTENT] no such mailbox\r\n')
                return
            moved = {n: new + n[len(old):] for n in mailboxes if n == old or n.startswith(old + delim)}
            refusal = None
            if not new or new.endswith(delim) or new.startswith(old + delim):
                refusal = 'invalid mailbox name'
            elif any(self.state.exists(target) for target in moved.values()):
                refusal = '[ALREADYEXISTS] mailbox already exists'
            if refusal:
                self.send(f'{tag} NO {refusal}\r\n')
                return
            # RFC 3501 6.3.5: children follow, and missing superiors of the
            # new name may be created.
            self.state.data['mailboxes'] = {moved.get(n, n): mb for n, mb in mailboxes.items()}
            for folder in self.state.superiors(new):
                if not self.state.exists(folder):
                    self.state.add_mailbox(folder)
            self.state.save()
        self.send(f'{tag} OK RENAME completed\r\n')

    def cmd_lsub(self, tag):
        with self.state.lock:
            for name in self.state.data['subscribed']:
                self.send(f'* LSUB () "{self.state.delim}" {imap_quote(mutf7_encode(name))}\r\n')
        self.send(f'{tag} OK LSUB completed\r\n')

    def cmd_subscribe(self, tag, args):
        if not args:
            self.send(f'{tag} BAD missing mailbox\r\n')
            return
        name = self.decode_mailbox_token(args[0])
        with self.state.lock:
            if not self.state.exists(name):
                self.send(f'{tag} NO [NONEXISTENT] no such mailbox\r\n')
                return
            if name not in self.state.data['subscribed']:
                self.state.data['subscribed'].append(name)
            self.state.save()
        self.send(f'{tag} OK SUBSCRIBE completed\r\n')

    def cmd_unsubscribe(self, tag, args):
        if not args:
            self.send(f'{tag} BAD missing mailbox\r\n')
            return
        name = self.decode_mailbox_token(args[0])
        with self.state.lock:
            # RFC 3501 6.3.7: the name need not exist, it only has to be dropped
            if name in self.state.data['subscribed']:
                self.state.data['subscribed'].remove(name)
            self.state.save()
        self.send(f'{tag} OK UNSUBSCRIBE completed\r\n')

    def cmd_append(self, tag, args):
        if not args:
            self.send(f'{tag} BAD malformed APPEND\r\n')
            return
        dest = self.decode_mailbox_token(args[0])
        idx = 1
        flags = []
        if idx < len(args) and isinstance(args[idx], list):
            flags = [f.decode('ascii', 'replace') for f in args[idx] if isinstance(f, bytes)]
            idx += 1
        date_str = None
        if idx < len(args) - 1 and isinstance(args[idx], bytes):
            date_str = astring_val(args[idx])
            idx += 1
        if idx >= len(args) or not isinstance(args[idx], bytes):
            self.send(f'{tag} BAD malformed APPEND\r\n')
            return
        content = astring_val(args[idx])
        with self.state.lock:
            mb = self.state.data['mailboxes'].get(dest)
            if mb is None:
                self.send(f'{tag} NO [TRYCREATE] mailbox does not exist\r\n')
                return
            new_uid = mb['uidnext']
            mb['uidnext'] += 1
            internaldate = date_str or datetime.now(timezone.utc).strftime('%d-%b-%Y %H:%M:%S +0000')
            mb['messages'].append({'uid': new_uid, 'flags': flags, 'internaldate': internaldate, 'raw': content})
            validity = mb['uidvalidity']
            self.state.save()
        if 'UIDPLUS' in self.caps:
            self.send(f'{tag} OK [APPENDUID {validity} {new_uid}] APPEND completed\r\n')
        else:
            self.send(f'{tag} OK APPEND completed\r\n')


# --------------------------------------------------------------------------
# SMTP session
# --------------------------------------------------------------------------


class SMTPSession:
    def __init__(self, sock, state: State, logger: Logger, ssl_ctx, starttls_offered: bool, implicit=False):
        self.conn = Conn(sock)
        self.state = state
        self.logger = logger
        self.ssl_ctx = ssl_ctx
        self.starttls_offered = starttls_offered
        self.tls_active = implicit
        self.authenticated = False
        self.mail_from = None
        self.rcpt_to = []
        self.auth_login_stage = 0  # 0 none, 1 awaiting username, 2 awaiting password
        self._pending_user = None

    def send(self, text: str):
        self.conn.write(text.encode('latin-1'))

    def _decode_line(self, raw: bytes) -> str:
        if raw.endswith(b'\r\n'):
            raw = raw[:-2]
        elif raw.endswith(b'\n'):
            raw = raw[:-1]
        return raw.decode('latin-1')

    def _b64decode_safe(self, text: str) -> str:
        try:
            return base64.b64decode(text.strip()).decode('utf-8', 'replace')
        except Exception:
            return ''

    def _echo(self) -> str:
        if not self.state.echo_login:
            return ''
        return ' as ' + self.state.data['user'] + ' with ' + self.state.data['password']

    def _check_creds(self, user: str, pw: str) -> bool:
        with self.state.lock:
            return user == self.state.data['user'] and pw == self.state.data['password']

    def run(self):
        if self.state.smtp_greeting_refusal:
            self.logger.log('smtp-refusal', 'greeting')
            self.send(self.state.smtp_greeting_refusal + '\r\n')
            return
        self.send('220 ' + self.state.smtp_greeting + '\r\n')
        while True:
            raw = self.conn.readline()
            if raw is None:
                return
            text = self._decode_line(raw)
            if self.auth_login_stage in (1, 2) or text.upper().startswith('AUTH '):
                self.logger.log('smtp', 'AUTH <redacted>')
            else:
                self.logger.log('smtp', text)
            if not self.handle_line(text):
                return
            if getattr(self, 'closing', False):
                self.conn.sock.shutdown(socket.SHUT_RDWR)
                self.conn.sock.close()
                return

    def refuse_auth(self, stage):
        if self.state.smtp_auth_refusal and self.state.smtp_auth_refusal_stage == stage:
            self.send(self.state.smtp_auth_refusal + '\r\n')
            self.auth_login_stage = 0
            if self.state.smtp_auth_refusal.startswith('421'):
                self.closing = True
            return True
        return False

    def handle_line(self, text: str) -> bool:
        if self.auth_login_stage == 1:
            if self.refuse_auth('user'):
                return True
            self._pending_user = self._b64decode_safe(text)
            self.send('334 ' + base64.b64encode(b'Password:').decode('ascii') + '\r\n')
            self.auth_login_stage = 2
            return True
        if self.auth_login_stage == 2:
            if self.refuse_auth('password'):
                return True
            pw = self._b64decode_safe(text)
            self.auth_login_stage = 0
            if self._check_creds(self._pending_user or '', pw):
                self.authenticated = True
                self.send('235 2.7.0 Authentication successful' + self._echo() + '\r\n')
            else:
                self.send('535 5.7.8 Authentication failed\r\n')
            return True

        verb, _, rest = text.partition(' ')
        verb_up = verb.upper()
        if verb_up in ('EHLO', 'HELO'):
            self.cmd_ehlo()
        elif verb_up == 'STARTTLS':
            self.cmd_starttls()
        elif verb_up == 'AUTH':
            self.cmd_auth(rest)
        elif verb_up == 'MAIL':
            self.cmd_mail(text)
        elif verb_up == 'RCPT':
            self.cmd_rcpt(text)
        elif verb_up == 'DATA':
            self.cmd_data()
        elif verb_up == 'RSET':
            self.mail_from, self.rcpt_to = None, []
            self.send('250 2.0.0 OK\r\n')
        elif verb_up == 'NOOP':
            self.send('250 2.0.0 OK\r\n')
        elif verb_up == 'QUIT':
            self.send('221 2.0' if self.state.cut_goodbye else '221 2.0.0 Bye\r\n')
            return False
        else:
            self.send('500 5.5.1 unrecognized command\r\n')
        return True

    def cmd_ehlo(self):
        lines = ['fake greets you']
        if self.starttls_offered and not self.tls_active:
            lines.append('STARTTLS')
        if self.tls_active:
            lines.append('AUTH ' + self.state.smtp_auth)
        elif self.state.smtp_auth_before_tls:
            lines.append('AUTH ' + self.state.smtp_auth_before_tls)
        for line in lines[:-1]:
            self.send(f'250-{line}\r\n')
        self.send(f'250 {lines[-1]}\r\n')

    def cmd_starttls(self):
        if not self.starttls_offered or self.tls_active:
            self.send('454 4.7.0 TLS not available\r\n')
            return
        self.send('220 go ahead\r\n')
        try:
            wrapped = self.ssl_ctx.wrap_socket(self.conn.sock, server_side=True)
        except (ssl.SSLError, OSError):
            raise ConnectionClosed()
        self.conn = Conn(wrapped)
        self.tls_active = True

    def cmd_auth(self, rest: str):
        if not self.tls_active:
            self.send('530 5.7.0 STARTTLS required\r\n')
            return
        if self.refuse_auth('command'):
            return
        parts = rest.strip().split(' ', 1)
        mech = parts[0].upper() if parts and parts[0] else ''
        if mech == 'PLAIN':
            if len(parts) < 2:
                self.send('535 5.7.8 Authentication failed\r\n')
                return
            try:
                raw = base64.b64decode(parts[1])
                _, user, pw = raw.split(b'\0', 2)
            except Exception:
                self.send('535 5.7.8 Authentication failed\r\n')
                return
            if self._check_creds(user.decode('utf-8', 'replace'), pw.decode('utf-8', 'replace')):
                self.authenticated = True
                self.send('235 2.7.0 Authentication successful' + self._echo() + '\r\n')
            else:
                self.send('535 5.7.8 Authentication failed\r\n')
        elif mech == 'LOGIN':
            self.send('334 ' + base64.b64encode(b'Username:').decode('ascii') + '\r\n')
            self.auth_login_stage = 1
        else:
            self.send('504 5.5.4 unrecognized authentication mechanism\r\n')

    def cmd_mail(self, text: str):
        if not self.authenticated:
            self.send('530 5.7.0 Authentication required\r\n')
            return
        m = re.match(r'(?i)^MAIL\s+FROM:\s*<([^>]*)>', text)
        if not m:
            self.send('501 5.5.4 malformed MAIL command\r\n')
            return
        self.mail_from, self.rcpt_to = m.group(1), []
        self.send('250 2.1.0 OK\r\n')

    def cmd_rcpt(self, text: str):
        if not self.authenticated:
            self.send('530 5.7.0 Authentication required\r\n')
            return
        if self.mail_from is None:
            self.send('503 5.5.1 MAIL first\r\n')
            return
        m = re.match(r'(?i)^RCPT\s+TO:\s*<([^>]*)>', text)
        if not m:
            self.send('501 5.5.4 malformed RCPT command\r\n')
            return
        addr = m.group(1)
        if addr.lower() == 'reject@example.com':
            self.send('550 5.1.1 mailbox unavailable\r\n')
            return
        if addr.lower() == 'closing@example.com':
            # a closing rejection: the server hangs up right after replying
            self.send('421 4.3.2 service shutting down\r\n')
            self.closing = True
            return
        self.rcpt_to.append(addr)
        self.send('250 2.1.5 OK\r\n')

    def cmd_data(self):
        if not self.authenticated:
            self.send('530 5.7.0 Authentication required\r\n')
            return
        if self.mail_from is None or not self.rcpt_to:
            self.send('503 5.5.1 need MAIL and RCPT first\r\n')
            return
        if 'before-data-close@example.com' in self.rcpt_to:
            raise ConnectionClosed()
        self.send('354 Start mail input; end with <CRLF>.<CRLF>\r\n')
        lines = []
        while True:
            raw = self.conn.readline()
            if raw is None:
                raise ConnectionClosed()
            text = self._decode_line(raw)
            if text == '.':
                break
            if text.startswith('.'):
                text = text[1:]
            lines.append(text)
        data = ('\r\n'.join(lines) + '\r\n') if lines else ''
        self.logger.log('smtp', f'<message {len(data)} bytes>')
        self.logger.composition('smtp', data)
        if 'final-reject@example.com' in self.rcpt_to:
            self.send('554 5.7.1 message refused\r\n')
            return
        lose_reply = 'lost-reply@example.com' in self.rcpt_to
        bare_reply = 'bare-reply@example.com' in self.rcpt_to
        with self.state.lock:
            self.state.data['sent'].append({'mail_from': self.mail_from, 'rcpt_to': list(self.rcpt_to), 'data': data})
            n = len(self.state.data['sent'])
            filed = self.state.data['mailboxes'].get(self.state.file_sent)
            if filed is not None:
                filed['messages'].append({'uid': filed['uidnext'], 'flags': ['\\Seen'], 'raw': data,
                                          'internaldate': datetime.now(timezone.utc).strftime('%d-%b-%Y %H:%M:%S +0000')})
                filed['uidnext'] += 1
            self.state.save()
        self.mail_from, self.rcpt_to = None, []
        if lose_reply:
            raise ConnectionClosed()
        self.send('250\r\n' if bare_reply else f'250 2.0.0 OK queued as FAKE{n}\r\n')


# --------------------------------------------------------------------------
# Server bootstrap
# --------------------------------------------------------------------------


def make_ssl_context(certdir: str, cert_name: str) -> ssl.SSLContext:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(os.path.join(certdir, f'{cert_name}.pem'), os.path.join(certdir, f'{cert_name}-key.pem'))
    return ctx


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--certdir', required=True)
    ap.add_argument('--fixture', required=True)
    ap.add_argument('--state', required=True)
    ap.add_argument('--log', required=True)
    ap.add_argument('--caps', default='MOVE,UIDPLUS,SPECIAL-USE,IDLE')
    ap.add_argument('--no-starttls', action='store_true')
    ap.add_argument('--cert-name', default='server')
    ap.add_argument('--require-sni', help='reject TLS unless this service name is sent')
    ap.add_argument('--bind-host', default='127.0.0.1')
    ap.add_argument('--silent-port', action='store_true')
    ap.add_argument('--echo-login', action='store_true', help='echo the credentials in login replies')
    ap.add_argument('--lowercase-codes', action='store_true', help='send response codes in lower case')
    ap.add_argument('--special-on-request', action='store_true',
                    help='mark special-use folders only for LIST ... RETURN (SPECIAL-USE)')
    ap.add_argument('--special-return-fails', action='store_true',
                    help='answer NO to LIST ... RETURN (SPECIAL-USE)')
    ap.add_argument('--omit-special-use', type=parse_role_names, default=set(),
                    help='omit these comma-separated roles from ordinary and extended LIST')
    ap.add_argument('--special-plain-roles', type=parse_role_names,
                    help='advertise only these comma-separated roles in ordinary LIST (empty hides all)')
    ap.add_argument('--delim', default='/', help='hierarchy delimiter reported by LIST')
    ap.add_argument('--nil-delim', type=parse_names, default=set(),
                    help='report a NIL delimiter for these comma-separated mailboxes (* for all)')
    ap.add_argument('--drop-after', type=parse_upper_names, default=set(),
                    help='close the IMAP connection after answering these comma-separated commands')
    ap.add_argument('--drop-unanswered', type=parse_upper_names, default=set(),
                    help='run these comma-separated commands, then close the connection without answering')
    ap.add_argument('--composed', help='write complete received SMTP DATA and APPEND wires as JSONL')
    ap.add_argument('--reject', type=parse_upper_names, default=set(),
                    help='answer these comma-separated commands NO without running them')
    ap.add_argument('--permanent-flags', type=lambda v: sorted(parse_names(v)), default=DEFAULT_PERMANENT_FLAGS,
                    help='announce only these comma-separated PERMANENTFLAGS and keep only them on STORE')
    ap.add_argument('--session-flags', action='store_true',
                    help='with --permanent-flags, still store the other flags (kept for the session only)')
    ap.add_argument('--no-permanent-flags', action='store_true', help='announce no PERMANENTFLAGS')
    ap.add_argument('--noisy-store', action='store_true',
                    help='answer every STORE with FETCH updates and repeat FETCH answers')
    ap.add_argument('--flags-first', action='store_true',
                    help='precede every FETCH answer with an unsolicited update holding only UID and FLAGS')
    ap.add_argument('--search-response', choices=['normal', 'missing', 'malformed', 'duplicate',
                                                'duplicate-uids'],
                    default='normal')
    ap.add_argument('--remove-after-fetch', type=lambda v: {int(u) for u in v.split(',')}, default=set())
    ap.add_argument('--measure-responses', action='store_true')
    ap.add_argument('--fetch-bad-flags', type=lambda v: {int(u) for u in v.split(',')}, default=set(),
                    help='return malformed FLAGS NIL for these UIDs')
    ap.add_argument('--fetch-no-flags', type=lambda v: {int(u) for u in v.split(',')}, default=set(),
                    help='leave FLAGS out of FETCH answers for these comma-separated UIDs')
    ap.add_argument('--cut-goodbye', action='store_true',
                    help='cut the LOGOUT and QUIT replies off mid-line, then close')
    ap.add_argument('--smtp-implicit', action='store_true', help='SMTP TLS before the greeting')
    ap.add_argument('--file-sent', help='append every message accepted over SMTP to this mailbox, seen')
    ap.add_argument('--bodystructure', choices=['real', 'omit', 'corrupt'], default='real',
                    help='answer FETCH BODYSTRUCTURE, leave it out, or answer a malformed one')
    args = ap.parse_args()

    with open(args.fixture, encoding='utf-8') as f:
        fixture = json.load(f)
    state = State(fixture, args.state)
    state.echo_login = args.echo_login
    state.lowercase_codes = args.lowercase_codes
    state.special_on_request = args.special_on_request
    state.special_return_fails = args.special_return_fails
    state.omit_special_use = args.omit_special_use
    state.special_plain_roles = args.special_plain_roles
    state.delim = args.delim
    state.nil_delim = args.nil_delim
    state.drop_after = args.drop_after
    state.drop_unanswered = args.drop_unanswered
    state.reject = args.reject
    state.permanent_flags = None if args.no_permanent_flags else args.permanent_flags
    state.session_flags = args.session_flags
    state.noisy_store = args.noisy_store
    state.fetch_no_flags = args.fetch_no_flags
    state.fetch_bad_flags = args.fetch_bad_flags
    state.search_response = args.search_response
    state.remove_after_fetch = args.remove_after_fetch
    state.measure_responses = args.measure_responses
    state.flags_first = args.flags_first
    state.cut_goodbye = args.cut_goodbye
    state.file_sent = args.file_sent
    state.bodystructure = args.bodystructure
    logger = Logger(args.log, args.composed)
    caps = parse_upper_names(args.caps)
    ctx = make_ssl_context(args.certdir, args.cert_name)
    if args.require_sni:
        def check_sni(sock, name, context):
            if name != args.require_sni:
                return ssl.ALERT_DESCRIPTION_UNRECOGNIZED_NAME
        ctx.set_servername_callback(check_sni)

    def make_listener():
        family = socket.AF_INET6 if ':' in args.bind_host else socket.AF_INET
        s = socket.socket(family, socket.SOCK_STREAM)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind((args.bind_host, 0))
        s.listen(16)
        return s

    imap_sock, smtp_sock = make_listener(), make_listener()
    silent_sock = make_listener() if args.silent_port else None

    running = True

    def handle_sigterm(signum, frame):
        nonlocal running
        running = False
        for s in (imap_sock, smtp_sock, silent_sock):
            if s is not None:
                try:
                    s.close()
                except OSError:
                    pass

    signal.signal(signal.SIGTERM, handle_sigterm)
    signal.signal(signal.SIGINT, handle_sigterm)

    def accept_loop(sock, handler):
        while running:
            try:
                conn, _ = sock.accept()
            except OSError:
                break
            # Small TLS replies must not wait for Nagle/delayed-ACK timers.
            conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            conn.settimeout(60)
            threading.Thread(target=handler, args=(conn,), daemon=True).start()

    def imap_handler(conn):
        try:
            tls_conn = ctx.wrap_socket(conn, server_side=True)
        except (ssl.SSLError, OSError):
            conn.close()
            return
        try:
            if not state.imap_greeting:
                logger.log('imap-refusal', 'pre-greeting TLS close')
                try:
                    tls_conn.unwrap().close()
                except OSError:
                    pass
                return
            IMAPSession(tls_conn, state, logger, caps).run()
        except (ConnectionClosed, ProtocolError):
            pass
        finally:
            try:
                tls_conn.close()
            except OSError:
                pass

    def smtp_handler(conn):
        try:
            if args.smtp_implicit:
                conn = ctx.wrap_socket(conn, server_side=True)
            SMTPSession(conn, state, logger, ctx, not args.no_starttls, args.smtp_implicit).run()
        except (ConnectionClosed, ProtocolError, ssl.SSLError, OSError):
            pass
        finally:
            try:
                conn.close()
            except OSError:
                pass

    held_silent_conns = []  # never touched, just kept alive until shutdown

    def silent_handler(conn):
        held_silent_conns.append(conn)

    threads = [
        threading.Thread(target=accept_loop, args=(imap_sock, imap_handler), daemon=True),
        threading.Thread(target=accept_loop, args=(smtp_sock, smtp_handler), daemon=True),
    ]
    if silent_sock is not None:
        threads.append(threading.Thread(target=accept_loop, args=(silent_sock, silent_handler), daemon=True))
    for t in threads:
        t.start()

    ready = f'READY imap={imap_sock.getsockname()[1]} smtp={smtp_sock.getsockname()[1]}'
    if silent_sock is not None:
        ready += f' silent={silent_sock.getsockname()[1]}'
    print(ready, flush=True)

    while running:
        time.sleep(0.2)


if __name__ == '__main__':
    main()
