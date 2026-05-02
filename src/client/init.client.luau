--!strict
--[[
	Client bootstrap
	Поднимает GameStateClient и UIController.
	Дальше тут добавятся CameraController, InputController, HUD и т.д.
]]

local GameStateClient = require(script:WaitForChild("GameStateClient"))
local UIController = require(script:WaitForChild("ui"))

GameStateClient.Init()
UIController.Init(GameStateClient)

print("[Client] bootstrap complete; current state =", GameStateClient.GetState())
