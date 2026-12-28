-- KovSuite - Botón del minimapa, común a todos los módulos
-- Clic: lo que diga el módulo. Arrastrar: lo mueve por el borde del minimapa.

local EDGE = 5 -- distancia al borde del minimapa

-- Coloca el botón en el borde según el ángulo guardado (en grados)
local function Place(info)
    local angle = math.rad(info.db()[info.angle])
    local x, y = math.cos(angle), math.sin(angle)
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
        -- lleva el punto del círculo hasta el lado del cuadrado
        local scale = 1 / math.max(math.abs(x), math.abs(y))
        x, y = x * scale, y * scale
    end
    info.button:ClearAllPoints()
    info.button:SetPoint("CENTER", Minimap, "CENTER",
        x * (Minimap:GetWidth() / 2 + EDGE), y * (Minimap:GetHeight() / 2 + EDGE))
end

local function FollowCursor(button)
    local cx, cy = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local x, y = GetCursorPosition()
    button.info.db()[button.info.angle] = math.deg(math.atan2(y / scale - cy, x / scale - cx)) % 360
    Place(button.info)
end

local function Create(info)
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

    b:SetScript("OnClick", function(self) info.onClick(self) end)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", FollowCursor)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(info.title)
        GameTooltip:AddLine(info.text, 1, 1, 1, true)
        GameTooltip:AddLine("Clic: " .. (info.click or "abrir o cerrar"), 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Arrastrar: mover el botón", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Place(info)
end

-- Muestra u oculta el botón según la configuración; lo crea la primera vez.
-- info: name (debe terminar en "MinimapButton", para los addons que agrupan estos botones),
-- icon, title, text, onClick(botón), db (función que da la configuración) y las claves show y angle.
-- click: qué hace el clic, para el tooltip (de serie, «abrir o cerrar»).
function KovSuite:UpdateMinimapButton(info)
    local show = info.db()[info.show]
    if show and not info.button and Minimap then Create(info) end
    if info.button then
        if show then info.button:Show() else info.button:Hide() end
    end
end

-- Lo enseña si estaba oculto y al revés. Devuelve el texto para el chat; command: el que lo devuelve a su sitio
function KovSuite:ToggleMinimapButton(info, command)
    local db = info.db()
    db[info.show] = not db[info.show]
    self:UpdateMinimapButton(info)
    return "botón del minimapa " .. (db[info.show] and "visible." or "oculto. " .. command .. " lo vuelve a mostrar.")
end
