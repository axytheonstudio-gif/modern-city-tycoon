--!nonstrict
--[[
	harness.luau — Headless Rojo DataModel mount & spec assertion harness.
	Mounts real production Luau source files into a deterministic DataModel tree so
	automated specs exercise the actual `src/` and `Packages/` modules (including
	ProfileStore, DataService, ServerNet, and VehiclePhysicsGuard) in CLI/CI.
]]

local Harness = {}

export type CompileFn = (source: string, chunkName: string, env: { [string]: any }) -> () -> any

local CLASS_HIERARCHY: { [string]: { [string]: boolean } } = {
	Part = { Part = true, BasePart = true, PVInstance = true, Instance = true },
	MeshPart = { MeshPart = true, BasePart = true, PVInstance = true, Instance = true },
	SpawnLocation = {
		SpawnLocation = true,
		Part = true,
		BasePart = true,
		PVInstance = true,
		Instance = true,
	},
	VehicleSeat = {
		VehicleSeat = true,
		Seat = true,
		BasePart = true,
		PVInstance = true,
		Instance = true,
	},
	Model = { Model = true, PVInstance = true, Instance = true },
	Humanoid = { Humanoid = true, Instance = true },
	Weld = { Weld = true, JointInstance = true, Instance = true },
	Folder = { Folder = true, Instance = true },
	RemoteEvent = { RemoteEvent = true, Instance = true },
	RemoteFunction = { RemoteFunction = true, Instance = true },
	Player = { Player = true, Instance = true },
	ModuleScript = { ModuleScript = true, LuaSourceContainer = true, Instance = true },
	ScreenGui = { ScreenGui = true, LayerCollector = true, GuiBase2d = true, Instance = true },
	SurfaceGui = { SurfaceGui = true, LayerCollector = true, GuiBase2d = true, Instance = true },
	Frame = { Frame = true, GuiObject = true, GuiBase2d = true, Instance = true },
	ScrollingFrame = { ScrollingFrame = true, GuiObject = true, GuiBase2d = true, Instance = true },
	TextLabel = {
		TextLabel = true,
		GuiLabel = true,
		GuiObject = true,
		GuiBase2d = true,
		Instance = true,
	},
	TextButton = {
		TextButton = true,
		GuiButton = true,
		GuiObject = true,
		GuiBase2d = true,
		Instance = true,
	},
	UICorner = { UICorner = true, UIComponent = true, UIBase = true, Instance = true },
	UIPadding = { UIPadding = true, UIComponent = true, UIBase = true, Instance = true },
	UIListLayout = {
		UIListLayout = true,
		UIGridStyleLayout = true,
		UILayout = true,
		UIComponent = true,
		Instance = true,
	},
	UIStroke = { UIStroke = true, UIComponent = true, UIBase = true, Instance = true },
	UISizeConstraint = {
		UISizeConstraint = true,
		UIConstraint = true,
		UIComponent = true,
		Instance = true,
	},
	PointLight = { PointLight = true, Light = true, Instance = true },
}

local function makeVector2(x: number?, y: number?)
	return table.freeze({
		X = x or 0,
		Y = y or 0,
		__robloxType = "Vector2",
	})
end

local Vector2Global = table.freeze({
	new = makeVector2,
	zero = makeVector2(0, 0),
	one = makeVector2(1, 1),
})

local function makeVector3(x: number?, y: number?, z: number?)
	return table.freeze({
		X = x or 0,
		Y = y or 0,
		Z = z or 0,
		__robloxType = "Vector3",
	})
end

local Vector3Global = table.freeze({
	new = makeVector3,
	zero = makeVector3(0, 0, 0),
	one = makeVector3(1, 1, 1),
})

local function vecCross(a: any, b: any)
	return makeVector3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end

local function vecMagnitude(v: any): number
	return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
end

local cframeMeta = {}
local function makeCFrameWithBasis(
	pos: any,
	rightVec: any,
	upVec: any,
	lookVec: any,
	lookAtTarget: any?
)
	return setmetatable({
		X = pos.X,
		Y = pos.Y,
		Z = pos.Z,
		Position = pos,
		RightVector = rightVec,
		UpVector = upVec,
		LookVector = lookVec,
		LookAtTarget = lookAtTarget,
		__robloxType = "CFrame",
	}, cframeMeta)
end

local function makeCFrame(xOrVec: any?, y: number?, z: number?)
	local px = 0
	local py = 0
	local pz = 0
	if type(xOrVec) == "table" and rawget(xOrVec, "__robloxType") == "Vector3" then
		px = xOrVec.X
		py = xOrVec.Y
		pz = xOrVec.Z
	else
		px = (xOrVec :: number?) or 0
		py = y or 0
		pz = z or 0
	end
	local pos = makeVector3(px, py, pz)
	return makeCFrameWithBasis(
		pos,
		makeVector3(1, 0, 0),
		makeVector3(0, 1, 0),
		makeVector3(0, 0, -1),
		nil
	)
end

