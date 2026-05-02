--!strict
--[[
	AbilityVFX (server) -- Patch 19
	===============================
	Серверные визуальные эффекты (VFX) для всех способностей.
	Part-based + ParticleEmitter + Light эффекты в Workspace,
	реплицируемые автоматически на клиент.

	ВАЖНО: все ParticleEmitter используют Texture (rbxasset или assetId)
	для гарантированной отрисовки.

	API:
		AbilityVFX.FireballExplosion(position, radius)
		AbilityVFX.TimeLockPulse(origin, radius, duration)
		AbilityVFX.PoisonNova(origin, radius)
		AbilityVFX.EchoSlam(origin, radius, enemyCount)
		AbilityVFX.Whirlwind(origin, radius)
		AbilityVFX.HealPulse(character)
]]

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local AbilityVFX = {}

local VFX_FOLDER_NAME = "AbilityVFX"

-- Roblox built-in particle textures (работают без загрузки ассетов):
local PARTICLE_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local FIRE_TEXTURE = "rbxasset://textures/particles/fire_main.dds"

local function getVfxFolder(): Folder
	local existing = Workspace:FindFirstChild(VFX_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = VFX_FOLDER_NAME
	folder.Parent = Workspace
	return folder
end

local function log(fmt: string, ...)
	print(("[AbilityVFX] " .. fmt):format(...))
end

----------------------------------------------------------------
-- Утилиты
----------------------------------------------------------------

local function makeAnchor(position: Vector3, size: Vector3?): Part
	local p = Instance.new("Part")
	p.Name = "VFX_Anchor"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Size = size or Vector3.new(1, 1, 1)
	p.CFrame = CFrame.new(position)
	p.Parent = getVfxFolder()
	return p
end

local function cleanup(part: Instance, delay: number)
	task.delay(delay, function()
		if part.Parent then part:Destroy() end
	end)
end

local function makeExpandingRing(
	center: Vector3,
	color: Color3,
	targetRadius: number,
	expandTime: number,
	fadeTime: number,
	height: number?
)
	local ring = Instance.new("Part")
	ring.Name = "VFX_Ring"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Transparency = 0.1
	local h = height or 1
	ring.Size = Vector3.new(h, 2, 2)
	ring.CFrame = CFrame.new(center.X, center.Y + 0.3, center.Z)
		* CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = getVfxFolder()

	local diam = targetRadius * 2
	TweenService:Create(ring, TweenInfo.new(
		expandTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Size = Vector3.new(h, diam, diam),
		Transparency = 0.5,
	}):Play()

	task.delay(expandTime, function()
		if ring.Parent then
			TweenService:Create(ring, TweenInfo.new(
				fadeTime, Enum.EasingStyle.Linear
			), {
				Transparency = 1,
			}):Play()
		end
	end)

	cleanup(ring, expandTime + fadeTime + 0.1)
	return ring
end

local function makeBigFlash(center: Vector3, color: Color3, size: number, brightness: number, lifetime: number)
	local flash = Instance.new("Part")
	flash.Name = "VFX_Flash"
	flash.Shape = Enum.PartType.Ball
	flash.Anchored = true
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CanTouch = false
	flash.Material = Enum.Material.Neon
	flash.Color = color
	flash.Transparency = 0.2
	flash.Size = Vector3.new(size, size, size)
	flash.CFrame = CFrame.new(center)
	flash.Parent = getVfxFolder()

	local light = Instance.new("PointLight")
	light.Brightness = brightness
	light.Color = color
	light.Range = size * 3
	light.Parent = flash

	TweenService:Create(flash, TweenInfo.new(
		lifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Size = Vector3.new(size * 3, size * 3, size * 3),
		Transparency = 1,
	}):Play()

	TweenService:Create(light, TweenInfo.new(
		lifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Brightness = 0,
	}):Play()

	cleanup(flash, lifetime + 0.1)
	return flash
end

----------------------------------------------------------------
-- Fireball Explosion
----------------------------------------------------------------

function AbilityVFX.FireballExplosion(position: Vector3, radius: number)
	log("FireballExplosion at (%.1f, %.1f, %.1f) r=%d", position.X, position.Y, position.Z, radius)

	-- 1) Яркая вспышка (большая, заметная)
	makeBigFlash(position, Color3.fromRGB(255, 120, 30), radius * 0.8, 5, 0.6)

	-- 2) Внутренняя белая вспышка
	makeBigFlash(position, Color3.fromRGB(255, 240, 200), radius * 0.3, 8, 0.3)

	-- 3) Расширяющееся огненное кольцо
	makeExpandingRing(position, Color3.fromRGB(255, 100, 20), radius * 1.8, 0.4, 0.4, 2)

	-- 4) Внутреннее кольцо
	makeExpandingRing(position, Color3.fromRGB(255, 60, 10), radius, 0.3, 0.3, 1.5)

	-- 5) Огненные частицы (burst)
	local fireAnchor = makeAnchor(position, Vector3.new(3, 3, 3))

	local fireEmitter = Instance.new("ParticleEmitter")
	fireEmitter.Name = "VFX_Fire"
	fireEmitter.Texture = FIRE_TEXTURE
	fireEmitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 220, 100)),
		ColorSequenceKeypoint.new(0.4, Color3.fromRGB(255, 120, 30)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 40, 10)),
	})
	fireEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 3),
		NumberSequenceKeypoint.new(0.3, 5),
		NumberSequenceKeypoint.new(1, 1),
	})
	fireEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	fireEmitter.Lifetime = NumberRange.new(0.4, 1.0)
	fireEmitter.Speed = NumberRange.new(15, 35)
	fireEmitter.SpreadAngle = Vector2.new(180, 180)
	fireEmitter.Rate = 0
	fireEmitter.RotSpeed = NumberRange.new(-200, 200)
	fireEmitter.LightEmission = 1
	fireEmitter.LightInfluence = 0
	fireEmitter.Parent = fireAnchor

	fireEmitter:Emit(50)

	-- 6) Дым (поднимается вверх)
	local smokeEmitter = Instance.new("ParticleEmitter")
	smokeEmitter.Name = "VFX_Smoke"
	smokeEmitter.Texture = SMOKE_TEXTURE
	smokeEmitter.Color = ColorSequence.new(
		Color3.fromRGB(60, 50, 40),
		Color3.fromRGB(20, 18, 15)
	)
	smokeEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 3),
		NumberSequenceKeypoint.new(0.5, 7),
		NumberSequenceKeypoint.new(1, 10),
	})
	smokeEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.6),
		NumberSequenceKeypoint.new(1, 1),
	})
	smokeEmitter.Lifetime = NumberRange.new(1.0, 2.0)
	smokeEmitter.Speed = NumberRange.new(5, 15)
	smokeEmitter.SpreadAngle = Vector2.new(60, 60)
	smokeEmitter.Acceleration = Vector3.new(0, 8, 0)
	smokeEmitter.Rate = 0
	smokeEmitter.RotSpeed = NumberRange.new(-30, 30)
	smokeEmitter.LightEmission = 0
	smokeEmitter.LightInfluence = 1
	smokeEmitter.Parent = fireAnchor

	smokeEmitter:Emit(25)

	-- 7) Искры (мелкие яркие частицы)
	local sparks = Instance.new("ParticleEmitter")
	sparks.Name = "VFX_Sparks"
	sparks.Texture = PARTICLE_TEXTURE
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 255, 150))
	sparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparks.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparks.Lifetime = NumberRange.new(0.3, 0.8)
	sparks.Speed = NumberRange.new(20, 50)
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Rate = 0
	sparks.LightEmission = 1
	sparks.LightInfluence = 0
	sparks.Drag = 3
	sparks.Parent = fireAnchor

	sparks:Emit(40)

	cleanup(fireAnchor, 3)
