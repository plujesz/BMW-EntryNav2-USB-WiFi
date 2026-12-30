#!/bin/sh
# Load 8812au.ko on EntryNav2 and verify USB adapter + 5 GHz AP capabilities.
# Safe: operates in RAM only; does not modify persistent rootfs or udev rules.
set -eu

KO_PATH="${1:-/tmp/en2_wifi_test/8812au.ko}"
MOD_NAME="$(basename "$KO_PATH" .ko)"
IFACE="${IFACE:-wlan1}"
REGDOM="${REGDOM:-PL}"
CHANNEL_PLAN="${CHANNEL_PLAN:-0x11}"
POWER_MGNT="${POWER_MGNT:-0}"
IPS_MODE="${IPS_MODE:-0}"
ENUSBSS="${ENUSBSS:-0}"

echo "=== [load] EntryNav2 ${MOD_NAME}.ko test ==="
echo "KO_PATH=$KO_PATH  IFACE=$IFACE  REGDOM=$REGDOM  CHANNEL_PLAN=$CHANNEL_PLAN  PS=$POWER_MGNT  IPS=$IPS_MODE  USBSS=$ENUSBSS"

if [ ! -f "$KO_PATH" ]; then
  echo "ERROR: module not found: $KO_PATH"
  exit 1
fi

echo "--- Kernel & USB devices ---"
uname -a
if command -v lsusb >/dev/null 2>&1; then
  lsusb | grep -iE '2357:|0bda:|2001:|7392:|0b05:|0846:|realtek|tp-link|802\.11|wlan|wireless' || lsusb
else
  grep -H . /sys/bus/usb/devices/*/idVendor 2>/dev/null || true
fi

echo "--- Load cfg80211 & 8812au ---"
if ! lsmod | grep -q '^cfg80211 '; then
  modprobe cfg80211
fi

if lsmod | grep -q "^${MOD_NAME} "; then
  echo "${MOD_NAME} already loaded"
  grep -H . "/sys/module/${MOD_NAME}/parameters/rtw_power_mgnt" "/sys/module/${MOD_NAME}/parameters/rtw_ips_mode" "/sys/module/${MOD_NAME}/parameters/rtw_enusbss" "/sys/module/${MOD_NAME}/parameters/rtw_channel_plan" 2>/dev/null || true
elif [ "$MOD_NAME" = "8852bu" ]; then
  insmod "$KO_PATH" \
    "ifname=$IFACE" \
    "rtw_channel_plan=$CHANNEL_PLAN" \
    "rtw_ips_mode=$IPS_MODE"
  echo "insmod succeeded"
else
  insmod "$KO_PATH" \
    "ifname=$IFACE" \
    "rtw_channel_plan=$CHANNEL_PLAN" \
    "rtw_power_mgnt=$POWER_MGNT" \
    "rtw_ips_mode=$IPS_MODE" \
    "rtw_enusbss=$ENUSBSS"
  echo "insmod succeeded"
fi

sleep 2

echo "--- lsmod & power-save params ---"
lsmod | grep -E '^(8812au|88x2bu|8852bu|cfg80211|compat|rfkill) ' || true
grep -H . "/sys/module/${MOD_NAME}/parameters/rtw_power_mgnt" "/sys/module/${MOD_NAME}/parameters/rtw_ips_mode" "/sys/module/${MOD_NAME}/parameters/rtw_enusbss" "/sys/module/${MOD_NAME}/parameters/rtw_channel_plan" 2>/dev/null || true

echo "--- Network interfaces (check for udev wlan0/wlan1 interactions) ---"
iw dev 2>/dev/null || ip link show | grep -E 'wlan|wl' || true
if [ -d /sys/class/net/wlan0 ] && [ "$IFACE" != "wlan0" ]; then
  echo "NOTE: wlan0 exists (EntryNav2 udev rule sets regdomain XA on wlan0)"
fi

if [ ! -d "/sys/class/net/$IFACE" ]; then
  echo "WARNING: /sys/class/net/$IFACE did not appear yet."
  echo "  - If no USB dongle is plugged in, driver dry-run succeeded."
  echo "  - If a dongle IS plugged in, check USB ID in dmesg below."
  echo "--- dmesg (tail -n 30) ---"
  dmesg | tail -n 30
  exit 0
fi

echo "--- Set regulatory domain to $REGDOM ---"
if command -v iw >/dev/null 2>&1; then
  iw reg set "$REGDOM" || echo "WARNING: iw reg set $REGDOM failed"
  iw reg get || true
fi

echo "--- Interface details ---"
ip link show "$IFACE" || true

echo "--- PHY capabilities (AP mode & 5 GHz check) ---"
PHY_PATH="$(readlink -f "/sys/class/net/$IFACE/phy80211" 2>/dev/null || true)"
PHY_NAME="$(basename "$PHY_PATH" 2>/dev/null || true)"
if [ -n "$PHY_NAME" ] && command -v iw >/dev/null 2>&1; then
  iw phy "$PHY_NAME" info | awk '
    /Supported interface modes:/{p=1; print; next}
    p && /^\t\t/{print; next}
    p{p=0}
    /Band 2:|5180 MHz|5200 MHz|5220 MHz|5240 MHz|5745 MHz/{print}
  ' || true
fi

echo "--- dmesg (tail -n 25) ---"
dmesg | tail -n 25
echo "=== [load] OK ==="
