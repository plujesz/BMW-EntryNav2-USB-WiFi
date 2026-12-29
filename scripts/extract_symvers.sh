#!/usr/bin/env bash
# Reconstruct Module.symvers from a retrieved EntryNav2 dump (dump/ or en2_dump_*).
# Decompresses LZ4 legacy zImage -> vmlinux.bin, extracts __kcrctab CRCs + cfg80211.ko
# and compat.ko exported symbols, and cross-checks CRCs against g_ffs.ko & cfg80211.ko.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DUMP_DIR="${1:-${DUMP_DIR:-$ROOT_DIR/dump}}"
OUT_SYMVERS="${OUT_SYMVERS:-$DUMP_DIR/Module.symvers}"

# Support both flat dump/ layout and older en2_dump_*/en2_dump/ layout
if [ -f "$DUMP_DIR/kallsyms.txt" ]; then
  META_DIR="$DUMP_DIR"
elif [ -f "$DUMP_DIR/en2_dump/kallsyms.txt" ]; then
  META_DIR="$DUMP_DIR/en2_dump"
else
  echo "ERROR: kallsyms.txt not found under $DUMP_DIR" >&2
  exit 1
fi

ZIMAGE="$(ls "$DUMP_DIR"/zImage-* 2>/dev/null | head -n 1 || true)"
if [ -z "$ZIMAGE" ]; then
  echo "ERROR: zImage-* not found in $DUMP_DIR" >&2
  exit 1
fi

CFG_KO="${CFG_KO:-$(find "$DUMP_DIR" -name cfg80211.ko -type f 2>/dev/null | head -n 1 || true)}"
COMPAT_KO="${COMPAT_KO:-$(find "$DUMP_DIR" -name compat.ko -type f 2>/dev/null | head -n 1 || true)}"
GFFS_KO="${GFFS_KO:-$(find "$DUMP_DIR" -name g_ffs.ko -type f 2>/dev/null | head -n 1 || true)}"

if [ -z "$CFG_KO" ] || [ -z "$COMPAT_KO" ]; then
  echo "ERROR: real (non-symlink) cfg80211.ko and compat.ko are required." >&2
  echo "  Pass CFG_KO=/path/to/cfg80211.ko COMPAT_KO=/path/to/compat.ko if stored elsewhere." >&2
  exit 1
fi

VMLINUX="$DUMP_DIR/vmlinux.bin"
if [ ! -s "$VMLINUX" ]; then
  echo "=== 1. Decompressing LZ4 legacy zImage -> $VMLINUX ==="
  python3 - "$ZIMAGE" "$VMLINUX" <<'EOF'
import sys, struct, re

data = open(sys.argv[1], "rb").read()
sig = b"\x02\x21\x4c\x18"
off = data.find(sig)
if off < 0:
    raise SystemExit("LZ4 legacy magic (0x02214c18) not found in zImage")
print(f"Found LZ4 legacy stream at {hex(off)}")

def lz4_block(src):
    out = bytearray()
    i, n = 0, len(src)
    while i < n:
        tok = src[i]; i += 1
        lit = tok >> 4
        if lit == 15:
            while i < n:
                b = src[i]; i += 1; lit += b
                if b != 255: break
        out.extend(src[i:i+lit]); i += lit
        if i >= n: break
        off_b = src[i] | (src[i+1] << 8); i += 2
        if off_b == 0:
            raise ValueError(f"zero match offset at {i}")
        mlen = (tok & 0x0f) + 4
        if (tok & 0x0f) == 15:
            while i < n:
                b = src[i]; i += 1; mlen += b
                if b != 255: break
        pos = len(out) - off_b
        for _ in range(mlen):
            out.append(out[pos]); pos += 1
    return bytes(out)

p = off + 4
vmlinux = bytearray()
while p + 4 <= len(data):
    sz, = struct.unpack_from("<I", data, p)
    if sz == 0 or sz > 0x800000 or p + 4 + sz > len(data):
        break
    vmlinux.extend(lz4_block(data[p+4:p+4+sz]))
    p += 4 + sz

open(sys.argv[2], "wb").write(vmlinux)
print(f"Wrote {len(vmlinux)} bytes to {sys.argv[2]}")
for m in re.findall(rb"Linux version [^\n\x00]{0,200}", vmlinux):
    print("BANNER:", m.decode(errors="ignore"))
EOF
fi

