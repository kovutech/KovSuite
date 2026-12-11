-- ============================================================
-- KovSuite - Auction GSI (antes GSI Auction Column v0.4) - casa de subastas moderna
-- Añade una columna "GSI" a la tabla de resultados de Comprar con la mejora
-- (verde) o empeoramiento (rojo) frente a lo equipado, calculada por
-- GearSetImprover. La cabecera ordena en el cliente TODOS los resultados ya
-- cargados (la AH solo sabe ordenar por sus propias columnas).
-- v0.4: columna "Ratio" = GSI / precio en oro (puntos de GSI por cada oro; mayor es
-- mejor), ordenable, con degradado de color rojo (peor) -> verde (mejor) segun la
-- posicion del valor entre todos los resultados cargados.
-- ============================================================

-- Configuración guardada a través de KovSuite_Core (KovSuiteDB.modules.AuctionGSI)
local DEFAULTS = { percent = false }
local Module = KovSuite:RegisterModule("AuctionGSI", DEFAULTS)
local function DB() return Module.db or DEFAULTS end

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

local function RateWeights()
    if rateWeights == nil then
        rateWeights = false
        if GSI_UI and GSI_UI.GetWornSetWeights then
            local ok, spec, mode = pcall(GSI_UI.GetWornSetWeights, GSI_UI)
            if ok and spec then rateWeights = { spec = spec, mode = mode } end
        end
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

