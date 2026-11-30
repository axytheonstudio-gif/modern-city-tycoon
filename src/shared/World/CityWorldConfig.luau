--!strict
--[[
	CityWorldConfig.luau — Deterministic spatial layout for the Phase 1 greybox world:
	  - Central Downtown Hub (plaza, spawn, main & ring roads, sidewalks, streetlights,
	    decorative trees, basic city signage, placeholder Dealership, placeholder
	    Business District).
	  - Eight separated player plots (`plot_1` .. `plot_8`) arranged symmetrically along
	    four expandable arterial avenues so outer city rings can be added in later phases
	    without shifting existing coordinates.
]]

local PlotTypes = require(script.Parent.Parent.Plots.PlotTypes)

export type Vec3Coords = PlotTypes.Vec3Coords
export type PlotDefinition = PlotTypes.PlotDefinition

export type BoxSpec = {
	name: string,
	center: Vec3Coords,
	size: Vec3Coords,
	colorRgb: { number },
	transparency: number?,
}

export type SignSpec = {
	name: string,
	postPosition: Vec3Coords,
	boardPosition: Vec3Coords,
	lookTarget: Vec3Coords,
	boardSize: Vec3Coords,
	title: string,
	subtitle: string,
}

local PLOT_SIZE = 96 -- 24x24 cells @ 4-stud Paddock grid
local PLOT_HALF = PLOT_SIZE / 2 -- 48 studs
local GRID_CELL_SIZE = 4
local PLOT_MIN_Y = -6
local PLOT_MAX_Y = 120

local function vec3(x: number, y: number, z: number): Vec3Coords
	return table.freeze(table.clone({ x = x, y = y, z = z })) :: Vec3Coords
end

local function freezeBox(spec: BoxSpec): BoxSpec
	return table.freeze(table.clone(spec)) :: BoxSpec
end

local function freezeSign(spec: SignSpec): SignSpec
	return table.freeze(table.clone(spec)) :: SignSpec
end

local function makePlotDef(
	index: number,
	label: string,
	avenue: "North" | "East" | "South" | "West",
	cx: number,
	cz: number,
	apronCx: number,
	apronCz: number,
	apronSx: number,
	apronSz: number,
	entX: number,
	entZ: number,
	ejectX: number,
	ejectZ: number,
	signX: number,
	signZ: number,
	signLookX: number,
	signLookZ: number
): PlotDefinition
	local plotId = string.format("plot_%d", index)
	local bounds: PlotTypes.PlotBounds = table.freeze(table.clone({
		minX = cx - PLOT_HALF,
		maxX = cx + PLOT_HALF,
		minY = PLOT_MIN_Y,
		maxY = PLOT_MAX_Y,
		minZ = cz - PLOT_HALF,
		maxZ = cz + PLOT_HALF,
	})) :: PlotTypes.PlotBounds
	local rawDef: PlotDefinition = {
		plotId = plotId,
		index = index,
		label = label,
		avenue = avenue,
		center = vec3(cx, 0, cz),
		sizeX = PLOT_SIZE,
		sizeZ = PLOT_SIZE,
		gridCellSize = GRID_CELL_SIZE,
		bounds = bounds,
		apronCenter = vec3(apronCx, 0.22, apronCz),
		apronSizeX = apronSx,
		apronSizeZ = apronSz,
		entrancePosition = vec3(entX, 3.5, entZ),
		entranceLookTarget = vec3(cx, 3.5, cz),
		safeEjectionPosition = vec3(ejectX, 3.5, ejectZ),
		signPosition = vec3(signX, 6.5, signZ),
		signLookTarget = vec3(signLookX, 6.5, signLookZ),
	}
	return table.freeze(table.clone(rawDef)) :: PlotDefinition
end

