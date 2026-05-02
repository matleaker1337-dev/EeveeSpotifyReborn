--!strict
--[[
	DeathUI (client)
	================
	Минимальный экран смерти. Показывается, когда сервер
	перевёл игрока в state Death.

	Кнопки:
		- Restart -> RequestStartGame({ mapId = последняя карта })
		- Exit    -> RequestReturnLobby()

	Статы забега подтягиваются из RunEnded-ремоута (UIController вызывает
	SetStats({ wave, kills, timeAlive }) перед Show()):

		Wave  N
		Kills Y
		Time  mm:ss

	API:
		DeathUI.new() -> instance
		instance:Mount()
		instance:Show()
		instance:Hide()
		instance:SetStats({ wave, kills, timeAlive })
		instance:OnRestartPressed(fn)
		instance:OnExitPressed(fn)
]]

local Players = game:GetService("Players")
local Theme = require(script.Parent:WaitForChild("Theme"))

local LocalPlayer = Players.LocalPlayer
assert(LocalPlayer, "DeathUI requires LocalPlayer")

----------------------------------------------------------------

local function instance(className: string, props: { [string]: any }): Instance
	local inst = Instance.new(className)
	for k, v in pairs(props) do (inst :: any)[k] = v end
	return inst
end

local function corner(): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = Theme.Sizes.CornerRadius
	return c
end

local function stroke(): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = Theme.Colors.PanelStroke
	s.Thickness = Theme.Sizes.Stroke
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	return s
end

local function makeButton(text: string, primary: boolean): TextButton
	local btn = instance("TextButton", {
		AutoButtonColor = false,
		BackgroundColor3 = primary and Theme.Colors.Primary or Theme.Colors.Panel,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(180, 48),
		Font = Theme.Fonts.Button,
		Text = text,
		TextColor3 = primary and Color3.fromRGB(15, 18, 26) or Theme.Colors.TextPrimary,
		TextSize = 20,
		AutoLocalize = false,
	}) :: TextButton
	corner().Parent = btn
	if not primary then stroke().Parent = btn end
	return btn
end

----------------------------------------------------------------

local DeathUI = {}
DeathUI.__index = DeathUI

export type RunStats = {
	wave: number,
	kills: number,
	timeAlive: number,
}

export type DeathUI = {
	Mount: (self: DeathUI) -> (),
	Show: (self: DeathUI) -> (),
	Hide: (self: DeathUI) -> (),
	SetStats: (self: DeathUI, stats: RunStats) -> (),
	Destroy: (self: DeathUI) -> (),
	OnRestartPressed: (self: DeathUI, fn: () -> ()) -> (),
	OnExitPressed: (self: DeathUI, fn: () -> ()) -> (),
}

function DeathUI.new(): DeathUI
	local self = setmetatable({}, DeathUI) :: any
	self._screen = nil
	self._waveLabel = nil
	self._killsLabel = nil
	self._timeLabel = nil
	self._restartHandlers = {} :: { () -> () }
	self._exitHandlers = {} :: { () -> () }
	return self :: DeathUI
end

