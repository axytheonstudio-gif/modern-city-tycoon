--!strict
--[[
	ControllerRegistry.luau — Deterministic, typed client controller lifecycle container.
	Controllers sort by `Priority` descending, then `Name` ascending.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Core.Types)

export type ClientController = Types.ClientController

export type Registry = {
	register: <T>(self: Registry, controller: T & ClientController) -> T,
	get: (self: Registry, name: string) -> ClientController,
	boot: (self: Registry) -> (),
	isBooted: (self: Registry) -> boolean,
	getBootOrder: (self: Registry) -> { string },
}

local ControllerRegistry = {}

function ControllerRegistry.create(): Registry
	local byName: { [string]: ClientController } = {}
	local ordered: { ClientController } = {}
	local booted = false

	local registry = {} :: Registry

	function registry.register<T>(_self: Registry, controller: T & ClientController): T
		assert(
			not booted,
			string.format("[ControllerRegistry] Cannot register '%s' after boot", controller.Name)
		)
		assert(
			type(controller.Name) == "string" and #controller.Name > 0,
			"[ControllerRegistry] Missing Name"
		)
		assert(
			byName[controller.Name] == nil,
			string.format("[ControllerRegistry] Duplicate controller '%s'", controller.Name)
		)
		byName[controller.Name] = controller
		table.insert(ordered, controller)
		return controller
	end

	function registry.get(_self: Registry, name: string): ClientController
		local found = byName[name]
		assert(found ~= nil, string.format("[ControllerRegistry] Unknown controller '%s'", name))
		return found
	end

	function registry.boot(_self: Registry)
		assert(not booted, "[ControllerRegistry] Already booted")

		table.sort(ordered, function(a: ClientController, b: ClientController): boolean
			local pa = a.Priority or 0
			local pb = b.Priority or 0
			if pa ~= pb then
				return pa > pb
			end
			return a.Name < b.Name
		end)

		for _, ctrl in ordered do
			local initFn = ctrl.Init
			if initFn ~= nil then
				local ok, err = pcall(function(): any
					initFn(ctrl)
					return nil
				end)
				if not ok then
					error(
						string.format(
							"[ControllerRegistry] %s:Init() failed: %s",
							ctrl.Name,
							tostring(err)
						),
						2
					)
				end
			end
		end

		booted = true

		for _, ctrl in ordered do
			local startFn = ctrl.Start
			if startFn ~= nil then
				local target = ctrl
				task.spawn(function()
					local ok, err = pcall(function(): any
						startFn(target)
						return nil
					end)
					if not ok then
						warn(
							string.format(
								"[ControllerRegistry] %s:Start() failed: %s",
								target.Name,
								tostring(err)
							)
						)
					end
				end)
			end
		end
	end

	function registry.isBooted(_self: Registry): boolean
		return booted
	end

	function registry.getBootOrder(_self: Registry): { string }
		local names = {}
		for _, ctrl in ordered do
			table.insert(names, ctrl.Name)
		end
		return names
	end

	return registry
end

return table.freeze(ControllerRegistry)
