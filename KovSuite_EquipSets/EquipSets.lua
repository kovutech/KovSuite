-- KovSuite - Equip Sets
-- Marca con el icono de su conjunto (gestor de equipo) las piezas que pertenecen a uno.
-- Bolsas normales, banco, Baganator, ventana de personaje y tooltip.
-- El traslado de conjuntos entre banco y bolsas está en BankMover.lua.

local _, ns = ...

local DEFAULTS = {
    enabled   = true,
    size      = 14,    -- tamaño del icono
    bags      = true,  -- bolsas (normales y Baganator)
    bank      = true,  -- banco
    character = true,  -- ventana de personaje
    tooltip   = true,  -- iconos/línea en el tooltip
    mover     = true,  -- ventana de traslado junto al banco (BankMover.lua)
    minimap   = true, minimapAngle = 180, -- botón del minimapa y su sitio
    -- characters[GUID] = { worn = nombre del conjunto puesto, sets = { [id] = { name, items } } }
    -- moverPos = { punto, puntoRelativo, x, y } si se ha movido la ventana a mano
}
local Module = KovSuite:RegisterModule("EquipSets", DEFAULTS)
local function DB() return Module.db or DEFAULTS end

local PREFIX = "|cff33ff99KES|r"
ns.Module, ns.DB, ns.PREFIX = Module, DB, PREFIX
-- Icono para las piezas que están en varios conjuntos a la vez
local ICON_MULTI = "Interface\\PaperDollInfoFrame\\UI-EquipmentManager-Toggle"
local ICON_UNKNOWN = "Interface\\Icons\\INV_Misc_QuestionMark"

local CS = C_EquipmentSet
local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
local getSetInfoInBag = C_Container and C_Container.GetContainerItemEquipmentSetInfo
local getItemIDInBag = C_Container and C_Container.GetContainerItemID

---------------------------------------------------------------------
-- Memoria entre sesiones, por personaje: piezas de cada conjunto y cuál llevo puesto
---------------------------------------------------------------------
local function Memory()
    local guid = UnitGUID("player")
    if not (Module.db and guid) then return { sets = {} } end
    local all = Module.db.characters or {}
    Module.db.characters = all
    all[guid] = all[guid] or { sets = {} }
    return all[guid]
end

-- Piezas de un conjunto: { [ranura] = itemID }. Si el juego aún no las da todas
-- (al empezar la sesión), se usan las de la última vez que las dio.
local function SetItems(setID)
    local ids = CS.GetItemIDs and CS.GetItemIDs(setID)
    local items, count = {}, 0
    for invSlot, itemID in pairs(type(ids) == "table" and ids or {}) do
        if type(itemID) == "number" and itemID > 1 then
            items[invSlot], count = itemID, count + 1
        end
    end
    local name, _, _, _, numItems = CS.GetEquipmentSetInfo(setID)
    local saved = Memory().sets
    if name and count > 0 and count >= (numItems or 0) then
        saved[setID] = { name = name, items = items }
    elseif saved[setID] and saved[setID].name == name then
        return saved[setID].items, true
    end
    return items, false
end
ns.SetItems = SetItems

-- Conjuntos cuyas piezas llevo todas puestas: { [id] = true }, y cuál de ellos es el actual.
-- Si varios comparten piezas, el actual es el último que se puso.
local function WornSets()
    local complete, first, current, total = {}, nil, nil, 0
    local memory = Memory()
    for _, id in ipairs(CS.GetEquipmentSetIDs and CS.GetEquipmentSetIDs() or {}) do
        local equipped, wanted, all = {}, 0, true
        for invSlot = 1, 19 do
            local itemID = GetInventoryItemID("player", invSlot)
            if itemID then equipped[itemID] = (equipped[itemID] or 0) + 1 end
        end
        for _, itemID in pairs((SetItems(id))) do
            wanted = wanted + 1
            if (equipped[itemID] or 0) > 0 then equipped[itemID] = equipped[itemID] - 1
            else all = false end
        end
        if all and wanted > 0 then
            complete[id], total = true, total + 1
            first = first or id
            if CS.GetEquipmentSetInfo(id) == memory.worn then current = id end
        end
    end
    current = current or first
    -- con varios posibles y ninguno recordado no se guarda: sería adivinar
    if total == 1 then memory.worn = CS.GetEquipmentSetInfo(current) end
    return complete, current
