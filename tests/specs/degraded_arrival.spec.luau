--!nonstrict
return function(dm, describe, expect)
	local Server = dm.ServerScriptService.Server
	local Client = dm.StarterPlayer.StarterPlayerScripts.Client

	local PlotTypes = dm.requireModule(dm.ReplicatedStorage.Shared.Plots.PlotTypes)
	local DataService = dm.requireModule(Server.Services.DataService)
	local PlotService = dm.requireModule(Server.Services.PlotService)
	local BuildingTransactions = dm.requireModule(Server.Services.BuildingTransactions)
	local Theme = dm.requireModule(Client.UI.Theme)
	local PlotHud = dm.requireModule(Client.UI.PlotHud)

	describe("Phase 3A degraded arrival & plot handoff", function(it)
		DataService:Init()
		DataService:Start()

		local function makeFixture(wrapRenderer)
			local notices = {}
			local worldHolder = dm.Instance.new("Folder", dm.workspace)
			local manager = PlotService.createManager({
				dataService = DataService,
				worldParent = worldHolder,
				buildWorld = true,
				onNotifyPlayer = function(player, category, message)
					table.insert(
						notices,
						{ player = player, category = category, message = message }
					)
				end,
			})
			local baseRenderer = dm.requireModule(Server.World.BuildingRenderer)
				.create(manager.world.plotRefs)
			local activeRenderer = if wrapRenderer ~= nil
				then wrapRenderer(baseRenderer)
				else baseRenderer
			local coordinator = BuildingTransactions.create({
				dataService = DataService,
				plotManager = manager,
				renderer = activeRenderer,
				economyEnabled = false,
				onPlotQuarantined = PlotService.quarantinePlot,
			})
			manager.canAssignPlot = function(plotId)
				return not coordinator:isPlotQuarantined(plotId)
			end
			manager.beforePlotRelease = function(userId)
				for _, plr in dm.Players:GetPlayers() do
					if plr.UserId == userId then
						coordinator:stop(plr)
						break
					end
				end
			end
			local restored = {}
			manager.PlotAssigned:Connect(function(player, plotId, deferred)
				if deferred then
					local res = coordinator:start(player)
					table.insert(
						restored,
						{ player = player, plotId = plotId, ok = res.ok, err = res.err }
					)
				end
			end)
			return manager, coordinator, notices, restored, worldHolder
		end

		local function joinLoaded(userId, name)
			local plr = dm.createMockPlayer(userId, name)
			DataService:OnPlayerAdded(plr)
			return plr
		end

		it(
			"explains full-server arrival and hands off freed plots in FIFO order with city restoration",
			function()
				local manager, coordinator, notices, restored, worldHolder = makeFixture()
				local owners = {}
				for i = 1, 8 do
					local plr = joinLoaded(6000 + i, "Owner_" .. i)
					-- Give Owner 1 a saved building so handoff restoration is observable.
					if i == 1 then
						DataService.mutate(plr, function(draft)
							draft.cityLayout.pieces = {
								{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
							}
							draft.cityLayout.nextUid = 2
						end)
					end
					manager:onPlayerAdded(plr)
					expect.truthy(coordinator:start(plr).ok)
					table.insert(owners, plr)
				end

				local ninth = joinLoaded(6009, "Waiting_9")
				DataService.mutate(ninth, function(draft)
					draft.cityLayout.pieces = {
						{ uid = 1, id = "courtyard_home", x = 2, z = 2, r = 1, tier = 1 },
					}
					draft.cityLayout.nextUid = 2
				end)
				local tenth = joinLoaded(6010, "Waiting_10")

				manager:onPlayerAdded(ninth)
				manager:onPlayerAdded(tenth)

				expect.equal(manager:getAssignedPlotId(6009), nil)
				expect.equal(manager:getAssignedPlotId(6010), nil)

				local dir9 = manager:getDirectoryForPlayer(ninth)
				expect.equal(dir9.arrivalState, "WAITING_FOR_PLOT", "explicit waiting state")
				expect.equal(dir9.waitingPosition, 1)
				expect.equal(dir9.waitingCount, 2)
				expect.truthy(PlotTypes.isValidArrivalState(dir9.arrivalState))

				local dir10 = manager:getDirectoryForPlayer(tenth)
				expect.equal(dir10.waitingPosition, 2)

				local waitNotice = nil
				for _, n in notices do
					if n.player == ninth and n.category == "plot_waiting" then
						waitNotice = n
					end
				end
				expect.truthy(waitNotice ~= nil, "9th player receives a non-blocking explanation")

				-- Waiting player can still visit public plots and the hub while queued.
				expect.truthy(manager:requestVisit(ninth, "hub").ok)
				expect.truthy(manager:requestVisit(ninth, "plot_2").ok)
				expect.falsy(manager:setAccessMode(ninth, "PRIVATE").ok)

				-- Tenth player disconnects while waiting: queue shrinks and tenth is skipped later.
				tenth.Parent = nil
				manager:onPlayerRemoving(tenth)
				DataService:OnPlayerRemoving(tenth)
				expect.equal(manager:getDirectoryForPlayer(ninth).waitingCount, 1)

				-- Owner 1 leaves: plot_1 must stop Owner 1's models BEFORE ninth restores onto plot_1.
				owners[1].Parent = nil
				manager:onPlayerRemoving(owners[1])
				DataService:OnPlayerRemoving(owners[1])

				expect.equal(
					manager:getAssignedPlotId(6001),
					nil,
					"departing owner never re-claims"
				)
				expect.equal(
					manager:getAssignedPlotId(6009),
					"plot_1",
					"FIFO handoff to 9th player"
				)
				expect.equal(#restored, 1, "deferred assignment restores saved city automatically")
				expect.truthy(
					restored[1].ok,
					"saved city restored cleanly: " .. tostring(restored[1].err)
				)
				expect.equal(restored[1].plotId, "plot_1")
				expect.equal(manager:getDirectoryForPlayer(ninth).arrivalState, "ASSIGNED")

				local plotModel = manager.world.plotRefs["plot_1"].plotModel
				expect.truthy(
					plotModel:FindFirstChild("Building_1") ~= nil,
					"waiting player's saved home is attached"
				)
				local modelCount = 0
				for _, child in plotModel:GetChildren() do
					if string.sub(child.Name, 1, 9) == "Building_" then
						modelCount += 1
					end
				end
				expect.equal(modelCount, 1, "outgoing owner's planter was cleaned before handoff")

				coordinator:stop(ninth)
				manager:shutdown()
				for _, p in owners do
					DataService:OnPlayerRemoving(p)
					p:Destroy()
				end
				DataService:OnPlayerRemoving(ninth)
				ninth:Destroy()
				tenth:Destroy()
				worldHolder:Destroy()
			end
		)

		it(
			"cleans outgoing models before handoff when ProfileReleasing fires externally",
			function()
				local manager, coordinator, _notices, restored, worldHolder = makeFixture()
				local owners = {}
				for i = 1, 8 do
					local plr = joinLoaded(6200 + i, "ExtOwner_" .. i)
					manager:onPlayerAdded(plr)
					expect.truthy(coordinator:start(plr).ok)
					table.insert(owners, plr)
				end
				local placed = coordinator:place(owners[1], "planter", 0, 0, 0)
				expect.truthy(placed.ok, "place failed: " .. tostring(placed.err))

				local waiter = joinLoaded(6209, "ExtWaiter")
				DataService.mutate(waiter, function(draft)
					draft.cityLayout.pieces = {
						{ uid = 1, id = "corner_studio", x = 4, z = 4, r = 0, tier = 1 },
					}
					draft.cityLayout.nextUid = 2
				end)
				manager:onPlayerAdded(waiter)
				expect.equal(manager:getDirectoryForPlayer(waiter).arrivalState, "WAITING_FOR_PLOT")

				-- External session loss fires ProfileReleasing BEFORE Players.PlayerRemoving.
				DataService.ProfileReleasing:Fire(owners[1])
				expect.equal(
					manager:getAssignedPlotId(6209),
					"plot_1",
					"waiting player receives freed plot"
				)
				expect.equal(#restored, 1)
				expect.truthy(restored[1].ok, "restore succeeded after outgoing cleanup")

				local plotModel = manager.world.plotRefs["plot_1"].plotModel
				local buildingCount = 0
				for _, child in plotModel:GetChildren() do
					if string.sub(child.Name, 1, 9) == "Building_" then
						buildingCount += 1
					end
				end
				expect.equal(
					buildingCount,
					1,
					"outgoing planter destroyed before incoming studio attached"
				)
				expect.truthy(plotModel:FindFirstChild("Building_1") ~= nil)
				expect.falsy(PlotService.isPlotQuarantined("plot_1"))

				coordinator:stop(waiter)
				manager:shutdown()
				for _, plr in dm.Players:GetPlayers() do
					if plr.UserId >= 6201 and plr.UserId <= 6209 then
						DataService:OnPlayerRemoving(plr)
						plr:Destroy()
					end
				end
				worldHolder:Destroy()
			end
		)

		it(
			"replicates post-commit snapshots and per-player waiting state over real ServerNet remotes",
			function()
				local ServerNet = dm.requireModule(Server.Net.ServerNet)
				local ClientProfileStore = dm.requireModule(Client.Core.ClientProfileStore)
				ClientProfileStore.reset()
				ServerNet.init()
				local remotes = dm.ReplicatedStorage:FindFirstChild("MCT_Remotes")

				local notices = {}
				local worldHolder = dm.Instance.new("Folder", dm.workspace)
				local manager: any = nil
				manager = PlotService.createManager({
					dataService = DataService,
					worldParent = worldHolder,
					buildWorld = true,
					onDirectoryChanged = function()
						if manager == nil then
							return
						end
						for _, recipient in dm.Players:GetPlayers() do
							ServerNet.fireClient(
								"PlotDirectoryUpdated",
								recipient,
								manager:getDirectoryForPlayer(recipient)
							)
						end
					end,
					onNotifyPlayer = function(player, category, message)
						ServerNet.fireClient("ServerNotification", player, {
							category = category,
							message = message,
							timestamp = os.time(),
						})
					end,
				})

				remotes.ProfileSnapshot.OnClientEvent:Connect(function(snapshot)
					ClientProfileStore.applySnapshot(snapshot)
				end)
				local dirByUser = {}
				remotes.PlotDirectoryUpdated.OnClientEvent:Connect(function(payload)
					if payload.arrivalState == "WAITING_FOR_PLOT" then
						dirByUser["waiting"] = payload
					end
				end)
				remotes.ServerNotification.OnClientEvent:Connect(function(payload)
					table.insert(notices, payload)
				end)
				ServerNet.onFunction("SetPlotAccessMode", function(player, mode)
					return manager:setAccessMode(player, mode)
				end)
				ServerNet.onFunction("GetPlotDirectory", function(player)
					return manager:getDirectoryForPlayer(player)
				end)
				local pushLoaded = DataService.ProfileLoaded:Connect(function(player, snapshot)
					ServerNet.fireClient("ProfileSnapshot", player, snapshot)
				end)
				local pushUpdated = DataService.ProfileUpdated:Connect(function(player, snapshot)
					ServerNet.fireClient("ProfileSnapshot", player, snapshot)
				end)

				local owners = {}
				for i = 1, 8 do
					local plr = joinLoaded(6400 + i, "WireOwner_" .. i)
					manager:onPlayerAdded(plr)
					table.insert(owners, plr)
				end

				-- Post-commit mutate via real SetPlotAccessMode remote updates client cache.
				ClientProfileStore.reset()
				remotes.ProfileSnapshot.OnClientEvent:Fire(DataService.getSnapshot(owners[1]))
				local permRes =
					remotes.SetPlotAccessMode:SimulateClientInvoke(owners[1], "FRIENDS_ONLY")
				expect.truthy(permRes.ok and permRes.value.ok)
				expect.equal(
					ClientProfileStore.getSnapshot().plotPreferences.defaultAccessMode,
					"FRIENDS_ONLY"
				)
				expect.equal(
					DataService.getSnapshot(owners[1]).plotPreferences.defaultAccessMode,
					"FRIENDS_ONLY"
				)

				local waiter = joinLoaded(6409, "WireWaiter")
				manager:onPlayerAdded(waiter)
				local dirRes = remotes.GetPlotDirectory:SimulateClientInvoke(waiter)
				expect.truthy(dirRes.ok)
				expect.equal(dirRes.value.arrivalState, "WAITING_FOR_PLOT")
				expect.equal(dirRes.value.waitingPosition, 1)
				expect.truthy(
					dirByUser["waiting"] ~= nil,
					"server pushed per-recipient waiting state"
				)
				local sawWaitingToast = false
				for _, n in notices do
					if
						n.category == "plot_waiting" and string.find(n.message, "queue #1", 1, true)
					then
						sawWaitingToast = true
					end
				end
				expect.truthy(sawWaitingToast, "server pushed human-readable waiting notification")

				pushLoaded:Disconnect()
				pushUpdated:Disconnect()
				manager:shutdown()
				for _, plr in dm.Players:GetPlayers() do
					if plr.UserId >= 6401 and plr.UserId <= 6409 then
						DataService:OnPlayerRemoving(plr)
						plr:Destroy()
					end
				end
				worldHolder:Destroy()
			end
		)

		it(
			"renders a non-blocking waiting state in PlotHud with >=48px controls and no overlap",
			function()
				local Vide = Theme.Vide
				local arrivalSrc = Vide.source("WAITING_FOR_PLOT")
				local posSrc = Vide.source(2)
				local countSrc = Vide.source(3)
				local assignedSrc = Vide.source(nil)
				local plotsSrc = Vide.source({})
				local selectedMode = nil
				local visited = nil
				local guiParent = dm.Instance.new("Folder", dm.workspace)

				local unmount = PlotHud.mount(guiParent, {
					assignedPlotId = assignedSrc,
					arrivalState = arrivalSrc,
					waitingPosition = posSrc,
					waitingCount = countSrc,
					plots = plotsSrc,
					directoryOpen = Vide.source(false),
					notification = Vide.source({ category = "info", message = "", visible = false }),
					onSelectAccessMode = function(m)
						selectedMode = m
					end,
					onRequestVisit = function(d)
						visited = d
					end,
					onToggleDirectory = function() end,
				})

				local gui = guiParent:FindFirstChild("MCT_PlotHud")
				local card = gui.MyPlotCard
				expect.equal(card.AccessStatusBadge.AccessBadgeText.Text, "WAITING")
				expect.truthy(card.WaitingInfoLabel.Visible, "waiting explanation visible")
				expect.truthy(#card.WaitingInfoLabel.Text > 20)
				expect.falsy(
					card.PermissionSelectorRow.Visible,
					"permission row hidden while waiting"
				)

				card.PermissionSelectorRow.PermBtn_PUBLIC.Activated:Fire()
				expect.equal(selectedMode, nil, "permission change blocked without a plot")
				card.QuickActionsRow.GoMyPlotButton.Activated:Fire()
				expect.equal(visited, nil, "My Plot inert without a plot")
				card.QuickActionsRow.GoHubButton.Activated:Fire()
				expect.equal(visited, "hub", "Hub travel stays available while waiting")

				for _, btnName in { "GoMyPlotButton", "GoHubButton", "ToggleDirectoryButton" } do
					local btn = card.QuickActionsRow[btnName]
					expect.truthy(btn.Size.Y.Offset >= 48, btnName .. " >= 48px touch height")
				end

				-- Recover to ASSIGNED: permission controls return cleanly.
				arrivalSrc("ASSIGNED")
				assignedSrc("plot_3")
				plotsSrc({
					{
						plotId = "plot_3",
						index = 3,
						label = "Plot 3 — East Ave North",
						avenue = "East",
						ownerUserId = 6009,
						ownerName = "Waiting_9",
						accessMode = "PUBLIC",
					},
				})
				expect.truthy(card.PermissionSelectorRow.Visible)
				expect.falsy(card.WaitingInfoLabel.Visible)
				card.PermissionSelectorRow.PermBtn_PRIVATE.Activated:Fire()
				expect.equal(selectedMode, "PRIVATE")

				unmount()
				guiParent:Destroy()
			end
		)

		it("never assigns quarantined plots to arriving or waiting players", function()
			local manager, coordinator, _notices, _restored, worldHolder = makeFixture()
			PlotService.quarantinePlot("plot_1")

			local p1 = joinLoaded(6101, "AfterQuarantine")
			local explicit = manager:claimPlot(p1, "plot_1")
			expect.falsy(explicit.ok)
			expect.equal(explicit.err, "plot_quarantined")

			manager:onPlayerAdded(p1)
			expect.equal(
				manager:getAssignedPlotId(6101),
				"plot_2",
				"auto-claim skips quarantined plot_1"
			)

			for i = 2, 8 do
				local plr = joinLoaded(6101 + i, "Filler_" .. i)
				manager:onPlayerAdded(plr)
			end
			-- 7 healthy plots occupied (plot_2..plot_8); plot_1 quarantined -> next player waits.
			local waiter = joinLoaded(6110, "QuarantineWaiter")
			manager:onPlayerAdded(waiter)
			expect.equal(manager:getDirectoryForPlayer(waiter).arrivalState, "WAITING_FOR_PLOT")

			manager:shutdown()
			for _, plr in dm.Players:GetPlayers() do
				if plr.UserId >= 6101 and plr.UserId <= 6110 then
					DataService:OnPlayerRemoving(plr)
					plr:Destroy()
				end
			end
			worldHolder:Destroy()
		end)

		it("propagates real cleanup quarantine into PlotService claim refusal", function()
			local manager, coordinator, _n, _r, worldHolder = makeFixture(function(base)
				local origPrepare = base.prepare
				base.prepare = function(selfR, plotId, record)
					local prepared = origPrepare(selfR, plotId, record)
					prepared.destroy = function()
						error("simulated_destroy_failure")
					end
					return prepared
				end
				return base
			end)
			expect.falsy(PlotService.isPlotQuarantined("plot_4"))
			local owner = joinLoaded(6301, "QuarOwner")
			expect.truthy(manager:claimPlot(owner, "plot_4").ok)
			expect.truthy(coordinator:start(owner).ok)
			expect.truthy(coordinator:place(owner, "planter", 0, 0, 0).ok)

			manager:releasePlotForUserId(owner.UserId)
			expect.truthy(
				PlotService.isPlotQuarantined("plot_4"),
				"onPlotQuarantined reached PlotService"
			)
			local nextMayor = joinLoaded(6302, "QuarNext")
			local explicit = manager:claimPlot(nextMayor, "plot_4")
			expect.falsy(explicit.ok)
			expect.equal(explicit.err, "plot_quarantined")

			manager:onPlayerAdded(nextMayor)
			expect.truthy(manager:getAssignedPlotId(6302) ~= nil)
			expect.truthy(
				manager:getAssignedPlotId(6302) ~= "plot_4",
				"auto-claim skipped quarantined plot_4"
			)

			manager:shutdown()
			for _, plr in dm.Players:GetPlayers() do
				if plr.UserId >= 6301 and plr.UserId <= 6302 then
					DataService:OnPlayerRemoving(plr)
					plr:Destroy()
				end
			end
			worldHolder:Destroy()
		end)
	end)
end
