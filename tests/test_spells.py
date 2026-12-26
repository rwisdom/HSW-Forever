import unittest
from harness import load

SCHEMA_FILES = ["Classes/Compat.lua", "Classes/Util.lua", "Classes/BuffTracker.lua", "Parsers/Spells.lua"]
DATA_FILES = SCHEMA_FILES + ["Parsers/Spells_Generated.lua", "Parsers/Spells_Manual.lua"]


class SchemaTests(unittest.TestCase):
    def setUp(self):
        self.lua, self.addon = load(SCHEMA_FILES)
        self.S, self.T = self.addon.Spells, self.addon.SpellType

    def define(self, spell_id, opts, spell_type="PALADIN"):
        return self.lua.eval(f"function(S, T) return S:Define({spell_id}, T.{spell_type}, 'x', {opts}) end")(self.S, self.T)

    def test_defaults(self):
        s = self.define(1, "{ coeff = 0.5, base = 10, mana = 35, cast = 2.5 }")
        self.assertEqual((s.spellID, s.spellType, s.name), (1, 65, "x"))
        self.assertEqual((s.coeff, s.base, s.coeffTick, s.baseTick, s.manaCost), (0.5, 10, 0, 0, 35))
        self.assertEqual((s.canCrit, s.cd, s.filler), (True, False, True))
        self.assertEqual((s.castTime, s.duration, s.tick, s.targets, s.party), (2.5, 0, 0, 1, False))

    def test_timing_and_target_fields(self):
        s = self.define(10, "{ coeffTick = 0.2, baseTick = 8, mana = 25, duration = 12, tick = 3 }")
        self.assertEqual((s.castTime, s.duration, s.tick, s.targets, s.party), (0, 12, 3, 1, False))
        s = self.define(11, "{ coeff = 0.714, base = 506, mana = 405, cast = 2.5, targets = 3 }")
        self.assertEqual(s.targets, 3)
        s = self.define(12, "{ baseTick = 90, cast = -1, duration = 10, tick = 2, party = true }")
        self.assertEqual((s.castTime, s.party), (-1, True))

    def test_cast_cd_and_filler_rules(self):
        s = self.define(4, "{ mana = 375, cast = -1, cd = true }")
        self.assertEqual((s.cd, s.filler), (True, False))                          # raid cooldown is never a filler
        s = self.define(5, "{ canCrit = false }")
        self.assertEqual((s.canCrit, s.filler), (False, False))                    # no mana cost: not a filler
        s = self.define(6, "{ manaPct = 0.2 }")
        self.assertEqual((s.filler, s.manaCost), (True, 0))                         # priced by the client at cast

    def coeffs(self, s, level):
        self.lua.execute(f"STUB.level = {level}")
        return self.S.Coeffs(self.S, s)

    def test_coefficients_are_whole_until_the_character_is_17_levels_past_the_rank(self):
        s = self.define(30, "{ coeff = 0.857, coeffTick = 0.2, level = 24 }")
        self.assertEqual(s.level, 24)
        for level in (10, 24, 41):                                                 # under the rank's level (tests), at it, 17 past it
            self.assertEqual(self.coeffs(s, level), (0.857, 0.2))

    def test_coefficients_fall_as_the_character_outlevels_the_rank(self):
        # In game, a shaman at 42, 53 and 60 (checklist B9): Healing Wave rank 5, learned at 24, read
        # 0.77, 0.366 and 0.082; rank 4, learned at 18, read 0.500, 0.100 and 0.087. A straight ramp by
        # the gap in levels, fitted to the 29 coefficients of the three levels: whole to 17.3, gone 19.8
        # levels on.
        s = self.define(30, "{ coeff = 0.857, coeffTick = 0.2, level = 24 }")
        for level, share in ((42, 1 - 0.7 / 19.8), (53, 1 - 11.7 / 19.8), (51, 1 - 9.7 / 19.8)):
            coeff, tick = self.coeffs(s, level)
            self.assertAlmostEqual(coeff, 0.857 * share)
            self.assertAlmostEqual(tick, 0.2 * share)

    def test_a_rank_far_outlevelled_keeps_nine_percent(self):
        s = self.define(30, "{ coeff = 0.429, level = 1 }")                         # Healing Wave rank 1: 0.042 at 42, 0.036 at 53
        for level in (42, 53, 60):
            self.assertAlmostEqual(self.coeffs(s, level)[0], 0.429 * 0.09)

    def test_a_spell_with_no_level_keeps_its_coefficients(self):
        s = self.define(30, "{ coeff = 0.8, coeffTick = 0.1 }")
        self.assertIsNone(s.level)
        self.assertEqual(self.coeffs(s, 60), (0.8, 0.1))

    def test_alias_and_get(self):
        self.define(20473, "{ coeff = 0.429 }")
        self.S.Alias(self.S, 25914, 20473)
        self.assertEqual(self.S.Get(self.S, 25914).spellID, 20473)
        self.assertEqual(self.S.Get(self.S, "20473").spellID, 20473)
        self.assertIsNone(self.S.Get(self.S, 99))
        self.assertIsNone(self.S.Get(self.S, None))

    def test_is_for_spec(self):
        pri = self.define(7, "{}", "PRIEST")
        pal = self.define(8, "{}", "PALADIN")
        f = lambda s, spec: self.S.IsForSpec(self.S, s, spec)
        self.assertEqual((f(pri, 256), f(pri, 257), f(pri, 65)), (True, True, False))
        self.assertEqual((f(pal, 65), f(pal, 105)), (True, False))

    def test_discover_ignored(self):
        self.addon.DiscoverIgnoredSpell(self.addon, 424242)
        s = self.S.Get(self.S, 424242)
        self.assertEqual(s.spellType, -1)
        self.assertFalse(self.S.IsForSpec(self.S, s, 65))


