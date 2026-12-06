# Phase 3B Completion Report — Economy, Accrual & Progression (Implemented Gated OFF)

**Date:** 2026-12-05  
**Branch:** `arena/fb80efd7-modern-city-tycoon` @ `943c815` (final code HEAD; supersedes Friday-reviewed baseline `ae8c1ce` and `a37a6b8`)  
**PR:** Draft PR #5 (stacked on PR #2 — **do not merge, do not un-draft, do not publish** without explicit owner authorization)  
**CI — Friday-reviewed baseline `ae8c1ce` (147/147):** push [`47601174682`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47601174682) & PR [`47601181209`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47601181209) — **ALL 14 STEPS SUCCESS** (architecture, activation boundary & CI accepted by Friday as baseline)  
**CI — Post-follow-up code HEAD `943c815` (152/152):** push [`47605633439`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47605633439) & PR [`47605638693`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47605638693) — **ALL 14 STEPS SUCCESS** (42 strict modules, Selene 0 warnings, StyLua clean, Rojo Main + A-Chassis `.rbxlx`, `luau-lsp 1.70.1` 0 errors)  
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

## 2A. Disposition of Friday Final-Review Follow-Ups on `ae8c1ce`

Friday's independent review of `ae8c1ce` accepted the architecture, activation boundary and CI results as the technical baseline, with three required follow-ups (all resolved in `943c815`):

### P1 — Commit-gated tick consumption & safe retry (`IncomeScheduler.luau`)
- **Defect:** `step()` previously subtracted `ticks * tickSeconds` from `state.accumulated` *before* calling `DataService.mutate`. A rejected mutation (`{ ok = false }`) permanently destroyed those ticks' income, and a thrown error escaped `step()` leaving `stepping = true` — silently halting accrual server-wide and skipping remaining players in that frame.
- **Fix:**
  1. Elapsed ticks are computed without mutating `accumulated` and are subtracted **only after `DataService.mutate` returns `ok = true`** (before any post-commit diagnostic callback, so even a diagnostic fault cannot double-pay).
  2. Rejected mutations leave all pending ticks in `accumulated`, increment the newly whitelisted server-only `TelemetryService` counter `incomeMutationFailures`, and set a **`retryIntervalSeconds = 1.0` cooldown** so persistent failures never trigger a 60 Hz Heartbeat retry storm of profile deep-copies/validations.
  3. Each player's step runs inside its own `pcall`; a thrown error keeps ticks pending, applies the same 1 s cooldown, logs server-side only, and never wedges `stepping` or starves other players.
  4. **Non-mutating skip paths** (invalid layout, zero boundary rate, full-vault fast path, and committed near-cap `cash_limit_exceeded` pause) still consume ticks immediately so idle/full-vault time is never banked and skip diagnostics never fire every frame.

### P2 — Accrual interval semantics (whole-tick boundary-rate rule)
- **Rule:** every matured 5 s tick settles using **exact integer twelfths** at the **authoritative committed `cityIncomePerMinute` inside the mutating draft at settlement time** (clamped to `MAX_CITY_INCOME`). Intra-tick pro-rating is intentionally **not** used: fractional seconds × arbitrary rates (e.g. `$49/min`) are not integral twelfths of a dollar and would either break the `fractionalCarry ∈ 0..11` schema or introduce rounding drift on every build action.
- **Mid-interval placement (`0 < accumulated < 5`):** never resets or advances the player's sub-tick phase (`accumulated`) and never writes `fractionalCarry`. If committed before the next boundary, the new building contributes to that whole maturing tick (bounded by one tick at `<= $1,500/min`; place/remove spam cannot profit because placement grants 0 XP and demolition sinks 50% of cost). Empty-plot time before a tick boundary is consumed at `$0/min` — never banked.
- **Mid-interval removal:** never resets `accumulated` and never clears `fractionalCarry`. The maturing tick settles at the reduced committed rate. If city income drops to `$0/min`, ticks are consumed with **no `mutate`** and previously earned twelfths (`fractionalCarry` `0..11`) are **retained** until a future positive-rate tick pays them out.
- **P1 × P2 interaction:** if a mutation fails and the player changes layout before the retry commits, all still-pending ticks settle at the committed layout rate at retry time.
- **Moving** a building never changes its rate and likewise never touches `accumulated` or `fractionalCarry`.

