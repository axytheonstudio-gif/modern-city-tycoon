# AXYTHEON — MODERN CITY TYCOON
## GitHub Research, Open-Source Audit & Technical Architecture Foundation

| Document Metadata | Details |
|---|---|
| **Project** | Modern City Tycoon (*"Build Your City. Build Your Empire."*) |
| **Studio** | AXYTHEON |
| **Target Platform** | Roblox — PC, Mobile & Tablet (Cross-Platform) |
| **Visual Direction** | Premium Stylised Roblox 3D |
| **Audit Date** | 2026-11-29 (UTC) |
| **Prepared By** | Senior Roblox Game Development Research Engineer |
| **Document Status** | **Phase 0 Research Deliverable — Awaiting Approval Before Implementation** |

---

## Executive Summary & Audit Methodology

### Scope & Verification Standard
This report evaluates **seven candidate GitHub repositories** alongside **thirteen established open-source Roblox libraries and development tools** across all six required engineering domains (Tycoon/Economy, Hybrid Building, Multiplayer, Vehicles, Data Persistence, and UI/Infrastructure).

Every metric, commit timestamp, file tree, license status, and code defect cited in this report was verified directly against `api.github.com` and raw repository source files (`.luau`, `.lua`, `.rbxlx` XML, `wally.toml`, `aftman.toml`, `roinit`) on **2026-11-29**. **No runtime Roblox Studio playtesting was executed during this research-only phase**; all technical findings below derive from direct static source-code inspection and repository forensics.

### Locked Game-Design Constraints Preserved
All architectural evaluations strictly preserve AXYTHEON's approved design decisions:
1. **Genre:** Modern City Tycoon.
2. **Building:** Hybrid building system — players unlock blueprints, purchase buildings, and choose where to place them on their city plot.
3. **Economy:** Hybrid economy combining passive property/business income and active jobs/missions.
4. **Vehicles:** Dealership purchases, progression unlocks, and optional non-pay-to-win premium cosmetics.
5. **Multiplayer:** Individual player-owned cities connected to shared multiplayer social spaces.
6. **Progression:** Hybrid progression combining player levels, net wealth, and city milestones.
7. **Visual Direction:** Premium Roblox-style 3D.
8. **Controls:** Full parity across PC, mobile, and tablet.

### Headline Audit Findings
1. **Three of the seven candidate leads fail legal/licensing checks for commercial reuse:**
   - `Shroeco/roblox-plot-framework` has **no license** (`All Rights Reserved` under default copyright) and ships only as a job-application portfolio `.rbxlx` + PDF.
   - `pranav-bt/Systems` has **no license** (`All Rights Reserved`), and static inspection of its `Placement/src/server/init.luau` module uncovered critical server-authority bypasses (`OnServerEvent` literally discards the `player` parameter and trusts client-supplied occupancy tables).
   - `officialmmt/OpenRoblox` has **no license** and distributes unverified binary `.rbxm` Studio plugins in its repository root—with commit history (`7091211`, 2026-08-17) showing prior distribution of `Moon.Animator.2.rbxm`, a paid commercial plugin.
2. **Even MIT-licensed candidate templates contain critical production bugs uncovered during code review:**
   - `DLinacre/slime-factory-tycoon` (`MIT`) contains clean service/network patterns, **but** its custom `DataManager.luau` uses Luau's shallow `table.clone(TEMPLATE)`, causing nested tables (`upgrades`, `pets`, `purchaseHistory`) to be shared by reference across new players on the same server, and its `MonetizationService.luau` wraps a non-throwing `DataManager.save` inside `pcall`, falsely reporting failed DataStore saves as succeeded during Robux `ProcessReceipt` handling.
   - `Tombeauman/roblox-grid-building-system` (`MIT`) omits plot-boundary validation on the server (`placeScript.luau`), allowing any client to place collidable parts anywhere in the world or onto other players' plots, lacks rate limiting and `typeof` validation, leaks memory on `PlayerRemoving`, and only supports PC `Mouse.Hit`.
3. **High-value foundations identified:**
   - **`lisphm/A-Chassis` (`v1.7.2-stable`, `MPL-2.0`)** is actively maintained (latest commit `2026-11-21`, 111 ★), commercially usable under file-level copyleft isolation, and includes mobile (`Tap`/`Tilt`), gamepad, and PC driving physics.
   - **`MadStudioRoblox/ProfileStore` (`Apache-2.0`, 369 ★)**, **`Sleitnick/RbxUtil` (`MIT`, 482 ★)**, **`osyrisrblx/t` (`MIT`, 337 ★)**, **`centau/vide` (`MIT`, 368 ★)**, **`littensy/charm` (`MIT`, 278 ★)**, and **`evaera/Cmdr` (`MIT`, 556 ★)** provide battle-tested, commercially permissive infrastructure.
   - **`Provokke/paddock` (`MIT`, 221 Lune tests)** and **`completelyhazel/LibreGrid` (`MIT`, 14 ★)** provide clean, `--!strict` pure-Luau grid/footprint math and plot-relative layout patterns suitable for adaptation into our hybrid blueprint building system.
4. **Active supply-chain threat detected on GitHub:** Live GitHub searches for *"roblox tycoon"* surfaced coordinated star-botted repositories (~70–72 ★, 0 forks, pushed `2026-11-29`, e.g., `pogogt12/slime-tycoon-forge`) containing **zero `.luau` files**, obfuscated `.github/` payloads, and SVG download buttons pointing to external pages. Strict dependency whitelisting is mandatory.

---

## Deliverable 1 — Repository Catalogue

### 1A. Candidate Leads (From Research Brief)

