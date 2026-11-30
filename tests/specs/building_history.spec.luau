--!nonstrict
return function(dm, describe, expect)
	local history = dm.requireModule(dm.ReplicatedStorage.Shared.Buildings.BuildHistory)

	local function op(kind, uid)
		return { kind = kind, uid = uid, id = "planter", tier = 1, x = 1, z = 2, r = 3 }
	end

	describe("Phase 2.1 bounded undo and redo history", function(it)
		it("records operations, advances the sequence and reports depth", function()
			local h = history.create()
			expect.equal(h.sequence, 0)
			expect.falsy(history.canUndo(h))
			expect.falsy(history.canRedo(h))
			history.record(h, op("place", 1))
			expect.equal(h.sequence, 1)
			expect.truthy(history.canUndo(h))
			expect.equal(history.describe(h).undo, 1)
			expect.equal(history.describe(h).redo, 0)
		end)

		it("peeks without consuming so a failed inverse keeps history intact", function()
			local h = history.create()
			history.record(h, op("place", 7))
			local peeked = history.peekUndo(h)
			expect.equal(peeked.uid, 7)
			expect.equal(#h.undoStack, 1)
			expect.equal(history.peekUndo(h).uid, 7)
		end)

		it("moves entries between stacks only on explicit commit", function()
			local h = history.create()
			history.record(h, op("place", 1))
			history.record(h, op("place", 2))
			expect.equal(history.peekUndo(h).uid, 2)
			local undone = history.commitUndo(h)
			expect.equal(undone.uid, 2)
			expect.equal(history.describe(h).undo, 1)
			expect.equal(history.describe(h).redo, 1)
			expect.equal(history.peekRedo(h).uid, 2)
			local redone = history.commitRedo(h)
			expect.equal(redone.uid, 2)
			expect.equal(history.describe(h).undo, 2)
			expect.equal(history.describe(h).redo, 0)
		end)

		it("discards the redo branch when a new operation is recorded", function()
			local h = history.create()
			history.record(h, op("place", 1))
			history.commitUndo(h)
			expect.truthy(history.canRedo(h))
			history.record(h, op("place", 9))
			expect.falsy(history.canRedo(h))
			expect.equal(history.describe(h).undo, 1)
		end)

		it("is bounded so a long session cannot grow without limit", function()
			local h = history.create()
			for index = 1, history.MAX_DEPTH + 12 do
				history.record(h, op("place", index))
			end
			expect.equal(#h.undoStack, history.MAX_DEPTH)
			-- The oldest entries are dropped, so the newest operation is on top.
			expect.equal(history.peekUndo(h).uid, history.MAX_DEPTH + 12)
		end)

		it("derives correct inverses for place, remove and move", function()
			local removeInverse = history.inverse(op("place", 5))
			expect.equal(removeInverse.kind, "remove")
			expect.equal(removeInverse.uid, 5)
			local placeInverse = history.inverse(op("remove", 6))
			expect.equal(placeInverse.kind, "place")
			expect.equal(placeInverse.x, 1)
			expect.equal(placeInverse.z, 2)
			expect.equal(placeInverse.r, 3)
			local move = {
				kind = "move",
				uid = 8,
				id = "planter",
				fromX = 0,
				fromZ = 0,
				fromR = 0,
				x = 4,
				z = 6,
				r = 2,
			}
			local back = history.inverse(move)
			expect.equal(back.kind, "move")
			expect.equal(back.x, 0)
			expect.equal(back.z, 0)
			expect.equal(back.r, 0)
			expect.equal(back.fromX, 4)
			expect.equal(back.fromZ, 6)
			expect.equal(back.fromR, 2)
		end)

		it("returns nil instead of erroring when a stack is empty", function()
			local h = history.create()
			expect.equal(history.commitUndo(h), nil)
			expect.equal(history.commitRedo(h), nil)
			expect.equal(history.peekUndo(h), nil)
			expect.equal(history.peekRedo(h), nil)
		end)
	end)
end
