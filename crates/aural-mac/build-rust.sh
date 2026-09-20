#!/bin/bash
set -euo pipefail
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"

ROOT="$(cd "$SRCROOT/../.." && pwd)"
OUT="$SRCROOT/build"
mkdir -p "$OUT"
cd "$ROOT"

LIBS=()
for arch in ${ARCHS:-arm64}; do
  case "$arch" in
    arm64)  triple=aarch64-apple-darwin ;;
    x86_64) triple=x86_64-apple-darwin ;;
    *) echo "unsupported arch $arch"; exit 1 ;;
  esac
  cargo build --release -p aural-ffi --target "$triple"
  LIBS+=("target/$triple/release/libaural_ffi.a")
done

lipo -create "${LIBS[@]}" -output "$OUT/libaural_ffi.a"
