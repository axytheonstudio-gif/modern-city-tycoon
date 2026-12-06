# AXYTHEON — MODERN CITY TYCOON
## Phase 3 Architecture Proposal & Decision Record

**Status:** **D1–D10 + Q1–Q3 APPROVED (D3–D10 provisionally, 2026-12-05)** after Friday engineering review. Phase 3A (`docs/PHASE_3A_COMPLETION_REPORT.md`) and Phase 3B (`docs/PHASE_3B_COMPLETION_REPORT.md`, `943c815`, 152/152 specs & push/PR CI green, including Friday final-review P1/P2 fixes) are implemented with all Friday corrections. **Production economy remains disabled** (`EconomyBalance.PRODUCTION_ACTIVATED = false`, `economyEnabled = false`, catalog `cost = nil`, protocol `0.4.0-phase2.1`) pending real Studio + live DataStore acceptance and explicit owner activation/merge authorization.
**Baseline:** `arena/30408ded-modern-city-tycoon` @ `609dc83db99a65e551405eb4dcaf67c5b70737f8`
**Supersedes:** §4 and §11 of `docs/PHASE_3_PLANNING_REPORT.md` (module table and decision list), which were too thin to approve against
**Verification:** direct static inspection of the baseline. No Studio, mobile, multi-client, or live-DataStore testing was performed and none is claimed.

---

## 0. Two Corrections to the Planning Report

Reviewing the code against the earlier report surfaced two claims that were imprecise. Both make the plan **safer**, but they change what you are approving.

### C1 — `mutate` is atomic but *not* immediately durable (this matters)

The report said a failed mutation "cannot corrupt saved state." That is true but incomplete. `DataService.mutate` validates the draft and assigns `session.rawProfile.Data = draft`. It does **not** write to the DataStore:

