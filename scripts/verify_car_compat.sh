#!/usr/bin/env bash
# Verify whether prebuilt or freshly built .ko driver(s) match a specific EntryNav2 car.
# Checks:
#   1. vermagic exact match (kernel release, SMP, preempt, modversions, ARMv7 p2v8)
#   2. Every symbol CRC in each .ko __versions against Module.symvers
#   3. Optional: TI R8.5 cfg80211.ko version & 2048-byte struct wiphy padding (wiphy_new)
#
# Usage:
#   ./scripts/verify_car_compat.sh [--ko path/to/driver.ko] [--dump path/to/dump]
#   ./scripts/verify_car_compat.sh [--ko path/to/driver.ko] [--ssh root@169.254.1.0]
#   (If --ko is omitted, checks all *.ko found under build/.)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
KO_PATH=""
DUMP_DIR=""
SSH_TARGET=""
CAR_PASS="${CAR_PASS:-}"
EXPECTED_VERMAGIC="${EXPECTED_VERMAGIC:-3.12.25-FR21.0 SMP preempt mod_unload modversions ARMv7 p2v8}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ko) KO_PATH="$2"; shift 2 ;;
    --dump) DUMP_DIR="$2"; shift 2 ;;
    --ssh) SSH_TARGET="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

KO_FILES=()
if [ -n "$KO_PATH" ]; then
  if [ ! -f "$KO_PATH" ]; then
    echo "ERROR: module not found: $KO_PATH" >&2
    exit 1
  fi
  KO_FILES=("$KO_PATH")
