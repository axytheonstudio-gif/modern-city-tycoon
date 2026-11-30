--!strict
-- Original, procedurally assembled architecture. Geometry stays inside the
-- unrotated catalogue footprint; both the server and the client use this factory.
local Catalog = require(script.Parent.BlueprintCatalog)
local CityWorldConfig = require(script.Parent.Parent.World.CityWorldConfig)
local Grid = require(script.Parent.Parent.Vendor.Paddock.Grid)

local BuildingModels = {}

local COLORS = {
	concrete = Color3.fromRGB(224, 223, 212),
	charcoal = Color3.fromRGB(49, 57, 65),
	glass = Color3.fromRGB(103, 161, 177),
	wood = Color3.fromRGB(144, 102, 69),
	green = Color3.fromRGB(83, 125, 83),
	warm = Color3.fromRGB(214, 185, 129),
}

type AddPart = (string, Vector3, CFrame, Color3, Enum.Material, boolean?) -> ()
type Builder = (add: AddPart, w: number, d: number) -> ()

local builders: { [string]: Builder } = {
	courtyard_home = function(add, w, d)
		add(
			"Foundation",
			Vector3.new(w - 0.6, 1, d - 0.6),
			CFrame.new(0, 0.5, 0),
			COLORS.charcoal,
			Enum.Material.Concrete
		)
		add(
			"LivingWing",
			Vector3.new(w - 1.6, 9, d * 0.57),
			CFrame.new(0, 5.5, -d * 0.17),
			COLORS.concrete,
			Enum.Material.Concrete
		)
		add(
			"UpperVolume",
			Vector3.new(w * 0.58, 6, d * 0.53),
			CFrame.new(-w * 0.16, 13, -d * 0.17),
			COLORS.concrete,
			Enum.Material.Concrete
		)
		add(
			"Roofline",
			Vector3.new(w - 1, 0.6, d * 0.62),
			CFrame.new(0, 10.3, -d * 0.17),
			COLORS.charcoal,
			Enum.Material.Metal
		)
		add(
			"UpperRoof",
			Vector3.new(w * 0.62, 0.6, d * 0.56),
			CFrame.new(-w * 0.16, 16.3, -d * 0.17),
			COLORS.charcoal,
			Enum.Material.Metal
		)
		add(
			"Glazing",
			Vector3.new(w * 0.55, 5.5, 0.18),
			CFrame.new(w * 0.08, 5.3, d * 0.12),
			COLORS.glass,
			Enum.Material.Glass,
			false
		)
		add(
			"Door",
			Vector3.new(2.4, 6, 0.2),
			CFrame.new(-w * 0.34, 4, d * 0.12),
			COLORS.wood,
			Enum.Material.Wood,
			false
		)
		add(
			"Courtyard",
			Vector3.new(w * 0.76, 0.25, d * 0.25),
			CFrame.new(0, 1.13, d * 0.35),
			COLORS.warm,
			Enum.Material.Concrete,
			false
		)
		add(
			"Garden",
			Vector3.new(w * 0.18, 1.1, d * 0.15),
			CFrame.new(w * 0.3, 1.7, d * 0.35),
			COLORS.green,
			Enum.Material.Grass,
			false
		)
	end,
	corner_studio = function(add, w, d)
		add(
			"Plinth",
			Vector3.new(w - 0.6, 1, d - 0.6),
			CFrame.new(0, 0.5, 0),
			COLORS.charcoal,
			Enum.Material.Concrete
		)
		add(
			"StudioVolume",
			Vector3.new(w - 1.8, 11, d - 2),
			CFrame.new(0, 6.5, 0),
			COLORS.concrete,
			Enum.Material.Concrete
		)
		add(
			"FrontGlass",
			Vector3.new(w - 3, 7.4, 0.2),
			CFrame.new(0, 5.8, (d - 2) / 2 + 0.11),
			COLORS.glass,
			Enum.Material.Glass,
			false
		)
		add(
			"SideGlass",
			Vector3.new(0.2, 7.4, d * 0.55),
			CFrame.new((w - 1.8) / 2 + 0.11, 5.8, 0),
			COLORS.glass,
			Enum.Material.Glass,
			false
		)
		add(
			"Canopy",
			Vector3.new(w - 1, 0.6, 2),
			CFrame.new(0, 10.5, d / 2 - 1.1),
			COLORS.charcoal,
			Enum.Material.Metal
		)
		add(
			"Roof",
			Vector3.new(w - 1, 0.8, d - 1),
			CFrame.new(0, 12.4, 0),
			COLORS.charcoal,
			Enum.Material.Metal
		)
		add(
			"SignBand",
			Vector3.new(w * 0.48, 1.1, 0.25),
			CFrame.new(0, 9.3, d / 2 - 0.8),
			COLORS.warm,
			Enum.Material.SmoothPlastic,
			false
		)
		add(
			"Mullion",
			Vector3.new(0.3, 7.4, 0.25),
			CFrame.new(0, 5.8, (d - 2) / 2 + 0.22),
			COLORS.charcoal,
			Enum.Material.Metal,
			false
		)
	end,
	urban_workshop = function(add, w, d)
		add(
			"Plinth",
			Vector3.new(w - 0.6, 1, d - 0.6),
			CFrame.new(0, 0.5, 0),
			COLORS.charcoal,
			Enum.Material.Concrete
		)
		add(
			"Workshop",
			Vector3.new(w - 1.8, 11, d - 1.8),
			CFrame.new(0, 6.5, 0),
			COLORS.concrete,
			Enum.Material.Concrete
		)
		add(
			"Roof",
			Vector3.new(w - 1, 0.8, d - 1),
			CFrame.new(0, 12.4, 0),
			COLORS.charcoal,
			Enum.Material.Metal
		)
		add(
			"ServiceDoor",
			Vector3.new(w * 0.36, 7, 0.2),
			CFrame.new(-w * 0.18, 4.5, (d - 1.8) / 2 + 0.11),
			COLORS.charcoal,
			Enum.Material.Metal,
			false
		)
		add(
			"OfficeGlazing",
			Vector3.new(w * 0.3, 4, 0.2),
			CFrame.new(w * 0.27, 6, (d - 1.8) / 2 + 0.11),
			COLORS.glass,
			Enum.Material.Glass,
			false
		)
		add(
			"RoofPlant",
			Vector3.new(w * 0.25, 2.2, d * 0.25),
			CFrame.new(-w * 0.18, 13.9, 0),
			COLORS.charcoal,
			Enum.Material.Metal
		)
		add(
			"Accent",
			Vector3.new(w - 2, 0.5, 0.25),
			CFrame.new(0, 10.8, (d - 1.8) / 2 + 0.2),
			COLORS.warm,
			Enum.Material.SmoothPlastic,
			false
		)
	end,
	planter = function(add, w, d)
		add(
			"PlanterBox",
			Vector3.new(w - 0.6, 1.4, d - 0.6),
			CFrame.new(0, 0.7, 0),
			COLORS.charcoal,
			Enum.Material.Concrete
		)
		add(
			"Foliage",
			Vector3.new(w - 1.1, 1.5, d - 1.1),
			CFrame.new(0, 1.9, 0),
			COLORS.green,
			Enum.Material.Grass,
			false
		)
		add(
			"FoliageTop",
			Vector3.new(w - 1.7, 0.6, d - 1.7),
			CFrame.new(0, 2.9, 0),
			COLORS.green,
			Enum.Material.Grass,
			false
		)
	end,
}

