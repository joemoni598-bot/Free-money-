--!strict
-- Client bootstrap: initializes controllers in order. HudController goes first because the
-- others add buttons to its action bar and read its profile snapshot.

local Controllers = script.Parent:WaitForChild("Controllers")

local ORDER = {
	"HudController",
	"BaseController",
	"ElevatorController",
	"EggController",
	-- Later phases add: "HatchController", "IndexController", …
}

for _, name in ORDER do
	local module = Controllers:WaitForChild(name)
	local ok, err = pcall(function()
		(require(module) :: any).Init()
	end)
	if not ok then
		warn(("[Client] %s.Init failed: %s"):format(name, tostring(err)))
	end
end
