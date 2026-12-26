-- SophieScript2 / Rotation.lua
--
-- The rotation data model.  A rotation is plain data (SavedVariables, edited
-- by Editor.lua):
--
--   rotation = { name = "Prot Warrior", entries = { entry, entry, ... } }
--
--   entry = {
--     id = 12,                       -- stable id (copy/paste/selection)
--     kind = "spell"|"item"|"macro"|"key",
--     spellID = 23922,               -- kind spell
--     itemID  = 190456,              -- kind item
--     macro   = "My Macro",          -- kind macro
--     key     = "Tab",               -- kind key (a fixed key press, e.g. Tab)
--     name    = "Shield Slam",       -- display name (cached: names are secret in combat)
--     icon    = 134951,              -- icon texture / fileID (cached)
--     enabled = true,
--     conds   = { { type = "inCombat" }, { type = "hpBelow", n = 70 }, ... },
--   }
--
-- Every condition in `conds` must pass (AND) for the entry to be eligible.
-- Conditions marked reader=true (health %, rage) cannot be evaluated by the
-- addon in combat (secret numbers) -- they are published on the beacon per
-- entry and evaluated by the external reader instead.
--
-- The entry list is capped at R.MAX (24): the beacon's `mask` channel is a
-- float32 bitmask (exact up to 2^24).

local SS = _G.SophieScript2
local R = {}
SS.Rotation = R

R.MAX = 24

-- condition catalogue -------------------------------------------------------
R.CONDS = {
	{ id = "inCombat",     label = "In combat" },
	{ id = "outOfCombat",  label = "Out of combat" },
	{ id = "hasTarget",    label = "Has a target" },
	{ id = "noTarget",     label = "No target" },
	{ id = "targetEnemy",  label = "Target attackable" },
	{ id = "usable",       label = "Spell usable" },
	{ id = "inRange",      label = "Target in range" },
	{ id = "auraPlayer",   label = "You have",         kind = "spell" },
	{ id = "noAuraPlayer", label = "You don't have",   kind = "spell" },
	-- a living party/raid member within 40 yards (not the player) lacks the
	-- aura: for Battle Shout, so it is refreshed when someone is missing it
	{ id = "auraMissingParty", label = "Party member missing", kind = "spell" },
	{ id = "auraTarget",   label = "Target has",       kind = "spell" },
	{ id = "noAuraTarget", label = "Target doesn't have", kind = "spell" },
	{ id = "enemiesMin",   label = "At least N enemies", kind = "num", min = 1, max = 10, default = 2 },
	{ id = "hpBelow",      label = "Health below",     kind = "num", min = 1, max = 100, default = 70, suffix = "%", reader = true },
	{ id = "hpAbove",      label = "Health above",     kind = "num", min = 1, max = 100, default = 50, suffix = "%", reader = true },
	{ id = "rageAtLeast",  label = "Rage at least",    kind = "num", min = 1, max = 200, default = 30, reader = true },
	{ id = "rageBelow",    label = "Rage below",       kind = "num", min = 1, max = 200, default = 40, reader = true },
	{ id = "castRecently", label = "Cast within",      kind = "num", min = 1, max = 60, default = 5, suffix = "s" },
	-- true while the aura is missing OR has N seconds or less left, so a
	-- buff like Shield Block can be refreshed just before it falls off.
	-- Evaluated by the reader (expirationTime is secret in combat).
	{ id = "auraExpiresSoon", label = "Aura expires within", kind = "spellnum", min = 1, max = 30, default = 3, suffix = "s", reader = true },
	-- the whole CC / interrupt logic (Cc.lua): target is casting an
	-- interruptible spell, holding for a "bad" spell when one is nearby, and
	-- for a stun entry (Shockwave / Storm Bolt) the mob must not be CC immune
	-- and Pummel must be on cooldown
	{ id = "castingInterruptible", label = "Casting interruptible spell" },
	-- the E button (Conditions.ELogic): mouseover/target friendly ->
	-- Intervene, enemy -> Shield Charge, else Charge.  True only when that
	-- cast would land, so the entry is pressed exactly when E does something
	{ id = "eTarget", label = "E: intervene / charge" },
	-- an enemy is casting a single-target spell on the player that will land
	-- within 0.5 s (Cc.SpellReflectOK): put this on Spell Reflect
	{ id = "spellReflect", label = "Incoming spell 0.5s" },
}
R.COND = {}
for _, c in ipairs(R.CONDS) do R.COND[c.id] = c end

