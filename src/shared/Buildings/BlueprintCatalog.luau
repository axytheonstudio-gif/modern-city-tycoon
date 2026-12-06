--!strict
-- Definitions are data only. Model keys are reserved for original procedural assets;
-- an unset price is not a free price and must not be charged or treated as zero.
export type Blueprint = {
	id: string,
	name: string,
	description: string,
	category: string,
	modelKey: string,
	width: number,
	depth: number,
	height: number,
	rotatable: boolean,
	startsUnlocked: boolean,
	maxCount: number,
	cost: number?,
	incomePerMinute: number?,
	maxTier: number,
}

local Catalog = {}
-- Structural validator ceiling only; actual per-blueprint rates await owner approval.
Catalog.MAX_INCOME_PER_MINUTE = 1000000
local CATEGORIES: { [string]: boolean } = {
	Residential = true,
	Commercial = true,
	Industrial = true,
	Decorations = true,
}

local function whole(value: any, min: number, max: number): boolean
	return type(value) == "number"
		and value == value
		and value >= min
		and value <= max
		and value == math.floor(value)
end

local function identifier(value: any): boolean
	return type(value) == "string"
		and #value > 0
		and #value <= 64
		and string.match(value, "^[%w_%-]+$") ~= nil
end

function Catalog.validate(def: any): (boolean, string?)
	if type(def) ~= "table" or not identifier(def.id) or not identifier(def.modelKey) then
		return false, "invalid_identifier"
	end
	if
		type(def.name) ~= "string"
		or #def.name < 1
		or #def.name > 80
		or type(def.description) ~= "string"
		or #def.description < 1
		or #def.description > 240
		or type(def.category) ~= "string"
		or not CATEGORIES[def.category]
	then
		return false, "invalid_metadata"
	end
	if
		not whole(def.width, 1, 24)
		or not whole(def.depth, 1, 24)
		-- The ground surface is at y=0.6 and the plot vertical limit is y=120.
		or not whole(def.height, 1, 119)
		or not whole(def.maxCount, 1, 64)
		-- Keep tiers within ProfileSchema's existing 1..50 range.
		or not whole(def.maxTier, 1, 50)
	then
		return false, "invalid_dimensions_or_limits"
	end
	if type(def.rotatable) ~= "boolean" or type(def.startsUnlocked) ~= "boolean" then
		return false, "invalid_flags"
	end
	if def.cost ~= nil and not whole(def.cost, 0, 9007199254740991) then
		return false, "invalid_cost"
	end
	if
		def.incomePerMinute ~= nil
		and not whole(def.incomePerMinute, 0, Catalog.MAX_INCOME_PER_MINUTE)
	then
		return false, "invalid_income"
	end
	return true, nil
end

-- No prices or incomes are defined pending an approved economy design. Model keys
-- identify original procedural builders, not external asset IDs.
local definitions: { Blueprint } = {
	{
		id = "courtyard_home",
		name = "Courtyard Home",
		description = "A compact modern residence with a sheltered courtyard.",
		category = "Residential",
		modelKey = "courtyard_home",
		width = 5,
		depth = 4,
		height = 18,
		rotatable = true,
		startsUnlocked = true,
		maxCount = 64,
		maxTier = 1,
	},
	{
		id = "corner_studio",
		name = "Corner Studio",
		description = "A glazed street-facing commercial studio.",
		category = "Commercial",
		modelKey = "corner_studio",
		width = 4,
		depth = 3,
		height = 16,
		rotatable = true,
		startsUnlocked = true,
		maxCount = 64,
		maxTier = 1,
	},
	{
		id = "urban_workshop",
		name = "Urban Workshop",
		description = "A clean-lined light industrial workshop.",
		category = "Industrial",
		modelKey = "urban_workshop",
		width = 5,
		depth = 3,
		height = 20,
		rotatable = true,
		startsUnlocked = false,
		maxCount = 64,
		maxTier = 1,
	},
	{
		id = "planter",
		name = "City Planter",
		description = "A geometric planter for a city streetscape.",
		category = "Decorations",
		modelKey = "planter",
		width = 1,
		depth = 1,
		height = 4,
		rotatable = true,
		startsUnlocked = true,
		maxCount = 64,
		maxTier = 1,
	},
}

local byId: { [string]: Blueprint? } = {}
local seenIds: { [string]: boolean } = {}
for _, def in definitions do
	local valid, reason = Catalog.validate(def)
	assert(valid, "invalid blueprint " .. def.id .. ": " .. tostring(reason))
	assert(not seenIds[def.id], "duplicate blueprint id " .. def.id)
	seenIds[def.id] = true
	byId[def.id] = def
	table.freeze(def)
end

table.freeze(definitions)
table.freeze(byId)

function Catalog.get(id: string): Blueprint?
	return byId[id]
end

function Catalog.list(): { Blueprint }
	return table.clone(definitions)
end

function Catalog.isUnlocked(def: Blueprint, unlocked: { [string]: boolean }): boolean
	return def.startsUnlocked or unlocked[def.id] == true
end

return table.freeze(Catalog)
