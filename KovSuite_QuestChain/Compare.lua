-- KovSuite - Quest Chain: comparar viajes
-- Ventana con todas las formas de llegar al paso actual de la lista flotante que ha calculado Travel.lua:
-- cuánto se tarda en cada una, tramo a tramo, de dónde sale cada tiempo y por qué se elige una.
-- Se abre con el botón del mapa de la lista flotante o con /kqc comparar. Es una foto del momento en que
-- se abre: no se vuelve a calcular al moverse; para otra, se cierra y se abre.

local _, ns = ...
local DB, Travel = ns.DB, ns.Travel
local Style = KovSuite.Style

local Compare = {}
ns.Compare = Compare

local WIDTH, HEIGHT, PAD = 460, 460, 12
local CARD = WIDTH - 2 * PAD - 22 -- ancho de cada tarjeta
local win, cards = nil, {}
local pending        -- falta el resultado de la foto: sin pedir o sin contestar
local tries = 0      -- veces que se ha pedido: si algo falla, no se insiste sin fin
local request = 0    -- número de la petición, para no hacer caso de las anteriores

local function Exact(seconds)
    seconds = math.floor(seconds + 0.5)
    if seconds < 60 then return seconds .. " s" end
    return ("%d min %02d s"):format(math.floor(seconds / 60), seconds % 60)
end

local function Card(i)
    if cards[i] then return cards[i] end
    local c = CreateFrame("Frame", nil, win.List)
    c:SetWidth(CARD)
    c.Fill = Style.Block(c, "BACKGROUND", 0, 0, 0, 0.35)
    c.Fill:SetAllPoints()
    c.Side = Style.Block(c, "ARTWORK", 1, 1, 1)
    c.Side:SetPoint("TOPLEFT")
    c.Side:SetPoint("BOTTOMLEFT")
    c.Side:SetWidth(4)
    c.Title = Style.Text(c, "GameFontNormal", CARD - 130)
    c.Title:SetPoint("TOPLEFT", 12, -7)
    c.Time = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    c.Time:SetPoint("TOPRIGHT", -8, -7)
    c.Time:SetJustifyH("RIGHT")
    c.lines = {}
    cards[i] = c
    return c
end

-- Cada línea es un texto aparte: si no cabe y sigue en otra, conserva su sangría
local function Line(c, n, text, indent, y)
    local t = c.lines[n]
    if not t then
        t = Style.Text(c, "GameFontHighlightSmall")
        c.lines[n] = t
    end
    t:SetWidth(CARD - 20 - indent)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", 12 + indent, -y)
    t:SetText(text)
    t:Show()
    return y + t:GetStringHeight()
end

local function Message(text)
    for _, c in ipairs(cards) do c:Hide() end
    win.Info:SetText(text)
end

local function Draw(result)
    if not result then return Message("Ahora mismo no se puede calcular. Dentro de una mazmorra el juego no da tu posición.") end
    local info = result.info
    win.Info:SetText(("Andas a %.1f m/s · vuelas a %.1f m/s%s"):format(info.speed, info.fly, info.hearth and "\n" .. info.hearth or ""))
    local top, best = 0, result.options[1] and result.options[1].seconds or 0
    for i, option in ipairs(result.options) do
        local c, n = Card(i), 0
        c.Title:SetText(option.title)
        c.Time:SetText(Exact(option.seconds) .. (i > 1 and "\n|cffb0a080(+" .. Exact(option.seconds - best) .. ")|r" or ""))
        local y = 7 + math.max(c.Title:GetStringHeight(), c.Time:GetStringHeight()) + 1
        local function Add(text, indent, gap)
            n = n + 1
            y = Line(c, n, text, indent, y + gap)
        end
        for k, leg in ipairs(option.legs) do
            Add(("%d. %s: |cffffffff%s|r"):format(k, leg.text or "Ve hasta el sitio", Exact(leg.seconds or 0)), 0, 5)
            if leg.why then Add("|cffb0a080" .. leg.why .. "|r", 14, 1) end
        end
        if option.chosen then Add("|cff6fe06fEs la que sigue la flecha.|r", 0, 6) end
        if option.note then Add("|cffffd100" .. option.note .. "|r", 0, 6) end
        for k = n + 1, #c.lines do c.lines[k]:Hide() end
        if option.chosen then c.Side:SetVertexColor(0.43, 0.88, 0.43) else c.Side:SetVertexColor(0.45, 0.36, 0.22) end
        local height = y + 8
        c:SetHeight(height)
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", 0, -top)
        c:Show()
        top = top + height + 6
    end
    for i = #result.options + 1, #cards do cards[i]:Hide() end
    win.List:SetHeight(math.max(top, 1))
