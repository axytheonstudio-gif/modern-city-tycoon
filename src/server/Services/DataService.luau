--!strict
--[[
	DataService.luau — Server-authoritative player profile lifecycle service.

	Wraps MadStudioRoblox/ProfileStore (Apache-2.0) with:
	  - Session locking & clean OnSessionEnd release handling
	  - GDPR UserId tagging (`AddUserId`)
	  - Mandatory versioned migration & deep schema validation (`ProfileMigrations`)
	  - Strict server-only read/mutate gates (raw Profile.Data is never exposed to clients)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Packages = ReplicatedStorage:WaitForChild("Packages")

local EconomyBalance = require(Shared.Economy.EconomyBalance)
local EconomyRules = require(Shared.Economy.EconomyRules)
local ProfileMigrations = require(Shared.Data.ProfileMigrations)
local ProfileSchema = require(Shared.Data.ProfileSchema)
local Signal = require(Packages.Signal)
local TableUtil = require(Packages.TableUtil)
local Types = require(Shared.Core.Types)

local EconomyService = require(script.Parent.EconomyService)
local ProfileStore = require(script.Parent.Parent.Vendor.ProfileStore)
local TelemetryService = require(script.Parent.TelemetryService)

local STORE_NAME = "MCT_PlayerProfiles_v1"

type LoadedSession = {
	rawProfile: any,
	data: ProfileSchema.PlayerProfileData,
}

local DataService = {
	Name = "DataService",
	Priority = 100, -- Boots before gameplay services that depend on persisted state
	ProfileLoaded = Signal.new(),
	ProfileUpdated = Signal.new(),
	ProfileReleasing = Signal.new(),
}

local SAVE_REQUEST_DELAY_SECONDS = EconomyBalance.SAVE_REQUEST_DEBOUNCE_SECONDS

export type StarterGrantConfig = {
	startingCash: number,
	maxCash: number,
}

local starterGrantConfig: StarterGrantConfig? = nil
local store: any = nil
local sessions: { [Player]: LoadedSession } = {}
local saveScheduled: { [Player]: boolean } = {}

local function keyForUserId(userId: number): string
	return string.format("Player_%d", userId)
end

function DataService:Init()
	if store ~= nil then
		return
	end
	local baseStore = ProfileStore.New(STORE_NAME, ProfileSchema.createDefault())
	-- Use Mock store automatically in Studio offline tests if DataStore access is unavailable.
	if RunService:IsStudio() and ProfileStore.DataStoreState == "NoAccess" then
		warn("[DataService] Studio DataStore access disabled; falling back to ProfileStore.Mock")
		store = baseStore.Mock
	else
		store = baseStore
	end
end

function DataService:Start()
	-- Player lifecycle is dispatched deterministically by ServiceRegistry.
end

function DataService:OnPlayerAdded(player: Player)
	assert(store ~= nil, "[DataService] Store not initialized")

	local profile = store:StartSessionAsync(keyForUserId(player.UserId), {
		Cancel = function(): boolean
			return player.Parent ~= Players
		end,
	})

	if profile == nil then
		if player.Parent == Players then
			player:Kick("Unable to acquire your city profile lock. Please rejoin in a moment.")
		end
		return
	end

	profile:AddUserId(player.UserId)

	if player.Parent ~= Players then
		profile:EndSession()
		return
	end

	local migrated = ProfileMigrations.migrateAndValidate(profile.Data)
	if not migrated.ok then
		warn(
			string.format(
				"[DataService] Profile validation/migration failed for UserId %d: %s",
				player.UserId,
				migrated.err
			)
		)
		profile:EndSession()
		player:Kick("Your save data could not be safely validated. No data was overwritten.")
		return
	end

	-- Commit validated, migrated table back to Profile.Data atomically before session activates.
	profile.Data = migrated.value

	local session: LoadedSession = {
		rawProfile = profile,
		data = migrated.value,
	}
	sessions[player] = session

	profile.OnSessionEnd:Connect(function()
		saveScheduled[player] = nil
		if sessions[player] == session then
			DataService.ProfileReleasing:Fire(player)
			sessions[player] = nil
		end
		if player.Parent == Players then
			player:Kick("Your profile session ended or was opened on another server.")
		end
	end)

	-- Q2: one-time non-earned top-up BEFORE the first ProfileLoaded snapshot so the
	-- client never sees $0 followed by a correction. Runs only when explicitly
	-- configured (production leaves this nil until Studio/DataStore acceptance).
	local grantConfig = starterGrantConfig
	if grantConfig ~= nil and session.data.progression.completedMilestones.starter_grant == nil then
		local granted = DataService.mutate(player, function(draft: ProfileSchema.PlayerProfileData)
			local ok, grantErr = EconomyService.claimStarterGrant(
				draft,
				grantConfig.startingCash,
				grantConfig.maxCash
			)
			if not ok then
				error(grantErr)
			end
		end)
		if granted.ok then
			TelemetryService.increment("starterGrants")
			DataService.requestSave(player)
		else
			warn(
				string.format(
					"[DataService] Starter grant failed for UserId %d: %s",
					player.UserId,
					tostring(granted.err)
				)
			)
		end
	end

	DataService.ProfileLoaded:Fire(player, ProfileSchema.toClientSnapshot(session.data))
end

function DataService.configureStarterGrant(config: StarterGrantConfig?)
	if config == nil then
		starterGrantConfig = nil
		return true
	end
	if
		not EconomyRules.isWholeAmount(config.startingCash)
		or not EconomyRules.isWholeAmount(config.maxCash)
		or config.maxCash < 1
		or config.startingCash > config.maxCash
	then
		return false
	end
	starterGrantConfig = table.freeze({
		startingCash = config.startingCash,
		maxCash = config.maxCash,
	})
	return true
end

function DataService:OnPlayerRemoving(player: Player)
	saveScheduled[player] = nil
	local session = sessions[player]
	if session ~= nil then
		DataService.ProfileReleasing:Fire(player)
		sessions[player] = nil
		session.rawProfile:EndSession()
	end
end

--[[
	Requests a deferred ProfileStore save outside any `mutate` callback (P3).
	ProfileStore `Profile:Save()` spawns `SaveProfileAsync` internally; we coalesce
	bursts per player and verify the session is still the active one before saving.
	Returns false when coalesced or when no active session exists.
]]
function DataService.requestSave(player: Player): boolean
	local session = sessions[player]
	if session == nil or not session.rawProfile:IsActive() then
		saveScheduled[player] = nil
		return false
	end
	if saveScheduled[player] then
		return false
	end
	saveScheduled[player] = true
	task.delay(SAVE_REQUEST_DELAY_SECONDS, function()
		saveScheduled[player] = nil
		if sessions[player] ~= session or not session.rawProfile:IsActive() then
			return
		end
		TelemetryService.increment("profileSaveRequests")
		local ok, saveErr = pcall(function(): any
			session.rawProfile:Save()
			return nil
		end)
		if not ok then
			TelemetryService.increment("profileSaveFailures")
			warn(
				string.format(
					"[DataService] Deferred save failed for UserId %d: %s",
					player.UserId,
					tostring(saveErr)
				)
			)
		end
	end)
	return true
end

function DataService.isLoaded(player: Player): boolean
	local session = sessions[player]
	return session ~= nil and session.rawProfile:IsActive()
end

function DataService.getSnapshot(player: Player): ProfileSchema.ClientProfileSnapshot?
	local session = sessions[player]
	if session == nil then
		return nil
	end
	return ProfileSchema.toClientSnapshot(session.data)
end

--[[
	Executes a server-authoritative atomic mutation against a loaded player's profile.
	Validates the resulting profile structure before committing; rolls back on error or
	schema violation so invalid currency/ownership states can never enter Profile.Data.
]]
function DataService.mutate(
	player: Player,
	mutator: (draft: ProfileSchema.PlayerProfileData) -> ()
): Types.Result<ProfileSchema.ClientProfileSnapshot, string>
	local session = sessions[player]
	if session == nil or not session.rawProfile:IsActive() then
		return { ok = false, err = "profile_not_active" }
	end

	local draft = TableUtil.Copy(session.data, true)
	local okCall, callErr = pcall(function(): any
		mutator(draft)
		return nil
	end)
	if not okCall then
		TelemetryService.increment("profileMutationFailures")
		-- Full diagnostic detail stays in server logs; callers receive only stable
		-- domain codes so server script paths never reach RPC replies or toasts.
		warn(
			string.format(
				"[DataService] Mutation raised for UserId %d: %s",
				player.UserId,
				tostring(callErr)
			)
		)
		return { ok = false, err = "mutation_failed" }
	end

	local valid, validErr = ProfileSchema.validate(draft)
	if not valid then
		TelemetryService.increment("profileSchemaRejections")
		warn(
			string.format(
				"[DataService] Mutation rejected by schema for UserId %d: %s",
				player.UserId,
				tostring(validErr)
			)
		)
		return { ok = false, err = "schema_violation" }
	end

	session.data = draft
	session.rawProfile.Data = draft
	local snapshot = ProfileSchema.toClientSnapshot(draft)
	-- Fire a separate deep copy so subscribers cannot mutate the returned result.
	DataService.ProfileUpdated:Fire(player, ProfileSchema.toClientSnapshot(draft))
	return {
		ok = true,
		value = snapshot,
	}
end

return DataService
