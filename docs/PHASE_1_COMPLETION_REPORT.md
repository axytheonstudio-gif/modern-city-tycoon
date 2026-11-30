# Phase 1 Completion Report — Downtown Hub & Player Plot System

- **Project**: AXYTHEON — Modern City Tycoon
- **Phase**: Phase 1 — Downtown Hub & Player Plot System (`0.2.0-phase1`, including Phase 1 Code Review Fixes)
- **Branch**: `arena/a75f39cf-modern-city-tycoon` (built atop approved Phase 0 baseline `5eca88e`)
- **Language & Mode**: Strict Luau (`--!strict` enforced across all 22 authored modules)
- **Approved Stack Preserved**: `Rojo 7.7.1`, `Wally 0.3.2`, `StyLua 2.6.0`, `Selene 0.32.0`, `Lune 0.11.1`, `ProfileStore` (vendored), `Signal`, `Trove`, `Vide 0.4.1` (provisional UI) — zero unapproved dependencies (`Fusion`, `Charm`, `Cmdr`, etc. remain absent)

---

## 1. Executive Summary

Phase 1 delivers the spatial, server-authoritative, and UI foundation for **Modern City Tycoon** on top of the Phase 0 architecture without introducing unapproved packages or secondary persistence systems:

1. **Downtown Hub Greybox (`CityWorldConfig` + `CityWorldBuilder`)**: A clean, modular, expandable `317`-part anchored 3D greybox world (`Workspace.CityWorld`) with a central plaza and monument, `SpawnLocation`, inner ring road and four arterial avenues with lane markings, raised sidewalks, `20` illuminated streetlights, `16` decorative two-tier trees, `5` directional city signs, a placeholder **Auto Dealership** (Northeast block), a placeholder **Downtown Business District** (`3` stepped commercial towers, Northwest block), and balancing civic/park blocks.
2. **Eight Player Plots (`plot_1` .. `plot_8`)**: Eight `96 × 96` stud (`24 × 24` cells at the `4`-stud Paddock grid) player plots arranged symmetrically along the North, East, South, and West avenues with `>= 68` studs separation across avenues, `>= 90` studs diagonal separation, defined curb/corner boundaries, road access aprons, entrance pads, and live server-driven `SurfaceGui` plot signage.
3. **Server-Authoritative `PlotService` with Persistence-Verified Allocation**: Registered in `ServiceRegistry` (`Priority = 80`, booting after `DataService` at `Priority = 100`) and backed by `Trove`. Verifies `DataService.mutate` succeeds **before** committing in-memory plot ownership, tracks ownership by `UserId`, prevents duplicate or partial claims, handles 9th-player full-server overflow, safely skips/rejects players whose profiles failed to load, and releases plots on disconnect, `ProfileStore` session release, and `game:BindToClose` shutdown.
4. **Server-Enforced Visiting Permissions (`PUBLIC`, `FRIENDS_ONLY`, `PRIVATE`) with Non-Yielding Cached Boundary Guard**: Resolves friendship status asynchronously outside `Heartbeat` via `Player:IsFriendsWithAsync()` into a deduplicated, TTL-expiring (`120s` default) server cache keyed by `(visitorUserId, ownerUserId)`. Both `canPlayerEnterPlot()` and `enforcePlotBoundaries()` (connected to `RunService.Heartbeat`) are strictly synchronous, cache-only, and fail-closed whenever friendship status is unknown or expired.
5. **Non-Destructive Data Integration (`Schema v1 -> v2`)**: Extends `ProfileSchema` (`CURRENT_SCHEMA_VERSION = 2`) with `plotPreferences = { defaultAccessMode, preferredPlotIndex }` and adds a `v1 -> v2` migration in `ProfileMigrations.luau` that preserves 100% of existing player `wallet`, `cityLayout`, `progression`, `garage`, `settings`, and `processedReceipts` data.
6. **Provisional Cross-Platform `Vide` HUD (`PlotHud` + `PlotController`)**: Responsive PC/mobile/tablet `ScreenGui` (`MCT_PlotHud`) with `>= 48px` touch targets displaying the player's assigned plot, owner name, live access status badge, `Public` / `Friends` / `Private` permission selector, `My Plot` / `Hub` quick travel, 8-plot city directory with `Visit` actions, and notification toasts.

