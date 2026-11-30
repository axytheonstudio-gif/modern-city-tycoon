# Phase 2.1 — Building Management & Quality of Life

**Project:** AXYTHEON — Modern City Tycoon
**Branch:** `arena/phase-2-1-building-management`
**Base:** `772d90b281990a36c75d9040038387527a01e2fb` (Phase 2 HEAD, parent branch `arena/30408ded-modern-city-tycoon`)
**Status:** Implemented and headlessly verified. Interactive Roblox Studio acceptance testing remains outstanding. Nothing was merged or published; PR #2 was not modified.

## Scope

Phase 2.1 adds three quality-of-life systems on top of the Phase 2 placement foundation, without changing the authority model:

1. **Move Buildings** — relocate or re-orient an already-placed building.
2. **Undo / Redo** — bounded, server-owned history for place, remove and move.
3. **Building Information Panel** — read-only facts for any owned building.

## Architecture

Three new pure shared modules keep the new logic testable and the authority boundary intact:

| Module | Responsibility |
|---|---|
| `src/shared/Buildings/MovePlan.luau` | Preflight for a relocation. Rebuilds occupancy **without** the moving piece, then validates footprint, bounds, overlap, unlock and rotation. Returns the new record with `uid`, `id` and `tier` preserved. |
| `src/shared/Buildings/BuildHistory.luau` | Pure, bounded undo/redo bookkeeping (`MAX_DEPTH = 16`). Records operations, derives inverses, peeks without consuming, and advances a monotonic `sequence`. Never mutates a profile or model. |
| `src/shared/Buildings/BuildingInfo.luau` | View-model for the information panel. Derives rotated footprint, height, rotation label, cell position and cost text from server records plus the catalogue. Rejects malformed records rather than rendering them. |

### Server authority

`BuildingTransactions` gained `move`, `undo` and `redo` alongside the existing `place` and `remove`, all sharing one guard (`acquire`) covering profile readiness, assigned-plot ownership, quarantine and the per-player busy flag.

* Clients send only a `uid` they were already shown, integer cells, a quarter turn, or the history `sequence` they last observed. The server re-derives plot, owner, blueprint, footprint, occupancy and the identity of the undo target.
* `move` re-runs `MovePlan.plan` **inside** the `DataService.mutate` draft and rejects any divergence, mirroring the Phase 2 place path.
* `undo`/`redo` compare `sequence` against the server-owned history. A stale value returns `history_changed`; there is no client-selected target.
* Undo of a removal re-inserts under the original `uid` and raises `nextUid` when required, so a later placement can never reuse a live uid.

### Atomicity fix

Phase 2 mutated the rendered world **inside** the profile mutation. That is safe for a single insert, but it makes rollback unsound for undo/redo: a failed mutation could leave a model attached (or detached) while the profile did not change.

Phase 2.1 stages all world-model work first and commits the world only after the profile mutation succeeds:

* **Undo of a placement** detaches the model (without destroying it, so redo re-attaches the same instance). On failure the model is re-attached.
* **Undo of a removal** prepares the replacement model before the mutation. On failure the staged model is destroyed and dropped from the session.
* **Undo/redo of a move** revalidates inside the draft and relocates the existing model only after the commit.
* If the world cannot follow a committed profile change, the plot is **quarantined** for the server lifetime rather than rendering a building in the wrong place.

Failures never consume history, so a transient failure stays retryable.

## Networking

Three validated endpoints were added to `Contract.luau`, each with a finite rate limit and no concurrent invoke:

| Endpoint | Arguments | Rate limit |
|---|---|---|
| `MoveBuilding` | `uid` (safe integer ≥ 1), `x`/`z` (0–23), `r` (0–3) | 3 capacity, 1/s refill |
| `UndoBuildingAction` | history `sequence` (0 … 2^53−2) | 3 capacity, 1/s refill |
| `RedoBuildingAction` | history `sequence` (0 … 2^53−2) | 3 capacity, 1/s refill |

`GetBuildingState` now also returns server-owned `history = { undo, redo, sequence }`. The bootstrap handshake moved to `0.4.0-phase2.1` on both client and server; the comparison logic is unchanged.

## UI

* **My City** tab lists owned buildings with `MOVE`, `INFO` and `REMOVE` actions per card.
* **Building Information Panel** shows name, category, description, rotated footprint, height, rotation, cell position, tier and an explicit **"No price configured"** cost line — an unset price is never presented as free.
* **Undo / Redo** bar shows live server counts and is hidden while a placement or move preview is active.
* **Move mode** reuses the placement toolbar with a `MOVE` confirm; `Q`/`E` rotate, click confirms, `Escape`/right-click cancels.
* An **ⓘ** button opens the card for the building under the cursor.
* All buttons are ≥48 px, so the existing touch-target rule still holds.

