--!strict
--[[
	PlotService.luau — Server-authoritative player plot allocation, lifecycle,
	visiting permissions (PUBLIC / FRIENDS_ONLY / PRIVATE), non-yielding cached
	3D boundary guard, and DataService persistence integration (Phase 1).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local CityWorldBuilder = require(script.Parent.Parent.World.CityWorldBuilder)
local CityWorldConfig = require(Shared.World.CityWorldConfig)
local DataService = require(script.Parent.DataService)
local PlotTypes = require(Shared.Plots.PlotTypes)
local Signal = require(Packages.Signal)
local TelemetryService = require(script.Parent.TelemetryService)
local Trove = require(Packages.Trove)
local Types = require(Shared.Core.Types)

export type FriendshipChecker = (visitor: Player, ownerUserId: number) -> boolean
export type DirectoryBroadcaster = (plots: { PlotTypes.PlotStateRecord }) -> ()
export type PlayerNotifier = (player: Player, category: string, message: string) -> ()

export type PlotControllerOptions = {
	dataService: any?,
	worldParent: Instance?,
	buildWorld: boolean?,
	friendshipChecker: FriendshipChecker?,
	friendshipCacheTtlSeconds: number?,
	clock: (() -> number)?,
	onDirectoryChanged: DirectoryBroadcaster?,
	onNotifyPlayer: PlayerNotifier?,
	canAssignPlot: ((plotId: string) -> boolean)?,
	beforePlotRelease: ((userId: number) -> ())?,
	onDiagnostic: ((event: string) -> ())?,
}

type PlotSlot = {
	definition: CityWorldConfig.PlotDefinition,
	ownerUserId: number?,
	ownerName: string?,
	accessMode: PlotTypes.PlotAccessMode,
	claimTrove: any?,
}

type FriendshipCacheEntry = {
	visitorUserId: number,
	ownerUserId: number,
	isFriend: boolean,
	expiresAt: number,
}

type InFlightFriendshipLookup = {
	visitorUserId: number,
	ownerUserId: number,
	waiters: { (boolean?) -> () },
}

export type PlotManager = {
	world: CityWorldBuilder.BuiltWorld?,
	PlotChanged: any,
	-- Fires ONLY when a queued player receives a plot after initial OnPlayerAdded
	-- dispatch has already completed, so late city restoration can be triggered.
	PlotAssigned: any,
	canAssignPlot: ((plotId: string) -> boolean)?,
	beforePlotRelease: ((userId: number) -> ())?,
	isPlotAssignable: (self: PlotManager, plotId: string) -> boolean,
	claimPlot: (
		self: PlotManager,
		player: Player,
		requestedPlotId: string?
	) -> Types.Result<PlotTypes.PlotStateRecord, string>,
	releasePlotForUserId: (self: PlotManager, userId: number) -> boolean,
	getAssignedPlotId: (self: PlotManager, userId: number) -> string?,
	getPlotState: (self: PlotManager, plotId: string) -> PlotTypes.PlotStateRecord?,
	getAllPlotStates: (self: PlotManager) -> { PlotTypes.PlotStateRecord },
	getDirectoryForPlayer: (self: PlotManager, player: Player) -> PlotTypes.PlotDirectoryPayload,
	getCachedFriendship: (
		self: PlotManager,
		visitorUserId: number,
		ownerUserId: number
	) -> boolean?,
	getFriendshipCacheSize: (self: PlotManager) -> number,
	warmFriendshipAsync: (self: PlotManager, visitor: Player, ownerUserId: number) -> (),
	resolveFriendshipAsync: (self: PlotManager, visitor: Player, ownerUserId: number) -> boolean?,
	canPlayerEnterPlot: (
		self: PlotManager,
		visitor: Player,
		plotId: string
	) -> (boolean, string?),
	setAccessMode: (
		self: PlotManager,
		player: Player,
		mode: PlotTypes.PlotAccessMode
	) -> Types.Result<PlotTypes.PlotStateRecord, string>,
	requestVisit: (
		self: PlotManager,
		visitor: Player,
		destinationId: string
	) -> Types.Result<{ destinationId: string, label: string }, string>,
	enforcePlotBoundaries: (self: PlotManager) -> number,
	onPlayerAdded: (self: PlotManager, player: Player) -> (),
	onPlayerRemoving: (self: PlotManager, player: Player) -> (),
	shutdown: (self: PlotManager) -> (),
}

local EJECTION_NOTIFY_COOLDOWN = 2.5
local DEFAULT_FRIENDSHIP_CACHE_TTL_SECONDS = 120.0
local ARRIVAL_RETRY_DELAY_SECONDS = 3.0
local MAX_ARRIVAL_PERSISTENCE_ATTEMPTS = 5

-- Plots quarantined for the lifetime of this server due to unsafe model cleanup.
local serverQuarantinedPlots: { [string]: boolean } = {}

local function defaultFriendshipChecker(visitor: Player, ownerUserId: number): boolean
	return visitor:IsFriendsWithAsync(ownerUserId)
end

local function makeFriendshipKey(visitorUserId: number, ownerUserId: number): string
	return string.format("%d:%d", visitorUserId, ownerUserId)
end

local function teleportCharacterTo(
	character: Model?,
	pos: CityWorldConfig.Vec3Coords,
	lookAt: CityWorldConfig.Vec3Coords
)
	if character == nil then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if hrp ~= nil and hrp:IsA("BasePart") then
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
	end
	local targetCf =
		CFrame.lookAt(Vector3.new(pos.x, pos.y, pos.z), Vector3.new(lookAt.x, pos.y, lookAt.z))
	character:PivotTo(targetCf)
end

local function readCharacterPosition(character: Model?): Vector3?
	if character == nil or character.Parent == nil then
		return nil
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if hrp ~= nil and hrp:IsA("BasePart") then
		return hrp.Position
	end
	return character:GetPivot().Position
end

local function toStateRecord(slot: PlotSlot): PlotTypes.PlotStateRecord
	return {
		plotId = slot.definition.plotId,
		index = slot.definition.index,
		label = slot.definition.label,
		avenue = slot.definition.avenue,
		ownerUserId = slot.ownerUserId,
		ownerName = slot.ownerName,
		accessMode = slot.accessMode,
	}
end

local PlotService = {
	Name = "PlotService",
	Priority = 80, -- Starts after DataService (100); tears down before DataService on leave
	DirectoryChanged = Signal.new(),
}

function PlotService.createManager(options: PlotControllerOptions?): PlotManager
	local opts: PlotControllerOptions = options or {}
	local dataSvc = opts.dataService or DataService
	local checkFriends: FriendshipChecker = opts.friendshipChecker or defaultFriendshipChecker
	local clockFn: () -> number = opts.clock or os.clock
	local cacheTtl = if type(opts.friendshipCacheTtlSeconds) == "number"
			and opts.friendshipCacheTtlSeconds > 0
		then opts.friendshipCacheTtlSeconds
		else DEFAULT_FRIENDSHIP_CACHE_TTL_SECONDS
	local shouldBuildWorld = if opts.buildWorld == nil then true else opts.buildWorld
	local emitDiagnostic: (event: string) -> () = opts.onDiagnostic or TelemetryService.increment

	local managerTrove = Trove.new()
	local plotChangedSignal = Signal.new()
	local plotAssignedSignal = Signal.new()
	local isShuttingDown = false
	local lifecycleEpoch = 0

	local builtWorld: CityWorldBuilder.BuiltWorld? = nil
	if shouldBuildWorld then
		local w = CityWorldBuilder.build(opts.worldParent)
		builtWorld = w
		managerTrove:Add(function()
			w:destroy()
		end)
	end

	local slotsById: { [string]: PlotSlot } = {}
	local orderedSlots: { PlotSlot } = {}
	for _, def in CityWorldConfig.PLOTS do
		local slot: PlotSlot = {
			definition = def,
			ownerUserId = nil,
			ownerName = nil,
			accessMode = "PUBLIC",
			claimTrove = nil,
		}
		slotsById[def.plotId] = slot
		table.insert(orderedSlots, slot)
	end

	local plotIdByUserId: { [number]: string } = {}
	local claimingByUserId: { [number]: boolean } = {}
	local claimingByPlotId: { [string]: boolean } = {}
	local lastEjectionNoticeAt: { [number]: number } = {}

	-- Bounded FIFO queue of loaded players who arrived without an available plot.
	local waitingQueue: { number } = {}
	local waitingSet: { [number]: boolean } = {}
	local persistenceAttempts: { [number]: number } = {}
	local retryScheduled = false

	-- Server-side friendship result cache keyed by (visitorUserId, ownerUserId)
	local friendshipCache: { [string]: FriendshipCacheEntry } = {}
	local inFlightFriendLookups: { [string]: InFlightFriendshipLookup } = {}
	local userCleanupEpoch: { [number]: number } = {}

	local function sweepExpiredFriendships(now: number)
		local expiredKeys: { string } = {}
		for key, entry in friendshipCache do
			if now >= entry.expiresAt then
				table.insert(expiredKeys, key)
			end
		end
		for _, key in expiredKeys do
			friendshipCache[key] = nil
		end
	end

	local function readCachedFriendshipInternal(
		visitorUserId: number,
		ownerUserId: number
	): boolean?
		if visitorUserId == ownerUserId then
			return true
		end
		local key = makeFriendshipKey(visitorUserId, ownerUserId)
		local entry = friendshipCache[key]
		if entry == nil then
			return nil
		end
		if clockFn() >= entry.expiresAt then
			friendshipCache[key] = nil
			return nil
		end
		return entry.isFriend
	end

	local function cleanupFriendshipCacheForUser(userId: number)
		userCleanupEpoch[userId] = (userCleanupEpoch[userId] or 0) + 1

		local keysToRemove: { string } = {}
		for key, entry in friendshipCache do
			if entry.visitorUserId == userId or entry.ownerUserId == userId then
				table.insert(keysToRemove, key)
			end
		end
		for _, key in keysToRemove do
			friendshipCache[key] = nil
		end

		local inFlightKeysToCancel: { string } = {}
		for key, lookup in inFlightFriendLookups do
			if lookup.visitorUserId == userId or lookup.ownerUserId == userId then
				table.insert(inFlightKeysToCancel, key)
			end
		end
		for _, key in inFlightKeysToCancel do
			local lookup = inFlightFriendLookups[key]
			inFlightFriendLookups[key] = nil
			if lookup ~= nil then
				local waiters = table.clone(lookup.waiters)
				table.clear(lookup.waiters)
				for _, resumeWaiter in waiters do
					resumeWaiter(nil)
				end
			end
		end
	end

	local function startOrJoinFriendshipLookup(
		visitor: Player,
		ownerUserId: number
	): (boolean, boolean?, InFlightFriendshipLookup?)
		local visitorUserId = visitor.UserId
		if visitorUserId == ownerUserId then
			return true, true, nil
		end

		local cached = readCachedFriendshipInternal(visitorUserId, ownerUserId)
		if cached ~= nil then
			return true, cached, nil
		end

		if isShuttingDown or visitor.Parent ~= Players then
			return true, nil, nil
		end

		local key = makeFriendshipKey(visitorUserId, ownerUserId)
		local existingLookup = inFlightFriendLookups[key]
		if existingLookup ~= nil then
			return false, nil, existingLookup
		end

		local lookupRecord: InFlightFriendshipLookup = {
			visitorUserId = visitorUserId,
			ownerUserId = ownerUserId,
			waiters = {},
		}
		inFlightFriendLookups[key] = lookupRecord

		local startVisitorEpoch = userCleanupEpoch[visitorUserId] or 0
		local startOwnerEpoch = userCleanupEpoch[ownerUserId] or 0
		local completedSynchronously = false
		local syncResult: boolean? = nil

		task.spawn(function()
			local ok, rawIsFriend = pcall(checkFriends, visitor, ownerUserId)
			local resolved: boolean? = nil
			if ok and type(rawIsFriend) == "boolean" then
				resolved = rawIsFriend
			end

			if inFlightFriendLookups[key] == lookupRecord then
				inFlightFriendLookups[key] = nil
			end

			local visitorStillValid = not isShuttingDown
				and visitor.Parent == Players
				and (userCleanupEpoch[visitorUserId] or 0) == startVisitorEpoch
			local ownerStillValid = not isShuttingDown
				and (userCleanupEpoch[ownerUserId] or 0) == startOwnerEpoch

			if resolved ~= nil and visitorStillValid and ownerStillValid then
				local now = clockFn()
				sweepExpiredFriendships(now)
				friendshipCache[key] = {
					visitorUserId = visitorUserId,
					ownerUserId = ownerUserId,
					isFriend = resolved,
					expiresAt = now + cacheTtl,
				}
			elseif not (visitorStillValid and ownerStillValid) then
				resolved = nil
			end

			completedSynchronously = true
			syncResult = resolved

			local pendingWaiters = table.clone(lookupRecord.waiters)
			table.clear(lookupRecord.waiters)
			for _, resumeWaiter in pendingWaiters do
				resumeWaiter(resolved)
			end
		end)

		if completedSynchronously then
			return true, syncResult, nil
		end
		return false, nil, lookupRecord
	end

	local function getAllStatesInternal(): { PlotTypes.PlotStateRecord }
		local list: { PlotTypes.PlotStateRecord } = {}
		for _, slot in orderedSlots do
			table.insert(list, toStateRecord(slot))
		end
		return list
	end

	local function broadcastSnapshot()
		local snapshot = getAllStatesInternal()
		plotChangedSignal:Fire(snapshot)
		if opts.onDirectoryChanged ~= nil then
			opts.onDirectoryChanged(snapshot)
		end
	end

	local function syncWorldAndBroadcast(slot: PlotSlot)
		if builtWorld ~= nil then
			builtWorld:updatePlotVisuals(slot.definition.plotId, slot.ownerName, slot.accessMode)
		end
		broadcastSnapshot()
	end

	local function notifyPlayer(player: Player, category: string, message: string)
		if opts.onNotifyPlayer ~= nil then
			opts.onNotifyPlayer(player, category, message)
		end
	end

	local manager = {} :: PlotManager
	manager.world = builtWorld
	manager.PlotChanged = plotChangedSignal
	manager.PlotAssigned = plotAssignedSignal
	manager.canAssignPlot = opts.canAssignPlot
	manager.beforePlotRelease = opts.beforePlotRelease

	local function isPlotAssignableInternal(plotId: string): boolean
		if serverQuarantinedPlots[plotId] then
			return false
		end
		local guard = manager.canAssignPlot
		if guard ~= nil and not guard(plotId) then
			return false
		end
		return true
	end

	local function hasAssignableFreeSlot(): boolean
		for _, slot in orderedSlots do
			local id = slot.definition.plotId
			if
				slot.ownerUserId == nil
				and not claimingByPlotId[id]
				and isPlotAssignableInternal(id)
			then
				return true
			end
		end
		return false
	end

	local function waitingPositionFor(userId: number): number?
		for index, queuedUserId in waitingQueue do
			if queuedUserId == userId then
				return index
			end
		end
		return nil
	end

	local function removeFromWaitingQueue(userId: number): boolean
		if not waitingSet[userId] then
			return false
		end
		waitingSet[userId] = nil
		persistenceAttempts[userId] = nil
		for index = #waitingQueue, 1, -1 do
			if waitingQueue[index] == userId then
				table.remove(waitingQueue, index)
			end
		end
		return true
	end

	local function findLivePlayer(userId: number): Player?
		for _, candidate in Players:GetPlayers() do
			if candidate.UserId == userId and candidate.Parent == Players then
				return candidate
			end
		end
		return nil
	end

	local function warmOwnerAgainstActivePlayers(ownerUserId: number)
		for _, otherPlayer in Players:GetPlayers() do
			if otherPlayer.UserId ~= ownerUserId then
				manager:warmFriendshipAsync(otherPlayer, ownerUserId)
			end
		end
	end

	local function warmVisitorAgainstFriendsOnlyOwners(visitor: Player)
		for _, slot in orderedSlots do
			if
				slot.ownerUserId ~= nil
				and slot.ownerUserId ~= visitor.UserId
				and slot.accessMode == "FRIENDS_ONLY"
			then
				manager:warmFriendshipAsync(visitor, slot.ownerUserId)
			end
		end
	end

	function manager.getAssignedPlotId(_self: PlotManager, userId: number): string?
		return plotIdByUserId[userId]
	end

	function manager.getPlotState(_self: PlotManager, plotId: string): PlotTypes.PlotStateRecord?
		local slot = slotsById[plotId]
		if slot == nil then
			return nil
		end
		return toStateRecord(slot)
	end

	function manager.getAllPlotStates(_self: PlotManager): { PlotTypes.PlotStateRecord }
		return getAllStatesInternal()
	end

	function manager.getDirectoryForPlayer(
		_self: PlotManager,
		player: Player
	): PlotTypes.PlotDirectoryPayload
		local userId = player.UserId
		local assigned = plotIdByUserId[userId]
		local waitingPos = waitingPositionFor(userId)
		local arrivalState: PlotTypes.PlotArrivalState = "LOADING"
		if assigned ~= nil then
			arrivalState = "ASSIGNED"
		elseif waitingPos ~= nil then
			arrivalState = "WAITING_FOR_PLOT"
		elseif not dataSvc.isLoaded(player) then
			arrivalState = "PROFILE_UNAVAILABLE"
		end
		return {
			plots = getAllStatesInternal(),
			assignedPlotId = assigned,
			arrivalState = arrivalState,
			waitingPosition = waitingPos,
			waitingCount = #waitingQueue,
		}
	end

	function manager.isPlotAssignable(_self: PlotManager, plotId: string): boolean
		return isPlotAssignableInternal(plotId)
	end

	function manager.getCachedFriendship(
		_self: PlotManager,
		visitorUserId: number,
		ownerUserId: number
	): boolean?
		return readCachedFriendshipInternal(visitorUserId, ownerUserId)
	end

	function manager.getFriendshipCacheSize(_self: PlotManager): number
		sweepExpiredFriendships(clockFn())
		local count = 0
		for _ in friendshipCache do
			count += 1
		end
		return count
	end

	function manager.warmFriendshipAsync(_self: PlotManager, visitor: Player, ownerUserId: number)
		startOrJoinFriendshipLookup(visitor, ownerUserId)
	end

	function manager.resolveFriendshipAsync(
		_self: PlotManager,
		visitor: Player,
		ownerUserId: number
	): boolean?
		local doneSync, syncVal, inFlight = startOrJoinFriendshipLookup(visitor, ownerUserId)
		if doneSync or inFlight == nil then
			return syncVal
		end

		local callerThread = coroutine.running()
		local delivered = false
		local deliveredValue: boolean? = nil
		table.insert(inFlight.waiters, function(val: boolean?)
			delivered = true
			deliveredValue = val
			if coroutine.status(callerThread) == "suspended" then
				task.spawn(callerThread, val)
			end
		end)

		if not delivered then
			return coroutine.yield()
		end
		return deliveredValue
	end

	-- Strictly synchronous and cache-only: never invokes async Roblox web APIs or yields.
	-- Unknown (uncached or expired) friendship status always fails closed.
	function manager.canPlayerEnterPlot(
		_self: PlotManager,
		visitor: Player,
		plotId: string
	): (boolean, string?)
		local slot = slotsById[plotId]
		if slot == nil then
			return false, "invalid_plot"
		end

		-- Unclaimed plots are open neutral city parcels until assigned.
		if slot.ownerUserId == nil then
			return true, nil
		end

		if visitor.UserId == slot.ownerUserId then
			return true, nil
		end

		if slot.accessMode == "PUBLIC" then
			return true, nil
		elseif slot.accessMode == "PRIVATE" then
			return false, "private_plot"
		elseif slot.accessMode == "FRIENDS_ONLY" then
			local cachedFriend = readCachedFriendshipInternal(visitor.UserId, slot.ownerUserId)
			if cachedFriend == true then
				return true, nil
			end
			return false, "friends_only"
		end

		return false, "access_denied"
	end

	-- Strictly synchronous and cache-only per-frame boundary enforcement safe for Heartbeat.
	function manager.enforcePlotBoundaries(self: PlotManager): number
		if isShuttingDown then
			return 0
		end
		local ejectedCount = 0
		local now = clockFn()

		for _, player in Players:GetPlayers() do
			local char = player.Character
			local pos = readCharacterPosition(char)
			if pos == nil then
				continue
			end

			local containingPlotId = CityWorldConfig.findContainingPlotId(pos.X, pos.Y, pos.Z)
			if containingPlotId == nil then
				continue
			end

			local allowed, denyReason = self:canPlayerEnterPlot(player, containingPlotId)
			if not allowed then
				local slot = slotsById[containingPlotId]
				if slot ~= nil then
					teleportCharacterTo(
						char,
						slot.definition.safeEjectionPosition,
						slot.definition.signPosition
					)
					ejectedCount += 1

					local prevNotice = lastEjectionNoticeAt[player.UserId] or 0
					if now - prevNotice >= EJECTION_NOTIFY_COOLDOWN then
						lastEjectionNoticeAt[player.UserId] = now
						local humanMsg = if denyReason == "friends_only"
							then string.format("%s is set to Friends Only.", slot.definition.label)
							else string.format("%s is set to Private.", slot.definition.label)
						notifyPlayer(player, "access_denied", humanMsg)
					end
				end
			end
		end

		return ejectedCount
	end

	function manager.claimPlot(
		_self: PlotManager,
		player: Player,
		requestedPlotId: string?
	): Types.Result<PlotTypes.PlotStateRecord, string>
		if isShuttingDown then
			return { ok = false, err = "server_shutting_down" }
		end
		if player.Parent ~= Players then
			return { ok = false, err = "player_not_in_server" }
		end
		if not dataSvc.isLoaded(player) then
			return { ok = false, err = "profile_not_loaded" }
		end

		local userId = player.UserId
		if plotIdByUserId[userId] ~= nil or claimingByUserId[userId] then
			return { ok = false, err = "duplicate_claim" }
		end

		local profileSnapshot = dataSvc.getSnapshot(player)
		local savedAccessMode: PlotTypes.PlotAccessMode = "PUBLIC"
		local savedPreferredIndex = 0
		if profileSnapshot ~= nil and type(profileSnapshot.plotPreferences) == "table" then
			local candidateMode = profileSnapshot.plotPreferences.defaultAccessMode
			if PlotTypes.isValidAccessMode(candidateMode) then
				savedAccessMode = candidateMode
			end
			local prefIdx = profileSnapshot.plotPreferences.preferredPlotIndex
			if type(prefIdx) == "number" and prefIdx >= 1 and prefIdx <= PlotTypes.MAX_PLOTS then
				savedPreferredIndex = prefIdx
			end
		end

		local chosenSlot: PlotSlot? = nil

		if requestedPlotId ~= nil then
			local explicitSlot = slotsById[requestedPlotId]
			if explicitSlot == nil then
				return { ok = false, err = "invalid_plot" }
			end
			if not isPlotAssignableInternal(requestedPlotId) then
				emitDiagnostic("plotQuarantineSkips")
				return { ok = false, err = "plot_quarantined" }
			end
			if
				explicitSlot.ownerUserId ~= nil
				or claimingByPlotId[explicitSlot.definition.plotId]
			then
				return { ok = false, err = "plot_occupied" }
			end
			chosenSlot = explicitSlot
		else
			-- Honor saved preferred plot index when unoccupied; otherwise pick lowest free slot
			if savedPreferredIndex >= 1 then
				local prefSlot = orderedSlots[savedPreferredIndex]
				if
					prefSlot ~= nil
					and prefSlot.ownerUserId == nil
					and not claimingByPlotId[prefSlot.definition.plotId]
					and isPlotAssignableInternal(prefSlot.definition.plotId)
				then
					chosenSlot = prefSlot
				end
			end
			if chosenSlot == nil then
				for _, slot in orderedSlots do
					if
						slot.ownerUserId == nil
						and not claimingByPlotId[slot.definition.plotId]
						and isPlotAssignableInternal(slot.definition.plotId)
					then
						chosenSlot = slot
						break
					end
				end
			end
		end

		if chosenSlot == nil then
			return { ok = false, err = "no_plots_available" }
		end

		local targetPlotId = chosenSlot.definition.plotId
		local assignedIndex = chosenSlot.definition.index

		claimingByUserId[userId] = true
		claimingByPlotId[targetPlotId] = true

		-- Verify persistence mutation succeeds BEFORE committing in-memory ownership state
		local mutateResult = dataSvc.mutate(player, function(draft: any)
			assert(type(draft.plotPreferences) == "table", "missing_plot_preferences")
			draft.plotPreferences.preferredPlotIndex = assignedIndex
			draft.plotPreferences.defaultAccessMode = savedAccessMode
		end)

		claimingByUserId[userId] = nil
		claimingByPlotId[targetPlotId] = nil

		if type(mutateResult) ~= "table" or mutateResult.ok ~= true then
			local rawErr = if type(mutateResult) == "table"
					and type(mutateResult.err) == "string"
				then mutateResult.err
				else "unknown_mutation_failure"
			return {
				ok = false,
				err = "persistence_failed:" .. rawErr,
			}
		end

		-- Re-verify server, player, and slot state before committing ownership
		if isShuttingDown then
			return { ok = false, err = "server_shutting_down" }
		end
		if player.Parent ~= Players then
			return { ok = false, err = "player_not_in_server" }
		end
		if plotIdByUserId[userId] ~= nil then
			return { ok = false, err = "duplicate_claim" }
		end
		if chosenSlot.ownerUserId ~= nil then
			return { ok = false, err = "plot_occupied" }
		end
		if not isPlotAssignableInternal(targetPlotId) then
			emitDiagnostic("plotQuarantineSkips")
			return { ok = false, err = "plot_quarantined" }
		end

		local claimTrove = managerTrove:Extend()
		chosenSlot.ownerUserId = userId
		chosenSlot.ownerName = player.Name
		chosenSlot.accessMode = savedAccessMode
		chosenSlot.claimTrove = claimTrove
		plotIdByUserId[userId] = targetPlotId
		removeFromWaitingQueue(userId)

		syncWorldAndBroadcast(chosenSlot)

		-- Warm friendship cache outside Heartbeat if claimed with FRIENDS_ONLY preference
		if chosenSlot.accessMode == "FRIENDS_ONLY" then
			warmOwnerAgainstActivePlayers(userId)
		end

		-- If newly claimed plot is PRIVATE or FRIENDS_ONLY, sweep any unauthorized bystanders inside it
		if chosenSlot.accessMode ~= "PUBLIC" then
			manager:enforcePlotBoundaries()
		end

		notifyPlayer(
			player,
			"plot_assigned",
			string.format("Assigned %s (%s).", chosenSlot.definition.label, chosenSlot.accessMode)
		)

		return {
			ok = true,
			value = toStateRecord(chosenSlot),
		}
	end

	local drainWaitingQueue: () -> ()
	local scheduleQueueRetry: () -> ()

	local function enqueueWaiting(player: Player)
		local userId = player.UserId
		if waitingSet[userId] or plotIdByUserId[userId] ~= nil then
			return
		end
		waitingSet[userId] = true
		table.insert(waitingQueue, userId)
	end

	scheduleQueueRetry = function()
		if
			retryScheduled
			or isShuttingDown
			or #waitingQueue == 0
			or not hasAssignableFreeSlot()
		then
			return
		end
		retryScheduled = true
		local epoch = lifecycleEpoch
		task.delay(ARRIVAL_RETRY_DELAY_SECONDS, function()
			if isShuttingDown or lifecycleEpoch ~= epoch then
				return
			end
			retryScheduled = false
			drainWaitingQueue()
		end)
	end

	drainWaitingQueue = function()
		if isShuttingDown then
			return
		end
		local queueChanged = false
		local budget = #waitingQueue
		while budget > 0 and not isShuttingDown and hasAssignableFreeSlot() do
			budget -= 1
			local userId = table.remove(waitingQueue, 1)
			if userId == nil then
				break
			end
			queueChanged = true
			local candidate = findLivePlayer(userId)
			if
				candidate == nil
				or plotIdByUserId[userId] ~= nil
				or not dataSvc.isLoaded(candidate)
			then
				waitingSet[userId] = nil
				persistenceAttempts[userId] = nil
				continue
			end

			local claimRes = manager:claimPlot(candidate, nil)
			if claimRes.ok then
				waitingSet[userId] = nil
				persistenceAttempts[userId] = nil
				emitDiagnostic("plotHandoffs")
				plotAssignedSignal:Fire(candidate, claimRes.value.plotId, true)
			elseif claimRes.err == "no_plots_available" or claimRes.err == "plot_quarantined" then
				-- Another claim took the slot first; preserve queue spot without penalty.
				persistenceAttempts[userId] = nil
				table.insert(waitingQueue, userId)
			else
				local attempts = (persistenceAttempts[userId] or 0) + 1
				persistenceAttempts[userId] = attempts
				if attempts < MAX_ARRIVAL_PERSISTENCE_ATTEMPTS then
					table.insert(waitingQueue, userId)
				else
					waitingSet[userId] = nil
					persistenceAttempts[userId] = nil
					warn(
						string.format(
							"[PlotService] Deferred plot claim retries exhausted for UserId %d (%s)",
							userId,
							tostring(claimRes.err)
						)
					)
				end
			end
		end
		if queueChanged then
			broadcastSnapshot()
		end
		scheduleQueueRetry()
	end

	function manager.releasePlotForUserId(_self: PlotManager, userId: number): boolean
		cleanupFriendshipCacheForUser(userId)
		lastEjectionNoticeAt[userId] = nil
		local removedFromQueue = removeFromWaitingQueue(userId)

		local plotId = plotIdByUserId[userId]
		if plotId == nil then
			if removedFromQueue and not isShuttingDown then
				broadcastSnapshot()
			end
			return false
		end

		local slot = slotsById[plotId]
		if slot == nil then
			plotIdByUserId[userId] = nil
			return false
		end

		-- Stop dependent world sessions BEFORE ownership clears so cleanup checks
		-- (and any resulting plot quarantine) run while ownership still verifies.
		local beforeRelease = manager.beforePlotRelease
		if beforeRelease ~= nil then
			local okHook, hookErr = pcall(function(): any
				beforeRelease(userId)
				return nil
			end)
			if not okHook then
				warn(
					string.format(
						"[PlotService] beforePlotRelease failed for UserId %d: %s",
						userId,
						tostring(hookErr)
					)
				)
			end
		end

		plotIdByUserId[userId] = nil

		if slot.claimTrove ~= nil then
			local troveToClean = slot.claimTrove
			slot.claimTrove = nil
			troveToClean:Clean()
		end

		slot.ownerUserId = nil
		slot.ownerName = nil
		slot.accessMode = "PUBLIC"

		if not isShuttingDown then
			syncWorldAndBroadcast(slot)
			drainWaitingQueue()
		end

		return true
	end

	function manager.setAccessMode(
		self: PlotManager,
		player: Player,
		mode: PlotTypes.PlotAccessMode
	): Types.Result<PlotTypes.PlotStateRecord, string>
		if isShuttingDown then
			return { ok = false, err = "server_shutting_down" }
		end
		if not PlotTypes.isValidAccessMode(mode) then
			return { ok = false, err = "invalid_access_mode" }
		end
		if not dataSvc.isLoaded(player) then
			return { ok = false, err = "profile_not_loaded" }
		end

		local ownedPlotId = plotIdByUserId[player.UserId]
		if ownedPlotId == nil then
			return { ok = false, err = "no_owned_plot" }
		end

		local slot = slotsById[ownedPlotId]
		if slot == nil or slot.ownerUserId ~= player.UserId then
			return { ok = false, err = "unauthorized_plot_modification" }
		end

		local mutateResult = dataSvc.mutate(player, function(draft: any)
			draft.plotPreferences.defaultAccessMode = mode
		end)
		if not mutateResult.ok then
			return { ok = false, err = mutateResult.err }
		end

		slot.accessMode = mode
		syncWorldAndBroadcast(slot)

		-- Pre-warm friendship cache outside Heartbeat when transitioning to FRIENDS_ONLY
		if mode == "FRIENDS_ONLY" then
			warmOwnerAgainstActivePlayers(player.UserId)
		end

		-- Immediately eject any visitors inside the plot who no longer qualify under the new mode
		if mode ~= "PUBLIC" then
			self:enforcePlotBoundaries()
		end

		local formattedMode = string.gsub(mode, "_", " ")
		notifyPlayer(
			player,
			"permission_updated",
			string.format("Plot access set to %s.", formattedMode)
		)

		return {
			ok = true,
			value = toStateRecord(slot),
		}
	end

	function manager.requestVisit(
		self: PlotManager,
		visitor: Player,
		destinationId: string
	): Types.Result<{ destinationId: string, label: string }, string>
		if isShuttingDown then
			return { ok = false, err = "server_shutting_down" }
		end
		if visitor.Parent ~= Players then
			return { ok = false, err = "player_not_in_server" }
		end

		if destinationId == PlotTypes.HUB_DESTINATION_ID then
			teleportCharacterTo(
				visitor.Character,
				CityWorldConfig.HUB_SPAWN_POSITION,
				CityWorldConfig.HUB_SPAWN_LOOK_TARGET
			)
			notifyPlayer(visitor, "travel", "Arrived at Downtown Hub Plaza.")
			return {
				ok = true,
				value = {
					destinationId = PlotTypes.HUB_DESTINATION_ID,
					label = "Downtown Hub Plaza",
				},
			}
		end

		local slot = slotsById[destinationId]
		if slot == nil then
			return { ok = false, err = "invalid_plot" }
		end

		if slot.ownerUserId == nil then
			return { ok = false, err = "plot_unclaimed" }
		end

		-- Perform async friendship resolution outside Heartbeat before cache-only gate
		if visitor.UserId ~= slot.ownerUserId and slot.accessMode == "FRIENDS_ONLY" then
			self:resolveFriendshipAsync(visitor, slot.ownerUserId)
			if isShuttingDown then
				return { ok = false, err = "server_shutting_down" }
			end
			if visitor.Parent ~= Players then
				return { ok = false, err = "player_not_in_server" }
			end
			if slot.ownerUserId == nil then
				return { ok = false, err = "plot_unclaimed" }
			end
		end

		local allowed, denyReason = self:canPlayerEnterPlot(visitor, destinationId)
		if not allowed then
			local reasonCode = denyReason or "access_denied"
			local humanMsg = if reasonCode == "friends_only"
				then string.format("Cannot visit %s: Friends Only.", slot.definition.label)
				else string.format("Cannot visit %s: Private plot.", slot.definition.label)
			notifyPlayer(visitor, "access_denied", humanMsg)
			return { ok = false, err = reasonCode }
		end

		teleportCharacterTo(
			visitor.Character,
			slot.definition.entrancePosition,
			slot.definition.entranceLookTarget
		)

		local visitLabel = if visitor.UserId == slot.ownerUserId
			then string.format("Teleported to your plot (%s).", slot.definition.label)
			else string.format(
				"Visiting %s's plot (%s).",
				tostring(slot.ownerName),
				slot.definition.label
			)
		notifyPlayer(visitor, "travel", visitLabel)

		return {
			ok = true,
			value = {
				destinationId = slot.definition.plotId,
				label = slot.definition.label,
			},
		}
	end

	function manager.onPlayerAdded(self: PlotManager, player: Player)
		if isShuttingDown or player.Parent ~= Players then
			return
		end
		-- Pre-warm friendship entries against any active FRIENDS_ONLY plot owners outside Heartbeat
		warmVisitorAgainstFriendsOnlyOwners(player)

		-- Safely skip plot assignment if DataService rejected or failed to load the player's profile
		if not dataSvc.isLoaded(player) then
			return
		end
		local claimRes = self:claimPlot(player, nil)
		if claimRes.ok then
			return
		end
		local errCode = tostring(claimRes.err)
		if
			errCode ~= "no_plots_available"
			and string.sub(errCode, 1, 19) ~= "persistence_failed:"
		then
			return
		end

		emitDiagnostic("plotDegradedArrivals")
		enqueueWaiting(player)
		if string.sub(errCode, 1, 19) == "persistence_failed:" then
			persistenceAttempts[player.UserId] = 1
		end
		local position = waitingPositionFor(player.UserId) or #waitingQueue
		if errCode == "no_plots_available" then
			notifyPlayer(
				player,
				"plot_waiting",
				string.format(
					"All %d city plots are occupied (queue #%d). Explore the Hub or visit public plots — yours is reserved automatically when one frees up.",
					PlotTypes.MAX_PLOTS,
					position
				)
			)
		else
			warn(
				string.format(
					"[PlotService] Arrival plot persistence delayed for UserId %d: %s",
					player.UserId,
					errCode
				)
			)
			notifyPlayer(
				player,
				"plot_waiting",
				"Plot assignment was briefly delayed while saving. Retrying automatically — your city data is safe."
			)
		end
		broadcastSnapshot()
		scheduleQueueRetry()
	end

	function manager.onPlayerRemoving(self: PlotManager, player: Player)
		cleanupFriendshipCacheForUser(player.UserId)
		self:releasePlotForUserId(player.UserId)
	end

	function manager.shutdown(self: PlotManager)
		if isShuttingDown then
			return
		end
		isShuttingDown = true
		lifecycleEpoch += 1
		table.clear(waitingQueue)
		table.clear(waitingSet)
		table.clear(persistenceAttempts)

		local activeUserIds: { number } = {}
		for userId in plotIdByUserId do
			table.insert(activeUserIds, userId)
		end
		for _, userId in activeUserIds do
			self:releasePlotForUserId(userId)
		end

		table.clear(friendshipCache)
		for key, lookup in inFlightFriendLookups do
			inFlightFriendLookups[key] = nil
			local waiters = table.clone(lookup.waiters)
			table.clear(lookup.waiters)
			for _, resumeWaiter in waiters do
				resumeWaiter(nil)
			end
		end

		managerTrove:Clean()
	end

	-- Automatically release plots if a ProfileStore session closes externally (`OnSessionEnd`)
	if dataSvc.ProfileReleasing ~= nil then
		managerTrove:Connect(dataSvc.ProfileReleasing, function(releasingPlayer: Player)
			manager:releasePlotForUserId(releasingPlayer.UserId)
		end)
	end

	-- Continuous server-side 3D boundary guard against walk-in / CFrame entry into restricted plots.
	-- Strictly synchronous & cache-only: never invokes or yields on async friendship APIs.
	managerTrove:Connect(RunService.Heartbeat, function()
		manager:enforcePlotBoundaries()
	end)

	return manager
end

-- Live singleton backing state for ServiceRegistry integration
local liveManager: PlotManager? = nil
local externalDirectoryCallback: DirectoryBroadcaster? = nil
local externalNotifyCallback: PlayerNotifier? = nil

function PlotService.configureHooks(
	onDirectoryChanged: DirectoryBroadcaster?,
	onNotifyPlayer: PlayerNotifier?
)
	externalDirectoryCallback = onDirectoryChanged
	externalNotifyCallback = onNotifyPlayer
end

function PlotService:Init()
	assert(liveManager == nil, "[PlotService] Already initialized")
	local created = PlotService.createManager({
		dataService = DataService,
		buildWorld = true,
		onDirectoryChanged = function(plots)
			PlotService.DirectoryChanged:Fire(plots)
			if externalDirectoryCallback ~= nil then
				externalDirectoryCallback(plots)
			end
		end,
		onNotifyPlayer = function(player, category, message)
			if externalNotifyCallback ~= nil then
				externalNotifyCallback(player, category, message)
			end
		end,
	})
	liveManager = created

	game:BindToClose(function()
		created:shutdown()
	end)
end

function PlotService:Start()
	-- Lifecycle callbacks dispatched deterministically by ServiceRegistry
end

function PlotService:OnPlayerAdded(player: Player)
	assert(liveManager ~= nil, "[PlotService] Not initialized")
	liveManager:onPlayerAdded(player)
end

function PlotService:OnPlayerRemoving(player: Player)
	if liveManager ~= nil then
		liveManager:onPlayerRemoving(player)
	end
end

function PlotService.getLiveManager(): PlotManager
	assert(liveManager ~= nil, "[PlotService] Live manager not initialized")
	return liveManager
end

function PlotService.quarantinePlot(plotId: string)
	if type(plotId) == "string" and #plotId > 0 then
		serverQuarantinedPlots[plotId] = true
	end
end

function PlotService.isPlotQuarantined(plotId: string): boolean
	return serverQuarantinedPlots[plotId] == true
end

return PlotService
