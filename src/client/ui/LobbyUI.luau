--!strict
--[[
	LobbyUI
	=======
	Лобби-экран. Содержит:
		- большой заголовок
		- кнопку Play (отправляет RequestStartGame с выбранной картой)
		- кнопку Select Map (открывает overlay со списком карт)
		- кнопку Settings (пустая заглушка)
		- индикатор выбранной карты под кнопкой Play

	Архитектура:
		- LobbyUI.new() -> instance
		- instance:Mount(parentGui) -> создаёт ScreenGui под PlayerGui
		- instance:Show() / Hide() / Destroy()
		- instance:GetSelectedMap() -> string

	UI создаётся программно (без .rbxlx ассетов) — всё конфигурируемо в коде.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Theme = require(script.Parent:WaitForChild("Theme"))
local TargetingModes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("TargetingModes"))

local LocalPlayer = Players.LocalPlayer
assert(LocalPlayer, "LobbyUI requires LocalPlayer")

----------------------------------------------------------------
-- Конфиг карт. Когда появятся ещё карты, добавляем сюда.
----------------------------------------------------------------
type MapEntry = {
	id: string,
	name: string,
	price: number,        -- 0 = доступна по умолчанию
	description: string,
	unlocked: boolean,    -- на ЭТАПЕ 1 захардкожено; позже придёт из DataService
}

local MAPS: { MapEntry } = {
	{
		id = "Field",
		name = "Field",
		price = 0,
		description = "Стартовая карта. Открытое поле, чистый комбат.",
		unlocked = true,
	},
}

----------------------------------------------------------------
-- Утилиты
----------------------------------------------------------------

local function instance(className: string, props: { [string]: any }, children: { Instance }?): Instance
	local inst = Instance.new(className)
	for k, v in pairs(props) do
		(inst :: any)[k] = v
	end
	if children then
		for _, child in ipairs(children) do
			child.Parent = inst
		end
	end
	return inst
end

local function corner(radius: UDim?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = radius or Theme.Sizes.CornerRadius
	return c
end

local function stroke(color: Color3?, thickness: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color or Theme.Colors.PanelStroke
	s.Thickness = thickness or Theme.Sizes.Stroke
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	return s
end

local function padding(amount: number?): UIPadding
	local p = Instance.new("UIPadding")
	local v = UDim.new(0, amount or Theme.Sizes.Padding)
	p.PaddingTop = v
	p.PaddingBottom = v
	p.PaddingLeft = v
	p.PaddingRight = v
	return p
end

local function listLayout(direction: Enum.FillDirection, gap: number?, alignH: Enum.HorizontalAlignment?, alignV: Enum.VerticalAlignment?): UIListLayout
	local l = Instance.new("UIListLayout")
	l.FillDirection = direction
	l.Padding = UDim.new(0, gap or Theme.Sizes.Gap)
	l.HorizontalAlignment = alignH or Enum.HorizontalAlignment.Center
	l.VerticalAlignment = alignV or Enum.VerticalAlignment.Center
	l.SortOrder = Enum.SortOrder.LayoutOrder
	return l
end

local function makeButton(text: string, layoutOrder: number, primary: boolean?): TextButton
	local btn = instance("TextButton", {
		Name = text:gsub("%s+", "") .. "Button",
		AutoButtonColor = false,
		BackgroundColor3 = primary and Theme.Colors.Primary or Theme.Colors.Panel,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 56),
		Font = Theme.Fonts.Button,
		Text = text,
		TextColor3 = primary and Color3.fromRGB(15, 18, 26) or Theme.Colors.TextPrimary,
		TextSize = 22,
		LayoutOrder = layoutOrder,
		AutoLocalize = false,
	}) :: TextButton
	corner().Parent = btn
	if not primary then
		stroke().Parent = btn
	end
	return btn
end

----------------------------------------------------------------
-- LobbyUI class
----------------------------------------------------------------

export type LobbyUI = {
	Mount: (self: LobbyUI) -> (),
	Show: (self: LobbyUI) -> (),
	Hide: (self: LobbyUI) -> (),
	Destroy: (self: LobbyUI) -> (),
	GetSelectedMap: (self: LobbyUI) -> string,
	GetTargetingMode: (self: LobbyUI) -> string,
	GetGraphicsQuality: (self: LobbyUI) -> string,  -- Patch 18.2: "Low" | "High"
	OnPlayPressed: (self: LobbyUI, fn: (mapId: string) -> ()) -> (),
	OnSettingsPressed: (self: LobbyUI, fn: () -> ()) -> (),
	OnTargetingModeChanged: (self: LobbyUI, fn: (mode: string) -> ()) -> (),
	OnGraphicsQualityChanged: (self: LobbyUI, fn: (quality: string) -> ()) -> (),
}

local LobbyUI = {}
LobbyUI.__index = LobbyUI

function LobbyUI.new(): LobbyUI
	local self = setmetatable({}, LobbyUI)
	self._selectedMap = "Field"
	self._targetingMode = TargetingModes.DEFAULT
	self._quality = "Low"  -- Patch 18.2: дефолт совпадает с PlayerProfile.quality
	self._screen = nil :: ScreenGui?
	self._mapOverlay = nil :: Frame?
	self._settingsOverlay = nil :: Frame?
	self._mapLabel = nil :: TextLabel?
	self._targetingButtons = {} :: { [string]: TextButton }
	self._qualityButtons = {} :: { [string]: TextButton }  -- Patch 18.2
	self._playHandlers = {} :: { (mapId: string) -> () }
	self._settingsHandlers = {} :: { () -> () }
	self._targetingHandlers = {} :: { (mode: string) -> () }
	self._qualityHandlers = {} :: { (quality: string) -> () }  -- Patch 18.2
	return (self :: any) :: LobbyUI
end

function LobbyUI:_buildMapOverlay(): Frame
	local self = self :: any

	local overlay = instance("Frame", {
		Name = "MapOverlay",
		BackgroundColor3 = Theme.Colors.PanelOverlay,
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 10,
	}) :: Frame

	local panel = instance("Frame", {
		Name = "Panel",
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(520, 420),
		ZIndex = 11,
	}) :: Frame
	corner().Parent = panel
	stroke().Parent = panel
	padding(20).Parent = panel
	panel.Parent = overlay

	local title = instance("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 36),
		Font = Theme.Fonts.Title,
		Text = "Select Map",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 26,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 1,
		ZIndex = 12,
	})
	title.Parent = panel

	local list = instance("ScrollingFrame", {
		Name = "MapList",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -90),
		Position = UDim2.fromOffset(0, 44),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.Colors.PanelStroke,
		ZIndex = 12,
	}) :: ScrollingFrame
	listLayout(Enum.FillDirection.Vertical, 8, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Top).Parent = list
	list.Parent = panel

	-- Карточки карт
	for i, map in ipairs(MAPS) do
		local card = instance("TextButton", {
			Name = "Map_" .. map.id,
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Colors.Background,
			BorderSizePixel = 0,
			Size = UDim2.new(1, -8, 0, 80),
			Text = "",
			LayoutOrder = i,
			ZIndex = 12,
		}) :: TextButton
		corner().Parent = card
		local cardStroke = stroke()
		cardStroke.Name = "SelectionStroke"
		cardStroke.Color = (map.id == self._selectedMap) and Theme.Colors.Selected or Theme.Colors.PanelStroke
		cardStroke.Thickness = (map.id == self._selectedMap) and 2 or 1
		cardStroke.Parent = card
		padding(12).Parent = card

		local nameLabel = instance("TextLabel", {
			Name = "Name",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 22),
			Font = Theme.Fonts.Button,
			Text = map.name,
			TextColor3 = Theme.Colors.TextPrimary,
			TextSize = 20,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 13,
		})
		nameLabel.Parent = card

		local descLabel = instance("TextLabel", {
			Name = "Description",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 26),
			Size = UDim2.new(1, 0, 0, 18),
			Font = Theme.Fonts.Body,
			Text = map.description,
			TextColor3 = Theme.Colors.TextSecondary,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 13,
		})
		descLabel.Parent = card

		local priceText = (map.price == 0) and "FREE" or (tostring(map.price) .. " coins")
		local priceLabel = instance("TextLabel", {
			Name = "Price",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.fromOffset(120, 24),
			Font = Theme.Fonts.Mono,
			Text = priceText,
			TextColor3 = map.unlocked and Theme.Colors.Primary or Theme.Colors.TextDisabled,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Right,
			ZIndex = 13,
		})
		priceLabel.Parent = card

		card.MouseButton1Click:Connect(function()
			if not map.unlocked then
				-- TODO: тут будет логика покупки в будущем; пока тихо игнорим
				return
			end
			self._selectedMap = map.id
			-- обновляем визуал выделения
			for _, otherCard in ipairs(list:GetChildren()) do
				if otherCard:IsA("TextButton") then
					local s = otherCard:FindFirstChild("SelectionStroke") :: UIStroke?
					if s then
						local isSelected = otherCard.Name == ("Map_" .. map.id)
						s.Color = isSelected and Theme.Colors.Selected or Theme.Colors.PanelStroke
						s.Thickness = isSelected and 2 or 1
					end
				end
			end
			-- обновляем подпись под Play
			if self._mapLabel then
				self._mapLabel.Text = "Map: " .. map.name
			end
		end)

		card.Parent = list
	end

	-- Close button
	local closeBtn = instance("TextButton", {
		Name = "CloseButton",
		AutoButtonColor = false,
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, 0),
		Size = UDim2.fromOffset(120, 36),
		Font = Theme.Fonts.Button,
		Text = "Close",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 16,
		ZIndex = 12,
	}) :: TextButton
	corner().Parent = closeBtn
	stroke().Parent = closeBtn
	closeBtn.MouseButton1Click:Connect(function()
		overlay.Visible = false
	end)
	closeBtn.Parent = panel

	-- клик по фону тоже закрывает
	overlay.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			-- если клик пришёл прямо в overlay (не в panel), закрываем
			-- (panel перехватит свои клики, потому что у него BackgroundTransparency < 1)
			-- здесь упрощаем: оставляем только Close button
		end
	end)

	return overlay
