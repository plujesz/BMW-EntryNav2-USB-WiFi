#!/usr/bin/env bash
# Build, strip, and CRC-verify 8812au.ko for BMW EntryNav2 (3.12.25-FR21.0 + TI R8.5 cfg80211).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
B="$ROOT_DIR/build"
PATCH="$ROOT_DIR/patches/rtl8812au-ti-r85-linux312.patch"
TC="gcc-linaro-arm-linux-gnueabihf-4.7-2013.03-20130313_linux"
CC="$B/$TC/bin/arm-linux-gnueabihf-gcc"
STRIP="$B/$TC/bin/arm-linux-gnueabihf-strip"
KSRC="$B/linux-3.12.25"

# Auto-detect dump dir (prefer dump/, fall back to older en2_dump_*)
if [ -n "${DUMP_DIR:-}" ]; then
  d="$DUMP_DIR"
elif [ -f "$ROOT_DIR/dump/Module.symvers" ]; then
  d="$ROOT_DIR/dump"
else
  d="$(ls -td "$ROOT_DIR"/en2_dump_* 2>/dev/null | head -n 1 || true)"
fi

if [ -z "$d" ] || [ ! -f "$d/Module.symvers" ]; then
  echo "ERROR: Module.symvers not found. Run ./scripts/fetch_car_dump.sh and ./scripts/extract_symvers.sh first." >&2
  exit 1
fi

echo "=== 1. Prepare Linux 3.12.25 headers (-FR21.0) ==="
cd "$KSRC"
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-FR21.0"/' .config
make ARCH=arm CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" HOSTCFLAGS="-fcommon" modules_prepare -j"$(nproc)"
cp "$d/Module.symvers" "$KSRC/Module.symvers"

echo "=== 2. Check rtl8812au patch state ==="
cd "$B/rtl8812au"
if [ "${APPLY_PATCH:-0}" = "1" ]; then
  git checkout -- include/ioctl_cfg80211.h os_dep/linux/ioctl_cfg80211.c os_dep/osdep_service.c hal/hal_com.c core/rtw_mlme_ext.c
  git apply --check "$PATCH"
  git apply "$PATCH"
  echo "Applied $PATCH"
elif git diff --quiet; then
  echo "Applying $PATCH to clean rtl8812au tree"
  git apply --check "$PATCH"
  git apply "$PATCH"
else
  echo "Using existing patched rtl8812au tree (set APPLY_PATCH=1 to reset & reapply)"
fi

echo "=== 3. Build 8812au.ko ==="
make clean >/dev/null
make -j"$(nproc)" \
  ARCH=arm \
  CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" \
  KSRC="$KSRC" \
  USER_EXTRA_CFLAGS="-DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT" \
  NOSTDINC_FLAGS="-nostdinc -isystem $($CC -print-file-name=include) -I$B/r85_inc -I$B/r85_inc/uapi" \
  2>&1 | tee "$B/build_8812au.log" | tail -n 15

echo "=== 4. Warnings check (excluding -Wno-incompatible-pointer-types) ==="
grep -iE 'error:|warning:' "$B/build_8812au.log" | grep -v 'unrecognized command line option' || echo "No warnings or errors!"

cp 8812au.ko "$B/8812au.ko"
"$STRIP" --strip-unneeded "$B/8812au.ko"
ls -lh "$B/8812au.ko"

echo "=== 5. Verify compatibility against $d ==="
"$ROOT_DIR/scripts/verify_car_compat.sh" --ko "$B/8812au.ko" --dump "$d"
