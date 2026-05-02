--!strict
--[[
	SpawnService (server)
	=====================
	Единственный модуль, который имеет право трогать персонажа игрока.

	Зачем отдельно от MapLoader:
		- MapLoader отвечает только за геометрию карты (build/destroy).
		- SpawnService отвечает только за позицию персонажа (lobby / map).
	Чёткое разделение — оба модуля можно тестировать и менять независимо.

	Лобби-зона:
		- Небольшая Neon-платформа в стороне от арены (Workspace.LobbySpawnPad).
		- Лобби-CFrame — точка над платформой, куда телепортируется персонаж.
		- Игрок физически "находится" в лобби, но визуально не виден за непрозрачным
		  фоном LobbyUI. Когда позже сделаем 3D-лобби, инфраструктура уже готова.

	Публичный API:
		SpawnService.Init()
			Один раз при bootstrap. Players.CharacterAutoLoads = false +
			создаёт лобби-платформу.

		SpawnService.SpawnAt(player, cframe)
			Пересоздаёт персонажа (LoadCharacter) и ставит HumanoidRootPart на cframe.

		SpawnService.SpawnInLobby(player)
			Шорткат: SpawnAt(player, GetLobbyCFrame()).

		SpawnService.RemoveCharacter(player)
			Удаляет персонажа без респавна (если когда-то понадобится "пустое" состояние).

		SpawnService.GetLobbyCFrame() -> CFrame
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

-- Лобби лежит вдалеке от арены (Field у origin размером 400x400).
local LOBBY_CFRAME = CFrame.new(0, 100, 1000)

local LOBBY_PAD_NAME = "LobbySpawnPad"
local PAD_SIZE       = Vector3.new(30, 1, 30)
local PAD_OFFSET     = Vector3.new(0, -5, 0) -- платформа на 5 ниже spawn cframe
local PAD_COLOR      = Color3.fromRGB(40, 50, 70)
local CHAR_TIMEOUT   = 5

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

local SpawnService = {}

local initialized = false

local function log(fmt: string, ...)
	print(("[SpawnService] " .. fmt):format(...))
end

local function ensureLobbyPad(): BasePart
	local existing = Workspace:FindFirstChild(LOBBY_PAD_NAME)
	if existing and existing:IsA("BasePart") then
		return existing
	end
	if existing then
		existing:Destroy()
	end

	local pad = Instance.new("Part")
	pad.Name = LOBBY_PAD_NAME
	pad.Anchored = true
	pad.Size = PAD_SIZE
	pad.CFrame = LOBBY_CFRAME * CFrame.new(PAD_OFFSET)
	pad.Material = Enum.Material.Neon
	pad.Color = PAD_COLOR
	pad.TopSurface = Enum.SurfaceType.Smooth
	pad.BottomSurface = Enum.SurfaceType.Smooth
	pad.Parent = Workspace
	return pad
end

local function freshCharacter(player: Player): Model
	-- Всегда создаём свежего персонажа: даже если был жив,
	-- LoadCharacter гарантирует чистое состояние (HP, status, etc.).
	if player.Character then
		player.Character:Destroy()
		player.Character = nil
	end
	player:LoadCharacter()
	local char = player.Character
	if not char then
		char = player.CharacterAdded:Wait()
	end
	return char
end

local function teleport(player: Player, cframe: CFrame)
	local char = freshCharacter(player)
	local hrp = char:WaitForChild("HumanoidRootPart", CHAR_TIMEOUT) :: BasePart?
	if not hrp then
		warn(("[SpawnService] %s: HumanoidRootPart не появился за %d сек"):format(player.Name, CHAR_TIMEOUT))
		return
	end
	hrp.CFrame = cframe
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function SpawnService.GetLobbyCFrame(): CFrame
	return LOBBY_CFRAME
end

function SpawnService.SpawnAt(player: Player, cframe: CFrame)
	if not initialized then
		warn("[SpawnService] SpawnAt до Init()")
		return
	end
	if not player or not player:IsA("Player") then
		return
	end
	teleport(player, cframe)
	log("%s spawned at %s", player.Name, tostring(cframe.Position))
end

function SpawnService.SpawnInLobby(player: Player)
	if not initialized then
		warn("[SpawnService] SpawnInLobby до Init()")
		return
	end
	if not player or not player:IsA("Player") then
		return
	end
	teleport(player, LOBBY_CFRAME)
	log("%s spawned in lobby", player.Name)
end

function SpawnService.RemoveCharacter(player: Player)
	if not player then
		return
	end
	if player.Character then
		player.Character:Destroy()
		player.Character = nil
		log("%s character removed", player.Name)
	end
end

function SpawnService.Init()
	if initialized then
		return
	end
	initialized = true

	-- Не даём Roblox сам спавнить — управляем целиком из SpawnService.
	Players.CharacterAutoLoads = false

	ensureLobbyPad()

	log("initialized")
end

return SpawnService
