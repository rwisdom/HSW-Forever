local name, addon = ...;
addon.inCombat = false;
addon.currentSegment = 0;

--[[----------------------------------------------------------------------------
	Helpers
------------------------------------------------------------------------------]]
-- Mana cost of a spell right now: the client API when present (talent reductions,
-- downranks, Clearcasting), else the table value. 0 when unknown.
local function SpellManaCost(spellID, s)
	local cost = addon.Compat.GetSpellManaCost(spellID);
	if cost ~= nil then return cost end
	return s and s.manaCost or 0;
end

-- Mana a cast of the player's restores, by its tooltip: every mana potion rank reads "Restores X to
-- Y mana." (seen in game 2026-11-11: 437, 140 to 180) and the runes are worded the same way. The
-- mana gained is not readable, so the average stands in. nil while the text cannot be read; the
-- answer is kept per spell id once it can.
local restoreAmount, restoreWarned = {}, {};
local function ManaRestoredBy(spellID)
	local known = restoreAmount[spellID];
	if known then return known end
	local text = addon.Compat.GetSpellDescription(spellID);
	if not text then return nil end
	local lo, hi = text:match("^Restores (%d+) to (%d+) mana");
	restoreAmount[spellID] = lo and (tonumber(lo) + tonumber(hi)) / 2 or 0;
	return restoreAmount[spellID];
end

-- Mana one cast of Mana Tide Totem restores to the shaman, and the seconds it takes. Tooltip seen
-- in game 2026-11-21: "...for 12 sec that restores 88 mana every 3 seconds to group members within
-- 30 yards": four ticks of 88. Both are read from the text of the spell cast; those figures stand
-- in when it cannot be read.
local function ManaTideMana(spellID)
	local text = addon.Compat.GetSpellDescription(spellID) or "";
	local duration = tonumber(text:match("for (%d+) sec"));
	local amount, every = text:match("restores (%d+) mana every (%d+) sec");
	if not (duration and amount) then return 352, 12 end
	return tonumber(amount) * math.floor(duration / tonumber(every)), duration;
end

-- The water totems (data export: "Tools: Water Totem"). One stands at a time, so dropping any of
-- them ends the player's Mana Spring (ManaDeficit:OnWaterTotem).
local WaterTotems = {
	["Mana Spring Totem"] = true, ["Healing Stream Totem"] = true, ["Mana Tide Totem"] = true,
	["Poison Cleansing Totem"] = true, ["Disease Cleansing Totem"] = true, ["Fire Resistance Totem"] = true,
};

-- A paid cast's mana on the live segments: the pool, the totems' part, the spell's own tally and
-- the fillers.
local function tallyCast(s, spellName, spent)
	local totem = spellName ~= nil and spellName:find("Totem$") ~= nil;
	addon.SegmentManager:ForEachLive(function(seg)
		seg:IncManaSpent(spent); -- heal or not, it drains the pool
		if totem then seg.totemMana = seg.totemMana + spent end
		if s then
			local r = seg:Spell(s.name);
			r.casts, r.mana = r.casts + 1, r.mana + spent;
			r.baseMana, r.castTime = r.baseMana + s.manaCost, r.castTime + math.max(s.castTime, 0); -- a channel's cast time is -1
		end
		if s and s.filler then seg:IncFillerCasts(spent) end
	end);
end

-- Casts that ended out of combat in the last OPENER_WINDOW seconds: { s=, spellName=, target=,
-- cost=, spent=, at= }. A healer's first cast on a tank who is pulling ends before the healer's
-- own combat starts (dungeon 2026-11-25: Riptide, 13 fights in 50, each time in the second the
-- fight began), and the meter prices its healing in the fight.
local OPENER_WINDOW = 2;
local openers = {};

local function dropOldOpeners()
	local oldest = GetTime() - OPENER_WINDOW;
	while openers[1] and openers[1].at < oldest do table.remove(openers, 1) end
