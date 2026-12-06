--!strict
--[[
	ProfileSchema.luau — Versioned, JSON-safe player data schema & runtime validator.

	AUTHORITY & PERSISTENCE RULES:
	1. Currency (`wallet`), building ownership/layout (`cityLayout`), progression
	   (`progression`), vehicle ownership (`garage`), and plot preferences
	   (`plotPreferences`) are 100% server-authoritative.
	2. All values must be pure JSON-serializable Luau primitives/tables (no Instances,
	   no Vector3/CFrame/Color3 userdata, no mixed numeric+string tables, no NaN/Inf).
	3. `createDefault()` always returns a deep copy via TableUtil.Copy(..., true) so
	   nested tables are never shared by reference across player sessions.
]]

local Packages = script.Parent.Parent.Parent.Packages
local PlotTypes = require(script.Parent.Parent.Plots.PlotTypes)
local TableUtil = require(Packages.TableUtil)
local Validators = require(script.Parent.Parent.Net.Validators)
local t = Validators.t

export type PlacedBuildingRecord = {
	uid: number,
	id: string,
	x: number,
	z: number,
	r: number,
	tier: number,
}

export type OwnedVehicleRecord = {
	vehicleId: string,
	acquiredAt: number,
	cosmeticWrapId: string?,
}

export type WalletLedgerEntry = {
	amount: number,
	reason: string,
	timestamp: number,
	balanceAfter: number,
}

export type WalletData = {
	cash: number,
	lifetimeCashEarned: number,
	ledger: { WalletLedgerEntry },
}

export type EconomyData = {
	fractionalCarry: number,
	xpDollarCarry: number,
}

export type ProgressionData = {
	level: number,
	xp: number,
	xpTotal: number,
	unlockedBlueprints: { [string]: boolean },
	completedMilestones: { [string]: number },
}

export type CityLayoutData = {
	nextUid: number,
	pieces: { PlacedBuildingRecord },
}

export type GarageData = {
	ownedVehicles: { [string]: OwnedVehicleRecord },
}

export type PlotPreferencesData = {
	defaultAccessMode: PlotTypes.PlotAccessMode,
	preferredPlotIndex: number, -- 0 = any available plot, 1..8 = preferred plot slot
}

export type PlayerSettingsData = {
	musicMuted: boolean,
	sfxMuted: boolean,
	reducedMotion: boolean,
	mobileSteeringMode: "Tap" | "Tilt",
}

export type PlayerProfileData = {
	schemaVersion: number,
	wallet: WalletData,
	economy: EconomyData,
	progression: ProgressionData,
	cityLayout: CityLayoutData,
	garage: GarageData,
	plotPreferences: PlotPreferencesData,
	settings: PlayerSettingsData,
	processedReceipts: { string },
}

export type ClientProfileSnapshot = {
	schemaVersion: number,
	wallet: WalletData,
	progression: ProgressionData,
	cityLayout: CityLayoutData,
	garage: GarageData,
	plotPreferences: PlotPreferencesData,
	settings: PlayerSettingsData,
}

-- Version stays 2 while additive Phase 3A fields are reconciled automatically on
-- load (Proposal C2). Bumping to 3 during a rolling deploy would make older live
-- servers reject newer profiles via `future_schema_version` while economy is off.
local CURRENT_SCHEMA_VERSION = 2
local MAX_PROCESSED_RECEIPTS = 200
local MAX_LEDGER_ENTRIES = 100

local DEFAULT_TEMPLATE: PlayerProfileData = {
	schemaVersion = CURRENT_SCHEMA_VERSION,
	wallet = {
		cash = 0,
		lifetimeCashEarned = 0,
		ledger = {},
	},
	economy = {
		fractionalCarry = 0,
		xpDollarCarry = 0,
	},
	progression = {
		level = 1,
		xp = 0,
		xpTotal = 0,
		unlockedBlueprints = {},
		completedMilestones = {},
	},
	cityLayout = {
		nextUid = 1,
		pieces = {},
	},
	garage = {
		ownedVehicles = {},
	},
	plotPreferences = {
		defaultAccessMode = "PUBLIC",
		preferredPlotIndex = 0,
	},
	settings = {
		musicMuted = false,
		sfxMuted = false,
		reducedMotion = false,
		mobileSteeringMode = "Tap",
	},
	processedReceipts = {},
}

local nonNegativeSafeInt = Validators.safeInteger(0, nil)
local positiveSafeInt = Validators.safeInteger(1, nil)
local plotIndexValidator = Validators.safeInteger(0, PlotTypes.MAX_PLOTS)
local accessModeValidator = Validators.plotAccessMode()
local cellValidator = Validators.cellCoord(1000)
local quarterTurnValidator = Validators.quarterTurn()
local idValidator = Validators.identifier(64)
local ledgerReasonValidator = Validators.boundedString(1, 64)
local signedSafeInt = Validators.safeInteger(nil, nil)
local fractionalCarryValidator = Validators.safeInteger(0, 11)
local xpDollarCarryValidator = Validators.safeInteger(0, 9)

