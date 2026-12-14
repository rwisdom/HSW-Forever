local name, addon = ...;
local hsw = LibStub("AceAddon-3.0"):NewAddon("HealerStatWeights", "AceConsole-3.0", "AceEvent-3.0");
local lsmlists = AceGUIWidgetLSMlists;

local SCHEMA = 3; -- bump when history entries change shape; older entries are wiped on load (2 -> 3 is converted: OnInitialize)

--[[----------------------------------------------------------------------------
	Defaults
------------------------------------------------------------------------------]]
local function Color(r, g, b, a)
	return { r = r, g = g, b = b, a = a or 1 };
end
local hswOptionsFrame;

local defaults = {
	global = {
		schema = 0,
		excludeRaidHealingCooldowns = false,
		logEvents = false,
		fontSize = 12,
		frameWidth = 192,
		enabledInDungeons = true,
		enabledInRaids = true,
		enabledInBattlegrounds = false,
		frameLocked = false,
		maxSegments = 10,
		back = 0,
		front = 0,
		historySize = 200,
		alwaysShow = false,
		neverShow = false,
		alwaysEnabled = false,
		fontColor = Color(1, 1, 1, 1),
		fontStr = false,
		history = {},
		intPerCritOverride = { PALADIN = 0, PRIEST = 0, SHAMAN = 0, DRUID = 0 },
		manaLog = {},
		discoverLog = {}, -- what discover mode said, with the time (addon:Discover)
	},
};

local historySelected = 0;

--[[----------------------------------------------------------------------------
	Labels
------------------------------------------------------------------------------]]
local SegmentLabels = { -- history entry field -> label (OptionsBuilder:AddKVPair)
	Heal     = "Healing",
	HealPct  = "Healing\nPer 1% HPS",
	Crt      = "Crit",
	CrtPct   = "Crit\nPer 1% HPS",
	Hst      = "Haste",
	HstPct   = "Haste\nPer 1% HPS",
	Int      = "Intellect",
	IntPct   = "Intellect\nPer 1% HPS",
	Spi      = "Spirit",
	SpiPct   = "Spirit\nPer 1% HPS",
	Mp5      = "MP5",
	Mp5Pct   = "MP5\nPer 1% HPS",
};

local spec_labels = {
	[105] = "Restoration Druid",
	[264] = "Restoration Shaman",
	[257] = "Holy Priest",
	[65]  = "Holy Paladin",
	[256] = "Discipline Priest",
};

-- No GetSpecializationInfoByID on Classic-family clients: static icons.
local spec_icons = {
	[105] = "Interface\\Icons\\Spell_Nature_HealingTouch",
	[264] = "Interface\\Icons\\Spell_Nature_MagicImmunity",
	[257] = "Interface\\Icons\\Spell_Holy_GreaterHeal",
	[65]  = "Interface\\Icons\\Spell_Holy_HolyBolt",
	[256] = "Interface\\Icons\\Spell_Holy_WordFortitude",
};

-- Spec slot in Pawn's Classic class/spec list (verify on Forever, Task 17).
addon.PawnSpecIndex = { [65] = 1, [256] = 1, [257] = 2, [264] = 3, [105] = 3 };

