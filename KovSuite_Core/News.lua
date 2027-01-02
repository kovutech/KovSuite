-- KovSuite - Novedades de cada versión
-- Al entrar con una versión nueva, una ventana enseña sus cambios, agrupados por módulo. Sale una vez por
-- versión y cuenta (KovSuiteDB.newsSeen); /kov novedades la vuelve a abrir.
--
-- HAY QUE PONER AQUÍ LAS NOVEDADES ANTES DE CADA TAG Y DE CADA PASO A MAIN, también en las betas:
--   · una entrada por versión, la más nueva la primera, y dentro una parte por módulo con cambios;
--   · cada cambio: { "Nombre", "una frase corta", beta = número de la primera beta que lo lleva };
--   · sin beta, el cambio solo sale en la versión final.
-- Una beta enseña lo nuevo desde la última que se vio; la versión final, todo.

local K = KovSuite
local S = K.Style
local C = S.COLORS

local MODULES = { -- título e icono de cada parte
    Core = { "KovSuite", "INV_Misc_Book_09" },
    QuestChain = { "Misiones y mazmorras", "INV_Misc_Map_01" },
    QuestPlates = { "Placas de nombre", "INV_Sword_04" },
    QuestHighlight = { "Objetos de misión en las bolsas", "INV_Misc_Bag_08" },
    QuestGold = { "Oro de las misiones", "INV_Misc_Coin_01" },
    EquipSets = { "Conjuntos de equipo", "INV_Chest_Plate04" },
    AuctionGSI = { "Mejorar equipo", "INV_Hammer_15" },
    Disenchant = { "Ganar oro desencantando", "INV_Enchant_Disenchant" },
}

local NEWS = {
    { version = "0.8.0",
        { module = "QuestChain",
            { "Aviso para entrar", "Una ventana y un sonido cuando ya llevas todas las misiones de la mazmorra de la lista flotante.", beta = 3 },
            { "Cómo se hace", "Pasos de las misiones de mazmorra que el diario no explica.", beta = 3 },
            { "Progreso del grupo", "Un círculo por compañero dice cómo lleva cada misión. Para ver el detalle, también necesita KovSuite.", beta = 3 },
            { "Agrupada por misión", "Es ahora la vista de serie de la lista flotante.", beta = 3 },
            { "Obtenida, realizada, entregada", "Así se llaman ahora los cuadros de cada misión en la lista flotante.", beta = 3 },
            { "Solo dentro", "Lo que se puede hacer dentro de la mazmorra sale solo dentro.", beta = 2 },
            { "Tres vistas", "Elige cómo se ve la lista flotante en «Opciones de navegación».", beta = 1 },
            { "Etiqueta «Previa»", "Señala las misiones que abren una de la mazmorra.", beta = 1 },
            { "Comparar viajes", "Los títulos ya no se montan sobre el tiempo.", beta = 1 },
        },
        { module = "AuctionGSI",
            { "Elegir tipos", "Busca en la subasta solo las armas, los materiales y las partes del cuerpo que quieras.", beta = 2 },
        },
        { module = "Core",
            { "Addons que faltan", "Una ventana dice qué queda desactivado si falta un addon que KovSuite necesita, y cómo recuperarlo.", beta = 3 },
            { "Novedades", "Esta ventana, que sale una vez con cada versión nueva.", beta = 3 },
        },
    },
}

---------------------------------------------------------------------
-- Versiones, como un número que se puede comparar. Una beta va antes que su versión final.
---------------------------------------------------------------------
local FINAL = 999

local function Rank(version, beta)
    local major, minor, patch = tostring(version):match("(%d+)%.(%d+)%.(%d+)")
    if not major then return nil end
    beta = beta or tonumber(tostring(version):match("%-beta(%d+)")) or FINAL
    return ((major * 1000 + minor) * 1000 + patch) * 1000 + beta
end

-- La versión instalada: su número y cómo se escribe. Desde la carpeta de desarrollo no hay número:
-- vale la última que esté escrita aquí, para poder ver la ventana antes de publicarla.
local function Current()
    local rank = Rank(K.version)
    if rank then
        local base, beta = K.version:match("(%d+%.%d+%.%d+)"), K.version:match("%-beta(%d+)")
        return rank, base .. (beta and ", beta " .. beta or "")
    end
    local newest, beta = NEWS[1], 0
    for _, part in ipairs(newest) do
        for _, item in ipairs(part) do beta = math.max(beta, item.beta or FINAL) end
    end
    return Rank(newest.version, beta), newest.version .. (beta < FINAL and ", beta " .. beta or "")
