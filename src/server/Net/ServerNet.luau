--!strict
--[[
	ServerNet.luau — Authoritative server RemoteEvent & RemoteFunction gateway.

	All ClientToServer RemoteEvents and RemoteFunctions pass through:
	  1. Declared endpoint lookup (undeclared endpoints cannot be bound).
	  2. Positional & count argument validation via osyrisrblx/t (`Validators`).
	  3. Per-player, per-endpoint token-bucket rate limiting (`RateLimiter`).
	  4. Per-player in-flight re-entrancy protection for RemoteFunctions.
	  5. Error-isolated `pcall` execution with structured telemetry counters.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Contract = require(Shared.Net.Contract)
local RateLimiter = require(Shared.Net.RateLimiter)
local Types = require(Shared.Core.Types)
local Validators = require(Shared.Net.Validators)

export type Telemetry = {
	accepted: number,
	rejectedValidation: number,
	rejectedRateLimit: number,
	rejectedReentrancy: number,
	rejectedMissingHandler: number,
	handlerErrors: number,
}

export type EventHandler = (player: Player, ...any) -> ()
export type FunctionHandler = (player: Player, ...any) -> any

export type Dispatcher = {
	onEvent: (self: Dispatcher, name: string, handler: EventHandler) -> (),
	onFunction: (self: Dispatcher, name: string, handler: FunctionHandler) -> (),
	dispatchEvent: (self: Dispatcher, name: string, player: Player, ...any) -> boolean,
	dispatchFunction: (
		self: Dispatcher,
		name: string,
		player: Player,
		...any
	) -> Types.Result<any, string>,
	forgetPlayer: (self: Dispatcher, userId: number) -> (),
	getTelemetry: (self: Dispatcher) -> Telemetry,
}

export type DispatcherConfig = {
	endpoints: Contract.EndpointMap?,
	clock: (() -> number)?,
	onSecurityWarning: ((message: string) -> ())?,
}

local ServerNet = {}

function ServerNet.createDispatcher(config: DispatcherConfig?): Dispatcher
	local cfg: DispatcherConfig = config or {}
	local endpoints: Contract.EndpointMap = cfg.endpoints or Contract.Endpoints
	local limiter = RateLimiter.new(cfg.clock)
	local warnFn: (string) -> () = cfg.onSecurityWarning
		or function(message: string)
			warn(message)
		end

	local eventHandlers: { [string]: EventHandler } = {}
	local functionHandlers: { [string]: FunctionHandler } = {}
	local inFlight: { [number]: { [string]: boolean } } = {}

	local telemetry: Telemetry = {
		accepted = 0,
		rejectedValidation = 0,
		rejectedRateLimit = 0,
		rejectedReentrancy = 0,
		rejectedMissingHandler = 0,
		handlerErrors = 0,
	}

	local dispatcher = {}

	function dispatcher.onEvent(_self: Dispatcher, name: string, handler: EventHandler)
		local spec = endpoints[name]
		assert(spec ~= nil, string.format("[ServerNet] Undeclared endpoint '%s'", name))
		assert(
			spec.kind == "Event" and spec.direction == "ClientToServer",
			string.format("[ServerNet] '%s' is not a ClientToServer RemoteEvent", name)
		)
		assert(
			eventHandlers[name] == nil,
			string.format("[ServerNet] Duplicate handler for '%s'", name)
		)
		eventHandlers[name] = handler
	end

	function dispatcher.onFunction(_self: Dispatcher, name: string, handler: FunctionHandler)
		local spec = endpoints[name]
		assert(spec ~= nil, string.format("[ServerNet] Undeclared endpoint '%s'", name))
		assert(
			spec.kind == "Function" and spec.direction == "ClientToServer",
			string.format("[ServerNet] '%s' is not a ClientToServer RemoteFunction", name)
		)
		assert(
			functionHandlers[name] == nil,
			string.format("[ServerNet] Duplicate handler for '%s'", name)
		)
		functionHandlers[name] = handler
	end

	function dispatcher.dispatchEvent(
		_self: Dispatcher,
		name: string,
		player: Player,
		...: any
	): boolean
		local spec = endpoints[name]
		local handler = eventHandlers[name]
		if spec == nil or handler == nil then
			telemetry.rejectedMissingHandler += 1
			return false
		end

		local validators = spec.argValidators :: { Types.ValidatorFn }
		local rateLimit = spec.rateLimit :: RateLimiter.RatePolicy
		local argCount = select("#", ...)

		local valid, reason = Validators.validateArgs(validators, argCount, ...)
		if not valid then
			telemetry.rejectedValidation += 1
			warnFn(
				string.format(
					"[ServerNet] Dropped invalid event '%s' from UserId %d: %s",
					name,
					player.UserId,
					tostring(reason)
				)
			)
			return false
		end

		if not limiter:consume(player.UserId, name, rateLimit) then
			telemetry.rejectedRateLimit += 1
			return false
		end

		telemetry.accepted += 1
		local packedArgs = table.pack(...)
		local ok, err = pcall(function()
			handler(player, table.unpack(packedArgs, 1, packedArgs.n))
		end)
		if not ok then
			telemetry.handlerErrors += 1
			warnFn(
				string.format("[ServerNet] Handler error in event '%s': %s", name, tostring(err))
			)
			return false
		end

		return true
	end

	function dispatcher.dispatchFunction(
		_self: Dispatcher,
		name: string,
		player: Player,
		...: any
	): Types.Result<any, string>
		local spec = endpoints[name]
		local handler = functionHandlers[name]
		if spec == nil or handler == nil then
			telemetry.rejectedMissingHandler += 1
			return { ok = false, err = "unavailable" }
		end

		local userId = player.UserId
		local playerInFlight = inFlight[userId]
		if playerInFlight == nil then
			playerInFlight = {}
			inFlight[userId] = playerInFlight
		end

		if not spec.allowConcurrentInvoke and playerInFlight[name] == true then
			telemetry.rejectedReentrancy += 1
			return { ok = false, err = "busy" }
		end

		local validators = spec.argValidators :: { Types.ValidatorFn }
		local rateLimit = spec.rateLimit :: RateLimiter.RatePolicy
		local argCount = select("#", ...)

		local valid, reason = Validators.validateArgs(validators, argCount, ...)
		if not valid then
			telemetry.rejectedValidation += 1
			warnFn(
				string.format(
					"[ServerNet] Rejected invalid invoke '%s' from UserId %d: %s",
					name,
					userId,
					tostring(reason)
				)
			)
			return { ok = false, err = "invalid_request" }
		end

		if not limiter:consume(userId, name, rateLimit) then
			telemetry.rejectedRateLimit += 1
			return { ok = false, err = "rate_limited" }
		end

		playerInFlight[name] = true
		telemetry.accepted += 1

		local packedArgs = table.pack(...)
		local ok, result = pcall(function()
			return handler(player, table.unpack(packedArgs, 1, packedArgs.n))
		end)
		playerInFlight[name] = nil

		if not ok then
			telemetry.handlerErrors += 1
			warnFn(
				string.format(
					"[ServerNet] Handler error in function '%s': %s",
					name,
					tostring(result)
				)
			)
			return { ok = false, err = "internal_error" }
		end

		return { ok = true, value = result }
	end

	function dispatcher.forgetPlayer(_self: Dispatcher, userId: number)
		limiter:forgetPlayer(userId)
		inFlight[userId] = nil
	end

	function dispatcher.getTelemetry(_self: Dispatcher): Telemetry
		return table.clone(telemetry)
	end

	return dispatcher
end

-- Singleton live server bindings
local liveDispatcher = ServerNet.createDispatcher()
local remoteEvents: { [string]: RemoteEvent } = {}
local remoteFunctions: { [string]: RemoteFunction } = {}
local initialized = false

function ServerNet.init()
	assert(RunService:IsServer(), "[ServerNet] init() may only run on the server")
	if initialized then
		return
	end
	initialized = true

	local folder = ReplicatedStorage:FindFirstChild(Contract.REMOTES_FOLDER_NAME)
	if folder == nil then
		local created = Instance.new("Folder")
		created.Name = Contract.REMOTES_FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end

	for name, spec in Contract.Endpoints do
		if spec.kind == "Event" then
			local existing = folder:FindFirstChild(name)
			local remote: RemoteEvent
			if existing ~= nil and existing:IsA("RemoteEvent") then
				remote = existing
			else
				remote = Instance.new("RemoteEvent")
				remote.Name = name
				remote.Parent = folder
			end
			remoteEvents[name] = remote

			if spec.direction == "ClientToServer" then
				remote.OnServerEvent:Connect(function(player: Player, ...: any)
					liveDispatcher:dispatchEvent(name, player, ...)
				end)
			end
		else
			local existing = folder:FindFirstChild(name)
			local remoteFn: RemoteFunction
			if existing ~= nil and existing:IsA("RemoteFunction") then
				remoteFn = existing
			else
				remoteFn = Instance.new("RemoteFunction")
				remoteFn.Name = name
				remoteFn.Parent = folder
			end
			remoteFunctions[name] = remoteFn

			remoteFn.OnServerInvoke = function(player: Player, ...: any): Types.Result<any, string>
				return liveDispatcher:dispatchFunction(name, player, ...)
			end
		end
	end

	Players.PlayerRemoving:Connect(function(player: Player)
		liveDispatcher:forgetPlayer(player.UserId)
	end)
end

function ServerNet.onEvent(name: string, handler: EventHandler)
	liveDispatcher:onEvent(name, handler)
end

function ServerNet.onFunction(name: string, handler: FunctionHandler)
	liveDispatcher:onFunction(name, handler)
end

function ServerNet.fireClient(name: string, player: Player, ...: any)
	local spec = Contract.Endpoints[name]
	assert(
		spec ~= nil and spec.kind == "Event" and spec.direction == "ServerToClient",
		string.format("[ServerNet] '%s' is not a ServerToClient RemoteEvent", name)
	)
	local remote = remoteEvents[name]
	assert(remote ~= nil, "[ServerNet] ServerNet.init() must run before fireClient")
	remote:FireClient(player, ...)
end

function ServerNet.fireAllClients(name: string, ...: any)
	local spec = Contract.Endpoints[name]
	assert(
		spec ~= nil and spec.kind == "Event" and spec.direction == "ServerToClient",
		string.format("[ServerNet] '%s' is not a ServerToClient RemoteEvent", name)
	)
	local remote = remoteEvents[name]
	assert(remote ~= nil, "[ServerNet] ServerNet.init() must run before fireAllClients")
	remote:FireAllClients(...)
end

function ServerNet.getTelemetry(): Telemetry
	return liveDispatcher:getTelemetry()
end

return table.freeze(ServerNet)
