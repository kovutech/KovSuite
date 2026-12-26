-- KovSuite - Desencantar: qué da cada objeto al desencantarlo en WoW Forever.
-- El resultado solo depende de la clase (arma o armadura), la calidad y el nivel de objeto.
local _, ns = ...
if ns.off then return end -- KovGoldSuite sigue activado: ver Start.lua

local ARMOR, WEAPON = 4, 2
local GREEN, BLUE, EPIC = 2, 3, 4

-- Polvos
local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
-- Esencias (inferior / superior)
local L_MAGIC, G_MAGIC, L_ASTRAL, G_ASTRAL = 10938, 10939, 10998, 11082
local L_MYSTIC, G_MYSTIC, L_NETHER, G_NETHER = 11134, 11135, 11174, 11175
local L_ETERNAL, G_ETERNAL = 16202, 16203
-- Fragmentos (pequeño / grande) y cristal
local S_GLIMMER, L_GLIMMER, S_GLOW, L_GLOW = 10978, 11084, 11138, 11139
local S_RADIANT, L_RADIANT, S_BRILLIANT, L_BRILLIANT = 11177, 11178, 14343, 14344
local NEXUS = 20725

ns.MATERIALS = {
    STRANGE, SOUL, VISION, DREAM, ILLUSION,
    L_MAGIC, G_MAGIC, L_ASTRAL, G_ASTRAL, L_MYSTIC, G_MYSTIC, L_NETHER, G_NETHER, L_ETERNAL, G_ETERNAL,
    S_GLIMMER, L_GLIMMER, S_GLOW, L_GLOW, S_RADIANT, L_RADIANT, S_BRILLIANT, L_BRILLIANT, NEXUS,
}

-- Esencias que se convierten (clic derecho): 1 superior = 3 inferiores, en los dos sentidos.
-- Polvos, fragmentos y el Cristal nexo no se convierten.
-- ns.ESSENCE_OF[itemID] = { other = la pareja, greater = true si es la superior }
ns.ESSENCE_OF = {}
-- { superior, inferior, nombre corto }, de menor a mayor nivel
ns.ESSENCE_PAIRS = { { G_MAGIC, L_MAGIC, "Mágica" }, { G_ASTRAL, L_ASTRAL, "Astral" }, { G_MYSTIC, L_MYSTIC, "Mística" },
    { G_NETHER, L_NETHER, "Abisal" }, { G_ETERNAL, L_ETERNAL, "Eterna" } }
for _, pair in ipairs(ns.ESSENCE_PAIRS) do
    ns.ESSENCE_OF[pair[1]] = { other = pair[2], greater = true }
    ns.ESSENCE_OF[pair[2]] = { other = pair[1], greater = false }
end

-- { nivel mínimo, nivel máximo, { material, probabilidad, cantidad mínima, cantidad máxima[, cantidad que se cuenta] }, ... }
ns.BANDS = {
    [ARMOR] = {
        [GREEN] = {
            {  5, 15, { STRANGE,  .80, 1, 2 }, { L_MAGIC,   .20, 1, 2 } },
            { 16, 20, { STRANGE,  .75, 2, 3 }, { G_MAGIC,   .20, 1, 2 }, { S_GLIMMER,   .05, 1, 1 } },
            { 21, 25, { STRANGE,  .75, 4, 6 }, { L_ASTRAL,  .15, 1, 2 }, { S_GLIMMER,   .10, 1, 1 } },
            { 26, 30, { SOUL,     .75, 1, 2 }, { G_ASTRAL,  .20, 1, 2 }, { L_GLIMMER,   .05, 1, 1 } },
            { 31, 35, { SOUL,     .75, 2, 5 }, { L_MYSTIC,  .20, 1, 2 }, { S_GLOW,      .05, 1, 1 } },
            { 36, 40, { VISION,   .75, 1, 2 }, { G_MYSTIC,  .20, 1, 2 }, { L_GLOW,      .05, 1, 1 } },
            { 41, 45, { VISION,   .75, 2, 5 }, { L_NETHER,  .20, 1, 2 }, { S_RADIANT,   .05, 1, 1 } },
            { 46, 50, { DREAM,    .75, 1, 2 }, { G_NETHER,  .20, 1, 2 }, { L_RADIANT,   .05, 1, 1 } },
            { 51, 55, { DREAM,    .75, 2, 5 }, { L_ETERNAL, .20, 1, 2 }, { S_BRILLIANT, .05, 1, 1 } },
            { 56, 60, { ILLUSION, .75, 1, 2 }, { G_ETERNAL, .20, 1, 2 }, { L_BRILLIANT, .05, 1, 1 } },
            { 61, 99, { ILLUSION, .75, 2, 5 }, { G_ETERNAL, .20, 2, 3 }, { L_BRILLIANT, .05, 1, 1 } },
        },
        [BLUE] = {
            {  5, 15, { STRANGE, .80, 2, 3 }, { L_MAGIC, .20, 2, 3 } },
            { 16, 20, { STRANGE, .75, 3, 4 }, { G_MAGIC, .20, 2, 3 }, { S_GLIMMER, .05, 1, 1 } },
        },
        [EPIC] = {},
    },
    [WEAPON] = {
        [GREEN] = {
            {  5, 15, { L_MAGIC,   .80, 1, 2 }, { STRANGE,  .20, 1, 2 } },
            { 16, 20, { G_MAGIC,   .75, 1, 2 }, { STRANGE,  .20, 2, 3 }, { S_GLIMMER,   .05, 1, 1 } },
            { 21, 25, { G_MAGIC,   .75, 1, 2 }, { STRANGE,  .15, 4, 6 }, { S_GLIMMER,   .10, 1, 1 } },
            { 26, 30, { G_MAGIC,   .75, 1, 2 }, { SOUL,     .20, 1, 2 }, { L_GLIMMER,   .05, 1, 1 } },
            { 31, 35, { L_MYSTIC,  .75, 1, 2 }, { SOUL,     .20, 2, 5 }, { S_GLOW,      .05, 1, 1 } },
            { 36, 40, { G_MYSTIC,  .75, 1, 2 }, { VISION,   .20, 1, 2 }, { L_GLOW,      .05, 1, 1 } },
            { 41, 45, { L_NETHER,  .75, 1, 2 }, { VISION,   .20, 2, 5 }, { S_RADIANT,   .05, 1, 1 } },
            { 46, 50, { G_NETHER,  .75, 1, 2 }, { DREAM,    .20, 1, 2 }, { L_RADIANT,   .05, 1, 1 } },
            { 51, 55, { L_ETERNAL, .75, 1, 2 }, { DREAM,    .20, 2, 5 }, { S_BRILLIANT, .05, 1, 1 } },
            { 56, 60, { G_ETERNAL, .75, 1, 2 }, { ILLUSION, .20, 1, 2 }, { L_BRILLIANT, .05, 1, 1 } },
            { 61, 99, { G_ETERNAL, .75, 2, 3 }, { ILLUSION, .20, 2, 5 }, { L_BRILLIANT, .05, 1, 1 } },
        },
        [BLUE] = {
            { 16, 20, { G_MAGIC, .75, 2, 3 }, { STRANGE, .20, 3, 4 }, { S_GLIMMER, .05, 1, 1 } },
        },
        [EPIC] = {},
    },
}

