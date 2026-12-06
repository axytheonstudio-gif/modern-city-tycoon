# Phase 3A Completion Report — Transaction-Safety Scaffolding (D1 + D2)

> **Superseded status note (2026-12-05):** Friday review is complete and D3–D10 / Q1–Q3 were provisionally approved. Phase 3B has since been implemented **gated OFF** (`EconomyBalance.PRODUCTION_ACTIVATED = false`) — see **`docs/PHASE_3B_COMPLETION_REPORT.md`** (`943c815`, 152/152 specs, push CI `47605633439` / PR CI `47605638693` green). The sections below describe the 3A snapshot at `44487a6` (125 specs).

**Date:** 2026-12-05  
**Branch:** `arena/fb80efd7-modern-city-tycoon` @ `44487a6`  
**PR:** Draft PR #5 (stacked on PR #2 — **do not merge** until Friday reviews PR #2 and the owner authorizes)  
**CI:** Push run [`47597368561`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47597368561) & PR #5 run [`47597373931`](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/47597373931) — **ALL 14 STEPS SUCCESS**

---

## 1. Scope & Approval Boundary

Per owner rulings (2026-12-05):
- **D1 APPROVED:** `docs/PHASE_3_ARCHITECTURE_PROPOSAL.md` §2.3, §4.1–4.2, §5, §7 — economy is a **non-yielding draft-scoped library inside `DataService.mutate`**, never a separate wallet service or RPC endpoint.
- **D2 APPROVED — Option A (mirrored `cashDelta`):** every economic history entry records the exact integer wallet change it committed; `inverse()` negates `cashDelta`; undo/redo apply the recorded delta verbatim rather than re-deriving from current catalog prices.
- **D3–D10 UNDECIDED:** deferred to one-shot owner approval after drafting a concrete balance sheet with Friday (`docs/PHASE_3_BALANCE_SHEET_DRAFT.md`).

**Production remains completely economy-inert:**
- `BuildingService` passes `economyEnabled = false` and **no** `economy` policy.
- All four production blueprints keep `cost = nil` and `incomePerMinute = nil`.
- `economyEnabled = true` without a valid injected policy fails closed with `economy_unavailable`.
- An unpriced blueprint under an active policy fails closed with `economy_unavailable` (never treated as $0).
- `PROTOCOL_VERSION` stays `"0.4.0-phase2.1"` (14 endpoints, zero new remotes); `CURRENT_SCHEMA_VERSION` stays `2` (avoids rolling-deploy `future_schema_version` kicks).
- Passive income ticking, progression unlock grants, Robux `ProcessReceipt`, and vehicles were **not** implemented.

---

## 2. Delivered Modules & Changes

