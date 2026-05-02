--!strict
--[[
	EnemySpawner (server)
	=====================
	Спавн групп (волн) врагов вокруг игрока. Все статы (hp, speed, damage,
	type, color, size, attackRange, attackCooldown) читаются из
	`shared/EnemyConfig` — здесь только спавн, AI-движение и storage.

	Враг = простой Part:
		- размер и цвет берутся из EnemyConfig
		- Anchored = true (двигаем CFrame'ом сами, без физики)
		- CanCollide = false → не блокирует игрока, проходит сквозь
		- Y зафиксирован (groundY = baseplate top + half-size)
		- AI: прямой вектор к игроку * speed * dt каждый Heartbeat

	Поведение по типу:
		- Melee  : всегда движется в упор к игроку (контактный урон в CombatSystem)
		- Ranged : движется до attackRange, потом стоит и ждёт перезарядку
		           (выстрелы будут в CombatSystem; cooldown уже считается)

	Все враги одного игрока живут в `Workspace.Enemies.P<UserId>`.

	Публичный API:
		EnemySpawner.Init()
			Один раз при bootstrap. Поднимает Heartbeat-цикл,
			подписывается на PlayerRemoving для cleanup'а.

		EnemySpawner.SpawnWave(player, count?, opts?)
			count — сколько врагов (default 50).
			opts.mix — { { id, weight }, ... }; default = EnemyConfig.GetDefaultWaveMix().
			opts.enemyId — заставить всю волну быть одного типа (для тестов / boss-волн).
			opts.hpMult / opts.dmgMult — множители HP / урона (для wave scaling).

			Враги выходят НЕ все сразу: SpawnJob кладёт их в очередь и каждые
			SPAWN_BATCH_INTERVAL сек выпускает SPAWN_BATCH_SIZE штук — пока
			очередь не опустеет. WaveManager считает enemiesAlive от запланированного
			count, поэтому волна корректно "закроется" даже если ещё не все враги
			из очереди появились (теоретически: count < SPAWN_BATCH_SIZE * (alive_time / interval)).

		EnemySpawner.ClearWave(player)
			Удаляет всех врагов игрока.

		EnemySpawner.GetEnemyCount(player) -> number

	Что НЕ делает (отдельные модули):
		- HP / урон / смерть (нужен CombatSystem)
		- выстрелы Ranged'ов (нужен CombatSystem; cooldown тут уже считается)
		- скейлинг по волнам — нужен WaveManager
		- лимит 200 на карте — нужен WaveManager
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EnemyConfig = require(Shared:WaitForChild("EnemyConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Server = script.Parent
local ProjectileSystem = require(Server:WaitForChild("ProjectileSystem"))
local PlayerProfile = require(Server:WaitForChild("PlayerProfile"))

----------------------------------------------------------------
-- Конфиг (то что не зависит от типа врага — просто параметры спавнера)
----------------------------------------------------------------
local DEFAULT_COUNT     = 50
local SPAWN_RADIUS_MIN  = 70                       -- дальше от игрока, чем раньше (было 30)
local SPAWN_RADIUS_MAX  = 110                      -- (было 60)
local MAP_HALF          = 195       -- безопасная граница (Field = 400×400)
local BASEPLATE_TOP_Y   = 0.5       -- верх baseplate'а Field (height=1, по центру 0)
local EPSILON           = 0.05      -- ниже этого считается "на месте"
local ENEMIES_FOLDER    = "Enemies"

-- Staggered spawn: враги выходят батчами (чтобы не падать FPS на 50 part'ах сразу
-- и чтобы игрок видел «прибывающие волны», а не взрыв сразу).
local SPAWN_BATCH_SIZE      = 10    -- сколько врагов в одном батче
local SPAWN_BATCH_INTERVAL  = 0.5   -- секунд между батчами

-- Separation (враги расталкивают друг друга, чтобы не лезть в одну точку):
local SEPARATION_GAP        = 0.5    -- желаемый зазор между телами врагов (units)
local SEPARATION_STRENGTH   = 22     -- сила push'а (units/sec) на единицу веса
local MAX_SEP_STEP_PER_FRAME = 0.4   -- cap перемещения от separation за кадр (против дрожи)

-- Spatial grid для separation (O(N²) → O(N) при больших пулах):
-- CELL_SIZE должен быть >= max(halfWidth_a + halfWidth_b + SEPARATION_GAP)
-- по всем парам типов врагов. Для текущих 3×3 кубов это ≈ 3.5; ставим с запасом.
local SEP_CELL_SIZE         = 6
-- Пакуем (cx, cz) ∈ [-1024, 1023] в одно целое для быстрого hash-lookup в таблице.
local SEP_HASH_OFFSET       = 1024
local SEP_HASH_STRIDE       = 4096

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------
export type EnemyEntry = {
	part: Part,
	stats: EnemyConfig.EnemyStats,
	hp: number,           -- текущий HP (стартует со scaled MaxHP, для CombatSystem)
	maxHp: number,        -- зеркало MaxHP-атрибута (после scaling). stats.hp — базовое.
	damage: number,       -- scaled урон (после dmgMult). stats.damage — базовый.
	groundY: number,      -- Y центра Part'ы (зависит от размера: baseplate + half-size)
	cooldown: number,     -- Ranged: секунды до следующего выстрела
	halfWidth: number,    -- кэш stats.size.X / 2 — для separation проверок
	meleeAttackTimer: number, -- Melee: секунды до следующего контактного удара

	-- Patch 17: статусы от способностей игрока.
	slowedUntil: number,        -- os.clock() до которого враг замедлен / заморожен
	slowFactor: number,         -- множитель скорости в [0..1]; 0 = freeze, 1 = норма
	poisonedUntil: number,      -- os.clock() до которого враг под ядом
	poisonDmgPerTick: number,   -- урон за один тик яда
	poisonTickInterval: number, -- интервал между тиками яда
	nextPoisonTickAt: number,   -- os.clock() следующего тика

	-- Patch 18.2: визуальный «скин» (BaseEnemy-моделька) на High-графике.
	-- nil на Low (видим красный куб в `part`). Не nil на High — тогда
	-- `part.Transparency = 1` и видим клон скина, синхронизированный по позиции.
	skin: Model?,
}

----------------------------------------------------------------
-- Spawn job (staggered spawn)
----------------------------------------------------------------
type SpawnJob = {
	queue: { string },        -- enemy id'шки, ожидающие вывода (FIFO)
	nextSpawnAt: number,      -- os.clock() следующего батча
	hpMult: number,
	dmgMult: number,
	typeCounts: { [string]: number }, -- для финального лога
}

local EnemySpawner = {}

local pools: { [Player]: { [Part]: EnemyEntry } } = {}
local pausedPlayers: { [Player]: boolean } = {}
local spawnJobs: { [Player]: SpawnJob } = {}
local heartbeatConn: RBXScriptConnection? = nil
local initialized = false

local function log(fmt: string, ...)
	print(("[EnemySpawner] " .. fmt):format(...))
end

local function getEnemiesRoot(): Folder
	local existing = Workspace:FindFirstChild(ENEMIES_FOLDER)
	if existing and existing:IsA("Folder") then
		return existing
	end
	if existing then existing:Destroy() end
	local f = Instance.new("Folder")
	f.Name = ENEMIES_FOLDER
	f.Parent = Workspace
	return f
end

local function getPlayerSubFolder(player: Player): Folder
	local root = getEnemiesRoot()
	local name = "P" .. tostring(player.UserId)
	local sub = root:FindFirstChild(name)
	if sub and sub:IsA("Folder") then
		return sub
	end
	if sub then sub:Destroy() end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = root
	return f
end

local function getPlayerHRP(player: Player): BasePart?
	local char = player.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

--[[
	getBaseEnemyTemplate() -> Model? (Patch 18.2)
	Достаёт модель `ReplicatedStorage.Assets.BaseEnemy` (Model). Возвращает
	nil, если папки/модели нет — тогда High-режим мягко фолбэкается на Low.
]]
local function getBaseEnemyTemplate(): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	if not assets then return nil end
	local model = assets:FindFirstChild("BaseEnemy")
	if model and model:IsA("Model") then
		return model
	end
	return nil
end

-- Patch 18.3: скин скейлим под рост стандартного Roblox-character'а
-- (а не под размер hitbox-куба, иначе на 3-stud кубах модели огромные).
-- 5 studs = высота R15-стандарта от ступней до макушки.
local SKIN_TARGET_HEIGHT = 5

-- Patch 18.5: clamp на финальный scale, чтобы пользователь не выстрелил себе
-- в ногу моделькой с наномерными частями (extents.Y ≈ 0.01 → scale ≈ 500).
local SKIN_MIN_SCALE = 0.01
local SKIN_MAX_SCALE = 5.0

--[[
	computeVisibleExtentsY(model) -> number   (Patch 18.5)

	`Model:GetExtentsSize()` считает только Part.Size, не учитывая
	`SpecialMesh.Scale`. У моделей из тулбокса часто бывает Part 1×1×1 +
	SpecialMesh.Scale = 30 → GetExtentsSize вернёт ~1, и `5 / 1 = 5x`
	сделает скин ОГРОМНЫМ.

	Эта функция честно обходит все BaseParts, у каждой проверяет SpecialMesh,
	выводит «честный» visible size, переводит 8 углов в world-space и берёт
	(maxY - minY). MeshPart считает по Size (его mesh уже масштабирован Size'ом).
]]
local function computeVisibleExtentsY(model: Model): number
	local minY, maxY = math.huge, -math.huge
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			local visualSize = desc.Size
			local mesh = desc:FindFirstChildWhichIsA("SpecialMesh")
			if mesh then
				visualSize = visualSize * mesh.Scale
			end
			local cf = desc.CFrame
			local hx = visualSize.X * 0.5
			local hy = visualSize.Y * 0.5
			local hz = visualSize.Z * 0.5
			for sx = -1, 1, 2 do
				for sy = -1, 1, 2 do
					for sz = -1, 1, 2 do
						local cornerY = cf:PointToWorldSpace(
							Vector3.new(sx * hx, sy * hy, sz * hz)
						).Y
						if cornerY < minY then minY = cornerY end
						if cornerY > maxY then maxY = cornerY end
					end
				end
			end
		end
	end
	if minY == math.huge then
		return 0
	end
	return maxY - minY
end

--[[
	applyHighQualitySkin(entry) (Patch 18.2 / 18.3 / 18.5)
	Клонирует BaseEnemy, скейлит до роста стандартного игрока (~5 studs по Y),
	ставит на позицию entry.part, делает все парты Anchored=true / no-collide /
	no-touch / no-query (визуал не должен мешать AoE-raycast'ам и Touched).
	Прячет hitbox-куб (Transparency = 1). Возвращает true, если скин успешно поставлен.

	Скин синхронизируется по позиции и ориентации в move-loop'е (см. движение
	врагов: `entry.skin:PivotTo(CFrame.lookAt(newPos, playerXZ))`). Сам скин не
	двигается физически — просто :PivotTo каждый кадр.
]]
local function applyHighQualitySkin(entry: EnemyEntry): boolean
	if entry.skin then return true end
	local template = getBaseEnemyTemplate()
	if not template then return false end

	local skin = template:Clone()
	skin.Name = "BaseEnemySkin"

	-- Patch 18.5: считаем «честную» Y-высоту (с учётом SpecialMesh.Scale)
	-- и скейлим под SKIN_TARGET_HEIGHT. Clamp защищает от моделей-наностей
	-- и моделей-гигантов.
	local visualY = computeVisibleExtentsY(skin)
	if visualY > 0.001 then
		local scale = math.clamp(SKIN_TARGET_HEIGHT / visualY, SKIN_MIN_SCALE, SKIN_MAX_SCALE)
		skin:ScaleTo(scale)
	end

	-- Анкорим и обесплочиваем все BasePart'ы скина.
	for _, desc in ipairs(skin:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanQuery = false
			desc.CanTouch = false
		end
	end

	-- Ставим скин туда же, где hitbox.
	skin:PivotTo(entry.part.CFrame)
	skin.Parent = entry.part

	-- Прячем красный куб — видим теперь только модельку.
	entry.part.Transparency = 1

	entry.skin = skin
	return true
end

--[[
	removeHighQualitySkin(entry) (Patch 18.2)
	Снимает скин и возвращает hitbox в видимое состояние (Transparency = 0).
	Идемпотентен.
]]
local function removeHighQualitySkin(entry: EnemyEntry)
	if entry.skin then
		entry.skin:Destroy()
		entry.skin = nil
	end
	if entry.part.Parent then
		entry.part.Transparency = 0
	end
end

local function makeEnemyPart(stats: EnemyConfig.EnemyStats, position: Vector3): Part
	local p = Instance.new("Part")
	p.Name = "Enemy_" .. stats.id
	p.Size = stats.size
	p.Color = stats.color
	p.Material = Enum.Material.Plastic
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = true   -- для будущего CombatSystem (Touched события)
	p.CanQuery = true   -- для будущего автоприцела (raycast / GetPartBoundsInBox)
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Position = position

	-- Метаданные на самом Part'е — пригодятся CombatSystem'у (урон по типу,
	-- лут от типа врага и т.д.). Дублируется entry в pool, но Part может
	-- попасть в Touched-обработчик где у нас нет ссылки на entry.
	p:SetAttribute("EnemyId", stats.id)
	p:SetAttribute("EnemyType", stats.type)
	p:SetAttribute("Damage", stats.damage)
	p:SetAttribute("MaxHP", stats.hp)
	p:SetAttribute("HP", stats.hp)

	return p
end

local function pickSpawnPosition(center: Vector3, groundY: number): Vector3
	local angle = math.random() * math.pi * 2
	local radius = SPAWN_RADIUS_MIN + math.random() * (SPAWN_RADIUS_MAX - SPAWN_RADIUS_MIN)
	local x = math.clamp(center.X + math.cos(angle) * radius, -MAP_HALF, MAP_HALF)
	local z = math.clamp(center.Z + math.sin(angle) * radius, -MAP_HALF, MAP_HALF)
	return Vector3.new(x, groundY, z)
end

-- Взвешенный выбор id из mix'а.
local function pickIdFromMix(mix: { EnemyConfig.WaveMixEntry }): string
	local total = 0
	for _, e in ipairs(mix) do
		total += e.weight
	end
	if total <= 0 then
		-- fallback на первый id, если mix пустой/некорректный
		return mix[1] and mix[1].id or "MeleeBasic"
	end
	local r = math.random() * total
	local acc = 0
	for _, e in ipairs(mix) do
		acc += e.weight
		if r <= acc then
			return e.id
		end
	end
	return mix[#mix].id
end

--[[
	updatePool: обновление врагов одного игрока за кадр.

	Два прохода:
	  1) Снапшот пула → строим spatial grid (по X/Z, cell SEP_CELL_SIZE),
	     считаем desired displacement каждого врага:
	       · toward player (с учётом stopAt для Ranged)
	       · separation: push только от соседей в пределах 3×3 клеток (O(N))
	       · separation ограничен по модулю пер frame, чтобы не было дрожи
	     Параллельно тикаем cooldown'ы Ranged-врагов и стреляем при истечении —
	     snapshot позиции игрока в момент выстрела.
	  2) Применяем displacement к Position'у (с клампом по карте).

	Почему в два прохода: separation читает текущую позицию всех врагов.
	Если писать Position по ходу, зависимость от порядка обхода и push работает криво.
]]
local function updatePool(player: Player, enemies: { [Part]: EnemyEntry }, dt: number)
	local hrp = getPlayerHRP(player)
	if not hrp then
		return
	end

	local hrpPos = hrp.Position
	local px, pz = hrpPos.X, hrpPos.Z
	local now = os.clock()

	-- (1a) Снапшот пула в массив для двухфазного обхода. Чистим путь от мёртвых.
	local list: { EnemyEntry } = {}
	local posX: { number } = {}
	local posZ: { number } = {}
	for part, entry in pairs(enemies) do
		if not part.Parent then
			enemies[part] = nil
		else
			table.insert(list, entry)
			local pos = part.Position
			table.insert(posX, pos.X)
			table.insert(posZ, pos.Z)
		end
	end

	local n = #list
	if n == 0 then return end

	local MAX_SEP_STEP_SQ = MAX_SEP_STEP_PER_FRAME * MAX_SEP_STEP_PER_FRAME

	-- (1b) Строим spatial grid для separation. Каждая ячейка = массив индексов в list[].
	local grid: { [number]: { number } } = {}
	for i = 1, n do
		local cellX = math.floor(posX[i] / SEP_CELL_SIZE)
		local cellZ = math.floor(posZ[i] / SEP_CELL_SIZE)
		local key = (cellX + SEP_HASH_OFFSET) * SEP_HASH_STRIDE + (cellZ + SEP_HASH_OFFSET)
		local cell = grid[key]
		if not cell then
			cell = {}
			grid[key] = cell
		end
		table.insert(cell, i)
	end

	-- (1c) Для каждого врага считаем desired displacement (X,Z).
	local newX = table.create(n, 0)
	local newZ = table.create(n, 0)

	for i = 1, n do
		local entry = list[i]
		local stats = entry.stats
		local cx = posX[i]
		local cz = posZ[i]

		------------------------------------------------------------
		-- (a) Движение к игроку
		------------------------------------------------------------
		local dx = px - cx
		local dz = pz - cz
		local mag = math.sqrt(dx * dx + dz * dz)

		local stopAt = 0
		if stats.type == "Ranged" then
			stopAt = stats.attackRange or 0
		end

		-- Patch 17: замедление / фриз. slowFactor=0 «враг вообще не двигается»;
		-- slowFactor=0.5 — двигается вдвое медленнее.
		local currentSpeed = stats.speed
		if now < entry.slowedUntil then
			currentSpeed = currentSpeed * entry.slowFactor
		end

		local moveX, moveZ = 0, 0
		if mag > stopAt + EPSILON then
			-- Не проскакиваем stopAt — иначе Ranged дрожит на границе.
			local maxStep = mag - stopAt
			local step = math.min(currentSpeed * dt, maxStep)
			local invMag = 1 / mag
			moveX = dx * invMag * step
			moveZ = dz * invMag * step
		end

		-- Cooldown тикает всегда, не только в attackRange — чтобы Ranged-враг
		-- мог выстрелить сразу, как только подойдёт. (В радиусе или нет —
		-- стрелять разрешаем только из радиуса.) Patch 17: в «freeze» (slowFactor=0
		-- во время действия эффекта) враг не тикает cooldown и не стреляет — это именно фриз.
		local isFrozen = (now < entry.slowedUntil) and entry.slowFactor <= 0.001
		if not isFrozen and entry.cooldown > 0 then
			entry.cooldown -= dt
			if entry.cooldown < 0 then entry.cooldown = 0 end
		end

		-- Ranged: если cooldown истёк И мы в радиусе атаки — выстрелим
		-- snapshot'ом текущей позиции игрока. Снаряд НЕ преследует.
		if not isFrozen
			and stats.type == "Ranged"
			and entry.cooldown <= 0
			and stats.attackRange ~= nil
			and mag <= stats.attackRange + EPSILON
		then
			local origin = Vector3.new(cx, entry.groundY, cz)
			local snapshot = Vector3.new(px, hrpPos.Y, pz)  -- snapshot позиции игрока
			local speed = stats.projectileSpeed or 30
			ProjectileSystem.FireEnemy(player, origin, snapshot, speed, entry.damage)
			entry.cooldown = stats.attackCooldown or 2.0
		end

		------------------------------------------------------------
		-- (b) Separation: push от близких соседей через spatial grid (3×3 клетки)
		------------------------------------------------------------
		local pushX, pushZ = 0, 0
		local myHalf = entry.halfWidth
		local myCellX = math.floor(cx / SEP_CELL_SIZE)
		local myCellZ = math.floor(cz / SEP_CELL_SIZE)

		for ddx = -1, 1 do
			for ddz = -1, 1 do
				local key = (myCellX + ddx + SEP_HASH_OFFSET) * SEP_HASH_STRIDE
					+ (myCellZ + ddz + SEP_HASH_OFFSET)
				local cell = grid[key]
				if cell then
					for _, j in ipairs(cell) do
						if j ~= i then
							local other = list[j]
							local odx = cx - posX[j]
							local odz = cz - posZ[j]
							local dsq = odx * odx + odz * odz
							local minDist = myHalf + other.halfWidth + SEPARATION_GAP
							if dsq > 0 and dsq < minDist * minDist then
								local d = math.sqrt(dsq)
								-- вес: 1 когда вплотную, 0 на границе радиуса
								local w = (minDist - d) / minDist
								local invD = 1 / d
								pushX += odx * invD * w
								pushZ += odz * invD * w
							elseif dsq == 0 then
								-- Ровно совпали — толкаем в случайную сторону.
								local a = math.random() * math.pi * 2
								pushX += math.cos(a)
								pushZ += math.sin(a)
							end
						end
					end
				end
			end
		end

		-- Масштабируем push как velocity * dt, клампим по модулю (против дрожи).
		local sepX = pushX * SEPARATION_STRENGTH * dt
		local sepZ = pushZ * SEPARATION_STRENGTH * dt
		local sepSq = sepX * sepX + sepZ * sepZ
		if sepSq > MAX_SEP_STEP_SQ then
			local scale = MAX_SEP_STEP_PER_FRAME / math.sqrt(sepSq)
			sepX *= scale
			sepZ *= scale
		end

		------------------------------------------------------------
		-- (c) Итог: движение к игроку + расталкивание.
		------------------------------------------------------------
		newX[i] = math.clamp(cx + moveX + sepX, -MAP_HALF, MAP_HALF)
		newZ[i] = math.clamp(cz + moveZ + sepZ, -MAP_HALF, MAP_HALF)
	end

	-- (2) Применяем новые позиции разом.
	for i = 1, n do
		local entry = list[i]
		local newPos = Vector3.new(newX[i], entry.groundY, newZ[i])
		entry.part.Position = newPos
		-- Patch 18.2/18.3: синхронизируем скин (если на High-графике)
		-- и поворачиваем его лицом к игроку (только горизонтально, Y игнорим,
		-- чтобы скин не задирался/не наклонялся вверх-вниз).
		if entry.skin then
			local lookTarget = Vector3.new(px, newPos.Y, pz)
			-- Если игрок прямо в нас — fallback на «лицом по +Z», иначе lookAt даст NaN.
			if (lookTarget - newPos).Magnitude < 0.05 then
				entry.skin:PivotTo(CFrame.new(newPos))
			else
				entry.skin:PivotTo(CFrame.lookAt(newPos, lookTarget))
			end
		end

		-- Patch 19: визуальный тинт для статусных эффектов (freeze / poison).
		-- Тинтим hitbox-Part (Low) + все BasePart'ы в скине (High).
		local isFrozen = now < entry.slowedUntil and entry.slowFactor <= 0.001
		local isPoisoned = now < entry.poisonedUntil
		local isSlowed = now < entry.slowedUntil and entry.slowFactor > 0.001

		local statusColor: Color3
		local statusMaterial: Enum.Material
		if isFrozen then
			statusColor = Color3.fromRGB(140, 210, 255)
			statusMaterial = Enum.Material.Ice
		elseif isPoisoned and isSlowed then
			statusColor = Color3.fromRGB(100, 180, 140)
			statusMaterial = Enum.Material.Neon
		elseif isPoisoned then
			statusColor = Color3.fromRGB(80, 200, 60)
			statusMaterial = Enum.Material.Neon
		elseif isSlowed then
			statusColor = Color3.fromRGB(160, 220, 255)
			statusMaterial = Enum.Material.SmoothPlastic
		else
			statusColor = entry.stats.color
			statusMaterial = Enum.Material.Plastic
		end

		-- Применяем к hitbox Part'у
		entry.part.Color = statusColor
		entry.part.Material = statusMaterial

		-- Применяем ко всем частям скина (если есть)
		if entry.skin then
			for _, desc in ipairs(entry.skin:GetDescendants()) do
				if desc:IsA("BasePart") then
					desc.Color = statusColor
					desc.Material = statusMaterial
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Staggered spawn: выпуск очередного батча врагов
----------------------------------------------------------------
local function spawnOneEnemy(player: Player, id: string, hpMult: number, dmgMult: number)
	local entries = pools[player]
	if not entries then return end

	local hrp = getPlayerHRP(player)
	if not hrp then return end

	local stats = EnemyConfig.MustGet(id)
	local groundY = BASEPLATE_TOP_Y + stats.size.Y / 2
	local pos = pickSpawnPosition(hrp.Position, groundY)
	local part = makeEnemyPart(stats, pos)
	part.Parent = getPlayerSubFolder(player)

	local scaledMaxHp = math.floor(stats.hp * hpMult + 0.5)
	local scaledDmg   = math.floor(stats.damage * dmgMult + 0.5)
	part:SetAttribute("MaxHP", scaledMaxHp)
	part:SetAttribute("HP", scaledMaxHp)
	part:SetAttribute("Damage", scaledDmg)

	local cooldown = 0
	if stats.type == "Ranged" then
		cooldown = stats.attackCooldown or 0
	end

	local entry: EnemyEntry = {
		part = part,
		stats = stats,
		hp = scaledMaxHp,
		maxHp = scaledMaxHp,
		damage = scaledDmg,
		groundY = groundY,
		cooldown = cooldown,
		halfWidth = stats.size.X * 0.5,
		meleeAttackTimer = 0,
		-- Patch 17: статусы по умолчанию пустые (slowFactor=1, яда нет).
		slowedUntil = 0,
		slowFactor = 1,
		poisonedUntil = 0,
		poisonDmgPerTick = 0,
		poisonTickInterval = 0.5,
		nextPoisonTickAt = 0,
		-- Patch 18.2: skin вешается следующим шагом, если игрок на High-графике.
		skin = nil,
	}
	entries[part] = entry

	-- Patch 18.2: на High-графике сразу одеваем модельку BaseEnemy.
	local profile = PlayerProfile.Get(player)
	if profile.quality == "High" then
		applyHighQualitySkin(entry)
	end
end

local function tickSpawnJob(player: Player, job: SpawnJob, now: number)
	if now < job.nextSpawnAt then return end

	-- Если игрок разлогинился / пул убился — снимаем работу.
	if not pools[player] or not getPlayerHRP(player) then
		spawnJobs[player] = nil
		return
	end

	local queue = job.queue
	local batchSize = math.min(SPAWN_BATCH_SIZE, #queue)
	for i = 1, batchSize do
		-- pop_front: берём последний и ремувим (ордер внутри батча неважен).
		local id = queue[#queue]
		table.remove(queue, #queue)
		spawnOneEnemy(player, id, job.hpMult, job.dmgMult)
	end

	if #queue == 0 then
		spawnJobs[player] = nil
		local parts = {}
		for id, c in pairs(job.typeCounts) do
			table.insert(parts, ("%s=%d"):format(id, c))
		end
		log("%s wave fully deployed (%s)", player.Name, table.concat(parts, ", "))
	else
		job.nextSpawnAt = now + SPAWN_BATCH_INTERVAL
	end
end

--[[
	tickPoisonForPlayer (Patch 17)
	Сначала собираем пары (part, dmg) для врагов, у которых яд готов
	нанести очередной тик, потом применяем урон через ApplyDamage.
	Разделяем сбор и применение, потому что ApplyDamage может убить врага и
	разрушить entry, поэтому итерировать по enemies и разрушать элементы одновременно
	опасно.
]]
-- Lazy-require CombatSystem, чтобы избежать циркулярной зависимости
-- (CombatSystem на верхнем уровне require'ит EnemySpawner). Берём при первом
-- тике яда, когда оба модуля уже загружены.
local _combatSystemCached: any = nil
local function getCombatSystem(): any
	if _combatSystemCached then return _combatSystemCached end
	local server = script.Parent
	local cs = server:FindFirstChild("CombatSystem")
	if cs then
		_combatSystemCached = require(cs)
	end
	return _combatSystemCached
end

local function tickPoisonForPlayer(player: Player, enemies: { [Part]: EnemyEntry }, now: number)
	local queue: { { part: Part, dmg: number } } | nil = nil
	for part, entry in pairs(enemies) do
		if part.Parent
			and entry.poisonDmgPerTick > 0
			and now < entry.poisonedUntil
			and now >= entry.nextPoisonTickAt
		then
			if not queue then queue = {} end
			table.insert(queue, { part = part, dmg = entry.poisonDmgPerTick })
			entry.nextPoisonTickAt = now + entry.poisonTickInterval
		end
	end
	if queue then
		-- Тики яда идут через CombatSystem.DealDamage, чтобы корректно
		-- срабатывали DamageDealt (floating-text у клиента) и EnemyKilled
		-- (XP / WaveManager / RunStats считают эти убийства как обычные).
		local cs = getCombatSystem()
		for _, item in ipairs(queue) do
			if cs and cs.DealDamage then
				cs.DealDamage(player, item.part, item.dmg)
			else
				EnemySpawner.ApplyDamage(player, item.part, item.dmg)
			end
		end
	end
end

local function onHeartbeat(dt: number)
	local now = os.clock()

	-- 1) Staggered spawn jobs (пауза их тоже замораживает — волна не растёт во время level-up'а).
	for player, job in pairs(spawnJobs) do
		if not pausedPlayers[player] then
			tickSpawnJob(player, job, now)
		end
	end

	-- 2) Patch 17: яд (DoT) тикает до AI-прохода, чтобы убитые враги уже не
	-- участвовали в separation/movement (snapshot в updatePool фильтрует «not Parent»).
	for player, enemies in pairs(pools) do
		if not pausedPlayers[player] and next(enemies) ~= nil then
			tickPoisonForPlayer(player, enemies, now)
		end
	end

	-- 3) AI живых врагов.
	for player, enemies in pairs(pools) do
		if next(enemies) ~= nil and not pausedPlayers[player] then
			updatePool(player, enemies, dt)
		end
	end
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

export type SpawnWaveOpts = {
	mix: { EnemyConfig.WaveMixEntry }?,
	enemyId: string?,  -- если задан — вся волна одного типа (перебивает mix)
	hpMult: number?,   -- множитель максимального HP (для wave scaling)
	dmgMult: number?,  -- множитель урона (для wave scaling)
}

function EnemySpawner.SpawnWave(player: Player, count: number?, opts: SpawnWaveOpts?)
	if not initialized then
		warn("[EnemySpawner] SpawnWave вызван до Init()")
		return
	end
	if not player or not player:IsA("Player") then
		return
	end

	-- Idempotent: убираем прошлый пул + ждущий spawn-job (на случай Restart
	-- внутри одной сессии или очередной волны).
	EnemySpawner.ClearWave(player)

	local n = count or DEFAULT_COUNT
	local hrp = getPlayerHRP(player)
	if not hrp then
		warn(("[EnemySpawner] %s: нет HumanoidRootPart, отмена SpawnWave"):format(player.Name))
		return
	end

	local mix: { EnemyConfig.WaveMixEntry }
	if opts and opts.mix then
		mix = opts.mix
	else
		mix = EnemyConfig.GetDefaultWaveMix()
	end
	local forcedId = opts and opts.enemyId or nil
	local hpMult = (opts and opts.hpMult) or 1.0
	local dmgMult = (opts and opts.dmgMult) or 1.0

	-- Пустой пул регистрируем сразу, чтобы WaveManager.GetEnemyCount() был
	-- осмысленным до первого батча. Сами враги появляются батчами по SPAWN_BATCH_SIZE
	-- каждые SPAWN_BATCH_INTERVAL сек (Heartbeat в tickSpawnJob).
	local entries: { [Part]: EnemyEntry } = {}
	pools[player] = entries
	getPlayerSubFolder(player) -- создаём папку заранее

	-- Подготовляем queue id'шек (детерминированный микс всех N врагов).
	local queue: { string } = table.create(n)
	local typeCounts: { [string]: number } = {}
	for i = 1, n do
		local id = forcedId or pickIdFromMix(mix)
		queue[i] = id
		typeCounts[id] = (typeCounts[id] or 0) + 1
	end

	local job: SpawnJob = {
		queue = queue,
		nextSpawnAt = os.clock(), -- первый батч выйдет в этом же кадре
		hpMult = hpMult,
		dmgMult = dmgMult,
		typeCounts = typeCounts,
	}
	spawnJobs[player] = job

	local preview = {}
	for id, c in pairs(typeCounts) do
		table.insert(preview, ("%s=%d"):format(id, c))
	end
	log("%s wave queued: %d enemies in batches of %d every %.1fs (%s)",
		player.Name, n, SPAWN_BATCH_SIZE, SPAWN_BATCH_INTERVAL, table.concat(preview, ", "))
end

function EnemySpawner.ClearWave(player: Player)
	local entries = pools[player]
	if entries then
		for part, _ in pairs(entries) do
			if part.Parent then
				part:Destroy()
			end
		end
		pools[player] = nil
	end
	pausedPlayers[player] = nil
	spawnJobs[player] = nil  -- ждущие батчи отменить, иначе они дородят в пустой пул

	-- Удалить под-папку (косметика; гарантирует чистоту даже если pool рассинхронизирован)
	local root = Workspace:FindFirstChild(ENEMIES_FOLDER)
	if root then
		local sub = root:FindFirstChild("P" .. tostring(player.UserId))
		if sub then sub:Destroy() end
	end
end

function EnemySpawner.GetEnemyCount(player: Player): number
	local entries = pools[player]
	if not entries then return 0 end
	local count = 0
	for _ in pairs(entries) do count = count + 1 end
	return count
end

--[[
	GetPendingSpawnCount(player) -> number
	Сколько врагов ещё в очереди staggered-spawn'а (для WaveManager).
]]
function EnemySpawner.GetPendingSpawnCount(player: Player): number
	local job = spawnJobs[player]
	if not job then return 0 end
	return #job.queue
end

--[[
	SetPaused(player, on)
	Замораживает / размораживает Heartbeat-AI для всех врагов одного игрока.
	Используется XpSystem'ом во время level-up'а (и в любых других «pause»-сценариях
	в будущем — настройки, кат-сцены, итд). Враги остаются в пуле, остаются в Workspace,
	но не двигаются и не стреляют.
]]
function EnemySpawner.SetPaused(player: Player, on: boolean)
	if on then
		pausedPlayers[player] = true
	else
		pausedPlayers[player] = nil
	end
end

--[[
	SetGraphicsQuality(player, quality) (Patch 18.2)
	Меняет визуал у всех уже заспавненных врагов:
		- "High" → клонирует BaseEnemy скин и вешает на каждого
		- "Low"  → удаляет скины, возвращает кубы

	Идемпотентен (повторный вызов ничего не делает). Если на High модели
	BaseEnemy в `ReplicatedStorage.Assets.BaseEnemy` нет — вернёт false и
	молча оставит врагов в Low.
]]
function EnemySpawner.SetGraphicsQuality(player: Player, quality: string): boolean
	if quality ~= "Low" and quality ~= "High" then
		return false
	end
	local entries = pools[player]
	if not entries then
		return true -- нет врагов — нечего менять, профиль обновляется отдельно
	end

	if quality == "High" then
		if not getBaseEnemyTemplate() then
			warn("[EnemySpawner] SetGraphicsQuality(High): нет ReplicatedStorage.Assets.BaseEnemy")
			return false
		end
		for _, entry in pairs(entries) do
			applyHighQualitySkin(entry)
		end
	else
		for _, entry in pairs(entries) do
			removeHighQualitySkin(entry)
		end
	end
	log("%s graphics quality -> %s", player.Name, quality)
	return true
end

--[[
	GetPool(player) -> map<Part, EnemyEntry> | nil
	Только для read-only обхода CombatSystem'ом / WaveManager'ом.
	Не мутировать руками — для урона использовать ApplyDamage / RemoveEnemy.
]]
function EnemySpawner.GetPool(player: Player): { [Part]: EnemyEntry }?
	return pools[player]
end

--[[
	GetEntry(player, part) -> EnemyEntry | nil
	Подтянуть конкретный entry по Part'у (например, в Touched-обработчике).
]]
function EnemySpawner.GetEntry(player: Player, part: Part): EnemyEntry?
	local entries = pools[player]
	if not entries then return nil end
	return entries[part]
end

--[[
	ApplyDamage(player, part, damage)
		-> hpLeft, killed, maxHp
	Авторитативно отнимает hp у врага и синхронизирует атрибут "HP" на Part'е
	(чтобы клиентский HP-бар видел актуальное значение). Если hp <= 0 —
	зовёт RemoveEnemy и возвращает killed=true.
]]
function EnemySpawner.ApplyDamage(player: Player, part: Part, damage: number): (number, boolean, number)
	local entries = pools[player]
	if not entries then return 0, false, 0 end
	local entry = entries[part]
	if not entry then return 0, false, 0 end

	local maxHp = entry.maxHp
	local newHp = math.max(0, entry.hp - math.max(0, damage))
	entry.hp = newHp
	if part.Parent then
		part:SetAttribute("HP", newHp)
	end

	if newHp <= 0 then
		EnemySpawner.RemoveEnemy(player, part)
		return 0, true, maxHp
	end

	return newHp, false, maxHp
end

--[[
	RemoveEnemy(player, part)
	Удаляет одного врага из пула + из Workspace. Idempotent.
]]
function EnemySpawner.RemoveEnemy(player: Player, part: Part)
	local entries = pools[player]
	if entries then
		entries[part] = nil
	end
	if part.Parent then
		part:Destroy()
	end
end

--[[
	ApplySlow(player, part, duration, factor)   -- Patch 17
	Накладывает эффект «замедления / фриза» на врага:
		- duration: длительность в секундах.
		- factor: множитель скорости в [0..1]. 0 = freeze, 0.5 = -50% скорости.
	Если на враге уже висит более жёсткий slow (меньший factor) и он ещё не
	истёк — новый slow применяется только если он жёстче или длиннее.
	(жёсткость приоритетнее длительности.)
]]
function EnemySpawner.ApplySlow(player: Player, part: Part, duration: number, factor: number)
	local entries = pools[player]
	if not entries then return end
	local entry = entries[part]
	if not entry then return end

	local now = os.clock()
	local newUntil = now + math.max(0, duration)
	local newFactor = math.clamp(factor, 0, 1)

	local currentlySlowed = now < entry.slowedUntil
	if currentlySlowed then
		-- Берём «жёстче» (меньший factor) + большее время.
		if newFactor < entry.slowFactor then
			entry.slowFactor = newFactor
		end
		if newUntil > entry.slowedUntil then
			entry.slowedUntil = newUntil
		end
	else
		entry.slowFactor = newFactor
		entry.slowedUntil = newUntil
	end
end

--[[
	ApplyPoison(player, part, duration, dmgPerTick, tickInterval)   -- Patch 17
	Накладывает яд: каждые tickInterval секунд враг получает dmgPerTick урона
	в течение duration секунд. Повторный ApplyPoison рефрешит длительность и берёт
	«побеждает бо́льший урон за тик». Интервал берётся из последнего вызова.
]]
function EnemySpawner.ApplyPoison(player: Player, part: Part, duration: number, dmgPerTick: number, tickInterval: number)
	local entries = pools[player]
	if not entries then return end
	local entry = entries[part]
	if not entry then return end

	local now = os.clock()
	local newUntil = now + math.max(0, duration)
	if dmgPerTick > entry.poisonDmgPerTick then
		entry.poisonDmgPerTick = dmgPerTick
	end
	entry.poisonTickInterval = math.max(0.05, tickInterval)
	if newUntil > entry.poisonedUntil then
		entry.poisonedUntil = newUntil
	end
	-- Первый тик — через tickInterval, не мгновенно (иначе burst при каждом рекасте).
	if entry.nextPoisonTickAt < now then
		entry.nextPoisonTickAt = now + entry.poisonTickInterval
	end
end

--[[
	GetEnemiesInRadius(player, center, radius) -> { Part } (только Part'ы)   -- Patch 17
	Список вражеских Part'ов внутри круга. Используется AbilitySystem'ом
	для AoE-способностей (Time Lock, Poison Nova, Echo Slam, Whirlwind).
	Проверяет расстояние в 3D (X+Y+Z), но враги все на одном Y — эффективно это
	проверка по XZ.
]]
function EnemySpawner.GetEnemiesInRadius(player: Player, center: Vector3, radius: number): { Part }
	local entries = pools[player]
	local result: { Part } = {}
	if not entries then return result end
	local r2 = radius * radius
	for part, _ in pairs(entries) do
		if part.Parent then
			local d = part.Position - center
			if d.X * d.X + d.Z * d.Z <= r2 then
				table.insert(result, part)
			end
		end
	end
	return result
end

function EnemySpawner.Init()
	if initialized then return end
	initialized = true

	-- Подчистка Workspace.Enemies от мусора Studio reload'а.
	local existing = Workspace:FindFirstChild(ENEMIES_FOLDER)
	if existing then existing:Destroy() end

	heartbeatConn = RunService.Heartbeat:Connect(onHeartbeat)

	Players.PlayerRemoving:Connect(function(player)
		EnemySpawner.ClearWave(player)
		pausedPlayers[player] = nil
	end)

	-- Patch 18.2: ремоут SetGraphicsQuality (Client → Server). Сервер
	-- персистит quality в PlayerProfile и одновременно меняет визуал у
	-- всех уже заспавненных врагов этого игрока.
	local setQuality = Remotes.GetEvent(Remotes.Names.SetGraphicsQuality)
	setQuality.OnServerEvent:Connect(function(player: Player, quality: any)
		if quality ~= "Low" and quality ~= "High" then
			return
		end
		PlayerProfile.SetGraphicsQuality(player, quality)
		EnemySpawner.SetGraphicsQuality(player, quality)
	end)

	log("initialized")
end

return EnemySpawner
