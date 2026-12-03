# Sender signals and provenance for the outer message header block.

import Base
import ./codec.bend as C
import ./json.bend as J
import ./mime.bend as M
import ./unicode-scripts.bend as Script

type Token is Data:
  Atom{text: String}
  Quoted{text: String}
  Equals{}
  Semi{}

type Lex is Data:
  Plain{}
  Quote{}
  Comment{depth: U32}

def push(s: String, ts: List<&2, Token>) -> List<&2, Token>:
  match s:
    case SNil{}:
      ts
    case _:
      Atom{String.reverse(s)} <> ts

def tokens.go(s: String, mode: Lex, cur: String, ts: List<&2, Token>)
  -> Maybe<&2, List<&2, Token>>:
  match s mode:
    case SNil{} Plain{}:
      Some{List.reverse(&2, Token, push(cur, ts))}
    case SNil{} _:
      None{}
    case SCon{'\\', SCon{c, t}} Quote{}:
      tokens.go(t, Quote{}, SCon{c, cur}, ts)
    case SCon{'"', t} Quote{}:
      tokens.go(t, Plain{}, "", Quoted{String.reverse(cur)} <> ts)
    case SCon{c, t} Quote{}:
      tokens.go(t, Quote{}, SCon{c, cur}, ts)
    case SCon{'\\', SCon{c, t}} Comment{d}:
      tokens.go(t, Comment{d}, "", ts)
    case SCon{'(', t} Comment{d}:
      tokens.go(t, Comment{(d + 1 : U32)}, "", ts)
    case SCon{')', t} Comment{+d}:
      tokens.go(t, Bool.pick(Lex, U32.is_eq(d, 1), Plain{}, Comment{(d - 1 : U32)}), "", ts)
    case SCon{c, t} Comment{d}:
      tokens.go(t, Comment{d}, "", ts)
    case SCon{'(', t} Plain{}:
      tokens.go(t, Comment{1}, "", push(cur, ts))
    case SCon{'"', t} Plain{}:
      tokens.go(t, Quote{}, "", push(cur, ts))
    case SCon{';', t} Plain{}:
      tokens.go(t, Plain{}, "", Semi{} <> push(cur, ts))
    case SCon{'=', t} Plain{}:
      tokens.go(t, Plain{}, "", Equals{} <> push(cur, ts))
    case SCon{' ', t} Plain{}:
      tokens.go(t, Plain{}, "", push(cur, ts))
    case SCon{'\t', t} Plain{}:
      tokens.go(t, Plain{}, "", push(cur, ts))
    case SCon{')', t} Plain{}:
      None{}
    case SCon{'\\', t} Plain{}:
      None{}
    case SCon{c, t} Plain{}:
      tokens.go(t, Plain{}, SCon{c, cur}, ts)

type Verdict is Data:
  Missing{}
  Reported{result: String, domain: String}
  Conflicting{}

type Auth is Data:
  Auth{spf: Verdict, dkim: Verdict, dmarc: Verdict, arc: Verdict}

def unverified() -> Auth:
  Auth{Missing{}, Missing{}, Missing{}, Missing{}}

def allowed(+configured: String, claimed: String) -> Bool:
  Bool.not(String.is_empty(configured)) && String.eq(configured, claimed)

def gate.if(trusted: Bool, report: Auth) -> Auth:
  match trusted:
    case True{}:
      report
    case False{}:
      unverified()

def gate(configured: String, claimed: String, report: Auth) -> Auth:
  gate.if(allowed(configured, claimed), report)

def merge_verdict(a: Verdict, b: Verdict) -> Verdict:
  match a b:
    case Missing{} _:
      b
    case _ Missing{}:
      a
    case Reported{+x, +d} Reported{y, e}:
      Bool.pick(Verdict, String.eq(x, y) && String.eq(d, e), Reported{x, d}, Conflicting{})
    case _ _:
      Conflicting{}

