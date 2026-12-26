-- KovSuite - Quest Chain: botones del minimapa, uno para las misiones y otro para las mazmorras
-- Clic: abre o cierra la ventana en su pestaña. Arrastrar: lo mueve por el borde del minimapa.
-- El nombre contiene "MinimapButton" para que lo recojan los addons que agrupan estos botones.

local _, ns = ...
local DB = ns.DB

local EDGE = 5 -- distancia al borde del minimapa

-- show y angle son las claves de la configuración
local BUTTONS = {
    { name = "KovSuiteQuestChainMinimapButton", mode = "zone", show = "minimap", angle = "minimapAngle",
      icon = "Interface\\Icons\\INV_Misc_Map_01", title = "KovSuite Quest Chain",
      text = "Misiones del mapa y qué te falta para cogerlas." },
    { name = "KovSuiteQuestChainDungeonMinimapButton", mode = "dungeon", show = "dungeonMinimap",
      angle = "dungeonMinimapAngle", icon = "Interface\\Icons\\INV_Misc_Key_04", title = "KovSuite Mazmorras",
      text = "Misiones de cada mazmorra o banda y qué coger antes de entrar." },
}

-- Coloca el botón en el borde según el ángulo guardado (en grados)
local function Place(info)
    local button, angle = info.button, math.rad(DB()[info.angle])
    local x, y = math.cos(angle), math.sin(angle)
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
        -- lleva el punto del círculo hasta el lado del cuadrado
        local scale = 1 / math.max(math.abs(x), math.abs(y))
        x, y = x * scale, y * scale
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER",
        x * (Minimap:GetWidth() / 2 + EDGE), y * (Minimap:GetHeight() / 2 + EDGE))
end

local function FollowCursor(button)
    local cx, cy = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local x, y = GetCursorPosition()
    DB()[button.info.angle] = math.deg(math.atan2(y / scale - cy, x / scale - cx)) % 360
    Place(button.info)
end

local function Create(info)
    if info.button or not Minimap then return end
    local b = CreateFrame("Button", info.name, Minimap)
    info.button, b.info = b, info
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

    local background = b:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetSize(20, 20)
    background:SetPoint("TOPLEFT", 7, -5)
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(info.icon)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    b:SetScript("OnClick", function() ns.Toggle(info.mode) end)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", FollowCursor)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(info.title)
        GameTooltip:AddLine(info.text, 1, 1, 1, true)
        GameTooltip:AddLine("Clic: abrir o cerrar", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Arrastrar: mover el botón", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Place(info)
end

-- Muestra u oculta los botones según la configuración
function ns.UpdateMinimapButton()
    for _, info in ipairs(BUTTONS) do
        local show = DB()[info.show]
        if show then Create(info) end
        if info.button then
            if show then info.button:Show() else info.button:Hide() end
        end
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", ns.UpdateMinimapButton)
