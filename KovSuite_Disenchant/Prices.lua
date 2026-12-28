-- KovSuite - Desencantar: precio de los materiales y valor de desencantado.
local ADDON, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local LUCK_CHANCE = 0.01 -- con esta o menos no cuenta: haría falta desencantar cientos para verlo
ns.LUCK_CHANCE = LUCK_CHANCE
local SLOW_SALES = 5     -- ventas al día en la región por debajo de las cuales se avisa

-- Valor de una variable de TSM, o nil si TSM no está o no tiene el dato
function ns.TSMValue(source, itemID)
    if not (TSM_API and TSM_API.GetCustomPriceValue) then return end
    local ok, value = pcall(TSM_API.GetCustomPriceValue, source, "i:" .. itemID)
    if ok and type(value) == "number" and value > 0 then return value end
end

local TSM_SOURCES = { "DBMarket", "DBRecent", "DBHistorical", "DBRegionMarketAvg" }

-- Precio de mercado: TSM y, si no lo tiene, Auctionator
function ns.MarketPrice(itemID)
    for _, source in ipairs(TSM_SOURCES) do
        local value = ns.TSMValue(source, itemID)
        if value then return value end
    end
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if api and api.GetAuctionPriceByItemID then
        local ok, value = pcall(api.GetAuctionPriceByItemID, ADDON, itemID)
        if ok and type(value) == "number" and value > 0 then return value end
    end
end

ns.prices = {}

-- ------------------------------------------------------------
-- Precio más reciente de cada material
-- ------------------------------------------------------------
-- Todas las búsquedas en la subasta pasan por los mismos eventos del juego, las haga quien las haga:
-- el jugador, Auctionator, MasterCraft o este addon. Se escuchan todas y se queda el último precio.

local SEEN_FRESH = 30 * 60          -- un precio visto hace menos de esto manda sobre todo lo demás
local SEEN_FOR = 24 * 60 * 60       -- y hasta esto, sobre la media de TSM
local SEEN_KEEP = 7 * 24 * 60 * 60  -- se borra pasado este tiempo
local CONVERT_FRESH = 60 * 60       -- para convertir una esencia, la otra tiene que haberse visto en esa subasta hace menos de esto
ns.CONVERT_FRESH = CONVERT_FRESH

-- ------------------------------------------------------------
-- Las dos subastas: la de tu facción y la neutral de Aguasnegras (Gadgetzan, Bahía del Botín, Vista Eterna)
-- ------------------------------------------------------------

local FACTION, NEUTRAL = "faction", "neutral"
ns.FACTION, ns.NEUTRAL = FACTION, NEUTRAL
ns.house = nil -- la subasta abierta ahora, o nil

-- Zonas con subasta de Aguasnegras (ids de mapa de Classic y, por si acaso, de las versiones modernas)
local NEUTRAL_MAPS = { [1446] = true, [1434] = true, [1452] = true, [71] = true, [210] = true, [224] = true, [83] = true }

local function DetectHouse()
    local npcFaction = UnitExists and UnitExists("npc") and UnitFactionGroup("npc")
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local house
    if npcFaction == "Alliance" or npcFaction == "Horde" then house = FACTION
    elseif map and NEUTRAL_MAPS[map] then house = NEUTRAL
    elseif UnitExists and UnitExists("npc") then house = NEUTRAL -- el subastador no es de ninguna facción
    else house = FACTION end
    if ns.Debug then ns.Debug("subasta: %s (subastador %s, mapa %s)", house, tostring(npcFaction), tostring(map)) end
    return house
end

function ns.HouseName(house)
    if house == NEUTRAL then return "Aguasnegras" end
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if faction == "Horde" then return FACTION_HORDE or "Horda" end
    return FACTION_ALLIANCE or "Alianza"
end

-- Comisión de venta, en %: 5 en la de tu facción, 15 en Aguasnegras.
-- Sin subasta abierta (por ejemplo, al desencantar), la de tu facción.
function ns.Cut(house)
    house = house or ns.house or FACTION
    if house == NEUTRAL then return ns.db.neutralCut or 15 end
    return ns.db.cut
