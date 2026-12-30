#!/usr/bin/env bash
# Build, strip, and CRC-verify 8852bu.ko (RTL8832BU/RTL8852BU: Archer TX20U, TX20U Nano, etc.)
# for BMW EntryNav2 (3.12.25-FR21.0 + TI R8.5 cfg80211).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
B="$ROOT_DIR/build"
PATCH="$ROOT_DIR/patches/rtl8852bu-ti-r85-linux312.patch"
COMPAT_H="$ROOT_DIR/patches/compat312.h"
RTL8852BU_COMMIT="b6a299b4fe95cb6a37eec27a6c3b21cbaa6abfa8"
TC="gcc-linaro-arm-linux-gnueabihf-4.7-2013.03-20130313_linux"
CC="$B/$TC/bin/arm-linux-gnueabihf-gcc"
STRIP="$B/$TC/bin/arm-linux-gnueabihf-strip"
KSRC="$B/linux-3.12.25"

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

if [ ! -d "$B/rtl8852bu" ]; then
  echo "=== Cloning morrownr/rtl8852bu-20250826 ==="
  git clone --depth=1 https://github.com/morrownr/rtl8852bu-20250826.git "$B/rtl8852bu"
  git -C "$B/rtl8852bu" fetch --depth=1 origin "$RTL8852BU_COMMIT"
  git -C "$B/rtl8852bu" checkout "$RTL8852BU_COMMIT"
fi

echo "=== 1. Prepare Linux 3.12.25 headers (-FR21.0) ==="
cd "$KSRC"
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-FR21.0"/' .config
make ARCH=arm CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" HOSTCFLAGS="-fcommon" modules_prepare -j"$(nproc)"
cp "$d/Module.symvers" "$KSRC/Module.symvers"

echo "=== 2. Check rtl8852bu patch state ==="
cd "$B/rtl8852bu"
if [ "${APPLY_PATCH:-0}" = "1" ]; then
  git checkout -- core/regdb/rtw_regdb.h os_dep/linux/ioctl_cfg80211.c os_dep/linux/wifi_regd.c
  git apply --check "$PATCH"
  git apply "$PATCH"
  echo "Applied $PATCH"
elif git diff --quiet; then
  echo "Applying $PATCH to clean rtl8852bu tree"
  git apply --check "$PATCH"
  git apply "$PATCH"
else
  echo "Using existing patched rtl8852bu tree (set APPLY_PATCH=1 to reset & reapply)"
fi

echo "=== 3. Build 8852bu.ko ==="
make -j"$(nproc)" \
  ARCH=arm \
  CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" \
  KSRC="$KSRC" \
  KVER=3.12.25-FR21.0 \
  CONFIG_PLATFORM_AUTODETECT=n \
  CONFIG_PLATFORM_I386_PC=n \
  _PLATFORM_FILES=platform/platform_ops.o \
  USER_EXTRA_CFLAGS="-include $COMPAT_H -DCONFIG_LITTLE_ENDIAN -DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT -DCONFIG_TI_R85_CFG80211" \
  NOSTDINC_FLAGS="-nostdinc -isystem $($CC -print-file-name=include) -I$B/r85_inc -I$B/r85_inc/uapi" \
  modules 2>&1 | tee "$B/build_8852bu.log" | tail -n 15

cp 8852bu.ko "$B/8852bu.ko"
"$STRIP" --strip-unneeded "$B/8852bu.ko"
ls -lh "$B/8852bu.ko"

echo "=== 4. Verify compatibility against $d ==="
"$ROOT_DIR/scripts/verify_car_compat.sh" --ko "$B/8852bu.ko" --dump "$d"
