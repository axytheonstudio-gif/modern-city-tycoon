# Phase 3 Balance Sheet Draft & Friday Review Packet

**Status:** **PROVISIONALLY APPROVED by owner (2026-12-05)** after Friday engineering review · Implemented in Phase 3B **gated OFF** (`docs/PHASE_3B_COMPLETION_REPORT.md`)  
**Date:** 2026-12-05 · **Production state:** `EconomyBalance.PRODUCTION_ACTIVATED = false`, `economyEnabled = false`, catalog `cost`/`incomePerMinute` = `nil`, protocol `0.4.0-phase2.1`  
**Activation condition:** real Roblox Studio playtests + live DataStore acceptance + explicit owner authorization. **No merge, no publish.**

> **Friday review outcome (2026-12-05):** all five required corrections are resolved and regression-tested (see `docs/PHASE_3B_COMPLETION_REPORT.md` §2): (1) `maxCash` enforced on over-cap balances in `debit`/`credit`/`applyDelta` (including `$0` deltas); (2) Q1 exposure corrected below to **~$1,550 nominal** + latency/failures (no strict durability claim); (3) §5 walkthrough recomputed exactly on the 5 s-tick grid; (4) §2/§3 packing counts relabeled **area-based estimates**; (5) production economy remains disabled pending Studio + live DataStore acceptance.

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

## 2. Starter Economy Table (Approved Provisionally — Gated OFF in Production)

| Parameter / Blueprint | Draft Value | Notes |
| --- | --- | --- |
| `STARTING_CASH` (D6 / Q2) | **$1,000** | One-time top-up to `max(existingCash, $1,000)` guarded by `completedMilestones.starter_grant`; non-earned (0 XP, no `lifetimeCashEarned`). |
| `MAX_CASH` (D6) | **$999,999,999** | Positive safe-integer corruption/overflow bound; ~11,112 h at the $1,500/min cap to reach. |
| Currency granularity (D6) | **Integer dollars** | Matches existing `nonNegativeSafeInt` and Phase 3A ledger. |
| `REFUND_RATIO` (D3) | **0.50 (floor)** | `floor(cost * 0.5)`; demolition sink; undo claws back exact refund (D2). |
| Accrual window (D4 / Q1 / Q3) | **Online-only, 5 s tick** | Integer twelfths + in-session missed-tick catch-up. Passive save cadence 60 s → **~$1,550 nominal** crash exposure at cap + latency/failures (not a durability guarantee). |
| Category multipliers (D5) | Residential **1.0×** · Commercial **1.0×** · Industrial **1.0×** · Decorations **0.0×** | Rates below already encode category identity; multipliers are a live tuning knob. |
| `MAX_CITY_INCOME` (D5) | **$1,500 / min** (revised from $600 — see §3) | Per-plot hard cap; reached only above ~73% plot coverage with best-in-tier buildings. |
| `urban_workshop` unlock | **Level 3** (`progression.unlockedBlueprints`) | Grant-once milestone `unlock_workshop`; server-checked in `PlacementPlan` already. |

| Blueprint | Category | Footprint (cells) | Unlock | Cost | 50% Refund | Income / min | Payback | Income / cell / min | Area-based count `⌊576/cells⌋` *(estimate only)* | Cost at area bound | Income at area bound |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Courtyard Home | Residential | 5×4 = **20** | Start | **$250** | $125 | **$12** | 20.8 min | $0.60 | 28 (560 cells) | $7,000 | $336/min |
| Corner Studio | Commercial | 4×3 = **12** | Start | **$400** | $200 | **$25** | 16.0 min | $2.08 | 48 (576 cells) | $19,200 | $1,200/min |
| Urban Workshop | Industrial | 5×3 = **15** | Level 3 | **$900** | $450 | **$55** | 16.4 min | $3.67 | 38 (570 cells) | $34,200 | $2,090/min → **$1,500/min capped** |
| City Planter | Decorations | 1×1 = **1** | Start | **$50** | $25 | **$0** | — (cosmetic) | $0.00 | 576 → **64 (`maxCount` cap)** | $3,200 (at 64) | $0/min |

