#!/bin/sh
# Minimal POSIX sh installer for the EntryNav2 USB Wi-Fi drivers (8812au.ko, 88x2bu.ko, 8852bu.ko).
# Installs only the driver loader + optional usbswitch + systemd unit (+ optional static wpa_supplicant/wpa_cli).
# Never deploys test/lylink scripts or modifies BMW udev/hostapd configs.
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

ROOT="/"
STAGE_DIR="$SCRIPT_DIR"
DRIVER="auto"
WITH_WPA=0
WITH_SYSTEMD=1
NO_REMOUNT=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: install.sh [options]
  --root PATH            Target root directory (default: /; useful for fake-root testing)
  --stage PATH           Directory containing *.ko, load.sh, unit (+ optional usbswitch, wpa_*)
  --driver NAME          Driver to install: auto (default) | 8812au | 88x2bu | 8852bu | both | all
  --with-wpa-supplicant  Also install static wpa_supplicant and wpa_cli to /opt/usb-wifi/
  --no-systemd           Skip installing/enabling usb-wifi-8812au.service
  --no-remount           Skip mount -o remount,rw/ro /
  --dry-run              Print planned actions without modifying anything
  -h, --help             Show help
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --root) ROOT=$2; shift 2 ;;
    --stage) STAGE_DIR=$2; shift 2 ;;
    --driver) DRIVER=$2; shift 2 ;;
    --with-wpa-supplicant) WITH_WPA=1; shift ;;
    --no-systemd) WITH_SYSTEMD=0; shift ;;
    --no-remount) NO_REMOUNT=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "install.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$DRIVER" in
  auto|8812au|88x2bu|8852bu|both|all) ;;
  *) echo "install.sh: invalid --driver '$DRIVER' (expected auto|8812au|88x2bu|8852bu|both|all)" >&2; exit 2 ;;
esac

if [ "$ROOT" = "/" ]; then
  R=""
  IS_LIVE_ROOT=1
else
  R=${ROOT%/}
  IS_LIVE_ROOT=0
  NO_REMOUNT=1
fi

OPT_DIR="$R/opt/usb-wifi"
UNIT_DST="$R/etc/systemd/system/usb-wifi-8812au.service"
DATA_DIR="$R/var/local/data/usb-wifi"

run() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

require_file() {
  if [ ! -f "$1" ]; then
    echo "install.sh: missing required file: $1" >&2
    exit 1
  fi
}

require_file "$STAGE_DIR/load.sh"

case "$DRIVER" in
  8812au|88x2bu|8852bu)
    SELECTED_MODS="$DRIVER"
    ;;
  both)
    SELECTED_MODS="8812au 88x2bu"
    ;;
  all)
    SELECTED_MODS=""
    for m in 8812au 88x2bu 8852bu; do
      [ -f "$STAGE_DIR/${m}.ko" ] && SELECTED_MODS="${SELECTED_MODS:+$SELECTED_MODS }$m"
    done
    if [ -z "$SELECTED_MODS" ]; then
      echo "install.sh: no driver module (.ko) found in $STAGE_DIR" >&2
      exit 1
    fi
    ;;
  auto)
    DETECTED="$(sh "$STAGE_DIR/load.sh" --detect)"
    SELECTED_MODS=""
    if [ -n "$DETECTED" ]; then
      echo "install.sh: auto-detected adapter driver(s): $DETECTED"
      for m in $DETECTED; do
        if [ -f "$STAGE_DIR/${m}.ko" ]; then
          SELECTED_MODS="${SELECTED_MODS:+$SELECTED_MODS }$m"
        else
          echo "install.sh: warning: detected $m adapter, but $STAGE_DIR/${m}.ko is missing" >&2
        fi
      done
    fi
    if [ -z "$SELECTED_MODS" ]; then
      for m in 8812au 88x2bu 8852bu; do
        [ -f "$STAGE_DIR/${m}.ko" ] && SELECTED_MODS="${SELECTED_MODS:+$SELECTED_MODS }$m"
      done
      if [ -n "$SELECTED_MODS" ]; then
        echo "install.sh: installing available driver(s): $SELECTED_MODS"
      else
        echo "install.sh: no driver module (.ko) found in $STAGE_DIR" >&2
        exit 1
      fi
    fi
    ;;
esac

for m in $SELECTED_MODS; do
  require_file "$STAGE_DIR/${m}.ko"
done
if [ "$WITH_SYSTEMD" = "1" ]; then
  require_file "$STAGE_DIR/usb-wifi-8812au.service"
fi
if [ "$WITH_WPA" = "1" ]; then
  require_file "$STAGE_DIR/wpa_supplicant"
fi

REMOUNTED_RW=0
cleanup() {
  if [ "$REMOUNTED_RW" = "1" ] && [ "$DRY_RUN" = "0" ]; then
    sync
    mount -o remount,ro / || echo "install.sh: warning: failed to remount / ro" >&2
  fi
}
trap cleanup EXIT

if [ "$IS_LIVE_ROOT" = "1" ] && [ "$NO_REMOUNT" = "0" ]; then
  echo "--- Remounting / read-write ---"
  run mount -o remount,rw /
  REMOUNTED_RW=1
fi

echo "--- Installing driver files ($SELECTED_MODS) to $OPT_DIR ---"
run mkdir -p "$OPT_DIR" "$DATA_DIR"
for m in $SELECTED_MODS; do
  run cp "$STAGE_DIR/${m}.ko" "$OPT_DIR/${m}.ko"
  run chmod 0644 "$OPT_DIR/${m}.ko"
done
run cp "$STAGE_DIR/load.sh" "$OPT_DIR/load.sh"
run chmod 0755 "$OPT_DIR/load.sh"

if [ -f "$STAGE_DIR/usbswitch" ]; then
  echo "--- Installing usbswitch helper ---"
  run cp "$STAGE_DIR/usbswitch" "$OPT_DIR/usbswitch"
  run chmod 0755 "$OPT_DIR/usbswitch"
fi

if [ "$WITH_WPA" = "1" ]; then
  echo "--- Installing static wpa_supplicant (+ wpa_cli if present) ---"
  run cp "$STAGE_DIR/wpa_supplicant" "$OPT_DIR/wpa_supplicant"
  run chmod 0755 "$OPT_DIR/wpa_supplicant"
  if [ -f "$STAGE_DIR/wpa_cli" ]; then
    run cp "$STAGE_DIR/wpa_cli" "$OPT_DIR/wpa_cli"
    run chmod 0755 "$OPT_DIR/wpa_cli"
  fi
fi

if [ "$WITH_SYSTEMD" = "1" ]; then
  echo "--- Installing systemd unit: $UNIT_DST ---"
  run mkdir -p "$R/etc/systemd/system"
  run cp "$STAGE_DIR/usb-wifi-8812au.service" "$UNIT_DST"
  run chmod 0644 "$UNIT_DST"
  if [ "$IS_LIVE_ROOT" = "1" ] && command -v systemctl >/dev/null 2>&1; then
    run systemctl daemon-reload
    run systemctl enable usb-wifi-8812au.service
  fi
fi

echo "=== install.sh complete ==="
echo "  Killswitch (disable on next boot): touch /var/local/data/usb-wifi/disable"
echo "  Optional overrides:                /var/local/data/usb-wifi/usb-wifi.conf"
