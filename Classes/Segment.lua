local name, addon = ...;
local date = date;

--[[----------------------------------------------------------------------------
	Segment Class - Stores stat allocations for one fight (or the Total)

	segment.t holds per-heal derivatives in "healing per 1 stat point".
	Time/mana based values (MP5, Int mana pool, Spirit regen) are live getters
	built from the filler-spell healing-per-mana (HPM) and elapsed time, so they
	stay correct for the live panel, the Total segment and merged segments.
------------------------------------------------------------------------------]]
local Segment = {};

local function getStatTable()
	return { heal = 0, crit = 0, haste_hpct = 0, int = 0, spirit = 0 };
end

local copy = addon.Util.CopyTable;

function Segment.Create(id)
	local self = copy(Segment);
	self.t = getStatTable();
	self.id = id;
	self.nameSet = false;
	self.totalHealing = 0;
	self.fillerHealing = 0;
	self.fillerCasts = 0;
	self.fillerManaSpent = 0;   -- absolute mana
	self.manaRestore = 0;
	self.manaSpent = 0;         -- every cast that cost mana (heals, shocks, totems): what drains the pool
	self.manaGained = 0;        -- mana potions and runes drunk in the fight, at their tooltip average (Events.lua)
	self.poolShare = 0;         -- share of the mana pool the fight emptied, fixed at fight end (addon:EndFight); a total holds the sum of its fights' shares
	self.deficitStart = 0;      -- mana below a full bar at the fight's start and end (addon.ManaDeficit):
	self.deficitEnd = 0;        -- poolShare is their rise over max mana
	self.timeInFSR = 0;         -- seconds inside the five-second rule
	self.timeOutsideFSR = 0;
	self.castPctWeighted = 0;   -- sum of (casting regen / base regen) * dt
	self.totalDuration = 0;
	self.startTime = GetTime();
	self.fsrLastAccum = self.startTime;
	self.startTimeStamp = date("%b %d, %I:%M %p");
	self.chainHaste = 0;
	self.chainCasts = 0;
	self.debug = {};
	self.bossFight = false;
	self.events = {};           -- CSV rows of every cast and attributed heal (addon:LogEvent), exported from the history tab
	self.hits = {};             -- spellID -> { direct = { n=, crit= }, tick = { n=, crit= }, targets = { [name] = count } }, counted by HealMatcher; priced at fight end (StatParser:ApplyTotals)
	self.fights = 0;            -- Total only: fights priced with healing since it began (named in the history entry)
	self.spells = {};           -- spell name (every rank together) -> tallies, see Segment:Spell; read by TalentValues
	self.totemMana = 0;         -- mana paid on casts whose spell name ends in "Totem" (Events.lua)
	self.manaTideMana = 0;      -- mana the shaman's own Mana Tide Totem casts restored to the shaman (Events.lua)
	self.shieldsEmptied = 0;    -- times a heal crit spent Water Shield's last globe (Parsers/RestoShaman.lua)
	self.shieldMana = 0;        -- mana Water Shield returned on heal crits: manaRestore less the globes that went to hits (Parsers/RestoShaman.lua)
	self.shieldReturns = 0;     -- and how many crits returned it
	self.critHits = 0;          -- a fight's direct hits that can crit, as priced (StatParser:ApplyTotals)
	self.critsLanded = 0;       -- and how many of them crit
	return self;
end

--[[----------------------------------------------------------------------------
	Live getters
------------------------------------------------------------------------------]]
-- Healing per point of mana, from filler spells. Mana returned on crits (Illumination, Water
-- Shield) funds further casts, so it comes off the mana spent, as the Earthfury return does at cast.
function Segment:GetFillerHPM()
	local net = self.fillerManaSpent - self.manaRestore;
	if net <= 0 then return 0 end
	return self.fillerHealing / net;
end

-- Healing attributable to 1 mp5 over this segment (continuous, FSR-independent).
function Segment:GetMP5()
	return self:GetDuration() / 5 * self:GetFillerHPM();
end

-- Healing attributable to the mana pool from 1 Intellect, for the share of the pool that was spent:
-- one fight's share, or for a total the sum of its fights' shares.
function Segment:GetIntManaValue()
	return addon.ManaPerInt * (addon.ply_intmult or 1) * self:GetFillerHPM() * self.poolShare;
end