---

## 2. Environment Previews (Headless True-Geometry Renders)

> **Engineering Honesty Note**: Because the execution environment and GitHub Actions (`ubuntu-latest`) are headless Linux containers without a GUI Roblox Studio binary, these two images are **not** Roblox Studio viewport screenshots. Instead, they were rendered programmatically by executing `CityWorldBuilder.luau` and `PlotService.luau` on Official Luau and projecting the exact `317` live `BasePart` coordinates, sizes, transparencies, and colors generated inside `Workspace.CityWorld` (with sample server state: `Plot 1` `PUBLIC`, `Plot 2` `FRIENDS_ONLY`, `Plot 3` `PRIVATE`, `Plots 4..8` `UNCLAIMED`).

### Orthographic Top-Down Plan View
![Phase 1 Orthographic World Plan View](images/phase1_topdown_map.png)

### Isometric 3D Greybox Projection
![Phase 1 Isometric 3D Greybox Preview](images/phase1_isometric_3d.png)

---

## 3. World Layout & Eight Player Plots Architecture

| Zone / Element | World Coordinates `(X, Y, Z)` | Footprint `(X × Z)` | Purpose & Phase 1 Details |
| :--- | :--- | :--- | :--- |
| **Central Hub Plaza** | `(0, 0.5, 0)` | `120 × 120` studs | Raised plaza deck, central fountain & monument spire, 4 benches |
| **Hub `SpawnLocation`** | `(0, 0.85, 36)` (spawn at `Y = 3.5`) | `18 × 18` studs | Neutral player spawn facing North toward central monument |
| **Inner Ring & 4 Avenues** | Ring `±82`, N/S/E/W corridors `±232` | `44`-stud road width | Smooth asphalt roads, yellow dashed centerlines, `8`-stud raised sidewalks |
| **Auto Dealership (NE)** | `(156, 0.2, -156)` | `88 × 88` studs | Placeholder showroom, glass facade, 2 vehicle display podiums, sign |
| **Business District (NW)** | `(-156, 0.2, -156)` | `88 × 88` studs | 3 stepped commercial greybox towers (`52`, `38`, `26` studs tall), sign |
| **Civic Annex & Park** | `(156, 0.2, 156)` / `(-156, 0.2, 156)` | `76 × 76` studs | Balancing Southeast civic hall greybox & Southwest green space |
| **Streetscape Props** | Symmetric along Plaza & 4 avenues | `20` lights, `16` trees, `5` signs | `PointLight` streetlamps, 2-tier canopy planter trees, avenue signs |
| **`plot_1` (North West)** | `(-82, 0, -268)` | `96 × 96` studs | Bounds `X[-130..-34], Z[-316..-220]`, entrance `(-38, 3.5, -268)` |
| **`plot_2` (North East)** | `(82, 0, -268)` | `96 × 96` studs | Bounds `X[34..130], Z[-316..-220]`, entrance `(38, 3.5, -268)` |
| **`plot_3` (East North)** | `(268, 0, -82)` | `96 × 96` studs | Bounds `X[220..316], Z[-130..-34]`, entrance `(268, 3.5, -38)` |
| **`plot_4` (East South)** | `(268, 0, 82)` | `96 × 96` studs | Bounds `X[220..316], Z[34..130]`, entrance `(268, 3.5, 38)` |
| **`plot_5` (South East)** | `(82, 0, 268)` | `96 × 96` studs | Bounds `X[34..130], Z[220..316]`, entrance `(38, 3.5, 268)` |
| **`plot_6` (South West)** | `(-82, 0, 268)` | `96 × 96` studs | Bounds `X[-130..-34], Z[220..316]`, entrance `(-38, 3.5, 268)` |
| **`plot_7` (West South)** | `(-268, 0, 82)` | `96 × 96` studs | Bounds `X[-316..-220], Z[34..130]`, entrance `(-268, 3.5, 38)` |
| **`plot_8` (West North)** | `(-268, 0, -82)` | `96 × 96` studs | Bounds `X[-316..-220], Z[-130..-34]`, entrance `(-268, 3.5, -38)` |

