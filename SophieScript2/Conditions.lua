-- SophieScript2 / Conditions.lua
-- Secret-safe condition helpers. Every helper here is written so that a
-- "secret value" (opaque in-combat value added in WoW 12.0) can never reach
-- a comparison, arithmetic or string operation. When an API returns a secret
-- we treat the condition as unknown and fall back to a safe answer.

local SS = _G.SophieScript2
local C = {}
SS.C = C

local isSecret = issecretvalue or function() return false end

-- Call fn(...) and return its first results with secrets blanked out.
local function call(fn, ...)
	local ok, a, b = pcall(fn, ...)
	if not ok then return nil, nil end
	if a ~= nil and isSecret(a) then a = nil end
	if b ~= nil and isSecret(b) then b = nil end
	return a, b
end

-- True when the spell is learned by the player.
function C.Known(spellID)
	local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID)
	if not ok then return false end
	if known ~= nil and isSecret(known) then return false end
	return known == true
end

-- True when the spell is currently castable (learned, off cooldown, enough rage).
-- C_Spell.IsSpellUsable is documented as returning plain booleans in 12.x.
function C.Usable(spellID)
	-- IsSpellUsable returns true even for spells the player has not learned,
	-- so Known() is part of the gate.
	if not C.Known(spellID) then return false end
	local usable, insufficient = call(C_Spell.IsSpellUsable, spellID)
	if usable == nil then return false end
	if insufficient == true then return false end
	return usable == true
end

-- True when spell is usable AND the target is in range.
function C.UsableInRange(spellID, unit)
	if not C.Usable(spellID) then return false end
	local r = call(C_Spell.IsSpellInRange, spellID, unit or "target")
	return r == true
end

-- True when the player has a (non-hidden) aura with this spell ID.
-- Existence of the table is safe to test; fields inside it may be secret.
function C.Aura(spellID)
	local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
	if not ok then return false end
	return aura ~= nil
end

-- Health percentage (0..100) or nil if the value is secret / unavailable.
function C.HealthPct(unit)
	local curve = CurveConstants and CurveConstants.ScaleTo100
	local ok, v = pcall(UnitHealthPercent, unit or "player", true, curve)
	if not ok or v == nil or isSecret(v) or type(v) ~= "number" then return nil end
	return v
end

-- Power percentage (0..100) or nil if secret / unavailable.
function C.PowerPct(unit, powerType)
	local curve = CurveConstants and CurveConstants.ScaleTo100
	local ok, v = pcall(UnitPowerPercent, unit or "player", powerType or Enum.PowerType.Rage, true, curve)
	if not ok or v == nil or isSecret(v) or type(v) ~= "number" then return nil end
	return v
end

-- Target helpers (these are plain booleans, never secret).
function C.HasTarget()
	local ok, v = pcall(UnitExists, "target")
	return ok and v == true
end

function C.TargetAttackable()
	local ok, v = pcall(UnitCanAttack, "player", "target")
	if not ok or v ~= true then return false end
	local ok2, dead = pcall(UnitIsDead, "target")
	if ok2 and dead == true then return false end
	return true
end

-- UnitAffectingCombat is a plain (non-secret) boolean in 12.x, verified in
-- game with issecretvalue(UnitAffectingCombat('player')) == false.  Prefer it
-- over InCombatLockdown, which tracks the secure UI lockdown rather than the
-- player's combat state.
function C.InCombat()
	local ok, v = pcall(UnitAffectingCombat, "player")
	if ok and v == true then return true end
	return false
end

-- Time since we last saw UNIT_SPELLCAST_SUCCEEDED for this spell ID.
-- (Cast events are tracked in Core.lua. If the event's spellID arrives secret
-- the timestamp is not recorded and this returns a large number.)
function C.SinceCast(spellID)
	local t = SS.CastTimes and SS.CastTimes[spellID]
	if not t then return 1e9 end
	return GetTime() - t
end

function C.CastRecently(spellID, window)
	return C.SinceCast(spellID) < (window or 1.5)
end

-- True when `unit` has an aura with this spell ID (any index).  spellId
-- fields of the aura tables are plain numbers (see Beacon.lua), so this is
-- safe in combat.
function C.AuraOnUnit(unit, spellID)
	if not spellID or spellID == 0 then return false end
	for i = 1, 64 do
		local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, nil)
		if not ok or not a then break end
		local sid = a.spellId
		if sid ~= nil and not isSecret(sid) and sid == spellID then return true end
	end
	return false
end

