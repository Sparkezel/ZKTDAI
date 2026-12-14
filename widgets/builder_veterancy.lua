-- Builder Veterancy (reclaim-based)
-- Shows how much metal each of your constructors has reclaimed, as a "vet" level:
-- vet = reclaimed_metal / unit_metal_cost  (a 300m con that reclaimed 600m is vet 2).
-- Vet icons reuse Zero-K's own rank icons (LuaUI/Images/Ranks/rank1..3, star,
-- goldstar, goldeverything — same textures as unit_rank_icons.lua) via WG.icons,
-- drawn next to the unit like combat rank; falls back to "Vn" text if Unit Icons
-- is unavailable. A screen panel lists the top vets.
--
-- Install: copy this file into <Zero-K>/LuaUI/Widgets/ (or a local widgets dir),
-- then enable "Builder Veterancy" in Settings -> Widgets. Needs the "Unit Icons"
-- widget for icons (enabled by default); without it, text labels are used.

function widget:GetInfo()
	return {
		name    = "Builder Veterancy",
		desc    = "Reclaim-based veterancy for constructors (vet = reclaimed metal / unit cost), shown with ZK rank icons + top-10 panel.",
		author  = "ZKTDAI (Sparkezel/ZKTDAI)",
		date    = "2026",
		license = "GPL v2",
		layer   = 0,
		enabled = true,
		handler = true,
	}
end

-- localized API (faster than global lookups)
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetCommandQueue     = Spring.GetCommandQueue
local spGetFeatureResources = Spring.GetFeatureResources
local spValidFeatureID      = Spring.ValidFeatureID
local spGetMyTeamID         = Spring.GetMyTeamID
local spGetUnitViewPosition = Spring.GetUnitViewPosition
local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spIsGUIHidden         = Spring.IsGUIHidden
local spGetUnitIsDead       = Spring.GetUnitIsDead
local spValidUnitID         = Spring.ValidUnitID
local spGetAllUnits         = Spring.GetAllUnits
local spGetUnitTeam         = Spring.GetUnitTeam
local spGetTeamAllyTeamID   = Spring.GetTeamAllyTeamID
local spGetMyAllyTeamID     = Spring.GetMyAllyTeamID
local spGetSpectatingState  = Spring.GetSpectatingState
local glColor               = gl.Color
local glText                = gl.Text
local glDepthTest           = gl.DepthTest

local CMD_RECLAIM = CMD.RECLAIM

-- Chili leaderboard window + top-left command-bar toggle button (reclaim icon).
-- Declared before `options` so the panel_bg_opacity OnChange closure captures them.
local Chili, leaderboard, boardLabel, commandButton

local options_path = 'Settings/Gameplay/Sparks/Builder Veterancy'
options_order = { 'scope', 'use_icons', 'show_labels', 'label_threshold', 'show_panel', 'panel_top', 'panel_bg_opacity', 'poll_rate' }
options = {
	scope = {
		icon = 'LuaUI/Images/energy.png',
		name = 'Track veterancy for',
		type = 'number', min = 1, max = 3, step = 1, value = 2,
		desc = '1 = own team only, 2 = whole alliance [default — ZK allies share vision, so allied units are always visible and their queues readable], 3 = everyone (forced while spectating)',
	},
	use_icons = {
		name = 'Use ZK rank icons over builders (needs Unit Icons widget)',
		type = 'bool', value = true,
		desc = 'vet 1-3 -> rank1-3.png, 4-6 -> star.png, 7-9 -> goldstar.png, 10+ -> goldeverything.png (same as combat rank)',
	},
	show_labels = {
		name = 'Also draw "Vn" text labels (fallback when icons unavailable)',
		type = 'bool', value = false,
	},
	label_threshold = {
		name = 'Only label builders at/above vet',
		type = 'number', min = 0, max = 20, step = 1, value = 1,
	},
	show_panel = {
		name = 'Show top-vets panel',
		type = 'bool', value = true,
	},
	panel_top = {
		name = 'Panel rows',
		type = 'number', min = 3, max = 20, step = 1, value = 10,
	},
	panel_bg_opacity = {
		name = 'Leaderboard background opacity',
		type = 'number', min = 0, max = 1, step = 0.05, value = 0.7,
		desc = 'Alpha of the Chili leaderboard window background',
		OnChange = function(self)
			if leaderboard then
				leaderboard.color = { 0, 0, 0, self.value }
				leaderboard:Invalidate()
			end
		end,
	},
	poll_rate = {
		name = 'Poll rate (frames between reclaim polls)',
		type = 'number', min = 1, max = 60, step = 1, value = 15,
	},
}