end

-- Precios vistos en cada subasta, guardados entre sesiones: [house][itemID] = { p = precio, t = cuándo }
function ns.Seen(house)
    local db = ns.db
    db.seen = db.seen or {}
    house = house or ns.house or FACTION
    db.seen[house] = db.seen[house] or {}
    return db.seen[house]
end

function ns.ClearSeen()
    if ns.db.seen then wipe(ns.db.seen) end
end

-- Al cargar: fuera lo que tenga más de una semana
function ns.PruneSeen()
    local limit = time() - SEEN_KEEP
    for _, list in pairs(ns.db.seen or {}) do
        for itemID, e in pairs(list) do
            if e.t < limit then list[itemID] = nil end
        end
    end
end

local isMaterial = {}
for _, id in ipairs(ns.MATERIALS) do isMaterial[id] = true end

local function Changed(itemID)
    if ns.ESSENCE_OF[itemID] and ns.RefreshEssenceMarks then ns.RefreshEssenceMarks() end
end

-- Cualquier objeto, no solo materiales: así se puede comparar dónde se vende mejor
function ns.NoteSeen(itemID, price, house)
    if not (itemID and price and price > 0) then return end
    ns.Seen(house)[itemID] = { p = price, t = time() }
    if ns.RefreshPricesSoon then ns.RefreshPricesSoon() end
    Changed(itemID)
end

-- Auctionator: precio de su base de datos si lo escaneó hoy (solo dice los días, no la hora)
local function AuctionatorToday(itemID)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if not (api and api.GetAuctionPriceByItemID and api.GetAuctionAgeByItemID) then return end
    local okAge, age = pcall(api.GetAuctionAgeByItemID, ADDON, itemID)
    if not (okAge and age == 0) then return end
    local ok, price = pcall(api.GetAuctionPriceByItemID, ADDON, itemID)
    if ok and type(price) == "number" and price > 0 then return price end
end

-- Precio de un material en una subasta (por defecto, la abierta o la de tu facción) sin tener en cuenta
-- conversiones, de dónde sale y cuándo se vio:
-- 1. visto en la subasta en la última media hora (cualquier búsqueda)
-- 2. escaneado hoy por Auctionator
-- 3. visto en la subasta en las últimas 24 horas
-- 4. la última búsqueda del panel
-- 5. el de mercado de TSM o Auctionator
function ns.RawPrice(itemID, house)
    local seen = ns.Seen(house)[itemID]
    local age = seen and time() - seen.t
    if age and age <= SEEN_FRESH then return seen.p, "subasta", seen.t end
    local today = AuctionatorToday(itemID)
    if today then return today, "Auctionator" end
    if age and age <= SEEN_FOR then return seen.p, "subasta", seen.t end
    local p = ns.prices[itemID]
    if p then return p.raw or p.unit, "búsqueda" end
    local market = ns.MarketPrice(itemID)
    if market then return market, "mercado" end
end

-- Escaneo completo (el de Auctionator u otro addon): mientras dura, este módulo no trabaja. Las páginas llegan ya
-- hechas con el evento y solo se guardan; se leen al terminar, a trozos. Pedir la lista entera en cada página
-- (GetBrowseResults) frenaba el juego cada vez más según avanzaba el escaneo.
local SCAN_QUIET = 20       -- segundos sin páginas nuevas para dar el escaneo por parado
local READ_WAIT = 5         -- segundos tras el escaneo antes de leerlo, para que el otro addon acabe lo suyo
local READ_PER_FRAME = 500  -- resultados leídos por fotograma
local full                  -- { pages, house, lastAt, first, done }: la lista de la subasta es de una búsqueda sin filtros
local reading               -- { pages, house, at, page, next }: páginas de un escaneo terminado, por leer

local function StartReading()
    if #full.pages > 0 then
        reading = { pages = full.pages, house = full.house, at = GetTime() + READ_WAIT, page = 1, next = 1 }
    end
    full.pages = {}
end

