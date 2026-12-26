# Changelog

## [Sin publicar]
- KovSuite_QuestChain: la pantalla de cada mazmorra enseña todas las misiones suyas que llevas en el diario, también las listas para entregar, que antes solo se contaban en «Fuera», y las que no constan en los datos.
- KovSuite_QuestChain: «Limpiar diario», en la pestaña Mazmorras y con `/kqc limpiar`. Abandona de una vez las misiones que no son de mazmorra ni de banda. Se quedan también las de cualquier cadena que lleve a una de ellas, las listas para entregar y las que no constan en los datos. Enseña la lista antes, permite salvar misiones, pide confirmación y después recuerda lo borrado y quién lo da.
- KovSuite_Core: avisa al entrar si falta un addon externo que necesita algún módulo (QuestieDB para QuestChain, GearSetImprover para AuctionGSI): siempre en el chat y, la primera vez, con una ventana. `/kov` también lo dice.
- KovSuite_QuestChain: en la ficha de una misión, un clic en quién la da o en dónde se entrega lo marca en el mapa.
- KovSuite_QuestChain: si tienes Zygor, las marcas se ponen como destino suyo y calcula la ruta, igual que con Shift+clic en el mapa.
- KovSuite_AuctionGSI: las columnas GSI y Ratio y el panel de la casa de subastas estrenan el estilo común de la suite, con cabecera ilustrada y el panel a la misma altura que las columnas.
- KovSuite_AuctionGSI: campo «Oro máximo». Los botones «Arma» y «Armadura» dejan solo los objetos que cuestan eso o menos; vacío o 0, sin límite.
- KovSuite_AuctionGSI: comprar desde el panel. Al hacer clic en la fila de un objeto, sobre su GSI o su Ratio, se consulta su subasta más barata en ese momento y el botón «Comprar» dice la cantidad exacta que se va a pagar.
- KovSuite_EquipSets: la ventana del banco estrena el estilo de Mazmorras, con cabecera ilustrada y una tarjeta por conjunto. Una barra enseña con un cuadro por pieza cuántas están en el banco, en las bolsas o puestas, y una etiqueta dice si el conjunto está listo, repartido o si faltan huecos para sacarlo.
- KovSuite_EquipSets: recuerda entre sesiones, para cada personaje, las piezas de cada conjunto y cuál llevas puesto. La ventana del banco dice cuál es y, si dos comparten las mismas piezas, elige el último que te pusiste.
- KovSuite_QuestGold: `/kqg` abre ahora una ventana con el dinero total de tu diario, lo que puedes cobrar ya y una tarjeta por misión, con filtros. Al hacer clic en una, se abre en el diario. Tiene botón en el minimapa (`/kqg minimapa` lo oculta). Con QuestChain y QuestieDB dice también dónde se entrega cada una. `/kqg detalle` sigue escribiéndolo en el chat.
- KovSuite_Core: estilo visual común para las ventanas de la suite (`Style.lua`).
- KovSuite_QuestChain: pestaña Mazmorras, con una tarjeta ilustrada por mazmorra o banda que dice si puedes entrar o cuántas misiones te faltan. Al abrir una, sus misiones aparecen como un camino en tres columnas (lo que falta por coger o completar fuera; las que ya llevas aceptadas; las de dentro) y debajo la ruta por zonas, que se marca en el mapa con un clic. El tamaño de la ventana se ajusta con los botones - y + o con `/kqc escala`. Separa las misiones según la entrada: las que hay que llevar aceptadas, las cadenas que hay que completar fuera antes, las de dentro, las que no necesitan entrar y aquellas de las que no hay datos suficientes. Si estás dentro de una, se elige sola. `/kqc mazmorra <nombre>` la abre directamente, y también su propio botón en el minimapa (`/kqc minimapa mazmorras` lo oculta).
- Nuevo módulo KovSuite_QuestChain: `/kqc` abre una ventana con las misiones del mapa y un buscador en todo el juego. Al elegir una misión dice si puedes cogerla, qué te falta, la cadena de misiones previas paso a paso, quién (o qué objeto) la da y dónde se entrega, y marca en el mapa el siguiente paso. También se abre con un botón en el minimapa, que se puede arrastrar u ocultar con `/kqc minimapa`. Requiere QuestieDB, de donde lee los datos.
- KovSuite_AuctionGSI: si dos conjuntos comparten las mismas piezas (p. ej. Protección defensa y amenaza), se compara con el último que te has puesto o con el del modo activo en GSI, y no siempre con el primero de la lista.

## [0.2.2]
- KovSuite_AuctionGSI: botón de información en la esquina de la ventana de cálculo GSI. Al pasar el ratón explica para qué sirve cada botón, las columnas GSI y Ratio, cómo ordenar y por qué hay objetos iluminados.
- KovSuite_AuctionGSI: marca con una estrella y fondo dorado el objeto que más mejora GSI de cada ranura (peto, brazales, anillo, escudo, arma de una mano…) entre los resultados cargados. Al pasar el ratón dice de qué ranura es el mejor.
- KovSuite_AuctionGSI: fondo de color sólido en la franja GSI/Ratio y en la ventana de cálculo; la textura anterior dejaba ver lo que había detrás.