- **Expandability**: All four avenues terminate cleanly at `±360` studs so future outer rings, coastal highways, or district expansions in later phases can attach without shifting Downtown Hub or `plot_1..plot_8` coordinates.
- **Grid Alignment**: Each `96 × 96` stud plot divides evenly into `24 × 24` cells at the `4`-stud `PaddockGrid` resolution prepared in Phase 0.

---

## 4. `PlotService`, Permissions, Data Integration & Security

### `PlotService` (`src/server/Services/PlotService.luau`)
- **Lifecycle Priority**: Registered in `ServiceRegistry` at `Priority = 80` below `DataService` (`Priority = 100`). On player join, `DataService:OnPlayerAdded` loads and migrates the `ProfileStore` session first, then `PlotService:OnPlayerAdded` assigns a plot. On player leave, `ServiceRegistry` dispatches `OnPlayerRemoving` in reverse order (`PlotService` releases the temporary server plot assignment before `DataService` ends the `ProfileStore` session).
- **Persistence-Verified Atomic Allocation & Overflow Rules**:
  - Tracks active assignments in `plotIdByUserId: { [number]: string }` plus in-flight claim guards (`claimingByUserId`, `claimingByPlotId`).
  - Executes `dataSvc.mutate(player, ...)` and verifies `mutateResult.ok == true` **before** committing any in-memory ownership state (`ownerUserId`, `ownerName`, `accessMode`, `claimTrove`, `plotIdByUserId`) or updating world signage. If persistence fails, `claimPlot` returns `{ ok = false, err = "persistence_failed:..." }`, leaving the plot completely unclaimed and available with zero partial ownership or phantom duplicate-claim state.
  - Rejects duplicate claims (`err = "duplicate_claim"`), unloaded profiles (`err = "profile_not_loaded"`), invalid plot IDs (`err = "invalid_plot"`), occupied plots (`err = "plot_occupied"`), and >8 concurrent claimants (`err = "no_plots_available"`).
  - Honors `profile.plotPreferences.preferredPlotIndex` (`1..8`) when unoccupied, otherwise falls back deterministically to the lowest unoccupied plot (`plot_1 .. plot_8`).
  - Cleans per-claim `Trove` scopes (`claimTrove:Clean()`), resets world signage to `UNCLAIMED` / `AVAILABLE PLOT`, and releases all active plots on `ProfileReleasing` and `game:BindToClose` (`manager:shutdown()`).

### Visiting Permissions, Async Friendship Cache & Non-Yielding 3D Boundary Guard
- **`PUBLIC`**: Owner and any player in the server may visit via `RequestVisitPlot` or walk onto the plot.
- **`FRIENDS_ONLY`**:
  - Uses `Player:IsFriendsWithAsync(ownerUserId)` (replacing deprecated `Player:IsFriendsWith()`).
  - Caches allow/deny boolean outcomes on the server in `friendshipCache` keyed by `(visitorUserId, ownerUserId)` (`"%d:%d"`) with a configurable TTL expiration policy (`DEFAULT_FRIENDSHIP_CACHE_TTL_SECONDS = 120.0`).
  - Deduplicates concurrent lookups for the same `(visitorUserId, ownerUserId)` pair via `inFlightFriendLookups` so simultaneous `requestVisit` and background warmup calls share a single `Player:IsFriendsWithAsync` request.
  - Performs all async friendship lookups strictly **outside** `RunService.Heartbeat` (on `requestVisit`, player join against active `FRIENDS_ONLY` plots, claiming a plot with saved `FRIENDS_ONLY` preference, and switching a plot to `FRIENDS_ONLY`).
  - Cleans up all cache entries and cancels/invalidates in-flight lookups (guarded by per-user monotonic epochs `userCleanupEpoch`) whenever either the visitor or the plot owner leaves (`onPlayerRemoving`, `releasePlotForUserId`, and `shutdown()`).
- **`PRIVATE`**: Only the plot owner (`visitor.UserId == slot.ownerUserId`) may enter or teleport to the plot.
- **Synchronous Cache-Only Gate & Fail-Closed Enforcement**:
  - `canPlayerEnterPlot()` and `enforcePlotBoundaries()` are 100% synchronous and cache-only: they never call or spawn `Player:IsFriendsWithAsync` and never yield inside `RunService.Heartbeat`.
  - Whenever friendship status is unknown (lookup still in flight, expired past TTL, or `Player:IsFriendsWithAsync` threw an error), `canPlayerEnterPlot` **fails closed** (`false, "friends_only"`), and `enforcePlotBoundaries()` ejects unauthorized characters inside `PlotBounds` (`Y` in `[-6, 120]`) to `safeEjectionPosition` on the public sidewalk with zeroed assembly velocity.

