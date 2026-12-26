-- KovSuite - Quest Chain: ventana «Limpiar diario»
-- A la izquierda lo que se borra, a la derecha lo que se queda y por qué. Nada se borra sin
-- confirmar; después enseña lo borrado y quién lo da, por si se quiere volver a coger.

local _, ns = ...
local Clean = ns.Clean
local S = KovSuite.Style
local C = S.COLORS

local WIDTH, HEIGHT, HEAD_TOP, HEAD_H, FOOT_H = 860, 640, 32, 76, 56
local COL_W = (WIDTH - 42) / 2
local CARD_W, CARD_H = COL_W - 26, 46
local WHITE, DARK = { 1, 1, 1 }, { 0.23, 0.15, 0.11 }

local TAGS = {
    saved = { "Salvada", C.green }, dungeon = { "Mazmorra", C.blue }, raid = { "Banda", { 0.35, 0.16, 0.39 } },
    chain = { "Cadena", C.brown }, ready = { "Lista", C.green }, unknown = { "Sin datos", { 0.36, 0.29, 0.24 } },
}

local win
local step = "review"    -- review | ask | run | done
local plan, asked, removed, problem
local Render

local function Quests(n) return n == 1 and "1 misión" or n .. " misiones" end

local function CreateColumn(x, color)
    local col = CreateFrame("Frame", nil, win)
    col:SetPoint("TOPLEFT", x, -(HEAD_TOP + HEAD_H + 10))
    col:SetSize(COL_W, HEIGHT - HEAD_TOP - HEAD_H - 10 - FOOT_H - 8)
    col.Title = S.Text(col, "GameFontNormalLarge")
    col.Title:SetPoint("TOPLEFT", 0, 0)
    col.Title:SetTextColor(color[1], color[2], color[3])
    col.Note = S.Text(col, "GameFontHighlightSmall")
    col.Note:SetPoint("TOPRIGHT", -26, -4)
    col.Scroll, col.List = S.Scroll(col, CARD_W)
    col.Scroll:SetPoint("TOPLEFT", 0, -24)
    col.Scroll:SetPoint("BOTTOMRIGHT", -26, 0)
    col.Empty = S.Text(col, "GameFontHighlight", CARD_W - 10)
    col.Empty:SetPoint("TOPLEFT", 4, -34)
    col.cards = {}
    return col
end

local function GetCard(col, i)
    if col.cards[i] then return col.cards[i] end
    local c = CreateFrame("Button", nil, col.List)
    c:SetSize(CARD_W, CARD_H)
    c:SetPoint("TOPLEFT", 0, -(i - 1) * (CARD_H + 5))
    c.Fill = S.Block(c, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3])
    c.Fill:SetAllPoints()
    c.Title = S.Text(c, "GameFontNormal", CARD_W - 112, C.ink, 1)
    c.Title:SetPoint("TOPLEFT", 9, -7)
    c.Sub = S.Text(c, "GameFontNormalSmall", CARD_W - 112, C.inkSoft, 1)
    c.Sub:SetPoint("TOPLEFT", 9, -26)
    c.TagBack = S.Block(c, "BORDER", 1, 1, 1)
    c.TagBack:SetPoint("RIGHT", -8, 0)
    c.Tag = S.Text(c, "GameFontHighlightSmall")
    c.Tag:SetPoint("CENTER", c.TagBack)
    c.Action = S.FlatButton(c, 84, 28)
    c.Action:SetPoint("RIGHT", -8, 0)
    c.Action:SetScript("OnClick", function()
        Clean.Save(c.quest.id, c.quest.key ~= "saved")
        step = "review"
        Render()
    end)
    c:SetScript("OnClick", function(self) if self.spot then ns.MarkSpot(self.spot, self.quest.title) end end)
    c:SetScript("OnEnter", function(self)
        local p = C.parchmentHover
        self.Fill:SetVertexColor(p[1], p[2], p[3])
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.quest.title)
        GameTooltip:AddLine(self.quest.info, 1, 1, 1, true)
        if self.quest.place then GameTooltip:AddLine(self.quest.place, 1, 0.82, 0) end
        if self.spot then GameTooltip:AddLine("Clic para marcarlo en el mapa", 0.6, 0.6, 0.6) end
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function(self)
        local p = C.parchment
        self.Fill:SetVertexColor(p[1], p[2], p[3])
        GameTooltip:Hide()
    end)
    col.cards[i] = c
    return c
end

