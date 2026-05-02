--!strict
--[[
	AbilitySystem (server) — Patch 17 / Patch 18
	==============================================
	Серверная система способностей.

	Patch 17 — база:
		- Игрок набирает до 4 способностей за забег (1 каждые 5 уровней).
		- Каждый слот имеет cooldown, который тикает на Heartbeat'е.

	Patch 18 — все способности стали АКТИВНЫМИ:
		- Авто-каст убран. Серверный Heartbeat теперь ТОЛЬКО тикает cooldown'ы.
		- Каст инициируется клиентом через RequestCastAbility(slotIdx) — клавиши
		  1/2/3/4 или клик по слоту в HUD.
		- Сервер проверяет cooldown и состояние (InGame, !paused), применяет эффект,
		  палит cooldown и шлёт AbilityFired для визуала.
		- Fireball теперь вызывает FireballFX (падение модельки из ReplicatedStorage.
		  Assets.FireBall + кратер на 2 сек) с фолбэком на ProjectileSystem.FirePlayer.

	Pause:
		- Во время level-up'а profile.paused=true → RequestCastAbility отклоняется,
		  Heartbeat-тик cooldown'ов стоит — после снятия всё продолжается.

	Авторитативность:
		- Урон — через CombatSystem.DealDamage (тот же путь, что и обычная атака:
		  DamageDealt + EnemyKilled signal → XpSystem / WaveManager / RunStats).
		- Slow / poison — через EnemySpawner.ApplySlow / ApplyPoison.
		- Heal — напрямую через Humanoid.Health.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local AbilityConfig = require(Shared:WaitForChild("AbilityConfig"))

local Server = script.Parent
local PlayerProfile = require(Server:WaitForChild("PlayerProfile"))
local EnemySpawner = require(Server:WaitForChild("EnemySpawner"))
local CombatSystem = require(Server:WaitForChild("CombatSystem"))
local GameStateManager = require(Server:WaitForChild("GameStateManager"))
local ProjectileSystem = require(Server:WaitForChild("ProjectileSystem"))
local FireballFX = require(Server:WaitForChild("FireballFX"))
local AbilityVFX = require(Server:WaitForChild("AbilityVFX"))

local AbilitySystem = {}

local MAX_ABILITIES = 4

local heartbeatConn: RBXScriptConnection? = nil
local initialized = false

local function log(fmt: string, ...)
	print(("[AbilitySystem] " .. fmt):format(...))
end

local function getHRP(player: Player): BasePart?
	local char = player.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

local function getHumanoid(player: Player): Humanoid?
	local char = player.Character
	if not char then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	return hum
end

----------------------------------------------------------------
-- Эффекты
----------------------------------------------------------------

--[[
	tryFire(player, profile, slotIdx, slot, ability)
		-> boolean (effect-hit, чисто информативный)

	Patch 18: способности АКТИВНЫЕ — cooldown палится вызывающей стороной
	всегда (handleCastRequest). tryFire применяет эффект и возвращает был ли
	реальный effect-hit (для логов / возможного звука «промах»). На cooldown
	это не влияет.
]]
local function tryFire(
	player: Player,
	_profile: PlayerProfile.Profile,
	slotIdx: number,
	_slot: PlayerProfile.AbilitySlot,
	ability: AbilityConfig.Ability
): boolean
	local kind = ability.kind
	local params = ability.params

	if kind == "HealPulse" then
		local hum = getHumanoid(player)
		if not hum then return false end
		local maxHp = hum.MaxHealth
		if maxHp <= 0 then return false end
		-- Patch 18: в active-режиме healThreshold больше не фильтрует каст —
		-- игрок сам решает, когда лечиться. CD палится всегда.
		local healAmount = params.healAmount or 30
		hum.Health = math.min(maxHp, hum.Health + healAmount)
		-- Patch 19: heal glow VFX.
		AbilityVFX.HealPulse(player.Character)
		log("%s heal_pulse +%d hp (%.0f/%.0f)", player.Name, healAmount, hum.Health, maxHp)
		return true
	end

	-- Все остальные эффекты — позиционные (AoE вокруг игрока или single-target).
	local hrp = getHRP(player)
	if not hrp then return false end
	local origin = hrp.Position

	if kind == "TimeLock" then
		local radius = params.radius or 18
		local parts = EnemySpawner.GetEnemiesInRadius(player, origin, radius)
		local duration = params.freezeDuration or 2.5
		local factor = params.slowFactor or 0
		for _, part in ipairs(parts) do
			EnemySpawner.ApplySlow(player, part, duration, factor)
		end
		-- Patch 19: freeze AoE VFX.
		AbilityVFX.TimeLockPulse(origin, radius, duration)
		log("%s time_lock_pulse: %d enemies frozen for %.1fs", player.Name, #parts, duration)
		return #parts > 0
	end

	if kind == "PoisonNova" then
		local radius = params.radius or 16
		local parts = EnemySpawner.GetEnemiesInRadius(player, origin, radius)
		local duration = params.poisonDuration or 5.0
		local dmgPerTick = params.poisonDmgPerTick or 4
		local interval = params.poisonTickInterval or 0.5
		for _, part in ipairs(parts) do
			EnemySpawner.ApplyPoison(player, part, duration, dmgPerTick, interval)
		end
		-- Patch 19: poison cloud VFX.
		AbilityVFX.PoisonNova(origin, radius)
		log("%s poison_nova: %d enemies poisoned (%d/%.1fs * %.1fs)",
			player.Name, #parts, dmgPerTick, interval, duration)
		return #parts > 0
	end

	if kind == "EchoSlam" then
		local radius = params.radius or 14
		local parts = EnemySpawner.GetEnemiesInRadius(player, origin, radius)
		if #parts == 0 then
			log("%s echo_slam: no targets", player.Name)
			return false
		end
		local base = params.damage or 15
		local bonus = params.bonusPerEnemy or 5
		local total = base + bonus * (#parts - 1)
		for _, part in ipairs(parts) do
			CombatSystem.DealDamage(player, part, total)
		end
		-- Patch 19: shockwave VFX (scaled by enemy count).
		AbilityVFX.EchoSlam(origin, radius, #parts)
		log("%s echo_slam: %d enemies hit for %d each (base %d + %d*%d)",
			player.Name, #parts, total, base, bonus, (#parts - 1))
		return true
	end

	if kind == "Whirlwind" then
		local radius = params.radius or 12
		local parts = EnemySpawner.GetEnemiesInRadius(player, origin, radius)
		local damage = params.damage or 25
		for _, part in ipairs(parts) do
			CombatSystem.DealDamage(player, part, damage)
		end
		-- Patch 19: whirlwind VFX.
		AbilityVFX.Whirlwind(origin, radius)
		log("%s whirlwind: %d enemies hit for %d each", player.Name, #parts, damage)
		return #parts > 0
	end

	if kind == "Fireball" then
		local maxRange = params.maxRange or 80
		local damage = params.damage or 60
		-- Ищем ближайшего врага в радиусе maxRange.
		local pool = EnemySpawner.GetPool(player)
		if not pool then
			log("%s fireball: no pool", player.Name)
			return false
		end
		local bestPart: Part? = nil
		local bestDsq = maxRange * maxRange
		for part, entry in pairs(pool) do
			if part.Parent and entry.hp > 0 then
				local d = part.Position - origin
				local dsq = d.X * d.X + d.Z * d.Z
				if dsq <= bestDsq then
					bestDsq = dsq
					bestPart = part
				end
			end
		end
		if not bestPart then
			log("%s fireball: no target in range %d", player.Name, maxRange)
			return false
		end
		local targetPart: Part = bestPart
		local targetPos = targetPart.Position
		local craterRadius = params.craterRadius or 6
		local fallHeight = params.fallHeight or 45
		local fallDuration = params.fallDuration or 0.4
		local craterLifetime = params.craterLifetime or 2.0

		-- Patch 18.1: спавн модели НАД ИГРОКОМ, полёт по дуге к врагу.
		-- Patch 18.2: модель ориентируется по вектору полёта (CFrame.lookAt
		-- внутри FireballFX) и приземляется прямо в targetPos (без raycast'а
		-- на землю — юзер уточнил, что предыдущее поведение было правильным).
		local startPos = origin + Vector3.new(0, fallHeight, 0)

		-- Patch 18: падающая модель из ReplicatedStorage.Assets.FireBall.
		-- Урон наносится в момент приземления всем в радиусе кратера.
		-- Если модели нет — фолбэк на ProjectileSystem.FirePlayer (мгновенный удар).
		local spawned = FireballFX.Spawn(player, targetPos, {
			startPos = startPos,
			radius = craterRadius,
			fallHeight = fallHeight,
			fallDuration = fallDuration,
			craterLifetime = craterLifetime,
			onLanded = function()
				local hits = EnemySpawner.GetEnemiesInRadius(player, targetPos, craterRadius)
				if #hits == 0 and targetPart.Parent then
					CombatSystem.DealDamage(player, targetPart, damage)
				else
					for _, p in ipairs(hits) do
						CombatSystem.DealDamage(player, p, damage)
					end
				end
			end,
		})
		if not spawned then
			ProjectileSystem.FirePlayer(player, origin, targetPart)
			CombatSystem.DealDamage(player, targetPart, damage)
			log("%s fireball (fallback homing): %d damage", player.Name, damage)
		else
			log("%s fireball: model spawned, target=(%.1f,%.1f,%.1f), %d dmg on land",
				player.Name, targetPos.X, targetPos.Y, targetPos.Z, damage)
		end
		return true
	end

	warn(("[AbilitySystem] unknown ability kind '%s' (id=%s, slot=%d)")
		:format(tostring(kind), ability.id, slotIdx))
	return false
end

----------------------------------------------------------------
-- Heartbeat: только cooldown'ы (Patch 18)
----------------------------------------------------------------

local function onHeartbeat(dt: number)
	for _, player in ipairs(Players:GetPlayers()) do
		if GameStateManager.GetState(player) ~= "InGame" then
			continue
		end

		local profile = PlayerProfile.Get(player)
		if profile.paused then
			continue
		end

		for _, slot in ipairs(profile.abilities) do
			if slot.cooldown > 0 then
				slot.cooldown -= dt
				if slot.cooldown < 0 then slot.cooldown = 0 end
			end
		end
	end
end

--[[
	handleCastRequest(player, slotIdx) (Patch 18)
	Обрабатывает клиентский запрос на каст слота. Отклоняет всё невалидное:
		- slotIdx вне 1..MAX_ABILITIES;
		- игрок не InGame;
		- profile.paused (лвл-ап);
		- слот пустой;
		- cooldown > 0 (тихо игнор — HUD сам показывает cooldown).
	Если всё ок — вызывает tryFire и ВСЕГДА выставляет cooldown (игрок выбрал
	кастовать — cooldown горит даже при выстреле в пустоту).
]]
local function handleCastRequest(player: Player, slotIdx: any)
	if typeof(slotIdx) ~= "number" then return end
	local idx = math.floor(slotIdx)
	if idx < 1 or idx > MAX_ABILITIES then return end
	if GameStateManager.GetState(player) ~= "InGame" then return end

	local profile = PlayerProfile.Get(player)
	if profile.paused then return end

	local slot = profile.abilities[idx]
	if not slot then return end
	if slot.cooldown > 0 then
		return
	end

	local ability = AbilityConfig.Get(slot.id)
	if not ability then return end

	local _hit = tryFire(player, profile, idx, slot, ability)
	slot.cooldown = ability.cooldown
	local ev = Remotes.GetEvent(Remotes.Names.AbilityFired)
	ev:FireClient(player, idx)
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

--[[
	GrantAbility(player, abilityId)
		-> slotIdx | nil
	Добавляет способность игроку (если ещё не достигнут лимит и id валиден).
	Возвращает индекс слота (1..MAX_ABILITIES) или nil, если не добавлена.
]]
function AbilitySystem.GrantAbility(player: Player, abilityId: string): number?
	local ability = AbilityConfig.Get(abilityId)
	if not ability then
		warn(("[AbilitySystem] %s: GrantAbility unknown id '%s'"):format(player.Name, abilityId))
		return nil
	end
	local profile = PlayerProfile.Get(player)
	if #profile.abilities >= MAX_ABILITIES then
		warn(("[AbilitySystem] %s: GrantAbility refused (max %d reached)")
			:format(player.Name, MAX_ABILITIES))
		return nil
	end
	-- Защита от дублей (на всякий — XpSystem уже исключает уже-взятые).
	for _, slot in ipairs(profile.abilities) do
		if slot.id == abilityId then
			warn(("[AbilitySystem] %s: GrantAbility duplicate id '%s' ignored")
				:format(player.Name, abilityId))
			return nil
		end
	end

	local slot: PlayerProfile.AbilitySlot = {
		id = abilityId,
		cooldown = 0,  -- Patch 18: active-режим — способность сразу готова.
	}
	table.insert(profile.abilities, slot)
	local slotIdx = #profile.abilities

	local ev = Remotes.GetEvent(Remotes.Names.AbilityAcquired)
	ev:FireClient(player, slotIdx, abilityId)

	log("%s acquired ability '%s' (slot %d/%d)", player.Name, abilityId, slotIdx, MAX_ABILITIES)
	return slotIdx
end

--[[
	GetAbilityCount(player) -> number
	Сколько способностей уже взято (0..MAX_ABILITIES).
]]
function AbilitySystem.GetAbilityCount(player: Player): number
	local profile = PlayerProfile.Get(player)
	return #profile.abilities
end

--[[
	GetAbilityIds(player) -> { string }
	Идентификаторы уже взятых способностей (для XpSystem'а: исключить из выбора).
]]
function AbilitySystem.GetAbilityIds(player: Player): { string }
	local profile = PlayerProfile.Get(player)
	local ids: { string } = {}
	for _, slot in ipairs(profile.abilities) do
		table.insert(ids, slot.id)
	end
	return ids
end

--[[
	IsFull(player) -> boolean
	True если игрок уже взял MAX_ABILITIES (4) способностей.
]]
function AbilitySystem.IsFull(player: Player): boolean
	return AbilitySystem.GetAbilityCount(player) >= MAX_ABILITIES
end

--[[
	MaxAbilities() -> number
	Константа лимита — для XpSystem / UI / тестов.
]]
function AbilitySystem.MaxAbilities(): number
	return MAX_ABILITIES
end

--[[
	ResetForPlayer(player)
	Сбрасывает все слоты (используется на InGame / Restart / OnLeaveGame).
	PlayerProfile.Reset уже обнуляет profile.abilities, эта функция дополнительно
	уведомляет клиента (AbilitiesReset-ремоут), чтобы HUD очистил отображение.
]]
function AbilitySystem.ResetForPlayer(player: Player)
	local profile = PlayerProfile.Get(player)
	profile.abilities = {}
	local ev = Remotes.GetEvent(Remotes.Names.AbilitiesReset)
	ev:FireClient(player)
end

function AbilitySystem.Init()
	if initialized then return end
	initialized = true

	heartbeatConn = RunService.Heartbeat:Connect(onHeartbeat)

	-- Patch 18: клиент инициирует каст через RequestCastAbility(slotIdx).
	local castEv = Remotes.GetEvent(Remotes.Names.RequestCastAbility)
	castEv.OnServerEvent:Connect(function(player, slotIdx)
		handleCastRequest(player, slotIdx)
	end)

	Players.PlayerRemoving:Connect(function(player)
		-- Сбрасывать слоты не обязательно — PlayerProfile.Cleanup всё равно
		-- уберёт профиль, но если он остался — обнулим вручную.
		local profile = PlayerProfile.Get(player)
		profile.abilities = {}
	end)

	log("initialized (max %d abilities/run, active-cast mode)", MAX_ABILITIES)
end

return AbilitySystem
