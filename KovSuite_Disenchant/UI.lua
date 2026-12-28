-- KovSuite - Desencantar: panel a la derecha de la casa de subastas, ajustes y comando /kgs.
local ADDON, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local S, Tabs = KovSuite.Style, KovSuite.AuctionTabs
local C = S.COLORS

local DEFAULTS = {
    minProfit = 10, -- beneficio mínimo por objeto, en monedas de plata
    minMargin = 20, -- beneficio mínimo, en % de lo que se paga
    maxPrice = 0,   -- precio máximo de compra, en monedas de oro (0 = sin límite)
    cut = 5,        -- comisión de la subasta de tu facción, en %
    neutralCut = 15, -- comisión de la subasta de Aguasnegras, en %
    qualities = { [2] = true, [3] = true, [4] = true }, -- calidades que se buscan: verde, azul, épico
    minLevel = 5,   -- nivel de objeto mínimo que se busca
    maxLevel = 99,  -- nivel de objeto máximo que se busca
    showAll = false, -- muestra también lo que no cumple los mínimos, aunque pierda dinero
    openLog = true,  -- abre el registro al desencantar
    gearClass = 0,     -- tipo que se busca: 0 todo, 2 armas, 4 armaduras
    bandsView = "buy", -- en «Tramos»: "buy" compra máxima o "value" valor medio
    sort = "profit",
    hidden = false,
    items = {},     -- [itemID] = calidad * 1000 + nivel de objeto, ya consultados
}
ns.db = DEFAULTS
ns.session = { count = 0, least = 0, profit = 0 } -- compras y su beneficio mínimo y medio

local WIDTH, HEIGHT, ROWS, ROW_H = 486, 466, 8, 45 -- ROWS: tarjetas como mucho
local INNER, FILTER_H, FOOT_H = WIDTH - 20, 96, 56
local BAR_X, BAR_W = 242, 122 -- barra de lo peor a lo mejor de cada tarjeta
local OFF_FILL, OFF_INK, CREAM = { 0.27, 0.21, 0.17 }, { 0.62, 0.56, 0.48 }, { 0.96, 0.91, 0.78 } -- botón apagado
local GAIN_INK, LOSS = { 0.12, 0.36, 0.16 }, "|cff8c2e1c"
local panel, status
local offset, view = 0, {}
local scanned = false
local namesPending = false -- hay filas sin nombre porque el juego aún no lo ha cargado

-- Nombre del objeto; los de pérdida se guardan sin él y se pide al mostrarlos
function ns.DealName(deal)
    if not deal.name then
        deal.name = C_Item.GetItemInfo(deal.itemID)
        if not deal.name then
            namesPending = true
            if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(deal.itemID) end
            return "…"
        end
    end
    return deal.name
end

function ns.Print(msg) DEFAULT_CHAT_FRAME:AddMessage("|cffffd100KovSuite Desencantar|r: " .. tostring(msg)) end

-- Iconos de moneda del juego
local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

