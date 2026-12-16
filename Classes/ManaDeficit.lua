local name, addon = ...;

--[[----------------------------------------------------------------------------
	ManaDeficit - mana below a full bar, estimated. Current mana is a secret value
	on Forever (probe 2026-11-10), so the addon walks the bar itself: a cast raises
	the deficit; regen, crit returns, potions and drinks lower it; it stops at a
	full bar (0) and at an empty one (max mana). It runs in and out of combat, so a
	pull that starts below full starts with what the last one left. A fight's share
	of the mana pool is how far the deficit rose over the fight (addon:EndFight).
	Nothing ever corrects it against the real bar: another shaman's Mana Tide, an
	Innervate and the like are not seen, and the error lasts until the estimated bar
	is full again.
------------------------------------------------------------------------------]]
local ManaDeficit = { deficit = 0, drinkRate = 0, endedDrink = 0, buffs = {}, spring = 0, log = {}, events = 0 };

-- The last changes to the deficit, printed by `/hsw mana`: the time, what happened, the deficit
-- before and after, and how many mana events came since the line before. Regen is not noted; it
-- is the fall between one line and the next. `spentAt` is set on a spend until a mana event
-- beside it shows the bar moved: a cast counted at a cost it did not have stays flagged. Below a
-- full bar a regen event comes every 2 s, so most such casts go unflagged: no flag proves little.
-- `saved` holds the same entries in the saved variables (ManaDeficit:SaveTo), to read a whole run
-- from the file: there `spentAt` set means "no mana change seen".
local LOG_SIZE, SAVED_SIZE = 120, 5000;
local function push(log, entry, size)
	log[#log + 1] = entry;
	if #log > size then table.remove(log, 1) end
end
local function note(self, what, before, now, spentAt)
	local entry = {
		text = string.format("%s %s: %.0f -> %.0f [%d ev]", date("%H:%M:%S"), what, before, self.deficit, self.events),
		at = now or GetTime(), spentAt = spentAt,
	};
	self.events = 0;
	push(self.log, entry, LOG_SIZE);
	if self.saved then push(self.saved, entry, SAVED_SIZE) end
end

-- From here every line goes to `saved` too, kept over reloads and logins. A line with the date
-- opens the session: the count starts again from a full bar there.
function ManaDeficit:SaveTo(saved, now)
	self.saved = saved;
	note(self, "login " .. date("%Y-%m-%d"), self.deficit, now);
end

-- The log's lines, oldest first.
function ManaDeficit:Lines()
	local lines = {};
	for i, entry in ipairs(self.log) do
		lines[i] = entry.text .. (entry.spentAt and " (no mana change seen)" or "");
	end
	return lines;
end

-- A line of its own in the log (a `/hsw stats` print), to line it up with a screenshot.
function ManaDeficit:Mark(what, now)
	local deficit = self:Advance(now);
	note(self, what, deficit, now);
end

-- What the client's regen rates hold flat beyond gear MP5 (ply_flat, addon:UpdatePlayerStats).
local function flatInRates()
	return math.max(0, (addon.ply_flat or 0) - (addon.ply_mp5 or 0) / 5);
end

-- Mana per second of buffs that the client's regen rates hold: Might of Stormwind's 10 MP5 (seen
-- 2026-11-11). A drink is in the rates as well, but the count takes a drink from the buff's text,
-- and the two are not in step: the rates may not hold the drink yet when it starts, and still
-- hold it after a pull has ended it (2026-11-13). So the drink that is up, or the one that ended
-- and that the rates have not let go of, comes off whenever the rates are big enough to hold it.
function ManaDeficit:HeldBuffRate()
	local held = flatInRates();
	local drink = self.drinkRate > 0 and self.drinkRate or self.endedDrink;
	if drink > 0 and held >= drink - 0.05 then held = held - drink end
	return held;
end

-- The regen rates were asked for anew (`read`: they could be read). A drink the pull found the
-- player seated with (drinkByRates) ends once they no longer hold it: he stood up. Rates that
-- cannot be read say nothing of that, so it ends there. Once they no longer hold a drink that has
-- ended it is forgotten, and a flat part of that size later on is a buff.
function ManaDeficit:OnRates(read)
	if self.drinkByRates and self.drinkRate > 0 and (not read or flatInRates() < self.drinkRate - 0.05) then
		self:SetDrinkRate(0);
	end
	if self.endedDrink > 0 and flatInRates() < self.endedDrink - 0.05 then self.endedDrink = 0 end
end

-- Mana per second from lasting buffs that the client's regen rates do not hold. `buffs` lists what
-- each buff's text says, { rate =, expires =, tide = } (expires: the buff's own end, nil for none;
-- tide: a Mana Tide buff). Some
-- of them are in the rates already (Might of Stormwind); others are not (Blessing of Wisdom,
-- 2026-11-12). A buff counts as held by the rates when their buff part equals its rate, or equals
-- all of them together; a buff part that fits neither belongs to a buff whose text was not
-- understood.
function ManaDeficit:UnseenBuffRate()
	local held, total = self:HeldBuffRate(), 0;
	for _, buff in ipairs(self.buffs) do total = total + buff.rate end
	if math.abs(total - held) < 0.05 then return 0 end
	for _, buff in ipairs(self.buffs) do
		if math.abs(buff.rate - held) < 0.05 then return total - buff.rate end
	end
	return total;
