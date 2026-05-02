--!strict
--[[
	GameStateManager (server)
	==========================
	Сервер — единственный источник истины по игровому состоянию.
	Клиент НЕ имеет права менять состояние; он отправляет именованные
	запросы (RequestStartGame / RequestReturnLobby), а решает всё сервер.

	Состояния (см. shared/GameStates):
		Lobby     — игрок в лобби (меню, выбор карты, шоп)
		Loading   — карта/волны/враги собираются, игрок ждёт
		InGame    — активный забег
		Death     — экран статистики; ждём Restart / Exit

	Граф валидных переходов:
		Lobby   -> Loading
		Loading -> InGame
		Loading -> Lobby      (отмена/ошибка загрузки)
		InGame  -> Death
		InGame  -> Lobby      (Exit во время игры)
		Death   -> Loading    (Restart)
		Death   -> Lobby      (Exit to Lobby)

	Состояние per-player.

	---

	Клиент-серверный протокол (3 RemoteEvent под ReplicatedStorage.Remotes):

		RequestStartGame   (Client -> Server)
			payload: optional table { mapId = "Field", ... }
			Разрешено из Lobby (Play) и Death (Restart).
			Сервер переводит игрока в Loading.

		RequestReturnLobby (Client -> Server)
			без payload
			Разрешено из Death (Exit) и InGame (Exit во время игры).
			Сервер переводит игрока в Lobby.

		StateChanged       (Server -> Client)
			args: (newState, oldState, reason?, payload?)
			FireClient на каждом валидном переходе + при PlayerAdded.

	API для других серверных модулей:
		GameStateManager.Init()
		GameStateManager.GetState(player) -> GameState
		GameStateManager.SetState(player, newState, reason?) -> ok, err?
		GameStateManager.Transition(player, newState, reason?) -> ok, err?  (alias)
		GameStateManager.StateChanged: signal(player, newState, oldState, reason?)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameStates = require(Shared:WaitForChild("GameStates"))
local Remotes = require(Shared:WaitForChild("Remotes"))

type GameState = GameStates.GameState

----------------------------------------------------------------
-- Граф переходов
----------------------------------------------------------------

local TRANSITIONS: { [string]: { [string]: true } } = {
	[GameStates.Lobby] = {
		[GameStates.Loading] = true,
	},
	[GameStates.Loading] = {
		[GameStates.InGame] = true,
		[GameStates.Lobby] = true,
	},
	[GameStates.InGame] = {
		[GameStates.Death] = true,
		[GameStates.Lobby] = true,
	},
	[GameStates.Death] = {
		[GameStates.Loading] = true,
		[GameStates.Lobby] = true,
	},
}

-- Из каких состояний клиент имеет право ЗАПРОСИТЬ старт забега.
local CAN_REQUEST_START: { [string]: true } = {
	[GameStates.Lobby] = true, -- Play
	[GameStates.Death] = true, -- Restart
}

-- Из каких состояний клиент имеет право ЗАПРОСИТЬ возврат в лобби.
local CAN_REQUEST_RETURN: { [string]: true } = {
	[GameStates.InGame] = true, -- Exit during run
	[GameStates.Death]  = true, -- Exit to Lobby
}

----------------------------------------------------------------
-- Мини-Signal на чистом Lua.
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
				if h == fn then
					table.remove(handlers, i)
					break
				end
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

----------------------------------------------------------------
-- GameStateManager
----------------------------------------------------------------

local GameStateManager = {}

local states: { [Player]: GameState } = {}
local stateChangedRemote: RemoteEvent? = nil
local requestStartRemote: RemoteEvent? = nil
local requestReturnRemote: RemoteEvent? = nil
local initialized = false

GameStateManager.StateChanged = newSignal()

local function log(fmt: string, ...)
	print(("[GameStateManager] " .. fmt):format(...))
end

local function isValidState(s: any): boolean
	return type(s) == "string" and GameStates[s] ~= nil
end

local function canTransition(from: GameState, to: GameState): boolean
	local row = TRANSITIONS[from]
	return row ~= nil and row[to] == true
end

local function fireStateChanged(player: Player, newState: GameState, oldState: GameState, reason: string?, payload: any?)
	if stateChangedRemote then
		stateChangedRemote:FireClient(player, newState, oldState, reason, payload)
	end
end

function GameStateManager.GetState(player: Player): GameState
	return states[player] or GameStates.Lobby
end

function GameStateManager.SetState(player: Player, newState: GameState, reason: string?, payload: any?): (boolean, string?)
	if not player or not player:IsA("Player") then
		return false, "invalid player"
	end
	if not isValidState(newState) then
		return false, "invalid state: " .. tostring(newState)
	end

	local oldState = states[player] or GameStates.Lobby
	if oldState == newState then
		return true, nil
	end

	if not canTransition(oldState, newState) then
		local msg = ("illegal transition %s -> %s"):format(oldState, newState)
		warn(("[GameStateManager] %s for %s"):format(msg, player.Name))
		return false, msg
	end

	states[player] = newState
	log("%s: %s -> %s%s", player.Name, oldState, newState, reason and (" ("..reason..")") or "")

	fireStateChanged(player, newState, oldState, reason, payload)
	GameStateManager.StateChanged:Fire(player, newState, oldState, reason, payload)
	return true, nil
end

GameStateManager.Transition = GameStateManager.SetState

----------------------------------------------------------------
-- Обработчики клиентских запросов
----------------------------------------------------------------

local function onRequestStartGame(player: Player, payload: any?)
	local current = states[player] or GameStates.Lobby
	if not CAN_REQUEST_START[current] then
		warn(("[GameStateManager] %s: RequestStartGame отклонён из состояния %s"):format(player.Name, current))
		return
	end

	-- payload может содержать mapId и т.д. — на ЭТАПЕ 1 просто прокидываем дальше.
	local sanitized: any = nil
	if type(payload) == "table" then
		sanitized = {}
		if type(payload.mapId) == "string" then
			sanitized.mapId = payload.mapId
		end
	end

	GameStateManager.SetState(player, GameStates.Loading, "RequestStartGame", sanitized)
end

local function onRequestReturnLobby(player: Player)
	local current = states[player] or GameStates.Lobby
	if not CAN_REQUEST_RETURN[current] then
		warn(("[GameStateManager] %s: RequestReturnLobby отклонён из состояния %s"):format(player.Name, current))
		return
	end

	GameStateManager.SetState(player, GameStates.Lobby, "RequestReturnLobby")
end

----------------------------------------------------------------
-- Жизненный цикл игрока
----------------------------------------------------------------

local function onPlayerAdded(player: Player)
	states[player] = GameStates.Lobby
	-- Начальное состояние; FireClient безопасен — Roblox буферизует до готовности клиента.
	fireStateChanged(player, GameStates.Lobby, GameStates.Lobby, "joined")
	GameStateManager.StateChanged:Fire(player, GameStates.Lobby, GameStates.Lobby, "joined")
end

local function onPlayerRemoving(player: Player)
	states[player] = nil
end

----------------------------------------------------------------
-- Init
----------------------------------------------------------------

function GameStateManager.Init()
	if initialized then
		return
	end
	initialized = true

	-- Создаём все три ремоута заранее, чтобы клиент не ждал WaitForChild.
	Remotes.EnsureAll()

	stateChangedRemote   = Remotes.GetEvent(Remotes.Names.StateChanged)
	requestStartRemote   = Remotes.GetEvent(Remotes.Names.RequestStartGame)
	requestReturnRemote  = Remotes.GetEvent(Remotes.Names.RequestReturnLobby)

	assert(stateChangedRemote and requestStartRemote and requestReturnRemote, "remotes init failed")

	requestStartRemote.OnServerEvent:Connect(onRequestStartGame)
	requestReturnRemote.OnServerEvent:Connect(onRequestReturnLobby)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	-- На случай уже подключённых игроков (Studio play / hot reload).
	for _, player in ipairs(Players:GetPlayers()) do
		if states[player] == nil then
			onPlayerAdded(player)
		end
	end

	log("initialized")
end

return GameStateManager
