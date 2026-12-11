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
-- Logging: prints one load line per game; turn on "Debug logging" (Settings ->
-- Unit Behaviour -> Builder Veterancy) for per-event and heartbeat diagnostics.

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

local options_path = 'Settings/Unit Behaviour/Builder Veterancy'
options_order = { 'scope', 'use_icons', 'show_labels', 'label_threshold', 'show_panel', 'panel_top', 'poll_rate', 'debug' }
options = {
	scope = {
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
	poll_rate = {
		name = 'Poll rate (frames between reclaim polls)',
		type = 'number', min = 1, max = 60, step = 1, value = 15,
	},
	debug = {
		name = 'Debug logging',
		type = 'bool', value = true,
		desc = 'Log reclaim-tracking diagnostics to the chat console / infolog.txt: first credit per builder, vet rank-ups, and a ~30s heartbeat with totals',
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

-- logging (Spring.Echo shows in the chat console and infolog.txt)
local LOG_PREFIX = 'Builder Veterancy:'
local HEARTBEAT_FRAMES = 900 -- one heartbeat per ~30s at Spring's 30 fps
local lastRank = {}          -- unitID -> last seen vet rank (for rank-up logging)
local totalCredited = 0      -- metal credited since load
local windowCredited, windowEvents = 0, 0 -- credited since the last heartbeat
local lastBuilders, lastFeatures = 0, 0   -- last poll's counts

local function unitName(unitID)
	local defID = spGetUnitDefID(unitID)
	local def = defID and UnitDefs[defID]
	return def and def.humanName or '?'
end

local function logDebug(...)
	if options.debug.value then
		Spring.Echo(LOG_PREFIX, ...)
	end
end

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
						local prev = reclaimed[c.id] or 0
						reclaimed[c.id] = prev + share
						totalCredited = totalCredited + share
						windowCredited = windowCredited + share
						windowEvents = windowEvents + 1
						if prev == 0 then
							logDebug(string.format('first reclaim credit: %s #%d +%.1fm (feature %d)', unitName(c.id), c.id, share, featureID))
						end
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
	local nB = 0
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
			local r = rankOf(unitID)
			if lastRank[unitID] ~= r then
				if r > (lastRank[unitID] or 0) then
					logDebug(string.format('%s #%d reached vet %d (%.0fm / %dm)', unitName(unitID), unitID, r, reclaimed[unitID] or 0, unitCost(unitID)))
				end
				lastRank[unitID] = r
			end
			nB = nB + 1
		end
	end
	local nF = 0
	for _ in pairs(lastMetal) do nF = nF + 1 end
	lastBuilders, lastFeatures = nB, nF
end

-- periodic one-line status of the tracker (only when Debug logging is on)
local function heartbeat()
	if not options.debug.value then
		windowCredited, windowEvents = 0, 0
		return
	end
	logDebug(string.format('heartbeat: %d builder(s) tracked, %d feature(s) watched, %.0fm credited total, %.0fm (+%d events) since last heartbeat',
		lastBuilders, lastFeatures, totalCredited, windowCredited, windowEvents))
	windowCredited, windowEvents = 0, 0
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
	lastRank[unitID] = nil
end
function widget:UnitDestroyed(unitID) forget(unitID) end
function widget:UnitTaken(unitID)     forget(unitID) end

function widget:Initialize()
	if WG.icons then
		WG.icons.SetOrder('bvrank', 2) -- stack above the combat 'rank' icon (order 1)
	else
		Spring.Echo(LOG_PREFIX, 'Unit Icons widget not found - falling back to text labels (enable "Also draw Vn text labels" to see them)')
	end
	rescan() -- pick up builders that already exist (widget enabled mid-game)
	local n = 0
	for _ in pairs(builders) do n = n + 1 end
	Spring.Echo(LOG_PREFIX, string.format('loaded: tracking %d builder(s), rank icons %s, poll every %d frame(s), debug logging %s',
		n, WG.icons and 'on' or 'off', options.poll_rate.value, options.debug.value and 'on' or 'off'))
end

function widget:PlayerChanged(playerID)
	-- when the local player resigns / starts spectating, switch to tracking everyone
	if spGetSpectatingState() then
		logDebug('now spectating - rescanning all units')
		rescan()
	end
end

function widget:GameFrame(frame)
	if frame % options.poll_rate.value == 0 then
		pollReclaim()
	end
	if frame % HEARTBEAT_FRAMES == 0 then
		heartbeat()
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
