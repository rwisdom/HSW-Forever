import unittest
from harness import load, CORE_FILES

HL = 25292       # Holy Light R9: direct, 2.5 s cast
HS = 20930       # Holy Shock R4: instant direct
REJUV = 25299    # Rejuvenation R11: HoT, 3 s ticks over 12 s
REGROWTH = 9858  # Regrowth R9: direct + HoT (2 s cast, 3 s ticks over 21 s)
CHAIN = 10623    # Chain Heal R3: 3 targets
HST = 5394       # Healing Stream Totem R1
WG = 408120      # Wild Growth R1: party HoT, 1 s ticks over 7 s
PWS = 10901      # Power Word: Shield R10: absorb, never a UNIT_COMBAT heal
HW = 547         # Healing Wave R3: base 138, 2.5 s cast; Earthfury jumps to two more units at 20% each
LHW = 8008       # Lesser Healing Wave R2: no jumps
RIPTIDE = 408521 # Riptide R1: HoT only, 3 s ticks over 15 s

PARTY = 'STUB.group = "party"; STUB.groupSize = 2; STUB.guids.party1 = "Player-2"; STUB.names.party1 = "Bob"; STUB.guids.party2 = "Player-3"; STUB.names.party2 = "Cat"'
SELF_TWICE = 'STUB.guids.targettarget = "Player-1"; STUB.names.targettarget = "Me"'   # the player seen through a second token


def start(setup=""):
    """In combat with the group cached; DecompHealingForCurrentSpec is replaced by a recorder."""
    lua, addon = load(CORE_FILES, setup=setup)
    lua.execute("""
        local a = HSW_TEST_ADDON
        a.UnitManager:Cache(); a.inCombat = true
        HEALS = {}
        function a.StatParser:DecompHealingForCurrentSpec(ev, guid, spellID, crit)
            table.insert(HEALS, { ev = ev, guid = guid, spellID = spellID, crit = crit })
        end
    """)
    return lua, addon, addon.HealMatcher


def heals(lua):
    H = lua.globals().HEALS
    return [(H[i].ev, H[i].guid, H[i].spellID, H[i].crit) for i in range(1, len(H) + 1)]


