local name, addon = ...;

addon.SpecInfo = addon.SpecInfo or {};
addon.SpecInfo[addon.SpellType.SHAMAN] = {
	{
		key = "Resto Shaman",
		value = "Crit includes the mana Water Shield returned on the fight's direct heal crits (2% of max mana a globe, valued at filler healing-per-mana; a tick's crit, Riptide's among them, takes no globe): one percent more crit is worth that mana over a hundred times your crit chance, times the share of those crits that found a globe (one more crit also empties the shield sooner). Recast the shield whenever it is below three globes and that share stays near one. The returned mana also comes off the filler mana spent. Intellect includes Mental Quickness (Healing from Int). Riptide's Chain Heal bonus and Healing Way are captured automatically from the heal amounts. Healing Stream Totem ticks carry the coefficient measured in game (0.0186 a tick) and crit as other ticks do. Earthfury: with 5 pieces the average mana returned comes off the Healing Wave and Lesser Healing Wave cost; with 8 pieces Healing Wave jumps are credited to Healing Wave.",
	},
	{
		key = "Values",
		value = "Talent, relic and trinket values are in points of Healing: the healing each one produced in this fight over the healing one point of Healing produced. Healing per point is the average over the points taken. ~ marks an estimate; a dash means no healing value. Each relic is priced as if it had been worn. Restorative Totems counts Healing Stream Totem only, Purification its healing and (as an estimate) its shorter Healing Wave and Chain Heal casts, Riptide its own healing less its mana, Mana Tide Totem your own share of the mana. Trinkets count their stats, not their use or proc effects.",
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
	Not every crit finds a globe (Zul'Farrak 2026-12-03: 152 of 209), so crit is worth the mana
	the fight's crits were in fact returned: at crit chance C that mana grows by 1 / (100 * C) of
	itself for 1% more crit, were one more crit to find a globe as often as the others did
	(`found`, returns over crits). It does not quite: it also takes a globe a later crit would
	have had. With the shield recast D seconds after it empties, returns come at
	3L / (3 + L * D) for L crits a second, `found` is 3 / (3 + L * D), and one more crit a
	second adds found ^ 2 returns. A recast as soon as a globe is gone misses fewer, and the
	form holds there as `found` nears 1; it holds to first order for crits of one Chain Heal
	landing in one instant as well. So:
	value per 1% crit = returned mana / (100 * C) * found * HPM over the fight, spread evenly
	over its direct hits that can crit. A tick's crit takes no globe (ManaReturn), so ticks
	carry none of it and are not among the crits that could have found one.
------------------------------------------------------------------------------]]
local function CriticalStrike(ev, s, heal, destUnit, C, CB, seg, fight)
	if ev == "SPELL_PERIODIC_HEAL" or not s.canCrit or C <= 0 or fight.critHits == 0 or fight.critsLanded == 0 then return 0 end
	local found = math.min(fight.shieldReturns / fight.critsLanded, 1);
	return fight.shieldMana * found / fight.critHits / (100 * C) * seg:GetFillerHPM();
end

-- The mana Water Shield actually returns on this crit while a globe remains (2% of max mana).
-- "Only one globe will activate every few seconds": a crit less than GLOBE_WAIT after the last
-- one that took a globe gets nothing and leaves its globe (a Chain Heal's hits land in one frame;
-- two casts' crits can be a second or two apart). Timed in game 2026-12-15 from hits on the
-- shaman, which spend globes the same way (checklist B12): of 36 globes none went less than 3.7 s
-- after the one before, hits 3.2 to 3.5 s after a globe took nothing, and a recast did not end
-- the wait. Heal crits keep the same wait (2026-12-16, 25 crits out of combat, the globes read
-- off the buff): the six that got nothing came 3.0 to 3.5 s after a globe, the nearest that took
-- one 4.4 s. So the wait is 3.5 s or a little more, and at most 3.8.
-- A globe a hit took in a fight is not seen here, so the wait after one is not kept.
-- A tick's crit takes no globe (Maraudon 2026-12-16, the globes read off the buff before and after
-- 26 fights: 44 went, direct heals' crits alone give 31 to 45 and every crit 56; and the player's
-- own eye on Riptide).
local GLOBE_WAIT = 3.6;
local lastReturn; -- GetTime() of the last crit that took a globe
local function ManaReturn(ev, s, heal, destUnit)
	local shield = addon.Shaman.WaterShield;
	if ev == "SPELL_PERIODIC_HEAL" or not s.canCrit or addon.BuffTracker:Get(shield) == 0 then return 0 end
	local now = GetTime();
	if lastReturn and now - lastReturn < GLOBE_WAIT then return 0 end
	lastReturn = now;
	addon.BuffTracker:UseCharge(shield);
	local emptied = addon.BuffTracker:Get(shield) == 0; -- the last globe: one more would have been spent too (Totem of Sustaining)
	local mana = 0.02 * (addon.ply_maxmana or 0);
	addon.SegmentManager:ForEachLive(function(seg)
		if emptied then seg.shieldsEmptied = seg.shieldsEmptied + 1 end
		seg.shieldMana, seg.shieldReturns = seg.shieldMana + mana, seg.shieldReturns + 1;
	end);
	return mana;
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
