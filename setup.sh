#!/bin/bash
# Downloads TinyASR (source + English model) and builds its static library.
# The only step that needs the internet. Everything lands in ./vendor.
set -euo pipefail
cd "$(dirname "$0")"

[[ "$(uname -sm)" == "Darwin arm64" ]] || { echo "Needs an Apple Silicon Mac."; exit 1; }

TINYASR_REV=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
MODEL_REV=0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239
HF=https://huggingface.co/TelegramMessenger/TinyASR/resolve/$MODEL_REV/models
RUST=https://static.rust-lang.org/dist/2026-12-24
mkdir -p vendor/dl vendor/models

fetch() { # url sha256 dest
  [[ -f "$3" ]] && echo "$2  $3" | shasum -a 256 -c --status && return
  echo "Downloading ${1##*/}"
  curl -fL --progress-bar "$1" -o "$3"
  echo "$2  $3" | shasum -a 256 -c --status || { rm -f "$3"; echo "Checksum mismatch: $1"; exit 1; }
}

# Rust: use an installed one, else a private copy in vendor/rust.
if command -v cargo >/dev/null; then
  CARGO=cargo
else
  if [[ ! -x vendor/rust/bin/cargo ]]; then
    while read -r name sha; do
      f=$name-1.101.0-aarch64-apple-darwin
      fetch "$RUST/$f.tar.xz" "$sha" "vendor/dl/$f.tar.xz"
      tar -xf "vendor/dl/$f.tar.xz" -C vendor/dl
      "vendor/dl/$f/install.sh" --prefix="$PWD/vendor/rust" --disable-ldconfig >/dev/null
      rm -rf "vendor/dl/$f" "vendor/dl/$f.tar.xz"
    done <<'LIST'
rustc 363255fc6383e76914f449499d3262fffa7cedbd1f3141f43a042656372ed1f4
cargo b0605e3bfa84d23e6566f91c8b7451b75f45ea20bb43ebb86c646c48ddfc6d37
rust-std 7122678529507c84881fe191fa2be6d28014b9cbf73723853d161680bffe2b0d
LIST
  fi
  export PATH="$PWD/vendor/rust/bin:$PATH" CARGO_HOME="$PWD/vendor/cargo-home"
  CARGO=cargo
fi

# Library source only: a full clone would pull 1.3 GB of models.
if [[ "$(git -C vendor/tinyasr rev-parse HEAD 2>/dev/null)" != "$TINYASR_REV" || ! -d vendor/tinyasr/.git ]]; then
  rm -rf vendor/tinyasr
  git init -q vendor/tinyasr
  git -C vendor/tinyasr remote add origin https://github.com/dkaraush/tinyasr.git
  git -C vendor/tinyasr sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /LICENSE
  git -C vendor/tinyasr fetch -q --depth 1 --filter=blob:none origin "$TINYASR_REV"
  git -C vendor/tinyasr checkout -q FETCH_HEAD
fi
(cd vendor/tinyasr && MACOSX_DEPLOYMENT_TARGET=13.0 $CARGO build --release --features c-api)

while read -r name sha; do
  fetch "$HF/$name.gz" "$sha" "vendor/dl/$name.gz"
  gunzip -c "vendor/dl/$name.gz" > "vendor/models/$name"
done <<'LIST'
en-ru-uk.tzf 5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53
silero_vad.onnx 4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13
tinypar.tpar cc84c450dd4e4fd84932e09f1e4154cced22ce2026a2e949d26ceeca072a4d50
LIST
echo "Done. Now run ./build.sh"
