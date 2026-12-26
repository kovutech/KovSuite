-- KovSuite - Quest Chain: botones del minimapa, uno para las misiones y otro para las mazmorras
-- Clic: abre o cierra la ventana en su pestaña. El botón en sí está en KovSuite_Core.

local _, ns = ...

-- show y angle son las claves de la configuración
local BUTTONS = {
    { name = "KovSuiteQuestChainMinimapButton", show = "minimap", angle = "minimapAngle",
      icon = "Interface\\Icons\\INV_Misc_Map_01", title = "KovSuite Quest Chain",
      text = "Misiones del mapa y qué te falta para cogerlas.",
      db = ns.DB, onClick = function() ns.Toggle("zone") end },
    { name = "KovSuiteQuestChainDungeonMinimapButton", show = "dungeonMinimap", angle = "dungeonMinimapAngle",
      icon = "Interface\\Icons\\INV_Misc_Key_04", title = "KovSuite Mazmorras",
      text = "Misiones de cada mazmorra o banda y qué coger antes de entrar.",
      db = ns.DB, onClick = function() ns.Toggle("dungeon") end },
}

-- Muestra u oculta los botones según la configuración
function ns.UpdateMinimapButton()
    for _, info in ipairs(BUTTONS) do KovSuite:UpdateMinimapButton(info) end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", ns.UpdateMinimapButton)
