--!strict
-- Server-only session transaction coordinator used by BuildingService.
-- Renderer and DataService callbacks must not yield: the profile draft and world
-- changes are coordinated within one non-yielding DataService.mutate invocation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Buildings.BlueprintCatalog)
local PlacementPlan = require(Shared.Buildings.PlacementPlan)

export type PreparedModel = {
	attach: (self: PreparedModel) -> (),
	destroy: (self: PreparedModel) -> (),
}
export type Renderer = {
	prepare: (self: Renderer, plotId: string, record: any) -> PreparedModel,
}
export type Options = {
	dataService: any,
	plotManager: any,
	renderer: Renderer,
	-- Explicit temporary economy switch. True is not supported until an approved
	-- transaction interface exists; do not silently treat an unset price as zero.
	economyEnabled: boolean,
}

type Session = {
	plotId: string,
	models: { [number]: PreparedModel },
}

local BuildingTransactions = {}

function BuildingTransactions.create(options: Options): any
	local data = options.dataService
	local plots = options.plotManager
	local renderer = options.renderer
	local sessions: { [Player]: Session } = {}
	local busy: { [Player]: boolean } = {}
	local epochs: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
	local coordinator = {}

	local function owns(player: Player, plotId: string): boolean
		if not data.isLoaded(player) or plots:getAssignedPlotId(player.UserId) ~= plotId then
			return false
		end
		local state = plots:getPlotState(plotId)
		return state ~= nil and state.ownerUserId == player.UserId
	end

	local function destroyModel(model: PreparedModel)
		local ok, err = pcall(function()
			model:destroy()
		end)
		if not ok then
			warn("[BuildingTransactions] Failed to clean staged model: " .. tostring(err))
		end
	end

	function coordinator.stop(_self: any, player: Player)
		epochs[player] = (epochs[player] or 0) + 1
		local session = sessions[player]
		sessions[player] = nil
		if session ~= nil then
			for _, model in session.models do
				destroyModel(model)
			end
		end
	end

	-- Restore only after plot assignment and profile load. A single invalid saved
	-- record aborts restoration; none is dropped or repaired by this module.
	function coordinator.start(_self: any, player: Player): any
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		if sessions[player] ~= nil then
			return { ok = false, err = "already_started" }
		end
		local plotId = plots:getAssignedPlotId(player.UserId)
		if plotId == nil or not owns(player, plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		local snapshot = data.getSnapshot(player)
		if snapshot == nil then
			return { ok = false, err = "profile_not_loaded" }
		end
		local city = snapshot.cityLayout
		local layout = PlacementPlan.buildLayout(city.pieces)
		if layout == nil then
			return { ok = false, err = "invalid_saved_layout" }
		end
		for _, piece in city.pieces do
			if piece.uid >= city.nextUid then
				return { ok = false, err = "invalid_saved_layout" }
			end
		end
		busy[player] = true
		local epoch = epochs[player] or 0
		local models: { [number]: PreparedModel } = {}
		local ok = pcall(function()
			for _, piece in city.pieces do
				local model = renderer:prepare(plotId, piece)
				models[piece.uid] = model
			end
			if not owns(player, plotId) then
				error("ownership_changed")
			end
			for _, model in models do
				model:attach()
			end
			if (epochs[player] or 0) ~= epoch or not owns(player, plotId) then
				error("session_changed")
			end
		end)
		busy[player] = nil
		if not ok then
			for _, model in models do
				destroyModel(model)
			end
			return { ok = false, err = "restore_failed" }
		end
		sessions[player] = { plotId = plotId, models = models }
		return { ok = true }
	end

	-- Only the owner receives their own data, and callers receive DataService's copy.
	function coordinator.getState(_self: any, player: Player): any
		local session = sessions[player]
		if session == nil or not owns(player, session.plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		local snapshot = data.getSnapshot(player)
		if snapshot == nil then
			return { ok = false, err = "profile_not_loaded" }
		end
		return {
			ok = true,
			value = {
				plotId = session.plotId,
				cityLayout = snapshot.cityLayout,
				unlockedBlueprints = snapshot.progression.unlockedBlueprints,
			},
		}
	end

	function coordinator.place(_self: any, player: Player, id: any, x: any, z: any, r: any): any
		local session = sessions[player]
		if session == nil or not owns(player, session.plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		local snapshot = data.getSnapshot(player)
		if snapshot == nil then
			return { ok = false, err = "profile_not_loaded" }
		end
		local record, why = PlacementPlan.plan(snapshot, id, x, z, r)
		if record == nil then
			return { ok = false, err = why }
		end
		local definition = Catalog.get(record.id)
		-- Never ignore a configured price. There is no approved transaction API yet.
		if options.economyEnabled or definition == nil or definition.cost ~= nil then
			return { ok = false, err = "economy_unavailable" }
		end
		busy[player] = true
		local prepareOk, model = pcall(function()
			return renderer:prepare(session.plotId, record)
		end)
		if not prepareOk or model == nil then
			busy[player] = nil
			return { ok = false, err = "render_failed" }
		end
		local domainErr: string? = nil
		local callOk, result = pcall(function()
			return data.mutate(player, function(draft: any)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
				local fresh, freshErr = PlacementPlan.plan(draft, id, x, z, r)
				if fresh == nil or fresh.uid ~= record.uid then
					domainErr = freshErr or "layout_changed"
					error(domainErr)
				end
				table.insert(draft.cityLayout.pieces, fresh)
				draft.cityLayout.nextUid = fresh.uid + 1
				model:attach()
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
			end)
		end)
		busy[player] = nil
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			destroyModel(model)
			return { ok = false, err = domainErr or "mutation_failed" }
		end
		session.models[record.uid] = model
		return { ok = true, value = record }
	end

	function coordinator.remove(_self: any, player: Player, uid: any): any
		local session = sessions[player]
		if session == nil or not owns(player, session.plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		if
			type(uid) ~= "number"
			or uid ~= uid
			or uid < 1
			or uid > 9007199254740991
			or uid ~= math.floor(uid)
		then
			return { ok = false, err = "invalid_uid" }
		end
		local model = session.models[uid]
		if model == nil then
			return { ok = false, err = "not_found" }
		end
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		busy[player] = true
		local domainErr: string? = nil
		local callOk, result = pcall(function()
			return data.mutate(player, function(draft: any)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
				for index, piece in draft.cityLayout.pieces do
					if piece.uid == uid then
						table.remove(draft.cityLayout.pieces, index)
						return
					end
				end
				domainErr = "layout_changed"
				error(domainErr)
			end)
		end)
		busy[player] = nil
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			return { ok = false, err = domainErr or "mutation_failed" }
		end
		session.models[uid] = nil
		destroyModel(model)
		return { ok = true }
	end

	return coordinator
end

return table.freeze(BuildingTransactions)
