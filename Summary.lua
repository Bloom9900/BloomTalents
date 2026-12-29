local _, ns = ...

-- A compact overview in a tooltip, in the style of the Raider.IO profile: one line per
-- raid boss with its most used hero talents on Normal, Heroic and Mythic. It docks next to the talent
-- window if there is room, and also shows when you hover the "WCL Top 100" button.

local STALE_DAYS, OLD_DAYS = 3, 14
local docked

-- Name, icon atlas and percentage of the most used hero talent tree.
local function GetTopHero(source)
	local tree = ns.GetTree()
	local popularity = ns.GetPopularity(source)
	if not popularity then return nil end
	local shares, best = {}, nil
	for nodeID, pick in pairs(popularity) do
		local subTreeID = tree.nodes[nodeID].subTreeID
		if subTreeID then
			shares[subTreeID] = math.max(shares[subTreeID] or 0, pick.percent)
		end
	end
	for subTreeID, percent in pairs(shares) do
		if not best or percent > shares[best] or (percent == shares[best] and subTreeID < best) then
			best = subTreeID
		end
	end
	local hero = best and C_Traits.GetSubTreeInfo(tree.configID, best)
	if not hero then return nil end
	return hero.name or "?", hero.iconElementID, shares[best]
end

function ns.GetAgeText(data)
	local days = math.max(0, math.floor((GetServerTime() - data.updated) / 86400))
	local text = days == 0 and "Updated today" or ("Updated %d day%s ago"):format(days, days == 1 and "" or "s")
	if days >= OLD_DAYS then
		return text, 1, 0.35, 0.35, true
	elseif days >= STALE_DAYS then
		return text, 1, 0.85, 0, true
	end
	return text, 0.6, 0.6, 0.6, false
end

local RAID_DIFFICULTIES = { "normal", "heroic", "mythic" }

local function FormatHero(source)
	local hero, atlas, percent
	if source then hero, atlas, percent = GetTopHero(source) end
	if not hero then return "-" end
	local icon = atlas and ("|A:%s:16:16|a "):format(atlas) or (hero .. " ")
	return ("%s%.0f%%"):format(icon, percent)
end

-- Adds the overview to a tooltip.
function ns.FillSummary(tooltip)
	local data = ns.GetSpecData()
	local _, specName = C_SpecializationInfo.GetSpecializationInfo(C_SpecializationInfo.GetSpecialization() or 0)
	tooltip:AddLine("Warcraft Logs Top 100", 1, 0.85, 0)
	if specName then
		local color = RAID_CLASS_COLORS[UnitClassBase("player")]
		tooltip:AddLine(specName .. " " .. (UnitClass("player")), color.r, color.g, color.b)
	end
	if not data then
		tooltip:AddLine(ns.GetNoDataText(), 1, 1, 1)
		return
	end

	-- One line per boss: the three difficulties next to each other.
	local bosses, byID = {}, {}
	for _, source in ipairs(data.sources) do
		local board, id = source.key:match("^(%a+):(%w+)$")
		if board then
			if not byID[id] then
				byID[id] = { name = source.name }
				bosses[#bosses + 1] = byID[id]
			end
			byID[id][board] = source
		end
	end
	if #bosses > 0 then
		tooltip:AddLine(" ")
		tooltip:AddDoubleLine("Raid bosses", "Normal / Heroic / Mythic", 1, 0.85, 0, 1, 0.85, 0)
		for _, boss in ipairs(bosses) do
			local columns = {}
			for index, difficulty in ipairs(RAID_DIFFICULTIES) do
				columns[index] = FormatHero(boss[difficulty])
			end
			tooltip:AddDoubleLine(boss.name, table.concat(columns, "   "), 1, 1, 1, 0.7, 0.85, 1)
		end
	end

	tooltip:AddLine(" ")
	local source = ns.GetCurrentSource()
	local place
	for rank, info in ipairs(source.builds) do
		if ns.CountDifferences(source, rank) == 0 then
			place = ("#%d, %.0f%%"):format(rank, info[2] / source.sample * 100)
			break
		end
	end
	tooltip:AddDoubleLine(("Your build (%s: %s)"):format(source.group, source.name), place or "not in the top builds",
		1, 0.85, 0, place and 0.2 or 0.7, place and 1 or 0.7, place and 0.35 or 0.7)
	local text, r, g, b, isStale = ns.GetAgeText(data)
	tooltip:AddLine(text .. (isStale and (". " .. ns.UPDATE_HINT) or ""), r, g, b)
end

function ns.HideDockedSummary()
	if docked then docked:Hide() end
end

-- Shows the summary to the right of the talent window (and Talent Loadout Ex).
function ns.UpdateDockedSummary()
	local talentsFrame = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
	if not BloomTalentsDB.dock or not talentsFrame or not talentsFrame:IsVisible()
		or talentsFrame:IsInspecting() then
		ns.HideDockedSummary()
		return
	end
	if not docked then
		docked = CreateFrame("GameTooltip", "BloomTalentsSummary", UIParent, "GameTooltipTemplate")
	end
	local loadoutEx = TalentLoadoutExMainFrame
	local anchor = loadoutEx and loadoutEx:IsVisible() and loadoutEx or PlayerSpellsFrame
	docked:SetOwner(UIParent, "ANCHOR_NONE")
	docked:ClearAllPoints()
	docked:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, 0)
	ns.FillSummary(docked)
	docked:Show()

	-- Hide it if it would leave the screen. The button still shows it on hover.
	local right = anchor:GetRight()
	local edge = right and right * anchor:GetEffectiveScale() + (docked:GetWidth() + 4) * docked:GetEffectiveScale()
	if not edge or edge > UIParent:GetRight() * UIParent:GetEffectiveScale() then docked:Hide() end
end