-- devuelve la valoración, false si no es comparable, nil si está pendiente
local function Rate(link)
    local c = cache[link]
    if c ~= nil then return c end
    if not queued[link] then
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
    local res = browse and browse.browseResults
    if not res then return end
    for _, r in ipairs(res) do
        local link = ItemLinkFor(r)
        if link then
            local v = RatioOf(r, Rate(link))
            if v then statsList[#statsList + 1] = v end
        end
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
local myTB, myCol, myHeader       -- tabla, columna y cabecera de la última maquetación
local myRatioCol, myRatioHeader   -- columna y cabecera Ratio de la última maquetación
local sortActive, sortKind, sortDesc = false, "gsi", true -- sortKind: "gsi" | "ratio"
local lastResort = 0

local function SetArrow(h, on)
    if not (h and h.Arrow) then return end
    if on then
        h.Arrow:Show()
        if sortDesc then h.Arrow:SetTexCoord(0, 1, 1, 0) else h.Arrow:SetTexCoord(0, 1, 0, 1) end
    else
        h.Arrow:Hide()
    end
end

local function UpdateArrow()
    SetArrow(myHeader, sortActive and sortKind == "gsi")
    SetArrow(myRatioHeader, sortActive and sortKind == "ratio")
end

local function RefreshCol(col)
    if not (myTB and col and myTB.rows) then return end
    for _, row in ipairs(myTB.rows) do
        local cell = col.cells and col.cells[row]
        if cell and cell.Populate and cell.rowData then cell:Populate(cell.rowData) end
    end
end

local function RefreshCells()
    RefreshCol(myCol)
    RefreshCol(myRatioCol)
end

local function SortResults()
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

OnRatingsChanged = function(queueEmpty)
    statsDirty = true
    if sortActive then
        local now = GetTime and GetTime() or 0
        if queueEmpty or now - lastResort > 0.6 then SortResults() end
    end
    RefreshCells()
end

local function ClearCache()
    wipe(cache); wipe(queue); wipe(queued); wipe(attempts)
    rateWeights = nil
    statsDirty = true
    if sortActive then SortResults() end
    RefreshCells()
end

local function TurnSortOff()
    sortActive = false
    UpdateArrow()
    -- volver al orden que dio el servidor
    if browse and C_AuctionHouse and C_AuctionHouse.GetBrowseResults and C_AuctionHouse.HasSearchResults ~= false then
        local ok, res = pcall(C_AuctionHouse.GetBrowseResults)
        if ok and type(res) == "table" then browse.browseResults = res end
    end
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
    UpdateArrow()
    SortResults()
end

-- ------------------------------------------------------------
-- Celdas de la columna (grupo de marcos propio, sin XML)
-- ------------------------------------------------------------
local CellMixin = {}
-- La fila de Blizzard llama estos dos métodos en todas sus celdas al pasar el ratón
function CellMixin:OnLineEnter() end
function CellMixin:OnLineLeave() end
function CellMixin:Populate(rowData)
    local link = ItemLinkFor(rowData)
    self.Text:SetText(link and FormatRating(Rate(link)) or "")
end

local RatioCellMixin = {}
function RatioCellMixin:OnLineEnter() end
function RatioCellMixin:OnLineLeave() end
function RatioCellMixin:Populate(rowData)
    local fs = self.Text
    local link = ItemLinkFor(rowData)
    if not link then fs:SetText(""); return end
    local rt = Rate(link)
    if rt == nil then
        fs:SetText("…"); fs:SetTextColor(0.53, 0.53, 0.53)
        return
    end
    local v = RatioOf(rowData, rt)
    if not v then fs:SetText(""); return end
    if statsDirty then ComputeStats() end
    local r, g, b = GradientRGB(Quality(v))
    fs:SetText(FormatRatioNumber(v))
    fs:SetTextColor(r, g, b)
end

local function MakeCellPool(cellMixin)
    local pool = CreateFramePool("FRAME", UIParent)
    local origAcquire = pool.Acquire
    pool.Acquire = function(self, ...)
        local f, isNew = origAcquire(self, ...)
        if not f.gsiCell then
            f.gsiCell = true
            if _G.TableBuilderCellMixin then Mixin(f, _G.TableBuilderCellMixin) end
            Mixin(f, cellMixin or CellMixin)
            f.Text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            f.Text:SetPoint("LEFT", 0, 0)
            f.Text:SetPoint("RIGHT", -4, 0)
            f.Text:SetJustifyH("RIGHT")
        end
        return f, isNew
    end
    return pool
end

-- Añade la columna a una tabla recién maquetada
local function AddColumn(tb)
    local owner = browse
    local ok, col = pcall(tb.AddUnsortableFixedWidthColumn, tb, owner, 0, 58, 0, 6, "GSI",
        "AuctionHouseTableCellQuantityTemplate")
    if not ok or not col then return end
    col.pool = MakeCellPool(CellMixin)

    -- colocarla antes de "Disponible" y la estrella de favoritos
    local cols = tb.columns
    if type(cols) == "table" and #cols >= 4 and cols[#cols] == col then
        table.remove(cols)
        table.insert(cols, #cols - 1, col)
    end

    myTB, myCol, myRatioCol, myRatioHeader = tb, col, nil, nil
    local h = col.GetHeaderFrame and col:GetHeaderFrame()
    myHeader = h
    if h then
        h:SetEnabled(true)
        h:SetScript("OnClick", function() OnHeaderClick("gsi") end)
        h:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Mejora GSI frente a lo equipado")
            GameTooltip:AddLine("Clic: ordenar de mayor a menor, luego de menor a mayor, luego quitar.", 1, 1, 1, true)
            GameTooltip:AddLine("Ordena todos los resultados ya cargados.", 1, 0.82, 0, true)
            GameTooltip:Show()
        end)
        h:SetScript("OnLeave", function() GameTooltip:Hide() end)
        UpdateArrow()
    end

    -- columna Ratio, justo a la derecha de GSI
    local okR, rcol = pcall(tb.AddUnsortableFixedWidthColumn, tb, owner, 0, 62, 0, 6, "Ratio",
        "AuctionHouseTableCellQuantityTemplate")
    if okR and rcol then
        rcol.pool = MakeCellPool(RatioCellMixin)
        local cs = tb.columns
        if type(cs) == "table" and cs[#cs] == rcol then
            table.remove(cs)
            local at
            for i, c in ipairs(cs) do if c == col then at = i break end end
            table.insert(cs, (at or (#cs - 1)) + 1, rcol)
        end
        myRatioCol = rcol
        local rh = rcol.GetHeaderFrame and rcol:GetHeaderFrame()
        myRatioHeader = rh
        if rh then
            rh:SetEnabled(true)
            rh:SetScript("OnClick", function() OnHeaderClick("ratio") end)
            rh:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("Ratio GSI / precio")
                GameTooltip:AddLine("Puntos de GSI por cada oro (precio convertido a oro). Mayor es mejor.", 1, 1, 1, true)
                GameTooltip:AddLine("Verde = mejor ratio, rojo = peor, respecto a los resultados cargados.", 1, 0.82, 0, true)
                GameTooltip:AddLine("Clic: ordenar de mayor a menor, luego de menor a mayor, luego quitar.", 1, 1, 1, true)
                GameTooltip:Show()
            end)
            rh:SetScript("OnLeave", function() GameTooltip:Hide() end)
            UpdateArrow()
        end
    end
end

local wrapped = setmetatable({}, { __mode = "k" })
local function WrapLayout(fn)
    if type(fn) ~= "function" or wrapped[fn] then return fn end
    local function layout(tb)
        fn(tb)
        AddColumn(tb)
    end
    wrapped[layout] = true
    return layout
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
    if not (il and il.SetTableBuilderLayout) then return end
    installed = true
    browse, itemList = bf, il

    -- toda maquetación futura de la tabla incluirá la columna
    local origSet = il.SetTableBuilderLayout
    il.SetTableBuilderLayout = function(self, fn) return origSet(self, WrapLayout(fn)) end
    if il.tableBuilderLayoutFunction then
        il:SetTableBuilderLayout(il.tableBuilderLayoutFunction) -- maquetar ya con la columna
    end

    -- cada vez que llegan resultados, reaplicar el orden
    hooksecurefunc(bf, "UpdateBrowseResults", function()
        statsDirty = true
        ComputeStats() -- encola el calculo de todos los resultados cargados
        if sortActive then SortResults() end
        RefreshCells()
    end)
    -- si el jugador usa una cabecera de la AH, manda el orden del servidor
    hooksecurefunc(bf, "SetSortOrder", function()
        if sortActive then sortActive = false; UpdateArrow() end
    end)
    if GSI_ItemOverlay and GSI_ItemOverlay.ClearCache then
        hooksecurefunc(GSI_ItemOverlay, "ClearCache", ClearCache)
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:RegisterEvent("PLAYER_LEVEL_UP")
pcall(ev.RegisterEvent, ev, "AUCTION_HOUSE_SHOW")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" then
        if installed then ClearCache() end
    else
        Install()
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
    elseif msg == "debug" then
        Install()
        Print("Instalado: " .. tostring(installed))
        Print("AuctionHouseFrame: " .. tostring(_G.AuctionHouseFrame ~= nil))
        Print("BrowseResultsFrame: " .. tostring(browse ~= nil))
        Print("ItemList: " .. tostring(itemList ~= nil))
        Print("Maquetación propia: " .. tostring(itemList and itemList.tableBuilderLayoutFunction ~= nil and wrapped[itemList.tableBuilderLayoutFunction] == true))
        Print("Columna creada: " .. tostring(myCol ~= nil) .. " | cabecera: " .. tostring(myHeader ~= nil))
        Print("Columna Ratio creada: " .. tostring(myRatioCol ~= nil))
        Print("Resultados cargados: " .. tostring(browse and browse.browseResults and #browse.browseResults or "n/d"))
        Print("Cálculos en cola: " .. #queue)
    else
        Print("/kag porcentaje - alterna diferencia numérica / porcentaje")
        Print("/kag debug      - estado del módulo (úsalo con la AH abierta)")
    end
end
