--!nonstrict
return function(dm, describe, expect)
	local client = dm.StarterPlayer.StarterPlayerScripts.Client
	local hudModule = dm.requireModule(client.UI.BuildingHud)
	describe("Building HUD", function(it)
		it("mounts category cards, locked state, touch controls and callbacks", function()
			local holder = dm.Instance.new("Folder", dm.workspace)
			local calls = { opened = 0, selected = nil, rotation = 0, confirmed = 0, cancelled = 0 }
			local hud = hudModule.mount(holder, {
				onOpen = function()
					calls.opened += 1
				end,
				onSelect = function(id)
					calls.selected = id
				end,
				onRemove = function() end,
				onRotate = function(r)
					calls.rotation += r
				end,
				onConfirm = function()
					calls.confirmed += 1
				end,
				onCancel = function()
					calls.cancelled += 1
				end,
			})
			local gui = holder:FindFirstChild("MCT_BuildingHud")
			expect.truthy(gui ~= nil)
			hud:resize(dm.Vector2.new(360, 640))
			gui.BUILD.MouseButton1Click:Fire()
			expect.equal(calls.opened, 1)
			expect.truthy(gui.Catalogue.Visible)
			hud:setState({ cityLayout = { pieces = {}, nextUid = 1 }, unlockedBlueprints = {} })
			local scroll = gui.Catalogue.Blueprints
			local home = nil
			for _, child in scroll:GetChildren() do
				if child:IsA("TextButton") and string.find(child.Text, "Courtyard Home") then
					home = child
				end
			end
			expect.truthy(home ~= nil)
			home.MouseButton1Click:Fire()
			expect.equal(calls.selected, "courtyard_home")
			gui.Catalogue.Categories.Industry.MouseButton1Click:Fire()
			local locked = nil
			for _, child in scroll:GetChildren() do
				if child:IsA("TextButton") and string.find(child.Text, "Urban Workshop") then
					locked = child
				end
			end
			expect.truthy(locked ~= nil)
			expect.truthy(string.find(locked.Text, "LOCKED") ~= nil)
			locked.MouseButton1Click:Fire()
			expect.equal(calls.selected, "courtyard_home")
			hud:setPlacement(true)
			expect.truthy(gui.PlacementControls.Visible)
			expect.falsy(gui.Catalogue.Visible)
			local controls = gui.PlacementControls
			expect.equal(controls.PLACE.Size.Y.Offset, 48)
			expect.equal(controls.CANCEL.Size.Y.Offset, 48)
			controls.PLACE.MouseButton1Click:Fire()
			controls.CANCEL.MouseButton1Click:Fire()
			expect.equal(calls.confirmed, 1)
			expect.equal(calls.cancelled, 1)
			hud:destroy()
			expect.equal(holder:FindFirstChild("MCT_BuildingHud"), nil)
			holder:Destroy()
		end)
	end)
end
