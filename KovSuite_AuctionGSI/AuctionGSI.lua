-- ============================================================
-- KovSuite - Auction GSI (antes GSI Auction Column v0.4) - casa de subastas moderna
-- Muestra una columna "GSI" junto a los resultados de Comprar con la mejora
-- (verde) o empeoramiento (rojo) frente a lo equipado, calculada por
-- GearSetImprover. La cabecera ordena en el cliente TODOS los resultados ya
-- cargados (la AH solo sabe ordenar por sus propias columnas).
-- v0.4: columna "Ratio" = GSI / precio en oro (puntos de GSI por cada oro; mayor es
-- mejor), ordenable, con degradado de color rojo (peor) -> verde (mejor) segun la
-- posicion del valor entre todos los resultados cargados.
-- Solo calcula al pulsar "Comparar" en la ventana de la derecha, y solo para la
-- búsqueda actual: cada búsqueda nueva (también las de Auctionator al escanear)
-- lo vuelve a apagar, así que no se gasta CPU mientras se escanea.
-- ============================================================

local _, ns = ...
local S, Tabs = KovSuite.Style, KovSuite.AuctionTabs
local C = S.COLORS

-- Configuración guardada a través de KovSuite_Core (KovSuiteDB.modules.AuctionGSI)
local DEFAULTS = {
    percent = false,
    autoLoad = true,
    -- "Mejor arma" / "Mejor armadura": niveles por debajo del tuyo que se incluyen
    levelRange = 5,
    maxGold = 0, -- oro máximo para esos dos botones; 0 = sin límite
    -- characters[GUID].off: tipos de equipo que no buscan esos dos botones (Types.lua)
    -- última ordenación propia elegida (se recupera al abrir la AH y en cada búsqueda)
    sortActive = false, sortKind = "gsi", sortDesc = true,
    minimap = true, minimapAngle = 300, -- botón del minimapa y su sitio
}
local Module = KovSuite:RegisterModule("AuctionGSI", DEFAULTS)
ns.Module = Module
local function DB() return Module.db or DEFAULTS end
local MAX_LEVEL_RANGE = 20
local function LevelRange()
    local n = tonumber(DB().levelRange) or DEFAULTS.levelRange
    return math.max(0, math.min(MAX_LEVEL_RANGE, math.floor(n)))
end

function ns.MaxCopper()
    local n = tonumber(DB().maxGold) or 0
    return n > 0 and n * 10000 or nil
end

local PREFIX = "|cff33ff99KovSuite AuctionGSI|r "
local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg)) end

local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo

-- ------------------------------------------------------------
-- Cálculo de la mejora (misma llamada que usa GSI en sus iconos)
-- ------------------------------------------------------------
local cache, queue, queued, attempts = {}, {}, {}, {}
local rateWeights
local worker = CreateFrame("Frame")
worker:Hide()
local WORK_MS = 3
local OnRatingsChanged -- definida más abajo

-- Modo en que GSI puntúa ahora la especialización activa ("Survival", "Threat", "ST"…)
local function GSIState()
    local SW = GSI_StatWeights
    if not (GSI_UI and GSI_UI.GetCurrentModeFor and SW and SW.GetActiveSpecIndex) then return end
    local ok, spec = pcall(SW.GetActiveSpecIndex, SW)
    if not ok or not spec then return end
    local okM, mode = pcall(GSI_UI.GetCurrentModeFor, GSI_UI, spec)
    return spec, okM and mode or nil
end

-- "Threat" y "DMG" son el mismo modo en GSI
local function NormMode(m)
    m = m and tostring(m):upper() or nil
    return m == "THREAT" and "DMG" or m
end

-- ¿El conjunto es de esa especialización, según GSI? Devuelve también su modo
local function GSISetInfo(spec, mode, name)
    if not (spec and GSI_UI.GetSpecSets and GSI_UI.GetSetMode) then return false end
    local ok, names = pcall(GSI_UI.GetSpecSets, GSI_UI, spec, mode)
    if not ok or type(names) ~= "table" then return false end
    for _, n in ipairs(names) do
        if n == name then
            local okM, setMode = pcall(GSI_UI.GetSetMode, GSI_UI, spec, name)
            return true, okM and setMode or nil
        end
    end
    return false
end

-- Último conjunto que se puso cada personaje, con el modo de GSI en ese momento.
-- Si después se cambia el modo en GSI, deja de valer.
local function RememberSet(setID)
    local db, guid = Module.db, UnitGUID("player")
    if not (db and guid and setID) then return end
    local ok, name = pcall(C_EquipmentSet.GetEquipmentSetInfo, setID)
    if not ok or not name then return end
    local _, mode = GSIState()
    db.lastSets = db.lastSets or {}
    db.lastSets[guid] = { name = name, mode = NormMode(mode) }
end

