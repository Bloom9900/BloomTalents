local addonName, ns = ...

-- Data access and talent tree lookups. No UI in this file.

-- Why the current spec has no data, and what to do about it.
function ns.GetNoDataText()
	local specIndex = C_SpecializationInfo.GetSpecialization()
	local role = specIndex and select(5, C_SpecializationInfo.GetSpecializationInfo(specIndex))
	if BloomTalentsShared and role and role ~= "DAMAGER" then
		return "This addon only has data for DPS specs."
	end
	return "No data for this spec yet.\n" .. ns.UPDATE_HINT .. ", then /reload."
end

-- Published copies come without the updater.
ns.UPDATE_HINT = BloomTalentsShared and "Update the addon" or "Run Update Talents.cmd"

function ns.Print(...)
	print("|cff33ff99Bloom Talents:|r", ...)
end

function ns.GetSpecData()
	local specID = PlayerUtil.GetCurrentSpecID()
	local data = specID and BloomTalentsData and BloomTalentsData[specID]
	return data, specID
end

function ns.GetSource(key)
	local data = ns.GetSpecData()
	if not data then return nil end
	for _, source in ipairs(data.sources) do
		if source.key == key then return source end
	end
	return data.sources[1]
end

---------------------------------------------------------------------------
-- Talent tree of the current spec
---------------------------------------------------------------------------

local treeCache

function ns.ResetTree()
	treeCache = nil
end

-- Free talents, which the game grants by itself. In a hero tree that is the top one.
local function IsGranted(configID, node)
	if node.activeRank > node.ranksPurchased then return true end
	if node.subTreeID then
		local hero = C_Traits.GetSubTreeInfo(configID, node.subTreeID)
		return hero ~= nil and node.posY == hero.posY
	end
	for _, conditionID in ipairs(node.conditionIDs or {}) do
		local condition = C_Traits.GetConditionInfo(configID, conditionID)
		if condition and condition.isMet and condition.type == Enum.TraitConditionType.Granted then
			return true
		end
	end
	return false
end

-- nodes[nodeID] = node info; nodeOfEntry[entryID] = nodeID; granted[nodeID] = true
local function GetTree()
	local specID = PlayerUtil.GetCurrentSpecID()
	local configID = C_ClassTalents.GetActiveConfigID()
	local treeID = specID and C_ClassTalents.GetTraitTreeForSpec(specID)
	if not configID or not treeID then return nil end
	if treeCache and treeCache.specID == specID and treeCache.configID == configID then
		return treeCache
	end

	local tree = {
		specID = specID, configID = configID, treeID = treeID,
		nodeIDs = C_Traits.GetTreeNodes(treeID), nodes = {},
		nodeOfEntry = {}, granted = {}, builds = {}, popularity = {},
	}
	for _, nodeID in ipairs(tree.nodeIDs) do
		local node = C_Traits.GetNodeInfo(configID, nodeID)
		tree.nodes[nodeID] = node
		for _, entryID in ipairs(node and node.entryIDs or {}) do
			tree.nodeOfEntry[entryID] = nodeID
		end
		tree.granted[nodeID] = node and node.isVisible and IsGranted(configID, node) or nil
	end
	treeCache = tree
	return tree
end
ns.GetTree = GetTree

-- Name, icon (file ID or atlas), spell ID and whether the icon is an atlas.
function ns.GetEntryDisplay(entryID)
	local tree = GetTree()
	local entry = tree and C_Traits.GetEntryInfo(tree.configID, entryID)
	if not entry then return nil end
	if entry.subTreeID then
		local hero = C_Traits.GetSubTreeInfo(tree.configID, entry.subTreeID)
		if hero then return hero.name, hero.iconElementID, nil, true end
		return nil
	end
	local definition = entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
	if not definition then return nil end
	local spellID = definition.spellID
	local name = definition.overrideName or (spellID and C_Spell.GetSpellName(spellID))
	local icon = definition.overrideIcon or (spellID and C_Spell.GetSpellTexture(spellID))
	return name, icon, spellID, false
end

---------------------------------------------------------------------------
-- Builds
---------------------------------------------------------------------------

-- The game's import string (format: Blizzard_ClassTalentImportExport.lua).
local function EncodeBuild(tree, nodes)
	local stream = ExportUtil.MakeExportDataStream()
	stream:AddValue(8, C_Traits.GetLoadoutSerializationVersion())
	stream:AddValue(16, tree.specID)
	for _ = 1, 16 do stream:AddValue(8, 0) end -- no tree hash, as other sites do
	for _, nodeID in ipairs(tree.nodeIDs) do
		local pick, node = nodes[nodeID], tree.nodes[nodeID]
		stream:AddValue(1, pick and 1 or 0)
		if pick then
			local isPurchased = not tree.granted[nodeID]
			stream:AddValue(1, isPurchased and 1 or 0)
			if isPurchased then
				local isPartial = pick.ranks ~= node.maxRanks
				stream:AddValue(1, isPartial and 1 or 0)
				if isPartial then stream:AddValue(6, pick.ranks) end
				local isChoice = node.type == Enum.TraitNodeType.Selection
					or node.type == Enum.TraitNodeType.SubTreeSelection
				stream:AddValue(1, isChoice and 1 or 0)
				if isChoice then
					for index, entryID in ipairs(node.entryIDs) do
						if entryID == pick.entryID then stream:AddValue(2, index - 1) end
					end
				end
			end
		end
	end
	return stream:GetExportString()
