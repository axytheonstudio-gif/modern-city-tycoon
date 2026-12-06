--!strict
-- Server lifecycle adapter for building transactions. Registered after PlotService
-- so a loaded profile and assigned plot are available during restoration.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BuildingRenderer = require(script.Parent.Parent.World.BuildingRenderer)
local BuildingTransactions = require(script.Parent.BuildingTransactions)
local DataService = require(script.Parent.DataService)
local EconomyBalance = require(ReplicatedStorage:WaitForChild("Shared").Economy.EconomyBalance)
local PlotService = require(script.Parent.PlotService)
local TelemetryService = require(script.Parent.TelemetryService)

local BuildingService = {
	Name = "BuildingService",
	Priority = 70,
}

local liveManager: any = nil

local function restorePlayer(player: Player)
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

function BuildingService:Init()
	assert(liveManager == nil, "[BuildingService] Already initialized")
	local plots = PlotService.getLiveManager()
	local world = plots.world
	assert(world ~= nil, "[BuildingService] Plot world is not ready")
	local manager = BuildingTransactions.create({
		dataService = DataService,
		plotManager = plots,
		renderer = BuildingRenderer.create(world.plotRefs),
		-- D3-D10 are owner-approved, but activation remains gated until real Studio
		-- + live DataStore acceptance and explicit owner sign-off (Friday #5).
		economyEnabled = EconomyBalance.isActivated(),
		economy = if EconomyBalance.isActivated() then EconomyBalance.createPolicy() else nil,
		incomeOverrides = EconomyBalance.INCOME_PER_MINUTE,
		categoryMultipliers = EconomyBalance.CATEGORY_MULTIPLIERS,
		maxCityIncome = EconomyBalance.MAX_CITY_INCOME,
		requestSave = DataService.requestSave,
		onDiagnostic = TelemetryService.increment,
		onPlotQuarantined = PlotService.quarantinePlot,
	})
	liveManager = manager

	-- Quarantined plots must never be handed to arriving or queued players, and
	-- outgoing models must be cleaned while plot ownership still verifies.
	plots.canAssignPlot = function(plotId: string): boolean
		return not manager:isPlotQuarantined(plotId)
	end
	plots.beforePlotRelease = function(userId: number)
		for _, plr in Players:GetPlayers() do
			if plr.UserId == userId then
				manager:stop(plr)
				return
			end
		end
	end

	-- Players who queued at arrival receive their plot after OnPlayerAdded already
	-- ran; restore their saved city on handoff instead of leaving an empty plot.
	plots.PlotAssigned:Connect(function(player: Player, _plotId: string, deferred: boolean)
		if deferred and player.Parent == Players and DataService.isLoaded(player) then
			restorePlayer(player)
		end
	end)

	DataService.ProfileReleasing:Connect(function(player: Player)
		manager:stop(player)
	end)
end

function BuildingService:Start()
	-- Player lifecycle is dispatched by ServiceRegistry.
end

function BuildingService:OnPlayerAdded(player: Player)
	restorePlayer(player)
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
