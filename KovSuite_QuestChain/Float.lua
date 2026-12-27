-- KovSuite - Quest Chain: lista flotante
-- Ventanita que se puede mover, con lo que ya se puede hacer de la primera columna de una mazmorra:
-- coger misiones, completarlas y entregarlas, de lo más cercano a lo más lejano en línea recta, con las
-- de élite siempre al final.
-- Al hacer clic en una, Zygor (o la marca del mapa) lleva al sitio, y desde ahí se marca siempre sola
-- la más cercana. Si eliges otra que no lo es, se respeta hasta que termines ese paso. Se abre desde la pantalla de la mazmorra o con /kqc flotante, y
-- sigue abierta al cerrar la ventana principal y entre sesiones.

local _, ns = ...
local DB, Print = ns.DB, ns.Print

local Float = {}
ns.Float = Float

local Style = KovSuite.Style
local Block, Text = Style.Block, Style.Text
local PARCHMENT, PARCHMENT_HOVER = Style.COLORS.parchment, Style.COLORS.parchmentHover
local GREEN, BACK = Style.COLORS.green, Style.COLORS.iconBack

local WIDTH, HEAD_H, ROW_H, GAP, PAD = 270, 55, 38, 4, 8
local MAX_LIST_H = 340 -- alto máximo de la lista; con más, se desplaza con la rueda
local BAR_W = 20       -- hueco para la barra de desplazamiento

local SWITCH_MARGIN = 30 -- metros de ventaja para cambiar de destino, para que no salte entre dos iguales
local SORT_EVERY = 2    -- segundos entre reordenaciones mientras te mueves

local win, rows = nil, {}
local current = {}     -- lo que se enseña: { id, kind, text, icon, order, spots, spot, distance, near }; near: distancia a cada objetivo
local note             -- aviso del pie: las que piden más nivel, o nil
local Draw             -- definida más abajo
local target           -- a la que vas: { id, kind, place, done, spot, title, way }: objetivo al que apunta, cuántos tenía hechos y su marca
local following, manual = false, false -- si se va marcando sola la más cercana, y si la actual la elegiste tú
local StartAdvance     -- definida más abajo

---------------------------------------------------------------------
-- Distancias, con las funciones del juego
---------------------------------------------------------------------
-- Continente y posición en metros de un punto de un mapa (de 0 a 1), o nil
local function WorldPos(map, x, y)
    if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
    local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
    if not (ok and continent and pos) then return nil end
    return continent, pos.x, pos.y
end

local function PlayerPos()
    local map = ns.PlayerMap()
    if not (map and C_Map.GetPlayerMapPosition) then return nil end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
    if not (ok and pos) then return nil end -- dentro de una mazmorra no se sabe
    return WorldPos(map, pos.x, pos.y)
end

