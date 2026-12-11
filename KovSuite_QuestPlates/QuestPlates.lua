-- KovSuite - Quest Plates
-- Muestra un icono sobre las placas de nombre de las unidades relacionadas
-- con tus misiones activas: ! si aún te falta algo, ? si ya está completo.
--
-- Una unidad se considera relacionada si:
--   1) su tooltip menciona el título de una misión de tu diario, o
--   2) su nombre aparece en el texto de un objetivo de tipo "matar" (monster).

local DEFAULTS = {
    enabled = true,
    size = 22,             -- tamaño del icono
    anchor = "LEFT",       -- LEFT, RIGHT o TOP respecto a la placa
    showComplete = false,  -- marcar también unidades cuya misión ya está completa
}

local Module = KovSuite:RegisterModule("QuestPlates", DEFAULTS)

local ICON_PENDING = "Interface\\GossipFrame\\AvailableQuestIcon"
local ICON_DONE    = "Interface\\GossipFrame\\ActiveQuestIcon"

local function DB() return Module.db or DEFAULTS end

local function Print(...)
    print("|cff33ff99KovSuite QuestPlates|r:", ...)
end

local lastError -- último error capturado al actualizar una placa (/kqp debug)

---------------------------------------------------------------------
-- Diario de misiones
---------------------------------------------------------------------
local questTitles = {}  -- [título] = true
local killTargets = {}  -- lista de { text = objetivo en minúsculas, done = bool }

local function AddObjective(text, objType, finished)
    if objType ~= "monster" or type(text) ~= "string" or text == "" then return end
    killTargets[#killTargets + 1] = { text = text:lower(), done = finished and true or false }
end

local function ScanQuestLog()
    wipe(questTitles)
    wipe(killTargets)

    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader then
                if info.title then questTitles[info.title] = true end
                local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(info.questID)
                for _, o in ipairs(objectives or {}) do
                    AddObjective(o.text, o.type, o.finished)
                end
            end
        end
    elseif GetNumQuestLogEntries then
        for i = 1, GetNumQuestLogEntries() do
            local title, _, _, isHeader = GetQuestLogTitle(i)
            if not isHeader then
                if title then questTitles[title] = true end
                for j = 1, GetNumQuestLeaderBoards(i) do
                    AddObjective(GetQuestLogLeaderBoard(j, i))
                end
            end
        end
    end
end

---------------------------------------------------------------------
-- Lectura del tooltip de una unidad
---------------------------------------------------------------------
local scanTip

local function TooltipLines(unit)
    -- API moderna: datos del tooltip sin necesidad de mostrarlo
    if C_TooltipInfo and C_TooltipInfo.GetUnit then
        local data = C_TooltipInfo.GetUnit(unit)
        if data and data.lines then
            local lines = {}
            for i, line in ipairs(data.lines) do
                if line.leftText == nil and TooltipUtil and TooltipUtil.SurfaceArgs then
                    TooltipUtil.SurfaceArgs(line)
                end
                lines[i] = line.leftText
            end
            return lines
        end
    end
    -- Alternativa: tooltip oculto
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "KovSuiteQPScanTip", UIParent, "GameTooltipTemplate")
    end
    scanTip:SetOwner(UIParent, "ANCHOR_NONE")
    scanTip:ClearLines()
    scanTip:SetUnit(unit)
    local lines = {}
    for i = 1, scanTip:NumLines() or 0 do
        local fs = _G["KovSuiteQPScanTipTextLeft" .. i]
        lines[i] = fs and fs:GetText()
    end
    scanTip:Hide()
    return lines
end

-- Devuelve: relacionada, pendiente
local function MatchTooltip(unit)
    local lines = TooltipLines(unit)
    local found, pending, progressSeen = false, false, false
    local inQuest = false
    for i = 2, #lines do
        local text = lines[i]
        if text then
            if questTitles[text] then
                found, inQuest = true, true
            elseif inQuest then
                local have, need = text:match("(%d+)%s*/%s*(%d+)")
                if have then
                    progressSeen = true
                    if tonumber(have) < tonumber(need) then pending = true end
                else
                    local pct = text:match("(%d+)%%")
                    if pct then
                        progressSeen = true
                        if tonumber(pct) < 100 then pending = true end
                    end
                end
            end
        end
    end
    -- Misión mencionada sin barra de progreso (p. ej. hablar con alguien): pendiente
    if found and not progressSeen then pending = true end
    return found, pending
end

local function MatchKillTargets(name)
    local lname = name:lower()
    local found, pending = false, false
    for _, o in ipairs(killTargets) do
        if o.text:find(lname, 1, true) then
            found = true
            if not o.done then pending = true end
        end
    end
    return found, pending
end

-- Devuelve "pending", "done" o nil
local function Evaluate(unit)
    if not UnitExists(unit) or UnitIsPlayer(unit) then return nil end
    local f1, p1 = MatchTooltip(unit)
    local f2, p2 = false, false
    local name = UnitName(unit)
    if name then f2, p2 = MatchKillTargets(name) end
    if not (f1 or f2) then return nil end
    return (p1 or p2) and "pending" or "done"
end

---------------------------------------------------------------------
-- Iconos en las placas
---------------------------------------------------------------------
local icons = {} -- [placa] = textura

local function AnchorFrame(plate)
    local uf = plate.UnitFrame
    return (uf and (uf.healthBar or uf.HealthBar or uf)) or plate
end

