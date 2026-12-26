-- SophieScript2 / Core.lua
-- Loaded first: creates the addon table, the event frame, the 0.1 s tick,
-- cast tracking, saved variables and the /ss slash commands.

local SS = {}
_G.SophieScript2 = SS
SS.version = "0.4.0"
SS.enabled = true

-- Bindings.xml strings (Key Bindings -> AddOns -> SophieScript2)
BINDING_HEADER_SS2 = "SophieScript2"
BINDING_NAME_SS2_TOGGLE = "Toggle rotation on/off"
BINDING_NAME_SS2_PANEL = "Toggle the status panel"
SS.CastTimes = {}
SS.debug = false
SS.log = {}

local function log(msg)
	if SS.debug then
		local line = string.format("%.2f %s", GetTime(), tostring(msg))
		SS.log[#SS.log + 1] = line
		if #SS.log > 200 then table.remove(SS.log, 1) end
		DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00SS2|r " .. tostring(msg))
	end
end
SS.log = SS.log
SS.Log = log

local function msg(text)
	DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00SophieScript2|r " .. tostring(text))
end
SS.Msg = msg

-- ── On/off (backtick binding, /ss on|off, panel checkbox) ────────────────
function SS.SetEnabled(on, quiet)
	SS.enabled = on and true or false
	if SS.db then SS.db.enabled = SS.enabled end
	if not SS.enabled and SS.Bridge then SS.Bridge:SetIndex(0) end
	if SS.Beacon then SS.Beacon:Update() end
	if not quiet then
		msg(SS.enabled and "rotation |cff00ff00ON|r" or "rotation |cffff5555OFF|r")
	end
	return SS.enabled
end

function SophieScript2_Toggle()
	SS.SetEnabled(not SS.enabled)
end

function SophieScript2_TogglePanel()
	if SS.TogglePanel then SS.TogglePanel() end
end

-- ── Tick ─────────────────────────────────────────────────────────────────
local TICK = 0.1
local acc = 0

local function OnUpdate(self, elapsed)
	acc = acc + elapsed
	if acc < TICK then return end
	acc = 0
	if SS.rebindPending and not InCombatLockdown() and SS.Bridge and SS.Bridge.ReadBindings then
		SS.rebindPending = false
		if SS.Bridge.SetupEMacro then SS.Bridge:SetupEMacro() end
		SS.Bridge:ReadBindings(true)
		SS.LastBind = GetTime()
		if SS.debug then log("bindings re-read") end
	end
	if SS.whyPending and GetTime() >= SS.whyPending then
		SS.whyPending = nil
		SS.WhyReport("combat-start", true)
	end
	if SS.Beacon then SS.Beacon:Update() end
	if not SS.enabled or not SS.Bridge or not SS.Bridge.frame then return end
	local idx = SS.EvaluateTriggers()
	SS.Bridge:SetIndex(idx)
end

-- ── Events ───────────────────────────────────────────────────────────────
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("PLAYER_REGEN_DISABLED")
f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
-- keep the reader's keys in step with the player's real key bindings
f:RegisterEvent("UPDATE_BINDINGS")
f:RegisterEvent("UPDATE_MACROS")
f:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
f:SetScript("OnUpdate", OnUpdate)

f:SetScript("OnEvent", function(self, event, ...)
	if event == "ADDON_LOADED" then
		local name = ...
		if name == "SophieScript2" then
			SS.db = SophieScript2DB or {}
			SophieScript2DB = SS.db
			SS.db.enabled = SS.db.enabled ~= false
			SS.enabled = SS.db.enabled
			-- rotations (entries, conditions) live in SavedVariables
			if SS.Rotation then
				SS.Rotation.InitDB()
				SS.Rotation.Rebuild()
			end
		end
	elseif event == "UPDATE_BINDINGS" or event == "UPDATE_MACROS" or event == "ACTIONBAR_SLOT_CHANGED" then
		-- debounced: the 0.1 s tick re-reads the bindings once we are out of combat
		SS.rebindPending = true
	elseif event == "PLAYER_LOGIN" then
		SS.Bridge:Init()
		if SS.Beacon then SS.Beacon:Init() end
		if SS.Rotation then
			-- the E button is manual: switch off an earlier auto-press E entry
			if SS.Rotation.MigrateEEntry and SS.Rotation.MigrateEEntry() then
				SS.Rotation.Changed()
			end
			SS.Rotation.Rebuild()
		end
		if not InCombatLockdown() then
			-- SS2_E macro + E bound to it (the E button's logic)
			if SS.Bridge.SetupEMacro then SS.Bridge:SetupEMacro() end
			SS.Bridge:ReadBindings(true)
			-- backtick = rotation on/off.  Bindings.xml gives it as the
			-- default key; this covers a key that is currently unbound.
			local okA, action = pcall(GetBindingAction, "`")
			if okA and (action == nil or action == "") then
				pcall(SetBinding, "`", "SS2_TOGGLE")
				pcall(SaveBindings, 2)
			end
		end
		if SS.Panel then SS.Panel:Init() end
		msg(string.format("v%s loaded. ` toggles, /ss for commands.", SS.version))
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- one automatic "why" snapshot per fight, 1.5 s in (the beacon and the
		-- cast state have settled by then); stored in SS.db.whyReport
		if SS.WhyReport and not SS.whyPending and (not SS.whyAutoAt or GetTime() - SS.whyAutoAt > 20) then
			SS.whyAutoAt = GetTime()
			SS.whyPending = GetTime() + 1.5
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		-- Rebinding only works out of combat; refresh after every fight.
		SS.rebindPending = false
		if SS.Bridge.SetupEMacro then SS.Bridge:SetupEMacro() end
		SS.Bridge:ReadBindings(true)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, castGUID, spellID = ...
		if unit == "player" then
			-- any successful player cast proves the reader is pressing keys
			-- (spellID is secret in combat, so the time is kept on its own)
			SS.LastCast = GetTime()
			if spellID and not (issecretvalue and issecretvalue(spellID)) then
				SS.CastTimes[spellID] = GetTime()
				log("cast " .. tostring(C_Spell.GetSpellName(spellID)) .. " (" .. tostring(spellID) .. ")")
			end
		end
	end
end)

-- ── Slash commands ───────────────────────────────────────────────────────
local function statusReport()
	msg("enabled=" .. tostring(SS.enabled) .. "  trigger=" .. tostring(SS.Bridge.index)
		.. "  bound=" .. tostring(SS.Bridge.boundCount or 0)
		.. "  inCombat=" .. tostring(InCombatLockdown()))
end

local function checkReport()
	local rot = SS.Rotation and SS.Rotation.Active()
	msg("── rotation: " .. tostring(rot and rot.name or "?") .. " ──")
	for i, trig in ipairs(SS.Triggers) do
		local ok, res = pcall(trig.Entry and SS.Rotation.EvalEntry or function() return false end, trig.Entry)
		local key = SS.Bridge.KeyFor(i)
		local r = SS.Bridge.read and SS.Bridge.read[i]
		msg(string.format("%2d %-20s %-5s key=%-9s (%s)  %s", i, trig.Name,
			(ok and res) and "ON" or (ok and "off" or "ERR"), tostring(key),
			tostring(r and r.src or "-"),
			trig.Entry and SS.Rotation.CondSummary(trig.Entry) or ""))
	end
	statusReport()
end

local function dumpReport()
	msg("── spellbook ──")
	local lines = {}
	local ok, numLines = pcall(C_SpellBook.GetNumSpellBookSkillLines)
	if ok and numLines then
		for li = 1, numLines do
			local okL, info = pcall(C_SpellBook.GetSpellBookSkillLineInfo, li)
			if okL and info and not info.shouldHide then
				for j = 0, (info.numSpellBookItems or 0) - 1 do
					local slot = (info.itemIndexOffset or 0) + j + 1
					local okI, item = pcall(C_SpellBook.GetSpellBookItemInfo, slot, Enum.SpellBookSpellBank.Player)
					if okI and item and item.spellID then
						lines[#lines + 1] = string.format("%s|%s|%d%s", tostring(item.name), tostring(item.subName or ""), item.spellID, item.isPassive and "|P" or "")
					end
				end
			end
		end
	end
	msg("  (" .. #lines .. " items)")
	for _, l in ipairs(lines) do msg("  " .. l) end

	msg("── our spell IDs ──")
	local keys = {}
	for k in pairs(SS.Spells) do keys[#keys + 1] = k end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local id = SS.Spells[k]
		local known = SS.C.Known(id)
		local usable = SS.C.Usable(id)
		local r = select(2, pcall(C_Spell.IsSpellInRange, id, "target"))
		msg(string.format("%-18s %6d K=%s U=%s R=%s %s", k, id, known and "Y" or "-", usable and "Y" or "-", tostring(r), tostring(C_Spell.GetSpellName(id))))
	end
	msg("── our buff IDs (aura present?) ──")
	local bkeys = {}
	for k in pairs(SS.Buffs) do bkeys[#bkeys + 1] = k end
	table.sort(bkeys)
	for _, k in ipairs(bkeys) do
		local id = SS.Buffs[k]
		msg(string.format("%-18s %6d aura=%s", k, id, tostring(C_UnitAuras.GetPlayerAuraBySpellID(id) ~= nil)))
	end
end

local function testReport()
	msg("── secret-value probe (inCombat=" .. tostring(InCombatLockdown()) .. ") ──")
	local function probe(label, fn, ...)
		local ok, a = pcall(fn, ...)
		if not ok then
			msg(string.format("%-34s ERROR %s", label, tostring(a)))
		else
			local sec = (issecretvalue and issecretvalue(a)) and "SECRET" or "plain"
			msg(string.format("%-34s %-7s %s", label, sec, tostring(a)))
		end
	end
	probe("UnitHealth('player')", UnitHealth, "player")
	probe("UnitHealthMax('player')", UnitHealthMax, "player")
	probe("UnitPower('player')", UnitPower, "player")
	probe("UnitHealthPercent('player')", UnitHealthPercent, "player", true, CurveConstants and CurveConstants.ScaleTo100)
	probe("UnitPowerPercent('player')", UnitPowerPercent, "player", Enum.PowerType.Rage, true, CurveConstants and CurveConstants.ScaleTo100)
	probe("C_Spell.IsSpellUsable(ShieldSlam)", C_Spell.IsSpellUsable, SS.Spells.ShieldSlam)
	probe("C_Spell.IsSpellInRange(ShieldSlam)", C_Spell.IsSpellInRange, SS.Spells.ShieldSlam, "target")
	probe("C_UnitAuras.GetPlayerAuraBySpellID", C_UnitAuras.GetPlayerAuraBySpellID, SS.Spells.BattleShout)
	probe("UnitCastingInfo('target')", UnitCastingInfo, "target")
	probe("UnitIsUnit('player','target')", UnitIsUnit, "player", "target")
	probe("UnitAffectingCombat('player')", UnitAffectingCombat, "player")
	probe("UnitCanAttack('player','target')", UnitCanAttack, "player", "target")
end

-- ── /ss why: why is an entry (not) eligible? ─────────────────────────────
-- Prints every entry's per-condition result and, for spells, the raw API
-- answers (known / IsPlayerSpell / usable / insufficient / range / cooldown)
-- with any secret value called out as SECRET.  The whole report is also
-- stored in SS.db.whyReport so it survives a /reload and can be read from
-- the SavedVariables file.  An automatic (quiet) capture runs once per fight
-- on PLAYER_REGEN_DISABLED, so simply fighting records the in-combat answer.
local function secVal(v)
	if v == nil then return "nil" end
	if issecretvalue and issecretvalue(v) then return "SECRET" end
	return tostring(v)
end

-- spellbook spellIDs whose (plain, out-of-combat) name equals `name`
local function spellbookIDsNamed(name)
	local out = {}
	if not name then return out end
	local ok, numLines = pcall(C_SpellBook.GetNumSpellBookSkillLines)
	if not ok or not numLines then return out end
	for li = 1, numLines do
		local okL, info = pcall(C_SpellBook.GetSpellBookSkillLineInfo, li)
		if okL and info and not info.shouldHide then
			for j = 0, (info.numSpellBookItems or 0) - 1 do
				local slot = (info.itemIndexOffset or 0) + j + 1
				local okI, item = pcall(C_SpellBook.GetSpellBookItemInfo, slot, Enum.SpellBookSpellBank.Player)
				if okI and item and item.spellID and item.name == name then
					out[#out + 1] = item.spellID
				end
			end
		end
	end
	return out
end

-- /ss aura [spellID]: list the player's auras and (with an ID) what
-- C_UnitAuras.GetPlayerAuraBySpellID says about that spell -- the check the
-- "You have" / "You don't have" conditions use.
local function auraReport(rest)
	local id = tonumber((rest or ""):match("%d+"))
	msg("-- player auras --")
	local n = 0
	for i = 1, 64 do
		local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, nil)
		if not ok or not a then break end
		n = n + 1
		msg(string.format("  %2d %-8s %s  expire=%s", i, secVal(a.spellId),
			tostring(a.name), secVal(a.expirationTime)))
	end
	msg("  count=" .. n)
	if id then
		local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
		local res
		if not ok then
			res = "ERROR " .. tostring(a)
		elseif a then
			res = "aura, expire=" .. secVal(a.expirationTime)
		else
			res = "nil (not on the player)"
		end
		msg(string.format("GetPlayerAuraBySpellID(%d) -> %s", id, res))
	end
end

function SS.WhyReport(reason, quiet)
	local R = SS.Rotation
	local rot = R and R.Active()
	local lines = {}
	local function add(s)
		lines[#lines + 1] = s
		if not quiet then msg(s) end
	end
	local function flush()
		SS.db = SS.db or {}
		SS.db.whyReport = { at = date("%Y-%m-%d %H:%M:%S"), reason = tostring(reason), lines = lines }
		if quiet then
			msg("why report captured (" .. tostring(reason) .. ") -> /reload to save it")
		end
	end
	local okLv, lvl = pcall(UnitLevel, "player")
	local okSp, spec = pcall(GetSpecialization)
	add("── why (" .. tostring(reason or "manual") .. ") " .. date("%H:%M:%S")
		.. " inCombat=" .. tostring(InCombatLockdown())
		.. " level=" .. tostring(okLv and lvl or "?")
		.. " spec=" .. tostring(okSp and spec or "?") .. " ──")
	if not rot then add("no rotation"); flush(); return lines end
	for i, e in ipairs(rot.entries) do
		if i > R.MAX then break end
		local fails, conds = {}, {}
		for _, c in ipairs(e.conds or {}) do
			local ok, res = pcall(R.EvalCond, e, c)
			local pass = (ok and res) and true or false
			conds[#conds + 1] = c.type .. "=" .. (ok and (res and "Y" or "n") or "ERR")
			if not pass then fails[#fails + 1] = c.type end
		end
		local extra = ""
		if e.kind == "spell" and e.spellID then
			local id = e.spellID
			local okK, known = pcall(C_SpellBook.IsSpellKnown, id)
			local okP, ps = pcall(IsPlayerSpell, id)
			local okU, u, ins = pcall(C_Spell.IsSpellUsable, id)
			local okR, rng = pcall(C_Spell.IsSpellInRange, id, "target")
			local okC, cd = pcall(C_Spell.GetSpellCooldown, id)
			local cdTxt = "ERR"
			if okC then
				if type(cd) == "table" then
					cdTxt = secVal(cd.startTime) .. "/" .. secVal(cd.duration) .. " act=" .. secVal(cd.isActive)
				else
					cdTxt = secVal(cd)
				end
			end
			extra = string.format(" | known=%s playerSpell=%s usable=%s insuff=%s range=%s cd=%s",
				okK and secVal(known) or "ERR", okP and secVal(ps) or "ERR",
				okU and secVal(u) or "ERR", okU and secVal(ins) or "-",
				okR and secVal(rng) or "ERR", cdTxt)
		end
		if #fails > 0 and e.kind == "spell" then
			local ids = spellbookIDsNamed(e.name)
			if #ids > 0 then
				local same = false
				for _, sid in ipairs(ids) do if sid == e.spellID then same = true end end
				if not same then
					extra = extra .. " | spellbook ID for this name: " .. table.concat(ids, ",")
				end
			end
		end
		add(string.format("%2d %-20s %s%s%s", i, tostring(e.name or "?"),
			#fails == 0 and "PASS" or ("FAIL(" .. table.concat(fails, ",") .. ")"),
			extra, e.enabled == false and " [disabled]" or ""))
		add("     " .. table.concat(conds, " "))
	end
	flush()
	return lines
end

-- 12.x: the chat edit box looks commands up in hash_SlashCmdList, which is
-- only rebuilt from SlashCmdList's untainted portion. Register in both.
function SS.HandleSlash(input)
	local cmd, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()
	if cmd == "" or cmd == "status" then
		statusReport()
	elseif cmd == "on" then
		SS.SetEnabled(true)
	elseif cmd == "off" then
		SS.SetEnabled(false)
	elseif cmd == "toggle" then
		SS.SetEnabled(not SS.enabled)
	elseif cmd == "panel" then
		if SS.TogglePanel then SS.TogglePanel() end
	elseif cmd == "editor" or cmd == "ui" or cmd == "edit" then
		if SS.ShowEditor then SS.ShowEditor() end
	elseif cmd == "rotations" or cmd == "rotation" then
		if rest and rest ~= "" then
			local R = SS.Rotation
			local db = SS.db
			for i, rot in ipairs(db.rotations) do
				if rot.name:lower() == rest:lower() or tostring(i) == rest then
					db.active = i
					R.Changed()
					if SS.ShowEditor and SS.Editor then SS.Editor.Refresh() end
					msg("active rotation: " .. rot.name)
					return
				end
			end
			msg("no rotation called '" .. rest .. "'")
		else
			for i, rot in ipairs(SS.db.rotations) do
				msg(string.format("%s %d. %s (%d entries)", i == SS.db.active and "|cff40ff40>|r" or " ", i, rot.name, #rot.entries))
			end
		end
	elseif cmd == "bind" or cmd == "rebind" then
		-- re-read the player's key bindings now (also happens on UPDATE_BINDINGS)
		SS.Bridge:ReadBindings(true)
		msg("bindings re-read: " .. tostring(SS.Bridge.boundCount or 0) .. "/" .. #SS.Triggers .. " triggers have a key")
		for _, l in ipairs(SS.Bridge:BindingReport()) do msg(l) end
	elseif cmd == "bindall" then
		local ok, bound, failed = SS.Bridge:BindAll()
		msg("bindall: " .. tostring(bound) .. " ok, failed=" .. table.concat(failed or {}, ","))
	elseif cmd == "cc" then
		if SS.Cc then
			if (rest or ""):lower() == "list" then SS.Cc.DumpMobs() else SS.Cc.Dump() end
		end
	elseif cmd == "bad" then
		if SS.Cc then
			local sub = (rest or ""):lower()
			if sub == "list" then
				SS.Cc.DumpMobs()
			elseif sub == "clear" then
				SS.Cc.DB().bad = {}
				SS.Msg("bad spell list cleared")
			elseif sub ~= "" and tonumber(sub) then
				SS.Cc.MarkBad(tonumber(sub))
			else
				-- mark the spell the target is casting right now
				local cast = SS.Cc.TargetCast()
				if cast.casting and cast.spellID then
					local name = SS.Rotation and SS.Rotation.SpellInfo(cast.spellID)
					SS.Cc.MarkBad(cast.spellID, name)
				else
					SS.Msg("target is not casting (or the spell ID is secret) -- try /ss bad <spellID>")
				end
			end
		end
	elseif cmd == "aura" then
		auraReport(rest)
	elseif cmd == "why" then
		SS.WhyReport(rest ~= "" and rest or "manual", false)
	elseif cmd == "streamer" then
		if SS.Streamer then
			local sub = (rest or ""):lower()
			if sub == "lock" then
				SS.Streamer.ToggleLock()
			elseif sub == "reset" then
				SS.Streamer.ResetPos()
				SS.Msg("streamer recentred")
			else
				SS.Streamer.Toggle()
			end
		end
	elseif cmd == "check" then
		checkReport()
	elseif cmd == "dump" then
		dumpReport()
	elseif cmd == "test" then
		testReport()
	elseif cmd == "debug" then
		SS.debug = not SS.debug
		msg("debug=" .. tostring(SS.debug))
		if SS.debug then for _, l in ipairs(SS.log) do DEFAULT_CHAT_FRAME:AddMessage("  " .. l) end end
	elseif cmd == "beacon" then
		if SS.Beacon then
			SS.Beacon:Update()
			local keys = {}
			for k in pairs(SS.Beacon.values) do keys[#keys + 1] = k end
			table.sort(keys)
			for _, k in ipairs(keys) do msg("  " .. k .. " = " .. tostring(SS.Beacon.values[k])) end
		end
	elseif cmd == "bindings" then
		for _, l in ipairs(SS.Bridge:BindingReport()) do msg(l) end
	else
		msg("commands: editor | streamer [lock|reset] | why | cc [list] | bad [list|clear|<spellID>] | status | on | off | toggle | panel | rotation <name> | bind | check | dump | test | debug | bindings | beacon")
	end
end

local function slashDispatch(input)
	SS.HandleSlash(input)
end

SLASH_SOPHIESCRIPT2_1 = "/ss"
SLASH_SOPHIESCRIPT2_2 = "/sophiescript2"
SlashCmdList["SOPHIESCRIPT2"] = slashDispatch
if hash_SlashCmdList then
	hash_SlashCmdList["/SS"] = slashDispatch
	hash_SlashCmdList["/SOPHIESCRIPT2"] = slashDispatch
end