-- Eight clearly separated 96x96 plots (2 per avenue), >=68 studs across avenues and >=90 studs diagonally.
local PLOTS: { PlotDefinition } = table.freeze({
	makePlotDef(
		1,
		"Plot 1 — North Ave West",
		"North",
		-82,
		-268,
		-30,
		-268,
		8,
		24,
		-38,
		-268,
		-22,
		-268,
		-32,
		-252,
		0,
		-252
	),
	makePlotDef(
		2,
		"Plot 2 — North Ave East",
		"North",
		82,
		-268,
		30,
		-268,
		8,
		24,
		38,
		-268,
		22,
		-268,
		32,
		-252,
		0,
		-252
	),
	makePlotDef(
		3,
		"Plot 3 — East Ave North",
		"East",
		268,
		-82,
		268,
		-30,
		24,
		8,
		268,
		-38,
		268,
		-22,
		252,
		-32,
		252,
		0
	),
	makePlotDef(
		4,
		"Plot 4 — East Ave South",
		"East",
		268,
		82,
		268,
		30,
		24,
		8,
		268,
		38,
		268,
		22,
		252,
		32,
		252,
		0
	),
	makePlotDef(
		5,
		"Plot 5 — South Ave East",
		"South",
		82,
		268,
		30,
		268,
		8,
		24,
		38,
		268,
		22,
		268,
		32,
		252,
		0,
		252
	),
	makePlotDef(
		6,
		"Plot 6 — South Ave West",
		"South",
		-82,
		268,
		-30,
		268,
		8,
		24,
		-38,
		268,
		-22,
		268,
		-32,
		252,
		0,
		252
	),
	makePlotDef(
		7,
		"Plot 7 — West Ave South",
		"West",
		-268,
		82,
		-268,
		30,
		24,
		8,
		-268,
		38,
		-268,
		22,
		-252,
		32,
		-252,
		0
	),
	makePlotDef(
		8,
		"Plot 8 — West Ave North",
		"West",
		-268,
		-82,
		-268,
		-30,
		24,
		8,
		-268,
		-38,
		-268,
		-22,
		-252,
		-32,
		-252,
		0
	),
})

local PLOTS_BY_ID: { [string]: PlotDefinition } = {}
for _, def in PLOTS do
	PLOTS_BY_ID[def.plotId] = def
end
table.freeze(PLOTS_BY_ID)

-- Main Plaza Ring Road + 4 Arterial Avenues (width = 36 studs)
local ROADS: { BoxSpec } = table.freeze({
	-- Plaza Ring Road
	freezeBox({
		name = "RingRoad_North",
		center = vec3(0, 0.2, -86),
		size = vec3(208, 0.4, 36),
		colorRgb = { 48, 52, 60 },
	}),
	freezeBox({
		name = "RingRoad_South",
		center = vec3(0, 0.2, 86),
		size = vec3(208, 0.4, 36),
		colorRgb = { 48, 52, 60 },
	}),
	freezeBox({
		name = "RingRoad_East",
		center = vec3(86, 0.2, 0),
		size = vec3(36, 0.4, 136),
		colorRgb = { 48, 52, 60 },
	}),
	freezeBox({
		name = "RingRoad_West",
		center = vec3(-86, 0.2, 0),
		size = vec3(36, 0.4, 136),
		colorRgb = { 48, 52, 60 },
	}),
	-- Four Arterial Avenues (expandable outward past +/-360)
	freezeBox({
		name = "Avenue_North",
		center = vec3(0, 0.2, -232),
		size = vec3(36, 0.4, 256),
		colorRgb = { 48, 52, 60 },
	}),
	freezeBox({
		name = "Avenue_South",
		center = vec3(0, 0.2, 232),
		size = vec3(36, 0.4, 256),
		colorRgb = { 48, 52, 60 },
	}),
	freezeBox({
		name = "Avenue_East",
		center = vec3(232, 0.2, 0),
		size = vec3(256, 0.4, 36),
		colorRgb = { 48, 52, 60 },
	}),
	freezeBox({
		name = "Avenue_West",
		center = vec3(-232, 0.2, 0),
		size = vec3(256, 0.4, 36),
		colorRgb = { 48, 52, 60 },
	}),
	-- Connecting driveways into Dealership & Business District
	freezeBox({
		name = "Driveway_Dealership",
		center = vec3(156, 0.2, -109),
		size = vec3(24, 0.4, 10),
		colorRgb = { 58, 63, 72 },
	}),
	freezeBox({
		name = "Driveway_BusinessDistrict",
		center = vec3(-156, 0.2, -109),
		size = vec3(24, 0.4, 10),
		colorRgb = { 58, 63, 72 },
	}),
})

