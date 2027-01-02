-- KovSuite - Quest Chain: ruta de una mazmorra
-- Convierte las misiones de una mazmorra en pasos (coger, hacer cada objetivo, entregar, entrar) y
-- los ordena para tardar lo menos posible (Travel.lua calcula los viajes), sin saltarse el orden de las cadenas.
-- No dibuja nada: lo usan la lista flotante (Float.lua) y la flecha (Arrow.lua).

local _, ns = ...

local Route = {}
ns.Route = Route

local MAX_POINTS = 14      -- puntos por paso para calcular la ruta; de un enemigo pueden constar cientos
local NO_PLACE = 400       -- segundos de un paso sin coordenadas: se deja para cuando no haya nada mejor
local FRAME_MS = 4         -- tiempo máximo de cálculo por fotograma
local DETOUR = 180         -- segundos que se pueden alargar en total los viajes de antes de entrar con lo que no hace falta para entrar
local NEAR_FIRST = 60      -- segundos que se pueden alargar en total los viajes por hacer antes lo que está más cerca
local CLOSER = 0.75        -- más cerca: como mucho, esta parte de lo que se tarda hasta el siguiente paso
local MAX_ROUNDS = 40      -- vueltas de mejora, por si acaso

---------------------------------------------------------------------
-- Posiciones en metros
---------------------------------------------------------------------
local function WorldPos(map, x, y)
    if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
    local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
    if not (ok and continent and pos) then return nil end
    return continent, pos.x, pos.y
end

