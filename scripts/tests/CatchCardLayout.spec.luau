--!strict
-- Unit tests for Shared/CatchCardLayout (Stage 11 #587, run with lune).
-- Run from the repo root:  lune run scripts/tests/CatchCardLayout.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CatchCardLayout = mock.require(mock.Shared.CatchCardLayout)
local Rarities = mock.require(mock.Shared.Config.Rarities)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- T3-T5 keep the compact side card and 4 s auto-close / 0.4 s tap grace
do
	local s3 = CatchCardLayout.tierSpec(3)
	check(not s3.fullScreen and s3.autoClose == 4 and s3.tapGrace == 0.4, "T3 compact, 4s, 0.4s grace")
	check(not s3.hasShine and not s3.hasGlow and s3.backdropAlpha == 0, "T3 no shine/glow/backdrop")

	local s4 = CatchCardLayout.tierSpec(4)
	check(not s4.fullScreen and s4.autoClose == 4 and s4.tapGrace == 0.4, "T4 compact, 4s, 0.4s grace")
	check(s4.hasShine and not s4.hasGlow and s4.backdropAlpha == 0, "T4 shine only")

	local s5 = CatchCardLayout.tierSpec(5)
	check(not s5.fullScreen and s5.autoClose == 4 and s5.tapGrace == 0.4, "T5 compact, 4s, 0.4s grace")
	check(s5.hasShine and s5.hasGlow and s5.backdropAlpha == 0, "T5 shine + glow, no backdrop")
end

-- T6-T10 full-screen specs match Issue #587 table
do
	local s6 = CatchCardLayout.tierSpec(6)
	check(s6.fullScreen and s6.autoClose == 6 and s6.tapGrace == 0.8, "T6 fullscreen, 6s, 0.8s grace")
	check(s6.hasShine and s6.hasGlow and s6.backdropAlpha == 0, "T6 shine+glow, no backdrop")
	check(not s6.hasRays and not s6.hasRing and not s6.inverted and not s6.hasHeartbeat, "T6 no rays/ring/inverted")

	local s7 = CatchCardLayout.tierSpec(7)
	check(s7.fullScreen and s7.autoClose == 7 and s7.tapGrace == 0.8, "T7 fullscreen, 7s, 0.8s grace")
	check(math.abs(s7.backdropAlpha - 0.35) < 1e-6 and not s7.backdropBlack, "T7 rarity backdrop 0.35 alpha")
	check(not s7.hasRays and not s7.hasRing and not s7.inverted, "T7 no rays/ring/inverted")

	local s8 = CatchCardLayout.tierSpec(8)
	check(s8.fullScreen and s8.autoClose == 7 and s8.tapGrace == 0.8, "T8 fullscreen, 7s, 0.8s grace")
	check(math.abs(s8.backdropAlpha - 0.6) < 1e-6 and not s8.backdropBlack, "T8 darker backdrop 0.6 alpha")
	check(s8.hasRays and not s8.hasRing and not s8.inverted, "T8 rotating rays, no ring")

	local s9 = CatchCardLayout.tierSpec(9)
	check(s9.fullScreen and s9.autoClose == 8 and s9.tapGrace == 0.8, "T9 fullscreen, 8s, 0.8s grace")
	check(math.abs(s9.backdropAlpha - 0.6) < 1e-6 and s9.hasRays and s9.hasRing, "T9 backdrop + rays + ring")
	check(not s9.inverted and not s9.hasHeartbeat, "T9 not inverted")

	local s10 = CatchCardLayout.tierSpec(10)
	check(s10.fullScreen and s10.autoClose == 8 and s10.tapGrace == 0.8, "T10 fullscreen, 8s, 0.8s grace")
	check(s10.backdropBlack and s10.backdropAlpha == 1 and s10.inverted, "T10 black backdrop + inverted card")
	check(s10.hasHeartbeat and s10.hasRays and s10.hasRing, "T10 heartbeat + rays + ring")
end

-- Sanitization of out-of-range / NaN / inf tiers
do
	local nan = 0 / 0
	check(CatchCardLayout.tierSpec(nan).tier == 3, "NaN tier defaults to 3")
	check(CatchCardLayout.tierSpec(math.huge).tier == 3, "inf tier defaults to 3")
	check(CatchCardLayout.tierSpec(15).tier == 10 and CatchCardLayout.tierSpec(15).inverted, "tier > 10 clamps to 10")
	check(CatchCardLayout.tierSpec(6.9).tier == 6, "fractional tier floors")
end

-- Config/Rarities alignment: every rarity with tier >= 6 gets a full-screen card
do
	for _, r in Rarities.list do
		local spec = CatchCardLayout.tierSpec(r.tier)
		check(
			spec.fullScreen == (r.tier >= 6),
			string.format("rarity %s (T%d): fullScreen=%s", r.id, r.tier, tostring(spec.fullScreen))
		)
	end
	check(CatchCardLayout.tierSpec(Rarities.get("Null").tier).inverted, "Null rarity uses inverted T10 card")
	check(CatchCardLayout.tierSpec(Rarities.get("Cosmic").tier).fullScreen, "Cosmic rarity uses T6 full-screen card")
	check(not CatchCardLayout.tierSpec(Rarities.get("Mythic").tier).fullScreen, "Mythic stays compact T5")
end

-- Full-screen layout invariants across phones, tablets, and desktops
do
	local cases = {
		{ name = "phone 667x375 inset0", w = 667, h = 375, top = 0, bot = 0, left = 0, right = 0 },
		{ name = "phone 667x375 inset58", w = 667, h = 375, top = 58, bot = 0, left = 0, right = 0 },
		{ name = "phone 844x390 notch", w = 844, h = 390, top = 36, bot = 0, left = 44, right = 44 },
		{ name = "phone 932x430", w = 932, h = 430, top = 58, bot = 0, left = 0, right = 0 },
		{ name = "phone portrait 375x667", w = 375, h = 667, top = 58, bot = 0, left = 0, right = 0 },
		{ name = "tablet 1024x768", w = 1024, h = 768, top = 58, bot = 0, left = 0, right = 0 },
		{ name = "desktop 1280x720", w = 1280, h = 720, top = 58, bot = 0, left = 0, right = 0 },
		{ name = "desktop 1920x1080", w = 1920, h = 1080, top = 58, bot = 0, left = 0, right = 0 },
	}

	for _, c in cases do
		local L = CatchCardLayout.fullScreenLayout(c.w, c.h, c.top, c.bot, c.left, c.right)
		local safeW = c.w - c.left - c.right
		local safeH = c.h - c.top - c.bot

		-- Card stays inside the safe area
		local leftEdge = L.centerX - L.cardW / 2
		local rightEdge = L.centerX + L.cardW / 2
		local topEdge = L.centerY - L.cardH / 2
		local botEdge = L.centerY + L.cardH / 2
		check(leftEdge >= c.left - 1 and rightEdge <= c.w - c.right + 1, c.name .. ": horizontal inside safe area")
		check(topEdge >= c.top - 1 and botEdge <= c.h - c.bot + 1, c.name .. ": vertical inside safe area")

		-- ~90% width and ~85% height of safe area
		check(math.abs(L.cardW / safeW - 0.9) < 0.02, c.name .. ": cardW ~90% of safeW")
		check(math.abs(L.cardH / safeH - 0.85) < 0.02, c.name .. ": cardH ~85% of safeH")

		-- Minimum text sizes (>= 11 px) and close tap target (>= 44 px)
		check(L.headerSize >= 11, c.name .. ": headerSize >= 11")
		check(L.nameSize >= 11, c.name .. ": nameSize >= 11")
		check(L.raritySize >= 11, c.name .. ": raritySize >= 11")
		check(L.chipTextSize >= 11, c.name .. ": chipTextSize >= 11")
		check(L.valueSize >= 11, c.name .. ": valueSize >= 11")
		check(L.hintSize >= 11, c.name .. ": hintSize >= 11")
		check(L.closeSize >= 44, c.name .. ": closeSize >= 44")

		-- Viewport and info regions fit strictly inside the card above the footer
		check(L.vpX >= 0 and L.vpX + L.vpW <= L.cardW, c.name .. ": viewport X fits in card")
		check(L.vpY >= 0 and L.vpY + L.vpH <= L.cardH - L.footerH + 1, c.name .. ": viewport Y fits above footer")
		check(L.infoX >= 0 and L.infoX + L.infoW <= L.cardW, c.name .. ": info X fits in card")
		check(L.infoY >= 0 and L.infoY + L.infoH <= L.cardH - L.footerH + 1, c.name .. ": info Y fits above footer")

		-- Viewport and info do not overlap
		if L.horizontal then
			check(L.vpX + L.vpW < L.infoX, c.name .. ": horizontal vp and info do not overlap")
		else
			check(L.vpY + L.vpH < L.infoY, c.name .. ": vertical vp and info do not overlap")
		end
	end
end

print(string.format("CatchCardLayout.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
