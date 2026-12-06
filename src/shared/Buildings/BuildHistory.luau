--!strict
-- Pure, bounded undo/redo bookkeeping.
--
-- SECURITY / DESIGN INVARIANTS:
-- 1. This module never mutates a profile or a world model. It records validated
--    server-side operations and hands the caller an inverse operation to re-run
--    through the normal authoritative coordinator.
-- 2. Client-supplied "undo" identifiers are never executed blindly: the caller must
--    match the requested sequence number against the head of the stack.
-- 3. Stacks are bounded so a long session cannot grow memory without limit.
local BuildHistory = {}

BuildHistory.MAX_DEPTH = 16

export type OpKind = "place" | "remove" | "move"

-- `uid` is the identity of the building the operation targets. For "remove" the
-- record describes the piece that must be re-inserted; for "move" (and its inverse)
-- `fromX/fromZ/fromR` and `x/z/r` describe the transition.
export type Operation = {
	kind: OpKind,
	uid: number,
	id: string?,
	tier: number?,
	fromX: number?,
	fromZ: number?,
	fromR: number?,
	x: number?,
	z: number?,
	r: number?,
	-- D2 Option A (owner-approved 2026-12-05): exact wallet change committed by
	-- this operation (negative = spent, positive = received; nil/0 = non-economic).
	cashDelta: number?,
}

export type History = {
	undoStack: { Operation },
	redoStack: { Operation },
	-- Monotonic sequence of successfully recorded operations. The client echoes the
	-- value it last saw; anything stale is refused rather than guessed at.
	sequence: number,
}

function BuildHistory.create(): History
	return { undoStack = {}, redoStack = {}, sequence = 0 }
end

-- Drops the oldest entries beyond MAX_DEPTH and returns them, so the caller can
-- release the world models those entries were the last reference to. An eviction is
-- never silent: the coordinator is told exactly what left the stack.
local function trim(stack: { Operation }): { Operation }
	local evicted = {}
	while #stack > BuildHistory.MAX_DEPTH do
		-- The guard above guarantees an entry is present; the assert narrows the
		-- optional return of table.remove for the analyzer instead of casting.
		local removed = table.remove(stack, 1)
		assert(removed ~= nil, "trim removed from a non-empty stack")
		table.insert(evicted, removed)
	end
	return evicted
end

-- Records a committed operation. Any redo branch is discarded because the timeline
-- has diverged, and `sequence` only advances when state actually changed.
--
-- Returns the entries that were discarded: the whole previous redo branch (its
-- inverse operations can no longer be reached) and any undo entry pushed past the
-- bound. Callers use this to release models that nothing can restore any more.
export type Eviction = {
	-- Operations that no longer appear on either stack.
	discarded: { Operation },
}

function BuildHistory.record(history: History, operation: Operation): Eviction
	local delta = operation.cashDelta
	if delta ~= nil then
		assert(
			delta == delta
				and delta ~= math.huge
				and delta ~= -math.huge
				and delta == math.floor(delta)
				and math.abs(delta) <= 9007199254740991,
			"invalid cashDelta"
		)
		if delta == 0 then
			operation.cashDelta = nil
		end
	end
	local discarded = {}
	-- The redo branch dies here, oldest first for deterministic cleanup order.
	for _, entry in history.redoStack do
		table.insert(discarded, entry)
	end
	table.clear(history.redoStack)
	table.insert(history.undoStack, operation)
	for _, entry in trim(history.undoStack) do
		table.insert(discarded, entry)
	end
	history.sequence += 1
	return { discarded = discarded }
end

function BuildHistory.canUndo(history: History): boolean
	return #history.undoStack > 0
end

function BuildHistory.canRedo(history: History): boolean
	return #history.redoStack > 0
end

-- Peeks the head of the undo stack without consuming it, so a failed inverse
-- operation cannot silently lose history.
function BuildHistory.peekUndo(history: History): Operation?
	return history.undoStack[#history.undoStack]
end

function BuildHistory.peekRedo(history: History): Operation?
	return history.redoStack[#history.redoStack]
end

-- Moves the head of the undo stack onto the redo stack. Call ONLY after the inverse
-- operation has committed successfully.
-- Returns the committed operation plus any entry pushed off the far end of the redo
-- stack. Because the entry is re-inserted at the tail, trimming can only ever drop
-- entries that were already older than this one.
export type Commit = {
	operation: Operation?,
	discarded: { Operation },
}

function BuildHistory.commitUndo(history: History): Commit
	local operation = table.remove(history.undoStack)
	if operation == nil then
		return { operation = nil, discarded = {} }
	end
	table.insert(history.redoStack, operation)
	local discarded = trim(history.redoStack)
	history.sequence += 1
	return { operation = operation, discarded = discarded }
end

-- Moves the head of the redo stack back onto the undo stack.
function BuildHistory.commitRedo(history: History): Commit
	local operation = table.remove(history.redoStack)
	if operation == nil then
		return { operation = nil, discarded = {} }
	end
	table.insert(history.undoStack, operation)
	local discarded = trim(history.undoStack)
	history.sequence += 1
	return { operation = operation, discarded = discarded }
end

-- The inverse of an operation, expressed as a normal operation record.
-- "place" becomes "remove", "remove" becomes "place", "move" swaps its endpoints.
function BuildHistory.inverse(operation: Operation): Operation
	local delta = operation.cashDelta
	local mirrored: number? = if delta ~= nil and delta ~= 0 then -delta else nil
	if operation.kind == "place" then
		return {
			kind = "remove",
			uid = operation.uid,
			id = operation.id,
			tier = operation.tier,
			cashDelta = mirrored,
		}
	elseif operation.kind == "remove" then
		return {
			kind = "place",
			uid = operation.uid,
			id = operation.id,
			tier = operation.tier,
			x = operation.x,
			z = operation.z,
			r = operation.r,
			cashDelta = mirrored,
		}
	end
	return {
		kind = "move",
		uid = operation.uid,
		id = operation.id,
		tier = operation.tier,
		fromX = operation.x,
		fromZ = operation.z,
		fromR = operation.r,
		x = operation.fromX,
		z = operation.fromZ,
		r = operation.fromR,
		cashDelta = mirrored,
	}
end

function BuildHistory.describe(history: History): { undo: number, redo: number, sequence: number }
	return {
		undo = #history.undoStack,
		redo = #history.redoStack,
		sequence = history.sequence,
	}
end

return table.freeze(BuildHistory)
