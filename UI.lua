local _, ns = ...

local MAX_BUILDS, ROW_HEIGHT = 8, 48
local DIFFICULTIES = { { "mythic", "Mythic" }, { "heroic", "Heroic" }, { "normal", "Normal" } }
local STALE_DAYS = 4
local window

---------------------------------------------------------------------------
-- What is selected
---------------------------------------------------------------------------

-- Source keys look like "mythic:3470": the difficulty, and the boss or "all".
local function SplitKey(source)
	return source.key:match("^(%a+):(%w+)$")
end

-- { { id =, name = }, ... } of every boss that has data on some difficulty.
local function GetBosses()
	local data, bosses, seen = ns.GetSpecData(), {}, {}
	for _, source in ipairs(data and data.sources or {}) do
		local _, id = SplitKey(source)
		if not seen[id] then
			seen[id] = true
			bosses[#bosses + 1] = { id = id, name = source.name }
		end
	end
	return bosses
end

local function CurrentSource()
	return ns.GetSource(BloomTalentsDB.difficulty .. ":" .. BloomTalentsDB.boss)
end

local function GetDifficultyName()
	for _, difficulty in ipairs(DIFFICULTIES) do
		if difficulty[1] == BloomTalentsDB.difficulty then return difficulty[2] end
	end
end

local function GetBossName()
	for _, boss in ipairs(GetBosses()) do
		if boss.id == BloomTalentsDB.boss then return boss.name end
	end
	return "All bosses"
end

---------------------------------------------------------------------------
-- Import
---------------------------------------------------------------------------

-- What Talent Loadout Ex needs to know about the build at this place of a source.
local function DescribeBuild(source, rank)
	local build = ns.GetBuild(source, rank)
	return {
		key = source.key .. "#" .. rank,
		name = ("%s: %s #%d"):format(source.group, source.name, rank),
		code = build.code,
		atlas = build.heroAtlas,
	}
end

local function Report(names, reason, verb)
	if not names then
		ns.Print("|cffff5555" .. reason .. "|r")
	elseif #names == 1 then
		ns.Print(verb .. " |cff00ccff" .. names[1] .. "|r")
	else
		ns.Print(("%s %d builds."):format(verb, #names))
	end
end

-- The most used build of every boss on the selected difficulty.
local function ImportAll()
	local builds = {}
	for _, source in ipairs(ns.GetSpecData().sources) do
		local difficulty, id = SplitKey(source)
		if difficulty == BloomTalentsDB.difficulty and id ~= "all" and ns.GetBuild(source, 1) then
			builds[#builds + 1] = DescribeBuild(source, 1)
		end
	end
	local names, reason = ns.TLE.Import(builds)
	Report(names, reason, "Saved in Talent Loadout Ex:")
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function AddButton(parent, label, width, onClick, tooltip)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(label)
	button:SetScript("OnClick", onClick)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(tooltip, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	return button
end

local function CreateRow(rank)
	local row = CreateFrame("Frame", nil, window)
	row:SetSize(536, ROW_HEIGHT - 4)
	row:SetPoint("TOPLEFT", 12, -66 - (rank - 1) * ROW_HEIGHT)
	local background = row:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints()
	background:SetColorTexture(1, 1, 1, 0.05)

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(38, 38)
	row.icon:SetPoint("LEFT", 4, 0)
	local function AddText(font, x, y)
		local text = row:CreateFontString(nil, "OVERLAY", font)
		text:SetPoint("LEFT", x, y)
		return text
	end
	row.hero = AddText("GameFontHighlight", 52, 9)
	row.share = AddText("GameFontDisable", 52, -9)
	row.title = AddText("GameFontHighlight", 210, 9)
	row.status = AddText("GameFontDisable", 210, -9)

	row.apply = AddButton(row, "Apply", 70, function()
		local names, reason = ns.TLE.Apply(DescribeBuild(row.source, rank))
		Report(names, reason, "Applying")
	end, "Save this build in Talent Loadout Ex and switch to it now.")
	row.apply:SetPoint("RIGHT", -6, 0)
	row.import = AddButton(row, "Import", 70, function()
		local names, reason = ns.TLE.Import({ DescribeBuild(row.source, rank) })
		Report(names, reason, "Saved in Talent Loadout Ex:")
	end, "Only save this build in Talent Loadout Ex. Your talents do not change.")
	row.import:SetPoint("RIGHT", row.apply, "LEFT", -4, 0)
	return row
end

local function CreateDropdown(width, option, getChoices)
	local dropdown = CreateFrame("DropdownButton", nil, window, "WowStyle1DropdownTemplate")
	dropdown:SetWidth(width)
	dropdown:SetupMenu(function(_, root)
		for _, choice in ipairs(getChoices()) do
			root:CreateRadio(choice.name, function(id)
				return BloomTalentsDB[option] == id
			end, function(id)
				BloomTalentsDB[option] = id
				ns.Refresh()
			end, choice.id)
		end
	end)
	return dropdown
end

local function CreateWindow()
	window = CreateFrame("Frame", "BloomTalentsFrame", UIParent, "ButtonFrameTemplate")
	ButtonFrameTemplate_HidePortrait(window)
	ButtonFrameTemplate_HideButtonBar(window)
	window.Inset:Hide()
	window:SetTitle("Warcraft Logs Top 100 Builds")
	window:SetSize(560, 66 + MAX_BUILDS * ROW_HEIGHT + 40)
	window:SetPoint("CENTER")
	window:SetFrameStrata("DIALOG")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", window.StopMovingOrSizing)
	window:SetScript("OnShow", function() ns.Refresh() end)
	window:Hide()
	table.insert(UISpecialFrames, "BloomTalentsFrame") -- close with Escape

	window.boss = CreateDropdown(260, "boss", GetBosses)
	window.boss:SetPoint("TOPLEFT", 12, -32)
	window.difficulty = CreateDropdown(130, "difficulty", function()
		local choices = {}
		for index, difficulty in ipairs(DIFFICULTIES) do
			choices[index] = { id = difficulty[1], name = difficulty[2] }
		end
		return choices
	end)
	window.difficulty:SetPoint("LEFT", window.boss, "RIGHT", 6, 0)

	window.rows = {}
	for rank = 1, MAX_BUILDS do window.rows[rank] = CreateRow(rank) end

	window.all = AddButton(window, "", 230, ImportAll,
		"Save the most used build of every boss on this difficulty in Talent Loadout Ex. "
		.. "Builds you imported before are updated.")
	window.all:SetPoint("BOTTOMLEFT", 12, 10)
	window.footer = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	window.footer:SetPoint("BOTTOMRIGHT", -14, 15)
	window.message = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	window.message:SetPoint("CENTER")
	window.message:SetWidth(460)
end

local function RefreshRow(row, source, rank)
	local info = source and source.builds[rank]
	row:SetShown(info ~= nil)
	if not info then return end

	row.source = source
	local build, hasTLE = ns.GetBuild(source, rank), ns.TLE.IsAvailable()
	if build and build.heroAtlas then
		row.icon:SetAtlas(build.heroAtlas)
	else
		row.icon:SetTexture(134400)
	end
	row.hero:SetText(build and build.heroName or "Unknown")
	row.share:SetFormattedText("%.0f%% (%d of %d)", info[2] / source.sample * 100, info[2], source.sample)
	row.title:SetText("Build #" .. rank)
	local differences = ns.CountDifferences(source, rank)
	if not differences then
		row.status:SetText("|cffff5555Outdated|r")
	elseif differences == 0 then
		row.status:SetText("|cff33ff55Your talents now|r")
	else
		row.status:SetFormattedText("%d talent%s differ%s from yours", differences,
			differences == 1 and "" or "s", differences == 1 and "s" or "")
	end
	row.import:SetEnabled(hasTLE and build ~= nil)
	row.apply:SetEnabled(hasTLE and build ~= nil and not InCombatLockdown())
end

function ns.Refresh()
	if not window or not window:IsShown() then return end
	local data, source = ns.GetSpecData(), CurrentSource()
	for rank, row in ipairs(window.rows) do RefreshRow(row, source, rank) end

	local difficulty = GetDifficultyName()
	window.boss:OverrideText(GetBossName())
	window.difficulty:OverrideText(difficulty)
	window.boss:SetEnabled(data ~= nil)
	window.difficulty:SetEnabled(data ~= nil)
	window.all:SetText(("Import #1 for every %s boss"):format(difficulty))
	window.all:SetEnabled(source ~= nil and ns.TLE.IsAvailable())

	if not data then
		window.message:SetText(ns.GetNoDataText())
	elseif not source then
		window.message:SetText(("No data for %s on %s yet."):format(GetBossName(), difficulty))
	else
		window.message:SetText("")
	end

	local footer = ""
	if not ns.TLE.IsAvailable() then
		footer = "|cffff5555Talent Loadout Ex is not loaded|r"
	elseif data then
		local days = math.max(0, math.floor((GetServerTime() - data.updated) / 86400))
		footer = days == 0 and "Updated today" or ("Updated %d day%s ago"):format(days, days == 1 and "" or "s")
		if days >= STALE_DAYS then footer = "|cffffd900" .. footer .. ". " .. ns.UPDATE_HINT .. "|r" end
	end
	window.footer:SetText(footer)
end

-- Many talent events can come at once, so refresh once for all of them.
local isPending = false
function ns.RequestRefresh()
	if isPending or not window or not window:IsShown() then return end
	isPending = true
	C_Timer.After(0.2, function()
		isPending = false
		ns.Refresh()
	end)
end

function ns.Toggle()
	if not window then CreateWindow() end
	window:SetShown(not window:IsShown())
end

-- For the game's addon menu.
function BloomTalents_Toggle()
	ns.Toggle()
end

---------------------------------------------------------------------------
-- Button on the talent window
---------------------------------------------------------------------------

local openButton

function ns.AttachToTalentFrame()
	local talentsFrame = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if openButton or not talentsFrame then return end
	openButton = AddButton(talentsFrame, "WCL Top 100 Builds", 150, function() ns.Toggle() end,
		"Most used builds of the Warcraft Logs top 100, for every raid boss.")
	-- The same grey look as the button of Raider.IO.
	for _, texture in ipairs({ openButton.Left, openButton.Middle, openButton.Right }) do
		texture:SetDesaturated(true)
	end
	openButton:GetFontString():SetTextColor(1, 1, 1)

	-- Above the loadout dropdown, next to the button of Raider.IO if that is there.
	-- Raider.IO can make its button after this one, so look each time.
	local function Place()
		local raiderIO = _G["RaiderIO_TalentBuildsTalentFrameShortcut"]
		local dropdown = talentsFrame.LoadSystem and talentsFrame.LoadSystem.Dropdown
		openButton:ClearAllPoints()
		if raiderIO and raiderIO:IsShown() then
			openButton:SetPoint("LEFT", raiderIO, "RIGHT", 6, 0)
		elseif dropdown then
			openButton:SetPoint("BOTTOMLEFT", dropdown, "TOPLEFT", 0, 16)
		else
			openButton:SetPoint("BOTTOMLEFT", talentsFrame, "BOTTOMLEFT", 60, 90)
		end
		openButton:SetFrameLevel(talentsFrame:GetFrameLevel() + 100)
	end
	talentsFrame:HookScript("OnShow", function() C_Timer.After(0, Place) end)
	Place()
end

function ns.OnLoad()
	if C_AddOns.IsAddOnLoaded("Blizzard_PlayerSpells") then ns.AttachToTalentFrame() end
end

SLASH_BLOOMTALENTS1 = "/bloom"
SLASH_BLOOMTALENTS2 = "/bloomtalents"
SlashCmdList.BLOOMTALENTS = ns.Toggle
