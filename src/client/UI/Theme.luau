--!strict
--[[
	Theme.luau — Provisional Vide UI design tokens & cross-platform touch rules.
	Enforces >= 48px touch targets across mobile/tablet interfaces alongside PC layouts.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage:WaitForChild("Packages")
local Vide = require(Packages.Vide)

local Theme = {
	Vide = Vide,
	MinTouchTargetPx = 48,
	CornerRadiusPx = 10,
	Palette = table.freeze({
		SurfacePrimary = Color3.fromRGB(18, 22, 31),
		SurfaceElevated = Color3.fromRGB(28, 34, 48),
		AccentGold = Color3.fromRGB(245, 190, 65),
		AccentEmerald = Color3.fromRGB(46, 204, 113),
		AccentDanger = Color3.fromRGB(231, 76, 60),
		TextPrimary = Color3.fromRGB(244, 247, 252),
		TextMuted = Color3.fromRGB(162, 173, 194),
	}),
}

return table.freeze(Theme)
