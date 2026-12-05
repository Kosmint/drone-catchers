--!strict
-- CatchCardLayout: pure tier specs and full-screen layout math for CatchCardController
-- (Stage 11 #587, plan/02_CONTENT.md §1b).
-- T3-T5 keep the compact side card; T6-T10 get a full-screen card inside the safe area.

export type TierSpec = {
	tier: number,
	fullScreen: boolean,
	autoClose: number,
	tapGrace: number,
	backdropAlpha: number, -- 0 = none, 0.35 = T7, 0.6 = T8-T9, 1 = T10 (black)
	backdropBlack: boolean,
	inverted: boolean, -- T10 (Null): black fill, white outline, white rarity text
	hasShine: boolean,
	hasGlow: boolean,
	hasRays: boolean,
	hasRing: boolean,
	hasHeartbeat: boolean,
	header: string,
}

export type FullScreenLayout = {
	cardW: number,
	cardH: number,
	centerX: number,
	centerY: number,
	horizontal: boolean, -- true = two-column (landscape), false = stacked (portrait/square)
	pad: number,
	closeSize: number, -- >= 44 px on screen
	vpX: number,
	vpY: number,
	vpW: number,
	vpH: number,
	infoX: number,
	infoY: number,
	infoW: number,
	infoH: number,
	headerSize: number, -- >= 11 px on screen
	nameSize: number, -- >= 11 px on screen
	raritySize: number, -- >= 11 px on screen
	chipTextSize: number, -- >= 11 px on screen
	chipH: number,
	valueSize: number, -- >= 11 px on screen
	hintSize: number, -- >= 11 px on screen
	footerH: number,
	timerH: number,
	cornerRadius: number,
	strokeThickness: number,
}

local CatchCardLayout = {}

local MIN_TEXT = 11
local MIN_CLOSE = 44

local function sanitizeTier(tier: number): number
	if tier ~= tier or tier == math.huge or tier == -math.huge then
		return 3
	end
	return math.clamp(math.floor(tier), 0, 10)
end

function CatchCardLayout.tierSpec(tier: number): TierSpec
	local t = sanitizeTier(tier)
	if t <= 3 then
		return {
			tier = t,
			fullScreen = false,
			autoClose = 4,
			tapGrace = 0.4,
			backdropAlpha = 0,
			backdropBlack = false,
			inverted = false,
			hasShine = false,
			hasGlow = false,
			hasRays = false,
			hasRing = false,
			hasHeartbeat = false,
			header = "GREAT CATCH!",
		}
	elseif t == 4 then
		return {
			tier = 4,
			fullScreen = false,
			autoClose = 4,
			tapGrace = 0.4,
			backdropAlpha = 0,
			backdropBlack = false,
			inverted = false,
			hasShine = true,
			hasGlow = false,
			hasRays = false,
			hasRing = false,
			hasHeartbeat = false,
			header = "AMAZING CATCH!",
		}
	elseif t == 5 then
		return {
			tier = 5,
			fullScreen = false,
			autoClose = 4,
			tapGrace = 0.4,
			backdropAlpha = 0,
			backdropBlack = false,
			inverted = false,
			hasShine = true,
			hasGlow = true,
			hasRays = false,
			hasRing = false,
			hasHeartbeat = false,
			header = "INCREDIBLE CATCH!",
		}
	elseif t == 6 then
		return {
			tier = 6,
			fullScreen = true,
			autoClose = 6,
			tapGrace = 0.8,
			backdropAlpha = 0,
			backdropBlack = false,
			inverted = false,
			hasShine = true,
			hasGlow = true,
			hasRays = false,
			hasRing = false,
			hasHeartbeat = false,
			header = "EXTRAORDINARY CATCH!",
		}
	elseif t == 7 then
		return {
			tier = 7,
			fullScreen = true,
			autoClose = 7,
			tapGrace = 0.8,
			backdropAlpha = 0.35,
			backdropBlack = false,
			inverted = false,
			hasShine = true,
			hasGlow = true,
			hasRays = false,
			hasRing = false,
			hasHeartbeat = false,
			header = "PHENOMENAL CATCH!",
		}
	elseif t == 8 then
		return {
			tier = 8,
			fullScreen = true,
			autoClose = 7,
			tapGrace = 0.8,
			backdropAlpha = 0.6,
			backdropBlack = false,
			inverted = false,
			hasShine = true,
			hasGlow = true,
			hasRays = true,
			hasRing = false,
			hasHeartbeat = false,
			header = "OUT OF THIS WORLD!",
		}
	elseif t == 9 then
		return {
			tier = 9,
			fullScreen = true,
			autoClose = 8,
			tapGrace = 0.8,
			backdropAlpha = 0.6,
			backdropBlack = false,
			inverted = false,
			hasShine = true,
			hasGlow = true,
			hasRays = true,
			hasRing = true,
			hasHeartbeat = false,
			header = "ONCE IN A LIFETIME!",
		}
	else
		return {
			tier = 10,
			fullScreen = true,
			autoClose = 8,
			tapGrace = 0.8,
			backdropAlpha = 1,
			backdropBlack = true,
			inverted = true,
			hasShine = true,
			hasGlow = true,
			hasRays = true,
			hasRing = true,
			hasHeartbeat = true,
			header = "IMPOSSIBLE CATCH!",
		}
	end
end

local function finiteOr(v: number?, fallback: number): number
	if v == nil or v ~= v or v == math.huge or v == -math.huge then
		return fallback
	end
	return v
end

-- Computes exact pixel coordinates inside the screen's safe area for a T6-T10 full-screen card.
-- Card fills ~90% of safe width and ~85% of safe height, with all text >= 11 px and close >= 44 px.
function CatchCardLayout.fullScreenLayout(
	viewW: number,
	viewH: number,
	insetTop: number?,
	insetBottom: number?,
	insetLeft: number?,
	insetRight: number?
): FullScreenLayout
	local vw = math.max(320, finiteOr(viewW, 1280))
	local vh = math.max(240, finiteOr(viewH, 720))
	local iTop = math.clamp(finiteOr(insetTop, 0), 0, vh * 0.4)
	local iBot = math.clamp(finiteOr(insetBottom, 0), 0, vh * 0.4)
	local iLeft = math.clamp(finiteOr(insetLeft, 0), 0, vw * 0.4)
	local iRight = math.clamp(finiteOr(insetRight, 0), 0, vw * 0.4)

	local safeW = math.max(240, vw - iLeft - iRight)
	local safeH = math.max(200, vh - iTop - iBot)

	local cardW = math.floor(safeW * 0.9)
	local cardH = math.floor(safeH * 0.85)
	local centerX = math.floor(iLeft + safeW * 0.5)
	local centerY = math.floor(iTop + safeH * 0.5)

	local scale = math.clamp(math.min(cardW / 1152, cardH / 562), 0.45, 1.35)
	local pad = math.max(12, math.floor(24 * scale))
	local closeSize = math.max(MIN_CLOSE, math.floor(44 * scale))
	local timerH = math.max(3, math.floor(5 * scale))
	local hintSize = math.max(12, math.floor(16 * scale))
	local footerH = hintSize + timerH + math.max(10, math.floor(14 * scale))
	local cornerRadius = math.max(10, math.floor(14 * scale))
	local strokeThickness = math.max(2.5, math.floor(4 * scale * 2) / 2)

	local headerSize = math.max(MIN_TEXT + 1, math.floor(18 * scale))
	local nameSize = math.max(22, math.floor(48 * scale))
	local raritySize = math.max(16, math.floor(32 * scale))
	local chipTextSize = math.max(MIN_TEXT + 1, math.floor(16 * scale))
	local chipH = math.max(24, chipTextSize + 10)
	local valueSize = math.max(13, math.floor(22 * scale))

	local innerW = math.max(160, cardW - pad * 2)
	local innerH = math.max(140, cardH - pad - footerH)
	local horizontal = (cardW / cardH) >= 1.3

	local vpX, vpY, vpW, vpH: number, number, number, number
	local infoX, infoY, infoW, infoH: number, number, number, number
	if horizontal then
		local gap = math.max(12, math.floor(24 * scale))
		vpW = math.floor((innerW - gap) * 0.48)
		vpH = innerH
		vpX = pad
		vpY = pad
		infoX = pad + vpW + gap
		infoY = pad
		infoW = math.max(120, innerW - vpW - gap)
		infoH = innerH
	else
		local gap = math.max(10, math.floor(16 * scale))
		vpW = innerW
		vpH = math.floor((innerH - gap) * 0.48)
		vpX = pad
		vpY = pad
		infoX = pad
		infoY = pad + vpH + gap
		infoW = innerW
		infoH = math.max(100, innerH - vpH - gap)
	end

	return {
		cardW = cardW,
		cardH = cardH,
		centerX = centerX,
		centerY = centerY,
		horizontal = horizontal,
		pad = pad,
		closeSize = closeSize,
		vpX = vpX,
		vpY = vpY,
		vpW = vpW,
		vpH = vpH,
		infoX = infoX,
		infoY = infoY,
		infoW = infoW,
		infoH = infoH,
		headerSize = headerSize,
		nameSize = nameSize,
		raritySize = raritySize,
		chipTextSize = chipTextSize,
		chipH = chipH,
		valueSize = valueSize,
		hintSize = hintSize,
		footerH = footerH,
		timerH = timerH,
		cornerRadius = cornerRadius,
		strokeThickness = strokeThickness,
	}
end

return CatchCardLayout
