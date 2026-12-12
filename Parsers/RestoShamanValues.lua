local name, addon = ...;

--[[----------------------------------------------------------------------------
	Resto Shaman: what each talent and relic was worth in a segment (Classes/TalentValues.lua).
	Every fn returns healing; rank is the points taken. Rough entries rest on an
	assumption, named beside them. Talents not listed heal nothing (threat, pushback,
	armor, Reincarnation, Nature's Swiftness, damage and melee talents).
	Mana cost reductions are taken to add up on the table cost, so one is worth the same
	whether or not another is in effect (to be checked in game).
------------------------------------------------------------------------------]]
local HealingWay = { 0.08, 0.17, 0.25 }; -- the tooltip's percent by rank

-- Table cost of the casts of every healing spell: the database's spells bar the totems.
local function healBaseMana(ctx)
	local n = 0;
	for spellName, r in pairs(ctx.seg.spells) do
		if not spellName:find("Totem$") then n = n + r.baseMana end
	end
	return n;
end

-- Healing from `share` of Spirit regen going on inside the five-second rule.
local function castingRegen(ctx, share)
	return share * (addon.ply_regen_base or 0) * ctx.seg.timeInFSR * ctx.hpm;
end

-- Healing per mana over all the filler mana, returns not taken off: the rate for the whole of a
-- source of returned mana. Without it the fight has the mana left at this rate; ctx.hpm, net of
-- the returns, is the rate for one more point and reads such a source high by
-- fillerManaSpent / (fillerManaSpent - manaRestore): 5.9% over a dungeon run (2026-11-23).
local function grossHPM(ctx)
	local seg = ctx.seg;
	if seg.fillerManaSpent <= 0 then return 0 end
	return seg.fillerHealing / seg.fillerManaSpent;
end

local function critPerPoint(ctx, rank) return rank * ctx.seg.t.crit end -- 1% crit on every heal per point

-- Rough: a cast shorter by `cut` seconds is worth what the same percent of haste is worth on that
-- spell. `other` is what another talent takes off the same cast (the table cast time is before both).
local function fasterCast(ctx, spellName, cut, other)
	local r, seg = ctx.spell(spellName), ctx.seg;
	if r.casts == 0 or seg.fillerHealing <= 0 then return 0 end
	local cast = r.castTime / r.casts - other;
	if cast <= cut then return 0 end
	return 100 * (cast / (cast - cut) - 1) * seg:GetHasteHPCT() * r.healing / seg.fillerHealing;
end

local talents = {
	["Tidal Mastery"]      = { fn = critPerPoint },
	["Thundering Strikes"] = { fn = critPerPoint },
	-- 15% of Intellect per point becomes +Healing, each point of it worth t.heal
	["Mental Quickness"] = { fn = function(ctx, rank) return 0.15 * rank * (addon.ply_int or 0) * ctx.seg.t.heal end },
	-- 2% per point of the Intellect before the talent, as sheet Intellect: a point of gear Intellect is ply_intmult of those
	["Ancestral Knowledge"] = { fn = function(ctx, rank)
		local mult = addon.ply_intmult or 1;
		return 0.02 * rank * (addon.ply_int or 0) / mult * (ctx.seg.t.int + ctx.seg:GetIntManaValue()) / mult;
	end },
	-- 2% more healing a point; since Blizzard's notes of 12 Dec 2026 a point also takes 0.1 s off
	-- Healing Wave and Chain Heal, and that part is rough (fasterCast)
	["Purification"] = { rough = true, fn = function(ctx, rank)
		return ctx.seg.totalHealing * 0.02 * rank / (1 + 0.02 * rank)
			+ fasterCast(ctx, "Healing Wave", 0.1 * rank, 0.1 * ctx.rank("Improved Healing Wave"))
			+ fasterCast(ctx, "Chain Heal", 0.1 * rank, 0);
	end },
	["Healing Way"] = { fn = function(ctx, rank)
		local bonus = HealingWay[rank] or 0.25;
		return ctx.spell("Healing Wave").healing * bonus / (1 + bonus);
	end },
	["Tidal Focus"]  = { fn = function(ctx, rank) return 0.02 * rank * healBaseMana(ctx) * ctx.hpm end }, -- 2% a point since Blizzard's notes of 12 Dec 2026 (1% before)
	["Mindfulness"]  = { fn = function(ctx, rank) return castingRegen(ctx, 0.5 / 3 * rank) end },
	["Water Shield"] = { fn = function(ctx) return ctx.seg.manaRestore * grossHPM(ctx) end },
	-- the Healing Stream part only: Mana Spring's mana cannot be seen
	["Restorative Totems"] = { fn = function(ctx, rank)
		return ctx.spell("Healing Stream Totem").healing * 0.1 * rank / (1 + 0.1 * rank);
	end },
	-- rough: 0.1 s a point off Healing Wave, on the cast Purification has already shortened
	["Improved Healing Wave"] = { rough = true, fn = function(ctx, rank)
		return fasterCast(ctx, "Healing Wave", 0.1 * rank, 0.1 * ctx.rank("Purification"));
	end },
	-- rough: its own healing less what its mana would have healed as a filler; the Chain Heal bonus on its target is not separable
	["Riptide"] = { rough = true, fn = function(ctx)
		local riptide = ctx.spell("Riptide");
		return math.max(0, riptide.healing - riptide.mana * ctx.hpm);
	end },
	-- rough: the shaman's own share of the totem's mana
	["Mana Tide Totem"] = { rough = true, fn = function(ctx) return ctx.seg.manaTideMana * ctx.hpm end },
	-- rough: 5% a point off every cast named "...Totem", from the mana paid with the talent in effect
	["Totemic Focus"] = { rough = true, fn = function(ctx, rank)
		return 0.05 * rank * ctx.seg.totemMana / (1 - 0.05 * rank) * ctx.hpm;
	end },
};

-- Item ids from the player, 2026-11-21. Each is priced as if worn; the formulas are linear in the
-- tallies, so they hold whether it was worn or not.
local relics = {
	{ name = "Tidal Totem", id = 272431, fn = function(ctx) return 0.05 * ctx.spell("Healing Wave").baseMana * ctx.hpm end },
	-- rough: one more globe is spent each time a heal crit empties the shield; globes hits on the shaman take in a fight are not seen
	{ name = "Totem of Sustaining", id = 23200, rough = true, fn = function(ctx)
		return ctx.seg.shieldsEmptied * addon.Shaman.WaterShieldReturn * (addon.ply_maxmana or 0) * grossHPM(ctx);
	end },
	{ name = "Totem of Urgency", id = 279249, fn = function(ctx) return 4 * ctx.spell("Lesser Healing Wave").crit end },
	{ name = "Totem of Tides", id = 22345, fn = function(ctx) return 0.05 * ctx.spell("Riptide").baseMana * ctx.hpm end },
	{ name = "Polished Driftwood Icon", id = 249398, fn = function(ctx) return castingRegen(ctx, 0.08) end },
};

addon.TalentValues:Register(addon.SpellType.SHAMAN, { talents = talents, relics = relics });
