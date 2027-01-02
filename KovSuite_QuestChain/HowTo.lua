-- KovSuite - Quest Chain: cómo se hace
-- Pasos de las misiones de mazmorra que no se entienden con lo que dice el diario: objetos que hay que usar,
-- sitios que no constan, cosas que se combinan… Textos propios, contrastados con QuestieDB y con guías.
--   {i:ID}, {n:ID} y {o:ID}: nombre del objeto, del personaje o del objeto del mapa, en el idioma del juego.
--   has, count: el paso está hecho si llevas ese objeto (y tantos).
--   go: a dónde va la flecha mientras falte ese paso: { zona (área de QuestieDB), { { x, y }, … } }.
--       Solo cuenta si los pasos anteriores están hechos.
--   turnin = true: la misión no tiene objetivos; los pasos salen al entregarla.

local _, ns = ...

local SHENDRALAS = 16651
local GEMS = "Lee {i:7668}: dice dónde está cada gema."
local VIAL = {
    { "Llena {i:17693} en el estanque del cristal naranja, fuera, junto a la entrada naranja de Maraudon.", has = 17696 },
    "Dentro, usa {i:17696} sobre cada {o:178908}.",
    "De cada planta sale {n:13696}: mátalos hasta curar 8 plantas.",
}
local SCOUTS = {
    "Mata a {n:256799}: suelta {i:265821}.",
    "Con la llave, abre una jaula y libera al explorador.",
    "Repite hasta liberar a 5.",
}
local MOTE = {
    "Con {i:277507} en las bolsas, entra por las alcantarillas, junto al lago Lordamere.",
    "Dentro, mata a {n:246020}: suelta {i:251961}.",
}
local DARKREAVER = {
    "En Scholomance, baja al sótano del Gran Osario y usa {i:18746} en el centro.",
    "Salen varias oleadas de espíritus: acaba con todas.",
    "Después aparece {n:14516}: mátalo.",
}

