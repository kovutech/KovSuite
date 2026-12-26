-- KovSuite - Quest Chain: limpiar el diario (lógica)
-- Separa las misiones del diario: se quedan las de mazmorra y banda, las de cualquier cadena que
-- lleve a una de ellas, las listas para entregar y las que no se pueden clasificar. Ante la duda,
-- la misión se queda: abandonar una no se puede deshacer.

local _, ns = ...

local WORK_MS = 6                -- tiempo máximo por fotograma al preparar las cadenas
local GONE_WAIT, GONE_STEP = 4, 0.2 -- segundos que se espera a que el juego quite una misión
local TAG_DUNGEON = { [81] = true, [85] = true }
local TAG_RAID = { [62] = true, [88] = true, [89] = true }

local Clean = {}
ns.Clean = Clean

local places                     -- misión -> { name, raid }: las de mazmorra o banda
local leads                      -- misión -> misiones a las que abre paso
local job, jobError

local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
end

---------------------------------------------------------------------
-- Cadenas hacia delante
---------------------------------------------------------------------
local function BuildLeads(index)
    local map, start = {}, debugprofilestop()
    local function Link(from, to)
        if type(from) ~= "number" or type(to) ~= "number" or from == 0 or to == 0 then return end
        from = math.abs(from)
        if from == to then return end
        map[from] = map[from] or {}
        map[from][to] = true
    end
    for _, entry in ipairs(index) do
        local id = entry.id
        -- todos los caminos, no solo el más corto
        for _, field in ipairs({ "preQuestSingle", "preQuestGroup" }) do
            for _, pre in ipairs(ns.Field(id, field) or {}) do
                Link(pre, id)
                if pre > 0 then -- en su lugar vale cualquiera incompatible con ella
                    for _, other in ipairs(ns.Field(pre, "exclusiveTo") or {}) do Link(other, id) end
                end
            end
        end
        Link(ns.Field(id, "parentQuest"), id)
        Link(ns.Field(id, "availableStartingWith"), id)
        Link(id, ns.Field(id, "nextQuestInChain"))
        Link(id, ns.Field(id, "breadcrumbForQuestId"))
        if debugprofilestop() - start > WORK_MS then
            coroutine.yield()
            start = debugprofilestop()
        end
    end
    leads = map
end

local worker = CreateFrame("Frame")
worker:Hide()
worker:SetScript("OnUpdate", function(self)
    local ok, err = coroutine.resume(job)
    if not ok then jobError = tostring(err) end
    if not ok or coroutine.status(job) == "dead" then self:Hide() end
end)

-- true si se puede clasificar. Si no, false y el motivo, o false y nil si aún se está preparando.
function Clean.Ready()
    if ns.error then return false, ns.error end
    if not ns.ready then return false end
    -- sin las mazmorras, todas parecerían borrables
    if ns.dungeonError or #ns.Dungeons(false) == 0 then
        return false, ns.dungeonError or "QuestieDB no trae la lista de mazmorras."
    end
    ns.StartRelated()
    if ns.relatedState == "error" or jobError then
        return false, "No se han podido leer las cadenas de misiones, así que no se puede saber qué borrar."
    end
    if ns.relatedState ~= "ready" then return false end
    if not leads then
        if not job then
            job = coroutine.create(function() BuildLeads(ns.Entries()) end)
            worker:Show()
        end
        return false
    end
    places = places or ns.DungeonQuests()
    return true
end