end
ns.WornSets = WornSets

---------------------------------------------------------------------
-- Datos de los conjuntos
---------------------------------------------------------------------
local sets = {}       -- setID -> { name, icon }
local nameToID = {}   -- nombre -> setID
local byLoc = {}      -- "b:bolsa:hueco" / "e:ranura" -> { setID, ... }
local bankByItem = {} -- itemID -> { setID, ... } (piezas en el banco, respaldo por ID de objeto)
local cache = {}      -- resultado combinado por clave (se vacía en cada Rebuild)
local touched = setmetatable({}, { __mode = "k" })  -- botones a los que hemos puesto icono
local dbg = { decoder = "ninguno", located = 0, bagMarked = 0, bankMarked = 0, err = nil }

local function IsBankBag(bag)
    if bag == -1 or bag == -3 then return true end  -- banco principal y de componentes (clásico)
    return bag > (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4)  -- pestañas / bolsas del banco
end

local function AddUnique(list, id)
    for _, v in ipairs(list) do
        if v == id then return end
    end
    list[#list + 1] = id
end

local function AddLoc(key, setID)
    local l = byLoc[key]
    if not l then l = {}; byLoc[key] = l end
    AddUnique(l, setID)
    dbg.located = dbg.located + 1
end

-- Traduce una posición empaquetada del gestor de equipo.
-- Devuelve "b", bolsa, hueco  |  "e", nil, ranura  |  "bank" (banco principal)  |  nil (no se pudo leer)
local function Decode(loc)
    if type(loc) ~= "number" or loc <= 1 then return end  -- -1 falta, 0 vacío, 1 ignorado
    if EquipmentManager_GetLocationData then
        local d = EquipmentManager_GetLocationData(loc)
        if type(d) ~= "table" then return end
        if d.isBags then return "b", d.bag, d.slot end
        if d.isBank then return "bank" end  -- lo cubre el respaldo por ID de objeto
        if d.isPlayer and d.slot then return "e", nil, d.slot end
        return
    end
    if EquipmentManager_UnpackLocation then
        local player, bank, bags, a, b, c = EquipmentManager_UnpackLocation(loc)
        -- Según la versión, el cuarto valor es voidStorage (booleano) o ya el hueco
        local slot, bag
        if type(a) == "boolean" or c ~= nil then slot, bag = b, c else slot, bag = a, b end
        if bags then return "b", bag, slot end
        if bank then return "bank" end
        if player and slot then return "e", nil, slot end
    end
end

-- ¿La pieza del conjunto para esa ranura es la que llevo puesta? (por ID de objeto)
local function SetItemEquipped(setID, invSlot)
    local itemID = SetItems(setID)[invSlot]
    return type(itemID) == "number" and itemID > 1 and GetInventoryItemID("player", invSlot) == itemID
end

local function Rebuild()
    wipe(sets); wipe(nameToID); wipe(byLoc); wipe(bankByItem); wipe(cache)
    dbg.located = 0
    if not (CS and CS.GetEquipmentSetIDs and CS.GetEquipmentSetInfo) then return end

    local canDecode = EquipmentManager_GetLocationData or EquipmentManager_UnpackLocation
    dbg.decoder = EquipmentManager_GetLocationData and "GetLocationData"
        or EquipmentManager_UnpackLocation and "UnpackLocation" or "por ID de objeto"

    for _, id in ipairs(CS.GetEquipmentSetIDs() or {}) do
        local name, icon = CS.GetEquipmentSetInfo(id)
        if name then
            sets[id] = { name = name, icon = icon or ICON_UNKNOWN }
            nameToID[name] = id
            local ids = SetItems(id)
            local function AddBankItem(invSlot)
                local itemID = ids and ids[invSlot]
                if type(itemID) == "number" and itemID > 1 then
                    local l = bankByItem[itemID]
                    if not l then l = {}; bankByItem[itemID] = l end
                    AddUnique(l, id)
                end
            end
            local locs = canDecode and CS.GetItemLocations and CS.GetItemLocations(id)
            if locs then
                for invSlot, loc in pairs(locs) do
                    local kind, bag, slot = Decode(loc)
                    if kind == "b" and bag and slot then
                        AddLoc("b:" .. bag .. ":" .. slot, id)
                        -- Con las pestañas del banco el número de bolsa puede no cuadrar
                        if IsBankBag(bag) then AddBankItem(invSlot) end
                    elseif kind == "e" then
                        AddLoc("e:" .. slot, id)
                    elseif kind == "bank" then
                        AddBankItem(invSlot)
                    elseif kind == nil and type(invSlot) == "number" then
                        -- Posición ilegible: respaldo por ID de objeto
                        if SetItemEquipped(id, invSlot) then
                            AddLoc("e:" .. invSlot, id)
                        elseif type(loc) == "number" and loc > 1 then
                            AddBankItem(invSlot)
                        end
                    end
                end
            elseif ids then
                -- Sin traductor de posiciones: comparar por ID de objeto
                for invSlot = 1, 19 do
                    if SetItemEquipped(id, invSlot) then
                        AddLoc("e:" .. invSlot, id)
                    else
                        AddBankItem(invSlot)
                    end
                end
            end
        end
    end
end

-- Conjuntos de la pieza que hay en bolsa/hueco (o nil)
local function SetsForBag(bag, slot)
    local key = "b:" .. bag .. ":" .. slot
    local cached = cache[key]
    if cached ~= nil then return cached or nil end

    local list = {}
    if byLoc[key] then
        for _, id in ipairs(byLoc[key]) do AddUnique(list, id) end
    end
    if getSetInfoInBag then
        local ok, inSet, setList = pcall(getSetInfoInBag, bag, slot)
        if ok and inSet and type(setList) == "string" then
            for name in setList:gmatch("[^,]+") do
                local id = nameToID[name:match("^%s*(.-)%s*$")]
                if id then AddUnique(list, id) end
            end
        end
    end
    -- Banco: respaldo por ID de objeto
    if #list == 0 and IsBankBag(bag) and getItemIDInBag then
        local ok, itemID = pcall(getItemIDInBag, bag, slot)
        local l = ok and itemID and bankByItem[itemID]
        if l then
            for _, id in ipairs(l) do AddUnique(list, id) end
        end
    end
    if #list == 0 then list = false end
    cache[key] = list
    return list or nil
end

local function SetsForEquipped(invSlot)
    return byLoc["e:" .. invSlot]
end

---------------------------------------------------------------------
-- Icono
---------------------------------------------------------------------
local function ApplyIcon(tex, list)
    local size = DB().size
    tex:SetSize(size, size)
    if #list > 1 then
        tex:SetTexture(ICON_MULTI)
    else
        local s = sets[list[1]]
        tex:SetTexture(s and s.icon or ICON_UNKNOWN)
    end
end

local function EnsureIcon(btn)
    if btn.KESIcon then return btn.KESIcon end
    local tex = btn:CreateTexture(nil, "OVERLAY", nil, 7)
    tex:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
    btn.KESIcon = tex
    touched[btn] = true
    return tex
end

-- Guarda los conjuntos en el botón (para el tooltip) y muestra u oculta el icono
local function MarkButton(btn, list, show)
    btn.KESSets = list
    if list and show then
        local tex = EnsureIcon(btn)
        ApplyIcon(tex, list)
        tex:Show()
    elseif btn.KESIcon then
        btn.KESIcon:Hide()
    end
end

local function HideAll()
    for btn in pairs(touched) do
        btn.KESSets = nil
        if btn.KESIcon then btn.KESIcon:Hide() end
    end
end

---------------------------------------------------------------------
-- Bolsas y banco normales
---------------------------------------------------------------------
local function BagIDOf(btn)
    if btn.GetBankTabID then return btn:GetBankTabID() end
    if btn.GetBagID then return btn:GetBagID() end
    local p = btn.GetParent and btn:GetParent()
    return p and p.GetID and p:GetID()
end

local function SlotOf(btn)
    if btn.GetContainerSlotID then return btn:GetContainerSlotID() end
    return btn:GetID()
end

local function MarkBagButton(btn, bag, slot)
    if type(bag) ~= "number" or type(slot) ~= "number" or slot < 1 then return end
    local list = getLink(bag, slot) and SetsForBag(bag, slot) or nil
    local show = IsBankBag(bag) and DB().bank or (not IsBankBag(bag) and DB().bags)
    MarkButton(btn, list, show)
    if list then
        if IsBankBag(bag) then dbg.bankMarked = dbg.bankMarked + 1 else dbg.bagMarked = dbg.bagMarked + 1 end
    end
end

local function ScanFrameItems(frame)
    if frame.EnumerateValidItems then
        -- Las bolsas devuelven (índice, botón); el banco por pestañas (botón, true)
        for a, b in frame:EnumerateValidItems() do
            local btn = type(a) == "table" and a or b
            if type(btn) == "table" then MarkBagButton(btn, BagIDOf(btn), SlotOf(btn)) end
        end
    else
        local name = frame:GetName()
        local bag = frame:GetID()
        for j = 1, (frame.size or 36) do
            local btn = name and _G[name .. "Item" .. j]
            if btn and btn:IsShown() then MarkBagButton(btn, bag, btn:GetID()) end
        end
    end
end

local function UpdateBags()
    dbg.bagMarked, dbg.bankMarked = 0, 0
    for i = 1, (NUM_CONTAINER_FRAMES or 13) do
        local frame = _G["ContainerFrame" .. i]
        if frame and frame:IsShown() then ScanFrameItems(frame) end
    end
    local combined = _G.ContainerFrameCombinedBags
    if combined and combined:IsShown() then ScanFrameItems(combined) end

    -- Banco clásico
    if BankFrame and BankFrame:IsShown() then
        for j = 1, (NUM_BANKGENERIC_SLOTS or 28) do
            local btn = _G["BankFrameItem" .. j]
            if btn and btn:IsShown() then MarkBagButton(btn, -1, j) end
        end
    end
    -- Banco por pestañas (clientes recientes)
    local panel = _G.BankPanel or (BankFrame and BankFrame.BankPanel)
    if panel and panel:IsShown() and panel.EnumerateValidItems then
        ScanFrameItems(panel)
    end
end

---------------------------------------------------------------------
-- Ventana de personaje
---------------------------------------------------------------------
local SLOT_BUTTONS = {
    "Head", "Neck", "Shoulder", "Back", "Chest", "Shirt", "Tabard", "Wrist",
    "Hands", "Waist", "Legs", "Feet", "Finger0", "Finger1", "Trinket0", "Trinket1",
    "MainHand", "SecondaryHand", "Ranged",
}

local function MarkSlotButton(btn)
    if not btn or not btn.GetID then return end
    local invSlot = btn:GetID()
    local list = invSlot and GetInventoryItemID("player", invSlot) and SetsForEquipped(invSlot) or nil
    MarkButton(btn, list, DB().character)
end

local function UpdateCharacter()
    for _, s in ipairs(SLOT_BUTTONS) do
        local btn = _G["Character" .. s .. "Slot"]
        if btn then MarkSlotButton(btn) end
    end
end

---------------------------------------------------------------------
-- Refresco
---------------------------------------------------------------------
local function SafeUpdate()
    if not DB().enabled then HideAll() return end
    local ok, err = pcall(UpdateBags)
    if ok then ok, err = pcall(UpdateCharacter) end
    dbg.err = (not ok) and tostring(err) or nil
end

local quickPending = false
local function ScheduleUpdate()
    if quickPending then return end
    quickPending = true
    C_Timer.After(0.05, function()
        quickPending = false
        SafeUpdate()
    end)
end

local pending = false
local function Refresh()
    if pending then return end
    pending = true
    C_Timer.After(0.1, function()
        pending = false
        local ok, err = pcall(Rebuild)
        if not ok then dbg.err = tostring(err) end
        local api = Baganator and Baganator.API
        if api then
            if api.RequestItemButtonsRefresh then
                api.RequestItemButtonsRefresh()
            elseif api.RequestBagRefresh then
                api.RequestBagRefresh()
            end
        end
        SafeUpdate()
    end)
end

---------------------------------------------------------------------
-- Baganator (widget de esquina)
---------------------------------------------------------------------
local function BaganatorInit(itemButton)
    local tex = itemButton:CreateTexture(nil, "OVERLAY")
    tex:SetSize(DB().size, DB().size)
    return tex
end

local function BaganatorUpdate(tex, details)
    local btn = tex:GetParent()
    local list
    -- Baganator puede traer ya los conjuntos de la pieza
    if details and type(details.setInfo) == "table" then
        list = {}
        for _, info in ipairs(details.setInfo) do
            local id = (info.setID and sets[info.setID] and info.setID) or (info.name and nameToID[info.name])
            if id then AddUnique(list, id) end
        end
        if #list == 0 then list = nil end
    end
    local bag = btn and BagIDOf(btn)
    if not list and btn and type(bag) == "number" then
        local slot = SlotOf(btn)
        if type(slot) == "number" and slot > 0 then list = SetsForBag(bag, slot) end
    end
    if btn then btn.KESSets = list end
    if not list or not DB().enabled then return false end
    if type(bag) == "number" and IsBankBag(bag) then
        if not DB().bank then return false end
    elseif not DB().bags then
        return false
    end
    ApplyIcon(tex, list)
    return true
end

---------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------
local function SetsText(list)
    local parts = {}
    for _, id in ipairs(list) do
        local s = sets[id]
        if s then parts[#parts + 1] = ("|T%s:0|t %s"):format(tostring(s.icon), s.name) end
    end
    return table.concat(parts, ", ")
end

local function OnTooltipItem(tooltip)
    if not DB().enabled or not DB().tooltip then return end
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    local list = owner and owner.KESSets
    if not list or #list == 0 then return end
    local text = SetsText(list)
    if text == "" then return end

    local fmt = EQUIPMENT_SETS or "Conjuntos de equipo: %s"
    -- Si el juego ya puso su línea de conjuntos, se le añaden los iconos
    local native = fmt:match("^(.-)%%s")
    local tname = tooltip.GetName and tooltip:GetName()
    if native and native ~= "" and tname then
        for i = 1, tooltip:NumLines() do
            local fs = _G[tname .. "TextLeft" .. i]
            local t = fs and fs:GetText()
            if t and t:find(native, 1, true) then
                fs:SetText(fmt:format(text))
                return
            end
        end
    end
    tooltip:AddLine(fmt:format(text), 1, 0.82, 0)
    tooltip:Show()
end

local function HookTooltips()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnTooltipItem)
    elseif GameTooltip and GameTooltip:HasScript("OnTooltipSetItem") then
        GameTooltip:HookScript("OnTooltipSetItem", OnTooltipItem)
    end
end

---------------------------------------------------------------------
-- Arranque
---------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self, event, success, setID)
    if event ~= "PLAYER_LOGIN" then
        if event == "EQUIPMENT_SWAP_FINISHED" and success and setID then
            local name = CS and CS.GetEquipmentSetInfo and CS.GetEquipmentSetInfo(setID)
            if name then Memory().worn = name end
        end
        Refresh()
        return
    end

    for _, ev in ipairs({ "EQUIPMENT_SETS_CHANGED", "EQUIPMENT_SWAP_FINISHED", "PLAYER_EQUIPMENT_CHANGED",
                          "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED" }) do
        pcall(self.RegisterEvent, self, ev)  -- algunos eventos pueden no existir en este cliente
    end

    if Baganator and Baganator.API and Baganator.API.RegisterCornerWidget then
        local ok, err = pcall(Baganator.API.RegisterCornerWidget,
            "Conjunto de equipo (KovSuite)", "kovsuite_equipsets",
            BaganatorUpdate, BaganatorInit, "bottom_right", false)
        if not ok then
            print(PREFIX .. " no se pudo registrar el widget de Baganator: " .. tostring(err))
        end
    end

    for _, fname in ipairs({ "ContainerFrame_Update", "ContainerFrame_UpdateAll",
                             "ContainerFrame_GenerateFrame", "OpenBag", "BankFrameItemButton_Update" }) do
        if type(_G[fname]) == "function" then hooksecurefunc(fname, ScheduleUpdate) end
    end
    if type(PaperDollItemSlotButton_Update) == "function" then
        hooksecurefunc("PaperDollItemSlotButton_Update", function(btn)
            if DB().enabled then pcall(MarkSlotButton, btn) end
        end)
    end
    if PaperDollFrame then PaperDollFrame:HookScript("OnShow", ScheduleUpdate) end
    local bankPanel = _G.BankPanel or (BankFrame and BankFrame.BankPanel)
    if bankPanel then
        bankPanel:HookScript("OnShow", ScheduleUpdate)
        -- Al cambiar de pestaña se reciclan los botones
        for _, m in ipairs({ "SetBankType", "SelectTab", "RefreshBankPanel", "GenerateItemSlotsForSelectedTab" }) do
            if type(bankPanel[m]) == "function" then hooksecurefunc(bankPanel, m, ScheduleUpdate) end
        end
    end

    -- Red de seguridad: repaso periódico mientras haya bolsas abiertas
    local elapsedSum = 0
    CreateFrame("Frame"):SetScript("OnUpdate", function(_, elapsed)
        elapsedSum = elapsedSum + elapsed
        if elapsedSum < 0.5 then return end
        elapsedSum = 0
        if DB().enabled then SafeUpdate() end
    end)

    local ok, err = pcall(HookTooltips)
    if not ok then print(PREFIX .. " error al enganchar el tooltip: " .. tostring(err)) end

    Refresh()
