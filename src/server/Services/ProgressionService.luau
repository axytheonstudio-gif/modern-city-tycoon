--!strict
--[[
	ProgressionService.luau — Draft-scoped XP, level, unlock & milestone library.

	Like EconomyService, this is a library INSIDE `DataService.mutate`, never a
	separate commit point: zero network endpoints, zero yields, and NEVER touches
	`draft.wallet` (EconomyService remains the sole wallet writer).

	ANTI-FARMING INVARIANTS:
	- XP is granted from `creditEarned` dollars (1 XP / $10) and grant-once entries
	  in `progression.completedMilestones` only. Refunds, undo/redo deltas, and the
	  Q2 starter grant award 0 XP.
	- Completed milestones are never revoked or re-granted.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local EconomyBalance = require(Shared.Economy.EconomyBalance)
local ProgressionRules = require(Shared.Economy.ProgressionRules)

local MAX_SAFE_INTEGER = 9007199254740991
local XP_PER_EARNED_DOLLARS = EconomyBalance.XP_PER_EARNED_DOLLARS

local ProgressionService = {
	Name = "ProgressionService",
}

local function isNonNegativeSafeInt(value: any): boolean
	return type(value) == "number"
		and value == value
		and value ~= math.huge
		and value >= 0
		and value <= MAX_SAFE_INTEGER
		and value == math.floor(value)
end

local function resolveNow(now: number?): number?
	local ts = if now ~= nil then now else os.time()
	if not isNonNegativeSafeInt(ts) then
		return nil
	end
	return ts
end

-- Pre-validates every field any progression mutation touches so a rejected call
-- leaves the draft completely untouched.
function ProgressionService.validateDraft(draft: any): boolean
	if
		type(draft) ~= "table"
		or type(draft.progression) ~= "table"
		or type(draft.economy) ~= "table"
	then
		return false
	end
	local prog = draft.progression
	local carry = draft.economy.xpDollarCarry
	return isNonNegativeSafeInt(prog.xpTotal)
		and isNonNegativeSafeInt(prog.xp)
		and isNonNegativeSafeInt(prog.level)
		and prog.level >= 1
		and type(prog.unlockedBlueprints) == "table"
		and type(prog.completedMilestones) == "table"
		and isNonNegativeSafeInt(carry)
		and carry <= EconomyBalance.MAX_XP_DOLLAR_CARRY
end

local function saturatingAdd(a: number, b: number): number
	if b >= MAX_SAFE_INTEGER - a then
		return MAX_SAFE_INTEGER
	end
	return a + b
end

-- Assumes `validateDraft` passed. Recomputes level/xp and applies level unlocks +
-- the grant-once `unlock_workshop` bonus, looping so bonus XP can cascade levels.
local function applyLevelUnlocks(prog: any, level: number)
	local unlocks = ProgressionRules.LEVEL_UNLOCKS[level]
	if unlocks ~= nil then
		for _, blueprintId in unlocks do
			prog.unlockedBlueprints[blueprintId] = true
		end
	end
end

local function syncLevelAndUnlocks(prog: any, now: number)
	local previousLevel = prog.level
	while true do
		local level, into = ProgressionRules.splitXp(prog.xpTotal)
		local newLevel = level :: number
		prog.level = newLevel
		prog.xp = into :: number
		-- Apply unlocks for EVERY crossed level, not just the final level (a single
		-- large grant can jump L1 -> L5 and must still unlock L3's urban_workshop).
		for crossed = math.max(1, previousLevel + 1), newLevel do
			applyLevelUnlocks(prog, crossed)
		end
		if
			newLevel >= ProgressionRules.WORKSHOP_UNLOCK_LEVEL
			and prog.completedMilestones.unlock_workshop == nil
		then
			-- Also self-heals legacy profiles whose level was already >= 3 pre-backfill.
			applyLevelUnlocks(prog, ProgressionRules.WORKSHOP_UNLOCK_LEVEL)
			prog.completedMilestones.unlock_workshop = now
			prog.xpTotal =
				saturatingAdd(prog.xpTotal, ProgressionRules.MILESTONE_XP.unlock_workshop)
			previousLevel = newLevel
		else
			break
		end
	end
end

function ProgressionService.grantXp(draft: any, amount: any, now: number?): (boolean, string?)
	if not isNonNegativeSafeInt(amount) then
		return false, "invalid_xp_amount"
	end
	local ts = resolveNow(now)
	if ts == nil then
		return false, "invalid_timestamp"
	end
	if not ProgressionService.validateDraft(draft) then
		return false, "invalid_progression_state"
	end
	if amount > 0 then
		local prog = draft.progression
		prog.xpTotal = saturatingAdd(prog.xpTotal, amount)
		syncLevelAndUnlocks(prog, ts)
	end
	return true, nil
end

-- Called by `EconomyService.creditEarned` AFTER wallet validation and credit.
function ProgressionService.grantEarnedDollars(
	draft: any,
	dollars: any,
	now: number?
): (boolean, string?)
	if not isNonNegativeSafeInt(dollars) then
		return false, "invalid_earned_amount"
	end
	local ts = resolveNow(now)
	if ts == nil then
		return false, "invalid_timestamp"
	end
	if not ProgressionService.validateDraft(draft) then
		return false, "invalid_progression_state"
	end
	if dollars == 0 then
		return true, nil
	end
	local total = draft.economy.xpDollarCarry + dollars
	local xpGain = math.floor(total / XP_PER_EARNED_DOLLARS)
	draft.economy.xpDollarCarry = total % XP_PER_EARNED_DOLLARS
	if xpGain > 0 then
		local prog = draft.progression
		prog.xpTotal = saturatingAdd(prog.xpTotal, xpGain)
		syncLevelAndUnlocks(prog, ts)
	end
	return true, nil
end

-- Evaluates committed layout + authoritative city income and awards each newly met
-- milestone once, in deterministic order.
function ProgressionService.reconcileMilestones(
	draft: any,
	cityIncomePerMinute: any,
	now: number?
): (boolean, string?)
	if not isNonNegativeSafeInt(cityIncomePerMinute) then
		return false, "invalid_city_income"
	end
	local ts = resolveNow(now)
	if ts == nil then
		return false, "invalid_timestamp"
	end
	if not ProgressionService.validateDraft(draft) then
		return false, "invalid_progression_state"
	end
	if type(draft.cityLayout) ~= "table" or type(draft.cityLayout.pieces) ~= "table" then
		return false, "invalid_layout"
	end
	local hasStudio = false
	for _, piece in draft.cityLayout.pieces do
		if type(piece) == "table" and piece.id == "corner_studio" then
			hasStudio = true
			break
		end
	end
	local earned = ProgressionRules.evaluateMilestones({
		pieceCount = #draft.cityLayout.pieces,
		hasCornerStudio = hasStudio,
		cityIncomePerMinute = cityIncomePerMinute,
	})
	for _, id in earned do
		if draft.progression.completedMilestones[id] == nil then
			draft.progression.completedMilestones[id] = ts
			local xp = ProgressionRules.MILESTONE_XP[id]
			draft.progression.xpTotal = saturatingAdd(draft.progression.xpTotal, xp)
			syncLevelAndUnlocks(draft.progression, ts)
		end
	end
	return true, nil
end

return table.freeze(ProgressionService)
