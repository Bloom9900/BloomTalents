local _, ns = ...

-- Puts builds in Talent Loadout Ex. It has no public function for that, so this
-- writes to its saved list, in the format that its own Import button uses:
--   TalentLoadoutEx[CLASS][specIndex] = { group, config, config, group, ... }
-- A group is an entry without text. It holds the configs up to the next group.

local TLE = {}
ns.TLE = TLE

local GROUP_NAME = "Warcraft Logs Top 100"
local GROUP_ICON = 4352494
local DEFAULT_ICON = 134400

function TLE.IsAvailable()
	return C_AddOns.IsAddOnLoaded("TalentLoadoutsEx") and type(TalentLoadoutEx) == "table"
end

local function GetList()
	local class = UnitClassBase("player")
	local specIndex = C_SpecializationInfo.GetSpecialization()
	if not class or not specIndex then return nil end
	TalentLoadoutEx[class] = TalentLoadoutEx[class] or {}
	TalentLoadoutEx[class][specIndex] = TalentLoadoutEx[class][specIndex] or {}
	return TalentLoadoutEx[class][specIndex]
end

local function UniqueName(list, name)
	local used = {}
	for _, data in ipairs(list) do used[data.name or ""] = true end
	local result, number = name, 1
	while used[result] do
		number = number + 1
		result = ("%s (%d)"):format(name, number)
	end
	return result
end

-- Where a new config goes: the end of our group, which is made if it is missing.
local function GetInsertIndex(list)
	for index, data in ipairs(list) do
		if data.isBloomGroup and not data.text then
			local last = index + 1
			while list[last] and list[last].text do last = last + 1 end
			return last
		end
	end
	list[#list + 1] = {
		name = UniqueName(list, GROUP_NAME), icon = GROUP_ICON,
		isExpanded = true, isBloomGroup = true,
	}
	return #list + 1
end

local function Refresh()
	-- Talent Loadout Ex redraws its list on this event of its own frame.
	local frame = TalentLoadoutExMainFrame
	local handler = frame and frame:GetScript("OnEvent")
	if handler then handler(frame, "PLAYER_PVP_TALENT_UPDATE") end
end

-- builds = { { key =, name =, code =, atlas = }, ... }
-- A build that was imported before is updated in place, unless you saved other
-- talents over it. Then it is yours, and a new one is added.
-- Returns the final names, or nil and a reason.
function TLE.Import(builds)
	if not TLE.IsAvailable() then return nil, "Talent Loadout Ex is not loaded." end
	if InCombatLockdown() then return nil, "Not possible in combat." end
	local list = GetList()
	if not list then return nil, "No specialization is active." end

	local names = {}
	for _, build in ipairs(builds) do
		-- "/tlx name" gives these characters a meaning of their own.
		local name = build.name:gsub("[%[%];]", "")
		local target
		for _, data in ipairs(list) do
			if data.bloomKey == build.key and data.text and data.text == data.bloomText then
				target = data
				break
			end
		end
		if not target then
			target = {
				name = UniqueName(list, name),
				icon = build.atlas or DEFAULT_ICON,
				bloomKey = build.key,
			}
			table.insert(list, GetInsertIndex(list), target)
		end
		target.text, target.bloomText = build.code, build.code
		if build.atlas and type(target.icon) == "string" then target.icon = build.atlas end
		names[#names + 1] = target.name
	end
	Refresh()
	return names
end

-- Imports a build, and has Talent Loadout Ex switch your talents to it.
function TLE.Apply(build)
	local names, reason = TLE.Import({ build })
	if not names then return nil, reason end
	local load = SlashCmdList["TalentLoadoutsEx_Load"]
	if not load then return nil, "This version of Talent Loadout Ex has no /tlx command." end
	load(names[1])
	return names
end
