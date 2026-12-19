# Agent Plans Directory

This directory stores engineering plans, technical proposals, and architectural roadmaps for the development and maintenance of LUG Wine runners.

---

## Active Plans

- [**GLIBC 2.35 Compatibility Plan**](./glibc_235_compatibility_plan.md):
  A focused roadmap detailing the skills, MCP servers, and technical phases needed to build and verify a Wine-TKG runner that supports GLIBC 2.35 on the host Ubuntu 22.04 system.

- [**Wine-TKG Skills and MCP Servers Plan**](./wine_tkg_skills_and_mcp_plan.md):
  A comprehensive roadmap outlining the required Agent Skills (patch validator, config auditor, binary inspector, prefix verifier) and MCP servers (Clangd, GDB, GitHub, Docker) necessary for general development and quality assurance of custom Wine-TKG runners.

- [**Host IPv6 Dual-Stack & Star Citizen Error 19000 Network Plan**](./ipv6_dual_stack_and_error_19000_network_plan.md):
  Root-cause analysis of Star Citizen Alpha `5.0.0-LIVE` Error `19000` (`code [6]`) caused by host `ipv6.disable=1`, with 5 resolution options comparing global `sysctl` NIC-level IPv6 disable, GRUB `ipv6.disable_ipv6=1`, per-game `nftables`/`cgroupv2` blocking for Squad, NetworkManager profiles, and verification scripts.
