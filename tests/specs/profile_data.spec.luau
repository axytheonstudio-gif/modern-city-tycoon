--!nonstrict
return function(dm, describe, expect)
	local Shared = dm.ReplicatedStorage.Shared
	local Server = dm.ServerScriptService.Server

	local ProfileSchema = dm.requireModule(Shared.Data.ProfileSchema)
	local ProfileMigrations = dm.requireModule(Shared.Data.ProfileMigrations)
	local ProfileStore = dm.requireModule(Server.Vendor.ProfileStore)
	local DataService = dm.requireModule(Server.Services.DataService)

	describe("Versioned Player Data Schema & Safe Migrations", function(it)
		it("deep-clones defaults so nested tables never bleed across players", function()
			local p1 = ProfileSchema.createDefault()
			local p2 = ProfileSchema.createDefault()

			p1.wallet.cash = 5000
			p1.progression.unlockedBlueprints["cafe"] = true
			table.insert(p1.cityLayout.pieces, {
				uid = 1,
				id = "cafe",
				x = 2,
				z = 3,
				r = 0,
				tier = 1,
			})
			p1.cityLayout.nextUid = 2

			expect.equal(p2.wallet.cash, 0)
			expect.equal(p2.progression.unlockedBlueprints["cafe"], nil)
			expect.equal(#p2.cityLayout.pieces, 0)
			expect.equal(p2.cityLayout.nextUid, 1)

			expect.truthy((ProfileSchema.validate(p1)))
			expect.truthy((ProfileSchema.validate(p2)))
		end)

		it(
			"rejects negative currency, NaN values, duplicate piece UIDs, and invalid nextUid",
			function()
				local badCash = ProfileSchema.createDefault()
				badCash.wallet.cash = -10
				expect.falsy((ProfileSchema.validate(badCash)))

				local nanXp = ProfileSchema.createDefault()
				nanXp.progression.xp = 0 / 0
				expect.falsy((ProfileSchema.validate(nanXp)))

				local dupUid = ProfileSchema.createDefault()
				dupUid.cityLayout.nextUid = 5
				dupUid.cityLayout.pieces = {
					{ uid = 1, id = "house", x = 0, z = 0, r = 0, tier = 1 },
					{ uid = 1, id = "shop", x = 4, z = 0, r = 0, tier = 1 },
				}
				expect.falsy((ProfileSchema.validate(dupUid)))

				local staleNextUid = ProfileSchema.createDefault()
				staleNextUid.cityLayout.nextUid = 2
				staleNextUid.cityLayout.pieces = {
					{ uid = 2, id = "house", x = 0, z = 0, r = 0, tier = 1 },
				}
				expect.falsy((ProfileSchema.validate(staleNextUid)))
			end
		)

		it(
			"migrates legacy v0 data, runs multi-step migrations non-destructively, and blocks future versions",
			function()
				local legacyRaw = {
					cash = 1250,
				}
				local migrated = ProfileMigrations.migrateAndValidate(legacyRaw)
				expect.truthy(migrated.ok)
				expect.equal(migrated.value.schemaVersion, ProfileSchema.CURRENT_SCHEMA_VERSION)
				expect.equal(migrated.value.wallet.cash, 1250)
				expect.equal(migrated.value.wallet.lifetimeCashEarned, 1250)
				expect.equal(migrated.value.plotPreferences.defaultAccessMode, "PUBLIC")
				expect.equal(migrated.value.plotPreferences.preferredPlotIndex, 0)
				expect.equal(legacyRaw.schemaVersion, nil)
				expect.equal(legacyRaw.cash, 1250)

				-- Verify Phase 0 v1 -> Phase 1 v2 migration preserves 100% of existing player data
				local existingV1 = {
					schemaVersion = 1,
					wallet = { cash = 24500, lifetimeCashEarned = 40000 },
					progression = {
						level = 4,
						xp = 950,
						unlockedBlueprints = { cafe_t1 = true, clinic_t1 = true },
						completedMilestones = { first_shop = 1700000100 },
					},
					cityLayout = {
						nextUid = 3,
						pieces = {
							{ uid = 1, id = "cafe_t1", x = 2, z = 4, r = 1, tier = 1 },
							{ uid = 2, id = "clinic_t1", x = 8, z = 4, r = 0, tier = 2 },
						},
					},
					garage = {
						ownedVehicles = {
							sedan_std = { vehicleId = "sedan_std", acquiredAt = 1700000200 },
						},
					},
					settings = {
						musicMuted = true,
						sfxMuted = false,
						reducedMotion = true,
						mobileSteeringMode = "Tilt",
					},
					processedReceipts = { "rcpt_legacy_99" },
				}
				local v1ToV2 = ProfileMigrations.migrateAndValidate(existingV1)
				expect.truthy(v1ToV2.ok)
				expect.equal(v1ToV2.value.schemaVersion, 2)
				expect.equal(v1ToV2.value.wallet.cash, 24500)
				expect.equal(v1ToV2.value.progression.level, 4)
				expect.equal(#v1ToV2.value.cityLayout.pieces, 2)
				expect.equal(v1ToV2.value.garage.ownedVehicles.sedan_std.vehicleId, "sedan_std")
				expect.equal(v1ToV2.value.processedReceipts[1], "rcpt_legacy_99")
				expect.equal(v1ToV2.value.plotPreferences.defaultAccessMode, "PUBLIC")
				expect.equal(v1ToV2.value.plotPreferences.preferredPlotIndex, 0)

				local futureProfile = ProfileSchema.createDefault()
				futureProfile.schemaVersion = 99
				local futureRes = ProfileMigrations.migrateAndValidate(futureProfile)
				expect.falsy(futureRes.ok)

				local v2Input = ProfileSchema.createDefault()
				v2Input.wallet.cash = 777
				local failingSteps = {
					[2] = function(draft)
						draft.wallet.cash = 999999
						error("simulated migration crash")
					end,
				}
				local crashRes = ProfileMigrations.migrateAndValidate(v2Input, failingSteps, 3)
				expect.falsy(crashRes.ok)
				expect.equal(v2Input.wallet.cash, 777)

				v2Input.processedReceipts = { "rcpt_001" }
				local snap = ProfileSchema.toClientSnapshot(v2Input)
				expect.equal((snap :: any).processedReceipts, nil)
				expect.equal(snap.wallet.cash, 777)
			end
		)
	end)

	describe("ProfileStore & DataService Full Lifecycle Integration", function(it)
		DataService:Init()
		DataService:Start()

		it(
			"handles player join, atomic mutation, rollback on invalid state, leave save, and rejoin persistence",
			function()
				expect.equal(ProfileStore.DataStoreState, "Access", "ProfileStore live DataStore")

				local loadedSnapshots = {}
				local releasedUserIds = {}

				local connLoad = DataService.ProfileLoaded:Connect(function(plr, snap)
					loadedSnapshots[plr.UserId] = snap
				end)
				local connRel = DataService.ProfileReleasing:Connect(function(plr)
					table.insert(releasedUserIds, plr.UserId)
				end)

				local player1 = dm.createMockPlayer(1001, "MayorAlice")
				DataService:OnPlayerAdded(player1)

				expect.truthy(DataService.isLoaded(player1), "player1 active after join")
				expect.truthy(loadedSnapshots[1001] ~= nil, "ProfileLoaded fired")
				expect.equal(loadedSnapshots[1001].wallet.cash, 0)
				expect.equal((loadedSnapshots[1001] :: any).processedReceipts, nil)

				-- Verify backing DataStore holds active session lock & GDPR UserId
				local rawEntry = dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1001"]
				expect.truthy(rawEntry ~= nil, "DataStore entry created")
				expect.truthy(
					type(rawEntry.Data.MetaData.ActiveSession) == "table",
					"ActiveSession lock acquired"
				)

				-- Invalid mutation (negative cash) rolls back cleanly
				local badMutate = DataService.mutate(player1, function(draft)
					draft.wallet.cash = -500
				end)
				expect.falsy(badMutate.ok)
				expect.equal(DataService.getSnapshot(player1).wallet.cash, 0)

				-- Crashing mutation rolls back cleanly
				local crashMutate = DataService.mutate(player1, function(draft)
					draft.wallet.cash = 999999
					error("simulated service failure")
				end)
				expect.falsy(crashMutate.ok)
				expect.equal(DataService.getSnapshot(player1).wallet.cash, 0)

				-- Authoritative valid mutation commits
				local okMutate = DataService.mutate(player1, function(draft)
					draft.wallet.cash = 15000
					draft.wallet.lifetimeCashEarned = 15000
					draft.progression.unlockedBlueprints["bakery_t1"] = true
					table.insert(draft.processedReceipts, "receipt_secret_01")
				end)
				expect.truthy(okMutate.ok)
				expect.equal(okMutate.value.wallet.cash, 15000)
				expect.equal((okMutate.value :: any).processedReceipts, nil)

				-- Player leaves -> session ends cleanly, saves to DataStore, clears ActiveSession lock
				player1.Parent = nil
				DataService:OnPlayerRemoving(player1)
				expect.falsy(DataService.isLoaded(player1), "inactive after leave")
				expect.equal(releasedUserIds[1], 1001)

				local savedAfterLeave = dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1001"]
				expect.equal(savedAfterLeave.Data.Data.wallet.cash, 15000)
				expect.equal(
					savedAfterLeave.Data.Data.progression.unlockedBlueprints["bakery_t1"],
					true
				)
				expect.equal(savedAfterLeave.Data.MetaData.ActiveSession, nil, "lock released")
				expect.equal(savedAfterLeave.UserIds[1], 1001, "GDPR UserId tagged")

				-- Rejoin loads persisted data seamlessly
				local player1Rejoin = dm.createMockPlayer(1001, "MayorAlice")
				DataService:OnPlayerAdded(player1Rejoin)
				expect.truthy(DataService.isLoaded(player1Rejoin))
				local rejoinSnap = DataService.getSnapshot(player1Rejoin)
				expect.equal(rejoinSnap.wallet.cash, 15000)
				expect.equal(rejoinSnap.progression.unlockedBlueprints["bakery_t1"], true)
				expect.equal(
					dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1001"].Data.MetaData.SessionLoadCount,
					2
				)

				connLoad:Disconnect()
				connRel:Disconnect()
			end
		)

		it(
			"migrates legacy v0 DataStore profiles on join and safely kicks without overwriting future-schema profiles",
			function()
				local rawStore = dm.DataStoreService:GetDataStore("MCT_PlayerProfiles_v1")

				-- Seed legacy v0 profile record in ProfileStore envelope format
				rawStore:SetAsync("Player_1002", {
					Data = { cash = 4250 },
					MetaData = {
						ProfileCreateTime = 1699000000,
						SessionLoadCount = 1,
						ActiveSession = nil,
						ForceLoadSession = nil,
						LastUpdate = 1699000000,
					},
					GlobalUpdates = { 0, {} },
				})

				local legacyPlayer = dm.createMockPlayer(1002, "LegacyBuilder")
				DataService:OnPlayerAdded(legacyPlayer)
				expect.truthy(DataService.isLoaded(legacyPlayer))
				expect.equal(DataService.getSnapshot(legacyPlayer).wallet.cash, 4250)
				expect.equal(
					DataService.getSnapshot(legacyPlayer).schemaVersion,
					ProfileSchema.CURRENT_SCHEMA_VERSION
				)

				-- Seed future schemaVersion = 99 profile record
				local futureData = ProfileSchema.createDefault()
				futureData.schemaVersion = 99
				futureData.wallet.cash = 88888
				rawStore:SetAsync("Player_1003", {
					Data = futureData,
					MetaData = {
						ProfileCreateTime = 1699000000,
						SessionLoadCount = 5,
						ActiveSession = nil,
						ForceLoadSession = nil,
						LastUpdate = 1699000000,
					},
					GlobalUpdates = { 0, {} },
				})

				local futurePlayer = dm.createMockPlayer(1003, "FutureTraveler")
				DataService:OnPlayerAdded(futurePlayer)

				expect.falsy(DataService.isLoaded(futurePlayer), "future profile must not activate")
				expect.truthy(futurePlayer.__kicked, "player kicked safely on incompatible schema")
				-- Crucially, future-version data must NOT be overwritten with v1 defaults!
				local preserved = dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1003"]
				expect.equal(preserved.Data.Data.schemaVersion, 99)
				expect.equal(preserved.Data.Data.wallet.cash, 88888)
				expect.equal(preserved.Data.MetaData.ActiveSession, nil)
			end
		)

		it(
			"handles external session closure (MessagingService cross-server steal) and kicks stale server player",
			function()
				-- MayorAlice (UserId 1001) is currently active from previous test with SessionLoadCount = 2
				local activeAlice = nil
				for _, plr in dm.Players:GetPlayers() do
					if plr.UserId == 1001 then
						activeAlice = plr
						break
					end
				end
				expect.truthy(activeAlice ~= nil and DataService.isLoaded(activeAlice))

				local aliceRecord = dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1001"].Data
				local sessionGuid = aliceRecord.MetaData.ActiveSession[3]
				local loadCount = aliceRecord.MetaData.SessionLoadCount

				local releasedOnSteal = false
				local conn = DataService.ProfileReleasing:Connect(function(plr)
					if plr.UserId == 1001 then
						releasedOnSteal = true
					end
				end)

				-- Advance virtual clock >6s so MessagingService reaction guard accepts cross-server signal
				dm.advanceClock(10.0)
				dm.MessagingService:PublishAsync("PS_" .. sessionGuid, {
					LoadCount = loadCount,
					EndSession = true,
				})

				expect.truthy(releasedOnSteal, "ProfileReleasing fired on external session end")
				expect.falsy(DataService.isLoaded(activeAlice), "session marked inactive")
				expect.truthy(activeAlice.__kicked, "stale server player kicked on session end")
				expect.equal(
					dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1001"].Data.MetaData.ActiveSession,
					nil,
					"ActiveSession lock cleared for other server"
				)

				conn:Disconnect()
			end
		)

		it(
			"flushes and releases all active sessions during game:BindToClose server shutdown",
			function()
				-- Player 1002 (LegacyBuilder) is still active; add Player 1004 as a second active player
				local builder1002 = nil
				for _, plr in dm.Players:GetPlayers() do
					if plr.UserId == 1002 then
						builder1002 = plr
						break
					end
				end
				expect.truthy(builder1002 ~= nil and DataService.isLoaded(builder1002))

				local player4 = dm.createMockPlayer(1004, "ShutdownTester")
				DataService:OnPlayerAdded(player4)
				expect.truthy(DataService.isLoaded(player4))

				-- Mutate both in-memory profiles WITHOUT calling OnPlayerRemoving
				expect.truthy(DataService.mutate(builder1002, function(draft)
					draft.wallet.cash = 9800
				end).ok)
				expect.truthy(DataService.mutate(player4, function(draft)
					draft.wallet.cash = 3300
				end).ok)

				-- Trigger server shutdown (`game:BindToClose`)
				dm.triggerBindToClose()

				expect.truthy(ProfileStore.IsClosing, "ProfileStore marked IsClosing")
				expect.falsy(DataService.isLoaded(builder1002), "1002 released on shutdown")
				expect.falsy(DataService.isLoaded(player4), "1004 released on shutdown")

				-- Verify both profiles flushed final mutated state and released locks in DataStore
				local saved1002 = dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1002"].Data
				local saved1004 = dm.dataStores["MCT_PlayerProfiles_v1"]["Player_1004"].Data
				expect.equal(saved1002.Data.wallet.cash, 9800)
				expect.equal(saved1002.MetaData.ActiveSession, nil)
				expect.equal(saved1004.Data.wallet.cash, 3300)
				expect.equal(saved1004.MetaData.ActiveSession, nil)

				-- Subsequent join attempts while server is closing cleanly abort without locking
				local lateJoiner = dm.createMockPlayer(1005, "LateJoiner")
				DataService:OnPlayerAdded(lateJoiner)
				expect.falsy(DataService.isLoaded(lateJoiner))
				expect.truthy(lateJoiner.__kicked)
			end
		)
	end)
end
