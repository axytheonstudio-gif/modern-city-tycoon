--!nonstrict
return function(dm, describe, expect)
	describe("Bootstrap protocol compatibility", function(it)
		it(
			"uses matching Phase 2.1 versions with the existing validated status handshake",
			function()
				local serverSource = dm.readSource("src/server/init.server.luau")
				local clientSource = dm.readSource("src/client/init.client.luau")
				local serverVersion =
					string.match(serverSource, 'local PROTOCOL_VERSION = "([^"]+)"')
				local clientVersion =
					string.match(clientSource, 'local PROTOCOL_VERSION = "([^"]+)"')
				expect.equal(serverVersion, "0.4.0-phase2.1")
				expect.equal(clientVersion, serverVersion)
				expect.truthy(
					string.find(
						serverSource,
						"clientMatches = (clientProtocol == PROTOCOL_VERSION)",
						1,
						true
					)
				)
				expect.truthy(
					string.find(
						clientSource,
						'ClientNet.invokeServer("GetServerStatus", PROTOCOL_VERSION)',
						1,
						true
					)
				)
				local serverNet = dm.requireModule(dm.ServerScriptService.Server.Net.ServerNet)
				local dispatcher = serverNet.createDispatcher({
					clock = dm.getClock,
					onSecurityWarning = function() end,
				})
				dispatcher:onFunction("GetServerStatus", function(_player, version)
					return {
						serverProtocol = serverVersion,
						clientMatches = version == serverVersion,
					}
				end)
				local player = dm.createMockPlayer(7191, "ProtocolTester")
				local match = dispatcher:dispatchFunction("GetServerStatus", player, clientVersion)
				expect.truthy(match.ok)
				expect.truthy(match.value.clientMatches)
				dm.advanceClock(2)
				local mismatch =
					dispatcher:dispatchFunction("GetServerStatus", player, "0.2.0-phase1")
				expect.truthy(mismatch.ok)
				expect.falsy(mismatch.value.clientMatches)
				player:Destroy()
			end
		)
	end)
end
