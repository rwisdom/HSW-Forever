# Healer Stat Weights (Forever)

Live healer stat weights for **World of Warcraft Forever**, computed from your own casts and the
client's built-in damage meter. Shows the relative value of Healing (always 1.00), 1% Crit,
Haste, Intellect, Spirit and MP5 for the current fight, the last few fights and three running totals,
and exports a Pawn string.

Supported specs: Holy Paladin, Restoration Shaman, Restoration Druid, Holy Priest, Discipline Priest.

Note: Restoration Druid, Holy Priest and Discipline Priest have had less in-game testing than the
other two specs. Their stat weights may move by more than ±5% in later versions as more in-game
information and testing is gathered.

## What it does

- Prices every fight from your own casts and the healing you did, using Forever's spell
  coefficients and your talents (Illumination, Water Shield, Divine Aegis, Mental Quickness,
  Spiritual Guidance and the rest).
- Values mana stats at the healing-per-mana of your filler spells over that fight, inside and
  outside the five-second rule, after the mana your talents and set bonuses give back.
- Keeps the current fight, your last few fights and three running totals: Total, Boss Total
  (encounters) and Trash Total (dungeon and raid trash).
- Saves fights to a history tab with weights, talents and trinkets, and archives the totals there
  when you clear segments.
- One-click Pawn export named after the segment you are looking at.
- Optional per-fight log of every cast and heal as CSV, for anyone who wants to check the numbers.

## Installation

Download the release zip and extract it into your WoW Forever `Interface/AddOns/` folder. The zip
contains a single `HealerStatWeights` folder, so after extraction the addon lives at
`{WoW_Directory}/Interface/AddOns/HealerStatWeights/` with `HealerStatWeights.toc` directly inside it.
Restart the client or `/reload` and enable the addon on the character screen if it is not already.

## Quick Start

**TL;DR:** Turn on dungeon tracking (`/hsw`, tick **Dungeons**; it is on by default), complete the
dungeon, then click **Clear**. Your stat weights for the run are saved to the **History** tab.

The buttons along the top of the window are icons. Hover one to see its name.

### Get stat weights from a dungeon run

1. Enter the dungeon on a supported spec. The window appears on its own.
2. If the totals already hold fights from earlier in the session, click **Clear** before the first
   pull so they cover this run only.
3. Heal as normal. Each pull is priced a second or two after combat ends and added to the totals.
4. Click **Segment** and choose what to look at: **Total** (the whole run), **Boss Total** (bosses
   only), **Trash Total** (trash only), or a single recent fight.

Healing is always 1.00 and every other stat is valued against it.

### Add the three totals to the history log

1. Once the dungeon is complete and you are out of combat, click **Clear** and confirm. Clearing
   mid-run saves the totals as they stand and starts them again from zero, so wait until the last
   fight is done.
2. Each total that has healing is saved as "Total (N fights)", "Boss Total (N fights)" and "Trash
   Total (N fights)", then the window resets for the next run.
3. Type `/hsw` and open the **History** tab to find them next to the individual fights.

The totals do not survive a logout or `/reload`, so clear before you leave.

### Export a Pawn string

1. From the window, pick a segment with **Segment** and click **Export**. From history, type
   `/hsw`, open the **History** tab, select an entry and click **Pawn >>**.
2. A box opens with the string, which is also printed to chat. Click in the box, press Ctrl+A, then
   Ctrl+C.
3. In Pawn (`/pawn`), open the Scale tab, click Import and paste. The scale is named after the
   segment, for example "Boss Total (4 fights)".

Export from the window before you clear, or from history afterwards: clearing empties the window's
totals.

Weights fit the gear you wore and the fights you healed. After a big upgrade, run the content again
and export a fresh string. Pawn adds up stats only, so it does not score set bonuses or item procs:
weigh those yourself.

## Where it runs

By default the addon tracks dungeons and raids, and that is where it works best: pulls have clear
starts and ends, and the damage meter records a full segment for each one. Tick Battlegrounds or
"Always Enabled" on the Options tab (`/hsw`) to add PvP or the open world. Outside enabled content
the window is hidden and pulls are not tracked, so an open-world test needs "Always Enabled" or the
window's start/end button. A fight started with that button is priced like any other, but it must
contain combat: the damage meter opens no session for heals cast between pulls or at a dummy.

In a raid only boss encounters reach the history log; trash still feeds the Trash Total.

## The window

The segment dropdown holds Total (every fight since login or the last clear), Boss Total (boss
encounters and window-button segments), Trash Total (other fights inside dungeons and raids;
open-world pulls feed the Total only), the current fight, and the last few fights. Fights are named
after your hostile target. Inside a dungeon the client hides hostile names, so a trash pull is named
after the mob the damage meter recorded for it once the pull is priced; a pull the meter has nothing
for stays "Trash".

In the options and history window (`/hsw`), with "Log Casts and Heals per Segment" on (off by
default: the rows live in the saved variables and a raid night can add megabytes), each logged
segment's page has a "Casts and Heals" box with a CSV of every cast (a shaman's Water Shield recasts
among them), every attributed heal (no amount: the client hides them) and one total row per spell
(time, spell, target, amount, crit, mana) the weights were built from; click in it, Ctrl+A, Ctrl+C
to copy.

