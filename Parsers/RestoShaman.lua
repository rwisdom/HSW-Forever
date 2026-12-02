local name, addon = ...;

addon.SpecInfo = addon.SpecInfo or {};
addon.SpecInfo[addon.SpellType.SHAMAN] = {
	{
		key = "Resto Shaman",
		value = "Crit includes the mana Water Shield returns on heal crits (2% of max mana, valued at filler healing-per-mana) while the shield is up; the returned mana also comes off the filler mana spent. Intellect includes Mental Quickness (Healing from Int). Riptide's Chain Heal bonus and Healing Way are captured automatically from the heal amounts. Healing Stream Totem ticks carry the coefficient measured in game (0.016 a tick) and cannot crit. Earthfury: with 5 pieces the average mana returned comes off the Healing Wave and Lesser Healing Wave cost; with 8 pieces Healing Wave jumps are credited to Healing Wave.",
	},
	{
		key = "Values",
		value = "Talent, relic and trinket values are in points of Healing: the healing each one produced in this fight over the healing one point of Healing produced. Healing per point is the average over the points taken. ~ marks an estimate; a dash means no healing value. Each relic is priced as if it had been worn. Restorative Totems counts Healing Stream Totem only, Riptide its own healing less its mana, Mana Tide Totem your own share of the mana. Trinkets count their stats, not their use or proc effects.",
	},
};

--[[----------------------------------------------------------------------------
	Tidal Mastery: +1% crit per rank on healing spells.
	Verified in game 2026-10-21: not in GetSpellCritChance(4) (5/5 ranks, Nature == Frost == Holy), so it is added here.
	Thundering Strikes ("all spells and attacks") IS on the sheet (+5.00 Nature at 5/5), so it is not added.
------------------------------------------------------------------------------]]
local function CritChance(ev, s, destUnit, C)
	return C + 0.01 * addon:GetTalentRank("Tidal Mastery");
end

--[[----------------------------------------------------------------------------
	Water Shield: a heal crit restores 2% of max mana while a globe remains, and
	spends the globe (three to a cast, four with an item that adds one; hits on the shaman spend them too).
	Value per 1% crit = 0.01 * 0.02 * maxMana * HPM.
------------------------------------------------------------------------------]]
local function CriticalStrike(ev, s, heal, destUnit, C, CB, seg)
	if not s.canCrit or addon.BuffTracker:Get(addon.Shaman.WaterShield) == 0 then return 0 end
	return 0.01 * 0.02 * (addon.ply_maxmana or 0) * seg:GetFillerHPM();
end

-- The mana Water Shield actually returns on this crit while a globe remains (2% of max mana).
-- "Only one globe will activate every few seconds": a second crit in the same instant (a Chain
-- Heal's hits land in one frame) gets nothing and leaves its globe. The wait itself has not been
-- timed (checklist B12), so a crit in a later frame still takes one.
local lastReturn; -- GetTime() of the last crit that took a globe
local function ManaReturn(ev, s, heal, destUnit)
	local shield = addon.Shaman.WaterShield;
	if not s.canCrit or addon.BuffTracker:Get(shield) == 0 then return 0 end
	local now = GetTime();
	if now == lastReturn then return 0 end
	lastReturn = now;
	addon.BuffTracker:UseCharge(shield);
	if addon.BuffTracker:Get(shield) == 0 then -- the last globe: one more would have been spent too (Totem of Sustaining)
		addon.SegmentManager:ForEachLive(function(seg) seg.shieldsEmptied = seg.shieldsEmptied + 1 end);
	end
	return 0.02 * (addon.ply_maxmana or 0);
end

--[[----------------------------------------------------------------------------
	Mental Quickness: 15% of Intellect per rank becomes +Healing.
------------------------------------------------------------------------------]]
local function Intellect(ev, s, heal, destUnit, _SP, seg)
	return 0.15 * addon:GetTalentRank("Mental Quickness") * _SP;
end

addon.StatParser:Create(addon.SpellType.SHAMAN, {
	CritChance = CritChance,
	CriticalStrike = CriticalStrike,
	Intellect = Intellect,
	ManaReturn = ManaReturn,
});
