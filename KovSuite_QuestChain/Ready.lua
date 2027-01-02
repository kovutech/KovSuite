-- KovSuite - Quest Chain: aviso de que ya se puede entrar en la mazmorra
-- Al conseguir la última misión que hay que llevar a la mazmorra de la lista flotante salen una ventana y un
-- sonido. Solo se cierra con «Aceptar». La condición es la misma que la del texto verde de la lista.
-- Lo ya avisado se guarda por personaje (readySeen[GUID][mazmorra], las misiones que se llevaban): solo se
-- vuelve a avisar de esa mazmorra si después se consigue alguna misión nueva para ella.
-- Se desactiva en /kqc opciones (readyAlert). /kqc aviso lo enseña de nuevo.

local _, ns = ...
local DB, Print = ns.DB, ns.Print
local Style = KovSuite.Style
local C = Style.COLORS

local Ready = {}
ns.Ready = Ready

local WIDTH, PAD, HEAD_H, MAX_NAMES = 420, 12, 170, 10
local BELL, FALLBACK = 12889, 3175 -- la campana más suave del reloj del juego; si no suena, el ping del minimapa
local win
local shownID, shownQuests -- lo que enseña la ventana
local waiting -- mazmorra de la que falta avisar
local retry = false

-- Las misiones que llevas si ya se puede entrar; si no, nil
local function Carried(id)
    if not (id and ns.ready and ns.relatedState == "ready" and ns.Dungeon(id)) then return nil end
    local plan = ns.Prepare(id)
    if plan.total == 0 or plan.have < plan.total or ns.DungeonProgress(id).complete or ns.TooLow(id) then return nil end
    local quests = {}
    for _, item in ipairs(plan.accept) do
        if item.state == "ready" or item.state == "active" then quests[#quests + 1] = item.entry.id end
    end
    return #quests > 0 and quests or nil, plan
end

local function Seen(id)
    local db, guid = DB(), UnitGUID("player")
    if not guid then return {} end
    db.readySeen = db.readySeen or {}
    db.readySeen[guid] = db.readySeen[guid] or {}
    db.readySeen[guid][id] = db.readySeen[guid][id] or {}
    return db.readySeen[guid][id]
end

local function MarkSeen(id, quests)
    local seen = Seen(id)
    for _, quest in ipairs(quests) do seen[quest] = true end
end

---------------------------------------------------------------------
-- Ventana
---------------------------------------------------------------------
-- Borde verde que late, por fuera de la ventana
local function AddGlow(frame)
    local glow = CreateFrame("Frame", nil, frame)
    glow:SetPoint("TOPLEFT", -5, 5)
    glow:SetPoint("BOTTOMRIGHT", 5, -5)
    for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local line = Style.Block(glow, "BACKGROUND", 0.45, 0.95, 0.40)
        line:SetPoint(side[1])
        line:SetPoint(side[2])
        line:SetSize(5, 5)
    end
    local pulse = glow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.2)
    fade:SetDuration(0.8)
    fade:SetSmoothing("IN_OUT")
    frame:SetScript("OnShow", function() pulse:Play() end)
    frame:SetScript("OnHide", function() pulse:Stop() end)
end

