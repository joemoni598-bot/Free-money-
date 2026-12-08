--!strict
-- Format: number and time formatting used by UI on both server (signs) and client (HUD).

local Format = {}

local UNITS = { "", "K", "M", "B", "T", "Qd" }

-- 950 → "950", 1234 → "1.23K", 45600 → "45.6K", 7.8e6 → "7.80M"
function Format.Short(n: number): string
	local negative = n < 0
	n = math.abs(n)
	local i = 1
	while n >= 1000 and i < #UNITS do
		n /= 1000
		i += 1
	end
	local s
	if i == 1 then
		s = tostring(math.floor(n))
	elseif n < 10 then
		s = ("%.2f"):format(n) .. UNITS[i]
	elseif n < 100 then
		s = ("%.1f"):format(n) .. UNITS[i]
	else
		s = ("%.0f"):format(math.floor(n)) .. UNITS[i]
	end
	return (if negative then "-" else "") .. s
end

-- 1234567 → "1,234,567"
function Format.Commas(n: number): string
	local s = tostring(math.floor(math.abs(n)))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if out:sub(1, 1) == "," then
		out = out:sub(2)
	end
	return (if n < 0 then "-" else "") .. out
end

-- 75 → "1m 15s", 3700 → "1h 1m"
function Format.Duration(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	local h = seconds // 3600
	local m = (seconds % 3600) // 60
	local s = seconds % 60
	if h > 0 then
		return ("%dh %dm"):format(h, m)
	elseif m > 0 then
		return ("%dm %ds"):format(m, s)
	end
	return ("%ds"):format(s)
end

return Format
