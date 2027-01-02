-- KovSuite Core
-- Punto común para todos los módulos: base de datos guardada,
-- registro de módulos, utilidades y comando /kov.

local ADDON_NAME = ...

KovSuite = KovSuite or {}
local K = KovSuite

K.modules = {}
K.version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
    or (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version"))
    or "dev"

-- Imprime un mensaje con el prefijo de la suite
function K:Print(...)
    print("|cff33ff99KovSuite|r:", ...)
end

-- Registra un módulo. Cada addon KovSuite_X lo llama al cargarse:
--   local M = KovSuite:RegisterModule("AutoRepair", { enabled = true })
-- defaults: valores por defecto de su configuración.
function K:RegisterModule(name, defaults)
    local module = { name = name, defaults = defaults or {} }
    self.modules[name] = module
    -- Si la base de datos ya está lista, inicializa el módulo al momento
    if self.db then
        self:InitModuleDB(module)
    end
    return module
end

-- Copia los valores por defecto que falten en la tabla guardada
local function applyDefaults(target, defaults)
    for key, value in pairs(defaults) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then target[key] = {} end
            applyDefaults(target[key], value)
        elseif target[key] == nil then
            target[key] = value
        end
    end
end

function K:InitModuleDB(module)
    self.db.modules[module.name] = self.db.modules[module.name] or {}
    module.db = self.db.modules[module.name]
    applyDefaults(module.db, module.defaults)
    if module.OnInitialize then module:OnInitialize() end
end

-- Carga de la base de datos guardada
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
    if name ~= ADDON_NAME then return end
    K.isNew = KovSuiteDB == nil -- recién instalado
    KovSuiteDB = KovSuiteDB or {}
    KovSuiteDB.modules = KovSuiteDB.modules or {}
    K.db = KovSuiteDB
    for _, module in pairs(K.modules) do
        K:InitModuleDB(module)
    end
    self:UnregisterEvent("ADDON_LOADED")
end)

-- Comando /kov
SLASH_KOVSUITE1 = "/kov"
SlashCmdList.KOVSUITE = function(msg)
    msg = (msg or ""):lower()
    if msg == "" or msg == "help" then
        K:Print("versión " .. tostring(K.version))
        K:Print("Módulos cargados:")
        for name, module in pairs(K.modules) do
            local state = (module.db and module.db.enabled == false) and "|cffff3333desactivado|r" or "|cff33ff33activo|r"
            print("  - " .. name .. ": " .. state)
        end
        print("  /kov novedades - cambios de esta versión")
        print("  /kov addons - addons que faltan y qué queda desactivado")
        K:PrintMissing()
    elseif msg == "novedades" then
        K:ShowNews()
    elseif msg == "addons" then
        K:ShowMissing()
    end
end
