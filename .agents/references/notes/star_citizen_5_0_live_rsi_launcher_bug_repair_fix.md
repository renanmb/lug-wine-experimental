# Bug Repair Note: Star Citizen 5.0.0-LIVE — RSI Launcher Update Hang & Blue Box Fix (`nsiproxy.sys` `RTM_NEWADDR` Storm)

> **Date:** 2026-12-19  
> **Target Game / Launcher:** Star Citizen Alpha `5.0.0-LIVE` (`5.0.0-live.13468618`) & RSI Launcher `2.19.3` (Electron `45.1.0` / Chrome `156.0.8078.49`)  
> **Host Environment:** Ubuntu 22.04.5 LTS (`GLIBC 2.35`), Kernel `7.3.8-zabbly+`, X11 (`DISPLAY=:1`), NVIDIA RTX PRO 6000 Blackwell (`595.112.7`)  
> **Fixed Runner:** `lug-wine-tkg-staging-experimental-git-12.0rc3-2` (`wine-12.0rc3.r0.g7f2b0278 ( TkG Staging )`)

---

## 1. Symptoms Observed

1. **RSI Launcher `2.19.2` stuck on "Downloading update" (before reaching the main window):**
   - Upon launch, `2.19.2` detected the `2.19.3` update (`2026-12-17`), cleared `AppData/Local/rsilauncher-updater/pending/`, logged:
     ```text
     Download block maps (old: "https://install.robertsspaceindustries.com/rel/2/RSI%20Launcher-Setup-2.19.2.exe.blockmap", new: https://install.robertsspaceindustries.com/rel/2/RSI%20Launcher-Setup-2.19.3.exe.blockmap)
     ```
   - Hung indefinitely with zero bytes written to `pending/`, even though RSI's CDN returned `HTTP 200` for both `.blockmap` files and `RSI Launcher-Setup-2.19.3.exe`.

2. **RSI Launcher `2.19.3` rendered as an empty dark-blue box with no buttons/login UI:**
   - After manually updating the launcher to `2.19.3` and deploying `lug-wine-tkg-staging-experimental-git-12.0rc3-1`, the splash window (`app/loader/index.html`, `680x453`) completed its update check normally, then opened the main window (`app/launcher/index.html`, `900x620`) as a solid dark-blue rectangle with no UI controls.
   - Re-testing on the previously working `11.22-2` runner, disabling DXVK/GPU (`--disable-gpu` + per-app `d3d11`/`dxgi` builtin), and disabling audio (`SC_VIRTUAL_CABLE=0`, `mmdevapi=""`) all produced the **exact same empty blue box** on the host — yet running the **exact same `sc-launch.sh`, prefix, and `12.0rc3-1` binary inside the Ubuntu 22.04 Docker container under `Xvfb`** rendered the full **Sign in to the RSI Launcher** page cleanly every single time.

---

## 2. Root Cause Analysis

Comparing verbose host logs (`sc-launch.log`, `rsilauncher/logs/log.log`, `rsilauncher/sentry/scope_v3.json`) against the working container run isolated the exact causal chain:

1. **Where the launcher froze (Sentry breadcrumbs + `app.asar`):**
   - Splash window (`id: 1`, `app:///app/loader/index.html`): `renderer.dom-ready` fired in ~200 ms.
   - Main window (`id: 2`, `app:///app/launcher/index.html`): preload (`Sentry` + `punycode`) ran, then **`renderer.dom-ready` never fired** and `[Store] Initialization of the transient store started` never executed. After a fallback delay, Electron forced `window.show` showing only the static CSS blue background, while the second `Checking for update` request also stalled indefinitely.

2. **The smoking gun in `sc-launch.log` (Host vs. Container):**
   - **Container (worked):** `WSALookupServiceBegin failed with: 8` (`net/base/network_change_notifier_win.cc:224`) fired **4 times total** (startup only).
   - **Host (failed):** `WSALookupServiceBegin failed with: 8` fired **172 times in ~15 seconds** — strictly every **1.000 second** nonstop (`01:22:13.635`, `14.635`, `15.637`, `16.648`, `17.639`...).

