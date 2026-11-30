#!/bin/sh
# Installs the ClipBridge agent on macOS or Linux, and starts it now and at login.
#
#   curl -fsSL https://github.com/HaydenKaufmann/clipbridge/releases/latest/download/install.sh | sh
#
# Each release carries this script, so it always matches the binaries next to it.
# Downloads the latest release for this computer, checks it against the
# release's SHA256SUMS, puts it in ~/.local/bin and runs `clipbridge-agent install`.
# No administrator rights needed. Run it again to update.
set -eu

repo="HaydenKaufmann/clipbridge"
# CLIPBRIDGE_AGENT_BASE: another place to download from (for testing).
base="${CLIPBRIDGE_AGENT_BASE:-https://github.com/$repo/releases/latest/download}"
dir="$HOME/.local/bin"

say() { printf 'clipbridge: %s\n' "$*"; }
fail() { say "$*" >&2; exit 1; }

case "$(uname -s)" in
    Darwin) os=macos ;;
    Linux) os=linux ;;
    *) fail "this installer is for macOS and Linux; on Windows use install.ps1" ;;
esac
case "$(uname -m)" in
    arm64 | aarch64) arch=aarch64 ;;
    x86_64 | amd64) arch=x86_64 ;;
    *) fail "no agent build for $(uname -m) yet" ;;
esac
if [ "$os" = linux ] && [ "$arch" != x86_64 ]; then
    fail "no Linux agent build for $arch yet"
fi
asset="clipbridge-agent-$os-$arch"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

say "downloading the agent for $os ($arch)…"
# Exits with why it failed: no release published yet (404), or the network.
fetch() {
    code=$(curl -sSL -w '%{http_code}' -o "$tmp/$1" "$base/$1") || fail "couldn't reach GitHub; check your internet connection"
    case "$code" in
        200) ;;
        404) fail "there's no agent release for $os ($arch) yet. See https://github.com/$repo/releases" ;;
        *) fail "downloading $1 failed (HTTP $code)" ;;
    esac
}
fetch "$asset"
fetch SHA256SUMS

expected=$(awk -v f="$asset" '$2 == f || $2 == "*" f { print $1 }' "$tmp/SHA256SUMS")
if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum "$tmp/$asset" | awk '{ print $1 }')
else
    actual=$(shasum -a 256 "$tmp/$asset" | awk '{ print $1 }')
fi
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "checksum mismatch; not installing"

mkdir -p "$dir"
exe="$dir/clipbridge-agent"
# Stop the running copy first, so the new one takes over.
if [ -x "$exe" ]; then
    "$exe" uninstall >/dev/null 2>&1 || true
fi
cp "$tmp/$asset" "$exe.new"
chmod 755 "$exe.new"
mv "$exe.new" "$exe"

"$exe" install
say "installed $("$exe" version)"
case ":$PATH:" in
    *":$dir:"*) ;;
    *) say "to run it yourself, add $dir to your PATH" ;;
esac