end

-- A fight has just started: those casts are its own, with their row and their mana. The count
-- already holds the mana, so the fight's share of the pool starts before them.
local function adoptOpeners()
	if not addon.inCombat then return end
	dropOldOpeners();
	local seg = addon.SegmentManager:Get(0);
	for _, c in ipairs(openers) do
		if c.s then addon:LogEvent("cast", c.s, c.target, nil, nil, c.cost) end
		if c.cost > 0 then
			tallyCast(c.s, c.spellName, c.spent);
			seg.deficitStart = math.max(0, seg.deficitStart - c.spent);
			addon.lastManaSpend = c.at;
		end
	end
	wipe(openers);
end

--[[----------------------------------------------------------------------------
	Combat / encounter boundaries
------------------------------------------------------------------------------]]
-- A combat flag is secret on Forever for a unit reached through a hostile one: not in combat then.
local function inCombat(token)
	local v = UnitAffectingCombat(token);
	if issecretvalue and issecretvalue(v) then return false end
	return v and true or false;
end

-- True while the player or any group member is in combat.
local function groupInCombat()
	if inCombat("player") then return true end
	local prefix = UnitInRaid("player") and "raid" or "party";
	for i = 1, GetNumGroupMembers() do
		if inCombat(prefix .. i) then return true end
	end
	return false;
end

-- A healer drops combat between packs while the group fights on, and the matcher drops every
-- heal outside a fight: the fight ends only once the whole group is out of combat.
local combatPoll;
local function stopCombatPoll()
	if combatPoll then combatPoll:Cancel(); combatPoll = nil end
end

-- Ends the fight now, or as soon as the whole group is out of combat.
local function endFightWithGroup()
	if not groupInCombat() then
		stopCombatPoll(); -- a poll from ENCOUNTER_END must not end the next segment
		addon:EndFight();
	elseif not combatPoll then
		combatPoll = C_Timer.NewTicker(1, function()
			if not groupInCombat() then
				stopCombatPoll();
				addon:EndFight();
			end
		end);
	end
end

