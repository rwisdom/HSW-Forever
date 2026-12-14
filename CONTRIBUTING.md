# Helping with in-game checks

Healer Stat Weights rests on a lot of things that can only be confirmed in the game: how a talent
really behaves, which spell id a heal is reported under, what the client hides in combat. Nearly all
of the testing so far was done by one Restoration Shaman in dungeons. Runs from Holy Paladins,
Priests, Restoration Druids and anyone who raids are what is missing most.

## Send a dungeon or raid run

The addon can keep a log of a run in its saved file. That file alone answers many open questions:
where fights started and ended, which fights could not be priced, heals reported under a spell id
the addon does not know, and what the client answers to a few trial reads.

Before the first pull:

1. Type `/hsw`, open the Options tab and tick **Log Casts and Heals per Segment**. It is off by
   default and stays on once ticked.
2. Type `/hsw discover on`. This is not remembered: type it again after every login and every
   `/reload`. It prints a good deal to chat while it is on.

Then play the run as you normally would.

After the run:

3. Log out or `/reload`. The file is only written then.
4. Find `WTF\Account\<your account>\SavedVariables\HealerStatWeights.lua` in your game folder.
5. Zip it and attach it to a new issue on the
   [issues page](https://github.com/rwisdom/HSW-Forever/issues). GitHub does not accept a `.lua`
   file as it is.

In the issue, please say:

- Which dungeon or raid it was.
- Who in the group had a pet, and who else was healing.
- The clock time of anything odd: a wipe, a group member levelling up, a fight whose numbers
  looked wrong.
- On version 1.8.1 or older, also your addon version (shown at the bottom of the `/hsw` window)
  and your character's class, race and level. Later versions write these to the log themselves.

**Names in the file.** The log holds your character's name and the names of the people and pets you
grouped with. An attachment on a public issue can be read by anyone.

## What happens with it

Each file is read against the open questions, and the answers go into the next version's spell
data and formulas. If your run settles something, the issue will say what.