class DirectHeals(unittest.TestCase):
    def test_cast_on_self_matches_next_heal_and_dedupes_tokens(self):
        lua, addon, hm = start(SELF_TWICE)
        hm.OnCastSent(hm, HL, "", 0)                                   # "" target = self
        hm.OnCastSucceeded(hm, HL, 2.5)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 2.5)
        hm.OnUnitCombat(hm, "targettarget", "HEAL", "", 1000, 2.5)     # same heal, second token
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HL, False)])

    def test_two_heals_on_one_unit_in_one_frame_count_when_their_crit_flags_differ(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, REJUV, "", 0)
        hm.OnCastSucceeded(hm, REJUV, 0)
        hm.OnCastSent(hm, HS, "", 2.9)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 3)                 # the tick
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", 900, 3)         # the Holy Shock, same frame
        self.assertEqual(sorted(h[2] for h in heals(lua)), sorted([HS, REJUV]))
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", 900, 3)         # same unit, flag and frame: the second token
        self.assertEqual(len(heals(lua)), 2)

    def test_crit_flag_and_named_target(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, HS, "Bob", 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 0)              # someone else's heal on us
        hm.OnUnitCombat(hm, "party1", "HEAL", "CRITICAL", 900, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-2", HS, True)])

    def test_sent_target_with_suffix_matches_bare_unit_name(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, HL, "Me Bam", 0)                             # Forever: "Hop Bam" for the player "Hop"
        hm.OnCastSucceeded(hm, HL, 2.5)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 2.5)
        hm.OnCastSent(hm, HS, "Bob-Realm", 3)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 500, 3.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HL, False), ("SPELL_HEAL", "Player-2", HS, False)])
        self.assertEqual(hm.SentTarget(hm, HS), "Bob")

    def test_repeated_interrupt_drops_only_that_cast(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, HS, "Bob", 0, "cast-A")
        hm.OnCastSent(hm, HS, "Cat", 0, "cast-B")
        for _ in range(4):                                             # Forever fires INTERRUPTED several times per cast
            hm.OnCastFailed(hm, HS, "cast-B")
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 500, 0.1)            # Cat: the interrupted cast, not ours
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 500, 0.1)            # Bob: still expected
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-2", HS, False)])

    def test_expectation_expires_two_seconds_after_the_cast_time(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, HL, "", 0)                                   # 2.5 s cast: the wait for its end closes at 4.5
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 300, 4.6)            # any heal after that clears it away
        hm.OnCastSucceeded(hm, HL, 4.6)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 4.6)
        self.assertEqual(heals(lua), [])
        hm.OnCastSent(hm, HL, "", 10)
        hm.OnCastSucceeded(hm, HL, 14.4)                               # inside it
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 14.4)
        self.assertEqual(len(heals(lua)), 1)

    def test_a_cast_that_ends_late_keeps_its_expectation_through_other_heals(self):
        # Razorfen Kraul 2026-11-16: three casts with a cast row and no heal row, their heal unattributed
        # in the same second. Each ended over a second late (lag or pushback), and a heal on someone
        # else in between dropped the expectation before UNIT_SPELLCAST_SUCCEEDED could extend it.
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, HL, "", 0)                                   # 2.5 s cast
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 300, 3.7)            # not ours, on Bob: expired expectations go here
        hm.OnCastSucceeded(hm, HL, 3.9)                                # the cast ends 1.4 s late
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 3.9)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HL, False)])

    def test_succeeded_reopens_the_window_for_a_cast_stretched_by_pushback(self):
        # Dungeon 2026-11-07: a Healing Wave cast while being hit finished late and its heal went unattributed
        lua, addon, hm = start()
        hm.OnCastSent(hm, HL, "", 0)                                   # window would close at 3.5
        hm.OnCastSucceeded(hm, HL, 4.0)                                # pushback: the cast finished at 4.0
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 4.5)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HL, False)])
        hm.OnCastSent(hm, HL, "", 10)
        hm.OnCastSucceeded(hm, HL, 14.0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 15.1)         # more than a second after the finish: not ours
        self.assertEqual(len(heals(lua)), 1)

    def test_succeeded_extends_the_oldest_pending_cast_of_the_spell(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, HL, "", 0)
        hm.OnCastSent(hm, HL, "", 2.4)                                 # queued
        hm.OnCastSucceeded(hm, HL, 4.0)                                # the first one, late
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 4.5)
        hm.OnCastSucceeded(hm, HL, 6.5)                                # the queued cast ran after the first: its own late finish
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 7.0)
        self.assertEqual(len(heals(lua)), 2)

    def test_queued_cast_does_not_steal_the_landing_heal(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, HL, "", 0)
        hm.OnCastSent(hm, HL, "", 2.4)                                 # queued before the first lands
        hm.OnCastSucceeded(hm, HL, 2.5)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 2.5)
        hm.OnCastSent(hm, HL, "", 4.9)
        hm.OnCastSucceeded(hm, HL, 5.0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 5.0)
        hm.OnCastSucceeded(hm, HL, 7.5)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 7.5)           # last of the chain
        self.assertEqual(len(heals(lua)), 3)

    def test_instant_sent_during_a_cast_lands_first(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, HL, "", 0)
        hm.OnCastSent(hm, HS, "", 1)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 1)
        hm.OnCastSucceeded(hm, HL, 2.5)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 2.5)
        self.assertEqual([h[2] for h in heals(lua)], [HS, HL])

    def test_chain_heal_bounces_skip_the_band(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, CHAIN, "Bob", 0)
        hm.OnCastSucceeded(hm, CHAIN, 2.5)
        for token, amount in (("party1", 500), ("party2", 250), ("player", 125)):
            hm.OnUnitCombat(hm, token, "HEAL", "", amount, 2.5)
        self.assertEqual([h[2] for h in heals(lua)], [CHAIN, CHAIN, CHAIN])

    def test_failed_cast_drops_expectation(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, HS, "", 0)
        hm.OnCastFailed(hm, HS)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [])

    def test_multi_target_spell_lands_on_any_unit(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, CHAIN, "Bob", 0)
        hm.OnCastSucceeded(hm, CHAIN, 2.5)
        for token, amount in (("party1", 800), ("party2", 400), ("player", 200), ("party1", 100)):
            hm.OnUnitCombat(hm, token, "HEAL", "", amount, 2.5)
        self.assertEqual([h[2] for h in heals(lua)], [CHAIN, CHAIN, CHAIN])   # three bounces; the fourth heal is not ours

    def test_absorb_casts_and_unknown_spells_open_nothing(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, PWS, "", 0)
        hm.OnCastSent(hm, 424242, "", 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [])
        self.assertEqual(hm.SentTarget(hm, PWS), "Me")                 # the shield's target is still remembered

    def test_unattributed_heal_does_not_block_a_later_identical_one(self):
        lua, addon, hm = start(PARTY)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 1000, 0)             # not ours: nothing cast on Bob yet
        hm.OnCastSent(hm, HS, "Bob", 0)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 1000, 0)             # same unit, flag and frame, but now ours
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-2", HS, False)])