-- Sitios con coordenadas a los que hay que ir por esa tarea, cada uno con su nombre
local function SpotsFor(item)
    local spots = {}
    local function AddSources(sources)
        for _, source in ipairs(sources) do
            if ns.CanMark(source.spot) then
                source.spot.name = source.from and source.from.name or source.name
                spots[#spots + 1] = source.spot
            end
        end
    end
    if item.kind == "take" then AddSources(ns.Starters(item.id)) return spots end
    if item.kind == "turnin" then AddSources(ns.Finishers(item.id)) return spots end

    -- sin objetivos en el diario, solo hay que hablar o llevar algo
    if #ns.ObjectiveList(item.id) == 0 and #ns.WorkPlaces(item.id) == 0 then
        AddSources(ns.Finishers(item.id))
        return spots
    end
    -- solo lo que falta: ni objetivos ya hechos ni quien la recoge, aunque se quede sin sitio al que ir
    for _, place in ipairs(ns.PlacesLeft(item.id)) do
        for _, spot in ipairs(place.spots) do spots[#spots + 1] = spot end
    end
    return spots
end

-- Elige el sitio más cercano de cada una y las ordena de cerca a lejos: primero todas las normales y al
-- final las de élite. En cada grupo, las de otro continente o sin coordenadas van las últimas, en el
-- orden de la primera columna. Si no se sabe dónde estás, solo se separan las de élite.
local function SortByDistance()
    local continent, px, py = PlayerPos()
    for _, item in ipairs(current) do
        if continent or not item.spot then item.spot, item.distance = item.spots[1], nil end
        if continent then
            local best
            item.near = {}
            for _, spot in ipairs(item.spots) do
                if spot.continent == nil then
                    local c, x, y = WorldPos(spot.map, spot.x / 100, spot.y / 100)
                    spot.continent, spot.wx, spot.wy = c or false, x, y
                end
                if spot.continent == continent then
                    local d = (spot.wx - px) ^ 2 + (spot.wy - py) ^ 2
                    if not best or d < best then best, item.spot = d, spot end
                    local place = spot.place or 0
                    local meters = math.sqrt(d)
                    if meters < (item.near[place] or math.huge) then item.near[place] = meters end
                end
            end
            item.distance = best and math.sqrt(best)
        end
    end
    table.sort(current, function(a, b)
        if a.elite ~= b.elite then return not a.elite end
        local da, db = a.distance or math.huge, b.distance or math.huge
        if da ~= db then return da < db end
        return a.order < b.order
    end)
end

local function DistanceText(distance)
    if not distance then return "" end
    if distance >= 1000 then return (("%.1f km"):format(distance / 1000):gsub("%.", ",")) end
    return ("%d m"):format(math.floor(distance / 10 + 0.5) * 10)
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
local function Place()
    local pos = DB().floatPos
    win:ClearAllPoints()
    if type(pos) == "table" and pos[1] and pos[2] then
        win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    else
        win:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -220)
    end
end

local function DoneCount(id)
    local n = 0
    for _, objective in ipairs(ns.ObjectiveList(id)) do
        if objective.part >= 1 then n = n + 1 end
    end
    return n
end

-- auto: la marca el addon, no un clic
local function GoTo(item, auto)
    if not item.spot then
        Print("no constan las coordenadas de «" .. ns.Title(item.id) .. "». " .. item.text)
        return
    end
    target = { id = item.id, kind = item.kind, place = item.spot.place or 0, done = DoneCount(item.id), spot = item.spot,
               title = ns.Title(item.id) .. (item.spot.name and ": " .. item.spot.name or "") }
    following, manual = true, not auto and item ~= current[1]
    DB().floatFollow = true
    target.way = ns.MarkSpot(target.spot, target.title, auto)
    Draw() -- sin reordenar, para que no se mueva bajo el cursor
end

-- Cambia de destino si hay otra acción más cercana (otra misión u otro objetivo de la misma) o si la que
-- seguías ya no está pendiente. Si la elegiste tú, solo se mueve entre los objetivos de esa misión.
local advancing = false -- hay un paso recién terminado a la espera de recalcular (ver Advance)
local followFrom = 0    -- al entrar en el juego se espera a que el diario esté cargado

-- Ni en vuelo, ni muerto (Zygor lleva al cuerpo), ni mientras se carga el diario
local function CanFollow()
    return following and not advancing and GetTime() >= followFrom
        and not (UnitOnTaxi and UnitOnTaxi("player")) and not UnitIsDeadOrGhost("player")
end

-- Zygor puede quitar la marca por su cuenta: si la que seguías continúa pendiente, se vuelve a poner
local function KeepMark()
    if not (target and target.spot and CanFollow() and ns.MarkLost(target.way, target.spot)) then return end
    for _, item in ipairs(current) do
        if item.id == target.id and item.kind == target.kind then
            target.way = ns.MarkSpot(target.spot, target.title, true)
            return
        end
    end
end

local function Follow()
    if not CanFollow() then return end
    local now, best
    for _, item in ipairs(current) do
        if target and item.id == target.id and item.kind == target.kind then now = item end
        if not best and item.spot then best = item end
    end
    local chosen = manual and now ~= nil and now.spot ~= nil -- si ya no consta adónde ir, a por la más cercana
    if chosen then best = now end
    if not (best and best.spot) then return end
    if now then
        if best == now and (best.spot.place or 0) == target.place then return end
        if now.elite and not best.elite then
            if best.near then GoTo(best, true) end -- una normal tiene prioridad, esté donde esté
            return
        end
        if not best.distance then return end -- no se sabe dónde estás o está en otro continente
        local distance = now.near and now.near[target.place] or math.huge
        if best.distance + SWITCH_MARGIN >= distance then return end
    end
    GoTo(best, true)
    manual = chosen
end

local CLICK_TEXT = { take = "Clic para ir a quien la da", work = "Clic para ir al sitio más cercano", turnin = "Clic para ir a entregarla" }

-- Del rojo al verde, pasando por el ámbar, según lo que lleves del objetivo.
-- Tonos oscuros para el pergamino y claros para la ventana de ayuda.
local ON_PARCHMENT = { { 0.68, 0.08, 0.04 }, { 0.62, 0.38, 0 }, { 0.08, 0.42, 0.10 } }
local ON_DARK = { { 1, 0.30, 0.25 }, { 1, 0.80, 0.20 }, { 0.35, 0.95, 0.35 } }

local function ColorObjective(objective, colors)
    local from, to, t = colors[1], colors[2], objective.part * 2
    if t > 1 then from, to, t = colors[2], colors[3], t - 1 end
    local c = {}
    for i = 1, 3 do c[i] = math.floor((from[i] + (to[i] - from[i]) * t) * 255 + 0.5) end
    return ("|cff%02x%02x%02x%s|r"):format(c[1], c[2], c[3], objective.text)
end

-- Lo que va bajo el título: en las de completar, todos los objetivos, uno por línea
local function DetailText(item, colors)
    local objectives = item.kind == "work" and ns.ObjectiveList(item.id) or {}
    if #objectives == 0 then return item.text end
    local parts = {}
    for i, objective in ipairs(objectives) do parts[i] = ColorObjective(objective, colors) end
    return table.concat(parts, "\n")
end

local function ShowTooltip(owner, item)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(ns.Title(item.id))
    if item.elite then GameTooltip:AddLine("Misión de élite: mejor en grupo.", 1, 0.35, 0.25) end
    GameTooltip:AddLine(DetailText(item, ON_DARK), 1, 1, 1, true)
    local spot = item.spot
    if spot then
        local zone = spot.zone or ns.MapName(spot.map)
        GameTooltip:AddLine((spot.name and spot.name .. ", " or "") .. ("%s (%.1f, %.1f)"):format(zone or "zona desconocida", spot.x, spot.y), 1, 0.82, 0, true)
    end
    GameTooltip:AddLine(spot and CLICK_TEXT[item.kind] or "No constan coordenadas", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function GetRow(i)
    if rows[i] then return rows[i] end
    local b = CreateFrame("Button", nil, win.List)
    b.Fill = Block(b, "BACKGROUND", PARCHMENT[1], PARCHMENT[2], PARCHMENT[3])
    b.Fill:SetAllPoints()
    b.Side = Block(b, "BORDER", 1, 1, 1)
    b.Side:SetPoint("TOPLEFT")
    b.Side:SetPoint("BOTTOMLEFT")
    b.Side:SetWidth(24)
    b.Icon = b:CreateTexture(nil, "ARTWORK")
    b.Icon:SetSize(18, 18)
    b.Icon:SetPoint("CENTER", b.Side)
    b.Title = Text(b, "GameFontNormal", nil, Style.COLORS.ink, 1)
    b.Title:SetPoint("TOPLEFT", 30, -5)
    b.Sub = Text(b, "GameFontHighlightSmall", nil, Style.COLORS.inkSoft, 1)
    b.Sub:SetPoint("TOPLEFT", 30, -21)
    b.Distance = Text(b, "GameFontHighlightSmall", nil, Style.COLORS.inkSoft, 1)
    b.Distance:SetPoint("TOPRIGHT", -6, -6)
    b.Elite = Text(b, "GameFontHighlightSmall", nil, Style.COLORS.red, 1)
    b.Elite:SetPoint("TOPRIGHT", -6, -21)
    b.Elite:SetText("ÉLITE")
    b:SetScript("OnClick", function(self) GoTo(self.item) end)
    b:SetScript("OnEnter", function(self)
        self.Fill:SetVertexColor(PARCHMENT_HOVER[1], PARCHMENT_HOVER[2], PARCHMENT_HOVER[3])
        ShowTooltip(self, self.item)
    end)
    b:SetScript("OnLeave", function(self)
        self.Fill:SetVertexColor(PARCHMENT[1], PARCHMENT[2], PARCHMENT[3])
        GameTooltip:Hide()
    end)
    rows[i] = b
    return b
end

local function Create()
    if win then return end
    -- sin UISpecialFrames: Escape no la cierra
    win = CreateFrame("Frame", "KovSuiteQuestChainFloatFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetSize(WIDTH, 100)
    win:SetFrameStrata("MEDIUM")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        -- por la esquina de arriba, para que al cambiar de alto no se mueva
        DB().floatPos = { self:GetLeft(), self:GetTop() }
        Place()
    end)
    Style.Wood(win)
    win.Name = Text(win, "GameFontNormal", WIDTH - 44, nil, 1)
    win.Name:SetPoint("TOPLEFT", 11, -9)
    win.Count = Text(win, "GameFontHighlightSmall", WIDTH - 22, nil, 2)
    win.Count:SetPoint("TOPLEFT", 11, -25)
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -1, -1)
    close:SetScript("OnClick", function() Float.Hide() end)
    win.Scroll, win.List = Style.Scroll(win, WIDTH - 2 * PAD)
    win.Scroll:SetPoint("TOPLEFT", PAD, -HEAD_H)
    win.Empty = Text(win, "GameFontHighlightSmall", WIDTH - 24)
    win.Empty:SetPoint("TOPLEFT", 11, -HEAD_H - 2)
    win.Note = Text(win, "GameFontHighlightSmall", WIDTH - 24)
    local elapsed = 0
    win:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + dt
        if elapsed < SORT_EVERY then return end
        elapsed = 0
        if #current == 0 then return end
        KeepMark()
        -- con el ratón encima no se reordena: podrías pulsar otra sin querer
        if self:IsMouseOver() then return end
        SortByDistance()
        Draw()
        Follow()
    end)
    Place()
