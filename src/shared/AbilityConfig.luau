--!strict
--[[
	AbilityConfig (shared)
	======================
	Реестр **активных** способностей. Способности — это auto-cast умения,
	которые игрок собирает по ходу забега (1 на каждые 5 уровней, максимум 4).
	Каждая способность тикает на сервере (см. server/AbilitySystem) и автоматически
	срабатывает по cooldown'у, если выполнено условие применения (например,
	есть цель в радиусе для Fireball, или HP игрока ниже порога для Heal Pulse).

	Способности взяты из плана (см. plan.md, раздел 4):
		- time_lock_pulse  — Time Lock Pulse: AoE freeze
		- poison_nova      — Poison Nova: AoE DoT
		- echo_slam        — Echo Slam: урон, скейлящийся от плотности врагов
		- fireball         — одиночный сильный снаряд (для контактного билда)
		- whirlwind        — AoE урон вокруг игрока (без статусов)
		- heal_pulse       — лечение по таймеру (для глушения чипа от Ranged)

	Каждая запись:
		id            — стабильный идентификатор (читает сервер и клиент)
		displayName   — что показать в карточке выбора и в скилл-слоте
		description   — что делает (показывается в карточке выбора)
		icon          — буква, которая рендерится в скилл-слот HUD'а
		iconColor     — цвет фона иконки в HUD'е
		cooldown      — секунд между авто-срабатываниями
		kind          — какой эффект применять (см. AbilitySystem.applyEffect)
		params        — параметры эффекта (radius, damage, duration, и т.д.)

	Шеринг с клиентом: и сервер, и клиент тянут одно и то же из ReplicatedStorage,
	чтобы клиент мог нарисовать карточки выбора и cooldown-таймер локально без
	дополнительного синка с сервером (cooldown известен из конфига; начало отсчёта
	приходит через AbilityFired-ремоут).
]]

local AbilityConfig = {}

export type AbilityKind =
	  "TimeLock"
	| "PoisonNova"
	| "EchoSlam"
	| "Fireball"
	| "Whirlwind"
	| "HealPulse"

export type AbilityParams = {
	-- Общие.
	radius: number?,         -- радиус AoE (Time Lock, Poison Nova, Echo Slam, Whirlwind)
	damage: number?,         -- мгновенный урон (Whirlwind, Echo Slam — base, Fireball)
	-- Time Lock / slow:
	freezeDuration: number?, -- сек freeze'а
	slowFactor: number?,     -- 0..1; 0 = full freeze
	-- Poison:
	poisonDuration: number?, -- сек DoT'а
	poisonDmgPerTick: number?,
	poisonTickInterval: number?,
	-- Echo Slam:
	bonusPerEnemy: number?,  -- доп. урон за каждого ближнего врага
	-- Fireball:
	maxRange: number?,       -- максимум расстояния поиска цели
	-- Heal Pulse:
	healAmount: number?,     -- сколько HP восстановить
	healThreshold: number?,  -- кастит только если currentHp/maxHp <= healThreshold (0..1)
}

export type Ability = {
	id: string,
	displayName: string,
	description: string,
	icon: string,
	iconColor: Color3,
	cooldown: number,
	kind: AbilityKind,
	params: AbilityParams,
}

----------------------------------------------------------------
-- Реестр
----------------------------------------------------------------

