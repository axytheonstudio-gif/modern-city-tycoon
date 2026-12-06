--!nonstrict
return function(dm, describe, expect)
	local Shared = dm.ReplicatedStorage.Shared
	local Server = dm.ServerScriptService.Server

	local ProfileSchema = dm.requireModule(Shared.Data.ProfileSchema)
	local ProfileMigrations = dm.requireModule(Shared.Data.ProfileMigrations)
	local BuildHistory = dm.requireModule(Shared.Buildings.BuildHistory)
	local Catalog = dm.requireModule(Shared.Buildings.BlueprintCatalog)
	local DataService = dm.requireModule(Server.Services.DataService)
	local PlotService = dm.requireModule(Server.Services.PlotService)
	local BuildingTransactions = dm.requireModule(Server.Services.BuildingTransactions)
	local BuildingRenderer = dm.requireModule(Server.World.BuildingRenderer)

	local MAX_SAFE = 9007199254740991

	local function deepCopy(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, val in v do
			out[k] = deepCopy(val)
		end
		return out
	end

	local function deepEqual(a, b)
		if type(a) ~= type(b) then
			return false
		end
		if type(a) ~= "table" then
			return a == b
		end
		for k, v in a do
			if not deepEqual(v, b[k]) then
				return false
			end
		end
		for k in b do
			if a[k] == nil then
				return false
			end
		end
		return true
	end

	describe("Phase 3A EconomyRules & EconomyIntent (D1 pure layer)", function(it)
		it("derives prices, floor-rounded refunds and mirrored deltas without state", function()
			local EconomyRules = dm.requireModule(Shared.Economy.EconomyRules)
			local def = Catalog.get("courtyard_home")
			expect.equal(EconomyRules.priceOf(def), nil, "production catalog stays unpriced")
			local overrides = { courtyard_home = 250, planter = 99 }
			expect.equal(EconomyRules.priceOf(def, overrides), 250)
			expect.equal(EconomyRules.priceOf(Catalog.get("planter"), overrides), 99)
			expect.equal(EconomyRules.priceOf(Catalog.get("corner_studio"), overrides), nil)

			expect.equal(EconomyRules.refundOf(99, 0.5), 49, "floor never mints a unit")
			expect.equal(EconomyRules.refundOf(100, 0.29), 29, "IEEE-754 representation guard")
			expect.equal(EconomyRules.refundOf(1, 0.5), 0)
			expect.equal(EconomyRules.refundOf(100, 1), 100)
			expect.equal(EconomyRules.refundOf(100, 0), 0)
			expect.equal(EconomyRules.refundOf(100, -0.1), nil)
			expect.equal(EconomyRules.refundOf(100, 1.1), nil)
			expect.equal(EconomyRules.refundOf(100, 0 / 0), nil)
			expect.equal(EconomyRules.refundOf(10.5, 0.5), nil)
			expect.equal(EconomyRules.refundOf(-10, 0.5), nil)

			expect.equal(EconomyRules.mirrorDelta(-250), 250)
			expect.equal(EconomyRules.mirrorDelta(125), -125)
			expect.equal(EconomyRules.mirrorDelta(0), nil)
			expect.equal(EconomyRules.mirrorDelta(nil), nil)
			expect.equal(EconomyRules.mirrorDelta(MAX_SAFE), -MAX_SAFE)
			expect.equal(EconomyRules.mirrorDelta(-MAX_SAFE), MAX_SAFE)
			expect.equal(EconomyRules.mirrorDelta(1.5), nil)
			expect.equal(EconomyRules.mirrorDelta(math.huge), nil)

			expect.truthy(EconomyRules.isValidPolicy({ refundRatio = 0.5, maxCash = 1000000 }))
			expect.falsy(EconomyRules.isValidPolicy({ refundRatio = 1.2, maxCash = 1000 }))
			expect.falsy(EconomyRules.isValidPolicy({ refundRatio = 0.5, maxCash = 0 }))
			expect.falsy(EconomyRules.isValidPolicy({ refundRatio = 0.5, maxCash = 10.5 }))
			expect.falsy(EconomyRules.isValidPolicy(nil))
		end)

		it(
			"accepts intent identifiers only and rejects every client-supplied value field",
			function()
				local EconomyIntent = dm.requireModule(Shared.Economy.EconomyIntent)
				expect.truthy(EconomyIntent.validate({
					kind = "place",
					id = "courtyard_home",
					x = 0,
					z = 0,
					r = 1,
				}))
				expect.truthy(EconomyIntent.validate({ kind = "remove", uid = 3 }))
				expect.truthy(
					EconomyIntent.validate({ kind = "move", uid = 3, x = 1, z = 1, r = 0 })
				)
				expect.truthy(EconomyIntent.validate({ kind = "undo", sequence = 4 }))
				expect.truthy(EconomyIntent.validate({ kind = "redo", sequence = 4 }))

				expect.falsy(EconomyIntent.validate(nil))
				expect.falsy(EconomyIntent.validate({ kind = "mint_cash" }))
				expect.falsy(EconomyIntent.validate({ kind = "remove", uid = 0 }))
				expect.falsy(
					EconomyIntent.validate({ kind = "place", id = "planter", x = 0, z = 0, r = 4 })
				)
				for _, forbidden in
					{ "price", "cost", "cash", "amount", "refund", "cashDelta", "balance" }
				do
					local forged = { kind = "place", id = "planter", x = 0, z = 0, r = 0 }
					forged[forbidden] = 0
					expect.falsy(
						EconomyIntent.validate(forged),
						"forbidden value key: " .. forbidden
					)
				end
			end
		)
	end)

	describe("Phase 3A EconomyService draft-scoped wallet & bounded ledger (D1)", function(it)
		it(
			"mutates only the draft, rejects bad amounts atomically and caps ledger at 100",
			function()
				local EconomyService = dm.requireModule(Server.Services.EconomyService)
				local draft = ProfileSchema.createDefault()
				draft.wallet.cash = 500

				local before = deepCopy(draft)
				for _, badAmount in { -1, 1.5, 0 / 0, math.huge, MAX_SAFE + 1, "10" } do
					local ok = EconomyService.debit(draft, badAmount, "place:planter")
					expect.falsy(ok)
					expect.truthy(deepEqual(draft, before), "failed debit must not mutate draft")
				end
				local okBadReason = EconomyService.debit(draft, 10, string.rep("x", 200))
				expect.falsy(okBadReason)
				expect.truthy(deepEqual(draft, before))

				local okZero = EconomyService.debit(draft, 0, "place:free")
				expect.truthy(okZero)
				expect.equal(#draft.wallet.ledger, 0, "zero-value ops do not bloat ledger")

				local okNoFunds, errNoFunds = EconomyService.debit(draft, 501, "place:home")
				expect.falsy(okNoFunds)
				expect.equal(errNoFunds, "insufficient_funds")
				expect.truthy(deepEqual(draft, before))

				local paid = EconomyService.debit(draft, 250, "place:courtyard_home", 1000)
				expect.truthy(paid)
				expect.equal(draft.wallet.cash, 250)
				expect.equal(draft.wallet.lifetimeCashEarned, 0)
				expect.equal(#draft.wallet.ledger, 1)
				expect.equal(draft.wallet.ledger[1].amount, -250)
				expect.equal(draft.wallet.ledger[1].balanceAfter, 250)
				expect.equal(draft.wallet.ledger[1].reason, "place:courtyard_home")
				expect.truthy((ProfileSchema.validate(draft)))

				-- Refund credit must NOT inflate lifetimeCashEarned (progression/leaderboard integrity).
				local refunded = EconomyService.credit(draft, 125, "remove:courtyard_home", 1000)
				expect.truthy(refunded)
				expect.equal(draft.wallet.cash, 375)
				expect.equal(draft.wallet.lifetimeCashEarned, 0, "refunds are not earned income")

				local snapBeforeOverflow = deepCopy(draft)
				local overflowOk, overflowErr =
					EconomyService.credit(draft, 700, "remove:other", 1000)
				expect.falsy(overflowOk)
				expect.equal(overflowErr, "cash_limit_exceeded")
				expect.truthy(deepEqual(draft, snapBeforeOverflow))

				-- Earned income credits lifetimeCashEarned with safe saturation.
				local earned = EconomyService.creditEarned(draft, 100, "income:tick", 1000)
				expect.truthy(earned)
				expect.equal(draft.wallet.cash, 475)
				expect.equal(draft.wallet.lifetimeCashEarned, 100)
				draft.wallet.lifetimeCashEarned = MAX_SAFE - 5
				expect.truthy(EconomyService.creditEarned(draft, 100, "income:tick", 1000))
				expect.equal(
					draft.wallet.lifetimeCashEarned,
					MAX_SAFE,
					"lifetime earnings saturate safely"
				)

				-- Push 120 entries: ledger stays a contiguous 100-entry ring and validates.
				for i = 1, 120 do
					if i % 2 == 1 then
						expect.truthy(EconomyService.credit(draft, 1, "tick:" .. i, 1000000))
					else
						expect.truthy(EconomyService.debit(draft, 1, "spend:" .. i, 1000000))
					end
				end
				expect.equal(#draft.wallet.ledger, ProfileSchema.MAX_LEDGER_ENTRIES)
				expect.equal(#draft.wallet.ledger, 100)
				expect.equal(draft.wallet.ledger[100].reason, "spend:120")
				expect.truthy((ProfileSchema.validate(draft)))
				expect.truthy(
					ProfileSchema.validateClientSnapshot(ProfileSchema.toClientSnapshot(draft))
				)
			end
		)

		it(
			"backfills additive Phase 3A fields on existing v2 saves without data loss (C2)",
			function()
				local existingV2 = {
					schemaVersion = 2,
					wallet = { cash = 24500, lifetimeCashEarned = 40000 },
					progression = {
						level = 4,
						xp = 950,
						unlockedBlueprints = { urban_workshop = true },
						completedMilestones = { first_shop = 1700000100 },
					},
					cityLayout = {
						nextUid = 2,
						pieces = {
							{ uid = 1, id = "courtyard_home", x = 2, z = 2, r = 1, tier = 1 },
						},
					},
					garage = { ownedVehicles = {} },
					plotPreferences = { defaultAccessMode = "FRIENDS_ONLY", preferredPlotIndex = 3 },
					settings = {
						musicMuted = true,
						sfxMuted = false,
						reducedMotion = true,
						mobileSteeringMode = "Tilt",
					},
					processedReceipts = { "receipt_abc" },
				}
				local migrated = ProfileMigrations.migrateAndValidate(existingV2)
				expect.truthy(migrated.ok, tostring(migrated.err))
				local v = migrated.value
				expect.equal(v.wallet.cash, 24500)
				expect.equal(v.wallet.lifetimeCashEarned, 40000)
				expect.equal(#v.wallet.ledger, 0)
				expect.equal(v.economy.fractionalCarry, 0)
				expect.equal(v.progression.xpTotal, 0)
				expect.equal(v.progression.level, 4)
				expect.equal(v.progression.unlockedBlueprints.urban_workshop, true)
				expect.equal(v.cityLayout.pieces[1].id, "courtyard_home")
				expect.equal(v.plotPreferences.defaultAccessMode, "FRIENDS_ONLY")
				expect.equal(v.processedReceipts[1], "receipt_abc")

				-- Malformed new fields MUST be rejected (no unknown-key trap).
				local badLedger = ProfileSchema.createDefault()
				badLedger.wallet.ledger =
					{ { amount = 0 / 0, reason = "x", timestamp = 1, balanceAfter = 0 } }
				expect.falsy((ProfileSchema.validate(badLedger)))
				local zeroEntry = ProfileSchema.createDefault()
				zeroEntry.wallet.ledger =
					{ { amount = 0, reason = "noop", timestamp = 1, balanceAfter = 0 } }
				expect.falsy((ProfileSchema.validate(zeroEntry)))
				local badCarry = ProfileSchema.createDefault()
				badCarry.economy.fractionalCarry = 0.5
				expect.falsy((ProfileSchema.validate(badCarry)))
				local badXpTotal = ProfileSchema.createDefault()
				badXpTotal.progression.xpTotal = -1
				expect.falsy((ProfileSchema.validate(badXpTotal)))

				local clientSnap = ProfileSchema.toClientSnapshot(v)
				expect.equal(clientSnap.economy, nil, "internal accrual state stays server-only")
				expect.equal(clientSnap.processedReceipts, nil)
				expect.truthy(ProfileSchema.validateClientSnapshot(clientSnap))
			end
		)
	end)

	describe("Phase 3A BuildHistory mirrored cashDelta (D2 Option A)", function(it)
		it("negates cashDelta exactly on inverse and round-trips without zero keys", function()
			local placeOp = {
				kind = "place",
				uid = 1,
				id = "courtyard_home",
				tier = 1,
				x = 0,
				z = 0,
				r = 0,
				cashDelta = -250,
			}
			local invPlace = BuildHistory.inverse(placeOp)
			expect.equal(invPlace.kind, "remove")
			expect.equal(invPlace.cashDelta, 250, "undo of purchase refunds full amount paid")
			expect.equal(BuildHistory.inverse(invPlace).cashDelta, -250)

			local removeOp = {
				kind = "remove",
				uid = 1,
				id = "courtyard_home",
				tier = 1,
				x = 0,
				z = 0,
				r = 0,
				cashDelta = 125,
			}
			local invRemove = BuildHistory.inverse(removeOp)
			expect.equal(invRemove.kind, "place")
			expect.equal(invRemove.cashDelta, -125, "undo of removal claws back exact refund")

			local moveOp = {
				kind = "move",
				uid = 1,
				id = "planter",
				tier = 1,
				fromX = 0,
				fromZ = 0,
				fromR = 0,
				x = 1,
				z = 1,
				r = 1,
			}
			local invMove = BuildHistory.inverse(moveOp)
			expect.equal(invMove.cashDelta, nil)
			expect.equal(invMove.fromR, 1)
			expect.equal(invMove.r, 0)
			expect.equal(invMove.fromX, 1)
			expect.equal(invMove.x, 0)
			expect.equal(
				BuildHistory.inverse(BuildHistory.inverse(placeOp)).cashDelta,
				placeOp.cashDelta
			)
		end)
	end)

	describe("Phase 3A single-commit building economy transactions (D1 + D2)", function(it)
		DataService:Init()
		DataService:Start()

		local TEST_POLICY = {
			refundRatio = 0.5, -- TEST FIXTURE ONLY: production D3 ratio remains unapproved.
			maxCash = 1000,
			priceOverrides = {
				courtyard_home = 250,
				corner_studio = 400,
				planter = 50,
				-- urban_workshop intentionally omitted (locked + unpriced fail-closed check).
			},
		}

		local nextFixtureUserId = 8000
		local function makeEconomicFixture(startingCash, policyOverride, wrapRenderer)
			local worldHolder = dm.Instance.new("Folder", dm.workspace)
			local plots = PlotService.createManager({
				dataService = DataService,
				worldParent = worldHolder,
				buildWorld = true,
			})
			local baseRenderer = BuildingRenderer.create(plots.world.plotRefs)
			local activeRenderer = if wrapRenderer then wrapRenderer(baseRenderer) else baseRenderer
			local saveCalls = 0
			local insideMutate = false
			local realMutate = DataService.mutate
			local mutateCount = 0
			local trackingData = {
				isLoaded = DataService.isLoaded,
				getSnapshot = DataService.getSnapshot,
				mutate = function(player, mutator)
					mutateCount += 1
					insideMutate = true
					local res = realMutate(player, mutator)
					insideMutate = false
					return res
				end,
			}
			local manager = BuildingTransactions.create({
				dataService = trackingData,
				plotManager = plots,
				renderer = activeRenderer,
				economyEnabled = true,
				economy = policyOverride or TEST_POLICY,
				requestSave = function(_player)
					expect.falsy(insideMutate, "requestSave must NEVER run inside mutate")
					saveCalls += 1
				end,
			})
			local mayor = (function()
				nextFixtureUserId += 1
				return dm.createMockPlayer(nextFixtureUserId, "EconMayor")
			end)()
			DataService:OnPlayerAdded(mayor)
			DataService.mutate(mayor, function(draft)
				draft.wallet.cash = startingCash
			end)
			plots:onPlayerAdded(mayor)
			expect.truthy(manager:start(mayor).ok)
			local stats = {
				saveCalls = function()
					return saveCalls
				end,
				mutateCount = function()
					return mutateCount
				end,
				prepareCount = 0,
			}
			local cleanup = function()
				manager:stop(mayor)
				plots:shutdown()
				DataService:OnPlayerRemoving(mayor)
				mayor:Destroy()
				worldHolder:Destroy()
			end
			return manager, mayor, plots, stats, cleanup
		end

		it("rejects insufficient funds before staging any model or running mutate", function()
			local prepareCalls = 0
			local manager, mayor, _p, stats, cleanup = makeEconomicFixture(10, nil, function(base)
				local orig = base.prepare
				base.prepare = function(selfR, plotId, rec)
					prepareCalls += 1
					return orig(selfR, plotId, rec)
				end
				return base
			end)
			local beforeMutates = stats.mutateCount()
			local res = manager:place(mayor, "planter", 0, 0, 0)
			expect.falsy(res.ok)
			expect.equal(res.err, "insufficient_funds")
			expect.equal(prepareCalls, 0, "no model staged on early insufficient_funds")
			expect.equal(stats.mutateCount(), beforeMutates, "no mutate call on early reject")
			expect.equal(DataService.getSnapshot(mayor).wallet.cash, 10)
			expect.equal(#DataService.getSnapshot(mayor).wallet.ledger, 0)
			cleanup()
		end)

		it("commits price, layout, attach, ledger and post-commit wallet together", function()
			local manager, mayor, plots, stats, cleanup = makeEconomicFixture(1000)
			local res = manager:place(mayor, "courtyard_home", 0, 0, 0)
			expect.truthy(res.ok, tostring(res.err))
			expect.equal(res.wallet.cash, 750, "result carries post-commit wallet")
			expect.equal(res.cashDelta, -250)
			local snap = DataService.getSnapshot(mayor)
			expect.equal(snap.wallet.cash, 750)
			expect.equal(#snap.wallet.ledger, 1)
			expect.equal(#snap.cityLayout.pieces, 1)
			expect.truthy(plots.world.plotRefs.plot_1.plotModel:FindFirstChild("Building_1") ~= nil)
			expect.equal(stats.saveCalls(), 1, "economic commit requests a deferred save")

			local state = manager:getState(mayor)
			expect.equal(
				state.value.wallet.cash,
				750,
				"GetBuildingState exposes authoritative wallet"
			)

			-- Move is free (no cashDelta, no extra save).
			local moveRes = manager:move(mayor, 1, 1, 1, 1)
			expect.truthy(moveRes.ok, tostring(moveRes.err))
			expect.equal(DataService.getSnapshot(mayor).wallet.cash, 750)
			expect.equal(stats.saveCalls(), 1)
			cleanup()
		end)

		it("rolls back the debit when model attach fails inside mutate", function()
			local manager, mayor, _p, stats, cleanup = makeEconomicFixture(1000, nil, function(base)
				local orig = base.prepare
				base.prepare = function(selfR, plotId, rec)
					local prepared = orig(selfR, plotId, rec)
					prepared.attach = function()
						error("simulated_attach_failure")
					end
					return prepared
				end
				return base
			end)
			local res = manager:place(mayor, "courtyard_home", 0, 0, 0)
			expect.falsy(res.ok)
			local snap = DataService.getSnapshot(mayor)
			expect.equal(snap.wallet.cash, 1000, "no debit persisted when attach aborts commit")
			expect.equal(#snap.wallet.ledger, 0)
			expect.equal(#snap.cityLayout.pieces, 0)
			expect.equal(stats.saveCalls(), 0)
			cleanup()
		end)

		it("D2 proof: place -> remove -> undo(remove) -> remove loops never mint cash", function()
			local manager, mayor, _p, _s, cleanup = makeEconomicFixture(1000)
			expect.truthy(manager:place(mayor, "courtyard_home", 0, 0, 0).ok)
			expect.equal(DataService.getSnapshot(mayor).wallet.cash, 750)

			local seq = manager:getState(mayor).value.history.sequence
			for cycle = 1, 5 do
				local removed = manager:remove(mayor, 1)
				expect.truthy(removed.ok)
				expect.equal(removed.wallet.cash, 875, "50% floor refund of 250 = 125")
				seq = manager:getState(mayor).value.history.sequence

				local undone = manager:undo(mayor, seq)
				expect.truthy(undone.ok, "undo remove failed: " .. tostring(undone.err))
				expect.equal(undone.wallet.cash, 750, "undo claws back the exact 125 refund")
				expect.equal(#DataService.getSnapshot(mayor).cityLayout.pieces, 1)

				seq = manager:getState(mayor).value.history.sequence
				local redone = manager:redo(mayor, seq)
				expect.truthy(redone.ok, "redo remove failed: " .. tostring(redone.err))
				expect.equal(redone.wallet.cash, 875, "redo re-applies the exact +125 delta")
				expect.equal(#DataService.getSnapshot(mayor).cityLayout.pieces, 0)

				seq = manager:getState(mayor).value.history.sequence
				local undoneAgain = manager:undo(mayor, seq)
				expect.truthy(undoneAgain.ok)
				expect.equal(undoneAgain.wallet.cash, 750)
				seq = manager:getState(mayor).value.history.sequence
				expect.truthy(DataService.getSnapshot(mayor).wallet.cash <= 875)
			end

			-- Undo the original purchase: full 250 restored (not 50% demolition refund).
			local undoPlace = manager:undo(mayor, seq)
			expect.truthy(undoPlace.ok, tostring(undoPlace.err))
			expect.equal(undoPlace.wallet.cash, 1000, "closed round-trip conserves 100% of cash")
			expect.equal(#DataService.getSnapshot(mayor).cityLayout.pieces, 0)
			cleanup()
		end)

		it(
			"rejects undo/redo when a shared-wallet debit left insufficient funds, preserving history",
			function()
				local EconomyService = dm.requireModule(Server.Services.EconomyService)
				local manager, mayor, plots, _s, cleanup = makeEconomicFixture(600)
				-- Studio $400 -> cash 200; remove -> +200 refund => cash 400.
				expect.truthy(manager:place(mayor, "corner_studio", 0, 0, 0).ok)
				expect.equal(DataService.getSnapshot(mayor).wallet.cash, 200)
				expect.truthy(manager:remove(mayor, 1).ok)
				expect.equal(DataService.getSnapshot(mayor).wallet.cash, 400)
				local stateAfterRemove = manager:getState(mayor).value
				local seq = stateAfterRemove.history.sequence

				-- Another server system (e.g. future upgrade/dealership) spends from the same wallet
				-- through its own DataService.mutate while studio_remove(+200) is head of undo.
				DataService.mutate(mayor, function(draft)
					expect.truthy(EconomyService.debit(draft, 250, "upgrade:test", 1000))
				end)
				expect.equal(DataService.getSnapshot(mayor).wallet.cash, 150)

				local undone = manager:undo(mayor, seq)
				expect.falsy(undone.ok)
				expect.equal(undone.err, "insufficient_funds")
				local snapAfterFail = DataService.getSnapshot(mayor)
				expect.equal(snapAfterFail.wallet.cash, 150)
				expect.equal(
					#snapAfterFail.cityLayout.pieces,
					0,
					"studio stays removed on failed clawback"
				)
				expect.falsy(
					plots.world.plotRefs.plot_1.plotModel:FindFirstChild("Building_1") ~= nil
				)
				local stateAfterFail = manager:getState(mayor).value
				expect.equal(
					stateAfterFail.history.sequence,
					seq,
					"failed undo does not advance sequence"
				)
				expect.equal(stateAfterFail.history.undo, 2, "undo entry preserved for retry")
				expect.equal(stateAfterFail.history.redo, 0)

				-- Top up and retry the exact same sequence: clawback (-200) now succeeds.
				DataService.mutate(mayor, function(draft)
					expect.truthy(EconomyService.creditEarned(draft, 100, "income:test", 1000))
				end)
				local retryUndo = manager:undo(mayor, seq)
				expect.truthy(retryUndo.ok, tostring(retryUndo.err))
				expect.equal(retryUndo.wallet.cash, 50)
				expect.equal(#DataService.getSnapshot(mayor).cityLayout.pieces, 1)
				expect.truthy(
					plots.world.plotRefs.plot_1.plotModel:FindFirstChild("Building_1") ~= nil
				)

				-- Now redo(remove) applies +200 -> 250; undo(remove) again -> 50; then try redo(place)
				-- after spending cash so redo of original purchase (-400) cannot be afforded.
				local s2 = manager:getState(mayor).value.history.sequence
				expect.truthy(manager:redo(mayor, s2).ok) -- remove: +200 => 250
				s2 = manager:getState(mayor).value.history.sequence
				expect.truthy(manager:undo(mayor, s2).ok) -- place: -200 => 50
				-- Undo original purchase (+400 => 450), spend 300 externally (150 left), then redo purchase (-400).
				s2 = manager:getState(mayor).value.history.sequence
				expect.truthy(manager:undo(mayor, s2).ok) -- undo studio_place: +400 => 450
				DataService.mutate(mayor, function(draft)
					expect.truthy(EconomyService.debit(draft, 300, "upgrade:test2", 1000))
				end)
				expect.equal(DataService.getSnapshot(mayor).wallet.cash, 150)
				s2 = manager:getState(mayor).value.history.sequence
				local redoRes = manager:redo(mayor, s2)
				expect.falsy(redoRes.ok)
				expect.equal(redoRes.err, "insufficient_funds")
				expect.equal(DataService.getSnapshot(mayor).wallet.cash, 150)
				expect.equal(#DataService.getSnapshot(mayor).cityLayout.pieces, 0)
				expect.equal(
					manager:getState(mayor).value.history.redo,
					2,
					"both undone entries (remove + place) preserved on redo stack"
				)
				cleanup()
			end
		)

		it("rejects refund credit above maxCash and re-attaches the building intact", function()
			local manager, mayor, plots, stats, cleanup = makeEconomicFixture(1000)
			-- Place planter ($50): cash 900. Removing would credit +25 -> 925 <= 1000 (ok).
			-- Instead start at 1000, place studio ($400) -> 600; credit earned +380 -> 980;
			-- removing studio refunds +200 -> 1180 > 1000 => cash_limit_exceeded.
			expect.truthy(manager:place(mayor, "corner_studio", 0, 0, 0).ok)
			DataService.mutate(mayor, function(draft)
				local EconomyService = dm.requireModule(Server.Services.EconomyService)
				expect.truthy(EconomyService.creditEarned(draft, 380, "income:test", 1000))
			end)
			expect.equal(DataService.getSnapshot(mayor).wallet.cash, 980)
			local res = manager:remove(mayor, 1)
			expect.falsy(res.ok)
			expect.equal(res.err, "cash_limit_exceeded")
			expect.equal(DataService.getSnapshot(mayor).wallet.cash, 980)
			expect.equal(#DataService.getSnapshot(mayor).cityLayout.pieces, 1)
			expect.truthy(
				plots.world.plotRefs.plot_1.plotModel:FindFirstChild("Building_1") ~= nil,
				"model re-attached after rejected refund"
			)
			cleanup()
		end)

		it("fails closed when policy is missing, invalid, or blueprint is unpriced", function()
			local manager, mayor, _p, _s, cleanup = makeEconomicFixture(1000, {
				refundRatio = 1.5, -- invalid ratio
				maxCash = 1000,
				priceOverrides = { planter = 50 },
			})
			expect.equal(manager:place(mayor, "planter", 0, 0, 0).err, "economy_unavailable")
			cleanup()

			local m2, p2, _p2, _s2, cleanup2 = makeEconomicFixture(1000, {
				refundRatio = 0.5,
				maxCash = 1000,
				priceOverrides = { planter = 50 }, -- courtyard_home unpriced
			})
			expect.truthy(m2:place(p2, "planter", 0, 0, 0).ok)
			expect.equal(m2:place(p2, "courtyard_home", 4, 0, 0).err, "economy_unavailable")
			cleanup2()
		end)

		it(
			"DataService.requestSave dispatches for active sessions and refuses ended ones",
			function()
				local plr = dm.createMockPlayer(8901, "SaveReqMayor")
				DataService:OnPlayerAdded(plr)
				expect.truthy(DataService.requestSave(plr))
				DataService:OnPlayerRemoving(plr)
				expect.falsy(DataService.requestSave(plr))
				plr:Destroy()
			end
		)
	end)
end