### Data Integration (`Schema v1 -> v2`)
- **Single Persistence System**: Uses the existing `DataService` + `ProfileStore` exclusively; no secondary `DataStore` was created.
- **Schema v2 Addition (`src/shared/Data/ProfileSchema.luau`)**:
  - `plotPreferences = { defaultAccessMode = "PUBLIC" | "FRIENDS_ONLY" | "PRIVATE", preferredPlotIndex = 0..8 }` (`0` = automatic).
- **Non-Destructive Migration (`src/shared/Data/ProfileMigrations.luau`)**:
  - `v0 -> v1 -> v2` step chain backfills `plotPreferences` on existing `v1` profiles without overwriting or dropping `wallet`, `cityLayout`, `progression`, `garage`, `settings`, or `processedReceipts`.
  - Validated post-migration by `ProfileSchema.validate`; if `DataService` fails to load a player's profile, `PlotService` skips plot allocation and rejects plot mutations safely.

### Network & Security Hardening
- **Zero Client Claim Endpoint**: There is intentionally **no** `ClaimPlot` remote in `Contract.Endpoints`; plot allocation is triggered solely by server lifecycle (`PlotService:OnPlayerAdded`).
- **Validated & Rate-Limited Remotes (`src/shared/Net/Contract.luau` + `Validators.luau`)**:
  - `GetPlotDirectory`: `0` args, rate-limited (`capacity = 6`, `refillPerSecond = 2`).
  - `SetPlotAccessMode`: validated by `Validators.plotAccessMode()` (`"PUBLIC" | "FRIENDS_ONLY" | "PRIVATE"`), rate-limited (`capacity = 6`, `refillPerSecond = 2`), mutates **only** `plotIdByUserId[player.UserId]`.
  - `RequestVisitPlot`: validated by `Validators.identifier(32)`, rate-limited (`capacity = 3`, `refillPerSecond = 1.0`), server-checked via `resolveFriendshipAsync` + `canPlayerEnterPlot`.
- **Sanitized Replication**: `PlotDirectoryUpdated` exposes only public plot metadata (`plotId`, `index`, `label`, `avenue`, `ownerUserId`, `ownerName`, `accessMode`) plus the recipient's `assignedPlotId` — never `ProfileStore` internals, `processedReceipts`, or other players' wallets/layouts.

---

## 5. Phase 1 Code Review Corrections Summary

| Review Finding | Resolution Implemented |
| :--- | :--- |
| **1. Deprecated `Player:IsFriendsWith()` & `Heartbeat` yielding risk** | Replaced `Player:IsFriendsWith()` with `Player:IsFriendsWithAsync()` in `PlotService.luau` (and made mock `Player:IsFriendsWith()` throw in `tests/harness.luau`). Added a `(visitorUserId, ownerUserId)` friendship cache with `120s` TTL expiration, concurrent lookup deduplication (`inFlightFriendLookups`), epoch-guarded player-leave cleanup, and async resolution strictly outside `Heartbeat`. Made `canPlayerEnterPlot()` and `enforcePlotBoundaries()` synchronous, cache-only, and fail-closed when friendship status is unknown. |
| **2. Unchecked `dataSvc.mutate()` in `claimPlot()`** | Updated `claimPlot()` to execute `dataSvc.mutate()` and verify `mutateResult.ok == true` (plus re-verify shutdown/player/slot invariants) **before** committing any in-memory slot ownership, `claimTrove`, `plotIdByUserId`, or world sign updates. Returns `persistence_failed:<reason>` on failure while keeping the plot available and preventing partial or duplicate ownership. |
| **3. `teleportCharacterTo()` look-target Z coordinate** | Fixed `CFrame.lookAt` in `teleportCharacterTo()` (`PlotService.luau`) to pass `Vector3.new(lookAt.x, pos.y, lookAt.z)` instead of `pos.z`, preserving destination, horizontal facing (`pos.y`), Hub North facing, and all 8 plot entrance orientations (`North`, `South`, `East`, `West`). Extended `tests/harness.luau` `CFrame.lookAt` to validate non-coincident `Vector3` look targets and compute orthonormal `LookVector`/`RightVector`/`UpVector` + `LookAtTarget`. |
| **4. Regression Test Coverage** | Added dedicated regression tests in `tests/specs/plot_system.spec.luau` covering async coroutine-yielding `IsFriendsWithAsync` lookups, zero API calls / zero coroutine yields inside `RunService.Heartbeat`, concurrent lookup deduplication, cached allow/deny hits, TTL expiration, fail-closed handling on in-flight & erroring lookups, visitor/owner disconnect cache & in-flight cleanup, atomic rollback when plot-preference persistence fails, and Hub + 8-plot + cardinal (`North`/`South`/`East`/`West`) + horizontal ejection CFrame orientations. |

