--!strict
--[[
	Contract.luau — Declarative network contract registry for Modern City Tycoon.

	SECURITY INVARIANTS:
	1. Every ClientToServer RemoteEvent and every RemoteFunction MUST declare
	   an explicit `argValidators` list and a finite `rateLimit` policy.
	2. Clients never transmit currency balances, item prices, or ownership flags;
	   only validated intent identifiers and coordinates cross the wire.
	3. RemoteFunctions are strictly ClientToServer (ServerToClient RemoteFunction
	   invocations are forbidden because a malicious client can yield indefinitely
	   or throw errors into server threads).
]]

local RateLimiter = require(script.Parent.RateLimiter)
local Types = require(script.Parent.Parent.Core.Types)
local Validators = require(script.Parent.Validators)

export type EndpointKind = "Event" | "Function"
export type Direction = "ClientToServer" | "ServerToClient"

export type EndpointSpec = {
	kind: EndpointKind,
	direction: Direction,
	argValidators: { Types.ValidatorFn }?,
	rateLimit: RateLimiter.RatePolicy?,
	allowConcurrentInvoke: boolean?,
}

export type EndpointMap = { [string]: EndpointSpec }

local Contract = {}

Contract.REMOTES_FOLDER_NAME = "MCT_Remotes"

local function validateSpec(name: string, spec: EndpointSpec)
	assert(#name >= 1 and #name <= 64, string.format("Invalid endpoint name '%s'", name))
	assert(
		spec.kind == "Event" or spec.kind == "Function",
		string.format("Endpoint '%s': unknown kind '%s'", name, tostring(spec.kind))
	)
	assert(
		spec.direction == "ClientToServer" or spec.direction == "ServerToClient",
		string.format("Endpoint '%s': unknown direction '%s'", name, tostring(spec.direction))
	)

	if spec.kind == "Function" then
		assert(
			spec.direction == "ClientToServer",
			string.format("Endpoint '%s': ServerToClient RemoteFunction is forbidden", name)
		)
	end

	if spec.direction == "ClientToServer" then
		assert(
			type(spec.argValidators) == "table",
			string.format("Endpoint '%s': ClientToServer endpoint must declare argValidators", name)
		)
		local policy = spec.rateLimit
		assert(
			type(policy) == "table"
				and Validators.isFiniteNumber(policy.capacity)
				and policy.capacity >= 1
				and Validators.isFiniteNumber(policy.refillPerSecond)
				and policy.refillPerSecond > 0,
			string.format(
				"Endpoint '%s': ClientToServer endpoint must declare a valid rateLimit",
				name
			)
		)
	end
end

function Contract.validateDefinitions(definitions: EndpointMap): EndpointMap
	for name, spec in definitions do
		validateSpec(name, spec)
	end
	return definitions
end

-- Phase 0 + Phase 1 foundational & plot-system endpoints.
local ENDPOINTS: EndpointMap = Contract.validateDefinitions({
	ClientReady = table.freeze({
		kind = "Event" :: "Event",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({}),
		rateLimit = table.freeze({
			capacity = 2,
			refillPerSecond = 0.5,
		}),
	}),

	GetServerStatus = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.boundedString(1, 32), -- client protocol/version tag
		}),
		rateLimit = table.freeze({
			capacity = 3,
			refillPerSecond = 1,
		}),
		allowConcurrentInvoke = false,
	}),

	GetPlotDirectory = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({}),
		rateLimit = table.freeze({
			capacity = 4,
			refillPerSecond = 1,
		}),
		allowConcurrentInvoke = false,
	}),

	SetPlotAccessMode = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.plotAccessMode(),
		}),
		rateLimit = table.freeze({
			capacity = 4,
			refillPerSecond = 1,
		}),
		allowConcurrentInvoke = false,
	}),

	RequestVisitPlot = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.identifier(16), -- "plot_1".."plot_8" or "hub"
		}),
		rateLimit = table.freeze({
			capacity = 3,
			refillPerSecond = 0.75,
		}),
		allowConcurrentInvoke = false,
	}),

	GetBuildingState = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({}),
		rateLimit = table.freeze({ capacity = 4, refillPerSecond = 1 }),
		allowConcurrentInvoke = false,
	}),

	PlaceBuilding = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.identifier(64),
			Validators.safeInteger(0, 23),
			Validators.safeInteger(0, 23),
			Validators.quarterTurn(),
		}),
		rateLimit = table.freeze({ capacity = 3, refillPerSecond = 1 }),
		allowConcurrentInvoke = false,
	}),

	RemoveBuilding = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({ Validators.safeInteger(1, nil) }),
		rateLimit = table.freeze({ capacity = 3, refillPerSecond = 1 }),
		allowConcurrentInvoke = false,
	}),

	-- Phase 2.1: relocation and bounded undo/redo. Clients send only a UID they were
	-- already shown, integer cells and a quarter turn; the server re-derives everything
	-- else. Undo/redo carry the history sequence the client last observed.
	MoveBuilding = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.safeInteger(1, nil),
			Validators.safeInteger(0, 23),
			Validators.safeInteger(0, 23),
			Validators.quarterTurn(),
		}),
		rateLimit = table.freeze({ capacity = 3, refillPerSecond = 1 }),
		allowConcurrentInvoke = false,
	}),

	UndoBuildingAction = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.safeInteger(0, 9007199254740990),
		}),
		rateLimit = table.freeze({ capacity = 3, refillPerSecond = 1 }),
		allowConcurrentInvoke = false,
	}),

	RedoBuildingAction = table.freeze({
		kind = "Function" :: "Function",
		direction = "ClientToServer" :: "ClientToServer",
		argValidators = table.freeze({
			Validators.safeInteger(0, 9007199254740990),
		}),
		rateLimit = table.freeze({ capacity = 3, refillPerSecond = 1 }),
		allowConcurrentInvoke = false,
	}),

	ProfileSnapshot = table.freeze({
		kind = "Event" :: "Event",
		direction = "ServerToClient" :: "ServerToClient",
	}),

	PlotDirectoryUpdated = table.freeze({
		kind = "Event" :: "Event",
		direction = "ServerToClient" :: "ServerToClient",
	}),

	ServerNotification = table.freeze({
		kind = "Event" :: "Event",
		direction = "ServerToClient" :: "ServerToClient",
	}),
})

Contract.Endpoints = table.freeze(ENDPOINTS)

return table.freeze(Contract)