**Packing caveat (Friday #4):** `28 / 48 / 38` are pure **area-based upper estimates** `⌊576 / footprintCells⌋`, **not verified maximum placements**. Actual axis-aligned 5×4 / 4×3 / 5×3 rectangle packing (plus rotation, road/spawn clearances, and Paddock placement rules) has not been exhaustively solved or verified in Studio. Home/Studio/Workshop stay within `maxCount = 64` under these area bounds; Planter is explicitly capped at `maxCount = 64` ($3,200), not 576.

---

## 3. Why `MAX_CITY_INCOME` Should Be $1,500/min (Not $600/min)

A hard income cap that saturates early removes the core tycoon motivation to finish building the plot:

Counts and coverage below are **area-based estimates** from `count × footprintCells / 576`, not verified maximum packing layouts:

| Hard cap | Area-based Corner Studios to hit cap (% of 576 cells) | Area-based Urban Workshops to hit cap (% of 576 cells) | Effect |
| --- | --- | --- | --- |
| $600/min (initial placeholder) | 24 studios = 288 cells (**50%**) | 11 workshops = 165 cells (**28.6%**) | **Bad:** ~71% of plot area earns $0 marginal income for pure Industrial builds. |
| $1,200/min | 48 studios = 576 cells (**100%**, area bound `⌊576/12⌋`) | 22 workshops = 330 cells (**57.3%**) | Acceptable for Commercial, still caps Industrial just past half-plot area. |
| **$1,500/min (approved)** | 48 studios = $1,200/min (**never capped**, even at area bound) | 28 workshops = 420 cells (**72.9%**) | **Best:** Residential/Commercial never hit the cap; Industrial caps only near 3/4 area build-out. |

If Friday/owner prefer a **soft cap** instead: 100% up to $600/min, 25% marginal above $600/min up to a $1,200/min hard cap. Hard cap $1,500/min is simpler for players to read on the HUD ("City income: $1,485/min" → "$1,500/min CAP").

---

## 4. Integer-Exact 5-Second Accrual (Uses Phase 3A `fractionalCarry`)

60 s ÷ 5 s = **12 ticks per minute**. `economy.fractionalCarry` is validated server-side as an integer in **`0..11`** (Q3), so accrual needs zero floating-point state. `IncomeScheduler` also batches **missed in-session intervals** (`ticks = floor(accumulated / 5)`, Q3) into the same formula:

```text
total  = economy.fractionalCarry + cityIncomePerMinute * ticks  -- cityIncomePerMinute clamped to MAX_CITY_INCOME
payout = math.floor(total / 12)
economy.fractionalCarry = total % 12                            -- invariant: 0 .. 11
if payout > 0 then EconomyService.creditEarned(draft, payout, "income:tick", MAX_CASH) end
```

- Exact over any time window: every 12 ticks at constant rate pays precisely `cityIncomePerMinute` dollars.
- One `DataService.mutate` per earning player per due batch (skipped entirely for empty plots or full vaults).
- **Q1 save cadence:** `DataService.requestSave` is coalesced to **at most once per 60 s** per earning player (2 s debounce), strictly **after** commit — never inside `mutate`. Player build actions request saves immediately (same 2 s debounce).
- When a payout would exceed `MAX_CASH`, accrual **pauses cleanly**, holds `fractionalCarry`, consumes the full-vault ticks (no banking at cap), and resumes after the player spends down (no wrap, no negative cash).
- **P1 — Commit-gated tick consumption & retry:** elapsed ticks are subtracted from the scheduler's accumulator **only after `DataService.mutate` commits (`ok = true`)**. Rejected or thrown mutations keep every pending tick for retry with **zero income loss**, throttled by a **1 s retry cooldown** so persistent failures never hot-loop Heartbeat; per-player `pcall` isolation ensures one failure never halts the shared loop or other players.
- **P2 — Whole-tick boundary-rate semantics (placement / removal mid-interval):** each 5 s tick settles at the **committed `cityIncomePerMinute` inside the draft at settlement time** (no sub-tick pro-rating, preserving exact integer twelfths). Mid-interval `place` / `remove` / `move` never reset the sub-tick clock and never write `fractionalCarry`:
  - Placing before a boundary earns that whole tick at the new committed rate (no retroactive banking of earlier empty-plot time).
  - Removing before a boundary settles that tick at the reduced rate; at `$0/min`, ticks are consumed without `mutate` while prior `fractionalCarry` (`0..11`) is retained and paid out once positive income resumes.
  - Layout changes between a failed mutation and its retry settle all pending ticks at the committed retry-time rate.

---

## 5. Progression & XP — Anti-Farming Rule

**Critical rule:** **Never grant XP on `place`, `remove`, `undo`, or `redo`.** Under D2 Option A, `place → undo(place)` refunds 100% of cash at zero net cost; granting placement XP would let a player farm infinite XP for free.

**Proposed XP sources (all server-derived):**
1. **Earned income:** `+1 XP` per **$10** of `creditEarned` (persisted server-side remainder `economy.xpDollarCarry` in `0..9`). Refund `credit()`, Q2 starter top-up, and undo/redo deltas grant **0 XP**.
2. **Grant-once milestones** (stored in existing `progression.completedMilestones[id] = timestamp`):

| Milestone id | Condition (server-checked) | XP |
| --- | --- | --- |
| `first_building` | ≥ 1 simultaneous building in committed `cityLayout` | +25 |
| `three_buildings` | ≥ 3 simultaneous buildings in `cityLayout` | +25 |
| `first_studio` | First `corner_studio` present in `cityLayout` | +25 |
| `five_buildings` | ≥ 5 simultaneous buildings | +50 |
| `income_100` | City income ≥ $100/min | +75 |
| `unlock_workshop` | Reached Level 3 | +100 |
| `income_300` | City income ≥ $300/min | +150 |

*(Milestones are evaluated against committed layout/income state; undoing below a threshold never revokes or re-grants a milestone because `completedMilestones[id]` is already set.)*

**Level curve:** `xpRequired(L) = 100 × L` (L1→2: 100 XP; L2→3: 200 XP = **300 cumulative**; L3→4: 300 XP = **600 cumulative**; L4→5: 400 XP = **1,000 cumulative**). `progression.xpTotal` stores lifetime XP; `xp = xpTotal - cumulativeXPForLevel(level)`.

### Exact Early-Game Walkthrough (Friday #3 correction — simulated on the 5 s-tick grid, encoded in specs)

**Policy assumption:** open with 1 Corner Studio + 2 Courtyard Homes at `t = 0`, then buy the next building on the **first 5 s tick** where post-purchase cash is `>= $0` (no demolition, no rejoin, online continuous). Because placement grants **0 XP**, buying a building *reduces* cash on hand and *delays* XP from earned income — the earlier draft's "Level 2 at min 3–4" was arithmetically impossible (at $49/min = $4.9 XP/min, 75 → 100 XP needs **25 XP = $250 earned** = **5m06s+**).

| Time | Event | Cash after | City income | `xpTotal` (level, xp into level) | Milestones / unlocks granted at step |
| --- | --- | --- | --- | --- | --- |
| **0m00s** (0 s) | Place 1 Studio ($400) + 2 Homes (2×$250) | **$100** | **$49/min** | **75** (L1, 75/100) | `first_building` +25, `first_studio` +25, `three_buildings` +25 |
| **5m10s** (310 s) | 62nd tick: cumulative earned = $254 → +25 XP | **$354** | $49/min | **100** (**L2**, 0/200) | — (Level 2 reached) |
| **6m10s** (370 s) | Buy **2nd Studio** ($400) | **$2** | **$74/min** | **105** (L2, 5/200) | — |
| **11m35s** (695 s) | Buy **3rd Studio** ($400) | **$3** | **$99/min** | **195** (L2, 95/200) | `five_buildings` +50 |
| **15m40s** (940 s) | Buy **4th Studio** ($400) → crosses $100/min | **$7** | **$124/min** | **410** (**L3**, 110/300) | `income_100` +75 → 310 XP (**L3**) → unlocks `urban_workshop` + `unlock_workshop` +100 |
| **22m55s** (1,375 s) | Buy **1st Urban Workshop** ($900) | **$6** | **$179/min** | **500** (L3, 200/300) | — |

*(Before `income_100` fires at 15m40s, earned-income XP carry is 3 dollars: 25 + 90 = 115 earned XP milestones+income; exact totals above include persisted `xpDollarCarry` across all ticks.)*

**Extended pacing (same greedy policy: 3 Studios → alternate Workshop / Studio as affordable):**
- **30m00s:** 9 buildings (130 cells), **$259/min**, cash **$117**, gross earned **$3,417**, **641 XP (Level 4)**; `income_300` not yet reached.
- **60m00s:** 26 buildings (358 cells), **$924/min**, cash **$8,042**, gross earned **$22,142**, **2,664 XP (Level 7)**.
- **Full plot build-out ($19.2k–$34.2k at area bounds):** ~1.5–2.5 hours of active play (at 60m total lifetime cash generated is `$1,000 + $22,142 = $23,142` and rising at `$924/min`). Phase 4 tiers/upgrades (`maxTier` currently 1) add longer-term sinks.

---

## 6. One-Shot Owner Decision Ballot (D3–D10)

D1 and D2 (Option A) are **already approved and implemented in Phase 3A**. D7's degraded-arrival queue is **already implemented in Milestone 1**. Reply "Approve all recommendations" or list overrides by `#`.

| # | Decision | Approved value | Owner call |
| --- | --- | --- | --- |
| D3 | Demolition refund | **50%, floored** (`floor(cost * 0.5)`) | ✅ Provisionally approved 2026-12-05 |
| D4 | Offline income | **Online-only** (5 s integer-exact tick; defer offline to Phase 4) | ✅ Provisionally approved 2026-12-05 |
| D5 | Income model | **Per-building `incomePerMinute` × category multiplier (1.0×/1.0×/1.0×/0×), hard cap `MAX_CITY_INCOME = $1,500/min`** | ✅ Provisionally approved 2026-12-05 |
| D6 | Currency & starting cash | **Integers; `STARTING_CASH = $1,000`; `MAX_CASH = $999,999,999`** | ✅ Provisionally approved 2026-12-05 |
| D7 | Plot ceiling | **Keep 8 plots + M1 degraded-arrival queue** (already built) | ✅ Provisionally approved 2026-12-05 |
| D8 | Vehicles | **Defer to Phase 4** | ✅ Provisionally approved 2026-12-05 |
| D9 | Robux monetisation | **Out of scope for Phase 3** (`processedReceipts` stays inert) | ✅ Provisionally approved 2026-12-05 |
| D10 | Protocol tag | **Bump `0.4.0-phase2.1` → `0.5.0-phase3` ONLY at actual economy activation** (after Studio + live DataStore acceptance) | ✅ Provisionally approved 2026-12-05 (deferred to activation) |
| — | Blueprint prices/rates (§2) & XP curve (§5) | **Adopt §2 + §5** (packing labeled area-based estimates; walkthrough corrected) | ✅ Provisionally approved 2026-12-05 |

*Condition on all approvals: production stays disabled (`PRODUCTION_ACTIVATED = false`) until real Studio playtests + live DataStore acceptance pass and the owner explicitly authorizes activation/merge.*

### Tuning Questions Q1–Q3 — Resolved (2026-12-05)
- **Q1 (Save cadence for passive income) — APPROVED with corrected exposure:** player build actions call `requestSave` (2 s debounce); passive income requests a save **at most once per 60 s** per earning player (plus 300 s autosave + `EndSession`). **Corrected exposure arithmetic (Friday #2):** at `MAX_CITY_INCOME = $1,500/min = $25/s`, a 60 s cadence plus the 2 s debounce puts **~$1,550 nominal** (`62 s × $25/s`) of earned income at risk in a crash window, **plus DataStore write latency, throttling, or outages** (up to the 300 s autosave cycle or worse if saves fail). This is **best-effort loss reduction, NOT a strict durability guarantee**. Money and layout still commit/revert together in the same profile.
- **Q2 (Existing v2 testers) — APPROVED:** one-time top-up to `max(existingCash, $1,000)` guarded by `completedMilestones.starter_grant` on join once activated. Non-earned credit: `0 XP`, no `lifetimeCashEarned`; replay can never raise a balance above `$1,000`.
- **Q3 (`fractionalCarry` + catch-up) — APPROVED:** `economy.fractionalCarry` validated **`0..11`** (self-healed `% 12` on legacy v2 load), `economy.xpDollarCarry` validated **`0..9`**, and `IncomeScheduler` catches up missed in-session 5 s intervals in a single batched `mutate`.
