--!nonstrict
return function(dm, describe, expect)
	local Shared = dm.ReplicatedStorage.Shared
	local Server = dm.ServerScriptService.Server

	local Rules = dm.requireModule(Shared.Security.PhysicsValidationRules)
	local VehiclePhysicsGuard = dm.requireModule(Server.Security.VehiclePhysicsGuard)

	describe("Vehicle Server-Side Physics Anti-Exploit Rules", function(it)
		it("immediately revokes and despawns on NaN or Infinite physics state", function()
			local monitor = Rules.newMonitor()
			local res = Rules.step(monitor, {
				timestamp = 1.0,
				position = { x = 0 / 0, y = 5, z = 0 },
				linearVelocity = { x = 0, y = 0, z = 0 },
				angularVelocity = { x = 0, y = 0, z = 0 },
			})
			expect.equal(res.action, "revoke_and_despawn")
			expect.equal(res.violation, "non_finite_state")
		end)

		it("catches zero-velocity CFrame teleports and world-bound escapes", function()
			local monitor = Rules.newMonitor()
			local step1 = Rules.step(monitor, {
				timestamp = 10.0,
				position = { x = 0, y = 10, z = 0 },
				linearVelocity = { x = 20, y = 0, z = 0 },
				angularVelocity = { x = 0, y = 0, z = 0 },
			})
			expect.equal(step1.action, "allow")

			local step2 = Rules.step(monitor, {
				timestamp = 10.05,
				position = { x = 500, y = 10, z = 0 },
				linearVelocity = { x = 0, y = 0, z = 0 },
				angularVelocity = { x = 0, y = 0, z = 0 },
			})
			expect.equal(step2.action, "revoke_and_despawn")
			expect.equal(step2.violation, "hard_teleport")

			local flyMonitor = Rules.newMonitor()
			Rules.step(flyMonitor, {
				timestamp = 1.0,
				position = { x = 10, y = 12, z = 10 },
				linearVelocity = { x = 0, y = 0, z = 0 },
				angularVelocity = { x = 0, y = 0, z = 0 },
			})
			local flyStep = Rules.step(flyMonitor, {
				timestamp = 1.05,
				position = { x = 10, y = 1500, z = 10 },
				linearVelocity = { x = 0, y = 0, z = 0 },
				angularVelocity = { x = 0, y = 0, z = 0 },
			})
			expect.equal(flyStep.action, "revoke_and_rollback")
			expect.equal(flyStep.violation, "out_of_world_bounds")
		end)

		it(
			"accumulates strikes on spin/fling exploits and decays strikes on clean driving",
			function()
				local monitor = Rules.newMonitor()
				Rules.step(monitor, {
					timestamp = 1.0,
					position = { x = 0, y = 5, z = 0 },
					linearVelocity = { x = 40, y = 0, z = 0 },
					angularVelocity = { x = 0, y = 1, z = 0 },
				})

				local spike1 = Rules.step(monitor, {
					timestamp = 1.05,
					position = { x = 2, y = 5, z = 0 },
					linearVelocity = { x = 40, y = 0, z = 0 },
					angularVelocity = { x = 0, y = 90, z = 0 },
				})
				expect.equal(spike1.action, "warn_only")
				expect.equal(spike1.violation, "excessive_angular_velocity")

				local clean = Rules.step(monitor, {
					timestamp = 3.05,
					position = { x = 50, y = 5, z = 0 },
					linearVelocity = { x = 24, y = 0, z = 0 },
					angularVelocity = { x = 0, y = 0.5, z = 0 },
				})
				expect.equal(clean.action, "allow")
				expect.equal(clean.strikes, 0)

				Rules.step(monitor, {
					timestamp = 3.10,
					position = { x = 51, y = 5, z = 0 },
					linearVelocity = { x = 0, y = 0, z = 0 },
					angularVelocity = { x = 250, y = 250, z = 250 },
				})
				local rollbackStep = Rules.step(monitor, {
					timestamp = 3.15,
					position = { x = 51, y = 5, z = 0 },
					linearVelocity = { x = 0, y = 0, z = 0 },
					angularVelocity = { x = 250, y = 250, z = 250 },
				})
				expect.equal(rollbackStep.action, "revoke_and_rollback")
				expect.equal(rollbackStep.violation, "excessive_angular_velocity")
			end
		)
	end)

	describe("VehiclePhysicsGuard Live Ownership Transitions & Kinematic Enforcement", function(it)
		local function buildCharacter(player)
			local char = dm.Instance.new("Model", dm.workspace)
			char.Name = player.Name .. "_Char"
			local hrp = dm.Instance.new("Part", char)
			hrp.Name = "HumanoidRootPart"
			local hum = dm.Instance.new("Humanoid", char)
			hum.Name = "Humanoid"
			player.Character = char
			VehiclePhysicsGuard.assignCharacterCollisionGroup(char)
			return char, hrp, hum
		end

		local function buildVehicle(name: string, spawnPos)
			local model = dm.Instance.new("Model", dm.workspace)
			model.Name = name
			local chassisRoot = dm.Instance.new("Part", model)
			chassisRoot.Name = "ChassisRoot"
			chassisRoot.Position = spawnPos
			model.PrimaryPart = chassisRoot
			model:PivotTo(dm.CFrame.new(spawnPos.X, spawnPos.Y, spawnPos.Z))

			local wheel = dm.Instance.new("Part", model)
			wheel.Name = "WheelFL"
			wheel.Position = spawnPos

			local seat = dm.Instance.new("VehicleSeat", model)
			seat.Name = "DriveSeat"
			seat.Position = spawnPos

			return model, chassisRoot, wheel, seat
		end

		it(
			"enforces server ownership on spawn, ejects unauthorized occupants, grants driver ownership, and revokes on exit",
			function()
				local ownerPlayer = dm.createMockPlayer(501, "VehicleOwner")
				local intruderPlayer = dm.createMockPlayer(999, "VehicleIntruder")

				local _ownerChar, ownerHrp, ownerHum = buildCharacter(ownerPlayer)
				local _intruderChar, _intruderHrp, intruderHum = buildCharacter(intruderPlayer)

				local car, rootPart, wheelPart, driveSeat =
					buildVehicle("Sedan_01", dm.Vector3.new(10, 5, 10))

				-- Before registration, Roblox default network ownership is automatic
				expect.truthy(rootPart:GetNetworkOwnershipAuto())

				local despawnReason: string? = nil
				VehiclePhysicsGuard.register({
					vehicleModel = car,
					rootPart = rootPart,
					driveSeat = driveSeat,
					ownerUserId = ownerPlayer.UserId,
					onDespawnRequired = function(_mdl, reason)
						despawnReason = reason
					end,
				})

				-- 1. Secondary defense verified: MCT_Players & MCT_Vehicles are non-collidable
				expect.equal(ownerHrp.CollisionGroup, "MCT_Players")
				expect.equal(rootPart.CollisionGroup, "MCT_Vehicles")
				expect.equal(wheelPart.CollisionGroup, "MCT_Vehicles")
				expect.falsy(
					dm.PhysicsService:CollisionGroupsAreCollidable("MCT_Players", "MCT_Vehicles")
				)

				-- 2. Primary defense on spawn: explicit server network ownership (nil, not auto)
				expect.falsy(rootPart:GetNetworkOwnershipAuto())
				expect.equal(rootPart:GetNetworkOwner(), nil)

				-- 3. Unauthorized player attempts to sit -> immediately ejected, ownership stays server (nil)
				intruderHum.Sit = true
				local intruderWeld = dm.Instance.new("Weld", driveSeat)
				intruderWeld.Name = "SeatWeld"
				driveSeat.Occupant = intruderHum

				expect.falsy(intruderHum.Sit, "unauthorized occupant ejected")
				expect.equal(driveSeat:FindFirstChild("SeatWeld"), nil, "SeatWeld destroyed")
				expect.equal(rootPart:GetNetworkOwner(), nil, "ownership remains server")

				-- 4. Authorized owner sits -> network ownership granted to ownerPlayer
				driveSeat.Occupant = nil
				ownerHum.Sit = true
				driveSeat.Occupant = ownerHum
				expect.truthy(ownerHum.Sit)
				expect.equal(rootPart:GetNetworkOwner(), ownerPlayer)

				-- Legitimate driving frame updates lastValidCFrame cleanly
				rootPart.Position = dm.Vector3.new(12, 5, 10)
				rootPart.AssemblyLinearVelocity = dm.Vector3.new(35, 0, 0)
				wheelPart.AssemblyAngularVelocity = dm.Vector3.new(12, 0, 0)
				dm.stepHeartbeat(0.05)
				expect.equal(rootPart:GetNetworkOwner(), ownerPlayer)
				expect.equal(despawnReason, nil)

				-- 5. Authorized owner exits seat -> ownership revoked back to server (nil) & assembly motion zeroed
				ownerHum.Sit = false
				driveSeat.Occupant = nil
				expect.equal(rootPart:GetNetworkOwner(), nil)
				expect.equal(rootPart.AssemblyLinearVelocity.X, 0)
				expect.equal(wheelPart.AssemblyAngularVelocity.X, 0)

				VehiclePhysicsGuard.unregister(car)
				car:Destroy()
				ownerPlayer:Destroy()
				intruderPlayer:Destroy()
			end
		)

		it(
			"rolls back CFrame, enforces 3s re-entry cooldown on bounds violation, and despawns on hard teleport",
			function()
				local driver = dm.createMockPlayer(502, "StuntDriver")
				local _char, _hrp, hum = buildCharacter(driver)

				local car, rootPart, _wheel, driveSeat =
					buildVehicle("Coupe_02", dm.Vector3.new(20, 5, 20))

				local despawnedModel = nil
				local despawnViolation = nil
				VehiclePhysicsGuard.register({
					vehicleModel = car,
					rootPart = rootPart,
					driveSeat = driveSeat,
					ownerUserId = driver.UserId,
					onDespawnRequired = function(mdl, reason)
						despawnedModel = mdl
						despawnViolation = reason
					end,
				})

				-- Driver enters and establishes clean server-validated baseline at (30, 5, 20)
				hum.Sit = true
				driveSeat.Occupant = hum
				expect.equal(rootPart:GetNetworkOwner(), driver)

				rootPart.Position = dm.Vector3.new(30, 5, 20)
				rootPart.AssemblyLinearVelocity = dm.Vector3.new(20, 0, 0)
				dm.stepHeartbeat(0.5)
				expect.equal(car:GetPivot().Position.X, 30)

				-- Client attempts fly-hack out of world bounds (Y = 1500) -> revoke_and_rollback
				rootPart.Position = dm.Vector3.new(30, 1500, 20)
				rootPart.AssemblyLinearVelocity = dm.Vector3.new(0, 900, 0)
				dm.stepHeartbeat(0.05)

				expect.falsy(hum.Sit, "driver ejected on bounds violation")
				expect.equal(rootPart:GetNetworkOwner(), nil, "network ownership revoked to server")
				expect.equal(rootPart.AssemblyLinearVelocity.Y, 0, "assembly velocity zeroed")
				expect.equal(car:GetPivot().Position.Y, 5, "vehicle CFrame rolled back to Y=5")
				expect.equal(car:GetPivot().Position.X, 30, "vehicle CFrame rolled back to X=30")

				-- Simulate seat clearing after ejection, then driver attempts immediate re-entry within 3s cooldown
				driveSeat.Occupant = nil
				dm.advanceClock(1.0)
				hum.Sit = true
				driveSeat.Occupant = hum
				expect.falsy(hum.Sit, "re-entry blocked while revocation cooldown active")
				expect.equal(rootPart:GetNetworkOwner(), nil)

				-- After cooldown expires (>3.0s total), legitimate re-entry succeeds
				driveSeat.Occupant = nil
				dm.advanceClock(2.5)
				hum.Sit = true
				driveSeat.Occupant = hum
				expect.truthy(hum.Sit, "re-entry permitted after cooldown expires")
				expect.equal(rootPart:GetNetworkOwner(), driver)

				-- Tick one clean stationary Heartbeat at rolled-back position (30, 5, 20)
				dm.stepHeartbeat(0.05)

				-- Now simulate critical zero-velocity CFrame teleport (X jumps from 30 -> 900 in 0.05s) -> revoke_and_despawn
				rootPart.Position = dm.Vector3.new(900, 5, 20)
				rootPart.AssemblyLinearVelocity = dm.Vector3.zero
				dm.stepHeartbeat(0.05)

				expect.falsy(hum.Sit, "driver ejected on critical teleport")
				expect.equal(rootPart:GetNetworkOwner(), nil, "ownership revoked before despawn")
				expect.equal(despawnedModel, car, "onDespawnRequired invoked")
				expect.equal(despawnViolation, "hard_teleport")

				car:Destroy()
				driver:Destroy()
			end
		)
	end)
end
