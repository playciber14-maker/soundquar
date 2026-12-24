#!/bin/bash
# Builds the Windows installer on a Mac (cargo-xwin). Use this instead of calling `tauri build` directly: the compiler writes
# the paths of the sources into the program, and with them the name of this computer's user. Here they are shortened, and the
# finished program is checked for the name.
#   ./scripts/build-win.sh      → src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/SoundQuar_<version>_x64-setup.exe
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 PATH="$HOME/.cargo/bin:/opt/homebrew/opt/llvm/bin:$PATH"
TARGET=x86_64-pc-windows-msvc
# flags are separated by 0x1F, so a path may have spaces in it; the last prefix that fits wins
S=$'\x1f'
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=home${S}--remap-path-prefix=$HOME/.cargo=cargo${S}--remap-path-prefix=$HOME/.rustup=rust${S}--remap-path-prefix=$ROOT=src"
npx tauri build --runner cargo-xwin --target "$TARGET"

EXE="src-tauri/target/$TARGET/release/soundquar-win.exe"
python3 - "$EXE" "$(id -un)" <<'PY'
import sys
data, name = open(sys.argv[1], 'rb').read().lower(), sys.argv[2].lower()
found = data.count(name.encode()) + data.count(name.encode('utf-16-le'))
print(f'the user name of this computer inside the program: {found}')
sys.exit(1 if found else 0)
PY