-- 1 oro 25 plata / 25 plata 30 cobre, con sus iconos (sin cobre a partir de 1 de oro)
function ns.Money(copper)
    local sign = copper < 0 and "-" or ""
    copper = math.floor(math.abs(copper) + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local out = {}
    if g > 0 then out[#out + 1] = g .. GOLD end
    if s > 0 then out[#out + 1] = s .. SILVER end
    if g == 0 and (c > 0 or s == 0) then out[#out + 1] = c .. COPPER end
    return sign .. table.concat(out, " ")
end

-- which: min, net (media) o max
local function Profit(deal, which) return deal.value[which] - deal.price end
-- Las pérdidas, en rojo. red: otro rojo, para texto sobre pergamino
local function Signed(copper, red)
    if copper >= 0 then return ns.Money(copper) end
    local plain = ns.Money(copper):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return (red or "|cffff5555") .. plain .. "|r"
end
ns.LOSS_INK = LOSS
ns.Signed = Signed
-- Los requisitos se miden siempre con la media
local function Margin(deal, price) return (deal.value.net - price) / price * 100 end

-- strict: sin «Ver todo», solo lo que cumple los mínimos (para avisar)
function ns.IsGoodDeal(deal, price, strict)
    if not ns.Wanted(deal.quality, deal.itemLevel, select(6, C_Item.GetItemInfoInstant(deal.itemID))) then return false end
    if ns.db.maxPrice > 0 and price > ns.db.maxPrice * 10000 then return false end
    if ns.db.showAll and not strict then return true end
    return deal.value.net - price >= math.max(1, ns.db.minProfit * 100)
        and Margin(deal, price) >= ns.db.minMargin
end

-- ------------------------------------------------------------
-- Búsqueda automática
-- ------------------------------------------------------------

local AUTO_EVERY = 10  -- segundos entre el final de una búsqueda y la siguiente
local AUTO_HOLD = 30   -- segundos de espera si el jugador u otro addon busca en la subasta
local BELL = 8960      -- SOUNDKIT.READY_CHECK, la campana de «¿Todos listos?»
local auto = { on = false, nextAt = 0, notified = {} }
ns.auto = auto

-- Suena una vez por cada objeto y precio nuevos que cumplen los mínimos
local function Notify()
    local fresh, best = 0, nil
    for _, deal in ipairs(ns.Scanner.deals) do
        local key = deal.itemID .. ":" .. (deal.itemKey.itemLevel or 0) .. ":" .. deal.price
        if ns.IsGoodDeal(deal, deal.price, true) and not auto.notified[key] then
            auto.notified[key] = true
            fresh = fresh + 1
            if not best or deal.value.net - deal.price > best.value.net - best.price then best = deal end
        end
    end
    if fresh == 0 then return end
    PlaySound(SOUNDKIT and SOUNDKIT.READY_CHECK or BELL, "Master")
    if FlashClientIcon then FlashClientIcon() end
    ns.Print(("%d oportunidad%s nueva%s. La mejor: %s por %s, beneficio medio %s."):format(
        fresh, fresh > 1 and "es" or "", fresh > 1 and "s" or "",
        ns.DealName(best), ns.Money(best.price), ns.Money(best.value.net - best.price)))
end

function ns.OnScanDone()
    if not auto.on then return end
    auto.nextAt = GetTime() + AUTO_EVERY
    Notify()
end

function ns.SetAuto(on)
    auto.on = on
    wipe(auto.notified)
    auto.nextAt = 0 -- la primera, ya
end

-- Se llama varias veces por segundo mientras el panel está abierto
local function AutoTick()
    if not auto.on or ns.Scanner:IsRunning() then return end
    local now = GetTime()
    if ns.FullScan() then ns.Scanner.foreignAt = now return end -- cortaría el escaneo del otro addon
    local hold = (ns.Scanner.foreignAt or -math.huge) + AUTO_HOLD
    local busy = ns.Buyer.state == "checking" or ns.Buyer.state == "ready" or ns.Buyer.state == "buying"
    if now >= auto.nextAt and now >= hold and not busy then
        scanned, offset = true, 0
        ns.Scanner:Start()
    end
end

local function AutoLabel()
    if not auto.on then return "Auto" end
    if ns.Scanner:IsRunning() then return "Auto: buscando" end
    local b = ns.Buyer.state
    if b == "checking" or b == "ready" or b == "buying" or ns.FullScan() then return "Auto: pausa" end
    local wait = math.max(auto.nextAt, (ns.Scanner.foreignAt or -math.huge) + AUTO_HOLD) - GetTime()
    return ("Auto: %d s"):format(math.max(0, math.ceil(wait)))
end

-- ------------------------------------------------------------
-- Ver la otra subasta (con lo guardado allí)
-- ------------------------------------------------------------

local MAX_SAVED = 300 -- oportunidades que se guardan de cada búsqueda
local savedCache = {} -- [house] = { at = lista guardada de la que salen, deals = oportunidades listas para mostrar }

-- La subasta que se está mirando: la abierta, salvo que se elija la otra
function ns.ViewHouse() return ns.viewHouse or ns.house or ns.FACTION end
function ns.Viewing() return ns.viewHouse ~= nil and ns.viewHouse ~= (ns.house or ns.FACTION) end

-- Al acabar una búsqueda: se guarda la lista de esa subasta, con los filtros que tenía
function ns.SaveScan(deals)
    local house = ns.house or ns.FACTION
    local list = {}
    for i = 1, math.min(#deals, MAX_SAVED) do
        local d = deals[i]
        list[i] = { d.itemID, d.itemKey.itemLevel or 0, d.quality, d.itemLevel, d.price, d.count,
            d.value.min, d.value.net, d.value.max, d.value.slow and 1 or 0 }
    end
    local q = {}
    for quality in pairs(ns.db.qualities) do q[#q + 1] = quality end
    table.sort(q)
    ns.db.scans = ns.db.scans or {}
    ns.db.scans[house] = { at = time(), deals = list, qualities = q, minLevel = ns.db.minLevel,
        maxLevel = ns.db.maxLevel, gearClass = ns.db.gearClass or 0 }
    savedCache[house] = nil
end

-- La lista guardada de una subasta, como oportunidades (solo para mirar)
local function SavedDeals(house)
    local saved = ns.db.scans and ns.db.scans[house]
    if not saved then return {}, nil end
    local cache = savedCache[house]
    if cache and cache.at == saved then return cache.deals, saved end
    local deals = {}
    for i, e in ipairs(saved.deals) do
        local itemID = e[1]
        deals[i] = { itemID = itemID, itemKey = { itemID = itemID, itemLevel = e[2] }, quality = e[3], itemLevel = e[4],
            price = e[5], count = e[6], value = { min = e[7], net = e[8], max = e[9], slow = e[10] == 1 },
            name = C_Item.GetItemInfo(itemID), icon = select(5, C_Item.GetItemInfoInstant(itemID)), saved = house }
    end
    savedCache[house] = { at = saved, deals = deals }
    return deals, saved
end

-- Lo que se buscó en la lista guardada: «Verde, Azul · nivel 56-60 · armas»
local function SavedFilters(saved)
    local names = { [2] = "Verde", [3] = "Azul", [4] = "Épico" }
    local q = {}
    for _, quality in ipairs(saved.qualities or {}) do q[#q + 1] = names[quality] end
    local text = ("%s · nivel %d-%d"):format(table.concat(q, ", "), saved.minLevel or 0, saved.maxLevel or 0)
    if saved.gearClass == 2 then text = text .. " · armas" elseif saved.gearClass == 4 then text = text .. " · armaduras" end
    return text
end

-- ------------------------------------------------------------
-- Lista
-- ------------------------------------------------------------

local SORTS = {
    profit = function(d) return -Profit(d, "net") end,
    worst = function(d) return -Profit(d, "min") end,
    best = function(d) return -Profit(d, "max") end,
    margin = function(d) return -Margin(d, d.price) end,
    price = function(d) return d.price end,
    count = function(d) return -(d.atPrice or d.count) end,
}

-- Tarjetas que caben: depende del alto del panel y de si los filtros están desplegados
function ns.VisibleRows()
    local free = (panel and panel.height or HEIGHT) - 122 - 6 - FOOT_H - 32 - 18
    if panel and panel.filtersOpen then free = free - FILTER_H - 6 end
    return math.max(1, math.min(ROWS, math.floor(free / ROW_H)))
end

local function BuildView()
    wipe(view)
    local source = ns.Viewing() and SavedDeals(ns.ViewHouse()) or ns.Scanner.deals
    for _, deal in ipairs(source) do
        if ns.IsGoodDeal(deal, deal.price) then view[#view + 1] = deal end
    end
    local key = SORTS[ns.db.sort] or SORTS.profit
    table.sort(view, function(a, b)
        local x, y = key(a), key(b)
        if x ~= y then return x < y end
        if a.itemID ~= b.itemID then return a.itemID < b.itemID end
        return (a.itemKey.itemLevel or 0) < (b.itemKey.itemLevel or 0)
    end)
    offset = math.max(0, math.min(offset, #view - ns.VisibleRows()))
end

local hovered, hoveredRow -- objeto de la lista que muestra el tooltip y su fila

local function AddSavedBreakdown(deal)
    local saved = ns.db.scans and ns.db.scans[deal.saved]
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(("KovSuite Desencantar: guardado en %s"):format(ns.HouseName(deal.saved)), 1, .82, 0)
    if saved then
        GameTooltip:AddLine(("Búsqueda del %s, con los precios y la comisión (%g%%) de entonces."):format(
            date("%d/%m %H:%M", saved.at), ns.Cut(deal.saved)), .6, .6, .6, true)
    end
    for _, line in ipairs({ { "Mínimo", "min" }, { "Media", "net" }, { "Máximo", "max" } }) do
        GameTooltip:AddDoubleLine(("     %s: %s"):format(line[1], ns.Money(deal.value[line[2]])),
            Signed(Profit(deal, line[2])), 1, 1, 1, 0, 1, 0)
    end
    GameTooltip:AddLine("Solo para mirar: para comprar hay que estar en esa subasta.", 1, .5, .2, true)
end

local function AddBreakdown(deal)
    if deal.saved then return AddSavedBreakdown(deal) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("KovSuite Desencantar")
    for i = 3, #deal.band do
        local mat, chance, low, high, counted = unpack(deal.band[i])
        -- Conservador: ni golpes de suerte ni cantidades sin confirmar
        if chance > ns.LUCK_CHANCE then
            if counted then low, high = math.min(low, counted), counted end
            local price = ns.prices[mat]
            local amount = low == high and low or (low .. "-" .. high)
            local name = C_Item.GetItemInfo(mat) or ("objeto " .. mat)
            GameTooltip:AddDoubleLine(("%.4g%%  %s x %s"):format(chance * 100, amount, name),
                price and (ns.Money(price.unit) .. " c/u") or "sin precio", 1, 1, 1, 1, 1, 1)
            if price and price.convert then
                GameTooltip:AddLine(("     vale más convertida en %s: se cuenta así"):format(
                    C_Item.GetItemInfo(price.convert) or ("objeto " .. price.convert)), .35, .8, 1)
            end
            if price and not price.live then
                GameTooltip:AddLine("     nadie lo vende ahora: precio de mercado", 1, .5, .2)
            elseif price and price.market then
                GameTooltip:AddLine(("     mercado %s, ahora %s"):format(ns.Money(price.market), ns.Money(price.live)),
                    .6, .6, .6)
            end
        end
    end
    local real = ns.Learned and ns.Learned(deal.band)
    if real then
        GameTooltip:AddLine(("Media de tus %d desencantados reales de este tramo, no de la tabla:"):format(real.n), .2, 1, .2)
        for mat, qty in pairs(real.qty) do
            GameTooltip:AddLine(("     %.2f x %s por desencantado"):format(qty / real.n,
                C_Item.GetItemInfo(mat) or ("objeto " .. mat)), 1, 1, 1)
        end
    elseif ns.LearnedCount then
        GameTooltip:AddLine(("Media según la tabla: llevas %d de %d desencantados reales de este tramo para usar la tuya.")
            :format(ns.LearnedCount(deal.band), ns.LEARN_MIN), .6, .6, .6, true)
    end
    GameTooltip:AddDoubleLine(("Ventas, menos %g%% de comisión"):format(ns.Cut()), "beneficio")
    for _, line in ipairs({ { "Mínimo", "min" }, { "Media", "net" }, { "Máximo", "max" } }) do
        GameTooltip:AddDoubleLine(("     %s: %s"):format(line[1], ns.Money(deal.value[line[2]])),
            Signed(Profit(deal, line[2])), 1, 1, 1, 0, 1, 0)
    end
    if deal.tsm then
        GameTooltip:AddDoubleLine("Valor según TSM, sin descontar comisión", ns.Money(deal.tsm), .6, .6, .6, 1, 1, 1)
    end
    if deal.value.slow then
        GameTooltip:AddLine("Riesgo: el material principal se vende poco en tu región.", 1, .5, .2, true)
    end
    if deal.value.missing then
        GameTooltip:AddLine("Hay un material sin precio actual ni de mercado: se cuenta como 0.", 1, .5, .2, true)
    end
end

-- El juego y otros addons redibujan el tooltip y borran lo añadido: hay que ponerlo cada vez
local hooked = TooltipDataProcessor and Enum.TooltipDataType and true or false
if hooked then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
        if hovered and tooltip == GameTooltip then AddBreakdown(hovered) end
    end)
end

local function HideRowTooltip()
    hovered, hoveredRow = nil, nil
    GameTooltip:Hide()
end

local function ShowRowTooltip(row)
    local deal = row.deal
    if not deal then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    hovered, hoveredRow = deal, row
    GameTooltip:SetHyperlink("item:" .. deal.itemID)
    if not hooked then AddBreakdown(deal) end
    GameTooltip:Show()
end

local function FillRow(row, deal)
    row.deal = deal
    row:SetShown(deal ~= nil)
    if not deal then return end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[deal.quality]
    row.Edge:SetVertexColor(color and color.r or 1, color and color.g or 1, color and color.b or 1, 1)
    row.Icon:SetTexture(deal.icon)
    row.Name:SetText((deal.value.slow and LOSS .. "!|r " or "") .. ns.DealName(deal))
    -- En oscuro, las unidades a ese precio (ya comprobado); en claro, el total en venta a cualquier precio
    row.Count:SetText(deal.atPrice and tostring(deal.atPrice) or ("|cff7a5c40" .. deal.count .. "|r"))
    row.Price:SetText(ns.Money(deal.price))
    local worst, average, best = Profit(deal, "min"), Profit(deal, "net"), Profit(deal, "max")
    row.Worst:SetText(Signed(worst, LOSS))
    row.Average:SetText(Signed(average, LOSS))
    row.Best:SetText(Signed(best, LOSS))
    row.Margin:SetText(("%d%%"):format(math.min(9999, math.floor(Margin(deal, deal.price)))))
    local low, high = math.min(0, worst), math.max(0, best)
    local span = math.max(1, high - low)
    row.Bad:SetWidth(math.max(1, -low / span * BAR_W))
    row.Bad:SetShown(low < 0)
    row.Mid:SetPoint("CENTER", row.Good, "LEFT", (average - low) / span * BAR_W, 0)
    row.Selected:SetShown(ns.Buyer.deal == deal)
end

local emptyHint = "" -- con la lista vacía, por qué: se escribe en el hueco de la lista (el estado tiene una sola línea)
local function DefaultStatus()
    emptyHint = ""
    if ns.Viewing() then
        local house = ns.ViewHouse()
        local _, saved = SavedDeals(house)
        if not saved then
            return ("|cff33ccffAún no hay ninguna búsqueda guardada de %s.|r Se guarda al buscar allí."):format(ns.HouseName(house))
        end
        local text = ("|cff33ccff%s, búsqueda del %s|r (%s): %d oportunidades"):format(ns.HouseName(house),
            date("%d/%m %H:%M", saved.at), SavedFilters(saved), #view)
        if #view > ns.VisibleRows() then text = text .. (" (%d-%d, usa la rueda)"):format(offset + 1, math.min(#view, offset + ns.VisibleRows())) end
        return text
    end
    if not scanned then return "Pulsa Buscar para empezar." end
    local text = ("%d oportunidades"):format(#view)
    local stats, closest = ns.Scanner.stats, ""
    if #view == 0 and stats and not ns.Scanner:IsRunning() then
        text = text .. (": %d objetos en la subasta, %d en tus filtros"):format(stats.received, stats.inFilters)
        -- El más cercano sale de la lista, que ya no tiene lo que no se puede desencantar
        local bestGap, bestID
        for _, deal in ipairs(ns.Scanner.deals) do
            local gap = Profit(deal, "net")
            if (not bestGap or gap > bestGap)
                and ns.Wanted(deal.quality, deal.itemLevel, select(6, C_Item.GetItemInfoInstant(deal.itemID))) then
                bestGap, bestID = gap, deal.itemID
            end
        end
        if bestGap then
            local name = C_Item.GetItemInfo(bestID) or ("objeto " .. bestID)
            closest = ("El más cercano, %s, %s %s."):format(name,
                bestGap < 0 and "pierde" or "gana", ns.Money(math.abs(bestGap)))
            if bestGap < 0 and not ns.db.showAll then
                closest = closest .. "\n|cffaaaaaaMarca Ver todo para ver lo que pierde y a qué distancia está.|r"
            end
        end
    end
    if #view > ns.VisibleRows() then text = text .. (" (%d-%d, usa la rueda)"):format(offset + 1, math.min(#view, offset + ns.VisibleRows())) end
    if ns.Scanner.skipped > 0 then
        text = text .. (" |cffaaaaaa%d sin datos: repite|r"):format(ns.Scanner.skipped)
    end
    emptyHint = closest
    return text
end

local function DetailText()
    if ns.Viewing() then
        return ("|cffaaaaaaViendo lo guardado de %s: solo para mirar. Clic en el nombre de la subasta, arriba, o en Buscar para volver a %s.|r"):format(
            ns.HouseName(ns.ViewHouse()), ns.HouseName(ns.house or ns.FACTION))
    end
    local b = ns.Buyer
    if b.state == "checking" then return "Comprobando el precio actual…" end
    if b.state == "buying" then return "Comprando…" end
    if b.state == "gone" then return ("%s: ya no queda a buen precio."):format(ns.DealName(b.deal)) end
    if b.state == "ready" then
        local worst = b.deal.value.min - b.price
        return ("|cffffd76a%s|r\nPrecio comprobado ahora. %s"):format(ns.DealName(b.deal), worst < 0
            and ("Si sale lo peor, pierdes %s."):format(ns.Money(-worst)) or "No puedes perder con estos precios.")
    end
    local text = "|cffaaaaaaHaz clic en un objeto para comprobar su precio.|r"
    if ns.session.count > 0 then
        text = ("Compras: %d. Beneficio: mínimo %s, media %s"):format(
            ns.session.count, Signed(ns.session.least), ns.Money(ns.session.profit))
    end
    if ns.Scanner.priced then
        text = text .. ("\n|cffaaaaaaPrecios de %d de %d materiales, leídos a las %s.|r"):format(
            ns.Scanner.priced, #ns.Scanner.mats, ns.Scanner.pricedAt)
    end
    return text
end

-- message: texto de estado; sin él se muestra el resumen de la lista
function ns.Refresh(message)
    status = message
    if not panel then return end
    BuildView()
    for i = 1, ROWS do FillRow(panel.rows[i], i <= ns.VisibleRows() and view[offset + i] or nil) end
    emptyHint = ""
    panel.Status:SetText(status or DefaultStatus())
    panel.Empty:SetText(emptyHint)
    panel.Scan:SetText(ns.Scanner:IsRunning() and "Parar" or "Buscar")
    panel.Auto:SetText(AutoLabel())
    panel.Auto:SetColors(auto.on and C.green or OFF_FILL, auto.on and { 1, 1, 1 } or CREAM)
    panel.Detail:SetText(DetailText())
    local ready = ns.Buyer.state == "ready"
    panel.Buy:SetEnabled(ready)
    panel.Buy:SetText(ready and ("Comprar por " .. ns.Money(ns.Buyer.price)) or "Comprar")
end

-- ------------------------------------------------------------
-- Construcción
-- ------------------------------------------------------------

local function Text(parent, font, justify, width, color)
    local fs = S.Text(parent, font, width, color)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

-- Botón liso con el texto y el estado de un botón normal
function ns.FlatButton(parent, w, h, fill, ink)
    local b = S.FlatButton(parent, w, h)
    local enable = b.SetEnabled
    b.text, b.fill, b.ink = "", fill, ink or { 1, 1, 1 }
    local function Paint(self) self:SetLook(self.text, self.off and OFF_FILL or self.fill, self.off and OFF_INK or self.ink) end
    function b:SetText(text) self.text = text Paint(self) end
    function b:SetEnabled(on) enable(self, on) self.off = not on Paint(self) end
    function b:SetColors(newFill, newInk) self.fill, self.ink = newFill, newInk Paint(self) end
    return b
end

-- Fondo de pergamino en un hueco del marco
function ns.Parchment(frame)
    local t = S.Block(frame, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3])
    t:SetAllPoints()
    return t
end

-- Fila de una tabla sobre pergamino: rayada, y más oscura al pasar el ratón
function ns.Stripe(row, i)
    if i % 2 == 0 then S.Block(row, "BACKGROUND", 0.42, 0.29, 0.12, 0.10):SetAllPoints() end
    S.Block(row, "HIGHLIGHT", 0.42, 0.29, 0.12, 0.16):SetAllPoints()
end

local function AddTooltip(widget, title, text)
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        GameTooltip:AddLine(text, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Tras cambiar un ajuste: el objeto ya comprobado puede no cumplir los nuevos
local function SettingsChanged()
    ns.UpdateFilterText()
    if ns.RefreshBands then ns.RefreshBands() end -- la compra máxima depende de los mínimos
    if ns.Scanner:IsRunning() then return ns.Refresh(status) end -- sin borrar «Buscando…»
    local b = ns.Buyer
    if b.state == "ready" and not ns.IsGoodDeal(b.deal, b.price) then b:Clear() end
    ns.Refresh()
end

local function NumberBox(label, key, x, y, width, tip, decimals)
    local parent = panel.Filters
    local fs = Text(parent, "GameFontNormalSmall", "LEFT", nil, C.ink)
    fs:SetPoint("TOPLEFT", x, y - 5)
    fs:SetText(label)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetSize(width, 21)
    box:SetPoint("LEFT", fs, "RIGHT", 6, 0)
    S.Block(box, "BACKGROUND", C.brown[1], C.brown[2], C.brown[3]):SetAllPoints()
    local paper = S.Block(box, "BORDER", 1, 0.97, 0.89)
    paper:SetPoint("TOPLEFT", 1, -1)
    paper:SetPoint("BOTTOMRIGHT", -1, 1)
    box:SetFontObject("GameFontNormalSmall")
    box:SetTextColor(C.ink[1], C.ink[2], C.ink[3])
    box:SetShadowColor(0, 0, 0, 0)
    box:SetTextInsets(6, 4, 0, 0)
    box:SetAutoFocus(false)
    box:SetNumeric(not decimals)
    box:SetMaxLetters(decimals and 8 or 5)
    box:SetText(tostring(ns.db[key]))
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    -- Se aplica mientras se escribe: un clic fuera no quita el foco en WoW. Si lo escrito no vale
    -- (vacío, letras…), se queda el valor anterior y vuelve a la caja al salir de ella.
    box:SetScript("OnTextChanged", function(self, userInput)
        if not userInput then return end
        local value = tonumber((self:GetText():gsub(",", ".")))
        if value and value >= 0 and value < 1e6 and value ~= ns.db[key] then
            ns.db[key] = value
            SettingsChanged()
        end
    end)
    box:SetScript("OnEditFocusLost", function(self) self:SetText(tostring(ns.db[key])) end)
    AddTooltip(box, label, tip)
    panel.Boxes = panel.Boxes or {}
    panel.Boxes[key] = box
end

local QUALITY_TIP = "Marca las calidades que quieres buscar. Con menos calidades la búsqueda tarda menos. "
    .. "Si cambias algo después de buscar, la lista se filtra al momento; para ver objetos nuevos, vuelve a buscar."
-- get() dice si está marcada; set(marcada) guarda el cambio
local function CheckBox(label, color, x, y, get, set, title, tip)
    local check = CreateFrame("CheckButton", nil, panel.Filters, "UICheckButtonTemplate")
    check:SetSize(24, 24)
    check:SetPoint("TOPLEFT", x, y)
    check:SetChecked(get())
    local fs = Text(panel.Filters, "GameFontNormalSmall", "LEFT", nil, color)
    fs:SetPoint("LEFT", check, "RIGHT", 0, 0)
    fs:SetText(label)
    check:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        SettingsChanged()
    end)
    AddTooltip(check, title, tip)
    return check
end

local QUALITY_INK = { [2] = { 0.12, 0.42, 0.10 }, [3] = { 0.08, 0.32, 0.62 }, [4] = { 0.47, 0.20, 0.66 } }
local QUALITY_NAME = { [2] = "Verde", [3] = "Azul", [4] = "Épico" }
local function QualityBox(quality, x)
    return CheckBox(QUALITY_NAME[quality], QUALITY_INK[quality], x, -6, function() return ns.db.qualities[quality] == true end,
        function(on) ns.db.qualities[quality] = on or nil end, "Calidad", QUALITY_TIP)
end

local SORT_ORDER = { "profit", "margin", "worst", "best", "price", "count" }
local SORT_NAME = { profit = "beneficio medio", margin = "% de beneficio", worst = "lo peor", best = "lo mejor",
    price = "precio", count = "cantidad" }

-- Lo que se está filtrando, a la vista aunque los filtros estén plegados
function ns.UpdateFilterText()
    if not panel then return end
    local db, q = ns.db, {}
    for quality = 2, 4 do
        if db.qualities[quality] then q[#q + 1] = QUALITY_NAME[quality] end
    end
    local text = ("%s · nivel %d-%d"):format(#q > 0 and table.concat(q, ", ") or "Ninguna calidad", db.minLevel, db.maxLevel)
    if db.maxPrice > 0 then text = text .. (" · hasta %g de oro"):format(db.maxPrice) end
    panel.FilterText:SetText(text)
    panel.Sort:SetText("Orden: " .. (SORT_NAME[db.sort] or SORT_NAME.profit))
end

local function CreateRow(i)
    local row = CreateFrame("Button", nil, panel.List)
    row:SetSize(INNER, ROW_H - 3)
    row:SetPoint("TOPLEFT", 0, -18 - (i - 1) * ROW_H)
    row.Selected = S.Block(row, "BACKGROUND", 1, 0.84, 0.42)
    row.Selected:SetPoint("TOPLEFT", -2, 2)
    row.Selected:SetPoint("BOTTOMRIGHT", 2, -2)
    local paper = S.Block(row, "BORDER", C.parchment[1], C.parchment[2], C.parchment[3])
    paper:SetAllPoints()
    S.Block(row, "HIGHLIGHT", 1, 1, 1, 0.25):SetAllPoints()
    row.Edge = S.Block(row, "ARTWORK", 1, 1, 1) -- color de la calidad
    row.Edge:SetSize(34, 34)
    row.Edge:SetPoint("LEFT", 5, 0)
    row.Icon = row:CreateTexture(nil, "OVERLAY")
    row.Icon:SetSize(30, 30)
    row.Icon:SetPoint("CENTER", row.Edge)
    row.Name = Text(row, "GameFontNormal", "LEFT", 188, C.ink)
    row.Name:SetPoint("TOPLEFT", 46, -6)
    row.Price = Text(row, "GameFontNormalSmall", "LEFT", nil, C.ink)
    row.Price:SetPoint("TOPLEFT", 46, -24)
    row.Count = Text(row, "GameFontNormalSmall", "LEFT", nil, C.ink)
    row.Count:SetPoint("LEFT", row.Price, "RIGHT", 10, 0)
    local unit = Text(row, "GameFontNormalSmall", "LEFT", nil, C.inkSoft)
    unit:SetPoint("LEFT", row.Count, "RIGHT", 3, 0)
    unit:SetText("en venta")
    -- de lo peor a lo mejor: rojo lo que se pierde, verde lo que se gana, y una raya en la media
    row.Good = S.Block(row, "ARTWORK", 0.18, 0.49, 0.24)
    row.Good:SetPoint("TOPLEFT", BAR_X, -8)
    row.Good:SetSize(BAR_W, 9)
    row.Bad = S.Block(row, "OVERLAY", 0.69, 0.27, 0.18)
    row.Bad:SetPoint("TOPLEFT", row.Good)
    row.Bad:SetHeight(9)
    row.Mid = S.Block(row, "OVERLAY", 1, 0.95, 0.82)
    row.Mid:SetSize(3, 13)
    row.Worst = Text(row, "GameFontNormalSmall", "LEFT", nil, C.inkSoft)
    row.Worst:SetPoint("TOPLEFT", BAR_X, -24)
    row.Best = Text(row, "GameFontNormalSmall", "RIGHT", nil, C.inkSoft)
    row.Best:SetPoint("TOPRIGHT", row, "TOPLEFT", BAR_X + BAR_W, -24)
    row.Average = Text(row, "GameFontNormal", "RIGHT", 90, GAIN_INK)
    row.Average:SetPoint("TOPRIGHT", -8, -6)
    row.Margin = Text(row, "GameFontNormalSmall", "RIGHT", 90, C.inkSoft)
    row.Margin:SetPoint("TOPRIGHT", -8, -24)
    row:SetScript("OnClick", function(self)
        if self.deal and self.deal.saved then
            return ns.Print(("solo para mirar: para comprar hay que estar en la subasta de %s."):format(ns.HouseName(self.deal.saved)))
        end
        ns.Buyer:Select(self.deal)
    end)
    row:SetScript("OnEnter", ShowRowTooltip)
    row:SetScript("OnLeave", HideRowTooltip)
    row:SetScript("OnHide", function(self) if hoveredRow == self then HideRowTooltip() end end)
    return row
end

-- A la derecha de la subasta; con AuctionGSI, en el sitio y con el alto de sus columnas.
-- Con la ventana de TSM abierta, la de Blizzard está fuera de la pantalla: se usa el borde derecho.
local function TSMOpen()
    local ok, open = pcall(function() return TSM_API and TSM_API.IsUIVisible("AUCTION") end)
    return ok and open and true or false
end

local placed
local function Place()
    local ahf, cols = _G.AuctionHouseFrame, _G.KovSuiteAGColumns
    local where = "ah"
    if TSMOpen() or not (ahf and ahf:IsShown()) then where = "screen"
    elseif cols then where = "gsi" end
    local height = math.max(HEIGHT, where == "gsi" and cols:GetHeight() or 0)
    if panel.height ~= height then
        panel.height = height
        panel:SetHeight(height)
        ns.Refresh(status)
    end
    if where == placed then return end
    placed = where
    panel:ClearAllPoints()
    if where == "screen" then
        panel:SetPoint("RIGHT", UIParent, "RIGHT", -10, 0)
    elseif where == "gsi" then
        panel:SetPoint("TOPLEFT", cols, "TOPLEFT", 0, 0)
    else
        panel:SetPoint("TOPLEFT", ahf, "TOPRIGHT", 4, -30)
    end
end

-- Apartados del panel: "deals" (oportunidades) o los de ns.views, que se crean al abrirlos
ns.views = {}
local tab = "deals"
function ns.ShowView(key)
    if not panel then return end
    tab = key
    panel.Deals:SetShown(key == "deals")
    for name, v in pairs(ns.views) do
        if name == key and not v.frame then
            v.frame = v.create(panel)
            v.frame:SetPoint("TOPLEFT", 10, -122)
            v.frame:SetPoint("BOTTOMRIGHT", -10, 10)
        end
        if v.frame then v.frame:SetShown(name == key) end
    end
    for name, b in pairs(panel.Tabs) do
        local on = name == key
        b:SetColors(on and C.parchment or OFF_FILL, on and C.ink or CREAM)
    end
    if ns.views[key] then ns.views[key].refresh() end
end

local function ShowFilters(open)
    panel.filtersOpen = open
    panel.Filters:SetShown(open)
    panel.FilterButton:SetText(open and "Filtros  -" or "Filtros  +")
    panel.List:SetPoint("TOPLEFT", 0, open and -(32 + FILTER_H + 6) or -32)
end

local function CreateSales(head)
    local function Amount(label, x, color)
        local fs = Text(head, "GameFontHighlightSmall", "LEFT", 130)
        fs:SetPoint("TOPLEFT", x, -9)
        fs:SetText(label)
        local money = Text(head, "GameFontNormalLarge", "LEFT", 130)
        money:SetPoint("TOPLEFT", x, -26)
        money:SetTextColor(color[1], color[2], color[3])
        return money, fs
    end
    panel.Sold = Amount("Vendido, por cobrar", 10, { 1, 0.84, 0.42 })
    panel.Active, panel.ActiveLabel = Amount("En venta", 150, { 1, 0.95, 0.82 })
    local hover = CreateFrame("Frame", nil, head)
    hover:SetPoint("TOPLEFT")
    hover:SetSize(280, 56)
    hover:EnableMouse(true)
    hover:SetScript("OnEnter", function(self)
        local d = ns.CurrentSales()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("Tus subastas")
        if not d then
            GameTooltip:AddLine("Aún no se han consultado.", 1, 1, 1)
        else
            GameTooltip:AddDoubleLine(("Vendido, por cobrar (%d)"):format(d.soldCount), ns.Money(d.sold), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine(("Restante: en venta (%d), si se vende todo"):format(d.activeCount), ns.Money(d.active), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(("%s. Ya sin el %g%% de comisión. Lo vendido llega por correo."):format(
                ns.HouseName(ns.ViewHouse()), ns.Cut(ns.ViewHouse())), .6, .6, .6, true)
            if d.bidOnly > 0 then
                GameTooltip:AddLine(("%d subastas sin compra directa: cuentan por la puja actual."):format(d.bidOnly), .6, .6, .6, true)
            end
            GameTooltip:AddLine("Actualizado: " .. date("%d/%m %H:%M", d.at) .. ". Se repasa cada minuto con la subasta abierta.",
                .6, .6, .6, true)
            local otherHouse = ns.ViewHouse() == ns.FACTION and ns.NEUTRAL or ns.FACTION
            local o = ns.db.salesBy and ns.db.salesBy[otherHouse]
            if o then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(("En %s (a las %s):"):format(ns.HouseName(otherHouse), date("%d/%m %H:%M", o.at)), 1, .82, 0)
                GameTooltip:AddDoubleLine("     Vendido", ns.Money(o.sold), 1, 1, 1, 1, 1, 1)
                GameTooltip:AddDoubleLine(("     Restante (%d)"):format(o.activeCount), ns.Money(o.active), 1, 1, 1, 1, 1, 1)
            end
        end
        GameTooltip:Show()
    end)
    hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function CreateFilters()
    local f = CreateFrame("Frame", nil, panel.Deals)
    panel.Filters = f
    f:SetSize(INNER, FILTER_H)
    f:SetPoint("TOPLEFT", 0, -32)
    ns.Parchment(f)
    panel.Qualities = { QualityBox(2, 8), QualityBox(3, 78), QualityBox(4, 142) }
    -- Tipo: cada clic pasa a la siguiente opción
    panel.GearClass = ns.FlatButton(f, 116, 22, C.brown)
    panel.GearClass:SetPoint("TOPLEFT", 214, -7)
    panel.GearClass:SetScript("OnClick", function()
        local nextClass = { [0] = 2, [2] = 4, [4] = 0 }
        ns.db.gearClass = nextClass[ns.db.gearClass or 0] or 0
        ns.UpdateGearClass()
        SettingsChanged()
    end)
    AddTooltip(panel.GearClass, "Tipo", "Clic para cambiar entre todo, solo armas o solo armaduras. Con un solo tipo "
        .. "la búsqueda tarda menos. En verde, armas y armaduras dan materiales distintos.")
    panel.ShowAll = CheckBox("Ver todo", C.ink, 346, -6, function() return ns.db.showAll end,
        function(on) ns.db.showAll = on end, "Ver todo",
        "Muestra también lo que no cumple Mín. plata y Mín. %, aunque pierda dinero (en rojo), para ver a qué "
            .. "distancia está el mercado. De lo que pierde se guardan los " .. 200 .. " que menos pierden. Máx. oro sigue contando.")

    NumberBox("Mín. plata", "minProfit", 12, -38, 48, "Beneficio medio que debe dejar el objeto, en monedas de plata (100 = 1 de oro).")
    NumberBox("Mín. %", "minMargin", 162, -38, 48, "Beneficio medio que debe dejar el objeto, respecto a lo que pagas.")
    NumberBox("Máx. oro", "maxPrice", 290, -38, 58,
        "Precio máximo de compra por objeto, en monedas de oro. Admite decimales (1,5 = 1 de oro y 50 de plata). 0 = sin límite.", true)
    local LEVEL_TIP = "Nivel de objeto (no el requerido) que se busca. Un rango corto acorta la búsqueda: "
        .. "se piden menos objetos y menos materiales. El desencantado cambia cada 5 niveles: 46-50, 56-60..."
    NumberBox("Nivel", "minLevel", 12, -68, 40, LEVEL_TIP)
    NumberBox("a", "maxLevel", 102, -68, 40, LEVEL_TIP)

    -- Orden de la lista: cada clic pasa al siguiente
    panel.Sort = ns.FlatButton(f, 186, 22, C.brown)
    panel.Sort:SetPoint("TOPLEFT", 214, -67)
    panel.Sort:SetScript("OnClick", function()
        local at = 1
        for i, key in ipairs(SORT_ORDER) do if key == ns.db.sort then at = i end end
        ns.db.sort = SORT_ORDER[at % #SORT_ORDER + 1]
        ns.UpdateFilterText()
        ns.Refresh(status)
    end)
    AddTooltip(panel.Sort, "Orden de la lista", "Clic para cambiar: beneficio medio, % de beneficio, lo peor que puede salir, "
        .. "lo mejor que puede salir, precio o cantidad en venta.")
    ns.UpdateGearClass()
end

local function CreatePanel()
    -- Hija de UIParent y no de la subasta, para no contaminar (taint) la interfaz de Blizzard
    panel = CreateFrame("Frame", "KovSuiteDisenchantPanel", UIParent, "BackdropTemplate")
    panel:SetSize(WIDTH, HEIGHT)
    panel:SetFrameStrata("HIGH")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    S.Wood(panel)
    local strip = S.Block(panel, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    strip:SetPoint("TOPLEFT", 4, -4)
    strip:SetPoint("TOPRIGHT", -4, -4)
    strip:SetHeight(24)
    local name = Text(panel, "GameFontNormal")
    name:SetPoint("LEFT", strip, 8, 0)
    name:SetText("KovSuite Desencantar")
    Tabs:Attach(panel)
    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetSize(26, 26)
    close:SetPoint("TOPRIGHT", -3, -3)
    close:SetScript("OnClick", function() ns.Toggle(false) end)

    -- Cabecera: tus subastas. Ilustración: ID de una pantalla de carga de Forever
    local head = S.Head(panel, 28, 56, 7963775, 250)
    CreateSales(head)
    -- Selector de subasta: clic para ver lo guardado de la otra
    local house = ns.FlatButton(head, 166, 24, C.strip, { 1, 0.91, 0.66 })
    house:SetPoint("RIGHT", -8, 0)
    house:SetScript("OnClick", function()
        local open = ns.house or ns.FACTION
        ns.SetViewHouse(not ns.Viewing() and (open == ns.FACTION and ns.NEUTRAL or ns.FACTION) or nil)
    end)
    AddTooltip(house, "Subasta", "Clic para ver la otra subasta: tu última búsqueda allí, tus ventas y los "
        .. "precios vistos allí. Son datos guardados, no en directo: el juego solo deja consultar la subasta que "
        .. "tienes delante. Otro clic, o Buscar, vuelve a esta.")
    panel.HouseButton = house

    -- Apartados
    panel.Tabs = {}
    local x = 10
    local function Tab(key, text, width, title, tip, onClick)
        local b = ns.FlatButton(panel, width, 26, OFF_FILL, CREAM)
        b:SetPoint("TOPLEFT", x, -90)
        b:SetText(text)
        b:SetScript("OnClick", onClick or function() ns.ShowView(key) end)
        AddTooltip(b, title, tip)
        x = x + width + 3
        if not onClick then panel.Tabs[key] = b end
        return b
    end
    Tab("deals", "Oportunidades", 112, "Oportunidades", "Equipo que da beneficio al desencantarlo, y comprarlo.")
    Tab("bands", "Tramos", 80, "Tramos", "Cuánto vale desencantar según el nivel y la rareza, y cuánto pagar como mucho. "
        .. "Clic en una casilla para buscar ese tramo.")
    Tab("prices", "Precios", 80, "Precios por subasta", "El precio de cada material en tu facción y en Aguasnegras, "
        .. "con su antigüedad, y dónde te queda más tras la comisión.")
    Tab("flips", "Esencias", 86, "Flip de esencias", "Si compensa comprar esencias superiores para venderlas convertidas "
        .. "en inferiores, o al revés, con los precios de tus búsquedas, Auctionator y MasterCraft.")
    panel.Log = Tab("log", "Registro", 96, "Registro", "Lo que has desencantado y lo que has ganado o perdido con cada objeto. "
        .. "También con /kgs registro, en cualquier sitio.", function() ns.ToggleLog() end)

    -- Oportunidades
    local deals = CreateFrame("Frame", nil, panel)
    panel.Deals = deals
    deals:SetPoint("TOPLEFT", 10, -122)
    deals:SetPoint("BOTTOMRIGHT", -10, 6)

    panel.FilterButton = ns.FlatButton(deals, 78, 26, OFF_FILL, { 1, 0.84, 0.42 })
    panel.FilterButton:SetPoint("TOPLEFT")
    panel.FilterButton:SetScript("OnClick", function()
        ShowFilters(not panel.filtersOpen)
        ns.Refresh(status)
    end)
    AddTooltip(panel.FilterButton, "Filtros", "Calidad, nivel, tipo, beneficio mínimo, precio máximo y orden de la lista.")
    panel.FilterText = Text(deals, "GameFontHighlightSmall", "LEFT", 186)
    panel.FilterText:SetPoint("LEFT", panel.FilterButton, "RIGHT", 8, 0)

    panel.Scan = ns.FlatButton(deals, 80, 26, C.blue)
    panel.Scan:SetPoint("TOPRIGHT")
    panel.Scan:SetScript("OnClick", function()
        if ns.Scanner:IsRunning() then return ns.Scanner:Stop() end
        ns.SetViewHouse(nil)
        scanned, offset = true, 0
        ns.Scanner:Start()
    end)
    panel.Auto = ns.FlatButton(deals, 104, 26, OFF_FILL, CREAM)
    panel.Auto:SetPoint("RIGHT", panel.Scan, "LEFT", -4, 0)
    panel.Auto:SetScript("OnClick", function()
        ns.SetAuto(not auto.on)
        ns.Refresh(status)
    end)
    AddTooltip(panel.Auto, "Búsqueda automática",
        "Busca cada " .. AUTO_EVERY .. " segundos y suena una campana si aparece algo nuevo que cumple tus mínimos. "
            .. "Espera mientras compras y durante " .. AUTO_HOLD .. " segundos si buscas tú en la subasta. "
            .. "Se apaga al cerrar la subasta o al cambiar a la otra pestaña. Clic otra vez para apagarla.")

    local list = CreateFrame("Frame", nil, deals)
    panel.List = list
    list:SetSize(INNER, 18 + ROWS * ROW_H)
    CreateFilters()
    panel.Status = Text(list, "GameFontHighlightSmall", "LEFT", INNER)
    panel.Status:SetPoint("TOPLEFT", 0, -1)
    panel.rows = {}
    for i = 1, ROWS do panel.rows[i] = CreateRow(i) end
    panel.Empty = Text(list, "GameFontNormal", "CENTER", INNER - 40)
    panel.Empty:SetWordWrap(true)
    panel.Empty:SetPoint("TOP", 0, -46)
    ShowFilters(false)

    deals:EnableMouseWheel(true)
    deals:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 2
        ns.Refresh(status)
    end)

    -- Pie: lo elegido y comprar
    local foot = S.Block(deals, "BACKGROUND", C.strip[1], C.strip[2], C.strip[3])
    foot:SetPoint("BOTTOMLEFT", -6, 0)
    foot:SetPoint("BOTTOMRIGHT", 6, 0)
    foot:SetHeight(FOOT_H)
    panel.Detail = Text(deals, "GameFontHighlightSmall", "LEFT", INNER - 226)
    panel.Detail:SetWordWrap(true)
    panel.Detail:SetPoint("LEFT", foot, "LEFT", 10, 0)
    panel.Buy = ns.FlatButton(deals, 206, 32, C.red)
    panel.Buy:SetPoint("RIGHT", foot, "RIGHT", -8, 0)
    panel.Buy:SetScript("OnClick", function() ns.Buyer:Buy() end)

    local elapsed = 0
    panel:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.2 then return end
        elapsed = 0
        Place()
        AutoTick()
        if auto.on then panel.Auto:SetText(AutoLabel()) end
        if namesPending then
            namesPending = false
            ns.Refresh(status)
        end
    end)
    ns.UpdateFilterText()
    ns.ShowView("deals")
end

-- ------------------------------------------------------------
-- Arranque
-- ------------------------------------------------------------

local atAuctionHouse = false

-- Se ve si es la pestaña elegida. Con la ventana de TSM no hay panel de AuctionGSI: se ve siempre.
local function Wanted()
    return atAuctionHouse and not ns.db.hidden and (Tabs:Selected() == "gold" or TSMOpen())
end

local function UpdateShown()
    if Wanted() then
        if not panel then CreatePanel() end
        placed = nil
        Place()
        ns.UpdateTitle()
        panel:Show()
        ns.Refresh()
        ns.UpdateSales()
    elseif panel then
        ns.SetAuto(false)
        ns.Scanner:Stop()
        ns.Buyer:Clear()
        panel:Hide()
    end
end

Tabs:Register("gold", 2, "Ganar oro", "Interface\\Icons\\INV_Misc_Coin_01", function(selected, user)
    if selected and user then ns.db.hidden = false end
    UpdateShown()
end)

-- Tus subastas en la subasta que se mira
function ns.CurrentSales()
    return ns.db.salesBy and ns.db.salesBy[ns.ViewHouse()]
end

function ns.UpdateTitle()
    if not panel then return end
    panel.HouseButton:SetText(ns.Viewing() and ("|cff33ccffViendo %s|r  >"):format(ns.HouseName(ns.ViewHouse()))
        or ("%s  >"):format(ns.HouseName(ns.house)))
end

-- house: la subasta que se quiere mirar; nil, la abierta
function ns.SetViewHouse(house)
    if house == (ns.house or ns.FACTION) then house = nil end
    if house == ns.viewHouse then return end
    if house and ns.Buyer.state == "buying" then return end
    ns.viewHouse = house
    if house then ns.Buyer:Clear() end
    offset = 0
    ns.UpdateTitle()
    ns.UpdateSales()
    if ns.RefreshBands then ns.RefreshBands() end
    if ns.RefreshPrices then ns.RefreshPrices() end
    if ns.RefreshFlips then ns.RefreshFlips() end
    ns.Refresh()
end

function ns.UpdateGearClass()
    if not (panel and panel.GearClass) then return end
    local names = { [0] = "Tipo: todo", [2] = "Tipo: armas", [4] = "Tipo: armaduras" }
    panel.GearClass:SetText(names[ns.db.gearClass or 0] or names[0])
end

-- Desde el apartado «Tramos»: deja los filtros en esa calidad (nil: todas), ese rango de nivel y ese tipo
-- (2 armas, 4 armaduras, nil: todo), Máx. oro en la compra máxima del tramo en cobres (nil: sin límite), y busca
function ns.SearchBand(quality, low, high, maxBuy, gearClass)
    if not panel or ns.Buyer.state == "buying" then return end
    ns.SetViewHouse(nil)
    ns.db.gearClass = gearClass or 0
    ns.db.qualities = quality and { [quality] = true } or { [2] = true, [3] = true, [4] = true }
    ns.db.minLevel, ns.db.maxLevel = low, high
    for i, check in ipairs(panel.Qualities) do check:SetChecked(not quality or i + 1 == quality) end
    panel.Boxes.minLevel:SetText(tostring(low))
    panel.Boxes.maxLevel:SetText(tostring(high))
    -- Redondeado hacia abajo a la plata. 0 es «sin límite»: si no compensa nada, 1 cobre
    ns.db.maxPrice = maxBuy and math.max(0.0001, math.floor(maxBuy / 100) / 100) or 0
    panel.Boxes.maxPrice:SetText(tostring(ns.db.maxPrice))
    ns.UpdateGearClass()
    ns.UpdateFilterText()
    ns.ShowView("deals") -- donde salen los resultados
    if ns.Scanner:IsRunning() then ns.Scanner:Stop() end
    scanned, offset = true, 0
    ns.Scanner:Start()
end

function ns.UpdateSales()
    if not panel then return end
    local d = ns.CurrentSales()
    if not d then
        panel.Sold:SetText("|cffaaaaaa–|r")
        panel.Active:SetText("|cffaaaaaa" .. (ns.Viewing() and "sin datos" or "consultando…") .. "|r")
        panel.ActiveLabel:SetText("En venta")
        return
    end
    panel.Sold:SetText(ns.Money(d.sold))
    panel.Active:SetText(ns.Money(d.active))
    panel.ActiveLabel:SetText(("En venta (%d)"):format(d.activeCount))
end

function ns.Toggle(show)
    -- con la otra pestaña abierta, /kgs trae esta
    if show == nil then show = ns.db.hidden or Tabs:Selected() ~= "gold" end
    ns.db.hidden = not show
    Tabs:Select(show and "gold" or "gear") -- la otra pestaña, si la hay, ocupa el sitio
    UpdateShown()
    if not show then
        ns.Print("panel oculto. Escribe /kgs para volver a mostrarlo.")
    elseif not atAuctionHouse then
        ns.Print("el panel aparecerá al abrir la casa de subastas.")
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name ~= ADDON then return end
        self:UnregisterEvent("ADDON_LOADED")
        KovSuiteDisenchantDB = KovSuiteDisenchantDB or {}
        KovSuiteDisenchantDB.standalone = true -- ya funciona sin KovGoldSuite: no se vuelve a copiar de él
        for key, value in pairs(DEFAULTS) do
            if KovSuiteDisenchantDB[key] == nil then KovSuiteDisenchantDB[key] = value end
        end
        ns.db = KovSuiteDisenchantDB
        ns.db.expressAt, ns.db.expressUnsure = nil, nil -- restos del modo Express, ya retirado
        ns.db.bandsShown = nil -- «Tramos» ya no es una ventana aparte
        ns.PruneSeen()
        if ns.db.hidden and Tabs:Selected() == "gold" then Tabs:Select("gear") end
        local build = select(2, GetBuildInfo())
        if ns.db.build ~= build then -- un parche puede cambiar los objetos
            ns.db.build, ns.db.items = build, {}
        end
    elseif event == "AUCTION_HOUSE_SHOW" then
        atAuctionHouse = true
        UpdateShown()
    else
        atAuctionHouse = false
        ns.viewHouse = nil
        UpdateShown()
        wipe(ns.Scanner.deals) -- los precios ya no valdrán al volver
        scanned = false
    end
end)

-- La ventana de TSM se abre y se cierra sin avisar
local sinceCheck = 0
events:SetScript("OnUpdate", function(_, dt)
    sinceCheck = sinceCheck + dt
    if sinceCheck < 0.3 then return end
    sinceCheck = 0
    if atAuctionHouse and (panel and panel:IsShown() or false) ~= Wanted() then UpdateShown() end
end)

SLASH_KOVSUITEDISENCHANT1 = "/kgs"
SlashCmdList.KOVSUITEDISENCHANT = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "registro" or msg == "log" then return ns.ToggleLog() end
    if msg == "minimapa" then return ns.ToggleMinimapButton() end
    if msg == "esencias" then return ns.EssenceReport() end
    if msg == "debug" then
        ns.db.debug = not ns.db.debug
        return ns.Print("modo debug " .. (ns.db.debug and "activado: verás cada paso del registro de desencantados." or "desactivado."))
    end
    ns.Toggle()
end
