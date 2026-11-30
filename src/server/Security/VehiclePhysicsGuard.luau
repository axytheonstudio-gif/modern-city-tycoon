--!strict
--[[
	VehiclePhysicsGuard.luau — Server-authoritative vehicle network ownership &
	kinematic validation service helper.

	ARCHITECTURAL ISOLATION (Mandatory Refinements #3, #4, #8):
	- Zero dependency on `vendor/a-chassis/` (operates on standard Roblox `Model`,
	  `BasePart`, and `VehicleSeat` instances).
	- CollisionGroups (`MCT_Vehicles` vs `MCT_Players`) are configured as a secondary
	  mitigation ONLY; primary anti-exploit protection is enforced via:
	    1. Explicit server network ownership (`SetNetworkOwner(nil)` whenever unoccupied
	       or unauthorized — Roblox automatic proximity ownership is NEVER left active).
	    2. Server-verified driver authorization before granting client network ownership.
	    3. Continuous Heartbeat kinematic validation (`PhysicsValidationRules`) with
	       automatic ownership revocation, velocity zeroing, occupant ejection, CFrame
	       rollback, and repeat-offender vehicle despawn.
]]

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local PhysicsValidationRules = require(Shared.Security.PhysicsValidationRules)
local Trove = require(Packages.Trove)

export type AuthorizationFn = (player: Player, vehicleModel: Model) -> boolean
export type DespawnCallback = (vehicleModel: Model, reason: string) -> ()

export type RegisterOptions = {
	vehicleModel: Model,
	rootPart: BasePart,
	driveSeat: VehicleSeat,
	ownerUserId: number,
	envelopeConfig: PhysicsValidationRules.EnvelopeConfig?,
	canPlayerDrive: AuthorizationFn?,
	onDespawnRequired: DespawnCallback?,
}

type TrackedVehicle = {
	options: RegisterOptions,
	trove: any,
	monitor: PhysicsValidationRules.MonitorState,
	lastValidCFrame: CFrame,
	activeDriver: Player?,
	driverCooldownUntil: { [number]: number },
}

local COLLISION_GROUP_PLAYERS = "MCT_Players"
local COLLISION_GROUP_VEHICLES = "MCT_Vehicles"
local REVOCATION_COOLDOWN_SECONDS = 3.0

local VehiclePhysicsGuard = {}

local tracked: { [Model]: TrackedVehicle } = {}
local heartbeatConnection: RBXScriptConnection? = nil
local collisionGroupsInitialized = false

local function toVec3(v: Vector3): PhysicsValidationRules.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function zeroAssemblyMotion(model: Model, rootPart: BasePart)
	rootPart.AssemblyLinearVelocity = Vector3.zero
	rootPart.AssemblyAngularVelocity = Vector3.zero
	for _, desc in model:GetDescendants() do
		if desc:IsA("BasePart") then
			desc.AssemblyLinearVelocity = Vector3.zero
			desc.AssemblyAngularVelocity = Vector3.zero
		end
	end
end

local function lockToServerOwnership(rootPart: BasePart)
	if rootPart:IsDescendantOf(workspace) and not rootPart.Anchored then
		pcall(function()
			rootPart:SetNetworkOwner(nil)
		end)
	end
end

local function ejectOccupant(driveSeat: VehicleSeat)
	local occupant = driveSeat.Occupant
	if occupant ~= nil then
		occupant.Sit = false
	end
	local seatWeld = driveSeat:FindFirstChild("SeatWeld")
	if seatWeld ~= nil then
		seatWeld:Destroy()
	end
end

local function resolveSeatedPlayer(driveSeat: VehicleSeat): Player?
	local humanoid = driveSeat.Occupant
	if humanoid == nil or humanoid.Health <= 0 then
		return nil
	end
	local character = humanoid.Parent
	if character == nil then
		return nil
	end
	return Players:GetPlayerFromCharacter(character)
end

function VehiclePhysicsGuard.initCollisionGroups()
	assert(RunService:IsServer(), "[VehiclePhysicsGuard] Server only")
	if collisionGroupsInitialized then
		return
	end
	collisionGroupsInitialized = true

	pcall(function()
		PhysicsService:RegisterCollisionGroup(COLLISION_GROUP_PLAYERS)
	end)
	pcall(function()
		PhysicsService:RegisterCollisionGroup(COLLISION_GROUP_VEHICLES)
	end)
	-- Secondary defense layer only: prevents direct vehicle-to-character flinging,
	-- while kinematic checks below handle teleports, fly-hacks, NaN, and prop-flinging.
	PhysicsService:CollisionGroupSetCollidable(
		COLLISION_GROUP_PLAYERS,
		COLLISION_GROUP_VEHICLES,
		false
	)
end

function VehiclePhysicsGuard.assignCharacterCollisionGroup(character: Model)
	VehiclePhysicsGuard.initCollisionGroups()
	for _, inst in character:GetDescendants() do
		if inst:IsA("BasePart") then
			inst.CollisionGroup = COLLISION_GROUP_PLAYERS
		end
	end
end

local function syncSeatOwnership(entry: TrackedVehicle)
	local opts = entry.options
	local seatPlayer = resolveSeatedPlayer(opts.driveSeat)

	if seatPlayer == nil then
		if entry.activeDriver ~= nil then
			entry.activeDriver = nil
			zeroAssemblyMotion(opts.vehicleModel, opts.rootPart)
		end
		lockToServerOwnership(opts.rootPart)
		return
	end

	local now = os.clock()
	local cooldownUntil = entry.driverCooldownUntil[seatPlayer.UserId]
	if cooldownUntil ~= nil and now < cooldownUntil then
		ejectOccupant(opts.driveSeat)
		entry.activeDriver = nil
		lockToServerOwnership(opts.rootPart)
		return
	end

	local authorized = if opts.canPlayerDrive ~= nil
		then opts.canPlayerDrive(seatPlayer, opts.vehicleModel)
		else (seatPlayer.UserId == opts.ownerUserId)

	if not authorized then
		ejectOccupant(opts.driveSeat)
		entry.activeDriver = nil
		lockToServerOwnership(opts.rootPart)
		return
	end

	if entry.activeDriver ~= seatPlayer then
		entry.activeDriver = seatPlayer
		if opts.rootPart:IsDescendantOf(workspace) and not opts.rootPart.Anchored then
			pcall(function()
				opts.rootPart:SetNetworkOwner(seatPlayer)
			end)
		end
	end
end

local function ensureHeartbeatLoop()
	if heartbeatConnection ~= nil then
		return
	end
	heartbeatConnection = RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for model, entry in tracked do
			local opts = entry.options
			if
				not model:IsDescendantOf(workspace) or not opts.rootPart:IsDescendantOf(workspace)
			then
				continue
			end

			syncSeatOwnership(entry)

			local decision = PhysicsValidationRules.step(entry.monitor, {
				timestamp = now,
				position = toVec3(opts.rootPart.Position),
				linearVelocity = toVec3(opts.rootPart.AssemblyLinearVelocity),
				angularVelocity = toVec3(opts.rootPart.AssemblyAngularVelocity),
			})

			if decision.action == "allow" then
				entry.lastValidCFrame = model:GetPivot()
			elseif decision.action == "revoke_and_rollback" then
				if entry.activeDriver ~= nil then
					entry.driverCooldownUntil[entry.activeDriver.UserId] = now
						+ REVOCATION_COOLDOWN_SECONDS
				end
				entry.activeDriver = nil
				ejectOccupant(opts.driveSeat)
				lockToServerOwnership(opts.rootPart)
				zeroAssemblyMotion(model, opts.rootPart)
				model:PivotTo(entry.lastValidCFrame)
				warn(
					string.format(
						"[VehiclePhysicsGuard] Rolled back vehicle '%s' (violation=%s, strikes=%.1f)",
						model.Name,
						tostring(decision.violation),
						decision.strikes
					)
				)
			elseif decision.action == "revoke_and_despawn" then
				if entry.activeDriver ~= nil then
					entry.driverCooldownUntil[entry.activeDriver.UserId] = now
						+ REVOCATION_COOLDOWN_SECONDS
				end
				entry.activeDriver = nil
				ejectOccupant(opts.driveSeat)
				lockToServerOwnership(opts.rootPart)
				zeroAssemblyMotion(model, opts.rootPart)
				warn(
					string.format(
						"[VehiclePhysicsGuard] Despawning vehicle '%s' (violation=%s, strikes=%.1f)",
						model.Name,
						tostring(decision.violation),
						decision.strikes
					)
				)
				local onDespawn = opts.onDespawnRequired
				VehiclePhysicsGuard.unregister(model)
				if onDespawn ~= nil then
					onDespawn(model, tostring(decision.violation))
				else
					model:Destroy()
				end
			end
		end
	end)
