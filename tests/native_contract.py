"""Arguments for tests that invoke a native helper without the core."""

from pathlib import Path
import re

source = Path(__file__).resolve().parents[1] / "src/helper-contract-version.bend"
version = re.fullmatch(
    r'.*\ndef version\(\) -> String:\n  "([1-9][0-9]{0,4})"\s*',
    source.read_text(encoding="utf-8"),
    flags=re.DOTALL,
)
if not version:
    raise ValueError(f"{source} must define the native contract number")
CONTRACT_ARG = f"--contract={version[1]}"

if __name__ == "__main__":
    print(CONTRACT_ARG)
