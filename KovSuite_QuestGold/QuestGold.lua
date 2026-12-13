-- KovSuite - Quest Gold
-- Suma el dinero que darían como recompensa todas las misiones del diario
-- y lo muestra en el chat con /kqg.
--   /kqg          total, lo que dan las completadas y lo que dan las pendientes
--   /kqg detalle  además, la recompensa de cada misión

local DEFAULTS = {}
local Module = KovSuite:RegisterModule("QuestGold", DEFAULTS)

local function Print(...)
    print("|cff33ff99KovSuite QuestGold|r:", ...)
end

-- Dinero en formato oro/plata/cobre con iconos
local function FormatMoney(copper)
    copper = math.floor(tonumber(copper) or 0)
    if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then
        return C_CurrencyInfo.GetCoinTextureString(copper)
    elseif GetCoinTextureString then
        return GetCoinTextureString(copper)
    end
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    return string.format("|cffffd700%do|r |cffc7c7cf%dp|r |cffeda55f%dc|r", gold, silver, copper % 100)
end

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

local function Report(detail)
    local quests, collapsed = CollectQuests()
    if #quests == 0 then
        Print("no tienes misiones en el diario.")
        return
    end

    local saved = SaveSelection()
    local ok, err = pcall(function()
        for _, quest in ipairs(quests) do
            quest.reward, quest.required = ReadMoney(quest)
        end
    end)
    RestoreSelection(saved)
    if not ok then
        Print("|cffff3333error al leer las recompensas:|r " .. tostring(err))
        return
    end

    local total, ready, required = 0, 0, 0
    local withMoney, readyCount = 0, 0
    for _, quest in ipairs(quests) do
        total = total + quest.reward
        required = required + quest.required
        if quest.reward > 0 then withMoney = withMoney + 1 end
        if quest.complete and quest.reward > 0 then
            ready = ready + quest.reward
            readyCount = readyCount + 1
        end
    end

    Print(string.format("%d misiones en el diario, %d dan dinero.", #quests, withMoney))
    print("  Total si las completas todas: " .. FormatMoney(total))
    print(string.format("  |cff33ff33Completadas (%d):|r %s", readyCount, FormatMoney(ready)))
    print(string.format("  Pendientes (%d): %s", withMoney - readyCount, FormatMoney(total - ready)))
    if required > 0 then
        print("  |cffff9933Hay que pagar para completar algunas:|r " .. FormatMoney(required))
    end

    if detail then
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
    end

    if collapsed then
        print("  |cffaaaaaaHay cabeceras plegadas en el diario: si faltan misiones, despliégalas y repite.|r")
    end
end

SLASH_KOVSUITEQUESTGOLD1 = "/kqg"
SlashCmdList.KOVSUITEQUESTGOLD = function(msg)
    msg = strtrim((msg or ""):lower())
    if msg == "" then
        Report(false)
    elseif msg == "detalle" or msg == "d" then
        Report(true)
    else
        Print("comandos:")
        print("  /kqg - dinero total de las misiones del diario")
        print("  /kqg detalle - lo mismo, con la recompensa de cada misión")
    end
end