-- A partir de aquí armas y armaduras dan lo mismo
for _, class in ipairs({ ARMOR, WEAPON }) do
    local blue, epic = ns.BANDS[class][BLUE], ns.BANDS[class][EPIC]
    blue[#blue + 1] = { 21, 25, { S_GLIMMER,   1, 1, 1 } }
    blue[#blue + 1] = { 26, 30, { L_GLIMMER,   1, 1, 1 } }
    blue[#blue + 1] = { 31, 35, { S_GLOW,      1, 1, 1 } }
    blue[#blue + 1] = { 36, 40, { L_GLOW,      1, 1, 1 } }
    blue[#blue + 1] = { 41, 45, { S_RADIANT,   1, 1, 1 } }
    blue[#blue + 1] = { 46, 50, { L_RADIANT,   1, 1, 1 } }
    blue[#blue + 1] = { 51, 55, { S_BRILLIANT, 1, 1, 1 } }
    blue[#blue + 1] = { 56, 60, { L_BRILLIANT, .995, 1, 1 }, { NEXUS, .005, 1, 1 } }
    blue[#blue + 1] = { 61, 99, { L_BRILLIANT, .990, 1, 1 }, { NEXUS, .010, 1, 1 } }
    epic[#epic + 1] = { 40, 45, { S_RADIANT,   1, 2, 4 } }
    epic[#epic + 1] = { 46, 50, { L_RADIANT,   1, 2, 4 } }
    epic[#epic + 1] = { 51, 55, { S_BRILLIANT, 1, 2, 4 } }
    epic[#epic + 1] = { 56, 60, { NEXUS,       1, 1, 1 } }
    -- TSM dice 1-2, pero los 6 desencantados reales que conocemos dieron 1: se cuenta 1 (quinto valor)
    epic[#epic + 1] = { 61, 99, { NEXUS,       1, 1, 2, 1 } }
end

-- Equipo comerciable que el juego no deja desencantar: marca 0x8000 de Flags_0 en ItemSparse,
-- versión 1.60.1.71427. Ni TSM ni el tooltip lo dicen. Tras un parche grande conviene revisarlo.
ns.NO_DISENCHANT = {
    [11287] = true,  -- Varita mágica inferior
    [11288] = true,  -- Varita mágica superior
    [11289] = true,  -- Varita mística inferior
    [217287] = true, -- Varita mística superior
    [249144] = true, -- Varita del Vacío Abisal
    [249232] = true, -- Varita eterna inferior
    [249234] = true, -- Varita de Ramaoniria
    [249237] = true, -- Varita eterna superior
    [20406] = true,  -- Manto de fiel del Crepúsculo
    [20407] = true,  -- Toga de fiel del Crepúsculo
    [20408] = true,  -- Capucha de fiel del Crepúsculo
    [44803] = true,  -- Diadema primaveral
    [274027] = true, -- Placeholder
    [289303] = true, -- Rhok'delar, arco largo de los Guardianes ancianos
}

-- Tramo de desencantado de un objeto, o nil si no se puede desencantar
function ns.FindBand(classID, quality, itemLevel)
    local list = ns.BANDS[classID] and ns.BANDS[classID][quality]
    if not (list and itemLevel) then return end
    for _, band in ipairs(list) do
        if itemLevel >= band[1] and itemLevel <= band[2] then return band end
    end
end