3. **Linux host `ip monitor addr link` proof:**
   ```text
   4: wlp12s0    inet 192.168.1.176/24 ... valid_lft 71410sec preferred_lft 71410sec
   2: enp10s0    inet 192.168.1.169/24 ... valid_lft 53384sec preferred_lft 53384sec
   4: wlp12s0    inet 192.168.1.176/24 ... valid_lft 71408sec preferred_lft 71408sec
   2: enp10s0    inet 192.168.1.169/24 ... valid_lft 53382sec preferred_lft 53382sec
   4: wlp12s0    inet 192.168.1.176/24 ... valid_lft 71406sec preferred_lft 71406sec
   ```
   - Both Wi-Fi (`wlp12s0`) and Ethernet (`enp10s0`) on `192.168.1.0/24` were emitting `RTM_NEWADDR` netlink messages every 2 seconds (staggered = **1 Hz**) purely to decrement DHCP lease lifetimes (`valid_lft`/`preferred_lft`), with zero actual IP changes.
   - Inside Wine's `dlls/nsiproxy.sys/nsi.c` (`poll_events()`), **every** `RTM_NEWADDR` unconditionally queued an `NSI_IP_UNICAST_TABLE` change notification (`NotifyAddrChange`).
   - Chromium's `NetworkChangeNotifierWin` responded to every fake 1 Hz `NotifyAddrChange` by firing `OnIPAddressChanged()` / `OnNetworkChanged()`, resetting Chromium's Network Service connections every second — aborting `electron-updater` blockmap downloads, stalling `Checking for update`, and preventing `app://` launcher JS bundles from completing load.

---

## 3. Fixes Implemented

### A. Permanent Wine Fix: Deduplicate `RTM_NEWADDR` in `nsiproxy.sys`
- Authored [`custom-patches/wine/nsiproxy-dedup-addr-notify.patch`](../../../custom-patches/wine/nsiproxy-dedup-addr-notify.patch) targeting `dlls/nsiproxy.sys/nsi.c`:
  - Calls `seed_known_addrs()` via `getifaddrs()` + `if_nametoindex()` when binding the `NETLINK_ROUTE` socket, pre-populating an active `(ifindex, family, addr_len, addr)` table.
  - On `RTM_NEWADDR`, parses `IFA_LOCAL` / `IFA_ADDRESS` via `IFA_RTA`/`RTA_OK`: if the `(ifindex, family, addr)` entry is already present (a pure `valid_lft`/`preferred_lft` refresh), skips `add_notification()`.
  - On `RTM_DELADDR`, removes the entry and fires `add_notification()`, so genuine IP additions and removals continue notifying Windows applications normally.

### B. Upstream Wine `12.0-rc3` Sync & GLIBC 2.35 Runner Build (`12.0rc3-2`)
- Synced submodules:
  - `patches` -> `0654818` (rebased `wineopenxr`/EAC patches for Wine 12.0-rc, `win32u-findwinevkcreateinfo`, `printkey_wld`, `winewayland-focus-desktop`).
  - `wine-tkg-git` -> `d4866e76`.
- Updated [`build-lug-wine.sh`](../../../build-lug-wine.sh) to drop `d3dkmt-sync-getfd` (upstreamed in Wine 11.23+) and `reg_hide_wine` (removed upstream), add the 3 new upstream patches, keep X11 default in `staging-default`, and automatically inject both custom patches:
  - [`custom-patches/wine/winevulkan-zero-conversion-context.patch`](../../../custom-patches/wine/winevulkan-zero-conversion-context.patch) (still required in Wine `12.0-rc3`).
  - [`custom-patches/wine/nsiproxy-dedup-addr-notify.patch`](../../../custom-patches/wine/nsiproxy-dedup-addr-notify.patch).
- Built and deployed `output/lug-wine-tkg-staging-experimental-git-12.0rc3-2.tar.gz` (SHA256: `d50eb84818611f7101896d4d55c2f069b7674a2f0114d25517fa28f16e1a9e6c`).

