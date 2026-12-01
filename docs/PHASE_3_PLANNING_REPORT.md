# AXYTHEON — MODERN CITY TYCOON
## Phase 3: Product Roadmap & Technical Planning Report

**Status:** Planning only — no implementation authorised
**Baseline inspected:** `arena/30408ded-modern-city-tycoon` @ `609dc83db99a65e551405eb4dcaf67c5b70737f8`
**Date of inspection:** 2026-11-30
**Verification method:** direct static inspection of the repository at the baseline commit, plus GitHub API checks of CI and pull-request state. **No Roblox Studio, physical mobile, multi-client, or live DataStore testing was performed for this report, and none is claimed.**

---

## 1. Current Architecture and Project-Status Assessment

### 1.1 Verified baseline

| Claim | Verified? | Evidence |
| --- | --- | --- |
| Phase 2.1 merged into Phase 2 branch | **Yes** | PR #3 `MERGED` at 2026-11-30T15:25:10Z, merge commit `609dc83` |
| Baseline commit is `609dc83` | **Yes** | `git ls-remote` on `arena/30408ded-modern-city-tycoon` |
| PR #2 still open, targeting `main` | **Yes** | `gh pr view 2` → `OPEN`, base `main` |
| Latest integration CI successful | **Yes** | Run `46450116156`, all 10 gates green |
| 100 automated tests pass | **Yes** | CI annotation: `Automated Specs Summary: 100 passed, 0 failed` |
| Merged content equals the reviewed branch | **Yes** | `git diff 4ae0afb 609dc83` → empty |

`609dc83` is a merge commit; its tree is byte-identical to the reviewed Phase 2.1 head. There is no drift between what was tested and what was merged.

### 1.2 Architecture as built

**Layering.** A strict client/server split with shared pure modules. The server owns all authoritative state; the client renders and requests.

```
src/shared/    pure, deterministic, both realms
  Buildings/   BlueprintCatalog, PlacementPlan, MovePlan, BuildHistory, BuildingInfo, BuildingModels
  Data/        ProfileSchema (schema v2), ProfileMigrations
  Net/         Contract (endpoint registry), Validators, RateLimiter
  Plots/       PlotTypes
  World/       CityWorldConfig
  Core/        Types
src/server/    authority
  Core/        ServiceRegistry (priority-ordered Init/Start, reverse teardown)
  Net/         ServerNet (dispatch + validation + rate limiting)
  Security/    VehiclePhysicsGuard
  Services/    DataService, PlotService, BuildingService, BuildingTransactions
  World/       CityWorldBuilder, BuildingRenderer
  Vendor/      ProfileStore v1.0.3 (Apache-2.0, unmodified)
src/client/    presentation
  Controllers/ PlotController, BuildingController
  UI/          PlotHud, BuildingHud, Theme (Vide)
  Net/         ClientNet
```

**Network surface.** 14 declared endpoints, every ClientToServer endpoint carrying mandatory `argValidators` and a finite rate-limit policy, asserted at module load by `Contract.validateDefinitions`. ServerToClient RemoteFunctions are structurally forbidden. Protocol tag `0.4.0-phase2.1`.

**Persistence.** ProfileStore with session locking, schema v2, `processedReceipts` (cap 200) reserved for future purchases, `ProfileStore.Mock` fallback under Studio when DataStore access is unavailable. `DataService.mutate` copies the profile, runs a mutator, re-validates the whole schema, and only then commits — a failed mutation cannot corrupt saved state.

**World.** Downtown hub plus eight 96×96 plots (24×24 cells at a 4-stud Paddock grid), two per arterial avenue, with avenues sized for future outer rings. `StreamingEnabled` is on; `LoadStringEnabled` and `HttpEnabled` are off.

**Quality gates.** Foundation/licence verification, Rokit, Wally, StyLua, Selene, Lune specs, dual Rojo builds (including an isolated A-Chassis sandbox), and `luau-lsp` analysis.

### 1.3 What actually exists versus what the schema anticipates

This distinction drives the whole plan. The Phase 2 schema is **ahead of** the gameplay.

