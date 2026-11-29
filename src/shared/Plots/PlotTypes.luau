--!strict
--[[
	PlotTypes.luau — Shared strict type definitions & constants for player plots
	and server-authoritative visiting permissions (Phase 1).
]]

export type PlotAccessMode = "PUBLIC" | "FRIENDS_ONLY" | "PRIVATE"

export type PlotBounds = {
	minX: number,
	maxX: number,
	minY: number,
	maxY: number,
	minZ: number,
	maxZ: number,
}

export type Vec3Coords = {
	x: number,
	y: number,
	z: number,
}

export type PlotDefinition = {
	plotId: string,
	index: number,
	label: string,
	avenue: "North" | "East" | "South" | "West",
	center: Vec3Coords,
	sizeX: number,
	sizeZ: number,
	gridCellSize: number,
	bounds: PlotBounds,
	apronCenter: Vec3Coords,
	apronSizeX: number,
	apronSizeZ: number,
	entrancePosition: Vec3Coords,
	entranceLookTarget: Vec3Coords,
	safeEjectionPosition: Vec3Coords,
	signPosition: Vec3Coords,
	signLookTarget: Vec3Coords,
}

export type PlotStateRecord = {
	plotId: string,
	index: number,
	label: string,
	avenue: string,
	ownerUserId: number?,
	ownerName: string?,
	accessMode: PlotAccessMode,
}

export type PlotDirectoryPayload = {
	plots: { PlotStateRecord },
	assignedPlotId: string?,
}

local PlotTypes = {
	MAX_PLOTS = 8,
	HUB_DESTINATION_ID = "hub",
	ACCESS_PUBLIC = "PUBLIC" :: PlotAccessMode,
	ACCESS_FRIENDS_ONLY = "FRIENDS_ONLY" :: PlotAccessMode,
	ACCESS_PRIVATE = "PRIVATE" :: PlotAccessMode,
	VALID_ACCESS_MODES = table.freeze({
		PUBLIC = true,
		FRIENDS_ONLY = true,
		PRIVATE = true,
	} :: { [string]: boolean }),
}

function PlotTypes.isValidAccessMode(value: any): boolean
	return value == "PUBLIC" or value == "FRIENDS_ONLY" or value == "PRIVATE"
end

return table.freeze(PlotTypes)
