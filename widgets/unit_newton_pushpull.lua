-- Newton Push/Pull Orders
--
-- Impulse units (Newton, Jugglenaut, Zenith, ...) attack using their stored
-- polarity (the PUSH_PULL toggle, cmd 35666, handled by the game's cmd_onoff
-- gadget). This widget lets the player force that polarity from the keyboard:
--
--   F = force PULL mode
--   D = force PUSH mode
--
-- No custom commands are created: the units keep attacking normally (the
-- game's own attack order). The forced polarity lasts until that attack's
-- target dies or leaves weapon range, then the polarity the unit had before
-- is restored, so nothing stays flipped forever.
--
-- Force-fire: while a mode is forced, a LEFT click fires a pull/push at
-- whatever is under the cursor (terrain, wreck, ally or enemy). A right click
-- stays a normal order and cancels the pending fire; ESC also cancels.
--
-- Install: copy into <Zero-K>/LuaUI/Widgets/, enable "Newton Push/Pull Orders"
-- in Settings -> Widgets. GPL v2.

function widget:GetInfo()
	return {
		name    = "Newton Push/Pull Orders",
		desc    = "F/D hotkeys force push/pull polarity on impulse units (Newton/Jugglenaut); auto-restores when the target dies or leaves range. Left-click force-fires while armed.",
		author  = "ZKTDAI (Sparkezel/ZKTDAI)",
		date    = "2026",
		license = "GPL v2",
		layer   = 0,
		enabled = true,
		handler = true,
	}
end

local spGetMyTeamID      = Spring.GetMyTeamID
local spGetMyPlayerID    = Spring.GetMyPlayerID
local spGetSelectedUnits = Spring.GetSelectedUnits
local spValidUnitID      = Spring.ValidUnitID
local spGetUnitDefID     = Spring.GetUnitDefID
local spGetUnitTeam      = Spring.GetUnitTeam
local spGetUnitPosition  = Spring.GetUnitPosition
local spGiveOrderToUnit  = Spring.GiveOrderToUnit
local spGetGameFrame     = Spring.GetGameFrame
local spGetUnitIsDead    = Spring.GetUnitIsDead
local spGetUnitCommands  = Spring.GetUnitCommands
local spTraceScreenRay   = Spring.TraceScreenRay
local spGetUnitViewPos   = Spring.GetUnitViewPosition
local spGetUnitRadius    = Spring.GetUnitRadius
local spGetFeaturePos    = Spring.GetFeaturePosition
local spIsGUIHidden      = Spring.IsGUIHidden
local spEcho             = Spring.Echo

local CMD_ATTACK    = CMD.ATTACK
local CMD_PUSH_PULL = 35666 -- customCMD.PUSH_PULL (cmd_onoff.lua): ICON_MODE, 0=Push 1=Pull

options_path = 'Settings/Gameplay/Sparks/Newton Push/Pull Orders'
options_order = { 'enabled', 'flip_keys', 'debug' }
options = {
	enabled = { name = 'Enable F/D push-pull modes', type = 'bool', value = true, icon = 'LuaUI/Images/energy.png' },
	flip_keys = {
		name = 'Flip keys (F = pull, D = push)',
		type = 'bool', value = false,
		desc = 'Swaps the hotkeys: F forces PULL, D forces PUSH',
	},
	debug = {
		name = 'Debug logging',
		type = 'bool', value = false,
		desc = 'Echo [newtonpp] polarity changes and restores',
	},
}

local myTeamID   = spGetMyTeamID()
local myPlayerID = spGetMyPlayerID()

local function log(fmt, ...)
	if not options.debug.value then return end
	spEcho("[newtonpp] f" .. spGetGameFrame() .. " " .. string.format(fmt, ...))
end

-- same predicate as the game's cmd_onoff.lua IsImpulseUnit
local function isImpulseDef(defID)
	local ud = UnitDefs[defID]
	if not ud then return false end
	for _, w in ipairs(ud.weapons) do
		local wd = WeaponDefs[w.weaponDef]
		if wd and wd.customParams and wd.customParams.impulse and not wd.customParams.notoggleimpulse then
			return true
		end
	end
	return false
end

-- max range of the unit's impulse weapons (cached per defID)
local impulseRanges = {}
local function impulseRange(defID)
	local cached = impulseRanges[defID]
	if cached then return cached end
	local r = 0
	local ud = UnitDefs[defID]
	if ud then
		for _, w in ipairs(ud.weapons) do
			local wd = WeaponDefs[w.weaponDef]
			if wd and wd.customParams and wd.customParams.impulse and not wd.customParams.notoggleimpulse then
				r = math.max(r, wd.range or 0)
			end
		end
	end
	impulseRanges[defID] = r
	return r
end

local function selectedImpulseUnits()
	local out = {}
	for _, unitID in ipairs(spGetSelectedUnits()) do
		local defID = spGetUnitDefID(unitID)
		if defID and impulseDefIDs[defID] and spValidUnitID(unitID) and spGetUnitTeam(unitID) == myTeamID then
			out[#out + 1] = unitID
		end
	end
	return out
end

function widget:Initialize()
	impulseDefIDs = {}
	for defID = 1, #UnitDefs do
		if isImpulseDef(defID) then
			impulseDefIDs[defID] = true
			log("%s is an impulse unit (F = pull, D = push)", UnitDefs[defID].name)
		end
	end
end

function widget:Shutdown()
	impulseDefIDs = {}
end

-- polarity of an impulse unit: 0 = push, 1 = pull. The cmd_onoff gadget
-- mirrors the wanted state into the unit's Push/Pull cmd desc params,
-- so read it from there (GetUnitStates has no polarity field).
local spFindUnitCmdDesc = Spring.FindUnitCmdDesc
local spGetUnitCmdDescs = Spring.GetUnitCmdDescs
local function polarityOf(unitID)
	local cmdDescID = spFindUnitCmdDesc(unitID, CMD_PUSH_PULL)
	if not cmdDescID then return 0 end
	local descs = spGetUnitCmdDescs(unitID, cmdDescID)
	local desc = descs and descs[1]
	local v = desc and desc.params and desc.params[1]
	return v or 0
end

-- set a unit's polarity WITHOUT clearing its command queue: a plain
-- GiveOrderToUnit with default options replaces the queue (killing any
-- attack in progress), so the state change is INSERTed at the queue front
-- instead and processes instantly.
local function setPolarity(unitID, want)
	spGiveOrderToUnit(unitID, CMD.INSERT,
		{ 0, CMD_PUSH_PULL, 0, want }, CMD.OPT_ALT + CMD.OPT_CTRL)
end

-- forced[unitID] = { prev = polarity before the force, target = attack target }
local forced = {}

-- the unit's current attack target, if it has one (unit-targeted only:
-- ground attacks have three params)
local function currentAttackTarget(unitID)
	local q = spGetUnitCommands(unitID, 4)
	if q then
		for i = 1, #q do
			local cmd = q[i]
			if cmd.id == CMD_ATTACK and cmd.params and cmd.params[1] and cmd.params[2] == nil then
				return cmd.params[1]
			end
		end
	end
	return nil
end

-- F/D: force the polarity on the selected impulse units. The first force on a
-- unit remembers its previous polarity and the attack target it is (or will
-- be) fighting, for the restore in GameFrame.
local function forceMode(wantPull)
	for _, unitID in ipairs(selectedImpulseUnits()) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
			local cur = polarityOf(unitID)
			local want = wantPull and 1 or 0
			if cur ~= want then
				setPolarity(unitID, want)
			end
			if not forced[unitID] then
				forced[unitID] = { prev = cur, target = currentAttackTarget(unitID) }
				log("#%d %s: forced %s (prev %s), target %s", unitID,
					UnitDefs[spGetUnitDefID(unitID)].name, wantPull and "PULL" or "PUSH",
					cur == 1 and "PULL" or "PUSH", tostring(forced[unitID].target))
			end
		end
	end
end

-- pending force-fire: nil = idle, true/false = fire pull/push on next left click
local forceFire = nil

function widget:KeyPress(key, mods, isRepeat)
	if key == KEYSYMS.ESCAPE and (forceFire ~= nil) then
		forceFire = nil
		log("force-fire cancelled (ESC)")
		return false
	end
	if not options.enabled.value or isRepeat then return false end
	local flip = options.flip_keys.value
	local wantPull = nil
	if key == KEYSYMS.F then wantPull = flip and true or false
	elseif key == KEYSYMS.D then wantPull = flip and false or true
	else return false end
	if #selectedImpulseUnits() == 0 then return false end
	forceMode(wantPull)
	forceFire = wantPull
	log("%s mode forced on %d unit(s) -- LEFT-click a target to fire (ESC/right-click cancels)",
		wantPull and "PULL" or "PUSH", #selectedImpulseUnits())
	return true -- consume the key
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, params, cmdOpts, tag, playerID, fromSynced, fromLua)
	-- a player-issued attack on a unit with a forced mode: the mode follows
	-- that target (restore when it dies or leaves range)
	if forced[unitID] and cmdID == CMD_ATTACK and params and params[1] and params[2] == nil
			and playerID == myPlayerID and not fromSynced and not fromLua then
		forced[unitID].target = params[1]
		log("#%d: forced mode follows new target #%d", unitID, params[1])
	end
end

function widget:GameFrame(frame)
	if frame % 15 ~= 0 then return end
	for unitID, f in pairs(forced) do
		if not spValidUnitID(unitID) or spGetUnitIsDead(unitID) then
			forced[unitID] = nil
		else
			local t = f.target
			if not t then
				-- no attack since the mode was forced: keep the mode armed
				-- and pick up the target when one appears
				f.target = currentAttackTarget(unitID)
			else
				local gone = true
				if spValidUnitID(t) and not spGetUnitIsDead(t) then
					local ux, _, uz = spGetUnitPosition(unitID)
					local tx, _, tz = spGetUnitPosition(t)
					if ux and tx and math.hypot(tx - ux, tz - uz) <= impulseRange(spGetUnitDefID(unitID)) + 50 then
						gone = false
					end
				end
				if gone then
					if polarityOf(unitID) ~= f.prev then
						log("#%d: target #%d gone, restoring polarity %s", unitID, t, f.prev == 1 and "PULL" or "PUSH")
						setPolarity(unitID, f.prev)
					end
					forced[unitID] = nil
				end
			end
		end
	end
end

function widget:UnitDestroyed(unitID)
	forced[unitID] = nil
	forceFire = nil
end
function widget:UnitTaken(unitID)
	forced[unitID] = nil
end

------------------------------------------------------------------------------
-- force-fire: while armed, a left click fires at whatever is under the cursor
------------------------------------------------------------------------------

-- highlight units waiting for a force-fire click (blue = pull, orange = push)
local function drawRing(x, y, z, r)
	gl.BeginEnd(GL.LINE_LOOP, function()
		for i = 0, 15 do
			local a = i * math.pi / 8
			gl.Vertex(x + r * math.cos(a), y, z + r * math.sin(a))
		end
	end)
end

function widget:DrawWorld()
	if forceFire == nil then return end
	if spIsGUIHidden() then return end
	gl.LineWidth(2)
	if forceFire then
		gl.Color(0.3, 0.7, 1, 0.9) -- pull
	else
		gl.Color(1, 0.55, 0.1, 0.9) -- push
	end
	for _, unitID in ipairs(selectedImpulseUnits()) do
		local x, y, z = spGetUnitViewPos(unitID)
		if x then
			drawRing(x, y + 8, z, (spGetUnitRadius(unitID) or 20) + 8)
		end
	end
	gl.Color(1, 1, 1, 1)
	gl.LineWidth(1)
end

function widget:MousePress(x, y, button)
	if forceFire == nil then return false end
	if spIsGUIHidden() then return false end
	if button == 3 then
		forceFire = nil -- right click stays a normal order, cancels the fire
		return false
	end
	if button ~= 1 then return false end
	local rayType, dat = spTraceScreenRay(x, y)
	local params
	if rayType == 'ground' and type(dat) == 'table' then
		params = { dat[1], dat[2], dat[3] }
	elseif rayType == 'unit' and dat then
		params = { dat }
	elseif rayType == 'feature' then
		local featureID = (type(dat) == 'number') and dat or (type(dat) == 'table' and dat[1])
		if featureID and spGetFeaturePos then
			local fx, fy, fz = spGetFeaturePos(featureID)
			if fx then params = { fx, fy, fz } end
		end
	end
	if not params then
		log("force-fire: no target under cursor")
		return true -- consumed: a stray click must not deselect
	end
	local units = selectedImpulseUnits()
	for _, unitID in ipairs(units) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
			spGiveOrderToUnit(unitID, CMD_ATTACK, params, 0)
		end
	end
	log("force-fire %s at %s on %d unit(s)", forceFire and "PULL" or "PUSH",
		(params[2] == nil) and ("unit #" .. params[1]) or "ground/feature", #units)
	forceFire = nil
	return true
end
