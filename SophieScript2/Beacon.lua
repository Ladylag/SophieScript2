-- SophieScript2 / Beacon.lua
--
-- Secret-value beacon.
--
-- In 12.0+ the unit APIs return "secret" numbers that addon Lua cannot compare
-- or do arithmetic on (an attempt to compare errors: "attempt to compare local
-- 'h' (a secret number value, while execution tainted ...)").  The external
-- reader (SophieScript2Reader) therefore needs the raw numbers.
--
-- We hand them over through the UI: each channel below is a StatusBar whose
-- maximum is a unique "magic" float.  The C++ widget stores [max][value] as
-- two adjacent float32s, so the reader scans Wow.exe memory for the magic max
-- (a very unlikely value) and reads the float right after it -- the secret
-- number, with no WoW structure offsets involved at all.
--
-- Channel 10 is a plain constant (777) used to self-check the offset: if the
-- reader does not see 777 right after magic 123456072 it re-scans.
--
-- NOTE: float32 spacing at 1.2e8 is 8, so the magic values step by 8
-- (123456001.0 would round to 123456000.0f and collide).  The base is
-- deliberately not a round number so it does not collide with unrelated
-- 1e8 floats in the process.

local SS = _G.SophieScript2

local B = {}
SS.Beacon = B

B.MAGIC = 123456000
B.STEP = 8

-- channel layout ------------------------------------------------------------
-- 1..15   core state
-- 16..22  target: aura count + 6 aura spell IDs
-- 23..30  target name, 3 UTF-8 bytes per channel (24 bytes)
-- 31..35  nameplate 1..5 health
-- 36..40  nameplate 1..5 health max
-- 41..45  nameplate 1..5 in melee-ish range (Slam)
-- 46..50  nameplate 1..5 aura count
-- 51..55  nameplate 1..5 aura 1 spell ID
-- 56..60  nameplate 1..5 aura 2 spell ID
-- 61..100 nameplate 1..5 name, 3 bytes per channel (8 channels each)
-- 101..105 nameplate 1..5 is attackable (1/0)
-- 106..114 player aura count + 8 aura spell IDs

B.NP = 5          -- nameplates reported
B.AURAS_TARGET = 6
B.AURAS_NP = 2
B.AURAS_PLAYER = 8
B.NAME_CHANNELS = 8

local names = {
	"health", "healthMax", "power", "powerMax",
	"targetHealth", "targetHealthMax", "enemyCount", "inCombat",
	"targetExists", "calibrate", "dead", "targetIsEnemy",
	"nameplateCount", "petCount", "mask",
	"targetAuraCount",
}
for i = 1, B.AURAS_TARGET do names[#names + 1] = "targetAura" .. i end
for i = 1, B.NAME_CHANNELS do names[#names + 1] = "targetName" .. i end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_health" end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_healthMax" end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_inRange" end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_auraCount" end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_aura1" end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_aura2" end
for i = 1, B.NP do
	for j = 1, B.NAME_CHANNELS do names[#names + 1] = "np" .. i .. "_name" .. j end
end
for i = 1, B.NP do names[#names + 1] = "np" .. i .. "_isEnemy" end
-- player auras (buffs/debuffs on the player)
names[#names + 1] = "playerAuraCount"
for i = 1, B.AURAS_PLAYER do names[#names + 1] = "playerAura" .. i end
-- rotation on/off (backtick binding); the reader only presses keys when 1
names[#names + 1] = "enabled"
-- the per-entry channels below cover the active rotation's entries 1..N,
-- where N = Rotation.MAX (24).  Entries past the end of the rotation read 0.
B.MAX = (SS.Rotation and SS.Rotation.MAX) or 24
-- the key code the reader should press for each entry (see Bridge.lua)
for i = 1, B.MAX do names[#names + 1] = "key" .. i end
-- cooldown per entry: startTime and duration from C_Spell.GetSpellCooldown /
-- C_Item.GetItemCooldown (both are secret in combat, so the reader decides
-- when an entry is still on cooldown: remaining = cdStart + cdDur - cdNow).
-- cdNow is GetTime().
names[#names + 1] = "cdNow"
for i = 1, B.MAX do names[#names + 1] = "cdStart" .. i end
for i = 1, B.MAX do names[#names + 1] = "cdDur" .. i end
-- reader-side conditions per entry (the addon cannot see health/rage in
-- combat): 0 = no such condition, else the threshold.
for i = 1, B.MAX do names[#names + 1] = "hpBelow" .. i end
for i = 1, B.MAX do names[#names + 1] = "hpAbove" .. i end
for i = 1, B.MAX do names[#names + 1] = "rageAtLeast" .. i end
for i = 1, B.MAX do names[#names + 1] = "rageBelow" .. i end
-- the spell ID of each entry (0 for items and plain key entries); the
-- reader uses it to name the entry in its log / status page
for i = 1, B.MAX do names[#names + 1] = "spell" .. i end
-- the aura an entry's aura condition names (auraId<i>, 0 = no aura
-- condition) and whether the player has that aura right now (hasAura<i>).
-- Diagnostics for the status page: they show which spell ID an aura
-- condition actually uses and whether the game reports that aura.
for i = 1, B.MAX do names[#names + 1] = "auraId" .. i end
for i = 1, B.MAX do names[#names + 1] = "hasAura" .. i end
-- 1 while the player is typing in a chat window: the reader holds its keys
-- so they don't land in the text being typed
names[#names + 1] = "chatActive"
-- "aura expires within N seconds" condition per entry (reader-side: the
-- aura's expirationTime is secret in combat).  auraSoon<i> = N (0 = no such
-- condition), auraHas<i> = 1 while the player has the aura, auraExpire<i> =
-- its expirationTime (GetTime clock; 0 for a permanent/unknown aura).
for i = 1, B.MAX do names[#names + 1] = "auraSoon" .. i end
for i = 1, B.MAX do names[#names + 1] = "auraExpire" .. i end
for i = 1, B.MAX do names[#names + 1] = "auraHas" .. i end
-- 1 while the game says the entry is on cooldown (GetSpellCooldown isActive,
-- a plain boolean): the reader uses it to spot a reset cooldown
for i = 1, B.MAX do names[#names + 1] = "cdActive" .. i end

B.Channels = names

B.bars = {}
B.values = {}

local function num(v)
	if v == nil then return 0 end
	if issecretvalue and issecretvalue(v) then return v end
	return tonumber(v) or 0
end

local function plain(v)
	if v == nil then return nil end
	if issecretvalue and issecretvalue(v) then return nil end
	return v
end

-- "SS2|" name -> 3-byte-per-channel numbers (bytes are UTF-8)
local function packName(s, out, first)
	for i = 1, B.NAME_CHANNELS do
		local b0 = s:byte((i - 1) * 3 + 1) or 0
		local b1 = s:byte((i - 1) * 3 + 2) or 0
		local b2 = s:byte((i - 1) * 3 + 3) or 0
		out[first + i - 1] = b0 + b1 * 256 + b2 * 65536
	end
end

function B:Init()
	if self.inited then return end
	self.inited = true
	for i, name in ipairs(self.Channels) do
		local magic = self.MAGIC + (i - 1) * self.STEP
		local f = CreateFrame("StatusBar", "SS2Beacon_" .. name, UIParent)
		f:SetSize(4, 4)
		f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
		f:SetMinMaxValues(0, magic)
		f:SetValue(0)
		f:SetAlpha(0)
		f:Show()
		self.bars[name] = f
	end
	-- text beacon: human-readable mirror of the names, for debugging
	local t = UIParent:CreateFontString("SS2BeaconText", "ARTWORK", "GameFontNormalSmall")
	t:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, -10)
	t:SetText("SS2|")
	self.text = t
	self:Update()
end

-- aura spell IDs on a unit, debuffs first; returns count, {ids...}
local function unitAuras(unit, max)
	local ids = {}
	local count = 0
	-- GetAuraDataByIndex is 1-based and returns nil past the end
	local i = 0
	while true do
		i = i + 1
		local ok2, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, nil)
		if not ok2 or not a then break end
		count = count + 1
		local sid = plain(a.spellId)
		if sid and #ids < max then ids[#ids + 1] = sid end
		if i > 64 then break end
	end
	return count, ids
end

local function nameplates()
	local out = {}
	local ok, list = pcall(C_NamePlate.GetNamePlates)
	if not ok or not list then return out end
	for i, np in ipairs(list) do
		-- 12.x: np.namePlateUnitToken is nil; the token lives on the unit
		-- frame (np.UnitFrame.unit == "nameplate1"), or derive it from the
		-- frame name ("NamePlate1" -> "nameplate1").
		local unit = np.namePlateUnitToken
		if not unit then
			local okU, u = pcall(function() return np.UnitFrame and np.UnitFrame.unit end)
			if okU then unit = u end
		end
		if not unit then
			local okN, nm = pcall(np.GetName, np)
			if okN and type(nm) == "string" then
				unit = "nameplate" .. (nm:match("(%d+)$") or i)
			end
		end
		if unit then
			local okC, can = pcall(UnitCanAttack, "player", unit)
			local okD, dead = pcall(UnitIsDead, unit)
			out[#out + 1] = {
				unit = unit,
				isEnemy = (okC and can == true and not (okD and dead == true)) and 1 or 0,
			}
		end
	end
	-- attackable plates first, so the reader's np1..npN are the enemies
	table.sort(out, function(a, b) return a.isEnemy > b.isEnemy end)
	return out
end

function B:Update()
	if not self.inited then return end
	local bars = self.bars
	local vals = {}

	-- player ---------------------------------------------------------------
	vals.health = num(UnitHealth("player"))
	vals.healthMax = num(UnitHealthMax("player"))
	vals.power = num(UnitPower("player"))
	vals.powerMax = num(UnitPowerMax("player"))
	vals.calibrate = 777
	vals.mask = (SS.BuildMask and SS.BuildMask()) or 0

	local okD, d = pcall(UnitIsDead, "player")
	vals.dead = (okD and d == true) and 1 or 0
	vals.inCombat = 0
	local okC, c = pcall(UnitAffectingCombat, "player")
	if okC and c == true then vals.inCombat = 1 end

	-- target ---------------------------------------------------------------
	local targetExists = 0
	local okE, exists = pcall(UnitExists, "target")
	if okE and exists == true then targetExists = 1 end
	vals.targetExists = targetExists

	local targetName = ""
	if targetExists == 1 then
		vals.targetHealth = num(UnitHealth("target"))
		vals.targetHealthMax = num(UnitHealthMax("target"))
		local okC2, can = pcall(UnitCanAttack, "player", "target")
		vals.targetIsEnemy = (okC2 and can == true) and 1 or 0
		local okN, tn = pcall(UnitName, "target")
		if okN and type(tn) == "string" then targetName = tn end
		local count, ids = unitAuras("target", B.AURAS_TARGET)
		vals.targetAuraCount = count
		for i = 1, B.AURAS_TARGET do vals["targetAura" .. i] = ids[i] or 0 end
	else
		vals.targetHealth = 0
		vals.targetHealthMax = 0
		vals.targetIsEnemy = 0
		vals.targetAuraCount = 0
		for i = 1, B.AURAS_TARGET do vals["targetAura" .. i] = 0 end
	end
	do
		local tmp = {}
		packName(targetName, tmp, 1)
		for i = 1, B.NAME_CHANNELS do vals["targetName" .. i] = tmp[i] end
	end

	-- nameplates -----------------------------------------------------------
	local plates = nameplates()
	local total, attackable, close = 0, 0, 0
	local textNames = {}
	if targetName ~= "" then textNames[#textNames + 1] = targetName end
	for i = 1, B.NP do
		local p = plates[i]
		if p then
			local unit = p.unit
			total = total + 1
			attackable = attackable + p.isEnemy
			local okR, inRange = pcall(C_Spell.IsSpellInRange, SS.Spells.Slam, unit)
			local r = (okR and inRange == true) and 1 or 0
			if p.isEnemy == 1 and r == 1 then close = close + 1 end
			vals["np" .. i .. "_health"] = num(UnitHealth(unit))
			vals["np" .. i .. "_healthMax"] = num(UnitHealthMax(unit))
			vals["np" .. i .. "_inRange"] = r
			vals["np" .. i .. "_isEnemy"] = p.isEnemy
			local count, ids = unitAuras(unit, B.AURAS_NP)
			vals["np" .. i .. "_auraCount"] = count
			vals["np" .. i .. "_aura1"] = ids[1] or 0
			vals["np" .. i .. "_aura2"] = ids[2] or 0
			local okN, n = pcall(UnitName, unit)
			if okN and type(n) == "string" then
				local tmp = {}
				packName(n, tmp, 1)
				for j = 1, B.NAME_CHANNELS do vals["np" .. i .. "_name" .. j] = tmp[j] end
				if p.isEnemy == 1 then textNames[#textNames + 1] = n end
			end
		else
			vals["np" .. i .. "_health"] = 0
			vals["np" .. i .. "_healthMax"] = 0
			vals["np" .. i .. "_inRange"] = 0
			vals["np" .. i .. "_isEnemy"] = 0
			vals["np" .. i .. "_auraCount"] = 0
			vals["np" .. i .. "_aura1"] = 0
			vals["np" .. i .. "_aura2"] = 0
			for j = 1, B.NAME_CHANNELS do vals["np" .. i .. "_name" .. j] = 0 end
		end
	end
	vals.nameplateCount = total
	vals.enemyCount = attackable
	vals.petCount = close

	-- player auras ---------------------------------------------------------
	local pcount, pids = unitAuras("player", B.AURAS_PLAYER)
	vals.playerAuraCount = pcount
	for i = 1, B.AURAS_PLAYER do vals["playerAura" .. i] = pids[i] or 0 end

	vals.enabled = SS.enabled and 1 or 0

	-- typing in chat?  The chat edit box is only shown while a chat line is
	-- being typed (or a channel name is being entered), so IsShown is the
	-- signal.  ChatEdit_GetActiveWindow() returns the edit box with focus.
	local chat = 0
	local okW, win = pcall(ChatEdit_GetActiveWindow)
	if okW and win then
		local okS, shown = pcall(win.IsShown, win)
		if not okS or shown then chat = 1 end
	end
	if chat == 0 then
		local boxes = { _G.ChatFrameEditBox }
		for i = 1, (NUM_CHAT_WINDOWS or 10) do
			boxes[#boxes + 1] = _G["ChatFrame" .. i .. "EditBox"]
		end
		for _, eb in pairs(boxes) do
			if eb then
				local okS, shown = pcall(eb.IsShown, eb)
				local okF, foc = pcall(eb.HasFocus, eb)
				if (okS and shown) or (okF and foc) then chat = 1 break end
			end
		end
	end
	vals.chatActive = chat

	-- the player's real key binding for each entry (0 = unknown; the reader
	-- then falls back to its own F-key list)
	local read = SS.Bridge and SS.Bridge.read
	for i = 1, B.MAX do
		local r = read and read[i]
		vals["key" .. i] = (r and r.code) or 0
	end

	-- cooldowns (IsSpellUsable ignores them, and in combat the numbers are secret)
	vals.cdNow = GetTime()
	B.cdActive = {}
	for i = 1, B.MAX do
		local trig = SS.Triggers[i]
		local st, du, active = 0, 0, false
		if trig then
			local ok, cd
			if trig.Spell then
				ok, cd = pcall(C_Spell.GetSpellCooldown, trig.Spell)
			elseif trig.Item then
				ok, cd = pcall(C_Item.GetItemCooldown, trig.Item)
			end
			if ok and cd then
				if type(cd) == "table" then
					st = num(cd.startTime) or 0
					du = num(cd.duration) or 0
					-- isActive is a plain boolean even in combat, so the panel
					-- can tell an entry on cooldown from one that is ready
					if cd.isActive ~= nil then
						local okA, a = pcall(function() return cd.isActive == true end)
						active = (okA and a and true or false) and true or false
					end
				else
					st = num(cd) or 0
				end
			end
		end
		vals["cdStart" .. i] = st
		vals["cdDur" .. i] = du
		B.cdActive[i] = active
		vals["cdActive" .. i] = active and 1 or 0
	end

	-- reader-side conditions + spell ID per entry
	local R = SS.Rotation
	for i = 1, B.MAX do
		local trig = SS.Triggers[i]
		local p = trig and trig.Entry and R and R.ReaderParams(trig.Entry) or nil
		vals["hpBelow" .. i] = p and p.hpBelow or 0
		vals["hpAbove" .. i] = p and p.hpAbove or 0
		vals["rageAtLeast" .. i] = p and p.rageAtLeast or 0
		vals["rageBelow" .. i] = p and p.rageBelow or 0
		vals["spell" .. i] = (trig and trig.Spell) or 0
		-- diagnostics: the spell ID of the entry's first aura condition and
		-- whether the player has that aura (addon-side check, plain)
		local aid, ah = 0, 0
		local entry = trig and trig.Entry
		if entry then
			for _, c in ipairs(entry.conds or {}) do
				local t = c.type
				if (c.spell or 0) > 0 and (t == "auraPlayer" or t == "noAuraPlayer"
					or t == "auraTarget" or t == "noAuraTarget"
					or t == "auraMissingParty" or t == "auraExpiresSoon") then
					aid = c.spell
					break
				end
			end
		end
		if aid > 0 then
			local okA, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, aid)
			if okA and a then ah = 1 end
		end
		vals["auraId" .. i] = aid
		vals["hasAura" .. i] = ah
		-- aura-expiry condition: threshold + the aura's expiration time
		local soon = p and p.auraSecs or 0
		local has, expire = 0, 0
		if soon > 0 and p.auraSpell and p.auraSpell > 0 then
			local okA, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, p.auraSpell)
			if okA and a then
				has = 1
				expire = num(a.expirationTime) or 0
			end
		end
		vals["auraSoon" .. i] = soon
		vals["auraHas" .. i] = has
		vals["auraExpire" .. i] = expire
	end

	self.values = vals

	for i, name in ipairs(self.Channels) do
		local bar = bars[name]
		local v = vals[name]
		if bar and v ~= nil then
			pcall(bar.SetValue, bar, v)
		end
	end

	if self.text then
		pcall(self.text.SetText, self.text, "SS2|" .. table.concat(textNames, "|"))
	end
end
