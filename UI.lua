local _, ns = ...

local MAX_BUILDS = 8
local BUILD_HEIGHT, TALENT_HEIGHT = 44, 24
local window, overlay
local overlayTexts = {}

local function CurrentSource()
	local _, specID = ns.GetSpecData()
	return specID and ns.GetSource(BloomTalentsDB.source[specID])
end
ns.GetCurrentSource = CurrentSource

local function PercentColor(percent)
	if percent >= 80 then return 0.2, 1, 0.3 end
	if percent >= 40 then return 1, 0.85, 0.1 end
	if percent > 0 then return 1, 0.45, 0.2 end
	return 0.55, 0.55, 0.55
end

local function SetIcon(texture, icon, isAtlas)
	texture:SetTexture(134400)
	texture:SetTexCoord(0, 1, 0, 1)
	if icon and isAtlas then
		texture:SetAtlas(icon)
	elseif icon then
		texture:SetTexture(icon)
		texture:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	end
end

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

---------------------------------------------------------------------------
-- Percentages on the game's talent tree
---------------------------------------------------------------------------

local function UpdateOverlay()
	for _, text in pairs(overlayTexts) do text:Hide() end
	local talentsFrame = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if not BloomTalentsDB.overlay or not talentsFrame or talentsFrame:IsInspecting() then return end
	local source, tree = CurrentSource(), ns.GetTree()
	local popularity = source and tree and ns.GetPopularity(source)
	if not popularity then return end

	for _, nodeID in ipairs(tree.nodeIDs) do
		local button = talentsFrame:GetTalentButtonByNodeID(nodeID)
		if button and button:IsShown() then
			local text = overlayTexts[button]
			if not text then
				local holder = CreateFrame("Frame", nil, button)
				holder:SetAllPoints()
				holder:SetFrameLevel(button:GetFrameLevel() + 20)
				text = holder:CreateFontString(nil, "OVERLAY")
				text:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
				text:SetPoint("BOTTOM", button, "TOP", 0, -7)
				overlayTexts[button] = text
			end
			local percent = popularity[nodeID] and popularity[nodeID].percent or 0
			text:SetFormattedText("%.0f%%", percent)
			text:SetTextColor(PercentColor(percent))
			text:Show()
		end
	end
end

function ns.AttachToTalentFrame()
	if overlay or not PlayerSpellsFrame or not PlayerSpellsFrame.TalentsFrame then return end
	local talentsFrame = PlayerSpellsFrame.TalentsFrame

	-- The game reuses talent buttons for other nodes, so redraw now and then
	-- while the talents are open.
	overlay = CreateFrame("Frame", nil, talentsFrame)
	local elapsed = 1
	overlay:SetScript("OnShow", function()
		elapsed = 1
		ns.RequestRefresh()
	end)
	overlay:SetScript("OnHide", ns.HideDockedSummary)
	overlay:SetScript("OnUpdate", function(_, seconds)
		elapsed = elapsed + seconds
		if elapsed >= 0.5 then
			elapsed = 0
			UpdateOverlay()
		end
	end)

	local open = CreateFrame("Button", nil, talentsFrame, "UIPanelButtonTemplate")
	open:SetSize(110, 20)
	open:SetPoint("TOPRIGHT", PlayerSpellsFrame, "TOPRIGHT", -62, -1)
	open:SetFrameLevel(PlayerSpellsFrame:GetFrameLevel() + 520)
	open:SetText("WCL Top 100")
	open:SetScript("OnClick", function() ns.Toggle() end)
	open:SetScript("OnEnter", function(self) BloomTalents_ShowTooltip(nil, self) end)
	open:SetScript("OnLeave", GameTooltip_Hide)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function CreateBuildRow(parent, rank)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(430, BUILD_HEIGHT - 4)
	row:SetPoint("TOPLEFT", 0, -20 - (rank - 1) * BUILD_HEIGHT)

	local background = row:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints()
	background:SetColorTexture(1, 1, 1, rank % 2 == 0 and 0.03 or 0.07)

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(32, 32)
	row.icon:SetPoint("LEFT", 4, 0)

	row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.title:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -2)
	row.detail = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.detail:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, 2)

	local function AddButton(label, width, x, onClick, tooltip)
		local button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		button:SetSize(width, 22)
		button:SetPoint("RIGHT", x, 0)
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

	row.import = AddButton("Import", 62, -122, function()
		local names, reason = ns.TLE.Import({ DescribeBuild(row.source, rank) })
		Report(names, reason, "Saved in Talent Loadout Ex:")
	end, "Save this build in Talent Loadout Ex. Your talents do not change.")
	row.apply = AddButton("Apply", 58, -62, function()
		local names, reason = ns.TLE.Apply(DescribeBuild(row.source, rank))
		Report(names, reason, "Applying")
	end, "Save this build in Talent Loadout Ex, and switch your talents to it now.")
	row.copy = AddButton("Copy", 54, -4, function()
		window.copyBox:SetText(ns.GetBuild(row.source, rank).code)
		window.copyBox:SetFocus()
		window.copyBox:HighlightText()
	end, "Show the import string below. Press Ctrl+C to copy it.")
	return row