- **Update (Phase 3A/3B):** `DataService.requestSave(player)` now schedules a coalesced (2 s debounce) `Profile:Save()` **strictly after commit** — after economic player actions, after the Q2 starter grant, and at most once per **60 s** per earning player for passive income (Q1).
- ProfileStore also autosaves on a **300-second** cycle (`AUTO_SAVE_PERIOD = 300`), and `EndSession()` on player leave performs the final write.
- **No strict durability guarantee (Friday #2):** at `$1,500/min = $25/s`, 60 s + 2 s debounce leaves **~$1,550 nominal** passive income unsaved in a crash window, plus DataStore latency/throttling/outage exposure (up to 300 s or more if writes fail).

So `mutate` is **atomic in memory** and **best-effort eventually durable** — never claimed strictly durable.

**Why this is good news for the economy:** money and layout live in the *same* profile table and are written in the *same* `mutate` call. A crash inside the window reverts **both together**. You cannot end up having paid for a building you do not own, or owning a building you did not pay for. The invariant is structural, not something the economy layer has to defend.

**The one place it bites:** income accrual that is *derived from a stored timestamp* must never be able to pay twice. It cannot, for the same reason — the credit and the timestamp revert together, so recomputation is idempotent by construction. See §5.

### C2 — v3 may not need a migration function at all

The report said Phase 3B "requires schema v3" with a v2→v3 migration. More precisely:

- `ProfileSchema.reconcile` runs `deepReconcileTable`, which **backfills any missing key from `DEFAULT_TEMPLATE`** recursively.
- `ProfileSchema.validate` checks required keys but **does not reject unknown keys**.

So adding new top-level fields is handled automatically on load. A version bump is still advisable as a discipline signal, but **no bespoke migration step is required for additive fields**. Phase 3B kept schema **v2**: `reconcile` backfills `economy.xpDollarCarry = 0` and self-heals legacy out-of-range carries (`% 12`, `% 10`) so tightening `fractionalCarry` to `0..11` never rejects an older v2 record.

---

## 1. Architectural Principles (derived from the code, not invented)

These are constraints the existing system already enforces. The economy must slot into them, not around them.

| # | Principle | Enforced by |
| --- | --- | --- |
| P1 | **One authoritative write path.** All profile mutation goes through `DataService.mutate`. | `DataService` is the only holder of `sessions` |
| P2 | **Copy → mutate → validate whole schema → commit.** | `mutate` lines 161–176 |
| P3 | **The mutate callback must never yield.** | Documented at top of `BuildingTransactions` |
| P4 | **Clients send intent, never value.** No prices, balances, or ownership flags on the wire. | `Contract` SECURITY INVARIANTS header |
| P5 | **Every C2S endpoint declares validators and a finite rate limit.** | Asserted in `Contract.validateSpec` |
| P6 | **ServerToClient RemoteFunctions are forbidden.** | `Contract.validateSpec` assertion |
| P7 | **Staged world changes roll back with the profile commit.** | `BuildingTransactions` stage/attach/rollback |
| P8 | **History is session-scoped and bounded at 16.** | `BuildHistory.MAX_DEPTH` |

The critical consequence of P1+P2+P7: **there is exactly one atomic commit point in the system.** The economy must place its value change *inside* that commit, not beside it.

---

## 2. Proposed Module Architecture

### 2.1 Why not a separate "buy" endpoint or a wallet microservice

The tempting design is a `PurchaseBuilding` endpoint that debits then calls `place`. It is wrong here: it creates **two** commit points, so a failure between them either debits without placing or places without debiting. The existing coordinator already solves this shape with stage/commit/rollback. The economy must join that path, not precede it.

### 2.2 Module map (Phase 3B)

```
src/shared/Economy/
  EconomyRules.luau        pure. priceOf(), refundOf(), incomeRates(), clamp helpers.
                           No state, no game:GetService. 100% table-testable.
  EconomyIntent.luau       pure. Declares the closed set of economic intents and
                           validates intent shape. Intents carry NO prices.

src/server/Services/
  EconomyService.luau      the ONLY writer of wallet.cash. Exposes debit/credit
                           as *functions taking a draft*, called inside mutate.
                           Holds the ledger append. No endpoints of its own.
  IncomeScheduler.luau     one shared tick for all players. Reads committed
                           profiles, accrues inside mutate.
  ProgressionService.luau  derives xp/level/milestones from committed events.
```

### 2.3 The key design decision: the economy is a *library inside* the transaction, not a service beside it

`EconomyService` deliberately exposes **no network endpoints**. Its functions operate on a `draft` table that already belongs to a `DataService.mutate` call:

```lua
-- Draft-scoped mutators. These never commit and never yield.
function EconomyService.debit(draft, amount, reason): (boolean, string?)
function EconomyService.credit(draft, amount, reason): (boolean, string?)
```

If `debit` fails, the *caller* raises an error inside the already-`pcall`ed mutator, which aborts the commit. The existing machinery does the rest:

```lua
return data.mutate(player, function(draft)
    local paid, payErr = EconomyService.debit(draft, price, "place:" .. id)
    if not paid then error(payErr) end            -- aborts commit, nothing written
    table.insert(draft.cityLayout.pieces, fresh)  -- existing Phase 2 path, unchanged
    attachModelOrThrow(model)
end)
```

That is the entire integration. Value and layout commit or fail **together**, by construction.

### 2.4 Why this preserves Phase 2.1 untouched

`BuildingTransactions` already wraps its mutation body in `pcall` and rolls back the staged model on any failure (`destroyModel`, then `quarantinedPlots` if cleanup also fails). Adding a `debit` at the top of that body means every existing guarantee — ownership re-check, `PlacementPlan` re-derivation, attach-must-succeed — applies to the economic path for free. The 100 existing specs keep exercising the same code with `economyEnabled = false`.

---

## 3. Data Model — Exact Schema Deltas

### 3.1 Additive, validated fields

```lua
-- ProfileSchema, DEFAULT_TEMPLATE additions
wallet = {
    cash                = 0,
    lifetimeCashEarned  = 0,
    -- NEW
    ledger              = {},          -- bounded array, cap 100
}

economy = {                            -- NEW top-level table
    fractionalCarry = 0,               -- reserved; 0 while rates are integer
}

progression = {
    level                 = 1,
    xp                    = 0,
    unlockedBlueprints    = { courtyard_home = true, corner_studio = true, planter = true },
    completedMilestones   = {},
    xpTotal               = 0,         -- NEW, monotonic, survives level resets
}

-- Blueprint definition additions (BlueprintCatalog)
incomePerMinute: number?,              -- nil = produces nothing (decorations)
```

### 3.2 Required validator additions

`validate` must gain checks **before** any field is written, or `mutate` will reject every draft. For each:

| Field | Validator | Reason |
| --- | --- | --- |
| `wallet.ledger` | contiguous array, `# <= 100` | same pattern as `processedReceipts` |
| ledger entries | `boundedString` reason, `safeInteger` amount, `safeInteger` timestamp | no arbitrary tables into Profile |
| `economy.fractionalCarry` | `safeInteger(0, …)` | prevents NaN/float drift |
| `progression.xpTotal` | `safeInteger(0, …)`, monotonic | monotonicity checked at the write site, not in `validate` |
| `incomePerMinute` | `whole(0, MAX_INCOME)` in `Catalog.validate` | blueprint data must stay validated |

**Note the trap:** because `validate` ignores unknown keys, a *typo'd* field name silently persists and is never validated. Every new field must be added to `DEFAULT_TEMPLATE` **and** its validator block in the same commit, or it ships unvalidated.

### 3.3 History entry extension

```lua
-- BuildHistory entry, additive
cashDelta: number?,   -- nil/0 for non-economic ops; negative = spent, positive = received
```

This is the change that resolves D2/D3 (§8). It is a single optional field on an existing record.

---

## 4. The Transaction Protocol

### 4.1 Place with purchase

```
Client                          Server
  |  PlaceBuilding(id,x,z,r)       |
  |------------------------------->|  1. rateLimit + validateArgs   (existing)
  |                                |  2. busy guard, ownership, quarantine  (existing)
  |                                |  3. PlacementPlan.plan  -> candidate   (existing)
  |                                |  4. EconomyRules.priceOf(def)  <- SERVER derives price
  |                                |  5. wallet.cash < price ?  -> reject "insufficient_funds"
  |                                |     (early reject: no model staged, no mutate)
  |                                |  6. renderer:prepare  -> staged model   (existing)
  |                                |  7. data.mutate {                        <- ONE commit
  |                                |        debit(price)                      (new)
  |                                |        re-check ownership/layout         (existing)
  |                                |        insert piece, nextUid             (existing)
  |                                |        attachModelOrThrow                 (existing)
  |                                |     }
  |                                |  8. on failure: destroy staged, maybe quarantine (existing)
  |  { ok, record, history, wallet }|
  |<-------------------------------|  9. result carries post-commit wallet
```

Steps 1–3, 6, 8 are **unchanged Phase 2/2.1 code**. Step 4–5 and the `debit` in step 7 are the only additions.

### 4.2 The invariant

> **Value moved and layout changed are committed in the same `mutate` call, or neither is.**

Everything else in this document follows from that sentence.

### 4.3 Result contract change

The operation result must carry the authoritative post-commit `wallet`, or the HUD will show a stale balance. `place`, `remove`, `move`, `undo`, `redo` all gain `wallet` in their success value. `toClientSnapshot` already includes `wallet`, so no *new* endpoint is needed to display balance — only a fresher value.

---

## 5. Durability and Crash Semantics

This is the section the earlier report lacked, and the one I would want reviewed hardest.

### 5.1 What actually happens on crash

| Event | Consequence |
| --- | --- |
| Crash before `mutate` returns | Nothing written. No spend, no building. Correct. |
| Crash after `mutate`, before autosave | **Both** spend and building revert. Correct. |
| Crash during autosave | ProfileStore's `UpdateAsync` is atomic server-side. Old or new, never torn. |

Because wallet and layout are in one table, **there is no partial economic state to defend against.** This is a real architectural asset and worth protecting deliberately.

### 5.2 The accrual idempotency property

If income is accrued as `delta = now - economy.lastAccrualAt` and both the cash credit and the timestamp update land in the same `mutate`:

- Crash after commit but before autosave → both revert → the next tick recomputes from the *old* timestamp and pays the same amount.
- **No double-pay, no lost pay.** The computation is idempotent with respect to the persisted boundary.

This is only true if the timestamp and the credit commit together. It is **not** true if the timestamp is stored outside the profile (e.g. in an `attributes` field or a separate DataStore) — which is a reason to keep it in `Profile.Data`.

### 5.3 Where the 300 s window actually hurts

Accrual that *is* lost is at most one autosave period of income. With modest rates this is acceptable and standard. It becomes a problem if rates are high enough that 300 s of income is a meaningful sum.

**Recommendation:** add `DataService.requestSave(player)` — a deferred, non-yielding save request that `task.spawn`s the actual `:Save()`, because `:Save()` cannot be called inside `mutate` (P3). Call it after economic commits above a threshold. This is a *small* addition and keeps the hot path clean.

**Do not** call `:Save()` synchronously inside the mutation. That would violate P3 and stall the whole commit.

---

## 6. Network Surface

**No new ClientToServer endpoints are strictly required.** Purchases ride on the existing `PlaceBuilding` / `RemoveBuilding`. This is a deliberately small surface and the main reason the design is safe.

| Change | Type | Detail |
| --- | --- | --- |
| `PlaceBuilding` | modified behaviour | Now debits on success. Validators/rate limit **unchanged** (`capacity = 3`, `refill = 1`). |
| `RemoveBuilding` | modified behaviour | Now refunds per rule. Validators/rate limit unchanged. |
| `MoveBuilding` | behaviour | Free unless a move cost is approved. |
| `UndoBuildingAction` / `RedoBuildingAction` | behaviour | Apply inverse `cashDelta`. Rate limits unchanged. |
| all five | result shape | Success value gains `wallet`. |
| `Contract.PROTOCOL_VERSION` | bump | `0.4.0-phase2.1` → `0.5.0-phase3` (D10) |

**Optional, deferrable:** a read-only `GetEconomyState` RemoteFunction if the HUD needs income rates without a full profile push. I recommend **not** adding it in 3B — the profile snapshot already carries `wallet`, and every new endpoint is new attack surface.

---

## 7. Concurrency and Failure Matrix

| Scenario | Behaviour | Defended by |
| --- | --- | --- |
| Double-tap buy on mobile | Second call hits `busy[player]` → `busy` | existing `busy` guard |
| Two clicks in the same frame | Same | Lua single-threaded + `mutate` non-yielding |
| Debit succeeds, model attach throws | Attach error aborts `mutate`; model destroyed; **no debit persisted** | `attachModelOrThrow` + `pcall` |
| Debit succeeds, ownership changed mid-flight | `ownership_changed` aborts; no debit | existing re-checks |
| Remove refunds, then undo | Undo applies `-cashDelta`, clawing the refund back | mirrored delta (§8 D2) |
| History entry evicted, then remove | Refund is final; removal is no longer undoable | `MAX_DEPTH = 16` |
| Player leaves mid-transaction | `ProfileReleasing` → `manager:stop`; `mutate` rejects `profile_not_active` | existing lifecycle |
| Income tick during a purchase | Different `mutate` calls; the second sees the first's committed draft | atomic commit |
| Client claims free placement | Price never crosses the wire; server derives from `EconomyRules` | P4 |
| Negative / NaN / float cash | `nonNegativeSafeInt` rejects the whole draft | existing validator |

---

## 8. The Ten Decisions

Each is stated with what it actually controls, the options, my recommendation, and what changes if you choose otherwise. **None is assumed in the codebase.**

---

### D1 — Is this document the "approved transaction design"? — ✅ APPROVED (2026-12-05)

**Controls:** whether Phase 3B may start at all. Your constraint forbids activating currency without an approved transaction design.

**What approval means concretely:** §2.3 (economy as draft-scoped library inside `mutate`), §4.1 (single commit point), §4.2 (the invariant), and §7 (the failure matrix) are accepted as the contract.

**Recommendation:** approve, with the invariant in §4.2 as the acceptance criterion.

**If deferred:** 3B cannot start. 3A proceeds regardless.

---

### D2 — How do undo/redo interact with money? — ✅ APPROVED: Option A (2026-12-05)

**Controls:** the single largest exploit surface. This is where my earlier report was wrong, and I want to flag it explicitly.

The earlier report recommended "purchases are non-undoable; undo covers layout only." On analysis that is **unsafe** if removal refunds:

> place (−100) → remove (+50 refund) → **undo of remove** restores the building at no cost → remove again (+50) → **repeat**. Value is minted from nothing.

There are two coherent models. Only one preserves Phase 2.1 intact.

| Option | Rule | Verdict |
| --- | --- | --- |
| **A. Mirrored deltas** | Every history entry stores `cashDelta`. Undo applies `−cashDelta`; redo applies `+cashDelta`. | **Recommended.** Value is conserved on every path. Undo/redo behaviour from Phase 2.1 is *completely unchanged*; it simply becomes economically aware. |
| B. Layout-only undo | Undo never touches money. | Requires removal to be non-undoable → **deletes a Phase 2.1 feature** and violates "preserve completed functionality." |
| C. No economic removal | Buildings can't be removed once bought. | Unacceptable UX; also breaks 2.1. |

**Recommendation: Option A.** Every path conserves value by construction. Round-trips (place → undo, remove → undo) are exactly value-neutral. The bounded 16-deep history means an evicted entry's delta is final, which is consistent.

**If you choose B:** Phase 2.1's undo-of-removal must be removed, and you must confirm that accepting feature regression.

---

### D3 — Refund policy on removal

**Controls:** whether demolition is a money sink or a money printer, and the pace of city churn.

| Option | Consequence |
| --- | --- |
| 0 % | Buildings are permanent commitments. Harsh; punishes early mistakes. |
| **50 %** | **Recommended.** Meaningful cost to demolish; forgiving enough to experiment. |
| 100 % | Demolition is free; players freely rebuild. No sink at all. |

**Recommendation: 50 %, expressed as a named constant in `EconomyRules`** (`REFUND_RATIO = 0.5`), rounded **down** to an integer so rounding can never mint a unit.

**Note:** with D2 Option A, a 100 % refund is *not* an exploit (undo claws it back) — it is only a balance choice. The exploit risk in D3 is low; the balance risk is high.

**If you want zero refunds:** set `REFUND_RATIO = 0`. No other change.

---

### D4 — Does passive income accrue while offline?

**Controls:** whether `lastAccrualAt` is trusted across sessions, and whether an offline ceiling is needed.

| Option | Consequence |
| --- | --- |
| **Online only** | **Recommended.** Accrual only while the profile is loaded. No offline field, no ceiling, no "welcome back" payout. Simplest and safest. |
| Offline with ceiling | More generous; needs `MAX_OFFLINE_SECONDS`, a rejoin payout path, and a UI to explain it. Materially more work and more surface. |
| Offline uncapped | **Reject.** Unbounded value creation from wall-clock time; trivially exploited and impossible to balance. |

**Recommendation: online only for Phase 3B.** Offline income is a strong Phase 4 feature *once* the economy is proven; it is not needed to validate the spine.

**If you want offline:** add `MAX_OFFLINE_SECONDS` (recommend ≤ 8 h) and a payout clamp, and expect one extra milestone.

---

### D5 — Income model shape

**Controls:** `EconomyRules` and the accrual loop's cost.

| Option | Consequence |
| --- | --- |
| **Per-building × category multiplier** | **Recommended.** `Blueprint.incomePerMinute` × a multiplier from the existing `category` field (`Residential` / `Commercial` / `Industrial` / `Decorations`). Uses data already in the catalog. |
| Per-building flat | Simple; no category identity. Wastes the `category` field. |
| Aggregate per city | Cheapest loop, but players can't see which building earns what — bad for a tycoon. |

**Recommendation: per-building × category multiplier.** Decorations (`incomePerMinute = nil`) produce nothing, giving the multiplier real meaning.

**Clamp:** total city income must be capped (`MAX_CITY_INCOME`) so a 64-piece plot can't produce an unbounded rate.

---

### D6 — Currency granularity and starting balance

**Controls:** validator bounds and early-game pacing.

- **Granularity is not really open:** `nonNegativeSafeInt` already forces integers. **Recommend: integer cash.**
- **Starting balance** is a balance question, not an architecture one. It does not block 3B; it can be a constant tuned in a balance pass.
- **Recommend:** integers, a named `STARTING_CASH` constant, and an explicit `MAX_CASH` bound so `safeInteger` has an upper limit rather than `math.huge`.

**If you want sub-unit precision:** every integer assumption in `validate`, the ledger, and the refund rounding changes. Strongly discouraged.

---

### D7 — Is the 8-plot ceiling acceptable for Phase 3? — Implemented in Milestone 1 (awaiting sign-off)

**Controls:** whether 3A ships degraded-arrival or a larger world.

| Option | Consequence |
| --- | --- |
| **Keep 8 + degraded arrival** | **Recommended.** Preserves the world budget and streaming cost; ninth player gets hub access plus a clear explanation instead of a hard failure. |
| Raise to 16–24 | Doubles world geometry and replication; needs new avenue rings; must be performance-tested. |
| Hard deny ninth player | Worst UX. |

**Recommendation: keep 8, add degraded arrival.** The economy does not depend on plot count, so this does not block 3B — it can proceed in parallel or be deferred.

---

### D8 — Are vehicles confirmed deferred to Phase 4?

**Recommendation: yes, defer.**

Rationale: a dealership cannot sell anything without a currency; `VehiclePhysicsGuard` has never run against a real vehicle; vehicle network ownership plus streaming is the highest-risk surface in the codebase. Shipping it before the economy is proven means shipping two unproven systems at once.

**If you want vehicles in Phase 3:** 3B and 3C must be sequential, not parallel, and Phase 3 grows to roughly double. I would advise against it.

---

### D9 — Is Robux monetisation in scope?

**Recommendation: no — not in Phase 3.**

`processedReceipts` (cap 200) exists and is validated, so the slot is ready. But `ProcessReceipt` is a **grant-once, must-never-fail** path with real financial consequences, and it would be built on an economy that has never run a live session. It also pulls in MarketplaceService policy compliance, which is out of scope for a planning phase.

**If you want it later:** it is a clean Phase 4 item precisely because `processedReceipts` is already designed for it.

---

### D10 — Does Phase 3 bump the protocol tag?

**Recommendation: yes — `0.4.0-phase2.1` → `0.5.0-phase3`.**

The result shape of five existing endpoints changes (added `wallet`). That is a contract change and should be visible. `protocol_version.spec.luau` asserts the string, so the bump is a one-line test change and keeps client/server skew detectable.

---

## 9. What This Proposal Does Not Do

- Does **not** add any dependency. Everything is expressible with `Trove`, `Signal`, `TableUtil`, `t`, `Vide`.
- Does **not** change the authority model, the rate-limit model, or any validator policy.
- Does **not** add a new ClientToServer endpoint to the hot path.
- Does **not** touch `BuildingHistory` semantics — only adds an optional field to entries.
- Does **not** claim any of it works. Every item above is unexecuted design.

---

## 10. Review Checklist

D1–D10 and Q1–Q3 were approved by the owner on 2026-12-05 following Friday's review (`docs/PHASE_3_BALANCE_SHEET_DRAFT.md` §6), subject to Friday's five corrections (landed in `docs/PHASE_3B_COMPLETION_REPORT.md`) and Studio + live DataStore acceptance before activation.

| # | Decision | Approved value | Owner call |
| --- | --- | --- | --- |
| D1 | Approve this as the transaction design | **Approve** | ✅ **Approved 2026-12-05** (shipped 3A) |
| D2 | Undo/redo ↔ money | **A — mirrored `cashDelta`** | ✅ **Approved Option A 2026-12-05** (shipped 3A) |
| D3 | Refund ratio | **50 %, rounded down** | ✅ **Provisionally approved 2026-12-05** (3B gated off) |
| D4 | Offline income | **Online only (5 s integer-exact tick + missed-tick catch-up)** | ✅ **Provisionally approved 2026-12-05** (3B gated off) |
| D5 | Income model | **Per-building × category; `MAX_CITY_INCOME = $1,500/min`** | ✅ **Provisionally approved 2026-12-05** (3B gated off) |
| D6 | Currency | **Integer; `STARTING_CASH = $1,000` (Q2 grant-once top-up); `MAX_CASH = $999,999,999`** | ✅ **Provisionally approved 2026-12-05** (3B gated off) |
| D7 | 8-plot ceiling | **Keep 8 + degraded arrival** (built in M1) | ✅ **Provisionally approved 2026-12-05** |
| D8 | Vehicles | **Defer to Phase 4** | ✅ **Provisionally approved 2026-12-05** |
| D9 | Robux monetisation | **Not in Phase 3** | ✅ **Provisionally approved 2026-12-05** |
| D10 | Protocol bump | **Yes → `0.5.0-phase3` ONLY at actual activation** | ✅ **Provisionally approved 2026-12-05 — deferred to activation** |

Phase 3B is implemented behind `EconomyBalance.PRODUCTION_ACTIVATED = false`. Activation, D10 protocol bump, merging PR #2 / un-drafting & merging PR #5, and publishing all remain **blocked** on Studio + live DataStore acceptance and explicit owner authorization. Nothing has been merged to `main` or published to Roblox.