-- same textures and vet->icon mapping as ZK's unit_rank_icons.lua
local rankTexBase = 'LuaUI/Images/Ranks/'
local rankTextures = {
	[0] = nil,
	[1] = rankTexBase .. 'rank1.png',
	[2] = rankTexBase .. 'rank2.png',
	[3] = rankTexBase .. 'rank3.png',
	[4] = rankTexBase .. 'star.png',
	[5] = rankTexBase .. 'star.png',
	[6] = rankTexBase .. 'star.png',
	[7] = rankTexBase .. 'goldstar.png',
	[8] = rankTexBase .. 'goldstar.png',
	[9] = rankTexBase .. 'goldstar.png',
	[10] = rankTexBase .. 'goldeverything.png',
}
local clearIcon = { name = 'bvrank', texture = nil }

-- Which teams' builders we track. While spectating we see everything, so scope
-- 3 is forced; as a player, enemy command queues are not visible, so scope 3
-- falls back to the alliance.
local function trackedTeam(unitTeam)
	if spGetSpectatingState() then return true end
	local scope = options.scope.value
	if scope >= 3 then scope = 2 end
	if scope == 1 then return unitTeam == spGetMyTeamID() end
	return spGetTeamAllyTeamID(unitTeam) == spGetMyAllyTeamID()
end

local reclaimed = {}   -- unitID -> metal reclaimed (single-target feature reclaim only)
local lastMetal = {}   -- featureID -> metal last seen (for delta attribution)
local builders  = {}   -- unitID -> true

local function unitCost(unitID)
	local defID = spGetUnitDefID(unitID)
	if not defID then return 0 end
	return UnitDefs[defID].metalCost or 0
end

local function vetOf(unitID)
	local cost = unitCost(unitID)
	if cost <= 0 then return 0 end
	return (reclaimed[unitID] or 0) / cost
end

local function rankOf(unitID)
	return math.min(10, math.floor(0.01 + vetOf(unitID))) -- 0.01 for float errors, as in unit_rank_icons
end

local function updateIcon(unitID)
	if not (options.use_icons.value and WG.icons) then return end
	WG.icons.SetUnitIcon(unitID, { name = 'bvrank', texture = rankTextures[rankOf(unitID)] })
end

