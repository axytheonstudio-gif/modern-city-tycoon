# AXYTHEON — Modern City Tycoon

> **Build Your City. Build Your Empire.**  
> Official development repository for AXYTHEON's cross-platform (PC, Mobile & Tablet) Roblox experience.

---

## Current Status: Milestone 1 + Phase 3A (D1/D2) Complete — Economy Disabled Pending D3–D10

**Protocol:** `0.4.0-phase2.1` · **Schema:** v2 (additive 3A fields) · **Mode:** `--!strict` Luau (38 authored modules) · **Headless specs:** 125/125 passing  
**Approved & implemented:** D1 (draft-scoped single-commit economy library) + D2 Option A (mirrored `cashDelta` undo/redo) — proven in isolated fixtures.  
**Still disabled / inert in production:** live costs, passive income, progression unlocks, Robux monetisation, and vehicles — awaiting Friday review + one-shot owner approval of `D3–D10` in [`docs/PHASE_3_BALANCE_SHEET_DRAFT.md`](docs/PHASE_3_BALANCE_SHEET_DRAFT.md).

### Integrated & Verified (Headless CI)
- **Phase 0 — Foundation & security:** typed `ServiceRegistry` / `ControllerRegistry`, validated + token-bucket rate-limited `ServerNet`/`ClientNet` (14 endpoints, no S2C RemoteFunctions), session-locked `DataService` (vendored ProfileStore v1.0.3, atomic deep-copy `mutate` + schema validation rollback), versioned `ProfileSchema` v2 + `ProfileMigrations`, `VehiclePhysicsGuard`, isolated A-Chassis sandbox, pinned Rokit/Wally dependency & license governance.
- **Phase 1 — Downtown Hub & 8-plot system:** procedural `CityWorldBuilder` (hub + 8 plots), server-authoritative plot claims/release, `PUBLIC` / `FRIENDS_ONLY` / `PRIVATE` access modes with cached async friendship checks and non-yielding `Heartbeat` 3D boundary ejection, visit travel, Vide `PlotHud` + directory drawer.
- **Phase 2 / 2.1 — Building transactions:** 4 original blueprints (`courtyard_home`, `corner_studio`, `urban_workshop` [locked], `planter`), deterministic grid placement/rotation (`PlacementPlan`, `MovePlan`, Paddock parity), staged renderer attach/detach with rollback & plot quarantine on cleanup failure, bounded restore retries, place/remove/move + 16-deep server-authoritative undo/redo (`BuildHistory`), Vide `BuildingHud` + info panels (PC & touch controls, ≥48px touch targets).
- **Milestone 1 integration hardening (this branch):**
  - `DataService.mutate` logs full diagnostics server-side and returns sanitized domain codes (`mutation_failed`, `schema_violation`) — server script paths/messages never cross RPC replies or client toasts.
  - `DataService.ProfileUpdated` pushes post-commit `ProfileSnapshot` updates to clients; `ClientProfileStore` validates and caches isolated reactive Vide state for HUDs.
  - 9th+ player degraded arrival: explicit `WAITING_FOR_PLOT` state, queue position/count, non-blocking toast + `PlotHud` waiting card (Hub/visiting remain usable), FIFO handoff on plot release, and automatic saved-city restoration via `BuildingService` on deferred assignment.
  - Quarantined plots are excluded from explicit claims, preferred-plot restore, fallback claims, and queue handoff; outgoing building models are cleaned via `beforePlotRelease` while ownership still verifies (including external `ProfileReleasing`).
  - `TelemetryService`: bounded server-only aggregate counters (whitelisted keys, saturating integers, high-water merge with `ServerNet` telemetry; zero new remotes, zero HTTP, zero PII).
- **Phase 3A — Transaction-safety scaffolding (D1 + D2 Option A, owner-approved 2026-12-05):**
  - Pure `EconomyRules` (server price resolution, floor refunds with IEEE-754 guard, mirrored deltas, policy validation) & `EconomyIntent` (rejects every client-supplied value field).
  - `EconomyService`: non-yielding draft-only `debit` / `credit` / `creditEarned` / `applyDelta`; refunds never inflate `lifetimeCashEarned`; overflow-safe `maxCash` checks; bounded 100-entry FIFO `wallet.ledger`.
  - Single-`mutate` economic `place` / `remove` / `undo` / `redo` with early pre-staging affordability checks, attach-failure rollback of debit + ledger + layout, exact conservation across undo/redo loops, and retry-safe shared-wallet contention handling.
  - Additive v2 fields (`wallet.ledger`, server-only `economy.fractionalCarry`, `progression.xpTotal`) backfilled on load with matching server & client-snapshot validators; post-commit coalesced `DataService.requestSave` outside `mutate`.
  - Production passes no economy policy: missing/invalid policy or unpriced blueprint fails closed with `economy_unavailable`.

See [`docs/MILESTONE_1_AUDIT_REPORT.md`](docs/MILESTONE_1_AUDIT_REPORT.md) for the M1 audit and [`docs/PHASE_3A_COMPLETION_REPORT.md`](docs/PHASE_3A_COMPLETION_REPORT.md) for D1/D2 invariants, test proofs, and CI evidence. Studio/device/live-DataStore tests remain pending before economy activation.

