--!strict
--[[
	EconomyBalance.luau — Owner-approved Phase 3 tuning constants (2026-12-05).

	ACTIVATION GATE (Friday #5 + owner final restriction):
	`PRODUCTION_ACTIVATED` is FALSE. Even though D3-D10 are approved, live costs,
	passive income and starter grants must NOT activate before real Roblox Studio
	and live DataStore acceptance testing. While false, production keeps
	`economyEnabled = false`, `BlueprintCatalog.cost = nil`, and protocol
	`0.4.0-phase2.1` (D10 bump happens only when Phase 3B goes live).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Buildings.BlueprintCatalog)

local EconomyRules = require(script.Parent.EconomyRules)

local PRODUCTION_ACTIVATED = false

local PRICES: { [string]: number } = table.freeze({
	courtyard_home = 250,
	corner_studio = 400,
	urban_workshop = 900,
	planter = 50,
})

local INCOME_PER_MINUTE: { [string]: number } = table.freeze({
	courtyard_home = 12,
	corner_studio = 25,
	urban_workshop = 55,
	planter = 0,
})

local CATEGORY_MULTIPLIERS: { [string]: number } = table.freeze({
	Residential = 1.0,
	Commercial = 1.0,
	Industrial = 1.0,
	Decorations = 0.0,
})

local EconomyBalance = {
	STARTING_CASH = 1000,
	MAX_CASH = 999999999,
	REFUND_RATIO = 0.5,
	MAX_CITY_INCOME = 1500,
	INCOME_TICK_SECONDS = 5,
	TICKS_PER_MINUTE = 12,
	MAX_FRACTIONAL_CARRY = 11,
	PASSIVE_SAVE_INTERVAL_SECONDS = 60,
	SAVE_REQUEST_DEBOUNCE_SECONDS = 2,
	XP_PER_EARNED_DOLLARS = 10,
	MAX_XP_DOLLAR_CARRY = 9,
	PRICES = PRICES,
	INCOME_PER_MINUTE = INCOME_PER_MINUTE,
	CATEGORY_MULTIPLIERS = CATEGORY_MULTIPLIERS,
}

-- Structural self-check: every production blueprint has a whole price & rate, and
-- the policy passes EconomyRules validation before any server can inject it.
do
	for _, def in Catalog.list() do
		local price = PRICES[def.id]
		local rate = INCOME_PER_MINUTE[def.id]
		assert(EconomyRules.isWholeAmount(price), "missing/invalid price for " .. def.id)
		assert(
			EconomyRules.isWholeAmount(rate) and rate <= Catalog.MAX_INCOME_PER_MINUTE,
			"missing/invalid income for " .. def.id
		)
		local mult = CATEGORY_MULTIPLIERS[def.category]
		assert(
			type(mult) == "number" and mult >= 0 and mult <= 100,
			"invalid category multiplier for " .. def.category
		)
	end
	assert(60 % EconomyBalance.INCOME_TICK_SECONDS == 0, "tick must divide 60s evenly")
	assert(
		60 / EconomyBalance.INCOME_TICK_SECONDS == EconomyBalance.TICKS_PER_MINUTE,
		"TICKS_PER_MINUTE mismatch"
	)
	assert(
		EconomyBalance.MAX_FRACTIONAL_CARRY == EconomyBalance.TICKS_PER_MINUTE - 1,
		"fractionalCarry bound mismatch"
	)
end

function EconomyBalance.isActivated(): boolean
	return PRODUCTION_ACTIVATED
end

function EconomyBalance.createPolicy(): EconomyRules.TransactionPolicy
	local overrides: { [string]: number } = {}
	for id, price in PRICES do
		overrides[id] = price
	end
	return table.freeze({
		refundRatio = EconomyBalance.REFUND_RATIO,
		maxCash = EconomyBalance.MAX_CASH,
		priceOverrides = table.freeze(overrides),
	})
end

--[[
	Q1 / Friday #2: nominal unsaved passive-income exposure at the city income cap:
	  (PASSIVE_SAVE_INTERVAL_SECONDS + SAVE_REQUEST_DEBOUNCE_SECONDS)
	    * (MAX_CITY_INCOME / 60)
	= 62 s * $25/s = $1,550 BEFORE asynchronous DataStore write latency or failures.
	This is an arithmetic estimate, NOT a strict durability guarantee.
]]
function EconomyBalance.nominalMaxExposureCash(): number
	local windowSeconds = EconomyBalance.PASSIVE_SAVE_INTERVAL_SECONDS
		+ EconomyBalance.SAVE_REQUEST_DEBOUNCE_SECONDS
	return math.floor(windowSeconds * (EconomyBalance.MAX_CITY_INCOME / 60) + 1e-9)
end

return table.freeze(EconomyBalance)
