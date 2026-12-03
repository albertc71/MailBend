# IMAP commands as data, their wire form, and the parsing of server
# transcripts. The helper (native/mailbend-tls/) logs in and out; the
# commands here are everything in between.

import Base
import ./codec.bend as C

# The command model
# -----------------

type Flag is Data:
  FSeen{}
  FDeleted{}
  FDraft{}
  FFlagged{}
  FAnswered{}
  FColourBit0{}
  FColourBit1{}
  FColourBit2{}
  FKeyword{name: String}

# Apple Mail's flag colours: a 3-bit index over $MailFlagBit0..2, meaningful
# only while \Flagged is set.
type Colour is Data:
  ColRed{}
  ColOrange{}
  ColYellow{}
  ColGreen{}
  ColBlue{}
  ColPurple{}
  ColGrey{}

# Which of $MailFlagBit0..2 a colour sets.
type Bits is Data:
  Bits{b0: Bool, b1: Bool, b2: Bool}

# Search keys. Strings are matched by the server (substring, case-insensitive
# for ASCII); dates are IMAP dates such as "1-Feb-2026".
type Key is Data:
  KAll{}
  KFrom{s: String}
  KTo{s: String}
  KCc{s: String}
  KSubject{s: String}
  KBody{s: String}
  KText{s: String}
  KSince{d: String}
  KSentSince{d: String}
  KSentBefore{d: String}
  KOr{a: Key, b: Key}
  KAnd{a: Key, b: Key}
  KNot{k: Key}
  KBefore{d: String}
  KLarger{bytes: U32}
  KSmaller{bytes: U32}
  # Callers validate keyword values as IMAP atoms before building these keys.
  KKeyword{name: String}
  KUnkeyword{name: String}
  KYounger{seconds: U32}
  KOlder{seconds: U32}
  KSeen{}
  KUnseen{}
  KFlagged{}
  KUnflagged{}
  KAnswered{}
  KUnanswered{}
  KDraft{}
  KUndraft{}
  KUndeleted{}
  KHeader{name: String, value: String}
  KUidFrom{n: U32}
  KUidRange{first: U32, last: U32}
  KUids{uids: List<&2, U32>}

# Fetch items. None of them can set \Seen: message content is only ever
# fetched with BODY.PEEK, and BODYSTRUCTURE only describes the parts
# (RFC 3501 6.4.5).
type Item is Data:
  IUid{}
  IFlags{}
  IDate{}
  ISize{}
  IHeaders{}
  IAllHeaders{}
  ISenderHeaders{}
  IPreviewHeaders{}
  IPreviewSenderHeaders{}
  IPreviewText{}
  IContactHeaders{}
  IStructure{}
  IFull{max: U32}
  IPart{section: List<&2, U32>, max: U32}

type Capability is Data:
  CapListStatus{}
  CapCondstore{}
  CapSpecialUse{}
  CapQresync{}
  CapWithin{}
  CapWithoutWithin{}
  CapEsearch{}
  CapWithoutEsearch{}

type RefreshMode is Data:
  Qresync{}
  Condstore{}

type Cmd is Data:
  CCapability{}
  CGetQuotaRoot{mbox: String}
  CList{}
  CListRoles{}
  CStatus{mbox: String, modseq: Bool}
  CListStatus{modseq: Bool}
  CLsub{}
  CExamine{mbox: String}
  CSelect{mbox: String}
  CSelectCondstore{mbox: String}
  CSearch{keys: List<&2, Key>}
  CSearchUidSet{keys: List<&2, Key>}
  CFetch{uids: List<&2, U32>, items: List<&2, Item>}
  CStore{uids: List<&2, U32>, add: Bool, flag: Flag}
  CStoreConditional{uids: List<&2, U32>, modseq: String, add: Bool, flags: List<&2, Flag>}
  CCopy{uids: List<&2, U32>, dest: String}
  CMove{uids: List<&2, U32>, dest: String}
  CExpunge{uids: List<&2, U32>}
  CCreate{mbox: String}
  CRename{from: String, to: String}
  CSubscribe{mbox: String}
  CUnsubscribe{mbox: String}
  CAppend{mbox: String, flags: List<&2, Flag>, msg: String}
  CExpect{text: String}
  CExpectWord{word: String}
  CExpectCapabilities{required: List<&2, Capability>}
  CEnableQresync{}
  CExamineQresync{mbox: String, uidv: U32, modseq: String, uids: List<&2, U32>}
  CExamineCondstore{mbox: String}
  CFetchChanged{uids: List<&2, U32>, modseq: String}
  CExpectEnabledQresync{}
  CExpectModseqMailbox{uidv: U32}
  CExpectPermanentFlag{keyword: String}

# Effects
# -------

# What a command does to the account. Every command is named in `effect`,
# with no catch-all case, so a new command cannot be added without deciding
# how the laws see it.
type Effect is Data:
  ENone{}
  ESelect{}
  EMail{}
  ECopy{}
  EExpunge{}
  EFolder{}

# ENone: reads and expectations. ESelect: opens a mailbox read-write.
# EMail: flags, moves or appends messages. ECopy: adds copies. EExpunge:
# permanently removes messages. EFolder: creates, renames, subscribes or
# unsubscribes a folder.
def effect(c: Cmd) -> Effect:
  match c:
    case CCapability{}:
      ENone{}
    case CGetQuotaRoot{m}:
      ENone{}
    case CList{}:
      ENone{}
    case CListRoles{}:
      ENone{}
    case CStatus{m, modseq}:
      ENone{}
    case CListStatus{modseq}:
      ENone{}
    case CLsub{}:
      ENone{}
    case CExamine{m}:
      ENone{}
    case CSelect{m}:
      ESelect{}
    case CSelectCondstore{m}:
      ESelect{}
    case CSearch{k}:
      ENone{}
    case CSearchUidSet{k}:
      ENone{}
    case CFetch{u, i}:
      ENone{}
    case CStore{u, a, f}:
      EMail{}
    case CStoreConditional{u, q, a, fs}:
      EMail{}
    case CCopy{u, d}:
      ECopy{}
    case CMove{u, d}:
      EMail{}
    case CExpunge{u}:
      EExpunge{}
    case CCreate{m}:
      EFolder{}
    case CRename{a, b}:
      EFolder{}
    case CSubscribe{m}:
      EFolder{}
    case CUnsubscribe{m}:
      EFolder{}
    case CAppend{m, f, b}:
      EMail{}
    case CExpect{e}:
      ENone{}
    case CExpectWord{w}:
      ENone{}
    case CExpectCapabilities{required}:
      ENone{}
    case CEnableQresync{}:
      ENone{}
    case CExamineQresync{m, v, q, us}:
      ENone{}
    case CExamineCondstore{m}:
      ENone{}
    case CFetchChanged{us, q}:
      ENone{}
    case CExpectEnabledQresync{}:
      ENone{}
    case CExpectModseqMailbox{v}:
      ENone{}
    case CExpectPermanentFlag{_}:
      ENone{}

# Whether an effect can change the mailbox: EXAMINE, SEARCH and FETCH cannot.
def writes(e: Effect) -> Bool:
  match e:
    case ENone{}:
      False{}
    case ESelect{}:
      True{}
    case EMail{}:
      True{}
    case ECopy{}:
      True{}
    case EExpunge{}:
      True{}
    case EFolder{}:
      True{}

# The predicates below name every Effect, with no catch-all case, so a new
# kind of effect must be classified here too.

# Whether an effect adds, removes or flags messages.
def changes_mail(e: Effect) -> Bool:
  match e:
    case ENone{}:
      False{}
    case ESelect{}:
      False{}
    case EMail{}:
      True{}
    case ECopy{}:
      True{}
    case EExpunge{}:
      True{}
    case EFolder{}:
      False{}

# Whether an effect creates, renames, subscribes or unsubscribes a folder.
def changes_mailbox(e: Effect) -> Bool:
  match e:
    case ENone{}:
      False{}
    case ESelect{}:
      False{}
    case EMail{}:
      False{}
    case ECopy{}:
      False{}
    case EExpunge{}:
      False{}
    case EFolder{}:
      True{}

# Whether an effect permanently removes messages: only UID EXPUNGE does.
def destroys_mail(e: Effect) -> Bool:
  match e:
    case ENone{}:
      False{}
    case ESelect{}:
      False{}
    case EMail{}:
      False{}
    case ECopy{}:
      False{}
    case EExpunge{}:
      True{}
    case EFolder{}:
      False{}

# Whether an effect only adds copies of messages: UID COPY.
def copies_mail(e: Effect) -> Bool:
  match e:
    case ENone{}:
      False{}
    case ESelect{}:
      False{}
    case EMail{}:
      False{}
    case ECopy{}:
      True{}
    case EExpunge{}:
      False{}
    case EFolder{}:
      False{}

# Whether a command permanently removes messages (UID EXPUNGE).
def expunges(c: Cmd) -> Bool:
  destroys_mail(effect(c))

# Whether a command marks messages \Deleted.
def marks_deleted(c: Cmd) -> Bool:
  match c:
    case CStore{u, add, FDeleted{}}:
      add
    case _:
      False{}

def any_writes(cs: List<&2, Cmd>) -> Bool:
  match cs:
    case Nil{}:
      False{}
    case c <> t:
      writes(effect(c)) || any_writes(t)

def any_expunges(cs: List<&2, Cmd>) -> Bool:
  match cs:
    case Nil{}:
      False{}
    case c <> t:
      expunges(c) || any_expunges(t)

def any_marks_deleted(cs: List<&2, Cmd>) -> Bool:
  match cs:
    case Nil{}:
      False{}
    case c <> t:
      marks_deleted(c) || any_marks_deleted(t)

# Modified UTF-7 mailbox names (RFC 3501 5.1.3)
# ---------------------------------------------

# Encoding so far: the finished text and the pending run of non-ASCII text
# as UTF-16BE bytes, both reversed.
type Utf7Encoder is Data:
  Utf7Encoder{out: String, run: String}

# Decoding so far: the finished text and the pending base64, both reversed,
# and whether the input is inside a "&...-" run.
type Utf7Decoder is Data:
  Utf7Decoder{out: String, b64: String, shifted: Bool}

# The four UTF-16BE bytes of the surrogate pair for a code point past U+FFFF,
# given as `m`, its offset above U+10000 (20 bits).
def utf16be.pair(+m: U32) -> String:
  +hi = (55296 + (m >> 10n) : U32)
  +lo = (56320 + (m .&. 1023) : U32)
  SCon{C.chr((hi >> 8n : U32)), SCon{C.chr((hi .&. 255 : U32)),
    SCon{C.chr((lo >> 8n : U32)), SCon{C.chr((lo .&. 255 : U32)), SNil{}}}}}

def utf16be.if(bmp: Bool, +n: U32) -> String:
  match bmp:
    case True{}:
      SCon{C.chr((n >> 8n : U32)), SCon{C.chr((n .&. 255 : U32)), SNil{}}}
    case False{}:
      utf16be.pair((n - 65536 : U32))

# A code point as UTF-16BE bytes.
def utf16be(+n: U32) -> String:
  utf16be.if(U32.is_lt(n, 65536), n)

# `out` with the pending run, if any, closed as "&<base64>-".
def mutf7_encode.flush(out: String, run: String) -> String:
  match run:
    case SNil{}:
      out
    case SCon{h, t}:
      String.reverse("&" ++ C.b64_encode(String.reverse(run), True{}) ++ "-") ++ out

