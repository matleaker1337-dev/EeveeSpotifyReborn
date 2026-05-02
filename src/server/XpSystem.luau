--!strict
--[[
	XpSystem (server)
	=================
	Начисляет XP за убийства врагов и выдаёт уровни. На level-up'е:

		1. Поднимает `profile.level`, считает новый `xpToNext`.
		2. Ставит `profile.paused = true` — `CombatSystem` не атакует, `EnemySpawner.SetPaused`
		   замораживает движение/стрельбу врагов, Humanoid.WalkSpeed = 0 (игрок не ходит).
		3. Выбирает 3 случайных id апгрейдов из `UpgradeConfig` и шлёт `LevelUpPending(choices)`.
		4. Ждёт `ConfirmUpgrade(upgradeId)` от клиента.
		5. Применяет апгрейд (`UpgradeConfig.Get(id).apply(profile)`),
		   синхронизирует Humanoid (`CombatSystem.ApplyProfileToHumanoid`),
		   снимает паузу.

	XP за убийство:
		- Melee = 1
		- Ranged = 2

	Пороги уровней (накапливаемое в текущем уровне, не суммарное):
		- L1 → L2: 5 xp
		- следующий = round(prev * 1.4) с минимумом +2

	Обработка некорректного клиента:
		- ConfirmUpgrade с id, которого нет в pendingChoices, → warn + игнор.
		- Двойной ConfirmUpgrade в одном level-up'е → второй игнорится.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local UpgradeConfig = require(Shared:WaitForChild("UpgradeConfig"))
local AbilityConfig = require(Shared:WaitForChild("AbilityConfig"))

local Server = script.Parent
assert(Server, "XpSystem: script.Parent missing")
local PlayerProfile = require(Server:WaitForChild("PlayerProfile"))
local CombatSystem = require(Server:WaitForChild("CombatSystem"))
local EnemySpawner = require(Server:WaitForChild("EnemySpawner"))
local ProjectileSystem = require(Server:WaitForChild("ProjectileSystem"))
local AbilitySystem = require(Server:WaitForChild("AbilitySystem"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

local XP_PER_TYPE: { [string]: number } = {
	Melee = 1,
	Ranged = 2,
}

local CHOICES_PER_LEVEL = 3

-- Patch 17: каждые ABILITY_LEVEL_INTERVAL уровней (5, 10, 15, 20…) выдаётся
-- выбор способности вместо обычного апгрейда. Ограничено
-- AbilitySystem.MaxAbilities() (4) способностей на забег.
local ABILITY_LEVEL_INTERVAL = 5

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

local XpSystem = {}

local initialized = false
local pendingResolved: { [Player]: boolean } = {} -- защита от двойного ConfirmUpgrade

local function log(fmt: string, ...)
	print(("[XpSystem] " .. fmt):format(...))
end

local function nextThreshold(prev: number): number
	return math.max(prev + 2, math.floor(prev * 1.4 + 0.5))
end

local function fireXpChanged(player: Player, profile: PlayerProfile.Profile)
	local ev = Remotes.GetEvent(Remotes.Names.XpChanged)
	ev:FireClient(player, profile.xp, profile.level, profile.xpToNext)
end

--[[
	fireStatsChanged(player, profile)
	Шлёт клиенту текущие боевые статы. Вызывается:
		- в OnInGame (начальные дефолты 10 dmg / 0.5с / range 50)
		- после применения апгрейда (DamageUp / AttackSpeedUp / и т.д.)
	Нужен, чтобы PlayerHud показывал «DMG: 25» и будущие статы в строке под барами.
]]
local function fireStatsChanged(player: Player, profile: PlayerProfile.Profile)
	local ev = Remotes.GetEvent(Remotes.Names.StatsChanged)
	ev:FireClient(player, {
		damage = profile.damage,
		attackInterval = profile.attackInterval,
		attackRange = profile.attackRange,
		maxHp = profile.maxHp,
		moveSpeed = profile.moveSpeed,
	})
end

--[[
	shouldOfferAbility(profile) -> boolean
	Patch 17: правило «каждые 5 лвлов — 1 способность, max 4 за игру».
	Не предлагаем способность, если:
		- уровень не кратен 5 (обычный апгрейд);
		- лимит способностей исчерпан (откатываемся на статы);
		- все способности из AbilityConfig уже взяты (это равносильно лимиту).
]]
local function shouldOfferAbility(profile: PlayerProfile.Profile, player: Player): boolean
	if profile.level % ABILITY_LEVEL_INTERVAL ~= 0 then
		return false
	end
	if AbilitySystem.IsFull(player) then
		return false
	end
	local owned = AbilitySystem.GetAbilityIds(player)
	local availableCount = #AbilityConfig.GetAll() - #owned
	return availableCount > 0
end

local function startLevelUp(player: Player, profile: PlayerProfile.Profile)
	-- Замораживаем мир.
	profile.paused = true
	pendingResolved[player] = false
	EnemySpawner.SetPaused(player, true)
	-- Patch 16: во время паузы замораживаем и снаряды — вражеские пули,
	-- которые уже в полёте, раньше продолжали двигаться и могли убить игрока
	-- в момент выбора апгрейда.
	ProjectileSystem.SetPaused(player, true)

	-- Игрок: WalkSpeed = 0 (Humanoid живой, но стоит на месте).
	local char = player.Character
	if char then
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.WalkSpeed = 0
		end
	end

	-- Patch 17: выбираем kind — Ability на каждом 5-м уровне (пока есть слоты),
	-- иначе обычный Stat-апгрейд.
	local cards: { { id: string, displayName: string, description: string } } = {}
	local ids: { string } = {}
	local kind: "Stat" | "Ability"

	if shouldOfferAbility(profile, player) then
		kind = "Ability"
		local owned = AbilitySystem.GetAbilityIds(player)
		ids = AbilityConfig.PickRandomExcluding(CHOICES_PER_LEVEL, owned)
		for _, id in ipairs(ids) do
			local card = AbilityConfig.GetCard(id)
			if card then
				table.insert(cards, card)
			end
		end
	else
		kind = "Stat"
		ids = UpgradeConfig.PickRandom(CHOICES_PER_LEVEL)
		for _, id in ipairs(ids) do
			local card = UpgradeConfig.GetCard(id)
			if card then
				table.insert(cards, card)
			end
		end
	end

	profile.pendingChoices = ids
	profile.pendingKind = kind

	local ev = Remotes.GetEvent(Remotes.Names.LevelUpPending)
	ev:FireClient(player, { kind = kind, cards = cards })

	log("%s level-up to %d (%s), choices: %s",
		player.Name, profile.level, kind, table.concat(ids, ", "))
end

local function resolveLevelUp(player: Player, choiceId: string)
	local profile = PlayerProfile.Get(player)
	if not profile.paused then
		warn(("[XpSystem] %s: ConfirmUpgrade без активного level-up'а"):format(player.Name))
		return
	end
	if pendingResolved[player] then
		-- Игрок дважды кликнул — игнорим.
		return
	end
	local pending = profile.pendingChoices
	if not pending then return end

	-- Проверяем, что id из исходного списка choices.
	local found = false
	for _, id in ipairs(pending) do
		if id == choiceId then found = true; break end
	end
	if not found then
		warn(("[XpSystem] %s: invalid choiceId '%s' (not in choices)"):format(player.Name, tostring(choiceId)))
		return
	end

	-- Patch 17: разветвляемся по profile.pendingKind.
	local kind = profile.pendingKind or "Stat"
	if kind == "Ability" then
		if not AbilityConfig.IsValidId(choiceId) then
			warn(("[XpSystem] %s: invalid abilityId '%s'"):format(player.Name, tostring(choiceId)))
			return
		end
		pendingResolved[player] = true
		AbilitySystem.GrantAbility(player, choiceId)
		log("%s acquired ability '%s'", player.Name, choiceId)
	else
		local upgrade = UpgradeConfig.Get(choiceId)
		if not upgrade then
			warn(("[XpSystem] %s: unknown upgrade '%s'"):format(player.Name, tostring(choiceId)))
			return
		end
		pendingResolved[player] = true
		-- Применяем — мутирует profile.
		upgrade.apply(profile)
		-- Подтягиваем maxHp / moveSpeed → Humanoid (heal-to-full если был флаг).
		CombatSystem.ApplyProfileToHumanoid(player)
		-- Новые статы → HUD.
		fireStatsChanged(player, profile)
		log("%s applied upgrade '%s'", player.Name, choiceId)
	end

	-- Восстанавливаем WalkSpeed (не 0). ApplyProfileToHumanoid выше это делает
	-- для Stat-ветки; для Ability-ветки явно пробросим moveSpeed из profile.
	if kind == "Ability" then
		local char = player.Character
		if char then
			local hum = char:FindFirstChildOfClass("Humanoid")
			if hum then
				hum.WalkSpeed = profile.moveSpeed
			end
		end
	end

	-- Снимаем паузу.
	profile.paused = false
	profile.pendingChoices = nil
	profile.pendingKind = nil
	EnemySpawner.SetPaused(player, false)
	-- Patch 16: размораживаем снаряды. ProjectileSystem.SetPaused сам
	-- сдвинет expiresAt на длину паузы, чтобы 20-сек таймер не сгорел в фоне.
	ProjectileSystem.SetPaused(player, false)

	-- Может в очереди ещё level-up (если перенакопили xp за тот же тик).
	if profile.xp >= profile.xpToNext then
		profile.xp -= profile.xpToNext
		profile.level += 1
		profile.xpToNext = nextThreshold(profile.xpToNext)
		fireXpChanged(player, profile)
		startLevelUp(player, profile)
	else
		fireXpChanged(player, profile)
	end
end

local function onEnemyKilled(player: Player, _part: Part, meta: any)
	local profile = PlayerProfile.Get(player)
	local typeStr = (meta and meta.type) or "Melee"
	local xpGain = XP_PER_TYPE[typeStr] or 1

	profile.xp += xpGain

	-- Может перебрать порог, причём за один тик можно получить несколько уровней.
	if profile.xp >= profile.xpToNext and not profile.paused then
		profile.xp -= profile.xpToNext
		profile.level += 1
		profile.xpToNext = nextThreshold(profile.xpToNext)
		fireXpChanged(player, profile)
		startLevelUp(player, profile)
	else
		fireXpChanged(player, profile)
	end
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function XpSystem.OnInGame(player: Player)
	-- Профиль уже сброшен в CombatSystem.OnInGame → PlayerProfile.Reset.
	-- Сообщим клиенту начальные значения, чтобы HUD показал 0/5 на L1.
	local profile = PlayerProfile.Get(player)
	pendingResolved[player] = nil
	fireXpChanged(player, profile)
	fireStatsChanged(player, profile)
	-- Patch 17: сброс слотов способностей + уведомить HUD.
	AbilitySystem.ResetForPlayer(player)
end

function XpSystem.OnLeaveGame(player: Player)
	local profile = PlayerProfile.Get(player)
	-- Аккуратно снимем паузу, если игрок ушёл прямо во время level-up'а.
	if profile.paused then
		profile.paused = false
		profile.pendingChoices = nil
		profile.pendingKind = nil
		EnemySpawner.SetPaused(player, false)
		-- Patch 16: и снаряды тоже (на случай выхода в Lobby во время level-up'а).
		ProjectileSystem.SetPaused(player, false)
	end
	pendingResolved[player] = nil
	-- Patch 17: выход в Lobby тоже сбрасывает слоты (и сообщает HUD'у).
	AbilitySystem.ResetForPlayer(player)
end

function XpSystem.Init()
	if initialized then return end
	initialized = true

	CombatSystem.EnemyKilled:Connect(onEnemyKilled)

	local confirmRemote = Remotes.GetEvent(Remotes.Names.ConfirmUpgrade)
	confirmRemote.OnServerEvent:Connect(function(player, upgradeId)
		if typeof(upgradeId) ~= "string" then
			warn(("[XpSystem] %s: ConfirmUpgrade non-string"):format(player.Name))
			return
		end
		resolveLevelUp(player, upgradeId)
	end)

	Players.PlayerRemoving:Connect(function(player)
		pendingResolved[player] = nil
	end)

	log("initialized")
end

return XpSystem