### P2 — Documentation consistency
- Replaced the obsolete "D3–D10 UNAPPROVED" header in `EconomyRules.luau` with the current **D1–D10 + Q1–Q3 approved (D3–D10 provisionally), production gated OFF** boundary.
- Updated this report to record both the Friday-reviewed baseline **`ae8c1ce`** (CI `47601174682` / `47601181209`) and the post-follow-up code HEAD **`943c815`** (CI `47605633439` / `47605638693`), and added the P1/P2 normative rules to `docs/PHASE_3_BALANCE_SHEET_DRAFT.md` §4.

| # | Follow-up | Regression proof (`tests/specs/economy_phase3b.spec.luau`, suite `Friday final review P1/P2`) |
| --- | --- | --- |
| P1a | Rejected mutation preserves ticks, respects 1 s cooldown, retries to exact `$25` over 12 committed ticks (`$0` lost) | Fail-first on `ae8c1ce`: `expected 4, got 0` after retry → green |
| P1b | Thrown `mutate` error is isolated per player (2nd player in same frame still paid `$2`), never wedges `stepping`, retry pays both pending ticks (`$4`) | Fail-first on `ae8c1ce`: `injected_income_mutate_throw` escaped `step()` → green |
| P2a | Mid-interval placement (t=2 s and t=4 s) keeps phase, skips mutate before t=5 s, pays whole tick at `$50/min` (`$4`, carry 2), no idle banking, 0 placement XP | Green |
| P2b | Mid-interval removal (t=8 s partial drop `$50→$25/min`; t=12 s drop to `$0/min`) pays boundary rate, skips mutate at `$0/min`, retains carry `3` across 30 s idle and pays it on `$12/min` resume | Green |
| P1×P2 + telemetry | Failed tick at t=5 s + 2nd Studio placed during cooldown at t=5.5 s → 2 pending ticks settle at `$50/min` on t=10 s retry (`$8`, carry 4); `TelemetryService` accepts `incomeMutationFailures` | Green |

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
- **`BuildingTransactions.luau` / `BuildingService.luau` / `TelemetryService.luau` / `init.server.luau`:** inject `EconomyBalance` policy/overrides only when activated; `reconcileEconomyProgression` runs inside economic layout mutations (zero XP on place/remove/move/undo/redo/refunds); results expose `cityIncomePerMinute`; `IncomeScheduler` registered behind activation gate; +6 bounded telemetry counters (`starterGrants`, `incomeTicks`, `incomePayouts`, `incomeVaultFullSkips`, `incomeInvalidLayoutSkips`, `incomeMutationFailures`).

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
| 3B + follow-up fixes (`a37a6b8`) | **147 passed / 0 failed**; CI `47600818197` all 14 steps green |
| Friday-reviewed baseline + docs (`ae8c1ce`) | **147 passed / 0 failed**; push CI [`47601174682`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47601174682) & PR CI [`47601181209`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47601181209) all 14 steps green; accepted by Friday as baseline |
| Fail-first P1/P2 suite on `ae8c1ce` code (+5 specs) | **149 passed / 2 failed** — P1 rejected-mutation retry lost ticks (`expected 4, got 0`); P1 thrown error escaped `step()` |
| Final code HEAD (`943c815`) | **152 passed / 0 failed** across 23 spec files; `verify_foundation.py` 42 strict modules; StyLua `--check`; `luau-compile` all authored modules; push CI [`47605633439`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47605633439) & PR CI [`47605638693`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47605638693) all 14 steps green |

