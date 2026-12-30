#!/bin/sh
# Idempotent boot loader for Realtek 8812au.ko / 88x2bu.ko / 8852bu.ko on BMW EntryNav2.
# Runs usbswitch (if installed) for Realtek 0bda:1a2b virtual driver-CD adapters before detection.
# Intentionally never calls rmmod (Realtek out-of-tree drivers can hang/panic on unload).
set -eu

OPT_DIR="${OPT_DIR:-/opt/usb-wifi}"
CONF_PATH="${CONF_PATH:-/var/local/data/usb-wifi/usb-wifi.conf}"
USB_SYSFS="${USB_SYSFS:-/sys/bus/usb/devices}"
USBSWITCH_WAIT_SEC="${USBSWITCH_WAIT_SEC:-4}"

# Supported USB VID:PID tables generated from modinfo -F alias of:
#   8812au.ko (52), 88x2bu.ko (18), 8852bu.ko (16).
IDS_8812AU="0409:0408 0411:0242 0411:025d 0411:029b 04bb:0952 04bb:0953 04bb:0959 050d:1106 050d:1109 056e:4007 0586:3426 0789:016e 07b8:8812 0846:9052 0b05:17d2 0bda:0811 0bda:0821 0bda:0823 0bda:8812 0bda:881a 0bda:881b 0bda:881c 0bda:8822 0bda:a811 0df6:0074 0e66:0022 1058:0632 13b1:003f 1740:0100 2001:330e 2001:3313 2001:3314 2001:3315 2001:3316 2001:3318 2019:ab30 2019:ab32 20f4:805b 2357:0101 2357:0103 2357:010d 2357:010e 2357:011e 2357:011f 2357:0120 2357:0122 2604:0012 3823:6249 7392:a811 7392:a812 7392:a813 7392:a822"
IDS_88X2BU="0846:9055 0b05:1841 0b05:184c 0bda:b812 0bda:b82c 13b1:0043 13b1:0045 2001:331c 2001:331e 2001:331f 20f4:808a 2357:0115 2357:012d 2357:012e 2357:0138 2c4e:010a 7392:b822 7392:c822"
IDS_8852BU="0411:038a 0586:3428 0b05:1a62 0bda:a85b 0bda:b832 0bda:b83a 0bda:b852 0bda:b85a 0db0:6931 0db0:f0c8 2001:3327 3574:6121 3574:6241 35bc:0100 35bc:0108 7392:6822"
IDS_MODESWITCH="0bda:1a2b"

detect_drivers() {
  found_8812au=0
  found_88x2bu=0
  found_8852bu=0
  found_switch=0
  for vfile in "$USB_SYSFS"/*/idVendor; do
    [ -f "$vfile" ] || continue
    devdir="${vfile%/idVendor}"
    [ -f "$devdir/idProduct" ] || continue
    IFS= read -r vid < "$vfile" || continue
    IFS= read -r pid < "$devdir/idProduct" || continue
    id="$(printf '%s:%s' "$vid" "$pid" | tr 'A-F' 'a-f')"
    case " $IDS_8812AU " in *" $id "*) found_8812au=1 ;; esac
    case " $IDS_88X2BU " in *" $id "*) found_88x2bu=1 ;; esac
    case " $IDS_8852BU " in *" $id "*) found_8852bu=1 ;; esac
    case " $IDS_MODESWITCH " in *" $id "*) found_switch=1 ;; esac
  done
  out=""
  if [ "$found_8812au" -eq 1 ]; then out="8812au"; fi
  if [ "$found_88x2bu" -eq 1 ]; then out="${out:+$out }88x2bu"; fi
  if [ "$found_8852bu" -eq 1 ]; then out="${out:+$out }8852bu"; fi
  if [ -z "$out" ] && [ "$found_switch" -eq 1 ]; then
    echo "usb-wifi: notice: found unswitched Realtek driver-CD device (0bda:1a2b)" >&2
  fi
  printf '%s\n' "$out"
}

maybe_modeswitch() {
  switched=0
  for vfile in "$USB_SYSFS"/*/idVendor; do
    [ -f "$vfile" ] || continue
    devdir="${vfile%/idVendor}"
    [ -f "$devdir/idProduct" ] || continue
    IFS= read -r vid < "$vfile" || continue
    IFS= read -r pid < "$devdir/idProduct" || continue
    id="$(printf '%s:%s' "$vid" "$pid" | tr 'A-F' 'a-f')"
    case " $IDS_MODESWITCH " in
      *" $id "*)
        port="${devdir##*/}"
        if [ -x "$OPT_DIR/usbswitch" ]; then
          echo "usb-wifi: mode-switching $port ($id)..."
          if "$OPT_DIR/usbswitch" "$port"; then
            switched=1
          else
            echo "usb-wifi: warning: usbswitch failed for $port ($id)" >&2
          fi
        else
          echo "usb-wifi: warning: found $port ($id) but $OPT_DIR/usbswitch is not installed" >&2
        fi
        ;;
    esac
  done
  if [ "$switched" -eq 1 ]; then
    sleep "$USBSWITCH_WAIT_SEC"
  fi
}

if [ "${1:-}" = "--detect" ]; then
  detect_drivers
  exit 0
fi

DRIVER="auto"
IFACE="wlan1"
REGDOM="PL"
CHANNEL_PLAN="0x11"
POWER_MGNT="0"
IPS_MODE="0"
ENUSBSS="0"
VHT_ENABLE=""
BW_MODE=""
WAIT_IFACE_SEC="10"
BRING_UP="0"