--[[----------------------------------------------------------------------------
	Options
------------------------------------------------------------------------------]]
local options = {
	name = "Healer Stat Weights (Forever)",
	handler = hsw,
	childGroups = "tab",
	type = "group",
	args = {
		optionsTab = {
			name = "Options",
			type = "group",
			order = 1,
			args = {
				headerSettings = {
					name = "Calculation Settings",
					desc = "These settings control which calculations are performed.",
					type = "header",
					order = 1,
				},
				excludeBigCDs = {
					name = "Exclude Raid Healing Cooldowns",
					desc = "When checked, excludes Tranquility, Lay on Hands, Divine Grace, Desperate Prayer and Contingency Plan. Not retroactive: set it before combat.",
					type = "toggle",
					order = 2,
					width = "full",
					get = function(info) return hsw.db.global.excludeRaidHealingCooldowns end,
					set = function(info, val) hsw.db.global.excludeRaidHealingCooldowns = val end,
				},
				logEvents = {
					name = "Log Casts and Heals per Segment",
					desc = "Keeps a row for every cast and attributed heal of each logged segment and shows them as CSV on its history page. Memory intensive: a raid night can add megabytes to the saved variables. Off by default; off hides the section, rows already stored are kept.",
					type = "toggle",
					order = 3,
					width = "full",
					get = function(info) return hsw.db.global.logEvents end,
					set = function(info, val) hsw.db.global.logEvents = val; addon.History:MarkDirty(); end,
				},
				headerUI = {
					name = "UI Settings",
					desc = "These settings affect the UI of the addon.",
					type = "header",
					order = 8,
				},
				neverShowFrame = {
					name = "Never Show Stats Frame",
					type = "toggle",
					desc = "Hides the stats panel. Enabled content still gets logged to the history tab.",
					order = 9.1,
					width = "full",
					get = function(info) return hsw.db.global.neverShow end,
					set = function(info, val)
						if val then hsw.db.global.alwaysShow = false end
						hsw.db.global.neverShow = val;
						addon:AdjustVisibility();
					end,
				},
				showFrame = {
					name = "Always Show Stats Frame",
					type = "toggle",
					desc = "Always show the display panel, regardless of content. By default it only shows in enabled content.",
					order = 9.2,
					width = "full",
					disabled = function(info) return hsw.db.global.neverShow end,
					get = function(info) return hsw.db.global.alwaysShow end,
					set = function(info, val) hsw.db.global.alwaysShow = val; addon:AdjustVisibility(); end,
				},
				frameLocked = {
					name = "Lock Frame",
					desc = "Disable moving the stat weights frame by clicking & dragging.",
					type = "toggle",
					order = 10,
					width = "full",
					disabled = function(info) return hsw.db.global.neverShow end,
					get = function(info) return hsw.db.global.frameLocked end,
					set = function(info, val)
						hsw.db.global.frameLocked = val;
						if val then addon:Lock() else addon:Unlock() end
					end,
				},
				fontSize = {
					name = "Font Size",
					desc = "Adjust the font size of the stat weights frame.",
					type = "range",
					order = 11,
					min = 8, max = 18, step = 1,
					get = function(info) return hsw.db.global.fontSize end,
					set = function(info, val) hsw.db.global.fontSize = val; addon:AdjustFontSizes(); end,
				},
				frameWidth = {
					name = "Frame Width",
					desc = "Adjust the width of the stat weights frame.",
					type = "range",
					order = 12,
					min = 128, max = 256, step = 1,
					get = function(info) return hsw.db.global.frameWidth end,
					set = function(info, val) hsw.db.global.frameWidth = val; addon:AdjustWidth(val); end,
				},
				resetPosition = {
					name = "Reset Position",
					desc = "Reset the frame's position to the center of the screen.",
					type = "execute",
					order = 13,
					func = function() addon:ResetFramePosition() end,
				},
				fontStr = {
					type = "select",
					name = "Font Type",
					dialogControl = "LSM30_Font",
					order = 14,
					values = lsmlists.font,
					get = function(info) return hsw.db.global.fontStr end,
					set = function(info, val) hsw.db.global.fontStr = val; addon:AdjustFonts(); end,
				},
				fontColor = {
					name = "Font Color",
					type = "color",
					order = 15,
					get = function(info) local c = hsw.db.global.fontColor; return c.r, c.g, c.b, c.a end,
					set = function(info, r, g, b, a) hsw.db.global.fontColor = Color(r, g, b, a); addon:AdjustFontColor(); end,
				},
				headerContent = {
					name = "Content",
					desc = "Which content to calculate stat weights in.",
					type = "header",
					order = 20,
				},
				enabledAlways = {
					name = "Always Enabled",
					desc = "Run the addon in ANY content (open world, dummies). Instanced PvE gives the most useful numbers.",
					type = "toggle",
					order = 21,
					width = "full",
					get = function(info) return hsw.db.global.alwaysEnabled end,
					set = function(info, val) hsw.db.global.alwaysEnabled = val; addon:AdjustVisibility(); end,
				},
				enabledInDungeons = {
					name = "Dungeons",
					type = "toggle",
					order = 22,
					width = "full",
					disabled = function(info) return hsw.db.global.alwaysEnabled end,
					get = function(info) return hsw.db.global.enabledInDungeons end,
					set = function(info, val) hsw.db.global.enabledInDungeons = val; addon:AdjustVisibility(); end,
				},
				enabledInRaids = {
					name = "Raids",
					type = "toggle",
					order = 23,
					width = "full",
					disabled = function(info) return hsw.db.global.alwaysEnabled end,
					get = function(info) return hsw.db.global.enabledInRaids end,
					set = function(info, val) hsw.db.global.enabledInRaids = val; addon:AdjustVisibility(); end,
				},
				enabledInBattlegrounds = {
					name = "Battlegrounds",
					type = "toggle",
					order = 24,
					width = "full",
					disabled = function(info) return hsw.db.global.alwaysEnabled end,
					get = function(info) return hsw.db.global.enabledInBattlegrounds end,
					set = function(info, val) hsw.db.global.enabledInBattlegrounds = val; addon:AdjustVisibility(); end,
				},
				headerCalibration = {
					name = "Calibration",
					desc = "A conversion factor that Forever does not expose through the API.",
					type = "header",
					order = 30,
				},
				intPerCrit = {
					name = "Intellect per 1% spell crit for your class (0 = built-in table)",
					desc = "Built-in values are foreverdb.net numbers keyed by level (level 60: Paladin 59.9, Priest 59.5, Shaman 59.2, Druid 59.9; about half that at 30), interpolated for your level. Applies to new heals.",
					type = "input",
					order = 31,
					width = "full",
					get = function(info) local _, class = UnitClass("player"); return tostring(hsw.db.global.intPerCritOverride[class] or 0) end,
					set = function(info, val)
						local _, class = UnitClass("player");
						hsw.db.global.intPerCritOverride[class] = tonumber(val) or 0;
						addon:SetupConversionFactors();
						addon:UpdateDisplayStats();
					end,
				},
			},
		},
		historyTab = {
			name = "History",
			desc = "Your most recent logged segments.",
			type = "group",
			order = 2,
			width = 2,
			args = {},
		},
	},
};

