# AXYTHEON — Modern City Tycoon

> **Build Your City. Build Your Empire.**  
> Official development repository for AXYTHEON's cross-platform (PC, Mobile & Tablet) Roblox experience.

---

## Current Status: Milestone 1 + Phase 3A + Phase 3B Complete (Economy Implemented Gated OFF)

**Protocol:** `0.4.0-phase2.1` (D10 `0.5.0-phase3` deferred to activation) · **Schema:** v2 (additive 3A/3B fields, self-healing reconcile) · **Mode:** `--!strict` Luau (42 authored modules) · **Headless specs:** 152/152 passing (23 spec files)  
**Approved & implemented:** D1 + D2 Option A (Phase 3A) and D3–D10 + Q1–Q3 provisionally approved 2026-12-05 after Friday review (Phase 3B), with all five Friday corrections landed and regression-tested.  
**Still disabled in production:** `EconomyBalance.PRODUCTION_ACTIVATED = false`, `economyEnabled = false`, catalog `cost = nil`. Live costs, passive income, starter grants, HUD economy pill, Robux monetisation and vehicles stay OFF until **real Roblox Studio playtests + live DataStore acceptance** and explicit owner authorization. **Nothing merged to `main`, PR #5 stays Draft, nothing published.**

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
- **Phase 3B — Economy, accrual & progression (D3–D10 + Q1–Q3, gated OFF):**
  - `EconomyBalance`: central validated tuning constants + activation switch (`PRODUCTION_ACTIVATED = false`); `EconomyRules` per-building × category rates clamped at `$1,500/min` with full piece validation, and overflow-checked integer-twelfths `accrueTicks`.
  - `IncomeScheduler` (single 5 s Heartbeat loop, priority 60 so teardown precedes `DataService`): missed-tick catch-up (Q3), commit-gated tick consumption with 1 s retry cooldown + per-player fault isolation (P1), whole-tick boundary-rate placement/removal semantics (P2), `0..11` `fractionalCarry` retained across `$0/min` idle, full-vault pause/resume without wrap, empty-plot skip, Q1 `requestSave` ≤ once/60 s strictly post-commit (~$1,550 nominal crash exposure at cap + latency/failures — no strict durability claim).
  - `ProgressionRules` + `ProgressionService`: +1 XP per $10 earned (`economy.xpDollarCarry` `0..9`), `xpRequired(L) = 100*L`, grant-once milestones, multi-level-crossing unlocks (`urban_workshop` at Level 3 + 100 XP), zero XP on build/remove/move/undo/redo/refunds/top-up.
  - Q2 one-time starter top-up to `max(cash, $1,000)` (`starter_grant` marker); legacy v2 carry self-heal in `ProfileSchema.reconcile`; `EconomyService.debit`/`applyDelta` enforce `maxCash` even on already over-cap balances and `$0` deltas.
  - Client `BuildingHud` economy pill + cost/income labels + refund-aware friendly errors, driven purely by server snapshots/results (still 14 C2S endpoints, zero new remotes).

See [`docs/MILESTONE_1_AUDIT_REPORT.md`](docs/MILESTONE_1_AUDIT_REPORT.md), [`docs/PHASE_3A_COMPLETION_REPORT.md`](docs/PHASE_3A_COMPLETION_REPORT.md), and [`docs/PHASE_3B_COMPLETION_REPORT.md`](docs/PHASE_3B_COMPLETION_REPORT.md) for invariants, test proofs, CI evidence, and the pre-activation Studio + live DataStore checklist.

### Key Documentation
- [`docs/PHASE_3B_COMPLETION_REPORT.md`](docs/PHASE_3B_COMPLETION_REPORT.md) — Phase 3B economy/accrual/progression (gated OFF), Friday fixes & pre-activation checklist
- [`docs/PHASE_3A_COMPLETION_REPORT.md`](docs/PHASE_3A_COMPLETION_REPORT.md) — Phase 3A D1+D2 transaction scaffolding, invariants & CI verification
- [`docs/PHASE_3_BALANCE_SHEET_DRAFT.md`](docs/PHASE_3_BALANCE_SHEET_DRAFT.md) — Friday review packet, approved balance sheet (corrected), area-based packing bounds & D3–D10 / Q1–Q3 record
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
│   │   │   ├── EconomyService.luau     # Draft-scoped sole wallet writer + ledger + Q2 starter grant
│   │   │   ├── ProgressionService.luau # Draft-only XP, milestones & multi-level unlocks (no remotes)
│   │   │   ├── IncomeScheduler.luau    # Shared 5 s accrual loop, Q3 catch-up & Q1 60 s save coalescing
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
│       ├── Economy/                  # EconomyBalance (gate + tuning), EconomyRules, EconomyIntent, ProgressionRules
│       ├── Plots/PlotTypes.luau      # Plot records, access modes & arrival-state types
│       ├── World/CityWorldConfig.luau
│       ├── Net/{Contract,RateLimiter,Validators}.luau
│       ├── Security/PhysicsValidationRules.luau
│       └── Vendor/Paddock/{Grid,Layout}.luau # Vendored Paddock grid foundation (MIT)
├── tests/                            # Headless Lune/Luau specs (152 specs across 23 spec files)
└── tools/verify_foundation.py        # Policy gate for strict Luau, licenses & dependency lock
```
