-- KovSuite - AuctionGSI: qué tipos de equipo buscan «Arma» y «Armadura»
-- Se elige en el propio panel (botón «Elegir tipos») y se guarda por personaje:
-- characters[GUID].off = { [tipo] = true }, solo los quitados. Sin tocar nada, se busca todo.

local _, ns = ...
local Module = ns.Module
local S = KovSuite.Style
local C = S.COLORS

-- Casillas: { apartado, { clave, nombre }… }, de dos en dos
local GROUPS = {
    weapon = {
        { "Una mano", { "sword1", "Espadas" }, { "axe1", "Hachas" }, { "mace1", "Mazas" }, { "dagger", "Dagas" }, { "fist", "Armas de puño" } },
        { "Dos manos", { "sword2", "Espadas" }, { "axe2", "Hachas" }, { "mace2", "Mazas" }, { "polearm", "Armas de asta" }, { "staff", "Bastones" } },
        { "A distancia y otras", { "bow", "Arcos" }, { "crossbow", "Ballestas" }, { "gun", "Armas de fuego" }, { "thrown", "Arrojadizas" }, { "wand", "Varitas" }, { "weaponOther", "Otras" } },
    },
    armor = {
        { "Material", { "cloth", "Tela" }, { "leather", "Cuero" }, { "mail", "Mallas" }, { "plate", "Placas" } },
        { "Parte del cuerpo", { "head", "Cabeza" }, { "shoulder", "Hombros" }, { "chest", "Pecho" }, { "wrist", "Brazales" }, { "hands", "Manos" }, { "waist", "Cintura" }, { "legs", "Piernas" }, { "feet", "Pies" } },
        { "Accesorios", { "cloak", "Capas" }, { "neck", "Collares" }, { "ring", "Anillos" }, { "trinket", "Abalorios" } },
        { "Mano izquierda y otros", { "shield", "Escudos" }, { "held", "Otros de mano" }, { "relic", "Reliquias" }, { "armorOther", "Otros" } },
    },
}

-- Subclase del juego -> tipo. Las que reúnen varios van con una tabla: [ranura] = tipo, y rest para las demás.
local CLASS = { weapon = 2, armor = 4 }
local SUBCLASS = {
    weapon = {
        [0] = "axe1", [1] = "axe2", [2] = "bow", [3] = "gun", [4] = "mace1", [5] = "mace2", [6] = "polearm",
        [7] = "sword1", [8] = "sword2", [9] = "weaponOther", [10] = "staff", [11] = "weaponOther", [12] = "weaponOther",
        [13] = "fist", [14] = "weaponOther", [15] = "dagger", [16] = "thrown", [17] = "weaponOther", [18] = "crossbow",
        [19] = "wand", [20] = "weaponOther",
    },
    armor = {
        -- anillos, collares y abalorios son «Misceláneo»; las capas, tela
        [0] = { [2] = "neck", [11] = "ring", [12] = "trinket", [16] = "cloak", [23] = "held", rest = "armorOther" },
        [1] = { [16] = "cloak", rest = "cloth" },
        [2] = "leather", [3] = "mail", [4] = "plate", [5] = "armorOther", [6] = "shield",
        [7] = "relic", [8] = "relic", [9] = "relic", [10] = "relic", [11] = "relic",
    },
}
-- Parte del cuerpo de cada ranura; 20 es la toga. Se combina con el material: tienen que estar marcados los dos.
local SLOT = {
    [1] = "head", [3] = "shoulder", [5] = "chest", [6] = "waist", [7] = "legs", [8] = "feet",
    [9] = "wrist", [10] = "hands", [20] = "chest",
}
local BODY_SLOTS = { 1, 3, 5, 6, 7, 8, 9, 10, 20 }
local OTHER_SLOTS = { 4, 19 } -- camisa y tabardo
local MATERIAL = { cloth = true, leather = true, mail = true, plate = true }
local MAX_FILTERS = 36 -- no se sabe cuántos admite el juego: con más, se piden enteros y se repasa al llegar

local function Off()
    local guid = UnitGUID("player")
    if not (Module.db and guid) then return {} end
    local all = Module.db.characters or {}
    Module.db.characters = all
    all[guid] = all[guid] or {}
    all[guid].off = all[guid].off or {}
    return all[guid].off
end