end

local function Ask()
    request = request + 1
    pending = false
    local goal = ns.Float.Goal()
    if not goal then
        win.Goal:SetText("")
        return Message("Abre la lista flotante de una mazmorra y vuelve a abrir esta ventana: compara cómo llegar a su paso actual.")
    end
    win.Goal:SetText("Hasta: " .. goal.title)
    if UnitOnTaxi and UnitOnTaxi("player") then
        return Message("Estás volando. Vuelve a abrir esta ventana al aterrizar.")
    end
    if not ns.Route.Player() then return Draw(nil) end
    if #goal.points == 0 then return Message("No constan las coordenadas de este paso.") end
    pending = true
    Message("Calculando…")
    if Travel.Busy() then return end -- la lista flotante está calculando: lo pide Tick al terminar
    tries = tries + 1
    if tries > 10 then
        pending = false
        return Message("No se ha podido calcular. Cierra esta ventana y vuelve a abrirla.")
    end
    local mine = request
    Travel.Compare(goal.points, goal.prefer, function(result)
        if mine ~= request then return end
        pending = false
        Draw(result)
    end)
end

-- Solo hasta tener la foto: si había otro cálculo en marcha, o ha anulado el nuestro, se pide otra vez
local function Tick()
    if pending and not Travel.Busy() then Ask() end
end

local function Create()
    if win then return end
    win = CreateFrame("Frame", "KovSuiteQuestChainCompareFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetSize(WIDTH, HEIGHT)
    win:SetFrameStrata("MEDIUM")
    win:SetToplevel(true)
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        DB().comparePos = { self:GetLeft(), self:GetTop() }
    end)
    Style.Wood(win)
    local pos = DB().comparePos
    if type(pos) == "table" and pos[1] and pos[2] then win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    else win:SetPoint("CENTER") end
    local title = Style.Text(win, "GameFontNormalLarge", WIDTH - 60)
    title:SetPoint("TOPLEFT", PAD, -11)
    title:SetText("Comparar viajes")
    win.Goal = Style.Text(win, "GameFontHighlight", WIDTH - 2 * PAD, nil, 1)
    win.Goal:SetPoint("TOPLEFT", PAD, -34)
    win.Info = Style.Text(win, "GameFontHighlightSmall", WIDTH - 2 * PAD)
    win.Info:SetPoint("TOPLEFT", PAD, -53)
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -1, -1)
    win.Scroll, win.List = Style.Scroll(win, CARD)
    win.Scroll:SetPoint("TOPLEFT", PAD, -86)
    win.Scroll:SetPoint("BOTTOMRIGHT", -PAD - 22, PAD)
    local clock = 0
    win:SetScript("OnUpdate", function(_, dt)
        clock = clock + dt
        if clock >= 0.2 then
            clock = 0
            Tick()
        end
    end)
    win:SetScript("OnShow", function() tries = 0 Ask() end)
    win:SetScript("OnHide", function() pending, request = false, request + 1 end)
end

function Compare.Toggle()
    Create()
    win:SetShown(not win:IsShown())
end

function Compare.ResetPosition()
    DB().comparePos = nil
    if win then
        win:ClearAllPoints()
        win:SetPoint("CENTER")
    end
end
