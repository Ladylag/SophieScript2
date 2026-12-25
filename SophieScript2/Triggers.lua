-- SophieScript2 / Triggers.lua
-- Protection Warrior rotation, in priority order. The first trigger whose
-- condition returns true is selected; its index is painted into the bridge
-- pixel and the AHK watcher presses the matching key.
--
-- Only secret-safe conditions (see Conditions.lua) are used here.

local SS = _G.SophieScript2
local C = SS.C
local S = SS.Spells
local B = SS.Buffs

local T = {}
SS.Triggers = T

local function add(def) T[#T + 1] = def end

-- ── Defensive / mitigation ────────────────────────────────────────────────
add{
	Name = "Shield Block", Spell = S.ShieldBlock, Group = "defensive",
	Cond = function()
		return C.InCombat() and C.Usable(S.ShieldBlock) and not C.Aura(B.ShieldBlock)
	end,
}
add{
	Name = "Ignore Pain", Spell = S.IgnorePain, Group = "defensive",
	Cond = function()
		return C.InCombat() and C.Usable(S.IgnorePain) and not C.Aura(B.IgnorePain)
	end,
}

-- ── Core damage rotation ─────────────────────────────────────────────────
add{
	Name = "Shield Slam", Spell = S.ShieldSlam, Group = "core",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.ShieldSlam)
	end,
}
add{
	Name = "Thunder Clap", Spell = S.ThunderClap, Group = "core",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.ThunderClap)
	end,
}
add{
	Name = "Revenge", Spell = S.Revenge, Group = "core",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.Revenge)
	end,
}
add{
	Name = "Execute", Spell = S.Execute, Group = "core",
	Cond = function()
		-- IsSpellUsable already reflects the Execute threshold / Sudden Death proc.
		return C.InCombat() and C.UsableInRange(S.Execute)
	end,
}

add{
	Name = "Slam", Spell = S.Slam, Group = "core",
	Cond = function()
		-- Filler when nothing better is available; IsSpellUsable already
		-- reflects the rage cost.
		return C.InCombat() and C.UsableInRange(S.Slam)
	end,
}

-- ── Interrupt ────────────────────────────────────────────────────────────
add{
	Name = "Pummel", Spell = S.Pummel, Group = "interrupt",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.Pummel)
	end,
}

-- ── Cooldowns ────────────────────────────────────────────────────────────
add{
	Name = "Thunderous Roar", Spell = S.ThunderousRoar, Group = "cooldown",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.ThunderousRoar)
	end,
}
add{
	Name = "Ravager", Spell = S.Ravager, Group = "cooldown",
	Cond = function()
		return C.InCombat() and C.Usable(S.Ravager) and C.TargetAttackable()
	end,
}
add{
	Name = "Avatar", Spell = S.Avatar, Group = "cooldown",
	Cond = function()
		return C.InCombat() and C.Usable(S.Avatar) and C.TargetAttackable()
	end,
}
add{
	Name = "Demoralizing Shout", Spell = S.DemoralizingShout, Group = "cooldown",
	Cond = function()
		return C.InCombat() and C.Usable(S.DemoralizingShout) and C.TargetAttackable()
	end,
}
add{
	Name = "Shockwave", Spell = S.Shockwave, Group = "cooldown",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.Shockwave)
	end,
}
add{
	Name = "Storm Bolt", Spell = S.StormBolt, Group = "cooldown",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.StormBolt)
	end,
}

-- ── Utility ──────────────────────────────────────────────────────────────
add{
	Name = "Impending Victory", Spell = S.ImpendingVictory, Group = "utility",
	Cond = function()
		if not C.InCombat() or not C.Usable(S.ImpendingVictory) then return false end
		local hp = C.HealthPct("player")
		if hp == nil then return true end -- health unknown (secret): use it when usable
		return hp < 70
	end,
}
add{
	Name = "Charge", Spell = S.Charge, Group = "utility",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.Charge) and C.HasTarget()
	end,
}
add{
	Name = "Taunt", Spell = S.Taunt, Group = "utility",
	Cond = function()
		return C.InCombat() and C.UsableInRange(S.Taunt) and C.TargetAttackable()
	end,
}
add{
	Name = "Battle Shout", Spell = S.BattleShout, Group = "utility",
	Cond = function()
		return C.InCombat() and C.Usable(S.BattleShout) and not C.Aura(B.BattleShout)
	end,
}
add{
	Name = "Defensive Stance", Spell = S.DefensiveStance, Group = "utility",
	Cond = function()
		return (not C.InCombat()) and C.Usable(S.DefensiveStance) and not C.Aura(B.DefensiveStance)
	end,
}

-- ── Target acquisition ───────────────────────────────────────────────────
add{
	Name = "Acquire Target", Spell = nil, Key = "Tab", Group = "target",
	Cond = function()
		return C.InCombat() and not C.HasTarget()
	end,
}

-- Evaluate the list and return the index of the first matching trigger
-- (or 0 when none match).
function SS.EvaluateTriggers()
	local disabled = SS.db and SS.db.disabled
	for i, trig in ipairs(T) do
		if not (disabled and disabled[i]) then
			local ok, res = pcall(trig.Cond)
			if ok and res then return i end
		end
	end
	return 0
end

-- Bitmask of every trigger whose *plain* conditions currently pass (bit i-1
-- for trigger i).  Published on the beacon so the external reader can apply
-- the secret-number thresholds (health %, rage) on top and pick the trigger.
-- 19 triggers -> fits exactly in a float32 (<= 2^24).
function SS.BuildMask()
	local disabled = SS.db and SS.db.disabled
	local mask = 0
	for i, trig in ipairs(T) do
		if not (disabled and disabled[i]) then
			local ok, res = pcall(trig.Cond)
			if ok and res then mask = mask + 2 ^ (i - 1) end
		end
	end
	return mask
end
