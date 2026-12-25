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