local BlizOptionsTable = {
	name = "Healer Stat Weights (Forever)",
	type = "group",
	args = {
		btn = {
			name = "/hsw",
			type = "execute",
			width = 1.0,
			func = function()
				hsw:OpenOptions();
				if InterfaceOptionsFrame_Show then InterfaceOptionsFrame_Show() end
			end,
		},
	},
};

--[[----------------------------------------------------------------------------
	History tab: one page per logged segment
------------------------------------------------------------------------------]]
function addon:BuildOptionsTableForHistorySegment(i)
	local h = self.History:Get(i);
	if not h then return nil end

	local OptionsBuilder = addon.OptionsBuilder.Create(h);

	local dateTimeStr = h.DateTime and ("|cFFCCCCCC" .. h.DateTime .. "|r ") or "";
	OptionsBuilder:AddText(dateTimeStr, 2.5);
	OptionsBuilder:AddHeaderButton("Pawn >>", "Export as Pawn String", function()
		historySelected = i;
		addon:CreatePawnStringFromHistory();
	end);
	OptionsBuilder:AddNewLine();

	local segmentName = h.Segment .. " (" .. h.Duration .. ")";
	local icon = spec_icons[h.SpecID];
	if icon then
		segmentName = "|T" .. icon .. ":24|t " .. segmentName;
	end
	OptionsBuilder:AddHeaderRow(segmentName);
	OptionsBuilder:AddNewLine();

	-- the weights first: the talent, relic and trinket values under them are on their scale
	OptionsBuilder:AddDivider("Stat Weights");
	OptionsBuilder:AddKVPair("Heal");
	OptionsBuilder:AddKVPair("Crt");
	OptionsBuilder:AddNewLine();
	OptionsBuilder:AddNewLine();
	OptionsBuilder:AddKVPair("Hst");
	OptionsBuilder:AddKVPair("Int");
	OptionsBuilder:AddNewLine();
	OptionsBuilder:AddNewLine();
	OptionsBuilder:AddKVPair("Spi");
	OptionsBuilder:AddKVPair("Mp5");
	OptionsBuilder:AddNewLine();
	OptionsBuilder:AddNewLine();

	local function gearStr(gearTbl, iconSize)
		if not gearTbl then return nil end
		local s = gearTbl.icon and ("|T" .. tostring(gearTbl.icon) .. ":" .. (iconSize or 16) .. "|t ") or "";
		return s .. (gearTbl.ilvl or "") .. " " .. (gearTbl.link or "");
	end

	-- a value in points of Healing (Classes/TalentValues.lua): "~" marks an estimate, a dash no value
	local function valueStr(value, rough)
		if not value then return "-" end
		return (rough and "~" or "") .. string.format("%.2f", value);
	end
	local function head(text) return "|cFFFFF569" .. text .. "|r" end
	local W_NAME, W_PTS, W_EACH, W_TOTAL = 1.5, 0.4, 0.6, 0.5; -- 3.0 in all, the width of the page's other rows
	local W_ITEM = W_NAME + W_PTS + W_EACH;

	OptionsBuilder:AddDivider("Gear & Talents");
	OptionsBuilder:AddNewLine();
	if h.TalentsPriced then
		-- one row per talent taken: what a point and what the talent was worth in this fight
		OptionsBuilder:AddRow({ { head("Talent"), W_NAME }, { head("Pts"), W_PTS }, { head("Healing per point"), W_EACH }, { head("Total"), W_TOTAL } });
		local points, total, rough = 0, 0, false;
		for _, talent in ipairs(h.Talents) do
			local label = (talent.icon and ("|T" .. tostring(talent.icon) .. ":12|t ") or "") .. talent.name;
			local pts = talent.max and (talent.rank .. "/" .. talent.max) or tostring(talent.rank);
			OptionsBuilder:AddRow({ { label, W_NAME }, { pts, W_PTS },
				{ valueStr(talent.value and talent.value / talent.rank, talent.rough), W_EACH },
				{ valueStr(talent.value, talent.rough), W_TOTAL } });
			points = points + talent.rank;
			total = total + (talent.value or 0);
			rough = rough or (talent.value ~= nil and talent.rough == true);
		end
		OptionsBuilder:AddRow({ { "Total", W_NAME }, { tostring(points), W_PTS }, { "", W_EACH }, { valueStr(total, rough), W_TOTAL } });
	else
		-- Talents: { {name=, icon=, rank=}, ... } from Segment:SnapshotTalentsAndEquipment, as a strip of icons
		local str = "";
		for _, talent in ipairs(h.Talents or {}) do
			if type(talent) == "table" and talent.icon then
				str = str .. "|T" .. tostring(talent.icon) .. ":24|t" .. tostring(talent.rank or "") .. " ";
			end
		end
		OptionsBuilder:AddHeaderRow(str);
	end

	if h.Relics then
		OptionsBuilder:AddNewLine();
		OptionsBuilder:AddRow({ { head("Relic (each as if worn)"), W_ITEM }, { "", W_TOTAL } });
		for _, relic in ipairs(h.Relics) do
			local label = (relic.icon and ("|T" .. tostring(relic.icon) .. ":12|t ") or "") .. relic.name;
			if relic.worn then label = "|cFF40FF40" .. label .. " (worn)|r" end
			OptionsBuilder:AddRow({ { label, W_ITEM }, { valueStr(relic.value, relic.rough), W_TOTAL } });
		end
	end

	local trinketHead = false;
	for _, slot in ipairs({ "Slot13", "Slot14" }) do
		local item = h[slot];
		local s = gearStr(item, item and item.stats and 12); -- a table row's icon is smaller than the old line's
		if s and item.stats then
			if not trinketHead then
				trinketHead = true;
				OptionsBuilder:AddNewLine();
				OptionsBuilder:AddRow({ { head("Trinkets (stats only)"), W_ITEM }, { "", W_TOTAL } });
			end
			OptionsBuilder:AddRow({ { s, W_ITEM }, { valueStr(item.value, item.rough), W_TOTAL } });
		elseif s then -- an entry from before trinkets were priced
			OptionsBuilder:AddNewLine();
			OptionsBuilder:AddHeaderRow(s);
			OptionsBuilder:AddNewLine();
		end
	end
	OptionsBuilder:AddNewLine();

	if h.HealPct and h.HealPct > 0 then
		local pctOptions = { Type = "integer" };
		OptionsBuilder:AddDivider("Stat Points Per 1% HPS");
		OptionsBuilder:AddKVPair("HealPct", pctOptions);
		OptionsBuilder:AddKVPair("CrtPct"); -- percent of crit, not points: decimals matter
		OptionsBuilder:AddNewLine();
		OptionsBuilder:AddNewLine();
		OptionsBuilder:AddKVPair("HstPct", pctOptions);
		OptionsBuilder:AddKVPair("IntPct", pctOptions);
		OptionsBuilder:AddNewLine();
		OptionsBuilder:AddNewLine();
		OptionsBuilder:AddKVPair("SpiPct", pctOptions);
		OptionsBuilder:AddKVPair("Mp5Pct", pctOptions);
		OptionsBuilder:AddNewLine();
		OptionsBuilder:AddNewLine();
	end

	if self.hsw.db.global.logEvents then
		OptionsBuilder:AddDivider("Casts and Heals");
		OptionsBuilder:AddExport("Every cast and attributed heal of this segment, CSV (click in the box, Ctrl+A, Ctrl+C)",
			function() return addon:EventsCSV(h) end);
		OptionsBuilder:AddNewLine();
	end

	if self.SpecInfo[h.SpecID] then
		OptionsBuilder:AddDivider("Notes");
		local specInfoOptions = { Width = 2.75, Type = "string" };
		for _, v in ipairs(self.SpecInfo[h.SpecID]) do
			OptionsBuilder:AddKVPairRaw(v.key, v.value, specInfoOptions);
			OptionsBuilder:AddNewLine();
			OptionsBuilder:AddNewLine();
		end
	end

	return OptionsBuilder:GetOptions();
