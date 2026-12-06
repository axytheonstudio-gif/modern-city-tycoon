--!strict
-- Local-only placement experience. All final decisions and model creation remain
-- on the server. Pointer projection uses plot coordinates rather than streamed parts.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local BuildingHud = require(script.Parent.Parent.UI.BuildingHud)
local BuildingInfo = require(Shared.Buildings.BuildingInfo)
local BuildingModels = require(Shared.Buildings.BuildingModels)
local Catalog = require(Shared.Buildings.BlueprintCatalog)
local CityWorldConfig = require(Shared.World.CityWorldConfig)
local ClientNet = require(script.Parent.Parent.Net.ClientNet)
local ClientProfileStore = require(script.Parent.Parent.Core.ClientProfileStore)
local Grid = require(Shared.Vendor.Paddock.Grid)
local MovePlan = require(Shared.Buildings.MovePlan)
local PlacementPlan = require(Shared.Buildings.PlacementPlan)
local ProgressionRules = require(Shared.Economy.ProgressionRules)

local BuildingController = { Name = "BuildingController", Priority = 40 }
local state: any = nil
local hud: any = nil
local selected: string? = nil
local ghost: Model? = nil
local rotation = 0
local targetX: number? = nil
local targetZ: number? = nil
local validTarget = false
local previewKey: string? = nil
local busy = false
local touchPoint: Vector2? = nil
local usingTouch = false
local pendingRemoval: number? = nil
local removalDeadline = 0
-- Phase 2.1: when set, the ghost represents an existing building being relocated.
local movingUid: number? = nil
-- Guards against a second undo/redo being sent while one is in flight.
local historyBusy = false

local function message(text: string)
	if hud ~= nil then
		hud:message(text)
	end
end

local function syncHudEconomy()
	if hud == nil then
		return
	end
	local econ = if state ~= nil then state.economy else nil
	if type(econ) ~= "table" or econ.enabled ~= true then
		hud:setEconomy(nil)
		return
	end
	local level = ClientProfileStore.level()
	hud:setEconomy({
		enabled = true,
		cash = ClientProfileStore.cash(),
		cityIncomePerMinute = econ.cityIncomePerMinute,
		maxCityIncome = econ.maxCityIncome,
		level = level,
		xp = ClientProfileStore.xp(),
		xpRequired = ProgressionRules.xpRequiredForLevel(level),
	})
end

local function setState(value: any)
	state = value
	previewKey = nil
	if hud ~= nil then
		hud:setState(value)
		syncHudEconomy()
	end
end

function BuildingController.domainErrorMessage(err: any): string
	if err == "insufficient_funds" then
		return "Not enough cash for this purchase."
	elseif err == "cash_limit_exceeded" then
		return "Your vault is at its cash limit. Spend cash before earning or claiming more."
	elseif err == "economy_unavailable" then
		return "City economy is not enabled on this server yet."
	end
	return tostring(err)
end

local function isCount(value: any): boolean
	return type(value) == "number" and value == value and value >= 0
end

-- Every successful mutation returns the authoritative history. Applying it straight
-- away keeps the HUD counts and the sequence used by the next undo/redo in step with
-- the server instead of waiting for a full refresh. This is display/request state
-- only: the server still decides what an undo targets and refuses stale sequences.
local function applyHistory(history: any): boolean
	if type(history) ~= "table" then
		return false
	end
	if not isCount(history.undo) or not isCount(history.redo) or not isCount(history.sequence) then
		return false
	end
	if state == nil then
		return false
	end
	state.history = {
		undo = history.undo,
		redo = history.redo,
		sequence = history.sequence,
	}
	if hud ~= nil then
		hud:setHistory(state.history)
	end
	return true
end

-- The sequence the server last reported; 0 means "no operation observed yet", which
-- the server answers with history_changed rather than a guess.
local function currentSequence(): number
	if state ~= nil and type(state.history) == "table" then
		local sequence = state.history.sequence
		if type(sequence) == "number" then
			return sequence
		end
	end
	return 0
end

