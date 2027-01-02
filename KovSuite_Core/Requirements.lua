-- KovSuite - Aviso de addons externos que faltan
-- Si falta un addon de sus Dependencies, el juego no carga el módulo y no dice nada.
-- Se comprueba cada vez que se entra o se recarga la interfaz, y se avisa con una ventana y en el chat, salvo que
-- se marque «No mostrar más» (KovSuiteDB.missingHide). Un módulo que se haya desactivado a propósito no avisa.
-- /kov addons la abre.

local K = KovSuite
local S = K.Style
local A = C_AddOns or {}

local function IsLoaded(name)
    local _, finished = A.IsAddOnLoaded(name)
    return finished and true or false
end

-- La casilla de un addon para este personaje: false si está quitada. Se pregunta con el GUID: con el
-- nombre, el juego no decía que QuestieDB estaba desactivado.
local function IsEnabled(name)
    if not A.GetAddOnEnableState then return true end
    return A.GetAddOnEnableState(name, UnitGUID("player") or UnitName("player")) ~= 0
end

-- Por qué no está. El motivo que da GetAddOnInfo no siempre dice que está desactivado, así que
-- primero se mira la lista de addons y su casilla.
local function Why(name)
    local installed = false
    for i = 1, A.GetNumAddOns() do
        local other = A.GetAddOnInfo(i)
        if type(other) == "string" and other:lower() == name:lower() then installed = true break end
    end
    if not installed then return "no está instalado" end
    if not IsEnabled(name) then return "está desactivado" end
    local _, _, _, _, reason = A.GetAddOnInfo(name)
    local loadReason
    if A.IsAddOnLoadable then loadReason = select(2, A.IsAddOnLoadable(name, UnitGUID("player"))) end
    if reason == "DISABLED" or loadReason == "DISABLED" then return "está desactivado" end
    if reason == "INTERFACE_VERSION" or loadReason == "INTERFACE_VERSION" then return "está desactualizado" end
    if K.db and A.GetAddOnEnableState then -- para diagnosticarlo: lo que ha contestado el juego
        K.db.missingWhy = ("%s: guid %s, nombre %s, todos %s, info %s, carga %s"):format(name,
            tostring(A.GetAddOnEnableState(name, UnitGUID("player"))), tostring(A.GetAddOnEnableState(name, UnitName("player"))),
            tostring(A.GetAddOnEnableState(name)), tostring(reason), tostring(loadReason))
    end
    return "no se ha podido cargar"
end

