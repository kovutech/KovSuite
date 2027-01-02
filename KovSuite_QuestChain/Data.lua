-- KovSuite - Quest Chain: datos y lógica
-- Lee las misiones de QuestieDB (addon aparte, sin copiar sus datos) y calcula en qué
-- estado está cada una para este personaje, qué le falta y qué cadena hay que seguir.

local ADDON_NAME, ns = ...

local DEFAULTS = {
    hideDone = false, onlyMine = true, hideComplete = false,
    minimap = true, minimapAngle = 200, dungeonMinimap = true, dungeonMinimapAngle = 225, scale = 1,
    floatSound = true, -- sonido al coger una misión de la lista flotante
    arrow = true, -- flecha hacia el paso actual de la lista flotante; su sitio va en arrowPos, y su aspecto, en arrowColor y arrowAlpha
    floatMark = false, -- si además se marca cada paso en Zygor, TomTom o el mapa
    float = false, -- lista flotante; su mazmorra, su sitio y su alto van en floatDungeon, floatPos y floatHeight
    floatView = "goal", -- cómo se ve: "goal", "classic" o "path" (Options.lua)
    readyAlert = true, -- ventana y sonido al poder entrar en la mazmorra de la lista flotante (Ready.lua)
    group = true, -- en grupo, compartir el progreso y enseñar el de los demás (Group.lua)
}
local Module = KovSuite:RegisterModule("QuestChain", DEFAULTS)
ns.Module = Module
function ns.DB() return Module.db or DEFAULTS end

ns.PREFIX = "|cff33ff99KovSuite QuestChain|r:"
function ns.Print(msg) print(ns.PREFIX .. " " .. msg) end

local CONTRACT = 6      -- versión de la API de QuestieDB para la que está escrito
local INDEX_MS = 6      -- tiempo máximo por fotograma mientras se prepara la lista
local floor = math.floor

local lib, Q, N, O, I   -- QuestieDB y sus tablas de misiones, NPC, objetos del mundo e ítems

---------------------------------------------------------------------
-- Textos
---------------------------------------------------------------------
local ACCENTS = {
    ["á"] = "a", ["é"] = "e", ["í"] = "i", ["ó"] = "o", ["ú"] = "u", ["ü"] = "u", ["ñ"] = "n",
    ["Á"] = "a", ["É"] = "e", ["Í"] = "i", ["Ó"] = "o", ["Ú"] = "u", ["Ü"] = "u", ["Ñ"] = "n",
}

-- Minúsculas y sin tildes, para que "corazon" encuentre "corazón"
function ns.Normalize(text)
    text = (text or ""):gsub("\195[\128-\191]", ACCENTS)
    return text:lower()
end

local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
end

---------------------------------------------------------------------
-- Zonas: QuestieDB usa IDs de área y el juego IDs de mapa
---------------------------------------------------------------------
local areaToMap, areaToParent = {}, {}

local function LoadZones()
    local support = lib.Support and Safe(lib.Support.Get, "ZoneDB")
    local private = support and support.private
    if type(private) ~= "table" then return end
    local function Merge(target, source)
        if type(source) == "string" then
            local fn = loadstring(source)
            source = fn and Safe(fn)
        end
        if type(source) ~= "table" then return end
        for k, v in pairs(source) do target[k] = v end
    end
    Merge(areaToMap, private.areaIdToUiMapId)
    Merge(areaToMap, private.areaIdToUiMapIdOverride)
    Merge(areaToParent, private.subZoneToParentZone)
    Merge(areaToParent, private.subZoneToParentZoneOverride)
end

local function MapOfArea(area)
    if type(area) ~= "number" or area <= 0 then return nil end
    local map = areaToMap[area]
    if not map and areaToParent[area] then map = areaToMap[areaToParent[area]] end
    return map and map > 0 and map or nil
end

function ns.MapName(map)
    local info = map and C_Map and Safe(C_Map.GetMapInfo, map)
    return info and info.name or nil
end

local function AreaName(area)
    if type(area) ~= "number" or area <= 0 then return nil end
    local name = C_Map and Safe(C_Map.GetAreaInfo, area)
    if name and name ~= "" then return name end
    return ns.MapName(MapOfArea(area))
end

function ns.PlayerMap()
    return C_Map and Safe(C_Map.GetBestMapForUnit, "player")
end

---------------------------------------------------------------------
-- Índice: una entrada por misión { id, name, norm, level, req, maps, mine }
---------------------------------------------------------------------
local index, byID, mapCount = {}, {}, {}
ns.ready, ns.progress = false, 0

local JUNK = { "<NYI>", "<TXT>", "<UNUSED>", "^REUSE ?ME$" }
local function IsJunk(name)
    for _, pattern in ipairs(JUNK) do
        if name:find(pattern) then return true end
    end
    return false
end

-- Están en los datos, pero no en el juego: no consta nadie que las dé, y Questie también las descarta.
-- Si alguna llega a estar en el diario, sale igualmente, como las que no constan en los datos.
local UNUSED = {
    [94969] = true, [95056] = true, -- Krol'dok No More! (Alianza y Horda)
    -- de la Temporada de Descubrimiento
    [78916] = true, [78917] = true, -- The Heart of the Void (Cavernas de Brazanegra; Alianza y Horda)
    [80324] = true, [80325] = true, -- The Mad King (Gnomeregan; Alianza y Horda)
    [84555] = true, -- Nostro's Compendium (La Masacre)
    [1318] = true, -- Unfinished Gordok Business (La Masacre): repetida, la buena es la 7703
}

local playerRace, playerClass, playerSide

local function HasMask(mask, flag)
    -- sin bit.band: las razas nuevas de Forever pasan de 32 bits
    if not mask or mask == 0 or not flag then return true end
    return floor(mask / flag) % 2 == 1
end

local function ReadPlayer()
    local _, _, raceID = UnitRace("player")
    local _, _, classID = UnitClass("player")
    local masks = lib.Enum and lib.Enum.raceMaskById
    playerRace = masks and raceID and masks[raceID]
    playerClass = classID and 2 ^ (classID - 1)
    local faction = UnitFactionGroup("player")
    playerSide = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
end

