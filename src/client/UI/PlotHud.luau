--!strict
--[[
	PlotHud.luau — Provisional Vide reactive UI for Phase 1 Downtown Hub & Plots.
	Provides cross-platform (PC, Mobile, Tablet) responsive controls with >= 48px
	touch targets for:
	  - Assigned plot & owner summary
	  - Live plot access status badge
	  - Plot permission selector (PUBLIC / FRIENDS_ONLY / PRIVATE)
	  - 8-plot directory & Visit / Hub travel interactions
	  - Basic server & action notifications
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlotTypes = require(Shared.Plots.PlotTypes)
local Theme = require(script.Parent.Theme)

local Vide = Theme.Vide
local rawCreate = Vide.create :: any

export type NotificationState = {
	category: string,
	message: string,
	visible: boolean,
}

export type HudModel = {
	assignedPlotId: () -> string?,
	arrivalState: (() -> PlotTypes.PlotArrivalState)?,
	waitingPosition: (() -> number?)?,
	waitingCount: (() -> number)?,
	plots: () -> { PlotTypes.PlotStateRecord },
	directoryOpen: () -> boolean,
	notification: () -> NotificationState,
	onSelectAccessMode: (mode: PlotTypes.PlotAccessMode) -> (),
	onRequestVisit: (destinationId: string) -> (),
	onToggleDirectory: () -> (),
}

local COLOR_FRIENDS = Color3.fromRGB(52, 152, 219)
local COLOR_MUTED_BTN = Color3.fromRGB(40, 48, 66)

local function el(className: string, props: { [any]: any }): any
	return rawCreate(className)(props)
end

local function formatAccessMode(mode: PlotTypes.PlotAccessMode): string
	if mode == "FRIENDS_ONLY" then
		return "FRIENDS ONLY"
	end
	return mode
end

local function colorForAccessMode(mode: PlotTypes.PlotAccessMode): Color3
	if mode == "PUBLIC" then
		return Theme.Palette.AccentEmerald
	elseif mode == "FRIENDS_ONLY" then
		return COLOR_FRIENDS
	end
	return Theme.Palette.AccentDanger
end

local function findPlotRecord(
	list: { PlotTypes.PlotStateRecord },
	plotId: string?
): PlotTypes.PlotStateRecord?
	if plotId == nil then
		return nil
	end
	for _, rec in list do
		if rec.plotId == plotId then
			return rec
		end
	end
	return nil
end

local PlotHud = {}

function PlotHud.mount(targetParent: Instance, model: HudModel): () -> ()
	local readArrivalState: () -> PlotTypes.PlotArrivalState = model.arrivalState
		or function()
			return if model.assignedPlotId() ~= nil then "ASSIGNED" else "LOADING"
		end
	local readWaitingPosition: () -> number? = model.waitingPosition or function()
		return nil
	end
	local readWaitingCount: () -> number = model.waitingCount or function()
		return 0
	end
	return Vide.mount(function()
		local screenGui = el("ScreenGui", {
			Name = "MCT_PlotHud",
			ResetOnSpawn = false,
			IgnoreGuiInset = false,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			Parent = targetParent,
		})

		-- 1. Top-Center Notification Banner
		local toastBanner = el("Frame", {
			Name = "NotificationBanner",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 12),
			Size = UDim2.new(0.9, 0, 0, 48),
			BackgroundColor3 = Theme.Palette.SurfaceElevated,
			BorderSizePixel = 0,
			Visible = function()
				return model.notification().visible
			end,
			Parent = screenGui,
		})
		el("UISizeConstraint", {
			MaxSize = Vector2.new(520, 64),
			MinSize = Vector2.new(240, 48),
			Parent = toastBanner,
		})
		el("UICorner", {
			CornerRadius = UDim.new(0, Theme.CornerRadiusPx),
			Parent = toastBanner,
		})
		el("UIStroke", {
			Thickness = 2,
			Color = function()
				local cat = model.notification().category
				if cat == "access_denied" or cat == "error" then
					return Theme.Palette.AccentDanger
				elseif cat == "travel" or cat == "plot_assigned" then
					return Theme.Palette.AccentEmerald
				end
				return Theme.Palette.AccentGold
			end,
			Parent = toastBanner,
		})
		el("TextLabel", {
			Name = "NotificationText",
			Size = UDim2.new(1, -24, 1, -8),
			Position = UDim2.fromOffset(12, 4),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamMedium,
			TextSize = 15,
			TextWrapped = true,
			TextColor3 = Theme.Palette.TextPrimary,
			Text = function()
				return model.notification().message
			end,
			Parent = toastBanner,
		})

		-- 2. Player's Own Plot Status & Permission Card (Responsive Left Dock)
		local statusCard = el("Frame", {
			Name = "MyPlotCard",
			AnchorPoint = Vector2.new(0, 0),
			Position = UDim2.fromOffset(14, 14),
			Size = UDim2.new(0.42, 0, 0, 224),
			BackgroundColor3 = Theme.Palette.SurfacePrimary,
			BackgroundTransparency = 0.06,
			BorderSizePixel = 0,
			Parent = screenGui,
		})
		el("UISizeConstraint", {
			MaxSize = Vector2.new(360, 240),
			MinSize = Vector2.new(276, 220),
			Parent = statusCard,
		})
		el("UICorner", {
			CornerRadius = UDim.new(0, Theme.CornerRadiusPx),
			Parent = statusCard,
		})
		el("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
			Parent = statusCard,
		})

		-- Assigned plot header
		el("TextLabel", {
			Name = "AssignedPlotTitle",
			Size = UDim2.new(0.64, 0, 0, 24),
			Position = UDim2.fromOffset(0, 0),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextColor3 = Theme.Palette.AccentGold,
			Text = function()
				local myRec = findPlotRecord(model.plots(), model.assignedPlotId())
				if myRec == nil then
					if readArrivalState() == "WAITING_FOR_PLOT" then
						return "City Plot Queue"
					end
					return "No Plot Assigned"
				end
				return myRec.label
			end,
			Parent = statusCard,
		})

		-- Access status pill
		local accessBadge = el("Frame", {
			Name = "AccessStatusBadge",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromOffset(108, 24),
			BackgroundColor3 = function()
				local myRec = findPlotRecord(model.plots(), model.assignedPlotId())
				if myRec == nil then
					if readArrivalState() == "WAITING_FOR_PLOT" then
						return Theme.Palette.AccentGold
					end
					return COLOR_MUTED_BTN
				end
				return colorForAccessMode(myRec.accessMode)
			end,
			BorderSizePixel = 0,
			Parent = statusCard,
		})
		el("UICorner", {
			CornerRadius = UDim.new(0, 6),
			Parent = accessBadge,
		})
		el("TextLabel", {
			Name = "AccessBadgeText",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Theme.Palette.SurfacePrimary,
			Text = function()
				local myRec = findPlotRecord(model.plots(), model.assignedPlotId())
				if myRec == nil then
					local state = readArrivalState()
					if state == "WAITING_FOR_PLOT" then
						return "WAITING"
					elseif state == "PROFILE_UNAVAILABLE" then
						return "SAVE OFFLINE"
					end
					return "UNASSIGNED"
				end
				return formatAccessMode(myRec.accessMode)
			end,
			Parent = accessBadge,
		})

		-- Owner name line
		el("TextLabel", {
			Name = "PlotOwnerLabel",
			Size = UDim2.new(1, 0, 0, 20),
			Position = UDim2.fromOffset(0, 28),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Palette.TextMuted,
			Text = function()
				local myRec = findPlotRecord(model.plots(), model.assignedPlotId())
				if myRec == nil or myRec.ownerName == nil then
					if readArrivalState() == "WAITING_FOR_PLOT" then
						local pos = readWaitingPosition()
						local total = readWaitingCount()
						if pos ~= nil and total > 0 then
							return string.format("Queue position #%d of %d", pos, total)
						end
						return "Queued for next available plot"
					end
					return "Owner: Waiting for server..."
				end
				return "Owner: " .. myRec.ownerName
			end,
			Parent = statusCard,
		})

		-- Section label: Visiting Permissions
		el("TextLabel", {
			Name = "PermissionSectionLabel",
			Size = UDim2.new(1, 0, 0, 18),
			Position = UDim2.fromOffset(0, 56),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Palette.TextPrimary,
			Text = "VISITING PERMISSION",
			Visible = function()
				return findPlotRecord(model.plots(), model.assignedPlotId()) ~= nil
			end,
			Parent = statusCard,
		})

		-- Non-blocking degraded-arrival explanation (occupies the permission row's slot).
		el("TextLabel", {
			Name = "WaitingInfoLabel",
			Size = UDim2.new(1, 0, 0, 72),
			Position = UDim2.fromOffset(0, 54),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Theme.Palette.TextPrimary,
			Text = "All city plots are full. Your saved city will auto-assign when a plot opens. Visit public plots or the Hub in the meantime.",
			Visible = function()
				return findPlotRecord(model.plots(), model.assignedPlotId()) == nil
					and readArrivalState() == "WAITING_FOR_PLOT"
			end,
			Parent = statusCard,
		})

		-- Permission selector row (3 buttons, >= 48px touch target height)
		local permRow = el("Frame", {
			Name = "PermissionSelectorRow",
			Position = UDim2.fromOffset(0, 78),
			Size = UDim2.new(1, 0, 0, Theme.MinTouchTargetPx),
			BackgroundTransparency = 1,
			Visible = function()
				return findPlotRecord(model.plots(), model.assignedPlotId()) ~= nil
			end,
			Parent = statusCard,
		})
		el("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Left,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = permRow,
		})

		local permModes: { { mode: PlotTypes.PlotAccessMode, caption: string, order: number } } = {
			{ mode = "PUBLIC", caption = "Public", order = 1 },
			{ mode = "FRIENDS_ONLY", caption = "Friends", order = 2 },
			{ mode = "PRIVATE", caption = "Private", order = 3 },
		}

		for _, item in permModes do
			local btn = el("TextButton", {
				Name = "PermBtn_" .. item.mode,
				LayoutOrder = item.order,
				Size = UDim2.new(0.333, -4, 0, Theme.MinTouchTargetPx),
				AutoButtonColor = true,
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				Text = item.caption,
				BackgroundColor3 = function()
					local myRec = findPlotRecord(model.plots(), model.assignedPlotId())
					if myRec ~= nil and myRec.accessMode == item.mode then
						return colorForAccessMode(item.mode)
					end
					return COLOR_MUTED_BTN
				end,
				TextColor3 = function()
					local myRec = findPlotRecord(model.plots(), model.assignedPlotId())
					if myRec ~= nil and myRec.accessMode == item.mode then
						return Theme.Palette.SurfacePrimary
					end
					return Theme.Palette.TextPrimary
				end,
				Activated = function()
					if findPlotRecord(model.plots(), model.assignedPlotId()) ~= nil then
						model.onSelectAccessMode(item.mode)
					end
				end,
				Parent = permRow,
			})
			el("UICorner", {
				CornerRadius = UDim.new(0, 8),
				Parent = btn,
			})
		end

		-- Quick Travel & Directory Toggle Row (>= 48px touch target height)
		local navRow = el("Frame", {
			Name = "QuickActionsRow",
			Position = UDim2.fromOffset(0, 140),
			Size = UDim2.new(1, 0, 0, Theme.MinTouchTargetPx),
			BackgroundTransparency = 1,
			Parent = statusCard,
		})
		el("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = navRow,
		})

		local myPlotBtn = el("TextButton", {
			Name = "GoMyPlotButton",
			LayoutOrder = 1,
			Size = UDim2.new(0.333, -4, 0, Theme.MinTouchTargetPx),
			BackgroundColor3 = Theme.Palette.SurfaceElevated,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = Theme.Palette.TextPrimary,
			TextTransparency = function()
				return if model.assignedPlotId() ~= nil then 0 else 0.5
			end,
			AutoButtonColor = function()
				return model.assignedPlotId() ~= nil
			end,
			Text = "My Plot",
			Activated = function()
				local myId = model.assignedPlotId()
				if myId ~= nil then
					model.onRequestVisit(myId)
				end
			end,
			Parent = navRow,
		})
		el("UICorner", { CornerRadius = UDim.new(0, 8), Parent = myPlotBtn })

		local hubBtn = el("TextButton", {
			Name = "GoHubButton",
			LayoutOrder = 2,
			Size = UDim2.new(0.333, -4, 0, Theme.MinTouchTargetPx),
			BackgroundColor3 = Theme.Palette.SurfaceElevated,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = Theme.Palette.TextPrimary,
			Text = "Hub",
			Activated = function()
				model.onRequestVisit(PlotTypes.HUB_DESTINATION_ID)
			end,
			Parent = navRow,
		})
		el("UICorner", { CornerRadius = UDim.new(0, 8), Parent = hubBtn })

		local dirBtn = el("TextButton", {
			Name = "ToggleDirectoryButton",
			LayoutOrder = 3,
			Size = UDim2.new(0.333, -4, 0, Theme.MinTouchTargetPx),
			BackgroundColor3 = Theme.Palette.AccentGold,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = Theme.Palette.SurfacePrimary,
			Text = function()
				return if model.directoryOpen() then "Close" else "Visit (8)"
			end,
			Activated = function()
				model.onToggleDirectory()
			end,
			Parent = navRow,
		})
		el("UICorner", { CornerRadius = UDim.new(0, 8), Parent = dirBtn })

		-- 3. Eight-Plot City Directory & Visit Drawer
		local directoryDrawer = el("Frame", {
			Name = "CityPlotDirectoryDrawer",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14, 0, 14),
			Size = UDim2.fromScale(0.45, 0.72),
			BackgroundColor3 = Theme.Palette.SurfacePrimary,
			BackgroundTransparency = 0.04,
			BorderSizePixel = 0,
			Visible = function()
				return model.directoryOpen()
			end,
			Parent = screenGui,
		})
		el("UISizeConstraint", {
			MaxSize = Vector2.new(400, 520),
			MinSize = Vector2.new(280, 280),
			Parent = directoryDrawer,
		})
		el("UICorner", {
			CornerRadius = UDim.new(0, Theme.CornerRadiusPx),
			Parent = directoryDrawer,
		})
		el("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
			Parent = directoryDrawer,
		})

		el("TextLabel", {
			Name = "DirectoryHeader",
			Size = UDim2.new(1, 0, 0, 26),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Palette.AccentGold,
			Text = "CITY PLOTS DIRECTORY (8)",
			Parent = directoryDrawer,
		})

		local listScroll = el("ScrollingFrame", {
			Name = "PlotsScrollingList",
			Position = UDim2.fromOffset(0, 34),
			Size = UDim2.new(1, 0, 1, -34),
			CanvasSize = UDim2.fromOffset(0, 8 * 62),
			ScrollBarThickness = 6,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Parent = directoryDrawer,
		})
		el("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = listScroll,
		})

		-- Pre-build all 8 static plot rows bound reactively to `model.plots()`
		for slotIdx = 1, PlotTypes.MAX_PLOTS do
			local slotPlotId = string.format("plot_%d", slotIdx)
			local row = el("Frame", {
				Name = string.format("PlotRow_%d", slotIdx),
				LayoutOrder = slotIdx,
				Size = UDim2.new(1, -8, 0, 56),
				BackgroundColor3 = Theme.Palette.SurfaceElevated,
				BorderSizePixel = 0,
				Parent = listScroll,
			})
			el("UICorner", { CornerRadius = UDim.new(0, 8), Parent = row })

			el("TextLabel", {
				Name = "RowPlotName",
				Position = UDim2.fromOffset(10, 6),
				Size = UDim2.new(1, -108, 0, 20),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextColor3 = Theme.Palette.TextPrimary,
				Text = function()
					local rec = findPlotRecord(model.plots(), slotPlotId)
					return if rec ~= nil then rec.label else string.format("Plot %d", slotIdx)
				end,
				Parent = row,
			})

			el("TextLabel", {
				Name = "RowOwnerAndStatus",
				Position = UDim2.fromOffset(10, 28),
				Size = UDim2.new(1, -108, 0, 20),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamMedium,
				TextSize = 12,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextColor3 = function()
					local rec = findPlotRecord(model.plots(), slotPlotId)
					if rec == nil or rec.ownerUserId == nil then
						return Theme.Palette.TextMuted
					end
					return colorForAccessMode(rec.accessMode)
				end,
				Text = function()
					local rec = findPlotRecord(model.plots(), slotPlotId)
					if rec == nil or rec.ownerName == nil then
						return "Unclaimed  •  Open Lot"
					end
					return string.format(
						"%s  •  %s",
						rec.ownerName,
						formatAccessMode(rec.accessMode)
					)
				end,
				Parent = row,
			})

			local visitBtn = el("TextButton", {
				Name = "VisitPlotButton",
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -6, 0.5, 0),
				Size = UDim2.fromOffset(84, Theme.MinTouchTargetPx),
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				BackgroundColor3 = function()
					local rec = findPlotRecord(model.plots(), slotPlotId)
					if rec == nil or rec.ownerUserId == nil then
						return COLOR_MUTED_BTN
					end
					return Theme.Palette.AccentEmerald
				end,
				TextColor3 = function()
					local rec = findPlotRecord(model.plots(), slotPlotId)
					if rec == nil or rec.ownerUserId == nil then
						return Theme.Palette.TextMuted
					end
					return Theme.Palette.SurfacePrimary
				end,
				Text = function()
					local rec = findPlotRecord(model.plots(), slotPlotId)
					if rec == nil or rec.ownerUserId == nil then
						return "Empty"
					end
					if model.assignedPlotId() == slotPlotId then
						return "Home"
					end
					return "Visit"
				end,
				Activated = function()
					model.onRequestVisit(slotPlotId)
				end,
				Parent = row,
			})
			el("UICorner", { CornerRadius = UDim.new(0, 8), Parent = visitBtn })
		end

		return screenGui
	end)
end

return table.freeze(PlotHud)
