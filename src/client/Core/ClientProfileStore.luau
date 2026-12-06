--!strict
--[[
	ClientProfileStore.luau — Defensive client-side cache of server-issued
	ProfileSnapshot payloads, exposed as Vide reactive sources for HUDs.

	Clients NEVER mutate authoritative state here: every snapshot is validated,
	deep-copied on ingest, and copied again on read. Malformed or partial payloads
	are rejected without clobbering the last known good state.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Packages = ReplicatedStorage:WaitForChild("Packages")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local ProfileSchema = require(Shared.Data.ProfileSchema)
local TableUtil = require(Packages.TableUtil)
local Theme = require(script.Parent.Parent.UI.Theme)

local Vide = Theme.Vide

local loadedSource = Vide.source(false)
local cashSource = Vide.source(0)
local lifetimeCashSource = Vide.source(0)
local levelSource = Vide.source(1)
local xpSource = Vide.source(0)
local snapshotSource = Vide.source(nil :: ProfileSchema.ClientProfileSnapshot?)
local listeners: { [() -> ()]: boolean } = {}

local ClientProfileStore = {}

function ClientProfileStore.applySnapshot(candidate: any): boolean
	if not ProfileSchema.validateClientSnapshot(candidate) then
		return false
	end
	local copy = ProfileSchema.toClientSnapshot(candidate :: ProfileSchema.PlayerProfileData)
	snapshotSource(copy)
	cashSource(copy.wallet.cash)
	lifetimeCashSource(copy.wallet.lifetimeCashEarned)
	levelSource(copy.progression.level)
	xpSource(copy.progression.xp)
	loadedSource(true)
	for listener in listeners do
		listener()
	end
	return true
end

function ClientProfileStore.loaded(): boolean
	return loadedSource()
end

function ClientProfileStore.cash(): number
	return cashSource()
end

function ClientProfileStore.lifetimeCashEarned(): number
	return lifetimeCashSource()
end

function ClientProfileStore.level(): number
	return levelSource()
end

function ClientProfileStore.xp(): number
	return xpSource()
end

function ClientProfileStore.getSnapshot(): ProfileSchema.ClientProfileSnapshot?
	local current = snapshotSource()
	if current == nil then
		return nil
	end
	return TableUtil.Copy(current, true)
end

function ClientProfileStore.xpTotal(): number
	local current = snapshotSource()
	return if current ~= nil then current.progression.xpTotal else 0
end

-- Lightweight notification after each accepted server snapshot (e.g. 5s income
-- ticks) so HUD readouts refresh without polling or authority on the client.
function ClientProfileStore.subscribe(listener: () -> ()): () -> ()
	listeners[listener] = true
	return function()
		listeners[listener] = nil
	end
end

function ClientProfileStore.reset()
	snapshotSource(nil)
	cashSource(0)
	lifetimeCashSource(0)
	levelSource(1)
	xpSource(0)
	loadedSource(false)
end

return table.freeze(ClientProfileStore)
