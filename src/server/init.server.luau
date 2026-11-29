--!strict
--[[
	init.server.luau — Authoritative server bootstrap for Modern City Tycoon (Phase 0).
	Initializes networking contracts, collision-group safety defaults, and core services.
]]

local Players = game:GetService("Players")

local DataService = require(script.Services.DataService)
local ServerNet = require(script.Net.ServerNet)
local ServiceRegistry = require(script.Core.ServiceRegistry)
local VehiclePhysicsGuard = require(script.Security.VehiclePhysicsGuard)

local PROTOCOL_VERSION = "0.1.0-phase0"

-- 1. Provision validated RemoteEvents & RemoteFunctions before services start.
ServerNet.init()
VehiclePhysicsGuard.initCollisionGroups()

-- 2. Register core Phase 0 services with explicit types.
local registry = ServiceRegistry.create()
registry:register(DataService)

-- 3. Bind Phase 0 handshake & status endpoints.
ServerNet.onEvent("ClientReady", function(player: Player)
	local snapshot = DataService.getSnapshot(player)
	if snapshot ~= nil then
		ServerNet.fireClient("ProfileSnapshot", player, snapshot)
	end
end)

ServerNet.onFunction("GetServerStatus", function(_player: Player, clientProtocol: string)
	return {
		serverProtocol = PROTOCOL_VERSION,
		clientMatches = (clientProtocol == PROTOCOL_VERSION),
		serverTime = os.time(),
	}
end)

DataService.ProfileLoaded:Connect(function(player: Player, snapshot: any)
	ServerNet.fireClient("ProfileSnapshot", player, snapshot)
end)

-- 4. Boot services deterministically (:Init -> :Start).
registry:boot()

-- 5. Connect player lifecycle (catching any players already present in Studio).
local function handlePlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character: Model)
		VehiclePhysicsGuard.assignCharacterCollisionGroup(character)
	end)
	if player.Character ~= nil then
		VehiclePhysicsGuard.assignCharacterCollisionGroup(player.Character)
	end
	task.spawn(function()
		registry:dispatchPlayerAdded(player)
	end)
end

Players.PlayerAdded:Connect(handlePlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	registry:dispatchPlayerRemoving(player)
end)

for _, existingPlayer in Players:GetPlayers() do
	handlePlayerAdded(existingPlayer)
end
