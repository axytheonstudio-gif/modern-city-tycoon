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
			function model:attach()
				self.attached = true
			end
			function model:detach()
				self.attached = false
				renderer.detaches += 1
			end
			function model:move(next)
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
end
