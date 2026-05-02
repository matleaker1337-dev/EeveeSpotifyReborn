--!strict
--[[
	UIController
	============
	Маршрутизатор экранов: подписан на GameStateClient.StateChanged
	и показывает / прячет нужные UI в зависимости от состояния, плюс
	слушает combat-ремоуты сервера и пробрасывает в HP-бары / damage numbers /
	HUD игрока / LevelUpModal / DeathUI.

	Состояния -> экраны:
		Lobby   -> LobbyUI
		Loading -> (всё скрыто; HUD появится позже на следующем переходе)
		InGame  -> PlayerHud видим; EnemyHpBars / DamageNumbers активны;
		           LevelUpModal — может появиться по событию LevelUpPending
		Death   -> DeathUI; LevelUpModal принудительно прячется

	Combat-ремоуты:
		Server -> Client TargetChanged(part?)         -> зарезервирован под будущий target-маркер
		Server -> Client DamageDealt(part, dmg, ...)  -> EnemyHpBars.Show + DamageNumbers.Show
		Server -> Client EnemyKilled(part)            -> сейчас игнорим (звук/VFX позже)
		Server -> Client PlayerDamaged(dmg, hp, max)  -> PlayerHud:OnHit (flash)
		Server -> Client WaveStarted(wave, count)     -> PlayerHud:SetWave(wave)
		Server -> Client XpChanged(xp, level, next)   -> PlayerHud:SetXp(...)
		Server -> Client StatsChanged({dmg,...})      -> PlayerHud:SetStats(...)
		Server -> Client LevelUpPending(cards)        -> LevelUpModal:ShowChoices(cards)
		Server -> Client RunEnded({wave,kills,time})  -> DeathUI:SetStats(...)
		Client -> Server SetTargetingMode(mode)       -> по нажатию в LobbyUI Settings
		Client -> Server ConfirmUpgrade(id)           -> по клику на карточке в LevelUpModal

	Снаружи (client/init.client.luau):
		UIController.Init(gameStateClient)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local LobbyUI = require(script:WaitForChild("LobbyUI"))
local EnemyHpBars = require(script:WaitForChild("EnemyHpBars"))
local DamageNumbers = require(script:WaitForChild("DamageNumbers"))
local DeathUI = require(script:WaitForChild("DeathUI"))
local PlayerHud = require(script:WaitForChild("PlayerHud"))
local LevelUpModal = require(script:WaitForChild("LevelUpModal"))
local VersionLabel = require(script:WaitForChild("VersionLabel"))  -- Patch 18.4

local UIController = {}

local lobbyUi = nil :: any
local deathUi = nil :: any
local hpBars = nil :: any
local damageNumbers = nil :: any
local hud = nil :: any
local levelUpModal = nil :: any
local initialized = false

local function applyState(state: string)
	-- LobbyUI виден только в Lobby.
	if lobbyUi then
		if state == "Lobby" then lobbyUi:Show() else lobbyUi:Hide() end
	end
	-- DeathUI виден только в Death.
	if deathUi then
		if state == "Death" then deathUi:Show() else deathUi:Hide() end
	end
	-- HUD HP игрока виден только в InGame.
	if hud then
		if state == "InGame" then hud:Show() else hud:Hide() end
	end
	-- LevelUpModal живёт только во время InGame и появляется по событию.
	-- Любой выход из InGame (Death, Lobby, Loading) — гарантированно прячем.
	if levelUpModal and state ~= "InGame" then
		levelUpModal:Hide()
	end
	-- HP-бары врагов вне InGame не нужны — они авто-чистятся когда серверные
	-- Part'ы разрушаются, но на всякий случай делаем явный Unmount/Mount при
	-- переходе. Это и пул освобождает.
	if hpBars then
		if state == "InGame" then
			hpBars:Mount()
		else
			hpBars:Unmount()
		end
	end
end

function UIController.Init(gameStateClient: any)
	if initialized then
		return
	end
	initialized = true

	-- UIs
	lobbyUi = LobbyUI.new()
	lobbyUi:Mount()

	deathUi = DeathUI.new()
	deathUi:Mount()

	hud = PlayerHud.new()
	hud:Mount()

	hpBars = EnemyHpBars.new()
	-- :Mount() будет вызван в applyState("InGame")

	damageNumbers = DamageNumbers.new()

	levelUpModal = LevelUpModal.new()
	levelUpModal:Mount()

	-- Patch 18.4: версия игры (виден всегда, независимо от FSM).
	local versionLabel = VersionLabel.new()
	versionLabel:Mount()

	-- Lobby buttons
	lobbyUi:OnPlayPressed(function(mapId: string)
		print(("[UIController] Play pressed, mapId=%s"):format(mapId))
		gameStateClient.RequestStartGame({ mapId = mapId })
	end)

	lobbyUi:OnSettingsPressed(function()
		-- overlay открывается внутри LobbyUI; здесь только для совместимости / телеметрии
	end)

	-- Targeting mode -> server
	local setTargetingMode = Remotes.WaitForEvent(Remotes.Names.SetTargetingMode)
	lobbyUi:OnTargetingModeChanged(function(mode: string)
		print(("[UIController] targetingMode -> %s"):format(mode))
		setTargetingMode:FireServer(mode)
	end)
	-- Шлём начальный режим, чтобы сервер точно знал состояние.
	task.defer(function()
		setTargetingMode:FireServer(lobbyUi:GetTargetingMode())
	end)

	-- Patch 18.2: Graphics quality (Low / High) -> server.
	local setGraphicsQuality = Remotes.WaitForEvent(Remotes.Names.SetGraphicsQuality)
	lobbyUi:OnGraphicsQualityChanged(function(quality: string)
		print(("[UIController] graphicsQuality -> %s"):format(quality))
		setGraphicsQuality:FireServer(quality)
	end)
	task.defer(function()
		setGraphicsQuality:FireServer(lobbyUi:GetGraphicsQuality())
	end)

	-- Death buttons
	deathUi:OnRestartPressed(function()
		gameStateClient.RequestStartGame({ mapId = lobbyUi:GetSelectedMap() })
	end)
	deathUi:OnExitPressed(function()
		gameStateClient.RequestReturnLobby()
	end)

	-- Level-up: клик по карточке → ConfirmUpgrade(id) на сервер.
	local confirmUpgrade = Remotes.WaitForEvent(Remotes.Names.ConfirmUpgrade)
	levelUpModal:OnConfirm(function(upgradeId: string)
		print(("[UIController] confirm upgrade '%s'"):format(upgradeId))
		confirmUpgrade:FireServer(upgradeId)
	end)

	-- Combat events: TargetChanged
	-- Сейчас НЕ используется для HP-баров (они теперь независимые, по DamageDealt).
	-- Зарезервирован под будущий target-маркер (стрелочка/окружность над целью).
	local targetChanged = Remotes.WaitForEvent(Remotes.Names.TargetChanged)
	targetChanged.OnClientEvent:Connect(function(_part: Part?)
		-- TODO: target indicator
	end)

	-- Combat events: DamageDealt → HP-бар + damage number над тем самым врагом.
	local damageDealt = Remotes.WaitForEvent(Remotes.Names.DamageDealt)
	damageDealt.OnClientEvent:Connect(function(part: Part?, damage: number?, _hpLeft: number?, _maxHp: number?)
		if part and typeof(part) == "Instance" and part:IsA("BasePart") and typeof(damage) == "number" then
			hpBars:Show(part)
			damageNumbers:Show(part, damage)
		end
	end)

	-- Combat events: EnemyKilled
	local enemyKilled = Remotes.WaitForEvent(Remotes.Names.EnemyKilled)
	enemyKilled.OnClientEvent:Connect(function(_part: Part?)
		-- Зарезервировано на звук/частицы. Бар сам схлопнется через
		-- AncestryChanged когда сервер удалит Part.
	end)

	-- Combat events: PlayerDamaged → flash в HUD HP игрока.
	-- Сами HP-цифры HUD берёт из локального Humanoid.HealthChanged, потому что
	-- серверу не имеет смысла дублировать данные, которые у клиента уже есть.
	local playerDamaged = Remotes.WaitForEvent(Remotes.Names.PlayerDamaged)
	playerDamaged.OnClientEvent:Connect(function(damage: number?, hpLeft: number?, maxHp: number?)
		if hud and typeof(damage) == "number" then
			hud:OnHit(damage, hpLeft or 0, maxHp or 0)
		end
	end)

	-- Wave/XP/Level-up/RunEnded ремоуты
	local waveStarted = Remotes.WaitForEvent(Remotes.Names.WaveStarted)
	waveStarted.OnClientEvent:Connect(function(waveNum: number?, _count: number?)
		if hud and typeof(waveNum) == "number" then
			hud:SetWave(waveNum)
		end
	end)

	local xpChanged = Remotes.WaitForEvent(Remotes.Names.XpChanged)
	xpChanged.OnClientEvent:Connect(function(xp: number?, level: number?, xpToNext: number?)
		if hud
			and typeof(xp) == "number"
			and typeof(level) == "number"
			and typeof(xpToNext) == "number"
		then
			hud:SetXp(xp, level, xpToNext)
		end
	end)

	-- StatsChanged: damage / attackInterval / attackRange / maxHp / moveSpeed.
	-- Шлётся при OnInGame и после ConfirmUpgrade — чтобы HUD сразу видел новые
	-- цифры под XP-баром.
	local statsChanged = Remotes.WaitForEvent(Remotes.Names.StatsChanged)
	statsChanged.OnClientEvent:Connect(function(stats: any)
		if hud and typeof(stats) == "table" then
			hud:SetStats({
				damage = tonumber(stats.damage) or 0,
				attackInterval = tonumber(stats.attackInterval) or 0,
				attackRange = tonumber(stats.attackRange) or 0,
				maxHp = tonumber(stats.maxHp) or 0,
				moveSpeed = tonumber(stats.moveSpeed) or 0,
			})
		end
	end)

	local levelUpPending = Remotes.WaitForEvent(Remotes.Names.LevelUpPending)
	levelUpPending.OnClientEvent:Connect(function(payload: any)
		if not levelUpModal or typeof(payload) ~= "table" then return end
		-- Patch 17: пайлоад теперь { kind, cards } вместо голого cards.
		-- LevelUpModal:ShowChoices сам разруливает оба формата.
		local cards = payload.cards or payload
		if typeof(cards) ~= "table" or #cards <= 0 then return end
		levelUpModal:ShowChoices(payload)
	end)

	-- Patch 17: ability-ремоуты — визуализация слотов и cooldown'ов.
	local abilityAcquired = Remotes.WaitForEvent(Remotes.Names.AbilityAcquired)
	abilityAcquired.OnClientEvent:Connect(function(slotIdx: number?, abilityId: string?)
		if hud and typeof(slotIdx) == "number" and typeof(abilityId) == "string" then
			hud:SetAbilitySlot(slotIdx, abilityId)
		end
	end)

	local abilityFired = Remotes.WaitForEvent(Remotes.Names.AbilityFired)
	abilityFired.OnClientEvent:Connect(function(slotIdx: number?)
		if hud and typeof(slotIdx) == "number" then
			hud:OnAbilityFired(slotIdx)
		end
	end)

	local abilitiesReset = Remotes.WaitForEvent(Remotes.Names.AbilitiesReset)
	abilitiesReset.OnClientEvent:Connect(function()
		if hud then
			hud:ResetAbilitySlots()
		end
	end)

	-- Patch 18: активный каст способностей — кликом по слоту HUD или клавишой 1/2/3/4.
	local requestCast = Remotes.WaitForEvent(Remotes.Names.RequestCastAbility)

	local function fireCast(slotIdx: number)
		if slotIdx < 1 or slotIdx > 4 then return end
		requestCast:FireServer(slotIdx)
	end

	if hud then
		hud:OnAbilityCast(fireCast)
	end

	-- Hotkeys: цифры 1/2/3/4 (основные и NumPad).
	local HOTKEY_TO_SLOT: { [Enum.KeyCode]: number } = {
		[Enum.KeyCode.One]    = 1,
		[Enum.KeyCode.Two]    = 2,
		[Enum.KeyCode.Three]  = 3,
		[Enum.KeyCode.Four]   = 4,
		[Enum.KeyCode.KeypadOne]   = 1,
		[Enum.KeyCode.KeypadTwo]   = 2,
		[Enum.KeyCode.KeypadThree] = 3,
		[Enum.KeyCode.KeypadFour]  = 4,
	}
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then return end
		if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
		local slotIdx = HOTKEY_TO_SLOT[input.KeyCode]
		if not slotIdx then return end
		fireCast(slotIdx)
	end)

	local runEnded = Remotes.WaitForEvent(Remotes.Names.RunEnded)
	runEnded.OnClientEvent:Connect(function(stats: any)
		if typeof(stats) == "table" and deathUi then
			deathUi:SetStats({
				wave = tonumber(stats.wave) or 0,
				kills = tonumber(stats.kills) or 0,
				timeAlive = tonumber(stats.timeAlive) or 0,
			})
		end
	end)

	-- Подписка на FSM
	gameStateClient.StateChanged:Connect(function(newState, oldState, reason, _payload)
		print(("[UIController] state %s -> %s%s"):format(oldState, newState, reason and (" ("..reason..")") or ""))
		applyState(newState)
	end)

	applyState(gameStateClient.GetState())
end

return UIController
