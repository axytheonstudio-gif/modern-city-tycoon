# Phase 3 Balance Sheet Draft & Friday Review Packet

**Status:** DRAFT for Friday + one-shot owner approval · **Nothing in this sheet is live in code**  
**Date:** 2026-12-05 · **Production state:** `economyEnabled = false`, all blueprint `cost`/`incomePerMinute` = `nil`

---

## 1. Copy-Paste-Ready Brief for Friday (External Review)

> Friday does not have GitHub collaborator access on `axytheonstudio-gif/modern-city-tycoon`. Copy everything between the horizontal rules below and send it to Friday; paste Friday's reply back here.

---

**To:** Friday (GPT-6) — Architecture & Security Review Request  
**From:** AXYTHEON — Modern City Tycoon  
**Repo:** `axytheonstudio-gif/modern-city-tycoon` (private; key excerpts below)  
**Requested by owner:** (1) Review **PR #2** *before* it can be merged; (2) Review **Draft PR #5** (Milestone 1 audit fixes + Phase 3A D1/D2 transaction scaffolding, stacked on PR #2); (3) Critique the **Phase 3 starter balance sheet** so the owner can approve D3–D10 in one pass.

### A. Context & Hard Constraints
- Cross-platform (PC + Mobile/Tablet) Roblox city tycoon; `--!strict` Luau; Rojo + Wally + Lune headless specs.
- Zero new C2S endpoints in Phase 3A (14 total, all validated + token-bucket rate-limited; no S2C RemoteFunctions).
- Client sends **intent only** (blueprint id / uid / cell / quarter-turn / history sequence). Never prices, refunds, cash, or deltas.
- Sole persistence write path: `DataService.mutate(player, mutator)` — deep-copies session data, runs non-yielding mutator inside `pcall`, runs full `ProfileSchema.validate(draft)`, commits only on success; returns sanitized error codes (`mutation_failed`, `schema_violation`), logs details server-side only.
- ProfileStore autosave = 300 s + `EndSession`. New `DataService.requestSave(player)` coalesces a 2 s deferred `Profile:Save()` **after** economic commits (never inside `mutate`).
- Production economy is **OFF** (`economyEnabled = false`, `cost = nil`). Unconfigured `economyEnabled = true` fails closed (`economy_unavailable`). Protocol stays `0.4.0-phase2.1`, schema stays v2 (additive backfill on load avoids rolling-update `future_schema_version` kicks).
- No PII, no HTTP telemetry, no reference-game assets/code.

### B. Review Item 1 — PR #2 (`609dc83`, base `main` @ `093cac7`) — MERGE BLOCKED ON YOUR APPROVAL
Phase 2 / 2.1 building system: 4 original procedural blueprints (`courtyard_home` 5×4, `corner_studio` 4×3, `urban_workshop` 5×3 locked, `planter` 1×1) on a 24×24 grid; `PlacementPlan`/`MovePlan` (vendored Paddock grid parity), `BuildHistory` (16-deep undo/redo with sequence guards & model eviction), `BuildingTransactions` (staged `renderer.prepare` outside mutate, `attachModelOrThrow` inside mutate, rollback on failure, plot quarantine on cleanup failure, bounded restore retries), `BuildingService`, `BuildingRenderer`, `BuildingController`, Vide `BuildingHud` (≥48px touch targets).
- **CI at PR #2 merge preview:** 100/100 specs green.
- **Questions for you:**
  1. Any authority, re-entrancy, ownership-change, or rollback gap in `BuildingTransactions`?
  2. Any client-predicted vs server-committed divergence in `BuildingController` / `BuildingHud`?
  3. Verdict: **APPROVE PR #2** or **REQUEST CHANGES** (list file + invariant)?

### C. Review Item 2 — Draft PR #5 (`44487a6`, stacked on PR #2) — DO NOT MERGE YET
**CI:** Run `47597368561` (push) & `47597373931` (PR) — all 14 steps green: governance (38 strict modules), StyLua 2.6.0, Selene 0.32.0 (0 warnings), Lune **125/125 specs**, Rojo Main + isolated A-Chassis `.rbxlx` + `verify_rbxlx.py`, `luau-lsp 1.70.1` (0 errors).

**Part 1 — Milestone 1 audit fixes (`docs/MILESTONE_1_AUDIT_REPORT.md`, F1–F5):**
- F1: `DataService.mutate` error sanitization (no server paths/details over RPC).
- F2: Post-commit `ProfileUpdated` replication + defensive `ClientProfileStore` Vide cache.
- F3: 9th+ player degraded arrival — explicit `WAITING_FOR_PLOT`, FIFO queue handoff, non-blocking Hub/visit UX, automatic `BuildingService` restore on deferred plot assignment; quarantined plots excluded from all assignment paths; `beforePlotRelease` model cleanup while ownership verifies.
- F4/F5: Server-only bounded `TelemetryService` counters + Vide state-union narrowing (`ArrivalViewState` struct source).