cframeMeta.__mul = function(lhs: any, rhs: any)
	if type(rhs) == "table" and rawget(rhs, "__robloxType") == "CFrame" then
		local r = lhs.RightVector
		local u = lhs.UpVector
		local bk = makeVector3(-lhs.LookVector.X, -lhs.LookVector.Y, -lhs.LookVector.Z)
		local wx = lhs.X + r.X * rhs.X + u.X * rhs.Y + bk.X * rhs.Z
		local wy = lhs.Y + r.Y * rhs.X + u.Y * rhs.Y + bk.Y * rhs.Z
		local wz = lhs.Z + r.Z * rhs.X + u.Z * rhs.Y + bk.Z * rhs.Z
		local function rotate(v: any)
			return makeVector3(
				r.X * v.X + u.X * v.Y + bk.X * v.Z,
				r.Y * v.X + u.Y * v.Y + bk.Y * v.Z,
				r.Z * v.X + u.Z * v.Y + bk.Z * v.Z
			)
		end
		return makeCFrameWithBasis(
			makeVector3(wx, wy, wz),
			rotate(rhs.RightVector),
			rotate(rhs.UpVector),
			rotate(rhs.LookVector),
			nil
		)
	end
	return lhs
end

local CFrameGlobal = table.freeze({
	new = makeCFrame,
	Angles = function(x: number, y: number, z: number)
		assert(x == 0 and z == 0, "headless CFrame.Angles supports yaw only")
		local c, s = math.cos(y), math.sin(y)
		return makeCFrameWithBasis(
			makeVector3(0, 0, 0),
			makeVector3(c, 0, -s),
			makeVector3(0, 1, 0),
			makeVector3(-s, 0, -c),
			nil
		)
	end,
	lookAt = function(atPos: any, lookAtPos: any, upAxis: any?)
		assert(
			type(atPos) == "table" and rawget(atPos, "__robloxType") == "Vector3",
			"CFrame.lookAt arg #1 (at) must be a Vector3"
		)
		assert(
			type(lookAtPos) == "table" and rawget(lookAtPos, "__robloxType") == "Vector3",
			"CFrame.lookAt arg #2 (lookAt) must be a Vector3"
		)
		local refUp = if upAxis ~= nil then upAxis else makeVector3(0, 1, 0)
		assert(
			type(refUp) == "table" and rawget(refUp, "__robloxType") == "Vector3",
			"CFrame.lookAt arg #3 (up) must be a Vector3"
		)

		local dx = lookAtPos.X - atPos.X
		local dy = lookAtPos.Y - atPos.Y
		local dz = lookAtPos.Z - atPos.Z
		local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
		assert(
			dist > 1e-6,
			string.format(
				"CFrame.lookAt received coincident origin and lookAt target (%f, %f, %f)",
				atPos.X,
				atPos.Y,
				atPos.Z
			)
		)

		local lookVec = makeVector3(dx / dist, dy / dist, dz / dist)
		local rawRight = vecCross(lookVec, refUp)
		local rightMag = vecMagnitude(rawRight)
		local rightVec = if rightMag > 1e-6
			then makeVector3(rawRight.X / rightMag, rawRight.Y / rightMag, rawRight.Z / rightMag)
			else makeVector3(1, 0, 0)
		local rawUp = vecCross(rightVec, lookVec)
		local upMag = vecMagnitude(rawUp)
		local upVec = if upMag > 1e-6
			then makeVector3(rawUp.X / upMag, rawUp.Y / upMag, rawUp.Z / upMag)
			else makeVector3(0, 1, 0)

		return makeCFrameWithBasis(
			makeVector3(atPos.X, atPos.Y, atPos.Z),
			rightVec,
			upVec,
			lookVec,
			makeVector3(lookAtPos.X, lookAtPos.Y, lookAtPos.Z)
		)
	end,
	identity = makeCFrame(0, 0, 0),
})

local Color3Global = table.freeze({
	fromRGB = function(r: number, g: number, b: number)
		return table.freeze({
			R = r / 255,
			G = g / 255,
			B = b / 255,
			__robloxType = "Color3",
		})
	end,
	new = function(r: number, g: number, b: number)
		return table.freeze({
			R = r,
			G = g,
			B = b,
			__robloxType = "Color3",
		})
	end,
})

local function makeUDim(scale: number?, offset: number?)
	return table.freeze({
		Scale = scale or 0,
		Offset = offset or 0,
		__robloxType = "UDim",
	})
end

local UDimGlobal = table.freeze({
	new = makeUDim,
})

local function makeUDim2(xs: number?, xo: number?, ys: number?, yo: number?)
	return table.freeze({
		X = makeUDim(xs, xo),
		Y = makeUDim(ys, yo),
		__robloxType = "UDim2",
	})
end

local UDim2Global = table.freeze({
	new = makeUDim2,
	fromScale = function(xs: number, ys: number)
		return makeUDim2(xs, 0, ys, 0)
	end,
	fromOffset = function(xo: number, yo: number)
		return makeUDim2(0, xo, 0, yo)
	end,
})

local enumCache: { [string]: any } = {}
local EnumGlobal = setmetatable({}, {
	__index = function(_self, enumName: string)
		local enumObj = enumCache[enumName]
		if enumObj == nil then
			local items: { [string]: any } = {}
			enumObj = setmetatable({}, {
				__index = function(_eSelf, itemName: string)
					local item = items[itemName]
					if item == nil then
						item = table.freeze({
							Name = itemName,
							EnumType = enumObj,
							__robloxType = "EnumItem",
						})
						items[itemName] = item
					end
					return item
				end,
			})
			enumCache[enumName] = enumObj
		end
		return enumObj
	end,
})

