--!strict
--[[
	init.server.luau — Authoritative server bootstrap for Modern City Tycoon.
	Current protocol: 0.4.0-phase2.1 (Phase 0/1 foundation + Phase 2/2.1 building
	transactions + Phase 3A integration hardening: post-commit profile replication,
	degraded plot arrival queue, quarantine handoff guard, server-only telemetry).
	Initializes networking contracts, collision-group safety defaults, DataService,
	PlotService (Downtown Hub + 8-player plot system), and BuildingService.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BuildingService = require(script.Services.BuildingService)
local DataService = require(script.Services.DataService)
local EconomyBalance = require(ReplicatedStorage:WaitForChild("Shared").Economy.EconomyBalance)
local IncomeScheduler = require(script.Services.IncomeScheduler)
local PlotService = require(script.Services.PlotService)
local ServerNet = require(script.Net.ServerNet)
local ServiceRegistry = require(script.Core.ServiceRegistry)
local TelemetryService = require(script.Services.TelemetryService)
local VehiclePhysicsGuard = require(script.Security.VehiclePhysicsGuard)

local PROTOCOL_VERSION = "0.4.0-phase2.1"

-- 1. Provision validated RemoteEvents & RemoteFunctions before services start.
ServerNet.init()
VehiclePhysicsGuard.initCollisionGroups()

-- 2. Configure PlotService outbound network hooks prior to boot.
PlotService.configureHooks(function(_plotsSnapshot)
	local livePlots = PlotService.getLiveManager()
	for _, recipient in Players:GetPlayers() do
		ServerNet.fireClient(
			"PlotDirectoryUpdated",
			recipient,
			livePlots:getDirectoryForPlayer(recipient)
		)
	end
end, function(player: Player, category: string, message: string)
	ServerNet.fireClient("ServerNotification", player, {
		category = category,
		message = message,
		timestamp = os.time(),
	})
end)

-- 3. Register services (`DataService` Priority 100 -> `PlotService` Priority 80).
local registry = ServiceRegistry.create()
registry:register(DataService)
registry:register(PlotService)
registry:register(BuildingService)
registry:register(IncomeScheduler)

-- Q2 starter grant stays unconfigured while production activation is false.
if EconomyBalance.isActivated() then
	assert(DataService.configureStarterGrant({
		startingCash = EconomyBalance.STARTING_CASH,
		maxCash = EconomyBalance.MAX_CASH,
	}))
end

-- 4. Bind validated endpoints.
ServerNet.onEvent("ClientReady", function(player: Player)
	local snapshot = DataService.getSnapshot(player)
	if snapshot ~= nil then
		ServerNet.fireClient("ProfileSnapshot", player, snapshot)
	end
	local plotDirectory = PlotService.getLiveManager():getDirectoryForPlayer(player)
	ServerNet.fireClient("PlotDirectoryUpdated", player, plotDirectory)
end)

ServerNet.onFunction("GetServerStatus", function(_player: Player, clientProtocol: string)
	return {
		serverProtocol = PROTOCOL_VERSION,
		clientMatches = (clientProtocol == PROTOCOL_VERSION),
		serverTime = os.time(),
	}
end)

ServerNet.onFunction("GetPlotDirectory", function(player: Player)
	return PlotService.getLiveManager():getDirectoryForPlayer(player)
end)

ServerNet.onFunction("SetPlotAccessMode", function(player: Player, mode: any)
	return PlotService.getLiveManager():setAccessMode(player, mode)
end)

ServerNet.onFunction("RequestVisitPlot", function(player: Player, destinationId: string)
	return PlotService.getLiveManager():requestVisit(player, destinationId)
end)

ServerNet.onFunction("GetBuildingState", function(player: Player)
	return BuildingService.getLiveManager():getState(player)
end)

ServerNet.onFunction(
	"PlaceBuilding",
	function(player: Player, id: string, x: number, z: number, r: number)
		return BuildingService.getLiveManager():place(player, id, x, z, r)
	end
)

ServerNet.onFunction("RemoveBuilding", function(player: Player, uid: number)
	return BuildingService.getLiveManager():remove(player, uid)
end)

ServerNet.onFunction(
	"MoveBuilding",
	function(player: Player, uid: number, x: number, z: number, r: number)
		return BuildingService.getLiveManager():move(player, uid, x, z, r)
	end
)

ServerNet.onFunction("UndoBuildingAction", function(player: Player, sequence: number)
	return BuildingService.getLiveManager():undo(player, sequence)
end)

ServerNet.onFunction("RedoBuildingAction", function(player: Player, sequence: number)
	return BuildingService.getLiveManager():redo(player, sequence)
end)

DataService.ProfileLoaded:Connect(function(player: Player, snapshot: any)
	ServerNet.fireClient("ProfileSnapshot", player, snapshot)
end)

DataService.ProfileUpdated:Connect(function(player: Player, snapshot: any)
	if player.Parent == Players then
		ServerNet.fireClient("ProfileSnapshot", player, snapshot)
	end
end)

-- 5. Boot services deterministically (:Init -> :Start).
registry:boot()

-- 6. Connect player lifecycle (catching any players already present in Studio).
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
	local snap = TelemetryService.getSnapshot(ServerNet.getTelemetry())
	local totalAnomalies = snap.plotDegradedArrivals
		+ snap.profileMutationFailures
		+ snap.profileSchemaRejections
		+ snap.buildingQuarantines
		+ snap.buildingRestoreFailures
		+ snap.netHandlerErrors
	if totalAnomalies > 0 then
		warn(TelemetryService.formatSummary(ServerNet.getTelemetry()))
	end
end)

for _, existingPlayer in Players:GetPlayers() do
	handlePlayerAdded(existingPlayer)
end
