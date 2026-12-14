-- Slow & Burn Spreader
--
-- Makes slow-beam units (Bolas, commander slow module, ...) and flamer/DoT units
-- (Pyro, Dante, ...) spread their debuff instead of dumping it all on one target:
--
--   * slow mode: while any enemy in weapon range has slowState below the threshold
--     (default 40%), attack the least-slowed one; once all in-range enemies are
--     slowed enough, release the override and let normal targeting resume.
--   * burn mode: while any enemy in range is not on fire (rules param on_fire),
--     attack the nearest unburned one; when all are burning, resume normal.
--
-- Slow state is read from the "slowState" rules param (unit_timeslow.lua, LOS),
-- burn from "on_fire" (unit_is_on_fire.lua, LOS). A manual player ATTACK order
-- on a managed unit overrides the AI until that target dies or leaves range.
--
-- Units are auto-detected by their weapon defs: any weapon with
-- customParams timeslow_* / area_damage_is_slow => slow mode; any weapon with
-- setunitsonfire => burn mode. Projectile weapons (missile/bomb types — Zeno,
-- Inferno, napalm slams) are skipped: their slow/fire covers an area on its
-- own. No per-unit list to maintain.
--
-- Install: copy into <Zero-K>/LuaUI/Widgets/, enable "Slow & Burn Spreader" in
-- Settings -> Widgets. GPL v2.

function widget:GetInfo()
	return {
		name    = "Slow & Burn Spreader",
		desc    = "Spreads slow beams (Bolas, slow comm) and flamer DoT (Pyro, Dante) across all enemies in range; manual attack orders override.",
		author  = "ZKTDAI (Sparkezel/ZKTDAI)",
		date    = "2026",
		license = "GPL v2",
		layer   = 0,
		enabled = true,
		handler = true,
	}
end

local spGetMyTeamID        = Spring.GetMyTeamID
local spGetMyPlayerID      = Spring.GetMyPlayerID
local spGetMyAllyTeamID    = Spring.GetMyAllyTeamID
local spGetAllUnits        = Spring.GetAllUnits
local spGetUnitDefID       = Spring.GetUnitDefID
local spGetUnitTeam        = Spring.GetUnitTeam
local spValidUnitID        = Spring.ValidUnitID
local spGetUnitIsDead      = Spring.GetUnitIsDead
local spGetUnitPosition    = Spring.GetUnitPosition
local spGetUnitsInCylinder  = Spring.GetUnitsInCylinder
local spGetUnitRulesParam  = Spring.GetUnitRulesParam
local spGetUnitVelocity    = Spring.GetUnitVelocity
local spIsPosInLos         = Spring.IsPosInLos
local spGiveOrderToUnit    = Spring.GiveOrderToUnit
local spGetUnitCommands    = Spring.GetUnitCommands
local spGetGameFrame       = Spring.GetGameFrame
local spAreTeamsAllied     = Spring.AreTeamsAllied -- LuaUI has no AreTeamsEnemies
local spEcho               = Spring.Echo
local getMovetype          = Spring.Utilities.getMovetypeByID -- takes a unitDefID (getMovetype takes a UnitDef table)

local CMD_ATTACK = CMD.ATTACK
local CMD_REMOVE = CMD.REMOVE

options_path = 'Settings/Gameplay/Sparks/Slow & Burn Spreader'
options_order = { 'enabled', 'slow_threshold', 'update_rate', 'range_margin', 'respect_manual', 'debug' }
options = {
	enabled = { name = 'Enable slow/burn spreading', type = 'bool', value = true, icon = 'LuaUI/Images/energy.png' },
	debug = {
		name = 'Debug logging',
		type = 'bool', value = true,
		desc = 'Echo [slowspread] decisions: classification, retargets, releases, manual overrides (to infolog/chat)',
	},
	slow_threshold = {
		name = 'Slow spread threshold (fraction)',
		type = 'number', min = 0.05, max = 0.50, step = 0.05, value = 0.40,
		desc = 'Attack enemies whose slowState is below this (0.40 = "below 40% slow"; max slow in the game is 50%)',
	},
	update_rate = { name = 'Update rate (frames)', type = 'number', min = 2, max = 60, step = 1, value = 10 },
	range_margin = { name = 'Extra range margin (elmos)', type = 'number', min = 0, max = 300, step = 10, value = 40 },
	respect_manual = {
		name = 'Manual attack orders override the AI',
		type = 'bool', value = true,
		desc = 'A player-given ATTACK pins the unit on that target until it dies or leaves range',
	},
}

local myTeamID = spGetMyTeamID()
local myPlayerID = spGetMyPlayerID()
local myAllyTeam = spGetMyAllyTeamID()

-- extensive logging, behind the debug option
local function log(fmt, ...)
	if not options.debug.value then return end
	spEcho("[slowspread] f" .. spGetGameFrame() .. " " .. string.format(fmt, ...))
end

