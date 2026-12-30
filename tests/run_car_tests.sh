#!/usr/bin/env bash
# Host-side helper (WSL) to upload and run in-car Wi-Fi tests on EntryNav2.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
KO_LOCAL="${KO_LOCAL:-}"
CAR_HOST="${CAR_HOST:-169.254.1.0}"
CAR_USER="${CAR_USER:-root}"
CAR_PASS="${CAR_PASS:-}"
REMOTE_DIR="/tmp/en2_wifi_test"
SSH_OPTS=(
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o ControlMaster=auto
  -o ControlPath=/tmp/en2_ssh_%h_%p_%r
  -o ControlPersist=10m
)

_ssh() {
  if [ -n "$CAR_PASS" ] && command -v sshpass >/dev/null 2>&1; then
    sshpass -p "$CAR_PASS" ssh "${SSH_OPTS[@]}" "$CAR_USER@$CAR_HOST" "$@"
  else
    ssh "${SSH_OPTS[@]}" "$CAR_USER@$CAR_HOST" "$@"
  fi
}

resolve_ko() {
  if [ -n "$KO_LOCAL" ]; then
    KO_NAME="$(basename "$KO_LOCAL")"
    return 0
  fi
  local detected=""
  detected="$(_ssh 'sh -s -- --detect' < "$ROOT_DIR/deploy/load.sh" || true)"
  for m in $detected 8812au 88x2bu 8852bu; do
    if [ -f "$ROOT_DIR/build/${m}.ko" ]; then
      KO_LOCAL="$ROOT_DIR/build/${m}.ko"
      KO_NAME="${m}.ko"
      return 0
    fi
  done
  echo "ERROR: no driver module found in $ROOT_DIR/build/ (set KO_LOCAL=...)" >&2
  exit 1
}

upload() {
  resolve_ko
  if [ ! -f "$KO_LOCAL" ]; then
    echo "ERROR: $KO_LOCAL not found." >&2
    exit 1
  fi
  echo "=== Uploading $KO_NAME and test scripts to $CAR_USER@$CAR_HOST:$REMOTE_DIR ==="
  _ssh "mkdir -p '$REMOTE_DIR'"
  _ssh "cat > '$REMOTE_DIR/$KO_NAME'" < "$KO_LOCAL"
  for s in test_load_driver.sh test_ap.sh test_lylink_wifi.sh; do
    _ssh "cat > '$REMOTE_DIR/$s' && chmod +x '$REMOTE_DIR/$s'" < "$ROOT_DIR/tests/$s"
  done
  if [ -f "$ROOT_DIR/build/usbswitch/usbswitch" ]; then
    echo "Uploading usbswitch"
    _ssh "cat > '$REMOTE_DIR/usbswitch' && chmod +x '$REMOTE_DIR/usbswitch'" < "$ROOT_DIR/build/usbswitch/usbswitch"
  fi
  WPA_SUPPLICANT_BIN="${WPA_SUPPLICANT_BIN:-$ROOT_DIR/build/wpa_supplicant/wpa_supplicant}"
  if [ -f "$WPA_SUPPLICANT_BIN" ]; then
    echo "Uploading wpa_supplicant: $WPA_SUPPLICANT_BIN"
    _ssh "cat > '$REMOTE_DIR/wpa_supplicant' && chmod +x '$REMOTE_DIR/wpa_supplicant'" < "$WPA_SUPPLICANT_BIN"
  fi
  WPA_CLI_BIN="$(dirname "$WPA_SUPPLICANT_BIN")/wpa_cli"
  if [ -f "$WPA_CLI_BIN" ]; then
    echo "Uploading wpa_cli: $WPA_CLI_BIN"
    _ssh "cat > '$REMOTE_DIR/wpa_cli' && chmod +x '$REMOTE_DIR/wpa_cli'" < "$WPA_CLI_BIN"
  fi
  echo "Upload complete."
}

cmd_env() {
  local e=""
  for v in IFACE REGDOM COUNTRY CHANNEL_PLAN POWER_MGNT IPS_MODE ENUSBSS SSID PASS CHANNEL AP_IP STA_IP USE_DHCP WAIT_FOR_AP GW_IP; do
    if [ -n "${!v:-}" ]; then
      e="$e $v='${!v}'"
    fi
  done
  echo "$e"
}

CMD="${1:-all}"
SUB="${2:-}"
ENV_STR="$(cmd_env)"

case "$CMD" in
  upload)
    upload
    ;;
  load)
    resolve_ko
    _ssh "$ENV_STR sh '$REMOTE_DIR/test_load_driver.sh' '$REMOTE_DIR/$KO_NAME'"
    ;;
  ap)
    _ssh "$ENV_STR sh '$REMOTE_DIR/test_ap.sh' '${SUB:-start}'"
    ;;
  lylink)
    _ssh "$ENV_STR sh '$REMOTE_DIR/test_lylink_wifi.sh' '${SUB:-connect}'"
    ;;
  cleanup)
    _ssh "sh '$REMOTE_DIR/test_ap.sh' stop 2>/dev/null || true; sh '$REMOTE_DIR/test_lylink_wifi.sh' stop 2>/dev/null || true; rm -rf /tmp/en2_ap_test /tmp/en2_lylink_test '$REMOTE_DIR'"
    echo "Cleaned up /tmp test dirs (driver remains loaded until reboot or rmmod 8812au)."
    ;;
  all)
    upload
    _ssh "$ENV_STR sh '$REMOTE_DIR/test_load_driver.sh' '$REMOTE_DIR/$KO_NAME'"
    _ssh "$ENV_STR sh '$REMOTE_DIR/test_ap.sh' start"
    ;;
  *)
    echo "Usage: $0 {upload|load|ap [start|status|stop]|lylink [scan|connect|status|stop]|cleanup|all}"
    echo "Optional env vars: CAR_HOST CAR_PASS IFACE REGDOM COUNTRY CHANNEL_PLAN SSID PASS CHANNEL AP_IP STA_IP USE_DHCP WAIT_FOR_AP GW_IP WPA_SUPPLICANT_BIN"
    exit 1
    ;;
esac