end

local function CreateTalentRow(parent, index)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(290, TALENT_HEIGHT - 2)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * TALENT_HEIGHT)
	row:EnableMouse(true)

	row.bar = row:CreateTexture(nil, "BACKGROUND")
	row.bar:SetPoint("TOPLEFT")
	row.bar:SetPoint("BOTTOMLEFT")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(20, 20)
	row.icon:SetPoint("LEFT", 1, 0)
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.name:SetWidth(210)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.percent = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.percent:SetPoint("RIGHT", -4, 0)

	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if self.spellID then
			GameTooltip:SetSpellByID(self.spellID)
		else
			GameTooltip:SetText(self.name:GetText() or "")
		end
		local picks = self.pick.entries
		if #picks > 1 then
			GameTooltip:AddLine(" ")
			for _, entry in ipairs(picks) do
				GameTooltip:AddDoubleLine(ns.GetEntryDisplay(entry.entryID) or "?",
					("%.0f%%"):format(entry.players / math.max(self.pick.sample, 1) * 100), 1, 1, 1)
			end
		end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", GameTooltip_Hide)
	return row
end

local function ImportAll()
	local source = CurrentSource()
	local data = ns.GetSpecData()
	if not source then return end
	local builds = {}
	for _, other in ipairs(data.sources) do
		if other.group == source.group and ns.GetBuild(other, 1) then
			builds[#builds + 1] = DescribeBuild(other, 1)
		end
	end
	local names, reason = ns.TLE.Import(builds)
	Report(names, reason, "Saved in Talent Loadout Ex:")
end

local function SetupSourceMenu(_, root)
	local data, specID = ns.GetSpecData()
	if not data then
		root:CreateTitle("No data for this spec")
		return
	end
	local groups = {}
	for _, source in ipairs(data.sources) do
		local menu = groups[source.group]
		if not menu then
			menu = root:CreateButton(source.group)
			groups[source.group] = menu
		end
		menu:CreateRadio(("%s (%d)"):format(source.name, source.sample), function(key)
			local current = CurrentSource()
			return current and current.key == key
		end, function(key)
			BloomTalentsDB.source[specID] = key
			ns.Refresh()
		end, source.key)
	end
end

local function CreateWindow()
	window = CreateFrame("Frame", "BloomTalentsFrame", UIParent, "ButtonFrameTemplate")
	ButtonFrameTemplate_HidePortrait(window)
	ButtonFrameTemplate_HideButtonBar(window)
	window.Inset:Hide()
	window:SetTitle("Bloom Talents - Warcraft Logs Top 100")
	window:SetSize(800, 500)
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

	window.dropdown = CreateFrame("DropdownButton", nil, window, "WowStyle1DropdownTemplate")
	window.dropdown:SetWidth(280)
	window.dropdown:SetPoint("TOPLEFT", 16, -32)
	window.dropdown:SetupMenu(SetupSourceMenu)

	window.all = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
	window.all:SetSize(146, 24)
	window.all:SetPoint("LEFT", window.dropdown, "RIGHT", 8, 0)
	window.all:SetScript("OnClick", ImportAll)
	window.all:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Save the most used build of every boss on this difficulty in "
			.. "Talent Loadout Ex. Builds you imported before are updated.", 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	window.all:SetScript("OnLeave", GameTooltip_Hide)

	local function AddCheck(option, label, anchor, x, onChange)
		local check = CreateFrame("CheckButton", nil, window, "UICheckButtonTemplate")
		check:SetSize(24, 24)
		check:SetPoint("LEFT", anchor, "RIGHT", x, 0)
		check:SetChecked(BloomTalentsDB[option])
		check:SetScript("OnClick", function(self)
			BloomTalentsDB[option] = self:GetChecked() and true or false
			onChange()
		end)
		local text = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		text:SetPoint("LEFT", check, "RIGHT", 2, 0)
		text:SetText(label)
		return text
	end
	local overlayLabel = AddCheck("overlay", "% on talent tree", window.all, 12, UpdateOverlay)
	AddCheck("dock", "Side summary", overlayLabel, 10, ns.UpdateDockedSummary)

	local left = CreateFrame("Frame", nil, window)
	left:SetPoint("TOPLEFT", 16, -68)
	left:SetSize(430, 380)
	local buildsTitle = left:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	buildsTitle:SetPoint("TOPLEFT")
	buildsTitle:SetText("Most used builds")
	window.builds = {}
	for rank = 1, MAX_BUILDS do window.builds[rank] = CreateBuildRow(left, rank) end

	window.talentsTitle = window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	window.talentsTitle:SetPoint("TOPLEFT", 464, -68)
	window.talentsTitle:SetText("Most used talents")
	local scroll = CreateFrame("ScrollFrame", nil, window, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 464, -88)
	scroll:SetPoint("BOTTOMRIGHT", -34, 46)
	window.talentList = CreateFrame("Frame", nil, scroll)
	window.talentList:SetSize(290, 1)
	scroll:SetScrollChild(window.talentList)
	window.talents = {}

	window.copyBox = CreateFrame("EditBox", nil, window, "InputBoxTemplate")
	window.copyBox:SetAutoFocus(false)
	window.copyBox:SetHeight(20)
	window.copyBox:SetPoint("BOTTOMLEFT", 22, 14)
	window.copyBox:SetWidth(420)
	window.copyBox:SetScript("OnEscapePressed", window.copyBox.ClearFocus)

	window.status = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	window.status:SetPoint("BOTTOMRIGHT", -16, 18)

	window.message = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	window.message:SetPoint("CENTER")
	window.message:SetWidth(560)
	window.message:SetSpacing(4)
end

local function RefreshBuilds(source)
	local hasTLE = ns.TLE.IsAvailable()
	for rank, row in ipairs(window.builds) do
		local info = source and source.builds[rank]
		row:SetShown(info ~= nil)
		if info then
			row.source = source
			local build = ns.GetBuild(source, rank)
			SetIcon(row.icon, build and build.heroAtlas, true)
			row.title:SetFormattedText("#%d  %s", rank, build and build.heroName or "Build")
			local detail = ("%.0f%% (%d of %d)"):format(
				info[2] / source.sample * 100, info[2], source.sample)
			local differences = ns.CountDifferences(source, rank)
			if not differences then
				detail = detail .. "  |cffff5555Outdated data|r"
			elseif differences == 0 then
				detail = detail .. "  |cff33ff55Your talents now|r"
			else
				detail = ("%s  %d talents differ"):format(detail, differences)
			end
			row.detail:SetText(detail)
			row.import:SetEnabled(hasTLE and build ~= nil)
			row.copy:SetEnabled(build ~= nil)
			row.apply:SetEnabled(hasTLE and build ~= nil and not InCombatLockdown())
		end
	end
end

local function RefreshTalents(source)
	local tree = ns.GetTree()
	local popularity = ns.GetPopularity(source)
	local list = {}
	for nodeID, pick in pairs(popularity or {}) do
		if not tree.granted[nodeID] then list[#list + 1] = pick end
	end
	table.sort(list, function(a, b)
		if a.percent ~= b.percent then return a.percent > b.percent end
		return a.nodeID < b.nodeID
	end)

	for index, pick in ipairs(list) do
		local row = window.talents[index]
		if not row then
			row = CreateTalentRow(window.talentList, index)
			window.talents[index] = row
		end
		local name, icon, spellID, isAtlas = ns.GetEntryDisplay(pick.entryID)
		local maxRanks = tree.nodes[pick.nodeID].maxRanks
		row.pick, row.spellID = pick, spellID
		SetIcon(row.icon, icon, isAtlas)
		name = name or "Unknown talent"
		if maxRanks > 1 then
			name = ("%s |cff999999%.1f/%d|r"):format(name, pick.averageRank, maxRanks)
		end
		row.name:SetText(name)
		row.percent:SetFormattedText("%.0f%%", pick.percent)
		local r, g, b = PercentColor(pick.percent)
		row.percent:SetTextColor(r, g, b)
		row.bar:SetColorTexture(r, g, b, 0.15)
		row.bar:SetWidth(math.max(1, 290 * pick.percent / 100))
		row:Show()
	end
	for index = #list + 1, #window.talents do window.talents[index]:Hide() end
	window.talentList:SetHeight(math.max(1, #list * TALENT_HEIGHT))
end

function ns.Refresh()
	if overlay and overlay:IsVisible() then
		UpdateOverlay()
		ns.UpdateDockedSummary()
	end
	if not window or not window:IsShown() then return end

	local data = ns.GetSpecData()
	local source = data and CurrentSource()
	RefreshBuilds(source)
	RefreshTalents(source)
	window.talentsTitle:SetShown(source ~= nil)
	window.dropdown:SetEnabled(source ~= nil)
	window.all:SetEnabled(source ~= nil and ns.TLE.IsAvailable())

	if source then
		window.dropdown:OverrideText(source.group .. ": " .. source.name)
		window.all:SetText("Import all: " .. source.group)
		local text, r, g, b, isStale = ns.GetAgeText(data)
		if not ns.TLE.IsAvailable() then
			text, r, g, b = "Talent Loadout Ex is not loaded", 1, 0.35, 0.35
		elseif isStale then
			text = text .. ". " .. ns.UPDATE_HINT
		end
		window.status:SetText(text)
		window.status:SetTextColor(r, g, b)
		window.message:SetText("")
	else
		window.dropdown:OverrideText("No data")
		window.all:SetText("Import all")
		window.status:SetText("")
		window.message:SetText(ns.GetNoDataText())
	end
end

-- Many talent events can come at once, so refresh once for all of them.
local isPending = false
function ns.RequestRefresh()
	if isPending then return end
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

function BloomTalents_Toggle()
	ns.Toggle()
end

-- Also called by the game's addon menu, as (addonName, button).
function BloomTalents_ShowTooltip(_, owner)
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOMRIGHT")
	ns.FillSummary(GameTooltip)
	GameTooltip:AddLine("Click to see builds and import them.", 0.2, 1, 0.35)
	GameTooltip:Show()
end

function BloomTalents_HideTooltip()
	GameTooltip:Hide()
end

function ns.OnLoad()
	if C_AddOns.IsAddOnLoaded("Blizzard_PlayerSpells") then ns.AttachToTalentFrame() end
end

SLASH_BLOOMTALENTS1 = "/bloom"
SLASH_BLOOMTALENTS2 = "/bloomtalents"
SlashCmdList.BLOOMTALENTS = ns.Toggle
