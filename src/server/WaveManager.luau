--!strict
--[[
	WaveManager (server)
	====================
	Управляет волнами врагов: спавнит волну → ждёт пока всех убьют → стартует
	следующую с задержкой и усиленными статами.

	Связь с другими сервисами:
		- `EnemySpawner.SpawnWave(player, count, opts)` — фактический спавн.
		- `CombatSystem.EnemyKilled` (Signal) — слушаем, чтобы знать когда всех убили.
		- `Remotes.WaveStarted` (Server→Client) — клиент показывает "Wave N" в HUD.
		- `GameStateManager` — слушаем переходы:
			- `* → InGame`  → старт wave 1
			- `InGame → *`  → стопаем менеджер для этого игрока

	Прогрессия (без мета-сохранения):
		- Wave N:
			- count   = BASE_COUNT + (N-1) * COUNT_PER_WAVE
			- hpMult  = 1 + (N-1) * HP_PER_WAVE
			- dmgMult = 1 + (N-1) * DMG_PER_WAVE

	Между волнами — INTERMISSION сек, чтобы игрок успел посмотреть HUD/выбрать
	апгрейд (level-up может задержать переход).

	`GetCurrentWave(player)` — для RunStats / DeathUI.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local Server = script.Parent
assert(Server, "WaveManager: script.Parent missing")
local EnemySpawner = require(Server:WaitForChild("EnemySpawner"))
local CombatSystem = require(Server:WaitForChild("CombatSystem"))
local PlayerProfile = require(Server:WaitForChild("PlayerProfile"))
local GameStateManager = require(Server:WaitForChild("GameStateManager"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

local BASE_COUNT      = 50      -- кол-во врагов в первой волне
local COUNT_PER_WAVE  = 10      -- +N врагов с каждой волной
local HP_PER_WAVE     = 0.20    -- +20% HP с каждой волной
local DMG_PER_WAVE    = 0.10    -- +10% урона с каждой волной
local INTERMISSION    = 2.0     -- сек паузы между концом и стартом следующей

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

type WaveState = {
	wave: number,         -- текущий номер волны (1-based, 0 = ничего)
	intermissionUntil: number, -- os.clock() пока ждём паузу; 0 = не ждём
	enemiesAlive: number, -- наш счётчик кадровый (синхронизирован с EnemySpawner.GetEnemyCount)
}

local WaveManager = {}

local states: { [Player]: WaveState } = {}
local initialized = false
local heartbeatConn: RBXScriptConnection? = nil

local function log(fmt: string, ...)
	print(("[WaveManager] " .. fmt):format(...))
end

local function makeState(): WaveState
	return {
		wave = 0,
		intermissionUntil = 0,
		enemiesAlive = 0,
	}
end

local function startWave(player: Player, n: number)
	local state = states[player]
	if not state then return end

	-- Игрок мог выйти / умереть прямо в момент перехода — проверяем стейт.
	if GameStateManager.GetState(player) ~= "InGame" then return end

	state.wave = n
	state.intermissionUntil = 0

	local count = BASE_COUNT + (n - 1) * COUNT_PER_WAVE
	local hpMult = 1 + (n - 1) * HP_PER_WAVE
	local dmgMult = 1 + (n - 1) * DMG_PER_WAVE

	EnemySpawner.SpawnWave(player, count, {
		hpMult = hpMult,
		dmgMult = dmgMult,
	})
	-- Spawn идёт батчами по 10 каждые 0.5 сек. EnemySpawner.GetEnemyCount
	-- покажет только "уже видимых", поэтому за основу берём запланированный
	-- count — он совпадёт с числом будущих EnemyKilled-сигналов.
	state.enemiesAlive = count

	log("%s wave %d (count=%d, hpMult=%.2f, dmgMult=%.2f)",
		player.Name, n, count, hpMult, dmgMult)

	local ev = Remotes.GetEvent(Remotes.Names.WaveStarted)
	ev:FireClient(player, n, count)
end

local function onEnemyKilled(player: Player, _part: Part, _meta: any)
	local state = states[player]
	if not state then return end
	state.enemiesAlive = math.max(0, state.enemiesAlive - 1)

	-- Если все убиты И мы ещё в InGame И не идёт уже intermission — заводим
	-- таймер до следующей волны.
	if state.enemiesAlive == 0
		and state.intermissionUntil == 0
		and GameStateManager.GetState(player) == "InGame"
	then
		state.intermissionUntil = os.clock() + INTERMISSION
		log("%s wave %d cleared, intermission %.1fs", player.Name, state.wave, INTERMISSION)
	end
end

local function onHeartbeat(_dt: number)
	local now = os.clock()
	for player, state in pairs(states) do
		if state.intermissionUntil > 0 and now >= state.intermissionUntil then
			state.intermissionUntil = 0
			-- На level-up'е игрок паузится — дождёмся выбора апгрейда, и только
			-- потом стартанём следующую волну.
			local profile = PlayerProfile.Get(player)
			if profile.paused then
				-- Снова поставим маленький re-check (тикнет в следующем кадре).
				state.intermissionUntil = now + 0.1
			else
				startWave(player, state.wave + 1)
			end
		end
	end
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function WaveManager.OnInGame(player: Player)
	-- Сбрасываем состояние и стартуем волну 1.
	states[player] = makeState()
	startWave(player, 1)
end

function WaveManager.OnLeaveGame(player: Player)
	-- Чистим стейт. EnemySpawner.ClearWave вызывается снаружи (init.server).
	states[player] = nil
end

function WaveManager.GetCurrentWave(player: Player): number
	local state = states[player]
	return state and state.wave or 0
end

function WaveManager.Init()
	if initialized then return end
	initialized = true

	CombatSystem.EnemyKilled:Connect(onEnemyKilled)

	heartbeatConn = RunService.Heartbeat:Connect(onHeartbeat)

	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)

	log("initialized")
end

return WaveManager