# A printable ASCII character, reversed: "&" is escaped as "&-".
def mutf7_encode.ascii(c: Char) -> String:
  match c:
    case '&':
      "-&"
    case _:
      SCon{c, SNil{}}

def mutf7_encode.if(
  printable: Bool,
  c: Char,
  out: String,
  run: String
) -> Utf7Encoder:
  match printable:
    case True{}:
      Utf7Encoder{mutf7_encode.ascii(c) ++ mutf7_encode.flush(out, run), ""}
    case False{}:
      Utf7Encoder{out, String.reverse(utf16be(C.u(c))) ++ run}

def mutf7_encode.step(+c: Char, st: Utf7Encoder) -> Utf7Encoder:
  Utf7Encoder{out, run} = st
  mutf7_encode.if(C.between(C.u(c), 32, 126), c, out, run)

def mutf7_encode.go(s: String, st: Utf7Encoder) -> Utf7Encoder:
  match s:
    case SNil{}:
      st
    case SCon{c, t}:
      mutf7_encode.go(t, mutf7_encode.step(c, st))

def mutf7_encode.fin(st: Utf7Encoder) -> String:
  Utf7Encoder{out, run} = st
  String.reverse(mutf7_encode.flush(out, run))

# Mailbox name to its modified UTF-7 wire form.
def mutf7_encode(name: String) -> String:
  mutf7_encode.fin(mutf7_encode.go(name, Utf7Encoder{"", ""}))

# UTF-16BE bytes to text; `hi` is a pending high surrogate or 0, `out` the
# reversed text so far. A trailing odd byte is dropped.
def utf16_decode(bytes: String, hi: U32, out: String) -> String:
  match bytes:
    case SCon{a, SCon{b, t}}:
      +n = ((C.u(a) << 8n) .|. C.u(b) : U32)
      utf16_decode(t, Bool.pick(U32, C.utf16_high(n), n, 0),
        C.utf16_unit(n, hi, out))
    case _:
      String.reverse(C.utf16_unpaired(hi, out))

# `out` with a closed "&...-" run: "&-" is a literal "&", anything else is
# base64 of UTF-16BE.
def mutf7_decode.close(b64: String, out: String) -> String:
  match b64:
    case SNil{}:
      SCon{'&', out}
    case SCon{h, t}:
      String.reverse(utf16_decode(C.b64_decode(String.reverse(b64)), 0, "")) ++
        out

def mutf7_decode.shifted(c: Char, out: String, b64: String) -> Utf7Decoder:
  match c:
    case '-':
      Utf7Decoder{mutf7_decode.close(b64, out), "", False{}}
    case _:
      Utf7Decoder{out, SCon{c, b64}, True{}}

def mutf7_decode.plain(c: Char, out: String, b64: String) -> Utf7Decoder:
  match c:
    case '&':
      Utf7Decoder{out, "", True{}}
    case _:
      Utf7Decoder{SCon{c, out}, b64, False{}}

def mutf7_decode.step(c: Char, st: Utf7Decoder) -> Utf7Decoder:
  match st:
    case Utf7Decoder{out, b64, True{}}:
      mutf7_decode.shifted(c, out, b64)
    case Utf7Decoder{out, b64, False{}}:
      mutf7_decode.plain(c, out, b64)

def mutf7_decode.go(s: String, st: Utf7Decoder) -> Utf7Decoder:
  match s:
    case SNil{}:
      st
    case SCon{c, t}:
      mutf7_decode.go(t, mutf7_decode.step(c, st))

# The decoded text; an unterminated run is dropped.
def mutf7_decode.fin(st: Utf7Decoder) -> String:
  Utf7Decoder{out, _, _} = st
  String.reverse(out)

# Modified UTF-7 wire form to the mailbox name.
def mutf7_decode(s: String) -> String:
  mutf7_decode.fin(mutf7_decode.go(s, Utf7Decoder{"", "", False{}}))

# Rendering
# ---------

def crlf() -> String:
  "\r\n"

def astring.if(plain: Bool, +s: String) -> String:
  match plain:
    case True{}:
      C.quoted(s)
    case False{}:
      "{" ++ U32.show(C.utf8_len(s)) ++ "}" ++ crlf() ++ s

# An IMAP string: quoted when it is printable ASCII, else a literal
# ({bytes} CRLF then the UTF-8 bytes; the command continues after it).
def astring(+s: String) -> String:
  astring.if(C.is_plain(s), s)

def mailbox(name: String) -> String:
  astring(mutf7_encode(name))

def uid_set(uids: List<&2, U32>) -> String:
  match uids:
    case Nil{}:
      ""
    case u <> Nil{}:
      U32.show(u)
    case u <> t:
      U32.show(u) ++ "," ++ uid_set(t)

def atom_char(+c: Char) -> Bool:
  C.between(C.u(c), 33, 126) && Bool.not(String.contains("(){%*\"\\]", SCon{c, SNil{}}))

