-- KovSuite - Desencantar: recorre la casa de subastas: primero materiales y después armas y armaduras.
local _, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local Scanner = { phase = "idle", deals = {}, skipped = 0, mats = {} } -- idle | mats | gear | eval
ns.Scanner = Scanner

local STEP_TIMEOUT = 20   -- segundos sin respuesta del servidor antes de rendirse
local MATS_TIMEOUT = 8    -- lo mismo en cada petición de precios de materiales, que se repite
local MATS_TRIES = 2      -- intentos por petición de materiales
local ITEM_DATA_WAIT = 10 -- segundos sin que llegue ningún dato de objeto antes de rendirse
local ASK_AGAIN = 3       -- segundos antes de volver a pedir los datos del mismo objeto
local ASKS_PER_FRAME = 20 -- datos de objetos pedidos por fotograma
local PER_FRAME = 100     -- objetos evaluados por fotograma
local MAX_LOSERS = 200    -- objetos con pérdida que se guardan para «Ver todo», los que menos pierden

local frame = CreateFrame("Frame")
frame:Hide()

local send, deadline           -- petición pendiente de enviar y hora límite
local queue, retry, waitUntil, nextRetry
local live                     -- precio actual de cada material
local missing, tries           -- materiales sin precio todavía e intentos de la petición en curso
local asked, asks = {}, 0       -- cuándo se pidió cada objeto y cuántos quedan por pedir en este fotograma
local page, nextAsk            -- equipo recibido hasta ahora y siguiente por mirar
local pending                  -- objetos sin datos en la vuelta anterior
local own = false              -- true mientras la búsqueda la lanza este módulo

-- true si el primer resultado es equipo, false si es otra cosa, nil si no hay resultados
local function ShowsGear(results)
    local first = results[1]
    if first then return ns.BANDS[select(6, C_Item.GetItemInfoInstant(first.itemKey.itemID))] ~= nil end
end

local function Sorts()
    local order = Enum and Enum.AuctionHouseSortOrder
    return { { sortOrder = order and order.Price or 0, reverseSort = false } }
end

-- Calidad (2 verde, 3 azul, 4 épico), nivel de objeto y tipo (2 arma, 4 armadura) dentro de los filtros del panel
function ns.Wanted(quality, itemLevel, classID)
    local db = ns.db
    if classID and (db.gearClass or 0) ~= 0 and classID ~= db.gearClass then return false end
    return db.qualities[quality] == true and itemLevel >= db.minLevel and itemLevel <= db.maxLevel
end

