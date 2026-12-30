#!/bin/bash
# Builds windows/SayFeather-windows.zip from this Mac. Run setup.sh first.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd .. && pwd)
RUSTLIB=$ROOT/vendor/rust/lib/rustlib
LIBS=$RUSTLIB/x86_64-pc-windows-gnu/lib/self-contained
[[ -d $LIBS && -f $ROOT/vendor/models/en-ru-uk.tzf ]] || { echo "Run ./setup.sh first."; exit 1; }
export PATH="$ROOT/vendor/rust/bin:$PATH" CARGO_HOME="$ROOT/vendor/cargo-home" CARGO_TARGET_DIR="$ROOT/vendor/win-target"

# Checks the speech part natively on this Mac, with the same code the .exe uses.
cargo test -q --release
cargo build -q --release
mkdir -p "$CARGO_TARGET_DIR/release/models" && cp "$ROOT"/vendor/models/* "$CARGO_TARGET_DIR/release/models/"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
say -o "$T/a.wav" --data-format=LEI16@16000 "The meeting is on Monday. Please review the budget before then."
got=$("$CARGO_TARGET_DIR/release/SayFeather" --transcribe "$T/a.wav")
echo "Speech check: $got"
[[ "$got" == *"meeting is on Monday"*"review the budget"* ]] || { echo "FAIL: wrong transcript"; exit 1; }

# Rust's own linker plus Rust's Windows libraries: no Visual Studio or MinGW needed.
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER="$RUSTLIB/aarch64-apple-darwin/bin/rust-lld"
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_RUSTFLAGS="-C linker-flavor=ld.lld -C link-self-contained=yes -L native=$LIBS"
cargo build --release --target x86_64-pc-windows-gnu

OUT=$T/SayFeather
mkdir -p "$OUT/models"
cp "$CARGO_TARGET_DIR/x86_64-pc-windows-gnu/release/SayFeather.exe" "$OUT/"
cp "$ROOT"/vendor/models/* "$OUT/models/"
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$OUT/"
rm -f SayFeather-windows.zip
(cd "$T" && zip -qr "$ROOT/windows/SayFeather-windows.zip" SayFeather)
echo "Built windows/SayFeather-windows.zip ($(du -h SayFeather-windows.zip | cut -f1))"
