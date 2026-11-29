--!strict
--[[
	Validators.luau — Hardened runtime input validators built on osyrisrblx/t.
	Used at every RemoteEvent, RemoteFunction, and persisted-data boundary.
	All client inputs are treated as untrusted.
]]

local Packages = script.Parent.Parent.Parent.Packages
local Types = require(script.Parent.Parent.Core.Types)
local t = require(Packages.t)

export type ValidatorFn = Types.ValidatorFn

local MAX_SAFE_INTEGER = 9007199254740991 -- 2^53 - 1

local Validators = {}

Validators.t = t

function Validators.isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function Validators.finiteNumber(minValue: number?, maxValue: number?): ValidatorFn
	return function(value: any): (boolean, string?)
		if not Validators.isFiniteNumber(value) then
			return false, "expected finite number"
		end
		local num = value :: number
		if minValue ~= nil and num < minValue then
			return false, "number below minimum"
		end
		if maxValue ~= nil and num > maxValue then
			return false, "number above maximum"
		end
		return true, nil
	end
end

function Validators.safeInteger(minValue: number?, maxValue: number?): ValidatorFn
	local effectiveMin = if minValue ~= nil
		then math.max(minValue, -MAX_SAFE_INTEGER)
		else -MAX_SAFE_INTEGER
	local effectiveMax = if maxValue ~= nil
		then math.min(maxValue, MAX_SAFE_INTEGER)
		else MAX_SAFE_INTEGER

	return function(value: any): (boolean, string?)
		if not Validators.isFiniteNumber(value) then
			return false, "expected finite integer"
		end
		local num = value :: number
		if num ~= math.floor(num) then
			return false, "expected whole integer"
		end
		if num < effectiveMin or num > effectiveMax then
			return false, "integer out of range"
		end
		return true, nil
	end
end

function Validators.boolean(): ValidatorFn
	return function(value: any): (boolean, string?)
		local ok = t.boolean(value)
		if not ok then
			return false, "expected boolean"
		end
		return true, nil
	end
end

function Validators.boundedString(minLength: number, maxLength: number): ValidatorFn
	assert(minLength >= 0 and maxLength >= minLength, "invalid string bounds")
	return function(value: any): (boolean, string?)
		if not t.string(value) then
			return false, "expected string"
		end
		local str = value :: string
		local byteLen = #str
		if byteLen < minLength or byteLen > maxLength then
			return false, "string length out of bounds"
		end
		if utf8.len(str) == nil then
			return false, "invalid UTF-8 string"
		end
		if string.find(str, "%z") ~= nil then
			return false, "null byte forbidden"
		end
		return true, nil
	end
end

function Validators.identifier(maxLength: number?): ValidatorFn
	local cap = maxLength or 64
	return function(value: any): (boolean, string?)
		if not t.string(value) then
			return false, "expected identifier string"
		end
		local str = value :: string
		if #str < 1 or #str > cap then
			return false, "identifier length out of bounds"
		end
		if string.match(str, "^[%w_%-]+$") == nil then
			return false, "identifier contains invalid characters"
		end
		return true, nil
	end
end

function Validators.quarterTurn(): ValidatorFn
	return Validators.safeInteger(0, 3)
end

function Validators.cellCoord(limit: number?): ValidatorFn
	local bound = limit or 1000
	return Validators.safeInteger(-bound, bound)
end

function Validators.plotAccessMode(): ValidatorFn
	return function(value: any): (boolean, string?)
		if value == "PUBLIC" or value == "FRIENDS_ONLY" or value == "PRIVATE" then
			return true, nil
		end
		return false, "expected plot access mode (PUBLIC, FRIENDS_ONLY, or PRIVATE)"
	end
end

function Validators.validateArgs(
	validators: { ValidatorFn },
	argCount: number,
	...: any
): (boolean, string?)
	local expectedCount = #validators
	if argCount > expectedCount then
		return false, "unexpected extra arguments"
	end
	for index = 1, expectedCount do
		local validator = validators[index]
		local argValue = select(index, ...)
		local ok, reason = validator(argValue)
		if not ok then
			return false, string.format("arg #%d invalid: %s", index, reason or "failed check")
		end
	end
	return true, nil
end

return table.freeze(Validators)
