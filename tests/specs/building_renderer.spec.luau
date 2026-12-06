--!nonstrict
return function(dm, describe, expect)
	local server = dm.ServerScriptService.Server
	local worldBuilder = dm.requireModule(server.World.CityWorldBuilder)
	local buildingRenderer = dm.requireModule(server.World.BuildingRenderer)
	local buildingTransactions = dm.requireModule(server.Services.BuildingTransactions)
	local data = dm.requireModule(server.Services.DataService)
	local plotService = dm.requireModule(server.Services.PlotService)
	describe("Server building renderer", function(it)
		it("combines real plot assignment, profile mutation and staged rendering", function()
			data:Init()
			local container = dm.Instance.new("Folder", dm.workspace)
			local plots = plotService.createManager({
				dataService = data,
				worldParent = container,
				buildWorld = true,
			})
			local manager = buildingTransactions.create({
				dataService = data,
				plotManager = plots,
				renderer = buildingRenderer.create(plots.world.plotRefs),
				economyEnabled = false,
			})
			local player = dm.createMockPlayer(7141, "IntegratedBuilder")
			data:OnPlayerAdded(player)
			plots:onPlayerAdded(player)
			local plotId = plots:getAssignedPlotId(player.UserId)
			expect.truthy(manager:start(player).ok)
			local placed = manager:place(player, "corner_studio", 0, 0, 1)
			expect.truthy(placed.ok)
			local plotModel = plots.world.plotRefs[plotId].plotModel
			expect.truthy(plotModel:FindFirstChild("Building_1") ~= nil)
			expect.equal(data.getSnapshot(player).cityLayout.pieces[1].r, 1)
			expect.truthy(manager:remove(player, 1).ok)
			expect.equal(plotModel:FindFirstChild("Building_1"), nil)
			expect.equal(#data.getSnapshot(player).cityLayout.pieces, 0)
			manager:stop(player)
			plots:onPlayerRemoving(player)
			data:OnPlayerRemoving(player)
			player:Destroy()
			plots:shutdown()
			container:Destroy()
		end)

		it("stages detached models, attaches only to the selected plot and cleans up", function()
			local container = dm.Instance.new("Folder", dm.workspace)
			local world = worldBuilder.build(container)
			local renderer = buildingRenderer.create(world.plotRefs)
			local record = { uid = 42, id = "courtyard_home", x = 3, z = 2, r = 1, tier = 1 }
			local prepared = renderer:prepare("plot_3", record)
			local plot = world.plotRefs.plot_3.plotModel
			expect.equal(plot:FindFirstChild("Building_42"), nil)
			prepared:attach()
			local model = plot:FindFirstChild("Building_42")
			expect.truthy(model ~= nil)
			expect.equal(world.plotRefs.plot_1.plotModel:FindFirstChild("Building_42"), nil)
			prepared:destroy()
			expect.equal(plot:FindFirstChild("Building_42"), nil)
			expect.throws(function()
				renderer:prepare("plot_99", record)
			end)
			world:destroy()
			container:Destroy()
		end)
	end)
end