local function makeRng()
	local rng = {}
	function rng:NextInteger(minVal: number, maxVal: number): number
		return math.random(minVal, maxVal)
	end
	function rng:NextNumber(minVal: number?, maxVal: number?): number
		local r = math.random()
		if minVal ~= nil and maxVal ~= nil then
			return minVal + r * (maxVal - minVal)
		end
		return r
	end
	return rng
end

local function makeSignalStub()
	local entries: { { fn: (...any) -> (), connected: boolean, once: boolean } } = {}
	local sig = {
		__robloxType = "RBXScriptSignal",
	}

	function sig:Connect(fn: (...any) -> ())
		local record = { fn = fn, connected = true, once = false }
		table.insert(entries, record)
		return {
			Connected = true,
			Disconnect = function(conn)
				conn.Connected = false
				record.connected = false
			end,
		}
	end

	function sig:Once(fn: (...any) -> ())
		local record = { fn = fn, connected = true, once = true }
		table.insert(entries, record)
		return {
			Connected = true,
			Disconnect = function(conn)
				conn.Connected = false
				record.connected = false
			end,
		}
	end

	function sig:Fire(...: any)
		local snapshot = table.clone(entries)
		for _, rec in snapshot do
			if rec.connected then
				if rec.once then
					rec.connected = false
				end
				rec.fn(...)
			end
		end
	end

	return sig
end

local function deepCopy(val: any): any
	if type(val) ~= "table" then
		return val
	end
	if rawget(val, "__robloxType") ~= nil then
		return val
	end
	local out = {}
	for k, v in pairs(val) do
		out[k] = deepCopy(v)
	end
	return out
end