def atom_text(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{c, t}:
      atom_char(c) && atom_text(t)

def atom_word(+s: String) -> Bool:
  Bool.not(String.is_empty(s)) && atom_text(s)

def flag_name(f: Flag) -> String:
  match f:
    case FSeen{}:
      "\\Seen"
    case FDeleted{}:
      "\\Deleted"
    case FDraft{}:
      "\\Draft"
    case FFlagged{}:
      "\\Flagged"
    case FAnswered{}:
      "\\Answered"
    case FColourBit0{}:
      "$MailFlagBit0"
    case FColourBit1{}:
      "$MailFlagBit1"
    case FColourBit2{}:
      "$MailFlagBit2"
    case FKeyword{name}:
      name

def colour_name(c: Colour) -> String:
  match c:
    case ColRed{}:
      "red"
    case ColOrange{}:
      "orange"
    case ColYellow{}:
      "yellow"
    case ColGreen{}:
      "green"
    case ColBlue{}:
      "blue"
    case ColPurple{}:
      "purple"
    case ColGrey{}:
      "grey"

def colours() -> List<&2, Colour>:
  [ColRed{}, ColOrange{}, ColYellow{}, ColGreen{}, ColBlue{}, ColPurple{}, ColGrey{}]

def colour_names.go(cs: List<&2, Colour>) -> List<&2, String>:
  match cs:
    case Nil{}:
      []
    case c <> t:
      colour_name(c) <> colour_names.go(t)

def colour_names() -> List<&2, String>:
  colour_names.go(colours())

# Walks all seven colours, keeping the match in `found`: a fold is simpler
# than an early-stop `.if` helper.
def colour_from_name.go(
  cs: List<&2, Colour>,
  +n: String,
  found: Maybe<&2, Colour>
) -> Maybe<&2, Colour>:
  match cs:
    case Nil{}:
      found
    case +c <> t:
      colour_from_name.go(t, n,
        Bool.pick(Maybe<&2, Colour>, String.eq(colour_name(c), n), Some{c}, found))

def colour_from_name(n: String) -> Maybe<&2, Colour>:
  colour_from_name.go(colours(), n, None{})

# The index is Bit0 x 1 + Bit1 x 2 + Bit2 x 4, with red 0 and grey 6.
def colour_bits(c: Colour) -> Bits:
  match c:
    case ColRed{}:
      Bits{False{}, False{}, False{}}
    case ColOrange{}:
      Bits{True{}, False{}, False{}}
    case ColYellow{}:
      Bits{False{}, True{}, False{}}
    case ColGreen{}:
      Bits{True{}, True{}, False{}}
    case ColBlue{}:
      Bits{False{}, False{}, True{}}
    case ColPurple{}:
      Bits{True{}, False{}, True{}}
    case ColGrey{}:
      Bits{False{}, True{}, True{}}

def flag_list(fs: List<&2, Flag>) -> String:
  match fs:
    case Nil{}:
      ""
    case f <> Nil{}:
      flag_name(f)
    case f <> t:
      flag_name(f) ++ " " ++ flag_list(t)

def key_str(k: Key) -> String:
  match k:
    case KAll{}:
      "ALL"
    case KFrom{s}:
      "FROM " ++ astring(s)
    case KTo{s}:
      "TO " ++ astring(s)
    case KCc{s}:
      "CC " ++ astring(s)
    case KSubject{s}:
      "SUBJECT " ++ astring(s)
    case KBody{s}:
      "BODY " ++ astring(s)
    case KText{s}:
      "TEXT " ++ astring(s)
    case KSince{d}:
      "SINCE " ++ d
    case KSentSince{d}:
      "SENTSINCE " ++ d
    case KSentBefore{d}:
      "SENTBEFORE " ++ d
    case KOr{a, b}:
      "OR " ++ key_str(a) ++ " " ++ key_str(b)
    case KAnd{a, b}:
      "(" ++ key_str(a) ++ " " ++ key_str(b) ++ ")"
    case KNot{inner}:
      "NOT " ++ key_str(inner)
    case KBefore{d}:
      "BEFORE " ++ d
    case KLarger{n}:
      "LARGER " ++ U32.show(n)
    case KSmaller{n}:
      "SMALLER " ++ U32.show(n)
    case KKeyword{s}:
      "KEYWORD " ++ s
    case KUnkeyword{s}:
      "UNKEYWORD " ++ s
    case KYounger{n}:
      "YOUNGER " ++ U32.show(n)
    case KOlder{n}:
      "OLDER " ++ U32.show(n)
    case KSeen{}:
      "SEEN"
    case KUnseen{}:
      "UNSEEN"
    case KFlagged{}:
      "FLAGGED"
    case KUnflagged{}:
      "UNFLAGGED"
    case KAnswered{}:
      "ANSWERED"
    case KUnanswered{}:
      "UNANSWERED"
    case KDraft{}:
      "DRAFT"
    case KUndraft{}:
      "UNDRAFT"
    case KUndeleted{}:
      "UNDELETED"
    case KHeader{n, v}:
      "HEADER " ++ astring(n) ++ " " ++ astring(v)
    case KUidFrom{n}:
      "UID " ++ U32.show(n) ++ ":*"
    case KUidRange{first, last}:
      "UID " ++ U32.show(first) ++ ":" ++ U32.show(last)
    case KUids{us}:
      "UID " ++ uid_set(us)

# Whether a key's strings are all printable ASCII.
def key_plain(k: Key) -> Bool:
  match k:
    case KOr{a, b}:
      key_plain(a) && key_plain(b)
    case KAnd{a, b}:
      key_plain(a) && key_plain(b)
    case KNot{k}:
      key_plain(k)
    case KFrom{s}:
      C.is_plain(s)
    case KTo{s}:
      C.is_plain(s)
    case KCc{s}:
      C.is_plain(s)
    case KSubject{s}:
      C.is_plain(s)
    case KBody{s}:
      C.is_plain(s)
    case KText{s}:
      C.is_plain(s)
    case KHeader{n, v}:
      C.is_plain(n) && C.is_plain(v)
    case _:
      True{}

def keys_str(ks: List<&2, Key>) -> String:
  match ks:
    case Nil{}:
      ""
    case k <> Nil{}:
      key_str(k)
    case k <> t:
      key_str(k) ++ " " ++ keys_str(t)

# The SEARCH criteria: ALL when there are none, and CHARSET UTF-8 when a
# string is not printable ASCII.
def search_args(+ks: List<&2, Key>) -> String:
  match ks:
    case Nil{}:
      "ALL"
    case h <> t:
      Bool.pick(String, List.all(~&2, ~Key, ~key_plain, ks), "", "CHARSET UTF-8 ") ++
        keys_str(ks)

# The header fields fetched for message summaries, and the list and
# auto-reply fields Jev may see.
def header_fields() -> String:
  "FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO REFERENCES LIST-ID " ++
    "LIST-UNSUBSCRIBE LIST-UNSUBSCRIBE-POST AUTO-SUBMITTED PRECEDENCE"

def sender_header_fields() -> String:
  header_fields() ++ " RECEIVED AUTHENTICATION-RESULTS"

def preview_fields() -> String:
  header_fields() ++ " CONTENT-TYPE CONTENT-TRANSFER-ENCODING CONTENT-DISPOSITION"

def preview_sender_fields() -> String:
  preview_fields() ++ " RECEIVED AUTHENTICATION-RESULTS"

# Numeric components cannot inject IMAP syntax.
def section_str(xs: List<&2, U32>) -> String:
  match xs:
    case Nil{}:
      ""
    case n <> Nil{}:
      U32.show(n)
    case n <> t:
      U32.show(n) ++ "." ++ section_str(t)

def item_str(i: Item) -> String:
  match i:
    case IUid{}:
      "UID"
    case IFlags{}:
      "FLAGS"
    case IDate{}:
      "INTERNALDATE"
    case ISize{}:
      "RFC822.SIZE"
    case IHeaders{}:
      "BODY.PEEK[HEADER.FIELDS (" ++ header_fields() ++ ")]"
    case IAllHeaders{}:
      "BODY.PEEK[HEADER]"
    case ISenderHeaders{}:
      "BODY.PEEK[HEADER.FIELDS (" ++ sender_header_fields() ++ ")]"
    case IPreviewHeaders{}:
      "BODY.PEEK[HEADER.FIELDS (" ++ preview_fields() ++ ")]"
    case IPreviewSenderHeaders{}:
      "BODY.PEEK[HEADER.FIELDS (" ++ preview_sender_fields() ++ ")]"
    case IPreviewText{}:
      "BODY.PEEK[TEXT]<0.4096>"
    case IContactHeaders{}:
      "BODY.PEEK[HEADER.FIELDS (FROM TO CC BCC)]<0.4097>"
    case IStructure{}:
      "BODYSTRUCTURE"
    case IFull{max}:
      "BODY.PEEK[]<0." ++ U32.show(max) ++ ">"
    case IPart{section, max}:
      "BODY.PEEK[" ++ section_str(section) ++ "]<0." ++ U32.show(max) ++ ">"

def items_str(xs: List<&2, Item>) -> String:
  match xs:
    case Nil{}:
      ""
    case i <> Nil{}:
      item_str(i)
    case i <> t:
      item_str(i) ++ " " ++ items_str(t)

def store_op(add: Bool) -> String:
  Bool.pick(String, add, "+FLAGS.SILENT (", "-FLAGS.SILENT (")

# An APPEND up to its message: the mailbox and the flags.
def append_head(m: String, fs: List<&2, Flag>) -> String:
  "APPEND " ++ mailbox(m) ++ " (" ++ flag_list(fs) ++ ") "

# The wire form of one command, without tag and CRLF.
def capability_name(c: Capability) -> String:
  match c:
    case CapListStatus{}:
      "LIST-STATUS"
    case CapCondstore{}:
      "CONDSTORE"
    case CapSpecialUse{}:
      "SPECIAL-USE"
    case CapQresync{}:
      "QRESYNC"
    case CapWithin{}:
      "WITHIN"
    case CapWithoutWithin{}:
      "!WITHIN"
    case CapEsearch{}:
      "ESEARCH"
    case CapWithoutEsearch{}:
      "!ESEARCH"

def capability_names(cs: List<&2, Capability>) -> String:
  match cs:
    case Nil{}:
      ""
    case c <> Nil{}:
      capability_name(c)
    case c <> t:
      capability_name(c) ++ " " ++ capability_names(t)

def status_items(modseq: Bool) -> String:
  "MESSAGES UNSEEN UIDNEXT UIDVALIDITY" ++
    Bool.pick(String, modseq, " HIGHESTMODSEQ", "")

def modseq_wire(+s: String) -> String:
  Bool.pick(String, C.all_digits(s), s, "0")

def cmd_str(+c: Cmd) -> String:
  match c:
    case CCapability{}:
      "CAPABILITY"
    case CGetQuotaRoot{m}:
      "GETQUOTAROOT " ++ mailbox(m)
    case CList{}:
      "LIST \"\" \"*\""
    case CListRoles{}:
      "LIST \"\" \"*\" RETURN (SPECIAL-USE)"
    case CStatus{m, modseq}:
      "STATUS " ++ mailbox(m) ++ " (" ++ status_items(modseq) ++ ")"
    case CListStatus{modseq}:
      "LIST \"\" \"*\" RETURN (STATUS (" ++ status_items(modseq) ++ "))"
    case CLsub{}:
      "LSUB \"\" \"*\""
    case CExamine{m}:
      "EXAMINE " ++ mailbox(m)
    case CSelect{m}:
      "SELECT " ++ mailbox(m)
    case CSelectCondstore{folder}:
      "SELECT " ++ mailbox(folder) ++ " (CONDSTORE)"
    case CSearch{ks}:
      "UID SEARCH " ++ search_args(ks)
    case CSearchUidSet{ks}:
      "UID SEARCH RETURN (ALL COUNT) " ++ search_args(ks)
    case CFetch{us, xs}:
      "UID FETCH " ++ uid_set(us) ++ " (" ++ items_str(xs) ++ ")"
    case CStore{us, add, f}:
      "UID STORE " ++ uid_set(us) ++ " " ++ store_op(add) ++ flag_name(f) ++ ")"
    case CStoreConditional{uids, q, add, fs}:
      "UID STORE " ++ uid_set(uids) ++ " (UNCHANGEDSINCE " ++ modseq_wire(q) ++ ")" ++
        Bool.pick(String, add, " +FLAGS (", " -FLAGS (") ++ flag_list(fs) ++ ")"
    case CCopy{us, d}:
      "UID COPY " ++ uid_set(us) ++ " " ++ mailbox(d)
    case CMove{us, d}:
      "UID MOVE " ++ uid_set(us) ++ " " ++ mailbox(d)
    case CExpunge{us}:
      "UID EXPUNGE " ++ uid_set(us)
    case CCreate{m}:
      "CREATE " ++ mailbox(m)
    case CRename{a, b}:
      "RENAME " ++ mailbox(a) ++ " " ++ mailbox(b)
    case CSubscribe{m}:
      "SUBSCRIBE " ++ mailbox(m)
    case CUnsubscribe{m}:
      "UNSUBSCRIBE " ++ mailbox(m)
    case CAppend{m, fs, msg}:
      append_head(m, fs) ++ "{" ++ U32.show(C.utf8_len(msg)) ++ "}" ++ crlf() ++ msg
    case CExpect{e}:
      e
    case CExpectWord{w}:
      w
    case CExpectCapabilities{required}:
      capability_names(required)
    case CEnableQresync{}:
      "ENABLE QRESYNC"
    case CExamineQresync{m, v, q, us}:
      "EXAMINE " ++ mailbox(m) ++ " (QRESYNC (" ++ U32.show(v) ++ " " ++ modseq_wire(q) ++
        " " ++ uid_set(us) ++ "))"
    case CExamineCondstore{m}:
      "EXAMINE " ++ mailbox(m) ++ " (CONDSTORE)"
    case CFetchChanged{us, q}:
      "UID FETCH " ++ uid_set(us) ++ " (FLAGS) (CHANGEDSINCE " ++ modseq_wire(q) ++ ")"
    case CExpectEnabledQresync{}:
      "QRESYNC"
    case CExpectModseqMailbox{v}:
      U32.show(v)
    case CExpectPermanentFlag{keyword}:
      keyword

# Scripts
# -------

def tag(n: U32) -> String:
  "a" ++ U32.show(n)

# The conditional capability probe gets its own tag. SELECT and SEARCH
# keep their ordinary tags and refusal text.
def mutation_start(plan: List<&2, Cmd>) -> U32:
  match plan:
    case CCapability{} <> CExpectCapabilities{CapCondstore{} <> Nil{}} <> CSelectCondstore{_} <> _:
      0
    case _:
      1

# An expectation is not a command: the helper checks it against the
# previous command's untagged replies, so it takes no tag.
def is_expect(c: Cmd) -> Bool:
  match c:
    case CExpect{e}:
      True{}
    case CExpectWord{w}:
      True{}
    case CExpectCapabilities{required}:
      True{}
    case CExpectEnabledQresync{}:
      True{}
    case CExpectModseqMailbox{v}:
      True{}
    case CExpectPermanentFlag{_}:
      True{}
    case _:
      False{}

# The tag after command `c`, given that `n` is the next free one.
def next_tag(c: Cmd, +n: U32) -> U32:
  Bool.pick(U32, is_expect(c), n, (n + 1 : U32))

# One script line: a tagged command, or an expectation after its keyword.
def script.line(c: Cmd, n: U32) -> String:
  match c:
    case CExpect{e}:
      "=EXPECT " ++ e
    case CExpectWord{w}:
      "=EXPECT-WORD " ++ w
    case CExpectCapabilities{required}:
      "=EXPECT-CAPABILITIES " ++ capability_names(required)
    case CExpectEnabledQresync{}:
      "=EXPECT-ENABLED QRESYNC"
    case CExpectModseqMailbox{v}:
      "=EXPECT-MODSEQ-MAILBOX " ++ U32.show(v)
    case CExpectPermanentFlag{keyword}:
      "=EXPECT-PERMANENTFLAG " ++ keyword
    case _:
      tag(n) ++ " " ++ cmd_str(c)

def script.go(cs: List<&2, Cmd>, +n: U32) -> String:
  match cs:
    case Nil{}:
      ""
    case +c <> t:
      script.line(c, n) ++ crlf() ++ script.go(t, next_tag(c, n))

def script(cs: List<&2, Cmd>) -> String:
  script.go(cs, 1)

def limit_sensitive(c: Cmd) -> Bool:
  match c:
    case CSearch{keys}:
      True{}
    case CFetch{uids, items}:
      True{}
    case CStore{uids, add, flag}:
      True{}
    case CCopy{uids, folder}:
      True{}
    case CMove{uids, folder}:
      True{}
    case CExpunge{uids}:
      True{}
    case _:
      False{}

def mutation_script.line(c: Cmd, n: U32, observe_store: Bool) -> String:
  match c observe_store:
    case CStore{us, add, f} True{}:
      tag(n) ++ " UID STORE " ++ uid_set(us) ++
        Bool.pick(String, add, " +FLAGS (", " -FLAGS (") ++ flag_name(f) ++ ")"
    case _ _:
      script.line(c, n)

def mutation_script.stop(c: Cmd) -> String:
  match c:
    case CStoreConditional{_, _, _, _}:
      "=EXPECT-NO-CODE MESSAGELIMIT MODIFIED" ++ crlf()
    case other:
      Bool.pick(String, limit_sensitive(other), "=EXPECT-NO-CODE MESSAGELIMIT" ++ crlf(), "")

def mutation_script.go(cs: List<&2, Cmd>, +n: U32, +observe_store: Bool) -> String:
  match cs:
    case Nil{}:
      ""
    case +c <> t:
      mutation_script.line(c, n, observe_store) ++ crlf() ++ mutation_script.stop(c) ++
        mutation_script.go(t, next_tag(c, n), observe_store)

def mutation_script(cs: List<&2, Cmd>) -> String:
  mutation_script.go(cs, 1, False{})

# A dry run's view of a plan: the script, one line per command, except that
# an APPEND shows the size of its message instead of the message.
def preview.line(c: Cmd, n: U32) -> String:
  match c:
    case CAppend{m, fs, msg}:
      tag(n) ++ " " ++ append_head(m, fs) ++ C.size_note(C.utf8_len(msg))
    case _:
      script.line(c, n)

def preview.go(cs: List<&2, Cmd>, +n: U32) -> List<&2, String>:
  match cs:
    case Nil{}:
      []
    case +c <> t:
      preview.line(c, n) <> preview.go(t, next_tag(c, n))

def preview(cs: List<&2, Cmd>) -> List<&2, String>:
  preview.go(cs, 1)

def change_preview(cs: List<&2, Cmd>, +n: U32, +compact: Bool) -> List<&2, String>:
  match cs:
    case Nil{}:
      []
    case +c <> t:
      mutation_script.line(c, n, compact) <> change_preview(t, next_tag(c, n), compact)

# How many commands of a script carry a tag (expectations carry none).
def tag_count(cs: List<&2, Cmd>) -> U32:
  match cs:
    case Nil{}:
      0
    case c <> t:
      (Bool.pick(U32, is_expect(c), 0, 1) + tag_count(t) : U32)

# How many commands of a script are UNSUBSCRIBEs.
def unsubscribe_count(cs: List<&2, Cmd>) -> U32:
  match cs:
    case Nil{}:
      0
    case CUnsubscribe{m} <> t:
      (1 + unsubscribe_count(t) : U32)
    case c <> t:
      unsubscribe_count(t)

# The tag number script() gives the first UID COPY, from tag `n` on; 0 when
# the script has none.
def copy_tag(cs: List<&2, Cmd>, n: U32) -> U32:
  match cs:
    case Nil{}:
      0
    case CCopy{u, d} <> t:
      n
    case c <> t:
      copy_tag(t, next_tag(c, n))

# Dates
# -----

def imap_date.if(ok: Bool, y: String, m: U32, d: U32) -> Maybe<&2, String>:
  match ok:
    case True{}:
      Some{U32.show(d) ++ "-" ++ C.month_name(m) ++ "-" ++ y}
    case False{}:
      None{}

# The date when the year has four digits, the month is 1-12 and the day 1-31.
def imap_date.check(+y: String, +m: U32, +d: U32) -> Maybe<&2, String>:
  ok = C.between(m, 1, 12) && C.between(d, 1, 31) &&
    Nat.is_eq(String.length(y), 4n) && C.all_digits(y)
  imap_date.if(ok, y, m, d)

def imap_date.nums(
  y: String,
  m: Maybe<&2, U32>,
  d: Maybe<&2, U32>
) -> Maybe<&2, String>:
  match m d:
    case Some{mm} Some{dd}:
      imap_date.check(y, mm, dd)
    case _ _:
      None{}

def imap_date.parts(ps: List<&2, String>) -> Maybe<&2, String>:
  match ps:
    case y <> m <> d <> Nil{}:
      imap_date.nums(y, U32.read(m), U32.read(d))
    case _:
      None{}

# "2026-02-01" to the IMAP date "1-Feb-2026".
def imap_date(iso: String) -> Maybe<&2, String>:
  imap_date.parts(String.split(iso, '-'))

# A number of a date, 0 when it does not read.
def date_num(s: String) -> U32:
  Maybe.default(&2, U32, U32.read(s), 0)

# The number of the month abbreviated `name` (upper case), from month `k`
# down to 1; 0 when none is. Each step is one short comparison.
def month_number.go(+k: Nat, +name: String) -> U32:
  match k:
    case 0n:
      0
    case 1n+p:
      +m = (U32.from_nat(p) + 1 : U32)
      Bool.pick(U32, String.eq(String.to_upper(C.month_name(m)), name), m,
        month_number.go(p, name))

# The number of the month abbreviated `name` in any case (IMAP strings are
# case-insensitive, RFC 3501 9); 0 when it is no month.
def month_number(name: String) -> U32:
  month_number.go(12n, String.to_upper(name))

# A "+hhmm" or "-hhmm" zone's offset in seconds.
def zone_seconds(hhmm: String) -> U32:
  +n = date_num(hhmm)
  ((n / 100) * 3600 + (n % 100) * 60 : U32)

# Local seconds in `zone` as seconds in UTC.
def utc(local: U32, zone: String) -> U32:
  match zone:
    case SCon{'+', t}:
      (local - zone_seconds(t) : U32)
    case SCon{'-', t}:
      (local + zone_seconds(t) : U32)
    case _:
      local

# The seconds in UTC of a date's day ("dd-Mon-yyyy"), time ("hh:mm:ss") and
# zone, split into their fields; 0 when the month does not read, which
# days_from_civil would take for the December before.
def civil_seconds(
  dmy: List<&2, String>, hms: List<&2, String>, zone: String
) -> U32:
  match dmy hms:
    case d <> mon <> y <> Nil{} h <> mi <> s <> Nil{}:
      +m = month_number(mon)
      days = C.days_from_civil(date_num(y), m, date_num(d))
      Bool.pick(U32, U32.is_zero(m), 0,
        utc((days * 86400 + date_num(h) * 3600 + date_num(mi) * 60 + date_num(s) : U32),
          zone))
    case _ _:
      0

def internal_seconds.put(ps: List<&2, String>) -> U32:
  match ps:
    case dmy <> hms <> zone <> Nil{}:
      civil_seconds(String.split(dmy, '-'), String.split(hms, ':'), zone)
    case _:
      0

# An INTERNALDATE ("dd-Mon-yyyy hh:mm:ss +zzzz", RFC 3501) in seconds since
# the epoch, so that dates in different zones compare; 0 when it does not
# read. The server sets it, unlike the Date header, which the sender writes.
def internal_seconds(date: String) -> U32:
  internal_seconds.put(String.split(String.trim(date), ' '))

# Transcript framing
# ------------------

# One logical response line. Each literal in it is replaced by lit_mark()
# in `text`, and its bytes are in `lits`, in order.
type RLine is Data:
  RLine{text: String, lits: List<&2, String>}

# The size N of a "{N}" literal announcement and the reversed line before it.
type LitHit is Data:
  LitHit{n: U32, rest: String}
  LitNone{}

# The framer: the current line (reversed), its literals so far, the finished
# lines, the bytes left in an open literal, and whether the current line is
# untagged ("* ..."): only those carry literals, exactly as in the helper.
type Framer is Data:
  Framer{
    line: String,
    lits: List<&2, String>,
    lines: List<&2, RLine>,
    left: U32,
    lit: String,
    star: Bool
  }

# A private-use character: it cannot occur in the transcript, whose
# characters are all bytes (0..255).
def lit_mark() -> Char:
  C.chr(57344)

# Reads "{N}" backwards off a reversed line that ended in "{N}\r\n": digits
# come least significant first. `more` is false once a non-digit was read,
# which ends the scan early; `any` says a digit was read.
def lit_scan(r: String, more: Bool, acc: U32, +mul: U32, any: Bool) -> LitHit:
  match r more:
    case SCon{'{', t} True{}:
      Bool.pick(LitHit, any, LitHit{acc, t}, LitNone{})
    case SCon{+c, t} True{}:
      lit_scan(t, Char.is_digit(c), (acc + (C.u(c) - 48) * mul : U32),
        (mul * 10 : U32), True{})
    case _ _:
      LitNone{}

# The literal announced at the end of a reversed line, if any.
def lit_len(rev: String) -> LitHit:
  match rev:
    case SCon{'\n', SCon{'\r', SCon{'}', t}}}:
      lit_scan(t, True{}, 0, 1, False{})
    case _:
      LitNone{}

# The literal an ended line announces: only untagged lines carry them.
def lit_of(star: Bool, rev: String) -> LitHit:
  match star:
    case True{}:
      lit_len(rev)
    case False{}:
      LitNone{}

def strip_crlf(rev: String) -> String:
  match rev:
    case SCon{'\n', SCon{'\r', t}}:
      t
    case SCon{'\n', t}:
      t
    case _:
      rev

def frame.lit_start(
  empty: Bool,
  n: U32,
  line: String,
  lits: List<&2, String>,
  lines: List<&2, RLine>
) -> Framer:
  match empty:
    case True{}:
      Framer{line, "" <> lits, lines, 0, "", True{}}
    case False{}:
      Framer{line, lits, lines, n, "", True{}}

def frame.line_end(
  hit: LitHit,
  line: String,
  lits: List<&2, String>,
  lines: List<&2, RLine>
) -> Framer:
  match hit:
    case LitHit{+n, rest}:
      frame.lit_start(U32.is_zero(n), n, SCon{lit_mark(), rest}, lits, lines)
    case LitNone{}:
      Framer{"", [],
        RLine{String.reverse(strip_crlf(line)), List.reverse(&2, String, lits)} <> lines,
        0, "", False{}}

def frame.text(
  +c: Char,
  +line: String,
  lits: List<&2, String>,
  lines: List<&2, RLine>,
  star: Bool
) -> Framer:
  match c:
    case '\n':
      +rev = {SCon{c, line} : String}
      frame.line_end(lit_of(star, rev), rev, lits, lines)
    case _:
      first = String.is_empty(line)
      Framer{SCon{c, line}, lits, lines, 0, "",
        Bool.pick(Bool, first, Char.is_eq(c, '*'), star)}

def frame.lit(
  last: Bool,
  c: Char,
  line: String,
  lits: List<&2, String>,
  lines: List<&2, RLine>,
  left: U32,
  lit: String
) -> Framer:
  match last:
    case True{}:
      Framer{line, String.reverse(SCon{c, lit}) <> lits, lines, 0, "", True{}}
    case False{}:
      Framer{line, lits, lines, (left - 1 : U32), SCon{c, lit}, True{}}

# One byte: line text, or the next byte of an open literal.
def frame.byte(
  text: Bool,
  c: Char,
  line: String,
  lits: List<&2, String>,
  lines: List<&2, RLine>,
  +left: U32,
  lit: String,
  star: Bool
) -> Framer:
  match text:
    case True{}:
      frame.text(c, line, lits, lines, star)
    case False{}:
      frame.lit(U32.is_eq(left, 1), c, line, lits, lines, left, lit)

def frame.step(c: Char, f: Framer) -> Framer:
  Framer{line, lits, lines, +left, lit, star} = f
  frame.byte(U32.is_zero(left), c, line, lits, lines, left, lit, star)

def frame.go(s: String, f: Framer) -> Framer:
  match s:
    case SNil{}:
      f
    case SCon{c, t}:
      frame.go(t, frame.step(c, f))

# The finished lines, with an unterminated last line kept.
def frame.last(
  line: String,
  lits: List<&2, String>,
  lines: List<&2, RLine>
) -> List<&2, RLine>:
  match line:
    case SNil{}:
      List.reverse(&2, RLine, lines)
    case SCon{h, t}:
      List.reverse(&2, RLine,
        RLine{String.reverse(line), List.reverse(&2, String, lits)} <> lines)

def frame.fin(f: Framer) -> List<&2, RLine>:
  Framer{line, lits, lines, _, _, _} = f
  frame.last(line, lits, lines)

# Splits a transcript into response lines, keeping literals exact.
def frame(transcript: String) -> List<&2, RLine>:
  frame.fin(frame.go(transcript, Framer{"", [], [], 0, "", False{}}))

# Tokens
# ------

# A response value: an atom, a quoted or literal string, NIL, or a list.
type Value is Data:
  VAtom{s: String}
  VStr{s: String}
  VNil{}
  VList{items: List<&2, Value>}

# What the tokenizer is inside: nothing, an atom (with its "[...]" nesting
# depth), a quoted string, or a quoted string right after a backslash. Each
# accumulator is reversed.
type TokenMode is Data:
  TPlain{}
  TAtom{acc: String, depth: U32}
  TQuoted{acc: String}
  TEscaped{acc: String}

# The tokenizer: its mode, the open lists (innermost first, each reversed)
# and the literals still to be placed.
type Tokenizer is Data:
  Tokenizer{
    mode: TokenMode,
    stack: List<&2, List<&2, Value>>,
    lits: List<&2, String>
  }

def tokens.push(
  v: Value,
  stack: List<&2, List<&2, Value>>
) -> List<&2, List<&2, Value>>:
  match stack:
    case top <> rest:
      (v <> top) <> rest
    case Nil{}:
      [[v]]

def tokens.close(
  stack: List<&2, List<&2, Value>>
) -> List<&2, List<&2, Value>>:
  match stack:
    case top <> up <> rest:
      (VList{List.reverse(&2, Value, top)} <> up) <> rest
    case _:
      stack

def tokens.atom_value(+s: String) -> Value:
  Bool.pick(Value, String.eq(String.to_upper(s), "NIL"), VNil{}, VAtom{s})

def tokens.atom_end(
  acc: String,
  stack: List<&2, List<&2, Value>>
) -> List<&2, List<&2, Value>>:
  tokens.push(tokens.atom_value(String.reverse(acc)), stack)

# Places the next literal; a missing one reads as "".
def tokens.literal(
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match lits:
    case l <> rest:
      Tokenizer{TPlain{}, tokens.push(VStr{l}, stack), rest}
    case Nil{}:
      Tokenizer{TPlain{}, tokens.push(VStr{""}, stack), []}

def tokens.atom_start(
  mark: Bool,
  c: Char,
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match mark:
    case True{}:
      tokens.literal(stack, lits)
    case False{}:
      Tokenizer{TAtom{SCon{c, SNil{}}, 0}, stack, lits}

def tokens.plain(
  +c: Char,
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match c:
    case ' ':
      Tokenizer{TPlain{}, stack, lits}
    case '(':
      Tokenizer{TPlain{}, [] <> stack, lits}
    case ')':
      Tokenizer{TPlain{}, tokens.close(stack), lits}
    case '"':
      Tokenizer{TQuoted{""}, stack, lits}
    case _:
      tokens.atom_start(Char.is_eq(c, lit_mark()), c, stack, lits)

# A character of an atom outside "[...]": a space or parenthesis ends it.
def tokens.atom_top(
  c: Char,
  acc: String,
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match c:
    case ' ':
      Tokenizer{TPlain{}, tokens.atom_end(acc, stack), lits}
    case '(':
      Tokenizer{TPlain{}, [] <> tokens.atom_end(acc, stack), lits}
    case ')':
      Tokenizer{TPlain{}, tokens.close(tokens.atom_end(acc, stack)), lits}
    case _:
      Tokenizer{TAtom{SCon{c, acc}, 0}, stack, lits}

def tokens.atom_char(
  top: Bool,
  c: Char,
  acc: String,
  depth: U32,
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match top:
    case True{}:
      tokens.atom_top(c, acc, stack, lits)
    case False{}:
      Tokenizer{TAtom{SCon{c, acc}, depth}, stack, lits}

# Only a section name in the FETCH item list can contain bracketed syntax.
# An opening bracket in a FLAGS atom is part of the keyword.
def tokens.section_start(acc: String, stack: List<&2, List<&2, Value>>) -> Bool:
  match stack:
    case _ <> (VAtom{fetch} <> VAtom{_} <> Nil{}) <> Nil{}:
      String.eq(String.to_upper(String.take(fetch, 6n)), "FETCH") &&
        C.is_in(String.to_upper(String.reverse(String.take(acc, 12n))),
          ["BODY", "BODY.PEEK", "BINARY", "BINARY.PEEK", "BINARY.SIZE"])
    case _:
      False{}

def tokens.atom_open(
  +acc: String, +depth: U32, +stack: List<&2, List<&2, Value>>, lits: List<&2, String>
) -> Tokenizer:
  nested = Bool.not(U32.is_zero(depth)) || tokens.section_start(acc, stack)
  Tokenizer{TAtom{SCon{'[', acc}, (depth + Bool.pick(U32, nested, 1, 0) : U32)}, stack, lits}

def tokens.atom(
  +c: Char,
  acc: String,
  +depth: U32,
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match c:
    case '[':
      tokens.atom_open(acc, depth, stack, lits)
    case ']':
      up = Bool.pick(U32, U32.is_zero(depth), 0, (depth - 1 : U32))
      Tokenizer{TAtom{SCon{c, acc}, up}, stack, lits}
    case _:
      tokens.atom_char(U32.is_zero(depth), c, acc, depth, stack, lits)

def tokens.quoted(
  c: Char,
  acc: String,
  stack: List<&2, List<&2, Value>>,
  lits: List<&2, String>
) -> Tokenizer:
  match c:
    case '"':
      Tokenizer{TPlain{}, tokens.push(VStr{String.reverse(acc)}, stack), lits}
    case '\\':
      Tokenizer{TEscaped{acc}, stack, lits}
    case _:
      Tokenizer{TQuoted{SCon{c, acc}}, stack, lits}

def tokens.step(c: Char, t: Tokenizer) -> Tokenizer:
  match t:
    case Tokenizer{TPlain{}, stack, lits}:
      tokens.plain(c, stack, lits)
    case Tokenizer{TAtom{acc, depth}, stack, lits}:
      tokens.atom(c, acc, depth, stack, lits)
    case Tokenizer{TQuoted{acc}, stack, lits}:
      tokens.quoted(c, acc, stack, lits)
    case Tokenizer{TEscaped{acc}, stack, lits}:
      Tokenizer{TQuoted{SCon{c, acc}}, stack, lits}

def tokens.go(s: String, t: Tokenizer) -> Tokenizer:
  match s:
    case SNil{}:
      t
    case SCon{c, r}:
      tokens.go(r, tokens.step(c, t))

# Closes every open list: `done` is the finished inner list, in order.
def tokens.flatten.go(
  rest: List<&2, List<&2, Value>>,
  done: List<&2, Value>
) -> List<&2, Value>:
  match rest:
    case Nil{}:
      done
    case up <> r:
      tokens.flatten.go(r, List.reverse(&2, Value, VList{done} <> up))

def tokens.flatten(stack: List<&2, List<&2, Value>>) -> List<&2, Value>:
  match stack:
    case Nil{}:
      []
    case top <> rest:
      tokens.flatten.go(rest, List.reverse(&2, Value, top))

# The values once the text ends: an open atom or quoted string is kept.
def tokens.fin(t: Tokenizer) -> List<&2, Value>:
  match t:
    case Tokenizer{TAtom{acc, depth}, stack, lits}:
      tokens.flatten(tokens.atom_end(acc, stack))
    case Tokenizer{TQuoted{acc}, stack, lits}:
      tokens.flatten(tokens.push(VStr{String.reverse(acc)}, stack))
    case Tokenizer{m, stack, lits}:
      tokens.flatten(stack)

# The values of a response text, with its literals put back in place.
def tokens(text: String, lits: List<&2, String>) -> List<&2, Value>:
  tokens.fin(tokens.go(text, Tokenizer{TPlain{}, [[]], lits}))

# The text of an atom or string; "" for NIL and lists.
def Value.text(v: Value) -> String:
  match v:
    case VAtom{s}:
      s
    case VStr{s}:
      s
    case VNil{}:
      ""
    case VList{xs}:
      ""

def Value.texts(vs: List<&2, Value>) -> List<&2, String>:
  match vs:
    case Nil{}:
      []
    case v <> t:
      Value.text(v) <> Value.texts(t)

def Value.atoms(xs: List<&2, String>) -> List<&2, Value>:
  match xs:
    case Nil{}:
      []
    case x <> rest:
      VAtom{x} <> Value.atoms(rest)

# Response lines
# --------------

def upper_starts(s: String, p: String) -> Bool:
  String.starts_with(String.to_upper(s), p)

# The text after the first space, or "".
def after_space(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{' ', t}:
      t
    case SCon{c, t}:
      after_space(t)

def before_space(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{' ', t}:
      ""
    case SCon{c, t}:
      SCon{c, before_space(t)}

def code_ends(suffix: String) -> Bool:
  match suffix:
    case SCon{']', SNil{}}:
      True{}
    case SCon{']', SCon{' ', rest}}:
      True{}
    case _:
      False{}

def code_body(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{']', t}:
      ""
    case SCon{c, t}:
      SCon{c, code_body(t)}

# Whether the status starts an apparent code of this name, even if malformed.
# Callers use this to reject suspect evidence without accepting its value.
def mentions_code(status: String, name: String) -> Bool:
  match status:
    case SCon{'[', t}:
      String.eq(String.to_upper(code_body(before_space(t))), name)
    case _:
      False{}

# The terminated response code at the start of a status text, or "".
def resp_code(s: String) -> String:
  match s:
    case SCon{'[', +t}:
      +body = code_body(t)
      Bool.pick(String, code_ends(String.drop(t, String.length(body))), body, "")
    case _:
      ""

# `hit` says the line before `lines`, whose text is `last`, was accepted:
# the walk stops there instead of reading the rest of the transcript.
def first_line.go(
  ~is_hit: String -> String -> Bool,
  lines: List<&2, RLine>,
  +key: String,
  last: String,
  hit: Bool
) -> Maybe<&2, String>:
  match lines hit:
    case _ True{}:
      Some{last}
    case Nil{} False{}:
      None{}
    case RLine{+text, lits} <> t False{}:
      first_line.go(~is_hit, t, key, text, is_hit(text, key))

# The text of the first line that `is_hit(text, key)` accepts.
def first_line(
  ~is_hit: String -> String -> Bool,
  lines: List<&2, RLine>,
  key: String
) -> Maybe<&2, String>:
  first_line.go(~is_hit, lines, key, "", False{})

# The first line that starts with `p`, or "".
def line_starting(lines: List<&2, RLine>, p: String) -> String:
  Maybe.default(&2, String, first_line(~String.starts_with, lines, p), "")

def caps.line(hit: Bool, text: String) -> List<&2, String>:
  match hit:
    case True{}:
      String.split(String.to_upper(String.drop(text, 13n)), ' ')
    case False{}:
      []

# Capabilities announced by "* CAPABILITY " (13 characters) lines,
# upper-cased.
def caps(lines: List<&2, RLine>) -> List<&2, String>:
  match lines:
    case Nil{}:
      []
    case RLine{+text, l} <> t:
      List.append(&2, String, caps.line(upper_starts(text, "* CAPABILITY "), text),
        caps(t))

def has_cap(cs: List<&2, String>, name: String) -> Bool:
  List.contains(~String, ~String.eq, cs, name)

# Folders
# -------

type Folder is Data:
  Folder{name: String, delim: String, attrs: List<&2, String>}

def folder_of(vs: List<&2, Value>) -> List<&2, Folder>:
  match vs:
    case VList{attrs} <> d <> n <> Nil{}:
      [Folder{mutf7_decode(Value.text(n)), Value.text(d), Value.texts(attrs)}]
    case _:
      []

def listed.line(
  is_list: Bool,
  text: String,
  lits: List<&2, String>
) -> List<&2, Folder>:
  match is_list:
    case True{}:
      folder_of(tokens(String.drop(text, 7n), lits))
    case False{}:
      []

# Mailboxes from the untagged lines that start with `prefix` ("* LIST " or
# "* LSUB ", both 7 characters long).
def listed(+prefix: String, lines: List<&2, RLine>) -> List<&2, Folder>:
  match lines:
    case Nil{}:
      []
    case RLine{+text, lits} <> t:
      List.append(&2, Folder, listed.line(upper_starts(text, prefix), text, lits),
        listed(prefix, t))

# Mailboxes from "* LIST" lines.
def folders(lines: List<&2, RLine>) -> List<&2, Folder>:
  listed("* LIST ", lines)

# The subscribed mailboxes, from "* LSUB" lines.
def subscribed(lines: List<&2, RLine>) -> List<&2, Folder>:
  listed("* LSUB ", lines)

def has_attr.go(attrs: List<&2, String>, +want: String) -> Bool:
  match attrs:
    case Nil{}:
      False{}
    case attr <> rest:
      String.eq(String.to_lower(attr), want) || has_attr.go(rest, want)

# Whether folder attributes or message flags include `a`, in any case.
def has_attr(attrs: List<&2, String>, a: String) -> Bool:
  has_attr.go(attrs, String.to_lower(a))

# Whether two mailbox names are the same mailbox: only INBOX is matched in
# any case, as IMAP requires (other names may differ only in case, e.g.
# trash and Trash).
def same_name.if(exact: Bool, a: String, b: String) -> Bool:
  match exact:
    case True{}:
      True{}
    case False{}:
      String.eq(String.to_upper(a), "INBOX") && String.eq(String.to_upper(b), "INBOX")

def same_name(+a: String, +b: String) -> Bool:
  same_name.if(String.eq(a, b), a, b)

# The mailbox with exactly this name, as same_name() compares them.
def named(fs: List<&2, Folder>, +want: String) -> Maybe<&2, String>:
  match fs:
    case Nil{}:
      None{}
    case Folder{+name, d, a} <> t:
      Bool.pick(Maybe<&2, String>, same_name(name, want), Some{name},
        named(t, want))

# Status and data responses
# -------------------------

def nums.put(m: Maybe<&2, U32>, rest: List<&2, U32>) -> List<&2, U32>:
  match m:
    case Some{n}:
      n <> rest
    case None{}:
      rest

# The words that are numbers, as numbers.
def nums(ws: List<&2, String>) -> List<&2, U32>:
  match ws:
    case Nil{}:
      []
    case w <> t:
      nums.put(U32.read(w), nums(t))

def search_uids.line(hit: Bool, text: String) -> List<&2, U32>:
  match hit:
    case True{}:
      nums(String.split(String.drop(text, 8n), ' '))
    case False{}:
      []

# UIDs from "* SEARCH" (8 characters) lines.
def search_uids(lines: List<&2, RLine>) -> List<&2, U32>:
  match lines:
    case Nil{}:
      []
    case RLine{+text, l} <> t:
      List.append(&2, U32, search_uids.line(upper_starts(text, "* SEARCH"), text),
        search_uids(t))

def ok_code.value(code: String) -> Maybe<&2, String>:
  match code:
    case SNil{}:
      None{}
    case SCon{c, t}:
      Some{after_space(SCon{c, t})}

# The raw value of the first "* OK [NAME value]" response code.
def ok_code_text(lines: List<&2, RLine>, name: String) -> Maybe<&2, String>:
  do Maybe<&2, String>:
    line : String <- first_line(~upper_starts, lines, "* OK [" ++ name ++ " ")
    ok_code.value(resp_code(String.drop(line, 5n)))

# The number of a "* OK [NAME n]" response code, e.g. UIDVALIDITY.
def ok_code(lines: List<&2, RLine>, name: String) -> Maybe<&2, U32>:
  Maybe.bind(&2, String, U32, ok_code_text(lines, name), U32.read)

# Fetched messages
# ----------------

# Keep parsed FLAGS values so a bare NIL and a quoted "NIL" stay distinct.
# The structure is the response's BODYSTRUCTURE, or NIL when absent.
type Msg is Data:
  Msg{
    uid: U32,
    flags: List<&2, Value>,
    date: String,
    size: U32,
    headers: String,
    body: String,
    structure: Value
  }

# The Msg field a FETCH item with a non-list value sets, if any.
type Field is Data:
  FieldUid{}
  FieldDate{}
  FieldSize{}
  FieldHeaders{}
  FieldBody{}
  FieldNone{}

def msg_empty() -> Msg:
  Msg{0, [], "", 0, "", "", VNil{}}

# The field an upper-cased item name sets. Every branch is a constant, so
# Bool.pick building all of them costs nothing.
def field_of(+k: String) -> Field:
  Bool.pick(Field, String.eq(k, "UID"), FieldUid{},
    Bool.pick(Field, String.eq(k, "INTERNALDATE"), FieldDate{},
      Bool.pick(Field, String.eq(k, "RFC822.SIZE"), FieldSize{},
        Bool.pick(Field, String.starts_with(k, "BODY[HEADER"), FieldHeaders{},
          Bool.pick(Field, String.starts_with(k, "BODY[]"), FieldBody{},
            FieldNone{})))))

# Sets a field from an item's text; a number that does not read is 0.
def msg_scalar(f: Field, s: String, m: Msg) -> Msg:
  match f m:
    case FieldUid{} Msg{_, flags, date, size, headers, body, st}:
      Msg{Maybe.default(&2, U32, U32.read(s), 0), flags, date, size, headers, body, st}
    case FieldDate{} Msg{uid, flags, _, size, headers, body, st}:
      Msg{uid, flags, s, size, headers, body, st}
    case FieldSize{} Msg{uid, flags, date, _, headers, body, st}:
      Msg{uid, flags, date, Maybe.default(&2, U32, U32.read(s), 0), headers, body, st}
    case FieldHeaders{} Msg{uid, flags, date, size, _, body, st}:
      Msg{uid, flags, date, size, s, body, st}
    case FieldBody{} Msg{uid, flags, date, size, headers, _, st}:
      Msg{uid, flags, date, size, headers, s, st}
    case FieldNone{} _:
      m

# FLAGS keywords are atoms, including a bare NIL.
def fetch_keywords(vs: List<&2, Value>) -> List<&2, String>:
  match vs:
    case Nil{}:
      []
    case VNil{} <> rest:
      "NIL" <> fetch_keywords(rest)
    case VAtom{+word} <> rest:
      List.filter.put(String, word, fetch_keywords(rest), Bool.not(String.starts_with(word, "\\")))
    case _ <> rest:
      fetch_keywords(rest)

# Sets the field a list value names: FLAGS, or the BODYSTRUCTURE list
# `whole` whose items are `xs`. Any other list sets nothing.
def msg_list(
  is_flags: Bool,
  is_structure: Bool,
  xs: List<&2, Value>,
  whole: Value,
  m: Msg
) -> Msg:
  match is_flags is_structure m:
    case True{} _ Msg{uid, _, date, size, headers, body, st}:
      Msg{uid, xs, date, size, headers, body, st}
    case False{} True{} Msg{uid, flags, date, size, headers, body, _}:
      Msg{uid, flags, date, size, headers, body, whole}
    case False{} False{} _:
      m

# Sets the field one FETCH item names.
def msg_set(m: Msg, k: String, v: Value) -> Msg:
  match v:
    case VList{+xs}:
      +key = String.to_upper(k)
      msg_list(String.eq(key, "FLAGS"), String.eq(key, "BODYSTRUCTURE"), xs, VList{xs}, m)
    case _:
      msg_scalar(field_of(String.to_upper(k)), Value.text(v), m)

def msg_pairs(vs: List<&2, Value>, m: Msg) -> Msg:
  match vs:
    case VAtom{k} <> v <> rest:
      msg_pairs(rest, msg_set(m, k, v))
    case _:
      m

# Whether a FETCH response's items name `key` (upper case).
def has_item(vs: List<&2, Value>, +key: String) -> Bool:
  match vs:
    case VAtom{k} <> v <> rest:
      String.eq(String.to_upper(k), key) || has_item(rest, key)
    case _:
      False{}

def msg_of.if(keep: Bool, items: List<&2, Value>) -> List<&2, Msg>:
  match keep:
    case True{}:
      [msg_pairs(items, msg_empty())]
    case False{}:
      []

type FetchMode is Data:
  FetchAny{}
  FetchFlags{}
  FetchPrefix{max: U32}

def prefix_body.string(v: Value) -> Bool:
  match v:
    case VStr{_}:
      True{}
    case _:
      False{}

# Exactly one whole-body item, starting at the requested origin.
def prefix_body(items: List<&2, Value>, +seen: Bool, +valid: Bool) -> Bool:
  match items:
    case VAtom{k} <> v <> t:
      +key = String.to_upper(k)
      +body = String.starts_with(key, "BODY[]")
      prefix_body(t, seen || body, valid && (Bool.not(body) ||
        (Bool.not(seen) && String.eq(key, "BODY[]<0>") && prefix_body.string(v))))
    case _:
      seen && valid

def prefix_msg(+m: Msg, +max: U32, origin_ok: Bool) -> List<&2, Msg>:
  Msg{_, _, _, +size, _, body, _} = m
  want = Bool.pick(U32, U32.is_le(size, max), size, max)
  Bool.pick(List<&2, Msg>, origin_ok && U32.is_eq(C.byte_len(body), want), [m], [])

def msg_of.items(+items: List<&2, Value>, mode: FetchMode) -> List<&2, Msg>:
  match mode:
    case FetchAny{}:
      msg_of.if(True{}, items)
    case FetchFlags{}:
      msg_of.if(has_item(items, "FLAGS"), items)
    case FetchPrefix{max}:
      prefix_msg(msg_pairs(items, msg_empty()), max, prefix_body(items, False{}, True{}))

def msg_of(vs: List<&2, Value>, mode: FetchMode) -> List<&2, Msg>:
  match vs:
    case n <> VAtom{f} <> VList{items} <> Nil{}:
      msg_of.items(items, mode)
    case _:
      []

def fetches.line(
  is_fetch: Bool,
  text: String,
  lits: List<&2, String>,
  mode: FetchMode
) -> List<&2, Msg>:
  match is_fetch:
    case True{}:
      msg_of(tokens(String.drop(text, 2n), lits), mode)
    case False{}:
      []

def before_paren(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{'(', t}:
      "("
    case SCon{c, t}:
      SCon{c, before_paren(t)}

# Messages from FETCH lines, filtered according to the requested data.
def fetches(lines: List<&2, RLine>, +mode: FetchMode) -> List<&2, Msg>:
  match lines:
    case Nil{}:
      []
    case RLine{+text, lits} <> t:
      is_fetch = String.starts_with(text, "* ") &&
        String.contains(String.to_upper(before_paren(text)), " FETCH ")
      List.append(&2, Msg, fetches.line(is_fetch, text, lits, mode), fetches(t, mode))

# Messages from "* <n> FETCH (...)" lines.
def fetched(lines: List<&2, RLine>) -> List<&2, Msg>:
  fetches(lines, FetchAny{})

# Messages from the FETCH lines that carry FLAGS. A line without UID names
# only a sequence number, so its message has UID 0, which no request has.
def flag_fetches(lines: List<&2, RLine>) -> List<&2, Msg>:
  fetches(lines, FetchFlags{})

# Whole-message prefix replies that cover exactly the requested byte window.
def prefix_fetches(lines: List<&2, RLine>, max: U32) -> List<&2, Msg>:
  fetches(lines, FetchPrefix{max})

# Body structure
# --------------

# One single part of a BODYSTRUCTURE, as the Content-Type and
# Content-Disposition values it describes (parameter values quoted), so the
# MIME code reads it like a part's own header fields.
type BodyPart is Data:
  BodyPart{ct: String, cd: String, parameters_valid: Bool}

# Where a BODYSTRUCTURE walk stands: the parts still to read, depth first,
# and the single parts found (reversed); or a malformed structure.
type Walk is Data:
  Walking{todo: List<&2, Value>, found: List<&2, BodyPart>}
  WalkBad{}

# Item `n` of a list, or NIL.
def nth(vs: List<&2, Value>, n: Nat) -> Value:
  Maybe.default(&2, Value, List.get(&2, Value, vs, n), VNil{})

def param_pair_valid(k: Value, v: Value) -> Bool:
  match k v:
    case VStr{name} VStr{_}:
      C.mime_token(name)
    case _ _:
      False{}

# Keep the rendered metadata for existing readers, along with its validity.
type BodyParameters is Data:
  BodyParameters{text: String, valid: Bool}

def parameters_valid(p: BodyParameters) -> Bool:
  BodyParameters{_, valid} = p
  valid

def param_pairs.prepend(+k: Value, +v: Value, remaining: BodyParameters) -> BodyParameters:
  BodyParameters{rest, valid} = remaining
  BodyParameters{"; " ++ Value.text(k) ++ "=" ++ C.quoted(Value.text(v)) ++ rest,
    valid && param_pair_valid(k, v)}

def param_pairs(vs: List<&2, Value>) -> BodyParameters:
  match vs:
    case k <> v <> t:
      param_pairs.prepend(k, v, param_pairs(t))
    case Nil{}:
      BodyParameters{"", True{}}
    case _:
      BodyParameters{"", False{}}

# The parameters of a "(key value ...)" list; none for NIL.
def params_text(v: Value) -> BodyParameters:
  match v:
    case VNil{}:
      BodyParameters{"", True{}}
    case VList{Nil{}}:
      BodyParameters{"", False{}}
    case VList{xs}:
      param_pairs(xs)
    case _:
      BodyParameters{"", False{}}

# A body disposition, "(type (params))", as a header value; "" for NIL.
def disposition_text.params(kind: String, valid_kind: Bool, parsed: BodyParameters) -> BodyParameters:
  BodyParameters{text, valid} = parsed
  BodyParameters{kind ++ text, valid_kind && valid}

def disposition_text(v: Value) -> BodyParameters:
  match v:
    case VNil{}:
      BodyParameters{"", True{}}
    case VList{VStr{+kind} <> params <> Nil{}}:
      disposition_text.params(kind, C.mime_token(kind), params_text(params))
    case VList{+xs}:
      disposition_text.params(Value.text(nth(xs, 0n)), False{}, params_text(nth(xs, 1n)))
    case _:
      BodyParameters{"", False{}}

# Where a single part's disposition is (RFC 3501 7.4.2): after the line
# count of a text part, after the envelope, body and line count of a
# message/rfc822 part, else after the seven basic fields and the MD5.
def disposition_at(+mime: String) -> Nat:
  Bool.pick(Nat, String.starts_with(mime, "text/"), 9n,
    Bool.pick(Nat, String.eq(mime, "message/rfc822"), 11n, 8n))

def single_part.fields(mime: String, ct_params: BodyParameters, disposition: BodyParameters)
  -> Maybe<&2, BodyPart>:
  BodyParameters{params, valid_type} = ct_params
  BodyParameters{cd, valid_disposition} = disposition
  Some{BodyPart{mime ++ params, cd, valid_type && valid_disposition}}

def single_part.if(ok: Bool, +mime: String, +xs: List<&2, Value>) -> Maybe<&2, BodyPart>:
  match ok:
    case True{}:
      single_part.fields(mime, params_text(nth(xs, 2n)),
        disposition_text(nth(xs, disposition_at(mime))))
    case False{}:
      None{}

# A single part from its fields; None when its type or subtype is missing.
def single_part(+xs: List<&2, Value>) -> Maybe<&2, BodyPart>:
  +typ = String.to_lower(Value.text(nth(xs, 0n)))
  +sub = String.to_lower(Value.text(nth(xs, 1n)))
  ok = Bool.not(String.is_empty(typ) || String.is_empty(sub))
  single_part.if(ok, typ ++ "/" ++ sub, xs)

# The leading lists of a multipart's fields: its parts (the subtype and any
# extension data follow them).
def subparts(xs: List<&2, Value>) -> List<&2, Value>:
  match xs:
    case VList{ys} <> t:
      VList{ys} <> subparts(t)
    case _:
      []

def is_multipart(xs: List<&2, Value>) -> Bool:
  match xs:
    case VList{ys} <> t:
      True{}
    case _:
      False{}

def body_parts.put(
  m: Maybe<&2, BodyPart>,
  todo: List<&2, Value>,
  found: List<&2, BodyPart>
) -> Walk:
  match m:
    case Some{p}:
      Walking{todo, p <> found}
    case None{}:
      WalkBad{}

def body_parts.if(
  multi: Bool,
  xs: List<&2, Value>,
  todo: List<&2, Value>,
  found: List<&2, BodyPart>
) -> Walk:
  match multi:
    case True{}:
      Walking{List.append(&2, Value, subparts(xs), todo), found}
    case False{}:
      body_parts.put(single_part(xs), todo, found)

# One part read: a multipart puts its parts first in line; anything but a
# list is malformed.
def body_parts.step(v: Value, todo: List<&2, Value>, found: List<&2, BodyPart>) -> Walk:
  match v:
    case VList{+xs}:
      body_parts.if(is_multipart(xs), xs, todo, found)
    case _:
      WalkBad{}

# `fuel` bounds the parts read: a server could nest them without end.
def body_parts.go(fuel: Nat, w: Walk) -> Maybe<&2, List<&2, BodyPart>>:
  match fuel w:
    case _ WalkBad{}:
      None{}
    case _ Walking{Nil{}, found}:
      Some{List.reverse(&2, BodyPart, found)}
    case 0n _:
      None{}
    case 1n+f Walking{v <> todo, found}:
      body_parts.go(f, body_parts.step(v, todo, found))

# The single parts of a BODYSTRUCTURE, in order; None when it is missing
# (NIL), malformed or has more than 128 parts and levels.
def body_parts(structure: Value) -> Maybe<&2, List<&2, BodyPart>>:
  body_parts.go(128n, Walking{[structure], []})

# Tagged replies
# --------------

# The untagged reply that pins a folder's UIDVALIDITY after SELECT.
def uidv_line(v: U32) -> String:
  "* OK [UIDVALIDITY " ++ U32.show(v) ++ "]"

# The tagged status of command n: "OK", "NO", "BAD", or "" if it never ran.
def status(lines: List<&2, RLine>, n: U32) -> String:
  String.to_upper(before_space(after_space(line_starting(lines, tag(n) ++ " "))))

# The status text (after OK/NO/BAD) of command n.
def status_text(lines: List<&2, RLine>, n: U32) -> String:
  after_space(after_space(line_starting(lines, tag(n) ++ " ")))

# Whether a tagged status is a refusal.
def is_refusal(+st: String) -> Bool:
  String.eq(st, "NO") || String.eq(st, "BAD")

# Whether a line is a tagged refusal.
def is_failure(+text: String) -> Bool:
  String.starts_with(text, "a") &&
    is_refusal(String.to_upper(before_space(after_space(text))))

# Whether command n was refused (NO or BAD).
def refused(lines: List<&2, RLine>, n: U32) -> Bool:
  is_refusal(status(lines, n))

# The first rejected command's status line, or "" when every command ran.
def first_failure(lines: List<&2, RLine>) -> String:
  Maybe.default(&2, String,
    first_line(~(text => key => is_failure(text)), lines, ""), "")

# The lines after the first that starts with `p` (none if no line does).
# `hit` says the line before `lines` did, which ends the walk.
def after_line(lines: List<&2, RLine>, +p: String, hit: Bool) -> List<&2, RLine>:
  match lines hit:
    case Nil{} _:
      []
    case l <> t True{}:
      l <> t
    case RLine{text, lits} <> t False{}:
      after_line(t, p, String.starts_with(text, p))

# The untagged ("* ") lines before the first that starts with `p`. `hit`
# says the line before `lines` did, which ends the walk.
def untagged_until(
  lines: List<&2, RLine>,
  +p: String,
  hit: Bool
) -> List<&2, RLine>:
  match lines hit:
    case Nil{} _:
      []
    case l <> t True{}:
      []
    case RLine{+text, lits} <> t False{}:
      List.filter.put(RLine, RLine{text, lits},
        untagged_until(t, p, String.starts_with(text, p)),
        String.starts_with(text, "* "))

# The untagged replies to command n: the "* " lines after command n-1's
# tagged reply (from the start, for the first command) and before n's own
# (or the end, if n got none). The helper runs one command at a time, so no
# other command's replies fall in between.
def replies(lines: List<&2, RLine>, +n: U32) -> List<&2, RLine>:
  from = after_line(lines, tag((n - 1 : U32)) ++ " ", U32.is_eq(n, 1))
  untagged_until(from, tag(n) ++ " ", False{})

type CopyUid is Data:
  CopyUid{uidvalidity: U32, sources: List<&2, U32>, destinations: List<&2, U32>}

def copyuid_sorted(xs: List<&2, U32>) -> List<&2, U32>:
  List.sort(~U32, ~U32.is_le, xs)

def copyuid_lists_equal(xs: List<&2, U32>, ys: List<&2, U32>) -> Bool:
  match xs ys:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      U32.is_eq(x, y) && copyuid_lists_equal(xt, yt)
    case _ _:
      False{}

def copyuid_sources_match(copy: CopyUid, moved: List<&2, U32>) -> Bool:
  CopyUid{uidv, src, dst} = copy
  copyuid_lists_equal(copyuid_sorted(src), copyuid_sorted(moved))

def checked_copyuid.if(match_sources: Bool, copy: CopyUid) -> Maybe<&2, CopyUid>:
  Bool.pick(Maybe<&2, CopyUid>, match_sources, Some{copy}, None{})

def checked_copyuid(+copy: CopyUid, moved: List<&2, U32>) -> Maybe<&2, CopyUid>:
  checked_copyuid.if(copyuid_sources_match(copy, moved), copy)

def listed_flags(vs: List<&2, Value>) -> List<&2, String>:
  match vs:
    case VList{xs} <> rest:
      Value.texts(xs)
    case _:
      []

# The flags of a "* OK [PERMANENTFLAGS (...)]" reply: the flags the client
# can change for good (RFC 3501 7.1). None when there is no such reply.
def permanent_flags(lines: List<&2, RLine>) -> Maybe<&2, List<&2, String>>:
  Maybe.map(&2, String, List<&2, String>, v => listed_flags(tokens(v, [])),
    ok_code_text(lines, "PERMANENTFLAGS"))

# Storage quota
# -------------

type Storage is Data:
  StorageUnknown{}
  StorageKnown{used_kib: U32, limit_kib: U32, percent: U32}

# Quota strings need a strict lexer. The general IMAP tokenizer deliberately
# recovers incomplete lists and strings, which cannot establish usage.
type QuotaMode is Data:
  QSpace{}
  QAtom{}
  QQuoted{}
  QEscaped{}
  QEnd{}

type QuotaLex is Data:
  QuotaLex{mode: QuotaMode, depth: U32, left: U32, valid: Bool}

def quota_space(mode: QuotaMode) -> Bool:
  match mode:
    case QSpace{}:
      True{}
    case _:
      False{}

def quota_atom_mode(mode: QuotaMode) -> Bool:
  match mode:
    case QSpace{}:
      True{}
    case QAtom{}:
      True{}
    case _:
      False{}

def quota_finished(mode: QuotaMode) -> Bool:
  match mode:
    case QQuoted{}:
      False{}
    case QEscaped{}:
      False{}
    case _:
      True{}

def quota_atom(+c: Char) -> Bool:
  C.between(C.u(c), 33, 126) &&
    Bool.not(String.contains("(){}%*\"\\[]", SCon{c, SNil{}}))

def quota_lex.step(c: Char, q: QuotaLex) -> QuotaLex:
  match c q:
    case +c QuotaLex{QQuoted{}, depth, left, valid}:
      QuotaLex{Bool.pick(QuotaMode, Char.is_eq(c, '"'), QEnd{},
        Bool.pick(QuotaMode, Char.is_eq(c, '\\'), QEscaped{}, QQuoted{})), depth, left,
        valid && C.between(C.u(c), 32, 126)}
    case +c QuotaLex{QEscaped{}, depth, left, valid}:
      QuotaLex{QQuoted{}, depth, left,
        valid && (Char.is_eq(c, '"') || Char.is_eq(c, '\\'))}
    case ' ' QuotaLex{mode, depth, left, valid}:
      QuotaLex{QSpace{}, depth, left, valid}
    case '(' QuotaLex{mode, +depth, left, valid}:
      QuotaLex{QSpace{}, (depth + 1 : U32), left,
        valid && quota_space(mode) && U32.is_zero(depth)}
    case ')' QuotaLex{mode, +depth, left, valid}:
      QuotaLex{QEnd{}, (depth - 1 : U32), left, valid && Bool.not(U32.is_zero(depth))}
    case '"' QuotaLex{mode, depth, left, valid}:
      QuotaLex{QQuoted{}, depth, left, valid && quota_space(mode)}
    case +c QuotaLex{+mode, depth, +left, valid}:
      +literal = Char.is_eq(c, lit_mark())
      QuotaLex{Bool.pick(QuotaMode, literal, QEnd{}, QAtom{}), depth,
        Bool.pick(U32, literal, (left - 1 : U32), left),
        valid && Bool.pick(Bool, literal, quota_space(mode) && U32.is_gt(left, 0),
          quota_atom_mode(mode) && quota_atom(c))}

def quota_lex.go(s: String, q: QuotaLex) -> Bool:
  match s q:
    case SNil{} QuotaLex{mode, depth, left, valid}:
      valid && U32.is_zero(depth) && U32.is_zero(left) && quota_finished(mode)
    case SCon{c, t} q:
      quota_lex.go(t, quota_lex.step(c, q))

def quota_tokens.if(valid: Bool, text: String, lits: List<&2, String>)
  -> Maybe<&2, List<&2, Value>>:
  match valid:
    case True{}:
      Some{tokens(text, lits)}
    case False{}:
      None{}

def quota_text_bounded(s: String, fuel: U32) -> Bool:
  match s fuel:
    case SNil{} _:
      True{}
    case SCon{c, t} 0:
      False{}
    case SCon{c, t} fuel:
      Bool.not(U32.is_zero(C.u(c))) && quota_text_bounded(t, (fuel - 1 : U32))

def quota_literals_bounded(xs: List<&2, String>, fuel: U32) -> Bool:
  match xs fuel:
    case Nil{} _:
      True{}
    case s <> t 0:
      False{}
    case s <> t fuel:
      quota_text_bounded(s, 4096) && quota_literals_bounded(t, (fuel - 1 : U32))

def quota_tokens.bounded(ok: Bool, +text: String, +lits: List<&2, String>)
  -> Maybe<&2, List<&2, Value>>:
  match ok:
    case False{}:
      None{}
    case True{}:
      quota_tokens.if(quota_lex.go(text,
        QuotaLex{QSpace{}, 0, U32.from_nat(List.length(&2, String, lits)), True{}}), text, lits)

def quota_tokens(+text: String, +lits: List<&2, String>) -> Maybe<&2, List<&2, Value>>:
  quota_tokens.bounded(quota_text_bounded(text, 4096) &&
    quota_literals_bounded(lits, 16), text, lits)

def quota_string(v: Value) -> Maybe<&2, String>:
  match v:
    case VAtom{s}:
      Some{s}
    case VStr{s}:
      Some{s}
    case _:
      None{}

def quota_number.go(s: String, +n: U32, valid: Bool) -> Maybe<&2, U32>:
  match s valid:
    case SNil{} True{}:
      Some{n}
    case SCon{+c, t} True{}:
      +digit = (C.u(c) - 48 : U32)
      quota_number.go(t, (n * 10 + digit : U32), Char.is_digit(c) &&
        (U32.is_lt(n, 429496729) || (U32.is_eq(n, 429496729) && U32.is_le(digit, 5))))
    case _ False{}:
      None{}

def quota_number(v: Value) -> Maybe<&2, U32>:
  match v:
    case VAtom{+s}:
      quota_number.go(s, 0, Bool.not(String.is_empty(s)))
    case _:
      None{}

# floor(remainder * 100 / limit), without the overflowing multiplication.
def quota_fraction(n: Nat, +part: U32, +limit: U32, +acc: U32, +count: U32) -> U32:
  match n:
    case 0n:
      count
    case 1n+p:
      +carry = U32.is_ge(acc, (limit - part : U32))
      quota_fraction(p, part, limit,
        Bool.pick(U32, carry, (acc - (limit - part) : U32), (acc + part : U32)),
        Bool.pick(U32, carry, (count + 1 : U32), count))

def quota_known.if(valid: Bool, used: U32, limit: U32, percent: U32) -> Storage:
  match valid:
    case True{}:
      StorageKnown{used, limit, percent}
    case False{}:
      StorageUnknown{}

def quota_known(+used: U32, +limit: U32) -> Storage:
  match limit:
    case 0:
      StorageUnknown{}
    case _:
      +whole = (used / limit : U32)
      +fraction = quota_fraction(100n, (used % limit : U32), limit, 0, 0)
      quota_known.if(U32.is_lt(whole, 42949672) ||
        (U32.is_eq(whole, 42949672) && U32.is_le(fraction, 95)), used, limit,
        (whole * 100 + fraction : U32))

def quota_resources(xs: List<&2, Value>, found: Storage, +count: U32)
  -> Maybe<&2, Storage>:
  match xs:
    case Nil{}:
      Some{Bool.pick(Storage, U32.is_eq(count, 1), found, StorageUnknown{})}
    case VAtom{name} <> used <> limit <> rest:
      do Maybe<&2, Storage>:
        u : U32 <- quota_number(used)
        l : U32 <- quota_number(limit)
        +storage : Bool = String.eq(String.to_upper(name), "STORAGE")
        quota_resources(rest, Bool.pick(Storage, storage, quota_known(u, l), found),
          Bool.pick(U32, storage, (count + 1 : U32), count))
    case _:
      None{}

# A single root and a single corresponding QUOTA response. Never sum roots.
type QuotaReplies is Data:
  QuotaReplies{root: Maybe<&2, String>, quota: Maybe<&2, String>, storage: Storage}

def quota_root.if(ok: Bool, root: String, quota: Maybe<&2, String>, storage: Storage)
  -> Maybe<&2, QuotaReplies>:
  match ok:
    case True{}:
      Some{QuotaReplies{Some{root}, quota, storage}}
    case False{}:
      None{}

def quota_root(vs: List<&2, Value>, q: QuotaReplies) -> Maybe<&2, QuotaReplies>:
  match vs q:
    case box <> root <> Nil{} QuotaReplies{None{}, quota, storage}:
      do Maybe<&2, QuotaReplies>:
        b : String <- quota_string(box)
        r : String <- quota_string(root)
        quota_root.if(String.eq(String.to_upper(b), "INBOX"), r, quota, storage)
    case _ _:
      None{}

def quota_reply(vs: List<&2, Value>, q: QuotaReplies) -> Maybe<&2, QuotaReplies>:
  match vs q:
    case root <> VList{xs} <> Nil{} QuotaReplies{box, None{}, _}:
      do Maybe<&2, QuotaReplies>:
        r : String <- quota_string(root)
        storage : Storage <- quota_resources(xs, StorageUnknown{}, 0)
        return QuotaReplies{box, Some{r}, storage}
    case _ _:
      None{}

def quota_line(kind: String, text: String, lits: List<&2, String>, q: QuotaReplies)
  -> Maybe<&2, QuotaReplies>:
  match kind:
    case "QUOTAROOT":
      do Maybe<&2, QuotaReplies>:
        vs : List<&2, Value> <- quota_tokens(text, lits)
        quota_root(vs, q)
    case "QUOTA":
      do Maybe<&2, QuotaReplies>:
        vs : List<&2, Value> <- quota_tokens(text, lits)
        quota_reply(vs, q)
    case _:
      Some{q}

def quota_line.bounded(ok: Bool, text: String, lits: List<&2, String>, q: QuotaReplies)
  -> Maybe<&2, QuotaReplies>:
  match ok:
    case False{}:
      None{}
    case True{}:
      +body = after_space(text)
      quota_line(String.to_upper(before_space(body)), after_space(body), lits, q)

def quota_lines(lines: List<&2, RLine>, q: QuotaReplies) -> Maybe<&2, QuotaReplies>:
  match lines:
    case Nil{}:
      Some{q}
    case RLine{+text, lits} <> rest:
      do Maybe<&2, QuotaReplies>:
        next : QuotaReplies <- quota_line.bounded(quota_text_bounded(text, 4096),
          text, lits, q)
        quota_lines(rest, next)

def storage.fin(q: Maybe<&2, QuotaReplies>) -> Storage:
  match q:
    case Some{QuotaReplies{Some{root}, Some{quota}, storage}}:
      Bool.pick(Storage, String.eq(root, quota), storage, StorageUnknown{})
    case _:
      StorageUnknown{}

def storage.bounded(ok: Bool, lines: List<&2, RLine>) -> Storage:
  match ok:
    case False{}:
      StorageUnknown{}
    case True{}:
      storage.fin(quota_lines(lines, QuotaReplies{None{}, None{}, StorageUnknown{}}))

def storage(+lines: List<&2, RLine>) -> Storage:
  +scoped = replies(lines, 1)
  storage.bounded(String.eq(status(lines, 1), "OK") &&
    Nat.is_le(List.length(&2, RLine, scoped), 64n), scoped)

def quota_advertised(+lines: List<&2, RLine>) -> Bool:
  +cs = caps(replies(lines, 1))
  String.eq(status(lines, 1), "OK") &&
    (has_cap(cs, "QUOTA") || has_cap(cs, "QUOTA=RES-STORAGE"))

def storage_level(s: Storage) -> String:
  match s:
    case StorageUnknown{}:
      "unknown"
    case StorageKnown{+used, +limit, _}:
      threshold = ((limit / 10) * 9 + ((limit % 10) * 9) / 10 : U32)
      Bool.pick(String, U32.is_ge(used, limit), "full",
        Bool.pick(String, U32.is_gt(used, threshold), "above_90_percent", "ok"))

# Only a response code immediately after the refused status is authoritative.
def overquota(lines: List<&2, RLine>) -> Bool:
  +text = String.to_upper(after_space(after_space(first_failure(lines))))
  String.eq(text, "[OVERQUOTA]") || String.starts_with(text, "[OVERQUOTA] ")