| Schema field | Populated? | Ever mutated by gameplay? |
| --- | --- | --- |
| `wallet.cash`, `lifetimeCashEarned` | default `0` | **No** — no write site exists outside validation |
| `progression.level`, `xp`, `completedMilestones` | defaults | **No** — stored, never awarded |
| `progression.unlockedBlueprints` | defaults | **Only** via tests; `urban_workshop` never becomes unlockable in play |
| `garage.ownedVehicles` | default `{}` | **No** — zero vehicle/garage endpoints |
| `processedReceipts` | default `{}` | **No** — no `MarketplaceService` code at all |
| `cityLayout.pieces` | **Yes** | Yes — place / remove / move / undo / redo |

So the project has a **complete, hardened building-placement core** with an **entirely inert economy and progression layer**. `BuildingTransactions` explicitly refuses any blueprint with a configured `cost`, returning `economy_unavailable` — the economy is not merely off, it is actively guarded against accidental activation.

### 1.4 Hard limitations confirmed in the code

1. **Eight-plot ceiling.** `PlotTypes.MAX_PLOTS = 8`. A ninth concurrent player joining the same server receives `no_plots_available`. There is no overflow behaviour, queue, or secondary instance strategy.
2. **No server tick loop.** The only `Heartbeat` consumer is `VehiclePhysicsGuard`. No passive-income scheduler exists.
3. **No vehicle gameplay.** `VehiclePhysicsGuard` is a complete, tested anti-exploit skeleton (network-ownership revocation, kinematic validation, strike accumulation, despawn) with **nothing to guard** — no spawn path, no dealership, no garage endpoint. `A-Chassis` is vendored and isolated outside `default.project.json`; the hub contains a "Vehicles Coming Soon" placeholder.
4. **No social surface beyond visits.** Access modes (`PUBLIC`/`FRIENDS_ONLY`/`PRIVATE`) and `RequestVisitPlot` exist; there is no trade, gifting, party, leaderboard, or chat integration.
5. **Economy deliberately blocked.** No `ProcessReceipt`, no `PromptPurchase`, no currency writes.
6. **Documentation drift.** `README.md` still says *"Phase 0 Foundation Complete (Awaiting Phase 1 Authorization)"* — three phases stale. This is a real risk for onboarding and release readiness.

### 1.5 Outstanding acceptance debt (carried, unresolved)

No interactive Studio session, no physical-device test, no multi-client test, and no live-DataStore test has ever been recorded for Phase 1, 2, or 2.1. The suite proves logic, not behaviour. Specific unverified assumptions already documented: that `Instance:Destroy()` on a detached model behaves as the fake renderer assumes; that 48 px controls are comfortable on real handsets; that the owned-building card scrolls without clipping; that long sessions stay flat in memory in the live client.

**This debt compounds.** Every phase adds surface that will need validating at once. Plan 3A addresses it first for that reason.

---

## 2. Three Candidate Phase 3 Directions

Each direction was scored against the locked design constraints (hybrid economy; hybrid progression across levels, net wealth and city milestones; full PC/mobile/tablet parity; premium 3D visual direction; individual cities in shared social space) and against the dependency graph below.

### 2.1 Dependency analysis

```
                    ┌─────────────────────────────────────────┐
                    │ A. Release-readiness / scalability      │  ← no blockers
                    │    (8-plot cap, Studio acceptance,      │
                    │     README/docs, telemetry)             │
                    └─────────────────────────────────────────┘
                                    │
                    ┌───────────────┴───────────────┐
                    ▼                               ▼
      ┌──────────────────────────┐    ┌──────────────────────────┐
      │ B. Economy spine         │    │ C. Vehicles + mobility   │
      │ wallet → transactions →  │    │ needs: garage persistence│
      │ income → sinks           │    │ (exists), spawn auth,    │
      │ needs: nothing new       │    │ A-Chassis integration    │
      │ blocks: upgrades, jobs   │    │ independent of economy   │
      └──────────────────────────┘    └──────────────────────────┘
                    │
                    ▼
      Building upgrades, tiers, unlocks, jobs  (all consume B)
```

Key insight: **A is unblocked and de-risks everything.** B and C are independent of each other. Upgrades, jobs, and progression are all **downstream of B** — without a trusted value-transfer primitive, "purchase", "earn", and "upgrade" are all unimplementable without inventing a second, inconsistent money path.

### 2.2 Direction A — Release-Readiness & Scalability Platform

**Scope.** Convert a functionally complete prototype into something a real player load can be put through: raise or handle the 8-plot ceiling; establish a repeatable Studio/mobile/multi-client acceptance procedure; add server telemetry for the existing quarantine and restore paths; correct stale documentation; measure replication and memory on a fully populated plot.

