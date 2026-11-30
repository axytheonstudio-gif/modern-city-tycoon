--!strict
-- Native UI composes with the existing theme and stays independent of gameplay
-- authority. The catalogue panel closes during placement to leave the plot visible.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Catalog = require(ReplicatedStorage:WaitForChild("Shared").Buildings.BlueprintCatalog)
local Theme = require(script.Parent.Theme)
local palette = Theme.Palette

export type Callbacks = {
	onOpen: () -> (),
	onSelect: (string) -> (),
	onRemove: (number) -> (),
	onRotate: (number) -> (),
	onConfirm: () -> (),
	onCancel: () -> (),
}

local BuildingHud = {}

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

function BuildingHud.mount(playerGui: Instance, callbacks: Callbacks): any
	local gui = Instance.new("ScreenGui")
	gui.Name = "MCT_BuildingHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.Parent = playerGui

	local toggle = button(gui, "BUILD", UDim2.fromOffset(112, 48), UDim2.new(1, -124, 1, -64))
	toggle.BackgroundColor3 = palette.AccentGold
	toggle.TextColor3 = palette.SurfacePrimary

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
	local hud = {}
	local function redraw()
		for _, child in scroll:GetChildren() do
			if child:IsA("TextButton") then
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
			for _, piece in state.cityLayout.pieces do
				local pieceUid = piece.uid
				local def = Catalog.get(piece.id)
				local name = if def ~= nil then def.name else piece.id
				local card = button(
					scroll,
					string.format("%s  ·  #%d   —   REMOVE", name, piece.uid),
					UDim2.new(1, -8, 0, 54),
					UDim2.fromOffset(0, 0)
				)
				card.MouseButton1Click:Connect(function()
					callbacks.onRemove(pieceUid)
				end)
			end
		else
			for _, def in Catalog.list() do
				if def.category == currentCategory then
					local blueprintId = def.id
					local unlocked = state ~= nil
						and Catalog.isUnlocked(def, state.unlockedBlueprints)
					local text = string.format(
						"%s  ·  %d × %d cells\n%s\n%s",
						def.name,
						def.width,
						def.depth,
						def.description,
						if unlocked then "SELECT BLUEPRINT" else "LOCKED / LOADING"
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

	function hud.setState(_self: any, value: any)
		state = value
		redraw()
	end
	function hud.setPlacement(_self: any, active: boolean)
		toolbar.Visible = active
		toggle.Visible = not active
		if active then
			panel.Visible = false
		end
	end
	function hud.setValidity(_self: any, valid: boolean, message: string)
		hint.Text = message
		hint.TextColor3 = if valid then palette.AccentEmerald else palette.AccentDanger
		confirm.BackgroundColor3 = if valid then palette.AccentEmerald else palette.SurfaceElevated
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
		toast.Position = UDim2.new(0.5, 0, 0, 8)
	end
	function hud.destroy(_self: any)
		gui:Destroy()
	end
	redraw()
	return hud
end

return table.freeze(BuildingHud)