end

function LobbyUI:_buildSettingsOverlay(): Frame
	local self = self :: any

	local overlay = instance("Frame", {
		Name = "SettingsOverlay",
		BackgroundColor3 = Theme.Colors.PanelOverlay,
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 10,
	}) :: Frame

	local panel = instance("Frame", {
		Name = "Panel",
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(460, 480),  -- Patch 18.2: +120 под секцию Graphics
		ZIndex = 11,
	}) :: Frame
	corner().Parent = panel
	stroke().Parent = panel
	padding(20).Parent = panel
	panel.Parent = overlay

	local title = instance("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 32),
		Font = Theme.Fonts.Title,
		Text = "Settings",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 24,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	})
	title.Parent = panel

	local sectionTitle = instance("TextLabel", {
		Name = "TargetingTitle",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 44),
		Size = UDim2.new(1, 0, 0, 22),
		Font = Theme.Fonts.Button,
		Text = "Auto-Attack Target",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	})
	sectionTitle.Parent = panel

	local sectionDesc = instance("TextLabel", {
		Name = "TargetingDesc",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 68),
		Size = UDim2.new(1, 0, 0, 18),
		Font = Theme.Fonts.Body,
		Text = "Кого автоатака бьёт первым",
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	})
	sectionDesc.Parent = panel

	-- Контейнер списка кнопок-режимов.
	local list = instance("Frame", {
		Name = "ModeList",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 180),
		ZIndex = 12,
	}) :: Frame
	listLayout(Enum.FillDirection.Vertical, 8, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Top).Parent = list
	list.Parent = panel

	local function refreshSelection()
		for modeId, btn in pairs(self._targetingButtons) do
			local s = btn:FindFirstChild("SelectionStroke") :: UIStroke?
			local isSelected = (modeId == self._targetingMode)
			if s then
				s.Color = isSelected and Theme.Colors.Selected or Theme.Colors.PanelStroke
				s.Thickness = isSelected and 2 or 1
			end
			btn.BackgroundColor3 = isSelected and Theme.Colors.Background or Theme.Colors.Panel
		end
	end

	for i, entry in ipairs(TargetingModes.LIST) do
		local btn = instance("TextButton", {
			Name = "Mode_" .. entry.id,
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Colors.Panel,
			BorderSizePixel = 0,
			Size = UDim2.new(1, -8, 0, 52),
			Text = "",
			LayoutOrder = i,
			ZIndex = 13,
		}) :: TextButton
		corner().Parent = btn
		local btnStroke = stroke()
		btnStroke.Name = "SelectionStroke"
		btnStroke.Parent = btn
		padding(10).Parent = btn

		local nameLabel = instance("TextLabel", {
			Name = "Name",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 20),
			Font = Theme.Fonts.Button,
			Text = entry.displayName,
			TextColor3 = Theme.Colors.TextPrimary,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 14,
		})
		nameLabel.Parent = btn

		local descLabel = instance("TextLabel", {
			Name = "Description",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.new(1, 0, 0, 16),
			Font = Theme.Fonts.Body,
			Text = entry.description,
			TextColor3 = Theme.Colors.TextSecondary,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 14,
		})
		descLabel.Parent = btn

		btn.MouseButton1Click:Connect(function()
			if self._targetingMode == entry.id then return end
			self._targetingMode = entry.id
			refreshSelection()
			for _, fn in ipairs(self._targetingHandlers) do
				task.spawn(fn, entry.id)
			end
		end)

		btn.Parent = list
		self._targetingButtons[entry.id] = btn
	end
	refreshSelection()

	------------------------------------------------------------
	-- Patch 18.2: секция Graphics Quality (Low / High)
	------------------------------------------------------------
	local gfxTitle = instance("TextLabel", {
		Name = "GraphicsTitle",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 288),
		Size = UDim2.new(1, 0, 0, 22),
		Font = Theme.Fonts.Button,
		Text = "Graphics Quality",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	})
	gfxTitle.Parent = panel

	local gfxDesc = instance("TextLabel", {
		Name = "GraphicsDesc",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 312),
		Size = UDim2.new(1, 0, 0, 18),
		Font = Theme.Fonts.Body,
		Text = "Low: красные кубы. High: модельки BaseEnemy.",
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	})
	gfxDesc.Parent = panel

	local gfxRow = instance("Frame", {
		Name = "GraphicsRow",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 336),
		Size = UDim2.new(1, 0, 0, 52),
		ZIndex = 12,
	}) :: Frame
	listLayout(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent = gfxRow
	gfxRow.Parent = panel

	local function refreshQualitySelection()
		for q, btn in pairs(self._qualityButtons) do
			local s = btn:FindFirstChild("SelectionStroke") :: UIStroke?
			local isSelected = (q == self._quality)
			if s then
				s.Color = isSelected and Theme.Colors.Selected or Theme.Colors.PanelStroke
				s.Thickness = isSelected and 2 or 1
			end
			btn.BackgroundColor3 = isSelected and Theme.Colors.Background or Theme.Colors.Panel
		end
	end

	local QUALITY_LIST = {
		{ id = "Low",  displayName = "Low",  description = "Красные кубы (быстро)" },
		{ id = "High", displayName = "High", description = "Модельки BaseEnemy" },
	}
	for i, entry in ipairs(QUALITY_LIST) do
		local btn = instance("TextButton", {
			Name = "Quality_" .. entry.id,
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Colors.Panel,
			BorderSizePixel = 0,
			Size = UDim2.new(0.5, -4, 1, 0),
			Text = "",
			LayoutOrder = i,
			ZIndex = 13,
		}) :: TextButton
		corner().Parent = btn
		local btnStroke = stroke()
		btnStroke.Name = "SelectionStroke"
		btnStroke.Parent = btn
		padding(10).Parent = btn

		local nameLabel = instance("TextLabel", {
			Name = "Name",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 20),
			Font = Theme.Fonts.Button,
			Text = entry.displayName,
			TextColor3 = Theme.Colors.TextPrimary,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 14,
		})
		nameLabel.Parent = btn

		local descLabel = instance("TextLabel", {
			Name = "Description",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.new(1, 0, 0, 16),
			Font = Theme.Fonts.Body,
			Text = entry.description,
			TextColor3 = Theme.Colors.TextSecondary,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 14,
		})
		descLabel.Parent = btn

		btn.MouseButton1Click:Connect(function()
			if self._quality == entry.id then return end
			self._quality = entry.id
			refreshQualitySelection()
			for _, fn in ipairs(self._qualityHandlers) do
				task.spawn(fn, entry.id)
			end
		end)

		btn.Parent = gfxRow
		self._qualityButtons[entry.id] = btn
	end
	refreshQualitySelection()

	local closeBtn = instance("TextButton", {
		Name = "CloseButton",
		AutoButtonColor = false,
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, 0),
		Size = UDim2.fromOffset(120, 36),
		Font = Theme.Fonts.Button,
		Text = "Close",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 16,
		ZIndex = 12,
	}) :: TextButton
	corner().Parent = closeBtn
	stroke().Parent = closeBtn
	closeBtn.MouseButton1Click:Connect(function()
		overlay.Visible = false
	end)
	closeBtn.Parent = panel

	return overlay
