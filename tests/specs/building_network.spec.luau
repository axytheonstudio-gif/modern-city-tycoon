--!nonstrict
return function(dm, describe, expect)
	local server = dm.ServerScriptService.Server
	local data = dm.requireModule(server.Services.DataService)
	local plotsModule = dm.requireModule(server.Services.PlotService)
	local transactions = dm.requireModule(server.Services.BuildingTransactions)
	local renderer = dm.requireModule(server.World.BuildingRenderer)
	local serverNet = dm.requireModule(server.Net.ServerNet)

	describe("Building remote contract and server authority", function(it)
		it("rejects forged arguments, enforces rates and isolates player state", function()
			data:Init()
			local container = dm.Instance.new("Folder", dm.workspace)
			local plots = plotsModule.createManager({
				dataService = data,
				worldParent = container,
				buildWorld = true,
			})
			local manager = transactions.create({
				dataService = data,
				plotManager = plots,
				renderer = renderer.create(plots.world.plotRefs),
				economyEnabled = false,
			})
			local a = dm.createMockPlayer(7151, "NetworkBuilderA")
			local b = dm.createMockPlayer(7152, "NetworkBuilderB")
			data:OnPlayerAdded(a)
			data:OnPlayerAdded(b)
			plots:onPlayerAdded(a)
			plots:onPlayerAdded(b)
			expect.truthy(manager:start(a).ok)
			expect.truthy(manager:start(b).ok)
			local dispatcher = serverNet.createDispatcher({
				clock = function()
					return 1
				end,
				onSecurityWarning = function() end,
			})
			dispatcher:onFunction("PlaceBuilding", function(player, id, x, z, r)
				return manager:place(player, id, x, z, r)
			end)
			dispatcher:onFunction("RemoveBuilding", function(player, uid)
				return manager:remove(player, uid)
			end)
			dispatcher:onFunction("GetBuildingState", function(player)
				return manager:getState(player)
			end)
			local bad = {
				{ "planter", 0, 0, 0, 0 }, -- forged client price / plot id
				{ "planter", 0, 0, 4 },
				{ "planter", 0.5, 0, 0 },
				{ "planter", 0 / 0, 0, 0 },
				{ {}, 0, 0, 0 },
			}
			for _, args in bad do
				expect.equal(
					dispatcher:dispatchFunction("PlaceBuilding", a, table.unpack(args)).err,
					"invalid_request"
				)
			end
			local forged = dispatcher:dispatchFunction("PlaceBuilding", a, "forged", 0, 0, 0)
			expect.equal(forged.value.err, "unknown_blueprint")
			local locked =
				dispatcher:dispatchFunction("PlaceBuilding", a, "urban_workshop", 0, 0, 0)
			expect.equal(locked.value.err, "locked")
			local ok = dispatcher:dispatchFunction("PlaceBuilding", a, "planter", 0, 0, 0)
			expect.truthy(ok.value.ok)
			expect.equal(
				dispatcher:dispatchFunction("PlaceBuilding", a, "planter", 1, 0, 0).err,
				"rate_limited"
			)
			expect.equal(
				dispatcher:dispatchFunction("GetBuildingState", b, a.UserId).err,
				"invalid_request"
			)
			local stateA = dispatcher:dispatchFunction("GetBuildingState", a).value.value
			local stateB = dispatcher:dispatchFunction("GetBuildingState", b).value.value
			expect.equal(#stateA.cityLayout.pieces, 1)
			expect.equal(#stateB.cityLayout.pieces, 0)
			expect.falsy(dispatcher:dispatchFunction("RemoveBuilding", b, 1).value.ok)
			expect.equal(#data.getSnapshot(a).cityLayout.pieces, 1)
			manager:stop(a)
			manager:stop(b)
			plots:onPlayerRemoving(a)
			plots:onPlayerRemoving(b)
			data:OnPlayerRemoving(a)
			data:OnPlayerRemoving(b)
			a:Destroy()
			b:Destroy()
			plots:shutdown()
			container:Destroy()
		end)
	end)
end
