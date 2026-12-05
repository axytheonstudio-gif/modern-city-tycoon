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

		-- Regression coverage for the Phase 2.1 review defect: the client used to keep
		-- a stale history, so an Undo pressed straight after a mutation carried an old
		-- sequence and was rejected as history_changed. The server stays authoritative;
		-- the client only mirrors what it was told.
		it("keeps history, counts and sequence in step after every mutation", function()
			data:Init()
			local holder = dm.Instance.new("Folder", dm.workspace)
			local plots = plotsModule.createManager({
				dataService = data,
				worldParent = holder,
				buildWorld = true,
			})
			local realRenderer = renderer.create(plots.world.plotRefs)
			local manager = transactions.create({
				dataService = data,
				plotManager = plots,
				renderer = realRenderer,
				economyEnabled = false,
				clock = dm.getClock,
			})
			local player = dm.createMockPlayer(7162, "HistorySync")
			local playerGui = dm.Instance.new("Folder", player)
			playerGui.Name = "PlayerGui"
			data:OnPlayerAdded(player)
			plots:onPlayerAdded(player)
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
			dispatcher:onFunction("MoveBuilding", function(p, uid, x, z, r)
				return manager:move(p, uid, x, z, r)
			end)
			dispatcher:onFunction("RemoveBuilding", function(p, uid)
				return manager:remove(p, uid)
			end)
			dispatcher:onFunction("UndoBuildingAction", function(p, sequence)
				return manager:undo(p, sequence)
			end)
			dispatcher:onFunction("RedoBuildingAction", function(p, sequence)
				return manager:redo(p, sequence)
			end)
			local names = {
				"GetBuildingState",
				"PlaceBuilding",
				"MoveBuilding",
				"RemoveBuilding",
				"UndoBuildingAction",
				"RedoBuildingAction",
			}
			local remotes = dm.ReplicatedStorage.MCT_Remotes
			local previous = {}
			for _, name in names do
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
			local undo = gui.HistoryControls.UNDO
			local redo = gui.HistoryControls.REDO
			gui.BUILD.MouseButton1Click:Fire()

			local function clickButton(root, name)
				for _, child in root:GetChildren() do
					if child:IsA("TextButton") and child.Name == name then
						child.MouseButton1Click:Fire()
						return true
					end
				end
				return false
			end
			-- Owned-building cards are rendered into the catalogue's Blueprints frame.
			local function clickCard(cardName, buttonName)
				for _, child in gui.Catalogue.Blueprints:GetChildren() do
					if child.Name == cardName then
						return clickButton(child, buttonName)
					end
				end
				return false
			end
			local function clickHome()
				for _, child in gui.Catalogue.Blueprints:GetChildren() do
					if child:IsA("TextButton") and string.find(child.Text, "Courtyard Home") then
						child.MouseButton1Click:Fire()
						return
					end
				end
				error("home card missing")
			end
			local function point(x, z)
				rayX, rayZ = x, z
				input.InputBegan:Fire({
					UserInputType = dm.Enum.UserInputType.MouseButton1,
					KeyCode = dm.Enum.KeyCode.Unknown,
				}, false)
				dm.RunService.RenderStepped:Fire()
			end
			local function ownedCount()
				return #data.getSnapshot(player).cityLayout.pieces
			end
			local function history()
				return manager:getState(player).value.history
			end

			-- Capture the sequence the client actually sends, so a stale echo is caught.
			local sentSequences = {}
			local undoRemote = remotes.UndoBuildingAction
			local realInvoke = undoRemote.InvokeServer
			undoRemote.InvokeServer = function(self, ...)
				-- ClientNet.invokeServer(name, ...) passes the sequence as the first vararg.
				local args = { ... }
				table.insert(sentSequences, args[1])
				return self:SimulateClientInvoke(player, ...)
			end

			-- Place: the HUD must show one undo immediately, with no pending refresh.
			clickHome()
			point(plot.center.x, plot.center.z)
			gui.PlacementControls.PLACE.MouseButton1Click:Fire()
			expect.equal(ownedCount(), 1)
			expect.equal(undo.Text, "UNDO (1)")
			expect.equal(redo.Text, "REDO (0)")
			local placedSequence = history().sequence

			-- Moving exposes MoveBuilding, which the controller reads a history from.
			local myCity = nil
			for _, child in gui.Catalogue.Categories:GetChildren() do
				if
					child:IsA("TextButton") and (child.Text == "My City" or child.Name == "My City")
				then
					myCity = child
				end
			end
			expect.truthy(myCity ~= nil, "My City tab missing")
			myCity.MouseButton1Click:Fire()
			expect.truthy(clickCard("Owned_1", "MOVE"), "owned card MOVE button missing")
			point(plot.center.x + 8, plot.center.z + 8)
			gui.PlacementControls.PLACE.MouseButton1Click:Fire()
			expect.equal(undo.Text, "UNDO (2)")
			expect.equal(history().undo, 2)
			expect.truthy(history().sequence > placedSequence)

			-- An immediate Undo must use the fresh sequence instead of a stale one.
			local sequenceBeforeUndo = history().sequence
			undo.MouseButton1Click:Fire()
			expect.equal(
				sentSequences[#sentSequences],
				sequenceBeforeUndo,
				"the client must echo the latest server sequence"
			)
			expect.equal(history().undo, 1, "the undo must reach the server, not be rejected")
			expect.equal(history().redo, 1)
			expect.equal(undo.Text, "UNDO (1)")
			expect.equal(redo.Text, "REDO (1)")

			-- Undo the placement too, then redo it: counts follow every step.
			undo.MouseButton1Click:Fire()
			expect.equal(ownedCount(), 0)
			expect.equal(undo.Text, "UNDO (0)")
			expect.equal(redo.Text, "REDO (2)")
			redo.MouseButton1Click:Fire()
			expect.equal(ownedCount(), 1)
			expect.equal(undo.Text, "UNDO (1)")
			expect.equal(redo.Text, "REDO (1)")

			-- Removal is confirmed by a second press and must also report history.
			clickCard("Owned_1", "REMOVE")
			clickCard("Owned_1", "REMOVE")
			expect.equal(ownedCount(), 0)
			expect.equal(undo.Text, "UNDO (2)")
			expect.equal(undo.Text, "UNDO (" .. tostring(history().undo) .. ")")
			expect.equal(redo.Text, "REDO (0)")

			-- An immediate undo of that removal restores the building.
			undo.MouseButton1Click:Fire()
			expect.equal(ownedCount(), 1)
			expect.equal(history().undo, 1)
			expect.equal(history().redo, 1)

			undoRemote.InvokeServer = realInvoke
			-- With the stacks empty the buttons refuse instead of sending a request.
			manager:stop(player)
			for _, name in names do
				remotes[name].OnServerInvoke = previous[name]
			end
			dm.RunService.IsClient = oldClient
			dm.RunService.RenderStepped = dm.newSignal()
			dm.Players.LocalPlayer = nil
			dm.workspace.CurrentCamera = nil
			plots:onPlayerRemoving(player)
			data:OnPlayerRemoving(player)
			player:Destroy()
			plots:shutdown()
			holder:Destroy()
		end)
	end)
end
