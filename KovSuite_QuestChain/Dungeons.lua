-- KovSuite - Quest Chain: mazmorras y bandas
-- Separa las misiones de cada mazmorra según la entrada: las que hay que llevar aceptadas, las
-- cadenas que hay que completar fuera antes, las de dentro y las que no necesitan entrar.
-- Las mazmorras, sus entradas y sus misiones salen de QuestieDB.

local _, ns = ...

local WORK_MS = 6            -- tiempo máximo por fotograma al buscar las misiones relacionadas
local MAX_PER_OBJECTIVE = 2  -- si algo se consigue en más mazmorras, no es propio de ninguna

local RAIDS = {
    [1977] = true, [2159] = true, [2677] = true, [2717] = true, -- Zul'Gurub, Onyxia, Alanegra, Núcleo
    [3428] = true, [3429] = true, [3456] = true, [16597] = true, -- Ahn'Qiraj (dos), Naxxramas, Hyjal
}
-- Tranvía, salas de JcJ y campos de batalla: QuestieDB los guarda junto a las mazmorras
local EXCLUDED = { [2257] = true, [2597] = true, [2917] = true, [2918] = true, [3277] = true, [3358] = true }
-- Partes de una misma mazmorra que QuestieDB trata por separado
local MERGE = {
    [10001] = 2017,
    [10022] = 2557, [10023] = 2557, [10024] = 2557, [10025] = 2557, [10026] = 2557, [10027] = 2557,
    [17803] = 1584, [17804] = 1583,
}

-- Nivel que exige cada una en la puerta: lo dice el propio juego («You must be at least level 10 to
-- enter»; tabla MapDifficulty de wago.tools, 1.60.1.71619)
local ENTRY_LEVEL = {
    [2437] = 10, [1581] = 10, [718] = 10, [209] = 11, [717] = 15, [719] = 15, -- Sima, Minas, Lamentos, Colmillo, Mazmorras, Brazanegra
    [721] = 19, [796] = 20, [491] = 25, [2100] = 25, [1337] = 30, [2557] = 31, -- Gnomeregan, Monasterio, Horado, Maraudon, Uldaman, La Masacre
    [2057] = 33, [722] = 35, [2017] = 37, [1176] = 39, [1584] = 42, [1477] = 45, -- Scholomance, Zahúrda, Stratholme, Zul'Farrak, Profundidades, Templo
    [1583] = 48, [2717] = 50, -- Cumbre, Núcleo
}
-- Por si no consta ninguna misión que llevar: el mínimo que les pone el buscador de grupos (GroupFinderActivity)
local ADVISED_LEVEL = {
    [16919] = 13, [16611] = 15, [16732] = 26, [16544] = 28, [16550] = 35, [16842] = 40, [16620] = 48, -- Thanes, Lordaeron, Humedales, Dalaran, Ciudad Sumergida, Krol'dok, Alcaz
    [16554] = 55, [16667] = 58, [16597] = 60, [16871] = 60, -- Blackmaw, Shaper's Terrace, Hyjal, Barrow Deeps
    [1977] = 60, [2159] = 60, [2677] = 60, [3428] = 60, [3429] = 60, [3456] = 60, -- Zul'Gurub, Onyxia, Alanegra, Ahn'Qiraj (dos), Naxxramas
}

local ctx                         -- lo que presta Data.lua (tablas de QuestieDB e índice)
local dungeons, ordered = {}, {}
local byCategory, inside = {}, {} -- área -> mazmorra: por categoría de la misión y por lugar físico
local instanceToArea = {}

