//! The IMAP command script on stdin: tagged commands in wire form, each
//! optionally followed by an `=EXPECT` directive that is checked, not sent.
//! The whole script is parsed before connecting, so a malformed later
//! command is never found only after earlier ones have run.

use crate::Exit;
use crate::imap::response::is_untagged;
use crate::imap::{LOGIN_TAG, LOGOUT_TAG, literal_len};
use crate::text::{crlf_line_at, has_word, is_verb, starts_with_ignore_case};

/// Names the script in usage errors.
const SCRIPT: &str = "command script";
/// Verbs the helper performs itself, refused in the script.
const HELPER_VERBS: [&[u8]; 4] = [b"LOGIN", b"AUTHENTICATE", b"STARTTLS", b"LOGOUT"];
const EXPECT: &[u8] = b"=EXPECT ";
const EXPECT_WORD: &[u8] = b"=EXPECT-WORD ";
const EXPECT_CAPABILITIES: &[u8] = b"=EXPECT-CAPABILITIES ";
const EXPECT_NO_CODE: &[u8] = b"=EXPECT-NO-CODE ";
const EXPECT_ENABLED: &[u8] = b"=EXPECT-ENABLED ";
const EXPECT_MODSEQ_MAILBOX: &[u8] = b"=EXPECT-MODSEQ-MAILBOX ";
const EXPECT_PERMANENT_FLAG: &[u8] = b"=EXPECT-PERMANENTFLAG ";
const CAPABILITIES: [&[u8]; 6] = [
    b"LIST-STATUS",
    b"CONDSTORE",
    b"SPECIAL-USE",
    b"QRESYNC",
    b"WITHIN",
    b"ESEARCH",
];

