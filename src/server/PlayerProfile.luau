--!strict
--[[
	PlayerProfile (server)
	======================
	Per-player session state — это «душа» игрока на время его сессии.

	Сюда сядут:
		- targetingMode (auto-attack приоритет: Nearest / LowestHP / HighestHP)
		- combat-таймеры (attackTimer)
		- временный target (Part)
		- статы (damage, attackInterval, attackRange, hp, regen, crit, …)
		- временные баффы / уровень / xp / выбранные оружия и предметы

	Каждый Profile создаётся лениво при первом обращении (`Get(player)`)
	или явно при `PlayerAdded` (мы делаем это в bootstrap, чтобы избежать
	гонок между CombatSystem и UI).

	`Reset(player)` — сбросить combat-таймеры/таргет (вызывается при входе в InGame),
	но НЕ трогает targetingMode и статы — они должны переживать раунд.
	(Когда появится мета-прогрессия, статы тоже нужно будет переживать смерть.)

	`Cleanup(player)` — забыть всё (на PlayerRemoving).
]]

local TargetingModes = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("TargetingModes"))

local PlayerProfile = {}

----------------------------------------------------------------
-- Дефолты
----------------------------------------------------------------

-- Дефолтные статы автоатаки. Со временем эти числа будут модифицироваться
-- оружиями / уровнем / предметами; PlayerProfile.Stats — единственная точка правды.
local DEFAULT_DAMAGE          = 10
local DEFAULT_ATTACK_INTERVAL = 0.5   -- секунд между атаками (= 2 удара/сек)
local DEFAULT_ATTACK_RANGE    = 50    -- units; за пределами цель не выбирается
local DEFAULT_MAX_HP          = 100   -- стартовый maxHealth персонажа
local DEFAULT_MOVE_SPEED      = 16    -- стандартный Roblox WalkSpeed

----------------------------------------------------------------
-- Тип
----------------------------------------------------------------

--[[
	AbilitySlot (Patch 17)
	Per-slot runtime: идентификатор выбранной способности + оставшийся cooldown.
	cooldown тикает в AbilitySystem'е (не в PlayerProfile), PlayerProfile просто хранит состояние.
]]
export type AbilitySlot = {
	id: string,
	cooldown: number,         -- сек до следующего автокаста (decremented в AbilitySystem)
}

-- Patch 18.2: качество графики — «Low» (красные кубы) | «High» (модельки BaseEnemy).
export type GraphicsQuality = "Low" | "High"

export type Profile = {
	targetingMode: TargetingModes.TargetingMode,
	quality: GraphicsQuality,  -- Patch 18.2 — переживает Reset (это персистентная настройка)

	-- combat runtime (сбрасывается при входе в InGame)
	attackTimer: number,    -- сек до следующего выстрела (decremented)
	currentTarget: Part?,   -- последняя выбранная цель (для TargetChanged-broadcast'а)
	paused: boolean,        -- true во время level-up: атаки/враги/движение приостановлены

	-- stats (модифицируются weapon'ами / item'ами / уровнем)
	damage: number,
	attackInterval: number,
	attackRange: number,
	maxHp: number,          -- target Humanoid.MaxHealth (применяется в SpawnAt / level-up'е)
	moveSpeed: number,      -- target Humanoid.WalkSpeed

	-- progression
	xp: number,             -- текущий XP в рамках уровня
	level: number,          -- 1-based
	xpToNext: number,       -- порог следующего уровня (XP для перехода с level на level+1)
	pendingChoices: { string }?, -- список ID, между которыми игрок выбирает (nil = не на level-up'е)
	pendingKind: ("Stat" | "Ability")?, -- что это за выбор (Patch 17)

	-- abilities (Patch 17)
	abilities: { AbilitySlot },  -- взятые способности в порядке получения (max 4)
}

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

local profiles: { [Player]: Profile } = {}

local function makeProfile(): Profile
	return {
		targetingMode  = TargetingModes.DEFAULT,
		quality        = "Low",  -- Patch 18.2: дефолт — красные кубы (самый стабильный вариант)
		attackTimer    = 0,
		currentTarget  = nil,
		paused         = false,
		damage         = DEFAULT_DAMAGE,
		attackInterval = DEFAULT_ATTACK_INTERVAL,
		attackRange    = DEFAULT_ATTACK_RANGE,
		maxHp          = DEFAULT_MAX_HP,
		moveSpeed      = DEFAULT_MOVE_SPEED,
		xp             = 0,
		level          = 1,
		xpToNext       = 5,        -- стартовый порог; XpSystem пересчитывает
		pendingChoices = nil,
		pendingKind    = nil,
		abilities      = {},       -- Patch 17: стартуем без способностей
	}
end

----------------------------------------------------------------
-- API
----------------------------------------------------------------

function PlayerProfile.Get(player: Player): Profile
	local p = profiles[player]
	if not p then
		p = makeProfile()
		profiles[player] = p
	end
	return p
end

function PlayerProfile.Has(player: Player): boolean
	return profiles[player] ~= nil
end

function PlayerProfile.SetTargetingMode(player: Player, mode: any): boolean
	if not TargetingModes.IsValid(mode) then
		return false
	end
	local p = PlayerProfile.Get(player)
	p.targetingMode = mode
	return true
end

--[[
	SetGraphicsQuality(player, quality) -> boolean (Patch 18.2)
	Персистится в PlayerProfile, переживает Reset и выход в лобби. Будет
	uбита обратно в дефолт только на PlayerRemoving.
]]
function PlayerProfile.SetGraphicsQuality(player: Player, quality: any): boolean
	if quality ~= "Low" and quality ~= "High" then
		return false
	end
	local p = PlayerProfile.Get(player)
	p.quality = quality
	return true
end

--[[
	Reset(player)
	Сбрасывает только combat-runtime (таймеры, текущий таргет).
	Статы и targetingMode не трогаются.
	Зовётся при входе в InGame — чтобы первый удар не выстрелил мгновенно
	перед тем, как игрок успел оглядеться.
]]
function PlayerProfile.Reset(player: Player)
	local p = profiles[player]
	if not p then return end
	p.attackTimer = p.attackInterval  -- стартуем с полным cooldown'ом
	p.currentTarget = nil
	p.paused = false
	p.pendingChoices = nil
	p.pendingKind = nil
	-- XP / level / статы: между забегами всё сбрасываем к дефолтам, потому что
	-- мета-прогрессии пока нет. Апгрейды и способности действуют только в рамках одного забега.
	-- Когда появится мета — этот ресет уберём (или будем сбрасывать только сессионные апгрейды).
	p.xp = 0
	p.level = 1
	p.xpToNext = 5
	p.damage = DEFAULT_DAMAGE
	p.attackInterval = DEFAULT_ATTACK_INTERVAL
	p.attackRange = DEFAULT_ATTACK_RANGE
	p.maxHp = DEFAULT_MAX_HP
	p.moveSpeed = DEFAULT_MOVE_SPEED
	-- Patch 17: способности сбрасываются между забегами (по фидбеку игрока:
	-- «максимум 4 за игру» и «каждые 5 лвлов — 1 способность»).
	p.abilities = {}
end

function PlayerProfile.Cleanup(player: Player)
	profiles[player] = nil
end

return PlayerProfile