end

-- Ajusta el alto de la ventana: used es lo que ocupa el contenido, con el aviso de nivel debajo
local function SetContentHeight(used)
    win.Note:SetShown(note ~= nil)
    if note then
        win.Note:SetText(note)
        win.Note:ClearAllPoints()
        win.Note:SetPoint("TOPLEFT", 11, -used - 7)
        used = used + 7 + win.Note:GetStringHeight()
    end
    win:SetHeight(used + PAD)
end

local function ShowMessage(text)
    current = {}
    for _, b in ipairs(rows) do b:Hide() end
    win.Scroll:Hide()
    win.Empty:SetText(text)
    win.Empty:Show()
    SetContentHeight(HEAD_H + 2 + win.Empty:GetStringHeight())
end

-- Las que faltan y piden más nivel del que tienes, ellas o algún paso de su cadena. No van en la
-- lista, porque aún no se pueden coger; se avisa al pie, primero las que antes podrás coger.
local MAX_NAMES = 4

local function LevelNote(id)
    local level, plan, low = UnitLevel("player") or 0, ns.Prepare(id), {}
    for _, items in ipairs({ plan.accept, plan.outside, plan.inside }) do
        for _, item in ipairs(items) do
            if item.state == "blocked" or item.state == "available" then
                local need = ns.Field(item.entry.id, "requiredLevel") or 0
                for _, step in ipairs(item.before) do
                    need = math.max(need, ns.Field(step.id, "requiredLevel") or 0)
                end
                if need > level then low[#low + 1] = { id = item.entry.id, need = need, order = #low } end
            end
        end
    end
    if #low == 0 then return nil end
    table.sort(low, function(a, b)
        if a.need ~= b.need then return a.need < b.need end
        return a.order < b.order
    end)
    local text = (#low == 1 and "Te falta nivel para 1 misión (tienes %d):"
        or "Te falta nivel para " .. #low .. " misiones (tienes %d):"):format(level)
    for i, item in ipairs(low) do
        if i > MAX_NAMES then
            text = text .. ("\n… y %d más"):format(#low - MAX_NAMES)
            break
        end
        text = text .. ("\nNivel %d: %s"):format(item.need, ns.Title(item.id))
    end
    return "|cffff9933" .. text .. "|r"
end

local DONE = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t "

local function EmptyText(id)
    if ns.relatedState == "working" then return "Buscando misiones…" end
    local progress, plan = ns.DungeonProgress(id), ns.Prepare(id)
    if progress.complete then return DONE .. "|cff6fe06fHas completado todas las misiones de esta mazmorra.|r" end
    if progress.none then return "No constan misiones para tu personaje." end
    local pending = plan.pending + #plan.outside
    if pending > 0 then
        return ("Ahora mismo no puedes avanzar con ninguna. %s"):format(pending == 1 and "Te falta 1, que aún espera a otra misión o a un requisito."
            or ("Te faltan %d, que aún esperan a otras misiones o a un requisito."):format(pending))
    end
    -- llevas todas las que se cogen fuera, y sus cadenas están hechas; se avisa de lo que quede aparte
    local text = DONE .. "|cff6fe06fYa has conseguido todas las misiones de esta mazmorra. ¡Puedes entrar!|r"
    local function Note(n, one, many)
        if n > 0 then text = text .. "\n" .. (n == 1 and one or many:format(n)) end
    end
    Note(#plan.inside, "Queda 1 que se consigue dentro.", "Quedan %d que se consiguen dentro.")
    Note(#plan.unsure, "Hay 1 sin datos suficientes.", "Hay %d sin datos suficientes.")
    return text
end

---------------------------------------------------------------------
-- Contenido
---------------------------------------------------------------------
function Float.Refresh()
    if not (win and win:IsShown()) then return end
    win.Name:SetText("Antes de entrar")
    win.Count:SetText("")
    note = nil
    if ns.error or not ns.ready then
        ShowMessage(ns.error or ("Preparando la lista de misiones… %d %%"):format(ns.progress * 100))
        return
    end
    ns.StartRelated() -- algunas son de otras zonas; al encontrarlas se vuelve a pintar
    local id = DB().floatDungeon
    local dungeon = ns.Dungeon(id)
    if not dungeon then
        ShowMessage(ns.dungeonError or "Elige una mazmorra en la ventana principal y pulsa «Lista flotante».")
        return
    end
    ns.ClearCache()
    local list, waiting = ns.View.Doable(id)
    note = LevelNote(id)
    local n, completed = { take = 0, work = 0, turnin = 0 }, false
    for i, item in ipairs(list) do
        item.order, item.spots = i, SpotsFor(item)
        n[item.kind] = n[item.kind] + 1
        -- de la que estabas haciendo has terminado un objetivo o ya está para entregar: lo que
        -- queda puede estar lejos, así que toca volver a elegir lo más cercano
        if target and target.kind == "work" and target.id == item.id then
            local done = DoneCount(item.id)
            if item.kind == "turnin" or done > target.done then completed = true end
            target.done = math.min(target.done, done) -- por si pierdes algo que ya tenías
        end
    end
    win.Name:SetText(dungeon.name)
    local parts = {}
    for _, info in ipairs({ { "take", "coger" }, { "work", "completar" }, { "turnin", "entregar" } }) do
        if n[info[1]] > 0 then parts[#parts + 1] = info[2] .. " " .. n[info[1]] end
    end
    local later = "|cffff9933No disponibles por ahora: " .. waiting .. "|r"
    win.Count:SetText("Puedes: " .. table.concat(parts, ", ") .. "\n" .. later)
    if #list == 0 then
        win.Count:SetText(waiting > 0 and later or "")
        ShowMessage(EmptyText(id))
        return
    end
    current = list
    SortByDistance()
    Draw()
    if completed then StartAdvance() else Follow() end
end

Draw = function()
    local list = current
    win.Empty:Hide()
    win.Scroll:Show()
    for i, item in ipairs(list) do
        local b = GetRow(i)
        b.item = item
        b.Icon:SetTexture(item.icon)
        b.Elite:SetShown(item.elite)
        b.Distance:SetText(DistanceText(item.distance))
        b.Title:SetText(ns.Title(item.id))
        if b.Sub.SetMaxLines then b.Sub:SetMaxLines(item.kind == "work" and 0 or 1) end -- 0: sin límite
        b.Sub:SetText(DetailText(item, ON_PARCHMENT))
        local side = target and item.id == target.id and item.kind == target.kind and GREEN or BACK -- en verde, a la que vas
        b.Side:SetVertexColor(side[1], side[2], side[3], 1)
        b:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide() end
    -- cada fila es tan alta como sus objetivos; devuelve el alto de todas
    local function Layout(width)
        local y = 0
        for i = 1, #list do
            local b = rows[i]
            b.Title:SetWidth(width - 42 - b.Distance:GetStringWidth())
            b.Sub:SetWidth(width - 36 - (list[i].elite and b.Elite:GetStringWidth() + 6 or 0))
            local height = math.max(ROW_H, 21 + b.Sub:GetStringHeight() + 6)
            b:SetSize(width, height)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 0, -y)
            y = y + height + GAP
        end
        return y - GAP
    end
    local width = WIDTH - 2 * PAD
    local total = Layout(width)
    if total > MAX_LIST_H then -- no cabe: se estrecha para dejar sitio a la barra
        width = width - BAR_W
        total = Layout(width)
    else
        win.Scroll:SetVerticalScroll(0)
    end
    local shown = math.min(total, MAX_LIST_H)
    win.List:SetSize(width, total)
    win.Scroll:SetSize(width, shown)
    SetContentHeight(HEAD_H + shown)
end

local pending = false
local ScheduleRefresh
ScheduleRefresh = function()
    if pending or not (win and win:IsShown()) then return end
    pending = true
    C_Timer.After(0.5, function()
        pending = false
        if win:IsMouseOver() then ScheduleRefresh() return end -- espera a que quites el ratón
        Float.Refresh()
    end)
end

function Float.IsShown(id) return DB().float == true and DB().floatDungeon == id end

function Float.Show(id)
    if DB().floatDungeon ~= id then target, following, DB().floatFollow = nil, false, false end
    DB().float, DB().floatDungeon = true, id
    Create()
    win:Show()
    ns.Start()
    Float.Refresh()
    ns.View.UpdateFloatButton()
end

function Float.Hide()
    DB().float = false
    target, following, DB().floatFollow = nil, false, false
    if win then win:Hide() end
    ns.View.UpdateFloatButton()
end

-- Desde la pantalla de una mazmorra: la pone en la lista o, si ya estaba, la cierra
function Float.Toggle(id)
    if Float.IsShown(id) then Float.Hide() else Float.Show(id) end
end

-- /kqc flotante: con la última mazmorra que tuvo
function Float.Command()
    if DB().float then Float.Hide() else Float.Show(DB().floatDungeon or DB().dungeon) end
end

function Float.ResetPosition()
    DB().floatPos = nil
    if win then Place() end
end

---------------------------------------------------------------------
-- Sonido al coger una de la lista
---------------------------------------------------------------------
-- El ping del minimapa; si no suena, el aviso de un susurro
local PING, FALLBACK = 3175, 3081
local playing

local function PlayPing()
    if playing and StopSound then pcall(StopSound, playing) end -- que no se pisen si coges varias seguidas
    local ok, will, handle = pcall(PlaySound, PING)
    if not (ok and will) then ok, will, handle = pcall(PlaySound, FALLBACK) end
    playing = ok and will and handle or nil
end

-- /kqc sonido: al activarlo suena, para oír cómo es
function Float.ToggleSound()
    DB().floatSound = not DB().floatSound
    if DB().floatSound then PlayPing() end
    Print(DB().floatSound and "sonido de la lista flotante activado." or "sonido de la lista flotante desactivado. /kqc sonido lo recupera.")
end

---------------------------------------------------------------------
-- Al terminar un paso, a por el siguiente
---------------------------------------------------------------------
local ADVANCE_DELAY = 1 -- da tiempo a que el diario se actualice, y junta varias seguidas
local finished = {} -- finished: misión -> paso recién hecho, por si el diario tarda

-- Marca la más cercana de las que quedan con coordenadas
local function Advance()
    local just = finished
    finished, target = {}, nil
    local ok, err = pcall(Float.Refresh)
    advancing = false -- aunque falle: si no, dejaría de seguir para siempre
    if not ok then geterrorhandler()(err) return end
    if not (win and win:IsShown()) then return end
    for _, item in ipairs(current) do
        if item.spot and just[item.id] ~= item.kind then GoTo(item, true) return end
    end
end

StartAdvance = function()
    if advancing then return end
    advancing = true
    C_Timer.After(ADVANCE_DELAY, Advance)
end

local function InList(id)
    for _, item in ipairs(current) do
        if item.id == id then return true end
    end
    return false
end

-- ¿Es de las que hay que coger fuera para esta mazmorra? Al entregar una, la siguiente de la cadena
-- se puede coger antes de que la lista se vuelva a pintar.
local function IsWanted(id)
    if InList(id) then return true end
    ns.ClearCache()
    local plan = ns.Prepare(DB().floatDungeon)
    for _, items in ipairs({ plan.before, plan.accept, plan.outside, plan.carried }) do
        for _, item in ipairs(items) do
            if item.entry.id == id then return true end
        end
    end
    return false
end

-- Según el cliente, el ID va en el primer dato o en el segundo
local function OnAccepted(a, b)
    local id = b or a
    if not IsWanted(id) then return end
    if DB().floatSound then PlayPing() end
    finished[id] = "take"
    StartAdvance()
end

local function OnTurnedIn(id)
    if not InList(id) then return end
    finished[id] = "turnin"
    StartAdvance()
end

---------------------------------------------------------------------
-- Avisos y eventos
---------------------------------------------------------------------
for _, name in ipairs({ "OnIndexProgress", "OnRelatedReady" }) do
    local previous = ns[name]
    ns[name] = function()
        if previous then previous() end
        Float.Refresh()
    end
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
                     "PLAYER_LEVEL_UP", "UPDATE_FACTION", "SKILL_LINES_CHANGED", "QUEST_DATA_LOAD_RESULT",
                     "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then followFrom = GetTime() + 5 end -- tras cada pantalla de carga
    if event == "PLAYER_LOGIN" then
        if DB().float then
            -- Zygor recupera el destino que tenía, quizá ya hecho: si lo llevaba la lista, sigue con lo más cercano
            following, followFrom = DB().floatFollow == true, GetTime() + 5
            Float.Show(DB().floatDungeon)
        end
    elseif ns.ready then
        if win and win:IsShown() then
            if event == "QUEST_ACCEPTED" then OnAccepted(a, b)
            elseif event == "QUEST_TURNED_IN" then OnTurnedIn(a) end
        end
        ScheduleRefresh()
    end
end)
