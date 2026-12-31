-- KovSuite - Quest Plates
-- Muestra, a la derecha de la barra de vida de las unidades relacionadas con
-- tus misiones activas, un icono con el tipo de objetivo y su progreso ("4/6"):
--   espada = hay que matar la unidad · saco = hay que conseguir un objeto
--   ! / ? = otro tipo de objetivo (hablar, evento…), pendiente o completo
--
-- Una unidad se considera relacionada si:
--   1) su tooltip menciona el título de una misión de tu diario, o
--   2) su nombre aparece en el texto de un objetivo de tipo "matar" (monster), o
--   3) en las mazmorras el juego puede ocultar a los addons nombres y tooltips; entonces solo se
--      sabe, porque lo dice él, si la unidad es de una misión tuya. El objetivo lo busca o lo deduce
--      QuestChain con sus datos (Module.UnitObjectives); si no puede, sale "!" sin progreso.
--
-- Además, dentro de mazmorras y bandas marca la placa de los jefes con un cartel, una flecha y un borde. Solo
-- lo ves tú. El juego no siempre dice quién es jefe: para eso está la macro de BossMacro.lua.

local _, ns = ...

local DEFAULTS = {
    enabled = true,
    size = 16,             -- tamaño del icono
    anchor = "RIGHT",      -- LEFT, RIGHT, TOP, BOTTOM o CENTER respecto a la barra de vida
    x = 0, y = 0,          -- desplazamiento extra en píxeles desde ese anclaje
    bosses = true,         -- marca de los jefes, en mazmorras y bandas
    showComplete = false,  -- marcar también unidades cuya misión ya está completa
    layout = 0,            -- versión de la disposición (migración de ajustes)
    minimap = true, minimapAngle = 275, -- botón del minimapa y su sitio
}
local LAYOUT_VERSION = 2   -- v2: icono por tipo + progreso, a la derecha
local OFFSET_MAX = 150     -- límite de los deslizadores X/Y
local SIZE_MIN, SIZE_MAX = 10, 48

local Module = KovSuite:RegisterModule("QuestPlates", DEFAULTS)

local ICONS = {
    kill    = "Interface\\Icons\\INV_Sword_04",
    item    = "Interface\\Icons\\INV_Misc_Bag_08",
    pending = "Interface\\GossipFrame\\AvailableQuestIcon",
    done    = "Interface\\GossipFrame\\ActiveQuestIcon",
}
local CROPPED = { kill = true, item = true } -- iconos con borde: se recorta

local function DB() return Module.db or DEFAULTS end

local function Print(...)
    print("|cff33ff99KovSuite QuestPlates|r:", ...)
end

-- El valor, o nil si el juego no deja leerlo ("secreto"): usarlo daría error
local function Plain(value)
    if value == nil or (issecretvalue and issecretvalue(value)) then return nil end
    return value
end

local lastError  -- último error capturado al actualizar una placa (/kqp debug)
local panelError -- error al crear el panel de configuración

local function Clamp(v, lo, hi)
    if v < lo then return lo elseif v > hi then return hi end
    return v
end

local function Round(v) return math.floor(v + 0.5) end

-- ¿Aparece `needle` en `hay` como palabra completa? Admite plural ("lobo" en "lobos asesinados").
-- Los bytes >= 128 (letras acentuadas en UTF-8) cuentan como letra.
local function IsLetter(b)
    return b ~= nil and (b >= 128 or (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122))
end

local function ContainsWord(hay, needle)
    if not needle or needle == "" then return false end
    local init = 1
    while true do
        local s, e = hay:find(needle, init, true)
        if not s then return false end
        local after = e + 1
        if hay:sub(after, after + 1) == "es" then after = after + 2
        elseif hay:sub(after, after) == "s" then after = after + 1 end
        if not IsLetter(hay:byte(s - 1)) and not IsLetter(hay:byte(after)) then return true end
        init = s + 1
    end
end

---------------------------------------------------------------------
-- Diario de misiones
---------------------------------------------------------------------
local questTitles = {}     -- [título] = true
local objectives = {}      -- { text, key, kind, have, need, done, quest }
local questObjectives = {} -- [título] = lista de objetivos de esa misión

-- Clave para comparar un objetivo con una línea del tooltip sin números ni signos
local function Key(text)
    return (text:lower():gsub("[%d%p%s]", ""))
end

local function KindOf(objType)
    if objType == "monster" then return "kill" end
    if objType == "item" then return "item" end
    return "other"
end