-- Seconds of full-rate Spirit regen: the time outside the FSR, the (casting/base) share of the time inside it.
function Segment:EffectiveRegenSeconds()
	local total = self.timeInFSR + self.timeOutsideFSR;
	if total <= 0 then return 0 end
	local castPctAvg = self.castPctWeighted / total;
	return self.timeOutsideFSR + castPctAvg * self.timeInFSR;
end

-- Healing attributable to the regen from 1 Spirit.
function Segment:GetSpiritRegenValue()
	return (addon.RegenPerSpirit or 0) * (addon.ply_spiritmult or 1) * self:EffectiveRegenSeconds() * self:GetFillerHPM();
end

-- Haste HPCT: chain-cast based estimate, capped by the per-heal upper bound.
function Segment:GetHasteHPCT()
	if self.chainCasts == 0 or self.fillerCasts == 0 then return 0 end
	local avgFillerHealingPerCast = self.fillerHealing / self.fillerCasts;
	local avgHasteDuringChainCasts = self.chainHaste / self.chainCasts;
	local est = avgFillerHealingPerCast * self.chainCasts / (1 + avgHasteDuringChainCasts) / 100; -- per 1% haste
	return math.min(est, self.t.haste_hpct);
end

--[[----------------------------------------------------------------------------
	Five-second-rule time accounting. Splits [fsrLastAccum, now] exactly into
	time inside the FSR (first FSR_SECONDS after addon.lastManaSpend) and outside.
------------------------------------------------------------------------------]]
function Segment:AccumulateFSR(now)
	if self.startTime < 0 then return end -- ended segment
	now = now or GetTime();
	local dt = now - self.fsrLastAccum;
	if dt <= 0 then return end
	local sinceSpend = self.fsrLastAccum - (addon.lastManaSpend or -math.huge);
	local inFSR = math.max(0, math.min(dt, addon.FSR_SECONDS - sinceSpend));
	self.timeInFSR = self.timeInFSR + inFSR;
	self.timeOutsideFSR = self.timeOutsideFSR + (dt - inFSR);
	self.castPctWeighted = self.castPctWeighted + (addon.ply_castpct or 0) * dt;
	self.fsrLastAccum = now;
end

--[[----------------------------------------------------------------------------
	AllocateHeal - add per-heal derivatives
------------------------------------------------------------------------------]]
function Segment:AllocateHeal(heal, crit, haste_hpct, int, spirit, spellId)
	self.t.heal       = self.t.heal + heal;
	self.t.crit       = self.t.crit + crit;
	self.t.haste_hpct = self.t.haste_hpct + haste_hpct;
	self.t.int        = self.t.int + int;
	self.t.spirit     = self.t.spirit + spirit;
	if HSW_ENABLE_FOR_TESTING and spellId then
		self.debug[spellId] = (self.debug[spellId] or 0) + heal;
	end
end

--[[----------------------------------------------------------------------------
	CountHeal - one heal attributed by HealMatcher. Amounts are secret on the release
	client, so the segment keeps counts and is priced from the session totals later.
------------------------------------------------------------------------------]]
function Segment:CountHeal(spellID, ev, targetName, crit)
	local h = self.hits[spellID];
	if not h then
		h = { direct = { n = 0, crit = 0 }, tick = { n = 0, crit = 0 }, targets = {} };
		self.hits[spellID] = h;
	end
	local part = ev == "SPELL_PERIODIC_HEAL" and h.tick or h.direct;
	part.n = part.n + 1;
	if crit then part.crit = part.crit + 1 end
	if targetName then h.targets[targetName] = (h.targets[targetName] or 0) + 1 end
end

-- The unit a spell hit most often this segment; nil when it hit nobody we could name.
function Segment:TopTarget(spellID)
	local h = self.hits[spellID];
	local best, bestN;
	for unitName, n in pairs(h and h.targets or {}) do
		if not bestN or n > bestN then best, bestN = unitName, n end
	end
	return best;
end

-- Tallies of one spell over the segment, made on first use:
--   healing   effective healing (StatParser:CreditHealing)
--   crit      healing per 1% crit (StatParser:Allocate)
--   casts     casts that cost mana (Events.lua), with
--   mana      the mana paid for them, returns taken off,
--   baseMana  their table cost and
--   castTime  their table cast time, summed
function Segment:Spell(spellName)
	local r = self.spells[spellName];
	if not r then
		r = { healing = 0, crit = 0, casts = 0, mana = 0, baseMana = 0, castTime = 0 };
		self.spells[spellName] = r;
	end
	return r;
end