def merge(a: Auth, b: Auth) -> Auth:
  Auth{spf, dkim, dmarc, arc} = a
  Auth{s, k, m, r} = b
  Auth{merge_verdict(spf, s), merge_verdict(dkim, k), merge_verdict(dmarc, m),
    merge_verdict(arc, r)}

def property_value(v: Token) -> Maybe<&2, String>:
  match v:
    case Atom{s}:
      Some{s}
    case Quoted{s}:
      Some{s}
    case _:
      None{}

def method_property(method: String) -> String:
  match method:
    case "spf":
      "smtp.mailfrom"
    case "dkim":
      "header.d"
    case "dmarc":
      "header.from"
    case _:
      ""

def property_domain.mailfrom(parts: List<&2, String>) -> String:
  match parts:
    case domain <> Nil{}:
      domain
    case local <> domain <> Nil{}:
      Bool.pick(String, String.is_empty(local), "", domain)
    case _:
      ""

def property_domain(key: String, raw: String) -> String:
  match key:
    case "smtp.mailfrom":
      property_domain.mailfrom(M.header_split(raw, '@'))
    case _:
      raw

# Malformed clauses are ignored. Comment and quoted text cannot become a property or method.
def properties(ts: List<&2, Token>, +key: String, +claim: Verdict) -> Maybe<&2, Verdict>:
  match ts:
    case Nil{}:
      Some{claim}
    case Atom{k} <> Equals{} <> Atom{v} <> rest:
      properties(rest, key, Bool.pick(Verdict, String.eq(String.to_lower(k), key),
        merge_verdict(claim, Reported{"", String.to_lower(property_domain(key, v))}), claim))
    case Atom{k} <> Equals{} <> Quoted{v} <> rest:
      properties(rest, key, Bool.pick(Verdict, String.eq(String.to_lower(k), key),
        merge_verdict(claim, Reported{"", String.to_lower(property_domain(key, v))}), claim))
    case _:
      None{}

def domain_claim(v: Verdict) -> String:
  match v:
    case Reported{r, d}:
      d
    case _:
      ""

def known_result(s: String) -> Bool:
  C.is_in(s, ["pass", "fail", "softfail", "neutral", "none", "temperror", "permerror",
    "policy", "hardfail"])

def method.put(ok: Bool, method: String, result: Verdict) -> Auth:
  match ok method:
    case True{} "spf":
      Auth{result, Missing{}, Missing{}, Missing{}}
    case True{} "dkim":
      Auth{Missing{}, result, Missing{}, Missing{}}
    case True{} "dmarc":
      Auth{Missing{}, Missing{}, result, Missing{}}
    case True{} "arc":
      Auth{Missing{}, Missing{}, Missing{}, result}
    case _ _:
      unverified()

def clause.put(p: Maybe<&2, Verdict>, method: String, +result: String) -> Auth:
  match p:
    case None{}:
      unverified()
    case Some{v}:
      method.put(known_result(result), method, Reported{result, domain_claim(v)})

def method_name(parts: List<&2, String>) -> String:
  match parts:
    case name <> Nil{}:
      name
    case name <> "1" <> Nil{}:
      name
    case _:
      ""

def clause(ts: List<&2, Token>) -> Auth:
  match ts:
    case Atom{k} <> Equals{} <> Atom{v} <> rest:
      +method = method_name(M.header_split(String.to_lower(k), '/'))
      clause.put(properties(rest, method_property(method), Missing{}), method, String.to_lower(v))
    case _:
      unverified()

def results(ts: List<&2, Token>, cur: List<&2, Token>, acc: Auth) -> Auth:
  match ts:
    case Nil{}:
      merge(acc, clause(List.reverse(&2, Token, cur)))
    case Semi{} <> t:
      results(t, [], merge(acc, clause(List.reverse(&2, Token, cur))))
    case h <> t:
      results(t, h <> cur, acc)

def report.after(claim: Maybe<&2, String>, configured: String, rest: List<&2, Token>) -> Auth:
  match claim:
    case Some{id}:
      gate(configured, id, results(rest, [], unverified()))
    case None{}:
      unverified()