else
  for candidate in "$ROOT_DIR"/build/*.ko; do
    [ -f "$candidate" ] && KO_FILES+=("$candidate")
  done
  if [ "${#KO_FILES[@]}" -eq 0 ]; then
    echo "ERROR: no .ko modules found in $ROOT_DIR/build/ (pass --ko <path>)" >&2
    exit 1
  fi
fi

MODINFO="$(command -v modinfo || echo /sbin/modinfo)"
MODPROBE="$(command -v modprobe || echo /sbin/modprobe)"

if [ -n "$SSH_TARGET" ]; then
  TMP_DUMP="$(mktemp -d)"
  trap 'rm -rf "$TMP_DUMP"' EXIT
  SSH_OPTS=(
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o ControlMaster=auto
    -o ControlPath=/tmp/en2_ssh_%h_%p_%r
    -o ControlPersist=30m
  )
  _ssh() {
    if [ -n "$CAR_PASS" ] && command -v sshpass >/dev/null 2>&1; then
      sshpass -p "$CAR_PASS" ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "$@"
    else
      ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "$@"
    fi
  }
  echo "=== Live check against $SSH_TARGET (read-only) ==="
  REMOTE_KVER="$(_ssh 'uname -r')"
  echo "Car uname -r: $REMOTE_KVER"
  for kf in "${KO_FILES[@]}"; do
    kf_kver="$("$MODINFO" -F vermagic "$kf" | sed 's/[[:space:]]*$//' | awk '{print $1}')"
    if [ "$REMOTE_KVER" != "$kf_kver" ]; then
      echo "FAIL: kernel release mismatch for $kf (module=$kf_kver, car=$REMOTE_KVER)" >&2
      exit 1
    fi
  done
  echo "Fetching dump into temp dir to verify exact CRCs & cfg80211 ABI..."
  CAR_USER="${SSH_TARGET%@*}" CAR_HOST="${SSH_TARGET#*@}" DUMP_DIR="$TMP_DUMP" \
    "$ROOT_DIR/scripts/fetch_car_dump.sh" >/dev/null
  DUMP_DIR="$TMP_DUMP" "$ROOT_DIR/scripts/extract_symvers.sh" >/dev/null
  DUMP_DIR="$TMP_DUMP"
fi

if [ -z "$DUMP_DIR" ]; then
  if [ -f "$ROOT_DIR/dump/Module.symvers" ]; then
    DUMP_DIR="$ROOT_DIR/dump"
  else
    DUMP_DIR="$(ls -td "$ROOT_DIR"/en2_dump_* 2>/dev/null | head -n 1 || true)"
  fi
fi

if [ -z "$DUMP_DIR" ] || [ ! -f "$DUMP_DIR/Module.symvers" ]; then
  echo "ERROR: No Module.symvers found. Provide --dump <dir> or --ssh root@169.254.1.0." >&2
  exit 1
fi

CAR_KVER=""
if [ -f "$DUMP_DIR/system_info.txt" ]; then
  CAR_KVER="$(awk 'NR==1{print $3}' "$DUMP_DIR/system_info.txt")"
elif [ -f "$DUMP_DIR/en2_dump/system_info.txt" ]; then
  CAR_KVER="$(awk 'NR==1{print $3}' "$DUMP_DIR/en2_dump/system_info.txt")"
fi

for KO_PATH in "${KO_FILES[@]}"; do
  echo "=== Candidate module: $KO_PATH ==="
  "$MODINFO" "$KO_PATH" | grep -E 'filename|version|srcversion|depends|vermagic'
  KO_VERMAGIC="$("$MODINFO" -F vermagic "$KO_PATH" | sed 's/[[:space:]]*$//')"
  KO_KVER="$(echo "$KO_VERMAGIC" | awk '{print $1}')"

  echo "=== 1. Check vermagic ==="
  if [ -n "$CAR_KVER" ] && [ "$CAR_KVER" != "$KO_KVER" ]; then
    echo "FAIL: kernel release mismatch (module=$KO_KVER, dump=$CAR_KVER)" >&2
    exit 1
  fi
  if [ "$KO_VERMAGIC" != "$EXPECTED_VERMAGIC" ]; then
    echo "FAIL: vermagic mismatch!" >&2
    echo "  got:      '$KO_VERMAGIC'" >&2
    echo "  expected: '$EXPECTED_VERMAGIC'" >&2
    exit 1
  fi
  echo "OK: $KO_VERMAGIC"

  echo "=== 2. Check ALL symbol CRCs against $DUMP_DIR/Module.symvers ==="
  TOTAL=0
  BAD=0
  while read -r crc sym; do
    TOTAL=$((TOTAL + 1))
    line="$(grep -P "\t${sym}\t" "$DUMP_DIR/Module.symvers" || true)"
    if [ -z "$line" ]; then
      echo "  MISSING: $sym"
      BAD=1
      continue
    fi
    car_crc="$(echo "$line" | awk '{print $1}')"
    if [ "$crc" != "$car_crc" ]; then
      echo "  MISMATCH: $sym (module=$crc != car=$car_crc)"
      BAD=1
    fi
  done < <("$MODPROBE" --dump-modversions "$KO_PATH")

  if [ "$BAD" -ne 0 ]; then
    echo "FAIL: CRC check failed for $KO_PATH — do NOT insmod this .ko on this car!" >&2
    exit 1
  fi
  echo "OK: all $TOTAL symbols matched bit-for-bit"
done

echo "=== 3. Check cfg80211.ko TI R8.5 + 2048-byte wiphy padding (if available) ==="
CFG_KO="$(find "$DUMP_DIR" -name cfg80211.ko -type f 2>/dev/null | head -n 1 || true)"
OBJDUMP="$(command -v arm-linux-gnueabihf-objdump || ls "$ROOT_DIR"/build/gcc-linaro-*/bin/arm-linux-gnueabihf-objdump 2>/dev/null | head -n 1 || true)"
if [ -n "$CFG_KO" ]; then
  CFG_VER="$("$MODINFO" -F version "$CFG_KO" 2>/dev/null || true)"
  echo "cfg80211.ko version: ${CFG_VER:-unknown}"
  if [ -n "$OBJDUMP" ] && [ -x "$OBJDUMP" ]; then
    ALLOC_LINE="$("$OBJDUMP" -d "$CFG_KO" | awk '/<wiphy_new>:/,/^$/' | grep -E 'add\s+r0,\s*r4,\s*#3104|add\s+r6,\s*r4,\s*#2592' || true)"
    if [ -n "$ALLOC_LINE" ]; then
      echo "OK: cfg80211.ko wiphy_new matches TI R8.5 padded layout (0xc20 / 0xa20)"
    else
      echo "WARNING: could not confirm 0xc20/0xa20 in wiphy_new — inspect cfg80211.ko manually!" >&2
    fi
  else
    echo "NOTE: ARM objdump not installed; skipped wiphy_new disassembly check."
  fi
else
  echo "NOTE: real cfg80211.ko not present in $DUMP_DIR; skipped wiphy_new check."
fi

echo "=== COMPATIBILITY CHECK PASSED ==="
