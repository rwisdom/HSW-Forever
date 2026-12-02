import unittest
from parsers import start, heal, count, set_auras, crit_per_pct, crits, sp_per

FILES = ["Parsers/RestoShaman.lua"]
RESTO = [("Elemental", []), ("Enhancement", [("Mental Quickness", 2)]), ("Restoration", [("Tidal Mastery", 5)])]
HW = 25357          # Healing Wave R10: coeff .857 base 1615, 620 mana
CHAIN = 10623       # Chain Heal R3
WATER_SHIELD = 408510


def later_crit(lua, addon):
    """A Healing Wave crit some seconds after the last heal: a cast of its own, not a hit in the same frame."""
    lua.execute("STUB.time = STUB.time + 3")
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

    def test_water_shield_crit_mana(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        seg.IncFillerCasts(seg, 620)
        heal(addon, "SPELL_HEAL", HW, 1000)                     # HPM 1000/620, no shield -> no extra
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(1000))
        set_auras(lua, WATER_SHIELD)
        heal(addon, "SPELL_HEAL", CHAIN, 1000)                  # HPM now 2000/620
        shield = 0.01 * 0.02 * 3000 * (2000 / 620)
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(2000) + shield)
        self.assertAlmostEqual(seg.t.int, (crit_per_pct(2000) + shield) / 28.2 + 0.30 * seg.t.heal)   # crit from Int spends globes too
        ttl =addon.SegmentManager.Get(addon.SegmentManager, "Total")
        self.assertAlmostEqual(ttl.t.crit, crit_per_pct(2000))   # Total: no filler mana -> HPM 0

    def test_a_fight_of_several_hits_counts_the_shield_on_each_at_the_fights_hpm(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        set_auras(lua, WATER_SHIELD)
        for _ in range(10):
            seg.IncFillerCasts(seg, 620)
            count(addon, "SPELL_HEAL", HW)
        for _ in range(3):                                      # one Chain Heal, three hits
            count(addon, "SPELL_HEAL", CHAIN)
        seg.IncFillerCasts(seg, 620)
        # both spells in one pricing, as a fight ends: whichever is priced first, each hit sees the fight's HPM
        lua.execute(f"local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), {{ [{HW}] = 10000, [{CHAIN}] = 3000 }})")
        shield = 0.01 * 0.02 * 3000 * (13000 / (11 * 620))      # per hit
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(13000) + 13 * shield)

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
        # 136 too low a pair, one return being 76). How long the wait is has not been timed (checklist B12).
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # max mana 3000
        bt = addon.BuffTracker
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        count(addon, "SPELL_HEAL", CHAIN, crit=True)
        count(addon, "SPELL_HEAL", CHAIN, crit=True)            # the same frame
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (60, 2))   # one return, and the second globe stays
        lua.execute("STUB.time = STUB.time + 1")
        count(addon, "SPELL_HEAL", CHAIN, crit=True)            # a later crit takes the next
        self.assertEqual((seg.manaRestore, bt.Get(bt, WATER_SHIELD)), (120, 1))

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

    def test_healing_stream_ticks_carry_a_measured_coefficient_and_cannot_crit(self):
        # Measured in game 2026-11-22 (rank 2, tooltip 6 a tick, Purification 3/5): 194 over 31 ticks at 0 +Healing,
        # 223 over 30 at 67. None of 103 ticks seen was a crit.
        _, addon, seg = start("SHAMAN", RESTO, FILES)           # +Healing 200, Mental Quickness 2/2
        heal(addon, "SPELL_PERIODIC_HEAL", 6375, 92)
        self.assertAlmostEqual(seg.t.heal, 0.016 * 92 / (6 + 0.016 * 200))   # no crits on top of it
        self.assertEqual(seg.t.crit, 0)
        self.assertAlmostEqual(seg.t.int, 0.30 * seg.t.heal)    # Mental Quickness only: no crit for Intellect to buy

    def test_a_crit_counted_under_the_totem_does_not_shrink_its_healing(self):
        # The totem takes any heal nothing else explains (HealMatcher), so another healer's crit can be counted
        # under it. The totem cannot crit: the meter's total is all non-crit healing as it stands.
        lua, addon, seg = start("SHAMAN", RESTO, FILES)         # +Healing 200
        count(addon, "SPELL_PERIODIC_HEAL", 6375)
        count(addon, "SPELL_PERIODIC_HEAL", 6375, crit=True)
        count(addon, "SPELL_PERIODIC_HEAL", 6375)
        lua.execute("local a = HSW_TEST_ADDON; a.StatParser:ApplyTotals(a.SegmentManager:Get(0), { [6371] = 18 })")
        self.assertAlmostEqual(seg.t.heal, 0.016 * 18 / (6 + 0.016 * 200))   # 0.0313; with one of the three taken as a crit it was 0.0268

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

    def test_crit_is_worth_water_shield_mana_only_while_a_globe_remains(self):
        lua, addon, seg = start("SHAMAN", RESTO, FILES)
        bt = addon.BuffTracker
        seg.IncFillerCasts(seg, 620)
        bt.MarkCast(bt, WATER_SHIELD, 600, 3)
        for _ in range(3):
            bt.UseCharge(bt, WATER_SHIELD)
        heal(addon, "SPELL_HEAL", HW, 1000)
        self.assertAlmostEqual(seg.t.crit, crit_per_pct(1000))   # no shield part