-- plain helpers -------------------------------------------------------------

local isSecret = issecretvalue or function() return false end
local function plain(v)
	if v == nil or isSecret(v) then return nil end
	return v
end

-- Spell name / icon / ID lookup that never touches a secret value.
function R.SpellInfo(spellID)
	if not spellID then return nil, nil end
	local name, icon
	local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
	if ok and type(info) == "table" then
		name = plain(info.name)
		icon = plain(info.iconID)
	end
	if not name then
		local ok2, n, _, i = pcall(GetSpellInfo, spellID)
		if ok2 then
			name = plain(n) or name
			icon = plain(i) or icon
		end
	end
	if not icon then
		local ok3, t = pcall(C_Spell.GetSpellTexture, spellID)
		if ok3 then icon = plain(t) end
	end
	return name, icon
end

function R.ItemInfo(itemID)
	if not itemID then return nil, nil end
	local name, icon
	local ok, n = pcall(C_Item.GetItemNameByID, itemID)
	if ok then name = plain(n) end
	local ok2, i = pcall(C_Item.GetItemIconByID, itemID)
	if ok2 then icon = plain(i) end
	if not name or not icon then
		local ok3, n2, _, _, _, _, _, _, _, i2, _, _, id2 = pcall(GetItemInfo, itemID)
		if ok3 then
			name = name or plain(n2)
			icon = icon or plain(i2)
			if not itemID and type(id2) == "number" then itemID = id2 end
		end
	end
	return name, icon
end

function R.MacroInfo(macroName)
	if not macroName then return nil, nil, nil end
	local ok, idx = pcall(GetMacroIndexByName, macroName)
	if not ok or not idx or idx == 0 then return nil, nil, nil end
	local ok2, name, icon = pcall(GetMacroInfo, idx)
	if not ok2 then return nil, nil, idx end
	return plain(name) or macroName, plain(icon), idx
end

-- Spell ID an item or macro stands for (0 when none).  Used for cooldowns,
-- "usable" checks and the beacon's spell<i> channel.
function R.MacroSpellID(macroName)
	local ok, idx = pcall(GetMacroIndexByName, macroName)
	if not ok or not idx or idx == 0 then return nil end
	local ok2, sid = pcall(GetMacroSpell, idx)
	if ok2 and type(sid) == "number" and sid > 0 then return sid end
	return nil
end

function R.MacroItemID(macroName)
	local ok, idx = pcall(GetMacroIndexByName, macroName)
	if not ok or not idx or idx == 0 then return nil end
	local ok2, item = pcall(GetMacroItem, idx)
	if ok2 and type(item) == "number" and item > 0 then return item end
	return nil
end

-- Fill in cached name/icon for an entry (safe to call any time).
function R.Hydrate(e)
	if not e then return e end
	if e.kind == "spell" then
		local name, icon = R.SpellInfo(e.spellID)
		if name then e.name = name end
		if icon then e.icon = icon end
		if not e.name then e.name = "Spell " .. tostring(e.spellID) end
	elseif e.kind == "item" then
		local name, icon = R.ItemInfo(e.itemID)
		if name then e.name = name end
		if icon then e.icon = icon end
		if not e.name then e.name = "Item " .. tostring(e.itemID) end
	elseif e.kind == "macro" then
		local name, icon = R.MacroInfo(e.macro)
		if icon then e.icon = icon end
		if not e.name then e.name = e.macro end
	elseif e.kind == "key" then
		if not e.name then e.name = "Press " .. tostring(e.key) end
		e.icon = e.icon or "Interface\\Icons\\INV_Misc_Gear_01"
	end
	return e
end

-- entries -------------------------------------------------------------------

function R.NextId()
	SS.db = SS.db or {}
	SS.db.nextId = (SS.db.nextId or 0) + 1
	return SS.db.nextId
end

