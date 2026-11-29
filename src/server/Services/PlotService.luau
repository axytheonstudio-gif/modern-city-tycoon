--!strict
--[[
	PlotService.luau — Server-authoritative player plot allocation, lifecycle,
	visiting permissions (PUBLIC / FRIENDS_ONLY / PRIVATE), 3D boundary guard,
	and DataService persistence integration (Phase 1).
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
	onDirectoryChanged: DirectoryBroadcaster?,
	onNotifyPlayer: PlayerNotifier?,
}

type PlotSlot = {
	definition: CityWorldConfig.PlotDefinition,
	ownerUserId: number?,
	ownerName: string?,
	accessMode: PlotTypes.PlotAccessMode,
	claimTrove: any?,
}

export type PlotManager = {
	world: CityWorldBuilder.BuiltWorld?,
	PlotChanged: any,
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

local function defaultFriendshipChecker(visitor: Player, ownerUserId: number): boolean
	local ok, isFriend = pcall(function()
		return visitor:IsFriendsWith(ownerUserId)
	end)
	return ok and isFriend == true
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
	local shouldBuildWorld = if opts.buildWorld == nil then true else opts.buildWorld

	local managerTrove = Trove.new()
	local plotChangedSignal = Signal.new()
	local isShuttingDown = false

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
	local lastEjectionNoticeAt: { [number]: number } = {}

	local function getAllStatesInternal(): { PlotTypes.PlotStateRecord }
		local list: { PlotTypes.PlotStateRecord } = {}
		for _, slot in orderedSlots do
			table.insert(list, toStateRecord(slot))
		end
		return list
	end

	local function syncWorldAndBroadcast(slot: PlotSlot)
		if builtWorld ~= nil then
			builtWorld:updatePlotVisuals(slot.definition.plotId, slot.ownerName, slot.accessMode)
		end
		local snapshot = getAllStatesInternal()
		plotChangedSignal:Fire(snapshot)
		if opts.onDirectoryChanged ~= nil then
			opts.onDirectoryChanged(snapshot)
		end
	end

	local function notifyPlayer(player: Player, category: string, message: string)
		if opts.onNotifyPlayer ~= nil then
			opts.onNotifyPlayer(player, category, message)
		end
	end

	local manager = {} :: PlotManager
	manager.world = builtWorld
	manager.PlotChanged = plotChangedSignal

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
		return {
			plots = getAllStatesInternal(),
			assignedPlotId = plotIdByUserId[player.UserId],
		}
	end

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
			if checkFriends(visitor, slot.ownerUserId) then
				return true, nil
			end
			return false, "friends_only"
		end

		return false, "access_denied"
	end

	function manager.enforcePlotBoundaries(self: PlotManager): number
		if isShuttingDown then
			return 0
		end
		local ejectedCount = 0
		local now = os.clock()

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
		if plotIdByUserId[userId] ~= nil then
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
			if explicitSlot.ownerUserId ~= nil then
				return { ok = false, err = "plot_occupied" }
			end
			chosenSlot = explicitSlot
		else
			-- Honor saved preferred plot index when unoccupied; otherwise pick lowest free slot
			if savedPreferredIndex >= 1 then
				local prefSlot = orderedSlots[savedPreferredIndex]
				if prefSlot ~= nil and prefSlot.ownerUserId == nil then
					chosenSlot = prefSlot
				end
			end
			if chosenSlot == nil then
				for _, slot in orderedSlots do
					if slot.ownerUserId == nil then
						chosenSlot = slot
						break
					end
				end
			end
		end

		if chosenSlot == nil then
			return { ok = false, err = "no_plots_available" }
		end

		local claimTrove = managerTrove:Extend()
		chosenSlot.ownerUserId = userId
		chosenSlot.ownerName = player.Name
		chosenSlot.accessMode = savedAccessMode
		chosenSlot.claimTrove = claimTrove
		plotIdByUserId[userId] = chosenSlot.definition.plotId

		-- Persist preferred plot index non-destructively in player's ProfileStore session
		local assignedIndex = chosenSlot.definition.index
		dataSvc.mutate(player, function(draft: any)
			if type(draft.plotPreferences) == "table" then
				draft.plotPreferences.preferredPlotIndex = assignedIndex
				draft.plotPreferences.defaultAccessMode = savedAccessMode
			end
		end)

		syncWorldAndBroadcast(chosenSlot)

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

	function manager.releasePlotForUserId(_self: PlotManager, userId: number): boolean
		local plotId = plotIdByUserId[userId]
		lastEjectionNoticeAt[userId] = nil
		if plotId == nil then
			return false
		end

		plotIdByUserId[userId] = nil
		local slot = slotsById[plotId]
		if slot == nil then
			return false
		end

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

		-- Immediately eject any visitors inside the plot who no longer qualify under the new mode
		if mode ~= "PUBLIC" then
			self:enforcePlotBoundaries()
		end

		notifyPlayer(
			player,
			"permission_updated",
			string.format("Plot access set to %s.", string.gsub(mode, "_", " "))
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
		-- Safely skip plot assignment if DataService rejected or failed to load the player's profile
		if not dataSvc.isLoaded(player) then
			return
		end
		self:claimPlot(player, nil)
	end

	function manager.onPlayerRemoving(self: PlotManager, player: Player)
		self:releasePlotForUserId(player.UserId)
	end

	function manager.shutdown(self: PlotManager)
		if isShuttingDown then
			return
		end
		isShuttingDown = true

		local activeUserIds: { number } = {}
		for userId in plotIdByUserId do
			table.insert(activeUserIds, userId)
		end
		for _, userId in activeUserIds do
			self:releasePlotForUserId(userId)
		end

		managerTrove:Clean()
	end

	-- Automatically release plots if a ProfileStore session closes externally (`OnSessionEnd`)
	if dataSvc.ProfileReleasing ~= nil then
		managerTrove:Connect(dataSvc.ProfileReleasing, function(releasingPlayer: Player)
			manager:releasePlotForUserId(releasingPlayer.UserId)
		end)
	end

	-- Continuous server-side 3D boundary guard against walk-in / CFrame entry into restricted plots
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

return PlotService
