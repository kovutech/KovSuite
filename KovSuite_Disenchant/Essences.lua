-- KovSuite - Desencantar: esencias que valen más convertidas: sombreado azul en las bolsas y aviso en el tooltip.
-- El sombreado sigue el sistema de KovSuite Quest Highlight: una textura sobre el icono del hueco.
local _, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local TINT = { .35, .8, 1, .45 } -- azul celeste
local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
local itemCount = (C_Item and C_Item.GetItemCount) or GetItemCount

local function ItemID(link) return link and tonumber(link:match("item:(%d+)")) end

-- La esencia a la que conviene convertir este objeto, o nil. Las inferiores necesitan 3.
function ns.ConvertTarget(itemID)
    if not (itemID and ns.ESSENCE_OF[itemID]) then return end
    local target = ns.Conversion(itemID)
    if not target then return end
    if not ns.ESSENCE_OF[itemID].greater and (itemCount and itemCount(itemID) or 0) < 3 then return end
    return target
end

-- ------------------------------------------------------------
-- Bolsas normales y banco
-- ------------------------------------------------------------

local marked = setmetatable({}, { __mode = "k" }) -- botones a los que se ha puesto la marca
local stats = { frames = 0, buttons = 0, essences = 0, marked = 0, err = nil, baganator = nil, bagUpdates = 0 }

local function EnsureMarks(btn)
    if btn.KGSTint then return end
    local icon = btn.icon or btn.Icon
    if not icon then
        local name = btn.GetName and btn:GetName()
        icon = name and _G[name .. "IconTexture"]
    end
    local tint = btn:CreateTexture(nil, "ARTWORK", nil, 7)
    tint:SetAllPoints(icon or btn)
    tint:SetColorTexture(unpack(TINT))
    tint:Hide()
    local corner = btn:CreateTexture(nil, "OVERLAY", nil, 7)
    corner:SetSize(14, 14)
    corner:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
    corner:Hide()
    btn.KGSTint, btn.KGSCorner = tint, corner
    marked[btn] = true
end

local function MarkButton(btn, link)
    stats.buttons = stats.buttons + 1
    local itemID = ItemID(link)
    if itemID and ns.ESSENCE_OF[itemID] then stats.essences = stats.essences + 1 end
    local target = ns.ConvertTarget(itemID)
    if target then stats.marked = stats.marked + 1 end
    if not target then
        if btn.KGSTint then btn.KGSTint:Hide() btn.KGSCorner:Hide() end
        return
    end
    EnsureMarks(btn)
    btn.KGSTint:Show()
    btn.KGSCorner:SetTexture(select(5, C_Item.GetItemInfoInstant(target)))
    btn.KGSCorner:Show()
end

local function BagIDOf(btn)
    if btn.GetBagID then return btn:GetBagID() end
    local parent = btn.GetParent and btn:GetParent()
    return parent and parent.GetID and parent:GetID()
end

local function ScanFrameItems(frame)
    if frame.EnumerateValidItems then
        for _, btn in frame:EnumerateValidItems() do
            local bag = BagIDOf(btn)
            MarkButton(btn, bag and getLink(bag, btn:GetID()))
        end
        return
    end
    local name, bag = frame:GetName(), frame:GetID()
    for i = 1, frame.size or 36 do
        local btn = name and _G[name .. "Item" .. i]
        if btn and btn:IsShown() then MarkButton(btn, getLink(bag, btn:GetID())) end
    end
end

local function UpdateBags()
    stats.frames, stats.buttons, stats.essences, stats.marked = 0, 0, 0, 0
    for i = 1, NUM_CONTAINER_FRAMES or 13 do
        local frame = _G["ContainerFrame" .. i]
        if frame and frame:IsShown() then
            stats.frames = stats.frames + 1
            ScanFrameItems(frame)
        end
    end
    local combined = _G.ContainerFrameCombinedBags
    if combined and combined:IsShown() then
        stats.frames = stats.frames + 1
        ScanFrameItems(combined)
    end
    if BankFrame and BankFrame:IsShown() then
        for i = 1, 28 do
            local btn = _G["BankFrameItem" .. i]
            if btn and btn:IsShown() then MarkButton(btn, getLink(-1, i)) end
        end
    end
end

local function SafeUpdate()
    local ok, err = pcall(UpdateBags)
    stats.err = not ok and tostring(err) or nil
    if not ok and ns.Debug then ns.Debug("esencias en las bolsas: %s", tostring(err)) end
end
ns.UpdateEssenceMarks = SafeUpdate

local scheduled, baganatorToo = false, false
local RefreshBaganator
local function Schedule()
    if scheduled then return end
    scheduled = true
    local function run()
        scheduled = false
        SafeUpdate()
        if baganatorToo then
            baganatorToo = false
            RefreshBaganator()
        end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.05, run) else run() end
end

-- ------------------------------------------------------------
-- Baganator (opcional): sombreado y esquina, como en Quest Highlight
-- ------------------------------------------------------------

