-- KovSuite - Quest Highlight (antes KovQuestItems / KovQuestHighlight)
-- La configuración sigue en KovQuestItemsDB para conservar los ajustes existentes.
KovSuite:RegisterModule("QuestHighlight")

local ICON_PENDING = "Interface\\GossipFrame\\AvailableQuestIcon"
local ICON_DONE = "Interface\\RaidFrame\\ReadyCheck-Ready"

local DEFAULTS = {
    showTint = true,   -- tinte sobre el objeto
    showIcon = true,   -- icono en la esquina
    vanilla  = true,   -- resaltar también en las bolsas normales del juego
    allQuest = true,   -- marcar también cualquier 'Objeto de misión' del juego (aunque no sea objetivo con contador)
    minimap  = true,   -- botón del minimapa
    minimapAngle = 220,
    r = 1, g = 0.82, b = 0, a = 0.40,
}
local DB
local UpdateMinimapButton

-- needed[nombre del item] = { have = n, need = n, done = bool }
local needed = {}
-- diagnóstico (/bqi debug)
local dbg = { init = 0, update = 0, seen = {}, vscanned = 0, vmarked = 0, verr = nil, extra = 0 }
-- todos los tintes creados (Baganator y bolsas normales)
local tints = setmetatable({}, { __mode = "k" })
-- botones de las bolsas normales que hemos tocado
local vbuttons = setmetatable({}, { __mode = "k" })

local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
-- En clientes modernos (WoW Forever) la global GetItemInfo no existe: usar C_Item
local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function ItemName(link)
    if not link then return end
    return (getItemInfo and getItemInfo(link)) or link:match("%[(.-)%]")
end

-- Objetos marcados por el juego como "Objeto de misión" (lectura del tooltip, con caché)
local scanTip
local questCache = {}
local EXTRA = { have = 0, need = 0, done = false, extra = true }

local function IsQuestBound(link)
    if not link or not ITEM_BIND_QUEST then return false end
    local cached = questCache[link]
    if cached ~= nil then return cached end
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "KovSuiteQHScanTip", UIParent, "GameTooltipTemplate")
    end
    scanTip:SetOwner(UIParent, "ANCHOR_NONE")
    scanTip:ClearLines()
    scanTip:SetHyperlink(link)
    local lines = scanTip:NumLines() or 0
    local result = false
    for i = 2, math.min(lines, 8) do
        local fs = _G["KovSuiteQHScanTipTextLeft" .. i]
        local t = fs and fs:GetText()
        if t == ITEM_BIND_QUEST then result = true break end
    end
    if lines > 0 then questCache[link] = result end  -- si el tooltip aún no cargó, no se cachea
    return result
end

-- Devuelve (datos o nil, nombre del objeto)
local function Lookup(link)
    local name = ItemName(link)
    local d = name and needed[name]
    if d then return d, name end
    if DB.allQuest and IsQuestBound(link) then
        dbg.extra = dbg.extra + 1
        return EXTRA, name
    end
    return nil, name
end

---------------------------------------------------------------------
-- Lectura de misiones
---------------------------------------------------------------------
local function ParseObjective(text)
    if not text then return end
    local name, have, need = text:match("^(.-):%s*(%d+)%s*/%s*(%d+)")
    if name then return name, tonumber(have), tonumber(need) end
end

local function AddObjective(text, objType, finished)
    if objType ~= "item" then return end
    local name, have, need = ParseObjective(text)
    if not name then return end
    finished = finished and true or false
    local prev = needed[name]
    if prev and not prev.done and finished then return end
    needed[name] = { have = have, need = need, done = finished }
end

local function Scan()
    wipe(needed)

    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and C_QuestLog.GetQuestObjectives then
                local objs = C_QuestLog.GetQuestObjectives(info.questID)
                if objs then
                    for _, o in ipairs(objs) do
                        AddObjective(o.text, o.type, o.finished)
                    end
                end
            end
        end
    else
        for i = 1, GetNumQuestLogEntries() do
            local _, _, _, isHeader = GetQuestLogTitle(i)
            if not isHeader then
                for j = 1, GetNumQuestLeaderBoards(i) do
                    local text, objType, finished = GetQuestLogLeaderBoard(j, i)
                    AddObjective(text, objType, finished)
                end
            end
        end
    end
end

