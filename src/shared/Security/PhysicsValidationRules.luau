--!strict
--[[
	PhysicsValidationRules.luau — Pure kinematic & strike-budget validator for vehicles.

	WHY THIS EXISTS (Mandatory Refinements #3 & #4):
	CollisionGroups alone DO NOT stop client-owned vehicle exploits such as:
	  - CFrame teleportation across job/city checkpoints with zero velocity
	  - Fly-hacking / under-map tunneling
	  - NaN / Infinite CFrame or velocity injection (crashing physics steps)
	  - Extreme angular spin flinging unanchored props or lagging spatial queries

	This module is pure --!strict Luau with zero Roblox Instance dependencies so
	every kinematic rule and strike transition is deterministically tested in CI.
]]

export type Vec3 = {
	x: number,
	y: number,
	z: number,
}

export type EnvelopeConfig = {
	maxLinearSpeedStudsPerSec: number,
	speedToleranceMultiplier: number,
	maxAngularSpeedRadPerSec: number,
	teleportSlackStuds: number,
	hardTeleportStuds: number,
	minWorldY: number,
	maxWorldY: number,
	maxHorizontalRadius: number,
	strikeDecayPerSecond: number,
	rollbackStrikeThreshold: number,
	despawnStrikeThreshold: number,
}

export type KinematicSample = {
	timestamp: number,
	position: Vec3,
	linearVelocity: Vec3,
	angularVelocity: Vec3,
}

export type ViolationCode =
	"non_finite_state"
	| "out_of_world_bounds"
	| "hard_teleport"
	| "teleport_displacement"
	| "excessive_linear_speed"
	| "excessive_angular_velocity"

export type EnforcementAction = "allow" | "warn_only" | "revoke_and_rollback" | "revoke_and_despawn"

export type StepDecision = {
	action: EnforcementAction,
	violation: ViolationCode?,
	strikes: number,
}

export type MonitorState = {
	config: EnvelopeConfig,
	strikes: number,
	lastValidSample: KinematicSample?,
}

local DEFAULT_CONFIG: EnvelopeConfig = {
	maxLinearSpeedStudsPerSec = 140,
	speedToleranceMultiplier = 1.25,
	maxAngularSpeedRadPerSec = 28,
	teleportSlackStuds = 18,
	hardTeleportStuds = 160,
	minWorldY = -150,
	maxWorldY = 900,
	maxHorizontalRadius = 8192,
	strikeDecayPerSecond = 1.5,
	rollbackStrikeThreshold = 3.0,
	despawnStrikeThreshold = 6.0,
}

local function isFinite(n: number): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function isFiniteVec3(v: Vec3): boolean
	return isFinite(v.x) and isFinite(v.y) and isFinite(v.z)
end

local function magnitude(v: Vec3): number
	return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
end

local function distance(a: Vec3, b: Vec3): number
	local dx = a.x - b.x
	local dy = a.y - b.y
	local dz = a.z - b.z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function copyVec3(v: Vec3): Vec3
	return { x = v.x, y = v.y, z = v.z }
end

local function copySample(s: KinematicSample): KinematicSample
	return {
		timestamp = s.timestamp,
		position = copyVec3(s.position),
		linearVelocity = copyVec3(s.linearVelocity),
		angularVelocity = copyVec3(s.angularVelocity),
	}
end

local PhysicsValidationRules = {}

PhysicsValidationRules.DEFAULT_CONFIG = table.freeze(table.clone(DEFAULT_CONFIG)) :: EnvelopeConfig

function PhysicsValidationRules.createConfig(overrides: { [string]: number }?): EnvelopeConfig
	local merged: any = table.clone(DEFAULT_CONFIG)
	if overrides ~= nil then
		for key, val in overrides do
			if merged[key] ~= nil and isFinite(val) then
				merged[key] = val
			end
		end
	end
	return merged :: EnvelopeConfig
end

function PhysicsValidationRules.newMonitor(config: EnvelopeConfig?): MonitorState
	return {
		config = config or DEFAULT_CONFIG,
		strikes = 0,
		lastValidSample = nil,
	}
end

function PhysicsValidationRules.step(state: MonitorState, sample: KinematicSample): StepDecision
	local cfg = state.config

	-- 1. Immediate critical guard: NaN / Infinity poisoning
	if
		not isFinite(sample.timestamp)
		or not isFiniteVec3(sample.position)
		or not isFiniteVec3(sample.linearVelocity)
		or not isFiniteVec3(sample.angularVelocity)
	then
		state.strikes = cfg.despawnStrikeThreshold
		return {
			action = "revoke_and_despawn",
			violation = "non_finite_state",
			strikes = state.strikes,
		}
	end

	-- 2. Immediate world bounds / kill-plane / anti-fly ceiling check
	local horizDistSq = sample.position.x * sample.position.x
		+ sample.position.z * sample.position.z
	if
		sample.position.y < cfg.minWorldY
		or sample.position.y > cfg.maxWorldY
		or horizDistSq > (cfg.maxHorizontalRadius * cfg.maxHorizontalRadius)
	then
		state.strikes += cfg.rollbackStrikeThreshold
		local action: EnforcementAction = if state.lastValidSample ~= nil
				and state.strikes < cfg.despawnStrikeThreshold
			then "revoke_and_rollback"
			else "revoke_and_despawn"
		return {
			action = action,
			violation = "out_of_world_bounds",
			strikes = state.strikes,
		}
	end

	local prev = state.lastValidSample
	local dt = if prev ~= nil then math.max(0.001, sample.timestamp - prev.timestamp) else 0
	local maxAllowedSpeed = cfg.maxLinearSpeedStudsPerSec * cfg.speedToleranceMultiplier

	-- 3. Displacement / CFrame teleport detection against last valid server sample
	if prev ~= nil then
		local movedStuds = distance(sample.position, prev.position)
		local maxStepDistance = (maxAllowedSpeed * dt) + cfg.teleportSlackStuds

		if movedStuds > cfg.hardTeleportStuds and movedStuds > maxStepDistance * 2 then
			state.strikes = cfg.despawnStrikeThreshold
			return {
				action = "revoke_and_despawn",
				violation = "hard_teleport",
				strikes = state.strikes,
			}
		end

		if movedStuds > maxStepDistance then
			state.strikes += 2.0
			local action: EnforcementAction = if state.strikes >= cfg.despawnStrikeThreshold
				then "revoke_and_despawn"
				elseif state.strikes >= cfg.rollbackStrikeThreshold then "revoke_and_rollback"
				else "warn_only"
			if action == "warn_only" then
				-- Do NOT advance lastValidSample to an anomalous spike position
				return {
					action = "warn_only",
					violation = "teleport_displacement",
					strikes = state.strikes,
				}
			end
			return {
				action = action,
				violation = "teleport_displacement",
				strikes = state.strikes,
			}
		end
	end

	-- 4. Angular velocity anti-spin / anti-fling envelope
	local angularSpeed = magnitude(sample.angularVelocity)
	if angularSpeed > cfg.maxAngularSpeedRadPerSec then
		state.strikes += 1.5
		local action: EnforcementAction = if state.strikes >= cfg.despawnStrikeThreshold
			then "revoke_and_despawn"
			elseif state.strikes >= cfg.rollbackStrikeThreshold then "revoke_and_rollback"
			else "warn_only"
		return {
			action = action,
			violation = "excessive_angular_velocity",
			strikes = state.strikes,
		}
	end

	-- 5. Linear velocity speedhack envelope
	local linearSpeed = magnitude(sample.linearVelocity)
	if linearSpeed > maxAllowedSpeed then
		state.strikes += 1.0
		local action: EnforcementAction = if state.strikes >= cfg.despawnStrikeThreshold
			then "revoke_and_despawn"
			elseif state.strikes >= cfg.rollbackStrikeThreshold then "revoke_and_rollback"
			else "warn_only"
		return {
			action = action,
			violation = "excessive_linear_speed",
			strikes = state.strikes,
		}
	end

	-- Clean frame: decay strikes & record last known good server checkpoint
	if dt > 0 and state.strikes > 0 then
		state.strikes = math.max(0, state.strikes - cfg.strikeDecayPerSecond * dt)
	end
	state.lastValidSample = copySample(sample)

	return {
		action = "allow",
		violation = nil,
		strikes = state.strikes,
	}
end

return table.freeze(PhysicsValidationRules)
