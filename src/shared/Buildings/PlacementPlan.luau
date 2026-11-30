--!strict
-- Pure preflight/transaction planning, not an authorization boundary. A server caller
-- must check plot ownership, throttle requests, and commit through DataService. No
-- objects or profiles are mutated by this module.
local Catalog = require(script.Parent.BlueprintCatalog)
local Layout = require(script.Parent.Parent.Vendor.Paddock.Layout)

local PlacementPlan = {}
PlacementPlan.MAX_BUILDINGS = 64
local MAX_SAFE_INTEGER = 9007199254740991

local function whole(value: any, min: number, max: number): boolean
	return type(value) == "number"
		and value == value
		and value >= min
		and value <= max
		and value == math.floor(value)
end

-- Rebuild an isolated plot-local occupancy map. Reject unrecognized or overlapping
-- saved records rather than dropping them or overwriting existing city data.
function PlacementPlan.buildLayout(pieces: { any }): (any?, string?)
	local defs = {}
	for _, def in Catalog.list() do
		defs[def.id] = { w = def.width, d = def.depth, maxCount = def.maxCount }
	end
	local layout = Layout.new(24, 24, defs)
	if type(pieces) ~= "table" or #pieces > PlacementPlan.MAX_BUILDINGS then
		return nil, "invalid_saved_layout"
	end
	local count = 0
	for index, piece in pieces do
		count += 1
		if
			not whole(index, 1, #pieces)
			or type(piece) ~= "table"
			or not whole(piece.uid, 1, MAX_SAFE_INTEGER - 1)
			or type(piece.id) ~= "string"
			or not whole(piece.x, 0, 23)
			or not whole(piece.z, 0, 23)
			or not whole(piece.r, 0, 3)
			or not whole(piece.tier, 1, 100)
		then
			return nil, "invalid_saved_layout"
		end
		local def = Catalog.get(piece.id)
		if def == nil or piece.tier > def.maxTier or (not def.rotatable and piece.r ~= 0) then
			return nil, "invalid_saved_layout"
		end
		local placed = layout:placeWithUid(piece.uid, piece.id, piece.x, piece.z, piece.r)
		if placed == nil then
			return nil, "invalid_saved_layout"
		end
	end
	if count ~= #pieces then
		return nil, "invalid_saved_layout"
	end
	return layout, nil
end

-- Result is a new record, never a client-provided ID. Caller must revalidate and
-- allocate within the same non-yielding profile mutation before committing it.
function PlacementPlan.plan(profile: any, id: any, x: any, z: any, r: any): (any?, string?)
	if
		type(profile) ~= "table"
		or type(profile.cityLayout) ~= "table"
		or type(profile.progression) ~= "table"
		or type(profile.progression.unlockedBlueprints) ~= "table"
	then
		return nil, "invalid_profile"
	end
	if type(id) ~= "string" then
		return nil, "unknown_blueprint"
	end
	local def = Catalog.get(id)
	if def == nil then
		return nil, "unknown_blueprint"
	end
	if not Catalog.isUnlocked(def, profile.progression.unlockedBlueprints) then
		return nil, "locked"
	end
	if not whole(x, 0, 23) or not whole(z, 0, 23) then
		return nil, "invalid_coordinates"
	end
	if not whole(r, 0, 3) or (not def.rotatable and r ~= 0) then
		return nil, "invalid_rotation"
	end
	local city = profile.cityLayout
	if not whole(city.nextUid, 1, MAX_SAFE_INTEGER - 1) then
		return nil, "invalid_saved_layout"
	end
	local layout, err = PlacementPlan.buildLayout(city.pieces)
	if layout == nil then
		return nil, err
	end
	if #city.pieces >= PlacementPlan.MAX_BUILDINGS then
		return nil, "building_limit"
	end
	for _, piece in city.pieces do
		if piece.uid >= city.nextUid then
			return nil, "invalid_saved_layout"
		end
	end
	local ok, why = layout:canPlace(id, x, z, r)
	if not ok then
		return nil, why
	end
	return { uid = city.nextUid, id = id, x = x, z = z, r = r, tier = 1 }, nil
end

return table.freeze(PlacementPlan)
