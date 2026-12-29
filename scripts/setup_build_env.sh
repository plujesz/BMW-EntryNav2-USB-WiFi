#!/usr/bin/env bash
# Set up the cross-compile workspace under build/ (git-ignored):
#   - Linaro GCC 4.7.3 (2013.03) matching EntryNav2's kernel compiler
#   - Linux 3.12.25 prepared with your dump's en2_kernel.config + LOCALVERSION="-FR21.0"
#   - TI WiLink8 R8.5 backports (0d46f43) + wl18xx (cb51164) -> build/r85_inc headers
#   - gnab/rtl8812au (commit 4fa0ce3)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
B="$ROOT_DIR/build"
DUMP_DIR="${DUMP_DIR:-$ROOT_DIR/dump}"
TC="gcc-linaro-arm-linux-gnueabihf-4.7-2013.03-20130313_linux"
KVER_SRC="linux-3.12.25"

if [ -f "$DUMP_DIR/en2_kernel.config" ]; then
  KCONFIG="$DUMP_DIR/en2_kernel.config"
elif [ -f "$DUMP_DIR/en2_dump/en2_kernel.config" ]; then
  KCONFIG="$DUMP_DIR/en2_dump/en2_kernel.config"
else
  echo "ERROR: en2_kernel.config not found in $DUMP_DIR. Run ./scripts/fetch_car_dump.sh first." >&2
  exit 1
fi

mkdir -p "$B"
cd "$B"

echo "=== 1. Check host tools ==="
for tool in make gcc bc bison flex patch python3 git wget tar xz bzip2 readelf; do
  command -v "$tool" >/dev/null || { echo "ERROR: missing host tool: $tool" >&2; exit 1; }
done

echo "=== 2. Linaro GCC 4.7.3 (2013.03) ==="
if [ ! -d "$B/$TC" ]; then
  wget -O "${TC}.tar.bz2" "https://launchpad.net/linaro-toolchain-binaries/trunk/2013.03/+download/${TC}.tar.bz2"
  tar -xjf "${TC}.tar.bz2"
fi
"$B/$TC/bin/arm-linux-gnueabihf-gcc" --version | head -n 1

echo "=== 3. Linux 3.12.25 kernel source ==="
if [ ! -d "$B/$KVER_SRC" ]; then
  wget -c "https://cdn.kernel.org/pub/linux/kernel/v3.x/${KVER_SRC}.tar.xz"
  tar -xJf "${KVER_SRC}.tar.xz"
fi

echo "=== 4. TI R8.5 backports (0d46f43) & wl18xx (cb51164) ==="
[ -d "$B/backports" ] || git clone --depth=1 --branch R8.5 https://git.ti.com/git/wilink8-wlan/backports.git "$B/backports"
[ -d "$B/wl18xx" ]    || git clone --depth=1 --branch R8.5 https://git.ti.com/git/wilink8-wlan/wl18xx.git "$B/wl18xx"

echo "=== 5. Build build/r85_inc (3.14-rc2 cfg80211.h + 2048-byte wiphy padding) ==="
rm -rf "$B/r85_inc"
mkdir -p "$B/r85_inc/net" "$B/r85_inc/linux" "$B/r85_inc/uapi/linux"
cp "$B/wl18xx/include/net/cfg80211.h" "$B/wl18xx/include/net/regulatory.h" \
   "$B/wl18xx/include/net/cfg80211-wext.h" "$B/wl18xx/include/net/ieee80211_radiotap.h" "$B/r85_inc/net/"
cp "$B/wl18xx/include/linux/ieee80211.h" "$B/r85_inc/linux/"
cp "$B/wl18xx/include/uapi/linux/nl80211.h" "$B/r85_inc/uapi/linux/"
if [ -f "$B/wl18xx/include/linux/nl80211.h" ]; then
  cp "$B/wl18xx/include/linux/nl80211.h" "$B/r85_inc/linux/"
else
  echo '#include <uapi/linux/nl80211.h>' > "$B/r85_inc/linux/nl80211.h"
fi
patch -d "$B/r85_inc" -p2 < "$B/backports/patches/collateral-evolutions/network/09-cfg80211-wext-padding/include_net_cfg80211.patch"

echo "=== 6. Clone gnab/rtl8812au ==="
[ -d "$B/rtl8812au" ] || git clone --depth=1 https://github.com/gnab/rtl8812au.git "$B/rtl8812au"

echo "=== 7. Prepare Linux 3.12.25 with en2_kernel.config ==="
cd "$B/$KVER_SRC"
cp "$KCONFIG" .config
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-FR21.0"/' .config
make ARCH=arm CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" oldnoconfig
make ARCH=arm CROSS_COMPILE="$B/$TC/bin/arm-linux-gnueabihf-" HOSTCFLAGS="-fcommon" modules_prepare -j"$(nproc)"
if [ -f "$DUMP_DIR/Module.symvers" ]; then
  cp "$DUMP_DIR/Module.symvers" "$B/$KVER_SRC/Module.symvers"
fi

echo "=== Setup complete! Next: ./scripts/build_driver.sh ==="
