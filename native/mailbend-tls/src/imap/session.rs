//! The IMAP session: TLS from the first byte, LOGIN, then the script's
//! commands one at a time, each waiting for its tagged answer; the first
//! rejection stops the run. LOGOUT is best effort.

use std::io::Write;
use std::sync::Arc;

use rustls::ClientConfig;
use zeroize::Zeroizing;

use crate::connection::Connection;
use crate::creds::Credentials;
use crate::exit::AuthReason;
use crate::imap::response::{
    Greeting, Status, greeting, is_bye, is_continuation, is_untagged, refusal_reason, tagged_status,
};
use crate::imap::script::{
    Command, Expect, MailboxEvidence, is_capability_response, permanent_flag_permission,
};
use crate::imap::{LOGIN_TAG, LOGOUT_TAG, literal_len, push_quoted};
use crate::{Exit, Outcome};

/// What waiting for a command's answer ended with.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Answer {
    Tagged(Status),
    /// A `+` continuation request, when one was wanted.
    Continue,
    /// The server closed the connection.
    Closed,
}

/// The answer, and whether an untagged response met the command's
/// directive on the way.
struct Reply {
    answer: Answer,
    expectation_met: bool,
    auth_reason: Option<AuthReason>,
}

#[derive(Default)]
struct PermanentFlag<'a> {
    keyword: Option<&'a [u8]>,
    permission: Option<bool>,
}

impl PermanentFlag<'_> {
    fn observe(&mut self, line: &[u8]) {
        if let Some(permitted) = self
            .keyword
            .and_then(|keyword| permanent_flag_permission(line, keyword))
        {
            self.permission = Some(self.permission.is_none() && permitted);
        }
    }

    fn met(&self) -> bool {
        self.keyword.is_none() || self.permission == Some(true)
    }
}

