-- KovSuite - Auction GSI: comprar el objeto elegido en las columnas GSI y Ratio
-- Al elegir una fila se pide al servidor su subasta más barata de ahora mismo; el precio de
-- la lista puede ser antiguo y no se usa para comprar. Cada subasta tiene un identificador y
-- un precio fijo: PlaceBid lleva los dos, así que nunca se paga más de lo que dice el botón.

local _, ns = ...
local S = KovSuite.Style
local C = S.COLORS

local RETRY, WAIT_MAX = 4, 16   -- segundos: repetir la consulta, rendirse
local PRICE_LIFE = 60           -- segundos que vale un precio antes de volver a consultarlo
local LOCK = 1.5                -- pausa del botón cuando el precio cambia estando a la vista
local BUY_MAX = 8               -- segundos que se espera la confirmación de una compra
local OFF, WHITE = { 0.45, 0.38, 0.30 }, { 1, 1, 1 }

local card
local sel -- { key, itemKey, listed, state, name, icon, link, auctionID, price, note, ... }
-- sel.state: wait | ready | old | none | commodity | timeout | buying | bought

local function Money(copper, size)
    if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then
        return C_CurrencyInfo.GetCoinTextureString(copper, size)
    end
    return ("%d o %d p %d c"):format(math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100)
end

function ns.KeyOf(k)
    if not (k and k.itemID) then return nil end
    return k.itemID .. ":" .. (k.itemLevel or 0) .. ":" .. (k.itemSuffix or 0)
end

function ns.SelectedKey() return sel and sel.key end

local function Refresh()
    if not card then return end
    card.Hint:SetShown(not sel)
    card.Body:SetShown(sel ~= nil)
    if not sel then return end
    local s = sel
    card.Icon:SetTexture(s.icon or S.ICONS .. "INV_Misc_QuestionMark")
    card.Name:SetText(s.name or "Cargando…")

    local price, note, label, fill, on = "", s.note or "", "Comprar", OFF, false
    if s.state == "wait" then
        price, label = "Consultando…", "Comprobando el precio…"
    elseif s.state == "none" then
        price, note = "No disponible", s.note or "No queda ninguna subasta con precio de compra."
    elseif s.state == "commodity" then
        price, note = "Por cantidades", "Este objeto se compra desde la lista del juego."
    elseif s.state == "timeout" then
        price, note, label, fill, on = "Sin respuesta", "", "Volver a consultar", C.blue, true
    else
        price = Money(s.price, 16)
        if s.state == "buying" then
            label = "Comprando…"
        elseif s.state == "bought" then
            label, note = "Comprado", "Pagado. Lo recibirás por correo."
        elseif s.state == "old" then
            label, note, fill, on = "Actualizar el precio", "El precio puede haber cambiado.", C.blue, true
        elseif GetMoney() < s.price then
            label, note = "No te llega el oro", "Tienes " .. Money(GetMoney(), 12)
        else
            label, fill, on = "Comprar por " .. Money(s.price, 14), C.green, GetTime() >= (s.lock or 0)
            if not on then fill = OFF end
            if note == "" then
                local limit = ns.MaxCopper()
                if limit and s.price > limit then
                    note = "Supera tu oro máximo."
                elseif s.listed and s.price > s.listed then
                    note = "Ha subido: en la lista eran " .. Money(s.listed, 12)
                elseif s.listed and s.price < s.listed then
                    note = "Ha bajado: en la lista eran " .. Money(s.listed, 12)
                end
            end
        end
    end
    card.Price:SetText(price)
    card.Note:SetText(note)
    card.Buy:SetLook(label, fill, WHITE)
    card.Buy:SetEnabled(on)
end

local function Paint()
    Refresh()
    ns.RefreshCells()
end

-- Pide la subasta más barata; espera a tener los datos del objeto y a que el servidor acepte consultas
local function Ask(s)
    if sel ~= s or s.state ~= "wait" then return end
    if not (card and card:IsVisible()) then sel = nil Paint() return end
    local AH, now = C_AuctionHouse, GetTime()
    if now - s.since > WAIT_MAX then s.state = "timeout" Refresh() return end
    local info = AH.GetItemKeyInfo(s.itemKey)
    if info then
        s.name, s.icon = info.itemName, info.iconFileID
        if info.isCommodity then s.state = "commodity" Refresh() return end
        local ready = not AH.IsThrottledMessageSystemReady or AH.IsThrottledMessageSystemReady()
        if ready and (not s.sent or now - s.sent > RETRY) then
            s.sent = now
            pcall(AH.SendSearchQuery, s.itemKey, { { sortOrder = 4, reverseSort = false } }, true) -- 4: precio de compra
        end
        Refresh()
    end
    C_Timer.After(0.3, function() Ask(s) end)
end

local function Check(note)
    local s = sel
    s.state, s.since, s.sent, s.note, s.pages = "wait", GetTime(), nil, note, 0
    Paint()
    Ask(s)
end

function ns.SelectRow(rowData)
    if sel and sel.state == "buying" then return end -- con una compra en marcha no se cambia
    local key = ns.KeyOf(rowData and rowData.itemKey)
    if not key then return end
    local listed = rowData.minPrice
    sel = { key = key, itemKey = rowData.itemKey, listed = listed and listed > 0 and listed or nil }
    Check()
end

-- force: también con una compra en marcha (al cerrar la casa de subastas)
function ns.ClearSelection(force)
    if not sel or (sel.state == "buying" and not force) then return end
    sel = nil
    Paint()
end

