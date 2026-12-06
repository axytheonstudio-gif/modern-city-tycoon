--!strict
--[[
	EconomyRules.luau — Pure, stateless economic arithmetic & policy validation.

	APPROVAL BOUNDARY (Owner rulings 2026-12-05):
	- D1 (transaction design) and D2 Option A (mirrored cashDelta) are APPROVED.
	- D3–D10 and all numeric tuning values remain UNAPPROVED: production passes no
	  TransactionPolicy, so every economic path fails closed (`economy_unavailable`).
	- Contains NO game:GetService, NO Instances, NO mutable state. 100% table-testable.
]]

local MAX_SAFE_INTEGER = 9007199254740991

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

return table.freeze(EconomyRules)
