local name, addon = ...;

--[[----------------------------------------------------------------------------
	Discover probes (/hsw discover on). Two reads ForeverAuras makes in combat that
	this addon does not (its code read 2026-12-04; neither seen in game here): a
	buff asked for by spell id where the reads by index are refused, and a totem
	slot's presence. A third, from BigWigs, is further down: the target of the
	player's cast. Each writes what the client answered to the discover log;
	nothing is counted from them. The events that ask are in Events.lua.
------------------------------------------------------------------------------]]
-- A value for the log: a secret one cannot be printed.
local function shown(v)
	if issecretvalue and issecretvalue(v) then return "secret" end
	return tostring(v);
end

-- A call the client may not have or may refuse: the word for either, else nil and its first answer.
local function ask(f, ...)
	if not f then return "no API" end
	local ok, answer = pcall(f, ...);
	if not ok then return "refused" end
	return nil, answer;
end

local lastSaid = {}; -- the line each probe last wrote

-- A probe's line goes to the discover log unless it is the line that probe last wrote.
local function sayIfNew(probe, text)
	if text == lastSaid[probe] then return end
	lastSaid[probe] = text;
	addon:Discover(text);
end

-- What a by-id aura call answered: no such call, a call that threw, no aura, a secret one, or an
-- aura with its stacks and whether its end time reads.
local function auraAnswer(f, ...)
	local word, a = ask(f, ...);
	if word then return word end
	if a == nil then return "none" end
	if issecretvalue and issecretvalue(a) then return "secret" end
	return "up, stacks " .. shown(a.applications) .. ", end time " .. (shown(a.expirationTime) == "secret" and "secret" or "plain");
end

-- How secret the client says a spell's aura is, by the level's name (NeverSecret: readable in a fight).
local function auraSecrecy(spellID)
	local word, level = ask(C_Secrets and C_Secrets.GetSpellAuraSecrecy, spellID);
	if word then return word end
	if issecretvalue and issecretvalue(level) then return "secret" end
	for levelName, v in pairs(Enum.SecrecyLevel or {}) do
		if v == level then return levelName end
	end
	return tostring(level);
end

-- The buffs asked for: the ones the addon follows or that give mana, as seen while the reads by
-- index were open (a fight closes them), and Innervate, which comes mid-fight.
local probeIDs = {};

-- On UNIT_AURA. The same answers as last time are not said again.
function addon:ProbeBuffsByID()
	if not self.discoverSpells then return end
	probeIDs[self.Druid.Innervate] = true;
	local open = true;
	for i = 1, 40 do
		local _, _, _, id, blocked = self.Compat.UnitAura("player", i);
		if blocked then open = false; break end
		if not id then break end
		if self.BuffTracker:Tracks(id) or self.ManaDeficit.GivesMana(id) then probeIDs[id] = true end
	end
	local ids, parts = {}, {};
	for id in pairs(probeIDs) do ids[#ids + 1] = id end
	table.sort(ids);
	for _, id in ipairs(ids) do
		parts[#parts + 1] = string.format("%d %s: secrecy %s; by unit %s; by player %s", id, shown((self.Compat.GetSpellInfo(id))),
			auraSecrecy(id), auraAnswer(C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID, "player", id),
			auraAnswer(C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID, id));
	end
	sayIfNew("buffs", "buffs by id, index reads " .. (open and "open" or "closed") .. ": " .. table.concat(parts, " | ") .. ".");
end

-- On PLAYER_TOTEM_UPDATE: a totem was set down, replaced, killed or ran out. The slot is read as it
-- stands now; all four when the event's slot is secret. A slot that answers as it last did is not
-- said again.
function addon:ProbeTotemSlot(slot)
	if not self.discoverSpells then return end
	local plain = self.Compat.PlainNumber(slot);
	for s = plain or 1, plain or 4 do
		local ok, have, totemName, start, duration, _, _, spellID = pcall(GetTotemInfo, s);
		local reads = "refused";
		if ok then
			local hidden = "no API";
			if C_Secrets and C_Secrets.ShouldTotemSlotBeSecret then hidden = shown(C_Secrets.ShouldTotemSlotBeSecret(s)) end
			reads = string.format("have %s, name %s, start %s, duration %s, spell %s; slot secret: %s",
				shown(have), shown(totemName), shown(start), shown(duration), shown(spellID), hidden);
		end
		sayIfNew("totem slot " .. s, string.format("totem slot %d%s, %s: %s.", s, plain and "" or " (the event's slot was secret)",
			self.Compat.UnitInCombat("player") and "in combat" or "out of combat", reads));
	end
end

-- A third read: the target of the player's cast, asked of UnitSpellTargetName. BigWigs asks it of a
-- boss's cast and only shows the answer (its code read 2026-12-13; not seen in game here). A plain
-- name where the sent event's is secret (a dungeon) would name the target there.
local function nameShown(name)
	local s = shown(name);
	return s == "" and "(empty)" or s;
end

local function castTargetAnswer()
	local word, name = ask(UnitSpellTargetName, "player");
	if word then return word end
	if name == nil then return "none" end
	return nameShown(name);
end

local targetReads = {}; -- the reads of each cast not yet over, by cast GUID

-- A healing spell was sent, started, succeeded or failed (`moment`): the call is made at the first
-- three, and the cast is one line as it succeeds, beside the name the sent event gave. The reads are
-- kept by cast: a queued cast is sent before the one in flight succeeds. The same line is not said
-- twice running. An attack is not asked about: its target's name is not wanted.
-- An event can come with no cast GUID (seen in game 2026-12-25: 8 start events in 218 casts, each
-- while a cast of that spell was sent and not over; why is not known). No cast's reads can be
-- found for it, so it is said by itself, with how many casts were waiting and had started.
function addon:ProbeCastTarget(moment, castGUID, spellID, sentName)
	if not self.discoverSpells then return end
	local s = self.Spells:Get(spellID);
	if not s then return end
	if not castGUID then
		local sent, started = 0, 0;
		for _, r in pairs(targetReads) do
			sent = sent + 1;
			if r.start then started = started + 1 end
		end
		sayIfNew("cast with no GUID", string.format("%s event of %s (%d) with no cast GUID, %s: %d sent and not over, %d of them started.",
			moment, s.name, spellID, self.Compat.UnitInCombat("player") and "in combat" or "out of combat", sent, started));
		return;
	end
	local reads = targetReads[castGUID] or {};
	local over = moment == "succeeded" or moment == "failed";
	targetReads[castGUID] = not over and reads or nil;
	if moment == "failed" then return end
	if moment == "sent" then reads.named = nameShown(sentName) end
	reads[moment] = castTargetAnswer();
	if moment ~= "succeeded" then return end
	sayIfNew("cast target", string.format("cast target of %s (%d), %s: the sent event named %s; UnitSpellTargetName at sent %s, at start %s, at succeeded %s.",
		s.name, spellID, self.Compat.UnitInCombat("player") and "in combat" or "out of combat", reads.named or "not asked",
		reads.sent or "not asked", reads.start or "not asked", reads.succeeded));
end
