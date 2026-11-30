--!strict
--[[
	RateLimiter.luau — Per-player, per-endpoint token-bucket rate limiter.
	Deterministic with injectable clock so CI unit tests verify burst & refill behavior.
]]

export type RatePolicy = {
	capacity: number,
	refillPerSecond: number,
}

type Bucket = {
	tokens: number,
	lastRefillAt: number,
}

export type RateLimiter = {
	consume: (self: RateLimiter, userId: number, endpoint: string, policy: RatePolicy) -> boolean,
	forgetPlayer: (self: RateLimiter, userId: number) -> (),
	reset: (self: RateLimiter) -> (),
}

local RateLimiter = {}
RateLimiter.__index = RateLimiter

type RateLimiterInternal = typeof(setmetatable(
	{} :: {
		_clock: () -> number,
		_buckets: { [number]: { [string]: Bucket } },
	},
	RateLimiter
))

function RateLimiter.new(clockFn: (() -> number)?): RateLimiter
	local self: RateLimiterInternal = setmetatable({
		_clock = clockFn or os.clock,
		_buckets = {},
	}, RateLimiter)
	return (self :: any) :: RateLimiter
end

function RateLimiter.consume(
	self: RateLimiter,
	userId: number,
	endpoint: string,
	policy: RatePolicy
): boolean
	local internal = (self :: any) :: RateLimiterInternal
	local now = internal._clock()

	local playerBuckets = internal._buckets[userId]
	if playerBuckets == nil then
		playerBuckets = {}
		internal._buckets[userId] = playerBuckets
	end

	local bucket = playerBuckets[endpoint]
	if bucket == nil then
		bucket = {
			tokens = policy.capacity,
			lastRefillAt = now,
		}
		playerBuckets[endpoint] = bucket
	else
		local elapsed = math.max(0, now - bucket.lastRefillAt)
		if elapsed > 0 then
			bucket.tokens =
				math.min(policy.capacity, bucket.tokens + elapsed * policy.refillPerSecond)
			bucket.lastRefillAt = now
		end
	end

	if bucket.tokens < 1 then
		return false
	end

	bucket.tokens -= 1
	return true
end

function RateLimiter.forgetPlayer(self: RateLimiter, userId: number)
	local internal = (self :: any) :: RateLimiterInternal
	internal._buckets[userId] = nil
end

function RateLimiter.reset(self: RateLimiter)
	local internal = (self :: any) :: RateLimiterInternal
	table.clear(internal._buckets)
end

return table.freeze(RateLimiter)
