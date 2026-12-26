local name, addon = ...;
local S, T = addon.Spells, addon.SpellType;

-- Applies fn(entry, id) to every rank of the named spell.
local function eachRank(spellName, fn)
	for id, s in pairs(S) do
		if type(id) == "number" and s.name == spellName then fn(s, id) end
	end
end

--[[----------------------------------------------------------------------------
	Coefficients the JSON tooltips do not carry.
	VERIFY in game (Task 17): /hsw debug should show _SP close to the coefficient.
------------------------------------------------------------------------------]]
eachRank("Tranquility", function(s) s.coeffTick = 0.214 end);       -- Classic value
eachRank("Power Word: Shield", function(s) s.coeff = 0.10 end);     -- Classic value; credited at cast (StatParser:DecompShieldCast)
-- Swiftmend heals "the full duration" of the HoT; approximated as Rejuvenation R11 (4 ticks: coeff 4*0.20, base 776).
S[18562].coeff = 0.80;
S[18562].base = 776;
S[18562].level = nil; -- learned at 25, but its size is the HoT's it takes: not a rank the character outlevels (Spells:Coeffs)
-- Healing Stream Totem, measured in game 2026-12-16 (level 53 shaman, rank 2, 296 +Healing,
-- Purification 5/5; checklist B11): 2,103 over 156 ticks in two fights, 12.67 a tick with the 20
-- flagged as crits counted one and a half, so (12.67 / 1.10 - 6) / 296 = 0.0186. The tooltip reads 12
-- a tick there and 6 at 0 +Healing (Purification's 10% is on the totem); the two tooltips below
-- allow 0.0169 to 0.0197. The first measurement (2026-11-22, level 37, 30 ticks at 67 +Healing) gave
-- 0.016, give or take 0.005. Classic's 0.045 would make a tick 21 at 296.
-- No level: the coefficient does not fall as the character outlevels the rank (Spells:Coeffs). At
-- level 53 rank 1, learned at 20, reads 11 a tick at 296 +Healing and rank 2, learned at 30, reads
-- 12: both the whole 0.0186, where the ramp would leave 21% and 69% of it.
-- The ticks crit, each for one and a half: 20 of 156 on 2026-12-16 and 6 of 56 on 2026-12-26 (level
-- 60, rank 5, out of combat). None of 103 did on 2026-11-22, and canCrit was false from then until
-- the second of those runs showed that such a crit takes no Water Shield globe (the globes read off
-- the buff at every tick: three throughout; RestoShaman's ManaReturn gives a tick none).
-- Not a filler: one stands at a time, for 5 min, so more mana buys no more of its healing, and one
-- dropped before the pull heals through the fight with no mana spent in it.
eachRank("Healing Stream Totem", function(s) s.coeffTick = 0.0186; s.level = nil; s.filler = false end);
-- Riptide, measured in game 2026-12-26 (level 60 shaman, 384 and 0 +Healing, Purification 5/5;
-- checklist B16): a tick of rank 1, learned at 40, healed 182.38 and 97.85, of rank 2 210.98 and
-- 126.53, of rank 3 261.42 and 177.08. Each is (base + 0.20 x +Healing) x 1.10 with the table's
-- base and the whole coefficient (0.200, 0.200, 0.200), where the ramp would leave rank 1 86% of
-- it (170.9 a tick). Direct heals learned at 40 had lost a tenth of theirs in the run of the day
-- before. Not known: whether that is Riptide's own, or every HoT's (Spells:Coeffs).
eachRank("Riptide", function(s) s.level = nil end);
-- Prayer of Mending keeps coeff 0 (_SP = 0) until measured in game.

--[[----------------------------------------------------------------------------
	Combat-log ids that differ from the spellbook id.
	Pre-filled from Classic; confirm and extend with "/hsw discover on" (Task 17).
	Still unknown: Holy Shock R1 (book 1311606), Penance bolts, Prayer of Mending heal,
	Wild Growth tick, Light's Vigil party heal, Tranquility tick.
------------------------------------------------------------------------------]]
S:Alias(25914, 20473); -- Holy Shock heal, Rank 2
S:Alias(25913, 20929); -- Holy Shock heal, Rank 3
S:Alias(25903, 20930); -- Holy Shock heal, Rank 4
-- Healing Stream Totem: the damage meter credits the totem's healing to the shaman under the id of
-- the tick, "Healing Stream" (seen in game 2026-11-21 for rank 2: `healing spell 6371 (Healing
-- Stream) is not in the database`, and the fight priced at no healing). The other ranks are
-- Classic's ids, not yet seen.
S:Alias(5672, 5394);   -- Rank 1
S:Alias(6371, 6375);   -- Rank 2 (seen)
S:Alias(6372, 6377);   -- Rank 3
S:Alias(10460, 10462); -- Rank 4
S:Alias(10461, 10463); -- Rank 5

--[[----------------------------------------------------------------------------
	Spec constants, lookup sets, tracked buffs
------------------------------------------------------------------------------]]
addon.Priest  = { InnerFocus = 14751, InnerFocusDuration = 60, WeakenedSoul = 6788, WeakenedSoulDuration = 15 };
addon.Druid   = { Clearcasting = 16870, Innervate = 29166 };
addon.Shaman  = { WaterShield = 408510, WaterShieldDuration = 600, WaterShieldGlobes = 3, WaterShieldReturn = 0.02 }; -- verified in game 2026-10-21: cast id and aura id are both 408510, 3 charges, 600 s
addon.Paladin = { OathOfLight = 1328548, OathOfLightDuration = 3600 }; -- talent spell (hotfix 2026-10-30; 1 hour since Blizzard's notes of 12 Dec 2026, 5 min before); marked on its target at cast (Events.lua)
-- Flat healing the Oath adds on its target, subtracted before the +Healing derivative
-- (Parsers/HolyPaladin.lua). Blizzard's notes of 12 Dec 2026 (400 / 115 / 230 before): the talent
-- reads "up to" 600 / 350 / 600, and the export's tooltip of the spell at level 60 reads
-- 380 / 221 / 380, which is 38/60 of those. Read as the full amount up to level 38 and 38 / level
-- of it above: a rule inferred from that one pair of texts, not seen in game (checklist C5).
addon.Paladin.OathBonus = { ["Holy Light"] = 600, ["Flash of Light"] = 350, ["Holy Shock"] = 600 };
addon.Paladin.OathFullLevel = 38;

--[[----------------------------------------------------------------------------
	Earthfury set bonuses (seen in game 2026-10-22, Stockade log). addon.ply_earthfury counts the pieces worn.
	5 pieces: a Healing Wave or Lesser Healing Wave cast has a 25% chance to return 35% of its base cost.
	8 pieces: Healing Wave jumps to up to two more units, each jump 80% weaker, in the frame of the main heal.
------------------------------------------------------------------------------]]
addon.Shaman.Earthfury = {
	pieces = { "Earthfury Belt", "Earthfury Boots", "Earthfury Bracers", "Earthfury Epaulets", "Earthfury Gauntlets", "Earthfury Helmet", "Earthfury Legguards", "Earthfury Vestments" },
	manaPieces = 5, jumpPieces = 8,
};

--[[----------------------------------------------------------------------------
	Litany of Light (Holy priest, row 5): a heal cast returns 5% per rank of its base cost when
	the previous heal was a different spell (another rank of the same spell is the same spell).
	The previous heal is tracked on every cast, in or out of combat.
------------------------------------------------------------------------------]]
local lastHealCast;

-- Mana a cast of s returns on average: taken off the filler cost (Events.lua). Called for every
-- cast of a database spell so Litany of Light sees the previous heal.
function addon:CastManaReturn(s)
	local back = 0;
	local litany = self:GetTalentRank("Litany of Light");
	if litany > 0 and lastHealCast and lastHealCast ~= s.name then
		back = back + 0.05 * litany * s.manaCost;
	end
	lastHealCast = s.name;
	if (self.ply_earthfury or 0) >= self.Shaman.Earthfury.manaPieces and (s.name == "Healing Wave" or s.name == "Lesser Healing Wave") then
		back = back + 0.25 * 0.35 * s.manaCost;
	end
	return back;
end

-- Water Shield (tooltip seen in game 2026-11-13): "When a spell, melee, or ranged attack hits the
-- caster or when one of the caster's spells gets a critical result, 2% of maximum mana is restored
-- to the caster, expending one water globe." A heal crit of ours is credited as it lands
-- (Parsers/RestoShaman.lua). This credits globes that went any other way, counted from the buff's
-- charges once they can be read. In a fight the mana comes off the filler mana like a crit return.
function addon:CreditWaterShield(globes)
	local mana = globes * self.Shaman.WaterShieldReturn * (self.ply_maxmana or 0);
	if mana <= 0 then return end
	if self.inCombat then self.StatParser:IncManaRestore(mana) else self.ManaDeficit:Gain(mana, nil, "water shield") end
end

-- Units a cast of s jumps to after its target (HealMatcher).
function addon:CastJumps(s)
	if (self.ply_earthfury or 0) < self.Shaman.Earthfury.jumpPieces then return 0 end
	return s.name == "Healing Wave" and 2 or 0;
end

-- Casts made under these buffs cost no mana: they do not start the five-second rule.
addon.FreeCastBuffs = { [addon.Priest.InnerFocus] = true, [addon.Druid.Clearcasting] = true };

-- Spell ids credited as healing when cast (all Power Word: Shield ranks); never opens a heal expectation.
addon.AbsorbSpells = {};
eachRank("Power Word: Shield", function(_, id) addon.AbsorbSpells[id] = true end);

addon.BuffTracker:Track(addon.Priest.InnerFocus);
addon.BuffTracker:Track(addon.Druid.Clearcasting);
addon.BuffTracker:Track(addon.Shaman.WaterShield);
