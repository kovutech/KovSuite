-- KovSuite - Quest Chain: lista flotante
-- Ventanita que se puede mover, con la ruta de una mazmorra paso a paso: lo que hay que hacer fuera,
-- la entrada, lo de dentro y lo que se entrega al salir. El orden lo calcula Route.lua para andar lo
-- menos posible y la flecha (Arrow.lua) lleva siempre al primer paso. Las de élite van donde toque,
-- marcadas en rojo. Si haces clic en otro paso, se va antes a ese y se recalcula el resto.
-- Tiene tres vistas (floatView, se elige en Options.lua): "classic", con todo el texto; "path", con la cadena
-- de cada misión en cuadros, y "goal", con una tarjeta por cada misión de la mazmorra.
-- Se abre desde la pantalla de la mazmorra o con /kqc flotante, y sigue abierta al cerrar la ventana
-- principal y entre sesiones.

local _, ns = ...
local DB, Print = ns.DB, ns.Print
local Route, Arrow, Travel, Group = ns.Route, ns.Arrow, ns.Travel, ns.Group

local Float = {}
ns.Float = Float

local Style = KovSuite.Style
local Block, Text = Style.Block, Style.Text
local PARCHMENT, PARCHMENT_HOVER, PARCHMENT_LATER = Style.COLORS.parchment, Style.COLORS.parchmentHover, { 0.86, 0.78, 0.60 }
local GREEN, RED, BACK = Style.COLORS.green, Style.COLORS.red, Style.COLORS.iconBack
local BLUE = { 0.13, 0.36, 0.50 }
local VIOLET = { 0.36, 0.22, 0.48 }
-- Para qué sirve cada misión (ns.Chain), en las vistas "path" y "goal"
local KINDS = {
    lead = { "Previa", VIOLET }, inside = { "Mazmorra", Style.COLORS.blue },
    outside = { "Se hace fuera", Style.COLORS.blue }, follow = { "Continúa", Style.COLORS.brown },
}

local WIDTH, HEAD_H, GAP, PAD = 290, 116, 4, 8
local MAX_LIST_H = 420 -- alto máximo de la lista, si no se elige otro; con más, se desplaza con la rueda
local MIN_LIST_H = 90
local BAR_W = 20       -- hueco para la barra de desplazamiento
local SIDE = 24        -- franja del número

local TICK = 0.1       -- segundos entre comprobaciones de los metros
local MARK_EVERY = 2   -- y entre comprobaciones de la marca de Zygor
local RETHINK_EVERY, RETHINK_MOVED = 3, 60 -- cada cuánto se repasa el orden, si te has movido esos metros
local PLAN_EVERY, PLAN_MOVED = 3, 80 -- cada cuánto se repasa cómo llegar, si te has movido esos metros
local AT_DOCK = 80     -- metros del muelle a los que se entiende que esperas el barco
local MARK_MARGIN = 30 -- metros de ventaja para cambiar la marca a otro sitio del mismo paso

local win
local rows, heads = {}, {} -- piezas de la lista, que se reutilizan
local data             -- lo que devuelve Route.Build
local steps = {}       -- lo que se enseña, en orden: { key, tasks, title, sub, detail, elite, section, spots, points }
local shown = {}       -- filas que se ven: { step, head (título encima), goal (misión de la mazmorra, si es una tarjeta) }
local order = {}       -- claves de los pasos en el orden que se sigue
local chosen           -- clave del paso que has elegido tú, o nil
local note             -- aviso del pie: las que piden más nivel, o nil
local solvedAt         -- dónde estabas al calcular la ruta: { continente, x, y }
local plan, planKey, plannedAt -- cómo llegar al paso actual (Travel.Plan), de qué paso es y dónde estabas
local riding           -- barco, zepelín o tranvía que estás esperando o en el que vas: { leg, dock, limit }
local way, wayKey, waySpot -- marca de Zygor, de qué paso es y su sitio
local quietUntil = 0   -- al entrar en el juego se espera a que el diario esté cargado

---------------------------------------------------------------------
-- Textos de cada paso
---------------------------------------------------------------------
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

-- Hay cadenas con varias misiones que se llaman igual: " (2.ª parte)" en las que siguen a otra con su nombre
local function Part(id)
    local title, part = ns.Title(id), 1
    for _, step in ipairs(ns.Path(id)) do
        if step.id ~= id and ns.Title(step.id) == title then part = part + 1 end
    end
    return part > 1 and (" (%d.ª parte)"):format(part) or ""
end

local function Quoted(id) return "«" .. ns.Title(id) .. "»" .. Part(id) end

-- Todos los objetivos de una misión del diario, uno por línea
local function AllObjectives(id, colors)
    local parts = {}
    for i, objective in ipairs(ns.ObjectiveList(id)) do parts[i] = ColorObjective(objective, colors) end
    return #parts > 0 and table.concat(parts, "\n") or nil
end

-- Los pasos de las misiones que no se explican solas (HowTo.lua), para el paso actual
local function HowToText(id)
    local lines = {}
    for i, step in ipairs(ns.HowTo(id) or {}) do
        lines[i] = (step.done and "|cff146b1a" or "") .. i .. ". " .. step.text .. (step.done and " (hecho)|r" or "")
    end
    return #lines > 0 and "Cómo se hace:\n" .. table.concat(lines, "\n") or nil
end

local function AddHowTo(id)
    local steps = ns.HowTo(id)
    if not steps then return end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Cómo se hace", 1, 0.84, 0.42)
    for i, step in ipairs(steps) do
        local r, g, b = 1, 1, 1
        if step.done then r, g, b = 0.66, 1, 0.54 end
        GameTooltip:AddLine(i .. ". " .. step.text .. (step.done and " (hecho)" or ""), r, g, b, true)
    end
end

-- Si los pasos tocan en este: al completar la misión o, si no tiene objetivos, al entregarla
local function WantsHowTo(task)
    return task.quest and (task.kind == "work" or task.kind == "turnin" and ns.HowToAtTurnIn(task.quest))
end

local function WhoTitle(who)
    if not who then return "No consta con quién" end
    if who.uses then return "Usa " .. who.uses end
    if who.kind == "npc" then return "Habla con " .. who.name end
    if who.kind == "item" then
        return who.from and who.from.kind == "npc" and "Mata a " .. who.from.name or "Consigue " .. who.name
    end
    return "Busca: " .. who.name
end

-- Título, texto corto (o nil) y texto del paso actual, con todos los objetivos
local function Describe(step)
    local task = step.tasks[1]
    if task.kind == "enter" then
        local text = #data.before > 0 and "Cuando termines lo de antes."
            or data.waiting > 0 and "Ya llevas todo lo que puedes coger por ahora." or "Ya llevas todo lo que se coge fuera."
        return "Entra en " .. data.name, nil, text
    elseif task.kind == "work" then
        local place, title, short = task.place, nil, nil
        if not place or not place.name or place.name == "" then title = "Completa " .. Quoted(task.quest)
        elseif place.kind == "item" then
            title = place.mob and "Mata a " .. place.mob or "Consigue " .. place.name
            short = place.mob and "Consigue " .. place.name or nil
        elseif place.kind == "kill" then title = "Mata a " .. place.name
        elseif place.kind == "talk" then title = "Habla con " .. place.name
        elseif place.kind == "event" then
            -- el nombre de los datos puede estar en inglés; el diario lo da en el idioma del juego
            title = task.live and task.live.text ~= "" and task.live.text or "Completa " .. Quoted(task.quest)
        elseif place.kind == "object" then title = "Busca: " .. place.name
        else title = place.name end
        local live = task.live and ColorObjective(task.live, ON_PARCHMENT)
        local detail = AllObjectives(task.quest, ON_PARCHMENT) or short or ns.Objectives(task.quest)[1]
        local state = ns.State(task.quest)
        if state ~= "ready" and state ~= "active" then
            -- sin llevar la misión, matar al enemigo o buscar el objeto no cuenta
            step.missing = true
            local missing = "Para " .. Quoted(task.quest) .. ", que aún no has cogido. Sin llevarla no cuenta."
            return title, (short and short .. "\n" or "") .. missing, missing .. (detail and "\n" .. detail or "")
        end
        return title, live or short, "Para " .. Quoted(task.quest) .. "." .. (detail and "\n" .. detail or "")
    end
    -- una sola acción: coger o entregar una misión
    local who = task.who
    local verb = task.kind == "turnin" and "Entrega " or who and who.kind == "item" and "Empieza " or "Coge "
    local where = WhoTitle(who) .. "."
    if who and who.uses then where = where .. " Aparece " .. who.name .. ", donde estés." end
    return verb .. Quoted(task.quest), where, where