-- { { addon, text, modules = { … } }, … }: lo que falta y los módulos que no funcionan por ello
local function FindMissing()
    local list, byName = {}, {}
    if not (A.GetNumAddOns and A.GetAddOnInfo and A.GetAddOnDependencies and A.IsAddOnLoaded) then return list end
    for i = 1, A.GetNumAddOns() do
        local name = A.GetAddOnInfo(i)
        local module = type(name) == "string" and name:match("^KovSuite_(.+)$")
        if module and IsEnabled(name) and not IsLoaded(name) then
            for _, dep in ipairs({ A.GetAddOnDependencies(name) }) do
                if not dep:match("^KovSuite_") and not IsLoaded(dep) then
                    local entry = byName[dep]
                    if not entry then
                        entry = { addon = dep, modules = {}, text = Why(dep) }
                        byName[dep], list[#list + 1] = entry, entry
                    end
                    entry.modules[#entry.modules + 1] = module
                end
            end
        end
    end
    return list
end

local function Describe(entry)
    return ("|cffffd76a%s|r %s: %s no funcionará."):format(entry.addon, entry.text, table.concat(entry.modules, " y "))
end

function K:PrintMissing()
    for _, entry in ipairs(FindMissing()) do self:Print(Describe(entry)) end
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
local C = S.COLORS
local WIDTH, PAD, SIDE, HEAD_TOP, HEAD_H, FOOT_H = 440, 12, 40, 4, 92, 96
local HEAD_ART = 7963741 -- pantalla de carga de Forever

-- Qué se pierde sin cada addon. also: lo que pierden otros módulos, que siguen funcionando.
local LOST = {
    QuestieDB = { icon = "INV_Misc_Map_01", tools = "Misiones y mazmorras: la lista de misiones, las mazmorras, la lista flotante y la flecha.",
        also = "Además, las placas de nombre muestran menos objetivos dentro de las mazmorras y la ventana del oro no dice dónde se entrega cada misión." },
    GearSetImprover = { icon = "INV_Hammer_15", tools = "Mejorar equipo: la búsqueda de mejoras en la casa de subastas." },
}
local FIX = {
    ["no está instalado"] = "Instálalo y vuelve a entrar en el juego.",
    ["está desactivado"] = "Actívalo en la lista de addons, en el menú de personajes.",
    ["está desactualizado"] = "Actualízalo a una versión para Forever.",
}
local win
local cards = {}

local function GetCard(i)
    local card = cards[i]
    if card then return card end
    card = CreateFrame("Frame", nil, win)
    S.Block(card, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3]):SetAllPoints()
    local side = S.Block(card, "BORDER", C.iconBack[1], C.iconBack[2], C.iconBack[3])
    side:SetPoint("TOPLEFT")
    side:SetPoint("BOTTOMLEFT")
    side:SetWidth(SIDE)
    card.Icon = card:CreateTexture(nil, "ARTWORK")
    card.Icon:SetSize(26, 26)
    card.Icon:SetPoint("TOP", side, "TOP", 0, -8)
    card.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    card.Icon:SetDesaturated(true) -- en gris: está desactivado
    local room = WIDTH - 2 * PAD - SIDE - 20
    card.Title = S.Text(card, "GameFontNormal", room, C.ink)
    card.Title:SetPoint("TOPLEFT", SIDE + 10, -9)
    card.Text = S.Text(card, "GameFontHighlight", room, C.inkSoft)
    card.Text:SetPoint("TOPLEFT", card.Title, "BOTTOMLEFT", 0, -6)
    card.Text:SetSpacing(2)
    cards[i] = card
    return card
end

local function Create()
    if win then return end
    -- sin UISpecialFrames: solo se cierra con «Aceptar»
    win = CreateFrame("Frame", "KovSuiteMissingFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetPoint("CENTER", 0, 60)
    win:SetFrameStrata("FULLSCREEN_DIALOG")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    S.Wood(win)
    local head = S.Head(win, HEAD_TOP, HEAD_H, HEAD_ART, 300)
    win.Title = S.Text(head, "GameFontNormalHuge", WIDTH - 40)
    win.Title:SetPoint("TOPLEFT", 14, -22)
    win.Sub = S.Text(head, "GameFontHighlight", WIDTH - 40)
    win.Sub:SetPoint("TOPLEFT", win.Title, "BOTTOMLEFT", 0, -6)
    win.Sub:SetText("El resto de KovSuite funciona con normalidad")
    win.Never = CreateFrame("CheckButton", nil, win, "UICheckButtonTemplate")
    win.Never:SetSize(26, 26)
    local label = S.Text(win, "GameFontHighlight")
    label:SetPoint("BOTTOM", 14, 59)
    label:SetText("No mostrar más")
    win.Never:SetPoint("RIGHT", label, "LEFT", -3, 0)
    win.Never:SetHitRectInsets(0, -label:GetStringWidth() - 6, 0, 0) -- también vale pulsar el texto
    local ok = S.FlatButton(win, 140, 30)
    ok:SetPoint("BOTTOM", 0, 16)
    ok:SetLook("Aceptar", C.green, { 1, 1, 1 })
    ok:SetScript("OnClick", function()
        if K.db then K.db.missingHide = win.Never:GetChecked() and true or nil end
        win:Hide()
    end)
end

local function ShowWindow(list)
    Create()
    win.Never:SetChecked(K.db and K.db.missingHide or false)
    win.Title:SetText(#list == 1 and "Falta un addon" or ("Faltan %d addons"):format(#list))
    local top = HEAD_TOP + HEAD_H + 8
    for i, entry in ipairs(list) do
        local card, lost = GetCard(i), LOST[entry.addon] or {}
        card.Icon:SetTexture(S.ICONS .. (lost.icon or "INV_Misc_QuestionMark"))
        card.Title:SetText(entry.addon .. " " .. entry.text)
        card.Text:SetText("|cff8c2e1cDesactivado:|r " .. (lost.tools or table.concat(entry.modules, " y ") .. ".")
            .. (lost.also and "\n" .. lost.also or "")
            .. "\n|cff2e6b3bPara recuperarlo:|r " .. (FIX[entry.text] or "Actualízalo o vuelve a instalarlo."))
        local height = 9 + card.Title:GetStringHeight() + 6 + card.Text:GetStringHeight() + 11
        card:SetSize(WIDTH - 2 * PAD, height)
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", PAD, -top)
        card:Show()
        top = top + height + 6
    end
    for i = #list + 1, #cards do cards[i]:Hide() end
    win:SetSize(WIDTH, top + FOOT_H - 6)
    win:Show()
end

-- /kov addons
function K:ShowMissing()
    local list = FindMissing()
    if #list == 0 then self:Print("no falta ningún addon de los que necesitan tus módulos.") return end
    ShowWindow(list)
end

---------------------------------------------------------------------
-- Al entrar y al recargar la interfaz
---------------------------------------------------------------------
local pending

local function TryShow()
    if not pending or InCombatLockdown() then return end -- en combate, al terminar
    ShowWindow(pending)
    pending = nil
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event)
    if event ~= "PLAYER_LOGIN" then TryShow() return end
    if K.db then
        K.db.missingSeen = nil -- de versiones anteriores
        if K.db.missingHide then return end
    end
    local list = FindMissing()
    if #list == 0 then return end
    self:RegisterEvent("PLAYER_REGEN_ENABLED")
    C_Timer.After(4, function() -- después de los mensajes de entrada
        K:PrintMissing()
        pending = list
        TryShow()
    end)
end)