-- Raised pedestrian sidewalks along plaza perimeter and all four avenues (width = 8 studs)
local SIDEWALKS: { BoxSpec } = table.freeze({
	-- Inner plaza ring sidewalks
	freezeBox({
		name = "Sidewalk_PlazaNorth",
		center = vec3(0, 0.35, -64),
		size = vec3(136, 0.7, 8),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_PlazaSouth",
		center = vec3(0, 0.35, 64),
		size = vec3(136, 0.7, 8),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_PlazaEast",
		center = vec3(64, 0.35, 0),
		size = vec3(8, 0.7, 120),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_PlazaWest",
		center = vec3(-64, 0.35, 0),
		size = vec3(8, 0.7, 120),
		colorRgb = { 176, 180, 188 },
	}),
	-- Avenue sidewalks (8 studs wide on each side of the 36-stud roads)
	freezeBox({
		name = "Sidewalk_NorthAve_W",
		center = vec3(-22, 0.35, -232),
		size = vec3(8, 0.7, 256),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_NorthAve_E",
		center = vec3(22, 0.35, -232),
		size = vec3(8, 0.7, 256),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_SouthAve_W",
		center = vec3(-22, 0.35, 232),
		size = vec3(8, 0.7, 256),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_SouthAve_E",
		center = vec3(22, 0.35, 232),
		size = vec3(8, 0.7, 256),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_EastAve_N",
		center = vec3(232, 0.35, -22),
		size = vec3(256, 0.7, 8),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_EastAve_S",
		center = vec3(232, 0.35, 22),
		size = vec3(256, 0.7, 8),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_WestAve_N",
		center = vec3(-232, 0.35, -22),
		size = vec3(256, 0.7, 8),
		colorRgb = { 176, 180, 188 },
	}),
	freezeBox({
		name = "Sidewalk_WestAve_S",
		center = vec3(-232, 0.35, 22),
		size = vec3(256, 0.7, 8),
		colorRgb = { 176, 180, 188 },
	}),
})

local STREETLIGHT_COORDS: { Vec3Coords } = table.freeze({
	-- Plaza ring streetlights
	vec3(-56, 0, -56),
	vec3(56, 0, -56),
	vec3(56, 0, 56),
	vec3(-56, 0, 56),
	-- North Avenue
	vec3(-24, 0, -160),
	vec3(24, 0, -160),
	vec3(-24, 0, -310),
	vec3(24, 0, -310),
	-- South Avenue
	vec3(-24, 0, 160),
	vec3(24, 0, 160),
	vec3(-24, 0, 310),
	vec3(24, 0, 310),
	-- East Avenue
	vec3(160, 0, -24),
	vec3(160, 0, 24),
	vec3(310, 0, -24),
	vec3(310, 0, 24),
	-- West Avenue
	vec3(-160, 0, -24),
	vec3(-160, 0, 24),
	vec3(-310, 0, -24),
	vec3(-310, 0, 24),
})

local TREE_COORDS: { Vec3Coords } = table.freeze({
	-- Central Plaza planters
	vec3(-42, 0, -42),
	vec3(42, 0, -42),
	vec3(42, 0, 42),
	vec3(-42, 0, 42),
	vec3(-42, 0, 0),
	vec3(42, 0, 0),
	-- Boulevard greenbelt trees
	vec3(-28, 0, -195),
	vec3(28, 0, -195),
	vec3(-28, 0, 195),
	vec3(28, 0, 195),
	vec3(195, 0, -28),
	vec3(195, 0, 28),
	vec3(-195, 0, -28),
	vec3(-195, 0, 28),
	-- Civic park corners
	vec3(-140, 0, 140),
	vec3(-172, 0, 172),
})