def start8(setup=""):
    """start() with eight Earthfury pieces worn: Healing Wave jumps to two more units."""
    lua, addon, hm = start(setup)
    addon.ply_earthfury = 8
    return lua, addon, hm


class EarthfuryJumps(unittest.TestCase):
    """Earthfury Healing Wave jumps land on other units in the frame of the main heal, before or after it in event order."""

    def test_jumps_after_the_main_heal_are_ours(self):
        lua, addon, hm = start8(PARTY)
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnCastSucceeded(hm, HW, 2)
        for token, amount in (("party1", 230), ("party2", 46), ("player", 9)):
            hm.OnUnitCombat(hm, token, "HEAL", "", amount, 2)
        self.assertEqual([(h[1], h[2]) for h in heals(lua)], [("Player-2", HW), ("Player-3", HW), ("Player-1", HW)])

    def test_jumps_before_the_main_heal_are_held_until_it_lands(self):
        lua, addon, hm = start8(PARTY)
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnCastSucceeded(hm, HW, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 9, 2)
        hm.OnUnitCombat(hm, "party2", "HEAL", "CRITICAL", 54, 2)
        self.assertEqual(heals(lua), [])
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 230, 2)
        self.assertEqual(sorted((h[1], h[3]) for h in heals(lua)), [("Player-1", False), ("Player-2", False), ("Player-3", True)])

    def test_only_two_jumps_and_only_in_the_landing_frame(self):
        lua, addon, hm = start8(PARTY)
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 20, 1)        # a frame earlier: someone's tick
        hm.OnCastSucceeded(hm, HW, 2)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 230, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 9, 2)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 46, 2)
        hm.OnUnitCombat(hm, "party1", "HEAL", "CRITICAL", 5, 2) # a third heal in the frame
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 40, 2.1)      # the frame after
        self.assertEqual([h[1] for h in heals(lua)], ["Player-2", "Player-1", "Player-3"])

    def test_a_held_heal_arrives_once_per_token(self):
        lua, addon, hm = start8(PARTY + "; " + SELF_TWICE)
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnCastSucceeded(hm, HW, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 9, 2)
        hm.OnUnitCombat(hm, "targettarget", "HEAL", "", 9, 2)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 230, 2)
        self.assertEqual([h[1] for h in heals(lua)], ["Player-2", "Player-1"])

    def test_held_heals_from_another_frame_are_reported_as_unattributed(self):
        lua, addon, hm = start8(PARTY)
        lua.execute('MSGS = {}; function HSW_TEST_ADDON:Msg(s) table.insert(MSGS, tostring(s)) end; HSW_TEST_ADDON.discoverSpells = true')
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 20, 1)
        self.assertEqual(len(list(lua.globals().MSGS.keys())), 0)   # held: the landing frame is not known yet
        hm.OnCastSucceeded(hm, HW, 2)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 230, 2)
        self.assertEqual([h[1] for h in heals(lua)], ["Player-2"])
        self.assertIn("Cat", lua.globals().MSGS[1])

    def test_lesser_healing_wave_does_not_jump(self):
        lua, addon, hm = start8(PARTY)
        hm.OnCastSent(hm, LHW, "Bob", 0)
        hm.OnCastSucceeded(hm, LHW, 1.5)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 250, 1.5)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 9, 1.5)
        self.assertEqual([h[1] for h in heals(lua)], ["Player-2"])

    def test_no_jumps_below_eight_pieces(self):
        lua, addon, hm = start(PARTY)
        addon.ply_earthfury = 7
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnCastSucceeded(hm, HW, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 9, 2)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 230, 2)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 46, 2)
        self.assertEqual([h[1] for h in heals(lua)], ["Player-2"])


