--!strict
-- Pure view-model for the Building Information Panel.
--
-- Everything the panel renders is derived here from server-sent records and the
-- static catalogue, so the UI layer stays a dumb renderer and the same values can be
-- asserted headlessly. No client-side gameplay authority lives in this module.
local Catalog = require(script.Parent.BlueprintCatalog)
local Grid = require(script.Parent.Parent.Vendor.Paddock.Grid)

local BuildingInfo = {}

export type Info = {
	uid: number,
	id: string,
	name: string,
	category: string,
	description: string,
	-- Footprint after the record's rotation is applied.
	width: number,
	depth: number,
	height: number,
	rotated: boolean,
	rotation: number,
	rotationLabel: string,
	cellX: number,
	cellZ: number,
	positionLabel: string,
	tier: number,
	tierLabel: string,
	unlocked: boolean,
	costLabel: string,
}

local ROTATION_LABELS = { "0°", "90°", "180°", "270°" }

local function isWhole(value: any, min: number, max: number): boolean
	return type(value) == "number"
		and value == value
		and value >= min
		and value <= max
		and value == math.floor(value)
end

-- Returns nil for anything that is not a well-formed saved record plus a catalogue
-- entry. A malformed record must never be rendered as a real building.
function BuildingInfo.describe(record: any, economy: any?): Info?
	if type(record) ~= "table" then
		return nil
	end
	if
		not isWhole(record.uid, 1, 9007199254740990)
		or type(record.id) ~= "string"
		or not isWhole(record.x, 0, 23)
		or not isWhole(record.z, 0, 23)
		or not isWhole(record.r, 0, 3)
		or not isWhole(record.tier, 1, 50)
	then
		return nil
	end
	local def = Catalog.get(record.id)
	if def == nil or record.tier > def.maxTier then
		return nil
	end
	local width, depth = Grid.footprint(def.width, def.depth, record.r)
	local rotation = if def.rotatable then record.r else 0
	local costLabel = if def.cost == nil then "No price configured" else "Unavailable"
	if type(economy) == "table" and economy.enabled == true then
		local price = if type(economy.prices) == "table" then economy.prices[def.id] else nil
		local income = if type(economy.incomes) == "table" then economy.incomes[def.id] else nil
		if type(price) == "number" then
			costLabel = string.format(
				"$%d · +$%d/min",
				price,
				if type(income) == "number" then income else 0
			)
		end
	end
	return {
		uid = record.uid,
		id = def.id,
		name = def.name,
		category = def.category,
		description = def.description,
		width = width,
		depth = depth,
		height = def.height,
		rotated = record.r ~= 0,
		rotation = rotation,
		rotationLabel = ROTATION_LABELS[rotation + 1] or "0°",
		cellX = record.x,
		cellZ = record.z,
		positionLabel = string.format("Cell %d, %d", record.x, record.z),
		tier = record.tier,
		tierLabel = string.format("Tier %d", record.tier),
		unlocked = true,
		costLabel = costLabel,
	}
end

-- Convenience wrapper used by the client to look a piece up in a saved list.
function BuildingInfo.find(pieces: any, uid: any, economy: any?): Info?
	if type(pieces) ~= "table" or type(uid) ~= "number" then
		return nil
	end
	for _, piece in pieces do
		if type(piece) == "table" and piece.uid == uid then
			return BuildingInfo.describe(piece, economy)
		end
	end
	return nil
end

-- Stable list ordering for the "My City" tab: by uid so the list never reshuffles.
function BuildingInfo.list(pieces: any, economy: any?): { Info }
	local result: { Info } = {}
	if type(pieces) ~= "table" then
		return result
	end
	local source = table.clone(pieces)
	table.sort(source, function(a, b)
		local au = if type(a) == "table" and type(a.uid) == "number" then a.uid else 0
		local bu = if type(b) == "table" and type(b.uid) == "number" then b.uid else 0
		return au < bu
	end)
	for _, piece in source do
		local info = BuildingInfo.describe(piece, economy)
		if info ~= nil then
			table.insert(result, info)
		end
	end
	return result
end

return table.freeze(BuildingInfo)