-- Plots are world-aligned in CityWorldConfig. The ground is 0.6 studs high,
-- centred at y=0.3 in CityWorldBuilder; Grid.pivot places at its top surface.
function BuildingModels.pivot(plotId: string, record: any): CFrame
	local plot = CityWorldConfig.getPlotDefinition(plotId)
	local def = Catalog.get(record.id)
	assert(plot ~= nil and def ~= nil, "invalid building pivot inputs")
	local x, y, z, yaw = Grid.pivot(
		record.x,
		record.z,
		def.width,
		def.depth,
		record.r,
		plot.gridCellSize,
		plot.sizeX,
		0.6,
		plot.sizeZ
	)
	return CFrame.new(plot.center.x, 0.3, plot.center.z)
		* CFrame.new(x, y, z)
		* CFrame.Angles(0, yaw, 0)
end

function BuildingModels.create(id: string, ghost: boolean): Model
	local def = Catalog.get(id)
	assert(def ~= nil, "unknown blueprint")
	local build = builders[def.modelKey]
	assert(build ~= nil, "missing procedural model")
	local model = Instance.new("Model")
	model.Name = id
	local anchor = Instance.new("Part")
	anchor.Name = "Pivot"
	anchor.Size = Vector3.new(0.1, 0.1, 0.1)
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Parent = model
	model.PrimaryPart = anchor
	local function add(
		name: string,
		size: Vector3,
		cf: CFrame,
		color: Color3,
		material: Enum.Material,
		collidable: boolean?
	)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.CFrame = cf
		part.Color = color
		part.Material = material
		part.Anchored = true
		part.CanCollide = not ghost and collidable ~= false
		part.CanTouch = not ghost and collidable ~= false
		part.CanQuery = not ghost
		part.Transparency = if ghost then 0.55 else 0
		part.Parent = model
	end
	local ok, err = pcall(function(): any
		build(add, def.width * 4, def.depth * 4)
		return nil
	end)
	if not ok then
		model:Destroy()
		error(err)
	end
	return model
end

return table.freeze(BuildingModels)
