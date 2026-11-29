# Vehicle Network Ownership & Server-Side Physics Validation Specification

**Project:** Modern City Tycoon  
**Studio:** AXYTHEON  
**Modules:**
- `src/shared/Security/PhysicsValidationRules.luau` (Pure `--!strict` kinematic & strike-budget validator)
- `src/server/Security/VehiclePhysicsGuard.luau` (Server-authoritative ownership & `Heartbeat` enforcement)
- `achassis-sandbox.project.json` + `vendor/a-chassis/` (Isolated `A-Chassis v1.7.2-stable` sandbox)

---

## 1. Threat Model: Why CollisionGroups Alone Are Insufficient

On Roblox, responsive client-steered vehicles require granting physics **network ownership** of the unanchored vehicle assembly to the seated driver (`rootPart:SetNetworkOwner(driver)`). Once a client holds network ownership of an assembly, Roblox accepts that client's replicated `CFrame`, `AssemblyLinearVelocity`, and `AssemblyAngularVelocity` updates.

Configuring `PhysicsService` collision groups (`MCT_Vehicles` non-collidable with `MCT_Players`) prevents direct car-into-pedestrian flinging, **but is NOT a complete anti-exploit solution**:

1. **Zero-Velocity CFrame Teleportation:** An exploiter can call `vehicle:PivotTo(targetCFrame)` to teleport instantly across active-job delivery checkpoints, into locked plots, or out of Dealership bounds while reporting `0` velocity.
2. **Fly-Hacking & Under-Map Tunneling:** Client-owned assemblies can apply upward `BodyVelocity`/`LinearVelocity` constraints locally or clip beneath terrain (`Y < minWorldY`).
3. **`NaN` / `±Infinity` Physics Poisoning:** Injecting `Vector3.new(0/0, 0/0, 0/0)` into replicated part velocities or positions corrupts spatial broadphase queries and can crash or stall physics steps.
4. **High-Angular-Velocity Spin Attacks:** Spinning a client-owned vehicle at `200–10,000 rad/s` flings unanchored world props, disrupts other vehicles in shared intersections, and degrades server spatial query performance.
5. **Unseated Proximity Ownership Theft:** By default (`SetNetworkOwnershipAuto`), Roblox automatically hands network ownership of any unanchored, unoccupied car to whichever player walks closest to it—allowing a bystander exploiter to teleport or fling another player's parked car without ever sitting in `DriveSeat`.

---

## 2. Explicit Network Ownership Lifecycle (`VehiclePhysicsGuard.luau`)

Automatic network ownership is **never** left enabled on registered vehicles:

```text
  [Vehicle Spawned]
         │
         ▼
  rootPart:SetNetworkOwner(nil)  ◄───────────────────────────────┐
  (100% Server Physics Authority)                                │
         │                                                       │
         │ DriveSeat.Occupant changes to Humanoid                │
         ▼                                                       │
  Server verifies:                                               │
    1. Occupant belongs to live Player in Players                │
    2. Player not in physics-violation cooldown                  │
    3. canPlayerDrive(player, vehicle) == true (server ownership)│
         │                                                       │
         ├─── Authorized ──► rootPart:SetNetworkOwner(driver)    │
         │                   (Monitored every Heartbeat) ────────┤ Driver exits, dies,
         │                                                       │ loses auth, or trips
         └─── Unauthorized ► Eject Occupant + destroy SeatWeld ──┘ physics guard
```

---

## 3. Five-Layer Server Kinematic Validation (`PhysicsValidationRules.luau`)

Every server `Heartbeat`, `VehiclePhysicsGuard` samples the vehicle's server-observed root `Position`, `AssemblyLinearVelocity`, and `AssemblyAngularVelocity` and passes them through `PhysicsValidationRules.step`:

| Check # | Violation Code | Condition | Action |
|---|---|---|---|
| **1** | `non_finite_state` | Any component of timestamp, position, linear velocity, or angular velocity is `NaN` or `±math.huge` | **Immediate `revoke_and_despawn`** |
| **2** | `out_of_world_bounds` | `y < minWorldY` (`-150`), `y > maxWorldY` (`900`), or `x² + z² > maxHorizontalRadius²` (`8192²`) | **`revoke_and_rollback`** (or `revoke_and_despawn` if strikes exhausted) |
| **3** | `hard_teleport` / `teleport_displacement` | `‖pos_t - pos_{t-1}‖ > (maxLinearSpeed × tolerance × dt) + teleportSlackStuds` | **Immediate `revoke_and_despawn`** above `hardTeleportStuds` (`160` studs); strike accumulation + rollback for smaller jumps |
| **4** | `excessive_angular_velocity` | `‖ω‖ > maxAngularSpeedRadPerSec` (`28 rad/s`) | Adds `1.5` strikes → `warn_only` on isolated bump, **`revoke_and_rollback`** on sustained spin |
| **5** | `excessive_linear_speed` | `‖v‖ > maxLinearSpeedStudsPerSec × speedToleranceMultiplier` (`140 × 1.25 = 175 studs/s` default; tuned per vehicle class) | Adds `1.0` strike → `warn_only` on brief ramp/curb impulse, **`revoke_and_rollback`** on sustained speedhack |

### Graduated Strike & Decay Behavior
- Clean frames decay accumulated strikes at `strikeDecayPerSecond` (`1.5/s`), preventing mobile Wi-Fi/cellular jitter from falsely penalizing legitimate drivers.
- Crossing `rollbackStrikeThreshold` (`3.0`):
  1. Applies a `3.0s` driver re-entry cooldown on that player;
  2. Ejects the occupant and destroys `SeatWeld`;
  3. Revokes network ownership to server (`SetNetworkOwner(nil)`);
  4. Zeroes `AssemblyLinearVelocity` and `AssemblyAngularVelocity` across all vehicle `BasePart`s;
  5. Snaps `vehicleModel:PivotTo(lastValidCFrame)`.
- Crossing `despawnStrikeThreshold` (`6.0`): executes steps 1–4 and immediately destroys/despawns the vehicle via `onDespawnRequired`.

---

## 4. Strict Architectural & MPL-2.0 Isolation of A-Chassis (`v1.7.2-stable`)

1. **Zero Coupling to Gameplay Code:** `vendor/a-chassis/` is excluded from `default.project.json`. None of AXYTHEON's modules in `src/` `require()` or modify any file inside `vendor/a-chassis/`.
2. **Isolated Studio Sandbox (`achassis-sandbox.project.json`):** Engineers test A-Chassis `v1.7.2-stable` rig behavior alongside `VehiclePhysicsGuard` inside a standalone Studio place (`rojo serve achassis-sandbox.project.json`) before Phase 4 vehicle integration.
3. **License Integrity:** All `MPL-2.0` files, headers, and `LICENSE` under `vendor/a-chassis/` remain untouched.
