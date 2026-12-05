--!strict
--[[
	init.client.luau — Cross-platform client bootstrap for Modern City Tycoon (Phase 1).
	Boots registered client controllers (including PlotController + Vide PlotHud)
	and completes the validated server handshake.
]]

local BuildingController = require(script.Controllers.BuildingController)
local ClientNet = require(script.Net.ClientNet)
local ControllerRegistry = require(script.Core.ControllerRegistry)
local PlotController = require(script.Controllers.PlotController)

local PROTOCOL_VERSION = "0.4.0-phase2.1"

local registry = ControllerRegistry.create()
registry:register(PlotController)
registry:register(BuildingController)
registry:boot()

ClientNet.onClientEvent("ProfileSnapshot", function(_snapshot: any)
	-- Client profile snapshot listener hook for HUD state synchronization.
end)

ClientNet.fireServer("ClientReady")
local statusResult = ClientNet.invokeServer("GetServerStatus", PROTOCOL_VERSION)
if not statusResult.ok then
	warn(string.format("[ClientBootstrap] Server status handshake failed: %s", statusResult.err))
end
