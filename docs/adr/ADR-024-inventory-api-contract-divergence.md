# ADR-024 — Contrato de API de inventario, recetas y producción frente a la API Specification

- ID: ADR-024
- Fecha: 2026-12-12
- Estado: **approved (provisional)** por el propietario el 2026-12-14 («Apruebo D1, D2 y D4, D5 diferido», paquete D4), con la opción A recomendada: actualizar la API Specification a lo implementado, sin alias, para todos los módulos ya implementados (alcance ampliado por el cotejo). **Falta la aprobación del técnico.** La especificación aún no se ha editado y la decisión no certifica conformidad de cuerpos ni permisos.
- Aprobador: propietario (provisional, 2026-12-14); técnico (pendiente)
- Relacionados: API Specification §FR-12, FR-13, FR-16 (recetas, subrecetas, órdenes de producción) y la sección de inventario y almacenes; MS FR-12, FR-13, FR-16; ADR-022; ADR-023; ADR-018 (precedente de ampliación de contrato); [phase-11-closure.md](../progress/phase-11-closure.md) §4.1

## Contexto
La API Specification v1.1 define rutas en la raíz de `/api/v1`: `/recipes`, `/recipes/{id}/versions`, `/recipes/{id}/publish`, `/subrecipes…`, `/production-orders` (con `start`, `complete` y `cancel`) y `/warehouses`. Sus permisos de referencia son `recipes.write`, `subrecipes.read/write`, `production-orders.read/write` y `warehouses.write`, con la nota «mapear a matriz SECX antes de implementar».

Las fases 10 y 11 implementaron, sin registrar la divergencia:

| Especificación | Implementado |
|---|---|
| `/recipes` | `/inventory/recipes` (POST crear, GET listar) |
| `/recipes/{id}/versions` | `/inventory/recipes/{id}/revisions` (nueva revisión) y `/inventory/recipes/versions/{id}` (GET y POST de borrador) |
| `/recipes/{id}/publish` | `/inventory/recipes/versions/{id}/publish`, más `/discard` y `/cost` (no están en la especificación) |
| `/subrecipes…` | no existe: una subreceta es una receta usada por otra con modo `stored` o `virtual` (ADR-023) |
| `/production-orders` con `start/complete/cancel` | `/inventory/production`: un solo comando `produce` que consume y produce de forma atómica; no hay estados ni cancelación |
| `/warehouses` | `/inventory/warehouses` |
| `recipes.write`, `subrecipes.*` | `recipes.read`, `recipes.manage`, `recipes.publish` |
| `production-orders.read/write` | `stock.read` para consultar y `stock.move` para producir (decisión 7 del ADR-023) |

`POST /inventory/recipes` acepta además `outputItemId` (receta de artículo elaborado) junto a `variantId`. Sin esta decisión, un cliente escrito contra la especificación no funciona, y la OpenAPI parcial del repositorio no coincide con el documento que dice gobernarla.

## Decisiones propuestas
1. **Prefijo `/inventory`.** Dejar recetas, producción y almacenes bajo `/api/v1/inventory/…` y modificar la API Specification para reflejarlo, porque son operaciones de inventario que comparten permisos, idempotencia y errores con el resto.
2. **Subrecetas.** No crear `/subrecipes`: una subreceta es una receta con otro papel. La especificación se ajusta para describir el modo `stored | virtual` en las líneas.
3. **Permisos.** Adoptar `recipes.read`, `recipes.manage` y `recipes.publish` (redactar y publicar son acciones distintas, BRD-002) y retirar `recipes.write` y `subrecipes.*` de la especificación. Producir usa `stock.move`.
4. **Producción.** Documentar `produce` como comando atómico. Los estados `start/complete/cancel` y `/production-orders` quedan **diferidos con la brecha de FR-16** (orden planificada, reserva de insumos, aprobación y anulación); no se declaran cumplidos.
5. **Ampliaciones sin equivalente.** Incorporar a la especificación `outputItemId`, `/discard` y `/cost`.
6. **Sin alias.** No añadir rutas duplicadas con los nombres de la especificación mientras no haya clientes externos.
7. **Alcance.** La corrección a la especificación es un cambio de documento que se hace solo tras la aprobación; este ADR no la edita.

## Alternativas
**A. Alinear el código con la especificación** (renombrar rutas y permisos, crear `/subrecipes` y `/production-orders`). Cumple el texto, pero cambia permisos ya sembrados para los roles, rutas usadas por pantallas y pruebas E2E, y obliga a modelar estados de producción que FR-16 aún no tiene definidos. Costo alto sin beneficio para clientes que no existen.
**B. Alias** con los nombres de la especificación apuntando a lo implementado. Un contrato más amplio por mantener, con dos permisos equivalentes por acción y más superficie de seguridad. Descartada mientras no haya consumidores.
**C. Dejar la divergencia sin decisión.** Descartada: viola la regla de registrar contradicciones y mantiene una OpenAPI que no coincide con su norma.

## Consecuencias
- La especificación vuelve a ser fiable para recetas, producción y almacenes; la OpenAPI sigue siendo parcial y no se declara completa.
- Las pantallas, pruebas y migraciones no cambian; ningún dato se migra.
- Si se aprueba la alternativa A, hay que replanificar permisos sembrados, rutas y E2E.

## Riesgos
- Un cliente futuro escrito contra el texto actual de la especificación fallaría hasta que se edite.
- La decisión 4 fija un modelo de producción sin estados; si el propietario quiere FR-16 completo habrá que ampliar el contrato (expand) y registrarlo en otro ADR.
- La divergencia afecta también a otras áreas de inventario de la fase 10 (por ejemplo `/inventory/warehouses` frente a `/warehouses`); esta propuesta las cubre solo por la decisión 1 y requiere confirmarlas en la revisión.

## Resultado del cotejo (2026-12-12)
El cotejo de método y ruta está en [api-contract-comparison.md](../progress/api-contract-comparison.md). Resultado: de 217 operaciones de la especificación, 11 coinciden exactamente y 5 más al quitar `/inventory`; 81 de las 97 operaciones implementadas no tienen equivalente. La divergencia incluye 34 operaciones de inventario, 22 de mesas y reservaciones, 11 de KDS y 14 de caja, devoluciones y pedidos/pagos, no solo recetas y producción. Por eso se propone **ampliar el alcance de este ADR a todos los módulos implementados** (decisión pendiente del propietario y del técnico); las decisiones 1 a 7 de arriba describen solo el caso de inventario, recetas y producción. Siguen sin cotejarse cuerpos, errores, paginación y permisos por operación.

## Cotejo de cuerpos, paginación, errores y permisos (2026-12-14)
Ver [api-contract-bodies.md](../progress/api-contract-bodies.md). De 16 operaciones comparables, 5 coinciden en sus campos mínimos y 4 difieren (la sucursal por encabezado en lugar de cuerpo, saldo como destino de ajustes, campos obligatorios extra). Solo `GET /orders` cumple la paginación de la especificación; `GET /inventory/warehouses` no pagina y KDS permite `limit` hasta 200. Los permisos de referencia de la especificación (`*.write`) no existen en SECX-021 y el código sigue SECX-021. Antes de editar la especificación quedan por decidir: sucursal por encabezado o cuerpo, unificar el `cursor` opaco y el máximo de KDS. No se compararon respuestas ni las 81 operaciones sin equivalente.