end

local function TryBuildHistoryList()
	if not addon.History:GetDirty() then return false end
	local historyArgs = {};
	local tbl = addon:GetHistoricalSegmentsList();
	for i, v in pairs(tbl) do
		local t = addon:BuildOptionsTableForHistorySegment(i);
		if t then
			historyArgs["ctrl" .. i] = { name = v, order = i + 1, type = "group", args = t };
		end
	end
	if next(historyArgs) == nil then
		historyArgs.empty = { name = "No logged segments yet.", type = "description", order = 1 };
	end
	addon.History:ClearDirty();
	return {
		clearHistory = {
			name = "Clear history",
			desc = "Delete every logged segment. Live segments are not touched.",
			type = "execute",
			order = 0,
			confirm = true,
			confirmText = "Delete all logged segments?",
			func = function() addon.History:Clear() end, -- the dialog refetches this table afterwards
		},
		HistorySelection = { name = "Logged Encounters", type = "group", order = 1, args = historyArgs },
	};
end

local function BuildOptionsTable(uiTypes, uiName, appName)
	local historyList = TryBuildHistoryList();
	if historyList then
		options.args.historyTab.args = historyList;
	end
	return options;
end

--[[----------------------------------------------------------------------------
	Chat commands
------------------------------------------------------------------------------]]
function addon:PrintRegen()
	local spirit = self.ply_spi or 0;
	self:Msg(string.format("Spirit %s: %.3f mana/s per Spirit (%s %d Spirit). Gear MP5 %s taken out. Casting share now: %.0f%%.",
		tostring(spirit), self.RegenPerSpirit or 0, spirit < self.RegenKnee and "under" or "from", self.RegenKnee,
		tostring(self.ply_mp5 or 0), (self.ply_castpct or 0) * 100));
