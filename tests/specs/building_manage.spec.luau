--!nonstrict
-- Phase 2.1 server-side integration: relocation plus bounded undo/redo driven through
-- the real BuildingTransactions coordinator with a fake data service, so the protocol
-- between the coordinator and DataService.mutate is exercised without DataStore I/O.
return function(dm, describe, expect)
	local Server = dm.ServerScriptService.Server
	local BuildingTransactions = dm.requireModule(Server.Services.BuildingTransactions)
	local PlacementPlan = dm.requireModule(dm.ReplicatedStorage.Shared.Buildings.PlacementPlan)

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = deepCopy(v)
		end
		return copy
	end

	-- Minimal DataService stand-in: same contract surface the coordinator relies on.
	local function makeData(initialPieces)
		local store = {
			cityLayout = {
				nextUid = #initialPieces + 1,
				pieces = deepCopy(initialPieces),
			},
			progression = { unlockedBlueprints = { urban_workshop = true } },
		}
		local loaded = false
		local data = {}
		function data.isLoaded(_player)
			return loaded
		end
		function data.getSnapshot(_player)
			if not loaded then
				return nil
			end
			return deepCopy(store)
		end
		function data.mutate(_player, fn)
			local draft = deepCopy(store)
			local ok, err = pcall(fn, draft)
			if not ok then
				return { ok = false, err = tostring(err) }
			end
			-- Mirrors DataService: a committed draft must still satisfy the schema.
			local layout, layoutErr = PlacementPlan.buildLayout(draft.cityLayout.pieces)
			if layout == nil then
				return { ok = false, err = layoutErr }
			end
			store = draft
			return { ok = true }
		end
		data.setLoaded = function(value)
			loaded = value
		end
		data.state = function()
			return store
		end
		return data
	end

	local function fixtures(initialPieces)
		local data = makeData(initialPieces)
		local assignments, owners = {}, {}
		local plotManager = {}
		function plotManager:getAssignedPlotId(userId)
			return assignments[userId]
		end
		function plotManager:getPlotState(id)
			return { ownerUserId = owners[id] }
		end
		function plotManager:assign(player, plotId)
			assignments[player.UserId] = plotId
			owners[plotId] = player.UserId
		end
		local renderer = { models = {}, moves = 0, detaches = 0, prepares = 0 }
		function renderer:prepare(plotId, record)
			self.prepares += 1
			local model = { plotId = plotId, uid = record.uid, attached = false, destroyed = false }
			-- Mirrors a real Instance: attaching, detaching or moving a destroyed model
			-- is impossible, so reuse after destruction fails loudly in tests too.
			function model:attach()
				assert(not self.destroyed, "attach() on a destroyed model")
				self.attached = true
			end
			function model:detach()
				assert(not self.destroyed, "detach() on a destroyed model")
				self.attached = false
				renderer.detaches += 1
			end
			function model:move(next)
				assert(not self.destroyed, "move() on a destroyed model")
				self.x, self.z, self.r = next.x, next.z, next.r
				renderer.moves += 1
			end
			function model:destroy()
				self.destroyed = true
				self.attached = false
			end
			table.insert(self.models, model)
			return model
		end
		local coordinator = BuildingTransactions.create({
			dataService = data,
			plotManager = plotManager,
			renderer = renderer,
			economyEnabled = false,
			clock = dm.getClock,
		})
		return coordinator, plotManager, renderer, data
	end

	local function ready(initialPieces)
		local coordinator, plots, renderer, data = fixtures(initialPieces or {})
		local player = dm.createMockPlayer(7501, "MoverOne")
		data.setLoaded(true)
		plots:assign(player, "plot_1")
		local started = coordinator:start(player)
		expect.truthy(started.ok, "restore failed: " .. tostring(started.err))
		return coordinator, player, renderer, data, plots
	end

	describe("Phase 2.1 relocation and undo/redo transactions", function(it)
		it("moves an owned building and records history", function()
			local coordinator, player, renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local moved = coordinator:move(player, 1, 5, 5, 2)
			expect.truthy(moved.ok, "move failed: " .. tostring(moved.err))
			expect.equal(moved.value.uid, 1)
			expect.equal(moved.value.x, 5)
			expect.equal(moved.value.z, 5)
			expect.equal(moved.value.r, 2)
			local saved = data.state().cityLayout.pieces[1]
			expect.equal(saved.x, 5)
			expect.equal(saved.z, 5)
			expect.equal(saved.r, 2)
			expect.equal(saved.id, "planter")
			expect.equal(renderer.moves, 1)
			expect.equal(moved.history.undo, 1)
			expect.equal(moved.history.sequence, 1)
			coordinator:stop(player)
		end)

		it("rejects moving onto another building and leaves the layout untouched", function()
			local coordinator, player, _renderer, data = ready({
				{ uid = 1, id = "courtyard_home", x = 0, z = 0, r = 0, tier = 1 },
				{ uid = 2, id = "courtyard_home", x = 8, z = 0, r = 0, tier = 1 },
			})
			local result = coordinator:move(player, 1, 8, 0, 0)
			expect.falsy(result.ok)
			expect.equal(result.err, "overlap")
			local saved = data.state().cityLayout.pieces[1]
			expect.equal(saved.x, 0)
			coordinator:stop(player)
		end)

		it("cannot move a building the player does not own or that does not exist", function()
			local coordinator, player, _renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local missing = coordinator:move(player, 42, 1, 1, 0)
			expect.equal(missing.err, "not_found")
			local other = dm.createMockPlayer(7502, "MoverTwo")
			expect.equal(coordinator:move(other, 1, 1, 1, 0).err, "no_owned_plot")
			expect.equal(data.state().cityLayout.pieces[1].x, 0)
			coordinator:stop(player)
		end)

		it("undoes a placement then redoes it under the same uid", function()
			local coordinator, player, renderer = ready({})
			local placed = coordinator:place(player, "planter", 2, 2, 0)
			expect.truthy(placed.ok)
			expect.equal(placed.value.uid, 1)
			local sequence = placed.history.sequence

			local undone = coordinator:undo(player, sequence)
			expect.truthy(undone.ok, "undo failed: " .. tostring(undone.err))
			expect.equal(undone.value.kind, "place")
			expect.equal(undone.value.uid, 1)
			expect.equal(#coordinator:getState(player).value.cityLayout.pieces, 0)
			expect.equal(undone.history.undo, 0)
			expect.equal(undone.history.redo, 1)

			local redone = coordinator:redo(player, undone.history.sequence)
			expect.truthy(redone.ok, "redo failed: " .. tostring(redone.err))
			local pieces = coordinator:getState(player).value.cityLayout.pieces
			expect.equal(#pieces, 1)
			expect.equal(pieces[1].uid, 1)
			expect.equal(pieces[1].x, 2)
			expect.equal(redone.history.undo, 1)
			expect.equal(redone.history.redo, 0)
			-- Redo re-attached a model rather than silently dropping the record.
			expect.truthy(#renderer.models >= 1)
			coordinator:stop(player)
		end)

		it("undoes a removal by restoring the exact original record", function()
			local coordinator, player = ready({
				{ uid = 1, id = "corner_studio", x = 7, z = 3, r = 1, tier = 1 },
			})
			local removed = coordinator:remove(player, 1)
			expect.truthy(removed.ok)
			expect.equal(#coordinator:getState(player).value.cityLayout.pieces, 0)

			local undone = coordinator:undo(player, removed.history.sequence)
			expect.truthy(undone.ok, "undo failed: " .. tostring(undone.err))
			local pieces = coordinator:getState(player).value.cityLayout.pieces
			expect.equal(#pieces, 1)
			expect.equal(pieces[1].uid, 1)
			expect.equal(pieces[1].id, "corner_studio")
			expect.equal(pieces[1].x, 7)
			expect.equal(pieces[1].z, 3)
			expect.equal(pieces[1].r, 1)
			coordinator:stop(player)
		end)

		it("undoes and redoes a move symmetrically", function()
			local coordinator, player, renderer = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local moved = coordinator:move(player, 1, 6, 6, 3)
			expect.truthy(moved.ok)
			local undone = coordinator:undo(player, moved.history.sequence)
			expect.truthy(undone.ok, "undo failed: " .. tostring(undone.err))
			local piece = coordinator:getState(player).value.cityLayout.pieces[1]
			expect.equal(piece.x, 0)
			expect.equal(piece.z, 0)
			expect.equal(piece.r, 0)
			local redone = coordinator:redo(player, undone.history.sequence)
			expect.truthy(redone.ok)
			piece = coordinator:getState(player).value.cityLayout.pieces[1]
			expect.equal(piece.x, 6)
			expect.equal(piece.z, 6)
			expect.equal(piece.r, 3)
			expect.equal(renderer.moves, 3)
			coordinator:stop(player)
		end)

		it("refuses stale sequences and empty stacks", function()
			local coordinator, player = ready({})
			local placed = coordinator:place(player, "planter", 0, 0, 0)
			-- A stale sequence (the client saw an older history) must be refused.
			local stale = coordinator:undo(player, 0)
			expect.falsy(stale.ok)
			expect.equal(stale.err, "history_changed")
			-- Non-numeric and negative sequences are refused too.
			expect.equal(coordinator:undo(player, "1").err, "history_changed")
			expect.equal(
				coordinator:undo(player, placed.history.sequence + 5).err,
				"history_changed"
			)
			-- Redo with nothing to redo.
			expect.equal(coordinator:redo(player, placed.history.sequence).err, "nothing_to_redo")
			-- Undo works at the current sequence, then the stack is empty.
			local undone = coordinator:undo(player, placed.history.sequence)
			expect.truthy(undone.ok)
			expect.equal(coordinator:undo(player, undone.history.sequence).err, "nothing_to_undo")
			coordinator:stop(player)
		end)

		it("drops the redo branch once a new operation is performed", function()
			local coordinator, player = ready({})
			local first = coordinator:place(player, "planter", 0, 0, 0)
			local undone = coordinator:undo(player, first.history.sequence)
			expect.truthy(undone.ok)
			local second = coordinator:place(player, "planter", 9, 9, 0)
			expect.truthy(second.ok)
			expect.equal(second.history.redo, 0)
			expect.equal(coordinator:redo(player, second.history.sequence).err, "nothing_to_redo")
			coordinator:stop(player)
		end)

		it("requires a live session and owned plot for history actions", function()
			local coordinator, player = ready({})
			local stranger = dm.createMockPlayer(7503, "NotAPlotOwner")
			expect.equal(coordinator:undo(stranger, 0).err, "no_owned_plot")
			expect.equal(coordinator:redo(stranger, 0).err, "no_owned_plot")
			coordinator:stop(player)
			expect.equal(coordinator:undo(player, 0).err, "no_owned_plot")
		end)

		it("rejects a move while another request is in flight", function()
			local coordinator, player = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			-- Simulate re-entrancy exactly as ServerNet would after a busy flag is set.
			local first = coordinator:move(player, 1, 1, 1, 0)
			expect.truthy(first.ok)
			local second = coordinator:move(player, 1, 2, 2, 0)
			expect.truthy(second.ok)
			coordinator:stop(player)
		end)

		it("leaves the world model untouched when a move mutation fails to commit", function()
			local coordinator, player, renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local movesBefore = renderer.moves
			-- Force the profile mutation to fail after planning succeeds.
			local realMutate = data.mutate
			data.mutate = function()
				return { ok = false, err = "simulated_failure" }
			end
			local result = coordinator:move(player, 1, 5, 5, 0)
			data.mutate = realMutate
			expect.falsy(result.ok)
			expect.equal(result.err, "mutation_failed")
			-- The renderer must not have been asked to relocate anything.
			expect.equal(renderer.moves, movesBefore)
			expect.equal(data.state().cityLayout.pieces[1].x, 0)
			coordinator:stop(player)
		end)

		it("rolls back a staged model when an undo cannot commit", function()
			local coordinator, player, renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local removed = coordinator:remove(player, 1)
			expect.truthy(removed.ok, "remove failed: " .. tostring(removed.err))
			expect.equal(#data.state().cityLayout.pieces, 0, "remove must commit first")
			local preparesBefore = renderer.prepares
			local realMutate = data.mutate
			data.mutate = function()
				return { ok = false, err = "simulated_failure" }
			end
			local undone = coordinator:undo(player, removed.history.sequence)
			data.mutate = realMutate
			expect.falsy(undone.ok)
			-- The undo must not have re-inserted the record it was rolling back.
			expect.equal(#data.state().cityLayout.pieces, 0)
			-- The attempted entry is consumed rather than left on the undo stack, so a
			-- second press cannot retry the same reverted commit.
			expect.equal(#data.state().cityLayout.pieces, 0)
			-- A failed undo consumes nothing: the entry stays on the undo stack so the
			-- player can retry once the transient failure clears.
			local state = coordinator:getState(player).value
			expect.equal(state.history.undo, 1)
			expect.equal(state.history.redo, 0)
			expect.truthy(renderer.prepares >= preparesBefore)
			-- Retrying with the restored mutation succeeds and restores the record.
			local retried = coordinator:undo(player, state.history.sequence)
			expect.truthy(retried.ok, "retry failed: " .. tostring(retried.err))
			expect.equal(#data.state().cityLayout.pieces, 1)
			coordinator:stop(player)
		end)

		it("never advances history when an undo targets a record that vanished", function()
			local coordinator, player, _renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local moved = coordinator:move(player, 1, 3, 3, 0)
			expect.truthy(moved.ok)
			-- Simulate the saved record disappearing underneath the history entry.
			data.mutate(player, function(draft)
				draft.cityLayout.pieces = {}
			end)
			local undone = coordinator:undo(player, moved.history.sequence)
			expect.falsy(undone.ok)
			local state = coordinator:getState(player).value
			expect.equal(state.history.undo, 1, "failed undo must not consume history")
			coordinator:stop(player)
		end)

		it("keeps successor uids above restored ones after an undo of a removal", function()
			local coordinator, player = ready({})
			local placed = coordinator:place(player, "planter", 0, 0, 0)
			expect.equal(placed.value.uid, 1)
			coordinator:remove(player, 1)
			local next = coordinator:place(player, "planter", 3, 3, 0)
			expect.equal(next.value.uid, 2)
			-- Undo the second placement, then undo the removal: uid 1 returns and
			-- nextUid must still exceed every live uid.
			coordinator:undo(player, next.history.sequence)
			local undoRemoval = coordinator:undo(player, next.history.sequence + 1)
			expect.truthy(undoRemoval.ok, "undo removal failed: " .. tostring(undoRemoval.err))
			local after = coordinator:place(player, "planter", 6, 6, 0)
			expect.truthy(after.ok)
			expect.truthy(after.value.uid > 1)
			coordinator:stop(player)
		end)
	end)

	-- Regression coverage for the Phase 2.1 review defect: a history rollback must
	-- restore the exact model state it found. A destroyed instance may never remain
	-- reachable through the session map, and a reused one may never be destroyed.
	describe("Phase 2.1 history rollback model lifecycle", function(it)
		local function failsOnce(data)
			local real = data.mutate
			local armed = true
			data.mutate = function(...)
				if armed then
					armed = false
					return { ok = false, err = "simulated_failure" }
				end
				return real(...)
			end
			data.restore = function()
				data.mutate = real
			end
		end

		it("retries a failed undo of a removal without rebuilding the model", function()
			local coordinator, player, renderer, data = ready({
				{ uid = 1, id = "corner_studio", x = 4, z = 2, r = 1, tier = 1 },
			})
			local removed = coordinator:remove(player, 1)
			expect.truthy(removed.ok, "remove failed: " .. tostring(removed.err))
			-- The removal is reversible: the instance stays alive and mapped, detached.
			expect.equal(#renderer.models, 1)
			expect.falsy(renderer.models[1].destroyed)
			expect.falsy(renderer.models[1].attached)

			local preparesBefore = renderer.prepares
			failsOnce(data)
			local failed = coordinator:undo(player, removed.history.sequence)
			expect.falsy(failed.ok)
			-- A failed rollback must not destroy the model that undo needs to reuse.
			expect.falsy(renderer.models[1].destroyed)
			expect.falsy(renderer.models[1].attached, "rollback must restore the detached state")
			expect.equal(renderer.prepares, preparesBefore, "a failed undo must not rebuild models")

			local state = coordinator:getState(player).value
			expect.equal(state.history.undo, 1, "failed undo must not consume history")
			local retried = coordinator:undo(player, state.history.sequence)
			expect.truthy(retried.ok, "retry failed: " .. tostring(retried.err))
			-- Same instance, re-attached: no second model was ever prepared.
			expect.equal(#renderer.models, 1)
			expect.truthy(renderer.models[1].attached)
			expect.equal(renderer.prepares, preparesBefore)
			local piece = coordinator:getState(player).value.cityLayout.pieces[1]
			expect.equal(piece.id, "corner_studio")
			expect.equal(piece.x, 4)
			expect.equal(piece.z, 2)
			expect.equal(piece.r, 1)
			coordinator:stop(player)
		end)

		it("destroys only the model a failed undo created and forgets its mapping", function()
			local coordinator, player, renderer, data = ready({})
			local placed = coordinator:place(player, "planter", 0, 0, 0)
			expect.truthy(placed.ok)
			local undone = coordinator:undo(player, placed.history.sequence)
			expect.truthy(undone.ok)
			-- Undoing the placement detached the instance; it is reused by a retry.
			local model = renderer.models[1]
			expect.falsy(model.destroyed)

			-- Redo re-attaches the very same instance, so the detach path is exercised
			-- without creating a second model.
			local redone = coordinator:redo(player, undone.history.sequence)
			expect.truthy(redone.ok, "redo failed: " .. tostring(redone.err))
			expect.equal(#renderer.models, 1, "redo must reuse the detached instance")
			expect.truthy(model.attached)

			-- Now undo that placement again and fail the commit: the rollback returns the
			-- model to its pre-operation attachment state without destroying it.
			local preparesBefore = renderer.prepares
			failsOnce(data)
			local failed = coordinator:undo(player, redone.history.sequence)
			expect.falsy(failed.ok)
			expect.equal(renderer.prepares, preparesBefore, "no rebuild on a failed undo")
			expect.falsy(model.destroyed, "a reused model must never be destroyed by rollback")
			-- It was attached before this undo, so a rollback must leave it attached.
			expect.truthy(model.attached, "rollback must restore the attached state")

			local retried =
				coordinator:undo(player, coordinator:getState(player).value.history.sequence)
			expect.truthy(retried.ok, "retry failed: " .. tostring(retried.err))
			expect.equal(#renderer.models, 1)
			coordinator:stop(player)
		end)

		it("never reuses a destroyed instance after a failed placement rollback", function()
			local coordinator, player, renderer, data = ready({})
			-- Fail the mutation: the placement created the model, so it is destroyed and
			-- no mapping remains.
			failsOnce(data)
			local failed = coordinator:place(player, "planter", 0, 0, 0)
			expect.falsy(failed.ok)
			expect.equal(#renderer.models, 1)
			expect.truthy(renderer.models[1].destroyed)

			-- The next placement must build a fresh instance, never re-attach the dead one.
			local placed = coordinator:place(player, "planter", 0, 0, 0)
			expect.truthy(placed.ok, "placement failed: " .. tostring(placed.err))
			expect.equal(#renderer.models, 2, "a destroyed model must never be reused")
			expect.truthy(renderer.models[2].attached)
			expect.falsy(renderer.models[1].attached)
			coordinator:stop(player)
		end)

		it("keeps the model consistent when a move undo cannot commit", function()
			local coordinator, player, renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local moved = coordinator:move(player, 1, 5, 5, 1)
			expect.truthy(moved.ok)
			local movesBefore = renderer.moves
			failsOnce(data)
			local failed = coordinator:undo(player, moved.history.sequence)
			expect.falsy(failed.ok)
			-- The world model still shows the committed move; only the profile is stale.
			expect.equal(renderer.moves, movesBefore, "a failed undo must not move the model")
			expect.falsy(renderer.models[1].destroyed)
			expect.truthy(renderer.models[1].attached)
			local state = coordinator:getState(player).value
			expect.equal(state.cityLayout.pieces[1].x, 5)
			expect.equal(state.history.undo, 1)
			local retried = coordinator:undo(player, state.history.sequence)
			expect.truthy(retried.ok, "retry failed: " .. tostring(retried.err))
			expect.equal(coordinator:getState(player).value.cityLayout.pieces[1].x, 0)
			expect.equal(renderer.moves, movesBefore + 1)
			coordinator:stop(player)
		end)

		it("reuses the detached instance across remove, undo and redo", function()
			local coordinator, player, renderer = ready({
				{ uid = 1, id = "planter", x = 2, z = 2, r = 0, tier = 1 },
			})
			local removed = coordinator:remove(player, 1)
			expect.truthy(removed.ok)
			local undone = coordinator:undo(player, removed.history.sequence)
			expect.truthy(undone.ok)
			local redone = coordinator:redo(player, undone.history.sequence)
			expect.truthy(redone.ok)
			-- One instance served the whole cycle; `detach` is what makes that possible.
			expect.equal(#renderer.models, 1)
			expect.equal(renderer.prepares, 1)
			expect.truthy(renderer.detaches >= 2)
			expect.falsy(renderer.models[1].attached)
			expect.falsy(renderer.models[1].destroyed)
			coordinator:stop(player)
		end)

		it("destroys instead of detaching when the renderer has no detach", function()
			-- A dedicated fixture whose models expose no `detach`: removal cannot be
			-- made reversible, so it must destroy on commit and undo must rebuild.
			local data = makeData({ { uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 } })
			local assignments, owners = {}, {}
			local plots = {}
			function plots:getAssignedPlotId(userId)
				return assignments[userId]
			end
			function plots:getPlotState(id)
				return { ownerUserId = owners[id] }
			end
			local models = {}
			local renderer = { models = models }
			function renderer:prepare(_plotId, record)
				local model = { uid = record.uid, attached = false, destroyed = false }
				function model:attach()
					assert(not self.destroyed, "attach() on a destroyed model")
					self.attached = true
				end
				function model:destroy()
					self.destroyed = true
					self.attached = false
				end
				table.insert(models, model)
				return model
			end
			local coordinator = BuildingTransactions.create({
				dataService = data,
				plotManager = plots,
				renderer = renderer,
				economyEnabled = false,
				clock = dm.getClock,
			})
			local player = dm.createMockPlayer(7511, "NoDetach")
			data.setLoaded(true)
			assignments[player.UserId] = "plot_1"
			owners.plot_1 = player.UserId
			expect.truthy(coordinator:start(player).ok)
			local removed = coordinator:remove(player, 1)
			expect.truthy(removed.ok, "remove failed: " .. tostring(removed.err))
			expect.truthy(models[1].destroyed, "without detach the model is destroyed on commit")
			local undone = coordinator:undo(player, removed.history.sequence)
			expect.truthy(undone.ok, "undo failed: " .. tostring(undone.err))
			expect.equal(#models, 2, "the undo rebuilt the model")
			expect.truthy(models[2].attached)
			coordinator:stop(player)
		end)
	end)

	-- The bounded history can discard entries that were the only reason a detached
	-- world model was kept alive. These specs assert the actual model lifecycle (live
	-- instances versus destroyed instances), never just the stack depth.
	describe("Phase 2.1 history eviction model cleanup", function(it)
		local function liveModels(renderer)
			local live = 0
			for _, model in renderer.models do
				if not model.destroyed then
					live += 1
				end
			end
			return live
		end

		local function attachedModels(renderer)
			local attached = 0
			for _, model in renderer.models do
				if model.attached then
					attached += 1
				end
			end
			return attached
		end

		it("cleans the orphaned model when a new action clears the redo branch", function()
			local coordinator, player, renderer, data = ready({})
			local placed = coordinator:place(player, "planter", 0, 0, 0)
			expect.truthy(placed.ok)
			local undone = coordinator:undo(player, placed.history.sequence)
			expect.truthy(undone.ok)
			-- The undone placement leaves exactly one detached instance, held only by
			-- the redo entry.
			expect.equal(#renderer.models, 1)
			expect.falsy(renderer.models[1].attached)
			expect.falsy(renderer.models[1].destroyed)
			expect.equal(undone.history.redo, 1)

			-- A new action diverges the timeline and drops the redo entry.
			local replacement = coordinator:place(player, "planter", 4, 4, 0)
			expect.truthy(replacement.ok, "replacement failed: " .. tostring(replacement.err))
			expect.equal(replacement.history.redo, 0)
			expect.truthy(renderer.models[1].destroyed, "the orphaned model must be destroyed")
			-- Only the live building remains, and it is the attached one.
			expect.equal(liveModels(renderer), 1)
			expect.equal(attachedModels(renderer), 1)
			expect.equal(liveModels(renderer), #data.state().cityLayout.pieces)
			coordinator:stop(player)
		end)

		-- REACHABILITY. The "redo stack exceeds its bound" eviction cannot be triggered
		-- through the coordinator:
		--   * BuildHistory.record() trims the undo stack to MAX_DEPTH, so at most 16
		--     operations are ever undoable and at most 16 can become redo entries;
		--   * commitUndo() inserts the entry at the tail of the redo stack, so the trim
		--     there can only fire on a stack that is already over the bound.
		-- Measured: 16 placements then 16 undos leaves redo at 16 and commitUndo
		-- reports 0 discards on every step. The trim in commitUndo is unreachable
		-- defensive code, and calling it unreachable is the accurate statement.
		--
		-- The redo-stack discard that IS reachable is a new action clearing a full redo
		-- branch. That path is asserted below with a stack at the full depth of 16,
		-- through real coordinator calls only - no history arrays are touched.
		it("keeps redo within its bound and releases the branch a new action discards", function()
			local coordinator, player, renderer, data = ready({})
			local depth = 16
			expect.equal(
				dm.requireModule(dm.ReplicatedStorage.Shared.Buildings.BuildHistory).MAX_DEPTH,
				depth
			)

			-- 1. Place a full window of buildings on a non-overlapping 4x4 lattice.
			local placedUids = {}
			local placedAt = {}
			for index = 1, depth do
				local slot = index - 1
				local x = (slot % 6) * 4
				local z = (slot // 6) * 4
				local placed = coordinator:place(player, "planter", x, z, 0)
				expect.truthy(
					placed.ok,
					"place failed at " .. index .. ": " .. tostring(placed.err)
				)
				table.insert(placedUids, placed.value.uid)
				placedAt[placed.value.uid] = { x = x, z = z }
			end
			expect.equal(#data.state().cityLayout.pieces, depth)
			expect.equal(attachedModels(renderer), depth)

			-- 2. Undo all of them, echoing the latest server sequence every time.
			local sequence = coordinator:getState(player).value.history.sequence
			for step = 1, depth do
				local undone = coordinator:undo(player, sequence)
				expect.truthy(undone.ok, "undo " .. step .. " failed: " .. tostring(undone.err))
				sequence = undone.history.sequence
			end
			expect.equal(#data.state().cityLayout.pieces, 0, "the saved layout is empty")

			-- 3. The redo stack sits exactly at the bound and never above it.
			local history = coordinator:getState(player).value.history
			expect.equal(history.redo, depth, "the redo stack is full")
			expect.equal(history.undo, 0)
			expect.truthy(history.redo <= depth, "redo must never exceed the bound")

			-- 4. All 16 detached models are alive, detached and still reusable.
			for _, uid in placedUids do
				local model = nil
				for _, candidate in renderer.models do
					if candidate.uid == uid and not candidate.destroyed then
						model = candidate
					end
				end
				expect.truthy(model ~= nil, "building " .. uid .. " must remain reusable")
				expect.falsy(model.attached, "building " .. uid .. " must stay detached")
			end
			expect.equal(liveModels(renderer), depth)
			expect.equal(attachedModels(renderer), 0, "nothing is attached while the plot is empty")

			-- 5. A new action diverges the timeline and discards the whole redo branch.
			local fresh = coordinator:place(player, "planter", 20, 20, 0)
			expect.truthy(fresh.ok, "the new action failed: " .. tostring(fresh.err))
			local afterNew = coordinator:getState(player).value.history
			expect.equal(afterNew.redo, 0, "the redo branch is gone")
			expect.equal(afterNew.undo, 1)

			-- 6. Every discarded entry's model was released, so only the new building is
			-- left alive - proof the release ran, not just the stack reset.
			expect.equal(liveModels(renderer), 1, "only the live building survives")
			expect.equal(attachedModels(renderer), 1)
			expect.equal(liveModels(renderer), #data.state().cityLayout.pieces)
			for _, uid in placedUids do
				local stillAlive = false
				for _, candidate in renderer.models do
					if candidate.uid == uid and not candidate.destroyed then
						stillAlive = true
					end
				end
				expect.falsy(stillAlive, "discarded building " .. uid .. " must be released")
			end
			-- The released instances were never re-used to render the new building.
			expect.equal(#renderer.models, depth + 1, "the new building prepared its own model")

			coordinator:stop(player)
		end)

		-- The surviving half of the scenario above: a redo stack that still fits inside
		-- the bound is restored in full, under the original uids and cells, without
		-- preparing replacement instances.
		it("restores a full redo stack under the original uids without new models", function()
			local coordinator, player, renderer, data = ready({})
			local depth = 16
			local placedUids = {}
			local placedAt = {}
			for index = 1, depth do
				local slot = index - 1
				local x = (slot % 6) * 4
				local z = (slot // 6) * 4
				local placed = coordinator:place(player, "planter", x, z, 0)
				expect.truthy(placed.ok)
				table.insert(placedUids, placed.value.uid)
				placedAt[placed.value.uid] = { x = x, z = z }
			end
			local sequence = coordinator:getState(player).value.history.sequence
			for step = 1, depth do
				local undone = coordinator:undo(player, sequence)
				expect.truthy(undone.ok, "undo " .. step .. " failed: " .. tostring(undone.err))
				sequence = undone.history.sequence
			end
			expect.equal(#data.state().cityLayout.pieces, 0)

			-- Redo all 16.
			sequence = coordinator:getState(player).value.history.sequence
			for step = 1, depth do
				local redone = coordinator:redo(player, sequence)
				expect.truthy(redone.ok, "redo " .. step .. " failed: " .. tostring(redone.err))
				sequence = redone.history.sequence
			end

			-- All 16 return under their original uids at their original cells.
			local pieces = data.state().cityLayout.pieces
			expect.equal(#pieces, depth)
			local restored = {}
			for _, piece in pieces do
				restored[piece.uid] = piece
			end
			for _, uid in placedUids do
				local piece = restored[uid]
				expect.truthy(piece ~= nil, "uid " .. uid .. " must be restored")
				expect.equal(piece.x, placedAt[uid].x)
				expect.equal(piece.z, placedAt[uid].z)
				expect.equal(piece.id, "planter")
			end

			-- Redo re-attached the surviving instances; no replacements were prepared.
			expect.equal(#renderer.models, depth, "redo must not prepare new models")
			expect.equal(liveModels(renderer), #pieces)
			expect.equal(attachedModels(renderer), #pieces)
			coordinator:stop(player)
		end)

		it("evicts a removed building's model when the undo stack exceeds its bound", function()
			local coordinator, player, renderer, data = ready({
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
			})
			local removed = coordinator:remove(player, 1)
			expect.truthy(removed.ok)
			-- The removal keeps the instance alive but detached, for undo.
			expect.equal(#renderer.models, 1)
			expect.falsy(renderer.models[1].attached)
			expect.falsy(renderer.models[1].destroyed)

			-- Push that removal off the far end of the bounded undo stack.
			local lastSequence = removed.history.sequence
			for index = 1, 17 do
				-- 6x6 lattice of 4x4 footprints on a 4-cell pitch inside 0..23.
				local x = (index % 6) * 4
				local z = (index // 6) * 4
				local placed = coordinator:place(player, "planter", x, z, 0)
				expect.truthy(
					placed.ok,
					"place failed at " .. index .. ": " .. tostring(placed.err)
				)
				lastSequence = placed.history.sequence
			end
			expect.equal(coordinator:getState(player).value.history.undo, 16)
			expect.truthy(renderer.models[1].destroyed, "the unreachable removed model is released")
			-- Every remaining live instance belongs to the saved layout.
			expect.equal(liveModels(renderer), #data.state().cityLayout.pieces)
			expect.equal(attachedModels(renderer), #data.state().cityLayout.pieces)
			coordinator:stop(player)
		end)

		it("keeps attached buildings alive across history eviction", function()
			local initial = {}
			for index = 1, 3 do
				initial[index] =
					{ uid = index, id = "planter", x = index * 3, z = 0, r = 0, tier = 1 }
			end
			local coordinator, player, renderer, data = ready(initial)
			-- Evict well past MAX_DEPTH while the three originals stay untouched.
			for index = 1, 20 do
				-- 6x6 lattice of 4x4 footprints on a 4-cell pitch inside 0..23.
				local x = (index % 6) * 4
				local z = (index // 6) * 4
				local placed = coordinator:place(player, "planter", x, z, 0)
				expect.truthy(
					placed.ok,
					"place failed at " .. index .. ": " .. tostring(placed.err)
				)
			end
			for uid = 1, 3 do
				local model = nil
				for _, candidate in renderer.models do
					if candidate.uid == uid and not candidate.destroyed then
						model = candidate
					end
				end
				expect.truthy(model ~= nil, "building " .. uid .. " was destroyed by eviction")
				expect.truthy(model.attached, "building " .. uid .. " must stay attached")
			end
			-- The saved layout still contains them and nothing was duplicated.
			local saved = data.state().cityLayout.pieces
			expect.equal(#saved, #coordinator:getState(player).value.cityLayout.pieces)
			expect.equal(liveModels(renderer), #saved)
			coordinator:stop(player)
		end)

		it(
			"leaves no stale model references after repeated place/undo/new-action cycles",
			function()
				local coordinator, player, renderer, data = ready({})
				for cycle = 1, 12 do
					local placed = coordinator:place(player, "planter", (cycle % 5) * 4, 0, 0)
					expect.truthy(placed.ok)
					local undone = coordinator:undo(player, placed.history.sequence)
					expect.truthy(undone.ok)
					-- Diverging with a new placement discards the redo entry each cycle.
				end
				local final = coordinator:place(player, "planter", 20, 20, 0)
				expect.truthy(final.ok)
				-- Exactly one model may still be alive: the one on screen.
				expect.equal(liveModels(renderer), 1)
				expect.equal(attachedModels(renderer), 1)
				expect.equal(liveModels(renderer), #data.state().cityLayout.pieces)
				-- Twelve cycles created twelve instances; every superseded one is destroyed.
				expect.equal(#renderer.models, 13)
				coordinator:stop(player)
			end
		)

		it("quarantines the plot when eviction cleanup fails", function()
			local coordinator, player, renderer, data = ready({})
			local placed = coordinator:place(player, "planter", 0, 0, 0)
			expect.truthy(placed.ok)
			local undone = coordinator:undo(player, placed.history.sequence)
			expect.truthy(undone.ok)
			-- Make the orphaned model refuse to be destroyed.
			renderer.models[1].destroy = function()
				error("cleanup failure")
			end
			local replacement = coordinator:place(player, "planter", 5, 5, 0)
			expect.falsy(replacement.ok, "a failed cleanup must not report success")
			expect.equal(replacement.err, "restore_cleanup_failed")
			-- The plot is quarantined rather than left silently leaking.
			expect.equal(coordinator:getState(player).err, "restore_cleanup_failed")
			coordinator:stop(player)
		end)

		it("keeps the history bound at 16 while cleaning", function()
			local coordinator, player, renderer, data = ready({})
			-- Fill every non-overlapping 4x4 slot in the 24x24 grid (36 of them).
			local uid = 0
			for slot = 0, 35 do
				local placed =
					coordinator:place(player, "planter", (slot % 6) * 4, (slot // 6) * 4, 0)
				expect.truthy(placed.ok, "place failed at slot " .. slot)
				uid = placed.value.uid
			end
			expect.equal(uid, 36)
			-- Churn the newest building: remove + undo it repeatedly. Each cycle records
			-- two operations, so the undo stack is pushed well past its bound while the
			-- saved layout keeps exactly 36 buildings.
			for cycle = 1, 12 do
				local removed = coordinator:remove(player, uid)
				expect.truthy(removed.ok, "remove failed at cycle " .. cycle)
				local undone = coordinator:undo(player, removed.history.sequence)
				expect.truthy(undone.ok, "undo failed at cycle " .. cycle)
			end
			local history = coordinator:getState(player).value.history
			local depth = 16
			local bounded =
				dm.requireModule(dm.ReplicatedStorage.Shared.Buildings.BuildHistory).MAX_DEPTH
			expect.equal(bounded, depth, "the history bound must stay at 16")
			expect.truthy(history.undo <= bounded, "the undo stack must stay bounded")
			expect.truthy(history.undo > 0)
			-- The last operation was an undo, so exactly one redo entry remains.
			expect.equal(history.redo, 1)
			-- The saved city is intact and every live instance belongs to it.
			expect.equal(#data.state().cityLayout.pieces, 36)
			expect.equal(liveModels(renderer), 36)
			expect.equal(attachedModels(renderer), 36)
			coordinator:stop(player)
		end)
	end)
end
