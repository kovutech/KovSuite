-- KovSuite - Desencantar: registro de compras y desencantados, con lo que se ha ganado o perdido en cada objeto.
local _, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local S = KovSuite.Style
local C = S.COLORS
local SOFT = "|cff7a5c40" -- texto secundario sobre pergamino

local DISENCHANT = 13262 -- hechizo Desencantar
local LOOT_WAIT = 10     -- segundos, desde que acaba el hechizo, para que aparezca el botín
local MAX_ENTRIES = 2000 -- desencantados guardados como mucho; se borran los más antiguos

local Log = {}
ns.Log = Log

local function Data()
    local db = ns.db
    db.log = db.log or {}
    db.log.purchases = db.log.purchases or {}   -- { itemID, price, at, expected }, sin desencantar aún
    db.log.disenchants = db.log.disenchants or {} -- ver Record
    return db.log
end

-- ------------------------------------------------------------
-- Compras
-- ------------------------------------------------------------

-- expected: valor medio que el addon calculó al comprar (ya sin comisión)
function Log.AddPurchase(itemID, price, expected)
    table.insert(Data().purchases, { itemID = itemID, price = price, at = time(), expected = expected })
end

-- La compra más antigua de ese objeto que aún no se ha desencantado, y se quita de la lista
local function TakePurchase(itemID)
    local list = Data().purchases
    for i, p in ipairs(list) do
        if p.itemID == itemID then return table.remove(list, i) end
    end
end

-- ------------------------------------------------------------
-- Desencantados
-- ------------------------------------------------------------

-- Precio de un material ahora: el de la última búsqueda o, si no, el de mercado de TSM/Auctionator
-- (convirtiendo la esencia si así vale más)
function ns.MatValue(itemID)
    local p = ns.prices[itemID]
    if p then return p.unit end
    return ns.BestPrice(itemID) or 0
end

-- "convierte 2x Esencia abisal superior en 6x inferior (+80p)", o nil
function ns.ConvertAdvice(itemID, count)
    local target, own, converted = ns.Conversion(itemID)
    if not target then return end
    local greater = ns.ESSENCE_OF[itemID].greater
    if not greater and count < 3 then return end
    local units = greater and count or count - count % 3
    local name = C_Item.GetItemInfo(itemID) or ("objeto " .. itemID)
    local other = C_Item.GetItemInfo(target) or ("objeto " .. target)
    local gain = math.floor((converted - own) * units * (1 - ns.Cut() / 100))
    return ("convierte %dx %s en %dx %s (+%s)"):format(units, name,
        greater and units * 3 or units / 3, other, ns.Money(gain))
end

local function Slots(bag)
    if C_Container and C_Container.GetContainerNumSlots then return C_Container.GetContainerNumSlots(bag) end
    return GetContainerNumSlots and GetContainerNumSlots(bag) or 0
end

-- itemID, enlace y si está bloqueado
local function SlotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then return info.itemID, info.hyperlink, info.isLocked end
        return
    end
    if GetContainerItemInfo then
        local _, _, locked, _, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
        return itemID, link, locked
    end
end

local function Debug(fmt, ...)
    if ns.db.debug then ns.Print("|cff888888[debug] " .. fmt:format(...) .. "|r") end
end
ns.Debug = Debug

local function Disenchantable(itemID)
    return itemID and ns.BANDS[select(6, C_Item.GetItemInfoInstant(itemID))] ~= nil
end

-- Mientras se lanza Desencantar, el juego bloquea el objeto elegido: así se sabe cuál es
local function LockedItem()
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, Slots(bag) do
            local itemID, link, locked = SlotInfo(bag, slot)
            if locked and Disenchantable(itemID) then return itemID, link end
        end
    end
end

-- Cuántos hay de cada objeto desencantable en las bolsas: { [itemID] = { count, link } }
local function BagSnapshot()
    local snap = {}
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, Slots(bag) do
            local itemID, link = SlotInfo(bag, slot)
            if Disenchantable(itemID) then
                local e = snap[itemID] or { count = 0, link = link }
                e.count = e.count + 1
                snap[itemID] = e
            end
        end
    end
    return snap
