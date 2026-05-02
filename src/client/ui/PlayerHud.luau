--!strict
--[[
	PlayerHud (client) — Dota-style bottom HUD (3 columns)
	======================================================
	Расположение: низ экрана, по центру. Композиция (3 колонки):

		+-----------------------------------------------------------------+
		| [PORTRAIT]  ============= HP BAR (green) =============          |
		| [        ]  ============= XP BAR (blue) ============   [I][I][I]|
		| [  Lv N  ]  DMG  10  ·  ATK  0.50s  ·  RNG  50         [I][I][I]|
		|             [skill][skill][skill][skill]                        |
		+-----------------------------------------------------------------+

	Левая колонка:  портрет (Roblox-аватар) + Lv-бейдж в нижнем-левом углу.
	Центр:          HP-бар → XP-бар → стат-строка → ряд из 4-х скилл-слотов
	                (заглушки — иконки/cooldown появятся, когда добавим скиллы).
	Правая колонка: инвентарь — 6 слотов 2×3 (заглушки, потом туда лягут
	                собранные предметы).

	Wave-pill остаётся отдельной плашкой сверху-центру (не часть HUD-контейнера).

	Источники данных:
		- HP             — локальный `Humanoid.HealthChanged`
		- HP-flash       — серверный `PlayerDamaged` ремоут
		- XP/Level       — серверный `XpChanged` ремоут (UIController вызывает SetXp)
		- DMG/ATK/RNG    — серверный `StatsChanged` ремоут (UIController вызывает SetStats)

	Виден только в InGame (UIController вызывает Show/Hide синхронно с FSM).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Theme = require(script.Parent:WaitForChild("Theme"))
local AbilityConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AbilityConfig"))

----------------------------------------------------------------
-- Конфиг (все размеры в одном месте, чтобы легко править)
----------------------------------------------------------------

-- Внешний контейнер
local CONTAINER_OFFSET_Y    = -10                     -- от низа экрана

-- Левая колонка (портрет)
local PORTRAIT_SIZE_PX      = 110
local LV_BADGE_SIZE_PX      = 36

-- Средняя колонка (бары + статы + скиллы)
local MIDDLE_WIDTH_PX       = 470
local HP_BAR_HEIGHT         = 30
local XP_BAR_HEIGHT         = 18
local STATS_ROW_HEIGHT      = 18
local SKILL_SLOT_SIZE_PX    = 50
local SKILL_COUNT           = 4
local SKILL_GAP             = 6

-- Правая колонка (инвентарь предметов)
local ITEM_SLOT_SIZE_PX     = 50
local ITEM_GRID_COLS        = 3
local ITEM_GRID_ROWS        = 2
local ITEM_GAP              = 4
local ITEM_COUNT            = ITEM_GRID_COLS * ITEM_GRID_ROWS

-- Промежутки / paddings
local COL_GAP               = 14
local CONTAINER_PADDING     = 14
local INNER_VERTICAL_GAP    = 6

-- Цвета
local HP_FILL_COLOR         = Color3.fromRGB(70, 200, 100)
local XP_FILL_COLOR         = Color3.fromRGB(80, 160, 255)
local TRACK_BG              = Color3.fromRGB(20, 22, 28)
local FLASH_COLOR           = Color3.fromRGB(255, 255, 255)
local FLASH_TWEEN           = TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

local LV_BADGE_BG           = Color3.fromRGB(212, 175, 55)   -- тёплый золотой
local LV_BADGE_STROKE       = Color3.fromRGB(40, 30, 10)
local LV_BADGE_TEXT         = Color3.fromRGB(20, 16, 8)

local PORTRAIT_BG           = Color3.fromRGB(15, 18, 26)
local PORTRAIT_STROKE       = Color3.fromRGB(96, 110, 140)

local SLOT_BG               = Color3.fromRGB(12, 14, 20)
local SLOT_STROKE           = Color3.fromRGB(60, 68, 88)
local SLOT_LOCK_FG          = Color3.fromRGB(80, 90, 110)

----------------------------------------------------------------
-- Производные размеры (вычисляются один раз)
----------------------------------------------------------------

-- ширина инвентаря: 3 слота × 50 + 2 гэпа × 4 = 158
local ITEM_GRID_WIDTH       = ITEM_GRID_COLS * ITEM_SLOT_SIZE_PX
                            + (ITEM_GRID_COLS - 1) * ITEM_GAP
local ITEM_GRID_HEIGHT      = ITEM_GRID_ROWS * ITEM_SLOT_SIZE_PX
                            + (ITEM_GRID_ROWS - 1) * ITEM_GAP

-- высота средней колонки: HP + XP + Stats + skills
local MIDDLE_HEIGHT         = HP_BAR_HEIGHT
                            + INNER_VERTICAL_GAP + XP_BAR_HEIGHT
                            + INNER_VERTICAL_GAP + STATS_ROW_HEIGHT
                            + INNER_VERTICAL_GAP + SKILL_SLOT_SIZE_PX

-- высота левой колонки = портрет + место под Lv-бейдж снизу
local LEFT_HEIGHT           = PORTRAIT_SIZE_PX + LV_BADGE_SIZE_PX / 2 + 6

-- общая высота контейнера
local INNER_HEIGHT          = math.max(MIDDLE_HEIGHT, LEFT_HEIGHT, ITEM_GRID_HEIGHT)
local CONTAINER_HEIGHT      = INNER_HEIGHT + CONTAINER_PADDING * 2

-- ширина: portrait + gap + middle + gap + items + paddings
local CONTAINER_WIDTH       = PORTRAIT_SIZE_PX + COL_GAP
                            + MIDDLE_WIDTH_PX + COL_GAP
                            + ITEM_GRID_WIDTH + CONTAINER_PADDING * 2

----------------------------------------------------------------
-- Утилиты
----------------------------------------------------------------

local function instance(class: string, props: {[string]: any}): Instance
	local i = Instance.new(class)
	for k, v in pairs(props) do (i :: any)[k] = v end
	return i
end

local function thumbUrl(userId: number): string
	-- rbxthumb поддерживает w/h ∈ {48, 60, 100, 150, 180, 352, 420, 720}.
	return ("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150"):format(userId)
end

local function makeSlot(name: string, layoutOrder: number): Frame
	local slot = instance("Frame", {
		Name = name,
		Size = UDim2.fromOffset(SKILL_SLOT_SIZE_PX, SKILL_SLOT_SIZE_PX),
		BackgroundColor3 = SLOT_BG,
		BorderSizePixel = 0,
		LayoutOrder = layoutOrder,
	}) :: Frame
	instance("UICorner", { CornerRadius = UDim.new(0, 6), Parent = slot })
	instance("UIStroke", { Color = SLOT_STROKE, Thickness = 1, Parent = slot })

	local lock = instance("TextLabel", {
		Name = "Placeholder",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Theme.Fonts.Title,
		Text = "—",
		TextColor3 = SLOT_LOCK_FG,
		TextSize = 22,
	}) :: TextLabel
	lock.Parent = slot

	return slot
end

--[[
	makeAbilitySlot(name, layoutOrder, slotIdx) -> AbilitySlotInst
	Patch 17: расширенный слот с иконкой, cooldown-overlay'ем и текстом
	оставшегося времени. Пустой слот показывает placeholder «—».
	Patch 18: слот теперь TextButton (кликабельный) и с хоткей-лейблом «1»/«2»/«3»/«4» в
	верхне-левом углу. На клик/нажатие клавиши идёт RequestCastAbility на сервер.
]]
export type AbilitySlotInst = {
	frame: TextButton,
	icon: TextLabel,
	placeholder: TextLabel,
	cdOverlay: Frame,
	cdText: TextLabel,
	hotkey: TextLabel,
	abilityId: string?,
	cooldownTotal: number,
	cooldownEndsAt: number,
}

local function makeAbilitySlot(name: string, layoutOrder: number, slotIdx: number): AbilitySlotInst
	local slot = instance("TextButton", {
		Name = name,
		Size = UDim2.fromOffset(SKILL_SLOT_SIZE_PX, SKILL_SLOT_SIZE_PX),
		BackgroundColor3 = SLOT_BG,
		BorderSizePixel = 0,
		LayoutOrder = layoutOrder,
		ClipsDescendants = true,
		AutoButtonColor = false,  -- своя подсветка в SetAbilitySlot/_tickCooldowns
		Text = "",                -- своя иконка в дочернем TextLabel
		Font = Theme.Fonts.Title,
	}) :: TextButton
	instance("UICorner", { CornerRadius = UDim.new(0, 6), Parent = slot })
	instance("UIStroke", { Color = SLOT_STROKE, Thickness = 1, Parent = slot })

	-- Hotkey-лейбл «1»/«2»/«3»/«4» в верхне-левом углу.
	local hotkey = instance("TextLabel", {
		Name = "Hotkey",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(3, 0),
		Size = UDim2.fromOffset(14, 14),
		Font = Theme.Fonts.Mono,
		Text = tostring(slotIdx),
		TextColor3 = Color3.fromRGB(220, 220, 220),
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextStrokeTransparency = 0.4,
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		ZIndex = 5,
	}) :: TextLabel
	hotkey.Parent = slot

	local placeholder = instance("TextLabel", {
		Name = "Placeholder",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Theme.Fonts.Title,
		Text = "—",
		TextColor3 = SLOT_LOCK_FG,
		TextSize = 22,
		ZIndex = 1,
	}) :: TextLabel
	placeholder.Parent = slot

	local icon = instance("TextLabel", {
		Name = "Icon",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Theme.Fonts.Title,
		Text = "",
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextSize = 26,
		Visible = false,
		ZIndex = 2,
	}) :: TextLabel
	icon.Parent = slot

	-- Cooldown overlay: тёмный полупрозрачный прямоугольник, «спадает» сверху вниз
	-- (frac от 1 до 0).
	local cdOverlay = instance("Frame", {
		Name = "CooldownOverlay",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		ZIndex = 3,
	}) :: Frame
	cdOverlay.Parent = slot

	local cdText = instance("TextLabel", {
		Name = "CooldownText",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Theme.Fonts.Mono,
		Text = "",
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextSize = 16,
		TextStrokeTransparency = 0.4,
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		Visible = false,
		ZIndex = 4,
	}) :: TextLabel
	cdText.Parent = slot

	return {
		frame = slot,
		icon = icon,
		placeholder = placeholder,
		cdOverlay = cdOverlay,
		cdText = cdText,
		hotkey = hotkey,
		abilityId = nil,
		cooldownTotal = 0,
		cooldownEndsAt = 0,
	}
end

----------------------------------------------------------------
-- Класс
----------------------------------------------------------------

local PlayerHud = {}
PlayerHud.__index = PlayerHud

export type PlayerHud = typeof(setmetatable({} :: {
	_screen: ScreenGui?,
	_container: Frame?,
	_portrait: ImageLabel?,
	_lvBadge: TextLabel?,
	_hpFill: Frame?,
	_hpLabel: TextLabel?,
	_xpFill: Frame?,
	_xpLabel: TextLabel?,
	_statsLabel: TextLabel?,
	_waveLabel: TextLabel?,
	_skillSlots: { AbilitySlotInst },
	_itemSlots: { Frame },
	_humChange: RBXScriptConnection?,
	_charAdded: RBXScriptConnection?,
	_cdConn: RBXScriptConnection?,
	_castCallback: ((slotIdx: number) -> ())?,  -- Patch 18
	_visible: boolean,
}, PlayerHud))

function PlayerHud.new(): PlayerHud
	local self = setmetatable({}, PlayerHud) :: any
	self._screen = nil
	self._container = nil
	self._portrait = nil
	self._lvBadge = nil
	self._hpFill = nil
	self._hpLabel = nil
	self._xpFill = nil
	self._xpLabel = nil
	self._statsLabel = nil
	self._waveLabel = nil
	self._skillSlots = {}
	self._itemSlots = {}
	self._humChange = nil
	self._charAdded = nil
	self._cdConn = nil
	self._castCallback = nil
	self._visible = false
	return self :: PlayerHud
end

----------------------------------------------------------------
-- Сборка UI
----------------------------------------------------------------

local function buildBar(parent: Frame, opts: {
	height: number,
	fillColor: Color3,
	textSize: number,
	layoutOrder: number,
	initialText: string,
}): (Frame, TextLabel)
	local row = instance("Frame", {
		Name = "Bar",
		BackgroundColor3 = TRACK_BG,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, opts.height),
		LayoutOrder = opts.layoutOrder,
	}) :: Frame
	instance("UICorner", { CornerRadius = UDim.new(0, 4), Parent = row })
	instance("UIStroke", {
		Color = Color3.fromRGB(60, 70, 96),
		Thickness = 1,
		Parent = row,
	})

	local fill = instance("Frame", {
		Name = "Fill",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = opts.fillColor,
		BorderSizePixel = 0,
	}) :: Frame
	instance("UICorner", { CornerRadius = UDim.new(0, 4), Parent = fill })
	fill.Parent = row

	local label = instance("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Theme.Fonts.Mono,
		Text = opts.initialText,
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = opts.textSize,
		TextStrokeTransparency = 0.4,
		TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		ZIndex = 2,
	}) :: TextLabel
	label.Parent = row

	row.Parent = parent
	return fill, label