-- Marcados y total de una pestaña
local function Count(kind)
    local off, on, total = Off(), 0, 0
    for _, group in ipairs(GROUPS[kind]) do
        for i = 2, #group do
            total = total + 1
            if not off[group[i][1]] then on = on + 1 end
        end
    end
    return on, total
end

-- Filtros para la búsqueda y, si falta algún tipo, lo que hace falta para repasar los resultados
function ns.TypeFilters(kind)
    local classID = CLASS[kind]
    local on, total = Count(kind)
    if on == total then return { { classID = classID } } end
    local skip, allSlots, anySlot = {}, true, false
    for key, value in pairs(Off()) do skip[key] = value end -- copia: los cambios valen para la próxima búsqueda
    for _, key in pairs(SLOT) do
        if skip[key] then allSlots = false else anySlot = true end
    end

    -- wide: pide las subclases enteras, y lo que sobre lo quita el repaso
    local function Build(wide)
        local filters = {}
        local function Add(sub, slot)
            filters[#filters + 1] = { classID = classID, subClassID = sub, inventoryType = slot }
        end
        local function AddSlots(sub, slots)
            for _, slot in ipairs(slots) do
                if not skip[SLOT[slot] or ""] then Add(sub, slot) end
            end
        end
        for sub, entry in pairs(SUBCLASS[kind]) do
            if type(entry) == "string" then
                if not skip[entry] then
                    if not MATERIAL[entry] or allSlots then Add(sub)
                    elseif wide then if anySlot then Add(sub) end
                    else AddSlots(sub, BODY_SLOTS) end
                end
            else
                local whole, some = allSlots, false
                for _, key in pairs(entry) do
                    if skip[key] then whole = false
                    elseif key ~= "cloth" or anySlot then some = true end
                end
                if whole or (wide and some) then
                    Add(sub)
                elseif not wide then
                    for slot, key in pairs(entry) do
                        if slot ~= "rest" and not skip[key] then Add(sub, slot) end
                    end
                    if not skip[entry.rest] then
                        AddSlots(sub, BODY_SLOTS)
                        if entry.rest == "armorOther" then AddSlots(sub, OTHER_SLOTS) end
                    end
                end
            end
        end
        return filters
    end
    local filters = Build(false)
    if #filters > MAX_FILTERS then filters = Build(true) end
    return filters, { kind = kind, skip = skip }
end

-- ¿Queda algo que buscar? Un material sin ninguna ranura, o al revés, no da nada
function ns.AnyType(kind) return #ns.TypeFilters(kind) > 0 end

-- ¿Es de un tipo marcado? Ante la duda, sí
function ns.TypeAllowed(limit, itemID)
    if not (itemID and C_Item and C_Item.GetItemInfoInstant) then return true end
    local _, _, _, _, _, classID, sub = C_Item.GetItemInfoInstant(itemID)
    if classID ~= CLASS[limit.kind] then return true end
    local key = SUBCLASS[limit.kind][sub]
    if limit.kind == "armor" then
        local slot = C_Item.GetItemInventoryTypeByID and C_Item.GetItemInventoryTypeByID(itemID)
        if not slot then return true end
        if type(key) == "table" then key = key[slot] or key.rest end
        if SLOT[slot] and limit.skip[SLOT[slot]] then return false end
    end
    return not (key and limit.skip[key])
end

-- Resumen para el panel: «Armas: 13 de 16»
function ns.TypeSummary(kind)
    local on, total = Count(kind)
    local name = kind == "weapon" and "Armas: " or "Armaduras: "
    return name .. (on == total and "todas" or not ns.AnyType(kind) and "ninguna" or ("%d de %d"):format(on, total))
end

-- ------------------------------------------------------------
-- La lista, encima del panel (tapa todo menos el título)
-- ------------------------------------------------------------
local LIGHT, DARK_INK = { 1, 1, 1 }, { 0.80, 0.73, 0.56 }
local TAB_ON = { 0.93, 0.74, 0.30 }
local ROW_H, HEAD_H = 22, 17

-- onChange(): se llama cada vez que cambia algo
function ns.CreateTypePicker(panel, width, onChange)
    local f = CreateFrame("Frame", nil, panel)
    f:SetPoint("TOPLEFT", 4, -28)
    f:SetPoint("BOTTOMRIGHT", -4, 4)
    f:SetFrameLevel(panel:GetFrameLevel() + 20)
    f:EnableMouse(true)
    S.Block(f, "BACKGROUND", C.wood[1], C.wood[2], C.wood[3]):SetAllPoints()
    f:Hide()

    local tab, tabs, pages, boxes = "weapon", {}, {}, {}
    local function Paint()
        local off = Off()
        for key, box in pairs(boxes) do
            local on = not off[key]
            local fill = on and C.green or C.parchmentHover
            box.Fill:SetVertexColor(fill[1], fill[2], fill[3], 1)
            box.Check:SetShown(on)
            local ink = on and C.ink or C.inkSoft
            box.Label:SetTextColor(ink[1], ink[2], ink[3])
        end
        for kind, b in pairs(tabs) do
            b:SetLook(kind == "weapon" and "Armas" or "Armaduras", kind == tab and TAB_ON or C.strip, kind == tab and C.ink or DARK_INK)
            pages[kind]:SetShown(kind == tab)
        end
    end
    local function Changed() Paint() onChange() end

    local half = (width - 6) / 2
    for i, kind in ipairs({ "weapon", "armor" }) do
        local b = S.FlatButton(f, half, 24)
        b:SetPoint("TOPLEFT", 6 + (i - 1) * (half + 6), -6)
        b:SetScript("OnClick", function() tab = kind Paint() end)
        tabs[kind] = b

        local page = CreateFrame("Frame", nil, f)
        page:SetPoint("TOPLEFT", 6, -36)
        page:SetPoint("BOTTOMRIGHT", -6, 58)
        S.Block(page, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3]):SetAllPoints()
        pages[kind] = page

        local y, colW = 8, (width - 16) / 2
        for _, group in ipairs(GROUPS[kind]) do
            local head = S.Text(page, "GameFontNormal", width - 16, C.inkSoft, 1)
            head:SetPoint("TOPLEFT", 8, -y)
            head:SetText(group[1])
            y = y + HEAD_H
            for n = 2, #group do
                local key, name = group[n][1], group[n][2]
                local box = CreateFrame("Button", nil, page)
                box:SetSize(colW, ROW_H)
                box:SetPoint("TOPLEFT", 8 + (n % 2) * colW, -(y + math.floor((n - 2) / 2) * ROW_H))
                local edge = S.Block(box, "BORDER", C.brown[1], C.brown[2], C.brown[3])
                edge:SetPoint("LEFT")
                edge:SetSize(16, 16)
                box.Fill = S.Block(box, "ARTWORK", 1, 1, 1)
                box.Fill:SetPoint("CENTER", edge)
                box.Fill:SetSize(14, 14)
                box.Check = box:CreateTexture(nil, "OVERLAY")
                box.Check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
                box.Check:SetPoint("CENTER", edge)
                box.Check:SetSize(20, 20)
                box.Label = S.Text(box, "GameFontNormalSmall", colW - 22, C.ink, 1)
                box.Label:SetPoint("LEFT", 21, 0)
                box.Label:SetText(name)
                S.Block(box, "HIGHLIGHT", 1, 1, 1, 0.35):SetAllPoints()
                box:SetScript("OnClick", function()
                    local off = Off()
                    off[key] = not off[key] or nil
                    Changed()
                end)
                boxes[key] = box
            end
            y = y + math.ceil((#group - 1) / 2) * ROW_H + 6
        end
    end

    local third = (width - 12) / 3
    local function Foot(i, text, fill, onClick)
        local b = S.FlatButton(f, third, 24)
        b:SetPoint("BOTTOMLEFT", 6 + (i - 1) * (third + 6), 26)
        b:SetLook(text, fill, LIGHT)
        b:SetScript("OnClick", onClick)
    end
    local function SetAll(value)
        local off = Off()
        for _, group in ipairs(GROUPS[tab]) do
            for n = 2, #group do off[group[n][1]] = value end
        end
        Changed()
    end
    Foot(1, "Todos", C.brown, function() SetAll(nil) end)
    Foot(2, "Ninguno", C.brown, function() SetAll(true) end)
    Foot(3, "Volver", C.green, function() f:Hide() end)
    local note = S.Text(f, "GameFontHighlightSmall", width, nil, 1)
    note:SetPoint("BOTTOMLEFT", 6, 8)
    note:SetText("Se guarda solo, para este personaje.")

    f:SetScript("OnShow", Paint)
    panel:HookScript("OnHide", function() f:Hide() end)
    return f
end
