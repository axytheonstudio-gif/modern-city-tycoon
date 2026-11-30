--!nonstrict
return function(dm, describe, expect)
	local Server = dm.ServerScriptService.Server
	local ServiceRegistry = dm.requireModule(Server.Core.ServiceRegistry)

	describe("Typed ServiceRegistry Lifecycle", function(it)
		it(
			"orders Init/Start by Priority descending and reverses OnPlayerRemoving teardown",
			function()
				local events: { string } = {}
				local registry = ServiceRegistry.create()

				registry:register({
					Name = "EconomyStub",
					Priority = 10,
					Init = function()
						table.insert(events, "init:EconomyStub")
					end,
					Start = function()
						table.insert(events, "start:EconomyStub")
					end,
					OnPlayerAdded = function(_self, player)
						table.insert(events, "join:EconomyStub:" .. player.Name)
					end,
					OnPlayerRemoving = function(_self, player)
						table.insert(events, "leave:EconomyStub:" .. player.Name)
					end,
				})

				registry:register({
					Name = "DataStub",
					Priority = 100,
					Init = function()
						table.insert(events, "init:DataStub")
					end,
					Start = function()
						table.insert(events, "start:DataStub")
					end,
					OnPlayerAdded = function(_self, player)
						table.insert(events, "join:DataStub:" .. player.Name)
					end,
					OnPlayerRemoving = function(_self, player)
						table.insert(events, "leave:DataStub:" .. player.Name)
					end,
				})

				registry:boot()
				local fakePlayer = { UserId = 1, Name = "Mayor" }
				registry:dispatchPlayerAdded(fakePlayer)
				registry:dispatchPlayerRemoving(fakePlayer)

				local expected = {
					"init:DataStub",
					"init:EconomyStub",
					"start:DataStub",
					"start:EconomyStub",
					"join:DataStub:Mayor",
					"join:EconomyStub:Mayor",
					-- Teardown MUST flush gameplay services before DataStub closes session:
					"leave:EconomyStub:Mayor",
					"leave:DataStub:Mayor",
				}

				expect.equal(#events, #expected)
				for i = 1, #expected do
					expect.equal(events[i], expected[i], "step " .. tostring(i))
				end

				-- Post-boot registration is rejected
				expect.throws(function()
					registry:register({ Name = "LateService" })
				end)
			end
		)
	end)
end
