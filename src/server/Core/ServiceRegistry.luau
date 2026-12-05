--!strict
--[[
	ServiceRegistry.luau — Deterministic, typed server service lifecycle container.

	LIFECYCLE GUARANTEES:
	1. Services sort by `Priority` descending, then `Name` ascending (100% deterministic).
	2. `Init` runs sequentially in priority order before any `Start` runs.
	3. `Start` runs in priority order once all services are initialized.
	4. `OnPlayerAdded` dispatches in priority order (e.g. DataService loads profile first).
	5. `OnPlayerRemoving` dispatches in REVERSE priority order so dependent gameplay
	   services flush state before DataService closes the ProfileStore session.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Core.Types)

export type ServerService = Types.ServerService

export type Registry = {
	register: <T>(self: Registry, service: T & ServerService) -> T,
	get: (self: Registry, name: string) -> ServerService,
	boot: (self: Registry) -> (),
	dispatchPlayerAdded: (self: Registry, player: Player) -> (),
	dispatchPlayerRemoving: (self: Registry, player: Player) -> (),
	isBooted: (self: Registry) -> boolean,
	getBootOrder: (self: Registry) -> { string },
}

export type RegistryOptions = {
	spawnFn: ((() -> ()) -> ())?,
	warnFn: ((string) -> ())?,
}

local ServiceRegistry = {}

function ServiceRegistry.create(options: RegistryOptions?): Registry
	local opts: RegistryOptions = options or {}
	local spawnTask: (() -> ()) -> () = opts.spawnFn or function(fn: () -> ())
		task.spawn(fn)
	end
	local warnFn: (string) -> () = opts.warnFn or function(message: string)
		warn(message)
	end

	local byName: { [string]: ServerService } = {}
	local ordered: { ServerService } = {}
	local booted = false

	local function sortServices()
		table.sort(ordered, function(a: ServerService, b: ServerService): boolean
			local pa = a.Priority or 0
			local pb = b.Priority or 0
			if pa ~= pb then
				return pa > pb
			end
			return a.Name < b.Name
		end)
	end

	local registry = {} :: Registry

	function registry.register<T>(_self: Registry, service: T & ServerService): T
		assert(
			not booted,
			string.format("[ServiceRegistry] Cannot register '%s' after boot", service.Name)
		)
		assert(
			type(service.Name) == "string" and #service.Name > 0,
			"[ServiceRegistry] Service requires Name"
		)
		assert(
			byName[service.Name] == nil,
			string.format("[ServiceRegistry] Duplicate service '%s'", service.Name)
		)
		byName[service.Name] = service
		table.insert(ordered, service)
		return service
	end

	function registry.get(_self: Registry, name: string): ServerService
		local found = byName[name]
		assert(found ~= nil, string.format("[ServiceRegistry] Unknown service '%s'", name))
		return found
	end

	function registry.boot(_self: Registry)
		assert(not booted, "[ServiceRegistry] Already booted")
		sortServices()

		for _, svc in ordered do
			local initFn = svc.Init
			if initFn ~= nil then
				local ok, err = pcall(function(): any
					initFn(svc)
					return nil
				end)
				if not ok then
					error(
						string.format(
							"[ServiceRegistry] %s:Init() failed: %s",
							svc.Name,
							tostring(err)
						),
						2
					)
				end
			end
		end

		booted = true

		for _, svc in ordered do
			local startFn = svc.Start
			if startFn ~= nil then
				local targetSvc = svc
				spawnTask(function()
					local ok, err = pcall(function(): any
						startFn(targetSvc)
						return nil
					end)
					if not ok then
						warnFn(
							string.format(
								"[ServiceRegistry] %s:Start() failed: %s",
								targetSvc.Name,
								tostring(err)
							)
						)
					end
				end)
			end
		end
	end

	function registry.dispatchPlayerAdded(_self: Registry, player: Player)
		assert(booted, "[ServiceRegistry] Cannot dispatch player events before boot")
		for _, svc in ordered do
			local hook = svc.OnPlayerAdded
			if hook ~= nil then
				local ok, err = pcall(function(): any
					hook(svc, player)
					return nil
				end)
				if not ok then
					warnFn(
						string.format(
							"[ServiceRegistry] %s:OnPlayerAdded(%s) failed: %s",
							svc.Name,
							player.Name,
							tostring(err)
						)
					)
				end
			end
		end
	end

	function registry.dispatchPlayerRemoving(_self: Registry, player: Player)
		assert(booted, "[ServiceRegistry] Cannot dispatch player events before boot")
		for index = #ordered, 1, -1 do
			local svc = ordered[index]
			local hook = svc.OnPlayerRemoving
			if hook ~= nil then
				local ok, err = pcall(function(): any
					hook(svc, player)
					return nil
				end)
				if not ok then
					warnFn(
						string.format(
							"[ServiceRegistry] %s:OnPlayerRemoving(%s) failed: %s",
							svc.Name,
							player.Name,
							tostring(err)
						)
					)
				end
			end
		end
	end

	function registry.isBooted(_self: Registry): boolean
		return booted
	end

	function registry.getBootOrder(_self: Registry): { string }
		local names = {}
		for _, svc in ordered do
			table.insert(names, svc.Name)
		end
		return names
	end

	return registry
end

return table.freeze(ServiceRegistry)