local function hasHistory(field: string): boolean
	if state == nil or type(state.history) ~= "table" then
		return false
	end
	local count = state.history[field]
	return type(count) == "number" and count > 0
end

local function cancelPlacement()
	selected = nil
	movingUid = nil
	targetX, targetZ = nil, nil
	validTarget = false
	previewKey = nil
	if ghost ~= nil then
		ghost:Destroy()
		ghost = nil
	end
	if hud ~= nil then
		hud:setPlacement(false, nil)
	end
end

local function requestCancel()
	if busy then
		message("Please wait for the current request.")
		return
	end
	local wasMoving = movingUid ~= nil
	cancelPlacement()
	message(if wasMoving then "Move cancelled." else "Placement cancelled.")
end

-- Returns the domain payload, the error and the server-reported history. History is
-- carried on the domain envelope, not inside `value`, so it must be read here.
local function readDomain(response: any): (any?, string?, any, any)
	if not response.ok then
		return nil, tostring(response.err), nil, nil
	end
	local domain = response.value
	if type(domain) ~= "table" or not domain.ok then
		return nil,
			if type(domain) == "table" then tostring(domain.err) else "invalid_response",
			nil,
			nil
	end
	return domain.value, nil, domain.history, domain.cityIncomePerMinute
end

local function applyCommittedRate(rate: any)
	if state ~= nil and type(state.economy) == "table" and type(rate) == "number" then
		state.economy.cityIncomePerMinute = rate
	end
end

local function recoveryMessage(err: string?): string
	if err == "invalid_saved_layout" then
		return "Your saved city could not be validated. No buildings were removed; contact support."
	elseif err == "restore_cleanup_failed" then
		return "City recovery could not safely clean up this plot. Please contact support."
	elseif err == "restore_retry_exhausted" then
		return "City recovery limit reached. Please rejoin to try again or contact support."
	elseif err == "restore_failed" or err == "restore_retry_later" then
		return "City recovery temporarily failed. Wait a few seconds, then close and reopen Build to retry."
	elseif err == "busy" then
		return "City recovery is in progress. Close and reopen Build to check again."
	end
	return "Your plot is not ready (" .. tostring(err) .. "). Close and reopen Build to retry."
end

local function refresh(announce: boolean?)
	if busy then
		return
	end
	busy = true
	task.spawn(function()
		local value, err = readDomain(ClientNet.invokeServer("GetBuildingState"))
		busy = false
		if value == nil then
			setState(nil)
			message(recoveryMessage(err))
			return
		end
		setState(value)
		if announce then
			if type(value.economy) == "table" and value.economy.enabled == true then
				message("Select a blueprint. Purchases use your city cash.")
			else
				message("Select a blueprint. Building costs are disabled in this prototype.")
			end
		end
	end)
end

local function rotate(delta: number)
	if selected == nil or busy then
		return
	end
	local def = Catalog.get(selected)
	if def ~= nil and def.rotatable then
		rotation = (rotation + delta) % 4
		validTarget = false
		previewKey = nil
	end
end

local function confirm()
	if busy or selected == nil or state == nil then
		return
	end
	if not validTarget or targetX == nil or targetZ == nil then
		message("Choose a valid position inside your plot.")
		return
	end
	local id, x, z, r = selected, targetX, targetZ, rotation
	local moving = movingUid
	busy = true
	task.spawn(function()
		if moving ~= nil then
			local response = ClientNet.invokeServer("MoveBuilding", moving, x, z, r)
			busy = false
			local value, err, movedHistory, movedRate = readDomain(response)
			if value == nil then
				message("Move rejected: " .. BuildingController.domainErrorMessage(err))
				refresh()
				return
			end
			applyCommittedRate(movedRate)
			if state ~= nil then
				for index, piece in state.cityLayout.pieces do
					if piece.uid == moving then
						state.cityLayout.pieces[index] = value
						break
					end
				end
				setState(state)
			end
			applyHistory(movedHistory)
			cancelPlacement()
			message("Building moved.")
			return
		end
		local value, err, placedHistory, placedRate =
			readDomain(ClientNet.invokeServer("PlaceBuilding", id, x, z, r))
		busy = false
		if value == nil then
			message("Placement rejected: " .. BuildingController.domainErrorMessage(err))
			-- The server is authoritative. Re-read rather than trusting a stale preview.
			refresh()
			return
		end
		applyCommittedRate(placedRate)
		if state ~= nil then
			table.insert(state.cityLayout.pieces, value)
			state.cityLayout.nextUid = value.uid + 1
			setState(state)
		end
		applyHistory(placedHistory)
		cancelPlacement()
		message("Building placed. Your city will be saved with your profile session.")
	end)
