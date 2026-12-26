-- KovSuite - Estilo común
-- Colores y piezas visuales que comparten las ventanas de la suite: madera oscura con
-- borde dorado, tarjetas de pergamino, etiquetas, barras de cuadros y botones de color.

local Style = {}
KovSuite.Style = Style

local WHITE = "Interface\\Buttons\\WHITE8X8"
Style.WHITE = WHITE
Style.ICONS = "Interface\\Icons\\"

Style.COLORS = {
    wood = { 0.165, 0.11, 0.08 }, strip = { 0.11, 0.07, 0.05 }, gold = { 0.61, 0.46, 0.21 },
    ink = { 0.18, 0.11, 0.07 }, inkSoft = { 0.36, 0.25, 0.16 },          -- texto sobre pergamino
    parchment = { 0.95, 0.88, 0.72 }, parchmentHover = { 1, 0.96, 0.84 },
    iconBack = { 0.29, 0.20, 0.13 }, shade = { 0.08, 0.06, 0.05 },
    green = { 0.18, 0.42, 0.23 }, blue = { 0.14, 0.29, 0.39 }, brown = { 0.42, 0.29, 0.12 },
    red = { 0.55, 0.18, 0.11 }, amber = { 0.54, 0.33, 0 },
}

-- Rectángulo de color
function Style.Block(parent, layer, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND")
    t:SetTexture(WHITE)
    t:SetVertexColor(r, g, b, a or 1)
    return t
end

-- Texto; con color (para pergamino) va sin sombra
function Style.Text(parent, font, width, color, lines)
    local t = parent:CreateFontString(nil, "OVERLAY", font)
    t:SetJustifyH("LEFT")
    if width then t:SetWidth(width) end
    t:SetWordWrap(true)
    if lines and t.SetMaxLines then t:SetMaxLines(lines) end
    if color then
        t:SetTextColor(color[1], color[2], color[3])
        t:SetShadowColor(0, 0, 0, 0) -- sobre pergamino la sombra emborrona
    end
    return t
end

-- Botón normal del juego
function Style.Button(parent, label, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 24)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    return b
end

-- Botón liso de color. b:SetLook(texto, fondo, color del texto) lo pinta.
function Style.FlatButton(parent, width, height)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, height)
    b.Border = Style.Block(b, "BACKGROUND", 0, 0, 0)
    b.Border:SetAllPoints()
    b.Fill = Style.Block(b, "BORDER", 1, 1, 1)
    b.Fill:SetPoint("TOPLEFT", 1, -1)
    b.Fill:SetPoint("BOTTOMRIGHT", -1, 1)
    b.Label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.Label:SetPoint("CENTER")
    b.Label:SetShadowColor(0, 0, 0, 0)
    local light = Style.Block(b, "HIGHLIGHT", 1, 1, 1, 0.15)
    light:SetPoint("TOPLEFT", 1, -1)
    light:SetPoint("BOTTOMRIGHT", -1, 1)
    function b:SetLook(text, fill, ink)
        self.Label:SetText(text)
        self.Label:SetTextColor(ink[1], ink[2], ink[3])
        self.Fill:SetVertexColor(fill[1], fill[2], fill[3], 1)
        self.Border:SetVertexColor(fill[1] * 0.65, fill[2] * 0.65, fill[3] * 0.65, 1)
    end
    return b
end

function Style.Scroll(parent, width)
    local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    scroll.scrollBarHideable = true -- sin barra cuando cabe todo
    if scroll.ScrollBar then scroll.ScrollBar:Hide() end -- el juego la muestra al hacer falta
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(width, 1)
    scroll:SetScrollChild(child)
    return scroll, child
end

-- Barra de cuadros. bar:Set(hechos, total), o bar:Paint(n, color(i)) para elegir cada color.
local DONE, TODO = { 0.50, 0.86, 0.35, 1 }, { 0.05, 0.03, 0.02, 0.85 }

function Style.Bar(parent, width, height)
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetSize(width, height)
    bar.cells, bar.width = {}, width
    function bar:Paint(total, colorOf)
        for i = 1, math.max(total, #self.cells) do
            local cell = self.cells[i]
            if i <= total then
                if not cell then
                    cell = Style.Block(self, "ARTWORK", 1, 1, 1)
                    self.cells[i] = cell
                end
                local step = self.width / total
                cell:ClearAllPoints()
                cell:SetPoint("LEFT", (i - 1) * step, 0)
                cell:SetSize(math.max(step - 3, 2), height)
                local c = colorOf(i)
                cell:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
                cell:Show()
            elseif cell then
                cell:Hide()
            end
        end
    end
    function bar:Set(have, total)
        self:Paint(total, function(i) return i <= have and DONE or TODO end)
    end
    return bar
end

-- Cabecera ilustrada: la imagen a la derecha, oscurecida hacia el texto de la izquierda.
-- artWidth: ancho de la imagen, para ventanas más estrechas que ella.
-- art es el ID de una pantalla de carga de Forever: traen bandas vacías arriba y abajo, que se recortan.
local ART_W, ART_TOP, ART_BOTTOM = 330, 0.165, 0.835

function Style.Head(frame, top, height, art, artWidth)
    local head = CreateFrame("Frame", nil, frame)
    head:SetPoint("TOPLEFT", 4, -top)
    head:SetPoint("TOPRIGHT", -4, -top)
    head:SetHeight(height)
    local r, g, b = unpack(Style.COLORS.shade)
    Style.Block(head, "BACKGROUND", r, g, b):SetAllPoints()
    local image = head:CreateTexture(nil, "BORDER")
    image:SetPoint("TOPRIGHT")
    image:SetSize(artWidth or ART_W, height)
    image:SetTexture(art)
    image:SetTexCoord(0.02, 0.98, ART_TOP, ART_BOTTOM)
    if image.SetGradient and CreateColor then
        local fade = Style.Block(head, "ARTWORK", 1, 1, 1)
        fade:SetPoint("TOPLEFT", image)
        fade:SetPoint("BOTTOMLEFT", image)
        fade:SetWidth(math.min(150, (artWidth or ART_W) * 0.6))
        fade:SetGradient("HORIZONTAL", CreateColor(r, g, b, 1), CreateColor(r, g, b, 0))
    end
    return head
end

-- Fondo de madera con borde dorado, para las ventanas
function Style.Wood(frame)
    local wood, gold = Style.COLORS.wood, Style.COLORS.gold
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(wood[1], wood[2], wood[3], 0.98)
        frame:SetBackdropBorderColor(gold[1], gold[2], gold[3], 1)
    else
        Style.Block(frame, "BACKGROUND", wood[1], wood[2], wood[3], 0.98):SetAllPoints()
    end
end
