--!strict
--[[
	Theme
	Единый источник цветов/шрифтов/радиусов для всего клиентского UI.
	Меняешь здесь — меняется везде.
]]

local Theme = {}

Theme.Colors = {
	Background      = Color3.fromRGB(18, 20, 26),
	Panel           = Color3.fromRGB(28, 32, 42),
	PanelStroke     = Color3.fromRGB(60, 68, 88),
	PanelOverlay    = Color3.fromRGB(0, 0, 0),  -- используется с Transparency

	Primary         = Color3.fromRGB(96, 165, 250),  -- голубой акцент
	PrimaryHover    = Color3.fromRGB(125, 184, 255),
	Danger          = Color3.fromRGB(248, 113, 113),

	TextPrimary     = Color3.fromRGB(240, 244, 255),
	TextSecondary   = Color3.fromRGB(160, 170, 190),
	TextDisabled    = Color3.fromRGB(110, 118, 138),

	Selected        = Color3.fromRGB(96, 165, 250),
	Unselected      = Color3.fromRGB(50, 56, 72),
}

Theme.Fonts = {
	Title  = Enum.Font.GothamBold,
	Body   = Enum.Font.Gotham,
	Button = Enum.Font.GothamSemibold,
	Mono   = Enum.Font.Code,
}

Theme.Sizes = {
	CornerRadius = UDim.new(0, 10),
	Stroke       = 1,
	Padding      = 12,
	Gap          = 8,
}

table.freeze(Theme.Colors)
table.freeze(Theme.Fonts)
table.freeze(Theme.Sizes)
table.freeze(Theme)

return Theme
