# Phase 3B Completion Report — Economy, Accrual & Progression (Implemented Gated OFF)

**Date:** 2026-12-05  
**Branch:** `arena/fb80efd7-modern-city-tycoon` @ `a37a6b8`  
**PR:** Draft PR #5 (stacked on PR #2 — **do not merge, do not un-draft, do not publish** without explicit owner authorization)  
**CI:** Push run [`47600818197`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47600818197) — **ALL 14 STEPS SUCCESS** (147/147 Lune specs, 42 strict modules, Selene 0 warnings, StyLua clean, Rojo Main + A-Chassis `.rbxlx`, `luau-lsp 1.70.1` 0 errors)  
**Production activation:** **OFF** (`EconomyBalance.PRODUCTION_ACTIVATED = false`, catalog `cost = nil`, `economyEnabled = false`, protocol `0.4.0-phase2.1`)

---

## 1. Approval & Activation Boundary

On 2026-12-05 Friday completed engineering review of PR #2 (`609dc83`) and Draft PR #5, and the owner **provisionally approved D3–D10 and Q1–Q3** in `docs/PHASE_3_BALANCE_SHEET_DRAFT.md` §6 subject to two conditions:

1. All **five Friday review corrections** (§2 below) must land with regression coverage before advancing.
2. **Disabled production economy stays disabled until real Roblox Studio playtests AND live DataStore acceptance pass.** D10's protocol bump (`0.4.0-phase2.1` → `0.5.0-phase3`) happens **only** at actual activation, not while gated off.

PR #2 has **not** been accepted standalone: the integrated branch carries PR #5's `beforePlotRelease` cleanup and quarantined-plot assignment guards on top of PR #2.

---

## 2. Disposition of Friday's Five Required Changes

