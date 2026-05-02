--!strict
--[[
	Remotes
	=======
	Ленивая инициализация RemoteEvent / RemoteFunction под папкой
	ReplicatedStorage.Remotes. Сервер вызывает GetEvent(name) — если такого
	нет, создаёт. Клиент вызывает WaitForEvent(name) — ждёт, пока сервер создаст.

	Это убирает необходимость вручную раскладывать RemoteEvent'ы в дереве Studio.

	---

	Зарезервированные имена (Remotes.Names) — единый каталог всех ремоутов в проекте.
	Это и документация, и защита от опечаток (`Remotes.Names.RequestStartGame`
	вместо магической строки `"RequestStartGame"`).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FOLDER_NAME = "Remotes"
local IS_SERVER = RunService:IsServer()

local Remotes = {}

----------------------------------------------------------------
-- Каталог имён. Расширяем по мере появления новых ремоутов.
----------------------------------------------------------------
Remotes.Names = table.freeze({
	-- Client -> Server
	RequestStartGame   = "RequestStartGame",   -- Play / Restart: Lobby|Death -> Loading
	RequestReturnLobby = "RequestReturnLobby", -- Exit: InGame|Death -> Lobby
	SetTargetingMode   = "SetTargetingMode",   -- сменить режим автоприцела (Nearest/LowestHP/HighestHP)
	ConfirmUpgrade     = "ConfirmUpgrade",     -- (id) выбор карточки на level-up'е (upgradeId или abilityId, разруливает сервер по profile.pendingKind)

	-- Server -> Client
	StateChanged       = "StateChanged",       -- broadcast перехода FSM
	TargetChanged      = "TargetChanged",      -- (part?) — текущая цель автоатаки игрока
	DamageDealt        = "DamageDealt",        -- (victimPart, damage, hpLeft, maxHp) — для damage numbers
	EnemyKilled        = "EnemyKilled",        -- (part) — враг умер (для звуков/XP позже)
	PlayerDamaged      = "PlayerDamaged",      -- (damage, hpLeft, maxHp) — урон по игроку (для UI HUD позже)
	WaveStarted        = "WaveStarted",        -- (waveNum, totalEnemies) — старт новой волны
	XpChanged          = "XpChanged",          -- (xp, level, xpToNext) — XP/level update для HUD
	StatsChanged       = "StatsChanged",       -- ({damage, attackInterval, attackRange, maxHp, moveSpeed}) — статы игрока для HUD
	LevelUpPending     = "LevelUpPending",     -- ({ kind, cards }) — игроку нужно выбрать. kind = "Stat" | "Ability".
	RunEnded           = "RunEnded",           -- ({kills, timeAlive, wave}) — статистика забега для DeathUI

	-- Patch 17 / 18: способности.
	AbilityAcquired    = "AbilityAcquired",    -- (slotIdx, abilityId) — игрок получил способность в слот
	AbilityFired       = "AbilityFired",       -- (slotIdx) — сервер подтвердил каст, клиент запускает визуал cooldown'а
	AbilitiesReset     = "AbilitiesReset",     -- () — сброс слотов (на InGame, restart, выход в лобби)
	-- Patch 18: ручной каст способностей по нажатию клавиши / клику по слоту.
	RequestCastAbility = "RequestCastAbility", -- (slotIdx) — клиент просит сервер выполнить каст слота N
	-- Patch 18.2: качество графики (Low / High) — клиент → сервер.
	SetGraphicsQuality = "SetGraphicsQuality", -- (quality: "Low" | "High") — переключает скин enemy (см. EnemySpawner)
})

export type RemoteName =
	"RequestStartGame"
	| "RequestReturnLobby"
	| "SetTargetingMode"
	| "ConfirmUpgrade"
	| "StateChanged"
	| "TargetChanged"
	| "DamageDealt"
	| "EnemyKilled"
	| "PlayerDamaged"
	| "WaveStarted"
	| "XpChanged"
	| "StatsChanged"
	| "LevelUpPending"
	| "RunEnded"
	| "AbilityAcquired"
	| "AbilityFired"
	| "AbilitiesReset"
	| "RequestCastAbility"
	| "SetGraphicsQuality"

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

local function getOrCreateFolder(): Folder
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if folder then
		assert(folder:IsA("Folder"), "ReplicatedStorage." .. FOLDER_NAME .. " существует, но это не Folder")
		return folder
	end

	if IS_SERVER then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = ReplicatedStorage
		return folder
	end

	folder = ReplicatedStorage:WaitForChild(FOLDER_NAME, 30)
	assert(folder, "Remotes folder не появился за 30 секунд")
	return folder
end

local function getOrCreate(className: string, name: string): Instance
	local folder = getOrCreateFolder()
	local existing = folder:FindFirstChild(name)
	if existing then
		assert(existing.ClassName == className, ("Remote %s ожидался %s, но это %s"):format(name, className, existing.ClassName))
		return existing
	end

	if IS_SERVER then
		local remote = Instance.new(className)
		remote.Name = name
		remote.Parent = folder
		return remote
	end

	local waited = folder:WaitForChild(name, 30)
	assert(waited, ("Remote %s не появился за 30 секунд"):format(name))
	return waited
end

----------------------------------------------------------------
-- Публичный API
----------------------------------------------------------------

function Remotes.GetEvent(name: string): RemoteEvent
	return getOrCreate("RemoteEvent", name) :: RemoteEvent
end

function Remotes.GetFunction(name: string): RemoteFunction
	return getOrCreate("RemoteFunction", name) :: RemoteFunction
end

function Remotes.WaitForEvent(name: string): RemoteEvent
	return Remotes.GetEvent(name)
end

function Remotes.WaitForFunction(name: string): RemoteFunction
	return Remotes.GetFunction(name)
end

--[[
	EnsureAll(names)
	Сервер: вызвать на bootstrap, чтобы все объявленные ремоуты появились
	в ReplicatedStorage.Remotes до того, как клиент попытается WaitForChild
	(избегаем ложных задержек на стартe сессии).
]]
function Remotes.EnsureAll(names: { string }?)
	assert(IS_SERVER, "Remotes.EnsureAll допустим только на сервере")
	local list = names
	if list == nil then
		list = {}
		for _, n in pairs(Remotes.Names) do
			table.insert(list :: { string }, n :: string)
		end
	end
	for _, n in ipairs(list :: { string }) do
		Remotes.GetEvent(n)
	end
end

return Remotes
