--!strict
--[[
	LevelUpModal (client)
	=====================
	Overlay-окошко, появляющееся, когда сервер шлёт `LevelUpPending`.
	Показывает 3 карточки выбора; клик по карточке шлёт
	`ConfirmUpgrade(id)` обратно на сервер (id может быть upgradeId или
	abilityId — сервер разруливает по profile.pendingKind, см. Patch 17).

	Patch 17: payload = { kind = "Stat" | "Ability", cards = {...} }.
	Заголовок и подзаголовок меняются в зависимости от kind:
		Stat    → «LEVEL UP / Выбери одно улучшение»
		Ability → «NEW ABILITY / Выбери способность» (раз в 5 уровней, max 4 за игру)

	API:
		LevelUpModal.new() -> instance
		instance:Mount()
		instance:ShowChoices(payload)   -- { kind, cards } | { Card } (legacy)
		instance:Hide()
		instance:OnConfirm(fn)          -- fn(id)
		instance:Destroy()
]]

local Players = game:GetService("Players")
local Theme = require(script.Parent:WaitForChild("Theme"))

local LocalPlayer = Players.LocalPlayer
assert(LocalPlayer, "LevelUpModal requires LocalPlayer")

----------------------------------------------------------------

export type Card = {
	id: string,
	displayName: string,
	description: string,
}

----------------------------------------------------------------

local function instance(className: string, props: { [string]: any }): Instance
	local inst = Instance.new(className)
	for k, v in pairs(props) do (inst :: any)[k] = v end
	return inst
end

local function corner(radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	return c
end

local function stroke(): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = Theme.Colors.PanelStroke
	s.Thickness = Theme.Sizes.Stroke
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	return s
end

----------------------------------------------------------------

local LevelUpModal = {}
LevelUpModal.__index = LevelUpModal

export type LevelUpModal = {
	Mount: (self: LevelUpModal) -> (),
	ShowChoices: (self: LevelUpModal, payload: any) -> (),
	Hide: (self: LevelUpModal) -> (),
	OnConfirm: (self: LevelUpModal, fn: (id: string) -> ()) -> (),
	Destroy: (self: LevelUpModal) -> (),
}

export type LevelUpKind = "Stat" | "Ability"
export type LevelUpPayload = {
	kind: LevelUpKind,
	cards: { Card },
}

function LevelUpModal.new(): LevelUpModal
	local self = setmetatable({}, LevelUpModal) :: any
	self._screen = nil
	self._cardsContainer = nil
	self._title = nil
	self._subtitle = nil
	self._cardButtons = {} :: { TextButton }
	self._handlers = {} :: { (id: string) -> () }
	return self :: LevelUpModal
end

function LevelUpModal:Mount()
	local self = self :: any
	if self._screen then return end

	local pg = LocalPlayer:WaitForChild("PlayerGui")

	local screen = instance("ScreenGui", {
		Name = "LevelUpModal",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 70,
		Enabled = false,
	}) :: ScreenGui

	-- Фон-блокатор. ВАЖНО: разрешаем клики, чтобы сквозь модалку нельзя было
	-- бить по миру (иначе автоатака могла бы продолжаться визуально).
	local bg = instance("Frame", {
		Name = "Background",
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	}) :: Frame
	bg.Parent = screen

	local panel = instance("Frame", {
		Name = "Panel",
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(720, 360),
	}) :: Frame
	corner(12).Parent = panel
	stroke().Parent = panel
	panel.Parent = bg

	local title = instance("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 20),
		Size = UDim2.new(1, -40, 0, 36),
		Font = Theme.Fonts.Title,
		Text = "LEVEL UP",
		TextColor3 = Color3.fromRGB(80, 200, 255),
		TextSize = 28,
	}) :: TextLabel
	title.Parent = panel

	local subtitle = instance("TextLabel", {
		Name = "Subtitle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 60),
		Size = UDim2.new(1, -40, 0, 20),
		Font = Theme.Fonts.Body,
		Text = "Выбери одно улучшение",
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 16,
	})
	subtitle.Parent = panel

	-- Контейнер 3-х карточек, выкладывается через UIListLayout.
	local cardsContainer = instance("Frame", {
		Name = "Cards",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 100),
		Size = UDim2.new(1, -40, 1, -130),
	}) :: Frame
	cardsContainer.Parent = panel

	instance("UIListLayout", {
		Parent = cardsContainer,
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 14),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	})

	screen.Parent = pg

	self._screen = screen
	self._cardsContainer = cardsContainer
	self._title = title
	self._subtitle = subtitle