end

-- Returns { nodes = { [nodeID] = { entryID, ranks } }, code, heroName, heroAtlas }
-- for a build of a source, or nil if its talents are not in the game any more.
function ns.GetBuild(source, rank)
	local tree = GetTree()
	local info = source.builds[rank]
	if not tree or not info then return nil end
	local key = source.key .. "#" .. rank
	local cached = tree.builds[key]
	if cached ~= nil then return cached or nil end
	tree.builds[key] = false

	-- One digit per talent of source.talents: the points in it.
	local build, position = { nodes = {} }, 0
	for id in source.talents:gmatch("(%d+):%d+:%d+") do
		position = position + 1
		local points = tonumber(info[1]:sub(position, position)) or 0
		if points > 0 then
			local entryID = tonumber(id)
			local nodeID = tree.nodeOfEntry[entryID]
			if not nodeID then return nil end
			local pick = build.nodes[nodeID]
			if pick then
				pick.ranks = pick.ranks + points -- a tiered node has an entry per tier
			else
				build.nodes[nodeID] = { entryID = entryID, ranks = points }
			end
			if tree.nodes[nodeID].type == Enum.TraitNodeType.SubTreeSelection then
				build.heroName, build.heroAtlas = ns.GetEntryDisplay(entryID)
			end
		end
	end
	build.code = EncodeBuild(tree, build.nodes)
	tree.builds[key] = build
	return build
end

-- How many nodes differ between a build and the talents that you have now.
function ns.CountDifferences(source, rank)
	local tree, build = GetTree(), ns.GetBuild(source, rank)
	if not build then return nil end
	local count = 0
	for _, nodeID in ipairs(tree.nodeIDs) do
		if not tree.granted[nodeID] then
			local node = C_Traits.GetNodeInfo(tree.configID, nodeID)
			local wanted = build.nodes[nodeID]
			local ranks = node and node.ranksPurchased or 0
			if wanted then
				local isChoice = #node.entryIDs > 1 and node.type ~= Enum.TraitNodeType.Tiered
				local active = node.activeEntry and node.activeEntry.entryID
				if ranks ~= wanted.ranks or (isChoice and active ~= wanted.entryID) then
					count = count + 1
				end
			elseif ranks > 0 then
				count = count + 1
			end
		end
	end
	return count
end

---------------------------------------------------------------------------
-- Popularity
---------------------------------------------------------------------------

-- Returns { [nodeID] = { nodeID, percent, averageRank, sample, entryID, entries } }.
function ns.GetPopularity(source)
	local tree = GetTree()
	if not tree or not source then return nil end
	if tree.popularity[source.key] then return tree.popularity[source.key] end

	local nodes = {}
	for id, players, points in source.talents:gmatch("(%d+):(%d+):(%d+)") do
		local entryID = tonumber(id)
		local nodeID = tree.nodeOfEntry[entryID]
		if nodeID then
			nodes[nodeID] = nodes[nodeID] or { nodeID = nodeID, sample = source.sample, entries = {} }
			table.insert(nodes[nodeID].entries,
				{ entryID = entryID, players = tonumber(players), points = tonumber(points) })
		end
	end
	for nodeID, pick in pairs(nodes) do
		local isTiered = tree.nodes[nodeID].type == Enum.TraitNodeType.Tiered
		local players, points = 0, 0
		for _, entry in ipairs(pick.entries) do
			-- A tiered node has an entry per tier, so one player can be in several.
			players = isTiered and math.max(players, entry.players) or players + entry.players
			points = points + entry.points
		end
		table.sort(pick.entries, function(a, b)
			if a.players ~= b.players then return a.players > b.players end
			return a.entryID < b.entryID
		end)
		players = math.min(players, source.sample)
		pick.entryID = pick.entries[1].entryID
		pick.percent = players / source.sample * 100
		pick.averageRank = points / players
	end
	tree.popularity[source.key] = nodes
	return nodes
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------

-- The updater reads seenSpecs, to know which specs to fetch.
local function RememberSpec()
	local specID = PlayerUtil.GetCurrentSpecID()
	if not specID or not BloomTalentsDB then return end
	local list = BloomTalentsDB.seenSpecs or ""
	if not ("," .. list .. ","):find("," .. specID .. ",", 1, true) then
		BloomTalentsDB.seenSpecs = list == "" and tostring(specID) or (list .. "," .. specID)
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
events:RegisterEvent("TRAIT_CONFIG_UPDATED")
events:RegisterEvent("TRAIT_NODE_CHANGED")
events:SetScript("OnEvent", function(_, event, arg)
	if event == "ADDON_LOADED" then
		if arg == addonName then
			BloomTalentsDB = BloomTalentsDB or {}
			BloomTalentsDB.source = BloomTalentsDB.source or {}
			if BloomTalentsDB.overlay == nil then BloomTalentsDB.overlay = true end
			if BloomTalentsDB.dock == nil then BloomTalentsDB.dock = true end
			ns.OnLoad()
		elseif arg == "Blizzard_PlayerSpells" then
			ns.AttachToTalentFrame()
		end
		return
	end
	if event == "PLAYER_SPECIALIZATION_CHANGED" and arg ~= "player" then return end
	if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_SPECIALIZATION_CHANGED" then
		ns.ResetTree()
		RememberSpec()
	end
	ns.RequestRefresh()
end)
