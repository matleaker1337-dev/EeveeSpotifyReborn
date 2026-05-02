# План игры: Bullet Heaven / Wave Survival Roguelite

> **История патчей** ниже в конце документа. Обновляется с каждой выдачей кода —
> там написано _что было сделано_ и _как работает_, чтобы можно было следить
> за прогрессом не заглядывая в исходники.

## Общий обзор

Это **bullet heaven / wave survival roguelite** с:

- автокомбатом
- билдостроением (оружие + способности + предметы)
- раундами (волны)
- мета-прогрессией (карты + предметы)
- рекордами

Финальная структура: **MVP → full game**.

---

## 1. Основной игровой цикл (core loop)

### 1.1 Лобби

Игрок попадает в меню:

- **Play**
- **Выбор карты**
- **Shop** (карты + будущие предметы)
- **Settings**

### 1.2 Выбор карты

- Доступна стартовая карта: **Field**
- Остальные покупаются за монеты
- Карты:
  - **не дают статы**
  - только визуал + локальные события (например торнадо)

### 1.3 Забег (Game loop)

Игрок попадает на карту.

**Основные системы:**

- движение (WASD, speed `16`)
- свободная камера
- автоатака по ближайшему врагу

**Волны:**

- волна = фиксированное число врагов (например `50`)
- все враги спавнятся сразу
- волна заканчивается после убийства всех

**Scaling (по волнам):**

- HP: `×1.1 → 1.3 → 1.5 → 1.7 ...`
- скорость / урон — аналогично

**Враги:**

- ближние (контактный урон `10`)
- дальние (projectiles)
- скорость `15` (почти как игрок)
- максимум `200` на карте

---

## 2. Боевая система игрока

### Автоатака

- атакует ближайшего врага
- позже можно менять приоритет:
  - **lowest HP**
  - **highest HP**

### Оружие (10 типов)

1. ножи
2. фаерболл
3. яд (DoT)
4. молния
5. дробовик
6. орбиты
7. лазер
8. бумеранг
9. мины
10. лед

### Слоты

- до **5 оружий**
- интерфейс: «инвентарь Dota 2»

---

## 3. Прокачка внутри забега

### XP

- за убийства

### Level Up

- пауза игры
- выбор из **3 апгрейдов**

### Каждые 5 уровней

- можно выбрать **способность** (макс. `5`)

### Типы улучшений

- новые оружия
- апгрейды оружия (только если оно уже есть)
- пассивные бонусы
- активные способности
- усиление персонажа (HP, regen, crit и т.д.)

### Редкость

- влияет на силу эффекта
- **нет фиксированных значений** — скейлится

---

## 4. Способности

### Активные

- **Time Lock Pulse** — freeze AoE
- **Ghost Form** — полная неуязвимость, нельзя атаковать
- **Poison Nova** — AoE DoT
- **Echo Slam** — урон от плотности врагов

### Пассивные

- накопительный крит (anti-RNG)
- аура (урон + шанс промаха врагов)

---

## 5. Предметы (мета-прогрессия)

### Активные

- **Blink** — телепорт
- **Push** — knockback
- **Cyclone**
- **Frost Nova**

### Пассивные

- reflect damage
- HP + regen
- crit engine
- evasion + attack speed
- chain lightning

---

## 6. Смерть

После смерти:

- экран статистики:
  - время
  - убийства
  - волна
  - урон
- кнопки:
  - **Restart**
  - **Exit to Lobby**

---

## 7. Экономика

### Монеты

- 1 убийство = `1` монета
- 1 минута = `2` монеты
- волна = `5` монет

### Расходы

- карта = `5000` монет

---

## 8. Рекорды

- лучший тайм
- максимум волн
- убийства
- карта-специфичные рекорды

---

## 9. Лобби: структура

- Play
- Map Select
- Shop
- Settings

---

## 10. Техническая архитектура

### Server

- `GameStateManager`
- `WaveManager`
- `EnemySpawner`
- `XPSystem`
- `CombatSystem`

### Client

- `UI Controller`
- `Camera`
- `Input system`

### Shared

- configs (weapons, enemies, items)

---

## 11. Главная идея игры

Это **не просто survival**:

> Игрок строит билд → переживает волны → ломает баланс через комбинации.

---

## 12. MVP (что считается «готово»)

MVP завершён, если есть:

- [x] лобби (этап 3)
- [x] вход в игру (этап 4 — MapLoader; FSM авто-переходит Lobby→Loading→InGame)
- [x] 1 карта (этап 4 — Field)
- [x] враги + волны (этапы 6–9 + Patch 12: спавн волн 50/60/70…, scaling HP/dmg между волнами, EnemyConfig, separation O(N), HP + смерть)
- [x] автоатака (этап 9 — CombatSystem; targeting Nearest/LowestHP/HighestHP; HP-бар цели; damage numbers)
- [x] XP + уровни (Patch 12 — XP за убийства, level-up pause, выбор 1 из 3 апгрейдов)
- [x] смерть + рестарт (этап 9 + Patch 12 — DeathUI с Restart/Exit, статистика забега Wave/Kills/Time)

---

## История патчей

> Сверху самое новое. Каждая запись = одна выдача кода (ZIP).
> Формат: что сделано · как работает · где искать в коде · что осталось открытым.

### Patch 19 — VFX для всех способностей + визуальные статусы на врагах _(2026-05-02)_

**Запрос:** все способности должны иметь реальные визуальные эффекты — взрыв файрбола с AOE, ледяной импульс, ядовитое облако, ударная волна, вихрь, лечение. Враги под статусами должны визуально отличаться.

**Реализация:**

#### 1. Новый модуль `server/AbilityVFX.luau`

Серверные Part-based + ParticleEmitter + Light эффекты для каждой способности. Все VFX самоуничтожаются через заданное время. Реплицируются на клиент автоматически через Workspace.

- **`FireballExplosion(position, radius)`** — огненная вспышка (Neon Ball + PointLight brightness=3), два расширяющихся кольца (Cylinder, Neon), burst из 40 огненных частиц (ParticleEmitter, SpreadAngle=180), 20 частиц дыма (тёмные, медленнее, дольше). Вызывается из `FireballFX.Spawn` в момент приземления.

- **`TimeLockPulse(origin, radius, duration)`** — голубое расширяющееся кольцо (iceBlue), внутреннее бирюзовое кольцо, центральная вспышка, полупрозрачный ледяной декал на земле (живёт весь duration). 8 ледяных осколков (Part, Material=Ice) вылетают из земли через Back-easing и тают к концу duration. 30 ледяных частиц (ParticleEmitter).

- **`PoisonNova(origin, radius)`** — зелёное расширяющееся кольцо, тёмно-зелёное внутреннее, зелёный декал на земле (2.5 сек). Burst из 35 зелёных частиц + lingering cloud (Rate=15, затухает через 60% lifetime) + drip-частицы (падающие капли с Acceleration.Y=-10).

- **`EchoSlam(origin, radius, enemyCount)`** — оранжевое кольцо (радиус скейлится от числа врагов: `radius + min(count*0.5, 10)`), коричневое внутреннее кольцо, вспышка, земляной декал. Количество частиц = `15 + min(count*3, 40)`. Каменные обломки (Part, Material=Slate) вылетают вверх и падают — количество = `min(4+count, 12)`.

- **`Whirlwind(origin, radius)`** — серо-голубое расширяющееся кольцо, 30 вихревых частиц, 6 вращающихся дуговых Part'ов (Material=Neon) орбитируют вокруг origin на Heartbeat, затухая через 0.8 * lifetime.

- **`HealPulse(character)`** — зелёная Neon-сфера вокруг HRP (6→10 studs, fade-out), PointLight (brightness=2, range=16), 25 восходящих частиц (EmissionDirection=Top), 5 крестообразных Part'ов (Neon, healWhite) поднимаются и растворяются.

#### 2. Обновление `server/FireballFX.luau`

- `require(AbilityVFX)` и вызов `AbilityVFX.FireballExplosion(targetPos, radius)` в `tween.Completed` (прямо перед `onLanded`-колбэком). Теперь при приземлении файрбола: кратер + сфера хитбокса (Patch 18) + взрыв с частицами и светом (Patch 19).

#### 3. Обновление `server/AbilitySystem.luau`

- `require(AbilityVFX)`.
- В `tryFire` каждый `kind` теперь вызывает соответствующий VFX:
  - `TimeLock` → `AbilityVFX.TimeLockPulse(origin, radius, duration)`
  - `PoisonNova` → `AbilityVFX.PoisonNova(origin, radius)`
  - `EchoSlam` → `AbilityVFX.EchoSlam(origin, radius, #parts)`
  - `Whirlwind` → `AbilityVFX.Whirlwind(origin, radius)`
  - `HealPulse` → `AbilityVFX.HealPulse(player.Character)`
- VFX вызываются ПОСЛЕ применения эффекта (урон / яд / фриз), чтобы не задерживать геймплей.

#### 4. Обновление `server/EnemySpawner.luau` — визуальные статусы

- В цикле `updatePool`, после обновления позиции и скина (шаг 2), добавлен тинт-блок:
  - `isFrozen` (slowFactor ≤ 0.001) → `Color = (140, 210, 255)`, `Material = Ice`
  - `isPoisoned + isSlowed` (оба активны) → `Color = (100, 180, 140)`, `Material = Neon`
  - `isPoisoned` only → `Color = (80, 200, 60)`, `Material = Neon`
  - `isSlowed` (не freeze) → `Color = (160, 220, 255)`, `Material = SmoothPlastic`
  - Нет статуса → возврат к `entry.stats.color` + `Material = Plastic`
- На High-графике тинтится `skin.PrimaryPart`, на Low — `entry.part`.

**Где искать:**
- `src/server/AbilityVFX.luau` — полный модуль VFX.
- `src/server/FireballFX.luau:51-52, 310-311` — require + вызов explosion.
- `src/server/AbilitySystem.luau:46, 108-109, 125-126, 140-141, 163-164, 178-179` — require + VFX в каждом kind.
- `src/server/EnemySpawner.luau:568-596` — визуальный тинт по статусу.
- `src/shared/Version.luau:17-18` — VERSION = "19".

**Что осталось открытым:**
- Звуковые эффекты (SFX) для каждой способности — пока нет.
- Клиентские оптимизации VFX (сейчас всё серверное, реплицируется автоматически).
- Camera shake на Echo Slam / Fireball взрыв — потребует клиентский ремоут.

---

### Patch 18.5 — Fix огромного скейла BaseEnemy (учёт SpecialMesh.Scale) _(2026-05-01)_

**Симптом:** на High-графике враги в Studio выглядели гигантскими (см. скриншот юзера — чёрные шипастые монстры в десятки раз больше игрока), несмотря на `SKIN_TARGET_HEIGHT = 5` из Patch 18.3.

**Причина:** `Model:GetExtentsSize()` считает bounding box только из `BasePart.Size`, **игнорируя `SpecialMesh.Scale`**. У моделей из Roblox-тулбокса часто стоит Part 1×1×1 + SpecialMesh.Scale = 30 — на глаз модель 30 studs, а GetExtentsSize вернёт ~1. Я делил `5 / 1 = 5` и `ScaleTo(5)` делал модель **в 5 раз больше**, а не меньше.

**Реализация в `server/EnemySpawner.luau`:**
- Добавлена функция `computeVisibleExtentsY(model)`. Обходит все BaseParts, для каждой смотрит `FindFirstChildWhichIsA("SpecialMesh")` — если есть, умножает `Part.Size * Mesh.Scale` (так получается «честный» visible size). Дальше переводит 8 углов в world-space через `cf:PointToWorldSpace(...)` и берёт `maxY - minY`. MeshPart обрабатывается естественно — у него Size уже = visible size.
- В `applyHighQualitySkin` теперь используется `computeVisibleExtentsY(skin)` вместо `skin:GetExtentsSize().Y`.
- Добавлены константы `SKIN_MIN_SCALE = 0.01` и `SKIN_MAX_SCALE = 5.0` + `math.clamp` на финальный scale — защита от вырожденных моделей (нанопарты → scale=500 или гигантпарты → scale=0.001).

**Где искать:** `src/server/EnemySpawner.luau:201-275`.

---

### Patch 18.4 — Версия игры в углу экрана _(2026-05-01)_

**Запрос:** «справа сверху версию игры в самой игре, типа v.18_3, с каждым патчем».

**Реализация:**
- Новый модуль `shared/Version.luau` — единая точка истины: константа `VERSION = "18.4"`. Хелпер `Version.Display()` возвращает `"v.18.4"`. Меняется ТОЛЬКО эта константа на каждый патч; все остальные модули читают её.
- Новый модуль `client/ui/VersionLabel.luau` — отдельный `ScreenGui` с одним `TextLabel`'ом. AnchorPoint `(1,0)`, Position `(1, -8, 0, 6)`, Size `120×22`, шрифт `Theme.Fonts.Mono`, цвет `Theme.Colors.TextSecondary`, фон `Panel` с прозрачностью 0.35, закруглённые углы. `IgnoreGuiInset = true` + `DisplayOrder = 100` — лейбл всегда поверх и не зависит от topbar.
- В `client/ui/init.luau:46, 112-114` — `versionLabel:Mount()` после `levelUpModal:Mount()`. Лейбл живёт всё время сессии, не показывается/прячется по FSM-стейтам.

**Где искать:** `src/shared/Version.luau`, `src/client/ui/VersionLabel.luau`, `src/client/ui/init.luau:46, 112-114`.

**На следующий патч:** меняем `Version.VERSION = "18.5"` (или какой бы номер ни был) — больше ничего трогать не нужно, лейбл сам подхватит.

---

### Patch 18.3 — Скин под рост игрока + лицом к игроку _(2026-05-01)_

**Симптом / запрос:** «модельки слишком большие, сделай их с размером игрока, и чтобы они лицом на игрока всегда смотрели».

