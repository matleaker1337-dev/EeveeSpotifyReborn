--!strict
--[[
	AbilityVFX (server) -- Patch 19
	===============================
	Серверные визуальные эффекты (VFX) для всех способностей.
	Создаёт Part-based + ParticleEmitter + Light эффекты прямо в Workspace,
	реплицируемые автоматически на клиент.

	Каждая способность получает свой визуал:
		- Fireball     : взрыв (огненная вспышка + расширяющееся кольцо + частицы)
		- TimeLock     : ледяной импульс (голубое кольцо + заморозка на врагах)
		- PoisonNova   : ядовитое облако (зелёное кольцо + зелёные частицы)
		- EchoSlam     : ударная волна (оранжевое кольцо + земляной удар)
		- Whirlwind    : вихрь (вращающиеся части вокруг игрока)
		- HealPulse    : лечение (зелёное свечение + поднимающиеся частицы)

	Все эффекты самоуничтожаются через заданное время.

	API:
		AbilityVFX.FireballExplosion(position, radius)
		AbilityVFX.TimeLockPulse(origin, radius, duration)
		AbilityVFX.PoisonNova(origin, radius)
		AbilityVFX.EchoSlam(origin, radius, enemyCount)
		AbilityVFX.Whirlwind(origin, radius)
		AbilityVFX.HealPulse(character)
]]

local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AbilityVFX = {}

local VFX_FOLDER_NAME = "AbilityVFX"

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

----------------------------------------------------------------
-- Утилиты создания эффектов
----------------------------------------------------------------

local function makeRing(center: Vector3, color: Color3, radius: number, lifetime: number)
	local ring = Instance.new("Part")
	ring.Name = "VFX_Ring"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Transparency = 0.3
	ring.Size = Vector3.new(0.5, 1, 1)
	ring.CFrame = CFrame.new(center.X, center.Y + 0.5, center.Z)
		* CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = getVfxFolder()

	local targetDiam = radius * 2
	TweenService:Create(ring, TweenInfo.new(
		lifetime * 0.6,
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.Out
	), {
		Size = Vector3.new(0.5, targetDiam, targetDiam),
		Transparency = 0.8,
	}):Play()

	task.delay(lifetime * 0.6, function()
		if ring.Parent then
			TweenService:Create(ring, TweenInfo.new(
				lifetime * 0.4,
				Enum.EasingStyle.Linear
			), {
				Transparency = 1,
			}):Play()
		end
	end)

	task.delay(lifetime, function()
		if ring.Parent then ring:Destroy() end
	end)

	return ring
end

local function makeFlash(center: Vector3, color: Color3, range: number, lifetime: number)
	local flash = Instance.new("Part")
	flash.Name = "VFX_Flash"
	flash.Shape = Enum.PartType.Ball
	flash.Anchored = true
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CanTouch = false
	flash.Material = Enum.Material.Neon
	flash.Color = color
	flash.Transparency = 0.5
	flash.Size = Vector3.new(2, 2, 2)
	flash.CFrame = CFrame.new(center)
	flash.Parent = getVfxFolder()

	local light = Instance.new("PointLight")
	light.Brightness = 3
	light.Color = color
	light.Range = range
	light.Parent = flash

	TweenService:Create(flash, TweenInfo.new(
		lifetime,
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.Out
	), {
		Size = Vector3.new(range * 0.5, range * 0.5, range * 0.5),
		Transparency = 1,
	}):Play()

	TweenService:Create(light, TweenInfo.new(
		lifetime,
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.Out
	), {
		Brightness = 0,
	}):Play()

	task.delay(lifetime, function()
		if flash.Parent then flash:Destroy() end
	end)

	return flash
end

local function makeParticleBurst(parent: BasePart, color1: Color3, color2: Color3, count: number, lifetime: number)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "VFX_Particles"
	emitter.Color = ColorSequence.new(color1, color2)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.5),
		NumberSequenceKeypoint.new(0.5, 2.5),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(0.7, 0.5),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.4, lifetime)
	emitter.Speed = NumberRange.new(8, 20)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.RotSpeed = NumberRange.new(-120, 120)
	emitter.LightEmission = 0.8
	emitter.LightInfluence = 0.3
	emitter.Parent = parent

	emitter:Emit(count)

	task.delay(lifetime + 0.5, function()
		if emitter.Parent then emitter:Destroy() end
	end)

	return emitter