local function StepReading()
    local r = reading
    for _ = 1, READ_PER_FRAME do
        local result = r.pages[r.page][r.next]
        if result then
            if result.itemKey and result.totalQuantity ~= 0 then
                ns.NoteSeen(result.itemKey.itemID, result.minPrice, r.house)
            end
            r.next = r.next + 1
        else
            r.page, r.next = r.page + 1, 1
            if not r.pages[r.page] then reading = nil return end
        end
    end
end

-- Lista de objetos con su precio más bajo. added: solo los de la página que acaba de llegar
local function OnBrowse(added)
    if full then
        if full.done then return end -- la lista entera sigue cargada: no se relee por un cambio suelto
        full.lastAt = GetTime()
        if added then full.pages[#full.pages + 1] = added
        elseif full.first then full.pages[1] = C_AuctionHouse.GetBrowseResults() end
        full.first = false
        if C_AuctionHouse.HasFullBrowseResults() then
            full.done = true
            StartReading()
        end
        return
    end
    for _, r in ipairs(added or C_AuctionHouse.GetBrowseResults() or {}) do
        if r.itemKey and r.totalQuantity ~= 0 then ns.NoteSeen(r.itemKey.itemID, r.minPrice) end
    end
end

if C_AuctionHouse.SendBrowseQuery then
    hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", function(query)
        local whole = type(query) == "table" and (query.searchString or "") == ""
            and not (query.itemClassFilters and next(query.itemClassFilters))
        full = whole and { pages = {}, house = ns.house, lastAt = GetTime(), first = true } or nil
    end)
end
for _, name in ipairs({ "SearchForItemKeys", "SearchForFavorites" }) do
    if C_AuctionHouse[name] then hooksecurefunc(C_AuctionHouse, name, function() full = nil end) end
end

-- Un objeto abierto para ver sus subastas: la primera es la más barata
local function OnCommodity(itemID)
    if not (itemID and C_AuctionHouse.GetCommoditySearchResultInfo) then return end
    local best
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.unitPrice > 0 and not info.containsOwnerItem then
            best = math.min(best or info.unitPrice, info.unitPrice)
        end
    end
    ns.NoteSeen(itemID, best)
end

local function OnItemSearch(itemKey)
    if not itemKey then return end
    local best
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount and info.buyoutAmount > 0 and not info.containsOwnerItem then
            best = math.min(best or info.buyoutAmount, info.buyoutAmount)
        end
    end
    ns.NoteSeen(itemKey.itemID, best)
end

-- La otra forma de escaneo completo: toda la subasta de golpe (ReplicateItems). El juego repite el aviso muchas
-- veces mientras carga los objetos, así que se lee una sola vez, cuando deja de avisar, y a trozos.
local REPLICATE_WAIT = 15      -- segundos sin avisos antes de leer
local REPLICATE_TIMEOUT = 60   -- y sin ninguna respuesta, para olvidarlo
local REPLICATE_PER_FRAME = 500
local replicate -- { at, answered, next, total, best = { [itemID] = precio por unidad } }; next, solo cuando ya se lee
local function StepReplicate()
    local r = replicate
    if not r.next then
        if GetTime() < r.at then return end
        if not r.answered then replicate = nil return end
        r.next, r.total, r.best = 0, C_AuctionHouse.GetNumReplicateItems(), {}
    end
    local last = math.min(r.total, r.next + REPLICATE_PER_FRAME) - 1 -- índices de 0 a total - 1
    for i = r.next, last do
        local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
        if itemID and buyout and buyout > 0 and count and count > 0 then
            local unit = buyout / count
            r.best[itemID] = math.min(r.best[itemID] or unit, unit)
        end
    end
    r.next = last + 1
    if r.next >= r.total then
        replicate = nil
        for itemID, unit in pairs(r.best) do ns.NoteSeen(itemID, math.floor(unit + 0.5)) end
    end
end
local function OnReplicate()
    if not replicate or replicate.next then return end
    replicate.answered, replicate.at = true, GetTime() + REPLICATE_WAIT
