--!strict
--[[
	EnemyHpBar (client)
	===================
	BillboardGui-индикатор HP над врагом, которого АТАКУЕТ игрок.

	Архитектура:
		EnemyHpBar.new() -> instance
		instance:Attach(part) — крепит бар к Part'е, начинает следить за атрибутами
		instance:Detach()     — снимает бар (например когда цель сменилась/умерла)
		instance:Destroy()    — финальная очистка

	Источник данных:
		- сервер выставляет атрибуты `HP` и `MaxHP` на Part'е через
		  `EnemySpawner.ApplyDamage`. Клиент подписывается на `GetAttributeChangedSignal("HP")`
		  и обновляет ширину прогресс-бара.

	Когда что вызывать:
		- UIController подписан на ремоут `TargetChanged(part?)`.
			- part != nil  -> Attach(part)
			- part == nil  -> Detach()

	Этот модуль НЕ знает про другие враги. Один игрок = одна цель = один бар.
]]

local Theme = require(script.Parent:WaitForChild("Theme"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

local BAR_WIDTH       = 6      -- units (BillboardGui Size в студах)
local BAR_HEIGHT      = 0.7
local BAR_OFFSET_Y    = 3      -- units над центром Part'ы
local FILL_COLOR      = Color3.fromRGB(220, 60, 60)   -- красный
local BG_COLOR        = Color3.fromRGB(30, 30, 36)
local BORDER_COLOR    = Color3.fromRGB(220, 220, 230)

----------------------------------------------------------------
-- Внутренности
----------------------------------------------------------------

local EnemyHpBar = {}
EnemyHpBar.__index = EnemyHpBar

export type EnemyHpBar = {
	Attach: (self: EnemyHpBar, part: Part) -> (),
	Detach: (self: EnemyHpBar) -> (),
	Destroy: (self: EnemyHpBar) -> (),
}

local function buildBillboard(): (BillboardGui, Frame, Frame, TextLabel)
	local gui = Instance.new("BillboardGui")
	gui.Name = "EnemyHpBar"
	gui.Size = UDim2.fromOffset(140, 22)
	gui.StudsOffsetWorldSpace = Vector3.new(0, BAR_OFFSET_Y, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 200

	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.BackgroundColor3 = BG_COLOR
	bg.BorderSizePixel = 0
	bg.Size = UDim2.new(1, 0, 0, 8)
	bg.Position = UDim2.fromOffset(0, 12)
	bg.AnchorPoint = Vector2.new(0, 0)
	bg.Parent = gui

	local bgCorner = Instance.new("UICorner")
	bgCorner.CornerRadius = UDim.new(0, 3)
	bgCorner.Parent = bg

	local bgStroke = Instance.new("UIStroke")
	bgStroke.Color = BORDER_COLOR
	bgStroke.Thickness = 1
	bgStroke.Transparency = 0.4
	bgStroke.Parent = bg

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = FILL_COLOR
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = bg

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 3)
	fillCorner.Parent = fill

	local label = Instance.new("TextLabel")
	label.Name = "HpLabel"
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, 0, 0, 12)
	label.Position = UDim2.fromOffset(0, 0)
	label.Font = Theme.Fonts.Mono
	label.Text = ""
	label.TextColor3 = Color3.fromRGB(240, 240, 245)
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextStrokeTransparency = 0.2
	label.TextSize = 12
	label.Parent = gui

	return gui, bg, fill, label
end

function EnemyHpBar.new(): EnemyHpBar
	local self = setmetatable({}, EnemyHpBar)
	local gui, bg, fill, label = buildBillboard()
	self._gui = gui
	self._bg = bg
	self._fill = fill
	self._label = label
	self._currentPart = nil :: Part?
	self._hpConn = nil :: RBXScriptConnection?
	self._maxHpConn = nil :: RBXScriptConnection?
	self._ancestryConn = nil :: RBXScriptConnection?
	gui.Enabled = false
	-- Параентим к WorldRoot (через CoreGui подобную абстракцию: PlayerGui).
	-- На самом деле BillboardGui крепится к Adornee, а Parent может быть любой —
	-- Adornee = Part, Parent = PlayerGui (или сам Part). Если Adornee = nil → не виден.
	gui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	return (self :: any) :: EnemyHpBar
end

function EnemyHpBar:_refresh()
	local self = self :: any
	local part = self._currentPart :: Part?
	if not part then
		self._gui.Enabled = false
		return
	end
	local hp = part:GetAttribute("HP")
	local maxHp = part:GetAttribute("MaxHP")
	if typeof(hp) ~= "number" or typeof(maxHp) ~= "number" or maxHp <= 0 then
		self._gui.Enabled = false
		return
	end
	local frac = math.clamp(hp / maxHp, 0, 1)
	self._fill.Size = UDim2.fromScale(frac, 1)
	self._label.Text = ("%d / %d"):format(math.floor(hp + 0.5), math.floor(maxHp + 0.5))
end

function EnemyHpBar:Attach(part: Part)
	local self = self :: any
	if self._currentPart == part then
		self:_refresh()
		return
	end
	self:Detach()

	self._currentPart = part
	self._gui.Adornee = part
	self._gui.Enabled = true

	-- Подписки на изменения HP / MaxHP.
	self._hpConn = part:GetAttributeChangedSignal("HP"):Connect(function()
		self:_refresh()
	end)
	self._maxHpConn = part:GetAttributeChangedSignal("MaxHP"):Connect(function()
		self:_refresh()
	end)
	-- Часть может быть удалена (умерла). Тогда Detach.
	self._ancestryConn = part.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			self:Detach()
		end
	end)

	self:_refresh()
end

function EnemyHpBar:Detach()
	local self = self :: any
	self._currentPart = nil
	self._gui.Adornee = nil
	self._gui.Enabled = false
	if self._hpConn then self._hpConn:Disconnect() self._hpConn = nil end
	if self._maxHpConn then self._maxHpConn:Disconnect() self._maxHpConn = nil end
	if self._ancestryConn then self._ancestryConn:Disconnect() self._ancestryConn = nil end
end

function EnemyHpBar:Destroy()
	local self = self :: any
	self:Detach()
	if self._gui then
		self._gui:Destroy()
		self._gui = nil
	end
end

return EnemyHpBar
