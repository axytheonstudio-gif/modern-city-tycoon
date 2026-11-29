--!strict
--[[
	ClientNet.luau — Typed client wrapper around declared RemoteEvents & RemoteFunctions.
	Enforces client-side contract direction checks before transmitting to the server.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Contract = require(Shared.Net.Contract)
local Types = require(Shared.Core.Types)

local ClientNet = {}

local remotesFolder: Folder? = nil

local function getRemotesFolder(): Folder
	assert(RunService:IsClient(), "[ClientNet] May only be called from the client")
	if remotesFolder ~= nil then
		return remotesFolder
	end
	local found = ReplicatedStorage:WaitForChild(Contract.REMOTES_FOLDER_NAME, 30)
	assert(
		found ~= nil and found:IsA("Folder"),
		"[ClientNet] Timed out waiting for MCT_Remotes folder"
	)
	remotesFolder = found
	return found
end

function ClientNet.fireServer(name: string, ...: any)
	local spec = Contract.Endpoints[name]
	assert(
		spec ~= nil and spec.kind == "Event" and spec.direction == "ClientToServer",
		string.format("[ClientNet] '%s' is not a ClientToServer RemoteEvent", name)
	)
	local remote = getRemotesFolder():WaitForChild(name, 15)
	assert(
		remote ~= nil and remote:IsA("RemoteEvent"),
		string.format("[ClientNet] Missing RemoteEvent '%s'", name)
	)
	remote:FireServer(...)
end

function ClientNet.invokeServer(name: string, ...: any): Types.Result<any, string>
	local spec = Contract.Endpoints[name]
	assert(
		spec ~= nil and spec.kind == "Function" and spec.direction == "ClientToServer",
		string.format("[ClientNet] '%s' is not a ClientToServer RemoteFunction", name)
	)
	local remoteFn = getRemotesFolder():WaitForChild(name, 15)
	assert(
		remoteFn ~= nil and remoteFn:IsA("RemoteFunction"),
		string.format("[ClientNet] Missing RemoteFunction '%s'", name)
	)

	local ok, response = pcall(function(...)
		return remoteFn:InvokeServer(...)
	end, ...)

	if not ok then
		return { ok = false, err = "network_error" }
	end
	if type(response) ~= "table" or type(response.ok) ~= "boolean" then
		return { ok = false, err = "malformed_response" }
	end
	return response :: Types.Result<any, string>
end

function ClientNet.onClientEvent(name: string, callback: (...any) -> ()): RBXScriptConnection
	local spec = Contract.Endpoints[name]
	assert(
		spec ~= nil and spec.kind == "Event" and spec.direction == "ServerToClient",
		string.format("[ClientNet] '%s' is not a ServerToClient RemoteEvent", name)
	)
	local remote = getRemotesFolder():WaitForChild(name, 15)
	assert(
		remote ~= nil and remote:IsA("RemoteEvent"),
		string.format("[ClientNet] Missing RemoteEvent '%s'", name)
	)
	return remote.OnClientEvent:Connect(callback)
end

return table.freeze(ClientNet)