-- True when any living party or raid member within 40 yards (other than the
-- player) does not have the aura.  Used for Battle Shout so it is refreshed
-- when a group member is missing it.  UnitInRange is the party/raid 40-yard
-- check; if it cannot be read the member counts as in range.
function C.PartyMissingAura(spellID)
	if not spellID or spellID == 0 then return false end
	local seen = {}
	local function missing(unit)
		if seen[unit] then return false end
		seen[unit] = true
		local ok, ex = pcall(UnitExists, unit)
		if not ok or ex ~= true then return false end
		local okS, same = pcall(UnitIsUnit, unit, "player")
		if okS and same == true then return false end
		local okD, dead = pcall(UnitIsDead, unit)
		if okD and dead == true then return false end
		local okG, ghost = pcall(UnitIsGhost, unit)
		if okG and ghost == true then return false end
		local okR, r = pcall(UnitInRange, unit)
		if okR and r ~= true then return false end
		return not C.AuraOnUnit(unit, spellID)
	end
	for i = 1, 4 do if missing("party" .. i) then return true end end
	for i = 1, 40 do if missing("raid" .. i) then return true end end
	return false
end

-- Number of attackable, living nameplates (plain: built from UnitCanAttack /
-- UnitIsDead).  Same list the beacon publishes as enemyCount.
function C.EnemyCount()
	local ok, list = pcall(C_NamePlate.GetNamePlates)
	if not ok or not list then return 0 end
	local n = 0
	for _, np in ipairs(list) do
		local unit = np.namePlateUnitToken
		if not unit then
			local okU, u = pcall(function() return np.UnitFrame and np.UnitFrame.unit end)
			if okU then unit = u end
		end
		if not unit then
			local okN, nm = pcall(np.GetName, np)
			if okN and type(nm) == "string" then
				unit = "nameplate" .. (nm:match("(%d+)$") or 0)
			end
		end
		if unit then
			local okC, can = pcall(UnitCanAttack, "player", unit)
			local okD, dead = pcall(UnitIsDead, unit)
			if okC and can == true and not (okD and dead == true) then n = n + 1 end
		end
	end
	return n
end

-- Melee range check for spells that report no range of their own.  In 12.x
-- C_Spell.IsSpellInRange returns nil for self-centred / cone abilities
-- (Thunder Clap 6343, Revenge 6572, Shockwave 46968) and even for Slam
-- (1464), while Shield Slam / Pummel / Taunt / Impending Victory report
-- plain true/false.  "Attack" (6603) is the universal melee-range probe;
-- Shield Slam is the backup.  Verified in game 2026-12-25 via /ss why.
function C.MeleeRange(unit)
	unit = unit or "target"
	local r = C.SpellInRange(6603, unit)
	if r ~= nil then return r == true end
	r = C.SpellInRange(23922, unit)
	if r ~= nil then return r == true end
	return false
end

-- Spell range check (spellID, unit).  nil when unknown.
function C.SpellInRange(spellID, unit)
	if not spellID or spellID == 0 then return nil end
	local ok, r = pcall(C_Spell.IsSpellInRange, spellID, unit or "target")
	if not ok then return nil end
	if isSecret(r) then return nil end
	return r
end

-- True when the unit exists and is not dead (plain booleans).
function C.UnitAlive(unit)
	local ok, ex = pcall(UnitExists, unit)
	if not ok or ex ~= true then return false end
	local okD, dead = pcall(UnitIsDead, unit)
	if okD and dead == true then return false end
	local okG, ghost = pcall(UnitIsGhost, unit)
	if okG and ghost == true then return false end
	return true
end

-- True when the spell is on cooldown right now.  C_Spell.GetSpellCooldown's
-- isActive is a plain boolean even in combat (the times are secret).
-- C_Spell.IsSpellUsable ignores cooldowns in 12.x, so this is the check.
function C.OnCooldown(spellID)
	if not spellID or spellID == 0 then return false end
	local ok, cd = pcall(C_Spell.GetSpellCooldown, spellID)
	if not ok or type(cd) ~= "table" then return false end
	local act = cd.isActive
	if act == nil or isSecret(act) then return false end
	return act == true
end

-- The "E" button logic (E is bound to the SS2_E macro, Bridge.SetupEMacro):
--   the mouseover if there is a living one, otherwise the target
--   friendly  -> Intervene
--   enemy     -> Shield Charge while it is off cooldown, else Charge
-- True only when that cast would work now (off cooldown and in range), so
-- the reader presses E only when it will actually land.
function C.ELogic()
	local S = SS.Spells or {}
	local unit
	if C.UnitAlive("mouseover") then unit = "mouseover"
	elseif C.UnitAlive("target") then unit = "target" end
	if not unit then return false end
	local okF, friend = pcall(UnitIsFriend, "player", unit)
	local friendly = okF and friend == true
	if not friendly then
		local okC, can = pcall(UnitCanAttack, "player", unit)
		if not (okC and can == true) then return false end
	end
	if friendly then
		local sid = S.Intervene
		if not sid or C.OnCooldown(sid) or not C.Usable(sid) then return false end
		return C.SpellInRange(sid, unit) ~= false
	end
	local sc = S.ShieldCharge
	if sc and not C.OnCooldown(sc) and C.Usable(sc) then
		return C.SpellInRange(sc, unit) ~= false
	end
	local ch = S.Charge
	if ch and not C.OnCooldown(ch) and C.Usable(ch) then
		return C.SpellInRange(ch, unit) ~= false
	end
	return false
end