class CastsInFlight(unittest.TestCase):
    """The heal of a spell with a cast time lands as the cast ends: one that comes while the cast is in flight is not its heal."""

    def test_a_totem_tick_mid_cast_does_not_take_the_casts_heal(self):
        # In game 2026-11-21, Healing Stream down: `7.39,heal,547` was the tick and `8.83,tick,6375,...,1` the
        # Healing Wave (sent about 6.8, ended 8.83), a crit. The Healing Wave was priced as a non-crit.
        lua, addon, hm = start()
        hm.OnWaterTotem(hm, HST, 3.33)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 6, 5.40)
        hm.OnCastSent(hm, HW, "", 6.83)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 6, 7.39)             # the tick, mid-cast
        self.assertEqual(len(heals(lua)), 1)                           # held: nothing says yet whose it is
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", 204, 8.83)   # the Healing Wave lands, before its SUCCEEDED in the frame
        hm.OnCastSucceeded(hm, HW, 8.83)
        self.assertEqual([(h[0], h[2], h[3]) for h in heals(lua)],
                         [("SPELL_PERIODIC_HEAL", HST, False), ("SPELL_PERIODIC_HEAL", HST, False), ("SPELL_HEAL", HW, True)])

    def test_someone_elses_heal_mid_cast_is_not_ours(self):
        # Razorfen Kraul 2026-11-16: a heal on Kon at 6.38 took the expectation of the cast that ended at 8.16
        lua, addon, hm = start(PARTY)
        lua.execute('MSGS = {}; function HSW_TEST_ADDON:Msg(s) table.insert(MSGS, tostring(s)) end; HSW_TEST_ADDON.discoverSpells = true')
        hm.OnCastSent(hm, HL, "Bob", 5.66)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 300, 6.38)
        hm.OnUnitCombat(hm, "party1", "HEAL", "CRITICAL", 1500, 8.16)
        hm.OnCastSucceeded(hm, HL, 8.16)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-2", HL, True)])
        msgs = list(lua.globals().MSGS.values())
        self.assertEqual(len(msgs), 1)
        self.assertIn("unattributed heal on Bob", msgs[0])

    def test_of_two_heals_just_before_the_casts_end_the_later_is_its_own(self):
        lua, addon, hm = start()
        hm.OnWaterTotem(hm, HST, 0)
        hm.OnCastSent(hm, HW, "", 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 6, 1.9)              # a tick, inside the wait for the cast's end
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", 204, 2.0)
        hm.OnCastSucceeded(hm, HW, 2.0)
        self.assertEqual([(h[2], h[3]) for h in heals(lua)], [(HW, True)])
        hm.Flush(hm)
        self.assertEqual([(h[2], h[3]) for h in heals(lua)], [(HW, True), (HST, False)])

    def test_a_heal_held_for_a_cast_is_a_hot_tick_that_was_due(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, REJUV, "", 0)
        hm.OnCastSucceeded(hm, REJUV, 0)
        hm.OnCastSent(hm, REGROWTH, "", 2)                             # 2 s cast
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 3)              # Rejuvenation's first tick, mid-cast
        hm.OnCastSucceeded(hm, REGROWTH, 4)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1500, 4)             # the heal after the cast's end this time
        self.assertEqual([(h[0], h[2]) for h in heals(lua)], [("SPELL_PERIODIC_HEAL", REJUV), ("SPELL_HEAL", REGROWTH)])

    def test_bounces_that_come_before_the_casts_end_in_its_frame(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, CHAIN, "Bob", 0)
        for token, amount in (("party1", 500), ("party2", 250), ("player", 125)):
            hm.OnUnitCombat(hm, token, "HEAL", "", amount, 2.5)
        self.assertEqual(heals(lua), [])
        hm.OnCastSucceeded(hm, CHAIN, 2.5)
        self.assertEqual(sorted(h[1] for h in heals(lua)), ["Player-1", "Player-2", "Player-3"])
        self.assertEqual({h[2] for h in heals(lua)}, {CHAIN})

    def test_jumps_and_the_main_heal_before_the_casts_end_in_its_frame(self):
        lua, addon, hm = start8(PARTY)
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 9, 2)                # a jump
        hm.OnUnitCombat(hm, "party1", "HEAL", "CRITICAL", 345, 2)      # the main heal
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 46, 2)               # a jump
        self.assertEqual(heals(lua), [])
        hm.OnCastSucceeded(hm, HW, 2)
        self.assertEqual(sorted((h[1], h[2], h[3]) for h in heals(lua)),
                         [("Player-1", HW, False), ("Player-2", HW, True), ("Player-3", HW, False)])

    def test_a_second_cast_end_is_the_next_casts(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, HL, "", 0)
        hm.OnCastSent(hm, HL, "", 2.4)                                 # queued
        hm.OnCastSucceeded(hm, HL, 2.5)                                # the first ends; its heal is late
        hm.OnCastSucceeded(hm, HL, 5.0)                                # the queued one ends
        hm.OnUnitCombat(hm, "player", "HEAL", "", 1000, 5.0)
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", 1500, 5.0)
        self.assertEqual(len(heals(lua)), 1)                           # the first cast's wait ran out at 4.5; the second took one heal

    def test_heals_held_when_the_fight_ends_are_settled(self):
        lua, addon, hm = start()
        hm.OnWaterTotem(hm, HST, 0)
        hm.OnCastSent(hm, HW, "", 10)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 6, 10.5)             # a tick, with a cast in flight as the fight ends
        self.assertEqual(heals(lua), [])
        hm.Flush(hm)
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-1", HST, False)])


