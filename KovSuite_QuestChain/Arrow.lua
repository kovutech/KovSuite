-- KovSuite - Quest Chain: flecha
-- Apunta al tramo actual del viaje (el maestro de vuelo, el muelle o el sitio de la misión), rodeando las
-- montañas si hace falta, y cuenta los metros que faltan.
-- Es propia: ningún otro addon puede quitarle el destino. Se arrastra para moverla.
-- Dentro de una mazmorra el juego no da la posición, así que solo queda el texto.

local _, ns = ...
local DB, Print = ns.DB, ns.Print
local Route = ns.Route

local Arrow = {}
ns.Arrow = Arrow

local TEXTURE = "Interface\\AddOns\\KovSuite_QuestChain\\Media\\Arrow"
local CHECK = "Interface\\RaidFrame\\ReadyCheck-Ready"
local ARRIVED = 8     -- metros a los que ya has llegado a alguien
local IN_AREA = 20    -- y a una zona de enemigos u objetos
local PICK_EVERY = 0.3 -- segundos entre elecciones del sitio más cercano
local PICK_MARGIN = 10 -- metros de ventaja para cambiar de sitio, para que no salte entre dos iguales

local GUIDE_FROM = 150 -- más cerca, se apunta directamente

local GREEN, GOLD, RED = { 0.50, 0.95, 0.42 }, { 1, 0.82, 0.30 }, { 1, 0.42, 0.28 }

local frame
local target         -- { key, title, note, elite, spots, many, within, guide, big, hint, near, icon }
local aim            -- por dónde se rodea: { x, y, metros desde ahí }
local spot           -- el sitio al que apunta
local sincePick, shownText, shownHint = 0, nil, nil

local function Place()
    local pos = DB().arrowPos
    frame:ClearAllPoints()
    if type(pos) == "table" and pos[1] and pos[2] then
        frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 230)
    end
end

function Arrow.DistanceText(distance)
    if not distance then return "" end
    if distance >= 1000 then return (("%.1f km"):format(distance / 1000):gsub("%.", ",")) end
    return ("%d m"):format(math.floor(distance + 0.5))
end

local function SetTexts(big, hint)
    if big ~= shownText then
        shownText = big
        frame.Distance:SetText(big)
    end
    if hint ~= shownHint then
        shownHint = hint
        frame.Hint:SetText(hint)
    end
end

-- mode: "arrow", "check" (has llegado), "icon" (la piedra de hogar) o nada
local function SetPicture(mode)
    frame.Pointer:SetShown(mode == "arrow")
    frame.Check:SetShown(mode == "check")
    frame.Icon:SetShown(mode == "icon")
    frame.IconEdge:SetShown(mode == "icon")
end

-- El cuerpo, si eres un fantasma
local function CorpseSpot()
    if not (UnitIsGhost and UnitIsGhost("player") and C_DeathInfo and C_DeathInfo.GetCorpseMapPosition) then return nil end
    local map = ns.PlayerMap()
    local ok, pos = pcall(C_DeathInfo.GetCorpseMapPosition, map)
    if not (map and ok and pos and pos.x and pos.x > 0) then return nil end
    return { map = map, x = pos.x * 100, y = pos.y * 100 }
end

local corpse