end

----------------------------------------------------------------
-- Time Lock Pulse (Freeze AoE)
----------------------------------------------------------------

function AbilityVFX.TimeLockPulse(origin: Vector3, radius: number, duration: number)
	log("TimeLockPulse at (%.1f, %.1f, %.1f) r=%d d=%.1f", origin.X, origin.Y, origin.Z, radius, duration)

	local iceBlue = Color3.fromRGB(100, 180, 255)
	local iceCyan = Color3.fromRGB(170, 230, 255)
	local iceWhite = Color3.fromRGB(220, 245, 255)

	-- 1) Главное расширяющееся кольцо
	makeExpandingRing(origin, iceBlue, radius, 0.5, 0.5, 2)

	-- 2) Второе кольцо (чуть позже)
	task.delay(0.1, function()
		makeExpandingRing(origin, iceCyan, radius * 0.7, 0.4, 0.3, 1)
	end)

	-- 3) Центральная вспышка
	makeBigFlash(origin, iceWhite, 4, 6, 0.5)

	-- 4) Ледяной декал на земле (показывает зону, живёт весь duration)
	local decal = Instance.new("Part")
	decal.Name = "VFX_IceZone"
	decal.Shape = Enum.PartType.Cylinder
	decal.Anchored = true
	decal.CanCollide = false
	decal.CanQuery = false
	decal.CanTouch = false
	decal.Material = Enum.Material.Ice
	decal.Color = iceBlue
	decal.Transparency = 0.5
	decal.Size = Vector3.new(0.3, radius * 2, radius * 2)
	decal.CFrame = CFrame.new(origin.X, origin.Y - 0.2, origin.Z)
		* CFrame.Angles(0, 0, math.rad(90))
	decal.Parent = getVfxFolder()

	local decalLight = Instance.new("SurfaceLight")
	decalLight.Brightness = 0.8
	decalLight.Color = iceBlue
	decalLight.Range = radius
	decalLight.Face = Enum.NormalId.Top
	decalLight.Parent = decal

	task.delay(duration * 0.7, function()
		if decal.Parent then
			TweenService:Create(decal, TweenInfo.new(
				duration * 0.3, Enum.EasingStyle.Linear
			), { Transparency = 1 }):Play()
		end
	end)
	cleanup(decal, duration + 0.5)

	-- 5) Ледяные частицы (sparkle burst)
	local iceAnchor = makeAnchor(origin, Vector3.new(radius, 3, radius))

	local iceParticles = Instance.new("ParticleEmitter")
	iceParticles.Name = "VFX_Ice"
	iceParticles.Texture = PARTICLE_TEXTURE
	iceParticles.Color = ColorSequence.new(iceCyan, iceBlue)
	iceParticles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.3, 2),
		NumberSequenceKeypoint.new(1, 0),
	})
	iceParticles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	iceParticles.Lifetime = NumberRange.new(0.5, 1.5)
	iceParticles.Speed = NumberRange.new(3, 12)
	iceParticles.SpreadAngle = Vector2.new(180, 60)
	iceParticles.Rate = 0
	iceParticles.RotSpeed = NumberRange.new(-90, 90)
	iceParticles.LightEmission = 0.7
	iceParticles.LightInfluence = 0.2
	iceParticles.Parent = iceAnchor

	iceParticles:Emit(40)

	cleanup(iceAnchor, 3)

	-- 6) Ледяные столбы/осколки вокруг зоны
	for i = 1, 10 do
		local angle = (i / 10) * math.pi * 2
		local dist = radius * 0.3 + math.random() * radius * 0.6
		local shardPos = origin + Vector3.new(
			math.cos(angle) * dist,
			0,
			math.sin(angle) * dist
		)

		local shard = Instance.new("Part")
		shard.Name = "VFX_IceShard"
		shard.Anchored = true
		shard.CanCollide = false
		shard.CanQuery = false
		shard.CanTouch = false
		shard.Material = Enum.Material.Ice
		shard.Color = iceCyan
		shard.Transparency = 0.1
		local w = 0.4 + math.random() * 0.8
		local h = 1.5 + math.random() * 3
		shard.Size = Vector3.new(w, h, w)
		shard.CFrame = CFrame.new(shardPos.X, shardPos.Y - h * 0.5, shardPos.Z)
			* CFrame.Angles(
				math.rad(math.random(-15, 15)),
				math.rad(math.random(0, 360)),
				math.rad(math.random(-15, 15))
			)
		shard.Parent = getVfxFolder()

		-- Вырастает из земли
		TweenService:Create(shard, TweenInfo.new(
			0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out
		), {
			CFrame = CFrame.new(shardPos.X, shardPos.Y + h * 0.5, shardPos.Z)
				* shard.CFrame.Rotation,
		}):Play()

		-- Тает к концу заморозки
		task.delay(duration * 0.65, function()
			if shard.Parent then
				TweenService:Create(shard, TweenInfo.new(
					duration * 0.35, Enum.EasingStyle.Linear
				), {
					Transparency = 1,
					Size = Vector3.new(w * 0.3, h * 0.5, w * 0.3),
				}):Play()
			end
		end)

		cleanup(shard, duration + 0.5)
	end
