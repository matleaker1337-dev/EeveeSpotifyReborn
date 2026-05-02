--!strict
--[[
	Version
	=======
	Единая точка истины по версии игры. Используется клиентом для отображения
	"v.18.4" в правом верхнем углу экрана (см. `client/ui/VersionLabel.luau`).

	Правило: при каждом новом патче меняем ТОЛЬКО эту константу
	(никаких других мест в коде, где номер патча захардкожен).
	Формат: "<major>.<minor>", без префикса "v" — префикс рисует UI.
]]

local Version = {}

-- Patch 18.4 — добавлен сам этот модуль и UI-лейбл версии.
-- Patch 18.5 — fix скейла BaseEnemy с учётом SpecialMesh.Scale.
Version.VERSION = "18.5"

-- Хелпер на случай, если UI хочет получить уже отформатированную строку.
function Version.Display(): string
	return "v." .. Version.VERSION
end

return Version