end

-- Lo que hay que enseñar: { { version, parts = { { module, items } } } }. seen: lo último visto, o nil para
-- todo lo de la versión más nueva. Solo los módulos que estén funcionando.
local function Collect(seen)
    local current, list = Current(), {}
    for _, entry in ipairs(NEWS) do
        local final, parts = Rank(entry.version), {}
        for _, part in ipairs(entry) do
            local module, items = K.modules[part.module], {}
            if part.module == "Core" or module and not (module.db and module.db.enabled == false) then
                for _, item in ipairs(part) do
                    local rank = Rank(entry.version, item.beta or FINAL)
                    -- en la versión final sale todo, aunque ya se viera en una beta
                    if rank <= current and (not seen or (current >= final and final or rank) > seen) then items[#items + 1] = item end
                end
            end
            if #items > 0 then parts[#parts + 1] = { module = part.module, items = items } end
        end
        if #parts > 0 then
            list[#list + 1] = { version = entry.version, parts = parts }
            if not seen then break end
        end
    end
    return list
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
local WIDTH, PAD, SIDE, BAR_W = 440, 12, 40, 22
local HEAD_TOP, HEAD_H, FOOT_H, MAX_LIST = 4, 92, 74, 430
local HEAD_ART = 7963784 -- pantalla de carga de Forever
local win
local pending, waiting -- lo que falta por enseñar al entrar
local cards, heads = {}, {} -- piezas de la lista, que se reutilizan

local function GetCard(i)
    local card = cards[i]
    if card then return card end
    card = CreateFrame("Frame", nil, win.List)
    S.Block(card, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3]):SetAllPoints()
    local side = S.Block(card, "BORDER", C.iconBack[1], C.iconBack[2], C.iconBack[3])
    side:SetPoint("TOPLEFT")
    side:SetPoint("BOTTOMLEFT")
    side:SetWidth(SIDE)
    card.Icon = card:CreateTexture(nil, "ARTWORK")
    card.Icon:SetSize(26, 26)
    card.Icon:SetPoint("TOP", side, "TOP", 0, -7)
    card.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    card.Title = S.Text(card, "GameFontNormal", nil, C.ink)
    card.Title:SetPoint("TOPLEFT", SIDE + 10, -8)
    card.lines = {}
    cards[i] = card
    return card
end

-- Coloca la lista con ese ancho y devuelve lo que ocupa
local function Layout(list, width)
    local count, used, top = 0, 0, 0
    for _, entry in ipairs(list) do
        if #list > 1 then -- varias versiones: cada una con su título
            used = used + 1
            local head = heads[used] or S.Text(win.List, "GameFontNormal")
            heads[used] = head
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", 2, -top - 4)
            head:SetText("Versión " .. entry.version)
            head:Show()
            top = top + head:GetStringHeight() + 10
        end
        for _, part in ipairs(entry.parts) do
            count = count + 1
            local card, look, room = GetCard(count), MODULES[part.module], width - SIDE - 20
            card.Title:SetWidth(room)
            card.Title:SetText(look[1])
            card.Icon:SetTexture(S.ICONS .. look[2])
            local y = 8 + card.Title:GetStringHeight() + 5
            for i, item in ipairs(part.items) do
                local line = card.lines[i] or S.Text(card, "GameFontHighlight", nil, C.inkSoft)
                card.lines[i] = line
                line:SetWidth(room)
                line:SetText("|cff2e1c12" .. item[1] .. ".|r " .. item[2])
                line:ClearAllPoints()
                line:SetPoint("TOPLEFT", SIDE + 10, -y)
                line:Show()
                y = y + line:GetStringHeight() + 6
            end
            for i = #part.items + 1, #card.lines do card.lines[i]:Hide() end
            local height = math.max(y + 3, 40)
            card:SetSize(width, height)
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", 0, -top)
            card:Show()
            top = top + height + 6
        end
    end
    for i = count + 1, #cards do cards[i]:Hide() end
    for i = used + 1, #heads do heads[i]:Hide() end
    return top - 6
end

local function Create()
    if win then return end
    win = CreateFrame("Frame", "KovSuiteNewsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetPoint("CENTER", 0, 30)
    win:SetFrameStrata("DIALOG")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    S.Wood(win)
    table.insert(UISpecialFrames, win:GetName()) -- se cierra con Escape
    local head = S.Head(win, HEAD_TOP, HEAD_H, HEAD_ART, 300)
    win.Title = S.Text(head, "GameFontNormalHuge", WIDTH - 80)
    win.Title:SetPoint("TOPLEFT", 14, -24)
    win.Sub = S.Text(head, "GameFontHighlight", WIDTH - 80)
    win.Sub:SetPoint("TOPLEFT", win.Title, "BOTTOMLEFT", 0, -6)
    local close = CreateFrame("Button", nil, head, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)
    close:SetScript("OnClick", function() win:Hide() end)
    win.Scroll, win.List = S.Scroll(win, WIDTH - 2 * PAD)
    win.Scroll:SetPoint("TOPLEFT", PAD, -(HEAD_TOP + HEAD_H + 8))
    local ok = S.FlatButton(win, 140, 30)
    ok:SetPoint("BOTTOM", 0, 32)
    ok:SetLook("Aceptar", C.green, { 1, 1, 1 })
    ok:SetScript("OnClick", function() win:Hide() end)
    local hint = S.Text(win, "GameFontDisableSmall")
    hint:SetPoint("BOTTOM", 0, 13)
    hint:SetText("Para volver a verla: /kov novedades")
    win:SetScript("OnHide", function(self)
        -- si solo se ha ocultado la interfaz entera (Alt+Z), sigue pendiente
        if not self:IsShown() and K.db then K.db.newsSeen = Current() end
    end)
end

local function Open(list)
    pending = nil
    Create()
    local _, name = Current()
    win.Title:SetText("KovSuite " .. name)
    win.Sub:SetText(#list > 1 and "Novedades desde tu última versión" or "Novedades de esta versión")
    local width, most = WIDTH - 2 * PAD, math.min(MAX_LIST, UIParent:GetHeight() - HEAD_H - FOOT_H - 60)
    local height = Layout(list, width)
    if height > most then -- no cabe: se desplaza, y hay que dejar sitio a la barra
        width = width - BAR_W
        height = Layout(list, width)
    end
    win.List:SetSize(width, height)
    win.Scroll:SetSize(width, math.min(height, most))
    win.Scroll:SetVerticalScroll(0)
    win:SetSize(WIDTH, HEAD_TOP + HEAD_H + 8 + math.min(height, most) + FOOT_H)
    win:Show()
end

-- /kov novedades
function K:ShowNews()
    if win and win:IsShown() then win:Hide() return end
    local list = Collect(nil)
    if #list == 0 then self:Print("esta versión no tiene novedades de los módulos que usas.") return end
    Open(list)
end

---------------------------------------------------------------------
-- Al entrar
---------------------------------------------------------------------
local function TryShow()
    if not pending or waiting then return end
    if InCombatLockdown() or IsInInstance() then return end -- se vuelve a intentar al salir
    local missing = _G.KovSuiteMissingFrame -- primero el aviso de los addons que faltan
    if missing and missing:IsShown() then
        waiting = true
        C_Timer.After(2, function() waiting = false TryShow() end)
        return
    end
    Open(pending)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event)
    if event ~= "PLAYER_LOGIN" then
        C_Timer.After(3, TryShow)
        return
    end
    if not K.db then return end
    local current = Current()
    if K.isNew then K.db.newsSeen = current return end -- recién instalado: no hay nada con qué comparar
    local seen = K.db.newsSeen or Rank("0.7.0") -- la última que no lo apuntaba
    if current <= seen then return end
    local list = Collect(seen)
    if #list == 0 then K.db.newsSeen = current return end
    pending = list
    self:RegisterEvent("PLAYER_REGEN_ENABLED")
    self:RegisterEvent("PLAYER_ENTERING_WORLD")
    C_Timer.After(6, TryShow) -- después de los mensajes de entrada
end)
