-- KovSuite - Quest Chain: progreso del grupo
-- En grupo, la lista flotante enseña cómo lleva cada compañero las misiones de la ruta.
-- Cada uno pregunta por las misiones de su lista («R») y los demás contestan («A») con una cifra por misión y la
-- cuenta de los objetivos de las que tienen en marcha; después avisan solo cuando algo cambia. Al entrar en el
-- juego se saluda («H») para que te vuelvan a preguntar. Quien pregunta es quien interpreta: las cadenas y los
-- textos salen de sus propios datos. De quien no contesta solo se sabe si lleva la misión (IsUnitOnQuest).
-- No se sabe si el juego bloquea estos mensajes dentro de las mazmorras: groupTest apunta lo que pasa (/kqc grupo).

local _, ns = ...
local DB = ns.DB

local Group = {}
ns.Group = Group

local PREFIX = "KovSuiteQC"
local CHUNK = 220            -- letras por mensaje; el juego admite 255 con la cabecera
local MAX_IDS, MAX_PARTS = 400, 20
local SEND_EVERY, RETRY, LOCKED = 0.4, 2, 5 -- segundos entre mensajes, si se rechaza uno y con los mensajes bloqueados
local MAX_TRIES = 15
local NONE, DONE, ACTIVE, READY = 0, 1, 2, 3

local G = KovSuite.Style.COLORS
Group.LOOK = {
    done = { fill = G.green, ink = { 1, 1, 1 }, line = { 0.56, 0.88, 0.44 } },
    turnin = { fill = { 1, 0.82, 0.30 }, ink = G.ink, line = { 1, 0.84, 0.30 } },
    work = { fill = G.blue, ink = { 1, 1, 1 }, line = { 0.62, 0.82, 0.96 } },
    lead = { fill = { 0.36, 0.22, 0.48 }, ink = { 1, 1, 1 }, line = { 0.85, 0.72, 0.96 } },
    take = { fill = { 1, 0.97, 0.89 }, ink = G.ink, line = { 0.88, 0.88, 0.90 } },
}

local mates = {}   -- lo que se sabe de cada uno: [nombre] = { [misión] = { state, { { hechos, total } } } }
local askers = {}  -- quién me ha preguntado: [clave] = { name, seq, ids, last }
local incoming = {} -- mensajes a medias, por remitente y clase
local wanted, wantedSet, seq, version = {}, {}, 0, 0
local ancestors = {} -- [misión] = sus previas; se vacía al refrescar la lista

local function Clean(value) return value ~= nil and not (issecretvalue and issecretvalue(value)) end
local function Flag(fn, ...)
    if type(fn) ~= "function" then return false end
    local ok, value = pcall(fn, ...)
    return ok and Clean(value) and value and true or false
end
local function MyKey()
    local guid = UnitGUID("player")
    return guid and guid:match("(%x+)$") or "0"
end
local function Enabled() return DB().group ~= false end

local function Channel()
    if not Flag(IsInGroup) then return nil end
    local _, kind = IsInInstance()
    if kind == "pvp" or kind == "arena" then return nil end
    if LE_PARTY_CATEGORY_INSTANCE and Flag(IsInGroup, LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
    return "PARTY"
end
local function Locked() return Flag(C_ChatInfo and C_ChatInfo.InChatMessagingLockdown) end

-- Apuntes de la prueba: dónde se envía y se recibe, y qué contesta el juego
local function Note(field, value)
    local inside, kind = IsInInstance()
    local where = inside and (kind == "raid" and "banda" or "mazmorra") or "fuera"
    if Flag(IsEncounterInProgress) then where = where .. ", jefe"
    elseif Flag(InCombatLockdown) then where = where .. ", combate" end
    local log = DB().groupTest or {}
    DB().groupTest = log
    log[where] = log[where] or {}
    log[where][field] = value or (log[where][field] or 0) + 1
end

---------------------------------------------------------------------
-- Envío: una cola con lo último de cada clase; si llega algo más nuevo, sustituye a lo que esperaba
---------------------------------------------------------------------
local outbox, pumping = {}, false
local Pump

local function Later(seconds)
    if pumping then return end
    pumping = true
    C_Timer.After(seconds, function() pumping = false Pump() end)
end

function Pump()
    local item = outbox[1]
    if not item then return end
    local channel = Channel()
    if not (channel and Enabled() and C_ChatInfo and C_ChatInfo.SendAddonMessage) then wipe(outbox) return end
    if Locked() then
        Note("bloqueado")
        return Later(LOCKED)
    end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, item[item.at], channel)
    if ok and (result == true or result == 0) then
        Note("enviados")
        item.at, item.tries = item.at + 1, 0
        if item.at > #item then table.remove(outbox, 1) end
        return Later(SEND_EVERY)
    end
    Note("rechazados")
    Note("motivo", ok and tostring(result) or "error")
    item.tries = item.tries + 1
    if item.tries >= MAX_TRIES then table.remove(outbox, 1) end
    Later(RETRY)
