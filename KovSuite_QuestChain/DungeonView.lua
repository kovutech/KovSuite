-- KovSuite - Quest Chain: vista de la pestaña Mazmorras
-- Dos pantallas: tarjetas para elegir mazmorra, y la mazmorra como un camino en tres columnas
-- (por hacer o coger fuera -> ya aceptadas -> ya dentro) con la ruta por zonas debajo.
-- Las ilustraciones son del propio juego; si falta alguna se usa un color con un icono.

local _, ns = ...

local View = { WIDTH = 1000, HEIGHT = 680 }
ns.View = View

local ui                        -- utilidades de Window.lua (ns.ui)
local picker, page
local filter = "level"          -- "level", "all" o "raid"
local counts, queue = {}, {}    -- recuento por mazmorra y las que faltan por calcular
local COUNT_MS = 6              -- tiempo máximo por fotograma al calcularlo
local LEVEL_RANGE = 6

local WHITE = "Interface\\Buttons\\WHITE8X8"
local ICONS = "Interface\\Icons\\"
local INK, INK_SOFT = { 0.18, 0.11, 0.07 }, { 0.36, 0.25, 0.16 }
local PARCHMENT, PARCHMENT_HOVER = { 0.95, 0.88, 0.72 }, { 1, 0.96, 0.84 }

---------------------------------------------------------------------
-- Ilustraciones
---------------------------------------------------------------------
-- ID de archivo de la pantalla de carga de cada una (tablas Map y LoadingScreens del juego)
local ART = {
    [209] = 131869, [491] = 131865, [717] = 131870, [718] = 131882, [719] = 131823, [721] = 131841,
    [722] = 131864, [796] = 131852, [1176] = 131885, [1337] = 131876, [1477] = 131872, [1581] = 131833,
    [1583] = 131825, [1584] = 131824, [1977] = 131886, [2017] = 131871, [2057] = 131868, [2100] = 131850,
    [2159] = 131863, [2437] = 131862, [2557] = 131835, [2677] = 131827, [2717] = 131851, [3428] = 131819,
    [3429] = 131818, [3456] = 131854,
    -- nuevas de Forever
    [16544] = 7963775, -- Ciudad de Dalaran
    [16550] = 7963741, -- The Drowned City
    [16554] = 7963784, -- Blackmaw Hold
    [16597] = 7963778, -- Hyjal Summit
    [16611] = 7963782, -- Ruins of Lordaeron
    [16620] = 7963734, -- Alcaz Prison
    [16667] = 7963783, -- The Shaper's Terrace
    [16732] = 7963777, -- Excavation Site: Wetlands
    [16842] = 7963780, -- Krol'dok Stronghold
    [16871] = 7963774, -- The Barrow Deeps
    [16919] = 7963781, -- The Hall of Thanes
}
local FIRST_WIDE = 7000000 -- a partir de este ID son las panorámicas de Forever
-- Para las que se añadan al juego y aún no estén en la lista
local FALLBACK_ICON = "INV_Misc_Map_01"
local COLORS = {
    { 0.20, 0.34, 0.35 }, { 0.48, 0.16, 0.12 }, { 0.18, 0.36, 0.27 }, { 0.42, 0.29, 0.12 },
    { 0.13, 0.31, 0.42 }, { 0.30, 0.24, 0.40 }, { 0.45, 0.27, 0.15 },
}

