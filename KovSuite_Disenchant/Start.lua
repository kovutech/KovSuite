-- KovSuite - Desencantar: arranque
-- Este módulo sustituye a KovGoldSuite. Mientras el antiguo siga activado, solo recoge su historial
-- (compras, desencantados, precios y ajustes) y se queda parado, para que no trabajen los dos a la vez.

local ADDON, ns = ...
local OLD = "KovGoldSuite"
local Module = KovSuite:RegisterModule("Disenchant", { minimap = true, minimapAngle = 160 })

local BUTTON = {
    name = "KovSuiteDisenchantMinimapButton", show = "minimap", angle = "minimapAngle",
    icon = "Interface\\Icons\\INV_Enchant_Disenchant", title = "KovSuite Desencantar",
    text = "Registro de lo que has desencantado y lo que has ganado.",
    db = function() return Module.db or Module.defaults end,
    onClick = function() ns.ToggleLog() end,
}

function ns.ToggleMinimapButton()
    local db = BUTTON.db()
    db.minimap = not db.minimap
    KovSuite:UpdateMinimapButton(BUTTON)
    ns.Print("botón del minimapa " .. (db.minimap and "visible." or "oculto. /kgs minimapa lo vuelve a mostrar."))
end

ns.off = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(OLD) and true or false

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" then
        if not ns.off then return KovSuite:UpdateMinimapButton(BUTTON) end
        local copied = type(KovGoldSuiteDB) == "table" and KovSuiteDisenchantDB == KovGoldSuiteDB
        KovSuite:Print((copied and "tu historial de KovGoldSuite ya está recogido. " or "KovGoldSuite sigue activado. ")
            .. "Desactívalo en la lista de addons y vuelve a entrar para usar Desencantar.")
    elseif name == ADDON and ns.off and type(KovGoldSuiteDB) == "table"
        and not (KovSuiteDisenchantDB and KovSuiteDisenchantDB.standalone) then
        -- la misma tabla: al salir, el juego guarda en los dos sitios lo último
        KovSuiteDisenchantDB = KovGoldSuiteDB
    end
end)
