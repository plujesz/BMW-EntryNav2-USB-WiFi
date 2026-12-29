#!/usr/bin/env bash
# Retrieve EntryNav2 kernel metadata & wireless modules needed to build or verify 8812au.ko.
# Read-only on the car; stores everything locally under dump/ (git-ignored).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DUMP_DIR="${DUMP_DIR:-$ROOT_DIR/dump}"
CAR_HOST="${CAR_HOST:-169.254.1.0}"
CAR_USER="${CAR_USER:-root}"
CAR_PASS="${CAR_PASS:-}"

SSH_OPTS=(
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o ControlMaster=auto
  -o ControlPath=/tmp/en2_ssh_%h_%p_%r
  -o ControlPersist=30m
)

_ssh() {
  if [ -n "$CAR_PASS" ] && command -v sshpass >/dev/null 2>&1; then
    sshpass -p "$CAR_PASS" ssh "${SSH_OPTS[@]}" "$CAR_USER@$CAR_HOST" "$@"
  else
    ssh "${SSH_OPTS[@]}" "$CAR_USER@$CAR_HOST" "$@"
  fi
}

mkdir -p "$DUMP_DIR/modules" "$DUMP_DIR/cfg"

echo "=== Fetching EntryNav2 kernel info & modules from $CAR_USER@$CAR_HOST -> $DUMP_DIR ==="
_ssh '
  set -eu
  KVER="$(uname -r)"
  echo "=== system_info ===" >&2
  {
    uname -a
    cat /proc/cmdline
    lsmod
  } > /tmp/en2_sysinfo.txt

  T="/tmp/en2_dump_stage"
  rm -rf "$T"
  mkdir -p "$T/modules" "$T/cfg"
  cp /tmp/en2_sysinfo.txt "$T/system_info.txt"
  cat /proc/kallsyms > "$T/kallsyms.txt"

  if [ -f /proc/config.gz ]; then
    zcat /proc/config.gz > "$T/en2_kernel.config"
  elif [ -f "/boot/config-$KVER" ]; then
    cp "/boot/config-$KVER" "$T/en2_kernel.config"
  fi

  [ -f "/boot/zImage-$KVER" ] && cp "/boot/zImage-$KVER" "$T/zImage-$KVER"

  # Dereference symlinks (-L) so real .ko files are captured (e.g. under /opt/app/...)
  MODROOT="/lib/modules/$KVER"
  for rel in \
    updates/net/wireless/cfg80211.ko \
    updates/compat/compat.ko \
    kernel/drivers/usb/gadget/g_ffs.ko \
    modules.alias modules.dep modules.symbols; do
    [ -e "$MODROOT/$rel" ] && cp -L "$MODROOT/$rel" "$T/modules/$(basename "$rel")"
  done
  [ -e "$MODROOT/updates/net/wireless/cfg80211.ko" ] || {
    CFG_REAL="$(find /opt /lib/modules -name cfg80211.ko 2>/dev/null | head -n 1 || true)"
    [ -n "$CFG_REAL" ] && cp -L "$CFG_REAL" "$T/modules/cfg80211.ko"
  }
  [ -e "$MODROOT/updates/compat/compat.ko" ] || {
    CMP_REAL="$(find /opt /lib/modules -name compat.ko 2>/dev/null | head -n 1 || true)"
    [ -n "$CMP_REAL" ] && cp -L "$CMP_REAL" "$T/modules/compat.ko"
  }
  [ -e "$T/modules/g_ffs.ko" ] || {
    GFS_REAL="$(find "$MODROOT" -name g_ffs.ko 2>/dev/null | head -n 1 || true)"
    [ -n "$GFS_REAL" ] && cp -L "$GFS_REAL" "$T/modules/g_ffs.ko"
  }

  for f in \
    /etc/udev/rules.d/additional-wlan-interface.rules \
    /etc/udev/rules.d/wlan-regulatory-domain.rules \
    /lib/systemd/system/wland.service; do
    [ -f "$f" ] && cp "$f" "$T/cfg/"
  done

  tar -C "$T" -czf - .
  rm -rf "$T" /tmp/en2_sysinfo.txt
' | tar -C "$DUMP_DIR" -xzf -

echo "=== Retrieved files ==="
ls -lh "$DUMP_DIR" "$DUMP_DIR/modules" "$DUMP_DIR/cfg"
echo ""
echo "Next step: ./scripts/extract_symvers.sh"