local function Update(dt)
    local continent, x, y = Route.Player()
    sincePick = sincePick + dt
    if sincePick >= PICK_EVERY then
        sincePick = 0
        corpse = CorpseSpot()
        if continent and target.spots[1] then
            local best, distance = Route.Nearest(target.spots, continent, x, y)
            local same = spot and spot.continent == continent and distance
            if not same or distance + PICK_MARGIN < math.sqrt((spot.wx - x) ^ 2 + (spot.wy - y) ^ 2) then spot = best end
            aim = nil
            if distance and distance > GUIDE_FROM and target.guide then
                local ax, ay, rest = ns.Travel.Aim(target.guide, continent, x, y)
                if ax then aim = { ax, ay, rest } end
            end
        end
    end
    local goal = corpse or spot
    if not goal then
        SetPicture(target.icon and "icon" or nil)
        if target.big then SetTexts(target.big, target.hint or "") return end
        SetTexts("", target.anywhere and "Úsalo donde estés" or target.within and "Dentro no hay flecha: sigue los pasos" or "No consta el sitio")
        return
    end
    local zone = goal.zone or ns.MapName(goal.map) or "otra zona"
    if not continent then
        SetPicture(nil)
        SetTexts("Ve a " .. zone, "Aquí el juego no da tu posición")
        return
    end
    if Route.Located(goal) ~= continent then
        SetPicture(nil)
        SetTexts("Ve a " .. zone, "Está en otro continente")
        return
    end
    local dx, dy = goal.wx - x, goal.wy - y
    local distance = math.sqrt(dx * dx + dy * dy)
    if aim and not corpse and distance > GUIDE_FROM then
        dx, dy = aim[1] - x, aim[2] - y
        distance = math.max(distance, math.sqrt(dx * dx + dy * dy) + aim[3])
    end
    local seconds
    if target.flight and not corpse then
        local left, time = ns.Travel.FlightLeft(goal, continent, x, y)
        distance, seconds = left or distance, time
    end
    local facing = GetPlayerFacing and GetPlayerFacing()
    if type(facing) ~= "number" or (issecretvalue and issecretvalue(facing)) then facing = nil end
    if not corpse and not target.flight and distance <= (target.near or target.many and IN_AREA or ARRIVED) then
        SetPicture("check")
        SetTexts(target.many and "Estás en la zona" or "Has llegado", target.note or "")
        return
    end
    local hint = corpse and "Tu cadáver" or goal.map ~= ns.PlayerMap() and "En " .. zone or nil
    if facing then
        local turn = math.atan2(dy, dx) - facing -- a la izquierda, positivo
        turn = math.atan2(math.sin(turn), math.cos(turn))
        frame.Pointer:SetRotation(turn)
        local off = math.abs(turn)
        local color = DB().arrowColor or off < 0.4 and GREEN or off > 2.3 and RED or GOLD
        frame.Pointer:SetVertexColor(color[1], color[2], color[3])
        hint = hint or off < 0.4 and "Sigue recto" or off > 2.3 and "Está detrás de ti"
            or turn > 0 and "A tu izquierda" or "A tu derecha"
    end
    SetPicture(facing and "arrow" or nil)
    if seconds then
        seconds = math.floor(seconds + 0.5)
        SetTexts(("%s · %d:%02d min"):format(Arrow.DistanceText(distance), math.floor(seconds / 60), seconds % 60), target.hint or "")
        return
    end
    SetTexts(Arrow.DistanceText(distance), hint or "")
end

---------------------------------------------------------------------
-- Color y opacidad
---------------------------------------------------------------------
local MIN_ALPHA = 0.1 -- que no se pueda perder de vista del todo

local function ApplyAlpha()
    if frame then frame:SetAlpha(DB().arrowAlpha or 1) end
end

-- color: { r, g, b }, o nil para que cambie sola según vayas bien o mal
local function SetLook(color, alpha)
    DB().arrowColor, DB().arrowAlpha = color, math.max(alpha or 1, MIN_ALPHA)
    ApplyAlpha()
end

function Arrow.PickColor()
    if not ColorPickerFrame then return end
    local oldColor, oldAlpha = DB().arrowColor, DB().arrowAlpha or 1
    local from = oldColor or GREEN
    local function OnChange()
        local r, g, b = ColorPickerFrame:GetColorRGB()
        local alpha = oldAlpha
        if ColorPickerFrame.GetColorAlpha then alpha = ColorPickerFrame:GetColorAlpha()
        elseif OpacitySliderFrame then alpha = 1 - OpacitySliderFrame:GetValue() end
        -- si solo se mueve la opacidad, el color sigue como estaba
        local same = math.abs(r - from[1]) + math.abs(g - from[2]) + math.abs(b - from[3]) < 0.02
        SetLook(same and oldColor or not same and { r, g, b } or nil, alpha)
    end
    local function OnCancel() SetLook(oldColor, oldAlpha) end
    if ColorPickerFrame.SetupColorPickerAndShow then
        ColorPickerFrame:SetupColorPickerAndShow({
            r = from[1], g = from[2], b = from[3], opacity = oldAlpha, hasOpacity = true,
            swatchFunc = OnChange, opacityFunc = OnChange, cancelFunc = OnCancel,
        })
    else
        ColorPickerFrame.hasOpacity, ColorPickerFrame.opacity = true, 1 - oldAlpha
        ColorPickerFrame.func, ColorPickerFrame.opacityFunc, ColorPickerFrame.cancelFunc = OnChange, OnChange, OnCancel
        ColorPickerFrame:SetColorRGB(from[1], from[2], from[3])
        ColorPickerFrame:Hide()
        ColorPickerFrame:Show()
    end
end

