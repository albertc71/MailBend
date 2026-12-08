#!/usr/bin/env sh
# Installs the pinned Bend release to ~/.bend (bin/bend, bend2, guide),
# verifying the archive's sha256 before unpacking. This is the one place the
# tested Bend version is pinned; CI and scripts/install.sh both use it.
# Linux x86_64 releases are pinned.
set -eu
BEND_VERSION=2.0.40

fail() { printf 'mailbend: %s\n' "$*" >&2; exit 1; }

# The digest comes from the pinned upstream release, not the running machine.
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)
    target=x64
    BEND_SHA256=c9ff8d67bd903fb6ad9a26b43d8a62c01021de82a44d55ce4a3dcd4732113d6b
    ;;
  *) fail "unsupported architecture or operating system; expected Linux x86_64" ;;
esac
command -v sha256sum >/dev/null 2>&1 || fail "sha256sum is needed (coreutils)"

name="bend-${BEND_VERSION}-linux-${target}.tar.gz"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'mailbend: installing Bend %s to ~/.bend (sha256-verified)\n' "$BEND_VERSION"
curl --proto '=https' --tlsv1.2 -fsSL -o "$tmp/$name" \
  "https://github.com/bendlang/bend/releases/download/v${BEND_VERSION}/$name"
echo "${BEND_SHA256}  $tmp/$name" | sha256sum -c - >/dev/null \
  || fail "Bend archive checksum mismatch; nothing was installed"
tar -xzf "$tmp/$name" -C "$tmp"
mkdir -p "$HOME/.bend/bin"
rm -rf "$HOME/.bend/bend2" "$HOME/.bend/guide"
mv "$tmp/bend/bend2" "$tmp/bend/guide" "$HOME/.bend/"
mv "$tmp/bend/bin/bend" "$HOME/.bend/bin/bend"
