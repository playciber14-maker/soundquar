#!/bin/bash
# The whole update path through Tauri's real updater plugin, on this machine (Mac or Windows), against a local server:
# makes a throwaway signing key in a temporary folder (never the real one in ~/.soundquar-signing), signs a fake
# installer the way the release does (`tauri signer sign --app-version`), and runs the ignored Rust test
# updater::tests::update_end_to_end. It checks: the good update is offered and its signature accepted; a changed file,
# another key, an empty signature, a signature for another version or without one, an interrupted download are refused;
# older, same, pre-release versions and a release without a Windows file are not offered; a broken manifest is an error.
# What it cannot check: running the real NSIS installer on Windows (see tmp/checklist-auto-update.md).
#
#   ./scripts/test-update.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export PATH="$HOME/.cargo/bin:$PATH"
unset TAURI_SIGNING_PRIVATE_KEY TAURI_SIGNING_PRIVATE_KEY_PATH TAURI_SIGNING_PRIVATE_KEY_PASSWORD

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sq-update-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
chmod 700 "$WORK"

signer() { npx --prefix "$ROOT" tauri signer "$@" >/dev/null 2>&1; }

# two throwaway keys, no password
signer generate --ci -p "" -w "$WORK/test.key"
signer generate --ci -p "" -w "$WORK/other.key"
tr -d '\n' < "$WORK/test.key.pub" > "$WORK/pub.txt"

# a fake "installer": 300 KB of random bytes
head -c 307200 /dev/urandom > "$WORK/new.exe"

sign() { # key version-or-empty out
    if [ -n "$2" ]; then signer sign -f "$1" -p "" --app-version "$2" "$WORK/new.exe"
    else signer sign -f "$1" -p "" "$WORK/new.exe"; fi
    mv "$WORK/new.exe.sig" "$WORK/$3"
}
sign "$WORK/other.key" 0.9.1 other.sig
sign "$WORK/test.key" 0.9.0 wrongver.sig
sign "$WORK/test.key" "" nover.sig
sign "$WORK/test.key" 0.9.1 new.exe.sig.tmp
mv "$WORK/new.exe.sig.tmp" "$WORK/new.exe.sig"

# the keys are not needed any more
rm -f "$WORK/test.key" "$WORK/other.key" "$WORK/test.key.pub" "$WORK/other.key.pub"

cd src-tauri
SQ_UPDATE_TEST_DIR="$WORK" cargo test --quiet update_end_to_end -- --ignored --nocapture
echo "UPDATE E2E OK"
