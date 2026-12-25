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

-- Configuración guardada a través de KovSuite_Core (KovSuiteDB.modules.AuctionGSI)
local DEFAULTS = {
    percent = false,
    autoLoad = true,
    -- "Mejor arma" / "Mejor armadura": niveles por debajo del tuyo que se incluyen
    levelRange = 5,
    -- última ordenación propia elegida (se recupera al abrir la AH y en cada búsqueda)
    sortActive = false, sortKind = "gsi", sortDesc = true,
}
local Module = KovSuite:RegisterModule("AuctionGSI", DEFAULTS)
local function DB() return Module.db or DEFAULTS end
local MAX_LEVEL_RANGE = 20
local function LevelRange()
    local n = tonumber(DB().levelRange) or DEFAULTS.levelRange
    return math.max(0, math.min(MAX_LEVEL_RANGE, math.floor(n)))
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
local GREEN, RED, GREY = "|cff26ff26", "|cffff3838", "|cff888888"

local function FormatRating(rt)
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
    local k = rowData and rowData.itemKey
    if not (k and k.itemID) then return nil end
    return k.itemID .. ":" .. (k.itemLevel or 0) .. ":" .. (k.itemSuffix or 0)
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
    if C_AuctionHouse and C_AuctionHouse.HasFullBrowseResults then
        local ok, full = pcall(C_AuctionHouse.HasFullBrowseResults)
        if ok then return full end
    end
    return true -- sin API: no hay forma de pedir más
end

