# Developer Setup & Workflow Guide

**Project:** Modern City Tycoon  
**Studio:** AXYTHEON  
**Phase:** Phase 0 Foundation

---

## 1. Prerequisites

- **Git** (`>= 2.39`)
- **Roblox Studio** (with the matching **Rojo `7.7.1`** Studio plugin installed)
- **Visual Studio Code** (recommended extensions auto-prompted via `.vscode/extensions.json`: `luau-lsp`, `vscode-rojo`, `selene-vscode`, `stylua`)
- **Python 3.11+** (used by `tools/verify_foundation.py` architectural & license policy gate)
- **Rokit** (`>= 1.2.0`) — manages pinned versions of `rojo`, `wally`, `selene`, `stylua`, and `lune`

---

## 2. One-Time Workstation Bootstrap

### Step 1 — Install Rokit
Install Rokit from the official release page:  
https://github.com/rojo-rbx/rokit/releases/tag/v1.2.0

Ensure `~/.rokit/bin` is on your `PATH`, then verify:

```bash
rokit --version
```

### Step 2 — Install Pinned Project Toolchain (`rokit.toml`)
From the repository root:

```bash
rokit install
```

This installs the exact pinned binaries declared in `rokit.toml`:
- `rojo 7.7.1`
- `wally 0.3.2`
- `selene 0.32.0`
- `stylua 2.6.0`
- `lune 0.11.1`

### Step 3 — Install Approved Wally Packages (`wally.toml`)
```bash
wally install
```

This populates `Packages/` (gitignored) with the five approved shared `MIT` libraries: `Trove`, `Signal`, `TableUtil`, `t`, and `Vide`.

---

## 3. Daily Development Workflow (Rojo + Roblox Studio)

### Main Experience Sync
1. Start the Rojo sync server:
   ```bash
   rojo serve default.project.json
   ```
2. Open a baseplace in **Roblox Studio**, open the **Rojo** plugin panel, and click **Connect** (`localhost:34872`).
3. For Studio testing of `ProfileStore`:
   - Either enable **Game Settings → Security → Enable Studio Access to API Services**, **or** leave it disabled (`DataService` automatically falls back to `ProfileStore.Mock` when `ProfileStore.DataStoreState == "NoAccess"` in Studio).

### Isolated A-Chassis Integration Sandbox
`vendor/a-chassis/` (`v1.7.2-stable`, `MPL-2.0`) is intentionally excluded from `default.project.json` to preserve strict isolation from AXYTHEON gameplay systems. To test A-Chassis physics alongside `VehiclePhysicsGuard` in an isolated test place:

```bash
rojo serve achassis-sandbox.project.json
```

---

## 4. Local Validation & Pre-PR Quality Gate

Run all five checks locally before opening a pull request (identical to `.github/workflows/ci.yml`):

```bash
# 1. Architectural, strict-Luau & third-party license governance check
python3 tools/verify_foundation.py

# 2. Code formatting check (authored code only; never reformat vendored upstream files)
stylua --check \
  src/shared/Core src/shared/Data src/shared/Net src/shared/Security \
  src/server/Core src/server/Net src/server/Security src/server/Services \
  src/server/init.server.luau src/client tests

# 3. Static lint check
selene src

# 4. Automated headless unit specs
lune run tests/run

# 5. Build Rojo place binaries
mkdir -p build
rojo build default.project.json -o build/modern-city-tycoon.rbxlx
rojo build achassis-sandbox.project.json -o build/achassis-sandbox.rbxlx
```

---

## 5. Mandatory Engineering Rules

1. **Strict Luau Everywhere:** Every authored `.luau` file under `src/` must begin with `--!strict` on line 1 (`tools/verify_foundation.py` fails CI otherwise).
2. **Server Authority:** Currency, blueprint unlocks, building placement/upgrades, vehicle ownership, and progression mutations happen **exclusively** on the server (`src/server/`).
3. **Zero-Trust Remotes:** Every `ClientToServer` `RemoteEvent` and `RemoteFunction` must be declared in `src/shared/Net/Contract.luau` with explicit `Validators` (`osyrisrblx/t`) and a finite `rateLimit` policy. `ServerToClient` `RemoteFunction`s are forbidden.
4. **Dependency & License Discipline:** Never add dependencies to `wally.toml` (including `Fusion` alongside `Vide`) or import Studio `.rbxm` plugins without architectural approval and registration in `THIRD_PARTY_NOTICES.md`.
5. **A-Chassis Isolation:** Never `require()` files from `vendor/a-chassis/` inside `src/` gameplay modules, and never rely solely on `CollisionGroup`s for vehicle exploit prevention (see [`docs/VEHICLE_SECURITY.md`](VEHICLE_SECURITY.md)).