**Реализация в `server/EnemySpawner.luau`:**
- Добавлена константа `SKIN_TARGET_HEIGHT = 5` (высота стандартного R15-character'а в studs).
- `applyHighQualitySkin` скейлит скин теперь под `SKIN_TARGET_HEIGHT / extents.Y`, а не под `entry.part.Size.Y / extents.Y`. То есть размер скина одинаковый для всех врагов независимо от hitbox-куба, и совпадает с ростом игрока.
- В move-loop'е (после `entry.part.Position = newPos`) для каждого скина считаем горизонтальный look-target `Vector3.new(px, newPos.Y, pz)` (HRP игрока, спроецированный на Y-уровень врага), и зовём `entry.skin:PivotTo(CFrame.lookAt(newPos, lookTarget))`. Так скин всегда повёрнут лицом к игроку, но не наклоняется вверх/вниз (Y одинаковый у обоих векторов).
- Edge-case: если игрок прямо «в нас» (delta < 0.05 stud) — fallback на `CFrame.new(newPos)`, чтобы lookAt не плюнул NaN.

**Где искать:** `src/server/EnemySpawner.luau:196-199, 220-228, 498-515`.

---

### Patch 18.2 — Fireball-голова, хитбокс, Fortnite-числа, Graphics Low/High _(2026-05-01)_

Большой косметико-визуальный пакет, четыре независимых блока:

#### 1. Fireball летит «головой» к цели

**Симптом / запрос:** в Patch 18.1 модель летела стабильно, но не «головой вперёд» — в каком положении PrimaryPart лежал в Studio, в таком и падал. Юзер хочет, чтобы «нос» fireball'а смотрел на цель.

**Реализация:**
- `FireballFX` теперь на каждое изменение `cfValue.Value` пересчитывает CFrame модели через `CFrame.lookAt(currentPos, landPos)` и отдаёт его в `model:PivotTo(...)`. То есть позиция = pivot + lookVector в сторону цели.
- На последнем кадре (когда `landPos - currentPos` < `LOOKAT_MIN_DIST = 0.1`) lookAt начинает дёргаться (NaN'ы из-за нуль-вектора), поэтому используем последнюю валидную ориентацию (`lastOrient`).

**Важный нюанс для Studio:** в Roblox `CFrame.lookAt(eye, target)` ставит **-Z (LookVector) на target**. Значит, у PrimaryPart модели `FireBall` локальная ось `-Z` = «нос». Если нос смотрит в неправильную сторону — открой модель в Studio, выбери PrimaryPart, поверни его (в Studio Front Surface — это `-Z`).

#### 2. Кратер вернули на старое место

**Симптом / запрос:** в Patch 18.1 я добавил raycast, чтобы найти Y земли — оказалось хуже, чем было. Юзер сказал «верни как в прошлый раз я ошибся».

**Реализация:**
- Убрал `findGroundY` / `raycastIgnore` — крутые штуки, но оказались ненужными.
- `FireballFX` снова кладёт кратер в `targetPos.Y - 1` (как в Patch 18 первоначально).
- В `AbilitySystem` тоже почищено: больше не собираем `raycastIgnore` из character + enemy parts.

#### 3. Светящаяся сфера-хитбокс на приземлении

**Запрос:** «чтобы фаерболл когда приземлился был его хитбокс» — игрок хочет видеть зону AoE-поражения.

**Реализация:** при приземлении кроме кратера спавнится **`makeHitboxSphere`**:
- `Part.Shape = Ball`, диаметр = `craterRadius * 2` (= диаметр AoE).
- `Material = Neon`, цвет `Color3.fromRGB(255, 140, 60)`, `Transparency = 0.7`.
- Внутри `PointLight`: яркость 1.0, цвет (255,130,50), range = max(10, radius*2) — даёт лёгкое свечение на окружение.
- Жизнь = `craterLifetime` (2 сек), фейдится последние 0.4 сек.
- Удаляется через 2 сек, как и кратер.

Сферы и кратеры тушатся синхронно — выглядит как «ямка с огненной аурой над ней», аура постепенно тает.

#### 4. Damage Numbers в стиле Fortnite

**Запрос:** «урон показывай как в фортнайте сколько наносится» — раньше цифры были маленькие и плоские.

**Реализация в `client/ui/DamageNumbers.luau`:**
- Размер текста увеличен с 22 px до **40 px** (Theme.Fonts.Title — bold).
- Цвет — желтоватый сверху, оранжевый снизу через `UIGradient` (Color3 (255,240,120) → (255,150,50)).
- Толстая чёрная обводка через `UIStroke` (Thickness=2, LineJoinMode=Round) поверх стандартного TextStroke — даёт «cartoon»-контур.
- Pop-in анимация: scale 0.3 → 1.15 (EasingStyle.Back, Out, 0.10s) → settle 1.15 → 1.0 (Quad/Out, 0.10s) → float + fade (Quad/Out для подъёма, Linear для transparency, 0.7s).
- Случайный X-офсет на спавне ±0.75 stud + лёгкий X-drift в float-фазе → числа не накладываются стопкой.
- Lifetime увеличен с 0.6 до 0.9 сек (чтобы успеть прочитать).
- `MaxDistance = 200` — числа не рендерятся для далёких врагов.

#### 5. Graphics Quality Low / High

**Запрос:** «добавь в настройки графику низкая - высокая, на низкой враги красные кубы, на высокой это модельки `BaseEnemy` из Assets».

**Архитектура:**

```
ReplicatedStorage
└── Assets (Folder)
    ├── FireBall (Model)   ← уже было
    └── BaseEnemy (Model)  ← новая, юзер должен положить вручную
```

**Quality persists в `PlayerProfile.quality: "Low" | "High"`** (default "Low", переживает Reset, очищается только на PlayerRemoving).

**Сервер:**
- `shared/Remotes.luau` — добавлен ремоут `SetGraphicsQuality` (Client → Server, payload — string).
- `server/PlayerProfile.luau` — добавлено поле `quality` в Profile + метод `SetGraphicsQuality(player, quality)` для записи.
- `server/EnemySpawner.luau`:
  - В `EnemyEntry` добавлено поле `skin: Model?`.
  - Helper-функции:
    - `getBaseEnemyTemplate()` → Model? (подтягивает `ReplicatedStorage.Assets.BaseEnemy`).
    - `applyHighQualitySkin(entry)` — клонирует BaseEnemy, скейлит до `entry.part.Size.Y / extents.Y` (через `Model:ScaleTo`), анкорит и обесплочивает все Part'ы скина (CanCollide=false, CanQuery=false, CanTouch=false), `:PivotTo(part.CFrame)`, parent = part. Прячет хитбокс через `part.Transparency = 1`.
    - `removeHighQualitySkin(entry)` — destroy скина, `part.Transparency = 0`.
  - В `spawnOneEnemy`: после создания entry проверяем `PlayerProfile.Get(player).quality == "High"` и применяем скин.
  - В move-loop'е: после `entry.part.Position = newPos`, если `entry.skin` — `entry.skin:PivotTo(CFrame.new(newPos))` (синхронизирует моделькy).
  - Public-метод `EnemySpawner.SetGraphicsQuality(player, quality)` — итерирует по pool и добавляет/удаляет скины (для смены качества в рантайме).
  - В `EnemySpawner.Init` зарегистрирован listener `SetGraphicsQuality.OnServerEvent` → дёргает `PlayerProfile.SetGraphicsQuality` + `EnemySpawner.SetGraphicsQuality`.
- На High без модели в Assets — `applyHighQualitySkin` мягко возвращает false и пишет warn в лог; враги остаются кубами.

**Клиент:**
- `client/ui/LobbyUI.luau`:
  - Settings panel расширен с 360 → 480 px по высоте.
  - Под секцией Auto-Attack Target добавлена секция Graphics Quality с двумя кнопками `Low` / `High` (стиль = такие же карточки с stroke как у targeting mode).
  - State: `_quality`, `_qualityButtons`, `_qualityHandlers`.
  - Public API: `GetGraphicsQuality()`, `OnGraphicsQualityChanged(fn)`.
- `client/ui/init.luau`:
  - `lobbyUi:OnGraphicsQualityChanged(...)` → `setGraphicsQuality:FireServer(quality)`.
  - На старте `task.defer(...)` → `setGraphicsQuality:FireServer(lobbyUi:GetGraphicsQuality())`, чтобы сервер точно знал текущее значение.

#### Где искать

- `src/server/FireballFX.luau` — головной полёт + сфера-хитбокс.
- `src/server/AbilitySystem.luau:198-238` — больше не собирает raycastIgnore, передаёт только `startPos`.
- `src/server/PlayerProfile.luau:55-83, 138-150` — поле `quality`, `SetGraphicsQuality`.
- `src/server/EnemySpawner.luau:115-119, 180-259, 555-562, 803-833, 999-1006` — skin-инфраструктура и ремоут-хук.
- `src/shared/Remotes.luau:54-55, 76-77` — `SetGraphicsQuality`.
- `src/client/ui/DamageNumbers.luau` — переписан под Fortnite-style.
- `src/client/ui/LobbyUI.luau:148, 154-158, 360, 490-603, 812-819` — Graphics секция в Settings.
- `src/client/ui/init.luau:132-140` — wiring клиент→сервер.

#### Что осталось открытым

- **Поворот «головы» fireball'а в Studio** — если юзер увидит, что fireball летит «хвостом», ему нужно повернуть PrimaryPart в Studio. Можно автоматизировать (попробовать Front Surface attribute или искать Part'у с Name="Head"), но пока на ручной настройке.
- **BaseEnemy для разных типов** — сейчас один скин на всех (Melee, Ranged). Если юзер захочет разные модели по типу — `EnemyConfig` нужно расширить (`stats.skinModelName`), и `applyHighQualitySkin` будет искать `Assets[stats.skinModelName]` вместо всегда `BaseEnemy`.
- **Скин под Slow / Poison / Frozen статусами** — сейчас цвет hitbox-Part'а меняется на статусах? Нужно проверить, не теряется ли это на High (если part прозрачный — изменения цвета не видны). На текущей итерации это не доделано, остаётся как технический долг для будущего патча.

---

### Patch 18.1 — Фиксы Fireball-визуала _(2026-05-01)_

Маленький, но важный hotfix к Patch 18 после live-теста: визуал Fireball'а имел три проблемы.

#### 1. Летела только часть модели

**Симптом:** при касте Fireball'а в воздухе двигался только один Part (PrimaryPart), а остальные элементы модели оставались в стартовой позиции — выглядело так, будто модель «разваливается» при полёте.

**Причина:** `TweenService:Create(pivot, ..., {CFrame = ...})` тwинит **только** PrimaryPart. Остальные BasePart'ы анкорены отдельно и не двигаются вместе с ним (они не сварены).

**Фикс:** Тwиним прокси `CFrameValue`, а на `:GetPropertyChangedSignal("Value")` дёргаем `model:PivotTo(cfValue.Value)` — это двигает **всю** модель целиком, как один объект:

```lua
local cfValue = Instance.new("CFrameValue")
cfValue.Value = CFrame.new(startPos)
local conn = cfValue:GetPropertyChangedSignal("Value"):Connect(function()
    if model.Parent then
        model:PivotTo(cfValue.Value)
    end
end)
local tween = TweenService:Create(cfValue, TweenInfo.new(...), {
    Value = CFrame.new(landPos),
})
tween.Completed:Connect(function() conn:Disconnect() cfValue:Destroy() ... end)
tween:Play()
```

Теперь даже если модель состоит из 50 не-сваренных Part'ов, она летит целиком.

#### 2. Спавн над врагом → спавн над игроком

**Симптом:** модель Fireball'а спавнилась прямо над врагом и падала вертикально вниз — выглядело как «дождь сверху», а не как «бросок» от персонажа.

**Фикс:**
- `FireballFX.Spawn` теперь принимает `opts.startPos: Vector3?` (по умолчанию `targetPos + Y*fallHeight` — старое поведение).
- `AbilitySystem` для Fireball передаёт `startPos = origin + Vector3.new(0, fallHeight, 0)`, где `origin` — позиция HRP игрока. Получается «дуга» от точки над головой игрока в точку врага.

#### 3. Кратер на уровне врага → кратер на земле

**Симптом:** кратер появлялся не на земле, а на уровне врага (т.к. `targetPos.Y` = центр Part'а врага, а не уровень земли). Получался парящий в воздухе цилиндр.

**Фикс:**
- В `FireballFX` добавлена приватная функция `findGroundY(pos, ignoreList)` — кастует ray из `(pos + Y*100)` вниз 300 units, исключая `ignoreList + папку FireballFX`. Возвращает `hit.Position.Y` (или fallback `pos.Y - 3`).
- `AbilitySystem` собирает `ignoreList = { player.Character, ...все живые enemy parts }` и передаёт в `opts.raycastIgnore`. Луч проходит сквозь всех существ и упирается в настоящую землю.
- Кратер ставится в `Vector3.new(targetPos.X, groundY, targetPos.Z)`.
- Дополнительно: точка приземления модели тоже сдвинута на `groundY + 0.5` (чтобы pivot не «утонул» в землю на финальной фазе тwина).

#### Где искать

- `src/server/FireballFX.luau` — переписан под Patch 18.1 (CFrameValue-tween + findGroundY + opts.startPos / raycastIgnore).
- `src/server/AbilitySystem.luau:196-241` — формирует `startPos` (origin + fallHeight) и `raycastIgnore` (character + enemy pool), передаёт в FireballFX.

#### Что осталось открытым

- **Параболическая дуга** — сейчас тwин — прямой полёт `Quad/In` (разгон). Можно вместо этого делать заметный «параболический» полёт через bezier (несколько ключевых точек) или CurvedTween, но визуально и линейный достаточно «бросок-подобен», когда расстояние небольшое.
- **Поворот модели по направлению полёта** — сейчас модель летит без вращения (CFrame.new(landPos) без rotation). Можно добавить `CFrame.lookAt(landPos, startPos)` или вращение вокруг своей оси для cinematic'а. Не критично.

---

### Patch 18 — Активные способности + визуал Fireball'а с кратером _(2026-05-01)_

Большая ревизия способностей: **все 6 способностей переведены в активный режим**. Авто-каст из Patch 17 убран — игрок теперь сам решает, *когда* стрелять. Каст инициируется клавишами **1 / 2 / 3 / 4** (по номеру слота) или **кликом по слоту в HUD**. Cooldown работает как раньше — пока он не ноль, новый каст не пройдёт.

Параллельно: **Fireball получил полный визуал** — модель из `ReplicatedStorage.Assets.FireBall` падает с высоты на цель, при ударе спавнится «кратер» (тёмный цилиндр), который тает и удаляется через 2 секунды.

#### Куда положить модельку Fireball

В Roblox Studio в иерархии:
```
ReplicatedStorage
└── Assets (Folder, создать если нет)
    └── FireBall (Model)
        ├── PrimaryPart = <любой Part из неё>   ← желательно
        └── ... (любые Part'ы / MeshPart'ы / Decal'ы)
```

Если PrimaryPart не задан, `FireballFX` авто-фолбэкается на первый BasePart. Если папки `Assets` или модели `FireBall` нет — Fireball-каст мягко переключается на старый homing-снаряд через `ProjectileSystem.FirePlayer` (всё работает, просто без кастомной модели).

#### Новый ремоут: `RequestCastAbility(slotIdx)` — клиент → сервер

`shared/Remotes.luau` — добавлен в `Names`:
```lua
RequestCastAbility = "RequestCastAbility", -- (slotIdx) — клиент просит сервер выполнить каст слота N
```
Type union обновлён, чтобы строгая типизация Luau'а пропускала новое имя.

#### Новый сервис: `server/FireballFX.luau` (~245 строк)

Инкапсулирует **весь** визуал Fireball'а — клонирование модели, анимацию падения, спавн / уничтожение кратера. AbilitySystem дёргает только публичный API.

- `FireballFX.Spawn(player, targetPos, opts?) -> boolean`
  - `opts.radius` (6) — радиус кратера и AoE-поражения,
  - `opts.fallHeight` (45) — высота старта над `targetPos`,
  - `opts.fallDuration` (0.4) — длительность падения,
  - `opts.craterLifetime` (2.0) — сколько живёт кратер до удаления,
  - `opts.onLanded` — колбэк в момент удара (тут AbilitySystem наносит урон).
  - Возвращает `false`, если в `ReplicatedStorage.Assets.FireBall` нет модели — тогда AbilitySystem делает фолбэк на старый ProjectileSystem-снаряд.
- `FireballFX.HasTemplate() -> boolean` — быстрая проверка наличия модели.

Поведение:
1. `getFireBallTemplate()` ищет `ReplicatedStorage.Assets.FireBall` через `FindFirstChild` (без `WaitForChild` — нам важно мгновенно вернуть false и фолбэкнуться).
2. Если найдено: модель клонируется, все её BasePart'ы анкорятся (`Anchored=true`, `CanCollide/Query/Touch=false`), кладётся в Workspace.FireballFX (одна общая папка).
3. Pivot устанавливается в `targetPos + Vector3(0, fallHeight, 0)`.
4. `TweenService:Create(pivot, TweenInfo(fallDuration, Quad, In), {CFrame = CFrame.new(targetPos)})` — анимирует падение (Quad/In = разгон).
5. На `Tween.Completed`:
   - модель уничтожается;
   - `makeCrater(targetPos, radius)` — создаётся `Cylinder Part` (Slate, RGB 40,22,16, transparency 0.15), повёрнутый «лежа» (CFrame.Angles 0,0,90°), `Y = targetPos.Y - 1` (наполовину утоплен в землю), плюс `SurfaceLight` сверху (RGB 255,110,60, range = max(8, radius*1.5)) для лёгкого свечения;
   - запускается две задачи: за 0.4 сек до конца — fade Transparency → 1 (Linear), и через `craterLifetime` — `crater:Destroy()`;
   - вызывается `opts.onLanded()` — AbilitySystem наносит урон в радиусе кратера.

#### `server/AbilitySystem.luau` — переписан (~360 строк)

Header переписан под Patch 18, и поведение полностью изменено:

- **Heartbeat** теперь **только тикает cooldown'ы** (никакого авто-каста):
  ```lua
  for slot in profile.abilities:
    if slot.cooldown > 0: slot.cooldown -= dt
  ```
- Новая `handleCastRequest(player, slotIdx)`:
  - валидирует `slotIdx ∈ [1..4]`, `state == InGame`, `!profile.paused`, слот существует, `slot.cooldown == 0`;
  - на любую невалидность — тихий `return` (HUD сам показывает cooldown'ы, спам в чат не нужен);
  - на успех — вызывает `tryFire`, **всегда** палит `slot.cooldown = ability.cooldown` (даже если `tryFire` не нашёл цель — игрок выбрал кастовать), шлёт `AbilityFired:FireClient(player, slotIdx)` для визуала.
- `Init` подписывает `RequestCastAbility.OnServerEvent` на `handleCastRequest`.
- `GrantAbility` теперь стартует слот с `cooldown = 0` (active-режим — способность сразу готова, не нужно ждать `INITIAL_DELAY`-старта Patch 17).
- `tryFire` для **Fireball** теперь:
  - ищет ближайшего врага в радиусе `params.maxRange` (по XZ),
  - если найден — `FireballFX.Spawn(player, targetPart.Position, {...})`:
    - `onLanded` колбэк наносит урон **всем** врагам в радиусе кратера (не только цели), параметрируемое через `params.craterRadius`,
    - параметры: `craterRadius=6`, `fallHeight=45`, `fallDuration=0.4`, `craterLifetime=2.0`,
  - **если модели нет** (FireballFX.Spawn вернул false) — фолбэк: `ProjectileSystem.FirePlayer(player, origin, targetPart) + DealDamage`.
- `tryFire` для **HealPulse** в active-режиме больше не фильтрует по `healThreshold` (раньше Patch 17 не палил CD, если HP > 60% — чтобы авто-каст не тратил cooldown зря). В active-режиме игрок сам решает — лечится всегда, если нажал.

Новые параметры в `shared/AbilityConfig.luau` для Fireball'а (добавлены через MultiEdit, см. `params`):
```lua
params = {
  damage = 60,
  maxRange = 80,
  craterRadius = 6,
  fallHeight = 45,
  fallDuration = 0.4,
  craterLifetime = 2.0,
}
```

#### `client/ui/PlayerHud.luau` — кликабельные слоты с хоткеями

- `makeAbilitySlot` теперь возвращает **TextButton** (не Frame). `AutoButtonColor = false`, своя подсветка.
- В верхне-левый угол слота добавлен `Hotkey` TextLabel со значением `"1"`, `"2"`, `"3"`, `"4"` (мелкий, стрóкой 12px, ZIndex 5).
- Каждый слот в `buildMiddleColumn` подключает `MouseButton1Click`, который вызывает `self._castCallback(slotIdx)`.
- Новый публичный метод `PlayerHud:OnAbilityCast(callback)` — UIController передаёт сюда функцию, которая шлёт `RequestCastAbility:FireServer(slotIdx)`.
- Новый публичный метод `PlayerHud:IsAbilityReady(slotIdx) -> boolean` — на будущее для visual hints (на сейчас не используется, но даёт UIController'у возможность не спамить сервер).

#### `client/ui/init.luau` — keys 1/2/3/4 + click → RequestCastAbility

В `UIController.Init`:
```lua
local UserInputService = game:GetService("UserInputService")
local requestCast = Remotes.WaitForEvent(Remotes.Names.RequestCastAbility)

local function fireCast(slotIdx)
  if slotIdx < 1 or slotIdx > 4 then return end
  requestCast:FireServer(slotIdx)
end
hud:OnAbilityCast(fireCast)

local HOTKEY_TO_SLOT = {
  [Enum.KeyCode.One]=1, [Enum.KeyCode.Two]=2,
  [Enum.KeyCode.Three]=3, [Enum.KeyCode.Four]=4,
  [Enum.KeyCode.KeypadOne]=1, [Enum.KeyCode.KeypadTwo]=2,
  [Enum.KeyCode.KeypadThree]=3, [Enum.KeyCode.KeypadFour]=4,
}
UserInputService.InputBegan:Connect(function(input, processed)
  if processed then return end
  if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
  local slotIdx = HOTKEY_TO_SLOT[input.KeyCode]
  if slotIdx then fireCast(slotIdx) end
end)
```

`processed == true` (т.е. Roblox CoreGui или другой GUI «съел» input) пропускается — чтобы не кастовать, когда игрок печатает в чате или открыл какой-то overlay.

#### Pause-семантика

- `profile.paused == true` (level-up) → `handleCastRequest` тихо отклоняет запрос → ни ремоут, ни эффект, ни cooldown-тик не происходят.
- `Heartbeat` тоже пропускает paused-игроков — cooldown'ы стоят на паузе и продолжаются после снятия.
- Это защищает от ситуации «игрок жмёт 1 во время выбора апгрейда, выходит — и видит, что cooldown уже потратился».

#### Где искать

- `src/server/FireballFX.luau` — новый, ~245 строк, целиком об эффекте.
- `src/server/AbilitySystem.luau` — переписан с нуля под Patch 18 (авто-каст → active-cast).
- `src/shared/Remotes.luau:53,74` — `RequestCastAbility` в Names + type union.
- `src/client/ui/PlayerHud.luau:158-275, 730-...` — TextButton-слоты + hotkey + OnAbilityCast.
- `src/client/ui/init.luau:34-35,225-...` — UIS-listener + fireCast + hud:OnAbilityCast.
- `src/shared/AbilityConfig.luau` — params Fireball'а: craterRadius, fallHeight, fallDuration, craterLifetime.

#### Что осталось открытым

- **Аудио / partикл-эффекты** — пока кратер визуально сухой (только цилиндр + SurfaceLight). Можно добавить ParticleEmitter и Sound в момент `onLanded` без ломания API.
- **Crater shape variations** — сейчас всегда круглый Cylinder. Будущие способности могут вариативно рисовать кратер (например, Echo Slam — расходящаяся волна).
- **Predictive cooldown** на клиенте — `IsAbilityReady` готов, но client не использует его, чтобы блокировать запрос до сервера. Для multiplayer-сцен это полезно (меньше пакетов), но в single-player'е разница не видна.
- **Stat-апгрейды на cooldown** — раздел 4 плана упоминает «апгрейды способностей будут попадаться в апгрейдах за лвл». Сейчас нет ни одного UpgradeConfig для cooldown'ов / damage'а способностей. Это следующий шаг.
- **Mobile / gamepad bindings** — пока активный каст работает только клавиатурой и мышью. Под мобильник нужны virtual-buttons на HUD'е (TextButton'ы уже кликабельные — частично готово).

---

### Patch 17 — Способности (auto-cast, до 4 за забег, 1 на каждые 5 уровней) _(2026-05-01)_

Большой шаг по разделу 4 плана: добавлена полноценная инфраструктура **способностей**. Каждые 5 уровней (5 / 10 / 15 / 20…) на level-up'е игрок выбирает **1 способность из 3 случайных** — вместо обычного апгрейда статов. Лимит **4 способности на забег**. После того как лимит достигнут, кратные пятёрке уровни снова дают обычные Stat-апгрейды.

Способности **авто-кастятся**: на сервере крутится Heartbeat-цикл, который тикает cooldown'ы и применяет эффект, как только он готов. Игроку не надо нажимать клавиши — он только выбирает, *что* собирать. Будущие Stat-апгрейды (см. «открыто» ниже) смогут улучшать урон / радиус / cooldown конкретных способностей.

#### Реестр способностей: `shared/AbilityConfig.luau` (новый, ~150 строк)

Шесть стартовых способностей со своими `kind`, параметрами, иконкой-буквой и cooldown'ом:

| id              | kind        | cooldown | эффект                                                               |
| --------------- | ----------- | -------- | -------------------------------------------------------------------- |
| time_lock_pulse | TimeLock    | 9.0 c    | AoE freeze: радиус 18, slowFactor 0, длительность 2.5 c             |
| poison_nova     | PoisonNova  | 8.0 c    | AoE DoT: радиус 16, 4 dmg/0.5 c × 5.0 c                              |
| echo_slam       | EchoSlam    | 7.0 c    | AoE damage = 15 + 5 × (count-1), радиус 14                           |
| fireball        | Fireball    | 4.0 c    | Single-target homing 60 dmg в радиусе 80 (визуал — реюзает FirePlayer) |
| whirlwind       | Whirlwind   | 5.5 c    | AoE damage 25, радиус 12                                             |
| heal_pulse      | HealPulse   | 11.0 c   | self-heal 30 hp, только если HP/MaxHP ≤ 60% (иначе CD не палится)    |

Публичный API: `GetAll()`, `Get(id)`, `MustGet(id)`, `GetCard(id)`, `PickRandomExcluding(count, excludedIds)`, `IsValidId(id)`. `PickRandomExcluding` — Fisher-Yates по уже-не-взятым; защищает от выдачи тех же 3 двух разу подряд и от выдачи уже взятых способностей.

#### Сервер: `server/AbilitySystem.luau` (новый, ~280 строк)

- На каждом Heartbeat для каждого игрока в `InGame` и `paused == false`:
  - тикаем `slot.cooldown -= dt`,
  - если ≤ 0 — пробуем `tryFire`. `tryFire` возвращает `false`, если эффекта *реально не было* (вокруг нет врагов для AoE / нет цели для Fireball / HP игрока выше порога для Heal Pulse) → cooldown НЕ сбрасывается, и в следующем тике способность попробует снова. Это убирает «слепое» прокликивание в пустоту.
- Эффекты применяются авторитативно через существующие server-API:
  - **Урон** → `CombatSystem.DealDamage` (новый shared-helper, см. ниже). Тот же путь, что и обычная авто-атака → корректно стреляют `DamageDealt`-, `EnemyKilled`-ремоуты и `CombatSystem.EnemyKilled`-Signal, поэтому XP / WaveManager / RunStats считают эти убийства как обычные.
  - **Slow / Freeze** → `EnemySpawner.ApplySlow(player, part, duration, factor)`. Берётся «жёстче»: при overlap'е существующий и новый эффект объединяются по min(slowFactor) и max(end-time).
  - **Poison DoT** → `EnemySpawner.ApplyPoison(player, part, duration, dmgPerTick, tickInterval)`. Тикает в `tickPoisonForPlayer` ДО основного движения врагов, чтобы entry безопасно удалялся при смерти.
  - **Heal** → `Humanoid:Health = math.min(MaxHealth, Health + amount)`.
  - **Visual fireball** → реюзает `ProjectileSystem.FirePlayer(player, originPos, targetPart)` для анимации, урон отдельно через `DealDamage`.
- Public API: `Init`, `GrantAbility(player, abilityId) → slotIdx?`, `GetAbilityCount`, `GetAbilityIds`, `IsFull`, `MaxAbilities() → 4`, `ResetForPlayer(player)`. `INITIAL_DELAY = 1.0 c` — небольшая задержка перед первым автокастом сразу после получения, чтобы игрок не «ослеп» и успел увидеть, что слот заполнился.

#### XpSystem: ветвление Stat / Ability

- На level-up:
  - Если `level % 5 == 0` И `AbilitySystem.IsFull == false` И есть невзятые способности — kind = `"Ability"`, выбираем 3 случайных из `AbilityConfig.PickRandomExcluding`, ставим `profile.pendingKind = "Ability"`.
  - Иначе — старая логика: 3 апгрейда из `UpgradeConfig.PickRandom`, kind = `"Stat"`.
- `LevelUpPending` теперь шлёт **payload** `{ kind = "Stat" | "Ability", cards = {...} }` вместо голого массива cards. Клиентский `LevelUpModal` поддерживает оба формата (legacy `{ Card }` тоже распарсит — но сервер всегда шлёт новый).
- В `resolveLevelUp` ветвится по `profile.pendingKind`:
  - `"Ability"` → `AbilitySystem.GrantAbility(player, choiceId)`, проверка `AbilityConfig.IsValidId`.
  - `"Stat"` → старая логика (`upgrade.apply(profile)` → `ApplyProfileToHumanoid` → `fireStatsChanged`).
- В `OnInGame` / `OnLeaveGame` дёргается `AbilitySystem.ResetForPlayer(player)` — слоты обнуляются + клиенту прилетает `AbilitiesReset` (HUD очищает иконки).

#### CombatSystem: shared `DealDamage` + freeze для melee

- Из `fireAttack` выделена внутренняя `dealDamageInternal(player, target, damage)`: один путь применения урона + DamageDealt + EnemyKilled-сигнал. Используется и обычной авто-атакой, и `AbilitySystem`.
- Public-обёртка `CombatSystem.DealDamage(player, target, damage)` (с защитами по входным аргументам) — это то, что зовёт `AbilitySystem`.
- `processMeleeContacts`: фроженный (`now < slowedUntil` И `slowFactor ≤ 0.001`) Melee-враг **не тикает** свой `meleeAttackTimer` и **не наносит** контактного урона. То есть Time Lock Pulse реально останавливает контактных врагов: они стоят в воздухе и не царапаются об игрока.

#### EnemySpawner: статусы slow / poison

В `EnemyEntry` добавлены поля:

```luau
slowedUntil: number          -- os.clock() до которого враг замедлен / заморожен
slowFactor: number           -- множитель скорости в [0..1]; 0 = freeze, 1 = норма
poisonedUntil: number        -- os.clock() до которого враг под ядом
poisonDmgPerTick: number     -- урон за один тик яда
poisonTickInterval: number   -- интервал между тиками яда
nextPoisonTickAt: number     -- os.clock() следующего тика
```

- В движении: `currentSpeed = stats.speed; if now < slowedUntil then currentSpeed *= slowFactor end`. `slowFactor=0` ⇒ враг физически не двигается.
- В Ranged-логике стрельбы: фроженный враг (slowFactor ≈ 0) не декрементит cooldown стрельбы и не делает выстрел, пока заморожен.
- В Heartbeat'е перед основным движением вызывается `tickPoisonForPlayer(player, enemies, now)` — ходит по пулу, для тех у кого `now >= nextPoisonTickAt` && `now < poisonedUntil` применяет `ApplyDamage` через тот же broadcast (DamageDealt → клиент видит floating-text от яда так же, как от обычной атаки).
- Public API: `ApplySlow`, `ApplyPoison`, `GetEnemiesInRadius(player, center, radius) → { Part }` (XZ-проверка, для AoE).

#### PlayerProfile

- Новые поля: `pendingKind: ("Stat" | "Ability")?`, `abilities: { AbilitySlot }`. `AbilitySlot = { id: string, cooldown: number }`.
- `Reset(player)` обнуляет оба (между забегами слоты не сохраняются).

#### Remotes

Добавлены три ремоута в `Remotes.Names`:
- `AbilityAcquired(slotIdx, abilityId)` — игрок получил способность в слот N (1..4).
- `AbilityFired(slotIdx)` — сервер выполнил auto-cast, клиент запускает визуал cooldown'а.
- `AbilitiesReset()` — сброс слотов (на InGame, restart, выход в лобби).

`LevelUpPending` теперь шлёт `{ kind, cards }`.

#### Клиент: модалка и HUD

- **`LevelUpModal`**: при `kind = "Ability"` заголовок становится **`NEW ABILITY`** оранжевым (RGB 255,180,90) с подзаголовком «Выбери способность»; при `kind = "Stat"` — старый синий **`LEVEL UP`** + «Выбери одно улучшение». Тот же 3-card layout, тот же `ConfirmUpgrade(id)` (id может быть upgradeId или abilityId — сервер разруливает по `pendingKind`).
- **`PlayerHud`**: 4 слота под статами теперь — реальные ability-слоты с:
  - иконкой-буквой (`AbilityConfig.icon`, окрашена в `iconColor`),
  - **cooldown-overlay'ем** — тёмный полупрозрачный прямоугольник, «спадает» сверху вниз пропорционально remaining/total,
  - **cooldown-цифрами** в центре слота: целые секунды при ≥ 1 c, доли при < 1 c.
  - Тик происходит на `RenderStepped` (плавно) на основе `os.clock()` от момента `AbilityFired`.
- API HUD: `SetAbilitySlot(slotIdx, abilityId)`, `OnAbilityFired(slotIdx)`, `ResetAbilitySlots()`.
- **`UIController`** маршрутизирует `AbilityAcquired` → `hud:SetAbilitySlot`, `AbilityFired` → `hud:OnAbilityFired`, `AbilitiesReset` → `hud:ResetAbilitySlots`. `LevelUpPending` теперь распаковывает `{ kind, cards }` (с обратной совместимостью).

#### Init order

`server/init.server.luau`: `AbilitySystem.Init()` поставлен **перед** `XpSystem.Init()`, потому что `XpSystem.OnInGame` / `OnLeaveGame` зовут `AbilitySystem.ResetForPlayer`, а `XpSystem.resolveLevelUp` зовёт `AbilitySystem.GrantAbility`.

**Что увидишь:**

1. Достиг 5-го уровня → модалка с заголовком **`NEW ABILITY`** и тремя случайными способностями.
2. Выбрал — иконка-буква появилась в первом из 4-х слотов под статами.
3. Через ~1 c способность сработала: вокруг тебя AoE-эффект (Time Lock замораживает врагов в радиусе), на слоте появилось тёмное «затухание» с цифрой обратного отсчёта.
4. На 10/15/20 уровне — снова `NEW ABILITY` (3 случайных из *оставшихся*).
5. После 4-й способности на 25/30/… снова обычные **`LEVEL UP`** Stat-апгрейды.

**Открыто (на будущее):**

- Stat-апгрейды на конкретные способности (`+10% damage to fireball`, `−1.5 c cooldown to time_lock_pulse`, `+4 radius to poison_nova`) — добавятся в `UpgradeConfig` и будут попадать в обычные Stat-выборы, как только у игрока есть соответствующая способность.
- VFX: пока эффекты «невидимые» (фриз = враг просто стоит, poison = floating numbers тикают, echo_slam — мгновенные числа). Можно добавить decals/particles/shockwaves.
- Балансировка: cooldown'ы и числа подобраны на глаз, нужны playtest'ы.
- Звуки на cast (отдельный SFX per `kind`).

---

### Patch 16 — Снаряды на паузе во время выбора апгрейда _(2026-05-01)_

Маленькая критическая правка по фидбеку игрока: при level-up'е (выбор апгрейда) мир замораживается через `profile.paused = true` + `EnemySpawner.SetPaused`, но **снаряды**, уже выпущенные Ranged-врагами и летящие в воздухе, продолжали двигаться и могли попасть в игрока, пока он читал карточки апгрейдов. Теперь `ProjectileSystem` тоже встаёт на паузу.

- `src/server/ProjectileSystem.luau`:
  - Добавлено внутреннее поле `pausedPlayers: { [Player]: number }` — таймстамп `os.clock()` момента постановки на паузу.
  - В `onHeartbeat` снаряд, у которого `pausedPlayers[proj.owner] ~= nil`, **полностью пропускается** (не двигается, не хитает, не приближается к expiresAt).
  - Новая `ProjectileSystem.SetPaused(player, on)`:
    - `on=true`: записывает `pausedPlayers[player] = os.clock()` (idempotent — повторный вызов не сбрасывает таймстамп).
    - `on=false`: считает `elapsed = now - pausedAt`, удаляет запись, и **сдвигает `expiresAt += elapsed`** у всех снарядов этого игрока. Это критично: иначе 20-секундный жизненный таймер (Patch 15) «сгорал» бы пока игрок выбирает апгрейд, и на снятии паузы все снаряды моментально destroy.
    - При снятии паузы у не-paused игрока — no-op.
  - В `Players.PlayerRemoving` чистится `pausedPlayers[player]` (на случай ухода во время паузы).
- `src/server/XpSystem.luau`:
  - В `startLevelUp` добавлен `ProjectileSystem.SetPaused(player, true)` рядом с `EnemySpawner.SetPaused`.
  - В `resolveLevelUp` — `ProjectileSystem.SetPaused(player, false)` после `EnemySpawner.SetPaused(player, false)`.
  - В `OnLeaveGame` — `ProjectileSystem.SetPaused(player, false)` если игрок был на паузе (на случай выхода в Lobby во время выбора).

**Что увидишь:** во время модалки выбора апгрейда оранжевые снаряды теперь **застывают в воздухе** (как и враги), и продолжают полёт ровно с того места, где замёрзли, как только ты выбрал карточку. 20-секундный жизненный таймер не сгорает в фоне.

---

### Patch 15 — Снаряды Ranged-врагов живут 20 сек _(2026-05-01)_

Маленькая, но ощутимая правка по фидбеку игрока: оранжевые снаряды от Ranged-врагов раньше исчезали при достижении snapshot-позиции игрока + 6 units overshoot. Теперь они живут **ровно 20 секунд** и продолжают лететь по прямой всю эту длину, после чего destroy.

- `src/server/ProjectileSystem.luau`:
  - Добавлен `ENEMY_PROJ_LIFETIME = 20.0` сек.
  - Удалён early-destroy по достижении target+overshoot. Вместо `maxDist = dist + ENEMY_PROJ_OVERFLY` теперь `maxDist = ENEMY_PROJ_MAX_DIST = 600` (safety-cap, не должен срабатывать в нормальной игре — карта 390×390).
  - В тип `Projectile` добавлено поле `expiresAt: number?`. У Enemy-снарядов оно ставится в `os.clock() + ENEMY_PROJ_LIFETIME`.
  - В `tickEnemyProjectile` после hit-теста добавлена проверка `os.clock() >= proj.expiresAt → destroy`.
  - Player-снаряды не тронуты (у них `expiresAt = nil`, поведение прежнее: догоняют цель и исчезают).

**Игровое последствие:**
- Снаряд летит дольше → если игрок сделает круг и снова окажется на траектории, может получить урон даже через секунды после самого выстрела.
- Визуально на карте может быть видно несколько «трассирующих» снарядов одновременно — они формируют опасные коридоры, которые надо помнить.
- Hit-detection по-прежнему по HRP игрока, в радиусе `ENEMY_PROJ_HIT_RADIUS = 1.8`.

---

### Patch 14 — HUD: 3 колонки + инвентарь предметов _(2026-05-01)_

Доделка HUD'а до полной Dota-структуры по фидбеку игрока. Структура была «портрет / бары+статы / скиллы под», игрок попросил перенести скиллы прямо под статы (а не отдельным рядом по центру) и добавить **отдельную колонку под инвентарь предметов**.

- **Контейнер HUD теперь делится на 3 колонки** (горизонтальный UIListLayout):
  - **Левая** — портрет 110×110 + золотой Lv-бейдж в нижнем-левом углу.
  - **Средняя** (470 px) — вертикальный стек: HP-бар (30 высота) → XP-бар (18) → стат-строка `DMG · ATK · RNG` (18) → ряд из 4-х скилл-слотов 50×50, выровнен влево. Скиллы теперь визуально привязаны к статам и не парят сами по себе.
  - **Правая** — инвентарь: **сетка 3×2 = 6 слотов** под предметы (50×50 каждый, через UIGridLayout). Сейчас все шесть пустые с тире-плейсхолдером, как и скиллы. По мере того, как добавим систему предметов, эти слоты будут заполняться иконками.
- Скилл-слот и инвентарь-слот рендерятся одной helper-функцией `makeSlot(name, layoutOrder)`, чтобы стиль (цвет, обводка, скругление, плейсхолдер «—») был идентичным.
- Все размеры переехали в константы наверху файла (`PORTRAIT_SIZE_PX`, `MIDDLE_WIDTH_PX`, `ITEM_GRID_COLS/ROWS`, `SKILL_COUNT`, и т.д.). Высота и ширина контейнера вычисляются производно — добавишь скилл/предмет → автоматически перестроится.
- Wave-pill сверху-центру не трогали — он остаётся отдельной плашкой.
- Файл: `src/client/ui/PlayerHud.luau` — снова rewrite (~520 строк).

**Что увидишь:**

1. Внизу-центру **широкая панель** (≈770 px). Слева твой аватар + золотой `Lv 1`. В центре зелёный HP, синий XP, статы, и под ними — **4 пустых скилл-слота** прямо под статами (а не сами по себе посреди экрана). Справа — **сетка 3×2 = 6 пустых слотов под предметы**.
2. Wave-индикатор всё так же сверху-центру, отдельной плашкой.
3. Стат-строка обновляется в реальном времени при апгрейдах.

**Открыто (на будущее):**

- Реальные скиллы → апдейтим иконки и cooldown-overlay в существующих 4 скилл-слотах.
- Реальная система предметов → drop'ы на земле, подбор, drag-drop в инвентарь, иконки в 6 правых слотах.
- Tooltip на наведение на портрет/слоты с подробной разбивкой.

---

### Patch 13 — Dota-style HUD + staggered spawn + radius _(2026-05-01)_

UI-косметика плюс пара ощутимых правок боя по фидбеку:

- **HUD переехал в стиль Dota**: один панель внизу-центру экрана.
  - Слева — портрет игрока (Roblox-аватар через `rbxthumb://AvatarHeadShot`) + золотой круглый бейдж уровня в нижнем-левом углу портрета.
  - В центре — большой зелёный HP-бар (`X / Y` крупными цифрами), под ним меньший синий XP-бар (`Lv N (xp/next)`), под XP — строка статов: `DMG 25 · ATK 0.42s · RNG 65`.
  - Под секцией с барами — ряд из 4-х пустых слотов под скиллы (заглушки, тонкая обводка, тире внутри). Когда скиллы появятся — слот превратится в иконку с cooldown-overlay'ем.
  - Wave-индикатор переехал в верх-центр (отдельный pill `Wave N`, чтобы не загромождать боевой HUD).
  - Файл: `src/client/ui/PlayerHud.luau` (полный rewrite, ~430 строк).
- **Текущий урон в HUD**: новый ремоут `StatsChanged({damage, attackInterval, attackRange, maxHp, moveSpeed})`. Сервер шлёт его при входе в `InGame` и после каждого `ConfirmUpgrade` (т.е. как только апгрейд изменил профиль). HUD рендерит три самых важных значения в стат-строке. См. `XpSystem.fireStatsChanged` и `UIController` подписку на `StatsChanged`.
- **Враги спавнятся дальше от персонажа**: было `radius ∈ [30..60]`, стало `[70..110]`. У игрока теперь есть несколько секунд на манёвр перед первым контактом.
- **Staggered spawn**: волна больше не появляется в один кадр. Вместо этого `EnemySpawner.SpawnWave` строит очередь N enemy-id'шек и заводит `SpawnJob` (Heartbeat-driven). Каждые `0.5 сек` выходит батч из `10` врагов до полного исчерпания очереди. Для волны 50 — 5 батчей за 2.5 сек, для волны 60 — 6 батчей за 3 сек, и т.д.
  - WaveManager не сломан: `state.enemiesAlive = count` (запланированный total), а не `GetEnemyCount()`. Когда все `count` `EnemyKilled`-сигналов прилетят — волна завершена. `SpawnJob` тоже замораживается на pause (level-up). См. `EnemySpawner.SpawnJob`, `tickSpawnJob`, `SPAWN_BATCH_SIZE`, `SPAWN_BATCH_INTERVAL`.

**Что увидишь:**

1. Внизу-центру лежит чёрная панель с твоим аватаром и золотым "Lv 1" под ним. Зелёный HP-бар, синий XP-бар, строка `DMG 10 · ATK 0.50s · RNG 50`, ниже 4 пустых слота.
2. Сверху-центру маленький `Wave 1`.
3. После Play — поначалу пусто (далеко), затем начинают появляться по 10 врагов каждые полсекунды, и вся волна на ринге через ~2.5 сек.
4. Прокачал DamageUp — в стат-строке моментально `DMG 14`, золотой бейдж тоже сменил цифру на `Lv 2`.

**Открыто (на будущее):**

- Реальные скиллы → апдейтим иконки и cooldown-overlay в существующих 4 слотах.
- Hover-tooltip на портрет/слоты с подробной разбивкой статов.
- Кнопка Settings прямо в HUD (сейчас доступна только из лобби).
- Сервер-side ScreenSpace damage indicator — направление, откуда тебя ударили (сейчас просто flash).

---

### Patch 12 — Waves + XP/Levels + Death stats (этапы 6 / 7 / 8) _(2026-05-01)_

Большая выдача: добавлены три новых серверных модуля и две новых клиентских UI-формы. Игра наконец-то превратилась из «спавн 50 врагов и бей» в полноценный MVP-цикл с прогрессией.

**Что сделано (сервер):**

- `server/WaveManager.luau` — менеджер волн.
  - Старт волны 1 на входе в `InGame`.
  - Параметры волны N: `count = 50 + (N-1)*10`, `hpMult = 1 + (N-1)*0.20`, `dmgMult = 1 + (N-1)*0.10`.
  - Подписан на `CombatSystem.EnemyKilled` (Signal). Когда счётчик доходит до 0 — `INTERMISSION = 2 сек` пауза, потом стартует следующая волна.
  - Если в момент окончания волны игрок на level-up'е (`profile.paused = true`) — менеджер ждёт, пока он выберет апгрейд.
  - Шлёт `Remotes.WaveStarted(waveNum, totalEnemies)` клиенту.
  - Открыт API `WaveManager.GetCurrentWave(player)` для RunStats / DeathUI.

- `server/XpSystem.luau` — XP, уровни, level-up.
  - Подписан на `CombatSystem.EnemyKilled`. XP per kill: `Melee = 1`, `Ranged = 2`.
  - Пороги уровней: стартовый `xpToNext = 5`, далее `nextThreshold(prev) = max(prev+2, round(prev*1.4))`. Получается `5 → 7 → 10 → 14 → 20 → 28 → ...`.
  - На level-up'е:
    1. `profile.paused = true` (CombatSystem пропускает Heartbeat-тик игрока).
    2. `EnemySpawner.SetPaused(player, true)` (враги замирают, Ranged'ы не стреляют).
    3. `Humanoid.WalkSpeed = 0` (игрок не двигается).
    4. `UpgradeConfig.PickRandom(3)` → `Remotes.LevelUpPending(cards)` клиенту.
  - На `Remotes.ConfirmUpgrade(id)`:
    1. Валидация id (должен быть в списке `pendingChoices`, иначе warn + игнор).
    2. `UpgradeConfig.Get(id).apply(profile)` — мутация профиля.
    3. `CombatSystem.ApplyProfileToHumanoid(player)` — синхронизация `MaxHealth` / `WalkSpeed` (включая полный heal по флагу `_healToFull`).
    4. Снять паузу.
    5. Если в очереди ещё уровень (xp ≥ xpToNext после применения) — снова startLevelUp.
  - Шлёт `Remotes.XpChanged(xp, level, xpToNext)` клиенту после каждого изменения.

- `server/RunStats.luau` — статистика забега.
  - На `OnInGame` — обнуляет `{ kills = 0, startedAt = os.clock(), finalized = false }`.
  - Подписан на `CombatSystem.EnemyKilled` — инкрементит kills.
  - На `OnRunEnded` (Death или Exit живым) — финализирует, читает `WaveManager.GetCurrentWave(player)`, шлёт `Remotes.RunEnded({ kills, timeAlive, wave })`.

- `shared/UpgradeConfig.luau` — реестр из 5 апгрейдов:
  - `DamageUp` — `+5 damage`.
  - `AttackSpeedUp` — `attackInterval *= 0.85` (минимум `0.1`).
  - `MaxHpUp` — `+25 maxHp` + полный heal.
  - `AttackRangeUp` — `+15 attackRange`.
  - `MoveSpeedUp` — `+2 moveSpeed`.
  - API: `Get / GetAllIds / GetCard / PickRandom(n)` (Fisher-Yates partial shuffle).

- `server/PlayerProfile.luau` — расширен:
  - Новые поля: `paused`, `maxHp`, `moveSpeed`, `xp`, `level`, `xpToNext`, `pendingChoices`.
  - `Reset()` сбрасывает прогрессию и статы к дефолтам на каждый InGame (мета-прогрессии нет).

- `server/EnemySpawner.luau`:
  - `SpawnWave(player, count, opts)` принимает `opts.hpMult` и `opts.dmgMult` — масштабирует Part-атрибуты `MaxHP`/`HP`/`Damage` и поля `EnemyEntry.maxHp` / `EnemyEntry.damage` / `EnemyEntry.hp`.
  - Новый API: `SetPaused(player, on)` — замораживает Heartbeat-AI пула (враги стоят, Ranged'ы не стреляют). Авто-снимается на `ClearWave` / `PlayerRemoving`.
  - `ApplyDamage` теперь возвращает `entry.maxHp` (scaled), а не базовый `stats.hp`.

- `server/CombatSystem.luau`:
  - Новый server-side **Signal** `CombatSystem.EnemyKilled` (player, killedPart, meta) — на него подписаны WaveManager / XpSystem / RunStats. Параллельно идёт клиентский `Remotes.EnemyKilled` (для звуков/VFX позже).
  - Heartbeat-тик игрока пропускается, если `profile.paused` (атаки не идут, melee-контакт не наносится).
  - Контактный урон Melee теперь читается из `entry.damage` (scaled), а не `entry.stats.damage`.
  - Новый API: `CombatSystem.ApplyProfileToHumanoid(player)` — синкает `profile.maxHp` / `profile.moveSpeed` в `Humanoid`, обрабатывает флаг `_healToFull`. Вызывается в `OnInGame` (после Reset) и в XpSystem после применения апгрейда.

- `shared/Remotes.luau` — добавлены имена ремоутов:
  - `WaveStarted` (S→C), `XpChanged` (S→C), `LevelUpPending` (S→C), `RunEnded` (S→C), `ConfirmUpgrade` (C→S).

- `server/init.server.luau`:
  - Подключены `WaveManager.Init()`, `XpSystem.Init()`, `RunStats.Init()` после `CombatSystem.Init()` (порядок важен — они подписываются на Signal).
  - На `Loading → InGame`: `CombatSystem.OnInGame → XpSystem.OnInGame → RunStats.OnInGame → WaveManager.OnInGame` (последний внутри спавнит wave 1 через `EnemySpawner.SpawnWave` со scaling).
  - На `* → Lobby` (из InGame/Death/Loading) и на `* → Death`: `RunStats.OnRunEnded` (если выходим из InGame), затем cleanup всех модулей.

**Что сделано (клиент):**

- `client/ui/PlayerHud.luau` — теперь три строки сверху-слева:
  1. **Wave N** (большим шрифтом) — обновляется по `WaveStarted`.
  2. **HP bar + текст** `current / max` — слушает локальный `Humanoid.HealthChanged`. Цвет лерпит зелёный↔красный по фракции HP. Flash на `PlayerDamaged` ремоут.
  3. **XP bar + Level** `Lv N (xp/next)` — обновляется по `XpChanged`.
  - Layout через `UIListLayout` с `LayoutOrder` 1/2/3.

- `client/ui/LevelUpModal.luau` (новый файл) — overlay-окошко выбора апгрейда.
  - Полупрозрачный затемнённый фон (`Transparency = 0.45`, блокирует клики до мира).
  - Заголовок «LEVEL UP» + подзаголовок «Выбери одно улучшение».
  - 3 карточки в ряд (через `UIListLayout` Horizontal). Каждая: `displayName` (большой шрифт), разделительная линия, `description` (мелким шрифтом, wrap).
  - Hover-эффект (фон карточки светлеет).
  - Клик по карточке: оптимистично прячет модалку + шлёт `ConfirmUpgrade(id)`.
  - DisplayOrder 70 — выше LobbyUI и DeathUI.
  - Принудительно прячется в `applyState`, если игрок ушёл из InGame (Death / Lobby).

- `client/ui/DeathUI.luau` — теперь показывает статистику забега:
  - Под заголовком «YOU DIED» и подзаголовком — три строки моноширинно: `Wave N`, `Kills Y`, `Time mm:ss`.
  - Метод `SetStats({ wave, kills, timeAlive })` вызывается UIController'ом по `RunEnded` ремоут.
  - Время форматируется в `mm:ss` от `timeAlive` (округление до секунды).
  - Панель увеличена с `420×240` до `440×340`, чтобы уместить статы.

- `client/ui/init.luau` (UIController) — расширен:
  - Mount LevelUpModal, подписка на `OnConfirm` → `ConfirmUpgrade:FireServer`.
  - Подписка на `WaveStarted` → `hud:SetWave(n)`.
  - Подписка на `XpChanged` → `hud:SetXp(xp, level, next)`.
  - Подписка на `LevelUpPending(cards)` → `levelUpModal:ShowChoices(cards)`.
  - Подписка на `RunEnded(stats)` → `deathUi:SetStats({ wave, kills, timeAlive })`.
  - В `applyState`: LevelUpModal принудительно скрывается на любом не-InGame состоянии (страховка, если игрок умер прямо во время выбора апгрейда).

**Как это всё работает в Studio (Play → Death):**

1. Жмёшь Play. Заходишь на Field. HUD сверху-слева: `Wave 1`, HP-бар `100/100`, XP-бар `Lv 1 (0/5)`.
2. Спавнится 50 врагов (scaling 1.0×).
3. Убиваешь врага → HUD меняется (`Lv 1 (1/5)`). На 5-м убийстве — модалка LEVEL UP с 3-я апгрейдами. Время замирает: ты не двигаешься, враги не двигаются, никто не стреляет.
4. Кликаешь на карточку — апгрейд применяется (например `+5 damage`). Модалка прячется. Время идёт. HUD: `Lv 2 (0/7)`.
5. Доубиваешь оставшихся 45 врагов. Через 2 секунды — `Wave 2`, спавнится 60 врагов, HP/dmg ×1.2.
6. Снова левел-апаешься, выбираешь следующий апгрейд (можно повторно — карточки на каждый level-up рандомные). Заметно: бьёшь сильнее, дольше живёшь, бегаешь быстрее.
7. Когда умираешь — `YOU DIED` + статы: `Wave 3 / Kills 47 / Time 02:13`. Кнопки **Restart** (новый забег с волны 1, статы обнуляются) / **Exit** (в лобби).

**Архитектурные заметки**

- **Server-authoritative**: XP, level, апгрейды, scaling — всё считается на сервере. Клиент только показывает. Невалидный `ConfirmUpgrade` на сервере отвергается (`warn` + игнор), на клиенте уже исчезла модалка → второй ConfirmUpgrade прийти не может (если только клиент не сломан).
- **Pause architecture**: единый флаг `profile.paused` синхронно держится тремя местами — `CombatSystem` (тик игрока), `EnemySpawner` (`SetPaused`), `Humanoid.WalkSpeed = 0`. Снимается атомарно в `XpSystem.resolveLevelUp`.
- **Scaling без хардкода**: `WaveManager` шлёт `hpMult` / `dmgMult` как opts в `EnemySpawner.SpawnWave`. Если потом захочется кривую `1.1 → 1.3 → 1.5` (как было в плане) вместо линейной `1 + (N-1)*0.20`, подмена локальная — одна строчка в `WaveManager`.
- **Reset стат на InGame**: `PlayerProfile.Reset` обнуляет `damage / attackInterval / attackRange / maxHp / moveSpeed / xp / level / xpToNext` к дефолтам. Когда появится мета-прогрессия (DataStore), эта строчка уберётся / поменяется.

**Открыто на будущее (в этот патч не входит):**

- Лимит общего числа врагов (200 как было в плане) — сейчас просто `50 + (N-1)*10`.
- Кривая scaling'а `1.1 / 1.3 / 1.5` (с шагом, который растёт быстрее) — сейчас линейная.
- Больше апгрейдов: проценты крита, регенерация, новые оружия, разовые активы.
- Боссы / отдельные encounter-события каждые N волн.
- Мета-прогрессия (DataStore): золото, разблокировка карт/предметов между забегами.
- Sound FX (level-up jingle, kill-confirm, hit-marker) — пока всё немое.

### Patch 11 — Балансировка: враги медленнее _(2026-05-01)_

**Что сделано**
- `shared/EnemyConfig.luau` — снижены скорости:
  - `MeleeBasic.speed`: `15 → 8` units/sec.
  - `RangedBasic.speed`: `10 → 6` units/sec.
- Остальные статы (`hp`, `damage`, `attackRange`, `attackCooldown`, `projectileSpeed`) не тронуты.

**Зачем**
- При 50 врагах толпа быстро упиралась в игрока и не оставляла шансов отойти/кайтить.
- Скорость мили теперь ощутимо ниже скорости персонажа Roblox (`16 walkspeed`) — игрок может отрываться от стаи и фокусить группами.
- Ranged'ы теперь медленнее подтягиваются к границе `attackRange = 40`, давая больше окна на стрельбу/уворот от их снарядов (snapshot-снаряды летят с `projectileSpeed = 30`, что всё ещё значительно быстрее самого врага).

**Как менять дальше**
- Все статы лежат в одной таблице `STATS` в `shared/EnemyConfig.luau`. Дёргаешь нужное число — пересборка не нужна, Studio Rojo-sync подхватит на следующем плее.
- Скейлинг между волнами должен делать `WaveManager` (ещё нет) — он будет умножать базовые статы на коэффициенты по номеру волны.

---

### Patch 10 — Снаряды (визуал + Ranged), spatial grid, HUD HP, мульти-HP-бары _(2026-05-01)_

**Что сделано**

- `server/ProjectileSystem.luau` — **унифицированная авторитативная система снарядов** (новый файл).
  Два типа:
  - **Player attack** — homing-визуал от игрока к Part'у врага. Урон уже посчитан в `CombatSystem` синхронно при выстреле; снаряд только «догоняет» (~0.1 сек). Если враг умирает в полёте — сохранена fallback-позиция, снаряд долетает до точки и исчезает.
  - **Enemy attack** — снаряд от Ranged-врага в **snapshot позиции игрока** (фиксированная точка в момент выстрела). Снаряд НЕ преследует, летит прямо. Hit-detection на каждом тике проверяет расстояние до `HumanoidRootPart` ≤ `ENEMY_PROJ_HIT_RADIUS=1.8` → `Humanoid:TakeDamage` + `PlayerDamaged` ремоут. По достижении target-позиции (+ overflow 6 units) снаряд уничтожается без урона = игрок успешно увернулся.
  - Все снаряды живут в `Workspace.Projectiles`, Anchored=true, Heartbeat-tween. `ClearForPlayer` чистит на смерть/Lobby/disconnect.
- `server/EnemySpawner.luau` — два изменения:
  - **Spatial grid** для separation. Раньше O(N²) (для 50 врагов 2500 проверок/кадр), теперь O(N). Каждый кадр строится `grid: {[hash] = {idx,...}}` по ячейкам `SEP_CELL_SIZE = 6 units`; для каждого врага проверяются только индексы в 3×3 соседних ячейках. Готово к 200+ врагам.
  - **Стрельба Ranged**: внутри `updatePool`, после `cooldown -= dt`, если `type == "Ranged" && cooldown <= 0 && distance <= attackRange` — захватывается `Vector3.new(px, hrpY, pz)` (snapshot текущей позиции игрока) и вызывается `ProjectileSystem.FireEnemy(...)`. Cooldown сбрасывается на `stats.attackCooldown` (2 сек по умолчанию).
- `server/CombatSystem.luau` — `fireAttack` дополнительно вызывает `ProjectileSystem.FirePlayer(player, hrpPos, target)` ДО `ApplyDamage` (чтобы targetPart был ещё жив для homing-привязки).
- `server/init.server.luau` — `ProjectileSystem.Init()` поднимается ДО `EnemySpawner.Init()`. На `* → Lobby` и `* → Death` дополнительно вызывается `ProjectileSystem.ClearForPlayer(player)`.
- `client/ui/EnemyHpBars.luau` — **новый менеджер мульти-HP-баров**. Заменяет старый `EnemyHpBar` (singular). Бар появляется над врагом, КОГДА игрок в него попадает (на `DamageDealt`-ремоуте), держится 3 сек после последнего удара, затем fade за 0.4 сек. Каждый удар сбрасывает таймер. Когда Part уничтожается — бар авто-снимается через `AncestryChanged`. Может быть много баров одновременно (отдельный для каждого повреждённого врага). Источник цифр — атрибуты `HP / MaxHP` на Part'е (синкаются сервером).
- `client/ui/PlayerHud.luau` — **HUD HP игрока сверху-слева**. Слушает локальный `Humanoid.HealthChanged` (источник цифр; видит ВСЕ изменения — урон, реген, респавн). `PlayerDamaged` ремоут используется только для короткого визуального flash'а панели (TweenService, 0.18 сек). Цвет fill'а плавно меняется от зелёного к красному с убыванием HP. Переподписывается на нового Humanoid'а после респавна (через `Player.CharacterAdded`).
- `client/ui/init.luau` (UIController) — рефактор combat-роутинга:
  - `EnemyHpBar` (singular) удалён, на его место — `EnemyHpBars` (plural). `Mount/Unmount` синхронно с `InGame` (вне `InGame` HP-бары не нужны).
  - `DamageDealt` теперь параллельно дёргает `EnemyHpBars:Show(part)` (показ/обновление бара) И `DamageNumbers:Show(part, dmg)`.
  - `TargetChanged` больше НЕ управляет HP-баром (бары привязаны к damage-событиям, а не к target'у). Зарезервирован под будущий target-маркер (стрелочка над текущей целью).
  - `PlayerHud` поднимается в `Init`, виден только в `InGame`.
  - `PlayerDamaged` ремоут роутится в `PlayerHud:OnHit` для flash'а.
- `client/ui/EnemyHpBar.luau` — **удалён**.

**Как работает (поток одного выстрела игрока)**
1. `CombatSystem.fireAttack`: `findTarget` → лучший Part по режиму.
2. `ProjectileSystem.FirePlayer(player, hrp.Position, target)` — белый шарик летит от HRP к врагу со скоростью 120 units/sec.
3. **Параллельно (синхронно в этом же тике)** `EnemySpawner.ApplyDamage(target, 10)` — реальный урон применяется мгновенно, атрибут `HP` обновляется.
4. `DamageDealt(part, 10, hpLeft, maxHp)` ремоут летит клиенту.
5. На клиенте: `EnemyHpBars:Show(part)` создаёт/обновляет бар над врагом (или сбрасывает 3-сек таймер если он уже был); `DamageNumbers:Show(part, 10)` спавнит floating-текст «-10».
6. Снаряд продолжает лететь к врагу. По достижении (или если враг был убит этим ударом — до его последней позиции) — Destroy.

**Как работает (поток выстрела Ranged-врага)**
1. `EnemySpawner.updatePool`: для каждого Ranged-врага cooldown тикается каждый кадр.
2. Когда враг подходит на `attackRange = 40` units И cooldown <= 0:
   - захватывается snapshot `Vector3.new(playerX, playerY, playerZ)` в эту секунду;
   - `ProjectileSystem.FireEnemy(player, enemyPos, snapshot, speed=30, damage=8)` спавнит оранжевый шарик;
   - cooldown = 2.0 сек.
3. Шарик летит ПРЯМО к snapshot-позиции (а не за игроком). На каждом тике `ProjectileSystem` считает расстояние от шарика до текущего HRP игрока — если ≤ 1.8 → `Humanoid:TakeDamage(8)` + `PlayerDamaged` ремоут.
4. Если игрок успел отойти с линии — шарик пролетает мимо, после `targetDist + 6 units` уничтожается без урона. **Можно дождаться выстрела и шагнуть в сторону** — это и есть «не лететь за мной».

**Как работает (HP-бары врагов)**
- Раньше: один бар над текущей целью.
- Теперь: бар появляется на любого врага, в которого игрок ПОПАЛ (DamageDealt-событие). Множественные бары могут жить одновременно.
- Каждый удар по тому же врагу = `lastHitAt = os.clock()`. Через 3 сек без ударов начинается fade за 0.4 сек, потом бар уничтожается.
- При `AncestryChanged → Parent=nil` (враг убит) — бар снимается мгновенно.

**Как работает (HUD HP игрока)**
- ScreenGui `PlayerHud` сверху-слева: тёмная панель + текстом `X / Y` + цветной HP-бар.
- Цвет fill'а — линейный лерп зелёный↔красный по фракции HP.
- Источник цифр — `Humanoid.HealthChanged` (локальный). Это означает что HP актуален даже если сервер не отправил `PlayerDamaged` (например на регенерацию или ressurect).
- `PlayerDamaged` ремоут используется только для дополнительной обратной связи (flash панели на белый и обратно).
- Переподписка на нового Humanoid'а после респавна — через `CharacterAdded`.

**Как работает (Spatial grid для separation)**

Раньше для каждой пары (i, j) проверяли расстояние, итого N×N сравнений. При 50 врагах = 2500/кадр, при 200 = 40000/кадр (плохо).

Теперь:
1. Перед обходом строим `grid: {[hashKey] = {idx, idx, ...}}`. Hash = `(cellX + 1024) * 4096 + (cellZ + 1024)`. Cell size = 6 units.
2. Для врага в ячейке (cx, cz) проверяем только индексы в 9 ячейках: `[cx-1..cx+1] × [cz-1..cz+1]`.
3. Среднее число соседей в ячейке при 200 равномерно разбросанных врагах ≈ 200/(карта/cell²) — единицы. Итого **~9 проверок на врага** вместо N → O(N) total.

`SEP_CELL_SIZE` подобран так, чтобы он **>= max(halfWidth_a + halfWidth_b + GAP)** по всем парам типов врагов. Для текущих 3×3 кубов это ≈ 3.5; ставим 6 с запасом. Если позже добавим врагов крупнее cell size — нужно либо поднять cell size, либо разбить большого врага на несколько grid-инсёртов.

**Где искать в коде**

- ProjectileSystem: `src/server/ProjectileSystem.luau`
- Spatial grid + Ranged firing: `src/server/EnemySpawner.luau` (`updatePool`, секции `(1b)` и `(1c)`)
- Player projectile call: `src/server/CombatSystem.luau` `fireAttack`
- Multi HP bars: `src/client/ui/EnemyHpBars.luau`
- Player HUD: `src/client/ui/PlayerHud.luau`
- Routing: `src/client/ui/init.luau`

**Открыто на будущее**

- Crit / knockback / weapons / DataStore / стат забега — следующий этап.
- Target indicator (стрелочка над текущей целью) — `TargetChanged` ремоут уже есть, в UIController зарезервировано место.
- Звук / частицы при killed — есть `EnemyKilled` ремоут, можно навешать.
- Damage flash на врагов (краткий white-tint при попадании) — сейчас визуал ограничен HP-баром и damage number'ом.
- Когда добавим врагов с halfWidth > 3 — поднять SEP_CELL_SIZE или multi-cell insert.
- Dynamic projectile speed scaling по дистанции (сейчас фикс 30 для Ranged). Можно сделать так чтобы dwell time от выстрела до приземления был константой.

---

### Patch 9 — Combat System (auto-attack + damage + смерть) _(2026-05-01)_

**Что сделано**
- `shared/TargetingModes.luau` — типизированный enum режимов автоатаки: `Nearest | LowestHP | HighestHP`. `IsValid` / `Coerce` для защиты от инъекций с клиента, `LIST` со списком и описанием.
- `shared/Remotes.luau` — добавлены ремоуты: `SetTargetingMode` (C→S), `TargetChanged` (S→C), `DamageDealt` (S→C), `EnemyKilled` (S→C), `PlayerDamaged` (S→C, под HUD).
- `server/PlayerProfile.luau` — per-player session state: `targetingMode, attackTimer, currentTarget, damage, attackInterval, attackRange`. Сюда же сядут будущие модификаторы оружия / способностей.
- `server/CombatSystem.luau` — главный модуль боя:
  - Heartbeat-цикл: для каждого игрока в `InGame` тикает `attackTimer`, по нулю выбирает цель и бьёт.
  - Targeting: `findTarget` за один проход пула считает score по режиму (distance² для Nearest, hp для LowestHP, -hp для HighestHP) и возвращает лучший Part.
  - Серверная проверка: урон считается ТОЛЬКО на сервере (`EnemySpawner.ApplyDamage`), клиент только отображает.
  - Контактный урон Melee-врагов: per-enemy `meleeAttackTimer`, если в радиусе `MELEE_TOUCH_RANGE = 4.0` — `Humanoid:TakeDamage`.
  - Смерть игрока: подписка на `Humanoid.Died` → `GameStateManager.SetState(player, "Death", "died")`.
- `server/EnemySpawner.luau` — расширен:
  - Новые экспорты: `GetPool(player)`, `GetEntry(player, part)`, `ApplyDamage(player, part, dmg)`, `RemoveEnemy(player, part)`.
  - `EnemyEntry` получил `meleeAttackTimer`, `ApplyDamage` синхронизирует атрибут `HP` на Part'е (для клиентского HP-бара).
- `server/init.server.luau` — хуки FSM:
  - `Lobby/Loading → InGame` → `EnemySpawner.SpawnWave` + `CombatSystem.OnInGame`.
  - `* → Death` → `CombatSystem.OnLeaveGame` + `EnemySpawner.ClearWave` (чтобы трупы не били).
  - `* → Lobby` → `CombatSystem.OnLeaveGame` (currentTarget = nil + TargetChanged(nil) → клиент снимает HP-бар).
- Клиентская часть:
  - `client/ui/LobbyUI.luau` — Settings overlay превращён в рабочую панель: 3 карточки выбора `Nearest / Lowest HP / Highest HP` с подсветкой выбора. На клик дёргает callback → шлёт `SetTargetingMode` на сервер.
  - `client/ui/EnemyHpBar.luau` — `BillboardGui` над текущей целью. Подписан на `GetAttributeChangedSignal("HP")` Part'ы → бар обновляется в реальном времени.
  - `client/ui/DamageNumbers.luau` — на `DamageDealt` спавнит floating-текст над врагом, tween 0.6 сек: подъём + fade. Несколько чисел могут существовать одновременно.
  - `client/ui/DeathUI.luau` — экран смерти с кнопками `Restart` (RequestStartGame) и `Exit` (RequestReturnLobby).
  - `client/ui/init.luau` (UIController) — единая точка маршрутизации: подписан на `StateChanged` (`Lobby` → LobbyUI, `Death` → DeathUI) и на combat-ремоуты (`TargetChanged` → HpBar.Attach/Detach, `DamageDealt` → DamageNumbers.Show).

**Как работает**

- **Автоатака** (главный поток):
  1. На входе в `InGame` сервер вызывает `CombatSystem.OnInGame` → `PlayerProfile.Reset` (`attackTimer = attackInterval`, `currentTarget = nil`).
  2. На каждом Heartbeat для каждого `InGame`-игрока тикается `attackTimer -= dt`.
  3. Когда `attackTimer <= 0` — `findTarget` сканирует пул врагов игрока, фильтрует по `attackRange` (по 2D-расстоянию на земле) и возвращает лучший по выбранному режиму. Если пусто — таймер сбрасывается, цель = nil.
  4. Если цель есть — `EnemySpawner.ApplyDamage(player, part, profile.damage)`. Сервер уменьшает hp, обновляет атрибут `HP` на Part'е, при `hp <= 0` удаляет врага.
  5. `CombatSystem.fireAttack` шлёт клиенту `DamageDealt(part, dmg, hpLeft, maxHp)` (для damage numbers) и `TargetChanged(part)` если цель сменилась. При смерти — `EnemyKilled(part)` + `TargetChanged(nil)`.

- **Контактный урон от Melee** (параллельный поток):
  1. На том же Heartbeat для каждого Melee-врага тикается его собственный `meleeAttackTimer`.
  2. Если враг в радиусе `MELEE_TOUCH_RANGE = 4.0` от `HumanoidRootPart` игрока и таймер <= 0 → `Humanoid:TakeDamage(stats.damage)`, таймер сбрасывается на `MELEE_ATTACK_INTERVAL = 1.0` сек.
  3. Так каждый враг бьёт раз в секунду, независимо от других. Пять враги = до 50 урона/сек на игрока.

- **Смерть игрока**:
  1. `Humanoid.Died` (биндится при `CharacterAdded`) → если игрок сейчас в `InGame`, сервер делает `SetState(Death, "died")`.
  2. Хук в `init.server.luau`: `* → Death` → `CombatSystem.OnLeaveGame` + `EnemySpawner.ClearWave`. Враги исчезают, автоатака останавливается, HP-бар на клиенте снимается.
  3. Клиент: `applyState("Death")` → `DeathUI:Show()`. Игрок жмёт **Restart** → `RequestStartGame({ mapId })` → FSM `Death → Loading → InGame`, новый персонаж, новая волна.

- **Targeting modes**:
  - Клиент шлёт выбранный режим через `SetTargetingMode`. Сервер валидирует через `TargetingModes.IsValid` (защита от спама: throttle 0.1 сек).
  - Профиль игрока хранит текущий режим, `findTarget` использует score:
    - `Nearest`: distance² (меньше = лучше)
    - `LowestHP`: hp (меньше = лучше)
    - `HighestHP`: -hp (больше hp = лучше score)

- **Server authority**:
  - Клиент НИЧЕГО не наносит сам. Никакой `OnTouched`/`Raycast` для урона на клиенте.
  - Все вычисления (выбор цели, урон, смерть) — на сервере. Клиент только показывает (`DamageDealt`, `TargetChanged`).
  - Это закрывает основной exploit-вектор bullet heaven'ов: клиент не может «сам себе докинуть» урон.

**Где искать в коде**
- `src/shared/TargetingModes.luau` — enum + валидатор.
- `src/shared/Remotes.luau` лны 29-44 — каталог `Names` с новыми ремоутами.
- `src/server/PlayerProfile.luau` — стат-профиль.
- `src/server/CombatSystem.luau`:
  - `findTarget` — выбор цели (≈line 100)
  - `fireAttack` — нанесение урона + бродкаст (≈line 150)
  - `processMeleeContacts` — контактный урон Melee→player (≈line 195)
  - `onHeartbeat` — главный таймер (≈line 230)
  - `bindCharacterDeath` — Humanoid.Died → SetState(Death) (≈line 250)
- `src/server/EnemySpawner.luau`:
  - `EnemyEntry` тип с `meleeAttackTimer` (≈line 72)
  - `ApplyDamage` (≈line 455)
  - `RemoveEnemy` (≈line 475)
- `src/server/init.server.luau` — хуки FSM↔CombatSystem (≈line 90+).
- `src/client/ui/LobbyUI.luau` — Settings overlay с targeting selector (`_buildSettingsOverlay`).
- `src/client/ui/EnemyHpBar.luau` — bar с `Attach/Detach` и подпиской на атрибут `HP`.
- `src/client/ui/DamageNumbers.luau` — `Show(part, dmg)` с tween.
- `src/client/ui/DeathUI.luau` — экран смерти.
- `src/client/ui/init.luau` (UIController) — маршрутизация ремоутов в UI.

**Открыто на будущее**
- **Визуал атаки**: сейчас попадание = только damage number + падение HP-бара. Добавить лазер-бим / пулю / частицы.
- **Стрельба Ranged-врагов**: их `cooldown` уже тикается в EnemySpawner (Patch 7), но снаряд пока не спавнится. Добавим в CombatSystem снаряды-Part'ы с raycast по игроку.
- **Spatial grid для O(N)**: `findTarget` и `processMeleeContacts` сейчас O(N) на каждого игрока, плюс separation O(N²). При 200+ врагах перейдём на uniform grid.
- **HUD HP игрока**: `PlayerDamaged` ремоут уже есть (создаётся EnsureAll), но клиент его не слушает — это шаг следующего этапа (HUD).
- **Многооружие**: сейчас одно «оружие» с фиксированным `damage/range/interval` в PlayerProfile. Под weapons/items придёт WeaponConfig.
- **Crit, knockback, элементы**: всё это — модификаторы в формуле `ApplyDamage` или эвент-хуки. Сейчас урон чистый.
- **DataStore**: `targetingMode` живёт только в session-state (PlayerProfile). После DataService будет персистен между сессиями.
- **Стат забега для DeathUI**: пока «YOU DIED + 2 кнопки». Добавим: время, убийства, волна, нанесённый/полученный урон.

---

### Patch 8 — Enemy separation (расталкивание толпы) _(2026-05-01)_

**Что сделано**
- `EnemySpawner.updatePool` переписан в двухфазный обход: сначала считаем desired displacement для каждого врага, потом применяем все позиции разом.
- К движению "к игроку" добавлена **separation-сила** (boids/flocking-стиль): каждый враг получает push-вектор от близких соседей.
- В `EnemyEntry` добавлено поле `halfWidth` (кэш `stats.size.X / 2`) — чтобы не дёргать `stats.size` в горячем цикле.

**Как работает**
- Для пары врагов `(i, j)` вычисляется `minDist = myHalf + otherHalf + SEPARATION_GAP`. Если расстояние меньше — добавляется push в направлении от соседа, с весом `w = (minDist - d) / minDist` (от 1 при полном перекрытии до 0 на границе радиуса).
- Все push'и от соседей суммируются. Если враги случайно совпали (dsq == 0) — толкаем в случайную сторону, чтобы не делить на 0.
- Сумма push'ей масштабируется как `velocity = push * SEPARATION_STRENGTH * dt`. Финальный displacement от separation **клампится по модулю** до `MAX_SEP_STEP_PER_FRAME` (0.4 unit/frame) — это предохраняет от дрожи и взрывного разлёта при плотных скоплениях.
- Финальная позиция = `current + (move к игроку) + (separation push)`, оба клампятся по карте `±MAP_HALF`.
- **Двухфазный обход обязателен**: separation читает позиции всех врагов. Если бы писали Position по ходу, push зависел бы от порядка обхода (нестабильно, плюс не симметрично между парами).
- Сложность: O(N²) на кадр. Для N=50 это 2500 проверок/кадр — копейки на современном железе. При N >> 100 нужно будет перейти на uniform spatial grid (но это пока не нужно).

**Поведение в игре**
- Толпа врагов больше не сходится в одну точку и не "влезает" друг в друга — между телами всегда зазор `SEPARATION_GAP` (0.5 unit).
- Враги по-прежнему стремятся к игроку, но "расступаются", обтекая друг друга — выглядит как настоящая толпа.
- Ranged-враги, остановившиеся на `attackRange`, тоже не лезут друг в друга — стоят с зазором.

**Где искать**
- `src/server/EnemySpawner.luau` — `updatePool` (двухфазный) и константы `SEPARATION_GAP`, `SEPARATION_STRENGTH`, `MAX_SEP_STEP_PER_FRAME`.

**Параметры для тюнинга** (если поведение не нравится)
- `SEPARATION_GAP` — увеличить → больше зазор между врагами.
- `SEPARATION_STRENGTH` — увеличить → push сильнее, меньше шансов проскочить.
- `MAX_SEP_STEP_PER_FRAME` — увеличить → разлёт быстрее, но риск дрожи.

**Открыто на будущее**
- При больших N (200+) перейти на uniform spatial grid (cell size = max enemy size + gap), чтобы separation был O(N · k) вместо O(N²).
- Боссы со специальной "не толкается" логикой — добавить `entry.massScale` или флаг `noSeparation`.
- Knockback-эффекты от оружия игрока (Push, Cyclone) сядут поверх той же системы push'а — просто добавим внешний `pushX/Z` от другого источника.

---

### Patch 7 — EnemyConfig (HP / speed / damage / type) _(2026-05-01)_

**Что сделано**
- Новый shared-модуль `src/shared/EnemyConfig.luau` — типизированный реестр статов врагов:
  - тип `EnemyType = "Melee" | "Ranged"`
  - тип `EnemyStats` с полями `id, displayName, type, hp, speed, damage, color, size` + опциональные для Ranged: `attackRange, attackCooldown, projectileSpeed`
  - реестр `STATS` с двумя стартовыми типами:
    - **MeleeBasic** (Grunt): hp 20, speed 15, damage 10, красный — соответствует «контактный урон 10» из плана
    - **RangedBasic** (Slinger): hp 15, speed 10, damage 8, оранжевый, attackRange 40, cooldown 2с, projectileSpeed 30
  - API: `Get(id)`, `MustGet(id)`, `GetAllIds()`, `GetDefaultWaveMix()` (70% мили, 30% дальние)
  - `STATS` и каждая запись внутри заморожены `table.freeze` — нельзя случайно мутировать в рантайме.
- `EnemySpawner` отрефакторен:
  - больше **не** хардкодит цвет/размер/скорость/HP — всё читается из `EnemyConfig`.
  - `EnemyEntry` теперь содержит `stats`, `hp`, `groundY`, `cooldown` (готов к `CombatSystem`).
  - Спавн волны идёт по **миксу типов** (взвешенный random): по умолчанию `EnemyConfig.GetDefaultWaveMix()`. Можно перебить через `opts.mix` или зафиксировать один тип через `opts.enemyId` (для тестов / boss-волн).
  - Поведение AI теперь зависит от типа:
    - `Melee` всегда движется в упор к игроку (как раньше).
    - `Ranged` движется до `attackRange` и **останавливается**, тикая `cooldown` (выстрел = TODO для CombatSystem).
  - `groundY` теперь вычисляется на врага (`baseplate top + size.Y/2`) — готов к врагам разного размера (босс).
  - На каждом Part'е выставлены атрибуты `EnemyId, EnemyType, Damage, MaxHP, HP` — пригодятся `CombatSystem`'у в Touched/raycast обработчиках, где нет ссылки на entry.
  - Лог теперь подробный: `spawned 50 enemies for X (MeleeBasic=34, RangedBasic=16)`.

**Как работает**
- Принцип: данные ↔ поведение. `EnemyConfig` — только цифры, `EnemySpawner` — только спавн+движение, будущий `CombatSystem` — только урон/смерть/выстрелы. Никакое поведение не должно знать про конкретные id врагов; всё идёт через `stats`.
- Спавн волны:
  1. Берётся mix (default: `[{MeleeBasic, w=7}, {RangedBasic, w=3}]`).
  2. Для каждого из `count` врагов: `pickIdFromMix` (взвешенный random) → `EnemyConfig.MustGet(id)` → `makeEnemyPart(stats, pos)`.
  3. `groundY = 0.5 + stats.size.Y / 2` → корректная высота для любого размера.
  4. Ranged стартуют с полным cooldown'ом — иначе все стрелят залпом сразу при появлении.
- Движение (Heartbeat):
  1. `target = (player.X, player.Z)` (Y игнорируется — враги ходят по своему groundY).
  2. `mag = distance(target, current)`.
  3. `stopAt = stats.type == "Ranged" and stats.attackRange or 0`.
  4. Если `mag > stopAt + EPSILON`: `step = min(speed * dt, mag - stopAt)` — гарантия что Ranged не «проскочит» attackRange и не задрожит.
  5. Иначе: тикаем `cooldown`. Когда станет 0 — `CombatSystem` выпустит снаряд (TODO).
- Restart: `SpawnWave` сначала зовёт `ClearWave` → старые враги уничтожаются, спавнится свежий пул. Тип-распределение каждый раз новое.

**Где искать**
- `src/shared/EnemyConfig.luau` — реестр статов, типы, миксы.
- `src/server/EnemySpawner.luau` — спавн с `EnemyConfig`, AI с разделением по типу, атрибуты на Part'ах.
- `README.md` — секция `EnemyConfig` (таблица полей + API + список стартовых типов) и обновлённая `EnemySpawner`.

**Открыто на будущее**
- Стрельба Ranged'ов — нужен `CombatSystem`. Cooldown в `EnemySpawner` уже тикает; CombatSystem подпишется на pool и в момент `cooldown == 0` создаст снаряд (Part или beam) к `hrp.Position` со скоростью `stats.projectileSpeed`, после попадания — урон по `Humanoid.Health` игрока, перезарядит cooldown.
- Контактный урон Melee'ев (10 по плану) — тоже `CombatSystem`. Через атрибут `Damage` или `Touched` или region-query вокруг `HumanoidRootPart`.
- Урон по врагам / смерть — `CombatSystem`. На каждом Part'е есть `HP` атрибут, можно дёргать прямо там, либо вести через `EnemyEntry`.
- Скейлинг по волнам (HP ×1.1, ×1.3 ...) — `WaveManager`. Будет считать `effectiveHp = baseHp * waveMultiplier`, передавать через `opts.mix` или новый `opts.scale`.
- Больше типов — просто дописать в `STATS`: например `MeleeFast` (high speed, low hp), `MeleeTank` (low speed, high hp + size 5×5×5), `Boss` (огромный единичный). Под боса понадобится отдельный `SpawnBoss` или `enemyId="Boss"` через `opts`.

---

### Patch 6 — EnemySpawner (стартовая волна 50 врагов) _(2026-05-01)_

**Что сделано**
- Новый сервис `src/server/EnemySpawner.luau`:
  - `Init()` — поднимает Heartbeat-цикл, чистит `Workspace.Enemies` от мусора Studio reload'а, подписывается на `PlayerRemoving` для cleanup'а.
  - `SpawnWave(player, count?)` — спавнит `count` (default 50) врагов на ринге радиуса 30..60 вокруг игрока. Idempotent: перед спавном чистит прошлый пул (важно для Restart).
  - `ClearWave(player)` — удаляет всех врагов игрока и его под-папку `Workspace.Enemies.P<UserId>`.
  - `GetEnemyCount(player)` — счётчик живых.
- `init.server.luau`: на `StateChanged InGame` вызывается `EnemySpawner.SpawnWave(player)`. На `* → Lobby` (из InGame/Death/Loading) вызывается `EnemySpawner.ClearWave(player)`.

**Как работает**
- Враг = простой `Part` (как просили: «обычные part»):
  - 3×3×3, красный (`220,60,60`), Material = Plastic
  - `Anchored = true`, `CanCollide = false` → проходит сквозь игрока, не блокирует движение, не участвует в физике
  - `CanTouch = true`, `CanQuery = true` → готов к будущим Touched-событиям и raycast-автоприцелу
  - Y зафиксирован (`ENEMY_GROUND_Y = 2`) — baseplate top (Y=0.5) + half-size (1.5) = центр Part'ы 2.0, низ ровно на траве
- Все враги одного игрока живут в `Workspace.Enemies.P<UserId>` (подпапка по UserId, чтобы враги разных игроков не пересекались логически).
- AI: `RunService.Heartbeat`. Каждый фрейм для каждого пула:
  1. Берём `HumanoidRootPart` игрока, проецируем на плоскость `(X, ENEMY_GROUND_Y, Z)` — Y игнорируем, чтобы враги не "прыгали" за игроком.
  2. Для каждого врага: `dir = (target - current).Unit`, `step = min(speed * dt, distance)`. Шаг ограничен расстоянием — нет осцилляции на близких дистанциях.
  3. `part.Position = current + dir * step`. Y не меняется (он одинаковый у current и target).
- Спавн-позиции: случайный угол × радиус ∈ [30; 60], отклампленные `±195` (внутри стен Field).
- Restart-flow (Death → Loading → InGame) → `SpawnWave` сначала очищает прошлый пул, потом спавнит новый.
- Exit-flow (InGame → Lobby) → `ClearWave` уносит всех врагов; на следующем входе будет свежий пул.

**Где искать**
- `src/server/EnemySpawner.luau` — весь код врагов и AI.
- `src/server/init.server.luau` — хуки на `StateChanged InGame` и `* → Lobby`.

**Открыто на будущее**
- HP / урон / смерть врагов — нужен `CombatSystem` (когда добавим автоатаку игрока). До тех пор враги бессмертны — это видно по тому, что они подходят и проходят сквозь игрока.
- Урон по игроку от контакта (плановое 10 hp) — тоже к `CombatSystem` + Humanoid.HealthChanged.
- Разные типы врагов (мили / дальние с projectile / босс) — нужен `EnemyConfig` в `shared/`. Текущий `makeEnemyPart` примет конфиг как параметр.
- Скейлинг по волнам (HP ×1.1, ×1.3 ...), лимит 200 на карте, спавн между волнами — нужен `WaveManager`.
- `ENEMY_GROUND_Y` сейчас захардкожен под Field. На картах с другим Y baseplate'а понадобится либо передавать groundY в SpawnWave, либо вычислять из `MapLoader.GetActiveMap()`.

---

### Patch 5 — SpawnService (lobby spawn / map spawn) _(2026-05-01)_

**Что сделано**
- Новый сервис `src/server/SpawnService.luau` — единственная точка, которая трогает персонажа игрока:
  - `Init()` — отключает `Players.CharacterAutoLoads` и создаёт лобби-платформу `Workspace.LobbySpawnPad`.
  - `SpawnInLobby(player)` — телепортирует на лобби-CFrame.
  - `SpawnAt(player, cframe)` — телепортирует на произвольный CFrame (используется для входа на карту).
  - `RemoveCharacter(player)` — удаляет персонажа без респавна (на будущее).
  - `GetLobbyCFrame()` — для тестов и других сервисов.
- `MapLoader` отрефакторен: больше **не** трогает персонажа.
  - `MapLoader.Load(player, mapId?)` теперь возвращает `(ok, spawnCFrame?, err?)` — позицию спавна, а не сам спавн.
  - Из `Init` убран `CharacterAutoLoads = false` и подчистка персонажей (теперь это забота `SpawnService`).
- `init.server.luau` собран по-новому:
  - `Players.PlayerAdded` → `SpawnService.SpawnInLobby(player)` (плюс safety-loop для Studio hot-reload).
  - `Loading` → `MapLoader.Load(...)` → `SpawnService.SpawnAt(player, spawnCFrame)` → `SetState(InGame)`.
  - `Lobby` (из InGame/Death/Loading) → `MapLoader.Unload(...)` → `SpawnService.SpawnInLobby(player)`.

**Как работает**
- Лобби-зона — Neon-платформа `30×1×30` в `(0, 95, 1000)` (далеко от арены, чтобы не пересекаться с Field). Лобби-CFrame для персонажа — `(0, 100, 1000)`.
- Игрок зашёл → `PlayerAdded` → `SpawnInLobby`. Персонаж создаётся через `LoadCharacter()` и телепортируется на лобби-CFrame. Игрок физически в лобби-зоне; визуально не виден за непрозрачным фоном LobbyUI.
- Нажал **Play** → FSM `Lobby → Loading` → `MapLoader.Load("Field")` строит/возвращает существующую карту и отдаёт `SpawnPoint + (0,5,0)` → `SpawnService.SpawnAt(...)` пересоздаёт персонажа на этой точке (свежий, без HP/баффов с прошлой сессии) → `SetState(InGame)`.
- Вышел в лобби (Exit/Restart→Cancel) → FSM `* → Lobby` → `MapLoader.Unload(...)` (если игроков на карте больше нет — она уничтожается) → `SpawnService.SpawnInLobby(...)` пересоздаёт персонажа в лобби.
- На `Restart` (Death → Loading) персонаж тоже пересоздаётся, так что мёртвое тело не остаётся.

**Где искать**
- `src/server/SpawnService.luau` — весь спавн.
- `src/server/MapLoader.luau` — теперь только геометрия карты.
- `src/server/init.server.luau` — оркестрация: PlayerAdded + StateChanged + PlayerRemoving.

**Открыто на будущее**
- На `InGame → Death` (когда появится боёвка и Humanoid.Died) состоянием FSM нужно будет рулить отдельно — SpawnService к этому уже готов: `SpawnAt` с любым CFrame.
- Лобби пока минимальный (одна платформа). Если захочется 3D-лобби с превью персонажа/предметов — оно собирается отдельным builder'ом по аналогии с `maps/Field.luau`.
- Когда появится CameraController — он подпишется на `GameStateClient.StateChanged` и будет переключать угол: фронтальный портрет в лобби, top-down в InGame.

---

### Patch 4 — MapLoader + карта Field _(2026-05-01)_

**Что сделано**
- Новый сервис `src/server/MapLoader.luau`: `Load(player, mapId?)`, `Unload(player)`, `GetActiveMapId()`, `Init()`.
- Новый builder `src/server/maps/Field.luau` — карта Field в коде:
  - `400×400` бейзплейт (трава)
  - инвиз `SpawnPoint` в центре
  - 4 ForceField-стены по периметру (граница арены)
  - всё под папкой `Workspace.ActiveMap.Field`
- Хук в `src/server/init.server.luau`: подписка на `GameStateManager.StateChanged`:
  - `Lobby → Loading` → `MapLoader.Load(...)` → авто-переход в `InGame`
  - `* → Lobby` (из Loading/InGame/Death) → `MapLoader.Unload(...)`
  - `Players.PlayerRemoving` → `MapLoader.Unload(...)` (idempotent)
- `Players.CharacterAutoLoads = false` — персонаж в лобби не висит, спавнится только при входе.

**Как работает**
- При нажатии **Play** клиент шлёт `RequestStartGame({ mapId = "Field" })`. Сервер переводит игрока в `Loading`.
- На `Loading` сервер вызывает `MapLoader.Load(player, "Field")`:
  1. Если карта уже загружена и имеет другой id — текущая полностью уничтожается (`Workspace.ActiveMap` чистится). Это и есть «очистка старых объектов».
  2. Если карты нет — `require(maps.Field)()` строит Folder и кладёт под `Workspace.ActiveMap`.
  3. Старый персонаж игрока (если был) удаляется. `Player:LoadCharacter()` создаёт нового, затем `HumanoidRootPart.CFrame` ставится на `SpawnPoint + (0, 5, 0)`.
  4. Игрок добавляется в `loaded` (множество загруженных). Сервер шлёт `SetState(InGame, "map loaded")`.
- На `Lobby` сервер вызывает `MapLoader.Unload(player)`:
  1. Персонаж удаляется (в лобби его не должно быть).
  2. Игрок убирается из `loaded`.
  3. Если `loaded` опустел — карта уничтожается полностью.
- Multiplayer-friendly: refcount по игрокам — карта живёт, пока хотя бы один игрок на ней.

**Где искать**
- `src/server/MapLoader.luau` — сервис.
- `src/server/maps/Field.luau` — конструктор Field.
- `src/server/init.server.luau` — связка FSM ↔ MapLoader.

**Открыто на будущее**
- LoadingUI (визуальный экран ожидания) пока нет — переход Loading→InGame у нас сейчас почти мгновенный, но позже понадобится прогресс-индикатор (особенно когда добавится прогрев волн/спавн врагов).
- На карте пока нет камеры/инпута игрока (управление по умолчанию Roblox). CameraController + InputController — отдельный этап.
- Карты строятся в коде. Если когда-нибудь захочешь карты в Studio (.rbxm), делаем через `ServerStorage.Maps.<MapId>` и `MapLoader` подменяет загрузку — интерфейс не сломается.

---

### Patch 3 — Lobby UI _(2026-05-01)_

**Что сделано**
- Добавлены 3 файла под `src/client/ui/`:
  - `Theme.luau` — общие цвета/шрифты/радиусы (один источник для всего UI).
  - `LobbyUI.luau` — экран лобби, целиком собран в коде (без StarterGui/.rbxlx).
  - `init.luau` — `UIController`, маршрутизатор экранов по состоянию.
- `src/client/init.client.luau` теперь поднимает и `GameStateClient`, и `UIController`.
- README обновлён: раздел про UI / Lobby + структура.

**Как работает**
- `LobbyUI:Mount()` создаёт `ScreenGui` под `PlayerGui` с фоном, главной панелью и двумя overlay'ями (Map / Settings).
- Главная панель: заголовок `BULLET HEAVEN`, сабтайтл, кнопка **Play** (primary), подпись текущей карты, кнопки **Select Map** и **Settings**.
- **Map overlay**: скроллируемый список карт. На этом этапе одна карточка `Field`, FREE, выбрана по умолчанию. Выбор подсвечивается синим стрейком. Залоченные карты не выбираются (поле `unlocked`). Карты добавляются через массив `MAPS` в `LobbyUI.luau`.
- **Settings overlay**: пустая заглушка с текстом, что настройки будут позже.
- `UIController.Init(gameStateClient)` создаёт `LobbyUI`, подписывается на `gameStateClient.StateChanged` и:
  - в состоянии `Lobby` → `lobbyUi:Show()`
  - в любом другом → `lobbyUi:Hide()` (overlays при этом тоже сбрасываются)
- Кнопка **Play** вызывает `gameStateClient.RequestStartGame({ mapId = selectedMap })`. Сервер валидирует и переводит игрока в `Loading`. `StateChanged` приходит обратно — UIController прячет лобби.
- Кнопка **Settings** пока только открывает overlay-заглушку.

**Где искать**
- `src/client/ui/LobbyUI.luau` — весь UI лобби.
- `src/client/ui/Theme.luau` — стили.
- `src/client/ui/init.luau` — UIController.

**Открыто на будущее**
- LoadingUI / DeathUI / HUD пока нет — будут отдельными модулями рядом с LobbyUI.
- Реальная логика покупки карт (поле `unlocked`) пока захардкожена; позже придёт из DataService.
- Settings — наполнение (громкость, чувствительность, биндинги).

---

### Patch 2 — RemoteEvents (RequestStartGame / RequestReturnLobby / StateChanged) _(2026-05-01)_

**Что сделано**
- Единый `GameState` RemoteEvent из патча 1 разбит на три именованных:
  - `RequestStartGame` (Client→Server)
  - `RequestReturnLobby` (Client→Server)
  - `StateChanged` (Server→Client)
- В `Remotes.luau` добавлены:
  - `Remotes.Names` — каталог имён всех ремоутов (защита от опечаток).
  - `Remotes.EnsureAll()` — сервер на bootstrap создаёт все ремоуты сразу, чтобы клиент не ждал `WaitForChild`.
- `GameStateManager` теперь обрабатывает каждый запрос отдельным хендлером и валидирует **источник** перехода через whitelist'ы.
- `GameStateClient` получил два метода: `RequestStartGame(payload?)`, `RequestReturnLobby()`.

**Как работает**
- Все ремоуты живут под `ReplicatedStorage.Remotes`. Папка и сами объекты создаются автоматически — в Studio руками ничего класть не нужно.
- `RequestStartGame` принимается сервером **только** если игрок в `Lobby` (Play) или `Death` (Restart). Иначе — warn и игнор. Может принимать payload `{ mapId = "Field" }`.
- `RequestReturnLobby` принимается **только** из `InGame` (Exit во время игры) или `Death` (Exit to Lobby).
- `StateChanged` шлётся клиенту на каждом валидном переходе с аргументами `(newState, oldState, reason?, payload?)`. Также шлётся при PlayerAdded для синхронизации стартового состояния.

**Где искать**
- `src/shared/Remotes.luau` — фабрика ремоутов + `Remotes.Names`.
- `src/server/GameStateManager.luau` — хендлеры `onRequestStartGame`, `onRequestReturnLobby`.
- `src/client/GameStateClient.luau` — клиентский API.

**Открыто на будущее**
- На `Loading` пока ничего реально не загружается — переход тут синхронный. Реальная загрузка карты будет отдельным модулем (вероятно, `WaveManager` + `MapLoader`).
- Pаyload в `RequestStartGame` сейчас фильтруется только по `mapId`. Когда появятся стартовые билды/сложности — добавим поля.

---

### Patch 1 — GameStateManager (FSM, ядро) _(2026-05-01)_

**Что сделано**
- Создан Rojo-проект `stage1-gamestatemanager/` с базовой структурой `src/{shared,server,client}`.
- `src/shared/GameStates.luau` — enum состояний `Lobby / Loading / InGame / Death`, типизированный (`--!strict`, `table.freeze`).
- `src/shared/Remotes.luau` — ленивый создатель `RemoteEvent` / `RemoteFunction` под `ReplicatedStorage.Remotes`.
- `src/server/GameStateManager.luau` — конечный автомат (FSM), сервер = единственный источник истины.
- `src/server/init.server.luau` — bootstrap, поднимает `GameStateManager`.
- `src/client/GameStateClient.luau` — зеркало серверного состояния, не принимает решений сам.
- `src/client/init.client.luau` — bootstrap клиента.
- README с инструкцией проверки в Studio через Command Bar.

**Как работает**
- Граф валидных переходов:
  - `Lobby → Loading`
  - `Loading → InGame | Lobby`
  - `InGame → Death | Lobby`
  - `Death → Loading | Lobby`
  - Любой нелегальный `SetState` → warn и `false`.
- Состояние **per-player**: каждый игрок проходит свою сессию (single-player roguelite на серверном инстансе).
- Сервер выставляет состояние через `GameStateManager.SetState(player, state, reason?)`. Клиент **не имеет права** менять состояние напрямую — только через RemoteEvent (см. патч 2).
- Внутри `GameStateManager` есть мини-Signal `StateChanged`. Другие серверные модули (будущие WaveManager, EnemySpawner, XPSystem) подключатся через `GameStateManager.StateChanged:Connect(...)`.
- На `PlayerAdded` игроку выставляется `Lobby` и шлётся начальный `StateChanged`.

**Где искать**
- `src/shared/GameStates.luau`
- `src/server/GameStateManager.luau` — таблицы `TRANSITIONS`, `CAN_REQUEST_*`, мини-Signal, `Init/SetState/GetState`.
- `src/client/GameStateClient.luau`

**Открыто на будущее**
- Модуль не делает побочных эффектов перехода (не загружает карту на `Loading`, не показывает death screen на `Death`). Это сознательно: `GameStateManager` отвечает только за FSM, остальные системы сами реагируют на `StateChanged`.
- Глобального state (на всю серверную сессию) пока нет — если понадобится party/multiplayer-сессия, заведём отдельный `PartyManager`.