-- Misión de mazmorra pendiente a la que lleva esta, y a cuántos pasos. Busca la más cercana.
local function LeadsTo(id)
    local seen, level, steps = { [id] = true }, { id }, 0
    while #level > 0 do
        steps = steps + 1
        local nextLevel = {}
        for _, from in ipairs(level) do
            for to in pairs(leads[from] or {}) do
                if not seen[to] then
                    seen[to] = true
                    local state = ns.Exists(to) and ns.State(to)
                    -- hecha o imposible para este personaje: por ahí ya no se llega a nada
                    if state and state ~= "done" and state ~= "never" then
                        if places[to] then return to, steps end
                        nextLevel[#nextLevel + 1] = to
                    end
                end
            end
        end
        level = nextLevel
    end
end

---------------------------------------------------------------------
-- El diario
---------------------------------------------------------------------
local function PlayerData()
    local db, guid = ns.DB(), UnitGUID("player") or "?"
    db.clean = db.clean or {}
    db.clean[guid] = db.clean[guid] or { saved = {} }
    return db.clean[guid]
end

function Clean.Save(id, on) PlayerData().saved[id] = on and true or nil end
function Clean.Last() return PlayerData().last end

local function OnQuest(id)
    if C_QuestLog.IsOnQuest then return Safe(C_QuestLog.IsOnQuest, id) and true or false end
    return (Safe(C_QuestLog.GetLogIndexForQuestID, id) or 0) > 0
end

-- Motivo por el que una misión se queda: clave, texto. nil = se puede borrar.
local function Reason(id)
    local place = places[id]
    if place then return place.raid and "raid" or "dungeon", place.name end
    local tag = Safe(C_QuestLog.GetQuestTagInfo, id)
    local tagID = type(tag) == "table" and tag.tagID or tag
    if TAG_RAID[tagID] then return "raid", "El juego la marca como misión de banda" end
    if TAG_DUNGEON[tagID] then return "dungeon", "El juego la marca como misión de mazmorra" end
    if Safe(C_QuestLog.IsComplete, id) then return "ready", "Ya puedes entregarla" end
    if not ns.Entry(id) then return "unknown", "No consta en los datos" end
    local inside = ns.StartsInDungeon(id)
    if inside then return "dungeon", "Se coge dentro de " .. inside end
    local goal, steps = LeadsTo(id)
    if goal then
        return "chain", ("Lleva a: %s%s"):format(ns.Title(goal), steps > 1 and (", en %d pasos"):format(steps) or ""),
            places[goal].name
    end
    if C_QuestLog.CanAbandonQuest and Safe(C_QuestLog.CanAbandonQuest, id) == false then
        return "unknown", "El juego no deja abandonarla"
    end
end

local ORDER = { saved = 1, dungeon = 2, raid = 3, chain = 4, ready = 5, unknown = 6 }

local function Progress(id)
    local parts = {}
    for _, o in ipairs(Safe(C_QuestLog.GetQuestObjectives, id) or {}) do
        if o.text and o.text ~= "" and not o.finished then parts[#parts + 1] = o.text end
    end
    return parts[1] and (parts[1] .. (#parts > 1 and " y más" or "")) or "sin objetivos pendientes"
end

-- { drop = { { id, title, info } }, keep = { { id, title, key, info, place } }, count, max, collapsed }
function Clean.Plan()
    ns.ClearCache()
    local plan = { drop = {}, keep = {}, count = 0, collapsed = false }
    local saved = PlayerData().saved
    for i = 1, Safe(C_QuestLog.GetNumQuestLogEntries) or 0 do
        local info = Safe(C_QuestLog.GetInfo, i)
        local id = info and info.questID
        if info and info.isHeader then
            plan.collapsed = plan.collapsed or info.isCollapsed or false
        elseif id and id > 0 and not info.isHidden and not info.isTask and not info.isBounty then
            plan.count = plan.count + 1
            local quest = { id = id, title = info.title or ns.Title(id), level = info.level or 0 }
            quest.key, quest.info, quest.place = Reason(id)
            if not quest.key and saved[id] then quest.key, quest.info = "saved", "La has salvado tú" end
            if quest.key then
                plan.keep[#plan.keep + 1] = quest
            else
                quest.info = ("Nivel %d · %s"):format(quest.level, Progress(id))
                plan.drop[#plan.drop + 1] = quest
            end
        end
    end
    plan.max = Safe(C_QuestLog.GetMaxNumQuestsCanAccept)
    local function ByLevel(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.id < b.id
    end
    table.sort(plan.drop, ByLevel)
    table.sort(plan.keep, function(a, b)
        if a.key ~= b.key then return ORDER[a.key] < ORDER[b.key] end
        return ByLevel(a, b)
    end)
    return plan
end

---------------------------------------------------------------------
-- Abandonar
---------------------------------------------------------------------
-- Selecciona la misión y comprueba que el juego va a abandonar justo esa antes de hacerlo
local function Abandon(id)
    local L = C_QuestLog
    local set, abandon = L.SetAbandonQuest or SetAbandonQuest, L.AbandonQuest or AbandonQuest
    if not (L.SetSelectedQuest and set and abandon) then return false end
    if not OnQuest(id) or Safe(L.IsComplete, id) then return false end
    Safe(L.SetSelectedQuest, id)
    if Safe(L.GetSelectedQuest) ~= id then return false end
    Safe(set)
    if L.GetAbandonQuest and Safe(L.GetAbandonQuest) ~= id then return false end
    return (pcall(abandon))
end

Clean.running = false
local halfway = false -- la última limpieza se quedó a medias

-- Las abandona de una en una, esperando a que cada una salga del diario. Si una no sale, para.
-- onStep(hechas, total) en cada paso; onDone(borradas, completo) al terminar.
function Clean.Run(quests, onStep, onDone)
    if Clean.running or #quests == 0 then return end
    Clean.running = true
    local selected, removed = Safe(C_QuestLog.GetSelectedQuest), {}
    local function Finish(complete)
        Clean.running = false
        if selected and selected ~= 0 and OnQuest(selected) then Safe(C_QuestLog.SetSelectedQuest, selected) end
        local data, before = PlayerData(), {}
        if halfway then before = data.last or before end -- es la misma limpieza: se suma a lo ya borrado
        if #removed > 0 then
            local all = {}
            for _, quest in ipairs(before) do all[#all + 1] = quest end
            for _, quest in ipairs(removed) do all[#all + 1] = quest end
            data.last, removed = all, all
        end
        halfway = not complete and (halfway or #removed > 0)
        onDone(removed, complete)
    end
    local function Next(i)
        local quest = quests[i]
        if not quest then return Finish(true) end
        onStep(i - 1, #quests)
        if InCombatLockdown() or not Abandon(quest.id) then return Finish(false) end
        local waited = 0
        local function Check()
            if not OnQuest(quest.id) then
                removed[#removed + 1] = { id = quest.id, title = quest.title }
                return Next(i + 1)
            end
            waited = waited + GONE_STEP
            if waited >= GONE_WAIT then return Finish(false) end
            C_Timer.After(GONE_STEP, Check)
        end
        C_Timer.After(GONE_STEP, Check)
    end
    Next(1)
end
