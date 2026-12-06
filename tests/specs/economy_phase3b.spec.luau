--!nonstrict
return function(dm, describe, expect)
	local Shared = dm.ReplicatedStorage.Shared
	local Server = dm.ServerScriptService.Server
	local Client = dm.StarterPlayer.StarterPlayerScripts.Client

	local ProfileSchema = dm.requireModule(Shared.Data.ProfileSchema)
	local ProfileMigrations = dm.requireModule(Shared.Data.ProfileMigrations)
	local Catalog = dm.requireModule(Shared.Buildings.BlueprintCatalog)
	local EconomyRules = dm.requireModule(Shared.Economy.EconomyRules)
	local EconomyService = dm.requireModule(Server.Services.EconomyService)
	local DataService = dm.requireModule(Server.Services.DataService)
	local PlotService = dm.requireModule(Server.Services.PlotService)
	local BuildingTransactions = dm.requireModule(Server.Services.BuildingTransactions)
	local BuildingRenderer = dm.requireModule(Server.World.BuildingRenderer)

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

	describe("Friday review #1: EconomyService.debit enforces maxCash invariant", function(it)
		it(
			"rejects invalid caps and refuses any debit that leaves balance above maxCash",
			function()
				local draft = ProfileSchema.createDefault()
				draft.wallet.cash = 1200
				local before = deepCopy(draft)

				for _, badCap in { 0, -10, 10.5, 0 / 0, math.huge, "1000" } do
					local ok, err = EconomyService.debit(draft, 500, "place:test", badCap)
					expect.falsy(ok)
					expect.equal(err, "invalid_limit")
					expect.truthy(deepEqual(draft, before), "invalid cap must not mutate draft")
				end

				local zeroOk, zeroErr = EconomyService.debit(draft, 0, "place:free", 1000)
				expect.falsy(zeroOk, "zero debit must not rubber-stamp an over-cap wallet")
				expect.equal(zeroErr, "cash_limit_exceeded")
				expect.truthy(deepEqual(draft, before))

				local smallOk, smallErr = EconomyService.debit(draft, 100, "place:home", 1000)
				expect.falsy(smallOk, "1200 - 100 = 1100 still violates maxCash=1000")
				expect.equal(smallErr, "cash_limit_exceeded")
				expect.truthy(deepEqual(draft, before))

				local overOk, overErr = EconomyService.debit(draft, 1300, "place:home", 1000)
				expect.falsy(overOk)
				expect.equal(overErr, "insufficient_funds")
				expect.truthy(deepEqual(draft, before))

				local zeroCredit, zeroCreditErr =
					EconomyService.credit(draft, 0, "remove:none", 1000)
				expect.falsy(zeroCredit)
				expect.equal(zeroCreditErr, "cash_limit_exceeded")
				expect.truthy(deepEqual(draft, before))

				-- Recovery spend-down: 1200 - 250 = 950 <= 1000 restores the invariant.
				local recOk, recErr = EconomyService.debit(draft, 250, "place:courtyard_home", 1000)
				expect.truthy(recOk, tostring(recErr))
				expect.equal(draft.wallet.cash, 950)
				expect.equal(draft.wallet.ledger[1].balanceAfter, 950)
			end
		)

		it(
			"rejects over-cap place early before staging when post-debit balance stays over cap",
			function()
				DataService:Init()
				DataService:Start()
				local worldHolder = dm.Instance.new("Folder", dm.workspace)
				local plots = PlotService.createManager({
					dataService = DataService,
					worldParent = worldHolder,
					buildWorld = true,
				})
				local prepareCalls = 0
				local mutateCalls = 0
				local base = BuildingRenderer.create(plots.world.plotRefs)
				base.prepare = function(selfR, plotId, rec)
					prepareCalls += 1
					return BuildingRenderer.create(plots.world.plotRefs):prepare(plotId, rec)
				end
				local trackedData = {
					isLoaded = DataService.isLoaded,
					getSnapshot = DataService.getSnapshot,
					mutate = function(player, mutator)
						mutateCalls += 1
						return DataService.mutate(player, mutator)
					end,
				}
				local manager = BuildingTransactions.create({
					dataService = trackedData,
					plotManager = plots,
					renderer = base,
					economyEnabled = true,
					economy = {
						refundRatio = 0.5,
						maxCash = 1000,
						priceOverrides = { planter = 50, courtyard_home = 250 },
					},
				})
				local mayor = dm.createMockPlayer(9101, "OverCapMayor")
				DataService:OnPlayerAdded(mayor)
				DataService.mutate(mayor, function(draft)
					draft.wallet.cash = 1200
				end)
				plots:onPlayerAdded(mayor)
				expect.truthy(manager:start(mayor).ok)
				local beforeMutates = mutateCalls
				local rejected = manager:place(mayor, "planter", 0, 0, 0)
				expect.falsy(rejected.ok)
				expect.equal(rejected.err, "cash_limit_exceeded")
				expect.equal(prepareCalls, 0)
				expect.equal(mutateCalls, beforeMutates)

				local recovered = manager:place(mayor, "courtyard_home", 0, 0, 0)
				expect.truthy(recovered.ok, tostring(recovered.err))
				expect.equal(recovered.wallet.cash, 950)
				manager:stop(mayor)
				plots:shutdown()
				DataService:OnPlayerRemoving(mayor)
				mayor:Destroy()
				worldHolder:Destroy()
			end
		)
	end)

	describe("Phase 3B EconomyBalance (D3-D10 approved) & activation gate", function(it)
		it(
			"holds the approved constants, prices, incomes and nominal exposure arithmetic",
			function()
				local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
				expect.equal(Balance.STARTING_CASH, 1000)
				expect.equal(Balance.MAX_CASH, 999999999)
				expect.equal(Balance.REFUND_RATIO, 0.5)
				expect.equal(Balance.MAX_CITY_INCOME, 1500)
				expect.equal(Balance.INCOME_TICK_SECONDS, 5)
				expect.equal(Balance.TICKS_PER_MINUTE, 12)
				expect.equal(Balance.MAX_FRACTIONAL_CARRY, 11)
				expect.equal(Balance.PASSIVE_SAVE_INTERVAL_SECONDS, 60)
				expect.equal(Balance.SAVE_REQUEST_DEBOUNCE_SECONDS, 2)
				-- Friday #2 / Q1: (60s + 2s debounce) * ($1500 / 60s) = $1,550 nominal exposure.
				expect.equal(Balance.nominalMaxExposureCash(), 1550)

				local policy = Balance.createPolicy()
				expect.truthy(EconomyRules.isValidPolicy(policy))
				expect.equal(policy.priceOverrides.courtyard_home, 250)
				expect.equal(policy.priceOverrides.corner_studio, 400)
				expect.equal(policy.priceOverrides.urban_workshop, 900)
				expect.equal(policy.priceOverrides.planter, 50)
				expect.equal(Balance.INCOME_PER_MINUTE.courtyard_home, 12)
				expect.equal(Balance.INCOME_PER_MINUTE.corner_studio, 25)
				expect.equal(Balance.INCOME_PER_MINUTE.urban_workshop, 55)
				expect.equal(Balance.INCOME_PER_MINUTE.planter, 0)

				-- Friday #5 + owner restriction: production stays disabled until Studio + DataStore acceptance.
				expect.falsy(Balance.isActivated())
				for _, def in Catalog.list() do
					expect.equal(def.cost, nil, "production catalog stays unpriced: " .. def.id)
					expect.equal(def.incomePerMinute, nil)
				end
			end
		)
	end)

	describe("Phase 3B Q3 carry validation & exact multi-tick accrual catch-up", function(it)
		it("validates fractionalCarry 0..11 and xpDollarCarry 0..9 with v2 backfill", function()
			local good = ProfileSchema.createDefault()
			good.economy.fractionalCarry = 11
			good.economy.xpDollarCarry = 9
			expect.truthy((ProfileSchema.validate(good)))

			for _, bad in { 12, -1, 0.5, 0 / 0 } do
				local d = ProfileSchema.createDefault()
				d.economy.fractionalCarry = bad
				expect.falsy((ProfileSchema.validate(d)), "bad fractionalCarry: " .. tostring(bad))
			end
			for _, bad in { 10, -1, 1.5, 0 / 0 } do
				local d = ProfileSchema.createDefault()
				d.economy.xpDollarCarry = bad
				expect.falsy((ProfileSchema.validate(d)), "bad xpDollarCarry: " .. tostring(bad))
			end

			local v2 = ProfileSchema.createDefault()
			v2.economy = { fractionalCarry = 7 }
			local migrated = ProfileMigrations.migrateAndValidate(v2)
			expect.truthy(migrated.ok, tostring(migrated.err))
			expect.equal(migrated.value.economy.fractionalCarry, 7)
			expect.equal(migrated.value.economy.xpDollarCarry, 0)
			expect.equal(ProfileSchema.toClientSnapshot(migrated.value).economy, nil)
		end)

		it(
			"accrueTicks matches sequential single ticks exactly for missed-interval catch-up",
			function()
				for _, rate in { 0, 1, 7, 12, 25, 49, 55, 179, 1500 } do
					for _, startCarry in { 0, 1, 5, 11 } do
						for _, n in { 0, 1, 2, 3, 12, 37, 144 } do
							local payout, nextCarry = EconomyRules.accrueTicks(startCarry, rate, n)
							local seqPayout, seqCarry = 0, startCarry
							for _ = 1, n do
								local p, c = EconomyRules.accrueTicks(seqCarry, rate, 1)
								seqPayout += p
								seqCarry = c
							end
							expect.equal(
								payout,
								seqPayout,
								`payout mismatch rate={rate} carry={startCarry} n={n}`
							)
							expect.equal(
								nextCarry,
								seqCarry,
								`carry mismatch rate={rate} carry={startCarry} n={n}`
							)
							expect.truthy(nextCarry >= 0 and nextCarry <= 11)
						end
					end
				end
				local p49, c49 = EconomyRules.accrueTicks(0, 49, 12)
				expect.equal(p49, 49, "one full minute at $49/min pays exactly $49")
				expect.equal(c49, 0)
				local p1, c1 = EconomyRules.accrueTicks(0, 49, 1)
				expect.equal(p1, 4)
				expect.equal(c1, 1)
				local p3, c3 = EconomyRules.accrueTicks(1, 49, 2)
				expect.equal(p3, 8)
				expect.equal(c3, 3)

				local badPayout, badCarry = EconomyRules.accrueTicks(12, 49, 1)
				expect.equal(badPayout, nil)
				expect.equal(badCarry, nil)
				expect.equal((EconomyRules.accrueTicks(0, -1, 1)), nil)
				expect.equal((EconomyRules.accrueTicks(0, 49, -1)), nil)
				expect.equal((EconomyRules.accrueTicks(0, 9007199254740991, 2)), nil)
			end
		)
	end)

	describe("Phase 3B city income rates, category multipliers & $1,500/min cap (D5)", function(it)
		it("derives per-building floored rates and clamps total city income", function()
			local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
			local pieces = {
				{ uid = 1, id = "corner_studio", x = 0, z = 0, r = 0, tier = 1 },
				{ uid = 2, id = "courtyard_home", x = 6, z = 0, r = 0, tier = 1 },
				{ uid = 3, id = "courtyard_home", x = 12, z = 0, r = 0, tier = 1 },
				{ uid = 4, id = "planter", x = 18, z = 0, r = 0, tier = 1 },
			}
			local rate = EconomyRules.cityIncomePerMinute(
				pieces,
				Balance.INCOME_PER_MINUTE,
				Balance.CATEGORY_MULTIPLIERS,
				Balance.MAX_CITY_INCOME
			)
			expect.equal(rate, 49)

			local boosted = EconomyRules.cityIncomePerMinute(
				pieces,
				Balance.INCOME_PER_MINUTE,
				{ Commercial = 0.5 },
				Balance.MAX_CITY_INCOME
			)
			expect.equal(boosted, 36, "floor(25 * 0.5) = 12 + 24 = 36")

			local workshops = {}
			for i = 1, 40 do
				table.insert(
					workshops,
					{ uid = i, id = "urban_workshop", x = 0, z = 0, r = 0, tier = 1 }
				)
			end
			expect.equal(
				EconomyRules.cityIncomePerMinute(
					workshops,
					Balance.INCOME_PER_MINUTE,
					Balance.CATEGORY_MULTIPLIERS,
					Balance.MAX_CITY_INCOME
				),
				1500,
				"40 * 55 = 2200 clamps to 1500"
			)

			local cappedThenInvalid = {}
			for i = 1, 30 do
				table.insert(
					cappedThenInvalid,
					{ uid = i, id = "urban_workshop", x = 0, z = 0, r = 0, tier = 1 }
				)
			end
			table.insert(
				cappedThenInvalid,
				{ uid = 31, id = "unknown_late_piece", x = 0, z = 0, r = 0, tier = 1 }
			)
			expect.equal(
				(
					EconomyRules.cityIncomePerMinute(
						cappedThenInvalid,
						Balance.INCOME_PER_MINUTE,
						Balance.CATEGORY_MULTIPLIERS,
						Balance.MAX_CITY_INCOME
					)
				),
				nil,
				"reaching cap early must not skip validating later pieces"
			)

			local tooMany = {}
			for i = 1, 65 do
				table.insert(tooMany, { uid = i, id = "planter", x = 0, z = 0, r = 0, tier = 1 })
			end
			local badRate, badErr = EconomyRules.cityIncomePerMinute(
				tooMany,
				Balance.INCOME_PER_MINUTE,
				Balance.CATEGORY_MULTIPLIERS,
				Balance.MAX_CITY_INCOME
			)
			expect.equal(badRate, nil)
			expect.equal(badErr, "invalid_layout")
			expect.equal(
				(
					EconomyRules.cityIncomePerMinute(
						{ { uid = 1, id = "unknown", x = 0, z = 0, r = 0, tier = 1 } },
						Balance.INCOME_PER_MINUTE,
						Balance.CATEGORY_MULTIPLIERS,
						Balance.MAX_CITY_INCOME
					)
				),
				nil
			)
		end)
	end)

	describe("Phase 3B ProgressionRules & ProgressionService (adopted XP curve)", function(it)
		it("computes the 100*L curve and levels with exact integer math", function()
			local PR = dm.requireModule(Shared.Economy.ProgressionRules)
			expect.equal(PR.xpRequiredForLevel(1), 100)
			expect.equal(PR.xpRequiredForLevel(3), 300)
			expect.equal(PR.cumulativeXpForLevel(1), 0)
			expect.equal(PR.cumulativeXpForLevel(2), 100)
			expect.equal(PR.cumulativeXpForLevel(3), 300)
			expect.equal(PR.cumulativeXpForLevel(4), 600)
			expect.equal(PR.cumulativeXpForLevel(5), 1000)
			expect.equal(PR.levelForXpTotal(0), 1)
			expect.equal(PR.levelForXpTotal(99), 1)
			expect.equal(PR.levelForXpTotal(100), 2)
			expect.equal(PR.levelForXpTotal(299), 2)
			expect.equal(PR.levelForXpTotal(300), 3)
			expect.equal(PR.levelForXpTotal(599), 3)
			expect.equal(PR.levelForXpTotal(600), 4)
			expect.equal(PR.levelForXpTotal(2664), 7)
		end)

		it(
			"grants XP only from earned dollars, unlocks workshop once at L3, cascades levels",
			function()
				local Progression = dm.requireModule(Server.Services.ProgressionService)
				local draft = ProfileSchema.createDefault()

				-- Refund & non-earned credits grant zero XP.
				draft.wallet.cash = 100
				expect.truthy(EconomyService.credit(draft, 500, "remove:home", 999999999))
				expect.equal(draft.progression.xpTotal, 0)

				-- $7 earned -> 0 XP, carry 7; +$5 earned -> 1 XP, carry 2.
				expect.truthy(EconomyService.creditEarned(draft, 7, "income:tick", 999999999))
				expect.equal(draft.progression.xpTotal, 0)
				expect.equal(draft.economy.xpDollarCarry, 7)
				expect.truthy(EconomyService.creditEarned(draft, 5, "income:tick", 999999999))
				expect.equal(draft.progression.xpTotal, 1)
				expect.equal(draft.economy.xpDollarCarry, 2)
				expect.equal(draft.wallet.lifetimeCashEarned, 12)

				-- Jump to 299 XP, then +1 XP -> L3 (300) -> unlock_workshop (+100) => 400 XP, xp=100.
				expect.truthy(Progression.grantXp(draft, 298, 1700000000))
				expect.equal(draft.progression.xpTotal, 299)
				expect.equal(draft.progression.level, 2)
				expect.falsy(draft.progression.unlockedBlueprints.urban_workshop)
				expect.truthy(Progression.grantXp(draft, 1, 1700000010))
				expect.equal(draft.progression.level, 3)
				expect.equal(draft.progression.xpTotal, 400)
				expect.equal(draft.progression.xp, 100)
				expect.equal(draft.progression.unlockedBlueprints.urban_workshop, true)
				expect.equal(draft.progression.completedMilestones.unlock_workshop, 1700000010)

				-- Re-reconciling milestones never re-grants unlock_workshop or layout milestones.
				Progression.reconcileMilestones(draft, 0, 1700000020)
				expect.equal(draft.progression.xpTotal, 400)

				-- Cascading level-ups from a fresh profile: +1000 XP -> L3 bonus +100 => 1100 => L5 (xp=100).
				local burst = ProfileSchema.createDefault()
				expect.truthy(Progression.grantXp(burst, 1000, 1700000030))
				expect.equal(burst.progression.xpTotal, 1100)
				expect.equal(burst.progression.level, 5)
				expect.equal(burst.progression.xp, 100)
				expect.equal(burst.progression.unlockedBlueprints.urban_workshop, true)
				expect.truthy((ProfileSchema.validate(burst)))
			end
		)

		it(
			"reconciles grant-once layout & income milestones without undo/rejoin farming",
			function()
				local Progression = dm.requireModule(Server.Services.ProgressionService)
				local draft = ProfileSchema.createDefault()
				draft.cityLayout.pieces = {
					{ uid = 1, id = "corner_studio", x = 0, z = 0, r = 0, tier = 1 },
					{ uid = 2, id = "courtyard_home", x = 6, z = 0, r = 0, tier = 1 },
					{ uid = 3, id = "courtyard_home", x = 12, z = 0, r = 0, tier = 1 },
				}
				draft.cityLayout.nextUid = 4
				Progression.reconcileMilestones(draft, 49, 1700000100)
				expect.equal(
					draft.progression.xpTotal,
					75,
					"first_building + first_studio + three_buildings"
				)
				expect.equal(draft.progression.completedMilestones.first_building, 1700000100)

				-- Remove all buildings & reconcile at 0 income: nothing revoked, nothing re-granted.
				draft.cityLayout.pieces = {}
				Progression.reconcileMilestones(draft, 0, 1700000200)
				expect.equal(draft.progression.xpTotal, 75)
				expect.equal(draft.progression.completedMilestones.first_building, 1700000100)
				expect.truthy((ProfileSchema.validate(draft)))
			end
		)
	end)

	describe("Phase 3B Q2 one-time starter grant (non-earned, grant-once)", function(it)
		it("tops up to max(cash, $1,000) once without touching lifetimeCashEarned or XP", function()
			local draft = ProfileSchema.createDefault()
			draft.wallet.cash = 120
			draft.wallet.lifetimeCashEarned = 500
			expect.truthy(EconomyService.claimStarterGrant(draft, 1000, 999999999, 1700000300))
			expect.equal(draft.wallet.cash, 1000)
			expect.equal(draft.wallet.lifetimeCashEarned, 500, "grant is NOT earned income")
			expect.equal(draft.progression.xpTotal, 0, "grant awards no XP")
			expect.equal(draft.progression.completedMilestones.starter_grant, 1700000300)
			expect.equal(draft.wallet.ledger[1].amount, 880)
			expect.equal(draft.wallet.ledger[1].reason, "starter_grant")

			-- Spend down to $40, then call again (rejoin): marker prevents a second top-up.
			expect.truthy(EconomyService.debit(draft, 960, "place:test", 999999999))
			expect.equal(draft.wallet.cash, 40)
			expect.truthy(EconomyService.claimStarterGrant(draft, 1000, 999999999, 1700000400))
			expect.equal(draft.wallet.cash, 40, "second claim is a no-op")
			expect.equal(draft.progression.completedMilestones.starter_grant, 1700000300)

			-- Richer existing profile keeps its cash but still records the marker.
			local rich = ProfileSchema.createDefault()
			rich.wallet.cash = 2500
			expect.truthy(EconomyService.claimStarterGrant(rich, 1000, 999999999, 1700000500))
			expect.equal(rich.wallet.cash, 2500)
			expect.equal(#rich.wallet.ledger, 0)
			expect.equal(rich.progression.completedMilestones.starter_grant, 1700000500)
			expect.truthy((ProfileSchema.validate(rich)))
		end)
	end)

	describe("Phase 3B IncomeScheduler online accrual, catch-up & 60s save cadence", function(it)
		DataService:Init()
		DataService:Start()

		local nextCityUserId = 9200
		local function makeCityFixture(opts)
			local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
			local IncomeScheduler = dm.requireModule(Server.Services.IncomeScheduler)
			local worldHolder = dm.Instance.new("Folder", dm.workspace)
			local plots = PlotService.createManager({
				dataService = DataService,
				worldParent = worldHolder,
				buildWorld = true,
			})
			local manager = BuildingTransactions.create({
				dataService = DataService,
				plotManager = plots,
				renderer = BuildingRenderer.create(plots.world.plotRefs),
				economyEnabled = true,
				economy = Balance.createPolicy(),
				incomeOverrides = Balance.INCOME_PER_MINUTE,
				categoryMultipliers = Balance.CATEGORY_MULTIPLIERS,
				maxCityIncome = Balance.MAX_CITY_INCOME,
			})
			local saveCalls = 0
			local insideMutate = false
			local realMutate = DataService.mutate
			local mutateCalls = 0
			local trackedData = {
				isLoaded = DataService.isLoaded,
				getSnapshot = DataService.getSnapshot,
				mutate = function(player, mutator)
					mutateCalls += 1
					insideMutate = true
					local res = realMutate(player, mutator)
					insideMutate = false
					return res
				end,
			}
			local diagnostics = {}
			local scheduler = IncomeScheduler.create({
				dataService = trackedData,
				enabled = if opts and opts.enabled ~= nil then opts.enabled else true,
				policy = Balance.createPolicy(),
				incomeOverrides = Balance.INCOME_PER_MINUTE,
				categoryMultipliers = Balance.CATEGORY_MULTIPLIERS,
				maxCityIncome = Balance.MAX_CITY_INCOME,
				requestSave = function(_player)
					expect.falsy(insideMutate, "passive save must never fire inside mutate")
					saveCalls += 1
				end,
				onDiagnostic = function(key)
					diagnostics[key] = (diagnostics[key] or 0) + 1
				end,
			})
			local mayor = (function()
				nextCityUserId += 1
				return dm.createMockPlayer(nextCityUserId, "PaceMayor")
			end)()
			DataService:OnPlayerAdded(mayor)
			DataService.mutate(mayor, function(draft)
				draft.wallet.cash = (opts and opts.startingCash) or Balance.STARTING_CASH
			end)
			plots:onPlayerAdded(mayor)
			expect.truthy(manager:start(mayor).ok)
			scheduler:onPlayerAdded(mayor)
			local stats = {
				saves = function()
					return saveCalls
				end,
				mutates = function()
					return mutateCalls
				end,
				diagnostics = diagnostics,
			}
			local function cleanup()
				scheduler:stop(mayor)
				manager:stop(mayor)
				plots:shutdown()
				DataService:OnPlayerRemoving(mayor)
				mayor:Destroy()
				worldHolder:Destroy()
			end
			return manager, scheduler, mayor, stats, cleanup
		end

		it(
			"does nothing when disabled or on an empty plot, and catches up missed ticks exactly",
			function()
				local m, sched, mayor, stats, cleanup = makeCityFixture({ enabled = false })
				sched:step(120)
				expect.equal(stats.mutates(), 0, "disabled scheduler never mutates")
				expect.equal(stats.saves(), 0)
				cleanup()

				local m, sched, mayor, stats2, cleanup2 = makeCityFixture()
				sched:step(30)
				expect.equal(stats2.mutates(), 0, "empty plot (rate 0, carry 0) skips mutate")
				expect.truthy(m:place(mayor, "corner_studio", 0, 0, 0).ok)
				expect.truthy(m:place(mayor, "courtyard_home", 6, 0, 0).ok)
				expect.truthy(m:place(mayor, "courtyard_home", 12, 0, 0).ok)
				local beforeMut = stats2.mutates()

				sched:step(4.9)
				expect.equal(
					stats2.mutates(),
					beforeMut,
					"sub-tick dt accumulates without mutating"
				)
				sched:step(0.1)
				local snap1 = DataService.getSnapshot(mayor)
				expect.equal(snap1.wallet.cash, 104, "t=5s: floor(49/12) = 4")
				expect.equal(stats2.saves(), 0, "no passive save before 60s cadence")

				-- 13.2s hitch: 2 missed ticks caught up + 3.2s remainder retained.
				sched:step(13.2)
				local snap2 = DataService.getSnapshot(mayor)
				expect.equal(snap2.wallet.cash, 112, "t=18.2s: 3 ticks paid $12 total ($4 + $8)")
				expect.equal(snap2.wallet.lifetimeCashEarned, 12)
				sched:step(41.8)
				-- Total simulated online time = 60.0s -> exactly $49 earned, 1 passive save.
				local snap3 = DataService.getSnapshot(mayor)
				expect.equal(
					snap3.wallet.lifetimeCashEarned,
					49,
					"60s online at $49/min earns exactly $49"
				)
				expect.equal(snap3.wallet.cash, 149)
				expect.equal(stats2.saves(), 1, "passive save requested at 60s cadence")
				cleanup()
			end
		)

		it(
			"handles a full vault without error spam and stops accruing after session release",
			function()
				local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
				local m, sched, mayor, stats, cleanup =
					makeCityFixture({ startingCash = Balance.MAX_CASH })
				expect.truthy(m:place(mayor, "corner_studio", 0, 0, 0).ok)
				DataService.mutate(mayor, function(draft)
					draft.wallet.cash = Balance.MAX_CASH
				end)
				local ledgerBefore = #DataService.getSnapshot(mayor).wallet.ledger
				sched:step(120)
				local snap = DataService.getSnapshot(mayor)
				expect.equal(snap.wallet.cash, Balance.MAX_CASH)
				expect.equal(
					#snap.wallet.ledger,
					ledgerBefore,
					"full vault writes no ledger entries"
				)
				expect.equal(stats.saves(), 0, "no save requested when nothing was credited")
				expect.truthy((stats.diagnostics.incomeVaultFullSkips or 0) >= 1)
				expect.equal(stats.diagnostics.profileMutationFailures, nil)

				sched:onPlayerRemoving(mayor)
				local mutBefore = stats.mutates()
				sched:step(60)
				expect.equal(stats.mutates(), mutBefore, "released player never accrues")
				cleanup()
			end
		)

		it(
			"pauses on a near-cap tick that would exceed maxCash and resumes after spending",
			function()
				local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
				local m, sched, mayor, stats, cleanup = makeCityFixture()
				expect.truthy(m:place(mayor, "corner_studio", 0, 0, 0).ok)
				DataService.mutate(mayor, function(draft)
					draft.wallet.cash = Balance.MAX_CASH - 1
				end)
				local ledgerBefore = #DataService.getSnapshot(mayor).wallet.ledger
				sched:step(5)
				local paused = DataService.getSnapshot(mayor)
				expect.equal(
					paused.wallet.cash,
					Balance.MAX_CASH - 1,
					"partial over-cap tick is not clamped"
				)
				expect.equal(#paused.wallet.ledger, ledgerBefore)
				expect.equal(stats.diagnostics.incomeVaultFullSkips, 1)
				expect.equal(stats.diagnostics.profileMutationFailures, nil)

				expect.truthy(m:place(mayor, "courtyard_home", 6, 0, 0).ok)
				sched:step(5)
				local resumed = DataService.getSnapshot(mayor)
				expect.equal(
					resumed.wallet.cash,
					Balance.MAX_CASH - 1 - 250 + 3,
					"accrual resumes at $37/min (floor(37/12)=3) once below cap"
				)
				expect.equal(stats.saves(), 0, "60s cadence not yet reached")
				cleanup()
			end
		)

		it(
			"Friday #3: machine-verified early-game XP walkthrough matches corrected timeline",
			function()
				local m, sched, mayor, _stats, cleanup = makeCityFixture()
				local elapsed = 0
				local level2At = nil
				local level3At = nil

				local function placeChecked(id, x, z)
					local res = m:place(mayor, id, x, z, 0)
					expect.truthy(res.ok, id .. ": " .. tostring(res.err))
					local prog = DataService.getSnapshot(mayor).progression
					if level2At == nil and prog.level >= 2 then
						level2At = elapsed
					end
					if level3At == nil and prog.level >= 3 then
						level3At = elapsed
					end
				end

				local function advanceUntil(canAfford)
					while not canAfford() do
						sched:step(5)
						elapsed += 5
						local prog = DataService.getSnapshot(mayor).progression
						if level2At == nil and prog.level >= 2 then
							level2At = elapsed
						end
						if level3At == nil and prog.level >= 3 then
							level3At = elapsed
						end
						expect.truthy(elapsed <= 3600, "walkthrough timed out")
					end
				end

				placeChecked("corner_studio", 0, 0)
				placeChecked("courtyard_home", 0, 6)
				placeChecked("courtyard_home", 6, 6)
				local s0 = DataService.getSnapshot(mayor)
				expect.equal(s0.wallet.cash, 100)
				expect.equal(s0.progression.xpTotal, 75)
				expect.equal(m:getState(mayor).value.economy.cityIncomePerMinute, 49)

				advanceUntil(function()
					return DataService.getSnapshot(mayor).wallet.cash >= 400
				end)
				expect.equal(elapsed, 370, "2nd Studio affordable at 6m 10s (370s)")
				expect.equal(level2At, 310, "Level 2 reached at 5m 10s (310s)")
				placeChecked("corner_studio", 4, 0)
				local s1 = DataService.getSnapshot(mayor)
				expect.equal(s1.wallet.cash, 2)
				expect.equal(s1.progression.xpTotal, 105)

				advanceUntil(function()
					return DataService.getSnapshot(mayor).wallet.cash >= 400
				end)
				expect.equal(elapsed, 695, "3rd Studio affordable at 11m 35s (695s)")
				placeChecked("corner_studio", 8, 0)
				local s2 = DataService.getSnapshot(mayor)
				expect.equal(s2.wallet.cash, 3)
				expect.equal(s2.progression.xpTotal, 195, "five_buildings +50 fired")
				expect.equal(m:getState(mayor).value.economy.cityIncomePerMinute, 99)

				advanceUntil(function()
					return DataService.getSnapshot(mayor).wallet.cash >= 400
				end)
				expect.equal(elapsed, 940, "4th Studio affordable at 15m 40s (940s)")
				placeChecked("corner_studio", 12, 0)
				local s3 = DataService.getSnapshot(mayor)
				expect.equal(s3.wallet.cash, 7)
				expect.equal(m:getState(mayor).value.economy.cityIncomePerMinute, 124)
				expect.equal(level3At, 940, "Level 3 reached at 15m 40s via income_100 milestone")
				expect.equal(s3.progression.level, 3)
				expect.equal(s3.progression.xpTotal, 410, "310 + 100 unlock_workshop bonus")
				expect.equal(s3.progression.xp, 110)
				expect.equal(s3.progression.unlockedBlueprints.urban_workshop, true)

				advanceUntil(function()
					return DataService.getSnapshot(mayor).wallet.cash >= 900
				end)
				expect.equal(elapsed, 1375, "1st Urban Workshop affordable at 22m 55s (1375s)")
				placeChecked("urban_workshop", 0, 12)
				local s4 = DataService.getSnapshot(mayor)
				expect.equal(s4.wallet.cash, 6)
				expect.equal(m:getState(mayor).value.economy.cityIncomePerMinute, 179)
				expect.equal(s4.progression.xpTotal, 500)
				expect.truthy(ProfileSchema.validateClientSnapshot(DataService.getSnapshot(mayor)))
				cleanup()
			end
		)
	end)

	describe(
		"Phase 3B DataService starter-grant wiring & HUD gating (production stays inert)",
		function(it)
			it(
				"applies configured starter grant on join before first snapshot and defaults off",
				function()
					local plr = dm.createMockPlayer(9601, "StarterJoinMayor")
					DataService:OnPlayerAdded(plr)
					local snapDefault = DataService.getSnapshot(plr)
					expect.equal(
						snapDefault.wallet.cash,
						0,
						"unconfigured DataService grants nothing"
					)
					expect.equal(snapDefault.progression.completedMilestones.starter_grant, nil)
					DataService:OnPlayerRemoving(plr)
					plr:Destroy()

					DataService.configureStarterGrant({ startingCash = 1000, maxCash = 999999999 })
					local firstSnap = nil
					local conn = DataService.ProfileLoaded:Connect(function(_p, snap)
						firstSnap = snap
					end)
					local plr2 = dm.createMockPlayer(9602, "StarterJoinConfigured")
					DataService:OnPlayerAdded(plr2)
					conn:Disconnect()
					DataService.configureStarterGrant(nil)
					expect.truthy(firstSnap)
					expect.equal(
						firstSnap.wallet.cash,
						1000,
						"first ProfileLoaded snapshot already includes top-up"
					)
					expect.equal(firstSnap.wallet.lifetimeCashEarned, 0)
					expect.equal(firstSnap.progression.xpTotal, 0)
					DataService:OnPlayerRemoving(plr2)
					plr2:Destroy()
				end
			)

			it("BuildingHud economy pill stays hidden unless explicitly enabled", function()
				local BuildingHud = dm.requireModule(Client.UI.BuildingHud)
				local guiHolder = dm.Instance.new("Folder", dm.workspace)
				local hud = BuildingHud.mount(guiHolder, {
					onOpen = function() end,
					onSelect = function() end,
					onRemove = function() end,
					onMove = function() end,
					onInspect = function() end,
					onRotate = function() end,
					onConfirm = function() end,
					onCancel = function() end,
					onUndo = function() end,
					onRedo = function() end,
				})
				hud:setState({ cityLayout = { pieces = {}, nextUid = 1 }, unlockedBlueprints = {} })
				expect.falsy(
					hud:isEconomyVisible(),
					"hidden by default while production economy is off"
				)
				hud:setEconomy({
					enabled = true,
					cash = 750,
					cityIncomePerMinute = 124,
					maxCityIncome = 1500,
					level = 3,
					xp = 110,
					xpRequired = 300,
				})
				expect.truthy(hud:isEconomyVisible())
				expect.truthy(string.find(hud:getEconomyText(), "750", 1, true) ~= nil)
				expect.truthy(string.find(hud:getEconomyText(), "124", 1, true) ~= nil)
				hud:setEconomy(nil)
				expect.falsy(hud:isEconomyVisible())
				hud:destroy()
				guiHolder:Destroy()
			end)

			it(
				"rolls back grant-once milestone XP when model attach aborts an economic commit",
				function()
					local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
					local worldHolder = dm.Instance.new("Folder", dm.workspace)
					local plots = PlotService.createManager({
						dataService = DataService,
						worldParent = worldHolder,
						buildWorld = true,
					})
					local base = BuildingRenderer.create(plots.world.plotRefs)
					local origPrepare = base.prepare
					base.prepare = function(selfR, plotId, rec)
						local prepared = origPrepare(selfR, plotId, rec)
						prepared.attach = function()
							error("simulated_attach_failure")
						end
						return prepared
					end
					local manager = BuildingTransactions.create({
						dataService = DataService,
						plotManager = plots,
						renderer = base,
						economyEnabled = true,
						economy = Balance.createPolicy(),
						incomeOverrides = Balance.INCOME_PER_MINUTE,
						categoryMultipliers = Balance.CATEGORY_MULTIPLIERS,
						maxCityIncome = Balance.MAX_CITY_INCOME,
					})
					local mayor = dm.createMockPlayer(9701, "AttachXpMayor")
					DataService:OnPlayerAdded(mayor)
					DataService.mutate(mayor, function(draft)
						draft.wallet.cash = 1000
					end)
					plots:onPlayerAdded(mayor)
					expect.truthy(manager:start(mayor).ok)
					expect.falsy(manager:place(mayor, "corner_studio", 0, 0, 0).ok)
					local snap = DataService.getSnapshot(mayor)
					expect.equal(
						snap.progression.xpTotal,
						0,
						"failed attach grants zero milestone XP"
					)
					expect.equal(snap.progression.completedMilestones.first_building, nil)
					expect.equal(snap.progression.completedMilestones.first_studio, nil)
					expect.equal(snap.wallet.cash, 1000)
					manager:stop(mayor)
					plots:shutdown()
					DataService:OnPlayerRemoving(mayor)
					mayor:Destroy()
					worldHolder:Destroy()
				end
			)

			it(
				"Friday PR #2 condition: beforePlotRelease cleans models while ownership holds before FIFO handoff",
				function()
					local worldHolder = dm.Instance.new("Folder", dm.workspace)
					local plots = PlotService.createManager({
						dataService = DataService,
						worldParent = worldHolder,
						buildWorld = true,
					})
					local coordinator = BuildingTransactions.create({
						dataService = DataService,
						plotManager = plots,
						renderer = BuildingRenderer.create(plots.world.plotRefs),
						economyEnabled = false,
						onPlotQuarantined = PlotService.quarantinePlot,
					})
					plots.canAssignPlot = function(plotId)
						return not coordinator:isPlotQuarantined(plotId)
					end
					local ownershipSeenDuringRelease = nil
					plots.beforePlotRelease = function(userId)
						local assigned = plots:getAssignedPlotId(userId)
						local slotState = if assigned ~= nil
							then plots:getPlotState(assigned)
							else nil
						ownershipSeenDuringRelease = assigned ~= nil
							and slotState ~= nil
							and slotState.ownerUserId == userId
						for _, plr in dm.Players:GetPlayers() do
							if plr.UserId == userId then
								coordinator:stop(plr)
								return
							end
						end
					end
					local occupants = {}
					for i = 1, 8 do
						local plr = dm.createMockPlayer(9800 + i, "ReleaseOcc" .. i)
						DataService:OnPlayerAdded(plr)
						plots:onPlayerAdded(plr)
						table.insert(occupants, plr)
					end
					local first = occupants[1]
					local firstPlot = plots:getAssignedPlotId(first.UserId)
					expect.truthy(coordinator:start(first).ok)
					expect.truthy(coordinator:place(first, "planter", 0, 0, 0).ok)
					expect.truthy(
						plots.world.plotRefs[firstPlot].plotModel:FindFirstChild("Building_1")
							~= nil
					)

					local waiter = dm.createMockPlayer(9899, "ReleaseWaiter")
					DataService:OnPlayerAdded(waiter)
					plots:onPlayerAdded(waiter)
					expect.equal(plots:getAssignedPlotId(waiter.UserId), nil, "9th player queues")

					plots:onPlayerRemoving(first)
					expect.equal(
						ownershipSeenDuringRelease,
						true,
						"hook runs while ownership still verifies"
					)
					expect.equal(
						plots.world.plotRefs[firstPlot].plotModel:FindFirstChild("Building_1"),
						nil,
						"outgoing building models cleaned before handoff"
					)
					expect.equal(
						plots:getAssignedPlotId(waiter.UserId),
						firstPlot,
						"FIFO handoff to queued player"
					)

					for _, plr in occupants do
						if plr ~= first then
							coordinator:stop(plr)
							plots:onPlayerRemoving(plr)
						end
						DataService:OnPlayerRemoving(plr)
						plr:Destroy()
					end
					coordinator:stop(waiter)
					plots:onPlayerRemoving(waiter)
					DataService:OnPlayerRemoving(waiter)
					waiter:Destroy()
					plots:shutdown()
					worldHolder:Destroy()
				end
			)

			it(
				"exposes friendly domain copy for economic rejections without leaking internals",
				function()
					local BuildingController =
						dm.requireModule(Client.Controllers.BuildingController)
					expect.equal(
						BuildingController.domainErrorMessage("insufficient_funds"),
						"Not enough cash for this purchase."
					)
					expect.equal(
						BuildingController.domainErrorMessage("cash_limit_exceeded"),
						"Your vault is at its cash limit. Spend cash before earning or claiming more."
					)
					expect.equal(
						BuildingController.domainErrorMessage("economy_unavailable"),
						"City economy is not enabled on this server yet."
					)
				end
			)
		end
	)
	describe(
		"Friday review #1 follow-up: applyDelta, legacy carries & scheduler priority",
		function(it)
			it(
				"applyDelta enforces maxCash on zero deltas and on negative deltas from over-cap balances",
				function()
					local draft = ProfileSchema.createDefault()
					draft.wallet.cash = 1200
					local before = deepCopy(draft)

					local zeroBadCap, zeroBadCapErr =
						EconomyService.applyDelta(draft, 0, "undo:test", 0)
					expect.falsy(zeroBadCap, "zero delta must still reject an invalid cap")
					expect.equal(zeroBadCapErr, "invalid_limit")

					local zeroOver, zeroOverErr =
						EconomyService.applyDelta(draft, 0, "undo:test", 1000)
					expect.falsy(zeroOver, "zero delta must not rubber-stamp an over-cap balance")
					expect.equal(zeroOverErr, "cash_limit_exceeded")

					local negSmall, negSmallErr =
						EconomyService.applyDelta(draft, -100, "redo:place", 1000)
					expect.falsy(negSmall, "1200 - 100 = 1100 still exceeds maxCash=1000")
					expect.equal(negSmallErr, "cash_limit_exceeded")
					expect.truthy(deepEqual(draft, before))

					local negOk, negErr = EconomyService.applyDelta(draft, -250, "redo:place", 1000)
					expect.truthy(negOk, tostring(negErr))
					expect.equal(draft.wallet.cash, 950)
					expect.equal(draft.wallet.lifetimeCashEarned, 0)
					expect.equal(draft.progression.xpTotal, 0)
				end
			)

			it(
				"migrates legacy v2 profiles by backfilling xpDollarCarry and clamping out-of-range carries",
				function()
					local legacy = ProfileSchema.createDefault()
					legacy.schemaVersion = 2
					legacy.wallet.cash = 750
					legacy.economy = { fractionalCarry = 25 } -- no xpDollarCarry (Phase 3A era)
					local migrated = ProfileMigrations.migrateAndValidate(legacy)
					expect.truthy(migrated.ok, tostring(migrated.err))
					expect.equal(migrated.value.economy.fractionalCarry, 1)
					expect.equal(migrated.value.economy.xpDollarCarry, 0)
					expect.equal(migrated.value.wallet.cash, 750)

					local legacy2 = ProfileSchema.createDefault()
					legacy2.schemaVersion = 2
					legacy2.economy = { fractionalCarry = -5, xpDollarCarry = 13 }
					local migrated2 = ProfileMigrations.migrateAndValidate(legacy2)
					expect.truthy(migrated2.ok, tostring(migrated2.err))
					expect.equal(migrated2.value.economy.fractionalCarry, 7)
					expect.equal(migrated2.value.economy.xpDollarCarry, 3)

					-- Direct reconcile (DataStore load path) must also self-heal so validate passes.
					local healed = ProfileSchema.reconcile(legacy2)
					local valid, vErr = ProfileSchema.validate(healed)
					expect.truthy(valid, tostring(vErr))
					expect.equal(healed.economy.fractionalCarry, 7)
					expect.equal(healed.economy.xpDollarCarry, 3)
				end
			)

			it(
				"stops IncomeScheduler before BuildingService, PlotService & DataService on player removal",
				function()
					local IncomeScheduler = dm.requireModule(Server.Services.IncomeScheduler)
					local BuildingService = dm.requireModule(Server.Services.BuildingService)
					local ServiceRegistry = dm.requireModule(Server.Core.ServiceRegistry)
					-- Higher Priority boots earlier; OnPlayerRemoving runs lowest-first.
					expect.truthy(IncomeScheduler.Priority < BuildingService.Priority)
					expect.truthy(BuildingService.Priority < PlotService.Priority)
					expect.truthy(PlotService.Priority < DataService.Priority)

					local registry = ServiceRegistry.create()
					local order = {}
					local function probe(name, priority)
						registry:register({
							Name = name,
							Priority = priority,
							OnPlayerRemoving = function()
								table.insert(order, name)
							end,
						})
					end
					probe("DataService", DataService.Priority)
					probe("PlotService", PlotService.Priority)
					probe("BuildingService", BuildingService.Priority)
					probe("IncomeScheduler", IncomeScheduler.Priority)
					registry:boot()
					registry:dispatchPlayerRemoving({ Name = "Tester" })
					expect.equal(
						table.concat(order, ","),
						"IncomeScheduler,BuildingService,PlotService,DataService"
					)
				end
			)
		end
	)
	describe("Friday final review P1/P2: mutation retry & partial-interval semantics", function(it)
		DataService:Init()
		DataService:Start()

		local nextP1UserId = 9500
		local function makeRetryFixture()
			local Balance = dm.requireModule(Shared.Economy.EconomyBalance)
			local IncomeScheduler = dm.requireModule(Server.Services.IncomeScheduler)
			local worldHolder = dm.Instance.new("Folder", dm.workspace)
			local plots = PlotService.createManager({
				dataService = DataService,
				worldParent = worldHolder,
				buildWorld = true,
			})
			local manager = BuildingTransactions.create({
				dataService = DataService,
				plotManager = plots,
				renderer = BuildingRenderer.create(plots.world.plotRefs),
				economyEnabled = true,
				economy = Balance.createPolicy(),
				incomeOverrides = Balance.INCOME_PER_MINUTE,
				categoryMultipliers = Balance.CATEGORY_MULTIPLIERS,
				maxCityIncome = Balance.MAX_CITY_INCOME,
			})
			local realMutate = DataService.mutate
			local control = {
				failuresByUserId = {},
				mode = "reject",
				mutateCalls = 0,
				saveCalls = 0,
				diagnostics = {},
			}
			local trackedData = {
				isLoaded = DataService.isLoaded,
				getSnapshot = DataService.getSnapshot,
				mutate = function(player, mutator)
					control.mutateCalls += 1
					local remaining = control.failuresByUserId[player.UserId] or 0
					if remaining > 0 then
						control.failuresByUserId[player.UserId] = remaining - 1
						if control.mode == "throw" then
							error("injected_income_mutate_throw")
						end
						return { ok = false, err = "mutation_failed" }
					end
					return realMutate(player, mutator)
				end,
			}
			local scheduler = IncomeScheduler.create({
				dataService = trackedData,
				enabled = true,
				policy = Balance.createPolicy(),
				incomeOverrides = Balance.INCOME_PER_MINUTE,
				categoryMultipliers = Balance.CATEGORY_MULTIPLIERS,
				maxCityIncome = Balance.MAX_CITY_INCOME,
				requestSave = function()
					control.saveCalls += 1
				end,
				onDiagnostic = function(key)
					control.diagnostics[key] = (control.diagnostics[key] or 0) + 1
				end,
			})
			local players = {}
			local function addPlayer()
				nextP1UserId += 1
				local mayor = dm.createMockPlayer(nextP1UserId, "RetryMayor" .. nextP1UserId)
				DataService:OnPlayerAdded(mayor)
				DataService.mutate(mayor, function(draft)
					draft.wallet.cash = 1000
				end)
				plots:onPlayerAdded(mayor)
				local started = manager:start(mayor)
				expect.truthy(started.ok, tostring(started.err))
				scheduler:onPlayerAdded(mayor)
				table.insert(players, mayor)
				return mayor
			end
			local function readEconomy(mayor)
				local out = nil
				local res = DataService.mutate(mayor, function(draft)
					out = {
						fractionalCarry = draft.economy.fractionalCarry,
						xpDollarCarry = draft.economy.xpDollarCarry,
					}
				end)
				expect.truthy(res.ok)
				return out
			end
			local function cleanup()
				for _, mayor in players do
					scheduler:stop(mayor)
					manager:stop(mayor)
					DataService:OnPlayerRemoving(mayor)
					mayor:Destroy()
				end
				plots:shutdown()
				worldHolder:Destroy()
			end
			return manager, scheduler, addPlayer, control, readEconomy, cleanup
		end

		it(
			"P1: rejected income mutation preserves pending ticks and retries with zero income loss",
			function()
				local m, sched, addPlayer, control, readEconomy, cleanup = makeRetryFixture()
				local mayor = addPlayer()
				expect.truthy(m:place(mayor, "corner_studio", 0, 0, 0).ok) -- $1000 - $400 = $600, $25/min
				control.failuresByUserId[mayor.UserId] = 2

				sched:step(5)
				local s1 = DataService.getSnapshot(mayor)
				expect.equal(s1.wallet.cash, 600)
				expect.equal(s1.wallet.lifetimeCashEarned, 0)
				expect.equal(control.diagnostics.incomePayouts, nil)

				-- 1s retry cooldown suppresses per-frame retry storms while ticks stay pending.
				local callsAfterFirst = control.mutateCalls
				sched:step(0.5)
				expect.equal(
					control.mutateCalls,
					callsAfterFirst,
					"cooldown suppresses hot-loop retry"
				)
				sched:step(0.5) -- t=6s: cooldown elapsed -> retry #2 fails
				expect.equal(control.mutateCalls, callsAfterFirst + 1)
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 0)
				expect.equal(control.diagnostics.incomeMutationFailures, 2)

				-- t=9s: retry #3 commits the 1 matured tick (accumulated 9 -> 4s remainder).
				sched:step(3)
				local s2 = DataService.getSnapshot(mayor)
				expect.equal(s2.wallet.lifetimeCashEarned, 2, "first pending Studio tick pays $2")
				expect.equal(s2.wallet.cash, 602)
				expect.equal(readEconomy(mayor).fractionalCarry, 1)

				-- t=10s: remainder 4s + 1s = second tick commits -> $2 more, carry 2.
				sched:step(1)
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 4)
				expect.equal(DataService.getSnapshot(mayor).wallet.cash, 604)
				expect.equal(readEconomy(mayor).fractionalCarry, 2)

				-- 10 more ticks = 12 committed ticks total -> exactly $25 earned, carry 0.
				for _ = 1, 10 do
					sched:step(5)
				end
				local s3 = DataService.getSnapshot(mayor)
				expect.equal(
					s3.wallet.lifetimeCashEarned,
					25,
					"zero income lost across failed mutations"
				)
				expect.equal(s3.wallet.cash, 625)
				expect.equal(readEconomy(mayor).fractionalCarry, 0)
				expect.equal(control.saveCalls, 1, "one coalesced passive save after 60s+")
				cleanup()
			end
		)

		it(
			"P1: thrown mutate error is isolated per player, never wedges the loop, and retries intact",
			function()
				local m, sched, addPlayer, control, _readEconomy, cleanup = makeRetryFixture()
				control.mode = "throw"
				local mayorA = addPlayer() -- lower UserId: processed first
				local mayorB = addPlayer()
				expect.truthy(m:place(mayorA, "corner_studio", 0, 0, 0).ok)
				expect.truthy(m:place(mayorB, "corner_studio", 0, 0, 0).ok)
				control.failuresByUserId[mayorA.UserId] = 1

				local stepOk, stepErr = pcall(function()
					sched:step(5)
				end)
				expect.truthy(stepOk, tostring(stepErr))
				expect.equal(
					DataService.getSnapshot(mayorA).wallet.lifetimeCashEarned,
					0,
					"throwing player's mutation did not commit"
				)
				expect.equal(
					DataService.getSnapshot(mayorB).wallet.lifetimeCashEarned,
					2,
					"other players in the same frame still accrue ($2)"
				)

				sched:step(5)
				expect.equal(
					DataService.getSnapshot(mayorA).wallet.lifetimeCashEarned,
					4,
					"scheduler not wedged: A catches up both pending ticks ($4)"
				)
				expect.equal(DataService.getSnapshot(mayorB).wallet.lifetimeCashEarned, 4)
				cleanup()
			end
		)

		it(
			"P2: mid-interval placement uses whole-tick boundary rate without phase reset or idle banking",
			function()
				local m, sched, addPlayer, control, readEconomy, cleanup = makeRetryFixture()
				local mayor = addPlayer()

				-- Idle empty-plot time is never banked toward a later placement.
				sched:step(30)
				sched:step(2) -- partial interval: accumulated = 2s on empty plot
				local xpBefore = DataService.getSnapshot(mayor).progression.xpTotal
				local p1 = m:place(mayor, "corner_studio", 0, 0, 0)
				expect.truthy(p1.ok)
				expect.equal(readEconomy(mayor).fractionalCarry, 0, "placement never writes carry")
				expect.equal(
					DataService.getSnapshot(mayor).progression.xpTotal - xpBefore,
					50,
					"only first_building + first_studio milestones (+50), 0 placement XP"
				)

				sched:step(2) -- t=4s: still below 5s boundary -> no payout
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 0)
				local p2 = m:place(mayor, "corner_studio", 6, 0, 0) -- $50/min at t=4s
				expect.truthy(p2.ok)

				sched:step(1) -- t=5s boundary: whole tick settles at committed boundary rate $50/min
				local s5 = DataService.getSnapshot(mayor)
				expect.equal(s5.wallet.lifetimeCashEarned, 4, "floor(50/12) = $4 at boundary rate")
				expect.equal(readEconomy(mayor).fractionalCarry, 2)
				expect.equal(control.mutateCalls, 1, "no mutate before the first 5s boundary")

				sched:step(5) -- t=10s: carry 2 + 50 = 52 -> $4, carry 4
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 8)
				expect.equal(readEconomy(mayor).fractionalCarry, 4)
				cleanup()
			end
		)

		it(
			"P2: mid-interval removal uses boundary rate, retains prior twelfths at $0/min & pays on resume",
			function()
				local m, sched, addPlayer, control, readEconomy, cleanup = makeRetryFixture()
				local mayor = addPlayer()
				local p1 = m:place(mayor, "corner_studio", 0, 0, 0)
				local p2 = m:place(mayor, "corner_studio", 6, 0, 0)
				expect.truthy(p1.ok and p2.ok) -- $200 cash left, $50/min

				sched:step(5) -- t=5: $4 earned, carry = 2
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 4)
				expect.equal(readEconomy(mayor).fractionalCarry, 2)

				sched:step(3) -- t=8: partial interval
				local xpBeforeRemove = DataService.getSnapshot(mayor).progression.xpTotal
				expect.truthy(m:remove(mayor, p2.value.uid).ok) -- +$200 refund -> $400 cash, $25/min
				local afterRemove1 = DataService.getSnapshot(mayor)
				expect.equal(afterRemove1.wallet.cash, 404)
				expect.equal(
					afterRemove1.wallet.lifetimeCashEarned,
					4,
					"refund is not earned income"
				)
				expect.equal(
					afterRemove1.progression.xpTotal,
					xpBeforeRemove,
					"removal grants 0 XP"
				)
				expect.equal(readEconomy(mayor).fractionalCarry, 2, "removal never clears carry")

				sched:step(2) -- t=10 boundary: settles at NEW $25/min rate (carry 2 + 25 = 27 -> $2, carry 3)
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 6)
				expect.equal(readEconomy(mayor).fractionalCarry, 3)

				sched:step(2) -- t=12: partial interval, remove last Studio -> $0/min
				expect.truthy(m:remove(mayor, p1.value.uid).ok)
				local mutBeforeIdle = control.mutateCalls
				sched:step(30) -- t=42: zero-income ticks consumed with NO mutate, carry 3 preserved
				expect.equal(control.mutateCalls, mutBeforeIdle, "zero-income plot skips mutate")
				expect.equal(DataService.getSnapshot(mayor).wallet.lifetimeCashEarned, 6)
				expect.equal(
					readEconomy(mayor).fractionalCarry,
					3,
					"prior twelfths survive $0/min idle"
				)

				-- Re-place a Home ($12/min) at t=42: prior carry 3 + 12 = 15 -> $1, carry 3.
				expect.truthy(m:place(mayor, "courtyard_home", 0, 6, 0).ok)
				sched:step(5)
				expect.equal(
					DataService.getSnapshot(mayor).wallet.lifetimeCashEarned,
					7,
					"retained 3/12 dollar pays out once positive income resumes"
				)
				expect.equal(readEconomy(mayor).fractionalCarry, 3)
				cleanup()
			end
		)

		it(
			"P1xP2: pending failed ticks settle at committed retry rate & failure counter is whitelisted",
			function()
				local Telemetry = dm.requireModule(Server.Services.TelemetryService)
				local beforeCount = Telemetry.getSnapshot().incomeMutationFailures
				expect.truthy(beforeCount ~= nil, "incomeMutationFailures must be whitelisted")
				Telemetry.increment("incomeMutationFailures")
				expect.equal(Telemetry.getSnapshot().incomeMutationFailures, beforeCount + 1)

				local m, sched, addPlayer, control, readEconomy, cleanup = makeRetryFixture()
				local mayor = addPlayer()
				expect.truthy(m:place(mayor, "corner_studio", 0, 0, 0).ok)
				control.failuresByUserId[mayor.UserId] = 1
				sched:step(5) -- t=5: 1 tick rejected (cooldown 1s)
				sched:step(0.5) -- t=5.5: still in cooldown, no retry
				expect.truthy(m:place(mayor, "corner_studio", 6, 0, 0).ok) -- now $50/min mid-retry
				sched:step(4.5) -- t=10: 2 pending ticks settle at committed $50/min -> floor(100/12) = $8
				local snap = DataService.getSnapshot(mayor)
				expect.equal(snap.wallet.lifetimeCashEarned, 8)
				expect.equal(snap.wallet.cash, 200 + 8)
				expect.equal(readEconomy(mayor).fractionalCarry, 4)
				expect.equal(control.diagnostics.incomeMutationFailures, 1)
				expect.equal(control.diagnostics.incomePayouts, 1)
				cleanup()
			end
		)
	end)
end
