--!strict
-- Creates detached models for BuildingTransactions. Nothing is made authoritative
-- until attach is called inside the non-yielding profile mutation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local BuildingModels = require(Shared.Buildings.BuildingModels)
local BuildingTransactions = require(script.Parent.Parent.Services.BuildingTransactions)

local BuildingRenderer = {}

-- plotRefs are from CityWorldBuilder, not supplied by a client. The renderer does
-- not determine ownership; that remains the transaction coordinator's job.
function BuildingRenderer.create(plotRefs: { [string]: any }): BuildingTransactions.Renderer
	local renderer = {}
	function renderer.prepare(
		_self: any,
		plotId: string,
		record: any
	): BuildingTransactions.PreparedModel
		local ref = plotRefs[plotId]
		assert(ref ~= nil and ref.plotModel ~= nil, "plot model unavailable")
		local model = BuildingModels.create(record.id, false)
		local ok, err = pcall(function()
			model.Name = "Building_" .. tostring(record.uid)
			model:PivotTo(BuildingModels.pivot(plotId, record))
		end)
		if not ok then
			model:Destroy()
			error(err)
		end
		-- "ghost" in BuildingModels terms is the translucent local preview. A server
		-- model is never a preview, but the same chassis is reused for undo redo.
		local prepared = {}
		function prepared.attach(_prepared: any)
			assert(ref.plotModel.Parent ~= nil, "plot model is no longer available")
			model.Parent = ref.plotModel
		end
		-- Detach keeps the model alive for redo; destroy is for rollback and release.
		function prepared.detach(_prepared: any)
			model.Parent = nil
		end
		-- Relocate in place using the same pivot maths as creation so the rendered
		-- model cannot drift from the authoritative saved record.
		function prepared.move(_prepared: any, nextRecord: any)
			model:PivotTo(BuildingModels.pivot(plotId, nextRecord))
		end
		function prepared.destroy(_prepared: any)
			model:Destroy()
		end
		return prepared
	end
	return renderer
end

return table.freeze(BuildingRenderer)
