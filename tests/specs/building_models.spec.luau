--!nonstrict
return function(dm, describe, expect)
	local buildings = dm.ReplicatedStorage.Shared.Buildings
	local catalog = dm.requireModule(buildings.BlueprintCatalog)
	local models = dm.requireModule(buildings.BuildingModels)
	local world = dm.requireModule(dm.ReplicatedStorage.Shared.World.CityWorldConfig)

	describe("Original procedural building geometry", function(it)
		it("uses the Paddock pivot and orientation on every plot", function()
			for _, plot in world.PLOTS do
				for r = 0, 3 do
					local cf =
						models.pivot(plot.plotId, { id = "courtyard_home", x = 2, z = 3, r = r })
					local width, depth = if r % 2 == 0 then 5 else 4, if r % 2 == 0 then 4 else 5
					expect.truthy(
						math.abs(cf.X - (plot.bounds.minX + (2 + width / 2) * 4)) < 0.00001
					)
					expect.truthy(
						math.abs(cf.Z - (plot.bounds.minZ + (3 + depth / 2) * 4)) < 0.00001
					)
					expect.truthy(math.abs(cf.Y - 0.6) < 0.00001)
					expect.truthy(math.abs(cf.RightVector.X - math.cos(r * math.pi / 2)) < 0.00001)
					expect.truthy(math.abs(cf.RightVector.Z + math.sin(r * math.pi / 2)) < 0.00001)
				end
			end
		end)

		it(
			"builds bounded anchored geometry for each catalogue entry and a noninteractive ghost",
			function()
				for _, def in catalog.list() do
					for _, isGhost in { false, true } do
						local model = models.create(def.id, isGhost)
						expect.truthy(model.PrimaryPart ~= nil)
						local parts = model:GetChildren()
						expect.truthy(#parts >= 4)
						expect.truthy(#parts <= 16)
						for _, part in parts do
							expect.truthy(part.Anchored)
							if part.Name ~= "Pivot" then
								expect.truthy(
									math.abs(part.CFrame.X) + part.Size.X / 2 <= def.width * 2
								)
								expect.truthy(
									math.abs(part.CFrame.Z) + part.Size.Z / 2 <= def.depth * 2
								)
								expect.truthy(part.CFrame.Y + part.Size.Y / 2 <= def.height)
								if isGhost then
									expect.falsy(part.CanCollide)
									expect.falsy(part.CanTouch)
									expect.falsy(part.CanQuery)
									expect.equal(part.Transparency, 0.55)
								end
							end
						end
						model:Destroy()
					end
				end
			end
		)
	end)
end