end

function LobbyUI:Mount()
	local self = self :: any
	if self._screen then
		return
	end

	local playerGui = LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui

	local screen = instance("ScreenGui", {
		Name = "LobbyUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 50,
		Enabled = false,
	}) :: ScreenGui

	-- Фон
	local bg = instance("Frame", {
		Name = "Background",
		BackgroundColor3 = Theme.Colors.Background,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	}) :: Frame
	bg.Parent = screen

	-- Главная панель в центре
	local panel = instance("Frame", {
		Name = "MainPanel",
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 480),
	}) :: Frame
	corner().Parent = panel
	stroke().Parent = panel
	padding(28).Parent = panel
	listLayout(Enum.FillDirection.Vertical, 14, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Top).Parent = panel
	panel.Parent = bg

	-- Заголовок
	local title = instance("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		Font = Theme.Fonts.Title,
		Text = "BULLET HEAVEN",
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 32,
		LayoutOrder = 1,
	})
	title.Parent = panel

	local subtitle = instance("TextLabel", {
		Name = "Subtitle",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 22),
		Font = Theme.Fonts.Body,
		Text = "wave survival roguelite",
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 16,
		LayoutOrder = 2,
	})
	subtitle.Parent = panel

	-- Спейсер
	local spacer = instance("Frame", {
		Name = "Spacer",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 12),
		LayoutOrder = 3,
	})
	spacer.Parent = panel

	-- Кнопки
	local playBtn = makeButton("Play", 4, true)
	playBtn.Parent = panel

	local mapLabel = instance("TextLabel", {
		Name = "MapLabel",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 18),
		Font = Theme.Fonts.Body,
		Text = "Map: " .. self._selectedMap,
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 14,
		LayoutOrder = 5,
	}) :: TextLabel
	mapLabel.Parent = panel
	self._mapLabel = mapLabel

	local mapBtn = makeButton("Select Map", 6, false)
	mapBtn.Parent = panel

	local settingsBtn = makeButton("Settings", 7, false)
	settingsBtn.Parent = panel

	-- Overlays
	local mapOverlay = self:_buildMapOverlay()
	mapOverlay.Parent = screen
	self._mapOverlay = mapOverlay

	local settingsOverlay = self:_buildSettingsOverlay()
	settingsOverlay.Parent = screen
	self._settingsOverlay = settingsOverlay

	-- Wires
	playBtn.MouseButton1Click:Connect(function()
		for _, fn in ipairs(self._playHandlers) do
			task.spawn(fn, self._selectedMap)
		end
	end)

	mapBtn.MouseButton1Click:Connect(function()
		mapOverlay.Visible = true
	end)

	settingsBtn.MouseButton1Click:Connect(function()
		for _, fn in ipairs(self._settingsHandlers) do
			task.spawn(fn)
		end
		settingsOverlay.Visible = true
	end)

	-- Hover-эффект на primary
	playBtn.MouseEnter:Connect(function() playBtn.BackgroundColor3 = Theme.Colors.PrimaryHover end)
	playBtn.MouseLeave:Connect(function() playBtn.BackgroundColor3 = Theme.Colors.Primary end)

	screen.Parent = playerGui
	self._screen = screen
