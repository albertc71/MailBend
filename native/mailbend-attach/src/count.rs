//! The count form: reserves one send in the daily send counter. How the
//! counter is opened is specified in native/README.md ("Send counter").

use std::ffi::OsStr;
use std::fs::{DirBuilder, File};
use std::io::{ErrorKind, Read, Write};
use std::os::fd::OwnedFd;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::DirBuilderExt;
use std::path::Path;

use mailbend_attach::{Reservation, parse_day, parse_limit, parse_positive, sends_on, show};
use mailbend_io::fs::{create_at, is_regular, open_at};
use nix::errno::Errno;
use nix::fcntl::{Flock, FlockArg, OFlag, ResolveFlag};
use nix::sys::stat::{Mode, fstat};

use crate::Refusal;
use crate::dirs::{open_canonical_directory, os_error_text};

/// Reserves one send for `day` in `<dir>/sends`, which holds one line per
/// send counted: under an exclusive lock, it counts the lines for `day` and,
/// below `limit`, appends one more and prints `ok <n>`; at the limit it
/// appends nothing and prints `full <n>`. The core decides what to do with
/// the answer.
pub fn count_send(dir: &[u8], limit: &[u8], day: &[u8]) -> Result<(), Refusal> {
    let limit = parse_limit(limit)?;
    let day = parse_day(day)?;
    let directory = open_state_directory(dir)?;
    let counter = open_counter(&directory, dir)?;
    let mut counter = Flock::lock(counter, FlockArg::LockExclusive)
        .map_err(|(_, errno)| counter_error("lock", dir, errno.desc()))?;
    let mut text = Vec::new();
    counter
        .read_to_end(&mut text)
        .map_err(|e| counter_error("read", dir, &os_error_text(&e)))?;
    let reservation = Reservation::new(sends_on(&text, day), limit);
    if let Reservation::Reserved(_) = reservation {
        counter
            .write_all(&[day, b"\n"].concat())
            .and_then(|()| counter.sync_data())
            .map_err(|e| counter_error("write", dir, &os_error_text(&e)))?;
    }
    writeln!(std::io::stdout(), "{reservation}").map_err(|_| "cannot write the count".to_string())
}

/// Check or reserve a positive weight against the file-locked UTC counter.
/// A check can read an existing counter, but cannot create state or spend it.
pub fn count_changes(
    dir: &[u8],
    limit: &[u8],
    day: &[u8],
    weight: &[u8],
    action: &[u8],
) -> Result<(), Refusal> {
    let limit = parse_positive(limit).ok_or("bad change limit")?;
    let day = parse_day(day)?;
    let weight = parse_positive(weight).ok_or("bad change weight")?;
    let reserve = match action {
        b"check" => false,
        b"reserve" => true,
        _ => return Err("expected check or reserve".to_string()),
    };
    let available = change_available(dir, limit, weight, reserve, || Ok(day.to_vec()))?;
    let answer = if available { "ok" } else { "full" };
    writeln!(std::io::stdout(), "{answer}").map_err(|_| "cannot write the count".to_string())
}

fn change_available(
    dir: &[u8],
    limit: u64,
    weight: u64,
    reserve: bool,
    clock: impl FnOnce() -> Result<Vec<u8>, Refusal>,
) -> Result<bool, Refusal> {
    let day = clock()?;
    let available = if weight > limit {
        false
    } else if let Some(counter) = change_counter(dir, reserve)? {
        let mut counter = Flock::lock(counter, FlockArg::LockExclusive)
            .map_err(|(_, errno)| change_error("lock", dir, errno.desc()))?;
        let mut text = Vec::new();
        counter
            .read_to_end(&mut text)
            .map_err(|e| change_error("read", dir, &os_error_text(&e)))?;
        let used = changes_on(&text, &day).ok_or_else(|| change_error("read", dir, "bad record"))?;
        let fits = weight <= limit.saturating_sub(used);
        if fits && reserve {
            counter
                .write_all(&[&day[..], b" ", weight.to_string().as_bytes(), b"\n"].concat())
                .and_then(|()| counter.sync_data())
                .map_err(|e| change_error("write", dir, &os_error_text(&e)))?;
        }
        fits
    } else {
        true
    };
    Ok(available)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn midnight_check_uses_the_day_protected_by_the_lock() -> Result<(), Refusal> {
        let root = std::env::temp_dir().join(format!("mailbend-change-midnight-{}", std::process::id()));
        std::fs::create_dir(&root).map_err(|e| e.to_string())?;
        let path = root.join("changes");
        let after_midnight = b"2026-10-07 1\n";
        let test = (|| {
            std::fs::write(&path, after_midnight).map_err(|e| e.to_string())?;
            let available = change_available(root.as_os_str().as_bytes(), 1, 1, true, || {
                let probe = File::open(&path).map_err(|e| e.to_string())?;
                match Flock::lock(probe, FlockArg::LockExclusiveNonblock) {
                    Ok(_) => Ok(b"2026-10-06".to_vec()),
                    Err((_, Errno::EWOULDBLOCK)) => Ok(b"2026-10-07".to_vec()),
                    Err((_, errno)) => Err(errno.to_string()),
                }
            })?;
            let contents = std::fs::read(&path).map_err(|e| e.to_string())?;
            Ok::<_, Refusal>((available, contents))
        })();
        std::fs::remove_dir_all(&root).map_err(|e| e.to_string())?;
        let (available, contents) = test?;
        assert!(!available, "the exhausted UTC day admitted another reservation");
        assert_eq!(contents, after_midnight);
        Ok(())
    }
}