---

## 6. Module Inventory Added / Updated in Phase 1

| Path | Role |
| :--- | :--- |
| `src/shared/Plots/PlotTypes.luau` | Strict shared types & constants for plots, bounds, access modes, and directory payloads |
| `src/shared/World/CityWorldConfig.luau` | Deterministic coordinates for Downtown Hub landmarks, roads, props, and `plot_1..plot_8` |
| `src/server/World/CityWorldBuilder.luau` | Builds `Workspace.CityWorld` (`317` anchored greybox `BasePart`s + live `SurfaceGui` signs) |
| `src/server/Services/PlotService.luau` | Server-authoritative plot manager, async `IsFriendsWithAsync` cache, non-yielding 3D boundary guard, persistence-verified `claimPlot` |
| `src/client/UI/PlotHud.luau` | Provisional cross-platform `Vide` HUD (`MCT_PlotHud`) with `>= 48px` touch controls |
| `src/client/Controllers/PlotController.luau` | Client controller wiring `ClientNet` plot remotes/events into reactive `Vide` sources |
| `src/shared/Data/ProfileSchema.luau` | Bumped `CURRENT_SCHEMA_VERSION = 2` with validated `plotPreferences` |
| `src/shared/Data/ProfileMigrations.luau` | Added non-destructive `v1 -> v2` migration preserving all existing profile data |
| `src/shared/Net/Validators.luau` | Added `Validators.plotAccessMode()` strict enum validator |
| `src/shared/Net/Contract.luau` | Protocol `0.2.0-phase1` with `GetPlotDirectory`, `SetPlotAccessMode`, `RequestVisitPlot`, `PlotDirectoryUpdated`, `ServerNotification` |
| `src/server/Services/DataService.luau` | Made `DataService:Init()` idempotent across multi-suite spec runs |
| `src/server/init.server.luau` / `src/client/init.client.luau` | Wired `PlotService` (`Priority = 80`), `PlotController` (`Priority = 50`), and remotes |
| `tests/harness.luau` & `tests/specs/plot_system.spec.luau` | Headless DataModel (`IsFriendsWithAsync`, validated orthonormal `CFrame.lookAt`, `Vide` relative requires, UI/world instances) + `8` Phase 1 spec blocks |

---

## 7. Verification & Automated Test Results

All local and GitHub Actions CI checks pass cleanly (`27 passed, 0 failed` across 6 spec files):

1. **Foundation & Governance Verification (`python3 tools/verify_foundation.py` — `4/4` PASS)**:
   - Verified 5 JSON configs & Rojo service security properties (`HttpEnabled = false`, `RespectFilteringEnabled = true`, `LoadStringEnabled = false`, `StreamingEnabled = true`, zero `FilteringEnabled`).
   - Verified TOML manifests & strict dependency whitelist (zero `Fusion` or unapproved packages).
   - Verified 13 third-party license & provenance files.
   - Verified `--!strict` header and A-Chassis isolation across all `22` authored Luau modules.
2. **Formatting & Static Analysis**:
   - **StyLua (`stylua --check`)**: PASS across all shared, server, client, and test directories.
   - **Selene (`selene src`)**: PASS (`0` errors, `0` warnings).
   - **Luau Analysis (`luau-analyze --mode=strict --solver=new`)**: PASS (`0` strict type errors and `0` unused/shadow/unreachable lint issues across all `22` authored modules; fixed multi-return `string.gsub` inside `string.format` caught by `luau-analyze`).
