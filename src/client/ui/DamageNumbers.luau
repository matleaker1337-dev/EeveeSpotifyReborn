--!strict
--[[
	DamageNumbers (client) — Patch 18.2 ("Fortnite-style")
	======================================================
	Floating-text цифры урона над врагом, по которому игрок попал.

	Patch 18.2 редизайн: цифры стали крупнее, ярче, с лёгким «pop-in» масштабом
	на спавне и небольшим случайным X-дрифтом при подъёме — близко к стилю
	damage-чисел в Fortnite/Apex.

	API:
		DamageNumbers.new() -> instance
		instance:Show(part, damage) — спавнит число над Part'ой и анимирует
		instance:Destroy()

	Источник: ремоут `DamageDealt(victimPart, damage, hpLeft, maxHp)`.
	UIController подписывается и зовёт Show.

	Анимация:
		1. Pop-in: scale 0.3 → 1.15 (за POP_DURATION = 0.10s, EasingOut Back)
		2. Settle:        1.15 → 1.0 (за SETTLE_DURATION = 0.10s, EasingOut Quad)
		3. Float + fade:  position += (X-drift, RISE_DISTANCE Y) и transparency → 1
		   (LIFETIME = 0.9s, EasingOut Quad для подъёма, Linear для фейда)

	Несколько чисел могут существовать одновременно (без пула — TextLabel'ы
	гасятся через task.delay → :Destroy()). BillboardGui'и плодятся под одним
	общим хост-Folder'ом в PlayerGui (для дешёвой очистки).
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local Theme = require(script.Parent:WaitForChild("Theme"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

local LIFETIME        = 0.9
local POP_DURATION    = 0.10
local SETTLE_DURATION = 0.10
local START_OFFSET_Y  = 4
local RISE_DISTANCE   = 4
local DRIFT_X_RANGE   = 1.5

-- Размер текста — большой, броский. По осям BillboardGui — 120x60 (под GUI).
local GUI_SIZE_OFFSET   = Vector2.new(120, 60)
local TEXT_SIZE_PX      = 40
local TEXT_COLOR_TOP    = Color3.fromRGB(255, 240, 120) -- светло-жёлтый
local TEXT_COLOR_BOTTOM = Color3.fromRGB(255, 150, 50)  -- оранжевый
local STROKE_COLOR      = Color3.fromRGB(0, 0, 0)
local STROKE_THICKNESS  = 2

----------------------------------------------------------------
-- Класс
----------------------------------------------------------------

local DamageNumbers = {}
DamageNumbers.__index = DamageNumbers

export type DamageNumbers = {
	Show: (self: DamageNumbers, part: Part, damage: number) -> (),
	Destroy: (self: DamageNumbers) -> (),
}

function DamageNumbers.new(): DamageNumbers
	local self = setmetatable({}, DamageNumbers)
	self._host = nil :: Folder?
	local local_player = Players.LocalPlayer
	if local_player then
		local pg = local_player:WaitForChild("PlayerGui")
		local host = Instance.new("Folder")
		host.Name = "DamageNumbers"
		host.Parent = pg
		self._host = host
	end
	return (self :: any) :: DamageNumbers
end

function DamageNumbers:Show(part: Part, damage: number)
	local self = self :: any
	if not part or not part.Parent then return end
	if not self._host then return end

	local gui = Instance.new("BillboardGui")
	gui.Name = "Dmg"
	gui.Adornee = part
	gui.Size = UDim2.fromOffset(GUI_SIZE_OFFSET.X, GUI_SIZE_OFFSET.Y)
	-- Случайный X-офсет, чтобы числа не накладывались при быстрых попаданиях.
	local startOffsetX = (math.random() - 0.5) * DRIFT_X_RANGE
	local startOffsetZ = (math.random() - 0.5) * 0.5
	gui.StudsOffsetWorldSpace = Vector3.new(startOffsetX, START_OFFSET_Y, startOffsetZ)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 200
	gui.Parent = self._host

	local label = Instance.new("TextLabel")
	label.Name = "DmgText"
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	-- Стартовый масштаб — крошечный, под pop-in анимацию.
	label.Size = UDim2.fromScale(0.3, 0.3)
	label.Font = Theme.Fonts.Title
	label.Text = ("-%d"):format(math.floor(damage + 0.5))
	label.TextColor3 = TEXT_COLOR_TOP
	label.TextStrokeColor3 = STROKE_COLOR
	label.TextStrokeTransparency = 0
	label.TextSize = TEXT_SIZE_PX
	label.TextScaled = false
	label.Parent = gui

	-- Жёлто-оранжевый градиент сверху-вниз.
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0.0, TEXT_COLOR_TOP),
		ColorSequenceKeypoint.new(1.0, TEXT_COLOR_BOTTOM),
	})
	gradient.Rotation = 90 -- вертикальный
	gradient.Parent = label

	-- Толстая чёрная обводка через UIStroke (поверх TextStroke — даёт более
	-- однородный «cartoon»-контур).
	local stroke = Instance.new("UIStroke")
	stroke.Color = STROKE_COLOR
	stroke.Thickness = STROKE_THICKNESS
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = label

	-- Pop-in: 0.3 → 1.15
	local popTween = TweenService:Create(label, TweenInfo.new(
		POP_DURATION, Enum.EasingStyle.Back, Enum.EasingDirection.Out
	), {
		Size = UDim2.fromScale(1.15, 1.15),
	})

	-- Settle: 1.15 → 1.0
	local settleTween = TweenService:Create(label, TweenInfo.new(
		SETTLE_DURATION, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		Size = UDim2.fromScale(1.0, 1.0),
	})

	-- Float + fade.
	local floatDuration = LIFETIME - POP_DURATION - SETTLE_DURATION
	local rise = TweenService:Create(gui, TweenInfo.new(
		floatDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
	), {
		StudsOffsetWorldSpace = gui.StudsOffsetWorldSpace + Vector3.new(
			startOffsetX * 0.5, RISE_DISTANCE, 0
		),
	})
	local fade = TweenService:Create(label, TweenInfo.new(
		floatDuration, Enum.EasingStyle.Linear, Enum.EasingDirection.Out
	), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	})
	local strokeFade = TweenService:Create(stroke, TweenInfo.new(
		floatDuration, Enum.EasingStyle.Linear, Enum.EasingDirection.Out
	), {
		Transparency = 1,
	})

	-- Цепочка: pop → settle → float (параллельно с fade).
	popTween:Play()
	popTween.Completed:Connect(function()
		settleTween:Play()
	end)
	settleTween.Completed:Connect(function()
		rise:Play()
		fade:Play()
		strokeFade:Play()
	end)

	task.delay(LIFETIME + 0.05, function()
		if gui then
			gui:Destroy()
		end
	end)
end

function DamageNumbers:Destroy()
	local self = self :: any
	if self._host then
		self._host:Destroy()
		self._host = nil
	end
end

return DamageNumbers