**Value:** *Medium-high, indirect.* It unlocks no new gameplay, but it is the only direction that retires existing debt. Without it, Phases 4+ multiply untested surface.

**Risk:** *Low.* No new gameplay authority, no new persistence shape, no economy surface. Largest technical question is the plot-capacity strategy (below), which has clean, testable options.

**Dependencies:** none.

### 2.3 Direction B — Economy Spine

**Scope.** A single server-authoritative value-transfer primitive, then building spend on top of it: purchase on place, refund policy on remove/move, a passive-income ticker, and the progression currency hook.

**Value:** *Very high.* It is the foundation of the locked design (hybrid economy, net wealth, city milestones). Nothing in the roadmap beyond visual polish is meaningful without it.

**Risk:** *High.* This is where item duplication, negative balances, replay, and race conditions live. The existing `BuildingTransactions` coordinator is built around "stage → mutate → rollback → quarantine" with no notion of value; introducing money touches every one of those paths. It is also a **design-gated** area: the brief forbids activating currency without an approved transaction design. Risk is reducible but not eliminable, and it cannot be started responsibly until the design decisions in §10 are answered.

**Dependencies:** none technically — but its *approval* is a prerequisite, and upgrades/jobs depend on it.

### 2.4 Direction C — Vehicles & Mobility

**Scope.** Spawn/despawn authority on top of the existing `VehiclePhysicsGuard`, dealership purchase intent, garage UI, driving from hub to plot.

**Value:** *High for feel, moderate for progression.* Vehicles are an explicit locked pillar and the hub already reserves a showroom.

**Risk:** *Medium-high.* A-Chassis is MPL-2.0 (fine, isolated), but vehicle network ownership plus streaming plus mobile controls is the single most exploit- and performance-sensitive surface in the codebase. The guard exists, but it has never run against a real vehicle in a real session. Also weakly coupled to progression: without B, "dealership purchases" has no currency to spend.

**Dependencies:** benefits from B; does not require it if vehicles are granted rather than bought.

### 2.5 Ranking

| # | Direction | Player-facing value | Implementation risk | Blocked by |
| --- | --- | --- | --- | --- |
| 1 | **B — Economy Spine** | Very high | High | Design approval only |
| 2 | **A — Release-Readiness** | Medium-high (indirect) | **Low** | Nothing |
| 3 | **C — Vehicles** | High (feel) | Medium-high | Partly B |

Ranked by value-per-unit-of-risk, **A ranks first**; ranked by raw product value, **B** ranks first. That tension is resolved in §3.

---

## 3. Recommended Direction

**Recommendation: run A as a short, bounded Phase 3A (2 iterations), and immediately follow it with B as Phase 3B — but only after the transaction design is approved. Do not start C in Phase 3.**

### Justification

1. **The economy is the highest-value system and the most dangerous one, and it is currently design-blocked.** The brief forbids activating currency without an approved transaction design. Starting B without those decisions would produce code that has to be rewritten. A bounded 3A buys the exact time needed to settle them without idling the engineering track.

2. **A retires real, accumulating debt at low risk.** The 8-plot ceiling is a hard architectural limit that will be hit the moment the game is tested with a full server. It is also cheap to address now and expensive to retrofit once economy and vehicles depend on plot identity.

3. **The existing code is already shaped for B.** `DataService.mutate` is transactional-by-copy with full-schema revalidation; `BuildingTransactions` already implements stage/commit/rollback/quarantine. That is precisely the substrate a safe economy needs. Building B *on* it, rather than beside it, is the single most important architectural decision in this plan — and it is far easier while the surface is small.

4. **C is deliberately deferred.** Vehicles are high-risk and weakly coupled to the progression spine. Shipping them before a currency exists produces a dealership that cannot sell anything. They are a better Phase 4 headliner once B has proven the value-transfer primitive under load.

5. **Polish objective.** The brief asks for a polished, scalable experience rather than more features. A protects scalability; B builds the spine that every later feature needs to feel like a cohesive tycoon game rather than a sandbox.

### Why not pure A, or pure B

Pure A is safe but produces no player-visible progress across a whole phase. Pure B front-loads all risk into one phase with no acceptance baseline to measure it against. The split captures most of both.

