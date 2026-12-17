#!/bin/bash
# Makes the signed Mac update for a release: build/update/SoundQuar_<version>_macOS_arm64.zip and its entry in
# build/update/latest.json (the Windows project adds its entry to the same latest.json). Publishes nothing.
#
#   ./scripts/build-app.sh                       # first build the version (VERSION in build-app.sh = <version>)
#   ./scripts/make-update.sh 0.9.1 notes.md      # notes.md: what is new, shown in the app (plain text)
#
# The secret key: ~/.soundquar-signing/mac-ed25519.key (or SQ_SIGNING_KEY). Its contents are never printed.
# For tests only: SQ_APP (another .app), SQ_UPDATE_OUT (another folder), SQ_UPDATE_BASE_URL (another download address).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: make-update.sh <version> <notes-file>}"
NOTES="${2:?usage: make-update.sh <version> <notes-file>}"
APP="${SQ_APP:-build/SoundQuar.app}"
OUT="${SQ_UPDATE_OUT:-build/update}"
KEY="${SQ_SIGNING_KEY:-$HOME/.soundquar-signing/mac-ed25519.key}"
BASE="${SQ_UPDATE_BASE_URL:-https://github.com/playciber14-maker/soundquar/releases/download/v$VERSION}"
TEST_URLS=()
[ -n "${SQ_UPDATE_BASE_URL:-}" ] && TEST_URLS=(--allow-test-urls)

[ -f "$NOTES" ] || { echo "no notes file $NOTES" >&2; exit 1; }
[ -f "$KEY" ] || { echo "no secret key at $KEY (see tmp/plans/soundquar-update-release.md)" >&2; exit 1; }
[ -d "$APP" ] || { echo "no $APP: run ./scripts/build-app.sh first" >&2; exit 1; }
BUILT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[ "$BUILT" = "$VERSION" ] || { echo "$APP is version $BUILT, not $VERSION: change VERSION in scripts/build-app.sh and build again" >&2; exit 1; }
codesign --verify --deep --strict "$APP"

mkdir -p "$OUT"
NAME="SoundQuar_${VERSION}_macOS_arm64.zip"
ZIP="$OUT/$NAME"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

SIGNED=$(swift scripts/update-sign.swift sign "$ZIP" "$VERSION" "$KEY")
field() { python3 -c 'import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$SIGNED" "$1"; }
SHA=$(field sha256); SIZE=$(field size); SIG=$(field signature); PUB=$(field publicKey)

# the key must be the one built into the app, else nobody could install this update
BUILTIN=$(sed -n 's/.*publicKeyBase64 = "\(.*\)".*/\1/p' Sources/SoundQuar/Update/UpdateConfig.swift)
if [ -z "${SQ_UPDATE_BASE_URL:-}" ] && [ "$PUB" != "$BUILTIN" ]; then
  echo "the secret key does not match the public key in UpdateConfig.swift: refusing" >&2; exit 1
fi
swift scripts/update-sign.swift verify "$ZIP" "$VERSION" "$SIG" "$PUB" >/dev/null

python3 scripts/update-manifest.py set-platform --manifest "$OUT/latest.json" --version "$VERSION" --notes-file "$NOTES" \
  --platform darwin-aarch64 --url "$BASE/$NAME" --signature "$SIG" --sha256 "$SHA" --size "$SIZE" ${TEST_URLS[@]+"${TEST_URLS[@]}"}
python3 scripts/update-manifest.py check --manifest "$OUT/latest.json" ${TEST_URLS[@]+"${TEST_URLS[@]}"}
echo "Mac update ready: $ZIP ($SIZE bytes, sha256 $SHA)"
echo "Next: the Windows part (soundquar-win/scripts/make-update.sh $VERSION $NOTES $(cd "$OUT" && pwd)/latest.json), then upload both files and latest.json to release v$VERSION."
