--!nonstrict
return function(dm, describe, expect)
	local server = dm.ServerScriptService.Server
	local client = dm.StarterPlayer.StarterPlayerScripts.Client
	local data = dm.requireModule(server.Services.DataService)
	local plotsModule = dm.requireModule(server.Services.PlotService)
	local transactions = dm.requireModule(server.Services.BuildingTransactions)
	local renderer = dm.requireModule(server.World.BuildingRenderer)
	local serverNet = dm.requireModule(server.Net.ServerNet)

	describe("Headless building controller workflow", function(it)
		it("selects, rotates and confirms through mouse and touch intent", function()
			data:Init()
			local holder = dm.Instance.new("Folder", dm.workspace)
			local plots = plotsModule.createManager({
				dataService = data,
				worldParent = holder,
				buildWorld = true,
			})
			local realRenderer = renderer.create(plots.world.plotRefs)
			local failOnce = true
			local attempts = 0
			local recoveringRenderer = {}
			function recoveringRenderer:prepare(plotId, record)
				attempts += 1
				if failOnce then
					failOnce = false
					error("transient renderer failure")
				end
				return realRenderer:prepare(plotId, record)
			end
			local manager = transactions.create({
				dataService = data,
				plotManager = plots,
				renderer = recoveringRenderer,
				economyEnabled = false,
				clock = dm.getClock,
			})
			local player = dm.createMockPlayer(7161, "ClientBuilder")
			local playerGui = dm.Instance.new("Folder", player)
			playerGui.Name = "PlayerGui"
			data:OnPlayerAdded(player)
			plots:onPlayerAdded(player)
			data.mutate(player, function(draft)
				draft.cityLayout.pieces =
					{ { uid = 1, id = "planter", x = 22, z = 22, r = 0, tier = 1 } }
				draft.cityLayout.nextUid = 2
			end)
			expect.equal(manager:start(player).err, "restore_failed")
			local plotId = plots:getAssignedPlotId(player.UserId)
			local plot = dm.requireModule(dm.ReplicatedStorage.Shared.World.CityWorldConfig)
				.getPlotDefinition(plotId)
			serverNet.init()
			local dispatcher = serverNet.createDispatcher({
				clock = function()
					return 1
				end,
				onSecurityWarning = function() end,
			})
			dispatcher:onFunction("GetBuildingState", function(p)
				return manager:getState(p)
			end)
			dispatcher:onFunction("PlaceBuilding", function(p, id, x, z, r)
				return manager:place(p, id, x, z, r)
			end)
			dispatcher:onFunction("RemoveBuilding", function(p, uid)
				return manager:remove(p, uid)
			end)
			local remotes = dm.ReplicatedStorage.MCT_Remotes
			local previous = {}
			for _, name in { "GetBuildingState", "PlaceBuilding", "RemoveBuilding" } do
				local remote = remotes[name]
				previous[name] = remote.OnServerInvoke
				remote.OnServerInvoke = function(p, ...)
					return dispatcher:dispatchFunction(name, p, ...)
				end
				remote.InvokeServer = function(self, ...)
					return self:SimulateClientInvoke(player, ...)
				end
			end
			local input = dm.game:GetService("UserInputService")
			input.InputBegan = dm.newSignal()
			input.InputChanged = dm.newSignal()
			input.GetMouseLocation = function()
				return dm.Vector2.new(200, 200)
			end
			input.GetFocusedTextBox = function()
				return nil
			end
			local oldClient = dm.RunService.IsClient
			dm.RunService.IsClient = function()
				return true
			end
			dm.RunService.RenderStepped = dm.newSignal()
			dm.Players.LocalPlayer = player
			local rayX, rayZ = plot.center.x, plot.center.z
			dm.workspace.CurrentCamera = {
				ViewportSize = dm.Vector2.new(800, 600),
				ScreenPointToRay = function()
					return {
						Origin = dm.Vector3.new(rayX, 100, rayZ),
						Direction = dm.Vector3.new(0, -1, 0),
					}
				end,
			}
			local controller = dm.requireModule(client.Controllers.BuildingController)
			controller:Init()
			controller:Start()
			local gui = playerGui.MCT_BuildingHud
			gui.BUILD.MouseButton1Click:Fire()
			local retryShown = false
			for _, child in gui:GetDescendants() do
				if child:IsA("TextLabel") and string.find(child.Text, "temporarily failed") then
					retryShown = true
				end
			end
			expect.truthy(retryShown)
			expect.equal(attempts, 1)
			expect.falsy(plots.world.plotRefs[plotId].plotModel:FindFirstChild("Building_1"))
			gui.BUILD.MouseButton1Click:Fire() -- close
			dm.advanceClock(2)
			gui.BUILD.MouseButton1Click:Fire() -- reopen and actually recover on server
			expect.equal(attempts, 2)
			expect.truthy(plots.world.plotRefs[plotId].plotModel:FindFirstChild("Building_1"))
			local function clickHome()
				for _, child in gui.Catalogue.Blueprints:GetChildren() do
					if child:IsA("TextButton") and string.find(child.Text, "Courtyard Home") then
						child.MouseButton1Click:Fire()
						return
					end
				end
				error("home card missing")
			end
			clickHome()
			dm.RunService.RenderStepped:Fire()
			input.InputBegan:Fire(
				{ UserInputType = dm.Enum.UserInputType.Keyboard, KeyCode = dm.Enum.KeyCode.E },
				false
			)
			dm.RunService.RenderStepped:Fire()
			input.InputBegan:Fire({
				UserInputType = dm.Enum.UserInputType.MouseButton1,
				KeyCode = dm.Enum.KeyCode.Unknown,
			}, false)
			local snapshot = data.getSnapshot(player)
			expect.equal(#snapshot.cityLayout.pieces, 2)
			expect.equal(snapshot.cityLayout.pieces[2].r, 1)
			expect.truthy(
				plots.world.plotRefs[plotId].plotModel:FindFirstChild("Building_2") ~= nil
			)
			gui.BUILD.MouseButton1Click:Fire()
			clickHome()
			rayX = plot.bounds.minX + 8
			rayZ = plot.bounds.minZ + 8
			input.InputBegan:Fire({
				UserInputType = dm.Enum.UserInputType.Touch,
				KeyCode = dm.Enum.KeyCode.Unknown,
				Position = dm.Vector3.new(100, 100, 0),
			}, false)
			dm.RunService.RenderStepped:Fire()
			gui.PlacementControls.PLACE.MouseButton1Click:Fire()
			expect.equal(#data.getSnapshot(player).cityLayout.pieces, 3)
			for _, name in { "GetBuildingState", "PlaceBuilding", "RemoveBuilding" } do
				remotes[name].OnServerInvoke = previous[name]
			end
			dm.RunService.IsClient = oldClient
			dm.RunService.RenderStepped = dm.newSignal()
			dm.Players.LocalPlayer = nil
			dm.workspace.CurrentCamera = nil
			manager:stop(player)
			plots:onPlayerRemoving(player)
			data:OnPlayerRemoving(player)
			player:Destroy()
			plots:shutdown()
			holder:Destroy()
		end)
	end)
end
