#!/bin/sh
# Uninstall the EntryNav2 USB Wi-Fi driver package installed by deploy/install.sh.
# Does not call rmmod 8812au (reboot to unload cleanly).
set -eu

ROOT="/"
NO_REMOUNT=0
DRY_RUN=0
PURGE=0

usage() {
  cat <<'EOF'
Usage: uninstall.sh [options]
  --root PATH     Target root directory (default: /)
  --purge         Also remove /var/local/data/usb-wifi/
  --no-remount    Skip mount -o remount,rw/ro /
  --dry-run       Print planned actions without modifying anything
  -h, --help      Show help
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --root) ROOT=$2; shift 2 ;;
    --purge) PURGE=1; shift ;;
    --no-remount) NO_REMOUNT=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "uninstall.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ "$ROOT" = "/" ]; then
  R=""
  IS_LIVE_ROOT=1
else
  R=${ROOT%/}
  IS_LIVE_ROOT=0
  NO_REMOUNT=1
fi

run() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

REMOUNTED_RW=0
cleanup() {
  if [ "$REMOUNTED_RW" = "1" ] && [ "$DRY_RUN" = "0" ]; then
    sync
    mount -o remount,ro / || echo "uninstall.sh: warning: failed to remount / ro" >&2
  fi
}
trap cleanup EXIT

if [ "$IS_LIVE_ROOT" = "1" ] && [ "$NO_REMOUNT" = "0" ]; then
  run mount -o remount,rw /
  REMOUNTED_RW=1
fi

if [ "$IS_LIVE_ROOT" = "1" ] && command -v systemctl >/dev/null 2>&1; then
  if [ "$DRY_RUN" = "1" ]; then
    echo "[dry-run] systemctl disable usb-wifi-8812au.service"
  else
    systemctl disable usb-wifi-8812au.service 2>/dev/null || true
  fi
fi

run rm -f "$R/etc/systemd/system/usb-wifi-8812au.service"
run rm -rf "$R/opt/usb-wifi"

if [ "$PURGE" = "1" ]; then
  run rm -rf "$R/var/local/data/usb-wifi"
fi

if [ "$IS_LIVE_ROOT" = "1" ] && command -v systemctl >/dev/null 2>&1; then
  if [ "$DRY_RUN" = "1" ]; then
    echo "[dry-run] systemctl daemon-reload"
  else
    systemctl daemon-reload
  fi
fi

echo "=== uninstall.sh complete (reboot to unload 8812au if currently loaded) ==="