| # | Friday finding / requirement | Resolution | Regression proof (`tests/specs/economy_phase3b.spec.luau`) |
| --- | --- | --- | --- |
| 1 | `EconomyService.debit` must enforce `maxCash` **including already over-cap balances**; also check `applyDelta` negative-delta path | `debit` validates cap (`invalid_limit`) and rejects any post-debit balance `> cap` (`cash_limit_exceeded`), even for `$0`; recovery spend-down to `<= cap` is allowed. `credit`/`creditEarned` reject over-cap existing balances. `applyDelta` negative deltas route to `debit`; `applyDelta(0, ...)` now routes through `credit` instead of returning early, so zero deltas also reject invalid caps and over-cap wallets. `BuildingTransactions` rejects over-cap placement pre-staging as well as inside `mutate`. | `debit` bad caps / `$0` / partial spend / spend-down recovery; `applyDelta(0)` bad cap + over-cap; `applyDelta(-100)` over-cap reject + `applyDelta(-250)` recovery; early pre-staging rejection |
| 2 | Q1 exposure arithmetic was wrong: at $1,500/min = $25/s, 60 s cadence exposure is **~$1,550 nominal** (plus latency/failures), never "≤$25"; never claim strict durability | `EconomyBalance.nominalMaxExposureCash()` = `(60 + 2) * 25 = 1550`. Docs corrected to state ~$1,550 nominal **best-effort** exposure + DataStore latency/failure windows, with **no strict durability guarantee**. | 60 s coalescing test asserts `requestSave` fires at most once per 60 s per earning player, strictly post-commit |
| 3 | Balance sheet §5 early-game XP walkthrough misstated Level 2 timing and XP totals | Recomputed with exact 5 s-tick integer-twelfths simulation and encoded as an executable spec: L2 at **5m10s** (not min 3–4); L3 + `unlock_workshop` at **15m40s** on 4th Studio purchase; first Workshop at **22m55s**. | Exact tick-by-tick walkthrough spec (Friday #3) |
| 4 | Plot packing counts (`28 / 48 / 38 / 576`) must be labeled **area-based estimates**, not verified max placements | Balance sheet §2/§3 relabeled `floor(576 / cells)` area-based bounds; real rectangle packing on the 24×24 Paddock grid is unverified. | Doc correction (§2/§3) |
| 5 | Keep production economy disabled until D3–D10 sign-off **and** Studio + live DataStore acceptance | Single gate `EconomyBalance.PRODUCTION_ACTIVATED = false`; `BuildingService`, `DataService` starter grant, `IncomeScheduler` live loop and `BuildingHud` economy pill all check `EconomyBalance.isActivated()`. | Gated-off production wiring spec (costs stay `nil`, no starter grant, no HUD pill, protocol `0.4.0-phase2.1`) |

---

## 3. What Was Built in Phase 3B

### Shared (`--!strict`)
- **`EconomyBalance.luau`:** single source of truth for approved D3–D10 & Q1–Q3 constants (`STARTING_CASH = 1000`, `MAX_CASH = 999999999`, `REFUND_RATIO = 0.5`, `INCOME_TICK_SECONDS = 5`, `TICKS_PER_MINUTE = 12`, `MAX_CITY_INCOME = 1500`, `PASSIVE_SAVE_INTERVAL_SECONDS = 60`, `SAVE_REQUEST_DEBOUNCE_SECONDS = 2`, `XP_PER_EARNED_DOLLARS = 10`, `PRICES`, `INCOME_PER_MINUTE`, `CATEGORY_MULTIPLIERS`). Startup structural self-checks validate every `Catalog.list()` entry. `createPolicy()` builds an immutable `TransactionPolicy` only when `isActivated()`.
- **`EconomyRules.luau` (extended):** `effectiveBuildingIncome(id, incomeOverrides, categoryMultipliers)`, `cityIncomePerMinute(pieces, ...)` (validates **every** piece even after clamping at `MAX_CITY_INCOME`), `accrueTicks(carry, ratePerMinute, ticks)` (overflow-checked integer twelfths: `payout = floor((carry + rate*ticks)/12)`, `nextCarry = (carry + rate*ticks) % 12`), `isValidCarry(0..11)`.
- **`ProgressionRules.luau`:** pure `xpRequiredForLevel(L) = 100*L`, `cumulativeXpForLevel(L) = 50*(L-1)*L`, exact binary-search `levelForXpTotal` (`MAX_LEVEL = 1000`), `splitXp`, deterministic `evaluateMilestones`, `MILESTONE_XP`, `LEVEL_UNLOCKS = { [3] = { "urban_workshop" } }`.
- **`ProfileSchema.luau`:** server-only `economy.xpDollarCarry` (`0..9`) + tightened `economy.fractionalCarry` (`0..11`); `reconcile` self-heals legacy v2 out-of-range carries (`% 12`, `% 10`) and backfills missing `xpDollarCarry = 0` so stricter validation never wipes an existing v2 profile. Client snapshots continue to omit `economy` (`validateClientSnapshot`).
- **`BuildingInfo.luau`:** `describe`/`find`/`list` accept an optional economy descriptor and format `"$250 · +$12/min"` only when `economy.enabled == true`.

### Server (`--!strict`)
- **`EconomyService.luau` (extended):** `creditEarned` pre-validates progression state before mutating wallet, saturates `lifetimeCashEarned`, appends ledger, then grants `+1 XP / $10` via `ProgressionService`. `claimStarterGrant(draft, startingCash, maxCash, now)` (Q2): one-time top-up to `max(cash, startingCash)` guarded by `completedMilestones.starter_grant`, using non-earned `credit` (no `lifetimeCashEarned`, no XP; replay can never compound above `startingCash`).
- **`ProgressionService.luau`:** draft-only library (no remotes, no yields). `grantXp` recomputes level across **every crossed level** (fixes L1→L5 burst skipping L3 unlock), self-heals legacy `xp`/`level` and missing L≥3 `urban_workshop` unlocks, and grants `unlock_workshop` (+100 XP) once. `grantEarnedDollars` persists `economy.xpDollarCarry`. `reconcileMilestones` evaluates committed layout/income milestones grant-once.
- **`IncomeScheduler.luau`:** `Priority = 60` so `ServiceRegistry` boots it after `DataService` (100) / `PlotService` (80) / `BuildingService` (70) and stops it **before** them on reverse-order `OnPlayerRemoving`. Single shared `Heartbeat` loop; Q3 in-session missed-interval catch-up (`ticks = floor(accumulated / 5)`); empty plots skip `mutate`; full vault skips cleanly holding `fractionalCarry` without wrap; one `DataService.mutate` per earning player per due batch; Q1 `requestSave` coalesced at most once per 60 s strictly outside `mutate`. Also exposes a pure headless `create(options)` factory for deterministic specs.
- **`DataService.luau`:** `configureStarterGrant(config?)` applies Q2 top-up on join before the first `ProfileLoaded` replication, then requests a save post-commit; debounce sourced from `EconomyBalance`.
- **`BuildingTransactions.luau` / `BuildingService.luau` / `TelemetryService.luau` / `init.server.luau`:** inject `EconomyBalance` policy/overrides only when activated; `reconcileEconomyProgression` runs inside economic layout mutations (zero XP on place/remove/move/undo/redo/refunds); results expose `cityIncomePerMinute`; `IncomeScheduler` registered behind activation gate; +5 bounded telemetry counters (`starterGrants`, `incomeTicks`, `incomePayouts`, `incomeVaultFullSkips`, `incomeInvalidLayoutSkips`).

### Client (`--!strict`)
- **`ClientProfileStore`:** reactive `xpTotal()` / `subscribe()`.
- **`BuildingHud`:** hidden-by-default top-right `EconomyStatus` pill (`setEconomy`, `isEconomyVisible`, `getEconomyText`) showing cash, `+$N/min` (with cap marker), and level/XP progress; toast shifts down to avoid overlap when visible; cost/income labels shown only when economy enabled.
- **`BuildingController`:** syncs committed `cityIncomePerMinute` on place/move/remove/undo/redo and `ProfileUpdated`; friendly domain error copy (`insufficient_funds`, `cash_limit_exceeded`, `economy_unavailable`) with refund-aware demolition messaging. **Zero new remotes** (still 14 C2S endpoints).

---

## 4. Verification Evidence

| Stage | Result |
| --- | --- |
| Fail-first before 3B implementation (16 new 3B specs) | **125 passed / 16 failed** |
| Initial 3B implementation | **138 passed / 3 failed** (caught multi-level unlock skip, nil-vs-0 expectation, client-vs-server snapshot validator) |
| Post-fix + 3 self-review regressions | **144 passed / 0 failed** locally; CI `47600467476` green |
| Fail-first follow-up suite (Friday #1 `applyDelta(0)`, legacy v2 carry self-heal, teardown order) | **144 passed / 3 failed** |
| Final (`a37a6b8`) | **147 passed / 0 failed** across 23 spec files; `verify_foundation.py` 42 strict modules; StyLua; `luau-compile`; CI `47600818197` all 14 steps green |

### Defects Caught by Self-Review / Regression Specs During 3B
1. **Multi-level XP burst skipped intermediate unlocks:** L1→L5 in one payout checked only `LEVEL_UNLOCKS[5]`. Fixed by iterating every crossed level + self-healing L≥3 profiles missing `urban_workshop`.
2. **City income cap early-return hid invalid pieces:** returning as soon as the sum hit `MAX_CITY_INCOME` skipped validation of later unknown pieces. Fixed by clamping the running sum while continuing to validate all pieces.
3. **`applyDelta(draft, 0, ...)` bypassed `maxCash`:** early `cashDelta == 0` return ignored invalid caps and over-cap balances. Fixed by routing `0` through `credit`.
4. **Legacy v2 profile wipe risk:** tightening `fractionalCarry` to `0..11` without reconciliation would fail `post_migration_validation_failed` on older records. Fixed in `ProfileSchema.reconcile`.
5. **Teardown priority direction verified against code, not assumption:** `ServiceRegistry` sorts **descending** priority for boot/add and iterates **backwards** (ascending priority) for removal. An integration spec now proves `IncomeScheduler (60) → BuildingService (70) → PlotService (80) → DataService (100)`.
6. **CI-only gates:** Selene `manual_table_clone` in `EconomyBalance.createPolicy` → `table.clone(PRICES)`; `luau-lsp` redundant `TextLabel ~= nil` comparison in `BuildingHud` removed.

---

## 5. Remaining Gate Before Activation (Owner Sign-Off Required)

Nothing below has been performed in this sandbox; none is claimed complete:

1. **Roblox Studio multi-client playtest (PC + Mobile/Tablet emulation):** place/remove/move/undo/redo under live economy policy in a test place; verify HUD pill, PlotHud, 48 px touch targets, queue handoff restore, vault-full pause/resume.
2. **Live DataStore acceptance (test experience, API services enabled):**
   - New player receives `$1,000` once; rejoin does not re-grant.
   - Existing `$0` / partial-balance v2 profile tops up to `max(cash, $1,000)` once (`starter_grant` marker), with `lifetimeCashEarned` and XP unchanged.
   - Legacy v2 profile with out-of-range carries reconciles without data loss.
   - 60 s passive save + 2 s action save + `EndSession` persist cash, layout, `fractionalCarry`, `xpDollarCarry`, milestones and unlocks across rejoin; induced DataStore failure logs server-side only and fails closed.
3. **Independent review** of final 3B diff (`56931f7`..`a37a6b8`) relayed to Friday by the owner.
4. **Activation commit (only after 1–3 pass and owner authorizes):** flip `EconomyBalance.PRODUCTION_ACTIVATED = true` (injects `createPolicy()` + income/category tables into `BuildingService`/`IncomeScheduler`, enables the Q2 starter grant, and reveals HUD economy surfaces; catalog `cost` stays `nil` as fail-closed defense-in-depth), bump protocol `0.4.0-phase2.1` → `0.5.0-phase3` (D10), rerun all gates + Studio smoke test.
5. **Merge authorization:** owner explicitly authorizes un-drafting/merging PR #5 (and PR #2 disposition). Never merge PR #2 without PR #5's `beforePlotRelease` + quarantine guards.
