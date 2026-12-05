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
			local undone = history.commitUndo(h).operation
			expect.equal(undone.uid, 2)
			expect.equal(history.describe(h).undo, 1)
			expect.equal(history.describe(h).redo, 1)
			expect.equal(history.peekRedo(h).uid, 2)
			local redone = history.commitRedo(h).operation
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

		-- The coordinator can only release world models for entries it is told about,
		-- so every discard path must report exactly what it dropped.
		it("reports every entry it discards", function()
			local h = history.create()
			-- Normal recording discards nothing.
			expect.equal(#history.record(h, op("place", 1)).discarded, 0)
			-- Clearing the redo branch reports the whole branch, oldest first.
			history.commitUndo(h)
			local discarded = history.record(h, op("place", 2)).discarded
			expect.equal(#discarded, 1)
			expect.equal(discarded[1].uid, 1)
			-- Undo-stack overflow reports the oldest entries, in eviction order.
			local recorded = {}
			for index = 3, history.MAX_DEPTH + 20 do
				local eviction = history.record(h, op("place", index))
				for _, entry in eviction.discarded do
					table.insert(recorded, entry.uid)
				end
			end
			expect.equal(#h.undoStack, history.MAX_DEPTH)
			expect.truthy(#recorded > 0, "filling past the bound must report evictions")
			-- Everything reported is older than what survived, and nothing below the
			-- surviving floor was silently dropped.
			local floor = h.undoStack[1].uid
			for _, uid in recorded do
				expect.truthy(uid < floor, "evicted entries are older than the survivors")
			end
			expect.equal(recorded[1], 2, "the oldest entry goes first")
			-- Committing an undo reports anything pushed off the redo stack.
			local commit = history.commitUndo(h)
			expect.truthy(commit.operation ~= nil)
			expect.equal(#commit.discarded, 0)
			-- A redo commit only overflows when the redo entry returned to an undo stack
			-- that is already at the bound. Reach that state directly.
			local h2 = history.create()
			for index = 1, history.MAX_DEPTH do
				history.record(h2, op("place", 500 + index))
			end
			history.commitUndo(h2) -- undo: MAX_DEPTH - 1, redo: 1
			history.record(h2, op("place", 900)) -- fills undo, clears redo
			expect.equal(#h2.undoStack, history.MAX_DEPTH)
			-- Push a redo entry in without shrinking the undo stack below the bound by
			-- restoring the exact stack shape commitRedo expects.
			table.insert(h2.redoStack, op("place", 901))
			local redoCommit = history.commitRedo(h2)
			expect.truthy(redoCommit.operation ~= nil)
			expect.equal(#h2.undoStack, history.MAX_DEPTH, "the stack stays bounded")
			expect.equal(#redoCommit.discarded, 1, "the oldest undo entry is reported")
			expect.equal(redoCommit.discarded[1].uid, 501)
		end)

		it("returns nil instead of erroring when a stack is empty", function()
			local h = history.create()
			expect.equal(history.commitUndo(h).operation, nil)
			expect.equal(history.commitRedo(h).operation, nil)
			expect.equal(history.peekUndo(h), nil)
			expect.equal(history.peekRedo(h), nil)
		end)
	end)
end