---------------------------------------------------------------------
-- Lista de mazmorras
---------------------------------------------------------------------
local function AddEntrances(dungeon, locations)
    for _, point in ipairs(locations or {}) do
        local area, x, y = point[1], point[2], point[3]
        local known = false
        for _, e in ipairs(dungeon.entrances) do known = known or (e.area == area and e.x == x and e.y == y) end
        if x and y and not known then
            dungeon.entrances[#dungeon.entrances + 1] =
                { area = area, map = ctx.MapOfArea(area), zone = ctx.AreaName(area), x = x, y = y }
        end
    end
end

local function MedianLevel(list)
    local levels = {}
    for _, entry in ipairs(list) do
        if entry.level > 0 then levels[#levels + 1] = entry.level end
    end
    table.sort(levels)
    return levels[math.ceil(#levels / 2)] or 0
end

-- La llama Data.lua al terminar el índice de misiones
function ns.BuildDungeons(context)
    ctx = context
    local zones = ctx.zones
    local source = zones and zones.private and zones.private.dungeons
    if type(source) ~= "table" then error("QuestieDB no trae la lista de mazmorras") end
    instanceToArea = zones.instanceIdToAreaId or {}

    for area, info in pairs(source) do
        local id = MERGE[area] or area
        if not EXCLUDED[id] then
            local dungeon = dungeons[id]
            if not dungeon then
                dungeon = { id = id, raid = RAIDS[id] or false, entrances = {}, own = {}, related = {}, follow = {} }
                dungeons[id] = dungeon
            end
            if id == area then dungeon.english = info[1] end
            byCategory[area], inside[area] = id, id
            for _, other in ipairs(info[2] or {}) do
                byCategory[other] = id
                -- algunas (133, 978, 1517…) son también la zona de fuera: no significan "dentro"
                if not ctx.parents[other] or ctx.parents[other] == area then inside[other] = id end
            end
        end
    end
    for area, id in pairs(MERGE) do
        if dungeons[id] then byCategory[area], inside[area] = id, id end
    end
    for area, id in pairs(MERGE) do
        if dungeons[id] and source[area] then AddEntrances(dungeons[id], source[area][4]) end
    end
    for id, dungeon in pairs(dungeons) do
        AddEntrances(dungeon, source[id] and source[id][4])
        table.sort(dungeon.entrances, function(p, q)
            if p.area ~= q.area then return p.area < q.area end
            return p.x < q.x
        end)
    end
    -- subzonas interiores que solo constan por su zona superior
    for area, parent in pairs(ctx.parents) do
        local id = source[parent] and inside[parent]
        if id and not byCategory[area] then byCategory[area], inside[area] = id, id end
    end

    for _, entry in ipairs(ctx.index) do
        local id = byCategory[entry.area]
        if id then
            entry.dungeon = id
            local own = dungeons[id].own
            own[#own + 1] = entry
        end
    end
    -- las de otras expansiones no tienen misiones en Forever: se quedan fuera
    for id, dungeon in pairs(dungeons) do
        if #dungeon.own > 0 then
            dungeon.name = ctx.AreaName(id) or dungeon.english or ("Mazmorra " .. id)
            dungeon.norm = ns.Normalize(dungeon.name)
            dungeon.normEnglish = ns.Normalize(dungeon.english)
            dungeon.level = MedianLevel(dungeon.own)
            ordered[#ordered + 1] = dungeon
        end
    end
    table.sort(ordered, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.norm < b.norm
    end)
end

function ns.Dungeon(id)
    local dungeon = id and dungeons[id]
    return dungeon and dungeon.name and dungeon or nil
end

function ns.Dungeons(raid)
    local list = {}
    for _, dungeon in ipairs(ordered) do
        if dungeon.raid == raid then list[#list + 1] = dungeon end
    end
    return list
end

-- Por nombre, en el idioma del juego o en inglés. Si hay varias, la de nombre más corto.
function ns.FindDungeon(text)
    local words, best = {}, nil
    for word in ns.Normalize(text):gmatch("%S+") do words[#words + 1] = word end
    if #words == 0 then return nil end
    local function Matches(name)
        for _, word in ipairs(words) do
            if not name:find(word, 1, true) then return false end
        end
        return true
    end
    for _, dungeon in ipairs(ordered) do
        if (Matches(dungeon.norm) or Matches(dungeon.normEnglish)) and (not best or #dungeon.norm < #best.norm) then
            best = dungeon
        end
    end
    return best and best.id
end

-- Mazmorra en la que está el personaje, o nil
function ns.CurrentDungeon()
    if not GetInstanceInfo then return nil end
    local name, kind, _, _, _, _, _, instanceID = GetInstanceInfo()
    if kind ~= "party" and kind ~= "raid" then return nil end
    local area = instanceToArea[instanceID]
    local id = area and (inside[area] or byCategory[area])
    if ns.Dungeon(id) then return id end
    for _, dungeon in ipairs(ordered) do
        if dungeon.name == name then return dungeon.id end
    end
end

---------------------------------------------------------------------
-- Misiones de otra categoría que también llevan a la mazmorra
---------------------------------------------------------------------
local places = { npc = {}, object = {} }

-- Dónde está un PNJ u objeto: { ids = mazmorras, outside = también fuera }, o false si no consta
local function Place(kind, id)
    local hit = places[kind][id]
    if hit ~= nil then return hit end
    local db, place = kind == "npc" and ctx.N or ctx.O, nil
    local function Add(area)
        if type(area) ~= "number" or area <= 0 then return end
        place = place or { ids = {}, outside = false }
        if inside[area] then place.ids[inside[area]] = true else place.outside = true end
    end
    for area in pairs(db.Get(id, "spawns") or {}) do Add(area) end
    if not place then Add(db.Get(id, "zoneID")) end
    places[kind][id] = place or false
    return places[kind][id]
end

-- Mazmorras donde se cumple un objetivo: { ids }, cuántas, si también se cumple fuera, si consta
local function Locate(npcs, objects)
    local ids, count, outside, known = {}, 0, false, false
    for kind, list in pairs({ npc = npcs or {}, object = objects or {} }) do
        for _, id in pairs(list) do
            local place = Place(kind, id)
            if place then
                known = true
                outside = outside or place.outside
                for dungeon in pairs(place.ids) do
                    if not ids[dungeon] then ids[dungeon], count = true, count + 1 end
                end
            end
        end
    end
    return ids, count, outside, known
end

-- Llama a visit(ids, count, outside, known) por cada objetivo. No incluye la entrega.
local function EachObjective(questID, visit)
    local Q, I = ctx.Q, ctx.I
    local objectives = Q.Get(questID, "objectives") or {}
    local given = Q.Get(questID, "sourceItemId")
    for _, o in pairs(objectives[1] or {}) do visit(Locate({ o[1] })) end
    for _, o in pairs(objectives[2] or {}) do visit(Locate(nil, { o[1] })) end
    for _, o in pairs(objectives[3] or {}) do
        -- el objeto que te da la propia misión solo hay que llevarlo
        if o[1] and o[1] ~= given then
            visit(Locate(I.Get(o[1], "npcDrops"), I.Get(o[1], "objectDrops")))
        end
    end
    for _, o in pairs(objectives[5] or {}) do
        if type(o) == "table" and type(o[1]) == "table" then visit(Locate(o[1])) end
    end
    local function Areas(spawns)
        if type(spawns) ~= "table" then return end
        local ids, count, outside, known = {}, 0, false, false
        for area in pairs(spawns) do
            known = true
            local id = inside[area]
            if not id then outside = true
            elseif not ids[id] then ids[id], count = true, count + 1 end
        end
        if known then visit(ids, count, outside, true) end
    end
    local trigger = Q.Get(questID, "triggerEnd")
    Areas(trigger and trigger[2])
    for _, extra in pairs(Q.Get(questID, "extraObjectives") or {}) do Areas(extra[1]) end
end

local function FindRelated(entry)
    local found = {}
    local function Add(ids, count, outside)
        if outside or count > MAX_PER_OBJECTIVE then return end
        for dungeon in pairs(ids) do found[dungeon] = true end
    end
    EachObjective(entry.id, Add)
    local finish = ctx.Q.Get(entry.id, "finishedBy") or {}
    Add(Locate(finish[1], finish[2]))
    for id in pairs(found) do
        if id ~= entry.dungeon then
            local related = dungeons[id].related
            related[#related + 1] = entry
        end
    end
end

---------------------------------------------------------------------
-- Continuaciones: lo que dan al entregar una misión de la mazmorra, si solo es hablar o entregar
---------------------------------------------------------------------
-- En los datos son de otra zona («En las pesadillas», 3370, que abre «El fragmento brillante» de las Cuevas de
-- los Lamentos). También vale que el objetivo sea hablar con un personaje amistoso («El vigilante de piedra»,
-- 2954, de la cadena de Uldaman). Si pide algo más o lleva a otra mazmorra, la cadena se corta ahí.
local TALK_ICON = 5 -- así marca QuestieDB los objetivos de criatura que son hablar con ella
local function TalkObjective(kind, o)
    if kind ~= 1 or type(o) ~= "table" or not o[1] or o[3] ~= TALK_ICON or not ctx.N.Get(o[1], "friendlyToFaction") then return false end
    local _, count, outside = Locate({ o[1] })
    return count == 0 or outside
end

local function OnlyTalk(entry, dungeon)
    local Q, id = ctx.Q, entry.id
    if entry.dungeon or entry.repeatable or ns.IsEvent(id) then return false end
    local given, talks = Q.Get(id, "sourceItemId"), false
    for kind, list in pairs(Q.Get(id, "objectives") or {}) do
        for _, o in pairs(type(list) == "table" and list or {}) do
            if TalkObjective(kind, o) then talks = true
            elseif not (kind == 3 and type(o) == "table" and o[1] and o[1] == given) then return false end
        end
    end
    -- el juego comprueba algo aparte: si no consta que sea hablar, puede ser un evento o una escolta
    if not talks and math.floor((Q.Get(id, "specialFlags") or 0) / 2) % 2 == 1 then return false end
    if Q.Get(id, "triggerEnd") or next(Q.Get(id, "extraObjectives") or {}) or next(Q.Get(id, "requiredSourceItems") or {}) then return false end
    local from, to = Q.Get(id, "startedBy") or {}, Q.Get(id, "finishedBy") or {}
    if not (next(from[1] or {}) or next(from[2] or {})) or not (next(to[1] or {}) or next(to[2] or {})) then return false end
    if not talks and ns.TalkUnclear(id) then return false end
    local ids, count, outside = Locate(from[1], from[2])
    if count > 0 and not outside and not ids[dungeon] then return false end
    local _, ends, endsOutside = Locate(to[1], to[2])
    return ends == 0 or endsOutside
end

local function AddFollowUps(Pause)
    local opens = {} -- misión -> las que la piden
    for _, entry in ipairs(ctx.index) do
        local before = ctx.Q.Get(entry.id, "preQuestSingle")
        if not (before and next(before)) then before = ctx.Q.Get(entry.id, "preQuestGroup") end
        for _, pre in pairs(before or {}) do
            pre = math.abs(pre)
            opens[pre] = opens[pre] or {}
            table.insert(opens[pre], { entry = entry, before = before })
        end
        Pause()
    end
    for _, dungeon in ipairs(ordered) do
        local member, queue = {}, {}
        local function Join(id)
            if not member[id] then member[id], queue[#queue + 1] = true, id end
        end
        for _, entry in ipairs(dungeon.own) do Join(entry.id) end
        for _, entry in ipairs(dungeon.related) do
            local work, _, guess = ns.WorkIn(entry.id, dungeon.id)
            if work == "inside" and not guess then Join(entry.id) end
        end
        local i = 1
        while queue[i] do
            for _, link in ipairs(opens[queue[i]] or {}) do
                local id, all = link.entry.id, true
                -- si también pide misiones de fuera, no es solo la continuación
                for _, pre in pairs(link.before) do all = all and member[math.abs(pre)] == true end
                if all and not member[id] and OnlyTalk(link.entry, dungeon.id) then
                    Join(id)
                    dungeon.follow[id] = true
                    dungeon.own[#dungeon.own + 1] = link.entry
                end
            end
            i = i + 1
        end
        Pause()
    end
end

function ns.IsFollowUp(id, dungeonID)
    local dungeon = dungeons[dungeonID]
    return dungeon ~= nil and dungeon.follow[id] == true
end

ns.relatedState = nil -- nil = sin empezar, "working", "ready" o "error"
local worker, job = CreateFrame("Frame"), nil
worker:Hide()
worker:SetScript("OnUpdate", function(self)
    local ok, err = coroutine.resume(job)
    if ok and coroutine.status(job) ~= "dead" then return end
    self:Hide()
    ns.relatedState = ok and "ready" or "error"
    if not ok then geterrorhandler()(err) end
    if ns.OnRelatedReady then ns.OnRelatedReady() end
end)

-- Se busca una sola vez, la primera que se abre la pestaña
function ns.StartRelated()
    if ns.relatedState or not ctx then return end
    ns.relatedState = "working"
    job = coroutine.create(function()
        local start = debugprofilestop()
        local function Pause()
            if debugprofilestop() - start > WORK_MS then
                coroutine.yield()
                start = debugprofilestop()
            end
        end
        for _, entry in ipairs(ctx.index) do
            FindRelated(entry)
            Pause()
        end
        AddFollowUps(Pause)
        for _, dungeon in ipairs(ordered) do
            ns.GuideLevel(dungeon.id)
            Pause()
        end
    end)
    worker:Show()
end

---------------------------------------------------------------------
-- Dentro o fuera
---------------------------------------------------------------------
local STATE_ORDER = { ready = 1, active = 2, available = 3, blocked = 4, done = 5, never = 6 }

local function InLog(state) return state == "ready" or state == "active" end

local function AllInside(sources, dungeon)
    for _, source in ipairs(sources) do
        if not (source.spot and inside[source.spot.area] == dungeon) then return false end
    end
    return #sources > 0
end

local function StartsInside(id, dungeon) return AllInside(ns.Starters(id), dungeon) end
local function EndsInside(id, dungeon) return AllInside(ns.Finishers(id), dungeon) end

-- La da y la recoge el mismo: si no constan objetivos, es que faltan en los datos
local function SameGiver(id)
    local from, to = ctx.Q.Get(id, "startedBy") or {}, ctx.Q.Get(id, "finishedBy") or {}
    for kind = 1, 2 do
        for _, a in pairs(from[kind] or {}) do
            for _, b in pairs(to[kind] or {}) do
                if a == b then return true end
            end
        end
    end
    return false
end

-- Sin texto de objetivos no hay nada que hacer: es solo hablar con quien la da (la segunda «Restaurar el
-- collar», 2361, de Uldaman). No es que falten datos.
local function HasText(id)
    local text = ctx.Q.Get(id, "objectivesText")
    return type(text) == "table" and next(text) ~= nil or type(text) == "string" and text ~= ""
end

-- La da y la recoge el mismo y tiene texto de objetivos, que no constan: no se sabe si es solo hablar
function ns.TalkUnclear(id) return HasText(id) and SameGiver(id) end

-- ¿Se entrega fuera y abre otra que solo se hace dentro? Hacerla dentro obligaría a salir a entregarla y volver a
-- entrar: «Gnogaine» (2926, Gnomeregan), «La carne no miente» (5212, Stratholme) y «La recuperación del collar»
-- (2283, Uldaman).
local function OpensInside(id, dungeon)
    if EndsInside(id, dungeon) then return false end
    for _, entry in ipairs(dungeons[dungeon].own) do
        local opens = false
        for _, field in ipairs({ "preQuestSingle", "preQuestGroup" }) do
            for _, pre in pairs(ctx.Q.Get(entry.id, field) or {}) do opens = opens or math.abs(pre) == id end
        end
        if opens and not entry.repeatable then
            local needs = EndsInside(entry.id, dungeon)
            EachObjective(entry.id, function(ids, _, outside) needs = needs or (ids[dungeon] and not outside) end)
            if needs then return true end
        end
    end
    return false
end

-- Dónde se hace una misión: "inside", "outside" u "other" (otra mazmorra, con su ID).
-- El tercer valor avisa: "unknown" si se supone porque no consta el sitio, "both" si también se puede fuera.
local workCache = {}
local function Work(id, dungeon)
    local key = dungeon .. ":" .. id
    local hit = workCache[key]
    if hit then return hit[1], hit[2], hit[3] end
    local here, both, other, unknown, any = false, false, nil, false, false
    local either, total = 0, 0 -- objetivos que se cumplen tanto dentro como fuera, y cuántos hay
    EachObjective(id, function(ids, _, outside, known)
        any, total = true, total + 1
        if known and outside and ids[dungeon] then either = either + 1 end
        if not known then unknown = true
        elseif outside then
            both = both or ids[dungeon] == true
        else
            if ids[dungeon] then here = true else other = other or next(ids) end
        end
    end)
    local entry, guess = ctx.byID[id], nil
    local own = entry and entry.dungeon == dungeon
    if own and not here and not other then
        -- specialFlags 2: se completa con algo que el juego comprueba aparte (escolta, evento…)
        local event = math.floor((ctx.Q.Get(id, "specialFlags") or 0) / 2) % 2 == 1
        unknown = unknown or ((event or not any and HasText(id)) and SameGiver(id))
    end
    if not here and not other then
        if EndsInside(id, dungeon) then
            here = true
        elseif own and both then
            -- lo que vale en los dos sitios se hace dentro, salvo que así haya que entrar dos veces
            if not OpensInside(id, dungeon) then here, guess = true, "both" end
        elseif own and unknown then
            here, guess = true, "unknown" -- es de la mazmorra y no consta dónde: mejor llevarla
        end
    end
    hit = { here and "inside" or other and "other" or "outside", not here and other or nil, guess,
            either > 0 and (either == total and "all" or "some") or nil }
    workCache[key] = hit
    return hit[1], hit[2], hit[3]
end

-- ¿Se puede hacer tanto dentro como fuera? "all", entera; "some", solo una parte; nil, no. Las piedras de
-- energía de Uldaman (2418), por ejemplo, las sueltan los enanos de la mazmorra y los de la excavación.
function ns.Either(id, dungeon)
    local state = ns.State(id)
    if state == "ready" or state == "done" then return nil end
    Work(id, dungeon)
    return workCache[dungeon .. ":" .. id][4]
end

-- Para la ruta (Route.lua)
ns.WorkIn = Work
function ns.InsideArea(area) return area and inside[area] or nil end -- mazmorra a la que pertenece un área interior

-- ¿Se cumple dentro de esa mazmorra este objetivo (un elemento de ns.WorkPlaces)?
function ns.PlaceInside(place, dungeon)
    for area in pairs(place.areas) do
        if inside[area] == dungeon then return true end
    end
    return false
end

-- ¿Hay que entrar para dar por hecho este paso? Lo que se puede hacer dentro se hace dentro, aunque también
-- valga fuera; la excepción es OpensInside.
local function NeedsEntry(id, state, dungeon)
    if state == "ready" then return EndsInside(id, dungeon) end
    return Work(id, dungeon) == "inside" or (state ~= "active" and StartsInside(id, dungeon))
end

-- Devuelve la fase, los pasos pendientes de antes y, si depende de otra de dentro, cuál:
--   "accept"  se coge fuera y se hace dentro: hay que llevarla aceptada
--   "inside"  se coge dentro, o la abre algo que se hace dentro
--   "outside" no hace falta entrar
--   "unsure"  es de la mazmorra, pero no consta quién la da
local function Phase(id, state, dungeon)
    if InLog(state) then
        local inDungeon
        if state == "ready" then inDungeon = EndsInside(id, dungeon) else inDungeon = Work(id, dungeon) == "inside" end
        return inDungeon and "accept" or "outside", {}
    end
    local before = {}
    for _, step in ipairs(ns.Path(id)) do
        local carried = step.carry and InLog(step.state)
        if step.id ~= id and not step.done and not carried then
            local needs
            if step.carry then needs = StartsInside(step.id, dungeon) -- basta con haberla cogido
            else needs = NeedsEntry(step.id, step.state, dungeon) end
            if needs then return "inside", {}, step.id end
            before[#before + 1] = step
        end
    end
    if StartsInside(id, dungeon) then return "inside", {} end
    local entry = ctx.byID[id]
    if entry and entry.dungeon == dungeon and #ns.Starters(id) == 0 then return "unsure", before end
    return Work(id, dungeon) == "inside" and "accept" or "outside", before
end

-- Para limpiar el diario: misión -> { name, raid }, las de la mazmorra y las que se hacen dentro
function ns.DungeonQuests()
    local map = {}
    for _, dungeon in ipairs(ordered) do
        local place = { name = dungeon.name, raid = dungeon.raid }
        for _, entry in ipairs(dungeon.related) do map[entry.id] = map[entry.id] or place end
    end
    for _, dungeon in ipairs(ordered) do
        for _, entry in ipairs(dungeon.own) do map[entry.id] = { name = dungeon.name, raid = dungeon.raid } end
    end
    return map
end

-- Mazmorra en la que se coge, si solo se coge dentro
function ns.StartsInDungeon(id)
    local sources = ns.Starters(id)
    for _, dungeon in ipairs(ordered) do
        if AllInside(sources, dungeon.id) then return dungeon.name end
    end
end

-- Reparte las misiones de la mazmorra. Se calcula una vez por refresco de la ventana.
local sorted, logged = {}, nil
local clearStates = ns.ClearCache
function ns.ClearCache()
    clearStates()
    sorted, logged = {}, nil
end

-- Misiones que el propio diario del juego agrupa bajo ese nombre. Las de cabeceras plegadas no salen.
local function LoggedUnder(norm)
    if not logged then
        logged = {}
        local group
        for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
            local info = C_QuestLog.GetInfo(i)
            if info and info.isHeader then
                local key = ns.Normalize(info.title or "")
                logged[key] = logged[key] or {}
                group = logged[key]
            elseif info and group and (info.questID or 0) > 0 and not info.isHidden and not info.isTask then
                group[#group + 1] = info
            end
        end
    end
    return logged[norm] or {}
end

local function SortItems(items)
    table.sort(items, function(a, b)
        if a.state ~= b.state then return STATE_ORDER[a.state] < STATE_ORDER[b.state] end
        if a.entry.level ~= b.entry.level then return a.entry.level < b.entry.level end
        if a.entry.norm ~= b.entry.norm then return a.entry.norm < b.entry.norm end
        return a.entry.id < b.entry.id
    end)
end

-- "carried": están en el diario, pero ya no hay que entrar por ellas (listas para entregar fuera, sobre todo)
local SECTIONS = { "accept", "carried", "before", "inside", "outside", "unsure", "done", "never", "repeatable", "related" }

-- Nivel que piden una misión sin coger y los pasos que le faltan, si es mayor que el tuyo; si no, nil.
-- Las que hay que llevar y piden más nivel no impiden entrar: hoy no se pueden coger.
function ns.LevelNeeded(item)
    if item.state ~= "blocked" and item.state ~= "available" then return nil end
    local need = ctx.Q.Get(item.entry.id, "requiredLevel") or 0
    for _, step in ipairs(item.before or {}) do
        need = math.max(need, ctx.Q.Get(step.id, "requiredLevel") or 0)
    end
    return need > (UnitLevel("player") or 0) and need or nil
end

-- Lo mismo para una de dentro, contando toda su cadena
local function InsideLevel(id)
    local need = 0
    for _, step in ipairs(ns.Path(id)) do
        if not step.done and not InLog(step.state) then need = math.max(need, ctx.Q.Get(step.id, "requiredLevel") or 0) end
    end
    return need > (UnitLevel("player") or 0) and need or nil
end

-- { accept = { { entry, state, before, via, guess, low } }, before = …, have = en el diario, total = …, low = … }
-- low: en cada misión, el nivel que le falta; en el total, cuántas son. Esas no cuentan en total.
local function Sort(dungeon)
    if sorted[dungeon.id] then return sorted[dungeon.id] end
    local result, used = { have = 0, total = 0, low = 0, finished = 0 }, {}
    for _, key in ipairs(SECTIONS) do result[key] = {} end
    sorted[dungeon.id] = result

    local function Classify(entry, state)
        local phase, before, via = Phase(entry.id, state, dungeon.id)
        local _, _, guess = Work(entry.id, dungeon.id)
        return phase, { entry = entry, state = state, before = before, via = via, guess = guess }
    end
    local loose = {}
    for _, entry in ipairs(dungeon.own) do
        local state = ns.State(entry.id)
        local key, item = nil, { entry = entry, state = state }
        if state == "done" or state == "never" then
            key = state
            if state == "done" and entry.mine then result.finished = result.finished + 1 end
        elseif entry.repeatable and not InLog(state) then
            key = "repeatable"
        else
            key, item = Classify(entry, state)
        end
        if key == "outside" then loose[#loose + 1] = item else table.insert(result[key], item) end
    end
    for _, entry in ipairs(dungeon.related) do
        local state = ns.State(entry.id)
        local key, item = "related", { entry = entry, state = state }
        if InLog(state) then
            local phase, classified = Classify(entry, state)
            if phase == "accept" then key, item = phase, classified end -- ya la llevas y sirve dentro
        end
        table.insert(result[key], item)
    end
    -- pasos de fuera que abren las que hay que llevar, sean o no de la mazmorra
    for _, item in ipairs(result.accept) do
        for _, step in ipairs(item.before) do
            local entry = ctx.byID[step.id]
            if entry and not used[step.id] then
                used[step.id] = true
                table.insert(result.before, { entry = entry, state = step.state })
            end
        end
    end
    -- si una de estas solo hay que llevarla para poder coger otra, su sitio es "antes"
    for i = #result.accept, 1, -1 do
        if used[result.accept[i].entry.id] then table.remove(result.accept, i) end
    end
    for _, item in ipairs(result.accept) do
        item.low = ns.LevelNeeded(item)
        if item.low then
            if item.entry.mine then result.low = result.low + 1 end
        else
            result.total = result.total + 1
            if InLog(item.state) then result.have = result.have + 1 end
        end
    end
    -- fromLevel: si ahora no hay nada que hacer dentro por falta de nivel, desde cuál lo habrá
    local open, from = result.total > 0, nil
    local function Consider(need)
        if need then from = math.min(from or need, need) else open = true end
    end
    for _, item in ipairs(result.accept) do
        if item.low and item.entry.mine then Consider(item.low) end
    end
    for _, item in ipairs(result.inside) do
        if item.entry.mine and not open then Consider(InsideLevel(item.entry.id)) end
    end
    result.fromLevel = not open and from or nil
    -- también los pasos que abren las que se hacen enteras fuera
    local accepted = {}
    for _, item in ipairs(result.accept) do accepted[item.entry.id] = true end
    for _, item in ipairs(loose) do
        for _, step in ipairs(item.before) do
            local entry = ctx.byID[step.id]
            if entry and not used[step.id] and not accepted[step.id] then
                used[step.id] = true
                table.insert(result.before, { entry = entry, state = step.state })
            end
        end
    end
    for _, item in ipairs(loose) do
        if not used[item.entry.id] then table.insert(InLog(item.state) and result.carried or result.outside, item) end
    end
    -- las que el juego pone en esta mazmorra y los datos no
    local placed = {}
    for _, entry in ipairs(dungeon.own) do placed[entry.id] = true end
    for _, item in ipairs(result.accept) do placed[item.entry.id] = true end
    for _, info in ipairs(LoggedUnder(dungeon.norm)) do
        local id = info.questID
        if not placed[id] and not used[id] then
            placed[id] = true
            for i = #result.related, 1, -1 do
                if result.related[i].entry.id == id then table.remove(result.related, i) end
            end
            local entry = ctx.byID[id]
            table.insert(result.carried, {
                entry = entry or { id = id, level = info.level or 0, norm = ns.Normalize(info.title or ""), mine = true },
                state = C_QuestLog.IsComplete(id) and "ready" or "active", before = {},
                title = not entry and (info.title or ("Misión " .. id)) or nil, -- no consta en los datos: sin ficha
            })
        end
    end
    for _, key in ipairs(SECTIONS) do SortItems(result[key]) end
    return result
end

-- Misiones previas: las que no son de la mazmorra, pero hacen falta para coger una que sí lo es. «Pilones
-- extraños» (92914, Shen'dralas), por ejemplo, empieza la cadena de una de Maraudon.
-- Devuelve misión -> { id = la de la mazmorra a la que antes se llega, steps = a cuántas está, count = a cuántas lleva }
function ns.LeadsTo(id)
    local dungeon = ns.Dungeon(id)
    if not dungeon then return {} end
    local result = Sort(dungeon)
    if result.leads then return result.leads end
    local leads, belongs, targets = {}, {}, {}
    local function Target(entry)
        if belongs[entry.id] then return end
        belongs[entry.id] = true
        local state = ns.State(entry.id)
        if entry.mine and state ~= "done" and state ~= "never" then targets[#targets + 1] = entry.id end
    end
    for _, entry in ipairs(dungeon.own) do Target(entry) end
    for _, item in ipairs(result.accept) do Target(item.entry) end
    for _, item in ipairs(result.carried) do
        if not item.title then Target(item.entry) end
    end
    for _, target in ipairs(targets) do
        local seen, level, steps = { [target] = true }, { target }, 0
        while #level > 0 do -- de la mazmorra hacia atrás, paso a paso
            local before = {}
            steps = steps + 1
            for _, quest in ipairs(level) do
                -- si ya la llevas, lo anterior está superado
                for _, need in ipairs(InLog(ns.State(quest)) and {} or ns.Needs(quest)) do
                    if not seen[need.id] then
                        seen[need.id] = true
                        if not belongs[need.id] then -- si es de la mazmorra, ya es ella misma un destino
                            before[#before + 1] = need.id
                            local lead = leads[need.id] or { count = 0 }
                            leads[need.id] = lead
                            lead.count = lead.count + 1
                            if not lead.steps or steps < lead.steps then lead.id, lead.steps = target, steps end
                        end
                    end
                end
            end
            level = before
        end
    end
    result.leads = leads
    return leads
end

-- Para qué sirve una misión de la ruta y en qué cadena está:
--   kind   "lead" (previa de una de la mazmorra), "follow" (continuación), "inside" o "outside" (de la mazmorra, hecha dentro o fuera)
--   target la de la mazmorra a la que lleva, o ella misma · steps: la cadena entera hasta target (ns.Path)
--   at     su puesto en la cadena, o nil · from: la que la abre · next: las de la mazmorra que abre target
--   level  el nivel que pide la cadena
function ns.Chain(quest, id)
    local dungeon = ns.Dungeon(id)
    if not dungeon then return nil end
    local result, lead = Sort(dungeon), ns.LeadsTo(id)[quest]
    if not result.opens then
        result.opens, result.chains = {}, {}
        for _, entry in ipairs(dungeon.own) do
            local state = ns.State(entry.id)
            if entry.mine and state ~= "done" and state ~= "never" and not InLog(state) then
                for _, need in ipairs(ns.Needs(entry.id)) do
                    result.opens[need.id] = result.opens[need.id] or {}
                    table.insert(result.opens[need.id], entry.id)
                end
            end
        end
    end
    if result.chains[quest] then return result.chains[quest] end
    local target = lead and lead.id or quest
    local chain = { target = target, steps = ns.Path(target), next = result.opens[target] or {}, level = 0 }
    for i, step in ipairs(chain.steps) do
        if step.id == quest then
            chain.at = i
            chain.from = i > 1 and chain.steps[i - 1].id or nil
        end
        chain.level = math.max(chain.level, ctx.Q.Get(step.id, "requiredLevel") or 0)
    end
    chain.kind = lead and "lead" or ns.IsFollowUp(quest, id) and "follow"
        or Work(quest, id) == "inside" and "inside" or "outside"
    result.chains[quest] = chain
    return chain
end

-- Las que no todos los personajes pueden hacer (profesión, hechizo) o solo salen en una festividad:
-- sin cogerlas, no impiden dar la mazmorra por completada
local function Optional(id)
    for _, field in ipairs({ "requiredSkill", "requiredSpecialization", "requiredSpell" }) do
        local value = ctx.Q.Get(id, field)
        if value and value ~= 0 then return true end
    end
    return ns.IsEvent(id)
end

-- Depende de otra que ya no se puede hacer
local function Unreachable(id)
    for _, step in ipairs(ns.Path(id)) do
        if step.id ~= id and not step.done and step.state == "never" then return true end
    end
    return false
end

-- Cuántas misiones de la mazmorra has completado y cuántas te quedan:
--   done · left · unsure (quedan, pero no consta quién las da) · complete (hechas todas; con alguna sin datos, no se da por hecha)
--   none (no hay ninguna para tu personaje) · working (aún se buscan las de otras zonas que se hacen dentro)
-- No cuentan las repetibles ni las que tu personaje no puede hacer.
function ns.DungeonProgress(id)
    local dungeon = ns.Dungeon(id)
    if not dungeon then return { done = 0, left = 0, unsure = 0 } end
    local result = Sort(dungeon)
    if result.progress then return result.progress end
    -- quests: las que se cuentan, hechas o no
    local p, unsure = { done = 0, left = 0, unsure = 0, quests = {}, working = ns.relatedState == "working" }, {}
    for _, item in ipairs(result.unsure) do unsure[item.entry.id] = true end
    local function Count(entry)
        local state = ns.State(entry.id)
        local before = p.left + p.done
        if InLog(state) then
            p.left = p.left + 1
        elseif not entry.mine or entry.repeatable or state == "never" then
            return
        elseif state == "done" then
            p.done = p.done + 1
        elseif Optional(entry.id) or Unreachable(entry.id) then
            return
        elseif unsure[entry.id] then
            p.unsure = p.unsure + 1
        else
            p.left = p.left + 1
        end
        if p.left + p.done > before then p.quests[#p.quests + 1] = entry.id end
    end
    for _, entry in ipairs(dungeon.own) do Count(entry) end
    for _, entry in ipairs(dungeon.related) do
        local work, _, guess = Work(entry.id, dungeon.id)
        if work == "inside" and not guess then Count(entry) end
    end
    for _, item in ipairs(result.carried) do
        if item.title then p.left = p.left + 1 end -- en el diario, pero no consta en los datos
    end
    p.complete = not p.working and p.left == 0 and p.unsure == 0 and p.done > 0
    p.none = not p.working and p.left == 0 and p.done == 0 and p.unsure == 0
    result.progress = p
    return p
end

-- Nivel mínimo de la guía: el menor con el que se puede coger alguna de las misiones que hay que llevar
-- aceptadas, contando su cadena. Cuentan las de tu facción y clase, también las ya hechas, para que no cambie.
-- known: solo si ya está calculado (al acabar StartRelated lo están todos), para no dar tirones.
local guideLevels = {}
function ns.GuideLevel(id, known)
    local dungeon = ns.Dungeon(id)
    if not dungeon then return nil end
    if guideLevels[id] == nil and not known then
        local lowest
        for _, entry in ipairs(dungeon.own) do
            if entry.dungeon == id and entry.mine and not entry.repeatable and not Optional(entry.id)
                and #ns.Starters(entry.id) > 0 and Work(entry.id, id) == "inside" then
                local need, outside = 1, true
                for _, step in ipairs(ns.Path(entry.id)) do
                    outside = outside and not StartsInside(step.id, id)
                    need = math.max(need, ctx.Q.Get(step.id, "requiredLevel") or 0)
                end
                if outside then lowest = math.min(lowest or need, need) end
            end
        end
        guideLevels[id] = lowest or ADVISED_LEVEL[id] or false
    end
    return guideLevels[id] or nil
end

-- "Misiones desde nivel 20 · Se entra desde nivel 25", con lo que conste, o nil
function ns.EntryText(id)
    local guide, door, parts = ns.GuideLevel(id), ENTRY_LEVEL[id], {}
    if guide then parts[1] = ("Misiones desde nivel %d"):format(guide) end
    if door then parts[#parts + 1] = ("Se entra desde nivel %d"):format(door) end
    return #parts > 0 and table.concat(parts, " · ") or nil
end

-- Por qué tu nivel aún no da para entrar (texto completo y corto para las tarjetas), o nil: no llegas al
-- mínimo de la guía o al de la puerta, o todas las misiones que te quedan en ella piden más
function ns.TooLow(id)
    local dungeon, level = ns.Dungeon(id), UnitLevel("player") or 0
    if not dungeon then return nil end
    local guide, door = ns.GuideLevel(id) or 0, ENTRY_LEVEL[id] or 0
    if level < door and door >= guide then
        return ("Aún no puedes entrar: necesitas nivel %d"):format(door), ("Necesitas nivel %d"):format(door)
    end
    local from = level < guide and guide or Sort(dungeon).fromLevel
    if from then return ("Espera antes de entrar: sus misiones piden nivel %d"):format(from), ("Misiones desde nivel %d"):format(from) end
end

-- Para las tarjetas: cuántas llevas ya, cuántas hay que llevar aceptadas, lo completado y cuántas piden más nivel
function ns.DungeonCounts(id)
    local dungeon = ns.Dungeon(id)
    if not dungeon then return 0, 0, ns.DungeonProgress(id), 0 end
    local result = Sort(dungeon)
    return result.have, result.total, ns.DungeonProgress(id), result.low
end

-- Qué hay que hacer: "collect" (con el objeto), "kill", "object", "talk" o "event"
function ns.QuestKind(id)
    local objectives = ctx.Q.Get(id, "objectives") or {}
    local given = ctx.Q.Get(id, "sourceItemId")
    for _, o in pairs(objectives[3] or {}) do
        if o[1] and o[1] ~= given then return "collect", o[1] end
    end
    if next(objectives[5] or {}) then return "kill" end
    for _, o in pairs(objectives[1] or {}) do
        return ctx.N.Get(o[1], "friendlyToFaction") and "talk" or "kill"
    end
    if next(objectives[2] or {}) then return "object" end
    return ctx.Q.Get(id, "triggerEnd") and "event" or "talk"
end

-- Para la ficha: fase de una misión respecto a la mazmorra, y dónde se hace
function ns.QuestPlace(id, dungeonID)
    if not ns.Dungeon(dungeonID) then return nil end
    local state = ns.State(id)
    local work, other, guess = Work(id, dungeonID)
    local place = { work = work, guess = guess, other = other and (dungeons[other].name or dungeons[other].english) }
    if state ~= "done" and state ~= "never" then
        local _
        place.phase, _, place.via = Phase(id, state, dungeonID)
    end
    return place
end

---------------------------------------------------------------------
-- Lista de una mazmorra
---------------------------------------------------------------------
-- Devuelve las secciones { key, items } y el recuento { have, total, finished }
function ns.DungeonList(id, text)
    local dungeon, db = ns.Dungeon(id), ns.DB()
    local list, words = {}, {}
    if not dungeon then return list, { have = 0, total = 0, finished = 0 } end
    for word in ns.Normalize(text):gmatch("%S+") do words[#words + 1] = word end
    local function Visible(item)
        if (db.onlyMine and not item.entry.mine) or (db.hideDone and item.state == "done") then return false end
        for _, word in ipairs(words) do
            if not item.entry.norm:find(word, 1, true) then return false end
        end
        return true
    end
    local result = Sort(dungeon)
    for i, key in ipairs(SECTIONS) do
        list[i] = { key = key, items = {} }
        for _, item in ipairs(result[key]) do
            if Visible(item) then table.insert(list[i].items, item) end
        end
    end
    return list, result
end

---------------------------------------------------------------------
-- Preparar la visita
---------------------------------------------------------------------
-- De todos los que la dan, mejor uno del mapa donde estás; si no, uno que se pueda marcar
local function BestSource(sources)
    local here, best, score = ns.PlayerMap(), nil, -1
    for _, source in ipairs(sources) do
        local spot, s = source.spot, 0
        if spot and spot.map and spot.x then s = spot.map == here and 2 or 1 end
        if s > score then best, score = source, s end
    end
    return best
end
ns.BestSource = BestSource

local function FirstReason(id)
    local _, reasons = ns.State(id)
    for _, reason in ipairs(reasons) do
        if reason.kind ~= "unknown" then return reason.text end
    end
end

local function Unsure(id)
    local _, reasons = ns.State(id)
    for _, reason in ipairs(reasons) do
        if reason.kind == "unknown" then return true end
    end
    return false
end

-- Lo que impide avanzar hoy aunque se siga la cadena (nivel, reputación…), o nil
local function Obstacle(item)
    local id = item.entry.id
    for _, step in ipairs(item.before) do
        if step.state == "never" then return "«" .. ns.Title(step.id) .. "»: " .. (FirstReason(step.id) or "no disponible.") end
    end
    local first = item.before[1]
    if not first then return item.state == "blocked" and (FirstReason(id) or "No consta qué falta.") or nil end
    for _, step in ipairs(item.before) do
        if step.state ~= "blocked" then return nil end
    end
    return "«" .. ns.Title(first.id) .. "»: " .. (FirstReason(first.id) or "no consta qué falta.")
end

-- "Hay 1 más que pide nivel 42", o nil
function ns.LowText(plan)
    if plan.low == 0 then return nil end
    return plan.low == 1 and ("Hay 1 más que pide nivel %d"):format(plan.lowLevel)
        or ("Hay %d más que piden nivel %d o más"):format(plan.low, plan.lowLevel)
end

-- carried: otras de la mazmorra que ya están en el diario; no cuentan para poder entrar
-- accept, before, inside, outside, unsure: elementos de cada fase; los de before dicen en leads qué abren; los de accept llevan obstacle si no se puede seguir
-- outside: misiones de la mazmorra que se hacen enteras fuera; llevan outside y, si no se puede seguir, obstacle
-- groups: por dónde empezar, por zona { name, items = { { id, state, source, unsure, leads } } }
-- low, lowLevel: cuántas piden más nivel y el menor que piden; no cuentan en total ni en pending, porque no impiden entrar
-- pending: cuántas faltan por aceptar · steps: cuántas hay que completar fuera antes
function ns.Prepare(id)
    local plan = { accept = {}, carried = {}, before = {}, inside = {}, outside = {}, unsure = {}, groups = {}, pending = 0, steps = 0, have = 0, total = 0, low = 0 }
    local dungeon = ns.Dungeon(id)
    if not dungeon then return plan end
    local result, groups, tasks, here, steps = Sort(dungeon), {}, {}, ns.PlayerMap(), {}
    local counted = {} -- pasos que hacen falta para poder entrar

    local function AddTask(questID, state)
        local source = BestSource(state == "ready" and ns.Finishers(questID) or ns.Starters(questID))
        local task = { id = questID, state = state, source = source, unsure = Unsure(questID), leads = {} }
        tasks[questID] = task
        local spot = source and source.spot
        local within = spot and inside[spot.area]
        local key, name, rank
        if state == "active" then
            key, name, rank = "active", "Ya en tu diario: complétalas", 0
        elseif source and source.uses then
            key, name, rank = "anywhere", "Donde estés", 0
        elseif within then
            key, name, rank = "in" .. within, "Dentro de " .. (dungeons[within].name or dungeons[within].english), 3
        elseif spot and (spot.map or spot.zone) then
            name = ns.MapName(spot.map) or spot.zone or "Zona desconocida"
            key, rank = spot.map or name, spot.map and spot.map == here and 1 or 2
        else
            key, name, rank = "none", "No consta dónde", 4
        end
        local group = groups[key]
        if not group then
            group = { name = name, rank = rank, items = {} }
            groups[key] = group
            plan.groups[#plan.groups + 1] = group
        end
        group.items[#group.items + 1] = task
        return task
    end

    for _, key in ipairs({ "accept", "before", "inside", "outside", "unsure" }) do
        for _, item in ipairs(result[key]) do
            if item.entry.mine then table.insert(plan[key], item) end
        end
    end
    plan.carried = result.carried
    for _, item in ipairs(plan.accept) do
        if item.low then
            plan.low, plan.lowLevel = plan.low + 1, math.min(plan.lowLevel or item.low, item.low)
        else
            plan.total = plan.total + 1
        end
        if InLog(item.state) then
            plan.have = plan.have + 1
        else
            if not item.low then plan.pending = plan.pending + 1 end
            item.obstacle = Obstacle(item)
            for _, step in ipairs(item.before) do
                if not item.low and not counted[step.id] then counted[step.id], plan.steps = true, plan.steps + 1 end
                steps[step.id] = steps[step.id] or {}
                table.insert(steps[step.id], item.entry.id)
            end
            if not item.obstacle then
                -- lo primero que se puede hacer ya para llegar a ella
                local first = { id = item.entry.id, state = item.state }
                for _, step in ipairs(item.before) do
                    if step.state ~= "blocked" then first = step break end
                end
                local task = tasks[first.id] or AddTask(first.id, first.state)
                if first.id ~= item.entry.id then table.insert(task.leads, item.entry.id) end
            end
        end
    end
    -- las de fuera también se enseñan con lo pendiente, pero no cuentan para poder entrar
    for _, item in ipairs(plan.outside) do
        item.outside, item.obstacle = true, Obstacle(item)
        for _, step in ipairs(item.before) do
            steps[step.id] = steps[step.id] or {}
            table.insert(steps[step.id], item.entry.id)
        end
    end
    for _, item in ipairs(plan.before) do item.leads = steps[item.entry.id] or {} end
    table.sort(plan.groups, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if #a.items ~= #b.items then return #a.items > #b.items end
        return a.name < b.name
    end)
    return plan
end
