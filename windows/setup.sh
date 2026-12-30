#!/bin/bash
# Adds what's needed to build the Windows .exe from this Mac. Run ../setup.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -x vendor/rust/bin/cargo && -d vendor/tinyasr ]] || {
  echo "Needs the private Rust in vendor/rust. Run ./setup.sh first (without another cargo on PATH)."; exit 1; }
[[ -d vendor/rust/lib/rustlib/x86_64-pc-windows-gnu/lib/self-contained ]] && { echo "Already set up."; exit 0; }
while read -r name sha; do
  f=$name-1.101.0-x86_64-pc-windows-gnu
  echo "Downloading $f"
  curl -fsSL "https://static.rust-lang.org/dist/2026-12-24/$f.tar.xz" -o "vendor/dl/$f.tar.xz"
  echo "$sha  vendor/dl/$f.tar.xz" | shasum -a 256 -c --status || { rm "vendor/dl/$f.tar.xz"; echo "Checksum mismatch: $f"; exit 1; }
  tar -xf "vendor/dl/$f.tar.xz" -C vendor/dl
  "vendor/dl/$f/install.sh" --prefix="$PWD/vendor/rust" --disable-ldconfig >/dev/null
  rm -rf "vendor/dl/$f" "vendor/dl/$f.tar.xz"
done <<'LIST'
rust-std 5ea6ae34ad54afa4a0c1a754777b1158672b4dba4e6f903f50c8e4d4616b306d
rust-mingw e7c3d3faa0fe5a80b1b8014e9b27ec1a91af83793c10e0320833164939bd989a
LIST
echo "Done. Now run windows/build.sh"
