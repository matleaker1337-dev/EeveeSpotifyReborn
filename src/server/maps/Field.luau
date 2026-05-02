--!strict
--[[
	Field map
	=========
	Стартовая карта. Открытое поле для bullet heaven:
		- 400 x 400 трава (бейзплейт)
		- SpawnPoint в центре (инвиз-маркер)
		- 4 ForceField-стены по периметру (граница арены)

	Возвращает Folder, готовый к Parent в Workspace.
	Никаких побочных эффектов — модуль чистый, можно вызывать многократно.

	Конфиг карты (для будущих карт делаем по аналогии):
		MAP_SIZE  — длина стороны бейзплейта
		WALL_H    — высота стен
		WALL_T    — толщина стен
]]

local MAP_SIZE = 400
local WALL_H = 30
local WALL_T = 4

local GRASS_COLOR = Color3.fromRGB(96, 134, 78)
local WALL_COLOR  = Color3.fromRGB(96, 165, 250)

local function makePart(name: string, props: { [string]: any }): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in pairs(props) do
		(part :: any)[k] = v
	end
	return part
end

local function makeWall(name: string, position: Vector3, size: Vector3): Part
	return makePart(name, {
		Position = position,
		Size = size,
		Material = Enum.Material.ForceField,
		Color = WALL_COLOR,
		Transparency = 0.55,
		CanCollide = true,
	})
end

return function(): Folder
	local map = Instance.new("Folder")
	map.Name = "Field"

	-- Бейзплейт
	local baseplate = makePart("Baseplate", {
		Size = Vector3.new(MAP_SIZE, 1, MAP_SIZE),
		Position = Vector3.new(0, 0, 0),
		Material = Enum.Material.Grass,
		Color = GRASS_COLOR,
	})
	baseplate.Parent = map

	-- SpawnPoint (инвиз-маркер; реальная SpawnLocation не используется,
	-- спавн делает MapLoader через Player:LoadCharacter() + ручной teleport)
	local spawnPoint = makePart("SpawnPoint", {
		Size = Vector3.new(4, 1, 4),
		Position = Vector3.new(0, 1, 0),
		Transparency = 1,
		CanCollide = false,
	})
	spawnPoint.Parent = map

	-- 4 стены по периметру
	local half = MAP_SIZE / 2
	local wN = makeWall("WallNorth", Vector3.new(0, WALL_H/2, half),  Vector3.new(MAP_SIZE, WALL_H, WALL_T))
	local wS = makeWall("WallSouth", Vector3.new(0, WALL_H/2, -half), Vector3.new(MAP_SIZE, WALL_H, WALL_T))
	local wE = makeWall("WallEast",  Vector3.new(half, WALL_H/2, 0),  Vector3.new(WALL_T, WALL_H, MAP_SIZE))
	local wW = makeWall("WallWest",  Vector3.new(-half, WALL_H/2, 0), Vector3.new(WALL_T, WALL_H, MAP_SIZE))

	local walls = Instance.new("Folder")
	walls.Name = "Walls"
	wN.Parent = walls
	wS.Parent = walls
	wE.Parent = walls
	wW.Parent = walls
	walls.Parent = map

	return map
end
