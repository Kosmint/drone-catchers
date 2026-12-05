--!strict
-- Secret creatures (Stage 11 #593, plan/02_CONTENT.md §1 rarity 19): one per chapter, hidden
-- conditions. A secret can only appear in its zone while its sky event is active there; then one
-- roll per flight at 1 in `odds`, luck divides the odds but at most MAX_LUCK times.
-- The conditions replicate to clients (a spoiler only; the server decides every roll).
-- Used by Shared/SecretRules; covered by scripts/tests/SecretRules.spec.luau.

export type Secret = {
	id: string, -- creature id (Config/Creatures, added with the creature itself)
	chapter: number,
	zone: string, -- zone id (Config/Chapters)
	event: string, -- sky event id (Config/SkyEvents)
	odds: number, -- base "1 in N" per qualifying flight
}

local Secrets = {}

Secrets.MAX_LUCK = 4

Secrets.list = {
	{ id = "HushLantern", chapter = 1, zone = "EdgeOfSpace", event = "AuroraNight", odds = 2000 },
	{ id = "RedHollowMoth", chapter = 2, zone = "MoonApproach", event = "BloodMoon", odds = 2000 },
} :: { Secret }

Secrets.byId = {} :: { [string]: Secret }
Secrets.byChapter = {} :: { [number]: Secret }
for _, s in Secrets.list do
	Secrets.byId[s.id] = s
	Secrets.byChapter[s.chapter] = s
	table.freeze(s)
end
table.freeze(Secrets.list)
table.freeze(Secrets.byId)
table.freeze(Secrets.byChapter)

return Secrets