-- The conditions a brand new entry starts with.
function R.DefaultConds(kind)
	local c = {}
	if kind == "spell" then
		c[#c + 1] = { type = "inCombat" }
		c[#c + 1] = { type = "usable" }
		c[#c + 1] = { type = "inRange" }
	elseif kind == "item" or kind == "macro" then
		c[#c + 1] = { type = "inCombat" }
	elseif kind == "key" then
		c[#c + 1] = { type = "inCombat" }
	end
	return c
end

function R.NewEntry(kind, fields)
	local e = {
		id = R.NextId(),
		kind = kind,
		enabled = true,
		conds = R.DefaultConds(kind),
	}
	for k, v in pairs(fields or {}) do e[k] = v end
	return R.Hydrate(e)
end

-- Deep copy of an entry with a fresh id (for copy/paste/duplicate).
function R.CopyEntry(src)
	local e = {}
	for k, v in pairs(src) do e[k] = v end
	e.id = R.NextId()
	e.conds = {}
	for i, c in ipairs(src.conds or {}) do
		local cc = {}
		for k, v in pairs(c) do cc[k] = v end
		e.conds[i] = cc
	end
	return e
end

-- Parse whatever is on the cursor (drag from action bar / spellbook / bag /
-- macro window) into entry fields, or nil if it is not something we use.
function R.FromCursor()
	-- 12.x: ("spell", spellIndex, bookType, spellID, baseSpellID)
	--       ("item", itemID, itemLink) / ("macro", index)
	local kind, a, b, c, d = GetCursorInfo()
	if kind == "spell" then
		local spellID = nil
		if type(c) == "number" then spellID = c end
		if not spellID and type(d) == "number" then spellID = d end
		if not spellID and type(a) == "number" and type(b) ~= "string" then spellID = a end
		if not spellID then
			local nm = type(a) == "string" and a or nil
			if not nm and type(b) == "string" and not b:match("^BOOKTYPE") then nm = b end
			if nm then
				spellID = plain(R.FindSpellID(nm))
			end
		end
		if spellID then return { kind = "spell", spellID = spellID } end
	elseif kind == "item" then
		local itemID = nil
		if type(a) == "number" then itemID = a end
		if type(a) == "string" then itemID = tonumber(a:match("item:(%d+)")) end
		if not itemID then
			local nm = type(b) == "string" and b or (type(a) == "string" and a)
			if nm then
				local ok, _, _, _, _, _, _, _, _, _, _, _, id = pcall(GetItemInfo, nm)
				if ok then itemID = plain(id) end
			end
		end
		if itemID then return { kind = "item", itemID = itemID } end
	elseif kind == "macro" then
		local name = nil
		if type(a) == "string" then name = a end
		if not name and type(b) == "string" then name = b end
		if not name and type(a) == "number" then
			local ok, n = pcall(GetMacroInfo, a)
			if ok then name = plain(n) end
		end
		if name then return { kind = "macro", macro = name } end
	end
	return nil
end

-- rotations -----------------------------------------------------------------

function R.DefaultEntries()
	local S = SS.Spells
	local B = SS.Buffs
	local function spell(id, conds)
		local e = R.NewEntry("spell", { spellID = id })
		if conds then e.conds = conds end
		return R.Hydrate(e)
	end
	local function inC()
		return { type = "inCombat" }
	end
	return {
		spell(S.ShieldBlock, { inC(), { type = "usable" }, { type = "noAuraPlayer", spell = B.ShieldBlock } }),
		spell(S.IgnorePain, { inC(), { type = "usable" }, { type = "noAuraPlayer", spell = B.IgnorePain } }),
		spell(S.ShieldSlam, { inC(), { type = "usable" }, { type = "inRange" } }),
		spell(S.ThunderClap, { inC(), { type = "usable" }, { type = "inRange" }, { type = "enemiesMin", n = 1 } }),
		spell(S.Revenge, { inC(), { type = "usable" }, { type = "inRange" }, { type = "enemiesMin", n = 1 } }),
		spell(S.Execute, { inC(), { type = "usable" }, { type = "inRange" } }),
		spell(S.Slam, { inC(), { type = "usable" }, { type = "inRange" } }),
		spell(S.Pummel, { inC(), { type = "usable" }, { type = "inRange" } }),
		spell(S.ThunderousRoar, { inC(), { type = "usable" }, { type = "inRange" } }),
		spell(S.Ravager, { inC(), { type = "usable" }, { type = "targetEnemy" } }),
		spell(S.Avatar, { inC(), { type = "usable" }, { type = "targetEnemy" } }),
		spell(S.DemoralizingShout, { inC(), { type = "usable" }, { type = "targetEnemy" } }),
		spell(S.Shockwave, { inC(), { type = "usable" }, { type = "inRange" }, { type = "enemiesMin", n = 2 } }),
		spell(S.StormBolt, { inC(), { type = "usable" }, { type = "inRange" } }),
		spell(S.ImpendingVictory, { inC(), { type = "usable" }, { type = "hpBelow", n = 70 } }),
		spell(S.Charge, { inC(), { type = "usable" }, { type = "inRange" }, { type = "hasTarget" } }),
		spell(S.Taunt, { inC(), { type = "usable" }, { type = "inRange" }, { type = "targetEnemy" } }),
		spell(S.BattleShout, { inC(), { type = "usable" }, { type = "noAuraPlayer", spell = B.BattleShout } }),
		spell(S.DefensiveStance, { { type = "outOfCombat" }, { type = "usable" }, { type = "noAuraPlayer", spell = B.DefensiveStance } }),
		R.NewEntry("key", { key = "Tab", name = "Acquire Target", conds = { inC(), { type = "noTarget" } } }),
	}
end

function R.DefaultDB()
	return {
		rotations = { { name = "Prot Warrior", entries = R.DefaultEntries() } },
		active = 1,
		nextId = 500,
	}
end

-- Called once at ADDON_LOADED: make sure the saved variables have rotations.
function R.InitDB()
	local db = SS.db
	if not db then return end
	if type(db.rotations) ~= "table" or #db.rotations == 0 then
		local def = R.DefaultDB()
		db.rotations = def.rotations
		db.active = def.active
		db.nextId = db.nextId or def.nextId
	end
	db.active = tonumber(db.active) or 1
	if not db.rotations[db.active] then db.active = 1 end
	if not db.nextId then db.nextId = 1000 end
	for _, rot in ipairs(db.rotations) do
		rot.entries = rot.entries or {}
		for _, e in ipairs(rot.entries) do
			if not e.id then e.id = R.NextId() end
			e.conds = e.conds or {}
			R.Hydrate(e)
		end
	end
end

function R.Active()
	local db = SS.db
	if not db or not db.rotations then return nil end
	return db.rotations[db.active or 1]
end

function R.Entries()
	local rot = R.Active()
	return rot and rot.entries or {}
end

-- Rebuild the trigger list SS.Triggers from the active rotation.
function R.Rebuild()
	local list = {}
	local rot = R.Active()
	if rot then
		for i, e in ipairs(rot.entries) do
			if i > R.MAX then break end
			local def = { Name = e.name or "?", Entry = e }
			if e.kind == "spell" then
				def.Spell = e.spellID
			elseif e.kind == "item" then
				def.Item = e.itemID
			elseif e.kind == "macro" then
				def.Macro = e.macro
				def.Spell = R.MacroSpellID(e.macro)
				if not def.Spell then def.Item = R.MacroItemID(e.macro) end
			elseif e.kind == "key" then
				def.Key = e.key
			end
			list[i] = def
		end
	end
	SS.Triggers = list
	return list
end

-- Something in the rotation changed (edited, switched, reordered): rebuild
-- the triggers and refresh the key bindings.
function R.Changed()
	R.Rebuild()
	if SS.Bridge and SS.Bridge.ReadBindings then
		if InCombatLockdown() then
			SS.rebindPending = true
		else
			SS.Bridge:ReadBindings(true)
		end
	end
	if SS.Panel and SS.Panel.Refresh then SS.Panel:Refresh() end
end

-- The E button is MANUAL (Sophie, 2026-12-26): E is bound to the SS2_E macro,
-- so pressing E yourself always picks Intervene / Shield Charge / Charge.  The
-- reader must not press E on its own.  An "E" rotation entry added earlier is
-- switched off once (it can be re-enabled in /ss edit if auto-charging is
-- wanted again).
function R.MigrateEEntry()
	if SS.db.eEntryOff then return false end
	SS.db.eEntryOff = true
	local rot = R.Active()
	if not rot or not rot.entries then return false end
	for _, e in ipairs(rot.entries) do
		if e.kind == "key" and tostring(e.key or ""):upper() == "E" then
			if e.enabled == false then return false end
			e.enabled = false
			return true
		end
	end
	return false
end

-- entry text helpers --------------------------------------------------------

function R.KindLabel(e)
	if e.kind == "spell" then return "Spell #" .. tostring(e.spellID) end
	if e.kind == "item" then return "Item #" .. tostring(e.itemID) end
	if e.kind == "macro" then return "Macro" end
	if e.kind == "key" then return "Key " .. tostring(e.key) end
	return "?"
end

local function condText(c)
	local d = R.COND[c.type]
	if not d then return c.type end
	if d.kind == "num" then
		return d.label .. " " .. tostring(c.n or d.default) .. (d.suffix or "")
	elseif d.kind == "spell" then
		local name = c.spellName
		if not name and c.spell then
			name = R.SpellInfo(c.spell)
		end
		return d.label .. " " .. (name or ("#" .. tostring(c.spell or "?")))
	elseif d.kind == "spellnum" then
		local name = c.spellName
		if not name and c.spell then
			name = R.SpellInfo(c.spell)
		end
		return d.label .. " " .. tostring(c.n or d.default) .. (d.suffix or "")
			.. " of " .. (name or ("#" .. tostring(c.spell or "?")))
	end
	return d.label
end
R.CondText = condText

function R.CondSummary(e)
	local parts = {}
	for _, c in ipairs(e.conds or {}) do
		parts[#parts + 1] = condText(c)
	end
	if #parts == 0 then return "(no conditions)" end
	return table.concat(parts, ", ")
end

-- condition evaluation (addon side) -----------------------------------------

-- Is the entry's spell/item usable right now?  (plain API calls only)
function R.Usable(e)
	local C = SS.C
	if e.kind == "spell" then
		return C.Usable(e.spellID)
	elseif e.kind == "item" then
		local n = 0
		local ok, cnt = pcall(GetItemCount, e.itemID, false)
		if ok then n = tonumber(cnt) or 0 end
		return n > 0
	elseif e.kind == "macro" then
		local sid = R.MacroSpellID(e.macro)
		if sid then return C.Usable(sid) end
		local iid = R.MacroItemID(e.macro)
		if iid then
			local ok, cnt = pcall(GetItemCount, iid, false)
			return ok and (tonumber(cnt) or 0) > 0
		end
		return true
	end
	return true
end

-- Target in range?  Spells use their own range; items and macros have no
-- range API, so melee range (Slam) is used as the stand-in.
function R.InRange(e)
	local C = SS.C
	local sid = e.kind == "spell" and e.spellID or (e.kind == "macro" and R.MacroSpellID(e.macro)) or nil
	if not sid and e.kind == "item" then sid = SS.Spells and SS.Spells.Slam end
	local r = C.SpellInRange(sid, "target")
	if r == nil then
		-- the spell reports no range of its own (Thunder Clap, Revenge,
		-- Shockwave, Slam): use melee range instead of failing
		return C.MeleeRange("target")
	end
	return r == true
end

-- Evaluate one condition.  Reader-side conditions (health %, rage) always
-- return true here -- the external reader applies them on top.
function R.EvalCond(e, c)
	local C = SS.C
	local t = c.type
	if t == "inCombat" then return C.InCombat()
	elseif t == "outOfCombat" then return not C.InCombat()
	elseif t == "hasTarget" then return C.HasTarget()
	elseif t == "noTarget" then return not C.HasTarget()
	elseif t == "targetEnemy" then return C.TargetAttackable()
	elseif t == "usable" then return R.Usable(e)
	elseif t == "inRange" then return R.InRange(e)
	elseif t == "auraPlayer" then return C.Aura(c.spell or 0)
	elseif t == "noAuraPlayer" then return not C.Aura(c.spell or 0)
	elseif t == "auraMissingParty" then return C.PartyMissingAura(c.spell or 0)
	elseif t == "auraTarget" then return C.AuraOnUnit("target", c.spell or 0)
	elseif t == "noAuraTarget" then return not C.AuraOnUnit("target", c.spell or 0)
	elseif t == "castingInterruptible" then
		if not SS.Cc then return false end
		local ok, res = pcall(SS.Cc.InterruptOK, e)
		return ok and res == true
	elseif t == "eTarget" then
		if not C.ELogic then return false end
		local ok, res = pcall(C.ELogic)
		return ok and res == true
	elseif t == "spellReflect" then
		if not SS.Cc or not SS.Cc.SpellReflectOK then return false end
		local ok, res = pcall(SS.Cc.SpellReflectOK)
		return ok and res == true
	elseif t == "enemiesMin" then return C.EnemyCount() >= (c.n or 1)
	elseif t == "castRecently" then
		local sid = e.kind == "spell" and e.spellID or (e.kind == "macro" and R.MacroSpellID(e.macro))
		if not sid then return true end
		return C.CastRecently(sid, c.n or 5)
	elseif t == "hpBelow" or t == "hpAbove" or t == "rageAtLeast" or t == "rageBelow"
		or t == "auraExpiresSoon" then
		return true
	end
	return true
end

function R.EvalEntry(e)
	if e.enabled == false then return false end
	for _, c in ipairs(e.conds or {}) do
		local ok, res = pcall(R.EvalCond, e, c)
		if not ok or not res then return false end
	end
	return true
end

-- Reader-side thresholds for an entry: hpBelow, hpAbove, rageAtLeast,
-- rageBelow (0 = no such condition).  Strictest value wins if repeated.
function R.ReaderParams(e)
	local p = { hpBelow = 0, hpAbove = 0, rageAtLeast = 0, rageBelow = 0,
		auraSpell = 0, auraSecs = 0 }
	for _, c in ipairs(e.conds or {}) do
		local n = tonumber(c.n) or 0
		if c.type == "hpBelow" and n > p.hpBelow then p.hpBelow = n
		elseif c.type == "hpAbove" and n > p.hpAbove then p.hpAbove = n
		elseif c.type == "rageAtLeast" and n > p.rageAtLeast then p.rageAtLeast = n
		elseif c.type == "rageBelow" then
			if p.rageBelow == 0 or n < p.rageBelow then p.rageBelow = n end
		elseif c.type == "auraExpiresSoon" then
			-- one aura-expiry condition per entry (the first one wins)
			if p.auraSecs == 0 and n > 0 and (c.spell or 0) > 0 then
				p.auraSpell = c.spell
				p.auraSecs = n
			end
		end
	end
	return p
end

-- Aura spell ID condition helper used by the editor: set cond.spell and
-- cache its name.
function R.SetCondSpell(c, spellID)
	c.spell = spellID
	c.spellName = nil
	if spellID then
		local name = R.SpellInfo(spellID)
		c.spellName = name
	end
end

-- Spell / aura ID from whatever the player typed in the editor's spell box:
-- a numeric ID, or a name.  C_Spell.GetSpellInfo(name) only knows castable
-- spells, so proc auras like "Revenge!" (5302) are resolved through a name
-- index built from SS.Spells and SS.Buffs (C_Spell.GetSpellName by ID).
R.NameIndex = nil
function R.BuildNameIndex()
	local idx = {}
	local function add(id)
		if type(id) ~= "number" or id <= 0 then return end
		local ok, name = pcall(C_Spell.GetSpellName, id)
		if ok and type(name) == "string" and name ~= "" then
			idx[name:lower()] = id
		end
	end
	for _, id in pairs(SS.Spells or {}) do add(id) end
	for _, id in pairs(SS.Buffs or {}) do add(id) end
	R.NameIndex = idx
	return idx
end

function R.FindSpellID(text)
	if not text or text == "" then return nil end
	local n = tonumber(text)
	if n then return n end
	local function byApi(s)
		local ok, info = pcall(C_Spell.GetSpellInfo, s)
		if not ok then return nil end
		if type(info) == "table" and type(info.spellID) == "number" then return info.spellID end
		if type(info) == "number" then return info end
		return nil
	end
	local id = byApi(text)
	if id then return id end
	local idx = R.NameIndex or R.BuildNameIndex()
	local key = text:lower()
	if idx[key] then return idx[key] end
	-- "Revenge!" typed without the punctuation, or with stray spaces
	local bare = key:gsub("%s+", " "):gsub("[%!%?%.]+$", "")
	if bare ~= key and idx[bare] then return idx[bare] end
	id = byApi(bare)
	if id then return id end
	return nil
end
