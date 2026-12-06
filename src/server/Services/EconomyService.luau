--!strict
--[[
	EconomyService.luau — The ONLY writer of `wallet.cash` (Phase 3A, D1 approved).

	DESIGN INVARIANTS:
	1. Library inside the transaction, NOT a service beside it: exposes zero network
	   endpoints, never yields, and never touches DataService sessions directly.
	2. Every function takes a `draft` table owned by an active `DataService.mutate`
	   callback. If a check fails, the draft is left completely untouched and the
	   caller raises an error inside `mutate` to abort the whole commit.
	3. Refunds and purchase reversals never inflate `lifetimeCashEarned`; only
	   `creditEarned` (passive income / rewards) increments lifetime earnings.
	4. Ledger is a bounded FIFO ring (`ProfileSchema.MAX_LEDGER_ENTRIES = 100`); zero
	   value operations never append entries.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local EconomyRules = require(Shared.Economy.EconomyRules)
local ProfileSchema = require(Shared.Data.ProfileSchema)

local MAX_SAFE_INTEGER = EconomyRules.MAX_SAFE_CASH
local MAX_LEDGER_ENTRIES = ProfileSchema.MAX_LEDGER_ENTRIES
local MAX_REASON_LENGTH = 64

local EconomyService = {
	Name = "EconomyService",
}

local function isValidReason(reason: any): boolean
	return type(reason) == "string"
		and #reason >= 1
		and #reason <= MAX_REASON_LENGTH
		and string.find(reason, "[%c%z]") == nil
end

local function readWallet(draft: any): any?
	if type(draft) ~= "table" or type(draft.wallet) ~= "table" then
		return nil
	end
	local wallet = draft.wallet
	if
		not EconomyRules.isWholeAmount(wallet.cash)
		or not EconomyRules.isWholeAmount(wallet.lifetimeCashEarned)
		or type(wallet.ledger) ~= "table"
	then
		return nil
	end
	return wallet
end

local function appendLedger(wallet: any, amount: number, reason: string)
	table.insert(wallet.ledger, {
		amount = amount,
		reason = reason,
		timestamp = os.time(),
		balanceAfter = wallet.cash,
	})
	while #wallet.ledger > MAX_LEDGER_ENTRIES do
		table.remove(wallet.ledger, 1)
	end
end

local function resolveCap(maxCash: number?): number?
	local cap = if maxCash ~= nil then maxCash else MAX_SAFE_INTEGER
	if not EconomyRules.isWholeAmount(cap) or cap < 1 then
		return nil
	end
	return cap
end

function EconomyService.debit(
	draft: any,
	amount: any,
	reason: any,
	_maxCash: number?
): (boolean, string?)
	if not EconomyRules.isWholeAmount(amount) then
		return false, "invalid_amount"
	end
	if not isValidReason(reason) then
		return false, "invalid_reason"
	end
	local wallet = readWallet(draft)
	if wallet == nil then
		return false, "invalid_wallet_state"
	end
	local spend: number = amount
	if spend == 0 then
		return true, nil
	end
	if wallet.cash < spend then
		return false, "insufficient_funds"
	end
	wallet.cash -= spend
	appendLedger(wallet, -spend, reason :: string)
	return true, nil
end

local function creditInternal(
	draft: any,
	amount: any,
	reason: any,
	maxCash: number?,
	countAsEarned: boolean
): (boolean, string?)
	if not EconomyRules.isWholeAmount(amount) then
		return false, "invalid_amount"
	end
	if not isValidReason(reason) then
		return false, "invalid_reason"
	end
	local wallet = readWallet(draft)
	if wallet == nil then
		return false, "invalid_wallet_state"
	end
	local cap = resolveCap(maxCash)
	if cap == nil then
		return false, "invalid_limit"
	end
	local gain: number = amount
	if gain == 0 then
		return true, nil
	end
	-- Subtraction comparison cannot overflow IEEE-754 safe-integer precision.
	if wallet.cash > cap or gain > cap - wallet.cash then
		return false, "cash_limit_exceeded"
	end
	wallet.cash += gain
	if countAsEarned then
		if gain >= MAX_SAFE_INTEGER - wallet.lifetimeCashEarned then
			wallet.lifetimeCashEarned = MAX_SAFE_INTEGER
		else
			wallet.lifetimeCashEarned += gain
		end
	end
	appendLedger(wallet, gain, reason :: string)
	return true, nil
end

-- Credits non-earned cash (demolition refunds, undo of purchase). Does NOT touch
-- `lifetimeCashEarned` so refund loops cannot inflate progression/statistics.
function EconomyService.credit(
	draft: any,
	amount: any,
	reason: any,
	maxCash: number?
): (boolean, string?)
	return creditInternal(draft, amount, reason, maxCash, false)
end

-- Credits earned cash (passive income, milestone rewards) with saturating lifetime.
function EconomyService.creditEarned(
	draft: any,
	amount: any,
	reason: any,
	maxCash: number?
): (boolean, string?)
	return creditInternal(draft, amount, reason, maxCash, true)
end

--[[
	D2 Option A: applies a history operation's recorded `cashDelta` verbatim.
	Negative = debit (redo of purchase, undo of removal clawback).
	Positive = non-earned credit (undo of purchase, redo of removal).
	Never re-derives from catalog prices, so historical operations mirror exactly.
]]
function EconomyService.applyDelta(
	draft: any,
	cashDelta: number?,
	reason: string,
	maxCash: number?
): (boolean, string?)
	if cashDelta == nil or cashDelta == 0 then
		return true, nil
	end
	if not EconomyRules.isValidCashDelta(cashDelta) then
		return false, "invalid_cash_delta"
	end
	if cashDelta < 0 then
		return EconomyService.debit(draft, -cashDelta, reason, maxCash)
	end
	return EconomyService.credit(draft, cashDelta, reason, maxCash)
end

return table.freeze(EconomyService)
