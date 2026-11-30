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
	clock: (() -> number)?, -- Monotonic clock, injectable for deterministic tests.
}

type Session = {
	plotId: string,
	models: { [number]: PreparedModel },
}

local BuildingTransactions = {}
local MAX_RESTORE_ATTEMPTS = 3 -- Initial attempt included; reset on session release.
local RESTORE_RETRY_DELAY = 2 -- seconds after a transient render failure.
local MAX_SAFE_INTEGER = 9007199254740991

function BuildingTransactions.create(options: Options): any
	local data = options.dataService
	local plots = options.plotManager
	local renderer = options.renderer
	local clock = options.clock or os.clock
	local sessions: { [Player]: Session } = {}
	-- If destruction ever fails, block reuse of that plot for the rest of this
	-- server lifetime rather than risk duplicating a still-attached model.
	local quarantinedPlots: { [string]: boolean } = {}
	local busy: { [Player]: boolean } = {}
	local failures: { [Player]: { attempts: number, nextRetry: number, permanent: string? } } = {}
	local epochs: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
	local coordinator = {}

	local function owns(player: Player, plotId: string): boolean
		if not data.isLoaded(player) or plots:getAssignedPlotId(player.UserId) ~= plotId then
			return false
		end
		local state = plots:getPlotState(plotId)
		return state ~= nil and state.ownerUserId == player.UserId
	end

	local function destroyModel(model: PreparedModel): boolean
		local ok, err = pcall(function()
			model:destroy()
		end)
		if not ok then
			warn("[BuildingTransactions] Failed to clean staged model: " .. tostring(err))
		end
		return ok
	end

	function coordinator.stop(_self: any, player: Player)
		epochs[player] = (epochs[player] or 0) + 1
		local session = sessions[player]
		sessions[player] = nil
		failures[player] = nil
		if session ~= nil then
			for _, model in session.models do
				if not destroyModel(model) then
					quarantinedPlots[session.plotId] = true
				end
			end
		end
	end

	-- The initial lifecycle attempt and owner-initiated recovery share the same lock,
	-- budget and validation. Never mutate saved data during restoration.
	function coordinator.start(_self: any, player: Player): any
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		if sessions[player] ~= nil then
			return { ok = false, err = "already_started" }
		end
		busy[player] = true
		local epoch = epochs[player] or 0
		local restorePlotId: string? = nil
		local models: { [number]: PreparedModel } = {}
		local ok, result = pcall(function(): any
			if not data.isLoaded(player) then
				return { ok = false, err = "profile_not_loaded" }
			end
			local plotId = plots:getAssignedPlotId(player.UserId)
			if plotId == nil or not owns(player, plotId) then
				return { ok = false, err = "no_owned_plot" }
			end
			restorePlotId = plotId
			if quarantinedPlots[plotId] then
				return { ok = false, err = "restore_cleanup_failed" }
			end
			local failure = failures[player]
			if failure ~= nil then
				if failure.permanent ~= nil then
					return { ok = false, err = failure.permanent }
				end
				if failure.attempts >= MAX_RESTORE_ATTEMPTS then
					return { ok = false, err = "restore_retry_exhausted" }
				end
				if clock() < failure.nextRetry then
					return { ok = false, err = "restore_retry_later" }
				end
			end
			local snapshot = data.getSnapshot(player)
			if snapshot == nil then
				return { ok = false, err = "profile_not_loaded" }
			end
			local city = snapshot.cityLayout
			local nextUid = if type(city) == "table" then city.nextUid else nil
			local validUid = type(nextUid) == "number"
				and nextUid == nextUid
				and nextUid >= 1
				and nextUid <= MAX_SAFE_INTEGER - 1
				and nextUid == math.floor(nextUid)
			local layout = if validUid then PlacementPlan.buildLayout(city.pieces) else nil
			if layout ~= nil then
				for _, piece in city.pieces do
					if piece.uid >= nextUid then
						layout = nil
						break
					end
				end
			end
			if layout == nil then
				-- A corrupt/unsupported layout is cached until profile release; no retry
				-- loop, migration or data repair is attempted here.
				if (epochs[player] or 0) == epoch then
					failures[player] =
						{ attempts = 0, nextRetry = 0, permanent = "invalid_saved_layout" }
				end
				return { ok = false, err = "invalid_saved_layout" }
			end
			if (epochs[player] or 0) ~= epoch or not owns(player, plotId) then
				return { ok = false, err = "no_owned_plot" }
			end
			for _, piece in city.pieces do
				local model = renderer:prepare(plotId, piece)
				models[piece.uid] = model
			end
			if (epochs[player] or 0) ~= epoch or not owns(player, plotId) then
				error("ownership_changed")
			end
			for _, model in models do
				model:attach()
			end
			if (epochs[player] or 0) ~= epoch or not owns(player, plotId) then
				error("session_changed")
			end
			sessions[player] = { plotId = plotId, models = models }
			failures[player] = nil
			return { ok = true }
		end)
		if not ok then
			local cleaned = true
			for _, model in models do
				if not destroyModel(model) then
					cleaned = false
				end
			end
			local err = if cleaned then "restore_failed" else "restore_cleanup_failed"
			if not cleaned and restorePlotId ~= nil then
				quarantinedPlots[restorePlotId] = true
			end
			if (epochs[player] or 0) == epoch then
				local previous = failures[player]
				local attempts = (if previous then previous.attempts else 0) + 1
				failures[player] = {
					attempts = attempts,
					nextRetry = clock() + RESTORE_RETRY_DELAY,
					permanent = if cleaned then nil else err,
				}
			end
			result = { ok = false, err = err }
		end
		busy[player] = nil
		return result
	end

	-- A missing session triggers the same bounded restoration, never a client-selected
	-- plot or player. Only report state after the server has completed restoration.
	function coordinator.getState(self: any, player: Player): any
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		local session = sessions[player]
		if session == nil then
			local restored = self:start(player)
			if not restored.ok then
				return restored
			end
			session = sessions[player]
		end
		if session == nil or not owns(player, session.plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		if quarantinedPlots[session.plotId] then
			return { ok = false, err = "restore_cleanup_failed" }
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
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		local session = sessions[player]
		if session == nil or not owns(player, session.plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		if quarantinedPlots[session.plotId] then
			return { ok = false, err = "restore_cleanup_failed" }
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
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			local cleaned = destroyModel(model)
			if not cleaned then
				quarantinedPlots[session.plotId] = true
			end
			busy[player] = nil
			return {
				ok = false,
				err = if cleaned then domainErr or "mutation_failed" else "restore_cleanup_failed",
			}
		end
		session.models[record.uid] = model
		busy[player] = nil
		return { ok = true, value = record }
	end

	function coordinator.remove(_self: any, player: Player, uid: any): any
		if busy[player] then
			return { ok = false, err = "busy" }
		end
		local session = sessions[player]
		if session == nil or not owns(player, session.plotId) then
			return { ok = false, err = "no_owned_plot" }
		end
		if quarantinedPlots[session.plotId] then
			return { ok = false, err = "restore_cleanup_failed" }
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
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			busy[player] = nil
			return { ok = false, err = domainErr or "mutation_failed" }
		end
		session.models[uid] = nil
		local cleaned = destroyModel(model)
		if not cleaned then
			quarantinedPlots[session.plotId] = true
		end
		busy[player] = nil
		if not cleaned then
			-- The profile removal committed, but the world cleanup did not.
			return { ok = false, err = "restore_cleanup_failed" }
		end
		return { ok = true }
	end

	return coordinator
end

return table.freeze(BuildingTransactions)