end
if C_AuctionHouse.ReplicateItems and C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetReplicateItemInfo then
    hooksecurefunc(C_AuctionHouse, "ReplicateItems", function()
        replicate = { at = GetTime() + REPLICATE_TIMEOUT }
    end)
end

-- true mientras otro addon escanea la subasta entera: la búsqueda automática y la consulta de ventas esperan
function ns.FullScan()
    if replicate and not replicate.next then return true end
    return full ~= nil and not full.done and GetTime() - full.lastAt < SCAN_QUIET
end

local capture = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "REPLICATE_ITEM_LIST_UPDATE" }) do
    capture:RegisterEvent(e)
end
capture:SetScript("OnEvent", function(_, event, arg)
    if event == "AUCTION_HOUSE_SHOW" then ns.house = DetectHouse() return end
    if event == "AUCTION_HOUSE_CLOSED" then
        ns.house, full, replicate = nil, nil, nil -- lo que ya estaba por leer (reading) sí se lee
        return
    end
    if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then return OnCommodity(arg) end
    if event == "ITEM_SEARCH_RESULTS_UPDATED" then return OnItemSearch(arg) end
    if event == "REPLICATE_ITEM_LIST_UPDATE" then return OnReplicate() end
    OnBrowse(event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(arg) == "table" and arg or nil)
end)
capture:SetScript("OnUpdate", function()
    if replicate then StepReplicate() end
    -- Parado a medias (por ejemplo, una búsqueda vacía del jugador): vale lo que haya llegado
    if full and not full.done and #full.pages > 0 and not reading and GetTime() - full.lastAt >= SCAN_QUIET then
        StartReading()
    end
    if reading and GetTime() >= reading.at and not ns.FullScan() then StepReading() end
end)

-- Precio de un objeto visto en una subasta (por defecto, la abierta) en la última hora, o nil
function ns.FreshSeen(itemID, house)
    local s = ns.Seen(house)[itemID]
    if s and time() - s.t <= CONVERT_FRESH then return s.p end
end

-- Si una esencia vale más convertida, aunque sea un cobre: la pareja, lo que vale cada unidad tal cual y convertida.
-- Una superior convertida son 3 inferiores; una inferior convertida, 1/3 de superior.
-- Lo convertido se vende al precio de la otra esencia, así que ese precio tiene que ser real: visto en esta misma
-- subasta en la última hora. Ni Auctionator (no separa Aguasnegras de tu facción) ni la media de TSM.
-- priceOf: precio de la propia esencia; otherOf: el de la otra (nil si no se puede fiar).
function ns.Conversion(itemID, priceOf, otherOf)
    local pair = ns.ESSENCE_OF[itemID]
    if not pair then return end
    priceOf, otherOf = priceOf or ns.RawPrice, otherOf or ns.FreshSeen
    local own, other = priceOf(itemID), otherOf(pair.other)
    if not (own and other and own > 0 and other > 0) then return end
    local converted = pair.greater and other * 3 or other / 3
    -- Se compara lo mismo: 1 superior frente a 3 inferiores, en cobres enteros
    local asIs, other3 = pair.greater and own or own * 3, pair.greater and other * 3 or other
    if other3 > asIs then return pair.other, own, converted end
end

-- Precio por unidad de cada material con lo visto en una subasta concreta (convirtiendo esencias si
-- compensa). Sin mezclar con otras fuentes: si allí no se ha visto, no hay precio.
function ns.HouseUnitOf(house)
    local seen = ns.Seen(house)
    local function raw(id) return seen[id] and seen[id].p end
    return function(mat)
        -- La otra esencia, vista allí como mucho una hora antes o después que esta
        local function near(id)
            local own, other = seen[mat], seen[id]
            if own and other and math.abs(own.t - other.t) <= CONVERT_FRESH then return other.p end
        end
        local target, _, converted = ns.Conversion(mat, raw, near)
        if target then return math.floor(converted) end
        return raw(mat)
    end
end

-- Lo mejor que se saca por unidad, convirtiendo si compensa, y la pareja si hay que convertir
function ns.BestPrice(itemID)
    local target, _, converted = ns.Conversion(itemID)
    if target then return math.floor(converted), target end
    return ns.RawPrice(itemID)
