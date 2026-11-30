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

			it(
				"resolves Player:IsFriendsWithAsync outside Heartbeat, deduplicates concurrent lookups, caches allow/deny with TTL, fails closed on unknown, and cleans up on leave",
				function()
					local simClock = 1000.0
					local apiCallCount = 0
					local shouldThrowError = false
					local yieldQueue: { { thread: thread, visitorId: number, ownerId: number } } =
						{}
					local yieldMode = true

					dm.setFriendsAsyncInterceptor(function(plr, ownerUserId)
						apiCallCount += 1
						if shouldThrowError then
							error("Simulated Roblox Friends web service failure")
						end
						if yieldMode then
							table.insert(yieldQueue, {
								thread = coroutine.running(),
								visitorId = plr.UserId,
								ownerId = ownerUserId,
							})
							return coroutine.yield()
						end
						return plr.UserId == 3102 and ownerUserId == 3101
					end)

					local manager = PlotService.createManager({
						dataService = DataService,
						buildWorld = false,
						friendshipCacheTtlSeconds = 30.0,
						clock = function()
							return simClock
						end,
					})

					local owner = dm.createMockPlayer(3101, "AsyncOwner")
					local friendPlr = dm.createMockPlayer(3102, "AsyncFriend")
					local strangerPlr = dm.createMockPlayer(3103, "AsyncStranger")

					-- Confirm deprecated Player:IsFriendsWith() is forbidden
					expect.throws(function()
						owner:IsFriendsWith(3102)
					end, "deprecated IsFriendsWith must throw")

					local _ownerChar, ownerHrp = attachCharacter(owner)
					local _friendChar, friendHrp = attachCharacter(friendPlr)
					local _strangerChar, strangerHrp = attachCharacter(strangerPlr)

					DataService:OnPlayerAdded(owner)
					DataService:OnPlayerAdded(friendPlr)
					DataService:OnPlayerAdded(strangerPlr)

					expect.truthy(manager:claimPlot(owner, "plot_1").ok)
					local plot1Def = CityWorldConfig.getPlotDefinition("plot_1")

					-- Switch plot_1 to FRIENDS_ONLY while yieldMode=true:
					-- Background warmup starts 2 async lookups (3102->3101 and 3103->3101) outside Heartbeat, both currently suspended in flight.
					expect.truthy(manager:setAccessMode(owner, "FRIENDS_ONLY").ok)
					expect.equal(apiCallCount, 2, "two initial background warmups started")
					expect.equal(#yieldQueue, 2, "both lookups suspended asynchronously")

					-- 1. Unknown (in-flight) friendship status MUST fail closed synchronously, and Heartbeat MUST NOT yield or call IsFriendsWithAsync!
					expect.equal(manager:getCachedFriendship(3102, 3101), nil)
					local canEnterWhilePending, pendingReason =
						manager:canPlayerEnterPlot(friendPlr, "plot_1")
					expect.falsy(canEnterWhilePending, "unknown friendship fails closed")
					expect.equal(pendingReason, "friends_only")

					friendHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)
					ownerHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)

					local callsBeforeHeartbeat = apiCallCount
					local hbCo = coroutine.create(function()
						dm.stepHeartbeat(0.05)
					end)
					local hbOk, hbErr = coroutine.resume(hbCo)
					expect.truthy(hbOk, tostring(hbErr))
					expect.equal(
						coroutine.status(hbCo),
						"dead",
						"Heartbeat enforcement never yields"
					)
					expect.equal(
						apiCallCount,
						callsBeforeHeartbeat,
						"Heartbeat never calls Player:IsFriendsWithAsync"
					)
					expect.equal(
						friendHrp.Position.X,
						plot1Def.safeEjectionPosition.x,
						"uncached visitor ejected fail-closed during Heartbeat"
					)
					expect.equal(
						ownerHrp.Position.X,
						plot1Def.center.x,
						"owner always stays on FRIENDS_ONLY plot"
					)

					-- 2. Concurrent lookup deduplication: launch two concurrent requestVisit calls + warmFriendshipAsync while (3102, 3101) is STILL in flight!
					local visitResults: { any } = {}
					for idx = 1, 2 do
						local co = coroutine.create(function()
							visitResults[idx] = manager:requestVisit(friendPlr, "plot_1")
						end)
						assert(coroutine.resume(co))
						expect.equal(
							coroutine.status(co),
							"suspended",
							"requestVisit yields cleanly outside Heartbeat awaiting in-flight lookup"
						)
					end
					manager:warmFriendshipAsync(friendPlr, 3101)
					expect.equal(
						apiCallCount,
						2,
						"concurrent requestVisit + warmFriendshipAsync deduplicated into existing lookup"
					)

					-- Resolve both suspended IsFriendsWithAsync calls (friendPlr=true, strangerPlr=false)
					local pendingBatch = table.clone(yieldQueue)
					table.clear(yieldQueue)
					for _, item in pendingBatch do
						local answer = (item.visitorId == 3102 and item.ownerId == 3101)
						assert(coroutine.resume(item.thread, answer))
					end

					-- Both deduplicated requestVisit callers resumed with ok=true!
					expect.truthy(visitResults[1] ~= nil and visitResults[1].ok)
					expect.truthy(visitResults[2] ~= nil and visitResults[2].ok)
					expect.equal(friendHrp.Position.X, plot1Def.entrancePosition.x)

					-- 3. Cached allow/deny decisions: zero additional API calls while within TTL
					expect.equal(manager:getCachedFriendship(3102, 3101), true)
					expect.equal(manager:getCachedFriendship(3103, 3101), false)
					expect.equal(manager:getFriendshipCacheSize(), 2)

					local callsAfterCacheWarm = apiCallCount
					local friendAllowedCached = manager:canPlayerEnterPlot(friendPlr, "plot_1")
					local strangerAllowedCached, strangerReason =
						manager:canPlayerEnterPlot(strangerPlr, "plot_1")
					expect.truthy(friendAllowedCached)
					expect.falsy(strangerAllowedCached)
					expect.equal(strangerReason, "friends_only")

					-- Repeated requestVisit & Heartbeat steps use cached true/false without calling API
					expect.truthy(manager:requestVisit(friendPlr, "plot_1").ok)
					expect.falsy(manager:requestVisit(strangerPlr, "plot_1").ok)
					friendHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)
					strangerHrp.Position = dm.Vector3.new(plot1Def.center.x, 3.5, plot1Def.center.z)
					dm.stepHeartbeat(0.05)
					expect.equal(
						friendHrp.Position.X,
						plot1Def.center.x,
						"cached friend stays inside plot"
					)
					expect.equal(
						strangerHrp.Position.X,
						plot1Def.safeEjectionPosition.x,
						"cached non-friend ejected"
					)
					expect.equal(
						apiCallCount,
						callsAfterCacheWarm,
						"cached allow/deny made zero extra API calls"
					)

					-- 4. Cache expiration policy: advance clock past 30s TTL -> entry expires & fails closed until refreshed outside Heartbeat
					simClock += 31.0
					expect.equal(manager:getCachedFriendship(3102, 3101), nil)
					expect.equal(manager:getFriendshipCacheSize(), 0)

					dm.stepHeartbeat(0.05)
					expect.equal(
						friendHrp.Position.X,
						plot1Def.safeEjectionPosition.x,
						"expired friendship cache entry fails closed in Heartbeat without calling API"
					)
					expect.equal(apiCallCount, callsAfterCacheWarm)

					-- 5. API failure -> unknown friendship result fails closed
					yieldMode = false
					shouldThrowError = true
					local errVisit = manager:requestVisit(friendPlr, "plot_1")
					expect.falsy(errVisit.ok, "throwing IsFriendsWithAsync fails closed")
					expect.equal(errVisit.err, "friends_only")
					expect.equal(manager:getCachedFriendship(3102, 3101), nil)

					-- Recover API -> refresh cache outside Heartbeat, then verify cleanup when players leave
					shouldThrowError = false
					expect.truthy(manager:requestVisit(friendPlr, "plot_1").ok)
					expect.equal(manager:getCachedFriendship(3102, 3101), true)
					expect.equal(manager:getFriendshipCacheSize(), 1)

					-- Start an in-flight lookup for strangerPlr, then disconnect strangerPlr mid-flight to verify stale result cannot populate cache
					yieldMode = true
					manager:warmFriendshipAsync(strangerPlr, 3101)
					expect.equal(#yieldQueue, 1)
					local staleItem = yieldQueue[1]
					table.clear(yieldQueue)

					strangerPlr.Parent = nil
					manager:onPlayerRemoving(strangerPlr)
					DataService:OnPlayerRemoving(strangerPlr)
					assert(coroutine.resume(staleItem.thread, true))
					expect.equal(
						manager:getCachedFriendship(3103, 3101),
						nil,
						"disconnected player's in-flight lookup never populates cache"
					)

					-- Disconnect friendPlr (plotless visitor) -> cleans up (3102, 3101) cache entry
					friendPlr.Parent = nil
					manager:onPlayerRemoving(friendPlr)
					DataService:OnPlayerRemoving(friendPlr)
					expect.equal(manager:getCachedFriendship(3102, 3101), nil)
					expect.equal(manager:getFriendshipCacheSize(), 0)

					-- Re-add a visitor, cache entry against owner, then disconnect owner -> cleans up all entries keyed by ownerUserId
					yieldMode = false
					local lateFriend = dm.createMockPlayer(3102, "AsyncFriendRejoined")
					DataService:OnPlayerAdded(lateFriend)
					expect.truthy(manager:requestVisit(lateFriend, "plot_1").ok)
					expect.equal(manager:getFriendshipCacheSize(), 1)

					owner.Parent = nil
					manager:onPlayerRemoving(owner)
					DataService:OnPlayerRemoving(owner)
					expect.equal(
						manager:getFriendshipCacheSize(),
						0,
						"owner disconnect cleans up cached friendship entries"
					)

					dm.setFriendsAsyncInterceptor(nil)
					manager:shutdown()
					lateFriend.Parent = nil
					DataService:OnPlayerRemoving(lateFriend)
					owner:Destroy()
					friendPlr:Destroy()
					strangerPlr:Destroy()
					lateFriend:Destroy()
				end
			)

			it(
				"aborts plot claim cleanly when persistence mutation fails, leaving plot available with zero partial ownership",
				function()
					local failNextMutate = true
					local failingDataService = {
						ProfileReleasing = nil,
						isLoaded = function(plr)
							return DataService.isLoaded(plr)
						end,
						getSnapshot = function(plr)
							return DataService.getSnapshot(plr)
						end,
						mutate = function(plr, mutator)
							if failNextMutate then
								return {
									ok = false,
									err = "schema_violation:simulated_persistence_failure",
								}
							end
							return DataService.mutate(plr, mutator)
						end,
					}

					local worldHolder = dm.Instance.new("Folder", dm.workspace)
					worldHolder.Name = "FailedMutateWorld"
					local manager = PlotService.createManager({
						dataService = failingDataService,
						worldParent = worldHolder,
						buildWorld = true,
					})

					local p1 = dm.createMockPlayer(3201, "PersistenceFailMayor")
					local p2 = dm.createMockPlayer(3202, "HealthyMayor")
					DataService:OnPlayerAdded(p1)
					DataService:OnPlayerAdded(p2)

					-- 1. Failed mutation during claimPlot returns persistence_failed error and commits ZERO ownership state
					local failedClaim = manager:claimPlot(p1, "plot_1")
					expect.falsy(failedClaim.ok)
					expect.truthy(
						string.find(tostring(failedClaim.err), "^persistence_failed:") ~= nil,
						"returns persistence_failed error"
					)
					expect.equal(
						manager:getAssignedPlotId(3201),
						nil,
						"no plot assigned to p1 after failed mutation"
					)
					expect.equal(
						manager:getPlotState("plot_1").ownerUserId,
						nil,
						"plot_1 remains unclaimed"
					)
					expect.equal(
						manager.world.plotRefs["plot_1"].ownerLabel.Text,
						"UNCLAIMED",
						"world signage untouched"
					)

					-- 2. Because plot_1 was not partially claimed, HealthyMayor immediately claims plot_1 once persistence works
					failNextMutate = false
					local p2Claim = manager:claimPlot(p2, "plot_1")
					expect.truthy(p2Claim.ok, "plot_1 remained available after failed claim")
					expect.equal(p2Claim.value.plotId, "plot_1")
					expect.equal(manager:getPlotState("plot_1").ownerUserId, 3202)

					-- 3. p1 was not left in a phantom duplicate_claim state and can now cleanly claim the next free plot (plot_2)
					local p1Retry = manager:claimPlot(p1, nil)
					expect.truthy(p1Retry.ok, "p1 cleanly claims plot_2 after persistence recovers")
					expect.equal(p1Retry.value.plotId, "plot_2")
					expect.equal(manager:getAssignedPlotId(3201), "plot_2")

					manager:shutdown()
					for _, plr in { p1, p2 } do
						plr.Parent = nil
						DataService:OnPlayerRemoving(plr)
						plr:Destroy()
					end
					worldHolder:Destroy()
				end
			)

			it(
				"orients teleported characters horizontally toward Hub, North, South, East, and West across all 8 plot entrances and ejections",
				function()
					local function expectNear(actual: number, expected: number, label: string)
						expect.truthy(
							math.abs(actual - expected) < 1e-5,
							string.format("%s: expected ~%.4f, got %.4f", label, expected, actual)
						)
					end

					-- Confirm harness CFrame.lookAt validates look-target arguments and rejects coincident vectors
					expect.throws(function()
						dm.CFrame.lookAt(dm.Vector3.new(10, 3.5, 20), dm.Vector3.new(10, 3.5, 20))
					end, "coincident CFrame.lookAt must throw")

					local manager = PlotService.createManager({
						dataService = DataService,
						buildWorld = false,
					})

					-- Claim all 8 plots so every entrance orientation (North, South, East, West) is exercised
					local owners = {}
					for idx = 1, 8 do
						local ownerPlr = dm.createMockPlayer(3300 + idx, "OrientOwner_" .. idx)
						DataService:OnPlayerAdded(ownerPlr)
						expect.truthy(manager:claimPlot(ownerPlr, string.format("plot_%d", idx)).ok)
						table.insert(owners, ownerPlr)
					end

					local traveler = dm.createMockPlayer(3399, "CardinalTraveler")
					local travelerChar, travelerHrp =
						attachCharacter(traveler, dm.Vector3.new(120, 3.5, -40))
					DataService:OnPlayerAdded(traveler)

					-- 1. Verify Hub travel destination, exact CFrame look-target, and North horizontal orientation (0, 0, -1)
					local hubVisit = manager:requestVisit(traveler, "hub")
					expect.truthy(hubVisit.ok)
					local hubCf = travelerChar:GetPivot()
					expectNear(hubCf.Position.X, CityWorldConfig.HUB_SPAWN_POSITION.x, "hub pos X")
					expectNear(hubCf.Position.Y, CityWorldConfig.HUB_SPAWN_POSITION.y, "hub pos Y")
					expectNear(hubCf.Position.Z, CityWorldConfig.HUB_SPAWN_POSITION.z, "hub pos Z")
					expect.truthy(hubCf.LookAtTarget ~= nil, "hub LookAtTarget recorded")
					expectNear(
						hubCf.LookAtTarget.X,
						CityWorldConfig.HUB_SPAWN_LOOK_TARGET.x,
						"hub lookAt X"
					)
					expectNear(
						hubCf.LookAtTarget.Y,
						CityWorldConfig.HUB_SPAWN_POSITION.y,
						"hub lookAt Y matches pos.y"
					)
					expectNear(
						hubCf.LookAtTarget.Z,
						CityWorldConfig.HUB_SPAWN_LOOK_TARGET.z,
						"hub lookAt Z"
					)
					expectNear(hubCf.LookVector.X, 0, "hub faces North X=0")
					expectNear(hubCf.LookVector.Y, 0, "hub faces horizontally Y=0")
					expectNear(hubCf.LookVector.Z, -1, "hub faces North Z=-1")

					-- 2. Verify all 8 plot entrance destinations, CFrame look-targets, and North/South/East/West facing vectors
					local expectedCardinals: {
						[string]: { dir: string, lx: number, lz: number },
					} =
						{
							plot_1 = { dir = "West", lx = -1, lz = 0 },
							plot_2 = { dir = "East", lx = 1, lz = 0 },
							plot_3 = { dir = "North", lx = 0, lz = -1 },
							plot_4 = { dir = "South", lx = 0, lz = 1 },
							plot_5 = { dir = "East", lx = 1, lz = 0 },
							plot_6 = { dir = "West", lx = -1, lz = 0 },
							plot_7 = { dir = "South", lx = 0, lz = 1 },
							plot_8 = { dir = "North", lx = 0, lz = -1 },
						}

					local seenDirections: { [string]: number } = {}
					for idx = 1, 8 do
						local pid = string.format("plot_%d", idx)
						local def = CityWorldConfig.getPlotDefinition(pid)
						local expected = expectedCardinals[pid]

						local res = manager:requestVisit(traveler, pid)
						expect.truthy(res.ok, "visit succeeded for " .. pid)

						local cf = travelerChar:GetPivot()
						expectNear(cf.Position.X, def.entrancePosition.x, pid .. " dest X")
						expectNear(cf.Position.Y, def.entrancePosition.y, pid .. " dest Y")
						expectNear(cf.Position.Z, def.entrancePosition.z, pid .. " dest Z")

						expect.truthy(cf.LookAtTarget ~= nil, pid .. " LookAtTarget recorded")
						expectNear(cf.LookAtTarget.X, def.entranceLookTarget.x, pid .. " lookAt X")
						expectNear(
							cf.LookAtTarget.Y,
							def.entrancePosition.y,
							pid .. " lookAt Y uses pos.y"
						)
						expectNear(cf.LookAtTarget.Z, def.entranceLookTarget.z, pid .. " lookAt Z")

						expectNear(cf.LookVector.X, expected.lx, pid .. " LookVector.X")
						expectNear(cf.LookVector.Y, 0, pid .. " horizontal LookVector.Y=0")
						expectNear(cf.LookVector.Z, expected.lz, pid .. " LookVector.Z")
						expectNear(cf.UpVector.Y, 1, pid .. " upright UpVector.Y=1")

						seenDirections[expected.dir] = (seenDirections[expected.dir] or 0) + 1
					end

					expect.equal(
						seenDirections.North,
						2,
						"two North-facing plot entrances verified"
					)
					expect.equal(
						seenDirections.South,
						2,
						"two South-facing plot entrances verified"
					)
					expect.equal(seenDirections.East, 2, "two East-facing plot entrances verified")
					expect.equal(seenDirections.West, 2, "two West-facing plot entrances verified")

					-- 3. Verify horizontal facing preservation when lookAt.y ~= pos.y (ejection aims at elevated signPosition y=6.5 from y=3.5)
					local p3Def = CityWorldConfig.getPlotDefinition("plot_3")
					expect.truthy(p3Def.signPosition.y ~= p3Def.safeEjectionPosition.y)
					expect.truthy(manager:setAccessMode(owners[3], "PRIVATE").ok)

					travelerHrp.Position = dm.Vector3.new(p3Def.center.x, 3.5, p3Def.center.z)
					expect.equal(manager:enforcePlotBoundaries(), 1)

					local ejCf = travelerChar:GetPivot()
					expectNear(ejCf.Position.X, p3Def.safeEjectionPosition.x, "eject pos X")
					expectNear(ejCf.Position.Y, p3Def.safeEjectionPosition.y, "eject pos Y")
					expectNear(ejCf.Position.Z, p3Def.safeEjectionPosition.z, "eject pos Z")
					expectNear(ejCf.LookAtTarget.X, p3Def.signPosition.x, "eject lookAt X")
					expectNear(
						ejCf.LookAtTarget.Y,
						p3Def.safeEjectionPosition.y,
						"eject lookAt Y flattened to pos.y"
					)
					expectNear(ejCf.LookAtTarget.Z, p3Def.signPosition.z, "eject lookAt Z")
					expectNear(ejCf.LookVector.Y, 0, "ejected character stays strictly horizontal")

					manager:shutdown()
					for _, ownerPlr in owners do
						ownerPlr.Parent = nil
						DataService:OnPlayerRemoving(ownerPlr)
						ownerPlr:Destroy()
					end
					traveler.Parent = nil
					DataService:OnPlayerRemoving(traveler)
					traveler:Destroy()
				end
			)
		end
	)
end