end

-- Nivel de la misión, o nil si no consta (las que se adaptan a tu nivel)
local function QuestLevel(id)
    local entry = id and ns.Entry(id)
    local level = entry and entry.level or 0
    if id and level <= 0 and C_QuestLog.GetQuestDifficultyLevel then
        local ok, value = pcall(C_QuestLog.GetQuestDifficultyLevel, id)
        level = ok and type(value) == "number" and value or 0
    end
    return level > 0 and level or nil
end

-- Con el color de dificultad del diario del juego
local function LevelColor(level)
    local c = GetQuestDifficultyColor and GetQuestDifficultyColor(level)
    if type(c) == "table" and c.r then return c.r, c.g, c.b end
    return 1, 1, 1
end

-- Lo que se puede hacer tanto dentro como fuera: la etiqueta, la explicación y los sitios de fuera
local function MarkEither(step)
    local spots, count = {}, 0
    for _, task in ipairs(step.tasks) do
        if task.either then
            count = count + 1
            for _, spot in ipairs(task.place and task.place.outer or {}) do spots[#spots + 1] = spot end
        end
    end
    if count == 0 then return end
    local all = count == #step.tasks
    step.either = all and "Dentro o fuera" or "Parte, dentro o fuera"
    if step.tasks[1].section ~= "inside" and step.tasks[1].section ~= "again" then
        local quest = step.tasks[1].quest
        if step.tasks[1].section == "before" and ns.WorkIn(quest, data.id) == "outside" then
            step.eitherText = "Hazla antes de entrar: abre otra de dentro, y así no tienes que entrar dos veces."
            return
        end
        step.eitherText = (all and "También se puede hacer dentro de " or "Una parte también se puede hacer dentro de ") .. data.name .. "."
        return
    end
    -- la zona de fuera con más sitios
    local zones, best, others = {}, nil, false
    for _, spot in ipairs(spots) do
        local zone = spot.zone or ns.MapName(spot.map)
        if zone then
            zones[zone] = (zones[zone] or 0) + 1
            if not best or zones[zone] > zones[best] then best = zone end
        end
    end
    for zone in pairs(zones) do others = others or zone ~= best end
    step.outer = #spots > 0 and spots or nil
    local where = "fuera" .. (best and ", en " .. best .. (others and " y otras zonas" or "") or "")
    if data.within then
        step.eitherText = (all and "Si no la terminas aquí, también se puede hacer " or "Una parte también se puede hacer ") .. where .. "."
    else
        step.eitherText = (all and "Si quieres, puedes ir haciéndola " or "Si quieres, puedes ir adelantando una parte ")
            .. where .. ", pero dentro de la mazmorra también se consigue."
    end
    step.sub = (step.sub and step.sub .. "\n" or "") .. step.eitherText -- que se vea aunque no sea el paso actual
end

-- Las que no son de la mazmorra y solo están para poder coger una que sí lo es: que se vea por qué salen
local function MarkLead(step)
    local quest = step.tasks[1].quest
    local lead = quest and ns.LeadsTo(data.id)[quest]
    if not lead then return end
    step.lead = "Previa"
    step.leadText = ("No es de la mazmorra, pero lleva a %s%s, de %s."):format(Quoted(lead.id),
        lead.count > 1 and (" y %d más"):format(lead.count - 1) or "", data.name)
end

local function Joined(text, more)
    if not more then return text or "" end
    return (text and text ~= "" and text .. "\n" or "") .. more
end

-- Cada paso es una acción: coger una misión, completar todos sus objetivos o entregarla.
-- Los objetivos de una misión van en un solo paso, en el sitio del primero que toca; la flecha lleva a ese y, al
-- terminarlo, al siguiente. Si unos son fuera y otros dentro, sale en las dos partes con el mismo número.
local function BuildSteps(list)
    steps = {}
    local works = {}
    for _, task in ipairs(list) do
        local key = task.kind == "work" and task.quest .. ":" .. tostring(task.section)
        local known = key and works[key]
        if known then
            known.tasks[#known.tasks + 1] = task
            known.elite = known.elite or task.elite
        else
            local step = { key = task.key, tasks = { task }, elite = task.elite,
                           section = task.section, spots = task.spots, points = task.points }
            steps[#steps + 1] = step
            if key then works[key] = step end
        end
    end
    for _, step in ipairs(steps) do
        step.title, step.sub, step.detail = Describe(step)
        step.level = QuestLevel(step.tasks[1].quest)
        if #step.tasks > 1 then -- varios objetivos: el título es la misión, y debajo, por cuál empezar
            local quest = step.tasks[1].quest
            local now = "Ahora: " .. step.title .. "."
            step.sub = now .. "\n" .. step.detail:match("^[^\n]*") -- para qué misión es y si falta cogerla
            step.detail = now .. "\n" .. step.detail
            step.title = "Completa " .. Quoted(quest)
        end
        MarkEither(step)
        local how = WantsHowTo(step.tasks[1]) and HowToText(step.tasks[1].quest)
        if how then step.detail = step.detail .. "\n" .. how end
        if step.eitherText then step.detail = step.detail .. "\n" .. step.eitherText end
        MarkLead(step)
    end
end

-- Metros hasta el paso o, si está en otra zona, su nombre
local function WhereText(step, continent, x, y, map)
    local spot, distance = Route.Nearest(step.points, continent, x, y)
    if not spot then return "" end
    if distance and spot.map == map then return Arrow.DistanceText(distance) end
    return ns.MapName(spot.map) or spot.zone or ""
end

function Float.View()
    local view = DB().floatView
    return (view == "path" or view == "classic") and view or "goal"
end

-- Qué filas se ven. En "goal", el paso actual y una tarjeta por misión de la mazmorra, con lo primero que le toca
local SECTIONS = { before = "Fuera", inside = "Dentro", after = "Al salir", again = "Dentro, en otra visita" }
local WHEN = { before = "", inside = "Dentro: ", after = "Al salir: ", again = "En otra visita: " }

local function BuildShown()
    shown = {}
    if Float.View() ~= "goal" then
        local section
        for i, step in ipairs(steps) do
            shown[i] = { step = step, head = step.section ~= section and (SECTIONS[step.section] or "") or nil }
            section = step.section
        end
        return
    end
    shown[1] = { step = steps[1], head = "Ahora" }
    local seen = {}
    for _, step in ipairs(steps) do
        local quest = step.tasks[1].quest
        local chain = quest and ns.Chain(quest, data.id)
        local goal = chain and chain.target
        if goal and not seen[goal] then
            seen[goal] = true
            shown[#shown + 1] = { step = step, goal = goal, head = #shown == 1 and "Misiones de " .. data.name or nil }
        end
    end
end

local progress     -- pasos de toda la mazmorra, hechos y por hacer (Route.Progress)
local ShowProgress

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

-- Clave de lo primero que ya se puede hacer en ese paso, o nil
local function FreeKey(step)
    for _, task in ipairs(step.tasks) do
        if Route.IsFree(data, task) then return task.key end
    end
end

local function CanChoose(step)
    return (step.section == "before" or step.section == "after") and step.key ~= "enter" and FreeKey(step) ~= nil
end

-- El sitio más cercano del paso; si es de dentro pero también vale fuera, el de fuera
local function StepSpot(step)
    local spot = Route.Nearest(step.points, Route.Player())
    if not spot and step.outer then spot = Route.Nearest(step.outer, Route.Player()) end
    return spot
end

local TICKED = "|TInterface\\RaidFrame\\ReadyCheck-Ready:13:13|t "
local UNTICKED = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:13:13|t "
local HERE = "|TInterface\\ChatFrame\\ChatFrameExpandArrow:13:13|t "
local EMPTY = "|TInterface\\Common\\spacer:13:13|t "

-- La cadena entera en el tooltip: qué va antes, quién da cada una y qué se abre después
local MAX_WITH_GIVER = 10 -- con más misiones, solo sus nombres

local function AddChain(quest)
    local chain = ns.Chain(quest, data.id)
    if not chain then return end
    local count = #chain.steps
    if count > 1 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("La cadena", 1, 0.84, 0.42)
        for _, step in ipairs(chain.steps) do
            local here, level = step.id == quest, QuestLevel(step.id)
            local r, g, b = 0.75, 0.70, 0.60
            if step.done then r, g, b = 0.66, 1, 0.54
            elseif here then r, g, b = 1, 0.84, 0.42
            elseif step.id == chain.target then r, g, b = 0.49, 0.77, 0.92 end
            GameTooltip:AddDoubleLine((step.done and TICKED or here and HERE or EMPTY) .. ns.Title(step.id) .. Part(step.id),
                level and "Nivel " .. level or "", r, g, b, 0.75, 0.70, 0.60)
            if not step.done and count <= MAX_WITH_GIVER then
                local who = ns.BestSource(ns.Starters(step.id))
                if who then GameTooltip:AddLine(EMPTY .. WhoTitle(who), 0.6, 0.6, 0.6) end
            end
        end
    end
    if chain.kind == "lead" and ns.WorkIn(chain.target, data.id) == "inside" then
        local text = ns.Objectives(chain.target)[1]
        GameTooltip:AddLine("Dentro de " .. data.name .. ": " .. (text or "se completa allí."), 0.49, 0.77, 0.92, true)
    end
    for _, id in ipairs(chain.next) do GameTooltip:AddLine("Después abre " .. Quoted(id), 1, 0.82, 0, true) end
    if chain.level > (UnitLevel("player") or 0) then
        GameTooltip:AddLine(("Para toda la cadena hace falta nivel %d."):format(chain.level), 1, 0.35, 0.25, true)
    end
end

local function ShowTooltip(owner, step, goal)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(step.title)
    if step.level then GameTooltip:AddLine("Misión de nivel " .. step.level, LevelColor(step.level)) end
    if step.elite then GameTooltip:AddLine("Misión de élite: mejor en grupo.", 1, 0.35, 0.25) end
    local task = step.tasks[1]
    if task.kind == "work" then
        GameTooltip:AddLine("Para " .. Quoted(task.quest), 1, 1, 1, true)
        GameTooltip:AddLine(AllObjectives(task.quest, ON_DARK) or ns.Objectives(task.quest)[1] or "", 1, 1, 1, true)
        if step.missing then GameTooltip:AddLine("Aún no la has cogido. Sin llevarla no cuenta.", 1, 0.35, 0.25, true) end
        AddHowTo(task.quest)
    else
        GameTooltip:AddLine(step.detail, 1, 1, 1, true)
    end
    if step.leadText then GameTooltip:AddLine(step.leadText, 0.80, 0.68, 1, true) end
    if step.eitherText then GameTooltip:AddLine(step.eitherText, 0.45, 0.80, 1, true) end
    if task.quest and Float.View() ~= "classic" then
        AddChain(task.quest)
        GameTooltip:AddLine(" ")
    end
    Group.AddTooltip(GameTooltip, goal or task.quest, data.id)
    local spot = StepSpot(step)
    if spot then
        GameTooltip:AddLine(("%s%s (%.1f, %.1f)"):format(spot.name and spot.name .. ", " or "",
            spot.zone or ns.MapName(spot.map) or "zona desconocida", spot.x, spot.y), 1, 0.82, 0, true)
    end
    local now = step == steps[1]
    GameTooltip:AddLine(now and (chosen and "Clic: volver al orden recomendado" or "Es el paso actual")
        or CanChoose(step) and "Clic: ir antes a este" or "Todavía no: antes hay otros pasos", 0.6, 0.6, 0.6)
    if spot then GameTooltip:AddLine("Clic derecho: marcarlo en Zygor, TomTom o el mapa", 0.6, 0.6, 0.6) end
    GameTooltip:Show()
end

local function OnRowClick(row, button)
    local step = row.step
    if button == "RightButton" then
        local spot = StepSpot(step)
        if spot then ns.MarkSpot(spot, step.title) else Print("no constan las coordenadas de este paso: " .. step.title .. ".") end
        return
    end
    if step == steps[1] then
        if not chosen then return end
        chosen = nil
    elseif CanChoose(step) then
        chosen = FreeKey(step)
    else
        Print("ese paso todavía no: antes hay otros.")
        return
    end
    Float.Solve(true)
end

-- La cadena en cuadros: en verde, lo hecho; en ámbar, esta; al final, la de la mazmorra, con su llave
local CELL_DONE, CELL_NOW, CELL_LATER = GREEN, { 0.85, 0.54, 0 }, { 0.66, 0.56, 0.38 }
local KEY = 13

local function PaintChain(frame, chain, room)
    local count = chain and chain.at and #chain.steps or 0
    local size = count > 1 and math.min(math.floor((room - KEY) / (count - 1)) - 2, 9) or 0
    if size < 3 then return nil end -- una sola misión, o tantas que no se distinguirían
    for i = 1, math.max(count - 1, #frame.cells) do
        local cell = frame.cells[i]
        if i < count then
            if not cell then
                cell = Block(frame, "ARTWORK", 1, 1, 1)
                frame.cells[i] = cell
            end
            local c = chain.steps[i].done and CELL_DONE or i == chain.at and CELL_NOW or CELL_LATER
            cell:SetVertexColor(c[1], c[2], c[3], 1)
            cell:SetSize(size, 9)
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", (i - 1) * (size + 2), 0)
            cell:Show()
        elseif cell then
            cell:Hide()
        end
    end
    frame.Key:ClearAllPoints()
    frame.Key:SetPoint("LEFT", (count - 1) * (size + 2), 0)
    return (count - 1) * (size + 2) + KEY
end

-- Obtenida, realizada y entregada; las que solo son hablar no tienen nada que realizar
local STAGE_W = 58

local function PaintStages(frame, quest)
    local done, total = 0, 3
    for _, item in ipairs(progress.quests) do
        if item.id == quest then done, total = item.done, item.total break end
    end
    local names = total == 2 and { "Obtenida", "Entregada" } or { "Obtenida", "Realizada", "Entregada" }
    for i = 1, 3 do
        local stage = frame.stages[i]
        stage.Back:SetShown(names[i] ~= nil)
        stage.Text:SetShown(names[i] ~= nil)
        if names[i] then
            local past = i <= done
            local c, ink = past and GREEN or CELL_LATER, past and { 1, 1, 1 } or Style.COLORS.ink
            stage.Back:SetVertexColor(c[1], c[2], c[3], 1)
            stage.Text:SetTextColor(ink[1], ink[2], ink[3])
            stage.Text:SetText(names[i])
        end
    end
    return #names * (STAGE_W + 2) - 2
end

-- Un círculo por compañero, con su inicial y el color de cómo lleva la misión. Devuelve lo que ocupan.
local TOKEN, ROUND = 16, "Interface\\CharacterFrame\\TempPortraitAlphaMask"

local function PaintMates(frame, mates)
    for i = 1, math.max(#mates, #frame.tokens) do
        local token, mate = frame.tokens[i], mates[i]
        if mate and not token then
            token = CreateFrame("Frame", nil, frame)
            token:SetSize(TOKEN, TOKEN)
            token:SetPoint("LEFT", (i - 1) * (TOKEN + 1), 0)
            local edge = token:CreateTexture(nil, "BORDER")
            edge:SetTexture(ROUND)
            edge:SetVertexColor(Style.COLORS.ink[1], Style.COLORS.ink[2], Style.COLORS.ink[3], 1)
            edge:SetAllPoints()
            token.Fill = token:CreateTexture(nil, "ARTWORK")
            token.Fill:SetTexture(ROUND)
            token.Fill:SetPoint("TOPLEFT", 1, -1)
            token.Fill:SetPoint("BOTTOMRIGHT", -1, 1)
            token.Letter = Text(token, "GameFontHighlightSmall", nil, Style.COLORS.ink, 1)
            token.Letter:SetPoint("CENTER")
            frame.tokens[i] = token
        end
        if mate then
            local fill, ink = mate.look.fill, mate.look.ink
            token.Fill:SetVertexColor(fill[1], fill[2], fill[3], 1)
            token.Letter:SetText(mate.letter)
            token.Letter:SetTextColor(ink[1], ink[2], ink[3])
        end
        if token then token:SetShown(mate ~= nil) end
    end
    frame:SetShown(#mates > 0)
    if #mates == 0 then return 0 end
    frame:SetSize(#mates * (TOKEN + 1) - 1, TOKEN)
    return #mates * (TOKEN + 1) + 3
end

local function GetRow(i)
    if rows[i] then return rows[i] end
    local b = CreateFrame("Button", nil, win.List)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.Fill = Block(b, "BACKGROUND", 1, 1, 1)
    b.Fill:SetAllPoints()
    b.Side = Block(b, "BORDER", 1, 1, 1)
    b.Side:SetPoint("TOPLEFT")
    b.Side:SetPoint("BOTTOMLEFT")
    b.Side:SetWidth(SIDE)
    b.Number = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.Number:SetPoint("CENTER", b.Side)
    b.Title = Text(b, "GameFontNormal", nil, Style.COLORS.ink)
    b.Title:SetPoint("TOPLEFT", SIDE + 6, -5)
    b.Distance = Text(b, "GameFontHighlightSmall", nil, Style.COLORS.inkSoft, 1)
    b.Distance:SetPoint("TOPRIGHT", -6, -6)
    b.Distance:SetJustifyH("RIGHT")
    -- el nivel, en una etiqueta y con todas las letras: el número de la izquierda es el del paso
    b.LevelBack = Block(b, "BORDER", BACK[1], BACK[2], BACK[3])
    b.LevelBack:SetPoint("TOPLEFT", b.Title, "BOTTOMLEFT", 0, -3)
    b.Level = Text(b, "GameFontHighlightSmall")
    b.Level:SetPoint("LEFT", b.LevelBack, "LEFT", 5, 0)
    b.EliteBack = Block(b, "BORDER", RED[1], RED[2], RED[3])
    b.Elite = Text(b, "GameFontHighlightSmall")
    b.Elite:SetPoint("LEFT", b.EliteBack, "LEFT", 5, 0)
    b.Elite:SetText("ÉLITE: mejor en grupo")
    b.EitherBack = Block(b, "BORDER", BLUE[1], BLUE[2], BLUE[3])
    b.Either = Text(b, "GameFontHighlightSmall")
    b.Either:SetPoint("LEFT", b.EitherBack, "LEFT", 5, 0)
    b.LeadBack = Block(b, "BORDER", VIOLET[1], VIOLET[2], VIOLET[3])
    b.Lead = Text(b, "GameFontHighlightSmall")
    b.Lead:SetPoint("LEFT", b.LeadBack, "LEFT", 5, 0)
    b.MissingBack = Block(b, "BORDER", RED[1], RED[2], RED[3])
    b.Missing = Text(b, "GameFontHighlightSmall")
    b.Missing:SetPoint("LEFT", b.MissingBack, "LEFT", 5, 0)
    b.Missing:SetText("Sin coger")
    b.Chain = CreateFrame("Frame", nil, b)
    b.Chain.cells = {}
    b.Chain.Key = b.Chain:CreateTexture(nil, "ARTWORK")
    b.Chain.Key:SetTexture(Style.ICONS .. "INV_Misc_Key_04")
    b.Chain.Key:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.Chain.Key:SetSize(KEY, KEY)
    b.Stages = CreateFrame("Frame", nil, b)
    b.Stages.stages = {}
    for k = 1, 3 do
        local stage = { Back = Block(b.Stages, "BORDER", 1, 1, 1), Text = Text(b.Stages, "GameFontHighlightSmall", STAGE_W, Style.COLORS.ink, 1) }
        stage.Back:SetPoint("LEFT", (k - 1) * (STAGE_W + 2), 0)
        stage.Back:SetSize(STAGE_W, 15)
        stage.Text:SetPoint("CENTER", stage.Back)
        stage.Text:SetJustifyH("CENTER")
        b.Stages.stages[k] = stage
    end
    b.Mates = CreateFrame("Frame", nil, b)
    b.Mates.tokens = {}
    b.Hint = Text(b, "GameFontHighlightSmall", nil, Style.COLORS.inkSoft, 1)
    b.Sub = Text(b, "GameFontHighlightSmall", nil, Style.COLORS.inkSoft)
    b:SetScript("OnClick", OnRowClick)
    b:SetScript("OnEnter", function(self)
        self.Fill:SetVertexColor(PARCHMENT_HOVER[1], PARCHMENT_HOVER[2], PARCHMENT_HOVER[3])
        ShowTooltip(self, self.step, self.goal)
    end)
    b:SetScript("OnLeave", function(self)
        self.Fill:SetVertexColor(self.color[1], self.color[2], self.color[3])
        GameTooltip:Hide()
    end)
    rows[i] = b
    return b
end

-- Actualiza solo los metros, sin recolocar nada
local function UpdateDistances()
    local continent, x, y = Route.Player()
    local map = ns.PlayerMap()
    for i, item in ipairs(shown) do
        local b, text = rows[i], WhereText(item.step, continent, x, y, map)
        if b and b.where ~= text then
            b.where = text
            b.Distance:SetText(text)
        end
    end
end

local function Busy() return (UnitOnTaxi and UnitOnTaxi("player")) or UnitIsDeadOrGhost("player") end

-- Con /kqc marcar: pone el paso actual en Zygor (o TomTom, o el mapa) y lo repone si se pierde
local function KeepMark()
    local step = steps[1]
    local leg = plan and step and planKey == step.key and plan.legs[1]
    if leg and leg.spot and leg.spot.map then -- antes hay que ir al maestro de vuelo o al muelle
        step = { key = step.key .. leg.text, title = leg.text, spots = { leg.spot } }
    elseif step then
        step = { key = step.key, title = step.title, spots = step.spots }
    end
    if not (step and DB().floatMark) or GetTime() < quietUntil or Busy() then return end
    local continent, x, y = Route.Player()
    local spot, distance = Route.Nearest(step.spots, continent, x, y)
    if not spot then return end
    local move = wayKey ~= step.key or not waySpot
    if not move and distance and Route.Located(waySpot) == continent then
        move = distance + MARK_MARGIN < math.sqrt((waySpot.wx - x) ^ 2 + (waySpot.wy - y) ^ 2)
    end
    if move then waySpot = spot end
    if move or ns.MarkLost(way, waySpot) then
        way, wayKey = ns.MarkSpot(waySpot, step.title, true), step.key
    end
end

---------------------------------------------------------------------
-- Cómo llegar
---------------------------------------------------------------------
local BIG = { fly = "En vuelo", boat = "En el barco", zeppelin = "En el zepelín", tram = "En el tranvía" }

-- El texto de un tramo con el destino en color: uno para la flecha y otro que se lea sobre el pergamino
local TO_ARROW, TO_PAPER = "|cff3fd8ff", "|cff0a4a9c"

local function LegText(leg, color)
    local text, name = leg.text or "Ve hasta el sitio", leg.kind ~= "walk" and leg.spot and leg.spot.name
    if not name or text:sub(-#name) ~= name then return text end
    return text:sub(1, -#name - 1) .. color .. name .. "|r"
end

-- El tramo en el que estás y si ya vas montado
local function CurrentLeg()
    if UnitOnTaxi and UnitOnTaxi("player") then
        local flight = Travel.CurrentFlight()
        if flight then return flight, true end
    end
    if not plan then return nil end
    if UnitOnTaxi and UnitOnTaxi("player") then
        for _, leg in ipairs(plan.legs) do
            if leg.kind == "fly" then return leg, true end
        end
    end
    if riding then
        local continent, x, y = Route.Player()
        local dock = riding.dock
        if continent ~= dock.continent or (dock.wx - x) ^ 2 + (dock.wy - y) ^ 2 > AT_DOCK ^ 2 then return riding.leg, true end
    end
    return plan.legs[1], false
end

local function UpdateArrow()
    local step = steps[1]
    if not step then Arrow.Set(nil) return end
    local work = step.tasks[1].kind == "work"
    local info = { key = step.key, title = step.title, elite = step.elite, spots = step.spots, many = work,
                   within = data.within, anywhere = step.tasks[1].anywhere, note = work and step.sub or not work and step.detail or nil }
    local leg, aboard = CurrentLeg()
    if leg and leg.final then
        info.guide = leg.guide
    elseif leg then
        local after = plan and plan.legs[2]
        local flying = aboard and leg.kind == "fly"
        info.key, info.title, info.many = step.key .. leg.text, leg.text, false
        info.spots = (not aboard or flying) and leg.spot and { leg.spot } or {}
        info.flight = flying
        info.guide = not aboard and leg.guide or nil
        info.near = 25 -- el maestro de vuelo o el barco no están justo en el punto de los datos
        info.big = aboard and BIG[leg.kind] or "Piedra de hogar"
        info.hint = "Para: " .. step.title
        info.icon = leg.kind == "hearth" and Travel.HearthIcon() or nil
        info.note, info.show = info.hint, LegText(leg, TO_ARROW)
        if not aboard and leg.spot and after then -- con quién hablar y, debajo, adónde ir desde ahí
            info.show = leg.text .. "\n" .. LegText(after, TO_ARROW)
            info.note = "El viaje dura " .. Travel.TimeText(after.seconds)
        end
    end
    Arrow.Set(info)
end

-- Los tramos del viaje, para el paso actual. nil si solo hay que andar.
local function HowText()
    if not plan then return nil end
    -- sin sus vuelos, el viaje puede ser mucho peor de lo que podría: que se vea bien
    local missing = Travel.MissingFlights(steps[1] and steps[1].points)
    local blind = missing and "|cffa01a0aNo conozco tus vuelos de " .. missing
        .. ": puede haber un camino mejor. Abre allí el mapa de un maestro de vuelo.|r" or nil
    if #plan.legs < 2 then return blind end
    local lines = { blind }
    lines[#lines + 1] = ("|cff145c1aCómo llegar (%s):|r"):format(Travel.TimeText(plan.seconds))
    for i, leg in ipairs(plan.legs) do
        lines[#lines + 1] = ("%d. %s (%s)"):format(i, LegText(leg, TO_PAPER), Travel.TimeText(leg.seconds))
    end
    return table.concat(lines, "\n")
end

-- Para el mapa de vuelos: el tramo de vuelo que toca ahora y desde qué punto sale. Sin vuelo, nil.
-- El segundo valor dice si el viaje ya está calculado.
function Float.Flight()
    if not (win and win:IsShown() and steps[1]) then return nil, false end
    local ready = plan ~= nil and planKey == steps[1].key and plannedAt ~= nil and not Travel.Busy()
    local first, second = plan and plan.legs[1], plan and plan.legs[2]
    if ready and second and second.kind == "fly" then return second, ready, first.node end
    return nil, ready
end

-- Para la ventana de comparar viajes: el paso actual, o nil
function Float.Goal()
    local step = win and win:IsShown() and not (data and data.within) and steps[1]
    if not step then return nil end
    return { key = step.key, title = step.title, points = step.points, prefer = plan and planKey == step.key and plan.choice or nil }
end

local function RequestPlan()
    local step = steps[1]
    if not step or data.within or Busy() or riding then return end
    local continent, x, y = Route.Player()
    if not continent then return end
    plannedAt = { continent, x, y }
    Travel.Plan(step.points, plan and planKey == step.key and plan.choice or nil, function(result)
        if steps[1] ~= step and not (steps[1] and steps[1].key == step.key) then return end
        if not (win and win:IsShown()) then return end
        local before = HowText()
        plan, planKey = result, step.key
        if HowText() ~= before then Float.Draw() else UpdateArrow() end
    end)
end

-- Lo llama Travel al despegar
function Float.OnTakeOff()
    if win and win:IsShown() then UpdateArrow() end
end

-- Repasa el viaje mientras te mueves, y se da cuenta de cuándo subes a un barco y cuándo bajas
local wasFlying = false

local function CheckPlan()
    local step = steps[1]
    if not step then return end
    local flying = UnitOnTaxi and UnitOnTaxi("player") or false
    if flying ~= wasFlying then
        wasFlying = flying
        UpdateArrow()
        if not flying then plannedAt = nil end
    end
    if flying then return end
    local continent, x, y = Route.Player()
    if riding then
        local goal, dock = riding.leg.spot, riding.dock
        local arrived = continent == goal.continent and (goal.wx - x) ^ 2 + (goal.wy - y) ^ 2 < 150 ^ 2
        local waiting = continent == dock.continent and (dock.wx - x) ^ 2 + (dock.wy - y) ^ 2 < AT_DOCK ^ 2
        local speed = GetUnitSpeed and GetUnitSpeed("player")
        if issecretvalue and issecretvalue(speed) then speed = 0 end
        local left = continent and not waiting and (speed or 0) > 0 and Travel.OnLand(continent, x, y) -- te has ido andando
        if waiting then riding.limit = GetTime() + riding.leg.seconds * 2 + 120 end
        if arrived or left or GetTime() > riding.limit or planKey ~= step.key then
            riding, plannedAt = nil, nil
        elseif waiting ~= riding.waiting then
            riding.waiting = waiting
            UpdateArrow()
        end
    elseif plan and continent then
        local first, second = plan.legs[1], plan.legs[2]
        if second and first.spot and second.kind ~= "fly" and BIG[second.kind] and first.spot.continent == continent
            and (first.spot.wx - x) ^ 2 + (first.spot.wy - y) ^ 2 < AT_DOCK ^ 2 then
            riding = { leg = second, dock = first.spot, limit = GetTime() + second.seconds * 2 + 120, waiting = true }
        end
    end
    if riding or Travel.Busy() or not continent then return end
    if not plannedAt or plannedAt[1] ~= continent
        or (plannedAt[2] - x) ^ 2 + (plannedAt[3] - y) ^ 2 > PLAN_MOVED ^ 2 then RequestPlan() end
end

-- Se ha aprendido un vuelo: cambia el viaje y puede que el orden
function Float.Replan()
    if not (win and win:IsShown() and data) then return end
    plannedAt = nil
    if plan then plan.choice = nil end -- se elige de nuevo, sin apego a lo anterior
    Float.Refresh()
    if data then Float.Solve() end
end

-- ¿Te has movido lo bastante como para repasar el orden?
local function ShouldRethink()
    if not (data and #data.before > 1 and solvedAt) or Busy() then return false end
    local continent, x, y = Route.Player()
    if not continent then return false end
    return solvedAt[1] ~= continent or (solvedAt[2] - x) ^ 2 + (solvedAt[3] - y) ^ 2 > RETHINK_MOVED ^ 2
end


-- Cuántas de las que hay que llevar aceptadas ya tienes, con las mismas cuentas que la pantalla de Mazmorras
local function UpdateQuests(id)
    local plan, list = id and ns.Prepare(id), {}
    win.Quests:SetShown(plan ~= nil)
    if not plan then return end
    for _, want in ipairs({ true, false }) do -- primero las que llevas, igual que los cuadros
        for _, item in ipairs(plan.accept) do
            local have = item.state == "ready" or item.state == "active"
            if have == want and not item.low then list[#list + 1] = { id = item.entry.id, have = have } end
        end
    end
    win.Quests.list = list
    -- todos los cuadros en verde: ya se puede entrar
    local all = plan.total > 0 and plan.have == plan.total
    local tooLow = not ns.DungeonProgress(id).complete and ns.TooLow(id)
    local text
    if tooLow then
        text = "|cffffcf5a" .. tooLow .. "|r"
    elseif all and plan.low > 0 then -- las que piden más nivel salen al pie (LevelNote)
        text = "|cff6fe06fPuedes entrar: llevas las que puedes coger ahora|r"
    elseif all then
        text = plan.total == 1 and "|cff6fe06fPuedes entrar: llevas la única misión|r"
            or ("|cff6fe06fPuedes entrar: llevas las %d misiones|r"):format(plan.total)
    elseif plan.total > 0 then
        text = ("Misiones para entrar: llevas %d de %d"):format(plan.have, plan.total)
    else
        text = plan.low > 0 and "Ahora no puedes coger ninguna para llevar" or "No te queda ninguna que llevar aceptada"
    end
    win.Quests.Text:SetText(text)
    win.Quests.Bar:SetShown(plan.total > 0)
    win.Quests.Bar:Paint(plan.total, function(i)
        return i <= plan.have and { 0.50, 0.86, 0.35 } or { 0.05, 0.03, 0.02, 0.85 }
    end)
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
    win.Name = Text(win, "GameFontNormal", WIDTH - 88, nil, 1)
    win.Name:SetPoint("TOPLEFT", 11, -9)
    win.Step = Text(win, "GameFontHighlightSmall", WIDTH - 22, nil, 1)
    win.Step:SetPoint("TOPLEFT", 11, -57)
    -- al pasar el ratón por el contador, el histórico: qué misiones están hechas y por dónde van las demás
    win.Track = CreateFrame("Frame", nil, win)
    win.Track:SetPoint("TOPLEFT", 11, -55)
    win.Track:SetSize(WIDTH - 22, 26)
    win.Track:EnableMouse(true)
    win.Track:RegisterForDrag("LeftButton")
    win.Track:SetScript("OnDragStart", function() win:GetScript("OnDragStart")(win) end)
    win.Track:SetScript("OnDragStop", function() win:GetScript("OnDragStop")(win) end)
    win.Track:SetScript("OnEnter", function(self)
        if not progress or progress.working or not data and win.Step:GetText() == "" then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(("Pasos hechos: %d de %d"):format(progress.done, progress.total))
        GameTooltip:AddLine("Cada misión: cogerla, completar sus objetivos y entregarla.", 0.6, 0.6, 0.6)
        local shown, MAX = 0, 35
        for _, finished in ipairs({ false, true }) do -- primero, lo que queda
            for _, quest in ipairs(progress.quests) do
                if (quest.done == quest.total) == finished then
                    shown = shown + 1
                    if shown <= MAX then
                        local c = finished and 0.66 or quest.done > 0 and 1 or 0.6
                        GameTooltip:AddDoubleLine((finished and TICKED or "") .. ns.Title(quest.id) .. Part(quest.id), quest.done .. "/" .. quest.total,
                            c, finished and 1 or c, finished and 0.54 or c, c, finished and 1 or c, finished and 0.54 or c)
                    end
                end
            end
        end
        if shown > MAX then GameTooltip:AddLine(("y %d más"):format(shown - MAX), 0.6, 0.6, 0.6) end
        GameTooltip:Show()
    end)
    win.Track:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.Bar = Style.Bar(win, WIDTH - 22, 6)
    win.Bar:SetPoint("TOPLEFT", 11, -73)
    win.Count = Text(win, "GameFontHighlightSmall", WIDTH - 22, nil, 2)
    win.Count:SetPoint("TOPLEFT", 11, -84)
    -- misiones que hay que llevar aceptadas: un cuadro por misión, como en la pantalla de Mazmorras
    win.Quests = CreateFrame("Frame", nil, win)
    win.Quests:SetPoint("TOPLEFT", 11, -25)
    win.Quests:SetSize(WIDTH - 22, 28)
    win.Quests:EnableMouse(true)
    win.Quests:RegisterForDrag("LeftButton")
    win.Quests:SetScript("OnDragStart", function() win:GetScript("OnDragStart")(win) end)
    win.Quests:SetScript("OnDragStop", function() win:GetScript("OnDragStop")(win) end)
    win.Quests.Text = Text(win.Quests, "GameFontHighlightSmall", WIDTH - 22, nil, 1)
    win.Quests.Text:SetPoint("TOPLEFT")
    win.Quests.Bar = Style.Bar(win.Quests, WIDTH - 22, 9)
    win.Quests.Bar:SetPoint("TOPLEFT", 0, -15)
    win.Quests:SetScript("OnEnter", function(self)
        if not self.list or #self.list == 0 then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Misiones que debes llevar aceptadas")
        for _, quest in ipairs(self.list) do
            local c = quest.have and 1 or 0.5
            GameTooltip:AddLine((quest.have and TICKED or UNTICKED) .. ns.Title(quest.id), quest.have and 0.66 or c, c, quest.have and 0.54 or c)
        end
        GameTooltip:Show()
    end)
    win.Quests:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -1, -1)
    close:SetScript("OnClick", function() Float.Hide() end)
    local compare = CreateFrame("Button", nil, win)
    compare:SetSize(18, 18)
    compare:SetPoint("TOPRIGHT", -32, -7)
    compare:SetNormalTexture(Style.ICONS .. "INV_Misc_Map_01")
    compare:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    compare:SetScript("OnClick", function() ns.Compare.Toggle() end)
    compare:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Comparar viajes")
        GameTooltip:AddLine("Todas las formas de llegar al paso actual y cuánto se tarda en cada una.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    compare:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local options = CreateFrame("Button", nil, win)
    options:SetSize(18, 18)
    options:SetPoint("TOPRIGHT", -54, -7)
    options:SetNormalTexture(Style.ICONS .. "INV_Misc_Gear_01")
    options:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    options:SetScript("OnClick", function() ns.Options.Toggle() end)
    options:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Opciones de navegación")
        GameTooltip:AddLine("Elige cómo se ve la lista: completa, con el camino de cada misión o agrupada.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    options:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.Scroll, win.List = Style.Scroll(win, WIDTH - 2 * PAD)
    win.Scroll:SetPoint("TOPLEFT", PAD, -HEAD_H)
    win.Empty = Text(win, "GameFontHighlightSmall", WIDTH - 24)
    win.Empty:SetPoint("TOPLEFT", 11, -HEAD_H - 2)
    win.Note = Text(win, "GameFontHighlightSmall", WIDTH - 24)
    -- tirador del borde de abajo, para elegir el alto
    local grip = CreateFrame("Button", nil, win)
    win.Grip = grip
    grip:SetPoint("BOTTOMLEFT", 2, 1)
    grip:SetPoint("BOTTOMRIGHT", -2, 1)
    grip:SetHeight(9)
    grip:SetFrameLevel(win:GetFrameLevel() + 10)
    grip.Line = Block(grip, "OVERLAY", 0.79, 0.64, 0.33, 0.7)
    grip.Line:SetPoint("CENTER")
    grip.Line:SetSize(46, 3)
    local startY, startH, room
    local function Drag()
        local _, y = GetCursorPosition()
        local height = startH + (startY - y) / win:GetEffectiveScale()
        DB().floatHeight = math.max(math.min(height, startH + room), MIN_LIST_H)
        Float.Fit()
    end
    local function Stop(self)
        self:SetScript("OnUpdate", nil)
        self.Line:SetAlpha(0.7)
    end
    grip:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local _, y = GetCursorPosition()
        startY, startH = y, win.Scroll:GetHeight()
        room = math.max(win:GetBottom() or 0, 0) -- hasta el borde de la pantalla
        GameTooltip:Hide()
        self:SetScript("OnUpdate", Drag)
    end)
    grip:SetScript("OnMouseUp", Stop)
    grip:SetScript("OnHide", Stop)
    grip:SetScript("OnDoubleClick", function(self)
        Stop(self)
        DB().floatHeight = nil
        Float.Fit()
    end)
    grip:SetScript("OnEnter", function(self)
        self.Line:SetAlpha(1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Arrastra para cambiar el alto")
        GameTooltip:AddLine("Doble clic: alto de serie", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function(self)
        if not self:GetScript("OnUpdate") then self.Line:SetAlpha(0.7) end
        GameTooltip:Hide()
    end)
    local tick, mark, rethink, travel = 0, 0, 0, 0
    win:SetScript("OnUpdate", function(self, dt)
        tick, mark, rethink, travel = tick + dt, mark + dt, rethink + dt, travel + dt
        if #steps == 0 or tick < TICK then return end
        tick = 0
        UpdateDistances()
        local walking = plan and planKey == steps[1].key and not riding and plan.legs[1]
        walking = walking and walking.kind == "walk" and walking or nil
        Travel.WatchPace(walking, walking and planKey .. (walking.text or ""))
        local flying = UnitOnTaxi and UnitOnTaxi("player") or false
        if travel >= (riding and 1 or PLAN_EVERY) or not plannedAt or flying ~= wasFlying then
            travel = 0
            CheckPlan()
        end
        if mark >= MARK_EVERY then
            mark = 0
            KeepMark()
        end
        -- con el ratón encima no se reordena: podrías pulsar otro sin querer
        if rethink >= RETHINK_EVERY and not self:IsMouseOver() then
            rethink = 0
            if ShouldRethink() then Float.Solve() end
        end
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
    steps, shown, order, data = {}, {}, {}, nil
    Route.Cancel()
    plan, planKey, plannedAt, riding = nil, nil, nil, nil
    Travel.Cancel()
    Arrow.Set(nil)
    for _, pool in ipairs({ rows, heads }) do
        for _, piece in ipairs(pool) do piece:Hide() end
    end
    win.Step:SetText("")
    win.Bar:Hide()
    win.Grip:Hide() -- sin lista no hay nada que estirar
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
            local need = ns.LevelNeeded(item)
            if need then low[#low + 1] = { id = item.entry.id, need = need, order = #low } end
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
    local tooLow = ns.TooLow(id)
    if tooLow then return "|cffffcf5a" .. tooLow .. ".|r" end
    local pending = plan.pending + #plan.outside
    if pending > 0 then
        return ("Ahora mismo no puedes avanzar con ninguna. %s"):format(pending == 1 and "Te falta 1, que aún espera a otra misión o a un requisito."
            or ("Te faltan %d, que aún esperan a otras misiones o a un requisito."):format(pending))
    end
    -- llevas todas las que se cogen fuera, y sus cadenas están hechas; se avisa de lo que quede aparte
    local text = DONE .. (plan.low > 0 and "|cff6fe06fYa has conseguido todas las misiones que puedes coger ahora. ¡Puedes entrar!|r"
        or "|cff6fe06fYa has conseguido todas las misiones de esta mazmorra. ¡Puedes entrar!|r")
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

local function WaitingText(n) return n > 0 and "|cffff9933No disponibles por ahora: " .. n .. "|r" or "" end

-- Cuántas misiones se pueden coger, completar o entregar ahora mismo
local function CountText()
    local n, seen = { take = 0, work = 0, turnin = 0 }, {}
    for _, task in pairs(data.tasks) do
        local key = task.kind .. (task.quest or "")
        if n[task.kind] and not seen[key] and Route.IsFree(data, task) then
            seen[key], n[task.kind] = true, n[task.kind] + 1
        end
    end
    local parts = {}
    for _, info in ipairs({ { "take", "coger" }, { "work", "completar" }, { "turnin", "entregar" } }) do
        if n[info[1]] > 0 then parts[#parts + 1] = info[2] .. " " .. n[info[1]] end
    end
    local text, later = #parts > 0 and "Puedes: " .. table.concat(parts, ", ") or "", WaitingText(data.waiting)
    return text ~= "" and later ~= "" and text .. "\n" .. later or text .. later
end

-- Coloca los títulos de cada parte y las filas, cada una tan alta como su texto.
-- Devuelve el alto de todo.
local function Layout(width)
    local top, headCount = 0, 0
    for i, item in ipairs(shown) do
        local step, b = item.step, rows[i]
        if item.head then
            headCount = headCount + 1
            local head = heads[headCount]
            if not head then
                head = Text(win.List, "GameFontNormal", nil, nil, 1)
                heads[headCount] = head
            end
            head:SetText(item.head)
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", 2, -top - 3)
            head:Show()
            top = top + 20
        end
        b.Distance:SetWidth(0)
        -- hueco mínimo para los metros: así el título no baila mientras andas
        local room = math.min(math.max(b.Distance:GetStringWidth() + 2, 46), 100)
        b.Distance:SetWidth(room)
        b.Title:SetWidth(width - SIDE - 18 - room)
        local height = 5 + b.Title:GetStringHeight()
        -- etiquetas bajo el título, una tras otra; la que no quepa pasa a la línea siguiente
        local across, line = 0, 0
        local space = width - SIDE - 12
        -- el grupo va a la derecha: en la primera línea de etiquetas o, en las tarjetas, en la última de texto
        local group = PaintMates(b.Mates, b.mates)
        b.Mates:ClearAllPoints()
        if item.goal then b.Mates:SetPoint("BOTTOMRIGHT", -6, 4) else b.Mates:SetPoint("TOPRIGHT", -6, -height - 2) end
        local function Room() return space - across - (line == 0 and not item.goal and group or 0) end
        for _, tag in ipairs({ { b.LevelBack, b.Level }, { b.LeadBack, b.Lead }, { b.EliteBack, b.Elite },
                               { b.EitherBack, b.Either }, { b.MissingBack, b.Missing } }) do
            if tag[1]:IsShown() then
                local size = tag[2]:GetStringWidth() + 10
                if across > 0 and size > Room() then across, line = 0, line + 1 end
                tag[1]:SetSize(size, 15)
                tag[1]:ClearAllPoints()
                tag[1]:SetPoint("TOPLEFT", b.Title, "BOTTOMLEFT", across, -3 - 18 * line)
                across = across + size + 4
            end
        end
        -- detrás de las etiquetas, la cadena, lo que falta y a cuál sigue o abre; si no cabe, en otra línea
        local function Put(region, size)
            if across > 0 and size > Room() then across, line = 0, line + 1 end
            region:SetSize(size, 15)
            region:ClearAllPoints()
            region:SetPoint("TOPLEFT", b.Title, "BOTTOMLEFT", across, -3 - 18 * line)
            region:Show()
            across = across + size + 6
        end
        b.Chain:Hide()
        b.Stages:Hide()
        if b.chain then
            local room = Room()
            local size = PaintChain(b.Chain, b.chain, room >= 60 and room or space)
            if size then Put(b.Chain, size) end
        end
        if item.goal and not b.chain then Put(b.Stages, PaintStages(b.Stages, item.goal)) end
        if b.Hint:IsShown() then
            b.Hint:SetWidth(0)
            local room = Room()
            Put(b.Hint, math.min(b.Hint:GetStringWidth() + 2, room >= 90 and room or space))
        end
        if across > 0 or group > 0 and not item.goal then height = height + 18 * (line + 1) end
        local sub = b.Sub:GetText()
        if sub and sub ~= "" then
            b.Sub:SetWidth(space - (item.goal and group or 0))
            b.Sub:ClearAllPoints()
            b.Sub:SetPoint("TOPLEFT", SIDE + 6, -height - 3)
            height = height + 3 + b.Sub:GetStringHeight()
        end
        height = height + 6
        b:SetSize(width, height)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, -top)
        top = top + height + GAP
    end
    for i = headCount + 1, #heads do heads[i]:Hide() end
    return math.max(top - GAP, 1)
end

-- Reparte la lista en el alto elegido; lo que no quepa se ve con la rueda
local function Fit()
    local limit = DB().floatHeight or MAX_LIST_H
    local width = WIDTH - 2 * PAD
    local height = Layout(width)
    if height > limit then -- no cabe: se estrecha para dejar sitio a la barra
        width = width - BAR_W
        height = Layout(width)
    else
        win.Scroll:SetVerticalScroll(0)
    end
    local shown = math.min(height, limit)
    win.List:SetSize(width, height)
    win.Scroll:SetSize(width, shown)
    SetContentHeight(HEAD_H + shown)
    win.Grip:Show()
end
Float.Fit = Fit

local shownKey -- el paso que se enseñaba el primero

-- «Paso 38 de 40 · 11 de 12 misiones» y la barra, con toda la mazmorra
local MAX_CELLS = 40
function ShowProgress()
    local p = progress
    if p.working then
        win.Step:SetText("Contando los pasos…")
        win.Bar:Hide()
        return
    end
    win.Step:SetText(("%s %d de %d · %d de %d misiones"):format(p.done < p.total and "Paso" or "Pasos:",
        math.min(p.done + 1, p.total), p.total, p.questsDone, #p.quests))
    local cells = math.min(p.total, MAX_CELLS)
    local filled = p.total > 0 and math.floor(p.done / p.total * cells) or 0
    win.Bar:Paint(cells, function(i)
        return i <= filled and { 0.50, 0.86, 0.35 } or i == filled + 1 and { 1, 0.84, 0.42 } or { 0.05, 0.03, 0.02, 0.85 }
    end)
    win.Bar:Show()
end

local function Draw()
    if steps[1] and planKey ~= steps[1].key then plan, planKey, plannedAt, riding = nil, nil, nil, nil end
    local how = HowText()
    win.Empty:Hide()
    win.Scroll:Show()
    win.Name:SetText(data.name)
    ShowProgress()
    local number, numbers = progress.done + 1, {}
    win.Count:SetText(CountText())

    local continent, x, y = Route.Player()
    local map = ns.PlayerMap()
    local view = Float.View()
    BuildShown()
    for i, item in ipairs(shown) do
        local step, goal = item.step, item.goal
        local b, now = GetRow(i), i == 1
        b.step, b.goal = step, goal
        b.mates = Group.Row(goal or step.tasks[1].quest, data.id)
        b.color = now and PARCHMENT or PARCHMENT_LATER
        b.Fill:SetVertexColor(b.color[1], b.color[2], b.color[3])
        local side = now and GREEN or step.elite and RED or BACK -- en verde, al que vas
        b.Side:SetVertexColor(side[1], side[2], side[3], 1)
        local first = step.tasks[1]
        local action = first.quest and first.kind .. first.quest -- entrar en la mazmorra no lleva número
        if goal then action = nil end -- la tarjeta es una misión, no un paso
        if action and not numbers[action] then numbers[action], number = number, number + 1 end
        b.Number:SetText(action and numbers[action] or "")
        b.Title:SetText(goal and ns.Title(goal) .. Part(goal) or step.title)
        if b.Title.SetMaxLines then b.Title:SetMaxLines(now and 2 or 1) end
        b.where = WhereText(step, continent, x, y, map)
        b.Distance:SetText(b.where)
        local level = step.level
        if goal then level = QuestLevel(goal) end
        b.LevelBack:SetShown(level ~= nil)
        b.Level:SetShown(level ~= nil)
        if level then
            b.Level:SetText("Nivel " .. level)
            b.Level:SetTextColor(LevelColor(level))
        end
        b.EliteBack:SetShown(step.elite == true)
        b.Elite:SetShown(step.elite == true)
        b.EitherBack:SetShown(step.either ~= nil)
        b.Either:SetShown(step.either ~= nil)
        b.Either:SetText(step.either or "")
        b.Elite:SetText(view == "classic" and "ÉLITE: mejor en grupo" or "ÉLITE")
        local tag, color, hint, chain, sub = step.lead, VIOLET, nil, nil, nil
        if view == "classic" then
            sub = Joined(now and step.detail or step.sub, step.leadText)
        else
            chain = first.quest and ns.Chain(first.quest, data.id)
            local kind = chain and KINDS[goal and chain.kind == "lead" and (ns.WorkIn(goal, data.id) == "inside" and "inside" or "outside") or chain.kind]
            tag, color = kind and kind[1], kind and kind[2] or VIOLET
            if goal then
                tag = chain.kind == "follow" and tag or nil -- las demás son todas de la mazmorra: se ve en el título de la parte
                sub = (now and "" or WHEN[step.section] or "") .. step.title
                if chain.kind ~= "lead" then chain = nil end -- ya no le falta ninguna antes: coger, hacer y entregar
            else
                if chain and chain.kind == "lead" and chain.at then tag = ("%s · %d de %d"):format(tag, chain.at, #chain.steps) end
                if chain and chain.kind == "lead" then hint = "Abre " .. ns.Title(chain.target)
                elseif chain and chain.kind == "follow" and chain.from then hint = "Sigue a " .. ns.Title(chain.from)
                elseif chain and chain.next[1] then hint = "Abre " .. ns.Title(chain.next[1]) end
                if chain and chain.kind ~= "lead" then chain = nil end
                if now then
                    sub = step.detail
                elseif chain then
                    hint = nil -- ya lo dicen los cuadros; el nombre sale en el paso actual y al pasar el ratón
                end
            end
        end
        b.chain = chain
        b.LeadBack:SetShown(tag ~= nil)
        b.Lead:SetShown(tag ~= nil)
        b.Lead:SetText(tag or "")
        b.LeadBack:SetVertexColor(color[1], color[2], color[3], 1)
        local missing = view == "path" and step.missing == true and not now
        b.MissingBack:SetShown(missing)
        b.Missing:SetShown(missing)
        b.Hint:SetShown(hint ~= nil)
        b.Hint:SetText(hint or "")
        b.Sub:SetText((sub or "") .. (now and how and "\n" .. how or ""))
        b:Show()
    end
    for i = #shown + 1, #rows do rows[i]:Hide() end

    Fit()
    if shownKey ~= steps[1].key then -- otro paso: que se vea sin tener que subir
        shownKey = steps[1].key
        win.Scroll:SetVerticalScroll(0)
    end
    UpdateArrow()
end
Float.Draw = Draw

-- Ha cambiado algo de un compañero. Si tienes el ratón encima, espera a que lo quites.
local redrawing = false
function Float.GroupChanged()
    if redrawing or not (win and win:IsShown()) then return end
    redrawing = true
    C_Timer.After(0.5, function()
        redrawing = false
        if not (win:IsShown() and data and #steps > 0) then return end
        if win:IsMouseOver() then Float.GroupChanged() return end
        Draw()
    end)
end

local function Apply(list)
    order = {}
    for i, task in ipairs(list) do order[i] = task.key end
    BuildSteps(list)
    Draw()
end

-- Calcula la ruta. fresh: sin tener en cuenta el orden que se seguía
function Float.Solve(fresh)
    if not data then return end
    local built = data
    if chosen and not (built.tasks[chosen] and Route.IsFree(built, built.tasks[chosen])) then chosen = nil end
    local continent, x, y = Route.Player()
    solvedAt = continent and { continent, x, y } or nil
    Route.Solve(built, chosen, not fresh and order or nil, function(list)
        if data ~= built or not (win and win:IsShown()) then return end
        Apply(list)
        KeepMark()
    end)
end

function Float.Refresh()
    if not (win and win:IsShown()) then return end
    local id = DB().floatDungeon
    local dungeon = ns.ready and ns.Dungeon(id)
    if ns.error or not dungeon then
        note = nil
        UpdateQuests(nil)
        win.Name:SetText("Ruta de la mazmorra")
        win.Count:SetText("")
        ShowMessage(ns.error or not ns.ready and ("Preparando la lista de misiones… %d %%"):format(ns.progress * 100)
            or ns.dungeonError or "Elige una mazmorra en la ventana principal y pulsa «Lista flotante».")
        return
    end
    ns.StartRelated() -- algunas son de otras zonas; al encontrarlas se vuelve a pintar
    ns.ClearCache()
    local old, new = data, Route.Build(id)
    progress = Route.Progress(new)
    UpdateQuests(id)
    ns.Ready.Check(id)
    note = LevelNote(id)
    local missing = Travel.MissingFlights()
    if missing then
        note = "|cffffd100Abre el mapa de un maestro de vuelo con este personaje para que la ruta cuente con sus vuelos de " .. missing .. ".|r"
            .. (note and "\n" .. note or "")
    end
    if new.count == 0 then
        win.Name:SetText(dungeon.name)
        win.Count:SetText(WaitingText(new.waiting))
        ShowMessage(EmptyText(id))
        if progress.total > 0 then ShowProgress() end
        return
    end
    -- mientras se calcula, sigue lo que había sin lo ya hecho: así la flecha no se queda sin destino
    local same, kept = old ~= nil and old.within == new.within and #order == new.count, {}
    for _, key in ipairs(order) do
        local task, before = new.tasks[key], old and old.tasks[key]
        if task and before then
            task.section = before.section
            kept[#kept + 1] = task
        end
    end
    for key, task in pairs(new.tasks) do -- los mismos pasos, y ninguno ha cambiado de sitio ni de requisitos
        local before = old and old.tasks[key]
        same = same and before ~= nil and #before.after == #task.after and before.inside == task.inside
            and #before.spots == #task.spots
    end
    data = new
    if Group.Active() then
        local quests = {}
        for _, task in pairs(new.tasks) do quests[#quests + 1] = task.quest end
        Group.Want(quests, id)
    end
    if #kept > 0 then
        Apply(kept)
    elseif #steps == 0 then
        win.Name:SetText(dungeon.name)
        win.Count:SetText("Calculando la ruta…")
    end
    if not same then Float.Solve() end
end

local pending = false
local function ScheduleRefresh()
    if pending or not (win and win:IsShown()) then return end
    pending = true
    C_Timer.After(0.5, function()
        pending = false
        if win:IsMouseOver() then ScheduleRefresh() return end -- espera a que quites el ratón
        Float.Refresh()
    end)
end

function Float.IsShown(id) return DB().float == true and DB().floatDungeon == id end

local function Forget()
    chosen, way, wayKey, waySpot = nil, nil, nil, nil
    steps, shown, order, data = {}, {}, {}, nil
    plan, planKey, plannedAt, riding = nil, nil, nil, nil
    Route.Cancel()
    Travel.Cancel()
end

function Float.Show(id)
    if DB().floatDungeon ~= id then Forget() end
    DB().float, DB().floatDungeon = true, id
    Create()
    win:Show()
    ns.Start()
    Float.Refresh()
    ns.View.UpdateFloatButton()
end

function Float.Hide()
    DB().float = false
    Forget()
    Arrow.Set(nil)
    if win then win:Hide() end
    ns.View.UpdateFloatButton()
end

-- Desde la pantalla de una mazmorra: la pone en la lista o, si ya estaba, la cierra
function Float.Toggle(id)
    if Float.IsShown(id) then Float.Hide() else Float.Show(id) end
end

-- Cambia la vista sin recalcular la ruta
function Float.SetView(view)
    DB().floatView = view
    if win and win:IsShown() and data and #steps > 0 then
        Draw()
        win.Scroll:SetVerticalScroll(0)
    end
end

-- /kqc flotante: con la última mazmorra que tuvo
function Float.Command()
    if DB().float then Float.Hide() else Float.Show(DB().floatDungeon or DB().dungeon) end
end

function Float.ResetPosition()
    DB().floatPos, DB().floatHeight = nil, nil
    if win then
        Place()
        if #steps > 0 then Float.Fit() end
    end
end

-- /kqc marcar
function Float.ToggleMark()
    DB().floatMark = not DB().floatMark
    wayKey = nil
    Print(DB().floatMark and "cada paso de la lista flotante se marcará también en Zygor, TomTom o el mapa."
        or "la lista flotante ya no marca los pasos en Zygor, TomTom o el mapa. Puedes hacerlo con el clic derecho.")
    if win and win:IsShown() then KeepMark() end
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
-- Avisos y eventos
---------------------------------------------------------------------
-- Según el cliente, el ID va en el primer dato o en el segundo
local function OnAccepted(a, b)
    local id = b or a
    if data and id and data.tasks[id .. ":take"] and DB().floatSound then PlayPing() end
end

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
                     "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "BAG_UPDATE_DELAYED" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then quietUntil = GetTime() + 5 end -- tras cada pantalla de carga
    if event == "PLAYER_LOGIN" then
        quietUntil = GetTime() + 5
        if DB().float then Float.Show(DB().floatDungeon) end
    elseif ns.ready then
        if event == "QUEST_ACCEPTED" and win and win:IsShown() then OnAccepted(a, b) end
        if event == "BAG_UPDATE_DELAYED" and not (win and win:IsShown() and ns.GuideActive()) then return end
        ScheduleRefresh()
    end
end)