---------------------------------------------------------------------
-- Color
---------------------------------------------------------------------
local function ApplyTintColor()
    for tint in pairs(tints) do
        tint:SetColorTexture(DB.r, DB.g, DB.b, DB.a)
    end
end

---------------------------------------------------------------------
-- Modo Baganator (widget de esquina)
---------------------------------------------------------------------
local function OnInit(itemButton)
    dbg.init = dbg.init + 1
    local tex = itemButton:CreateTexture(nil, "OVERLAY")
    tex:SetTexture(ICON_PENDING)
    tex:SetSize(14, 14)

    local tint = itemButton:CreateTexture(nil, "ARTWORK", nil, 7)
    tint:SetAllPoints(itemButton.icon or itemButton.Icon or itemButton)
    tint:SetColorTexture(DB.r, DB.g, DB.b, DB.a)
    tint:Hide()
    tex.tint = tint
    tints[tint] = true

    return tex
end

local function OnUpdate(cornerFrame, details)
    dbg.update = dbg.update + 1
    local d, name = Lookup(details and details.itemLink)
    if name then dbg.seen[name] = true end
    local tint = cornerFrame.tint
    if not d then
        if tint then tint:Hide() end
        return false
    end
    if tint then
        if DB.showTint then tint:Show() else tint:Hide() end
    end
    cornerFrame:SetTexture(d.done and ICON_DONE or ICON_PENDING)
    return DB.showIcon
end

---------------------------------------------------------------------
-- Modo Vanilla (bolsas normales del juego)
---------------------------------------------------------------------
local function EnsureMarks(btn)
    if btn.KQITint then return end
    local iconTex = btn.icon or btn.Icon
    if not iconTex then
        local n = btn.GetName and btn:GetName()
        iconTex = n and _G[n .. "IconTexture"]
    end
    local tint = btn:CreateTexture(nil, "ARTWORK", nil, 7)
    tint:SetAllPoints(iconTex or btn)
    tint:SetColorTexture(DB.r, DB.g, DB.b, DB.a)
    tint:Hide()

    local ico = btn:CreateTexture(nil, "OVERLAY", nil, 7)
    ico:SetSize(14, 14)
    ico:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -1, -1)
    ico:Hide()

    btn.KQITint, btn.KQIIcon = tint, ico
    tints[tint] = true
    vbuttons[btn] = true
end

local function MarkButton(btn, link)
    dbg.vscanned = dbg.vscanned + 1
    local d = Lookup(link)
    if not d then
        if btn.KQITint then btn.KQITint:Hide() end
        if btn.KQIIcon then btn.KQIIcon:Hide() end
        return
    end
    EnsureMarks(btn)
    dbg.vmarked = dbg.vmarked + 1
    if DB.showTint then btn.KQITint:Show() else btn.KQITint:Hide() end
    if DB.showIcon then
        btn.KQIIcon:SetTexture(d.done and ICON_DONE or ICON_PENDING)
        btn.KQIIcon:Show()
    else
        btn.KQIIcon:Hide()
    end
end

local function HideAllVanilla()
    for btn in pairs(vbuttons) do
        if btn.KQITint then btn.KQITint:Hide() end
        if btn.KQIIcon then btn.KQIIcon:Hide() end
    end
end

local function BagIDOf(btn)
    if btn.GetBagID then return btn:GetBagID() end
    local p = btn.GetParent and btn:GetParent()
    return p and p.GetID and p:GetID()
end

local function ScanFrameItems(frame)
    if frame.EnumerateValidItems then
        for _, btn in frame:EnumerateValidItems() do
            local bag, slot = BagIDOf(btn), btn:GetID()
            MarkButton(btn, bag and getLink(bag, slot))
        end
    else
        local name = frame:GetName()
        local bag = frame:GetID()
        for j = 1, (frame.size or 36) do
            local btn = name and _G[name .. "Item" .. j]
            if btn and btn:IsShown() then
                MarkButton(btn, getLink(bag, btn:GetID()))
            end
        end
    end
end

