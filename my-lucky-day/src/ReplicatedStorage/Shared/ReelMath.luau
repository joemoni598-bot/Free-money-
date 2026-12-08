--!strict
-- ReelMath: pure, deterministic Reel Rush math shared by server and client.
-- The client uses it only to *draw* the reels. The server uses the same functions to
-- *judge* stops, so what the player sees matches what gets scored.
--
-- A reel is a loop of N symbols. Its position p is measured in symbol units: when p is
-- exactly an integer k, symbol k (1-based: k+1) sits centered in the window.

local ReelMath = {}

-- Position (0 <= p < N) of a reel that started at `offset` at `startTime`.
function ReelMath.Position(offset: number, speed: number, startTime: number, now: number, n: number): number
	local elapsed = math.max(0, now - startTime)
	return (offset + speed * elapsed) % n
end

-- Shortest distance around the loop between position p and symbol index k (0-based).
function ReelMath.CircularDistance(p: number, k: number, n: number): number
	local d = math.abs((p - k) % n)
	return math.min(d, n - d)
end

-- 0-based index of the symbol nearest the window center.
function ReelMath.NearestSymbol(p: number, n: number): number
	return math.floor(p + 0.5) % n
end

export type Grade = "Perfect" | "Great" | "Good" | "Miss"

-- Converts a stop distance to points using the windows from Config.ReelRush.
function ReelMath.Score(distance: number, cfg: any): (number, Grade)
	if distance <= cfg.PerfectWindow then
		return cfg.PerfectPoints, "Perfect"
	elseif distance <= cfg.GreatWindow then
		return cfg.GreatPoints, "Great"
	elseif distance <= cfg.GoodWindow then
		return cfg.GoodPoints, "Good"
	end
	return 0, "Miss"
end

return ReelMath
