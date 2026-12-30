# BMW-EntryNav2-USB-WiFi

USB Wi-Fi kernel drivers (**`8812au.ko`**, **`88x2bu.ko`**, and **`8852bu.ko`**) plus static `musl` **`usbswitch`** (for `0bda:1a2b` mode switching) and optional static `musl` `wpa_supplicant` / `wpa_cli` for **BMW HU_ENTRYNAV2 units without built-in Wi-Fi** (no internal WLAN module / factory antenna), running Linux `3.12.25-FR21.0` in USB Host mode.

> Units with factory internal Wi-Fi can already use BMW's native `wland` / `wlan0` AP directly.
>
> **Disclaimer / No Warranty:** This project loads out-of-tree kernel modules and can remount the head unit's root filesystem read-write to install a systemd service. **Use at your own risk.** No warranty is provided — you are responsible for any kernel panics, watchdog reboots, or bricked hardware. Always verify compatibility and test in `/tmp` before installing persistently.

---

## Supported USB Wi-Fi Adapters

### Verified In-Car (`3.12.25-FR21.0`)
| Adapter | Chipset | USB ID | Driver | Notes |
|---|---|---|---|---|
| **TP-Link Archer T2U Nano (V1)** | RTL8821AU | `2357:011e` | `8812au.ko` | 5 GHz ch 36 AP & STA (`150 MBit/s`) |

### Possibly Working (Untested with Adapter on HU)
| Adapter | Chipset | USB ID | Driver | Notes |
|---|---|---|---|---|
| TP-Link Archer T2U v3 | RTL8821AU | `2357:011f` | `8812au.ko` | — |
| TP-Link Archer T2U Plus | RTL8821AU | `2357:0120` | `8812au.ko` | — |
| TP-Link Archer T3U V1 | RTL8812BU / 8822BU | `2357:012d` | `88x2bu.ko` | — |
| TP-Link Archer T3U Nano | RTL8812BU / 8822BU | `2357:012e` | `88x2bu.ko` | — |
| Mercusys MA30N | RTL8812BU / 8822BU | `2c4e:010a` | `88x2bu.ko` | — |
| TP-Link Archer TX20U | RTL8832BU / 8852BU | `35bc:0100` (CD: `0bda:1a2b`) | `8852bu.ko` + `usbswitch` | `insmod` & `usbswitch` verified on HU (no adapter yet) |
| TP-Link Archer TX20U Nano | RTL8832BU / 8852BU | `35bc:0108` (CD: `0bda:1a2b`) | `8852bu.ko` + `usbswitch` | `insmod` & `usbswitch` verified on HU (no adapter yet) |

Additional upstream OEM IDs are compiled in (**52** unique in `8812au.ko`, **18** in `88x2bu.ko`, **16** in `8852bu.ko`). Check yours with `modinfo <driver>.ko | grep alias` or `os_dep/linux/usb_intf.c`.

> **Mode-switchable Realtek adapters (`0bda:1a2b`):** Some adapters (including Archer TX20U / TX20U Nano and other Realtek sticks) first enumerate as a virtual driver CD (`0bda:1a2b`). `deploy/load.sh` automatically runs the static C `usbswitch` helper (strict allowlist: `0bda:1a2b` only) before driver detection and waits 4 s for USB re-enumeration.
>
> **Note on Wi-Fi 6 (`8852bu.ko`):** EntryNav2 ships `hostapd v2.1-devel` (pre-Wi-Fi 6), so AP mode operates in 802.11a/n/ac rather than 802.11ax.

**Not supported:** TP-Link Archer T2UB Nano (Wi-Fi+BT combo), TP-Link Archer TX20U Plus (`2357:013f` / `2357:0141`, RTL8832AU — different chipset from TX20U / TX20U Nano).

---

## Quick Start

