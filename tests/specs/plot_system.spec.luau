--!nonstrict
return function(dm, describe, expect)
	local Shared = dm.ReplicatedStorage.Shared
	local Server = dm.ServerScriptService.Server
	local Client = dm.StarterPlayer.StarterPlayerScripts.Client

	local CityWorldConfig = dm.requireModule(Shared.World.CityWorldConfig)
	local PlotTypes = dm.requireModule(Shared.Plots.PlotTypes)
	local Contract = dm.requireModule(Shared.Net.Contract)
	local CityWorldBuilder = dm.requireModule(Server.World.CityWorldBuilder)
	local DataService = dm.requireModule(Server.Services.DataService)
	local PlotService = dm.requireModule(Server.Services.PlotService)
	local ServerNet = dm.requireModule(Server.Net.ServerNet)
	local Theme = dm.requireModule(Client.UI.Theme)
	local PlotHud = dm.requireModule(Client.UI.PlotHud)

	local function attachCharacter(player, pos)
		local char = dm.Instance.new("Model", dm.workspace)
		char.Name = player.Name .. "_Char"
		local hrp = dm.Instance.new("Part", char)
		hrp.Name = "HumanoidRootPart"
		hrp.Position = pos or dm.Vector3.new(0, 3.5, 36)
		char.PrimaryPart = hrp
		char:PivotTo(dm.CFrame.new(hrp.Position.X, hrp.Position.Y, hrp.Position.Z))
		player.Character = char
		return char, hrp
	end

	describe("Phase 1 Greybox World — Downtown Hub & 8 Separated Plots", function(it)
		it(
			"constructs Downtown Hub landmarks, roads, sidewalks, streetlights, trees, signs, and 8 non-overlapping plots",
			function()
				expect.equal(#CityWorldConfig.PLOTS, 8, "exactly 8 player plots configured")

				-- Verify pairwise non-overlapping plot bounds with generous street separation
				for i = 1, #CityWorldConfig.PLOTS do
					local a = CityWorldConfig.PLOTS[i].bounds
					for j = i + 1, #CityWorldConfig.PLOTS do
						local b = CityWorldConfig.PLOTS[j].bounds
						local overlapX = (a.minX <= b.maxX) and (a.maxX >= b.minX)
						local overlapZ = (a.minZ <= b.maxZ) and (a.maxZ >= b.minZ)
						expect.falsy(overlapX and overlapZ, "plots must never overlap")
					end
					-- Safe ejection position must lie strictly outside the plot's boundary box
					local ej = CityWorldConfig.PLOTS[i].safeEjectionPosition
					expect.equal(
						CityWorldConfig.findContainingPlotId(ej.x, ej.y, ej.z),
						nil,
						"safe ejection point outside plot bounds"
					)
				end

				local sandboxContainer = dm.Instance.new("Folder", dm.workspace)
				sandboxContainer.Name = "WorldSpecSandbox"
				local built = CityWorldBuilder.build(sandboxContainer)

				expect.truthy(built.rootFolder ~= nil)
				expect.truthy(built.hubFolder:FindFirstChild("CentralPlaza") ~= nil)
				expect.truthy(
					built.spawnLocation ~= nil and built.spawnLocation:IsA("SpawnLocation")
				)
				expect.truthy(built.hubFolder:FindFirstChild("Roads") ~= nil)
				expect.truthy(built.hubFolder:FindFirstChild("Sidewalks") ~= nil)
				expect.truthy(#built.hubFolder.Streetlights:GetChildren() >= 16)
				expect.truthy(#built.hubFolder.DecorativeTrees:GetChildren() >= 12)
				expect.truthy(#built.hubFolder.CitySignage:GetChildren() >= 5)
				expect.truthy(built.hubFolder:FindFirstChild("DealershipPlaceholder") ~= nil)
				expect.truthy(built.hubFolder:FindFirstChild("BusinessDistrictPlaceholder") ~= nil)
				expect.equal(#built.plotsFolder:GetChildren(), 8)

				for idx = 1, 8 do
					local pid = string.format("plot_%d", idx)
					local ref = built.plotRefs[pid]
					expect.truthy(ref ~= nil)
					expect.truthy(ref.plotModel:FindFirstChild("PlotGround") ~= nil)
					expect.truthy(ref.plotModel:FindFirstChild("RoadAccessApron") ~= nil)
					expect.truthy(ref.plotModel:FindFirstChild("EntrancePad") ~= nil)
					expect.truthy(ref.plotModel:FindFirstChild("PlotBoundaries") ~= nil)
					expect.truthy(ref.plotModel:FindFirstChild("PlotSign") ~= nil)
					expect.equal(ref.ownerLabel.Text, "UNCLAIMED")
				end

				built:destroy()
				sandboxContainer:Destroy()
			end
		)
	end)

	describe(
		"Phase 1 PlotService — Ownership, Permissions, Data Integration & Security",
		function(it)
			DataService:Init()
			DataService:Start()

			it(
				"allocates all 8 plots across simultaneous players, prevents duplicate claims, rejects unloaded profiles, and handles disconnects",
				function()
					local worldHolder = dm.Instance.new("Folder", dm.workspace)
					worldHolder.Name = "PlotAllocWorld"

					local manager = PlotService.createManager({
						dataService = DataService,
						worldParent = worldHolder,
						buildWorld = true,
					})

					-- Unloaded player (data failed to load / never passed DataService) cannot claim a plot
					local unloadedGhost = dm.createMockPlayer(2999, "UnloadedGhost")
					manager:onPlayerAdded(unloadedGhost)
					expect.equal(manager:getAssignedPlotId(2999), nil)
					local explicitGhostClaim = manager:claimPlot(unloadedGhost, "plot_1")
					expect.falsy(explicitGhostClaim.ok)
					expect.equal(explicitGhostClaim.err, "profile_not_loaded")
					unloadedGhost:Destroy()

					-- Join 8 simultaneous loaded players -> occupies plot_1 .. plot_8 uniquely
					local activePlayers = {}
					local seenPlots: { [string]: number } = {}
					for i = 1, 8 do
						local uid = 2100 + i
						local plr = dm.createMockPlayer(uid, string.format("Mayor_%d", i))
						DataService:OnPlayerAdded(plr)
						manager:onPlayerAdded(plr)
						table.insert(activePlayers, plr)

						local assigned = manager:getAssignedPlotId(uid)
						expect.truthy(assigned ~= nil, "plot assigned for player " .. tostring(i))
						expect.equal(seenPlots[assigned], nil, "unique plot per player")
						seenPlots[assigned] = uid

						-- 3D Plot signage reflects authoritative owner name
						local signRef = manager.world.plotRefs[assigned]
						expect.equal(signRef.ownerLabel.Text, "Owner: " .. plr.Name)
					end

					-- Duplicate claim by an already-assigned player is strictly rejected
					local dupAttempt = manager:claimPlot(activePlayers[1], nil)
					expect.falsy(dupAttempt.ok)
					expect.equal(dupAttempt.err, "duplicate_claim")

					-- 9th simultaneous player: occupied plot claim & auto-claim safely rejected without crashing
					local ninthPlayer = dm.createMockPlayer(2109, "Mayor_9")
					DataService:OnPlayerAdded(ninthPlayer)
					local occupiedAttempt = manager:claimPlot(ninthPlayer, "plot_1")
					expect.falsy(occupiedAttempt.ok)
					expect.equal(occupiedAttempt.err, "plot_occupied")

					local fullAttempt = manager:claimPlot(ninthPlayer, nil)
					expect.falsy(fullAttempt.ok)
					expect.equal(fullAttempt.err, "no_plots_available")

					-- Player 3 disconnects -> Plot 3 releases cleanly & signage resets -> 9th player claims Plot 3
					local leavingPlayer = activePlayers[3]
					local freedPlotId = manager:getAssignedPlotId(leavingPlayer.UserId)
					expect.equal(freedPlotId, "plot_3")

					leavingPlayer.Parent = nil
					manager:onPlayerRemoving(leavingPlayer)
					DataService:OnPlayerRemoving(leavingPlayer)

					expect.equal(manager:getAssignedPlotId(leavingPlayer.UserId), nil)
					expect.equal(manager:getPlotState("plot_3").ownerUserId, nil)
					expect.equal(manager.world.plotRefs["plot_3"].ownerLabel.Text, "UNCLAIMED")

					local claimFreed = manager:claimPlot(ninthPlayer, nil)
					expect.truthy(claimFreed.ok)
					expect.equal(claimFreed.value.plotId, "plot_3")
					expect.equal(manager:getPlotState("plot_3").ownerUserId, 2109)

					-- Cleanup all test players and manager
					manager:shutdown()
					for _, plr in activePlayers do
						if plr.Parent ~= nil then
							plr.Parent = nil
							DataService:OnPlayerRemoving(plr)
						end
						plr:Destroy()
					end
					ninthPlayer.Parent = nil
					DataService:OnPlayerRemoving(ninthPlayer)
					ninthPlayer:Destroy()
					worldHolder:Destroy()
				end
			)

			it(
				"enforces PUBLIC, FRIENDS_ONLY, and PRIVATE visiting permissions plus 3D unauthorized boundary ejection",
				function()
					local worldHolder = dm.Instance.new("Folder", dm.workspace)
					worldHolder.Name = "PlotPermWorld"

					local notifications: { { userId: number, category: string, message: string } } =
						{}
					local manager = PlotService.createManager({
						dataService = DataService,
						worldParent = worldHolder,
						buildWorld = true,
						onNotifyPlayer = function(plr, cat, msg)
							table.insert(notifications, {
								userId = plr.UserId,
								category = cat,
								message = msg,
							})
						end,
					})

					local owner = dm.createMockPlayer(2201, "PlotOwnerHost")
					local friendVisitor = dm.createMockPlayer(2202, "VerifiedFriend")
					local strangerVisitor = dm.createMockPlayer(2203, "RandomStranger")
					local plotlessVisitor = dm.createMockPlayer(2204, "UnassignedGuest")

					dm.setFriends(2201, 2202, true)
					dm.setFriends(2201, 2203, false)

					local _ownerChar, ownerHrp = attachCharacter(owner)
					local _friendChar, friendHrp = attachCharacter(friendVisitor)
					local _strangerChar, strangerHrp = attachCharacter(strangerVisitor)

					DataService:OnPlayerAdded(owner)
					DataService:OnPlayerAdded(friendVisitor)
					DataService:OnPlayerAdded(strangerVisitor)
					DataService:OnPlayerAdded(plotlessVisitor)

					manager:onPlayerAdded(owner) -- claims plot_1
					manager:onPlayerAdded(friendVisitor) -- claims plot_2
					manager:onPlayerAdded(strangerVisitor) -- claims plot_3
					-- plotlessVisitor intentionally has no plot to test unauthorized setAccessMode

					local ownerPlotId = manager:getAssignedPlotId(owner.UserId)
					expect.equal(ownerPlotId, "plot_1")
					local plot1Def = CityWorldConfig.getPlotDefinition("plot_1")

					-- Unauthorized modification: player without an owned plot cannot setAccessMode
					local noPlotMod = manager:setAccessMode(plotlessVisitor, "PRIVATE")
					expect.falsy(noPlotMod.ok)
					expect.equal(noPlotMod.err, "no_owned_plot")

					-- Visiting an unclaimed plot ("plot_8") returns plot_unclaimed
					local visitUnclaimed = manager:requestVisit(strangerVisitor, "plot_8")
					expect.falsy(visitUnclaimed.ok)
					expect.equal(visitUnclaimed.err, "plot_unclaimed")

					-- 1. PUBLIC mode (default): both friend and stranger may visit & stand inside plot_1
					expect.equal(manager:getPlotState("plot_1").accessMode, PlotTypes.ACCESS_PUBLIC)
					expect.truthy(manager:requestVisit(friendVisitor, "plot_1").ok)
					expect.truthy(manager:requestVisit(strangerVisitor, "plot_1").ok)
					expect.equal(strangerHrp.Position.X, plot1Def.entrancePosition.x)
					expect.equal(manager:enforcePlotBoundaries(), 0)

					-- Hub travel works for any player
					expect.truthy(manager:requestVisit(strangerVisitor, "hub").ok)
					expect.equal(strangerHrp.Position.Z, CityWorldConfig.HUB_SPAWN_POSITION.z)

					-- 2. FRIENDS_ONLY mode: verified friend permitted; stranger rejected on RPC & physically ejected from bounds
					local setFriendsOnly = manager:setAccessMode(owner, "FRIENDS_ONLY")
					expect.truthy(setFriendsOnly.ok)
					expect.equal(
						manager.world.plotRefs["plot_1"].accessLabel.Text,
						"ACCESS: FRIENDS ONLY"
					)

					expect.truthy(manager:requestVisit(friendVisitor, "plot_1").ok)
					local strangerDeniedRpc = manager:requestVisit(strangerVisitor, "plot_1")
					expect.falsy(strangerDeniedRpc.ok)
					expect.equal(strangerDeniedRpc.err, "friends_only")

					-- Stranger attempts to walk/CFrame directly into the center of plot_1 -> server boundary guard ejects them
					strangerHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)
					local ejectedFriendsMode = manager:enforcePlotBoundaries()
					expect.equal(
						ejectedFriendsMode,
						1,
						"stranger physically ejected from FRIENDS_ONLY plot"
					)
					expect.equal(strangerHrp.Position.X, plot1Def.safeEjectionPosition.x)
					expect.equal(
						CityWorldConfig.findContainingPlotId(
							strangerHrp.Position.X,
							strangerHrp.Position.Y,
							strangerHrp.Position.Z
						),
						nil
					)
					-- Friend standing inside plot_1 was NOT ejected
					friendHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)
					expect.equal(manager:enforcePlotBoundaries(), 0)

					-- 3. PRIVATE mode: switching to PRIVATE immediately sweeps & ejects even verified friend; owner stays
					ownerHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)
					local setPrivate = manager:setAccessMode(owner, "PRIVATE")
					expect.truthy(setPrivate.ok)
					expect.equal(
						manager.world.plotRefs["plot_1"].accessLabel.Text,
						"ACCESS: PRIVATE"
					)

					-- Friend was standing inside plot_1 when mode flipped to PRIVATE -> automatically ejected to sidewalk!
					expect.equal(friendHrp.Position.X, plot1Def.safeEjectionPosition.x)
					-- Owner standing inside plot_1 remains undisturbed
					expect.equal(ownerHrp.Position.X, plot1Def.center.x)

					local friendDeniedPrivate = manager:requestVisit(friendVisitor, "plot_1")
					expect.falsy(friendDeniedPrivate.ok)
					expect.equal(friendDeniedPrivate.err, "private_plot")
					expect.truthy(manager:requestVisit(owner, "plot_1").ok)
					expect.truthy(#notifications >= 3)

					manager:shutdown()
					for _, plr in { owner, friendVisitor, strangerVisitor, plotlessVisitor } do
						plr.Parent = nil
						DataService:OnPlayerRemoving(plr)
						plr:Destroy()
					end
					worldHolder:Destroy()
				end
			)

			it(
				"persists plot preferences through DataService across rejoins without overwriting existing city/wallet data and handles shutdown",
				function()
					local worldHolder = dm.Instance.new("Folder", dm.workspace)
					worldHolder.Name = "PlotPersistWorld"

					local manager = PlotService.createManager({
						dataService = DataService,
						worldParent = worldHolder,
						buildWorld = true,
					})

					local mayor = dm.createMockPlayer(2301, "PersistentMayor")
					DataService:OnPlayerAdded(mayor)

					-- Populate existing progression, wallet, and cityLayout data first
					expect.truthy(DataService.mutate(mayor, function(draft)
						draft.wallet.cash = 48000
						draft.wallet.lifetimeCashEarned = 60000
						draft.progression.level = 5
						draft.progression.unlockedBlueprints["tower_hq"] = true
						draft.cityLayout.nextUid = 2
						draft.cityLayout.pieces = {
							{ uid = 1, id = "tower_hq", x = 4, z = 4, r = 0, tier = 1 },
						}
					end).ok)

					-- Claim explicit free plot_5 and configure FRIENDS_ONLY permission
					local claim5 = manager:claimPlot(mayor, "plot_5")
					expect.truthy(claim5.ok)
					expect.equal(claim5.value.plotId, "plot_5")
					expect.truthy(manager:setAccessMode(mayor, "FRIENDS_ONLY").ok)

					-- Mayor disconnects -> plot_5 released on server, profile flushed to DataStore
					mayor.Parent = nil
					manager:onPlayerRemoving(mayor)
					DataService:OnPlayerRemoving(mayor)
					mayor:Destroy()

					expect.equal(manager:getPlotState("plot_5").ownerUserId, nil)

					-- Mayor rejoins -> PlotService restores preferred plot_5 & FRIENDS_ONLY while preserving all wallet/city data!
					local mayorRejoined = dm.createMockPlayer(2301, "PersistentMayor")
					DataService:OnPlayerAdded(mayorRejoined)
					manager:onPlayerAdded(mayorRejoined)

					expect.equal(
						manager:getAssignedPlotId(2301),
						"plot_5",
						"preferred plot restored"
					)
					expect.equal(
						manager:getPlotState("plot_5").accessMode,
						"FRIENDS_ONLY",
						"saved permission restored"
					)

					local snap = DataService.getSnapshot(mayorRejoined)
					expect.equal(snap.wallet.cash, 48000)
					expect.equal(snap.progression.level, 5)
					expect.equal(#snap.cityLayout.pieces, 1)
					expect.equal(snap.cityLayout.pieces[1].id, "tower_hq")

					-- Server shutdown (`manager:shutdown()`) releases all active assignments & destroys world cleanly
					manager:shutdown()
					expect.equal(manager:getAssignedPlotId(2301), nil)
					expect.equal(worldHolder:FindFirstChild(CityWorldConfig.WORLD_FOLDER_NAME), nil)

					local postShutdownClaim = manager:claimPlot(mayorRejoined, nil)
					expect.falsy(postShutdownClaim.ok)
					expect.equal(postShutdownClaim.err, "server_shutting_down")

					mayorRejoined.Parent = nil
					DataService:OnPlayerRemoving(mayorRejoined)
					mayorRejoined:Destroy()
					worldHolder:Destroy()
				end
			)

			it(
				"validates Phase 1 RemoteFunctions via ServerNet and mounts provisional Vide PlotHud cleanly",
				function()
					ServerNet.init()
					local remotesFolder =
						dm.ReplicatedStorage:FindFirstChild(Contract.REMOTES_FOLDER_NAME)
					local setPermRemote = remotesFolder:FindFirstChild("SetPlotAccessMode")
					local visitRemote = remotesFolder:FindFirstChild("RequestVisitPlot")
					local getDirRemote = remotesFolder:FindFirstChild("GetPlotDirectory")

					expect.truthy(setPermRemote ~= nil and setPermRemote:IsA("RemoteFunction"))
					expect.truthy(visitRemote ~= nil and visitRemote:IsA("RemoteFunction"))
					expect.truthy(getDirRemote ~= nil and getDirRemote:IsA("RemoteFunction"))

					-- Bind handlers on an isolated dispatcher to verify strict wire input validation & rate limits
					local clockNow = 500.0
					local dispatcher = ServerNet.createDispatcher({
						endpoints = Contract.Endpoints,
						clock = function()
							return clockNow
						end,
						onSecurityWarning = function() end,
					})
					dispatcher:onFunction("SetPlotAccessMode", function(_plr, mode)
						return { acceptedMode = mode }
					end)
					dispatcher:onFunction("RequestVisitPlot", function(_plr, dest)
						return { dest = dest }
					end)

					local rpcPlr = { UserId = 2401, Name = "WireTester" }

					-- Reject invalid access modes, spoofed extra args, and path-traversal plot IDs
					expect.equal(
						dispatcher:dispatchFunction("SetPlotAccessMode", rpcPlr, "SUPER_ADMIN").err,
						"invalid_request"
					)
					expect.equal(
						dispatcher:dispatchFunction("SetPlotAccessMode", rpcPlr, "PUBLIC", "plot_2").err,
						"invalid_request"
					)
					expect.equal(
						dispatcher:dispatchFunction("RequestVisitPlot", rpcPlr, "../exploit").err,
						"invalid_request"
					)

					-- Valid calls pass up to RequestVisitPlot burst capacity (3), 4th is rate_limited
					expect.truthy(
						dispatcher:dispatchFunction("RequestVisitPlot", rpcPlr, "plot_1").ok
					)
					expect.truthy(
						dispatcher:dispatchFunction("RequestVisitPlot", rpcPlr, "plot_2").ok
					)
					expect.truthy(dispatcher:dispatchFunction("RequestVisitPlot", rpcPlr, "hub").ok)
					expect.equal(
						dispatcher:dispatchFunction("RequestVisitPlot", rpcPlr, "plot_3").err,
						"rate_limited"
					)

					-- Mount provisional Vide PlotHud & verify reactive updates + button interactions
					local Vide = Theme.Vide
					local assignedSrc = Vide.source("plot_2" :: string?)
					local plotsSrc = Vide.source({
						{
							plotId = "plot_1",
							index = 1,
							label = "Plot 1 — North Ave West",
							avenue = "North",
							ownerUserId = nil,
							ownerName = nil,
							accessMode = "PUBLIC",
						},
						{
							plotId = "plot_2",
							index = 2,
							label = "Plot 2 — North Ave East",
							avenue = "North",
							ownerUserId = 2401,
							ownerName = "WireTester",
							accessMode = "PUBLIC",
						},
					})
					local dirOpenSrc = Vide.source(false)
					local notifSrc = Vide.source({
						category = "plot_assigned",
						message = "Assigned Plot 2",
						visible = true,
					})

					local selectedMode = nil
					local visitedTarget = nil
					local mockPlayerGui = dm.Instance.new("Folder", dm.workspace)
					mockPlayerGui.Name = "MockPlayerGui"

					local unmount = PlotHud.mount(mockPlayerGui, {
						assignedPlotId = assignedSrc,
						plots = plotsSrc,
						directoryOpen = dirOpenSrc,
						notification = notifSrc,
						onSelectAccessMode = function(m)
							selectedMode = m
						end,
						onRequestVisit = function(dest)
							visitedTarget = dest
						end,
						onToggleDirectory = function()
							dirOpenSrc(not dirOpenSrc())
						end,
					})

					local hudGui = mockPlayerGui:FindFirstChild("MCT_PlotHud")
					expect.truthy(hudGui ~= nil and hudGui:IsA("ScreenGui"))

					local card = hudGui:FindFirstChild("MyPlotCard")
					expect.equal(card.AssignedPlotTitle.Text, "Plot 2 — North Ave East")
					expect.equal(card.PlotOwnerLabel.Text, "Owner: WireTester")
					expect.equal(card.AccessStatusBadge.AccessBadgeText.Text, "PUBLIC")

					-- Simulate clicking Private button & Hub button & Directory toggle
					card.PermissionSelectorRow.PermBtn_PRIVATE.Activated:Fire()
					expect.equal(selectedMode, "PRIVATE")

					card.QuickActionsRow.GoHubButton.Activated:Fire()
					expect.equal(visitedTarget, "hub")

					expect.falsy(hudGui.CityPlotDirectoryDrawer.Visible)
					card.QuickActionsRow.ToggleDirectoryButton.Activated:Fire()
					expect.truthy(hudGui.CityPlotDirectoryDrawer.Visible)

					unmount()
					mockPlayerGui:Destroy()
				end
			)
		end
	)
end