end

function addon:PrintPlayerStats()
	self:Msg(string.format("sp=%s crt=%.4f hst=%.4f int=%s spi=%s maxmana=%s",
		tostring(self.ply_sp), self.ply_crt or 0, self.ply_hst or 0, tostring(self.ply_int), tostring(self.ply_spi), tostring(self.ply_maxmana)));
	self:Msg(string.format("regen base=%.2f cast=%.2f castpct=%.2f (flat %.2f/s taken out, gear mp5 %s of it) intmult=%.3f spiritmult=%.3f",
		self.ply_regen_base or 0, self.ply_regen_cast or 0, self.ply_castpct or 0, self.ply_flat or 0, tostring(self.ply_mp5 or 0), self.ply_intmult or 1, self.ply_spiritmult or 1));
	self:Msg(string.format("IntPerCrit=%s RegenPerSpirit=%.4f",
		tostring(self.IntPerCrit), self.RegenPerSpirit or 0));
	-- the estimate of mana below a full bar, to hold against the real bar in game
	local deficit = self.ManaDeficit:Advance(); -- first: a Mana Tide that has run out is gone after it
	local tide = self.ManaDeficit.tide;
	self:Msg(string.format("mana deficit=%.0f drink=%.1f/s buffs=%.1f/s", deficit, self.ManaDeficit.drinkRate,
		self.ManaDeficit:UnseenBuffRate() + self.ManaDeficit.spring + (tide and tide.rate or 0))); -- Mana Spring and a running Mana Tide among the buffs
	self.ManaDeficit:Mark("stats"); -- a line in the `/hsw mana` log, to match it to a screenshot of this print
