--!nonstrict
return function(dm, describe, expect)
	local buildings = dm.ReplicatedStorage.Shared.Buildings
	local catalog = dm.requireModule(buildings.BlueprintCatalog)
	local models = dm.requireModule(buildings.BuildingModels)

	describe("Original procedural building geometry", function(it)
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