end

local function makeGroundDecal(center: Vector3, color: Color3, radius: number, lifetime: number)
	local decal = Instance.new("Part")
	decal.Name = "VFX_GroundDecal"
	decal.Shape = Enum.PartType.Cylinder
	decal.Anchored = true
	decal.CanCollide = false
	decal.CanQuery = false
	decal.CanTouch = false
	decal.Material = Enum.Material.Neon
	decal.Color = color
	decal.Transparency = 0.4
	decal.Size = Vector3.new(0.3, radius * 2, radius * 2)
	decal.CFrame = CFrame.new(center.X, center.Y - 0.3, center.Z)
		* CFrame.Angles(0, 0, math.rad(90))
	decal.Parent = getVfxFolder()

	task.delay(lifetime * 0.6, function()
		if decal.Parent then
			TweenService:Create(decal, TweenInfo.new(
				lifetime * 0.4,
				Enum.EasingStyle.Linear
			), {
				Transparency = 1,
			}):Play()
		end
	end)

	task.delay(lifetime, function()
		if decal.Parent then decal:Destroy() end
	end)

	return decal
end

----------------------------------------------------------------
-- Fireball Explosion
----------------------------------------------------------------

function AbilityVFX.FireballExplosion(position: Vector3, radius: number)
	local lifetime = 1.2

	-- Fire flash
	makeFlash(
		position,
		Color3.fromRGB(255, 100, 30),
		radius * 2.5,
		0.5
	)

	-- Expanding shockwave ring
	makeRing(
		position,
		Color3.fromRGB(255, 140, 40),
		radius * 1.5,
		0.6
	)

	-- Secondary inner ring
	makeRing(
		position,
		Color3.fromRGB(255, 80, 20),
		radius * 0.8,
		0.4
	)

	-- Fire particles
	local particleAnchor = Instance.new("Part")
	particleAnchor.Name = "VFX_FireParticles"
	particleAnchor.Anchored = true
	particleAnchor.CanCollide = false
	particleAnchor.CanQuery = false
	particleAnchor.CanTouch = false
	particleAnchor.Transparency = 1
	particleAnchor.Size = Vector3.new(1, 1, 1)
	particleAnchor.CFrame = CFrame.new(position)
	particleAnchor.Parent = getVfxFolder()

	makeParticleBurst(
		particleAnchor,
		Color3.fromRGB(255, 180, 50),
		Color3.fromRGB(255, 60, 10),
		40,
		lifetime
	)

	-- Smoke particles (darker, longer lasting)
	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "VFX_Smoke"
	smoke.Color = ColorSequence.new(
		Color3.fromRGB(80, 60, 40),
		Color3.fromRGB(30, 25, 20)
	)
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 2),
		NumberSequenceKeypoint.new(0.5, 5),
		NumberSequenceKeypoint.new(1, 8),
	})
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.4),
		NumberSequenceKeypoint.new(0.5, 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Lifetime = NumberRange.new(0.8, 1.5)
	smoke.Speed = NumberRange.new(4, 12)
	smoke.SpreadAngle = Vector2.new(180, 80)
	smoke.Rate = 0
	smoke.RotSpeed = NumberRange.new(-60, 60)
	smoke.LightEmission = 0
	smoke.LightInfluence = 1
	smoke.Parent = particleAnchor

	smoke:Emit(20)

	task.delay(lifetime + 1, function()
		if particleAnchor.Parent then particleAnchor:Destroy() end
	end)
end

----------------------------------------------------------------
-- Time Lock Pulse (Freeze AoE)
----------------------------------------------------------------

function AbilityVFX.TimeLockPulse(origin: Vector3, radius: number, duration: number)
	local iceBlue = Color3.fromRGB(120, 200, 255)
	local iceCyan = Color3.fromRGB(180, 240, 255)

	-- Main expanding ice ring
	makeRing(origin, iceBlue, radius, 0.8)

	-- Secondary frost ring
	task.delay(0.1, function()
		makeRing(origin, iceCyan, radius * 0.7, 0.6)
	end)

	-- Central flash
	makeFlash(origin, iceCyan, radius * 0.6, 0.4)

	-- Ice ground decal showing AoE zone
	local zoneDecal = makeGroundDecal(origin, iceBlue, radius, duration)
	zoneDecal.Transparency = 0.7

	-- Ice crystal particles
	local particleAnchor = Instance.new("Part")
	particleAnchor.Name = "VFX_IceParticles"
	particleAnchor.Anchored = true
	particleAnchor.CanCollide = false
	particleAnchor.CanQuery = false
	particleAnchor.CanTouch = false
	particleAnchor.Transparency = 1
	particleAnchor.Size = Vector3.new(radius * 2, 2, radius * 2)
	particleAnchor.CFrame = CFrame.new(origin)
	particleAnchor.Parent = getVfxFolder()

	local iceParticles = Instance.new("ParticleEmitter")
	iceParticles.Name = "VFX_Ice"
	iceParticles.Color = ColorSequence.new(iceCyan, iceBlue)
	iceParticles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(0.3, 1.2),
		NumberSequenceKeypoint.new(1, 0),
	})
	iceParticles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.6, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	iceParticles.Lifetime = NumberRange.new(0.6, 1.5)
	iceParticles.Speed = NumberRange.new(2, 8)
	iceParticles.SpreadAngle = Vector2.new(180, 30)
	iceParticles.Rate = 0
	iceParticles.RotSpeed = NumberRange.new(-90, 90)
	iceParticles.LightEmission = 0.6
	iceParticles.LightInfluence = 0.3
	iceParticles.Parent = particleAnchor

	iceParticles:Emit(30)

	-- Floating ice shards (small parts rising up)
	for i = 1, 8 do
		local angle = (i / 8) * math.pi * 2
		local dist = radius * 0.4 + math.random() * radius * 0.5
		local shardPos = origin + Vector3.new(
			math.cos(angle) * dist,
			0.5,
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
		shard.Transparency = 0.2
		local sz = 0.3 + math.random() * 0.7
		shard.Size = Vector3.new(sz, sz * 2.5, sz)
		shard.CFrame = CFrame.new(shardPos) * CFrame.Angles(
			math.rad(math.random(-20, 20)),
			math.rad(math.random(0, 360)),
			math.rad(math.random(-20, 20))
		)
		shard.Parent = getVfxFolder()

		-- Rise up and fade
		TweenService:Create(shard, TweenInfo.new(
			0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out
		), {
			CFrame = shard.CFrame + Vector3.new(0, 1.5 + math.random() * 2, 0),
		}):Play()

		-- Fade after freeze duration ends
		task.delay(duration * 0.7, function()
			if shard.Parent then
				TweenService:Create(shard, TweenInfo.new(
					duration * 0.3, Enum.EasingStyle.Linear
				), {
					Transparency = 1,
				}):Play()
			end
		end)

		task.delay(duration + 0.5, function()
			if shard.Parent then shard:Destroy() end
		end)
	end

	task.delay(duration + 1, function()
		if particleAnchor.Parent then particleAnchor:Destroy() end
	end)
end

----------------------------------------------------------------
-- Poison Nova
----------------------------------------------------------------

function AbilityVFX.PoisonNova(origin: Vector3, radius: number)
	local poisonGreen = Color3.fromRGB(100, 220, 60)
	local poisonDark = Color3.fromRGB(60, 160, 30)
	local lifetime = 2.5

	-- Main poison ring
	makeRing(origin, poisonGreen, radius, 0.8)

	-- Inner ring
	task.delay(0.05, function()
		makeRing(origin, poisonDark, radius * 0.6, 0.6)
	end)

	-- Flash
	makeFlash(origin, poisonGreen, radius * 0.4, 0.3)

	-- Poison ground zone
	makeGroundDecal(origin, poisonDark, radius, lifetime)

	-- Poison cloud particles
	local particleAnchor = Instance.new("Part")
	particleAnchor.Name = "VFX_PoisonCloud"
	particleAnchor.Anchored = true
	particleAnchor.CanCollide = false
	particleAnchor.CanQuery = false
	particleAnchor.CanTouch = false
	particleAnchor.Transparency = 1
	particleAnchor.Size = Vector3.new(radius * 2, 3, radius * 2)
	particleAnchor.CFrame = CFrame.new(origin)
	particleAnchor.Parent = getVfxFolder()

	-- Green toxic particles burst
	makeParticleBurst(
		particleAnchor,
		poisonGreen,
		poisonDark,
		35,
		lifetime
	)

	-- Lingering poison cloud
	local cloud = Instance.new("ParticleEmitter")
	cloud.Name = "VFX_PoisonMist"
	cloud.Color = ColorSequence.new(poisonGreen, poisonDark)
	cloud.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 3),
		NumberSequenceKeypoint.new(0.5, 5),
		NumberSequenceKeypoint.new(1, 6),
	})
	cloud.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.6),
		NumberSequenceKeypoint.new(0.5, 0.75),
		NumberSequenceKeypoint.new(1, 1),
	})
	cloud.Lifetime = NumberRange.new(1.0, 2.0)
	cloud.Speed = NumberRange.new(1, 4)
	cloud.SpreadAngle = Vector2.new(180, 40)
	cloud.Rate = 15
	cloud.RotSpeed = NumberRange.new(-40, 40)
	cloud.LightEmission = 0.3
	cloud.LightInfluence = 0.5
	cloud.Parent = particleAnchor

	-- Drip particles (falling down)
	local drips = Instance.new("ParticleEmitter")
	drips.Name = "VFX_PoisonDrips"
	drips.Color = ColorSequence.new(poisonGreen)
	drips.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.4),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	drips.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	drips.Lifetime = NumberRange.new(0.5, 1.0)
	drips.Speed = NumberRange.new(0, 2)
	drips.Acceleration = Vector3.new(0, -10, 0)
	drips.SpreadAngle = Vector2.new(180, 180)
	drips.Rate = 10
	drips.LightEmission = 0.5
	drips.Parent = particleAnchor

	-- Stop emitting after a short time, then cleanup
	task.delay(lifetime * 0.6, function()
		cloud.Rate = 0
		drips.Rate = 0
	end)

	task.delay(lifetime + 1, function()
		if particleAnchor.Parent then particleAnchor:Destroy() end
	end)