-- managed[unitID] = { mode = 'slow'|'burn', range = f32 }
local managed = {}
-- forced[unitID] = targetID  (manual player attack override)
local forced = {}
-- lastTarget[unitID] = target we currently point at (to avoid order spam)
local lastTarget = {}

local function isSlowWeapon(wDef)
	local cp = wDef.customParams
	if not cp then return false end
	return cp.timeslow_damage ~= nil or cp.timeslow_damagefactor ~= nil
		or cp.timeslow_onlyslow ~= nil or cp.area_damage_is_slow ~= nil
end

local function isBurnWeapon(wDef)
	-- the fire gadget (fire_defs.lua) treats a weapon as fire-starting iff its
	-- customParams have a truthy setunitsonfire tag; WeaponDef.burnChance does
	-- not exist (that is why the Pyro was never detected)
	local cp = wDef.customParams
	if not cp then return false end
	return (cp.setunitsonfire and true) or false
end

-- classify a unit def: returns mode and the max range of matching weapons.
-- Projectile-delivered slow/fire (missile artillery like Zeno and Inferno,
-- napalm missiles, guardian's napalm slam) covers an area on its own and
-- should not be micro-managed, so only direct-fire weapons qualify.
local function isProjectileWeapon(wDef)
	local t = wDef.type
	return t == 'MissileLauncher' or t == 'StarburstLauncher'
		or t == 'BombDropper' or t == 'AircraftBomb'
end

local function classify(defID)
	local ud = UnitDefs[defID]
	if not ud then return nil end
	local mode, range = nil, 0
	for _, w in ipairs(ud.weapons) do
		local wDef = WeaponDefs[w.weaponDef]
		if wDef and not isProjectileWeapon(wDef) then
			if isSlowWeapon(wDef) then mode = mode or 'slow' end
			if isBurnWeapon(wDef) then mode = mode or 'burn' end
			if isSlowWeapon(wDef) or isBurnWeapon(wDef) then
				range = math.max(range, wDef.range or 0)
			end
		end
	end
	if mode then return mode, range end
	return nil
end

local function addUnit(unitID, defID, team)
	if team ~= myTeamID then return end
	local mode, range = classify(defID)
	if mode and range > 0 then
		managed[unitID] = { mode = mode, range = range }
		log("manage #%d %s mode=%s range=%.0f", unitID, UnitDefs[defID].name, mode, range)
	elseif UnitDefs[defID] and UnitDefs[defID].isBuilder == false and defID then
		-- not noisy: only log non-weapon units at high verbosity; skip silently
	end
end

local function dropUnit(unitID)
	if managed[unitID] then
		log("drop #%d (was mode=%s, forced=%s, target=%s)", unitID, managed[unitID].mode, tostring(forced[unitID]), tostring(lastTarget[unitID]))
	end
	managed[unitID] = nil
	forced[unitID] = nil
	lastTarget[unitID] = nil
end

function widget:Initialize()
	for _, unitID in ipairs(spGetAllUnits()) do
		addUnit(unitID, spGetUnitDefID(unitID), spGetUnitTeam(unitID))
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	addUnit(unitID, unitDefID, unitTeam)
end
function widget:UnitDestroyed(unitID) dropUnit(unitID) end
function widget:UnitTaken(unitID) dropUnit(unitID) end

-- manual player order detection: pin the unit on the player's target
function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, params, cmdOpts, tag, playerID, fromSynced, fromLua)
	if not managed[unitID] or not options.respect_manual.value then return end
	if cmdID == CMD_ATTACK and params and params[1] and playerID == myPlayerID and not fromSynced and not fromLua then
		forced[unitID] = params[1]
		lastTarget[unitID] = nil -- force re-issue so our order wins over the queue
		log("manual override: #%d %s pinned on #%d", unitID, UnitDefs[unitDefID].name, params[1])
	end
end

