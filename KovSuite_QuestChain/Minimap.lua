-- KovSuite - Quest Chain: botón del minimapa
-- Clic: abre o cierra la ventana. Arrastrar: lo mueve por el borde del minimapa.
-- El nombre contiene "MinimapButton" para que lo recojan los addons que agrupan estos botones.

local _, ns = ...
local DB = ns.DB

local EDGE = 5 -- distancia al borde del minimapa
local button

-- Coloca el botón en el borde según el ángulo guardado (en grados)
local function Place()
    local angle = math.rad(DB().minimapAngle)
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

local function FollowCursor()
    local cx, cy = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local x, y = GetCursorPosition()
    DB().minimapAngle = math.deg(math.atan2(y / scale - cy, x / scale - cx)) % 360
    Place()
end

local function Create()
    if button or not Minimap then return end
    local b = CreateFrame("Button", "KovSuiteQuestChainMinimapButton", Minimap)
    button = b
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
    icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    b:SetScript("OnClick", function() ns.Toggle() end)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", FollowCursor)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("KovSuite Quest Chain")
        GameTooltip:AddLine("Misiones del mapa y qué te falta para cogerlas.", 1, 1, 1, true)
        GameTooltip:AddLine("Clic: abrir o cerrar", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Arrastrar: mover el botón", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Place()
end

-- Muestra u oculta el botón según la configuración
function ns.UpdateMinimapButton()
    if DB().minimap then Create() end
    if button then
        if DB().minimap then button:Show() else button:Hide() end
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", ns.UpdateMinimapButton)