function Harness.createEnvironment(files: { [string]: string }, compileFn: CompileFn)
	local virtualClock = 100.0
	local virtualTime = 1700000000

	local osProxy = setmetatable({
		clock = function(): number
			return virtualClock
		end,
		time = function(tbl: any?): number
			if tbl ~= nil then
				return os.time(tbl)
			end
			return math.floor(virtualTime)
		end,
	}, { __index = os })

	local nativeTypeof = typeof or type
	local function customTypeof(val: any): string
		if type(val) == "table" then
			local tag = rawget(val, "__robloxType")
			if type(tag) == "string" then
				return tag
			end
		end
		return nativeTypeof(val)
	end

	local nodeMeta = {}

	local function fireAncestryChangedRecursive(node: any, changedChild: any, newParent: any)
		local props = rawget(node, "__props")
		if props and props.AncestryChanged then
			props.AncestryChanged:Fire(changedChild, newParent)
		end
		local children = rawget(node, "__children")
		if children then
			for _, child in children do
				fireAncestryChangedRecursive(child, changedChild, newParent)
			end
		end
	end

	nodeMeta.__index = function(self, key)
		local props = rawget(self, "__props")
		if props and props[key] ~= nil then
			return props[key]
		end
		local children = rawget(self, "__children")
		if children and children[key] ~= nil then
			return children[key]
		end
		return rawget(nodeMeta, key)
	end

	nodeMeta.__newindex = function(self, key, value)
		local props = rawget(self, "__props")
		if key == "Parent" then
			local oldParent = props.Parent
			if oldParent == value then
				return
			end
			if oldParent ~= nil then
				local oldChildren = rawget(oldParent, "__children")
				if oldChildren and oldChildren[props.Name] == self then
					oldChildren[props.Name] = nil
				end
			end
			props.Parent = value
			if value ~= nil then
				local newChildren = rawget(value, "__children")
				if newChildren then
					newChildren[props.Name] = self
				end
			end
			local propSignals = rawget(self, "__propSignals")
			if propSignals and propSignals.Parent then
				propSignals.Parent:Fire()
			end
			fireAncestryChangedRecursive(self, self, value)
			return
		elseif key == "Name" then
			local oldName = props.Name
			local parent = props.Parent
			if parent ~= nil then
				local pChildren = rawget(parent, "__children")
				if pChildren and pChildren[oldName] == self then
					pChildren[oldName] = nil
				end
				if pChildren then
					pChildren[value] = self
				end
			end
			props.Name = value
			return
		end

		local prev = props[key]
		props[key] = value
		if key == "Position" and customTypeof(value) == "Vector3" then
			props.CFrame = makeCFrame(value.X, value.Y, value.Z)
		elseif key == "CFrame" and customTypeof(value) == "CFrame" then
			props.Position = value.Position
		end
		if prev ~= value then
			local propSignals = rawget(self, "__propSignals")
			if propSignals and propSignals[key] then
				propSignals[key]:Fire()
			end
		end
	end

	local function createNode(name: string, className: string, parent: any?, sourcePath: string?)
		local props: { [string]: any } = {
			Name = name,
			ClassName = className,
			Parent = parent,
			AncestryChanged = makeSignalStub(),
		}

		local node = setmetatable({
			__robloxType = "Instance",
			__props = props,
			__children = {},
			__propSignals = {},
			__sourcePath = sourcePath,
		}, nodeMeta)

		if parent ~= nil then
			rawget(parent, "__children")[name] = node
		end

		if CLASS_HIERARCHY[className] and CLASS_HIERARCHY[className].BasePart then
			props.Anchored = false
			props.Position = Vector3Global.new(0, 5, 0)
			props.CFrame = CFrameGlobal.new(0, 5, 0)
			props.AssemblyLinearVelocity = Vector3Global.zero
			props.AssemblyAngularVelocity = Vector3Global.zero
			props.CollisionGroup = "Default"
			props.__networkOwner = "auto"
			function props.SetNetworkOwner(selfPart: any, owner: any)
				assert(not selfPart.Anchored, "Cannot SetNetworkOwner on Anchored BasePart")
				rawget(selfPart, "__props").__networkOwner = owner
			end
			function props.GetNetworkOwner(selfPart: any): any
				local rawOwner = rawget(selfPart, "__props").__networkOwner
				if rawOwner == "auto" then
					return nil
				end
				return rawOwner
			end
			function props.GetNetworkOwnershipAuto(selfPart: any): boolean
				return rawget(selfPart, "__props").__networkOwner == "auto"
			end
		end

		if className == "VehicleSeat" then
			props.Occupant = nil
		elseif className == "Humanoid" then
			props.Health = 100
			props.Sit = false
		elseif className == "Model" then
			props.PrimaryPart = nil
			props.__pivot = CFrameGlobal.new(0, 5, 0)
			function props.GetPivot(selfModel: any)
				local pp = selfModel.PrimaryPart
				if pp ~= nil then
					return pp.CFrame
				end
				return rawget(selfModel, "__props").__pivot
			end
			function props.PivotTo(selfModel: any, targetCFrame: any)
				rawget(selfModel, "__props").__pivot = targetCFrame
				local pp = selfModel.PrimaryPart
				if pp ~= nil then
					pp.CFrame = targetCFrame
				end
			end
		elseif className == "RemoteEvent" then
			props.OnServerEvent = makeSignalStub()
			props.OnClientEvent = makeSignalStub()
			props.__clientDeliveries = {}
			function props.FireClient(selfRemote: any, player: any, ...: any)
				table.insert(rawget(selfRemote, "__props").__clientDeliveries, {
					target = player,
					args = table.pack(...),
				})
				selfRemote.OnClientEvent:Fire(...)
			end
			function props.FireAllClients(selfRemote: any, ...: any)
				table.insert(rawget(selfRemote, "__props").__clientDeliveries, {
					target = "ALL",
					args = table.pack(...),
				})
				selfRemote.OnClientEvent:Fire(...)
			end
			function props.SimulateClientFire(selfRemote: any, player: any, ...: any)
				selfRemote.OnServerEvent:Fire(player, ...)
			end
		elseif className == "TextButton" then
			props.Activated = makeSignalStub()
			props.MouseButton1Click = makeSignalStub()
		elseif className == "RemoteFunction" then
			props.OnServerInvoke = nil
			function props.SimulateClientInvoke(selfRemoteFn: any, player: any, ...: any): any
				local cb = selfRemoteFn.OnServerInvoke
				assert(type(cb) == "function", "OnServerInvoke not bound on " .. selfRemoteFn.Name)
				return cb(player, ...)
			end
		end

		return node
	end

	function nodeMeta:FindFirstChild(name: string)
		return rawget(self, "__children")[name]
	end

	function nodeMeta:WaitForChild(name: string, _timeout: number?)
		local found = rawget(self, "__children")[name]
		assert(
			found ~= nil,
			string.format("WaitForChild failed: '%s' missing on '%s'", name, self.Name)
		)
		return found
	end

	function nodeMeta:GetChildren()
		local out = {}
		for _, child in rawget(self, "__children") do
			table.insert(out, child)
		end
		return out
	end

	function nodeMeta:GetDescendants()
		local out = {}
		local function walk(curr)
			for _, child in rawget(curr, "__children") do
				table.insert(out, child)
				walk(child)
			end
		end
		walk(self)
		return out
	end

	function nodeMeta:IsA(className: string): boolean
		local myClass = self.ClassName
		if myClass == className or className == "Instance" then
			return true
		end
		local map = CLASS_HIERARCHY[myClass]
		return map ~= nil and map[className] == true
	end

	function nodeMeta:IsDescendantOf(ancestor: any): boolean
		local curr = self.Parent
		while curr ~= nil do
			if curr == ancestor then
				return true
			end
			curr = curr.Parent
		end
		return false
	end

	function nodeMeta:GetPropertyChangedSignal(propName: string)
		local propSignals = rawget(self, "__propSignals")
		if propSignals[propName] == nil then
			propSignals[propName] = makeSignalStub()
		end
		return propSignals[propName]
	end

	function nodeMeta:Destroy()
		self.Parent = nil
		for _, child in self:GetChildren() do
			child:Destroy()
		end
	end

	local InstanceGlobal = table.freeze({
		new = function(className: string, parent: any?): any
			if className == "DataStoreOptions" then
				return {
					__robloxType = "Instance",
					ClassName = "DataStoreOptions",
					ExperimentalFeatures = {},
					SetExperimentalFeatures = function(selfOpt: any, features: { [string]: any })
						selfOpt.ExperimentalFeatures = table.clone(features)
					end,
					Destroy = function() end,
				}
			end
			return createNode(className, className, parent, nil)
		end,
	})

	local gameRoot = createNode("Game", "DataModel", nil, nil)
	local gameProps = rawget(gameRoot, "__props")
	gameProps.PlaceId = 9001001
	gameProps.JobId = "job-primary-server-01"

	local bindToCloseCallbacks: { () -> () } = {}
	function gameProps.BindToClose(_selfGame: any, fn: () -> ())
		table.insert(bindToCloseCallbacks, fn)
	end

	local workspaceNode = createNode("Workspace", "Workspace", gameRoot, nil)

	-- Backing storage for in-memory DataStoreService & MessagingService
	local dataStores: { [string]: { [string]: any } } = {}
	local messagingTopics: { [string]: { { connected: boolean, fn: (message: any) -> () } } } = {}
	local guidCounter = 0

	local collisionGroups: { [string]: boolean } = { Default = true }
	local collisionMatrix: { [string]: boolean } = {}

	local services: { [string]: any } = {
		Workspace = workspaceNode,
		ReplicatedStorage = createNode("ReplicatedStorage", "ReplicatedStorage", gameRoot, nil),
		ServerScriptService = createNode(
			"ServerScriptService",
			"ServerScriptService",
			gameRoot,
			nil
		),
		StarterPlayer = createNode("StarterPlayer", "StarterPlayer", gameRoot, nil),
		Players = createNode("Players", "Players", gameRoot, nil),
		HttpService = createNode("HttpService", "HttpService", gameRoot, nil),
		RunService = createNode("RunService", "RunService", gameRoot, nil),
		PhysicsService = createNode("PhysicsService", "PhysicsService", gameRoot, nil),
		DataStoreService = createNode("DataStoreService", "DataStoreService", gameRoot, nil),
		MessagingService = createNode("MessagingService", "MessagingService", gameRoot, nil),
	}

	local playersProps = rawget(services.Players, "__props")
	playersProps.PlayerAdded = makeSignalStub()
	playersProps.PlayerRemoving = makeSignalStub()
	function playersProps.GetPlayers(_selfPlayers: any)
		local list = {}
		for _, child in services.Players:GetChildren() do
			if child.ClassName == "Player" then
				table.insert(list, child)
			end
		end
		return list
	end
	function playersProps.GetPlayerFromCharacter(_selfPlayers: any, character: any)
		for _, child in services.Players:GetChildren() do
			if child.ClassName == "Player" and child.Character == character then
				return child
			end
		end
		return nil
	end

	local httpProps = rawget(services.HttpService, "__props")
	httpProps.HttpEnabled = false
	function httpProps.GenerateGUID(_selfHttp: any, wrapInCurlyBraces: boolean?): string
		guidCounter += 1
		local raw = string.format("00000000-0000-4000-8000-%012d", guidCounter)
		if wrapInCurlyBraces ~= false then
			return "{" .. raw .. "}"
		end
		return raw
	end

	local runProps = rawget(services.RunService, "__props")
	runProps.Heartbeat = makeSignalStub()
	function runProps.IsServer(_selfRun: any)
		return true
	end
	function runProps.IsClient(_selfRun: any)
		return false
	end
	function runProps.IsStudio(_selfRun: any)
		return true
	end

	local physProps = rawget(services.PhysicsService, "__props")
	function physProps.RegisterCollisionGroup(_selfPhys: any, groupName: string)
		collisionGroups[groupName] = true
	end
	function physProps.CollisionGroupSetCollidable(
		_selfPhys: any,
		groupA: string,
		groupB: string,
		collidable: boolean
	)
		local pairKey = if groupA < groupB
			then (groupA .. "::" .. groupB)
			else (groupB .. "::" .. groupA)
		collisionMatrix[pairKey] = collidable
	end
	function physProps.CollisionGroupsAreCollidable(
		_selfPhys: any,
		groupA: string,
		groupB: string
	): boolean
		local pairKey = if groupA < groupB
			then (groupA .. "::" .. groupB)
			else (groupB .. "::" .. groupA)
		local val = collisionMatrix[pairKey]
		if val == nil then
			return true
		end
		return val
	end

	local function makeKeyInfo(entry: any)
		local vStr = tostring(entry.VersionId or 1)
		local meta = deepCopy(entry.MetaData or {})
		local uids = deepCopy(entry.UserIds or {})
		return {
			CreatedTime = entry.CreatedTime,
			UpdatedTime = entry.UpdatedTime,
			Version = string.rep("0", 16)
				.. "."
				.. string.rep("0", math.max(0, 10 - #vStr))
				.. vStr
				.. "."
				.. string.rep("0", 16)
				.. ".01",
			GetMetadata = function()
				return deepCopy(meta)
			end,
			GetUserIds = function()
				return deepCopy(uids)
			end,
		}
	end

	local dsProps = rawget(services.DataStoreService, "__props")
	function dsProps.GetDataStore(_selfDs: any, storeName: string, _scope: string?, _options: any?)
		if dataStores[storeName] == nil then
			dataStores[storeName] = {}
		end
		local bucket = dataStores[storeName]
		local storeObj = {}

		function storeObj:SetAsync(key: string, value: any, userIds: { number }?, _opts: any?)
			local nowMs = math.floor(virtualTime * 1000)
			local entry = bucket[key]
			if entry == nil then
				entry = {
					Data = deepCopy(value),
					CreatedTime = nowMs,
					UpdatedTime = nowMs,
					VersionId = 1,
					UserIds = deepCopy(userIds or {}),
					MetaData = {},
				}
				bucket[key] = entry
			else
				entry.Data = deepCopy(value)
				entry.UpdatedTime = nowMs
				entry.VersionId += 1
				if userIds ~= nil then
					entry.UserIds = deepCopy(userIds)
				end
			end
			return makeKeyInfo(entry).Version
		end

		function storeObj:GetAsync(key: string)
			local entry = bucket[key]
			if entry == nil then
				return nil, nil
			end
			return deepCopy(entry.Data), makeKeyInfo(entry)
		end

		function storeObj:UpdateAsync(key: string, transformFn: (oldVal: any, keyInfo: any) -> any)
			local nowMs = math.floor(virtualTime * 1000)
			local existing = bucket[key]
			local priorInfo = if existing ~= nil then makeKeyInfo(existing) else nil
			local priorData = if existing ~= nil then deepCopy(existing.Data) else nil

			local transformed, newUserIds, newMeta = transformFn(priorData, priorInfo)
			if transformed == nil then
				return nil, nil
			end

			if existing == nil then
				existing = {
					Data = deepCopy(transformed),
					CreatedTime = nowMs,
					UpdatedTime = nowMs,
					VersionId = 1,
					UserIds = deepCopy(newUserIds or {}),
					MetaData = deepCopy(newMeta or {}),
				}
				bucket[key] = existing
			else
				existing.Data = deepCopy(transformed)
				existing.UpdatedTime = nowMs
				existing.VersionId += 1
				existing.UserIds = deepCopy(newUserIds or {})
				existing.MetaData = deepCopy(newMeta or {})
			end

			return deepCopy(existing.Data), makeKeyInfo(existing)
		end

		function storeObj:RemoveAsync(key: string)
			local entry = bucket[key]
			bucket[key] = nil
			if entry == nil then
				return nil, nil
			end
			return deepCopy(entry.Data), makeKeyInfo(entry)
		end

		return storeObj
	end

	local msgProps = rawget(services.MessagingService, "__props")
	function msgProps.SubscribeAsync(_selfMsg: any, topic: string, callback: (message: any) -> ())
		if messagingTopics[topic] == nil then
			messagingTopics[topic] = {}
		end
		local rec = { connected = true, fn = callback }
		table.insert(messagingTopics[topic], rec)
		return {
			Connected = true,
			Disconnect = function(conn)
				conn.Connected = false
				rec.connected = false
			end,
		}
	end
	function msgProps.PublishAsync(_selfMsg: any, topic: string, data: any)
		local subs = messagingTopics[topic]
		if subs == nil then
			return
		end
		local payload = {
			Data = deepCopy(data),
			Sent = math.floor(virtualTime),
		}
		for _, rec in table.clone(subs) do
			if rec.connected then
				rec.fn(payload)
			end
		end
	end

	function gameProps.GetService(_selfGame: any, serviceName: string)
		local svc = services[serviceName]
		if svc == nil then
			svc = createNode(serviceName, serviceName, gameRoot, nil)
			services[serviceName] = svc
		end
		return svc
	end

	-- Mount filesystem paths into DataModel nodes matching default.project.json + Wally layout
	local function ensureFolderChain(rootNode: any, segments: { string })
		local curr = rootNode
		for _, seg in segments do
			local existing = rawget(curr, "__children")[seg]
			if existing == nil then
				existing = createNode(seg, "Folder", curr, nil)
			end
			curr = existing
		end
		return curr
	end

	local function mountTree(prefix: string, mountRoot: any)
		local paths = {}
		for path in files do
			if string.sub(path, 1, #prefix) == prefix then
				table.insert(paths, path)
			end
		end
		table.sort(paths)

		for _, fullPath in paths do
			local rel = string.sub(fullPath, #prefix + 1)
			if string.sub(rel, 1, 1) == "/" then
				rel = string.sub(rel, 2)
			end
			if string.sub(rel, -5) ~= ".luau" and string.sub(rel, -4) ~= ".lua" then
				continue
			end

			local parts = {}
			for seg in string.gmatch(rel, "[^/]+") do
				table.insert(parts, seg)
			end
			local fileName = table.remove(parts) :: string
			local stem =
				string.gsub(string.gsub(fileName, "%.server%.luau$", ""), "%.client%.luau$", "")
			stem = string.gsub(string.gsub(stem, "%.luau$", ""), "%.lua$", "")

			-- Wally packages map src/ or lib/ directly onto package root
			if
				#parts >= 4
				and parts[1] == "_Index"
				and (parts[4] == "lib" or parts[4] == "src")
			then
				table.remove(parts, 4)
			end

			local folder = ensureFolderChain(mountRoot, parts)
			if stem == "init" then
				rawget(folder, "__props").ClassName = "ModuleScript"
				rawset(folder, "__sourcePath", fullPath)
			else
				local existing = rawget(folder, "__children")[stem]
				if existing ~= nil then
					rawget(existing, "__props").ClassName = "ModuleScript"
					rawset(existing, "__sourcePath", fullPath)
				else
					createNode(stem, "ModuleScript", folder, fullPath)
				end
			end
		end
	end

	local sharedRoot = createNode("Shared", "Folder", services.ReplicatedStorage, nil)
	local packagesRoot = createNode("Packages", "Folder", services.ReplicatedStorage, nil)
	local serverRoot = createNode("Server", "Folder", services.ServerScriptService, nil)
	local starterPlayerScripts =
		createNode("StarterPlayerScripts", "StarterPlayerScripts", services.StarterPlayer, nil)
	local clientRoot = createNode("Client", "Folder", starterPlayerScripts, nil)

	mountTree("src/shared", sharedRoot)
	mountTree("Packages", packagesRoot)
	mountTree("src/server", serverRoot)
	mountTree("src/client", clientRoot)

	local loadedModules: { [any]: any } = {}
	local loadingModules: { [any]: boolean } = {}

	local taskGlobal = {
		spawn = function(fnOrThread: any, ...: any)
			if type(fnOrThread) == "function" then
				local co = coroutine.create(fnOrThread)
				local ok, err = coroutine.resume(co, ...)
				if not ok then
					error(err, 2)
				end
				return co
			end
			local ok, err = coroutine.resume(fnOrThread, ...)
			if not ok then
				error(err, 2)
			end
			return fnOrThread
		end,
		defer = function(fn: (...any) -> (), ...: any)
			fn(...)
		end,
		delay = function(_sec: number, fn: (...any) -> (), ...: any)
			fn(...)
		end,
		wait = function(sec: number?)
			local dt = sec or 0.016
			virtualClock += dt
			virtualTime += dt
			return dt
		end,
		cancel = function(_thread: thread) end,
	}

	local customRequire: (target: any, callerNode: any?) -> any

	local function resolveRelativeStringRequire(relPath: string, callerNode: any): any
		assert(callerNode ~= nil, "Relative string require missing caller script context")
		local callerSrc = tostring(rawget(callerNode, "__sourcePath") or "")
		local isInit = string.match(callerSrc, "/init%.luau?$") ~= nil
			or string.match(callerSrc, "^init%.luau?$") ~= nil
		if string.sub(relPath, 1, 6) == "@self/" then
			-- Wally package self-reference: resolve against the package root itself.
			local curr = callerNode
			for seg in string.gmatch(string.sub(relPath, 7), "[^/]+") do
				assert(curr ~= nil, "Package self require missing segment: " .. seg)
				curr = curr:FindFirstChild(seg)
			end
			assert(curr ~= nil, "Unresolved package self require: " .. relPath)
			return curr
		end
		if string.sub(relPath, 1, 1) ~= "." then
			-- Absolute fixture paths resolve from the nearest service root.
			local root = callerNode
			while root.Parent ~= nil and root.Parent.Parent ~= nil do
				root = root.Parent
			end
			local first = string.match(relPath, "^[^/]+")
			local found = root ~= nil and root:FindFirstChild(first)
			assert(found ~= nil, "Absolute require missing root segment: " .. relPath)
			return found
		end
		local curr = if isInit then callerNode else callerNode.Parent
		for seg in string.gmatch(relPath, "[^/]+") do
			if seg == "." then
				continue
			elseif seg == ".." then
				assert(curr ~= nil, "Relative require climbed past root: " .. relPath)
				curr = curr.Parent
			else
				assert(curr ~= nil, "Relative require missing parent for segment: " .. seg)
				curr = curr:FindFirstChild(seg)
			end
		end
		return curr
	end

	customRequire = function(target: any, callerNode: any?): any
		local moduleNode = target
		if type(target) == "string" then
			moduleNode = resolveRelativeStringRequire(target, callerNode)
		end
		assert(
			type(moduleNode) == "table" and rawget(moduleNode, "__sourcePath") ~= nil,
			string.format(
				"Attempted to require non-ModuleScript '%s'",
				tostring(moduleNode and moduleNode.Name or target)
			)
		)
		if loadedModules[moduleNode] ~= nil then
			return loadedModules[moduleNode]
		end
		local srcPath = rawget(moduleNode, "__sourcePath")
		assert(not loadingModules[moduleNode], "Cyclic require detected: " .. tostring(srcPath))
		loadingModules[moduleNode] = true

		local src = files[srcPath]
		assert(src ~= nil, "Missing source for " .. tostring(srcPath))

		local function moduleScopedRequire(reqTarget: any): any
			return customRequire(reqTarget, moduleNode)
		end

		local env = setmetatable({
			game = gameRoot,
			workspace = workspaceNode,
			script = moduleNode,
			require = moduleScopedRequire,
			task = taskGlobal,
			Instance = InstanceGlobal,
			Vector2 = Vector2Global,
			Vector3 = Vector3Global,
			CFrame = CFrameGlobal,
			Color3 = Color3Global,
			UDim = UDimGlobal,
			UDim2 = UDim2Global,
			Enum = EnumGlobal,
			typeof = customTypeof,
			os = osProxy,
			debug = setmetatable({
				profilebegin = function(_label: string?) end,
				profileend = function() end,
			}, { __index = debug }),
			Random = { new = makeRng },
			warn = function(...: any) end,
		}, {
			-- Deliberate fallback for globals written by the host harness (e.g. the
			-- cross-runner `Interop` bridge) in environments that cannot supply a
			-- per-chunk env. Production modules never rely on globals.
			__index = _G,
		})

		local compileOk, chunk = pcall(compileFn, src, "@" .. srcPath, env)
		if not compileOk then
			loadingModules[moduleNode] = nil
			error(chunk, 0)
		end
		local ok, result = pcall(chunk)
		-- Always release the in-flight marker: a module that failed to load must be
		-- retryable, and must never be reported as a circular require.
		loadingModules[moduleNode] = nil
		if not ok then
			error(result, 0)
		end
		loadedModules[moduleNode] = result
		return result
	end

	local friendPairs: { [string]: boolean } = {}
	local function makeFriendKey(a: number, b: number): string
		if a < b then
			return string.format("%d:%d", a, b)
		end
		return string.format("%d:%d", b, a)
	end

	local friendsAsyncInterceptor: ((player: any, otherUserId: number) -> boolean)? = nil
	local inHeartbeatStep = false

	local function createMockPlayer(userId: number, name: string)
		local player = createNode(name, "Player", services.Players, nil)
		local pProps = rawget(player, "__props")
		pProps.UserId = userId
		pProps.Character = nil
		pProps.__kicked = false
		pProps.__kickReason = nil
		function pProps.Kick(selfPlr: any, reason: string?)
			local pp = rawget(selfPlr, "__props")
			pp.__kicked = true
			pp.__kickReason = reason or ""
			selfPlr.Parent = nil
		end
		function pProps.IsFriendsWith(_selfPlr: any, _otherUserId: number): boolean
			error(
				"Deprecated Player:IsFriendsWith() must not be called; use Player:IsFriendsWithAsync()",
				2
			)
		end
		function pProps.IsFriendsWithAsync(selfPlr: any, otherUserId: number): boolean
			assert(
				not inHeartbeatStep,
				"Player:IsFriendsWithAsync() must never be called inside RunService.Heartbeat"
			)
			if friendsAsyncInterceptor ~= nil then
				return friendsAsyncInterceptor(selfPlr, otherUserId)
			end
			if selfPlr.UserId == otherUserId then
				return true
			end
			return friendPairs[makeFriendKey(selfPlr.UserId, otherUserId)] == true
		end
		return player
	end

	return {
		game = gameRoot,
		workspace = workspaceNode,
		Instance = InstanceGlobal,
		Vector2 = Vector2Global,
		Vector3 = Vector3Global,
		CFrame = CFrameGlobal,
		Color3 = Color3Global,
		UDim = UDimGlobal,
		UDim2 = UDim2Global,
		Enum = EnumGlobal,
		ReplicatedStorage = services.ReplicatedStorage,
		ServerScriptService = services.ServerScriptService,
		StarterPlayer = services.StarterPlayer,
		Players = services.Players,
		RunService = services.RunService,
		PhysicsService = services.PhysicsService,
		DataStoreService = services.DataStoreService,
		MessagingService = services.MessagingService,
		dataStores = dataStores,
		readSource = function(path: string): string?
			return files[path]
		end,
		requireModule = customRequire,
		createMockPlayer = createMockPlayer,
		newSignal = makeSignalStub,
		setFriends = function(userIdA: number, userIdB: number, areFriends: boolean)
			friendPairs[makeFriendKey(userIdA, userIdB)] = if areFriends then true else nil
		end,
		setFriendsAsyncInterceptor = function(fn: ((player: any, otherUserId: number) -> boolean)?)
			friendsAsyncInterceptor = fn
		end,
		getClock = function(): number
			return virtualClock
		end,
		advanceClock = function(dt: number)
			virtualClock += dt
			virtualTime += dt
		end,
		stepHeartbeat = function(dt: number?)
			local stepDt = dt or 0.05
			virtualClock += stepDt
			virtualTime += stepDt
			inHeartbeatStep = true
			local ok, err = pcall(function()
				services.RunService.Heartbeat:Fire(stepDt)
			end)
			inHeartbeatStep = false
			if not ok then
				error(err, 2)
			end
		end,
		triggerBindToClose = function()
			for _, cb in table.clone(bindToCloseCallbacks) do
				cb()
			end
		end,
	}
end

function Harness.createSuiteRunner()
	local totalPassed = 0
	local totalFailed = 0
	local failures: { string } = {}

	local expect = {}

	function expect.equal(actual: any, expected: any, label: string?)
		if actual ~= expected then
			error(
				string.format(
					"%s: expected %s, got %s",
					label or "Assertion failed",
					tostring(expected),
					tostring(actual)
				),
				2
			)
		end
	end

	function expect.truthy(value: any, label: string?)
		if not value then
			error(
				string.format(
					"%s: expected truthy value, got %s",
					label or "Assertion failed",
					tostring(value)
				),
				2
			)
		end
	end

	function expect.falsy(value: any, label: string?)
		if value then
			error(
				string.format(
					"%s: expected falsy value, got %s",
					label or "Assertion failed",
					tostring(value)
				),
				2
			)
		end
	end

	function expect.throws(fn: () -> (), label: string?)
		local ok = pcall(fn)
		if ok then
			error((label or "Assertion failed") .. ": expected function to throw", 2)
		end
	end

	local function describe(
		suiteName: string,
		body: (it: (name: string, fn: () -> ()) -> (), exp: typeof(expect)) -> ()
	)
		print(string.format("Suite: %s", suiteName))
		local function it(testName: string, fn: () -> ())
			local ok, err = pcall(fn)
			if ok then
				totalPassed += 1
				print(string.format("  [PASS] %s", testName))
			else
				totalFailed += 1
				local msg = string.format("%s > %s: %s", suiteName, testName, tostring(err))
				table.insert(failures, msg)
				print(string.format("  [FAIL] %s — %s", testName, tostring(err)))
			end
		end
		body(it, expect)
	end

	local function summary(): (number, number, { string })
		return totalPassed, totalFailed, failures
	end

	return {
		describe = describe,
		expect = expect,
		summary = summary,
	}
end

return Harness
