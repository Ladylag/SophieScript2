-- SophieScript2 / Cc.lua
--
-- Crowd-control / interrupt intelligence.
--
-- The "castingInterruptible" condition (Rotation.lua) answers one question:
--   should THIS entry's interrupt or stun be used on the target right now?
--
-- Rules (Sophie, 2026-12-26):
--   * target is casting (or channelling) a spell;
--   * the spell is interruptible (not flagged "notInterruptible"; the flag
--     comes from UnitCastingInfo / UnitChannelInfo, and when that is a secret
--     boolean it is remembered per spell in the DB the first time it is seen
--     plain -- out of combat or when the game allows it);
--   * an interrupt entry (Pummel) is allowed while the cast is interruptible
--     AND in the right part of the cast: a cast only in its last 1.25 s, a
--     channel from 0.25 s after it starts (see Cc.PummelTimingOK);
--     a stun entry (Shockwave / Storm Bolt) is only allowed when the mob is
--     NOT crowd-control immune AND Pummel is on cooldown (or the cast is not
--     interruptible by Pummel at all);
--   * "hold the interrupt for a really bad spell": if the current cast is a
--     spell marked BAD, use it; otherwise, if any nearby living enemy has a
--     bad spell in its repertoire, hold (so the interrupt is saved for it).
--
-- The mob database is organic: it is built from what we meet in the game.
--   cc.mobs[name] = { npc = id, immune = true/false,
--                     spells = { [spellID] = times seen }, last = time }
--   cc.bad[spellID] = true        -- /ss bad  marks the target's current cast
--   cc.notInterruptible[spellID] = true
-- It is stored in SavedVariables (SS.db.cc) and can be seeded from
-- SS.CcData (a generated table: { mobs = { [name] = { immune = bool,
-- bad = bool } } }) when one is shipped.
--
-- Commands: /ss cc (what the condition sees right now), /ss cc list (learned
-- mobs), /ss bad (mark the target's current cast as a must-interrupt spell),
-- /ss bad list, /ss bad clear.

local SS = _G.SophieScript2
local R = SS.Rotation

local Cc = {}
SS.Cc = Cc

local isSecret = issecretvalue or function() return false end

Cc.STUNS = { [46968] = true, [107570] = true }   -- Shockwave, Storm Bolt
Cc.INTERRUPT = 6552                              -- Pummel
Cc.PUMMEL = 6552

-- Pummel timing (Sophie, 2026-12-26):
--   a cast    -> only in its last 1.25 s (so the interrupt lands before the
--                spell finishes, not at the start of a long cast)
--   a channel -> at least 0.25 s after it starts (a channel that is kicked
--                immediately can resume; waiting avoids that) and no upper
--                limit (the channel runs until interrupted)
Cc.PUMMEL_CAST_WINDOW = 1.25
Cc.PUMMEL_CHANNEL_DELAY = 0.25

-- Spell Reflect: an enemy's single-target spell on the player that will land
-- within this many seconds
Cc.REFLECT_WINDOW = 0.5

local MAX_MOBS = 400
local MAX_SPELLS_PER_MOB = 40

-- db ------------------------------------------------------------------------

function Cc.DB()
	SS.db = SS.db or {}
	local cc = SS.db.cc
	if type(cc) ~= "table" then cc = {}; SS.db.cc = cc end
	cc.mobs = cc.mobs or {}
	cc.bad = cc.bad or {}
	cc.notInterruptible = cc.notInterruptible or {}
	return cc
end

local function seedMob(name)
	local s = SS.CcData and SS.CcData.mobs and SS.CcData.mobs[name]
	return s
end

local function newMob(name, npc)
	local cc = Cc.DB()
	local n = 0
	for _ in pairs(cc.mobs) do n = n + 1 end
	if n >= MAX_MOBS then
		-- evict the least recently seen mob
		local oldestName, oldest = nil, math.huge
		for k, v in pairs(cc.mobs) do
			if (v.last or 0) < oldest then oldest = v.last or 0; oldestName = k end
		end
		if oldestName then cc.mobs[oldestName] = nil end
	end
	local rec = { name = name, npc = npc, spells = {}, last = GetTime() }
	cc.mobs[name] = rec
	return rec
end

local function mobRec(name, create)
	if not name then return nil end
	local cc = Cc.DB()
	local rec = cc.mobs[name]
	if not rec and create then rec = newMob(name) end
	return rec
end

function Cc.NpcIDFromGUID(guid)
	if type(guid) ~= "string" then return nil end
	local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
	return tonumber(id)
end

-- learn ---------------------------------------------------------------------

-- A mob cast a spell (UNIT_SPELLCAST_START / CHANNEL_START).
function Cc.RecordCast(unit, spellID)
	if not unit or unit == "player" or unit == "pet" then return end
	if isSecret(spellID) or type(spellID) ~= "number" then return end
	local ok, name = pcall(UnitName, unit)
	if not ok or type(name) ~= "string" or isSecret(name) then return end
	local rec = mobRec(name, true)
	rec.last = GetTime()
	if not rec.npc then
		local okG, guid = pcall(UnitGUID, unit)
		if okG and type(guid) == "string" then rec.npc = Cc.NpcIDFromGUID(guid) end
	end
	if rec.spells[spellID] then
		rec.spells[spellID] = rec.spells[spellID] + 1
	else
		local n = 0
		for _ in pairs(rec.spells) do n = n + 1 end
		if n < MAX_SPELLS_PER_MOB then rec.spells[spellID] = 1 end
	end
end

-- remember whether a spell is flagged "not interruptible" (only call when the
-- value was plain)
function Cc.NoteInterruptible(spellID, notInterruptible)
	if type(spellID) ~= "number" or isSecret(spellID) then return end
	local cc = Cc.DB()
	if notInterruptible == true then
		cc.notInterruptible[spellID] = true
	elseif notInterruptible == false then
		cc.notInterruptible[spellID] = nil
	end
end

function Cc.NoteImmune(name, immune)
	if type(name) ~= "string" or name == "" then return end
	local rec = mobRec(name, true)
	if rec.immune ~= immune then
		rec.immune = immune
		rec.last = GetTime()
	end
end

function Cc.MarkBad(spellID, name)
	if type(spellID) ~= "number" then return false end
	local cc = Cc.DB()
	if cc.bad[spellID] then
		cc.bad[spellID] = nil
		SS.Msg("no longer a bad spell: " .. tostring(cc.badNames and cc.badNames[spellID] or spellID))
		return false
	end
	cc.bad[spellID] = true
	cc.badNames = cc.badNames or {}
	if name then cc.badNames[spellID] = name end
	SS.Msg("bad spell marked: " .. tostring(name or spellID) .. " (" .. tostring(spellID) .. ")")
	return true
end

-- queries -------------------------------------------------------------------

function Cc.MobImmune(name)
	if not name then return false end
	local rec = Cc.DB().mobs[name]
	if rec and rec.immune ~= nil then return rec.immune == true end
	local s = seedMob(name)
	if s and s.immune ~= nil then return s.immune == true end
	return false
end

function Cc.MobHasBadSpells(name)
	if not name then return false end
	local cc = Cc.DB()
	local rec = cc.mobs[name]
	if rec and rec.spells then
		for sid in pairs(rec.spells) do
			if cc.bad[sid] then return true end
		end
	end
	local s = seedMob(name)
	if s and s.bad then return true end
	return false
end

function Cc.SpellOnCooldown(spellID)
	local ok, cd = pcall(C_Spell.GetSpellCooldown, spellID)
	if ok and type(cd) == "table" and cd.isActive ~= nil then
		local okA, a = pcall(function() return cd.isActive == true end)
		if okA and not isSecret(a) then return a == true end
	end
	return false
end

-- Is the target casting/channelling?  name is only tested for truthiness (a
-- secret non-boolean may be tested), the other fields are read only when
-- they are not secret.
function Cc.TargetCast()
	local now = GetTime()
	if Cc._castAt and (now - Cc._castAt) < 0.05 then return Cc._cast end

	local out = { casting = false }
	local ok, name, _, _, startMs, endMs, _, _, ni, sid = pcall(UnitCastingInfo, "target")
	if ok and name then
		out.casting = true
		out.channel = false
	else
		local ok2, name2, _, _, s2, e2, _, ni2, sid2 = pcall(UnitChannelInfo, "target")
		if ok2 and name2 then
			out.casting = true
			out.channel = true
			startMs, endMs, ni, sid = s2, e2, ni2, sid2
		end
	end
	if out.casting then
		if sid ~= nil and not isSecret(sid) and type(sid) == "number" then out.spellID = sid end
		if ni ~= nil and not isSecret(ni) then out.notInterruptible = (ni == true) end
		if type(endMs) == "number" and not isSecret(endMs) then out.endsAt = endMs / 1000 end
		if type(startMs) == "number" and not isSecret(startMs) then out.startedAt = startMs / 1000 end
		if out.spellID and out.notInterruptible ~= nil then
			Cc.NoteInterruptible(out.spellID, out.notInterruptible)
		end
	end
	Cc._cast, Cc._castAt = out, now
	return out
end

-- Pummel timing for the target's current cast/channel.  Unknown cast times
-- (secret in combat) are treated as OK so Pummel still fires.
function Cc.PummelTimingOK(cast)
	cast = cast or Cc.TargetCast()
	if not cast.casting then return false end
	local now = GetTime()
	if cast.channel then
		if not cast.startedAt then return true end
		return (now - cast.startedAt) >= Cc.PUMMEL_CHANNEL_DELAY
	end
	if not cast.endsAt then return true end
	return (cast.endsAt - now) <= Cc.PUMMEL_CAST_WINDOW
end

-- true when the current cast can be interrupted by a real interrupt (Pummel)
function Cc.CastInterruptible(cast)
	cast = cast or Cc.TargetCast()
	if not cast.casting then return false end
	if cast.notInterruptible ~= nil then return not cast.notInterruptible end
	if cast.spellID and Cc.DB().notInterruptible[cast.spellID] then return false end
	return true
end

-- any living attackable enemy around (target or nameplate) with a bad spell?
function Cc.BadCasterNearby()
	local now = GetTime()
	if Cc._badAt and (now - Cc._badAt) < 0.1 then return Cc._bad end
	local names = {}
	local okN, tn = pcall(UnitName, "target")
	if okN and type(tn) == "string" and not isSecret(tn) then names[#names + 1] = tn end
	local ok, list = pcall(C_NamePlate.GetNamePlates)
	if ok and list then
		for _, np in ipairs(list) do
			local unit = np.namePlateUnitToken
			if not unit then
				local okU, u = pcall(function() return np.UnitFrame and np.UnitFrame.unit end)
				if okU then unit = u end
			end
			if unit then
				local okC, can = pcall(UnitCanAttack, "player", unit)
				local okD, dead = pcall(UnitIsDead, unit)
				if okC and can == true and not (okD and dead == true) then
					local okN2, n = pcall(UnitName, unit)
					if okN2 and type(n) == "string" and not isSecret(n) then names[#names + 1] = n end
				end
			end
		end
	end
	local bad = false
	for _, n in ipairs(names) do
		if Cc.MobHasBadSpells(n) then bad = true; break end
	end
	Cc._bad, Cc._badAt = bad, now
	return bad
end

-- Spell Reflect ---------------------------------------------------------------
--
-- "An enemy is casting a single-target spell on me and it will land within
-- 0.5 s."  Who a cast is aimed at is not in UnitCastingInfo, so it comes from
-- two places:
--   * COMBAT_LOG_EVENT_UNFILTERED SPELL_CAST_START, which carries the caster
--     and the destination GUID (recorded per caster in Cc.castDest);
--   * the caster's own target (UnitIsUnit(unit .. "target", "player")), which
--     also covers a cast that started before the combat log was registered.
-- The cast's remaining time is UnitCastingInfo/UnitChannelInfo endTimeMs.

Cc.castDest = {}

local function noteCastDest(srcGUID, destGUID, spellID)
	if type(srcGUID) ~= "string" or type(destGUID) ~= "string" then return end
	local now = GetTime()
	Cc.castDest[srcGUID] = { dest = destGUID, spell = spellID, at = now }
	local n, oldestKey, oldest = 0, nil, math.huge
	for k, v in pairs(Cc.castDest) do
		n = n + 1
		if (v.at or 0) < oldest then oldest = v.at or 0; oldestKey = k end
	end
	if n > 60 and oldestKey then Cc.castDest[oldestKey] = nil end
end

-- attackable, living units around the player: the target and every nameplate
local function enemyUnits()
	local units, seen = {}, {}
	local function add(u)
		if u and not seen[u] then seen[u] = true; units[#units + 1] = u end
	end
	add("target")
	local ok, list = pcall(C_NamePlate.GetNamePlates)
	if ok and list then
		for _, np in ipairs(list) do
			local unit = np.namePlateUnitToken
			if not unit then
				local okU, u = pcall(function() return np.UnitFrame and np.UnitFrame.unit end)
				if okU then unit = u end
			end
			if unit then add(unit) end
		end
	end
	local out = {}
	for _, u in ipairs(units) do
		local okC, can = pcall(UnitCanAttack, "player", u)
		local okD, dead = pcall(UnitIsDead, u)
		if okC and can == true and not (okD and dead == true) then out[#out + 1] = u end
	end
	return out
end

-- When the unit's current cast/channel ends (GetTime seconds), or nil.
-- A secret endTimeMs (in combat) reads as nil.
function Cc.UnitCastEndsAt(unit)
	local ok, name, _, _, _, endMs = pcall(UnitCastingInfo, unit)
	if not (ok and name) then
		local ok2, name2, _, _, _, e2 = pcall(UnitChannelInfo, unit)
		if ok2 and name2 then endMs = e2 else return nil end
	end
	if type(endMs) == "number" and not isSecret(endMs) then return endMs / 1000 end
	return nil
end

-- true when an enemy is casting a single-target spell on the player that
-- will finish within Cc.REFLECT_WINDOW seconds
function Cc.SpellReflectOK()
	local now = GetTime()
	local okP, pguid = pcall(UnitGUID, "player")
	if not okP or type(pguid) ~= "string" then pguid = nil end
	for _, unit in ipairs(enemyUnits()) do
		local onMe = false
		local okG, guid = pcall(UnitGUID, unit)
		if okG and type(guid) == "string" and pguid then
			local rec = Cc.castDest[guid]
			if rec and rec.dest == pguid and (now - (rec.at or 0)) <= 15 then onMe = true end
		end
		if not onMe then
			local okU, same = pcall(UnitIsUnit, unit .. "target", "player")
			if okU and same == true then onMe = true end
		end
		if onMe then
			local endsAt = Cc.UnitCastEndsAt(unit)
			if endsAt then
				local left = endsAt - now
				if left > -0.05 and left <= Cc.REFLECT_WINDOW then return true end
			end
		end
	end
	return false
end

-- the condition -------------------------------------------------------------

-- Evaluate "casting interruptible spell" for entry e.
function Cc.InterruptOK(e)
	local cast = Cc.TargetCast()
	if not cast.casting then return false end

	local sid
	if e then
		if e.kind == "spell" then sid = e.spellID
		elseif e.kind == "macro" and R and R.MacroSpellID then sid = R.MacroSpellID(e.macro) end
	end
	local isStun = sid and Cc.STUNS[sid] or false
	local interruptible = Cc.CastInterruptible(cast)

	if isStun then
		local okN, tname = pcall(UnitName, "target")
		if okN and type(tname) == "string" and Cc.MobImmune(tname) then return false end
		if interruptible and not Cc.SpellOnCooldown(Cc.PUMMEL) then return false end
	else
		if not interruptible then return false end
		-- Pummel itself: cast -> last 1.25 s only; channel -> 0.25 s in
		if sid == Cc.PUMMEL and not Cc.PummelTimingOK(cast) then return false end
	end

	-- hold for a really bad spell
	local cc = Cc.DB()
	local bad = cast.spellID ~= nil and cc.bad[cast.spellID] == true
	if not bad and Cc.BadCasterNearby() then return false end
	return true
end

-- events --------------------------------------------------------------------

local ev = CreateFrame("Frame")
ev:RegisterEvent("UNIT_SPELLCAST_START")
ev:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")

-- COMBAT_LOG_EVENT_UNFILTERED is a protected event: registering it while the
-- UI is locked (i.e. a /reload in combat) is blocked by the game and pops
-- up "SophieScript2 has been blocked from an action only available to the
-- Blizzard UI".  So it is registered out of combat only, and again when a
-- fight ends if it was not registered yet.
local clogRegistered = false
local function registerCombatLog()
	if clogRegistered then return true end
	if InCombatLockdown() then return false end
	local ok = pcall(ev.RegisterEvent, ev, "COMBAT_LOG_EVENT_UNFILTERED")
	if ok then clogRegistered = true end
	return ok
end
registerCombatLog()

ev:SetScript("OnEvent", function(self, event, ...)
	if event == "PLAYER_REGEN_ENABLED" then
		registerCombatLog()
	elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
		local unit, _, spellID = ...
		Cc.RecordCast(unit, spellID)
	elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
		local ok, _, sub, _, srcGUID, _, _, _, destGUID, destName, _, _, spellID, _, _, missType =
			pcall(CombatLogGetCurrentEventInfo)
		if not ok then return end
		if Cc._pguid == nil then
			local okG, g = pcall(UnitGUID, "player")
			Cc._pguid = (okG and type(g) == "string") and g or false
		end
		if sub == "SPELL_CAST_START" then
			noteCastDest(srcGUID, destGUID, spellID)
		end
		if Cc._pguid and srcGUID == Cc._pguid and spellID and Cc.STUNS[spellID] then
			if sub == "SPELL_MISSED" and missType == "IMMUNE" then
				Cc.NoteImmune(destName, true)
			elseif sub == "SPELL_AURA_APPLIED" then
				Cc.NoteImmune(destName, false)
			end
		end
	end
end)

-- diagnostics ---------------------------------------------------------------

local function spellName(id)
	if not id then return "?" end
	local name = R and R.SpellInfo(id)
	return name and (name .. " (" .. id .. ")") or tostring(id)
end

function Cc.Dump()
	local cc = Cc.DB()
	local cast = Cc.TargetCast()
	local okN, tname = pcall(UnitName, "target")
	local name = (okN and type(tname) == "string") and tname or "?"
	SS.Msg("── cc: " .. name .. " ──")
	SS.Msg(string.format("  cast: casting=%s channel=%s spell=%s notInterruptible=%s",
		tostring(cast.casting), tostring(cast.channel == true),
		cast.spellID and spellName(cast.spellID) or "?",
		tostring(cast.notInterruptible)))
	local rawOk, rawName, _, _, _, _, _, rawNi, rawSid = pcall(UnitCastingInfo, "target")
	if rawOk and rawName then
		SS.Msg(string.format("  raw cast: notInterruptible secret=%s castingSpellID secret=%s",
			tostring(rawNi ~= nil and isSecret(rawNi) or false),
			tostring(rawSid ~= nil and isSecret(rawSid) or false)))
	end
	local rec = cc.mobs[name]
	SS.Msg(string.format("  mob: immune=%s badSpells=%s learned=%s",
		tostring(Cc.MobImmune(name)), tostring(Cc.MobHasBadSpells(name)),
		rec and "yes" or "no"))
	if rec then
		local ids = {}
		for sid, n in pairs(rec.spells) do ids[#ids + 1] = string.format("%s x%d%s", spellName(sid), n, cc.bad[sid] and " [BAD]" or "") end
		table.sort(ids)
		SS.Msg("  casts: " .. (#ids > 0 and table.concat(ids, ", ") or "(none recorded)"))
	end
	SS.Msg(string.format("  interruptible=%s pummelReady=%s badCasterNearby=%s",
		tostring(Cc.CastInterruptible(cast)), tostring(not Cc.SpellOnCooldown(Cc.PUMMEL)),
		tostring(Cc.BadCasterNearby())))
	-- Pummel timing: cast -> last 1.25 s, channel -> 0.25 s in
	local now = GetTime()
	local timing
	if cast.casting then
		if cast.channel then
			timing = string.format("channel, %.2fs in (need >= %.2fs) -> %s",
				cast.startedAt and (now - cast.startedAt) or -1, Cc.PUMMEL_CHANNEL_DELAY,
				tostring(Cc.PummelTimingOK(cast)))
		else
			timing = string.format("cast, %.2fs left (need <= %.2fs) -> %s",
				cast.endsAt and (cast.endsAt - now) or -1, Cc.PUMMEL_CAST_WINDOW,
				tostring(Cc.PummelTimingOK(cast)))
		end
	end
	SS.Msg("  pummel timing: " .. (timing or "(not casting)")
		.. string.format("  [cast times %s]", (cast.casting and (cast.endsAt == nil and cast.startedAt == nil))
			and "SECRET/unknown" or "plain"))
	-- Spell Reflect: incoming single-target spell on the player within 0.5 s
	local okT, same = pcall(UnitIsUnit, "targettarget", "player")
	SS.Msg(string.format("  reflect: incomingWithin%.2fs=%s  target-is-casting-at-me=%s  targetCastEnds=%s",
		Cc.REFLECT_WINDOW, tostring(Cc.SpellReflectOK()), tostring(okT and same == true),
		tostring(Cc.UnitCastEndsAt("target"))))
end

function Cc.DumpMobs()
	local cc = Cc.DB()
	local lines = {}
	for name, rec in pairs(cc.mobs) do
		local n = 0
		for _ in pairs(rec.spells) do n = n + 1 end
		lines[#lines + 1] = string.format("%-28s immune=%-5s spells=%d%s", name,
			tostring(rec.immune), n, Cc.MobHasBadSpells(name) and " [BAD]" or "")
	end
	table.sort(lines)
	SS.Msg("── cc mobs (" .. #lines .. ") ──")
	for i = 1, math.min(#lines, 40) do SS.Msg("  " .. lines[i]) end
	local bad = {}
	for sid, v in pairs(cc.bad) do if v then bad[#bad + 1] = spellName(sid) end end
	table.sort(bad)
	SS.Msg("── bad spells (" .. #bad .. "): " .. table.concat(bad, ", ") .. " ──")
end