-- Ventana pequeña a la derecha de la casa de subastas
local function CreateProgress()
    local ahf = _G.AuctionHouseFrame
    if panel or not (ahf and browse) then return end

    local ok, p = pcall(CreateFrame, "Frame", "KovSuiteAGPanel", ahf, "BackdropTemplate")
    if not ok then p = CreateFrame("Frame", "KovSuiteAGPanel", ahf) end
    p:SetSize(230, 156)
    if cols then
        p:SetPoint("TOPLEFT", cols, "TOPRIGHT", 2, 0)
    else
        p:SetPoint("TOPLEFT", ahf, "TOPRIGHT", 4, -30)
    end
    p:SetFrameStrata(ahf:GetFrameStrata())
    if p.SetBackdrop then
        p:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8", -- color sólido: la textura de tooltip transparenta
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        p:SetBackdropColor(0.04, 0.04, 0.05, 0.97)
    else
        local bg = p:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.04, 0.04, 0.05, 0.97)
    end

    p.Title = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    p.Title:SetPoint("TOP", 0, -8)
    p.Title:SetText("Cálculo GSI")

    -- Botón de información (esquina superior derecha): la ayuda sale al pasar el ratón
    local info = CreateFrame("Button", "KovSuiteAGInfoButton", p)
    info:SetSize(18, 18)
    info:SetPoint("TOPRIGHT", -6, -6)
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
        T:SetText("Cálculo GSI: cómo funciona")
        Body("Compara cada resultado de la casa de subastas con lo que llevas puesto, usando GearSetImprover y el conjunto que aparece bajo el título.")
        Head("Comparar")
        Body("Púlsalo después de hacer una búsqueda: calcula GSI y Ratio de todos los resultados, cargándolos sin que tengas que hacer scroll. Cada búsqueda nueva lo apaga, así que hay que volver a pulsarlo.")
        Head("Mejor arma / Mejor armadura")
        Body(("Buscan solo lo que puedes llevar, de tu nivel hasta %d niveles menos (/kag rango <n> para cambiarlo), y comparan solos: lo mejor queda arriba. Armadura incluye anillos, collares, capas y escudos."):format(LevelRange()))
        Head("Columna GSI")
        Body("Cuánto mejora (verde) o empeora (rojo) cada objeto frente a lo que llevas. /kag porcentaje lo muestra en %.")
        Head("Columna Ratio")
        Body("Puntos de GSI por cada oro que cuesta: cuanto mayor, mejor compra. Verde es el mejor ratio y rojo el peor, entre los resultados cargados. Solo sale en los objetos que mejoran.")
        Head("Ordenar")
        Body("Clic en la cabecera GSI o Ratio: de mayor a menor, luego de menor a mayor, y otro clic lo quita.")
        Head("Objetos iluminados")
        Body("La estrella y el fondo dorado marcan el objeto que más mejora GSI de cada ranura (peto, brazales, anillo, escudo, arma de una mano…). Si nada mejora una ranura, no se marca ninguno.")
        Head("Barra de progreso")
        Body("Resultados calculados / resultados cargados. Se pone verde cuando están todos cargados del servidor y calculados.")
        T:Show()
    end)
    info:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p.InfoButton = info

    -- Conjunto con el que compara GSI
    p.SetName = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.SetName:SetPoint("TOP", p.Title, "BOTTOM", 0, -3)
    p.SetName:SetWidth(216)
    p.SetName:SetWordWrap(false)

    local bar = CreateFrame("StatusBar", nil, p)
    bar:SetSize(206, 10)
    bar:SetPoint("TOP", p.SetName, "BOTTOM", 0, -6)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    local bbg = bar:CreateTexture(nil, "BACKGROUND")
    bbg:SetPoint("TOPLEFT", -1, 1)
    bbg:SetPoint("BOTTOMRIGHT", 1, -1)
    bbg:SetColorTexture(0.15, 0.15, 0.15, 1)

    bar.Count = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.Count:SetPoint("TOP", bar, "BOTTOM", 0, -4)

    local btn = CreateFrame("Button", "KovSuiteAGCompareButton", p, "UIPanelButtonTemplate")
    btn:SetSize(212, 22)
    btn:SetPoint("TOP", bar.Count, "BOTTOM", 0, -6)
    btn:SetText("Comparar")
    btn:SetScript("OnClick", function() StartCompare() end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Comparar")
        GameTooltip:AddLine("Calcula GSI y Ratio de los resultados de esta búsqueda.", 1, 1, 1, true)
        GameTooltip:AddLine("Al hacer otra búsqueda hay que volver a pulsarlo.", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p.CompareButton = btn

    -- Buscar lo mejor que puedes llevar: de tu nivel hasta LevelRange() por debajo
    local function BestButton(name, text, kind, title, what)
        local b = CreateFrame("Button", name, p, "UIPanelButtonTemplate")
        b:SetSize(106, 22)
        b:SetText(text)
        b:SetScript("OnClick", function() SearchBest(kind) end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(title)
            GameTooltip:AddLine(("Busca %s que puedes llevar, de nivel requerido entre tu nivel y %d menos."):format(what, LevelRange()), 1, 1, 1, true)
            GameTooltip:AddLine("Después compara todos los resultados y los ordena por GSI, el mejor arriba.", 1, 0.82, 0, true)
            GameTooltip:AddLine("/kag rango <n> cambia cuántos niveles por debajo se incluyen.", 0.6, 0.6, 0.6, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return b
    end
    -- rótulo de la sección con una línea a cada lado
    p.BestLabel = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    p.BestLabel:SetPoint("CENTER", btn, "BOTTOM", 0, -14)
    -- las dos líneas comparten la misma altura que el centro del rótulo
    local function Line(edge, labelEdge, x)
        local t = p:CreateTexture(nil, "ARTWORK")
        t:SetColorTexture(1, 0.82, 0, 0.35)
        t:SetHeight(1)
        t:SetPoint(edge, btn, "BOTTOM" .. edge, 0, -14)
        t:SetPoint(labelEdge, p.BestLabel, edge, x, 0)
        return t
    end
    p.BestLineL = Line("LEFT", "RIGHT", -6)
    p.BestLineR = Line("RIGHT", "LEFT", 6)

    p.WeaponButton = BestButton("KovSuiteAGBestWeaponButton", "Mejor arma", "weapon", "Mejor arma", "armas")
    p.WeaponButton:SetPoint("TOPRIGHT", btn, "BOTTOM", -2, -24)
    p.ArmorButton = BestButton("KovSuiteAGBestArmorButton", "Mejor armadura", "armor", "Mejor armadura", "armaduras (también anillos, collares, capas…)")
    p.ArmorButton:SetPoint("TOPLEFT", btn, "BOTTOM", 2, -24)

    p:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Cálculo GSI")
        GameTooltip:AddLine("Pulsa Comparar para calcular los resultados de la búsqueda actual.", 1, 1, 1, true)
        GameTooltip:AddLine("Resultados con su valor GSI ya calculado / resultados cargados.", 1, 1, 1, true)
        GameTooltip:AddLine("Verde: todos los resultados cargados del servidor y calculados.", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    p:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Solo en la pestaña Comprar
    browse:HookScript("OnShow", function() p:Show() end)
    browse:HookScript("OnHide", function() p:Hide() end)
    if not browse:IsShown() then p:Hide() end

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
    panel.BestLabel:SetText(("Buscar lo mejor · nivel %d–%d"):format(math.max(1, level - LevelRange()), level))
    if not comparing then
        progress:SetMinMaxValues(0, 1)
        progress:SetValue(0)
        progress:SetStatusBarColor(1, 0.82, 0)
        progress.Count:SetText("|cffaaaaaaPulsa Comparar para calcular|r")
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
    local text = done .. "/" .. total
    if not full then text = text .. "  |cffaaaaaa(cargando del servidor…)|r" end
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
    local IC = (Enum and Enum.ItemClass) or {}
    local classID = (kind == "weapon") and (IC.Weapon or 2) or (IC.Armor or 4)
    local SO = (Enum and Enum.AuctionHouseSortOrder) or {}

    local query = {
        searchString = "",
        minLevel = math.max(1, level - LevelRange()),
        maxLevel = level,
        filters = filters,
        itemClassFilters = { { classID = classID } },
        sorts = { { sortOrder = SO.Price or 0, reverseSort = false } },
    }
    local ok, err = pcall(AH.SendBrowseQuery, query)
    if not ok then Print("no se pudo buscar: " .. tostring(err)) return end

    -- después de enviarla: el gancho de SendBrowseQuery acaba de apagarlo todo
    autoCompare = true
    sortActive, sortKind, sortDesc = true, "gsi", true
    SaveSort()
    UpdateArrow()
    Print(("Buscando %s de nivel %d a %d que puedes llevar…"):format(
        kind == "weapon" and "armas" or "armaduras", query.minLevel, query.maxLevel))
end

local function TurnSortOff()
    sortActive = false
    SaveSort()
    UpdateArrow()
    -- volver al orden que dio el servidor
    if browse and C_AuctionHouse and C_AuctionHouse.GetBrowseResults and C_AuctionHouse.HasSearchResults ~= false then
        local ok, res = pcall(C_AuctionHouse.GetBrowseResults)
        if ok and type(res) == "table" then browse.browseResults = res end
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
local COL_GSI_W, COL_RATIO_W, PAD, HEADER_H = 58, 62, 6, 19
local STRIP_W = PAD + COL_GSI_W + PAD + COL_RATIO_W + PAD
local cells = {}

local function NewCell(i)
    local f = CreateFrame("Frame", nil, strip)
    f.GSI = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.GSI:SetPoint("LEFT", PAD, 0)
    f.GSI:SetWidth(COL_GSI_W)
    f.GSI:SetJustifyH("RIGHT")
    f.Ratio = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.Ratio:SetPoint("LEFT", f.GSI, "RIGHT", PAD, 0)
    f.Ratio:SetWidth(COL_RATIO_W)
    f.Ratio:SetJustifyH("RIGHT")
    -- marca del mejor de su ranura: fondo dorado y estrella a la izquierda
    f.Best = f:CreateTexture(nil, "BORDER")
    f.Best:SetAllPoints()
    f.Best:SetColorTexture(1, 0.82, 0, 0.14)
    f.Star = f:CreateTexture(nil, "OVERLAY")
    f.Star:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    f.Star:SetSize(12, 12)
    f.Star:SetPoint("LEFT", 2, 0)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
        if not self.bestSlot then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Mejor de su tipo")
        GameTooltip:AddLine(SlotName(self.bestSlot) .. ": el que más mejora GSI de los resultados cargados.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.Highlight = f:CreateTexture(nil, "BACKGROUND")
    f.Highlight:SetAllPoints()
    f.Highlight:SetColorTexture(1, 1, 1, 0.08)
    cells[i] = f
    return f
end

local function SetBest(f, slot)
    f.bestSlot = slot
    f.Best:SetShown(slot ~= nil)
    f.Star:SetShown(slot ~= nil)
end

local function FillCell(f, rowData)
    local link = comparing and ItemLinkFor(rowData)
    if not link then f.GSI:SetText(""); f.Ratio:SetText(""); SetBest(f, nil); return end
    if statsDirty then ComputeStats() end
    SetBest(f, bestRow[RowKey(rowData)])
    local rt = Rate(link)
    f.GSI:SetText(FormatRating(rt))
    if rt == nil then
        f.Ratio:SetText("…"); f.Ratio:SetTextColor(0.53, 0.53, 0.53)
        return
    end
    local v = RatioOf(rowData, rt)
    if not v then f.Ratio:SetText(""); return end
    if statsDirty then ComputeStats() end
    local r, g, b = GradientRGB(Quality(v))
    f.Ratio:SetText(FormatRatioNumber(v))
    f.Ratio:SetTextColor(r, g, b)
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
    if c.SetBackdrop then
        c:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8", -- color sólido: la textura de tooltip transparenta
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        c:SetBackdropColor(0.04, 0.04, 0.05, 0.97)
    end

    -- pegada al borde derecho de la casa de subastas, a la altura de las filas
    local function Place()
        local ar, sr = ahf:GetRight(), sb:GetRight()
        local dx = (ar and sr) and (ar - sr + 2) or 24
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", sb, "TOPRIGHT", dx, HEADER_H + 6)
        c:SetPoint("BOTTOMLEFT", sb, "BOTTOMRIGHT", dx, -4)
    end
    Place()

    local s = CreateFrame("Frame", nil, c)
    s:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -(HEADER_H + 6))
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
    c:SetScript("OnUpdate", UpdateStrip)
end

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
        Print("/kag debug      - estado del módulo (úsalo con la AH abierta)")
    end
end
