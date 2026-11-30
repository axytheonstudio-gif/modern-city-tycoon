--!strict
-- Server-only session transaction coordinator used by BuildingService.
-- Renderer and DataService callbacks must not yield: the profile draft and world
-- changes are coordinated within one non-yielding DataService.mutate invocation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local BuildHistory = require(Shared.Buildings.BuildHistory)
local Catalog = require(Shared.Buildings.BlueprintCatalog)
local MovePlan = require(Shared.Buildings.MovePlan)
local PlacementPlan = require(Shared.Buildings.PlacementPlan)

export type PreparedModel = {
	attach: (self: any) -> (),
	destroy: (self: any) -> (),
	-- Detach keeps the instance alive for redo; destroy is for rollback and release.
	detach: ((self: any) -> ())?,
	-- Relocate an already-attached model in place. Never yields.
	move: ((self: any, record: any) -> ())?,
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
	history: BuildHistory.History,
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
			sessions[player] = {
				plotId = plotId,
				models = models,
				history = BuildHistory.create(),
			}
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
				-- Server-owned history state. The client renders these counts and
				-- echoes `sequence` back, but never decides what an undo targets.
				history = BuildHistory.describe(session.history),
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
		BuildHistory.record(session.history, {
			kind = "place",
			uid = record.uid,
			id = record.id,
			tier = record.tier,
			x = record.x,
			z = record.z,
			r = record.r,
		})
		busy[player] = nil
		return { ok = true, value = record, history = BuildHistory.describe(session.history) }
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
		local removed: any = nil
		local callOk, result = pcall(function()
			return data.mutate(player, function(draft: any)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
				for index, piece in draft.cityLayout.pieces do
					if piece.uid == uid then
						-- Capture before removal so undo restores the exact original record.
						removed = {
							id = piece.id,
							x = piece.x,
							z = piece.z,
							r = piece.r,
							tier = piece.tier,
						}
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
			-- The profile removal committed, but the world cleanup did not. History is
			-- deliberately not advanced because the world and profile disagree.
			return { ok = false, err = "restore_cleanup_failed" }
		end
		if removed ~= nil then
			BuildHistory.record(session.history, {
				kind = "remove",
				uid = uid,
				id = removed.id,
				tier = removed.tier,
				x = removed.x,
				z = removed.z,
				r = removed.r,
			})
		end
		return { ok = true, history = BuildHistory.describe(session.history) }
	end

	-- Shared guard for every mutating entry point. Returns the live session or an
	-- error string; never trusts client state about which plot is owned.
	local function acquire(player: Player): (Session?, string?)
		if busy[player] then
			return nil, "busy"
		end
		local session = sessions[player]
		if session == nil or not owns(player, session.plotId) then
			return nil, "no_owned_plot"
		end
		if quarantinedPlots[session.plotId] then
			return nil, "restore_cleanup_failed"
		end
		if data.getSnapshot(player) == nil then
			return nil, "profile_not_loaded"
		end
		return session, nil
	end

	-- Returns the session model for `record`, building it when the earlier model was
	-- already destroyed. The second result reports whether this call created it, so a
	-- failed mutation can drop only what it staged.
	local function ensureModel(session: Session, record: any): (PreparedModel?, boolean, string?)
		local existing = session.models[record.uid]
		if existing ~= nil then
			return existing, false, nil
		end
		local prepareOk, prepared = pcall(function()
			return renderer:prepare(session.plotId, record)
		end)
		if not prepareOk or prepared == nil then
			return nil, false, "render_failed"
		end
		session.models[record.uid] = prepared
		return prepared, true, nil
	end

	-- Relocates an owned building. Ownership, the record identity, the footprint and
	-- occupancy are all re-derived server-side inside the profile mutation.
	function coordinator.move(_self: any, player: Player, uid: any, x: any, z: any, r: any): any
		local session, guardErr = acquire(player)
		if session == nil then
			return { ok = false, err = guardErr }
		end
		local snapshot = data.getSnapshot(player)
		local record, why = MovePlan.plan(snapshot, uid, x, z, r)
		if record == nil then
			return { ok = false, err = why }
		end
		local definition = Catalog.get(record.id)
		if options.economyEnabled or definition == nil or definition.cost ~= nil then
			return { ok = false, err = "economy_unavailable" }
		end
		local model = session.models[uid]
		busy[player] = true
		local domainErr: string? = nil
		local previous: any = nil
		local callOk, result = pcall(function()
			return data.mutate(player, function(draft: any)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
				local fresh, freshErr = MovePlan.plan(draft, uid, x, z, r)
				if fresh == nil then
					domainErr = freshErr or "layout_changed"
					error(domainErr)
				end
				for index, piece in draft.cityLayout.pieces do
					if piece.uid == uid then
						previous = { x = piece.x, z = piece.z, r = piece.r }
						draft.cityLayout.pieces[index] = fresh
						break
					end
				end
				if previous == nil then
					domainErr = "not_found"
					error(domainErr)
				end
				-- The rendered model is relocated only after the profile commits; moving
				-- it here would leave the world out of step if this mutation failed.
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
			end)
		end)
		busy[player] = nil
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			return { ok = false, err = domainErr or "mutation_failed" }
		end
		if model ~= nil then
			local relocate = model.move
			if relocate ~= nil then
				local moveOk = pcall(function()
					relocate(model, record)
				end)
				if not moveOk then
					-- Profile committed but the world could not follow: quarantine rather
					-- than keep rendering a building in the wrong place.
					quarantinedPlots[session.plotId] = true
					return { ok = false, err = "restore_cleanup_failed" }
				end
			end
		end
		BuildHistory.record(session.history, {
			kind = "move",
			uid = uid,
			id = record.id,
			tier = record.tier,
			fromX = previous.x,
			fromZ = previous.z,
			fromR = previous.r,
			x = record.x,
			z = record.z,
			r = record.r,
		})
		return { ok = true, value = record, history = BuildHistory.describe(session.history) }
	end

	-- Applies an already-validated operation. All world-model work is staged BEFORE the
	-- profile mutation and rolled back if the mutation fails, so a failed undo/redo can
	-- never leave the rendered city out of step with the saved city.
	local function applyHistoryOperation(
		player: Player,
		session: Session,
		operation: BuildHistory.Operation
	): (boolean, string?)
		-- Staged model work, undone by `rollback` if the profile does not commit.
		local stagedModel: PreparedModel? = nil
		local stagedAttached = false
		local stagedDetached = false
		local detachFallback = false

		local function rollback()
			if stagedModel == nil then
				return true
			end
			if stagedAttached then
				return destroyModel(stagedModel)
			end
			if stagedDetached then
				-- Re-attach the model that was detached for a reversible removal.
				local target = stagedModel
				local reattached = pcall(function()
					target:attach()
				end)
				if reattached then
					return true
				end
				return destroyModel(stagedModel)
			end
			return true
		end

		if operation.kind == "place" then
			local record = {
				uid = operation.uid,
				id = operation.id,
				x = operation.x,
				z = operation.z,
				r = operation.r,
				tier = operation.tier,
			}
			local model, created, modelErr = ensureModel(session, record)
			if model == nil then
				return false, modelErr or "render_failed"
			end
			if created then
				stagedModel = model
				local attachOk = pcall(function()
					model:attach()
				end)
				if not attachOk then
					destroyModel(model)
					session.models[record.uid] = nil
					return false, "render_failed"
				end
				stagedAttached = true
			else
				local attachOk = pcall(function()
					model:attach()
				end)
				if not attachOk then
					return false, "render_failed"
				end
				stagedModel = model
				stagedAttached = true
			end
			if session.models[record.uid] == nil then
				session.models[record.uid] = model
			end
		elseif operation.kind == "remove" then
			local model = session.models[operation.uid]
			if model ~= nil then
				stagedModel = model
				local detachFn = model.detach
				if detachFn ~= nil then
					local ok = pcall(function()
						detachFn(model)
					end)
					if not ok then
						return false, "render_failed"
					end
					stagedDetached = true
				else
					-- No reversible detach available: destroy after the commit instead.
					detachFallback = true
					stagedModel = nil
				end
			end
		else
			-- A relocation needs no staging: the record is revalidated from the draft and
			-- the existing model is moved only after the profile commits.
			if session.models[operation.uid] == nil then
				local reference = MovePlan.plan(
					data.getSnapshot(player),
					operation.uid,
					operation.x,
					operation.z,
					operation.r
				)
				if reference == nil then
					return false, "layout_changed"
				end
			end
		end

		local domainErr: string? = nil
		local committed: any = nil
		local callOk, result = pcall(function()
			return data.mutate(player, function(draft: any)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
				if operation.kind == "remove" then
					for index, piece in draft.cityLayout.pieces do
						if piece.uid == operation.uid then
							table.remove(draft.cityLayout.pieces, index)
							return
						end
					end
					domainErr = "not_found"
					error(domainErr)
				elseif operation.kind == "place" then
					local record = {
						uid = operation.uid,
						id = operation.id,
						x = operation.x,
						z = operation.z,
						r = operation.r,
						tier = operation.tier,
					}
					local layout, layoutErr = PlacementPlan.buildLayout(draft.cityLayout.pieces)
					if layout == nil then
						domainErr = layoutErr
						error(domainErr)
					end
					local placed = layout:placeWithUid(
						record.uid,
						record.id :: string,
						record.x :: number,
						record.z :: number,
						record.r :: number
					)
					if placed == nil then
						domainErr = "layout_changed"
						error(domainErr)
					end
					if draft.cityLayout.nextUid <= record.uid then
						draft.cityLayout.nextUid = record.uid + 1
					end
					table.insert(draft.cityLayout.pieces, record)
					committed = record
				else
					local fresh, freshErr =
						MovePlan.plan(draft, operation.uid, operation.x, operation.z, operation.r)
					if fresh == nil then
						domainErr = freshErr or "layout_changed"
						error(domainErr)
					end
					local found = false
					for index, piece in draft.cityLayout.pieces do
						if piece.uid == operation.uid then
							draft.cityLayout.pieces[index] = fresh
							found = true
							break
						end
					end
					if not found then
						domainErr = "not_found"
						error(domainErr)
					end
					committed = fresh
				end
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
			end)
		end)

		if not callOk or type(result) ~= "table" or result.ok ~= true then
			if not rollback() and session.plotId ~= nil then
				quarantinedPlots[session.plotId] = true
				return false, "restore_cleanup_failed"
			end
			return false, domainErr or "mutation_failed"
		end

		-- Committed: finish the world side.
		if operation.kind == "remove" then
			if detachFallback and stagedModel == nil then
				local model = session.models[operation.uid]
				session.models[operation.uid] = nil
				if model ~= nil and not destroyModel(model) then
					quarantinedPlots[session.plotId] = true
					return false, "restore_cleanup_failed"
				end
			end
		elseif operation.kind == "place" then
			-- Reusing an existing model already satisfied the reinsert; otherwise the
			-- staged replacement becomes the session model for this uid.
			if committed ~= nil and session.models[committed.uid] == nil then
				local staged = stagedModel
				if staged ~= nil then
					session.models[committed.uid] = staged
				end
			end
		else
			local model = session.models[operation.uid]
			if model ~= nil and committed ~= nil then
				local relocate = model.move
				if relocate ~= nil then
					local moveOk = pcall(function()
						relocate(model, committed)
					end)
					if not moveOk then
						-- The profile already changed; the plot is quarantined rather than
						-- left rendering a building in the wrong place.
						quarantinedPlots[session.plotId] = true
						return false, "restore_cleanup_failed"
					end
				end
			end
		end
		return true, nil
	end

	-- `expectedSequence` is the last sequence the client observed. A stale value is
	-- refused so two rapid presses cannot undo more than the player saw.
	function coordinator.undo(_self: any, player: Player, expectedSequence: any): any
		local session, guardErr = acquire(player)
		if session == nil then
			return { ok = false, err = guardErr }
		end
		if type(expectedSequence) ~= "number" or expectedSequence ~= session.history.sequence then
			return { ok = false, err = "history_changed" }
		end
		local operation = BuildHistory.peekUndo(session.history)
		if operation == nil then
			return { ok = false, err = "nothing_to_undo" }
		end
		busy[player] = true
		local ok, err = applyHistoryOperation(player, session, BuildHistory.inverse(operation))
		busy[player] = nil
		if not ok then
			return { ok = false, err = err }
		end
		BuildHistory.commitUndo(session.history)
		return {
			ok = true,
			value = { kind = operation.kind, uid = operation.uid },
			history = BuildHistory.describe(session.history),
		}
	end

	function coordinator.redo(_self: any, player: Player, expectedSequence: any): any
		local session, guardErr = acquire(player)
		if session == nil then
			return { ok = false, err = guardErr }
		end
		if type(expectedSequence) ~= "number" or expectedSequence ~= session.history.sequence then
			return { ok = false, err = "history_changed" }
		end
		local operation = BuildHistory.peekRedo(session.history)
		if operation == nil then
			return { ok = false, err = "nothing_to_redo" }
		end
		busy[player] = true
		-- Re-doing an operation means applying it again, not its inverse.
		local ok, err = applyHistoryOperation(player, session, operation)
		busy[player] = nil
		if not ok then
			return { ok = false, err = err }
		end
		BuildHistory.commitRedo(session.history)
		return {
			ok = true,
			value = { kind = operation.kind, uid = operation.uid },
			history = BuildHistory.describe(session.history),
		}
	end

	return coordinator
end

return table.freeze(BuildingTransactions)