## Persistence and economy

No schema change was required: `cityLayout.pieces`, `nextUid` and `progression.unlockedBlueprints` are reused unchanged. History is intentionally **session-scoped and not persisted** — undo is a recovery tool, not a durable fact, and persisting it would let a player replay an old layout after a rejoin. Economy remains disabled; moves are rejected when a blueprint has a configured price or the economy switch is enabled.

## Automated verification

* Real Luau VM suite (Luau v739 via `@luau-rs/luau`): **90 passed, 0 failed** — up from 49 in Phase 2 and 82 before the correctness review. All Phase 2 specs still pass.
* New coverage: relocation planning (self-overlap, single-cell shifts, rotation in place, unlock, bounds, unknown uid, no caller mutation, agreement with Paddock `Layout.move`); bounded history (bounds, inverses, branch discard, peek/commit separation); information view-model (rotated footprint, malformed records, ordering); and transactional integration (move, rejected overlap, foreign uid, undo/redo of place and remove, symmetric move round-trip, stale sequence, empty stacks, required live session, failed-mutation rollback, retry after failure).
* `python3 tools/verify_foundation.py` passes, including a new guard that keeps the optional local VM tooling out of `wally.toml`, `rokit.toml` and any addressed module source.
* CI runs the pinned Lune/StyLua/Selene/Rojo/luau-lsp toolchain unchanged; `.github/workflows/ci.yml` is byte-identical to the Phase 2 baseline.

### CI result per commit

Each row below is the run for **that exact commit**, not a later or earlier head. See *"Correction: correctness review"* for why this distinction is recorded explicitly.

| Commit | Purpose | CI |
| --- | --- | --- |
| `86385d3` | Phase 2.1 feature (after formatting and analysis fixes) | run [46364179196](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/46364179196) — all gates pass |
| `68f4a14` | Correctness review: rollback lifecycle and client history sync | superseded by `8be90c5` before it went green |
| `8be90c5` | Review fixes completed (Selene and `luau-lsp` corrections) | run [46415475022](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/46415475022) — all gates pass |
| `d01653d` | This report updated with the review record | run [46415602185](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/46415602185) — all gates pass |

Intermediate runs earlier on this branch (`46361479490` for the Selene finding and `46363775543` for the `luau-lsp` narrowing fixes) were each on an earlier head, not on `86385d3`, and are not evidence for this tree.

## Correction: correctness review

A review of the merged Phase 2.1 work found two real defects. Both are fixed here; this section records what was wrong, what changed and how it is covered. Nothing in this section was tested interactively — see *Remaining work*.

### Defect 1 — a failed rollback could leave a destroyed model mapped

**Root cause.** `applyHistoryOperation` staged a prepared model but only remembered *that* it had staged one, not whether the operation had *created* it or merely *reused* an existing instance. `rollback` then destroyed an attached model on failure and returned, without clearing `session.models[uid]`. The dead instance therefore stayed reachable, and the documented "a failed undo consumes nothing, retry it" behaviour would have re-attached a destroyed model. Attachment state was also assumed rather than known: after a committed removal the instance is alive but *detached*, so "reused" did not imply "was attached".

**Correction.** Staging now records a `ModelState` (`created`, `wasAttached`, `mapped`) per operation, and attachment is tracked explicitly in an `attachedModels` ledger fed by every `attach`/`detach`/`destroy`. `rollback` now:

* destroys a model the operation created and clears the mapping **only if it still points at that exact instance**;
* restores a reused model to its prior attachment state instead of destroying it;
* detaches a reused model that was detached before the operation;
* destroys and unmaps anything it can neither restore nor detach, and the caller quarantines the plot and fails explicitly (`restore_cleanup_failed`) rather than continuing with inconsistent references.

A separate ledger records instances whose destruction failed, and `ensureModel` refuses to hand one back — it replaces the mapping and builds a fresh model instead. `remove()` now detaches and keeps the instance mapped so undo/redo reuse it; renderers without `detach` still destroy on commit and rebuild on undo, which is stated in the test.

### Defect 2 — the client kept a stale history