local function UpdateVanilla()
    if not DB then return end
    if not DB.vanilla then
        HideAllVanilla()
        return
    end
    dbg.vscanned, dbg.vmarked = 0, 0

    for i = 1, (NUM_CONTAINER_FRAMES or 13) do
        local frame = _G["ContainerFrame" .. i]
        if frame and frame:IsShown() then ScanFrameItems(frame) end
    end
    local combined = _G.ContainerFrameCombinedBags
    if combined and combined:IsShown() then ScanFrameItems(combined) end

    -- banco principal
    if BankFrame and BankFrame:IsShown() then
        for j = 1, 28 do
            local btn = _G["BankFrameItem" .. j]
            if btn and btn:IsShown() then MarkButton(btn, getLink(-1, j)) end
        end
    end
end

local function SafeUpdateVanilla()
    local ok, err = pcall(UpdateVanilla)
    dbg.verr = (not ok) and tostring(err) or nil
end

local vpending = false
local function ScheduleVanilla()
    if vpending then return end
    vpending = true
    C_Timer.After(0.05, function()
        vpending = false
        SafeUpdateVanilla()
    end)
end

---------------------------------------------------------------------
-- Refresco general
---------------------------------------------------------------------
local pending = false
local function Refresh()
    if pending then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        Scan()
        local api = Baganator and Baganator.API
        if api then
            if api.RequestItemButtonsRefresh then
                api.RequestItemButtonsRefresh()
            elseif api.RequestBagRefresh then
                api.RequestBagRefresh()
            end
        end
        SafeUpdateVanilla()
    end)
end

---------------------------------------------------------------------
-- Opciones
---------------------------------------------------------------------
local panel, category, SyncPanel

local function SetTint(r, g, b, a)
    DB.r, DB.g, DB.b, DB.a = r, g, b, a
    ApplyTintColor()
    if SyncPanel then SyncPanel() end
end

local function ReadPicker()
    local r, g, b = ColorPickerFrame:GetColorRGB()
    local a
    if ColorPickerFrame.GetColorAlpha then
        a = ColorPickerFrame:GetColorAlpha()
    elseif OpacitySliderFrame then
        a = 1 - OpacitySliderFrame:GetValue()
    end
    return r, g, b, a or DB.a
end

local function OpenPicker()
    local prev = { r = DB.r, g = DB.g, b = DB.b, a = DB.a }
    local function onChange() SetTint(ReadPicker()) end
    local function onCancel() SetTint(prev.r, prev.g, prev.b, prev.a) end

    if ColorPickerFrame.SetupColorPickerAndShow then
        ColorPickerFrame:SetupColorPickerAndShow({
            r = prev.r, g = prev.g, b = prev.b,
            opacity = prev.a, hasOpacity = true,
            swatchFunc = onChange, opacityFunc = onChange, cancelFunc = onCancel,
        })
    else
        ColorPickerFrame.hasOpacity = true
        ColorPickerFrame.opacity = 1 - prev.a
        ColorPickerFrame.previousValues = { prev.r, prev.g, prev.b, 1 - prev.a }
        ColorPickerFrame.func = onChange
        ColorPickerFrame.opacityFunc = onChange
        ColorPickerFrame.cancelFunc = onCancel
        ColorPickerFrame:SetColorRGB(prev.r, prev.g, prev.b)
        ColorPickerFrame:Hide()
        ColorPickerFrame:Show()
    end
end

local function MakeCheck(parent, text, x, y, key)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local lbl = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    lbl:SetText(text)
    cb:SetScript("OnClick", function(self)
        DB[key] = self:GetChecked() and true or false
        if key == "minimap" and UpdateMinimapButton then UpdateMinimapButton() end
        Refresh()
    end)
    cb.key = key
    return cb
end

