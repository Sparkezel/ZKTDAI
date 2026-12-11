-- Builder Veterancy (reclaim-based)
-- Shows how much metal each of your constructors has reclaimed, as a "vet" level:
-- vet = reclaimed_metal / unit_metal_cost  (a 300m con that reclaimed 600m is vet 2).
-- Labels are drawn over builders in world space; a screen panel lists the top vets.
--
-- Install: copy this file into <Zero-K>/LuaUI/Widgets/ (or use a local widgets dir),
-- then enable "Builder Veterancy" in Settings -> Widgets. No other dependencies.

function widget:GetInfo()
	return {
		name    = "Builder Veterancy",
		desc    = "Reclaim-based veterancy for constructors: vet = reclaimed metal / unit cost. World labels + top-10 panel.",
		author  = "ZKTDAI (Sparkezel/ZKTDAI)",
		date    = "2026",
		license = "GPL v2",
		layer   = 0,
		enabled = true,
		handler = true,
	}
end

-- localized API (faster than global lookups)
local spGetTeamUnits        = Spring.GetTeamUnits
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetUnitPosition     = Spring.GetUnitPosition
local spGetCommandQueue     = Spring.GetCommandQueue
local spGetFeatureResources = Spring.GetFeatureResources
local spValidFeatureID      = Spring.ValidFeatureID
local spGetMyTeamID         = Spring.GetMyTeamID
local spGetUnitViewPosition = Spring.GetUnitViewPosition
local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spGetGameFrame        = Spring.GetGameFrame
local spIsGUIHidden         = Spring.IsGUIHidden
local spGetUnitIsDead       = Spring.GetUnitIsDead
local spValidUnitID         = Spring.ValidUnitID
local glColor               = gl.Color
local glText                = gl.Text
local glDepthTest           = gl.DepthTest

local CMD_RECLAIM = CMD.RECLAIM
local CMD_REMOVE  = CMD.REMOVE

local options_path = 'Settings/Unit Behaviour/Builder Veterancy'
options_order = { 'show_labels', 'label_threshold', 'show_panel', 'panel_top', 'poll_rate' }
options = {
	show_labels = {
		name = 'Draw vet labels over builders',
		type = 'bool', value = true,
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
}

local myTeamID = spGetMyTeamID()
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

-- Credit the metal a feature lost since the last poll to the builder(s) currently
-- holding a single-target RECLAIM order on it (split equally between them).
local function pollReclaim()
	for featureID, prev in pairs(lastMetal) do
		if spValidFeatureID(featureID) then
			local metal = spGetFeatureResources(featureID)
			if metal and metal < prev then
				local delta = prev - metal
				local claimants = {}
				for unitID in pairs(builders) do
					if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
						local q = spGetCommandQueue(unitID, 1)
						if q and q[1] and q[1].id == CMD_RECLAIM and q[1].params[2] == nil then
							local t = q[1].params[1]
							if t == featureID + Game.maxUnits then
								claimants[#claimants + 1] = unitID
							end
						end
					end
				end
				if #claimants > 0 then
					local share = delta / #claimants
					for _, unitID in ipairs(claimants) do
						reclaimed[unitID] = (reclaimed[unitID] or 0) + share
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
		end
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if unitTeam ~= myTeamID then return end
	local def = UnitDefs[unitDefID]
	if def and def.isBuilder and not def.isFactory then
		builders[unitID] = true
		reclaimed[unitID] = reclaimed[unitID] or 0
	end
end

local function forget(unitID)
	builders[unitID] = nil
	reclaimed[unitID] = nil
end
function widget:UnitDestroyed(unitID) forget(unitID) end
function widget:UnitTaken(unitID)     forget(unitID) end

function widget:Initialize()
	-- pick up builders that already exist (widget enabled mid-game)
	for _, unitID in ipairs(spGetTeamUnits(myTeamID)) do
		widget:UnitCreated(unitID, spGetUnitDefID(unitID), myTeamID)
	end
end

function widget:GameFrame(frame)
	if frame % options.poll_rate.value == 0 then
		pollReclaim()
	end
end

local function labelColor(vet)
	-- green -> gold as vet rises
	local t = math.min(vet / 10, 1)
	return { 0.2 + 0.8 * t, 0.9 - 0.5 * t, 0.2, 1 }
end

function widget:DrawWorld()
	if spIsGUIHidden() or not options.show_labels.value then return end
	local threshold = options.label_threshold.value
	glDepthTest(false)
	for unitID in pairs(builders) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
			local vet = vetOf(unitID)
			if vet >= threshold and vet > 0 then
				local x, y, z = spGetUnitViewPosition(unitID)
				if x and y and z and spWorldToScreenCoords(x, y + 30, z) then
					local sx, sy = spWorldToScreenCoords(x, y + 30, z)
					local c = labelColor(vet)
					glColor(c[1], c[2], c[3], c[4])
					glText(string.format("V%d", math.floor(vet + 0.5)), sx, sy, 14, "con")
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

function widget:GetTooltip(mx, my)
	return nil
end