function Arrow.ResetLook()
    SetLook(nil, 1)
    Print("la flecha vuelve a sus colores: verde si vas bien, dorada si queda a un lado y roja si está detrás.")
end

local function Create()
    if frame then return end
    frame = CreateFrame("Frame", "KovSuiteQuestChainArrowFrame", UIParent)
    frame:Hide()
    frame:SetSize(76, 76)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        self.dragged = true
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local x, y = self:GetCenter()
        DB().arrowPos = { x, y }
        Place()
    end)
    frame.Pointer = frame:CreateTexture(nil, "ARTWORK")
    frame.Pointer:SetAllPoints()
    frame.Pointer:SetTexture(TEXTURE)
    frame.Check = frame:CreateTexture(nil, "ARTWORK")
    frame.Check:SetPoint("CENTER")
    frame.Check:SetSize(48, 48)
    frame.Check:SetTexture(CHECK)
    frame.IconEdge = frame:CreateTexture(nil, "BACKGROUND")
    frame.IconEdge:SetPoint("CENTER")
    frame.IconEdge:SetSize(60, 60)
    frame.IconEdge:SetColorTexture(0.79, 0.64, 0.33, 1)
    frame.Icon = frame:CreateTexture(nil, "ARTWORK")
    frame.Icon:SetPoint("CENTER")
    frame.Icon:SetSize(56, 56)
    frame.Icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) -- sin el borde del icono
    local function Line(font, anchor, gap)
        local text = frame:CreateFontString(nil, "OVERLAY", font)
        text:SetPoint("TOP", anchor, "BOTTOM", 0, -gap)
        text:SetWidth(300)
        text:SetJustifyH("CENTER")
        text:SetShadowColor(0, 0, 0, 1)
        text:SetShadowOffset(1, -1)
        return text
    end
    frame.Distance = Line("GameFontNormalLarge", frame, 0)
    frame.Title = Line("GameFontHighlight", frame.Distance, 3)
    frame.Hint = Line("GameFontHighlightSmall", frame.Title, 3)
    frame.Elite = Line("GameFontNormal", frame.Hint, 3)
    frame.Elite:SetText("|cffff5a40ÉLITE: mejor en grupo|r")
    frame:SetScript("OnUpdate", function(_, dt) Update(dt) end)
    frame:SetScript("OnMouseDown", function(self) self.dragged = false end)
    frame:SetScript("OnMouseUp", function(self, button)
        if self.dragged then return end
        if IsShiftKeyDown() then
            if button == "RightButton" then Arrow.ResetLook() else Arrow.PickColor() end
        elseif button == "RightButton" and spot and spot.map then ns.MarkSpot(spot, target.title) end
    end)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(target and target.title or "Flecha")
        if target and target.note then GameTooltip:AddLine(target.note, 1, 1, 1, true) end
        GameTooltip:AddLine("Arrástrala para moverla", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Clic derecho: marcarlo en Zygor, TomTom o el mapa", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Mayús + clic: color y opacidad", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Mayús + clic derecho: colores de serie", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Place()
    ApplyAlpha()
end

-- info: { key, title, show (el título con colores, solo para la flecha), note, elite, spots, many, within, guide (de Travel), big y hint (texto si no hay sitio), icon (imagen en vez de la flecha),
-- flight (vas volando: cuenta lo que falta del vuelo) }, o nil para quitarla
function Arrow.Set(info)
    if not info or not DB().arrow then
        target, spot = info, nil
        if frame then frame:Hide() end
        return
    end
    Create()
    if not target or target.key ~= info.key then spot, aim = nil, nil end
    target = info
    if not spot or info.spots[1] ~= spot then sincePick = PICK_EVERY end -- los sitios pueden haber cambiado
    if spot then
        local still = false
        for _, other in ipairs(info.spots) do still = still or other == spot end
        if not still then spot = nil end
    end
    spot = spot or info.spots[1]
    if spot then Route.Located(spot) end
    if info.icon then frame.Icon:SetTexture(info.icon) end
    frame.Title:SetText(info.show or info.title)
    frame.Elite:SetShown(info.elite == true)
    frame:Show()
    Update(0)
end

-- Adónde apunta ahora mismo
function Arrow.Spot() return spot end

function Arrow.Toggle()
    DB().arrow = not DB().arrow
    Arrow.Set(target)
    Print(DB().arrow and "flecha visible: sale con la lista flotante abierta." or "flecha oculta. /kqc flecha la recupera.")
end

function Arrow.ResetPosition()
    DB().arrowPos = nil
    if frame then Place() end
end

---------------------------------------------------------------------
-- Marca en el mapa del maestro de vuelo
---------------------------------------------------------------------
-- Señala el punto al que hay que volar para seguir la ruta. Solo lo señala: el vuelo lo eliges tú.
local taxi = CreateFrame("Frame")
local mark, banner
taxi:Hide()

local function CreateMark()
    mark = CreateFrame("Frame", nil, UIParent)
    mark:SetSize(40, 40)
    mark:EnableMouse(false) -- el clic es para el punto de debajo
    mark.Glow = mark:CreateTexture(nil, "ARTWORK")
    mark.Glow:SetPoint("CENTER")
    mark.Glow:SetSize(52, 52)
    mark.Glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    mark.Glow:SetBlendMode("ADD")
    mark.Glow:SetVertexColor(1, 0.85, 0.2)
    mark.Pointer = mark:CreateTexture(nil, "OVERLAY")
    mark.Pointer:SetSize(34, 34)
    mark.Pointer:SetTexture(TEXTURE)
    mark.Pointer:SetRotation(math.pi) -- hacia abajo
    mark.Pointer:SetVertexColor(GREEN[1], GREEN[2], GREEN[3])
    banner = CreateFrame("Frame", nil, UIParent)
    banner:SetSize(300, 26)
    banner.Back = banner:CreateTexture(nil, "BACKGROUND")
    banner.Back:SetAllPoints()
    banner.Back:SetColorTexture(0.08, 0.05, 0.03, 0.92)
    banner.Text = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    banner.Text:SetPoint("CENTER")
end

-- El botón de ese punto, en la ventana de vuelos clásica o en la moderna
local function FlightButton(slot)
    local button = _G["TaxiButton" .. slot]
    if button and button:IsVisible() then return button, TaxiFrame end
    if FlightMapFrame and FlightMapFrame:IsShown() and FlightMapFrame.EnumeratePinsByTemplate then
        for pin in FlightMapFrame:EnumeratePinsByTemplate("FlightMap_FlightPointPinTemplate") do
            if pin.taxiNodeData and pin.taxiNodeData.slotIndex == slot then return pin, FlightMapFrame end
        end
    end
end

local since, clock = 0, 0

local function HideMark()
    if mark then
        mark:Hide()
        banner:Hide()
    end
end

local function UpdateMark()
    local window = TaxiFrame and TaxiFrame:IsShown() and TaxiFrame or FlightMapFrame and FlightMapFrame:IsShown() and FlightMapFrame
    local leg, ready, from = ns.Float.Flight()
    if not window or not ready then HideMark() return end
    if not mark then CreateMark() end
    local slot = leg and ns.Travel.FlightSlot(leg.node)
    local _, here
    if from then _, here = ns.Travel.FlightSlot(from) end
    local button = slot and here and FlightButton(slot)
    if button then
        mark:SetParent(button)
        mark:SetFrameLevel(button:GetFrameLevel() + 10)
        mark:ClearAllPoints()
        mark:SetPoint("CENTER", button)
        mark:Show()
        banner.Text:SetText(leg.text)
    else
        mark:Hide()
        banner.Text:SetText("Para este paso no te conviene volar desde aquí")
    end
    banner:SetParent(window)
    banner:SetFrameLevel(window:GetFrameLevel() + 20)
    banner:SetWidth(banner.Text:GetStringWidth() + 24)
    banner:ClearAllPoints()
    banner:SetPoint("BOTTOM", window, "TOP", 0, 2)
    banner:Show()
end

taxi:SetScript("OnUpdate", function(_, dt)
    since, clock = since + dt, clock + dt
    if since >= 0.2 then -- el viaje se recalcula al abrir el mapa y tarda un momento
        since = 0
        UpdateMark()
    end
    if mark and mark:IsShown() then
        local wave = math.abs(math.sin(clock * 3))
        mark.Pointer:SetPoint("BOTTOM", mark, "CENTER", 0, 8 + wave * 7)
        mark.Glow:SetAlpha(0.55 + wave * 0.45)
    end
end)
for _, e in ipairs({ "TAXIMAP_OPENED", "TAXIMAP_CLOSED" }) do pcall(taxi.RegisterEvent, taxi, e) end
taxi:SetScript("OnEvent", function(self, event)
    HideMark()
    since = 0
    self:SetShown(event == "TAXIMAP_OPENED")
end)