end

----------------------------------------------------------------
-- Poison Nova
----------------------------------------------------------------

function AbilityVFX.PoisonNova(origin: Vector3, radius: number)
	log("PoisonNova at (%.1f, %.1f, %.1f) r=%d", origin.X, origin.Y, origin.Z, radius)

	local poisonGreen = Color3.fromRGB(80, 220, 50)
	local poisonDark = Color3.fromRGB(40, 150, 20)
	local poisonYellow = Color3.fromRGB(160, 230, 50)

	-- 1) Главное расширяющееся кольцо
	makeExpandingRing(origin, poisonGreen, radius, 0.5, 0.5, 2)

	-- 2) Внутреннее кольцо
	task.delay(0.05, function()
		makeExpandingRing(origin, poisonDark, radius * 0.6, 0.4, 0.4, 1)
	end)

	-- 3) Зелёная вспышка
	makeBigFlash(origin, poisonGreen, 3, 4, 0.4)

	-- 4) Зелёный декал на земле (живёт 3 сек)
	local lifetime = 3.0
	local decal = Instance.new("Part")
	decal.Name = "VFX_PoisonZone"
	decal.Shape = Enum.PartType.Cylinder
	decal.Anchored = true
	decal.CanCollide = false
	decal.CanQuery = false
	decal.CanTouch = false
	decal.Material = Enum.Material.Neon
	decal.Color = poisonDark
	decal.Transparency = 0.5
	decal.Size = Vector3.new(0.3, radius * 2, radius * 2)
	decal.CFrame = CFrame.new(origin.X, origin.Y - 0.2, origin.Z)
		* CFrame.Angles(0, 0, math.rad(90))
	decal.Parent = getVfxFolder()

	task.delay(lifetime * 0.6, function()
		if decal.Parent then
			TweenService:Create(decal, TweenInfo.new(
				lifetime * 0.4, Enum.EasingStyle.Linear
			), { Transparency = 1 }):Play()
		end
	end)
	cleanup(decal, lifetime + 0.2)

	-- 5) Ядовитое облако частиц (lingering)
	local cloudAnchor = makeAnchor(origin, Vector3.new(radius * 1.5, 4, radius * 1.5))

	local cloud = Instance.new("ParticleEmitter")
	cloud.Name = "VFX_PoisonCloud"
	cloud.Texture = SMOKE_TEXTURE
	cloud.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, poisonGreen),
		ColorSequenceKeypoint.new(0.5, poisonYellow),
		ColorSequenceKeypoint.new(1, poisonDark),
	})
	cloud.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 4),
		NumberSequenceKeypoint.new(0.5, 7),
		NumberSequenceKeypoint.new(1, 9),
	})
	cloud.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.4),
		NumberSequenceKeypoint.new(0.5, 0.6),
		NumberSequenceKeypoint.new(1, 1),
	})
	cloud.Lifetime = NumberRange.new(1.0, 2.0)
	cloud.Speed = NumberRange.new(2, 6)
	cloud.SpreadAngle = Vector2.new(180, 50)
	cloud.Acceleration = Vector3.new(0, 3, 0)
	cloud.Rate = 20
	cloud.RotSpeed = NumberRange.new(-30, 30)
	cloud.LightEmission = 0.4
	cloud.LightInfluence = 0.3
	cloud.Parent = cloudAnchor

	-- Burst + lingering
	cloud:Emit(30)

	-- 6) Капающие частицы (drips)
	local drips = Instance.new("ParticleEmitter")
	drips.Name = "VFX_PoisonDrips"
	drips.Texture = PARTICLE_TEXTURE
	drips.Color = ColorSequence.new(poisonGreen, poisonYellow)
	drips.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.6),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	drips.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	drips.Lifetime = NumberRange.new(0.5, 1.2)
	drips.Speed = NumberRange.new(1, 3)
	drips.Acceleration = Vector3.new(0, -15, 0)
	drips.SpreadAngle = Vector2.new(180, 180)
	drips.Rate = 12
	drips.LightEmission = 0.5
	drips.LightInfluence = 0.2
	drips.Parent = cloudAnchor

	-- Отключаем continuous emission через 1.5 сек
	task.delay(1.5, function()
		cloud.Rate = 0
		drips.Rate = 0
	end)

	cleanup(cloudAnchor, lifetime + 1)

	-- 7) Пузыри яда (маленькие зелёные шарики поднимаются)
	for i = 1, 6 do
		local angle = (i / 6) * math.pi * 2 + math.random() * 0.8
		local dist = 2 + math.random() * (radius * 0.5)
		local bubblePos = origin + Vector3.new(
			math.cos(angle) * dist,
			0.5,
			math.sin(angle) * dist
		)

		local bubble = Instance.new("Part")
		bubble.Name = "VFX_PoisonBubble"
		bubble.Shape = Enum.PartType.Ball
		bubble.Anchored = true
		bubble.CanCollide = false
		bubble.CanQuery = false
		bubble.CanTouch = false
		bubble.Material = Enum.Material.Neon
		bubble.Color = poisonGreen
		bubble.Transparency = 0.3
		local sz = 0.5 + math.random() * 0.8
		bubble.Size = Vector3.new(sz, sz, sz)
		bubble.CFrame = CFrame.new(bubblePos)
		bubble.Parent = getVfxFolder()

		TweenService:Create(bubble, TweenInfo.new(
			1.0 + math.random() * 0.5,
			Enum.EasingStyle.Sine,
			Enum.EasingDirection.Out
		), {
			CFrame = CFrame.new(bubblePos + Vector3.new(0, 4 + math.random() * 3, 0)),
			Size = Vector3.new(sz * 1.5, sz * 1.5, sz * 1.5),
			Transparency = 1,
		}):Play()

		cleanup(bubble, 2)
	end
