--!strict
--[[
	PlotController.luau — Client controller connecting validated ServerNet plot
	directory/notification events to the provisional Vide PlotHud interface.
	All ownership and visiting permission checks remain strictly server-authoritative.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local ClientNet = require(script.Parent.Parent.Net.ClientNet)
local PlotHud = require(script.Parent.Parent.UI.PlotHud)
local PlotTypes = require(Shared.Plots.PlotTypes)
local Theme = require(script.Parent.Parent.UI.Theme)
local Trove = require(Packages.Trove)

local Vide = Theme.Vide

local NOTIFICATION_DURATION_SECONDS = 4.0

local PlotController = {
	Name = "PlotController",
	Priority = 50,
}

local controllerTrove = Trove.new()
local plotsSource = Vide.source({} :: { PlotTypes.PlotStateRecord })
local assignedPlotIdSource = Vide.source(nil :: string?)
local arrivalSource = Vide.source({
	state = "LOADING",
	position = nil,
	count = 0,
} :: PlotHud.ArrivalViewState)
local directoryOpenSource = Vide.source(false)
local notificationSource = Vide.source({
	category = "info",
	message = "",
	visible = false,
} :: PlotHud.NotificationState)

local notificationToken = 0

local function pushNotification(category: string, message: string)
	notificationToken += 1
	local myToken = notificationToken
	notificationSource({
		category = category,
		message = message,
		visible = true,
	})
	task.delay(NOTIFICATION_DURATION_SECONDS, function()
		if notificationToken == myToken then
			notificationSource({
				category = category,
				message = message,
				visible = false,
			})
		end
	end)
end

local function applyDirectoryPayload(payload: any)
	if type(payload) ~= "table" then
		return
	end
	if type(payload.plots) == "table" then
		plotsSource(payload.plots)
	end
	if payload.assignedPlotId == nil or type(payload.assignedPlotId) == "string" then
		assignedPlotIdSource(payload.assignedPlotId)
	end
	local assigned = assignedPlotIdSource()
	local rawArrivalState: any = payload.arrivalState
	local nextArrivalState: PlotTypes.PlotArrivalState = "LOADING"
	if PlotTypes.isValidArrivalState(rawArrivalState) then
		nextArrivalState = rawArrivalState :: PlotTypes.PlotArrivalState
	elseif assigned ~= nil then
		nextArrivalState = "ASSIGNED"
	end
	local rawPosition: any = payload.waitingPosition
	local nextPosition: number? = nil
	if
		type(rawPosition) == "number"
		and rawPosition >= 1
		and rawPosition == math.floor(rawPosition)
	then
		nextPosition = rawPosition
	end
	local rawCount: any = payload.waitingCount
	local nextCount = 0
	if type(rawCount) == "number" and rawCount >= 0 and rawCount == math.floor(rawCount) then
		nextCount = rawCount
	end
	-- Single atomic table update avoids tearing between state, position and count.
	arrivalSource({
		state = nextArrivalState,
		position = nextPosition,
		count = nextCount,
	})
end

local function handleSelectAccessMode(mode: PlotTypes.PlotAccessMode)
	if assignedPlotIdSource() == nil or arrivalSource().state ~= "ASSIGNED" then
		pushNotification("info", "You do not have an assigned plot yet.")
		return
	end
	task.spawn(function()
		local rpcRes = ClientNet.invokeServer("SetPlotAccessMode", mode)
		if not rpcRes.ok then
			pushNotification(
				"error",
				"Unable to update permission (" .. tostring(rpcRes.err) .. ")."
			)
			return
		end
		local domainRes = rpcRes.value
		if type(domainRes) == "table" and domainRes.ok == false then
			pushNotification("error", "Permission change denied: " .. tostring(domainRes.err))
		end
	end)
end

local function handleRequestVisit(destinationId: string)
	task.spawn(function()
		local rpcRes = ClientNet.invokeServer("RequestVisitPlot", destinationId)
		if not rpcRes.ok then
			pushNotification("error", "Travel request throttled or unavailable.")
			return
		end
		local domainRes = rpcRes.value
		if type(domainRes) == "table" and domainRes.ok == false then
			local errCode = tostring(domainRes.err)
			if errCode == "plot_unclaimed" then
				pushNotification("info", "That plot is currently unclaimed.")
			elseif errCode == "friends_only" then
				pushNotification("access_denied", "Entry denied: Friends Only plot.")
			elseif errCode == "private_plot" then
				pushNotification("access_denied", "Entry denied: Private plot.")
			else
				pushNotification("access_denied", "Cannot visit plot (" .. errCode .. ").")
			end
		end
	end)
end

function PlotController:Init()
	controllerTrove:Add(ClientNet.onClientEvent("PlotDirectoryUpdated", function(payload: any)
		applyDirectoryPayload(payload)
	end))

	controllerTrove:Add(ClientNet.onClientEvent("ServerNotification", function(payload: any)
		if type(payload) == "table" and type(payload.message) == "string" then
			pushNotification(tostring(payload.category or "info"), payload.message)
		end
	end))
end

function PlotController:Start()
	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil then
		local playerGui = localPlayer:WaitForChild("PlayerGui", 15)
		if playerGui ~= nil then
			local unmount = PlotHud.mount(playerGui, {
				assignedPlotId = assignedPlotIdSource,
				arrival = function(): PlotHud.ArrivalViewState
					return arrivalSource()
				end,
				plots = plotsSource,
				directoryOpen = directoryOpenSource,
				notification = notificationSource,
				onSelectAccessMode = handleSelectAccessMode,
				onRequestVisit = handleRequestVisit,
				onToggleDirectory = function()
					directoryOpenSource(not directoryOpenSource())
				end,
			})
			controllerTrove:Add(unmount)
		end
	end

	task.spawn(function()
		local res = ClientNet.invokeServer("GetPlotDirectory")
		if res.ok and type(res.value) == "table" then
			applyDirectoryPayload(res.value)
		end
	end)
end

return PlotController