SECRET = 'issecretvalue = function(v) return v == "SECRET" end'   # the stub's stand-in for a secret string


class SecretValues(unittest.TestCase):
    """In a dungeon the client hands secret strings for the cast target and for units reached through a hostile one."""

    def test_secret_cast_target_falls_back_to_the_selected_group_member(self):
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.target = "Player-2"; STUB.names.target = "Bob"')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-2", HS, False)])
        self.assertEqual(hm.SentTarget(hm, HS), "Bob")

    def test_secret_cast_target_without_a_friendly_target_means_self(self):
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.target = "SECRET"; STUB.names.target = "SECRET"')   # hostile target
        hm.OnCastSent(hm, HS, "SECRET", 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HS, False)])

    def test_secret_cast_target_is_the_group_pet_under_the_mouse(self):
        # Razorfen Kraul 2026-11-16: a pet healed by a mouseover macro with a party member selected. The
        # cast went to that member ("secret cast target for spell 332, using Kon") and the heal on the
        # pet came out unattributed, 12 times.
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.partypet2 = "Pet-9"; STUB.names.partypet2 = "Pussycat"'
                               '; STUB.guids.target = "Player-2"; STUB.names.target = "Bob"'
                               '; STUB.guids.mouseover = "Pet-9"; STUB.names.mouseover = "Pussycat"')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        hm.OnUnitCombat(hm, "partypet2", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Pet-9", HS, False)])
        self.assertEqual(hm.SentTarget(hm, HS), "Pussycat")

    def test_a_group_member_under_the_mouse_does_not_take_a_secret_cast(self):
        # a player's name is plain at SENT, so a secret one is not the member the mouse rests on
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.partypet2 = "Pet-9"; STUB.names.partypet2 = "Pussycat"'
                               '; STUB.guids.target = "Pet-9"; STUB.names.target = "Pussycat"'
                               '; STUB.guids.mouseover = "Player-2"; STUB.names.mouseover = "Bob"')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        self.assertEqual(hm.SentTarget(hm, HS), "Pussycat")

    def test_a_secret_unit_under_the_mouse_is_the_groups_only_pet(self):
        # Razorfen Downs 2026-11-26, release client: the pet under the mouse has a secret GUID now. 27
        # casts on the hunter's pet went to the selected member or to the player ("using Purpose (mouseover
        # secret, target party2)"), and 24 were followed by "unattributed heal on Milo".
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.partypet2 = "Pet-9"; STUB.names.partypet2 = "Pussycat"'
                               '; STUB.guids.target = "Player-2"; STUB.names.target = "Bob"'
                               '; STUB.guids.mouseover = "SECRET"; STUB.names.mouseover = "SECRET"')
        lua.execute('function HSW_TEST_ADDON:Msg() end; HSW_TEST_ADDON.discoverSpells = true')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        hm.OnUnitCombat(hm, "partypet2", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Pet-9", HS, False)])
        self.assertEqual(hm.SentTarget(hm, HS), "Pussycat")
        log = addon.hsw.db["global"].discoverLog
        self.assertTrue(log[1].endswith("using Pussycat (mouseover secret, target party1)."), log[1])

    def test_a_secret_unit_under_the_mouse_with_two_pets_in_the_group_is_either_pet(self):
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.partypet1 = "Pet-8"; STUB.names.partypet1 = "Let"'
                               '; STUB.guids.partypet2 = "Pet-9"; STUB.names.partypet2 = "Pussycat"'
                               '; STUB.guids.mouseover = "SECRET"; STUB.names.mouseover = "SECRET"')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 500, 0.1)             # on Bob: not a pet, not ours
        hm.OnUnitCombat(hm, "partypet2", "HEAL", "", 500, 0.1)
        hm.OnUnitCombat(hm, "partypet1", "HEAL", "", 500, 0.2)          # one cast, one heal
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Pet-9", HS, False)])
        self.assertEqual(hm.SentTarget(hm, HS), "(pet)")

    def test_a_secret_unit_under_the_mouse_with_no_pet_in_the_group_changes_nothing(self):
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.target = "Player-2"; STUB.names.target = "Bob"'
                               '; STUB.guids.mouseover = "SECRET"; STUB.names.mouseover = "SECRET"')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        self.assertEqual(hm.SentTarget(hm, HS), "Bob")

    def test_secret_target_of_a_non_healing_spell_is_not_reported(self):
        # Dungeon 2026-11-07: Flame Shock on a mob (secret name) printed "secret cast target" on every cast
        lua, addon, hm = start(SECRET)
        lua.execute('MSGS = {}; function HSW_TEST_ADDON:Msg(s) table.insert(MSGS, tostring(s)) end; HSW_TEST_ADDON.discoverSpells = true')
        hm.OnCastSent(hm, 8050, "SECRET", 0)                                 # Flame Shock: not in the database
        self.assertEqual(len(list(lua.globals().MSGS.keys())), 0)
        hm.OnCastSent(hm, HS, "SECRET", 0)
        self.assertEqual(len(list(lua.globals().MSGS.keys())), 1)
        self.assertTrue(addon.hsw.db["global"].discoverLog[1].endswith(
            "secret cast target for spell %d, using Me (mouseover none, target none)." % HS))

    def test_secret_cast_target_line_says_what_the_mouse_and_the_selection_held(self):
        # The Underbelly 2026-11-19: a pet healed by mouseover read "using Hop" twice. The line could not tell a
        # mouseover GUID that is secret from a pet missing from the group's cache.
        lua, addon, hm = start(PARTY + "; " + SECRET + '; STUB.guids.mouseover = "Pet-0-1-2-3"; STUB.guids.target = "SECRET"')
        lua.execute('function HSW_TEST_ADDON:Msg() end; HSW_TEST_ADDON.discoverSpells = true')
        log = addon.hsw.db["global"].discoverLog
        hm.OnCastSent(hm, HS, "SECRET", 0)
        self.assertTrue(log[1].endswith("using Me (mouseover Pet not in the group, target secret)."), log[1])
        lua.execute('STUB.guids.mouseover = nil; STUB.guids.target = "Player-2"; STUB.names.target = "Bob"')
        hm.OnCastSent(hm, HS, "SECRET", 0)
        self.assertTrue(log[2].endswith("using Bob (mouseover none, target party1)."), log[2])

    def test_secret_amount_is_attributed_like_any_other(self):
        # Release build: amounts are secret everywhere; the heal still counts, the session total prices it later
        lua, addon, hm = start('issecretvalue = function(v) return v == -777 end')
        hm.OnCastSent(hm, HS, "", 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", -777, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HS, True)])

    def test_heal_on_a_secret_unit_is_dropped(self):
        # the player seen through the hostile target's target: secret GUID and name; the "player" token delivers the same heal
        lua, addon, hm = start(SECRET + '; STUB.guids.targettarget = "SECRET"; STUB.names.targettarget = "SECRET"')
        hm.OnCastSent(hm, HS, "", 0)
        hm.OnUnitCombat(hm, "targettarget", "HEAL", "", 500, 0.1)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-1", HS, False)])


class PeriodicHeals(unittest.TestCase):
    def test_hot_ticks_until_duration_ends(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, REJUV, "", 0)
        hm.OnCastSucceeded(hm, REJUV, 0)
        for t in (3, 6, 9, 12):
            hm.OnUnitCombat(hm, "player", "HEAL", "", 194, t)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 16)             # past 12 s + one tick of grace: not ours
        self.assertEqual([(h[0], h[2]) for h in heals(lua)], [("SPELL_PERIODIC_HEAL", REJUV)] * 4)

    def test_tick_must_land_near_its_due_time(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, REJUV, "", 0)
        hm.OnCastSucceeded(hm, REJUV, 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 3.4)            # 0.4 s late: ours
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 4.6)            # 1.4 s off the grid: someone else's
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 6.1)            # 0.3 s off the re-based tick (6.4): ours
        self.assertEqual(len(heals(lua)), 2)

    def test_a_missed_tick_does_not_lose_the_hot(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, REJUV, "", 0)
        hm.OnCastSucceeded(hm, REJUV, 0)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 3)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 194, 9)              # the tick at 6 went unseen: 9 is still on the grid
        self.assertEqual(len(heals(lua)), 2)

    def test_direct_part_then_ticks(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, REGROWTH, "", 0)
        hm.OnCastSucceeded(hm, REGROWTH, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "CRITICAL", 1500, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 142, 5)
        self.assertEqual([(h[0], h[2], h[3]) for h in heals(lua)],
                         [("SPELL_HEAL", REGROWTH, True), ("SPELL_PERIODIC_HEAL", REGROWTH, False)])

    def test_an_instant_hots_first_tick_lands_before_the_cast_ends(self):
        # In game 2026-12-15, Riptide with its tick on application: ten casts, each "unattributed heal" in the
        # second of the cast, written before the cast's own line
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, RIPTIDE, "Bob", 10, "cast-A")
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 98, 10)              # the first tick, ahead of SUCCEEDED
        hm.OnCastSucceeded(hm, RIPTIDE, 10)
        for t in (13, 16, 19, 22, 25):
            hm.OnUnitCombat(hm, "party1", "HEAL", "", 98, t)
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-2", RIPTIDE, False)] * 6)

    def test_an_instant_hot_whose_cast_fails_is_not_followed(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, RIPTIDE, "Bob", 10, "cast-A")
        hm.OnCastFailed(hm, RIPTIDE, "cast-A")                         # out of sight: the server refused it
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 98, 13)              # someone else's heal, where a tick would be
        self.assertEqual(heals(lua), [])

    def test_another_press_refused_does_not_take_back_the_instant_hot_just_sent(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, RIPTIDE, "Bob", 10, "cast-A")
        hm.OnCastFailed(hm, RIPTIDE, "cast-B")                         # the key pressed again inside the global cooldown
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 98, 10.1)            # cast-A's first tick
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-2", RIPTIDE, False)])

    def test_a_recast_that_fails_leaves_the_hot_already_running(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, RIPTIDE, "Bob", 0, "cast-A")
        hm.OnCastSucceeded(hm, RIPTIDE, 0)                             # ticks due at 3, 6, 9, ...
        hm.OnCastSent(hm, RIPTIDE, "Bob", 8, "cast-B")                 # the 8 s cooldown is up: again on the same unit
        hm.OnCastFailed(hm, RIPTIDE, "cast-B")
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 98, 9)               # the first cast's tick
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-2", RIPTIDE, False)])

    def test_party_hot_registers_on_every_member(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, WG, "Bob", 0)
        hm.OnCastSucceeded(hm, WG, 0)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 48, 1)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 48, 1)
        self.assertEqual([h[1] for h in heals(lua)], ["Player-3", "Player-1"])

    def test_totem_explains_leftover_heals_while_down(self):
        lua, addon, hm = start()
        hm.OnUnitCombat(hm, "player", "HEAL", "", 5, 1)                # no totem yet
        hm.OnCastSent(hm, HST, "", 2)
        hm.OnCastSucceeded(hm, HST, 2)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 5, 4)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 5, 400)              # totem long gone
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-1", HST, False)])


