-- KovSuite - Aviso de addons externos que faltan
-- Si falta un addon de sus Dependencies, el juego no carga el módulo y no dice nada.
-- Al entrar se avisa en el chat y, la primera vez, con una ventana. Un módulo que se haya
-- desactivado a propósito no avisa.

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

local function ShowWindow(list)
    local f = CreateFrame("Frame", "KovSuiteMissingFrame", UIParent, "BackdropTemplate")
    f:SetPoint("CENTER", 0, 120)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    S.Wood(f)
    local title = S.Text(f, "GameFontNormalLarge", 380)
    title:SetPoint("TOPLEFT", 20, -18)
    title:SetText("KovSuite: faltan addons")
    local lines = {}
    for i, entry in ipairs(list) do lines[i] = Describe(entry) end
    local text = S.Text(f, "GameFontHighlight", 380)
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    text:SetText(table.concat(lines, "\n\n")
        .. "\n\nEl resto de la suite funciona con normalidad. Si no los quieres, desactiva esos módulos en la lista de addons y no se te avisará más.")
    f:SetSize(420, 18 + title:GetStringHeight() + 10 + text:GetStringHeight() + 60)
    local ok = S.FlatButton(f, 120, 28)
    ok:SetPoint("BOTTOM", 0, 16)
    ok:SetLook("Entendido", S.COLORS.green, { 1, 1, 1 })
    ok:SetScript("OnClick", function() f:Hide() end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    local list = FindMissing()
    local seen, now, fresh = K.db and K.db.missingSeen or {}, {}, false
    for _, entry in ipairs(list) do
        now[entry.addon] = true
        if not seen[entry.addon] then fresh = true end
    end
    if K.db then K.db.missingSeen = now end -- si se instala y vuelve a faltar, avisa de nuevo
    if #list == 0 then return end
    C_Timer.After(4, function() -- después de los mensajes de entrada
        K:PrintMissing()
        if fresh then ShowWindow(list) end
    end)
end)