-- current slow fraction of an enemy: rules param in LOS, else velocity ratio
local function slowFraction(eID, eDefID)
	local s = spGetUnitRulesParam(eID, "slowState")
	if s then return s end
	local ud = UnitDefs[eDefID]
	local v = spGetUnitVelocity(eID)
	local sp = math.sqrt(v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
	local max = (ud and ud.speed) or 0
	if max <= 0 then return 0 end
	-- game caps slow at 50%: a stopped unit (sp=0) would read 1.0 here without the clamp
	return math.min(0.5, 1.0 - math.min(1.0, sp / max))
end

local function isBurning(eID)
	return spGetUnitRulesParam(eID, "on_fire") == 1
end

local function pointAt(unitID, targetID, why)
	-- NOTE: GiveOrderToUnit returns only a success flag, not a command tag
	spGiveOrderToUnit(unitID, CMD_ATTACK, { targetID }, 0)
	log("retarget #%d %s: %s -> #%d (%s)", unitID, UnitDefs[spGetUnitDefID(unitID)].name,
		tostring(lastTarget[unitID]), targetID, why or "")
	lastTarget[unitID] = targetID
end

local function release(unitID, why)
	-- remove the ATTACK order we issued, letting normal targeting resume.
	-- GiveOrderToUnit only returns a success flag (not the order tag), so the
	-- tag is looked up in the command queue by matching the target we set.
	local t = lastTarget[unitID]
	if t then
		local queue = spGetUnitCommands(unitID, 8) or {}
		for i = 1, #queue do
			local cmd = queue[i]
			if cmd.id == CMD_ATTACK and cmd.params and cmd.params[1] == t then
				spGiveOrderToUnit(unitID, CMD_REMOVE, { cmd.tag }, 0)
				break
			end
		end
	end
	log("release #%d %s (had target %s): %s", unitID, UnitDefs[spGetUnitDefID(unitID)].name,
		tostring(lastTarget[unitID]), why or "all debuffed")
	lastTarget[unitID] = nil
end

local function updateUnit(unitID, info)
	local ux, _, uz = spGetUnitPosition(unitID)
	if not ux then return end
	local range = info.range + options.range_margin.value
	local threshold = options.slow_threshold.value

	-- manual override: honor the player's target only while it is still a useful
	-- target (not yet burning / still slowed too little) — then spreading resumes
	local f = forced[unitID]
	if f and spValidUnitID(f) and not spGetUnitIsDead(f) then
		local fx, _, fz = spGetUnitPosition(f)
		if fx and math.hypot(fx - ux, fz - uz) <= range then
			local fDefID = spGetUnitDefID(f)
			local stillUseful = false
			if fDefID and getMovetype(fDefID) == 2 then
				if info.mode == 'slow' then
					stillUseful = slowFraction(f, fDefID) < threshold
				else
					stillUseful = not isBurning(f)
				end
			end
			if stillUseful then
				if lastTarget[unitID] ~= f then pointAt(unitID, f, "manual override") end
				return
			end
			forced[unitID] = nil -- target already debuffed: hand back to spreading
			log("manual override on #%d released (target #%d %s)", unitID, f,
				info.mode == 'slow' and "slowed enough" or "on fire")
		else
			forced[unitID] = nil -- died or out of range: hand back to the AI
			log("manual override on #%d expired (target #%d dead or out of range)", unitID, f)
		end
	end

	-- gather enemies in range + LOS (ground targets only: beams/flamers don't hit air)
	local best, bestKey, bestWhy = nil, nil, nil
	local nCand = 0
	for _, eID in ipairs(spGetUnitsInCylinder(ux, uz, range)) do
		if spValidUnitID(eID) and not spGetUnitIsDead(eID) then
			local eTeam = spGetUnitTeam(eID)
			if eTeam and not spAreTeamsAllied(eTeam, myTeamID) then
				local eDefID = spGetUnitDefID(eID)
				if eDefID and getMovetype(eDefID) == 2 then -- ground targets only (2 = ground/sea; 0/1 = air)
					local ex, ey, ez = spGetUnitPosition(eID)
					if ex and spIsPosInLos(ex, ey, ez, myAllyTeam) then
						nCand = nCand + 1
						local key, why
						if info.mode == 'slow' then
							local s = slowFraction(eID, eDefID)
							if s < threshold then
								key = s -- least-slowed first
								why = string.format("slowState=%.2f < %.2f", s, threshold)
							end
						else
							if not isBurning(eID) then
								key = -math.hypot(ex - ux, ez - uz) -- nearest unburned
								why = "not on_fire"
							end
						end
						if key ~= nil and (bestKey == nil or key < bestKey) then
							best, bestKey, bestWhy = eID, key, why
						end
					end
				end
			end
		end
	end

	if best then
		if lastTarget[unitID] ~= best then pointAt(unitID, best, bestWhy) end
	elseif lastTarget[unitID] ~= nil then
		-- all in-range enemies are debuffed enough: resume normal targeting
		release(unitID, string.format("all %d in range debuffed (mode=%s)", nCand, info.mode))
	elseif options.debug.value and nCand > 0 then
		log("#%d %s idle-watch: %d enemies in range, all debuffed (mode=%s)", unitID, UnitDefs[spGetUnitDefID(unitID)].name, nCand, info.mode)
	end
end

function widget:GameFrame(frame)
	if not options.enabled.value then return end
	if frame % options.update_rate.value ~= 0 then return end
	local nManaged, nForced = 0, 0
	for unitID, info in pairs(managed) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) and spGetUnitTeam(unitID) == myTeamID then
			nManaged = nManaged + 1
			if forced[unitID] then nForced = nForced + 1 end
			updateUnit(unitID, info)
		else
			dropUnit(unitID)
		end
	end
	if options.debug.value and frame % 300 == 0 then
		log("status: managed=%d forced=%d threshold=%.2f rate=%d margin=%.0f", nManaged, nForced, options.slow_threshold.value, options.update_rate.value, options.range_margin.value)
	end
end
