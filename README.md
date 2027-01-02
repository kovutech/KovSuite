# KovSuite

Conjunto de addons de calidad de vida (QoL) para **World of Warcraft: Forever**.

Cada módulo es un addon independiente (`KovSuite_*`) que se puede activar o
desactivar por separado en la lista de addons del juego. Todos dependen de
`KovSuite_Core`.

## Módulos

| Módulo | Descripción |
|---|---|
| KovSuite_Core | Núcleo compartido: configuración guardada, registro de módulos, ventana con las novedades de cada versión (`/kov novedades`), aviso de los addons que faltan (`/kov addons`), comando `/kov` |
| KovSuite_QuestHighlight | Resalta en las bolsas los objetos de misión (pendiente / completo). Comandos `/kqh`, `/kqi`. Compatible con Baganator |
| KovSuite_QuestPlates | Icono de misión con el progreso ("4/6") a la derecha de la placa de las unidades relacionadas con tus misiones: espada si hay que matarlas, saco si hay que conseguir un objeto. Panel de configuración con arrastrar y soltar (`/kqp config`). Botón en el minimapa y comando `/kqp` |
| KovSuite_AuctionGSI | Columnas "GSI" (mejora frente a lo equipado) y "Ratio" (GSI por oro) ordenables en la casa de subastas, calculadas al pulsar "Comparar". Busca lo mejor que puedes llevar, con un oro máximo opcional y solo de los tipos de equipo que elijas, y permite comprar el objeto elegido. **Requiere GearSetImprover.** Botón en el minimapa y comando `/kag` |
| KovSuite_EquipSets | Icono del conjunto del gestor de equipo en la esquina inferior derecha de las piezas que pertenecen a uno (bolsas, banco, Baganator, ventana de personaje y tooltip), y ventana junto al banco para trasladar conjuntos entre banco y bolsas. Botón en el minimapa y comando `/kes` |
| KovSuite_QuestGold | Ventana con el dinero que darían las misiones del diario: total, lo que puedes cobrar ya y una tarjeta por misión (`/kqg detalle` lo escribe en el chat). Botón en el minimapa y comando `/kqg` |
| KovSuite_QuestChain | Lista las misiones de cada mapa, con buscador, y explica qué te falta para coger cada una: cadena previa paso a paso, nivel, reputación o profesión, quién la da y dónde, con marca en el mapa del siguiente paso. Pestaña de mazmorras y bandas que prepara la visita: qué misiones coger antes, dónde y cuáles te faltan (`/kqc mazmorra <nombre>`). «Limpiar diario» abandona las misiones que no son de mazmorra ni llevan a una, con revisión previa (`/kqc limpiar`). Lista flotante con la ruta de una mazmorra paso a paso, en el orden en que menos se tarda, con el transporte que conviene en cada tramo, y una flecha con los metros que faltan (`/kqc flotante` y `/kqc flecha`); se puede ver de tres formas (`/kqc opciones`). Dos botones en el minimapa, misiones y mazmorras (`/kqc minimapa` y `/kqc minimapa mazmorras` los ocultan). **Requiere QuestieDB.** Comando `/kqc` |
| KovSuite_Disenchant | Busca en la subasta equipo que da beneficio al desencantarlo, lo compra con un clic y lleva un registro de lo ganado. TradeSkillMaster y Auctionator, opcionales. `/kgs`, `/kgs registro` y botón en el minimapa. |

## Desarrollo

Enlaza el repositorio con el juego (una sola vez):

```powershell
.\tools\link-addons.ps1
```

Por defecto usa `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns`;
si el juego está en otra ruta, pásala con `-AddOnsPath`.

Después, cualquier cambio en `.lua`/`.xml` se ve en el juego con `/reload`.
Si cambias un `.toc` o añades un módulo, vuelve a ejecutar el script y sal al
menú de personajes y vuelve a entrar.

Depuración: BugSack (`/bugsack`), `/dump <expr>`, `/fstack`, `/etrace`, `/kov`.

### Crear un módulo nuevo

1. Carpeta `KovSuite_Nombre/` con `KovSuite_Nombre.toc` (incluye `## Dependencies: KovSuite_Core`) y su `.lua`.
2. En el `.lua`: `local M = KovSuite:RegisterModule("Nombre", { enabled = true })`.
3. Añadir la carpeta a `move-folders` en `.pkgmeta`.

## Publicar una versión

```bash
git tag v1.0.0
git push --tags
```

La GitHub Action genera el zip y crea la release. Las subidas a CurseForge y
Wago se activan solas cuando existan sus secretos (ver abajo).

## Publicación futura (pendiente)

- **CurseForge:** crear proyecto, añadir `## X-Curse-Project-ID: <id>` al `.toc` de Core y el secreto `CF_API_KEY`.
- **Wago:** `## X-Wago-ID: <id>` y secreto `WAGO_API_TOKEN`.
- **WowUp:** lee de CurseForge/Wago; desde GitHub requiere repo público.
- **Licencia:** por decidir antes de hacerlo público.