end)

---------------------------------------------------------------------
-- Comando /kes
---------------------------------------------------------------------
local TOGGLES = {
    bolsas = "bags", bags = "bags",
    banco = "bank", bank = "bank",
    personaje = "character", character = "character",
    tooltip = "tooltip",
    traslado = "mover", mover = "mover",
}
local TOGGLE_NAMES = { bags = "bolsas", bank = "banco", character = "personaje", tooltip = "tooltip",
                       mover = "ventana de traslado en el banco" }

local function OnOff(v) return v and "|cff33ff33sí|r" or "|cffff3333no|r" end

local function PrintStatus()
    local db = DB()
    print(("%s %s · tamaño %d · bolsas %s · banco %s · personaje %s · tooltip %s · traslado %s"):format(
        PREFIX, db.enabled and "|cff33ff33activo|r" or "|cffff3333desactivado|r", db.size,
        OnOff(db.bags), OnOff(db.bank), OnOff(db.character), OnOff(db.tooltip), OnOff(db.mover)))
    print(PREFIX .. " /kes on|off · /kes tamaño <8-32> · /kes bolsas|banco|personaje|tooltip|traslado · /kes recolocar · /kes minimapa · /kes debug · /kes ranuras [n]")
end

---------------------------------------------------------------------
-- Botón del minimapa: abre un menú con las opciones
---------------------------------------------------------------------
local MENU = {
    { "enabled", "Mostrar los iconos" }, { "bags", "En las bolsas" }, { "bank", "En el banco" },
    { "character", "En la ventana de personaje" }, { "tooltip", "En los tooltips" },
    { "mover", "Ventana para trasladar conjuntos en el banco" },
}