end

local function remove(uid: number)
	if busy or state == nil then
		return
	end
	if pendingRemoval ~= uid or os.clock() > removalDeadline then
		pendingRemoval = uid
		removalDeadline = os.clock() + 5
		if state ~= nil and type(state.economy) == "table" and state.economy.enabled == true then
			message(
				"Tap REMOVE again within 5 seconds to confirm. Demolition refunds 50% (rounded down)."
			)
		else
			message("Tap REMOVE again within 5 seconds to confirm. No refund is configured.")
		end
		return
	end
	pendingRemoval = nil
	busy = true
	task.spawn(function()
		local response = ClientNet.invokeServer("RemoveBuilding", uid)
		busy = false
		if not response.ok or type(response.value) ~= "table" or not response.value.ok then
			local err = if not response.ok then response.err else response.value.err
			message("Removal rejected: " .. BuildingController.domainErrorMessage(err))
			refresh()
			return
		end
		local removedHistory = response.value.history
		applyCommittedRate(response.value.cityIncomePerMinute)
		if state ~= nil then
			for i, piece in state.cityLayout.pieces do
				if piece.uid == uid then
					table.remove(state.cityLayout.pieces, i)
					break
				end
			end
			setState(state)
		end
		applyHistory(removedHistory)
		if state ~= nil and type(state.economy) == "table" and state.economy.enabled == true then
			message("Building removed. Demolition refund credited to your vault.")
		else
			message("Building removed. No refund is configured.")
		end
	end)
end

-- Begin relocating an owned building. The ghost is built from the static catalogue
-- (never from client-supplied dimensions) and starts at the building's current cell.
local function beginMove(uid: number)
	if busy or state == nil then
		return
	end
	local info = BuildingInfo.find(state.cityLayout.pieces, uid, state.economy)
	if info == nil then
		message("That building is unavailable.")
		return
	end
	cancelPlacement()
	local ok, model = pcall(BuildingModels.create, info.id, true)
	if not ok then
		message("Preview unavailable.")
		return
	end
	selected = info.id
	movingUid = uid
	rotation = info.rotation
	model.Parent = Workspace
	ghost = model
	hud:setPlacement(true, "move")
	message("Move the preview, then confirm. Q/E rotates; Escape cancels.")
end

local function inspect(uid: number)
	if state == nil then
		return
	end
	local info = BuildingInfo.find(state.cityLayout.pieces, uid, state.economy)
	if info == nil then
		message("That building is unavailable.")
		return
	end
	hud:showInfo(info)
end

-- Opens the building card for whatever is under the cursor, if the player owns it
-- and no placement/move preview is active. Server records decide what is listed.
local function inspectAtPointer()
	if hud == nil or state == nil or selected ~= nil or busy then
		return
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	local pointer = if usingTouch then touchPoint else UserInputService:GetMouseLocation()
	if pointer == nil then
		return
	end
	local ray = camera:ScreenPointToRay(pointer.X, pointer.Y)
	if math.abs(ray.Direction.Y) < 0.00001 then
		return
	end
	local distance = (0.6 - ray.Origin.Y) / ray.Direction.Y
	if distance <= 0 or distance > 5000 then
		return
	end
	local worldX = ray.Origin.X + ray.Direction.X * distance
	local worldZ = ray.Origin.Z + ray.Direction.Z * distance
	local plot = CityWorldConfig.getPlotDefinition(state.plotId)
	if plot == nil then
		return
	end
	local cellX, cellZ =
		Grid.cellAt(worldX - plot.bounds.minX, worldZ - plot.bounds.minZ, plot.gridCellSize)
	for _, piece in state.cityLayout.pieces do
		local def = Catalog.get(piece.id)
		if def ~= nil then
			local fw, fd = Grid.footprint(def.width, def.depth, piece.r)
			if
				cellX >= piece.x
				and cellX < piece.x + fw
				and cellZ >= piece.z
				and cellZ < piece.z + fd
			then
				inspect(piece.uid)
				return
			end
		end
	end
