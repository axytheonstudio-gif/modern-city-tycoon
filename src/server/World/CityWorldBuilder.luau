--!strict
--[[
	CityWorldBuilder.luau — Constructs and manages the Phase 1 greybox 3D environment:
	  - Downtown Hub (central plaza, monument, SpawnLocation, main roads & ring streets,
	    sidewalks, streetlights, decorative trees, city signage, placeholder Dealership,
	    placeholder Business District).
	  - Eight separated player plots (`plot_1` .. `plot_8`) with defined boundaries,
	    road access aprons, entrance pads, and live server-driven plot signage.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local CityWorldConfig = require(Shared.World.CityWorldConfig)
local PlotTypes = require(Shared.Plots.PlotTypes)
local Trove = require(Packages.Trove)

export type PlotSignRefs = {
	plotModel: Model,
	ownerLabel: TextLabel,
	accessLabel: TextLabel,
	statusAccentParts: { BasePart },
}

export type BuiltWorld = {
	rootFolder: Folder,
	hubFolder: Folder,
	plotsFolder: Folder,
	spawnLocation: SpawnLocation,
	plotRefs: { [string]: PlotSignRefs },
	updatePlotVisuals: (
		self: BuiltWorld,
		plotId: string,
		ownerName: string?,
		accessMode: PlotTypes.PlotAccessMode
	) -> (),
	destroy: (self: BuiltWorld) -> (),
}

local COLOR_UNCLAIMED = Color3.fromRGB(130, 140, 158)
local COLOR_PUBLIC = Color3.fromRGB(46, 204, 113)
local COLOR_FRIENDS = Color3.fromRGB(52, 152, 219)
local COLOR_PRIVATE = Color3.fromRGB(231, 76, 60)

local function toV3(c: CityWorldConfig.Vec3Coords): Vector3
	return Vector3.new(c.x, c.y, c.z)
end

local function makePart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	parent: Instance,
	canCollide: boolean?,
	transparency: number?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = if canCollide == nil then true else canCollide
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = Enum.Material.SmoothPlastic
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	if transparency ~= nil then
		part.Transparency = transparency
	end
	part.Parent = parent
	return part
end

local function attachSignSurface(
	board: BasePart,
	face: Enum.NormalId,
	titleText: string,
	subtitleText: string
): (TextLabel, TextLabel)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "SignGui_" .. face.Name
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 36
	gui.Parent = board

	local container = Instance.new("Frame")
	container.Name = "Container"
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundColor3 = Color3.fromRGB(20, 25, 36)
	container.BorderSizePixel = 0
	container.Parent = gui

	local title = Instance.new("TextLabel")
	title.Name = "TitleLabel"
	title.Size = UDim2.new(1, -16, 0.52, 0)
	title.Position = UDim2.new(0, 8, 0.06, 0)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextScaled = true
	title.TextColor3 = Color3.fromRGB(245, 196, 75)
	title.Text = titleText
	title.Parent = container

	local sub = Instance.new("TextLabel")
	sub.Name = "SubtitleLabel"
	sub.Size = UDim2.new(1, -16, 0.36, 0)
	sub.Position = UDim2.new(0, 8, 0.58, 0)
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.GothamMedium
	sub.TextScaled = true
	sub.TextColor3 = Color3.fromRGB(224, 230, 242)
	sub.Text = subtitleText
	sub.Parent = container

	return title, sub
end

local function buildBoxList(specs: { CityWorldConfig.BoxSpec }, parent: Instance)
	for _, spec in specs do
		local rgb = spec.colorRgb
		makePart(
			spec.name,
			toV3(spec.size),
			CFrame.new(spec.center.x, spec.center.y, spec.center.z),
			Color3.fromRGB(rgb[1], rgb[2], rgb[3]),
			parent,
			true,
			spec.transparency
		)
	end
end

local function buildLaneMarkings(roadsFolder: Instance)
	local stripeColor = Color3.fromRGB(238, 202, 88)
	for i = 0, 5 do
		local offset = 122 + i * 38
		makePart(
			string.format("LaneDash_N_%d", i + 1),
			Vector3.new(0.8, 0.05, 16),
			CFrame.new(0, 0.42, -offset),
			stripeColor,
			roadsFolder,
			false
		)
		makePart(
			string.format("LaneDash_S_%d", i + 1),
			Vector3.new(0.8, 0.05, 16),
			CFrame.new(0, 0.42, offset),
			stripeColor,
			roadsFolder,
			false
		)
		makePart(
			string.format("LaneDash_E_%d", i + 1),
			Vector3.new(16, 0.05, 0.8),
			CFrame.new(offset, 0.42, 0),
			stripeColor,
			roadsFolder,
			false
		)
		makePart(
			string.format("LaneDash_W_%d", i + 1),
			Vector3.new(16, 0.05, 0.8),
			CFrame.new(-offset, 0.42, 0),
			stripeColor,
			roadsFolder,
			false
		)
	end
end

local function buildStreetlights(parent: Instance)
	local poleColor = Color3.fromRGB(58, 66, 80)
	local lampColor = Color3.fromRGB(255, 236, 179)

	for idx, pos in CityWorldConfig.STREETLIGHT_COORDS do
		local model = Instance.new("Model")
		model.Name = string.format("Streetlight_%02d", idx)
		model.Parent = parent

		local pole = makePart(
			"Pole",
			Vector3.new(1.1, 15, 1.1),
			CFrame.new(pos.x, 7.5, pos.z),
			poleColor,
			model
		)
		model.PrimaryPart = pole

		-- Orient arm slightly toward nearest road centerline
		local dirX = if math.abs(pos.x) < math.abs(pos.z)
			then (if pos.x < 0 then 1.5 else -1.5)
			else 0
		local dirZ = if math.abs(pos.z) <= math.abs(pos.x)
			then (if pos.z < 0 then 1.5 else -1.5)
			else 0

		makePart(
			"Arm",
			Vector3.new(if dirX ~= 0 then 3.6 else 0.8, 0.6, if dirZ ~= 0 then 3.6 else 0.8),
			CFrame.new(pos.x + dirX, 14.8, pos.z + dirZ),
			poleColor,
			model
		)

		local head = makePart(
			"LampHead",
			Vector3.new(1.6, 0.45, 1.6),
			CFrame.new(pos.x + dirX * 1.6, 14.4, pos.z + dirZ * 1.6),
			lampColor,
			model,
			false
		)

		local light = Instance.new("PointLight")
		light.Name = "StreetPointLight"
		light.Brightness = 1.35
		light.Range = 36
		light.Color = lampColor
		light.Parent = head
	end
end

local function buildTrees(parent: Instance)
	local planterColor = Color3.fromRGB(148, 154, 164)
	local trunkColor = Color3.fromRGB(109, 76, 52)
	local canopyLower = Color3.fromRGB(64, 138, 84)
	local canopyUpper = Color3.fromRGB(82, 162, 98)

	for idx, pos in CityWorldConfig.TREE_COORDS do
		local model = Instance.new("Model")
		model.Name = string.format("DecorativeTree_%02d", idx)
		model.Parent = parent

		local planter = makePart(
			"Planter",
			Vector3.new(5.2, 1.4, 5.2),
			CFrame.new(pos.x, 0.7, pos.z),
			planterColor,
			model
		)
		model.PrimaryPart = planter

		makePart(
			"Trunk",
			Vector3.new(1.4, 7.2, 1.4),
			CFrame.new(pos.x, 4.8, pos.z),
			trunkColor,
			model
		)
		makePart(
			"CanopyMain",
			Vector3.new(7.4, 4.6, 7.4),
			CFrame.new(pos.x, 9.6, pos.z),
			canopyLower,
			model
		)
		makePart(
			"CanopyTop",
			Vector3.new(4.8, 3.2, 4.8),
			CFrame.new(pos.x, 13.0, pos.z),
			canopyUpper,
			model
		)
	end
end

local function buildCitySigns(parent: Instance)
	local postColor = Color3.fromRGB(62, 70, 86)
	local boardColor = Color3.fromRGB(28, 35, 50)

	for _, spec in CityWorldConfig.CITY_SIGNS do
		local model = Instance.new("Model")
		model.Name = spec.name
		model.Parent = parent

		local post = makePart(
			"SignPost",
			Vector3.new(1.0, spec.boardPosition.y, 1.0),
			CFrame.new(spec.postPosition.x, spec.boardPosition.y * 0.5, spec.postPosition.z),
			postColor,
			model
		)
		model.PrimaryPart = post

		local boardCf = CFrame.lookAt(toV3(spec.boardPosition), toV3(spec.lookTarget))
		local board = makePart("SignBoard", toV3(spec.boardSize), boardCf, boardColor, model)
		attachSignSurface(board, Enum.NormalId.Front, spec.title, spec.subtitle)
		attachSignSurface(board, Enum.NormalId.Back, spec.title, spec.subtitle)
	end
end

local function buildDowntownLandmarks(hubFolder: Folder): SpawnLocation
	-- Central Plaza
	local plazaModel = Instance.new("Model")
	plazaModel.Name = "CentralPlaza"
	plazaModel.Parent = hubFolder

	local plazaPad = makePart(
		"PlazaPad",
		toV3(CityWorldConfig.PLAZA_SIZE),
		CFrame.new(toV3(CityWorldConfig.PLAZA_CENTER)),
		Color3.fromRGB(198, 202, 210),
		plazaModel
	)
	plazaModel.PrimaryPart = plazaPad

	-- Central monument
	makePart(
		"MonumentBasin",
		Vector3.new(22, 1.8, 22),
		CFrame.new(0, 1.9, 0),
		Color3.fromRGB(142, 150, 164),
		plazaModel
	)
	makePart(
		"MonumentWater",
		Vector3.new(18, 0.4, 18),
		CFrame.new(0, 2.7, 0),
		Color3.fromRGB(78, 168, 222),
		plazaModel,
		false,
		0.25
	)
	makePart(
		"MonumentSpire",
		Vector3.new(5.5, 14, 5.5),
		CFrame.new(0, 9.5, 0),
		Color3.fromRGB(45, 54, 72),
		plazaModel
	)
	makePart(
		"MonumentCrown",
		Vector3.new(3.6, 3.6, 3.6),
		CFrame.new(0, 18.0, 0),
		Color3.fromRGB(245, 190, 65),
		plazaModel
	)

	-- Plaza seating benches
	local benchOffsets = {
		{ x = -22, z = 0, sx = 2.4, sz = 10 },
		{ x = 22, z = 0, sx = 2.4, sz = 10 },
		{ x = 0, z = -22, sx = 10, sz = 2.4 },
		{ x = 0, z = 22, sx = 10, sz = 2.4 },
	}
	for idx, b in benchOffsets do
		makePart(
			string.format("PlazaBench_%d", idx),
			Vector3.new(b.sx, 1.6, b.sz),
			CFrame.new(b.x, 1.8, b.z),
			Color3.fromRGB(122, 92, 68),
			plazaModel
		)
	end

	-- SpawnLocation inside Downtown Hub
	local spawnLoc = Instance.new("SpawnLocation")
	spawnLoc.Name = "DowntownSpawn"
	spawnLoc.Anchored = true
	spawnLoc.CanCollide = true
	spawnLoc.Neutral = true
	spawnLoc.Duration = 0
	spawnLoc.Material = Enum.Material.SmoothPlastic
	spawnLoc.Color = Color3.fromRGB(235, 192, 78)
	spawnLoc.Size = toV3(CityWorldConfig.HUB_SPAWN_PAD_SIZE)
	spawnLoc.CFrame = CFrame.lookAt(
		toV3(CityWorldConfig.HUB_SPAWN_PAD_CENTER),
		Vector3.new(0, CityWorldConfig.HUB_SPAWN_PAD_CENTER.y, 0)
	)
	spawnLoc.Parent = plazaModel

	-- Placeholder Dealership (Northeast Hub Sector)
	local dealerModel = Instance.new("Model")
	dealerModel.Name = "DealershipPlaceholder"
	dealerModel.Parent = hubFolder

	local dealerLot = makePart(
		"DealershipLot",
		toV3(CityWorldConfig.DEALERSHIP_LOT_SIZE),
		CFrame.new(toV3(CityWorldConfig.DEALERSHIP_LOT_CENTER)),
		Color3.fromRGB(154, 160, 170),
		dealerModel
	)
	dealerModel.PrimaryPart = dealerLot

	makePart(
		"ShowroomStructure",
		toV3(CityWorldConfig.DEALERSHIP_BUILDING_SIZE),
		CFrame.new(toV3(CityWorldConfig.DEALERSHIP_BUILDING_CENTER)),
		Color3.fromRGB(218, 224, 234),
		dealerModel
	)
	makePart(
		"ShowroomGlassFacade",
		Vector3.new(50, 12, 1.2),
		CFrame.new(156, 7.0, -156.8),
		Color3.fromRGB(115, 186, 235),
		dealerModel,
		true,
		0.45
	)
	makePart(
		"DisplayPodium_West",
		Vector3.new(14, 0.8, 20),
		CFrame.new(138, 0.8, -134),
		Color3.fromRGB(72, 82, 98),
		dealerModel
	)
	makePart(
		"DisplayPodium_East",
		Vector3.new(14, 0.8, 20),
		CFrame.new(174, 0.8, -134),
		Color3.fromRGB(72, 82, 98),
		dealerModel
	)
	local dealerSign = makePart(
		"DealershipSignBoard",
		Vector3.new(38, 5.5, 1.2),
		CFrame.lookAt(Vector3.new(156, 21.5, -157), Vector3.new(156, 21.5, -110)),
		Color3.fromRGB(24, 30, 44),
		dealerModel
	)
	attachSignSurface(
		dealerSign,
		Enum.NormalId.Front,
		"AXYTHEON AUTO DEALERSHIP",
		"Placeholder Showroom  •  Vehicles Coming Soon"
	)

	-- Placeholder Business District (Northwest Hub Sector + Commercial Skyline)
	local bizModel = Instance.new("Model")
	bizModel.Name = "BusinessDistrictPlaceholder"
	bizModel.Parent = hubFolder

	local bizLot = makePart(
		"BusinessLot",
		toV3(CityWorldConfig.BUSINESS_LOT_SIZE),
		CFrame.new(toV3(CityWorldConfig.BUSINESS_LOT_CENTER)),
		Color3.fromRGB(160, 165, 176),
		bizModel
	)
	bizModel.PrimaryPart = bizLot

	makePart(
		"CommerceTower_A",
		Vector3.new(28, 52, 28),
		CFrame.new(-170, 26.4, -170),
		Color3.fromRGB(88, 102, 126),
		bizModel
	)
	makePart(
		"CommerceTower_B",
		Vector3.new(24, 38, 24),
		CFrame.new(-136, 19.4, -172),
		Color3.fromRGB(106, 120, 144),
		bizModel
	)
	makePart(
		"CommerceTower_C",
		Vector3.new(22, 26, 22),
		CFrame.new(-172, 13.4, -136),
		Color3.fromRGB(122, 136, 158),
		bizModel
	)
	local bizSign = makePart(
		"BusinessSignBoard",
		Vector3.new(36, 5.2, 1.2),
		CFrame.lookAt(Vector3.new(-142, 8.0, -120), Vector3.new(-142, 8.0, -90)),
		Color3.fromRGB(24, 30, 44),
		bizModel
	)
	attachSignSurface(
		bizSign,
		Enum.NormalId.Front,
		"DOWNTOWN BUSINESS DISTRICT",
		"Commercial Hub & Active Jobs — Placeholder"
	)

	-- Balancing Southeast Civic Annex & Southwest Green Park
	local civicAnnex = Instance.new("Model")
	civicAnnex.Name = "CivicDistrictAnnex"
	civicAnnex.Parent = hubFolder
	makePart(
		"CivicLot",
		Vector3.new(76, 0.4, 76),
		CFrame.new(156, 0.2, 156),
		Color3.fromRGB(166, 172, 182),
		civicAnnex
	)
	makePart(
		"CivicHallGreybox",
		Vector3.new(44, 22, 32),
		CFrame.new(162, 11.4, 164),
		Color3.fromRGB(134, 144, 162),
		civicAnnex
	)

	local parkBlock = Instance.new("Model")
	parkBlock.Name = "SouthwestPlazaPark"
	parkBlock.Parent = hubFolder
	makePart(
		"ParkLawn",
		Vector3.new(76, 0.4, 76),
		CFrame.new(-156, 0.2, 156),
		Color3.fromRGB(92, 142, 96),
		parkBlock
	)

	return spawnLoc
end

local function buildPlotInstance(
	def: CityWorldConfig.PlotDefinition,
	plotsFolder: Folder
): PlotSignRefs
	local model = Instance.new("Model")
	model.Name = string.format("Plot_%d", def.index)
	model.Parent = plotsFolder

	local ground = makePart(
		"PlotGround",
		Vector3.new(def.sizeX, 0.6, def.sizeZ),
		CFrame.new(def.center.x, 0.3, def.center.z),
		Color3.fromRGB(118, 146, 112),
		model
	)
	model.PrimaryPart = ground

	-- Road access driveway apron
	makePart(
		"RoadAccessApron",
		Vector3.new(def.apronSizeX, 0.44, def.apronSizeZ),
		CFrame.new(def.apronCenter.x, def.apronCenter.y, def.apronCenter.z),
		Color3.fromRGB(142, 148, 158),
		model
	)

	-- Entrance threshold pad inside plot front edge
	local entSpanX = if def.avenue == "North" or def.avenue == "South" then 8 else 18
	local entSpanZ = if def.avenue == "North" or def.avenue == "South" then 18 else 8
	makePart(
		"EntrancePad",
		Vector3.new(entSpanX, 0.72, entSpanZ),
		CFrame.new(def.entrancePosition.x, 0.36, def.entrancePosition.z),
		Color3.fromRGB(205, 210, 220),
		model
	)

	-- Defined plot boundary curbs & corner markers
	local borderFolder = Instance.new("Folder")
	borderFolder.Name = "PlotBoundaries"
	borderFolder.Parent = model

	local b = def.bounds
	local curbColor = Color3.fromRGB(182, 188, 198)
	makePart(
		"Border_North",
		Vector3.new(def.sizeX, 1.1, 1.2),
		CFrame.new(def.center.x, 0.65, b.minZ + 0.6),
		curbColor,
		borderFolder
	)
	makePart(
		"Border_South",
		Vector3.new(def.sizeX, 1.1, 1.2),
		CFrame.new(def.center.x, 0.65, b.maxZ - 0.6),
		curbColor,
		borderFolder
	)
	makePart(
		"Border_West",
		Vector3.new(1.2, 1.1, def.sizeZ),
		CFrame.new(b.minX + 0.6, 0.65, def.center.z),
		curbColor,
		borderFolder
	)
	makePart(
		"Border_East",
		Vector3.new(1.2, 1.1, def.sizeZ),
		CFrame.new(b.maxX - 0.6, 0.65, def.center.z),
		curbColor,
		borderFolder
	)

	local accentParts: { BasePart } = {}
	local corners = {
		{ name = "CornerPost_NW", x = b.minX + 1.2, z = b.minZ + 1.2 },
		{ name = "CornerPost_NE", x = b.maxX - 1.2, z = b.minZ + 1.2 },
		{ name = "CornerPost_SE", x = b.maxX - 1.2, z = b.maxZ - 1.2 },
		{ name = "CornerPost_SW", x = b.minX + 1.2, z = b.maxZ - 1.2 },
	}
	for _, c in corners do
		local post = makePart(
			c.name,
			Vector3.new(2.2, 3.6, 2.2),
			CFrame.new(c.x, 1.8, c.z),
			COLOR_UNCLAIMED,
			borderFolder
		)
		table.insert(accentParts, post)
	end

	-- Plot Signpost & Live SurfaceGui
	local signModel = Instance.new("Model")
	signModel.Name = "PlotSign"
	signModel.Parent = model

	local signPost = makePart(
		"SignPost",
		Vector3.new(1.0, 6.5, 1.0),
		CFrame.new(def.signPosition.x, 3.25, def.signPosition.z),
		Color3.fromRGB(58, 65, 80),
		signModel
	)
	signModel.PrimaryPart = signPost

	local boardCf = CFrame.lookAt(toV3(def.signPosition), toV3(def.signLookTarget))
	local signBoard = makePart(
		"SignBoard",
		Vector3.new(11, 4.4, 0.7),
		boardCf,
		Color3.fromRGB(24, 30, 44),
		signModel
	)

	local accentBar = makePart(
		"StatusAccentBar",
		Vector3.new(11.2, 0.55, 0.8),
		boardCf * CFrame.new(0, 2.35, 0),
		COLOR_UNCLAIMED,
		signModel
	)
	table.insert(accentParts, accentBar)

	local gui = Instance.new("SurfaceGui")
	gui.Name = "PlotSignGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 42
	gui.Parent = signBoard

	local frame = Instance.new("Frame")
	frame.Name = "SignFrame"
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = Color3.fromRGB(19, 24, 35)
	frame.BorderSizePixel = 0
	frame.Parent = gui

	local headerLbl = Instance.new("TextLabel")
	headerLbl.Name = "PlotHeaderLabel"
	headerLbl.Size = UDim2.new(1, -16, 0.32, 0)
	headerLbl.Position = UDim2.new(0, 8, 0.05, 0)
	headerLbl.BackgroundTransparency = 1
	headerLbl.Font = Enum.Font.GothamBold
	headerLbl.TextScaled = true
	headerLbl.TextColor3 = Color3.fromRGB(245, 190, 65)
	headerLbl.Text = string.upper(def.label)
	headerLbl.Parent = frame

	local ownerLbl = Instance.new("TextLabel")
	ownerLbl.Name = "OwnerLabel"
	ownerLbl.Size = UDim2.new(1, -16, 0.34, 0)
	ownerLbl.Position = UDim2.new(0, 8, 0.38, 0)
	ownerLbl.BackgroundTransparency = 1
	ownerLbl.Font = Enum.Font.GothamMedium
	ownerLbl.TextScaled = true
	ownerLbl.TextColor3 = Color3.fromRGB(238, 243, 252)
	ownerLbl.Text = "UNCLAIMED"
	ownerLbl.Parent = frame

	local accessLbl = Instance.new("TextLabel")
	accessLbl.Name = "AccessLabel"
	accessLbl.Size = UDim2.new(1, -16, 0.24, 0)
	accessLbl.Position = UDim2.new(0, 8, 0.72, 0)
	accessLbl.BackgroundTransparency = 1
	accessLbl.Font = Enum.Font.GothamBold
	accessLbl.TextScaled = true
	accessLbl.TextColor3 = COLOR_UNCLAIMED
	accessLbl.Text = "AVAILABLE PLOT"
	accessLbl.Parent = frame

	return {
		plotModel = model,
		ownerLabel = ownerLbl,
		accessLabel = accessLbl,
		statusAccentParts = accentParts,
	}
end

local CityWorldBuilder = {}

function CityWorldBuilder.build(targetParent: Instance?): BuiltWorld
	local parentInst: Instance = targetParent or workspace

	local existing = parentInst:FindFirstChild(CityWorldConfig.WORLD_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end

	local worldTrove = Trove.new()

	local rootFolder = Instance.new("Folder")
	rootFolder.Name = CityWorldConfig.WORLD_FOLDER_NAME
	rootFolder.Parent = parentInst
	worldTrove:Add(rootFolder)

	makePart(
		"CityBaseplate",
		toV3(CityWorldConfig.BASEPLATE_SIZE),
		CFrame.new(toV3(CityWorldConfig.BASEPLATE_CENTER)),
		Color3.fromRGB(78, 98, 76),
		rootFolder
	)

	local hubFolder = Instance.new("Folder")
	hubFolder.Name = "DowntownHub"
	hubFolder.Parent = rootFolder

	local roadsFolder = Instance.new("Folder")
	roadsFolder.Name = "Roads"
	roadsFolder.Parent = hubFolder
	buildBoxList(CityWorldConfig.ROADS, roadsFolder)
	buildLaneMarkings(roadsFolder)

	local sidewalksFolder = Instance.new("Folder")
	sidewalksFolder.Name = "Sidewalks"
	sidewalksFolder.Parent = hubFolder
	buildBoxList(CityWorldConfig.SIDEWALKS, sidewalksFolder)

	local lightsFolder = Instance.new("Folder")
	lightsFolder.Name = "Streetlights"
	lightsFolder.Parent = hubFolder
	buildStreetlights(lightsFolder)

	local treesFolder = Instance.new("Folder")
	treesFolder.Name = "DecorativeTrees"
	treesFolder.Parent = hubFolder
	buildTrees(treesFolder)

	local signsFolder = Instance.new("Folder")
	signsFolder.Name = "CitySignage"
	signsFolder.Parent = hubFolder
	buildCitySigns(signsFolder)

	local spawnLoc = buildDowntownLandmarks(hubFolder)

	local plotsFolder = Instance.new("Folder")
	plotsFolder.Name = "PlayerPlots"
	plotsFolder.Parent = rootFolder

	local plotRefs: { [string]: PlotSignRefs } = {}
	for _, def in CityWorldConfig.PLOTS do
		plotRefs[def.plotId] = buildPlotInstance(def, plotsFolder)
	end

	local built: BuiltWorld = {
		rootFolder = rootFolder,
		hubFolder = hubFolder,
		plotsFolder = plotsFolder,
		spawnLocation = spawnLoc,
		plotRefs = plotRefs,
		updatePlotVisuals = function(
			selfObj: BuiltWorld,
			plotId: string,
			ownerName: string?,
			accessMode: PlotTypes.PlotAccessMode
		)
			local refs = selfObj.plotRefs[plotId]
			if refs == nil then
				return
			end
			local accentColor = COLOR_UNCLAIMED
			if ownerName == nil then
				refs.ownerLabel.Text = "UNCLAIMED"
				refs.accessLabel.Text = "AVAILABLE PLOT"
				accentColor = COLOR_UNCLAIMED
			else
				refs.ownerLabel.Text = "Owner: " .. ownerName
				if accessMode == "PUBLIC" then
					refs.accessLabel.Text = "ACCESS: PUBLIC"
					accentColor = COLOR_PUBLIC
				elseif accessMode == "FRIENDS_ONLY" then
					refs.accessLabel.Text = "ACCESS: FRIENDS ONLY"
					accentColor = COLOR_FRIENDS
				else
					refs.accessLabel.Text = "ACCESS: PRIVATE"
					accentColor = COLOR_PRIVATE
				end
			end
			refs.accessLabel.TextColor3 = accentColor
			for _, part in refs.statusAccentParts do
				part.Color = accentColor
			end
		end,
		destroy = function(_selfObj: BuiltWorld)
			worldTrove:Clean()
		end,
	}

	return built
end

return table.freeze(CityWorldBuilder)
