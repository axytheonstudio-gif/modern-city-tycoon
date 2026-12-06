--!strict
--[[
	ProfileMigrations.luau — Deterministic, non-destructive player data migration runner.

	SAFETY GUARANTEES:
	1. Always clones raw input before mutating; a failed step never mutates caller state.
	2. Rejects future schema versions (`schemaVersion > targetVersion`) so older servers
	   during rolling game updates never downgrade or corrupt newer profile records.
	3. Runs sequential step migrations (`v -> v + 1`), reconciles missing template keys,
	   and runs full `ProfileSchema.validate` before returning `{ ok = true, value = ... }`.
]]

local Packages = script.Parent.Parent.Parent.Packages
local ProfileSchema = require(script.Parent.ProfileSchema)
local TableUtil = require(Packages.TableUtil)
local Types = require(script.Parent.Parent.Core.Types)
local Validators = require(script.Parent.Parent.Net.Validators)

export type MigrationStep = (draft: { [string]: any }) -> ()
export type StepRegistry = { [number]: MigrationStep }

-- Default production step registry keyed by `fromVersion` (migrates `fromVersion` -> `fromVersion + 1`).
-- Version 0 -> 1 upgrades legacy/unversioned pre-schema payloads.
-- Version 1 -> 2 non-destructively adds Phase 1 `plotPreferences` while preserving all existing data.
local DEFAULT_STEPS: StepRegistry = {
	[0] = function(draft: { [string]: any })
		if type(draft.cash) == "number" and draft.wallet == nil then
			local legacyCash = math.max(0, math.floor(draft.cash))
			draft.wallet = {
				cash = legacyCash,
				lifetimeCashEarned = legacyCash,
			}
			draft.cash = nil
		end
		draft.schemaVersion = 1
	end,

	[1] = function(draft: { [string]: any })
		if type(draft.plotPreferences) ~= "table" then
			draft.plotPreferences = {
				defaultAccessMode = "PUBLIC",
				preferredPlotIndex = 0,
			}
		else
			local mode = draft.plotPreferences.defaultAccessMode
			if mode ~= "PUBLIC" and mode ~= "FRIENDS_ONLY" and mode ~= "PRIVATE" then
				draft.plotPreferences.defaultAccessMode = "PUBLIC"
			end
			local prefIdx = draft.plotPreferences.preferredPlotIndex
			if
				type(prefIdx) ~= "number"
				or prefIdx ~= math.floor(prefIdx)
				or prefIdx < 0
				or prefIdx > 8
			then
				draft.plotPreferences.preferredPlotIndex = 0
			end
		end
		draft.schemaVersion = 2
	end,
}

local ProfileMigrations = {}

function ProfileMigrations.migrateAndValidate(
	rawData: any,
	customSteps: StepRegistry?,
	customTargetVersion: number?
): Types.Result<ProfileSchema.PlayerProfileData, string>
	if type(rawData) ~= "table" then
		return { ok = false, err = "profile_not_table" }
	end

	local steps = customSteps or DEFAULT_STEPS
	local targetVersion = customTargetVersion or ProfileSchema.CURRENT_SCHEMA_VERSION

	local rawVersion = rawData.schemaVersion
	local currentVersion: number
	if rawVersion == nil then
		currentVersion = 0
	else
		if
			not Validators.isFiniteNumber(rawVersion)
			or rawVersion ~= math.floor(rawVersion)
			or rawVersion < 0
		then
			return { ok = false, err = "corrupt_schema_version" }
		end
		currentVersion = rawVersion
	end

	if currentVersion > targetVersion then
		return {
			ok = false,
			err = string.format("future_schema_version:%d>%d", currentVersion, targetVersion),
		}
	end

	local draft: { [string]: any } = TableUtil.Copy(rawData, true)

	while currentVersion < targetVersion do
		local stepFn = steps[currentVersion]
		if stepFn == nil then
			return {
				ok = false,
				err = string.format(
					"missing_migration_step:%d->%d",
					currentVersion,
					currentVersion + 1
				),
			}
		end

		local nextVersion = currentVersion + 1
		local stepOk, stepErr = pcall(function(): any
			stepFn(draft)
			return nil
		end)
		if not stepOk then
			return {
				ok = false,
				err = string.format(
					"migration_step_failed:%d->%d:%s",
					currentVersion,
					nextVersion,
					tostring(stepErr)
				),
			}
		end

		draft.schemaVersion = nextVersion
		currentVersion = nextVersion
	end

	local reconciled = ProfileSchema.reconcile(draft)
	reconciled.schemaVersion = targetVersion

	if
		customTargetVersion == nil
		or customTargetVersion == ProfileSchema.CURRENT_SCHEMA_VERSION
	then
		local valid, validationErr = ProfileSchema.validate(reconciled)
		if not valid then
			return {
				ok = false,
				err = string.format("post_migration_validation_failed:%s", tostring(validationErr)),
			}
		end
	end

	return {
		ok = true,
		value = reconciled,
	}
end

return table.freeze(ProfileMigrations)