local function isContiguousArray(tbl: { [any]: any }): boolean
	local count = 0
	for key in tbl do
		if type(key) ~= "number" or key ~= math.floor(key) or key < 1 then
			return false
		end
		count += 1
	end
	for index = 1, count do
		if tbl[index] == nil then
			return false
		end
	end
	return true
end

local function validatePlacedPiece(value: any): (boolean, string?)
	if not t.table(value) then
		return false, "piece must be a table"
	end
	if not positiveSafeInt(value.uid) then
		return false, "piece.uid invalid"
	end
	if not idValidator(value.id) then
		return false, "piece.id invalid"
	end
	if not cellValidator(value.x) or not cellValidator(value.z) then
		return false, "piece coordinates invalid"
	end
	if not quarterTurnValidator(value.r) then
		return false, "piece.r must be 0..3"
	end
	if not Validators.safeInteger(1, 50)(value.tier) then
		return false, "piece.tier invalid"
	end
	return true, nil
end

local function validateOwnedVehicle(keyId: string, value: any): (boolean, string?)
	if not idValidator(keyId) then
		return false, "vehicle key invalid"
	end
	if not t.table(value) then
		return false, "vehicle record must be a table"
	end
	if value.vehicleId ~= keyId then
		return false, "vehicleId mismatch with dictionary key"
	end
	if not nonNegativeSafeInt(value.acquiredAt) then
		return false, "vehicle.acquiredAt invalid"
	end
	if value.cosmeticWrapId ~= nil and not idValidator(value.cosmeticWrapId) then
		return false, "vehicle.cosmeticWrapId invalid"
	end
	return true, nil
end

local ProfileSchema = {}

ProfileSchema.CURRENT_SCHEMA_VERSION = CURRENT_SCHEMA_VERSION
ProfileSchema.MAX_PROCESSED_RECEIPTS = MAX_PROCESSED_RECEIPTS
ProfileSchema.MAX_LEDGER_ENTRIES = MAX_LEDGER_ENTRIES
ProfileSchema.MAX_FRACTIONAL_CARRY = 11
ProfileSchema.MAX_XP_DOLLAR_CARRY = 9

function ProfileSchema.createDefault(): PlayerProfileData
	return TableUtil.Copy(DEFAULT_TEMPLATE, true)
end

local function deepReconcileTable(target: { [any]: any }, template: { [any]: any })
	for key, defaultVal in template do
		local existing = target[key]
		if existing == nil then
			if type(defaultVal) == "table" then
				target[key] = TableUtil.Copy(defaultVal, true)
			else
				target[key] = defaultVal
			end
		elseif type(existing) == "table" and type(defaultVal) == "table" then
			if next(defaultVal) ~= nil then
				deepReconcileTable(existing, defaultVal)
			end
		end
	end
end

function ProfileSchema.reconcile(candidate: { [string]: any }): PlayerProfileData
	local cloned = TableUtil.Copy(candidate, true)
	deepReconcileTable(cloned, DEFAULT_TEMPLATE :: any)
	-- Phase 3B tightened `economy.fractionalCarry` (0..11) and added `xpDollarCarry`
	-- (0..9) without a schema-version bump. Legacy v2 records persisted under looser
	-- rules are self-healed on reconcile so stricter validation never wipes a profile.
	local economy = cloned.economy
	if type(economy) == "table" then
		if not fractionalCarryValidator(economy.fractionalCarry) then
			if signedSafeInt(economy.fractionalCarry) then
				economy.fractionalCarry = economy.fractionalCarry % 12
			else
				economy.fractionalCarry = 0
			end
		end
		if not xpDollarCarryValidator(economy.xpDollarCarry) then
			if signedSafeInt(economy.xpDollarCarry) then
				economy.xpDollarCarry = economy.xpDollarCarry % 10
			else
				economy.xpDollarCarry = 0
			end
		end
	end
	return (cloned :: any) :: PlayerProfileData
end

