--!nonstrict
return function(dm, describe, expect)
	local info = dm.requireModule(dm.ReplicatedStorage.Shared.Buildings.BuildingInfo)

	describe("Phase 2.1 building information view-model", function(it)
		it("derives the rotated footprint, position, tier and rotation label", function()
			local described = info.describe({
				uid = 3,
				id = "courtyard_home",
				x = 4,
				z = 6,
				r = 1,
				tier = 1,
			})
			expect.truthy(described ~= nil)
			expect.equal(described.uid, 3)
			expect.equal(described.name, "Courtyard Home")
			expect.equal(described.category, "Residential")
			-- 5x4 rotated once becomes 4x5.
			expect.equal(described.width, 4)
			expect.equal(described.depth, 5)
			expect.equal(described.height, 18)
			expect.equal(described.rotation, 1)
			expect.equal(described.rotationLabel, "90°")
			expect.truthy(described.rotated)
			expect.equal(described.cellX, 4)
			expect.equal(described.cellZ, 6)
			expect.equal(described.positionLabel, "Cell 4, 6")
			expect.equal(described.tierLabel, "Tier 1")
			-- Economy stays disabled: an unset price is never rendered as free.
			expect.equal(described.costLabel, "No price configured")
		end)

		it("uses unrotated dimensions and a 0° label when the building is not turned", function()
			local described =
				info.describe({ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 1 })
			expect.equal(described.width, 1)
			expect.equal(described.depth, 1)
			expect.equal(described.rotationLabel, "0°")
			expect.falsy(described.rotated)
		end)

		it("rejects malformed or unattributable records instead of rendering them", function()
			expect.equal(info.describe(nil), nil)
			expect.equal(info.describe("planter"), nil)
			expect.equal(
				info.describe({ uid = 0, id = "planter", x = 0, z = 0, r = 0, tier = 1 }),
				nil
			)
			expect.equal(
				info.describe({ uid = 1, id = "forged", x = 0, z = 0, r = 0, tier = 1 }),
				nil
			)
			expect.equal(
				info.describe({ uid = 1, id = "planter", x = 24, z = 0, r = 0, tier = 1 }),
				nil
			)
			expect.equal(
				info.describe({ uid = 1, id = "planter", x = 0, z = 0, r = 4, tier = 1 }),
				nil
			)
			expect.equal(
				info.describe({ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 0 }),
				nil
			)
			-- planter declares maxTier = 1, so a tier 2 record is not a real building.
			expect.equal(
				info.describe({ uid = 1, id = "planter", x = 0, z = 0, r = 0, tier = 2 }),
				nil
			)
		end)

		it("lists owned buildings sorted by uid and skips bad entries", function()
			local listed = info.list({
				{ uid = 9, id = "planter", x = 0, z = 0, r = 0, tier = 1 },
				{ uid = 2, id = "corner_studio", x = 5, z = 5, r = 0, tier = 1 },
				{ uid = 4, id = "forged", x = 0, z = 0, r = 0, tier = 1 },
			})
			expect.equal(#listed, 2)
			expect.equal(listed[1].uid, 2)
			expect.equal(listed[2].uid, 9)
		end)

		it("finds a piece by uid and tolerates junk input", function()
			local pieces = { { uid = 5, id = "planter", x = 1, z = 1, r = 0, tier = 1 } }
			expect.equal(info.find(pieces, 5).uid, 5)
			expect.equal(info.find(pieces, 6), nil)
			expect.equal(info.find(nil, 5), nil)
			expect.equal(info.find(pieces, "5"), nil)
			expect.equal(#info.list(nil), 0)
		end)
	end)
end
