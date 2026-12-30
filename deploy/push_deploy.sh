#!/usr/bin/env bash
# Host-side helper to stage & install the minimal USB Wi-Fi driver package on EntryNav2.
# Transfers files in a single tar-over-SSH stream. Does NOT upload tests/ or lylink scripts.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CAR_HOST="${CAR_HOST:-169.254.1.0}"
CAR_USER="${CAR_USER:-root}"
CAR_PASS="${CAR_PASS:-}"
REMOTE_STAGE="/tmp/en2_usb_wifi_stage"

DRIVER="auto"
WITH_WPA=0
PASS_ARGS=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --driver) DRIVER="$2"; shift 2 ;;
    --with-wpa-supplicant) WITH_WPA=1; PASS_ARGS+=("$1"); shift ;;
    *) PASS_ARGS+=("$1"); shift ;;
  esac
done

case "$DRIVER" in
  auto|8812au|88x2bu|8852bu|both|all) ;;
  *) echo "push_deploy.sh: invalid --driver '$DRIVER' (expected auto|8812au|88x2bu|8852bu|both|all)" >&2; exit 2 ;;
esac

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

STAGE_MODS=""
case "$DRIVER" in
  8812au|88x2bu|8852bu)
    STAGE_MODS="$DRIVER"
    ;;
  both)
    STAGE_MODS="8812au 88x2bu"
    ;;
  all)
    for m in 8812au 88x2bu 8852bu; do
      [ -f "$ROOT_DIR/build/${m}.ko" ] && STAGE_MODS="${STAGE_MODS:+$STAGE_MODS }$m"
    done
    ;;
  auto)
    echo "=== Detecting USB Wi-Fi adapter on $CAR_USER@$CAR_HOST ==="
    DETECTED="$(_ssh 'sh -s -- --detect' < "$ROOT_DIR/deploy/load.sh" || true)"
    if [ -n "$DETECTED" ]; then
      echo "Detected adapter driver(s): $DETECTED"
      for m in $DETECTED; do
        if [ -f "$ROOT_DIR/build/${m}.ko" ]; then
          STAGE_MODS="${STAGE_MODS:+$STAGE_MODS }$m"
        else
          echo "push_deploy.sh: warning: detected $m adapter, but $ROOT_DIR/build/${m}.ko is missing" >&2
        fi
      done
    fi
    if [ -z "$STAGE_MODS" ]; then
      for m in 8812au 88x2bu 8852bu; do
        [ -f "$ROOT_DIR/build/${m}.ko" ] && STAGE_MODS="${STAGE_MODS:+$STAGE_MODS }$m"
      done
      [ -n "$STAGE_MODS" ] && echo "No supported USB adapter detected yet; staging available driver(s): $STAGE_MODS"
    fi
    ;;
esac

if [ -z "$STAGE_MODS" ]; then
  echo "push_deploy.sh: no driver module found in $ROOT_DIR/build/" >&2
  exit 1
fi

PASS_ARGS=(--driver "$DRIVER" "${PASS_ARGS[@]}")

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

for m in $STAGE_MODS; do
  cp "$ROOT_DIR/build/${m}.ko" "$STAGE/"
done
cp "$ROOT_DIR/deploy/load.sh" "$STAGE/"
cp "$ROOT_DIR/deploy/install.sh" "$STAGE/"
cp "$ROOT_DIR/deploy/uninstall.sh" "$STAGE/"
cp "$ROOT_DIR/deploy/usb-wifi-8812au.service" "$STAGE/"
chmod +x "$STAGE/load.sh" "$STAGE/install.sh" "$STAGE/uninstall.sh"

if [ -f "$ROOT_DIR/build/usbswitch/usbswitch" ]; then
  cp "$ROOT_DIR/build/usbswitch/usbswitch" "$STAGE/"
  chmod +x "$STAGE/usbswitch"
fi

if [ "$WITH_WPA" = "1" ]; then
  cp "$ROOT_DIR/build/wpa_supplicant/wpa_supplicant" "$STAGE/"
  [ -f "$ROOT_DIR/build/wpa_supplicant/wpa_cli" ] && cp "$ROOT_DIR/build/wpa_supplicant/wpa_cli" "$STAGE/"
fi

echo "=== Staging & running install.sh (--driver $DRIVER: $STAGE_MODS) on $CAR_USER@$CAR_HOST ==="
INSTALL_ARGS="${PASS_ARGS[*]:-}"
tar -C "$STAGE" -cf - . | _ssh "rm -rf '$REMOTE_STAGE' && mkdir -p '$REMOTE_STAGE' && tar -C '$REMOTE_STAGE' -xf - && sh '$REMOTE_STAGE/install.sh' --stage '$REMOTE_STAGE' $INSTALL_ARGS && rm -rf '$REMOTE_STAGE'"