local function BuildOptions()
    panel = CreateFrame("Frame")
    panel.name = "KovSuite Quest Highlight"

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("KovSuite Quest Highlight")

    local cbTint = MakeCheck(panel, "Teñir el objeto de misión", 16, -50, "showTint")
    local cbIcon = MakeCheck(panel, "Mostrar icono en la esquina (! pendiente / ✓ completo)", 16, -80, "showIcon")
    local cbVan  = MakeCheck(panel, "Resaltar también en las bolsas normales del juego (modo Vanilla)", 16, -110, "vanilla")
    local cbAll  = MakeCheck(panel, "Marcar también cualquier 'Objeto de misión' del juego", 16, -140, "allQuest")
    local cbMap  = MakeCheck(panel, "Mostrar botón en el minimapa", 16, -170, "minimap")

    local sw = CreateFrame("Button", nil, panel)
    sw:SetSize(26, 26)
    sw:SetPoint("TOPLEFT", 22, -212)
    local border = sw:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints()
    border:SetColorTexture(1, 1, 1, 1)
    local fill = sw:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("TOPLEFT", 2, -2)
    fill:SetPoint("BOTTOMRIGHT", -2, 2)
    sw:SetScript("OnClick", OpenPicker)

    local swLbl = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    swLbl:SetPoint("LEFT", sw, "RIGHT", 8, 0)
    swLbl:SetText("Color y opacidad del tinte (clic en el cuadro)")

    local opText = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    opText:SetPoint("TOPLEFT", sw, "BOTTOMLEFT", 0, -8)

    local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    reset:SetSize(150, 24)
    reset:SetPoint("TOPLEFT", 20, -280)
    reset:SetText("Restaurar valores")
    reset:SetScript("OnClick", function()
        for k, v in pairs(DEFAULTS) do DB[k] = v end
        ApplyTintColor()
        SyncPanel()
        if UpdateMinimapButton then UpdateMinimapButton() end
        Refresh()
    end)

    SyncPanel = function()
        cbTint:SetChecked(DB.showTint)
        cbIcon:SetChecked(DB.showIcon)
        cbVan:SetChecked(DB.vanilla)
        cbAll:SetChecked(DB.allQuest)
        cbMap:SetChecked(DB.minimap)
        fill:SetColorTexture(DB.r, DB.g, DB.b, 1)
        opText:SetText(("Opacidad: %d%%"):format(math.floor(DB.a * 100 + 0.5)))
    end
    panel:SetScript("OnShow", SyncPanel)
    SyncPanel()

    if Settings and Settings.RegisterCanvasLayoutCategory then
        category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
        Settings.RegisterAddOnCategory(category)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

local function OpenOptions()
    if not panel then
        print("|cffff4040KQI|r las opciones no se pudieron crear (mira el error al entrar al juego)")
        return
    end
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(panel)
        InterfaceOptionsFrame_OpenToCategory(panel)
    else
        panel:SetParent(UIParent)
        panel:SetSize(420, 340)
        panel:SetPoint("CENTER")
        panel:Show()
    end
end

---------------------------------------------------------------------
-- Botón del minimapa
---------------------------------------------------------------------
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local mmButton

local function PositionMinimapButton()
    if not mmButton then return end
    local angle = math.rad(DB.minimapAngle or 220)
    local radius = (Minimap:GetWidth() / 2) + 5
    mmButton:ClearAllPoints()
    mmButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function BuildMinimapButton()
    if mmButton or not Minimap then return end
    local b = CreateFrame("Button", "KovSuiteQHMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", 7, -5)

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON_PENDING)
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)

    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    b:SetScript("OnClick", function() OpenOptions() end)

    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("KovSuite Quest Highlight")
        GameTooltip:AddLine("Clic: abrir opciones", 1, 1, 1)
        GameTooltip:AddLine("Arrastrar: mover el botón", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)

    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local cx, cy = GetCursorPosition()
            DB.minimapAngle = math.deg(atan2(cy / scale - my, cx / scale - mx))
            PositionMinimapButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    mmButton = b
    PositionMinimapButton()
end

UpdateMinimapButton = function()
    if not mmButton then BuildMinimapButton() end
    if not mmButton then return end
    PositionMinimapButton()
    if DB.minimap then mmButton:Show() else mmButton:Hide() end
end

