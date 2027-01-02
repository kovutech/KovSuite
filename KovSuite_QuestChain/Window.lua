-- KovSuite - Quest Chain: ventana
-- A la izquierda, las misiones del mapa con buscador; a la derecha, la ficha de la misión
-- elegida: si puedes cogerla, qué te falta, la cadena paso a paso y quién la da.
-- La pestaña Mazmorras la dibuja DungeonView.lua; aquí están la ficha y las listas que abre.
--   /kqc            abre o cierra la ventana
--   /kqc <texto>    busca una misión por nombre, ID o enlace del chat
--   /kqc mazmorra <nombre>   abre una mazmorra o banda
--   /kqc limpiar    abandona las misiones que no son de mazmorra ni llevan a una
--   /kqc flotante   abre o cierra la lista flotante con la ruta de una mazmorra
--   /kqc opciones   opciones de navegación: cómo se ve la lista flotante
--   /kqc flecha     muestra u oculta la flecha de la lista flotante
--   /kqc color      elige el color y la opacidad de la flecha (/kqc color normal los deja como al principio)
--   /kqc marcar     marca también cada paso en Zygor, TomTom o el mapa
--   /kqc sonido     activa o quita el sonido al coger una misión de la lista flotante
--   /kqc escala <60-140>     tamaño de la ventana
--   /kqc minimapa   muestra u oculta el botón de misiones del minimapa
--   /kqc minimapa mazmorras   lo mismo con el botón de mazmorras

local _, ns = ...
local DB, Print = ns.DB, ns.Print

local WIDTH, HEIGHT, LIST_W = 780, 520, 300
local ROW_H, MAX_ROWS = 20, 300

local win, rows, lines = nil, {}, {}
local currentMap, selected, waypointSpot
local history = {}               -- lo que se estaba viendo antes: { id, list }
local mode, currentDungeon = "zone", nil -- "zone" o "dungeon"
local lastInside, wantedDungeon  -- mazmorra en la que estás y la pedida con /kqc
local listKey                    -- lista abierta en la pestaña Mazmorras ("plan" o un apartado)
local Refresh, ShowDetail -- definidas más abajo

local STATES = {
    done      = { icon = "Interface\\RaidFrame\\ReadyCheck-Ready",          color = "ff808080", text = "Completada" },
    ready     = { icon = "Interface\\GossipFrame\\ActiveQuestIcon",         color = "ffffd100", text = "Lista para entregar" },
    active    = { icon = "Interface\\GossipFrame\\IncompleteQuestIcon",     color = "ff66ccff", text = "En tu diario" },
    available = { icon = "Interface\\GossipFrame\\AvailableQuestIcon",      color = "ff33ff33", text = "Disponible" },
    blocked   = { icon = "Interface\\RaidFrame\\ReadyCheck-Waiting",        color = "ffff9933", text = "Te falta algo" },
    never     = { icon = "Interface\\RaidFrame\\ReadyCheck-NotReady",       color = "ffaa5555", text = "No disponible para ti" },
}

local function Icon(state) return "|T" .. STATES[state].icon .. ":14:14|t" end
local function Color(state, text) return "|c" .. STATES[state].color .. text .. "|r" end

---------------------------------------------------------------------
-- Textos de lugares
---------------------------------------------------------------------
local function SpotText(spot)
    if not spot then return nil end
    local zone = spot.zone or ns.MapName(spot.map)
    if spot.x then
        return ("%s (%.1f, %.1f)"):format(zone or "Zona desconocida", spot.x, spot.y)
    end
    return zone
end

local function SourceText(source)
    if source.uses then return source.name .. ": aparece donde estés al usar " .. source.uses end
    local text
    if source.kind == "npc" then
        text = source.name
    elseif source.kind == "object" then
        text = "Objeto del mapa: " .. source.name
    else
        text = "Objeto de inventario: " .. source.name
        if source.from then
            text = text .. (source.from.kind == "npc" and ", lo suelta " or ", está en ") .. source.from.name
            if source.more then text = text .. " y otros" end
        end
    end
    local place = SpotText(source.spot)
    return place and (text .. " |cffaaaaaa· " .. place .. "|r") or text
end

---------------------------------------------------------------------
-- Marca en el mapa
---------------------------------------------------------------------
local function CanMark(spot) return spot and spot.map and spot.x and true or false end

-- Zygor no mira la marca del juego: detecta el Shift+clic en el mapa y crea un punto propio.
-- Se le pide ese mismo punto, con ruta. Devuelve el punto si lo ha puesto.
local function MarkInZygor(map, x, y, title)
    local pointer = ZGV and ZGV.Pointer
    if not (pointer and pointer.SetWaypoint) then return nil end
    local ok, way = pcall(pointer.SetWaypoint, pointer, map, x, y, {
        title = title, type = "manual", cleartype = true, findpath = true,
        onminimap = "always", overworld = true, showonedge = true,
    })
    return ok and way or nil
end

-- ¿Ha perdido Zygor el punto que se le puso? Borra los manuales al cambiar de paso su guía y al hacer clic
-- en uno de sus objetivos, y recicla la tabla del punto para otros. Si ahora va a otro punto manual, lo ha
-- elegido el usuario: no cuenta como perdido.
local function MarkLost(way, spot)
    local pointer = ZGV and ZGV.Pointer
    if not (pointer and pointer.SetWaypoint and pointer.ArrowFrame) then return false end
    local going = pointer.DestinationWaypoint
    local intact = way and way.type == "manual" and way.x == spot.x / 100 and way.y == spot.y / 100
    if going and going.type == "manual" and not (intact and going == way) then return false end
    return not intact or going == nil or going.type == "way"
end

-- quiet: sin avisar en el chat, para las marcas que se ponen solas. Devuelve el punto de Zygor, si lo hay.
local function MarkSpot(spot, title, quiet)
    if not CanMark(spot) then return end
    local Print = quiet and function() end or Print
    local x, y = spot.x / 100, spot.y / 100
    local way = MarkInZygor(spot.map, x, y, title)
    if way then
        Print("marcado en Zygor: " .. title .. ", " .. SpotText(spot))
        return way
    end
    if TomTom and TomTom.AddWaypoint then
        if pcall(TomTom.AddWaypoint, TomTom, spot.map, x, y, { title = title }) then
            Print("marcado en TomTom: " .. title .. ", " .. SpotText(spot))
            return
        end
    end
    if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
        local allowed = true
        if C_Map.CanSetUserWaypointOnMap then
            local ok, can = pcall(C_Map.CanSetUserWaypointOnMap, spot.map)
            allowed = ok and can
        end
        if allowed and pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(spot.map, x, y)) then
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
            end
            Print("marcado en el mapa: " .. title .. ", " .. SpotText(spot))
            return
        end
    end
    Print("no se puede poner la marca en ese mapa. Está en " .. SpotText(spot) .. ".")
