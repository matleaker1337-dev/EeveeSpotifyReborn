--!strict
--[[
	GameStates
	Канонический список игровых состояний (FSM).
	Используется и сервером, и клиентом — один источник правды.

	ETAП 1: Lobby, Loading, InGame, Death.
	Дальше можно расширять (Paused, Victory, etc.) добавлением сюда + переходов в GameStateManager.
]]

local GameStates = {
	Lobby = "Lobby",
	Loading = "Loading",
	InGame = "InGame",
	Death = "Death",
}

export type GameState = "Lobby" | "Loading" | "InGame" | "Death"

table.freeze(GameStates)

return GameStates
