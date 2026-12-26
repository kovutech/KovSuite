-- KovSuite - Desencantar: apartado «Tramos» del panel: cuánto vale desencantar según el nivel y la rareza, y cuánto pagar como mucho.
-- Clic en una casilla: filtra ese tramo y busca.
local _, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local S = KovSuite.Style
local C = S.COLORS
local SOFT = "|cff7a5c40" -- texto secundario sobre pergamino

local ARMOR, WEAPON = 4, 2
local GREEN, BLUE, EPIC = 2, 3, 4
local READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:0|t" -- tramo con tu media real

-- Filas: rangos de nivel de objeto. Columnas: clase y calidad que se miran.
local ROWS = { { 5, 15 }, { 16, 20 }, { 21, 25 }, { 26, 30 }, { 31, 35 }, { 36, 40 }, { 41, 45 },
    { 46, 50 }, { 51, 55 }, { 56, 60 }, { 61, 99 } }
-- Los azules y épicos dan casi lo mismo en armas y armaduras: una sola columna con el peor de los dos
local COLUMNS = {
    { title = "Armadura", quality = GREEN, classes = { ARMOR } },
    { title = "Arma", quality = GREEN, classes = { WEAPON } },
    { title = "Azul", quality = BLUE, classes = { ARMOR, WEAPON } },
    { title = "Épico", quality = EPIC, classes = { ARMOR, WEAPON } },
}

local INNER, ROW_H = 466, 20
local LEVEL_W, CELL_W = 74, 98

local frame
local flips -- apartado «Esencias», más abajo

-- Precio de cada material para la tabla: el de la última búsqueda o, si no, el mejor conocido.
-- Mirando la otra subasta, solo lo visto allí.
local function UnitOf(mat)
    if ns.Viewing() then return ns.HouseUnitOf(ns.ViewHouse())(mat) end
    local p = ns.prices[mat]
    if p then return p.unit end
    local v = ns.MatValue(mat)
    if v and v > 0 then return v end
end

-- El tramo y su valor de una casilla (el peor si mira armas y armaduras)
local function Cell(row, column)
    local bestBand, value
    for _, class in ipairs(column.classes) do
        local band = ns.FindBand(class, column.quality, row[1])
        if band then
            local v = ns.BandValue(band, UnitOf, ns.ViewHouse())
            if not value or v.net < value.net then bestBand, value = band, v end
        end
    end
    return bestBand, value
end

-- Lo máximo que se puede pagar para cumplir Mín. % y Mín. plata del panel
local function MaxBuy(net)
    local byMargin = net / (1 + ns.db.minMargin / 100)
    local byProfit = net - math.max(1, ns.db.minProfit * 100)
    return math.floor(math.min(byMargin, byProfit))
end

