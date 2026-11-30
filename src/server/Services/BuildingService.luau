--!strict
-- Server lifecycle adapter for building transactions. Registered after PlotService
-- so a loaded profile and assigned plot are available during restoration.
local BuildingRenderer = require(script.Parent.Parent.World.BuildingRenderer)
local BuildingTransactions = require(script.Parent.BuildingTransactions)
local DataService = require(script.Parent.DataService)
local PlotService = require(script.Parent.PlotService)

local BuildingService = {
	Name = "BuildingService",
	Priority = 70,
}

local liveManager: any = nil

function BuildingService:Init()
	assert(liveManager == nil, "[BuildingService] Already initialized")
	local plots = PlotService.getLiveManager()
	local world = plots.world
	assert(world ~= nil, "[BuildingService] Plot world is not ready")
	local manager = BuildingTransactions.create({
		dataService = DataService,
		plotManager = plots,
		renderer = BuildingRenderer.create(world.plotRefs),
		-- This prototype explicitly disables costs. No priced blueprint is accepted;
		-- enabling an economy requires an approved transaction implementation.
		economyEnabled = false,
	})
	liveManager = manager
	DataService.ProfileReleasing:Connect(function(player: Player)
		manager:stop(player)
	end)
end

function BuildingService:Start()
	-- Player lifecycle is dispatched by ServiceRegistry.
end

function BuildingService:OnPlayerAdded(player: Player)
	local result = liveManager:start(player)
	if not result.ok and result.err ~= "no_owned_plot" then
		warn(
			string.format(
				"[BuildingService] Could not restore UserId %d: %s",
				player.UserId,
				tostring(result.err)
			)
		)
	end
end

function BuildingService:OnPlayerRemoving(player: Player)
	if liveManager ~= nil then
		liveManager:stop(player)
	end
end

function BuildingService.getLiveManager(): any
	assert(liveManager ~= nil, "[BuildingService] Not initialized")
	return liveManager
end

return BuildingService