local function BaganatorInit(btn)
    local corner = btn:CreateTexture(nil, "OVERLAY")
    corner:SetSize(14, 14)
    local tint = btn:CreateTexture(nil, "ARTWORK", nil, 7)
    tint:SetAllPoints(btn.icon or btn.Icon or btn)
    tint:SetColorTexture(unpack(TINT))
    tint:Hide()
    corner.tint = tint
    return corner
end

local function BaganatorUpdate(corner, details)
    stats.bagUpdates = stats.bagUpdates + 1
    local target = ns.ConvertTarget(ItemID(details and details.itemLink))
    if corner.tint then corner.tint:SetShown(target ~= nil) end
    if not target then return false end
    corner:SetTexture(select(5, C_Item.GetItemInfoInstant(target)))
    return true
end

function RefreshBaganator()
    local api = Baganator and Baganator.API
    if not api then return end
    if api.RequestItemButtonsRefresh then api.RequestItemButtonsRefresh()
    elseif api.RequestBagRefresh then api.RequestBagRefresh() end
end

-- Tras una búsqueda cambian los precios: hay que repasar las marcas
-- Se agrupan: una búsqueda grande puede cambiar muchos precios seguidos
function ns.RefreshEssenceMarks()
    baganatorToo = true
    Schedule()
end


-- ------------------------------------------------------------
-- Tooltip de cualquier esencia
-- ------------------------------------------------------------