end

local function Send(kind, key, number, text)
    if not (Enabled() and Channel()) then return end
    version = version % 9999 + 1
    local tag, count = kind .. key, math.max(1, math.ceil(#text / CHUNK))
    local item = { tag = tag, at = 1, tries = 0 }
    for i = 1, count do
        item[i] = ("%s;%s;%d;%d;%d;%d;%s"):format(kind, key, number, version, i, count, text:sub((i - 1) * CHUNK + 1, i * CHUNK))
    end
    for i, old in ipairs(outbox) do
        if old.tag == tag then outbox[i] = item return Later(SEND_EVERY) end
    end
    outbox[#outbox + 1] = item
    Later(SEND_EVERY)
end

---------------------------------------------------------------------
-- Preguntar y contestar
---------------------------------------------------------------------
-- Las misiones van ordenadas y como diferencia con la anterior, en hexadecimal: así ocupan poco
local function Ask()
    if #wanted == 0 then return end
    local parts, last = {}, 0
    for i, id in ipairs(wanted) do parts[i], last = ("%x"):format(id - last), id end
    Send("R", MyKey(), seq, table.concat(parts, ","))
end

local function ReadIDs(text)
    local ids, last = {}, 0
    for part in text:gmatch("[^,]+") do
        local step = part:match("^%x%x?%x?%x?%x?%x?$") and tonumber(part, 16)
        if not step or #ids >= MAX_IDS then return nil end
        last = last + step
        ids[#ids + 1] = last
    end
    return ids
end

local function MyState(id)
    if Flag(C_QuestLog.IsQuestFlaggedCompleted, id) then return DONE end
    local ok, index = pcall(C_QuestLog.GetLogIndexForQuestID, id)
    if not (ok and Clean(index) and (index or 0) > 0) then return NONE end
    return Flag(C_QuestLog.IsComplete, id) and READY or ACTIVE
end

local function Answer(asker, force)
    local states, counts = {}, {}
    for i, id in ipairs(asker.ids) do
        local state = MyState(id)
        states[i] = state
        if state == ACTIVE then
            local list = {}
            for n, o in ipairs(ns.ObjectiveList(id)) do
                local need = Clean(o.need) and math.max(o.need or 0, 1) or 1
                local have = o.part >= 1 and need or Clean(o.have) and o.have or 0
                list[n] = ("%d/%d"):format(have, need)
            end
            if #list > 0 then counts[#counts + 1] = i .. ":" .. table.concat(list, ",") end
        end
    end
    local text = table.concat(states) .. "|" .. table.concat(counts, "|")
    if text == asker.last and not force then return end
    asker.last = text
    Send("A", asker.key, asker.seq, text)
end

-- Tras un cambio en el diario, con una pausa para juntar varios. Cada uno espera algo distinto.
local answering = false
local function AnswerAll()
    if answering or not next(askers) then return end
    answering = true
    C_Timer.After(1.5 + math.random(), function()
        answering = false
        if not (Enabled() and Channel()) then return end
        for _, asker in pairs(askers) do Answer(asker) end
    end)
end

local function ReadAnswer(name, number, text)
    if number ~= seq then return end -- a una pregunta anterior
    local states, counts = text:match("^(%d*)|(.*)$")
    if not states or #states ~= #wanted then return end
    local info = {}
    for i, id in ipairs(wanted) do info[id] = { state = tonumber(states:sub(i, i)) } end
    for index, list in counts:gmatch("(%d+):([%d/,]+)") do
        local quest = info[wanted[tonumber(index)] or 0]
        if quest then
            quest.counts = {}
            for have, need in list:gmatch("(%d+)/(%d+)") do quest.counts[#quest.counts + 1] = { have, need } end
        end
    end
    mates[name] = info
    ns.Float.GroupChanged()
end

-- «Nombre-Reino», sin espacios: así coinciden el remitente de un mensaje y el compañero
local function FullName(name)
    if not name then return nil end
    if not name:find("-", 1, true) then name = name .. "-" .. (GetNormalizedRealmName() or "") end
    return (name:gsub("%s", ""))
end

local function OnMessage(text, sender)
    if not (Clean(text) and Clean(sender)) then Note("ocultos") return end
    local kind, key, number, ver, i, count, body = text:match("^(%u);(%x+);(%d+);(%d+);(%d+);(%d+);(.*)$")
    if not kind then return end
    sender = FullName(sender)
    if sender == FullName((UnitName("player"))) then return end
    Note("recibidos")
    number, i, count = tonumber(number), tonumber(i), tonumber(count)
    if count < 1 or count > MAX_PARTS or i < 1 or i > count then return end
    if kind == "A" and key ~= MyKey() then return end -- contesta a otro
    local slot = sender .. kind
    local buffer = incoming[slot]
    if not buffer or buffer.ver ~= ver or buffer.count ~= count then
        buffer = { ver = ver, count = count, got = 0 }
        incoming[slot] = buffer
    end
    if not buffer[i] then buffer[i], buffer.got = body, buffer.got + 1 end
    if buffer.got < count then return end
    incoming[slot] = nil
    local whole = table.concat(buffer, "", 1, count)
    if kind == "H" then
        Ask()
    elseif kind == "R" then
        local ids = ReadIDs(whole)
        if not ids then return end
        askers[key] = { key = key, name = sender, seq = number, ids = ids }
        C_Timer.After(math.random(), function()
            if askers[key] and askers[key].ids == ids then Answer(askers[key], true) end
        end)
    elseif kind == "A" then
        ReadAnswer(sender, number, whole)
    end
end

---------------------------------------------------------------------
-- Lo que usa la lista flotante
---------------------------------------------------------------------
-- Compañeros del grupo: { unit, name, label, letter }
local function Mates()
    local list, used = {}, {}
    for i = 1, 4 do
        local unit = "party" .. i
        if Flag(UnitExists, unit) and Flag(UnitIsPlayer, unit) then
            local name, realm = UnitName(unit)
            if Clean(name) and Clean(realm or "") and name ~= UNKNOWNOBJECT then
                local full = FullName(realm and realm ~= "" and name .. "-" .. realm or name)
                local first, second = name:match("^([%z\1-\127\194-\244][\128-\191]*)([%z\1-\127\194-\244]?[\128-\191]*)")
                list[#list + 1] = { unit = unit, name = full, label = name, letter = first or "?", two = (first or "?") .. (second or "") }
                used[first or "?"] = (used[first or "?"] or 0) + 1
            end
        end
    end
    for _, mate in ipairs(list) do
        if used[mate.letter] > 1 then mate.letter = mate.two end -- dos con la misma inicial
    end
    return list
end

function Group.Active() return Enabled() and Channel() ~= nil end

-- Las misiones de la lista y las de sus cadenas. Solo se vuelve a preguntar si aparece alguna nueva.
function Group.Want(quests, dungeon)
    wipe(ancestors)
    if not Group.Active() then return end
    local set, fresh = {}, false
    local function Add(id)
        if id and not set[id] then
            set[id] = true
            fresh = fresh or not wantedSet[id]
        end
    end
    for _, quest in ipairs(quests) do
        Add(quest)
        local chain = ns.Chain(quest, dungeon)
        for _, step in ipairs(chain and chain.steps or {}) do Add(step.id) end
    end
    if not fresh then return end
    wanted, wantedSet, seq = {}, set, seq % 999 + 1
    for id in pairs(set) do wanted[#wanted + 1] = id end
    table.sort(wanted)
    for i = #wanted, MAX_IDS + 1, -1 do wanted[i] = nil end
    Ask()
end

local function Before(id)
    if not ancestors[id] then
        ancestors[id] = {}
        for _, step in ipairs(ns.Path(id)) do
            if step.id ~= id then ancestors[id][step.id] = true end
        end
    end
    return ancestors[id]
end

local function Counts(quest, counts)
    local mine, parts = ns.ObjectiveList(quest), {}
    for i, count in ipairs(counts or {}) do
        local name = mine[i] and mine[i].text:gsub("%s*%d+%s*/%s*%d+%s*", ""):gsub("^[%s:]+", ""):gsub("[%s:]+$", "") or ""
        parts[i] = (name ~= "" and name .. " " or "") .. count[1] .. "/" .. count[2]
    end
    return table.concat(parts, " · ")
end

-- Cómo lleva la misión: aspecto (LOOK), estado y detalle. Nil si aún no se sabe.
local function Status(mate, quest, dungeon)
    local info = mates[mate.name]
    if not info then
        local ok, on = pcall(C_QuestLog.IsUnitOnQuest, mate.unit, quest)
        if not ok or not Clean(on) then return nil end
        return on and "work" or "take", on and "La lleva" or "No la lleva", "Sin datos de KovSuite: no se sabe más"
    end
    local own = info[quest]
    if not own then return nil end
    if own.state == DONE then return "done", "Hecha" end
    if own.state == READY then return "turnin", "Para entregar" end
    if own.state == ACTIVE then return "work", "En marcha", Counts(quest, own.counts) end
    local chain = ns.Chain(quest, dungeon)
    local steps = chain and chain.steps or {}
    local past, touched = {}, false -- lo anterior a una que lleva o ha hecho está superado, aunque no conste
    for _, step in ipairs(steps) do
        local state = info[step.id] and info[step.id].state or NONE
        if state ~= NONE then
            if state == DONE then past[step.id] = true end
            for id in pairs(Before(step.id)) do past[id] = true end
        end
    end
    if past[quest] then return "done", "Hecha" end
    local before, left, at = Before(quest), 0, nil
    for i, step in ipairs(steps) do
        if before[step.id] then
            if past[step.id] or info[step.id] and info[step.id].state ~= NONE then touched = true end
            if not past[step.id] then left, at = left + 1, at or i end
        end
    end
    if left == 0 then return "take", "Sin coger" end
    if not touched then return "take", "Sin coger", left == 1 and "Antes le falta 1 misión" or ("Antes le faltan %d misiones"):format(left) end
    return "lead", ("Previa %d de %d"):format(at, #steps), ns.Title(steps[at].id)
end

-- Las de clase se las gestiona cada uno
local function IsClassQuest(quest)
    local classes = ns.Field(quest, "requiredClasses")
    return classes ~= nil and classes ~= 0
end

-- Circulitos de una fila: { letter, look }
function Group.Row(quest, dungeon)
    local list = {}
    if not (quest and Group.Active()) or IsClassQuest(quest) then return list end
    for _, mate in ipairs(Mates()) do
        local look = Status(mate, quest, dungeon)
        if look then list[#list + 1] = { letter = mate.letter, look = Group.LOOK[look] } end
    end
    return list
end

-- Detalle para el recuadro que sale al pasar el ratón
function Group.AddTooltip(tip, quest, dungeon)
    if not (quest and Group.Active()) or IsClassQuest(quest) then return end
    local first = true
    for _, mate in ipairs(Mates()) do
        local look, state, detail = Status(mate, quest, dungeon)
        if look then
            if first then
                tip:AddLine(" ")
                tip:AddLine("Tu grupo, en «" .. ns.Title(quest) .. "»", 1, 0.84, 0.42, true)
                first = false
            end
            local c = Group.LOOK[look].line
            tip:AddDoubleLine(mate.label, state, 1, 1, 1, c[1], c[2], c[3])
            if detail and detail ~= "" then tip:AddLine(detail, 0.75, 0.75, 0.78, true) end
        end
    end
    if not first then tip:AddLine(" ") end
end

function Group.Toggle()
    DB().group = not Enabled()
    if not Enabled() then
        wipe(outbox) wipe(askers) wipe(mates) wipe(incoming)
        wanted, wantedSet = {}, {}
    else
        Send("H", MyKey(), 0, "")
    end
    ns.Float.Refresh()
end
function Group.IsOn() return Enabled() end

-- /kqc grupo: cómo va la comunicación; además vuelve a preguntar, para poder probarla en cualquier sitio
function Group.Report()
    ns.Print("progreso del grupo:")
    if not Enabled() then print("  Está desactivado. Se activa en /kqc opciones.") return end
    if not Channel() then print("  No estás en un grupo.") end
    for _, mate in ipairs(Mates()) do
        print(("  %s: %s"):format(mate.label, mates[mate.name] and "ha contestado" or "sin respuesta (puede que no tenga esta versión de KovSuite)"))
    end
    if Channel() then
        print("  Mensajes bloqueados por el juego ahora mismo: " .. (Locked() and "sí" or "no"))
        if #wanted == 0 then print("  Abre la lista flotante de una mazmorra para preguntar al grupo.") else
            Ask()
            print("  He vuelto a preguntar. Repite el comando en unos segundos.")
        end
    end
    for where, log in pairs(DB().groupTest or {}) do
        print(("  En %s: enviados %d, recibidos %d, rechazados %d%s, bloqueados %d, ocultos %d"):format(where, log.enviados or 0, log.recibidos or 0,
            log.rechazados or 0, log.motivo and " (" .. log.motivo .. ")" or "", log.bloqueado or 0, log.ocultos or 0))
    end
end

---------------------------------------------------------------------
-- Eventos
---------------------------------------------------------------------
local roster = ""
local function OnRoster()
    local names, present = {}, {}
    for i, mate in ipairs(Mates()) do names[i], present[mate.name] = mate.name, true end
    table.sort(names)
    local now = table.concat(names, ",")
    if now == roster then return end
    roster = now
    for name in pairs(mates) do if not present[name] then mates[name] = nil end end
    for key, asker in pairs(askers) do if not present[asker.name] then askers[key] = nil end end
    if #wanted > 0 then Ask() end
    ns.Float.Refresh() -- la primera vez aún no se ha preguntado nada
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "CHAT_MSG_ADDON", "GROUP_ROSTER_UPDATE", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN",
                     "QUEST_ACCEPTED", "QUEST_REMOVED", "UNIT_QUEST_LOG_CHANGED" }) do
    pcall(ev.RegisterEvent, ev, e) -- algunos eventos pueden no existir en este cliente
end
ev:SetScript("OnEvent", function(_, event, a, b, _, d)
    if event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
        C_Timer.After(6, function() -- con el diario y el grupo ya cargados
            OnRoster()
            Send("H", MyKey(), 0, "")
        end)
    elseif event == "CHAT_MSG_ADDON" then
        if Clean(a) and a == PREFIX and Enabled() then OnMessage(b, d) end
    elseif event == "GROUP_ROSTER_UPDATE" then
        C_Timer.After(1, OnRoster) -- los nombres tardan un momento
    elseif event == "UNIT_QUEST_LOG_CHANGED" then
        if Clean(a) and a ~= "player" and Group.Active() then ns.Float.GroupChanged() end
    else
        AnswerAll()
    end
end)