local function validateWallet(wallet: any): (boolean, string?)
	if not t.table(wallet) then
		return false, "missing wallet table"
	end
	if not nonNegativeSafeInt(wallet.cash) then
		return false, "wallet.cash must be a non-negative integer"
	end
	if not nonNegativeSafeInt(wallet.lifetimeCashEarned) then
		return false, "wallet.lifetimeCashEarned must be a non-negative integer"
	end
	local ledger = wallet.ledger
	if not t.table(ledger) or not isContiguousArray(ledger) then
		return false, "wallet.ledger must be a contiguous array"
	end
	if #ledger > MAX_LEDGER_ENTRIES then
		return false, "wallet.ledger exceeds cap"
	end
	for _, entry in ledger do
		if not t.table(entry) then
			return false, "ledger entry must be a table"
		end
		if not signedSafeInt(entry.amount) or entry.amount == 0 then
			return false, "ledger amount must be a non-zero safe integer"
		end
		if not ledgerReasonValidator(entry.reason) then
			return false, "ledger reason invalid"
		end
		if not nonNegativeSafeInt(entry.timestamp) then
			return false, "ledger timestamp invalid"
		end
		if not nonNegativeSafeInt(entry.balanceAfter) then
			return false, "ledger balanceAfter invalid"
		end
	end
	return true, nil
end

local function validateProgressionScalars(prog: any): (boolean, string?)
	if not t.table(prog) then
		return false, "missing progression table"
	end
	if not positiveSafeInt(prog.level) then
		return false, "progression.level must be >= 1"
	end
	if not nonNegativeSafeInt(prog.xp) then
		return false, "progression.xp must be >= 0"
	end
	if not nonNegativeSafeInt(prog.xpTotal) then
		return false, "progression.xpTotal must be >= 0"
	end
	return true, nil
end

function ProfileSchema.validate(candidate: any): (boolean, string?)
	if not t.table(candidate) then
		return false, "profile root must be a table"
	end

	local okVer = Validators.safeInteger(1, CURRENT_SCHEMA_VERSION)(candidate.schemaVersion)
	if not okVer then
		return false, "invalid schemaVersion"
	end

	-- Wallet (includes bounded Phase 3A ledger)
	local walletOk, walletErr = validateWallet(candidate.wallet)
	if not walletOk then
		return false, walletErr
	end

	-- Economy (server-only accrual state; Q3: twelfths 0..11 + earned-$ carry 0..9)
	local economy = candidate.economy
	if not t.table(economy) then
		return false, "missing economy table"
	end
	if not fractionalCarryValidator(economy.fractionalCarry) then
		return false, "economy.fractionalCarry must be an integer in 0..11"
	end
	if not xpDollarCarryValidator(economy.xpDollarCarry) then
		return false, "economy.xpDollarCarry must be an integer in 0..9"
	end

	-- Progression
	local prog = candidate.progression
	local progOk, progErr = validateProgressionScalars(prog)
	if not progOk then
		return false, progErr
	end
	if not t.table(prog.unlockedBlueprints) then
		return false, "progression.unlockedBlueprints must be a table"
	end
	for bpId, unlocked in prog.unlockedBlueprints do
		if not idValidator(bpId) or type(unlocked) ~= "boolean" then
			return false, "invalid unlockedBlueprints entry"
		end
	end
	if not t.table(prog.completedMilestones) then
		return false, "progression.completedMilestones must be a table"
	end
	for msId, timestamp in prog.completedMilestones do
		if not idValidator(msId) or not nonNegativeSafeInt(timestamp) then
			return false, "invalid completedMilestones entry"
		end
	end

	-- CityLayout
	local layout = candidate.cityLayout
	if not t.table(layout) then
		return false, "missing cityLayout table"
	end
	if not positiveSafeInt(layout.nextUid) then
		return false, "cityLayout.nextUid must be >= 1"
	end
	if not t.table(layout.pieces) or not isContiguousArray(layout.pieces) then
		return false, "cityLayout.pieces must be a contiguous array"
	end
	local seenUids: { [number]: boolean } = {}
	for _, piece in layout.pieces do
		local okPiece, pieceErr = validatePlacedPiece(piece)
		if not okPiece then
			return false, pieceErr
		end
		if seenUids[piece.uid] then
			return false, "duplicate piece uid in cityLayout"
		end
		if piece.uid >= layout.nextUid then
			return false, "cityLayout.nextUid must exceed every placed piece uid"
		end
		seenUids[piece.uid] = true
	end

	-- Garage
	local garage = candidate.garage
	if not t.table(garage) or not t.table(garage.ownedVehicles) then
		return false, "missing garage.ownedVehicles table"
	end
	for vehKey, vehRecord in garage.ownedVehicles do
		if type(vehKey) ~= "string" then
			return false, "garage.ownedVehicles key must be string"
		end
		local okVeh, vehErr = validateOwnedVehicle(vehKey, vehRecord)
		if not okVeh then
			return false, vehErr
		end
	end

	-- PlotPreferences (Phase 1+)
	local plotPrefs = candidate.plotPreferences
	if not t.table(plotPrefs) then
		return false, "missing plotPreferences table"
	end
	if not accessModeValidator(plotPrefs.defaultAccessMode) then
		return false, "plotPreferences.defaultAccessMode invalid"
	end
	if not plotIndexValidator(plotPrefs.preferredPlotIndex) then
		return false, "plotPreferences.preferredPlotIndex must be 0..8"
	end

	-- Settings
	local settings = candidate.settings
	if not t.table(settings) then
		return false, "missing settings table"
	end
	if
		type(settings.musicMuted) ~= "boolean"
		or type(settings.sfxMuted) ~= "boolean"
		or type(settings.reducedMotion) ~= "boolean"
	then
		return false, "settings boolean flags invalid"
	end
	if settings.mobileSteeringMode ~= "Tap" and settings.mobileSteeringMode ~= "Tilt" then
		return false, "settings.mobileSteeringMode must be 'Tap' or 'Tilt'"
	end

	-- ProcessedReceipts
	local receipts = candidate.processedReceipts
	if not t.table(receipts) or not isContiguousArray(receipts) then
		return false, "processedReceipts must be a contiguous array"
	end
	if #receipts > MAX_PROCESSED_RECEIPTS then
		return false, "processedReceipts exceeds cap"
	end
	local receiptStringCheck = Validators.boundedString(1, 128)
	for _, receiptId in receipts do
		if not receiptStringCheck(receiptId) then
			return false, "invalid receiptId entry"
		end
	end

	return true, nil
