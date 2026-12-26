-- KovSuite - Pestañas del panel de la casa de subastas
-- Los módulos que ponen un panel junto a la subasta comparten el sitio: solo se ve el de la
-- pestaña elegida. Si solo hay un módulo, no hay pestañas y su panel se ve siempre.

local K = KovSuite
local S = K.Style
local Tabs = { list = {}, bars = {} }
K.AuctionTabs = Tabs

-- La elegida, dorada con letra oscura; la otra, apagada
local GOLD = S.COLORS.gold
local ON, OFF = { 0.93, 0.74, 0.30 }, S.COLORS.strip
local ON_INK, OFF_INK = S.COLORS.ink, { 0.80, 0.73, 0.56 }

-- onChange(elegida): el módulo enseña u oculta lo suyo
function Tabs:Register(key, order, title, icon, onChange)
    table.insert(self.list, { key = key, order = order, title = title, icon = icon, onChange = onChange })
    table.sort(self.list, function(a, b) return a.order < b.order end)
end

function Tabs:Has(key)
    for _, tab in ipairs(self.list) do
        if tab.key == key then return true end
    end
    return false
end

function Tabs:Selected()
    local saved = K.db and K.db.auctionTab or "gold"
    if self:Has(saved) then return saved end
    return self.list[1] and self.list[1].key
end

function Tabs:Paint()
    for _, bar in ipairs(self.bars) do
        for _, b in ipairs(bar) do
            local on = b.key == self:Selected()
            b:SetLook(b.title, on and ON or OFF, on and ON_INK or OFF_INK)
            b.Border:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
            b.Icon:SetDesaturated(not on)
            b.Icon:SetAlpha(on and 1 or 0.6)
        end
    end
end

-- user: true si la ha pulsado el jugador
function Tabs:Select(key, user)
    if K.db then K.db.auctionTab = key end
    self:Paint()
    for _, tab in ipairs(self.list) do tab.onChange(self:Selected() == tab.key, user) end
end

-- Pone las pestañas encima del panel, por fuera, como las de una carpeta. anchor: el marco de cuya
-- esquina salen, si no es el panel. Miden lo mismo en todos para que no se muevan al cambiar.
local TAB_W, TAB_H, GAP = 164, 32, 4
function Tabs:Attach(panel, anchor)
    if #self.list < 2 then return end
    local bar = {}
    for i, tab in ipairs(self.list) do
        local b = S.FlatButton(panel, TAB_W, TAB_H)
        b:SetPoint("BOTTOMLEFT", anchor or panel, "TOPLEFT", 6 + (i - 1) * (TAB_W + GAP), -3)
        b.key, b.title = tab.key, tab.title
        b.Icon = b:CreateTexture(nil, "ARTWORK")
        b.Icon:SetSize(20, 20)
        b.Icon:SetPoint("LEFT", 9, 0)
        b.Icon:SetTexture(tab.icon)
        b.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.Label:ClearAllPoints()
        b.Label:SetPoint("LEFT", b.Icon, "RIGHT", 8, 0)
        b:SetScript("OnClick", function() Tabs:Select(tab.key, true) end)
        bar[i] = b
    end
    panel:SetClampRectInsets(0, 0, TAB_H, 0) -- que no se salgan por arriba de la pantalla
    self.bars[#self.bars + 1] = bar
    self:Paint()
end
