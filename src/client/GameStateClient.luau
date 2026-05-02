--!strict
--[[
	GameStateClient
	===============
	Клиентское зеркало серверного GameStateManager.
	НИЧЕГО не решает само — только слушает StateChanged от сервера и
	отправляет именованные запросы RequestStartGame / RequestReturnLobby.

	API:
		GameStateClient.Init()
		GameStateClient.GetState() -> GameState
		GameStateClient.StateChanged: signal(newState, oldState, reason?, payload?)

		GameStateClient.RequestStartGame(payload?)   -- Play / Restart
		GameStateClient.RequestReturnLobby()         -- Exit to Lobby
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameStates = require(Shared:WaitForChild("GameStates"))
local Remotes = require(Shared:WaitForChild("Remotes"))

type GameState = GameStates.GameState

----------------------------------------------------------------
-- мини-Signal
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
-- GameStateClient
----------------------------------------------------------------

local GameStateClient = {}

local currentState: GameState = GameStates.Lobby
local stateChangedRemote: RemoteEvent? = nil
local requestStartRemote: RemoteEvent? = nil
local requestReturnRemote: RemoteEvent? = nil
local initialized = false

GameStateClient.StateChanged = newSignal()

local function isValidState(s: any): boolean
	return type(s) == "string" and GameStates[s] ~= nil
end

function GameStateClient.GetState(): GameState
	return currentState
end

function GameStateClient.RequestStartGame(payload: any?)
	if not initialized then
		warn("[GameStateClient] RequestStartGame до Init()")
		return
	end
	assert(requestStartRemote, "requestStartRemote missing")
	requestStartRemote:FireServer(payload)
end

function GameStateClient.RequestReturnLobby()
	if not initialized then
		warn("[GameStateClient] RequestReturnLobby до Init()")
		return
	end
	assert(requestReturnRemote, "requestReturnRemote missing")
	requestReturnRemote:FireServer()
end

local function onStateChanged(newState: any, oldState: any, reason: any, payload: any)
	if not isValidState(newState) then
		warn("[GameStateClient] invalid newState from server: " .. tostring(newState))
		return
	end
	local prev = currentState
	currentState = newState
	GameStateClient.StateChanged:Fire(
		newState,
		(isValidState(oldState) and oldState) or prev,
		reason,
		payload
	)
end

function GameStateClient.Init()
	if initialized then
		return
	end
	initialized = true

	stateChangedRemote   = Remotes.WaitForEvent(Remotes.Names.StateChanged)
	requestStartRemote   = Remotes.WaitForEvent(Remotes.Names.RequestStartGame)
	requestReturnRemote  = Remotes.WaitForEvent(Remotes.Names.RequestReturnLobby)

	assert(stateChangedRemote and requestStartRemote and requestReturnRemote, "remotes init failed")

	stateChangedRemote.OnClientEvent:Connect(onStateChanged)
end

return GameStateClient
