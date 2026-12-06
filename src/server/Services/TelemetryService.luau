--!strict
--[[
	TelemetryService.luau — Server-only, bounded in-memory readiness counters.

	SECURITY & PRIVACY INVARIANTS:
	1. Dependency-free leaf module: safe to require from DataService, PlotService,
	   BuildingService, or bootstrap without circular module graphs.
	2. Fixed whitelisted counter keys only: unknown keys are ignored so callers can
	   never grow memory with unbounded dynamic event names.
	3. Stores aggregate counts only — no UserIds, usernames, IP/device data, or error
	   payloads are retained, and nothing is replicated to clients or sent over HTTP.
]]

local MAX_SAFE_INTEGER = 9007199254740991

export type CounterSnapshot = { [string]: number }

export type NetMetrics = {
	accepted: number,
	rejectedValidation: number,
	rejectedRateLimit: number,
	rejectedReentrancy: number,
	rejectedMissingHandler: number,
	handlerErrors: number,
}

local COUNTER_ORDER: { string } = {
	"plotDegradedArrivals",
	"plotHandoffs",
	"plotQuarantineSkips",
	"profileMutationFailures",
	"profileSchemaRejections",
	"profileSaveRequests",
	"profileSaveFailures",
	"starterGrants",
	"incomeTicks",
	"incomePayouts",
	"incomeVaultFullSkips",
	"incomeInvalidLayoutSkips",
	"incomeMutationFailures",
	"buildingQuarantines",
	"buildingRestoreFailures",
	"netAccepted",
	"netValidationRejections",
	"netRateLimitRejections",
	"netReentrancyRejections",
	"netMissingHandlerRejections",
	"netHandlerErrors",
}

local ALLOWED: { [string]: boolean } = {}
local counts: { [string]: number } = {}
for _, key in COUNTER_ORDER do
	ALLOWED[key] = true
	counts[key] = 0
end

local NET_FIELD_MAP: { [string]: string } = {
	netAccepted = "accepted",
	netValidationRejections = "rejectedValidation",
	netRateLimitRejections = "rejectedRateLimit",
	netReentrancyRejections = "rejectedReentrancy",
	netMissingHandlerRejections = "rejectedMissingHandler",
	netHandlerErrors = "handlerErrors",
}

local function saturatingAdd(current: number, delta: number): number
	if delta >= MAX_SAFE_INTEGER - current then
		return MAX_SAFE_INTEGER
	end
	return current + delta
end

local function readFiniteCount(value: any): number
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return 0
	end
	if value <= 0 then
		return 0
	end
	if value >= MAX_SAFE_INTEGER then
		return MAX_SAFE_INTEGER
	end
	return math.floor(value)
end

local TelemetryService = {
	Name = "TelemetryService",
	Priority = 110,
}

function TelemetryService.increment(counterName: string, delta: number?)
	if ALLOWED[counterName] ~= true then
		return
	end
	local amount = if delta == nil then 1 else readFiniteCount(delta)
	if amount == 0 then
		return
	end
	counts[counterName] = saturatingAdd(counts[counterName] or 0, amount)
end

--[[
	Returns a fresh detached copy of server counters. When ServerNet telemetry is
	supplied, network gauges are merged via high-water mark (never summed), so
	repeated reads are idempotent and never double-count rejections.
]]
function TelemetryService.getSnapshot(netMetrics: NetMetrics?): CounterSnapshot
	local out: CounterSnapshot = {}
	for _, key in COUNTER_ORDER do
		local base = counts[key] or 0
		local netField = NET_FIELD_MAP[key]
		if netField ~= nil and netMetrics ~= nil then
			local observed = readFiniteCount((netMetrics :: any)[netField])
			if observed > base then
				base = observed
			end
		end
		out[key] = base
	end
	return out
end

function TelemetryService.formatSummary(netMetrics: NetMetrics?): string
	local snap = TelemetryService.getSnapshot(netMetrics)
	local parts: { string } = {}
	for _, key in COUNTER_ORDER do
		table.insert(parts, string.format("%s=%d", key, snap[key] or 0))
	end
	return "[Telemetry] " .. table.concat(parts, " ")
end

return table.freeze(TelemetryService)