1. **Plug a supported USB Wi-Fi adapter** (e.g., Archer T2U Nano V1) into the **armrest USB port** *(optional during install — if no adapter is plugged in, all available drivers are installed for hotplug)*.
2. **Download and extract the [latest release tarball](https://github.com/plujesz/BMW-EntryNav2-USB-WiFi/releases/latest)**, then `cd` into it (artifacts are already placed under `build/` — no manual copying needed):
   ```bash
   tar -xzf BMW-EntryNav2-USB-WiFi-v*.tar.gz
   cd BMW-EntryNav2-USB-WiFi-v*
   sha256sum -c SHA256SUMS.txt
   ```
   *(Or [build from source](#build-from-source) below.)*
3. **Verify compatibility before loading** (read-only over ENET SSH — checks all `.ko` files in `build/` automatically):
   ```bash
   ./scripts/verify_car_compat.sh --ssh root@169.254.1.0
   # Or offline against a local dump/:
   ./scripts/verify_car_compat.sh --dump dump
   ```
   Only proceed if it prints `=== COMPATIBILITY CHECK PASSED ===`. (Use `--ko <path>` if you only want to check one specific module.)
4. **Install driver auto-start** (remounts `/` read-write, then back to read-only; auto-detects the plugged-in adapter or installs all available drivers for hotplug):
   ```bash
   ./deploy/push_deploy.sh --dry-run   # optional preview
   ./deploy/push_deploy.sh
   ```
   *(Optional, from a full repo clone) test in RAM (`/tmp`) first before installing persistently:*
   ```bash
   ./tests/run_car_tests.sh all        # auto-detects adapter (or loads first built .ko for dry-run) + 5 GHz ch 36 AP test
   ./tests/run_car_tests.sh ap status  # inspect hostapd state, stations & DHCP leases
   ./tests/run_car_tests.sh cleanup    # stop test daemons & remove /tmp test dirs
   ```

### CarPlay & Android Auto Compatibility
This repo provides the **USB Wi-Fi driver (`wlan1`) only**. **Neither `EntryNav2-CarPlay` nor `EntryNav2-Android-Auto` works out of the box** on Wi-Fi-less units — both need app-side changes for wireless use over `wlan1`:

- **`EntryNav2-CarPlay`:** needs a patch + rebuild. Stock builds pick BMW's native `wland` / `wlan0` backend whenever `vmostd` is running (even with no `wlan0`) and default `hostapd` to 2.4 GHz ch 6. Wireless CarPlay over `8812au.ko` (`wlan1`, 5 GHz ch 36) was tested connecting and streaming video with:
  - `isNativeEnvironmentPresent()` requiring `wlan0` + `carplay.conf` options (`ap_backend=hostapd`, `ap_channel=36`, `ap_country=PL`, `ap_udhcpd=0`; AirPlay runs over IPv6 link-local `fe80::`, so DHCP isn't needed),
  - upstream PR #96 (default MFi coprocessor for wireless, merged to `main`), and
  - upstream PR #93 (active BT dialing to the iPhone, open at time of writing).
  - *(Known quirks: `gnab/rtl8812au` v4.2.3 leaves `iw dev wlan1 station dump` empty so `wifi-link` logs `0 station(s)` while `hostapd_cli` reports `num_sta[0]=1`; `ap_udhcpd=1` loops because `wlan1` has no IPv4 address.)*
- **`EntryNav2-Android-Auto`:** expects BMW's native `wland` / `wlan0` AP (or USB cable mode on Wi-Fi-less units). No out-of-the-box `wlan1` / `hostapd` backend is documented.

*(Scripts never embed SSH passwords. Pass `CAR_PASS=...` with `sshpass` installed, or use the interactive prompt with SSH `ControlMaster` reuse.)*

---

## Deploy Options & Uninstall

Installs only `/opt/usb-wifi/` (`8812au.ko`, `88x2bu.ko`, and/or `8852bu.ko`, `load.sh`, `usbswitch` if built, optional `wpa_supplicant` + `wpa_cli`) and `/etc/systemd/system/usb-wifi-8812au.service`. Test scripts under `tests/` are never deployed to the head unit.

```bash
./deploy/push_deploy.sh                        # auto-detect (or stage all built drivers) + usbswitch + systemd
./deploy/push_deploy.sh --driver 8812au        # 8812au.ko only
./deploy/push_deploy.sh --driver 88x2bu        # 88x2bu.ko only
./deploy/push_deploy.sh --driver 8852bu        # 8852bu.ko only
./deploy/push_deploy.sh --driver all           # all built drivers (8812au, 88x2bu, 8852bu)
./deploy/push_deploy.sh --driver both          # legacy alias: 8812au + 88x2bu
./deploy/push_deploy.sh --with-wpa-supplicant  # also install static wpa_supplicant + wpa_cli
```

- **Disable on next boot (escape hatch):**
  ```bash
  ssh root@169.254.1.0 'touch /var/local/data/usb-wifi/disable'
  ```
- **Optional config overrides** in `/var/local/data/usb-wifi/usb-wifi.conf` (`KEY=VALUE`):
  ```ini
  DRIVER=auto
  IFACE=wlan1
  REGDOM=PL
  CHANNEL_PLAN=0x11
  POWER_MGNT=0
  IPS_MODE=0
  ENUSBSS=0
  # Optional 8812au-only radio limits (leave unset for module defaults):
  # VHT_ENABLE=0   # disable 802.11ac VHT (keep 802.11n)
  # BW_MODE=0      # 0=20 MHz only, 17(0x11)=2.4G 40/5G 40, default 33(0x21)=2.4G 40/5G 80
  WAIT_IFACE_SEC=10
  BRING_UP=0
  ```
- **Uninstall** (on the HU; add `--purge` to also delete `/var/local/data/usb-wifi/`, then reboot to unload the driver):
  ```bash
  sh uninstall.sh
  ```

---

## Build From Source

No proprietary BMW files are included in this repo. You retrieve your own head unit's kernel image, config, `kallsyms`, and `cfg80211.ko` / `compat.ko` into the git-ignored `dump/` directory.

Host dependencies (Debian/Ubuntu):
```bash
sudo apt install build-essential bc bison flex libssl-dev libelf-dev lzop wget curl xz-utils bzip2 python3 git libc6-i386 lib32stdc++6 lib32z1
```
*(32-bit libraries are required for the 2013 Linaro GCC 4.7.3 cross-compiler.)*

```bash
# 1. Read-only dump from your car -> dump/ (git-ignored)
./scripts/fetch_car_dump.sh

# 2. Decompress LZ4 zImage -> vmlinux.bin & reconstruct/verify dump/Module.symvers
./scripts/extract_symvers.sh

# 3. Download Linaro GCC 4.7.3, Linux 3.12.25, TI R8.5 headers, and gnab/rtl8812au -> build/
./scripts/setup_build_env.sh

# 4. Patch, cross-compile, strip, and CRC-verify drivers
./scripts/build_driver.sh    # -> build/8812au.ko (APPLY_PATCH=1 to reset & reapply patch)
./scripts/build_88x2bu.sh    # -> build/88x2bu.ko (auto-clones cilynx/rtl88x2bu)
./scripts/build_8852bu.sh    # -> build/8852bu.ko (auto-clones morrownr/rtl8852bu-20250826)
./scripts/build_usbswitch.sh # -> build/usbswitch/usbswitch (static musl C helper for 0bda:1a2b)

# 5. Optional: static musl ARMv7 wpa_supplicant + wpa_cli
# Defaults to build/arm-linux-musleabihf-cross or PATH (override with MUSL_TC=...)
./scripts/build_wpa_supplicant.sh
```

### Optional STA Test (`tests/test_lylink_wifi.sh`)
`./tests/run_car_tests.sh lylink scan` verifies 5 GHz scanning. `./tests/run_car_tests.sh lylink connect` is an optional STA-mode helper that connects via static `wpa_supplicant` to a 5 GHz WPA2-PSK AP (default static IP `192.168.43.190/24`; override with `STA_IP=...`, `USE_DHCP=1`, `SSID=...`, `PASS=...`, `WAIT_FOR_AP=1`).

Verified in-car on TP-Link Archer T2U Nano V1 (`2357:011e`):
- **AP mode:** 5 GHz ch 36 (`hw_mode=a`, WPA2-PSK CCMP) with `hostapd v2.1-devel`, 4-way handshake completed.
- **STA mode:** 5 GHz ch 36 (`-45 dBm`), `150.0 MBit/s`, `192.168.43.190/24`, ping `192.168.43.1` 4/4 (0% loss, avg `2.873 ms`).

---

## Repository Layout

```text
├── patches/
│   ├── compat312.h                       # Linux 3.12.25 shims (strscpy, ktime_get_raw, radiotap)
│   ├── rtl8812au-ti-r85-linux312.patch   # 8812au: TI R8.5 cfg80211, 3.12, EFUSE chplan, T2U v3 PID
│   ├── rtl88x2bu-ti-r85-linux312.patch   # 88x2bu: TI R8.5 cfg80211, Mercusys MA30N PID
│   └── rtl8852bu-ti-r85-linux312.patch   # 8852bu: TI R8.5 cfg80211 + GCC 4.7 rtw_regdb.h fix
├── tools/
│   └── usbswitch/usbswitch.c             # Static C usbdevfs eject helper (0bda:1a2b only)
├── scripts/
│   ├── fetch_car_dump.sh                 # Read-only SSH dump -> dump/ (git-ignored)
│   ├── extract_symvers.sh                # LZ4 zImage -> vmlinux.bin -> dump/Module.symvers
│   ├── setup_build_env.sh                # Toolchain, 3.12.25, TI R8.5 headers, rtl8812au
│   ├── build_driver.sh                   # Build, strip, and CRC-verify build/8812au.ko
│   ├── build_88x2bu.sh                   # Build, strip, and CRC-verify build/88x2bu.ko
│   ├── build_8852bu.sh                   # Build, strip, and CRC-verify build/8852bu.ko
│   ├── build_usbswitch.sh                # Build static musl ARMv7 usbswitch binary
│   ├── build_wpa_supplicant.sh           # Build static musl ARMv7 wpa_supplicant + wpa_cli
│   └── verify_car_compat.sh              # Verify .ko vermagic, CRCs & wiphy layout
├── deploy/
│   ├── load.sh                           # Idempotent boot loader (never calls rmmod)
│   ├── usb-wifi-8812au.service           # systemd oneshot unit with killswitch
│   ├── install.sh                        # Minimal installer (--driver, --with-wpa-supplicant)
│   ├── uninstall.sh
│   └── push_deploy.sh                    # Tar-over-SSH deploy helper
└── tests/                                # RAM-only /tmp test scripts (never deployed)
    ├── run_car_tests.sh
    ├── test_load_driver.sh
    ├── test_ap.sh
    └── test_lylink_wifi.sh
```

---

## Technical Notes & Gotchas

- **TI R8.5 `cfg80211` ABI mismatch:** EntryNav2 runs Linux `3.12.25-FR21.0`, **but** its `cfg80211.ko` is TI WiLink8 `R8.5` (`wl18xx` `cb51164`, Linux **`3.14.0-rc2`**, `backports` `0d46f43`) with **`09-cfg80211-wext-padding`** inserting `u8 padding[2048]` at the top of `struct wiphy` (`offsetof(rdev, wiphy.dev) = 0xa20`, `sizeof(rdev) = 0xc20`). Compiling against vanilla 3.12 headers panics the kernel; all three drivers compile against `build/r85_inc`.
- **Driver patches:**
  - `rtl8812au` (`gnab/rtl8812au` `4fa0ce3`): `cfg80211_put_bss(wiphy, bss)`, `rtw_sme_state` replacing removed `pwdev->sme_state`, `cfg80211_rx_mgmt(..., 0, gfp)`, `cfg80211_mgmt_tx_params`, Linux `< 4.14` `kernel_read`/`kernel_write` signatures, `rtw_channel_plan=` EFUSE override + logging, `core/efuse/rtw_efuse.c` `u8 tmpidx` wrap-around infinite-loop fix (+ `bSurpriseRemoved`/`bDriverStopped` guards), and Archer T2U v3 (`2357:011f`).
  - `rtl88x2bu` (`cilynx/rtl88x2bu` `v5.8.7.1`): `CONFIG_TI_R85_CFG80211` guards for `cfg80211_ibss_joined`, `cfg80211_mgmt_tx_params`, `IEEE80211_CHAN_NO_IR`, and `wiphy->regulatory_flags`; built with `-DCONFIG_FORCE_SW_CHANNEL_PLAN`; adds Mercusys MA30N (`2c4e:010a`).
  - `rtl8852bu` (`morrownr/rtl8852bu-20250826` `b6a299b4`): compiled against the same TI `R8.5` `build/r85_inc` headers (no separate `cfg80211.ko` replacement needed), using `patches/compat312.h`, `CONFIG_TI_R85_CFG80211` guards in `ioctl_cfg80211.c` / `wifi_regd.c`, `_PLATFORM_FILES=platform/platform_ops.o`, and a GCC 4.7 `BUILD_BUG_ON` workaround in `core/regdb/rtw_regdb.h`. `load.sh` passes only supported parameters (`ifname`, `rtw_channel_plan`, `rtw_ips_mode`).
  - **BMW `3.12.25-FR21.0` struct-layout note:** [`aleksperic/EntryNav2-CarPlay`](https://github.com/aleksperic/EntryNav2-CarPlay/tree/usb-wifi/usb-wifi) identified 3 extra fields in BMW's `3.12.25-FR21.0` headers (`vm_prfile` in `mm_types.h`, `mod_kallsyms` in `module.h`, `tgid` in `ftrace_event.h`) not yet applied to `build/linux-3.12.25` — worth adding if any driver touches those fields.
- **EFUSE channel plan mask (`hw=0xba`):** Archer T2U Nano V1 sets `EEPROM_CHANNEL_PLAN_BY_HW_MASK` (`0x80`), which caused unpatched `gnab/rtl8812au` to ignore `rtw_channel_plan=0x11` and drop all 5 GHz channels during scans. Fixed in `hal/hal_com.c`; `load.sh` passes `rtw_channel_plan=0x11` (ch 1–11, 36–48, 149–165 active scan).
- **Power saving:** `iw dev wlan1 set power_save off` does **not** disable Realtek's internal LPS/IPS/USB-suspend parameters. `load.sh` passes `rtw_power_mgnt=0 rtw_ips_mode=0 rtw_enusbss=0`. For permanent STA links, pair with periodic keepalive traffic so `hostapd` does not age out `wlan1`.
- **Never `rmmod`:** `gnab/rtl8812au` v4.2.3 can hang/watchdog-reboot on `rmmod 8812au` (especially after stopping `wpa_supplicant`). `deploy/load.sh` and `usb-wifi-8812au.service` intentionally never call `rmmod`.
- **USB disconnects, brownouts & replug hangs (`error -71`):** Under sustained 5 GHz TX+RX, nano adapters like the Archer T2U Nano can drop off USB (`usb 1-1: USB disconnect` cycling `devnum 2..127`, `device not accepting address, error -71`) — typically from **loose/shallow USB-A contact** in the recessed armrest port, overheating, or USB 2.0 `500 mA` power sag. Two things to know:
  - **Driver hang fixed (`rtw_efuse.c`):** unpatched `gnab/rtl8812au` v4.2.3 used `u8 tmpidx` with `tmpidx < 1000` in `efuse_OneByteRead()`, wrapping `255 -> 0` forever if a USB glitch left `EFUSE_CTRL+3` unready — locking `khubd` at 100% CPU, blocking `systemd-udevd`/`reboot`, and aborting `ResetManager`. Fixed by switching `tmpidx` to `u32` and exiting on `bSurpriseRemoved`/`bDriverStopped`. (A surprise unplug while associated can still emit a non-fatal `cfg80211_netdev_notifier_call` `WARN_ON(wdev->current_bss)`.)
  - **Mitigations:** check adapter seating (try not forcing it fully flush or test directly / with a powered USB hub), optionally set `VHT_ENABLE=0` and `BW_MODE=0` in `usb-wifi.conf` for STA mode (`hostapd` AP mode already runs 20 MHz non-VHT when configured without `ieee80211ac`/`HT40`; note `iw dev wlan1 set txpower fixed` is `#if 0`'d out in `gnab/rtl8812au` v4.2.3). Also run background Wi-Fi daemons via `systemd` rather than interactive SSH — BMW's `ResetMgr` Yellow-Screen-reboots the HU whenever a per-connection `sshd@*.service` fails on timeout.
- **Udev rules:** BMW's `wlan-regulatory-domain.rules` sets `iw reg set XA` on `wlan0`, and `additional-wlan-interface.rules` runs `iw phy phy0 interface add wlan1 type managed` on `wlan*`. Using `ifname=wlan1` avoids the `XA` rule.
- **Static `musl` `time_t`:** Static `musl` 1.2 (64-bit `time_t`) runs cleanly on Linux `3.12.25` — no dynamic `*_time64` imports, automatic syscall fallback on `ENOSYS`, and neither `wpa_supplicant` nor `libnl-3.10.0` uses `SO_TIMESTAMP`/`SIOCGSTAMP`/`SO_RCVTIMEO`/`SO_SNDTIMEO`.
- **BusyBox `sleep` & read-only `/`:** EntryNav2 ships BusyBox `v1.21.1` (integer `sleep` only) and mounts `/etc/resolv.conf` read-only.

---

## Credits & License / Legal

- **`patches/`:** GNU GPL v2.0 (see [`patches/LICENSE`](patches/LICENSE)), matching the Linux kernel and upstream Realtek drivers.
- **Everything else in this repository (`scripts/`, `deploy/`, `tests/`, `tools/usbswitch/`):** GNU GPL v3.0 or later (see [`LICENSE`](LICENSE)).
- Driver patches apply to GPLv2 upstream trees: [`gnab/rtl8812au`](https://github.com/gnab/rtl8812au), [`cilynx/rtl88x2bu`](https://github.com/cilynx/rtl88x2bu), and [`morrownr/rtl8852bu-20250826`](https://github.com/morrownr/rtl8852bu-20250826) (`b6a299b4`).
- **`patches/compat312.h`** (GPL-2.0) and **`tools/usbswitch/usbswitch.c`** (GPL-3.0-or-later, C port of `usb-wifi/tools/usbswitch/src/main.rs`) are adapted from [`aleksperic/EntryNav2-CarPlay`](https://github.com/aleksperic/EntryNav2-CarPlay/tree/usb-wifi/usb-wifi) (`usb-wifi` branch), who also pioneered TX20U Nano (`35bc:0108`) bring-up and `0bda:1a2b` mode switching on EntryNav2 `3.12.25-FR21.0`. *(Note: unlike that branch, which ships a separate vanilla `3.12.25` `cfg80211.ko`, this repo patches `8852bu.ko` to share EntryNav2's stock TI `R8.5` `cfg80211.ko`.)*
- Verified NBT USB adapter IDs cross-checked against [`valinet/nbt-aacp`](https://github.com/valinet/nbt-aacp) and [`aurimelisprojects/nbt-wireless`](https://github.com/aurimelisprojects/nbt-wireless) (`2357:011e`, `2357:011f`, `2357:0120`, `2357:012d`, `2357:012e`, `2c4e:010a` — all covered by `8812au.ko` and `88x2bu.ko`).
- `wpa_supplicant` / `wpa_cli` (BSD) and `libnl-3` (LGPLv2.1) are fetched from `w1.fi` and `github.com/thom311/libnl`.
- Do **not** commit or redistribute BMW firmware, `zImage`, `kallsyms.txt`, `cfg80211.ko`, `compat.ko`, or `Module.symvers` extracted from a head unit.
