fn main() -> Result<(), &'static str> {
    println!("cargo:rerun-if-changed=../../src/helper-contract-version.bend");
    let source = include_str!("../../src/helper-contract-version.bend");
    let mut lines = source.trim_end().lines().rev();
    let number = match (lines.next(), lines.next().map(str::trim_end)) {
        (Some(value), Some("def version() -> String:")) => value
            .strip_prefix("  \"")
            .and_then(|value| value.strip_suffix('"')),
        _ => None,
    };
    let number = number
        .filter(|value| {
            !value.starts_with('0')
                && value.bytes().all(|byte| byte.is_ascii_digit())
                && value.parse::<u16>().is_ok()
        })
        .ok_or("helper-contract-version.bend must define version as a decimal string (1–65535)")?;
    println!("cargo:rustc-env=MB_BUILD_CONTRACT={number}");
    Ok(())
}