local function Create()
    if win then return end
    -- sin UISpecialFrames: Escape no la cierra
    win = CreateFrame("Frame", "KovSuiteQuestChainReadyFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    win:Hide()
    win:SetPoint("CENTER", 0, 80)
    win:SetFrameStrata("FULLSCREEN_DIALOG")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    Style.Wood(win)
    AddGlow(win)

    local head = CreateFrame("Frame", nil, win)
    head:SetPoint("TOPLEFT", 4, -4)
    head:SetPoint("TOPRIGHT", -4, -4)
    head:SetHeight(HEAD_H)
    head.Back = head:CreateTexture(nil, "BACKGROUND")
    head.Back:SetAllPoints()
    head.Art = head:CreateTexture(nil, "BORDER")
    head.Art:SetAllPoints()
    head.ArtIcon = head:CreateTexture(nil, "BORDER")
    head.ArtIcon:SetSize(48, 48)
    head.ArtIcon:SetPoint("TOP", 0, -24)
    local r, g, b = unpack(C.shade)
    local shade = Style.Block(head, "ARTWORK", r, g, b, 0.7) -- oscurece la imagen detrás del texto
    shade:SetPoint("BOTTOMLEFT")
    shade:SetPoint("BOTTOMRIGHT")
    shade:SetHeight(84)
    if shade.SetGradient and CreateColor then
        shade:SetVertexColor(1, 1, 1, 1)
        shade:SetHeight(120)
        shade:SetGradient("VERTICAL", CreateColor(r, g, b, 1), CreateColor(r, g, b, 0))
    end
    win.Head = head
    win.Name = Style.Text(head, "GameFontHighlightLarge", WIDTH - 40)
    win.Name:SetJustifyH("CENTER")
    win.Name:SetPoint("BOTTOM", 0, 12)
    local title = Style.Text(head, "GameFontNormalHuge", WIDTH - 40)
    title:SetJustifyH("CENTER")
    title:SetPoint("BOTTOM", win.Name, "TOP", 0, 6)
    title:SetText("¡Ya puedes entrar!")

    local card = CreateFrame("Frame", nil, win)
    card:SetPoint("TOPLEFT", PAD, -(HEAD_H + 12))
    Style.Block(card, "BACKGROUND", C.parchment[1], C.parchment[2], C.parchment[3]):SetAllPoints()
    card.Title = Style.Text(card, "GameFontNormal", WIDTH - 2 * PAD - 28, C.ink)
    card.Title:SetPoint("TOPLEFT", 14, -11)
    card.List = Style.Text(card, "GameFontHighlight", WIDTH - 2 * PAD - 28, C.inkSoft)
    card.List:SetPoint("TOPLEFT", card.Title, "BOTTOMLEFT", 0, -8)
    card.List:SetSpacing(5)
    win.Card = card

    local ok = Style.FlatButton(win, 180, 34)
    ok:SetPoint("BOTTOM", 0, 16)
    ok:SetLook("Aceptar", C.green, { 1, 1, 1 })
    ok:SetScript("OnClick", function()
        MarkSeen(shownID, shownQuests)
        win:Hide()
    end)
end

local function PlayBell()
    local ok, will = pcall(PlaySound, BELL, "Master")
    if not (ok and will) then pcall(PlaySound, FALLBACK, "Master") end
end

local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t "

local function Open(id, quests, plan)
    Create()
    shownID, shownQuests = id, quests
    ns.SetArt(win.Head, id, WIDTH - 8, HEAD_H)
    win.Name:SetText(ns.Dungeon(id).name)
    local card, lines = win.Card, {}
    card.Title:SetText(plan.low > 0 and "Llevas todas las misiones que puedes coger ahora"
        or #quests == 1 and "Llevas la única misión que hay que coger fuera" or "Llevas todas las misiones que hay que coger fuera")
    for i, quest in ipairs(quests) do
        if i > MAX_NAMES then
            lines[#lines + 1] = ("… y %d más"):format(#quests - MAX_NAMES)
            break
        end
        lines[#lines + 1] = CHECK .. ns.Title(quest)
    end
    local low = ns.LowText(plan)
    if low then lines[#lines + 1] = "|cff8a5400" .. low .. ".|r" end
    card.List:SetText(table.concat(lines, "\n"))
    local height = 11 + card.Title:GetStringHeight() + 8 + card.List:GetStringHeight() + 12
    card:SetSize(WIDTH - 2 * PAD, height)
    win:SetSize(WIDTH, HEAD_H + 12 + height + 66)
    win:Show()
    PlayBell()
end

---------------------------------------------------------------------
-- Cuándo sale
---------------------------------------------------------------------
local function TryOpen()
    local id = waiting
    if not id or retry or InCombatLockdown() then return end -- en combate, al terminar
    local news, missing = _G.KovSuiteNewsFrame, _G.KovSuiteMissingFrame
    if win and win:IsShown() or news and news:IsShown() or missing and missing:IsShown() then -- de una en una
        retry = true
        C_Timer.After(2, function() retry = false TryOpen() end)
        return
    end
    waiting = nil
    if not DB().readyAlert or DB().floatDungeon ~= id then return end
    local quests, plan = Carried(id) -- puede haber cambiado mientras esperaba
    if quests then Open(id, quests, plan) end
end

-- La lista flotante lo llama cada vez que repasa las misiones
function Ready.Check(id)
    if not DB().readyAlert or waiting == id or win and win:IsShown() and shownID == id then return end
    local quests = Carried(id)
    if not quests then return end
    if ns.CurrentDungeon() == id then MarkSeen(id, quests) return end -- ya está dentro
    local seen, fresh = Seen(id), false
    for _, quest in ipairs(quests) do fresh = fresh or not seen[quest] end
    if not fresh then return end
    waiting = id
    C_Timer.After(1, TryOpen) -- deja que se cierre la ventana de la misión
end

function Ready.IsOn() return DB().readyAlert == true end

function Ready.Toggle()
    DB().readyAlert = not DB().readyAlert
    if DB().readyAlert then ns.Float.Refresh() else waiting = nil end
end

-- /kqc aviso
function Ready.Show()
    local id = DB().floatDungeon
    local dungeon = ns.ready and id and ns.Dungeon(id)
    if not dungeon then Print("elige antes una mazmorra para la lista flotante.") return end
    ns.StartRelated()
    local quests, plan = Carried(id)
    if not quests then Print("todavía no hay aviso para " .. dungeon.name .. ": sale al conseguir todas las misiones que hay que llevar.") return end
    Open(id, quests, plan)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", TryOpen)
