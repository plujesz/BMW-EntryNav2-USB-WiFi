#!/usr/bin/env bash
# Cross-compile a self-contained static ARMv7 (musl) wpa_supplicant (+ wpa_cli)
# for EntryNav2 using arm-linux-musleabihf-cross.
# Zero runtime dependency on EntryNav2's glibc 2.15, libnl, or OpenSSL.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"ROOT_DIR="$(cd "$(dirname "$0")" && pwd)" pwd)"
W="$ROOT_DIR/build/wpa_build"
PREFIX="$W/sysroot"
OUT="$ROOT_DIR/build/wpa_supplicant"
MUSL_TC="${MUSL_TC:-$ROOT_DIR/build/arm-linux-musleabihf-cross}"
if [ ! -x "$MUSL_TC/bin/arm-linux-musleabihf-gcc" ]; then
  if command -v arm-linux-musleabihf-gcc >/dev/null 2>&1; then
    MUSL_TC="$(cd "$(dirname "$(command -v arm-linux-musleabihf-gcc)")/.." && pwd)"
  else
    echo "ERROR: arm-linux-musleabihf-gcc not found. Set MUSL_TC=/path/to/arm-linux-musleabihf-cross." >&2
    exit 1
  fi
fi
CROSS="$MUSL_TC/bin/arm-linux-musleabihf-"
CC="${CROSS}gcc"
STRIP="${CROSS}strip"

LIBNL_VER="3.10.0"
WPA_VER="2.10"

mkdir -p "$W" "$PREFIX" "$OUT"
cd "$W"

if [ ! -f "libnl-${LIBNL_VER}.tar.gz" ]; then
  wget -c "https://github.com/thom311/libnl/releases/download/libnl3_10_0/libnl-${LIBNL_VER}.tar.gz"
fi
if [ ! -f "wpa_supplicant-${WPA_VER}.tar.gz" ]; then
  wget -c "https://w1.fi/releases/wpa_supplicant-${WPA_VER}.tar.gz"
fi

[ -d "libnl-${LIBNL_VER}" ] || tar -xzf "libnl-${LIBNL_VER}.tar.gz"
[ -d "wpa_supplicant-${WPA_VER}" ] || tar -xzf "wpa_supplicant-${WPA_VER}.tar.gz"

echo "=== 1. Build static libnl-${LIBNL_VER} ==="
cd "$W/libnl-${LIBNL_VER}"
if [ ! -f "$PREFIX/lib/libnl-genl-3.a" ]; then
  ./configure \
    --host=arm-linux-musleabihf \
    --prefix="$PREFIX" \
    --enable-static \
    --disable-shared \
    --disable-cli \
    --disable-debug \
    CC="$CC" \
    CFLAGS="-Os -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard" \
    2>&1 | tee "$W/libnl_configure.log" | tail -n 15
  make -j"$(nproc)" 2>&1 | tee "$W/libnl_build.log" | tail -n 10
  make install
fi

echo "=== 2. Configure & build static wpa_supplicant-${WPA_VER} ==="
cd "$W/wpa_supplicant-${WPA_VER}/wpa_supplicant"
cat > .config <<EOF
CONFIG_DRIVER_NL80211=y
CONFIG_LIBNL32=y
CONFIG_TLS=internal
CONFIG_INTERNAL_LIBTOMMATH=y
CONFIG_BACKEND=file
CONFIG_CTRL_IFACE=y
CONFIG_DEBUG_FILE=y
CONFIG_IEEE80211N=y
CONFIG_IEEE80211AC=y
CONFIG_SME=y
CONFIG_NO_VLAN=y
CONFIG_NO_CONFIG_BLOBS=y
EOF

make clean >/dev/null 2>&1 || true
PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig" \
make -j"$(nproc)" \
  CC="$CC" \
  EXTRA_CFLAGS="-Os -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -I$PREFIX/include/libnl3" \
  LDFLAGS="-static -no-pie -L$PREFIX/lib" \
  LIBS="-lnl-genl-3 -lnl-3 -lm" \
  V=0 \
  wpa_supplicant wpa_cli \
  2>&1 | tee "$W/wpa_build.log" | tail -n 25

cp wpa_supplicant wpa_cli "$OUT/"
"$STRIP" "$OUT/wpa_supplicant" "$OUT/wpa_cli"
ls -lh "$OUT/wpa_supplicant" "$OUT/wpa_cli"
file "$OUT/wpa_supplicant" "$OUT/wpa_cli"
echo "=== Done! Static binaries in $OUT ==="