end

-- The client only echoes the sequence it last observed; the server decides target.
local function historyAction(endpoint: string, label: string, field: string)
	if busy or state == nil or historyBusy then
		return
	end
	-- Nothing to undo/redo: say so instead of sending a request the server must reject.
	if not hasHistory(field) then
		message(string.format("%s is unavailable: nothing to %s.", label, string.lower(label)))
		return
	end
	historyBusy = true
	busy = true
	-- The latest server-reported sequence, so a press right after a mutation is not
	-- rejected as stale just because the catalogue has not been re-read yet.
	local sequence = currentSequence()
	task.spawn(function()
		local response = ClientNet.invokeServer(endpoint, sequence)
		busy = false
		historyBusy = false
		local value, err, history, historyRate = readDomain(response)
		if value == nil then
			message(label .. " rejected: " .. BuildingController.domainErrorMessage(err))
			refresh()
			return
		end
		-- The response names what changed; the authoritative layout is re-read after.
		local kind = if type(value) == "table" and type(value.kind) == "string"
			then value.kind
			else "action"
		applyCommittedRate(historyRate)
		applyHistory(history)
		message(string.format("%s applied to the last %s.", label, kind))
		refresh()
	end)
end

local function selectBlueprint(id: string)
	if busy or state == nil then
		return
	end
	local def = Catalog.get(id)
	if def == nil or not Catalog.isUnlocked(def, state.unlockedBlueprints) then
		return
	end
	cancelPlacement()
	local ok, model = pcall(BuildingModels.create, id, true)
	if not ok then
		message("Preview unavailable.")
		return
	end
	selected = id
	movingUid = nil
	rotation = 0
	model.Parent = Workspace
	ghost = model
	hud:setPlacement(true, nil)
	message("Move the preview. Q/E rotates; click to place, Escape cancels.")
end

