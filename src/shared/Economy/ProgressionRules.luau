--!strict
--[[
	ProgressionRules.luau — Pure XP curve, level unlocks & grant-once milestone rules.

	Adopted provisionally by owner (2026-12-05):
	  - xpRequired(L)  = 100 * L
	  - cumulative(L)  = 50 * (L - 1) * L   (L1=0, L2=100, L3=300, L4=600, L5=1000)
	  - Earned income: +1 XP per $10 of `creditEarned` (refunds/grants/undo = 0 XP).
	  - Layout/income milestones are grant-once via `completedMilestones[id]` and are
	    never revoked or re-granted, so undo/rejoin cannot farm them.
]]

local MAX_SAFE_INTEGER = 9007199254740991

export type MilestoneContext = {
	pieceCount: number,
	hasCornerStudio: boolean,
	cityIncomePerMinute: number,
}

local ProgressionRules = {
	MAX_LEVEL = 1000,
}

local function isWhole(value: any): boolean
	return type(value) == "number"
		and value == value
		and value ~= math.huge
		and value ~= -math.huge
		and value == math.floor(value)
end

function ProgressionRules.xpRequiredForLevel(level: any): number?
	if not isWhole(level) or level < 1 or level > MAX_SAFE_INTEGER // 100 then
		return nil
	end
	return 100 * level
end

function ProgressionRules.cumulativeXpForLevel(level: any): number?
	if not isWhole(level) or level < 1 or level > ProgressionRules.MAX_LEVEL then
		return nil
	end
	-- 50 * (level - 1) * level <= 49,950,000 at MAX_LEVEL=1000: exact in IEEE-754.
	return 50 * (level - 1) * level
end

-- Exact integer binary search over [1, MAX_LEVEL]; immune to sqrt rounding near 2^53.
function ProgressionRules.levelForXpTotal(xpTotal: any): number?
	if not isWhole(xpTotal) or xpTotal < 0 or xpTotal > MAX_SAFE_INTEGER then
		return nil
	end
	local lo = 1
	local hi = ProgressionRules.MAX_LEVEL
	while lo < hi do
		local mid = math.floor((lo + hi + 1) / 2)
		local threshold = ProgressionRules.cumulativeXpForLevel(mid) :: number
		if threshold <= xpTotal then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo
end

-- Returns (level, xpIntoLevel) or nil for invalid totals.
function ProgressionRules.splitXp(xpTotal: any): (number?, number?)
	local level = ProgressionRules.levelForXpTotal(xpTotal)
	if level == nil then
		return nil, nil
	end
	local base = ProgressionRules.cumulativeXpForLevel(level) :: number
	return level, xpTotal - base
end

-- Deterministic evaluation order matters for reproducible timestamps in specs.
local MILESTONE_ORDER: { string } = table.freeze({
	"first_building",
	"first_studio",
	"three_buildings",
	"five_buildings",
	"income_100",
	"income_300",
})

local MILESTONE_XP: { [string]: number } = table.freeze({
	first_building = 25,
	first_studio = 25,
	three_buildings = 25,
	five_buildings = 50,
	income_100 = 75,
	income_300 = 150,
	unlock_workshop = 100,
})

local LEVEL_UNLOCKS: { [number]: { string } } = table.freeze({
	[3] = table.freeze({ "urban_workshop" }),
})

ProgressionRules.MILESTONE_XP = MILESTONE_XP
ProgressionRules.LEVEL_UNLOCKS = LEVEL_UNLOCKS
ProgressionRules.WORKSHOP_UNLOCK_LEVEL = 3

function ProgressionRules.evaluateMilestones(ctx: MilestoneContext): { string }
	local earned: { string } = {}
	for _, id in MILESTONE_ORDER do
		local met = false
		if id == "first_building" then
			met = ctx.pieceCount >= 1
		elseif id == "first_studio" then
			met = ctx.hasCornerStudio
		elseif id == "three_buildings" then
			met = ctx.pieceCount >= 3
		elseif id == "five_buildings" then
			met = ctx.pieceCount >= 5
		elseif id == "income_100" then
			met = ctx.cityIncomePerMinute >= 100
		elseif id == "income_300" then
			met = ctx.cityIncomePerMinute >= 300
		end
		if met then
			table.insert(earned, id)
		end
	end
	return earned
end

return table.freeze(ProgressionRules)