end

function hsw:ChatCommand(input)
	input = (input or ""):trim();
	if input == "" then
		if not hswOptionsFrame then self:OpenOptions() end
		return;
	end
	local cmd, arg = string.match(string.lower(input), "^(%S+)%s*(.*)$");
	if cmd == "show" then
		addon:Show();
	elseif cmd == "hide" then
		addon:Hide();
	elseif cmd == "lock" then
		addon:Lock();
	elseif cmd == "unlock" then
		addon:Unlock();
	elseif cmd == "debug" then
		local seg = addon.SegmentManager:Get(addon.currentSegment);
		if seg then seg:Debug() end
	elseif cmd == "start" then
		HSW_ENABLE_FOR_TESTING = true;
		addon:Show();
		addon:StartFight("test", true);
	elseif cmd == "end" then
		addon.testingSegment = addon.inCombat and addon.SegmentManager:Get(0) or nil;
		addon:EndFight(); -- clears the flag itself once the test segment is priced
		if not addon.testingSegment then HSW_ENABLE_FOR_TESTING = nil end
	elseif cmd == "spec" then
		local specId = addon:GetSpecId();
		local label;
		if specId then
			label = "id " .. specId .. " (" .. tostring(spec_labels[specId]) .. ")";
		elseif addon.Util.ClassHasHealingSpec() then
			label = "none (talent data not loaded yet)";
		else
			label = "none (this class has no healing spec)";
		end
		addon:Msg("Spec: " .. label .. ", supported: " .. tostring(addon.StatParser:IsCurrentSpecSupported()));
	elseif cmd == "stats" then
		addon:PrintPlayerStats();
	elseif cmd == "regen" then
		addon:PrintRegen();
	elseif cmd == "mana" then
		-- the last changes to the estimated mana deficit, oldest first: to find which event the count got wrong
		for _, line in ipairs(addon.ManaDeficit:Lines()) do addon:Msg(line) end
	elseif cmd == "discover" then
		addon.discoverSpells = (arg == "on");
		addon:Msg("Unknown-spell discovery " .. (addon.discoverSpells and "on" or "off") .. ".");
		-- the build and the character, for a saved log that someone else reads: nothing else in the file says them
		local specId = addon:GetSpecId();
		addon:Discover(string.format("discover on: version %s, %s %s, level %s, spec %s.",
			tostring(addon.Compat.GetAddOnMetadata("HealerStatWeights", "Version")), tostring((UnitRace("player"))),
			tostring((UnitClass("player"))), tostring(UnitLevel("player")),
			specId and (specId .. " (" .. tostring(spec_labels[specId]) .. ")") or "none"));
	else
		addon:Msg("/hsw [show|hide|lock|unlock|start|end|debug|spec|stats|regen|mana|discover on|off]");
	end
end

--[[----------------------------------------------------------------------------
	History - store/retrieve historical segments
------------------------------------------------------------------------------]]
addon.History = addon.Queue.CreateHistoryQueue();

