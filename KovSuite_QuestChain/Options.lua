-- KovSuite - Quest Chain: opciones de la lista flotante
-- Ventana para elegir cómo se ve la lista. El cambio se nota al momento y se guarda (floatView).
-- Se abre con el engranaje de la lista flotante o con /kqc opciones.

local _, ns = ...
local Float = ns.Float
local Style = KovSuite.Style

local Options = {}
ns.Options = Options

local WIDTH, PAD = 330, 12
local VIEWS = {
    { "classic", "Completa", "Cada paso con todo su texto: quién da la misión, qué piden y a cuál lleva." },
    { "path", "Camino en cada fila", "Filas más cortas. Una etiqueta dice para qué sirve la misión y unos cuadros, cuánto falta para llegar a la de la mazmorra." },
    { "goal", "Agrupada por misión", "Arriba, el paso actual. Debajo, una tarjeta por cada misión de la mazmorra, con lo que le falta." },
}
local win, cards = nil, {}

local function Update()
    local view = Float.View()
    for i, card in ipairs(cards) do
        local on = VIEWS[i][1] == view
        local fill = on and Style.COLORS.parchmentHover or Style.COLORS.parchment
        local side = on and Style.COLORS.green or Style.COLORS.iconBack
        card.Fill:SetVertexColor(fill[1], fill[2], fill[3], on and 1 or 0.8)
        card.Side:SetVertexColor(side[1], side[2], side[3], 1)
        card.Check:SetShown(on)
    end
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
    title:SetText("Opciones de la lista")
    local intro = Style.Text(win, "GameFontHighlightSmall", WIDTH - 2 * PAD)
    intro:SetPoint("TOPLEFT", PAD, -34)
    intro:SetText("Cómo se ve la lista flotante. El orden de la ruta y la flecha son los mismos en las tres.")
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -1, -1)
    local top = 34 + intro:GetStringHeight() + 8
    for i, view in ipairs(VIEWS) do
        local b = CreateFrame("Button", nil, win)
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
        b.Title:SetText(view[2])
        b.Text = Style.Text(b, "GameFontHighlightSmall", WIDTH - 2 * PAD - 40, Style.COLORS.inkSoft)
        b.Text:SetPoint("TOPLEFT", b.Title, "BOTTOMLEFT", 0, -3)
        b.Text:SetText(view[3])
        local height = b.Title:GetStringHeight() + b.Text:GetStringHeight() + 17
        b:SetSize(WIDTH - 2 * PAD, height)
        b:SetPoint("TOPLEFT", PAD, -top)
        Style.Block(b, "HIGHLIGHT", 1, 1, 1, 0.15):SetAllPoints()
        b:SetScript("OnClick", function()
            Float.SetView(view[1])
            Update()
        end)
        cards[i] = b
        top = top + height + 5
    end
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