end

----------------------------------------------------------------
-- Echo Slam
----------------------------------------------------------------

function AbilityVFX.EchoSlam(origin: Vector3, radius: number, enemyCount: number)
	local slamOrange = Color3.fromRGB(220, 150, 60)
	local slamBrown = Color3.fromRGB(160, 100, 40)
	local lifetime = 1.0

	-- Main shockwave ring (bigger with more enemies)
	local scaledRadius = radius + math.min(enemyCount * 0.5, 10)
	makeRing(origin, slamOrange, scaledRadius, 0.7)

	-- Secondary ring
	task.delay(0.05, function()
		makeRing(origin, slamBrown, scaledRadius * 0.5, 0.5)
	end)

	-- Ground impact flash
	makeFlash(origin, slamOrange, radius * 0.8, 0.3)

	-- Ground crack decal
	makeGroundDecal(origin, slamBrown, radius * 0.8, lifetime)

	-- Impact particles
	local particleAnchor = Instance.new("Part")
	particleAnchor.Name = "VFX_EchoSlamParticles"
	particleAnchor.Anchored = true
	particleAnchor.CanCollide = false
	particleAnchor.CanQuery = false
	particleAnchor.CanTouch = false
	particleAnchor.Transparency = 1
	particleAnchor.Size = Vector3.new(1, 1, 1)
	particleAnchor.CFrame = CFrame.new(origin)
	particleAnchor.Parent = getVfxFolder()

	-- Dirt/debris burst (more particles for more enemies)
	local particleCount = 15 + math.min(enemyCount * 3, 40)
	makeParticleBurst(
		particleAnchor,
		slamOrange,
		slamBrown,
		particleCount,
		lifetime
	)

	-- Ground debris (small rising rocks)
	local rockCount = math.min(4 + enemyCount, 12)
	for i = 1, rockCount do
		local angle = (i / rockCount) * math.pi * 2 + math.random() * 0.5
		local dist = 2 + math.random() * (radius * 0.6)
		local rockPos = origin + Vector3.new(
			math.cos(angle) * dist,
			0.3,
			math.sin(angle) * dist
		)

		local rock = Instance.new("Part")
		rock.Name = "VFX_Debris"
		rock.Anchored = true
		rock.CanCollide = false
		rock.CanQuery = false
		rock.CanTouch = false
		rock.Material = Enum.Material.Slate
		rock.Color = slamBrown
		rock.Transparency = 0
		local sz = 0.4 + math.random() * 0.6
		rock.Size = Vector3.new(sz, sz, sz)
		rock.CFrame = CFrame.new(rockPos) * CFrame.Angles(
			math.rad(math.random(0, 360)),
			math.rad(math.random(0, 360)),
			math.rad(math.random(0, 360))
		)
		rock.Parent = getVfxFolder()

		-- Launch upward
		local peakY = 3 + math.random() * 4
		TweenService:Create(rock, TweenInfo.new(
			0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
		), {
			CFrame = rock.CFrame + Vector3.new(0, peakY, 0),
		}):Play()

		-- Fall back down and fade
		task.delay(0.25, function()
			if rock.Parent then
				TweenService:Create(rock, TweenInfo.new(
					0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In
				), {
					CFrame = rock.CFrame + Vector3.new(0, -peakY * 0.8, 0),
					Transparency = 0.8,
				}):Play()
			end
		end)

		task.delay(lifetime, function()
			if rock.Parent then rock:Destroy() end
		end)
	end

	task.delay(lifetime + 0.5, function()
		if particleAnchor.Parent then particleAnchor:Destroy() end
	end)
