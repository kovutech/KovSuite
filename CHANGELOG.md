# Changelog

## [Sin publicar]
- Estructura inicial de la suite y módulo KovSuite_Core.
- Nuevo módulo KovSuite_QuestHighlight (antes KovQuestItems 2.3 / KovQuestHighlight 2.4). Conserva la configuración en KovQuestItemsDB.
- Nuevo módulo KovSuite_QuestPlates: icono de misión en las placas de nombre (implementación propia).
- Nuevo módulo KovSuite_AuctionGSI (antes GSI Auction Column 0.4). Corrige que la opción de porcentaje no se guardaba entre sesiones. Ventana de progreso del cálculo GSI a la derecha de la casa de subastas, con el conjunto con el que compara GSI y un contador "hechos/total". Carga todos los resultados de la búsqueda sin hacer scroll (`/kag cargar` para desactivarlo). Recuerda la última ordenación por GSI o Ratio entre búsquedas y sesiones.
- Nuevo módulo KovSuite_EquipSets: icono del conjunto del gestor de equipo en las piezas que pertenecen a uno.
- KovSuite_EquipSets: ahora marca también las piezas guardadas en el banco por pestañas (respaldo por ID de objeto).
- KovSuite_AuctionGSI: deja de gastar CPU con la casa de subastas cerrada (antes recalculaba todos los resultados de la última búsqueda al cambiar de equipo o al limpiar GSI su caché).
