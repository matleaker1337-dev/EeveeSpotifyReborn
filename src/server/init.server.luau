--!strict
--[[
	Server bootstrap
	================
	Поднимает серверные модули и связывает их через сигнал
	GameStateManager.StateChanged.

	Сервисы:
		GameStateManager — FSM
		MapLoader        — жизненный цикл карты (геометрия)
		SpawnService     — позиция персонажа (lobby / map)
		ProjectileSystem — снаряды (визуал атаки игрока + Ranged-враги)
		EnemySpawner     — пул врагов + Heartbeat-AI + spatial grid
		PlayerProfile    — per-player session-state (targetingMode, статы, xp/level)
		CombatSystem     — автоатака игрока, урон от Melee, смерть игрока, signal EnemyKilled
		WaveManager      — волны, scaling, intermission
		XpSystem         — XP за убийства, level-up + pause + выбор апгрейда
		RunStats         — kills/time/wave статистика забега для DeathUI

	Поток:
		PlayerAdded                       : SpawnService.SpawnInLobby(player)
		Lobby   -> Loading                : MapLoader.Load() -> SpawnService.SpawnAt() -> авто-переход InGame
		Loading -> InGame                 : CombatSystem.OnInGame -> XpSystem.OnInGame -> RunStats.OnInGame -> WaveManager.OnInGame (стартует wave 1)
		* -> Lobby (из InGame/Death/Loading): RunStats.OnRunEnded -> WaveManager.OnLeaveGame -> XpSystem.OnLeaveGame -> EnemySpawner.ClearWave + MapLoader.Unload + SpawnInLobby
		Humanoid.Died (в InGame)           : SetState(Death) (в самом CombatSystem) → ниже мы шлём RunEnded
		PlayerRemoving                    : MapLoader.Unload (idempotent) + cleanup внутри Init() каждого сервиса
]]

local Players = game:GetService("Players")

local GameStateManager = require(script:WaitForChild("GameStateManager"))
local MapLoader = require(script:WaitForChild("MapLoader"))
local SpawnService = require(script:WaitForChild("SpawnService"))
local ProjectileSystem = require(script:WaitForChild("ProjectileSystem"))
local EnemySpawner = require(script:WaitForChild("EnemySpawner"))
local CombatSystem = require(script:WaitForChild("CombatSystem"))
local WaveManager = require(script:WaitForChild("WaveManager"))
local AbilitySystem = require(script:WaitForChild("AbilitySystem"))  -- Patch 17
local XpSystem = require(script:WaitForChild("XpSystem"))
local RunStats = require(script:WaitForChild("RunStats"))

GameStateManager.Init()
MapLoader.Init()
SpawnService.Init()
-- ProjectileSystem нужен ДО EnemySpawner — Ranged-враги стреляют через него.
ProjectileSystem.Init()
EnemySpawner.Init()
CombatSystem.Init()
-- WaveManager / XpSystem / RunStats подписываются на CombatSystem.EnemyKilled
-- — порядок важен: CombatSystem уже инициализирован, его Signal существует.
WaveManager.Init()
-- AbilitySystem ставим ДО XpSystem'а, потому что XpSystem'у нужен GrantAbility
-- + ResetForPlayer (он зовёт оба из OnInGame / OnLeaveGame).
AbilitySystem.Init()
XpSystem.Init()
RunStats.Init()

----------------------------------------------------------------
-- Логирование переходов
----------------------------------------------------------------
GameStateManager.StateChanged:Connect(function(player, newState, oldState, reason, _payload)
	print(("[Server] StateChanged %s: %s -> %s%s"):format(
		player.Name, oldState, newState, reason and (" ("..reason..")") or ""
	))
end)

----------------------------------------------------------------
-- Спавн при подключении
----------------------------------------------------------------
local function spawnInLobbySafe(player: Player)
	-- Wrapped в pcall на случай, если игрок успел отсоединиться между
	-- PlayerAdded и LoadCharacter.
	local ok, err = pcall(function()
		SpawnService.SpawnInLobby(player)
	end)
	if not ok then
		warn(("[Server] SpawnInLobby failed for %s: %s"):format(player.Name, tostring(err)))
	end
end

Players.PlayerAdded:Connect(spawnInLobbySafe)

-- Studio hot-reload: игроки уже в игре до bootstrap.
for _, player in ipairs(Players:GetPlayers()) do
	spawnInLobbySafe(player)
end

----------------------------------------------------------------
-- Реакция на переходы FSM
----------------------------------------------------------------
GameStateManager.StateChanged:Connect(function(player, newState, oldState, reason, payload)
	-- "joined" Lobby -> Lobby и т.п. игнорим (PlayerAdded уже обработал спавн).
	if newState == oldState then
		return
	end

	if newState == "Loading" then
		local mapId = (typeof(payload) == "table" and payload.mapId) or "Field"
		local ok, spawnCFrame, err = MapLoader.Load(player, mapId)
		if ok and spawnCFrame then
			SpawnService.SpawnAt(player, spawnCFrame)
			GameStateManager.SetState(player, "InGame", "spawned on map")
		else
			warn(("[Server] map load failed for %s: %s"):format(player.Name, tostring(err)))
			GameStateManager.SetState(player, "Lobby", "map load failed")
		end
		return
	end

	if newState == "InGame" then
		-- Порядок важен: профиль сбрасывается ПЕРЕД стартом волны, чтобы
		-- WaveManager увидел чистое состояние без paused-флага.
		CombatSystem.OnInGame(player)
		XpSystem.OnInGame(player)
		RunStats.OnInGame(player)
		WaveManager.OnInGame(player)  -- стартует wave 1 (внутри: EnemySpawner.SpawnWave)
		return
	end

	if newState == "Lobby" and (oldState == "InGame" or oldState == "Death" or oldState == "Loading") then
		-- Если ушли живыми (Exit прямо во время InGame) — финализируем стат
		-- (RunStats шлёт RunEnded). DeathUI его не покажет (мы уже в Lobby),
		-- но клиентский код всё равно получит — пригодится для будущей телеметрии.
		if oldState == "InGame" then
			RunStats.OnRunEnded(player)
		end
		WaveManager.OnLeaveGame(player)
		XpSystem.OnLeaveGame(player)
		CombatSystem.OnLeaveGame(player)
		EnemySpawner.ClearWave(player)
		ProjectileSystem.ClearForPlayer(player)
		MapLoader.Unload(player)
		SpawnService.SpawnInLobby(player)
		return
	end

	if newState == "Death" then
		-- Игрок умер. Финализируем стат → клиентский DeathUI отобразит.
		RunStats.OnRunEnded(player)
		WaveManager.OnLeaveGame(player)
		XpSystem.OnLeaveGame(player)
		CombatSystem.OnLeaveGame(player)
		EnemySpawner.ClearWave(player)
		ProjectileSystem.ClearForPlayer(player)
		return
	end
end)

----------------------------------------------------------------
-- Подчистка при выходе игрока
----------------------------------------------------------------
Players.PlayerRemoving:Connect(function(player)
	-- Idempotent: если игрок не был на карте — ничего не произойдёт.
	-- EnemySpawner / WaveManager / XpSystem / RunStats подписаны на PlayerRemoving сами.
	MapLoader.Unload(player)
end)

print("[Server] bootstrap complete")