function DeathUI:Mount()
	local self = self :: any
	if self._screen then return end

	local pg = LocalPlayer:WaitForChild("PlayerGui")

	local screen = instance("ScreenGui", {
		Name = "DeathUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 60,
		Enabled = false,
	}) :: ScreenGui

	-- Полупрозрачная заливка экрана.
	local bg = instance("Frame", {
		Name = "Background",
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 0.3,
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
		Size = UDim2.fromOffset(440, 340),
	}) :: Frame
	corner().Parent = panel
	stroke().Parent = panel
	panel.Parent = bg

	local title = instance("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 28),
		Size = UDim2.new(1, -40, 0, 50),
		Font = Theme.Fonts.Title,
		Text = "YOU DIED",
		TextColor3 = Color3.fromRGB(220, 60, 60),
		TextSize = 40,
	})
	title.Parent = panel

	local subtitle = instance("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 84),
		Size = UDim2.new(1, -40, 0, 22),
		Font = Theme.Fonts.Body,
		Text = "Враги тебя одолели.",
		TextColor3 = Theme.Colors.TextSecondary,
		TextSize = 16,
	})
	subtitle.Parent = panel

	-- Stats: Wave / Kills / Time. Берутся из RunEnded-ремоута (см. SetStats).
	local statsContainer = instance("Frame", {
		Name = "Stats",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 120),
		Size = UDim2.new(1, -80, 0, 110),
	}) :: Frame
	statsContainer.Parent = panel
	instance("UIListLayout", {
		Parent = statsContainer,
		Padding = UDim.new(0, 6),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Top,
		SortOrder = Enum.SortOrder.LayoutOrder,
	})

	local function makeStatLabel(name: string, layoutOrder: number): TextLabel
		local lbl = instance("TextLabel", {
			Name = name,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 26),
			Font = Theme.Fonts.Mono,
			Text = "",
			TextColor3 = Theme.Colors.TextPrimary,
			TextSize = 20,
			TextXAlignment = Enum.TextXAlignment.Center,
			LayoutOrder = layoutOrder,
		}) :: TextLabel
		lbl.Parent = statsContainer
		return lbl
	end
	self._waveLabel  = makeStatLabel("WaveStat",  1)
	self._killsLabel = makeStatLabel("KillsStat", 2)
	self._timeLabel  = makeStatLabel("TimeStat",  3)

	local restartBtn = makeButton("Restart", true)
	restartBtn.Name = "RestartButton"
	restartBtn.AnchorPoint = Vector2.new(1, 1)
	restartBtn.Position = UDim2.new(0.5, -8, 1, -20)
	restartBtn.Parent = panel

	local exitBtn = makeButton("Exit", false)
	exitBtn.Name = "ExitButton"
	exitBtn.AnchorPoint = Vector2.new(0, 1)
	exitBtn.Position = UDim2.new(0.5, 8, 1, -20)
	exitBtn.Parent = panel

	restartBtn.MouseButton1Click:Connect(function()
		for _, fn in ipairs(self._restartHandlers) do task.spawn(fn) end
	end)
	exitBtn.MouseButton1Click:Connect(function()
		for _, fn in ipairs(self._exitHandlers) do task.spawn(fn) end
	end)

	-- Hover на primary
	restartBtn.MouseEnter:Connect(function() restartBtn.BackgroundColor3 = Theme.Colors.PrimaryHover end)
	restartBtn.MouseLeave:Connect(function() restartBtn.BackgroundColor3 = Theme.Colors.Primary end)

	screen.Parent = pg
	self._screen = screen
end

function DeathUI:Show()
	local self = self :: any
	if self._screen then self._screen.Enabled = true end
end

function DeathUI:Hide()
	local self = self :: any
	if self._screen then self._screen.Enabled = false end
end

--[[
	SetStats(stats)
	stats = { wave: number, kills: number, timeAlive: number }
	UIController вызывает на RunEnded ремоут. Можно вызвать ДО или ПОСЛЕ Show().
]]
function DeathUI:SetStats(stats: RunStats)
	local self = self :: any
	if self._waveLabel then
		self._waveLabel.Text = ("Wave  %d"):format(stats.wave)
	end
	if self._killsLabel then
		self._killsLabel.Text = ("Kills %d"):format(stats.kills)
	end
	if self._timeLabel then
		local secs = math.max(0, math.floor(stats.timeAlive + 0.5))
		local mm = math.floor(secs / 60)
		local ss = secs - mm * 60
		self._timeLabel.Text = ("Time  %02d:%02d"):format(mm, ss)
	end
end

function DeathUI:Destroy()
	local self = self :: any
	if self._screen then
		self._screen:Destroy()
		self._screen = nil
	end
	self._restartHandlers = {}
	self._exitHandlers = {}
end

function DeathUI:OnRestartPressed(fn: () -> ())
	table.insert((self :: any)._restartHandlers, fn)
end

function DeathUI:OnExitPressed(fn: () -> ())
	table.insert((self :: any)._exitHandlers, fn)
end

return DeathUI
