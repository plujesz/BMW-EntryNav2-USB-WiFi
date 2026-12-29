# BMW-EntryNav2-USB-WiFi

Build scripts, compatibility checks, deployment tooling, and in-car test scripts for running Realtek **RTL8812AU / RTL8821AU** (`8812au.ko`) and **RTL8812BU / RTL8822BU** (`88x2bu.ko`) USB Wi-Fi adapters on BMW **HU_ENTRYNAV2** (`3.12.25-FR21.0`) in USB Host mode — with optional static `musl` `wpa_supplicant` + `wpa_cli`.

> **Who this is for:** BMW **HU_ENTRYNAV2 units without built-in Wi-Fi** (no internal WLAN module / factory Wi-Fi antenna). Units with factory internal Wi-Fi can already use BMW's native `wland` / `wlan0` AP directly.

> [!WARNING]
> **Disclaimer / No Warranty:** This project loads an out-of-tree kernel module and can remount the head unit's root filesystem read-write to install a systemd service. **Use at your own risk.** There is **no warranty** of any kind — the authors are not responsible if it fails to work, causes kernel panics/watchdog reboots, damages your head unit, or bricks your vehicle's hardware. Always verify compatibility first and test in RAM (`/tmp`) before installing persistently.

> **No proprietary BMW files are included in this repo.** You retrieve the kernel image, config, `kallsyms`, and `cfg80211.ko`/`compat.ko` from your own head unit into the git-ignored `dump/` directory.
>
> Release artifacts (`8812au.ko`, `88x2bu.ko`, static `wpa_supplicant`, `wpa_cli`) can be attached to GitHub Releases; always run `scripts/verify_car_compat.sh` before loading a prebuilt `.ko` on your car.

## Supported USB Wi-Fi Adapters
- **`8812au.ko`** (`CONFIG_RTL8812A=y`, `CONFIG_RTL8821A=y`): **54 USB IDs**
- **`88x2bu.ko`** (`CONFIG_RTL8822B=y`): **18 USB IDs**

### Verified In-Car (EntryNav2 `3.12.25-FR21.0`)
| Adapter | Chipset | USB ID | Driver | Notes |
|---|---|---|---|---|
| **TP-Link Archer T2U Nano (V1)** | RTL8821AU | `2357:011e` | `8812au.ko` | 5 GHz ch 36 AP & STA (`150 MBit/s`) |

### Possibly Working (Untested on HU)
| Adapter | Chipset | USB ID | Driver |
|---|---|---|---|
| TP-Link Archer T2U v3 | RTL8821AU | `2357:011f` | `8812au.ko` |
| TP-Link Archer T2U Plus | RTL8821AU | `2357:0120` | `8812au.ko` |
| TP-Link Archer T3U V1 | RTL8812BU / 8822BU | `2357:012d` | `88x2bu.ko` |
| TP-Link Archer T3U Nano | RTL8812BU / 8822BU | `2357:012e` | `88x2bu.ko` |
| Mercusys MA30N | RTL8812BU / 8822BU | `2c4e:010a` | `88x2bu.ko` |

*(Plus other OEM RTL8812AU/8821AU/8822BU IDs compiled in — **54** in `8812au.ko`, **18** in `88x2bu.ko`. Check yours with `modinfo <driver>.ko | grep alias` or `os_dep/linux/usb_intf.c`.)*

### Not Supported
- **TP-Link Archer T2UB Nano** (Wi-Fi+BT combo) and **TX20U** (RTL8832AU / Wi-Fi 6).

## Quick Start (Wireless CarPlay / Android Auto)
1. **Plug in a supported USB Wi-Fi adapter** (e.g., TP-Link Archer T2U Nano V1) into the **armrest USB port**.
2. **Verify compatibility first** (read-only check over ENET SSH):
   ```bash
   ./scripts/verify_car_compat.sh --ko build/8812au.ko --ssh root@169.254.1.0
   ```
   *(Only continue if it prints `=== COMPATIBILITY CHECK PASSED ===`. Use `build/88x2bu.ko` for T3U / T3U Nano / MA30N.)*
