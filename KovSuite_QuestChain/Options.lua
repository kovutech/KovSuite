-- KovSuite - Quest Chain: opciones de navegación
-- Ventana para elegir cómo se ve la lista flotante (floatView) si se avisa al poder entrar
-- en la mazmorra (readyAlert) y si se comparte el progreso en grupo (group).
-- Los cambios se notan al momento y se guardan.
-- Se abre con el engranaje de la lista flotante o con /kqc opciones.

local _, ns = ...
local Float = ns.Float
local Style = KovSuite.Style

local Options = {}
ns.Options = Options

local WIDTH, PAD = 330, 12
local VIEWS = {
    { "goal", "Agrupada por misión", "Arriba, el paso actual. Debajo, una tarjeta por cada misión de la mazmorra, con lo que le falta." },
    { "classic", "Completa", "Cada paso con todo su texto: quién da la misión, qué piden y a cuál lleva." },
    { "path", "Camino en cada fila", "Filas más cortas. Una etiqueta dice para qué sirve la misión y unos cuadros, cuánto falta para llegar a la de la mazmorra." },
}
local win, cards = nil, {}

local function Update()
    for _, card in ipairs(cards) do
        local on = card.IsOn()
        local fill = on and Style.COLORS.parchmentHover or Style.COLORS.parchment
        local side = on and Style.COLORS.green or Style.COLORS.iconBack
        card.Fill:SetVertexColor(fill[1], fill[2], fill[3], on and 1 or 0.8)
        card.Side:SetVertexColor(side[1], side[2], side[3], 1)
        card.Check:SetShown(on)
    end
end

-- Una opción: se marca con un clic. Devuelve dónde acaba.
local function AddCard(top, title, text, IsOn, OnClick)
    local b = CreateFrame("Button", nil, win)
    b.IsOn = IsOn
    b.Fill = Style.Block(b, "BACKGROUND", 1, 1, 1)
    b.Fill:SetAllPoints()
    b.Side = Style.Block(b, "BORDER", 1, 1, 1)
    b.Side:SetPoint("TOPLEFT")
    b.Side:SetPoint("BOTTOMLEFT")
    b.Side:SetWidth(24)
    b.Check = b:CreateTexture(nil, "ARTWORK")
    b.Check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    b.Check:SetSize(16, 16)
    b.Check:SetPoint("CENTER", b.Side)
    b.Title = Style.Text(b, "GameFontNormal", WIDTH - 2 * PAD - 40, Style.COLORS.ink)
    b.Title:SetPoint("TOPLEFT", 31, -6)
    b.Title:SetText(title)
    b.Text = Style.Text(b, "GameFontHighlightSmall", WIDTH - 2 * PAD - 40, Style.COLORS.inkSoft)
    b.Text:SetPoint("TOPLEFT", b.Title, "BOTTOMLEFT", 0, -3)
    b.Text:SetText(text)
    local height = b.Title:GetStringHeight() + b.Text:GetStringHeight() + 17
    b:SetSize(WIDTH - 2 * PAD, height)
    b:SetPoint("TOPLEFT", PAD, -top)
    Style.Block(b, "HIGHLIGHT", 1, 1, 1, 0.15):SetAllPoints()
    b:SetScript("OnClick", function()
        OnClick()
        Update()
    end)
    cards[#cards + 1] = b
    return top + height + 5
end

-- Título de un apartado, con su explicación si la lleva. Devuelve dónde acaba.
local function AddSection(top, title, text)
    local head = Style.Text(win, "GameFontNormal", WIDTH - 2 * PAD)
    head:SetPoint("TOPLEFT", PAD, -top)
    head:SetText(title)
    top = top + head:GetStringHeight() + 4
    if not text then return top + 2 end
    local intro = Style.Text(win, "GameFontHighlightSmall", WIDTH - 2 * PAD)
    intro:SetPoint("TOPLEFT", PAD, -top)
    intro:SetText(text)
    return top + intro:GetStringHeight() + 7
end

local function Create()
    if win then return end
    win = CreateFrame("Frame", "KovSuiteQuestChainOptionsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetPoint("CENTER")
    win:SetFrameStrata("HIGH")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    Style.Wood(win)
    table.insert(UISpecialFrames, win:GetName()) -- se cierra con Escape
    local title = Style.Text(win, "GameFontNormalLarge", WIDTH - 60)
    title:SetPoint("TOPLEFT", PAD, -11)
    title:SetText("Opciones de navegación")
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -1, -1)
    local top = AddSection(38, "Cómo se ve la lista flotante", "El orden de la ruta y la flecha son los mismos en las tres.")
    for _, view in ipairs(VIEWS) do
        top = AddCard(top, view[2], view[3], function() return Float.View() == view[1] end, function() Float.SetView(view[1]) end)
    end
    top = AddSection(top + 8, "Avisos")
    top = AddCard(top, "Aviso para entrar en la mazmorra", "Una ventana y un sonido cuando consigues la última misión que hay que llevar.",
        ns.Ready.IsOn, ns.Ready.Toggle)
    top = AddSection(top + 8, "En grupo")
    top = AddCard(top, "Progreso del grupo", "En cada misión, un círculo por compañero dice cómo la lleva. Tu progreso también se envía a tu grupo. Hace falta que todos tengan KovSuite.",
        ns.Group.IsOn, ns.Group.Toggle)
    win:SetSize(WIDTH, top + PAD - 5)
    win:SetScript("OnShow", Update)
end

function Options.Toggle()
    Create()
    win:SetShown(not win:IsShown())
end

function Options.ResetPosition()
    if win then
        win:ClearAllPoints()
        win:SetPoint("CENTER")
    end
end
