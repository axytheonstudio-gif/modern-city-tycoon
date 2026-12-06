--!strict
--[[
	EconomyRules.luau — Pure, stateless economic arithmetic & policy validation.

	APPROVAL & ACTIVATION BOUNDARY (Owner rulings 2026-12-05, post-Friday review):
	- D1–D10 and Q1–Q3 are APPROVED (D3–D10 provisionally; see EconomyBalance and
	  docs/PHASE_3B_COMPLETION_REPORT.md).
	- Production economy remains GATED OFF (`EconomyBalance.PRODUCTION_ACTIVATED =
	  false`): `BuildingService` injects no TransactionPolicy until Studio + live
	  DataStore acceptance, so live economic paths fail closed (`economy_unavailable`).
	- Pure table math over Catalog definitions only: NO Instances, NO mutable state.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Buildings.BlueprintCatalog)

local MAX_SAFE_INTEGER = 9007199254740991
local TICKS_PER_MINUTE = 12
local MAX_FRACTIONAL_CARRY = TICKS_PER_MINUTE - 1

export type PricedDefinition = {
	id: string,
	cost: number?,
}

export type TransactionPolicy = {
	-- Fraction of price returned on demolition, in [0, 1], floored to an integer.
	refundRatio: number,
	-- Hard upper bound on wallet.cash (positive safe integer).
	maxCash: number,
	-- Optional server-side per-blueprint price overrides; falls back to def.cost.
	priceOverrides: { [string]: number }?,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local EconomyRules = {
	MAX_SAFE_CASH = MAX_SAFE_INTEGER,
}

function EconomyRules.isWholeAmount(value: any): boolean
	return isFinite(value)
		and (value :: number) >= 0
		and (value :: number) <= MAX_SAFE_INTEGER
		and (value :: number) == math.floor(value :: number)
end

function EconomyRules.isValidCashDelta(value: any): boolean
	return isFinite(value)
		and math.abs(value :: number) <= MAX_SAFE_INTEGER
		and (value :: number) == math.floor(value :: number)
end

function EconomyRules.isValidPolicy(policy: any): boolean
	if type(policy) ~= "table" then
		return false
	end
	local ratio = policy.refundRatio
	if not isFinite(ratio) or ratio < 0 or ratio > 1 then
		return false
	end
	local maxCash = policy.maxCash
	if not EconomyRules.isWholeAmount(maxCash) or maxCash < 1 then
		return false
	end
	local overrides = policy.priceOverrides
	if overrides ~= nil then
		if type(overrides) ~= "table" then
			return false
		end
		for key, price in overrides do
			if type(key) ~= "string" or #key < 1 or #key > 64 then
				return false
			end
			if not EconomyRules.isWholeAmount(price) then
				return false
			end
		end
	end
	return true
end

--[[
	Derives the server-side unit price for a blueprint. Returns nil when unpriced:
	an unset price is NEVER treated as zero.
]]
function EconomyRules.priceOf(def: any, priceOverrides: { [string]: number }?): number?
	if type(def) ~= "table" or type(def.id) ~= "string" then
		return nil
	end
	if priceOverrides ~= nil then
		local override = priceOverrides[def.id]
		if override ~= nil then
			return if EconomyRules.isWholeAmount(override) then override else nil
		end
	end
	local cost = def.cost
	return if EconomyRules.isWholeAmount(cost) then cost else nil
end

--[[
	Floors `price * refundRatio` to an integer in [0, price]. Flooring guarantees a
	refund can never exceed the proportional entitlement. A 1e-9 epsilon corrects
	only IEEE-754 representation error (e.g. 100 * 0.29 == 28.999999999999996)
	without rounding genuine fractional parts up.
]]
function EconomyRules.refundOf(price: any, refundRatio: any): number?
	if not EconomyRules.isWholeAmount(price) then
		return nil
	end
	if not isFinite(refundRatio) or refundRatio < 0 or refundRatio > 1 then
		return nil
	end
	local raw = (price :: number) * (refundRatio :: number)
	local floored = math.floor(raw + 1e-9)
	if floored < 0 then
		return 0
	end
	if floored > (price :: number) then
		return price :: number
	end
	return floored
end

--[[
	D2 Option A: exact negation of a recorded cashDelta. Returns nil for nil/zero
	so non-economic history entries never carry redundant zero keys.
]]
function EconomyRules.mirrorDelta(cashDelta: number?): number?
	if cashDelta == nil then
		return nil
	end
	if not EconomyRules.isValidCashDelta(cashDelta) or cashDelta == 0 then
		return nil
	end
	return -cashDelta
end

function EconomyRules.isValidCarry(value: any): boolean
	return EconomyRules.isWholeAmount(value) and value <= MAX_FRACTIONAL_CARRY
end

--[[
	D5: effective per-building income = floor(baseRate * categoryMultiplier + 1e-9).
	An unset income rate (e.g. decorations or unpriced fixtures) earns 0, never nil.
	Returns nil only when the blueprint or multiplier is malformed.
]]
function EconomyRules.effectiveBuildingIncome(
	def: any,
	incomeOverrides: { [string]: number }?,
	categoryMultipliers: { [string]: number }?
): number?
	if type(def) ~= "table" or type(def.id) ~= "string" or type(def.category) ~= "string" then
		return nil
	end
	local base: any = if incomeOverrides ~= nil then incomeOverrides[def.id] else nil
	if base == nil then
		base = def.incomePerMinute
	end
	if base == nil then
		return 0
	end
	if not EconomyRules.isWholeAmount(base) or base > Catalog.MAX_INCOME_PER_MINUTE then
		return nil
	end
	local multiplier: any = 1.0
	if categoryMultipliers ~= nil then
		local configured = categoryMultipliers[def.category]
		if configured ~= nil then
			multiplier = configured
		end
	end
	if not isFinite(multiplier) or multiplier < 0 or multiplier > 1000 then
		return nil
	end
	return math.floor(base * multiplier + 1e-9)
end

--[[
	D5: sums effective per-building rates over committed layout pieces and clamps to
	`maxCityIncome`. Fails closed (`nil, "invalid_layout"`) on unknown blueprints,
	non-table layouts, per-blueprint counts above `maxCount`, or invalid multipliers.
]]
function EconomyRules.cityIncomePerMinute(
	pieces: any,
	incomeOverrides: { [string]: number }?,
	categoryMultipliers: { [string]: number }?,
	maxCityIncome: any
): (number?, string?)
	if type(pieces) ~= "table" then
		return nil, "invalid_layout"
	end
	if not EconomyRules.isWholeAmount(maxCityIncome) or maxCityIncome < 1 then
		return nil, "invalid_limit"
	end
	local counts: { [string]: number } = {}
	local total = 0
	for _, piece in pieces do
		if type(piece) ~= "table" or type(piece.id) ~= "string" then
			return nil, "invalid_layout"
		end
		local def = Catalog.get(piece.id)
		if def == nil then
			return nil, "invalid_layout"
		end
		local nextCount = (counts[def.id] or 0) + 1
		if nextCount > def.maxCount then
			return nil, "invalid_layout"
		end
		counts[def.id] = nextCount
		local earned =
			EconomyRules.effectiveBuildingIncome(def, incomeOverrides, categoryMultipliers)
		if earned == nil then
			return nil, "invalid_income_config"
		end
		-- Clamp accumulation but KEEP validating remaining pieces: an early return
		-- at the cap would skip an invalid/unknown piece later in the layout.
		if earned >= (maxCityIncome :: number) - total then
			total = maxCityIncome :: number
		else
			total += earned
		end
	end
	return total, nil
end

--[[
	Q3: exact O(1) accrual over `tickCount` 5-second ticks using integer twelfths:
	  total      = carry + ratePerMinute * tickCount
	  payout     = floor(total / 12)
	  nextCarry  = total % 12   (always 0..11)
	Algebraically identical to running `tickCount` sequential single ticks, so
	scheduler hitches / missed intervals catch up with zero drift.
]]
function EconomyRules.accrueTicks(
	carry: any,
	ratePerMinute: any,
	tickCount: any
): (number?, number?)
	if not EconomyRules.isValidCarry(carry) then
		return nil, nil
	end
	if
		not EconomyRules.isWholeAmount(ratePerMinute) or not EconomyRules.isWholeAmount(tickCount)
	then
		return nil, nil
	end
	if ratePerMinute > 0 and tickCount > math.floor((MAX_SAFE_INTEGER - carry) / ratePerMinute) then
		return nil, nil
	end
	local total = carry + ratePerMinute * tickCount
	return math.floor(total / TICKS_PER_MINUTE), total % TICKS_PER_MINUTE
end

return table.freeze(EconomyRules)