end

----------------------------------------------------------------
-- Whirlwind
----------------------------------------------------------------

function AbilityVFX.Whirlwind(origin: Vector3, radius: number)
	local windGray = Color3.fromRGB(200, 210, 230)
	local windBlue = Color3.fromRGB(160, 180, 220)
	local lifetime = 1.0

	-- Expanding ring
	makeRing(origin, windGray, radius, 0.7)

	-- Central wind particles
	local particleAnchor = Instance.new("Part")
	particleAnchor.Name = "VFX_WhirlwindCenter"
	particleAnchor.Anchored = true
	particleAnchor.CanCollide = false
	particleAnchor.CanQuery = false
	particleAnchor.CanTouch = false
	particleAnchor.Transparency = 1
	particleAnchor.Size = Vector3.new(radius * 2, 4, radius * 2)
	particleAnchor.CFrame = CFrame.new(origin)
	particleAnchor.Parent = getVfxFolder()

	-- Wind swirl particles
	local windEmitter = Instance.new("ParticleEmitter")
	windEmitter.Name = "VFX_WindSwirl"
	windEmitter.Color = ColorSequence.new(windGray, windBlue)
	windEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.3, 2),
		NumberSequenceKeypoint.new(1, 0.5),
	})
	windEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.4),
		NumberSequenceKeypoint.new(0.5, 0.6),
		NumberSequenceKeypoint.new(1, 1),
	})
	windEmitter.Lifetime = NumberRange.new(0.3, 0.8)
	windEmitter.Speed = NumberRange.new(6, 15)
	windEmitter.SpreadAngle = Vector2.new(180, 30)
	windEmitter.Rate = 0
	windEmitter.RotSpeed = NumberRange.new(-300, 300)
	windEmitter.LightEmission = 0.3
	windEmitter.LightInfluence = 0.5
	windEmitter.Parent = particleAnchor

	windEmitter:Emit(30)

	-- Orbiting wind arcs (spinning parts around player)
	local arcCount = 6
	for i = 1, arcCount do
		local startAngle = (i / arcCount) * math.pi * 2
		local arcDist = radius * 0.5 + math.random() * (radius * 0.4)
		local arcHeight = 1 + math.random() * 3

		local arc = Instance.new("Part")
		arc.Name = "VFX_WindArc"
		arc.Anchored = true
		arc.CanCollide = false
		arc.CanQuery = false
		arc.CanTouch = false
		arc.Material = Enum.Material.Neon
		arc.Color = windBlue
		arc.Transparency = 0.4
		arc.Size = Vector3.new(0.3, 0.3, 2 + math.random() * 2)
		arc.Parent = getVfxFolder()

		-- Spin around origin
		local totalRotation = math.pi * (2 + math.random() * 2)
		local spinDuration = lifetime * 0.8

		task.spawn(function()
			local startTime = os.clock()
			local conn
			conn = game:GetService("RunService").Heartbeat:Connect(function()
				local elapsed = os.clock() - startTime
				if elapsed > spinDuration or not arc.Parent then
					if conn then conn:Disconnect() end
					if arc.Parent then arc:Destroy() end
					return
				end
				local t = elapsed / spinDuration
				local angle = startAngle + totalRotation * t
				local currentDist = arcDist * (1 - t * 0.3)
				local pos = origin + Vector3.new(
					math.cos(angle) * currentDist,
					arcHeight * (1 - t * 0.5),
					math.sin(angle) * currentDist
				)
				arc.CFrame = CFrame.lookAt(pos, origin) * CFrame.Angles(0, math.rad(90), 0)
				arc.Transparency = 0.4 + t * 0.6
			end)
		end)
	end

	task.delay(lifetime + 0.5, function()
		if particleAnchor.Parent then particleAnchor:Destroy() end
	end)