local function AddObjective(quest, text, objType, finished, have, need)
    if type(text) ~= "string" or text == "" then return end
    if not have then
        local h, n = text:match("(%d+)%s*/%s*(%d+)")
        have, need = tonumber(h), tonumber(n)
    end
    local o = {
        text = text:lower(), key = Key(text), kind = KindOf(objType),
        have = have, need = need, done = finished and true or false, quest = quest,
    }
    objectives[#objectives + 1] = o
    if quest then
        local list = questObjectives[quest]
        if not list then list = {}; questObjectives[quest] = list end
        list[#list + 1] = o
    end
end

local function ScanQuestLog()
    local chain = KovSuite.modules and KovSuite.modules.QuestChain
    if chain and chain.ResetUnitObjectives then chain.ResetUnitObjectives() end
    wipe(questTitles)
    wipe(objectives)
    wipe(questObjectives)

    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader then
                if info.title then questTitles[info.title] = true end
                local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(info.questID)
                for _, o in ipairs(objs or {}) do
                    AddObjective(info.title, o.text, o.type, o.finished, o.numFulfilled, o.numRequired)
                end
            end
        end
    elseif GetNumQuestLogEntries then
        for i = 1, GetNumQuestLogEntries() do
            local title, _, _, isHeader = GetQuestLogTitle(i)
            if not isHeader then
                if title then questTitles[title] = true end
                for j = 1, GetNumQuestLeaderBoards(i) do
                    local text, objType, finished = GetQuestLogLeaderBoard(j, i)
                    AddObjective(title, text, objType, finished)
                end
            end
        end
    end
end

-- Tipo de una línea de progreso del tooltip, buscando su objetivo en el diario
local KILL_WORDS = { "slain", "killed", "muert", "matad", "asesinad", "derrotad" }

local function FindObjective(list, key, fuzzy)
    for _, o in ipairs(list) do
        if o.key == key then return o end
    end
    -- el tooltip puede abreviar el texto del objetivo ("Neófito: 2/8" frente a "Neófito asesinado: 2/8")
    if fuzzy and #key >= 4 then
        for _, o in ipairs(list) do
            if #o.key >= 4 and (o.key:find(key, 1, true) or key:find(o.key, 1, true)) then
                return o
            end
        end
    end
end

-- Devuelve tipo y clave: la del objetivo del diario si se encuentra, para no repetirlo.
-- quest: título de la misión bajo la que aparece la línea; la búsqueda aproximada
-- solo mira los objetivos de esa misión, para no confundirlos con los de otra.
local function KindOfLine(text, unitName, quest)
    local key = Key(text)
    local scope = quest and questObjectives[quest]
    local o = (scope and FindObjective(scope, key, true)) or FindObjective(objectives, key, false)
    if o then return o.kind, o.key end
    local l = text:lower()
    if unitName and unitName ~= "" and ContainsWord(l, unitName:lower()) then return "kill", key end
    for _, w in ipairs(KILL_WORDS) do
        if l:find(w, 1, true) then return "kill", key end
    end
    return "item", key
end

---------------------------------------------------------------------
-- Lectura del tooltip de una unidad
---------------------------------------------------------------------
local scanTip

-- Devuelve las líneas (false si no hay texto o no se puede leer), si alguna está oculta y cuáles son
-- nombres de jugador, bajo los que va su progreso
local function TooltipLines(unit)
    -- API moderna: datos del tooltip sin necesidad de mostrarlo
    if C_TooltipInfo and C_TooltipInfo.GetUnit then
        local data = C_TooltipInfo.GetUnit(unit)
        if data and data.lines then
            local lines, hidden, players = {}, false, {}
            local playerLine = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.QuestPlayer
            for i, line in ipairs(data.lines) do
                if line.leftText == nil and TooltipUtil and TooltipUtil.SurfaceArgs then
                    TooltipUtil.SurfaceArgs(line)
                end
                lines[i] = Plain(line.leftText) or false
                if line.leftText ~= nil and not lines[i] then hidden = true end
                if playerLine and Plain(line.type) == playerLine then players[i] = true end
            end
            return lines, hidden, players
        end
    end
    -- Alternativa: tooltip oculto
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "KovSuiteQPScanTip", UIParent, "GameTooltipTemplate")
    end
    scanTip:SetOwner(UIParent, "ANCHOR_NONE")
    scanTip:ClearLines()
    scanTip:SetUnit(unit)
    local lines, hidden = {}, false
    for i = 1, scanTip:NumLines() or 0 do
        local fs = _G["KovSuiteQPScanTipTextLeft" .. i]
        local text = fs and fs:GetText()
        lines[i] = Plain(text) or false
        if text ~= nil and not lines[i] then hidden = true end
    end
    scanTip:Hide()
    return lines, hidden, {}
end

-- Una coincidencia por objetivo: { key, kind, text, pending, use }
--   use: objeto de misión que hay que usar con la unidad para conseguirlo, si lo hay
--   kind: "kill" | "item" | "other" · text: "4/6", "45%" o nil
-- Una unidad puede tener varias: p. ej. matarla (2/8) y saquear algo que suelta (5/25).
local function NewMatch(key, kind, have, need, pending, pct)
    local text
    if pct then text = pct .. "%"
    elseif have and need then text = have .. "/" .. need end
    return { key = key, kind = kind, text = text, pending = pending }
end

-- Añade una coincidencia sin repetir objetivos (el tooltip y el diario pueden dar el mismo)
local function AddMatch(list, m)
    for i, o in ipairs(list) do
        if o.key == m.key then
            -- el del diario sabe el tipo con seguridad; el del tooltip, el progreso al momento
            local use = o.use or m.use
            if not o.text and m.text then list[i] = m end
            list[i].use = use
            return
        end
    end
    list[#list + 1] = m
end

-- Los títulos del tooltip llevan delante el nivel y a veces un icono: "! [40] Salvar Clarosol"
local function CleanTitle(text)
    text = text:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("^%s+", ""):gsub("^[!%?]%s*", ""):gsub("^%[[^%]]*%]%s*", ""):gsub("%s+$", "")
    return text
end

-- Título de misión del diario que corresponde a la línea, o nil
local function QuestTitleOf(text)
    if questTitles[text] then return text end
    local clean = CleanTitle(text)
    if questTitles[clean] then return clean end
end

-- Nombres de los compañeros de grupo: en el tooltip, su progreso va debajo de su nombre
local function GroupNames()
    if not (IsInGroup and IsInGroup()) then return nil end
    local set = {}
    local prefix = (IsInRaid and IsInRaid()) and "raid" or "party"
    for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
        local name = Plain((UnitName(prefix .. i)))
        if name then set[name] = true end
    end
    return set
end

local function IsGroupName(text, group)
    local clean = CleanTitle(text)
    return group[clean] or group[clean:match("^(.-)%-") or ""] or false
end

local function MatchTooltip(unit, list)
    local lines, hidden, players = TooltipLines(unit)
    local unitName, me = Plain((UnitName(unit))), Plain((UnitName("player")))
    local group = GroupNames()
    local found, progressSeen = false, false
    local quest -- misión cuyo bloque se está leyendo; nil fuera de un bloque propio
    local block -- la misma, aunque se esté leyendo el progreso de otro
    for i = 2, #lines do
        local text = lines[i]
        if players[i] then
            -- el nombre de un jugador, que puede no leerse: solo interesa lo que va debajo del tuyo
            quest = text and me and CleanTitle(text) == me and block or nil
        elseif text then
            local title = QuestTitleOf(text)
            if title then
                found, quest, block = true, title, title
            elseif group and IsGroupName(text, group) then
                quest = nil -- lo que sigue es el progreso de un compañero, no el tuyo
            elseif quest then
                local have, need = text:match("(%d+)%s*/%s*(%d+)")
                if have then
                    progressSeen = true
                    have, need = tonumber(have), tonumber(need)
                    local kind, key = KindOfLine(text, unitName, quest)
                    AddMatch(list, NewMatch(key, kind, have, need, have < need))
                else
                    local pct = text:match("(%d+)%%")
                    if pct then
                        progressSeen = true
                        pct = tonumber(pct)
                        local kind, key = KindOfLine(text, unitName, quest)
                        AddMatch(list, NewMatch(key, kind, nil, nil, pct < 100, pct))
                    end
                end
            end
        end
    end
    return found, progressSeen, hidden
end

local function MatchKillTargets(name, list)
    local lname = name:lower()
    for _, o in ipairs(objectives) do
        if o.kind == "kill" and ContainsWord(o.text, lname) then
            AddMatch(list, NewMatch(o.key, "kill", o.have, o.need, not o.done))
        end
    end
end

local function IsRelated(unit)
    local check = C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest
    local ok, related = pcall(check, unit)
    return ok and Plain(related) == true
end

-- Objetivos de una unidad cuyo tooltip no se puede leer, según QuestChain (opcional)
local retry = false
local RequestRefresh

local function AskQuestChain(unit, list)
    local chain = KovSuite.modules and KovSuite.modules.QuestChain
    local guid = Plain(UnitGUID(unit))
    local level = Plain(UnitLevel(unit))
    local function Is(check) -- estas preguntas las contesta aunque oculte quién es
        local ok, yes = pcall(check, unit)
        return ok and Plain(yes) == true
    end
    local rank = Plain(UnitClassification(unit))
    -- del tooltip se puede ver qué es cada línea, aunque no lo que dice
    local TYPES = Enum and Enum.TooltipDataLineType or {}
    local quests, texts, grouped, lines = 0, {}, false, {}
    local okTip, data = pcall(function() return C_TooltipInfo.GetUnit(unit) end)
    for i, line in ipairs(okTip and data and Plain(data.lines) or {}) do
        local kind = Plain(line.type)
        if kind == nil then -- oculto también: no se cuenta
        elseif kind == TYPES.QuestTitle then quests = quests + 1
        elseif kind == TYPES.QuestPlayer then grouped = true
        elseif kind == TYPES.QuestObjective and line.leftText ~= nil then texts[#texts + 1] = line.leftText end
        lines[i] = ("tipo %s, texto %s"):format(tostring(kind or "oculto"), Plain(line.leftText) and "visible" or "oculto")
    end
    -- en grupo salen también las misiones y las cuentas de los demás, y no se distinguen
    if grouped or (IsInGroup and IsInGroup()) then quests, texts = 0, {} end
    local who = {
        boss = Is(UnitIsBossMob) or Is(UnitIsLieutenant) or rank == "worldboss" or level == -1,
        id = guid and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil,
        name = Plain((UnitName(unit))),
        level = level and level > 0 and level or nil,
        quests = quests > 0 and quests or nil,
    }
    if rank then who.elite = rank == "elite" or rank == "rareelite" or rank == "worldboss" end
    local found, loading
    if chain and chain.UnitObjectives then
        local ok, result, busy = pcall(chain.UnitObjectives, who)
        if ok then found, loading = result, busy else lastError = tostring(result) end
    end
    for _, o in ipairs(found or {}) do
        local match = NewMatch(Key(o.text) .. o.kind, o.kind, o.have, o.need, not o.done)
        if o.open and #texts > 0 then match.raw = texts end -- la cuenta la pone el propio texto del juego
        AddMatch(list, match)
    end
    if #list == 0 and #texts > 0 then
        list[1] = NewMatch("other", "other", nil, nil, true)
        list[1].raw = texts
    end
    if loading and not retry then
        retry = true
        C_Timer.After(2, function()
            retry = false
            RequestRefresh()
        end)
    end
    -- queda guardado, para poder revisarlo fuera del juego
    if Module.db then
        Module.db.hidden = Module.db.hidden or {}
        if Module.db.hidden.instance then Module.db.hidden = {} end -- como se guardaba antes: solo el último
        Module.db.hidden[level or 0] = { place = Plain((GetInstanceInfo())), id = who.id, name = who.name, boss = who.boss, rank = rank,
            power = Plain((UnitPowerType(unit))), chain = chain ~= nil, loading = loading or false, found = #list, lines = lines, quests = quests, raw = list[1] and list[1].raw ~= nil,
            kind = list[1] and list[1].kind, lastError = lastError }
    end
end

-- Enemigos que hacen falta para una misión sin que lo diga su tooltip: p. ej. hay que usar un objeto con ellos
local function UseObjectives(guid)
    local chain = KovSuite.modules and KovSuite.modules.QuestChain
    guid = Plain(guid)
    local id = guid and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
    if not (id and chain and chain.UseObjectives) then return {} end
    local ok, found = pcall(chain.UseObjectives, id)
    if not ok then lastError = tostring(found) return {} end
    return found or {}
end

local function MatchUseTargets(unit, list)
    for _, o in ipairs(UseObjectives(UnitGUID(unit))) do
        local match = NewMatch(Key(o.text), o.kind, o.have, o.need, not o.done)
        match.use = o.use
        AddMatch(list, match)
    end
end

local function HasItem(id) return (C_Item.GetItemCount(id) or 0) > 0 end

-- En el tooltip del enemigo: qué objeto hay que usar con él y para qué
local function AddUseLines(tooltip, data)
    if tooltip ~= GameTooltip or not data or not DB().enabled then return end
    for _, o in ipairs(UseObjectives(data.guid)) do
        if o.use and not o.done then
            local name = C_Item.GetItemNameByID(o.use)
            if not name and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(o.use) end
            -- el texto del diario lleva la cuenta delante o detrás: "2/5 Polvo" o "Polvo: 2/5"
            local goal = o.text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("%s*:?%s*%d+%s*/%s*%d+%s*$", "")
            local count = o.have and o.need and (" (%d/%d)"):format(o.have, o.need) or ""
            tooltip:AddLine(("Usa %s%s%s%s"):format(name or "el objeto de la misión", o.kind == "item" and " para conseguir " or ": ", goal, count),
                0.56, 0.88, 0.54, true)
            if not HasItem(o.use) then tooltip:AddLine("No llevas el objeto en las bolsas", 1, 0.52, 0.44, true) end
        end
    end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
        local ok, err = pcall(AddUseLines, tooltip, data)
        if not ok then lastError = tostring(err) end
    end)
end

local KIND_ORDER = { kill = 1, item = 2, other = 3 }

-- Devuelve la lista de coincidencias de la unidad (vacía si no tiene nada que ver)
local function Evaluate(unit)
    local list = {}
    if not UnitExists(unit) or UnitIsPlayer(unit) then return list end
    local found, progressSeen, hidden = MatchTooltip(unit, list)
    local name = Plain((UnitName(unit)))
    if name then MatchKillTargets(name, list) end
    MatchUseTargets(unit, list)
    -- es de una misión, pero no se ve de qué objetivo: porque el juego lo oculta o porque no lleva
    -- progreso (p. ej. hablar con alguien)
    if #list == 0 and not progressSeen and (found or (hidden or not name) and IsRelated(unit)) then
        AskQuestChain(unit, list)
        if #list == 0 then list[1] = NewMatch("other", "other", nil, nil, true) end
    end
    table.sort(list, function(a, b)
        if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
        return a.key < b.key
    end)
    return list
end

-- Lo que se muestra: los objetivos pendientes; si no queda ninguno, los completos (opcional)
local function Visible(list, showComplete)
    local out = {}
    for _, m in ipairs(list) do if m.pending then out[#out + 1] = m end end
    if #out == 0 and showComplete then return list end
    return out
end

---------------------------------------------------------------------
-- Marcas en las placas: icono + progreso
---------------------------------------------------------------------
local marks = {} -- [placa] = frame

-- anclaje -> punto de la marca, punto de la barra, separación base
local ANCHOR_POINTS = {
    RIGHT  = { "LEFT",   "RIGHT",   2,  0 },
    LEFT   = { "RIGHT",  "LEFT",   -2,  0 },
    TOP    = { "BOTTOM", "TOP",     0,  4 },
    BOTTOM = { "TOP",    "BOTTOM",  0, -4 },
    CENTER = { "CENTER", "CENTER",  0,  0 },
}

local function AnchorFrame(plate)
    local uf = plate.UnitFrame
    return (uf and (uf.healthBar or uf.HealthBar or uf)) or plate
end

-- Marca: fila de iconos con su progreso (se usa en las placas y en la vista previa)
local SEG_GAP = 6 -- separación entre objetivos

local function CreateMark(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.segs, f.n = {}, 0
    return f
end

local function Segment(f, i)
    local s = f.segs[i]
    if not s then
        s = {}
        s.Icon = f:CreateTexture(nil, "OVERLAY")
        s.Text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        s.Text:SetShadowOffset(1, -1)
        -- objeto que hay que usar, delante del icono, y la flecha que los une
        s.Use = f:CreateTexture(nil, "OVERLAY")
        s.Use:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        s.Arrow = f:CreateTexture(nil, "OVERLAY")
        s.Arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        s.fontFile, s.fontSize, s.fontFlags = s.Text:GetFont()
        f.segs[i] = s
    end
    return s
end

-- entries: lista de { kind, text, pending }
-- Líneas del tooltip tal cual, para cuando el juego no deja leer la cuenta: se pueden enseñar, pero no medir
-- ni comparar, así que van aparte y nada se coloca respecto a ellas.
local MAX_RAW = 3

local function SetRaw(f, texts)
    f.raw = f.raw or {}
    f.rawCount = 0
    for i = 1, MAX_RAW do
        local line = f.raw[i]
        if texts and texts[i] ~= nil then
            if not line then
                line = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                line:SetShadowOffset(1, -1)
                line:SetTextColor(1, 0.82, 0)
                line:SetWordWrap(false)
                f.raw[i] = line
            end
            if pcall(line.SetText, line, texts[i]) then
                f.rawCount = i
                line:Show()
            else
                line:Hide()
            end
        elseif line then
            line:Hide()
        end
    end
end

local function SetMarkContent(f, entries)
    local texts
    for _, e in ipairs(entries) do texts = texts or e.raw end
    SetRaw(f, texts)
    for i, e in ipairs(entries) do
        local s = Segment(f, i)
        local icon = (e.kind == "kill" or e.kind == "item") and e.kind or (e.pending and "pending" or "done")
        s.Icon:SetTexture(ICONS[icon])
        if CROPPED[icon] then s.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) else s.Icon:SetTexCoord(0, 1, 0, 1) end
        -- el "?" de misión completa ya es su propio aviso: solo se apagan espada y saco
        s.Icon:SetDesaturated(not e.pending and icon ~= "done")
        s.Icon:Show()
        local use = e.use and e.pending and C_Item.GetItemIconByID(e.use) or nil
        s.Use:SetShown(use ~= nil)
        s.Arrow:SetShown(use ~= nil)
        if use then
            s.Use:SetTexture(use)
            local have = HasItem(e.use)
            s.Use:SetDesaturated(not have) -- en gris si no lo llevas
            s.Use:SetAlpha(have and 1 or 0.7)
        end
        if e.text and not texts then
            s.Text:SetText(e.text)
            if e.pending then s.Text:SetTextColor(1, 0.82, 0) else s.Text:SetTextColor(0.3, 1, 0.3) end
            s.Text:Show()
        else
            s.Text:Hide()
        end
    end
    for i = #entries + 1, #f.segs do
        f.segs[i].Icon:Hide()
        f.segs[i].Text:Hide()
        f.segs[i].Use:Hide()
        f.segs[i].Arrow:Hide()
    end
    f.n = #entries
end

-- Coloca la marca junto a la barra según la configuración
local function PlaceMark(f, bar)
    local db = DB()
    local size = db.size
    local ap = ANCHOR_POINTS[db.anchor] or ANCHOR_POINTS.RIGHT
    local x = 0
    local fontSize = math.max(8, Round(size * 0.6)) -- el texto crece con el icono
    for i = 1, f.n do
        local s = f.segs[i]
        if s.fontFile and s.fontSize ~= fontSize then
            s.Text:SetFont(s.fontFile, fontSize, s.fontFlags or "")
            s.fontSize = fontSize
        end
        if i > 1 then x = x + SEG_GAP end
        if s.Use:IsShown() then
            local arrow = Round(size * 0.6)
            s.Use:SetSize(size, size)
            s.Use:ClearAllPoints()
            s.Use:SetPoint("LEFT", f, "LEFT", x, 0)
            s.Arrow:SetSize(arrow, arrow)
            s.Arrow:ClearAllPoints()
            s.Arrow:SetPoint("LEFT", s.Use, "RIGHT", 1, 0)
            x = x + size + arrow + 2
        end
        s.Icon:SetSize(size, size)
        s.Icon:ClearAllPoints()
        s.Icon:SetPoint("LEFT", f, "LEFT", x, 0)
        x = x + size
        s.Text:ClearAllPoints()
        if s.Text:IsShown() then
            s.Text:SetPoint("LEFT", s.Icon, "RIGHT", 2, 0)
            x = x + 2 + s.Text:GetStringWidth()
        end
    end
    -- las líneas van una debajo de otra, junto al icono y hacia fuera de la barra
    local left, height = db.anchor == "LEFT", 13
    for i = 1, f.rawCount or 0 do
        local line = f.raw[i]
        local y = ((f.rawCount + 1) / 2 - i) * height
        line:ClearAllPoints()
        line:SetWidth(260)
        line:SetJustifyH(left and "RIGHT" or "LEFT")
        if left then line:SetPoint("RIGHT", f, "LEFT", -4, y) else line:SetPoint("LEFT", f, "LEFT", x + 4, y) end
    end
    f:SetSize(math.max(x, 1), size)
    f:ClearAllPoints()
    f:SetPoint(ap[1], bar, ap[2], ap[3] + (db.x or 0), ap[4] + (db.y or 0))
end

local function GetMark(plate)
    local f = marks[plate]
    if f then return f end
    f = CreateMark(plate)
    f:SetFrameLevel(plate:GetFrameLevel() + 10)
    marks[plate] = f
    return f
end

local function LayoutMark(f, plate)
    PlaceMark(f, AnchorFrame(plate))
end

-- Recoloca las marcas visibles sin volver a evaluar las unidades
local function RelayoutAll()
    for plate, f in pairs(marks) do
        if f:IsShown() then pcall(LayoutMark, f, plate) end
    end
end

local function HidePlate(plate)
    local f = plate and marks[plate]
    if f then f:Hide() end
end

---------------------------------------------------------------------
-- Marca de los jefes
---------------------------------------------------------------------
local bossMarks = {} -- [placa] = frame

-- Los cuatro lados del borde dorado: dos esquinas de cada uno, respecto a la barra de vida
local BORDER = {
    { "BOTTOMLEFT", "TOPLEFT", -3, 0, "TOPRIGHT", "TOPRIGHT", 3, 3 },
    { "TOPLEFT", "BOTTOMLEFT", -3, 0, "BOTTOMRIGHT", "BOTTOMRIGHT", 3, -3 },
    { "TOPRIGHT", "TOPLEFT", 0, 0, "BOTTOMLEFT", "BOTTOMLEFT", -3, 0 },
    { "TOPLEFT", "TOPRIGHT", 0, 0, "BOTTOMRIGHT", "BOTTOMRIGHT", 3, 0 },
}

-- Cartel «JEFE», flecha que sube y baja y borde de la barra
local function CreateBossMark(plate)
    local f = CreateFrame("Frame", nil, plate)
    f:SetFrameLevel(plate:GetFrameLevel() + 11)
    f:SetSize(84, 28)
    f.Edge = f:CreateTexture(nil, "BACKGROUND")
    f.Edge:SetAllPoints()
    f.Edge:SetColorTexture(1, 0.83, 0.35, 1)
    f.Back = f:CreateTexture(nil, "BORDER")
    f.Back:SetPoint("TOPLEFT", 2, -2)
    f.Back:SetPoint("BOTTOMRIGHT", -2, 2)
    f.Back:SetColorTexture(0.10, 0.06, 0.02, 1)
    f.Text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.Text:SetPoint("CENTER")
    f.Text:SetText("JEFE")
    f.Arrow = f:CreateTexture(nil, "OVERLAY")
    f.Arrow:SetTexture("Interface\\AddOns\\KovSuite_QuestPlates\\Media\\Arrow")
    f.Arrow:SetSize(42, 42)
    f.Arrow:SetRotation(math.pi) -- hacia abajo
    f.Arrow:SetVertexColor(1, 0.79, 0.20)
    f.Border = {}
    for k = 1, 4 do
        f.Border[k] = f:CreateTexture(nil, "OVERLAY")
        f.Border[k]:SetColorTexture(1, 0.83, 0.35, 1)
    end
    local clock = 0
    f:SetScript("OnUpdate", function(_, dt)
        clock = clock + dt
        f.Arrow:SetPoint("BOTTOM", f, "TOP", 0, 2 + math.abs(math.sin(clock * 3.5)) * 12)
    end)
    bossMarks[plate] = f
    return f
end

-- Por qué se considera jefe, o nil. El nivel "??" no sirve: también sale en enemigos normales muy superiores a ti.
local function BossReason(unit, plate)
    local function Is(check)
        local ok, yes = pcall(check, unit)
        return ok and Plain(yes) == true
    end
    if ns.IsAimed(plate) then return "macro" end
    if Is(UnitIsBossMob) then return "jefe" end
    if Is(UnitIsLieutenant) then return "lugarteniente" end
    if Plain(UnitClassification(unit)) == "worldboss" then return "jefe de banda" end
    for i = 1, 5 do -- los del combate en curso, según el juego
        local ok, other = pcall(C_NamePlate.GetNamePlateForUnit, "boss" .. i)
        if ok and other and other == plate then return "combate" end
    end
end

local function HideBoss(plate)
    local f = plate and bossMarks[plate]
    if f then f:Hide() end
end

local function UpdateBoss(unit, plate)
    local db = DB()
    local _, kind = GetInstanceInfo()
    local reason = db.enabled and db.bosses and (kind == "party" or kind == "raid") and BossReason(unit, plate)
    if not reason then HideBoss(plate) return end
    local f = bossMarks[plate] or CreateBossMark(plate)
    local bar = AnchorFrame(plate)
    f:ClearAllPoints()
    -- por encima del nombre y, si está ahí, de la marca de misión
    f:SetPoint("BOTTOM", bar, "TOP", 0, 18 + (db.anchor == "TOP" and db.size + 6 or 0))
    for k, side in ipairs(f.Border) do
        local e = BORDER[k]
        side:ClearAllPoints()
        side:SetPoint(e[1], bar, e[2], e[3], e[4])
        side:SetPoint(e[5], bar, e[6], e[7], e[8])
    end
    f:Show()
    if Module.db then -- para poder revisarlo fuera del juego
        Module.db.bossSeen = Module.db.bossSeen or {}
        local place = Plain((GetInstanceInfo())) or "?"
        Module.db.bossSeen[place .. " " .. tostring(Plain(UnitLevel(unit)) or "?")] = reason
    end
end

local function UpdateUnit(unit)
    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if not plate then return end -- placa protegida (p. ej. aliados en mazmorras)
    local okBoss, bossError = pcall(UpdateBoss, unit, plate)
    if not okBoss then lastError = tostring(bossError) end
    local db = DB()
    local entries = db.enabled and Visible(Evaluate(unit), db.showComplete) or {}
    if #entries == 0 then
        HidePlate(plate)
        return
    end
    local f = GetMark(plate)
    SetMarkContent(f, entries)
    LayoutMark(f, plate)
    f:Show()
end

local function SafeUpdate(unit)
    local ok, err = pcall(UpdateUnit, unit)
    if not ok then lastError = tostring(err) end
end

local function UpdateAll()
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if unit then SafeUpdate(unit) else HidePlate(plate) HideBoss(plate) end
    end
end

ns.Module, ns.DB, ns.Plain, ns.Print, ns.UpdateAll = Module, DB, Plain, Print, UpdateAll

local refreshPending = false
function RequestRefresh()
    if refreshPending then return end
    refreshPending = true
    C_Timer.After(0.2, function()
        refreshPending = false
        ScanQuestLog()
        UpdateAll()
    end)
end

---------------------------------------------------------------------
-- Panel de configuración: placa de ejemplo con arrastrar y soltar
---------------------------------------------------------------------
local panel, category, SyncPanel, RefreshPanel
local syncing = false
local SNAP = 6 -- distancia (px) a la que la marca se pega a su posición base

local ANCHOR_NAMES = {
    RIGHT = "derecha", LEFT = "izquierda", TOP = "arriba", BOTTOM = "abajo", CENTER = "centro",
}

-- Medidas de una placa real, en píxeles de pantalla, para que la vista previa coincida:
-- { w, h = barra de vida, scale = escala efectiva de la placa (la de la marca) }.
-- Se recuerda la última medida por si al abrir el panel no hay placas a la vista.
local realPlate

local function MeasureRealPlate()
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local bar = AnchorFrame(plate)
        -- el juego puede ocultar las medidas de las placas: entonces no se pueden usar
        local w, h = bar:GetSize()
        w, h = Plain(w), Plain(h)
        local s, scale = Plain(bar:GetEffectiveScale()), Plain(plate:GetEffectiveScale())
        if w and h and s and scale and w > 10 and h > 2 then
            realPlate = { w = w * s, h = h * s, scale = scale }
            return true
        end
    end
    return false
end

-- Calcula anclaje y desplazamiento a partir de dónde está la marca respecto a la barra.
-- Se trabaja en píxeles de pantalla y el resultado se da en unidades de la marca,
-- que son las que usa SetPoint, aunque marca y barra tengan escalas distintas.
-- Sin Mayús, cada eje se pega a la posición base si está a menos de SNAP píxeles.
-- clamped = true si la marca está más lejos de lo que permite OFFSET_MAX.
local function FromDrop(mark, bar, free)
    local ml, mr, mt, mb = mark:GetLeft(), mark:GetRight(), mark:GetTop(), mark:GetBottom()
    local bl, br, bt, bb = bar:GetLeft(), bar:GetRight(), bar:GetTop(), bar:GetBottom()
    if not (ml and bl) then return end
    local ms, bs = mark:GetEffectiveScale(), bar:GetEffectiveScale()
    ml, mr, mt, mb = ml * ms, mr * ms, mt * ms, mb * ms
    bl, br, bt, bb = bl * bs, br * bs, bt * bs, bb * bs
    local mx, my = (ml + mr) / 2, (mt + mb) / 2
    local bx, by = (bl + br) / 2, (bt + bb) / 2
    local anchor, x, y
    if mx > br then
        anchor, x, y = "RIGHT", (ml - br) / ms - 2, (my - by) / ms
    elseif mx < bl then
        anchor, x, y = "LEFT", (mr - bl) / ms + 2, (my - by) / ms
    elseif my > bt then
        anchor, x, y = "TOP", (mx - bx) / ms, (mb - bt) / ms - 4
    elseif my < bb then
        anchor, x, y = "BOTTOM", (mx - bx) / ms, (mt - bb) / ms + 4
    else
        anchor, x, y = "CENTER", (mx - bx) / ms, (my - by) / ms
    end
    x, y = Round(x), Round(y)
    local snapped = false
    if not free then
        if math.abs(x) <= SNAP then x = 0 end
        if math.abs(y) <= SNAP then y = 0 end
        snapped = (x == 0 and y == 0)
    end
    local cx, cy = Clamp(x, -OFFSET_MAX, OFFSET_MAX), Clamp(y, -OFFSET_MAX, OFFSET_MAX)
    return anchor, cx, cy, snapped, (cx ~= x or cy ~= y)
end

local function MakeCheck(parent, text, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    local lbl = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    lbl:SetText(text)
    cb:SetScript("OnClick", function(self) onClick(self:GetChecked() and true or false) end)
    return cb
end

local function MakeSlider(parent, label, minV, maxV, onChange)
    local ok, s = pcall(CreateFrame, "Slider", nil, parent, "OptionsSliderTemplate")
    if not ok or not s then
        s = CreateFrame("Slider", nil, parent)
        s:SetOrientation("HORIZONTAL")
        s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
        local bg = s:CreateTexture(nil, "BACKGROUND")
        bg:SetColorTexture(0.15, 0.15, 0.15, 0.9)
        bg:SetPoint("LEFT"); bg:SetPoint("RIGHT"); bg:SetHeight(6)
    end
    -- textos propios del template (si los tiene): se usan los nuestros
    for _, k in ipairs({ "Low", "High", "Text" }) do if s[k] then s[k]:SetText("") end end
    s:SetSize(200, 16)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(1)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    s.Label = s:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    s.Label:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 3)
    s.Label:SetText(label)
    s.Value = s:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    s.Value:SetPoint("LEFT", s, "RIGHT", 8, 0)
    s:SetScript("OnValueChanged", function(self, v)
        v = Round(v)
        self.Value:SetText(v)
        if not syncing then onChange(v) end
    end)
    return s
end

local function BuildOptions()
    panel = CreateFrame("Frame")
    panel.name = "KovSuite Quest Plates"

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("KovSuite Quest Plates")

    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    sub:SetText("Arrastra la marca a donde quieras. Se pega a los lados de la barra; mantén Mayús para colocarla libre.")

    -- Zona de la vista previa
    local stage = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    stage:SetPoint("TOPLEFT", 16, -62)
    stage:SetSize(420, 170)
    if stage.SetBackdrop then
        stage:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        stage:SetBackdropColor(0.05, 0.05, 0.08, 0.9)
    end

    -- Placa de ejemplo: nombre + barra de vida
    local bar = CreateFrame("StatusBar", nil, stage)
    bar:SetSize(120, 12)
    bar:SetPoint("CENTER", 0, -6)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetStatusBarColor(0.85, 0.1, 0.1)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0.7)
    local bbg = bar:CreateTexture(nil, "BACKGROUND")
    bbg:SetPoint("TOPLEFT", -1, 1); bbg:SetPoint("BOTTOMRIGHT", 1, -1)
    bbg:SetColorTexture(0, 0, 0, 0.85)
    local name = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    name:SetPoint("BOTTOM", bar, "TOP", 0, 3)
    name:SetText("Alimaña kóbold")

    -- Guía verde del lado al que se pegará
    local guide = stage:CreateTexture(nil, "ARTWORK")
    guide:SetColorTexture(0.2, 1, 0.2, 0.8)
    guide:Hide()
    local function ShowGuide(anchor)
        guide:ClearAllPoints()
        local gw, gh = bar:GetWidth() + 10, bar:GetHeight() + 6
        if anchor == "RIGHT" or anchor == "LEFT" then
            guide:SetSize(2, gh)
            guide:SetPoint("CENTER", bar, anchor, 0, 0)
        elseif anchor == "TOP" or anchor == "BOTTOM" then
            guide:SetSize(gw, 2)
            guide:SetPoint("CENTER", bar, anchor, 0, 0)
        else
            guide:SetSize(gw, gh)
            guide:SetPoint("CENTER", bar, "CENTER")
            guide:SetColorTexture(0.2, 1, 0.2, 0.25)
            guide:Show()
            return
        end
        guide:SetColorTexture(0.2, 1, 0.2, 0.8)
        guide:Show()
    end

    local KILL = { kind = "kill", text = "2/8", pending = true }
    local LOOT = { kind = "item", text = "5/25", pending = true }
    local TALK = { kind = "other", pending = true }
    local preview = { entries = { KILL, LOOT } }

    -- Fantasma: muestra dónde quedará la marca al soltarla
    local ghost = CreateMark(stage)
    ghost:SetAlpha(0.4)
    ghost:Hide()

    local mark = CreateMark(stage)
    mark:SetFrameLevel(stage:GetFrameLevel() + 5)
    mark:EnableMouse(true)
    mark:SetMovable(true)
    mark:SetClampedToScreen(true)
    mark:RegisterForDrag("LeftButton")
    local hl = mark:CreateTexture(nil, "BACKGROUND")
    hl:SetPoint("TOPLEFT", -2, 2); hl:SetPoint("BOTTOMRIGHT", 2, -2)
    hl:SetColorTexture(1, 1, 1, 0.12)
    hl:Hide()
    mark:SetScript("OnEnter", function(self)
        hl:Show()
        SetCursor("UI_MOVE_CURSOR")
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Arrástrame")
        GameTooltip:AddLine("Mayús: colocar sin pegarse a la barra.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    mark:SetScript("OnLeave", function()
        hl:Hide()
        ResetCursor()
        GameTooltip:Hide()
    end)

    -- Texto de estado: escala de la vista previa y aviso de límite
    local scaleText = stage:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    scaleText:SetPoint("TOPRIGHT", -10, -10)
    local limitText = stage:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
    limitText:SetPoint("TOP", stage, "TOP", 0, -10)
    limitText:SetText(("Límite: %d px desde la barra"):format(OFFSET_MAX))
    limitText:Hide()

    -- Ajusta la barra de ejemplo y la escala de la marca a las de una placa real
    local function ApplyScale()
        local se = stage:GetEffectiveScale()
        if realPlate then
            bar:SetSize(realPlate.w / se, realPlate.h / se)
            mark:SetScale(realPlate.scale / se)
            ghost:SetScale(realPlate.scale / se)
            scaleText:SetText("Tamaño real de tus placas")
        else
            bar:SetSize(120, 12)
            mark:SetScale(1)
            ghost:SetScale(1)
            scaleText:SetText("Sin placas a la vista: tamaño aproximado")
        end
    end

    local function Refresh()
        ApplyScale()
        SetMarkContent(mark, preview.entries)
        PlaceMark(mark, bar)
        RelayoutAll()
    end

    local function OnDragUpdate(self)
        local db = Module.db
        if not db then return end
        local anchor, x, y, snapped, clamped = FromDrop(self, bar, IsShiftKeyDown())
        if not anchor then return end
        db.anchor, db.x, db.y = anchor, x, y
        -- el fantasma marca dónde quedará al soltar (ya recortado al límite)
        SetMarkContent(ghost, preview.entries)
        PlaceMark(ghost, bar)
        ghost:Show()
        ghost:SetAlpha(clamped and 0.7 or 0.4)
        limitText:SetShown(clamped)
        if snapped then ShowGuide(anchor) else guide:Hide() end
        RelayoutAll()
        SyncPanel()
    end

    mark:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:StartMoving()
        self:SetScript("OnUpdate", OnDragUpdate)
    end)
    mark:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self:SetScript("OnUpdate", nil)
        OnDragUpdate(self)
        ghost:Hide()
        guide:Hide()
        limitText:Hide()
        Refresh()
    end)

    -- Selector de lo que muestra la vista previa
    local kinds = {
        { entries = { KILL, LOOT }, icons = { ICONS.kill, ICONS.item }, tip = "Matar y saquear" },
        { entries = { KILL },       icons = { ICONS.kill },             tip = "Matar" },
        { entries = { LOOT },       icons = { ICONS.item },             tip = "Conseguir objeto" },
        { entries = { TALK },       icons = { ICONS.pending },          tip = "Otro objetivo" },
    }
    local kindButtons = {}
    local bx = 10
    for i, k in ipairs(kinds) do
        local b = CreateFrame("Button", nil, stage)
        b:SetSize(20 * #k.icons, 20)
        b:SetPoint("BOTTOMLEFT", bx, 10)
        bx = bx + 20 * #k.icons + 6
        for j, icon in ipairs(k.icons) do
            local t = b:CreateTexture(nil, "ARTWORK")
            t:SetSize(20, 20)
            t:SetPoint("LEFT", (j - 1) * 20, 0)
            t:SetTexture(icon)
            if icon ~= ICONS.pending then t:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
        end
        b:SetScript("OnClick", function()
            preview.entries = k.entries
            for _, o in ipairs(kindButtons) do o:SetAlpha(o == b and 1 or 0.4) end
            Refresh()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Vista previa: " .. k.tip)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetAlpha(i == 1 and 1 or 0.4)
        kindButtons[i] = b
    end

    local anchorText = stage:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    anchorText:SetPoint("BOTTOMRIGHT", -10, 12)

    -- Controles
    local function Set(key, v)
        local db = Module.db
        if not db then return end
        db[key] = v
        Refresh()
        SyncPanel()
    end

    local sSize = MakeSlider(panel, "Tamaño del icono", SIZE_MIN, SIZE_MAX, function(v) Set("size", v) end)
    sSize:SetPoint("TOPLEFT", stage, "BOTTOMLEFT", 4, -26)
    local sX = MakeSlider(panel, "Desplazamiento horizontal (X)", -OFFSET_MAX, OFFSET_MAX, function(v) Set("x", v) end)
    sX:SetPoint("TOPLEFT", sSize, "BOTTOMLEFT", 0, -30)
    local sY = MakeSlider(panel, "Desplazamiento vertical (Y)", -OFFSET_MAX, OFFSET_MAX, function(v) Set("y", v) end)
    sY:SetPoint("TOPLEFT", sX, "BOTTOMLEFT", 0, -30)

    local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    reset:SetSize(160, 24)
    reset:SetPoint("TOPLEFT", sY, "BOTTOMLEFT", -4, -20)
    reset:SetText("Restablecer posición")
    reset:SetScript("OnClick", function()
        local db = Module.db
        if not db then return end
        db.anchor, db.x, db.y = DEFAULTS.anchor, 0, 0 -- el tamaño se queda como esté
        Refresh()
        SyncPanel()
    end)

    local cbOn = MakeCheck(panel, "Activado", function(v)
        if Module.db then Module.db.enabled = v end
        UpdateAll()
    end)
    cbOn:SetPoint("TOPLEFT", stage, "BOTTOMLEFT", 290, -20)
    local cbDone = MakeCheck(panel, "Marcar también misiones completas", function(v)
        if Module.db then Module.db.showComplete = v end
        UpdateAll()
    end)
    cbDone:SetPoint("TOPLEFT", cbOn, "BOTTOMLEFT", 0, -4)
    local cbBoss = MakeCheck(panel, "Marcar a los jefes de mazmorra", function(v)
        if Module.db then Module.db.bosses = v end
        UpdateAll()
    end)
    cbBoss:SetPoint("TOPLEFT", cbDone, "BOTTOMLEFT", 0, -4)

    SyncPanel = function()
        local db = DB()
        syncing = true
        sSize:SetValue(db.size)
        sX:SetValue(db.x or 0)
        sY:SetValue(db.y or 0)
        syncing = false
        sSize.Value:SetText(db.size)
        sX.Value:SetText(db.x or 0)
        sY.Value:SetText(db.y or 0)
        cbOn:SetChecked(db.enabled)
        cbDone:SetChecked(db.showComplete)
        cbBoss:SetChecked(db.bosses)
        anchorText:SetText("Anclaje: |cffffffff" .. (ANCHOR_NAMES[db.anchor] or db.anchor) .. "|r")
    end

    -- Medir una placa es solo un extra: si falla, el panel se rellena igual
    local function Fill()
        local ok, err = pcall(MeasureRealPlate)
        if not ok then realPlate, lastError = nil, tostring(err) end
        SyncPanel()
        Refresh()
    end
    panel:SetScript("OnShow", Fill)
    Fill() -- ya relleno, por si el juego no avisa la primera vez que se abre

    -- Para los comandos /kqp: refleja los cambios si el panel está abierto
    RefreshPanel = function()
        if panel:IsShown() then
            SyncPanel()
            Refresh()
        end
    end

    if Settings and Settings.RegisterCanvasLayoutCategory then
        category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
        Settings.RegisterAddOnCategory(category)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

local function OpenOptions()
    if not panel then
        Print("|cffff3333el panel de configuración no se pudo crear:|r " .. tostring(panelError))
        return
    end
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(panel)
        InterfaceOptionsFrame_OpenToCategory(panel)
    end
end

---------------------------------------------------------------------
-- Eventos
---------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "PLAYER_LOGIN" then
        -- migración: la nueva disposición va a la derecha con icono más pequeño
        local db = Module.db
        if db and (db.layout or 0) < LAYOUT_VERSION then
            db.anchor, db.size, db.layout = "RIGHT", 16, LAYOUT_VERSION
        end
        local ok, err = pcall(BuildOptions)
        if not ok then
            -- un panel a medio crear no sirve: se descarta para que /kqp config avise del error
            if panel then panel:Hide() end
            panel, category, SyncPanel, RefreshPanel = nil, nil, nil, nil
            panelError = tostring(err)
        end
        ScanQuestLog()
        self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
        self:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
        self:RegisterEvent("QUEST_LOG_UPDATE")
        self:RegisterEvent("QUEST_ACCEPTED")
        self:RegisterEvent("QUEST_REMOVED")
        self:RegisterEvent("BAG_UPDATE_DELAYED") -- por si coges o pierdes el objeto que hay que usar
        self:RegisterUnitEvent("UNIT_QUEST_LOG_CHANGED", "player")
        pcall(self.RegisterEvent, self, "INSTANCE_ENCOUNTER_ENGAGE_UNIT") -- empieza el combate con un jefe
        UpdateAll()
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        SafeUpdate(arg1)
        pcall(ns.LogUnit, arg1)
        -- los datos de misión del tooltip pueden tardar un instante en llegar
        C_Timer.After(0.5, function()
            if UnitExists(arg1) then SafeUpdate(arg1) end
        end)
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local plate = C_NamePlate.GetNamePlateForUnit(arg1)
        HidePlate(plate)
        HideBoss(plate)
    else
        RequestRefresh()
    end
end)

---------------------------------------------------------------------
-- Comando /kqp
---------------------------------------------------------------------
local ANCHORS = {
    izquierda = "LEFT", left = "LEFT", derecha = "RIGHT", right = "RIGHT",
    arriba = "TOP", top = "TOP", abajo = "BOTTOM", bottom = "BOTTOM", centro = "CENTER", center = "CENTER",
}

local function ShowHelp()
    local db = DB()
    Print(("estado: %s · tamaño: %d · posición: %s · completas: %s"):format(
        db.enabled and "|cff33ff33activo|r" or "|cffff3333desactivado|r",
        db.size, db.anchor, db.showComplete and "sí" or "no"))
    print("  /kqp config - panel de configuración (arrastrar y soltar)")
    print("  /kqp on | off - activar o desactivar")
    print("  /kqp tamaño <10-48> - tamaño del icono")
    print("  /kqp posición izquierda | derecha | arriba | abajo | centro")
    print("  /kqp completas - marcar también misiones ya completas (sí/no)")
    print("  /kqp jefes - marcar a los jefes de mazmorras y bandas (sí/no)")
    print("  /kqp macro - crea la macro KovJefe, que busca al jefe y lo marca")
    print("  /kqp minimapa - botón del minimapa (sí/no)")
    print("  /kqp debug - diagnóstico sobre tu objetivo actual")
end

local function Describe(list)
    if #list == 0 then return "nada" end
    local parts = {}
    for _, m in ipairs(list) do
        parts[#parts + 1] = ("%s %s%s"):format(m.kind, m.text or "", m.pending and "" or " (completo)")
    end
    return table.concat(parts, ", ")
end

local BUTTON = {
    name = "KovSuiteQuestPlatesMinimapButton", show = "minimap", angle = "minimapAngle",
    icon = ICONS.kill, title = "KovSuite Placas de misión",
    text = "Iconos de misión y marca de los jefes en las placas de nombre.",
    click = "abrir la configuración", db = DB,
    onClick = function()
        -- en combate, el juego no deja a los addons abrir las opciones
        if InCombatLockdown() then return Print("la configuración se puede abrir al salir de combate") end
        OpenOptions()
    end,
}

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function() KovSuite:UpdateMinimapButton(BUTTON) end)

SLASH_KOVSUITEQP1 = "/kqp"
SlashCmdList.KOVSUITEQP = function(msg)
    local db = Module.db
    if not db then Print("aún no se ha cargado la configuración") return end
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")

    if cmd == "config" or cmd == "opciones" then
        OpenOptions()
    elseif cmd == "on" or cmd == "off" then
        db.enabled = (cmd == "on")
        UpdateAll()
        if RefreshPanel then RefreshPanel() end
        ShowHelp()
    elseif cmd == "tamaño" or cmd == "tamano" or cmd == "size" then
        local n = tonumber(arg)
        if n and n >= SIZE_MIN and n <= SIZE_MAX then
            db.size = math.floor(n)
            UpdateAll()
            if RefreshPanel then RefreshPanel() end
            Print("tamaño: " .. db.size)
        else
            Print(("indica un tamaño entre %d y %d, por ejemplo /kqp tamaño 16"):format(SIZE_MIN, SIZE_MAX))
        end
    elseif cmd == "posición" or cmd == "posicion" or cmd == "pos" then
        local a = ANCHORS[arg]
        if a then
            db.anchor, db.x, db.y = a, 0, 0
            UpdateAll()
            if RefreshPanel then RefreshPanel() end
            Print("posición: " .. arg)
        else
            Print("usa: /kqp posición izquierda | derecha | arriba | abajo | centro")
        end
    elseif cmd == "minimapa" then
        Print(KovSuite:ToggleMinimapButton(BUTTON, "/kqp minimapa"))
    elseif cmd == "completas" then
        db.showComplete = not db.showComplete
        UpdateAll()
        if RefreshPanel then RefreshPanel() end
        Print("marcar misiones completas: " .. (db.showComplete and "sí" or "no"))
    elseif cmd == "macro" then
        ns.CreateBossMacro()
    elseif cmd == "visto" then -- lo llama la macro
        ns.BossSeen()
    elseif cmd == "jefes" then
        db.bosses = not db.bosses
        UpdateAll()
        if RefreshPanel then RefreshPanel() end
        Print("marcar a los jefes: " .. (db.bosses and "sí" or "no"))
    elseif cmd == "debug" then
        ScanQuestLog()
        local nTitles, nKill, nItem = 0, 0, 0
        for _ in pairs(questTitles) do nTitles = nTitles + 1 end
        for _, o in ipairs(objectives) do
            if o.kind == "kill" then nKill = nKill + 1 elseif o.kind == "item" then nItem = nItem + 1 end
        end
        Print(("misiones: %d · objetivos de matar: %d · de objetos: %d · placas visibles: %d"):format(
            nTitles, nKill, nItem, #C_NamePlate.GetNamePlates()))
        if UnitExists("target") then
            local fromTip, fromLog = {}, {}
            local name = Plain((UnitName("target")))
            local ok, found, _, hidden = pcall(MatchTooltip, "target", fromTip)
            if name then MatchKillTargets(name, fromLog) end
            -- queda guardado, para poder revisarlo fuera del juego
            db.report = {
                instance = Plain((GetInstanceInfo())), nameHidden = name == nil, tooltipHidden = ok and hidden or false,
                tooltipError = not ok and tostring(found) or nil, related = IsRelated("target"),
                titles = nTitles, kill = nKill, item = nItem, result = Describe(Evaluate("target")), lastError = lastError,
            }
            Print(("nombre oculto: %s · tooltip oculto: %s · el juego dice que es de una misión: %s"):format(
                name and "no" or "sí", ok and hidden and "sí" or "no", IsRelated("target") and "sí" or "no"))
            Print(("objetivo '%s': tooltip=%s · objetivo de matar=%s · resultado=%s"):format(
                name or "?", Describe(fromTip), Describe(fromLog), Describe(Evaluate("target"))))
            Print("¿es un jefe?: " .. (BossReason("target", C_NamePlate.GetNamePlateForUnit("target")) or "no")
                .. " · clase: " .. tostring(Plain(UnitClassification("target")) or "oculta"))
            for i, line in ipairs(TooltipLines("target")) do
                if i > 1 and line then
                    print("   ", line, QuestTitleOf(line) and "|cff33ff33<- misión|r" or "")
                end
            end
        else
            Print("selecciona una unidad para ver por qué se marca o no")
        end
        if lastError then Print("|cffff3333último error:|r " .. lastError) end
        if panelError then Print("|cffff3333error del panel:|r " .. panelError) end
    else
        ShowHelp()
    end
end