# Safe key=value parser (does not execute arbitrary shell code from config)
if [ -f "$CONF_PATH" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ''|'#'*) continue ;;
      DRIVER=*)         DRIVER="${line#DRIVER=}" ;;
      IFACE=*)          IFACE="${line#IFACE=}" ;;
      REGDOM=*)         REGDOM="${line#REGDOM=}" ;;
      CHANNEL_PLAN=*)   CHANNEL_PLAN="${line#CHANNEL_PLAN=}" ;;
      POWER_MGNT=*)     POWER_MGNT="${line#POWER_MGNT=}" ;;
      IPS_MODE=*)       IPS_MODE="${line#IPS_MODE=}" ;;
      ENUSBSS=*)        ENUSBSS="${line#ENUSBSS=}" ;;
      VHT_ENABLE=*)     VHT_ENABLE="${line#VHT_ENABLE=}" ;;
      BW_MODE=*)        BW_MODE="${line#BW_MODE=}" ;;
      WAIT_IFACE_SEC=*) WAIT_IFACE_SEC="${line#WAIT_IFACE_SEC=}" ;;
      BRING_UP=*)       BRING_UP="${line#BRING_UP=}" ;;
    esac
  done < "$CONF_PATH"
fi

load_one() {
  mod="$1"
  ko="$OPT_DIR/${mod}.ko"
  if [ ! -f "$ko" ]; then
    return 1
  fi
  if grep -q "^${mod} " /proc/modules 2>/dev/null; then
    echo "usb-wifi: ${mod} already loaded"
  elif [ "$mod" = "8852bu" ]; then
    # 8852bu.ko does not expose rtw_power_mgnt or rtw_enusbss module parameters.
    insmod "$ko" \
      "ifname=$IFACE" \
      "rtw_channel_plan=$CHANNEL_PLAN" \
      "rtw_ips_mode=$IPS_MODE"
    echo "usb-wifi: loaded ${mod} (ifname=$IFACE chplan=$CHANNEL_PLAN ips=$IPS_MODE)"
  else
    set -- "ifname=$IFACE" "rtw_channel_plan=$CHANNEL_PLAN" "rtw_power_mgnt=$POWER_MGNT" "rtw_ips_mode=$IPS_MODE" "rtw_enusbss=$ENUSBSS"
    extra=""
    if [ "$mod" = "8812au" ]; then
      if [ -n "$VHT_ENABLE" ]; then
        set -- "$@" "rtw_vht_enable=$VHT_ENABLE"
        extra="${extra} vht=$VHT_ENABLE"
      fi
      if [ -n "$BW_MODE" ]; then
        set -- "$@" "rtw_bw_mode=$BW_MODE"
        extra="${extra} bw=$BW_MODE"
      fi
    fi
    insmod "$ko" "$@"
    echo "usb-wifi: loaded ${mod} (ifname=$IFACE chplan=$CHANNEL_PLAN ps=$POWER_MGNT ips=$IPS_MODE usbss=$ENUSBSS${extra})"
  fi
  return 0
}

if ! grep -q '^cfg80211 ' /proc/modules 2>/dev/null; then
  modprobe cfg80211
fi

maybe_modeswitch

LOADED=0
case "$DRIVER" in
  8812au|88x2bu|8852bu)
    load_one "$DRIVER" && LOADED=1 || { echo "usb-wifi: module not found: $OPT_DIR/${DRIVER}.ko" >&2; exit 1; }
    ;;
  both)
    load_one 8812au && LOADED=1 || true
    load_one 88x2bu && LOADED=1 || true
    if [ "$LOADED" -eq 0 ]; then
      echo "usb-wifi: no driver module found in $OPT_DIR" >&2
      exit 1
    fi
    ;;
  all)
    for mod in 8812au 88x2bu 8852bu; do
      load_one "$mod" && LOADED=1 || true
    done
    if [ "$LOADED" -eq 0 ]; then
      echo "usb-wifi: no driver module found in $OPT_DIR" >&2
      exit 1
    fi
    ;;
  auto)
    DETECTED="$(detect_drivers)"
    if [ -n "$DETECTED" ]; then
      echo "usb-wifi: detected USB adapter driver(s): $DETECTED"
      for mod in $DETECTED; do
        if load_one "$mod"; then
          LOADED=1
        else
          echo "usb-wifi: warning: detected $mod adapter, but $OPT_DIR/${mod}.ko is not installed" >&2
        fi
      done
      if [ "$LOADED" -eq 0 ]; then
        exit 1
      fi
    else
      echo "usb-wifi: no supported USB adapter detected yet; loading available module(s) for hotplug"
      for mod in 8812au 88x2bu 8852bu; do
        load_one "$mod" && LOADED=1 || true
      done
      if [ "$LOADED" -eq 0 ]; then
        echo "usb-wifi: no driver module found in $OPT_DIR" >&2
        exit 1
      fi
    fi
    ;;
  *)
    echo "usb-wifi: invalid DRIVER='$DRIVER' (expected auto|8812au|88x2bu|8852bu|both|all)" >&2
    exit 1
    ;;
esac

# Wait for interface if a USB adapter is already attached (non-fatal for hotplug)
i=0
while [ ! -d "/sys/class/net/$IFACE" ] && [ "$i" -lt "$WAIT_IFACE_SEC" ]; do
  sleep 1
  i=$((i + 1))
done

if [ -d "/sys/class/net/$IFACE" ]; then
  if command -v iw >/dev/null 2>&1; then
    iw reg set "$REGDOM" || echo "usb-wifi: warning: iw reg set $REGDOM failed" >&2
  fi
  if [ "$BRING_UP" = "1" ]; then
    ip link set "$IFACE" up || echo "usb-wifi: warning: ip link set $IFACE up failed" >&2
  fi
  echo "usb-wifi: $IFACE ready (regdom=$REGDOM)"
else
  echo "usb-wifi: $IFACE not present yet (adapter not plugged in; driver remains loaded for hotplug)"
fi