local function OpenMenu(button)
    local db = Module.db
    if not db then return end
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return PrintStatus() end
    MenuUtil.CreateContextMenu(button, function(_, root)
        root:CreateTitle("KovSuite: conjuntos de equipo")
        for _, option in ipairs(MENU) do
            local key = option[1]
            root:CreateCheckbox(option[2], function() return db[key] end, function()
                db[key] = not db[key]
                if key == "mover" and ns.UpdateMover then ns.UpdateMover() end
                Refresh()
            end)
        end
        local sizes = root:CreateButton("Tamaño del icono")
        for _, size in ipairs({ 10, 12, 14, 16, 20, 24, 32 }) do
            sizes:CreateRadio(tostring(size), function() return db.size == size end, function()
                db.size = size
                Refresh()
            end)
        end
        root:CreateButton("Devolver la ventana del banco a su sitio", function()
            db.moverPos = nil
            if ns.UpdateMover then ns.UpdateMover(true) end
        end)
    end)
end

local BUTTON = {
    name = "KovSuiteEquipSetsMinimapButton", show = "minimap", angle = "minimapAngle",
    icon = "Interface\\Icons\\INV_Chest_Plate04", title = "KovSuite Conjuntos",
    text = "Marca las piezas de tus conjuntos de equipo y los traslada entre el banco y las bolsas.",
    click = "opciones", db = DB, onClick = OpenMenu,
}

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function() KovSuite:UpdateMinimapButton(BUTTON) end)

