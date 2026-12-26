import unittest
from parsers import start, heal, count, set_auras, crit_per_pct, crits, sp_per

FILES = ["Parsers/RestoShaman.lua"]
RESTO = [("Elemental", []), ("Enhancement", [("Mental Quickness", 2)]), ("Restoration", [("Tidal Mastery", 5)])]
HW = 25357          # Healing Wave R10: coeff .857 base 1615, 620 mana
CHAIN = 10623       # Chain Heal R3
RIPTIDE = 408521
WATER_SHIELD = 408510


def later_crit(lua, addon):
    """A Healing Wave crit some seconds after the last heal: a cast of its own, past the wait between globes (3.6 s)."""
    lua.execute("STUB.time = STUB.time + 4")
    heal(addon, "SPELL_HEAL", HW, 1500, crit=True)


class RestoShamanTests(unittest.TestCase):
    def test_parser_and_info_registered(self):
        _, addon, _ = start("SHAMAN", RESTO, FILES)
        self.assertIsNotNone(addon.StatParser[264])
        self.assertEqual(addon.SpecInfo[264][1].key, "Resto Shaman")

    def test_tidal_mastery_and_mental_quickness(self):
        _, addon, seg = start("SHAMAN", RESTO, FILES)           # Nature crit 12% + 5%
        amount = 1615 + 0.857 * 200
        heal(addon, "SPELL_HEAL", HW, amount)
        self.assertAlmostEqual(seg.t.heal, 0.857 * crits(0.17))
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(amount))
        self.assertAlmostEqual(seg.t.int, crit_per_pct(amount) / 28.2 + 0.30 * 0.857 * crits(0.17))
        self.assertEqual(seg.t.spirit, 0)

    def test_crit_is_worth_the_water_shield_mana_the_fights_crits_returned(self):
        # Zul'Farrak 2026-12-03: 152 of 209 crits found a globe, and fights were priced as if every crit did
        # (a globe left at the end) or none did (Antu'sul: 14 crits, 6 returns, no shield part at all).
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000, Nature crit 12% + 5%
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        for i in range(10):
            seg.IncFillerCasts(seg, 620)
            lua.execute("STUB.time = STUB.time + 4")
            count(addon, "SPELL_HEAL", HW, crit=i < 4)          # four crits: three find a globe, the fourth none
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (180, 0))   # and the fight ends with none left
        lua.execute(f"local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), {{ [{HW}] = 12000 }})")
        hpm = 12000 / (10 * 620 - 180)
        # one percent more crit: that much more of what crits returned, for the three in four that find a globe.
        # One more crit also empties the shield sooner, and with a recast when it is seen gone that takes
        # the same share off again.
        shield = 180 * hpm / (100 * 0.17) * 3 / 4
        direct = crit_per_pct(12000 * 10 / (10 + 4 * 0.5))
        self.assertAlmostEqual(seg.t.crit, direct + shield)
        self.assertAlmostEqual(seg.t.int, (direct + shield) / 28.2 + 0.30 * seg.t.heal)   # crit from Int returns mana too

    def test_the_shields_part_is_spread_over_the_fights_hits_and_reaches_the_total_at_its_hpm(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        ttl = addon.SegmentManager.Get(addon.SegmentManager, "Total")
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        for i in range(10):
            seg.IncFillerCasts(seg, 620); ttl.IncFillerCasts(ttl, 620)
            lua.execute("STUB.time = STUB.time + 3")
            count(addon, "SPELL_HEAL", HW, crit=i == 0)         # one crit, one return of 60
        for _ in range(3):                                      # one Chain Heal, three hits
            count(addon, "SPELL_HEAL", CHAIN)
        ttl.IncFillerCasts(ttl, 6200)                           # the Total holds an earlier fight's mana as well
        # both spells in one pricing, as a fight ends: whichever is priced first, each hit sees the fight's HPM
        lua.execute(f"local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), {{ [{HW}] = 10500, [{CHAIN}] = 3000 }})")
        direct = crit_per_pct(10000 + 3000)
        shield = 60 * (13500 / (10 * 620 - 60)) / (100 * 0.17)
        self.assertAlmostEqual(seg.t.crit, direct + shield)
        self.assertAlmostEqual(seg.spells["Chain Heal"].crit, crit_per_pct(3000) + shield * 3 / 13)   # by hits
        self.assertAlmostEqual(ttl.t.crit, direct + 60 * (13500 / (20 * 620 - 60)) / (100 * 0.17))   # this fight's return, the Total's HPM

    def test_a_globe_left_at_the_end_is_worth_nothing_to_crit_when_no_crit_took_one(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        set_auras(lua, WATER_SHIELD)
        seg.IncFillerCasts(seg, 620)
        heal(addon, "SPELL_HEAL", HW, 1000)
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(1000))

    def test_without_talents(self):
        _, addon, seg = start("SHAMAN", [("Elemental", []), ("Enhancement", []), ("Restoration", [("Purification", 5)])], FILES)
        heal(addon, "SPELL_HEAL", HW, 1000)
        self.assertAlmostEqual(seg.t.heal, sp_per(addon, HW, 1000) * crits(0.12))   # sheet crit only
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(1000))
        self.assertAlmostEqual(seg.t.int, crit_per_pct(1000) / 28.2)

    def test_water_shield_mana_is_credited_on_crits(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        heal(addon, "SPELL_HEAL", HW, 1500, crit=True)
        self.assertEqual(seg.manaRestore, 0)                    # no shield up
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        later_crit(lua, addon)
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (60, 2))   # 2% of 3000, and the crit spent a globe
        later_crit(lua, addon)
        later_crit(lua, addon)
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (180, 0))
        later_crit(lua, addon)                                  # no globe left: nothing more, though the 10 min have not run out
        self.assertEqual(seg.manaRestore, 180)

    def test_two_crits_in_one_instant_take_one_globe(self):
        # Tooltip: "Only one globe will activate every few seconds." A Chain Heal's hits land in one frame;
        # two of them crit gave one return, not two (Krol'dok Stronghold 2026-12-01: the mana count read
        # 136 too low a pair, one return being 76).
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        count(addon, "SPELL_HEAL", CHAIN, crit=True)
        count(addon, "SPELL_HEAL", CHAIN, crit=True)            # the same frame
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (60, 2))   # one return, and the second globe stays
        lua.execute("STUB.time = STUB.time + 4")
        count(addon, "SPELL_HEAL", CHAIN, crit=True)            # a crit once the wait is over takes the next
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (120, 1))

    def test_a_crit_within_the_wait_of_a_return_takes_no_globe(self):
        # Timed in game (checklist B12). 2026-12-15, hits on the shaman, which spend globes as crits
        # do: of 36 globes none went less than 3.7 s after the one before, and hits 3.2 to 3.5 s after
        # a globe took nothing. 2026-12-16, 25 heal crits out of combat, the globes read off the
        # buff: the six that got nothing came 3.0 to 3.5 s after a globe, the nearest that took one 4.4.
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        count(addon, "SPELL_HEAL", HW, crit=True)
        lua.execute("STUB.time = STUB.time + 3.5")
        count(addon, "SPELL_HEAL", HW, crit=True)               # inside the wait: no return, and its globe stays
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (60, 2))
        lua.execute("STUB.time = STUB.time + 0.125")            # 3.625 s after the return, not after the crit that got nothing
        count(addon, "SPELL_HEAL", HW, crit=True)
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (120, 1))

    def test_a_recast_does_not_end_the_wait(self):
        # seen once in the same run: a hit 0.7 s after the recast, 3.3 s after the old shield's last globe, took nothing
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 1)
        count(addon, "SPELL_HEAL", HW, crit=True)               # the old shield's last globe
        lua.execute("STUB.time = STUB.time + 2")
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        lua.execute("STUB.time = STUB.time + 1")
        count(addon, "SPELL_HEAL", HW, crit=True)
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (60, 3))

    def test_a_ticks_crit_takes_no_globe(self):
        # Maraudon 2026-12-16 (checklist B12): the globes read off the buff before and after 26 fights. Every
        # crit taking one gives 56 gone, direct heals' crits alone 31 to 45; 44 went, and in 13 fights the
        # buff kept globes that tick crits were credited for. The player saw no Riptide crit take one.
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        count(addon, "SPELL_PERIODIC_HEAL", RIPTIDE, crit=True)
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (0, 3))
        count(addon, "SPELL_HEAL", HW, crit=True)               # the same instant: the tick began no wait
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (60, 2))

    def test_the_shields_part_of_crit_goes_to_direct_heals_only(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # Nature crit 12% + 5%
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        for i in range(10):
            seg.IncFillerCasts(seg, 620)
            lua.execute("STUB.time = STUB.time + 4")
            count(addon, "SPELL_HEAL", HW, crit=i == 0)         # one crit, one return of 60
        for i in range(8):
            count(addon, "SPELL_PERIODIC_HEAL", RIPTIDE, crit=i < 2)   # two tick crits: no globe for them to find
        self.assertEqual(seg.manaRestore, 60)
        lua.execute(f"local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), {{ [{HW}] = 10500, [{RIPTIDE}] = 1800 }})")
        # the one crit that could take a globe took one (found 1 of 1), and its mana is spread over the ten direct hits
        shield = 60 * (12300 / (10 * 620 - 60)) / (100 * 0.17)
        self.assertAlmostEqual(seg.spells["Riptide"].crit, crit_per_pct(1800 * 8 / (8 + 2 * 0.5)))
        self.assertAlmostEqual(seg.spells["Healing Wave"].crit, crit_per_pct(10000) + shield)

    def test_a_crit_that_takes_the_last_globe_counts_an_emptied_shield(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        for _ in range(2):
            later_crit(lua, addon)
        self.assertEqual(seg.shieldsEmptied, 0)                 # a globe is left
        later_crit(lua, addon)
        self.assertEqual(seg.shieldsEmptied, 1)
        later_crit(lua, addon)                                  # no shield: nothing to empty
        self.assertEqual(seg.shieldsEmptied, 1)
        bt.MarkCast(bt, WATER_SHIELD, 600, 4)                   # recast, with the item that adds a globe
        for _ in range(4):
            later_crit(lua, addon)
        self.assertEqual(seg.shieldsEmptied, 2)
        self.assertEqual(addon.SegmentManager.Get(addon.SegmentManager, "Total").shieldsEmptied, 2)

    def test_healing_stream_healing_arrives_under_the_ticks_own_id(self):
        # In game 2026-11-21: the meter lists the rank 2 totem's healing as spell 6371 "Healing Stream", not the cast's 6375
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        for _ in range(3):
            count(addon, "SPELL_PERIODIC_HEAL", 6375)           # ticks the matcher counted under the cast id
        lua.execute("local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), { [6371] = 18 })")
        self.assertEqual((seg.totalHealing, seg.spells["Healing Stream Totem"].healing), (18, 18))
        ids = {5672: 5394, 6371: 6375, 6372: 6377, 10460: 10462, 10461: 10463}   # tick id -> totem cast id, rank 1 to 5
        for tick, totem in ids.items():
            s = addon.Spells.Get(addon.Spells, tick)
            self.assertEqual((s.name, s.spellID), ("Healing Stream Totem", totem))

    def test_healing_stream_ticks_carry_a_measured_coefficient_and_crit(self):
        # Measured in game 2026-12-16 (level 53, rank 2, 296 +Healing, Purification 5/5): 2,103 over 156 ticks,
        # 12.67 a tick with the 20 flagged as crits counted one and a half; the tooltip reads 12, and 6 at 0 +Healing.
        # 2026-12-26, out of combat: 6 of 56 ticks crit.
        _, addon, seg = start("SHAMAN", RESTO, FILES)           # +Healing 200, Mental Quickness 2/2, Nature crit 12% + 5%
        heal(addon, "SPELL_PERIODIC_HEAL", 6375, 92)
        self.assertAlmostEqual(seg.t.heal, 0.0186 * 92 / (6 + 0.0186 * 200) * crits(0.17))
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(92))
        self.assertAlmostEqual(seg.t.int, crit_per_pct(92) / 28.2 + 0.30 * seg.t.heal)

    def test_a_totem_ticks_crit_takes_no_globe(self):
        # In game 2026-12-26 (level 60, out of combat, the globes read off the buff at every tick): six of the
        # totem's 56 ticks crit, four of them 3.9 to 8 s apart, and the shield kept its three globes throughout.
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        count(addon, "SPELL_PERIODIC_HEAL", 6375, crit=True)
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (0, 3))

    def test_healing_stream_ticks_keep_their_coefficient_at_any_level(self):
        # In game 2026-12-16, level 53: the tooltip of rank 1 (learned at 20) reads 11 a tick at 296 +Healing and
        # rank 2's (learned at 30) 12, both (base + 0.0186 x 296) x 1.10. The ramp of Spells:Coeffs would leave
        # 21% and 69% of the coefficient.
        for totem, base in ((5394, 5), (6375, 6)):
            _, addon, seg = start("SHAMAN", RESTO, FILES, extra="STUB.level = 53")
            heal(addon, "SPELL_PERIODIC_HEAL", totem, 92)
            self.assertAlmostEqual(seg.t.heal, 0.0186 * 92 / (base + 0.0186 * 200) * crits(0.17))

    def test_riptide_ticks_keep_their_coefficient_at_any_level(self):
        # In game 2026-12-26, level 60: a tick of rank 1 (learned at 40) healed 182.38 at 384 +Healing and 97.85
        # at none, (89 + 0.20 x 384) x 1.10. The ramp of Spells:Coeffs would leave 86% of the coefficient: 170.9.
        _, addon, seg = start("SHAMAN", RESTO, FILES, extra="STUB.level = 60")
        heal(addon, "SPELL_PERIODIC_HEAL", RIPTIDE, 92)
        self.assertAlmostEqual(seg.t.heal, 0.2 * 92 / (89 + 0.2 * 200) * crits(0.17))

    def test_a_totem_tick_flagged_a_crit_is_taken_out_of_its_total_as_one(self):
        # The totem's ticks crit for one and a half, so its total from the meter holds crit healing. The totem
        # also takes any heal nothing else explains (HealMatcher): another healer's crit counted under it is
        # taken out the same way, the two cannot be told apart.
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # +Healing 200
        count(addon, "SPELL_PERIODIC_HEAL", 6375)
        count(addon, "SPELL_PERIODIC_HEAL", 6375, crit=True)
        count(addon, "SPELL_PERIODIC_HEAL", 6375)
        lua.execute("local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), { [6371] = 18 })")
        self.assertAlmostEqual(seg.t.heal, 0.0186 * (18 * 3 / 3.5) / (6 + 0.0186 * 200) * crits(0.17))   # three ticks and a half of 5.14

    def test_healing_stream_totem_is_not_a_filler(self):
        # One totem stands at a time, for 5 min: more mana buys no more of its healing. Dropped before the pull
        # its mana is not in the fight either. Figures of 2026-11-22: 194 from the totem beside 1057 from four
        # Healing Waves read as 18% more healing per mana.
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        for _ in range(4):
            seg.IncFillerCasts(seg, 100)
            count(addon, "SPELL_HEAL", HW)
        for _ in range(31):
            count(addon, "SPELL_PERIODIC_HEAL", 6375)
        lua.execute(f"local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), {{ [{HW}] = 1057, [6371] = 194 }})")
        self.assertEqual(seg.totalHealing, 1251)
        self.assertAlmostEqual(seg.GetFillerHPM(seg), 1057 / 400)

    def test_globes_that_went_to_hits_on_the_shaman_are_not_crit_returns(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        seg.IncFillerCasts(seg, 620)
        addon.inCombat = True
        addon.CreditWaterShield(addon, 2)                       # two globes gone unseen: mana back, and no crit behind it
        self.assertEqual(seg.manaRestore, 120)
        heal(addon, "SPELL_HEAL", HW, 1000)
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(1000))   # no shield part
