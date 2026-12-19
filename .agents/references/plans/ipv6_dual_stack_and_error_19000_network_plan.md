# Host IPv6 Dual-Stack & Star Citizen Error 19000 Network Plan

**Date:** 2026-12-19  
**Target Environment:** Ubuntu 22.04.5 LTS (`7.3.8-zabbly+`), Wine `12.0rc3-2`, Star Citizen Alpha `5.0.0-LIVE`, Squad (Steam / Proton / EAC)  
**Status:** Proposed — Ready to Execute on Host

---

## 1. Problem Statement & Root Cause

### Symptom
- **Star Citizen Alpha `5.0.0-LIVE`** (`5.0.205.33738`) launches cleanly on Vulkan with EAC initialized, and legacy TCP `CHubClient` connects in ~50 ms (`<CHubClient> connected - status[0]`).
- However, **every gRPC TLS channel** (`ConfigService`, `AnalyticsService`, `PresenceService`, `PushService`, `TraceService`, `LoginService`) to `pub-sc-alpha-500-13459838.test1.cloudimperiumgames.com:443` fails to establish and re-opens in a loop.
- `<InitiateLogin>` fails after ~4.5 seconds with:
  ```text
  [Error] <CLoginSession> [InitiateLogin] {failed} The initiate login failed [Team_GameServices][Login]
  CIG account login failed : code [6]
  [Notice] <Error Popup Closed> errorCode=19000 [Team_UI][Disconnection]
  [Error] <SystemQuit> CSystem::Quit invoked with - cause=30024, reason=Back-end services are unresponsive
  ```

### Confirmed Root Cause
1. The host Linux kernel is booted with **`ipv6.disable=1`** (previously added to resolve IPv6 connectivity/routing issues in **Squad**):
   ```text
   BOOT_IMAGE=/boot/vmlinuz-7.3.8-zabbly+ ... ro quiet splash ipv6.disable=1 vt.handoff=7
   ```
2. `ipv6.disable=1` completely prevents loading the kernel `ipv6` protocol module. Every `socket(AF_INET6, ...)` syscall immediately returns `EAFNOSUPPORT` (translated by Wine to `WSAEAFNOSUPPORT` / `10047`).
3. Star Citizen's **`grpc-c++/1.49.2`** Windows TCP client (`src/core/lib/iomgr/tcp_client_windows.cc`) **unconditionally** creates an `AF_INET6` dual-stack socket (`WSASocket(AF_INET6, SOCK_STREAM, IPPROTO_TCP, ...)`), maps IPv4 targets (`34.86.248.48:443`) to IPv4-mapped IPv6 addresses (`::ffff:34.86.248.48`), sets `IPV6_V6ONLY=0`, and calls `ConnectEx` — with **no fallback to `AF_INET`**:
   ```cpp
   if (grpc_sockaddr_to_v4mapped(addr, &addr6_v4mapped)) {
     addr = &addr6_v4mapped;
   }
   sock = WSASocket(AF_INET6, SOCK_STREAM, IPPROTO_TCP, NULL, 0,
                    grpc_get_default_wsa_socket_flags());
   if (sock == INVALID_SOCKET) {
     error = GRPC_WSA_ERROR(WSAGetLastError(), "WSASocket");
     goto failure;
   }
   ```
4. **Key insight:** Star Citizen does **not** require IPv6 internet connectivity — it only needs the kernel's `AF_INET6` dual-stack socket API to exist so `::ffff:a.b.c.d` connections can be routed over **IPv4**.
   - Last working session (`2026-12-06`, `4.10.3`): `Game.log` reported `IPv6 Supported: 1` (`[::1]/128` and link-local `fe80::` only, no global IPv6) and `<InitiateLogin>` succeeded in `396 ms`.
   - Broken session (`2026-12-19`, `5.0.0-LIVE`): `Game.log` reported `IPv6 Supported: 0` (not even `::1`), and direct MinGW testing under Wine `12.0rc3-2` confirmed `WSASocket(AF_INET6) = INVALID_SOCKET err=10047`.

---

## 2. Options Analysis