| File | Change |
| --- | --- |
| `src/shared/Economy/EconomyRules.luau` *(new)* | Pure, frozen, Instance-free arithmetic: `isWholeAmount`, `isValidCashDelta`, `isValidPolicy`, `priceOf` (override → catalog fallback; nil = unpriced), `refundOf` (floor with `1e-9` IEEE-754 representation guard, clamped `[0, price]`), `mirrorDelta` (exact negation; 0/nil → nil). |
| `src/shared/Economy/EconomyIntent.luau` *(new)* | Pure closed-schema validator for `place` / `remove` / `move` / `undo` / `redo` intents. Rejects unknown keys, non-identifier IDs, out-of-range cells/turns/sequences, and **all** client-supplied value keys (`price`, `cost`, `cash`, `amount`, `refund`, `cashDelta`, `balance`, `wallet`, `lifetimeCashEarned`). |
| `src/server/Services/EconomyService.luau` *(new)* | Sole wallet writer. Non-yielding draft-only `debit`, `credit` (non-earned: refunds & reversals; never touches `lifetimeCashEarned`), `creditEarned` (saturating `lifetimeCashEarned` at `2^53-1`), `applyDelta`. Overflow-safe cap checks via subtraction (`gain > cap - cash`). Appends bounded FIFO ledger entries (cap `100`) with `amount`, `reason` (≤64 chars, no control bytes), `timestamp`, `balanceAfter`; zero-amount ops write no entries. Failed checks leave the draft untouched. |
| `src/shared/Data/ProfileSchema.luau` | Additive v2 fields in `DEFAULT_TEMPLATE` **and** `validate` + `validateClientSnapshot` in the same commit: `wallet.ledger` (contiguous array ≤100, non-zero safe-int `amount`, bounded reason, non-negative `timestamp` & `balanceAfter`), `economy.fractionalCarry` (non-negative int, default `0`), `progression.xpTotal` (non-negative int, default `0`). `economy` remains **server-only** (excluded from `toClientSnapshot`). Exposes `MAX_LEDGER_ENTRIES = 100`. |
| `src/shared/Buildings/BlueprintCatalog.luau` | Optional validated `incomePerMinute` (`0 .. MAX_INCOME_PER_MINUTE = 1,000,000` structural ceiling). Production definitions unchanged (`nil`). |
| `src/shared/Buildings/BuildHistory.luau` | `Operation.cashDelta: number?`; `record()` asserts finite safe-integer delta and normalizes `0` → `nil`; `inverse()` mirrors `-cashDelta` on `place`, `remove`, and `move`. |
| `src/server/Services/BuildingTransactions.luau` | Validates & defensively freezes `options.economy` once at `create` (single-assignment `activePolicy`). Early pre-staging `insufficient_funds` / `cash_limit_exceeded` checks + authoritative re-checks inside one `data.mutate`. `place` debits inside `mutate` before `attachModelOrThrow` (attach failure aborts the entire draft, including debit & ledger). `remove` credits refund inside `mutate`; failure re-attaches the model intact. `move` stays free. `undo`/`redo` apply recorded `cashDelta` inside `mutate`; failure rolls back staged models and preserves history stacks & `sequence`. Adds `wallet` to `getState().value` and mutation results, plus `cashDelta` on results. Fires `options.requestSave(player)` **only after** `mutate` commits a non-zero delta and after releasing `busy[player]`. |
| `src/server/Services/DataService.luau` | `DataService.requestSave(player)`: coalesces per-player save requests over a 2 s delay, re-checks active session identity before calling `Profile:Save()` (non-yielding spawner in ProfileStore), wraps in `pcall`, increments `profileSaveRequests` / `profileSaveFailures`. |
| `src/server/Services/BuildingService.luau` | Wires `requestSave = DataService.requestSave`; `economyEnabled = false` and no policy. |
| `src/server/Services/TelemetryService.luau` | Whitelists `profileSaveRequests`, `profileSaveFailures` (server-only counters). |
| `.github/workflows/ci.yml` | Adds `src/shared/Economy` to StyLua formatting gate. |
| `tests/specs/economy_phase3a.spec.luau` *(new)* | 13 fail-first specs covering pure rules/intents, draft wallet invariants, v2 backfill & malformed rejection, mirrored `cashDelta`, atomic commit/rollback, conservation loops, shared-wallet contention, cap enforcement, fail-closed policies, and `requestSave`. |

---

## 3. Verified Invariants (TDD Proof)

Fail-first run before implementation: **112 passed / 13 failed** (every new assertion failing on missing Phase 3A behavior).  
Post-implementation: **125 passed / 0 failed** locally (Lune-compatible host on `@luau-rs/luau`) **and** in CI (`lune run tests/run`).

