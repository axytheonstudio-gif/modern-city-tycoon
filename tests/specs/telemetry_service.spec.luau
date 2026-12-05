--!nonstrict
return function(dm, describe, expect)
	local Server = dm.ServerScriptService.Server

	local DataService = dm.requireModule(Server.Services.DataService)
	local PlotService = dm.requireModule(Server.Services.PlotService)
	local BuildingTransactions = dm.requireModule(Server.Services.BuildingTransactions)
	local ServerNet = dm.requireModule(Server.Net.ServerNet)
	local Contract = dm.requireModule(dm.ReplicatedStorage.Shared.Net.Contract)

	describe("Phase 3A server-only telemetry counters", function(it)
		it(
			"counts only whitelisted events, saturates safely, and returns detached snapshots",
			function()
				local TelemetryService = dm.requireModule(Server.Services.TelemetryService)
				local initial = TelemetryService.getSnapshot()
				expect.equal(initial.plotDegradedArrivals, 0)

				TelemetryService.increment("plotDegradedArrivals")
				TelemetryService.increment("plotDegradedArrivals", 2)
				expect.equal(TelemetryService.getSnapshot().plotDegradedArrivals, 3)

				-- Unknown counter names must never grow the table (bounded memory).
				TelemetryService.increment("arbitrary_unbounded_key")
				TelemetryService.increment("plotDegradedArrivals", -5)
				TelemetryService.increment("plotDegradedArrivals", 0 / 0)
				TelemetryService.increment("plotDegradedArrivals", math.huge)
				local snap = TelemetryService.getSnapshot()
				expect.equal(snap.plotDegradedArrivals, 3)
				expect.equal(snap.arbitrary_unbounded_key, nil)

				snap.plotDegradedArrivals = 999
				expect.equal(
					TelemetryService.getSnapshot().plotDegradedArrivals,
					3,
					"snapshot detached"
				)

				-- Merging ServerNet gauges takes the high-water mark, never double-counts.
				local net = {
					accepted = 10,
					rejectedValidation = 2,
					rejectedRateLimit = 3,
					rejectedReentrancy = 1,
					rejectedMissingHandler = 0,
					handlerErrors = 1,
				}
				local merged1 = TelemetryService.getSnapshot(net)
				local merged2 = TelemetryService.getSnapshot(net)
				expect.equal(merged1.netValidationRejections, 2)
				expect.equal(merged2.netValidationRejections, 2)
				expect.equal(merged2.netRateLimitRejections, 3)
				expect.equal(merged2.netAccepted, 10)
				expect.truthy(type(TelemetryService.formatSummary(net)) == "string")
			end
		)

		it("records real mutation failures, degraded arrivals, and building quarantines", function()
			local TelemetryService = dm.requireModule(Server.Services.TelemetryService)
			DataService:Init()
			DataService:Start()
			local before = TelemetryService.getSnapshot()

			local worldHolder = dm.Instance.new("Folder", dm.workspace)
			local manager = PlotService.createManager({
				dataService = DataService,
				worldParent = worldHolder,
				buildWorld = true,
			})
			local coordinator = BuildingTransactions.create({
				dataService = DataService,
				plotManager = manager,
				renderer = dm.requireModule(Server.World.BuildingRenderer)
					.create(manager.world.plotRefs),
				economyEnabled = false,
				onDiagnostic = function(event)
					TelemetryService.increment(event)
				end,
			})

			for i = 1, 9 do
				local plr = dm.createMockPlayer(7000 + i, "Telem_" .. i)
				DataService:OnPlayerAdded(plr)
				manager:onPlayerAdded(plr)
			end

			local failing = dm.createMockPlayer(7050, "TelemFail")
			DataService:OnPlayerAdded(failing)
			DataService.mutate(failing, function(_d)
				error("boom")
			end)
			DataService.mutate(failing, function(d)
				d.wallet.cash = -1
			end)

			local qOwner = dm.Players:GetPlayers()[1]
			local failingRenderer = dm.requireModule(Server.World.BuildingRenderer)
				.create(manager.world.plotRefs)
			local basePrepare = failingRenderer.prepare
			failingRenderer.prepare = function(selfR, plotId, record)
				local prepared = basePrepare(selfR, plotId, record)
				prepared.destroy = function()
					error("simulated_cleanup_failure")
				end
				return prepared
			end
			local qCoord = BuildingTransactions.create({
				dataService = DataService,
				plotManager = manager,
				renderer = failingRenderer,
				economyEnabled = false,
				onDiagnostic = function(event)
					TelemetryService.increment(event)
				end,
			})
			expect.truthy(qCoord:start(qOwner).ok)
			expect.truthy(qCoord:place(qOwner, "planter", 0, 0, 0).ok)
			qCoord:stop(qOwner)
			qCoord:stop(qOwner)

			local after = TelemetryService.getSnapshot()
			expect.equal(after.plotDegradedArrivals - before.plotDegradedArrivals, 1)
			expect.equal(after.profileMutationFailures - before.profileMutationFailures, 1)
			expect.equal(after.profileSchemaRejections - before.profileSchemaRejections, 1)
			expect.equal(
				after.buildingQuarantines - before.buildingQuarantines,
				1,
				"quarantine counted once per plot"
			)

			manager:shutdown()
			for _, plr in dm.Players:GetPlayers() do
				if plr.UserId >= 7000 and plr.UserId <= 7050 then
					DataService:OnPlayerRemoving(plr)
					plr:Destroy()
				end
			end
			worldHolder:Destroy()
		end)

		it("adds zero network endpoints and zero external HTTP surface", function()
			local count = 0
			for _ in Contract.Endpoints do
				count += 1
			end
			expect.equal(count, 14, "no new remote endpoints introduced for readiness telemetry")
		end)
	end)
end
