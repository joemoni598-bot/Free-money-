--!strict
-- PolicyGate: caches PolicyService results per player.
--
-- ESCAPE THE FLOOR sells no random items for Robux (eggs are only ever earned by playing). This gate is still
-- wired in so that any future paid-random feature MUST check it, and so that features that depend on
-- region rules (external links, social links, ads) have one place to ask.

local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")

local PolicyGate = {}

type PolicyInfo = {
	ArePaidRandomItemsRestricted: boolean,
	IsSubjectToChinaPolicies: boolean,
	IsPaidItemTradingAllowed: boolean,
	AllowedExternalLinkReferences: { string },
}

local cache: { [Player]: PolicyInfo } = {}

-- Most restrictive defaults: used until a lookup succeeds or if it fails.
local RESTRICTIVE: PolicyInfo = {
	ArePaidRandomItemsRestricted = true,
	IsSubjectToChinaPolicies = true,
	IsPaidItemTradingAllowed = false,
	AllowedExternalLinkReferences = {},
}

local function fetch(player: Player)
	for _ = 1, 3 do
		local ok, info = pcall(PolicyService.GetPolicyInfoForPlayerAsync, PolicyService, player)
		if ok and info then
			cache[player] = info :: any
			return
		end
		task.wait(2)
	end
end

function PolicyGate.Get(player: Player): PolicyInfo
	return cache[player] or RESTRICTIVE
end

-- Call before showing or processing ANY Robux path that could lead to a random item.
function PolicyGate.CanBuyPaidRandomItems(player: Player): boolean
	return not PolicyGate.Get(player).ArePaidRandomItemsRestricted
end

function PolicyGate.Init()
	Players.PlayerAdded:Connect(fetch)
	Players.PlayerRemoving:Connect(function(p)
		cache[p] = nil
	end)
	for _, p in Players:GetPlayers() do
		task.spawn(fetch, p)
	end
end

return PolicyGate
