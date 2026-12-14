# ADR-023 — Recetas, subrecetas y producción

- ID: ADR-023
- Fecha: 2026-12-11
- Estado: **approved (provisional)** para el corte RD-11.01: el propietario aprobó el plan y las seis decisiones de abajo el 2026-12-11 («Si hazlo el RD-11.01», respuesta a la pregunta de aprobarlas). Las decisiones se concretan corte a corte; la aprobación definitiva está pendiente (D3 del paquete de decisiones: se mantiene provisional hasta la validación operativa; el propietario no la modificó).
- Aprobador: propietario (provisional, 2026-12-11; decisión 8, 2026-12-14)
- Relacionados: MS FR-12, FR-13, FR-16, FR-18, AT-12, AT-13, AT-16, AT-18, AT-X08; BRD-002, BRD-020, BRD-021, BRD-055, BRD-058, BRD-064; FE-023, FE-024; SECX-019; Roadmap fase 11 (RD-11.01 a RD-11.04); ADR-022
- Implementación del corte 1: [phase-11-recipes.md](../progress/phase-11-recipes.md).

## Contexto
La fase 06 dejó recetas directas (una variante, una versión publicada, componentes sencillos) que solo se sembraban con SQL. No hay comandos para crearlas ni publicarlas, ni subrecetas, ni producción. La fase 10 dejó inventario, libro y valoración listos.

## Decisiones
1. **Permisos.** `recipes.read` y `recipes.manage` (nuevos) y `recipes.publish` (existente desde la fase 04). Redactar y publicar son permisos distintos: un cajero no publica (BRD-002). Para producción se añadirán `production.run` y `production.approve`, y quien aprueba es otra persona que quien ejecuta (corte 3).
2. **Costo.** En esta fase solo insumos y empaques. Mano de obra y costos indirectos (FE-024) quedan fuera hasta aprobar una política de costos; no se inventan valores. Corte 2.
3. **Mermas de producción.** La merma normal integra el costo del lote; la anormal se reconoce como pérdida aparte. La clasificación contable completa es de la fase 13. Corte 3.
4. **Alcance de una receta.** Por empresa, como ya estaban; la sucursal solo decide almacén y fuente de consumo.
5. **Sin asientos contables** (producción en proceso, cuenta 1141): son de la fase 13.
6. **Recetas de la fase 06.** Se conservan sin cambios. El esquema solo se amplía (expand): destino por artículo terminado, unidad de rendimiento, instrucciones, versión de fila y subrecetas.

## Decisiones técnicas del corte 1 (a revisar al aprobar el ADR)
- **Subreceta fijada a una versión publicada** (como en el diseño de base de datos). Una subreceta no cambia por debajo de una receta ya publicada; para usar una versión nueva se publica una revisión nueva de la receta que la usa. Así AT-X08 se cumple por construcción y los ciclos se detectan sobre grafos fijos.
- **Ciclos a nivel de receta, no de versión.** Una versión no puede alcanzar, directa o indirectamente, ninguna versión de su propia receta. Es más estricto que lo necesario y evita recetas sin sentido (la revisión 2 usando la revisión 1 de sí misma). Lo exige un trigger en la base de datos y se revalida al publicar.
- **Modo por línea:** *almacenada* (se produce antes y se consume el artículo terminado de la subreceta; requiere que esa receta tenga artículo de salida) o *virtual* (se expande a sus componentes). Una línea es de un solo modo (BRD-021). La integración con el consumo del POS/KDS y la no duplicación llegan en el corte 3.
- **Un borrador por receta** (índice único parcial). Una receta publicada nunca se edita: se crea una revisión nueva que copia la última publicada, incluidos los ajustes por modificador.
- **Unidades:** cada línea debe ser de la misma dimensión que el artículo (o que el artículo terminado / rendimiento de la subreceta). Se conserva la unidad capturada; la conversión a la unidad base se hace al consumir o costear.
- **Pérdida técnica por ingrediente** (rendimiento del ingrediente, FE-023): el corte 2 la guarda por línea (`ingredient_yield`, mayor que 0 y hasta 1, por omisión 1). La cantidad de la receta es la **neta**; la bruta es neta / rendimiento y se aplica **una sola vez**, en el costo. El POS y el KDS siguen descontando la cantidad de la línea sin rendimiento hasta el corte 3: inconsistencia conocida y documentada, no se oculta.
- **Sin eventos en el outbox** en este corte; la auditoría sí se registra. Los eventos de receta se evaluarán con producción.

## Alternativas
**Subreceta apuntando a la receta (última versión publicada)** en lugar de a una versión: se actualizaría sola, pero cambiaría silenciosamente recetas ya publicadas y rompería AT-X08. Descartada.
**Detectar ciclos solo al publicar:** permitiría guardar borradores imposibles. Se valida al escribir y al publicar.
**Líneas de subreceta dentro de `recipe_lines`:** obligaba a cambiar la clave primaria usada por los ajustes de modificador de la fase 06. Se usó una tabla aparte.