-- action: texto del botón, o nil si lleva etiqueta o nada
local function FillColumn(col, quests, setup)
    for i, quest in ipairs(quests) do
        local c = GetCard(col, i)
        c.quest, c.spot = quest, nil
        c.Title:SetText(quest.title)
        c.Sub:SetText(quest.info)
        c.Action:Hide()
        c.Tag:Hide()
        c.TagBack:Hide()
        setup(c, quest)
        c:Show()
    end
    for i = #quests + 1, #col.cards do col.cards[i]:Hide() end
    col.List:SetHeight(math.max(1, #quests * (CARD_H + 5)))
end

local function SetKeepLook(c, quest)
    if quest.key == "saved" and step == "review" then
        c.Action:SetLook("Deshacer", DARK, { 0.96, 0.91, 0.78 })
        c.Action:Show()
        return
    end
    local tag = TAGS[quest.key]
    c.Tag:SetText(tag[1])
    c.TagBack:SetVertexColor(tag[2][1], tag[2][2], tag[2][3], 1)
    c.TagBack:SetSize(c.Tag:GetStringWidth() + 14, 18)
    c.Tag:Show()
    c.TagBack:Show()
end

local function SetMain(text, fill, on)
    win.Main:SetLook(text, on and fill or DARK, WHITE)
    win.Main:SetEnabled(on)
end

-- Lo borrado, con quién da cada una
local function RemovedCards()
    local list = {}
    for i, quest in ipairs(removed) do
        local source = ns.Exists(quest.id) and ns.Starters(quest.id)[1]
        list[i] = { id = quest.id, title = quest.title, source = source,
            info = source and "La da: " .. ns.SourceText(source) or "No consta quién la da" }
    end
    return list
end

Render = function()
    if not (win and win:IsShown()) then return end
    local ready, why = Clean.Ready()
    win.Left:SetShown(ready)
    win.Right:SetShown(ready)
    win.Loading:SetShown(not ready)
    win.Cancel:Hide()
    win.Last:Hide()
    if not ready then
        win.Loading:SetText(why or "Leyendo las cadenas de misiones…")
        win.Summary:SetText("Se quedan las de mazmorra, las de banda y las que llevan a ellas.")
        win.Foot:SetText("")
        SetMain("Abandonar", C.red, false)
        return
    end
    if step == "run" then return end -- la lista no se mueve mientras se borra

    plan = Clean.Plan()
    if step == "ask" then -- si el diario ha cambiado desde la pregunta, hay que volver a revisarlo
        local same = #asked == #plan.drop
        for i, quest in ipairs(plan.drop) do same = same and asked[i].id == quest.id end
        if not same then step, problem = "review", "El diario ha cambiado: revisa la lista." end
    end

    local n = #plan.drop
    if step == "done" then
        win.Left.Title:SetText("Borradas: " .. #removed)
        win.Left.Note:SetText("Clic: marcar quién la da")
        FillColumn(win.Left, RemovedCards(), function(c, quest)
            local spot = quest.source and quest.source.spot
            c.spot = ns.CanMark(spot) and spot or nil
        end)
        win.Left.Empty:SetText("")
    else
        win.Left.Title:SetText("Se borran: " .. n)
        win.Left.Note:SetText("Salvar: no se borra")
        FillColumn(win.Left, plan.drop, function(c)
            c.Action:SetLook("Salvar", C.green, WHITE)
            c.Action:SetShown(step == "review")
        end)
        win.Left.Empty:SetText(n == 0 and "No hay nada que borrar." or "")
    end
    win.Right.Title:SetText("Se quedan: " .. #plan.keep)
    win.Right.Note:SetText("No se tocan")
    FillColumn(win.Right, plan.keep, SetKeepLook)
    win.Right.Empty:SetText(#plan.keep == 0 and "Ninguna misión de tu diario es de mazmorra ni lleva a una." or "")

    local size = plan.max and ("Diario: %d de %d misiones."):format(plan.count, plan.max) or ("Diario: %s."):format(Quests(plan.count))
    win.Summary:SetText("Se quedan las de mazmorra, las de banda y las que llevan a ellas.\n" .. size)

    if step == "done" then
        win.Foot:SetText(problem and "|cffffb38a" .. problem .. "|r" or "Esta lista se guarda hasta la próxima limpieza.")
        SetMain("Volver al diario", C.blue, true)
    elseif step == "ask" then
        win.Foot:SetText(("|cffffb38a¿Seguro? Perderás el progreso y los objetos de %s.|r"):format(
            n == 1 and "esta misión" or "estas " .. n .. " misiones"))
        win.Cancel:Show()
        SetMain("Sí, abandonar " .. n, C.red, true)
    else
        win.Foot:SetText(problem and "|cffffb38a" .. problem .. "|r"
            or plan.collapsed and "Faltan las de las cabeceras plegadas del diario: despliégalas para verlas."
            or "Todavía no se ha borrado nada.")
        win.Last:SetShown(Clean.Last() ~= nil)
        SetMain(n == 0 and "Nada que borrar" or "Abandonar " .. Quests(n), C.red, n > 0)
    end
end

local function OnMain()
    if step == "done" then
        step, problem = "review", nil
    elseif step == "review" then
        step, asked, problem = "ask", plan.drop, nil
    elseif step == "ask" then
        if InCombatLockdown() then
            step, problem = "review", "En combate no se puede: espera a terminar."
        else
            step = "run"
            win.Cancel:Hide()
            SetMain("Abandonando…", C.red, false)
            Clean.Run(asked, function(done, total)
                win.Foot:SetText(("Abandonando misiones: %d de %d"):format(done, total))
            end, function(list, complete)
                removed = list
                step = #list > 0 and "done" or "review"
                problem = not complete and (#list > 0 and "El juego ha parado antes de acabar: vuelve al diario para seguir."
                    or "El juego no ha dejado abandonarla. No se ha borrado nada.") or nil
                win.Left.Scroll:SetVerticalScroll(0)
                Render()
            end)
            return
        end
    end
    win.Left.Scroll:SetVerticalScroll(0)
    Render()
end

local function CreateWindow()
    win = CreateFrame("Frame", "KovSuiteQuestChainCleanFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetSize(WIDTH, HEIGHT)
    win:SetPoint("CENTER")
    win:SetFrameStrata("DIALOG")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    S.Wood(win)
    tinsert(UISpecialFrames, "KovSuiteQuestChainCleanFrame") -- se cierra con Escape

    local name = S.Text(win, "GameFontNormal")
    name:SetPoint("TOPLEFT", 14, -11)
    name:SetText("KovSuite Misiones")
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)

    local head = S.Head(win, HEAD_TOP, HEAD_H, 7963774) -- The Barrow Deeps
    local title = S.Text(head, "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 14, -9)
    title:SetText("Limpiar diario")
    win.Summary = S.Text(head, "GameFontHighlight", 500, nil, 2)
    win.Summary:SetPoint("TOPLEFT", 14, -36)

    win.Left = CreateColumn(14, { 1, 0.70, 0.54 })
    win.Right = CreateColumn(28 + COL_W, { 0.66, 0.94, 0.54 })
    win.Loading = S.Text(win, "GameFontHighlight", WIDTH - 120)
    win.Loading:SetPoint("CENTER")
    win.Loading:SetJustifyH("CENTER")

    local foot = S.Block(win, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    foot:SetPoint("BOTTOMLEFT", 4, 4)
    foot:SetPoint("BOTTOMRIGHT", -4, 4)
    foot:SetHeight(FOOT_H - 8)
    win.Foot = S.Text(win, "GameFontHighlight", 400, nil, 2)
    win.Foot:SetPoint("LEFT", foot, 12, 0)
    win.Main = S.FlatButton(win, 200, 32)
    win.Main:SetPoint("RIGHT", foot, -10, 0)
    win.Main:SetScript("OnClick", OnMain)
    win.Cancel = S.FlatButton(win, 110, 32)
    win.Cancel:SetPoint("RIGHT", win.Main, "LEFT", -10, 0)
    win.Cancel:SetLook("Cancelar", DARK, { 0.96, 0.91, 0.78 })
    win.Cancel:SetScript("OnClick", function() step = "review" Render() end)
    win.Last = S.FlatButton(win, 140, 32)
    win.Last:SetPoint("RIGHT", win.Main, "LEFT", -10, 0)
    win.Last:SetLook("Ver las borradas", DARK, { 0.96, 0.91, 0.78 })
    win.Last:SetScript("OnClick", function()
        removed, step, problem = Clean.Last(), "done", nil
        win.Left.Scroll:SetVerticalScroll(0)
        Render()
    end)

    -- mientras se preparan los datos, mira de vez en cuando si ya están
    local elapsed, wasReady = 0, false
    win:SetScript("OnShow", function() wasReady = false end)
    win:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.3 or wasReady then return end
        elapsed = 0
        wasReady = Clean.Ready()
        Render()
    end)
end

function Clean.Toggle()
    if not win then CreateWindow() end
    if win:IsShown() then win:Hide() return end
    if step ~= "run" then step, problem = "review", nil end
    win:SetScale(math.min(1, (UIParent:GetWidth() - 20) / WIDTH, (UIParent:GetHeight() - 20) / HEIGHT))
    win:Show()
    ns.Start()
    Render()
end

local pending = false
local ev = CreateFrame("Frame")
for _, e in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function()
    if pending or not (win and win:IsShown()) or step == "run" then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        Render()
    end)
end)
