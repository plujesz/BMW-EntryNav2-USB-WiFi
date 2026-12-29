#!/bin/sh
# Connect EntryNav2 (USB Wi-Fi via 8812au.ko) to the main linux_screen project's
# lylink_wifi AP (hostapd.conf: 5 GHz ch 36, WPA2-PSK CCMP, passphrase 88888888,
# udhcpd subnet 192.168.43.150-200/24).
#
# NOTE: Stock EntryNav2 rootfs ships hostapd, NOT wpa_supplicant.
#   - `scan` works with `iw` alone (no wpa_supplicant required).
#   - `connect` requires wpa_supplicant (pass WPA_SUPPLICANT=/path/to/bin or copy
#     a static ARMv7 wpa_supplicant to /tmp/en2_wifi_test/wpa_supplicant).
set -eu

ACTION="${1:-connect}"
IFACE="${IFACE:-wlan1}"
SSID="${SSID:-}"
PASS="${PASS:-88888888}"
COUNTRY="${COUNTRY:-PL}"
STA_IP="${STA_IP:-192.168.43.190/24}"
USE_DHCP="${USE_DHCP:-0}"
GW_IP="${GW_IP:-}"
WAIT_FOR_AP="${WAIT_FOR_AP:-0}"
RUN_DIR="${RUN_DIR:-/tmp/en2_lylink_test}"
WPA_CONF="$RUN_DIR/wpa.conf"
WPA_CTRL="$RUN_DIR/wpa_ctrl"
WPA_LOG="$RUN_DIR/wpa_supplicant.log"
WPA_PID="$RUN_DIR/wpa_supplicant.pid"
UDHCPC_PID="$RUN_DIR/udhcpc.pid"