## Consecuencias
Recetas versionadas e inmutables con subrecetas seguras. El POS y el KDS no usan subrecetas todavía (siguen con recetas directas); hay que decidir en el corte 3 cómo se descuenta una subreceta almacenada o virtual sin duplicar.

## Riesgos
- Un cambio de una subreceta exige republicar las recetas que la usan (explícito, no automático).
- Los ciclos entre versiones de la misma receta se rechazan aunque no serían infinitos.
- No hay interfaz de recetas todavía.

## Corte 2 (RD-11.02): costo teórico
- Solo lectura: `GET /api/v1/inventory/recipes/versions/{id}/cost` (borrador o publicada). Requiere un permiso de recetas y lectura de existencias (`stock.read` o `warehouses.manage`, como las lecturas de valoración).
- Costo unitario = valor / cantidad con costo, sumado sobre los saldos valorados de la sucursal. Un costo desconocido **no es cero**: la línea queda sin costo, `complete=false` y `costPerYield=null`.
- Subreceta `stored`: usa el costo del artículo producido si existe en inventario; si no, el costo teórico de la receta proporcional (`source: recipe`). `virtual`: siempre el costo de la receta proporcional al rendimiento.
- Solo insumos y empaques (decisión 2; mano de obra e indirectos pendientes, FE-024). Es el costo **actual**, no una foto histórica: las fotos llegarán con el consumo (corte 3).
- Sin asientos contables (fase 13).

## Corte 3 (RD-11.03): órdenes de producción
- `POST /api/v1/inventory/production` (`api.produce`): una transacción que consume los insumos en orden FEFO, da entrada al artículo terminado con el costo real y guarda una orden inmutable con su foto de costo (`production_orders`, `production_order_lines`). Todo o nada; idempotente por operación.
- **Sin doble descuento:** una subreceta `stored` sale del stock de su artículo terminado (no de sus insumos); una `virtual` se expande en sus propios insumos en proporción a su rendimiento. El rendimiento por ingrediente se aplica una vez.
- **Costo:** costo unitario = costo total de los insumos / salida real. La merma normal (salida real menor que la planeada) queda dentro del costo unitario; la anormal se tratará con mermas (corte 4 / fase 13). Un insumo sin costo conocido deja la orden incompleta (`costComplete=false`, sin costo) y el terminado entra sin costo: no se inventa un costo.
- **Decisión 7 (aprobada de forma provisional el 2026-12-11 por el propietario: «Acepto todo bien»):** producir usa el permiso `stock.move` existente en lugar de uno nuevo; la receta debe estar publicada. Si el propietario prefiere un permiso propio (`production.run`), es un cambio aditivo.
- Movimientos nuevos del libro: `production_out` y `production_in` con origen `production` y `source_id` = orden.
- **Límites:** no hay anulación (una corrección sería una orden compensatoria futura); el POS y el KDS siguen consumiendo solo las líneas directas de las recetas de la fase 06, sin subrecetas ni rendimiento (corte 4); sin asientos contables (fase 13); el costo de salida del valor se redondea por línea a 8 decimales, por lo que el valor de existencias puede diferir del total de la orden por una fracción de 10⁻⁸ × cantidad.
- **Defecto corregido de paso:** los esquemas de salida de costos aceptaban 6 decimales aunque el libro y la valoración guardan 8 (`numeric(28,8)`); un promedio como 6.66666667 habría fallado en la API. Ahora los importes de costo aceptan hasta 8 decimales.

## Corte 4 (RD-11.04): el POS reserva lo que la receta realmente necesita
- La reserva de un producto preparado (`prepared_pos_demands`) ahora aplica el **rendimiento por ingrediente** (bruta = neta / rendimiento, redondeada **hacia arriba** a 6 decimales para no reservar de menos) y expande las **subrecetas**: la almacenada sale del stock de su artículo terminado (producido antes con una orden); la virtual se expande en sus propios insumos en proporción. Nada se cuenta dos veces.
- El KDS consume las reservas de la línea del pedido, así que sigue sin cambios y el costo del consumo sale de la valoración (la masa a su costo real).
- **Decisión 8 (approved, provisional, 2026-12-14; el propietario respondió «Apruebo D1, D2 y D4, D5 diferido» al paquete D2):** un modificador que fija su propia cantidad reemplaza la línea **y su rendimiento** (la cantidad indicada ya es la que se usa); si solo cambia el artículo, conserva el rendimiento de la línea.
- Vender un producto con subreceta almacenada exige stock del terminado en el almacén de origen del producto; si no hay, la confirmación se rechaza completa (`order_confirm_insufficient_stock`) sin reservas parciales.
- **Límites:** no se vincularon las mermas (la merma anormal necesita una decisión contable de la fase 13); las líneas directas del POS siguen exigiendo la unidad base del artículo; sin pantalla de recetas ni de producción; sin eventos en el outbox para recetas.