local ABILITIES: { Ability } = {
	{
		id = "time_lock_pulse",
		displayName = "Time Lock Pulse",
		description = "Замораживает всех врагов в радиусе 18 на 2.5 сек.",
		icon = "T",
		iconColor = Color3.fromRGB(120, 200, 255),
		cooldown = 9.0,
		kind = "TimeLock",
		params = {
			radius = 18,
			freezeDuration = 2.5,
			slowFactor = 0,    -- 0 = полная заморозка
			damage = 0,
		},
	},
	{
		id = "poison_nova",
		displayName = "Poison Nova",
		description = "Отравляет врагов в радиусе 16: 4 урона/тик в течение 5 сек.",
		icon = "P",
		iconColor = Color3.fromRGB(140, 220, 90),
		cooldown = 7.0,
		kind = "PoisonNova",
		params = {
			radius = 16,
			poisonDuration = 5.0,
			poisonDmgPerTick = 4,
			poisonTickInterval = 0.5,
		},
	},
	{
		id = "echo_slam",
		displayName = "Echo Slam",
		description = "Урон в радиусе 14: 15 + 5 за каждого ближнего врага.",
		icon = "E",
		iconColor = Color3.fromRGB(220, 140, 80),
		cooldown = 6.0,
		kind = "EchoSlam",
		params = {
			radius = 14,
			damage = 15,
			bonusPerEnemy = 5,
		},
	},
	{
		id = "fireball",
		displayName = "Fireball",
		description = "Падает с неба на ближайшего врага и оставляет кратер. 60 урона в радиусе 6.",
		icon = "F",
		iconColor = Color3.fromRGB(255, 120, 70),
		cooldown = 3.0,
		kind = "Fireball",
		params = {
			damage = 60,
			maxRange = 80,
			-- Patch 18: параметры визуала FireballFX.
			craterRadius = 6,        -- радиус AoE на земле (= радиус «кратера»)
			fallHeight = 45,         -- высота старта модельки над целью
			fallDuration = 0.4,      -- длительность падения
			craterLifetime = 2.0,    -- сколько живёт кратер до удаления
		},
	},
	{
		id = "whirlwind",
		displayName = "Whirlwind",
		description = "Раз в 5 сек наносит 25 урона всем врагам в радиусе 12.",
		icon = "W",
		iconColor = Color3.fromRGB(180, 180, 220),
		cooldown = 5.0,
		kind = "Whirlwind",
		params = {
			radius = 12,
			damage = 25,
		},
	},
	{
		id = "heal_pulse",
		displayName = "Heal Pulse",
		description = "При HP ниже 60% восстанавливает 35 HP. Cooldown 10 сек.",
		icon = "H",
		iconColor = Color3.fromRGB(255, 100, 130),
		cooldown = 10.0,
		kind = "HealPulse",
		params = {
			healAmount = 35,
			healThreshold = 0.6,
		},
	},
}

-- Index by id для быстрого Get'а.
local BY_ID: { [string]: Ability } = {}
for _, ab in ipairs(ABILITIES) do
	BY_ID[ab.id] = ab
end

----------------------------------------------------------------
-- API
----------------------------------------------------------------

--[[
	GetAll() -> { Ability }
	Полный реестр (read-only). Не мутировать.
]]
function AbilityConfig.GetAll(): { Ability }
	return ABILITIES
end

--[[
	Get(id) -> Ability | nil
]]
function AbilityConfig.Get(id: string): Ability?
	return BY_ID[id]
end

--[[
	MustGet(id) -> Ability
	Кидает ошибку, если id неизвестен.
]]
function AbilityConfig.MustGet(id: string): Ability
	local ab = BY_ID[id]
	assert(ab, ("[AbilityConfig] unknown ability id '%s'"):format(id))
	return ab
end

--[[
	GetCard(id) -> { id, displayName, description } | nil
	Минимальный payload для LevelUpModal (общий формат с UpgradeConfig.GetCard).
]]
export type Card = {
	id: string,
	displayName: string,
	description: string,
}

function AbilityConfig.GetCard(id: string): Card?
	local ab = BY_ID[id]
	if not ab then return nil end
	return {
		id = ab.id,
		displayName = ab.displayName,
		description = ab.description,
	}
end

--[[
	PickRandomExcluding(count, excludedIds) -> { string }
	Выбирает up to `count` случайных ability id'шек, исключая те, что в excludedIds.
	Используется XpSystem'ом, чтобы предложить игроку только те способности, которых
	у него ещё нет.

	Если в реестре осталось меньше способностей, чем count, возвращает все доступные.
]]
function AbilityConfig.PickRandomExcluding(count: number, excludedIds: { string }): { string }
	local exclSet: { [string]: boolean } = {}
	for _, id in ipairs(excludedIds) do
		exclSet[id] = true
	end

	local pool: { string } = {}
	for _, ab in ipairs(ABILITIES) do
		if not exclSet[ab.id] then
			table.insert(pool, ab.id)
		end
	end

	-- Fisher-Yates shuffle до нужного количества.
	local k = math.min(count, #pool)
	for i = 1, k do
		local j = math.random(i, #pool)
		pool[i], pool[j] = pool[j], pool[i]
	end

	local result: { string } = {}
	for i = 1, k do
		table.insert(result, pool[i])
	end
	return result
end

--[[
	IsValidId(id) -> boolean
	Защита от инъекций с клиента в ConfirmUpgrade.
]]
function AbilityConfig.IsValidId(id: string): boolean
	return BY_ID[id] ~= nil
end

return AbilityConfig
