# Reference Notes Index

This directory contains technical notes, operational guides, and deployment workflows for LUG Wine and LUG Helper integration.

---

## Available Notes

1. [**`lug_helper_runner_deployment_and_execution.md`**](./lug_helper_runner_deployment_and_execution.md):
   - Instructions for deploying custom-compiled LUG Wine runners into `lug-helper/runners/`, `~/Games/star-citizen/runners/`, and Lutris.
   - Exact extraction and directory setup commands.
   - Guide on executing and testing the runner through LUG Helper (`lug-helper.sh`), `sc-launch.sh`, and Lutris.

2. [**`star_citizen_graphics_vulkan_and_launch_troubleshooting.md`**](./star_citizen_graphics_vulkan_and_launch_troubleshooting.md):
   - Troubleshooting for `sc-launch.sh` launch failures and DXVK device filtering.
   - Explanation and resolution of Star Citizen native Vulkan vs DirectX 11 (DXVK) crashes (`Vulkan API version < 1.2`).
   - Resolution for settings reset crash loops (`GraphicsSettings.json` vs `attributes.xml`).
   - Configuration steps for custom resolutions (e.g., 2560×1440 Windowed mode).
   - Mouse capture behavior and optional confinement configuration in Wine.
   - Screenshot-based visual glitch debugging workflow and target folder (`/home/tarfy/Games/star-citizen/screenshots/`).

3. [**`repository_structure_and_submodules.md`**](./repository_structure_and_submodules.md):
   - Overview of the repository architecture, build presets, and fork purpose (Ubuntu 22.04 / GLIBC 2.35 support).
   - Detailed breakdown of `patches/`, `vkd3d-proton/`, and `wine-tkg-git/`.
   - Explanation of how Git submodules (`patches`, `wine-tkg-git`) and Git-ignored clones (`vkd3d-proton`) are tracked, synced, and handled in GitHub.

4. [**`virtual_cable_audio_isolation_and_sc_launch_integration.md`**](./virtual_cable_audio_isolation_and_sc_launch_integration.md):
   - Cross-repository handoff from `Virtual-Cables-Linux` for isolating `lug-wine-experimental` / Star Citizen audio onto `Virtual_Speaker` (`PULSE_SINK=virtspk`) via `winepulse.drv`.
   - Exact host terminal (`Option A`), `sc-launch.sh` (`Option B` / `SC_VIRTUAL_CABLE`), and Lutris (`Option C`) configurations plus mandatory VOIP and post-reboot audio invariants.
   - Live session troubleshooting log (`pactl move-sink-input` live isolation), `winepulse.so` `PA_STREAM_DONT_MOVE` analysis, and roadmap for improving dynamic PulseAudio sink management later.

5. [**`star_citizen_5_0_live_rsi_launcher_bug_repair_fix.md`**](./star_citizen_5_0_live_rsi_launcher_bug_repair_fix.md):
   - Bug repair reference for Star Citizen `5.0.0-LIVE` and RSI Launcher `2.19.3` (stuck "Downloading update" / empty blue launcher window).
   - Forensic diagnosis of the 1 Hz Linux `RTM_NEWADDR` lease-lifetime refresh storm triggering Wine `nsiproxy.sys` `NotifyAddrChange` resets in Chromium's `NetworkChangeNotifierWin`.
   - Permanent Wine patch (`custom-patches/wine/nsiproxy-dedup-addr-notify.patch`), `12.0rc3-2` GLIBC 2.35 build/verification summary, launcher-only `d3d11`/`dxgi` + `--disable-gpu` setup, and quick future triage checklist.