fn changes_on(text: &[u8], day: &[u8]) -> Option<u64> {
    if text.is_empty() {
        return Some(0);
    }
    let records = text.strip_suffix(b"\n")?;
    let mut used = 0u64;
    for record in records.split(|&byte| byte == b'\n') {
        let (record_day, weight) = record.split_at_checked(10)?;
        let record_day = parse_day(record_day).ok()?;
        let weight = parse_positive(weight.strip_prefix(b" ")?)?;
        if record_day == day {
            used = used.checked_add(weight)?;
        }
    }
    Some(used)
}

fn change_error(what: &str, dir: &[u8], why: &str) -> Refusal {
    format!("cannot {what} the change counter in {}: {why}", show(dir))
}

fn change_counter(dir: &[u8], reserve: bool) -> Result<Option<File>, Refusal> {
    let path = state_path(dir)?;
    let directory = if reserve {
        open_state_directory(dir)?
    } else {
        match std::fs::canonicalize(path) {
            Ok(root) => open_canonical_directory(root.as_os_str().as_bytes())
                .map_err(|errno| state_error("open", dir, errno.desc()))?,
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(state_error("resolve", dir, &os_error_text(&e))),
        }
    };
    let flags = OFlag::O_NOCTTY | OFlag::O_NONBLOCK;
    let result = if reserve {
        create_at(
            &directory,
            b"changes",
            flags | OFlag::O_RDWR | OFlag::O_APPEND,
            counter_resolution(),
            Mode::from_bits_truncate(0o600),
        )
    } else {
        open_at(
            &directory,
            b"changes",
            flags | OFlag::O_RDONLY,
            counter_resolution(),
        )
    };
    let counter = match result {
        Ok(fd) => fd,
        Err(Errno::ENOENT) if !reserve => return Ok(None),
        Err(errno) => return Err(change_error("open", dir, errno.desc())),
    };
    let stat = fstat(&counter).map_err(|errno| change_error("open", dir, errno.desc()))?;
    if !is_regular(&stat) {
        return Err(change_error("use", dir, "not a regular file"));
    }
    Ok(Some(File::from(counter)))
}

fn counter_error(what: &str, dir: &[u8], why: &str) -> Refusal {
    format!("cannot {what} the send counter in {}: {why}", show(dir))
}

fn state_error(what: &str, dir: &[u8], why: &str) -> Refusal {
    format!("cannot {what} the state directory {}: {why}", show(dir))
}

/// The state directory, created with mode 0700 when it is missing. Like
/// MAILBEND_ATTACH_DIR, it is resolved once with realpath() and opened with
/// RESOLVE_NO_SYMLINKS.
fn state_path(dir: &[u8]) -> Result<&Path, Refusal> {
    let path = Path::new(OsStr::from_bytes(dir));
    if !path.is_absolute() {
        return Err(state_error("use", dir, "not an absolute path"));
    }
    Ok(path)
}

fn open_state_directory(dir: &[u8]) -> Result<OwnedFd, Refusal> {
    let path = state_path(dir)?;
    DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(path)
        .map_err(|e| state_error("create", dir, &os_error_text(&e)))?;
    let root =
        std::fs::canonicalize(path).map_err(|e| state_error("resolve", dir, &os_error_text(&e)))?;
    open_canonical_directory(root.as_os_str().as_bytes())
        .map_err(|errno| state_error("open", dir, errno.desc()))
}

/// `sends` beneath the state directory, created with mode 0600 when it is
/// missing; as for an attachment, no symlink or `..` may lead elsewhere,
/// and it must be a regular file.
fn open_counter(directory: &OwnedFd, dir: &[u8]) -> Result<File, Refusal> {
    let counter = create_at(
        directory,
        b"sends",
        OFlag::O_RDWR | OFlag::O_APPEND | OFlag::O_NOCTTY,
        counter_resolution(),
        Mode::from_bits_truncate(0o600),
    )
    .map_err(|errno| counter_error("open", dir, errno.desc()))?;
    let st = fstat(&counter).map_err(|errno| counter_error("open", dir, errno.desc()))?;
    if !is_regular(&st) {
        return Err(counter_error("use", dir, "not a regular file"));
    }
    Ok(File::from(counter))
}

fn counter_resolution() -> ResolveFlag {
    ResolveFlag::RESOLVE_BENEATH
        | ResolveFlag::RESOLVE_NO_SYMLINKS
        | ResolveFlag::RESOLVE_NO_MAGICLINKS
}
