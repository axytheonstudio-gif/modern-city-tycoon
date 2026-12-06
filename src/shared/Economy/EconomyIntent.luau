--!strict
--[[
	EconomyIntent.luau — Pure validator for the closed set of economic intents.

	P4 INVARIANT: clients express *intent* only (blueprint id / uid / cell / turn /
	history sequence). Any payload carrying a client-asserted value field (price,
	cost, cash, amount, refund, cashDelta, balance, wallet) is rejected outright.
]]

local EconomyIntent = {}

export type IntentKind = "place" | "remove" | "move" | "undo" | "redo"

local ALLOWED_KEYS: { [string]: { [string]: boolean } } = {
	place = { kind = true, id = true, x = true, z = true, r = true },
	remove = { kind = true, uid = true },
	move = { kind = true, uid = true, x = true, z = true, r = true },
	undo = { kind = true, sequence = true },
	redo = { kind = true, sequence = true },
}

local FORBIDDEN_VALUE_KEYS: { [string]: boolean } = {
	price = true,
	cost = true,
	cash = true,
	amount = true,
	refund = true,
	cashDelta = true,
	balance = true,
	wallet = true,
	lifetimeCashEarned = true,
}

local function isSafeInt(value: any, min: number, max: number): boolean
	return type(value) == "number"
		and value == value
		and value ~= math.huge
		and value ~= -math.huge
		and value >= min
		and value <= max
		and value == math.floor(value)
end

local function isIdentifier(value: any): boolean
	return type(value) == "string"
		and #value >= 1
		and #value <= 64
		and string.match(value, "^[%w_%-]+$") ~= nil
end

local function hasCellAndTurn(intent: { [any]: any }): boolean
	return isSafeInt(intent.x, 0, 23) and isSafeInt(intent.z, 0, 23) and isSafeInt(intent.r, 0, 3)
end

function EconomyIntent.validate(intent: any): boolean
	if type(intent) ~= "table" then
		return false
	end
	local kind = intent.kind
	if type(kind) ~= "string" or ALLOWED_KEYS[kind] == nil then
		return false
	end
	local allowed = ALLOWED_KEYS[kind]
	for key, value in intent do
		if type(key) ~= "string" then
			return false
		end
		if FORBIDDEN_VALUE_KEYS[key] == true and value ~= nil then
			return false
		end
		if allowed[key] ~= true then
			return false
		end
	end

	if kind == "place" then
		return isIdentifier(intent.id) and hasCellAndTurn(intent)
	elseif kind == "remove" then
		return isSafeInt(intent.uid, 1, 9007199254740991)
	elseif kind == "move" then
		return isSafeInt(intent.uid, 1, 9007199254740991) and hasCellAndTurn(intent)
	elseif kind == "undo" or kind == "redo" then
		return isSafeInt(intent.sequence, 0, 9007199254740990)
	end
	return false
end

return table.freeze(EconomyIntent)