-- Resultados del servidor para el objeto elegido
local function Read(s)
    local AH, best = C_AuctionHouse, nil
    for i = 1, AH.GetNumItemSearchResults(s.itemKey) or 0 do
        local r = AH.GetItemSearchResultInfo(s.itemKey, i)
        if r and r.auctionID and (r.buyoutAmount or 0) > 0 and not r.containsOwnerItem and not r.containsAccountItem
            and (not best or r.buyoutAmount < best.buyoutAmount) then
            best = r
        end
    end
    if not best then
        if AH.HasFullItemSearchResults and AH.RequestMoreItemSearchResults
            and not AH.HasFullItemSearchResults(s.itemKey) and s.pages < 5 then
            s.pages = s.pages + 1
            pcall(AH.RequestMoreItemSearchResults, s.itemKey)
            return
        end
        s.state = "none"
        Refresh()
        return
    end
    -- el precio cambia con el botón a la vista: pausa, para no comprar por inercia
    if s.state == "ready" and s.price ~= best.buyoutAmount then
        s.lock = GetTime() + LOCK
        s.note = "El precio acaba de cambiar."
        C_Timer.After(LOCK + 0.05, function() if sel == s then Refresh() end end)
    end
    s.state, s.auctionID, s.price, s.link = "ready", best.auctionID, best.buyoutAmount, best.itemLink
    local stamp = {}
    s.stamp = stamp
    C_Timer.After(PRICE_LIFE, function()
        if sel == s and s.stamp == stamp and s.state == "ready" then s.state, s.note = "old", nil Refresh() end
    end)
    Refresh()
end

local function Bought(s)
    s.state, s.paidID, s.price = "bought", nil, s.paid
    DEFAULT_CHAT_FRAME:AddMessage(("|cff33ff99KovSuite AuctionGSI|r Has comprado %s por %s. Lo recibirás por correo."):format(
        s.link or s.name or "el objeto", Money(s.paid, 12)))
    Refresh()
end

local function Buy()
    local s = sel
    if not s then return end
    if s.state == "old" or s.state == "timeout" then Check() return end
    if s.state ~= "ready" or GetTime() < (s.lock or 0) or GetMoney() < s.price then return end
    s.state, s.note = "buying", nil
    s.paidID, s.paid, s.money = s.auctionID, s.price, GetMoney()
    Refresh()
    if not pcall(C_AuctionHouse.PlaceBid, s.auctionID, s.price) then
        s.paidID = nil
        Check("El juego no ha dejado comprarlo.")
        return
    end
    local id = s.paidID
    C_Timer.After(BUY_MAX, function()
        if sel == s and s.state == "buying" and s.paidID == id then
            Check("Compra sin confirmar: mira el correo antes de repetirla.")
        end
    end)
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR",
                     "PLAYER_MONEY", "AUCTION_HOUSE_CLOSED" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, arg)
    local s = sel
    if not s then return end
    if event == "AUCTION_HOUSE_CLOSED" then
        ns.ClearSelection(true)
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        if ((s.state == "wait" and s.sent) or s.state == "ready") and ns.KeyOf(arg) == s.key then Read(s) end
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        if s.paidID and arg == s.paidID then Bought(s) end
    elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
        if s.state == "buying" then -- paidID se conserva: la confirmación aún podría llegar
            Check("No se pudo comprar; puede que ya se haya vendido.")
        end
    elseif event == "PLAYER_MONEY" then
        if s.state == "buying" and s.money - GetMoney() == s.paid then Bought(s) else Refresh() end
    end
end)

-- Tarjeta «Comprar» del panel. La altura la pone quien la coloca.
function ns.CreateBuyCard(parent, width)
    card = CreateFrame("Frame", nil, parent)
    card:SetWidth(width)
    local p = C.parchment
    S.Block(card, "BACKGROUND", p[1], p[2], p[3]):SetAllPoints()
    local inner = width - 16

    card.Hint = S.Text(card, "GameFontNormal", inner, C.inkSoft)
    card.Hint:SetPoint("TOPLEFT", 8, -10)
    card.Hint:SetText("Para comprar, haz clic en la fila de un objeto, sobre su GSI o su Ratio.")

    local body = CreateFrame("Frame", nil, card)
    body:SetAllPoints()
    card.Body = body
    local back = S.Block(body, "BORDER", C.iconBack[1], C.iconBack[2], C.iconBack[3])
    back:SetPoint("TOPLEFT", 8, -8)
    back:SetSize(32, 32)
    card.Icon = body:CreateTexture(nil, "ARTWORK")
    card.Icon:SetPoint("CENTER", back)
    card.Icon:SetSize(28, 28)
    card.Name = S.Text(body, "GameFontNormal", inner - 40, C.ink, 2)
    card.Name:SetPoint("LEFT", back, "RIGHT", 8, 0)
    card.Price = S.Text(body, "GameFontNormalLarge", inner, C.ink, 1)
    card.Price:SetPoint("TOPLEFT", 8, -46)
    card.Note = S.Text(body, "GameFontNormalSmall", inner, C.red, 2)
    card.Note:SetPoint("TOPLEFT", 8, -67)
    card.Buy = S.FlatButton(body, inner, 28)
    card.Buy:SetPoint("BOTTOMLEFT", 8, 8)
    card.Buy:SetScript("OnClick", Buy)

    -- el objeto exacto que se va a comprar, con sus estadísticas
    local hover = CreateFrame("Frame", nil, body)
    hover:SetPoint("TOPLEFT", 8, -8)
    hover:SetSize(inner, 32)
    hover:EnableMouse(true)
    hover:SetScript("OnEnter", function(self)
        if not (sel and sel.link) then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(sel.link)
        GameTooltip:Show()
    end)
    hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Refresh()
    return card
end