-- Conjunto del gestor de equipo que llevas: { name, icon, partial, spec, mode } o nil.
-- Dos conjuntos con las mismas piezas (Defensa y Amenaza, p. ej.) constan los dos como
-- puestos, y GSI se queda con el primero. Aquí se desempata por: el último que te
-- pusiste > el del modo activo en GSI > el que da GSI > el primero.
-- Sin spec/mode, GSI puntúa con lo elegido en su ventana.
local function WornSet()
    local CE = C_EquipmentSet
    if not (CE and CE.GetEquipmentSetIDs and CE.GetEquipmentSetInfo) then return end
    local okIds, ids = pcall(CE.GetEquipmentSetIDs)
    if not okIds or type(ids) ~= "table" then return end

    local full, partial, bestRatio = {}, {}, 0
    for _, id in ipairs(ids) do
        local ok, name, icon, _, isEquipped, numItems, numEquipped = pcall(CE.GetEquipmentSetInfo, id)
        if ok and name then
            if isEquipped then
                full[#full + 1] = { name = name, icon = icon }
            elseif type(numItems) == "number" and numItems > 0 and type(numEquipped) == "number" and numEquipped > 0 then
                local r = numEquipped / numItems
                if r > bestRatio then wipe(partial); bestRatio = r end
                if r == bestRatio then partial[#partial + 1] = { name = name, icon = icon, partial = true } end
            end
        end
    end
    local list = #full > 0 and full or partial
    if #list == 0 then return end

    local gsiSpec, gsiMode, gsiName
    if GSI_UI and GSI_UI.GetWornSetWeights then
        local ok, s, m, n = pcall(GSI_UI.GetWornSetWeights, GSI_UI)
        if ok and s then gsiSpec, gsiMode, gsiName = s, m, n end
    end
    local spec, mode = GSIState()
    local db, guid = Module.db, UnitGUID("player")
    local last = db and db.lastSets and guid and db.lastSets[guid]
    if last and last.mode ~= NormMode(mode) then last = nil end

    local pick, pickRank
    for _, set in ipairs(list) do
        local mine, setMode = GSISetInfo(spec, mode, set.name)
        if not set.partial then
            if set.name == gsiName then
                set.spec, set.mode = gsiSpec, gsiMode
            elseif mine then
                set.spec, set.mode = spec, setMode
            end
        end
        local rank = (last and last.name == set.name and 1)
            or (mine and setMode and NormMode(setMode) == NormMode(mode) and 2)
            or (set.name == gsiName and 3)
            or 4
        if not pickRank or rank < pickRank then pick, pickRank = set, rank end
    end
    return pick
end

local function RateWeights()
    if rateWeights == nil then
        local set = WornSet()
        rateWeights = set and set.spec and set or false
    end
    return rateWeights
end

-- { delta, base, score } | false (no comparable)
local function Compute(link)
    if not (GSI_CompareEngine and GSI_CompareEngine.Compare) then return false end
    local w = RateWeights()
    local ok, _, base, score, delta = pcall(GSI_CompareEngine.Compare, GSI_CompareEngine, link, nil, nil,
        w and w.spec or nil, w and w.mode or nil)
    if ok and type(delta) == "number" then
        return { delta = delta, base = base or 0, score = score or 0 }
    end
    return false
end

-- Solo se calcula con la casa de subastas abierta: cerrada, no se encola nada
local function AHOpen()
    local ahf = _G.AuctionHouseFrame
    return ahf and ahf:IsShown() or false
end

-- true tras pulsar "Comparar"; una búsqueda nueva o cerrar la AH lo apagan
local comparing = false

-- devuelve la valoración, false si no es comparable, nil si está pendiente
local function Rate(link)
    local c = cache[link]
    if c ~= nil then return c end
    if not queued[link] and comparing and AHOpen() then
        queued[link] = true
        queue[#queue + 1] = link
        worker:Show()
    end
    return nil
end

worker:SetScript("OnUpdate", function(self)
    local start, done = debugprofilestop(), false
    while #queue > 0 and debugprofilestop() - start < WORK_MS do
        local link = table.remove(queue)
        queued[link] = nil
        if GetItemInfoFn and not GetItemInfoFn(link) and (attempts[link] or 0) < 6 then
            -- el cliente aún no conoce el objeto: reintentar en un momento
            attempts[link] = (attempts[link] or 0) + 1
            if C_Timer and C_Timer.After then
                C_Timer.After(0.8, function() Rate(link) end)
            end
        else
            cache[link] = Compute(link)
            done = true
        end
    end
    if #queue == 0 then self:Hide() end
    if done and OnRatingsChanged then OnRatingsChanged(#queue == 0) end
end)

local function ItemLinkFor(rowData)
    local k = rowData and rowData.itemKey
    if not k or not k.itemID then return nil end
    if k.battlePetSpeciesID and k.battlePetSpeciesID > 0 then return nil end
    if k.itemSuffix and k.itemSuffix ~= 0 then
        return string.format("item:%d:0:0:0:0:0:%d", k.itemID, k.itemSuffix)
    end
    return "item:" .. k.itemID
end

-- ------------------------------------------------------------
-- Formato
-- ------------------------------------------------------------
local ON_WOOD = { up = "|cff26ff26", down = "|cffff5a48", none = "|cffa89a86" }
local ON_PARCHMENT = { up = "|cff1f5c2a", down = "|cff8c2e1c", none = "|cff5c4029" }

local function FormatRating(rt, colors)
    local GREEN, RED, GREY = colors.up, colors.down, colors.none
    if rt == nil then return GREY .. "…|r" end
    if rt == false then return "" end
    local d = rt.delta
    if DB().percent then
        if not rt.base or rt.base <= 0 then return d > 0 and (GREEN .. "NEW|r") or "" end
        d = d / rt.base * 100
    end
    local abs = math.abs(d)
    local num = (abs >= 100) and string.format("%d", math.floor(abs + 0.5)) or string.format("%.1f", abs)
    local suffix = DB().percent and "%" or ""
    if d > 0.0001 then return GREEN .. "+" .. num .. suffix .. "|r"
    elseif d < -0.0001 then return RED .. "-" .. num .. suffix .. "|r" end
    return GREY .. "0|r"
end

-- ------------------------------------------------------------
-- Ratio = GSI / precio en oro (puntos de GSI por cada oro). Mayor = mejor.
-- Solo se calcula para objetos que no empeoran (ratio >= 0); el resto queda en blanco,
-- fuera del degradado y al final al ordenar.
-- El precio se convierte siempre a oro: 1g = 100s = 10000c.
-- ------------------------------------------------------------
local browse                      -- AuctionHouseFrame.BrowseResultsFrame
local statsDirty, statsList = true, {} -- valores de ratio ordenados (para el degradado)
local bestRow = {}                -- [clave del objeto] = ranura: el de más GSI de su ranura (solo si mejora)

-- Clave estable de una fila: el objeto que contiene, no su tabla. Volver al orden
-- del servidor (GetBrowseResults) devuelve tablas nuevas para los mismos objetos.
local function RowKey(rowData)
    return ns.KeyOf(rowData and rowData.itemKey)
end

-- Ranura de un objeto (INVTYPE_*). Las variantes de una misma ranura se juntan.
local SAME_SLOT = {
    INVTYPE_ROBE = "INVTYPE_CHEST",
    INVTYPE_RANGEDRIGHT = "INVTYPE_RANGED",
}
local GetItemInfoInstantFn = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
local slotCache = {}
local function SlotOf(rowData)
    local id = rowData and rowData.itemKey and rowData.itemKey.itemID
    if not id then return nil end
    local s = slotCache[id]
    if s == nil then
        s = false
        if GetItemInfoInstantFn then
            local ok, _, _, _, loc = pcall(GetItemInfoInstantFn, id)
            if ok and type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE" then
                s = SAME_SLOT[loc] or loc
            end
        end
        slotCache[id] = s
    end
    return s or nil
end

-- Nombre legible de la ranura (texto del propio juego, ya traducido)
local function SlotName(slot)
    local n = slot and _G[slot]
    return type(n) == "string" and n or tostring(slot)
end

local function RatioOf(rowData, rt)
    local price = rowData and rowData.minPrice
    if type(rt) ~= "table" or type(rt.delta) ~= "number" then return nil end
    if rt.delta < 0 then return nil end -- los ratios negativos (objetos peores) se dejan fuera
    if not price or price <= 0 then return nil end
    return rt.delta / (price / 10000)
end

local function FormatRatioNumber(v)
    local a = v
    local num
    if a >= 100 then num = string.format("%d", math.floor(a + 0.5))
    elseif a >= 10 then num = string.format("%.1f", a)
    else num = string.format("%.2f", a) end
    return num
end

-- q: 0 = peor (rojo) ... 0.5 = amarillo ... 1 = optimo (verde)
local function GradientRGB(q)
    if q < 0 then q = 0 elseif q > 1 then q = 1 end
    if q < 0.5 then
        return 1, 0.2 + (q / 0.5) * 0.7, 0.2
    end
    local k = (q - 0.5) / 0.5
    return 1 - k * 0.85, 0.9 + k * 0.1, 0.2
end

-- Reune el ratio de TODOS los resultados cargados (los que aun no estan
-- calculados se encolan) para que el degradado no dependa de las filas visibles.
local function ComputeStats()
    statsDirty = false
    wipe(statsList)
    wipe(bestRow)
    local res = browse and browse.browseResults
    if not res then return end
    local best = {} -- [ranura] = { row, delta, price }
    for _, r in ipairs(res) do
        local link = ItemLinkFor(r)
        if link then
            local rt = Rate(link)
            local v = RatioOf(r, rt)
            if v then statsList[#statsList + 1] = v end
            -- el de más GSI de cada ranura; a igualdad, el más barato
            local slot = type(rt) == "table" and rt.delta > 0.0001 and SlotOf(r)
            if slot then
                local b, price = best[slot], r.minPrice or math.huge
                if not b or rt.delta > b[2] or (rt.delta == b[2] and price < b[3]) then
                    best[slot] = { r, rt.delta, price }
                end
            end
        end
    end
    for slot, b in pairs(best) do
        local key = RowKey(b[1])
        if key then bestRow[key] = slot end
    end
    table.sort(statsList)
end

-- posicion (0..1) de v dentro de la lista ordenada; los empates comparten posicion
local function Quality(v)
    local n = #statsList
    if n < 2 then return 1 end
    local lo, hi = 1, n + 1
    while lo < hi do
        local m = math.floor((lo + hi) / 2)
        if statsList[m] < v then lo = m + 1 else hi = m end
    end
    local first = lo
    hi = n + 1
    while lo < hi do
        local m = math.floor((lo + hi) / 2)
        if statsList[m] <= v then lo = m + 1 else hi = m end
    end
    local last = lo - 1
    if last < first then return (first - 1) / (n - 1) end
    return ((first + last) / 2 - 1) / (n - 1)
end

-- ------------------------------------------------------------
-- Estado de la columna y del orden
-- ------------------------------------------------------------
local itemList                    -- AuctionHouseFrame.BrowseResultsFrame.ItemList
local cols, strip                 -- franja propia con las columnas GSI y Ratio
local gsiHeader, ratioHeader      -- sus cabeceras
local sortActive, sortKind, sortDesc = false, "gsi", true -- sortKind: "gsi" | "ratio"
local lastResort = 0

local function SaveSort()
    local db = Module.db
    if not db then return end
    db.sortActive, db.sortKind, db.sortDesc = sortActive, sortKind, sortDesc
end

local function LoadSort()
    local db = DB()
    sortActive = db.sortActive and true or false
    sortKind = (db.sortKind == "ratio") and "ratio" or "gsi"
    sortDesc = db.sortDesc ~= false
end

local function SetArrow(h, on)
    if not (h and h.Arrow) then return end
    if on then
        h.Arrow:Show()
        if sortDesc then h.Arrow:SetTexCoord(0, 0.5625, 0, 1) else h.Arrow:SetTexCoord(0, 0.5625, 1, 0) end
    else
        h.Arrow:Hide()
    end
end

local function UpdateArrow()
    SetArrow(gsiHeader, sortActive and sortKind == "gsi")
    SetArrow(ratioHeader, sortActive and sortKind == "ratio")
end

-- Repinta las celdas de la franja (se define al crearla, más abajo)
local RefreshCells = function() end
function ns.RefreshCells() RefreshCells() end

-- Límite de precio (en cobre) de la búsqueda actual; solo lo ponen «Arma» y «Armadura».
-- La casa de subastas no filtra por precio: se quitan de la lista los que se pasan. Esas
-- búsquedas llegan de más barato a más caro, así que al ver uno caro ya no se piden más.
local priceLimit, limitReached = nil, false
-- Tipos de equipo quitados en esa búsqueda (ns.TypeFilters). El servidor ya los filtra; esto lo asegura.
local typeLimit

local function ApplyLimit()
    local res = browse and browse.browseResults
    if not ((priceLimit or typeLimit) and res) then return end
    local kept = 0
    for i = 1, #res do
        local r = res[i]
        local price = r.minPrice or 0
        if priceLimit and price > priceLimit then limitReached = true end
        res[i] = nil
        if (not priceLimit or (price > 0 and price <= priceLimit))
            and (not typeLimit or ns.TypeAllowed(typeLimit, r.itemKey and r.itemKey.itemID)) then
            kept = kept + 1
            res[kept] = r
        end
    end
    statsDirty = true
    if itemList and itemList.DirtyScrollFrame then itemList:DirtyScrollFrame() end
end

local function SortResults()
    if not comparing then return end -- sin valores no hay nada que ordenar
    local res = browse and browse.browseResults
    if not res or #res < 2 then return end
    local key, pos = {}, {}
    for i, r in ipairs(res) do
        local link = ItemLinkFor(r)
        local rt = link and Rate(link) or nil
        if type(rt) == "table" then
            if sortKind == "ratio" then
                key[r] = RatioOf(r, rt) -- nil si es negativo: va siempre al final
            else
                key[r] = rt.delta
            end
        end
        pos[r] = i
    end
    local desc = sortDesc
    table.sort(res, function(a, b)
        local x, y = key[a], key[b]
        if x == nil and y == nil then return pos[a] < pos[b] end
        if x == nil then return false end
        if y == nil then return true end
        if x ~= y then
            if desc then return x > y else return x < y end
        end
        return pos[a] < pos[b]
    end)
    lastResort = GetTime and GetTime() or 0
    if itemList and itemList.DirtyScrollFrame then itemList:DirtyScrollFrame() end
end

-- ------------------------------------------------------------
-- Barra de progreso del cálculo (con contador "hechos/total" debajo)
-- ------------------------------------------------------------
local panel, progress
local StartCompare, SearchBest -- definidas más abajo

-- ¿El servidor ya ha enviado todos los resultados de la búsqueda?
local function HasFullResults()
    if priceLimit and limitReached then return true end -- lo que falta es más caro
    if C_AuctionHouse and C_AuctionHouse.HasFullBrowseResults then
        local ok, full = pcall(C_AuctionHouse.HasFullBrowseResults)
        if ok then return full end
    end
    return true -- sin API: no hay forma de pedir más
end

-- Panel a la derecha de la franja, con su misma altura
local PANEL_W, PANEL_MIN_H, INNER = 252, 452, 232
local INK_LIGHT = { 1, 1, 1 }

local function CreateProgress()
    local ahf = _G.AuctionHouseFrame
    if panel or not (ahf and browse) then return end

    local ok, p = pcall(CreateFrame, "Frame", "KovSuiteAGPanel", ahf, "BackdropTemplate")
    if not ok then p = CreateFrame("Frame", "KovSuiteAGPanel", ahf) end
    p:SetSize(PANEL_W, PANEL_MIN_H)
    if cols then
        p:SetPoint("TOPLEFT", cols, "TOPRIGHT", 2, 0)
        local function Match() p:SetHeight(math.max(PANEL_MIN_H, cols:GetHeight() or 0)) end
        cols:HookScript("OnSizeChanged", Match)
        cols:HookScript("OnShow", Match)
        Match()
    else
        p:SetPoint("TOPLEFT", ahf, "TOPRIGHT", 4, -30)
    end
    p:SetFrameStrata(ahf:GetFrameStrata())
    p:EnableMouse(true)
    S.Wood(p)

    local titleBar = S.Block(p, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    titleBar:SetPoint("TOPLEFT", 4, -4)
    titleBar:SetPoint("TOPRIGHT", -4, -4)
    titleBar:SetHeight(24)
    p.Title = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    p.Title:SetPoint("LEFT", titleBar, 8, 0)
    p.Title:SetText("KovSuite Subastas")
    -- Con Desencantar también activado, pestañas encima de la franja «Mejora» y del panel
    if cols then p:SetFrameLevel(cols:GetFrameLevel() + 10) end
    Tabs:Attach(p, cols)

    -- Botón de información (esquina superior derecha): la ayuda sale al pasar el ratón
    local info = CreateFrame("Button", "KovSuiteAGInfoButton", p)
    info:SetSize(18, 18)
    info:SetPoint("TOPRIGHT", -8, -7)
    info:SetNormalTexture("Interface\\Common\\help-i")
    info:SetHighlightTexture("Interface\\Common\\help-i", "ADD")
    if not info:GetNormalTexture() or not info:GetNormalTexture():GetTexture() then
        -- sin icono en este cliente: una "?" de texto
        info:SetNormalFontObject("GameFontNormalLarge")
        info:SetText("?")
    end
    info:SetScript("OnEnter", function(self)
        local T = GameTooltip
        local function Head(text) T:AddLine(" "); T:AddLine(text, 1, 0.82, 0) end
        local function Body(text) T:AddLine(text, 1, 1, 1, true) end
        T:SetOwner(self, "ANCHOR_RIGHT")
        T:SetText("KovSuite Subastas: cómo funciona")
        Body("Compara cada resultado de la casa de subastas con lo que llevas puesto, usando GearSetImprover y el conjunto que aparece en la cabecera.")
        Head("Comparar")
        Body("Púlsalo después de hacer una búsqueda: calcula GSI y Ratio de todos los resultados, cargándolos sin que tengas que hacer scroll. Cada búsqueda nueva lo apaga, así que hay que volver a pulsarlo.")
        Head("Buscar lo mejor: Arma / Armadura")
        Body(("Buscan solo lo que puedes llevar, de tu nivel hasta %d niveles menos (/kag rango <n> para cambiarlo), y comparan solos: lo mejor queda arriba. Armadura incluye anillos, collares, capas y escudos."):format(LevelRange()))
        Head("Oro máximo")
        Body("Con Arma y Armadura, deja solo los objetos que cuestan eso o menos. Una unidad es un oro; vacío o 0, sin límite.")
        Head("Elegir tipos")
        Body("Qué tipos de arma y de armadura buscan esos dos botones. En armaduras, el material y la parte del cuerpo se combinan: Placas y Cabeza buscan solo yelmos de placas. Se guarda para cada personaje.")
        Head("Comprar")
        Body("Haz clic en la fila de un objeto, sobre su GSI o su Ratio. Se consulta su subasta más barata en ese momento, y el botón dice lo que vas a pagar.")
        Head("Columna GSI")
        Body("Cuánto mejora (verde) o empeora (rojo) cada objeto frente a lo que llevas. /kag porcentaje lo muestra en %.")
        Head("Columna Ratio")
        Body("Puntos de GSI por cada oro que cuesta: cuanto mayor, mejor compra. Verde es el mejor ratio y rojo el peor, entre los resultados cargados. Solo sale en los objetos que mejoran.")
        Head("Ordenar")
        Body("Clic en la cabecera GSI o Ratio: de mayor a menor, luego de menor a mayor, y otro clic lo quita.")
        Head("Objetos destacados")
        Body("La estrella y el fondo de pergamino marcan el objeto que más mejora GSI de cada ranura (peto, brazales, anillo, escudo, arma de una mano…). Si nada mejora una ranura, no se marca ninguno.")
        Head("Barra de progreso")
        Body("Resultados calculados / resultados cargados. Se pone verde cuando están todos cargados del servidor y calculados.")
        T:Show()
    end)
    info:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p.InfoButton = info

    -- Conjunto con el que compara GSI. Ilustración: ID de una pantalla de carga de Forever
    local head = S.Head(p, 28, 60, 7963778, 190)
    local with = S.Text(head, "GameFontHighlightSmall", 150)
    with:SetPoint("TOPLEFT", 8, -9)
    with:SetText("Comparas con")
    p.SetName = S.Text(head, "GameFontNormal", 150, nil, 2)
    p.SetName:SetPoint("TOPLEFT", with, "BOTTOMLEFT", 0, -4)

    local count = S.Text(p, "GameFontHighlightSmall", INNER, nil, 1)
    count:SetPoint("TOPLEFT", 10, -96)
    local bar = CreateFrame("StatusBar", nil, p)
    bar:SetSize(INNER, 9)
    bar:SetPoint("TOPLEFT", 10, -112)
    bar:SetStatusBarTexture(S.WHITE)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    local bbg = S.Block(bar, "BACKGROUND", 0.05, 0.03, 0.02)
    bbg:SetPoint("TOPLEFT", -1, 1)
    bbg:SetPoint("BOTTOMRIGHT", 1, -1)
    bar.Count = count

    local function Tip(b, title, ...)
        local lines = { ... }
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(title)
            for _, line in ipairs(lines) do
                GameTooltip:AddLine(type(line) == "function" and line() or line, 1, 1, 1, true)
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    local btn = S.FlatButton(p, INNER, 28)
    btn:SetPoint("TOPLEFT", 10, -128)
    btn:SetLook("Comparar", C.red, INK_LIGHT)
    btn:SetScript("OnClick", function() StartCompare() end)
    Tip(btn, "Comparar", "Calcula GSI y Ratio de los resultados de esta búsqueda.",
        "Al hacer otra búsqueda hay que volver a pulsarlo.")
    p.CompareButton = btn

    -- Buscar lo mejor que puedes llevar: de tu nivel hasta LevelRange() por debajo
    local best = CreateFrame("Frame", nil, p)
    best:SetPoint("TOPLEFT", 10, -160)
    best:SetSize(INNER, 135)
    S.Block(best, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3]):SetAllPoints()
    local title = S.Text(best, "GameFontNormal", INNER - 16, C.ink)
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetText("Buscar lo mejor")
    p.BestLabel = S.Text(best, "GameFontNormalSmall", INNER - 16, C.inkSoft, 1)
    p.BestLabel:SetPoint("TOPLEFT", 8, -23)

    local label = S.Text(best, "GameFontNormal", nil, C.ink)
    label:SetPoint("TOPLEFT", 8, -46)
    label:SetText("Oro máximo")
    local box = CreateFrame("EditBox", "KovSuiteAGMaxGold", best)
    box:SetSize(100, 26)
    box:SetPoint("TOPRIGHT", -8, -40)
    S.Block(box, "BACKGROUND", C.brown[1], C.brown[2], C.brown[3]):SetAllPoints()
    local paper = S.Block(box, "BORDER", 1, 0.97, 0.89)
    paper:SetPoint("TOPLEFT", 1, -1)
    paper:SetPoint("BOTTOMRIGHT", -1, 1)
    box:SetFontObject("GameFontNormal")
    box:SetTextColor(C.ink[1], C.ink[2], C.ink[3])
    box:SetShadowColor(0, 0, 0, 0)
    box:SetJustifyH("RIGHT")
    box:SetTextInsets(6, 8, 0, 0)
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(6)
    local empty = S.Text(box, "GameFontNormal", nil, C.inkSoft)
    empty:SetPoint("RIGHT", -8, 0)
    empty:SetText("Sin límite")
    local function ShowEmpty() empty:SetShown((box:GetText() or "") == "" and not box:HasFocus()) end
    local saved = tonumber(DB().maxGold) or 0
    box:SetText(saved > 0 and tostring(saved) or "")
    box:SetScript("OnTextChanged", function(self)
        if Module.db then Module.db.maxGold = tonumber(self:GetText()) or 0 end
        ShowEmpty()
    end)
    box:SetScript("OnEditFocusGained", ShowEmpty)
    box:SetScript("OnEditFocusLost", ShowEmpty)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    Tip(box, "Oro máximo", "Arma y Armadura dejan solo los objetos que cuestan eso o menos. Una unidad es un oro.",
        "Vacío o 0: sin límite.")
    ShowEmpty()

    -- Tipos de equipo que buscan los dos botones: cuántos hay marcados y la lista para elegirlos
    local weapons = S.Text(best, "GameFontNormalSmall", 112, C.ink, 1)
    weapons:SetPoint("TOPLEFT", 8, -71)
    local armors = S.Text(best, "GameFontNormalSmall", 112, C.ink, 1)
    armors:SetPoint("TOPLEFT", 8, -84)
    local function UpdateTypes()
        weapons:SetText(ns.TypeSummary("weapon"))
        armors:SetText(ns.TypeSummary("armor"))
        local gray = { 0.42, 0.39, 0.35 }
        p.WeaponButton:SetLook("Arma", ns.AnyType("weapon") and C.blue or gray, INK_LIGHT)
        p.ArmorButton:SetLook("Armadura", ns.AnyType("armor") and C.brown or gray, INK_LIGHT)
    end
    local picker = ns.CreateTypePicker(p, INNER, UpdateTypes)
    picker:HookScript("OnShow", function() box:ClearFocus() p.Title:SetText("Tipos de equipo") end)
    picker:HookScript("OnHide", function() p.Title:SetText("KovSuite Subastas") end)
    local choose = S.FlatButton(best, 100, 26)
    choose:SetPoint("TOPRIGHT", -8, -71)
    choose:SetLook("Elegir tipos", C.brown, INK_LIGHT)
    choose:SetScript("OnClick", function() picker:Show() end)
    Tip(choose, "Elegir tipos", "Qué tipos de arma y de armadura buscan los dos botones de abajo. Se guarda para cada personaje.")

    local function BestButton(name, text, kind, color, what)
        local b = S.FlatButton(best, (INNER - 22) / 2, 28)
        _G[name] = b
        b:SetLook(text, color, INK_LIGHT)
        b:SetScript("OnClick", function() box:ClearFocus() SearchBest(kind) end)
        Tip(b, text, function()
            return ("Busca %s que puedes llevar, de nivel requerido entre tu nivel y %d menos."):format(what, LevelRange())
        end, function()
            return ns.AnyType(kind) and "Solo los tipos marcados en «Elegir tipos»." or "No hay ningún tipo marcado: pulsa «Elegir tipos»."
        end, "Después compara todos los resultados y los ordena por GSI, el mejor arriba.",
            "/kag rango <n> cambia cuántos niveles por debajo se incluyen.")
        return b
    end
    p.WeaponButton = BestButton("KovSuiteAGBestWeaponButton", "Arma", "weapon", C.blue, "armas")
    p.WeaponButton:SetPoint("BOTTOMLEFT", 8, 6)
    p.ArmorButton = BestButton("KovSuiteAGBestArmorButton", "Armadura", "armor", C.brown,
        "armaduras (también anillos, collares, capas…)")
    p.ArmorButton:SetPoint("BOTTOMRIGHT", -8, 6)
    UpdateTypes()

    -- Comprar el objeto elegido: ocupa el resto del panel
    local buy = ns.CreateBuyCard(p, INNER)
    buy:SetPoint("TOPLEFT", 10, -299)
    buy:SetPoint("BOTTOM", 0, 10)

    -- Solo en la pestaña Comprar
    browse:HookScript("OnShow", function() p:SetShown(Tabs:Selected() == "gear") end)
    browse:HookScript("OnHide", function() p:Hide() ns.ClearSelection() end)
    p:SetShown(browse:IsShown() and Tabs:Selected() == "gear")

    panel, progress = p, bar
end

-- Texto con el conjunto que llevas puesto (con su icono), que es con lo que se compara.
-- Se lee en vivo (sin caché) para no quedarse con un valor de antes de que el juego cargue los conjuntos.
local function ComparedSetText()
    local set = WornSet()
    if not set then return "|cffaaaaaaEquipo actual (sin conjunto)|r" end
    local text = set.icon and ("|T%s:0|t %s"):format(tostring(set.icon), set.name) or set.name
    if set.partial then text = text .. " |cffaaaaaa(parcial)|r" end
    return text
end

local function UpdateProgress()
    if not progress then return end
    panel.SetName:SetText(ComparedSetText())
    local level = (UnitLevel and UnitLevel("player")) or 1
    panel.BestLabel:SetText(("Lo que puedes llevar, de nivel %d a %d"):format(math.max(1, level - LevelRange()), level))
    if not comparing then
        progress:SetMinMaxValues(0, 1)
        progress:SetValue(0)
        progress:SetStatusBarColor(1, 0.82, 0)
        progress.Count:SetText("|cffffd76aPulsa Comparar para calcular|r")
        return
    end
    local res = browse and browse.browseResults
    local total, done = 0, 0
    if res then
        for _, r in ipairs(res) do
            local link = ItemLinkFor(r)
            if link then
                total = total + 1
                if cache[link] ~= nil then done = done + 1 end
            end
        end
    end
    local full = HasFullResults()
    progress:SetMinMaxValues(0, math.max(total, 1))
    progress:SetValue(done)
    if total > 0 and done >= total and full then
        progress:SetStatusBarColor(0.15, 0.85, 0.15)
    else
        progress:SetStatusBarColor(1, 0.82, 0)
    end
    local text = ("%d de %d"):format(done, total)
    if total == 0 and full then
        text = "Ningún resultado"
    elseif done >= total and full then
        text = "|cffa9f08aTodo calculado|r · " .. text
    elseif not full then
        text = "Cargando… " .. text
    end
    if priceLimit then text = text .. (" · hasta %d de oro"):format(priceLimit / 10000) end
    progress.Count:SetText(text)
end

-- Pide al servidor el siguiente bloque de resultados hasta tenerlos todos
local requestPending = false
local function RequestMoreIfNeeded()
    if requestPending or not comparing or not DB().autoLoad then return end
    if not (C_AuctionHouse and C_AuctionHouse.RequestMoreBrowseResults) then return end
    if not (browse and browse:IsVisible()) or HasFullResults() then return end
    requestPending = true
    C_Timer.After(0.2, function()
        requestPending = false
        if comparing and browse and browse:IsVisible() and not HasFullResults() then
            pcall(C_AuctionHouse.RequestMoreBrowseResults)
        end
    end)
end

OnRatingsChanged = function(queueEmpty)
    UpdateProgress()
    statsDirty = true
    if sortActive then
        local now = GetTime and GetTime() or 0
        if queueEmpty or now - lastResort > 0.6 then SortResults() end
    end
    RefreshCells()
end

-- Botón "Comparar": calcula (y carga entera, si autoLoad) la búsqueda actual
StartCompare = function()
    if not (browse and browse:IsVisible()) then return end
    comparing = true
    statsDirty = true
    ComputeStats() -- encola el cálculo de todos los resultados cargados
    if sortActive then SortResults() end
    RefreshCells()
    UpdateProgress()
    RequestMoreIfNeeded()
end

-- true tras pulsar "Mejor arma" / "Mejor armadura": al llegar los resultados se compara solo
local autoCompare = false

-- Búsqueda nueva o AH cerrada: se apaga el cálculo y se descarta lo pendiente
-- (la caché se conserva: volver a comparar un objeto ya visto es instantáneo)
local function StopCompare()
    comparing = false
    autoCompare = false
    priceLimit, limitReached, typeLimit = nil, false, nil
    ns.ClearSelection()
    wipe(queue); wipe(queued); wipe(attempts)
    worker:Hide()
    statsDirty = true
end

local function ClearCache()
    wipe(cache); wipe(queue); wipe(queued); wipe(attempts)
    rateWeights = nil
    statsDirty = true
    worker:Hide()
    -- con la AH cerrada basta con vaciar: se recalculará al volver a abrirla
    if not AHOpen() then return end
    if sortActive then SortResults() end
    RefreshCells()
    UpdateProgress()
end

-- Botones "Mejor arma" / "Mejor armadura": busca lo que puedes llevar con nivel
-- requerido entre el tuyo y LevelRange() menos, y al llegar los resultados los compara y
-- ordena por GSI. Se llama directamente a C_AuctionHouse.SendBrowseQuery (como
-- Auctionator) y no a los métodos de AuctionHouseFrame, para no contaminarla.
SearchBest = function(kind)
    if not (browse and browse:IsVisible()) then return end
    local AH = C_AuctionHouse
    if not (AH and AH.SendBrowseQuery) then Print("esta versión del juego no permite buscar desde el addon") return end
    if not (GSI_CompareEngine and GSI_CompareEngine.Compare) then
        Print("hace falta GearSetImprover para saber qué es mejor")
        return
    end

    local level = (UnitLevel and UnitLevel("player")) or 1
    local F = (Enum and Enum.AuctionHouseFilter) or {}
    local filters = {}
    for _, k in ipairs({ "UsableOnly", "CommonQuality", "UncommonQuality", "RareQuality",
                         "EpicQuality", "LegendaryQuality", "ArtifactQuality" }) do
        if F[k] then filters[#filters + 1] = F[k] end
    end
    if not ns.AnyType(kind) then Print("no hay ningún tipo marcado: pulsa «Elegir tipos»") return end
    local classFilters, types = ns.TypeFilters(kind)
    local SO = (Enum and Enum.AuctionHouseSortOrder) or {}

    local query = {
        searchString = "",
        minLevel = math.max(1, level - LevelRange()),
        maxLevel = level,
        filters = filters,
        itemClassFilters = classFilters,
        sorts = { { sortOrder = SO.Price or 0, reverseSort = false } },
    }
    local ok, err = pcall(AH.SendBrowseQuery, query)
    if not ok then Print("no se pudo buscar: " .. tostring(err)) return end

    -- después de enviarla: el gancho de SendBrowseQuery acaba de apagarlo todo
    autoCompare = true
    priceLimit, limitReached, typeLimit = ns.MaxCopper(), false, types
    sortActive, sortKind, sortDesc = true, "gsi", true
    SaveSort()
    UpdateArrow()
    Print(("Buscando %s%s de nivel %d a %d que puedes llevar%s…"):format(
        kind == "weapon" and "armas" or "armaduras", types and " de los tipos marcados" or "", query.minLevel, query.maxLevel,
        priceLimit and (", hasta %d de oro"):format(priceLimit / 10000) or ""))
end

local function TurnSortOff()
    sortActive = false
    SaveSort()
    UpdateArrow()
    -- volver al orden que dio el servidor
    if browse and C_AuctionHouse and C_AuctionHouse.GetBrowseResults and C_AuctionHouse.HasSearchResults ~= false then
        local ok, res = pcall(C_AuctionHouse.GetBrowseResults)
        if ok and type(res) == "table" then browse.browseResults = res; ApplyLimit() end
    end
    statsDirty = true -- filas nuevas: recalcular degradado y marcas
    if itemList and itemList.DirtyScrollFrame then itemList:DirtyScrollFrame() end
end

local function OnHeaderClick(kind)
    if sortActive and sortKind == kind then
        if not sortDesc then
            TurnSortOff()
            return
        end
        sortDesc = false
    else
        sortActive, sortKind, sortDesc = true, kind, true
    end
    SaveSort()
    UpdateArrow()
    SortResults()
end

-- ------------------------------------------------------------
-- Columnas GSI y Ratio en una franja propia, a la derecha de los resultados.
-- No se toca la tabla de Blizzard: añadirle columnas o sustituir sus métodos
-- contamina (taint) la casa de subastas y las bolsas que abre, y luego el juego
-- bloquea el clic derecho en las bolsas (p. ej. la piedra de hogar).
-- Las celdas se colocan a la altura de cada fila visible en cada fotograma.
-- ------------------------------------------------------------
local COL_GSI_W, COL_RATIO_W, PAD, HEADER_H, TITLE_H = 62, 58, 6, 19, 24
local STRIP_W = PAD + COL_GSI_W + PAD + COL_RATIO_W + PAD
local cells = {}

local function NewCell(i)
    local f = CreateFrame("Button", nil, strip)
    f.GSI = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.GSI:SetPoint("LEFT", PAD, 0)
    f.GSI:SetWidth(COL_GSI_W)
    f.GSI:SetJustifyH("RIGHT")
    f.Ratio = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.Ratio:SetPoint("LEFT", f.GSI, "RIGHT", PAD, 0)
    f.Ratio:SetWidth(COL_RATIO_W)
    f.Ratio:SetJustifyH("RIGHT")
    -- marca del mejor de su ranura: pergamino y estrella a la izquierda
    f.Best = S.Block(f, "BORDER", C.parchment[1], C.parchment[2], C.parchment[3])
    f.Best:SetPoint("TOPLEFT", 0, 0)
    f.Best:SetPoint("BOTTOMRIGHT", 0, 1)
    f.Star = f:CreateTexture(nil, "OVERLAY")
    f.Star:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    f.Star:SetSize(12, 12)
    f.Star:SetPoint("LEFT", 2, 0)
    -- marco del objeto elegido para comprar
    f.Chosen = {}
    for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local t = S.Block(f, "ARTWORK", 0.90, 0.35, 0.12)
        if i <= 2 then
            t:SetPoint(side .. "LEFT") t:SetPoint(side .. "RIGHT") t:SetHeight(2)
        else
            t:SetPoint("TOP" .. side) t:SetPoint("BOTTOM" .. side) t:SetWidth(2)
        end
        f.Chosen[i] = t
    end
    f:SetScript("OnClick", function(self) if self.rowData then ns.SelectRow(self.rowData) end end)
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.bestSlot then
            GameTooltip:SetText("Mejor de su tipo")
            GameTooltip:AddLine(SlotName(self.bestSlot) .. ": el que más mejora GSI de los resultados cargados.", 1, 1, 1, true)
            GameTooltip:AddLine("Clic: ver su precio de ahora y comprarlo", 0.6, 0.6, 0.6)
        else
            GameTooltip:SetText("Clic: ver su precio de ahora y comprarlo")
        end
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.Highlight = f:CreateTexture(nil, "BACKGROUND")
    f.Highlight:SetAllPoints()
    f.Highlight:SetColorTexture(1, 0.84, 0.42, 0.14)
    cells[i] = f
    return f
end

local function SetBest(f, slot)
    f.bestSlot = slot
    f.Best:SetShown(slot ~= nil)
    f.Star:SetShown(slot ~= nil)
end

local function FillCell(f, rowData)
    f.rowData = rowData
    local chosen = ns.SelectedKey()
    chosen = chosen ~= nil and chosen == RowKey(rowData)
    for _, t in ipairs(f.Chosen) do t:SetShown(chosen) end
    local link = comparing and ItemLinkFor(rowData)
    if not link then f.GSI:SetText(""); f.Ratio:SetText(""); SetBest(f, nil); return end
    if statsDirty then ComputeStats() end
    local slot = bestRow[RowKey(rowData)]
    SetBest(f, slot)
    f.GSI:SetShadowColor(0, 0, 0, slot and 0 or 1) -- sobre pergamino la sombra emborrona
    f.Ratio:SetShadowColor(0, 0, 0, slot and 0 or 1)
    local rt = Rate(link)
    f.GSI:SetText(FormatRating(rt, slot and ON_PARCHMENT or ON_WOOD))
    if rt == nil then
        f.Ratio:SetText("…"); f.Ratio:SetTextColor(0.66, 0.60, 0.53)
        return
    end
    local v = RatioOf(rowData, rt)
    if not v then f.Ratio:SetText(""); return end
    if statsDirty then ComputeStats() end
    local r, g, b = GradientRGB(Quality(v))
    local dim = slot and 0.42 or 1 -- los mismos colores, oscuros, sobre el pergamino
    f.Ratio:SetText(FormatRatioNumber(v))
    f.Ratio:SetTextColor(r * dim, g * dim, b * dim)
end

-- Datos de la fila (solo lectura de lo que ya ha puesto Blizzard)
local function RowDataOf(row)
    if type(row.rowData) == "table" then return row.rowData end
    if row.GetElementData then
        local ok, ed = pcall(row.GetElementData, row)
        if ok then
            if type(ed) == "table" and ed.itemKey then return ed end
            local res = browse and browse.browseResults
            if type(ed) == "number" and res then return res[ed] end
        end
    end
end

local function ForEachRow(fn)
    local sb = itemList and itemList.ScrollBox
    if sb and sb.ForEachFrame then
        pcall(sb.ForEachFrame, sb, fn)
        return
    end
    local sf = itemList and itemList.ScrollFrame
    if sf and type(sf.buttons) == "table" then
        for _, row in ipairs(sf.buttons) do fn(row) end
    end
end

-- Coloca y rellena las celdas de las filas visibles
local function UpdateStrip()
    if not (cols and strip and cols:IsVisible()) then return end
    local top = strip:GetTop()
    local used = 0
    if top then
        ForEachRow(function(row)
            if not row:IsVisible() then return end
            local rd = RowDataOf(row)
            local rtop, h = row:GetTop(), row:GetHeight()
            if not (rd and rtop and h and h > 0) then return end
            used = used + 1
            local f = cells[used] or NewCell(used)
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", strip, "TOPLEFT", 0, rtop - top)
            f:SetSize(STRIP_W, h)
            FillCell(f, rd)
            f.Highlight:SetShown(row:IsMouseOver())
            f:Show()
        end)
    end
    for i = used + 1, #cells do cells[i]:Hide() end
end

RefreshCells = UpdateStrip

local function MakeHeader(parent, text, width, kind, title, lines)
    local h = CreateFrame("Button", nil, parent)
    h:SetSize(width, HEADER_H)
    h.Text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h.Text:SetPoint("RIGHT", -2, 0)
    h.Text:SetText(text)
    h.Arrow = h:CreateTexture(nil, "OVERLAY")
    h.Arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    h.Arrow:SetSize(9, 8)
    h.Arrow:SetPoint("RIGHT", h.Text, "LEFT", -3, 0)
    h.Arrow:Hide()
    h:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    h:SetScript("OnClick", function() OnHeaderClick(kind) end)
    h:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        for _, l in ipairs(lines) do GameTooltip:AddLine(l[1], l[2], l[3], l[4], true) end
        GameTooltip:Show()
    end)
    h:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return h
end

-- Franja con cabeceras, hija de la pestaña Comprar (se oculta con ella)
local function CreateColumns()
    local ahf = _G.AuctionHouseFrame
    local sb = itemList and (itemList.ScrollBox or itemList.ScrollFrame)
    if cols or not (ahf and browse and sb) then return end

    local ok, c = pcall(CreateFrame, "Frame", "KovSuiteAGColumns", browse, "BackdropTemplate")
    if not ok then c = CreateFrame("Frame", "KovSuiteAGColumns", browse) end
    c:SetWidth(STRIP_W + 8)
    S.Wood(c)
    local top = S.Block(c, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    top:SetPoint("TOPLEFT", 4, -4)
    top:SetPoint("TOPRIGHT", -4, -4)
    top:SetHeight(TITLE_H)
    local name = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    name:SetPoint("LEFT", top, 8, 0)
    name:SetText("Mejora")

    -- pegada al borde derecho de la casa de subastas, a la altura de las filas
    local function Place()
        local ar, sr = ahf:GetRight(), sb:GetRight()
        local dx = (ar and sr) and (ar - sr + 2) or 24
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", sb, "TOPRIGHT", dx, HEADER_H + TITLE_H + 6)
        c:SetPoint("BOTTOMLEFT", sb, "BOTTOMRIGHT", dx, -4)
    end
    Place()

    local s = CreateFrame("Frame", nil, c)
    s:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -(HEADER_H + TITLE_H + 6))
    s:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -4, 4)
    s:SetClipsChildren(true)
    strip, cols = s, c

    gsiHeader = MakeHeader(c, "GSI", COL_GSI_W, "gsi", "Mejora GSI frente a lo equipado", {
        { "Clic: ordenar de mayor a menor, luego de menor a mayor, luego quitar.", 1, 1, 1 },
        { "Ordena todos los resultados ya cargados.", 1, 0.82, 0 },
    })
    gsiHeader:SetPoint("BOTTOMLEFT", s, "TOPLEFT", PAD, 2)
    ratioHeader = MakeHeader(c, "Ratio", COL_RATIO_W, "ratio", "Ratio GSI / precio", {
        { "Puntos de GSI por cada oro (precio convertido a oro). Mayor es mejor.", 1, 1, 1 },
        { "Verde = mejor ratio, rojo = peor, respecto a los resultados cargados.", 1, 0.82, 0 },
        { "Clic: ordenar de mayor a menor, luego de menor a mayor, luego quitar.", 1, 1, 1 },
    })
    ratioHeader:SetPoint("LEFT", gsiHeader, "RIGHT", PAD, 0)
    UpdateArrow()

    c:SetScript("OnShow", Place)
    browse:HookScript("OnShow", Place) -- Desencantar se coloca aquí aunque la franja esté oculta
    c:SetShown(Tabs:Selected() == "gear")
    c:SetScript("OnUpdate", UpdateStrip)
end

-- Pestaña «Mejorar equipo»: el panel y las columnas van juntos
Tabs:Register("gear", 1, "Mejorar equipo", "Interface\\Icons\\INV_Sword_04", function(selected)
    if cols then cols:SetShown(selected) end
    if not panel then return end
    panel:SetShown(selected and browse:IsShown())
    if not selected then ns.ClearSelection() end
end)

-- ------------------------------------------------------------
-- Instalación
-- ------------------------------------------------------------
local installed = false

local function Install()
    if installed then return end
    local ahf = _G.AuctionHouseFrame
    local bf = ahf and ahf.BrowseResultsFrame
    local il = bf and bf.ItemList
    if not il then return end
    installed = true
    browse, itemList = bf, il
    LoadSort()
    pcall(CreateColumns)
    pcall(CreateProgress)

    -- cada búsqueda nueva, la haga quien la haga (Blizzard, Auctionator...), apaga el cálculo
    if C_AuctionHouse and C_AuctionHouse.SendBrowseQuery then
        hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", function()
            StopCompare()
            UpdateProgress()
        end)
    end

    -- cada vez que llegan resultados, reaplicar el orden (solo tras pulsar Comparar)
    hooksecurefunc(bf, "UpdateBrowseResults", function()
        statsDirty = true
        ApplyLimit()
        if autoCompare then
            autoCompare = false
            StartCompare()
            return
        end
        if not comparing then UpdateProgress() return end
        ComputeStats() -- encola el calculo de todos los resultados cargados
        if sortActive then SortResults() end
        RefreshCells()
        UpdateProgress()
        RequestMoreIfNeeded()
    end)
    -- si el jugador usa una cabecera de la AH, manda el orden del servidor
    hooksecurefunc(bf, "SetSortOrder", function()
        if sortActive then sortActive = false; SaveSort(); UpdateArrow() end
    end)
    if GSI_ItemOverlay and GSI_ItemOverlay.ClearCache then
        hooksecurefunc(GSI_ItemOverlay, "ClearCache", ClearCache)
    end
    -- al cerrar la AH se detiene todo cálculo pendiente
    _G.AuctionHouseFrame:HookScript("OnHide", StopCompare)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:RegisterEvent("PLAYER_LEVEL_UP")
pcall(ev.RegisterEvent, ev, "AUCTION_HOUSE_SHOW")
pcall(ev.RegisterEvent, ev, "EQUIPMENT_SWAP_FINISHED")
pcall(ev.RegisterEvent, ev, "EQUIPMENT_SETS_CHANGED")
ev:SetScript("OnEvent", function(_, event, result, setID)
    if event == "EQUIPMENT_SWAP_FINISHED" then
        -- entre conjuntos con las mismas piezas no salta PLAYER_EQUIPMENT_CHANGED
        if result then RememberSet(setID) end
        if installed then ClearCache() end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" or event == "EQUIPMENT_SETS_CHANGED" then
        if installed then ClearCache() end
    else
        Install()
        if installed then pcall(UpdateProgress) end
    end
end)

-- Botón del minimapa: abre un menú con las opciones
local function OpenMenu(button)
    local db = Module.db
    if not db then return end
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return SlashCmdList.KOVSUITEAG("") end
    MenuUtil.CreateContextMenu(button, function(_, root)
        root:CreateTitle("KovSuite: mejorar equipo")
        if _G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() then
            root:CreateButton("Ver «Mejorar equipo»", function() Tabs:Select("gear", true) end)
        end
        root:CreateCheckbox("Mejora en porcentaje", function() return db.percent end, function()
            db.percent = not db.percent
            RefreshCells()
        end)
        root:CreateCheckbox("Al comparar, cargar todos los resultados", function() return db.autoLoad end, function()
            db.autoLoad = not db.autoLoad
            RequestMoreIfNeeded()
        end)
        local range = root:CreateButton("Niveles por debajo del tuyo")
        for _, n in ipairs({ 0, 3, 5, 10, 15, MAX_LEVEL_RANGE }) do
            range:CreateRadio(tostring(n), function() return LevelRange() == n end, function()
                db.levelRange = n
                pcall(UpdateProgress)
            end)
        end
    end)
end

local BUTTON = {
    name = "KovSuiteAuctionGSIMinimapButton", show = "minimap", angle = "minimapAngle",
    icon = "Interface\\Icons\\INV_Hammer_15", title = "KovSuite Mejorar equipo",
    text = "Busca en la subasta las mejoras para tu equipo. El panel sale al abrir la casa de subastas.",
    click = "opciones", db = DB, onClick = OpenMenu,
}

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function() KovSuite:UpdateMinimapButton(BUTTON) end)

SLASH_KOVSUITEAG1 = "/kag"
SLASH_KOVSUITEAG2 = "/gsiah"
SlashCmdList["KOVSUITEAG"] = function(msg)
    msg = (msg or ""):lower()
    if msg == "percent" or msg == "porcentaje" then
        local db = Module.db
        if not db then Print("aún no se ha cargado la configuración") return end
        db.percent = not db.percent
        Print("Mostrar como " .. (db.percent and "porcentaje" or "diferencia numérica"))
        RefreshCells()
    elseif msg == "cargar" or msg == "autoload" then
        local db = Module.db
        if not db then Print("aún no se ha cargado la configuración") return end
        db.autoLoad = not db.autoLoad
        Print("Al comparar, cargar todos los resultados sin hacer scroll: " .. (db.autoLoad and "sí" or "no"))
        RequestMoreIfNeeded()
    elseif msg == "minimapa" then
        Print(KovSuite:ToggleMinimapButton(BUTTON, "/kag minimapa"))
    elseif msg:match("^rango") then
        local db = Module.db
        if not db then Print("aún no se ha cargado la configuración") return end
        local n = tonumber(msg:match("^rango%s+(%d+)"))
        if n then
            db.levelRange = math.max(0, math.min(MAX_LEVEL_RANGE, n))
            pcall(UpdateProgress)
        end
        Print(("Mejor arma / armadura: de tu nivel a %d niveles menos (/kag rango <0-%d> para cambiarlo)"):format(
            LevelRange(), MAX_LEVEL_RANGE))
    elseif msg == "debug" then
        Install()
        Print("Instalado: " .. tostring(installed))
        Print("AuctionHouseFrame: " .. tostring(_G.AuctionHouseFrame ~= nil))
        Print("BrowseResultsFrame: " .. tostring(browse ~= nil))
        Print("ItemList: " .. tostring(itemList ~= nil))
        Print("Columnas creadas: " .. tostring(cols ~= nil) .. " | ScrollBox: " .. tostring(itemList and itemList.ScrollBox ~= nil))
        Print("Resultados cargados: " .. tostring(browse and browse.browseResults and #browse.browseResults or "n/d"))
        Print("Comparando: " .. tostring(comparing))
        Print("Cálculos en cola: " .. #queue)
        Print("Todos los resultados recibidos del servidor: " .. tostring(HasFullResults()))
        if GSI_UI and GSI_UI.GetWornSetWeights then
            local ok, spec, mode, n = pcall(GSI_UI.GetWornSetWeights, GSI_UI)
            Print(("GSI GetWornSetWeights: ok=%s spec=%s modo=%s conjunto=%s"):format(
                tostring(ok), tostring(spec), tostring(mode), tostring(n)))
        end
        local activeSpec, activeMode = GSIState()
        Print(("GSI activo: spec=%s modo=%s"):format(tostring(activeSpec), tostring(activeMode)))
        local set = WornSet()
        Print(("Conjunto elegido: %s spec=%s modo=%s"):format(
            tostring(set and set.name), tostring(set and set.spec), tostring(set and set.mode)))
        local CE = C_EquipmentSet
        if CE and CE.GetEquipmentSetIDs then
            for _, id in ipairs(CE.GetEquipmentSetIDs() or {}) do
                local name, _, _, isEquipped, numItems, numEquipped = CE.GetEquipmentSetInfo(id)
                Print(("Conjunto %s: puesto=%s piezas=%s/%s"):format(
                    tostring(name), tostring(isEquipped), tostring(numEquipped), tostring(numItems)))
            end
        end
        Print("RequestMoreBrowseResults disponible: " .. tostring(C_AuctionHouse and C_AuctionHouse.RequestMoreBrowseResults ~= nil))
    else
        Print("/kag porcentaje - alterna diferencia numérica / porcentaje")
        Print("/kag cargar     - al comparar, cargar todos los resultados sin hacer scroll (sí/no)")
        Print("/kag rango <n>  - Mejor arma / armadura: incluir hasta n niveles por debajo del tuyo (ahora " .. LevelRange() .. ")")
        Print("/kag minimapa   - botón del minimapa (sí/no)")
        Print("/kag debug      - estado del módulo (úsalo con la AH abierta)")
    end
end
