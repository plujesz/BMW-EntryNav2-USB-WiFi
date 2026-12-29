#!/bin/sh
# Bring up a 5 GHz (or 2.4 GHz) WPA2-PSK AP on EntryNav2 using hostapd
# with settings matching oguzkarcan/EntryNav2-CarPlay's generateHostapdConfig().
# All files stay in /tmp/en2_ap_test (never touches /etc/hostapd.conf).
set -eu

ACTION="${1:-start}"
IFACE="${IFACE:-wlan1}"
SSID="${SSID:-EN2-CarPlay-Test}"
PASS="${PASS:-88888888}"
CHANNEL="${CHANNEL:-36}"
COUNTRY="${COUNTRY:-PL}"
AP_IP="${AP_IP:-192.168.50.1}"
DHCP_START="${DHCP_START:-192.168.50.10}"
DHCP_END="${DHCP_END:-192.168.50.50}"
RUN_DIR="${RUN_DIR:-/tmp/en2_ap_test}"
CTRL_DIR="$RUN_DIR/hostapd_ctrl"
HOSTAPD_CONF="$RUN_DIR/hostapd.conf"
HOSTAPD_LOG="$RUN_DIR/hostapd.log"
HOSTAPD_PID="$RUN_DIR/hostapd.pid"
UDHCPD_CONF="$RUN_DIR/udhcpd.conf"
UDHCPD_LEASES="$RUN_DIR/udhcpd.leases"
UDHCPD_PID="$RUN_DIR/udhcpd.pid"

HOSTAPD_BIN="${HOSTAPD_BIN:-$(command -v hostapd || echo /usr/sbin/hostapd)}"
HOSTAPD_CLI_BIN="${HOSTAPD_CLI_BIN:-$(command -v hostapd_cli || echo /usr/sbin/hostapd_cli)}"
UDHCPD_BIN="${UDHCPD_BIN:-$(command -v udhcpd || echo /usr/sbin/udhcpd)}"

stop_ap() {
  echo "--- Stopping AP test ($IFACE) ---"
  if [ -f "$UDHCPD_PID" ]; then
    kill "$(cat "$UDHCPD_PID")" 2>/dev/null || true
    rm -f "$UDHCPD_PID"
  fi
  if [ -f "$HOSTAPD_PID" ]; then
    kill "$(cat "$HOSTAPD_PID")" 2>/dev/null || true
    rm -f "$HOSTAPD_PID"
  fi
  pkill -f "$HOSTAPD_CONF" 2>/dev/null || true
  pkill -f "$UDHCPD_CONF" 2>/dev/null || true
  rm -rf "$CTRL_DIR"
  echo "AP stopped."
}

status_ap() {
  echo "=== [ap status] $IFACE ==="
  ip addr show "$IFACE" 2>/dev/null || true
  if [ -x "$HOSTAPD_CLI_BIN" ] && [ -S "$CTRL_DIR/$IFACE" ]; then
    "$HOSTAPD_CLI_BIN" -p "$CTRL_DIR" -i "$IFACE" status || true
    echo "--- Connected stations ---"
    "$HOSTAPD_CLI_BIN" -p "$CTRL_DIR" -i "$IFACE" all_sta || true
  else
    echo "hostapd control socket not active at $CTRL_DIR/$IFACE"
  fi
  if [ -f "$UDHCPD_LEASES" ]; then
    echo "--- DHCP leases ---"
    cat "$UDHCPD_LEASES" 2>/dev/null || true
  fi
  echo "--- hostapd.log (tail -n 20) ---"
  tail -n 20 "$HOSTAPD_LOG" 2>/dev/null || true
}

