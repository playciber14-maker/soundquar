#!/bin/bash
# Runs the app's own checks in eleven shares side by side (the ones that play sound wait for it in real time;
# "still" is the big screen on a Mac without Metal).
#   ./scripts/selftest.sh [SoundQuar.app]
set -u
cd "$(dirname "$0")/.."
BIN="${1:-build/SoundQuar.app}/Contents/MacOS/SoundQuar"
OUT="$(mktemp -d)"
export SQ_LYRICS_CASES="$PWD/scripts/lyrics-cases.json" SQ_EQ_CASES="$PWD/scripts/eq-cases.json"        # the tables of examples both versions share
for part in player change flow eq eqroute access widget queue now still rest; do
  if [ $part = still ]; then share=now metal=1; else share=$part metal=; fi
  ( SQ_SELFTEST_PART=$share ${metal:+env SQ_NO_METAL=1} "$BIN" --selftest > "$OUT/$part.log" 2>&1; echo $? > "$OUT/$part.exit" ) &
done
wait
bad=0
for part in player change flow eq eqroute access widget queue now still rest; do
  grep -E "^FAIL|SELFTEST" "$OUT/$part.log" | sed "s/^/$part: /"
  [ "$(cat "$OUT/$part.exit")" = 0 ] || { bad=1; echo "$part: exit $(cat "$OUT/$part.exit")"; tail -3 "$OUT/$part.log"; }
done
rm -rf "$OUT"
exit $bad