-- Stat weights of a segment relative to +Healing = 1: crit, haste (HPCT), Int, Spirit, MP5.
-- Int and Spirit add the live mana-based terms to the per-heal buckets.
-- Crit is per 1% of crit chance: Forever's tooltips word every crit item as a percent (14 rating
-- underneath) and Pawn counts each percent as one point.
function addon:GetStatsForSegment(segment)
	if not segment or not segment.t or segment.t.heal == 0 then
		return 1, 0, 0, 0, 0, 0;
	end
	local t = segment.t;
	return 1,
		t.crit / t.heal,
		segment:GetHasteHPCT() / t.heal,
		(t.int + segment:GetIntManaValue()) / t.heal,
		(t.spirit + segment:GetSpiritRegenValue()) / t.heal,
		segment:GetMP5() / t.heal;
end

function addon:AddHistoricalSegment(segment)
	if not segment or not segment.t or segment.t.heal == 0 then return end -- nothing healed
	if self:InRaidInstance() and not segment.bossFight then return end -- raid trash

	local h = {};
	local duration = segment:GetDuration() or 0;
	local m = math.floor(duration / 60);
	local s = math.floor(duration - m * 60);
	local specId = self:GetSpecId();

	h.tab = segment.bossFight and "" or "    ";
	h.Segment = segment.id;
	h.Duration = m .. ":" .. (s < 10 and "0" or "") .. s;
	h.Class = spec_labels[specId] or "Unknown";
	h.ClassName = UnitClass("player");
	h.SpecID = specId;
	h.Heal, h.Crt, h.Hst, h.Int, h.Spi, h.Mp5 = self:GetStatsForSegment(segment);
	h.DateTime = segment.startTimeStamp;
	-- the sheet's +Healing and spell crit chance (a fraction, as `/hsw stats` prints them) as the entry is
	-- made: what a fight was priced with, kept so the weights can be held against the rows later
	h.SheetSp, h.SheetCrt = self.ply_sp, self.ply_crt;
	h.Slot13 = segment.gear and segment.gear[13] or nil;
	h.Slot14 = segment.gear and segment.gear[14] or nil;
	h.Slot18 = segment.gear and segment.gear[18] or nil; -- the relic

	-- stat points needed for +1% of this segment's healing
	local onePercent = segment.totalHealing / 100.0;
	local function perOnePercent(bucket)
		return bucket and bucket > 0 and onePercent / bucket or 0.0;
	end
	h.HealPct = perOnePercent(segment.t.heal);
	h.CrtPct  = perOnePercent(segment.t.crit);
	h.HstPct  = perOnePercent(segment:GetHasteHPCT());
	h.IntPct  = perOnePercent(segment.t.int + segment:GetIntManaValue());
	h.SpiPct  = perOnePercent(segment.t.spirit + segment:GetSpiritRegenValue());
	h.Mp5Pct  = perOnePercent(segment:GetMP5());

	h.Talents = segment.talentsSnapshot and segment.selectedTalents or {};
	-- what the talents, the spec's relics and the trinkets' stats were worth, in points of +Healing (Classes/TalentValues.lua)
	h.TalentsPriced = self.TalentValues:PriceTalents(segment, specId, h.Talents) or nil;
	h.Relics = self.TalentValues:PriceRelics(segment, specId, h.Slot18);
	for _, slot in ipairs({ "Slot13", "Slot14" }) do
		local item = h[slot];
		if item and item.stats then
			item.value = self.TalentValues.Trinket(item.stats, h);
			item.rough = item.use; -- the use effect is not in the value
		end
	end
	h.Events = segment.events;
	h.IsTotal = segment.isTotal or nil; -- an archived Total (ClearAllSegments): its rows live in the fights' entries

	self.History:Enqueue(h);
end

-- The casts and heals a history entry was built from, as CSV with a header row.
function addon:EventsCSV(h)
	if h.IsTotal then return "The Total keeps no rows of its own: each fight's casts and heals are in that fight's entry." end
	if not h.Events or #h.Events == 0 then return "No casts or heals were recorded for this segment." end
	return self.EventsHeader .. "\n" .. table.concat(h.Events, "\n");