local function AddEssenceLines(tooltip, itemID)
    local pair = ns.ESSENCE_OF[itemID]
    if not pair then return end
    local own, other = ns.RawPrice(itemID), ns.FreshSeen(pair.other)
    local otherName = C_Item.GetItemInfo(pair.other) or ("objeto " .. pair.other)
    if own and own > 0 and not other then
        tooltip:AddLine(" ")
        tooltip:AddLine(("KovSuite Desencantar: no se sabe si vale más convertida: busca %s en esta subasta (vale 1 hora)")
            :format(otherName), .6, .6, .6, true)
        return
    end
    if not (own and other and own > 0 and other > 0) then return end
    -- Se compara lo mismo: 1 superior frente a 3 inferiores
    local asIs, converted, asIsText, convertedText
    if pair.greater then
        asIs, converted = own, other * 3
        asIsText, convertedText = "1 tal cual", "como 3x " .. otherName
    else
        asIs, converted = own * 3, other
        asIsText, convertedText = "3 tal cual", "como 1x " .. otherName
    end
    tooltip:AddLine(" ")
    if ns.Conversion(itemID) then
        tooltip:AddLine(("KovSuite Desencantar: vale más convertida (+%s)"):format(ns.Money(converted - asIs)), .35, .8, 1)
    else
        tooltip:AddLine("KovSuite Desencantar: mejor venderla tal cual", .6, .6, .6)
    end
    tooltip:AddDoubleLine("     " .. asIsText, ns.Money(asIs), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("     " .. convertedText, ns.Money(converted), 1, 1, 1, 1, 1, 1)
    if not pair.greater and ns.Conversion(itemID) and (itemCount and itemCount(itemID) or 0) < 3 then
        tooltip:AddLine("     hacen falta 3 para convertir", .6, .6, .6)
    end
end

-- Precio en la subasta de tu facción y en Aguasnegras, lo que queda tras su comisión y dónde conviene vender
local function Ago(t)
    local s = time() - t
    if s < 3600 then return ("hace %d min"):format(math.floor(s / 60)) end
    if s < 86400 then return ("hace %d h"):format(math.floor(s / 3600)) end
    return ("hace %d d"):format(math.floor(s / 86400))
end

ns.Ago = Ago

local function AddHouseLines(tooltip, itemID)
    local lines, best, second = {}, nil, nil
    for _, house in ipairs({ ns.FACTION, ns.NEUTRAL }) do
        local e = ns.Seen(house)[itemID]
        if e then
            local net = math.floor(e.p * (1 - ns.Cut(house) / 100))
            lines[#lines + 1] = { house = house, price = e.p, net = net, t = e.t }
            if not best or net > best.net then best, second = lines[#lines], best else second = lines[#lines] end
        end
    end
    if #lines == 0 then return end
    tooltip:AddLine(" ")
    tooltip:AddLine("KovSuite Desencantar: precio en cada subasta", 1, .82, 0)
    for _, l in ipairs(lines) do
        tooltip:AddDoubleLine(("     %s: %s"):format(ns.HouseName(l.house), ns.Money(l.price)),
            ("te quedan %s · %s"):format(ns.Money(l.net), Ago(l.t)), 1, 1, 1, .7, .7, .7)
    end
    if #lines == 1 then
        local other = lines[1].house == ns.FACTION and ns.NEUTRAL or ns.FACTION
        tooltip:AddLine(("     %s: sin datos; busca allí para comparar"):format(ns.HouseName(other)), .6, .6, .6)
    elseif best.net > second.net then
        tooltip:AddLine(("     Mejor vender en %s (+%s por unidad)"):format(ns.HouseName(best.house),
            ns.Money(best.net - second.net)), .2, 1, .2)
    else
        tooltip:AddLine("     Da lo mismo en las dos", .6, .6, .6)
    end
end
ns.AddHouseLines = AddHouseLines

local function AddAll(tooltip, itemID)
    if not itemID then return end
    AddHouseLines(tooltip, itemID)
    AddEssenceLines(tooltip, itemID)
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        if tooltip == GameTooltip and data and data.id then AddAll(tooltip, data.id) end
    end)
elseif GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnTooltipSetItem", function(tooltip)
        local _, link = tooltip:GetItem()
        AddAll(tooltip, ItemID(link))
    end)
end
ns.AddEssenceLines = AddEssenceLines

-- /kgs esencias: por qué se marca o no cada esencia que llevas, y si las bolsas se están mirando
function ns.EssenceReport()
    local P = ns.Print
    local any = false
    local done = {}
    for itemID, pair in pairs(ns.ESSENCE_OF) do
        local greater = pair.greater and itemID or pair.other
        local lesser = pair.greater and pair.other or itemID
        local have = (itemCount and itemCount(greater) or 0) + (itemCount and itemCount(lesser) or 0)
        if not done[greater] and have > 0 then
            done[greater], any = true, true
            local gp, gFrom, gAt = ns.RawPrice(greater)
            local lp, lFrom, lAt = ns.RawPrice(lesser)
            local gName = C_Item.GetItemInfo(greater) or ("objeto " .. greater)
            local lName = C_Item.GetItemInfo(lesser) or ("objeto " .. lesser)
            P(("%s (llevas %d) / %s (llevas %d)"):format(gName, itemCount(greater), lName, itemCount(lesser)))
            if not gp or not lp then
                P(("     |cffff5555sin precio de %s:|r busca en la subasta (con niveles que la incluyan) o revisa TSM.")
                    :format(not gp and gName or lName))
            else
                local verdict
                if ns.Conversion(greater) then verdict = "|cff59ccffconviene convertir la superior en 3 inferiores|r"
                elseif ns.Conversion(lesser) then verdict = "|cff59ccffconviene convertir 3 inferiores en 1 superior|r"
                elseif not (ns.FreshSeen(greater) and ns.FreshSeen(lesser)) then
                    verdict = ("no se convierte: falta el precio de %s visto en esta subasta en la última hora")
                        :format(ns.FreshSeen(lesser) and gName or lName)
                else verdict = "valen lo mismo: no se marca" end
                local function From(src, at)
                    if src == "subasta" then return ("subasta, hace %d min"):format(math.floor((time() - at) / 60)) end
                    if src == "búsqueda" then return "última búsqueda del panel" end
                    if src == "Auctionator" then return "base de datos de Auctionator, escaneado hoy" end
                    return "mercado de TSM: busca la esencia en la subasta para usar el precio actual"
                end
                P(("     1 superior %s (%s)"):format(ns.Money(gp), From(gFrom, gAt)))
                P(("     3 inferiores %s (%s)"):format(ns.Money(lp * 3), From(lFrom, lAt)))
                local diff = math.abs(gp - lp * 3) / math.min(gp, lp * 3) * 100
                P(("     diferencia %.1f %%: %s"):format(diff, verdict))
                if ns.Conversion(lesser) and itemCount(lesser) < 3 then P("     y hacen falta 3 inferiores para convertir") end
            end
        end
    end
    if not any then P("no llevas ninguna esencia en las bolsas.") end
    SafeUpdate()
    P(("bolsas normales abiertas: %d, huecos mirados: %d, esencias vistas: %d, marcadas: %d")
        :format(stats.frames, stats.buttons, stats.essences, stats.marked))
    if stats.err then P("|cffff5555error al mirar las bolsas:|r " .. stats.err) end
    if Baganator then
        P(("Baganator: %s, veces que ha preguntado: %d."):format(stats.baganator or "no registrado", stats.bagUpdates))
        P("     En Baganator hay que activar el icono de esquina «KovSuite Desencantar: esencia que vale más convertida» en sus opciones (Iconos / Esquinas).")
    end
end

-- ------------------------------------------------------------
-- Arranque
-- ------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event)
    if event ~= "PLAYER_LOGIN" then return Schedule() end
    self:RegisterEvent("BAG_UPDATE_DELAYED")
    self:RegisterEvent("BANKFRAME_OPENED")
    if Baganator and Baganator.API and Baganator.API.RegisterCornerWidget then
        local ok, err = pcall(Baganator.API.RegisterCornerWidget, "KovSuite Desencantar: esencia que vale más convertida",
            "kovgoldsuite_convert", BaganatorUpdate, BaganatorInit, "top_left", false)
        stats.baganator = ok and "registrado" or ("error: " .. tostring(err))
    end
    for _, name in ipairs({ "ContainerFrame_Update", "ContainerFrame_UpdateAll", "ContainerFrame_GenerateFrame",
        "OpenBag", "BankFrameItemButton_Update" }) do
        if type(_G[name]) == "function" then hooksecurefunc(name, Schedule) end
    end
    -- Red de seguridad: repaso cada medio segundo con las bolsas abiertas
    local elapsed = 0
    CreateFrame("Frame"):SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.5 then return end
        elapsed = 0
        SafeUpdate()
    end)
end)
