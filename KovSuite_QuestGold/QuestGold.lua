-- KovSuite - Quest Gold
-- Suma el dinero que darían como recompensa todas las misiones del diario
-- y lo muestra en una ventana (Window.lua).
--   /kqg          abre o cierra la ventana
--   /kqg detalle  lo escribe en el chat, con la recompensa de cada misión

local _, ns = ...

local DEFAULTS = {
    minimap      = true, -- botón del minimapa
    minimapAngle = 250,
    -- pos = { punto, puntoRelativo, x, y } si se ha movido la ventana a mano
}
local Module = KovSuite:RegisterModule("QuestGold", DEFAULTS)
function ns.DB() return Module.db or DEFAULTS end

local function Print(...)
    print("|cff33ff99KovSuite QuestGold|r:", ...)
end
ns.Print = Print

-- Dinero en formato oro/plata/cobre con iconos (iconSize es opcional)
local function FormatMoney(copper, iconSize)
    copper = math.floor(tonumber(copper) or 0)
    if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then
        return C_CurrencyInfo.GetCoinTextureString(copper, iconSize)
    elseif GetCoinTextureString then
        return GetCoinTextureString(copper, iconSize)
    end
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    return string.format("|cffffd700%do|r |cffc7c7cf%dp|r |cffeda55f%dc|r", gold, silver, copper % 100)
end
ns.FormatMoney = FormatMoney

-- En los clientes de estilo clásico las funciones GetQuestLog* leen la misión
-- seleccionada en el diario; en los modernos aceptan el questID. Se hacen las
-- dos cosas y al terminar se deja la selección como estaba.
local function SaveSelection()
    local saved = {}
    if GetQuestLogSelection then saved.index = GetQuestLogSelection() end
    if C_QuestLog and C_QuestLog.GetSelectedQuest then saved.questID = C_QuestLog.GetSelectedQuest() end
    return saved
end

local function Select(index, questID)
    if SelectQuestLogEntry and index then SelectQuestLogEntry(index) end
    if C_QuestLog and C_QuestLog.SetSelectedQuest and questID then C_QuestLog.SetSelectedQuest(questID) end
end

local function RestoreSelection(saved)
    if SelectQuestLogEntry and saved.index then SelectQuestLogEntry(saved.index) end
    if C_QuestLog and C_QuestLog.SetSelectedQuest and saved.questID and saved.questID ~= 0 then
        C_QuestLog.SetSelectedQuest(saved.questID)
    end
end

local function IsComplete(questID, flag)
    if C_QuestLog and C_QuestLog.IsComplete and questID then
        local ok, done = pcall(C_QuestLog.IsComplete, questID)
        if ok and done ~= nil then return done and true or false end
    end
    return flag == true or flag == 1 -- en el formato antiguo -1 es "fallida"
end

-- Lista de misiones del diario: { index, questID, title, complete }
-- collapsed = true si alguna cabecera plegada puede esconder misiones.
local function CollectQuests()
    local quests, collapsed = {}, false
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, (C_QuestLog.GetNumQuestLogEntries()) do
            local info = C_QuestLog.GetInfo(i)
            if info then
                if info.isHeader then
                    if info.isCollapsed then collapsed = true end
                elseif not info.isHidden and info.questID then
                    quests[#quests + 1] = {
                        index = i, questID = info.questID, title = info.title,
                        complete = IsComplete(info.questID, info.isComplete),
                    }
                end
            end
        end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
        for i = 1, (GetNumQuestLogEntries()) do
            local title, _, _, isHeader, isCollapsed, isComplete, _, questID = GetQuestLogTitle(i)
            if isHeader then
                if isCollapsed then collapsed = true end
            elseif title then
                quests[#quests + 1] = {
                    index = i, questID = questID, title = title,
                    complete = IsComplete(questID, isComplete),
                }
            end
        end
    end
    return quests, collapsed
end

local function ReadMoney(quest)
    Select(quest.index, quest.questID)
    local reward, required = 0, 0
    if GetQuestLogRewardMoney then
        reward = GetQuestLogRewardMoney(quest.questID) or 0
    end
    if C_QuestLog and C_QuestLog.GetRequiredMoney and quest.questID then
        required = C_QuestLog.GetRequiredMoney(quest.questID) or 0
    elseif GetQuestLogRequiredMoney then
        required = GetQuestLogRequiredMoney(quest.questID) or 0
    end
    return tonumber(reward) or 0, tonumber(required) or 0
end

