--!strict
--[[
	UpgradeConfig
	=============
	Реестр апгрейдов, между которыми игрок выбирает на level-up'е.

	Каждый апгрейд:
		- `id`          — стабильный ключ, идёт в LevelUpPending / ConfirmUpgrade
		- `displayName` — заголовок карточки
		- `description` — короткое описание (под заголовком)
		- `apply(profile)` — детерминированно мутирует `PlayerProfile.Profile`.
		                    Запускается на сервере; никаких сайд-эффектов в Workspace.

	На ЭТАПЕ 7 это **не** заглушка: апгрейды реально модифицируют статы профиля,
	так что игроку видно эффект (больше урона, чаще атаки, выше HP, и т.д.).
	Реальные оружия / предметы / способности появятся в следующих этапах поверх
	этой структуры.

	Helper:
		`PickRandom(profile, n, rng?)` — возвращает массив из `n` уникальных id
		апгрейдов, исключая те, что уже непригодны (например attackInterval не
		может уйти в 0). Сейчас фильтра нет — все апгрейды можно брать многократно.

	Этот модуль — `shared`, чтобы клиентский LevelUpModal знал имена/описания
	без ремоут-зависимости. Сервер всегда — единственный источник истины: даже
	если клиент пришлёт левый id, `Get(id)` вернёт nil → ConfirmUpgrade игнорится.
]]

local UpgradeConfig = {}

----------------------------------------------------------------
-- Тип
----------------------------------------------------------------

export type Upgrade = {
	id: string,
	displayName: string,
	description: string,
	-- profile: PlayerProfile.Profile (избегаем циклической зависимости — здесь any)
	apply: (profile: any) -> (),
}

----------------------------------------------------------------
-- Реестр
----------------------------------------------------------------

local UPGRADES: { [string]: Upgrade } = {
	DamageUp = {
		id          = "DamageUp",
		displayName = "Sharper Bullets",
		description = "+5 damage per shot",
		apply = function(profile)
			profile.damage += 5
		end,
	},

	AttackSpeedUp = {
		id          = "AttackSpeedUp",
		displayName = "Rapid Fire",
		description = "-15% attack interval",
		apply = function(profile)
			-- Минимум 0.1 сек между атаками — иначе vfx/ремоуты захлёбываются.
			profile.attackInterval = math.max(0.1, profile.attackInterval * 0.85)
		end,
	},

	MaxHpUp = {
		id          = "MaxHpUp",
		displayName = "Tough Skin",
		description = "+25 max HP and full heal",
		apply = function(profile)
			profile.maxHp += 25
			-- Полная регенерация: профиль выставит maxHp, CombatSystem подтянет в Humanoid.
			profile._healToFull = true
		end,
	},

	AttackRangeUp = {
		id          = "AttackRangeUp",
		displayName = "Long Sight",
		description = "+15 attack range",
		apply = function(profile)
			profile.attackRange += 15
		end,
	},

	MoveSpeedUp = {
		id          = "MoveSpeedUp",
		displayName = "Swift Boots",
		description = "+2 move speed",
		apply = function(profile)
			profile.moveSpeed += 2
		end,
	},
}

----------------------------------------------------------------
-- Публичный API
----------------------------------------------------------------

function UpgradeConfig.Get(id: string): Upgrade?
	return UPGRADES[id]
end

function UpgradeConfig.GetAllIds(): { string }
	local out: { string } = {}
	for id, _ in pairs(UPGRADES) do
		table.insert(out, id)
	end
	return out
end

function UpgradeConfig.GetCard(id: string): { id: string, displayName: string, description: string }?
	local u = UPGRADES[id]
	if not u then return nil end
	return { id = u.id, displayName = u.displayName, description = u.description }
end

--[[
	PickRandom(n)
	Возвращает массив из n уникальных id апгрейдов. Если апгрейдов меньше n —
	возвращает столько, сколько есть.
	rng — опциональный Random для детерминизма в тестах; по умолчанию math.random.
]]
function UpgradeConfig.PickRandom(n: number, rng: Random?): { string }
	local pool = UpgradeConfig.GetAllIds()
	-- Fisher-Yates partial shuffle.
	local count = math.min(n, #pool)
	for i = 1, count do
		local j: number
		if rng then
			j = rng:NextInteger(i, #pool)
		else
			j = math.random(i, #pool)
		end
		pool[i], pool[j] = pool[j], pool[i]
	end
	local out: { string } = {}
	for i = 1, count do
		table.insert(out, pool[i])
	end
	return out
end

return UpgradeConfig