local function IsMine(id)
    return HasMask(Q.Get(id, "requiredRaces"), playerRace) and HasMask(Q.Get(id, "requiredClasses"), playerClass)
end

local function AddToIndex(id)
    if UNUSED[id] then return end
    local name = Q.Get(id, "name")
    if not name or name == "" or IsJunk(name) then return end
    local entry = {
        id = id, name = name, norm = ns.Normalize(name),
        level = Q.Get(id, "questLevel") or 0, req = Q.Get(id, "requiredLevel") or 0,
        mine = IsMine(id), maps = {}, area = Q.Get(id, "zoneOrSort"),
        repeatable = (Q.Get(id, "specialFlags") or 0) % 2 == 1,
    }
    local function AddMap(area)
        local map = MapOfArea(area)
        if map and not entry.maps[map] then
            entry.maps[map] = true
            mapCount[map] = (mapCount[map] or 0) + 1
        end
    end
    AddMap(entry.area)
    -- también cuenta la zona de quien la da (misiones de clase, de profesión, de otra zona…)
    local from = Q.Get(id, "startedBy") or {}
    for _, npc in pairs(from[1] or {}) do AddMap(N.Get(npc, "zoneID")) end
    for _, object in pairs(from[2] or {}) do AddMap(O.Get(object, "zoneID")) end
    index[#index + 1] = entry
    byID[id] = entry
end

local builder = CreateFrame("Frame")
builder:Hide()

local function BuildIndex()
    local ids = Q.GetAllIds()
    local start = debugprofilestop()
    for i = 1, #ids do
        AddToIndex(ids[i])
        if debugprofilestop() - start > INDEX_MS then
            ns.progress = i / #ids
            coroutine.yield()
            start = debugprofilestop()
        end
    end
    -- si fallan las mazmorras, la lista por zonas sigue funcionando
    local support = lib.Support and Safe(lib.Support.Get, "ZoneDB")
    local ok, err = pcall(ns.BuildDungeons, {
        Q = Q, N = N, O = O, I = I, index = index, byID = byID, zones = support, parents = areaToParent,
        MapOfArea = MapOfArea, AreaName = AreaName,
    })
    if not ok then ns.dungeonError = "No se pueden leer las mazmorras de QuestieDB: " .. tostring(err) end
    ns.ready, ns.progress = true, 1
end

local job
builder:SetScript("OnUpdate", function(self)
    local ok, err = coroutine.resume(job)
    if not ok then
        self:Hide()
        ns.error = "Error al leer QuestieDB: " .. tostring(err)
    elseif coroutine.status(job) == "dead" then
        self:Hide()
    end
    if ns.OnIndexProgress then ns.OnIndexProgress() end
end)

-- Conecta con QuestieDB, una sola vez
local function Connect()
    if Q then return true end
    if ns.error then return false end
    local reason
    if type(GetLibQuestieDB) == "function" then
        lib, reason = GetLibQuestieDB(CONTRACT, ADDON_NAME)
    end
    if not lib then
        ns.error = "No se puede usar QuestieDB. " .. (reason or "Comprueba que está instalado, activado y actualizado.")
        return false
    end
    Q, N, O, I = lib.Quest, lib.Npc, lib.Object, lib.Item
    LoadZones()
    ReadPlayer()
    return true
end

-- Empieza a preparar la lista. Solo la primera vez que se abre.
function ns.Start()
    if job or not Connect() then return end
    job = coroutine.create(BuildIndex)
    builder:Show()
end

function ns.Exists(id) return Q ~= nil and Q.Exists(id) and true or false end
function ns.Entry(id) return byID[id] end
function ns.Entries() return index end
function ns.Field(id, field) return Q.Get(id, field) end
function ns.MapHasQuests(map) return (mapCount[map] or 0) > 0 end

---------------------------------------------------------------------
-- Nombre de la misión en el idioma del juego
---------------------------------------------------------------------
local asked = {}
local isEnglish = GetLocale and (GetLocale() == "enUS" or GetLocale() == "enGB")

local function SetTitle(id, title)
    local entry = byID[id]
    if entry then entry.name, entry.norm = title, ns.Normalize(title) end
    asked[id] = title
end

-- Si QuestieDB no la tiene traducida, se le pide el título al propio juego
function ns.Title(id)
    if type(asked[id]) == "string" then return asked[id] end
    local name = Q.Get(id, "name")
    if not isEnglish and asked[id] == nil and name and Q.GetRaw(id, "name") == name then
        asked[id] = false
        local title = C_QuestLog and Safe(C_QuestLog.GetTitleForQuestID, id)
        if title and title ~= "" then
            SetTitle(id, title)
            return title
        elseif C_QuestLog then
            Safe(C_QuestLog.RequestLoadQuestByID, id)
        end
    end
    return name or ("Misión " .. id)
end

function ns.OnQuestDataLoaded(id)
    if asked[id] ~= false then return false end
    local title = Safe(C_QuestLog.GetTitleForQuestID, id)
    if not title or title == "" then return false end
    SetTitle(id, title)
    return true
end

---------------------------------------------------------------------
-- Datos del personaje
---------------------------------------------------------------------
local cache = { state = {}, cost = {} }
function ns.ClearCache()
    cache.state, cache.cost = {}, {}
end

local function IsDone(id)
    return Safe(C_QuestLog.IsQuestFlaggedCompleted, id) and true or false
end

local function IsActive(id)
    if C_QuestLog.GetLogIndexForQuestID then
        return (Safe(C_QuestLog.GetLogIndexForQuestID, id) or 0) > 0
    end
    return Safe(C_QuestLog.IsOnQuest, id) and true or false
end

local SKILLS = {
    [129] = "Primeros auxilios", [164] = "Herrería", [165] = "Peletería", [171] = "Alquimia",
    [182] = "Herboristería", [185] = "Cocina", [186] = "Minería", [197] = "Sastrería",
    [202] = "Ingeniería", [333] = "Encantamiento", [356] = "Pesca", [393] = "Desuello",
}

-- Nivel en una profesión: número, 0 si no la tiene, o nil si no se puede saber
local function SkillRank(skill)
    if not (C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo) then return nil end
    local collapsed = false
    for i = 1, Safe(C_SkillInfo.GetNumSkillLines) or 0 do
        local line = Safe(C_SkillInfo.GetSkillLineInfo, i)
        if line then
            if line.isHeader then
                collapsed = collapsed or line.isCollapsed
            elseif line.skillID == skill then
                return line.rank or 0
            end
        end
    end
    if collapsed then return nil end -- puede estar en una cabecera plegada
    return 0
end

local function Faction(id)
    if not (C_Reputation and C_Reputation.GetFactionDataByID) then return nil end
    return Safe(C_Reputation.GetFactionDataByID, id)
end

local STANDINGS = { { 42000, 8 }, { 21000, 7 }, { 9000, 6 }, { 3000, 5 }, { 0, 4 }, { -3000, 3 }, { -6000, 2 } }
local function StandingText(value)
    for _, s in ipairs(STANDINGS) do
        if value >= s[1] then
            local label = _G["FACTION_STANDING_LABEL" .. s[2]] or tostring(s[1])
            return value > s[1] and ("%s +%d"):format(label, value - s[1]) or label
        end
    end
    return tostring(value)
end

local function ClassNames(mask)
    local names = {}
    for i = 1, 13 do
        if HasMask(mask, 2 ^ (i - 1)) then
            local info = C_CreatureInfo and Safe(C_CreatureInfo.GetClassInfo, i)
            if info and info.className then names[#names + 1] = info.className end
        end
    end
    return table.concat(names, ", ")
end

-- Categorías de QuestieDB para festividades y eventos: solo se ofrecen en su época
local EVENTS = {}
for _, sort in ipairs({ -404, -402, -378, -376, -375, -374, -370, -369, -368, -366, -365, -364, -41, -22, -21 }) do
    EVENTS[sort] = true
end

-- Solo se ofrece durante una festividad o evento
function ns.IsEvent(id) return EVENTS[Q.Get(id, "zoneOrSort")] == true end

---------------------------------------------------------------------
-- Requisitos y estado
---------------------------------------------------------------------
local function Quoted(id) return "«" .. ns.Title(id) .. "»" end

-- En un grupo, una misión cuenta como hecha si se hizo otra incompatible con ella.
-- Las que van en negativo tienen que ser exactamente esa.
local function GroupMemberDone(member)
    local id = math.abs(member)
    if IsDone(id) then return true end
    if member > 0 then
        for _, other in ipairs(Q.Get(id, "exclusiveTo") or {}) do
            if IsDone(other) then return true end
        end
    end
    return false
end

-- Devuelve el estado y la lista de motivos { text, kind }:
--   kind "never" = ya no se puede · "block" = falta algo · "unknown" = no se puede comprobar
--   chain: lo que falta es otra misión de la cadena, no nivel, reputación…
-- Estados: done, ready (para entregar), active, available, blocked, never
local function Compute(id)
    if IsActive(id) then
        return Safe(C_QuestLog.IsComplete, id) and "ready" or "active", {}
    end
    if IsDone(id) then return "done", {} end

    local reasons, blocked, never = {}, false, false
    local function Add(kind, text, chain)
        reasons[#reasons + 1] = { kind = kind, text = text, chain = chain }
        if kind == "block" then blocked = true elseif kind == "never" then never = true end
    end
    local function Num(field)
        local v = Q.Get(id, field)
        return v and v ~= 0 and v or nil
    end

    -- Lo que la descarta para siempre
    local races, classes = Num("requiredRaces"), Num("requiredClasses")
    if not HasMask(races, playerRace) then
        local sides = lib.Enum.factionRaceMasks or {}
        Add("never", races == sides.Alliance and "Es solo para la Alianza."
            or races == sides.Horde and "Es solo para la Horda." or "No es para tu raza o facción.")
    end
    if not HasMask(classes, playerClass) then
        local names = ClassNames(classes)
        Add("never", names ~= "" and ("Es solo para: " .. names .. ".") or "No es para tu clase.")
    end

    local level = UnitLevel("player") or 0
    local maxLevel = Num("requiredMaxLevel")
    if maxLevel and level > maxLevel then
        Add("never", ("Solo se ofrece hasta el nivel %d."):format(maxLevel))
    end
    for _, other in ipairs(Q.Get(id, "exclusiveTo") or {}) do
        if IsDone(other) then
            Add("never", "Es incompatible con " .. Quoted(other) .. ", que ya has hecho.")
            break
        elseif IsActive(other) then
            Add("block", "Es incompatible con " .. Quoted(other) .. ", que tienes en el diario.")
            break
        end
    end
    local nextID, target, untilID = Num("nextQuestInChain"), Num("breadcrumbForQuestId"), Num("availableUntilCompleted")
    if nextID and (IsDone(nextID) or IsActive(nextID)) then
        Add("never", "Ya vas por delante en la cadena: " .. Quoted(nextID) .. ".")
    end
    if target and target ~= nextID and (IsDone(target) or IsActive(target)) then
        Add("never", "Solo servía para llevarte a " .. Quoted(target) .. ", que ya tienes o has hecho.")
    end
    if untilID and IsDone(untilID) then
        Add("never", "Deja de ofrecerse al completar " .. Quoted(untilID) .. ".")
    end

    -- Lo que falta
    local req = Num("requiredLevel")
    if req and level < req then
        Add("block", ("Necesitas nivel %d (tienes %d)."):format(req, level))
    end

    local single = Q.Get(id, "preQuestSingle")
    local group = not single and Q.Get(id, "preQuestGroup")
    if single and #single > 0 then
        local ok = false
        for _, pre in ipairs(single) do ok = ok or IsDone(pre) end
        if not ok then
            if #single == 1 then
                Add("block", "Antes tienes que completar " .. Quoted(single[1]) .. ".", true)
            else
                local names = {}
                for i, pre in ipairs(single) do names[i] = Quoted(pre) end
                Add("block", "Antes tienes que completar una de estas: " .. table.concat(names, ", ") .. ".", true)
            end
        end
    elseif group then
        for _, pre in ipairs(group) do
            if not GroupMemberDone(pre) then
                Add("block", "Antes tienes que completar " .. Quoted(math.abs(pre)) .. ".", true)
            end
        end
    end

    local parent, withID = Num("parentQuest"), Num("availableStartingWith")
    if parent and not IsActive(parent) then
        Add("block", "Tienes que llevar " .. Quoted(parent) .. " en el diario.", true)
    end
    if withID and not IsActive(withID) and not IsDone(withID) then
        Add("block", "Antes tienes que coger " .. Quoted(withID) .. ".", true)
    end
    local disabler = Num("disabledByQuest")
    if disabler and IsActive(disabler) then
        Add("block", "No se ofrece mientras tengas " .. Quoted(disabler) .. " en el diario.")
    end
    for _, crumb in ipairs(Q.Get(id, "breadcrumbs") or {}) do
        if IsActive(crumb) then
            Add("block", "Entrega o abandona primero " .. Quoted(crumb) .. ", que te lleva a esta.", true)
        end
    end

    local function CheckRep(pair, isMax)
        if not pair then return end
        local data = Faction(pair[1])
        local name = data and data.name or ("facción " .. pair[1])
        local text = isMax and ("Reputación con %s por debajo de %s"):format(name, StandingText(pair[2]))
            or ("Reputación con %s: %s"):format(name, StandingText(pair[2]))
        local standing = data and data.currentStanding
        if type(standing) ~= "number" then
            Add("unknown", text .. ".")
        elseif (isMax and standing >= pair[2]) or (not isMax and standing < pair[2]) then
            Add("block", ("%s (tienes %s)."):format(text, StandingText(standing)))
        end
    end
    CheckRep(Q.Get(id, "requiredMinRep"))
    CheckRep(Q.Get(id, "requiredMaxRep"), true)

    local skill = Q.Get(id, "requiredSkill")
    if skill then
        local rank = SkillRank(skill[1])
        local text = ("%s a nivel %d"):format(SKILLS[skill[1]] or ("Habilidad " .. skill[1]), skill[2])
        if not rank then
            Add("unknown", text .. ".")
        elseif rank < skill[2] or rank == 0 then
            Add("block", ("%s (tienes %d)."):format(text, rank))
        end
    end

    local spell = Num("requiredSpell")
    if spell then
        local known
        if C_SpellBook and C_SpellBook.IsSpellKnown then
            known = Safe(C_SpellBook.IsSpellKnown, math.abs(spell))
        elseif IsPlayerSpell then
            known = Safe(IsPlayerSpell, math.abs(spell))
        end
        local name = C_Spell and Safe(C_Spell.GetSpellName, math.abs(spell)) or ("hechizo " .. math.abs(spell))
        if known == nil then
            Add("unknown", "Depende de si conoces " .. name .. ".")
        elseif spell > 0 and not known then
            Add("block", "Tienes que aprender " .. name .. ".")
        elseif spell < 0 and known then
            Add("never", "Solo se ofrece si no conoces " .. name .. ".")
        end
    end
    if EVENTS[Q.Get(id, "zoneOrSort")] then
        Add("unknown", "Es de una festividad o evento: solo se ofrece mientras dura.")
    end
    if Num("requiredSpecialization") or Q.Get(id, "requiredRanks") then
        Add("unknown", "Pide una especialización o rango de profesión.")
    end

    return never and "never" or blocked and "blocked" or "available", reasons
end

function ns.State(id)
    local hit = cache.state[id]
    if not hit then
        hit = { Compute(id) }
        cache.state[id] = hit
    end
    return hit[1], hit[2]
end

---------------------------------------------------------------------
-- Cadena de misiones previas
---------------------------------------------------------------------
local Prerequisites

-- Misiones que quedan para completar esta, para elegir el camino más corto
local function Cost(id)
    if cache.cost[id] then return cache.cost[id] end
    cache.cost[id] = 1000 -- por si los datos tuvieran un ciclo
    local state, total = ns.State(id), 0
    if state == "done" then
        total = 0
    elseif state == "active" or state == "ready" then
        total = 0.5
    else
        total = state == "never" and 500 or 1
        for _, pre in ipairs(Prerequisites(id)) do total = total + Cost(pre.id) end
    end
    cache.cost[id] = total
    return total
end

-- Previas directas: { id, satisfied, alternatives }
Prerequisites = function(id)
    local list = {}
    local single = Q.Get(id, "preQuestSingle")
    local group = not single and Q.Get(id, "preQuestGroup")
    if single and #single > 0 then
        local best
        for _, pre in ipairs(single) do
            if Q.Exists(pre) and (not best or Cost(pre) < Cost(best)) then best = pre end
        end
        if best then
            local others = {}
            for _, pre in ipairs(single) do
                if pre ~= best and Q.Exists(pre) and IsMine(pre) then others[#others + 1] = pre end
            end
            list[1] = { id = best, satisfied = IsDone(best), alternatives = #others > 0 and others or nil }
        end
    elseif group then
        for _, pre in ipairs(group) do
            if Q.Exists(math.abs(pre)) then
                list[#list + 1] = { id = math.abs(pre), satisfied = GroupMemberDone(pre) }
            end
        end
    end
    for _, field in ipairs({ "parentQuest", "availableStartingWith" }) do
        local other = Q.Get(id, field)
        if other and other ~= 0 and Q.Exists(other) then
            list[#list + 1] = { id = other, satisfied = IsDone(other) or IsActive(other), carry = true }
        end
    end
    return list
end

-- Para la ruta: lo que falta de la cadena justo antes de esta, { id, stage }.
-- stage: "take" (basta con cogerla) o "turnin" (hay que entregarla)
function ns.Needs(id)
    local list = {}
    for _, pre in ipairs(Prerequisites(id)) do
        if not pre.satisfied then list[#list + 1] = { id = pre.id, stage = pre.carry and "take" or "turnin" } end
    end
    for _, crumb in ipairs(Q.Get(id, "breadcrumbs") or {}) do
        if IsActive(crumb) then list[#list + 1] = { id = crumb, stage = "turnin" } end
    end
    return list
end

-- ¿Le falta algo que no se arregla siguiendo la cadena (nivel, reputación, profesión…)?
function ns.HardBlocked(id)
    local state, reasons = ns.State(id)
    if state == "never" then return true end
    for _, reason in ipairs(reasons) do
        if reason.kind == "block" and not reason.chain then return true end
    end
    return false
end

-- Pasos en orden, acabando en la propia misión: { id, state, done, alternatives, carry }
function ns.Path(id)
    local steps, seen = {}, {}
    local function Walk(questID, past, info)
        if seen[questID] then return end
        seen[questID] = true
        local state = ns.State(questID)
        local done = past or state == "done"
        -- si ya la tienes o la hiciste, lo anterior está superado aunque no conste
        local before = done or state == "active" or state == "ready"
        for _, pre in ipairs(Prerequisites(questID)) do
            Walk(pre.id, before or (pre.satisfied and not pre.carry), pre)
        end
        steps[#steps + 1] = {
            id = questID, state = done and "done" or state, done = done,
            alternatives = info and info.alternatives, carry = info and info.carry,
        }
    end
    Walk(id, false)
    return steps
end

-- Primer paso sin hacer. Una misión en curso que solo hay que llevar no es un paso pendiente.
function ns.NextStep(steps)
    local fallback
    for i, step in ipairs(steps) do
        local carried = step.carry and (step.state == "active" or step.state == "ready")
        if not step.done and not carried then
            if step.state ~= "blocked" and step.state ~= "never" then return step, i end
            if not fallback then fallback = { step, i } end
        end
    end
    if fallback then return fallback[1], fallback[2] end
end

---------------------------------------------------------------------
-- Quién la da y a quién se entrega
---------------------------------------------------------------------
-- Elige un punto de aparición, mejor en el mapa donde estás: { map, zone, x, y }
local function PickSpawn(spawns)
    if type(spawns) ~= "table" then return nil end
    local here, best = ns.PlayerMap(), nil
    for area, points in pairs(spawns) do
        local map, point = MapOfArea(area), points[1]
        if point then
            local spot = { map = map, zone = AreaName(area), area = area }
            -- (-1, -1) significa "dentro de una mazmorra", sin coordenadas
            if point[1] and point[1] >= 0 then spot.x, spot.y = point[1], point[2] end
            if not best or (map and map == here) then best = spot end
        end
    end
    return best
end

local function NpcSource(id)
    return { kind = "npc", name = N.Get(id, "name") or ("PNJ " .. id), spot = PickSpawn(N.Get(id, "spawns")) }
end

-- Objetos del mapa que hace aparecer el propio jugador con algo de sus bolsas, y con qué. En los datos
-- constan dentro de la mazmorra, pero no hay que ir a ningún sitio.
local SUMMONED = { [112877] = 7667 } -- cuenco de visión de Talvash (Uldaman), con su ampolla

local function ObjectSource(id)
    local item = SUMMONED[id]
    if item then
        return { kind = "object", name = O.Get(id, "name") or ("Objeto " .. id),
                 uses = C_Item and Safe(C_Item.GetItemNameByID, item) or I.Get(item, "name") or ("objeto " .. item) }
    end
    return { kind = "object", name = O.Get(id, "name") or ("Objeto " .. id), spot = PickSpawn(O.Get(id, "spawns")) }
end

local function ItemSource(id)
    local source = { kind = "item", name = I.Get(id, "name") or ("Objeto " .. id) }
    local npcs, objects = I.Get(id, "npcDrops") or {}, I.Get(id, "objectDrops") or {}
    if npcs[1] then source.from = NpcSource(npcs[1])
    elseif objects[1] then source.from = ObjectSource(objects[1]) end
    if source.from then
        source.spot = source.from.spot
        source.more = #npcs + #objects > 1
    end
    return source
end

local function Sources(data)
    local list, others = {}, {}
    data = data or {}
    for _, id in pairs(data[1] or {}) do
        local side = N.Get(id, "friendlyToFaction")
        local mine = not side or not playerSide or side:find(playerSide, 1, true)
        local target = mine and list or others
        target[#target + 1] = NpcSource(id)
    end
    for _, id in pairs(data[2] or {}) do list[#list + 1] = ObjectSource(id) end
    for _, id in pairs(data[3] or {}) do list[#list + 1] = ItemSource(id) end
    return #list > 0 and list or others
end

function ns.Starters(id) return Sources(Q.Get(id, "startedBy")) end
function ns.Finishers(id) return Sources(Q.Get(id, "finishedBy")) end

-- Dónde se hace una misión: una entrada por objetivo
-- { name, kind, mob, item, index, extra, areas, spots = { { map, zone, area, x, y, name, place } } }; place es su número en la lista.
-- kind: "kill", "talk", "object", "item" o "event"; mob: el único enemigo que suelta el objeto;
-- areas: todas las zonas donde se cumple, también las que no tienen coordenadas, como el interior de una mazmorra.
-- Solo puntos con coordenadas. Los datos no cambian, así que se calcula una vez por misión.
local MAX_DROPS, MAX_SPOTS = 60, 1500 -- hay objetos que suelta medio mundo
local workPlaces = {}

function ns.WorkPlaces(id)
    if workPlaces[id] then return workPlaces[id] end
    local list = {}
    workPlaces[id] = list
    local function AddSpawns(spots, spawns, name)
        if type(spawns) ~= "table" then return end
        for area, points in pairs(spawns) do
            local map = MapOfArea(area)
            list[#list].areas[area] = true
            if map and type(points) == "table" and #spots < MAX_SPOTS then
                local zone = AreaName(area)
                for _, point in pairs(points) do
                    if #spots >= MAX_SPOTS then break end
                    if type(point) == "table" and point[1] and point[1] >= 0 then
                        spots[#spots + 1] = { map = map, zone = zone, area = area, x = point[1], y = point[2], name = name, place = #list }
                    end
                end
            end
        end
    end
    local function AddFrom(spots, db, ids)
        local n = 0
        for _, source in pairs(ids or {}) do
            n = n + 1
            local spawns, areas = db.Get(source, "spawns") or {}, list[#list].areas
            if n <= MAX_DROPS then AddSpawns(spots, spawns, db.Get(source, "name")) end
            -- aunque no quepan más puntos, hay que saber si también se consigue dentro de una mazmorra
            for area in pairs(spawns) do areas[area] = true end
            if not next(spawns) then areas[db.Get(source, "zoneID") or 0] = true end
        end
    end
    local function Objective(name, info)
        local entry = info or {}
        entry.name, entry.spots, entry.number, entry.areas = name, {}, #list + 1, {} -- areas: todas las zonas donde se cumple
        list[#list + 1] = entry
        return entry.spots
    end
    local objectives, given = Q.Get(id, "objectives") or {}, Q.Get(id, "sourceItemId")
    for _, o in pairs(objectives[1] or {}) do AddFrom(Objective(N.Get(o[1], "name"), { kind = N.Get(o[1], "friendlyToFaction") and "talk" or "kill", npcs = { o[1] } }), N, { o[1] }) end
    for _, o in pairs(objectives[2] or {}) do AddFrom(Objective(O.Get(o[1], "name"), { kind = "object" }), O, { o[1] }) end
    for _, o in pairs(objectives[3] or {}) do
        if o[1] and o[1] ~= given then -- el que te da la propia misión solo hay que llevarlo
            local npcs = I.Get(o[1], "npcDrops") or {}
            local only = #npcs == 1 and not next(I.Get(o[1], "objectDrops") or {}) and N.Get(npcs[1], "name") or nil
            local spots = Objective(I.Get(o[1], "name"), { kind = "item", item = o[1], mob = only, npcs = npcs })
            AddFrom(spots, N, I.Get(o[1], "npcDrops"))
            AddFrom(spots, O, I.Get(o[1], "objectDrops"))
        end
    end
    for _, o in pairs(objectives[5] or {}) do
        if type(o) == "table" and type(o[1]) == "table" then
            AddFrom(Objective(type(o[3]) == "string" and o[3] or N.Get(o[1][1], "name"), { kind = "kill", npcs = o[1] }), N, o[1])
        end
    end
    local trigger = Q.Get(id, "triggerEnd")
    if trigger then AddSpawns(Objective(trigger[1], { kind = "event" }), trigger[2], trigger[1]) end
    for _, extra in pairs(Q.Get(id, "extraObjectives") or {}) do
        local text = type(extra[3]) == "string" and extra[3] or nil
        if type(extra[1]) == "table" then AddSpawns(Objective(text, { kind = "event", extra = true, index = extra[4] }), extra[1], text) end
    end
    return list
end

-- Un sitio que no está en los datos, con la forma de los de WorkPlaces (HowTo.lua)
function ns.MakePlace(area, points, number)
    local place = { kind = "guide", spots = {}, number = number, areas = { [area] = true } }
    for _, point in ipairs(points) do
        local map = MapOfArea(area)
        if map then
            place.spots[#place.spots + 1] = { map = map, zone = AreaName(area), area = area, x = point[1], y = point[2], place = number }
        end
    end
    return place
end

-- Nombre de un objeto ("i"), un personaje ("n") o un objeto del mapa ("o")
function ns.NameOf(kind, id)
    local name
    if kind == "i" then name = C_Item and Safe(C_Item.GetItemNameByID, id) or I.Get(id, "name")
    elseif kind == "n" then name = N.Get(id, "name")
    else name = O.Get(id, "name") end
    return name and name ~= "" and name or "?"
end

-- Todos los objetivos, en el orden del diario: { text, part }, con part de 0 (sin empezar) a 1 (hecho)
function ns.ObjectiveList(id)
    local list = {}
    for _, o in ipairs(Safe(C_QuestLog.GetQuestObjectives, id) or {}) do
        if o.text and o.text ~= "" then
            local need = o.numRequired or 0
            local part = o.finished and 1 or need > 0 and math.min((o.numFulfilled or 0) / need, 1) or 0
            list[#list + 1] = { text = o.text, part = part, have = o.numFulfilled, need = o.numRequired }
        end
    end
    return list
end

-- Los sitios de los objetivos que faltan. Cada uno se busca en el diario por su nombre (el de los datos
-- o el del juego, que a veces no coinciden) y, si no aparece, por su orden. Queda anotado en place.live.
function ns.PlacesLeft(id)
    local places, objectives, left, base = ns.WorkPlaces(id), ns.ObjectiveList(id), {}, 0
    for _, place in ipairs(places) do
        if not place.extra then base = base + 1 end
    end
    local function Find(name)
        if not name or name == "" then return nil end
        name = ns.Normalize(name)
        local hit
        for _, objective in ipairs(objectives) do
            if ns.Normalize(objective.text):find(name, 1, true) and (not hit or objective.part < 1) then hit = objective end
        end
        return hit
    end
    for i, place in ipairs(places) do
        local objective = Find(place.name) or Find(place.item and C_Item and Safe(C_Item.GetItemNameByID, place.item))
            or objectives[place.index or 0] or (not place.extra and base == #objectives and objectives[i]) or nil
        place.live = objective
        if not (objective and objective.part >= 1) then left[#left + 1] = place end
    end
    return left
end

-- ¿Es de élite? Lo es si el juego la marca como de grupo o si algún objetivo se cumple con enemigos
-- que son casi todos de élite. Si lo que pide se puede conseguir también de otra forma, no cuenta.
local ELITE_RANKS = { [1] = true, [2] = true, [3] = true } -- élite, élite raro y jefe
local GROUP_TAG = 1
local eliteTargets = {}

local function HasEliteTarget(id)
    if eliteTargets[id] ~= nil then return eliteTargets[id] end
    local function MostlyElite(ids)
        local elites, total = 0, 0
        for _, npc in pairs(ids or {}) do
            total = total + 1
            if ELITE_RANKS[N.Get(npc, "rank") or 0] then elites = elites + 1 end
        end
        return total > 0 and elites / total >= 0.75 -- puede haber alguno normal suelto entre muchos
    end
    local objectives, given, elite = Q.Get(id, "objectives") or {}, Q.Get(id, "sourceItemId"), false
    for _, o in pairs(objectives[1] or {}) do
        -- a un aliado de élite se le habla, no se le mata
        elite = elite or (MostlyElite({ o[1] }) and not N.Get(o[1], "friendlyToFaction"))
    end
    for _, o in pairs(objectives[3] or {}) do
        if o[1] and o[1] ~= given and not next(I.Get(o[1], "objectDrops") or {}) then
            elite = elite or MostlyElite(I.Get(o[1], "npcDrops"))
        end
    end
    for _, o in pairs(objectives[5] or {}) do
        if type(o) == "table" and type(o[1]) == "table" then elite = elite or MostlyElite(o[1]) end
    end
    eliteTargets[id] = elite
    return elite
end

function ns.IsElite(id)
    if HasEliteTarget(id) then return true end
    -- el juego puede tardar en saberla: no se guarda, se pregunta cada vez
    local tag
    if C_QuestLog.GetQuestTagInfo then
        local info = Safe(C_QuestLog.GetQuestTagInfo, id)
        tag = type(info) == "table" and info.tagID or nil
    else
        tag = Safe(GetQuestTagInfo, id)
    end
    return tag == GROUP_TAG
end

-- Para otros módulos (QuestGold): "Entrégala a Fulano, Zona", o nil si no hay datos
function Module.TurnIn(id)
    if not Connect() or not ns.Exists(id) then return nil end
    local source = ns.Finishers(id)[1]
    if not source then return nil end
    if source.uses then return "Entrégala donde estés: usa " .. source.uses end
    local zone = source.spot and (source.spot.zone or ns.MapName(source.spot.map))
    return (source.kind == "npc" and "Entrégala a " or "Entrégala en ") .. source.name .. (zone and ", " .. zone or "")
end

-- Para QuestPlates, cuando el juego no le deja leer el tooltip de un enemigo: a qué objetivos del diario
-- corresponde. who = { id, name, level, boss, elite, quests }, con lo que se sepa;
-- quests es de cuántas misiones tuyas es. Con el id o el nombre es seguro; si no, se
-- deduce: de los enemigos de esta mazmorra que piden tus misiones y tienen ese nivel, lo que valga para todos.
-- Devuelve { { kind, text, have, need, done, open } } (open: el tipo es seguro, pero no la cuenta) o nil si no se puede saber; y si aún se están cargando los datos.
local unitCache, npcHome = {}, {}
local useTargets -- [npc] = objetivos de tus misiones en los que hace falta sin que el juego lo diga
function Module.ResetUnitObjectives() unitCache, useTargets = {}, nil end

-- Enemigos con los que hay que hacer algo para conseguir lo que se pide, aunque no lo suelten ellos: usarles un
-- objeto («Polvo de alabatiente», 92683: el polvo aparece en el suelo al usar el matamoscas) o matarlos para que
-- salga. En su tooltip no consta la misión, así que QuestPlates lo pregunta aquí con el número del personaje.
-- Devuelve { { kind, text, have, need, done, use } } o nil. use: el objeto de la misión que hay que usar con él, si consta.
local USE_ICONS = { [1] = true, [4] = true, [17] = true } -- matar, abrir y usar algo, en QuestieDB
local NOT_USED = { [12339] = true } -- Obsequio de Vaelan (4743): lo que se usa va dentro
local OBJECTIVE_KINDS = { monster = "kill", item = "item" }

function Module.UseObjectives(npc)
    if not npc or not Connect() then return nil end
    if not useTargets then
        useTargets = {}
        for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
            local info = C_QuestLog.GetInfo(i)
            local id = info and not info.isHeader and info.questID
            local extras = id and ns.Exists(id) and Q.Get(id, "extraObjectives") or {}
            local live = next(extras) and Safe(C_QuestLog.GetQuestObjectives, id) or {}
            for _, extra in pairs(extras) do
                -- sin número de objetivo, solo es seguro si la misión tiene uno
                local o = live[extra[4] or 0] or (#live == 1 and live[1]) or nil
                if o and o.text and USE_ICONS[extra[2] or 0] then
                    local given, text = Q.Get(id, "sourceItemId"), extra[3]
                    -- a los que solo hay que matar no se les usa nada, salvo que lo diga la explicación
                    local uses = extra[2] ~= 1 or type(text) == "string" and text:lower():find("%f[%a]use%f[%A]") ~= nil
                    if not uses or given == 0 or NOT_USED[given or 0] then given = nil end
                    local found = { use = given, kind = OBJECTIVE_KINDS[o.type] or "other", text = o.text, have = o.numFulfilled, need = o.numRequired, done = o.finished and true or false }
                    for _, ref in pairs(extra[5] or {}) do
                        if ref[1] == "monster" and ref[2] then
                            useTargets[ref[2]] = useTargets[ref[2]] or {}
                            table.insert(useTargets[ref[2]], found)
                        end
                    end
                end
            end
        end
    end
    return useTargets[npc]
end

local function LivesIn(npc, dungeon)
    local home = npcHome[npc]
    if not home then
        home = {}
        for area in pairs(N.Get(npc, "spawns") or {}) do
            local id = ns.InsideArea(area)
            if id then home[id] = true end
        end
        npcHome[npc] = home
    end
    return home[dungeon]
end

-- Nombre de un personaje en el idioma del juego, para la macro de los jefes de QuestPlates
function Module.NpcName(id) return Connect() and N.Get(id, "name") or nil end

function Module.UnitObjectives(who)
    if not Connect() then return nil end
    local known = who.id or who.name
    if not known and not ns.ready then
        ns.Start() -- la lista de mazmorras sale del índice
        return nil, true
    end
    local key = known or (who.boss and "jefe" or who.elite and "élite" or who.elite == false and "normal" or "nivel") .. (who.level or "?") .. "/" .. (who.quests or "?")
    if unitCache[key] ~= nil then return unitCache[key] or nil end
    unitCache[key] = false
    local dungeon = not known and ns.CurrentDungeon() or nil
    if not known and not dungeon then return nil end

    local bosses = {} -- los que son el único enemigo que sirve para algo que se pide una sola vez
    local places, mobs = {}, {} -- mobs[npc] = { [sitio] = misión }
    for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and ns.Exists(info.questID) then
            ns.PlacesLeft(info.questID) -- anota en place.live cómo va cada objetivo
            for _, place in ipairs(ns.WorkPlaces(info.questID)) do
                if place.npcs and (place.kind == "kill" or place.kind == "item") then
                    places[#places + 1] = place
                    local need = place.live and place.live.need or 0
                    local single = #place.npcs <= 2 and need <= 1 -- alguno consta con dos números
                    for _, npc in pairs(place.npcs) do
                        local fits
                        if who.id then fits = npc == who.id
                        elseif who.name then fits = N.Get(npc, "name") == who.name
                        else fits = LivesIn(npc, dungeon) end
                        if single then bosses[npc] = true end
                        if fits then
                            mobs[npc] = mobs[npc] or {}
                            mobs[npc][place] = info.questID
                        end
                    end
                end
            end
        end
    end
    -- se queda con los que cumplen; si no cumple ninguno, no descarta nada
    local function Keep(test)
        local same = {}
        for npc, set in pairs(mobs) do
            if test(npc) then same[npc] = set end
        end
        if next(same) then mobs = same end
    end
    if not known then
        -- primero, jefe o enemigo normal: a un nivel puede haber de los dos y piden cosas distintas
        Keep(function(npc) return (bosses[npc] or false) == (who.boss or false) end)
        -- luego, élite o no: en Zul'Farrak, los trols (Temple trol) y los escarabajos tienen el mismo nivel
        if who.elite ~= nil then
            Keep(function(npc) return (ELITE_RANKS[N.Get(npc, "rank") or 0] or false) == who.elite end)
        end
        if who.quests then
            local function Count(npc, pendingOnly)
                local seen, n = {}, 0
                for place, quest in pairs(mobs[npc]) do
                    if not seen[quest] and not (pendingOnly and place.live and place.live.part >= 1) then
                        seen[quest], n = true, n + 1
                    end
                end
                return n
            end
            local found
            for _, pendingOnly in ipairs({ false, true }) do -- no consta si el juego cuenta también lo ya hecho
                if not found then
                    for npc in pairs(mobs) do found = found or Count(npc, pendingOnly) == who.quests end
                    if found then Keep(function(npc) return Count(npc, pendingOnly) == who.quests end) end
                end
            end
        end
        if who.level then
            Keep(function(npc)
                local low = N.Get(npc, "minLevel") or 0
                return who.level >= low and who.level <= (N.Get(npc, "maxLevel") or low)
            end)
        end
    end
    if not next(mobs) then return nil end

    local list, open = {}, false
    local sure = {} -- tipos con algo pendiente que valga seguro
    for _, place in ipairs(places) do
        local all, some = true, false
        for _, set in pairs(mobs) do
            if set[place] then some = true else all = false end
        end
        if known and some or all then
            local live = place.live
            local done = live ~= nil and live.part >= 1
            list[#list + 1] = { kind = place.kind, text = live and live.text or place.name or "", have = live and live.have,
                need = live and live.need, done = done }
            if not done then sure[place.kind] = true end
        elseif some and not (place.live and place.live.part >= 1) then
            open = true
        end
    end
    -- puede haber varios enemigos posibles, cada uno con su cuenta, pero todos con algo pendiente del mismo tipo
    for _, kind in ipairs({ "kill", "item" }) do
        local every, have, need, same = not known and not sure[kind], nil, nil, true
        for _, set in pairs(mobs) do
            local any = false
            for place in pairs(set) do
                local live = place.live
                if place.kind == kind and not (live and live.part >= 1) then
                    if have == nil then have, need = live and live.have or false, live and live.need or false end
                    same = same and have == (live and live.have or false) and need == (live and live.need or false)
                    any = true
                end
            end
            every = every and any
        end
        if every then
            sure[kind] = true
            list[#list + 1] = { kind = kind, text = "", have = same and have or nil, need = same and need or nil, open = not (same and have and need) }
        end
    end
    if open and not next(sure) then list = {} end -- hay algo pendiente, pero no se sabe si es de este
    unitCache[key] = #list > 0 and list or false
    return unitCache[key] or nil
end

function ns.Objectives(id) return Q.Get(id, "objectivesText") or {} end
function ns.Info(id)
    local nextID = Q.Get(id, "nextQuestInChain")
    return {
        level = Q.Get(id, "questLevel") or 0, req = Q.Get(id, "requiredLevel") or 0,
        zone = AreaName(Q.Get(id, "zoneOrSort")),
        next = nextID and nextID ~= 0 and Q.Exists(nextID) and nextID or nil,
        hasPrerequisites = #Prerequisites(id) > 0,
    }
end

---------------------------------------------------------------------
-- Lista
---------------------------------------------------------------------
local ORDER = { ready = 1, active = 2, available = 3, blocked = 4, done = 5, never = 6 }

-- Con texto busca en todo el juego, con las del mapa por delante; sin texto, solo el mapa.
-- Devuelve también cuántas coinciden pero están ocultas por los filtros.
function ns.List(map, text)
    local words, number, hidden = {}, tonumber(text), 0
    for word in ns.Normalize(text):gmatch("%S+") do words[#words + 1] = word end
    local db, result = ns.DB(), {}
    for _, entry in ipairs(index) do
        local onMap = map ~= nil and entry.maps[map] == true
        local match, exact
        if #words == 0 then
            match = onMap
        elseif number and entry.id == number then
            match, exact = true, true -- pedida por su ID: se enseña aunque la oculten los filtros
        else
            match = true
            for _, word in ipairs(words) do
                if not entry.norm:find(word, 1, true) then match = false break end
            end
        end
        if match then
            local state = ns.State(entry.id)
            if not exact and ((db.onlyMine and not entry.mine) or (db.hideDone and state == "done")) then
                hidden = hidden + 1
            else
                result[#result + 1] = { entry = entry, state = state, onMap = onMap }
            end
        end
    end
    table.sort(result, function(a, b)
        if a.onMap ~= b.onMap then return a.onMap end
        if a.state ~= b.state then return ORDER[a.state] < ORDER[b.state] end
        if a.entry.level ~= b.entry.level then return a.entry.level < b.entry.level end
        if a.entry.norm ~= b.entry.norm then return a.entry.norm < b.entry.norm end
        return a.entry.id < b.entry.id
    end)
    return result, hidden
end