end

function VehiclePhysicsGuard.register(options: RegisterOptions)
	assert(RunService:IsServer(), "[VehiclePhysicsGuard] register() is server-only")
	assert(tracked[options.vehicleModel] == nil, "[VehiclePhysicsGuard] Vehicle already registered")

	VehiclePhysicsGuard.initCollisionGroups()
	for _, inst in options.vehicleModel:GetDescendants() do
		if inst:IsA("BasePart") then
			inst.CollisionGroup = COLLISION_GROUP_VEHICLES
		end
	end

	-- Immediately lock unoccupied assembly to server physics authority.
	lockToServerOwnership(options.rootPart)

	local vehicleTrove = Trove.new()
	local entry: TrackedVehicle = {
		options = options,
		trove = vehicleTrove,
		monitor = PhysicsValidationRules.newMonitor(options.envelopeConfig),
		lastValidCFrame = options.vehicleModel:GetPivot(),
		activeDriver = nil,
		driverCooldownUntil = {},
	}
	tracked[options.vehicleModel] = entry

	vehicleTrove:Connect(options.driveSeat:GetPropertyChangedSignal("Occupant"), function()
		syncSeatOwnership(entry)
	end)

	vehicleTrove:Connect(options.vehicleModel.AncestryChanged, function(_, parent)
		if parent == nil then
			VehiclePhysicsGuard.unregister(options.vehicleModel)
		end
	end)

	ensureHeartbeatLoop()
	syncSeatOwnership(entry)
end

function VehiclePhysicsGuard.unregister(vehicleModel: Model)
	local entry = tracked[vehicleModel]
	if entry == nil then
		return
	end
	tracked[vehicleModel] = nil
	entry.trove:Clean()

	if next(tracked) == nil and heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
end

return table.freeze(VehiclePhysicsGuard)
