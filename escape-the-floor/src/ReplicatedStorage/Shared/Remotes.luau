--!strict
-- Remotes: the single registry of every network endpoint.
--
-- The server (RemoteGuard) creates the instances, validates every argument against the
-- schema below, and rate-limits each player before a handler runs. Clients call
-- Remotes.Get(name), which waits for the instance to replicate.
--
-- Arg spec fields:
--   Type  = "int" | "number" | "string" | "boolean"
--   Min / Max   (numbers: value range; strings: length range)
--   OneOf       (strings: allowed values)
--   Optional    (nil allowed)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type ArgSpec = {
	Type: string,
	Min: number?,
	Max: number?,
	OneOf: { string }?,
	Optional: boolean?,
}

export type Definition = {
	Kind: "Event" | "Function",
	Direction: "ClientToServer" | "ServerToClient",
	Args: { ArgSpec }?,
	-- Token bucket: Capacity burst, refilled at PerSecond.
	Rate: { Capacity: number, PerSecond: number }?,
}

local Remotes = {}

Remotes.FolderName = "Remotes"

Remotes.Definitions = {
	-- Server → client pushes ----------------------------------------------------
	ProfileUpdated = { Kind = "Event", Direction = "ServerToClient" }, -- (snapshot)
	Notify = { Kind = "Event", Direction = "ServerToClient" }, -- (text, kind)
	BaseAssigned = { Kind = "Event", Direction = "ServerToClient" }, -- (baseModel, isFirstJoin)
	CashCollected = { Kind = "Event", Direction = "ServerToClient" }, -- (amount, position)
	ElevatorState = { Kind = "Event", Direction = "ServerToClient" }, -- (state table), to everyone
	RunEvent = { Kind = "Event", Direction = "ServerToClient" }, -- (kind, data), to run members
	EggEvent = { Kind = "Event", Direction = "ServerToClient" }, -- (kind, data): carry / picked / lost / banked

	-- Client → server intents ---------------------------------------------------
	GoHome = {
		Kind = "Event",
		Direction = "ClientToServer",
		Args = {},
		Rate = { Capacity = 2, PerSecond = 0.5 },
	},
	RunChoice = {
		Kind = "Event",
		Direction = "ClientToServer",
		Args = { { Type = "string", OneOf = { "deeper", "home" } } },
		Rate = { Capacity = 3, PerSecond = 1 },
	},
	DropEgg = {
		Kind = "Event",
		Direction = "ClientToServer",
		Args = {},
		Rate = { Capacity = 4, PerSecond = 2 },
	},
	GetProfile = {
		Kind = "Function",
		Direction = "ClientToServer",
		Args = {},
		Rate = { Capacity = 3, PerSecond = 0.5 },
	},
} :: { [string]: Definition }

local function getFolder(): Folder
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild(Remotes.FolderName)
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = Remotes.FolderName
			folder.Parent = ReplicatedStorage
		end
		return folder :: Folder
	end
	return ReplicatedStorage:WaitForChild(Remotes.FolderName) :: Folder
end

-- Returns the RemoteEvent / RemoteFunction instance for a declared remote.
function Remotes.Get(name: string): Instance
	local def = Remotes.Definitions[name]
	assert(def, "Unknown remote: " .. name)
	local folder = getFolder()
	if RunService:IsServer() then
		local existing = folder:FindFirstChild(name)
		if existing then
			return existing
		end
		local inst: Instance = if def.Kind == "Event" then Instance.new("RemoteEvent") else Instance.new("RemoteFunction")
		inst.Name = name
		inst.Parent = folder
		return inst
	end
	return folder:WaitForChild(name)
end

return Remotes