### Key Documentation
- [`docs/PHASE_3A_COMPLETION_REPORT.md`](docs/PHASE_3A_COMPLETION_REPORT.md) — Phase 3A D1+D2 transaction scaffolding, invariants & CI verification
- [`docs/PHASE_3_BALANCE_SHEET_DRAFT.md`](docs/PHASE_3_BALANCE_SHEET_DRAFT.md) — Friday review packet (PR #2 + Draft PR #5), starter balance sheet & D3–D10 ballot
- [`docs/MILESTONE_1_AUDIT_REPORT.md`](docs/MILESTONE_1_AUDIT_REPORT.md) — Milestone 1 foundation/integration audit, defect fixes & production readiness gates
- [`docs/PHASE_3_PLANNING_REPORT.md`](docs/PHASE_3_PLANNING_REPORT.md) / [`docs/PHASE_3_ARCHITECTURE_PROPOSAL.md`](docs/PHASE_3_ARCHITECTURE_PROPOSAL.md) — Economy/income/progression architecture & D1–D10 owner decision gate
- [`docs/PHASE_2_COMPLETION_REPORT.md`](docs/PHASE_2_COMPLETION_REPORT.md) / [`docs/PHASE_2_1_COMPLETION_REPORT.md`](docs/PHASE_2_1_COMPLETION_REPORT.md) — Building placement & management reports
- [`docs/PHASE_1_COMPLETION_REPORT.md`](docs/PHASE_1_COMPLETION_REPORT.md) / [`docs/PHASE_0_COMPLETION_REPORT.md`](docs/PHASE_0_COMPLETION_REPORT.md) — Plot system & foundation reports
- [`docs/RESEARCH_REPORT.md`](docs/RESEARCH_REPORT.md) — Open-source & architecture evaluation
- [`docs/SETUP.md`](docs/SETUP.md) — Developer Workstation, Rojo + Roblox Studio & CI Guide
- [`docs/VEHICLE_SECURITY.md`](docs/VEHICLE_SECURITY.md) — Vehicle Network Ownership, Server Physics Anti-Exploit & A-Chassis Isolation Spec
- [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) — Dependency & License Register + Modification Disclosures

---

## Repository Layout

```text
modern-city-tycoon/
├── .github/workflows/ci.yml          # CI gate (Governance, StyLua, Selene, Lune, Rojo builds, luau-lsp)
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
│   │   ├── init.server.luau          # Server bootstrap, RPC bindings & replication hooks
│   │   ├── Core/ServiceRegistry.luau # Deterministic typed service lifecycle
│   │   ├── Net/ServerNet.luau        # Validated, rate-limited RemoteEvent/RemoteFunction gateway
│   │   ├── Security/VehiclePhysicsGuard.luau # Network ownership & kinematic physics guard
│   │   ├── Services/
│   │   │   ├── DataService.luau      # Session-locked ProfileStore + atomic sanitized mutate
│   │   │   ├── PlotService.luau      # 8-plot claims, permissions, boundary guard & arrival queue
│   │   │   ├── BuildingService.luau  # Building lifecycle adapter (incl. deferred handoff restore)
│   │   │   ├── BuildingTransactions.luau # Single-mutate place/remove/move/undo/redo + D1/D2 cashDelta
│   │   │   ├── EconomyService.luau     # Draft-scoped sole wallet writer + 100-entry ledger (no remotes)
│   │   │   └── TelemetryService.luau   # Bounded server-only readiness counters
│   │   ├── World/{CityWorldBuilder,BuildingRenderer}.luau
│   │   └── Vendor/ProfileStore/      # Vendored MadStudioRoblox/ProfileStore v1.0.3 (Apache-2.0)
│   ├── client/
│   │   ├── init.client.luau          # Client bootstrap, ClientProfileStore sync & handshake
│   │   ├── Core/{ControllerRegistry,ClientProfileStore}.luau
│   │   ├── Controllers/{PlotController,BuildingController}.luau
│   │   ├── Net/ClientNet.luau
│   │   └── UI/{Theme,PlotHud,BuildingHud}.luau
│   └── shared/
│       ├── Core/Types.luau
│       ├── Buildings/                # BlueprintCatalog, PlacementPlan, MovePlan, BuildHistory, Models
│       ├── Data/{ProfileSchema,ProfileMigrations}.luau # Versioned schema v2 + client snapshot check
│       ├── Economy/{EconomyRules,EconomyIntent}.luau # Pure price/refund/delta math & intent validation
│       ├── Plots/PlotTypes.luau      # Plot records, access modes & arrival-state types
│       ├── World/CityWorldConfig.luau
│       ├── Net/{Contract,RateLimiter,Validators}.luau
│       ├── Security/PhysicsValidationRules.luau
│       └── Vendor/Paddock/{Grid,Layout}.luau # Vendored Paddock grid foundation (MIT)
├── tests/                            # Headless Lune/Luau specs (125 specs across 22 spec files)
└── tools/verify_foundation.py        # Policy gate for strict Luau, licenses & dependency lock
```