local STEPS = {
    -- Maraudon, Shen'dralas y Zahúrda Rajacieno
    [96010] = {
        "Coge {i:255656} del suelo en la aldea Magram (68, 79).",
        "Coge {i:255657} del suelo en la aldea Gelkis (36, 86).",
        "Los dos están vigilados por centauros.",
    },
    [96018] = {
        { "Coge {i:255662} en el templo, en la planta de arriba (46, 78). Los guardias son neutrales: no los ataques.",
          has = 255662, go = { SHENDRALAS, { { 46.03, 78.06 } } } },
        { "Con él en las bolsas, pasa por las chispas azules de {n:264149}: te dan {i:255667}. Hacen falta 4 para cada pilón.",
          has = 255667, count = 4, go = { SHENDRALAS, { { 46.3, 42.9 }, { 51.3, 34.8 } } } },
        "Junto a un pilón, usa {i:271882}. Gasta los 4 cristales.",
        "Consigue otros 4 y repara el otro pilón.",
    },
    [93341] = { "Ve a los jardines y examina el pedestal (70, 80)." },
    [93404] = {
        "Dentro de Maraudon, ve a las aguas donde nada {n:13596}, en la parte de abajo.",
        "Busca {o:612179} y recoge {i:258296}.",
    },
    [93604] = {
        "No hace falta entrar en la mazmorra: el caldero está fuera, subiendo por la derecha antes del portal.",
        "Usa {o:614524}: aparece {n:255669}, que es de élite.",
        "Mátalo y coge {i:260237}. La sangre de Horado Rajacieno no vale.",
    },
    [7041] = VIAL, [7029] = VIAL,
    [7067] = {
        { "Fuera, mata a {n:13718} y coge {i:17757}.", has = 17757 },
        "Usa el amuleto sobre los espíritus de los kanes para poder atacarlos: {n:12240}, {n:12239} y {n:12241}, fuera; {n:12242} y {n:12243}, dentro.",
        "Cada uno suelta una gema. Con las cinco, usa el amuleto para formar {i:17758}.",
    },
    [7046] = {
        "Derrota a {n:12225} y habla con él cuando vuelva a ser amistoso.",
        "Síguelo y, cuando empiece el ritual, usa {o:178965}.",
        "Espera a que termine y vuelve a hablar con él.",
    },
    [3525] = {
        "Habla con {n:8516} y acompáñalo hasta el ídolo.",
        "Protégelo de las oleadas mientras hace el ritual: dura unos minutos.",
    },
    [1221] = {
        { "En Trinquete, coge del suelo {i:5880}, {i:6684} y {i:5897} (62, 38).", has = 5880 },
        "Dentro de Horado Rajacieno, usa {i:5880}: aparece una ardilla.",
        "Usa {i:6684} sobre ella y síguela: desentierra los tubérculos.",
    },
    -- Gnomeregan
    [2926] = { "Usa {i:9283} sobre {n:6213} o {n:6329} para llenarlo." },
    [2962] = {
        "Usa {i:9364} sobre {n:6218}, {n:6219} o {n:6220}.",
        "Lo que recoges dura poco: déjalo para el final y ve directo a entregarlo.",
    },
    [2930] = {
        { "Consigue {i:9279}: la sueltan los troggs de Gnomeregan.", has = 9279 },
        { "Métela en {o:142345}: te da {i:9280}.", has = 9280 },
        { "Mete esa en {o:142475}: te da {i:9282}.", has = 9282 },
        { "Mete esa en {o:142476}: te da {i:9281}.", has = 9281 },
        "Mete esa en {o:142696}: te da {i:9316}.",
    },
    -- Uldaman
    [2201] = {
        GEMS,
        { "{i:7669}: en {o:113757}, en la zona de los Forjatiniebla.", has = 7669 },
        { "{i:7671}: en {o:125477}, en la zona de los troggs, cerca de unos enanos.", has = 7671 },
        { "{i:7670}: la lleva {n:4854}.", has = 7670 },
    },
    [2339] = {
        GEMS,
        { "{i:7669}: en {o:113757}, en la zona de los Forjatiniebla.", has = 7669 },
        { "{i:7671}: en {o:125477}, en la zona de los troggs, cerca de unos enanos.", has = 7671 },
        { "{i:7670}: la lleva {n:4854}.", has = 7670 },
        { "{i:7672}: la lleva {n:2748}, el último jefe.", has = 7672 },
    },
    [2240] = {
        { "Coge {i:7740} en el cofre de Baelog, donde están los tres enanos.", has = 7740 },
        { "Mata a {n:6910} y coge {i:7741}.", has = 7741 },
        { "Junta las dos piezas: forman {i:7733}.", has = 7733 },
        "Úsalo en la sala de los mapas, junto a la maqueta: se abre la cámara oculta. Entra en ella.",
    },
    -- Cavernas de Brazanegra y Cuevas de los Lamentos
    [6921] = { "Busca {o:177964} bajo el agua y coge {i:16762}. Al cogerlo sale un elemental: prepárate." },
    [877] = { "Usa {o:3737}, en el fondo del oasis (56, 43), con {i:5068} en las bolsas." },
    -- Zul'Farrak
    [2770] = {
        { "Consigue {i:9241}: lo lleva {n:7996}, en Jintha'Alor (Tierras del Interior).", has = 9241 },
        { "Llévalo al altar que hay en lo alto de Jintha'Alor para convertirlo en {i:9240}.", has = 9240 },
        "En Zul'Farrak, toca {o:141832}, junto a la piscina: aparece {n:7273}.",
    },
    [2768] = {
        "Abre las jaulas de lo alto de la escalinata y ayuda a {n:7604} a resistir las oleadas.",
        "Cuando acaben, habla con él: se vuelve contra ti. Mátalo y coge {i:8548}.",
    },
    -- El Templo de Atal'Hakkar
    [3447] = { "Activa las seis estatuas del círculo en este orden: sur, norte, suroeste, sureste, noroeste y noreste.", turnin = true },
    [3520] = {
        "Mata a un chirriador del valle ({n:5307}) y usa {i:10699} sobre su cuerpo.",
        "Aparece su espíritu: habla con él. Repite hasta tener 3.",
    },
    [3528] = {
        "Usa {i:10465} en el centro del Santuario del Dios Caído: empieza el combate.",
        "Los enemigos sueltan {i:10460}: úsala para apagar las cuatro llamas de alrededor.",
        { "Al apagarlas aparece {n:8443}: mátalo y coge {i:10663}.", has = 10663 },
        "Usa {i:10663} para llenar el huevo.",
    },
    [8924] = {
        "Coloca {i:21946} cerca de los fantasmas y mátalos a su lado. Lejos del destilador no cuenta.",
        "Son tres zonas: Silithus, Cuna del Invierno y Tierras de la Peste del Este.",
    },
    -- Profundidades de Roca Negra
    [3463] = { "Equípate {i:10515} y usa el brasero que hay dentro de cada una de las cuatro torres." },
    [4024] = { "Mata a {n:9016} y usa {i:11231} sobre su cuerpo: así recoges {i:11230}." },
    [4123] = {
        "Los guardias de la mazmorra sueltan {i:11078}: hacen falta 12.",
        "Abre con ellas los 12 cofres de la Cámara Negra.",
        "Sale {n:9476} con sus guardianes: véncelos y se abre la cámara con {i:11309}.",
    },
    [4201] = {
        { "Llena {i:11412} en el cráter Golakka, en Un'Goro (32, 50).", has = 11413 },
        "Junta 4 {i:8846} y 10 {i:11405}.",
    },
    -- Cumbre de Roca Negra
    [4726] = {
        "Usa {i:12284} sobre las crías de dragón mientras siguen vivas y mátalas.",
        "Dejan {i:12283} en el suelo: recógela.",
    },
    [4729] = { "Busca un cachorro de huargo ({n:10221}) y usa {i:12262} sobre él, sin matarlo." },
    [4734] = { "En El Grajero, usa {i:12286} sobre un huevo." },
    [4735] = { "En El Grajero, usa {i:12287} sobre los huevos y recoge 8." },
    [4743] = {
        "Lucha con {n:10321} en el sur de Marjal Revolcafango (56, 88), hasta que le quede muy poca vida.",
        "Coloca {i:12323} delante de él.",
        "Usa {i:12300} para controlarlo y haz que eche su aliento de fuego sobre el sello.",
        "Recoge {i:12324} del suelo.",
    },
    [4867] = {
        { "Coge {i:12533}, dentro de la cumbre.", has = 12533 },
        { "Mata a {n:9196} y coge {i:12534}.", has = 12534 },
        "Clava la cabeza con la pica en el montón de ofrendas de los ogros: llegan oleadas.",
        "Al final sale {n:10584}: suelta {i:12712}.",
    },
    [5127] = {
        { "Mata a {n:10899} y usa {i:12848} sobre su cuerpo: se convierte en {i:12847}.", has = 12847 },
        { "Recoge {i:12806}, en su forja.", has = 12806 },
    },
    -- Scholomance
    [4771] = { "En la Sala de Visión, coloca {i:12368} en el suelo.", "Después mata a {n:10432}." },
    [5382] = { "Mata a {n:11261}.", "Usa {o:176544} y {o:176545}, en la misma zona, para quemarlos." },
    [5384] = { "Sal al porche y pon {i:13523} en el brasero.", "Aparece {n:10506}: mátalo." },
    [5466] = { "Usa {i:13752} sobre {n:10508}: se vuelve humano.", "Mátalo así y coge {i:13626}. Si muere antes de usarlo, no la suelta." },
    [7668] = DARKREAVER, [8258] = DARKREAVER,
    -- Stratholme
    [5214] = { "Busca la tienda de tabaco de {n:11058} y abre la caja de tabaco.", "Aparece su dueño: mátalo y coge {i:13172}." },
    [5251] = { "Mata a {n:10811}.", "Después usa {o:176245}, en la misma sala, para quemarlo." },
    [5282] = {
        "Usa {i:13289} sobre los ciudadanos fantasma de Stratholme: sale su alma.",
        "Vuelve a usarlo sobre el alma para liberarla. Repite hasta 15.",
    },
    [6022] = {
        "Consigue 7 {i:15447}. Se estropea a los 10 minutos: no pares hasta tener las 7.",
        "Usa {i:15454} para convertirla en {i:15448}.",
    },
    [5781] = { "Registra la tumba falsa, {o:177240} (24, 74).", "Aparece {n:11886}: mátalo y coge {i:14613}." },
    -- Las Minas de la Muerte
    [92742] = {
        "Usa {i:254545} junto al pozo de la Finca de Jansen (57, 19).",
        "Haz lo mismo en el pozo de la Granja de Molsen (46, 38).",
    },
    [92753] = {
        "Dentro, ve a la fundición de los goblins: la sala redonda de {n:1763}.",
        "Junto a la forja del suelo, usa {i:254553}.",
        "Termina la mazmorra y sal por el otro lado: allí se entrega. No uses la piedra de hogar.",
    },
    -- Ciudad de Dalaran y Ruinas de Lordaeron
    [92434] = {
        "Con {i:279469}, ve por la orilla del lago Lordamere hasta la entrada de las alcantarillas (69, 45, en el Bosque de Argénteos).",
        "Allí habla con {n:269127}.",
    },
    [92458] = MOTE, [96984] = MOTE,
    [97291] = {
        { "Compra {i:281246} a {n:4554} (65, 50), en el Barrio del Comercio.", has = 281246 },
        { "Recoge {i:281300} del suelo, cerca del instructor de herboristería (54, 49).", has = 281300 },
        { "Compra {i:8923} al vendedor de venenos, en el Barrio de los Pícaros.", has = 8923 },
    },
    [97292] = { "En Entrañas, ve junto al cuerpo de Othmar (46, 62) y usa {o:672628} con {i:281327} en las bolsas." },
    -- Prisión de Alcaz
    [95198] = {
        "Usa {i:269000} para disfrazarte y sube a la torre de los magos de Theramore (66, 49).",
        "Releva al guardia y escucha. No te acerques a Jaina: descubre el disfraz.",
        "Si pierdes el disfraz, vuelve a por otro.",
    },
    [96337] = { "Sigue {i:274077}: el tesoro está en Páramos de Poniente (43, 68), bajo {o:653847}." },
    -- Bastión Krol'dok
    [94748] = SCOUTS, [94888] = SCOUTS,
    [94907] = {
        "En la zona del Crepúsculo (27, 48), usa un conducto: aparece {n:258652}.",
        "Usa {i:268646} sobre él para capturarlo.",
    },
    -- Otras
    [86814] = { "En el bastión Legashi, en Azshara (67, 19), planta {i:235518} en {o:507825}.", "Aparece {n:235892}: mátalo." },
    [95925] = {
        "Usa {i:271770} en cinco sitios de la mazmorra: el Pilar de Asimilación, el Cristal Acromático, las Puertas del Oeste, el Vestíbulo del Rebrote y el Vigía de Piedra.",
    },
    [7509] = {
        "En el combate con Onyxia, pon {i:18489} donde vaya a echar su aliento de fuego.",
        { "Recoge {i:18488} del suelo.", has = 18488 },
        "Mata a Onyxia y usa la hoja sobre su cuerpo antes de que se enfríe.",
    },
}

