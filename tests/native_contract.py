"""Arguments for tests that invoke a native helper without the core."""

from pathlib import Path
import re

source = Path(__file__).resolve().parents[1] / "src/helper-contract-version.bend"
lines = source.read_text(encoding="utf-8").rstrip().splitlines()
version = re.fullmatch(r'  "([1-9][0-9]{0,4})"', lines[-1]) if lines else None
if (len(lines) < 2 or lines[-2].rstrip() != "def version() -> String:"
        or not version or int(version[1]) > 65535):
    raise ValueError(f"{source} must define the native contract number")
CONTRACT_ARG = f"--contract={version[1]}"

if __name__ == "__main__":
    print(CONTRACT_ARG)
