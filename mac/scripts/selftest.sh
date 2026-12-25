#!/bin/bash
# Runs the app's own checks in six shares side by side (the ones that play sound wait for it in real time).
#   ./scripts/selftest.sh [SoundQuar.app]
set -u
cd "$(dirname "$0")/.."
BIN="${1:-build/SoundQuar.app}/Contents/MacOS/SoundQuar"
OUT="$(mktemp -d)"
for part in player change flow access queue rest; do
  ( SQ_SELFTEST_PART=$part "$BIN" --selftest > "$OUT/$part.log" 2>&1; echo $? > "$OUT/$part.exit" ) &
done
wait
bad=0
for part in player change flow access queue rest; do
  grep -E "^FAIL|SELFTEST" "$OUT/$part.log" | sed "s/^/$part: /"
  [ "$(cat "$OUT/$part.exit")" = 0 ] || { bad=1; echo "$part: exit $(cat "$OUT/$part.exit")"; tail -3 "$OUT/$part.log"; }
done
rm -rf "$OUT"
exit $bad