local function PlaceIcon(tex, plate)
    local db = DB()
    local anchor = AnchorFrame(plate)
    tex:ClearAllPoints()
    tex:SetSize(db.size, db.size)
    if db.anchor == "RIGHT" then
        tex:SetPoint("LEFT", anchor, "RIGHT", 2, 0)
    elseif db.anchor == "TOP" then
        tex:SetPoint("BOTTOM", anchor, "TOP", 0, 4)
    else
        tex:SetPoint("RIGHT", anchor, "LEFT", -2, 0)
    end
end

local function HidePlate(plate)
    local tex = plate and icons[plate]
    if tex then tex:Hide() end
end

local function UpdateUnit(unit)
    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if not plate then return end -- placa protegida (p. ej. aliados en mazmorras)
    local db = DB()
    local state = db.enabled and Evaluate(unit) or nil
    if state == "done" and not db.showComplete then state = nil end
    if not state then
        HidePlate(plate)
        return
    end
    local tex = icons[plate]
    if not tex then
        tex = plate:CreateTexture(nil, "OVERLAY")
        icons[plate] = tex
    end
    PlaceIcon(tex, plate)
    tex:SetTexture(state == "pending" and ICON_PENDING or ICON_DONE)
    tex:Show()
end

local function SafeUpdate(unit)
    local ok, err = pcall(UpdateUnit, unit)
    if not ok then lastError = tostring(err) end
end

local function UpdateAll()
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if unit then SafeUpdate(unit) else HidePlate(plate) end
    end
end

local refreshPending = false
local function RequestRefresh()
    if refreshPending then return end
    refreshPending = true
    C_Timer.After(0.2, function()
        refreshPending = false
        ScanQuestLog()
        UpdateAll()
    end)
end

---------------------------------------------------------------------
-- Eventos
---------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "PLAYER_LOGIN" then
        ScanQuestLog()
        self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
        self:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
        self:RegisterEvent("QUEST_LOG_UPDATE")
        self:RegisterEvent("QUEST_ACCEPTED")
        self:RegisterEvent("QUEST_REMOVED")
        self:RegisterUnitEvent("UNIT_QUEST_LOG_CHANGED", "player")
        UpdateAll()
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        SafeUpdate(arg1)
        -- los datos de misión del tooltip pueden tardar un instante en llegar
        C_Timer.After(0.5, function()
            if UnitExists(arg1) then SafeUpdate(arg1) end
        end)
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        HidePlate(C_NamePlate.GetNamePlateForUnit(arg1))
    else
        RequestRefresh()
    end
end)

---------------------------------------------------------------------
-- Comando /kqp
---------------------------------------------------------------------
local ANCHORS = { izquierda = "LEFT", left = "LEFT", derecha = "RIGHT", right = "RIGHT", arriba = "TOP", top = "TOP" }

local function ShowHelp()
    local db = DB()
    Print(("estado: %s · tamaño: %d · posición: %s · completas: %s"):format(
        db.enabled and "|cff33ff33activo|r" or "|cffff3333desactivado|r",
        db.size, db.anchor, db.showComplete and "sí" or "no"))
    print("  /kqp on | off - activar o desactivar")
    print("  /kqp tamaño <12-48> - tamaño del icono")
    print("  /kqp posición izquierda | derecha | arriba")
    print("  /kqp completas - marcar también misiones ya completas (sí/no)")
    print("  /kqp debug - diagnóstico sobre tu objetivo actual")
end

SLASH_KOVSUITEQP1 = "/kqp"
SlashCmdList.KOVSUITEQP = function(msg)
    local db = Module.db
    if not db then Print("aún no se ha cargado la configuración") return end
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")

    if cmd == "on" or cmd == "off" then
        db.enabled = (cmd == "on")
        UpdateAll()
        ShowHelp()
    elseif cmd == "tamaño" or cmd == "tamano" or cmd == "size" then
        local n = tonumber(arg)
        if n and n >= 12 and n <= 48 then
            db.size = math.floor(n)
            UpdateAll()
            Print("tamaño: " .. db.size)
        else
            Print("indica un tamaño entre 12 y 48, por ejemplo /kqp tamaño 24")
        end
    elseif cmd == "posición" or cmd == "posicion" or cmd == "pos" then
        local a = ANCHORS[arg]
        if a then
            db.anchor = a
            UpdateAll()
            Print("posición: " .. arg)
        else
            Print("usa: /kqp posición izquierda | derecha | arriba")
        end
    elseif cmd == "completas" then
        db.showComplete = not db.showComplete
        UpdateAll()
        Print("marcar misiones completas: " .. (db.showComplete and "sí" or "no"))
    elseif cmd == "debug" then
        ScanQuestLog()
        local nTitles = 0
        for _ in pairs(questTitles) do nTitles = nTitles + 1 end
        Print(("misiones en el diario: %d · objetivos de matar: %d · placas visibles: %d"):format(
            nTitles, #killTargets, #C_NamePlate.GetNamePlates()))
        if UnitExists("target") then
            local f1, p1 = MatchTooltip("target")
            local f2, p2 = MatchKillTargets(UnitName("target") or "")
            Print(("objetivo '%s': tooltip=%s%s · objetivo de matar=%s%s · resultado=%s"):format(
                UnitName("target") or "?",
                f1 and "sí" or "no", f1 and (p1 and " (pendiente)" or " (completo)") or "",
                f2 and "sí" or "no", f2 and (p2 and " (pendiente)" or " (completo)") or "",
                tostring(Evaluate("target"))))
        else
            Print("selecciona una unidad para ver por qué se marca o no")
        end
        if lastError then Print("|cffff3333último error:|r " .. lastError) end
    else
        ShowHelp()
    end
end
