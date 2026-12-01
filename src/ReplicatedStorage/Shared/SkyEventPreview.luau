--!strict
-- SkyEventPreview (Stage 8 #284/#334): the Studio-only fake occurrence behind the workspace attribute
-- "SkyEventPreview" = "<EventId>". Shared by SkyEventChip (HUD) and SkyEventFx (in-flight visuals)
-- so both agree. The fake event runs in its first zone, for its minimum length, starting when first
-- seen; clear the attribute to end it. Returns nil outside Studio.

local RunService = game:GetService("RunService")

local Shared = script.Parent
local Chapters = require(Shared.Config.Chapters)
local SkyEventSchedule = require(Shared.SkyEventSchedule)
local SkyEvents = require(Shared.Config.SkyEvents)

local SkyEventPreview = {}

local ATTRIBUTE = "SkyEventPreview"
local current: SkyEventSchedule.Occurrence? = nil

function SkyEventPreview.occurrence(now: number): SkyEventSchedule.Occurrence?
	if not RunService:IsStudio() then
		return nil
	end
	local id = workspace:GetAttribute(ATTRIBUTE)
	local event = if type(id) == "string" then SkyEvents.byId[id] else nil
	if not event then
		current = nil
		return nil
	end
	local p = current
	if not p or p.id ~= event.id or now >= p.endsAt then
		local chapter = Chapters.get(event.chapter)
		local zone = event.zones[1] or chapter.zones[1].id
		p = {
			id = event.id,
			chapter = event.chapter,
			zone = zone,
			startsAt = now,
			endsAt = now + event.minutes.min * 60,
			window = -1,
		}
		current = p
	end
	return p
end

return SkyEventPreview
