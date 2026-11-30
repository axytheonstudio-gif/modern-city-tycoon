# Isolated Upstream Record — A-Chassis v1.7.2-stable

- **Upstream Repository:** https://github.com/lisphm/A-Chassis
- **Release Tag / Commit:** `v1.7.2-stable` (`121b403475eba1b4b31ad672be0f0f806f9544d7`, 2026-03-19)
- **SPDX License:** `MPL-2.0` (Mozilla Public License 2.0 — verbatim text preserved in `./LICENSE` and `/licenses/MPL-2.0-AChassis.txt`)

## Architectural Isolation & MPL-2.0 Compliance Rules

1. **Strict Isolation (`Mandatory Refinement #8`):**
   - `vendor/a-chassis/` is intentionally **excluded** from `default.project.json` in Phase 0 so zero MPL-2.0 chassis scripts are coupled into AXYTHEON's core gameplay services (`src/`).
   - Isolated integration testing in Roblox Studio uses the dedicated `achassis-sandbox.project.json` project file.
2. **MPL-2.0 File-Level Copyleft Compliance (`Mandatory Refinement #1`):**
   - All original `Scripts/` files, headers, `README.md`, and `LICENSE` are preserved unmodified at `v1.7.2-stable`.
   - Original AXYTHEON systems (Dealership, Garage, Ownership, HUD, and `src/server/Security/VehiclePhysicsGuard.luau`) MUST live in separate AXYTHEON files outside `vendor/a-chassis/` and communicate solely through standard Roblox `Model` / `VehicleSeat` / `Attribute` boundaries.
   - If any MPL-2.0-covered file under `vendor/a-chassis/` is ever modified directly, its MPL-2.0 license notice must remain intact and any required modification disclosures/source availability obligations under MPL-2.0 Section 3.2 must be recorded in this file and `/THIRD_PARTY_NOTICES.md`.
