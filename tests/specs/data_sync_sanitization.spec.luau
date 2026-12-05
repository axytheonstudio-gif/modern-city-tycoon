--!nonstrict
return function(dm, describe, expect)
	local Server = dm.ServerScriptService.Server
	local Client = dm.StarterPlayer.StarterPlayerScripts.Client

	local DataService = dm.requireModule(Server.Services.DataService)
	local ProfileSchema = dm.requireModule(dm.ReplicatedStorage.Shared.Data.ProfileSchema)

	describe("DataService mutation hygiene & post-commit replication", function(it)
		DataService:Init()
		DataService:Start()

		it("sanitizes internal pcall errors so server script paths never cross the wire", function()
			local mayor = dm.createMockPlayer(5101, "SanitizeMayor")
			DataService:OnPlayerAdded(mayor)
			expect.truthy(DataService.isLoaded(mayor))

			local res = DataService.mutate(mayor, function(_draft)
				error("secret_internal_failure_detail")
			end)
			expect.falsy(res.ok)
			expect.equal(res.err, "mutation_failed", "stable domain error code")
			expect.falsy(
				string.find(tostring(res.err), "secret_internal_failure_detail", 1, true) ~= nil,
				"raw pcall message must not be returned"
			)
			expect.falsy(
				string.find(tostring(res.err), ".luau", 1, true) ~= nil,
				"server source path must not be returned"
			)

			local schemaRes = DataService.mutate(mayor, function(draft)
				draft.wallet.cash = -50
			end)
			expect.falsy(schemaRes.ok)
			expect.equal(schemaRes.err, "schema_violation", "stable schema violation code")
			expect.equal(
				DataService.getSnapshot(mayor).wallet.cash,
				0,
				"failed drafts never commit"
			)

			DataService:OnPlayerRemoving(mayor)
			mayor:Destroy()
		end)

		it(
			"fires ProfileUpdated with an isolated snapshot only after a successful commit",
			function()
				local mayor = dm.createMockPlayer(5102, "SyncMayor")
				DataService:OnPlayerAdded(mayor)

				local received = {}
				local conn = DataService.ProfileUpdated:Connect(function(player, snapshot)
					table.insert(received, { player = player, snapshot = snapshot })
					-- At notification time the committed state must already be visible.
					expect.equal(
						DataService.getSnapshot(player).plotPreferences.defaultAccessMode,
						snapshot.plotPreferences.defaultAccessMode,
						"listener observes committed state"
					)
				end)

				local failed = DataService.mutate(mayor, function(_draft)
					error("abort")
				end)
				expect.falsy(failed.ok)
				expect.equal(#received, 0, "no update event on rolled-back mutation")

				local okRes = DataService.mutate(mayor, function(draft)
					draft.plotPreferences.defaultAccessMode = "PRIVATE"
				end)
				expect.truthy(okRes.ok)
				expect.equal(#received, 1, "exactly one update event on commit")
				expect.equal(received[1].player, mayor)
				expect.equal(received[1].snapshot.plotPreferences.defaultAccessMode, "PRIVATE")

				-- Mutating the delivered snapshot must never mutate authoritative server state.
				received[1].snapshot.plotPreferences.defaultAccessMode = "PUBLIC"
				expect.equal(
					DataService.getSnapshot(mayor).plotPreferences.defaultAccessMode,
					"PRIVATE",
					"delivered snapshot is isolated from server state"
				)

				conn:Disconnect()
				DataService:OnPlayerRemoving(mayor)
				mayor:Destroy()
			end
		)
	end)

	describe("ClientProfileStore defensive client state", function(it)
		it(
			"accepts valid snapshots into isolated Vide sources and rejects malformed payloads",
			function()
				local ClientProfileStore = dm.requireModule(Client.Core.ClientProfileStore)
				ClientProfileStore.reset()
				expect.falsy(ClientProfileStore.loaded())
				expect.equal(ClientProfileStore.cash(), 0)

				local raw = ProfileSchema.toClientSnapshot(ProfileSchema.createDefault())
				raw.wallet.cash = 1250
				raw.progression.level = 3
				raw.progression.xp = 40

				expect.truthy(ClientProfileStore.applySnapshot(raw))
				expect.truthy(ClientProfileStore.loaded())
				expect.equal(ClientProfileStore.cash(), 1250)
				expect.equal(ClientProfileStore.level(), 3)
				expect.equal(ClientProfileStore.xp(), 40)

				raw.wallet.cash = 999999
				expect.equal(
					ClientProfileStore.cash(),
					1250,
					"stored snapshot detached from caller table"
				)

				expect.falsy(ClientProfileStore.applySnapshot(nil))
				expect.falsy(ClientProfileStore.applySnapshot({ wallet = { cash = 0 / 0 } }))
				expect.falsy(ClientProfileStore.applySnapshot({
					wallet = { cash = -1 },
					progression = { level = 1, xp = 0 },
				}))
				expect.falsy(ClientProfileStore.applySnapshot({
					wallet = { cash = 10 },
					progression = { level = 0, xp = 0 },
				}))
				expect.equal(
					ClientProfileStore.cash(),
					1250,
					"malformed payloads never clobber state"
				)
			end
		)
	end)
end