end

ns.CanMark, ns.MarkSpot, ns.MarkLost, ns.SourceText = CanMark, MarkSpot, MarkLost, SourceText

---------------------------------------------------------------------
-- Ficha
---------------------------------------------------------------------
local lineCount, lineY = 0, 0

local GUESS_TEXT = {
    both = "Se puede hacer dentro o fuera de la mazmorra.",
    unknown = "No consta dónde se hace: mejor llevarla.",
}

local EITHER_TEXT = {
    first = "Hazla fuera antes de entrar: abre otra de dentro, y así no tienes que entrar dos veces.",
    all = "Puedes ir haciéndola fuera, pero dentro de la mazmorra también se consigue.",
    some = "Puedes ir adelantando una parte fuera, pero dentro de la mazmorra también se consigue.",
}

local function QuestTooltip(owner, id, guess, done)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(ns.Title(id))
    local state, reasons = ns.State(id)
    if done then state = "done" end
    GameTooltip:AddLine(Color(state, STATES[state].text))
    if state ~= "done" then
        for _, reason in ipairs(reasons) do GameTooltip:AddLine(reason.text, 1, 1, 1, true) end
    end
    for _, source in ipairs(ns.Starters(id)) do
        GameTooltip:AddLine("La da: " .. SourceText(source), 1, 0.82, 0, true)
    end
    if mode == "dungeon" then
        for _, text in ipairs(ns.Objectives(id)) do GameTooltip:AddLine(text, 0.8, 0.8, 0.8, true) end
    end
    local either = mode == "dungeon" and not done and ns.Dungeon(currentDungeon) and ns.Either(id, currentDungeon)
    if either and ns.WorkIn(id, currentDungeon) == "outside" then either = "first" end
    if either then GameTooltip:AddLine(EITHER_TEXT[either], 0.45, 0.80, 1, true)
    elseif guess and guess ~= "both" then GameTooltip:AddLine(GUESS_TEXT[guess], 0.8, 0.8, 0.8, true) end
    GameTooltip:AddLine("Clic para ver su ficha", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function GetLine(i)
    if lines[i] then return lines[i] end
    local b = CreateFrame("Button", nil, win.Detail)
    b.Text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.Text:SetPoint("TOPLEFT", 0, -1)
    b.Text:SetJustifyH("LEFT")
    b.Text:SetWordWrap(true)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b:SetScript("OnClick", function(self)
        if self.questID then ShowDetail(self.questID, true)
        elseif self.spot then MarkSpot(self.spot, self.spotTitle) end
    end)
    b:SetScript("OnEnter", function(self)
        if not (self.questID or self.spot) then return end
        if not self.questID then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Clic para marcarlo en el mapa", 1, 1, 1)
            GameTooltip:Show()
            return
        end
        QuestTooltip(self, self.questID, nil, self.done)
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    lines[i] = b
    return b
end

local function AddLine(text, opts)
    opts = opts or {}
    lineCount = lineCount + 1
    local b = GetLine(lineCount)
    local indent = opts.indent or 0
    local width = win.Detail:GetWidth() - indent - 4
    b.questID, b.done = opts.questID, opts.done
    b.spot, b.spotTitle = CanMark(opts.spot) and opts.spot or nil, opts.spotTitle
    b.Text:SetFontObject(opts.font or "GameFontHighlight")
    b.Text:SetWidth(width)
    b.Text:SetText(text)
    b:EnableMouse(opts.questID ~= nil or b.spot ~= nil)
    local height = b.Text:GetStringHeight() + 3
    lineY = lineY + (opts.gap or 0)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", indent, -lineY)
    b:SetSize(width, height)
    b:Show()
    lineY = lineY + height
end

local function Header(text) AddLine(text, { font = "GameFontNormal", gap = 10 }) end

-- Cada línea con coordenadas se marca en el mapa al hacer clic
local function AddSources(sources, none, title)
    if #sources == 0 then AddLine("|cffaaaaaa" .. none .. "|r", { indent = 8 }) return end
    for i, source in ipairs(sources) do
        if i > 6 then
            AddLine(("|cffaaaaaa… y %d más|r"):format(#sources - 6), { indent = 8 })
            break
        end
        AddLine(SourceText(source), { indent = 8, spot = source.spot, spotTitle = title .. ": " .. source.name })
    end
end

local function FirstSpot(sources)
    for _, source in ipairs(sources) do
        if CanMark(source.spot) then return source.spot end
    end
end

local VERDICT = {
    done = "Ya la has completado.",
    ready = "Ya la tienes y está lista para entregar.",
    active = "Ya la tienes en el diario.",
    never = "No puedes coger esta misión.",
}

local function Verdict(state, reasons, info, pending)
    if VERDICT[state] then return VERDICT[state] end
    if state == "available" then
        for _, reason in ipairs(reasons) do
            if reason.kind == "unknown" then return "Quizá puedas cogerla: revisa lo que no se puede comprobar." end
        end
        if info.hasPrerequisites or info.req > 1 then return "Deberías poder cogerla ya." end
        return "No constan requisitos: deberías poder cogerla."
    end
    if pending > 0 then
        return pending == 1 and "Todavía no puedes cogerla: te falta 1 misión previa."
            or ("Todavía no puedes cogerla: te faltan %d misiones previas."):format(pending)
    end
    return "Todavía no puedes cogerla."
end

-- Qué hacer en el paso pendiente: texto y sitio al que ir
local function StepAction(step)
    if step.state == "ready" then
        local to = ns.Finishers(step.id)
        return "Entrégala a: " .. (to[1] and SourceText(to[1]) or "no consta"), FirstSpot(to)
    elseif step.state == "active" then
        return "Complétala: ya la tienes en el diario.", nil
    end
    local from = ns.Starters(step.id)
    return "La da: " .. (from[1] and SourceText(from[1]) or "no consta en los datos"), FirstSpot(from)
end

---------------------------------------------------------------------
-- Preparar la mazmorra
---------------------------------------------------------------------
local function AddLeads(item)
    if #item.leads == 0 then return end
    local names = {}
    for i, id in ipairs(item.leads) do
        if i > 3 then
            names[i] = ("%d más"):format(#item.leads - 3)
            break
        end
        names[i] = "«" .. ns.Title(id) .. "»"
    end
    AddLine("|cffaaaaaaPara llegar a: " .. table.concat(names, ", ") .. "|r", { indent = 26 })
end

local function Muted(text) return "|cffaaaaaa" .. text .. "|r" end

-- Una misión que hay que llevar aceptada al entrar, con lo que falta para cogerla
local function AddCarryItem(item)
    local id, state = item.entry.id, item.state
    AddLine(Icon(state) .. " " .. Color(state, ns.Title(id)), { indent = 8, questID = id })
    if state ~= "active" and state ~= "ready" and #item.before == 0 and not item.obstacle then
        AddLine("|cff33ff33Puedes aceptarla ya.|r", { indent = 26 })
    end
    if #item.before > 0 then
        AddLine(Muted("Cadena que debes completar fuera antes:"), { indent = 26 })
        for i, step in ipairs(item.before) do
            AddLine(("%s %d. %s%s"):format(Icon(step.state), i, Color(step.state, ns.Title(step.id)),
                step.carry and Muted(" (basta con llevarla aceptada)") or ""), { indent = 38, questID = step.id })
        end
    end
    if item.obstacle then AddLine("|cffff9933Todavía no puedes:|r " .. item.obstacle, { indent = 26 }) end
    if item.guess then AddLine(Muted(GUESS_TEXT[item.guess]), { indent = 26 }) end
end

local function RenderPreparation()
    local dungeon = ns.Dungeon(currentDungeon)
    if not dungeon then
        AddLine(ns.dungeonError or "Elige una mazmorra o una banda arriba a la izquierda.", { font = "GameFontNormal" })
        return
    end
    local plan = ns.Prepare(currentDungeon)
    AddLine("Prepárate para " .. dungeon.name, { font = "GameFontNormalLarge" })
    local verdict
    local progress, tooLow = ns.DungeonProgress(currentDungeon), ns.TooLow(currentDungeon)
    if progress.complete then
        verdict = ("|cff33ff33Has completado todas las misiones (%d).|r"):format(progress.done)
    elseif progress.none then
        verdict = Muted("No constan misiones para tu personaje.")
    elseif tooLow then
        verdict = "|cffff9933" .. tooLow .. ".|r"
    elseif plan.low > 0 and plan.pending == 0 then
        verdict = "|cff33ff33" .. (plan.total > 0 and "Puedes entrar: ya llevas todas las que puedes coger ahora."
            or "Puedes entrar: ahora no puedes coger ninguna.") .. "|r " .. ns.LowText(plan) .. "."
    elseif plan.total == 0 then
        verdict = "|cff33ff33No tienes que llevar ninguna misión aceptada para entrar.|r"
    elseif plan.pending == 0 then
        verdict = "|cff33ff33Puedes entrar: ya llevas todas las misiones que se hacen dentro.|r"
    else
        verdict = ("|cffff9933Antes de entrar te %s %d por aceptar%s.|r"):format(plan.pending == 1 and "falta" or "faltan", plan.pending,
            plan.steps > 0 and (" y, para eso, %d por completar fuera"):format(plan.steps) or "")
    end
    AddLine(verdict, { gap = 6 })
    if #plan.unsure > 0 then
        AddLine(Muted(#plan.unsure == 1 and "Hay 1 misión sin datos suficientes: mírala al final."
            or ("Hay %d misiones sin datos suficientes: míralas al final."):format(#plan.unsure)))
    end
    for _, spot in ipairs(dungeon.entrances) do
        AddLine(Muted("Entrada: ") .. SpotText(spot), { spot = spot, spotTitle = "Entrada de " .. dungeon.name })
        if not waypointSpot and CanMark(spot) then
            waypointSpot = { spot = spot, title = "Entrada de " .. dungeon.name }
        end
    end

    local missing, carried, low = {}, {}, {}
    for _, item in ipairs(plan.accept) do
        local list = (item.state == "active" or item.state == "ready") and carried or item.low and low or missing
        list[#list + 1] = item
    end
    if #missing > 0 then
        Header(("Antes de entrar: te falta coger fuera (%d)"):format(#missing))
        for _, item in ipairs(missing) do AddCarryItem(item) end
    end
    if #carried > 0 then
        Header(("Ya las llevas aceptadas (%d de %d)"):format(plan.have, plan.total))
        for _, item in ipairs(carried) do AddCarryItem(item) end
    end
    if #low > 0 then
        Header(("Te falta nivel: no hace falta esperar para entrar (%d)"):format(#low))
        for _, item in ipairs(low) do AddCarryItem(item) end
    end
    if #plan.carried > 0 then
        Header(("También en tu diario: ya no hace falta entrar (%d)"):format(#plan.carried))
        for _, item in ipairs(plan.carried) do
            AddLine(Icon(item.state) .. " " .. Color(item.state, item.title or ns.Title(item.entry.id)),
                { indent = 8, questID = not item.title and item.entry.id or nil })
        end
    end

    if #plan.groups > 0 then
        Header("Por dónde empezar, por zonas")
        for _, group in ipairs(plan.groups) do
            AddLine(("|cffffd100%s|r %s"):format(group.name, Muted("(" .. #group.items .. ")")), { indent = 8, gap = 4 })
            for _, task in ipairs(group.items) do
                AddLine(Icon(task.state) .. " " .. Color(task.state, ns.Title(task.id))
                    .. (task.unsure and Muted(" (quizá: mira su ficha)") or ""), { indent = 16, questID = task.id })
                if task.state ~= "active" then
                    local verb = task.state == "ready" and "Entrégala a: " or "La da: "
                    AddLine(task.source and verb .. SourceText(task.source) or Muted("No consta quién la da."),
                        { indent = 34, spot = task.source and task.source.spot, spotTitle = ns.Title(task.id) })
                end
                AddLeads(task)
            end
        end
    end

    if #plan.inside > 0 then
        Header(("Dentro de la mazmorra (%d)"):format(#plan.inside))
        AddLine(Muted("No las puedes llevar de antes: se cogen dentro, o las abre algo que haces dentro."), { indent = 8 })
        for _, item in ipairs(plan.inside) do
            local id = item.entry.id
            AddLine(Icon(item.state) .. " " .. Color(item.state, ns.Title(id)), { indent = 8, questID = id })
            local source = ns.BestSource(ns.Starters(id))
            AddLine(Muted(item.via and "Después de «" .. ns.Title(item.via) .. "»"
                or source and "Dentro: " .. SourceText(source) or "Se coge dentro."), { indent = 26 })
        end
    end
    if #plan.outside > 0 then
        Header(("Fuera: no hace falta entrar (%d)"):format(#plan.outside))
        for _, item in ipairs(plan.outside) do
            AddLine(Icon(item.state) .. " " .. Color(item.state, ns.Title(item.entry.id)),
                { indent = 8, questID = item.entry.id })
        end
    end
    if #plan.unsure > 0 then
        Header(("No consta si son de dentro o de fuera (%d)"):format(#plan.unsure))
        AddLine(Muted("Los datos no dicen quién las da. Pueden empezar en algo que se consigue dentro."), { indent = 8 })
        for _, item in ipairs(plan.unsure) do
            AddLine(Icon(item.state) .. " " .. Color(item.state, ns.Title(item.entry.id)),
                { indent = 8, questID = item.entry.id })
        end
    end
    AddLine("|cff808080Clic en una misión para ver su ficha, o en quien la da para marcarlo en el mapa. "
        .. "No se cuentan las repetibles ni las de «También te sirven aquí» que no lleves. "
        .. "Datos de QuestieDB, mantenidos por la comunidad: puede faltar alguna misión.|r",
        { font = "GameFontHighlightSmall", gap = 14 })
end

-- Apartados de una mazmorra que se abren como lista
local SECTIONS = {
    outside = { short = "Fuera", title = "Fuera: no hace falta entrar" },
    unsure = { short = "Sin datos", title = "No consta si son de dentro o de fuera",
        text = "Los datos no dicen quién las da. Pueden empezar en algo que se consigue dentro." },
    done = { short = "Completadas", title = "Completadas" },
    repeatable = { short = "Repetibles", title = "Repetibles" },
    related = { short = "También te sirven", title = "También te sirven aquí",
        text = "Son de otra zona o de tu clase, pero tienen algo que hacer en esta mazmorra." },
    never = { short = "No para ti", title = "No disponibles para ti" },
}

local function RenderSection(key)
    AddLine(SECTIONS[key].title, { font = "GameFontNormalLarge" })
    AddLine(Muted(ns.Dungeon(currentDungeon).name .. (SECTIONS[key].text and " · " .. SECTIONS[key].text or "")))
    local found = 0
    for _, section in ipairs((ns.DungeonList(currentDungeon, ""))) do
        if section.key == key then
            for _, item in ipairs(section.items) do
                local id, level = item.entry.id, item.entry.level
                found = found + 1
                AddLine(Icon(item.state) .. " " .. Color(item.state, ns.Title(id))
                    .. (level > 0 and Muted("  nivel " .. level) or ""), { indent = 8, gap = 4, questID = id })
            end
        end
    end
    if found == 0 then
        AddLine(key == "related" and ns.relatedState == "working" and "Buscando…" or "No hay ninguna.", { gap = 8 })
    end
end

local function PhaseText(place, name)
    if place.phase == "accept" then
        return "|cffffd100Se hace dentro de " .. name .. ": llévala aceptada al entrar.|r"
            .. (place.guess and " " .. Muted(GUESS_TEXT[place.guess]) or "")
    elseif place.phase == "inside" then
        return "|cffffd100Misión de dentro de " .. name .. ":|r " .. (place.via
            and "la abre «" .. ns.Title(place.via) .. "»." or "se coge dentro.")
    elseif place.phase == "unsure" then
        return Muted("No consta quién la da: puede empezar dentro de " .. name .. ".")
    elseif place.work == "inside" then
        return "Se hace dentro de " .. name .. "."
    elseif place.work == "other" then
        return "Se hace en otra mazmorra: " .. (place.other or "no consta") .. "."
    end
    return "|cff66ccffSe hace fuera de " .. name .. ": no hace falta entrar.|r"
end

-- En la pestaña Mazmorras, la ficha dice si la misión es de dentro o de fuera
local function PlaceText(id)
    local place = mode == "dungeon" and ns.QuestPlace(id, currentDungeon)
    if not place then return nil end
    local name = ns.Dungeon(currentDungeon).name
    local either = place.phase and ns.Either(id, currentDungeon)
    if either and place.work == "outside" then return "|cff66ccff" .. EITHER_TEXT.first .. "|r" end
    if either == "all" and place.phase ~= "inside" and place.phase ~= "unsure" then
        return "|cff66ccffSe puede hacer dentro o fuera de " .. name .. ".|r"
            .. (place.phase == "accept" and " Llévala aceptada y hazla dentro; si quieres, puedes ir adelantándola fuera." or "")
    end
    local text = PhaseText(place, name)
    return either and text .. " |cff66ccff" .. EITHER_TEXT[either] .. "|r" or text
end

local function RenderDetail()
    lineCount, lineY, waypointSpot = 0, 0, nil
    local id = selected
    win.Mark:SetText(not id and mode == "dungeon" and "Marcar la entrada" or "Marcar siguiente paso")
    win.Mark:SetShown(id ~= nil or listKey == nil or listKey == "plan")
    if not id and listKey == "plan" then
        RenderPreparation()
    elseif not id and listKey then
        RenderSection(listKey)
    elseif not id then
        AddLine("Elige una misión de la lista para ver qué te falta para cogerla.", { font = "GameFontNormal" })
        AddLine("El buscador mira en todo el juego, no solo en este mapa.", { gap = 6 })
    else
        local info, state, reasons = ns.Info(id), ns.State(id)
        local steps = ns.Path(id)
        local pending = 0
        for _, step in ipairs(steps) do
            local carried = step.carry and (step.state == "active" or step.state == "ready")
            if step.id ~= id and not step.done and not carried then pending = pending + 1 end
        end

        AddLine(ns.Title(id), { font = "GameFontNormalLarge" })
        local facts = {}
        if info.level > 0 then facts[#facts + 1] = "Nivel " .. info.level end
        if info.req > 0 then facts[#facts + 1] = "se coge desde el " .. info.req end
        if info.zone then facts[#facts + 1] = info.zone end
        facts[#facts + 1] = "ID " .. id
        AddLine("|cffaaaaaa" .. table.concat(facts, " · ") .. "|r", { font = "GameFontHighlightSmall" })
        AddLine(Icon(state) .. " " .. Color(state, Verdict(state, reasons, info, pending)), { gap = 8 })

        local where = PlaceText(id)
        if where then AddLine(where, { gap = 4 }) end

        if state ~= "done" and #reasons > 0 then
            for _, reason in ipairs(reasons) do
                local prefix = reason.kind == "unknown" and "|cffaaaaaaNo puedo comprobarlo:|r " or "- "
                AddLine(prefix .. reason.text, { indent = 8 })
            end
        end

        if state ~= "done" and state ~= "never" then
            local step = ns.NextStep(steps)
            if step then
                Header("Siguiente paso")
                AddLine(Icon(step.state) .. " " .. ns.Title(step.id),
                    { indent = 8, questID = step.id ~= id and step.id or nil })
                local action, spot = StepAction(step)
                AddLine(action, { indent = 26 })
                waypointSpot = spot and { spot = spot, title = ns.Title(step.id) } or nil
                if step.id ~= id and (step.state == "blocked" or step.state == "never") then
                    local _, why = ns.State(step.id)
                    for _, reason in ipairs(why) do AddLine("- " .. reason.text, { indent = 26 }) end
                end
            end
        end

        if #steps > 1 then
            Header("Cadena hasta esta misión")
            for i, step in ipairs(steps) do
                local text = ("%s %d. %s"):format(Icon(step.state), i, Color(step.state, ns.Title(step.id)))
                if step.id == id then text = text .. "  |cffffd100← esta|r" end
                if step.carry then text = text .. " |cffaaaaaa(hay que haberla cogido)|r" end
                local place = mode == "dungeon" and ns.QuestPlace(step.id, currentDungeon)
                if place then
                    text = text .. Muted(place.work == "inside" and " · dentro"
                        or place.work == "other" and " · en otra mazmorra" or " · fuera")
                end
                AddLine(text, { indent = 8, questID = step.id ~= id and step.id or nil, done = step.done })
                if step.alternatives and not step.done then
                    for _, other in ipairs(step.alternatives) do
                        AddLine("|cffaaaaaao bien:|r " .. ns.Title(other), { indent = 40, questID = other })
                    end
                end
            end
        elseif state ~= "done" then
            AddLine("|cffaaaaaaNo consta ninguna misión previa.|r", { gap = 8 })
        end

        Header("Quién la da")
        AddSources(ns.Starters(id), "No consta en los datos.", ns.Title(id))
        Header("Dónde se entrega")
        AddSources(ns.Finishers(id), "No consta en los datos.", ns.Title(id))

        local objectives = ns.Objectives(id)
        if #objectives > 0 then
            Header("Objetivo")
            for _, text in ipairs(objectives) do AddLine(text, { indent = 8 }) end
        end
        local howTo = ns.HowTo(id)
        if howTo then
            Header("Cómo se hace")
            for i, step in ipairs(howTo) do
                AddLine((step.done and "|cff55cc55" or "") .. i .. ". " .. step.text .. (step.done and " (hecho)|r" or ""), { indent = 8 })
            end
        end
        if info.next then
            Header("Después viene")
            AddLine(Icon((ns.State(info.next))) .. " " .. ns.Title(info.next), { indent = 8, questID = info.next })
        end
        AddLine("|cff808080Datos de QuestieDB, mantenidos por la comunidad: puede faltar algún requisito.|r",
            { font = "GameFontHighlightSmall", gap = 14 })
    end
    for i = lineCount + 1, #lines do lines[i]:Hide(); lines[i].questID, lines[i].spot = nil, nil end
    win.Detail:SetHeight(math.max(lineY + 10, 1))
    win.Mark:SetEnabled(waypointSpot ~= nil)
    win.Back:SetEnabled(mode == "dungeon" or #history > 0)
end

ShowDetail = function(id, remember, list)
    if remember and (selected or listKey) and selected ~= id then
        history[#history + 1] = { id = selected, list = listKey }
    end
    selected, listKey = id, list
    GameTooltip:Hide()
    win.DetailScroll:SetVerticalScroll(0)
    Refresh()
end

---------------------------------------------------------------------
-- Lista
---------------------------------------------------------------------
local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Button", nil, win.List)
    r:SetSize(LIST_W - 34, ROW_H)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    r.Selected = r:CreateTexture(nil, "BACKGROUND")
    r.Selected:SetAllPoints()
    r.Selected:SetColorTexture(1, 0.82, 0, 0.18)
    r.Icon = r:CreateTexture(nil, "ARTWORK")
    r.Icon:SetSize(14, 14)
    r.Icon:SetPoint("LEFT", 2, 0)
    r.Level = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.Level:SetPoint("RIGHT", -4, 0)
    r.Name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 5, 0)
    r.Name:SetPoint("RIGHT", r.Level, "LEFT", -4, 0)
    r.Name:SetJustifyH("LEFT")
    r.Name:SetWordWrap(false)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    r:SetScript("OnClick", function(self)
        wipe(history)
        ShowDetail(self.questID)
    end)
    rows[i] = r
    return r
end

local function FillQuestRow(r, item)
    r.questID = item.entry.id
    r.Icon:SetTexture(STATES[item.state].icon)
    r.Name:SetText(Color(item.state, ns.Title(item.entry.id)))
    r.Level:SetText(item.entry.level > 0 and tostring(item.entry.level) or "")
    r.Selected:SetShown(item.entry.id == selected)
    r:Show()
end

local function RenderList()
    local text = strtrim(win.Search:GetText() or "")
    local list, hidden = ns.List(currentMap, text)
    local shown = math.min(#list, MAX_ROWS)
    for i = 1, shown do
        FillQuestRow(GetRow(i), list[i])
    end
    for i = shown + 1, #rows do rows[i]:Hide() end
    win.List:SetHeight(math.max(shown * ROW_H, 1))

    win.Zone:SetText(ns.MapName(currentMap) or "Zona desconocida")
    if #list > shown then
        win.Count:SetText(("Se muestran %d de %d: escribe algo más."):format(shown, #list))
    elseif #list == 0 then
        win.Count:SetText(hidden > 0 and ("Hay %d ocultas por los filtros de arriba."):format(hidden)
            or text ~= "" and "Ninguna misión coincide." or "No constan misiones en este mapa.")
    else
        win.Count:SetText((#list == 1 and "1 misión" or ("%d misiones"):format(#list)) .. (text ~= "" and " en todo el juego" or ""))
    end
    return list
end

---------------------------------------------------------------------
-- Mapa que se está viendo
---------------------------------------------------------------------
-- Sube al mapa superior si estás en uno sin misiones (una cueva, un edificio…)
local function UsefulMap(map)
    local try = map
    for _ = 1, 4 do
        if not try or try == 0 then break end
        if ns.MapHasQuests(try) then return try end
        local ok, info = pcall(C_Map.GetMapInfo, try)
        try = ok and info and info.parentMapID or nil
    end
    return map
end

local lastWorldMap, lastPlayerMap

local function SetMap(map)
    if not map then return end
    map = UsefulMap(map)
    if map == currentMap then return end
    currentMap = map
    win.ListScroll:SetVerticalScroll(0)
    Refresh()
end

-- Sigue al mapa del mundo si está abierto y, si no, al personaje cuando cambia de zona
local function FollowMap()
    if WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetMapID then
        local map = WorldMapFrame:GetMapID()
        if map and map ~= lastWorldMap then
            lastWorldMap = map
            SetMap(map)
        end
        return
    end
    lastWorldMap = nil
    local map = ns.PlayerMap()
    if map and map ~= lastPlayerMap then
        lastPlayerMap = map
        SetMap(map)
    end
end

---------------------------------------------------------------------
-- Pestañas y elección de mazmorra
---------------------------------------------------------------------
-- Sin ID vuelve a las tarjetas
local function SelectDungeon(id)
    currentDungeon = id
    DB().dungeon = id or DB().dungeon
    selected, listKey = nil, nil
    wipe(history)
    GameTooltip:Hide()
    Refresh()
end

-- Al entrar en una mazmorra se elige sola; después puedes mirar otra sin que te la cambie
local function FollowDungeon()
    local id = ns.CurrentDungeon()
    if id == lastInside then return end
    lastInside = id
    if id and id ~= currentDungeon then SelectDungeon(id) end
end

local function SetMode(new)
    if new == mode then return end
    mode, selected, listKey = new, nil, nil
    wipe(history)
    win.Search:SetText("")
    win.ListScroll:SetVerticalScroll(0)
    win.DetailScroll:SetVerticalScroll(0)
    Refresh()
end

-- La posición se guarda en unidades de la pantalla, para que no dependa de la escala
local function PlaceWindow()
    local pos, scale = DB().pos, win:GetScale()
    win:ClearAllPoints()
    if type(pos) == "table" and pos[1] then
        win:SetPoint(pos[1], UIParent, pos[2], (pos[3] or 0) / scale, (pos[4] or 0) / scale)
    else
        win:SetPoint("CENTER")
    end
end

-- Cada pestaña tiene su tamaño. Si no cabe en la pantalla, se reduce.
local shownWidth, shownScale
local function ApplySize()
    local width, height = WIDTH, HEIGHT
    if mode == "dungeon" then width, height = ns.View.WIDTH, ns.View.HEIGHT end
    local scale = math.min(DB().scale or 1, (UIParent:GetWidth() - 20) / width, (UIParent:GetHeight() - 20) / height)
    if width == shownWidth and scale == shownScale then return end
    shownWidth, shownScale = width, scale
    win:SetSize(width, height)
    win:SetScale(scale)
    PlaceWindow()

    local dungeon = mode == "dungeon"
    win.Detail:SetWidth(dungeon and width - 76 or width - LIST_W - 64)
    win.DetailScroll:ClearAllPoints()
    win.DetailScroll:SetPoint("TOPLEFT", dungeon and 24 or LIST_W + 22, dungeon and -46 or -36)
    win.DetailScroll:SetPoint("BOTTOMRIGHT", -36, 40)
    win.Back:ClearAllPoints()
    win.Back:SetPoint("BOTTOMLEFT", dungeon and 20 or LIST_W + 20, 10)
    win.Back:SetText(dungeon and "Volver" or "Atrás")
end

local function SetScale(value)
    DB().scale = math.max(0.6, math.min(1.4, math.floor(value * 20 + 0.5) / 20))
    ApplySize()
end

local function UpdateMode()
    local dungeon = mode == "dungeon"
    ApplySize()
    win.TabZone:SetEnabled(dungeon)
    win.TabDungeon:SetEnabled(not dungeon)
    win.ZoneBody:SetShown(not dungeon)
    if dungeon then
        ns.StartRelated()
        if wantedDungeon then
            local id = ns.FindDungeon(wantedDungeon)
            if id then
                currentDungeon, DB().dungeon = id, id
                lastInside = ns.CurrentDungeon()
            else
                Print("no encuentro ninguna mazmorra o banda con «" .. wantedDungeon .. "».")
            end
            wantedDungeon = nil
        end
        if not ns.Dungeon(currentDungeon) then
            local here = ns.CurrentDungeon()
            -- dentro de una se abre esa, salvo que hayas pedido ver las demás
            currentDungeon = here ~= lastInside and here or nil
            lastInside = here
        end
    end
    local sheet = not dungeon or selected ~= nil or listKey ~= nil
    win.Sheet:SetShown(sheet)
    win.DungeonBody:SetShown(not sheet)
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
Refresh = function()
    if not (win and win:IsShown()) then return end
    if ns.error or not ns.ready then
        win.Loading:SetText(ns.error or ("Preparando la lista de misiones… %d %%"):format(ns.progress * 100))
        win.Loading:Show()
        win.Body:Hide()
        return
    end
    win.Loading:Hide()
    win.Body:Show()
    ns.ClearCache()
    UpdateMode()
    if mode == "dungeon" then
        if selected or listKey then RenderDetail() else ns.View.Render(currentDungeon) end
        return
    end
    if not currentMap then currentMap = UsefulMap(ns.PlayerMap()) end
    local list = RenderList()
    if win.pickFirst then
        win.pickFirst = nil
        if list[1] then
            selected = list[1].entry.id
            RenderList()
        end
    end
    RenderDetail()
end

local pending = false
local function ScheduleRefresh()
    if pending or not (win and win:IsShown()) then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        Refresh()
    end)
end

ns.OnIndexProgress = function() Refresh() end
ns.OnRelatedReady = ScheduleRefresh

local function MakeCheck(label, key, tooltip)
    local c = CreateFrame("CheckButton", nil, win.ZoneBody, "UICheckButtonTemplate")
    c:SetSize(22, 22)
    c:SetChecked(DB()[key])
    local text = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", c, "RIGHT", 1, 0)
    text:SetText(label)
    c:SetScript("OnClick", function(self)
        DB()[key] = self:GetChecked() and true or false
        Refresh()
    end)
    c:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(tooltip, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return c
end

local function MakeButton(parent, label, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    return b
end

local function MakeScroll(parent, width)
    local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(width, 1)
    scroll:SetScrollChild(child)
    return scroll, child
end

local function CreateWindow()
    if win then return end
    local f = CreateFrame("Frame", "KovSuiteQuestChainFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win = f
    f:Hide()
    f:SetSize(WIDTH, HEIGHT)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint(1)
        local scale = self:GetScale()
        DB().pos = { point, relPoint, x * scale, y * scale }
    end)
    f:SetPoint("CENTER")
    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.07, 0.96)
    else
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.05, 0.07, 0.96)
    end
    tinsert(UISpecialFrames, "KovSuiteQuestChainFrame") -- se cierra con Escape

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -11)
    title:SetText("Misiones: qué te falta para cogerlas")
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    f.Loading = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.Loading:SetPoint("CENTER")
    f.Loading:SetWidth(WIDTH - 80)

    f.Body = CreateFrame("Frame", nil, f)
    f.Body:SetAllPoints()
    for _, key in ipairs({ "ZoneBody", "Sheet", "DungeonBody" }) do
        f[key] = CreateFrame("Frame", nil, f.Body)
        f[key]:SetAllPoints()
    end

    -- izquierda
    f.Zone = f.ZoneBody:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.Zone:SetPoint("TOPLEFT", 14, -36)
    f.Zone:SetWidth(LIST_W - 90)
    f.Zone:SetJustifyH("LEFT")
    f.Zone:SetWordWrap(false)
    local mine = MakeButton(f.ZoneBody, "Mi zona", 72, function()
        win.Search:SetText("")
        SetMap(ns.PlayerMap())
    end)
    mine:SetPoint("TOPLEFT", LIST_W - 66, -33)
    f.Mine = mine

    f.TabDungeon = MakeButton(f.Body, "Mazmorras", 96, function() SetMode("dungeon") end)
    f.TabDungeon:SetPoint("TOPRIGHT", -38, -7)
    f.TabZone = MakeButton(f.Body, "Zona", 70, function() SetMode("zone") end)
    f.TabZone:SetPoint("RIGHT", f.TabDungeon, "LEFT", -4, 0)
    local bigger = MakeButton(f.Body, "+", 24, function() SetScale((DB().scale or 1) + 0.1) end)
    bigger:SetPoint("RIGHT", f.TabZone, "LEFT", -12, 0)
    local smaller = MakeButton(f.Body, "-", 24, function() SetScale((DB().scale or 1) - 0.1) end)
    smaller:SetPoint("RIGHT", bigger, "LEFT", -2, 0)
    for _, b in ipairs({ bigger, smaller }) do
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self == bigger and "Ventana más grande" or "Ventana más pequeña", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    f.Search = CreateFrame("EditBox", nil, f.ZoneBody, "SearchBoxTemplate")
    f.Search:SetSize(LIST_W - 14, 20)
    f.Search:SetPoint("TOPLEFT", 20, -60)
    f.Search:SetAutoFocus(false)
    if f.Search.Instructions then f.Search.Instructions:SetText("Buscar en todo el juego") end
    f.Search:HookScript("OnTextChanged", ScheduleRefresh)
    f.Search:SetScript("OnEnterPressed", f.Search.ClearFocus)

    local hide = MakeCheck("Ocultar hechas", "hideDone", "Quita de la lista las misiones que ya has completado.")
    hide:SetPoint("TOPLEFT", 12, -83)
    local only = MakeCheck("Solo las mías", "onlyMine", "Quita de la lista las misiones de otras razas, clases o de la otra facción.")
    only:SetPoint("TOPLEFT", 150, -83)

    f.ListScroll, f.List = MakeScroll(f.ZoneBody, LIST_W - 34)
    f.ListScroll:SetPoint("TOPLEFT", 14, -110)
    f.ListScroll:SetPoint("BOTTOMRIGHT", f.ZoneBody, "BOTTOMLEFT", LIST_W - 18, 32)
    f.Count = f.ZoneBody:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.Count:SetPoint("BOTTOMLEFT", 14, 13)

    -- derecha
    f.DetailScroll, f.Detail = MakeScroll(f.Sheet, WIDTH - LIST_W - 64)
    f.Back = MakeButton(f.Sheet, "Atrás", 80, function()
        local last = table.remove(history) or {}
        ShowDetail(last.id, false, last.list)
    end)
    f.Mark = MakeButton(f.Sheet, "Marcar siguiente paso", 170, function()
        if waypointSpot then MarkSpot(waypointSpot.spot, waypointSpot.title) end
    end)
    f.Mark:SetPoint("BOTTOMRIGHT", -14, 10)

    ns.ui = {
        CanMark = CanMark, MarkSpot = MarkSpot, QuestTooltip = QuestTooltip, SECTIONS = SECTIONS,
        SelectDungeon = SelectDungeon,
        ShowQuest = function(id) ShowDetail(id, true) end,
        ShowList = function(key) ShowDetail(nil, true, key) end,
    }
    ns.View.Create(f.DungeonBody)

    local elapsed = 0
    f:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.5 then return end
        elapsed = 0
        if not ns.ready then return end
        if mode == "dungeon" then FollowDungeon() else FollowMap() end
    end)
end

local function Open()
    CreateWindow()
    win:Show()
    ns.Start()
    Refresh()
end

-- Usado por /kqc y por los botones del minimapa, que piden su pestaña ("zone" o "dungeon").
-- Si la ventana está abierta en la otra pestaña, cambia a la pedida en vez de cerrarse.
function ns.Toggle(wanted)
    if win and win:IsShown() and (not wanted or wanted == mode) then
        win:Hide()
        return
    end
    CreateWindow()
    if wanted then SetMode(wanted) end
    if not win:IsShown() then Open() end
end

---------------------------------------------------------------------
-- Eventos
---------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
                     "PLAYER_LEVEL_UP", "UPDATE_FACTION", "SKILL_LINES_CHANGED", "QUEST_DATA_LOAD_RESULT" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, questID, success)
    if not ns.ready then return end
    if event == "QUEST_DATA_LOAD_RESULT" then
        if success and ns.OnQuestDataLoaded(questID) then ScheduleRefresh() end
    else
        ScheduleRefresh()
    end
end)

---------------------------------------------------------------------
-- Comando
---------------------------------------------------------------------
SLASH_KOVSUITEQUESTCHAIN1 = "/kqc"
SlashCmdList.KOVSUITEQUESTCHAIN = function(msg)
    msg = strtrim(msg or "")
    if msg == "" then
        ns.Toggle()
    elseif msg:lower() == "ayuda" or msg:lower() == "help" then
        Print("comandos:")
        print("  /kqc - abre o cierra la ventana de misiones")
        print("  /kqc <texto> - busca una misión por nombre, ID o enlace del chat")
        print("  /kqc mazmorra <nombre> - prepara una mazmorra o banda y enseña sus misiones")
        print("  /kqc limpiar - revisa el diario y abandona las misiones que no son de mazmorra ni llevan a una")
        print("  /kqc flotante - abre o cierra la lista flotante con la ruta de una mazmorra")
        print("  /kqc opciones - opciones de navegación: cómo se ve la lista flotante y si se comparte el progreso en grupo")
        print("  /kqc aviso - enseña de nuevo el aviso de que ya puedes entrar en la mazmorra de la lista flotante")
        print("  /kqc grupo - comprueba si llegan los mensajes de tu grupo")
        print("  /kqc flecha - muestra u oculta la flecha que lleva al paso actual")
        print("  /kqc color - elige el color y la opacidad de la flecha; /kqc color normal los deja como al principio")
        print("  /kqc marcar - marca también cada paso en Zygor, TomTom o el mapa")
        print("  /kqc comparar - compara las formas de llegar al paso actual de la lista flotante")
        print("  /kqc viajes - lo que ha aprendido de la velocidad de este personaje; /kqc viajes borrar lo olvida")
        print("  /kqc sonido - activa o quita el sonido al coger una misión de la lista flotante")
        print("  /kqc minimapa - muestra u oculta el botón de misiones del minimapa")
        print("  /kqc minimapa mazmorras - muestra u oculta el botón de mazmorras")
        print("  /kqc escala <60-140> - cambia el tamaño de la ventana")
        print("  /kqc recolocar - devuelve las ventanas a su sitio")
    elseif msg:lower() == "minimapa" then
        DB().minimap = not DB().minimap
        ns.UpdateMinimapButton()
        Print(DB().minimap and "botón del minimapa visible." or "botón del minimapa oculto. /kqc minimapa lo recupera.")
    elseif msg:lower() == "minimapa mazmorras" then
        DB().dungeonMinimap = not DB().dungeonMinimap
        ns.UpdateMinimapButton()
        Print(DB().dungeonMinimap and "botón de mazmorras visible."
            or "botón de mazmorras oculto. /kqc minimapa mazmorras lo recupera.")
    elseif msg:lower() == "limpiar" then
        ns.Clean.Toggle()
    elseif msg:lower() == "flotante" then
        ns.Float.Command()
    elseif msg:lower() == "opciones" then
        ns.Options.Toggle()
    elseif msg:lower() == "aviso" then
        ns.Ready.Show()
    elseif msg:lower() == "grupo" then
        ns.Group.Report()
    elseif msg:lower() == "comparar" then
        ns.Compare.Toggle()
    elseif msg:lower() == "viajes" then
        local t = ns.Travel.Learned()
        Print("lo aprendido de los viajes de este personaje:")
        print(t.flies + t.trips > 0 and ("  Vuelos: %.1f m/s (de serie, %d) · vuelos medidos: %d · trayectos con su tiempo exacto: %d"):format(
            t.fly, t.base, t.flies, t.trips) or ("  Vuelos: ninguno medido todavía; se usan %d m/s"):format(t.base))
        print(t.mount and ("  Montura: %.1f m/s, de los que aprovecha el %d %% · tramos medidos: %d"):format(
            t.mount, t.pace * 100 + 0.5, t.paces) or "  Montura: sin medir; monta una vez")
    elseif msg:lower() == "viajes borrar" then
        ns.Travel.Forget()
        Print("olvidado lo aprendido de los viajes de este personaje.")
    elseif msg:lower() == "sonido" then
        ns.Float.ToggleSound()
    elseif msg:lower() == "color" then
        ns.Arrow.PickColor()
    elseif msg:lower() == "color normal" then
        ns.Arrow.ResetLook()
    elseif msg:lower() == "flecha" then
        ns.Arrow.Toggle()
    elseif msg:lower() == "marcar" then
        ns.Float.ToggleMark()
    elseif msg:lower() == "recolocar" then
        DB().pos = nil
        ns.Float.ResetPosition()
        ns.Arrow.ResetPosition()
        ns.Compare.ResetPosition()
        ns.Options.ResetPosition()
        if win then PlaceWindow() end
    elseif msg:lower():match("^escala") then
        local value = tonumber(msg:match("%d+"))
        if not value then Print("escribe un tamaño entre 60 y 140, por ejemplo: /kqc escala 90") return end
        CreateWindow()
        SetScale(value / 100)
        Print(("tamaño de la ventana: %d %%."):format(DB().scale * 100 + 0.5))
    else
        local command, name = msg:match("^(%S+)%s*(.*)$")
        command = command:lower()
        if command == "mazmorra" or command == "banda" then
            CreateWindow()
            SetMode("dungeon")
            selected, listKey, wantedDungeon = nil, nil, name ~= "" and name or nil
            wipe(history)
            Open()
            return
        end
        local text = msg:match("quest:(%d+)") or msg
        CreateWindow()
        SetMode("zone")
        win.Search:SetText(text)
        win.pickFirst = true
        wipe(history)
        Open()
    end
end
