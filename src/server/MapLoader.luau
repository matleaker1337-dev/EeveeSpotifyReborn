--!strict
--[[
	MapLoader (server)
	==================
	Сервис жизненного цикла карты. Сервер-only.

	Отвечает ТОЛЬКО за геометрию: построить, переключить, уничтожить.
	Спавн/перемещение персонажей — это SpawnService (см. соседний модуль).

	Сейчас (ЭТАП 2) — одна карта `Field`. Архитектура заточена под расширение:
	новые карты добавляются как файлы в `src/server/maps/<MapId>.luau`,
	каждый возвращает builder-функцию `() -> Folder`.

	Ключевые свойства:
		- Карта живёт в Workspace.ActiveMap.<MapId>
		- При смене id текущая карта полностью уничтожается (никаких "старых
		  объектов" не остаётся)
		- Refcount загруженных игроков: когда последний уходит — карта удаляется

	Публичный API:
		MapLoader.Init()
			Один раз при bootstrap. Чистит Workspace.ActiveMap от мусора (Studio reload).

		MapLoader.Load(player, mapId?) -> ok, spawnCFrame?, err?
			Гарантирует наличие карты mapId. Регистрирует игрока на ней (refcount).
			Возвращает CFrame, на который SpawnService должен поставить персонажа.
			Если карта другого id уже загружена — выгружает её и строит новую.

		MapLoader.Unload(player)
			Снимает регистрацию игрока. Если игроков на карте больше нет — карта
			полностью уничтожается.

		MapLoader.GetActiveMapId() -> string?

	Зависимости:
		- src/server/maps/<MapId>.luau (builder)
]]

local Workspace = game:GetService("Workspace")

local Server = script.Parent
assert(Server, "MapLoader: script.Parent missing")
local mapsFolder = Server:WaitForChild("maps") :: Folder

local SPAWN_OFFSET = Vector3.new(0, 5, 0)
local ACTIVE_MAP_ROOT_NAME = "ActiveMap"

local MapLoader = {}

local activeMap: Folder? = nil
local activeMapId: string? = nil
local loaded: { [Player]: true } = {}
local initialized = false

local function log(fmt: string, ...)
	print(("[MapLoader] " .. fmt):format(...))
end

local function getActiveMapRoot(): Folder
	local existing = Workspace:FindFirstChild(ACTIVE_MAP_ROOT_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	if existing then
		existing:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = ACTIVE_MAP_ROOT_NAME
	f.Parent = Workspace
	return f
end

local function loadBuilder(mapId: string): () -> Folder
	local mod = mapsFolder:FindFirstChild(mapId)
	assert(mod and mod:IsA("ModuleScript"), ("MapLoader: no map module '%s'"):format(mapId))
	local builder = require(mod)
	assert(type(builder) == "function", ("MapLoader: map '%s' must return a function"):format(mapId))
	return (builder :: any) :: () -> Folder
end

local function destroyActiveMap()
	if activeMap then
		activeMap:Destroy()
	end
	activeMap = nil
	activeMapId = nil
	-- На всякий случай: чистим контейнер целиком, если в нём остался мусор.
	local root = Workspace:FindFirstChild(ACTIVE_MAP_ROOT_NAME)
	if root then
		root:ClearAllChildren()
	end
end

local function buildMap(mapId: string): Folder
	local builder = loadBuilder(mapId)
	local map = builder()
	assert(typeof(map) == "Instance" and map:IsA("Folder"), ("map '%s' builder must return a Folder"):format(mapId))
	map.Name = mapId
	map.Parent = getActiveMapRoot()
	return map
end

local function getSpawnCFrame(map: Folder): CFrame
	local spawn = map:FindFirstChild("SpawnPoint")
	assert(spawn and spawn:IsA("BasePart"), ("map '%s' has no SpawnPoint BasePart"):format(map.Name))
	return spawn.CFrame + SPAWN_OFFSET
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function MapLoader.GetActiveMapId(): string?
	return activeMapId
end

function MapLoader.Load(player: Player, mapId: string?): (boolean, CFrame?, string?)
	if not initialized then
		return false, nil, "MapLoader not initialized"
	end
	if not player or not player:IsA("Player") then
		return false, nil, "invalid player"
	end

	local id = mapId or "Field"

	-- Если запрошена другая карта — снести старую.
	if activeMap and activeMapId ~= id then
		log("switching map: %s -> %s", tostring(activeMapId), id)
		destroyActiveMap()
	end

	-- Если карты нет — построить.
	if not activeMap then
		local ok, err = pcall(function()
			activeMap = buildMap(id)
			activeMapId = id
		end)
		if not ok then
			activeMap = nil
			activeMapId = nil
			warn(("[MapLoader] failed to build '%s': %s"):format(id, tostring(err)))
			return false, nil, "build failed: " .. tostring(err)
		end
		log("built map: %s", id)
	end

	assert(activeMap, "activeMap missing after build")
	local spawnCFrame = getSpawnCFrame(activeMap)
	loaded[player] = true
	log("registered %s on '%s'", player.Name, id)
	return true, spawnCFrame, nil
end

function MapLoader.Unload(player: Player)
	if not player then
		return
	end

	if loaded[player] then
		loaded[player] = nil
		log("unregistered %s", player.Name)
	end

	-- Если игроков на карте не осталось — снести её.
	if next(loaded) == nil and activeMap then
		log("no players left, destroying map: %s", tostring(activeMapId))
		destroyActiveMap()
	end
end

function MapLoader.Init()
	if initialized then
		return
	end
	initialized = true

	-- Чистим контейнер прошлой сессии (Studio reload).
	local existing = Workspace:FindFirstChild(ACTIVE_MAP_ROOT_NAME)
	if existing then
		existing:Destroy()
	end

	log("initialized")
end

return MapLoader
