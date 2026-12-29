#!/usr/bin/env bash
# Build, strip, and CRC-verify 88x2bu.ko (RTL8812BU/RTL8822BU: Archer T3U, T3U Nano, Mercusys MA30N)
# for BMW EntryNav2 (3.12.25-FR21.0 + TI R8.5 cfg80211).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
B="$ROOT_DIR/build"
PATCH="$ROOT_DIR/patches/rtl88x2bu-ti-r85-linux312.patch"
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

if [ ! -d "$B/rtl88x2bu" ]; then
  echo "=== Cloning cilynx/rtl88x2bu ==="
  git clone --depth=1 https://github.com/cilynx/rtl88x2bu.git "$B/rtl88x2bu"
fi

echo "=== 1. Prepare Linux 3.12.25 headers (-FR21.0) ==="
cd "$KSRC"
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-FR21.0"/' .config
make ARCH=arm CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" HOSTCFLAGS="-fcommon" modules_prepare -j"$(nproc)"
cp "$d/Module.symvers" "$KSRC/Module.symvers"

echo "=== 2. Check rtl88x2bu patch state ==="
cd "$B/rtl88x2bu"
if [ "${APPLY_PATCH:-0}" = "1" ]; then
  git checkout -- os_dep/linux/usb_intf.c os_dep/linux/ioctl_cfg80211.c os_dep/linux/wifi_regd.c
  git apply --check "$PATCH"
  git apply "$PATCH"
  echo "Applied $PATCH"
elif git diff --quiet; then
  echo "Applying $PATCH to clean rtl88x2bu tree"
  git apply --check "$PATCH"
  git apply "$PATCH"
else
  echo "Using existing patched rtl88x2bu tree (set APPLY_PATCH=1 to reset & reapply)"
fi

echo "=== 3. Build 88x2bu.ko ==="
make -j"$(nproc)" \
  ARCH=arm \
  CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" \
  KSRC="$KSRC" \
  CONFIG_PLATFORM_I386_PC=n \
  USER_ccflags-y="-DCONFIG_LITTLE_ENDIAN -DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT -DCONFIG_FORCE_SW_CHANNEL_PLAN -DCONFIG_TI_R85_CFG80211" \
  NOSTDINC_FLAGS="-nostdinc -isystem $($CC -print-file-name=include) -I$B/r85_inc -I$B/r85_inc/uapi" \
  2>&1 | tee "$B/build_88x2bu.log" | tail -n 15

cp 88x2bu.ko "$B/88x2bu.ko"
"$STRIP" --strip-unneeded "$B/88x2bu.ko"
ls -lh "$B/88x2bu.ko"

echo "=== 4. Verify compatibility against $d ==="
"$ROOT_DIR/scripts/verify_car_compat.sh" --ko "$B/88x2bu.ko" --dump "$d"
