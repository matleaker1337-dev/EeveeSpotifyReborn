--!strict
--[[
	EnemyHpBars (client)
	====================
	Менеджер HP-баров над недавно повреждёнными врагами.

	Идея (как в Vampire Survivors / Brotato):
	  - HP-бар появляется над врагом, КОГДА я в него попадаю (DamageDealt).
	  - Бар держится FADE_LIFETIME сек после последнего удара.
	  - Каждый новый удар по этому же врагу — сбрасывает таймер.
	  - После FADE_LIFETIME без новых ударов — fade out за FADE_DURATION.
	  - Когда Part уничтожается (`AncestryChanged → Parent=nil`) — bar удаляется.

	Не путать со старым `EnemyHpBar` (singular, бар над текущим target'ом).
	Здесь баров может быть много одновременно — по одному на каждого
	повреждённого врага в пуле.

	Источник данных: атрибуты `HP` / `MaxHP` на Part'е (синкаются сервером
	в EnemySpawner.ApplyDamage). Подписки на `GetAttributeChangedSignal`
	→ бар обновляется в реальном времени.

	API:
		bars = EnemyHpBars.new()
		bars:Mount()                  — поднять Heartbeat-loop
		bars:Show(part)               — показать/обновить бар над врагом
		bars:Unmount()                — снять всё (на выход в Lobby/Death)
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Theme = require(script.Parent:WaitForChild("Theme"))

----------------------------------------------------------------
-- Конфиг
----------------------------------------------------------------

local FADE_LIFETIME    = 3.0     -- сек до начала fade'а после последнего удара
local FADE_DURATION    = 0.4     -- сек fade'а
local STUDS_OFFSET_Y   = 3       -- units над центром Part'ы
local BAR_WIDTH_PX     = 120
local BAR_HEIGHT_PX    = 14
local LABEL_HEIGHT_PX  = 14
local MAX_DISTANCE     = 200
local FILL_COLOR       = Color3.fromRGB(220, 60, 60)
local BG_COLOR         = Color3.fromRGB(20, 20, 24)

----------------------------------------------------------------
-- Тип одного бара
----------------------------------------------------------------

type Bar = {
	gui: BillboardGui,
	fill: Frame,
	label: TextLabel,
	part: Part,
	lastHitAt: number,
	hpConn: RBXScriptConnection?,
	maxConn: RBXScriptConnection?,
	ancestryConn: RBXScriptConnection?,
}

----------------------------------------------------------------
-- Менеджер
----------------------------------------------------------------

local EnemyHpBars = {}
EnemyHpBars.__index = EnemyHpBars

export type EnemyHpBars = typeof(setmetatable({} :: {
	_bars: { [Part]: Bar },
	_heartbeat: RBXScriptConnection?,
	_parent: Instance?,
}, EnemyHpBars))

function EnemyHpBars.new(): EnemyHpBars
	local self = setmetatable({}, EnemyHpBars) :: any
	self._bars = {}
	self._heartbeat = nil
	self._parent = nil
	return self :: EnemyHpBars
end

local function buildBar(part: Part, parentInst: Instance): Bar
	local gui = Instance.new("BillboardGui")
	gui.Name = "EnemyHpBar_M"
	gui.Adornee = part
	gui.Size = UDim2.fromOffset(BAR_WIDTH_PX, BAR_HEIGHT_PX + LABEL_HEIGHT_PX + 2)
	gui.StudsOffsetWorldSpace = Vector3.new(0, STUDS_OFFSET_Y, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = MAX_DISTANCE
	gui.Parent = parentInst

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(0, 0)
	label.Size = UDim2.new(1, 0, 0, LABEL_HEIGHT_PX)
	label.Font = Theme.Fonts.Mono
	label.Text = ""
	label.TextColor3 = Color3.fromRGB(240, 240, 245)
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextStrokeTransparency = 0.2
	label.TextSize = 12
	label.Parent = gui

	local trackBg = Instance.new("Frame")
	trackBg.Name = "Track"
	trackBg.AnchorPoint = Vector2.new(0.5, 0)
	trackBg.Position = UDim2.new(0.5, 0, 0, LABEL_HEIGHT_PX + 2)
	trackBg.Size = UDim2.new(1, -8, 0, BAR_HEIGHT_PX)
	trackBg.BackgroundColor3 = BG_COLOR
	trackBg.BorderSizePixel = 0
	trackBg.Parent = gui

	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 4)
	trackCorner.Parent = trackBg

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.AnchorPoint = Vector2.new(0, 0.5)
	fill.Position = UDim2.fromScale(0, 0.5)
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = FILL_COLOR
	fill.BorderSizePixel = 0
	fill.Parent = trackBg

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 4)
	fillCorner.Parent = fill

	return {
		gui = gui,
		fill = fill,
		label = label,
		part = part,
		lastHitAt = os.clock(),
		hpConn = nil,
		maxConn = nil,
		ancestryConn = nil,
	}
end

local function refreshBar(bar: Bar)
	local part = bar.part
	if not part.Parent then return end
	local hp = part:GetAttribute("HP")
	local maxHp = part:GetAttribute("MaxHP")
	if typeof(hp) ~= "number" or typeof(maxHp) ~= "number" or maxHp <= 0 then
		bar.fill.Size = UDim2.fromScale(0, 1)
		bar.label.Text = "?"
		return
	end
	local frac = math.clamp(hp / maxHp, 0, 1)
	bar.fill.Size = UDim2.fromScale(frac, 1)
	bar.label.Text = ("%d / %d"):format(math.floor(hp + 0.5), math.floor(maxHp + 0.5))
end

function EnemyHpBars:Mount()
	local self = self :: any
	if self._heartbeat then return end

	-- BillboardGui'и крепим к PlayerGui — стабильное место, переживёт ресет персонажа.
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	self._parent = pg

	self._heartbeat = RunService.Heartbeat:Connect(function(_dt)
		self:_tick()
	end)
end

function EnemyHpBars:Show(part: Part)
	local self = self :: any
	if not self._parent then return end
	if not part or not part:IsA("BasePart") or not part.Parent then return end

	local bar = self._bars[part]
	if not bar then
		bar = buildBar(part, self._parent)
		bar.hpConn = part:GetAttributeChangedSignal("HP"):Connect(function()
			refreshBar(bar)
		end)
		bar.maxConn = part:GetAttributeChangedSignal("MaxHP"):Connect(function()
			refreshBar(bar)
		end)
		bar.ancestryConn = part.AncestryChanged:Connect(function(_, newParent)
			if not newParent then
				self:_remove(part)
			end
		end)
		self._bars[part] = bar
	end

	-- Обновляем таймер последнего удара и сбрасываем fade.
	bar.lastHitAt = os.clock()
	bar.gui.Enabled = true
	bar.label.TextTransparency = 0
	bar.fill.BackgroundTransparency = 0
	refreshBar(bar)
end

function EnemyHpBars:_remove(part: Part)
	local self = self :: any
	local bar = self._bars[part]
	if not bar then return end
	if bar.hpConn then bar.hpConn:Disconnect() end
	if bar.maxConn then bar.maxConn:Disconnect() end
	if bar.ancestryConn then bar.ancestryConn:Disconnect() end
	if bar.gui.Parent then bar.gui:Destroy() end
	self._bars[part] = nil
end

function EnemyHpBars:_tick()
	local self = self :: any
	local now = os.clock()
	-- Снапшотим ключи, чтобы безопасно удалять во время итерации.
	local toRemove: { Part } = {}
	for part, bar in pairs(self._bars) do
		if not part.Parent then
			table.insert(toRemove, part)
		else
			local age = now - bar.lastHitAt
			if age > FADE_LIFETIME + FADE_DURATION then
				table.insert(toRemove, part)
			elseif age > FADE_LIFETIME then
				local k = (age - FADE_LIFETIME) / FADE_DURATION
				bar.label.TextTransparency = k
				bar.fill.BackgroundTransparency = k
			end
		end
	end
	for _, part in ipairs(toRemove) do
		self:_remove(part)
	end
end

function EnemyHpBars:Unmount()
	local self = self :: any
	if self._heartbeat then
		self._heartbeat:Disconnect()
		self._heartbeat = nil
	end
	-- Снять все бары.
	local parts: { Part } = {}
	for part, _ in pairs(self._bars) do
		table.insert(parts, part)
	end
	for _, part in ipairs(parts) do
		self:_remove(part)
	end
end

return EnemyHpBars