SLASH_KOVSUITEES1 = "/kes"
SlashCmdList.KOVSUITEES = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    local db = Module.db
    if not db then print(PREFIX .. " la configuración aún no está cargada") return end

    local cmd, arg = msg:match("^(%S+)%s*(.*)$")
    if cmd == "on" or cmd == "off" then
        db.enabled = (cmd == "on")
    elseif cmd == "tamaño" or cmd == "tamano" or cmd == "size" then
        local n = tonumber(arg)
        if not n then print(PREFIX .. " uso: /kes tamaño <8-32>") return end
        db.size = math.max(8, math.min(32, math.floor(n)))
    elseif cmd and TOGGLES[cmd] then
        local key = TOGGLES[cmd]
        db[key] = not db[key]
        print(("%s %s: %s"):format(PREFIX, TOGGLE_NAMES[key], OnOff(db[key])))
        if key == "mover" and ns.UpdateMover then ns.UpdateMover() end
    elseif cmd == "minimapa" then
        print(PREFIX .. " " .. KovSuite:ToggleMinimapButton(BUTTON, "/kes minimapa"))
        return
    elseif cmd == "recolocar" or cmd == "reset" then
        db.moverPos = nil
        if ns.UpdateMover then ns.UpdateMover(true) end
        print(PREFIX .. " la ventana de traslado vuelve a su sitio junto al banco")
        return
    elseif cmd == "ranuras" or cmd == "slots" then
        -- Diagnóstico por ranura equipada: valor en bruto del juego y su lectura
        pcall(Rebuild)
        local only = tonumber(arg)
        for invSlot = 1, 19 do
            local equipped = GetInventoryItemID("player", invSlot)
            if equipped and (not only or only == invSlot) then
                local marked = byLoc["e:" .. invSlot]
                print(("%s ranura %d: objeto %d · marcado: %s"):format(PREFIX, invSlot, equipped,
                    marked and SetsText(marked) or "no"))
                for id, s in pairs(sets) do
                    local locs = CS.GetItemLocations and CS.GetItemLocations(id)
                    local ids = CS.GetItemIDs and CS.GetItemIDs(id)
                    local loc = locs and locs[invSlot]
                    local kind, bag, slot = Decode(loc)
                    print(("    %s: pos=%s (%s) · lectura=%s %s %s · id conjunto=%s"):format(
                        s.name, tostring(loc), type(loc) == "number" and ("0x%X"):format(math.max(loc, 0)) or "-",
                        tostring(kind), tostring(bag), tostring(slot), tostring(ids and ids[invSlot])))
                end
            end
        end
        return
    elseif cmd == "debug" then
        pcall(Rebuild)
        SafeUpdate()
        local n = 0
        for id, s in pairs(sets) do
            n = n + 1
            print(("%s conjunto %d: |T%s:0|t %s"):format(PREFIX, id, tostring(s.icon), s.name))
        end
        local nBank = 0
        for _ in pairs(bankByItem) do nBank = nBank + 1 end
        print(("%s conjuntos=%d · posiciones=%d · método=%s · marcadas en bolsas=%d · en banco=%d · piezas del banco por ID=%d"):format(
            PREFIX, n, dbg.located, dbg.decoder, dbg.bagMarked, dbg.bankMarked, nBank))
        print(("%s C_Container.GetContainerItemEquipmentSetInfo: %s · Baganator: %s"):format(
            PREFIX, OnOff(getSetInfoInBag), OnOff(Baganator and Baganator.API)))
        if CS and CS.GetEquipmentSetIDs then
            local complete, current = WornSets()
            for _, id in ipairs(CS.GetEquipmentSetIDs() or {}) do
                local name, _, _, equipped, numItems, numEquipped = CS.GetEquipmentSetInfo(id)
                local items, fromMemory = SetItems(id)
                local count = 0
                for _ in pairs(items) do count = count + 1 end
                print(("%s %s: juego=%s/%s puestas (%s) · piezas leídas=%d%s · completo=%s · actual=%s"):format(
                    PREFIX, tostring(name), tostring(numEquipped), tostring(numItems), tostring(equipped), count,
                    fromMemory and " (de memoria)" or "", OnOff(complete[id]), OnOff(id == current)))
            end
        end
        if dbg.err then print("|cffff4040KES|r error: " .. dbg.err) end
        return
    else
        PrintStatus()
        return
    end
    Refresh()
    if cmd == "on" or cmd == "off" or cmd == "tamaño" or cmd == "tamano" or cmd == "size" then PrintStatus() end
end
