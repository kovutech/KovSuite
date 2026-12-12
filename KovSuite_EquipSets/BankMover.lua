-- KovSuite - Equip Sets: traslado de conjuntos entre el banco y las bolsas
-- Ventana junto al banco con una fila por conjunto del gestor de equipo:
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

local function Print(msg) print(PREFIX .. " " .. msg) end

local function Warn(msg)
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
            local ids = CS.GetItemIDs and CS.GetItemIDs(id)
            if type(ids) == "table" then
                for invSlot, itemID in pairs(ids) do
                    if type(itemID) == "number" and itemID > 1
                        and GetInventoryItemID("player", invSlot) ~= itemID then
                        e.quota[itemID] = (e.quota[itemID] or 0) + 1
                    end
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
local UpdateWindow -- definida más abajo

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
        Print(("«%s»: %d piezas trasladadas %s."):format(j.name, j.done, DIR[j.dir].done))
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
local ROW_H, WIDTH = 24, 262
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
            win:SetPoint("TOPLEFT", f, "TOPRIGHT", 4, 0)
            return
        end
    end
    win:SetPoint("LEFT", UIParent, "CENTER", 120, 80)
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
    else
        GameTooltip:AddLine(("Mueve %d piezas %s."):format(n, d.done), 1, 1, 1, true)
        GameTooltip:AddLine(("Huecos libres en %s: %d"):format(d.toName, btn.free or 0),
            (btn.free or 0) >= n and 0.3 or 1, (btn.free or 0) >= n and 1 or 0.3, 0.3)
    end
    GameTooltip:AddLine("Las piezas equipadas no se mueven.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

local function MakeButton(row, dirKey)
    local b = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    b:SetSize(64, 20)
    b.dir = dirKey
    b:SetScript("OnClick", function(self) if self:GetParent().set then StartMove(self:GetParent().set, self.dir) end end)
    b:SetScript("OnEnter", ButtonTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Frame", nil, win)
    r:SetSize(WIDTH - 16, ROW_H)
    r:SetPoint("TOPLEFT", 8, -28 - (i - 1) * ROW_H)
    r.Icon = r:CreateTexture(nil, "ARTWORK")
    r.Icon:SetSize(18, 18)
    r.Icon:SetPoint("LEFT", 0, 0)
    r.Guardar = MakeButton(r, "in")
    r.Guardar:SetPoint("RIGHT", 0, 0)
    r.Sacar = MakeButton(r, "out")
    r.Sacar:SetPoint("RIGHT", r.Guardar, "LEFT", -2, 0)
    r.Name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.Name:SetPoint("LEFT", r.Icon, "RIGHT", 4, 0)
    r.Name:SetPoint("RIGHT", r.Sacar, "LEFT", -4, 0)
    r.Name:SetJustifyH("LEFT")
    r.Name:SetWordWrap(false)
    rows[i] = r
    return r
end

local function SetupButton(b, n, free, busy)
    b.free = free
    b:SetText(n > 0 and (DIR[b.dir].verb .. " " .. n) or DIR[b.dir].verb)
    b:SetEnabled(n > 0 and not busy)
    local fs = b:GetFontString()
    if fs then
        if n == 0 or busy then fs:SetTextColor(0.5, 0.5, 0.5)
        elseif free < n then fs:SetTextColor(1, 0.3, 0.3)  -- no cabe: se avisará al pulsar
        else fs:SetTextColor(1, 0.82, 0) end
    end
end

local function CreateWindow()
    if win then return end
    local ok, f = pcall(CreateFrame, "Frame", "KovSuiteESMoverFrame", UIParent, "BackdropTemplate")
    if not ok then f = CreateFrame("Frame", "KovSuiteESMoverFrame", UIParent) end
    f:SetSize(WIDTH, 100)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePos() end)
    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        f:SetBackdropColor(0, 0, 0, 0.85)
    else
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0, 0, 0, 0.85)
    end

    f.Title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.Title:SetPoint("TOPLEFT", 10, -9)
    f.Title:SetText("Conjuntos: banco y bolsas")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -2, -2)

    f.Free = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.Free:SetPoint("BOTTOMLEFT", 10, 22)
    f.Status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.Status:SetPoint("BOTTOMLEFT", 10, 8)
    f.Status:SetWidth(WIDTH - 20)
    f.Status:SetJustifyH("LEFT")
    f.Status:SetWordWrap(false)

    f:Hide()
    win = f
end

UpdateWindow = function()
    if not (win and win:IsShown()) then return end
    local sets = Scan()
    local freeBags = #FreeSlots(BagContainers())
    local freeBank = #FreeSlots(BankContainers())
    local busy = job ~= nil

    for i, set in ipairs(sets) do
        local r = GetRow(i)
        r.set = set
        r.Icon:SetTexture(set.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        r.Name:SetText(set.name)
        SetupButton(r.Sacar, #set.bank, freeBags, busy)
        SetupButton(r.Guardar, #set.bags, freeBank, busy)
        r:Show()
    end
    for i = #sets + 1, #rows do rows[i]:Hide(); rows[i].set = nil end

    win.Free:SetText(("Huecos libres: bolsas %d · banco %d"):format(freeBags, freeBank))
    if busy then
        win.Status:SetText(("|cffffd100Trasladando «%s»… %d/%d|r"):format(job.name, job.done, job.total))
    elseif #sets == 0 then
        win.Status:SetText("|cffaaaaaaNo tienes conjuntos en el gestor de equipo.|r")
    else
        win.Status:SetText("|cffaaaaaaSacar: del banco · Guardar: al banco|r")
    end
    win:SetHeight(28 + math.max(#sets, 0) * ROW_H + 40)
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
    -- un instante después, para que el banco (o Baganator) ya esté en pantalla al colocar la ventana
    C_Timer.After(0.1, function() ShowWindow(true) end)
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
