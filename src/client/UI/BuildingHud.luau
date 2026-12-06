--!strict
-- Native UI composes with the existing theme and stays independent of gameplay
-- authority. The catalogue panel closes during placement to leave the plot visible.
-- Phase 2.1 adds a Building Information Panel, per-building MOVE controls and
-- bounded undo/redo affordances; every action here only requests server work.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local BuildingInfo = require(Shared.Buildings.BuildingInfo)
local Catalog = require(Shared.Buildings.BlueprintCatalog)
local Theme = require(script.Parent.Theme)
local palette = Theme.Palette

export type Callbacks = {
	onOpen: () -> (),
	onSelect: (string) -> (),
	onRemove: (number) -> (),
	onMove: (number) -> (),
	onInspect: (number) -> (),
	onInspectAtPointer: (() -> ())?,
	onRotate: (number) -> (),
	onConfirm: () -> (),
	onCancel: () -> (),
	onUndo: () -> (),
	onRedo: () -> (),
}

local BuildingHud = {}

-- Documented minimum touch target for interactive controls in this HUD.
BuildingHud.MIN_TOUCH_TARGET = 48

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function label(parent: Instance, text: string, size: UDim2, position: UDim2): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position
	l.Font = Enum.Font.GothamMedium
	l.TextColor3 = palette.TextPrimary
	l.TextSize = 14
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Text = text
	l.Parent = parent
	return l
end

local function button(parent: Instance, text: string, size: UDim2, position: UDim2): TextButton
	local b = Instance.new("TextButton")
	b.Name = string.sub((string.gsub(text, "[^%w]+", "_")), 1, 48)
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = palette.SurfaceElevated
	b.TextColor3 = palette.TextPrimary
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.TextSize = 13
	b.Text = text
	b.AutoButtonColor = true
	b.Parent = parent
	corner(b, 8)
	return b
end

-- Detail row: static caption on the left, value on the right.
local function detailRow(
	parent: Instance,
	caption: string,
	value: string,
	order: number
): (TextLabel, TextLabel)
	local row = Instance.new("Frame")
	row.Name = "Row_" .. string.gsub(caption, "%W", "")
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, -24, 0, 22)
	row.Position = UDim2.fromOffset(12, 0)
	row.LayoutOrder = order
	row.Parent = parent
	local key = label(row, caption, UDim2.fromScale(0.5, 1), UDim2.fromOffset(0, 0))
	key.TextColor3 = palette.TextMuted
	key.TextSize = 12
	local val = label(row, value, UDim2.fromScale(0.5, 1), UDim2.fromScale(0.5, 0))
	val.TextXAlignment = Enum.TextXAlignment.Right
	val.TextSize = 12
	return key, val
end