| # | Property | Test proof |
| --- | --- | --- |
| 1 | Early `insufficient_funds` does zero work | `$10` wallet placing `$50` planter → `insufficient_funds` with **0** `renderer.prepare` calls and **0** `DataService.mutate` calls. |
| 2 | Single atomic commit | `place` ($250 home on $1,000) → `cash = 750`, 1 ledger entry (`-250`, `balanceAfter = 750`), 1 layout piece, attached `Building_1`, `res.cashDelta = -250`, `res.wallet.cash = 750`, `requestSave` called once **outside** `mutate`. |
| 3 | Attach failure aborts everything | `prepared.attach` raises inside `mutate` → `ok = false`, `cash = 1000`, 0 ledger entries, 0 layout pieces, **0** save requests. |
| 4 | D2 conservation (no mint loop) | 5× `remove → undo → redo → undo` on a $250 home ($875 ↔ $750), then `undo(place)` → **exactly $1,000**, 0 pieces. |
| 5 | Refunds never inflate lifetime earnings | `credit()` (refund) leaves `lifetimeCashEarned` unchanged; `creditEarned()` increments and saturates at `2^53 - 1`. |
| 6 | Shared-wallet contention & retry | External `EconomyService.debit` drops cash below an undo clawback → `undo` returns `insufficient_funds`, world/layout/history unchanged (`sequence` frozen, undo count preserved). After top-up, retrying the same `sequence` succeeds. Failed `redo(place)` after external spend preserves both redo entries. |
| 7 | Cap enforcement | `credit` above `maxCash` returns `cash_limit_exceeded` without mutation; `remove` above cap fails and **re-attaches** the model intact. |
| 8 | Ledger bound & schema parity | 120 alternating ops keep a contiguous 100-entry FIFO ring passing both `ProfileSchema.validate` and `validateClientSnapshot`. |
| 9 | C2 additive backfill | Existing v2 save gains `ledger = {}`, `economy.fractionalCarry = 0`, `progression.xpTotal = 0` with zero loss of cash, unlocks, layout, plot preferences, or receipts. Malformed new fields (`NaN`, `0` ledger amount, fractional carry, negative `xpTotal`) are rejected. |
| 10 | Fail-closed configuration | Missing policy, `refundRatio = 1.5`, or unpriced blueprint under policy → `economy_unavailable`. |

---

## 4. CI & Local Verification Matrix

| Gate | Result |
| --- | --- |
| `python3 tools/verify_foundation.py` | PASS — 5 JSON configs, TOML whitelist, 13 license files, **38** authored `--!strict` modules, A-Chassis isolation |
| `stylua --check` (CI path list incl. `src/shared/Economy`) | PASS |
| `selene src` (CI) | PASS — 0 warnings / errors |
| `luau-compile` 0.659 (all non-Vendor `src`) | PASS |
| `lune run tests/run` (CI + local host) | **125 passed, 0 failed** (22 spec files) |
| `rojo build` Main + A-Chassis + `verify_rbxlx.py` (CI) | PASS |
| `luau-lsp 1.70.1 analyze --platform=roblox` (CI) | PASS — 0 type errors |
| Roblox Studio playtest (PC + touch emulation) | **NOT RUN** — required before enabling economy |
| Live DataStore / rolling-update test | **NOT RUN** — required before enabling economy |

---

## 5. Bug Caught During Phase 3A

Baseline `building_history.spec.luau` caught a transcription typo in the first `BuildHistory.inverse(move)` rewrite (`fromR = operation.fromR` instead of `operation.r`). Fixed before commit; Phase 3A specs now also assert `fromR`/`r`, `fromX`/`x` swapping explicitly.

---

## 6. Next Gates (Not Started)

1. **Friday review:** PR #2 (`609dc83`) first, then Draft PR #5 (`44487a6`). Friday is not a GitHub collaborator; owner relays `docs/PHASE_3_BALANCE_SHEET_DRAFT.md` §1 externally.
2. **Balance sheet sign-off (D3–D10):** review `docs/PHASE_3_BALANCE_SHEET_DRAFT.md` with Friday; owner approves or amends in one pass.
3. **Phase 3B/3C (blocked until sign-off):** online-only income accrual loop, XP/milestone progression & `urban_workshop` unlock, HUD cash/income surfaces, protocol bump if D10 approved, then Studio + live-DataStore verification before flipping `economyEnabled`.