-- Solo las calidades marcadas: el servidor no manda el resto
local function QualityFilters()
    local f = Enum and Enum.AuctionHouseFilter
    if not (f and f.UncommonQuality and f.RareQuality and f.EpicQuality) then return {} end
    local list = {}
    for quality, filter in ipairs({ false, f.UncommonQuality, f.RareQuality, f.EpicQuality }) do
        if filter and ns.db.qualities[quality] then list[#list + 1] = filter end
    end
    return list
end

-- La subasta filtra por nivel requerido, no por nivel de objeto. El requerido suele ser el de
-- objeto menos 5 y nunca mayor, así que se pide un margen y luego se filtra el nivel exacto.
local LEVEL_MARGIN = 10
local function AddLevels(query)
    local low, high = ns.db.minLevel, ns.db.maxLevel
    if low > LEVEL_MARGIN + 5 then query.minLevel = low - LEVEL_MARGIN end
    if high < 60 then query.maxLevel = high end
    return query
end

-- Materiales que pueden salir de los tramos que entran en los filtros, en el orden de MATERIALS
local function NeededMaterials()
    local db, used, list = ns.db, {}, {}
    for classID, class in pairs(ns.BANDS) do
        for quality, bands in pairs(class) do
            if db.qualities[quality] and ((db.gearClass or 0) == 0 or classID == db.gearClass) then
                for _, band in ipairs(bands) do
                    if band[2] >= db.minLevel and band[1] <= db.maxLevel then
                        for i = 3, #band do used[band[i][1]] = true end
                    end
                end
            end
        end
    end
    -- y la pareja de cada esencia, para saber si conviene convertirla
    for itemID in pairs(used) do
        local pair = ns.ESSENCE_OF[itemID]
        if pair then used[pair.other] = true end
    end
    for _, itemID in ipairs(ns.MATERIALS) do
        if used[itemID] then list[#list + 1] = itemID end
    end
    return list
end

-- Deja una petición lista para cuando el servidor admita otra
local function Queue(fn, timeout)
    send = fn
    deadline = GetTime() + (timeout or STEP_TIMEOUT)
end

local function Finish(message)
    Scanner.phase = "idle"
    send, deadline, queue, retry = nil, nil, nil, nil
    frame:Hide()
    ns.Refresh(message)
    if ns.OnScanDone then ns.OnScanDone() end
    if ns.RefreshEssenceMarks then ns.RefreshEssenceMarks() end -- precios nuevos
    if ns.RefreshBands then ns.RefreshBands() end
    if ns.RefreshFlips then ns.RefreshFlips() end
end

function Scanner:IsRunning() return self.phase ~= "idle" end

function Scanner:Stop(message)
    if self:IsRunning() then Finish(message or "Búsqueda detenida.") end
end

-- ------------------------------------------------------------
-- Fase 3: evaluar
-- ------------------------------------------------------------

-- El propio juego dice en el tooltip si un objeto no se puede desencantar
local function TooltipForbids(itemID)
    local text = ITEM_DISENCHANT_NOT_DISENCHANTABLE
    if not (text and C_TooltipInfo and C_TooltipInfo.GetItemByID) then return false end
    local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
    if not (ok and data and data.lines) then return false end
    for _, line in ipairs(data.lines) do
        if line.leftText == text then return true end
    end
    return false
end

-- Calidad y nivel de objeto, o nil si todavía no se saben. Lo que dice el juego se guarda
-- para las siguientes búsquedas; si aún no lo ha cargado, puede que TSM ya lo sepa.
local function ItemFacts(itemID)
    local saved = ns.db.items[itemID]
    if saved then return math.floor(saved / 1000), saved % 1000 end
    local _, _, quality, itemLevel = C_Item.GetItemInfo(itemID)
    if quality and itemLevel then
        ns.db.items[itemID] = quality * 1000 + itemLevel
        return quality, itemLevel
    end
    quality, itemLevel = ns.TSMValue("ItemQuality", itemID), ns.TSMValue("ItemLevel", itemID)
    if quality and itemLevel then return quality, itemLevel end
end

-- Pide al juego los datos de un objeto, sin saturarlo: si se le piden miles a la vez, no contesta
local function Ask(itemID)
    local now = GetTime()
    if asks <= 0 or asked[itemID] and now < asked[itemID] + ASK_AGAIN then return end
    asked[itemID], asks = now, asks - 1
    if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
end

-- Mientras llegan las páginas se van pidiendo los datos que faltan
local function Preload()
    for _ = 1, PER_FRAME do
        local result = page and page[nextAsk]
        if not result or asks <= 0 then return end
        if not ItemFacts(result.itemKey.itemID) then Ask(result.itemKey.itemID) end
        nextAsk = nextAsk + 1
    end
end

-- true = resuelto; false = el juego aún no ha cargado los datos del objeto
local Evaluate
function Evaluate(result)
    local itemID, price = result.itemKey.itemID, result.minPrice
    local classID = select(6, C_Item.GetItemInfoInstant(itemID))
    if ns.NO_DISENCHANT[itemID] or not ns.BANDS[classID] or not price or price <= 0 then return true end

    local quality, itemLevel = ItemFacts(itemID)
    if not quality then
        Ask(itemID)
        return false
    end
    if not ns.Wanted(quality, itemLevel, classID) then return true end
    local band = ns.FindBand(classID, quality, itemLevel)
    if not band then return true end

    local value = Scanner.values[band]
    if not value then
        value = ns.BandValue(band)
        Scanner.values[band] = value
    end
    -- Para explicar una lista vacía: cuántos entran en los filtros
    local stats = Scanner.stats
    if not stats.seen[result] then
        stats.seen[result], stats.inFilters = true, stats.inFilters + 1
    end
    local tsm = ns.TSMValue("Destroy", itemID)
    if tsm then Scanner.tsmBands[band] = true end
    if value.net > price then
        local name, _, realQuality, realLevel, _, _, _, _, _, icon = C_Item.GetItemInfo(itemID)
        if not name then
            Ask(itemID)
            return false
        end
        if ns.FindBand(classID, realQuality, realLevel) ~= band then -- dato guardado antiguo
            ns.db.items[itemID] = realQuality * 1000 + realLevel
            return Evaluate(result)
        end
        table.insert(Scanner.found, {
            itemKey = result.itemKey, itemID = itemID, name = name, icon = icon, quality = quality, itemLevel = itemLevel,
            band = band, value = value, price = price, count = result.totalQuantity or 1, tsm = tsm,
        })
    else
        -- Con pérdida: solo para «Ver todo». No se espera a cargar el nombre, se pide al mostrarlo
        table.insert(Scanner.losers, {
            itemKey = result.itemKey, itemID = itemID, name = C_Item.GetItemInfo(itemID),
            icon = select(5, C_Item.GetItemInfoInstant(itemID)), quality = quality, itemLevel = itemLevel,
            band = band, value = value, price = price, count = result.totalQuantity or 1, tsm = tsm,
        })
    end
    return true
end

local function FinishEvaluation()
    local losers = Scanner.losers
    table.sort(losers, function(a, b) return a.value.net - a.price > b.value.net - b.price end)
    for i = 1, math.min(#losers, MAX_LOSERS) do Scanner.found[#Scanner.found + 1] = losers[i] end
    for _, deal in ipairs(Scanner.found) do
        -- Si TSM valora otros objetos del mismo tramo pero este no, es que no se puede desencantar
        local tsmForbids = not deal.tsm and Scanner.tsmBands[deal.band]
            and ns.TSMValue("ItemQuality", deal.itemID)
        if not tsmForbids and not TooltipForbids(deal.itemID) then
            table.insert(Scanner.deals, deal)
        end
    end
    Scanner.skipped = #retry
    if ns.SaveScan then ns.SaveScan(Scanner.deals) end
    Finish()
end

local function StepEvaluation()
    for _ = 1, PER_FRAME do
        local result = table.remove(queue)
        if not result then break end
        if not Evaluate(result) then retry[#retry + 1] = result end
    end
    if #queue > 0 then return end
    if #retry < pending then pending, waitUntil = #retry, GetTime() + ITEM_DATA_WAIT end
    if #retry == 0 or GetTime() > waitUntil then return FinishEvaluation() end
    if GetTime() >= nextRetry then
        nextRetry = GetTime() + 0.5
        ns.Refresh(("Esperando datos de %d objetos…"):format(#retry))
        queue, retry = retry, {}
    end
end

local function StartEvaluation()
    local known, onSale = ns.BuildPrices(live, Scanner.mats)
    Scanner.priced, Scanner.pricedAt = onSale, date("%H:%M")
    if known == 0 then
        return Finish("|cffff5555Sin precios de materiales:|r no se puede calcular.")
    end
    Scanner.phase = "eval"
    send, deadline = nil, nil
    queue, retry = {}, {}
    for _, result in ipairs(page) do queue[#queue + 1] = result end
    Scanner.found, Scanner.losers, Scanner.values, Scanner.tsmBands = {}, {}, {}, {}
    Scanner.stats = { received = #page, inFilters = 0, seen = {} }
    pending, waitUntil = math.huge, GetTime() + ITEM_DATA_WAIT
    nextRetry = GetTime() + 0.5
    ns.Refresh(("Calculando %d objetos…"):format(#queue))
end

-- ------------------------------------------------------------
-- Fases 1 y 2: materiales y equipo
-- ------------------------------------------------------------

-- Categorías de la subasta donde están los materiales, según el propio juego
local function MaterialClasses()
    local filters, seen = {}, {}
    for _, itemID in ipairs(Scanner.mats) do
        local classID, subClassID = select(6, C_Item.GetItemInfoInstant(itemID))
        local key = classID and (classID .. ":" .. tostring(subClassID))
        if key and not seen[key] then
            seen[key] = true
            filters[#filters + 1] = { classID = classID, subClassID = subClassID }
        end
    end
    return filters
end

local function StartGear()
    Scanner.phase = "gear"
    ns.Refresh("Buscando armas y armaduras…")
    Queue(function()
        C_AuctionHouse.SendBrowseQuery(AddLevels({
            searchString = "", sorts = Sorts(), filters = QualityFilters(),
            itemClassFilters = (ns.db.gearClass or 0) ~= 0 and { { classID = ns.db.gearClass } }
                or { { classID = 2 }, { classID = 4 } },
        }))
    end)
end

-- Primero se pide la categoría entera de materiales; los que no salgan, uno a uno por su nombre.
-- Cada precio tiene que venir de la subasta: si no contesta, la búsqueda se para en vez de suponerlo.
local function AskMaterials()
    Queue(function()
        local itemID = missing and missing[1]
        C_AuctionHouse.SendBrowseQuery({
            searchString = itemID and C_Item.GetItemInfo(itemID) or "",
            sorts = Sorts(), filters = {}, itemClassFilters = MaterialClasses(),
        })
    end, MATS_TIMEOUT)
end

local function NextMaterial()
    tries = 1
    while live[missing[1] or 0] do table.remove(missing, 1) end
    if #missing == 0 then return StartGear() end
    ns.Refresh(("Consultando precios de materiales… faltan %d"):format(#missing))
    AskMaterials()
end

local function OnMaterials(results)
    for _, result in ipairs(results) do
        local itemID, price = result.itemKey.itemID, result.minPrice
        if price and price > 0 and result.totalQuantity ~= 0 then
            live[itemID] = math.min(live[itemID] or price, price)
        end
    end
    if missing and live[missing[1]] then return NextMaterial() end
    if not C_AuctionHouse.HasFullBrowseResults() then
        return Queue(function() C_AuctionHouse.RequestMoreBrowseResults() end, MATS_TIMEOUT)
    end
    if not missing then
        missing = {}
        for _, itemID in ipairs(Scanner.mats) do
            if not live[itemID] then missing[#missing + 1] = itemID end
        end
    elseif tries < MATS_TRIES then -- puede ser una respuesta incompleta: se repite
        tries = tries + 1
        return AskMaterials()
    else
        table.remove(missing, 1) -- no hay ninguno a la venta
    end
    NextMaterial()
end

function Scanner:Start()
    if self:IsRunning() or ns.Buyer.state == "buying" then return end
    wipe(self.deals)
    self.skipped, self.priced, self.stats = 0, nil, nil
    if ns.db.minLevel > ns.db.maxLevel then
        return ns.Refresh("|cffff5555El nivel mínimo es mayor que el máximo.|r")
    end
    self.mats = NeededMaterials()
    if #self.mats == 0 then
        return ns.Refresh("|cffff5555Ningún objeto desencantable entra en los filtros:|r marca una calidad o cambia los niveles.")
    end
    self.skipped, self.priced, live, missing, tries = 0, nil, {}, nil, 1
    page, nextAsk = nil, 1
    wipe(asked)
    ns.Buyer:Clear()
    frame:Show()
    -- Los nombres hacen falta para buscar uno a uno
    for _, itemID in ipairs(self.mats) do
        if not C_Item.GetItemInfo(itemID) and C_Item.RequestLoadItemDataByID then
            C_Item.RequestLoadItemDataByID(itemID)
        end
    end
    self.phase = "mats"
    ns.Refresh("Consultando precios de materiales…")
    AskMaterials()
end

local function OnResults()
    -- Sin una búsqueda nuestra en marcha no se toca la lista: copiarla entera cuesta mucho en un escaneo completo
    if Scanner.phase ~= "mats" and Scanner.phase ~= "gear" then return end
    if send then return end -- respuesta a una búsqueda anterior a la nuestra
    local results = C_AuctionHouse.GetBrowseResults()
    local gear = ShowsGear(results)
    if Scanner.phase == "mats" then
        if not gear then OnMaterials(results) end
    elseif Scanner.phase == "gear" then
        if gear == false then return end
        page = results
        if C_AuctionHouse.HasFullBrowseResults() then return StartEvaluation() end
        ns.Refresh(("Buscando armas y armaduras… %d"):format(#results))
        Queue(function() C_AuctionHouse.RequestMoreBrowseResults() end)
    end
end

-- Al buscar por nombre, espera a que el juego lo haya cargado
local function NameReady()
    return Scanner.phase ~= "mats" or not missing or C_Item.GetItemInfo(missing[1]) ~= nil
end

frame:SetScript("OnUpdate", function()
    asks = ASKS_PER_FRAME
    if Scanner.phase == "eval" then return StepEvaluation() end
    if Scanner.phase == "gear" then Preload() end
    if send and C_AuctionHouse.IsThrottledMessageSystemReady() and NameReady() then
        local fn = send
        send, own = nil, true
        local ok, err = pcall(fn)
        own = false
        if not ok then Finish("|cffff5555Error al buscar:|r " .. tostring(err)) end
    elseif GetTime() > deadline then
        if Scanner.phase == "mats" and tries < MATS_TRIES then
            tries = tries + 1
            return AskMaterials()
        end
        Finish("|cffff5555La subasta no responde.|r Prueba otra vez.")
    end
end)

frame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
frame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
frame:SetScript("OnEvent", OnResults)

-- Si el jugador u otro addon busca a la vez, los resultados ya no serían los nuestros
for _, name in ipairs({ "SendBrowseQuery", "SearchForItemKeys", "SearchForFavorites" }) do
    if C_AuctionHouse[name] then
        hooksecurefunc(C_AuctionHouse, name, function()
            if not own then Scanner.foreignAt = GetTime() end -- la búsqueda automática espera un poco
            if not own and (Scanner.phase == "mats" or Scanner.phase == "gear") then Scanner:Stop("Detenida: se ha lanzado otra búsqueda.") end
        end)
    end
end