-- Pone la ilustración recortada a la forma del hueco, o el color con su icono
local function SetArt(holder, id, width, height)
    local file = ART[id]
    local color = COLORS[id % #COLORS + 1]
    holder.Back:SetColorTexture(color[1], color[2], color[3], 1)
    holder.Art:SetShown(file and true or false)
    holder.ArtIcon:SetShown(not file)
    if file then
        -- las antiguas se guardan cuadradas pero se ven en 4:3; las de Forever son 16:9
        local aspect = file >= FIRST_WIDE and 16 / 9 or 4 / 3
        local part = math.min(0.96, aspect / (width / height))
        holder.Art:SetTexture(file)
        holder.Art:SetTexCoord(0.02, 0.98, 0.52 - part / 2, 0.52 + part / 2)
    else
        holder.ArtIcon:SetTexture(ICONS .. FALLBACK_ICON)
    end
end

---------------------------------------------------------------------
-- Piezas
---------------------------------------------------------------------
local function Block(parent, layer, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND")
    t:SetTexture(WHITE)
    t:SetVertexColor(r, g, b, a or 1)
    return t
end

local function Text(parent, font, width, color, lines)
    local t = parent:CreateFontString(nil, "OVERLAY", font)
    t:SetJustifyH("LEFT")
    if width then t:SetWidth(width) end
    t:SetWordWrap(true)
    if lines and t.SetMaxLines then t:SetMaxLines(lines) end
    if color then
        t:SetTextColor(color[1], color[2], color[3])
        t:SetShadowColor(0, 0, 0, 0) -- sobre pergamino la sombra emborrona
    end
    return t
end

local function Button(parent, label, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 24)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    return b
end

local function Scroll(parent, width)
    local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    scroll.scrollBarHideable = true -- sin barra cuando cabe todo
    if scroll.ScrollBar then scroll.ScrollBar:Hide() end -- el juego la muestra al hacer falta
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(width, 1)
    scroll:SetScrollChild(child)
    return scroll, child
end

-- Barra con un cuadro por misión que hay que llevar
local function MakeBar(parent, width, height)
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetSize(width, height)
    bar.cells = {}
    function bar:Set(have, total)
        for i = 1, math.max(total, #self.cells) do
            local cell = self.cells[i]
            if i <= total then
                if not cell then
                    cell = Block(self, "ARTWORK", 1, 1, 1)
                    self.cells[i] = cell
                end
                local step = width / total
                cell:ClearAllPoints()
                cell:SetPoint("LEFT", (i - 1) * step, 0)
                cell:SetSize(math.max(step - 3, 2), height)
                if i <= have then cell:SetVertexColor(0.50, 0.86, 0.35, 1)
                else cell:SetVertexColor(0.05, 0.03, 0.02, 0.85) end
                cell:Show()
            elseif cell then
                cell:Hide()
            end
        end
    end
    return bar
end

---------------------------------------------------------------------
-- Pantalla 1: elegir mazmorra
---------------------------------------------------------------------
local CARD_W, CARD_H, ART_H = 306, 142, 84
local cards = {}

local function CountText(count)
    if not count then return "|cffaaaaaaCalculando…|r" end
    if count.total == 0 then return "|cffaaaaaaNo hay que llevar ninguna|r" end
    local carried = ("llevas %d de %d"):format(count.have, count.total)
    local missing = count.total - count.have
    if missing == 0 then return "|cffa9f08aPuedes entrar|r · " .. carried end
    return ("|cffffcf8aTe %s %d|r · %s"):format(missing == 1 and "falta" or "faltan", missing, carried)
end

local function GetCard(i)
    if cards[i] then return cards[i] end
    local c = CreateFrame("Button", nil, picker.Grid)
    c:SetSize(CARD_W, CARD_H)
    c:SetPoint("TOPLEFT", ((i - 1) % 3) * (CARD_W + 11), -math.floor((i - 1) / 3) * (CARD_H + 11))
    c.Border = Block(c, "BACKGROUND", 0.42, 0.30, 0.16)
    c.Border:SetAllPoints()
    c.Fill = Block(c, "BORDER", 0.23, 0.15, 0.11)
    c.Fill:SetPoint("TOPLEFT", 2, -2)
    c.Fill:SetPoint("BOTTOMRIGHT", -2, 2)
    c.Back = c:CreateTexture(nil, "ARTWORK", nil, 0)
    c.Art = c:CreateTexture(nil, "ARTWORK", nil, 1)
    for _, t in ipairs({ c.Back, c.Art }) do
        t:SetPoint("TOPLEFT", 2, -2)
        t:SetSize(CARD_W - 4, ART_H)
    end
    c.ArtIcon = c:CreateTexture(nil, "ARTWORK", nil, 2)
    c.ArtIcon:SetSize(48, 48)
    c.ArtIcon:SetPoint("CENTER", c.Back)
    c.Level = Text(c, "GameFontHighlightSmall")
    c.Level:SetPoint("TOPRIGHT", -8, -ART_H - 9)
    c.Name = Text(c, "GameFontNormal", CARD_W - 84, nil, 1)
    c.Name:SetPoint("TOPLEFT", 8, -ART_H - 8)
    c.Bar = MakeBar(c, CARD_W - 16, 7)
    c.Bar:SetPoint("TOPLEFT", 8, -ART_H - 26)
    c.Count = Text(c, "GameFontHighlightSmall", CARD_W - 16, nil, 1)
    c.Count:SetPoint("TOPLEFT", 8, -ART_H - 38)
    c:SetScript("OnClick", function(self) ui.SelectDungeon(self.id) end)
    c:SetScript("OnEnter", function(self) self.Border:SetVertexColor(1, 0.96, 0.75) end)
    c:SetScript("OnLeave", function(self) self:Paint() end)
    function c:Paint()
        if self.id == ns.DB().dungeon then self.Border:SetVertexColor(1, 0.82, 0.25)
        else self.Border:SetVertexColor(0.42, 0.30, 0.16) end
    end
    function c:SetCount(count)
        self.Count:SetText(CountText(count))
        self.Bar:Set(count and count.have or 0, count and count.total or 0)
    end
    cards[i] = c
    return c
end

local function Filtered()
    if filter == "raid" then return ns.Dungeons(true) end
    local all = ns.Dungeons(false)
    if filter == "all" then return all end
    local level, near = UnitLevel("player") or 0, {}
    for _, dungeon in ipairs(all) do
        if math.abs(dungeon.level - level) <= LEVEL_RANGE then near[#near + 1] = dungeon end
    end
    return near
end

local function CreatePicker(parent)
    picker = CreateFrame("Frame", nil, parent)
    picker:SetAllPoints()
    local title = Text(picker, "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 18, -46)
    title:SetText("¿A dónde vas?")
    picker.Filters = {}
    local function SetFilter(key)
        filter = key
        picker.Scroll:SetVerticalScroll(0)
        View.Render(nil)
    end
    local x = -18
    for _, info in ipairs({ { "raid", "Bandas" }, { "all", "Todas" }, { "level", "Para tu nivel" } }) do
        local b = Button(picker, info[2], 112, function() SetFilter(info[1]) end)
        b:SetPoint("TOPRIGHT", x, -46)
        x = x - 118
        picker.Filters[info[1]] = b
    end
    picker.Scroll, picker.Grid = Scroll(picker, 3 * CARD_W + 22)
    picker.Scroll:SetPoint("TOPLEFT", 18, -84)
    picker.Scroll:SetPoint("BOTTOMRIGHT", -34, 34)
    picker.Empty = Text(picker, "GameFontHighlight", 700)
    picker.Empty:SetPoint("TOPLEFT", 20, -96)
    local note = Text(picker, "GameFontHighlightSmall", View.WIDTH - 60)
    note:SetPoint("BOTTOMLEFT", 18, 13)
    note:SetText("|cffaaaaaaCada cuadro de la barra es una misión que debes llevar aceptada al entrar.|r")
    -- los recuentos se calculan poco a poco para no dar tirones
    picker:SetScript("OnUpdate", function()
        if #queue == 0 then return end
        local start = debugprofilestop()
        repeat
            local card = table.remove(queue, 1)
            local have, total = ns.DungeonCounts(card.id)
            counts[card.id] = { have = have, total = total }
            card:SetCount(counts[card.id])
        until #queue == 0 or debugprofilestop() - start > COUNT_MS
    end)
end

local function RenderPicker()
    local list = Filtered()
    for key, b in pairs(picker.Filters) do b:SetEnabled(key ~= filter) end
    wipe(queue)
    for i, dungeon in ipairs(list) do
        local c = GetCard(i)
        c.id = dungeon.id
        SetArt(c, dungeon.id, CARD_W - 4, ART_H)
        c.Name:SetText(dungeon.name)
        c.Level:SetText("nivel " .. dungeon.level)
        c:SetCount(counts[dungeon.id])
        c:Paint()
        c:Show()
        queue[i] = c
    end
    for i = #list + 1, #cards do cards[i]:Hide() end
    picker.Grid:SetHeight(math.max(1, math.ceil(#list / 3) * (CARD_H + 11)))
    picker.Empty:SetText(ns.dungeonError or #list == 0
        and "No hay ninguna mazmorra cerca de tu nivel. Pulsa «Todas» para verlas." or "")
end

---------------------------------------------------------------------
-- Pantalla 2: la mazmorra
---------------------------------------------------------------------
local PAD, COL_GAP, HEAD_TOP, HEAD_H, BOTTOM_H = 16, 22, 36, 128, 122
local COL_W = math.floor((View.WIDTH - 2 * PAD - 2 * COL_GAP) / 3)
local CARD_INNER = COL_W - 38

local COLUMNS = {
    { key = "before", title = "Antes, fuera", text = "Cógelas o complétalas antes de entrar.", color = { 0.40, 0.28, 0.12 },
      icon = "INV_Misc_Map_01", empty = "No te queda nada pendiente fuera." },
    { key = "accept", title = "Lleva aceptadas", text = "Ya están en tu diario y se hacen dentro.", color = { 0.14, 0.29, 0.39 },
      icon = "INV_Misc_Bag_08", empty = "Todavía no llevas ninguna." },
    { key = "inside", title = "Ya dentro", text = "No las busques fuera: salen allí.", color = { 0.24, 0.35, 0.16 },
      icon = "INV_Misc_Key_04", empty = "No consta ninguna misión que se coja dentro." },
}

local TAGS = {
    ready = { "Lista para entregar", 0.18, 0.42, 0.23 },
    active = { "Ya la llevas", 0.18, 0.42, 0.23 },
    doing = { "En tu diario", 0.13, 0.36, 0.50 },
    go = { "Cógela ya", 0.62, 0.38, 0.02 },
    chain = { "Falta la cadena", 0.55, 0.18, 0.11 },
    later = { "Todavía no", 0.36, 0.33, 0.30 },
}

local KIND_ICON = {
    kill = ICONS .. "INV_Sword_04", collect = ICONS .. "INV_Misc_Bag_08", talk = "Interface\\GossipFrame\\GossipGossipIcon",
    object = ICONS .. "INV_Misc_Gear_01", event = ICONS .. "INV_Misc_QuestionMark",
}

-- El objeto que hay que reunir, si se conoce; si no, un dibujo según lo que toca hacer
local function QuestIcon(id)
    local kind, item = ns.QuestKind(id)
    if item and C_Item and C_Item.GetItemIconByID then
        local ok, icon = pcall(C_Item.GetItemIconByID, item)
        if ok and icon then return icon end
    end
    return KIND_ICON[kind]
end

local function Quoted(id) return "«" .. ns.Title(id) .. "»" end

local function GiverText(id, verb)
    local source = ns.BestSource(verb == "to" and ns.Finishers(id) or ns.Starters(id))
    if not source then return "No consta quién la da." end
    local place = source.spot and (source.spot.zone or ns.MapName(source.spot.map))
    local text
    if source.kind == "item" then
        text = source.from and (source.from.kind == "npc" and "Lo suelta " or "Está en ") .. source.from.name
            or "Empieza en el objeto " .. source.name
    elseif source.kind == "object" then
        text = "Está en " .. source.name
    else
        text = (verb == "to" and "Entrégala a " or "La da ") .. source.name
    end
    return place and text .. ", " .. place or text
end

-- Texto corto y etiqueta de cada misión según su columna
local function Describe(column, item)
    local id, state = item.entry.id, item.state
    if column == "inside" then
        return item.via and "Se abre con " .. Quoted(item.via) or GiverText(id), nil
    elseif item.leads then -- paso previo de otra misión
        local opens = item.leads and item.leads[1]
        local text = state == "ready" and GiverText(id, "to") or state ~= "active" and GiverText(id) or nil
        if opens then
            local more = #item.leads > 1 and (" y %d más"):format(#item.leads - 1) or ""
            text = (text and text .. "\n" or "") .. "Abre " .. Quoted(opens) .. more
        end
        return text or "", state == "ready" and "ready" or state == "active" and "doing"
            or state == "available" and "go" or "later"
    end
    if state == "active" or state == "ready" then
        return ns.Objectives(id)[1] or GiverText(id, "to"), "active"
    elseif item.obstacle then
        return item.obstacle, "later"
    elseif #item.before > 0 then
        return "Primero, " .. Quoted(item.before[1].id), "chain"
    end
    return GiverText(id), "go"
end

local function GetQuestCard(column, i)
    local c = column.cards[i]
    if c then return c end
    c = CreateFrame("Button", nil, column.List)
    c:SetWidth(CARD_INNER)
    c.Fill = Block(c, "BACKGROUND", PARCHMENT[1], PARCHMENT[2], PARCHMENT[3])
    c.Fill:SetAllPoints()
    c.IconBack = Block(c, "BORDER", 0.29, 0.20, 0.13)
    c.IconBack:SetPoint("TOPLEFT", 6, -6)
    c.IconBack:SetSize(36, 36)
    c.Icon = c:CreateTexture(nil, "ARTWORK")
    c.Icon:SetPoint("CENTER", c.IconBack)
    c.Icon:SetSize(32, 32)
    c.Title = Text(c, "GameFontNormal", CARD_INNER - 56, INK, 2)
    c.Title:SetPoint("TOPLEFT", 50, -6)
    c.Sub = Text(c, "GameFontHighlightSmall", CARD_INNER - 56, INK_SOFT, 3)
    c.Sub:SetPoint("TOPLEFT", c.Title, "BOTTOMLEFT", 0, -2)
    c.TagBack = Block(c, "BORDER", 1, 1, 1)
    c.TagBack:SetPoint("TOPLEFT", c.Sub, "BOTTOMLEFT", 0, -4)
    c.Tag = Text(c, "GameFontHighlightSmall")
    c.Tag:SetPoint("LEFT", c.TagBack, "LEFT", 6, 0)
    c:SetScript("OnClick", function(self) ui.ShowQuest(self.id) end)
    c:SetScript("OnEnter", function(self)
        self.Fill:SetVertexColor(PARCHMENT_HOVER[1], PARCHMENT_HOVER[2], PARCHMENT_HOVER[3])
        ui.QuestTooltip(self, self.id, self.guess)
    end)
    c:SetScript("OnLeave", function(self)
        self.Fill:SetVertexColor(PARCHMENT[1], PARCHMENT[2], PARCHMENT[3])
        GameTooltip:Hide()
    end)
    column.cards[i] = c
    return c
end

-- En "accept" solo van las que ya están en el diario; las que faltan por coger, con lo de fuera.
-- Primero lo que se puede hacer ya, luego lo que espera a una cadena y al final lo que aún no se puede.
local TAG_ORDER = { ready = 1, doing = 2, go = 3, chain = 4, later = 5 }

local function SplitColumns(plan)
    local before, accepted, order = {}, {}, {}
    local function AddBefore(item)
        local _, tag = Describe("before", item)
        before[#before + 1] = item
        order[item] = (TAG_ORDER[tag] or 5) * 1000 + #before
    end
    for _, item in ipairs(plan.before) do AddBefore(item) end
    for _, item in ipairs(plan.accept) do
        if item.state == "active" or item.state == "ready" then accepted[#accepted + 1] = item
        else AddBefore(item) end
    end
    table.sort(before, function(a, b) return order[a] < order[b] end)
    return { before = before, accept = accepted, inside = plan.inside }
end

local function RenderColumn(column, items)
    local y = 0
    for i, item in ipairs(items) do
        local c = GetQuestCard(column, i)
        local sub, tag = Describe(column.key, item)
        c.id, c.guess = item.entry.id, item.guess
        c.Icon:SetTexture(QuestIcon(c.id))
        c.Title:SetText(ns.Title(c.id))
        c.Sub:SetText(sub)
        local height = 6 + c.Title:GetStringHeight() + 2 + c.Sub:GetStringHeight() + 7
        local info = tag and TAGS[tag]
        c.Tag:SetShown(info ~= nil)
        c.TagBack:SetShown(info ~= nil)
        if info then
            c.Tag:SetText(info[1])
            c.TagBack:SetVertexColor(info[2], info[3], info[4], 1)
            c.TagBack:SetSize(c.Tag:GetStringWidth() + 12, 17)
            height = height + 20
        end
        height = math.max(height, 48)
        c:SetHeight(height)
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", 0, -y)
        c:Show()
        y = y + height + 6
    end
    for i = #items + 1, #column.cards do column.cards[i]:Hide() end
    column.List:SetHeight(math.max(y, 1))
    column.Empty:SetShown(#items == 0)
    column.Title:SetText(("%s (%d)"):format(column.title, #items))
end

local STOPS = 5
local CHIPS = { "plan", "outside", "unsure", "done", "repeatable", "related", "never" }

local function CreateStop(i)
    local width = (View.WIDTH - 2 * PAD - (STOPS - 1) * 8) / STOPS
    local b = CreateFrame("Button", nil, page)
    b:SetSize(width, 44)
    b:SetPoint("BOTTOMLEFT", PAD + (i - 1) * (width + 8), 42)
    b.Border = Block(b, "BACKGROUND", 0.61, 0.46, 0.21)
    b.Border:SetAllPoints()
    b.Fill = Block(b, "BORDER", 0.23, 0.15, 0.11)
    b.Fill:SetPoint("TOPLEFT", 1, -1)
    b.Fill:SetPoint("BOTTOMRIGHT", -1, 1)
    b.Number = Text(b, "GameFontNormalLarge")
    b.Number:SetPoint("LEFT", 9, 0)
    b.Name = Text(b, "GameFontNormal", width - 36, nil, 1)
    b.Name:SetPoint("TOPLEFT", 30, -7)
    b.Task = Text(b, "GameFontHighlightSmall", width - 36, nil, 1)
    b.Task:SetPoint("TOPLEFT", 30, -24)
    b:SetScript("OnClick", function(self)
        if self.list then ui.ShowList(self.list)
        elseif self.spot then ui.MarkSpot(self.spot, self.spotTitle) end
    end)
    b:SetScript("OnEnter", function(self)
        self.Border:SetVertexColor(1, 0.9, 0.55)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(self.name)
        for _, text in ipairs(self.tips) do GameTooltip:AddLine(text, 1, 1, 1, true) end
        GameTooltip:AddLine(self.list and "Clic para ver el detalle" or self.spot and "Clic para marcarlo en el mapa"
            or "No constan coordenadas", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.Border:SetVertexColor(0.61, 0.46, 0.21)
        GameTooltip:Hide()
    end)
    return b
end

local function CreatePage(parent)
    page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()

    -- cabecera ilustrada
    local head = CreateFrame("Frame", nil, page)
    page.Head = head
    head:SetPoint("TOPLEFT", 4, -HEAD_TOP)
    head:SetPoint("TOPRIGHT", -4, -HEAD_TOP)
    head:SetHeight(HEAD_H)
    head.Back = head:CreateTexture(nil, "BACKGROUND", nil, 0)
    head.Back:SetAllPoints()
    head.ArtW = 620
    head.Art = head:CreateTexture(nil, "BACKGROUND", nil, 1)
    head.Art:SetPoint("TOPRIGHT")
    head.Art:SetSize(head.ArtW, HEAD_H)
    head.ArtIcon = head:CreateTexture(nil, "BACKGROUND", nil, 1)
    head.ArtIcon:SetSize(84, 84)
    head.ArtIcon:SetPoint("RIGHT", -190, 0)
    -- oscurece hacia el texto para que se lea sobre cualquier imagen
    local solid = Block(head, "BORDER", 0.08, 0.06, 0.05, 1)
    solid:SetPoint("TOPLEFT")
    solid:SetPoint("BOTTOMLEFT")
    solid:SetWidth(View.WIDTH - 8 - head.ArtW + 70)
    local fade = Block(head, "BORDER", 1, 1, 1, 1)
    fade:SetPoint("TOPLEFT", solid, "TOPRIGHT")
    fade:SetPoint("BOTTOMLEFT", solid, "BOTTOMRIGHT")
    fade:SetWidth(230)
    if fade.SetGradient and CreateColor then
        fade:SetGradient("HORIZONTAL", CreateColor(0.08, 0.06, 0.05, 1), CreateColor(0.08, 0.06, 0.05, 0))
    else
        fade:Hide()
    end
    head.Name = Text(head, "GameFontNormalHuge", 440, nil, 1)
    head.Name:SetPoint("TOPLEFT", 16, -11)
    head.Info = Text(head, "GameFontHighlightSmall", 440, nil, 1)
    head.Info:SetPoint("TOPLEFT", 16, -38)
    head.Verdict = Text(head, "GameFontNormalLarge", 440, nil, 2)
    head.Verdict:SetPoint("TOPLEFT", 16, -55)
    head.Bar = MakeBar(head, 330, 12)
    head.Bar:SetPoint("BOTTOMLEFT", 16, 26)
    head.Count = Text(head, "GameFontHighlightSmall", 440, nil, 1)
    head.Count:SetPoint("BOTTOMLEFT", 16, 9)
    page.Mark = Button(head, "Marcar la entrada", 140, function()
        if page.entrance then ui.MarkSpot(page.entrance, page.entranceTitle) end
    end)
    page.Mark:SetPoint("BOTTOMRIGHT", -12, 10)
    local other = Button(head, "Otra mazmorra", 140, function() ui.SelectDungeon(nil) end)
    other:SetPoint("BOTTOMRIGHT", page.Mark, "TOPRIGHT", 0, 6)

    -- columnas
    page.Columns = {}
    for i, info in ipairs(COLUMNS) do
        local col = CreateFrame("Frame", nil, page)
        col.key, col.title, col.cards = info.key, info.title, {}
        col:SetPoint("TOPLEFT", PAD + (i - 1) * (COL_W + COL_GAP), -(HEAD_TOP + HEAD_H + 8))
        col:SetSize(COL_W, View.HEIGHT - HEAD_TOP - HEAD_H - 8 - BOTTOM_H)
        Block(col, "BACKGROUND", info.color[1], info.color[2], info.color[3], 0.95):SetAllPoints()
        local icon = col:CreateTexture(nil, "ARTWORK")
        icon:SetTexture(ICONS .. info.icon)
        icon:SetSize(30, 30)
        icon:SetPoint("TOPLEFT", 9, -8)
        col.Title = Text(col, "GameFontNormalLarge", COL_W - 56, nil, 1)
        col.Title:SetPoint("TOPLEFT", 47, -8)
        local text = Text(col, "GameFontHighlightSmall", COL_W - 56, nil, 1)
        text:SetPoint("TOPLEFT", 47, -26)
        text:SetText(info.text)
        col.Scroll, col.List = Scroll(col, CARD_INNER)
        col.Scroll:SetPoint("TOPLEFT", 9, -46)
        col.Scroll:SetPoint("BOTTOMRIGHT", -27, 8)
        col.Empty = Text(col, "GameFontHighlight", COL_W - 30)
        col.Empty:SetPoint("TOPLEFT", 14, -58)
        col.Empty:SetText(info.empty)
        if i < #COLUMNS then
            local arrow = page:CreateTexture(nil, "ARTWORK")
            arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
            arrow:SetSize(22, 22)
            arrow:SetPoint("LEFT", col, "RIGHT", 0, 0)
        end
        page.Columns[i] = col
    end

    -- ruta
    local title = Text(page, "GameFontNormal")
    title:SetPoint("BOTTOMLEFT", PAD, 92)
    title:SetText("Tu ruta")
    page.Stops = {}
    for i = 1, STOPS do page.Stops[i] = CreateStop(i) end

    page.Chips = {}
    for i, key in ipairs(CHIPS) do
        local b = Button(page, "", 100, function() ui.ShowList(key) end)
        b:SetHeight(22)
        page.Chips[i] = b
    end
end

local function TaskText(task)
    local verb = task.state == "ready" and "Entrega " or task.state == "active" and "Completa " or "Coge "
    return verb .. Quoted(task.id)
end

local function RenderRoute(dungeon, plan)
    local n = 0
    local function Stop(name, task, tips, spot, spotTitle, list)
        n = n + 1
        local b = page.Stops[n]
        b.name, b.tips, b.list = name, tips, list
        b.spot, b.spotTitle = ui.CanMark(spot) and spot or nil, spotTitle
        b.Number:SetText(tostring(n))
        b.Name:SetText(name)
        b.Task:SetText(task)
        b:Show()
    end
    local room = STOPS - 1 -- la última parada es siempre la mazmorra
    for i, group in ipairs(plan.groups) do
        if i == room and #plan.groups > room then
            local tips = {}
            for j = i, #plan.groups do tips[#tips + 1] = plan.groups[j].name end
            Stop(("%d paradas más"):format(#plan.groups - i + 1), "Ver todas", tips, nil, nil, "plan")
            break
        end
        local tips, first = {}, group.items[1]
        for j, task in ipairs(group.items) do tips[j] = TaskText(task) end
        local active = first.state == "active"
        Stop(active and "En tu diario" or group.name,
            #group.items == 1 and TaskText(first) or ("%d misiones"):format(#group.items), tips,
            first.source and first.source.spot, ns.Title(first.id), active and "plan" or nil)
    end
    Stop(dungeon.name, plan.total == 0 and "Entra cuando quieras" or plan.total == 1 and "Entra con la misión"
        or ("Entra con las %d"):format(plan.total), { "La entrada de la mazmorra." }, page.entrance, page.entranceTitle)
    for i = n + 1, STOPS do page.Stops[i]:Hide() end
end

local function RenderChips(id)
    local sizes, x = {}, PAD
    for _, section in ipairs((ns.DungeonList(id, ""))) do sizes[section.key] = #section.items end
    for i, key in ipairs(CHIPS) do
        local b = page.Chips[i]
        local working = key == "related" and ns.relatedState == "working"
        local shown = key == "plan" or working or (sizes[key] or 0) > 0
        b:SetShown(shown)
        if shown then
            b:SetText(key == "plan" and "Ver en lista"
                or ui.SECTIONS[key].short .. ": " .. (working and "buscando…" or sizes[key]))
            local label = b:GetFontString()
            local width = (label and label:GetStringWidth() or 100) + 26
            b:SetWidth(width)
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", x, 12)
            x = x + width + 6
        end
    end
end

local lastPage
local function RenderPage(id)
    local dungeon, plan, head = ns.Dungeon(id), ns.Prepare(id), page.Head
    SetArt(head, id, head.ArtW, HEAD_H)
    if lastPage ~= id then
        lastPage = id
        for _, col in ipairs(page.Columns) do col.Scroll:SetVerticalScroll(0) end
    end
    page.entrance, page.entranceTitle = nil, "Entrada de " .. dungeon.name
    for _, spot in ipairs(dungeon.entrances) do
        if not page.entrance and ui.CanMark(spot) then page.entrance = spot end
    end
    page.Mark:SetEnabled(page.entrance ~= nil)

    head.Name:SetText(dungeon.name)
    local first = dungeon.entrances[1]
    local where = first and (first.zone or ns.MapName(first.map))
    head.Info:SetText(("Misiones de nivel %d%s"):format(dungeon.level, where and " · Entrada en " .. where or ""))
    if plan.pending > 0 then
        head.Verdict:SetText(("|cffffcf5aEspera antes de entrar: te %s %d %s|r"):format(
            plan.pending == 1 and "falta" or "faltan", plan.pending, plan.pending == 1 and "misión" or "misiones"))
    elseif plan.total > 0 then
        head.Verdict:SetText("|cffa9f08aPuedes entrar: llevas todas las misiones|r")
    else
        head.Verdict:SetText("|cffa9f08aPuedes entrar: no hay que llevar ninguna|r")
    end
    head.Bar:Set(plan.have, plan.total)
    local count = plan.total > 1 and ("Llevas %d de las %d que debes tener aceptadas"):format(plan.have, plan.total)
        or plan.total == 1 and (plan.have == 1 and "Ya llevas la única que hace falta" or "Solo tienes que llevar una") or ""
    if #plan.unsure > 0 then
        count = count .. (count ~= "" and " · " or "") .. ("%d sin datos suficientes"):format(#plan.unsure)
    end
    head.Count:SetText(count)

    local columns = SplitColumns(plan)
    for _, col in ipairs(page.Columns) do RenderColumn(col, columns[col.key]) end
    RenderRoute(dungeon, plan)
    RenderChips(id)
end

---------------------------------------------------------------------
-- Para Window.lua
---------------------------------------------------------------------
function View.Create(parent)
    ui = ns.ui
    CreatePicker(parent)
    CreatePage(parent)
end

-- Con ID enseña esa mazmorra; sin ID, las tarjetas para elegir
function View.Render(id)
    picker:SetShown(id == nil)
    page:SetShown(id ~= nil)
    if id then RenderPage(id) else RenderPicker() end
end
