//! mailbend-attach: MailBend's local file access, safely.
//!
//!   mailbend-attach <dir> <path> <max-bytes>                 > file bytes
//!   mailbend-attach check <attach-dir> <download-dir>       > fixed platform facts
//!   mailbend-attach count <state-dir> <limit> <utc-day>      > ok <n> | full <n>
//!   mailbend-attach count-changes <state-dir> <limit> <weight> <check|reserve>
//!                                                          > ok | full
//!   mailbend-attach save <attach-dir> <download-dir> <name> <max-bytes> <path-list>
//!                                                            < file bytes
//!
//! The read form reads one attachment (`read.rs`); check reports local
//! prerequisites (`check.rs`); count reserves one send in the daily counter
//! (`count.rs`); save writes one downloaded attachment (`save.rs`).
//! What they share is in `dirs.rs`.
//! Kept apart from mailbend-tls so the credential-bearing helper never
//! touches files: this program opens no connection, and after checking the
//! contract it re-executes itself with an empty environment. How files are opened,
//! and which are refused, is specified in native/README.md ("Attachments",
//! "Send counter", "Downloads"); each step is documented where it is done.
//!
//! Exit status: 0 ok (for `count`, also when the limit is reached; for
//! `check`, also when a prerequisite is unavailable), 2 refused or unreadable
//! (the reason is on stderr), or 3 for file input refused with
//! `--file-refusal-status`.

use std::ffi::OsString;
use std::os::unix::ffi::OsStrExt;
use std::process::ExitCode;

use mailbend_io::contract;
use mailbend_io::env::reexec_with;
use mailbend_io::report::report;

mod check;
mod count;
mod dirs;
mod read;
mod save;

const PROGRAM: &str = "mailbend-attach";
const EX_REFUSED: u8 = 2;
const EX_FILE_REFUSED: u8 = 3;
const FILE_REFUSAL_FLAG: &str = "--file-refusal-status";
const USAGE: &str = "usage: mailbend-attach <dir> <path> <max-bytes> | \
                     mailbend-attach check <attach-dir> <download-dir> | \
                     mailbend-attach count <state-dir> <limit> <utc-day> | \
                     mailbend-attach count-changes <state-dir> <limit> <weight> \
                     <check|reserve> | \
                     mailbend-attach save <attach-dir> <download-dir> <name> <max-bytes> \
                     <path-list>";

type Refusal = String;

enum FileRefusal {
    Input(String),
    Other(String),
}

impl From<String> for FileRefusal {
    fn from(reason: String) -> Self {
        Self::Other(reason)
    }
}

fn main() -> ExitCode {
    // A panic must not print its payload, which could hold file names.
    std::panic::set_hook(Box::new(|_| {
        report(PROGRAM, "internal error");
        std::process::exit(i32::from(EX_REFUSED))
    }));
    let args: Vec<OsString> = std::env::args_os().collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err((code, reason)) => {
            report(PROGRAM, reason);
            ExitCode::from(code)
        }
    }
}

fn run(args: &[OsString]) -> Result<(), (u8, String)> {
    let refused = |reason| (EX_REFUSED, reason);
    let modes = contract::modes(args, false).map_err(refused)?;
    // No variable is kept: everything the forms need is in their arguments.
    reexec_with(args, &[]).map_err(refused)?;
    let (typed, modes) = match modes {
        [flag, _, _, _] if flag == FILE_REFUSAL_FLAG => (true, &modes[1..]),
        [flag, mode, _, _, _, _, _] if flag == FILE_REFUSAL_FLAG && mode == "save" => {
            (true, &modes[1..])
        }
        _ => (false, modes),
    };
    run_mode(modes).map_err(|error| match error {
        FileRefusal::Input(reason) if typed => (EX_FILE_REFUSED, reason),
        FileRefusal::Input(reason) | FileRefusal::Other(reason) => refused(reason),
    })
}

fn run_mode(modes: &[OsString]) -> Result<(), FileRefusal> {
    match modes {
        [mode, attach, download] if mode == "check" => {
            check::check_platform(attach.as_bytes(), download.as_bytes())
                .map_err(FileRefusal::Other)
        }
        [mode, dir, limit, day] if mode == "count" => {
            count::count_send(dir.as_bytes(), limit.as_bytes(), day.as_bytes())
                .map_err(FileRefusal::Other)
        }
        [mode, dir, limit, weight, action] if mode == "count-changes" => count::count_changes(
            dir.as_bytes(),
            limit.as_bytes(),
            weight.as_bytes(),
            action.as_bytes(),
        )
        .map_err(FileRefusal::Other),
        [mode, attach, download, name, max, paths] if mode == "save" => save::save_download(
            attach.as_bytes(),
            download.as_bytes(),
            name.as_bytes(),
            max.as_bytes(),
            paths.as_bytes(),
        ),
        [dir, path, max]
            if dir != "count" && dir != "count-changes" && dir != "save" && dir != "check" =>
        {
            read::read_attachment(dir.as_bytes(), path.as_bytes(), max.as_bytes())
        }
        _ => Err(USAGE.to_string().into()),
    }
}
