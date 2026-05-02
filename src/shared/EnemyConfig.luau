--!strict
--[[
	EnemyConfig (shared)
	====================
	Типизированный реестр статов врагов. Единая точка правды для:

	- HP, скорости, урона
	- типа поведения (Melee / Ranged)
	- визуала (цвет, размер)
	- параметров атаки для Ranged-типа (дистанция, кулдаун, скорость снаряда)

	Любая система (EnemySpawner, CombatSystem, WaveManager) читает статы
	**отсюда** — никаких магических чисел в других модулях.

	Этот этап — только данные. Поведение (нанесение урона, выстрелы)
	будет в CombatSystem; этот файл готов к нему: `damage`, `attackRange`,
	`attackCooldown`, `projectileSpeed` уже доступны.

	---

	Публичный API:
		EnemyConfig.Get(id)         -> EnemyStats?       (мягкий поиск)
		EnemyConfig.MustGet(id)     -> EnemyStats        (assert если нет)
		EnemyConfig.GetAllIds()     -> { string }
		EnemyConfig.GetDefaultWaveMix() -> { { id, weight } }
]]

local EnemyConfig = {}

----------------------------------------------------------------
-- Типы
----------------------------------------------------------------

export type EnemyType = "Melee" | "Ranged"

export type EnemyStats = {
	id: string,
	displayName: string,
	type: EnemyType,

	-- базовые статы
	hp: number,
	speed: number,
	damage: number,

	-- визуал
	color: Color3,
	size: Vector3,

	-- параметры атаки. Для Melee — игнорируются (обнуляются в коде).
	-- Для Ranged — используются CombatSystem'ом (стрельба будет позже).
	attackRange: number?,     -- дистанция, на которой враг останавливается и стреляет
	attackCooldown: number?,  -- секунды между выстрелами
	projectileSpeed: number?, -- скорость снаряда (units/sec)
}

export type WaveMixEntry = {
	id: string,
	weight: number,
}

----------------------------------------------------------------
-- Реестр статов
----------------------------------------------------------------

local STATS: { [string]: EnemyStats } = {
	-- Базовый ближний враг. Соответствует плану: "контактный урон 10".
	MeleeBasic = {
		id           = "MeleeBasic",
		displayName  = "Grunt",
		type         = "Melee",
		hp           = 20,
		speed        = 8,
		damage       = 10,
		color        = Color3.fromRGB(220, 60, 60),
		size         = Vector3.new(3, 3, 3),
	},

	-- Базовый дальний враг. Стреляет снарядами с дистанции.
	-- Тише и хрупче ближнего, но безопасен в милишной фазе игрока.
	RangedBasic = {
		id              = "RangedBasic",
		displayName     = "Slinger",
		type            = "Ranged",
		hp              = 15,
		speed           = 6,
		damage          = 8,
		color           = Color3.fromRGB(240, 165, 60),
		size            = Vector3.new(3, 3, 3),
		attackRange     = 40,
		attackCooldown  = 2.0,
		projectileSpeed = 30,
	},
}

-- Замораживаем чтобы случайно не мутировать статы в рантайме.
for _, s in pairs(STATS) do
	table.freeze(s)
end
table.freeze(STATS)

----------------------------------------------------------------
-- API
----------------------------------------------------------------

function EnemyConfig.Get(id: string): EnemyStats?
	return STATS[id]
end

function EnemyConfig.MustGet(id: string): EnemyStats
	local s = STATS[id]
	assert(s, ("EnemyConfig: unknown enemy id '%s'"):format(tostring(id)))
	return s
end

function EnemyConfig.GetAllIds(): { string }
	local ids = {}
	for id in pairs(STATS) do
		table.insert(ids, id)
	end
	return ids
end

--[[
	GetDefaultWaveMix()
	Дефолтный микс для волны: 70% мили, 30% дальние.
	Используется EnemySpawner'ом по умолчанию. WaveManager в будущем
	сможет передавать свой mix (например, "wave 5: 50/50", "boss wave: 100% Boss").
]]
function EnemyConfig.GetDefaultWaveMix(): { WaveMixEntry }
	return {
		{ id = "MeleeBasic",  weight = 7 },
		{ id = "RangedBasic", weight = 3 },
	}
end

return EnemyConfig
