# Phase 2 — Building Placement & Blueprints

**Project:** AXYTHEON — Modern City Tycoon
**Branch:** `arena/30408ded-modern-city-tycoon`
**Base:** `eaf03e10d1e03d926d4d5b1d14c04a281e85ea73` (main, merge of PR #1)
**Status:** Implemented and headlessly verified; interactive Roblox acceptance testing remains outstanding. No publication or merge.

## Features and architecture

A frozen, validated catalogue describes blueprint metadata, footprint, height, rotation, unlock defaults, per-type limits, optional cost and tier. `PlacementPlan` validates saved records and computes legal placements using the existing Paddock grid and occupancy. The original procedural buildings and translucent local previews are built by `BuildingModels`; their pivot and footprint use the shared plot/grid coordinates. There are eight world-aligned 96 × 96 stud plots, 4-stud cells and a 24 × 24 grid.

`BuildingService` follows DataService and PlotService in lifecycle priority. Its `BuildingTransactions` coordinator uses the assigned plot, profile snapshots and validated `DataService.mutate`; `BuildingRenderer` stages detached models, then attaches them under the server-owned plot model. It restores valid layouts after profile/plot readiness and removes session models on profile release/player departure. Existing architecture and ProfileStore are retained. The only foundation edits outside integration are strict-type refinements: protected-call wrappers preserve error isolation, typed logging/spawn wrappers and optional event assertions preserve networking/registry behavior.

The native `BuildingHud` and `BuildingController` expose category browsing, locked entries, placement toolbar, preview validity and confirmed removal. PC: select a blueprint, move the mouse over the plot, Q/E rotate, click to place, Escape/right-click cancel. Touch: select, tap/drag on the plot to aim, use on-screen rotate/place/cancel. Removal requires a second press within five seconds. Server errors are surfaced; reopening Build retries state loading. Actual usability, visuals and touch feel require Studio/device testing.

## Catalogue

| Blueprint | Category | Footprint (cells) | Height (studs) | Default |
| --- | --- | --- | --- | --- |
| Courtyard Home | Residential | 5 × 4 | 18 | unlocked |
| Corner Studio | Commercial | 4 × 3 | 16 | unlocked |
| Urban Workshop | Industrial | 5 × 3 | 20 | locked |
| City Planter | Decorations | 1 × 1 | 4 | unlocked |

All four rotate in quarter turns and currently have tier 1 and a per-type limit of 64; the total provisional cap is 64 buildings per plot. Stored unlock flags can unlock the workshop; no progression/unlock-grant system is added. Models are original procedural geometry, not imported assets. Dimensions, limits and aesthetic polish are provisional and should be evaluated in Studio.

## Authority, validation and failure handling

Clients submit only a blueprint identifier, integer corner cell and quarter-turn, or the server-generated UID for removal. `ServerNet` validates endpoint/direction, argument count and type/ranges, applies per-player token buckets and rejects concurrent invokes per endpoint. The server independently verifies loaded profile, assigned plot and owner, catalogue entry, unlock, bounds, rotated footprint, occupancy, count, UID and current layout, and replans inside the profile mutation. Adjacent footprints are allowed. The client never supplies trusted model, dimensions, plot owner, validity, cost, currency or generated ID. State snapshots are owner-specific.

The coordinator serializes operations per player and stages model creation; failed preparation, mutation or validation cleans up staged models and does not commit the profile draft. Restoration rejects an invalid layout as a whole without dropping records. Lifecycle/ownership checks and session epochs guard restoration/release. Cleanup errors are logged; catastrophic engine/model destruction failures cannot be made atomic across Roblox instances and profile memory.

## Persistence and economy

The existing version-2 `cityLayout.pieces` (`uid`, `id`, `x`, `z`, `r`, `tier`), `nextUid` and `progression.unlockedBlueprints` are reused without destructive migration. Other profile fields are preserved, including progression, garage, plot preferences and receipts. Building placement/removal changes the active ProfileStore session via `DataService.mutate`; restoration reads the loaded profile. This is **not a synchronous durable DataStore acknowledgment**; autosave, session-end and failure behavior require live testing.

Economy is explicitly disabled. Prices are unset, not invented zero-cost prices; placements with a configured price or an enabled economy are rejected until an approved server-side transactional economy interface exists. No starter cash, wallet, income, refunds, jobs or monetization were introduced. Removal has no refund.

## Performance

Planning reconstructs per-plot occupancy from at most 64 records rather than scanning the world. Preview validity is cached until the cell, rotation, state or busy status changes. Server models are staged and cleaned up with the owning session. There are no measurements of rendering cost, replication, peak instance count, restoration latency or low-end mobile performance; profile these with populated plots before production.

## Automated verification

- GitHub Actions [run 46351652359](https://github.com/axytheonstudio-gif/modern-city-tycoon/actions/runs/46351652359), commit `77bde4b`, succeeded foundation/dependency verification, pinned Rokit tool installation and Wally install, full StyLua and Selene checks, Lune headless suite, both Rojo builds and compiled-place security audit. Its nonblocking Roblox-aware analysis diagnostic also exited successfully with no error annotations; it is being promoted to a required CI step on this branch. Check the latest PR run for final-head status.
- Local Official Luau suite: **42 passed, 0 failed**, using an adapter for `script` requires and locally fetched package source snapshots with mocked Roblox; not equivalent to actual Studio. Local full pinned StyLua and `python3 tools/verify_foundation.py` passed. Full Lune, Selene, Rojo and compiled-place checks were performed in CI, not locally (release-asset download is blocked in this environment).
- Headless tests exercise catalogue/unlocks, rotations, bounds/adjacency/overlap, malformed data, limits, ownership and foreign-player isolation, server remote validation/rate limits, rejoin, rollback, unrelated profile field preservation, procedural geometry/pivots, renderer, HUD and mouse/touch controller workflow through the server dispatcher. These are simulated, not live multiplayer or live DataStore tests.
- Roblox-aware strict analysis uses CI-only `JohnnyMorganz/luau-lsp` 1.70.1 (MIT; SHA-256 verified release asset) with matching generated Roblox definitions pinned to commit `0382dc76ca9b73df3c8e7c9cd85a8dd493cbd0ae`, a Rojo sourcemap and vendored code excluded. The upstream project is maintained and supports Roblox analysis; it is tooling only, not a runtime dependency. No new runtime package was added. The non-Roblox local Official Luau analyzer alone cannot resolve Roblox globals/project requires.

## Changed files

- `src/shared/Buildings/{BlueprintCatalog,PlacementPlan,BuildingModels}.luau`: definitions, planner and geometry.
- `src/server/Services/{BuildingService,BuildingTransactions}.luau`, `src/server/World/BuildingRenderer.luau`, server bootstrap: lifecycle, secure mutations, rendering and remote wiring.
- `src/client/{Controllers/BuildingController,UI/BuildingHud}.luau`, client bootstrap: placement and UI.
- `src/shared/Net/Contract.luau`: validated rate-limited endpoints.
- `src/{server/Core/ServiceRegistry,client/Core/ControllerRegistry,server/Net/ServerNet,server/Services/DataService,shared/Data/ProfileMigrations}.luau`: narrow strict analysis refinements; no intended behavior change.
- `tests/harness.luau`, `tests/specs/building_*.spec.luau`: headless coverage and Roblox mocks.
- `.github/workflows/ci.yml`: formatting coverage and pinned Roblox-aware analysis; this report.

## Remaining work and Studio test plan

No interactive Roblox Studio, physical mobile device, multi-client server or live DataStore test was performed. Before release, test all eight plots with multiple players; reconnect/rejoin and real DataStore saves/failures; cross-player remote abuse; exact edge/overlap and all rotations; mouse, touch, camera/inset and UI interactions on varied screen sizes; streaming, disconnect during requests, ownership release and full-plot rendering/performance. Verify geometry and visual quality in Studio. Invalid legacy or future blueprint records fail restoration and require an explicit migration/recovery policy. Pricing, unlock progression, economy transactions and their values remain unimplemented by design.

## PR and commits

PR: [#2 — Phase 2: server-authoritative building placement and blueprints](https://github.com/axytheonstudio-gif/modern-city-tycoon/pull/2), targeting main. The branch contains the Phase 2 commits from `262d545` through `6f0b89a` plus this report update; see Git history and the PR for the exact final head and CI. The PR must remain unmerged pending review and the manual tests above. No experience was published.