end

--[[
	Validates the wire-facing ClientProfileSnapshot (which intentionally omits
	server-only `processedReceipts`). Used by the client cache before trusting any
	replicated payload; returns a boolean only so malformed data never throws.
]]
function ProfileSchema.validateClientSnapshot(candidate: any): boolean
	if not t.table(candidate) then
		return false
	end
	if not Validators.safeInteger(1, CURRENT_SCHEMA_VERSION)(candidate.schemaVersion) then
		return false
	end
	local walletOk = validateWallet(candidate.wallet)
	if not walletOk then
		return false
	end
	local prog = candidate.progression
	local progOk = validateProgressionScalars(prog)
	if not progOk then
		return false
	end
	if not t.table(prog.unlockedBlueprints) or not t.table(prog.completedMilestones) then
		return false
	end
	for bpId, unlocked in prog.unlockedBlueprints do
		if not idValidator(bpId) or type(unlocked) ~= "boolean" then
			return false
		end
	end
	for msId, timestamp in prog.completedMilestones do
		if not idValidator(msId) or not nonNegativeSafeInt(timestamp) then
			return false
		end
	end
	local layout = candidate.cityLayout
	if
		not t.table(layout)
		or not positiveSafeInt(layout.nextUid)
		or not t.table(layout.pieces)
		or not isContiguousArray(layout.pieces)
	then
		return false
	end
	local seenUids: { [number]: boolean } = {}
	for _, piece in layout.pieces do
		local okPiece = validatePlacedPiece(piece)
		if not okPiece or seenUids[piece.uid] or piece.uid >= layout.nextUid then
			return false
		end
		seenUids[piece.uid] = true
	end
	local garage = candidate.garage
	if not t.table(garage) or not t.table(garage.ownedVehicles) then
		return false
	end
	for vehKey, vehRecord in garage.ownedVehicles do
		if type(vehKey) ~= "string" then
			return false
		end
		local okVeh = validateOwnedVehicle(vehKey, vehRecord)
		if not okVeh then
			return false
		end
	end
	local prefs = candidate.plotPreferences
	if
		not t.table(prefs)
		or not accessModeValidator(prefs.defaultAccessMode)
		or not plotIndexValidator(prefs.preferredPlotIndex)
	then
		return false
	end
	local settings = candidate.settings
	if
		not t.table(settings)
		or type(settings.musicMuted) ~= "boolean"
		or type(settings.sfxMuted) ~= "boolean"
		or type(settings.reducedMotion) ~= "boolean"
		or (settings.mobileSteeringMode ~= "Tap" and settings.mobileSteeringMode ~= "Tilt")
	then
		return false
	end
	return true
end

function ProfileSchema.toClientSnapshot(data: PlayerProfileData): ClientProfileSnapshot
	return {
		schemaVersion = data.schemaVersion,
		wallet = TableUtil.Copy(data.wallet, true),
		progression = TableUtil.Copy(data.progression, true),
		cityLayout = TableUtil.Copy(data.cityLayout, true),
		garage = TableUtil.Copy(data.garage, true),
		plotPreferences = TableUtil.Copy(data.plotPreferences, true),
		settings = TableUtil.Copy(data.settings, true),
	}
end

return table.freeze(ProfileSchema)
