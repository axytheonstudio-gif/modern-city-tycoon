--!strict
-- Server-only session transaction coordinator used by BuildingService.
-- Renderer and DataService callbacks must not yield: the profile draft and world
-- changes are coordinated within one non-yielding DataService.mutate invocation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local BuildHistory = require(Shared.Buildings.BuildHistory)
local Catalog = require(Shared.Buildings.BlueprintCatalog)
local EconomyBalance = require(Shared.Economy.EconomyBalance)
local EconomyRules = require(Shared.Economy.EconomyRules)
local EconomyService = require(script.Parent.EconomyService)
local MovePlan = require(Shared.Buildings.MovePlan)
local PlacementPlan = require(Shared.Buildings.PlacementPlan)
local ProgressionService = require(script.Parent.ProgressionService)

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
	-- Economy remains disabled in production until D3-D10 are owner-approved.
	-- When true, a valid `economy` policy MUST also be injected or every economic
	-- entry point fails closed with `economy_unavailable`.
	economyEnabled: boolean,
	economy: EconomyRules.TransactionPolicy?,
	-- Non-yielding post-commit save hook (DataService.requestSave compatible).
	-- Invoked ONLY after `data.mutate` commits a non-zero wallet delta.
	requestSave: ((player: Player) -> any)?,
	-- D5 income presentation & milestone inputs (used only when policy is active).
	incomeOverrides: { [string]: number }?,
	categoryMultipliers: { [string]: number }?,
	maxCityIncome: number?,
	clock: (() -> number)?, -- Monotonic clock, injectable for deterministic tests.
	-- Optional server-lifetime diagnostics (TelemetryService.increment compatible).
	onDiagnostic: ((event: string) -> ())?,
	-- Notified once per plot when cleanup failure quarantines it for this server.
	onPlotQuarantined: ((plotId: string) -> ())?,
}

type Session = {
	plotId: string,
	models: { [number]: PreparedModel },
	history: BuildHistory.History,
	-- Uids in the last authoritative layout this session observed. Used to tell a
	-- building that still exists (and must never be destroyed) from one that only
	-- survives as a deferred undo record. Refreshed from every profile snapshot the
	-- coordinator reads, and mirrored by the mutation callbacks below.
	layout: { [number]: boolean },
}

