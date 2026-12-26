-- KovSuite - Quest Gold: ventana con el dinero de las misiones del diario
-- Cabecera con el total, filtros y una tarjeta por misión que da o pide dinero.

local _, ns = ...
local DB = ns.DB
local S = KovSuite.Style
local C = S.COLORS

local WIDTH, PAD, HEAD_TOP, HEAD_H, FOOT_H = 556, 10, 32, 140, 48
local TABS_TOP = HEAD_TOP + HEAD_H + 8
local LIST_TOP = TABS_TOP + 26 + 8
local CARD_H, CARD_GAP, MIN_CARDS, MAX_CARDS = 52, 6, 3, 7 -- con más misiones, la lista se desplaza
local SCROLLBAR_W, BAR_W = 24, 290
local HEAD_ART = 7963777 -- pantalla de carga de Excavation Site: Wetlands
local TAB_OFF, TAB_OFF_INK, WHITE_INK = { 0.23, 0.15, 0.11 }, { 0.90, 0.82, 0.65 }, { 1, 1, 1 }

local TABS = {
    { key = "all", label = "Todas" }, { key = "done", label = "Para entregar" }, { key = "todo", label = "En curso" },
}
local EMPTY = {
    all = "Ninguna misión de tu diario da dinero.",
    done = "No tienes ninguna lista para entregar.",
    todo = "No te queda ninguna en curso.",
}
local KIND_ICON = {
    monster = "INV_Sword_04", item = "INV_Misc_Bag_08", object = "INV_Misc_Gear_01",
}

local win, cards, filter = nil, {}, "all"
local Update

---------------------------------------------------------------------
-- Textos de cada misión
---------------------------------------------------------------------
-- Dónde se entrega, si QuestChain está activo y tiene los datos de QuestieDB
local function TurnIn(questID)
    local chain = KovSuite.modules.QuestChain
    if not (chain and chain.TurnIn) then return nil end
    local ok, text = pcall(chain.TurnIn, questID)
    return ok and text or nil
end

-- Lo que falta (o dónde se entrega) y el dibujo según el tipo de objetivo
local function Describe(quest)
    local objectives = C_QuestLog and C_QuestLog.GetQuestObjectives and quest.questID
        and C_QuestLog.GetQuestObjectives(quest.questID) or {}
    local text, kind
    for _, o in ipairs(objectives) do
        kind = kind or o.type
        if not text and not o.finished and o.text and o.text ~= "" then text = o.text end
    end
    if quest.complete then text = TurnIn(quest.questID) or "Ya puedes entregarla." end
    return text or "En tu diario.", KIND_ICON[kind] and S.ICONS .. KIND_ICON[kind]
        or "Interface\\GossipFrame\\GossipGossipIcon"
end

local function OpenQuest(quest)
    if InCombatLockdown and InCombatLockdown() then
        ns.Print("el diario no se puede abrir desde aquí en combate.")
    elseif QuestMapFrame_OpenToQuestDetails and quest.questID then
        QuestMapFrame_OpenToQuestDetails(quest.questID)
    elseif QuestLogFrame and SelectQuestLogEntry then
        ShowUIPanel(QuestLogFrame)
        SelectQuestLogEntry(quest.index)
        if QuestLog_Update then QuestLog_Update() end
    end
end

---------------------------------------------------------------------
-- Tarjetas
---------------------------------------------------------------------
local function GetCard(i)
    if cards[i] then return cards[i] end
    local c = CreateFrame("Button", nil, win.List)
    c:SetHeight(CARD_H)
    c:SetPoint("TOPLEFT", 0, -(i - 1) * (CARD_H + CARD_GAP))
    c.Fill = S.Block(c, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3])
    c.Fill:SetAllPoints()
    local back = S.Block(c, "BORDER", C.iconBack[1], C.iconBack[2], C.iconBack[3])
    back:SetSize(38, 38)
    back:SetPoint("LEFT", 7, 0)
    c.Icon = c:CreateTexture(nil, "ARTWORK")
    c.Icon:SetSize(34, 34)
    c.Icon:SetPoint("CENTER", back)
    c.Money = S.Text(c, "GameFontNormalLarge", nil, C.ink, 1)
    c.Money:SetPoint("RIGHT", -10, 0)
    c.Title = S.Text(c, "GameFontNormal", nil, C.ink, 1)
    c.Title:SetPoint("TOPLEFT", 54, -10)
    c.TagBack = S.Block(c, "BORDER", 1, 1, 1)
    c.TagBack:SetPoint("LEFT", c.Title, "RIGHT", 7, 0)
    c.Tag = S.Text(c, "GameFontHighlightSmall")
    c.Tag:SetPoint("LEFT", c.TagBack, "LEFT", 6, 0)
    c.Sub = S.Text(c, "GameFontHighlightSmall", nil, C.inkSoft, 1)
    c.Sub:SetPoint("TOPLEFT", 54, -30)
    c:SetScript("OnClick", function(self) OpenQuest(self.quest) end)
    c:SetScript("OnEnter", function(self)
        self.Fill:SetVertexColor(C.parchmentHover[1], C.parchmentHover[2], C.parchmentHover[3])
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.quest.title or "")
        GameTooltip:AddLine(self.Sub:GetText(), 1, 1, 1, true)
        if self.quest.required > 0 then
            GameTooltip:AddLine("Pide " .. ns.FormatMoney(self.quest.required), 1, 0.6, 0.2)
        end
        GameTooltip:AddLine("Clic: verla en el diario", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function(self)
        self.Fill:SetVertexColor(C.parchment[1], C.parchment[2], C.parchment[3])
        GameTooltip:Hide()
    end)
    cards[i] = c
    return c