function Segment:GetDuration()
	local d = self.totalDuration;
	if self.startTime >= 0 then d = d + (GetTime() - self.startTime) end
	return d;
end

function Segment:End()
	self:AccumulateFSR(GetTime());
	self:SnapshotTalentsAndEquipment();
	self.totalDuration = self.totalDuration + (GetTime() - self.startTime);
	self.startTime = -1;
end

--[[----------------------------------------------------------------------------
	SnapshotTalentsAndEquipment
------------------------------------------------------------------------------]]
-- Item data is secret in combat (a boss pull ends the trash segment mid-fight): a slot that cannot
-- be read plainly is left out rather than written to the saved variables.
-- priced: also keep the item's stats and whether it has a use effect (a trinket: TalentValues.Trinket).
local function FetchItemInfoFromSlot(t, id, priced)
	local P, N = addon.Compat.PlainString, addon.Compat.PlainNumber;
	local link = P(GetInventoryItemLink("player", id));
	if link then
		local iname, _, _, ilvl, _, _, _, _, _, icon = addon.Compat.GetItemInfo(link);
		iname, ilvl, icon = P(iname), N(ilvl), N(icon) or P(icon);
		if ilvl and icon and iname then
			t[id] = { link = link, name = iname, ilvl = ilvl, icon = icon };
			if priced then
				local stats = {};
				for k, v in pairs(addon.Compat.GetItemStats(link) or {}) do stats[k] = N(v) end
				t[id].stats = stats;
				t[id].use = addon.Compat.GetItemSpell(link) ~= nil or nil;
			end
		end
	end
end

function Segment:SnapshotTalentsAndEquipment()
	self.talentsSnapshot = true;
	self.selectedTalents = addon.Util.GetTalentSnapshot();
	self.gear = self.gear or {};
	FetchItemInfoFromSlot(self.gear, 13, true);
	FetchItemInfoFromSlot(self.gear, 14, true);
	FetchItemInfoFromSlot(self.gear, 18); -- the relic (slot confirmed in game 2026-11-21)
end

--[[----------------------------------------------------------------------------
	Increment functions
------------------------------------------------------------------------------]]
function Segment:IncChainCasts()
	self.chainHaste = self.chainHaste + (addon.ply_hst or 0);
	self.chainCasts = self.chainCasts + 1;
end

function Segment:IncTotalHealing(amount) self.totalHealing = self.totalHealing + amount end
function Segment:IncFillerHealing(amount) self.fillerHealing = self.fillerHealing + amount end

function Segment:IncFillerCasts(manaCost)
	self.fillerCasts = self.fillerCasts + 1;
	self.fillerManaSpent = self.fillerManaSpent + manaCost;
end

function Segment:IncManaSpent(manaCost) self.manaSpent = self.manaSpent + manaCost end
function Segment:IncManaGained(amount) self.manaGained = self.manaGained + amount end

-- Mana returned on crits: taken off the filler mana spent (GetFillerHPM). Its value per 1% crit is
-- credited per heal by the parsers.
function Segment:IncManaRestore(amount) self.manaRestore = self.manaRestore + amount end

--[[----------------------------------------------------------------------------
	Debug - print internal values of this segment to chat
------------------------------------------------------------------------------]]
function Segment:Debug()
	print("StatTable (healing per 1 stat point)");
	for k, v in pairs(self.t) do print(string.format("t.%s = %.5f", k, v)) end
	print("Live getters");
	print(string.format("fillerHPM = %.5f  mp5 = %.5f  intMana = %.5f  spiritRegen = %.5f  hasteHPCT = %.5f",
		self:GetFillerHPM(), self:GetMP5(), self:GetIntManaValue(), self:GetSpiritRegenValue(), self:GetHasteHPCT()));
	print("Counters");
	for k, v in pairs(self) do
		if type(v) == "number" then print(string.format("%s = %.5f", k, v)) end
	end
	print(string.format("duration = %.5f", self:GetDuration()));
	print("Healing per spellID");
	for k, v in pairs(self.debug) do print(string.format("%s = %.5f", k, v)) end
	print("Hits per spellID (direct n/crit, tick n/crit)");
	for id, h in pairs(self.hits) do
		print(string.format("%s: direct %d/%d tick %d/%d top=%s", id, h.direct.n, h.direct.crit, h.tick.n, h.tick.crit, tostring(self:TopTarget(id))));
	end
	print("pending = " .. tostring(self.pendingSince ~= nil));
end

addon.Segment = Segment;