find_wpa_supplicant() {
  if [ -n "${WPA_SUPPLICANT:-}" ] && [ -x "${WPA_SUPPLICANT}" ]; then
    echo "$WPA_SUPPLICANT"
    return 0
  fi
  for p in \
    /tmp/en2_wifi_test/wpa_supplicant \
    /tmp/wpa_supplicant \
    "$(command -v wpa_supplicant 2>/dev/null || true)" \
    /usr/sbin/wpa_supplicant \
    /sbin/wpa_supplicant; do
    if [ -n "$p" ] && [ -x "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

stop_sta() {
  echo "--- Stopping lylink_wifi STA test ($IFACE) ---"
  if [ -f "$UDHCPC_PID" ]; then
    kill "$(cat "$UDHCPC_PID")" 2>/dev/null || true
    rm -f "$UDHCPC_PID"
  fi
  if [ -f "$WPA_PID" ]; then
    OLD_PID="$(cat "$WPA_PID" 2>/dev/null || true)"
    if [ -n "$OLD_PID" ]; then
      kill "$OLD_PID" 2>/dev/null || true
      j=0
      while kill -0 "$OLD_PID" 2>/dev/null && [ "$j" -lt 5 ]; do
        sleep 1
        j=$((j + 1))
      done
    fi
    rm -f "$WPA_PID"
  fi
  pkill -f "$WPA_CONF" 2>/dev/null || true
  sleep 1
  rm -rf "$WPA_CTRL"
  echo "STA stopped."
}

scan_ap() {
  if [ ! -d "/sys/class/net/$IFACE" ]; then
    echo "ERROR: interface $IFACE does not exist. Load 8812au.ko first."
    exit 1
  fi
  iw reg set "$COUNTRY" || true
  ip link set "$IFACE" up
  echo "=== [lylink scan] Scanning on $IFACE (regdom=$COUNTRY) ==="
  SCAN_OUT="$(iw dev "$IFACE" scan 2>&1)" || {
    echo "ERROR: iw scan failed:"
    echo "$SCAN_OUT"
    exit 1
  }
  echo "$SCAN_OUT" | awk '
    /^BSS /{bssid=$2; sub(/\(.*/, "", bssid); freq=""; sig=""; ssid=""}
    /^\tfreq:/{freq=$2}
    /^\tsignal:/{sig=$2" "$3}
    /^\tSSID:/{
      ssid=$0; sub(/^\tSSID: ?/, "", ssid)
      printf "  %-17s  %5s MHz  %10s  SSID: %s\n", bssid, freq, sig, ssid
    }
  '
}

status_sta() {
  echo "=== [lylink status] $IFACE ==="
  iw dev "$IFACE" link || true
  ip addr show "$IFACE" || true
  ip route show dev "$IFACE" || true
  if [ -f "$WPA_LOG" ]; then
    echo "--- wpa_supplicant.log (tail -n 20) ---"
    tail -n 20 "$WPA_LOG" 2>/dev/null || true
  fi
}

connect_lylink() {
  if [ ! -d "/sys/class/net/$IFACE" ]; then
    echo "ERROR: interface $IFACE does not exist. Load 8812au.ko first."
    exit 1
  fi

  # Stop our AP test if it is currently using this interface
  if [ -f /tmp/en2_ap_test/hostapd.pid ]; then
    echo "Stopping active AP test first..."
    sh "$(dirname "$0")/test_ap.sh" stop || true
  fi

  WPA_BIN="$(find_wpa_supplicant || true)"
  if [ -z "$WPA_BIN" ]; then
    echo "ERROR: wpa_supplicant not found on EntryNav2."
    echo "Stock EntryNav2 rootfs only ships hostapd (no wpa_supplicant), and"
    echo "lylink_wifi requires WPA2-PSK (CCMP), which 'iw connect' cannot perform."
    echo ""
    echo "Next steps:"
    echo "  1. Run scan check (works without wpa_supplicant):  $0 scan"
    echo "  2. Copy a static ARMv7 wpa_supplicant to /tmp/en2_wifi_test/wpa_supplicant"
    echo "     (or set WPA_SUPPLICANT=/path/to/wpa_supplicant) and re-run '$0 connect'."
    exit 2
  fi

  stop_sta
  mkdir -p "$RUN_DIR" "$WPA_CTRL"
  : > "$WPA_LOG"

  iw reg set "$COUNTRY" || true
  ip link set "$IFACE" down || true
  ip addr flush dev "$IFACE" || true
  iw dev "$IFACE" set type managed 2>/dev/null || true
  ip link set "$IFACE" up

  case "$STA_IP" in
    */*) STA_CIDR="$STA_IP" ;;
    *)   STA_CIDR="$STA_IP/24" ;;
  esac

  if [ -z "$SSID" ]; then
    echo "SSID not specified; scanning for lylink_wifi / CarPlay AP..."
    ATTEMPT=0
    while true; do
      ATTEMPT=$((ATTEMPT + 1))
      SCAN_OUT="$(iw dev "$IFACE" scan 2>/dev/null || true)"
      SSID="$(echo "$SCAN_OUT" | sed -n 's/^\tSSID: //p' | grep -iE 'lylink|carplay|zlink|autolink' | head -n 1 || true)"
      if [ -n "$SSID" ]; then
        break
      fi
      if [ "$WAIT_FOR_AP" != "1" ] && [ "$ATTEMPT" -ge 3 ]; then
        echo "ERROR: Could not auto-detect lylink_wifi SSID. Visible networks:"
        echo "$SCAN_OUT" | sed -n 's/^\tSSID: /  /p' | sort -u
        echo "Re-run with: SSID='<name>' PASS='88888888' $0 connect"
        echo "(or WAIT_FOR_AP=1 to keep scanning until it appears)"
        exit 1
      fi
      sleep 2
    done
    echo "Auto-detected SSID: $SSID"
  fi

  # Write minimal WPA2-PSK config (matches linux_screen hostapd.conf: WPA2-PSK CCMP)
  cat > "$WPA_CONF" <<EOF
ctrl_interface=$WPA_CTRL
update_config=0
country=$COUNTRY

network={
    ssid="$SSID"
    psk="$PASS"
    key_mgmt=WPA-PSK
    proto=RSN
    pairwise=CCMP
    group=CCMP
    scan_ssid=1
}
EOF
  chmod 600 "$WPA_CONF"

  # Set static IP before launching wpa_supplicant so it persists across auto-reconnects
  if [ "$USE_DHCP" != "1" ]; then
    ip addr replace "$STA_CIDR" dev "$IFACE"
  fi

  echo "=== [lylink connect] IFACE=$IFACE SSID='$SSID' IP=$([ "$USE_DHCP" = "1" ] && echo dhcp || echo "$STA_CIDR") WPA_BIN=$WPA_BIN ==="
  "$WPA_BIN" -B -Dnl80211 -i"$IFACE" -c"$WPA_CONF" -P"$WPA_PID" -f"$WPA_LOG"

  CONNECTED=0
  i=0
  while [ "$i" -lt 15 ]; do
    if iw dev "$IFACE" link 2>/dev/null | grep -q '^Connected to '; then
      CONNECTED=1
      break
    fi
    if [ -f "$WPA_PID" ] && ! kill -0 "$(cat "$WPA_PID")" 2>/dev/null; then
      break
    fi
    sleep 1
    i=$((i + 1))
  done

  if [ "$CONNECTED" -ne 1 ]; then
    if [ "$WAIT_FOR_AP" = "1" ]; then
      echo "NOTE: Not connected yet; wpa_supplicant remains running in background for auto-connect."
      status_sta
      exit 0
    fi
    echo "ERROR: Failed to connect to '$SSID'."
    tail -n 30 "$WPA_LOG" 2>/dev/null || true
    exit 1
  fi

  if [ "$USE_DHCP" = "1" ]; then
    echo "--- Associated! Acquiring DHCP lease ---"
    if command -v udhcpc >/dev/null 2>&1; then
      udhcpc -i "$IFACE" -p "$UDHCPC_PID" -n -t 8 -T 2 -q -b || echo "WARNING: udhcpc failed"
    elif command -v dhclient >/dev/null 2>&1; then
      dhclient -v "$IFACE" || echo "WARNING: dhclient failed"
    else
      echo "WARNING: neither udhcpc nor dhclient found; assign IP in 192.168.43.x manually."
    fi
  else
    echo "--- Associated! Ensuring static IP $STA_CIDR ---"
    ip addr replace "$STA_CIDR" dev "$IFACE"
  fi

  status_sta

  # Ping gateway (auto-detected from route, or fallback 192.168.43.1)
  if [ -z "$GW_IP" ]; then
    GW_IP="$(ip route show dev "$IFACE" 2>/dev/null | awk '/^default/{print $3; exit}' || true)"
  fi
  if [ -z "$GW_IP" ]; then
    GW_IP="192.168.43.1"
  fi
  echo "--- Ping check: $GW_IP ---"
  ping -c 4 -W 2 "$GW_IP" || echo "WARNING: ping to $GW_IP failed (router option in linux_screen udhcpd.conf is 0.0.0.0; try GW_IP=<linux_screen_ip>)"
  echo "=== [lylink connect] DONE ==="
}

case "$ACTION" in
  connect) connect_lylink ;;
  scan) scan_ap ;;
  status) status_sta ;;
  stop) stop_sta ;;
  *)
    echo "Usage: $0 {connect|scan|status|stop}"
    exit 1
    ;;
esac
