-- SophieScript2 / Triggers.lua
-- The active rotation as a trigger list.  The entries themselves live in
-- SavedVariables (see Rotation.lua / Editor.lua); this file only turns them
-- into SS.Triggers and evaluates them.
--
-- SS.Triggers[i] = { Name, Spell, Item, Macro, Key, Entry }
-- Entry.conds are ANDed.  Conditions the addon can see (combat, target,
-- usable, range, auras, enemy count, cast time) are evaluated here; the
-- secret ones (health %, rage) are published on the beacon per entry and
-- evaluated by the external reader.

local SS = _G.SophieScript2
local R = SS.Rotation

-- Rebuild SS.Triggers from the active rotation (called at login and after
-- every edit).
R.Rebuild()

-- Index of the first entry that passes every condition (0 = none).  Used by
-- the status panel; the reader makes the real decision from the mask.
function SS.EvaluateTriggers()
	for i, trig in ipairs(SS.Triggers) do
		if trig.Entry and R.EvalEntry(trig.Entry) then return i end
	end
	return 0
end

-- Bitmask of every entry whose addon-side conditions currently pass (bit i-1
-- for entry i).  Published on the beacon; the reader applies the secret
-- thresholds and cooldown gating on top.  24 entries fit exactly in a
-- float32 (<= 2^24).
function SS.BuildMask()
	local mask = 0
	for i, trig in ipairs(SS.Triggers) do
		if trig.Entry and R.EvalEntry(trig.Entry) then
			mask = mask + 2 ^ (i - 1)
		end
	end
	return mask
end
