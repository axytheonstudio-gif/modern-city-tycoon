--!strict
--[[
	init.client.luau — Cross-platform client bootstrap for Modern City Tycoon (Phase 0).
	Boots registered client controllers and completes the validated server handshake.
]]

local ClientNet = require(script.Net.ClientNet)
local ControllerRegistry = require(script.Core.ControllerRegistry)
local _Theme = require(script.UI.Theme)

local PROTOCOL_VERSION = "0.1.0-phase0"

local registry = ControllerRegistry.create()
registry:boot()

ClientNet.onClientEvent("ProfileSnapshot", function(_snapshot: any)
	-- Phase 1+ client state controllers subscribe to validated snapshots here.
end)

ClientNet.fireServer("ClientReady")
local statusResult = ClientNet.invokeServer("GetServerStatus", PROTOCOL_VERSION)
if not statusResult.ok then
	warn(string.format("[ClientBootstrap] Server status handshake failed: %s", statusResult.err))
end