## [0.2.1]
- KovSuite_AuctionGSI: botones "Mejor arma" y "Mejor armadura" en la ventana de cálculo GSI. Buscan lo que puedes llevar con nivel requerido entre el tuyo y 5 menos, lo comparan y lo ordenan por GSI, con el mejor arriba. `/kag rango <n>` cambia cuántos niveles por debajo se incluyen.
- KovSuite_AuctionGSI: ventana de cálculo GSI reorganizada y fondos casi opacos en la ventana y en la franja GSI/Ratio, para que no se transparente lo que hay detrás.
- KovSuite_AuctionGSI: corrige el error "ADDON_ACTION_FORBIDDEN" al usar objetos de las bolsas (p. ej. la piedra de hogar) después de visitar la casa de subastas. Las columnas GSI y Ratio ya no se meten en la tabla de Blizzard, que quedaba contaminada (taint): ahora van en una franja propia a la derecha de los resultados, con sus cabeceras para ordenar.

## [0.2.0]
- Nuevo módulo KovSuite_QuestGold: `/kqg` muestra en el chat el dinero que darían todas las misiones del diario, cuánto dan las misiones completadas y cuánto las pendientes y, si alguna lo pide, cuánto hay que pagar. `/kqg detalle` lo desglosa por misión.

## [0.1.0]
- Estructura inicial de la suite y módulo KovSuite_Core.
- Nuevo módulo KovSuite_QuestHighlight (antes KovQuestItems 2.3 / KovQuestHighlight 2.4). Conserva la configuración en KovQuestItemsDB.
- Nuevo módulo KovSuite_QuestPlates: icono de misión en las placas de nombre (implementación propia).
- Nuevo módulo KovSuite_AuctionGSI (antes GSI Auction Column 0.4). Corrige que la opción de porcentaje no se guardaba entre sesiones. Ventana de progreso del cálculo GSI a la derecha de la casa de subastas, con el conjunto con el que compara GSI y un contador "hechos/total". Carga todos los resultados de la búsqueda sin hacer scroll (`/kag cargar` para desactivarlo). Recuerda la última ordenación por GSI o Ratio entre búsquedas y sesiones.
- Nuevo módulo KovSuite_EquipSets: icono del conjunto del gestor de equipo en las piezas que pertenecen a uno.
- KovSuite_EquipSets: ahora marca también las piezas guardadas en el banco por pestañas (respaldo por ID de objeto).
- KovSuite_AuctionGSI: deja de gastar CPU con la casa de subastas cerrada (antes recalculaba todos los resultados de la última búsqueda al cambiar de equipo o al limpiar GSI su caché).
- KovSuite_EquipSets: ventana junto al banco para trasladar cada conjunto del gestor de equipo del banco a las bolsas ("Sacar") o al revés ("Guardar"). Antes de mover nada cuenta los huecos libres del destino y, si no caben todas las piezas, avisa y no mueve ninguna. Las piezas equipadas no se tocan. La ventana se puede arrastrar (`/kes recolocar` la devuelve junto al banco) y se desactiva con `/kes traslado`.
- KovSuite_AuctionGSI: solo calcula al pulsar el nuevo botón "Comparar" de la ventana de la derecha, y únicamente para la búsqueda actual. Cada búsqueda nueva, también las que lanza Auctionator al escanear, lo vuelve a apagar. La carga de todos los resultados sin scroll (`/kag cargar`) solo se hace al comparar.
- KovSuite_QuestPlates: el icono va a la derecha de la barra de vida y muestra el progreso del objetivo ("4/6"). Espada si hay que matar la unidad, saco si hay que conseguir un objeto, y el icono de misión para el resto de objetivos.
- KovSuite_QuestPlates: panel de configuración (`/kqp config` o Opciones → AddOns) con una placa de ejemplo. La marca se coloca arrastrándola: se pega a los lados de la barra, o queda libre si mantienes Mayús. Tiene deslizadores de tamaño y de desplazamiento X/Y, y las placas reales se actualizan en directo.
- KovSuite_QuestPlates: si una unidad cuenta para varios objetivos (matarla y saquear algo que suelta), se muestran todos en fila (⚔ 2/8, saco 5/25). Reconoce los títulos de misión del tooltip aunque lleven delante el nivel ("[40]") o un icono.
- KovSuite_QuestPlates: menos marcas falsas. Cada línea de progreso del tooltip se compara solo con los objetivos de su misión, el progreso de los compañeros de grupo ya no se toma como tuyo, y el nombre de la unidad tiene que aparecer como palabra completa en el objetivo ("Rata" ya no coincide con "Piratas").
- KovSuite_QuestPlates: la vista previa del panel usa el tamaño y la escala de tus placas reales. La marca se puede alejar hasta 150 px (antes 60), con aviso al llegar al límite. El texto del progreso crece con el icono, el "?" de misión completa ya no sale gris, "Restablecer posición" no cambia el tamaño y los comandos `/kqp` actualizan el panel si está abierto.
