#!/usr/bin/env bash
# Build static ARMv7 (musl) usbswitch binary for ejecting Realtek 0bda:1a2b driver-CD devices.
# Zero runtime dependency on EntryNav2's glibc 2.15.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT_DIR/tools/usbswitch/usbswitch.c"
OUT_DIR="$ROOT_DIR/build/usbswitch"
OUT="$OUT_DIR/usbswitch"

MUSL_TC="${MUSL_TC:-}"
if [ -z "$MUSL_TC" ]; then
  for cand in \
    "$ROOT_DIR/build/arm-linux-musleabihf-cross" \
    "$ROOT_DIR/../arm-linux-musleabihf-cross" \
    "$ROOT_DIR/../../linux_screen/arm-linux-musleabihf-cross"; do
    if [ -x "$cand/bin/arm-linux-musleabihf-gcc" ]; then
      MUSL_TC="$cand"
      break
    fi
  done
fi

if [ -n "$MUSL_TC" ] && [ -x "$MUSL_TC/bin/arm-linux-musleabihf-gcc" ]; then
  CC="$MUSL_TC/bin/arm-linux-musleabihf-gcc"
  STRIP="$MUSL_TC/bin/arm-linux-musleabihf-strip"
elif command -v arm-linux-musleabihf-gcc >/dev/null 2>&1; then
  CC="$(command -v arm-linux-musleabihf-gcc)"
  STRIP="$(command -v arm-linux-musleabihf-strip || true)"
else
  echo "ERROR: arm-linux-musleabihf-gcc not found. Set MUSL_TC=/path/to/arm-linux-musleabihf-cross." >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
"$CC" -Os -Wall -Wextra -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -static -no-pie -o "$OUT" "$SRC"
if [ -n "${STRIP:-}" ] && [ -x "$STRIP" ]; then
  "$STRIP" "$OUT"
fi
ls -lh "$OUT"
file "$OUT"