For a Resto Shaman a logged segment's page lists the talents taken, one row each: points, what a
point was worth and what the talent was worth in that fight, with a totals row. Values are in points
of +Healing, the scale of the stat weights above them: a talent at 62 did what 62 +Healing on gear
would have done in that fight. `~` marks an estimate (Improved Healing Wave, Riptide, Mana Tide
Totem, Totemic Focus, Totem of Sustaining); a dash marks a talent that heals nothing. Below the
talents five healing totems are priced, each as if it had been worn in that fight, with the worn one
marked: Tidal Totem, Totem of Sustaining, Totem of Urgency, Totem of Tides and Polished Driftwood
Icon. For every spec the trinkets worn are valued by their stats at the fight's weights; use and
proc effects are not counted. Other specs see their talents as a row of icons.

## Commands

`/hsw` opens the options and history window. `/hsw show`, `/hsw hide`, `/hsw lock`, `/hsw unlock`
control the window. `/hsw spec` prints the detected spec, `/hsw stats` the character values in use,
`/hsw regen` the Spirit-regen rate (0.25 mana/s per Spirit under 50 Spirit, 0.125 from 50, gear MP5
taken out), `/hsw mana` the last changes to the mana count (each cast, return, potion and full-bar
reset); the last 5,000 are also kept in the saved variables (`manaLog` in `HealerStatWeights.lua`).
`/hsw discover on` narrates fight boundaries and pricing to chat and reports unknown healing spells,
unattributed heals and fights the meter recorded no healing for; it also writes what three trial
reads answer (your buffs asked for by spell id on each aura change, a totem's slot on each totem
change, the target of each healing cast as `UnitSpellTargetName` names it), and starts with one line
naming the addon's version and your character's race, class, level and spec. `/hsw start` opens a
test segment anywhere and prints every heal it allocates; `/hsw end` closes it. `/hsw debug` dumps
the current segment's counters.