| Option | Approach | Fixes Star Citizen (Error 19000)? | Keeps IPv6 Blocked for Squad? | Keeps IPv6 Enabled Elsewhere? | Reboot Required? | Complexity / Maintenance |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **Option 1 (Recommended)** | Remove `ipv6.disable=1` + disable IPv6 on NICs via `/etc/sysctl.d/99-disable-ipv6.conf` (`lo` kept enabled) | **Yes** | **Yes** | No (IPv4-only on NICs) | Once (to drop GRUB flag) | **Very Low** (live-toggleable) |
| **Option 2** | Replace `ipv6.disable=1` with `ipv6.disable_ipv6=1` in `/etc/default/grub` | **Yes** | **Yes** | No (IPv4-only on all interfaces incl. `lo`) | Once | **Very Low** |
| **Option 3** | Remove `ipv6.disable=1` + per-game `systemd-run` slice + `nftables` `cgroupv2` reject rule for Squad | **Yes** | **Yes** | **Yes** | Once | Medium (requires persistent `nftables` + Steam launch option) |
| **Option 4** | Remove `ipv6.disable=1` + disable IPv6 per connection in NetworkManager (`nmcli`) | **Yes** | **Yes** | Optional (per NIC) | Once | Low (must apply to each NIC/Wi-Fi profile) |
| **Option 5 (Not Recommended)** | Patch Wine `ws2_32`/`ntdll` to emulate `AF_INET6` over `AF_INET` when `EAFNOSUPPORT` | Partial / Risky | Yes | No | No | **High** (fragile custom Wine fork maintenance) |

---

## 3. Recommended Suggestion

### Primary Recommendation: **Option 1 (`sysctl` NIC-level IPv6 disable)**
- **Why:** It solves both games simultaneously with minimal system changes, zero firewall rules, and zero Wine hacks:
  - Removing `ipv6.disable=1` restores the kernel `AF_INET6` dual-stack socket stack required by Star Citizen's gRPC client (`::ffff:34.86.248.48` -> routed over IPv4).
  - Setting `net.ipv6.conf.all.disable_ipv6 = 1` and `net.ipv6.conf.default.disable_ipv6 = 1` (with `net.ipv6.conf.lo.disable_ipv6 = 0` applied immediately after) guarantees that **no physical or virtual network card (`enp10s0`, `wlp12s0`, Docker bridges, VPN tunnels)** receives an IPv6 address or sends IPv6 packets — preserving the exact IPv4-only environment **Squad** needs.
  - Keeping `lo` (`::1`) enabled avoids breaking local dual-stack IPC services while still preventing any external IPv6 traffic.
  - Unlike GRUB-only flags, `sysctl` can be toggled live for future troubleshooting without rebooting.
- **When to choose Option 3 instead:** Only if you actively want public IPv6 internet working on browsers/other host apps and want IPv6 blocked **exclusively** for Squad.

---

## 4. Implementation Code (Copy-Paste Safe)

All commands below are written without indented heredocs so they can be copied cleanly from any terminal or TUI.

### Option 1 (Recommended): GRUB Cleanup + `sysctl` Interface Disable

```bash
# 1. Remove ipv6.disable=1 from GRUB and verify
sudo sed -i 's/\bipv6\.disable=1\b//g' /etc/default/grub
grep GRUB_CMDLINE_LINUX /etc/default/grub
sudo update-grub

# 2. Disable IPv6 on all network interfaces (keep loopback ::1 & AF_INET6 dual-stack API)
printf 'net.ipv6.conf.all.disable_ipv6 = 1\nnet.ipv6.conf.default.disable_ipv6 = 1\nnet.ipv6.conf.lo.disable_ipv6 = 0\n' | sudo tee /etc/sysctl.d/99-disable-ipv6.conf

# 3. Reboot once so the kernel loads the ipv6 module without ipv6.disable=1
sudo reboot
```

**Live toggle later (no reboot needed):**

```bash
# Re-enable IPv6 temporarily on NICs
sudo sysctl -w net.ipv6.conf.all.disable_ipv6=0 net.ipv6.conf.default.disable_ipv6=0

# Disable IPv6 again on NICs (re-apply file)
sudo sysctl --system
```

---

### Option 2: GRUB Boot Parameter Only (`ipv6.disable_ipv6=1`)

Replaces `ipv6.disable=1` (module disabled) with `ipv6.disable_ipv6=1` (module loaded, all interfaces IPv6-disabled at boot):

```bash
sudo sed -i 's/\bipv6\.disable=1\b/ipv6.disable_ipv6=1/g' /etc/default/grub
grep GRUB_CMDLINE_LINUX /etc/default/grub
sudo update-grub
sudo reboot
```

---

### Option 3: Keep Host IPv6 Enabled, Block IPv6 Only for Squad (`systemd-run` + `nftables`)

Works cleanly with Steam `pressure-vessel` and Easy Anti-Cheat because filtering happens at the kernel cgroupv2 layer (no `LD_PRELOAD` or sandbox conflict).

**Step 1 — Re-enable IPv6 in GRUB and reboot:**

```bash
sudo sed -i 's/\bipv6\.disable=1\b//g' /etc/default/grub
sudo update-grub
sudo reboot
```

**Step 2 — Ensure `nftables` is installed and enabled:**

```bash
sudo apt-get update && sudo apt-get install -y nftables
sudo systemctl enable --now nftables
```

**Step 3 — Create persistent `nftables` config that rejects IPv6 strictly for `squad.slice`:**