local function updatePreview()
	local model, id = ghost, selected
	if model == nil or id == nil then
		validTarget = false
		previewKey = nil
		return
	end
	local camera = Workspace.CurrentCamera
	local function invalidate(reason: string)
		validTarget = false
		previewKey = nil
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") and part.Name ~= "Pivot" then
				part.Color = Color3.fromRGB(240, 94, 87)
			end
		end
		if hud ~= nil then
			hud:setValidity(false, reason)
		end
	end
	if state == nil or camera == nil then
		invalidate("Aim at your plot")
		return
	end
	local def = Catalog.get(id)
	local plot = CityWorldConfig.getPlotDefinition(state.plotId)
	if def == nil or plot == nil then
		cancelPlacement()
		message("Plot unavailable.")
		return
	end
	local pointer = if usingTouch then touchPoint else UserInputService:GetMouseLocation()
	if pointer == nil then
		invalidate("Tap the plot to position your building")
		return
	end
	local ray = camera:ScreenPointToRay(pointer.X, pointer.Y)
	if math.abs(ray.Direction.Y) < 0.00001 then
		invalidate("Aim at your plot")
		return
	end
	local distance = (0.6 - ray.Origin.Y) / ray.Direction.Y
	if distance <= 0 or distance > 5000 then
		invalidate("Aim at your plot")
		return
	end
	local worldX = ray.Origin.X + ray.Direction.X * distance
	local worldZ = ray.Origin.Z + ray.Direction.Z * distance
	local cellX, cellZ =
		Grid.cellAt(worldX - plot.bounds.minX, worldZ - plot.bounds.minZ, plot.gridCellSize)
	local fw, fd = Grid.footprint(def.width, def.depth, rotation)
	local x = math.clamp(cellX - math.floor(fw / 2), -24, 48)
	local z = math.clamp(cellZ - math.floor(fd / 2), -24, 48)
	targetX, targetZ = x, z
	local nextKey = string.format(
		"%s:%s:%d:%d:%d:%s:%s",
		state.plotId,
		id,
		x,
		z,
		rotation,
		tostring(busy),
		tostring(movingUid)
	)
	if previewKey == nextKey then
		return
	end
	previewKey = nextKey
	-- Relocation validates against the layout with the moving piece excluded, so a
	-- building can shift by one cell or rotate in place without colliding with itself.
	local record, why
	if movingUid ~= nil then
		record, why = MovePlan.plan({
			cityLayout = state.cityLayout,
			progression = { unlockedBlueprints = state.unlockedBlueprints },
		}, movingUid, x, z, rotation)
	else
		record, why = PlacementPlan.plan({
			cityLayout = state.cityLayout,
			progression = { unlockedBlueprints = state.unlockedBlueprints },
		}, id, x, z, rotation)
	end
	validTarget = record ~= nil and not busy
	model:PivotTo(BuildingModels.pivot(state.plotId, { id = id, x = x, z = z, r = rotation }))
	local tint = if validTarget then Color3.fromRGB(70, 230, 155) else Color3.fromRGB(240, 94, 87)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Name ~= "Pivot" then
			part.Color = tint
		end
	end
	local verb = if movingUid ~= nil then "move" else "place"
	hud:setValidity(
		validTarget,
		if validTarget
			then string.format("Ready to %s  ·  Q/E rotate  ·  Esc cancel", verb)
			else "Cannot " .. verb .. ": " .. tostring(why or "busy")
	)
end

function BuildingController:Init()
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.Touch then
			usingTouch = true
			touchPoint = Vector2.new(input.Position.X, input.Position.Y)
		elseif
			input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.MouseButton1
		then
			usingTouch = false
		end
		if selected == nil or UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		if input.KeyCode == Enum.KeyCode.Q then
			rotate(-1)
		elseif input.KeyCode == Enum.KeyCode.E then
			rotate(1)
		elseif
			input.KeyCode == Enum.KeyCode.Escape
			or input.UserInputType == Enum.UserInputType.MouseButton2
		then
			requestCancel()
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			updatePreview()
			confirm()
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.Touch then
			usingTouch = true
			touchPoint = Vector2.new(input.Position.X, input.Position.Y)
		elseif input.UserInputType == Enum.UserInputType.MouseMovement then
			usingTouch = false
		end
	end)
end

function BuildingController:Start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui", 15)
	if playerGui == nil then
		return
	end
	hud = BuildingHud.mount(playerGui, {
		onOpen = function()
			refresh(true)
		end,
		onSelect = selectBlueprint,
		onRemove = remove,
		onMove = beginMove,
		onInspect = inspect,
		onInspectAtPointer = inspectAtPointer,
		onUndo = function()
			historyAction("UndoBuildingAction", "Undo", "undo")
		end,
		onRedo = function()
			historyAction("RedoBuildingAction", "Redo", "redo")
		end,
		onRotate = rotate,
		onConfirm = function()
			updatePreview()
			confirm()
		end,
		onCancel = requestCancel,
	})
	ClientProfileStore.subscribe(function()
		syncHudEconomy()
	end)
	syncHudEconomy()
	local lastWidth, lastHeight = 0, 0
	RunService.RenderStepped:Connect(function()
		local camera = Workspace.CurrentCamera
		if camera ~= nil then
			local viewport = camera.ViewportSize
			if viewport.X ~= lastWidth or viewport.Y ~= lastHeight then
				lastWidth, lastHeight = viewport.X, viewport.Y
				hud:resize(viewport)
			end
		end
		updatePreview()
	end)
end

return BuildingController
