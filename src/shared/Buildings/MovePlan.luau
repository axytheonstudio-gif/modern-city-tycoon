--!strict
-- Pure preflight for relocating an already-owned building. Validation only: no
-- profile, layout or world object is mutated. The caller must still re-run the
-- same checks inside the non-yielding profile mutation before committing.
local Catalog = require(script.Parent.BlueprintCatalog)
local PlacementPlan = require(script.Parent.PlacementPlan)

local MovePlan = {}
local MAX_SAFE_INTEGER = 9007199254740991

local function whole(value: any, min: number, max: number): boolean
	return type(value) == "number"
		and value == value
		and value >= min
		and value <= max
		and value == math.floor(value)
end

export type MoveTarget = {
	uid: number,
	x: number,
	z: number,
	r: number,
}

-- Returns the new record for `uid` at (x, z, r) with `id` and `tier` preserved.
-- The layout is rebuilt without the moving piece so a building can shift by one cell
-- or spin in place without colliding with its own footprint.
function MovePlan.plan(profile: any, uid: any, x: any, z: any, r: any): (any?, string?)
	if
		type(profile) ~= "table"
		or type(profile.cityLayout) ~= "table"
		or type(profile.progression) ~= "table"
		or type(profile.progression.unlockedBlueprints) ~= "table"
	then
		return nil, "invalid_profile"
	end
	if not whole(uid, 1, MAX_SAFE_INTEGER - 1) then
		return nil, "invalid_uid"
	end
	if not whole(x, 0, 23) or not whole(z, 0, 23) then
		return nil, "invalid_coordinates"
	end
	local city = profile.cityLayout
	if type(city.pieces) ~= "table" then
		return nil, "invalid_saved_layout"
	end
	local existing: any = nil
	local remaining = {}
	for _, piece in city.pieces do
		if type(piece) == "table" and piece.uid == uid then
			existing = piece
		else
			table.insert(remaining, piece)
		end
	end
	if existing == nil then
		return nil, "not_found"
	end
	local def = Catalog.get(existing.id)
	if def == nil or not Catalog.isUnlocked(def, profile.progression.unlockedBlueprints) then
		return nil, "locked"
	end
	if not whole(r, 0, 3) or (not def.rotatable and r ~= 0) then
		return nil, "invalid_rotation"
	end
	local layout, layoutErr = PlacementPlan.buildLayout(remaining)
	if layout == nil then
		return nil, layoutErr
	end
	local ok, why = layout:canPlace(existing.id, x, z, r)
	if not ok then
		return nil, why
	end
	return { uid = uid, id = existing.id, x = x, z = z, r = r, tier = existing.tier }, nil
end

-- Locates a piece in a raw saved list without trusting client-supplied metadata.
function MovePlan.find(pieces: any, uid: any): any?
	if type(pieces) ~= "table" or type(uid) ~= "number" then
		return nil
	end
	for _, piece in pieces do
		if type(piece) == "table" and piece.uid == uid then
			return piece
		end
	end
	return nil
end

return table.freeze(MovePlan)
