local name, addon = ...;

--[[----------------------------------------------------------------------------
	SpellType - which spec a spell belongs to. Retail spec ids are kept so
	history/SpecInfo keep working. PRIEST marks spells shared by Holy and
	Discipline.
------------------------------------------------------------------------------]]
local SpellType = {
	DRUID = 105,
	SHAMAN = 264,
	HPRIEST = 257,
	DPRIEST = 256,
	PALADIN = 65,
	PRIEST = 5,
	IGNORED = -1,
};
local classTypeOfSpec = { [SpellType.HPRIEST] = SpellType.PRIEST, [SpellType.DPRIEST] = SpellType.PRIEST };

--[[----------------------------------------------------------------------------
	Spells - spell database. Numeric keys are spell entries (see Define).
	Entries come from Parsers/Spells_Generated.lua (tools/gen_spells.py) and
	Parsers/Spells_Manual.lua.
------------------------------------------------------------------------------]]
local Spells = {};
local aliases = {}; -- combat-log spell id -> spellbook id

-- o: coeff, base         (+Healing coefficient and tooltip midpoint of the direct heal)
--    coeffTick, baseTick (same for one periodic tick)
--    cast                (seconds; -1 = channeled; absent/0 = instant)
--    mana | manaPct      (absolute mana, or fraction of base mana resolved at cast time)
--    cd                  (true = raid cooldown, excluded by the option and never a filler)
--    canCrit             (default true; false for absorbs and Lay on Hands)
--    duration, tick      (periodic part: seconds it lasts, seconds between ticks)
--    targets             (direct heal that lands on this many units at once; default 1)
--    party               (true: the periodic part ticks on every group member, not only the target)
--    level               (the level the rank is learned at; absent: the coefficients never fall, see Coeffs)
function Spells:Define(id, spellType, spellName, o)
	o = o or {};
	local cast = o.cast or 0;
	local mana = o.mana or 0;
	local cd = o.cd == true;
	local s = {
		spellID = id,
		spellType = spellType,
		name = spellName,
		coeff = o.coeff or 0,
		base = o.base or 0,
		coeffTick = o.coeffTick or 0,
		baseTick = o.baseTick or 0,
		canCrit = o.canCrit ~= false,
		castTime = cast,
		duration = o.duration or 0,
		tick = o.tick or 0,
		targets = o.targets or 1,
		party = o.party == true,
		level = o.level,
		cd = cd,
		manaCost = mana,
		filler = (mana > 0 or o.manaPct ~= nil) and not cd,
	};
	self[id] = s;
	return s;
end

-- The +Healing coefficients of `s` at the character's level now: direct, per tick. A rank the
-- character has outlevelled takes less from +Healing than its tooltip figure. Measured in game on
-- a shaman at levels 42, 53 and 60 (2026-11-26, 2026-12-15 and 2026-12-25, checklist B9; Healing
-- Wave ranks 1 and 3 to 8, Lesser Healing Wave ranks 1 to 6, Chain Heal ranks 1 to 3: twenty-nine
-- coefficients): the share left follows the gap between the character's level and the level the
-- rank is learned at. Whole to a gap of 17.3, then down a straight line over 19.8 levels to a
-- floor of 9%. That is a fit to those twenty-nine, not the game's own rule (16.5 and 21 levels
-- until the level 60 run, which read on that ramp too). No other class has been measured, and
-- every class is priced by it all the same, its HoTs too. The two periodic heals measured kept
-- their whole coefficient and are left out (Healing Stream Totem, and Riptide rank 1 at level 60:
-- Spells_Manual.lua); no other HoT has been measured.
local FULL_GAP, RAMP_LEVELS, FLOOR = 17.3, 19.8, 0.09;
function Spells:Coeffs(s)
	if not s.level then return s.coeff, s.coeffTick end
	local gap = (UnitLevel("player") or 1) - s.level;
	local share = math.max(FLOOR, math.min(1, 1 - (gap - FULL_GAP) / RAMP_LEVELS));
	return s.coeff * share, s.coeffTick * share;
end

-- Some heals log under a different id than the spellbook entry (Holy Shock heal, Penance bolts, ...).
function Spells:Alias(eventId, bookId)
	aliases[eventId] = bookId;
end

function Spells:Get(id)
	id = id and tonumber(id);
	if not id then return nil end
	return self[aliases[id] or id];
end

function Spells:IsForSpec(s, specId)
	return s.spellType == specId or s.spellType == classTypeOfSpec[specId];
end

--[[----------------------------------------------------------------------------
	DiscoverIgnoredSpell - unknown healing event: remember it so we only report once
------------------------------------------------------------------------------]]
function addon:DiscoverIgnoredSpell(spellID)
	Spells:Define(spellID, SpellType.IGNORED, "unknown");
	if HSW_ENABLE_FOR_TESTING or self.discoverSpells then
		local spellName = self.Compat.GetSpellInfo(spellID);
		self:Msg("[HealerStatWeights]: healing spell " .. tostring(spellID) .. " (" .. tostring(spellName) .. ") is not in the database.");
	end
end

addon.Spells = Spells;
addon.SpellType = SpellType;