end

local function buildPortraitColumn(self: any, parent: Frame, userId: number)
	local column = instance("Frame", {
		Name = "Portrait",
		BackgroundTransparency = 1,
		Size = UDim2.new(0, PORTRAIT_SIZE_PX, 1, 0),
		LayoutOrder = 1,
	}) :: Frame

	local portrait = instance("ImageLabel", {
		Name = "Avatar",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(PORTRAIT_SIZE_PX, PORTRAIT_SIZE_PX),
		BackgroundColor3 = PORTRAIT_BG,
		BorderSizePixel = 0,
		Image = thumbUrl(userId),
		ScaleType = Enum.ScaleType.Crop,
	}) :: ImageLabel
	instance("UICorner", { CornerRadius = UDim.new(0, 6), Parent = portrait })
	instance("UIStroke", { Color = PORTRAIT_STROKE, Thickness = 2, Parent = portrait })

	-- Lv-бейдж в нижнем-левом углу портрета (как в Dota).
	local badge = instance("TextLabel", {
		Name = "LvBadge",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(-6, PORTRAIT_SIZE_PX - 6),
		Size = UDim2.fromOffset(LV_BADGE_SIZE_PX, LV_BADGE_SIZE_PX),
		BackgroundColor3 = LV_BADGE_BG,
		BorderSizePixel = 0,
		Font = Theme.Fonts.Title,
		Text = "1",
		TextColor3 = LV_BADGE_TEXT,
		TextSize = 18,
		ZIndex = 3,
	}) :: TextLabel
	instance("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = badge })
	instance("UIStroke", { Color = LV_BADGE_STROKE, Thickness = 2, Parent = badge })

	portrait.Parent = column
	badge.Parent = column

	column.Parent = parent

	self._portrait = portrait
	self._lvBadge = badge
end

local function buildMiddleColumn(self: any, parent: Frame)
	local column = instance("Frame", {
		Name = "Middle",
		BackgroundTransparency = 1,
		Size = UDim2.new(0, MIDDLE_WIDTH_PX, 1, 0),
		LayoutOrder = 2,
	}) :: Frame
	instance("UIListLayout", {
		Parent = column,
		Padding = UDim.new(0, INNER_VERTICAL_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		VerticalAlignment = Enum.VerticalAlignment.Top,
	})

	-- HP bar.
	local hpFill, hpLabel = buildBar(column, {
		height = HP_BAR_HEIGHT,
		fillColor = HP_FILL_COLOR,
		textSize = 16,
		layoutOrder = 1,
		initialText = "100 / 100",
	})

	-- XP bar.
	local xpFill, xpLabel = buildBar(column, {
		height = XP_BAR_HEIGHT,
		fillColor = XP_FILL_COLOR,
		textSize = 12,
		layoutOrder = 2,
		initialText = "Lv 1  (0 / 5)",
	})

	-- Stats text row.
	local stats = instance("TextLabel", {
		Name = "Stats",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, STATS_ROW_HEIGHT),
		Font = Theme.Fonts.Mono,
		Text = "DMG  10  ·  ATK  0.50s  ·  RNG  50",
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 3,
	}) :: TextLabel
	stats.Parent = column

	-- Skills row (4 slots, left-aligned).
	local skills = instance("Frame", {
		Name = "Skills",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, SKILL_SLOT_SIZE_PX),
		LayoutOrder = 4,
	}) :: Frame
	instance("UIListLayout", {
		Parent = skills,
		Padding = UDim.new(0, SKILL_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})
	for i = 1, SKILL_COUNT do
		local slot = makeAbilitySlot(("Skill%d"):format(i), i, i)
		slot.frame.Parent = skills
		-- Patch 18: клик по слоту → RequestCastAbility(i) через _castCallback (выставляется UIController'ом).
		local slotIdx = i
		slot.frame.MouseButton1Click:Connect(function()
			local cb = (self :: any)._castCallback
			if cb then cb(slotIdx) end
		end)
		table.insert(self._skillSlots, slot)
	end
	skills.Parent = column

	column.Parent = parent

	self._hpFill = hpFill
	self._hpLabel = hpLabel
	self._xpFill = xpFill
	self._xpLabel = xpLabel
	self._statsLabel = stats
end

local function buildItemsColumn(self: any, parent: Frame)
	local column = instance("Frame", {
		Name = "Items",
		BackgroundTransparency = 1,
		Size = UDim2.new(0, ITEM_GRID_WIDTH, 1, 0),
		LayoutOrder = 3,
	}) :: Frame

	local grid = instance("Frame", {
		Name = "Grid",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.fromOffset(ITEM_GRID_WIDTH, ITEM_GRID_HEIGHT),
	}) :: Frame
	instance("UIGridLayout", {
		Parent = grid,
		CellSize = UDim2.fromOffset(ITEM_SLOT_SIZE_PX, ITEM_SLOT_SIZE_PX),
		CellPadding = UDim2.fromOffset(ITEM_GAP, ITEM_GAP),
		FillDirection = Enum.FillDirection.Horizontal,
		FillDirectionMaxCells = ITEM_GRID_COLS,
		SortOrder = Enum.SortOrder.LayoutOrder,
	})

	for i = 1, ITEM_COUNT do
		local slot = makeSlot(("Item%d"):format(i), i)
		slot.Parent = grid
		table.insert(self._itemSlots, slot)
	end

	grid.Parent = column
	column.Parent = parent
end

----------------------------------------------------------------
-- Mount
----------------------------------------------------------------

function PlayerHud:Mount()
	local self = self :: any
	if self._screen then return end

	local player = Players.LocalPlayer
	local pg = player:WaitForChild("PlayerGui")

	local screen = instance("ScreenGui", {
		Name = "PlayerHud",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		Enabled = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})

	-- Wave-индикатор (отдельная плашка сверху, не часть HUD-контейнера).
	local waveLabel = instance("TextLabel", {
		Name = "WaveLabel",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 16),
		Size = UDim2.fromOffset(220, 32),
		BackgroundColor3 = Theme.Colors.Panel,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Theme.Fonts.Title,
		Text = "Wave —",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 18,
	}) :: TextLabel
	instance("UICorner", { CornerRadius = UDim.new(0, 6), Parent = waveLabel })
	instance("UIStroke", {
		Color = Theme.Colors.PanelStroke,
		Thickness = 1,
		Parent = waveLabel,
	})
	waveLabel.Parent = screen

	-- Контейнер HUD'а внизу.
	local container = instance("Frame", {
		Name = "Container",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, CONTAINER_OFFSET_Y),
		Size = UDim2.fromOffset(CONTAINER_WIDTH, CONTAINER_HEIGHT),
		BackgroundColor3 = Theme.Colors.Panel,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
	}) :: Frame
	instance("UICorner", { CornerRadius = UDim.new(0, 8), Parent = container })
	instance("UIStroke", {
		Color = Theme.Colors.PanelStroke,
		Thickness = 1,
		Parent = container,
	})
	instance("UIPadding", {
		PaddingTop = UDim.new(0, CONTAINER_PADDING),
		PaddingBottom = UDim.new(0, CONTAINER_PADDING),
		PaddingLeft = UDim.new(0, CONTAINER_PADDING),
		PaddingRight = UDim.new(0, CONTAINER_PADDING),
		Parent = container,
	})

	-- Внутри: горизонтально 3 колонки.
	instance("UIListLayout", {
		Parent = container,
		Padding = UDim.new(0, COL_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Top,
	})

	buildPortraitColumn(self, container, player.UserId)
	buildMiddleColumn(self, container)
	buildItemsColumn(self, container)

	container.Parent = screen
	screen.Parent = pg

	self._screen = screen
	self._container = container
	self._waveLabel = waveLabel

	-- Подписываемся на текущего и будущих Humanoid'ов.
	local function bind(char: Model)
		if self._humChange then
			self._humChange:Disconnect()
			self._humChange = nil
		end
		local hum = char:WaitForChild("Humanoid", 5)
		if not hum or not hum:IsA("Humanoid") then return end
		self._humChange = hum.HealthChanged:Connect(function(hp: number)
			self:_refreshHp(hp, hum.MaxHealth)
		end)
		self:_refreshHp(hum.Health, hum.MaxHealth)
	end

	if player.Character then
		bind(player.Character)
	end
	self._charAdded = player.CharacterAdded:Connect(bind)

	-- Patch 17: перый cooldown-tick. Обновляем overlay и цифры на всех слотах.
	self._cdConn = RunService.RenderStepped:Connect(function()
		self:_tickCooldowns()
	end)
end

----------------------------------------------------------------
-- Public API
----------------------------------------------------------------

function PlayerHud:_refreshHp(hp: number, maxHp: number)
	local self = self :: any
	local frac = if maxHp > 0 then math.clamp(hp / maxHp, 0, 1) else 0
	if self._hpFill then
		self._hpFill.Size = UDim2.fromScale(frac, 1)
	end
	if self._hpLabel then
		self._hpLabel.Text = ("%d / %d"):format(math.floor(hp + 0.5), math.floor(maxHp + 0.5))
	end
end

--[[
	OnHit(damage, hpLeft, maxHp)
	Вызывается UIController'ом при получении PlayerDamaged-ремоута.
	Цифры берутся из локального Humanoid'а (через _refreshHp выше),
	поэтому здесь только визуальный flash самого контейнера.
]]
function PlayerHud:OnHit(_damage: number, _hpLeft: number, _maxHp: number)
	local self = self :: any
	if not self._container then return end
	local container = self._container
	container.BackgroundColor3 = FLASH_COLOR
	local tween = TweenService:Create(container, FLASH_TWEEN, {
		BackgroundColor3 = Theme.Colors.Panel,
	})
	tween:Play()
end

--[[
	SetWave(n)
	UIController вызывает на WaveStarted.
]]
function PlayerHud:SetWave(n: number)
	local self = self :: any
	if self._waveLabel then
		self._waveLabel.Text = ("Wave  %d"):format(n)
	end
end

--[[
	SetXp(xp, level, xpToNext)
	UIController вызывает на XpChanged. Также обновляет уровень в Lv-бейдже.
]]
function PlayerHud:SetXp(xp: number, level: number, xpToNext: number)
	local self = self :: any
	local frac = if xpToNext > 0 then math.clamp(xp / xpToNext, 0, 1) else 0
	if self._xpFill then
		self._xpFill.Size = UDim2.fromScale(frac, 1)
	end
	if self._xpLabel then
		self._xpLabel.Text = ("Lv %d  (%d / %d)"):format(level, xp, xpToNext)
	end
	if self._lvBadge then
		self._lvBadge.Text = tostring(level)
	end
end

export type Stats = {
	damage: number,
	attackInterval: number,
	attackRange: number,
	maxHp: number,
	moveSpeed: number,
}

--[[
	SetStats(stats)
	UIController вызывает на StatsChanged. Сейчас отображаем три самых полезных
	показателя (DMG, ATK, RNG) — остальные приходят в payload и могут быть
	отрисованы при необходимости (или показаны через tooltip).
]]
function PlayerHud:SetStats(stats: Stats)
	local self = self :: any
	if self._statsLabel then
		self._statsLabel.Text = ("DMG  %d   ·   ATK  %.2fs   ·   RNG  %d"):format(
			math.floor(stats.damage + 0.5),
			stats.attackInterval,
			math.floor(stats.attackRange + 0.5)
		)
	end
end

function PlayerHud:Show()
	local self = self :: any
	if self._screen then self._screen.Enabled = true end
	self._visible = true
end

function PlayerHud:Hide()
	local self = self :: any
	if self._screen then self._screen.Enabled = false end
	self._visible = false
end

----------------------------------------------------------------
-- Patch 17: слоты способностей
----------------------------------------------------------------

--[[
	SetAbilitySlot(slotIdx, abilityId)
	UIController вызывает на AbilityAcquired-ремоуте.
	Прописывает в слот icon из AbilityConfig (буква-плейсхолдер)
	и сохраняет abilityId / cooldown для visualization.
]]
function PlayerHud:SetAbilitySlot(slotIdx: number, abilityId: string)
	local self = self :: any
	local slot = self._skillSlots[slotIdx]
	if not slot then return end
	local ability = AbilityConfig.Get(abilityId)
	if not ability then return end

	slot.abilityId = abilityId
	slot.cooldownTotal = ability.cooldown
	slot.cooldownEndsAt = 0
	slot.icon.Text = ability.icon
	slot.icon.TextColor3 = ability.iconColor
	slot.icon.Visible = true
	slot.placeholder.Visible = false
	slot.frame.BackgroundColor3 = Color3.fromRGB(20, 24, 36)
end

--[[
	OnAbilityFired(slotIdx)
	UIController вызывает на AbilityFired-ремоуте. Запускает visual cooldown
	от полного до пустого overlay'я.
]]
function PlayerHud:OnAbilityFired(slotIdx: number)
	local self = self :: any
	local slot = self._skillSlots[slotIdx]
	if not slot or not slot.abilityId then return end
	slot.cooldownEndsAt = os.clock() + slot.cooldownTotal
end

--[[
	ResetAbilitySlots()
	UIController вызывает на AbilitiesReset-ремоуте (выход в Lobby или в начале забега).
]]
function PlayerHud:ResetAbilitySlots()
	local self = self :: any
	for _, slot in ipairs(self._skillSlots) do
		slot.abilityId = nil
		slot.cooldownTotal = 0
		slot.cooldownEndsAt = 0
		slot.icon.Visible = false
		slot.icon.Text = ""
		slot.cdOverlay.Size = UDim2.fromScale(1, 0)
		slot.cdText.Visible = false
		slot.cdText.Text = ""
		slot.placeholder.Visible = true
		slot.frame.BackgroundColor3 = SLOT_BG
	end
end

function PlayerHud:_tickCooldowns()
	local self = self :: any
	local now = os.clock()
	for _, slot in ipairs(self._skillSlots) do
		if not slot.abilityId or slot.cooldownTotal <= 0 then
			slot.cdOverlay.Size = UDim2.fromScale(1, 0)
			slot.cdText.Visible = false
			continue
		end
		local remaining = slot.cooldownEndsAt - now
		if remaining <= 0 then
			slot.cdOverlay.Size = UDim2.fromScale(1, 0)
			slot.cdText.Visible = false
		else
			local frac = math.clamp(remaining / slot.cooldownTotal, 0, 1)
			slot.cdOverlay.Size = UDim2.fromScale(1, frac)
			slot.cdText.Visible = true
			if remaining >= 1.0 then
				slot.cdText.Text = ("%d"):format(math.ceil(remaining))
			else
				slot.cdText.Text = ("%.1f"):format(remaining)
			end
		end
	end
end

--[[
	OnAbilityCast(callback) (Patch 18)
	Регистрирует callback'и для каста. UIController выставляет его в свою логику
	RequestCastAbility:FireServer(slotIdx). Используется как для клика по слоту, так
	и для нажатия клавиши 1/2/3/4 (UIController роутит обоих через этот callback).
]]
function PlayerHud:OnAbilityCast(callback: (slotIdx: number) -> ())
	local self = self :: any
	self._castCallback = callback
end

--[[
	IsAbilityReady(slotIdx) -> boolean (Patch 18)
	Источник правды — сервер, но локальный слепок cooldown'а позволяет UIController'у
	не спамить лишние запросы на сервер (опционально). Сервер так или иначе
	игнорирует каст с cooldown > 0.
]]
function PlayerHud:IsAbilityReady(slotIdx: number): boolean
	local self = self :: any
	local slot = self._skillSlots[slotIdx]
	if not slot or not slot.abilityId then return false end
	return (slot.cooldownEndsAt - os.clock()) <= 0
end

function PlayerHud:Destroy()
	local self = self :: any
	if self._humChange then self._humChange:Disconnect() end
	if self._charAdded then self._charAdded:Disconnect() end
	if self._cdConn then self._cdConn:Disconnect() end
	if self._screen then self._screen:Destroy() end
end

return PlayerHud
