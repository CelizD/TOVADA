# Cotejo de cuerpos, paginación, errores y permisos de la API

- Fecha UTC: 2026-12-14
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` 4d95e61
- Modo: AUDITAR (solo lectura; sin cambios de código, OpenAPI ni especificación)
- Continúa [api-contract-comparison.md](api-contract-comparison.md) y el [ADR-024](../adr/ADR-024-inventory-api-contract-divergence.md) (aprobado de forma provisional; falta el técnico)
- Fuentes: `docs/api/orders-v1.openapi.yaml` y `docs/specifications/TAVORA_API_SPECIFICATION_v1.1.md` §01, §02, §03 y §04.

## 1. Alcance y método
Solo se pueden cotejar cuerpos donde la especificación define la operación: las **16 operaciones** con coincidencia de método y ruta (11 exactas y 5 con prefijo `/inventory`). Las 81 implementadas sin equivalente no tienen contrato con qué compararse.

Se extrajo con un script el esquema del cuerpo de petición de la OpenAPI (campos y obligatoriedad) y se comparó con los «campos mínimos» de la especificación. También se revisaron los parámetros de paginación, los códigos de respuesta y la lista de errores canónicos.

**Límites.** No se compararon los cuerpos de **respuesta** ni los campos de las 81 operaciones sin equivalente. Los permisos se compararon por catálogo (nombres), no operación por operación en el código. La especificación dice de las rutas de lectura solo «proyección autorizada…», sin campos, así que 7 lecturas no tienen cuerpo normativo que cotejar. El script no se guardó en el repositorio.

## 2. Cuerpos de petición (9 operaciones con campos mínimos definidos)
| Operación | Especificación | OpenAPI | Resultado |
|---|---|---|---|
| POST `/orders` | `branchId, channel, currency, lines` | `branchId, channel, currency, lines` (todos obligatorios) | Coincide |
| PATCH `/orders/{id}` | `lines, expectedVersion` | `lines, expectedVersion` | Coincide |
| POST `/orders/{id}/confirm` | `expectedVersion` | `expectedVersion` | Coincide |
| POST `/cash-sessions/{id}/close` | `counts, expectedVersion` | `counts, expectedVersion` | Coincide |
| POST `/warehouses/{id}/archive` (impl. `/inventory/warehouses/{id}/archive`) | `expectedVersion` | `expectedVersion` | Coincide |
| POST `/cash-sessions` | `branchId, registerId, openingAmounts` | `registerId, openingAmounts` | **Difiere:** no recibe `branchId` en el cuerpo; la sucursal viene del encabezado `X-Branch-Id` |
| POST `/warehouses` (impl. `/inventory/warehouses`) | `branchId, name` | `code, name, kind` (+ `managerId` opcional) | **Difiere:** exige `code` y `kind`; la sucursal viene del encabezado |
| POST `/inventory/adjustments` | `warehouseId, itemId, quantity, unit, reason` | `balanceId, kind, qty, reason` (+ `wasteReason`) | **Difiere:** apunta a un saldo (`balanceId`) en lugar de almacén y artículo, y usa `qty` y `kind` en lugar de `quantity` y `unit` |
| POST `/recipes` (impl. `/inventory/recipes`) | `variantId` | `name, yieldQty, yieldUnit` obligatorios; `variantId` u `outputItemId` opcionales | **Difiere:** `variantId` pasa a opcional y hay campos obligatorios adicionales |

Resumen: 5 coinciden en sus campos mínimos y 4 difieren. Las diferencias son de **forma** (la sucursal por encabezado, el saldo como destino) o **ampliaciones** (campos obligatorios extra); ninguna elimina un campo por seguridad.

La especificación dice que `X-Tenant-Id` y `X-Branch-Id` seleccionan contexto, pero también lista `branchId` en el cuerpo de dos operaciones; la OpenAPI lo conserva en `POST /orders` y no en las demás. Es una incoherencia de criterio, no solo de nombres.

## 3. Paginación
La especificación (§03): `limit` de 1 a 100 (50 por omisión), cursor opaco firmado `cursor`, orden estable y `meta.nextCursor` nulo al final.

| Lista | Parámetros implementados | Conforme |
|---|---|---|
| GET `/orders` | `limit` (1–100, 50), `cursor` | Sí |
| GET `/inventory/balances` | `warehouse`, `after`, `limit` (1–100, 50) | Parcial: usa `after` en lugar de `cursor` |
| GET `/inventory/movements` | `warehouse`, `item`, `after`, `limit` | Parcial: `after` |
| GET `/inventory/recipes` | `afterName`, `afterId`, `limit` | Parcial: cursor por campos, no opaco |
| GET `/inventory/warehouses` | sin parámetros de paginación | **No**: sin límite ni cursor |
| Otras listas de inventario | `afterSku/afterId`, `afterCreatedAt/afterId`, `afterWarehouse/afterItem`, `after` | Parcial: sin equivalente en la especificación, cursores por claves |
| GET `/kds/tickets`, `/kds/feed` | `limit` hasta **200**, 100 por omisión | **No**: máximo y valor por omisión distintos de 1–100 y 50 |

Solo `GET /orders` usa un `cursor` opaco; el resto usa claves visibles. No verifiqué en el código si los cursores `after*` van firmados ni ligados al tenant (la especificación lo exige); queda **no ejecutado**.

## 4. Errores
- La OpenAPI define un esquema de error `{code, message, fieldErrors, requestId}` igual al de la especificación.
- Códigos de respuesta declarados en las 97 operaciones: 200/201, 400, 401, 403, 404, 409, 413, 415, 422 y 503. **Ninguna declara 429** (`RATE_LIMITED`) aunque la especificación lo lista; el código contiene la cadena `RATE_LIMITED` en un lugar, pero no se verificó que se emita.
- Códigos canónicos de la especificación que el código usa: `VALIDATION_FAILED`, `DEPENDENCY_UNAVAILABLE`, `NOT_FOUND`, `INVALID_STATE`, `VERSION_CONFLICT`, `IDEMPOTENCY_CONFLICT`, `STOCK_CONFLICT`, `REFUND_LIMIT`, `PRICE_CHANGED`, `PAYLOAD_TOO_LARGE`, `MALFORMED_REQUEST`, `UNSUPPORTED_MEDIA_TYPE`, `AUTH_REQUIRED`. Falta `FORBIDDEN` y `APPROVAL_REQUIRED` en la búsqueda de cadenas; **no es prueba de que no se usen** (pueden construirse de otra forma). No se ejecutó un cotejo de comportamiento.
- Todas las mutaciones exigen `Idempotency-Key` y `Origin`, como pide la especificación para mutaciones de negocio.

## 5. Permisos
La especificación da como «permisos de referencia» `orders.read/write`, `inventory.read/write`, `warehouses.read/write`, `recipes.write`, `subrecipes.*` y `production-orders.read/write`, con la nota «mapear a matriz SECX antes de implementar».

El catálogo SECX-021 (Security Specification) usa otros nombres: `orders.read/create/cancel`, `payments.capture`, `refunds.*`, `cash.open/close/adjust`, `stock.read/adjust.request/adjust.approve`, `recipes.publish`. Lo implementado sigue ese catálogo (`orders.create`, `orders.confirm`, `orders.read`, `cash.open`, `cash.close`, `stock.read`, `stock.manage`, `stock.move`, `stock.adjust`, `stock.approve`, `warehouses.manage`, `recipes.read/manage/publish`).

Resultado: **la divergencia de permisos no es un defecto del código** sino de la especificación, cuyos nombres de referencia (`*.write`) no existen en la matriz de seguridad. No se comparó permiso por operación contra el código.

## 6. Conclusión y efecto sobre el ADR-024
1. De 16 operaciones comparables, 5 coinciden en cuerpo; 4 difieren por forma o ampliación; 7 son lecturas sin campos normativos.
2. La paginación solo cumple del todo en `GET /orders`; `GET /inventory/warehouses` no pagina y KDS excede el límite de 100.
3. Los nombres de permisos de la especificación son de referencia y no coinciden con SECX-021; el código sigue SECX-021.
4. Con esto la opción A del ADR-024 (actualizar la especificación a lo implementado) es viable para cuerpos y permisos, pero **antes de editar** conviene decidir tres puntos que el propietario y el técnico no han tratado: (a) si la sucursal va por encabezado o por cuerpo; (b) si se unifica la paginación al `cursor` opaco y se añade a `GET /inventory/warehouses`; (c) si KDS mantiene su `limit` hasta 200.

## 7. Pendiente
- Cotejo de cuerpos de **respuesta** y de las 81 operaciones sin equivalente (no ejecutado).
- Comprobar en el código que los cursores `after*` estén firmados y ligados al tenant (no ejecutado).
- Comprobar `429`, `FORBIDDEN` y `APPROVAL_REQUIRED` por comportamiento (no ejecutado).
- Decidir (a), (b) y (c) del punto 6.4; editar la especificación solo tras esa decisión y la aprobación del técnico.