-- Credit the metal a feature lost since the last poll to the builder(s) currently
-- holding a single-target RECLAIM order on it. The engine's reclaim rate scales
-- with buildpower, so the split is proportional to each claimant's buildPower:
-- two cons on one wreck -> the 30 bp con earns 3x the exp of the 10 bp one.
-- (Vet itself is still reclaimed / unit cost, per the widget's rule.)
local function pollReclaim()
	for featureID, prev in pairs(lastMetal) do
		if spValidFeatureID(featureID) then
			local metal = spGetFeatureResources(featureID)
			if metal and metal < prev then
				local delta = prev - metal
				local claimants = {}   -- {id, bp}
				local totalBp = 0
				for unitID in pairs(builders) do
					if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
						local q = spGetCommandQueue(unitID, 1)
						if q and q[1] and q[1].id == CMD_RECLAIM and q[1].params[2] == nil then
							local t = q[1].params[1]
							if t == featureID + Game.maxUnits then
								local defID = spGetUnitDefID(unitID)
								local bp = defID and UnitDefs[defID].buildPower or 1
								claimants[#claimants + 1] = { id = unitID, bp = bp }
								totalBp = totalBp + bp
							end
						end
					end
				end
				if #claimants > 0 and totalBp > 0 then
					for _, c in ipairs(claimants) do
						local share = delta * c.bp / totalBp
						reclaimed[c.id] = (reclaimed[c.id] or 0) + share
					end
				end
			end
			lastMetal[featureID] = metal or 0
		else
			lastMetal[featureID] = nil
		end
	end
	-- remember current metal of all features any builder is reclaiming, so the
	-- next poll can diff them (also catches features that enter LOS later)
	for unitID in pairs(builders) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
			local q = spGetCommandQueue(unitID, 1)
			if q and q[1] and q[1].id == CMD_RECLAIM and q[1].params[2] == nil then
				local t = q[1].params[1] - Game.maxUnits
				if spValidFeatureID(t) and lastMetal[t] == nil then
					lastMetal[t] = spGetFeatureResources(t) or 0
				end
			end
			updateIcon(unitID)
		end
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if not trackedTeam(unitTeam) then return end
	local def = UnitDefs[unitDefID]
	if def and def.isBuilder and not def.isFactory then
		builders[unitID] = true
		reclaimed[unitID] = reclaimed[unitID] or 0
		updateIcon(unitID)
	end
end

-- (re)scan all existing units for tracked builders — used at init and when the
-- local player starts spectating (scope then covers everyone). Does NOT clear
-- `reclaimed`: exp already earned must survive a team-view change. Units that
-- were invisible while playing (e.g. enemies) simply start at 0 — we cannot
-- retroactively know what they reclaimed before we could see them.
local function rescan()
	for _, unitID in ipairs(spGetAllUnits()) do
		widget:UnitCreated(unitID, spGetUnitDefID(unitID), spGetUnitTeam(unitID))
	end
end

local function forget(unitID)
	if WG.icons then
		WG.icons.SetUnitIcon(unitID, clearIcon)
	end
	builders[unitID] = nil
	reclaimed[unitID] = nil
end
function widget:UnitDestroyed(unitID) forget(unitID) end
function widget:UnitTaken(unitID)     forget(unitID) end

local function leaderboardText()
	local rows = {}
	for unitID, metal in pairs(reclaimed) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) and metal > 0 then
			rows[#rows + 1] = { unitID = unitID, vet = vetOf(unitID), metal = metal }
		end
	end
	table.sort(rows, function(a, b) return a.vet > b.vet end)
	local n = math.min(options.panel_top.value, #rows)
	local lines = { "Builder veterancy (reclaimed / cost)" }
	for i = 1, n do
		local r = rows[i]
		local def = UnitDefs[spGetUnitDefID(r.unitID)]
		local name = def and def.humanName or "?"
		lines[#lines + 1] = string.format("V%-3d %s  (%.0fm)", math.floor(r.vet + 0.5), name, r.metal)
	end
	return table.concat(lines, "\n")
end

local function toggleLeaderboard()
	if leaderboard then
		leaderboard:SetVisibility(not leaderboard.visible)
	end
end

local function buildPanel()
	if not WG.Chili or leaderboard then return end
	Chili = WG.Chili
	leaderboard = Chili.Window:New{
		name = "BuilderVeterancyBoard",
		parent = Chili.Screen0,
		x = 8, y = 60,          -- top-left, under the command bar
		clientWidth = 220,
		clientHeight = 40,
		minWidth = 180, minHeight = 40,
		draggable = true, resizable = false,
		padding = {6, 6, 6, 6},
		color = { 0, 0, 0, options.panel_bg_opacity.value }, -- Chili skin border, adjustable bg alpha
		caption = "Builder veterancy",
	}
	boardLabel = Chili.Label:New{
		parent = leaderboard,
		x = 0, y = 0, right = 0, bottom = 0,
		caption = leaderboardText(),
		font = { size = 12 },
	}
	leaderboard:SetVisibility(options.show_panel.value)
	-- top-left bar button, same API as the attrition counter, reclaim award icon
	if WG.GlobalCommandBar then
		commandButton = WG.GlobalCommandBar.AddCommand(
			'LuaRules/Images/awards/trophy_reclaim.png',
			"Toggle builder veterancy leaderboard",
			toggleLeaderboard)
	end
end

function widget:Initialize()
	if WG.icons then
		WG.icons.SetOrder('bvrank', 2) -- stack above the combat 'rank' icon (order 1)
	end
	rescan() -- pick up builders that already exist (widget enabled mid-game)
	buildPanel()
end

function widget:Shutdown()
	if commandButton and WG.GlobalCommandBar then
		WG.GlobalCommandBar.RemoveCommand(commandButton)
	end
	if leaderboard then
		leaderboard:Dispose()
		leaderboard = nil
	end
end

function widget:PlayerChanged(playerID)
	-- when the local player resigns / starts spectating, switch to tracking everyone
	if spGetSpectatingState() then
		rescan()
	end
end

function widget:GameFrame(frame)
	if frame % options.poll_rate.value == 0 then
		pollReclaim()
		if leaderboard and leaderboard.visible and boardLabel then
			boardLabel.caption = leaderboardText()
			boardLabel:Invalidate()
		end
	end
end

local function labelColor(vet)
	-- green -> gold as vet rises
	local t = math.min(vet / 10, 1)
	return { 0.2 + 0.8 * t, 0.9 - 0.5 * t, 0.2, 1 }
end

function widget:DrawWorld()
	-- text labels only as fallback / extra (icons are the primary display)
	if spIsGUIHidden() or not options.show_labels.value then return end
	if options.use_icons.value and WG.icons then return end -- icons already show the vet
	local threshold = options.label_threshold.value
	glDepthTest(false)
	for unitID in pairs(builders) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
			local vet = vetOf(unitID)
			if vet >= threshold and vet > 0 then
				local x, y, z = spGetUnitViewPosition(unitID)
				if x and y and z then
					local sx, sy = spWorldToScreenCoords(x, y + 30, z)
					if sx and sy then
						local c = labelColor(vet)
						glColor(c[1], c[2], c[3], c[4])
						glText(string.format("V%d", math.floor(vet + 0.5)), sx, sy, 14, "con")
					end
				end
			end
		end
	end
	glColor(1, 1, 1, 1)
	glDepthTest(true)
end

function widget:DrawScreen()
	-- raw-GL fallback panel only when Chili is unavailable
	if leaderboard then return end
	if spIsGUIHidden() or not options.show_panel.value then return end
	-- top-N panel, bottom-right
	local rows = {}
	for unitID, metal in pairs(reclaimed) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) and metal > 0 then
			rows[#rows + 1] = { unitID = unitID, vet = vetOf(unitID), metal = metal }
		end
	end
	table.sort(rows, function(a, b) return a.vet > b.vet end)
	local n = math.min(options.panel_top.value, #rows)
	if n == 0 then return end
	local vw = Spring.GetViewGeometry()
	local x0, y0 = vw - 230, 120
	glColor(0, 0, 0, 0.55)
	gl.Rect(x0 - 8, y0 - 18 - n * 16, x0 + 222, y0 + 4)
	glColor(1, 1, 1, 1)
	glText("Builder veterancy (reclaimed / cost)", x0, y0, 13, "on")
	for i = 1, n do
		local r = rows[i]
		local def = UnitDefs[spGetUnitDefID(r.unitID)]
		local name = def and def.humanName or "?"
		local c = labelColor(r.vet)
		glColor(c[1], c[2], c[3], 1)
		glText(string.format("V%-3d %s  (%.0fm)", math.floor(r.vet + 0.5), name, r.metal), x0, y0 - i * 16, 12, "on")
	end
	glColor(1, 1, 1, 1)
end