end

-- Si no se vio bloqueado: el que falta en las bolsas desde que empezó el hechizo
local function MissingItem(before)
    if not before then return end
    local now = BagSnapshot()
    for itemID, e in pairs(before) do
        if (now[itemID] and now[itemID].count or 0) < e.count then return itemID, e.link end
    end
end

local DISENCHANT_NAMES = { Desencantar = true, Disenchant = true }
local function SpellName(spellID)
    if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(spellID) end
    if GetSpellInfo then return (GetSpellInfo(spellID)) end
end
local function IsDisenchant(spellID)
    if spellID == DISENCHANT then return true end
    local name = spellID and SpellName(spellID)
    return name ~= nil and (DISENCHANT_NAMES[name] or name == SpellName(DISENCHANT))
end

local pending -- desencantado en curso: { itemID, link, startAt, doneAt, before, chat, chatAt }
local CHAT_WAIT = 1 -- segundos tras el último mensaje de botín antes de apuntarlo

local function IsMaterial(itemID)
    for _, id in ipairs(ns.MATERIALS) do
        if id == itemID then return true end
    end
    return false
end

-- El botín llega antes o después de que el juego dé el hechizo por terminado, según el caso
local function PendingOpen()
    if not pending then return false end
    return GetTime() <= (pending.doneAt or pending.startAt + 5) + LOOT_WAIT
end

local function ResolveItem()
    if not pending.itemID then pending.itemID, pending.link = LockedItem() end
    if not pending.itemID then pending.itemID, pending.link = MissingItem(pending.before) end
    return pending.itemID
end

-- Coste de lo no comprado desde el panel: el precio medio de compra que guarda TSM (fuente AvgBuy)
local function TSMCost(itemID)
    local cost = ns.TSMValue("AvgBuy", itemID)
    if cost and cost > 0 then return math.floor(cost + 0.5) end
end

-- Lo que se pagó: exacto si se compró desde el panel; si no, el de TSM (también para lo ya guardado)
local function FillCost(e)
    if e.cost then return end
    e.cost = TSMCost(e.itemID)
    e.costSource = e.cost and "tsm" or nil
end

local function CostText(e)
    if not e.cost then return "coste desconocido" end
    return ("pagaste %s%s: %s"):format(ns.Money(e.cost), e.costSource == "tsm" and " (media de TSM)" or "",
        ns.Signed(e.value - e.cost))
end