class Housekeeping(unittest.TestCase):
    def test_reset_and_out_of_combat(self):
        lua, addon, hm = start()
        hm.OnCastSent(hm, HS, "", 0)
        hm.OnUnitCombat(hm, "player", "WOUND", "", 500, 0.05)         # damage: not a heal
        hm.Reset(hm)
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 0.1)
        self.assertEqual(heals(lua), [])
        hm.OnCastSent(hm, HS, "", 1)
        addon.inCombat = False
        hm.OnUnitCombat(hm, "player", "HEAL", "", 500, 1.1)
        self.assertEqual(heals(lua), [])

    def test_a_hot_cast_in_the_fight_before_ticks_on_in_the_next(self):
        lua, addon, hm = start(PARTY)
        hm.OnCastSent(hm, RIPTIDE, "Bob", 0)
        hm.OnCastSucceeded(hm, RIPTIDE, 0)
        hm.Reset(hm)                                                   # the next pull
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 100, 3)
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-2", RIPTIDE, False)])

    def test_a_hot_cast_before_the_pull_ticks_in_the_fight(self):
        # Dungeon 2026-11-25: Riptide on the tank as he pulled, 13 times; its ticks all read "unattributed heal"
        lua, addon, hm = start(PARTY)
        addon.inCombat = False
        hm.OnCastSent(hm, RIPTIDE, "Bob", 0)
        hm.OnCastSucceeded(hm, RIPTIDE, 0)
        hm.Reset(hm)
        addon.inCombat = True
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 100, 3)
        self.assertEqual(heals(lua), [("SPELL_PERIODIC_HEAL", "Player-2", RIPTIDE, False)])

    def test_a_cast_in_flight_when_the_fight_starts_lands_in_it(self):
        # Blackfathom Deeps 2026-11-13 and every run since: the heal read "unattributed", the cast row named the player
        lua, addon, hm = start(PARTY)
        addon.inCombat = False
        hm.OnCastSent(hm, HW, "Bob", 0)
        lua.execute("STUB.time = 1")
        hm.Reset(hm)                                                   # the pull, 1 s into the cast
        addon.inCombat = True
        hm.OnCastSucceeded(hm, HW, 2.5)
        hm.OnUnitCombat(hm, "party1", "HEAL", "", 300, 2.5)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-2", HW, False)])
        self.assertEqual(hm.SentTarget(hm, HW), "Bob")

    def test_a_cast_that_ended_before_the_pull_does_not_take_the_next_casts_end(self):
        lua, addon, hm = start(PARTY)
        addon.inCombat = False
        hm.OnCastSent(hm, HW, "Bob", 0)
        hm.OnCastSucceeded(hm, HW, 2.5)                                # landed out of combat: nothing to wait for
        lua.execute("STUB.time = 3")
        hm.Reset(hm)
        addon.inCombat = True
        hm.OnCastSent(hm, HW, "Cat", 3)
        hm.OnCastSucceeded(hm, HW, 5.5)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 300, 5.5)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-3", HW, False)])

    def test_a_cast_sent_long_before_the_pull_that_never_ended_is_forgotten(self):
        lua, addon, hm = start(PARTY)
        addon.inCombat = False
        hm.OnCastSent(hm, HW, "Bob", 0)                                # no end and no failure ever came
        lua.execute("STUB.time = 100")
        hm.Reset(hm)
        addon.inCombat = True
        hm.OnCastSent(hm, HW, "Cat", 100)
        hm.OnCastSucceeded(hm, HW, 102.5)
        hm.OnUnitCombat(hm, "party2", "HEAL", "", 300, 102.5)
        self.assertEqual(heals(lua), [("SPELL_HEAL", "Player-3", HW, False)])

    def test_unattributed_heal_reported_in_discovery_mode(self):
        lua, addon, hm = start()
        lua.execute('MSGS = {}; function HSW_TEST_ADDON:Msg(s) table.insert(MSGS, tostring(s)) end; HSW_TEST_ADDON.discoverSpells = true')
        hm.OnUnitCombat(hm, "player", "HEAL", "", 777, 1)
        self.assertEqual(len(list(lua.globals().MSGS.keys())), 1)
        self.assertIn("Me", lua.globals().MSGS[1])
        self.assertTrue(addon.hsw.db["global"].discoverLog[1].endswith("unattributed heal on Me."))   # saved too: A14 reads it from the file