Bug reports and unknown-spell reports (what `/hsw discover on` prints) are welcome on the
[issues page](https://github.com/rwisdom/HSW-Forever/issues). To help with the checks that can only
be made in game, by sending a logged run, see
[Helping with in-game checks](https://github.com/rwisdom/HSW-Forever/blob/main/CONTRIBUTING.md).

## How weights are computed

Every effective (non-overheal) heal is decomposed into "how much of this heal did one point of each
stat produce" using the spell's Forever coefficient. Mana stats (Intellect mana pool, Spirit regen
inside and outside the five-second rule, MP5) are valued at the healing-per-mana of your filler spells
over the fight, net of the mana Illumination, Water Shield, Litany of Light and the Earthfury set
return. Crit includes that returned mana and Divine Aegis absorbs, and so does the crit Intellect
gives. A talent that raises Intellect by a percentage (Divine Intellect, Mental Strength, Heart of
the Wild, Ancestral Knowledge) raises all of Intellect's value by it.

The Intellect mana pool counts for the share of the pool a fight emptied. The client hides current
mana, so the addon keeps its own count of how far the bar is below full: the cost of every cast
raises it (heals, shocks, totems); returned mana, mana potions and runes at their tooltip average,
Spirit regen, gear MP5, a drink between pulls and a mana buff such as Blessing of Wisdom lower it,
never past a full bar. The count runs
between fights too, so a pull started on half a bar starts there. A fight's share is how far the
count rose over the fight, divided by maximum mana and kept between 0 and 1. A short pull that
barely touches the pool gives Intellect little; a total adds the shares of its fights.

Spirit regen and MP5 are not scaled that way: they are credited for the whole fight, as if every
point of mana they gave became another filler heal. Read them as what the stat is worth when mana is
the limit. In a fight you end with mana to spare they read too high. The fight's length does not
move them; how often you heal does: the fewer heals a minute, the higher they read.

Crit is shown and exported per 1% of crit chance, as item tooltips word it ("Improves your chance to
get a critical strike by 1.0%"); Pawn counts each percent on a tooltip as one point, so the exported
scale prices such an item correctly. Underneath, 1% is 14 crit rating, one rating for melee and
spells (measured at level 27); the addon works in percent throughout and never uses the rating.

Conversions Forever does not expose through the API: Intellect per 1%
spell crit from a per-class table keyed by level (foreverdb.net values at 30 and 60, interpolated
between them) with an override on the Options tab.

Haste is shown and exported per 1% of haste, the way item tooltips word it ("Increases your attack
speed and casting speed by 1%"); Pawn counts each percent as one point of `HasteRating`. No haste
item has been checked in game yet. The weight is the healing gained from shorter cast times and a
shorter global cooldown (haste divides both: 15% haste takes the global cooldown from 1.5 to 1.3
sec), on the assumption that the time saved goes into more casts; those casts cost mana, so a
healer who runs out of mana gets less from haste than the weight says. Retail's second haste
weight, for heal-over-time effects that tick faster, is not shown: whether Forever's haste speeds
up ticks has not been checked in game.

This is a port of Bastas' retail HealerStatWeights (v1.9.1). Spell and talent data come from the
talentsforever.com export of the Forever client (build 1.60.1.70755 with the server hotfixes through
4 Dec 2026 and Blizzard's development notes of 12 Dec 2026); numbers can lag live tuning.

## How it works on Forever, and what that means

The Forever client does not let addons read the combat log, and every heal amount an addon can see
is a secret value. HealerStatWeights watches your own casts (`UNIT_SPELLCAST_SENT` / `_SUCCEEDED`)
and the heals that land on units (`UNIT_COMBAT`: the unit and the crit flag) and matches the two: a
direct heal to your cast on that target, HoT ticks to the HoT you put on them, Healing Stream Totem to
any heal nothing else explains while it is down. That gives hit and crit counts per spell. The amounts
come from Blizzard's built-in damage meter: when the fight ends and the client releases the numbers
(a second or two after combat), the addon reads your effective healing per spell for the sessions the
meter opened during the fight and prices each spell once from its total, crit-normalised by the counts.

Consequences and known limits:

- Weights appear a moment after the fight ends; during the fight the current segment shows zeros.
- Overheal is not recorded by the client and is not counted, which is what the weights are meant to
  measure. A fight of pure overheal prices to nothing and does not reach history.
- The meter gives per-spell totals only, no per-target split. Rules that depend on the target (Oath
  of Light, Renewed Hope, Boundless Light) use the target the spell hit most often that fight.
- The client does not say which spell a heal came from. A heal that lands on your target while your
  cast is still in flight is not that cast's: it counts as a tick of yours that was due, as your
  Healing Stream Totem's, or as nobody's. A heal from another healer that lands in the quarter second
  before your cast ends, or between its end and your own heal, can still be counted as one of your
  hits. The total is still yours alone; the stray count only shifts the crit normalisation slightly.
- A rank you have outlevelled takes less from Healing than its tooltip coefficient says. The addon
  uses the full coefficient while you are at most 17 levels past the level the rank is learned at,
  then less on a straight line over the next 20 levels, down to 9% of it. This is a fit to 29
  coefficients measured on a shaman at levels 42, 53 and 60 (Healing Wave, Lesser Healing Wave,
  Chain Heal), applied to every class's ranked spells; no other class has been measured yet.
  Healing Stream Totem and Riptide are left out: their low ranks kept their whole coefficient
  (at levels 53 and 60). No other HoT has been measured, and those are priced by the fit.
- Power Word: Shield is credited at cast with its expected size (Classic coefficient); Illumination
  and Water Shield mana is credited on each crit. Water Shield has three globes (four with an item
  that adds one, read off the buff out of combat): a direct heal's crit spends
  one as it lands (a tick's crit takes none, seen in game with Riptide), and globes spent by hits
  on you or by other spells' crits are credited from the
  buff's charges when buffs can be read (out of combat and as a fight ends). Crit is valued for
  the mana the fight's heal crits were returned, not for a return on every crit: a crit that finds
  no globe left, or lands less than 3.6 seconds after the last crit that took one (the wait between
  globes, timed in game), returns nothing. That mana is scaled once more by the share of the
  fight's direct crits that found a globe, since one more crit also empties the
  shield sooner; with the shield recast whenever it is below three globes the share stays near one.
- Spirit's share of regen while casting comes from the client's two regen rates after whatever is
  flat in them is taken out (gear MP5, a drink, a buff such as Might of Stormwind): the flat part
  is what the base rate holds above what Spirit alone gives, min(Spirit / 4, 6.25 + Spirit / 8),
  measured on a paladin and a shaman. On another class, `/hsw stats` unbuffed should read
  `flat 0.00/s`; if it does not, the formula is off for that class and Spirit reads low.
- In combat the client hides Healing, crit chance and buffs: the last out-of-combat reading is used,
  Inner Focus and Water Shield are tracked from your own casts, Clearcasting procs are not seen.
- Not yet measured or attributed: the Prayer of Mending coefficient, the
  Holy Binding self-heal, Bloom heals on HoT expiry, Riptide tick timing, Holy Power's exact reading.
- Rarely the meter opens no session for a fight; the addon then has nothing to price and says so under
  `/hsw discover on`.
- The mana count cannot read the real bar, so an error can last several pulls. The one check it
  has: the client stops sending mana changes when the bar is full, and after a few seconds of that
  the count is set to full. A mana buff counts when it was on you out of combat
  and its text reads "N mana every M sec" (Blessing of Wisdom); one cast on you mid-fight is seen
  only after the fight. Mana Spring Totem counts at its tooltip rate while its buff is on you: read
  out of combat, and in a fight from your own water totem casts, so a totem killed or left behind
  mid-fight is seen only after it. Your own Mana Tide Totem counts from the cast, at its tooltip
  figure spread over its 12 seconds. The client reports no mana gained, so the count does not see
  another shaman's Mana Tide, another player's Innervate, dying or levelling up: with those
  Intellect reads high, by at most one full pool a fight. After a `/reload` the bar is taken as full. Mana
  potions, runes and drinks count at their tooltip figures, not at what they actually restored.