---

## 4. Proposed System Architecture and Module Responsibilities

### 4.1 Phase 3A — Release-Readiness

**Plot capacity.** Preferred: **soft-capacity with overflow instances**, not raising `MAX_PLOTS`.

Options considered:

| Option | Assessment |
| --- | --- |
| Raise `MAX_PLOTS` to 16–24 | Cheapest, but doubles world size, plot-geometry cost, and streaming pressure. Rejected for Phase 3. |
| Overflow: player without a plot joins a second server/instance | Preserves the 8-plot world; needs a documented degraded mode |
| Deny entry with a clear message | Worst UX; acceptable only as a last resort |

Recommended: keep `MAX_PLOTS = 8`, add an explicit **degraded-arrival mode** — a player who cannot claim a plot still enters, gets hub access and a clear, non-blocking explanation, and a layout-only preview of their saved city. This preserves the world budget and removes the hard failure, and it is testable headlessly.

| Module | Responsibility |
| --- | --- |
| `src/server/Services/PlotService.luau` (modify) | Distinguish `assigned` / `waiting` / `disabled` states; never hard-fail arrival |
| `src/shared/Plots/PlotTypes.luau` (modify) | Add the arrival-state enum |
| `src/client/UI/PlotHud.luau` (modify) | Render the waiting state and its explanation |
| `src/server/Services/TelemetryService.luau` (**new**, server) | Counter/event sink for quarantine, restore failures, rate-limit strikes, degraded arrivals |
| `docs/PHASE_1..2_1` + `README.md` (correct) | Remove drift; README currently three phases stale |
| `docs/STUDIO_ACCEPTANCE_PROCEDURE.md` (**new**) | The repeatable manual test protocol in §10 |

Telemetry must be **in-memory counters exposed via an authorised admin path only** in Phase 3A; no external HTTP (`HttpEnabled` is deliberately false).

### 4.2 Phase 3B — Economy Spine

The central design decision: **one primitive, many consumers.** No feature may write `wallet` directly.

```
EconomyService (authority, server-only)
  ├─ quote(intent)            -> server-derived price + validity
  ├─ transact(player, intent) -> atomic {debit, credit} inside DataService.mutate
  └─ ledger append (bounded)  -> audit trail for support and exploit forensics

Consumers (never touch wallet directly):
  BuildingTransactions  place/remove/move pricing + refund policy
  IncomeScheduler       passive income per building per interval
  ProgressionService    xp/level/milestones derived from events
  Future: Dealership, Jobs
```

| Module | Responsibility |
| --- | --- |
| `src/shared/Economy/EconomyRules.luau` (**new**, pure) | Price derivation, refund ratios, income rates, bounds |
| `src/shared/Economy/TransactionIntent.luau` (**new**, pure) | Intent types + validation for each economic action |
| `src/server/Services/EconomyService.luau` (**new**) | The only writer of `wallet`; atomic debit/credit; ledger |
| `src/server/Services/IncomeScheduler.luau` (**new**) | Single shared tick loop; batch accrual; no per-player threads |
| `src/server/Services/ProgressionService.luau` (**new**) | XP/level/milestone derivation from committed events |
| `src/server/Services/BuildingTransactions.luau` (modify) | Replace `economy_unavailable` guards with `quote` → `transact` inside the existing stage/commit/rollback |
| `src/shared/Data/ProfileSchema.luau` (modify, **v3**) | Add ledger + income accrual fields; migration v2→v3 |
| `src/shared/Net/Contract.luau` (modify) | New endpoints with validators + rate limits; protocol bump |

**Atomicity requirement.** A purchase must be all-or-nothing across three resources: currency, `cityLayout`, and the world model. The existing coordinator already stages the model and rolls back on mutation failure; the economy joins that same `data.mutate` call so a single failed validation cannot debit without placing, or place without debiting.

---

## 5. Data Persistence and Server-Authority Considerations

### 5.1 Schema evolution

Current `CURRENT_SCHEMA_VERSION = 2`. Phase 3B requires **v3**. Non-negotiable rules, already enforced by `ProfileMigrations`:

- Migrations are **additive and non-destructive**; existing `cityLayout`, `wallet.cash` and `progression` must survive unchanged.
- `schemaVersion > targetVersion` must continue to **reject** rather than downgrade (the existing future-version guard).
- Every new field needs a default in `createDefault()` **and** a validator in `ProfileSchema.validate`, or `mutate` will reject the whole draft.