local function ShowCellTooltip(cell)
    local band, value = cell.band, cell.value
    if not band then return end
    GameTooltip:SetOwner(cell, "ANCHOR_RIGHT")
    GameTooltip:SetText(("%s, nivel %d-%s"):format(cell.column.title:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""),
        cell.row[1], cell.row[2] >= 99 and "+" or tostring(cell.row[2])))
    for i = 3, #band do
        local mat, chance, low, high, counted = unpack(band[i])
        if chance > ns.LUCK_CHANCE then
            if counted then low, high = math.min(low, counted), counted end
            local unit = UnitOf(mat)
            GameTooltip:AddDoubleLine(("%.4g%%  %s x %s"):format(chance * 100, low == high and low or (low .. "-" .. high),
                C_Item.GetItemInfo(mat) or ("objeto " .. mat)), unit and (ns.Money(unit) .. " c/u") or "sin precio",
                1, 1, 1, 1, 1, 1)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(("Valor medio, sin el %g%% de comisión"):format(ns.Cut(ns.ViewHouse())), ns.Money(value.net), 1, .82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("     Mínimo / máximo", ns.Money(value.min) .. " / " .. ns.Money(value.max), .8, .8, .8, .8, .8, .8)
    local buy = MaxBuy(value.net)
    GameTooltip:AddDoubleLine(("Compra máx. (Mín. %g%% y %g de plata)"):format(ns.db.minMargin, ns.db.minProfit),
        buy > 0 and ns.Money(buy) or "no compensa", 1, .82, 0, 1, 1, 1)
    local n = ns.LearnedCount(band)
    GameTooltip:AddLine(n >= ns.LEARN_MIN and ("Media de tus %d desencantados reales."):format(n)
        or ("Media de la tabla: llevas %d de %d desencantados reales."):format(n, ns.LEARN_MIN), .6, .6, .6, true)
    if #cell.column.classes > 1 then
        GameTooltip:AddLine("Armas y armaduras: se muestra el peor de los dos.", .6, .6, .6, true)
    end
    if value.missing then GameTooltip:AddLine("Algún material no tiene precio: cuenta como 0.", 1, .5, .2, true) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Clic: buscar este tramo, con Máx. oro en la compra máxima.", .2, 1, .2)
    GameTooltip:Show()
end

-- Texto suelto; sin color, claro sobre la madera
local function Text(parent, font, width, justify, color)
    local fs = S.Text(parent, font, width, color)
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

-- Tabla de pergamino con la fila de títulos más oscura
local function Table(parent, y, height)
    local t = CreateFrame("Frame", nil, parent)
    t:SetPoint("TOPLEFT", 0, y)
    t:SetSize(INNER, height)
    ns.Parchment(t)
    local top = S.Block(t, "BORDER", 0.42, 0.29, 0.12, 0.28)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    top:SetHeight(20)
    return t
end

function ns.RefreshBands()
    if not (frame and frame:IsShown()) then return end
    local buyView = ns.db.bandsView ~= "value"
    frame.View:SetText(buyView and "Ver: compra máx." or "Ver: valor")
    local viewing = ns.Viewing()
    frame.Note:SetText((viewing and ("|cff33ccffCon los precios vistos en %s (guardados).|r "):format(ns.HouseName(ns.ViewHouse())) or "")
        .. (buyView
        and ("Lo máximo que pagar para ganar al menos un %g%% y %g de plata (tus mínimos del panel)."):format(ns.db.minMargin, ns.db.minProfit)
        or ("Lo que sacas de media al desencantar, ya sin el %g%% de comisión: pagar más es perder."):format(ns.Cut(ns.ViewHouse()))))
    local top = 0
    for _, cell in ipairs(frame.cells) do
        cell.band, cell.value = Cell(cell.row, cell.column)
        if cell.value then
            cell.shown = buyView and MaxBuy(cell.value.net) or cell.value.net
            top = math.max(top, cell.shown)
        end
    end
    for _, cell in ipairs(frame.cells) do
        local good = cell.value and cell.shown > 0
        if not cell.value then
            cell.Text:SetText(SOFT .. "–|r")
        elseif not good then
            cell.Text:SetText(SOFT .. "no compensa|r")
        else
            cell.Text:SetText((ns.LearnedCount(cell.band) >= ns.LEARN_MIN and (READY .. " ") or "") .. ns.Money(cell.shown))
        end
        -- más dorado cuanto más vale; la raíz, para que los baratos no queden todos igual
        cell.Heat:SetAlpha(good and math.sqrt(math.min(1, cell.shown / top)) or 0)
    end
end

local function CreateBands(panel)
    frame = CreateFrame("Frame", "KovSuiteDisenchantBands", panel)
    frame.View = ns.FlatButton(frame, 150, 24, C.blue)
    frame.View:SetPoint("TOPLEFT")
    frame.View:SetScript("OnClick", function()
        ns.db.bandsView = ns.db.bandsView == "value" and "buy" or "value"
        ns.RefreshBands()
    end)
    local hint = Text(frame, "GameFontHighlightSmall", 300)
    hint:SetPoint("LEFT", frame.View, "RIGHT", 10, 0)
    hint:SetText("Clic en una casilla para buscar ese tramo.")

    local grid = Table(frame, -30, 22 + #ROWS * ROW_H)
    local level = Text(grid, "GameFontNormalSmall", nil, "LEFT", C.ink)
    level:SetPoint("TOPLEFT", 8, -5)
    level:SetText("Nivel")
    for c, column in ipairs(COLUMNS) do
        local h = Text(grid, "GameFontNormalSmall", CELL_W - 8, "RIGHT", C.ink)
        h:SetPoint("TOPLEFT", LEVEL_W + (c - 1) * CELL_W, -5)
        h:SetText(column.title)
    end

    frame.cells = {}
    for r, row in ipairs(ROWS) do
        local y = -21 - (r - 1) * ROW_H
        -- El nivel también se pulsa: busca ese rango con todas las calidades y sin Máx. oro
        local label = CreateFrame("Button", nil, grid)
        label:SetSize(LEVEL_W, ROW_H)
        label:SetPoint("TOPLEFT", 0, y)
        ns.Stripe(label, r)
        label.Text = Text(label, "GameFontNormalSmall", nil, "LEFT", C.ink)
        label.Text:SetPoint("LEFT", 8, 0)
        label.Text:SetText(row[2] >= 99 and (row[1] .. "+") or (row[1] .. "-" .. row[2]))
        label:SetScript("OnClick", function() ns.SearchBand(nil, row[1], row[2], nil) end) -- vuelve a la subasta abierta
        label:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(("Nivel %s"):format(self.Text:GetText()))
            GameTooltip:AddLine("Clic: buscar este rango de nivel con todas las calidades, sin Máx. oro. "
                .. "Mín. plata y Mín. % se mantienen.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        label:SetScript("OnLeave", function() GameTooltip:Hide() end)
        frame.levels = frame.levels or {}
        frame.levels[r] = label
        for c, column in ipairs(COLUMNS) do
            local cell = CreateFrame("Button", nil, grid)
            cell:SetSize(CELL_W, ROW_H)
            cell:SetPoint("TOPLEFT", LEVEL_W + (c - 1) * CELL_W, y)
            ns.Stripe(cell, r)
            cell.Heat = S.Block(cell, "BORDER", 0.89, 0.70, 0.26)
            cell.Heat:SetPoint("TOPLEFT", 1, -1)
            cell.Heat:SetPoint("BOTTOMRIGHT", -1, 1)
            cell.Text = Text(cell, "GameFontNormalSmall", nil, "RIGHT", C.ink)
            cell.Text:SetPoint("RIGHT", -8, 0)
            cell.row, cell.column = row, column
            cell:SetScript("OnEnter", ShowCellTooltip)
            cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
            cell:SetScript("OnClick", function(self)
                if ns.Viewing() then ns.SetViewHouse(nil) end -- se busca aquí, con los precios de aquí
                if self.band then
                    -- Verde: solo el tipo de la columna. Azul y épico miran los dos
                    local class = #self.column.classes == 1 and self.column.classes[1] or nil
                    ns.SearchBand(self.column.quality, self.row[1], self.row[2], MaxBuy(self.value.net), class)
                end
            end)
            frame.cells[#frame.cells + 1] = cell
        end
    end

    frame.Note = Text(frame, "GameFontHighlightSmall", INNER)
    frame.Note:SetPoint("TOPLEFT", grid, "BOTTOMLEFT", 0, -8)
    return frame
end
ns.views.bands = { create = CreateBands, refresh = function() ns.RefreshBands() end }

-- ------------------------------------------------------------
-- Apartado «Precios»: cada material en tu facción y en Aguasnegras
-- ------------------------------------------------------------

local P_WIDTH, P_ROW = 442, 18
local prices

function ns.RefreshPrices()
    if not (prices and prices:IsShown()) then return end
    local houses, view = { ns.FACTION, ns.NEUTRAL }, ns.ViewHouse()
    for i, house in ipairs(houses) do
        local mark = house == (ns.house or ns.FACTION) and " " .. SOFT .. "(aquí)|r" or ""
        prices.Heads[i]:SetText((house == view and "|cff14528f" or "|cff2e1c12") .. ns.HouseName(house) .. "|r" .. mark)
    end
    for _, row in ipairs(prices.rows) do
        local mat = row.itemID
        local name = C_Item.GetItemInfo(mat)
        row.Name:SetText(name or ("objeto " .. mat))
        local nets = {}
        for i, house in ipairs(houses) do
            local e = ns.Seen(house)[mat]
            if e then
                nets[i] = math.floor(e.p * (1 - ns.Cut(house) / 100))
                row.Cols[i]:SetText(ns.Money(e.p) .. " " .. SOFT .. ns.Ago(e.t):gsub("hace ", "") .. "|r")
            else
                row.Cols[i]:SetText(SOFT .. "–|r")
            end
        end
        if nets[1] and nets[2] and nets[1] ~= nets[2] then
            local best = nets[1] > nets[2] and 1 or 2
            row.Best:SetText(("|cff1f5c2a%s|r +%s"):format(best == 1 and "Facción" or "Aguasn.",
                ns.Money(math.abs(nets[1] - nets[2]))))
        elseif nets[1] and nets[2] then
            row.Best:SetText(SOFT .. "igual|r")
        else
            row.Best:SetText(SOFT .. "falta uno|r")
        end
    end
end

local function CreatePrices(panel)
    prices = CreateFrame("Frame", "KovSuiteDisenchantPrices", panel)
    local note = Text(prices, "GameFontHighlightSmall", INNER)
    note:SetPoint("BOTTOMLEFT", 0, 0)
    note:SetText(("Lo más barato visto en cada subasta y hace cuánto (se guarda 7 días). «Te queda más» compara lo que "
        .. "cobras tras la comisión: %g%% en tu facción, %g%% en Aguasnegras."):format(ns.Cut(ns.FACTION), ns.Cut(ns.NEUTRAL)))
    ns.Parchment(prices):SetPoint("BOTTOMRIGHT", 0, 32)
    local top = S.Block(prices, "BORDER", 0.42, 0.29, 0.12, 0.28)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    top:SetHeight(20)
    local function Head(text, x, width, justify)
        local h = Text(prices, "GameFontNormalSmall", width, justify or "RIGHT", C.ink)
        h:SetPoint("TOPLEFT", x, -5)
        h:SetText(text)
        return h
    end
    Head("Material", 6, 130, "LEFT")
    prices.Heads = { Head("", 140, 104), Head("", 246, 108) }
    Head("Te queda más", 354, 84)
    local scroll, child = S.Scroll(prices, P_WIDTH)
    scroll:SetPoint("TOPLEFT", 0, -21)
    scroll:SetPoint("BOTTOMRIGHT", -24, 34)
    child:SetHeight(#ns.MATERIALS * P_ROW)

    prices.rows = {}
    for i, mat in ipairs(ns.MATERIALS) do
        local row = CreateFrame("Button", nil, child)
        row:SetSize(P_WIDTH, P_ROW)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * P_ROW)
        ns.Stripe(row, i)
        row.itemID = mat
        row.Icon = row:CreateTexture(nil, "ARTWORK")
        row.Icon:SetSize(14, 14)
        row.Icon:SetPoint("LEFT", 5, 0)
        row.Icon:SetTexture(select(5, C_Item.GetItemInfoInstant(mat)))
        row.Name = Text(row, "GameFontNormalSmall", 118, "LEFT", C.ink)
        row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
        row.Name:SetWordWrap(false)
        row.Cols = {}
        for c, x in ipairs({ 140, 246 }) do
            local fs = Text(row, "GameFontNormalSmall", 104, "RIGHT", C.ink)
            fs:SetPoint("LEFT", x, 0)
            fs:SetWordWrap(false)
            row.Cols[c] = fs
        end
        row.Best = Text(row, "GameFontNormalSmall", 86, "RIGHT", C.ink)
        row.Best:SetPoint("RIGHT", -4, 0)
        row.Best:SetWordWrap(false)
        row:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetHyperlink("item:" .. self.itemID)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        prices.rows[i] = row
    end

    return prices
end
ns.views.prices = { create = CreatePrices, refresh = function() ns.RefreshPrices() end }

-- Llegan muchos precios seguidos al buscar: se repinta una vez, en el siguiente fotograma
local soon = CreateFrame("Frame")
soon:Hide()
soon:SetScript("OnUpdate", function(self)
    self:Hide()
    ns.RefreshPrices()
    ns.RefreshFlips()
end)
function ns.RefreshPricesSoon()
    if (prices and prices:IsShown()) or (flips and flips:IsShown()) then soon:Show() end
end

-- ------------------------------------------------------------
-- Apartado «Esencias»: comprar una forma, convertirla (1 superior = 3 inferiores) y vender la otra
-- ------------------------------------------------------------
-- Solo con precios actuales: lo visto en la subasta (tus búsquedas, Auctionator, MasterCraft), la base de
-- datos de Auctionator de hoy o la última búsqueda del panel. Con el de mercado de TSM no hay veredicto.

local F_ROW = 46

-- Precio por unidad en la subasta que se mira, de dónde sale y cuándo; nil si no es actual
local function FlipPrice(itemID)
    local house = ns.ViewHouse()
    if ns.Viewing() then
        local s = ns.Seen(house)[itemID]
        if s then return s.p, "subasta", s.t end
        return
    end
    local p, source, t = ns.RawPrice(itemID, house)
    if p and source ~= "mercado" then return p, source, t end
end

local function SourceText(source, t)
    if source == "subasta" and t then return ns.Ago(t) end
    if source == "Auctionator" then return "Auctionator, hoy" end
    return "última búsqueda"
end

-- Los dos sentidos de una pareja; devuelve el mejor (aunque pierda) o nil si falta un precio
function ns.EssenceFlip(greater, lesser)
    local g, gSource, gTime = FlipPrice(greater)
    local l, lSource, lTime = FlipPrice(lesser)
    if not (g and l) then return nil, g, l end
    local keep = 1 - ns.Cut(ns.ViewHouse()) / 100
    local down = { buy = greater, sell = lesser, cost = g, income = math.floor(3 * l * keep) } -- 1 sup -> 3 inf
    local up = { buy = lesser, sell = greater, cost = 3 * l, income = math.floor(g * keep) }   -- 3 inf -> 1 sup
    for _, f in ipairs({ down, up }) do
        f.profit = f.income - f.cost
        f.margin = f.profit / f.cost * 100
    end
    local best = down.profit >= up.profit and down or up
    best.g, best.l, best.gSource, best.gTime, best.lSource, best.lTime = g, l, gSource, gTime, lSource, lTime
    return best, g, l
end

local function ShowFlipTooltip(row)
    local pair = row.pair
    local f, g, l = ns.EssenceFlip(pair[1], pair[2])
    local gName = C_Item.GetItemInfo(pair[1]) or ("objeto " .. pair[1])
    local lName = C_Item.GetItemInfo(pair[2]) or ("objeto " .. pair[2])
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText("Esencia " .. pair[3]:lower())
    if not f then
        GameTooltip:AddLine(("Falta el precio actual de %s. Búscala en la subasta (o con Auctionator) para calcularlo."):format(
            not g and gName or lName), 1, .5, .2, true)
        return GameTooltip:Show()
    end
    GameTooltip:AddDoubleLine(gName, ns.Money(f.g) .. "  |cff888888" .. SourceText(f.gSource, f.gTime) .. "|r", 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine(lName, ns.Money(f.l) .. "  |cff888888" .. SourceText(f.lSource, f.lTime) .. "|r", 1, 1, 1, 1, 1, 1)
    GameTooltip:AddLine(" ")
    local down = f.buy == pair[1]
    GameTooltip:AddDoubleLine(down and "Compras 1 superior" or "Compras 3 inferiores", ns.Money(f.cost), 1, .82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine((down and "Vendes 3 inferiores, sin el %g%% de comisión" or "Vendes 1 superior, sin el %g%% de comisión")
        :format(ns.Cut(ns.ViewHouse())), ns.Money(f.income), 1, .82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("Resultado por conversión", ns.Signed(f.profit), 1, .82, 0, 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Es el precio más barato de cada una: si compras muchas, las siguientes saldrán más caras y "
        .. "al vender muchas tendrás que bajar el precio.", .6, .6, .6, true)
    GameTooltip:AddLine("Si ya tienes esencias, convertir sin comprar siempre compensa cuando la otra vale más: "
        .. "es el sombreado azul de las bolsas.", .6, .6, .6, true)
    GameTooltip:Show()
end

function ns.RefreshFlips()
    if not (flips and flips:IsShown()) then return end
    for _, row in ipairs(flips.rows) do
        local pair = row.pair
        local f, g, l = ns.EssenceFlip(pair[1], pair[2])
        local result, color = "Sin datos", { 0.36, 0.29, 0.24 }
        if not f then
            row.Way:SetText("Falta un precio actual de " .. (not g and "la superior" or "la inferior"))
        elseif f.profit <= 0 then
            row.Way:SetText("Ahora no compensa en ningún sentido")
            result = "No compensa"
        else
            row.Way:SetText(f.buy == pair[1] and "Compra 1 superior, convierte y vende 3 inferiores"
                or "Compra 3 inferiores, convierte y vende 1 superior")
            result, color = ("+%s (%d%%)"):format(ns.Money(f.profit), f.margin), C.green
        end
        row.Prices:SetText(("1 superior %s · 3 inferiores %s"):format(g and ns.Money(g) or "?", l and ns.Money(l * 3) or "?"))
        row.Result:SetText(result)
        row.Tag:SetVertexColor(color[1], color[2], color[3], 1)
    end
end

local function CreateFlips(panel)
    flips = CreateFrame("Frame", "KovSuiteDisenchantFlips", panel)
    flips.rows = {}
    for i, pair in ipairs(ns.ESSENCE_PAIRS) do
        local row = CreateFrame("Button", nil, flips)
        row:SetSize(INNER, F_ROW)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * (F_ROW + 5))
        ns.Parchment(row)
        S.Block(row, "HIGHLIGHT", 1, 1, 1, 0.25):SetAllPoints()
        row.pair = pair
        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(32, 32)
        icon:SetPoint("LEFT", 7, 0)
        icon:SetTexture(select(5, C_Item.GetItemInfoInstant(pair[1])))
        local name = Text(row, "GameFontNormal", 60, "LEFT", C.ink)
        name:SetPoint("TOPLEFT", 47, -7)
        name:SetText(pair[3])
        row.Prices = Text(row, "GameFontNormalSmall", 230, "LEFT", C.inkSoft)
        row.Prices:SetWordWrap(false)
        row.Prices:SetPoint("TOPLEFT", 112, -9)
        row.Way = Text(row, "GameFontNormalSmall", 295, "LEFT", C.ink)
        row.Way:SetWordWrap(false)
        row.Way:SetPoint("TOPLEFT", 47, -27)
        row.Tag = S.Block(row, "BORDER", 1, 1, 1)
        row.Tag:SetSize(106, 24)
        row.Tag:SetPoint("RIGHT", -8, 0)
        row.Result = Text(row, "GameFontHighlightSmall", 102, "CENTER")
        row.Result:SetPoint("CENTER", row.Tag)
        row:SetScript("OnEnter", ShowFlipTooltip)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        flips.rows[i] = row
    end
    local note = Text(flips, "GameFontHighlightSmall", INNER)
    note:SetPoint("TOPLEFT", 0, -#ns.ESSENCE_PAIRS * (F_ROW + 5) - 4)
    note:SetText("Ganancia por cada conversión, con el precio más barato de cada una y sin la comisión. Usa tus búsquedas, "
        .. "Auctionator y MasterCraft; el precio de mercado de TSM no cuenta. Pasa el ratón por una para ver el detalle.")
    return flips
end
ns.views.flips = { create = CreateFlips, refresh = function() ns.RefreshFlips() end }