**Part 2 — Phase 3A D1 + D2 Option A (owner-approved 2026-12-05):**
- `EconomyRules` (pure): `priceOf` (override → catalog; nil ≠ $0), `refundOf` = `floor(price * ratio + 1e-9)` clamped `[0, price]`, `mirrorDelta(d) = -d` (0/nil → nil), `isValidPolicy`.
- `EconomyIntent` (pure): closed intent validator rejecting every client value key (`price`, `cost`, `cash`, `amount`, `refund`, `cashDelta`, `balance`, `wallet`, `lifetimeCashEarned`).
- `EconomyService` (draft-scoped library, zero remotes): `debit`, `credit` (refunds/reversals — **never** increment `lifetimeCashEarned`), `creditEarned` (saturating lifetime at `2^53-1`), `applyDelta`. Overflow-safe `gain > cap - cash`. FIFO ledger capped at 100 entries; zero-amount ops append nothing.
- `ProfileSchema` v2 additive fields (default + server & client-snapshot validators in same commit): `wallet.ledger` (≤100), `economy.fractionalCarry` (non-negative int; **server-only**, excluded from client snapshot), `progression.xpTotal` (non-negative int).
- `BuildHistory`: `Operation.cashDelta: number?`; `inverse()` negates `cashDelta`.
- `BuildingTransactions`: early pre-staging affordability/cap checks + re-check inside single `mutate`; `place` debit + layout insert + `attachModelOrThrow` in one commit (attach throw rolls back debit & ledger); `remove` refund inside `mutate` (failure re-attaches model); `undo`/`redo` apply recorded `cashDelta` verbatim (external wallet spend causing insufficient clawback → `insufficient_funds`, model rollback, history & sequence untouched, retryable after top-up); post-commit `requestSave` only on non-zero delta.
- **Proven in specs:** 5× `remove→undo→redo→undo` + `undo(place)` conserves $1,000 exactly; attach-failure rollback leaves $0 delta/0 ledger/0 saves; shared-wallet debit → failed undo → top-up → retry; `cash_limit_exceeded` re-attaches building; v2 save backfill with zero data loss + malformed-field rejection.
- **Questions for you:**
  1. Can you construct **any** sequence of `place`/`remove`/`move`/`undo`/`redo`/external `EconomyService` calls, evictions (depth 16), or attach/detach failures that mints or destroys value, inflates `lifetimeCashEarned`, desyncs model vs layout vs wallet, or loses a committed save?
  2. Is keeping schema v2 + `reconcile` backfill safe against unknown-key/stale-server hazards during rolling deploys?
  3. Is 2 s coalesced `Profile:Save()` after economic commits sufficient with 300 s autosave + `EndSession`?
  4. Verdict on Draft PR #5: **APPROVE (keep draft until owner merges)** or **REQUEST CHANGES**?

### D. Review Item 3 — Starter Balance Sheet (below in this document)
Please challenge payback pacing, plot-cap vs income-cap interaction, XP anti-farming rule, and the D3–D10 recommendations. Return a single amended table if you disagree with any number.

---

## 2. Starter Economy Table (Draft — Not Live)

| Parameter / Blueprint | Draft Value | Notes |
| --- | --- | --- |
| `STARTING_CASH` (D6) | **$1,000** | One-time default in new profiles (existing v2 profiles keep current cash on migration). |
| `MAX_CASH` (D6) | **$999,999,999** | Positive safe-integer corruption/overflow bound; ~11,112 h at the $1,500/min cap to reach. |
| Currency granularity (D6) | **Integer dollars** | Matches existing `nonNegativeSafeInt` and Phase 3A ledger. |
| `REFUND_RATIO` (D3) | **0.50 (floor)** | `floor(cost * 0.5)`; demolition sink; undo claws back exact refund (D2). |
| Accrual window (D4) | **Online-only, 5 s tick** | No offline earnings in Phase 3; crash exposure ≤ 5 s of income. |
| Category multipliers (D5) | Residential **1.0×** · Commercial **1.0×** · Industrial **1.0×** · Decorations **0.0×** | Rates below already encode category identity; multipliers are a live tuning knob. |
| `MAX_CITY_INCOME` (D5) | **$1,500 / min** (revised from $600 — see §3) | Per-plot hard cap; reached only above ~73% plot coverage with best-in-tier buildings. |
| `urban_workshop` unlock | **Level 3** (`progression.unlockedBlueprints`) | Grant-once milestone `unlock_workshop`; server-checked in `PlacementPlan` already. |

