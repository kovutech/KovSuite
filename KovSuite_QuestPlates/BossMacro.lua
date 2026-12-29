-- KovSuite - Quest Plates: macro para buscar al jefe
-- Un addon no puede seleccionar enemigos por su cuenta: solo lo hace una macro que pulsas tú. Esta prueba
-- con el nombre de cada jefe de la mazmorra (Bosses.lua) y termina en "/kqp visto": si hay objetivo, es un
-- jefe, y se marca su placa. No hace falta leer su nombre, que dentro de las mazmorras está oculto.

local _, ns = ...
local Plain, Print = ns.Plain, ns.Print

local MACRO = "KovJefe"
local ICON = "INV_Misc_Spyglass_03"
local START, FINISH = "/cleartarget", "/kqp visto\n/targetlasttarget [noexists]"
local LIMIT = 255 -- lo que admite el juego en una macro

local beaten = {}  -- [ID de encuentro] = true: ya vencidos en esta visita
local names = {}   -- [ID de personaje] = nombre en el idioma del juego
local aimed        -- cuándo se seleccionó un jefe con la macro; nil si has cambiado de objetivo
local pending      -- la macro está sin poner al día
local full         -- no han cabido todos

local function Instance()
    local _, kind, _, _, _, _, _, id = GetInstanceInfo()
    if kind == "party" or kind == "raid" then return Plain(id) end
end

local function NpcName(id)
    if names[id] then return names[id] end
    local ok, data = pcall(function() return C_TooltipInfo.GetHyperlink(("unit:Creature-0-0-0-0-%d-0000000000"):format(id)) end)
    local line = ok and Plain(data) and Plain(data.lines) and data.lines[1]
    local name = line and Plain(line.leftText)
    if type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT or name == RETRIEVING_DATA then
        local chain = KovSuite.modules and KovSuite.modules.QuestChain
        local found, other = pcall(function() return chain.NpcName(id) end)
        name = found and other or nil
    end
    names[id] = name
    return name
end

-- Texto de la macro y si falta algún nombre por llegar
local function Body()
    local lines, size, missing, seen = { START }, #START + #FINISH + 2, false, {}
    full = false
    for _, boss in ipairs(ns.Bosses[Instance() or 0] or {}) do
        local dead = false
        for _, id in ipairs(boss.id) do dead = dead or beaten[id] end
        for _, npc in ipairs(dead and {} or boss.npc) do
            local name = NpcName(npc)
            if not name then
                missing = true
            elseif not seen[name] then
                seen[name] = true
                local line = "/targetexact " .. name
                if size + #line + 1 <= LIMIT then
                    lines[#lines + 1], size = line, size + #line + 1
                else
                    full = true
                end
            end
        end
    end
    lines[#lines + 1] = FINISH
    return table.concat(lines, "\n"), missing
end

local tries = 0
local function Refresh()
    local index = GetMacroIndexByName(MACRO)
    if not index or index == 0 or not Instance() then return end
    if InCombatLockdown() then pending = true return end -- en combate no se pueden tocar las macros
    pending = nil
    local body, missing = Body()
    if GetMacroBody(index) ~= body then EditMacro(index, nil, nil, body) end
    if missing and tries < 5 then -- los nombres pueden tardar en llegar
        tries = tries + 1
        C_Timer.After(2, Refresh)
    end
end

function ns.CreateBossMacro()
    if InCombatLockdown() then return Print("la macro se puede crear al salir de combate.") end
    local index = GetMacroIndexByName(MACRO)
    if not index or index == 0 then
        local ok, made = pcall(CreateMacro, MACRO, ICON, (Body()), nil)
        if not ok or not made then return Print("no se ha podido crear la macro. ¿Tienes llenas las macros generales?") end
    end
    tries = 0
    Refresh()
    Print("la macro «" .. MACRO .. "» está lista, en las macros generales. Arrástrala a una barra (/macro) y púlsala para buscar al jefe.")
    if full then Print("aquí hay más jefes de los que caben: entran los siguientes según vais venciendo a los primeros.") end
end

---------------------------------------------------------------------
-- Datos para intentar reconocerlos sin macro más adelante
---------------------------------------------------------------------
local function Ask(fn, ...)
    if not fn then return "-" end
    local ok, value = pcall(fn, ...)
    if not ok then return "error" end
    if issecretvalue and issecretvalue(value) then return "oculto" end
    return tostring(value)
end

local function Traits(unit)
    return table.concat({ "nivel " .. Ask(UnitLevel, unit), Ask(UnitClassification, unit), Ask(UnitCreatureType, unit),
        "poder " .. Ask(UnitPowerType, unit), "jefe " .. Ask(UnitIsBossMob, unit) }, " / ")
end

local function Log(kind, unit)
    local db, place = ns.Module.db, Instance()
    if not (db and place) then return end
    db.traits = db.traits or {}
    local all = db.traits[place] or {}
    db.traits[place] = all
    all[kind] = all[kind] or {}
    all[kind][Traits(unit)] = true
end

function ns.LogUnit(unit) if Ask(UnitCanAttack, "player", unit) ~= "false" then Log("vistos", unit) end end

---------------------------------------------------------------------
-- Última línea de la macro
---------------------------------------------------------------------
function ns.BossSeen()
    if not ns.Bosses[Instance() or 0] then return Print("aquí no constan jefes. La macro solo sirve en mazmorras y bandas.") end
    if not UnitExists("target") then return Print("ningún jefe cerca.") end
    if Ask(UnitIsDead, "target") == "true" then return Print("ese jefe ya está muerto.") end
    aimed = GetTime()
    Log("jefes", "target")
    if C_NamePlate.GetNamePlateForUnit("target") then
        ns.UpdateAll()
    else
        Print("jefe seleccionado. Se marcará en cuanto se vea su placa.")
    end
end

-- ¿Es la placa del jefe que ha seleccionado la macro?
function ns.IsAimed(plate) return aimed ~= nil and C_NamePlate.GetNamePlateForUnit("target") == plate end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_TARGET_CHANGED", "ENCOUNTER_END" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, id, _, _, _, success)
    if event == "PLAYER_TARGET_CHANGED" then
        -- el aviso del cambio que hace la propia macro puede llegar un poco después
        if aimed and GetTime() - aimed > 0.5 then aimed = nil end
    elseif event == "ENCOUNTER_END" then
        if Plain(success) == 1 and Plain(id) then beaten[id], pending = true, true end
    elseif event == "PLAYER_ENTERING_WORLD" then
        beaten, tries = {}, 0
        C_Timer.After(2, Refresh)
    elseif pending then
        Refresh()
    end
end)