pub fn run(
    conn: &mut Connection,
    tls: &Arc<ClientConfig>,
    host: &str,
    creds: Credentials,
    commands: &[Command<'_>],
) -> Result<Outcome, Exit> {
    conn.enter_stage("tls");
    conn.start_tls(tls, host)?;
    conn.enter_stage("greeting");
    let first = conn
        .read_imap_line()?
        .ok_or_else(|| Exit::protocol("no greeting"))?;
    if is_bye(&first) {
        return Err(Exit::protocol("server refused the connection")
            .with_auth_reason(refusal_reason(&first, AuthReason::GreetingRefused)));
    }
    conn.emit(&first)?;
    match greeting(&first) {
        Some(Greeting::Ok) => {
            conn.enter_stage("authentication");
            login(conn, &creds)?;
        }
        Some(Greeting::Preauth) => conn.enter_stage("authentication"),
        None => return Err(Exit::protocol("server refused the connection")),
    }
    drop(creds);
    conn.enter_stage("commands");
    let outcome = run_commands(conn, commands)?;
    logout(conn);
    Ok(outcome)
}

fn login(conn: &mut Connection, creds: &Credentials) -> Result<(), Exit> {
    conn.write(&login_command(creds))?;
    let reply = conn.quietly(|conn| {
        wait(
            conn,
            LOGIN_TAG,
            false,
            None,
            &mut PermanentFlag::default(),
            &mut MailboxEvidence::default(),
        )
    })?;
    match reply.answer {
        Answer::Tagged(Status::Ok) => conn.finish_login_continuation(),
        Answer::Closed => {
            let mut failure = Exit::protocol("server closed the connection during login");
            failure.auth_reason = reply.auth_reason;
            Err(failure)
        }
        Answer::Tagged(_) | Answer::Continue => Err(Exit::auth("IMAP login rejected")
            .with_auth_reason(reply.auth_reason.unwrap_or(AuthReason::Unknown))),
    }
}

/// `L LOGIN "user" "password"` in a buffer wiped on drop. Its capacity
/// covers every byte being escaped, so it is never reallocated (which would
/// leave an unwiped copy behind).
fn login_command(creds: &Credentials) -> Zeroizing<Vec<u8>> {
    let worst_case = 32 + 2 * (creds.user.len() + creds.pass.len());
    let mut command = Zeroizing::new(Vec::with_capacity(worst_case));
    command.extend_from_slice(LOGIN_TAG);
    command.extend_from_slice(b" LOGIN ");
    push_quoted(&mut command, &creds.user);
    command.push(b' ');
    push_quoted(&mut command, &creds.pass);
    command.extend_from_slice(b"\r\n");
    command
}

/// Runs the commands until one is rejected or misses its directive.
fn run_commands(conn: &mut Connection, commands: &[Command<'_>]) -> Result<Outcome, Exit> {
    let report_progress = commands.iter().any(|command| {
        matches!(&command.expect, Some(Expect::NoCode(codes)) if codes
            .split(|&byte| byte == b' ')
            .any(|name| name.eq_ignore_ascii_case(b"MODIFIED")))
    });
    for command in commands {
        if report_progress {
            // Earlier replies and expectations have passed. Record that this
            // command may run before attempting its first write.
            let mut err = std::io::stderr().lock();
            writeln!(err, "mailbend-imap: command_started")
                .and_then(|()| err.flush())
                .map_err(|_| Exit::protocol("cannot report IMAP progress"))?;
        }
        let mut permanent = PermanentFlag {
            keyword: command.permanent_flag,
            permission: None,
        };
        let mut mailbox = MailboxEvidence::default();
        let reply = send_command(conn, command, &mut permanent, &mut mailbox)?;
        let tag = String::from_utf8_lossy(command.tag);
        match reply.answer {
            Answer::Tagged(Status::Ok) => {}
            Answer::Closed => return Err(Exit::protocol("server closed the connection")),
            Answer::Tagged(_) | Answer::Continue => {
                return Ok(Outcome::Rejected(format!(
                    "command {tag} rejected; later commands skipped"
                )));
            }
        }
        if let Some(expect) = &command.expect
            && let Some(reason) =
                expectation_rejection(expect, &tag, reply.expectation_met, &mailbox)
        {
            return Ok(Outcome::Rejected(reason));
        }
        if !permanent.met() {
            return Ok(Outcome::Rejected(format!(
                "command {tag} lacked PERMANENTFLAGS permission; later commands skipped"
            )));
        }
    }
    Ok(Outcome::Completed)
}

fn missing_response(tag: &str, expected: &str) -> String {
    format!("command {tag} lacked the expected response \"{expected}\"; later commands skipped")
}

fn expectation_rejection(
    expect: &Expect<'_>,
    tag: &str,
    matched: bool,
    mailbox: &MailboxEvidence,
) -> Option<String> {
    match expect {
        Expect::ModseqMailbox(uidvalidity) if !mailbox.uidvalidity_matched() => {
            Some(missing_response(
                tag,
                &format!(
                    "* OK [UIDVALIDITY {}]",
                    String::from_utf8_lossy(uidvalidity)
                ),
            ))
        }
        Expect::ModseqMailbox(_) if !mailbox.complete() => Some(format!(
            "command {tag} lacked positive HIGHESTMODSEQ; later commands skipped"
        )),
        Expect::ModseqMailbox(_) => None,
        Expect::NoCode(_) if !expect.passed(matched) => Some(format!(
            "command {tag} returned a forbidden response code; later commands skipped"
        )),
        _ if !expect.passed(matched) => Some(missing_response(
            tag,
            &String::from_utf8_lossy(expect.text()),
        )),
        _ => None,
    }
}

/// Sends one command. Each literal is sent only once the server asks for
/// it; a refusal ends the command early.
fn send_command(
    conn: &mut Connection,
    command: &Command<'_>,
    permanent: &mut PermanentFlag<'_>,
    mailbox: &mut MailboxEvidence,
) -> Result<Reply, Exit> {
    let expect = command.expect.as_ref();
    let mut expectation_met = false;
    for literal in &command.literals {
        conn.write(literal.line)?;
        let reply = wait(conn, command.tag, true, expect, permanent, mailbox)?;
        expectation_met |= reply.expectation_met;
        match reply.answer {
            Answer::Continue => conn.write(literal.data)?,
            Answer::Tagged(Status::Ok) => {
                return Err(Exit::protocol(
                    "server completed a command before its literal was sent",
                ));
            }
            refused => {
                return Ok(Reply {
                    answer: refused,
                    expectation_met,
                    auth_reason: reply.auth_reason,
                });
            }
        }
    }
    conn.write(command.last_line)?;
    let reply = wait(conn, command.tag, false, expect, permanent, mailbox)?;
    Ok(Reply {
        answer: reply.answer,
        expectation_met: expectation_met || reply.expectation_met,
        auth_reason: reply.auth_reason,
    })
}

/// Reads server responses, copying them to the transcript, until the tagged
/// answer for `tag`, or a continuation request when `want_continue`
/// (continuation requests are not copied). Literals inside untagged
/// responses are copied as raw bytes, so message content can never be
/// mistaken for a tagged answer.
fn wait(
    conn: &mut Connection,
    tag: &[u8],
    want_continue: bool,
    expect: Option<&Expect<'_>>,
    permanent: &mut PermanentFlag<'_>,
    mailbox: &mut MailboxEvidence,
) -> Result<Reply, Exit> {
    let mut expectation_met = false;
    let mut capability_seen = false;
    let mut capability_ambiguous = false;
    let mut bye_reason = None;
    loop {
        let Some(line) = conn.read_imap_line()? else {
            return Ok(Reply {
                answer: Answer::Closed,
                expectation_met,
                auth_reason: bye_reason,
            });
        };
        if is_continuation(&line) {
            if !want_continue {
                return Err(Exit::protocol("unexpected continuation request"));
            }
            return Ok(Reply {
                answer: Answer::Continue,
                expectation_met,
                auth_reason: None,
            });
        }
        // A tagged LOGIN answer takes precedence. BYE is evidence only on EOF.
        if tag == LOGIN_TAG && is_bye(&line) {
            if bye_reason.is_none() {
                conn.begin_login_continuation()?;
                bye_reason = Some(refusal_reason(&line, AuthReason::Unknown));
            }
            continue;
        }
        conn.emit(&line)?;
        if is_untagged(&line) {
            permanent.observe(&line);
            if let Some(gate @ Expect::Capabilities(_)) = expect {
                if is_capability_response(&line) {
                    capability_ambiguous |= capability_seen;
                    capability_seen = true;
                    expectation_met = !capability_ambiguous && gate.met_by(&line);
                }
            } else if let Some(Expect::ModseqMailbox(uidvalidity)) = expect {
                mailbox.observe(&line, uidvalidity);
            } else {
                expectation_met |= expect.is_some_and(|e| e.met_by(&line));
            }
            pass_literals(conn, line)?;
            continue;
        }
        let status =
            tagged_status(&line, tag).ok_or_else(|| Exit::protocol("unexpected server line"))?;
        if let Some(gate @ Expect::NoCode(_)) = expect {
            expectation_met |= gate.met_by(&line);
        }
        return Ok(Reply {
            answer: Answer::Tagged(status),
            expectation_met,
            auth_reason: if tag == LOGIN_TAG && status != Status::Ok {
                let fallback = if status == Status::No {
                    AuthReason::Credentials
                } else {
                    AuthReason::Unknown
                };
                Some(refusal_reason(&line, fallback))
            } else {
                None
            },
        });
    }
}

/// Copies the literals an untagged response announces, and the rest of the
/// response after each, to the transcript.
fn pass_literals(conn: &mut Connection, mut line: Vec<u8>) -> Result<(), Exit> {
    while let Some(literal) = literal_len(&line)? {
        conn.pass_bytes(literal)?;
        line = conn
            .read_imap_line()?
            .ok_or_else(|| Exit::protocol("connection closed after a literal"))?;
        conn.emit(&line)?;
    }
    Ok(())
}

/// LOGOUT is best effort, and its failure is silent: the commands' outcome
/// is already known (after an APPEND, reporting a failure here could lead
/// to a duplicate draft).
fn logout(conn: &mut Connection) {
    if conn.write(&[LOGOUT_TAG, b" LOGOUT\r\n"].concat()).is_err() {
        return;
    }
    while let Ok(Some(line)) = conn.read_imap_line() {
        if conn.emit(&line).is_err()
            || tagged_status(&line, LOGOUT_TAG).is_some()
            || (is_untagged(&line) && pass_literals(conn, line).is_err())
        {
            break;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Write};
    use std::net::{TcpListener, TcpStream};

    fn gated_commands_for(script: &[u8], answer: &[u8]) -> (Result<Outcome, Exit>, Vec<Vec<u8>>) {
        let answer = answer.to_vec();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let addr = listener.local_addr().expect("addr");
        let server = std::thread::spawn(move || {
            let (peer, _) = listener.accept().expect("accept");
            peer.set_read_timeout(Some(std::time::Duration::from_secs(5)))
                .expect("timeout");
            peer.set_write_timeout(Some(std::time::Duration::from_secs(5)))
                .expect("timeout");
            let mut reader = BufReader::new(peer);
            let mut commands = Vec::new();
            let mut line = Vec::new();
            reader.read_until(b'\n', &mut line).expect("first command");
            commands.push(line);
            reader.get_mut().write_all(&answer).expect("first reply");
            let mut line = Vec::new();
            if reader.read_until(b'\n', &mut line).expect("next command") > 0 {
                commands.push(line);
                reader
                    .get_mut()
                    .write_all(b"a2 OK done\r\n")
                    .expect("completion");
            }
            commands
        });
        let socket = TcpStream::connect(addr).expect("connect");
        socket
            .set_read_timeout(Some(std::time::Duration::from_secs(5)))
            .expect("timeout");
        socket
            .set_write_timeout(Some(std::time::Duration::from_secs(5)))
            .expect("timeout");
        let mut conn = Connection::new(socket);
        let commands = crate::imap::script::parse(script).expect("script");
        let result = run_commands(&mut conn, &commands);
        drop(conn);
        (result, server.join().expect("server"))
    }

    fn gated_commands(answer: &[u8]) -> (Result<Outcome, Exit>, Vec<Vec<u8>>) {
        gated_commands_for(
            b"a1 CAPABILITY\r\n=EXPECT-CAPABILITIES LIST-STATUS CONDSTORE\r\na2 LIST \"\" \"*\" RETURN (STATUS (MESSAGES UNSEEN UIDNEXT UIDVALIDITY HIGHESTMODSEQ))\r\n",
            answer,
        )
    }

    #[test]
    fn a_forbidden_code_stops_the_next_command() {
        let script = b"a1 UID STORE 1:2 +FLAGS.SILENT (\\Deleted)\r\n=EXPECT-NO-CODE MESSAGELIMIT\r\na2 UID EXPUNGE 1:2\r\n";
        for reply in [
            b"a1 OK [messagelimit 1 2] partial\r\n".as_slice(),
            b"* NO [MESSAGELIMIT 1 2] partial\r\na1 OK [EXPUNGEISSUED] done\r\n",
        ] {
            let (result, sent) = gated_commands_for(script, reply);
            assert!(matches!(result, Ok(Outcome::Rejected(_))));
            assert_eq!(
                sent,
                [b"a1 UID STORE 1:2 +FLAGS.SILENT (\\Deleted)\r\n".to_vec()]
            );
        }
        let (result, sent) = gated_commands_for(script, b"a1 OK diagnostic [MESSAGELIMIT 1 2]\r\n");
        assert!(matches!(result, Ok(Outcome::Completed)));
        assert_eq!(sent.len(), 2);
    }

    #[test]
    fn conditional_store_does_not_send_a_later_store_after_a_conflict() {
        let first = b"a1 UID STORE 1:2 (UNCHANGEDSINCE 7) +FLAGS (\\Flagged)\r\n";
        let script = [
            first.as_slice(),
            b"=EXPECT-NO-CODE MESSAGELIMIT MODIFIED\r\n",
            b"a2 UID STORE 1:2 (UNCHANGEDSINCE 7) -FLAGS ($MailFlagBit0)\r\n",
        ]
        .concat();
        for answer in [
            b"a1 OK [MODIFIED 1] conditional conflict\r\n".as_slice(),
            b"* NO [MESSAGELIMIT 1 2] limited\r\na1 OK [MODIFIED 2] conditional conflict\r\n",
        ] {
            let (result, sent) = gated_commands_for(&script, answer);
            assert!(matches!(result, Ok(Outcome::Rejected(_))));
            assert_eq!(sent, [first.to_vec()]);
        }
    }

    #[test]
    fn conditional_keyword_store_requires_both_selection_guards() {
        let script = b"a1 SELECT INBOX (CONDSTORE)\r\n=EXPECT-MODSEQ-MAILBOX 7\r\n\
                       =EXPECT-PERMANENTFLAG $MailBend_test\r\n\
                       a2 UID STORE 5 (UNCHANGEDSINCE 9) +FLAGS ($MailBend_test)\r\n";
        for (modseq, permission, accepted) in [
            ("HIGHESTMODSEQ 10", "\\*", true),
            ("HIGHESTMODSEQ 10", "\\Seen", false),
            ("NOMODSEQ", "\\*", false),
        ] {
            let answer = format!(
                "* OK [UIDVALIDITY 7] selected\r\n* OK [{modseq}] sequence\r\n\
                 * OK [PERMANENTFLAGS ({permission})] permanent flags\r\na1 OK selected\r\n"
            );
            let (result, sent) = gated_commands_for(script, answer.as_bytes());
            assert_eq!(matches!(result, Ok(Outcome::Completed)), accepted);
            assert_eq!(sent.len(), if accepted { 2 } else { 1 });
        }
    }

    #[test]
    fn modseq_guard_uses_the_ordinary_uidvalidity_refusal() {
        let stale = b"* OK [UIDVALIDITY 8] selected\r\n* OK [HIGHESTMODSEQ 10] sequence\r\na1 OK selected\r\n";
        let script = b"a1 SELECT INBOX\r\n=EXPECT * OK [UIDVALIDITY 7]\r\na2 NOOP\r\n";
        let conditional = b"a1 SELECT INBOX (CONDSTORE)\r\n=EXPECT-MODSEQ-MAILBOX 7\r\na2 NOOP\r\n";
        let (ordinary, _) = gated_commands_for(script, stale);
        let (guarded, sent) = gated_commands_for(conditional, stale);
        assert!(matches!(ordinary, Ok(Outcome::Rejected(_))));
        assert_eq!(guarded, ordinary);
        assert_eq!(sent, [b"a1 SELECT INBOX (CONDSTORE)\r\n".to_vec()]);
    }

    #[test]
    fn keyword_store_needs_uidvalidity_and_unambiguous_permanentflags_on_select() {
        let script = b"a1 SELECT INBOX\r\n=EXPECT * OK [UIDVALIDITY 7]\r\n\
                       =EXPECT-PERMANENTFLAG $MailBend_test\r\n\
                       a2 UID STORE 5 +FLAGS.SILENT ($MailBend_test)\r\n";
        let validity = b"* OK [UIDVALIDITY 7] selected\r\n";
        let wildcard = b"* OK [PERMANENTFLAGS (\\Seen \\*)] allowed\r\n";
        for (snapshot, permitted) in [
            (wildcard.as_slice(), true),
            (b"* ok [permanentflags ($MAILBEND_TEST)] allowed\r\n", true),
            (
                b"* OK [PERMANENTFLAGS ($MailBend_test_other)] denied\r\n",
                false,
            ),
            (
                b"* OK [ALERT] [PERMANENTFLAGS (\\*)] not a response code\r\n",
                false,
            ),
            (
                b"* OK [PERMANENTFLAGS (\\*)] first\r\n* OK [PERMANENTFLAGS ()] second\r\n",
                false,
            ),
            (
                b"* OK [PERMANENTFLAGS (\\* \"quoted\")] malformed\r\n",
                false,
            ),
            (b"", false),
        ] {
            let answer = [validity.as_slice(), snapshot, b"a1 OK done\r\n"].concat();
            let (result, commands) = gated_commands_for(script, &answer);
            assert_eq!(
                matches!(result, Ok(Outcome::Completed)),
                permitted,
                "{result:?}"
            );
            assert_eq!(commands.len(), if permitted { 2 } else { 1 });
        }
        let answer = [
            wildcard.as_slice(),
            b"* OK [UIDVALIDITY 8] stale\r\na1 OK done\r\n",
        ]
        .concat();
        let (result, commands) = gated_commands_for(script, &answer);
        assert!(matches!(result, Ok(Outcome::Rejected(_))));
        assert_eq!(commands, [b"a1 SELECT INBOX\r\n".to_vec()]);
    }

    #[test]
    fn one_complete_capability_snapshot_allows_the_extension_command() {
        let (result, commands) =
            gated_commands(b"* CAPABILITY IMAP4rev1 list-status condstore\r\na1 OK done\r\n");
        assert!(matches!(result, Ok(Outcome::Completed)));
        assert_eq!(commands.len(), 2);
    }

    #[test]
    fn bare_lf_in_an_untagged_line_stops_the_imap_script() {
        let (result, commands) = gated_commands(
            b"* 1 EXISTS\n* CAPABILITY IMAP4rev1 LIST-STATUS CONDSTORE\r\na1 OK done\r\n",
        );
        assert_eq!(
            result.map_err(|exit| exit.failure),
            Err(crate::Failure::Protocol)
        );
        assert_eq!(commands, [b"a1 CAPABILITY\r\n".to_vec()]);
    }

    #[test]
    fn invalid_capability_evidence_never_sends_the_extension_command() {
        for answer in [
            b"* OK [ALERT] LIST-STATUS CONDSTORE\r\na1 OK done\r\n".as_slice(),
            b"* CAPABILITY IMAP4rev1 LIST-STATUS\r\n* CAPABILITY CONDSTORE\r\na1 OK done\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE\r\n* CAPABILITY LIST-STATUS CONDSTORE\r\na1 OK done\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE\r\n* CAPABILITY {0}\r\n\r\na1 OK done\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE\r\n*CAPABILITY CONDSTORE\r\na1 OK done\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE\r\n*\tCAPABILITY CONDSTORE\r\na1 OK done\r\n",
            b"* CAPABILITY LIST-STATUS CONDSTORE\r\na1 NO refused\r\n",
            b"* 1 FETCH (BODY[] {36}\r\n* CAPABILITY LIST-STATUS CONDSTORE\r\n)\r\na1 OK done\r\n",
            b"a1 OK [CAPABILITY LIST-STATUS CONDSTORE] done\r\n",
        ] {
            let (result, commands) = gated_commands(answer);
            assert!(
                matches!(result, Ok(Outcome::Rejected(_))),
                "{answer:?}: {result:?}"
            );
            assert_eq!(commands, [b"a1 CAPABILITY\r\n".to_vec()], "{answer:?}");
        }
    }

    /// Runs `login` against a server that reads the LOGIN line, then sends
    /// `answer` (if any) and closes the connection.
    fn login_against(answer: &'static [u8]) -> Result<(), Exit> {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let addr = listener.local_addr().expect("addr");
        let server = std::thread::spawn(move || {
            let (peer, _) = listener.accept().expect("accept");
            let mut reader = BufReader::new(peer);
            let mut line = Vec::new();
            reader.read_until(b'\n', &mut line).expect("read LOGIN");
            reader.get_mut().write_all(answer).expect("answer");
        });
        let creds = Credentials {
            user: Zeroizing::new(b"user@example.com".to_vec()),
            pass: Zeroizing::new(b"fixture-password".to_vec()),
            _drop_witness: None,
        };
        let socket = TcpStream::connect(addr).expect("connect");
        socket
            .set_read_timeout(Some(std::time::Duration::from_secs(5)))
            .expect("read timeout");
        socket
            .set_write_timeout(Some(std::time::Duration::from_secs(5)))
            .expect("write timeout");
        let mut conn = Connection::new(socket);
        let result = login(&mut conn, &creds);
        drop(conn);
        server.join().expect("server");
        result
    }

    #[test]
    fn a_rejected_login_is_an_authentication_failure() {
        assert_eq!(
            login_against(b"L NO [AUTHENTICATIONFAILED] invalid\r\n"),
            Err(Exit::auth("IMAP login rejected").with_auth_reason(AuthReason::Credentials))
        );
    }

    #[test]
    fn a_connection_closed_during_login_is_a_protocol_failure() {
        assert_eq!(
            login_against(b""),
            Err(Exit::protocol("server closed the connection during login"))
        );
    }

    #[test]
    fn a_bye_during_login_is_fixed_evidence_not_a_credential_failure() {
        assert_eq!(
            login_against(b"* BYE [UNAVAILABLE] fixture-password\r\n"),
            Err(Exit::protocol("server closed the connection during login")
                .with_auth_reason(AuthReason::Temporary))
        );
    }

    #[test]
    fn a_tagged_login_answer_takes_precedence_over_an_untagged_bye() {
        for (answer, reason) in [
            (
                b"* BYE fixture-password\r\nL NO [AUTHENTICATIONFAILED] invalid\r\n".as_slice(),
                AuthReason::Credentials,
            ),
            (
                b"* BYE [UNAVAILABLE] fixture-password\r\nL NO invalid\r\n",
                AuthReason::Credentials,
            ),
            (
                b"* BYE [AUTHENTICATIONFAILED] fixture-password\r\nL NO [UNAVAILABLE] later\r\n",
                AuthReason::Temporary,
            ),
            (
                b"* BYE [UNAVAILABLE] fixture-password\r\nL BAD invalid\r\n",
                AuthReason::Unknown,
            ),
        ] {
            assert_eq!(
                login_against(answer),
                Err(Exit::auth("IMAP login rejected").with_auth_reason(reason))
            );
        }
        assert_eq!(
            login_against(b"* BYE [UNAVAILABLE] fixture-password\r\nL OK completed\r\n"),
            Ok(())
        );
    }

    #[test]
    fn the_first_login_bye_is_retained_until_a_tagged_answer_or_eof() {
        assert_eq!(
            login_against(
                b"* BYE [UNAVAILABLE] first\r\n* OK unrelated\r\n* BYE [LIMIT] second\r\n"
            ),
            Err(Exit::protocol("server closed the connection during login")
                .with_auth_reason(AuthReason::Temporary))
        );
        assert_eq!(
            login_against(
                b"* BYE [UNAVAILABLE] first\r\n* BYE [LIMIT] second\r\nL NO rejected\r\n"
            ),
            Err(Exit::auth("IMAP login rejected").with_auth_reason(AuthReason::Credentials))
        );
    }

    #[test]
    fn a_codeless_login_bye_does_not_claim_a_temporary_refusal() {
        assert_eq!(
            login_against(b"* BYE fixture-password mailbend-auth: temporary\r\n"),
            Err(Exit::protocol("server closed the connection during login")
                .with_auth_reason(AuthReason::Unknown))
        );
    }

    #[test]
    fn login_refusals_keep_the_exit_status_and_only_the_allow_listed_reason() {
        for (line, reason) in [
            (
                b"L NO [UNAVAILABLE] fixture-password\r\n".as_slice(),
                AuthReason::Temporary,
            ),
            (b"L NO [INUSE] fixture-password\r\n", AuthReason::InUse),
            (b"L NO [LIMIT] fixture-password\r\n", AuthReason::Limit),
            (b"L NO fixture-password\r\n", AuthReason::Credentials),
            (b"L BAD fixture-password\r\n", AuthReason::Unknown),
        ] {
            let result = login_against(line);
            assert_eq!(
                result,
                Err(Exit::auth("IMAP login rejected").with_auth_reason(reason))
            );
        }
    }
}