echo "=== 2. Extracting Module.symvers -> $OUT_SYMVERS ==="
python3 - "$VMLINUX" "$META_DIR/kallsyms.txt" "$CFG_KO" "$COMPAT_KO" "$OUT_SYMVERS" <<'EOF'
import sys, struct, subprocess, re

vmlinux = open(sys.argv[1], "rb").read()
kallsyms_lines = open(sys.argv[2], "r", errors="ignore").read().splitlines()
cfg_ko, compat_ko, out_path = sys.argv[3], sys.argv[4], sys.argv[5]

syms = {}
for line in kallsyms_lines:
    parts = line.split()
    if len(parts) >= 3:
        syms[parts[2]] = int(parts[0], 16)

# Locate linux_banner dynamically (supports any FRxx.x release string)
m = re.search(rb"Linux version [^\n\x00]+", vmlinux)
assert m, "linux_banner string not found in vmlinux.bin"
banner_fo = m.start()
base_va = syms["linux_banner"] - banner_fo
print(f"vmlinux base VA: {hex(base_va)} (banner_va={hex(syms['linux_banner'])}, fo={hex(banner_fo)})")

gpl_start = syms.get("__start___ksymtab_gpl", 0)
gpl_stop  = syms.get("__stop___ksymtab_gpl", 0)

entries = {}
for name, va in syms.items():
    if name.startswith("__kcrctab_"):
        sym = name[len("__kcrctab_"):]
        fo = va - base_va
        if 0 <= fo <= len(vmlinux) - 4:
            crc, = struct.unpack_from("<I", vmlinux, fo)
            ks_va = syms.get("__ksymtab_" + sym, 0)
            exp = "EXPORT_SYMBOL_GPL" if (gpl_start <= ks_va < gpl_stop) else "EXPORT_SYMBOL"
            entries[sym] = (crc, "vmlinux", exp)

print(f"Extracted {len(entries)} kernel symbols from vmlinux.bin")

for mod_name, ko_path in [("net/wireless/cfg80211", cfg_ko), ("compat/compat", compat_ko)]:
    out = subprocess.check_output(["readelf", "-sW", ko_path], text=True)
    cnt = 0
    for line in out.splitlines():
        mm = re.search(r":\s+([0-9a-fA-F]+)\s+\d+\s+NOTYPE\s+\w+\s+\w+\s+ABS\s+__crc_(\S+)", line)
        if mm:
            entries[mm.group(2)] = (int(mm.group(1), 16), mod_name, "EXPORT_SYMBOL_GPL")
            cnt += 1
    print(f"Extracted {cnt} symbols from {mod_name}")

with open(out_path, "w") as f:
    for sym, (crc, mod, exp) in sorted(entries.items()):
        f.write(f"0x{crc:08x}\t{sym}\t{mod}\t{exp}\n")
print(f"Wrote {len(entries)} total symbols to {out_path}")
EOF

echo "=== 3. Cross-checking CRCs against reference modules ==="
MODPROBE="$(command -v modprobe || echo /sbin/modprobe)"
BAD=0
for ref in "$GFFS_KO" "$CFG_KO"; do
  [ -z "$ref" ] && continue
  [ ! -f "$ref" ] && continue
  CHECKED=0
  SKIPPED=0
  echo "--- Checking $(basename "$ref") ---"
  while read -r crc sym; do
    line="$(grep -P "\t${sym}\t" "$OUT_SYMVERS" || true)"
    if [ -z "$line" ]; then
      # Expected for symbols exported by other modules not included here (e.g. rfkill, libcomposite)
      SKIPPED=$((SKIPPED + 1))
      continue
    fi
    car_crc="$(echo "$line" | awk '{print $1}')"
    if [ "$crc" != "$car_crc" ]; then
      echo "  MISMATCH: $sym ($crc != $car_crc)"
      BAD=1
    fi
    CHECKED=$((CHECKED + 1))
  done < <("$MODPROBE" --dump-modversions "$ref")
  echo "  Checked $CHECKED symbols (skipped $SKIPPED from other modules)"
  if [ "$CHECKED" -eq 0 ]; then
    echo "  ERROR: no symbols checked for $(basename "$ref")" >&2
    BAD=1
  fi
done

if [ "$BAD" -ne 0 ]; then
  echo "ERROR: Reference CRC cross-check failed!" >&2
  exit 1
fi
echo "=== Module.symvers verified OK! ==="
