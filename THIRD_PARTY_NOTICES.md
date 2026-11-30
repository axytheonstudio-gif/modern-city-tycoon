# Third-Party Notices & Dependency Register

**Project:** Modern City Tycoon  
**Studio:** AXYTHEON  
**Last Verified:** 2026-11-29

This file records every approved external runtime library, vendored module, isolated framework, and development build tool used in **Modern City Tycoon**, together with verbatim copyright notices, SPDX license identifiers, pinned versions/commits, and required modification disclosures.

> **Governance Rule:** No dependency, Studio plugin, or third-party script may be added to `wally.toml`, `rokit.toml`, `src/`, or `vendor/` without architectural approval and registration in this document alongside its verbatim license in `/licenses/`. In particular, `Fusion` must **not** be installed alongside `Vide` without demonstrating a specific approved requirement.

---

## 1. Wally Shared Runtime Dependencies (`wally.toml`)

Installed into `ReplicatedStorage.Packages` via `wally install`. Full verbatim license texts are archived in `/licenses/`.

| Package | Wally Specifier | Upstream Repository & Verified Commit | Author / Copyright | SPDX License | Modifications |
|---|---|---|---|---|---|
| **Trove** | `sleitnick/trove@1.8.0` | https://github.com/Sleitnick/RbxUtil (`5437776752daaeb2f6e43b23c03be2ee5af71a56`) | Copyright (c) 2020 Stephen Leitnick | `MIT` ([`/licenses/MIT-RbxUtil.txt`](licenses/MIT-RbxUtil.txt)) | None |
| **Signal** | `sleitnick/signal@2.0.3` | https://github.com/Sleitnick/RbxUtil (`5437776752daaeb2f6e43b23c03be2ee5af71a56`) | Copyright (c) 2020 Stephen Leitnick | `MIT` ([`/licenses/MIT-RbxUtil.txt`](licenses/MIT-RbxUtil.txt)) | None |
| **TableUtil** | `sleitnick/table-util@1.2.1` | https://github.com/Sleitnick/RbxUtil (`5437776752daaeb2f6e43b23c03be2ee5af71a56`) | Copyright (c) 2020 Stephen Leitnick | `MIT` ([`/licenses/MIT-RbxUtil.txt`](licenses/MIT-RbxUtil.txt)) | None |
| **t** | `osyrisrblx/t@3.1.1` | https://github.com/osyrisrblx/t (`1dbfccc182d5870cca5266dd6f3d81618f69fc29`) | Copyright (c) 2019 Osyris | `MIT` ([`/licenses/MIT-t.txt`](licenses/MIT-t.txt)) | None |
| **Vide** *(Provisional UI)* | `centau/vide@0.4.1` | https://github.com/centau/vide (`5ed4c01940e6bd578fb83253cfbeda0a6c05177c`) | Copyright (c) 2023 centau | `MIT` ([`/licenses/MIT-Vide.txt`](licenses/MIT-Vide.txt)) | None |

---

## 2. Vendored & Isolated In-Repository Foundations

Committed directly in source control with co-located `LICENSE` and `UPSTREAM.md` provenance records so license texts and modification disclosures are never lost during package installation or Rojo builds.

| Component | Repository Path | Upstream Source & Pinned Ref | Author / Copyright | SPDX License | Modification & Isolation Disclosure |
|---|---|---|---|---|---|
| **ProfileStore** | `src/server/Vendor/ProfileStore/` | https://github.com/MadStudioRoblox/ProfileStore (`v1.0.3` / `45c9847cbcf1fc260369c50eb335aba7c35aecdd`) | Copyright 2024 loleris (Mad Studio) | `Apache-2.0` ([`/licenses/Apache-2.0-ProfileStore.txt`](licenses/Apache-2.0-ProfileStore.txt)) | `ProfileStore.luau` renamed to `init.luau` for Rojo module mounting; **zero source-code changes** (Apache-2.0 §4(b)). Mounted strictly on the server (`ServerScriptService`). |
| **Paddock Grid Foundation** | `src/shared/Vendor/Paddock/` | https://github.com/Provokke/paddock (`9eb431e5f535409120c89047e75698617837b206`) | Copyright (c) 2026 Provokke | `MIT` ([`/licenses/MIT-Paddock.txt`](licenses/MIT-Paddock.txt)) | `Grid.luau` and `Layout.luau` preserved **unmodified** in Phase 0. Future AXYTHEON blueprint/tier extensions will wrap these modules cleanly. |
| **A-Chassis (`v1.7.2-stable`)** | `vendor/a-chassis/` | https://github.com/lisphm/A-Chassis (`v1.7.2-stable` / `121b403475eba1b4b31ad672be0f0f806f9544d7`) | A-Chassis Contributors (`lisphm` et al.) | `MPL-2.0` ([`/licenses/MPL-2.0-AChassis.txt`](licenses/MPL-2.0-AChassis.txt)) | **Zero source-code changes.** Strictly isolated outside `src/` and excluded from `default.project.json` pending isolated integration testing via `achassis-sandbox.project.json`. All AXYTHEON gameplay and `VehiclePhysicsGuard` code lives in separate proprietary files outside `vendor/a-chassis/`. |

---

## 3. Development & CI CLI Toolchain (`rokit.toml`)

Standalone developer and CI executables invoked at build/lint/test time only; none of these tools are embedded inside the shipped Roblox experience, and MPL-2.0 CLI tool execution imposes no copyleft obligations on AXYTHEON source code.

| Tool | Pinned Version (`rokit.toml`) | Upstream Repository | SPDX License | Purpose |
|---|---|---|---|---|
| **Rokit** | `v1.2.0` (bootstrapper) | https://github.com/rojo-rbx/rokit | `MIT` | Deterministic toolchain version manager |
| **Rojo** | `rojo-rbx/rojo@7.7.1` | https://github.com/rojo-rbx/rojo | `MPL-2.0` | Filesystem ↔ Roblox Studio project sync & `.rbxlx` builder |
| **Wally** | `UpliftGames/wally@0.3.2` | https://github.com/UpliftGames/wally | `MPL-2.0` | Luau package manager |
| **Selene** | `Kampfkarren/selene@0.32.0` | https://github.com/Kampfkarren/selene | `MPL-2.0` | Static Luau linter |
| **StyLua** | `JohnnyMorganz/StyLua@2.6.0` | https://github.com/JohnnyMorganz/StyLua | `MPL-2.0` | Opinionated Luau code formatter |
| **Lune** | `lune-org/lune@0.11.1` | https://github.com/lune-org/lune | `MPL-2.0` | Headless Luau runtime for automated CI specs |

---

## 4. Optional Local Verification Tooling (not a project dependency)

`tools/local_lune_host.mjs` is an **optional developer convenience** used to execute the existing `tests/run.luau` suite on a local Luau VM when the pinned Lune binary cannot be downloaded. It is not referenced by `wally.toml`, `rokit.toml`, CI, or any addressed module source; `verify_foundation.py` fails the build if that ever changes. CI continues to run the pinned Lune toolchain above.

| Tool | Version | Upstream Repository | SPDX License | Purpose |
|---|---|---|---|---|
| **@luau-rs/luau** | `0.739.0` (community-installed, optional) | https://github.com/luau-rs/luau | `MIT` | WebAssembly Luau runtime used only by the optional local host script |

The script executes the **unmodified** production sources and the **unmodified** spec suite; it applies one narrow, in-memory source transform for a parser limitation in that distribution (a type assertion on a table-field initializer is wrapped in parentheses, which is semantically identical) and never writes to `src/` or `tests/`.