function addon.hsw:PLAYER_REGEN_DISABLED()
	-- a drink goes on while the player stays seated (Zul'Farrak 2026-12-03: 12 s into a pull). Buffs
	-- cannot be read from here on, so the regen rates say when it ends (ManaDeficit:OnRates)
	addon.ManaDeficit.drinkByRates = true;
	addon.foughtSinceBuffs = true; -- so Water Shield globes can go unseen (ScanPlayerBuffs)
	stopCombatPoll(); -- back in combat: the fight is still open, nothing to end
	addon:StartFight(nil);
	adoptOpeners();
	-- no combat log to name the fight from: use the hostile target we have, if any. Its name is
	-- a secret string once combat has started (then the fight stays "Trash" until the finaliser
	-- names it after its meter session).
	if addon.inCombat and UnitExists("target") and UnitCanAttack("player", "target") then
		local targetName = addon.Compat.PlainString(UnitName("target"));
		if targetName then addon.SegmentManager:SetCurrentId(targetName) end
	end
end

function addon.hsw:PLAYER_REGEN_ENABLED()
	if addon.inBossFight then return end
	if not addon.inCombat then
		-- a combat the addon did not track (content gate off): its meter sessions are nobody's
		addon.SessionTotals.Advance();
		return;
	end
	addon:Discover("player left combat, group " .. (groupInCombat() and "still fighting." or "out of combat."));
	endFightWithGroup();
end

-- A boss pulled while a fight is open (trash, or the healer entered combat first) gets its own
-- segment: the open one is closed, so the boss is not logged under a trash name.
function addon.hsw:ENCOUNTER_START(eventName, encounterId, encounterName)
	stopCombatPoll();
	local open = addon.inCombat and addon.SegmentManager:Get(0);
	addon:EndFight();
	addon:StartFight(encounterName, true);
	adoptOpeners();
	local boss = addon.SegmentManager:Get(0);
	if open and boss ~= open then open.cutShortBy = boss end -- the finaliser settles who gets a session both sat in
	addon.inBossFight = true; -- wait for ENCOUNTER_END to close the segment
end

-- A boss that dies with adds still up is not the end of the fight (Shadetooth 2026-11-14: heals
-- cast after the encounter were priced in the boss's segment without their casts): the segment
-- stays open until the group is out of combat.
function addon.hsw:ENCOUNTER_END()
	addon.inBossFight = false;
	addon:Discover("encounter ended" .. (groupInCombat() and ", group still fighting." or "."));
	endFightWithGroup();
end

--[[----------------------------------------------------------------------------
	Character state
------------------------------------------------------------------------------]]
local function RefreshCharacter()
	addon.Util.RebuildTalentCache();
	addon:SetupConversionFactors();
	addon:UpdateEquipment();
	addon:UpdatePlayerStats();
	addon:AdjustVisibility();
end

function addon.hsw:PLAYER_ENTERING_WORLD()
	addon.inBossFight = false; -- ENCOUNTER_END never came (zoned out mid-encounter)
	addon.SessionTotals.Advance(); -- meter sessions from before the login or zone-in are not a fight's
	addon:SetupFrame();
	addon:ScanPlayerBuffs(); -- a /reload with a blessing up: no UNIT_AURA need follow
	RefreshCharacter();
end

function addon.hsw:CHARACTER_POINTS_CHANGED() RefreshCharacter() end
function addon.hsw:PLAYER_TALENT_UPDATE() RefreshCharacter() end
function addon.hsw:TRAIT_TREE_CURRENCY_INFO_UPDATED() RefreshCharacter() end
function addon.hsw:COMBAT_RATING_UPDATE() addon:UpdatePlayerStats() end
function addon.hsw:PLAYER_EQUIPMENT_CHANGED()
	addon.ply_globes = nil; -- the item that adds a Water Shield globe may be the piece taken off: read again off the next shield (ScanPlayerBuffs)
	addon:UpdateEquipment();
	addon:UpdatePlayerStats();
end

function addon.hsw:GROUP_ROSTER_UPDATE()
	if addon.inCombat then -- someone joined/left mid-combat
		addon.UnitManager:Cache();
	end
end

--[[----------------------------------------------------------------------------
	Player casts (UNIT_SPELLCAST_SUCCEEDED). Forever gives addons no combat log,
	so this is where self-cast buffs, shields, the heal matcher, filler mana and
	the five-second rule are fed.
	Five-second rule: every successful cast that cost mana restarts it; time up
	to now is credited with the previous spend first. Clearcasting procs are not
	visible in combat, so only Inner Focus (our own cast) marks a free cast.
------------------------------------------------------------------------------]]
function addon:OnPlayerSpellcast(spellID)
	-- Oath of Light is sworn before the pull and lasts 1 hour, so it is marked in or out of combat.
	-- One Oath at a time: the new target takes it from the old one.
	if spellID == self.Paladin.OathOfLight then
		self.BuffTracker:UnmarkAll(spellID);
		self.BuffTracker:MarkTarget(self.HealMatcher:SentTarget(spellID), spellID, self.Paladin.OathOfLightDuration);
	end
	local s = self.Spells:Get(spellID);
	local back = s and self:CastManaReturn(s) or 0; -- every heal cast, in or out of combat: Litany of Light tracks the previous one
	-- the cast's name: the per-spell tallies are kept by it, and a totem is known by it (TalentValues)
	local spellName = s and s.name or self.Compat.PlainString((self.Compat.GetSpellInfo(spellID)));
	if spellName and WaterTotems[spellName] then -- in or out of combat: Mana Spring's mana and Healing Stream's ticks start or stop here
		self.ManaDeficit:OnWaterTotem(spellName == "Mana Spring Totem" and spellID or nil);
		self.HealMatcher:OnWaterTotem(spellID);
		if spellName == "Mana Tide Totem" then self.ManaDeficit:OnManaTide(ManaTideMana(spellID)) end
	end
	if not self.inCombat then
		-- between pulls the bar still moves, and the next fight starts where it stands
		local gained = not s and ManaRestoredBy(spellID) or 0;
		if gained > 0 then self.ManaDeficit:Gain(gained, nil, "potion " .. spellID) end
		local cost = SpellManaCost(spellID, s);
		local spent = cost - back;
		if spent > 0 then self.ManaDeficit:Spend(spent, nil, "cast " .. spellID) end
		self.HealMatcher:OnCastSucceeded(spellID); -- a HoT ticks on into the next fight
		dropOldOpeners();
		table.insert(openers, { s = s, spellName = spellName, target = self.HealMatcher:SentTarget(spellID), cost = cost, spent = spent, at = GetTime() });
		return;
	end
	local now = GetTime();

	-- buffs we cast ourselves are the only ones visible in combat
	if spellID == self.Shaman.WaterShield then
		-- recast in a fight: the old shield's globes cannot be read here. They are replaced, not
		-- spent, and a shield is refreshed with globes left (Stockade 2026-11-12: crediting them put
		-- the count 73 and 109 under the bar). Ones that did go unseen before it are not credited.
		self.BuffTracker:MarkCast(spellID, self.Shaman.WaterShieldDuration, self.ply_globes or self.Shaman.WaterShieldGlobes);
	elseif spellID == self.Priest.InnerFocus then
		self.BuffTracker:MarkCast(spellID, self.Priest.InnerFocusDuration);
	end

	-- shields are credited at cast time (absorbs are not observable)
	if self.AbsorbSpells[spellID] then
		local targetName = self.HealMatcher:SentTarget(spellID);
		local unit = self.UnitManager:FindByName(targetName);
		if unit then
			self.StatParser:DecompShieldCast(UnitGUID(unit), spellID);
			self.BuffTracker:MarkTarget(targetName, self.Priest.WeakenedSoul, self.Priest.WeakenedSoulDuration);
		end
	end

	self.HealMatcher:OnCastSucceeded(spellID, now);

	if spellName == "Mana Tide Totem" then
		local mana = ManaTideMana(spellID); -- the fight's tally, for the talent's row (TalentValues)
		self.SegmentManager:ForEachLive(function(seg) seg.manaTideMana = seg.manaTideMana + mana end);
	end

	-- a mana potion or rune: mana that came neither from the pool nor from regen
	if not s then
		local gained = ManaRestoredBy(spellID);
		if gained and gained > 0 then
			self.SegmentManager:ForEachLive(function(seg) seg:IncManaGained(gained) end);
			self.ManaDeficit:Gain(gained, now, "potion " .. spellID);
		elseif not gained and self.discoverSpells and not restoreWarned[spellID] then
			restoreWarned[spellID] = true;
			self:Discover("spell " .. tostring(spellID) .. " has no readable description: a mana potion would not be counted.");
		end
	end

	-- mana: free casts, filler accounting, five-second rule
	local cost = SpellManaCost(spellID, s);
	local free = false;
	if cost > 0 then
		for buffId in pairs(self.FreeCastBuffs) do
			if self.BuffTracker:Get(buffId) > 0 then
				self.BuffTracker:Consume(buffId); -- spent by this cast
				free = true;
				break;
			end
		end
	end
	if s then
		self:LogEvent("cast", s, self.HealMatcher:SentTarget(spellID), nil, nil, free and 0 or cost);
	elseif spellID == self.Shaman.WaterShield then
		-- not a heal, but the rows cannot say which crits found a globe without the time of each recast
		self:LogEvent("cast", { spellID = spellID, name = "Water Shield" }, nil, nil, nil, cost);
	end
	if cost <= 0 or free then return end
	local spent = cost - back; -- Litany and set bonuses return part of the cost
	tallyCast(s, spellName, spent);
	self.ManaDeficit:Spend(spent, now, "cast " .. spellID);
	self.SegmentManager:ForEachLive(function(seg) seg:AccumulateFSR(now) end);
	self.lastManaSpend = now;
end

--[[----------------------------------------------------------------------------
	Discover probes (/hsw discover on). Two reads ForeverAuras makes in combat that
	this addon does not (its code read 2026-12-04; neither seen in game here): a
	buff asked for by spell id where the reads by index are refused, and a totem
	slot's presence. A third, from BigWigs, is further down: the target of the
	player's cast. Each writes what the client answered to the discover log;
	nothing is counted from them.
------------------------------------------------------------------------------]]
-- A value for the log: a secret one cannot be printed.
local function shown(v)
	if issecretvalue and issecretvalue(v) then return "secret" end
	return tostring(v);
end

-- What a by-id aura call answered: no such call, a call that threw, no aura, a secret one, or an
-- aura with its stacks and whether its end time reads.
local function auraAnswer(f, ...)
	if not f then return "no API" end
	local ok, a = pcall(f, ...);
	if not ok then return "refused" end
	if a == nil then return "none" end
	if issecretvalue and issecretvalue(a) then return "secret" end
	return "up, stacks " .. shown(a.applications) .. ", end time " .. (shown(a.expirationTime) == "secret" and "secret" or "plain");
end

-- How secret the client says a spell's aura is, by the level's name (NeverSecret: readable in a fight).
local function auraSecrecy(spellID)
	if not (C_Secrets and C_Secrets.GetSpellAuraSecrecy) then return "no API" end
	local ok, level = pcall(C_Secrets.GetSpellAuraSecrecy, spellID);
	if not ok then return "refused" end
	if issecretvalue and issecretvalue(level) then return "secret" end
	for levelName, v in pairs(Enum.SecrecyLevel or {}) do
		if v == level then return levelName end
	end
	return tostring(level);
end

-- The buffs asked for: the ones the addon follows or that give mana, as seen while the reads by
-- index were open (a fight closes them), and Innervate, which comes mid-fight.
local probeIDs, lastBuffProbe = { [29166] = true }, nil;

-- On UNIT_AURA. The same answers as last time are not said again.
function addon:ProbeBuffsByID()
	if not self.discoverSpells then return end
	local open = true;
	for i = 1, 40 do
		local _, _, _, id, blocked = self.Compat.UnitAura("player", i);
		if blocked then open = false; break end
		if not id then break end
		if self.BuffTracker[id] or self.Compat.PlainString((self.Compat.GetSpellInfo(id))) == "Mana Spring"
			or (self.ManaDeficit.DrinkRateOf(id) or 0) > 0 or (self.ManaDeficit.BuffRateOf(id) or 0) > 0 then
			probeIDs[id] = true;
		end
	end
	local ids, parts = {}, {};
	for id in pairs(probeIDs) do ids[#ids + 1] = id end
	table.sort(ids);
	for _, id in ipairs(ids) do
		parts[#parts + 1] = string.format("%d %s: secrecy %s; by unit %s; by player %s", id, shown((self.Compat.GetSpellInfo(id))),
			auraSecrecy(id), auraAnswer(C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID, "player", id),
			auraAnswer(C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID, id));
	end
	local text = "buffs by id, index reads " .. (open and "open" or "closed") .. ": " .. table.concat(parts, " | ") .. ".";
	if text ~= lastBuffProbe then
		lastBuffProbe = text;
		self:Discover(text);
	end
end

local lastTotemProbe = {}; -- by slot

-- A totem was set down, replaced, killed or ran out. The slot is read as it stands now; all four
-- when the event's slot is secret. A slot that answers as it last did is not said again.
function addon.hsw:PLAYER_TOTEM_UPDATE(_, slot)
	if not addon.discoverSpells then return end
	local plain = addon.Compat.PlainNumber(slot);
	for s = plain or 1, plain or 4 do
		local ok, have, totemName, start, duration, _, _, spellID = pcall(GetTotemInfo, s);
		local reads = "refused";
		if ok then
			local hidden = "no API";
			if C_Secrets and C_Secrets.ShouldTotemSlotBeSecret then hidden = shown(C_Secrets.ShouldTotemSlotBeSecret(s)) end
			reads = string.format("have %s, name %s, start %s, duration %s, spell %s; slot secret: %s",
				shown(have), shown(totemName), shown(start), shown(duration), shown(spellID), hidden);
		end
		local text = string.format("totem slot %d%s, %s: %s.", s, plain and "" or " (the event's slot was secret)",
			inCombat("player") and "in combat" or "out of combat", reads);
		if text ~= lastTotemProbe[s] then
			lastTotemProbe[s] = text;
			addon:Discover(text);
		end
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
	if not UnitSpellTargetName then return "no API" end
	local ok, name = pcall(UnitSpellTargetName, "player");
	if not ok then return "refused" end
	if name == nil then return "none" end
	return nameShown(name);
end

local targetReads, lastTargetProbe = {}, nil; -- the reads of each cast not yet over, by cast GUID

-- A healing spell was sent, started, succeeded or failed (`moment`): the call is made at the first
-- three, and the cast is one line as it succeeds, beside the name the sent event gave. The reads are
-- kept by cast: a queued cast is sent before the one in flight succeeds. The same line is not said
-- twice running. An attack is not asked about: its target's name is not wanted.
function addon:ProbeCastTarget(moment, castGUID, spellID, sentName)
	if not self.discoverSpells then return end
	local s = self.Spells:Get(spellID);
	if not s then return end
	local reads = targetReads[castGUID] or {};
	local over = moment == "succeeded" or moment == "failed";
	targetReads[castGUID] = not over and reads or nil;
	if moment == "failed" then return end
	if moment == "sent" then reads.named = nameShown(sentName) end
	reads[moment] = castTargetAnswer();
	if moment ~= "succeeded" then return end
	local text = string.format("cast target of %s (%d), %s: the sent event named %s; UnitSpellTargetName at sent %s, at start %s, at succeeded %s.",
		s.name, spellID, inCombat("player") and "in combat" or "out of combat", reads.named or "not asked",
		reads.sent or "not asked", reads.start or "not asked", reads.succeeded);
	if text ~= lastTargetProbe then
		lastTargetProbe = text;
		self:Discover(text);
	end
end

--[[----------------------------------------------------------------------------
	Unit events. Player-only except UNIT_COMBAT, which reports heals on any unit.
------------------------------------------------------------------------------]]
local function AccumulateNow()
	local now = GetTime();
	addon.ManaDeficit:Advance(now); -- in or out of combat: the bar regenerates between pulls too
	if addon.inCombat then
		addon.SegmentManager:ForEachLive(function(seg) seg:AccumulateFSR(now) end);
	end
end

local function UnitEventHandler(_, e, ...)
	if e == "UNIT_AURA" then
		AccumulateNow();          -- credit elapsed time at the old casting-regen share (Innervate etc.)
		addon:ScanPlayerBuffs();
		addon:ProbeBuffsByID();
		addon:UpdatePlayerStats();
	elseif e == "UNIT_STATS" then
		AccumulateNow();
		addon:UpdatePlayerStats();
	elseif e == "UNIT_POWER_UPDATE" then
		local _, powerType = ...;
		if addon.Compat.PlainString(powerType) == "MANA" then
			addon.ManaDeficit:OnPower(GetTime());
			-- a tick every 2 s while the bar is below full: the regen rates are read again, so a drink
			-- or buff they picked up or let go of since the last aura event does not linger
			AccumulateNow();
			addon:UpdatePlayerStats();
		end
	elseif e == "UNIT_COMBAT" then
		local unit, action, flag, amount = ...;
		addon.HealMatcher:OnUnitCombat(unit, action, flag, amount);
	elseif e == "UNIT_SPELLCAST_SENT" then
		local _, target, castGUID, spellID = ...;
		addon.HealMatcher:OnCastSent(spellID, target, nil, castGUID);
		addon:ProbeCastTarget("sent", castGUID, spellID, target);
	elseif e == "UNIT_SPELLCAST_FAILED" or e == "UNIT_SPELLCAST_FAILED_QUIET" or e == "UNIT_SPELLCAST_INTERRUPTED" then
		local _, castGUID, spellID = ...;
		addon.HealMatcher:OnCastFailed(spellID, castGUID);
		addon:ProbeCastTarget("failed", castGUID, spellID);
	elseif e == "UNIT_SPELLCAST_START" then
		addon.CastTracker:StartCast(...);
		addon:ProbeCastTarget("start", select(2, ...));
	elseif e == "UNIT_SPELLCAST_SUCCEEDED" then
		local _, castGUID, spellID = ...;
		addon.CastTracker:FinishCast(...);
		addon:OnPlayerSpellcast(spellID);
		addon:ProbeCastTarget("succeeded", castGUID, spellID);
	end
end

function addon:SetupUnitEvents()
	self.frame:RegisterUnitEvent("UNIT_AURA", "player");
	self.frame:RegisterUnitEvent("UNIT_STATS", "player");
	self.frame:RegisterUnitEvent("UNIT_POWER_UPDATE", "player"); -- the time of each mana change: none come while the bar is full
	self.frame:RegisterUnitEvent("UNIT_SPELLCAST_START", "player");
	self.frame:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player");
	self.frame:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player");
	self.frame:RegisterUnitEvent("UNIT_SPELLCAST_FAILED_QUIET", "player"); -- Forever: a queued cast sends twice, one copy fails quietly
	self.frame:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player");
	self.frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player");
	self.frame:RegisterEvent("UNIT_COMBAT"); -- every unit: our heals land on anyone
	self.frame:SetScript("OnEvent", UnitEventHandler);
end

--[[----------------------------------------------------------------------------
	Registration. COMBAT_LOG_EVENT_UNFILTERED is a protected action on Forever
	(ADDON_ACTION_BLOCKED) and is not registered.
------------------------------------------------------------------------------]]
addon.hsw:RegisterEvent("PLAYER_REGEN_DISABLED");
addon.hsw:RegisterEvent("PLAYER_REGEN_ENABLED");
addon.hsw:RegisterEvent("PLAYER_EQUIPMENT_CHANGED");
addon.hsw:RegisterEvent("PLAYER_ENTERING_WORLD");
addon.hsw:RegisterEvent("ENCOUNTER_START");
addon.hsw:RegisterEvent("ENCOUNTER_END");
addon.hsw:RegisterEvent("COMBAT_RATING_UPDATE");
addon.hsw:RegisterEvent("GROUP_ROSTER_UPDATE");
addon.hsw:RegisterEvent("CHARACTER_POINTS_CHANGED");
-- Registering an event name the client does not know throws. On Forever a talent point spend fires only
-- TRAIT_TREE_CURRENCY_INFO_UPDATED (probe 2026-10-07); the other two stay for respec / login paths.
pcall(addon.hsw.RegisterEvent, addon.hsw, "PLAYER_TALENT_UPDATE");
pcall(addon.hsw.RegisterEvent, addon.hsw, "TRAIT_TREE_CURRENCY_INFO_UPDATED");
pcall(addon.hsw.RegisterEvent, addon.hsw, "PLAYER_TOTEM_UPDATE"); -- the discover probe of a totem's slot