end

----------------------------------------------------------------
-- Echo Slam
----------------------------------------------------------------

function AbilityVFX.EchoSlam(origin: Vector3, radius: number, enemyCount: number)
	log("EchoSlam at (%.1f, %.1f, %.1f) r=%d enemies=%d", origin.X, origin.Y, origin.Z, radius, enemyCount)

	local slamOrange = Color3.fromRGB(230, 160, 50)
	local slamBrown = Color3.fromRGB(180, 110, 40)
	local slamYellow = Color3.fromRGB(255, 200, 80)

	-- Скейлим радиус от числа врагов
	local vfxRadius = radius + math.min(enemyCount * 0.5, 10)

	-- 1) Главная ударная волна
	makeExpandingRing(origin, slamOrange, vfxRadius, 0.4, 0.4, 3)

	-- 2) Второе кольцо (delayed)
	task.delay(0.08, function()
		makeExpandingRing(origin, slamBrown, vfxRadius * 0.6, 0.35, 0.3, 2)
	end)

	-- 3) Вспышка удара
	makeBigFlash(origin, slamYellow, 5, 6, 0.4)

	-- 4) Земляной декал (трещина)
	local crackDecal = Instance.new("Part")
	crackDecal.Name = "VFX_EchoCrack"
	crackDecal.Shape = Enum.PartType.Cylinder
	crackDecal.Anchored = true
	crackDecal.CanCollide = false
	crackDecal.CanQuery = false
	crackDecal.CanTouch = false
	crackDecal.Material = Enum.Material.Slate
	crackDecal.Color = slamBrown
	crackDecal.Transparency = 0.2
	local crackR = radius * 0.7
	crackDecal.Size = Vector3.new(0.4, crackR * 2, crackR * 2)
	crackDecal.CFrame = CFrame.new(origin.X, origin.Y - 0.3, origin.Z)
		* CFrame.Angles(0, 0, math.rad(90))
	crackDecal.Parent = getVfxFolder()

	task.delay(0.8, function()
		if crackDecal.Parent then
			TweenService:Create(crackDecal, TweenInfo.new(
				0.5, Enum.EasingStyle.Linear
			), { Transparency = 1 }):Play()
		end
	end)
	cleanup(crackDecal, 1.5)

	-- 5) Пыль и обломки (частицы)
	local dustAnchor = makeAnchor(origin, Vector3.new(3, 3, 3))

	local dust = Instance.new("ParticleEmitter")
	dust.Name = "VFX_EchoDust"
	dust.Texture = SMOKE_TEXTURE
	dust.Color = ColorSequence.new(slamOrange, slamBrown)
	dust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 2),
		NumberSequenceKeypoint.new(0.5, 4),
		NumberSequenceKeypoint.new(1, 6),
	})
	dust.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(0.6, 0.5),
		NumberSequenceKeypoint.new(1, 1),
	})
	dust.Lifetime = NumberRange.new(0.5, 1.2)
	dust.Speed = NumberRange.new(10, 30)
	dust.SpreadAngle = Vector2.new(180, 40)
	dust.Rate = 0
	dust.RotSpeed = NumberRange.new(-60, 60)
	dust.LightEmission = 0.3
	dust.LightInfluence = 0.5
	dust.Parent = dustAnchor

	-- Больше врагов = больше частиц
	local particleCount = 20 + math.min(enemyCount * 4, 50)
	dust:Emit(particleCount)

	cleanup(dustAnchor, 2)

	-- 6) Каменные обломки (Part'ы вылетают вверх)
	local rockCount = math.min(5 + enemyCount, 14)
	for i = 1, rockCount do
		local angle = (i / rockCount) * math.pi * 2 + math.random() * 0.5
		local dist = 1.5 + math.random() * (radius * 0.5)
		local rockPos = origin + Vector3.new(
			math.cos(angle) * dist,
			0.3,
			math.sin(angle) * dist
		)

		local rock = Instance.new("Part")
		rock.Name = "VFX_Rock"
		rock.Anchored = true
		rock.CanCollide = false
		rock.CanQuery = false
		rock.CanTouch = false
		rock.Material = Enum.Material.Slate
		rock.Color = Color3.fromRGB(
			120 + math.random(0, 60),
			80 + math.random(0, 40),
			40 + math.random(0, 20)
		)
		local sz = 0.5 + math.random() * 0.8
		rock.Size = Vector3.new(sz, sz, sz)
		rock.CFrame = CFrame.new(rockPos)
			* CFrame.Angles(
				math.rad(math.random(0, 360)),
				math.rad(math.random(0, 360)),
				math.rad(math.random(0, 360))
			)
		rock.Parent = getVfxFolder()

		local peakY = 4 + math.random() * 6
		-- Вверх
		TweenService:Create(rock, TweenInfo.new(
			0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
		), {
			CFrame = rock.CFrame + Vector3.new(0, peakY, 0),
		}):Play()

		-- Вниз + fade
		task.delay(0.25, function()
			if rock.Parent then
				TweenService:Create(rock, TweenInfo.new(
					0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In
				), {
					CFrame = rock.CFrame + Vector3.new(0, -peakY * 0.7, 0),
					Transparency = 0.7,
				}):Play()
			end
		end)

		cleanup(rock, 1.2)
	end
end

----------------------------------------------------------------
-- Whirlwind
----------------------------------------------------------------

function AbilityVFX.Whirlwind(origin: Vector3, radius: number)
	log("Whirlwind at (%.1f, %.1f, %.1f) r=%d", origin.X, origin.Y, origin.Z, radius)

	local windBlue = Color3.fromRGB(160, 190, 230)
	local windWhite = Color3.fromRGB(210, 220, 240)

	-- 1) Расширяющееся кольцо
	makeExpandingRing(origin, windBlue, radius, 0.5, 0.4, 1.5)

	-- 2) Вихревые частицы
	local windAnchor = makeAnchor(origin, Vector3.new(radius * 2, 5, radius * 2))

	local windParticles = Instance.new("ParticleEmitter")
	windParticles.Name = "VFX_Wind"
	windParticles.Texture = SMOKE_TEXTURE
	windParticles.Color = ColorSequence.new(windBlue, windWhite)
	windParticles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.5),
		NumberSequenceKeypoint.new(0.4, 3),
		NumberSequenceKeypoint.new(1, 1),
	})
	windParticles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.5),
		NumberSequenceKeypoint.new(1, 1),
	})
	windParticles.Lifetime = NumberRange.new(0.3, 0.8)
	windParticles.Speed = NumberRange.new(8, 20)
	windParticles.SpreadAngle = Vector2.new(180, 50)
	windParticles.Rate = 0
	windParticles.RotSpeed = NumberRange.new(-300, 300)
	windParticles.LightEmission = 0.3
	windParticles.LightInfluence = 0.5
	windParticles.Parent = windAnchor

	windParticles:Emit(35)

	cleanup(windAnchor, 2)

	-- 3) Вращающиеся ветровые дуги
	local arcCount = 8
	local spinDuration = 0.8

	for i = 1, arcCount do
		local startAngle = (i / arcCount) * math.pi * 2
		local arcDist = radius * 0.4 + math.random() * (radius * 0.4)
		local arcHeight = 0.5 + math.random() * 4

		local arc = Instance.new("Part")
		arc.Name = "VFX_WindArc"
		arc.Anchored = true
		arc.CanCollide = false
		arc.CanQuery = false
		arc.CanTouch = false
		arc.Material = Enum.Material.Neon
		arc.Color = windBlue
		arc.Transparency = 0.3
		arc.Size = Vector3.new(0.4, 0.4, 2.5 + math.random() * 2)
		arc.Parent = getVfxFolder()

		local totalRotation = math.pi * (3 + math.random() * 2)

		task.spawn(function()
			local startTime = os.clock()
			local conn: RBXScriptConnection? = nil
			conn = RunService.Heartbeat:Connect(function()
				local elapsed = os.clock() - startTime
				if elapsed > spinDuration or not arc.Parent then
					if conn then conn:Disconnect(); conn = nil end
					if arc.Parent then arc:Destroy() end
					return
				end
				local t = elapsed / spinDuration
				local angle = startAngle + totalRotation * t
				local currentDist = arcDist * (1 - t * 0.2)
				local pos = origin + Vector3.new(
					math.cos(angle) * currentDist,
					arcHeight * (1 - t * 0.3),
					math.sin(angle) * currentDist
				)
				arc.CFrame = CFrame.lookAt(pos, origin) * CFrame.Angles(0, math.rad(90), 0)
				arc.Transparency = 0.3 + t * 0.7
			end)
		end)
	end

	-- 4) Центральный столб воздуха (полупрозрачный цилиндр)
	local pillar = Instance.new("Part")
	pillar.Name = "VFX_WindPillar"
	pillar.Shape = Enum.PartType.Cylinder
	pillar.Anchored = true
	pillar.CanCollide = false
	pillar.CanQuery = false
	pillar.CanTouch = false
	pillar.Material = Enum.Material.ForceField
	pillar.Color = windBlue
	pillar.Transparency = 0.7
	pillar.Size = Vector3.new(8, radius * 1.5, radius * 1.5)
	pillar.CFrame = CFrame.new(origin.X, origin.Y + 4, origin.Z)
	pillar.Parent = getVfxFolder()

	TweenService:Create(pillar, TweenInfo.new(
		0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Size = Vector3.new(12, radius * 0.5, radius * 0.5),
		Transparency = 1,
	}):Play()

	cleanup(pillar, 1)
