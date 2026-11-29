fn main() {
    println!("cargo:rerun-if-changed=../../src/helper-contract-version.bend");
    let source = include_str!("../../src/helper-contract-version.bend");
    let number = source
        .trim_end()
        .split_once("def version() -> String:\n  \"")
        .and_then(|(_, value)| value.strip_suffix('"'))
        .filter(|value| {
            !value.starts_with('0')
                && value.bytes().all(|byte| byte.is_ascii_digit())
                && value.parse::<u16>().is_ok()
        });
    let Some(number) = number else {
        panic!("helper-contract-version.bend must define version as a decimal string (1–65535)");
    };
    println!("cargo:rustc-env=MAILBEND_BUILD_CONTRACT={number}");
}
