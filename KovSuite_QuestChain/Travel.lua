-- KovSuite - Quest Chain: viajes
-- Calcula cuánto se tarda en ir de un sitio a otro y cómo: andando por donde se puede pasar, volando
-- con los puntos de vuelo que tenga el personaje, en barco, zepelín o tranvía, o con la piedra de hogar.
-- Los mapas y las líneas (TravelMap.lua y TravelNet.lua) son iguales para todos; los puntos de vuelo se
-- le preguntan al juego y se guardan por personaje, porque solo los dice en el mapa de un maestro de vuelo.

local _, ns = ...
local DB = ns.DB

local Travel = {}
ns.Travel = Travel

local floor, sqrt, abs, min, max, huge = math.floor, math.sqrt, math.abs, math.min, math.max, math.huge

local RUN = 7                -- metros por segundo a pie
local FLY = 30               -- y en vuelo: medido en 22 vuelos. Solo hasta que se mide el del personaje
local PACE = 0.9             -- parte de la velocidad de la montura que se aprovecha; también se aprende
local BOARD = 15             -- segundos que se van en hablar con el maestro de vuelo
local DETOUR = 1.8           -- lo que se alarga de media un camino que no se ha podido calcular
local NEAR, FAR = 4500, 14000 -- hasta dónde se busca camino a pie: desde cada paso y desde el personaje
local SAVES, HEARTH_SAVES = 30, 180 -- segundos que debe ahorrar un transporte y la piedra de hogar
local HOLD = 60              -- y los que debe ahorrar otra opción para dejar la que se está siguiendo
local HEARTH_ITEM, HEARTH_TIME = 6948, 25
local DIRECT = 60            -- a menos metros se apunta directamente al sitio
local FRAME_MS = 4
local UNREACHABLE = 3000     -- segundos: no se sabe llegar

---------------------------------------------------------------------
-- Lo que se sabe de este personaje
---------------------------------------------------------------------
local function Clean(value) return value ~= nil and not (issecretvalue and issecretvalue(value)) end

-- { known = { [ID de vuelo] = true }, read = { [continente] = se ha visto su mapa de vuelos }, bind = { continente, x, y, nombre }, mount,
--   fly = metros por segundo en vuelo, flies = vuelos medidos, trips = { ["origen:destino"] = segundos }, pace, paces = tramos medidos }
local function Mine()
    local all = DB().travel
    if type(all) ~= "table" then
        all = {}
        DB().travel = all
    end
    local guid = UnitGUID("player")
    if not Clean(guid) then guid = "?" end
    local mine = all[guid]
    if not mine then
        mine = { known = {} }
        all[guid] = mine
    end
    if type(mine.read) ~= "table" then -- cada mapa de vuelos solo enseña su continente
        mine.read = {}
        for _, node in ipairs(ns.TravelNet.nodes) do
            if node[5] and mine.known[node[5]] then mine.read[node[1]] = true end
        end
    end
    return mine
end

local version = 0 -- cambia cuando se aprende algo; obliga a rehacer la red

local function Side()
    local faction = UnitFactionGroup("player")
    return faction == "Alliance" and 1 or faction == "Horde" and 2 or 0
end

local function Usable(node, side) return node[4] == 3 or node[4] == side end

-- Lista del juego: nombre de cada punto en el idioma del cliente. También dice cuáles están
-- descubiertos, pero en este cliente suele darlos todos por buenos, y entonces no sirve.
local names, listed = {}, nil

