-- KovSuite - Equip Sets: traslado de conjuntos entre el banco y las bolsas
-- Ventana junto al banco con una tarjeta por conjunto del gestor de equipo:
--   "Sacar"   mueve sus piezas del banco a las bolsas
--   "Guardar" mueve sus piezas de las bolsas al banco
-- Antes de mover nada se cuentan los huecos libres del destino; si no caben todas
-- las piezas se avisa y no se mueve ninguna. Las piezas equipadas no se tocan.

local _, ns = ...
local DB, PREFIX = ns.DB, ns.PREFIX

local CS = C_EquipmentSet
local CC = C_Container or {}
local GetNumSlots  = CC.GetContainerNumSlots
local GetNumFree   = CC.GetContainerNumFreeSlots
local GetSlotInfo  = CC.GetContainerItemInfo
local GetSlotID    = CC.GetContainerItemID
local GetSetInfo   = CC.GetContainerItemEquipmentSetInfo
local PickupSlot   = CC.PickupContainerItem

local STEP_SECONDS   = 0.1 -- cada cuánto se intenta mover
local MOVES_PER_STEP = 3   -- piezas por intento (el servidor bloquea cada pieza hasta confirmarla)
local STALL_SECONDS  = 5   -- sin avanzar este tiempo, se abandona

local UpdateWindow -- definida más abajo
local notice       -- último aviso, para el pie de la ventana: { text, bad }

local function Print(msg) print(PREFIX .. " " .. msg) end

local function Warn(msg)
    notice = { text = msg, bad = true }
    if UpdateWindow then UpdateWindow() end
    Print("|cffff4040" .. msg .. "|r")
    if UIErrorsFrame then UIErrorsFrame:AddMessage(msg, 1, 0.25, 0.25) end
end

local function HasCursorItem()
    return CursorHasItem and CursorHasItem() or false
end

