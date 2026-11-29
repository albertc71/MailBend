# Sender signals and provenance for the outer message header block.

import Base
import ./codec.bend as C
import ./json.bend as J
import ./mime.bend as M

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

# Malformed clauses are ignored. Comment and quoted text cannot become a property or method.
def properties(ts: List<&2, Token>, +from: Verdict) -> Maybe<&2, Verdict>:
  match ts:
    case Nil{}:
      Some{from}
    case Atom{k} <> Equals{} <> Atom{v} <> rest:
      properties(rest, Bool.pick(Verdict, String.eq(String.to_lower(k), "header.from"),
        merge_verdict(from, Reported{"", String.to_lower(v)}), from))
    case Atom{k} <> Equals{} <> Quoted{v} <> rest:
      properties(rest, Bool.pick(Verdict, String.eq(String.to_lower(k), "header.from"),
        merge_verdict(from, Reported{"", String.to_lower(v)}), from))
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

def method.put(ok: Bool, method: String, result: String, property: Verdict) -> Auth:
  match ok method:
    case True{} "spf":
      Auth{Reported{result, ""}, Missing{}, Missing{}, Missing{}}
    case True{} "dkim":
      Auth{Missing{}, Reported{result, ""}, Missing{}, Missing{}}
    case True{} "dmarc":
      Auth{Missing{}, Missing{}, Reported{result, domain_claim(property)}, Missing{}}
    case True{} "arc":
      Auth{Missing{}, Missing{}, Missing{}, Reported{result, ""}}
    case _ _:
      unverified()

def clause.put(p: Maybe<&2, Verdict>, method: String, +result: String) -> Auth:
  match p:
    case None{}:
      unverified()
    case Some{v}:
      method.put(known_result(result), method, result, v)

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
      method = method_name(M.header_split(String.to_lower(k), '/'))
      clause.put(properties(rest, Missing{}), method, String.to_lower(v))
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

def aligned(v: Verdict, +domain: String) -> J.Json:
  match v:
    case Reported{+r, d}:
      Bool.pick(J.Json, Bool.not(String.is_empty(domain)) && String.eq(domain, d),
        Bool.pick(J.Json, String.eq(r, "pass"), J.bool(True{}),
          Bool.pick(J.Json, String.eq(r, "fail"), J.bool(False{}), J.JNull{})), J.JNull{})
    case _:
      J.JNull{}

def auth_json(a: Auth, domain: String) -> J.Json:
  Auth{spf, dkim, +dmarc, arc} = a
  J.obj([J.kv("spf", J.str(verdict(spf))), J.kv("dkim", J.str(verdict(dkim))),
    J.kv("dmarc", J.str(verdict(dmarc))), J.kv("arc", J.str(verdict(arc))),
    J.kv("from_aligned", aligned(dmarc, domain))])

type Mailbox is Data:
  Mailbox{display: String, address: String, domain: String}

def label_char(+c: Char) -> Bool:
  +u = C.u(c)
  Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '-') ||
    (U32.is_ge(u, 160) && Bool.not(M.is_hidden(c) || U32.is_eq(u, 8232) || U32.is_eq(u, 8233)))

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

def mailbox.one(+raw: String, head: String) -> Maybe<&2, Mailbox>:
  +addr = M.addr_spec(raw)
  display = M.header_line.text(M.decode_header(
    String.take(unquote(String.trim(M.display_part(raw))), 256n)))
  Bool.pick(Maybe<&2, Mailbox>, M.no_ctl(raw) && Bool.not(String.contains(head, ":")) &&
    Nat.is_le(String.length(String.take(addr, 255n)), 254n),
    mailbox.parts(M.header_split(addr, '@'), addr, display), None{})

def mailbox.list(xs: List<&2, String>, raw: String) -> Maybe<&2, Mailbox>:
  match xs:
    case a <> Nil{}:
      mailbox.one(a, raw)
    case _:
      None{}

def mailbox.bounded(ok: Bool, +raw: String) -> Maybe<&2, Mailbox>:
  match ok:
    case True{}:
      mailbox.list(M.addr_list(raw), raw)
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

def matches_sender.mailbox(m: Maybe<&2, Mailbox>, key: String) -> Bool:
  match m:
    case Some{Mailbox{n, address, d}}:
      String.eq(String.to_lower(address), key)
    case None{}:
      False{}