### C. Manual RSI Launcher `2.19.3` Update & Launcher-Only UI Stability Settings
- Downloaded `RSI Launcher-Setup-2.19.3.exe` from `https://install.robertsspaceindustries.com/rel/2/latest.yml`, verified its SHA-512 checksum, cleared stale `AppData/Roaming/rsilauncher` and `AppData/Local/rsilauncher-updater`, and ran the silent `/S` installer as UID `1000` (`tarfy`) under isolated `Xvfb` (NSIS requires an X11 display even in `/S` mode).
- Configured launcher-only per-app DLL overrides in `/home/tarfy/Games/star-citizen/user.reg` (does **not** affect `StarCitizen.exe`):
  ```ini
  [Software\Wine\AppDefaults\RSI Launcher.exe\DllOverrides]
  "d3d11"="builtin"
  "dxgi"="builtin"
  ```
- Configured `SC_LAUNCHER_ARGS="${SC_LAUNCHER_ARGS:---disable-gpu --enable-logging}"` in `/home/tarfy/Games/star-citizen/sc-launch.sh` (avoids Wine `12.0-rc2`/`12.0-rc3` `winex11.drv` layered/cross-process DXVK swapchain quirks in commits `f0b885c3`/`0213e8f6` for the Electron launcher UI while leaving `StarCitizen.exe` on native Vulkan `r.GraphicsRenderer = 1` + `NVIDIA RTX PRO 6000`).

---

## 4. Verification Results

- **GLIBC 2.35 Audit (`audit_glibc.sh`):** 48/48 ELF binaries checked, **0** exceeding GLIBC 2.35; `nsiproxy.so` confirmed linked against `getifaddrs@GLIBC_2.3` and `if_nametoindex@GLIBC_2.2.5`.
- **Prefix Smoke Test (`verify_prefix.sh`):** Passed WoW64 (`system32`/`syswow64`), EAC dummy DLLs, VKD3D-Proton `v3.0.1`, `winex11.so` XComposite, `winepulse.so` PulseAudio (`libpulse.so.0`), and 32/64-bit `cmd.exe`.
- **Live Host Validation (`/home/tarfy/Games/star-citizen/sc-launch.log`):**
  - `WSALookupServiceBegin` count dropped from **172+ in 15 s** to **4 total** across minutes of runtime.
  - RSI Launcher `2.19.3` rendered cleanly, authenticated, and ran delta-patching for **`Star Citizen 5.0.0-live.13468618`** (`[PatcherPhase] Starting delta update (SC LIVE 5.0.0-live.13468618)` -> `installer@update-files-inside-p4k-start`) without interruption.

---

## 5. Future Quick-Triage Checklist

If RSI Launcher ever hangs on **"Downloading update"**, stalls on **"Checking for update"**, or opens as an **empty blue box** after a future kernel/Wine/launcher update:

1. **Check for a `NotifyAddrChange` / `WSALookupServiceBegin` storm:**
   ```bash
   grep -c "WSALookupServiceBegin" ~/Games/star-citizen/sc-launch.log
   timeout 5 ip monitor addr link
   ```
   - Normal count is `2–6` at startup. If it is firing every second (`> 20`), verify `nsiproxy-dedup-addr-notify.patch` is still applied to the active Wine runner (and consider turning off redundant Wi-Fi `wlp12s0` when Ethernet `enp10s0` is connected to the same subnet).
2. **Check `sentry/scope_v3.json` breadcrumbs** in `~/Games/star-citizen/drive_c/users/tarfy/AppData/Roaming/rsilauncher/sentry/scope_v3.json`:
   - If `id: 2` (`app/launcher/index.html`) shows `window.show` *without* `renderer.dom-ready`, the renderer stalled before DOM/React mounted (typically network-service resets or broken preload/GPU init).
3. **Manual RSI Launcher update bypass (if auto-update ever breaks):**
   ```bash
   rm -rf ~/Games/star-citizen/drive_c/users/tarfy/AppData/Local/rsilauncher-updater
   /home/tarfy/Documents/GitHub/renanmb/lug-helper/lug-helper.sh -l
   ```
