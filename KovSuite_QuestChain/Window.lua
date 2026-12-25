-- KovSuite - Quest Chain: ventana
-- A la izquierda, las misiones del mapa con buscador; a la derecha, la ficha de la misión
-- elegida: si puedes cogerla, qué te falta, la cadena paso a paso y quién la da.
--   /kqc            abre o cierra la ventana
--   /kqc <texto>    busca una misión por nombre, ID o enlace del chat
--   /kqc minimapa   muestra u oculta el botón del minimapa

local _, ns = ...
local DB, Print = ns.DB, ns.Print

local WIDTH, HEIGHT, LIST_W = 780, 520, 300
local ROW_H, MAX_ROWS = 20, 300

local win, rows, lines = nil, {}, {}
local currentMap, selected, waypointSpot
local history = {}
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

local function MarkSpot(spot, title)
    if not CanMark(spot) then return end
    local x, y = spot.x / 100, spot.y / 100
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

---------------------------------------------------------------------
-- Ficha
---------------------------------------------------------------------
local lineCount, lineY = 0, 0

local function GetLine(i)
    if lines[i] then return lines[i] end
    local b = CreateFrame("Button", nil, win.Detail)
    b.Text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.Text:SetPoint("TOPLEFT", 0, -1)
    b.Text:SetJustifyH("LEFT")
    b.Text:SetWordWrap(true)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b:SetScript("OnClick", function(self)
        if self.questID then ShowDetail(self.questID, true) end
    end)
    b:SetScript("OnEnter", function(self)
        if not self.questID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(ns.Title(self.questID))
        local state, reasons = ns.State(self.questID)
        if self.done then state = "done" end
        GameTooltip:AddLine(Color(state, STATES[state].text))
        if state ~= "done" then
            for _, reason in ipairs(reasons) do GameTooltip:AddLine(reason.text, 1, 1, 1, true) end
        end
        for _, source in ipairs(ns.Starters(self.questID)) do
            GameTooltip:AddLine("La da: " .. SourceText(source), 1, 0.82, 0, true)
        end
        GameTooltip:AddLine("Clic para ver su ficha", 0.6, 0.6, 0.6)
        GameTooltip:Show()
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
    b.Text:SetFontObject(opts.font or "GameFontHighlight")
    b.Text:SetWidth(width)
    b.Text:SetText(text)
    b:EnableMouse(opts.questID ~= nil)
    local height = b.Text:GetStringHeight() + 3
    lineY = lineY + (opts.gap or 0)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", indent, -lineY)
    b:SetSize(width, height)
    b:Show()
    lineY = lineY + height
end

local function Header(text) AddLine(text, { font = "GameFontNormal", gap = 10 }) end

local function AddSources(sources, none)
    if #sources == 0 then AddLine("|cffaaaaaa" .. none .. "|r", { indent = 8 }) return end
    for i, source in ipairs(sources) do
        if i > 6 then
            AddLine(("|cffaaaaaa… y %d más|r"):format(#sources - 6), { indent = 8 })
            break
        end
        AddLine(SourceText(source), { indent = 8 })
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

local function RenderDetail()
    lineCount, lineY, waypointSpot = 0, 0, nil
    local id = selected
    if not id then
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
        AddSources(ns.Starters(id), "No consta en los datos.")
        Header("Dónde se entrega")
        AddSources(ns.Finishers(id), "No consta en los datos.")

        local objectives = ns.Objectives(id)
        if #objectives > 0 then
            Header("Objetivo")
            for _, text in ipairs(objectives) do AddLine(text, { indent = 8 }) end
        end
        if info.next then
            Header("Después viene")
            AddLine(Icon((ns.State(info.next))) .. " " .. ns.Title(info.next), { indent = 8, questID = info.next })
        end
        AddLine("|cff808080Datos de QuestieDB, mantenidos por la comunidad: puede faltar algún requisito.|r",
            { font = "GameFontHighlightSmall", gap = 14 })
    end
    for i = lineCount + 1, #lines do lines[i]:Hide(); lines[i].questID = nil end
    win.Detail:SetHeight(math.max(lineY + 10, 1))
    win.Mark:SetEnabled(waypointSpot ~= nil)
    win.Back:SetEnabled(#history > 0)
end

ShowDetail = function(id, remember)
    if remember and selected and selected ~= id then history[#history + 1] = selected end
    selected = id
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

local function RenderList()
    local text = strtrim(win.Search:GetText() or "")
    local list, hidden = ns.List(currentMap, text)
    local shown = math.min(#list, MAX_ROWS)
    for i = 1, shown do
        local item, r = list[i], GetRow(i)
        r.questID = item.entry.id
        r.Icon:SetTexture(STATES[item.state].icon)
        r.Name:SetText(Color(item.state, ns.Title(item.entry.id)))
        r.Level:SetText(item.entry.level > 0 and tostring(item.entry.level) or "")
        r.Selected:SetShown(item.entry.id == selected)
        r:Show()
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

local function MakeCheck(label, key, tooltip)
    local c = CreateFrame("CheckButton", nil, win.Body, "UICheckButtonTemplate")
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

local function MakeButton(label, width, onClick)
    local b = CreateFrame("Button", nil, win.Body, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    return b
end

local function MakeScroll(width)
    local scroll = CreateFrame("ScrollFrame", nil, win.Body, "UIPanelScrollFrameTemplate")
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
        DB().pos = { point, relPoint, x, y }
    end)
    local pos = DB().pos
    if type(pos) == "table" and pos[1] then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("CENTER")
    end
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

    -- izquierda
    f.Zone = f.Body:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.Zone:SetPoint("TOPLEFT", 14, -36)
    f.Zone:SetWidth(LIST_W - 90)
    f.Zone:SetJustifyH("LEFT")
    f.Zone:SetWordWrap(false)
    local mine = MakeButton("Mi zona", 72, function()
        win.Search:SetText("")
        SetMap(ns.PlayerMap())
    end)
    mine:SetPoint("TOPLEFT", LIST_W - 66, -33)

    f.Search = CreateFrame("EditBox", nil, f.Body, "SearchBoxTemplate")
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

    f.ListScroll, f.List = MakeScroll(LIST_W - 34)
    f.ListScroll:SetPoint("TOPLEFT", 14, -110)
    f.ListScroll:SetPoint("BOTTOMRIGHT", f.Body, "BOTTOMLEFT", LIST_W - 18, 32)
    f.Count = f.Body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.Count:SetPoint("BOTTOMLEFT", 14, 13)

    -- derecha
    local detailWidth = WIDTH - LIST_W - 64
    f.DetailScroll, f.Detail = MakeScroll(detailWidth)
    f.DetailScroll:SetPoint("TOPLEFT", LIST_W + 22, -36)
    f.DetailScroll:SetPoint("BOTTOMRIGHT", -36, 40)
    f.Back = MakeButton("Atrás", 80, function()
        local id = table.remove(history)
        if id then ShowDetail(id) end
    end)
    f.Back:SetPoint("BOTTOMLEFT", LIST_W + 20, 10)
    f.Mark = MakeButton("Marcar siguiente paso", 170, function()
        if waypointSpot then MarkSpot(waypointSpot.spot, waypointSpot.title) end
    end)
    f.Mark:SetPoint("BOTTOMRIGHT", -14, 10)

    local elapsed = 0
    f:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.5 then return end
        elapsed = 0
        if ns.ready then FollowMap() end
    end)
end

local function Open()
    CreateWindow()
    win:Show()
    ns.Start()
    Refresh()
end

-- Usado por /kqc y por el botón del minimapa
function ns.Toggle()
    if win and win:IsShown() then win:Hide() else Open() end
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
        print("  /kqc minimapa - muestra u oculta el botón del minimapa")
        print("  /kqc recolocar - devuelve la ventana al centro")
    elseif msg:lower() == "minimapa" then
        DB().minimap = not DB().minimap
        ns.UpdateMinimapButton()
        Print(DB().minimap and "botón del minimapa visible." or "botón del minimapa oculto. /kqc minimapa lo recupera.")
    elseif msg:lower() == "recolocar" then
        DB().pos = nil
        if win then win:ClearAllPoints(); win:SetPoint("CENTER") end
    else
        local text = msg:match("quest:(%d+)") or msg
        CreateWindow()
        win.Search:SetText(text)
        win.pickFirst = true
        wipe(history)
        Open()
    end
end