def matches_sender(hs: List<&2, M.Hdr>, key: String) -> Bool:
  matches_sender.mailbox(sender(values(hs, "from")), key)

def address_differs(m: Maybe<&2, Mailbox>, address: String) -> J.Json:
  match m:
    case Some{Mailbox{n, a, d}}:
      J.bool(Bool.not(String.eq(String.to_lower(a), String.to_lower(address))))
    case None{}:
      J.JNull{}

def reply_differs(xs: List<&2, String>, address: String) -> J.Json:
  match xs:
    case Nil{}:
      J.bool(False{})
    case _:
      address_differs(sender(xs), address)

def display_address_differs(xs: List<&2, String>, +a: String) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case +x <> t:
      (M.addr_ok(x) && Bool.not(String.eq(String.to_lower(M.addr_spec(x)), a))) ||
        display_address_differs(t, a)

def display_delimiters(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{+c, t}:
      SCon{Bool.pick(Char, M.char_in(c, "<>,;()"), ' ', c), display_delimiters(t)}

def display_words(s: String) -> List<&2, String>:
  String.split(display_delimiters(s), ' ')

def punycode_label(s: String) -> Bool:
  String.starts_with(s, "xn--")

def latin(+u: U32) -> Bool:
  C.between(u, 65, 90) || C.between(u, 97, 122) || C.between(u, 192, 214) ||
    C.between(u, 216, 246) || C.between(u, 248, 591) || C.between(u, 7680, 7935)

def mixed.go(s: String, +la: Bool, +gr: Bool, +cy: Bool) -> Bool:
  match s:
    case SNil{}:
      (la && gr) || (la && cy) || (gr && cy)
    case SCon{c, t}:
      +u = C.u(c)
      mixed.go(t, la || latin(u), gr || C.between(u, 880, 1023) || C.between(u, 7936, 8191),
        cy || C.between(u, 1024, 1327) || C.between(u, 11744, 11775) || C.between(u, 42560, 42655))

def mixed_label(s: String) -> Bool:
  mixed.go(s, False{}, False{}, False{})

def optional_bool(b: Maybe<&2, Bool>) -> J.Json:
  match b:
    case Some{x}:
      J.bool(x)
    case None{}:
      J.JNull{}

def addresses(m: Maybe<&2, Mailbox>, replies: List<&2, String>, a: Auth,
  first: Maybe<&2, Bool>) -> J.Json:
  match m:
    case None{}:
      J.obj([J.kv("display_name", J.JNull{}), J.kv("address", J.JNull{}),
        J.kv("domain", J.JNull{}), J.kv("auth", auth_json(a, "")),
        J.kv("reply_to_differs", J.JNull{}), J.kv("display_name_address_differs", J.JNull{}),
        J.kv("punycode_domain", J.JNull{}), J.kv("mixed_script_domain", J.JNull{}),
        J.kv("first_contact", J.JNull{})])
    case Some{Mailbox{+display, +address, +domain}}:
      +labels = M.header_split(domain, '.')
      J.obj([J.kv("display_name", J.str(display)), J.kv("address", J.str(address)),
        J.kv("domain", J.str(domain)), J.kv("auth", auth_json(a, domain)),
        J.kv("reply_to_differs", reply_differs(replies, address)),
        J.kv("display_name_address_differs", J.bool(display_address_differs(
          display_words(display), String.to_lower(address)))),
        J.kv("punycode_domain", J.bool(List.any(~&2, ~String, ~punycode_label, labels))),
        J.kv("mixed_script_domain", J.bool(List.any(~&2, ~String, ~mixed_label, labels))),
        J.kv("first_contact", optional_bool(first))])

def complete_head(empty: Bool, head: String) -> List<&2, M.Hdr>:
  match empty:
    case True{}:
      []
    case False{}:
      M.headers(head)

def from_message(raw: String) -> List<&2, M.Hdr>:
  +prefix = String.take(raw, 65536n)
  +head = M.head_of(M.split(prefix))
  complete_head(String.eq(prefix, head), head)

def json(+hs: List<&2, M.Hdr>, configured: String, first: Maybe<&2, Bool>) -> J.Json:
  addresses(sender(values(hs, "from")), values(hs, "reply-to"),
    auth(configured, hs), first)
