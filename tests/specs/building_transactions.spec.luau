--!nonstrict
return function(dm, describe, expect)
	local Server = dm.ServerScriptService.Server
	local DataService = dm.requireModule(Server.Services.DataService)
	local BuildingTransactions = dm.requireModule(Server.Services.BuildingTransactions)

	local function fixtures()
		local assignments = {}
		local owners = {}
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

		local renderer = { models = {}, failAttach = false, failPrepare = false }
		function renderer:prepare(plotId, record)
			if self.failPrepare then
				error("test prepare failure")
			end
			local model = { plotId = plotId, uid = record.uid, attached = false, destroyed = false }
			-- Mirrors a real Instance: a destroyed model can never be parented again, so
			-- any code path that reuses a destroyed instance fails loudly here.
			function model:attach()
				assert(not self.destroyed, "attach() on a destroyed model")
				if renderer.failAttach then
					error("test attach failure")
				end
				self.attached = true
			end
			function model:destroy()
				self.attached = false
				self.destroyed = true
			end
			table.insert(self.models, model)
			return model
		end
		local data = {
			isLoaded = DataService.isLoaded,
			getSnapshot = DataService.getSnapshot,
			mutate = DataService.mutate,
		}
		local coordinator = BuildingTransactions.create({
			dataService = data,
			plotManager = plotManager,
			renderer = renderer,
			economyEnabled = false,
			clock = dm.getClock,
		})
		return coordinator, plotManager, renderer, data, owners
	end

	describe("Building transactions", function(it)
		DataService:Init()
		DataService:Start()

		it("commits unique records, removes only owned records and restores on rejoin", function()
			local manager, plots, renderer = fixtures()
			local alice = dm.createMockPlayer(7101, "BuildingAlice")
			local bob = dm.createMockPlayer(7102, "BuildingBob")
			DataService:OnPlayerAdded(alice)
			DataService:OnPlayerAdded(bob)
			DataService.mutate(alice, function(draft)
				draft.wallet.cash = 789
				draft.progression.level = 7
				draft.progression.unlockedBlueprints.urban_workshop = true
				draft.garage.ownedVehicles.sedan = { vehicleId = "sedan", acquiredAt = 123 }
				draft.plotPreferences.defaultAccessMode = "PRIVATE"
				draft.plotPreferences.preferredPlotIndex = 4
				draft.settings.musicMuted = true
				draft.processedReceipts = { "receipt_1" }
			end)
			plots:assign(alice, "plot_1")
			plots:assign(bob, "plot_2")
			expect.truthy(manager:start(alice).ok)
			expect.truthy(manager:start(bob).ok)
			local one = manager:place(alice, "courtyard_home", 0, 0, 0)
			local two = manager:place(alice, "planter", 5, 0, 0)
			expect.truthy(one.ok)
			expect.truthy(two.ok)
			expect.equal(one.value.uid, 1)
			expect.equal(two.value.uid, 2)
			expect.falsy(manager:remove(bob, 2).ok)
			expect.equal(#DataService.getSnapshot(alice).cityLayout.pieces, 2)
			expect.equal(#DataService.getSnapshot(bob).cityLayout.pieces, 0)
			expect.truthy(manager:remove(alice, 1).ok)
			expect.equal(#DataService.getSnapshot(alice).cityLayout.pieces, 1)
			manager:stop(alice)
			manager:stop(bob)
			DataService:OnPlayerRemoving(alice)
			DataService:OnPlayerRemoving(bob)
			local saved = dm.dataStores.MCT_PlayerProfiles_v1.Player_7101.Data.Data
			expect.equal(saved.processedReceipts[1], "receipt_1")
			alice:Destroy()
			bob:Destroy()

			local again = dm.createMockPlayer(7101, "BuildingAlice")
			DataService:OnPlayerAdded(again)
			plots:assign(again, "plot_1")
			expect.truthy(manager:start(again).ok)
			local snapshot = DataService.getSnapshot(again)
			expect.equal(snapshot.wallet.cash, 789)
			expect.equal(snapshot.progression.level, 7)
			expect.truthy(snapshot.progression.unlockedBlueprints.urban_workshop)
			expect.equal(snapshot.garage.ownedVehicles.sedan.vehicleId, "sedan")
			expect.equal(snapshot.plotPreferences.defaultAccessMode, "PRIVATE")
			expect.equal(snapshot.plotPreferences.preferredPlotIndex, 4)
			expect.truthy(snapshot.settings.musicMuted)
			expect.equal(#snapshot.cityLayout.pieces, 1)
			expect.equal(snapshot.cityLayout.pieces[1].uid, 2)
			expect.equal(renderer.models[#renderer.models].uid, 2)
			expect.truthy(renderer.models[#renderer.models].attached)
			local three = manager:place(again, "planter", 6, 0, 0)
			expect.equal(three.value.uid, 3)
			manager:stop(again)
			DataService:OnPlayerRemoving(again)
			again:Destroy()
		end)

		it(
			"rejects unauthorized ownership and rolls back failed preparation, attachment or mutation",
			function()
				local manager, plots, renderer, data, owners = fixtures()
				local alice = dm.createMockPlayer(7111, "BuildingRollback")
				DataService:OnPlayerAdded(alice)
				plots:assign(alice, "plot_1")
				expect.truthy(manager:start(alice).ok)
				owners.plot_1 = 9999
				expect.equal(manager:place(alice, "planter", 0, 0, 0).err, "no_owned_plot")
				owners.plot_1 = alice.UserId
				renderer.failPrepare = true
				expect.equal(manager:place(alice, "planter", 0, 0, 0).err, "render_failed")
				renderer.failPrepare = false
				renderer.failAttach = true
				expect.equal(manager:place(alice, "planter", 0, 0, 0).err, "mutation_failed")
				expect.truthy(renderer.models[#renderer.models].destroyed)
				renderer.failAttach = false
				data.mutate = function()
					return { ok = false, err = "injected_failure" }
				end
				expect.equal(manager:place(alice, "planter", 0, 0, 0).err, "mutation_failed")
				expect.truthy(renderer.models[#renderer.models].destroyed)
				expect.equal(#DataService.getSnapshot(alice).cityLayout.pieces, 0)
				expect.equal(DataService.getSnapshot(alice).cityLayout.nextUid, 1)
				data.mutate = DataService.mutate
				expect.truthy(manager:place(alice, "planter", 0, 0, 0).ok)
				data.mutate = function()
					return { ok = false, err = "injected_failure" }
				end
				expect.equal(manager:remove(alice, 1).err, "mutation_failed")
				expect.equal(#DataService.getSnapshot(alice).cityLayout.pieces, 1)
				expect.truthy(renderer.models[#renderer.models].attached)
				manager:stop(alice)
				DataService:OnPlayerRemoving(alice)
				alice:Destroy()
			end
		)

		it(
			"fails closed for locked blueprints, invalid saved layouts and enabled economy",
			function()
				local manager, plots, renderer, data = fixtures()
				local alice = dm.createMockPlayer(7121, "BuildingLocked")
				DataService:OnPlayerAdded(alice)
				plots:assign(alice, "plot_1")
				expect.truthy(manager:start(alice).ok)
				expect.equal(manager:place(alice, "urban_workshop", 0, 0, 0).err, "locked")
				expect.equal(manager:place(alice, "fake", 0, 0, 0).err, "unknown_blueprint")
				manager:stop(alice)
				local economyManager = BuildingTransactions.create({
					dataService = data,
					plotManager = plots,
					renderer = renderer,
					economyEnabled = true,
				})
				expect.truthy(economyManager:start(alice).ok)
				expect.equal(
					economyManager:place(alice, "planter", 0, 0, 0).err,
					"economy_unavailable"
				)
				economyManager:stop(alice)
				DataService.mutate(alice, function(draft)
					draft.cityLayout.pieces =
						{ { uid = 1, id = "unknown_legacy", x = 0, z = 0, r = 0, tier = 1 } }
					draft.cityLayout.nextUid = 2
				end)
				expect.equal(manager:start(alice).err, "invalid_saved_layout")
				expect.equal(
					DataService.getSnapshot(alice).cityLayout.pieces[1].id,
					"unknown_legacy"
				)
				DataService:OnPlayerRemoving(alice)
				alice:Destroy()
			end
		)
		it(
			"retries transient failures with a cooldown, preserves records and never duplicates models",
			function()
				local manager, plots, renderer = fixtures()
				local player = dm.createMockPlayer(7131, "RetryOwner")
				DataService:OnPlayerAdded(player)
				plots:assign(player, "plot_1")
				DataService.mutate(player, function(draft)
					draft.cityLayout.pieces = {
						{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
						{ uid = 2, id = "planter", x = 1, z = 0, r = 0, tier = 1 },
					}
					draft.cityLayout.nextUid = 3
				end)
				renderer.failAttach = true
				expect.equal(manager:start(player).err, "restore_failed")
				expect.equal(#renderer.models, 2)
				for _, model in renderer.models do
					expect.truthy(model.destroyed)
				end
				expect.equal(manager:getState(player).err, "restore_retry_later")
				expect.equal(#renderer.models, 2)
				dm.advanceClock(2)
				renderer.failAttach = false
				expect.truthy(manager:getState(player).ok)
				expect.equal(#renderer.models, 4)
				for _ = 1, 5 do
					expect.truthy(manager:getState(player).ok)
				end
				expect.equal(#renderer.models, 4)
				expect.equal(#DataService.getSnapshot(player).cityLayout.pieces, 2)
				manager:stop(player)
				DataService:OnPlayerRemoving(player)
				player:Destroy()
			end
		)

		it("cleans previously prepared models if a later render preparation fails", function()
			local manager, plots, renderer = fixtures()
			local player = dm.createMockPlayer(7136, "PartialPrepare")
			DataService:OnPlayerAdded(player)
			plots:assign(player, "plot_1")
			DataService.mutate(player, function(draft)
				draft.cityLayout.pieces = {
					{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
					{ uid = 2, id = "planter", x = 1, z = 0, r = 0, tier = 1 },
				}
				draft.cityLayout.nextUid = 3
			end)
			local original = renderer.prepare
			renderer.prepare = function(self, plotId, record)
				if record.uid == 2 then
					error("later preparation failed")
				end
				return original(self, plotId, record)
			end
			expect.equal(manager:start(player).err, "restore_failed")
			expect.equal(#renderer.models, 1)
			expect.truthy(renderer.models[1].destroyed)
			expect.equal(#DataService.getSnapshot(player).cityLayout.pieces, 2)
			manager:stop(player)
			DataService:OnPlayerRemoving(player)
			player:Destroy()
		end)

		it("bounds repeated transient failures and refuses unsafe cleanup retries", function()
			local manager, plots, renderer = fixtures()
			local player = dm.createMockPlayer(7132, "RetryLimit")
			DataService:OnPlayerAdded(player)
			plots:assign(player, "plot_1")
			DataService.mutate(player, function(draft)
				draft.cityLayout.pieces =
					{ { uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 } }
				draft.cityLayout.nextUid = 2
			end)
			renderer.failPrepare = true
			for _ = 1, 3 do
				expect.equal(manager:getState(player).err, "restore_failed")
				dm.advanceClock(2)
			end
			renderer.failPrepare = false
			expect.equal(manager:getState(player).err, "restore_retry_exhausted")
			expect.equal(#renderer.models, 0)
			manager:stop(player)
			local original = renderer.prepare
			renderer.prepare = function(self, plotId, record)
				local model = original(self, plotId, record)
				model.attach = function()
					error("attach failure")
				end
				model.destroy = function()
					error("cleanup failure")
				end
				return model
			end
			expect.equal(manager:getState(player).err, "restore_cleanup_failed")
			dm.advanceClock(2)
			expect.equal(manager:getState(player).err, "restore_cleanup_failed")
			expect.equal(#renderer.models, 1)
			manager:stop(player)
			local other = dm.createMockPlayer(7137, "QuarantinedPlotOwner")
			DataService:OnPlayerAdded(other)
			plots:assign(other, "plot_1")
			expect.equal(manager:getState(other).err, "restore_cleanup_failed")
			expect.equal(#renderer.models, 1)
			DataService:OnPlayerRemoving(other)
			other:Destroy()
			DataService:OnPlayerRemoving(player)
			player:Destroy()
		end)

		it(
			"serializes concurrent restores, placement and removal and cleans up on release",
			function()
				local manager, plots, renderer = fixtures()
				local player = dm.createMockPlayer(7133, "ConcurrentRestore")
				DataService:OnPlayerAdded(player)
				plots:assign(player, "plot_1")
				DataService.mutate(player, function(draft)
					draft.cityLayout.pieces =
						{ { uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 } }
					draft.cityLayout.nextUid = 2
				end)
				local original = renderer.prepare
				renderer.prepare = function(self, plotId, record)
					local model = original(self, plotId, record)
					coroutine.yield()
					return model
				end
				local thread = coroutine.create(function()
					return manager:getState(player)
				end)
				expect.truthy(coroutine.resume(thread))
				expect.equal(manager:getState(player).err, "busy")
				expect.equal(manager:start(player).err, "busy")
				expect.equal(manager:place(player, "planter", 1, 0, 0).err, "busy")
				expect.equal(manager:remove(player, 1).err, "busy")
				local ok, result = coroutine.resume(thread)
				expect.truthy(ok)
				expect.truthy(result.ok)
				expect.equal(#renderer.models, 1)
				expect.truthy(manager:getState(player).ok)
				expect.equal(#renderer.models, 1)
				manager:stop(player)
				local second = coroutine.create(function()
					return manager:getState(player)
				end)
				expect.truthy(coroutine.resume(second))
				manager:stop(player)
				local resumed, failure = coroutine.resume(second)
				expect.truthy(resumed)
				expect.equal(failure.err, "restore_failed")
				expect.truthy(renderer.models[2].destroyed)
				expect.equal(#DataService.getSnapshot(player).cityLayout.pieces, 1)
				DataService:OnPlayerRemoving(player)
				player:Destroy()
			end
		)

		it(
			"refuses unauthorized or unloaded restoration and caches invalid data without changing it",
			function()
				local manager, plots, renderer, data, owners = fixtures()
				local owner = dm.createMockPlayer(7134, "RestoreOwner")
				local intruder = dm.createMockPlayer(7135, "RestoreIntruder")
				DataService:OnPlayerAdded(owner)
				plots:assign(owner, "plot_1")
				expect.equal(manager:getState(intruder).err, "profile_not_loaded")
				DataService:OnPlayerAdded(intruder)
				plots:assign(intruder, "plot_1")
				owners.plot_1 = owner.UserId
				expect.equal(manager:getState(intruder).err, "no_owned_plot")
				expect.equal(#renderer.models, 0)
				DataService.mutate(owner, function(draft)
					draft.cityLayout.pieces =
						{ { uid = 1, id = "unknown_legacy", x = 0, z = 0, r = 0, tier = 1 } }
					draft.cityLayout.nextUid = 2
				end)
				local count, original = 0, data.getSnapshot
				data.getSnapshot = function(player)
					count += 1
					return original(player)
				end
				expect.equal(manager:start(owner).err, "invalid_saved_layout")
				for _ = 1, 5 do
					expect.equal(manager:getState(owner).err, "invalid_saved_layout")
				end
				expect.equal(count, 1)
				expect.equal(#renderer.models, 0)
				expect.equal(
					DataService.getSnapshot(owner).cityLayout.pieces[1].id,
					"unknown_legacy"
				)
				expect.equal(DataService.getSnapshot(owner).cityLayout.nextUid, 2)
				manager:stop(owner)
				DataService:OnPlayerRemoving(owner)
				DataService:OnPlayerRemoving(intruder)
				owner:Destroy()
				intruder:Destroy()
			end
		)
		it("quarantines a plot if placement or removal cleanup fails", function()
			local manager, plots, renderer, data = fixtures()
			local player = dm.createMockPlayer(7138, "FailedCleanup")
			DataService:OnPlayerAdded(player)
			plots:assign(player, "plot_1")
			expect.truthy(manager:start(player).ok)
			local original = renderer.prepare
			renderer.prepare = function(self, plotId, record)
				local model = original(self, plotId, record)
				model.destroy = function()
					error("cleanup failure")
				end
				return model
			end
			data.mutate = function()
				return { ok = false }
			end
			expect.equal(manager:place(player, "planter", 0, 0, 0).err, "restore_cleanup_failed")
			expect.equal(#DataService.getSnapshot(player).cityLayout.pieces, 0)
			expect.equal(manager:getState(player).err, "restore_cleanup_failed")
			expect.equal(manager:place(player, "planter", 0, 0, 0).err, "restore_cleanup_failed")
			manager:stop(player)
			DataService:OnPlayerRemoving(player)
			player:Destroy()

			local manager2, plots2, renderer2 = fixtures()
			local player2 = dm.createMockPlayer(7139, "FailedRemovalCleanup")
			DataService:OnPlayerAdded(player2)
			plots2:assign(player2, "plot_2")
			expect.truthy(manager2:start(player2).ok)
			expect.truthy(manager2:place(player2, "planter", 0, 0, 0).ok)
			renderer2.models[1].destroy = function()
				error("cleanup failure")
			end
			expect.equal(manager2:remove(player2, 1).err, "restore_cleanup_failed")
			expect.equal(#DataService.getSnapshot(player2).cityLayout.pieces, 0)
			expect.equal(manager2:getState(player2).err, "restore_cleanup_failed")
			manager2:stop(player2)
			DataService:OnPlayerRemoving(player2)
			player2:Destroy()
		end)
	end)
end