| Blueprint | Category | Footprint (cells) | Unlock | Cost | 50% Refund | Income / min | Payback | Income / cell / min | Max on 24×24 plot | Full-plot cost | Full-plot income |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Courtyard Home | Residential | 5×4 = **20** | Start | **$250** | $125 | **$12** | 20.8 min | $0.60 | 28 (560 cells) | $7,000 | $336/min |
| Corner Studio | Commercial | 4×3 = **12** | Start | **$400** | $200 | **$25** | 16.0 min | $2.08 | 48 (576 cells) | $19,200 | $1,200/min |
| Urban Workshop | Industrial | 5×3 = **15** | Level 3 | **$900** | $450 | **$55** | 16.4 min | $3.67 | 38 (570 cells) | $34,200 | $2,090/min → **$1,500/min capped** |
| City Planter | Decorations | 1×1 = **1** | Start | **$50** | $25 | **$0** | — (cosmetic) | $0.00 | 64 (`maxCount`) | $3,200 | $0/min |

All four stay within the existing per-blueprint `maxCount = 64` even at maximum packing.

---

## 3. Why `MAX_CITY_INCOME` Should Be $1,500/min (Not $600/min)

A hard income cap that saturates early removes the core tycoon motivation to finish building the plot:

| Hard cap | Corner Studios to hit cap (% of 576 cells) | Urban Workshops to hit cap (% of 576 cells) | Effect |
| --- | --- | --- | --- |
| $600/min (initial placeholder) | 24 studios = 288 cells (**50%**) | 11 workshops = 165 cells (**28.6%**) | **Bad:** over 70% of the plot earns $0 marginal income for Industrial players. |
| $1,200/min | 48 studios = 576 cells (**100%**) | 22 workshops = 330 cells (**57.3%**) | Acceptable for Commercial, still caps Industrial just past half-plot. |
| **$1,500/min (recommended)** | 48 studios = $1,200/min (**never capped**) | 28 workshops = 420 cells (**72.9%**) | **Best:** every non-Industrial plot earns 100% of displayed rate; Industrial caps only near 3/4 build-out. |

If Friday/owner prefer a **soft cap** instead: 100% up to $600/min, 25% marginal above $600/min up to a $1,200/min hard cap. Hard cap $1,500/min is simpler for players to read on the HUD ("City income: $1,485/min" → "$1,500/min CAP").

---

## 4. Integer-Exact 5-Second Accrual (Uses Phase 3A `fractionalCarry`)

60 s ÷ 5 s = **12 ticks per minute**. Because Phase 3A validated `economy.fractionalCarry` as a **non-negative integer**, accrual needs zero floating-point state:

```text
carry  = economy.fractionalCarry + cityIncomePerMinute   -- cityIncomePerMinute already clamped to MAX_CITY_INCOME
payout = math.floor(carry / 12)
economy.fractionalCarry = carry % 12                     -- invariant: 0 .. 11
if payout > 0 then EconomyService.creditEarned(draft, payout, "income:tick", MAX_CASH) end
```

- Exact over any time window: every 12 ticks pays precisely `cityIncomePerMinute` dollars.
- One `DataService.mutate` per active plot per 5 s (only when `cityIncomePerMinute > 0`), coalesced `requestSave` only if balance materially changed (recommend save every 60 s or on threshold, not every 5 s — see open question Q3).
- When `wallet.cash` would exceed `MAX_CASH`, `creditEarned` returns `cash_limit_exceeded`: accrual pauses cleanly (no wrap, no negative cash); HUD shows "Vault full".

---

## 5. Progression & XP — Anti-Farming Rule

**Critical rule:** **Never grant XP on `place`, `remove`, `undo`, or `redo`.** Under D2 Option A, `place → undo(place)` refunds 100% of cash at zero net cost; granting placement XP would let a player farm infinite XP for free.

**Proposed XP sources (all server-derived):**
1. **Earned income:** `+1 XP` per **$10** of `creditEarned` (accumulate dollar remainder alongside `xp`/`xpTotal`). Refund `credit()` and undo/redo deltas grant **0 XP**.
2. **Grant-once milestones** (stored in existing `progression.completedMilestones[id] = timestamp`):

| Milestone id | Condition (server-checked) | XP |
| --- | --- | --- |
| `first_building` | First building ever committed (and not undone to zero buildings) | +25 |
| `three_buildings` | ≥ 3 simultaneous buildings in `cityLayout` | +25 |
| `first_studio` | First `corner_studio` present in `cityLayout` | +25 |
| `five_buildings` | ≥ 5 simultaneous buildings | +50 |
| `income_100` | City income ≥ $100/min | +75 |
| `unlock_workshop` | Reached Level 3 | +100 |
| `income_300` | City income ≥ $300/min | +150 |

