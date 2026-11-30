//! mailbend-tls: the verified TLS transport behind MailBend.
//!
//!   mailbend-tls imap   < commands    > server transcript
//!   mailbend-tls smtp   < envelope    > server transcript
//!   mailbend-tls --check              (credential-free readiness check)
//!
//! The whole network boundary of the mail core: sockets, TLS and
//! authentication. Which commands to send, and what the answers mean, is
//! decided by the Bend core. The input formats, settings, output encoding
//! and exit statuses are specified in native/README.md ("Contract").

use std::ffi::{OsStr, OsString};
use std::os::unix::process::CommandExt;
use std::process::{Command, ExitCode};

use mailbend_io::contract;
use mailbend_io::report::report;
use mailbend_tls::{Exit, Failure, Outcome, Protocol};

const PROGRAM: &str = "mailbend-tls";

fn isolate_stdio_plan(argv: &[OsString]) -> Result<(), Exit> {
    const OPT_IN: &str = "MB_STDIO_ISOLATE_TLS";
    if std::env::var_os(OPT_IN).as_deref() == Some(OsStr::new("1")) {
        let mut command = Command::new("/proc/self/exe");
        if let Some((program, args)) = argv.split_first() {
            command.arg0(program).args(args);
        }
        // exec applies setpgid in this process, before it enters the plan.
        let _error = command.env_remove(OPT_IN).process_group(0).exec();
        return Err(Exit::usage("cannot isolate transport process group"));
    }
    Ok(())
}

fn main() -> ExitCode {
    // A panic must not print its payload, which could hold server data.
    std::panic::set_hook(Box::new(|_| {
        report(PROGRAM, "internal error");
        std::process::exit(i32::from(Failure::Protocol as u8))
    }));
    let argv: Vec<_> = std::env::args_os().collect();
    match run(&argv) {
        Ok(outcome) => {
            if let Outcome::Rejected(reason) = &outcome {
                report(PROGRAM, reason);
            }
            ExitCode::from(outcome.code())
        }
        Err(exit) => {
            if let Some(reason) = exit.auth_reason {
                report("mailbend-auth", reason.token());
            }
            if exit.transient_connect && argv.last().and_then(|arg| arg.to_str()) == Some("imap") {
                report("mailbend-connect", "transient");
            }
            report(PROGRAM, &exit.message);
            ExitCode::from(exit.code())
        }
    }
}

fn run(argv: &[OsString]) -> Result<Outcome, Exit> {
    let modes = contract::modes(argv, true).map_err(Exit::usage)?;
    let args: Vec<&str> = modes.iter().map(|a| a.to_str().unwrap_or("")).collect();
    match args.as_slice() {
        ["--check"] => Ok(Outcome::Completed),
        ["diagnose-config-imap"] => mailbend_tls::diagnostic::run(Protocol::Imap, false, false),
        ["diagnose-config-smtp"] => mailbend_tls::diagnostic::run(Protocol::Smtp, false, false),
        ["diagnose-imap"] => mailbend_tls::diagnostic::run(Protocol::Imap, true, false),
        ["diagnose-smtp"] => mailbend_tls::diagnostic::run(Protocol::Smtp, true, false),
        ["diagnose-smtp-report"] => mailbend_tls::diagnostic::run(Protocol::Smtp, true, true),
        ["imap"] => isolate_stdio_plan(argv).and_then(|()| mailbend_tls::run(Protocol::Imap)),
        ["smtp"] => isolate_stdio_plan(argv).and_then(|()| mailbend_tls::run(Protocol::Smtp)),
        _ => Err(Exit::usage("usage: mailbend-tls imap|smtp|--check")),
    }
}
