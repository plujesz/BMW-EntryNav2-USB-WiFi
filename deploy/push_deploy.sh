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
  auto|8812au|88x2bu|both) ;;
  *) echo "push_deploy.sh: invalid --driver '$DRIVER' (expected auto|8812au|88x2bu|both)" >&2; exit 2 ;;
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

if [ "$DRIVER" = "auto" ]; then
  echo "=== Detecting USB Wi-Fi adapter on $CAR_USER@$CAR_HOST ==="
  DETECTED="$(_ssh 'sh -s -- --detect' < "$ROOT_DIR/deploy/load.sh" || true)"
  case "$DETECTED" in
    8812au)
      echo "Detected 8812au adapter"
      DRIVER="8812au"
      ;;
    88x2bu)
      echo "Detected 88x2bu adapter"
      DRIVER="88x2bu"
      ;;
    "8812au 88x2bu")
      echo "Detected both 8812au and 88x2bu adapters"
      DRIVER="both"
      ;;
    *)
      if [ -f "$ROOT_DIR/build/8812au.ko" ] && [ -f "$ROOT_DIR/build/88x2bu.ko" ]; then
        echo "No supported USB adapter detected yet; staging both drivers"
        DRIVER="both"
      elif [ -f "$ROOT_DIR/build/8812au.ko" ]; then
        echo "No supported USB adapter detected yet; staging available 8812au.ko"
        DRIVER="8812au"
      elif [ -f "$ROOT_DIR/build/88x2bu.ko" ]; then
        echo "No supported USB adapter detected yet; staging available 88x2bu.ko"
        DRIVER="88x2bu"
      else
        echo "push_deploy.sh: no driver module found in $ROOT_DIR/build/" >&2
        exit 1
      fi
      ;;
  esac
fi

PASS_ARGS=(--driver "$DRIVER" "${PASS_ARGS[@]}")

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

if [ "$DRIVER" = "8812au" ] || [ "$DRIVER" = "both" ]; then
  cp "$ROOT_DIR/build/8812au.ko" "$STAGE/"
fi
if [ "$DRIVER" = "88x2bu" ] || [ "$DRIVER" = "both" ]; then
  cp "$ROOT_DIR/build/88x2bu.ko" "$STAGE/"
fi
cp "$ROOT_DIR/deploy/load.sh" "$STAGE/"
cp "$ROOT_DIR/deploy/install.sh" "$STAGE/"
cp "$ROOT_DIR/deploy/uninstall.sh" "$STAGE/"
cp "$ROOT_DIR/deploy/usb-wifi-8812au.service" "$STAGE/"
chmod +x "$STAGE/load.sh" "$STAGE/install.sh" "$STAGE/uninstall.sh"

if [ "$WITH_WPA" = "1" ]; then
  cp "$ROOT_DIR/build/wpa_supplicant/wpa_supplicant" "$STAGE/"
  [ -f "$ROOT_DIR/build/wpa_supplicant/wpa_cli" ] && cp "$ROOT_DIR/build/wpa_supplicant/wpa_cli" "$STAGE/"
fi

echo "=== Staging & running install.sh (--driver $DRIVER) on $CAR_USER@$CAR_HOST ==="
INSTALL_ARGS="${PASS_ARGS[*]:-}"
tar -C "$STAGE" -cf - . | _ssh "rm -rf '$REMOTE_STAGE' && mkdir -p '$REMOTE_STAGE' && tar -C '$REMOTE_STAGE' -xf - && sh '$REMOTE_STAGE/install.sh' --stage '$REMOTE_STAGE' $INSTALL_ARGS && rm -rf '$REMOTE_STAGE'"