3. **Official Luau & Lune Automated Spec Suites (`27 passed, 0 failed` on both runtimes)**:
   - `plot_system.spec.luau` (`8` comprehensive test blocks):
     - Downtown Hub greybox & 8-plot spatial non-overlap / road-access / live `SurfaceGui` signage verification.
     - Simultaneous 8-player allocation, 9th-player overflow rejection, duplicate claim prevention, unloaded-profile rejection, and disconnect release + slot reuse.
     - `PUBLIC`, `FRIENDS_ONLY`, and `PRIVATE` server permission checks, unauthorized `RequestVisitPlot` rejection, continuous 3D walk-in/teleport boundary ejection, and immediate ejection upon tightening access mode.
     - `DataService` `v2` persistence across rejoin (restoring preferred plot & access mode while preserving `wallet.cash = 48000`, `progression.level = 5`, and `cityLayout.pieces`) plus `shutdown()` cleanup.
     - `ServerNet` payload validation, spoofing rejection, per-player rate limiting, and `PlotHud` (`Vide`) reactive UI mounting & callback flow.
     - Asynchronous `Player:IsFriendsWithAsync` coroutine lookup outside `Heartbeat`, non-yielding `Heartbeat` boundary enforcement (`0` API calls inside `Heartbeat`), concurrent lookup deduplication, cached allow/deny hits, `30s` TTL expiration, fail-closed handling on pending/throwing lookups, and visitor/owner disconnect cache + mid-flight cleanup.
     - Failed `DataService.mutate` rollback during `claimPlot`, verifying `persistence_failed` error return, zero partial ownership state, plot availability for subsequent players, and clean recovery once persistence succeeds.
     - Validated `CFrame.lookAt` Hub travel, all 8 plot entrances (`North`, `South`, `East`, `West` cardinal facing directions), and horizontal `pos.y` facing preservation during boundary ejection.
   - Phase 0 Regression Suites (`19/19` PASS): `net_validation.spec.luau`, `paddock_grid.spec.luau`, `profile_data.spec.luau` (including `v1 -> v2` non-destructive migration preservation check), `service_bootstrap.spec.luau`, `vehicle_security.spec.luau`.
4. **Rojo Place Compilation & XML Security Audit (`tools/verify_rbxlx.py`)**:
   - `rojo build default.project.json -o build/modern-city-tycoon.rbxlx`: PASS (zero A-Chassis instances leaked into main game place).
   - `rojo build achassis-sandbox.project.json -o build/achassis-sandbox.rbxlx`: PASS.
5. **GitHub Actions CI**:
   - Full `Architecture & Validation Gate` workflow passing end-to-end on `arena/a75f39cf-modern-city-tycoon`.

---

## 8. Scope Boundaries Respected & Remaining Limitations

### Scope Boundaries Strictly Enforced
- **No full building placement system** implemented (deferred to Phase 2+).
- **No economy loop / passive income ticks** implemented.
- **No vehicle spawning or driving** implemented (`AChassisVendor` remains isolated outside `default.project.json`).
- **Experience not published** to Roblox production.
- **Phase 2 has not been started**.

### Honest Remaining Limitations & Recommended Studio Smoke Check
1. **No Interactive Roblox Studio Playtest Executed in Headless Linux**:
   - Neither this Linux container nor `ubuntu-latest` GitHub Actions can launch the Windows/macOS Roblox Studio desktop GUI. Consequently, live character walk-feel, camera framing, `SurfaceGui` text legibility under Roblox lighting, and mobile touch ergonomics have been verified via automated headless specs, `.rbxlx` builds, and true-coordinate geometric renders rather than an interactive Studio session.
   - **Recommended 2-minute Studio check on Windows/macOS**: Build `rojo build default.project.json -o build/modern-city-tycoon.rbxlx`, open in Roblox Studio, run a 2–3 player **Local Server** test, toggle `Public` / `Friends` / `Private` in `MCT_PlotHud`, test `Visit (8)` -> `Visit`, and confirm character ejection when walking onto another player's `Private` plot.
2. **Provisional UI Scope**:
   - `PlotHud.luau` is intentionally lightweight and provisional on `Vide 0.4.1` so future HUD expansions (building toolbar, economy indicators, dealership UI) can compose cleanly without coupling gameplay logic into UI components.
