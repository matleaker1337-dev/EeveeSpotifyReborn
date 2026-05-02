--!strict
--[[
	CombatSystem (server)
	=====================
	Серверно-авторитативная боевая система. Делает три вещи:

		1. Авто-атака игрока. Каждый attackInterval секунд игрок (если в InGame)
		   выбирает цель по своему `targetingMode` (Nearest / LowestHP / HighestHP)
		   и наносит damage урон. Цель — Part из `EnemySpawner.GetPool(player)`,
		   расстояние ≤ attackRange. Урон идёт через `EnemySpawner.ApplyDamage`,
		   атрибут "HP" Part'ы автоматически синкается → клиентский HP-бар видит.

		2. Контактный урон от Melee-врагов по игроку. Каждый Melee-враг,
		   находящийся внутри `MELEE_TOUCH_RANGE` от Humanoid'а, раз в
		   `MELEE_ATTACK_INTERVAL` секунд бьёт игрока на `stats.damage`.
		   Реализовано через `entry.meleeAttackTimer` в самом EnemySpawner pool.

		3. Смерть игрока. Подписка на `Humanoid.Died` → SetState(Death).

	Что НЕ делает:
		- Снаряды Ranged-врагов. Cooldown в EnemySpawner уже тикает,
		  но визуальная стрельба и урон через snared будет позже.
		- Крит / разные оружия / способности → это отдельные слои поверх.
		- XP / уровни / лут → отдельная система, подпишется на `EnemyKilled`.
		- HP-бары / damage numbers / death-screen UI — это клиент.

	Связь с FSM:
		- На входе в InGame: PlayerProfile.Reset; CombatSystem начнёт тикать.
		- На выходе в Lobby/Death: текущий таргет очищается, ничего не атакуется.
		- На Humanoid.Died → SetState(Death).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local TargetingModes = require(Shared:WaitForChild("TargetingModes"))

local Server = script.Parent
assert(Server, "CombatSystem: script.Parent missing")
local EnemySpawner = require(Server:WaitForChild("EnemySpawner"))
local PlayerProfile = require(Server:WaitForChild("PlayerProfile"))
local GameStateManager = require(Server:WaitForChild("GameStateManager"))
local ProjectileSystem = require(Server:WaitForChild("ProjectileSystem"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

-- Контактный урон Melee-врагов по игроку:
local MELEE_TOUCH_RANGE       = 4.0     -- units (центр игрока ↔ центр врага)
local MELEE_ATTACK_INTERVAL   = 1.0     -- сек между ударами одного врага

-- Защита от спама ремоутов SetTargetingMode (если клиент захочет поломать):
local SET_MODE_MIN_INTERVAL   = 0.1     -- сек

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

----------------------------------------------------------------
-- Мини-Signal (server-side, для подписок XpSystem / RunStats / WaveManager)
----------------------------------------------------------------
type Connection = { Disconnect: (Connection) -> () }

local Signal = {}
Signal.__index = Signal

local function newSignal()
	return setmetatable({ _handlers = {} }, Signal)
end

function Signal:Connect(fn: (...any) -> ()): Connection
	local handlers = self._handlers
	table.insert(handlers, fn)
	local conn
	conn = {
		Disconnect = function()
			for i, h in ipairs(handlers) do
				if h == fn then table.remove(handlers, i); break end
			end
		end,
	}
	return conn
end

function Signal:Fire(...)
	local snapshot = table.clone(self._handlers)
	for _, fn in ipairs(snapshot) do
		task.spawn(fn, ...)
	end
end

local CombatSystem = {}

-- Server-side событие: фактическая смерть врага (player, killedPart, enemyEntry).
-- На него подписываются XpSystem, WaveManager, RunStats. Клиенту параллельно
-- идёт `Remotes.EnemyKilled` (для звуков / VFX позже).
CombatSystem.EnemyKilled = newSignal()

local initialized = false
local heartbeatConn: RBXScriptConnection? = nil
local lastModeChangeAt: { [Player]: number } = {}
local diedConns: { [Player]: RBXScriptConnection } = {}

local function log(fmt: string, ...)
	print(("[CombatSystem] " .. fmt):format(...))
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
	local h = char:FindFirstChildOfClass("Humanoid")
	return h
end

----------------------------------------------------------------
-- Поиск цели
----------------------------------------------------------------

--[[
	findTarget(player, profile)
	Возвращает Part лучшего врага по `profile.targetingMode` в пределах
	`profile.attackRange`, или nil если в радиусе пусто.

	Algorithm:
		Nearest:    score = distance²  (минимум)
		LowestHP:   score = entry.hp   (минимум)
		HighestHP:  score = -entry.hp  (минимум)
	Tie-break: pairs() порядком, что детерминировано в пределах одного pairs-обхода.
]]
local function findTarget(player: Player, profile: PlayerProfile.Profile): Part?
	local pool = EnemySpawner.GetPool(player)
	if not pool then return nil end

	local hrp = getHRP(player)
	if not hrp then return nil end

	local px, pz = hrp.Position.X, hrp.Position.Z
	local rangeSq = profile.attackRange * profile.attackRange
	local mode = profile.targetingMode

	local bestPart: Part? = nil
	local bestScore = math.huge

	for part, entry in pairs(pool) do
		if part.Parent and entry.hp > 0 then
			local dx = part.Position.X - px
			local dz = part.Position.Z - pz
			local dsq = dx * dx + dz * dz
			if dsq <= rangeSq then
				local score: number
				if mode == TargetingModes.LOWEST_HP then
					score = entry.hp
				elseif mode == TargetingModes.HIGHEST_HP then
					score = -entry.hp
				else
					score = dsq -- Nearest
				end
				if score < bestScore then
					bestScore = score
					bestPart = part
				end
			end
		end
	end

	return bestPart
end

----------------------------------------------------------------
-- Авто-атака игрока (один тик)
----------------------------------------------------------------

--[[
	dealDamageInternal(player, target, damage)
		-> hpLeft, killed, maxHp
	Общая внутренняя функция нанесения урона от имени игрока:
		1. ApplyDamage в EnemySpawner (авторитативный HP).
		2. DamageDealt-ремоут для floating-text.
		3. Если killed — EnemyKilled-ремоут + CombatSystem.EnemyKilled signal
		   (это важно: WaveManager / XpSystem / RunStats подписаны на signal,
		   иначе kill от способности не даст XP и не будет засчитан в волне).

	Используется в fireAttack и в AbilitySystem (Patch 17).
]]
local function dealDamageInternal(player: Player, target: Part, damage: number): (number, boolean, number)
	local entryBefore = EnemySpawner.GetEntry(player, target)
	local enemyTypeId = entryBefore and entryBefore.stats.id or "Unknown"
	local enemyType   = entryBefore and entryBefore.stats.type or "Melee"

	local hpLeft, killed, maxHp = EnemySpawner.ApplyDamage(player, target, damage)

	-- Damage number — событие на клиента для floating-text.
	local dmgEv = Remotes.GetEvent(Remotes.Names.DamageDealt)
	dmgEv:FireClient(player, target, damage, hpLeft, maxHp)

	if killed then
		local killEv = Remotes.GetEvent(Remotes.Names.EnemyKilled)
		killEv:FireClient(player, target)
		-- Server-side hook: WaveManager / XpSystem / RunStats слушают это.
		CombatSystem.EnemyKilled:Fire(player, target, {
			id = enemyTypeId,
			type = enemyType,
		})
	end

	return hpLeft, killed, maxHp
end

local function fireAttack(player: Player, profile: PlayerProfile.Profile)
	local target = findTarget(player, profile)

	-- Broadcast TargetChanged даже если цель = nil (клиент уберёт HP-бар).
	if target ~= profile.currentTarget then
		profile.currentTarget = target
		local ev = Remotes.GetEvent(Remotes.Names.TargetChanged)
		ev:FireClient(player, target)
	end

	if not target then
		return
	end

	-- Визуальный снаряд (cosmetic, server-replicated). Спавним ДО ApplyDamage,
	-- чтобы targetPart был ещё живой и снаряд успел захватить homing-привязку.
	-- ProjectileSystem сохранит fallback-позицию, так что если враг умрёт
	-- от этого же удара, снаряд долетит до его последней позиции.
	local hrp = getHRP(player)
	if hrp then
		ProjectileSystem.FirePlayer(player, hrp.Position, target)
	end

	local _hpLeft, killed, _maxHp = dealDamageInternal(player, target, profile.damage)

	if killed then
		-- Сразу обнуляем currentTarget — cancellation TargetChanged произойдёт на
		-- следующем findTarget, но клиенту лучше узнать сразу.
		profile.currentTarget = nil
		local tcEv = Remotes.GetEvent(Remotes.Names.TargetChanged)
		tcEv:FireClient(player, nil)
	end
end

----------------------------------------------------------------
-- Контактный урон Melee-врагов по игроку
----------------------------------------------------------------

local function processMeleeContacts(player: Player, dt: number)
	local pool = EnemySpawner.GetPool(player)
	if not pool then return end

	local hum = getHumanoid(player)
	local hrp = getHRP(player)
	if not hum or not hrp or hum.Health <= 0 then return end

	local px, py, pz = hrp.Position.X, hrp.Position.Y, hrp.Position.Z

	local now = os.clock()

	for part, entry in pairs(pool) do
		if part.Parent and entry.stats.type == "Melee" and entry.hp > 0 then
			-- Patch 17: фроженный враг (slowFactor=0 во время эффекта) не бьёт
			-- и не тикает свой атак-таймер — это «время остановилось».
			local isFrozen = (now < entry.slowedUntil) and entry.slowFactor <= 0.001
			if isFrozen then
				continue
			end

			-- Тикаем индивидуальный таймер удара врага по игроку.
			if entry.meleeAttackTimer > 0 then
				entry.meleeAttackTimer -= dt
				if entry.meleeAttackTimer < 0 then
					entry.meleeAttackTimer = 0
				end
			end

			if entry.meleeAttackTimer <= 0 then
				local epos = part.Position
				local dx = epos.X - px
				local dz = epos.Z - pz
				-- Y-компонент учитываем мягко — на Field все на одной высоте,
				-- но если враг будет другого размера, всё равно сработает.
				local touchRange = MELEE_TOUCH_RANGE + entry.halfWidth
				if dx * dx + dz * dz <= touchRange * touchRange then
					-- Бьём.
					local dmg = entry.damage
					hum:TakeDamage(dmg)
					entry.meleeAttackTimer = MELEE_ATTACK_INTERVAL

					-- Уведомление клиента (для будущего HUD HP-бара игрока).
					local pdEv = Remotes.GetEvent(Remotes.Names.PlayerDamaged)
					pdEv:FireClient(player, dmg, hum.Health, hum.MaxHealth)

					-- Если этот удар убил — выходим, остальное обработает Died-handler.
					if hum.Health <= 0 then
						return
					end
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Heartbeat
----------------------------------------------------------------

local function onHeartbeat(dt: number)
	for _, player in ipairs(Players:GetPlayers()) do
		-- Атакуем только в состоянии InGame.
		if GameStateManager.GetState(player) ~= "InGame" then
			-- Вне боя — сбросить currentTarget на клиенте если был.
			local prof = PlayerProfile.Get(player)
			if prof.currentTarget ~= nil then
				prof.currentTarget = nil
				local ev = Remotes.GetEvent(Remotes.Names.TargetChanged)
				ev:FireClient(player, nil)
			end
		else
			local profile = PlayerProfile.Get(player)

			-- Pause (level-up): таймеры не тикают, цель не выбирается, контактный
			-- урон не наносится — мир замирает на время выбора апгрейда.
			if profile.paused then
				continue
			end

			-- Авто-атака.
			profile.attackTimer -= dt
			-- Несколько ударов за кадр на случай большого dt (не должно быть, но).
			while profile.attackTimer <= 0 do
				profile.attackTimer += profile.attackInterval
				fireAttack(player, profile)
				if GameStateManager.GetState(player) ~= "InGame" then
					break -- умерли в процессе
				end
			end

			-- Контактный урон от Melee-врагов.
			processMeleeContacts(player, dt)
		end
	end
end

----------------------------------------------------------------
-- Подписка на Humanoid.Died (смерть игрока)
----------------------------------------------------------------

local function bindCharacterDeath(player: Player, character: Model)
	-- Снять старую подписку, если осталась.
	local old = diedConns[player]
	if old then
		old:Disconnect()
		diedConns[player] = nil
	end

	local hum = character:WaitForChild("Humanoid", 5)
	if not hum or not hum:IsA("Humanoid") then return end

	diedConns[player] = hum.Died:Connect(function()
		-- На InGame → переходим в Death. На любом другом стейте — игнорим
		-- (например, если игрок уже в Lobby после Exit).
		if GameStateManager.GetState(player) == "InGame" then
			GameStateManager.SetState(player, "Death", "died")
		end
	end)
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function CombatSystem.OnInGame(player: Player)
	-- Сброс combat runtime (таймеры, таргет). Статы возвращаются к дефолтам
	-- (мета-прогрессии нет — апгрейды действуют только в рамках одного забега).
	PlayerProfile.Reset(player)
	-- Применяем дефолтные статы к Humanoid'у — особенно важно после Restart,
	-- когда у предыдущего персонажа были апгрейды на maxHp / moveSpeed.
	CombatSystem.ApplyProfileToHumanoid(player)
end

function CombatSystem.OnLeaveGame(player: Player)
	-- Таргет на клиенте сбросится в onHeartbeat (т.к. state != InGame).
	-- Здесь нечего делать — пул EnemySpawner уже чистится снаружи.
end

--[[
	DealDamage(player, target, damage)   -- Patch 17
	Внешний API для систем, которые наносят урон от имени игрока (например,
	AbilitySystem). Гарантирует тот же broadcast-цикл, что и обычная атака:
	DamageDealt + EnemyKilled + signal-хуки (XpSystem / WaveManager / RunStats).
]]
function CombatSystem.DealDamage(player: Player, target: Part, damage: number): (number, boolean, number)
	if damage <= 0 then return 0, false, 0 end
	if not target or not target.Parent then return 0, false, 0 end
	return dealDamageInternal(player, target, damage)
end

--[[
	ApplyProfileToHumanoid(player)
	Синхронизирует profile.maxHp / profile.moveSpeed → Humanoid игрока.
	Вызывается:
		- в OnInGame (после Reset, когда статы вернулись к дефолтам)
		- в XpSystem после применения апгрейда (если он трогал maxHp / moveSpeed)
	Если в апгрейде стоит флаг `_healToFull`, то Humanoid.Health тоже подтягивается
	в полный.
]]
function CombatSystem.ApplyProfileToHumanoid(player: Player)
	local profile = PlayerProfile.Get(player)
	local hum = getHumanoid(player)
	if not hum then return end

	hum.MaxHealth = profile.maxHp
	hum.WalkSpeed = profile.moveSpeed
	if (profile :: any)._healToFull then
		hum.Health = profile.maxHp
		;(profile :: any)._healToFull = false
	else
		-- Если current > new max, Roblox сам клампит, но тут на всякий случай.
		if hum.Health > hum.MaxHealth then
			hum.Health = hum.MaxHealth
		end
	end
end

function CombatSystem.Init()
	if initialized then return end
	initialized = true

	-- Ремоут SetTargetingMode — Client → Server.
	local setMode = Remotes.GetEvent(Remotes.Names.SetTargetingMode)
	setMode.OnServerEvent:Connect(function(player, mode)
		-- Throttle.
		local now = os.clock()
		local last = lastModeChangeAt[player] or 0
		if now - last < SET_MODE_MIN_INTERVAL then return end
		lastModeChangeAt[player] = now

		if PlayerProfile.SetTargetingMode(player, mode) then
			log("%s targetingMode -> %s", player.Name, tostring(mode))
		else
			warn(("[CombatSystem] %s: invalid targetingMode '%s'"):format(player.Name, tostring(mode)))
		end
	end)

	-- Подписка на смерть Humanoid'а каждого игрока.
	local function onPlayerAdded(player: Player)
		PlayerProfile.Get(player) -- ленивая инициализация
		if player.Character then
			bindCharacterDeath(player, player.Character)
		end
		player.CharacterAdded:Connect(function(character)
			bindCharacterDeath(player, character)
		end)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, p in ipairs(Players:GetPlayers()) do
		onPlayerAdded(p)
	end

	Players.PlayerRemoving:Connect(function(player)
		local conn = diedConns[player]
		if conn then conn:Disconnect() end
		diedConns[player] = nil
		lastModeChangeAt[player] = nil
		PlayerProfile.Cleanup(player)
	end)

	heartbeatConn = RunService.Heartbeat:Connect(onHeartbeat)

	log("initialized")
end

return CombatSystem