end

--[[----------------------------------------------------------------------------
	Pawn export from the history tab
------------------------------------------------------------------------------]]
function addon:GetPawnStringFromHistory(i)
	local h = addon.History:Get(i or historySelected);
	if not h then return "" end
	local specIndex = addon.PawnSpecIndex[h.SpecID or 0] or 1;
	return self:GetPawnStringRaw(h.Segment, h.ClassName or h.Class, specIndex, h.Heal, h.Crt, h.Hst, h.Int, h.Spi, h.Mp5);
end

function addon:CreatePawnStringFromHistory()
	StaticPopup_Show(addon.PawnHistoryDialogName);
end

function addon:GetHistoricalSegmentsList()
	local t = {};
	for i = 0, addon.History:Size() - 1 do
		local h = addon.History:Get(i);
		if h then
			local segment_name = h.tab or "";
			local icon = spec_icons[h.SpecID];
			if icon then
				segment_name = segment_name .. " |T" .. icon .. ":18|t ";
			end
			t[i] = segment_name .. h.Segment .. " " .. h.Duration;
		end
	end
	return t;
end

--[[----------------------------------------------------------------------------
	Open Options
------------------------------------------------------------------------------]]
function hsw:OpenOptions()
	local AceGUI = LibStub("AceGUI-3.0");
	local hsw_frame = AceGUI:Create("Frame");
	hswOptionsFrame = hsw_frame;
	hsw_frame:SetTitle("Healer Stat Weights (Forever)");

	local version = addon.Compat.GetAddOnMetadata("HealerStatWeights", "Version");
	hsw_frame:SetStatusText("version " .. (version or "???"));

	hsw_frame:SetWidth(900);
	hsw_frame:SetHeight(640);
	hsw_frame:EnableResize(false);
	hsw_frame:SetLayout("Flow");
	hsw_frame:SetCallback("OnClose", function(w)
		AceGUI:Release(w);
		hswOptionsFrame = nil;
	end);
	hsw_frame:Show();

	local container = AceGUI:Create("SimpleGroup");
	container:SetFullHeight(true);
	container:SetFullWidth(true);
	LibStub("AceConfigDialog-3.0"):Open("HealerStatWeights", container);
	hsw_frame:AddChild(container);
end

--[[----------------------------------------------------------------------------
	Addon Initialized
------------------------------------------------------------------------------]]
function hsw:OnInitialize()
	self.db = LibStub("AceDB-3.0"):New("HSW_DB", defaults);

	-- Schema 2 entries hold crit per rating point, 14 to the percent; it is per 1% of crit since schema 3.
	if self.db.global.schema == 2 then
		for _, h in pairs(self.db.global.history) do
			if h.Crt then h.Crt = h.Crt * 14 end
			if h.CrtPct then h.CrtPct = h.CrtPct / 14 end
		end
		self.db.global.schema = SCHEMA;
	end
	-- History entries from the retail build (Int/Vrs/Mst/Lee keys) cannot be shown: wipe once.
	if self.db.global.schema ~= SCHEMA then
		wipe(self.db.global.history);
		self.db.global.front = 0;
		self.db.global.back = 0;
		self.db.global.schema = SCHEMA;
	end
	addon.ManaDeficit:SaveTo(self.db.global.manaLog);

	LibStub("AceConfigRegistry-3.0"):RegisterOptionsTable("HealerStatWeights", BuildOptionsTable, true);
	LibStub("AceConfigRegistry-3.0"):RegisterOptionsTable("HSW_Bliz", BlizOptionsTable);
	local optionsFrame, categoryID = LibStub("AceConfigDialog-3.0"):AddToBlizOptions("HSW_Bliz", "Healer Stat Weights (Forever)");
	optionsFrame.settingsCategoryID = categoryID; -- Settings.OpenToCategory wants the id, not the frame (Compat.OpenOptionsCategory)
	self.optionsFrame = optionsFrame;
	self:RegisterChatCommand("hsw", "ChatCommand");
end

addon.SegmentLabels = SegmentLabels;
addon.hsw = hsw;