Proposed v3 additions (all JSON-safe; no Instances, no userdata, no mixed tables):

```
wallet.ledger        { LedgerEntry }   bounded ring buffer, cap ~100
economy.accruedCash  number           integer, pending passive income
economy.lastAccrualAt number          server-clock seconds
progression.xpTotal  number           monotonic, never decreases
```

`processedReceipts` already exists at cap 200 and is ready for any future Robux receipt handling — **no monetisation is implemented or proposed in Phase 3.**

### 5.2 Server authority invariants to preserve

1. Clients never transmit balances, prices, or ownership flags — only intent identifiers and coordinates. This must extend to economic actions: **the client sends "I want to place blueprint X at (x,z)", never a price.**
2. Every ClientToServer endpoint keeps a declared `argValidators` list **and** a finite `rateLimit`; the foundation guard and `Contract` assertions enforce this and must not be relaxed.
3. All currency mutation occurs inside `DataService.mutate` so the full-schema revalidation gate applies.
4. The bounded history (`MAX_DEPTH = 16`) and its eviction-release semantics must be preserved; economic operations must record history entries compatible with the existing undo/redo inverse model, or explicitly be non-undoable (recommended for purchases — see §10).
5. Passive income is derived **server-side from server time**, never from a client tick.

### 5.3 Persistence risks specific to Phase 3B

- **Income across rejoin.** If income accrues while offline, it must be capped by an offline-duration ceiling; if not, the field must not exist. This is a design decision (§10).
- **Ledger growth.** A bounded ring buffer is preferred over an unbounded array; the schema validator must enforce the cap.
- **Session-lock behaviour** is already correct via ProfileStore; the new write path must stay inside the existing session, never re-acquire.

---

## 6. UI/UX and PC/Touch Compatibility Requirements

### 6.1 Established patterns to reuse

The Phase 2.1 HUD sets the precedent: `BuildingHud.MIN_TOUCH_TARGET = 48`, card height derived from control height so overlap is structurally impossible, `UDim2.fromScale` for reflow, Vide for composition, `Theme` for palette. Phase 3 must extend these, not invent a parallel style.

### 6.2 Requirements

| Requirement | Detail |
| --- | --- |
| Touch targets | ≥ 48 px for every interactive control, asserted in specs from rendered instances |
| Input parity | Every action reachable by mouse **and** touch; no `Mouse.Hit`-only code paths |
| Reflow | Scale-based widths; no fixed pixel layouts that clip on small screens |
| Currency legibility | Balance always visible without opening a panel; changes animate subtly and are announceable |
| Degraded arrival | A player without a plot gets a clear, non-blocking explanation, not an error modal |
| Reduced motion | Existing `settings.reducedMotion` must govern all new animation |
| Error clarity | Economic rejections must state the reason ("Not enough cash"), never a raw error code |

### 6.3 Specific new UI surfaces

- **Balance/ledger strip** — persistent, minimal, theme-native.
- **Purchase confirmation** — server-quoted price shown *before* commit; never a client-computed price.
- **Income readout** — per-building and aggregate rate, derived from server rules.
- **Progression panel** — level, XP, milestones, reusing the Building Information Panel pattern.
- **Degraded-arrival panel** — explains plot unavailability with a next step.

**No claim is made that any of this has been visually validated.** See §10.

---

## 7. Security and Exploit-Prevention Considerations

### 7.1 Threats specific to the economy

| Threat | Mitigation |
| --- | --- |
| Client-supplied price or balance | Prices derived server-side only; intents carry no value fields |
| Negative or overflow balances | `nonNegativeSafeInt` validators already exist; extend to every new numeric field; reject before commit |
| Duplicate purchase / replay | Server-quoted intent with a monotonic quote id; commit idempotent per `(player, intentId)` |
| Place/refund farming | Refund ratio < 1 by rule; refunds only for **existing** pieces; history entries for purchases are non-undoable |
| Race between undo and income tick | Single-writer economy service; accrual computed from committed state, not live draft |
| Undo exploit on a purchase | Purchases excluded from undo, or undo restores the piece **without** refund duplication — must be decided explicitly (§10) |
| Rate abuse | Every new endpoint keeps a finite `rateLimit`; the existing `RateLimiter` is reused unchanged |

