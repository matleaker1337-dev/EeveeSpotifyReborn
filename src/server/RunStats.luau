--!strict
--[[
	RunStats (server)
	=================
	Per-player статистика забега. Считает:
		- kills        — сколько врагов убил игрок (CombatSystem.EnemyKilled)
		- timeAlive    — секунды от старта InGame до Death (или Exit)
		- wave         — финальная волна (на которой закончился забег)

	События:
		- На входе в `InGame`: новый забег, всё с нуля, `startedAt = os.clock()`.
		- На выходе в `Death`: финализируем `timeAlive`, шлём `RunEnded` клиенту,
		  чтобы DeathUI показал статистику.
		- На выходе в `Lobby` (без Death — Exit'нул живым): тоже шлём `RunEnded`,
		  но клиент в лобби уже не покажет (DeathUI прячется).

	Стат `wave` подтягивается из `WaveManager.GetCurrentWave(player)` в момент
	финализации. Это держит RunStats без своей подписки на WaveStarted.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local Server = script.Parent
assert(Server, "RunStats: script.Parent missing")
local CombatSystem = require(Server:WaitForChild("CombatSystem"))
local WaveManager = require(Server:WaitForChild("WaveManager"))

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

type Stats = {
	kills: number,
	startedAt: number,    -- os.clock()
	finalized: boolean,
}

local RunStats = {}

local stats: { [Player]: Stats } = {}
local initialized = false

local function log(fmt: string, ...)
	print(("[RunStats] " .. fmt):format(...))
end

local function makeStats(): Stats
	return {
		kills = 0,
		startedAt = os.clock(),
		finalized = false,
	}
end

local function onEnemyKilled(player: Player, _part: Part, _meta: any)
	local s = stats[player]
	if not s or s.finalized then return end
	s.kills += 1
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function RunStats.OnInGame(player: Player)
	stats[player] = makeStats()
end

function RunStats.OnRunEnded(player: Player)
	local s = stats[player]
	if not s or s.finalized then return end
	s.finalized = true

	local timeAlive = os.clock() - s.startedAt
	local wave = WaveManager.GetCurrentWave(player)

	local payload = {
		kills = s.kills,
		timeAlive = timeAlive,
		wave = wave,
	}

	local ev = Remotes.GetEvent(Remotes.Names.RunEnded)
	ev:FireClient(player, payload)

	log("%s run ended: kills=%d, time=%.1fs, wave=%d",
		player.Name, s.kills, timeAlive, wave)
end

function RunStats.Get(player: Player): Stats?
	return stats[player]
end

function RunStats.Init()
	if initialized then return end
	initialized = true

	CombatSystem.EnemyKilled:Connect(onEnemyKilled)

	Players.PlayerRemoving:Connect(function(player)
		stats[player] = nil
	end)

	log("initialized")
end

return RunStats