class DataTests(unittest.TestCase):
    def setUp(self):
        _, self.addon = load(DATA_FILES)
        self.S = self.addon.Spells

    def get(self, spell_id):
        return self.S.Get(self.S, spell_id)

    def test_generated_spot_values(self):
        hl = self.get(25292)
        self.assertEqual((hl.name, hl.coeff, hl.base, hl.manaCost, hl.filler, hl.spellType), ("Holy Light", 0.714, 1580, 660, True, 65))
        self.assertEqual((hl.castTime, hl.duration, hl.tick, hl.targets, hl.party), (2.5, 0, 0, 1, False))
        rj = self.get(774)
        self.assertEqual((rj.coeffTick, rj.baseTick, rj.canCrit), (0.2, 8, True))
        self.assertEqual((rj.duration, rj.tick), (12, 3))
        self.assertEqual((self.get(10623).coeff, self.get(10623).targets), (0.714, 3))     # Chain Heal bounces
        self.assertEqual((self.get(740).duration, self.get(740).tick, self.get(740).party), (10, 2, True))   # Tranquility
        self.assertEqual((self.get(5394).duration, self.get(5394).tick, self.get(5394).party), (300, 2, True))  # Healing Stream Totem
        self.assertEqual((self.get(402174).duration, self.get(402174).tick), (2, 1))       # Penance bolts
        self.assertEqual((self.get(408120).duration, self.get(408120).tick, self.get(408120).party), (7, 1, True))   # Wild Growth
        self.assertEqual(self.get(2061).spellType, 5)      # Flash Heal is PRIEST (Holy + Disc)
        cp = self.get(1277640)                              # Contingency Plan R5: periodic part only, a cooldown
        self.assertEqual((cp.base, cp.coeff, cp.baseTick, cp.coeffTick, cp.duration, cp.tick), (0, 0, 134, 0.2, 15, 3))
        self.assertEqual((cp.cd, cp.filler, cp.spellType), (True, False, 5))
        self.assertEqual((self.get(939).level, self.get(8004).level, self.get(1064).level), (24, 20, 40))   # Healing Wave R5, Lesser Healing Wave R1, Chain Heal R1

    def test_manual_overrides_and_aliases(self):
        self.assertEqual(self.get(740).coeffTick, 0.214)
        pws = self.get(10901)
        self.assertEqual((pws.coeff, pws.base, pws.canCrit), (0.10, 928, False))
        sm = self.get(18562)
        self.assertEqual((sm.coeff, sm.base), (0.8, 776))
        self.assertIsNone(sm.level)                        # its size is the HoT's it takes, not a rank's of its own
        for totem in (5394, 6375, 6377, 10462, 10463):     # Healing Stream Totem, rank 1 to 5
            hst = self.get(totem)
            self.assertEqual((hst.coeffTick, hst.canCrit, hst.filler), (0.0186, True, False))
            self.assertIsNone(hst.level)                   # rank 1 read 11 and rank 2 read 12 a tick at level 53: no ramp
        for riptide in (408521, 1239242, 1239243):         # rank 1 kept the whole 0.20 a tick at level 60: no ramp
            self.assertIsNone(self.get(riptide).level)
        self.assertEqual(self.get(25914).spellID, 20473)   # Holy Shock R2 heal event -> book id

    def test_lookup_tables_and_tracked_buffs(self):
        absorbs = self.addon.AbsorbSpells
        self.assertEqual(sorted(int(k) for k in absorbs.keys()), [17, 592, 600, 3747, 6065, 6066, 10898, 10899, 10900, 10901])
        self.assertTrue(self.addon.FreeCastBuffs[14751] and self.addon.FreeCastBuffs[16870])
        self.assertEqual((self.addon.Priest.WeakenedSoul, self.addon.Shaman.WaterShield), (6788, 408510))
        for buff in (14751, 16870, 408510):
            self.assertIsNotNone(self.addon.BuffTracker[buff])