end

----------------------------------------------------------------
-- Heal Pulse
----------------------------------------------------------------

function AbilityVFX.HealPulse(character: Model?)
	if not character then return end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then return end

	local pos = hrp.Position
	log("HealPulse for %s", character.Name)

	local healGreen = Color3.fromRGB(80, 255, 120)
	local healWhite = Color3.fromRGB(200, 255, 210)

	-- 1) Зелёная светящаяся сфера вокруг игрока
	local glow = Instance.new("Part")
	glow.Name = "VFX_HealGlow"
	glow.Shape = Enum.PartType.Ball
	glow.Anchored = true
	glow.CanCollide = false
	glow.CanQuery = false
	glow.CanTouch = false
	glow.Material = Enum.Material.Neon
	glow.Color = healGreen
	glow.Transparency = 0.4
	glow.Size = Vector3.new(7, 7, 7)
	glow.CFrame = CFrame.new(pos)
	glow.Parent = getVfxFolder()

	local healLight = Instance.new("PointLight")
	healLight.Brightness = 4
	healLight.Color = healGreen
	healLight.Range = 20
	healLight.Parent = glow

	TweenService:Create(glow, TweenInfo.new(
		1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Size = Vector3.new(12, 12, 12),
		Transparency = 1,
	}):Play()

	TweenService:Create(healLight, TweenInfo.new(
		1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Brightness = 0,
	}):Play()

	-- 2) Восходящие частицы (лечение)
	local healParticles = Instance.new("ParticleEmitter")
	healParticles.Name = "VFX_HealUp"
	healParticles.Texture = PARTICLE_TEXTURE
	healParticles.Color = ColorSequence.new(healGreen, healWhite)
	healParticles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 1.5),
		NumberSequenceKeypoint.new(1, 0),
	})
	healParticles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.6, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	healParticles.Lifetime = NumberRange.new(0.5, 1.2)
	healParticles.Speed = NumberRange.new(5, 12)
	healParticles.SpreadAngle = Vector2.new(30, 15)
	healParticles.EmissionDirection = Enum.NormalId.Top
	healParticles.Rate = 0
	healParticles.RotSpeed = NumberRange.new(-60, 60)
	healParticles.LightEmission = 0.8
	healParticles.LightInfluence = 0.1
	healParticles.Parent = glow

	healParticles:Emit(30)

	cleanup(glow, 2.5)

	-- 3) Кольцо лечения (расширяется от игрока)
	makeExpandingRing(pos, healGreen, 8, 0.5, 0.4, 1)

	-- 4) Кресты «+» (символ лечения)
	for _, offset in ipairs({
		Vector3.new(2, 1, 0),
		Vector3.new(-2, 1.5, 0),
		Vector3.new(0, 1, 2),
		Vector3.new(0, 2, -2),
	}) do
		-- Горизонтальная палочка
		local hBar = Instance.new("Part")
		hBar.Name = "VFX_HealCross_H"
		hBar.Anchored = true
		hBar.CanCollide = false
		hBar.CanQuery = false
		hBar.CanTouch = false
		hBar.Material = Enum.Material.Neon
		hBar.Color = healWhite
		hBar.Transparency = 0.1
		hBar.Size = Vector3.new(1.6, 0.4, 0.4)
		hBar.CFrame = CFrame.new(pos + offset)
		hBar.Parent = getVfxFolder()

		-- Вертикальная палочка
		local vBar = Instance.new("Part")
		vBar.Name = "VFX_HealCross_V"
		vBar.Anchored = true
		vBar.CanCollide = false
		vBar.CanQuery = false
		vBar.CanTouch = false
		vBar.Material = Enum.Material.Neon
		vBar.Color = healWhite
		vBar.Transparency = 0.1
		vBar.Size = Vector3.new(0.4, 1.6, 0.4)
		vBar.CFrame = CFrame.new(pos + offset)
		vBar.Parent = getVfxFolder()

		-- Поднимаются вверх и растворяются
		local rise = Vector3.new(0, 5 + math.random() * 3, 0)
		TweenService:Create(hBar, TweenInfo.new(
			1.0, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
		), {
			CFrame = hBar.CFrame + rise,
			Transparency = 1,
			Size = Vector3.new(0.8, 0.2, 0.2),
		}):Play()

		TweenService:Create(vBar, TweenInfo.new(
			1.0, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
		), {
			CFrame = vBar.CFrame + rise,
			Transparency = 1,
			Size = Vector3.new(0.2, 0.8, 0.2),
		}):Play()

		cleanup(hBar, 1.5)
		cleanup(vBar, 1.5)
	end
end

return AbilityVFX