end

function LobbyUI:Show()
	local self = self :: any
	if self._screen then
		self._screen.Enabled = true
	end
end

function LobbyUI:Hide()
	local self = self :: any
	if self._screen then
		self._screen.Enabled = false
		if self._mapOverlay then
			self._mapOverlay.Visible = false
		end
		if self._settingsOverlay then
			self._settingsOverlay.Visible = false
		end
	end
end

function LobbyUI:Destroy()
	local self = self :: any
	if self._screen then
		self._screen:Destroy()
		self._screen = nil
	end
	self._playHandlers = {}
	self._settingsHandlers = {}
end

function LobbyUI:GetSelectedMap(): string
	return (self :: any)._selectedMap
end

function LobbyUI:GetTargetingMode(): string
	return (self :: any)._targetingMode
end

function LobbyUI:OnPlayPressed(fn: (mapId: string) -> ())
	table.insert((self :: any)._playHandlers, fn)
end

function LobbyUI:OnSettingsPressed(fn: () -> ())
	table.insert((self :: any)._settingsHandlers, fn)
end

function LobbyUI:OnTargetingModeChanged(fn: (mode: string) -> ())
	table.insert((self :: any)._targetingHandlers, fn)
end

-- Patch 18.2.
function LobbyUI:GetGraphicsQuality(): string
	return (self :: any)._quality
end

function LobbyUI:OnGraphicsQualityChanged(fn: (quality: string) -> ())
	table.insert((self :: any)._qualityHandlers, fn)
end

return LobbyUI