---------------------------------------------------------------------
-- Arranque
---------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        KovQuestItemsDB = KovQuestItemsDB or {}
        DB = KovQuestItemsDB
        for k, v in pairs(DEFAULTS) do
            if DB[k] == nil then DB[k] = v end
        end

        -- Baganator (opcional)
        if Baganator and Baganator.API and Baganator.API.RegisterCornerWidget then
            local ok, err = pcall(Baganator.API.RegisterCornerWidget,
                "Item de misión (necesario)", "quest_needed",
                OnUpdate, OnInit, "top_right", false)
            if not ok then
                print("|cffff4040KQI|r no se pudo registrar el widget de Baganator: " .. tostring(err))
            end
        end

        self:RegisterEvent("QUEST_LOG_UPDATE")
        self:RegisterEvent("BAG_UPDATE_DELAYED")
        self:RegisterEvent("QUEST_ACCEPTED")
        self:RegisterEvent("QUEST_REMOVED")
        self:RegisterEvent("BANKFRAME_OPENED")
        Scan()

        -- Enganches a las bolsas normales (solo los que existan en este cliente)
        for _, fname in ipairs({ "ContainerFrame_Update", "ContainerFrame_UpdateAll",
                                 "ContainerFrame_GenerateFrame", "OpenBag", "BankFrameItemButton_Update" }) do
            if type(_G[fname]) == "function" then
                hooksecurefunc(fname, ScheduleVanilla)
            end
        end

        -- Red de seguridad: repaso periódico mientras haya bolsas abiertas
        local elapsedSum = 0
        local tick = CreateFrame("Frame")
        tick:SetScript("OnUpdate", function(_, elapsed)
            elapsedSum = elapsedSum + elapsed
            if elapsedSum < 0.5 then return end
            elapsedSum = 0
            if DB.vanilla then SafeUpdateVanilla() end
        end)

        -- Opciones (protegidas)
        local ok, err = pcall(BuildOptions)
        if not ok then
            print("|cffff4040KQI|r error al crear las opciones: " .. tostring(err))
        end

        -- Botón del minimapa (protegido)
        local ok2, err2 = pcall(UpdateMinimapButton)
        if not ok2 then
            print("|cffff4040KQI|r error al crear el botón del minimapa: " .. tostring(err2))
        end
    else
        Refresh()
    end
end)

SLASH_KQI1 = "/kqi"
SLASH_KQI2 = "/bqi"
SLASH_KQI3 = "/kqh"
SlashCmdList["KQI"] = function(msg)
    local raw = (msg or ""):match("^%s*(.-)%s*$")
    msg = raw:lower()
    if msg:sub(1, 4) == "item" then
        local link = raw:match("(|c.-|h.-|h|r)")
        if not link and GameTooltip then
            local _, l = GameTooltip:GetItem()
            link = l
        end
        if not link then
            print("|cff00ff00KQI|r pasa el ratón por el objeto y escribe /kqi item (o /kqi item seguido del enlace con shift+clic)")
            return
        end
        Scan()
        local name = ItemName(link) or "?"
        print(("|cff00ff00KQI|r objeto: %s"):format(name))
        print(("|cff00ff00KQI|r objetivo de misión con ese nombre exacto: %s"):format(needed[name] and "SÍ" or "no"))
        print(("|cff00ff00KQI|r marcado por el juego como Objeto de misión: %s"):format(IsQuestBound(link) and "SÍ" or "no"))
        local lname = name:lower()
        for n in pairs(needed) do
            local ln = n:lower()
            if ln ~= lname and (ln:find(lname, 1, true) or lname:find(ln, 1, true)) then
                print(("|cff00ff00KQI|r objetivo parecido: %s"):format(n))
            end
        end
        return
    end
    if msg == "config" or msg == "opciones" or msg == "options" then
        OpenOptions()
        return
    end
    if msg == "minimap" then
        DB.minimap = not DB.minimap
        UpdateMinimapButton()
        if SyncPanel then SyncPanel() end
        return
    end
    if msg == "debug" then
        Scan()
        SafeUpdateVanilla()
        local seenCount = 0
        for _ in pairs(dbg.seen) do seenCount = seenCount + 1 end
        print(("|cff00ff00KQI|r Baganator: botones=%d, actualizaciones=%d, items distintos vistos=%d"):format(dbg.init, dbg.update, seenCount))
        print(("|cff00ff00KQI|r Vanilla (%s): botones revisados=%d, marcados=%d"):format(DB.vanilla and "activo" or "desactivado", dbg.vscanned, dbg.vmarked))
        print(("|cff00ff00KQI|r marcados por ser 'Objeto de misión' del juego (acumulado): %d"):format(dbg.extra))
        if dbg.verr then print("|cffff4040KQI|r error en modo Vanilla: " .. dbg.verr) end
        return
    end
    Scan()
    local n = 0
    for name, d in pairs(needed) do
        n = n + 1
        print(("|cff00ff00KQI|r %s (%d/%d)%s"):format(name, d.have, d.need, d.done and " |cff00ff00completo|r" or ""))
    end
    if n == 0 then print("|cff00ff00KQI|r no hay items de misión") end
    print("|cff00ff00KQI|r /kqi config = opciones, /kqi item = diagnóstico de un objeto, /kqi minimap = botón, /kqi debug = diagnóstico general")
end
