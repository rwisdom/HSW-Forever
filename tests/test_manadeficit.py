import unittest
from harness import load

FILES = ["Classes/Compat.lua", "Classes/ManaDeficit.lua"]
# Shadowfang Keep 2026-11-11, level 23 shaman: the figures of `/hsw stats` that day
SETUP = """
HSW_TEST_ADDON.FSR_SECONDS = 5
HSW_TEST_ADDON.ply_maxmana = 1786
HSW_TEST_ADDON.ply_regen_base = 16.75
HSW_TEST_ADDON.ply_castpct = 0.5
HSW_TEST_ADDON.ply_mp5 = 0
"""


class ManaDeficitTests(unittest.TestCase):
    def md(self, extra=""):
        lua, addon = load(FILES, setup=SETUP + extra)
        return lua, addon, addon.ManaDeficit

    def test_archmage_arugal_ends_94_down_not_at_zero(self):
        _, _, md = self.md()
        md.Advance(md, 0)                                           # pulled at a full bar
        md.Spend(md, 103, 8.04); md.Gain(md, 35.72, 8.04)           # a crit: Water Shield returned 2% of 1786
        md.Spend(md, 103, 11.42)
        self.assertEqual(md.Advance(md, 29.75), 0)                  # full again about 22 s in: regen after that restores nothing
        md.Spend(md, 103, 29.75)
        self.assertAlmostEqual(md.Advance(md, 30.77), 103 - 1.02 * 8.375, places=2)   # 94.46; one subtraction at the end gave 0

    def test_the_fight_after_it_matches_the_bar(self):
        _, _, md = self.md()
        md.Advance(md, 0)
        md.Spend(md, 103, 1.483); md.Spend(md, 103, 3.5)
        # 4.227 s inside the five-second rule at half the base rate. The bar read 1620 of 1786: 166 down.
        self.assertAlmostEqual(md.Advance(md, 5.71), 206 - 4.227 * 8.375, places=2)   # 170.6

    def test_deficit_stops_at_a_full_bar_and_at_an_empty_one(self):
        _, _, md = self.md()
        md.Spend(md, 100, 0)                                        # the first call starts from a full bar
        self.assertEqual(md.Advance(md, 60), 0)
        md.Gain(md, 500, 60)
        self.assertEqual(md.deficit, 0)
        md.Spend(md, 1500, 60); md.Spend(md, 1500, 60)
        self.assertEqual(md.deficit, 1786)                          # no emptier than empty

    def test_five_second_rule_runs_from_the_last_spend(self):
        _, _, md = self.md()
        md.Spend(md, 500, 0)
        self.assertAlmostEqual(md.Advance(md, 4), 500 - 4 * 8.375)                  # all inside
        self.assertAlmostEqual(md.Advance(md, 7), 500 - 5 * 8.375 - 2 * 16.75)      # 1 s more inside, 2 s outside
        md.Advance(md, 6)                                                           # going backwards is ignored
        self.assertAlmostEqual(md.deficit, 500 - 5 * 8.375 - 2 * 16.75)

    def test_gear_mp5_and_a_drink_restore_throughout(self):
        _, addon, md = self.md()
        addon.ply_regen_base = 0; addon.ply_mp5 = 25
        md.Spend(md, 1000, 0)
        self.assertAlmostEqual(md.Advance(md, 10), 950)             # 25 MP5 is 5 mana a second, inside the rule too
        md.SetDrinkRate(md, 40, 10)
        self.assertAlmostEqual(md.Advance(md, 20), 500)             # 45 a second while drinking
        md.SetDrinkRate(md, 0, 30)                                  # the time up to the change ran at the old rate
        self.assertAlmostEqual(md.deficit, 50)
        self.assertAlmostEqual(md.Advance(md, 40), 0)

    def test_silence_after_the_five_second_rule_means_a_full_bar(self):
        # Probe 2026-11-12: UNIT_POWER_UPDATE fires for mana while the bar is below full, in and out of combat, and stops when it fills
        _, addon, md = self.md()
        addon.ply_regen_base = 0                                    # something unseen refills the bar: the count alone would stay at 500
        md.Spend(md, 500, 0); md.OnPower(md, 0.1)                   # the cast's own mana event
        md.OnPower(md, 2); md.OnPower(md, 4); md.OnPower(md, 6)     # the bar filling
        self.assertEqual(md.Advance(md, 11.9), 500)                 # 5.9 s of silence: not yet
        self.assertEqual(md.Advance(md, 12), 0)                     # 6 s: full
        md.Spend(md, 100, 30)                                       # and the next cast starts from a full bar
        self.assertEqual(md.deficit, 100)

    def test_silence_inside_the_five_second_rule_proves_nothing(self):
        _, addon, md = self.md()
        addon.ply_regen_base = 0
        md.OnPower(md, 9.8); md.Spend(md, 500, 10)                  # the mana event may come just before the cast event
        self.assertEqual(md.Advance(md, 20.9), 500)                 # quiet for 11 s, but 5 of them some classes regenerate nothing
        self.assertEqual(md.Advance(md, 21), 0)

    def test_silence_is_not_trusted_when_the_casts_own_mana_event_never_came(self):
        _, addon, md = self.md()
        addon.ply_regen_base = 0
        md.OnPower(md, 0); md.Spend(md, 500, 10)                    # no event at the cast: the client is withholding them
        self.assertEqual(md.Advance(md, 60), 500)

    def test_every_change_is_noted_with_the_deficit_before_and_after(self):
        lua, addon, md = self.md()
        addon.ply_regen_base = 0
        def lines():                                                # without the stub's date, "Jan 01, 12:00 AM"
            t = md.Lines(md)
            return [t[i].split(" ", 4)[4] for i in range(1, len(list(t.keys())) + 1)]
        md.Spend(md, 155, 0, "cast 913")
        md.Gain(md, 34, 0, "water shield")
        md.SetDrinkRate(md, 40, 0)
        md.OnPower(md, 0)
        md.Advance(md, 20)                                          # no mana event since the cast: the bar is full
        md.Spend(md, 100, 20); md.OnPower(md, 20)
        md.Advance(md, 40)
        md.Mark(md, "stats", 40)                                    # a /hsw stats print, to line the log up with a screenshot
        self.assertEqual(lines(),                                   # [n ev]: mana events since the line before
                         ["cast 913 +155: 0 -> 155 [0 ev]", "water shield -34: 155 -> 121 [0 ev]", "drink 40.0/s: 121 -> 121 [0 ev]",
                          "full bar: 121 -> 0 [1 ev]", "spend +100: 0 -> 100 [0 ev]", "full bar: 100 -> 0 [1 ev]", "stats: 0 -> 0 [0 ev]"])
        for _ in range(200):
            md.Spend(md, 1, 40)
        self.assertEqual(len(lines()), 120)                         # the last 120 are kept

    def test_a_spend_with_no_mana_event_beside_it_is_flagged(self):
        # The client sends a mana event for every change of the bar: a counted cast with none within half a second
        # before or a second after did not move the bar.
        _, addon, md = self.md()
        addon.ply_regen_base = 0
        lines = lambda: [md.Lines(md)[i] for i in range(1, 5)]
        md.Spend(md, 100, 10, "cast 1")                             # event just after: paid
        md.OnPower(md, 10.2)
        md.OnPower(md, 19.8)
        md.Spend(md, 100, 20, "cast 2")                             # event just before: paid
        md.Spend(md, 100, 30, "cast 3")                             # none near: flagged
        md.OnPower(md, 31.5)
        md.Spend(md, 100, 40, "cast 4")                             # not known yet: flagged until an event comes
        flags = [l.endswith("(no mana change seen)") for l in lines()]
        self.assertEqual(flags, [False, False, True, True])
        md.OnPower(md, 40.9)
        self.assertFalse(md.Lines(md)[4].endswith("(no mana change seen)"))

    def test_every_line_goes_to_the_saved_variables_as_well(self):
        # Chat holds 120 lines and copying them out is slow: the file keeps a whole run, over reloads and logins.
        lua, addon, md = self.md()
        addon.ply_regen_base = 0
        lua.execute("SAVED = { { text = 'a line of an earlier session' } }; HSW_TEST_ADDON.ManaDeficit:SaveTo(SAVED, 0)")
        md.Spend(md, 100, 10, "cast 1")                             # no mana event beside it
        md.Spend(md, 100, 20, "cast 2"); md.OnPower(md, 20.2)
        saved = lua.globals().SAVED
        self.assertEqual(saved[1].text, "a line of an earlier session")   # what the file held stays
        self.assertTrue(saved[2].text.endswith(": 0 -> 0 [0 ev]") and " login " in saved[2].text, saved[2].text)   # the count starts again here
        self.assertTrue(saved[3].text.endswith("cast 1 +100: 0 -> 100 [0 ev]"))
        self.assertEqual((saved[3].spentAt, saved[4].spentAt), (10, None))   # the flag of `/hsw mana`: set means no mana change seen
        self.assertEqual(len(list(md.Lines(md).keys())), 3)         # chat shows this session only
        lua.execute("for i = 1, 5100 do HSW_TEST_ADDON.ManaDeficit:Spend(1, 30) end")
        self.assertEqual(lua.eval("#SAVED"), 5000)                  # the last 5000 are kept
        self.assertEqual(len(list(md.Lines(md).keys())), 120)

    def test_share_is_the_rise_over_the_fight_between_0_and_1(self):
        _, addon, md = self.md()
        self.assertAlmostEqual(md.Share(300, 478.6), 0.1)           # pulled 300 down, ended 478.6 down: 178.6 of 1786
        self.assertEqual(md.Share(400, 250), 0)                     # the fight gained mana
        self.assertEqual(md.Share(0, 5000), 1)
        addon.ply_maxmana = 0
        self.assertEqual(md.Share(0, 500), 0)                       # max mana unknown

    def test_drink_rate_comes_from_the_buff_text(self):
        lua, _, md = self.md('STUB.spellDesc[430] = "Restores 420 mana over 21 sec.  Must remain seated while drinking."'
                             '; STUB.spellDesc[431] = "Restores 1,344 mana over 24 sec."'
                             '; STUB.spellDesc[432] = "Restores 151.2 mana over 18 sec."'
                             '; STUB.spellDesc[433] = "Restores 61 health and 135 mana over 27 sec."'
                             '; STUB.spellDesc[25290] = "Restores 12 mana every 5 seconds."'
                             '; STUB.spellDesc[434] = ""'
                             '; STUB.spellDesc[1133] = "Restores 34 mana per second."'
                             '; STUB.spellDesc[1134] = "Restores 12 health and 1,027.5 mana per second.  Must remain seated while drinking."')
        self.assertAlmostEqual(md.DrinkRateOf(1133), 34)            # Melon Juice, seen in game 2026-11-11
        self.assertAlmostEqual(md.DrinkRateOf(1134), 1027.5)
        self.assertAlmostEqual(md.DrinkRateOf(430), 20)
        self.assertAlmostEqual(md.DrinkRateOf(431), 56)
        self.assertAlmostEqual(md.DrinkRateOf(432), 8.4)
        self.assertAlmostEqual(md.DrinkRateOf(433), 5)
        self.assertEqual(md.DrinkRateOf(25290), 0)                  # Blessing of Wisdom: not a drink
        self.assertIsNone(md.DrinkRateOf(434))                      # empty text: the spell data is not loaded yet
        self.assertIsNone(md.DrinkRateOf(999))                      # no text
        lua.execute('STUB.spellDesc[999] = "Restores 300 mana over 30 sec."')
        self.assertAlmostEqual(md.DrinkRateOf(999), 10)             # asked again once it reads

    def test_a_drink_worded_as_a_percent_follows_max_mana(self):
        _, addon, md = self.md('STUB.spellDesc[1135] = "Restores 2% of your mana per second."'
                               '; STUB.spellDesc[1136] = "Restores 4.5% of your maximum mana per second.  Must remain seated while drinking."'
                               '; STUB.spellDesc[1137] = "Increases your mana regeneration by 2% per second."')
        self.assertAlmostEqual(md.DrinkRateOf(1135), 0.02 * 1786)
        self.assertAlmostEqual(md.DrinkRateOf(1136), 0.045 * 1786)
        self.assertEqual(md.DrinkRateOf(1137), 0)                   # a percent of something else
        addon.ply_maxmana = 2000                                    # a level or an Intellect buff later
        self.assertAlmostEqual(md.DrinkRateOf(1135), 40)

    def test_a_lasting_buff_rate_comes_from_its_text(self):
        _, _, md = self.md('STUB.spellDesc[19850] = "Places a Blessing on the friendly target, restoring 18 mana every 5 seconds for 1 |4hour:hrs;.  Players may only have one Blessing on them per Paladin at any one time."'
                           '; STUB.spellDesc[432] = "Restores 835 mana over 24 sec.  Must remain seated while drinking."'
                           '; STUB.spellDesc[1460] = "Increases the target\'s Intellect by 7 for 1 |4hour:hrs;."')
        self.assertAlmostEqual(md.BuffRateOf(19850), 3.6)           # Blessing of Wisdom, seen in game 2026-11-12
        self.assertEqual(md.DrinkRateOf(19850), 0)                  # not a drink: it stays through combat
        self.assertEqual(md.BuffRateOf(432), 0)
        self.assertEqual(md.BuffRateOf(1460), 0)
        self.assertIsNone(md.BuffRateOf(999))                       # no text: asked again later

    def test_a_buff_restores_mana_unless_the_clients_rates_already_carry_it(self):
        lua, addon, md = self.md()
        buffs = lambda rates: lua.execute("HSW_TEST_ADDON.ManaDeficit.buffs = { %s }"
                                          % ", ".join("{ rate = %s }" % r for r in rates.split(", ")))
        addon.ply_regen_base = 0
        buffs("3.6")                                                # Blessing of Wisdom: not in GetManaRegen()
        md.Spend(md, 1000, 0)
        self.assertAlmostEqual(md.Advance(md, 100), 640)
        buffs("3.6, 2.0"); addon.ply_flat = 2.0                     # plus Might of Stormwind, which the rates hold
        self.assertAlmostEqual(md.Advance(md, 200), 80)             # 2.0 from the rates and 3.6 from the blessing's text
        buffs("3.6")                                                # its text not understood: the rates' 2.0 is not the blessing's
        self.assertAlmostEqual(md.Advance(md, 210), 24)
        buffs("2.0")                                                # alone, and the rates hold it: counted once
        self.assertAlmostEqual(md.Advance(md, 215), 14)
        buffs("3.6, 2.0"); addon.ply_flat = 5.6                     # the rates hold both
        self.assertAlmostEqual(md.Advance(md, 216), 8.4)
        addon.ply_mp5 = 10; addon.ply_flat = 7.6                    # gear MP5 is in the rates too, and counted on its own
        self.assertAlmostEqual(md.Advance(md, 217), 0.8)

    def test_a_drink_the_rates_do_not_hold_yet_or_still_hold_is_counted_once(self):
        _, addon, md = self.md()
        addon.ply_regen_base = 0
        md.Spend(md, 1000, 0)
        md.SetDrinkRate(md, 40, 0)                                  # seated; the client's rates have not caught up
        self.assertAlmostEqual(md.Advance(md, 5), 800)
        addon.ply_flat = 42                                         # now they hold it, beside a buff of 2
        self.assertAlmostEqual(md.Advance(md, 10), 590)             # 40 and 2, not 82
        md.SetDrinkRate(md, 0, 10)                                  # stood up, the buff is gone; the rates still hold it
        self.assertAlmostEqual(md.Advance(md, 20), 570)             # only the buff
        addon.ply_flat = 2; md.OnRates(md)                          # read again: they have let go of it
        self.assertEqual(md.endedDrink, 0)
        addon.ply_flat = 42                                         # so a flat 42 later on is all buff
        self.assertAlmostEqual(md.Advance(md, 30), 150)

    def test_a_drink_in_a_fight_ends_when_the_rates_cannot_be_read(self):
        _, addon, md = self.md()
        addon.ply_regen_base = 0; addon.ply_flat = 40
        md.Spend(md, 1000, 0)
        md.SetDrinkRate(md, 40, 0)
        md.drinkByRates = True                                      # a pull while seated (PLAYER_REGEN_DISABLED)
        md.OnRates(md, True)                                        # read, and they hold it: it goes on
        self.assertEqual(md.drinkRate, 40)
        md.OnRates(md, False)                                       # secret: nothing says when he stands up, so it ends here
        self.assertEqual(md.drinkRate, 0)

    def test_scan_sums_drinks_and_buffs_and_keeps_the_rates_while_buffs_are_hidden(self):
        lua, _, md = self.md('STUB.spellDesc[430] = "Restores 420 mana over 21 sec."; STUB.spellDesc[1243] = "Increases Stamina by 3."'
                             '; STUB.spellDesc[19850] = "Places a Blessing on the friendly target, restoring 18 mana every 5 seconds."')
        lua.execute("STUB.auras = { { id = 1243 }, { id = 430 }, { id = 19850 } }; READ_AURA = C_UnitAuras.GetAuraDataByIndex")
        md.Spend(md, 500, 0)
        md.ScanBuffs(md, 0)
        self.assertAlmostEqual(md.drinkRate, 20)
        self.assertAlmostEqual(md.UnseenBuffRate(md), 3.6)
        lua.execute('C_UnitAuras.GetAuraDataByIndex = function() error("Auras cannot be accessed when secret") end')
        md.ScanBuffs(md, 5)                                         # in combat: unreadable, nothing changes
        self.assertAlmostEqual(md.drinkRate, 20)
        self.assertAlmostEqual(md.UnseenBuffRate(md), 3.6)
        lua.execute("C_UnitAuras.GetAuraDataByIndex = READ_AURA; STUB.auras = { { id = 1243 } }")
        md.ScanBuffs(md, 10)                                        # readable again, the drink and the blessing are gone
        self.assertEqual((md.drinkRate, md.UnseenBuffRate(md)), (0, 0))
        self.assertAlmostEqual(md.deficit, 500 - 5 * 8.375 - 5 * 16.75 - 10 * 20 - 10 * 3.6)   # both ran until the scan that missed them

    SPRING = ('STUB.spellDesc[5675] = "Summons a Mana Spring Totem with 5 health at the feet of the caster for 5 min that restores 4 mana every 2 seconds to group members within 30 yards."'
              '; STUB.spellDesc[10495] = "Summons a Mana Spring Totem with 5 health at the feet of the caster for 5 min that restores 6 mana every 2 seconds to group members within 30 yards."'
              '; local info = GetSpellInfo; function GetSpellInfo(id) if id == 10491 then return "Mana Spring" end return info(id) end')

    def test_mana_spring_is_counted_from_its_buff_at_the_totems_rate(self):
        # In game 2026-11-21: the buff (10491 "Mana Spring") has no text and its mana is not in the client's regen rates
        lua, _, md = self.md(self.SPRING)
        lua.execute("STUB.auras = { { id = 10491 } }")
        md.Spend(md, 500, 0)
        md.ScanBuffs(md, 0)
        self.assertEqual(md.spring, 3)                              # no cast seen: the highest rank the client describes, 6 every 2 s
        self.assertAlmostEqual(md.Advance(md, 4), 500 - 4 * 8.375 - 4 * 3)
        lua.execute("STUB.auras = {}")
        md.ScanBuffs(md, 4)                                         # the totem is gone, or out of reach
        self.assertEqual(md.spring, 0)
        self.assertAlmostEqual(md.Advance(md, 5), 500 - 5 * 8.375 - 4 * 3)

    def test_the_players_water_totems_switch_mana_spring_where_buffs_cannot_be_read(self):
        lua, _, md = self.md(self.SPRING)
        md.OnWaterTotem(md, 5675, 0)                                # Mana Spring Totem rank 1 dropped in a fight
        self.assertEqual(md.spring, 2)
        md.OnWaterTotem(md, None, 10)                               # another water totem takes its place
        self.assertEqual(md.spring, 0)
        lua.execute("STUB.auras = { { id = 10491 } }")
        md.ScanBuffs(md, 20)
        self.assertEqual(md.spring, 2)                              # the rank last cast, not the highest known
        self.assertTrue(any("mana spring 2.0/s" in line for line in md.Lines(md).values()))

    def test_the_players_mana_tide_gives_its_mana_over_its_twelve_seconds(self):
        # In game 2026-11-22: the client sends no event for the mana a totem gives. The player's own cast is all there is.
        _, _, md = self.md()
        md.Spend(md, 1000, 0)
        md.OnManaTide(md, 352, 12, 10)                              # dropped 10 s on, outside the five-second rule
        at_cast = 1000 - 5 * 8.375 - 5 * 16.75
        self.assertAlmostEqual(md.Advance(md, 16), at_cast - 6 * 16.75 - 176)     # half of it after 6 s
        self.assertAlmostEqual(md.Advance(md, 30), at_cast - 20 * 16.75 - 352)    # all of it by 22 s, no more after
        self.assertIsNone(md.tide)
        self.assertTrue(any("mana tide 352 over 12 s" in line for line in md.Lines(md).values()))

    def test_another_water_totem_ends_a_running_mana_tide(self):
        _, _, md = self.md()
        md.Spend(md, 1000, 0)
        md.OnManaTide(md, 352, 12, 10)
        md.OnWaterTotem(md, None, 13)                               # Healing Stream dropped 3 s into it: one tick's worth came
        self.assertIsNone(md.tide)
        self.assertAlmostEqual(md.Advance(md, 30), 1000 - 5 * 8.375 - 5 * 16.75 - 20 * 16.75 - 88)

    # In game 2026-11-22: the buff is `16191 Mana Tide`, duration 0 (no timer of its own)
    TIDE_BUFF = ('STUB.spellDesc[16191] = "Restores 88 mana every 3 seconds to group members within 30 yards."'
                 '; local info = GetSpellInfo; function GetSpellInfo(id) if id == 16191 then return "Mana Tide" end return info(id) end')

    def test_the_mana_tide_buff_is_not_counted_on_top_of_the_players_own_cast(self):
        # In game 2026-11-22, out of combat: `/hsw stats` read buffs=58.7/s four seconds after the cast. The totem's
        # buff on the player reads "N mana every M seconds", so the buff scan counted it beside the cast.
        lua, _, md = self.md(self.TIDE_BUFF)
        md.Spend(md, 1000, 0)
        md.OnManaTide(md, 352, 12, 0)
        lua.execute("STUB.auras = { { id = 16191 } }")
        md.ScanBuffs(md, 1)
        self.assertEqual(md.UnseenBuffRate(md), 0)                  # the cast has it
        self.assertAlmostEqual(md.tide.rate, 352 / 12)
        md.Advance(md, 12.5)                                        # run out
        md.ScanBuffs(md, 12.6)                                      # the buff lingers a moment past the cast's 12 s
        self.assertEqual(md.UnseenBuffRate(md), 0)                  # no second helping
        self.assertAlmostEqual(md.Advance(md, 30), 1000 - 5 * 8.375 - 25 * 16.75 - 352)

    def test_a_mana_tide_buff_read_ahead_of_its_cast_is_not_counted_beside_it(self):
        # The buff's aura event may come before the cast's: the scan then finds a buff with no cast behind it
        lua, addon, md = self.md(self.TIDE_BUFF)
        addon.ply_regen_base = 0                                    # the totem's mana alone
        lua.execute("STUB.auras = { { id = 16191 } }")
        md.Spend(md, 1000, 0)
        md.ScanBuffs(md, 10)
        md.OnManaTide(md, 352, 12, 10)
        self.assertEqual(md.UnseenBuffRate(md), 0)                  # the cast has it
        self.assertAlmostEqual(md.Advance(md, 40), 1000 - 352)      # once, not twice

    def test_a_mana_tide_buff_with_no_cast_behind_it_runs_twelve_seconds_from_when_it_is_first_seen(self):
        # Another shaman's totem (or the player's own after a /reload). Its buff has no timer, and buffs cannot
        # be read in a fight: without an end of its own it ran for the whole fight.
        lua, addon, md = self.md(self.TIDE_BUFF)
        addon.ply_regen_base = 0                                    # the buff's mana alone
        lua.execute("STUB.auras = { { id = 16191 } }; READ_AURA = C_UnitAuras.GetAuraDataByIndex")
        md.Spend(md, 1000, 0)
        md.ScanBuffs(md, 0)
        self.assertAlmostEqual(md.UnseenBuffRate(md), 88 / 3)
        md.ScanBuffs(md, 5)                                         # still up: the same twelve seconds, not twelve more
        lua.execute('C_UnitAuras.GetAuraDataByIndex = function() error("Auras cannot be accessed when secret") end')
        md.ScanBuffs(md, 6)                                         # the pull
        self.assertAlmostEqual(md.Advance(md, 40), 1000 - 352)      # twelve seconds of it, not forty
        lua.execute("C_UnitAuras.GetAuraDataByIndex = READ_AURA; STUB.auras = {}")
        md.ScanBuffs(md, 50)                                        # gone
        lua.execute("STUB.auras = { { id = 16191 } }")
        md.ScanBuffs(md, 60)                                        # a new one: its own twelve seconds
        self.assertAlmostEqual(md.Advance(md, 80), 1000 - 352 - 352)

    def test_a_mana_tide_buff_up_long_after_the_last_one_ended_is_another_totem(self):
        # The first ran out in a fight, where buffs cannot be read, so no scan saw it gone. A buff up a whole
        # totem's time past its end is not that one lingering.
        lua, addon, md = self.md(self.TIDE_BUFF)
        addon.ply_regen_base = 0                                    # the buff's mana alone
        lua.execute("STUB.auras = { { id = 16191 } }; READ_AURA = C_UnitAuras.GetAuraDataByIndex")
        md.Spend(md, 1000, 0)
        md.ScanBuffs(md, 0)
        lua.execute('C_UnitAuras.GetAuraDataByIndex = function() error("Auras cannot be accessed when secret") end')
        md.ScanBuffs(md, 6)                                         # the pull
        lua.execute("C_UnitAuras.GetAuraDataByIndex = READ_AURA")
        md.ScanBuffs(md, 305)                                       # the fight is over, and a Mana Tide buff is up
        self.assertAlmostEqual(md.UnseenBuffRate(md), 88 / 3)
        self.assertAlmostEqual(md.Advance(md, 400), 1000 - 352 - 352)   # its own twelve seconds

    def test_a_mana_buff_with_a_timer_stops_at_its_end_in_a_fight_too(self):
        # A Blessing of Wisdom with 10 s left at the pull: buffs cannot be read again until the fight ends, and
        # its 3.6/s used to run for the whole fight.
        lua, _, md = self.md('STUB.spellDesc[19850] = "Places a Blessing on the friendly target, restoring 18 mana every 5 seconds."')
        lua.execute("STUB.auras = { { id = 19850, expiration = 10 } }; READ_AURA = C_UnitAuras.GetAuraDataByIndex")
        md.Spend(md, 1000, 0)
        md.ScanBuffs(md, 0)
        self.assertAlmostEqual(md.UnseenBuffRate(md), 3.6)
        lua.execute('C_UnitAuras.GetAuraDataByIndex = function() error("Auras cannot be accessed when secret") end')
        md.ScanBuffs(md, 5)                                         # the pull: nothing readable
        self.assertAlmostEqual(md.Advance(md, 30), 1000 - 5 * 8.375 - 25 * 16.75 - 10 * 3.6)   # ten seconds of it, not thirty
        self.assertEqual(md.UnseenBuffRate(md), 0)

    def test_a_mana_tide_buff_without_a_timer_leaves_the_count_to_the_cast_until_it_is_gone(self):
        lua, _, md = self.md(self.TIDE_BUFF)
        md.Spend(md, 1000, 0)
        md.OnManaTide(md, 352, 12, 0)
        md.ScanBuffs(md, 0.5)                                       # the buff is not on the player yet: the cast's count stands
        self.assertIsNotNone(md.tide)
        lua.execute("STUB.auras = { { id = 16191 } }")              # no timer of its own
        md.ScanBuffs(md, 1)
        self.assertEqual(md.UnseenBuffRate(md), 0)
        self.assertIsNotNone(md.tide)
        lua.execute("STUB.auras = {}")
        md.ScanBuffs(md, 4)                                         # out of the totem's reach after 4 s
        self.assertIsNone(md.tide)
        self.assertAlmostEqual(md.Advance(md, 20), 1000 - 5 * 8.375 - 15 * 16.75 - 4 * 352 / 12)

    def test_a_mana_tide_that_has_run_out_is_dropped_at_a_full_bar_too(self):
        # Same run: buffs=29.3/s 21 s after the cast, the bar full throughout
        _, _, md = self.md()
        md.Spend(md, 10, 0)
        md.OnPower(md, 0)                                           # its mana event: the bar is trusted full 6 s after the rule ends
        md.OnManaTide(md, 352, 12, 0)
        self.assertEqual(md.Advance(md, 11.5), 0)                   # full, and the totem still stands
        self.assertIsNotNone(md.tide)
        self.assertEqual(md.Advance(md, 21), 0)
        self.assertIsNone(md.tide)


if __name__ == "__main__":
    unittest.main()