-- What a model looked like before a history operation touched it. A rollback must
-- restore exactly this, otherwise a failed undo can leave `session.models` pointing
-- at a destroyed instance (which a later retry would then reuse) or leak a model
-- that the profile never committed.
type ModelState = {
	uid: number,
	model: PreparedModel,
	-- True when this operation created the model, so a rollback destroys it.
	created: boolean,
	-- True when the model was already parented to the plot before this operation.
	-- Reused detached models must be detached again, never destroyed.
	wasAttached: boolean,
	-- The mapping held this exact model before the operation. Only mappings that
	-- still point at it are cleared, so a concurrent replacement is never dropped.
	mapped: boolean,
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
	local onDiagnostic = options.onDiagnostic
	local onPlotQuarantined = options.onPlotQuarantined
	local requestSave = options.requestSave
	local incomeOverrides = options.incomeOverrides
	local categoryMultipliers = options.categoryMultipliers
	local maxCityIncome = options.maxCityIncome or EconomyBalance.MAX_CITY_INCOME

	-- Validate and defensively freeze the injected policy once at coordinator creation
	-- so caller-side table mutations can never alter prices/caps mid-session.
	local validatedPolicy: EconomyRules.TransactionPolicy? = nil
	do
		local rawPolicy: any = options.economy
		if options.economyEnabled == true and EconomyRules.isValidPolicy(rawPolicy) then
			local overrides: { [string]: number } = {}
			if rawPolicy.priceOverrides ~= nil then
				for key, price in rawPolicy.priceOverrides do
					overrides[key] = price
				end
			end
			validatedPolicy = table.freeze({
				refundRatio = rawPolicy.refundRatio,
				maxCash = rawPolicy.maxCash,
				priceOverrides = table.freeze(overrides),
			})
		end
	end
	-- Single-assignment binding so Luau narrows `activePolicy ~= nil` inside closures.
	local activePolicy: EconomyRules.TransactionPolicy? = validatedPolicy

	-- P3 durability hook: strictly outside any `data.mutate` callback and after the
	-- per-player `busy` lock is released. Save failures never roll back a commit.
	local function requestDeferredSave(player: Player, cashDelta: number?)
		if requestSave == nil or cashDelta == nil or cashDelta == 0 then
			return
		end
		local ok, saveErr = pcall(function(): any
			requestSave(player)
			return nil
		end)
		if not ok then
			warn("[BuildingTransactions] requestSave failed: " .. tostring(saveErr))
			if onDiagnostic ~= nil then
				onDiagnostic("profileSaveFailures")
			end
		end
	end

	-- Evaluated INSIDE `data.mutate` after layout changes while economy is active,
	-- so layout + wallet + grant-once milestones/level unlocks commit atomically.
	local function reconcileEconomyProgression(draft: any): number?
		if activePolicy == nil then
			return nil
		end
		local rate, rateErr = EconomyRules.cityIncomePerMinute(
			draft.cityLayout.pieces,
			incomeOverrides,
			categoryMultipliers,
			maxCityIncome
		)
		if rate == nil then
			error(rateErr or "invalid_layout")
		end
		local ok, msErr = ProgressionService.reconcileMilestones(draft, rate)
		if not ok then
			error(msErr)
		end
		return rate
	end

	local function walletFromResult(result: any): any
		if type(result) == "table" and type(result.value) == "table" then
			return result.value.wallet
		end
		return nil
	end
	local function markQuarantined(plotId: string)
		if quarantinedPlots[plotId] then
			return
		end
		quarantinedPlots[plotId] = true
		if onDiagnostic ~= nil then
			onDiagnostic("buildingQuarantines")
		end
		if onPlotQuarantined ~= nil then
			onPlotQuarantined(plotId)
		end
	end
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

	-- Model instance -> true when destroyed cleanly, false when destruction was
	-- attempted but failed. Weak keys keep released models collectable.
	local destroyedModels: { [PreparedModel]: boolean } = setmetatable({}, { __mode = "k" }) :: any

	-- Instances this coordinator has parented to the plot. `renderer.prepare`
	-- returns detached models, so an unknown model is treated as detached. Tracking
	-- this explicitly (instead of assuming "reused means attached") is what lets a
	-- rollback restore the exact pre-operation state of a reused model.
	local attachedModels: { [PreparedModel]: boolean } = setmetatable({}, { __mode = "k" }) :: any

	local function destroyModel(model: PreparedModel): boolean
		local ok, err = pcall(function()
			model:destroy()
		end)
		if not ok then
			warn("[BuildingTransactions] Failed to clean staged model: " .. tostring(err))
			-- A failed destruction can leave an instance parented to the plot. Track it
			-- so no code path can hand it back to a caller as a usable model.
			destroyedModels[model] = false
			return false
		end
		destroyedModels[model] = true
		attachedModels[model] = false
		return true
	end

	-- False marks a model whose destruction was attempted but failed. Such an
	-- instance is never reused: doing so would duplicate a still-attached model.
	local function isReusable(model: PreparedModel): boolean
		return destroyedModels[model] == nil
	end

	-- Instances this coordinator has parented to the plot. `renderer.prepare`
	-- returns detached models, so an unknown model is treated as detached. Tracking
	-- this explicitly (instead of assuming "reused means attached") is what lets a
	-- rollback restore the exact pre-operation state of a reused model.

	local function isAttached(model: PreparedModel): boolean
		return attachedModels[model] == true
	end

	local function attachModel(model: PreparedModel): boolean
		local ok = pcall(function()
			model:attach()
		end)
		if not ok then
			return false
		end
		attachedModels[model] = true
		return true
	end

	-- Attaching inside a profile mutation must propagate: a world model that cannot
	-- be parented has to abort the commit instead of leaving the two out of step.
	local function attachModelOrThrow(model: PreparedModel)
		if not attachModel(model) then
			error("attach_failed")
		end
	end

	-- Detaching is only meaningful when the renderer supplies it. A model without
	-- `detach` cannot be reversibly detached, so callers must destroy it instead.
	local function detachModel(model: PreparedModel): boolean
		local detachFn = model.detach
		if detachFn == nil then
			return false
		end
		local ok = pcall(function()
			detachFn(model)
		end)
		if not ok then
			return false
		end
		attachedModels[model] = false
		return true
	end

	-- Replaces the session's view of which buildings the saved layout contains.
	local function setLayout(session: Session, pieces: { any }?)
		local layout: { [number]: boolean } = {}
		if pieces ~= nil then
			for _, piece in pieces do
				layout[piece.uid] = true
			end
		end
		session.layout = layout
	end

	-- Uids that any surviving history entry could still bring back. An entry is the
	-- last reference to a detached model, so a model stays alive while its uid is
	-- still named by EITHER stack.
	local function uidsInHistory(history: BuildHistory.History): { [number]: boolean }
		local referenced: { [number]: boolean } = {}
		for _, entry in history.undoStack do
			referenced[entry.uid] = true
		end
		for _, entry in history.redoStack do
			referenced[entry.uid] = true
		end
		return referenced
	end

	-- Releases world models that the bounded history can no longer restore.
	--
	-- Only a model that is BOTH detached and no longer required is destroyed: a model
	-- that is still attached belongs to the saved layout, and a model whose uid is
	-- still named by a surviving history entry can still be brought back by undo or
	-- redo. The mapping is cleared only when it still points at that exact instance,
	-- so a mapping replaced by a newer operation is never dropped.
	--
	-- Returns false when a model could not be cleaned, in which case the caller
	-- quarantines the plot: a leaked attached instance must never be silently
	-- forgotten, and the caller must not report success.
	local function releaseDiscardedModels(
		session: Session,
		discarded: { BuildHistory.Operation }
	): boolean
		if #discarded == 0 then
			return true
		end
		local referenced = uidsInHistory(session.history)
		local cleaned = true
		for _, entry in discarded do
			local uid = entry.uid
			if not referenced[uid] and not session.layout[uid] then
				local model = session.models[uid]
				if model ~= nil and not isAttached(model) then
					if destroyModel(model) then
						if session.models[uid] == model then
							session.models[uid] = nil
						end
					else
						cleaned = false
					end
				end
			end
		end
		return cleaned
	end

	-- Applies an already-validated operation. All world-model work is staged BEFORE the
	-- profile mutation and rolled back if the mutation fails, so a failed undo/redo can
	-- never leave the rendered city out of step with the saved city.
	function coordinator.stop(_self: any, player: Player)
		epochs[player] = (epochs[player] or 0) + 1
		local session = sessions[player]
		sessions[player] = nil
		failures[player] = nil
		if session ~= nil then
			for _, model in session.models do
				if not destroyModel(model) then
					markQuarantined(session.plotId)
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
				attachModelOrThrow(model)
			end
			if (epochs[player] or 0) ~= epoch or not owns(player, plotId) then
				error("session_changed")
			end
			local layoutUids: { [number]: boolean } = {}
			for _, piece in city.pieces do
				layoutUids[piece.uid] = true
			end
			sessions[player] = {
				plotId = plotId,
				models = models,
				history = BuildHistory.create(),
				layout = layoutUids,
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
				markQuarantined(restorePlotId)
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
		if
			restorePlotId ~= nil
			and type(result) == "table"
			and result.ok == false
			and result.err ~= "restore_retry_later"
			and onDiagnostic ~= nil
		then
			onDiagnostic("buildingRestoreFailures")
		end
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
		-- A read is a good moment to resynchronise the layout view; the mutation
		-- callbacks below keep it exact between reads.
		setLayout(session, snapshot.cityLayout.pieces)
		return {
			ok = true,
			value = {
				plotId = session.plotId,
				cityLayout = snapshot.cityLayout,
				unlockedBlueprints = snapshot.progression.unlockedBlueprints,
				wallet = snapshot.wallet,
				economy = if activePolicy ~= nil
					then {
						enabled = true,
						cityIncomePerMinute = (EconomyRules.cityIncomePerMinute(
							snapshot.cityLayout.pieces,
							incomeOverrides,
							categoryMultipliers,
							maxCityIncome
						)) or 0,
						maxCityIncome = maxCityIncome,
						maxCash = activePolicy.maxCash,
						refundRatio = activePolicy.refundRatio,
						prices = activePolicy.priceOverrides,
						incomes = incomeOverrides,
					}
					else nil,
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
		if definition == nil then
			return { ok = false, err = "economy_unavailable" }
		end
		local placePrice: number? = nil
		if activePolicy ~= nil then
			placePrice = EconomyRules.priceOf(definition, activePolicy.priceOverrides)
			if placePrice == nil then
				-- Unpriced blueprints are never silently treated as free.
				return { ok = false, err = "economy_unavailable" }
			end
			-- Early affordability check BEFORE staging any model or opening a mutation.
			-- Re-verified authoritatively against the fresh draft inside `mutate`.
			local wallet = snapshot.wallet
			if placePrice > 0 then
				if
					type(wallet) ~= "table"
					or type(wallet.cash) ~= "number"
					or wallet.cash < placePrice
				then
					return { ok = false, err = "insufficient_funds" }
				end
				-- Friday #1: refuse early (before staging/mutate) if the post-debit
				-- balance would still exceed maxCash.
				if wallet.cash - placePrice > activePolicy.maxCash then
					return { ok = false, err = "cash_limit_exceeded" }
				end
			end
		elseif options.economyEnabled or definition.cost ~= nil then
			return { ok = false, err = "economy_unavailable" }
		end
		local placeDelta: number? = if placePrice ~= nil and placePrice > 0
			then -placePrice
			else nil
		busy[player] = true
		local prepareOk, model = pcall(function()
			return renderer:prepare(session.plotId, record)
		end)
		if not prepareOk or model == nil then
			busy[player] = nil
			return { ok = false, err = "render_failed" }
		end
		local domainErr: string? = nil
		local committedRate: number? = nil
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
				if placePrice ~= nil and placePrice > 0 then
					local paid, payErr = EconomyService.debit(
						draft,
						placePrice,
						"place:" .. record.id,
						if activePolicy ~= nil then activePolicy.maxCash else nil
					)
					if not paid then
						domainErr = payErr
						error(domainErr)
					end
				end
				table.insert(draft.cityLayout.pieces, fresh)
				draft.cityLayout.nextUid = fresh.uid + 1
				committedRate = reconcileEconomyProgression(draft)
				-- A failed attach must abort the profile commit, not silently succeed.
				attachModelOrThrow(model)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
			end)
		end)
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			local cleaned = destroyModel(model)
			if not cleaned then
				markQuarantined(session.plotId)
			end
			busy[player] = nil
			return {
				ok = false,
				err = if cleaned then domainErr or "mutation_failed" else "restore_cleanup_failed",
			}
		end
		session.models[record.uid] = model
		session.layout[record.uid] = true
		local evicted = BuildHistory.record(session.history, {
			kind = "place",
			uid = record.uid,
			id = record.id,
			tier = record.tier,
			x = record.x,
			z = record.z,
			r = record.r,
			cashDelta = placeDelta,
		})
		busy[player] = nil
		-- The profile committed (including any debit): request durability outside mutate
		-- even if a subsequent world-model cleanup quarantines the plot.
		requestDeferredSave(player, placeDelta)
		-- The new action killed any redo branch; release what it was holding.
		if not releaseDiscardedModels(session, evicted.discarded) then
			markQuarantined(session.plotId)
			return { ok = false, err = "restore_cleanup_failed" }
		end
		return {
			ok = true,
			value = record,
			cashDelta = placeDelta,
			wallet = walletFromResult(result),
			cityIncomePerMinute = committedRate,
			history = BuildHistory.describe(session.history),
		}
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
		local snapshot = data.getSnapshot(player)
		if snapshot == nil then
			return { ok = false, err = "profile_not_loaded" }
		end
		local existingPiece: any = nil
		for _, piece in snapshot.cityLayout.pieces do
			if piece.uid == uid then
				existingPiece = piece
				break
			end
		end
		local existingDef = if existingPiece ~= nil then Catalog.get(existingPiece.id) else nil
		if activePolicy ~= nil then
			if existingPiece ~= nil then
				local price = EconomyRules.priceOf(existingDef, activePolicy.priceOverrides)
				local refund = EconomyRules.refundOf(price, activePolicy.refundRatio)
				if refund == nil then
					return { ok = false, err = "economy_unavailable" }
				end
				local wallet = snapshot.wallet
				if
					refund > 0
					and (
						type(wallet) ~= "table"
						or type(wallet.cash) ~= "number"
						or wallet.cash > activePolicy.maxCash
						or refund > activePolicy.maxCash - wallet.cash
					)
				then
					return { ok = false, err = "cash_limit_exceeded" }
				end
			end
		elseif options.economyEnabled or (existingDef ~= nil and existingDef.cost ~= nil) then
			return { ok = false, err = "economy_unavailable" }
		end
		local removeDelta: number? = nil
		-- The model is detached but kept alive and mapped, so `undo` can re-attach the
		-- same instance instead of rebuilding it (and so `redo` has something to
		-- detach). Without `detach` there is nothing reversible to keep.
		local reversible = model.detach ~= nil and isAttached(model)
		if reversible and not detachModel(model) then
			return { ok = false, err = "render_failed" }
		end
		busy[player] = true
		local domainErr: string? = nil
		local removed: any = nil
		local committedRate: number? = nil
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
						if activePolicy ~= nil then
							local def = Catalog.get(piece.id)
							local price = EconomyRules.priceOf(def, activePolicy.priceOverrides)
							local refund = EconomyRules.refundOf(price, activePolicy.refundRatio)
							if refund == nil then
								domainErr = "economy_unavailable"
								error(domainErr)
							end
							if refund > 0 then
								local credited, creditErr = EconomyService.credit(
									draft,
									refund,
									"remove:" .. piece.id,
									activePolicy.maxCash
								)
								if not credited then
									domainErr = creditErr
									error(domainErr)
								end
								removeDelta = refund
							end
						end
						table.remove(draft.cityLayout.pieces, index)
						committedRate = reconcileEconomyProgression(draft)
						return
					end
				end
				domainErr = "layout_changed"
				error(domainErr)
			end)
		end)
		if not callOk or type(result) ~= "table" or result.ok ~= true then
			busy[player] = nil
			if reversible and not attachModel(model) then
				-- The profile kept the record but the model cannot be shown again.
				markQuarantined(session.plotId)
				return { ok = false, err = "restore_cleanup_failed" }
			end
			return { ok = false, err = domainErr or "mutation_failed" }
		end
		if reversible then
			-- Keep the detached instance mapped so undo/redo can reuse it.
			busy[player] = nil
		else
			session.models[uid] = nil
			local cleaned = destroyModel(model)
			if not cleaned then
				markQuarantined(session.plotId)
			end
			busy[player] = nil
			if not cleaned then
				-- The profile removal committed, but the world cleanup did not. History is
				-- deliberately not advanced because the world and profile disagree.
				return { ok = false, err = "restore_cleanup_failed" }
			end
		end
		session.layout[uid] = nil
		if removed ~= nil then
			local evicted = BuildHistory.record(session.history, {
				kind = "remove",
				uid = uid,
				id = removed.id,
				tier = removed.tier,
				x = removed.x,
				z = removed.z,
				r = removed.r,
				cashDelta = removeDelta,
			})
			requestDeferredSave(player, removeDelta)
			if not releaseDiscardedModels(session, evicted.discarded) then
				markQuarantined(session.plotId)
				return { ok = false, err = "restore_cleanup_failed" }
			end
		end
		return {
			ok = true,
			cashDelta = removeDelta,
			wallet = walletFromResult(result),
			cityIncomePerMinute = committedRate,
			history = BuildHistory.describe(session.history),
		}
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
			if not isReusable(existing) then
				-- The mapping points at an instance that was destroyed (or whose
				-- destruction could not be confirmed). Replace it instead of handing a
				-- dead instance back, which would silently lose a committed building.
				warn("[BuildingTransactions] Replacing an unusable session model")
				session.models[record.uid] = nil
			else
				return existing, false, nil
			end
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
		-- Relocation never charges cash, but still refuses unconfigured/priced catalogs
		-- when no approved economy policy is active.
		if
			definition == nil
			or (activePolicy == nil and (options.economyEnabled or definition.cost ~= nil))
		then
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
					markQuarantined(session.plotId)
					return { ok = false, err = "restore_cleanup_failed" }
				end
			end
		end
		local evicted = BuildHistory.record(session.history, {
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
		if not releaseDiscardedModels(session, evicted.discarded) then
			markQuarantined(session.plotId)
			return { ok = false, err = "restore_cleanup_failed" }
		end
		return {
			ok = true,
			value = record,
			wallet = walletFromResult(result),
			history = BuildHistory.describe(session.history),
		}
	end

	local function applyHistoryOperation(
		player: Player,
		session: Session,
		operation: BuildHistory.Operation
	): (boolean, string?, any, number?)
		-- D2 Option A: history operations apply their recorded cashDelta verbatim.
		-- Fail closed before staging if a cash-bearing entry has no active policy.
		local delta = operation.cashDelta
		if delta ~= nil and delta ~= 0 then
			if activePolicy == nil or not EconomyRules.isValidCashDelta(delta) then
				return false, "economy_unavailable"
			end
			local snapshot = data.getSnapshot(player)
			local wallet = if type(snapshot) == "table" then snapshot.wallet else nil
			if type(wallet) ~= "table" or type(wallet.cash) ~= "number" then
				return false, "profile_not_loaded"
			end
			if delta < 0 and wallet.cash < -delta then
				return false, "insufficient_funds"
			end
			if
				delta > 0
				and (
					wallet.cash > activePolicy.maxCash
					or delta > activePolicy.maxCash - wallet.cash
				)
			then
				return false, "cash_limit_exceeded"
			end
		end

		-- Staged model work, undone by `rollback` if the profile does not commit.
		-- `stagedModel` is the model this operation is responsible for cleaning up.
		local stagedModel: PreparedModel? = nil
		local stagedState: ModelState? = nil
		local detachFallback = false

		-- True while `session.models[uid]` still holds the exact staged instance.
		-- Comparing identity (never uid alone) keeps a mapping replaced by a later
		-- operation from being cleared by an older rollback.
		local function stillMapped(state: ModelState): boolean
			return session.models[state.uid] == state.model
		end

		-- Undo the staged world-side work without ever leaving a destroyed instance
		-- reachable through `session.models`.
		local function rollback(): boolean
			local state = stagedState
			if state == nil then
				return true
			end
			if state.created then
				-- A model this operation created was never committed, so destroying it
				-- is always correct; then drop the mapping if it still points at it.
				local cleaned = destroyModel(state.model)
				if cleaned and stillMapped(state) then
					session.models[state.uid] = nil
				end
				return cleaned
			end
			-- A reused model must survive with the attachment state it had before.
			if state.wasAttached then
				if isAttached(state.model) then
					return true
				end
				return attachModel(state.model)
			end
			-- It was detached before this operation, so detach it again.
			if detachModel(state.model) or not isAttached(state.model) then
				return true
			end
			-- The model cannot be restored to its pre-operation attachment state. It is
			-- either destroyed and unmapped (so it can never be reused) or, failing
			-- that, the caller quarantines the plot.
			local cleaned = destroyModel(state.model)
			if cleaned and stillMapped(state) then
				session.models[state.uid] = nil
			end
			return cleaned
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
			-- Reused models may legitimately be detached already (an undone removal
			-- leaves the instance alive but unparented), so the real prior state is
			-- read from the ledger rather than assumed.
			local wasAttached: boolean = (not created) and isAttached(model)
			if wasAttached and not detachModel(model) then
				return false, "render_failed"
			end
			if not attachModel(model) then
				-- Undo the partial staging before reporting, so the uid stays reusable.
				if created then
					destroyModel(model)
					if session.models[record.uid] == model then
						session.models[record.uid] = nil
					end
				elseif wasAttached then
					attachModel(model)
				end
				return false, "render_failed"
			end
			stagedModel = model
			local nextState: ModelState = {
				uid = record.uid,
				model = model,
				created = created,
				wasAttached = wasAttached,
				mapped = session.models[record.uid] == model,
			}
			stagedState = nextState
			if session.models[record.uid] == nil then
				session.models[record.uid] = model
			end
		elseif operation.kind == "remove" then
			local model = session.models[operation.uid]
			if model ~= nil then
				-- The model is live (attached) before the removal, so a rollback that
				-- reuses it must restore exactly that.
				local state: ModelState = {
					uid = operation.uid,
					model = model,
					created = false,
					wasAttached = isAttached(model),
					mapped = true,
				}
				if model.detach ~= nil then
					if not detachModel(model) then
						return false, "render_failed"
					end
					stagedModel = model
					stagedState = state
				else
					-- No reversible detach available: destroy after the commit instead.
					detachFallback = true
					stagedModel = nil
					stagedState = nil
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
		local committedRate: number? = nil
		local callOk, result = pcall(function()
			return data.mutate(player, function(draft: any)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
				if delta ~= nil and delta ~= 0 and activePolicy ~= nil then
					local applied, deltaErr = EconomyService.applyDelta(
						draft,
						delta,
						operation.kind .. ":" .. (operation.id or "unknown"),
						activePolicy.maxCash
					)
					if not applied then
						domainErr = deltaErr
						error(domainErr)
					end
				end
				if operation.kind == "remove" then
					local removedPiece = false
					for index, piece in draft.cityLayout.pieces do
						if piece.uid == operation.uid then
							table.remove(draft.cityLayout.pieces, index)
							removedPiece = true
							break
						end
					end
					if not removedPiece then
						domainErr = "not_found"
						error(domainErr)
					end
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
				committedRate = reconcileEconomyProgression(draft)
				if sessions[player] ~= session or not owns(player, session.plotId) then
					domainErr = "ownership_changed"
					error(domainErr)
				end
			end)
		end)

		if not callOk or type(result) ~= "table" or result.ok ~= true then
			if not rollback() and session.plotId ~= nil then
				markQuarantined(session.plotId)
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
					markQuarantined(session.plotId)
					return false, "restore_cleanup_failed"
				end
			end
			session.layout[operation.uid] = nil
		elseif operation.kind == "place" then
			-- Reusing an existing model already satisfied the reinsert; otherwise the
			-- staged model becomes the session model for this uid. The mapping is
			-- assigned unconditionally so a stale entry can never shadow the instance
			-- that was actually attached for this commit.
			local staged = stagedModel
			if committed ~= nil and staged ~= nil then
				session.models[committed.uid] = staged
			end
			session.layout[operation.uid] = true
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
						markQuarantined(session.plotId)
						return false, "restore_cleanup_failed"
					end
				end
			end
		end
		return true, nil, walletFromResult(result), committedRate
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
		local inverseOp = BuildHistory.inverse(operation)
		busy[player] = true
		local ok, err, committedWallet, committedRate =
			applyHistoryOperation(player, session, inverseOp)
		busy[player] = nil
		if not ok then
			return { ok = false, err = err }
		end
		requestDeferredSave(player, inverseOp.cashDelta)
		local commit = BuildHistory.commitUndo(session.history)
		if not releaseDiscardedModels(session, commit.discarded) then
			markQuarantined(session.plotId)
			return { ok = false, err = "restore_cleanup_failed" }
		end
		return {
			ok = true,
			value = { kind = operation.kind, uid = operation.uid },
			cashDelta = inverseOp.cashDelta,
			wallet = committedWallet,
			cityIncomePerMinute = committedRate,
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
		local ok, err, committedWallet, committedRate =
			applyHistoryOperation(player, session, operation)
		busy[player] = nil
		if not ok then
			return { ok = false, err = err }
		end
		requestDeferredSave(player, operation.cashDelta)
		local commit = BuildHistory.commitRedo(session.history)
		if not releaseDiscardedModels(session, commit.discarded) then
			markQuarantined(session.plotId)
			return { ok = false, err = "restore_cleanup_failed" }
		end
		return {
			ok = true,
			value = { kind = operation.kind, uid = operation.uid },
			cashDelta = operation.cashDelta,
			wallet = committedWallet,
			cityIncomePerMinute = committedRate,
			history = BuildHistory.describe(session.history),
		}
	end

	function coordinator.isPlotQuarantined(_self: any, plotId: string): boolean
		return quarantinedPlots[plotId] == true
	end

	return coordinator
end

return table.freeze(BuildingTransactions)