/// A directive after a command. The run stops if the response fails it.
#[derive(Debug, PartialEq, Eq)]
pub enum Expect<'a> {
    /// `=EXPECT <text>`: a response starts with the text (any case).
    Prefix(&'a [u8]),
    /// `=EXPECT-WORD <word>`: a response holds the word (any case).
    Word(&'a [u8]),
    Capabilities(&'a [u8]),
    NoCode(&'a [u8]),
    Enabled(&'a [u8]),
    ModseqMailbox(&'a [u8]),
}

impl Expect<'_> {
    pub fn text(&self) -> &[u8] {
        match self {
            Expect::Prefix(text)
            | Expect::Word(text)
            | Expect::Capabilities(text)
            | Expect::NoCode(text)
            | Expect::Enabled(text)
            | Expect::ModseqMailbox(text) => text,
        }
    }

    /// Whether the line supplies the evidence tracked by the directive.
    pub fn met_by(&self, line: &[u8]) -> bool {
        let untagged = is_untagged(line);
        match self {
            Expect::Prefix(text) => untagged && starts_with_ignore_case(line, text),
            Expect::Word(word) => untagged && has_word(line, word),
            Expect::Capabilities(required) => {
                untagged && capability_matches(line, b"* CAPABILITY ", required)
            }
            Expect::Enabled(token) => untagged && capability_matches(line, b"* ENABLED ", token),
            Expect::ModseqMailbox(_) => false,
            Expect::NoCode(codes) => codes
                .split(|&b| b == b' ')
                .any(|code| has_response_code(line, code)),
        }
    }

    pub fn passed(&self, matched: bool) -> bool {
        matched != matches!(self, Expect::NoCode(_))
    }
}

fn has_response_code(line: &[u8], code: &[u8]) -> bool {
    let mut fields = line.splitn(3, |&b| b == b' ');
    let _tag = fields.next();
    let status = fields.next().unwrap_or_default();
    if ![b"OK".as_slice(), b"NO", b"BAD"]
        .iter()
        .any(|word| status.eq_ignore_ascii_case(word))
    {
        return false;
    }
    fields
        .next()
        .and_then(|text| text.strip_prefix(b"["))
        .and_then(|text| text.split(|&b| matches!(b, b' ' | b']' | b'\r')).next())
        .is_some_and(|name| name.eq_ignore_ascii_case(code))
}

#[derive(Default)]
pub struct MailboxEvidence {
    uidvalidity: Option<bool>,
    modseq: Option<bool>,
}

impl MailboxEvidence {
    pub fn observe(&mut self, line: &[u8], expected_uidvalidity: &[u8]) {
        if !starts_with_ignore_case(line, b"* OK [") {
            return;
        }
        let Some(body) = line.strip_suffix(b"\r\n") else {
            return;
        };
        let (name, tail) = body[6..].split_at(
            body[6..]
                .iter()
                .position(|&b| b == b' ' || b == b']')
                .unwrap_or(body.len() - 6),
        );
        let value = tail.strip_prefix(b" ").and_then(|tail| {
            let close = tail.iter().position(|&b| b == b']')?;
            matches!(tail.get(close + 1), None | Some(b' ')).then_some(&tail[..close])
        });
        if name.eq_ignore_ascii_case(b"UIDVALIDITY") {
            self.uidvalidity =
                Some(self.uidvalidity.is_none() && value == Some(expected_uidvalidity));
        } else if name.eq_ignore_ascii_case(b"HIGHESTMODSEQ") {
            self.modseq = Some(
                self.modseq.is_none()
                    && value.is_some_and(|v| positive_decimal(v, b"9223372036854775807")),
            );
        } else if name.eq_ignore_ascii_case(b"NOMODSEQ") {
            self.modseq = Some(false);
        }
    }

    pub fn uidvalidity_matched(&self) -> bool {
        self.uidvalidity == Some(true)
    }

    pub fn complete(&self) -> bool {
        self.uidvalidity_matched() && self.modseq == Some(true)
    }
}

fn positive_decimal(value: &[u8], max: &[u8]) -> bool {
    let significant = value
        .iter()
        .position(|&b| b != b'0')
        .map_or(&[][..], |i| &value[i..]);
    !significant.is_empty()
        && significant.iter().all(u8::is_ascii_digit)
        && (significant.len() < max.len() || (significant.len() == max.len() && significant <= max))
}

pub fn is_capability_response(line: &[u8]) -> bool {
    line.strip_prefix(b"*")
        .and_then(|body| {
            body.split(u8::is_ascii_whitespace)
                .find(|word| !word.is_empty())
        })
        .is_some_and(|word| word.eq_ignore_ascii_case(b"CAPABILITY"))
}

/// RFC 3501 section 9 atom-specials among the visible ASCII characters: an
/// atom (and so a capability) may hold `[` and `}` but none of these.
const ATOM_SPECIALS: &[u8] = b"(){%*\"\\]";

fn is_atom(token: &[u8]) -> bool {
    !token.is_empty()
        && token
            .iter()
            .all(|b| (0x21..=0x7e).contains(b) && !ATOM_SPECIALS.contains(b))
}

/// An untagged OK response code's decision for a supplied keyword.
/// Malformed PERMANENTFLAGS is a refusal. Other response codes give no evidence.
pub fn permanent_flag_permission(line: &[u8], keyword: &[u8]) -> Option<bool> {
    const CODE: &[u8] = b"* OK [PERMANENTFLAGS";
    if !starts_with_ignore_case(line, CODE) || !matches!(line.get(CODE.len()), Some(b' ' | b']')) {
        return None;
    }
    let permission = || {
        let body = line.strip_suffix(b"\r\n")?[CODE.len()..].strip_prefix(b" (")?;
        let close = body.iter().position(|&b| b == b')')?;
        if !matches!(body.get(close + 1..), Some([b']'] | [b']', b' ', ..])) {
            return None;
        }
        let mut permitted = false;
        for token in body[..close].split(|&b| b == b' ') {
            if token == b"\\*" {
                permitted = true;
            } else if let Some(system_flag) = token.strip_prefix(b"\\") {
                if !is_atom(system_flag) {
                    return None;
                }
            } else if !is_atom(token) {
                return None;
            } else {
                permitted |= token.eq_ignore_ascii_case(keyword);
            }
        }
        Some(permitted)
    };
    Some(permission().unwrap_or(false))
}

fn capability_matches(line: &[u8], prefix: &[u8], required: &[u8]) -> bool {
    let Some(body) = line.strip_suffix(b"\r\n") else {
        return false;
    };
    if !body
        .get(..prefix.len())
        .is_some_and(|start| start.eq_ignore_ascii_case(prefix))
    {
        return false;
    }
    let tokens = &body[prefix.len()..];
    tokens.split(|&b| b == b' ').all(is_atom)
        && required.split(|&b| b == b' ').all(|want| {
            let (name, present) = match want.strip_prefix(b"!") {
                Some(name) => (name, false),
                None => (want, true),
            };
            let advertised = tokens
                .split(|&b| b == b' ')
                .any(|token| token.eq_ignore_ascii_case(name));
            advertised == present
        })
}

/// A command line ending in `{N}`, and the N bytes the server must ask for
/// before they are sent.
#[derive(Debug, PartialEq, Eq)]
pub struct Literal<'a> {
    pub line: &'a [u8],
    pub data: &'a [u8],
}

/// One command of the script, split where it waits for the server.
#[derive(Debug, PartialEq, Eq)]
pub struct Command<'a> {
    pub tag: &'a [u8],
    /// The lines that announce a literal, each with its literal.
    pub literals: Vec<Literal<'a>>,
    /// The line that completes the command.
    pub last_line: &'a [u8],
    pub expect: Option<Expect<'a>>,
    pub permanent_flag: Option<&'a [u8]>,
}

/// Parses the whole script.
pub fn parse(script: &[u8]) -> Result<Vec<Command<'_>>, Exit> {
    let mut commands = Vec::new();
    let mut p = 0;
    while p < script.len() {
        let (command, next) = parse_command(script, p)?;
        commands.push(command);
        p = next;
    }
    Ok(commands)
}

/// The command starting at `p`, and where the next one starts.
fn parse_command(script: &[u8], mut p: usize) -> Result<(Command<'_>, usize), Exit> {
    let first = &script[p..p + crlf_line_at(script, p, SCRIPT)?];
    let tag = parse_tag(first)?;
    let verb = &first[tag.len() + 1..];
    let mut literals = Vec::new();
    loop {
        let line = &script[p..p + crlf_line_at(script, p, SCRIPT)?];
        p += line.len();
        let Some(len) = literal_len(line)? else {
            let (expect, mut next) = parse_expect(script, p)?;
            match expect {
                Some(Expect::Capabilities(_))
                    if !literals.is_empty()
                        || !line[tag.len() + 1..].eq_ignore_ascii_case(b"CAPABILITY\r\n") =>
                {
                    return Err(Exit::usage("=EXPECT-CAPABILITIES must follow CAPABILITY"));
                }
                Some(Expect::Enabled(_)) if !is_verb(verb, b"ENABLE") => {
                    return Err(Exit::usage("=EXPECT-ENABLED must follow ENABLE"));
                }
                Some(Expect::ModseqMailbox(_))
                    if !is_verb(verb, b"EXAMINE") && !is_verb(verb, b"SELECT") =>
                {
                    return Err(Exit::usage(
                        "=EXPECT-MODSEQ-MAILBOX must follow EXAMINE or SELECT",
                    ));
                }
                _ => {}
            }
            let mut permanent_flag = None;
            if script[next..].starts_with(EXPECT_PERMANENT_FLAG) {
                let first = literals
                    .first()
                    .map_or(line, |literal: &Literal<'_>| literal.line);
                if !matches!(expect, Some(Expect::Prefix(_) | Expect::ModseqMailbox(_)))
                    || !is_verb(&first[tag.len() + 1..], b"SELECT")
                {
                    return Err(Exit::usage(
                        "=EXPECT-PERMANENTFLAG must follow guarded SELECT",
                    ));
                }
                let end = next + crlf_line_at(script, next, SCRIPT)?;
                let token = &script[next + EXPECT_PERMANENT_FLAG.len()..end - 2];
                if !is_atom(token) {
                    return Err(Exit::usage("=EXPECT-PERMANENTFLAG takes one IMAP atom"));
                }
                permanent_flag = Some(token);
                next = end;
            }
            let command = Command {
                tag,
                literals,
                last_line: line,
                expect,
                permanent_flag,
            };
            return Ok((command, next));
        };
        let data = usize::try_from(len)
            .ok()
            .and_then(|len| script.get(p..p + len))
            .ok_or_else(|| Exit::usage("literal runs past the end of the script"))?;
        p += data.len();
        literals.push(Literal { line, data });
    }
}

/// The tag of a command's first line. It may not be one of the helper's
/// own, nor may the command be one the helper performs itself.
fn parse_tag(first_line: &[u8]) -> Result<&[u8], Exit> {
    let space = first_line
        .iter()
        .position(|&b| b == b' ')
        .ok_or_else(|| Exit::usage("command without a tag"))?;
    let (tag, verb) = (&first_line[..space], &first_line[space + 1..]);
    let valid = (1..=16).contains(&tag.len())
        && tag.iter().all(u8::is_ascii_alphanumeric)
        && tag != LOGIN_TAG
        && tag != LOGOUT_TAG;
    if !valid {
        return Err(Exit::usage("invalid or reserved command tag"));
    }
    if HELPER_VERBS.iter().any(|v| is_verb(verb, v)) {
        return Err(Exit::usage("the script may not authenticate or log out"));
    }
    Ok(tag)
}

/// The directive at `p`, if there is one, and where the next command
/// starts.
fn parse_expect(script: &[u8], p: usize) -> Result<(Option<Expect<'_>>, usize), Exit> {
    let rest = &script[p..];
    let directive = if rest.starts_with(EXPECT_CAPABILITIES) {
        EXPECT_CAPABILITIES
    } else if rest.starts_with(EXPECT_NO_CODE) {
        EXPECT_NO_CODE
    } else if rest.starts_with(EXPECT_ENABLED) {
        EXPECT_ENABLED
    } else if rest.starts_with(EXPECT_MODSEQ_MAILBOX) {
        EXPECT_MODSEQ_MAILBOX
    } else if rest.starts_with(EXPECT_WORD) {
        EXPECT_WORD
    } else if rest.starts_with(EXPECT) {
        EXPECT
    } else {
        return Ok((None, p));
    };
    let len = crlf_line_at(script, p, SCRIPT)?;
    let text = &script[p + directive.len()..p + len - 2];
    if text.is_empty() {
        return Err(Exit::usage("an =EXPECT line needs text and CRLF"));
    }
    if !text.iter().all(|b| (0x20..=0x7E).contains(b)) {
        return Err(Exit::usage("=EXPECT text must be printable ASCII"));
    }
    let expect = if directive == EXPECT_CAPABILITIES {
        // Up to two negations, with a space between each pair of words.
        let max_len = CAPABILITIES.iter().map(|cap| cap.len() + 1).sum::<usize>() + 1;
        if text.len() > max_len {
            return Err(Exit::usage(
                "=EXPECT-CAPABILITIES needs distinct supported capabilities",
            ));
        }
        let mut seen = 0u8;
        for token in text.split(|&b| b == b' ') {
            let token = if token.eq_ignore_ascii_case(b"!WITHIN")
                || token.eq_ignore_ascii_case(b"!ESEARCH")
            {
                &token[1..]
            } else {
                token
            };
            let Some(index) = CAPABILITIES
                .iter()
                .position(|known| token.eq_ignore_ascii_case(known))
            else {
                return Err(Exit::usage(
                    "=EXPECT-CAPABILITIES needs distinct supported capabilities",
                ));
            };
            let bit = 1 << index;
            if seen & bit != 0 {
                return Err(Exit::usage(
                    "=EXPECT-CAPABILITIES needs distinct supported capabilities",
                ));
            }
            seen |= bit;
        }
        Expect::Capabilities(text)
    } else if directive == EXPECT_NO_CODE {
        if !text.split(|&b| b == b' ').all(|name| {
            !name.is_empty()
                && name
                    .iter()
                    .all(|byte| byte.is_ascii_alphanumeric() || *byte == b'-')
        }) {
            return Err(Exit::usage("=EXPECT-NO-CODE takes response code names"));
        }
        Expect::NoCode(text)
    } else if directive == EXPECT_ENABLED {
        if text != b"QRESYNC" {
            return Err(Exit::usage("=EXPECT-ENABLED needs QRESYNC"));
        }
        Expect::Enabled(text)
    } else if directive == EXPECT_MODSEQ_MAILBOX {
        if text.first() == Some(&b'0') || !positive_decimal(text, b"4294967295") {
            return Err(Exit::usage(
                "=EXPECT-MODSEQ-MAILBOX needs a positive UIDVALIDITY",
            ));
        }
        Expect::ModseqMailbox(text)
    } else if directive == EXPECT_WORD {
        if text.contains(&b' ') {
            return Err(Exit::usage("=EXPECT-WORD takes one word"));
        }
        Expect::Word(text)
    } else {
        Expect::Prefix(text)
    };
    Ok((Some(expect), p + len))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Failure;

    #[test]
    fn enabled_gate_requires_enable_and_a_whole_response_token() {
        let commands =
            parse(b"a1 eNaBlE QRESYNC\r\n=EXPECT-ENABLED QRESYNC\r\n").expect("valid gate");
        let gate = commands[0].expect.as_ref().expect("ENABLED gate");
        assert!(gate.met_by(b"* enabled CONDSTORE qresync\r\n"));
        for line in [
            b"* ENABLED QRESYNCX\r\n".as_slice(),
            b"* OK ENABLED QRESYNC\r\n",
            b"* ENABLED \"QRESYNC\"\r\n",
            b"a1 OK ENABLED QRESYNC\r\n",
        ] {
            assert!(!gate.met_by(line), "{line:?}");
        }
        assert!(parse(b"a1 ENABLED QRESYNC\r\n=EXPECT-ENABLED QRESYNC\r\n").is_err());
    }

    #[test]
    fn modseq_gate_requires_mailbox_selection_and_unambiguous_evidence() {
        let commands =
            parse(b"a1 eXaMiNe {5}\r\nINBOX (CONDSTORE)\r\n=EXPECT-MODSEQ-MAILBOX 7\r\n")
                .expect("valid literal EXAMINE");
        let uidvalidity = b"7";
        assert_eq!(commands[0].expect, Some(Expect::ModseqMailbox(uidvalidity)));
        let mut mailbox = MailboxEvidence::default();
        let identity = b"* ok [uidvalidity 7] opened\r\n";
        let highest = b"* OK [HIGHESTMODSEQ 9223372036854775807] current\r\n";
        mailbox.observe(identity, uidvalidity);
        assert!(!mailbox.complete());
        mailbox.observe(highest, uidvalidity);
        assert!(mailbox.complete());
        mailbox.observe(identity, uidvalidity);
        assert!(!mailbox.complete());
        for refusal in [
            b"* OK [NOMODSEQ] unsupported\r\n".as_slice(),
            b"* OK [HIGHESTMODSEQ 0] invalid\r\n",
            b"* OK [HIGHESTMODSEQ 9223372036854775808] overflow\r\n",
            b"* OK [HIGHESTMODSEQ 8]suffix\r\n",
            b"a1 OK [HIGHESTMODSEQ 8]\r\n",
        ] {
            let mut mailbox = MailboxEvidence::default();
            mailbox.observe(identity, uidvalidity);
            mailbox.observe(refusal, uidvalidity);
            assert!(!mailbox.complete(), "{refusal:?}");
        }
        assert!(parse(b"a1 UID SEARCH ALL\r\n=EXPECT-MODSEQ-MAILBOX 7\r\n").is_err());
    }

    #[test]
    fn capabilities_are_a_finite_conjunction_after_capability_only() {
        let commands = parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS CONDSTORE\r\n")
            .expect("valid capability gate");
        let expect = commands[0].expect.as_ref().expect("gate");
        assert!(expect.met_by(b"* CAPABILITY IMAP4rev1 condstore list-status\r\n"));
        assert!(
            !expect.met_by(b"* CAPABILITY IMAP4rev1 LIST-STATUS\r\n"),
            "missing CONDSTORE must reject the capability conjunction"
        );
        for line in [
            b"* CAPABILITY IMAP4rev1 XLIST-STATUS CONDSTORE\r\n".as_slice(),
            b"* OK [ALERT] LIST-STATUS CONDSTORE\r\n",
            b"* CAPABILITY \"LIST-STATUS\" CONDSTORE\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE {3}\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE\r\nextra",
            b"* CAPABILITY LIST-STATUS  CONDSTORE\r\n",
            b"*CAPABILITY LIST-STATUS CONDSTORE\r\n",
            b"*\tCAPABILITY LIST-STATUS CONDSTORE\r\n",
        ] {
            assert!(!expect.met_by(line), "{line:?}");
        }
        for script in [
            b"a1 NOOP\r\n=EXPECT-CAPABILITIES LIST-STATUS\r\n".as_slice(),
            b"a1 CAPABILITY extra\r\n=EXPECT-CAPABILITIES LIST-STATUS\r\n",
            b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES UIDPLUS\r\n",
            b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS LIST-STATUS\r\n",
            b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES \r\n",
            b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS  CONDSTORE\r\n",
            b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS CONDSTORE SPECIAL-USE X\r\n",
        ] {
            assert!(parse(script).is_err(), "{script:?}");
        }
        assert!(
            parse(
                b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS CONDSTORE SPECIAL-USE WITHIN\r\n"
            )
            .is_ok()
        );
        assert!(is_capability_response(b"*CAPABILITY CONDSTORE\r\n"));
        assert!(is_capability_response(b"*\tCAPABILITY CONDSTORE\r\n"));
    }

    #[test]
    fn within_absence_requires_a_valid_capability_response() {
        let commands = parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES !WITHIN\r\n")
            .expect("valid negative capability gate");
        let expect = commands[0].expect.as_ref().expect("gate");
        assert!(expect.met_by(b"* CAPABILITY IMAP4rev1 XWITHIN\r\n"));
        assert!(!expect.met_by(b"* CAPABILITY IMAP4rev1 within\r\n"));
        assert!(!expect.met_by(b"* OK No capabilities reported\r\n"));
        assert!(!expect.met_by(b"* CAPABILITY IMAP4rev1  OTHER\r\n"));
        assert!(parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES WITHIN !WITHIN\r\n").is_err());
    }

    #[test]
    fn capability_tokens_are_rfc3501_atoms() {
        let commands = parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS\r\n")
            .expect("valid capability gate");
        let expect = commands[0].expect.as_ref().expect("gate");
        assert!(
            expect.met_by(b"* CAPABILITY IMAP4rev1 X[TEST} LIST-STATUS\r\n"),
            "'[' and '}}' are ATOM-CHARs"
        );
        for special in [b"]", b"{", b"%", b"*", b"(", b")", b"\"", b"\\"] {
            let line = [
                b"* CAPABILITY IMAP4rev1 X".as_slice(),
                special.as_slice(),
                b" LIST-STATUS\r\n".as_slice(),
            ]
            .concat();
            assert!(!expect.met_by(&line), "{line:?}");
        }
    }

    #[test]
    fn esearch_gate_combines_with_within_without_matching_prefixes() {
        let commands = parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES ESEARCH !WITHIN\r\n")
            .expect("valid ESEARCH and WITHIN conjunction");
        let expect = commands[0].expect.as_ref().expect("gate");
        assert!(expect.met_by(b"* CAPABILITY IMAP4rev1 esearch XWITHIN\r\n"));
        assert!(!expect.met_by(b"* CAPABILITY IMAP4rev1 X-ESEARCH\r\n"));
        assert!(!expect.met_by(b"* CAPABILITY IMAP4rev1 ESEARCH WITHIN\r\n"));

        let commands = parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES !ESEARCH !WITHIN\r\n")
            .expect("valid negative conjunction");
        let expect = commands[0].expect.as_ref().expect("gate");
        assert!(expect.met_by(b"* CAPABILITY IMAP4rev1\r\n"));
        assert!(!expect.met_by(b"* CAPABILITY IMAP4rev1 ESEARCH\r\n"));
        assert!(parse(b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES ESEARCH !ESEARCH\r\n").is_err());
    }

    #[test]
    fn commands_split_at_literals_and_carry_their_directives() {
        let script = b"a1 SELECT INBOX\r\n=EXPECT * OK [UIDVALIDITY 1]\r\n\
                       a2 APPEND D {3}\r\nabc FLAGS {1}\r\nx\r\n\
                       a3 NOOP\r\n=EXPECT-WORD UIDPLUS\r\n";
        let commands = parse(script).expect("valid");
        assert_eq!(
            commands,
            [
                Command {
                    tag: b"a1",
                    literals: vec![],
                    last_line: b"a1 SELECT INBOX\r\n",
                    expect: Some(Expect::Prefix(b"* OK [UIDVALIDITY 1]")),
                    permanent_flag: None,
                },
                Command {
                    tag: b"a2",
                    literals: vec![
                        Literal {
                            line: b"a2 APPEND D {3}\r\n",
                            data: b"abc"
                        },
                        Literal {
                            line: b" FLAGS {1}\r\n",
                            data: b"x"
                        },
                    ],
                    last_line: b"\r\n",
                    expect: None,
                    permanent_flag: None,
                },
                Command {
                    tag: b"a3",
                    literals: vec![],
                    last_line: b"a3 NOOP\r\n",
                    expect: Some(Expect::Word(b"UIDPLUS")),
                    permanent_flag: None,
                },
            ]
        );
    }

    #[test]
    fn directives_match_untagged_responses_only() {
        let prefix = Expect::Prefix(b"* OK [UIDVALIDITY 7]");
        assert!(prefix.met_by(b"* ok [uidvalidity 7]\r\n"));
        assert!(!prefix.met_by(b"* OK [UIDVALIDITY 8]\r\n"));
        assert!(!prefix.met_by(b"a1 OK [UIDVALIDITY 7]\r\n"));
        let word = Expect::Word(b"UIDPLUS");
        assert!(word.met_by(b"* CAPABILITY IMAP4rev1 uidplus\r\n"));
        assert!(!word.met_by(b"a1 OK UIDPLUS\r\n"));
    }

    #[test]
    fn invalid_scripts_are_usage_errors() {
        let cases: [(&[u8], &str); 14] = [
            (b"L NOOP\r\n", "reserved"),
            (b"Z NOOP\r\n", "reserved"),
            (b"a-1 NOOP\r\n", "reserved"),
            (b"a1234567890123456 NOOP\r\n", "reserved"),
            (b"a1 LOGIN x y\r\n", "authenticate"),
            (b"a1 logout\r\n", "authenticate"),
            (b"NOOP\r\n", "tag"),
            (b"a1 NOOP\n", "CRLF"),
            (b"a1 NOOP\r\na2 NOOP", "CRLF"),
            (b"a1 APPEND x {9}\r\nabc\r\n", "past the end"),
            (b"a1 NOOP\r\n=EXPECT \r\n", "needs text"),
            (b"a1 NOOP\r\n=EXPECT-WORD A B\r\n", "one word"),
            (b"a1 NOOP\r\n=EXPECT \xe9\r\n", "printable"),
            (b"a1 NOOP\r\n=EXPECT x\n", "CRLF"),
        ];
        for (script, reason) in cases {
            let err = parse(script).expect_err(reason);
            assert_eq!(err.failure, Failure::Usage, "{reason}");
            assert!(err.message.contains(reason), "{reason}: {}", err.message);
        }
        assert!(parse(b"LL NOOP\r\n").is_ok());
        assert_eq!(parse(b""), Ok(vec![]));
    }
}