end

local function FillCard(c, quest, width)
    c.quest = quest
    c:SetWidth(width)
    local sub, icon = Describe(quest)
    c.Icon:SetTexture(icon)
    c.Money:SetText(quest.reward > 0 and ns.FormatMoney(quest.reward) or "—")

    local tag, color = "En curso", C.blue
    if quest.complete then tag, color = "Lista para entregar", C.green
    elseif quest.required > 0 then tag, color = "Pide " .. ns.FormatMoney(quest.required, 10), C.red end
    c.Tag:SetText(tag)
    c.TagBack:SetVertexColor(color[1], color[2], color[3], 1)
    local tagWidth = c.Tag:GetStringWidth() + 12
    c.TagBack:SetSize(tagWidth, 16)

    local inner = width - 54 - c.Money:GetStringWidth() - 22
    c.Title:SetWidth(0) -- primero su ancho natural, luego el que deje la etiqueta
    c.Title:SetText(quest.title or "")
    c.Title:SetWidth(math.min(c.Title:GetStringWidth() + 1, inner - tagWidth - 7))
    c.Sub:SetWidth(inner)
    c.Sub:SetText(sub)
    c:Show()
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
local function Place()
    local pos = DB().pos
    win:ClearAllPoints()
    if type(pos) == "table" and pos[1] then win:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else win:SetPoint("CENTER") end
end
function ns.ResetPosition()
    DB().pos = nil
    if win then Place() end
end