| # | Repository & URL | Author | Purpose | SPDX License & Commercial Use | Last Meaningful Update & Status | Stars / Forks / Issues | Relevance to Modern City Tycoon |
|---|---|---|---|---|---|---|---|
| 1 | **[DLinacre/slime-factory-tycoon](https://github.com/DLinacre/slime-factory-tycoon)** | `DLinacre` (David Linacre) | Idle clicker/tycoon template with service locator, declarative remotes, DataStore wrapper, mobile code UI, and Python balance simulator | **MIT** — Commercial use permitted | Code commit `2026-08-29`; CI bump `2026-10-01` (Recent single-author template) | ★ 2 / ⑂ 0 / 3 open issues | **Medium-High** — Architecture (`ServiceRegistry`, `Net`, single-tick economy loop, CI balance sim) is relevant; core gameplay (clicker/rebirth/pets) and buggy `DataManager` are not |
| 2 | **[Tombeauman/roblox-grid-building-system](https://github.com/Tombeauman/roblox-grid-building-system)** | `Tombeauman` | Early-stage grid wall/floor/door placement prototype for a cinema tycoon | **MIT** — Commercial use permitted | `2026-09-14` (All 4 commits within 72 mins on creation day; dormant) | ★ 0 / ⑂ 0 / 0 open issues | **Low-Medium** — Demonstrates ghost preview & corner fillers, but targets wall/floor drawing rather than whole-building blueprints and has severe server security flaws |
| 3 | **[Shroeco/roblox-plot-framework](https://github.com/Shroeco/roblox-plot-framework)** | `Shroeco` | Portfolio showcase (`.rbxlx` + PDF) of server-authoritative plot claiming and single-part object placement | **NONE (`null` — All Rights Reserved)** — **Commercial use NOT permitted** | `2026-09-11` (2 upload commits in 10 mins; static portfolio piece) | ★ 0 / ⑂ 0 / 0 open issues | **None (Legally Blocked)** — Unlicensed portfolio `.rbxlx`; cannot be reused commercially |
| 4 | **[pranav-bt/Systems](https://github.com/pranav-bt/Systems)** | `pranav-bt` (Pranav) | Monorepo of 16 Luau packages (NPC AI, HTN, Perception, Pathfinding, LagComp, Zone, ObjectPool, Trading, Companions, Placement) + Lune test suite | **NONE (`null` — All Rights Reserved)** — **Commercial use NOT permitted** | `2026-10-14` (Showcase push; dormant since) | ★ 0 / ⑂ 2 / 0 open issues | **None for Code Reuse (Legally Blocked)** — Unlicensed; additionally, its `Placement` package has critical server-authority vulnerabilities |
| 5 | **[lisphm/A-Chassis](https://github.com/lisphm/A-Chassis)** | `lisphm` & contributors | Official open-source Roblox automobile & motorcycle physics chassis kit (`v1.7.2-stable`) with plugin architecture & mobile/gamepad/PC controls | **MPL-2.0** — Commercial use permitted (file-level copyleft on modified A-Chassis files only) | `2026-11-21` (Actively maintained; stable release `v1.7.2-stable` on `2026-03-19`) | ★ 111 / ⑂ 17 / 4 open issues | **High** — Proven Roblox vehicle physics foundation with built-in mobile controls; requires custom server-authoritative Dealership/Garage/CollisionGroup layer |
| 6 | **[officialmmt/OpenRoblox](https://github.com/officialmmt/OpenRoblox)** | `officialmmt` (Melih) | Curated Markdown directory of Roblox OSS libraries/tools, bundled with binary `.rbxm` Studio plugin uploads | **NONE (`null`) + Binary Plugin Copyright Risk** | `2026-08-17` (Commit `7091211` deleted paid plugin `Moon.Animator.2.rbxm`; 4 `.rbxm` binaries remain) | ★ 3 / ⑂ 2 / 2 open issues | **Reference Index Only** — `README.md` is a useful bibliography of upstream OSS repos; binary `.rbxm` files must be strictly rejected |
| 7 | **[rib3ye/RoInit](https://github.com/rib3ye/RoInit)** | `rib3ye` | One-file Bash CLI (`roinit`) scaffolding Rokit, Rojo, Wally, Selene, StyLua, Lune, CI, and an in-tree `Order` module loader | **MIT** — Commercial use permitted | `2026-04-24` (2 commits on creation day; dormant 7 months) | ★ 0 / ⑂ 0 / 0 open issues | **Low-Medium** — Useful reference for `rokit.toml`/CI config, but embeds a custom `shared("...")` loader that breaks `--!strict` Luau static typing |

---

### 1B. Vetted Open-Source Alternatives & Ecosystem Foundations

| Domain | Repository & URL | Author / Org | Purpose | SPDX License | Last Push & Status | Stars / Forks | Relevance |
|---|---|---|---|---|---|---|---|
| **Persistence** | **[MadStudioRoblox/ProfileStore](https://github.com/MadStudioRoblox/ProfileStore)** | `MadStudioRoblox` (`loleris`) | Session-locked `DataStoreService` persistence with `MessagingService` lock-release, autosave, `BindToClose`, and schema reconciliation | **Apache-2.0** (Commercial OK) | `2025-07-31` (Mature, stable successor to `ProfileService`) | ★ 369 / ⑂ 72 | **Critical** — Industry-standard data-loss & duplication prevention |
| **Core Utils** | **[Sleitnick/RbxUtil](https://github.com/Sleitnick/RbxUtil)** | `Sleitnick` (Stephen Leitnick) | Modular Luau utility library (`Trove` cleanup, `Signal`, `TableUtil`, `Timer`, `Comm`) | **MIT** (Commercial OK) | `2026-11-21` (Actively maintained) | ★ 482 / ⑂ 126 | **High** — Deterministic memory cleanup (`Trove`) for dynamic plots & vehicles |
| **Validation** | **[osyrisrblx/t](https://github.com/osyrisrblx/t)** | `osyrisrblx` | Composable runtime typechecker (`NaN`-safe numbers, bounded strings, Vector3/CFrame/struct schemas) | **MIT** (Commercial OK) | `2025-03-11` (Feature-complete, stable) | ★ 337 / ⑂ 44 | **High** — Zero-trust server validation on every client `RemoteEvent` |
| **UI State** | **[littensy/charm](https://github.com/littensy/charm)** | `littensy` | Fine-grained atomic reactive state management for Luau (`--!strict`) | **MIT** (Commercial OK) | `2026-11-27` (Actively maintained) | ★ 278 / ⑂ 23 | **High** — Clean client HUD reactivity (cash, XP, blueprints, dealership) |
| **UI View** | **[centau/vide](https://github.com/centau/vide)** *(Alt: **[dphfox/Fusion](https://github.com/dphfox/Fusion)**)* | `centau` *(Alt: `dphfox`)* | Lightweight reactive declarative UI library for Luau with zero Virtual-DOM overhead | **MIT** (Commercial OK) | `2026-10-26` (`Fusion`: `2026-02-02`) | ★ 368 / ⑂ 65 (`Fusion`: ★ 828) | **High** — Responsive code-driven PC/Mobile/Tablet UI paired with `Charm` |
| **Motion** | **[Roblox/otter](https://github.com/Roblox/otter)** | `Roblox` (Official) | Spring-physics UI animation library | **MIT** (Commercial OK) | `2026-09-02` (Official mirror, maintained) | ★ 23 / ⑂ 7 | **Medium** — Smooth, tactile mobile/PC UI transitions (if not using `Vide` springs) |
| **Dev Console** | **[evaera/Cmdr](https://github.com/evaera/Cmdr)** | `evaera` | Extensible developer & live-ops command console with server `BeforeRun` auth hooks | **MIT** (Commercial OK) | `2026-11-26` (Actively maintained) | ★ 556 / ⑂ 157 | **High** — Safe QA testing for economy, blueprints, vehicles, and moderation |
| **Grid Building** | **[Provokke/paddock](https://github.com/Provokke/paddock)** | `Provokke` | `--!strict` Luau plot claiming, `w×d` footprint grid placement, rotation, undo, and layout serialization with 221 Lune specs | **MIT** (Commercial OK) | `2026-11-25` (New, well-tested) | ★ 0 / ⑂ 0 | **Medium-High** — Clean pure-Luau `Layout.luau` + `Grid.luau` reference/adaptation base |
| **Grid Math** | **[completelyhazel/LibreGrid](https://github.com/completelyhazel/LibreGrid)** | `completelyhazel` | Lightweight (~130 LoC) `--!strict` raycast-to-grid `CFrame` calculation (`GetCFrameFromRay`) | **MIT** (Commercial OK) | `2025-03-22` (Stable utility) | ★ 14 / ⑂ 0 | **Medium** — Clean ray-based CFrame snapping compatible with PC mouse & mobile touch rays |
| **Toolchain** | **[rojo-rbx/rokit](https://github.com/rojo-rbx/rokit)** + **[rojo-rbx/rojo](https://github.com/rojo-rbx/rojo)** + **[UpliftGames/wally](https://github.com/UpliftGames/wally)** + **[Kampfkarren/selene](https://github.com/Kampfkarren/selene)** + **[JohnnyMorganz/StyLua](https://github.com/JohnnyMorganz/StyLua)** + **[lune-org/lune](https://github.com/lune-org/lune)** | Community / Official Orgs | Standard Rust-based Roblox CLI toolchain: version pinning, Studio sync, package management, linting, formatting, and headless Luau testing | **MIT** (`rokit`) / **MPL-2.0** (CLI binaries only — zero copyleft impact on game source) | All pushed `2026-09` to `2026-10` (Actively maintained) | ★ 524 to ★ 2,360 | **Critical** — Professional GitHub + Roblox Studio engineering workflow |

---

### 1C. Flagged Malicious / Suspicious Repositories Encountered During Research

During live GitHub searches (`tycoon roblox stars:>5`) on `2026-11-29`, our audit uncovered an active wave of **star-botted malware/SEO-trap repositories** impersonating Roblox tycoon frameworks:

| Suspicious Repository | Observed Metrics (`2026-11-29`) | Forensic Evidence | Verdict |
|---|---|---|---|
| `pogogt12/slime-tycoon-forge` | ★ 72 / ⑂ 0 / `license: null` / pushed `2026-11-29` | Contains **zero `.luau` files**; rewrites `DLinacre/slime-factory-tycoon`'s README via LLM ("Viscosity Engine"), hides random-named payloads (`.github/jXZMpBZMlnTjCXl`, `.github/workflows/xpPrCmcNDfjdow.yml`), and renders an SVG `Download` button linking out to external GitHub Pages | **MALICIOUS / BLOCK** |
| `Arshispro/luau-tycoon-core`, `abdulazizalmoustafa2002-ops/tycoon-recipe-forge-inventory-suite`, `hudant009/recipe-flow-forge` | ★ 70 each / ⑂ 0 / `license: null` / all pushed `2026-11-29` within 3 hours | Identical star-botted 70-star / 0-fork signature targeting *"Roblox Tycoon 2026"* search queries | **MALICIOUS / BLOCK** |

---

## Deliverable 2 — Technical Evaluation (10-Point Mandatory Audit)

### Candidate 1: `DLinacre/slime-factory-tycoon`
1. **Existence & Author:** Confirmed (`https://github.com/DLinacre/slime-factory-tycoon`), authored by David Linacre (`DLinacre`).
2. **License & Commercial Permissions:** `MIT License` (`LICENSE` verified). Full commercial reuse, modification, and closed-source distribution allowed with copyright notice retention.
3. **Last Update & Maintenance:** Created `2026-07-31`; last human feature commit `2026-08-29`, Dependabot CI bumps `2026-10-01`. Clean single-author template, low ongoing churn.
4. **Community Activity:** 2 stars, 0 forks, 3 open issues. Low external battle-testing despite polished presentation.
5. **Source-Code Quality & Architecture:** All 23 Luau modules use `--!strict`. `src/shared/ServiceRegistry.luau` (~110 LoC) cleanly separates `:init()`, `:start()`, `:onPlayerAdded()`, and `:onPlayerRemoving()` with slow-boot warnings (`>50ms`). `src/shared/Net.luau` (~180 LoC) centralises every `RemoteEvent` declaration alongside per-argument validators and per-player cooldowns.
6. **Dependencies & Compatibility:** Zero runtime Wally dependencies; pins `rojo@7.4.4`, `selene@0.27.1`, `stylua@0.20.0`, and Python 3 (`tools/balance_sim.py`). Note: uses `aftman.toml` (`aftman` is largely superseded by `rokit`).
7. **Security & Multiplayer Risks (CRITICAL DEFECTS FOUND IN AUDIT):**
   - **Cross-player data corruption via shallow clone (`src/server/Services/DataManager.luau`, lines 61–67 & 91):** `old = old or table.clone(TEMPLATE)` uses Luau's **shallow** `table.clone()`. Every nested table in `TEMPLATE` (`upgrades`, `pets`, `equipped`, `purchaseHistory`, `inventory`, `stats`) is copied **by reference** across newly joined players on the same server, leaking mutations across players and corrupting `TEMPLATE` in memory.
   - **False-positive receipt confirmation (`src/server/Services/MonetizationService.luau`, lines 117–129):**
     - `local ok, err = pcall(grantProduct, player, name)` ignores `grantProduct`'s boolean `false` return value (`ok` remains `true` whenever `grantProduct` returns `false` without throwing).
     - `local saved = pcall(DataManager.save, player, false)` **always returns `saved = true`** because `DataManager.save` catches errors internally via `retry()` and returns `nil` rather than throwing—meaning if `DataStoreService` is throttled or down, `ProcessReceipt` still returns `Enum.ProductPurchaseDecision.PurchaseGranted` after failing to persist!
     - `grantProduct` mutates player currency in memory *before* verifying save success, with no rollback on save failure.
   - **Session lock stale window (`LOCK_TIMEOUT = 300s`):** Lacks `MessagingService` cross-server lock-release handoff, forcing players whose server crashed or who server-hopped quickly to be kicked for up to 5 minutes.
8. **Performance Considerations:** Strong server loop discipline—`EconomyService.luau` uses **one shared loop** for passive income across all players and throttles `StateSync` to `4 Hz` (`0.25s`), avoiding per-player thread/remote storms on mobile.
9. **Documentation & Testing:** Extensive documentation (`README.md`, `SECURITY.md`, `OPTIMISATION.md`) plus `tools/balance_sim.py` and `tools/test_game.py` static checks; no Lune Luau unit tests.
10. **Suitability for Modern City Tycoon:** Gameplay loop is an idle clicker ("tap vat → Goo → rebirth → hatch pets"), not a spatial city tycoon. **Adapt** its lightweight `ServiceRegistry`, declarative `Net` pattern, single-loop income ticker, and CI economy simulator concept; **reject** its `DataManager` and rewrite `ProcessReceipt` safely on top of `ProfileStore`.

---

### Candidate 2: `Tombeauman/roblox-grid-building-system`
1. **Existence & Author:** Confirmed (`https://github.com/Tombeauman/roblox-grid-building-system`), authored by `Tombeauman`.
2. **License & Commercial Permissions:** `MIT License` (`LICENSE` verified). Commercially permissive.
3. **Last Update & Maintenance:** Created and last updated `2026-09-14` within a 72-minute window (`Add files via upload`). Unmaintained snapshot of an unfinished project.
4. **Community Activity:** 0 stars, 0 forks, 0 issues.
5. **Source-Code Quality & Architecture:** Untyped Luau (no `--!strict`), inconsistent naming (`clientbuildsys.luau`, `placeScript.luau`), hardcoded test parts (`Wall`, `Floor`, `Door`), no Rojo `default.project.json`. Designed for freeform wall-dragging (`wallUtils.luau`) rather than placing authored 3D city buildings/blueprints.
6. **Dependencies & Compatibility:** Expects manually created Studio objects (`ReplicatedStorage.placeRequest`, `ServerStorage.plotTemplates.Level1Plot`, `PlayerGui.ScreenGui.bulldozeButton`) not included in the repository—cannot build or run standalone.
7. **Security & Multiplayer Risks (CRITICAL VULNERABILITIES FOUND IN `placeScript.luau`):**
   - **Zero plot-boundary enforcement:** `placeValidator.isPositionValid` only calls `workspace:GetPartBoundsInBox` for part collisions and **never checks whether `rawPosition` lies inside `plotState.playerPlots[player]`**. Any exploiter can place anchored, collidable walls/floors anywhere in the world or directly inside other players' cities.
   - **Zero remote argument validation & zero rate limiting:** Passing non-`Vector3` values throws unhandled server errors; passing `startPos == endPos` in `placeShapeRequest` produces `NaN` (`(endPos - startPos).Unit`) CFrames; spamming remotes floods `GetPartBoundsInBox` and `Instance.new("Part")`.
   - **Cross-player floor-grid griefing & memory leaks:** `occupiedFloorTiles` is a single global table keyed by world `"X,Z"`. In `bulldozeRequest` (lines 76–86), `occupiedFloorTiles[floorKey] = nil` executes *before* checking `table.find(serverPlacedParts[player], targetPart)`, letting any player corrupt other plots' occupancy state. Neither `serverPlacedParts[player]`, `undoActions[player]`, nor `occupiedFloorTiles` is cleaned up on `PlayerRemoving`.
8. **Performance Considerations:** Spawns individual `4×1×4` `Part` instances per dragged floor cell (up to 100 parts per remote fire) without greedy meshing or object caps, rapidly inflating part counts on mobile devices.
9. **Documentation & Testing:** Brief `README.md` with 3 screenshots; zero automated tests; missing required Studio assets.
10. **Suitability for Modern City Tycoon:** Poor fit. Targets Sims/Bloxburg-style wall drawing rather than Modern City Tycoon's approved **hybrid blueprint + building placement** design, lacks mobile support (`player:GetMouse()`), lacks persistence, and requires a ground-up security rewrite.

---

### Candidate 3: `Shroeco/roblox-plot-framework`
1. **Existence & Author:** Confirmed (`https://github.com/Shroeco/roblox-plot-framework`), authored by `Shroeco`.
2. **License & Commercial Permissions:** **NO LICENSE (`license: null`)**. Under international copyright law and GitHub Terms of Service, unlicensed public repositories default to **All Rights Reserved** (viewing/forking on GitHub only; zero commercial copy/adapt/distribute rights).
3. **Last Update & Maintenance:** Uploaded `2026-09-11` (`RSPortfolio/` folder—explicitly a job-application portfolio submission); zero updates since.
4. **Community Activity:** 0 stars, 0 forks, 0 issues.
5. **Source-Code Quality & Architecture:** Distributed exclusively as a monolithic `.rbxlx` XML place file (`172 KB`) and `Documentation.pdf` (`247 KB`) with no Rojo source tree. Inspection of the embedded scripts (`PlotService`, `Server`) shows clean basic defensive checks (finite `Vector3`, `NaN` rotation guard, rotated bounding-box plot containment, `0.1s` cooldown), but hardcoded to 4 static plots (`Plot1`–`Plot4`) and single `BasePart` templates (`Chair`, not `Model` assemblies).
6. **Dependencies & Compatibility:** Incompatible with Rojo/Git source-control workflows without manual extraction.
7. **Security & Multiplayer Risks:** Rejects `Model` buildings (`not objectTemplate:IsA("BasePart")`), does not check part-to-part overlap between placed items, and has no data persistence.
8. **Performance Considerations:** Tested only to ~100 simple `BasePart` chairs across 4 plots.
9. **Documentation & Testing:** Includes `Documentation.pdf` and 3 hardcoded Studio test scripts (`if player.Name ~= "Player1" then return end`).
10. **Suitability for Modern City Tycoon:** **Legally unusable (unlicensed)** and technically limited to single-part placement. Must be rejected.

---

### Candidate 4: `pranav-bt/Systems`
1. **Existence & Author:** Confirmed (`https://github.com/pranav-bt/Systems`), authored by Pranav (`pranav-bt`).
2. **License & Commercial Permissions:** **NO LICENSE (`license: null`)**. Verified across the entire file tree (`README.md`, `CONVENTIONS.md`, `CLAUDE.md`, and all 16 subfolders)—there is no `LICENSE` file or permissive grant anywhere. **Legally unusable in a commercial game** without obtaining a separate signed/published license from the author.
3. **Last Update & Maintenance:** Created and pushed on `2026-10-14` (`Remove four narrow packages; drop shipped-game names from the docs`); dormant since.
4. **Community Activity:** 0 stars, 2 forks, 0 issues.
5. **Source-Code Quality & Architecture:** High engineering sophistication across the AI (`Bots`, `HTN`, `Perception`, `Pathfinding`, `TacticalQuery`), `Zone`, `ObjectPool`, and `Trading` modules (~17,000 LoC with dependency injection and frame-budgeted schedulers). **However**, quality is uneven: `Placement` mixes `.lua` and `.luau` files, lacks strict typing, and was excluded from the headless test suite.
6. **Dependencies & Compatibility:** 15 packages are zero-dependency; `Placement` depends on `nezuo/spark@0.3.0` via Wally and mounts server code inside `ReplicatedStorage.Placement` (exposing server implementation logic to client bytecode decompilers!).
7. **Security & Multiplayer Risks (CRITICAL VULNERABILITIES IN `Placement/src/server/init.luau`):**
   - **Line 230 — `remotePlaceItem.OnServerEvent:Connect(function(_, data)`:** Literally discards the `player` argument (`_`)! Zero plot ownership check, zero currency/blueprint check, zero rate limiting, and zero schema validation on `data`.
   - **Client-controlled validation bypass (Lines 241–252):** Loops over client-supplied `data.occupiedCellsToCheck`; an exploiter sending `occupiedCellsToCheck = {}` skips `CanPlaceItem` completely and spawns any model in `modelsSource` at any `CFrame` in `workspace`.
   - **Arbitrary world deletion & remote relay amplification (Lines 231–239):** Any client sending `{ deleteMode = true, hitObject = <any placed model> }` destroys any player's placed building, and `remotePlaceItem:FireAllClients(data)` broadcasts unvalidated client tables to all connected clients.
   - **Broken deletion logic (Lines 214–221):** Calls `table.remove(itemDef)` on a dictionary and checks `#PlacementData.voxelPlacementData[voxelCoord] == 0` on a dictionary (`{ Occupied = ..., itemDefs = {} }`), which always evaluates to `0` in Luau and prematurely clears `Occupied = false`.
8. **Performance Considerations:** `CollisionCheckForOverlaps` clones the entire `Model` into `workspace`, iterates `GetDescendants()` three times, enables collisions, calls `GetTouchingParts()`, and destroys the clone **per occupied voxel cell**—an $O(V \times P)$ server spike per placement request.
9. **Documentation & Testing:** Strong per-package `README.md` files and 1,097 Lune checks across 11 packages, **explicitly excluding `Placement`** (*"Perception, TacticalQuery, HTN, Placement and Units don't have dedicated suites yet"*).
10. **Suitability for Modern City Tycoon:** **Reject for code reuse** due to missing license (`All Rights Reserved`) and severe `Placement` server vulnerabilities. Only the high-level engineering concept of running headless Lune unit tests with a deterministic clock shim should be noted.

---

### Candidate 5: `lisphm/A-Chassis`
1. **Existence & Author:** Confirmed (`https://github.com/lisphm/A-Chassis`), maintained by `lisphm` and community contributors as the official modern A-Chassis repository.
2. **License & Commercial Permissions:** **`MPL-2.0` (Mozilla Public License 2.0)** (`LICENSE` verified). **Commercially permitted.** MPL-2.0 is a *file-level* weak copyleft license (Section 1.10 / 3.3):
   - AXYTHEON's own game scripts (Dealership, Garage, Economy, Building, UI, even custom A-Chassis plugin scripts placed in separate files) remain **100% proprietary**.
   - Only direct edits to MPL-2.0-licensed A-Chassis files (`Drive.luau`, `Initialize.luau`, `A-Chassis Tune.luau`, etc.) remain covered by MPL-2.0, requiring preservation of license notices and source availability of those specific modified chassis files if distributed externally.
3. **Last Update & Maintenance:** Actively maintained—created `2023-12-11`, stable release `v1.7.2-stable` published `2026-03-19`, latest commits on `main` pushed `2026-11-21` (8 days prior to audit).
4. **Community Activity:** 111 stars, 17 forks, 4 open issues, active Discord community, deployed in hundreds of live Roblox experiences.
5. **Source-Code Quality & Architecture:** Mature, domain-proven vehicle simulation (`Initialize.luau` server rig builder, `Drive.luau` ~51 KB client physics/drivetrain loop, `A-Chassis Tune.luau` declarative tuning table, modular `Plugins/` architecture). Uses legacy non-strict Luau patterns (`ValueBase` instances under `values`, script cloning into `PlayerGui`) rather than modern reactive UI, so it benefits from clean encapsulation behind a server `VehicleService` wrapper.
6. **Dependencies & Compatibility:** Self-contained Luau + Roblox constraints; released as `.rbxm` in GitHub Releases (`v1.7.2-stable`) alongside raw `.luau` scripts in `Scripts/` for Rojo tracking. Pin to **`v1.7.2-stable`** rather than bleeding-edge `main` (`README.md` notes a known steering-shift issue on `"New"` steering mode in beta).
7. **Security & Multiplayer Risks:**
   - **Client Physics Network Ownership:** Roblox vehicles assign network ownership of the unanchored assembly to the seated driver for responsive client-side steering. A malicious client in the driver's seat can teleport their car or apply extreme angular velocity ("car flinging") to knock other players off the map.
   - **Required Mitigations:**
     1. Assign all vehicle parts to a dedicated `Vehicles` `CollisionGroup` configured **non-collidable with `Players`** (and optionally non-collidable with other players' vehicles outside opt-in social zones), completely neutralizing player-fling exploits.
     2. Enforce server-side speed/teleport sanity checks (`Heartbeat` distance delta + `AssemblyLinearVelocity` clamp) that despawn tampered vehicles.
     3. Keep Dealership purchasing, Garage ownership, customisation unlocks, and 1-car-per-player spawn limits **100% server-authoritative** outside A-Chassis.
8. **Performance Considerations:** Simulated tire-flex (`Scripts/Plugins/Tires/Simulated.luau`, ~20 KB) and per-wheel sound/aerodynamics plugins add client/server overhead when many cars are active. For cross-platform mobile performance, disable simulated tire-flex on low/mobile graphics tiers, strip unused plugins (`GForces`, `Aerodynamics` where unneeded), cap active vehicles to 1 per player, and auto-despawn unoccupied vehicles after 90 seconds.
9. **Documentation & Testing:** Comprehensive inline documentation (`Scripts/README.luau`, ~39 KB tuning manual) and versioned release history; Studio-tested rather than unit-tested.
10. **Suitability for Modern City Tycoon:** **Strong fit via `ADAPT`**. Built-in mobile `Tap`/`Tilt` driving modes (`Drive.luau` lines 31–38), gamepad support, and tunable arcade-to-sim handling (`A-Chassis Tune.luau`) directly accelerate System D (Vehicles) while we replace its default UI gauges with Modern City Tycoon's premium stylised HUD and build Dealership/Garage server services in-house.

---

### Candidate 6: `officialmmt/OpenRoblox`
1. **Existence & Author:** Confirmed (`https://github.com/officialmmt/OpenRoblox`), authored by Melih (`officialmmt`).
2. **License & Commercial Permissions:** **NO LICENSE (`license: null`)** + **Severe Third-Party IP/Copyright Taint** on committed `.rbxm` binaries.
3. **Last Update & Maintenance:** `README.md` reviewed `2026-08-14`; commit `7091211` on `2026-08-17` (`Delete Moon.Animator.2.rbxm`).
4. **Community Activity:** 3 stars, 2 forks, 2 open issues.
5. **Source-Code Quality & Architecture:** Not a code library—consists of a 26 KB `README.md` architectural guide plus four binary Studio plugin files (`Auto-Import.rbxm`, `Codify.rbxm`, `Roblox-Auto-Import.rbxm`, `SmartScriptSnippets-v110.rbxm`).
6. **Dependencies & Compatibility:** N/A (reference document).
7. **Security & Legal Risks (HIGH):**
   - Commit history proves the repository redistributed `Moon.Animator.2.rbxm` (a paid commercial Roblox Studio plugin) without authorization before deleting it from `HEAD` (it remains in git history), and still hosts four `.rbxm` binary plugins with zero provenance or license verification.
   - Installing unverified `.rbxm` Studio plugins grants arbitrary script execution access inside a developer's Roblox Studio environment (place backdoors, asset theft).
8. **Performance / 9. Documentation:** The Markdown `README.md` itself gives sound modern ecosystem advice (correctly steers new projects toward `Rojo`, `Wally`, `Selene`, `StyLua`, `Lune`, `ProfileStore`, `RbxUtil`, `Vide`/`Fusion`, `Charm`, and `Cmdr`, while flagging `Knit`, `Roact`, and `TestEZ` as legacy).
10. **Suitability for Modern City Tycoon:** **Consult `README.md` as a bibliography only; strictly forbid downloading or importing any files/binaries from this repository.** Always pull libraries directly from their verified upstream authors.

---

### Candidate 7: `rib3ye/RoInit`
1. **Existence & Author:** Confirmed (`https://github.com/rib3ye/RoInit`), authored by `rib3ye`.
2. **License & Commercial Permissions:** `MIT License` (`LICENSE` verified). Commercially permissive.
3. **Last Update & Maintenance:** Created and pushed `2026-04-24` (2 commits total); no updates in 7 months.
4. **Community Activity:** 0 stars, 0 forks, 0 issues.
5. **Source-Code Quality & Architecture:** Well-written 46 KB Bash generator (`roinit`), **however** it scaffolds an opinionated in-tree re-implementation of the `Order` framework (`src/framework/init.luau`) that resolves modules via a global string lookup `shared("ModuleName")` and requires custom Selene YAML overrides (`globals: shared: any: true`) just to silence linter errors. Using `shared("...") -> any` erases Luau's `--!strict` static type checking across module boundaries!
6. **Dependencies & Compatibility:** Pins `rojo@7.6.1`, `wally@0.3.2`, `selene@0.27.1`, `stylua@2.0.2`, `lune@0.8.9`, plus `Promise`, `Signal`, `Janitor`, `Jest`, and community Wally mirror `lm-loleris/profilestore`.
7. **Security & Supply-Chain Risks:**
   - `install_rokit()` pipes an unpinned GitHub `main` branch script directly into `bash` (`curl -sSf https://raw.githubusercontent.com/rojo-rbx/rokit/main/scripts/install.sh | bash`).
   - Pulls `lm-loleris/profilestore` via Wally (a third-party mirror, as acknowledged in its own generated `wally.toml` comment) rather than vendoring and hash-pinning the official `MadStudioRoblox/ProfileStore` release directly.
8. **Performance / 9. Documentation:** Detailed `README.md`, Cursor/VS Code settings, and CI template.
10. **Suitability for Modern City Tycoon:** **Reference Only**. Extract ideas from its `rokit.toml`, `stylua.toml`, `.vscode/settings.json`, and GitHub Actions CI setup, **but do not run `roinit` or adopt its untyped `Order` (`shared(...)`) loader**. Explicit Luau `require()` statements with a ~80-line typed Service/Controller bootstrapper preserve 100% `--!strict` type inference.

---

### Summary Audit of Vetted Ecosystem Replacements

| Vetted Repository | License | Maintenance & Community | Key Audit Findings & Why Selected |
|---|---|---|---|
| **[MadStudioRoblox/ProfileStore](https://github.com/MadStudioRoblox/ProfileStore)** | `Apache-2.0` | ★ 369 / ⑂ 72; pushed `2025-07-31`; authored by `loleris` | Solves every defect found in `DLinacre/slime-factory-tycoon`'s `DataManager`: deep-copies templates safely (`Reconcile`), uses `MessagingService` for rapid cross-server session-lock handoff (no 5-minute kick penalty on server hop), handles `BindToClose` cleanly, and supports `AddUserId` for GDPR right-to-erasure requests. Vendor directly from official GitHub tag rather than unverified third-party mirrors. |
| **[Sleitnick/RbxUtil](https://github.com/Sleitnick/RbxUtil)** | `MIT` | ★ 482 / ⑂ 126; pushed `2026-11-21` | Actively maintained `--!strict` modular utilities. Use **only** `Trove` (deterministic cleanup of plot buildings, vehicles, UI trees, and `RBXScriptConnection`s), `Signal` (typed internal Luau events), and `TableUtil` (safe deep-copy/freeze). Avoids mixing `Janitor`/`Maid`/`Trove`. |
| **[osyrisrblx/t](https://github.com/osyrisrblx/t)** | `MIT` | ★ 337 / ⑂ 44; pushed `2025-03-11` | Gold-standard composable runtime validator for untrusted RemoteEvent payloads (catches `NaN`, `±inf`, wrong `Instance` types, oversized strings, and malformed tables before game logic executes). |
| **[littensy/charm](https://github.com/littensy/charm)** + **[centau/vide](https://github.com/centau/vide)** | `MIT` + `MIT` | `Charm`: ★ 278, pushed `2026-11-27`; `Vide`: ★ 368, pushed `2026-10-26` | Modern, lightweight (`--!strict`) reactive client state (`Charm` atoms) + declarative UI (`Vide`, with built-in spring animations) without React-Luau's heavy virtual-DOM reconciliation overhead—ideal for 60 FPS mobile/tablet HUDs, build menus, and dealership catalogues. *(Note: `dphfox/Fusion` [`MIT`, ★ 828] is an equally viable alternative if the team already prefers Fusion syntax; pick one and never mix both.)* |
| **[evaera/Cmdr](https://github.com/evaera/Cmdr)** | `MIT` | ★ 556 / ⑂ 157; pushed `2026-11-26` | Mature developer command console. **Mandatory security rule:** register a server `Registry:RegisterHook("BeforeRun", ...)` gate restricting execution strictly to whitelisted AXYTHEON developer `UserId`s / group ranks before registering any economy or spawn commands. |
| **[Provokke/paddock](https://github.com/Provokke/paddock)** + **[completelyhazel/LibreGrid](https://github.com/completelyhazel/LibreGrid)** | `MIT` + `MIT` | `paddock`: pushed `2026-11-25`, 221 Lune tests; `LibreGrid`: ★ 14, `--!strict` | `paddock`'s `src/shared/Layout.luau` (~190 LoC) and `Grid.luau` (~70 LoC) are pure, zero-Roblox-API `--!strict` modules handling `w×d` building footprints, quarter-turn rotation, bounds/overlap/count checks, and plot-relative layout coordinates, backed by 221 headless Lune tests. Combining adapted `Layout`/`Grid` rules with `LibreGrid`-style raycast-to-grid CFrame math gives Modern City Tycoon a rock-solid, cross-platform foundation for its custom Hybrid Blueprint Building System. |

---

## Deliverable 3 — Reuse Recommendations

Every audited repository and core Modern City Tycoon subsystem is classified below using the five mandated categories (`REUSE`, `ADAPT`, `REFERENCE ONLY`, `REBUILD`, `REJECT`):

| Target Repository / Subsystem | Classification | Justification & Action Plan |
|---|---|---|
| **`MadStudioRoblox/ProfileStore`** | **REUSE** | Vendor official `Apache-2.0` module directly from `MadStudioRoblox/ProfileStore` as the single player-profile persistence engine (currency, XP, blueprints, city layout, garage, settings, receipt log). |
| **`Sleitnick/RbxUtil` (`Trove`, `Signal`, `TableUtil`)** | **REUSE** | Pull via Wally (`MIT`). Standardise on `Trove` as the single lifecycle cleanup utility across plot streaming, vehicles, jobs, and UI. |
| **`osyrisrblx/t`** | **REUSE** | Pull via Wally (`MIT`). Enforce schema & `NaN`/bounds validation at the network boundary on every client → server remote. |
| **`littensy/charm` + `centau/vide`** | **REUSE** | Pull via Wally (`MIT`). Use `Charm` for client state atoms and `Vide` for responsive PC/Mobile/Tablet UI + spring motion. |
| **`evaera/Cmdr`** | **REUSE** | Pull via Wally (`MIT`) for QA/developer commands (`grant-cash`, `unlock-blueprint`, `spawn-car`), locked behind a strict server `BeforeRun` Group/UserId check. |
| **`lisphm/A-Chassis` (`v1.7.2-stable`)** | **ADAPT** | Vendor `v1.7.2-stable` (`MPL-2.0`) in an isolated vehicle chassis module with intact license headers; configure `Vehicles` `CollisionGroup` (anti-fling), disable heavy simulated tire-flex on mobile, replace default gauges with Modern City Tycoon HUD, and wrap with custom server-authoritative Dealership/Garage/Spawn services. |
| **`Provokke/paddock` (`Grid.luau`, `Layout.luau`)** | **ADAPT** | Adapt its `MIT`-licensed pure-Luau 2D cell-footprint, quarter-turn rotation, overlap, and plot-relative serialization core to add **Blueprint unlock prerequisites**, **Building upgrade levels**, **Multi-zone city plots**, and **Mobile touch/camera placement**. |
| **`DLinacre/slime-factory-tycoon`** | **ADAPT (Patterns) / REFERENCE ONLY** | Adapt the lightweight ~100-line `ServiceRegistry` lifecycle pattern, declarative `Net` table + per-player rate limiter, single-loop passive income tick, and CI economy simulator concept. **Reject** `DataManager.luau` (shallow-clone bug) and **rewrite** `MonetizationService` receipt persistence over `ProfileStore`. |
| **`completelyhazel/LibreGrid`** | **REFERENCE ONLY** | Reference its `MIT` raycast-to-grid `CFrame` alignment math (`GetCFrameFromRay`) so the placement preview works identically with PC mouse rays and mobile touch/camera center rays. |
| **`rib3ye/RoInit`** | **REFERENCE ONLY** | Reference its `rokit.toml`, `stylua.toml`, `.vscode/settings.json`, and GitHub Actions CI pipeline structure. **Reject** its bash curl-pipe installer and untyped `Order` (`shared(...)`) loader. |
| **`Tombeauman/roblox-grid-building-system`** | **REFERENCE ONLY** | Reference visual ghost red/green feedback concept only; **do not reuse code** due to missing plot-bounds checks, memory leaks, PC-only mouse input, and wall-drawing mismatch. |
| **`officialmmt/OpenRoblox`** | **REFERENCE ONLY (README) / REJECT (`.rbxm`s)** | Use `README.md` only as an ecosystem reading list. **Strictly reject** all bundled `.rbxm` Studio plugin binaries due to unlicensed/proprietary redistribution risks. |
| **`Shroeco/roblox-plot-framework`** | **REJECT** | **Unlicensed (`All Rights Reserved`)** binary `.rbxlx` portfolio submission; legally unusable in a commercial experience. |
| **`pranav-bt/Systems`** | **REJECT** | **Unlicensed (`All Rights Reserved`)** across all 16 packages, plus critical server-authority vulnerabilities in `Placement/src/server/init.luau`. |
| **Star-botted search hits (`pogogt12/slime-tycoon-forge`, etc.)** | **REJECT** | Confirmed fake/malicious SEO-trap repositories with zero Luau source code. |
| **Core Gameplay Domain Logic** *(Hybrid Economy, Active Jobs, Blueprint Tree, Dealership/Garage, City Milestones, Visiting Permissions)* | **REBUILD (Build Cleanly In-House)** | These systems define Modern City Tycoon's proprietary gameplay loop and commercial identity; build cleanly in `--!strict` Luau on top of the vetted infrastructure above. |

---

## Deliverable 4 — Dependency Register

To prevent dependency sprawl and license contamination, Modern City Tycoon's external footprint is capped at **6 runtime Luau libraries**, **1 isolated vehicle chassis kit**, and **6 standalone CLI build tools**.

### 4A. Runtime Luau Dependencies (Shipped Inside the Roblox Experience)

| Dependency | Upstream Source | Distribution Method | SPDX License | Commercial Obligations | Reason for Inclusion |
|---|---|---|---|---|---|
| **ProfileStore** | `https://github.com/MadStudioRoblox/ProfileStore` | Vendored in `src/server/vendor/ProfileStore.luau` (pinned commit/release tag; avoids third-party Wally mirror risk) | `Apache-2.0` | Retain copyright & `Apache-2.0` notice in repo/credits; state changes if modified | Session-locked player persistence (`DataStoreService` + `MessagingService`), autosave, `BindToClose`, schema reconciliation, and GDPR UserId tagging |
| **Trove** *(from RbxUtil)* | `https://github.com/Sleitnick/RbxUtil` (`sleitnick/trove`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | Single deterministic cleanup abstraction for dynamically spawned plot buildings, vehicles, job props, and UI connections |
| **Signal** *(from RbxUtil)* | `https://github.com/Sleitnick/RbxUtil` (`sleitnick/signal`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | Lightweight typed intra-realm event bus between server services or client controllers |
| **TableUtil** *(from RbxUtil)* | `https://github.com/Sleitnick/RbxUtil` (`sleitnick/table-util`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | Safe deep-copy (`TableUtil.Copy(t, true)`) and table immutability helpers—prevents shallow-clone state bugs |
| **t** | `https://github.com/osyrisrblx/t` (`osyrisrblx/t`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | Zero-trust runtime schema & `NaN`/range validation on all incoming client `RemoteEvent`/`RemoteFunction` arguments |
| **Charm** | `https://github.com/littensy/charm` (`littensy/charm`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | Atomic, fine-grained reactive client state store driving HUD, Build Mode, Dealership, and Progression menus |
| **Vide** | `https://github.com/centau/vide` (`centau/vide`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | High-performance `--!strict` declarative UI + built-in spring animations for PC, Mobile, and Tablet interfaces |
| **Cmdr** | `https://github.com/evaera/Cmdr` (`evaera/cmdr`) | Wally (`Packages/`) | `MIT` | Retain copyright & `MIT` license notice | Developer/QA command console gated by server-side `BeforeRun` authorization |
| **A-Chassis (`v1.7.2-stable`)** | `https://github.com/lisphm/A-Chassis` | Vendored in isolated `src/shared/vendor/AChassis/` + Studio chassis rig template | `MPL-2.0` | Keep `MPL-2.0` `LICENSE` & file headers intact on A-Chassis files; keep all AXYTHEON Dealership/Garage/HUD logic in separate files; if A-Chassis core files are modified and distributed externally, provide source of those modified chassis files | Proven cross-platform (PC, Mobile `Tap`/`Tilt`, Gamepad) vehicle drivetrain & suspension physics |

> **Deliberately Excluded Runtime Dependencies (Anti-Overengineering):**
> - **No Knit / Flamework / Nevermore / Order:** Replaced by an ~80-line `--!strict` typed `ServiceLoader` / `ControllerLoader` using native `require()`.
> - **No ByteNet / Blink / Zap for Prototype:** Tycoon placements, purchases, job checkpoints, and 4 Hz economy syncs are low-frequency events (<10 packets/sec/player); a declarative `RemoteEvent` wrapper with `t` validators and rate limiters is simpler, debuggable, and bandwidth-light. Buffer IDL compilers (`Blink`) can be added later only if profiling proves a bottleneck.
> - **No Jecs / Matter ECS:** City buildings are grid-anchored state records, not 5,000 frame-simulated entities.
> - **No Promise library initially:** Luau's native `task.spawn` / `task.defer` / `task.delay` and structured `pcall` coroutines cover 100% of server/client flows without Promise wrapper stack traces (note: `Cmdr` or `RbxUtil` subpackages only pull `evaera/promise` if explicitly required).

### 4B. Development & CI Toolchain (`rokit.toml` — Build/Test Time Only)

| Tool | Upstream Repository | License | Commercial Impact | Purpose |
|---|---|---|---|---|
| **Rokit** | `https://github.com/rojo-rbx/rokit` | `MIT` | None (CLI binary) | Deterministic cross-machine CLI version manager |
| **Rojo** | `https://github.com/rojo-rbx/rojo` | `MPL-2.0` | None (Standalone compiler/sync tool; output `.rbxl` is 100% AXYTHEON IP) | Syncs Git `.luau` source tree into Roblox Studio |
| **Wally** | `https://github.com/UpliftGames/wally` | `MPL-2.0` | None (Standalone package manager binary) | Installs pinned `MIT` packages from `wally.toml` |
| **Selene** | `https://github.com/Kampfkarren/selene` | `MPL-2.0` | None (Standalone static linter binary) | Catches undefined globals, shadowing, and Luau bugs in CI |
| **StyLua** | `https://github.com/JohnnyMorganz/StyLua` | `MPL-2.0` | None (Standalone formatter binary) | Enforces uniform code formatting across the studio |
| **Lune** | `https://github.com/lune-org/lune` | `MPL-2.0` | None (Standalone headless Luau runtime) | Runs unit tests (grid placement, economy formulas, progression, receipt idempotency) in GitHub Actions in <2 seconds without Roblox Studio |

---

## Deliverable 5 — Recommended Architecture

### 5.1 Core Stack & Workflow Decisions

| Architectural Question | Recommendation | Rationale |
|---|---|---|
| **Language** | **Luau (`--!strict` mandatory on all new files)** | Native to Roblox Engine, zero transpilation mismatch (unlike `roblox-ts`), first-class Luau-LSP static analysis, and native execution in Lune headless tests. |
| **Studio + Rojo Workflow** | **Hybrid Rojo (Code-Sync) + Roblox Studio (3D Asset/Map Authoring)** | **Code** (`src/server`, `src/client`, `src/shared`) lives 100% in GitHub and syncs via `rojo serve`. **3D Assets** (city terrain, shared Downtown hub, building tier models, vehicle meshes, lighting) live in Roblox Studio (`ServerStorage.BuildingModels`, `ServerStorage.VehicleModels`, `Workspace.Plots`) validated at server boot by a `AssetManifestCheck` module so missing model names or `PrimaryPart`s fail loudly on startup. |
| **Architecture Pattern** | **Lightweight Modular Service (Server) / Controller (Client) + Pure Shared Domain Modules** | Explicit Luau `require()` imports preserve full `--!strict` autocomplete and type safety, while a minimal ~80-line `Bootstrap` runs deterministic two-phase startup (`Init()` synchronous setup → `Start()` async loops → `OnPlayerAdded`/`OnPlayerRemoving` lifecycle). |
| **Persistence** | **`ProfileStore` (Single Atomic Player Profile)** | Currency, XP/level, milestones, unlocked blueprints, plot layout, owned vehicles, cosmetics, settings, and `ProcessedReceipts` live inside **one** session-locked `ProfileStore` document per player—eliminating split-save race conditions where currency deducts in one DataStore while building/vehicle ownership fails to save in another. |
| **Networking & Authority** | **100% Server-Authoritative Intent Model (`Net` + `t` + Per-Remote Token Bucket)** | Clients never send prices, coordinates without re-snapping, or reward amounts. Clients send *intent* (`PlaceBuilding(blueprintId, cellX, cellZ, quarterTurn)`, `UpgradeBuilding(uid)`, `BuyVehicle(vehicleId)`). Server validates schema (`t`), rate limit, plot ownership, blueprint unlock, grid footprint, and wallet balance before mutating state and syncing deltas to `Charm` client atoms. |

---

### 5.2 High-Level System Topology

```text
┌──────────────────────────────────────────────────────────────────────────────────────┐
│                                 GITHUB + CI PIPELINE                                 │
│  Rojo + Rokit + Wally + StyLua + Selene + Luau-LSP + Lune Headless Specs & Econ Sim  │
└──────────────────────────────────────────┬───────────────────────────────────────────┘
                                           │ rojo serve / rojo build
┌──────────────────────────────────────────▼───────────────────────────────────────────┐
│                                 ROBLOX DATA MODEL                                    │
│                                                                                      │
│  ┌───────────────────────────────────────┐  ┌─────────────────────────────────────┐  │
│  │       SERVER (ServerScriptService)    │  │    SHARED (ReplicatedStorage)       │  │
│  │  Bootstrap.server.luau                │  │  Config/ (Blueprints, Jobs, Cars,   │  │
│  │  Services/                            │  │           Milestones, Gamepasses)   │  │
│  │   ├─ DataService (ProfileStore)       │  │  Domain/ (Pure --!strict Luau:      │  │
│  │   ├─ PlotService (Claim, Visit Perms) │  │           GridMath, LayoutRules,    │  │
│  │   ├─ BuildingService (Place/Upgrade)  │  │           EconomyFormulas)          │  │
│  │   ├─ EconomyService (Passive + Wallet)│  │  Net/    (Remotes + `t` Schemas +   │  │
│  │   ├─ JobService (Active Missions)     │  │           Per-Player RateLimiter)   │  │
│  │   ├─ ProgressionService (XP/Wealth)   │  │  Packages/ (Trove, Signal, Charm,   │  │
│  │   ├─ VehicleService (Dealer/Garage)   │  │             Vide, t, TableUtil,Cmdr)│  │
│  │   └─ MonetizationService (Receipts)   │  │  Vendor/AChassis/ (MPL-2.0 v1.7.2)  │  │
│  └───────────────────┬───────────────────┘  └──────────────────┬──────────────────┘  │
│                      │ Validated Intents ▲   ▼ State Deltas    │                     │
│  ┌───────────────────┴─────────────────────────────────────────▼──────────────────┐  │
│  │                        CLIENT (StarterPlayerScripts)                           │  │
│  │  Bootstrap.client.luau                                                         │  │
│  │  State/       Charm Atoms (WalletAtom, PlotLayoutAtom, GarageAtom, JobsAtom)   │  │
│  │  Controllers/ BuildPlacementController (PC Mouse + Mobile Touch/Camera Ghost)  │  │
│  │               VehicleHUDController · JobInteractionController · VisitController│  │
│  │  UI/          Vide Components (44px Touch Targets, SafeArea, PC Hotkeys)       │  │
│  └────────────────────────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────────────────────────────┘
```

---

### 5.3 How Systems A–F Fit Together

#### A. Tycoon & Hybrid Economy (`EconomyService`, `JobService`, `ProgressionService`, `MonetizationService`)
- **Dual Income Streams:**
  - **Passive Property & Business Income:** Computed server-side from the player's currently placed & upgraded buildings (`Layout` state in `Profile.Data.CityLayout`) multiplied by non-pay-to-win progression milestones. Processed via **one shared 1-second server loop** across all active players (`EconomyService`), with client HUD currency counters interpolated smoothly from `4 Hz` throttled state syncs.
  - **Active Jobs & Missions (`JobService`):** Server-issued job sessions (e.g., City Delivery, Transit/Taxi Route, Municipal Repair, Cargo Logistics in the shared city hub) with server-generated checkpoint tokens, minimum travel-time bounds (anti-teleport exploit check!), and cooldowns so exploiters cannot insta-complete jobs via `CFrame` teleportation.
- **Hybrid Progression (`ProgressionService`):** Tracks three orthogonal axes defined in `Config/Progression.luau`: **Player Level (XP)** from active jobs + building placements, **Net Wealth**, and **City Milestones** (e.g., *"Place 5 Residential + 3 Commercial Buildings"*, *"Upgrade Power Grid to Tier 2"*), gating Blueprint unlocks and Dealership tiers.
- **Ethical Commercial Monetization (`MonetizationService`):**
  - Strictly **non-pay-to-win**: cosmetic building themes/skins, custom vehicle wraps/underglow/plates, extra saved city layout slots, and convenience QoL—never exclusive competitive stat walls.
  - **Bulletproof `ProcessReceipt`:** Checks `profile.Data.ProcessedReceipts[PurchaseId]`, applies grant inside memory, records receipt ID in a bounded FIFO ring buffer, forces an immediate `ProfileStore` save check (`profile:IsActive()`), and returns `PurchaseGranted` **only** after verifying the profile session is active and valid—otherwise rolls back and returns `NotProcessedYet`.

#### B. Hybrid Building System (`PlotService` + `BuildingService` + Shared `Grid`/`Layout`)
- **Hybrid Blueprint Loop:** Players unlock **Blueprints** via Progression/Milestones → purchase & place whole stylised 3D buildings (Residential, Commercial, Civic, Landmark, Decor/Roads) onto their city plot grid → upgrade placed buildings through visual & revenue tiers (`Tier 1 → Tier 2 → Tier 3`).
- **Shared Deterministic Validation (`src/shared/Domain/LayoutRules.luau`):** Pure `--!strict` Luau module (adapted from `Provokke/paddock` patterns) run on **both** client (instant green/red `Highlight` ghost preview) and server (authoritative gate):
  - Plot-local integer grid coordinates `(cellX, cellZ)` + quarter-turn rotation `r ∈ {0, 1, 2, 3}` (swapping footprint `width × depth` on odd turns).
  - Validates blueprint unlock status, per-blueprint `maxCount`, plot bounds, cell occupancy overlap, and wallet cost before instantiating the `ServerStorage.BuildingModels[blueprintId][tier]` clone inside `Plot.Buildings`.
- **PC, Mobile & Tablet Placement UX (`BuildPlacementController`):**
  - **PC:** Cursor raycast (`LibreGrid`-style ray-to-plot-plane projection), `R` rotate, click place, drag move, `B` toggle build mode.
  - **Mobile & Tablet:** Camera-center crosshair **plus** drag-to-pan ghost positioning with dedicated `≥48×48 px` floating **Confirm (✓)**, **Rotate (↻)**, **Move (✥)**, **Upgrade (▲)**, and **Bulldoze/Store (🗑)** touch buttons above thumb safe-zones—avoiding accidental tap-to-place while panning the camera.
- **Compact Save Format:** Saved as plot-relative entries `{ u = uid, b = "coffee_shop", x = 12, z = 8, r = 1, lv = 2 }` (~45 bytes JSON per building; a 300-building city uses <15 KB of Roblox's 4 MB DataStore key limit!). Because coordinates are plot-relative (`0..W-1`, `0..D-1`) + `PlotCFrame:ToWorldSpace(...)`, a player's saved city loads identically onto whichever plot slot (`Plot_1`..`Plot_8`) they claim on join.

#### C. Multiplayer, Private Plots & Shared Social Spaces
- **World Layout:** Single-place server architecture (6–10 players per server for optimal mobile memory & social density): a central **Shared Downtown Hub** (Vehicle Dealership, Job Dispatchers, Social Plaza, Leaderboards) ringed by **8 equidistant Player City Plots** connected via arterial roads.
- **Spatial Streaming:** Enable `Workspace.StreamingEnabled = true` (`StreamingMinRadius = 128`, `StreamingTargetRadius = 384`) and set building models to `ModelStreamingMode.Atomic` so mobile devices stream distant players' 300-building cities cleanly without partial half-loaded buildings or RAM exhaustion.
- **Visiting Permissions (`PlotService`):** Each plot owner toggles `Public`, `FriendsOnly`, or `Private`:
  - Building/upgrading/bulldozing is **always** restricted to `plotOwner == player` on the server.
  - When set to `Private` or `FriendsOnly` (`player:IsFriendsWith(ownerUserId)` cached server-side), a `PlotBarrier` `CollisionGroup` + server boundary volume gently teleports unauthorized visitors/vehicles back to the plot entrance apron.

#### D. Vehicles (`VehicleService` + `A-Chassis v1.7.2-stable`)
- **Dealership & Garage (`VehicleService`):** Server-authoritative vehicle purchase (cash + progression level check), cosmetic paint/rim/wrap application stored in `Profile.Data.Garage`, and **1 active spawned vehicle per player** on the road (`Trove` automatically cleans up the previous car on respawn or `PlayerRemoving`).
- **Physics & Mobile Controls:** Uses `A-Chassis v1.7.2-stable` for suspension/drivetrain feel, tuned toward accessible **arcade-responsive urban handling** (`A-Chassis Tune.luau`), with custom `Vide` mobile touch pedals + `Tap` / `Thumbstick` / `Tilt` steering selector and `PhysicsService` `Vehicles` ↔ `Players` non-collision to prevent car-flinging griefing.

#### E. Data Persistence (`DataService` via `ProfileStore`)
- Single schema-versioned `ProfileTemplate` with explicit migration step functions (`v1 → v2`), `TableUtil.Copy(TEMPLATE, true)` deep cloning, `Profile:AddUserId(player.UserId)` GDPR compliance, `Profile:ListenToRelease` (kicking the player cleanly if another server takes over the lock), and 100% server-side state encapsulation (raw `Profile.Data` is never sent wholesale over the network; only sanitized client view slices are replicated).

#### F. UI & Development Infrastructure
- **Responsive Cross-Platform UI (`Vide` + `Charm`):** `UIScale` adaptive scaling helper anchored to viewport shortest-edge, `ScreenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets` (respecting iPhone Dynamic Island / Android camera cutouts and Roblox topbar), minimum `44–48 px` touch targets, and `ProximityPrompt` world interactions (automatically supports `E` on PC, tap button on Mobile, `ButtonX` on Gamepad).
- **Source Control & CI:** GitHub Actions workflow running `stylua --check`, `selene`, `rojo build`, and `lune run tests/run` on every pull request.

---

## Deliverable 6 — Development Roadmap (First Playable Prototype)

The roadmap prioritises **vertical-slice playability and architectural safety** over premature content breadth, targeting a playable cross-platform greybox prototype in **5 sequential phases**:

### Phase 0 — Repository, Toolchain & CI Foundation *(Days 1–2)*
- Configure `rokit.toml` (`rojo`, `wally`, `selene`, `stylua`, `lune`), `wally.toml`, `default.project.json`, `selene.toml`, `stylua.toml`, and updated `.gitignore`.
- Vendor pinned `MadStudioRoblox/ProfileStore` (`Apache-2.0`) with `THIRD_PARTY_NOTICES.md` license attribution file.
- Implement ~80-line `--!strict` `ServiceLoader` / `ControllerLoader` + declarative `Net` (`t` validation + per-player rate limiter) + GitHub Actions CI (`stylua`, `selene`, `rojo build`, `lune` test harness).
- **Exit Gate:** Clean CI build producing `modern-city-tycoon.rbxlx` and passing initial Lune smoke tests.

### Phase 1 — Persistence, Plot Ownership & Greybox World *(Days 3–5)*
- Author greybox Studio map: Shared Downtown Hub + 6–8 identical tagged City Plots (`StreamingEnabled = true`, `CollisionGroups` configured for `Players`, `Vehicles`, `PlotGhost`, `PrivatePlotBarrier`).
- Implement `DataService` (`ProfileStore` session locking, schema v1, `ListenToRelease`, `BindToClose`) and `PlotService` (auto-claim free plot on join, plot-relative coordinate frame, `Public`/`FriendsOnly`/`Private` toggle, full `Trove` cleanup on leave).
- **Exit Gate:** 2–8 players can join, claim plots, toggle privacy barriers, leave, and rejoin on a different plot slot with persistent profile state intact.

### Phase 2 — Hybrid Blueprint & Grid Building System *(Days 6–11)*
- Implement pure `--!strict` `GridMath.luau` and `LayoutRules.luau` (`w×d` footprints, 90° rotation, bounds/overlap/blueprint-unlock/maxCount validation) with comprehensive Lune unit tests.
- Implement `BuildingService` (place, move, upgrade tier, store/bulldoze with atomic wallet debit/refund) + `Restore` loader from `Profile.Data.CityLayout`.
- Implement cross-platform `BuildPlacementController` + `Vide` Build Drawer (PC cursor raycast + `R` rotate; Mobile camera/drag ghost + floating `✓ / ↻ / ▲ / 🗑` touch toolbar) with 5 greybox building blueprints (2 Residential, 2 Commercial, 1 Civic).
- **Exit Gate:** Players on both PC and Mobile emulator can unlock a blueprint, place/rotate/move/upgrade buildings, rejoin, and see their exact city reconstructed on any assigned plot.

### Phase 3 — Hybrid Economy & Progression Loop *(Days 12–16)*
- Implement `EconomyService` (single shared 1 Hz passive property income loop + `4 Hz` throttled HUD sync) and `ProgressionService` (XP/Level + Net Wealth + 5 starter City Milestones unlocking Tier 2 blueprints).
- Implement **1 complete Active Job** (`JobService`: e.g., Downtown Parcel/Courier Delivery with server-validated route checkpoints and anti-teleport timing validation) to prove the active + passive hybrid economy loop.
- Add headless Lune/Python progression balance script verifying time-to-milestone curves.
- **Exit Gate:** Complete core tycoon loop playable end-to-end (Active Job → Seed Cash → Buy/Place Property → Passive Income + XP → Milestone Unlock → Upgrade City).

### Phase 4 — Dealership, Garage & Cross-Platform Vehicles *(Days 17–21)*
- Vendor `lisphm/A-Chassis v1.7.2-stable` (`MPL-2.0`) in isolated `Vendor/AChassis/` folder; configure `Vehicles` `CollisionGroup` (non-collidable with `Players`) and arcade urban tune on 2 starter vehicles.
- Implement server-authoritative `VehicleService` (Downtown Dealership purchase, Garage persistence, cosmetic colour/wrap slot, 1-active-car spawn/despawn, idle auto-despawn, server velocity sanity check) + `Vide` Mobile/PC driving HUD.
- **Exit Gate:** Players purchase a car at the shared Downtown Dealership, spawn it at their plot or hub, drive smoothly on PC and Mobile (`Tap`/`Tilt`) between their city and active job checkpoints without fling exploits.

### Phase 5 — Monetization Safety, Cmdr QA & First Playable Polish *(Days 22–25)*
- Implement `MonetizationService` (idempotent `ProcessReceipt` for non-pay-to-win cosmetic packs & gamepass caching) + `Cmdr` developer console (`BeforeRun` locked to studio devs).
- Conduct multi-client Studio simulation (6-player server test, mobile safe-area/touch audit, MicroProfiler frame-time check, `StreamingEnabled` verification).
- **Exit Gate:** Approved First Playable Prototype ready for closed internal playtesting.

---

## Deliverable 7 — Risk Register

| ID | Category | Risk Description | Likelihood | Impact | Audit Evidence / Trigger | Mitigation Strategy |
|---|---|---|---|---|---|---|
| **R-01** | **Licensing & Legal** | Accidental inclusion of unlicensed (`All Rights Reserved`) GitHub code or pirated Studio `.rbxm` plugins in commercial build | High (without governance) | **Critical** (DMCA takedown / IP liability) | `Shroeco/roblox-plot-framework`, `pranav-bt/Systems`, and `officialmmt/OpenRoblox` all lacked OSS licenses; `OpenRoblox` git history contained paid plugin `Moon.Animator.2.rbxm` | Enforce a strict **Dependency Register policy**: zero code/assets added without verified SPDX license (`MIT`, `Apache-2.0`, `BSD`, or isolated `MPL-2.0`) logged in `THIRD_PARTY_NOTICES.md`; ban importing third-party `.rbxm` plugins from unofficial repos. |
| **R-02** | **Licensing (`MPL-2.0`)** | Mixing AXYTHEON proprietary dealership/economy code directly inside `MPL-2.0` `A-Chassis` script files | Low | Medium | `lisphm/A-Chassis` is licensed under `MPL-2.0` (file-level copyleft) | Keep all `A-Chassis` files isolated inside `src/shared/vendor/AChassis/` with original `MPL-2.0` headers intact; implement all AXYTHEON Dealership, Garage, Spawning, and HUD code in separate proprietary modules. |
| **R-03** | **Supply-Chain Security** | Developers downloading star-botted malware repositories or running unpinned `curl \| bash` scripts | Medium | **Critical** (Credential / Studio token compromise) | Live audit caught 70–72 ★ fake repos (`pogogt12/slime-tycoon-forge`, etc.) pushed `2026-11-29` with zero `.luau` code and external payload links; `RoInit` pipes `main` branch shell scripts | Install CLI tools exclusively via verified GitHub Releases / `rokit.toml` pinned versions; never store Roblox Open Cloud keys or `.ROBLOSECURITY` cookies in repo; review every Wally package commit before upgrading. |
| **R-04** | **Data Persistence** | Item/currency duplication on rapid server hop, or cross-player state bleed from shallow table cloning | Medium | **Critical** (Economy collapse / data loss) | `DLinacre/slime-factory-tycoon`'s `DataManager.luau` used shallow `table.clone(TEMPLATE)`, sharing nested tables across players | Use **`MadStudioRoblox/ProfileStore`** exclusively for session locking + `MessagingService` lock handoff; keep currency, city layout, and garage in **one** atomic `ProfileStore` record; use `TableUtil.Copy(..., true)` for deep copies. |
| **R-05** | **Monetization Integrity** | Robux charged without granting item, or double-granting on receipt retry | Low-Medium | **High** (Player refunds, Roblox moderation penalties) | `slime-factory-tycoon`'s `MonetizationService` wrapped a non-throwing `save()` in `pcall`, falsely returning `PurchaseGranted` on failed saves | Implement strict `ProcessReceipt` idempotency against `Profile.Data.ProcessedReceipts`, validate `profile:IsActive()`, and test failure/retry paths in Lune using mocked DataStore errors before enabling Robux products. |
| **R-06** | **Multiplayer & Exploits** | Out-of-bounds building placement, cross-plot deletion, remote spam, active-job teleport farming, or A-Chassis car flinging | High (on public Roblox) | **High** (Server lag, griefed cities, broken economy) | Both `Tombeauman/roblox-grid-building-system` and `pranav-bt/Systems/Placement` lacked server plot-ownership/bounds checks and rate limiting | 1) Validate every remote with `t` + per-player rate limiter; 2) Re-verify plot ownership & `LayoutRules` on server; 3) Put vehicles in `Vehicles` `CollisionGroup` non-collidable with `Players` + velocity sanity checks; 4) Enforce minimum travel-time gates on active job checkpoints. |
| **R-07** | **Mobile Performance & Memory** | Low-end mobile/tablet crashes or <30 FPS when 8 player cities (200+ buildings each) and 8 vehicles exist in one server | Medium-High | **High** (High mobile bounce rate, poor discovery metrics) | Detailed multi-part buildings + simulated A-Chassis tire-flex + per-player loops rapidly exhaust 2–3 GB mobile RAM | 1) Enable `Workspace.StreamingEnabled` (`Atomic` building models); 2) Enforce polygon/part budgets per building blueprint + greedy/merged static meshes; 3) Disable simulated tire-flex on mobile & cap 1 active car per player; 4) Run single shared server loops and `4 Hz` throttled state syncs. |
| **R-08** | **Cross-Platform UX** | PC-centric build controls (`Mouse.Hit`, hover tooltips, keyboard-only rotation) making city building frustrating on phones/tablets | Medium | **High** (Mobile accounts for majority of Roblox DAU) | Every candidate placement repo (`Tombeauman`, `paddock`) relied heavily on PC mouse/hotkeys | Design Build Mode mobile-first from Phase 2: camera-center / drag ghost positioning with explicit floating **Confirm / Rotate / Move / Cancel** buttons (`≥48 px` targets) so camera panning never triggers accidental purchases. |

---

## Next Steps — Awaiting Studio Approval

In accordance with project instructions, **no game implementation code, external packages, or third-party repositories have been installed or cloned.**

Upon approval of this architecture and dependency register, **Phase 0 (Toolchain, Rojo Project Skeleton, Pinned Dependencies & Lune CI Harness)** is ready to commence immediately.
