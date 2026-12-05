# AXYTHEON — Modern City Tycoon
## Milestone 1: Foundation & Integration Audit + Minimal Non-Breaking Hardening

- **Studio:** AXYTHEON · **Owner:** Aditya Nayak
- **Date:** 2026-12-05
- **Branch:** `arena/fb80efd7-modern-city-tycoon` (branched from `main` @ `093cac7ce291b5cf3506f2234fb63c926bb60ecd`)
- **Local integration base:** `--no-ff` merge commit `16a154e` ("Merge verified Phase 2 + Phase 2.1 (PR #2 head 609dc83) into main baseline"); tree byte-identical to verified `refs/pull/2/merge` (`3eea70e1a7963e9b4c97d3754b88d60ec27ab64b`).
- **Protocol / Schema:** `0.4.0-phase2.1` (unchanged — all wire changes are additive optional fields) / Profile schema `v2`.

---

## 1. Repository, Branch, PR & CI State

| Item | Verified state |
|---|---|
| GitHub `main` | `093cac7` — Phase 0 + Phase 1 + Phase 3 planning/proposal docs (PR #4). **Does not yet contain Phase 2/2.1 code.** |
| PR #1 | MERGED (Phase 1 Downtown Hub & plots) |
| PR #3 | MERGED into PR #2's branch |
| PR #4 | MERGED into `main` (Phase 3 planning & architecture proposal docs) |
| **PR #2** (`609dc83`) | **OPEN, mergeable (`CLEAN`), CI SUCCESS** — contains Phase 2 building placement + Phase 2.1 management/undo/redo (+6,994/−22 across 40 files). PR body explicitly says *"Keep this PR open and unmerged"*; zero reviews recorded. **Left open & unmerged awaiting owner authorization.** |
| Issues | 0 open / 0 closed |
| CI (`ci.yml`) | Runs on push to `main` & `arena/**`, and PRs to `main`: `verify_foundation.py` → Rokit/Wally install → StyLua `--check` → Selene → Lune specs → Rojo builds (`default` + `achassis-sandbox`) + `verify_rbxlx.py` → `luau-lsp 1.70.1` (SHA-256 pinned) with Rojo sourcemap. |

---

## 2. Completed vs Incomplete Systems

### Completed & regression-tested headlessly
1. **Phase 0 Foundation (22 modules on `main`):** typed service/controller registries, validated & rate-limited network gateway, `DataService` (ProfileStore session locking, GDPR `AddUserId`, migration + validation, kick-safe failure handling), `ProfileSchema` v2 + `ProfileMigrations`, `VehiclePhysicsGuard`, isolated A-Chassis sandbox, license/dependency governance.
2. **Phase 1 Plots & Hub:** `CityWorldBuilder` hub + 8 plots, plot assignment/release persisted via `plotPreferences`, `PUBLIC`/`FRIENDS_ONLY`/`PRIVATE` access modes with cached async friendship resolution and synchronous cache-only `Heartbeat` boundary enforcement, visit travel, Vide `PlotHud`.
3. **Phase 2 / 2.1 Building System (+11 modules from PR #2):** 4 original blueprints, `PlacementPlan`/`MovePlan` validated against vendored Paddock grid math, `BuildingTransactions` staged model lifecycle (prepare → attach inside non-yielding `DataService.mutate`, rollback on failure, bounded restore retry, quarantine on failed destroy), 16-deep `BuildHistory` undo/redo with model-eviction cleanup, `BuildingController` + `BuildingHud` + shared `BuildingInfo` (mouse/keyboard & touch, ≥48px targets).

### Inert / Incomplete (by design until authorized)
- **Economy (Milestone 2):** `wallet.cash = 0` and `lifetimeCashEarned = 0` never change; all blueprint `cost = nil`; `economyEnabled = false` hard-gates any priced/economy path with `economy_unavailable`. No demolition refund, prices, starting cash, transaction history, or economy HUD yet.
- **Passive income (Milestone 3):** no `IncomeScheduler`, category multipliers, or income display.
- **Progression (Milestone 4):** `level = 1`, `xp = 0`; `urban_workshop.startsUnlocked = false` has no unlock path yet; milestones unimplemented.
- **Expanded city building (Milestone 5):** only 4 blueprints, `maxTier = 1`; no roads/upgrades/expansion.
- **Vehicles (Milestone 6):** `garage.ownedVehicles` inert; physics guard active; A-Chassis isolated in sandbox only, not integrated pending security review.
- **Multiplayer depth (Milestone 7):** single shared 8-plot server (`MAX_PLOTS = 8`) with visit permissions; no multi-server city instances/friend-invite flows beyond `FRIENDS_ONLY`.
- **Premium UI/UX & World polish (Milestones 8–9):** provisional Vide HUDs and procedural low-poly world only; no audio/lighting/landmark pass.

---

## 3. Integration Defects Found on the Merged Tree & Fixed Here

All fixes below were written **fail-first** (specs failed on unmodified merged code for the exact diagnosed reason) and keep economy disabled.

| # | Defect | Root cause | Minimal non-breaking fix |
|---|---|---|---|
| **F1** | **Silent 9th-player / persistence-failure arrival drop** | `PlotService:onPlayerAdded` discarded `claimPlot(player, nil)` errors; no notification, no queue retry when a plot freed, and `BuildingService:OnPlayerAdded` ignored `no_owned_plot` so late-assigned players never restored their saved city. | Added bounded FIFO waiting queue (`waitingQueue`), additive `arrivalState`/`waitingPosition`/`waitingCount` on `PlotDirectoryPayload`, `plot_waiting` toast + `PlotHud` waiting card (Hub & visiting remain usable; permission controls hidden/guarded), bounded persistence retry (`3s` delay, max 5 attempts, epoch-guarded against shutdown), FIFO `drainWaitingQueue` on release, and `PlotAssigned(player, plotId, deferred=true)` → `BuildingService` restores saved city automatically. |
| **F2** | **Quarantined plot could be reassigned; external `ProfileReleasing` handoff race** | `BuildingTransactions` quarantined a plot internally on failed model destroy, but `PlotService.claimPlot` did not know and could hand that plot to a new player. Also `PlotService`'s `ProfileReleasing` listener was connected before `BuildingService`'s, so plot release could clear ownership before outgoing models were stopped. | Added `onPlotQuarantined` → `PlotService.quarantinePlot`, `canAssignPlot` guard checked in explicit claims, preferred-plot restore, fallback scan, and queue drain (`plot_quarantined` on explicit request); `beforePlotRelease` stops outgoing building session while `owns()` still verifies, before clearing slot ownership and draining the queue. |
| **F3** | **Raw server error/script-path leak across RPC & toasts** | `DataService.mutate` returned `mutation_error:<file:line: msg>` and `schema_violation:<detail>`, wrapped into `persistence_failed:<raw>` returned to clients and printed in `PlotController` error toasts. | Full `pcall`/schema detail is logged server-side via `warn` + counted in `TelemetryService`; outward codes are stable `mutation_failed` / `schema_violation`. `persistence_failed:` prefix preserved for existing contracts. |
| **F4** | **Client profile snapshots dropped after load** | `ProfileSnapshot` fired only on `ProfileLoaded`/`ClientReady`; post-mutate changes were never pushed, and `init.client.luau`'s `ProfileSnapshot` listener was an empty no-op. | Added `DataService.ProfileUpdated` fired only after validated commit (detached deep copy); `init.server.luau` pushes `ProfileSnapshot` on update; new `ClientProfileStore` validates via `ProfileSchema.validateClientSnapshot`, deep-copies on ingest/read, and exposes Vide reactive sources (`loaded`, `cash`, `level`, `xp`, `getSnapshot`). |
| **F5** | **Zero readiness observability & stale docs** | No counters for degraded arrivals, quarantines, mutation failures, or schema rejections; `README.md` claimed Phase 0 only and `init.server.luau` header claimed Phase 1. | Added dependency-free server-only `TelemetryService` (whitelisted saturating counters, high-water merge with `ServerNet.getTelemetry()`, anomaly summary logged on player leave when non-zero; no new remotes, no HTTP, no PII). Updated `README.md`, bootstrap header, and this report. |

---

## 4. Architecture & Security Review

- **Server authority preserved:** no new C2S endpoints (still 14 total); clients never send prices, balances, plot IDs for claiming, or ownership flags. Queue order and plot selection are entirely server-derived.
- **Atomicity & non-reentrancy:** `DataService.mutate` deep-copies, mutates, validates, and swaps `session.data` / `rawProfile.Data` without yielding. `ProfileUpdated` uses RbxUtil `Signal` (handlers resume in separate threads), so subscriber callbacks cannot interleave mid-mutation.
- **Bounded resources:** waiting queue holds at most one entry per loaded unassigned userId; persistence retries are capped at 5 per arrival; telemetry keys are a frozen whitelist (unknown keys ignored) with `MAX_SAFE_INTEGER` saturation; `ClientProfileStore` rejects malformed/non-finite snapshots without clobbering last-known-good state.
- **Privacy:** telemetry stores aggregate counts only — no UserIds/usernames retained in counters (server log lines include UserId only inside standard server-side warnings, never sent to clients).
- **Failure safety:** failed building cleanup quarantines the plot for the remainder of the server lifetime; neither auto-claim, saved preferred-plot restore, nor queued handoff can select it. Saved profile layouts are never mutated during restore.
- **Known residual risks requiring Studio / live validation:**
  1. `DataStoreState == "NoAccess"` Studio fallback uses `ProfileStore.Mock` (intended for offline Studio); live DataStore throttling/outage behavior under 8+ concurrent joins has **not** been tested on Roblox servers.
  2. `MAX_PLOTS = 8` is hardcoded in world config and `PlotTypes`; Milestone 7 capacity expansion requires owner direction (D7).
  3. `luau-lsp` / Rojo / Selene / genuine Lune binaries cannot be downloaded in the restricted sandbox (GitHub release asset hosts unreachable); they were executed by GitHub Actions on push to `arena/**` — all green on run [`47531126102`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47531126102).

---

## 5. Verification Matrix (Automated vs Not Yet Performed)

| Gate | Environment | Result |
|---|---|---|
| Fail-first defect reproduction | Local Lune host (`@luau-rs/luau` runtime + DataModel harness) on merged baseline | **101 passed / 8 failed** — all 8 failures matched diagnosed defects F1–F5 (plus 1 endpoint-count guard passing at baseline) |
| Full headless specs after fixes | Local Lune host | **112 passed / 0 failed** (100 baseline + 12 new across `data_sync_sanitization`, `degraded_arrival`, `telemetry_service`) |
| Strict header / A-Chassis isolation / licenses / Rojo JSON rules | `python3 tools/verify_foundation.py` | **PASS** (35 authored `--!strict` modules) |
| Bytecode compilation | Official Luau `0.659` `luau-compile` on all authored `src/` modules | **PASS** |
| Formatting | Official StyLua `2.6.0` (`--check` across CI path list) | **PASS** |
| Selene lint, Rojo `7.7.1` `.rbxlx` builds (Main + A-Chassis sandbox) + `verify_rbxlx.py`, genuine Lune `0.11.1` (112/112), `luau-lsp 1.70.1` with Rojo sourcemap | GitHub Actions CI run [`47531126102`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47531126102) on `arena/fb80efd7-modern-city-tycoon` (`a368f17`) | **PASS — all 12 steps success, 0 type errors, 0 lint warnings** |
| Roblox Studio playtest, real PC/Mobile/Tablet UI & touch, multi-client live server, live DataStore | Roblox Studio / physical devices / production DataStore | **NOT PERFORMED** — explicitly required before production readiness sign-off |

---

## 6. Reference Game Findings

Searched the entire repository tree, full git history/commit messages, PR descriptions, `docs/`, connected Gmail (`axytheon.studio@gmail.com`), and Google Drive. **No owner-selected reference tycoon game is named anywhere.** Per instructions, no substitute reference title has been invented or silently chosen. Benchmarking against the owner-selected reference game is **blocked until Aditya Nayak names it**.

---

## 7. Recommended Implementation Sequence (Post-M1)

1. **Merge authorization (owner):** review & merge PR #2 into `main` (verified locally + CI green), then rebase/merge this M1 hardening branch via PR with Friday (GPT-6) architectural review.
2. **Milestone 2 — Economy core & UI (blocked on D1–D10 rulings):**
   - Phase 3B only after owner rulings on D1–D10 (`PHASE_3_ARCHITECTURE_PROPOSAL.md`): draft-scoped `EconomyService` debit/credit inside `DataService.mutate`, pure shared `EconomyRules`/`EconomyIntent`, mirrored `cashDelta` on `BuildHistory` undo/redo (no refund minting), demolition refund policy, bounded transaction ledger, and economy HUD fed by `ClientProfileStore`.
3. **Milestone 3 — Passive income:** single server `IncomeScheduler`, per-building rate × category multiplier capped by `MAX_CITY_INCOME`, online-only accrual settled atomically on tick and on session end, persistence-safe without double-claim.
4. **Milestone 4 — Progression:** XP/levels/milestones, `urban_workshop` and future blueprint unlocks validated server-side in `BuildingTransactions`.
5. **Milestone 5 — City building expansion:** additional original residential/commercial/industrial/roads/decor blueprints, tiers/upgrades, richer placement feedback.
6. **Milestone 6 — Vehicles:** dealership/garage/spawn/despawn + mobile controls on top of `VehiclePhysicsGuard`; A-Chassis integrated only after dedicated security review.
7. **Milestone 7 — Multiplayer expansion:** visiting polish, capacity decision, data isolation soak tests.
8. **Milestone 8 — Premium UI/UX:** cohesive city-management visual system across all HUDs, responsive breakpoints verified on real phone/tablet viewports.
9. **Milestone 9 — World & audio polish:** district landmarks, lighting/atmosphere, sound within part/draw-call budgets.
10. **Milestone 10 — Production readiness:** real Studio multi-client, physical PC/mobile/tablet, live DataStore fault-injection, exploit/dupe red-team, performance profiling, explicit owner release authorization.

---

## 8. Owner Decisions Required Before Milestone 2 Implementation

1. **Reference game name** for tycoon UX/loop benchmarking (original assets/code/UI only).
2. **D1–D10 economy rulings** from `PHASE_3_ARCHITECTURE_PROPOSAL.md` (transaction design, undo/redo cash semantics, refund ratio, online vs offline income, income formula/cap, integer cash + starting/max cash, 8-plot capacity, vehicle deferral, no Phase 3 Robux monetisation, protocol bump).
3. **PR #2 merge authorization** into GitHub `main` (currently held open per its description).
