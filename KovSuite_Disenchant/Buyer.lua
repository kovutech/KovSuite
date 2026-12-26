-- KovSuite - Desencantar: comprueba el precio real de un objeto y lo compra con un clic del jugador.
local ADDON, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local Buyer = { state = "none" } -- none | checking | ready | gone | buying
ns.Buyer = Buyer

local TIMEOUT, MAX_TRIES = 8, 3
local frame = CreateFrame("Frame")
frame:Hide()
local send, deadline, tries = false, 0, 1
local blocked = false -- el juego ha rechazado la última orden de compra

local function SameKey(a, b)
    return type(a) == "table" and a.itemID == b.itemID
        and (a.itemLevel or 0) == (b.itemLevel or 0)
        and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

local function SetState(state, message)
    Buyer.state = state
    frame:SetShown(state == "checking" or state == "buying")
    ns.Refresh(message)
end

function Buyer:Clear()
    self.deal, self.auctionID, self.price = nil, nil, nil
    self.state, send = "none", false
    frame:Hide()
end

local function Query(message)
    Buyer.auctionID, Buyer.price = nil, nil
    send, deadline = true, GetTime() + TIMEOUT
    SetState("checking", message)
end

function Buyer:Select(deal)
    if self.state == "buying" or ns.Scanner:IsRunning() then return end
    self.deal, tries = deal, 1
    Query()
end

local function RemoveDeal(deal)
    for i, d in ipairs(ns.Scanner.deals) do
        if d == deal then
            table.remove(ns.Scanner.deals, i)
            return
        end
    end
end

-- Subasta más barata con precio de compra y que no sea nuestra
local function Cheapest(itemKey)
    local best, count = nil, 0
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount and info.buyoutAmount > 0
            and not info.containsOwnerItem and not info.containsAccountItem then
            count = count + (info.quantity or 1)
            if not best or info.buyoutAmount < best.buyoutAmount then best = info end
        end
    end
    -- Unidades exactamente al precio más barato
    local atPrice = 0
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if best and info and info.buyoutAmount == best.buyoutAmount
            and not info.containsOwnerItem and not info.containsAccountItem then
            atPrice = atPrice + (info.quantity or 1)
        end
    end
    return best, count, atPrice
end

local function OnResults(itemKey)
    local deal = Buyer.deal
    if Buyer.state ~= "checking" or send or not SameKey(itemKey, deal.itemKey) then return end
    -- A veces el servidor contesta vacío aunque haya subastas: se repite
    if C_AuctionHouse.GetNumItemSearchResults(deal.itemKey) == 0
        and not C_AuctionHouse.HasFullItemSearchResults(deal.itemKey) and tries < MAX_TRIES then
        tries = tries + 1
        return Query()
    end
    local best, count, atPrice = Cheapest(deal.itemKey)
    if best and ns.IsGoodDeal(deal, best.buyoutAmount) then
        deal.price, deal.count, deal.atPrice = best.buyoutAmount, count, atPrice
        Buyer.auctionID, Buyer.price = best.auctionID, best.buyoutAmount
        SetState("ready")
    else
        RemoveDeal(deal)
        SetState("gone")
    end
end

-- Hay que llamarla directamente desde el clic: el juego no permite comprar de otra forma.
-- PlaceBid va antes de tocar la interfaz: si se redibuja el panel (y se desactiva el botón)
-- primero, Forever ya no la cuenta como parte del clic y la bloquea. Tampoco vale usar pcall.
function Buyer:Buy()
    if self.state ~= "ready" then return end
    if GetMoney() < self.price then
        return ns.Refresh("|cffff5555No tienes suficiente dinero.|r")
    end
    self.state, blocked = "buying", false
    C_AuctionHouse.PlaceBid(self.auctionID, self.price)
    if blocked then
        return SetState("ready", "|cffff5555El juego ha bloqueado la compra.|r Pulsa otra vez.")
    end
    deadline = GetTime() + TIMEOUT
    SetState("buying")
end

local function OnPurchased(auctionID)
    if Buyer.state ~= "buying" or auctionID ~= Buyer.auctionID then return end
    local value = Buyer.deal.value
    local least, profit = value.min - Buyer.price, value.net - Buyer.price
    ns.session.count = ns.session.count + 1
    ns.session.least = ns.session.least + least
    ns.session.profit = ns.session.profit + profit
    ns.Log.AddPurchase(Buyer.deal.itemID, Buyer.price, value.net)
    ns.Print(("comprado %s por %s. Beneficio: mínimo %s, media %s."):format(
        ns.DealName(Buyer.deal), ns.Money(Buyer.price), ns.Money(least), ns.Money(profit)))
    tries = 1
    Query() -- ¿queda otro igual que también compense?
end

frame:SetScript("OnUpdate", function()
    local deal = Buyer.deal
    if send and C_AuctionHouse.IsThrottledMessageSystemReady()
        -- sin estos datos cargados, el juego ignora la búsqueda
        and C_AuctionHouse.GetItemKeyInfo(deal.itemKey) then
        send, deadline = false, GetTime() + TIMEOUT
        local order = Enum and Enum.AuctionHouseSortOrder
        C_AuctionHouse.SendSearchQuery(deal.itemKey,
            { { sortOrder = order and order.Buyout or 4, reverseSort = false } }, true)
    elseif GetTime() > deadline then
        if Buyer.state == "buying" then
            tries = 1
            Query("|cffff5555Compra sin confirmar.|r Comprobando de nuevo…")
        else
            Buyer:Clear()
            ns.Refresh("|cffff5555La subasta no responde.|r Haz clic otra vez.")
        end
    end
end)

for _, event in ipairs({ "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "AUCTION_HOUSE_PURCHASE_COMPLETED",
    "ADDON_ACTION_BLOCKED" }) do
    frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event, arg)
    if event == "ADDON_ACTION_BLOCKED" then blocked = blocked or arg == ADDON
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then OnPurchased(arg)
    else OnResults(arg) end
end)
