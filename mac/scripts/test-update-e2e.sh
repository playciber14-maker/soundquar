#!/bin/bash
# End-to-end test of the Mac update path, on test builds only:
#   bundle id com.local.soundquar.updtest (never the real app's settings), a throwaway key, a local server,
#   the "old" 0.9.0 replaced in a temporary folder by the "new" 0.9.1 and started again.
# Then the refusals: another key, a changed file, an interrupted download, an older version, an old app under a new
# number, a read-only folder. Each time the old app must stay as it was.
#   ./scripts/test-update-e2e.sh        (takes a few minutes: two test builds)
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/sq-update-e2e.XXXXXX")
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); echo "  ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $1"; }
SERVER=""
cleanup() {
  [ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null; chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"
  # empty lock files SwiftPM leaves in the temporary folder for the test build folder
  rm -f "$(getconf DARWIN_USER_TEMP_DIR)"/*"$(basename "$T")"_swiftpm*.lock 2>/dev/null
}
trap cleanup EXIT

echo "== test keys and builds in $T"
PUB=$(swift scripts/update-keygen.swift "$T/keys") || exit 1
OTHERPUB=$(swift scripts/update-keygen.swift "$T/otherkeys") || exit 1
build() { SQ_TEST_BUILD=1 SQ_BUNDLE_ID=com.local.soundquar.updtest SQ_VERSION="$1" SQ_OUT="$2" SQ_SCRATCH="$T/swiftpm" \
  ./scripts/build-app.sh >"$T/build-$1.log" 2>&1 || { echo "build $1 failed, see log:"; tail -20 "$T/build-$1.log"; exit 1; }; }
build 0.9.0 "$T/old"
build 0.9.1 "$T/new"
build 0.8.9 "$T/older"
echo "  built 0.8.9, 0.9.0, 0.9.1"

python3 -I scripts/e2e-server.py "$T/srv" "$T/port" 2>"$T/server.log" & SERVER=$!
mkdir -p "$T/srv"
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
PORT=$(cat "$T/port"); URL="http://127.0.0.1:$PORT"
echo "Test notes" > "$T/notes.md"

# make <case> <app> <version> [key]  -> $T/srv/<case>/latest.json and the zip
mkupd() {
  local key="${4:-$T/keys/mac-ed25519.key}"
  SQ_APP="$2" SQ_UPDATE_OUT="$T/srv/$1" SQ_SIGNING_KEY="$key" SQ_UPDATE_BASE_URL="$URL/$1" \
    ./scripts/make-update.sh "$3" "$T/notes.md" >"$T/make-$1.log" 2>&1 || { echo "make-update $1 failed:"; cat "$T/make-$1.log"; exit 1; }
}
install_old() { chmod -R u+w "$T/apps" 2>/dev/null; rm -rf "$T/apps"; mkdir -p "$T/apps"; ditto "$T/old/SoundQuar.app" "$T/apps/SoundQuar.app"; }
plist_version() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Contents/Info.plist" 2>/dev/null; }
json() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get(sys.argv[2], ""))' "$1" "$2" 2>/dev/null; }
# run <case> [pubkey]: the old app checks <case>/latest.json and tries to update itself
run() {
  rm -f "$T/report.json" "$T/report.json".*
  SQ_UPDATE_MANIFEST="$URL/$1/latest.json" SQ_UPDATE_PUBKEY="${2:-$PUB}" \
    "$T/apps/SoundQuar.app/Contents/MacOS/SoundQuar" --update-e2e "$T/report.json"
}
expect_refused() {   # expect_refused <name> <error-substring>
  local code=$1; shift
  local name=$1 want=$2
  local err; err=$(json "$T/report.json" error)
  local hit=0 w
  IFS='|' read -ra alts <<<"$want"
  for w in "${alts[@]}"; do [[ -n "$err" && "$err" == *"$w"* ]] && hit=1; done
  if [ "$code" -ne 0 ] && [ "$hit" = 1 ]; then ok "$name refused ($err)"; else bad "$name: exit $code, error '$err', wanted '$want'"; fi
  [ "$(plist_version "$T/apps/SoundQuar.app")" = "0.9.0" ] && codesign --verify --deep --strict "$T/apps/SoundQuar.app" 2>/dev/null \
    && ok "$name: old app untouched" || bad "$name: old app changed"
  [ "$(ls -A "$T/apps")" = "SoundQuar.app" ] && ok "$name: no leftovers" || bad "$name: leftovers $(ls -A "$T/apps")"
}

echo "== the update itself"
mkupd good "$T/new/SoundQuar.app" 0.9.1
install_old

run good; CODE=$?
[ "$CODE" -eq 0 ] && ok "old app finished the update (exit 0)" || bad "update failed: $(cat "$T/report.json" 2>/dev/null)"
for _ in $(seq 150); do [ -s "$T/report.json" ] && break; sleep 0.2; done
[ "$(json "$T/report.json" result)" = "started" ] && ok "the new app was started after the swap" || bad "the new app did not report (report: $(cat "$T/report.json" 2>/dev/null))"
[ "$(json "$T/report.json" version)" = "0.9.1" ] && ok "the started app is 0.9.1" || bad "started version $(json "$T/report.json" version)"
[ "$(json "$T/report.json" path)" = "$(cd "$T/apps" && pwd -P)/SoundQuar.app" ] || [ "$(json "$T/report.json" path)" = "$T/apps/SoundQuar.app" ] \
  && ok "it runs from the same place" || bad "started from $(json "$T/report.json" path)"
[ "$(plist_version "$T/apps/SoundQuar.app")" = "0.9.1" ] && ok "0.9.1 is on disk" || bad "on disk: $(plist_version "$T/apps/SoundQuar.app")"
codesign --verify --deep --strict "$T/apps/SoundQuar.app" 2>/dev/null && ok "codesign --verify --deep --strict" || bad "codesign of the new app"
Q=$(xattr -r "$T/apps/SoundQuar.app" 2>/dev/null | grep -c com.apple.quarantine)
[ "$Q" = "0" ] && ok "no quarantine attribute on the new app" || bad "quarantine on $Q files"
ZX=$(cat "$T/report.json.zip-xattrs" 2>/dev/null)
[[ "$ZX" != *quarantine* ]] && ok "the download had no quarantine attribute ($ZX)" || bad "the download was quarantined: $ZX"
[ "$(ls -A "$T/apps")" = "SoundQuar.app" ] && ok "the old copy is gone, nothing else left" || bad "leftovers: $(ls -A "$T/apps")"
WF=$(json "$T/report.json.replaced" workFolder)
[ -n "$WF" ] && [ ! -e "$WF" ] && ok "the temporary folder is removed" || bad "temporary folder left: $WF"
cmp -s "$T/apps/SoundQuar.app/Contents/MacOS/SoundQuar" "$T/new/SoundQuar.app/Contents/MacOS/SoundQuar" && ok "the binary is the new one" || bad "binary differs from the new build"

echo "== refusals (the old app must stay)"
install_old; run good "$OTHERPUB"; expect_refused $? "another key in the app" badSignature
mkupd otherkey "$T/new/SoundQuar.app" 0.9.1 "$T/otherkeys/mac-ed25519.key"
install_old; run otherkey; expect_refused $? "file signed by another key" badSignature
mkupd tampered "$T/new/SoundQuar.app" 0.9.1
Z="$T/srv/tampered/SoundQuar_0.9.1_macOS_arm64.zip"
python3 -c 'import sys; p=sys.argv[1]; b=bytearray(open(p,"rb").read()); b[len(b)//2]^=0xff; open(p,"wb").write(bytes(b))' "$Z"
install_old; run tampered; expect_refused $? "a changed file" badSignature
mkupd interrupted "$T/new/SoundQuar.app" 0.9.1
python3 - "$T/srv/interrupted/latest.json" "$URL" <<'PY'
import json, sys
p, url = sys.argv[1], sys.argv[2]
m = json.load(open(p))
e = m["platforms"]["darwin-aarch64"]
e["url"] = e["url"].replace(url + "/interrupted/", url + "/cut/interrupted/")   # the server sends half and hangs up
json.dump(m, open(p, "w"))
PY
install_old; run interrupted; expect_refused $? "an interrupted download" incomplete
mkupd older "$T/older/SoundQuar.app" 0.8.9
install_old; run older; expect_refused $? "an older version (rollback)" notNewer
mkupd same "$T/old/SoundQuar.app" 0.9.0
install_old; run same; expect_refused $? "the same version" notNewer
# a genuinely signed old app offered under a new number: the version inside does not match
mkupd oldasnew "$T/new/SoundQuar.app" 0.9.1
cp "$T/srv/same/SoundQuar_0.9.0_macOS_arm64.zip" "$T/srv/oldasnew/SoundQuar_0.9.1_macOS_arm64.zip"
install_old; run oldasnew; expect_refused $? "the 0.9.0 file under number 0.9.1 (old signature)" "badSignature|incomplete|tooBig"
mkdir -p "$T/srv/resigned"
cp "$T/srv/same/SoundQuar_0.9.0_macOS_arm64.zip" "$T/srv/resigned/x.zip"
S=$(swift scripts/update-sign.swift sign "$T/srv/resigned/x.zip" 0.9.1 "$T/keys/mac-ed25519.key")
python3 - "$S" "$T/srv/resigned/latest.json" "$URL/resigned/x.zip" <<'PY'
import json, sys
s = json.loads(sys.argv[1])
m = {"version": "0.9.1", "notes": "", "platforms": {"darwin-aarch64": {"url": sys.argv[3], "signature": s["signature"], "sha256": s["sha256"], "size": s["size"]}}}
json.dump(m, open(sys.argv[2], "w"))
PY
install_old; run resigned; expect_refused $? "a 0.9.0 app signed as 0.9.1" wrongApp
install_old; chmod 555 "$T/apps"; run good; CODE=$?; chmod 755 "$T/apps"
expect_refused $CODE "a read-only folder" notWritable
mkdir -p "$T/srv/broken"; echo '{"version": "0.9.1", "platf' > "$T/srv/broken/latest.json"
install_old; run broken; expect_refused $? "a broken manifest" notJSON
install_old; run nothing-here; expect_refused $? "a missing manifest (404)" httpStatus

echo "== $PASS passed, $FAIL failed"
pkill -f "$T/apps/SoundQuar.app/Contents/MacOS/SoundQuar" 2>/dev/null
kill "$SERVER" 2>/dev/null; wait "$SERVER" 2>/dev/null; SERVER=""
[ "$FAIL" -eq 0 ]