local function Known(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
end

-- Continente y posición del personaje, o nil si el juego no la da (dentro de una mazmorra)
function Route.Player()
    if UnitPosition then
        local ok, x, y, _, continent = pcall(UnitPosition, "player")
        if ok and Known(x) and Known(y) and Known(continent) then return continent, x, y end
    end
    if ns.CurrentDungeon() then return nil end
    local map = ns.PlayerMap()
    if not (map and C_Map.GetPlayerMapPosition) then return nil end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
    if not (ok and pos and Known(pos.x) and Known(pos.y)) then return nil end
    return WorldPos(map, pos.x, pos.y)
end

-- Rellena la posición de un sitio la primera vez que hace falta. false: no se puede saber.
local function Located(spot)
    if spot.continent == nil then
        local continent, x, y = WorldPos(spot.map, spot.x / 100, spot.y / 100)
        spot.continent, spot.wx, spot.wy = continent or false, x, y
    end
    return spot.continent
end
Route.Located = Located

-- El sitio más cercano y a cuántos metros está. Sin ninguno en este continente, el primero y nil.
function Route.Nearest(spots, continent, x, y)
    local best, bestD
    for _, spot in ipairs(spots) do
        if continent and Located(spot) == continent then
            local d = (spot.wx - x) ^ 2 + (spot.wy - y) ^ 2
            if not bestD or d < bestD then best, bestD = spot, d end
        end
    end
    return best or spots[1], bestD and math.sqrt(bestD)
end

-- Pocos puntos que representen a todos: uno por casilla, con casillas cada vez mayores
local function Thin(spots)
    if spots.points then return spots.points end
    local located = {}
    for _, spot in ipairs(spots) do
        if Located(spot) then located[#located + 1] = spot end
    end
    local points, cell = located, 40
    while #points > MAX_POINTS do
        local used = {}
        points = {}
        for _, spot in ipairs(located) do
            local key = spot.continent .. ":" .. math.floor(spot.wx / cell) .. ":" .. math.floor(spot.wy / cell)
            if not used[key] then used[key], points[#points + 1] = true, spot end
        end
        cell = cell * 1.5
    end
    spots.points = points
    return points
end

---------------------------------------------------------------------
-- De misiones a pasos
---------------------------------------------------------------------
local function InLog(state) return state == "ready" or state == "active" end

-- Los sitios de quien la da o la recoge: fuera y con coordenadas. Devuelve también quién es y si está dentro.
local function SourceSpots(sources, dungeon)
    local spots, within, elsewhere, who = {}, false, false, sources[1]
    for _, source in ipairs(sources) do
        local spot = source.spot
        local area = spot and ns.InsideArea(spot.area)
        if area == dungeon then within = true
        elseif area then elsewhere = true
        elseif ns.CanMark(spot) then
            if #spots == 0 then who = source end
            spot.name = source.from and source.from.name or source.name
            spots[#spots + 1] = spot
        end
    end
    return spots, who, #spots == 0 and within, #spots == 0 and not within and elsewhere
end

-- Los objetivos de una misión, uno por paso: { place, spots, inside, live, either }; either: también vale fuera, pero
-- lo que se puede hacer dentro va solo dentro. Las que conviene hacer antes porque abren otra de dentro van fuera,
-- salvo que ya estés dentro con la misión cogida.
-- Los sitios extra de los datos solo se usan si el objetivo no tiene otros.
local function WorkTasks(id, state, dungeon)
    local places = state == "active" and ns.PlacesLeft(id) or ns.WorkPlaces(id)
    -- si antes hay que conseguir algo para poder hacer los objetivos, primero eso
    local first = state == "active" and #places > 0 and ns.GuidePlace(id)
    if first and #first.spots > 0 then places = { first } end
    local where, either = ns.WorkIn(id, dungeon), ns.Either(id, dungeon)
    if either and where == "outside" and state == "active" and ns.CurrentDungeon() == dungeon then where = "inside" end
    local list, byObjective, base = {}, {}, false
    for _, place in ipairs(places) do base = base or not place.extra end
    for _, place in ipairs(places) do
        if not place.outer then
            place.outer = {}
            for _, spot in ipairs(place.spots) do
                if not ns.InsideArea(spot.area) then table.insert(place.outer, spot) end
            end
        end
        local live = state == "active" and place.live or nil
        local known, here = live and byObjective[live], ns.PlaceInside(place, dungeon)
        if known then
            if here and where == "inside" and not known.inside then
                known.inside, known.spots, known.either = true, {}, either and true or nil
            elseif #known.spots == 0 and not known.inside then known.spots = place.outer end
        elseif live or not (place.extra and base) then
            local task = { place = place, live = live, spots = place.outer,
                           inside = where == "inside" and (here or #place.outer == 0) }
            task.either = either == "all" or either == "some" and here and #place.outer > 0 or nil
            if task.inside then task.spots = {} end
            list[#list + 1] = task
            if live then byObjective[live] = task end
        end
    end
    if #list == 0 then
        -- no consta dónde: se enseña solo si el diario dice que falta algo o si es de dentro
        local missing
        if state == "active" then
            for _, objective in ipairs(ns.ObjectiveList(id)) do
                if objective.part < 1 then missing = missing or objective end
            end
        end
        if missing or (state ~= "active" and where == "inside" and #ns.WorkPlaces(id) == 0) then
            list[1] = { live = missing, spots = {}, inside = where == "inside" }
        end
    end
    return list
end

-- Devuelve { tasks (por clave), before, inside, after (listas sin ordenar), waiting, dungeon } o nil.
-- Paso: { key, quest, kind = "take" | "work" | "turnin" | "enter", who, place, live, spots, inside, after = { claves }, elite }
-- before: lo que se puede hacer sin entrar · after: lo de fuera que depende de algo de dentro o que Defer deja para la salida
local Defer
function Route.Build(id)
    local dungeon = ns.Dungeon(id)
    if not dungeon then return nil end
    local plan, order, seen, bad = ns.Prepare(id), {}, {}, {}

    -- La misión y todo lo que falta antes. bad: hoy no se puede llegar a ella.
    local function Visit(quest)
        if seen[quest] then return not bad[quest] end
        seen[quest] = true
        local state = ns.State(quest)
        if state == "done" then return true end
        local ok = InLog(state) or not ns.HardBlocked(quest)
        if ok and not InLog(state) then
            local needs = ns.Needs(quest)
            if state == "blocked" and #needs == 0 then ok = false end
            for _, need in ipairs(needs) do
                if not Visit(need.id) then ok = false end
            end
            local _, _, _, elsewhere = SourceSpots(ns.Starters(quest), id)
            if elsewhere then ok = false end -- se coge en otra mazmorra
        end
        if ok and state ~= "ready" and ns.WorkIn(quest, id) == "other" then ok = false end
        if ok then order[#order + 1] = quest else bad[quest] = true end
        return ok
    end

    local waiting, wanted = 0, {}
    local function Want(quest)
        if wanted[quest] then return end
        wanted[quest] = true
        if not Visit(quest) then waiting = waiting + 1 end
    end
    for _, key in ipairs({ "accept", "before", "outside", "inside" }) do
        for _, item in ipairs(plan[key]) do
            if not item.title then Want(item.entry.id) end
        end
    end
    for _, item in ipairs(plan.carried) do
        local place = not item.title and ns.QuestPlace(item.entry.id, id)
        if place and place.phase == "outside" then Want(item.entry.id) end
    end

    local data = { id = id, name = dungeon.name, tasks = {}, before = {}, inside = {}, after = {}, waiting = waiting,
                   within = ns.CurrentDungeon() == id }
    local tasks, all = data.tasks, {}
    local function Add(task)
        task.points = Thin(task.spots)
        task.index = #all + 1
        tasks[task.key], all[#all + 1] = task, task
        return task.key
    end
    for _, quest in ipairs(order) do
        local state, last, elite = ns.State(quest), {}, ns.IsElite(quest)
        if not InLog(state) then
            local spots, who, inside = SourceSpots(ns.Starters(quest), id)
            local after = {}
            for _, need in ipairs(ns.Needs(quest)) do after[#after + 1] = need.id .. ":" .. need.stage end
            last = { Add({ key = quest .. ":take", quest = quest, kind = "take", who = who, spots = spots,
                           inside = inside, after = after, elite = elite and not inside }) }
        end
        if state ~= "ready" then
            local done = {}
            for i, work in ipairs(WorkTasks(quest, state, id)) do
                local place = work.place
                done[#done + 1] = Add({ key = quest .. ":work:" .. (place and place.number or i), quest = quest, kind = "work",
                    place = place, live = work.live, spots = work.spots, inside = work.inside, either = work.either, after = last,
                    elite = elite and not work.inside })
            end
            if #done > 0 then last = done end
        end
        local spots, who, inside = SourceSpots(ns.Finishers(quest), id)
        Add({ key = quest .. ":turnin", quest = quest, kind = "turnin", who = who, spots = spots, inside = inside, after = last })
    end

    -- Lo que se entrega o se coge con un objeto de las bolsas se hace donde estés: dentro, si ya
    -- estás allí o si depende de algo de dentro; si no, antes de entrar.
    for _, task in ipairs(all) do task.anywhere = task.who and task.who.uses and task.kind ~= "work" or nil end

    -- ¿Depende de algo de dentro?
    local depends = {}
    local function NeedsInside(task)
        if task.inside then return true end
        if depends[task.key] == nil then
            depends[task.key] = false -- por si los datos tuvieran un ciclo
            for _, key in ipairs(task.after) do
                if tasks[key] and NeedsInside(tasks[key]) then depends[task.key] = true break end
            end
        end
        return depends[task.key]
    end
    for _, task in ipairs(all) do
        if task.anywhere and (data.within or NeedsInside(task)) then task.inside = true end
        local list = task.inside and data.inside or NeedsInside(task) and data.after or data.before
        list[#list + 1] = task
    end
    if #data.inside > 0 and not data.within then
        local spots = {}
        for _, entrance in ipairs(dungeon.entrances) do
            if ns.CanMark(entrance) then spots[#spots + 1] = entrance end
        end
        data.enter = { key = "enter", kind = "enter", spots = spots, after = {} }
        data.enter.points = Thin(spots)
        tasks.enter = data.enter
    end
    data.count = #all + (data.enter and 1 or 0)
    data.outer = { before = data.before, after = data.after }
    -- required: lo que hace falta para entrar con todo, es decir, coger lo que se hace dentro y lo que lleva a ello
    data.required = {}
    local function Require(task)
        if data.required[task.key] then return end
        data.required[task.key] = true
        for _, key in ipairs(task.after) do
            if tasks[key] then Require(tasks[key]) end
        end
    end
    for _, task in ipairs(all) do
        if task.inside or task.kind == "take" and ns.WorkIn(task.quest, id) == "inside" then Require(task) end
    end
    Defer(data)
    return data
end

-- Pasos de toda la mazmorra, también los que hiciste antes de abrir la lista: coger cada misión, completar sus
-- objetivos (un solo paso) y entregarla, con las cadenas que llevan a ella. Entrar no cuenta.
-- Devuelve { done, total, quests = { { id, done, total } }, questsDone, working (aún se buscan misiones) }
function Route.Progress(data)
    local counted = ns.DungeonProgress(data.id)
    local result, seen = { done = 0, total = 0, quests = {}, questsDone = 0, working = counted.working }, {}
    local left = {} -- a las que les queda algún objetivo
    for _, task in pairs(data.tasks) do
        if task.kind == "work" then left[task.quest] = true end
    end
    local function Add(id, past)
        if seen[id] then return end
        seen[id] = true
        local state = ns.State(id)
        if state == "never" and not past then return end
        -- si hay objetivos lo dicen los datos, no el diario: así el total no cambia al avanzar
        local quest = { id = id, done = 0, total = (left[id] or #WorkTasks(id, "", data.id) > 0) and 3 or 2 }
        if past or state == "done" then quest.done = quest.total
        elseif state == "ready" then quest.done = quest.total - 1
        elseif state == "active" then quest.done = 1 end
        result.quests[#result.quests + 1] = quest
        result.done, result.total = result.done + quest.done, result.total + quest.total
        if quest.done == quest.total then result.questsDone = result.questsDone + 1 end
    end
    local function AddChain(id)
        for _, step in ipairs(ns.Path(id)) do Add(step.id, step.done) end
        Add(id)
    end
    for _, id in ipairs(counted.quests or {}) do AddChain(id) end
    local extra = {} -- las de la lista que no constan como de la mazmorra
    for _, task in pairs(data.tasks) do
        if task.quest and not seen[task.quest] and not extra[task.quest] then
            extra[task.quest] = true
            extra[#extra + 1] = task.quest
        end
    end
    for _, id in ipairs(extra) do AddChain(id) end
    return result
end

local function SameWho(a, b) return a.who and b.who and a.who.name == b.who.name and a.who.kind == b.who.kind end

-- Si queda algo por hacer dentro, antes de entrar solo se entrega lo que hace falta para entrar (data.required). Lo demás se entrega
-- al salir, con el resto, aunque se haya completado fuera (Tecnobot, a la puerta de Gnomeregan), y con ello lo que
-- abra. Lo mismo con las continuaciones (hablar con alguien o llevarle algo).
-- Excepciones: ya se puede entregar y hay que hablar igualmente con ese personaje, o lo has elegido tú (first).
function Defer(data, first)
    data.before, data.after = data.outer.before, data.outer.after
    if #data.inside == 0 then return end
    local tasks, defer = data.tasks, {}
    -- ¿Es una de las que se dejan o depende de alguna?
    local function Moves(task, seen)
        if defer[task.key] then return true end
        if seen[task.key] then return false end
        seen[task.key] = true
        for _, key in ipairs(task.after) do
            if tasks[key] and Moves(tasks[key], seen) then return true end
        end
        return false
    end
    if data.within then -- hay que salir y volver a entrar: se entrega en esa salida
        for _, task in ipairs(data.inside) do
            for _, key in ipairs(task.after) do
                if tasks[key] and not tasks[key].inside then return end
            end
        end
    end
    for _, task in ipairs(data.before) do
        if task.key ~= first and not task.anywhere and (task.kind == "turnin" or ns.IsFollowUp(task.quest, data.id)) then
            defer[task.key] = not data.required[task.key] or nil
        end
    end
    local before, after, changed
    repeat
        before, after, changed = {}, {}, false
        for _, task in ipairs(data.before) do
            local list = Moves(task, {}) and after or before
            list[#list + 1] = task
        end
        for _, task in ipairs(after) do
            for _, other in ipairs(before) do
                -- si aún hay que completarla, obligaría a volver con él antes de entrar
                if defer[task.key] and Route.IsFree(data, task) and SameWho(task, other) then defer[task.key], changed = nil, true end
            end
        end
    until not changed
    for _, task in ipairs(data.after) do after[#after + 1] = task end
    data.before, data.after = before, after
end

-- ¿Se puede hacer ya?
function Route.IsFree(data, task)
    if task.kind == "enter" then return true end
    if task.inside and not data.within then return false end
    for _, key in ipairs(task.after) do
        if data.tasks[key] then return false end
    end
    return true
end

---------------------------------------------------------------------
-- Orden
---------------------------------------------------------------------
-- Segundos de ir de un paso a otro, y el paso en el que se acaba. Se guarda, porque se repite mucho.
local START = {} -- desde donde está el personaje
local legs, Seconds = {}, nil

local function Leg(from, task)
    if task.anywhere then return 0, from end
    local known = legs[from]
    if not known then
        known = {}
        legs[from] = known
    end
    local cost = known[task]
    if cost == nil then
        cost = Seconds(from ~= START and from or nil, task) or false
        known[task] = cost
    end
    if cost then return cost, task end
    return NO_PLACE, from
end

-- Coste de todo el recorrido y dónde acaba. Con limit, deja de sumar al pasarse.
local function Total(order, start, limit)
    local sum, at = 0, start
    for i = 1, #order do
        local cost
        cost, at = Leg(at, order[i])
        sum = sum + cost
        if limit and sum >= limit then return sum, at end
    end
    return sum, at
end

-- Ordena una lista de pasos desde un punto. first: clave del que va primero, si se puede.
-- Prueba a empezar por cada uno yendo siempre al más cercano y mejora el resultado moviendo tramos.
local function Order(list, start, first, Pause)
    local n, inSet = #list, {}
    for _, task in ipairs(list) do inSet[task.key] = true end
    local function Ready(task, done)
        for _, key in ipairs(task.after) do
            if inSet[key] and not done[key] then return false end
        end
        return true
    end
    local function Valid(order)
        local done = {}
        for i = 1, n do
            if not Ready(order[i], done) then return false end
            done[order[i].key] = true
        end
        return true
    end
    local function Greedy(opening)
        local order, done, at = {}, {}, start
        local pick = opening
        while #order < n do
            if not pick then
                local best
                for _, task in ipairs(list) do
                    if not done[task.key] and Ready(task, done) then
                        local cost = Leg(at, task)
                        if not best or cost < best then best, pick = cost, task end
                    end
                end
            end
            if not pick then -- un ciclo en los datos: lo que quede, en su orden
                for _, task in ipairs(list) do
                    if not done[task.key] then pick = task break end
                end
            end
            local _
            _, at = Leg(at, pick)
            order[#order + 1], done[pick.key], pick = pick, true, nil
        end
        return order
    end
    local fixed = 0 -- cuántos del principio no se mueven
    local starts = {}
    for _, task in ipairs(list) do
        if Ready(task, {}) then
            if task.key == first then starts, fixed = { task }, 1 break end
            starts[#starts + 1] = task
        end
    end
    local tries = {}
    for _, task in ipairs(starts) do
        local order = Greedy(task)
        tries[#tries + 1] = { order = order, cost = (Total(order, start)) }
        Pause()
    end
    if #tries == 0 then return Greedy(), 0 end
    table.sort(tries, function(a, b) return a.cost < b.cost end)

    -- Saca un tramo de 1 a 4 pasos y lo pone donde más se ahorre, del derecho o del revés
    local function Improve(order, cost)
        for _ = 1, MAX_ROUNDS do
            local better, betterCost
            for size = 1, math.min(4, n - 1) do
                for from = fixed + 1, n - size + 1 do
                    for to = fixed, n - size do
                        for flip = 0, size > 1 and 1 or 0 do
                            if to ~= from - 1 or flip == 1 then
                                local rest, new = {}, {}
                                for i = 1, n do
                                    if i < from or i >= from + size then rest[#rest + 1] = order[i] end
                                end
                                for i = 1, to do new[i] = rest[i] end
                                for i = 0, size - 1 do
                                    new[#new + 1] = order[flip == 1 and from + size - 1 - i or from + i]
                                end
                                for i = to + 1, #rest do new[#new + 1] = rest[i] end
                                local limit = (betterCost or cost) - 1
                                local total = Total(new, start, limit)
                                if total < limit and Valid(new) then better, betterCost = new, total end
                            end
                        end
                    end
                    Pause()
                end
            end
            if not better then break end
            order, cost = better, betterCost
        end
        return order, cost
    end
    local best, bestCost
    for i = 1, math.min(3, #tries) do
        local order, cost = tries[i].order, tries[i].cost
        if Valid(order) then order, cost = Improve(order, cost) end
        if not bestCost or cost < bestCost then best, bestCost = order, cost end
    end
    return best, bestCost
end

-- Antes de entrar no se hacen viajes que no hagan falta para entrar: lo demás se queda en data.before solo si pilla
-- de camino, y si no, pasa a data.after. previous: el orden que se seguía, para no ir cambiando de idea.
local function DropDetours(data, start, first, previous, Pause)
    local base, optional, placed, was = {}, {}, {}, {}
    for _, task in ipairs(data.before) do
        if data.required[task.key] or task.key == first then base[#base + 1], placed[task.key] = task, true
        else optional[#optional + 1] = task end
    end
    if #optional == 0 then return end
    for _, key in ipairs(previous or {}) do
        if key == "enter" then break end
        was[key] = true
    end
    local inBefore = {}
    for _, task in ipairs(data.before) do inBefore[task.key] = true end
    local route = Order(base, start, first, Pause)
    route[#route + 1] = data.enter
    local total, spent = Total(route, start), 0

    -- Lo que se alarga el viaje al añadirlo y dónde queda mejor. nil: aún no se puede
    local function Cheapest(task)
        local from = first and route[1].key == first and 2 or 1
        for _, key in ipairs(task.after) do
            if inBefore[key] then
                if not placed[key] then return nil end
                for i, other in ipairs(route) do
                    if other.key == key then from = math.max(from, i + 1) end
                end
            end
        end
        if task.kind == "turnin" then -- solo si se pasa igualmente por ese personaje
            local meets = false
            for _, other in ipairs(route) do meets = meets or SameWho(task, other) end
            if not meets then return nil end
        end
        local best, at
        for i = from, #route do
            table.insert(route, i, task)
            local cost = Total(route, start) - total
            table.remove(route, i)
            if not best or cost < best then best, at = cost, i end
        end
        return best, at
    end
    while true do
        local pick, cost, at
        for i, task in ipairs(optional) do
            local extra, where = Cheapest(task)
            if extra and spent + extra <= (was[task.key] and DETOUR * 1.5 or DETOUR) and (not cost or extra < cost) then
                pick, cost, at = i, extra, where
            end
            Pause()
        end
        if not pick then break end
        local task = table.remove(optional, pick)
        table.insert(route, at, task)
        placed[task.key], total, spent = true, total + cost, spent + math.max(cost, 0)
    end
    local before, after = {}, {}
    for _, task in ipairs(data.before) do
        local list = placed[task.key] and before or after
        list[#list + 1] = task
    end
    for _, task in ipairs(data.after) do after[#after + 1] = task end
    data.before, data.after = before, after
end

-- Si apenas se pierde tiempo, primero lo que está más cerca. Lo más corto puede ser pasar de largo y hacerlo a la
-- vuelta, porque hay que volver a por el vuelo: las entregas de Gadgetzan y la de las Mil Agujas, tras Zul'Farrak.
-- Por ahorrar unos segundos no compensa dejar atrás lo que se tiene al lado. tail: adónde se va después, si consta.
local function NearFirst(order, start, first, tail, Pause)
    local pending, done = {}, {}
    for _, task in ipairs(order) do pending[task.key] = true end
    local function Cost(list)
        local sum, at = Total(list, start)
        return tail and sum + (Leg(at, tail)) or sum
    end
    local base, at = Cost(order), start
    for i = 1, #order do
        if not (i == 1 and order[1].key == first) then
            local next = Leg(at, order[i])
            local best, bestLeg
            for j = i + 1, #order do
                local task, free = order[j], true
                for _, key in ipairs(task.after) do free = free and (done[key] or not pending[key]) end
                local leg = free and not task.anywhere and Leg(at, task)
                if leg and leg <= next * CLOSER and (not bestLeg or leg < bestLeg) then
                    local new = {}
                    for k, other in ipairs(order) do
                        if k == i then new[#new + 1] = task end
                        if k ~= j then new[#new + 1] = other end
                    end
                    if Cost(new) <= base + NEAR_FIRST then best, bestLeg = new, leg end
                end
            end
            order = best or order
            Pause()
        end
        done[order[i].key] = true
        local _
        _, at = Leg(at, order[i])
    end
    return order
end

-- Lo de dentro no tiene posición: en el orden de las cadenas, sin separar lo de un mismo sitio o misión
local function OrderInside(data)
    local left, order, waitingOut, done = {}, {}, {}, {}
    for _, task in ipairs(data.inside) do left[#left + 1] = task end
    local inSet, onExit = {}, {} -- onExit: lo de fuera que depende de algo de dentro
    for _, task in ipairs(left) do inSet[task.key] = true end
    for _, task in ipairs(data.outer.after) do onExit[task.key] = true end
    local last
    while #left > 0 do
        local pick, score
        for i, task in ipairs(left) do
            local free = true
            for _, key in ipairs(task.after) do free = free and (done[key] or not inSet[key]) end
            if free then
                local s = 0
                if task.anywhere then s = 4
                elseif last and task.who and last.who and task.who.name == last.who.name then s = 3
                elseif task.kind == "take" then s = 2
                elseif last and task.quest == last.quest then s = 1 end
                if not score or s > score then pick, score = i, s end
            end
        end
        last = table.remove(left, pick or 1)
        done[last.key] = true
        -- Una visita se hace entera, sin salir a medias: el grupo no espera. Lo que obliga a salir queda
        -- para otra visita. Estando ya dentro, eso es todo lo que espera a algo de fuera.
        local later = false
        for _, key in ipairs(last.after) do
            local need = data.tasks[key]
            if need then
                later = later or waitingOut[key] == true or onExit[key] == true or (data.within and not need.inside)
            end
        end
        waitingOut[last.key] = later
        last.later = later
        order[#order + 1] = last
    end
    return order
end

local solver, job, finish = CreateFrame("Frame"), nil, nil
solver:Hide()
solver:SetScript("OnUpdate", function(self)
    local current = job
    local ok, result = coroutine.resume(current)
    if job ~= current then return end
    if ok and coroutine.status(current) ~= "dead" then return end
    self:Hide()
    job = nil
    if not ok then geterrorhandler()(result) return end
    finish(result)
end)

-- Calcula la ruta en varios fotogramas y llama a done(pasos). Una petición nueva anula la anterior.
-- previous: las claves del orden que se está siguiendo; solo se cambia si se gana algo de verdad.
-- Cada paso sale con section: "before", "inside", "after" o "again" (dentro, en otra visita).
function Route.Solve(data, first, previous, done)
    finish = done
    Defer(data, first)
    job = coroutine.create(function()
        local clock = debugprofilestop()
        local function Pause()
            if debugprofilestop() - clock > FRAME_MS then
                coroutine.yield()
                clock = debugprofilestop()
            end
        end
        local tasks = {}
        for _, list in ipairs({ data.before, data.after, { data.enter } }) do
            for _, task in ipairs(list) do tasks[#tasks + 1] = task end
        end
        local matrix, start = ns.Travel.Matrix(tasks, Pause), START
        legs, Seconds = {}, matrix
        if data.enter then DropDetours(data, start, first, previous, Pause) end
        local before, cost = Order(data.before, start, first, Pause)
        if previous and #data.before > 0 and not (first and before[1] and before[1].key == first) then
            local kept, used = {}, {}
            for _, key in ipairs(previous) do
                local task = data.tasks[key]
                if task and not task.inside and not used[key] then
                    for _, other in ipairs(data.before) do
                        if other == task then kept[#kept + 1], used[key] = task, true break end
                    end
                end
            end
            -- con los mismos pasos, hace falta un ahorro claro para no ir cambiando de idea por el camino
            if #kept == #data.before and Route.IsFree(data, kept[1]) and (Total(kept, start)) <= cost * 1.05 + 20 then before = kept end
        end
        before = NearFirst(before, start, first, data.enter, Pause)
        local _, at = Total(before, start)
        if data.enter then _, at = Leg(at, data.enter) end
        local after = NearFirst(Order(data.after, at, nil, Pause), at, nil, nil, Pause)
        local inside, result = OrderInside(data), {}
        -- lo de fuera que espera a la otra visita va detrás de ella
        for _, task in ipairs(after) do
            task.later = false
            for _, key in ipairs(task.after) do
                local need = data.tasks[key]
                if need and need.later then task.later = true break end
            end
        end
        local function Put(list, section, want)
            for _, task in ipairs(list) do
                if want == nil or (task.later or false) == want then
                    task.section = section
                    result[#result + 1] = task
                end
            end
        end
        if data.within then Put(inside, "inside", false) end
        Put(before, "before")
        if data.enter then Put({ data.enter }, "before") end
        if not data.within then Put(inside, "inside", false) end
        Put(after, "after", false)
        Put(inside, "again", true)
        Put(after, "after", true)
        return result
    end)
    solver:Show()
end

function Route.Cancel()
    job = nil
    solver:Hide()
end