local function Record(mats)
    if not ResolveItem() then
        Debug("botín de desencantado, pero no sé qué objeto era: no se apunta")
        pending = nil
        return
    end
    local name, _, quality, itemLevel = C_Item.GetItemInfo(pending.itemID)
    local purchase = TakePurchase(pending.itemID)
    local keep = 1 - ns.Cut() / 100
    local value = 0
    for _, m in ipairs(mats) do value = value + m.count * m.unit end
    value = math.floor(value * keep)
    local entry = {
        at = time(), itemID = pending.itemID, link = pending.link, name = name,
        quality = quality, itemLevel = itemLevel, mats = mats, value = value,
        cost = purchase and purchase.price, costSource = purchase and "panel" or nil,
        expected = purchase and purchase.expected,
    }
    FillCost(entry)
    pending = nil
    local list = Data().disenchants
    list[#list + 1] = entry
    while #list > MAX_ENTRIES do table.remove(list, 1) end
    ns.LearnDirty()

    local parts = {}
    for _, m in ipairs(mats) do
        parts[#parts + 1] = m.count .. "x " .. (C_Item.GetItemInfo(m.itemID) or ("objeto " .. m.itemID))
    end
    ns.Print(("desencantado %s: %s = %s (%s)."):format(
        entry.link or name or "objeto", table.concat(parts, ", "), ns.Money(value), CostText(entry)))
    for _, m in ipairs(mats) do
        local advice = ns.ConvertAdvice(m.itemID, m.count)
        if advice then ns.Print("|cff59ccffconsejo: " .. advice .. "|r") end
    end
    Log.last = entry
    if ns.db.openLog then
        ns.ToggleLog(true)
    elseif Log.frame and Log.frame:IsShown() then
        Log.Refresh()
    end
end

local function Mat(itemID, count)
    return { itemID = itemID, count = count, unit = ns.MatValue(itemID) }
end

local function OnLoot(event)
    local n = GetNumLootItems()
    Debug("%s: %d huecos, desencantado pendiente: %s", event, n, PendingOpen() and "sí" or "no")
    if not PendingOpen() then return end
    local mats = {}
    for i = 1, n do
        local link = GetLootSlotLink(i)
        local itemID = link and tonumber(link:match("item:(%d+)"))
        local _, _, count = GetLootSlotInfo(i)
        Debug("  hueco %d: objeto %s x%s", i, tostring(itemID), tostring(count))
        if itemID and count and count > 0 then
            if not IsMaterial(itemID) then return Debug("  no es un material de encantamiento: no es un desencantado") end
            mats[#mats + 1] = Mat(itemID, count)
        end
    end
    if #mats > 0 then Record(mats) end
end

-- "Recibes botín: %sx%d." -> patrón de Lua, con el enlace y la cantidad
local function LootPattern(format)
    if not format then return end
    local pattern = format:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
    pattern = pattern:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. pattern .. "$"
end
local LOOT_MULTIPLE, LOOT_SINGLE = LootPattern(LOOT_ITEM_SELF_MULTIPLE), LootPattern(LOOT_ITEM_SELF)

-- Por si la ventana de botín no da los datos: el mensaje del chat
local function OnLootMessage(msg)
    if not PendingOpen() then return end
    local link, count
    if LOOT_MULTIPLE then link, count = msg:match(LOOT_MULTIPLE) end
    if not link and LOOT_SINGLE then link, count = msg:match(LOOT_SINGLE), 1 end
    local itemID = link and tonumber(link:match("item:(%d+)"))
    Debug("chat de botín: objeto %s x%s", tostring(itemID), tostring(count))
    if not (itemID and IsMaterial(itemID)) then return end
    pending.chat = pending.chat or {}
    pending.chat[#pending.chat + 1] = Mat(itemID, tonumber(count) or 1)
    pending.chatAt = GetTime()
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "ITEM_LOCK_CHANGED", "LOOT_READY", "LOOT_OPENED", "CHAT_MSG_LOOT" }) do
    events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event == "LOOT_READY" or event == "LOOT_OPENED" then return OnLoot(event) end
    if event == "CHAT_MSG_LOOT" then return OnLootMessage(unit) end
    if event == "ITEM_LOCK_CHANGED" then
        -- por si al empezar el hechizo el objeto aún no salía bloqueado
        if pending and not pending.itemID then pending.itemID, pending.link = LockedItem() end
        return
    end
    if unit ~= "player" then return end
    if ns.db.debug then Debug("%s hechizo %s (%s)", event, tostring(spellID), tostring(spellID and SpellName(spellID))) end
    if not IsDisenchant(spellID) then return end
    if event == "UNIT_SPELLCAST_START" then
        local itemID, link = LockedItem()
        pending = { itemID = itemID, link = link, startAt = GetTime(), before = BagSnapshot() }
        Debug("desencantando: %s", tostring(link or itemID or "aún no sé qué objeto"))
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if not pending then pending = { startAt = GetTime() } end
        if not pending.itemID then pending.itemID, pending.link = LockedItem() end
        pending.doneAt = GetTime()
    else
        pending = nil -- fallado o interrumpido
    end
end)

-- Lo leído del chat se apunta cuando dejan de llegar mensajes
events:SetScript("OnUpdate", function()
    if pending and pending.chatAt and GetTime() > pending.chatAt + CHAT_WAIT then Record(pending.chat) end
end)

-- ------------------------------------------------------------
-- Aprender de los desencantados reales
-- ------------------------------------------------------------
-- Con LEARN_MIN desencantados reales de un tramo, su media deja de suponerse con la tabla y pasa a ser
-- la tuya: cuánto sale de cada material por desencantado, de media.

local LEARN_MIN = 20
ns.LEARN_MIN = LEARN_MIN
local learned, dirty = {}, true -- [tramo] = { n = desencantados, qty = { [material] = total salido } }

function ns.LearnDirty() dirty = true end

local function Rebuild()
    wipe(learned)
    for _, e in ipairs(Data().disenchants) do
        local classID = e.quality and e.itemLevel and select(6, C_Item.GetItemInfoInstant(e.itemID))
        local band = classID and ns.FindBand(classID, e.quality, e.itemLevel)
        if band then
            local l = learned[band] or { n = 0, qty = {} }
            l.n = l.n + 1
            for _, m in ipairs(e.mats) do l.qty[m.itemID] = (l.qty[m.itemID] or 0) + m.count end
            learned[band] = l
        end
    end
    dirty = false
end

-- Cuántos desencantados reales hay de ese tramo
function ns.LearnedCount(band)
    if dirty then Rebuild() end
    return learned[band] and learned[band].n or 0
end

-- Los datos reales del tramo, solo si ya son suficientes
function ns.Learned(band)
    if dirty then Rebuild() end
    local l = learned[band]
    if l and l.n >= LEARN_MIN then return l end
end

local loaded = CreateFrame("Frame")
loaded:RegisterEvent("ADDON_LOADED")
loaded:SetScript("OnEvent", function() dirty = true end)

-- ------------------------------------------------------------
-- Estadísticas
-- ------------------------------------------------------------

-- Totales y una fila por objeto, de más ganancia a menos
function Log.Stats()
    local total = { count = 0, cost = 0, value = 0, known = 0, fromTSM = 0, unknownValue = 0, luck = 0, luckCount = 0 }
    local byItem, rows = {}, {}
    for _, e in ipairs(Data().disenchants) do
        total.count = total.count + 1
        local row = byItem[e.itemID]
        if not row then
            row = { itemID = e.itemID, name = e.name, link = e.link, quality = e.quality,
                count = 0, cost = 0, value = 0, knownValue = 0, known = 0, fromTSM = 0, entries = {} }
            byItem[e.itemID] = row
            rows[#rows + 1] = row
        end
        row.count = row.count + 1
        row.entries[#row.entries + 1] = e
        FillCost(e)
        row.value = row.value + e.value
        if e.cost then
            total.known, total.cost, total.value = total.known + 1, total.cost + e.cost, total.value + e.value
            row.known, row.cost, row.knownValue = row.known + 1, row.cost + e.cost, row.knownValue + e.value
            if e.costSource == "tsm" then total.fromTSM, row.fromTSM = total.fromTSM + 1, row.fromTSM + 1 end
        else
            total.unknownValue = total.unknownValue + e.value
        end
        if e.expected then total.luck, total.luckCount = total.luck + e.value - e.expected, total.luckCount + 1 end
    end
    -- Las filas sin ningún coste conocido, al final
    local function Profit(r) return r.known > 0 and r.knownValue - r.cost or -math.huge end
    table.sort(rows, function(a, b)
        if Profit(a) ~= Profit(b) then return Profit(a) > Profit(b) end
        return a.itemID < b.itemID
    end)
    return total, rows
end

-- ------------------------------------------------------------
-- Ventana
-- ------------------------------------------------------------

local WIDTH, HEIGHT, ROWS, ROW_H = 540, 504, 10, 20
local INNER, GAIN_INK = WIDTH - 24, { 0.12, 0.36, 0.16 }
local offset = 0
local confirmClear = 0
local QUALITY_INK = { [2] = { 0.12, 0.42, 0.10 }, [3] = { 0.08, 0.32, 0.62 }, [4] = { 0.47, 0.20, 0.66 } }

local function Text(parent, font, justify, width, color)
    local fs = S.Text(parent, font, width, color)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local function ShowRowTooltip(row)
    local r = row.data
    if not r then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(r.link or r.name or ("objeto " .. r.itemID))
    for i = #r.entries, math.max(1, #r.entries - 9), -1 do
        local e = r.entries[i]
        local parts = {}
        for _, m in ipairs(e.mats) do
            parts[#parts + 1] = m.count .. "x " .. (C_Item.GetItemInfo(m.itemID) or ("objeto " .. m.itemID))
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine(date("%d/%m %H:%M", e.at), table.concat(parts, ", "), .6, .6, .6, 1, 1, 1)
        GameTooltip:AddDoubleLine("     Valor " .. ns.Money(e.value),
            CostText(e),
            1, 1, 1, 1, 1, 1)
        if e.expected then
            GameTooltip:AddLine(("     La media esperada era %s: suerte %s"):format(
                ns.Money(e.expected), ns.Signed(e.value - e.expected)), .6, .6, .6)
        end
    end
    if #r.entries > 10 then GameTooltip:AddLine(("… y %d más antiguos"):format(#r.entries - 10), .6, .6, .6) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("El valor es el de los materiales al desencantar, menos la comisión de la subasta.", .6, .6, .6, true)
    local last = r.entries[#r.entries]
    local classID = last.quality and last.itemLevel and select(6, C_Item.GetItemInfoInstant(r.itemID))
    local band = classID and ns.FindBand(classID, last.quality, last.itemLevel)
    if band then
        local n = ns.LearnedCount(band)
        GameTooltip:AddLine(n >= LEARN_MIN
            and ("Su tramo ya usa tu media real (%d desencantados)."):format(n)
            or ("Su tramo: %d de %d desencantados reales para usar tu media en vez de la tabla."):format(n, LEARN_MIN),
            .6, .6, .6, true)
    end
    if r.fromTSM > 0 then
        GameTooltip:AddLine("~ El coste de lo no comprado desde el panel es tu precio medio de compra según TSM.", .6, .6, .6, true)
    end
    if r.known > 0 and r.known < r.count then
        GameTooltip:AddLine("La ganancia solo cuenta los desencantados con coste conocido.", .6, .6, .6, true)
    end
    GameTooltip:Show()
end

function Log.Refresh()
    local f = Log.frame
    if not f then return end
    local total, rows = Log.Stats()
    offset = math.max(0, math.min(offset, #rows - ROWS))

    local last = Log.last
    if last then
        local parts = {}
        for _, m in ipairs(last.mats) do
            parts[#parts + 1] = m.count .. "x " .. (C_Item.GetItemInfo(m.itemID) or ("objeto " .. m.itemID))
        end
        local text = "Salió " .. table.concat(parts, ", ") .. "."
        for _, m in ipairs(last.mats) do
            local advice = ns.ConvertAdvice(m.itemID, m.count)
            if advice then text = text .. " Consejo: " .. advice end
        end
        f.LastName:SetText("Último: " .. (last.name or ("objeto " .. last.itemID)))
        f.LastText:SetText(text)
        if last.cost then
            local gain = last.value - last.cost
            f.LastGain:SetText((gain >= 0 and "+" or "") .. ns.Signed(gain, ns.LOSS_INK))
            f.LastPaid:SetText(("Pagaste %s%s"):format(last.costSource == "tsm" and "~" or "", ns.Money(last.cost)))
        else
            f.LastGain:SetText(ns.Money(last.value))
            f.LastPaid:SetText("Coste desconocido")
        end
    else
        f.LastName:SetText("Último")
        f.LastText:SetText("Aquí saldrá lo próximo que desencantes.")
        f.LastGain:SetText("")
        f.LastPaid:SetText("")
    end

    -- Arriba solo cuenta lo de coste conocido: sin él no se sabe si se gana
    local gain = total.value - total.cost
    f.GainLabel:SetText(gain >= 0 and "Has ganado" or "Has perdido")
    f.Gain:SetText((gain >= 0 and "|cffa9f08a" or "|cffff7a66") .. ns.Money(math.abs(gain)) .. "|r")
    f.Totals:SetText(("%d desencantados · pagado %s · valor %s"):format(total.count, ns.Money(total.cost), ns.Money(total.value)))

    local lines = {}
    if total.known > 0 then
        lines[1] = ("Con coste conocido: %d%s."):format(total.known,
            total.fromTSM > 0 and (" (%d con la media de TSM)"):format(total.fromTSM) or "")
    end
    if total.count > total.known then
        lines[#lines + 1] = ("Sin coste conocido (%d): valor %s, no se cuenta arriba."):format(
            total.count - total.known, ns.Money(total.unknownValue))
    end
    if total.luckCount > 0 then
        lines[#lines + 1] = ("Suerte frente a la media esperada (%d): %s."):format(total.luckCount, ns.Signed(total.luck))
    end
    local waiting = #Data().purchases
    if waiting > 0 then lines[#lines + 1] = ("Comprados sin desencantar todavía: %d."):format(waiting) end
    f.Summary:SetText(table.concat(lines, "  "))

    for i = 1, ROWS do
        local row, r = f.rows[i], rows[offset + i]
        row.data = r
        row:SetShown(r ~= nil)
        row.Last:SetShown(r ~= nil and last ~= nil and r.itemID == last.itemID)
        if r then
            local ink = QUALITY_INK[r.quality] or C.ink -- los colores del juego no se leen sobre pergamino
            row.Name:SetText(r.name or ("objeto " .. r.itemID))
            row.Name:SetTextColor(ink[1], ink[2], ink[3])
            row.Count:SetText(tostring(r.count))
            local approx = r.fromTSM > 0 and SOFT .. "~|r " or ""
            row.Cost:SetText(r.known > 0 and (approx .. ns.Money(r.cost)) or SOFT .. "?|r")
            row.Value:SetText(ns.Money(r.value))
            row.Profit:SetText(r.known > 0 and (approx .. ns.Signed(r.knownValue - r.cost, ns.LOSS_INK)) or SOFT .. "?|r")
        end
    end
    f.Empty:SetShown(#rows == 0)
    f.Clear:SetText(GetTime() < confirmClear and "¿Seguro?" or "Borrar registro")
end

local function CreateWindow()
    local f = CreateFrame("Frame", "KovSuiteDisenchantLog", UIParent, "BackdropTemplate")
    Log.frame = f
    f:Hide() -- se crea visible; ToggleLog decide
    f:SetSize(WIDTH, HEIGHT)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "KovSuiteDisenchantLog") -- Escape la cierra
    S.Wood(f)
    local strip = S.Block(f, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    strip:SetPoint("TOPLEFT", 4, -4)
    strip:SetPoint("TOPRIGHT", -4, -4)
    strip:SetHeight(24)
    local title = Text(f, "GameFontNormal")
    title:SetPoint("LEFT", strip, 8, 0)
    title:SetText("KovSuite Desencantar: registro")
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetSize(26, 26)
    close:SetPoint("TOPRIGHT", -3, -3)

    -- Cabecera: lo ganado en total. Ilustración: ID de una pantalla de carga de Forever
    local head = S.Head(f, 28, 82, 7963775)
    f.GainLabel = Text(head, "GameFontHighlight", "LEFT", 300)
    f.GainLabel:SetPoint("TOPLEFT", 10, -10)
    f.Gain = Text(head, "GameFontNormalHuge", "LEFT", 330)
    f.Gain:SetPoint("TOPLEFT", 10, -28)
    f.Totals = Text(head, "GameFontHighlightSmall", "LEFT", 420)
    f.Totals:SetPoint("TOPLEFT", 10, -60)

    -- El último desencantado
    local card = CreateFrame("Frame", nil, f)
    card:SetSize(INNER, 64)
    card:SetPoint("TOPLEFT", 12, -118)
    ns.Parchment(card)
    f.LastName = Text(card, "GameFontNormal", "LEFT", 340, C.ink)
    f.LastName:SetPoint("TOPLEFT", 10, -8)
    f.LastText = Text(card, "GameFontNormalSmall", "LEFT", 350, C.inkSoft)
    f.LastText:SetWordWrap(true)
    f.LastText:SetPoint("TOPLEFT", 10, -27)
    f.LastGain = Text(card, "GameFontNormalLarge", "RIGHT", 130, GAIN_INK)
    f.LastGain:SetPoint("TOPRIGHT", -10, -9)
    f.LastPaid = Text(card, "GameFontNormalSmall", "RIGHT", 130, C.inkSoft)
    f.LastPaid:SetPoint("TOPRIGHT", -10, -33)

    f.Summary = Text(f, "GameFontHighlightSmall", "LEFT", INNER)
    f.Summary:SetWordWrap(true)
    f.Summary:SetSpacing(2)
    f.Summary:SetPoint("TOPLEFT", 12, -190)

    local list = CreateFrame("Frame", nil, f)
    list:SetSize(INNER, 22 + ROWS * ROW_H)
    list:SetPoint("TOPLEFT", 12, -236)
    ns.Parchment(list)
    local top = S.Block(list, "BORDER", 0.42, 0.29, 0.12, 0.28)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    top:SetHeight(21)
    -- { título, x, alineación, ancho }: valen para los títulos y para las filas
    local columns = { Name = { "Objeto", 10, "LEFT", 196 }, Count = { "Veces", 210, "RIGHT", 46 },
        Cost = { "Pagado", 262, "RIGHT", 78 }, Value = { "Valor", 344, "RIGHT", 78 }, Profit = { "Ganancia", 426, "RIGHT", 80 } }
    for _, c in pairs(columns) do
        local fs = Text(list, "GameFontNormalSmall", c[3], c[4], C.ink)
        fs:SetPoint("TOPLEFT", c[2], -5)
        fs:SetText(c[1])
    end
    f.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetSize(INNER, ROW_H)
        row:SetPoint("TOPLEFT", 0, -22 - (i - 1) * ROW_H)
        ns.Stripe(row, i)
        row.Last = S.Block(row, "BORDER", 0.89, 0.70, 0.26, 0.55)
        row.Last:SetAllPoints()
        for key, c in pairs(columns) do
            row[key] = Text(row, "GameFontNormalSmall", c[3], c[4], key == "Profit" and GAIN_INK or C.ink)
            row[key]:SetPoint("LEFT", c[2], 0)
        end
        row:SetScript("OnEnter", ShowRowTooltip)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.rows[i] = row
    end
    f.Empty = Text(list, "GameFontNormal", "CENTER", INNER - 40, C.inkSoft)
    f.Empty:SetWordWrap(true)
    f.Empty:SetPoint("TOP", 0, -70)
    f.Empty:SetText("Aún no hay desencantados. Desencanta un objeto y aparecerá aquí.")

    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        Log.Refresh()
    end)

    f.Clear = ns.FlatButton(f, 130, 24, C.brown)
    f.Clear:SetPoint("BOTTOMRIGHT", -12, 11)
    f.OpenLog = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    f.OpenLog:SetSize(24, 24)
    f.OpenLog:SetPoint("BOTTOMLEFT", 10, 11)
    f.OpenLog:SetChecked(ns.db.openLog)
    f.OpenLog:SetScript("OnClick", function(self) ns.db.openLog = self:GetChecked() and true or false end)
    local label = Text(f, "GameFontHighlightSmall")
    label:SetPoint("LEFT", f.OpenLog, "RIGHT", 0, 0)
    label:SetText("Abrir al desencantar")
    f.Clear:SetScript("OnClick", function()
        if GetTime() < confirmClear then
            confirmClear = 0
            local log = Data()
            wipe(log.disenchants)
            wipe(log.purchases)
            ns.LearnDirty()
            ns.Print("registro borrado.")
        else
            confirmClear = GetTime() + 4 -- segundo clic antes de 4 s para confirmar
        end
        Log.Refresh()
    end)
    f:SetScript("OnUpdate", function()
        if confirmClear > 0 and GetTime() >= confirmClear then
            confirmClear = 0
            Log.Refresh()
        end
    end)
end

function ns.ToggleLog(show)
    if not Log.frame then CreateWindow() end
    if show == nil then show = not Log.frame:IsShown() end
    if show then
        offset = 0
        if Log.last then
            local _, rows = Log.Stats()
            for i, r in ipairs(rows) do
                if r.itemID == Log.last.itemID then
                    if i > ROWS then offset = i - ROWS end
                    break
                end
            end
        end
        Log.frame:Show()
        Log.Refresh()
    else
        Log.frame:Hide()
    end
end
