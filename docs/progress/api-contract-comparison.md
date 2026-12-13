# Cotejo de la OpenAPI contra la API Specification v1.1

- Fecha UTC: 2026-12-12
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` 36caddd
- Modo: AUDITAR (solo lectura; ningún código ni especificación modificados)
- Insumo del [ADR-024](../adr/ADR-024-inventory-api-contract-divergence.md) (estado proposed)
- Fuentes: `docs/api/orders-v1.openapi.yaml` (81 paths, 97 operaciones) y `docs/specifications/TAVORA_API_SPECIFICATION_v1.1.md` §04 (217 operaciones listadas).

## 1. Método y límites
Se extrajeron con un script las parejas método + ruta de ambos documentos, con los parámetros de ruta normalizados a `{}`. Una operación es **exacta** si coinciden método y ruta, **con prefijo** si coincide al quitar `/inventory` de la implementada, y **sin equivalente** en otro caso.

Límites: solo se comparó método y ruta. **No** se comparó cuerpo, campos mínimos, códigos de error, paginación ni permisos por operación; esos puntos siguen sin cotejar. El script no se guardó en el repositorio; la tabla se puede reproducir con el método descrito. Una ruta de la especificación sin implementar no es un defecto por sí misma: casi todas pertenecen a fases posteriores.

## 2. Resultado global
| Concepto | Operaciones |
|---|---|
| Implementadas en la OpenAPI | 97 |
| Listadas en la especificación | 217 |
| Coincidencia exacta | 11 |
| Coincidencia solo quitando `/inventory` | 5 |
| Implementadas sin equivalente en la especificación | 81 |

Coincidencia exacta: POST `/cash-sessions`, GET `/cash-sessions/{}`, POST `/cash-sessions/{}/close`, POST `/inventory/adjustments`, GET `/inventory/balances`, GET `/inventory/movements`, GET `/orders`, POST `/orders`, GET `/orders/{}`, PATCH `/orders/{}`, POST `/orders/{}/confirm`.

Con prefijo `/inventory`: GET `/inventory/recipes`, POST `/inventory/recipes`, GET `/inventory/warehouses`, POST `/inventory/warehouses`, POST `/inventory/warehouses/{}/archive`.

## 3. Implementadas sin equivalente en la especificación (por área)
| Área | Operaciones | Fase / ADR de origen |
|---|---|---|
| `/cash-close-policies` | 2 | 07 |
| `/cash-reconciliation` | 1 | 07 |
| `/dining` | 22 | 08 (ADR-020) |
| `/exchange-rates` | 2 | 07 (ADR-019) |
| `/inventory` | 34 | 10 y 11 (ADR-022, ADR-023) |
| `/kds` | 11 | 09 (ADR-021) |
| `/orders` | 1 | 06 |
| `/payments` | 1 | 06 y 07 |
| `/refund-policies` | 3 | 07 (ADR-018) |
| `/refunds` | 4 | 07 (ADR-018) |

Detalle:

**`/cash-close-policies`**: GET `/cash-close-policies`, PUT `/cash-close-policies`

**`/cash-reconciliation`**: GET `/cash-reconciliation`

**`/dining`**: POST `/dining/areas`, POST `/dining/areas/{}/archive`, GET `/dining/floor`, GET `/dining/reservation-policy`, PUT `/dining/reservation-policy`, GET `/dining/reservations`, POST `/dining/reservations`, GET `/dining/reservations/{}`, PATCH `/dining/reservations/{}`, POST `/dining/reservations/{}/cancel`, POST `/dining/reservations/{}/confirm`, POST `/dining/reservations/{}/no-show`, POST `/dining/reservations/{}/seat`, POST `/dining/sessions`, POST `/dining/sessions/{}/close`, POST `/dining/sessions/{}/orders`, POST `/dining/sessions/{}/server`, POST `/dining/sessions/{}/transfer`, POST `/dining/tables`, PATCH `/dining/tables/{}`, POST `/dining/tables/{}/archive`, POST `/dining/tables/{}/ready`

**`/exchange-rates`**: GET `/exchange-rates`, POST `/exchange-rates`

**`/inventory`**: GET `/inventory/adjustments`, POST `/inventory/adjustments/{}/decision`, POST `/inventory/balances`, POST `/inventory/counts`, GET `/inventory/counts/{}`, POST `/inventory/counts/{}/close`, POST `/inventory/counts/{}/lines`, GET `/inventory/expiry-alerts`, GET `/inventory/items`, POST `/inventory/items`, POST `/inventory/items/{}/archive`, GET `/inventory/items/{}/lots`, GET `/inventory/ledger-check`, POST `/inventory/limits`, POST `/inventory/lots`, POST `/inventory/lots/{}/status`, POST `/inventory/movements/fefo-issues`, POST `/inventory/movements/issues`, POST `/inventory/movements/receipts`, GET `/inventory/policy`, POST `/inventory/policy`, GET `/inventory/production`, POST `/inventory/production`, GET `/inventory/production/{}`, GET `/inventory/recipes/versions/{}`, POST `/inventory/recipes/versions/{}`, GET `/inventory/recipes/versions/{}/cost`, POST `/inventory/recipes/versions/{}/discard`, POST `/inventory/recipes/versions/{}/publish`, POST `/inventory/recipes/{}/revisions`, GET `/inventory/reconciliation`, GET `/inventory/valuation`, GET `/inventory/valuation-check`, POST `/inventory/warehouses/{}`

**`/kds`**: GET `/kds/config`, GET `/kds/feed`, GET `/kds/metrics`, GET `/kds/orders/{}`, PUT `/kds/routes`, POST `/kds/stations`, POST `/kds/stations/{}/archive`, POST `/kds/stations/{}/members`, GET `/kds/tickets`, POST `/kds/tickets/{}/priority`, POST `/kds/tickets/{}/transition`

**`/orders`**: POST `/orders/{}/payments`

**`/payments`**: POST `/payments/{}/refunds`

**`/refund-policies`**: GET `/refund-policies`, PUT `/refund-policies`, POST `/refund-policies/expire`

**`/refunds`**: GET `/refunds/{}`, POST `/refunds/{}/cancel`, POST `/refunds/{}/decision`, POST `/refunds/{}/execute`

## 4. Cobertura de la especificación por módulo implementado

| Módulo de la especificación | Resultado |
|---|---|
| FR-03 — Pedidos | exacta: 5, sin implementar: 2 |
| FR-04 — Mesas | sin implementar: 7 |
| FR-05 — Reservaciones | sin implementar: 7 |
| FR-06 — KDS | sin implementar: 3 |
| FR-07 — Caja | sin implementar: 2, exacta: 3 |
| FR-08 — Productos | sin implementar: 5 |
| FR-12 — Recetas | con prefijo /inventory: 2, sin implementar: 3 |
| FR-13 — Subrecetas | sin implementar: 5 |
| FR-14 — Inventario | exacta: 3, sin implementar: 1 |
| FR-15 — Almacenes | con prefijo /inventory: 3, sin implementar: 2 |
| FR-16 — Producción | sin implementar: 6 |

## 5. Hallazgos
1. **La divergencia no es solo de recetas y producción.** El ADR-024 se redactó con las rutas de recetas, producción y almacenes. El cotejo muestra 81 operaciones implementadas sin equivalente: 34 de inventario, 22 de mesas y reservaciones (`/dining/…`), 11 de KDS, 12 de devoluciones, políticas de caja, conciliación y tipo de cambio, y 2 de pedidos y pagos (`POST /orders/{}/payments`, `POST /payments/{}/refunds`). Mesas, reservaciones y KDS usan rutas distintas de FR-04, FR-05 y FR-06 y sus ADR (020 y 021) no registran la diferencia con la API Specification; solo el ADR-018 (devoluciones) la cita.
2. **Solo 11 de 217 operaciones de la especificación coinciden exactamente** (pedidos, sesiones de caja, saldos, movimientos y ajustes). Con el prefijo `/inventory` coinciden 5 más (recetas y almacenes).
3. **Una sola coincidencia no implica el mismo contrato.** Aun donde método y ruta coinciden no se comparó el cuerpo ni los permisos; no se debe leer «exacta» como «conforme».
4. **La OpenAPI se llama `orders-v1` pero contiene todas las áreas** (inventario, mesas, KDS, caja); el nombre del archivo ya no describe su alcance.
5. **El recuento de rutas HTTP (82 `route.ts`) y el de paths de la OpenAPI (81) difieren en uno.** No se identificó cuál; queda por revisar.

## 6. Efecto sobre el ADR-024
La propuesta del ADR-024 (actualizar la especificación a lo implementado, sin alias) se queda corta si solo cubre inventario: el mismo criterio habría que aplicarlo, o rechazarlo, para `/dining`, `/kds` y las rutas de caja y devoluciones. Se propone **ampliar el alcance del ADR-024** a todos los módulos ya implementados, en lugar de abrir un ADR por área; la decisión es del propietario y del técnico.

## 7. Pendiente
- Cotejar cuerpos, campos mínimos, errores, paginación y permisos por operación (no ejecutado).
- Identificar la ruta que explica 82 `route.ts` frente a 81 paths (no ejecutado).
- Decidir el alcance y el sentido del ADR-024 (propietario y técnico).
- No se editó la especificación ni la OpenAPI.