---------------------------------------------------------------------
-- Contenedores
---------------------------------------------------------------------
-- Bolsas que pueden llevar equipo: mochila y las 4 bolsas (no la de componentes)
local function BagContainers()
    local last = (Enum and Enum.BagIndex and Enum.BagIndex.Bag_4) or NUM_BAG_SLOTS or 4
    local t = {}
    for b = 0, last do t[#t + 1] = b end
    return t
end

-- Banco del personaje: pestañas compradas o, en el banco clásico, el banco y sus bolsas
local function BankContainers()
    local t = {}
    if C_Bank and C_Bank.FetchPurchasedBankTabIDs and Enum and Enum.BankType then
        local ok, ids = pcall(C_Bank.FetchPurchasedBankTabIDs, Enum.BankType.Character)
        if ok and type(ids) == "table" and #ids > 0 then
            for _, id in ipairs(ids) do t[#t + 1] = id end
            return t
        end
    end
    t[1] = (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or BANK_CONTAINER or -1
    local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
    for b = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do t[#t + 1] = b end
    return t
end

local function NumSlots(bag)
    local ok, n = pcall(GetNumSlots, bag)
    return ok and n or 0
end

-- Solo valen los contenedores de uso general (las bolsas de profesión no admiten equipo)
local function IsGeneral(bag)
    if not GetNumFree then return true end
    local ok, _, family = pcall(GetNumFree, bag)
    return not ok or (family or 0) == 0
end

local function SlotInfo(bag, slot)
    local ok, info = pcall(GetSlotInfo, bag, slot)
    return ok and type(info) == "table" and info or nil
end

local function IsEmpty(bag, slot)
    return SlotInfo(bag, slot) == nil
end

-- Huecos vacíos de uso general en esos contenedores (sin contar los reservados)
local function FreeSlots(containers, reserved)
    local list = {}
    for _, bag in ipairs(containers) do
        local n = NumSlots(bag)
        if n > 0 and IsGeneral(bag) then
            for slot = 1, n do
                if IsEmpty(bag, slot) and not (reserved and reserved[bag .. ":" .. slot]) then
                    list[#list + 1] = { bag = bag, slot = slot }
                end
            end
        end
    end
    return list
end

local function NextFree(containers, reserved)
    for _, bag in ipairs(containers) do
        local n = NumSlots(bag)
        if n > 0 and IsGeneral(bag) then
            for slot = 1, n do
                if IsEmpty(bag, slot) and not reserved[bag .. ":" .. slot] then
                    return bag, slot
                end
            end
        end
    end
end

---------------------------------------------------------------------
-- Qué piezas de cada conjunto hay en las bolsas y en el banco
---------------------------------------------------------------------
-- Devuelve una lista de conjuntos: { id, name, icon, bags = {piezas}, bank = {piezas} }
-- pieza = { bag, slot, itemID }
local function Scan()
    local result, byID, nameToID = {}, {}, {}
    if not (CS and CS.GetEquipmentSetIDs and CS.GetEquipmentSetInfo) then return result end

    for _, id in ipairs(CS.GetEquipmentSetIDs() or {}) do
        local name, icon = CS.GetEquipmentSetInfo(id)
        if name then
            -- quota[itemID] = piezas del conjunto con ese objeto que no llevo puestas
            local e = { id = id, name = name, icon = icon, bags = {}, bank = {}, quota = {} }
            for invSlot, itemID in pairs((ns.SetItems(id))) do
                if GetInventoryItemID("player", invSlot) ~= itemID then
                    e.quota[itemID] = (e.quota[itemID] or 0) + 1
                end
            end
            result[#result + 1] = e
            byID[id], nameToID[name] = e, id
        end
    end

    -- 1) El juego dice exactamente a qué conjuntos pertenece cada pieza
    local unknown = {}
    local function ScanPlace(containers, where)
        for _, bag in ipairs(containers) do
            for slot = 1, NumSlots(bag) do
                local info = SlotInfo(bag, slot)
                local itemID = info and (info.itemID or (GetSlotID and GetSlotID(bag, slot)))
                if itemID then
                    local found = false
                    if GetSetInfo then
                        local ok, inSet, setList = pcall(GetSetInfo, bag, slot)
                        if ok and inSet and type(setList) == "string" then
                            for n in setList:gmatch("[^,]+") do
                                local e = byID[nameToID[n:match("^%s*(.-)%s*$")]]
                                if e then
                                    e[where][#e[where] + 1] = { bag = bag, slot = slot, itemID = itemID }
                                    e.quota[itemID] = (e.quota[itemID] or 0) - 1
                                    found = true
                                end
                            end
                        end
                    end
                    if not found then
                        unknown[#unknown + 1] = { bag = bag, slot = slot, itemID = itemID, where = where }
                    end
                end
            end
        end
    end
    ScanPlace(BagContainers(), "bags")
    ScanPlace(BankContainers(), "bank")

    -- 2) Respaldo por ID de objeto (el banco por pestañas no siempre informa),
    --    sin pasar del número de piezas del conjunto que faltan por encontrar
    for _, it in ipairs(unknown) do
        for _, e in ipairs(result) do
            if (e.quota[it.itemID] or 0) > 0 then
                e.quota[it.itemID] = e.quota[it.itemID] - 1
                e[it.where][#e[it.where] + 1] = { bag = it.bag, slot = it.slot, itemID = it.itemID }
            end
        end
    end
    return result
end

---------------------------------------------------------------------
-- Traslado
---------------------------------------------------------------------
local bankOpen = false
local job, ticker

local DIR = {
    out = { verb = "Sacar",   from = "bank", toName = "las bolsas", targets = BagContainers,  done = "a las bolsas" },
    ["in"] = { verb = "Guardar", from = "bags", toName = "el banco",   targets = BankContainers, done = "al banco" },
}

local function Finish(err)
    if ticker then ticker:Cancel(); ticker = nil end
    local j = job
    job = nil
    if not j then return end
    if err then
        Warn(("Traslado de «%s» interrumpido (%s): %d de %d piezas."):format(j.name, err, j.done, j.total))
    else
        local msg = ("«%s»: %d piezas trasladadas %s."):format(j.name, j.done, DIR[j.dir].done)
        notice = { text = msg }
        Print(msg)
    end
    C_Timer.After(0.3, function() if UpdateWindow then UpdateWindow() end end)
end

local function Step()
    if not job then return end
    if not bankOpen then Finish("se ha cerrado el banco") return end
    if HasCursorItem() then return end -- el jugador lleva algo en el cursor: esperar

    local moved, i = 0, 1
    while i <= #job.items and moved < MOVES_PER_STEP do
        local it = job.items[i]
        local info = SlotInfo(it.bag, it.slot)
        if not info or (info.itemID and info.itemID ~= it.itemID) then
            table.remove(job.items, i) -- la pieza ya no está ahí: se descarta
            job.total = job.total - 1
        elseif info.isLocked then
            i = i + 1                  -- aún pendiente de confirmar por el servidor
        else
            local bag, slot = NextFree(job.targets, job.reserved)
            if not bag then Finish("no queda sitio") return end
            PickupSlot(it.bag, it.slot)
            if HasCursorItem() then
                PickupSlot(bag, slot)
                job.reserved[bag .. ":" .. slot] = true
            end
            if HasCursorItem() then
                ClearCursor() -- no se pudo soltar: devolverla a su sitio
                Finish("el juego no aceptó el movimiento")
                return
            end
            table.remove(job.items, i)
            job.done, moved, job.last = job.done + 1, moved + 1, GetTime()
        end
    end

    if #job.items == 0 then
        Finish()
    elseif GetTime() - job.last > STALL_SECONDS then
        Finish("hay piezas bloqueadas")
    elseif UpdateWindow then
        UpdateWindow()
    end
end

local function StartMove(set, dirKey)
    local d = DIR[dirKey]
    if job then Warn("Ya hay un traslado en marcha.") return end
    if not bankOpen then Warn("Abre el banco para trasladar conjuntos.") return end
    if not (PickupSlot and GetSlotInfo and GetNumSlots) then Warn("Este cliente no permite mover objetos.") return end
    if HasCursorItem() then Warn("Suelta primero el objeto que llevas en el cursor.") return end

    -- se vuelve a leer todo justo antes de mover
    local fresh
    for _, e in ipairs(Scan()) do if e.id == set.id then fresh = e break end end
    local items = fresh and fresh[d.from] or {}
    if #items == 0 then UpdateWindow() return end

    local targets = d.targets()
    local free = #FreeSlots(targets)
    if free < #items then
        Warn(("No hay sitio para «%s»: hacen falta %d huecos libres en %s y hay %d."):format(
            set.name, #items, d.toName, free))
        return
    end

    local copy = {}
    for k, v in ipairs(items) do copy[k] = v end
    job = { name = set.name, dir = dirKey, items = copy, targets = targets, reserved = {},
            done = 0, total = #copy, last = GetTime() }
    ticker = C_Timer.NewTicker(STEP_SECONDS, Step)
    Step()
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
-- Aspecto común de la suite (KovSuite_Core/Style.lua)
local S = KovSuite.Style
local C = S.COLORS
local WIDTH, PAD, HEAD_TOP, HEAD_H, FOOT_H = 556, 10, 32, 126, 50
local CARD_H, CARD_GAP, MAX_CARDS = 64, 7, 6 -- con más conjuntos, la lista se desplaza
local LIST_TOP = HEAD_TOP + HEAD_H + 10
local SCROLLBAR_W, BUTTONS_W = 24, 186
-- Sala enana de piedra: pantalla de carga de The Hall of Thanes, por ID de archivo del juego.
-- La imagen trae bandas vacías arriba y abajo, que se recortan.
local HEAD_ART, ART_W, ART_TOP, ART_BOTTOM = 7963781, 330, 0.165, 0.835
-- Color de cada pieza según dónde esté
local PLACE = {
    { key = "bank",    color = { 0.12, 0.36, 0.53 }, one = "en el banco", many = "en el banco" },
    { key = "bags",    color = { 0.79, 0.52, 0.07 }, one = "en bolsas",   many = "en bolsas" },
    { key = "worn",    color = { 0.18, 0.42, 0.23 }, one = "puesta",      many = "puestas" },
    { key = "missing", color = { 0.45, 0.40, 0.34 }, one = "no está",     many = "no están" },
}
local OFF_FILL, OFF_INK, WHITE_INK = { 0.87, 0.79, 0.60 }, { 0.42, 0.32, 0.21 }, { 1, 1, 1 }
local win, rows = nil, {}

local function SavePos()
    local db = ns.Module.db
    if not (db and win) then return end
    local point, _, relPoint, x, y = win:GetPoint(1)
    db.moverPos = { point, relPoint, x, y }
end

-- Marcos que pueden ser "el banco" (el de Blizzard o el de Baganator)
local BANK_FRAMES = { "BankFrame", "Baganator_SingleViewBankViewFrameblizzard",
                      "Baganator_SingleViewBankViewFrame", "Baganator_CategoryViewBankViewFrameblizzard" }

local function Place()
    win:ClearAllPoints()
    local pos = DB().moverPos
    if type(pos) == "table" and pos[1] then
        win:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
        return
    end
    for _, n in ipairs(BANK_FRAMES) do
        local f = _G[n]
        if f and f.IsVisible and f:IsVisible() then
            -- a la derecha del banco; si no cabe y a la izquierda sí, a la izquierda
            local left, right = f:GetLeft(), f:GetRight()
            local scale = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
            if left and right and right * scale + 4 + WIDTH > UIParent:GetWidth()
                and left * scale - 4 - WIDTH >= 0 then
                win:SetPoint("TOPRIGHT", f, "TOPLEFT", -4, 0)
            else
                win:SetPoint("TOPLEFT", f, "TOPRIGHT", 4, 0)
            end
            return
        end
    end
    win:SetPoint("LEFT", UIParent, "CENTER", 120, 80)
end

-- Piezas del conjunto que llevo puestas (en cualquier ranura) y las que no aparecen en ningún sitio
local function CountPieces(set)
    local want, total, worn = {}, 0, 0
    for _, itemID in pairs((ns.SetItems(set.id))) do
        want[itemID] = (want[itemID] or 0) + 1
        total = total + 1
    end
    for invSlot = 1, 19 do
        local itemID = GetInventoryItemID("player", invSlot)
        if itemID and (want[itemID] or 0) > 0 then
            want[itemID] = want[itemID] - 1
            worn = worn + 1
        end
    end
    local bank, bags = #set.bank, #set.bags
    return { bank = bank, bags = bags, worn = worn, missing = math.max(0, total - worn - bank - bags) }
end

-- Etiqueta de estado: texto y color. current: es el conjunto que llevo ahora
local function Tag(n, freeBags, current)
    local lack = n.bank - freeBags
    if lack > 0 then
        return lack == 1 and "Falta 1 hueco" or ("Faltan %d huecos"):format(lack), C.red
    elseif n.bank > 0 then
        if n.bags + n.worn + n.missing == 0 then return "En el banco", C.blue end
        return "Repartido", C.amber
    elseif n.missing > 0 then
        return "Incompleto", C.red
    elseif n.bags > 0 then
        return "Listo para usar", C.green
    elseif n.worn > 0 then
        -- otro conjunto con las mismas piezas que el actual
        if not current then return "Mismas piezas puestas", OFF_INK end
        return "Lo llevas puesto", C.green
    end
    return "Vacío", OFF_INK
end

local function ButtonTooltip(btn)
    local row = btn:GetParent()
    local set, d = row.set, DIR[btn.dir]
    if not set then return end
    local n = #set[d.from]
    GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
    GameTooltip:SetText(d.verb .. " «" .. set.name .. "»")
    if n == 0 then
        GameTooltip:AddLine(btn.dir == "out" and "No hay piezas de este conjunto en el banco."
            or "No hay piezas de este conjunto en las bolsas.", 1, 1, 1, true)
        local worn = CountPieces(set).worn
        if worn > 0 then GameTooltip:AddLine(("Llevas puestas %d."):format(worn), 0.6, 1, 0.6) end
    else
        GameTooltip:AddLine(("Mueve %d piezas %s."):format(n, d.done), 1, 1, 1, true)
        GameTooltip:AddLine(("Huecos libres en %s: %d"):format(d.toName, btn.free or 0),
            (btn.free or 0) >= n and 0.3 or 1, (btn.free or 0) >= n and 1 or 0.3, 0.3)
    end
    GameTooltip:AddLine("Las piezas equipadas no se mueven.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

local function MakeButton(row, dirKey, width)
    local b = S.FlatButton(row, width, 28)
    b.dir = dirKey
    -- para que el tooltip salga también con el botón apagado
    if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
    b:SetScript("OnClick", function(self) if self:GetParent().set then StartMove(self:GetParent().set, self.dir) end end)
    b:SetScript("OnEnter", ButtonTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Frame", nil, win.List)
    r:SetHeight(CARD_H)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * (CARD_H + CARD_GAP))
    S.Block(r, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3]):SetAllPoints()
    r.IconBack = S.Block(r, "BORDER", C.iconBack[1], C.iconBack[2], C.iconBack[3])
    r.IconBack:SetSize(44, 44)
    r.IconBack:SetPoint("LEFT", 9, 0)
    r.Icon = r:CreateTexture(nil, "ARTWORK")
    r.Icon:SetSize(40, 40)
    r.Icon:SetPoint("CENTER", r.IconBack)
    r.Guardar = MakeButton(r, "in", 90)
    r.Guardar:SetPoint("RIGHT", -8, 0)
    r.Sacar = MakeButton(r, "out", 80)
    r.Sacar:SetPoint("RIGHT", r.Guardar, "LEFT", -6, 0)
    r.Name = S.Text(r, "GameFontNormal", nil, C.ink, 1)
    r.Name:SetPoint("TOPLEFT", 62, -9)
    r.TagBack = S.Block(r, "BORDER", 1, 1, 1)
    r.TagBack:SetPoint("LEFT", r.Name, "RIGHT", 7, 0)
    r.Tag = S.Text(r, "GameFontHighlightSmall")
    r.Tag:SetPoint("LEFT", r.TagBack, "LEFT", 6, 0)
    r.Bar = S.Bar(r, 100, 9)
    r.Bar:SetPoint("TOPLEFT", 62, -29)
    r.Places = S.Text(r, "GameFontHighlightSmall", nil, C.inkSoft, 1)
    r.Places:SetPoint("TOPLEFT", 62, -43)
    rows[i] = r
    return r
end

local function SetupButton(b, n, free, busy)
    b.free = free
    b:SetEnabled(n > 0 and not busy)
    local text = n > 0 and (DIR[b.dir].verb .. " " .. n) or DIR[b.dir].verb
    if n == 0 or busy then b:SetLook(text, OFF_FILL, OFF_INK)
    elseif free < n then b:SetLook(text, C.red, WHITE_INK) -- no cabe: se avisará al pulsar
    else b:SetLook(text, b.dir == "out" and C.blue or C.brown, WHITE_INK) end
end

-- Cuadrito de color para el texto que explica la barra
local function Square(c)
    return ("|T%s:9:9:0:0:8:8:0:8:0:8:%d:%d:%d|t "):format(S.WHITE, c[1] * 255, c[2] * 255, c[3] * 255)
end

local function FillRow(r, set, width, freeBags, freeBank, busy, current)
    local n = CountPieces(set)
    local inner = width - 62 - BUTTONS_W - 8
    r.set = set
    r:SetWidth(width)
    r.Icon:SetTexture(set.icon or "Interface\\Icons\\INV_Misc_QuestionMark")

    local text, color = Tag(n, freeBags, current)
    r.Tag:SetText(text)
    r.TagBack:SetVertexColor(color[1], color[2], color[3], 1)
    local tagWidth = r.Tag:GetStringWidth() + 12
    r.TagBack:SetSize(tagWidth, 16)
    r.Name:SetWidth(0) -- primero su ancho natural, luego el que deje la etiqueta
    r.Name:SetText(set.name)
    r.Name:SetWidth(math.min(r.Name:GetStringWidth() + 1, inner - tagWidth - 7))

    local colors, places = {}, {}
    for _, p in ipairs(PLACE) do
        local count = n[p.key]
        for _ = 1, count do colors[#colors + 1] = p.color end
        if count > 0 then
            places[#places + 1] = Square(p.color) .. count .. " " .. (count == 1 and p.one or p.many)
        end
    end
    r.Bar:SetWidth(inner)
    r.Bar.width = inner
    r.Bar:Paint(#colors, function(i) return colors[i] end)
    r.Places:SetWidth(inner)
    r.Places:SetText(table.concat(places, "  "))

    SetupButton(r.Sacar, #set.bank, freeBags, busy)
    SetupButton(r.Guardar, #set.bags, freeBank, busy)
    r:Show()
end

local function CreateHead(f)
    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT", 4, -HEAD_TOP)
    head:SetPoint("TOPRIGHT", -4, -HEAD_TOP)
    head:SetHeight(HEAD_H)
    local sr, sg, sb = C.shade[1], C.shade[2], C.shade[3]
    S.Block(head, "BACKGROUND", sr, sg, sb):SetAllPoints()
    local art = head:CreateTexture(nil, "BORDER")
    art:SetPoint("TOPRIGHT")
    art:SetSize(ART_W, HEAD_H)
    art:SetTexture(HEAD_ART)
    art:SetTexCoord(0.02, 0.98, ART_TOP, ART_BOTTOM)
    -- oscurece hacia el texto
    if art.SetGradient and CreateColor then
        local fade = S.Block(head, "ARTWORK", 1, 1, 1)
        fade:SetPoint("TOPLEFT", art)
        fade:SetPoint("BOTTOMLEFT", art)
        fade:SetWidth(150)
        fade:SetGradient("HORIZONTAL", CreateColor(sr, sg, sb, 1), CreateColor(sr, sg, sb, 0))
    end

    local title = S.Text(head, "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 14, -14)
    title:SetText("Banco y bolsas")
    f.Worn = S.Text(head, "GameFontHighlight", 300, nil, 1)
    f.Worn:SetPoint("TOPLEFT", 14, -38)
    local function Count(x, label)
        local number = S.Text(head, "GameFontNormalHuge")
        number:SetPoint("TOPLEFT", x, -58)
        local text = S.Text(head, "GameFontHighlight")
        text:SetPoint("TOPLEFT", x, -84)
        text:SetText(label)
        return number
    end
    f.FreeBags = Count(14, "huecos en bolsas")
    f.FreeBank = Count(140, "huecos en el banco")
end

local function CreateWindow()
    if win then return end
    local ok, f = pcall(CreateFrame, "Frame", "KovSuiteESMoverFrame", UIParent, "BackdropTemplate")
    if not ok then f = CreateFrame("Frame", "KovSuiteESMoverFrame", UIParent) end
    f:SetSize(WIDTH, 300)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePos() end)
    S.Wood(f)

    f.Title = S.Text(f, "GameFontNormal")
    f.Title:SetPoint("TOPLEFT", 12, -11)
    f.Title:SetText("KovSuite Conjuntos")
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    CreateHead(f)

    f.Scroll, f.List = S.Scroll(f, WIDTH - 2 * PAD)
    f.Scroll:SetPoint("TOPLEFT", PAD, -LIST_TOP)

    local strip = S.Block(f, "BORDER", C.strip[1], C.strip[2], C.strip[3])
    strip:SetPoint("BOTTOMLEFT", 4, 4)
    strip:SetPoint("BOTTOMRIGHT", -4, 4)
    strip:SetHeight(FOOT_H - 4)
    f.Status = S.Text(f, "GameFontNormal", WIDTH - 28, nil, 1)
    f.Status:SetPoint("BOTTOMLEFT", 14, 28)
    local help = S.Text(f, "GameFontHighlightSmall", WIDTH - 28, nil, 1)
    help:SetPoint("BOTTOMLEFT", 14, 11)
    help:SetText("|cffd9c394Cada cuadro es una pieza. Las que llevas puestas no se mueven.|r")

    f:Hide()
    win = f
end

UpdateWindow = function()
    if not (win and win:IsShown()) then return end
    local sets = Scan()
    local freeBags = #FreeSlots(BagContainers())
    local freeBank = #FreeSlots(BankContainers())
    local busy = job ~= nil

    local scrolls = #sets > MAX_CARDS
    local width = WIDTH - 2 * PAD - (scrolls and SCROLLBAR_W or 0)
    local current
    if CS and CS.GetEquipmentSetInfo then current = select(2, ns.WornSets()) end
    for i, set in ipairs(sets) do
        FillRow(GetRow(i), set, width, freeBags, freeBank, busy, set.id == current)
    end
    local wornName = current and CS.GetEquipmentSetInfo(current)
    win.Worn:SetText(wornName and ("Llevas puesto: |cffffd100%s|r"):format(wornName)
        or #sets > 0 and "No llevas ningún conjunto completo" or "")
    for i = #sets + 1, #rows do rows[i]:Hide(); rows[i].set = nil end

    local step = CARD_H + CARD_GAP
    local visible = math.min(#sets, MAX_CARDS) * step
    win.List:SetSize(width, math.max(#sets * step - CARD_GAP, 1))
    win.Scroll:SetSize(width, math.max(visible - CARD_GAP, 1))
    if not scrolls then win.Scroll:SetVerticalScroll(0) end
    win:SetHeight(LIST_TOP + visible + 3 + FOOT_H)

    win.FreeBags:SetText((freeBags < 5 and "|cffffb38a%d|r" or "%d"):format(freeBags))
    win.FreeBank:SetText(("|cffa9f08a%d|r"):format(freeBank))
    if busy then
        win.Status:SetText(("Trasladando «%s»… %d/%d"):format(job.name, job.done, job.total))
    elseif #sets == 0 then
        win.Status:SetText("No tienes conjuntos en el gestor de equipo.")
    elseif notice then
        win.Status:SetText(notice.bad and "|cffffb38a" .. notice.text .. "|r" or notice.text)
    else
        win.Status:SetText("Elige qué conjunto quieres sacar o guardar.")
    end
end

local pending = false
local function ScheduleUpdate()
    if pending or job then return end -- durante un traslado se actualiza desde Step
    pending = true
    C_Timer.After(0.2, function()
        pending = false
        UpdateWindow()
    end)
end

local function ShowWindow(replace)
    if not DB().mover or not bankOpen then
        if win then win:Hide() end
        return
    end
    CreateWindow()
    if replace or not win:IsShown() then Place() end
    win:Show()
    UpdateWindow()
end

-- Usado por /kes traslado y /kes recolocar
ns.UpdateMover = function(replace) ShowWindow(replace) end

---------------------------------------------------------------------
-- Eventos
---------------------------------------------------------------------
local function OnBankOpened()
    if bankOpen then return end
    bankOpen = true
    notice = nil
    -- un instante después, para que el banco (o Baganator) ya esté en pantalla al colocar la ventana
    C_Timer.After(0.1, function() ShowWindow(true) end)
    -- al empezar la sesión el juego puede tardar en dar el contenido del banco: se repasa
    for _, delay in ipairs({ 0.6, 2 }) do C_Timer.After(delay, function() UpdateWindow() end) end
end

local function OnBankClosed()
    bankOpen = false
    if job then Finish("se ha cerrado el banco") end
    if win then win:Hide() end
end

local BANKER = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker

local ev = CreateFrame("Frame")
for _, e in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
                     "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED",
                     "EQUIPMENT_SETS_CHANGED", "PLAYER_EQUIPMENT_CHANGED" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, arg)
    if event == "BANKFRAME_OPENED" then
        OnBankOpened()
    elseif event == "BANKFRAME_CLOSED" then
        OnBankClosed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        if BANKER and arg == BANKER then OnBankOpened() end
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if BANKER and arg == BANKER then OnBankClosed() end
    elseif bankOpen then
        ScheduleUpdate()
    end
end)