end

local function makeCardButton(card: Card, layoutOrder: number): TextButton
	local btn = instance("TextButton", {
		Name = "Card_" .. card.id,
		AutoButtonColor = false,
		BackgroundColor3 = Theme.Colors.Panel,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(210, 220),
		Text = "",
		LayoutOrder = layoutOrder,
	}) :: TextButton
	corner(10).Parent = btn
	stroke().Parent = btn

	local nameLabel = instance("TextLabel", {
		Name = "Name",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 24),
		Size = UDim2.new(1, -20, 0, 36),
		Font = Theme.Fonts.Title,
		Text = card.displayName,
		TextColor3 = Theme.Colors.TextPrimary,
		TextSize = 22,
		TextWrapped = true,
	}) :: TextLabel
	nameLabel.Parent = btn

	local divider = instance("Frame", {
		Name = "Divider",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 76),
		Size = UDim2.new(1, -40, 0, 1),
		BackgroundColor3 = Theme.Colors.PanelStroke,
		BorderSizePixel = 0,
	})
	divider.Parent = btn

	local descLabel = instance("TextLabel", {
		Name = "Description",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 90),
		Size = UDim2.new(1, -20, 1, -110),
		Font = Theme.Fonts.Body,
		Text = card.description,
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 16,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
	}) :: TextLabel
	descLabel.Parent = btn

	-- Hover-эффект.
	btn.MouseEnter:Connect(function()
		btn.BackgroundColor3 = Theme.Colors.Unselected
	end)
	btn.MouseLeave:Connect(function()
		btn.BackgroundColor3 = Theme.Colors.Panel
	end)

	return btn
end

--[[
	ShowChoices(payload)
	Patch 17: принимает
		- legacy { Card } (старый формат — kind по умолчанию "Stat")
		- new { kind, cards }
	Чистит предыдущие карточки, меняет заголовок по kind, рисует свежие,
	делает overlay видимым.
]]
function LevelUpModal:ShowChoices(payload: any)
	local self = self :: any
	if not self._screen then return end

	local kind: LevelUpKind = "Stat"
	local cards: { Card }
	if typeof(payload) == "table" and payload.cards then
		kind = (payload.kind == "Ability") and "Ability" or "Stat"
		cards = payload.cards
	else
		cards = payload :: { Card }
	end

	-- Обновляем заголовок по kind.
	if self._title and self._subtitle then
		if kind == "Ability" then
			self._title.Text = "NEW ABILITY"
			self._title.TextColor3 = Color3.fromRGB(255, 180, 90)
			self._subtitle.Text = "Выбери способность"
		else
			self._title.Text = "LEVEL UP"
			self._title.TextColor3 = Color3.fromRGB(80, 200, 255)
			self._subtitle.Text = "Выбери одно улучшение"
		end
	end

	-- Чистим прошлые карточки.
	for _, btn in ipairs(self._cardButtons) do
		btn:Destroy()
	end
	self._cardButtons = {}

	-- Создаём новые.
	for i, card in ipairs(cards) do
		local btn = makeCardButton(card, i)
		btn.Parent = self._cardsContainer
		btn.MouseButton1Click:Connect(function()
			-- Оптимистично прячем модалку. Сервер всё равно проверит id.
			self:Hide()
			for _, fn in ipairs(self._handlers) do
				task.spawn(fn, card.id)
			end
		end)
		table.insert(self._cardButtons, btn)
	end

	self._screen.Enabled = true
end

function LevelUpModal:Hide()
	local self = self :: any
	if self._screen then self._screen.Enabled = false end
end

function LevelUpModal:OnConfirm(fn: (id: string) -> ())
	table.insert((self :: any)._handlers, fn)
end

function LevelUpModal:Destroy()
	local self = self :: any
	for _, btn in ipairs(self._cardButtons) do
		btn:Destroy()
	end
	self._cardButtons = {}
	self._handlers = {}
	if self._screen then
		self._screen:Destroy()
		self._screen = nil
	end
end

return LevelUpModal
