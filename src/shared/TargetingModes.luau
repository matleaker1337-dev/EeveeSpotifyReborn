--!strict
--[[
	TargetingModes (shared)
	=======================
	Перечень режимов автоприцеливания для авто-атаки игрока.

	Любой код, который хочет проверить mode, должен вызывать `IsValid(mode)` —
	это защита от рассинхрона клиент/сервер (вдруг клиент шлёт что попало).

	Используется:
		- сервер CombatSystem (чтобы выбрать цель)
		- клиент SettingsPanel (чтобы рисовать кнопки выбора)
		- ремоут SetTargetingMode (валидация на стороне сервера)
]]

local TargetingModes = {}

export type TargetingMode = "Nearest" | "LowestHP" | "HighestHP"

TargetingModes.NEAREST    = "Nearest" :: TargetingMode
TargetingModes.LOWEST_HP  = "LowestHP" :: TargetingMode
TargetingModes.HIGHEST_HP = "HighestHP" :: TargetingMode

TargetingModes.DEFAULT = TargetingModes.NEAREST

TargetingModes.LIST = table.freeze({
	{ id = "Nearest",   displayName = "Nearest",    description = "Самый близкий враг" },
	{ id = "LowestHP",  displayName = "Lowest HP",  description = "Враг с наименьшим HP" },
	{ id = "HighestHP", displayName = "Highest HP", description = "Враг с наибольшим HP" },
})

local VALID = table.freeze({
	Nearest   = true,
	LowestHP  = true,
	HighestHP = true,
})

function TargetingModes.IsValid(value: any): boolean
	return type(value) == "string" and VALID[value] == true
end

function TargetingModes.Coerce(value: any): TargetingMode
	if TargetingModes.IsValid(value) then
		return value :: TargetingMode
	end
	return TargetingModes.DEFAULT
end

return TargetingModes