end

----------------------------------------------------------------
-- Heal Pulse
----------------------------------------------------------------

function AbilityVFX.HealPulse(character: Model?)
	if not character then return end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp or not hrp:IsA("BasePart") then return end

	local healGreen = Color3.fromRGB(100, 255, 140)
	local healWhite = Color3.fromRGB(200, 255, 220)
	local lifetime = 1.5

	-- Glow around player
	local glow = Instance.new("Part")
	glow.Name = "VFX_HealGlow"
	glow.Shape = Enum.PartType.Ball
	glow.Anchored = true
	glow.CanCollide = false
	glow.CanQuery = false
	glow.CanTouch = false
	glow.Material = Enum.Material.Neon
	glow.Color = healGreen
	glow.Transparency = 0.6
	glow.Size = Vector3.new(6, 6, 6)
	glow.CFrame = CFrame.new(hrp.Position)
	glow.Parent = getVfxFolder()

	local healLight = Instance.new("PointLight")
	healLight.Brightness = 2
	healLight.Color = healGreen
	healLight.Range = 16
	healLight.Parent = glow

	-- Expand and fade
	TweenService:Create(glow, TweenInfo.new(
		lifetime,
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.Out
	), {
		Size = Vector3.new(10, 10, 10),
		Transparency = 1,
	}):Play()

	TweenService:Create(healLight, TweenInfo.new(
		lifetime,
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.Out
	), {
		Brightness = 0,
	}):Play()

	-- Rising heal particles
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "VFX_HealParticles"
	emitter.Color = ColorSequence.new(healGreen, healWhite)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(0.5, 1.2),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.7, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.6, 1.2)
	emitter.Speed = NumberRange.new(3, 8)
	emitter.SpreadAngle = Vector2.new(40, 10)
	emitter.Rate = 0
	emitter.RotSpeed = NumberRange.new(-60, 60)
	emitter.LightEmission = 0.7
	emitter.LightInfluence = 0.2
	-- Particles go upward
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Parent = glow

	emitter:Emit(25)

	-- Plus sign particles (cross shape rising up)
	for _, offset in ipairs({
		Vector3.new(1.5, 0, 0), Vector3.new(-1.5, 0, 0),
		Vector3.new(0, 0, 1.5), Vector3.new(0, 0, -1.5),
		Vector3.new(0, 1.5, 0),
	}) do
		local plus = Instance.new("Part")
		plus.Name = "VFX_HealPlus"
		plus.Anchored = true
		plus.CanCollide = false
		plus.CanQuery = false
		plus.CanTouch = false
		plus.Material = Enum.Material.Neon
		plus.Color = healWhite
		plus.Transparency = 0.3
		plus.Size = Vector3.new(0.3, 1.2, 0.3)
		plus.CFrame = CFrame.new(hrp.Position + offset)
		plus.Parent = getVfxFolder()

		TweenService:Create(plus, TweenInfo.new(
			lifetime * 0.8,
			Enum.EasingStyle.Quad,
			Enum.EasingDirection.Out
		), {
			CFrame = plus.CFrame + Vector3.new(0, 5, 0),
			Transparency = 1,
			Size = Vector3.new(0.15, 0.6, 0.15),
		}):Play()

		task.delay(lifetime, function()
			if plus.Parent then plus:Destroy() end
		end)
	end

	task.delay(lifetime + 0.5, function()
		if glow.Parent then glow:Destroy() end
	end)
end

return AbilityVFX
