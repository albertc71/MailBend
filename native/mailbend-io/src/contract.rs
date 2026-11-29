//! Compatibility check before a helper enters its operating mode.

use std::ffi::OsString;

const PREFIX: &str = "--contract=";
const VERSION: &str = env!("MAILBEND_BUILD_CONTRACT");
pub const ARGUMENT: &str = concat!("--contract=", env!("MAILBEND_BUILD_CONTRACT"));

pub fn modes(args: &[OsString], allow_readiness: bool) -> Result<&[OsString], String> {
    if allow_readiness
        && let [_, mode] = args
        && mode == "--check"
    {
        return Ok(&args[1..]);
    }
    let supplied = args
        .get(1)
        .and_then(|arg| arg.as_encoded_bytes().strip_prefix(PREFIX.as_bytes()));
    let description = match supplied {
        Some(value) if value == VERSION.as_bytes() => return Ok(&args[2..]),
        Some(value) if (1..=5).contains(&value.len()) && value.iter().all(u8::is_ascii_digit) => {
            // Limit feedback to a short decimal even when argv contains private data.
            std::str::from_utf8(value).unwrap_or("an invalid number")
        }
        Some(_) => "an invalid number",
        None => "no number",
    };
    Err(format!(
        "helper contract mismatch: helper expects {VERSION}, core supplied {description}; \
        reinstall MailBend with scripts/install.sh or rebuild the core and helpers together"
    ))
}
