--!strict
--[[
	FireballFX (server) — Patch 18 / 18.1 / 18.2
	============================================
	Визуальный fireball-каст: клонит модель `ReplicatedStorage.Assets.FireBall`,
	поднимает её в воздух над ИГРОКОМ и тwин'ит полёт к точке врага. По
	приземлению — спавнит «кратер» (Cylinder Part) и светящуюся сферу-хитбокс,
	удаляются через 2 секунды.

	Эффект — чисто косметический. Урон применяется отдельно через
	`CombatSystem.DealDamage` в `AbilitySystem` (через onLanded-колбэк).

	Patch 18.1 фиксы:
		- Тwин'им CFrameValue + :PivotTo всей модели на каждом изменении —
		  раньше двигался только PrimaryPart, остальные парты «отрывались».
		- `startPos` теперь можно задать руками (опт `startPos`). AbilitySystem
		  спавнит над игроком, а не над врагом.

	Patch 18.2:
		- **Кратер вернули на старое место** (targetPos.Y - 1, без raycast'а).
		  Юзер уточнил, что прошлая версия выглядела правильно.
		- Модель ориентируется ПО ВЕКТОРУ ПОЛЁТА: на каждом изменении CFrame
		  пересчитываем `CFrame.lookAt(currentPos, landPos) * upright-fix`,
		  чтобы «нос» (LookVector PrimaryPart'а, т.е. локальное -Z) смотрел
		  на цель. Это значит, в Studio PrimaryPart нужно ориентировать так,
		  чтобы «голова» fireball'а указывала на -Z его локальных осей.
		- На приземлении дополнительно спавнится **сфера-хитбокс** (Ball Part,
		  диаметр = craterRadius*2, полупрозрачная, светящаяся) — показывает
		  игроку, где работает AoE.

	API:
		FireballFX.Spawn(player, targetPos, opts)
			- player: Player        — для логов
			- targetPos: Vector3    — точка приземления
			- opts (optional):
				startPos: Vector3?      (default targetPos + Y*fallHeight)
				radius: number          (default 6)         — радиус кратера / AoE
				fallHeight: number      (default 45)        — Y-оффсет startPos (если не задан)
				fallDuration: number    (default 0.4)       — длительность полёта
				craterLifetime: number  (default 2.0)       — сколько живёт кратер + сфера
				onLanded: () -> ()      (optional)          — колбэк в момент удара

	Если модели нет в ReplicatedStorage.Assets.FireBall — Spawn вернёт false.
	Если у модели нет PrimaryPart — берётся первый BasePart как pivot.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Server = script.Parent
local AbilityVFX = require(Server:WaitForChild("AbilityVFX"))

local FireballFX = {}

local FOLDER_NAME = "FireballFX"
local DEFAULTS = {
	radius = 6,
	fallHeight = 45,
	fallDuration = 0.4,
	craterLifetime = 2.0,
}

-- Крайне маленькое значение — если startPos и landPos слишком близки друг к
-- другу, lookAt начинает дёргаться (NaN'ы). При расстоянии < EPS используем
-- последнюю валидную ориентацию.
local LOOKAT_MIN_DIST = 0.1

local function log(fmt: string, ...)
	print(("[FireballFX] " .. fmt):format(...))
end

local function getEffectsFolder(): Folder
	local existing = Workspace:FindFirstChild(FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = Workspace
	return folder
end

local function getFireBallTemplate(): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	if not assets then return nil end
	local model = assets:FindFirstChild("FireBall")
	if model and model:IsA("Model") then
		return model
	end
	return nil
end

local function pickPivotPart(model: Model): BasePart?
	if model.PrimaryPart then
		return model.PrimaryPart
	end
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			return desc
		end
	end
	return nil
end

local function freezeModelPhysics(model: Model)
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanQuery = false
			desc.CanTouch = false
		end
	end
end

--[[
	makeCrater(centerPos, radius) -> Part
	Чёрный полупрозрачный цилиндрический «кратер». Утоплен в землю на
	половину высоты, чтобы выглядел как ямка. Patch 18.2: вернули старую
	версию из Patch 18 (centerPos.Y - 1).
]]
local function makeCrater(centerPos: Vector3, radius: number): Part
	local crater = Instance.new("Part")
	crater.Name = "FireballCrater"
	crater.Shape = Enum.PartType.Cylinder
	crater.Anchored = true
	crater.CanCollide = false
	crater.CanQuery = false
	crater.CanTouch = false
	crater.Material = Enum.Material.Slate
	crater.Color = Color3.fromRGB(40, 22, 16)
	crater.Transparency = 0.15
	-- Cylinder: размер X — высота, Y/Z — диаметр.
	crater.Size = Vector3.new(2, radius * 2, radius * 2)
	-- Cylinder ориентирован по X-оси по умолчанию; разворачиваем «лежа».
	crater.CFrame = CFrame.new(centerPos.X, centerPos.Y - 1, centerPos.Z)
		* CFrame.Angles(0, 0, math.rad(90))

	local edge = Instance.new("SurfaceLight")
	edge.Brightness = 0.5
	edge.Color = Color3.fromRGB(255, 110, 60)
	edge.Range = math.max(8, radius * 1.5)
	edge.Face = Enum.NormalId.Top
	edge.Parent = crater

	return crater
end

--[[
	makeHitboxSphere(centerPos, radius) -> Part (Patch 18.2)
	Полупрозрачная светящаяся «сфера хитбокса» — показывает игроку, в каком
	радиусе работает AoE удара. Спавнится в момент приземления, фейдится
	синхронно с кратером.
]]
local function makeHitboxSphere(centerPos: Vector3, radius: number): Part
	local sphere = Instance.new("Part")
	sphere.Name = "FireballHitbox"
	sphere.Shape = Enum.PartType.Ball
	sphere.Anchored = true
	sphere.CanCollide = false
	sphere.CanQuery = false
	sphere.CanTouch = false
	sphere.Material = Enum.Material.Neon
	sphere.Color = Color3.fromRGB(255, 140, 60)
	sphere.Transparency = 0.7
	-- Ball: одинаковый размер по всем осям, размер = диаметр.
	sphere.Size = Vector3.new(radius * 2, radius * 2, radius * 2)
	-- Центр сферы — на уровне ног врагов (чуть выше «дна» кратера), чтобы
	-- сфера красиво «накрывала» зону поражения.
	sphere.CFrame = CFrame.new(centerPos.X, centerPos.Y, centerPos.Z)

	-- PointLight внутри даёт лёгкое свечение на окружение.
	local light = Instance.new("PointLight")
	light.Brightness = 1.0
	light.Color = Color3.fromRGB(255, 130, 50)
	light.Range = math.max(10, radius * 2)
	light.Parent = sphere

	return sphere
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

export type SpawnOpts = {
	startPos: Vector3?,
	radius: number?,
	fallHeight: number?,
	fallDuration: number?,
	craterLifetime: number?,
	onLanded: (() -> ())?,
}

--[[
	buildOrientedCFrame(currentPos, landPos, fallback)
	Возвращает CFrame, который ставит pivot в currentPos и ориентирует
	-Z (LookVector) на landPos. Если currentPos ≈ landPos (на самой посадке)
	— используем последнюю валидную ориентацию (`fallback`).
]]
local function buildOrientedCFrame(currentPos: Vector3, landPos: Vector3, fallback: CFrame): CFrame
	local delta = landPos - currentPos
	if delta.Magnitude < LOOKAT_MIN_DIST then
		-- На последнем кадре — оставляем последнюю валидную ориентацию,
		-- но позицию обновляем (pivot должен быть в currentPos).
		return CFrame.new(currentPos) * (fallback - fallback.Position)
	end
	return CFrame.lookAt(currentPos, landPos)
end

--[[
	Spawn(player, targetPos, opts) -> boolean
	Возвращает true, если визуал был запущен (модель найдена), false если нет
	(тогда AbilitySystem сделает фолбэк на ProjectileSystem.FirePlayer).
]]
function FireballFX.Spawn(player: Player, targetPos: Vector3, opts: SpawnOpts?): boolean
	local template = getFireBallTemplate()
	if not template then
		return false
	end

	local o = opts or {}
	local radius = o.radius or DEFAULTS.radius
	local fallHeight = o.fallHeight or DEFAULTS.fallHeight
	local fallDuration = o.fallDuration or DEFAULTS.fallDuration
	local craterLifetime = o.craterLifetime or DEFAULTS.craterLifetime

	local startPos = o.startPos or (targetPos + Vector3.new(0, fallHeight, 0))
	local landPos = targetPos -- Patch 18.2: возвращаем посадку прямо в targetPos.

	local model = template:Clone()
	model.Name = ("FireBall_%s"):format(player.Name)
	freezeModelPhysics(model)

	local pivot = pickPivotPart(model)
	if not pivot then
		warn(("[FireballFX] %s: модель FireBall пустая — нет ни одного BasePart"):format(player.Name))
		model:Destroy()
		return false
	end
	if not model.PrimaryPart then
		model.PrimaryPart = pivot
	end

	-- Patch 18.2: начальная ориентация = смотрим из startPos на landPos.
	local initialOrient = buildOrientedCFrame(startPos, landPos, CFrame.new(startPos))
	model:PivotTo(initialOrient)
	model.Parent = getEffectsFolder()

	-- Tween всей модели через прокси CFrameValue. На каждое изменение
	-- считаем CFrame.lookAt(currentPos, landPos) и вызываем :PivotTo —
	-- модель летит «головой» к цели.
	local cfValue = Instance.new("CFrameValue")
	cfValue.Value = CFrame.new(startPos)
	local lastOrient = initialOrient
	local conn: RBXScriptConnection? = cfValue:GetPropertyChangedSignal("Value"):Connect(function()
		if not model.Parent then return end
		local currentPos = cfValue.Value.Position
		local oriented = buildOrientedCFrame(currentPos, landPos, lastOrient)
		lastOrient = oriented
		model:PivotTo(oriented)
	end)

	local tween = TweenService:Create(cfValue, TweenInfo.new(
		fallDuration,
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.In
	), {
		Value = CFrame.new(landPos),
	})

	tween.Completed:Connect(function()
		if conn then conn:Disconnect() conn = nil end
		cfValue:Destroy()
		if model.Parent then
			model:Destroy()
		end

		local effects = getEffectsFolder()

		-- Кратер на «земле» относительно врага (Patch 18 поведение).
		local crater = makeCrater(targetPos, radius)
		crater.Parent = effects

		-- Сфера-хитбокс — показывает зону AoE.
		local sphere = makeHitboxSphere(targetPos, radius)
		sphere.Parent = effects

		-- Лёгкий fade-out за последние 0.4 сек жизни.
		local fadeStart = math.max(0, craterLifetime - 0.4)
		task.delay(fadeStart, function()
			local fadeDur = craterLifetime - fadeStart
			if crater.Parent then
				TweenService:Create(crater, TweenInfo.new(
					fadeDur, Enum.EasingStyle.Linear, Enum.EasingDirection.Out
				), { Transparency = 1 }):Play()
			end
			if sphere.Parent then
				TweenService:Create(sphere, TweenInfo.new(
					fadeDur, Enum.EasingStyle.Linear, Enum.EasingDirection.Out
				), { Transparency = 1 }):Play()
			end
		end)
		task.delay(craterLifetime, function()
			if crater.Parent then crater:Destroy() end
			if sphere.Parent then sphere:Destroy() end
		end)

		-- Patch 19: explosion VFX on landing.
		AbilityVFX.FireballExplosion(targetPos, radius)

		if o.onLanded then
			task.spawn(o.onLanded)
		end
	end)

	tween:Play()
	log("%s fireball: start=(%.1f,%.1f,%.1f) -> land=(%.1f,%.1f,%.1f), fall=%.2fs",
		player.Name,
		startPos.X, startPos.Y, startPos.Z,
		landPos.X, landPos.Y, landPos.Z,
		fallDuration)
	return true
end

function FireballFX.HasTemplate(): boolean
	return getFireBallTemplate() ~= nil
end

return FireballFX