-- Leer una recompensa obliga a cambiar un instante la misión seleccionada, y eso puede avisar a la
-- ventana de que el diario ha cambiado. Por eso cada una se lee una vez y se recuerda.
local MAX_TRIES = 3
local known = {} -- [questID] = { reward, required, tries }
function ns.ForgetRewards() wipe(known) end

-- { quests, collapsed, total, ready, required, withMoney, readyCount }, o nil y el error
function ns.Read()
    local quests, collapsed = CollectQuests()
    local saved
    local ok, err = pcall(function()
        for _, quest in ipairs(quests) do
            local key = quest.questID or quest.title
            local k = known[key]
            -- si el juego aún no tenía los datos de la recompensa, se vuelve a intentar
            local loaded = not HaveQuestRewardData or not quest.questID or HaveQuestRewardData(quest.questID)
            if not k or (not k.loaded and k.tries < MAX_TRIES) then
                saved = saved or SaveSelection()
                local reward, required = ReadMoney(quest)
                k = { reward = reward, required = required, loaded = loaded, tries = (k and k.tries or 0) + 1 }
                known[key] = k
            end
            quest.reward, quest.required = k.reward, k.required
        end
    end)
    if saved then RestoreSelection(saved) end
    if not ok then return nil, err end

    local data = { quests = quests, collapsed = collapsed, total = 0, ready = 0, required = 0,
                   withMoney = 0, readyCount = 0 }
    for _, quest in ipairs(quests) do
        data.total = data.total + quest.reward
        data.required = data.required + quest.required
        if quest.reward > 0 then
            data.withMoney = data.withMoney + 1
            if quest.complete then
                data.ready = data.ready + quest.reward
                data.readyCount = data.readyCount + 1
            end
        end
    end
    return data
end

-- Resumen y desglose en el chat
local function Report()
    ns.ForgetRewards()
    local data, err = ns.Read()
    if not data then
        Print("|cffff3333error al leer las recompensas:|r " .. tostring(err))
        return
    end
    local quests, collapsed = data.quests, data.collapsed
    if #quests == 0 then
        Print("no tienes misiones en el diario.")
        return
    end
    local total, ready, required = data.total, data.ready, data.required
    local withMoney, readyCount = data.withMoney, data.readyCount

    Print(string.format("%d misiones en el diario, %d dan dinero.", #quests, withMoney))
    print("  Total si las completas todas: " .. FormatMoney(total))
    print(string.format("  |cff33ff33Completadas (%d):|r %s", readyCount, FormatMoney(ready)))
    print(string.format("  Pendientes (%d): %s", withMoney - readyCount, FormatMoney(total - ready)))
    if required > 0 then
        print("  |cffff9933Hay que pagar para completar algunas:|r " .. FormatMoney(required))
    end

    table.sort(quests, function(a, b)
        if a.reward ~= b.reward then return a.reward > b.reward end
        return (a.title or "") < (b.title or "")
    end)
    for _, quest in ipairs(quests) do
        if quest.reward > 0 or quest.required > 0 then
            local line = "    " .. FormatMoney(quest.reward) .. "  " .. tostring(quest.title)
            if quest.complete then line = line .. " |cff33ff33(completa)|r" end
            if quest.required > 0 then line = line .. " |cffff9933(pide " .. FormatMoney(quest.required) .. ")|r" end
            print(line)
        end
    end

    if collapsed then
        print("  |cffaaaaaaHay cabeceras plegadas en el diario: si faltan misiones, despliégalas y repite.|r")
    end
end

SLASH_KOVSUITEQUESTGOLD1 = "/kqg"
SlashCmdList.KOVSUITEQUESTGOLD = function(msg)
    msg = strtrim((msg or ""):lower())
    if msg == "" then
        ns.Toggle()
    elseif msg == "detalle" or msg == "d" then
        Report()
    elseif msg == "minimapa" then
        ns.DB().minimap = not ns.DB().minimap
        ns.UpdateMinimapButton()
        Print(ns.DB().minimap and "botón del minimapa visible." or "botón del minimapa oculto. /kqg minimapa lo recupera.")
    elseif msg == "recolocar" then
        ns.ResetPosition()
    else
        Print("comandos:")
        print("  /kqg - abre o cierra la ventana con el dinero de tus misiones")
        print("  /kqg detalle - lo escribe en el chat, con la recompensa de cada misión")
        print("  /kqg minimapa - muestra u oculta el botón del minimapa")
        print("  /kqg recolocar - devuelve la ventana al centro")
    end
end