function BuildingHud.mount(playerGui: Instance, callbacks: Callbacks): any
	local gui = Instance.new("ScreenGui")
	gui.Name = "MCT_BuildingHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.Parent = playerGui

	local toggle = button(gui, "BUILD", UDim2.fromOffset(112, 48), UDim2.new(1, -124, 1, -64))
	toggle.BackgroundColor3 = palette.AccentGold
	toggle.TextColor3 = palette.SurfacePrimary

	-- Click-a-building inspection. Hidden whenever a placement/move preview is active
	-- so a click always means one thing at a time.
	local inspectToggle = button(gui, "ⓘ", UDim2.fromOffset(48, 48), UDim2.new(1, -124, 1, -120))
	inspectToggle.TextSize = 20

	-- Phase 3B economy readout: HIDDEN unless the server reports an active economy.
	local economyFrame = Instance.new("Frame")
	economyFrame.Name = "EconomyStatus"
	economyFrame.AnchorPoint = Vector2.new(1, 0)
	economyFrame.Position = UDim2.new(1, -12, 0, 12)
	economyFrame.Size = UDim2.fromOffset(252, 44)
	economyFrame.BackgroundColor3 = palette.SurfacePrimary
	economyFrame.BorderSizePixel = 0
	economyFrame.Visible = false
	economyFrame.Parent = gui
	corner(economyFrame, 10)
	local economyLabel = label(economyFrame, "", UDim2.new(1, -16, 1, 0), UDim2.fromOffset(8, 0))
	economyLabel.Name = "EconomyText"
	economyLabel.Font = Enum.Font.GothamBold
	economyLabel.TextSize = 12

	local panel = Instance.new("Frame")
	panel.Name = "Catalogue"
	panel.AnchorPoint = Vector2.new(1, 0.5)
	panel.Position = UDim2.new(1, -12, 0.5, 0)
	panel.BackgroundColor3 = palette.SurfacePrimary
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	corner(panel, 12)

	local title =
		label(panel, "BUILD YOUR CITY", UDim2.new(1, -100, 0, 32), UDim2.fromOffset(16, 10))
	title.Font = Enum.Font.GothamBold
	title.TextSize = 18
	local close = button(panel, "CLOSE", UDim2.fromOffset(72, 48), UDim2.new(1, -84, 0, 8))
	local subtitle = label(
		panel,
		"Costs disabled for this prototype",
		UDim2.new(1, -32, 0, 22),
		UDim2.fromOffset(16, 40)
	)
	subtitle.TextColor3 = palette.TextMuted
	subtitle.TextSize = 12

	local tabs = Instance.new("Frame")
	tabs.Name = "Categories"
	tabs.BackgroundTransparency = 1
	tabs.Position = UDim2.fromOffset(12, 70)
	tabs.Size = UDim2.new(1, -24, 0, 48)
	tabs.Parent = panel
	local categories = { "Homes", "Business", "Industry", "Decor", "My City" }
	local categoryKeys = { "Residential", "Commercial", "Industrial", "Decorations", "Placed" }
	local tabButtons: { TextButton } = {}
	for i, name in categories do
		local tab = button(tabs, name, UDim2.new(0.2, -3, 1, 0), UDim2.fromScale((i - 1) * 0.2, 0))
		tab.TextSize = 10
		table.insert(tabButtons, tab)
	end

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Blueprints"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Position = UDim2.fromOffset(12, 128)
	scroll.Size = UDim2.new(1, -24, 1, -174)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.ScrollBarThickness = 4
	scroll.Parent = panel
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = scroll
	local status = label(
		panel,
		"Select a blueprint to begin.",
		UDim2.new(1, -32, 0, 32),
		UDim2.new(0, 16, 1, -38)
	)
	status.TextColor3 = palette.TextMuted
	status.TextSize = 12
	status.TextWrapped = true

	-- History bar: bounded undo/redo. Disabled state is driven by server counts.
	local history = Instance.new("Frame")
	history.Name = "HistoryControls"
	history.BackgroundColor3 = palette.SurfacePrimary
	history.BorderSizePixel = 0
	history.Position = UDim2.new(0, 12, 1, -64)
	history.Size = UDim2.fromOffset(196, 48)
	history.Visible = false
	history.Parent = gui
	corner(history, 10)
	local undo = button(history, "UNDO", UDim2.new(0.5, -6, 1, -8), UDim2.fromOffset(4, 4))
	local redo = button(history, "REDO", UDim2.new(0.5, -6, 1, -8), UDim2.new(0.5, 2, 0, 4))
	undo.TextSize = 12
	redo.TextSize = 12

	local toolbar = Instance.new("Frame")
	toolbar.Name = "PlacementControls"
	toolbar.AnchorPoint = Vector2.new(0.5, 1)
	toolbar.Position = UDim2.new(0.5, 0, 1, -12)
	toolbar.BackgroundColor3 = palette.SurfacePrimary
	toolbar.BorderSizePixel = 0
	toolbar.Visible = false
	toolbar.Parent = gui
	corner(toolbar, 12)
	local hint =
		label(toolbar, "Aim at your plot", UDim2.new(1, -24, 0, 28), UDim2.fromOffset(12, 6))
	hint.TextXAlignment = Enum.TextXAlignment.Center
	hint.TextWrapped = true
	local left = button(toolbar, "Q  ↶", UDim2.new(0.19, -4, 0, 48), UDim2.new(0.01, 0, 0, 38))
	local right = button(toolbar, "E  ↷", UDim2.new(0.19, -4, 0, 48), UDim2.new(0.20, 0, 0, 38))
	local confirm = button(toolbar, "PLACE", UDim2.new(0.28, -4, 0, 48), UDim2.new(0.39, 0, 0, 38))
	confirm.BackgroundColor3 = palette.AccentEmerald
	local cancel = button(toolbar, "CANCEL", UDim2.new(0.31, -4, 0, 48), UDim2.new(0.68, 0, 0, 38))

	-- Building Information Panel: read-only facts derived by BuildingInfo.
	local infoPanel = Instance.new("Frame")
	infoPanel.Name = "BuildingInfo"
	infoPanel.AnchorPoint = Vector2.new(0.5, 0.5)
	infoPanel.Position = UDim2.fromScale(0.5, 0.5)
	infoPanel.BackgroundColor3 = palette.SurfacePrimary
	infoPanel.BorderSizePixel = 0
	infoPanel.Size = UDim2.fromOffset(320, 330)
	infoPanel.Visible = false
	infoPanel.Parent = gui
	corner(infoPanel, 12)

	local infoTitle = label(infoPanel, "", UDim2.new(1, -80, 0, 26), UDim2.fromOffset(16, 12))
	infoTitle.Font = Enum.Font.GothamBold
	infoTitle.TextSize = 17
	local infoClose = button(infoPanel, "✕", UDim2.fromOffset(36, 36), UDim2.new(1, -48, 0, 10))
	local infoCategory = label(infoPanel, "", UDim2.new(1, -32, 0, 18), UDim2.fromOffset(16, 38))
	infoCategory.TextColor3 = palette.AccentGold
	infoCategory.TextSize = 11
	local infoDescription = label(infoPanel, "", UDim2.new(1, -32, 0, 40), UDim2.fromOffset(16, 58))
	infoDescription.TextColor3 = palette.TextMuted
	infoDescription.TextSize = 12
	infoDescription.TextWrapped = true
	infoDescription.TextYAlignment = Enum.TextYAlignment.Top
	local infoRows = Instance.new("Frame")
	infoRows.Name = "Details"
	infoRows.BackgroundTransparency = 1
	infoRows.Position = UDim2.fromOffset(0, 104)
	infoRows.Size = UDim2.new(1, 0, 0, 132)
	infoRows.Parent = infoPanel
	local rowLayout = Instance.new("UIListLayout")
	rowLayout.Padding = UDim.new(0, 2)
	rowLayout.Parent = infoRows
	local _, footprintVal = detailRow(infoRows, "Footprint", "", 1)
	local _, heightVal = detailRow(infoRows, "Height", "", 2)
	local _, rotationVal = detailRow(infoRows, "Rotation", "", 3)
	local _, positionVal = detailRow(infoRows, "Position", "", 4)
	local _, tierVal = detailRow(infoRows, "Tier", "", 5)
	local _, costVal = detailRow(infoRows, "Cost", "", 6)

	local actionSize = UDim2.new(0.32, -6, 0, 48)
	local infoMove = button(infoPanel, "MOVE", actionSize, UDim2.new(0.02, 0, 1, -60))
	infoMove.BackgroundColor3 = palette.AccentGold
	infoMove.TextColor3 = palette.SurfacePrimary
	local infoRemove = button(infoPanel, "REMOVE", actionSize, UDim2.new(0.34, 0, 1, -60))
	infoRemove.BackgroundColor3 = palette.AccentDanger
	local infoDone = button(infoPanel, "DONE", actionSize, UDim2.new(0.66, 0, 1, -60))

	local toast = label(gui, "", UDim2.fromOffset(360, 40), UDim2.new(0.5, -180, 0, 8))
	toast.BackgroundColor3 = palette.SurfacePrimary
	toast.BackgroundTransparency = 0.1
	toast.TextXAlignment = Enum.TextXAlignment.Center
	toast.TextWrapped = true
	toast.Visible = false
	corner(toast, 8)

	local currentCategory = "Residential"
	local state: any = nil
	local toastToken = 0
	local historyCounts = { undo = 0, redo = 0, sequence = 0 }
	local inspectedUid: number? = nil
	-- Annotated so the helpers attached below stay callable from the callbacks.
	local hud: { [string]: any } = {}

	local function redrawHistory()
		undo.BackgroundColor3 = if historyCounts.undo > 0
			then palette.SurfaceElevated
			else palette.SurfacePrimary
		redo.BackgroundColor3 = if historyCounts.redo > 0
			then palette.SurfaceElevated
			else palette.SurfacePrimary
		undo.TextColor3 = if historyCounts.undo > 0 then palette.TextPrimary else palette.TextMuted
		redo.TextColor3 = if historyCounts.redo > 0 then palette.TextPrimary else palette.TextMuted
		-- An empty stack shows the count too, so "unavailable" is explicit rather than
		-- looking like a button that might work.
		undo.Text = string.format("UNDO (%d)", historyCounts.undo)
		redo.Text = string.format("REDO (%d)", historyCounts.redo)
	end

	-- Touch-target metrics for the owned-building card. 48 px is the documented
	-- minimum and these are the only per-building actions, so the card is sized from
	-- the control height rather than squeezing the controls into a fixed card.
	local CARD_PADDING = 10
	local CARD_TITLE_HEIGHT = 20
	local CARD_META_HEIGHT = 16
	local CARD_LABEL_GAP = 4 -- title -> meta
	local CARD_ACTION_GAP = 8 -- meta -> action row
	local ACTION_HEIGHT = BuildingHud.MIN_TOUCH_TARGET
	local ACTION_GAP = 4 -- horizontal gap between the three actions
	local CARD_HEIGHT = CARD_PADDING -- top padding
		+ CARD_TITLE_HEIGHT
		+ CARD_LABEL_GAP
		+ CARD_META_HEIGHT
		+ CARD_ACTION_GAP
		+ ACTION_HEIGHT
		+ CARD_PADDING -- bottom padding

	-- One card per owned building: name/uid plus MOVE, INFO and REMOVE actions.
	local function buildOwnedCard(info: BuildingInfo.Info, order: number)
		local card = Instance.new("Frame")
		card.Name = "Owned_" .. tostring(info.uid)
		card.BackgroundColor3 = palette.SurfaceElevated
		card.BorderSizePixel = 0
		card.Size = UDim2.new(1, -8, 0, CARD_HEIGHT)
		card.LayoutOrder = order
		card.Parent = scroll
		corner(card, 8)

		local cardTitle = label(
			card,
			string.format("%s  ·  #%d", info.name, info.uid),
			UDim2.new(1, -20, 0, CARD_TITLE_HEIGHT),
			UDim2.fromOffset(CARD_PADDING, CARD_PADDING)
		)
		cardTitle.TextSize = 13
		cardTitle.Font = Enum.Font.GothamBold

		local meta = label(
			card,
			string.format(
				"%s · %d × %d cells · %s · %s",
				info.category,
				info.width,
				info.depth,
				info.rotationLabel,
				info.positionLabel
			),
			UDim2.new(1, -20, 0, CARD_META_HEIGHT),
			UDim2.fromOffset(CARD_PADDING, CARD_PADDING + CARD_TITLE_HEIGHT + CARD_LABEL_GAP)
		)
		meta.TextColor3 = palette.TextMuted
		meta.TextSize = 10

		-- Three equal columns inside the card padding, separated by ACTION_GAP.
		local actionsY = CARD_HEIGHT - CARD_PADDING - ACTION_HEIGHT
		local uid = info.uid
		local moveBtn = button(
			card,
			"MOVE",
			UDim2.new(1 / 3, -ACTION_GAP, 0, ACTION_HEIGHT),
			UDim2.fromOffset(CARD_PADDING, actionsY)
		)
		moveBtn.TextSize = 12
		moveBtn.BackgroundColor3 = palette.AccentGold
		moveBtn.TextColor3 = palette.SurfacePrimary
		local infoBtn = button(
			card,
			"INFO",
			UDim2.new(1 / 3, -ACTION_GAP, 0, ACTION_HEIGHT),
			UDim2.new(1 / 3, ACTION_GAP / 2, 0, actionsY)
		)
		infoBtn.TextSize = 12
		local removeBtn = button(
			card,
			"REMOVE",
			UDim2.new(1 / 3, -ACTION_GAP, 0, ACTION_HEIGHT),
			UDim2.new(2 / 3, ACTION_GAP, 0, actionsY)
		)
		removeBtn.TextSize = 12
		removeBtn.BackgroundColor3 = palette.AccentDanger

		moveBtn.MouseButton1Click:Connect(function()
			callbacks.onMove(uid)
		end)
		infoBtn.MouseButton1Click:Connect(function()
			callbacks.onInspect(uid)
		end)
		removeBtn.MouseButton1Click:Connect(function()
			callbacks.onRemove(uid)
		end)
		return card
	end

	local function redraw()
		for _, child in scroll:GetChildren() do
			if child:IsA("TextButton") or child:IsA("Frame") then
				child:Destroy()
			end
		end
		for i, tab in tabButtons do
			tab.BackgroundColor3 = if categoryKeys[i] == currentCategory
				then palette.AccentGold
				else palette.SurfaceElevated
			tab.TextColor3 = if categoryKeys[i] == currentCategory
				then palette.SurfacePrimary
				else palette.TextPrimary
		end
		if currentCategory == "Placed" then
			if state == nil then
				return
			end
			local owned = BuildingInfo.list(state.cityLayout.pieces, state.economy)
			if #owned == 0 then
				local empty = label(
					scroll,
					"Nothing built yet. Pick a blueprint from a category tab.",
					UDim2.new(1, -8, 0, 48),
					UDim2.fromOffset(0, 0)
				)
				empty.TextColor3 = palette.TextMuted
				empty.TextSize = 12
				empty.TextWrapped = true
				return
			end
			for index, info in owned do
				buildOwnedCard(info, index)
			end
		else
			for _, def in Catalog.list() do
				if def.category == currentCategory then
					local blueprintId = def.id
					local unlocked = state ~= nil
						and Catalog.isUnlocked(def, state.unlockedBlueprints)
					local actionLine = if unlocked then "SELECT BLUEPRINT" else "LOCKED / LOADING"
					local econ = if state ~= nil then state.economy else nil
					if type(econ) == "table" and econ.enabled == true then
						local price = if type(econ.prices) == "table"
							then econ.prices[def.id]
							else nil
						local income = if type(econ.incomes) == "table"
							then econ.incomes[def.id]
							else nil
						if type(price) == "number" then
							actionLine = string.format(
								"$%d  ·  +$%d/min  ·  %s",
								price,
								if type(income) == "number" then income else 0,
								actionLine
							)
						end
					end
					local text = string.format(
						"%s  ·  %d × %d cells\n%s\n%s",
						def.name,
						def.width,
						def.depth,
						def.description,
						actionLine
					)
					local card =
						button(scroll, text, UDim2.new(1, -8, 0, 90), UDim2.fromOffset(0, 0))
					card.TextWrapped = true
					card.TextSize = 13
					card.TextColor3 = if unlocked then palette.TextPrimary else palette.TextMuted
					card.MouseButton1Click:Connect(function()
						if unlocked then
							callbacks.onSelect(blueprintId)
						end
					end)
				end
			end
		end
	end
	for i, tab in tabButtons do
		local category = categoryKeys[i]
		tab.MouseButton1Click:Connect(function()
			currentCategory = category
			redraw()
		end)
	end
	toggle.MouseButton1Click:Connect(function()
		panel.Visible = not panel.Visible
		if panel.Visible then
			callbacks.onOpen()
		end
	end)
	close.MouseButton1Click:Connect(function()
		panel.Visible = false
	end)
	left.MouseButton1Click:Connect(function()
		callbacks.onRotate(-1)
	end)
	right.MouseButton1Click:Connect(function()
		callbacks.onRotate(1)
	end)
	confirm.MouseButton1Click:Connect(callbacks.onConfirm)
	cancel.MouseButton1Click:Connect(callbacks.onCancel)
	inspectToggle.MouseButton1Click:Connect(function()
		if callbacks.onInspectAtPointer ~= nil then
			callbacks.onInspectAtPointer()
		else
			callbacks.onOpen()
		end
	end)
	-- An empty stack explains itself instead of sending a request the server refuses.
	undo.MouseButton1Click:Connect(function()
		if historyCounts.undo <= 0 then
			hud:message("Nothing to undo yet.")
			return
		end
		callbacks.onUndo()
	end)
	redo.MouseButton1Click:Connect(function()
		if historyCounts.redo <= 0 then
			hud:message("Nothing to redo yet.")
			return
		end
		callbacks.onRedo()
	end)
	infoClose.MouseButton1Click:Connect(function()
		inspectedUid = nil
		infoPanel.Visible = false
	end)
	infoDone.MouseButton1Click:Connect(function()
		inspectedUid = nil
		infoPanel.Visible = false
	end)
	infoMove.MouseButton1Click:Connect(function()
		if inspectedUid ~= nil then
			callbacks.onMove(inspectedUid)
		end
	end)
	infoRemove.MouseButton1Click:Connect(function()
		if inspectedUid ~= nil then
			callbacks.onRemove(inspectedUid)
		end
	end)

	function hud.setEconomy(_self: any, info: any)
		if type(info) ~= "table" or info.enabled ~= true then
			economyFrame.Visible = false
			subtitle.Text = "Costs disabled for this prototype"
		else
			local cash = if type(info.cash) == "number" then info.cash else 0
			local rate = if type(info.cityIncomePerMinute) == "number"
				then info.cityIncomePerMinute
				else 0
			local cap = if type(info.maxCityIncome) == "number" then info.maxCityIncome else 1500
			local lvl = if type(info.level) == "number" then info.level else 1
			local xp = if type(info.xp) == "number" then info.xp else 0
			local req = if type(info.xpRequired) == "number" then info.xpRequired else 100
			local capTag = if rate >= cap then " (CAP)" else ""
			local cashStr =
				tostring(cash):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
			economyLabel.Text = string.format(
				"$%s  ·  +$%d/min%s\nLv %d  ·  %d / %d XP",
				cashStr,
				rate,
				capTag,
				lvl,
				xp,
				req
			)
			economyFrame.Visible = true
			subtitle.Text = "Cash purchases · 50% floor demolition refund"
		end
		if toast ~= nil then
			toast.Position = UDim2.new(0.5, 0, 0, if economyFrame.Visible then 64 else 8)
		end
	end
	function hud.isEconomyVisible(_self: any): boolean
		return economyFrame.Visible
	end
	function hud.getEconomyText(_self: any): string
		return economyLabel.Text
	end
	function hud.setState(_self: any, value: any)
		state = value
		if value ~= nil and type(value.history) == "table" then
			historyCounts = {
				undo = value.history.undo or 0,
				redo = value.history.redo or 0,
				sequence = value.history.sequence or 0,
			}
		end
		redrawHistory()
		-- Keep an open info panel in sync when the layout changed underneath it.
		if inspectedUid ~= nil then
			if value == nil then
				inspectedUid = nil
				infoPanel.Visible = false
			else
				local refreshed =
					BuildingInfo.find(value.cityLayout.pieces, inspectedUid, value.economy)
				if refreshed == nil then
					inspectedUid = nil
					infoPanel.Visible = false
				else
					hud.showInfo(hud, refreshed)
				end
			end
		end
		redraw()
	end
	function hud.setHistory(_self: any, counts: any)
		if type(counts) ~= "table" then
			return
		end
		historyCounts = {
			undo = counts.undo or 0,
			redo = counts.redo or 0,
			sequence = counts.sequence or 0,
		}
		redrawHistory()
	end
	function hud.getSequence(_self: any): number
		return historyCounts.sequence
	end
	function hud.setPlacement(_self: any, active: boolean, mode: string?)
		toolbar.Visible = active
		toggle.Visible = not active
		inspectToggle.Visible = not active
		history.Visible = not active and state ~= nil
		confirm.Text = if mode == "move" then "MOVE" else "PLACE"
		if active then
			panel.Visible = false
		end
	end
	function hud.setValidity(_self: any, valid: boolean, message: string)
		hint.Text = message
		hint.TextColor3 = if valid then palette.AccentEmerald else palette.AccentDanger
		confirm.BackgroundColor3 = if valid then palette.AccentEmerald else palette.SurfaceElevated
	end
	function hud.showInfo(_self: any, info: BuildingInfo.Info)
		inspectedUid = info.uid
		infoTitle.Text = info.name
		infoCategory.Text = string.upper(info.category)
		infoDescription.Text = info.description
		footprintVal.Text = string.format("%d × %d cells", info.width, info.depth)
		heightVal.Text = string.format("%d studs", info.height)
		rotationVal.Text = info.rotationLabel
		positionVal.Text = info.positionLabel
		tierVal.Text = info.tierLabel
		costVal.Text = info.costLabel
		infoPanel.Visible = true
	end
	function hud.hideInfo(_self: any)
		inspectedUid = nil
		infoPanel.Visible = false
	end
	function hud.isInfoVisible(_self: any): boolean
		return infoPanel.Visible
	end
	function hud.message(_self: any, message: string)
		status.Text = message
		toastToken += 1
		local token = toastToken
		toast.Text = message
		toast.Visible = true
		task.delay(4, function()
			if toastToken == token then
				toast.Visible = false
			end
		end)
	end
	function hud.resize(_self: any, viewport: Vector2)
		local width = math.max(220, math.min(380, viewport.X - 24))
		local height = math.max(200, math.min(520, viewport.Y - 24))
		panel.Size = UDim2.fromOffset(width, height)
		toolbar.Size = UDim2.fromOffset(math.max(220, math.min(440, viewport.X - 24)), 94)
		toast.Size = UDim2.fromOffset(math.max(220, math.min(360, viewport.X - 24)), 40)
		toast.AnchorPoint = Vector2.new(0.5, 0)
		toast.Position = UDim2.new(0.5, 0, 0, if economyFrame.Visible then 64 else 8)
		local infoWidth = math.max(260, math.min(340, viewport.X - 32))
		local infoHeight = math.max(280, math.min(340, viewport.Y - 32))
		infoPanel.Size = UDim2.fromOffset(infoWidth, infoHeight)
	end
	function hud.destroy(_self: any)
		gui:Destroy()
	end
	redraw()
	redrawHistory()
	return hud
end

return table.freeze(BuildingHud)
