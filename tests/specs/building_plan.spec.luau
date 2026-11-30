--!nonstrict
return function(dm, describe, expect)
	local shared = dm.ReplicatedStorage.Shared
	local catalog = dm.requireModule(shared.Buildings.BlueprintCatalog)
	local plan = dm.requireModule(shared.Buildings.PlacementPlan)
	local grid = dm.requireModule(shared.Vendor.Paddock.Grid)
	local world = dm.requireModule(shared.World.CityWorldConfig)

	local function profile()
		return {
			cityLayout = { nextUid = 1, pieces = {} },
			progression = { unlockedBlueprints = {} },
		}
	end

	describe("Phase 2 blueprint and placement planning foundation", function(it)
		it("validates catalogue definitions and rejects invalid configuration", function()
			expect.equal(#catalog.list(), 4)
			expect.equal(catalog.get("forged"), nil)
			for _, def in catalog.list() do
				expect.truthy(catalog.validate(def))
				expect.equal(def.cost, nil)
			end
			local bad = table.clone(catalog.get("courtyard_home"))
			bad.width = 0
			expect.falsy(catalog.validate(bad))
			bad.width = 2.5
			expect.falsy(catalog.validate(bad))
			bad.width = 5
			bad.cost = math.huge
			expect.falsy(catalog.validate(bad))
			bad.cost = -1
			expect.falsy(catalog.validate(bad))
			bad.cost = nil
			bad.height = 120
			expect.falsy(catalog.validate(bad))
			bad.height = 18
			bad.maxTier = 51
			expect.falsy(catalog.validate(bad))
		end)

		it("snaps consistently on every plot and rotates all four orientations", function()
			for _, plot in world.PLOTS do
				expect.equal(plot.sizeX / plot.gridCellSize, 24)
				local x, z = grid.cellAt(
					plot.bounds.minX + 8 - plot.bounds.minX,
					plot.bounds.minZ + 12 - plot.bounds.minZ,
					plot.gridCellSize
				)
				expect.equal(x, 2)
				expect.equal(z, 3)
			end
			for r = 0, 3 do
				local width, depth = grid.footprint(5, 4, r)
				expect.equal(width, if r % 2 == 0 then 5 else 4)
				expect.equal(depth, if r % 2 == 0 then 4 else 5)
				local record = plan.plan(profile(), "courtyard_home", 24 - width, 24 - depth, r)
				expect.truthy(record ~= nil)
				local _, err = plan.plan(profile(), "courtyard_home", 25 - width, 24 - depth, r)
				expect.equal(err, "out_of_bounds")
			end
		end)

		it("rejects locked, forged, malformed and nonfinite requests", function()
			local p = profile()
			local _, err = plan.plan(p, "urban_workshop", 0, 0, 0)
			expect.equal(err, "locked")
			p.progression.unlockedBlueprints.urban_workshop = true
			expect.truthy(plan.plan(p, "urban_workshop", 0, 0, 0) ~= nil)
			_, err = plan.plan(p, "forged", 0, 0, 0)
			expect.equal(err, "unknown_blueprint")
			for _, bad in { -1, 0.5, math.huge, 0 / 0, "1" } do
				_, err = plan.plan(p, "planter", bad, 0, 0)
				expect.equal(err, "invalid_coordinates")
			end
			for _, bad in { -1, 4, 1.5, math.huge, "1" } do
				_, err = plan.plan(p, "planter", 0, 0, bad)
				expect.equal(err, "invalid_rotation")
			end
		end)

		it(
			"accepts adjacent boundaries, rejects overlap, and does not mutate either profile",
			function()
				local a, b = profile(), profile()
				local record = plan.plan(a, "courtyard_home", 0, 0, 0)
				expect.equal(record.uid, 1)
				expect.equal(#a.cityLayout.pieces, 0)
				table.insert(a.cityLayout.pieces, record)
				a.cityLayout.nextUid = 2
				local _, err = plan.plan(a, "planter", 4, 3, 0)
				expect.equal(err, "overlap")
				local adjacent = plan.plan(a, "planter", 5, 3, 0)
				expect.equal(adjacent.uid, 2)
				expect.truthy(plan.plan(b, "planter", 4, 3, 0) ~= nil)
				expect.equal(#a.cityLayout.pieces, 1)
				expect.equal(#b.cityLayout.pieces, 0)
			end
		)

		it("fails closed on corrupted layouts, duplicate ids, and building limit", function()
			local p = profile()
			p.cityLayout.pieces = { { uid = 1, id = "missing", x = 0, z = 0, r = 0, tier = 1 } }
			p.cityLayout.nextUid = 2
			local _, err = plan.plan(p, "planter", 3, 3, 0)
			expect.equal(err, "invalid_saved_layout")
			p.cityLayout.pieces = {
				{ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
				{ uid = 1, id = "planter", x = 1, z = 0, r = 0, tier = 1 },
			}
			_, err = plan.plan(p, "planter", 3, 3, 0)
			expect.equal(err, "invalid_saved_layout")
			p.cityLayout.pieces = {}
			for i = 1, plan.MAX_BUILDINGS do
				table.insert(p.cityLayout.pieces, {
					uid = i,
					id = "planter",
					x = (i - 1) % 24,
					z = math.floor((i - 1) / 24),
					r = 0,
					tier = 1,
				})
			end
			p.cityLayout.nextUid = plan.MAX_BUILDINGS + 1
			_, err = plan.plan(p, "planter", 0, 10, 0)
			expect.equal(err, "building_limit")
		end)
	end)
end
