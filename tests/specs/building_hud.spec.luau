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

		-- Regression coverage: the HUD must render server counts immediately and must
		-- never request an undo/redo the server would have to reject.
		it("renders history counts and blocks unavailable undo and redo", function()
			local holder = dm.Instance.new("Folder", dm.workspace)
			local calls = { undo = 0, redo = 0 }
			local hud = hudModule.mount(holder, {
				onOpen = function() end,
				onSelect = function() end,
				onRemove = function() end,
				onMove = function() end,
				onInspect = function() end,
				onInspectAtPointer = function() end,
				onRotate = function() end,
				onConfirm = function() end,
				onCancel = function() end,
				onUndo = function()
					calls.undo += 1
				end,
				onRedo = function()
					calls.redo += 1
				end,
			})
			local gui = holder:FindFirstChild("MCT_BuildingHud")
			local undo = gui.HistoryControls.UNDO
			local redo = gui.HistoryControls.REDO

			-- Empty stacks: the count is still visible, so "unavailable" is explicit.
			hud:setState({
				cityLayout = { pieces = {}, nextUid = 1 },
				unlockedBlueprints = {},
				history = { undo = 0, redo = 0, sequence = 0 },
			})
			expect.equal(undo.Text, "UNDO (0)")
			expect.equal(redo.Text, "REDO (0)")
			undo.MouseButton1Click:Fire()
			redo.MouseButton1Click:Fire()
			expect.equal(calls.undo, 0, "an empty undo stack must not request work")
			expect.equal(calls.redo, 0, "an empty redo stack must not request work")

			-- Counts arriving from a mutation update the labels without a full refresh.
			hud:setHistory({ undo = 3, redo = 1, sequence = 7 })
			expect.equal(undo.Text, "UNDO (3)")
			expect.equal(redo.Text, "REDO (1)")
			expect.equal(hud:getSequence(), 7, "the HUD must report the server sequence")
			undo.MouseButton1Click:Fire()
			redo.MouseButton1Click:Fire()
			expect.equal(calls.undo, 1)
			expect.equal(calls.redo, 1)

			-- Back to empty: the buttons block again rather than trusting a stale press.
			hud:setHistory({ undo = 0, redo = 0, sequence = 9 })
			undo.MouseButton1Click:Fire()
			redo.MouseButton1Click:Fire()
			expect.equal(calls.undo, 1)
			expect.equal(calls.redo, 1)

			-- setState also refreshes counts, so a re-read cannot leave them stale.
			hud:setState({
				cityLayout = { pieces = {}, nextUid = 1 },
				unlockedBlueprints = {},
				history = { undo = 2, redo = 2, sequence = 11 },
			})
			expect.equal(undo.Text, "UNDO (2)")
			expect.equal(redo.Text, "REDO (2)")

			hud:destroy()
			holder:Destroy()
		end)

		-- Touch accessibility: the per-building actions are the only way to move,
		-- inspect or remove a building, so they must meet the 48 px minimum and must
		-- not overlap each other or the card's text rows.
		it("sizes owned-building controls to the minimum touch target", function()
			local holder = dm.Instance.new("Folder", dm.workspace)
			local calls = { move = 0, inspect = 0, remove = 0 }
			local hud = hudModule.mount(holder, {
				onOpen = function() end,
				onSelect = function() end,
				onRemove = function()
					calls.remove += 1
				end,
				onMove = function()
					calls.move += 1
				end,
				onInspect = function()
					calls.inspect += 1
				end,
				onInspectAtPointer = function() end,
				onRotate = function() end,
				onConfirm = function() end,
				onCancel = function() end,
				onUndo = function() end,
				onRedo = function() end,
			})
			local gui = holder:FindFirstChild("MCT_BuildingHud")
			local minimum = hudModule.MIN_TOUCH_TARGET
			expect.equal(minimum, 48, "the documented minimum touch target is 48 px")

			hud:setState({
				cityLayout = {
					pieces = {
						{ uid = 1, id = "courtyard_home", x = 0, z = 0, r = 0, tier = 1 },
						{ uid = 2, id = "planter", x = 8, z = 0, r = 0, tier = 1 },
					},
					nextUid = 3,
				},
				unlockedBlueprints = {},
				history = { undo = 2, redo = 0, sequence = 2 },
			})
			-- Owned cards live behind the "My City" category tab.
			local myCity = nil
			for _, child in gui.Catalogue.Categories:GetChildren() do
				if child:IsA("TextButton") and child.Text == "My City" then
					myCity = child
				end
			end
			expect.truthy(myCity ~= nil, "My City tab missing")
			myCity.MouseButton1Click:Fire()

			local checked = 0
			for _, card in gui.Catalogue.Blueprints:GetChildren() do
				if string.sub(card.Name, 1, 6) == "Owned_" then
					checked += 1
					local cardHeight = card.Size.Y.Offset
					local seen = {}
					for _, child in card:GetChildren() do
						if child:IsA("TextButton") then
							-- Every action button meets the minimum target.
							expect.truthy(
								child.Size.Y.Offset >= minimum,
								string.format(
									"%s is %d px tall, needs %d",
									child.Name,
									child.Size.Y.Offset,
									minimum
								)
							)
							-- ...and is fully contained by the card.
							expect.truthy(
								child.Position.Y.Offset + child.Size.Y.Offset <= cardHeight,
								child.Name .. " overflows the card"
							)
							table.insert(seen, child)
						end
					end
					expect.equal(#seen, 3, "each card exposes MOVE, INFO and REMOVE")
					-- The three actions share one row without overlapping: each starts at
					-- or after the previous one ends.
					table.sort(seen, function(a, b)
						return a.Position.X.Scale < b.Position.X.Scale
					end)
					for index = 1, #seen - 1 do
						local left = seen[index]
						local right = seen[index + 1]
						local leftEnd = left.Position.X.Scale + left.Size.X.Scale
						expect.truthy(
							leftEnd <= right.Position.X.Scale + 0.001,
							string.format("%s overlaps %s", left.Name, right.Name)
						)
						-- Same row, so vertical extent is identical.
						expect.equal(left.Position.Y.Offset, right.Position.Y.Offset)
					end
					-- No button may sit on top of the title/meta rows.
					for _, child in seen do
						expect.truthy(
							child.Position.Y.Offset >= 26,
							child.Name .. " overlaps the card's text rows"
						)
					end
				end
			end
			expect.equal(checked, 2, "both owned buildings render a card")

			-- The controls still route to their callbacks after the resize.
			for _, card in gui.Catalogue.Blueprints:GetChildren() do
				if card.Name == "Owned_1" then
					for _, child in card:GetChildren() do
						if child:IsA("TextButton") and child.Name == "MOVE" then
							child.MouseButton1Click:Fire()
						end
					end
				end
			end
			expect.equal(calls.move, 1, "the resized control must still work")

			hud:destroy()
			holder:Destroy()
		end)
	end)
end