### 7.2 Invariants that must not regress

- ServerToClient RemoteFunctions remain forbidden.
- `LoadStringEnabled = false` and `HttpEnabled = false` stay false.
- The A-Chassis isolation guard in `tools/verify_foundation.py` must keep passing; Phase 3B adds no vendor code.
- Dependency whitelist unchanged: **no new Wally packages proposed.** Everything in §4 is expressible with the existing approved set (`Trove`, `Signal`, `TableUtil`, `t`, `Vide`).

### 7.3 Anti-patterns explicitly rejected

Do not adopt the two defect classes documented in `RESEARCH_REPORT.md`: (a) shallow-copy defaults that share nested tables across players — the existing `TableUtil.Copy(..., true)` deep copy must be preserved; (b) wrapping a non-throwing save inside `pcall` and reporting success on failure.

---

## 8. Implementation Milestones

### Phase 3A — Release-Readiness (2 iterations, low risk)

| # | Milestone | Deliverable | Exit criteria |
| --- | --- | --- | --- |
| A1 | Documentation truth | README + phase docs corrected | README reflects Phase 2.1; no stale claims |
| A2 | Degraded-arrival mode | PlotService states + PlotHud panel | 9th player arrives with clear state; specs cover it |
| A3 | Telemetry counters | `TelemetryService` + admin read path | Quarantine/restore/strike/degraded counters observable |
| A4 | Studio acceptance procedure | `docs/STUDIO_ACCEPTANCE_PROCEDURE.md` | Reviewer can execute it unaided |
| A5 | Perf/memory baseline | Measured populated-plot figures recorded | Numbers captured, not assumed |

### Phase 3B — Economy Spine (4 iterations, high risk, **design-gated**)

| # | Milestone | Deliverable | Exit criteria |
| --- | --- | --- | --- |
| B0 | **Design approval gate** | Signed decisions on §10 items | No code until approved |
| B1 | Schema v3 + migration | Additive fields, v2→v3 migration | v2 profiles migrate losslessly; future versions still rejected |
| B2 | `EconomyService` primitive | Quote + atomic transact + ledger | Debit/credit atomic with the existing mutate/rollback; specs prove no partial commit |
| B3 | Purchase on place | `BuildingTransactions` integration | Insufficient funds rejects cleanly; success debits exactly once |
| B4 | Refund/removal policy | Server-derived refund | No refund duplication under undo |
| B5 | `IncomeScheduler` | Single shared tick | Accrual deterministic under injected clock; no per-player threads |
| B6 | `ProgressionService` | XP/level/milestones | Derived from committed events only |
| B7 | UI surfaces | Balance, confirm, income, progression | 48 px minimum; input parity |
| B8 | Exploit hardening pass | Adversarial specs | All §7.1 threats covered by a failing-then-passing test |

Phase 3C (vehicles) is **not** scheduled in Phase 3.

---

## 9. Automated Test Strategy and Acceptance Criteria

### 9.1 Strategy

Extend the existing headless Lune suite (currently **100 passing**) using the established per-spec isolated DataModel and the real modules — no mocks of the system under test. The Phase 2.1 precedent is mandatory reading: **every new spec must be demonstrated to fail against pre-change code before it is accepted.**

| Layer | Approach |
| --- | --- |
| Pure rules | `EconomyRules` / `TransactionIntent` table-driven specs (bounds, refund ratios, overflow) |
| Schema/migration | v2→v3 lossless migration; future-version rejection; cap enforcement |
| Atomicity | Injected `mutate` failures must leave currency **and** layout unchanged |
| Concurrency | Re-entrant purchase, undo-vs-income, duplicate intent replay |
| Rate/validation | Every new endpoint proves validator + limiter enforcement |
| UI dimensions | Rendered-instance assertions (≥48 px, no overlap), as in Phase 2.1 |
| Regression | Existing 100 specs must remain green throughout |

### 9.2 Acceptance criteria (Phase 3B)

1. All pre-existing 100 specs pass unchanged.
2. No code path writes `wallet` except `EconomyService`.
3. A failed mutation never alters balance or layout (proven by fault injection).
4. Duplicate intent cannot double-debit.
5. Refund + undo cannot mint currency.
6. Income accrual is deterministic under an injected clock and cannot be driven client-side.
7. Schema migration is lossless and future versions still rejected.
8. Full CI green (all 10 gates) on the exact shipped head.
9. **Every new spec demonstrated failing against pre-change code.**