def report(ts: Maybe<&2, List<&2, Token>>, configured: String) -> Auth:
  match ts:
    case Some{first <> Semi{} <> rest}:
      report.after(property_value(first), configured, rest)
    case Some{first <> Atom{"1"} <> Semi{} <> rest}:
      report.after(property_value(first), configured, rest)
    case _:
      unverified()

def auth_header(v: String, configured: String) -> Auth:
  report(tokens.go(String.take(v, 8193n), Plain{}, "", []), configured)

def auth_headers(hs: List<&2, M.Hdr>, +configured: String, acc: Auth) -> Auth:
  match hs:
    case Nil{}:
      unverified()
    case M.Hdr{"received", v} <> t:
      acc
    case M.Hdr{"authentication-results", +v} <> t:
      next = Bool.pick(Auth, Nat.is_le(String.length(String.take(v, 8193n)), 8192n),
        auth_header(v, configured), unverified())
      auth_headers(t, configured, merge(acc, next))
    case _ <> t:
      auth_headers(t, configured, acc)

def auth(configured: String, hs: List<&2, M.Hdr>) -> Auth:
  match configured:
    case SNil{}:
      unverified()
    case _:
      auth_headers(hs, configured, unverified())

def verdict(v: Verdict) -> String:
  match v:
    case Reported{r, d}:
      r
    case _:
      "unverified"

def align_verdict(v: Verdict, +domain: String) -> Verdict:
  match v:
    case Reported{r, +claimed}:
      Bool.pick(Verdict, Bool.not(String.is_empty(domain)) &&
        String.eq(domain, C.utf8_decode(claimed)), Reported{r, claimed}, Missing{})
    case _:
      v

def aligned(v: Verdict) -> J.Json:
  match v:
    case Reported{"pass", _}:
      J.bool(True{})
    case Reported{"fail", _}:
      J.bool(False{})
    case _:
      J.JNull{}

def auth_json(a: Auth, +domain: String) -> J.Json:
  Auth{spf, dkim, dmarc, arc} = a
  +dmarc_aligned = align_verdict(dmarc, domain)
  J.obj([J.kv("spf", J.str(verdict(align_verdict(spf, domain)))),
    J.kv("dkim", J.str(verdict(align_verdict(dkim, domain)))),
    J.kv("dmarc", J.str(verdict(dmarc_aligned))), J.kv("arc", J.str(verdict(arc))),
    J.kv("from_aligned", aligned(dmarc_aligned))])

def verdict_failed(v: Verdict) -> Bool:
  match v:
    case Reported{"fail", _}:
      True{}
    case _:
      False{}

def auth_failed(a: Auth, +domain: String) -> Bool:
  Auth{spf, dkim, dmarc, _} = a
  verdict_failed(align_verdict(spf, domain)) || verdict_failed(align_verdict(dkim, domain)) ||
    verdict_failed(align_verdict(dmarc, domain))

type Mailbox is Data:
  Mailbox{display: String, address: String, domain: String}

def label_char(+c: Char) -> Bool:
  +u = C.u(c)
  Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '-') ||
    (U32.is_ge(u, 160) &&
      Bool.not(M.is_hidden(c) || C.between(u, 8232, 8233) || U32.is_eq(u, 65533)))

def valid_label(+s: String) -> Bool:
  Bool.not(String.is_empty(s) || String.starts_with(s, "-") || String.ends_with(s, "-")) &&
    List.all(~&2, ~Char, ~(c => label_char(c)), String.to_list(s))

def valid_domain(s: String) -> Bool:
  List.all(~&2, ~String, ~(s => valid_label(s)), M.header_split(s, '.'))