local function CreateHead(f)
    local head = S.Head(f, HEAD_TOP, HEAD_H, HEAD_ART)
    local title = S.Text(head, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("Oro de tus misiones")
    f.Total = S.Text(head, "GameFontNormalHuge")
    f.Total:SetPoint("TOPLEFT", 14, -36)
    -- qué parte del total se puede cobrar ya
    local back = S.Block(head, "OVERLAY", 0.05, 0.03, 0.02)
    back:SetPoint("TOPLEFT", 14, -68)
    back:SetSize(BAR_W, 11)
    f.ReadyBar = S.Block(head, "OVERLAY", 0.50, 0.86, 0.35)
    f.ReadyBar:SetDrawLayer("OVERLAY", 1)
    f.ReadyBar:SetPoint("LEFT", back)
    f.ReadyBar:SetHeight(11)
    local function Amount(x, label)
        local amount = S.Text(head, "GameFontHighlight")
        amount:SetPoint("TOPLEFT", x, -90)
        local text = S.Text(head, "GameFontHighlightSmall")
        text:SetPoint("TOPLEFT", x, -110)
        text:SetText(label)
        return amount
    end
    f.Ready = Amount(14, "puedes cobrar ya")
    f.Pending = Amount(170, "por completar")
end

local function CreateWindow()
    if win then return end
    local f = CreateFrame("Frame", "KovSuiteQuestGoldFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:Hide()
    f:SetSize(WIDTH, 400)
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
    S.Wood(f)
    tinsert(UISpecialFrames, "KovSuiteQuestGoldFrame") -- se cierra con Escape

    local title = S.Text(f, "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -11)
    title:SetText("KovSuite Oro")
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    CreateHead(f)

    f.Tabs = {}
    local tabWidth = (WIDTH - 2 * PAD - 12) / 3
    for i, tab in ipairs(TABS) do
        local b = S.FlatButton(f, tabWidth, 26)
        b:SetPoint("TOPLEFT", PAD + (i - 1) * (tabWidth + 6), -TABS_TOP)
        b:SetScript("OnClick", function()
            filter = tab.key
            f.Scroll:SetVerticalScroll(0)
            Update()
        end)
        f.Tabs[i] = b
    end

    f.Scroll, f.List = S.Scroll(f, WIDTH - 2 * PAD)
    f.Scroll:SetPoint("TOPLEFT", PAD, -LIST_TOP)
    f.Empty = S.Text(f, "GameFontHighlight", WIDTH - 60)
    f.Empty:SetPoint("TOPLEFT", 18, -LIST_TOP - 14)

    local strip = S.Block(f, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    strip:SetPoint("BOTTOMLEFT", 4, 4)
    strip:SetPoint("BOTTOMRIGHT", -4, 4)
    strip:SetHeight(FOOT_H - 4)
    f.Pay = S.Text(f, "GameFontNormal", WIDTH - 28, nil, 1)
    f.Pay:SetPoint("BOTTOMLEFT", 14, 27)
    f.Note = S.Text(f, "GameFontHighlightSmall", WIDTH - 28, nil, 1)
    f.Note:SetPoint("BOTTOMLEFT", 14, 11)
    win = f
end

Update = function()
    if not (win and win:IsShown()) then return end
    local data, err = ns.Read()
    if not data then
        win.Pay:SetText("|cffffb38aNo se han podido leer las recompensas.|r")
        win.Note:SetText(tostring(err))
        return
    end

    win.Total:SetText(ns.FormatMoney(data.total, 18))
    win.Ready:SetText("|cffa9f08a" .. ns.FormatMoney(data.ready) .. "|r")
    win.Pending:SetText(ns.FormatMoney(data.total - data.ready))
    win.ReadyBar:SetShown(data.ready > 0)
    if data.ready > 0 then win.ReadyBar:SetWidth(math.max(2, BAR_W * data.ready / data.total)) end

    -- las listas para entregar primero; luego, de más a menos dinero
    local lists, paying = { all = {}, done = {}, todo = {} }, 0
    for _, quest in ipairs(data.quests) do
        if quest.required > 0 then paying = paying + 1 end
        if quest.reward > 0 or quest.required > 0 then
            lists.all[#lists.all + 1] = quest
        end
    end
    table.sort(lists.all, function(a, b)
        if a.complete ~= b.complete then return a.complete end
        if a.reward ~= b.reward then return a.reward > b.reward end
        return a.index < b.index
    end)
    for _, quest in ipairs(lists.all) do
        local list = quest.complete and lists.done or lists.todo
        list[#list + 1] = quest
    end
    for i, tab in ipairs(TABS) do
        local on = tab.key == filter
        win.Tabs[i]:SetLook(("%s (%d)"):format(tab.label, #lists[tab.key]), on and C.red or TAB_OFF,
            on and WHITE_INK or TAB_OFF_INK)
    end

    local list = lists[filter]
    local step = CARD_H + CARD_GAP
    -- la altura depende de todas, para que la ventana no salte al cambiar de filtro
    local visible = math.max(MIN_CARDS, math.min(#lists.all, MAX_CARDS))
    local scrolls = #list > visible
    local width = WIDTH - 2 * PAD - (scrolls and SCROLLBAR_W or 0)
    for i, quest in ipairs(list) do FillCard(GetCard(i), quest, width) end
    for i = #list + 1, #cards do cards[i]:Hide() end
    win.List:SetSize(width, math.max(#list * step - CARD_GAP, 1))
    win.Scroll:SetSize(width, visible * step - CARD_GAP)
    if not scrolls then win.Scroll:SetVerticalScroll(0) end
    win:SetHeight(LIST_TOP + visible * step + 2 + FOOT_H)
    win.Empty:SetText(#data.quests == 0 and "No tienes misiones en el diario." or #list == 0 and EMPTY[filter] or "")

    if paying > 0 then
        win.Pay:SetText("|cffffb38a" .. (paying == 1 and "Una misión pide dinero para completarla:"
            or paying .. " misiones piden dinero para completarlas:") .. "|r " .. ns.FormatMoney(data.required))
    else
        win.Pay:SetText("Ninguna misión te pide dinero.")
    end
    local others = #data.quests - #lists.all
    local note = others == 1 and "Otra misión del diario no da dinero."
        or others > 1 and ("Otras %d misiones del diario no dan dinero."):format(others) or ""
    if data.collapsed then note = note .. " Si falta alguna, despliega las cabeceras del diario." end
    win.Note:SetText("|cffd9c394" .. note .. "|r")
end

function ns.Toggle()
    if win and win:IsShown() then win:Hide() return end
    CreateWindow()
    Place()
    ns.ForgetRewards()
    win:Show()
    Update()
end

---------------------------------------------------------------------
-- Eventos y botón del minimapa
---------------------------------------------------------------------
local pending = false
local function ScheduleUpdate()
    if pending or not (win and win:IsShown()) then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        Update()
    end)
end

local BUTTON = {
    name = "KovSuiteQuestGoldMinimapButton", show = "minimap", angle = "minimapAngle",
    icon = "Interface\\Icons\\INV_Misc_Coin_01", title = "KovSuite Oro",
    text = "Dinero que dan las misiones de tu diario.",
    db = DB, onClick = function() ns.Toggle() end,
}
function ns.UpdateMinimapButton() KovSuite:UpdateMinimapButton(BUTTON) end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
                     "QUEST_DATA_LOAD_RESULT", "PLAYER_LEVEL_UP" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then ns.UpdateMinimapButton() return end
    if event == "PLAYER_LEVEL_UP" then ns.ForgetRewards() end
    ScheduleUpdate()
end)
