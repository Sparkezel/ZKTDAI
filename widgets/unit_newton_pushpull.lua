-- Newton Push/Pull Attack Orders
--
-- Impulse units (Newton, Zenith, Jugglernaut, ...) normally fire based on their
-- stored polarity (the PUSH_PULL toggle, cmd 35666). This widget adds two command
-- buttons / hotkeys so the player can pick the polarity per attack:
--
--   F = PUSH attack  (icon: LuaUI/Images/commands/states/push.png — the same icon
--                      the unit's own polarity state shows)
--   D = PULL attack  (icon: LuaUI/Images/commands/states/pull.png)
--
-- Pressing F/D sets the unit's polarity to push/pull (only if it differs) and then
-- issues a normal ATTACK at the clicked ground/unit. When the unit is idle and no
-- order is given, it keeps working off its stored polarity — nothing is forced.
--
-- Install: copy into <Zero-K>/LuaUI/Widgets/, enable "Newton Push/Pull Orders" in
-- Settings -> Widgets. GPL v2.

function widget:GetInfo()
	return {
		name    = "Newton Push/Pull Orders",
		desc    = "F = push attack, D = pull attack for impulse units (Newton/Jugglernaut), using the game's push/pull state icons; idle units keep their stored polarity.",
		author  = "ZKTDAI (Sparkezel/ZKTDAI)",
		date    = "2026",
		license = "GPL v2",
		layer   = 0,
		enabled = true,
		handler = true,
	}
end

local spGetMyTeamID         = Spring.GetMyTeamID
local spGetSelectedUnits    = Spring.GetSelectedUnits
local spValidUnitID         = Spring.ValidUnitID
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetUnitTeam         = Spring.GetUnitTeam
local spGetUnitStates       = Spring.GetUnitStates
local spGiveOrderToUnit     = Spring.GiveOrderToUnit
local spInsertUnitCmdDesc   = Spring.InsertUnitCmdDesc
local spRemoveUnitCmdDesc   = Spring.RemoveUnitCmdDesc
local spGetGameFrame        = Spring.GetGameFrame
local spTraceScreenRay      = Spring.TraceScreenRay
local spGetMouseState       = Spring.GetMouseState
local spEcho                = Spring.Echo

local CMD_ATTACK    = CMD.ATTACK
local CMD_PUSH_PULL = 35666 -- customCMD.PUSH_PULL (cmd_onoff.lua): ICON_MODE, 0=Push 1=Pull

-- our custom command ids (35666 is the game's polarity toggle; we add two attack variants)
local CMD_PUSH_ATTACK = 35670
local CMD_PULL_ATTACK = 35671

local ICON_PUSH = 'LuaUI/Images/commands/states/push.png'
local ICON_PULL = 'LuaUI/Images/commands/states/pull.png'

options_path = 'Settings/Gameplay/Sparks/Newton Push/Pull Orders'
options_order = { 'enabled', 'flip_keys', 'debug' }
options = {
	enabled = { name = 'Enable F/D push-pull attack orders', type = 'bool', value = true, icon = 'LuaUI/Images/energy.png' },
	flip_keys = {
		name = 'Flip keys (F = pull, D = push)',
		type = 'bool', value = false,
		desc = 'Swaps the hotkeys and button bindings: F issues a PULL attack, D a PUSH attack',
	},
	debug = {
		name = 'Debug logging',
		type = 'bool', value = false,
		desc = 'Echo [newtonpp] command inserts, polarity reads/sets and issued orders',
	},
}

local myTeamID = spGetMyTeamID()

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

local pushCmdDesc = {
	id      = CMD_PUSH_ATTACK,
	type    = CMDTYPE.ICON,
	name    = 'Push Attack',
	action  = 'zktdai_push_attack',
	hotkey  = 'F',
	tooltip = 'Attack with PUSH polarity (sets polarity if needed)',
	texture = ICON_PUSH,
}
local pullCmdDesc = {
	id      = CMD_PULL_ATTACK,
	type    = CMDTYPE.ICON,
	name    = 'Pull Attack',
	action  = 'zktdai_pull_attack',
	hotkey  = 'D',
	tooltip = 'Attack with PULL polarity (sets polarity if needed)',
	texture = ICON_PULL,
}

local impulseDefIDs = {}

function widget:Initialize()
	-- with flip_keys, the push button binds D and the pull button binds F
	local pushDesc, pullDesc = pushCmdDesc, pullCmdDesc
	if options.flip_keys.value then
		pushDesc = { id = pushCmdDesc.id, type = pushCmdDesc.type, name = pushCmdDesc.name,
			action = pushCmdDesc.action, hotkey = 'D', tooltip = pushCmdDesc.tooltip, texture = pushCmdDesc.texture }
		pullDesc = { id = pullCmdDesc.id, type = pullCmdDesc.type, name = pullCmdDesc.name,
			action = pullCmdDesc.action, hotkey = 'F', tooltip = pullCmdDesc.tooltip, texture = pullCmdDesc.texture }
		log("flip_keys on: push button -> D, pull button -> F")
	end
	for defID = 1, #UnitDefs do
		if isImpulseDef(defID) then
			impulseDefIDs[defID] = true
			spInsertUnitCmdDesc(defID, pushDesc)
			spInsertUnitCmdDesc(defID, pullDesc)
			log("inserted push/pull buttons on %s (push hotkey=%s, pull hotkey=%s)",
				UnitDefs[defID].name, pushDesc.hotkey, pullDesc.hotkey)
		end
	end
end

function widget:Shutdown()
	for defID in pairs(impulseDefIDs) do
		spRemoveUnitCmdDesc(defID, CMD_PUSH_ATTACK)
		spRemoveUnitCmdDesc(defID, CMD_PULL_ATTACK)
	end
end

-- current polarity of an impulse unit: 0 = push, 1 = pull (ICON_MODE states)
local function polarityOf(unitID)
	local states = spGetUnitStates(unitID)
	if not states then return 0 end
	local v = states.impulseMode
	if v == nil then v = states.pushpull end
	return v or 0
end

-- attackTag[unitID] = cmd tag of the ATTACK we issued; prevPolarity[unitID] =
-- polarity to restore when that attack finishes (target dead / out of range /
-- order done), so the unit goes back to its stored polarity instead of staying
-- flipped.
local attackTag = {}
local prevPolarity = {}

-- issue one push/pull attack on a unit: set polarity if needed, then ATTACK
local function pushPullAttack(unitID, wantPull, params)
	local defID = spGetUnitDefID(unitID)
	local cur = polarityOf(unitID)
	local want = wantPull and 1 or 0
	log("#%d %s: polarity %d -> %d (%s), attack params=%s", unitID, UnitDefs[defID].name,
		cur, want, wantPull and "PULL" or "PUSH", tostring(params and params[1]))
	if cur ~= want then
		prevPolarity[unitID] = cur -- remember what to restore to
		spGiveOrderToUnit(unitID, CMD_PUSH_PULL, { want }, 0)
	end
	-- params from the command click: {unitID} for a unit target, {x,y,z} for ground
	local tag
	if params and params[1] then
		tag = spGiveOrderToUnit(unitID, CMD_ATTACK, params, 0)
	else
		-- no explicit target: attack at the current mouse ground position
		local mx, my = spGetMouseState()
		local _, pos = spTraceScreenRay(mx, my, true, true)
		if pos then
			tag = spGiveOrderToUnit(unitID, CMD_ATTACK, { pos[1], pos[2], pos[3] }, 0)
		else
			log("#%d: no mouse ground pos, attack order skipped", unitID)
		end
	end
	if tag then attackTag[unitID] = tag end
end

-- when our attack order finishes (target dead, out of range, or simply done),
-- restore the polarity the unit had before the F/D order
function widget:CommandFinished(unitID, cmdID, cmdTag)
	if cmdID == CMD_ATTACK and attackTag[unitID] and cmdTag == attackTag[unitID] then
		attackTag[unitID] = nil
		local prev = prevPolarity[unitID]
		if prev ~= nil then
			prevPolarity[unitID] = nil
			if spValidUnitID(unitID) and polarityOf(unitID) ~= prev then
				log("#%d: attack done, restoring polarity to %d (%s)", unitID, prev, prev == 1 and "PULL" or "PUSH")
				spGiveOrderToUnit(unitID, CMD_PUSH_PULL, { prev }, 0)
			end
		end
	end
end

function widget:UnitDestroyed(unitID)
	attackTag[unitID] = nil
	prevPolarity[unitID] = nil
end
function widget:UnitTaken(unitID)
	attackTag[unitID] = nil
	prevPolarity[unitID] = nil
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

function widget:CommandNotify(unitID, cmdID, params, cmdOpts, tag, playerID, fromSynced, fromLua)
	if not options.enabled.value then return end
	if cmdID ~= CMD_PUSH_ATTACK and cmdID ~= CMD_PULL_ATTACK then return end
	local defID = spGetUnitDefID(unitID)
	if not defID or not impulseDefIDs[defID] then return end
	if spGetUnitTeam(unitID) ~= myTeamID then return end
	pushPullAttack(unitID, cmdID == CMD_PULL_ATTACK, params)
end

-- direct hotkey fallback (works even if the cmdDesc hotkey isn't bound)
function widget:KeyPress(key, mods, isRepeat)
	if not options.enabled.value or isRepeat then return false end
	local flip = options.flip_keys.value
	local wantPull = nil
	if key == KEYSYMS.F then wantPull = flip and true or false
	elseif key == KEYSYMS.D then wantPull = flip and false or true
	else return false end
	local units = selectedImpulseUnits()
	if #units == 0 then return false end
	for _, unitID in ipairs(units) do
		pushPullAttack(unitID, wantPull, nil) -- nil params -> attack at mouse ground pos
	end
	return true -- consume the key
end