Using `reject with icmpx type admin-prohibited` causes Squad to fall back to IPv4 **immediately** instead of hanging on a silent packet drop timeout.

```bash
sudo mkdir -p /etc/nftables.d
printf 'table ip6 squad_block {\n    chain output {\n        type filter hook output priority 0; policy accept;\n        socket cgroupv2 level 5 "user.slice/user-1000.slice/user@1000.service/app.slice/squad.slice" reject with icmpx type admin-prohibited\n    }\n}\n' | sudo tee /etc/nftables.d/squad-block-ipv6.conf
```

*(Note: verify your exact user slice cgroup path first by running `systemd-run --user --scope --slice=squad.slice -- cat /proc/self/cgroup` and ensure `level N` equals the number of path components in the matched slice!)*

Include `/etc/nftables.d/*.conf` from `/etc/nftables.conf` and reload:

```bash
grep -q 'include "/etc/nftables.d/\*.conf"' /etc/nftables.conf || printf '\ninclude "/etc/nftables.d/*.conf"\n' | sudo tee -a /etc/nftables.conf
sudo nft -f /etc/nftables.conf
sudo nft list table ip6 squad_block
```

**Step 4 — Configure Steam Launch Options for Squad:**

In Steam → **Squad** → **Properties** → **General** → **Launch Options**:

```text
systemd-run --user --scope --slice=squad.slice -- %command%
```

**Step 5 — Verify Squad slice blocks IPv6 while normal shell allows it:**

```bash
# Should fail immediately with Permission denied / Network unreachable
systemd-run --user --scope --slice=squad.slice -- curl -6 -m 3 https://ifconfig.co

# Normal IPv4 inside squad.slice should succeed
systemd-run --user --scope --slice=squad.slice -- curl -4 -m 3 https://ifconfig.co
```

---

### Option 4: NetworkManager Per-Connection IPv6 Disable (`nmcli`)

After removing `ipv6.disable=1` from GRUB and rebooting, disable IPv6 per NetworkManager connection profile (replace `<CONNECTION_NAME>` with the output of `nmcli -t -f NAME,DEVICE con show --active`):

```bash
nmcli -t -f NAME,DEVICE con show --active
sudo nmcli con modify "<CONNECTION_NAME>" ipv6.method disabled
sudo nmcli con up "<CONNECTION_NAME>"
```

*(Note: if both Ethernet `enp10s0` and Wi-Fi `wlp12s0` are active on the same `192.168.1.0/24` subnet, apply to both — or disconnect the redundant Wi-Fi profile while wired to avoid asymmetric routing and extra netlink churn.)*

---

### Option 5 (Rejected): Wine `ws2_32`/`ntdll` `AF_INET6` Emulation

Not recommended. Emulating `WSASocket(AF_INET6)` on top of `AF_INET` when the host kernel disables `AF_INET6` would require translating `sockaddr_in6` <-> `sockaddr_in` across `bind`, `connect`, `ConnectEx`, `getsockname`, `getpeername`, `getsockopt`/`setsockopt(IPV6_V6ONLY)`, and `WSASendTo`/`WSARecvFrom`, introducing fragile divergence from upstream Wine when Option 1 fixes the host cleanly at the source.

---

## 5. Verification & Rollback Checklist

### Post-Reboot Verification (Option 1)

```bash
# 1. Confirm ipv6.disable=1 is removed from kernel cmdline
cat /proc/cmdline

# 2. Confirm external NICs (enp10s0 / wlp12s0) have NO IPv6 addresses, while lo has ::1
ip -6 addr show

# 3. Confirm sysctl values took effect
sysctl net.ipv6.conf.all.disable_ipv6 net.ipv6.conf.default.disable_ipv6 net.ipv6.conf.lo.disable_ipv6

# 4. Confirm dual-stack AF_INET6 -> IPv4-mapped socket works in Python on the host
python3 -c 'import socket; s=socket.socket(socket.AF_INET6, socket.SOCK_STREAM); s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0); s.settimeout(5); s.connect(("::ffff:34.86.248.48", 443)); print("DUAL-STACK CONNECT OK"); s.close()'
```

### Game Verification
1. **Star Citizen:** Launch via `/home/tarfy/Games/star-citizen/sc-launch.sh` and confirm in `LIVE/Game.log`:
   - `IPv6 Supported: 1` (loopback `::1/128` present, dual-stack active)
   - `<InitiateLogin>` succeeds and reaches `kAccountLoginSuccess` (no `code [6]` / `errorCode=19000`).
2. **Squad:** Launch via Steam and verify server browser and match connection work with zero IPv6 traffic leaving `enp10s0` / `wlp12s0`.

### Rollback (If Needed)

```bash
sudo rm -f /etc/sysctl.d/99-disable-ipv6.conf
sudo sysctl --system
```
