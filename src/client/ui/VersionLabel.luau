--!strict
--[[
	VersionLabel (Patch 18.4)
	=========================
	Маленький TextLabel в правом-верхнем углу экрана с текущей версией игры.
	Видим всегда (Lobby / Loading / InGame / Death) — не зависит от FSM.

	Источник версии — `shared/Version.luau`. Чтобы поменять — отредактируй
	`Version.VERSION` там; этот модуль не трогать.

	Снаружи (client/ui/init.luau):
		local versionLabel = VersionLabel.new()
		versionLabel:Mount()
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Version = require(Shared:WaitForChild("Version"))

local Theme = require(script.Parent:WaitForChild("Theme"))

local LocalPlayer = Players.LocalPlayer

local VersionLabel = {}
VersionLabel.__index = VersionLabel

export type VersionLabel = {
	Mount: (self: VersionLabel) -> (),
	Destroy: (self: VersionLabel) -> (),
}

function VersionLabel.new(): VersionLabel
	local self = setmetatable({}, VersionLabel)
	self._screen = nil :: ScreenGui?
	return (self :: any) :: VersionLabel
end

function VersionLabel:Mount()
	local self = self :: any
	if self._screen then return end

	local playerGui = LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui

	local screen = Instance.new("ScreenGui")
	screen.Name = "VersionLabel"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 100  -- поверх всего, чтобы не перекрывалось другими ScreenGui
	screen.Parent = playerGui

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.AnchorPoint = Vector2.new(1, 0)
	label.Position = UDim2.new(1, -8, 0, 6)  -- 8 px от правого края, 6 px от верха
	label.Size = UDim2.fromOffset(120, 22)
	label.BackgroundColor3 = Theme.Colors.Panel
	label.BackgroundTransparency = 0.35
	label.BorderSizePixel = 0
	label.Font = Theme.Fonts.Mono
	label.Text = Version.Display()
	label.TextColor3 = Theme.Colors.TextSecondary
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Right
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = screen

	-- Закруглённые углы + лёгкий padding справа.
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = label

	local padding = Instance.new("UIPadding")
	padding.PaddingRight = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.Parent = label

	self._screen = screen
end

function VersionLabel:Destroy()
	local self = self :: any
	if self._screen then
		self._screen:Destroy()
		self._screen = nil
	end
end

return VersionLabel