local function ReadList()
    if next(names) or not (C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return end
    local found, hidden = {}, false
    for _, map in ipairs({ 1414, 1415 }) do
        local ok, list = pcall(C_TaxiMap.GetTaxiNodesForMap, map)
        for _, info in ipairs(ok and type(list) == "table" and list or {}) do
            if Clean(info.nodeID) and Clean(info.name) then
                names[info.nodeID] = info.name
                if info.isUndiscovered == true then hidden = true
                elseif info.isUndiscovered == false then found[info.nodeID] = true end
            end
        end
    end
    listed = hidden and found or nil
end

local function IsKnown(id, continent)
    local mine = Mine()
    if mine.known[id] then return true end
    return not mine.read[continent] and listed ~= nil and listed[id] == true
end

-- El mapa de un maestro de vuelo: aquí sí consta cuáles tiene el personaje
local function ReadFlightMap()
    if not (NumTaxiNodes and TaxiNodeName and TaxiNodeGetType) then return end
    ReadList()
    local seen, any = {}, false
    for i = 1, NumTaxiNodes() do
        local name, kind = TaxiNodeName(i), TaxiNodeGetType(i)
        if Clean(name) and Clean(kind) and name ~= "" then
            if kind == "CURRENT" or kind == "REACHABLE" or kind == "UNREACHABLE" then
                seen[name], any = true, true
            elseif seen[name] == nil then
                seen[name] = false
            end
        end
    end
    if not any then return end
    local mine, side = Mine(), Side()
    for _, node in ipairs(ns.TravelNet.nodes) do
        local id = node[5]
        local state = id and Usable(node, side) and seen[names[id] or ""]
        if state then mine.known[id], mine.read[node[1]] = true, true elseif state == false then mine.known[id] = nil end
    end
    version = version + 1
end

-- Al descubrir uno, el juego solo lo avisa con un texto: es el que se tiene al lado
local function LearnHere()
    local continent, x, y = ns.Route.Player()
    if not continent then return end
    local side, best, bestD = Side(), nil, 100
    for _, node in ipairs(ns.TravelNet.nodes) do
        if node[5] and node[1] == continent and Usable(node, side) then
            local d = sqrt((node[2] - x) ^ 2 + (node[3] - y) ^ 2)
            if d < bestD then best, bestD = node, d end
        end
    end
    if best then
        Mine().known[best[5]] = true
        version = version + 1
    end
end

-- Con el mapa de vuelos abierto: el número que tiene en él un punto de la red, y si es el maestro con el que hablas
function Travel.FlightSlot(i)
    local node = ns.TravelNet.nodes[i]
    local name = node and node[5] and names[node[5]]
    if not (name and NumTaxiNodes and TaxiNodeName and TaxiNodeGetType) then return nil end
    for slot = 1, NumTaxiNodes() do
        local other, kind = TaxiNodeName(slot), TaxiNodeGetType(slot)
        if Clean(other) and Clean(kind) and other == name and kind ~= "NONE" and kind ~= "DISTANT" then
            return slot, kind == "CURRENT"
        end
    end
end

local CONTINENTS = { [0] = 1415, [1] = 1414 }

-- Continentes del viaje (donde estás y donde están esos sitios) cuyo mapa de vuelos falta por mirar con
-- este personaje, como texto. nil: no falta ninguno.
function Travel.MissingFlights(points)
    if listed then return nil end
    local missing, seen, read = {}, {}, Mine().read
    local function Check(continent)
        if CONTINENTS[continent] and not read[continent] and not seen[continent] then
            seen[continent] = true
            missing[#missing + 1] = ns.MapName(CONTINENTS[continent]) or (continent == 0 and "Reinos del Este" or "Kalimdor")
        end
    end
    Check((ns.Route.Player()))
    for _, p in ipairs(points or {}) do Check(p.continent) end
    return #missing > 0 and table.concat(missing, " y ") or nil
end

local function Speed()
    return max(RUN, (Mine().mount or 0) * (Mine().pace or PACE))
end

local function FlySpeed() return Mine().fly or FLY end

-- Clave de un trayecto: con los números de vuelo del juego, que no cambian al regenerar la red
local function TripKey(from, to)
    local a, b = ns.TravelNet.nodes[from], ns.TravelNet.nodes[to]
    return a and b and a[5] and b[5] and a[5] .. ":" .. b[5] or nil
end

-- Segundos en el aire: lo que tardó la última vez este personaje o, si no lo ha hecho, según su velocidad
local function FlightTime(from, to, metres)
    local trips = Mine().trips
    local key = trips and TripKey(from, to)
    return key and trips[key] or metres / FlySpeed()
end

local function WatchSpeed()
    if not (GetUnitSpeed and IsMounted and IsMounted()) or (UnitOnTaxi and UnitOnTaxi("player")) then return end
    local _, run = GetUnitSpeed("player")
    if Clean(run) and type(run) == "number" and run > RUN and run < 25 then Mine().mount = run end
end

---------------------------------------------------------------------
-- Piedra de hogar
---------------------------------------------------------------------
local function SaveBind()
    local continent, x, y = ns.Route.Player()
    local name = GetBindLocation and GetBindLocation()
    if continent and Clean(name) then Mine().bind = { continent, x, y, name } end
end

-- La imagen de la piedra, para enseñarla en vez de la flecha
function Travel.HearthIcon()
    local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(HEARTH_ITEM)
    return Clean(icon) and icon or "Interface\\Icons\\INV_Misc_Rune_01"
end

local function HearthReady()
    local count = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(HEARTH_ITEM)
    if not count or not Clean(count) or count == 0 then return false end
    local get = C_Container and C_Container.GetItemCooldown or C_Item.GetItemCooldown
    local ok, start, duration = pcall(get, HEARTH_ITEM)
    if not ok or not Clean(start) or not Clean(duration) then return false end
    return (start or 0) == 0 or (duration or 0) <= 2
end

local areaBind -- el sitio deducido, para no buscarlo cada vez

-- Dónde deja la piedra. Si no se ha visto elegir posada, es el centro de la zona que dice el juego:
-- { continente, x, y, nombre }
local function Bind()
    local name = GetBindLocation and GetBindLocation()
    if not Clean(name) or name == "" then return nil end
    local bind = Mine().bind
    if bind and bind[4] == name then return bind end
    if areaBind and areaBind[4] == name then return areaBind end
    if not (C_Map and C_Map.GetAreaInfo) then return nil end
    for area, place in pairs(ns.TravelNet.areas) do
        local ok, title = pcall(C_Map.GetAreaInfo, area)
        if ok and title == name then
            areaBind = { place[1], place[2], place[3], name }
            return areaBind
        end
    end
end

---------------------------------------------------------------------
-- Terreno
---------------------------------------------------------------------
-- De cada letra: ¿se pasa al este, al sur, al sureste, al suroeste?, ¿es agua?
local EAST, SOUTH, SE, SW, WATER = {}, {}, {}, {}, {}
for v = 0, 31 do
    local byte = 35 + v
    EAST[byte] = v % 2 >= 1
    SOUTH[byte] = floor(v / 2) % 2 >= 1
    SE[byte] = floor(v / 4) % 2 >= 1
    SW[byte] = floor(v / 8) % 2 >= 1
    WATER[byte] = v >= 16
end

local Snap

local function Ground(continent)
    local map = ns.TravelMap[continent]
    if map and not map.ready then
        map.ready = true
        for i, row in ipairs(map.rows) do
            map.rows[i] = row:gsub("%l", function(letter) return (" "):rep(letter:byte() - 96) end)
        end
        map.at = {}
        for _, link in ipairs(map.links) do
            local a, b = Snap(map, link[1], link[2]), Snap(map, link[3], link[4])
            if a and b and a ~= b then
                for _, pair in ipairs({ { a, b }, { b, a } }) do
                    map.at[pair[1]] = map.at[pair[1]] or {}
                    table.insert(map.at[pair[1]], { pair[2], link[5] })
                end
            end
        end
    end
    return map
end

local function Byte(map, r, c)
    if c < 0 or c >= map.width then return nil end
    local row = map.rows[r + 1]
    local byte = row and row:byte(c + 1)
    return byte and byte >= 35 and byte or nil
end

-- La casilla pisable más cercana, o nil si no hay ninguna a menos de 250 m
function Snap(map, x, y)
    local r0, c0 = floor((map.north - x) / map.cell + 0.5), floor((map.west - y) / map.cell + 0.5)
    for ring = 0, 7 do
        local best, bestD
        for a = -ring, ring do
            for b = -ring, ring do
                if max(abs(a), abs(b)) == ring and Byte(map, r0 + a, c0 + b) then
                    local d = a * a + b * b
                    if not bestD or d < bestD then best, bestD = (r0 + a) * map.width + c0 + b, d end
                end
            end
        end
        if best then return best end
    end
end

local function Center(map, cell)
    return map.north - floor(cell / map.width) * map.cell, map.west - (cell % map.width) * map.cell
end

-- Distancia andando desde unos puntos a todo lo de alrededor, hasta limit.
-- parents: guarda también por dónde se vuelve, para poder guiar.
local function Flood(map, seeds, limit, parents, Pause)
    local width, size = map.width, map.cell
    local dist, from, done, buckets, last = {}, parents and {} or nil, {}, {}, 0
    local straight, diagonal = size * 1.08, size * 1.08 * 1.4142
    local wet = 1.6 / 1.08
    local current, base

    local function Try(cell, cost)
        cost = base + cost
        local known = dist[cell]
        if (known and known <= cost) or cost > limit then return end
        dist[cell] = cost
        if from then from[cell] = current end
        local b = floor(cost / size)
        local list = buckets[b]
        if list then list[#list + 1] = cell else buckets[b] = { cell } end
        if b > last then last = b end
    end
    for _, seed in ipairs(seeds) do
        local cell = Snap(map, seed.wx, seed.wy)
        if cell then
            base, current = 0, nil
            Try(cell, 0)
        end
    end
    local b, count = 0, 0
    while b <= last do
        local list, i = buckets[b], 1
        while list and i <= #list do
            local cell = list[i]
            i = i + 1
            if not done[cell] then
                done[cell], current, base = true, cell, dist[cell]
                local r, c = floor(cell / width), cell % width
                local here = Byte(map, r, c)
                local slow = WATER[here] and wet or 1
                local function Step(other, cost, target)
                    if other then Try(target, cost * ((slow > 1 or WATER[other]) and wet or 1)) end
                end
                if EAST[here] then Step(Byte(map, r, c + 1), straight, cell + 1) end
                if SOUTH[here] then Step(Byte(map, r + 1, c), straight, cell + width) end
                if SE[here] then Step(Byte(map, r + 1, c + 1), diagonal, cell + width + 1) end
                if SW[here] then Step(Byte(map, r + 1, c - 1), diagonal, cell + width - 1) end
                local other = Byte(map, r, c - 1)
                if other and EAST[other] then Step(other, straight, cell - 1) end
                other = Byte(map, r - 1, c)
                if other and SOUTH[other] then Step(other, straight, cell - width) end
                other = Byte(map, r - 1, c - 1)
                if other and SE[other] then Step(other, diagonal, cell - width - 1) end
                other = Byte(map, r - 1, c + 1)
                if other and SW[other] then Step(other, diagonal, cell - width + 1) end
                for _, link in ipairs(map.at[cell] or {}) do Try(link[1], link[2]) end
                count = count + 1
                if count % 100 == 0 then Pause() end
            end
        end
        buckets[b] = nil
        b = b + 1
    end
    return { map = map, dist = dist, from = from, limit = limit }
end

-- ¿Hay suelo justo ahí? En un barco en marcha, no
function Travel.OnLand(continent, x, y)
    local map = Ground(continent)
    if not map then return false end
    local byte = Byte(map, floor((map.north - x) / map.cell + 0.5), floor((map.west - y) / map.cell + 0.5))
    return byte ~= nil and not WATER[byte]
end

---------------------------------------------------------------------
-- Extremos de un viaje: un sitio, o varios que valen igual
---------------------------------------------------------------------
local cache, cached = {}, 0

local function KeyOf(points, limit, parents)
    local parts = { limit .. (parents and "g" or "") }
    for i, p in ipairs(points) do parts[i + 1] = p.continent .. ":" .. floor(p.wx) .. ":" .. floor(p.wy) end
    return table.concat(parts, "/")
end

-- { points, fields = { [continente] = Flood } }
local function End(points, limit, parents, Pause, keep)
    local key = KeyOf(points, limit, parents)
    if cache[key] then return cache[key] end
    local groups, result = {}, { points = points, fields = {}, limit = limit }
    for _, p in ipairs(points) do
        groups[p.continent] = groups[p.continent] or {}
        table.insert(groups[p.continent], p)
    end
    for continent, seeds in pairs(groups) do
        local map = Ground(continent)
        if map then result.fields[continent] = Flood(map, seeds, limit, parents, Pause) end
    end
    if keep then
        if cached >= 40 then cache, cached = {}, 0 end
        cache[key], cached = result, cached + 1
    end
    return result
end

-- Metros andando desde un extremo a un punto. El segundo valor dice si es un camino de verdad o una estimación.
local function Walk(finish, continent, x, y)
    local direct
    for _, p in ipairs(finish.points) do
        if p.continent == continent then
            local d = (p.wx - x) ^ 2 + (p.wy - y) ^ 2
            if not direct or d < direct then direct = d end
        end
    end
    if not direct then return nil end
    direct = sqrt(direct)
    if direct < DIRECT then return direct, true end
    local field = finish.fields[continent]
    if field and direct <= field.limit then
        local cell = Snap(field.map, x, y)
        local d = cell and field.dist[cell]
        if d then return max(d, direct), true end
    end
    return max(field and finish.limit or 0, direct * DETOUR), false
end

---------------------------------------------------------------------
-- Red: { list = puntos que se pueden usar, time[i][j] segundos, hop[i][j] primer salto, edge[i][j] cómo }
---------------------------------------------------------------------
local net, netKey

local function Network(Pause)
    ReadList()
    local speed, side = Speed(), Side()
    local key = version .. ":" .. side .. ":" .. floor(speed * 10)
    if net and netKey == key then return net end
    local data, list, use = ns.TravelNet, {}, {}
    for i, node in ipairs(data.nodes) do
        if Usable(node, side) and (not node[5] or IsKnown(node[5], node[1])) then
            list[#list + 1], use[i] = i, true
        end
    end
    -- vuelos: entre dos conocidos se va de un tirón, aunque haya escalas
    local fly = {}
    for _, i in ipairs(list) do fly[i] = {} end
    for _, i in ipairs(list) do
        local routes = data.flights[i] or {}
        for k = 1, #routes, 2 do
            if use[routes[k]] then fly[i][routes[k]] = routes[k + 1] end
        end
    end
    for _, k in ipairs(list) do
        for _, i in ipairs(list) do
            local a = fly[i][k]
            if a then
                for j, b in pairs(fly[k]) do
                    if i ~= j and a + b < (fly[i][j] or huge) then fly[i][j] = a + b end
                end
            end
        end
        Pause()
    end
    local time, hop, edge = {}, {}, {}
    for _, i in ipairs(list) do time[i], hop[i], edge[i] = {}, {}, {} end
    local function Put(i, j, seconds, how)
        if use[i] and use[j] and seconds < (time[i][j] or huge) then
            time[i][j], hop[i][j], edge[i][j] = seconds, j, how
        end
    end
    for i, others in pairs(data.walks) do
        for k = 1, #others, 2 do
            Put(i, others[k], others[k + 1] / speed, "walk")
            Put(others[k], i, others[k + 1] / speed, "walk")
        end
    end
    for _, i in ipairs(list) do
        for j, metres in pairs(fly[i]) do Put(i, j, FlightTime(i, j, metres) + BOARD, "fly") end
    end
    for _, ride in ipairs(data.rides) do Put(ride[1], ride[2], ride[4] + ride[5], ride[3]) end
    for _, k in ipairs(list) do
        for _, i in ipairs(list) do
            local a = time[i][k]
            if a and i ~= k then
                for _, j in ipairs(list) do
                    local b = time[k][j]
                    if b and i ~= j and a + b < (time[i][j] or huge) then
                        time[i][j], hop[i][j] = a + b, hop[i][k]
                    end
                end
            end
        end
        Pause()
    end
    net, netKey = { list = list, time = time, hop = hop, edge = edge, fly = fly, speed = speed }, key
    return net
end

-- Segundos andando de un extremo a cada punto de la red
local function ToNodes(network, finish)
    if finish.nodes and finish.network == network then return finish.nodes end
    local result = {}
    for _, i in ipairs(network.list) do
        local node = ns.TravelNet.nodes[i]
        local metres, real = Walk(finish, node[1], node[2], node[3])
        if metres and (real or not finish.fields[node[1]]) then result[i] = metres / network.speed end
    end
    finish.nodes, finish.network = result, network
    return result
end

-- Segundos desde cada punto de la red hasta el extremo, contando transbordos
local function Onward(network, finish)
    if finish.onward and finish.onwardOf == network then return finish.onward end
    local near, result = ToNodes(network, finish), {}
    for _, i in ipairs(network.list) do
        local best = near[i] or huge
        for j, seconds in pairs(near) do
            local t = network.time[i][j]
            if t and t + seconds < best then best = t + seconds end
        end
        if best < huge then result[i] = best end
    end
    finish.onward, finish.onwardOf = result, network
    return result
end

local function BestWalk(from, to)
    local best, real
    for _, p in ipairs(to.points) do
        local metres, exact = Walk(from, p.continent, p.wx, p.wy)
        if metres and (not best or metres < best) then best, real = metres, exact end
    end
    return best, real
end

local function Between(network, from, to)
    local metres = BestWalk(from, to)
    local best = metres and metres / network.speed or huge
    local onward = Onward(network, to)
    for i, seconds in pairs(ToNodes(network, from)) do
        if onward[i] and seconds + onward[i] < best then best = seconds + onward[i] end
    end
    return best < huge and best or UNREACHABLE
end

local function BindEnd(Pause)
    local bind = HearthReady() and Bind()
    return bind and End({ { continent = bind[1], wx = bind[2], wy = bind[3] } }, NEAR, false, Pause, true) or nil, bind
end

-- Para ordenar los pasos: devuelve una función con los segundos de un paso a otro (from = nil: desde el personaje)
function Travel.Matrix(tasks, Pause)
    local network, ends = Network(Pause), {}
    for _, task in ipairs(tasks) do
        if #task.points > 0 then
            ends[task] = End(task.points, NEAR, false, Pause, true)
            Onward(network, ends[task])
        end
        Pause()
    end
    local continent, x, y = ns.Route.Player()
    local start = continent and End({ { continent = continent, wx = x, wy = y } }, FAR, false, Pause)
    local home = start and BindEnd(Pause)
    return function(from, to)
        if not ends[to] then return nil end
        if from then return ends[from] and Between(network, ends[from], ends[to]) or 0 end
        if not start then return 0 end
        local seconds = Between(network, start, ends[to])
        if home then seconds = min(seconds, HEARTH_TIME + HEARTH_SAVES + Between(network, home, ends[to])) end
        return seconds
    end
end

---------------------------------------------------------------------
-- Cómo llegar al paso actual
---------------------------------------------------------------------
local RIDES = { boat = { "Coge el barco a ", "Ve al muelle de " }, zeppelin = { "Coge el zepelín a ", "Ve a la torre de zepelines de " },
                tram = { "Coge el tranvía a ", "Ve al tranvía de " } }

local function Short(name) return name and (name:match("^%s*(.-)%s*,") or name) end

local spotOf = {}

-- El punto de la red como sitio que se puede marcar en el mapa
local function NodeSpot(i)
    if spotOf[i] then return spotOf[i] end
    local node = ns.TravelNet.nodes[i]
    local spot = { continent = node[1], wx = node[2], wy = node[3] }
    if C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D then
        local ok, map, pos = pcall(C_Map.GetMapPosFromWorldPos, node[1], CreateVector2D(node[2], node[3]))
        if ok and map and pos then
            spot.map, spot.x, spot.y = map, pos.x * 100, pos.y * 100
            spot.zone = ns.MapName(map)
        end
    end
    spot.name = Short(node[5] and names[node[5]]) or node[6] or spot.zone or "la otra orilla"
    spotOf[i] = spot
    return spot
end

-- Tramos: { kind = "walk" | "fly" | "boat" | "zeppelin" | "tram" | "hearth", text, seconds, spot, guide }
local function Legs(network, first, last, startWalk, endWalk)
    local legs, at = {}, first
    local path = {}
    while at ~= last do
        local nextNode = network.hop[at][last]
        local how = network.edge[at][nextNode]
        path[#path + 1] = { at, nextNode, how }
        at = nextNode
    end
    local walked, spare = startWalk, nil
    for _, step in ipairs(path) do
        local from, to, how = step[1], step[2], step[3]
        if how == "walk" then
            walked = (walked or 0) + network.time[from][to]
        else
            local a, b = NodeSpot(from), NodeSpot(to)
            local seconds = how == "fly" and FlightTime(from, to, network.fly[from][to]) + BOARD or network.time[from][to]
            legs[#legs + 1] = { kind = "walk", seconds = walked or 0, spot = a, node = from,
                text = how == "fly" and "Habla con el maestro de vuelo de " .. a.name or RIDES[how][2] .. a.name }
            legs[#legs + 1] = { kind = how, seconds = seconds, spot = b, node = to,
                text = (how == "fly" and "Vuela a " or RIDES[how][1]) .. b.name }
            walked = 0
        end
        spare = walked
    end
    legs[#legs + 1] = { kind = "walk", final = true, seconds = (spare or 0) + endWalk }
    return legs
end

-- El mejor viaje por la red: segundos, función que da los tramos y nombre de la opción.
-- prefer: la opción que se está siguiendo; se mantiene si no hay otra que ahorre HOLD segundos.
local function BestVia(network, from, to, prefix, prefer)
    local near, goal = ToNodes(network, from), ToNodes(network, to)
    local best, first, last = huge, nil, nil
    for i, a in pairs(near) do
        for j, b in pairs(goal) do
            local t = i ~= j and network.time[i][j]
            if t then
                t = a + t + b
                local score = prefer == prefix .. i .. ":" .. j and t - HOLD or t
                if score < best then best, first, last = score, i, j end
            end
        end
    end
    if not first then return huge end
    return near[first] + network.time[first][last] + goal[last],
        function() return Legs(network, first, last, near[first], goal[last]) end, prefix .. first .. ":" .. last
end

-- Viajar con la piedra de hogar: segundos y función que da los tramos. nil: no está lista o no se sabe adónde lleva.
local function ViaHearth(network, goal, Pause)
    local home, bind = BindEnd(Pause)
    if not home then return nil end
    local onFoot = BestWalk(home, goal)
    onFoot = onFoot and onFoot / network.speed or huge
    local fromHome, BuildHome = BestVia(network, home, goal, "home:")
    local ride = BuildHome and fromHome + SAVES < onFoot
    return (ride and fromHome or onFoot) + HEARTH_TIME, function()
        local legs = ride and BuildHome() or { { kind = "walk", final = true, seconds = onFoot } }
        table.insert(legs, 1, { kind = "hearth", seconds = HEARTH_TIME, text = "Usa la piedra de hogar (" .. bind[4] .. ")" })
        return legs
    end
end

local function MakePlan(points, prefer, Pause)
    local continent, x, y = ns.Route.Player()
    if not (continent and (ns.TravelMap[continent] or points[1].continent == continent)) then return nil end
    local network = Network(Pause)
    local goal = End(points, FAR, true, Pause, true)
    local start = End({ { continent = continent, wx = x, wy = y } }, FAR, false, Pause)
    local plan, bestScore = nil, nil
    -- margin: lo que tiene que ahorrar esa forma de viajar para que merezca la pena
    local function Offer(choice, seconds, margin, Build)
        local score = seconds + margin - (choice == prefer and HOLD or 0)
        if not bestScore or score < bestScore then
            bestScore, plan = score, { choice = choice, seconds = seconds, Build = Build }
        end
    end
    local metres = Walk(goal, continent, x, y)
    local walk = metres and metres / network.speed or huge
    Offer("walk", walk, 0, function() return { { kind = "walk", final = true, seconds = walk < huge and walk or nil } } end)
    local seconds, Build, choice = BestVia(network, start, goal, "via:", prefer)
    if Build then Offer(choice, seconds, SAVES, Build) end

    local homeTime, BuildHome = ViaHearth(network, goal, Pause)
    if homeTime then Offer("hearth", homeTime, HEARTH_SAVES, BuildHome) end
    plan.legs, plan.Build = plan.Build(), nil
    local leg = plan.legs[1]
    if leg.final then
        leg.guide = goal
    elseif leg.spot then
        leg.guide = End({ leg.spot }, FAR, true, Pause, true)
    end
    return plan
end

---------------------------------------------------------------------
-- Comparar todas las formas de llegar (Compare.lua)
---------------------------------------------------------------------
local ROUTES = 5 -- viajes distintos en transporte que se enseñan

-- Lo que distingue un viaje de otro: en qué se va y entre qué puntos
local function Signature(legs)
    local parts = {}
    for i, leg in ipairs(legs) do
        if leg.kind ~= "walk" then parts[#parts + 1] = leg.kind .. (legs[i - 1] and legs[i - 1].node or "") .. ">" .. (leg.node or "") end
    end
    return table.concat(parts, " ")
end

-- De dónde sale el tiempo de cada tramo
local function Explain(network, legs)
    local title = {}
    for i, leg in ipairs(legs) do
        local from = legs[i - 1] and legs[i - 1].node
        if leg.kind == "walk" then
            if leg.seconds then leg.why = ("%d m a %.1f m/s"):format(leg.seconds * network.speed + 0.5, network.speed) end
        elseif leg.kind == "fly" then
            local metres, key, trips = network.fly[from][leg.node], TripKey(from, leg.node), Mine().trips
            local known = key and trips and trips[key]
            leg.why = (known and ("%d s, lo que tardaste la última vez"):format(known + 0.5)
                or ("%d m de vuelo a %.1f m/s"):format(metres + 0.5, FlySpeed())) .. (", más %d s de hablar con el maestro"):format(BOARD)
            title[#title + 1] = "vuelo a " .. leg.spot.name
        elseif leg.kind == "hearth" then
            leg.why = "lanzarla y la pantalla de carga"
            title[#title + 1] = "piedra de hogar"
        else
            for _, ride in ipairs(ns.TravelNet.rides) do
                if ride[1] == from and ride[2] == leg.node and ride[3] == leg.kind then
                    leg.why = ("%d s de viaje, más %d s de espera media"):format(ride[4], ride[5])
                end
            end
            title[#title + 1] = (leg.kind == "boat" and "barco a " or leg.kind == "zeppelin" and "zepelín a " or "tranvía a ") .. leg.spot.name
        end
    end
    local text = table.concat(title, " + ")
    return text ~= "" and text:sub(1, 1):upper() .. text:sub(2) or "Por tierra"
end

local function MakeComparison(points, prefer, Pause)
    local plan = MakePlan(points, prefer, Pause)
    if not plan then return nil end
    local continent, x, y = ns.Route.Player()
    if not continent then return nil end
    local network, goal = Network(Pause), End(points, FAR, true, Pause, true)
    local start = End({ { continent = continent, wx = x, wy = y } }, FAR, false, Pause)
    local options, seen = {}, {}
    local function Add(seconds, legs, margin)
        local mark = Signature(legs)
        if seen[mark] or seconds >= huge then return false end
        seen[mark] = true
        options[#options + 1] = { seconds = seconds, legs = legs, margin = margin }
        return true
    end
    -- la elegida, la primera: así sale aunque no esté entre las mejores
    local function Margin(choice) return choice == "walk" and 0 or choice == "hearth" and HEARTH_SAVES or SAVES end
    if Add(plan.seconds, plan.legs, Margin(plan.choice)) then options[1].chosen = true end
    local metres, real = Walk(goal, continent, x, y)
    if metres then
        Add(metres / network.speed, { { kind = "walk", final = true, seconds = metres / network.speed } }, 0)
        for _, option in ipairs(options) do
            if Signature(option.legs) == "" and not real then
                option.note = "Distancia estimada: no se ha podido calcular el camino, así que es la línea recta con un 80 % más."
            end
        end
    end
    local all, near, last = {}, ToNodes(network, start), ToNodes(network, goal)
    for i, a in pairs(near) do
        for j, b in pairs(last) do
            local t = i ~= j and network.time[i][j]
            if t then all[#all + 1] = { a + t + b, i, j } end
        end
    end
    table.sort(all, function(a, b) return a[1] < b[1] end)
    local added = 0
    for _, via in ipairs(all) do
        if added >= ROUTES then break end
        local legs = Legs(network, via[2], via[3], near[via[2]], last[via[3]])
        if Signature(legs) ~= "" and Add(via[1], legs, SAVES) then added = added + 1 end
        Pause()
    end
    local homeTime, BuildHome = ViaHearth(network, goal, Pause)
    if homeTime then Add(homeTime, BuildHome(), HEARTH_SAVES) end
    table.sort(options, function(a, b) return a.seconds < b.seconds end)
    for _, option in ipairs(options) do
        option.title = Explain(network, option.legs)
        if not option.chosen and option.seconds < plan.seconds then
            option.note = option.margin == HEARTH_SAVES and "Es más rápida, pero la piedra solo se gasta si ahorra al menos 3 min."
                or "Es más rápida, pero por tan poco que no compensa cambiar."
        end
    end
    local info = { speed = network.speed, fly = FlySpeed() }
    if not homeTime then info.hearth = "Piedra de hogar: no se compara, porque no está lista o no se sabe adónde lleva." end
    return { options = options, info = info }
end

---------------------------------------------------------------------
-- Trabajo repartido en fotogramas. Una petición nueva anula la anterior.
---------------------------------------------------------------------
local worker, job, finish = CreateFrame("Frame"), nil, nil
worker:Hide()
worker:SetScript("OnUpdate", function(self)
    local current = job
    local ok, result = coroutine.resume(current)
    if job ~= current then return end
    if ok and coroutine.status(current) ~= "dead" then return end
    self:Hide()
    job = nil
    if not ok then geterrorhandler()(result) return end
    finish(result)
end)

local function Run(Make, points, prefer, done)
    if #points == 0 then done(nil) return end
    finish = done
    job = coroutine.create(function()
        local clock = debugprofilestop()
        return Make(points, prefer, function()
            if debugprofilestop() - clock > FRAME_MS then
                coroutine.yield()
                clock = debugprofilestop()
            end
        end)
    end)
    worker:Show()
end

-- Llama a done(plan), con nil si ahora mismo no se puede calcular. prefer: plan.choice del que se sigue.
function Travel.Plan(points, prefer, done) Run(MakePlan, points, prefer, done) end

-- Igual, con todas las formas de llegar: { options = { { title, seconds, legs, chosen, note } }, info }
function Travel.Compare(points, prefer, done) Run(MakeComparison, points, prefer, done) end

function Travel.Busy() return job ~= nil end

function Travel.Cancel()
    job = nil
    worker:Hide()
end

function Travel.TimeText(seconds)
    if not seconds then return "" end
    if seconds < 60 then return "menos de 1 min" end
    return ("%d min"):format(floor(seconds / 60 + 0.5))
end

---------------------------------------------------------------------
-- Guía: hacia dónde andar para rodear montañas
---------------------------------------------------------------------
local function Joined(map, r1, c1, r2, c2)
    local dr, dc = r2 - r1, c2 - c1
    if dr < 0 or (dr == 0 and dc < 0) then r1, c1, r2, c2, dr, dc = r2, c2, r1, c1, -dr, -dc end
    local byte = Byte(map, r1, c1)
    if not byte or not Byte(map, r2, c2) then return false end
    if dr == 0 then return dc == 0 or EAST[byte] end
    return dc == 0 and SOUTH[byte] or dc == 1 and SE[byte] or dc == -1 and SW[byte] or false
end

-- ¿Se puede ir en línea recta de una casilla a otra?
local function Clear(map, a, b)
    local r1, c1 = floor(a / map.width), a % map.width
    local r2, c2 = floor(b / map.width), b % map.width
    local steps = max(abs(r2 - r1), abs(c2 - c1))
    local r, c = r1, c1
    for i = 1, steps do
        local nr = floor(r1 + (r2 - r1) * i / steps + 0.5)
        local nc = floor(c1 + (c2 - c1) * i / steps + 0.5)
        if not Joined(map, r, c, nr, nc) then return false end
        r, c = nr, nc
    end
    return true
end

-- Siguiente punto del camino: x, y y los metros que quedan desde él. nil: ir directo.
function Travel.Aim(guide, continent, x, y)
    local field = guide and guide.fields[continent]
    if not (field and field.from) then return nil end
    local cell = Snap(field.map, x, y)
    if not cell or not field.dist[cell] then return nil end
    local best, at = nil, cell
    for _ = 1, 60 do
        local nextCell = field.from[at]
        if not nextCell then return best and nil end -- se llega recto hasta el final
        local width = field.map.width
        local near = abs(floor(at / width) - floor(nextCell / width)) <= 1 and abs(at % width - nextCell % width) <= 1
        if not near then -- la boca de un túnel, una puerta o un ascensor
            if at == cell then best = nextCell end
            break
        end
        if best and not Clear(field.map, cell, nextCell) then break end
        best, at = nextCell, nextCell
    end
    local wx, wy = Center(field.map, best)
    return wx, wy, field.dist[best]
end

---------------------------------------------------------------------
-- En vuelo
---------------------------------------------------------------------
-- El vuelo que se ha elegido se guarda con su hora de salida, para que siga bien tras un /reload:
-- flight = { from, to = puntos de la red, yards = recorrido, at = hora de salida }
local started, sample, rate = nil, nil, nil -- rate: metros por segundo de este vuelo; nil, aún sin calcular

local function Aloft() return UnitOnTaxi and UnitOnTaxi("player") or false end

---------------------------------------------------------------------
-- Aprender de los viajes de este personaje
---------------------------------------------------------------------
local MEASURE = 5            -- la media se hace con los últimos viajes: cada uno nuevo pesa como mínimo 1/5
local FLY_MIN, FLY_MAX = 15, 90 -- fuera de aquí, la medida no vale
local CHANGED = 0.08         -- el mismo trayecto con esta diferencia: ha cambiado la velocidad del vuelo
local AT_LANDING = 120       -- metros del destino a los que se da el vuelo por terminado (y no bajado antes)

local function LearnFlight(flight, seconds)
    local mine, key = Mine(), flight.from and TripKey(flight.from, flight.to)
    if not key or seconds < 10 then return end
    local speed = flight.yards and flight.yards / seconds
    if speed and (speed < FLY_MIN or speed > FLY_MAX) then return end
    mine.trips = mine.trips or {}
    local before = mine.trips[key]
    if before and abs(seconds / before - 1) > CHANGED then
        -- otra montura voladora o una mejora: lo medido con la de antes ya no sirve
        mine.trips, mine.fly, mine.flies = {}, speed, speed and 1 or nil
    elseif speed then
        -- la primera se promedia con la velocidad de serie, para que un vuelo raro no lo cambie todo
        local n = (mine.flies or 0) + 1
        mine.fly, mine.flies = FlySpeed() + (speed - FlySpeed()) / min(n + 1, MEASURE), n
    end
    mine.trips[key] = seconds
    version = version + 1 -- se rehace la red con lo aprendido
end

-- Cronometra un vuelo desde que despega. Tras un /reload a medias no se mide.
local function TimeFlight(flight)
    local from = GetTime()
    local function Watch()
        if Mine().flight ~= flight then return end -- ha empezado otro
        if Aloft() then C_Timer.After(0.2, Watch) return end
        local seconds, goal = GetTime() - from, ns.TravelNet.nodes[flight.to]
        local continent, x, y = ns.Route.Player()
        if continent == goal[1] and (goal[2] - x) ^ 2 + (goal[3] - y) ^ 2 < AT_LANDING ^ 2 then LearnFlight(flight, seconds) end
    end
    Watch()
end

local PACE_METRES = 600      -- camino mínimo para medir; el terreno va por casillas de 33 m
local PACE_MIN, PACE_MAX = 0.6, 1
local PACE_STOP = 3          -- segundos parado que anulan la medida
local ride                   -- { key, left, at, last, stopped, mount }

-- Compara lo que se avanza de verdad por el camino calculado con la velocidad de la montura. Se llama a
-- menudo con el tramo a pie en el que estás; key cambia con el destino. leg = nil: no se está midiendo.
function Travel.WatchPace(leg, key)
    local now = GetTime()
    if ride and leg and ride.key == key and now - ride.last < 1 then return end
    local mount = Mine().mount
    local speed = leg and leg.guide and mount and IsMounted and IsMounted() and not Aloft()
        and not UnitAffectingCombat("player") and GetUnitSpeed and GetUnitSpeed("player")
    if not speed or not Clean(speed) then ride = nil return end
    local continent, x, y = ns.Route.Player()
    local left, real
    if continent then left, real = Walk(leg.guide, continent, x, y) end
    if not left or not real then ride = nil return end
    if not ride or ride.key ~= key or ride.mount ~= mount or now - ride.last > 5 then
        ride = { key = key, left = left, at = now, last = now, stopped = 0, mount = mount }
        return
    end
    ride.stopped = speed > 0 and 0 or ride.stopped + now - ride.last
    ride.last = now
    if ride.stopped >= PACE_STOP or left > ride.left + 100 then ride = nil return end -- parado, o yendo a otro sitio
    if ride.left - left < PACE_METRES then
        if now - ride.at > PACE_METRES / (mount * PACE_MIN) * 1.5 then ride = nil end -- no va hacia allí
        return
    end
    local pace, mine = (ride.left - left) / (now - ride.at) / mount, Mine()
    ride = nil
    if pace < PACE_MIN or pace > PACE_MAX + 0.1 then return end
    local n = (mine.paces or 0) + 1
    local old = mine.pace or PACE
    mine.pace, mine.paces = min(old + (pace - old) / min(n + 3, 8), PACE_MAX), n
end

-- Para /kqc viajes: lo que se ha aprendido de este personaje
function Travel.Learned()
    local mine, trips = Mine(), 0
    for _ in pairs(mine.trips or {}) do trips = trips + 1 end
    return { fly = FlySpeed(), flies = mine.flies or 0, trips = trips, base = FLY,
             mount = mine.mount, pace = mine.pace or PACE, paces = mine.paces or 0 }
end

function Travel.Forget()
    local mine = Mine()
    mine.fly, mine.flies, mine.trips, mine.pace, mine.paces = nil, nil, nil, nil, nil
    ride, version = nil, version + 1
end

local function OnTakeTaxi(slot)
    local mine, from, to = Mine(), nil, nil
    mine.flight, started, sample, rate = nil, nil, nil, nil
    local name, side = TaxiNodeName(slot), Side()
    if not Clean(name) then return end
    for i, node in ipairs(ns.TravelNet.nodes) do
        if node[5] and Usable(node, side) then
            if names[node[5]] == name then to = i end
            local _, here = Travel.FlightSlot(i)
            if here then from = i end
        end
    end
    if not to then return end
    local flight = { from = from, to = to, yards = net and from and net.fly[from] and net.fly[from][to] or nil }
    local tries = 0
    local function Watch() -- hasta que despega
        tries = tries + 1
        if Aloft() then
            flight.at, started, mine.flight = time(), GetTime(), flight
            TimeFlight(flight)
            if ns.Float then ns.Float.OnTakeOff() end
        elseif tries < 50 then
            C_Timer.After(0.2, Watch)
        end
    end
    Watch()
end
if TakeTaxiNode and hooksecurefunc then hooksecurefunc("TakeTaxiNode", OnTakeTaxi) end

-- El vuelo en curso, como tramo; nil si no estás volando o no se sabe adónde vas
function Travel.CurrentFlight()
    local flight = Aloft() and Mine().flight
    if not (flight and flight.at and ns.TravelNet.nodes[flight.to]) then return nil end
    if time() - flight.at > (flight.yards or 15000) / min(FlySpeed(), FLY) + 60 then return nil end -- es de otro día
    local spot = NodeSpot(flight.to)
    return { kind = "fly", spot = spot, node = flight.to, text = "Vuelas a " .. spot.name }
end

-- Metros y segundos que faltan para aterrizar en ese sitio, siguiendo el recorrido del vuelo
function Travel.FlightLeft(spot, continent, x, y)
    if continent ~= spot.continent then return nil end
    local straight, now = sqrt((spot.wx - x) ^ 2 + (spot.wy - y) ^ 2), GetTime()
    local flight = Mine().flight
    if not rate then
        local known = flight and flight.from and flight.yards and FlightTime(flight.from, flight.to, flight.yards)
        rate = known and known > 0 and flight.yards / known or FlySpeed()
    end
    -- si va más rápido de lo que se sabía (otra montura, una mejora), se nota en la velocidad
    if not sample then sample = { now, x, y }
    elseif now - sample[1] >= 2 then
        local speed = sqrt((x - sample[2]) ^ 2 + (y - sample[3]) ^ 2) / (now - sample[1])
        if speed > rate * 1.1 and speed < FLY_MAX then rate = speed end
        sample = { now, x, y }
    end
    local left = straight
    if flight and flight.at and flight.yards and NodeSpot(flight.to) == spot then
        started = started or now - (time() - flight.at)
        left = max(straight, flight.yards - (now - started) * rate)
    end
    return left, left / rate
end

---------------------------------------------------------------------
-- Eventos
---------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "TAXIMAP_OPENED", "UI_INFO_MESSAGE", "HEARTHSTONE_BOUND", "PLAYER_LOGIN", "PLAYER_MOUNT_DISPLAY_CHANGED" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_LOGIN" then
        ReadList()
    elseif event == "TAXIMAP_OPENED" then
        ReadFlightMap()
        if ns.Float then ns.Float.Replan() end
    elseif event == "UI_INFO_MESSAGE" then
        local text = ERR_NEWTAXIPATH
        if text and ((Clean(a) and a == text) or (Clean(b) and b == text)) then
            LearnHere()
            if ns.Float then ns.Float.Replan() end
        end
    elseif event == "HEARTHSTONE_BOUND" then
        C_Timer.After(1, SaveBind)
    else
        C_Timer.After(1, WatchSpeed)
    end
end)