end

-- mats: materiales que hacen falta (por defecto, todos)
-- live: [itemID] = precio más bajo ahora mismo en la subasta (falta si no hay ninguno a la venta)
-- Se usa el menor entre el de mercado y el actual: para vender hoy hay que igualar el actual.
-- Si nadie lo vende, el de mercado. Scanner ya ha comprobado uno a uno los que faltan en live.
-- Devuelve cuántos materiales tienen precio y cuántos de ellos están a la venta.
function ns.BuildPrices(live, mats)
    wipe(ns.prices)
    local known, onSale = 0, 0
    for _, itemID in ipairs(mats or ns.MATERIALS) do
        local market, now = ns.MarketPrice(itemID), live[itemID]
        if market or now then
            known = known + 1
            if now then onSale = onSale + 1 end
            ns.prices[itemID] = {
                unit = math.min(market or now, now or market), market = market, live = now,
                soldPerDay = ns.TSMValue("DBRegionSoldPerDay", itemID),
            }
        end
    end
    -- Las esencias valen lo mejor entre venderlas tal cual y convertidas. Convertida solo si la otra está a la
    -- venta ahora en esta subasta (o se ha visto aquí en la última hora), y a lo que se vende hoy
    for _, price in pairs(ns.prices) do price.raw = price.unit end
    local function own(id) return ns.prices[id] and ns.prices[id].raw end
    local function other(id)
        local p = ns.prices[id]
        if p and p.live then return p.raw end
        return ns.FreshSeen(id)
    end
    for itemID, price in pairs(ns.prices) do
        local target, _, converted = ns.Conversion(itemID, own, other)
        if target then price.unit, price.convert = math.floor(converted), target end
    end
    return known, onSale
end

-- Lo que se saca vendiendo los materiales de un tramo, ya sin la comisión de la subasta:
--   min     el peor resultado posible de un desencantado
--   net     la media
--   max     el mejor resultado posible
--   slow    el material que más pesa se vende poco
--   missing algún material no tiene ningún precio (cuenta como 0)
-- Ninguno cuenta lo que sale una vez de cada cien o menos.
-- unitOf (opcional): función que da el precio por unidad de un material; por defecto, ns.prices
-- house (opcional): subasta cuya comisión se descuenta; por defecto, la abierta
function ns.BandValue(band, unitOf, house)
    local worst, average, best, missing = nil, 0, 0, false
    local total = 0 -- suma de las probabilidades que cuentan
    local topValue, top = 0, nil
    for i = 3, #band do
        local mat, chance, low, high, counted = unpack(band[i])
        -- Conservador: lo no confirmado no cuenta, ni siquiera en el máximo
        if counted then low, high = math.min(low, counted), counted end
        if chance > LUCK_CHANCE then
            local price, unit
            if unitOf then unit = unitOf(mat) else price = ns.prices[mat] unit = price and price.unit end
            missing = missing or not unit
            unit = unit or 0
            worst = math.min(worst or math.huge, low * unit)
            best = math.max(best, high * unit)
            local value = chance * (counted or (low + high) / 2) * unit
            average, total = average + value, total + chance
            if value > topValue then topValue, top = value, price end
        end
    end
    -- Con suficientes desencantados reales del tramo, la media es la tuya y no la de la tabla
    local real = ns.Learned and ns.Learned(band)
    if real then
        average, total = 0, 1
        for mat, qty in pairs(real.qty) do
            average = average + qty / real.n * ((unitOf and unitOf(mat)) or (not unitOf and ns.MatValue(mat)) or 0)
        end
    end
    local keep = 1 - ns.Cut(house) / 100
    return {
        min = math.floor(worst * keep),
        net = math.floor(average / total * keep + 1e-6),
        max = math.floor(best * keep),
        slow = top ~= nil and top.soldPerDay ~= nil and top.soldPerDay < SLOW_SALES,
        missing = missing,
        learned = real and real.n, -- desencantados reales en los que se basa la media
    }
end