end

-- Buffs whose own timer ended by `now` come off the list. Returns the mana they gave from `from`
-- to their end. Buffs cannot be read in a fight, so one seen before the pull is counted to its
-- own end and no further (another shaman's Mana Tide: 12 s, not the whole fight).
local function runOut(self, from, now)
	local mana, keep = 0, {};
	for _, buff in ipairs(self.buffs) do
		if buff.expires and buff.expires <= now then
			mana = mana + buff.rate * math.max(0, buff.expires - from);
		else
			keep[#keep + 1] = buff;
		end
	end
	self.buffs = keep;
	return mana;
end

-- A mana event of the player's (UNIT_POWER_UPDATE): only its time is kept. The client sends one
-- for every change of the bar, in and out of combat, and none while the bar is full (probe
-- 2026-11-12), which is the one sign of the real bar the addon gets.
function ManaDeficit:OnPower(now)
	self.lastPower = now;
	self.events = self.events + 1;
	-- a spend noted within the last second is shown to have moved the bar
	for i = #self.log, 1, -1 do
		local entry = self.log[i];
		if now - entry.at > 1 then break end
		entry.spentAt = nil;
	end
end

-- Seconds without a mana event that mean a full bar. While the bar fills, Spirit regen sends one
-- every 2.0 to 2.1 s, inside the five-second rule too, and Blessing of Wisdom one every 5 s; at a
-- full bar neither sends any (probe 2026-11-12). 6 is three regen ticks.
local FULL_AFTER = 6;

-- True when the bar must be full: no mana event for FULL_AFTER seconds, counted from the later of
-- the last one and the end of the five-second rule after the last spend (inside it some classes
-- regenerate nothing, so silence there proves nothing). Trusted only when the last spend's own
-- mana event arrived, in case the client withholds the event somewhere.
function ManaDeficit:IsFull(now)
	if not self.lastPower or not self.lastSpend or self.lastPower < self.lastSpend - 0.5 then return false end
	return now - math.max(self.lastPower, self.lastSpend + addon.FSR_SECONDS) >= FULL_AFTER;
end

-- Brings the deficit up to `now` and returns it: Spirit regen at the base rate outside the
-- five-second rule and at the casting share inside it; gear MP5, a drink, mana buffs and Mana
-- Spring throughout; the player's Mana Tide while it runs. A bar known to be full sets it to 0,
-- whatever the count says: that clears what the count could not see (another shaman's Mana Tide,
-- an Innervate, a level). The first call starts the clock from a full bar (login, /reload).
function ManaDeficit:Advance(now)
	now = now or GetTime();
	local dt = now - (self.last or now);
	if dt < 0 then return self.deficit end
	local ended = runOut(self, now - dt, now); -- before the rates below: what is left on the list ran the whole step
	if self:IsFull(now) then
		local before = self.deficit;
		if self.tide and now >= self.tide.expires then self.tide = nil end -- run out while the bar was full
		self.deficit, self.last = 0, now;
		if before > 0 then note(self, "full bar", before, now) end
		return 0;
	end
	local sinceSpend = self.last and self.lastSpend and self.last - self.lastSpend or math.huge;
	local inFSR = math.max(0, math.min(dt, addon.FSR_SECONDS - sinceSpend));
	local regen = (addon.ply_regen_base or 0) * (dt - inFSR + (addon.ply_castpct or 0) * inFSR)
		+ ((addon.ply_mp5 or 0) / 5 + self.drinkRate + self:HeldBuffRate() + self:UnseenBuffRate() + self.spring) * dt
		+ ended;
	local tide = self.tide; -- a Mana Tide Totem of the player's: its rate until it runs out (OnManaTide)
	if tide then
		regen = regen + tide.rate * math.max(0, math.min(now, tide.expires) - (now - dt));
		if now >= tide.expires then self.tide = nil end
	end
	self.deficit = math.max(0, self.deficit - regen);
	self.last = now;
	return self.deficit;
end

-- A cast that cost mana, in or out of combat: the five-second rule restarts. `what` names it in
-- the log.
function ManaDeficit:Spend(mana, now, what)
	now = now or GetTime();
	local before = self:Advance(now);
	local max = addon.ply_maxmana or 0;
	self.deficit = self.deficit + mana;
	if max > 0 and self.deficit > max then self.deficit = max end
	self.lastSpend = now;
	local paid = self.lastPower and now - self.lastPower <= 0.5; -- its mana event may come just before the cast event
	note(self, string.format("%s +%.0f", what or "spend", mana), before, now, not paid and now or nil);
end

-- Mana that came back at once: a crit return, a potion.
function ManaDeficit:Gain(mana, now, what)
	local before = self:Advance(now);
	self.deficit = math.max(0, self.deficit - mana);
	note(self, string.format("%s -%.0f", what or "gain", mana), before, now);
end

function ManaDeficit:SetDrinkRate(rate, now)
	self:Advance(now); -- the time so far ran at the old rate
	if rate == 0 and self.drinkRate > 0 then self.endedDrink = self.drinkRate end -- the client's rates may still hold it
	if rate ~= self.drinkRate then note(self, string.format("drink %.1f/s", rate), self.deficit, now) end
	self.drinkRate = rate;
end

-- Share of the mana pool a fight emptied, 0 to 1: how far the deficit rose from `from` to `to`.
function ManaDeficit.Share(from, to)
	local max = addon.ply_maxmana or 0;
	if max <= 0 then return 0 end
	return math.max(0, math.min(1, (to - from) / max));
end

-- Mana per second a buff restores, by its tooltip. Seen in game 2026-11-11: the Drink buff (432)
-- reads "Restores 835 mana over 24 sec.", its item (Melon Juice) "Restores 34 mana per second.";
-- both wordings are read. Some drinks restore a share of the bar instead,
-- "N% of your mana per second" (wording reported 2026-11-11, not seen): that one follows max mana.
-- A lasting buff reads "... restoring 18 mana every 5 seconds ..." (Blessing of Wisdom, 19850, seen
-- 2026-11-12). 0 for any other text. nil while the text cannot be read or is still empty; it is
-- asked again then, and kept per spell id once it reads.
local drinkRates, drinkShares, buffRates = {}, {}, {}; -- per spell id: a drink's mana per second and share of max mana per second, a lasting buff's mana per second
local function number(s) return s and tonumber((s:gsub(",", ""))) end
local function readText(spellID)
	if drinkRates[spellID] then return true end
	local text = addon.Compat.GetSpellDescription(spellID);
	if not text or text == "" then return false end
	local n, secs = text:match("([%d,%.]+) mana over (%d+) sec");
	local perSecond = text:match("([%d,%.]+) mana per second");
	if perSecond then n, secs = perSecond, 1 end
	n, secs = number(n), tonumber(secs);
	drinkRates[spellID] = n and secs > 0 and n / secs or 0;
	drinkShares[spellID] = (tonumber(text:match("([%d%.]+)%% of [%a ]*mana per second")) or 0) / 100;
	n, secs = text:match("([%d,%.]+) mana every (%d+) sec");
	n, secs = number(n), tonumber(secs);
	buffRates[spellID] = n and secs > 0 and n / secs or 0;
	return true;
end

-- A drink: it ends when the player stands up, which a pull need not make him do.
function ManaDeficit.DrinkRateOf(spellID)
	if not readText(spellID) then return nil end
	return drinkRates[spellID] + drinkShares[spellID] * (addon.ply_maxmana or 0);
end

-- A lasting buff: it stays through combat.
function ManaDeficit.BuffRateOf(spellID)
	if not readText(spellID) then return nil end
	return buffRates[spellID];
end

--[[----------------------------------------------------------------------------
	Mana Spring Totem. Seen in game 2026-11-21 (level 37 shaman, rank 2): the totem
	puts a buff named "Mana Spring" (10491) on the player whose text is empty, and its
	mana is not in the client's regen rates (`/hsw stats` read flat 0.00/s with the
	totem down and without it). The rate is read from the totem spell's own text,
	"...restores 6 mana every 2 seconds to group members within 30 yards."; a rank the
	player has not learned has no text. `spring` is that rate while the buff is up.
	The buff is read where buffs can be (ScanBuffs); in a fight the player's own water
	totem casts switch it (OnWaterTotem), and the next scan that reads sets it right.
	A totem killed or left behind mid-fight goes unseen until then.
	Restorative Totems (+5% a point) is not added: whether the text already holds it
	is not known.
------------------------------------------------------------------------------]]
local SpringRanks = { 10497, 10496, 10495, 5675 }; -- Mana Spring Totem, highest rank first
local TIDE_SECONDS = 12; -- how long a Mana Tide Totem stands (tooltip seen 2026-11-21)
local auraNames = {}; -- aura spell id -> its name ("" when it cannot be read)

local function auraName(id)
	if auraNames[id] == nil then
		auraNames[id] = addon.Compat.PlainString((addon.Compat.GetSpellInfo(id))) or "";
	end
	return auraNames[id];
end

-- A buff the count takes mana from: a drink, a lasting buff, or Mana Spring, whose text is empty.
function ManaDeficit.GivesMana(spellID)
	return (ManaDeficit.DrinkRateOf(spellID) or 0) > 0 or (ManaDeficit.BuffRateOf(spellID) or 0) > 0
		or auraName(spellID) == "Mana Spring";
end

-- Mana per second of the Mana Spring Totem rank the player last cast; with no cast seen (a
-- /reload, another shaman's totem) of the highest rank the client describes.
function ManaDeficit:SpringRate()
	local rate = self.springCast and ManaDeficit.BuffRateOf(self.springCast);
	if rate and rate > 0 then return rate end
	for _, id in ipairs(SpringRanks) do
		rate = ManaDeficit.BuffRateOf(id);
		if rate and rate > 0 then return rate end
	end
	return 0;
end

local function setSpring(self, rate, now)
	self:Advance(now); -- the time so far ran at the old rate
	if rate ~= self.spring then note(self, string.format("mana spring %.1f/s", rate), self.deficit, now) end
	self.spring = rate;
end

-- The player dropped a water totem: Mana Spring Totem (springID is its spell id) or another one
-- (nil), which takes its place, since only one water totem stands at a time.
function ManaDeficit:OnWaterTotem(springID, now)
	self:Advance(now); -- a Mana Tide still running gave its mana up to here
	self.tide = nil;
	if springID then self.springCast = springID end
	setSpring(self, springID and self:SpringRate() or 0, now);
end

-- The player dropped a Mana Tide Totem: `mana` to the player in all, counted evenly over its
-- `seconds` (it ticks every 3 s; the count is brought up to date at every cast and mana event, so
-- the steps would not show). The client sends no event for the mana a totem gives (seen in game
-- 2026-11-22, in and out of combat), so in a fight the cast is all there is to go on. Out of
-- combat its buff is read as well (ScanBuffs): once seen and then gone, the player has left the
-- totem's reach and the count stops.
function ManaDeficit:OnManaTide(mana, seconds, now)
	now = now or GetTime();
	self:Advance(now);
	self.tide = { rate = mana / seconds, expires = now + seconds };
	self.tideEnds = nil; -- its buff, when read, ends with it
	local others = {}; -- its buff read ahead of the cast (the aura event came first) is the cast's from here
	for _, buff in ipairs(self.buffs) do
		if not buff.tide then others[#others + 1] = buff end
	end
	self.buffs = others;
	note(self, string.format("mana tide %.0f over %d s", mana, seconds), self.deficit, now);
end

-- The player's buffs (UNIT_AURA, PLAYER_ENTERING_WORLD): the drink rate is the sum over the buffs
-- up, `buffs` the rates of the lasting ones, `spring` Mana Spring's. In combat the client refuses
-- aura reads and all stay what they were: a drink until the regen rates let go of it (OnRates), a
-- blessing as last seen (one cast or run out mid-fight is missed).
function ManaDeficit:ScanBuffs(now)
	now = now or GetTime();
	local drink, lasting, spring, tideUp = 0, {}, false, false;
	for i = 1, 40 do
		local _, expiration, _, id, blocked = addon.Compat.UnitAura("player", i);
		if blocked then return end
		if not id then break end
		drink = drink + (ManaDeficit.DrinkRateOf(id) or 0);
		local rate = ManaDeficit.BuffRateOf(id);
		if rate and rate > 0 then
			local expires = expiration and expiration > 0 and expiration or nil; -- 0: a buff with no timer
			local mine = false;
			local isTide = auraName(id) == "Mana Tide";
			if isTide then
				-- Mana Tide's buff reads "N mana every M seconds" and has no timer (16191, duration 0,
				-- seen in game 2026-11-22). Buffs cannot be read in a fight, so left as it is the
				-- buff would count until the fight's end. The player's own is counted from its cast
				-- (OnManaTide), not here as well. One with no cast behind it (another shaman's, the
				-- player's after a /reload) has the totem's 12 s from the scan that first saw it.
				-- A buff up a whole totem's time past the last one's end is another totem, not that
				-- one lingering (the last ran out in a fight, where no scan could see it go).
				if self.tideEnds and now >= self.tideEnds + TIDE_SECONDS then self.tideEnds = nil end
				tideUp = true;
				mine = self.tide ~= nil;
				self.tideEnds = self.tideEnds or (self.tide and self.tide.expires) or now + TIDE_SECONDS;
				expires = expires or self.tideEnds;
			end
			if not mine and not (expires and expires <= now) then
				lasting[#lasting + 1] = { rate = rate, expires = expires, tide = isTide };
			end
		end
		spring = spring or auraName(id) == "Mana Spring";
	end
	self.drinkByRates = nil; -- buffs read again: from here they say whether a drink is up
	self:SetDrinkRate(drink, now); -- the time so far ran at the old rates
	if not tideUp then
		-- readable, and no Mana Tide buff: one seen before is gone (the totem ran out, or the player
		-- left its reach), and the cast's count ends with it
		if self.tide and self.tide.seen then self.tide = nil end
		self.tideEnds = nil;
	elseif self.tide then
		self.tide.seen = true;
	end
	self.buffs = lasting;
	setSpring(self, spring and self:SpringRate() or 0, now);
end

addon.ManaDeficit = ManaDeficit;
