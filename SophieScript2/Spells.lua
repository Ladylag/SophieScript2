-- SophieScript2 / Spells.lua
-- Spell + aura IDs for the supported rotations. Values are plain numbers:
-- every API call in the addon passes IDs (never names), because spell NAMES
-- become secret values during combat in 12.0+.
--
-- Prot Warrior first. Verify IDs in game with  /ss dump  and  /ss check .

local SS = _G.SophieScript2

SS.Spells = {
	ShieldSlam        = 23922,
	ThunderClap       = 6343,
	Revenge           = 6572,
	ShieldBlock       = 2565,
	IgnorePain        = 190456,
	Taunt             = 355,
	Pummel            = 6552,
	Charge            = 100,
	Intervene         = 3411,
	Execute           = 163201,
	Slam              = 1464,
	HeroicThrow       = 57755,
	WreckingThrow     = 384110,
	BattleShout       = 6673,
	DemoralizingShout = 1160,
	SpellReflection   = 23920,
	ShieldWall        = 871,
	LastStand         = 12975,
	RallyingCry       = 97462,
	Avatar            = 107574,
	Shockwave         = 46968,
	StormBolt         = 107570,
	ThunderousRoar    = 384318,
	Ravager           = 228920,
	ChallengingShout  = 1161,
	ImpendingVictory  = 202168,
	VictoryRush       = 34428,
	DefensiveStance   = 386208,
	ShieldCharge      = 385952,
}

-- Buffs / procs we look for on the PLAYER (checked by spell ID with
-- C_UnitAuras.GetPlayerAuraBySpellID -> nil or an aura table; existence is
-- a plain boolean even in combat).
SS.Buffs = {
	ShieldBlock     = 132404,
	IgnorePain      = 190456,
	Avatar          = 107574,
	ShieldWall      = 871,
	SpellReflection = 23920,
	SuddenDeath     = 52437,
	RevengeProc     = 5302,
	BattleShout     = 6673,
	DefensiveStance = 386208,
}