local function Has(step)
    if type(step) ~= "table" or not step.has or not (C_Item and C_Item.GetItemCount) then return false end
    local ok, count = pcall(C_Item.GetItemCount, step.has)
    if not ok or type(count) ~= "number" or (issecretvalue and issecretvalue(count)) then return false end
    return count >= (step.count or 1)
end

-- Los pasos de una misión: { { text, done } }, o nil. Solo se marcan hechos si la llevas.
function ns.HowTo(id)
    local steps = STEPS[id]
    if not steps then return nil end
    local state, list = ns.State(id), {}
    for i, step in ipairs(steps) do
        local text = (type(step) == "table" and step[1] or step):gsub("{(%a):(%d+)}", function(kind, key) return ns.NameOf(kind, tonumber(key)) end)
        list[i] = { text = text, done = state == "active" and Has(step) }
    end
    return list
end

function ns.HowToAtTurnIn(id) return STEPS[id] ~= nil and STEPS[id].turnin == true end

-- El sitio al que hay que ir antes que a los objetivos, o nil: el del primer paso con sitio (go) que falte
local guided = {}
function ns.GuidePlace(id)
    for i, step in ipairs(STEPS[id] or {}) do
        if type(step) == "table" and step.go and not Has(step) then
            local key = id .. ":" .. i
            guided[key] = guided[key] or ns.MakePlace(step.go[1], step.go[2], 100 + i)
            guided[key].name = "Consigue " .. ns.NameOf("i", step.has) .. (step.count and " (" .. step.count .. ")" or "")
            return guided[key]
        end
    end
end

-- Lleva alguna en la que importa lo que hay en las bolsas
function ns.GuideActive()
    for id, steps in pairs(STEPS) do
        for _, step in ipairs(steps) do
            if type(step) == "table" and step.has then
                if ns.State(id) == "active" then return true end
                break
            end
        end
    end
    return false
end
