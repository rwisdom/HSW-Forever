import unittest
from harness import load

FILES = ["Classes/Compat.lua", "Classes/Util.lua", "Parsers/Talents_Generated.lua"]


def talents(cls, tabs):
    """tabs: list of (tabName, [(talentName, rank), ...])"""
    lua_tabs = []
    for name, ts in tabs:
        items = ", ".join(f'{{name="{n}", rank={r}, max=5}}' for n, r in ts)
        lua_tabs.append(f'{{name="{name}", talents={{{items}}}}}')
    return f'STUB.class = "{cls}"; STUB.talents = {{{", ".join(lua_tabs)}}}'


class SpecDetection(unittest.TestCase):
    def spec(self, setup):
        _, addon = load(FILES, setup=setup)
        return addon.GetSpecId(addon)

    def test_priest_disc_and_holy(self):
        self.assertEqual(self.spec(talents("PRIEST", [("Discipline", [("Meditation", 3)]), ("Holy", [("Spiritual Guidance", 1)])])), 256)
        self.assertEqual(self.spec(talents("PRIEST", [("Discipline", [("Meditation", 1)]), ("Holy", [("Spiritual Guidance", 5)])])), 257)

    def test_druid_shaman_paladin(self):
        self.assertEqual(self.spec(talents("DRUID", [("Balance", []), ("Feral Combat", []), ("Restoration", [("Reflection", 3)])])), 105)
        self.assertEqual(self.spec(talents("SHAMAN", [("Elemental", []), ("Enhancement", []), ("Restoration", [("Mindfulness", 1)])])), 264)
        self.assertEqual(self.spec(talents("PALADIN", [("Holy", [("Illumination", 5)]), ("Protection", []), ("Retribution", [])])), 65)

    def test_unsupported(self):
        self.assertIsNone(self.spec(talents("WARRIOR", [("Arms", [("Deflection", 5)])])))
        self.assertIsNone(self.spec(talents("DRUID", [("Balance", [("Starlight Wrath", 5)]), ("Feral Combat", []), ("Restoration", [])])))

    def test_no_points_falls_back_to_healing_spec(self):
        # under level 10, or right after a talent reset: no points anywhere, assume the healing spec
        self.assertEqual(self.spec(talents("SHAMAN", [("Elemental", []), ("Enhancement", []), ("Restoration", [])])), 264)
        self.assertEqual(self.spec(talents("PALADIN", [("Holy", []), ("Protection", []), ("Retribution", [])])), 65)
        self.assertEqual(self.spec(talents("DRUID", [("Balance", []), ("Feral Combat", []), ("Restoration", [])])), 105)
        self.assertEqual(self.spec(talents("PRIEST", [("Discipline", []), ("Holy", [])])), 257)
        self.assertIsNone(self.spec(talents("WARRIOR", [("Arms", []), ("Fury", []), ("Protection", [])])))


class TalentCache(unittest.TestCase):
    def test_rank_lookup_and_snapshot(self):
        lua, addon = load(FILES, setup=talents("PALADIN", [("Holy", [("Illumination", 5), ("Holy Power", 0)]), ("Protection", [("Toughness", 2)])]))
        self.assertEqual(addon.GetTalentRank(addon, "Illumination"), 5)  # first lookup builds the cache
        lua.execute("STUB.talents[1].talents[1].rank = 4")
        self.assertEqual(addon.GetTalentRank(addon, "Illumination"), 5)  # cached until a talent event rebuilds it
        addon.Util.RebuildTalentCache()
        self.assertEqual(addon.GetTalentRank(addon, "Illumination"), 4)
        self.assertEqual(addon.GetTalentRank(addon, "Toughness"), 2)
        self.assertEqual(addon.GetTalentRank(addon, "Holy Power"), 0)
        self.assertEqual(addon.GetTalentRank(addon, "Nope"), 0)
        snap = addon.Util.GetTalentSnapshot()
        self.assertEqual([(snap[i].name, snap[i].rank) for i in range(1, len(snap) + 1)], [("Illumination", 4), ("Toughness", 2)])
        self.assertEqual(snap[1].icon, "icon_Illumination")
        lua.execute("STUB.talents[1].talents[1].rank = 1")
        addon.Util.RebuildTalentCache()
        self.assertEqual(snap[1].rank, 4)   # a history entry keeps the snapshot it was given

    def test_snapshot_rows_carry_the_max_rank(self):
        lua, addon = load(FILES, setup='STUB.class = "PALADIN"; STUB.talents = { {name="Holy", talents={ {name="Illumination", rank=5, max=5}, {name="Divine Favor", rank=1, max=1} }} }')
        snap = addon.Util.GetTalentSnapshot()
        self.assertEqual([(snap[i].name, snap[i].rank, snap[i].max) for i in (1, 2)], [("Illumination", 5, 5), ("Divine Favor", 1, 1)])

    def test_cache_waits_for_trait_data(self):
        # early in login C_ClassTalents has no active config yet: ranks read 0 and the cache is retried on the next lookup
        setup = talents("PALADIN", [("Holy", [("Illumination", 5)])]) + "; C_ClassTalents.GetActiveConfigID = function() return nil end"
        lua, addon = load(FILES, setup=setup)
        self.assertEqual(addon.GetTalentRank(addon, "Illumination"), 0)
        self.assertIsNone(addon.GetSpecId(addon))
        lua.execute("C_ClassTalents.GetActiveConfigID = function() return 1 end")
        self.assertEqual(addon.GetTalentRank(addon, "Illumination"), 5)
        self.assertEqual(addon.GetSpecId(addon), 65)