*(Milestones are evaluated against committed layout/income state; undoing below a threshold never revokes or re-grants a milestone because `completedMilestones[id]` is already set.)*

**Level curve:** `xpRequired(L) = 100 × L` (L1→2: 100 XP; L2→3: 200 XP = **300 cumulative**; L3→4: 300 XP = **600 cumulative**; L4→5: 400 XP = **1,000 cumulative**). `progression.xpTotal` stores lifetime XP; `xp = xpTotal - cumulativeXPForLevel(level)`.

### Early-Game Pacing Walkthrough (online, no rejoin abuse)
- **t = 0 min ($1,000):** buy 1 Corner Studio ($400) + 2 Courtyard Homes ($500) → **$100 left**, **+$49/min**; milestones `first_building` +25, `three_buildings` +25, `first_studio` +25 = **75 XP**.
- **t ≈ 6 min (~$400 earned, +40 XP):** buy 2nd Studio → **+$74/min**; **Level 2** (115+ XP) around minute 3–4.
- **t ≈ 11.5 min:** buy 3rd Studio → **+$99/min** (~195 XP).
- **t ≈ 15.5 min:** crosses **$100/min** (+75 XP) → **Level 3 (~300 cumulative XP)** around minute 16–19 → unlocks Urban Workshop (+100 XP).
- **t ≈ 20–24 min:** affords first **Urban Workshop ($900)** → **+$154+/min**.
- **t ≈ 60 min:** ~$300–$450/min city (~$10k–$15k gross earned), Level 5–6.
- **Full plot build-out ($19.2k–$34.2k):** ~3–5 hours of active play without additional sinks — appropriate for Phase 3 before Phase 4 adds tiers/upgrades (`maxTier` currently 1) and more blueprints.

---

## 6. One-Shot Owner Decision Ballot (D3–D10)

D1 and D2 (Option A) are **already approved and implemented in Phase 3A**. D7's degraded-arrival queue is **already implemented in Milestone 1**. Reply "Approve all recommendations" or list overrides by `#`.

| # | Decision | Recommendation | Owner call |
| --- | --- | --- | --- |
| D3 | Demolition refund | **50%, floored** (`floor(cost * 0.5)`) | ☐ Approve / ✎ ____ |
| D4 | Offline income | **Online-only** (5 s integer-exact tick; defer offline to Phase 4) | ☐ Approve / ✎ ____ |
| D5 | Income model | **Per-building `incomePerMinute` × category multiplier (1.0×/1.0×/1.0×/0×), hard cap `MAX_CITY_INCOME = $1,500/min`** | ☐ Approve / ✎ ____ |
| D6 | Currency & starting cash | **Integers; `STARTING_CASH = $1,000`; `MAX_CASH = $999,999,999`** | ☐ Approve / ✎ ____ |
| D7 | Plot ceiling | **Keep 8 plots + M1 degraded-arrival queue** (already built) | ☐ Approve / ✎ ____ |
| D8 | Vehicles | **Defer to Phase 4** | ☐ Approve / ✎ ____ |
| D9 | Robux monetisation | **Out of scope for Phase 3** (`processedReceipts` stays inert) | ☐ Approve / ✎ ____ |
| D10 | Protocol tag | **Bump `0.4.0-phase2.1` → `0.5.0-phase3` when economy goes live in Phase 3B** (not during inert 3A) | ☐ Approve / ✎ ____ |
| — | Blueprint prices/rates (§2) & XP curve (§5) | **Adopt §2 + §5 draft** | ☐ Approve / ✎ ____ |

### Open Tuning Questions for Friday / Owner
- **Q1 (Save cadence for passive income):** economic *player actions* already call `requestSave` (2 s coalesced). For 5 s income ticks, recommend requesting a save at most once per **60 s** per active earning player (plus existing 300 s autosave + `EndSession`), capping crash loss to ≤60 s of income (≤$25 at $1,500/min) without DataStore write amplification. Approve?
- **Q2 (Existing v2 testers):** should existing dev/test profiles with `cash = 0` be topped up to `STARTING_CASH` once via a grant-once `starter_grant` marker when D6 goes live, or only brand-new profiles? Recommend **one-time top-up to max(current, $1,000)** guarded by a milestone flag so existing testers aren't stuck at $0.
- **Q3 (Tightening `fractionalCarry`):** in Phase 3B, tighten `economy.fractionalCarry` validator from any non-negative int to **`0..11`** to match the 12-tick accumulator.
