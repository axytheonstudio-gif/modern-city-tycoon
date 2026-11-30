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
			function model:attach()
				self.attached = true
				if renderer.failAttach then
					error("test attach failure")
				end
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
	end)
end
