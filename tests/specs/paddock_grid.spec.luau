--!nonstrict
return function(dm, describe, expect)
	local PaddockFolder = dm.ReplicatedStorage.Shared.Vendor.Paddock
	local Layout = dm.requireModule(PaddockFolder.Layout)

	describe("Paddock Grid & Layout Foundation", function(it)
		it(
			"enforces plot bounds, quarter-turn footprint rotation, overlap, move, and maxCount",
			function()
				local defs = {
					bakery = { w = 3, d = 2, maxCount = 2 },
					kiosk = { w = 1, d = 1, maxCount = 1 },
				}
				local layout = Layout.new(6, 6, defs)

				-- Valid placement (footprint 3x2 at 0,0 occupies x=0..2, z=0..1)
				local p1, err1 = layout:place("bakery", 0, 0, 0)
				expect.truthy(p1 ~= nil)
				expect.equal(err1, nil)
				expect.equal(p1.uid, 1)

				-- Overlapping cell (1,1) rejected without mutating layout
				local badOverlap, overlapErr = layout:place("kiosk", 1, 1, 0)
				expect.equal(badOverlap, nil)
				expect.equal(overlapErr, "overlap")

				-- Rotated quarter-turn r=1 swaps 3x2 -> 2x3; at (4,4) 4+2=6 ok, 4+3=7 out_of_bounds
				local badBounds, boundsErr = layout:place("bakery", 4, 4, 1)
				expect.equal(badBounds, nil)
				expect.equal(boundsErr, "out_of_bounds")

				-- Rotated r=1 at (4,3) -> 4+2=6, 3+3=6 fits cleanly
				local p2, err2 = layout:place("bakery", 4, 3, 1)
				expect.truthy(p2 ~= nil)
				expect.equal(err2, nil)

				-- maxCount = 2 reached for bakery
				local p3, limitErr = layout:place("bakery", 0, 3, 0)
				expect.equal(p3, nil)
				expect.equal(limitErr, "limit")

				-- Moving p1 onto a spot overlapping its own previous cells succeeds cleanly
				local movedOk, moveErr = layout:move(p1.uid, 1, 0, 0)
				expect.truthy(movedOk)
				expect.equal(moveErr, nil)
			end
		)
	end)
end