### 9.3 Explicit non-claims

Passing specs do **not** establish that the economy is balanced, that income feels rewarding, that prices are fair, or that the UI is usable. Those require the manual work in §10.

---

## 10. Manual Roblox Studio Testing Requirements

**None of the following has been performed.** This section is the required work, not a report of results.

### 10.1 Acceptance debt carried from Phases 1–2.1

- Interactive Studio session: placement, relocation, undo/redo, information panel.
- Physical mobile: 48 px controls in portrait and landscape; owned-card scrolling without clipping.
- Multi-client: two players on one plot; visit with `PUBLIC`/`FRIENDS_ONLY`/`PRIVATE`.
- Live DataStore: real save/rejoin; deliberate save failure to confirm quarantine surfaces as an error.
- `Instance:Destroy()` on a detached model behaves as the fake renderer assumes.
- Streaming, full-plot render performance, and memory over a long session.

### 10.2 New for Phase 3A

- Ninth player arrival path: degraded mode entered, explained, and recoverable.
- Telemetry counters increment correctly under induced failures.

### 10.3 New for Phase 3B

- Purchase with sufficient, insufficient, and exactly-sufficient funds.
- Currency never changes without a corresponding layout change (and vice versa) under induced failure.
- Long-session income accrual matches the server rule at several intervals.
- Mobile purchase flow entirely touch-driven.
- Ledger bounded after sustained play.
- Two clients racing to buy the last affordable slot.

### 10.4 Sign-off gate

No phase may be reported complete on the strength of headless specs alone. Each phase requires a recorded Studio session and, for anything UI-related, at least one physical handset pass.

---

## 11. Unresolved Decisions — Required Before Implementation

These block Phase 3B and must be answered by you. I have marked my recommendation for each, but none is assumed.

| # | Decision | Why it blocks | Recommendation |
| --- | --- | --- | --- |
| D1 | **Is the economy design approved for Phase 3B, and does "approved transaction design" mean a written spec?** | The brief forbids activating currency without it | Produce and approve a one-page transaction spec first |
| D2 | **Are building purchases undoable?** | Determines whether undo refunds, and whether history entries are economic | **No.** Purchases are permanent; undo covers layout only |
| D3 | **Refund policy on removal** — none, full, or partial | Directly decides mint/duplication safety | Partial (< 100%), and never on an undone removal |
| D4 | **Does passive income accrue offline?** | Decides whether offline fields exist in v3 and whether a ceiling is needed | **No** in Phase 3B; online-only accrual is simpler and safer |
| D5 | **Income model:** per-building rate, or per-category/aggregate? | Shapes `EconomyRules` and the schema | Per-building with a category multiplier |
| D6 | **Currency granularity and starting balance** | Affects validation bounds and early-game feel | Integer cash; starting balance TBD by balance pass |
| D7 | **Is the 8-plot ceiling acceptable for Phase 3?** | Decides whether 3A ships degraded-arrival or a larger world | Accept 8 + degraded arrival now; revisit capacity in Phase 4 |
| D8 | **Are vehicles confirmed deferred to Phase 4?** | Keeps Phase 3 scope bounded | Yes — defer |
| D9 | **Is Robux monetisation in scope at all for Phase 3?** | `processedReceipts` is ready but unused | **No.** Not in Phase 3 |
| D10 | **Does Phase 3 change the protocol tag?** | Client/server compatibility gate | Yes — bump from `0.4.0-phase2.1` with the first new endpoint |

---

## 12. Summary Recommendation

**Do Phase 3A now; do Phase 3B next, gated on the §11 decisions; defer vehicles to Phase 4.**

The building-placement core is genuinely production-shaped: server-authoritative, transactionally guarded, rate-limited, and covered by 100 headless specs. The economy and progression schema is present but completely inert, and it is the highest-value remaining pillar — and the most dangerous. Sequencing a short, low-risk readiness phase first retires accumulating acceptance debt and settles the 8-plot ceiling, then gives the economy the time and approvals it needs to be built once and built safely on the existing transactional substrate.

**Nothing has been implemented. No source code was modified, no branch or commit was created, no pull request was opened, closed, or merged, and no experience was published. Awaiting your approval and your answers to §11 before any implementation begins.**