3. **Test in RAM (`/tmp`) before installing persistently:**
   ```bash
   ./tests/run_car_tests.sh all        # loads driver as wlan1 + starts 5 GHz ch 36 AP test
   ./tests/run_car_tests.sh cleanup    # remove /tmp test files when done
   ```
4. **Install driver auto-start** (driver + systemd unit only; no test scripts):
   ```bash
   ./deploy/push_deploy.sh --dry-run   # preview changes
   ./deploy/push_deploy.sh             # add --driver 88x2bu or --driver both / --with-wpa-supplicant as needed
   ```
   - **`EntryNav2-CarPlay` note:** its `hostapd` fallback backend already targets **`wlan1`** (`wlan0` is only for BMW's native `wland` AP). Optionally add `After=usb-wifi-8812au.service` to `entry-carplay.service`, and set `channel` to `36` (5 GHz) in `EntryNav2-CarPlay`'s `WifiApConfig` instead of its `6U` (2.4 GHz) fallback default.
   - **Escape hatch:** `ssh root@169.254.1.0 'touch /var/local/data/usb-wifi/disable'` disables auto-load on next boot.

## Repository Layout
```text
├── patches/
│   ├── rtl8812au-ti-r85-linux312.patch   # 8812au fixes (TI R8.5 cfg80211, 3.12, EFUSE chplan, T2U v3)
│   └── rtl88x2bu-ti-r85-linux312.patch   # 88x2bu fixes (TI R8.5 cfg80211, Mercusys MA30N)
├── scripts/
│   ├── fetch_car_dump.sh                 # Read-only SSH dump of kernel/modules -> dump/ (git-ignored)
│   ├── extract_symvers.sh                # LZ4 zImage -> vmlinux.bin -> dump/Module.symvers
│   ├── setup_build_env.sh                # Linaro GCC 4.7.3 + 3.12.25 + TI R8.5 headers + rtl8812au
│   ├── build_driver.sh                   # Build, strip, and CRC-verify build/8812au.ko
│   ├── build_88x2bu.sh                   # Build, strip, and CRC-verify build/88x2bu.ko
│   ├── build_wpa_supplicant.sh           # Build static musl ARMv7 wpa_supplicant + wpa_cli
│   └── verify_car_compat.sh              # Verify a .ko matches a dump/ or live HU before insmod
├── deploy/
│   ├── load.sh                           # Idempotent boot loader (never calls rmmod)
│   ├── usb-wifi-8812au.service           # systemd oneshot unit with killswitch
│   ├── install.sh                        # Minimal installer (optional --with-wpa-supplicant)
│   ├── uninstall.sh
│   └── push_deploy.sh                    # Single tar-over-SSH deploy helper
└── tests/                                # RAM-only /tmp verification scripts (never deployed by deploy/)
    ├── run_car_tests.sh
    ├── test_load_driver.sh
    ├── test_ap.sh                        # 5 GHz ch 36 WPA2-PSK AP test (EntryNav2-CarPlay settings)
    └── test_lylink_wifi.sh               # STA scan/connect test (default static 192.168.43.190/24)
```

## Key Technical Finding (TI R8.5 `cfg80211` ABI)
EntryNav2 runs Linux **`3.12.25-FR21.0`**, but its `cfg80211.ko` is TI WiLink8 **`R8.5`** (`wl18xx` `cb51164`, Linux **`3.14.0-rc2`**, `backports` `0d46f43`) built with **`09-cfg80211-wext-padding`**, which prepends `u8 padding[2048]` to `struct wiphy`.

Compiling against vanilla `3.12.25` headers causes a kernel panic at runtime. `scripts/setup_build_env.sh` creates `build/r85_inc` with the patched `3.14.0-rc2` headers (`offsetof(rdev, wiphy.dev) = 2592 / 0xa20`, `sizeof(rdev) = 3104 / 0xc20`).

### Driver Patches (`patches/rtl8812au-ti-r85-linux312.patch`)
Based on `gnab/rtl8812au` commit `4fa0ce3`:
- `include/ioctl_cfg80211.h`: adds `u8 rtw_sme_state` to `struct rtw_wdev_priv`; passes `flags=0` to `cfg80211_rx_mgmt`.
- `os_dep/linux/ioctl_cfg80211.c`: `cfg80211_put_bss(wiphy, bss)`; replaces removed `pwdev->sme_state` with `rtw_sme_state`; updates `cfg80211_rtw_mgmt_tx` to `struct cfg80211_mgmt_tx_params *params`.
- `os_dep/osdep_service.c`: fixes `kernel_read` / `kernel_write` argument order for Linux `< 4.14`.
- `hal/hal_com.c` & `core/rtw_mlme_ext.c`: allows explicit `rtw_channel_plan=` to override EFUSE `EEPROM_CHANNEL_PLAN_BY_HW_MASK` (`0x80`) and logs the selected channel plan + channel count.

## 1. Check If a Prebuilt `8812au.ko` Matches Your Car
If you downloaded a prebuilt `8812au.ko` (e.g., from a GitHub Release), verify it **before** running `insmod`:
```bash
# Live read-only check over SSH (dumps to a temp dir, checks vermagic + all symbol CRCs + cfg80211 wiphy padding)
./scripts/verify_car_compat.sh --ko /path/to/8812au.ko --ssh root@169.254.1.0

# Or against an existing local dump/
./scripts/verify_car_compat.sh --ko /path/to/8812au.ko --dump dump
```
Only proceed if it prints `=== COMPATIBILITY CHECK PASSED ===`.

## 2. Build From Source
```bash
# 1. Retrieve kernel image, config, kallsyms, cfg80211.ko, compat.ko, g_ffs.ko -> dump/ (git-ignored)
./scripts/fetch_car_dump.sh

# 2. Decompress LZ4 zImage -> vmlinux.bin and reconstruct + verify dump/Module.symvers
./scripts/extract_symvers.sh

# 3. Download toolchain (Linaro GCC 4.7.3), Linux 3.12.25, TI R8.5 headers, gnab/rtl8812au -> build/
./scripts/setup_build_env.sh

# 4. Patch, cross-compile, strip, and verify build/8812au.ko
./scripts/build_driver.sh
# (Use APPLY_PATCH=1 ./scripts/build_driver.sh to reset and reapply the patch)

# 4b. Optional: cross-compile build/88x2bu.ko (RTL8812BU/8822BU: T3U, T3U Nano, Mercusys MA30N)
./scripts/build_88x2bu.sh

# 5. Optional: cross-compile static musl ARMv7 wpa_supplicant + wpa_cli
# Requires arm-linux-musleabihf-cross (override path with MUSL_TC=...)
./scripts/build_wpa_supplicant.sh
```
Host build dependencies (Debian/Ubuntu): `build-essential bc bison flex libssl-dev libelf-dev lzop wget curl xz-utils bzip2 python3 git libc6-i386 lib32stdc++6 lib32z1` (32-bit libs are needed by the 2013 Linaro GCC binary).

## 3. Deploy (Auto-Start on HU, Driver Only)
Installs only `/opt/usb-wifi/8812au.ko`, `/opt/usb-wifi/load.sh`, and `/etc/systemd/system/usb-wifi-8812au.service` (plus optional static `wpa_supplicant` + `wpa_cli`). Never deploys `tests/` or modifies BMW udev/`hostapd` configs.

```bash
# Preview actions without modifying the HU
./deploy/push_deploy.sh --with-wpa-supplicant --dry-run

# Install driver + systemd auto-start (remounts / rw, then back to ro)
./deploy/push_deploy.sh                        # 8812au + systemd only
./deploy/push_deploy.sh --driver 88x2bu        # 88x2bu + systemd only
./deploy/push_deploy.sh --driver both          # both 8812au.ko & 88x2bu.ko
./deploy/push_deploy.sh --with-wpa-supplicant  # also installs static wpa_supplicant + wpa_cli

# Escape hatch (disable auto-load on next boot without touching /)
ssh root@169.254.1.0 'touch /var/local/data/usb-wifi/disable'

# Optional overrides in /var/local/data/usb-wifi/usb-wifi.conf (KEY=VALUE):
#   DRIVER=auto IFACE=wlan1 REGDOM=PL CHANNEL_PLAN=0x11 POWER_MGNT=0 IPS_MODE=0 ENUSBSS=0
#   WAIT_IFACE_SEC=10 BRING_UP=0
```
To uninstall on the HU: `sh uninstall.sh` (add `--purge` to remove `/var/local/data/usb-wifi/`; reboot to unload `8812au`).

*(Note: scripts do not embed SSH passwords. Pass `CAR_PASS=...` with `sshpass` installed, or rely on the interactive prompt / SSH `ControlMaster` reuse.)*

## 4. In-Car RAM-Only Tests (`tests/`)
```bash
./tests/run_car_tests.sh all               # upload + load + start 5 GHz AP test
./tests/run_car_tests.sh ap status         # check hostapd state, stations & DHCP leases
./tests/run_car_tests.sh lylink scan       # verify 5 GHz scan works
./tests/run_car_tests.sh lylink connect    # STA connect, default static 192.168.43.190/24
./tests/run_car_tests.sh cleanup           # stop daemons & delete /tmp test dirs
```

### Verified In-Car Results (TP-Link Archer T2U Nano V1 `2357:011e`)
- **AP mode (`test_ap.sh`):** 5 GHz channel 36 (`hw_mode=a`, WPA2-PSK CCMP) with `hostapd v2.1-devel`; client associated and completed the 4-way handshake (`set pairwise key to hw: alg:4`).
- **STA mode (`test_lylink_wifi.sh connect`):** Connected to a 5 GHz ch 36 WPA2-PSK AP (`-45 dBm`) using static `musl` `wpa_supplicant v2.10` (`PTK=CCMP GTK=CCMP`), `150.0 MBit/s`, static `192.168.43.190/24`, ping `192.168.43.1` **4/4, 0% loss, avg `2.873 ms`**.

## EntryNav2 Gotchas
- **EFUSE channel plan mask (`hw=0xba`):** Archer T2U Nano V1 sets `EEPROM_CHANNEL_PLAN_BY_HW_MASK` (`0x80`), causing unpatched `gnab/rtl8812au` to ignore `rtw_channel_plan=0x11` and drop all 5 GHz channels during scans. Fixed in `hal/hal_com.c`; loader scripts pass `rtw_channel_plan=0x11` by default (ch 1–11, 36–48, 149–165 active scan).
- **Power saving:** `iw dev wlan1 set power_save off` does **not** disable Realtek's internal LPS/IPS/USB-suspend params. Loader scripts pass `rtw_power_mgnt=0 rtw_ips_mode=0 rtw_enusbss=0` by default. Pair permanent STA links with periodic keepalive traffic so `hostapd` does not age out `wlan1` as idle.
- **No `rmmod`:** `gnab/rtl8812au` v4.2.3 can hang/watchdog-reboot on `rmmod 8812au` (especially after stopping `wpa_supplicant`). `deploy/load.sh` and `usb-wifi-8812au.service` intentionally never call `rmmod`.
- **Udev rules:** BMW's `wlan-regulatory-domain.rules` runs `iw reg set XA` on `wlan0`, and `additional-wlan-interface.rules` runs `iw phy phy0 interface add wlan1 type managed` on `wlan*`. Default `ifname=wlan1` avoids the `XA` rule.
- **Static `musl` `time_t`:** Static `musl` 1.2 (`64-bit time_t`) works cleanly on Linux `3.12.25` — no dynamic `*_time64` imports, automatic syscall fallback on `ENOSYS`, and neither `wpa_supplicant` nor `libnl-3.10.0` uses `SO_TIMESTAMP`/`SIOCGSTAMP`/`SO_RCVTIMEO`/`SO_SNDTIMEO`.
- **BusyBox `sleep`:** EntryNav2 ships BusyBox `v1.21.1`, whose `sleep` accepts integer seconds only.
- **Read-only `/`:** `/etc/resolv.conf` is read-only; scripts keep runtime files in `/tmp`.

## License / Legal
- Realtek driver patches apply to upstream `gnab/rtl8812au` (GPLv2).
- `wpa_supplicant` / `wpa_cli` are BSD-licensed (build scripts pull from `w1.fi` and `github.com/thom311/libnl`).
- Do **not** commit or redistribute BMW firmware, `zImage`, `kallsyms.txt`, `cfg80211.ko`, `compat.ko`, or `Module.symvers` extracted from a head unit.