local CITY_SIGNS: { SignSpec } = table.freeze({
	freezeSign({
		name = "CitySign_WelcomeHub",
		postPosition = vec3(0, 4, 20),
		boardPosition = vec3(0, 9, 20),
		lookTarget = vec3(0, 9, 45),
		boardSize = vec3(22, 5, 0.8),
		title = "DOWNTOWN HUB PLAZA",
		subtitle = "Central Spawn  •  Dealership NE  •  Business District NW",
	}),
	freezeSign({
		name = "CitySign_NorthAve",
		postPosition = vec3(-28, 4, -118),
		boardPosition = vec3(-28, 8.5, -118),
		lookTarget = vec3(0, 8.5, -118),
		boardSize = vec3(14, 3.6, 0.6),
		title = "NORTH AVENUE",
		subtitle = "Plots 1 & 2  •  Dealership & Business",
	}),
	freezeSign({
		name = "CitySign_EastAve",
		postPosition = vec3(118, 4, -28),
		boardPosition = vec3(118, 8.5, -28),
		lookTarget = vec3(118, 8.5, 0),
		boardSize = vec3(14, 3.6, 0.6),
		title = "EAST AVENUE",
		subtitle = "Plots 3 & 4",
	}),
	freezeSign({
		name = "CitySign_SouthAve",
		postPosition = vec3(28, 4, 118),
		boardPosition = vec3(28, 8.5, 118),
		lookTarget = vec3(0, 8.5, 118),
		boardSize = vec3(14, 3.6, 0.6),
		title = "SOUTH AVENUE",
		subtitle = "Plots 5 & 6",
	}),
	freezeSign({
		name = "CitySign_WestAve",
		postPosition = vec3(-118, 4, 28),
		boardPosition = vec3(-118, 8.5, 28),
		lookTarget = vec3(-118, 8.5, 0),
		boardSize = vec3(14, 3.6, 0.6),
		title = "WEST AVENUE",
		subtitle = "Plots 7 & 8",
	}),
})

local CityWorldConfig = {
	WORLD_FOLDER_NAME = "CityWorld",
	BASEPLATE_SIZE = vec3(900, 4, 900),
	BASEPLATE_CENTER = vec3(0, -2, 0),

	PLAZA_CENTER = vec3(0, 0.5, 0),
	PLAZA_SIZE = vec3(120, 1, 120),

	HUB_SPAWN_POSITION = vec3(0, 3.5, 36),
	HUB_SPAWN_LOOK_TARGET = vec3(0, 3.5, 0),
	HUB_SPAWN_PAD_CENTER = vec3(0, 1.1, 36),
	HUB_SPAWN_PAD_SIZE = vec3(16, 0.4, 16),

	DEALERSHIP_LOT_CENTER = vec3(156, 0.2, -156),
	DEALERSHIP_LOT_SIZE = vec3(84, 0.4, 84),
	DEALERSHIP_BUILDING_CENTER = vec3(156, 9.4, -172),
	DEALERSHIP_BUILDING_SIZE = vec3(56, 18, 30),

	BUSINESS_LOT_CENTER = vec3(-156, 0.2, -156),
	BUSINESS_LOT_SIZE = vec3(84, 0.4, 84),

	PLOTS = PLOTS,
	PLOTS_BY_ID = PLOTS_BY_ID,
	ROADS = ROADS,
	SIDEWALKS = SIDEWALKS,
	STREETLIGHT_COORDS = STREETLIGHT_COORDS,
	TREE_COORDS = TREE_COORDS,
	CITY_SIGNS = CITY_SIGNS,
}

function CityWorldConfig.getPlotDefinition(plotId: string): PlotDefinition?
	return PLOTS_BY_ID[plotId]
end

function CityWorldConfig.getPlotByIndex(index: number): PlotDefinition?
	return PLOTS[index]
end

function CityWorldConfig.findContainingPlotId(x: number, y: number, z: number): string?
	for _, def in PLOTS do
		local b = def.bounds
		if
			x >= b.minX
			and x <= b.maxX
			and z >= b.minZ
			and z <= b.maxZ
			and y >= b.minY
			and y <= b.maxY
		then
			return def.plotId
		end
	end
	return nil
end

return table.freeze(CityWorldConfig)
