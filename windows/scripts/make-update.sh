#!/bin/bash
# Makes the signed Windows update for a release: signs the NSIS installer of the version and adds its entry to the shared
# latest.json that soundcloud-mac/scripts/make-update.sh started (or starts one). Publishes nothing.
#
#   (build first, from this folder:)
#   LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 PATH="$HOME/.cargo/bin:/opt/homebrew/opt/llvm/bin:$PATH" \
#     npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc
#   ./scripts/make-update.sh 0.9.1 notes.md ../soundcloud-mac/build/update/latest.json
#
# The secret key: ~/.soundquar-signing/windows-updater.key (or SQ_SIGNING_KEY), no password. Its contents are never printed.
# It writes <installer>.sig next to the installer; upload the installer and latest.json (the .sig is inside latest.json).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export PATH="$HOME/.cargo/bin:$PATH"
unset TAURI_SIGNING_PRIVATE_KEY TAURI_SIGNING_PRIVATE_KEY_PASSWORD

VERSION="${1:?usage: make-update.sh <version> <notes-file> <latest.json>}"
NOTES="${2:?usage: make-update.sh <version> <notes-file> <latest.json>}"
MANIFEST="${3:?usage: make-update.sh <version> <notes-file> <latest.json>}"
KEY="${SQ_SIGNING_KEY:-$HOME/.soundquar-signing/windows-updater.key}"
NAME="SoundQuar_${VERSION}_x64-setup.exe"
EXE="src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/$NAME"
URL="https://github.com/playciber14-maker/soundquar/releases/download/v$VERSION/$NAME"

[ -f "$NOTES" ] || { echo "no notes file $NOTES" >&2; exit 1; }
[ -f "$KEY" ] || { echo "no secret key at $KEY (see tmp/plans/soundquar-update-release.md)" >&2; exit 1; }
[ -f "$EXE" ] || { echo "no $EXE: build version $VERSION first (version in tauri.conf.json, Cargo.toml, app/src/lib/version.ts)" >&2; exit 1; }
CONF=$(python3 -c 'import json; print(json.load(open("src-tauri/tauri.conf.json"))["version"])')
[ "$CONF" = "$VERSION" ] || { echo "tauri.conf.json says $CONF, not $VERSION" >&2; exit 1; }

# the same signing `tauri build` does with createUpdaterArtifacts, bound to the version (requireSignedVersion)
rm -f "$EXE.sig"
npx --prefix "$ROOT" tauri signer sign -f "$KEY" -p "" --app-version "$VERSION" "$EXE" >/dev/null 2>&1 \
  || { echo "signing failed" >&2; exit 1; }
[ -s "$EXE.sig" ] || { echo "no signature was written" >&2; exit 1; }

# checked the way the app will check it: the public key in tauri.conf.json, the signed version
( cd src-tauri && SQ_VERIFY_FILE="$ROOT/$EXE" SQ_VERIFY_VERSION="$VERSION" \
    cargo test --quiet verify_release_file -- --ignored >/dev/null 2>&1 ) \
  || { echo "the signature does not pass the app's check (another key than the one in tauri.conf.json?)" >&2; exit 1; }

python3 scripts/update-manifest.py set-platform --manifest "$MANIFEST" --version "$VERSION" --notes-file "$NOTES" \
  --platform windows-x86_64 --url "$URL" --signature "$(cat "$EXE.sig")"
python3 scripts/update-manifest.py check --manifest "$MANIFEST"
echo "Windows update ready: $EXE ($(wc -c < "$EXE" | tr -d ' ') bytes), entry added to $MANIFEST"
echo "Next: upload $NAME, the Mac zip and latest.json to release v$VERSION (a normal release, not a pre-release)."
