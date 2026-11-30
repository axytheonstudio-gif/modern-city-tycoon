# AXYTHEON — Modern City Tycoon

> **Build Your City. Build Your Empire.**  
> Official development repository for AXYTHEON's cross-platform (PC, Mobile & Tablet) Roblox experience.

---

## Current Status: Phase 0 Foundation Complete (Awaiting Phase 1 Authorization)

This repository contains the Phase 0 engineering, security, persistence, and CI foundation for **Modern City Tycoon**, built in `--!strict` Luau with Rojo, Wally, Rokit, Selene, StyLua, and Lune.

### Key Documentation
- [`docs/RESEARCH_REPORT.md`](docs/RESEARCH_REPORT.md) — GitHub Research, Open-Source Audit & Technical Architecture Evaluation
- [`docs/PHASE_0_COMPLETION_REPORT.md`](docs/PHASE_0_COMPLETION_REPORT.md) — Phase 0 Implementation, Verification & Test Report
- [`docs/SETUP.md`](docs/SETUP.md) — Developer Workstation, Rojo + Roblox Studio & CI Guide
- [`docs/VEHICLE_SECURITY.md`](docs/VEHICLE_SECURITY.md) — Vehicle Network Ownership, Server Physics Anti-Exploit & A-Chassis Isolation Spec
- [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) — Dependency & License Register + Modification Disclosures

---

## Repository Layout

```text
modern-city-tycoon/
├── .github/workflows/ci.yml          # Automated CI gate (Governance, StyLua, Selene, Lune, Rojo)
├── default.project.json              # Main Rojo DataModel project
├── achassis-sandbox.project.json     # Isolated Rojo sandbox for A-Chassis v1.7.2 testing
├── rokit.toml                        # Pinned CLI toolchain (Rojo, Wally, Selene, StyLua, Lune)
├── wally.toml                        # Approved shared MIT packages (Trove, Signal, TableUtil, t, Vide)
├── selene.toml / stylua.toml / .luaurc
├── THIRD_PARTY_NOTICES.md            # Dependency & license register
├── licenses/                         # Verbatim upstream license texts
├── vendor/a-chassis/                 # Isolated A-Chassis v1.7.2-stable (MPL-2.0)
├── src/
│   ├── server/
│   │   ├── init.server.luau          # Server bootstrap
│   │   ├── Core/ServiceRegistry.luau # Deterministic typed service lifecycle
│   │   ├── Net/ServerNet.luau        # Validated, rate-limited RemoteEvent/RemoteFunction gateway
│   │   ├── Security/VehiclePhysicsGuard.luau # Network ownership & kinematic physics guard
│   │   ├── Services/DataService.luau # Session-locked ProfileStore service
│   │   └── Vendor/ProfileStore/      # Vendored MadStudioRoblox/ProfileStore v1.0.3 (Apache-2.0)
│   ├── client/
│   │   ├── init.client.luau          # Client bootstrap & server handshake
│   │   ├── Core/ControllerRegistry.luau
│   │   ├── Net/ClientNet.luau
│   │   └── UI/Theme.luau             # Provisional Vide UI tokens (>=48px mobile touch targets)
│   └── shared/
│       ├── Core/Types.luau
│       ├── Data/ProfileSchema.luau   # Versioned schema, deep-clone factory & t validator
│       ├── Data/ProfileMigrations.luau # Safe step-by-step schema migration pipeline
│       ├── Net/{Contract,RateLimiter,Validators}.luau
│       ├── Security/PhysicsValidationRules.luau
│       └── Vendor/Paddock/{Grid,Layout}.luau # Vendored Paddock grid foundation (MIT)
├── tests/                            # Headless Lune/Luau unit specs (12 specs across 5 suites)
└── tools/verify_foundation.py        # Policy gate for strict Luau, licenses & dependency lock
```