**Root cause.** The server already returned `history` on every successful mutation, but the client read only the domain `value` and discarded it. `state.history` was therefore whatever the last full `GetBuildingState` refresh produced, so an Undo pressed immediately after a mutation echoed an old `sequence` and was refused as `history_changed`. The HUD had the same problem: counts only moved on a full refresh, and an empty stack still dispatched a request.

**Correction.** `readDomain` now surfaces the server-reported history, and `applyHistory` applies it after every successful place, move, removal, undo and redo. The HUD count and sequence update immediately (`hud:setHistory`), so the next Undo echoes the latest server sequence. Undo/redo refuse locally when the matching count is zero and the HUD now always renders the count, so an empty stack reads as `UNDO (0)` instead of looking merely unformatted. This is display and request state only: the server still decides what an undo targets, still validates `expectedSequence`, and still rejects stale values.

### Regression-fix verification

* Full suite: **90 passed, 0 failed** (82 before this review; 8 new specs, one existing spec narrowed and hardened).
* Every new test was run against the **pre-fix** code and observed to fail, then against the fix and observed to pass, so none of them is vacuous.
* The fake renderers in `building_transactions.spec.luau` and `building_manage.spec.luau` now fail `attach()`, `detach()` and `move()` on a destroyed model, matching `Instance` lifecycle instead of silently accepting reuse.
* `python3 tools/verify_foundation.py` and the pinned StyLua 2.6.0 check over the full CI file set pass locally.
* **CI:** run [46415475022](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/46415475022) passes every gate on `8be90c53357482fc69961f8e04de1cbef7757c63`: foundation/licence verification, pinned Rokit and Wally installs, StyLua, Selene (0 errors, 0 warnings), the Lune suite, both Rojo builds with the compiled-place security audit, and the Roblox-aware `luau-lsp` analysis. The two review commits before it (`68f4a14`, `4a901c3`) each failed CI for a different reason — a leftover duplicate declaration flagged by Selene, then three `luau-lsp` annotation errors — and both are recorded here rather than hidden. Only `8be90c5` is the tested review head.

### Defect coverage map

| Reviewed requirement | Test |
| --- | --- |
| Failed undo of a removal, then a successful retry | *retries a failed undo of a removal without rebuilding the model* |
| Created models removed from the session map after a failed rollback | *never reuses a destroyed instance after a failed placement rollback* |
| Reused detached models restored after a failed rollback | *destroys only the model a failed undo created and forgets its mapping* |
| Destroyed references never reused | *never reuses a destroyed instance…*, plus the hardened fixtures |
| Failed undo of a placement keeps consistent model state | *destroys only the model a failed undo created…* |
| Failed undo of a move keeps consistent model state | *keeps the model consistent when a move undo cannot commit* |
| Immediate Undo after place / move / removal | *keeps history, counts and sequence in step after every mutation* |
| Correct counts and sequence after every mutation | same spec, plus the HUD spec |
| Stale-sequence rejection still works | *refuses stale sequences and empty stacks* (unchanged) |
| Unavailable undo/redo is refused and shown | *renders history counts and blocks unavailable undo and redo* |

## Changed files

* **New:** `src/shared/Buildings/{MovePlan,BuildHistory,BuildingInfo}.luau`.
* **Modified:** `src/server/Services/BuildingTransactions.luau` (move/undo/redo, staging, atomicity), `src/server/World/BuildingRenderer.luau` (`detach`, `move`), `src/server/init.server.luau` and `src/client/init.client.luau` (indices, bindings, protocol), `src/shared/Net/Contract.luau`, `src/client/Controllers/BuildingController.luau`, `src/client/UI/BuildingHud.luau`.
* **Tests:** `tests/specs/building_{move,history,info,manage}.spec.luau` (new), `tests/specs/protocol_version.spec.luau`, `tests/harness.luau` and `tests/run.luau` (per-spec isolation, retryable module loads, package self-require).
* **Tooling/docs:** `tools/local_lune_host.mjs` (optional local VM host), `tools/verify_foundation.py` guard, `THIRD_PARTY_NOTICES.md`, this report.

## Remaining work and Studio test plan

Not performed: interactive Studio testing, physical mobile testing, multi-client servers, live DataStore behaviour, and measurement of replication cost for a fully populated plot.

Before release, verify: move/rotate via mouse and touch on varied screen sizes; undo/redo immediately after each operation type; undo after rejoining (history is intentionally empty); attempts to move onto a neighbour's footprint and across plot edges; two clients on one plot; and a deliberately failed save to confirm the plot quarantine path surfaces as an error rather than a silent duplicate.
