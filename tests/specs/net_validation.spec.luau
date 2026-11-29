--!nonstrict
return function(dm, describe, expect)
	local Shared = dm.ReplicatedStorage.Shared
	local Server = dm.ServerScriptService.Server

	local Validators = dm.requireModule(Shared.Net.Validators)
	local Contract = dm.requireModule(Shared.Net.Contract)
	local ServerNet = dm.requireModule(Server.Net.ServerNet)

	describe("Net Validators & Contract Security", function(it)
		it("rejects NaN, infinity, fractions, and >2^53 integers", function()
			local check = Validators.safeInteger(0, 1000)
			expect.truthy((check(0)))
			expect.truthy((check(1000)))
			expect.falsy((check(-1)))
			expect.falsy((check(12.5)))
			expect.falsy((check(0 / 0)))
			expect.falsy((check(math.huge)))
			expect.falsy((check("100")))

			local bigCheck = Validators.safeInteger(nil, nil)
			expect.falsy((bigCheck(9007199254740992 * 2)))
		end)

		it(
			"validates identifiers, bounded strings, and rejects null bytes or extra args",
			function()
				local idCheck = Validators.identifier(24)
				expect.truthy((idCheck("bakery_tier_1")))
				expect.falsy((idCheck("")))
				expect.falsy((idCheck("bad space")))
				expect.falsy((idCheck("../exploit")))

				local strCheck = Validators.boundedString(1, 16)
				expect.truthy((strCheck("0.1.0")))
				expect.falsy((strCheck("abc\0def")))

				local okExtra =
					Validators.validateArgs({ idCheck }, 2, "valid_id", "injected_extra")
				expect.falsy(okExtra)
			end
		)

		it(
			"forbids unvalidated ClientToServer endpoints and ServerToClient RemoteFunctions",
			function()
				expect.throws(function()
					Contract.validateDefinitions({
						BadEvent = {
							kind = "Event",
							direction = "ClientToServer",
						},
					})
				end)

				expect.throws(function()
					Contract.validateDefinitions({
						BadReverseInvoke = {
							kind = "Function",
							direction = "ServerToClient",
						},
					})
				end)
			end
		)

		it(
			"enforces validation, per-player isolated token-bucket rate limits, and RemoteFunction re-entrancy guards",
			function()
				local now = 100.0
				local endpoints = Contract.validateDefinitions({
					PingItem = {
						kind = "Event",
						direction = "ClientToServer",
						argValidators = { Validators.identifier(32), Validators.quarterTurn() },
						rateLimit = { capacity = 2, refillPerSecond = 1 },
					},
					QueryCost = {
						kind = "Function",
						direction = "ClientToServer",
						argValidators = { Validators.identifier(32) },
						rateLimit = { capacity = 3, refillPerSecond = 1 },
						allowConcurrentInvoke = false,
					},
				})

				local dispatcher = ServerNet.createDispatcher({
					endpoints = endpoints,
					clock = function()
						return now
					end,
					onSecurityWarning = function() end,
				})

				local receivedCount = 0
				dispatcher:onEvent("PingItem", function(_player, _id, _rot)
					receivedCount += 1
				end)

				local playerA = { UserId = 42, Name = "SpammerA" }
				local playerB = { UserId = 99, Name = "LegitB" }

				-- Malformed payloads are dropped before consuming rate-limit tokens
				expect.falsy(dispatcher:dispatchEvent("PingItem", playerA, "bad id!", 0))
				expect.falsy(dispatcher:dispatchEvent("PingItem", playerA, "road_straight", 9))
				expect.falsy(
					dispatcher:dispatchEvent("PingItem", playerA, "road_straight", 1, "extra")
				)
				expect.equal(receivedCount, 0)

				-- Player A exhausts burst capacity (2); 3rd is rate-limited
				expect.truthy(dispatcher:dispatchEvent("PingItem", playerA, "road_straight", 1))
				expect.truthy(dispatcher:dispatchEvent("PingItem", playerA, "road_straight", 2))
				expect.falsy(dispatcher:dispatchEvent("PingItem", playerA, "road_straight", 3))
				expect.equal(receivedCount, 2)

				-- Per-player isolation: Player B is unaffected by Player A's exhausted bucket
				expect.truthy(dispatcher:dispatchEvent("PingItem", playerB, "road_corner", 0))
				expect.equal(receivedCount, 3)

				-- Advance simulated clock by 1.1s to refill 1 token for Player A
				now += 1.1
				expect.truthy(dispatcher:dispatchEvent("PingItem", playerA, "road_straight", 0))
				expect.equal(receivedCount, 4)

				-- Test RemoteFunction validation, error containment, and re-entrancy lock
				local nestedAttemptResult = nil
				dispatcher:onFunction("QueryCost", function(player, itemId)
					if itemId == "trigger_reentry" then
						nestedAttemptResult =
							dispatcher:dispatchFunction("QueryCost", player, "nested")
					elseif itemId == "throw_err" then
						error("internal db failure")
					end
					return { id = itemId, serverAuthoritativeCost = 250 }
				end)

				local badFnRes = dispatcher:dispatchFunction("QueryCost", playerA, 12345)
				expect.falsy(badFnRes.ok)
				expect.equal(badFnRes.err, "invalid_request")

				local errFnRes = dispatcher:dispatchFunction("QueryCost", playerA, "throw_err")
				expect.falsy(errFnRes.ok)
				expect.equal(errFnRes.err, "internal_error")

				local okFnRes = dispatcher:dispatchFunction("QueryCost", playerA, "trigger_reentry")
				expect.truthy(okFnRes.ok)
				expect.equal(okFnRes.value.serverAuthoritativeCost, 250)
				expect.truthy(nestedAttemptResult ~= nil)
				expect.falsy(nestedAttemptResult.ok)
				expect.equal(nestedAttemptResult.err, "busy")

				local stats = dispatcher:getTelemetry()
				expect.equal(stats.accepted, 6)
				expect.equal(stats.rejectedValidation, 4)
				expect.equal(stats.rejectedRateLimit, 1)
				expect.equal(stats.rejectedReentrancy, 1)
				expect.equal(stats.handlerErrors, 1)
			end
		)

		it(
			"mounts live MCT_Remotes instances via ServerNet.init() and enforces end-to-end validation, rate limits, and PlayerRemoving cleanup",
			function()
				ServerNet.init()

				local remotesFolder =
					dm.ReplicatedStorage:FindFirstChild(Contract.REMOTES_FOLDER_NAME)
				expect.truthy(remotesFolder ~= nil and remotesFolder:IsA("Folder"))

				local clientReadyRemote = remotesFolder:FindFirstChild("ClientReady")
				local snapshotRemote = remotesFolder:FindFirstChild("ProfileSnapshot")
				local statusRemoteFn = remotesFolder:FindFirstChild("GetServerStatus")

				expect.truthy(clientReadyRemote ~= nil and clientReadyRemote:IsA("RemoteEvent"))
				expect.truthy(snapshotRemote ~= nil and snapshotRemote:IsA("RemoteEvent"))
				expect.truthy(statusRemoteFn ~= nil and statusRemoteFn:IsA("RemoteFunction"))

				local readyCount = 0
				ServerNet.onEvent("ClientReady", function(_plr)
					readyCount += 1
				end)
				ServerNet.onFunction("GetServerStatus", function(_plr, clientVersion: string)
					return { okVersion = clientVersion, serverClock = dm.getClock() }
				end)

				local netPlr = dm.createMockPlayer(707, "NetTester")

				-- ClientReady expects 0 args: injected extra arguments are dropped before rate-limiting
				clientReadyRemote:SimulateClientFire(netPlr, "unexpected_extra_arg")
				clientReadyRemote:SimulateClientFire(netPlr, 9999)
				expect.equal(readyCount, 0)

				-- ClientReady capacity = 2: first 2 valid fires accepted, 3rd burst fire rate-limited
				clientReadyRemote:SimulateClientFire(netPlr)
				clientReadyRemote:SimulateClientFire(netPlr)
				clientReadyRemote:SimulateClientFire(netPlr)
				expect.equal(readyCount, 2)

				-- GetServerStatus (boundedString(1, 32)): rejects null byte, empty string, and extra args
				local badNullRes = statusRemoteFn:SimulateClientInvoke(netPlr, "bad\0ver")
				expect.falsy(badNullRes.ok)
				expect.equal(badNullRes.err, "invalid_request")

				local badExtraRes = statusRemoteFn:SimulateClientInvoke(netPlr, "0.1.0", "extra")
				expect.falsy(badExtraRes.ok)
				expect.equal(badExtraRes.err, "invalid_request")

				local okStatusRes = statusRemoteFn:SimulateClientInvoke(netPlr, "0.1.0")
				expect.truthy(okStatusRes.ok)
				expect.equal(okStatusRes.value.okVersion, "0.1.0")
				expect.truthy(type(okStatusRes.value.serverClock) == "number")

				-- ServerToClient outbound fireClient works for declared ServerToClient RemoteEvent
				ServerNet.fireClient("ProfileSnapshot", netPlr, { cash = 500 })
				expect.equal(#snapshotRemote.__clientDeliveries, 1)
				expect.equal(snapshotRemote.__clientDeliveries[1].target, netPlr)

				-- PlayerRemoving purges rate-limit bucket state cleanly
				dm.Players.PlayerRemoving:Fire(netPlr)
				netPlr:Destroy()
			end
		)
	end)
end