### Defects Caught by Self-Review / Regression Specs During 3B
1. **Multi-level XP burst skipped intermediate unlocks:** L1→L5 in one payout checked only `LEVEL_UNLOCKS[5]`. Fixed by iterating every crossed level + self-healing L≥3 profiles missing `urban_workshop`.
2. **City income cap early-return hid invalid pieces:** returning as soon as the sum hit `MAX_CITY_INCOME` skipped validation of later unknown pieces. Fixed by clamping the running sum while continuing to validate all pieces.
3. **`applyDelta(draft, 0, ...)` bypassed `maxCash`:** early `cashDelta == 0` return ignored invalid caps and over-cap balances. Fixed by routing `0` through `credit`.
4. **Legacy v2 profile wipe risk:** tightening `fractionalCarry` to `0..11` without reconciliation would fail `post_migration_validation_failed` on older records. Fixed in `ProfileSchema.reconcile`.
5. **Teardown priority direction verified against code, not assumption:** `ServiceRegistry` sorts **descending** priority for boot/add and iterates **backwards** (ascending priority) for removal. An integration spec now proves `IncomeScheduler (60) → BuildingService (70) → PlotService (80) → DataService (100)`.
6. **CI-only gates:** Selene `manual_table_clone` in `EconomyBalance.createPolicy` → `table.clone(PRICES)`; `luau-lsp` redundant `TextLabel ~= nil` comparison in `BuildingHud` removed.
7. **Pre-commit tick consumption lost income on mutation failure (Friday P1):** `accumulated` was decremented before `mutate`; now decremented strictly post-commit with pending-tick preservation.
8. **Unguarded `step()` error wedged the scheduler (Friday P1):** a thrown `mutate` left `stepping = true` permanently and skipped later players; per-player `pcall` now isolates faults and guarantees `stepping` resets.
9. **Retry-storm hazard caught while fixing P1:** preserving pending ticks makes `ticks >= 1` true on every Heartbeat frame after a failure; the 1 s `retryCooldown` bounds retries to ≤1/s per affected player (regression-asserted).

---

## 5. Remaining Gate Before Activation (Owner Sign-Off Required)

Nothing below has been performed in this sandbox; none is claimed complete:

1. **Roblox Studio multi-client playtest (PC + Mobile/Tablet emulation):** place/remove/move/undo/redo under live economy policy in a test place; verify HUD pill, PlotHud, 48 px touch targets, queue handoff restore, vault-full pause/resume.
2. **Live DataStore acceptance (test experience, API services enabled):**
   - New player receives `$1,000` once; rejoin does not re-grant.
   - Existing `$0` / partial-balance v2 profile tops up to `max(cash, $1,000)` once (`starter_grant` marker), with `lifetimeCashEarned` and XP unchanged.
   - Legacy v2 profile with out-of-range carries reconciles without data loss.
   - 60 s passive save + 2 s action save + `EndSession` persist cash, layout, `fractionalCarry`, `xpDollarCarry`, milestones and unlocks across rejoin; induced DataStore failure logs server-side only and fails closed.
3. **Independent review:** Friday accepted `ae8c1ce` as the technical baseline; owner may relay the small follow-up delta `ae8c1ce..943c815` (P1/P2) to Friday for final confirmation.
4. **Activation commit (only after 1–3 pass and owner authorizes):** flip `EconomyBalance.PRODUCTION_ACTIVATED = true` (injects `createPolicy()` + income/category tables into `BuildingService`/`IncomeScheduler`, enables the Q2 starter grant, and reveals HUD economy surfaces; catalog `cost` stays `nil` as fail-closed defense-in-depth), bump protocol `0.4.0-phase2.1` → `0.5.0-phase3` (D10), rerun all gates + Studio smoke test.
5. **Merge authorization:** owner explicitly authorizes un-drafting/merging PR #5 (and PR #2 disposition). Never merge PR #2 without PR #5's `beforePlotRelease` + quarantine guards.