def local_char(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_digit(c) || M.char_in(c, ".!#$%&'*+-/=?^_`{|}~")

def unquote(s: String) -> String:
  match s:
    case SCon{'"', +t}:
      Bool.pick(String, String.ends_with(t, "\""),
        String.take(t, Nat.sub(String.length(t), 1n)), s)
    case _:
      s

def mailbox.parts(xs: List<&2, String>, +addr: String, display: String) -> Maybe<&2, Mailbox>:
  match xs:
    case +l <> +d <> Nil{}:
      Bool.pick(Maybe<&2, Mailbox>, Bool.not(String.is_empty(l)) &&
        List.all(~&2, ~Char, ~(c => local_char(c)), String.to_list(l)) && valid_domain(d),
        Some{Mailbox{display, addr, String.to_lower(d)}}, None{})
    case _:
      None{}

def quoted_local_char(c: Char) -> Bool:
  +u = C.u(c)
  U32.is_eq(u, 9) || C.between(u, 32, 126)

def quoted_local_suffix(s: String) -> Maybe<&2, String>:
  match s:
    case SCon{'@', d}:
      Some{String.trim_start(d)}
    case _:
      None{}

# Find the @ after the closing quote. Escaped quotes and @ inside the local
# part are data, and the caller keeps their original spelling in the address.
def quoted_local_domain(s: String) -> Maybe<&2, String>:
  match s:
    case SNil{}:
      None{}
    case SCon{'"', t}:
      quoted_local_suffix(String.trim_start(t))
    case SCon{'\\', SCon{c, t}}:
      Bool.pick(Maybe<&2, String>, quoted_local_char(c), quoted_local_domain(t), None{})
    case SCon{'\\', _}:
      None{}
    case SCon{c, t}:
      Bool.pick(Maybe<&2, String>, quoted_local_char(c), quoted_local_domain(t), None{})

def mailbox.quoted(d: Maybe<&2, String>, addr: String, display: String) -> Maybe<&2, Mailbox>:
  match d:
    case Some{+domain}:
      Bool.pick(Maybe<&2, Mailbox>, valid_domain(domain),
        Some{Mailbox{display, addr, String.to_lower(domain)}}, None{})
    case None{}:
      None{}

def mailbox.address(+addr: String, display: String) -> Maybe<&2, Mailbox>:
  match addr:
    case SCon{'"', t}:
      mailbox.quoted(quoted_local_domain(t), addr, display)
    case _:
      mailbox.parts(M.header_split(addr, '@'), addr, display)

def mailbox.decoded(valid: Maybe<&2, Bool>, raw: String, display: String) -> Maybe<&2, Mailbox>:
  match valid:
    case None{}:
      None{}
    case Some{ascii}:
      mailbox.address(C.utf8_decode(raw), display)

def mailbox.wire(+raw: String, phrase: String) -> Maybe<&2, Mailbox>:
  +addr = String.trim(String.reverse(raw))
  display = M.decode_header(unquote(String.trim(M.unescape(String.reverse(phrase)))))
  Bool.pick(Maybe<&2, Mailbox>, Nat.is_le(String.length(addr), 254n),
    mailbox.decoded(C.utf8_scan(addr), addr, display), None{})

type MailboxShape is Data:
  Bare{}
  Angled{phrase: String}
  Closed{phrase: String, address: String}

# An angle pair can delimit the address only at top level. Comments add
# whitespace so they cannot join two fragments into a new address.
def mailbox.scan(s: String, lex: Lex, shape: MailboxShape, cur: String)
  -> Maybe<&2, Mailbox>:
  match s lex shape:
    case SNil{} Plain{} Bare{}:
      mailbox.wire(cur, "")
    case SNil{} Plain{} Closed{phrase, addr}:
      Bool.pick(Maybe<&2, Mailbox>, String.is_empty(String.trim(cur)),
        mailbox.wire(addr, phrase), None{})
    case SNil{} _ _:
      None{}
    case SCon{'\\', SCon{c, t}} Quote{} _:
      mailbox.scan(t, Quote{}, shape, SCon{c, SCon{'\\', cur}})
    case SCon{'"', t} Quote{} _:
      mailbox.scan(t, Plain{}, shape, SCon{'"', cur})
    case SCon{c, t} Quote{} _:
      mailbox.scan(t, Quote{}, shape, SCon{c, cur})
    case SCon{'\\', SCon{c, t}} Comment{d} _:
      mailbox.scan(t, Comment{d}, shape, cur)
    case SCon{'(', t} Comment{d} _:
      mailbox.scan(t, Comment{(d + 1 : U32)}, shape, cur)
    case SCon{')', t} Comment{+d} _:
      mailbox.scan(t, Bool.pick(Lex, U32.is_eq(d, 1), Plain{}, Comment{(d - 1 : U32)}),
        shape, cur)
    case SCon{c, t} Comment{d} _:
      mailbox.scan(t, Comment{d}, shape, cur)
    case SCon{'(', t} Plain{} _:
      mailbox.scan(t, Comment{1}, shape, SCon{' ', cur})
    case SCon{'"', t} Plain{} Bare{}:
      mailbox.scan(t, Quote{}, Bare{}, SCon{'"', cur})
    case SCon{'"', t} Plain{} Angled{phrase}:
      mailbox.scan(t, Quote{}, Angled{phrase}, SCon{'"', cur})
    case SCon{'<', t} Plain{} Bare{}:
      mailbox.scan(t, Plain{}, Angled{cur}, "")
    case SCon{'>', t} Plain{} Angled{phrase}:
      mailbox.scan(t, Plain{}, Closed{phrase, cur}, "")
    case SCon{+c, t} Plain{} _:
      Bool.pick(Maybe<&2, Mailbox>, M.char_in(c, ",:;<>\")\\"), None{},
        mailbox.scan(t, Plain{}, shape, SCon{c, cur}))

def mailbox.bounded(ok: Bool, +raw: String) -> Maybe<&2, Mailbox>:
  match ok:
    case True{}:
      mailbox.scan(raw, Plain{}, Bare{}, "")
    case False{}:
      None{}

def mailbox(+raw: String) -> Maybe<&2, Mailbox>:
  mailbox.bounded(Nat.is_le(String.length(String.take(raw, 513n)), 512n), raw)

def values(hs: List<&2, M.Hdr>, +name: String) -> List<&2, String>:
  match hs:
    case Nil{}:
      []
    case M.Hdr{k, v} <> t:
      List.filter.put(String, v, values(t, name), String.eq(k, name))

def sender(xs: List<&2, String>) -> Maybe<&2, Mailbox>:
  match xs:
    case v <> Nil{}:
      mailbox(v)
    case _:
      None{}

def sender_key.put(m: Maybe<&2, Mailbox>) -> Maybe<&2, String>:
  match m:
    case Some{Mailbox{_, address, _}}:
      Some{String.to_lower(address)}
    case None{}:
      None{}

def sender_key(hs: List<&2, M.Hdr>) -> Maybe<&2, String>:
  sender_key.put(sender(values(hs, "from")))

def matches_sender.mailbox(m: Maybe<&2, Mailbox>, key: String) -> Bool:
  match m:
    case Some{Mailbox{n, address, d}}:
      String.eq(String.to_lower(address), key)
    case None{}:
      False{}

def matches_sender(hs: List<&2, M.Hdr>, key: String) -> Bool:
  matches_sender.mailbox(sender(values(hs, "from")), key)

def address_differs(m: Maybe<&2, Mailbox>, address: String) -> Maybe<&2, Bool>:
  match m:
    case Some{Mailbox{n, a, d}}:
      Some{Bool.not(String.eq(String.to_lower(a), String.to_lower(address)))}
    case None{}:
      None{}

def reply_differs(xs: List<&2, String>, address: String) -> Maybe<&2, Bool>:
  match xs:
    case Nil{}:
      Some{False{}}
    case _:
      address_differs(sender(xs), address)

def display_address_differs.alnum(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_digit(c)

def display_address_differs.trim(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{+c, +t}:
      Bool.pick(String, display_address_differs.alnum(c), s, display_address_differs.trim(t))

# A matching ASCII mailbox ends in an alphanumeric domain character.
# After trimming the tail, align the mailbox and check the remaining prefix.
def display_address_differs.matches(rev: String, +address: String) -> Bool:
  +run = String.reverse(display_address_differs.trim(rev))
  +skip = Nat.sub(String.length(run), String.length(address))
  String.eq(String.to_lower(String.drop(run, skip)), address) &&
    String.is_empty(display_address_differs.trim(String.take(run, skip)))

# For a one-@ run, keep as much text as possible on either side of the @.
# Trim through invalid edge characters only while they can still be removed.
def display_address_differs.trim_invalid(s: String, stop: Bool, kept: String) -> String:
  match s stop:
    case SCon{+c, +t} False{}:
      display_address_differs.trim_invalid(t,
        display_address_differs.alnum(c) || Char.is_eq(c, '@'),
        Bool.pick(String, M.addr_char_ok(c), kept, t))
    case _ _:
      kept

def display_address_differs.valid(+rev: String) -> Bool:
  +run = String.reverse(display_address_differs.trim_invalid(rev, False{}, rev))
  M.addr_ok(display_address_differs.trim_invalid(run, False{}, run))

def display_address_differs.candidate(
  missing: Bool, multiple: Bool, +rev: String, address: String
) -> Bool:
  match missing multiple:
    case True{} _:
      False{}
    case False{} True{}:
      Bool.not(display_address_differs.matches(rev, address))
    case False{} False{}:
      Bool.not(display_address_differs.matches(rev, address)) && display_address_differs.valid(rev)

def display_address_differs.run(+rev: String, address: String) -> Bool:
  +ats = M.count_at(rev)
  display_address_differs.candidate(Nat.is_eq(ats, 0n), Nat.is_lt(1n, ats), rev, address)

def display_address_differs.run_char(+c: Char) -> Bool:
  C.between(C.u(c), 33, 126) && Bool.not(M.char_in(c, "()<>[]:;,\\\""))

# Scan the decoded phrase before display cleanup can remove a run boundary.
def display_address_differs.go(s: String, found: Bool, +rev: String, +address: String) -> Bool:
  match s found:
    case _ True{}:
      True{}
    case SNil{} False{}:
      display_address_differs.run(rev, address)
    case SCon{+c, t} False{}:
      +in_run = display_address_differs.run_char(c)
      ended = Bool.pick(String, in_run, "", rev)
      display_address_differs.go(t, display_address_differs.run(ended, address),
        Bool.pick(String, in_run, SCon{c, rev}, ""), address)

def display_address_differs(s: String, address: String) -> Bool:
  display_address_differs.go(s, False{}, "", String.to_lower(address))

def punycode_label(s: String) -> Bool:
  String.starts_with(s, "xn--")

def mixed.go(s: String, +la: Bool, +gr: Bool, +cy: Bool) -> Bool:
  match s:
    case SNil{}:
      (la && gr) || (la && cy) || (gr && cy)
    case SCon{c, t}:
      +u = C.u(c)
      mixed.go(t, la || Script.latin(u), gr || Script.greek(u), cy || Script.cyrillic(u))

def mixed_label(s: String) -> Bool:
  mixed.go(s, False{}, False{}, False{})

def optional_bool(b: Maybe<&2, Bool>) -> J.Json:
  match b:
    case Some{x}:
      J.bool(x)
    case None{}:
      J.JNull{}

type Signals is Data:
  UnknownMailbox{auth: Auth}
  KnownMailbox{
    mailbox: Mailbox,
    auth: Auth,
    reply: Maybe<&2, Bool>,
    display_address: Bool,
    punycode: Bool,
    mixed: Bool,
    first: Maybe<&2, Bool>
  }

def addresses(m: Maybe<&2, Mailbox>, replies: List<&2, String>, a: Auth,
  first: Maybe<&2, Bool>) -> Signals:
  match m:
    case None{}:
      UnknownMailbox{a}
    case Some{Mailbox{+display, +address, +domain}}:
      +labels = M.header_split(domain, '.')
      KnownMailbox{Mailbox{display, address, domain}, a, reply_differs(replies, address),
        display_address_differs(display, address),
        List.any(~&2, ~String, ~punycode_label, labels),
        List.any(~&2, ~String, ~mixed_label, labels), first}

def shown_name(display: String) -> String:
  String.take(M.header_line.text(display), 256n)

def render(s: Signals) -> J.Json:
  match s:
    case UnknownMailbox{a}:
      J.obj([J.kv("display_name", J.JNull{}), J.kv("address", J.JNull{}),
        J.kv("domain", J.JNull{}), J.kv("auth", auth_json(a, "")),
        J.kv("reply_to_differs", J.JNull{}), J.kv("display_name_address_differs", J.JNull{}),
        J.kv("punycode_domain", J.JNull{}), J.kv("mixed_script_domain", J.JNull{}),
        J.kv("first_contact", J.JNull{})])
    case KnownMailbox{Mailbox{display, address, +domain}, a, reply, differs, punycode, mixed, first}:
      shown = shown_name(display)
      J.obj([J.kv("display_name", J.str(shown)), J.kv("address", J.str(address)),
        J.kv("domain", J.str(domain)), J.kv("auth", auth_json(a, domain)),
        J.kv("reply_to_differs", optional_bool(reply)),
        J.kv("display_name_address_differs", J.bool(differs)),
        J.kv("punycode_domain", J.bool(punycode)),
        J.kv("mixed_script_domain", J.bool(mixed)),
        J.kv("first_contact", optional_bool(first))])

def complete_head(empty: Bool, head: String) -> List<&2, M.Hdr>:
  match empty:
    case True{}:
      []
    case False{}:
      M.headers_for_sender(head)

def from_message(raw: String) -> List<&2, M.Hdr>:
  +prefix = String.take(raw, 65536n)
  +head = M.head_of(M.split(prefix))
  complete_head(String.eq(prefix, head), head)

def signals(+hs: List<&2, M.Hdr>, configured: String, first: Maybe<&2, Bool>) -> Signals:
  addresses(sender(values(hs, "from")), values(hs, "reply-to"),
    auth(configured, hs), first)

def screen_signals.each(parts: List<&2, String>, +replies: List<&2, String>, +a: Auth)
  -> List<&2, Signals>:
  match parts:
    case Nil{}:
      []
    case part <> rest:
      +m = mailbox(part)
      List.filter.put(Signals, addresses(m, replies, a, None{}),
        screen_signals.each(rest, replies, a), Maybe.is_some(&2, Mailbox, m))

def screen_signals.fallback(xs: List<&2, Signals>, a: Auth) -> List<&2, Signals>:
  match xs:
    case Nil{}:
      [UnknownMailbox{a}]
    case _:
      xs

def screen_signals.from(+from: List<&2, String>, +replies: List<&2, String>, +a: Auth,
  first: Maybe<&2, Bool>, m: Maybe<&2, Mailbox>) -> List<&2, Signals>:
  match from m:
    case _ Some{mail}:
      [addresses(Some{mail}, replies, a, first)]
    case raw <> Nil{} None{}:
      screen_signals.fallback(screen_signals.each(M.addr_list(raw), replies, a), a)
    case _ _:
      [UnknownMailbox{a}]

def screen_signals(+hs: List<&2, M.Hdr>, configured: String, first: Maybe<&2, Bool>)
  -> List<&2, Signals>:
  +from = values(hs, "from")
  screen_signals.from(from, values(hs, "reply-to"), auth(configured, hs), first, sender(from))

def json(hs: List<&2, M.Hdr>, configured: String, first: Maybe<&2, Bool>) -> J.Json:
  render(signals(hs, configured, first))
