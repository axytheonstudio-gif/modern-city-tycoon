--!nonstrict
return function(dm, describe, expect)
	local shared = dm.ReplicatedStorage.Shared
	local catalog = dm.requireModule(shared.Buildings.BlueprintCatalog)
	local movePlan = dm.requireModule(shared.Buildings.MovePlan)
	local placement = dm.requireModule(shared.Buildings.PlacementPlan)
	local layoutModule = dm.requireModule(shared.Vendor.Paddock.Layout)

	local function profile(pieces, nextUid)
		return {
			cityLayout = { nextUid = nextUid or (#pieces + 1), pieces = pieces },
			progression = { unlockedBlueprints = {} },
		}
	end

	describe("Phase 2.1 building relocation planning", function(it)
		it("relocates an owned record while preserving uid, id and tier", function()
			local saved = {
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
				{ uid = 2, id = "corner_studio", x = 8, z = 8, r = 0, tier = 1 },
			}
			local record, err = movePlan.plan(profile(saved, 3), 1, 5, 5, 2)
			expect.truthy(record ~= nil, "expected a move record, got " .. tostring(err))
			expect.equal(record.uid, 1)
			expect.equal(record.id, "planter")
			expect.equal(record.tier, 1)
			expect.equal(record.x, 5)
			expect.equal(record.z, 5)
			expect.equal(record.r, 2)
		end)

		it("permits a one-cell shift and an in-place rotation of the same building", function()
			local saved = { { uid = 1, id = "courtyard_home", x = 4, z = 4, r = 0, tier = 1 } }
			-- Rotating 5x4 to 4x5 at the same corner would overlap itself unless the
			-- moving piece is excluded from occupancy.
			local rotated = movePlan.plan(profile(saved, 2), 1, 4, 4, 1)
			expect.truthy(rotated ~= nil)
			expect.equal(rotated.r, 1)
			local shifted = movePlan.plan(profile(saved, 2), 1, 5, 4, 0)
			expect.truthy(shifted ~= nil)
		end)

		it("rejects overlaps with other buildings, bounds, unknown ids and bad input", function()
			local saved = {
				{ uid = 1, id = "courtyard_home", x = 0, z = 0, r = 0, tier = 1 },
				{ uid = 2, id = "courtyard_home", x = 8, z = 0, r = 0, tier = 1 },
			}
			local _, overlap = movePlan.plan(profile(saved, 3), 1, 6, 0, 0)
			expect.equal(overlap, "overlap")
			local _, bounds = movePlan.plan(profile(saved, 3), 1, 22, 22, 0)
			expect.equal(bounds, "out_of_bounds")
			local _, missing = movePlan.plan(profile(saved, 3), 99, 0, 0, 0)
			expect.equal(missing, "not_found")
			local _, badUid = movePlan.plan(profile(saved, 3), 1.5, 0, 0, 0)
			expect.equal(badUid, "invalid_uid")
			local _, badCell = movePlan.plan(profile(saved, 3), 1, -1, 0, 0)
			expect.equal(badCell, "invalid_coordinates")
			local _, badRotation = movePlan.plan(profile(saved, 3), 1, 0, 0, 4)
			expect.equal(badRotation, "invalid_rotation")
			local _, noProfile = movePlan.plan(nil, 1, 0, 0, 0)
			expect.equal(noProfile, "invalid_profile")
		end)

		it("refuses a move for a blueprint that is not unlocked", function()
			local saved = { { uid = 1, id = "urban_workshop", x = 0, z = 0, r = 0, tier = 1 } }
			local _, err = movePlan.plan(profile(saved, 2), 1, 4, 4, 0)
			expect.equal(err, "locked")
			local unlocked = profile(saved, 2)
			unlocked.progression.unlockedBlueprints.urban_workshop = true
			local record = movePlan.plan(unlocked, 1, 4, 4, 0)
			expect.truthy(record ~= nil)
		end)

		it("never mutates the caller's saved pieces", function()
			local saved = { { uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 } }
			local before = saved[1].x
			movePlan.plan(profile(saved, 2), 1, 9, 9, 0)
			expect.equal(saved[1].x, before)
			expect.equal(saved[1].z, 0)
		end)

		it("agrees with the Paddock layout move primitive", function()
			local defs = {}
			for _, def in catalog.list() do
				defs[def.id] = { w = def.width, d = def.depth, maxCount = def.maxCount }
			end
			local layout = layoutModule.new(24, 24, defs)
			layout:placeWithUid(1, "courtyard_home", 0, 0, 0)
			layout:placeWithUid(2, "courtyard_home", 8, 0, 0)
			local moved = layout:move(1, 8, 0, 1)
			expect.falsy(moved, "move over another building must fail")
			expect.equal(layout:get(1).x, 0)
			expect.truthy(layout:move(1, 0, 0, 1))
			expect.equal(layout:get(1).r, 1)
			local _, planErr = movePlan.plan(
				profile({
					{ uid = 1, id = "courtyard_home", x = 0, z = 0, r = 0, tier = 1 },
					{ uid = 2, id = "courtyard_home", x = 8, z = 0, r = 0, tier = 1 },
				}, 3),
				1,
				8,
				0,
				1
			)
			expect.equal(planErr, "overlap")
		end)

		it("still validates a fully populated plot through PlacementPlan", function()
			local pieces = {}
			for index = 0, 63 do
				local x = (index % 8) * 3
				local z = math.floor(index / 8) * 3
				pieces[index + 1] =
					{ uid = index + 1, id = "planter", x = x, z = z, r = 0, tier = 1 }
			end
			local layout = placement.buildLayout(pieces)
			expect.truthy(layout ~= nil)
			local record = movePlan.plan(profile(pieces, 65), 1, 23, 23, 0)
			expect.truthy(record ~= nil)
		end)
	end)
end
