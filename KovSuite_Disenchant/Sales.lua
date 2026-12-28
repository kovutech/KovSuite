-- KovSuite - Desencantar: tus subastas: lo vendido que falta por cobrar y lo que sacarías si se vendiera todo.
local _, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local REFRESH_EVERY = 60 -- segundos entre consultas con la subasta abierta
local SOLD = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1

local Sales = { nextAt = 0, waiting = false }
ns.Sales = Sales

-- Suma las subastas propias que ha mandado el servidor. Comprobado en el juego:
--   vendida:  el precio es lo recibido por el lote entero, ya sin la comisión
--   en venta: el precio es por unidad (Polvo extraño x42 a 1p 16c cada uno); falta quitar la comisión
local function Read()
    local keep = 1 - ns.Cut() / 100
    local data = { sold = 0, soldCount = 0, active = 0, activeCount = 0, bidOnly = 0, at = time() }
    for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
        local info = C_AuctionHouse.GetOwnedAuctionInfo(i)
        if info then
            local price = info.buyoutAmount
            if not price or price <= 0 then
                price = info.bidAmount or 0
                if info.status ~= SOLD then data.bidOnly = data.bidOnly + 1 end
            end
            local money
            if info.status == SOLD then
                money = price
            else
                money = math.floor(price * (info.quantity or 1) * keep)
            end
            if info.status == SOLD then
                data.sold, data.soldCount = data.sold + money, data.soldCount + 1
            else
                data.active, data.activeCount = data.active + money, data.activeCount + 1
            end
            if ns.Debug then
                ns.Debug("subasta %s x%d: precio %s, cuenta %s, %s", tostring(info.itemLink or info.auctionID),
                    info.quantity or 1, ns.Money(price), ns.Money(money), info.status == SOLD and "vendida" or "en venta")
            end
        end
    end
    -- Cada subasta tiene sus propias subastas: se guardan por separado
    ns.db.salesBy = ns.db.salesBy or {}
    ns.db.salesBy[ns.house or ns.FACTION] = data
    ns.db.sales = nil -- formato antiguo
    if ns.UpdateSales then ns.UpdateSales() end
end

-- Se pide cuando la subasta está libre: no se mezcla con una búsqueda ni con una compra.
-- delay: segundos de espera, para dar tiempo al servidor tras publicar o cancelar
function Sales.Request(delay)
    Sales.nextAt = GetTime() + (delay or 0)
end

local function Tick(atAuctionHouse)
    if not atAuctionHouse or not C_AuctionHouse.QueryOwnedAuctions or ns.FullScan() then return end
    if GetTime() < Sales.nextAt or ns.Scanner:IsRunning() or ns.Buyer.state ~= "none" and ns.Buyer.state ~= "gone" then
        return
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
    Sales.nextAt = GetTime() + REFRESH_EVERY
    local order = Enum and Enum.AuctionHouseSortOrder
    pcall(C_AuctionHouse.QueryOwnedAuctions, { { sortOrder = order and order.Price or 0, reverseSort = false } })
end

local open = false
local events = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED",
    "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_CANCELED" }) do
    events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_SHOW" then
        open = true
        Sales.Request()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        open = false
    elseif event == "OWNED_AUCTIONS_UPDATED" then
        Read()
    else -- publicada o cancelada: cambia lo que tienes en venta
        Sales.Request(2)
    end
end)
local elapsed = 0
events:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    Tick(open)
end)