start_ap() {
  if [ ! -d "/sys/class/net/$IFACE" ]; then
    echo "ERROR: interface $IFACE does not exist. Load 8812au.ko with dongle plugged in first."
    exit 1
  fi
  if [ ! -x "$HOSTAPD_BIN" ]; then
    echo "ERROR: hostapd binary not found at $HOSTAPD_BIN"
    exit 1
  fi
  if [ "${#PASS}" -lt 8 ] || [ "${#PASS}" -gt 63 ]; then
    echo "ERROR: PASS must be 8..63 characters"
    exit 1
  fi

  if [ "$CHANNEL" -ge 1 ] && [ "$CHANNEL" -le 13 ]; then
    HW_MODE="g"
  elif [ "$CHANNEL" -ge 36 ] && [ "$CHANNEL" -le 165 ]; then
    HW_MODE="a"
  else
    echo "ERROR: invalid channel $CHANNEL"
    exit 1
  fi

  stop_ap
  mkdir -p "$RUN_DIR" "$CTRL_DIR"
  : > "$HOSTAPD_LOG"
  : > "$UDHCPD_LEASES"

  # Ensure wpa_supplicant isn't holding the interface
  pkill -f "wpa_supplicant.*$IFACE" 2>/dev/null || true

  cat > "$HOSTAPD_CONF" <<EOF
interface=$IFACE
driver=nl80211
ctrl_interface=$CTRL_DIR
country_code=$COUNTRY
ieee80211d=1
hw_mode=$HW_MODE
channel=$CHANNEL
ieee80211n=1
wmm_enabled=1
uapsd_advertisement_enabled=0
max_num_sta=8
ssid=$SSID
utf8_ssid=1
ignore_broadcast_ssid=0
auth_algs=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=$PASS
EOF

  echo "=== [ap start] IFACE=$IFACE SSID=$SSID CH=$CHANNEL ($HW_MODE) COUNTRY=$COUNTRY IP=$AP_IP/24 ==="
  iw reg set "$COUNTRY" || true
  ip link set "$IFACE" down || true
  ip addr flush dev "$IFACE" || true
  iw dev "$IFACE" set type __ap 2>/dev/null || true
  ip link set "$IFACE" up
  ip addr add "$AP_IP/24" dev "$IFACE"

  echo "--- Launching hostapd ---"
  "$HOSTAPD_BIN" -B -P "$HOSTAPD_PID" -f "$HOSTAPD_LOG" "$HOSTAPD_CONF" || {
    echo "ERROR: hostapd failed to start. Trying foreground error capture:"
    "$HOSTAPD_BIN" -dd "$HOSTAPD_CONF" > "$HOSTAPD_LOG" 2>&1 &
    HPID=$!
    sleep 2
    kill "$HPID" 2>/dev/null || true
    cat "$HOSTAPD_LOG" | tail -n 50
    exit 1
  }

  # Wait up to 8s for control socket & ENABLED state
  READY=0
  i=0
  while [ "$i" -lt 8 ]; do
    if [ -x "$HOSTAPD_CLI_BIN" ] && [ -S "$CTRL_DIR/$IFACE" ]; then
      STATE="$("$HOSTAPD_CLI_BIN" -p "$CTRL_DIR" -i "$IFACE" status 2>/dev/null | awk -F= '/^state=/{print $2}' || true)"
      if [ "$STATE" = "ENABLED" ]; then
        READY=1
        break
      fi
    fi
    if [ -f "$HOSTAPD_PID" ] && ! kill -0 "$(cat "$HOSTAPD_PID")" 2>/dev/null; then
      break
    fi
    sleep 1
    i=$((i + 1))
  done

  if [ "$READY" -ne 1 ]; then
    echo "ERROR: hostapd did not reach ENABLED state."
    tail -n 40 "$HOSTAPD_LOG" 2>/dev/null || true
    exit 1
  fi

  if [ -x "$UDHCPD_BIN" ]; then
    cat > "$UDHCPD_CONF" <<EOF
interface $IFACE
start $DHCP_START
end $DHCP_END
lease_file $UDHCPD_LEASES
pidfile $UDHCPD_PID
option subnet 255.255.255.0
opt router $AP_IP
option dns $AP_IP
option lease 3600
EOF
    "$UDHCPD_BIN" -S "$UDHCPD_CONF" || echo "WARNING: udhcpd failed to start"
  else
    echo "NOTE: udhcpd not found; AP is up without DHCP server."
  fi

  status_ap
  echo "=== [ap start] OK — connect a phone/laptop to '$SSID' (WPA2: '$PASS') ==="
}

case "$ACTION" in
  start) start_ap ;;
  status) status_ap ;;
  stop) stop_ap ;;
  *)
    echo "Usage: $0 {start|status|stop}"
    exit 1
    ;;
esac
