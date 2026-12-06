--!strict
--[[
	IncomeScheduler.luau — Online-only passive income accrual (D4, D5, Q1, Q3).

	- One shared Heartbeat drives `step(dt)` for all tracked online sessions.
	- `create(options)` is fully headless-testable via `scheduler:step(dtSeconds)`;
	  only the live service `Start()` connects `RunService.Heartbeat` (when enabled).
	- Q3 catch-up: elapsed dt accumulates across frames; `floor((acc + 1e-9) / 5)`
	  consumes every elapsed 5s tick and `EconomyRules.accrueTicks` pays all missed
	  ticks in ONE `DataService.mutate` using exact integer twelfths (0..11).
	- Empty / zero-income plots consume elapsed ticks WITHOUT mutating (no banking
	  idle time to back-pay a building placed later).
	- Q1 passive saves: after earned income commits, `requestSave` fires outside
	  `mutate` at most once per `saveIntervalSeconds` (60s). Nominal unsaved window
	  at $1,500/min is ~$1,550 (60s + 2s debounce) PLUS DataStore latency/failures —
	  an estimate, NOT a strict durability guarantee.
	- PRODUCTION GATE: live service is registered with `enabled = false` until
	  Studio + live DataStore acceptance and explicit owner activation.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local EconomyBalance = require(Shared.Economy.EconomyBalance)
local EconomyRules = require(Shared.Economy.EconomyRules)
local EconomyService = require(script.Parent.EconomyService)
local ProgressionService = require(script.Parent.ProgressionService)
local TelemetryService = require(script.Parent.TelemetryService)

local EPSILON = 1e-9

export type Options = {
	dataService: any,
	enabled: boolean,
	policy: EconomyRules.TransactionPolicy,
	incomeOverrides: { [string]: number }?,
	categoryMultipliers: { [string]: number }?,
	maxCityIncome: number?,
	tickSeconds: number?,
	saveIntervalSeconds: number?,
	requestSave: ((player: Player) -> any)?,
	onDiagnostic: ((event: string) -> ())?,
}

type PlayerAccrual = {
	accumulated: number,
	saveElapsed: number,
	pendingSave: boolean,
}

local IncomeScheduler = {
	Name = "IncomeScheduler",
	-- ServiceRegistry orders Init/Start/OnPlayerAdded from HIGHEST priority to lowest
	-- (DataService 100 -> PlotService 80 -> BuildingService 70 -> IncomeScheduler 60)
	-- and OnPlayerRemoving in the reverse direction (60 -> 70 -> 80 -> 100), so the
	-- scheduler stops accrual before BuildingService/PlotService/DataService tear down.
	Priority = 60,
}

local liveScheduler: any = nil

function IncomeScheduler.create(options: Options): any
	local data = options.dataService
	local enabled = options.enabled == true and EconomyRules.isValidPolicy(options.policy)
	local policy = options.policy
	local maxCash = if EconomyRules.isValidPolicy(policy)
		then policy.maxCash
		else EconomyBalance.MAX_CASH
	local maxCityIncome = options.maxCityIncome or EconomyBalance.MAX_CITY_INCOME
	local tickSeconds = options.tickSeconds or EconomyBalance.INCOME_TICK_SECONDS
	local saveIntervalSeconds = options.saveIntervalSeconds
		or EconomyBalance.PASSIVE_SAVE_INTERVAL_SECONDS
	assert(tickSeconds > 0 and 60 % tickSeconds == 0, "tickSeconds must divide 60")
	assert(saveIntervalSeconds > 0, "saveIntervalSeconds must be positive")

	local incomeOverrides = options.incomeOverrides
	local categoryMultipliers = options.categoryMultipliers
	local requestSave = options.requestSave
	local onDiagnostic = options.onDiagnostic

	local tracked: { [Player]: PlayerAccrual } = {}
	local heartbeatConn: RBXScriptConnection? = nil
	local stepping = false
	local scheduler = {}

	local function diagnostic(event: string)
		if onDiagnostic ~= nil then
			onDiagnostic(event)
		end
	end

	function scheduler.isEnabled(_self: any): boolean
		return enabled
	end

	function scheduler.onPlayerAdded(_self: any, player: Player)
		if not enabled then
			return
		end
		if not data.isLoaded(player) then
			return
		end
		tracked[player] = {
			accumulated = 0,
			saveElapsed = 0,
			pendingSave = false,
		}
	end

	function scheduler.stop(_self: any, player: Player)
		tracked[player] = nil
	end

	scheduler.onPlayerRemoving = scheduler.stop

	function scheduler.step(_self: any, dtSeconds: number)
		if
			not enabled
			or stepping
			or type(dtSeconds) ~= "number"
			or dtSeconds ~= dtSeconds
			or dtSeconds == math.huge
			or dtSeconds <= 0
		then
			return
		end
		stepping = true
		local players: { Player } = {}
		for player in tracked do
			table.insert(players, player)
		end
		table.sort(players, function(a: Player, b: Player): boolean
			return a.UserId < b.UserId
		end)

		for _, player in players do
			local state = tracked[player]
			if state ~= nil then
				if not data.isLoaded(player) then
					tracked[player] = nil
				else
					state.accumulated += dtSeconds
					state.saveElapsed += dtSeconds
					local ticks = math.floor((state.accumulated + EPSILON) / tickSeconds)
					if ticks > 0 then
						state.accumulated = math.max(0, state.accumulated - ticks * tickSeconds)
						local snapshot = data.getSnapshot(player)
						if snapshot == nil then
							tracked[player] = nil
						else
							local rate = EconomyRules.cityIncomePerMinute(
								snapshot.cityLayout.pieces,
								incomeOverrides,
								categoryMultipliers,
								maxCityIncome
							)
							if rate == nil then
								diagnostic("incomeInvalidLayoutSkips")
							elseif rate > 0 then
								if snapshot.wallet ~= nil and snapshot.wallet.cash >= maxCash then
									-- Vault already full: skip mutate entirely, hold carry, no spam.
									diagnostic("incomeVaultFullSkips")
								else
									diagnostic("incomeTicks")
									local paidOut = false
									local vaultFull = false
									local res = data.mutate(player, function(draft: any)
										local freshRate, rateErr = EconomyRules.cityIncomePerMinute(
											draft.cityLayout.pieces,
											incomeOverrides,
											categoryMultipliers,
											maxCityIncome
										)
										if freshRate == nil then
											error(rateErr or "invalid_layout")
										end
										local payout, nextCarry = EconomyRules.accrueTicks(
											draft.economy.fractionalCarry,
											freshRate,
											ticks
										)
										if payout == nil or nextCarry == nil then
											error("invalid_accrual_state")
										end
										if payout > 0 then
											local ok, creditErr = EconomyService.creditEarned(
												draft,
												payout,
												"income:tick",
												maxCash
											)
											if ok then
												draft.economy.fractionalCarry = nextCarry
												paidOut = true
												local msOk, msErr =
													ProgressionService.reconcileMilestones(
														draft,
														freshRate
													)
												if not msOk then
													error(msErr)
												end
											elseif creditErr == "cash_limit_exceeded" then
												-- Pause accrual at cap without failing the mutation.
												vaultFull = true
											else
												error(creditErr)
											end
										else
											draft.economy.fractionalCarry = nextCarry
										end
									end)
									if paidOut and type(res) == "table" and res.ok == true then
										diagnostic("incomePayouts")
										state.pendingSave = true
									elseif vaultFull then
										diagnostic("incomeVaultFullSkips")
									end
								end
							end
						end
					end

					-- Q1: coalesced passive save request strictly OUTSIDE `data.mutate`.
					if
						tracked[player] == state
						and state.pendingSave
						and state.saveElapsed + EPSILON >= saveIntervalSeconds
					then
						state.pendingSave = false
						state.saveElapsed = 0
						if requestSave ~= nil then
							local ok, saveErr = pcall(function(): any
								requestSave(player)
								return nil
							end)
							if not ok then
								diagnostic("profileSaveFailures")
								warn("[IncomeScheduler] requestSave failed: " .. tostring(saveErr))
							end
						end
					end
				end
			end
		end
		stepping = false
	end

	function scheduler.start(_self: any)
		if not enabled or heartbeatConn ~= nil then
			return
		end
		heartbeatConn = RunService.Heartbeat:Connect(function(dt: number)
			scheduler:step(dt)
		end)
	end

	function scheduler.destroy(_self: any)
		if heartbeatConn ~= nil then
			heartbeatConn:Disconnect()
			heartbeatConn = nil
		end
		table.clear(tracked)
	end

	return scheduler
end

function IncomeScheduler:Init()
	assert(liveScheduler == nil, "[IncomeScheduler] Already initialized")
	local DataService = require(script.Parent.DataService)
	local activated = EconomyBalance.isActivated()
	liveScheduler = IncomeScheduler.create({
		dataService = DataService,
		enabled = activated,
		policy = EconomyBalance.createPolicy(),
		incomeOverrides = EconomyBalance.INCOME_PER_MINUTE,
		categoryMultipliers = EconomyBalance.CATEGORY_MULTIPLIERS,
		maxCityIncome = EconomyBalance.MAX_CITY_INCOME,
		requestSave = DataService.requestSave,
		onDiagnostic = TelemetryService.increment,
	})
	if activated then
		DataService.ProfileReleasing:Connect(function(player: Player)
			liveScheduler:stop(player)
		end)
	end
end

function IncomeScheduler:Start()
	if liveScheduler ~= nil then
		liveScheduler:start()
	end
end

function IncomeScheduler:OnPlayerAdded(player: Player)
	if liveScheduler ~= nil then
		liveScheduler:onPlayerAdded(player)
	end
end

function IncomeScheduler:OnPlayerRemoving(player: Player)
	if liveScheduler ~= nil then
		liveScheduler:stop(player)
	end
end

return IncomeScheduler
