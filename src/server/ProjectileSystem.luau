--!strict
--[[
	ProjectileSystem (server)
	==========================
	Унифицированная авторитативная система снарядов.

	Два типа снарядов:

	  - Player attack — homing-визуал от игрока к Part'у врага.
	    Урон считается в CombatSystem мгновенно при выстреле, снаряд только
	    «догоняет» визуально (~0.1с). Если цель умирает в полёте — снаряд
	    долетает до её последней позиции и исчезает (никакого «зависания
	    в воздухе» или хита по nil).

	  - Enemy attack  — Ranged-враг стреляет в **направление snapshot позиции
	    игрока** в момент выстрела. Снаряд летит ПРЯМО (не преследует игрока).
	    Hit-detection: каждый кадр проверка расстояния от снаряда до
	    HumanoidRootPart игрока. При попадании — Humanoid:TakeDamage(damage)
	    и destroy. Снаряд живёт строго `ENEMY_PROJ_LIFETIME` секунд, после
	    чего destroy без урона. Игрок может увернуться, отойдя с линии,
	    но трасса остаётся в воздухе до конца таймера — поэтому если снова
	    зашагнуть на линию выстрела, можно получить урон даже спустя секунды
	    после самого выстрела (Patch 15).

	Снаряды живут в `Workspace.Projectiles` (создаётся при Init), Anchored=true,
	двигаются ручным `Position`-обновлением на Heartbeat (без физики).

	Пауза (Patch 16):
	  - `SetPaused(player, on)` морозит абсолютно все снаряды, принадлежащие
	    игроку (как Player, так и Enemy). На паузе они не двигаются, не хитают,
	    не уменьшают свой жизненный таймер. На снятии паузы у каждого Enemy-снаряда
	    `expiresAt` сдвигается на длину паузы — иначе 20-сек таймер «сгорал» бы
	    в фоне, пока игрок выбирает апгрейд.
	  - Дёргается из `XpSystem.startLevelUp` / `resolveLevelUp` рядом с
	    `EnemySpawner.SetPaused`, чтобы мир замирал целиком.

	Публичный API:
		ProjectileSystem.Init()
		ProjectileSystem.FirePlayer(player, originPos, targetPart)
		ProjectileSystem.FireEnemy(player, originPos, targetPos, speed, damage)
		ProjectileSystem.ClearForPlayer(player)
		ProjectileSystem.SetPaused(player, on)         -- Patch 16
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

local PROJECTILES_FOLDER     = "Projectiles"

-- Player visual:
local PLAYER_PROJ_SPEED      = 120     -- units/sec (быстрый, чтобы догнать врага за <0.5с)
local PLAYER_PROJ_SIZE       = 0.6
local PLAYER_PROJ_COLOR      = Color3.fromRGB(120, 200, 255)
local PLAYER_PROJ_HIT_RADIUS = 1.5     -- считаем «долетел», если ближе этого
local PLAYER_PROJ_MAX_DIST   = 200     -- safety cap, чтобы не летал вечно

-- Enemy projectile (Ranged враги):
local ENEMY_PROJ_SIZE        = 0.8
local ENEMY_PROJ_COLOR       = Color3.fromRGB(255, 140, 0)
local ENEMY_PROJ_HIT_RADIUS  = 1.8     -- player Humanoid hitbox + projectile size
-- Раньше снаряд destroy'ился по пробегу (до снэпшота + 6 units overshoot).
-- Теперь снаряд живёт строго ENEMY_PROJ_LIFETIME секунд (по фидбеку игрока)
-- — или исчезает раньше, если хитанул игрока. На всякий случай оставляем safety-cap
-- по расстоянию (ENEMY_PROJ_MAX_DIST), чтобы снаряд не улетал в бесконечность
-- из-за багов / выхода за границы карты.
local ENEMY_PROJ_LIFETIME    = 20.0    -- сек (по запросу игрока Patch 15)
local ENEMY_PROJ_MAX_DIST    = 600     -- safety: карта ~390×390, баллистика всё равно вложится

----------------------------------------------------------------
-- Типы / state
----------------------------------------------------------------

type Projectile = {
	kind: "Player" | "Enemy",
	part: Part,
	speed: number,
	owner: Player,                -- кто выстрелил (Player); для Enemy: чей пул
	-- Player-only:
	targetPart: Part?,            -- цель (Part врага); может стать nil после kill
	-- Always present (как fallback / основная цель для Enemy):
	targetPos: Vector3,
	-- Enemy-only:
	dir: Vector3?,                -- единичный вектор полёта (фиксирован)
	expiresAt: number?,           -- os.clock() когда destroy (только Enemy: ENEMY_PROJ_LIFETIME)
	-- Bookkeeping:
	totalDist: number,
	maxDist: number,
	damage: number,               -- урон по игроку (только Enemy)
}

local ProjectileSystem = {}

local projectiles: { Projectile } = {}
-- Patch 16: pausedPlayers[player] = os.clock() в момент постановки на паузу.
-- Снаряды этого игрока не тикают; на снятии паузы их expiresAt сдвигается
-- на (resumeAt - pausedAt), чтобы 20-сек жизненный таймер не сгорал в фоне.
local pausedPlayers: { [Player]: number } = {}
local heartbeatConn: RBXScriptConnection? = nil
local initialized = false

----------------------------------------------------------------
-- Утилиты
----------------------------------------------------------------

local function log(fmt: string, ...)
	print(("[ProjectileSystem] " .. fmt):format(...))
end

local function getRoot(): Folder
	local existing = Workspace:FindFirstChild(PROJECTILES_FOLDER)
	if existing and existing:IsA("Folder") then
		return existing
	end
	if existing then existing:Destroy() end
	local f = Instance.new("Folder")
	f.Name = PROJECTILES_FOLDER
	f.Parent = Workspace
	return f
end

local function getHRP(player: Player): BasePart?
	local char = player.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then return hrp end
	return nil
end

local function getHumanoid(player: Player): Humanoid?
	local char = player.Character
	if not char then return nil end
	local h = char:FindFirstChildOfClass("Humanoid")
	return h
end

local function makePart(size: number, color: Color3, pos: Vector3): Part
	local p = Instance.new("Part")
	p.Name = "Projectile"
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(size, size, size)
	p.Color = color
	p.Material = Enum.Material.Neon
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Position = pos
	return p
end

----------------------------------------------------------------
-- Public API: Fire
----------------------------------------------------------------

--[[
	FirePlayer(player, originPos, targetPart)
	Cosmetic визуал — сервер уже применил урон в CombatSystem.
	Снаряд летит к targetPart (homing, чтобы преследовать врага). Если враг умирает
	в полёте, снаряд долетает до своей последней зафиксированной позиции и исчезает.
]]
function ProjectileSystem.FirePlayer(player: Player, originPos: Vector3, targetPart: Part)
	if not initialized then return end
	if not targetPart or not targetPart:IsA("BasePart") then return end

	local part = makePart(PLAYER_PROJ_SIZE, PLAYER_PROJ_COLOR, originPos)
	part.Parent = getRoot()

	local proj: Projectile = {
		kind = "Player",
		part = part,
		speed = PLAYER_PROJ_SPEED,
		owner = player,
		targetPart = targetPart,
		targetPos = targetPart.Position,    -- fallback на случай смерти цели
		dir = nil,
		expiresAt = nil,
		totalDist = 0,
		maxDist = PLAYER_PROJ_MAX_DIST,
		damage = 0,
	}
	table.insert(projectiles, proj)
end

--[[
	FireEnemy(owner, originPos, targetPos, speed, damage)
	Авторитативный снаряд от Ranged-врага. Летит ПРЯМО в направлении targetPos
	(snapshot позиции игрока в момент выстрела) — НЕ преследует. На каждом тике
	проверяет, пролетает ли мимо игрока в радиусе попадания → урон и destroy.

	Снаряд живёт строго ENEMY_PROJ_LIFETIME секунд (по запросу игрока:
	было убивать по дистанции до snapshot+overshoot). Это создаёт интересное
	поведение: снаряд летит в изначальном направлении, и если игрок обежит
	вокруг (сделав круг) и вернётся на траекторию летящего снаряда — всё ещё может
	получить урон. ENEMY_PROJ_MAX_DIST выступает safety-капом.
]]
function ProjectileSystem.FireEnemy(
	owner: Player,
	originPos: Vector3,
	targetPos: Vector3,
	speed: number,
	damage: number
)
	if not initialized then return end

	local diff = targetPos - originPos
	local dist = diff.Magnitude
	if dist < 0.001 then
		-- враг прямо в игроке — не имеет смысла спавнить снаряд
		return
	end
	local dir = diff.Unit

	local part = makePart(ENEMY_PROJ_SIZE, ENEMY_PROJ_COLOR, originPos)
	part.Parent = getRoot()

	local proj: Projectile = {
		kind = "Enemy",
		part = part,
		speed = speed,
		owner = owner,
		targetPart = nil,
		targetPos = targetPos,
		dir = dir,
		expiresAt = os.clock() + ENEMY_PROJ_LIFETIME,
		totalDist = 0,
		maxDist = ENEMY_PROJ_MAX_DIST,
		damage = damage,
	}
	table.insert(projectiles, proj)
end

----------------------------------------------------------------
-- Heartbeat: движение и hit-detection
----------------------------------------------------------------

local function tickPlayerProjectile(proj: Projectile, dt: number): boolean
	-- Возвращает true, если снаряд нужно удалить.
	local tp = proj.targetPart
	local destPos: Vector3
	if tp and tp.Parent then
		destPos = tp.Position
		proj.targetPos = destPos              -- обновляем fallback пока цель жива
	else
		destPos = proj.targetPos              -- летим в последнюю известную позицию
		proj.targetPart = nil
	end

	local pos = proj.part.Position
	local diff = destPos - pos
	local dist = diff.Magnitude
	if dist <= PLAYER_PROJ_HIT_RADIUS then
		return true
	end

	local step = math.min(proj.speed * dt, dist)
	local newPos = pos + diff.Unit * step
	proj.part.Position = newPos
	proj.totalDist += step

	if proj.totalDist > proj.maxDist then
		return true
	end
	return false
end

local function tickEnemyProjectile(proj: Projectile, dt: number): boolean
	local dir = proj.dir
	if not dir then
		return true
	end

	local step = proj.speed * dt
	local newPos = proj.part.Position + dir * step
	proj.part.Position = newPos
	proj.totalDist += step

	-- Hit-test: расстояние до HRP игрока.
	local hrp = getHRP(proj.owner)
	if hrp then
		local hitDist = (hrp.Position - newPos).Magnitude
		if hitDist <= ENEMY_PROJ_HIT_RADIUS then
			-- Попадание!
			local hum = getHumanoid(proj.owner)
			if hum and hum.Health > 0 then
				hum:TakeDamage(proj.damage)
				-- Уведомляем клиента (для будущего hit-flash в HUD).
				local pdEv = Remotes.GetEvent(Remotes.Names.PlayerDamaged)
				pdEv:FireClient(proj.owner, proj.damage, hum.Health, hum.MaxHealth)
			end
			return true
		end
	end

	-- Истёк жизненный таймер (ENEMY_PROJ_LIFETIME).
	if proj.expiresAt and os.clock() >= proj.expiresAt then
		return true
	end

	-- Safety-кап по дистанции — чтобы забагованный снаряд не улетел в бесконечность.
	if proj.totalDist >= proj.maxDist then
		return true
	end
	return false
end

local function onHeartbeat(dt: number)
	-- Идём с конца, чтобы безопасно удалять.
	for i = #projectiles, 1, -1 do
		local proj = projectiles[i]

		-- Patch 16: на паузе снаряды этого игрока полностью замирают —
		-- не двигаются, не хитают, expiresAt не приближается. Реальная
		-- компенсация expiresAt происходит в SetPaused(player, false).
		if pausedPlayers[proj.owner] then
			continue
		end

		local removed: boolean
		if proj.kind == "Player" then
			removed = tickPlayerProjectile(proj, dt)
		else
			removed = tickEnemyProjectile(proj, dt)
		end

		if removed then
			if proj.part.Parent then
				proj.part:Destroy()
			end
			-- swap-remove
			local last = #projectiles
			projectiles[i] = projectiles[last]
			projectiles[last] = nil
		end
	end
end

----------------------------------------------------------------
-- Public API: Cleanup
----------------------------------------------------------------

function ProjectileSystem.ClearForPlayer(player: Player)
	for i = #projectiles, 1, -1 do
		local proj = projectiles[i]
		if proj.owner == player then
			if proj.part.Parent then proj.part:Destroy() end
			local last = #projectiles
			projectiles[i] = projectiles[last]
			projectiles[last] = nil
		end
	end
	pausedPlayers[player] = nil
end

--[[
	SetPaused(player, on)   -- Patch 16
	Замораживает / размораживает все снаряды (и Player, и Enemy), принадлежащие
	игроку. На снятии паузы каждому Enemy-снаряду `expiresAt` сдвигается на
	длительность паузы, чтобы 20-сек жизненный таймер не «сгорал» в фоне.

	Idempotent: повторный SetPaused(true) не сбрасывает pausedAt; повторный
	SetPaused(false) при не-paused — no-op.
]]
function ProjectileSystem.SetPaused(player: Player, on: boolean)
	if on then
		if pausedPlayers[player] then
			return
		end
		pausedPlayers[player] = os.clock()
	else
		local pausedAt = pausedPlayers[player]
		if not pausedAt then
			return
		end
		local elapsed = os.clock() - pausedAt
		pausedPlayers[player] = nil
		if elapsed > 0 then
			for _, proj in ipairs(projectiles) do
				if proj.owner == player and proj.expiresAt then
					proj.expiresAt += elapsed
				end
			end
		end
	end
end

function ProjectileSystem.Init()
	if initialized then return end
	initialized = true

	-- Cleanup Studio reload junk.
	local existing = Workspace:FindFirstChild(PROJECTILES_FOLDER)
	if existing then existing:Destroy() end

	heartbeatConn = RunService.Heartbeat:Connect(onHeartbeat)

	Players.PlayerRemoving:Connect(function(player)
		ProjectileSystem.ClearForPlayer(player)
		pausedPlayers[player] = nil
	end)

	log("initialized")
end

return ProjectileSystem
