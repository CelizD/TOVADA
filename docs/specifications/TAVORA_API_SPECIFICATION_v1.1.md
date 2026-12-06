# TAVORA — API Specification v1.1

Estado: propuesta normativa para revisión | 2026-12-05 | Documento 07/13

## 00. Autoridad y alcance
Complementa Master Specification §§10–12, Database Architecture §§3–8, Business Rules, Security Specification SECX-040–057 y Financial Engine. Ningún endpoint puede relajar una invariante previa. Ante contradicción detener implementación y registrar ADR. Este documento define contratos objetivo, no certifica una API desplegada. Las rutas no incluidas requieren revisión. La implementación debe generar OpenAPI 3.1 completo y validar contratos en CI antes de habilitar cada fase.

## 01. Transporte y convenciones
- Base `/api/v1`; HTTPS exclusivamente en producción; JSON UTF-8. Next.js Route Handlers como frontera HTTP; servicios de dominio independientes de HTTP y adaptadores de proveedores. No exponer tablas internas como API de negocio.
- UUID para IDs; fechas RFC 3339 UTC; fechas de negocio YYYY-MM-DD y zona IANA de sucursal. Importes y cantidades decimales como cadenas, nunca floats; moneda ISO 4217 MXN/USD inicialmente. Validar escala según Financial Engine. No aceptar NaN, infinito, notación exponencial ni redondeo silencioso.
- `X-Tenant-Id` y `X-Branch-Id` seleccionan contexto, no autorizan; validar membresía activa y alcance de cada recurso relacionado. Operaciones multisucursal requieren permiso en ambas. Plataforma usa identidad separada y acceso temporal auditado.
- `X-Request-Id` generado o validado por servidor; `Idempotency-Key` UUID obligatorio para mutaciones de negocio; `expectedVersion` entero no negativo en cambios de agregados existentes. No aceptar tenant, actor, costo histórico, total definitivo o estado arbitrario como asignación masiva.
- GET sin efectos de negocio; POST para creación y comandos; PATCH solo campos editables expresamente enumerados. No DELETE de registros históricos. 201 creación, 200 resultado, 202 intención asíncrona, 204 solo sin cuerpo.
- Respuesta general `{data,meta:{requestId}}`; excepción de compatibilidad: confirmación de pedido conserva `orderId,status,version,requestId` en raíz según Master Specification. Formalizar esta excepción en OpenAPI.

## 02. Identidad y permisos
Sesión web segura o token de integración de alcance limitado. Cookies HttpOnly/Secure cuando corresponda al mecanismo elegido; CSRF y Origin para mutaciones por cookie. Validar sesión en servidor, no confiar en claims editables. Verificar permisos en cada comando, propiedad y campo; MFA reciente y aprobación independiente para operaciones sensibles según Security Specification. RLS y restricciones físicas son defensa adicional, no sustituto de autorización. Tokens de integración revocables, con audiencia, expiración y alcance. Nunca devolver secretos ni usar credenciales privilegiadas en navegador.

## 03. Errores y paginación
Formato `{"code":"VERSION_CONFLICT","message":"El recurso cambió","fieldErrors":[],"requestId":"uuid"}`. fieldErrors contiene path y code, sin valores sensibles. Mensajes localizables; clientes deciden por code, no texto. 400 MALFORMED_REQUEST; 401 AUTH_REQUIRED; 403 FORBIDDEN; 404 NOT_FOUND (incluye recursos ajenos); 409 VERSION_CONFLICT, IDEMPOTENCY_CONFLICT, STOCK_CONFLICT, INVALID_STATE; 422 VALIDATION_FAILED, REFUND_LIMIT, APPROVAL_REQUIRED, PRICE_CHANGED; 429 RATE_LIMITED; 503 DEPENDENCY_UNAVAILABLE. 413 PAYLOAD_TOO_LARGE; 415 UNSUPPORTED_MEDIA_TYPE. Nunca stack traces. Retry-After cuando proceda. No reintentar 422 automáticamente.
Listas: `limit` 1–100 (50 default), cursor opaco firmado ligado a tenant, filtros y orden, orden estable `(createdAt,id)` o clave documentada; `meta.nextCursor` null al final. Filtros permitidos por recurso; no SQL libre. Reportes usan fecha inicial inclusiva y final exclusiva; exportación para volumen alto. Cursor de sincronización distinto del cursor de listado.

## 04. Catálogo de contratos por módulo
Todas las rutas siguientes son relativas a `/api/v1`. Los campos listados son mínimos normativos, no autorización para campos adicionales. `list` = GET colección, `detail` = GET /{id}; las demás lecturas son GET /nombre. `create` = POST colección, `edit` = PATCH /{id}; acciones sobre agregado existente usan POST /{id}/acción; las acciones de colección se identifican expresamente en §05. Los contratos de escritura exigen validación de esquema y autorización de dominio. Respuestas de agregado incluyen id, version, estado cuando aplique; comandos externos devuelven intención y estado. Lecturas devuelven proyecciones explícitas, nunca filas crudas.

### FR-01 — Dashboard
Permisos de referencia: `dashboard.read`, `dashboard.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/dashboard/summary` | Proyección autorizada de summary; filtros y cursor si colección |
| GET `/dashboard/alerts` | Proyección autorizada de alerts; filtros y cursor si colección |

### FR-02 — Punto de venta
Permisos de referencia: `pos.read`, `pos.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/pos/context` | Proyección autorizada de context; filtros y cursor si colección |
| GET `/pos/availability` | Proyección autorizada de availability; filtros y cursor si colección |
| POST `/pos/quotes` | `branchId,lines,currency` |

### FR-03 — Pedidos
Permisos de referencia: `orders.read`, `orders.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/orders` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/orders/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/orders` | `branchId,channel,currency,lines` |
| PATCH `/orders/{id}` | `lines,expectedVersion` |
| POST `/orders/{id}/confirm` | `expectedVersion` |
| POST `/orders/{id}/cancel` | `expectedVersion,reason` |
| POST `/orders/{id}/fulfill` | `expectedVersion` |

### FR-04 — Mesas
Permisos de referencia: `tables.read`, `tables.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/tables` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/tables/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/tables` | `branchId,name` |
| PATCH `/tables/{id}` | `name,expectedVersion` |
| POST `/tables/{id}/assign` | `orderId,expectedVersion` |
| POST `/tables/release` | `expectedVersion` |
| POST `/tables/{id}/move` | `targetTableId,expectedVersion` |

### FR-05 — Reservaciones
Permisos de referencia: `reservations.read`, `reservations.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/reservations` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/reservations/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/reservations` | `branchId,startAt,endAt,partySize` |
| PATCH `/reservations/{id}` | `startAt,endAt,expectedVersion` |
| POST `/reservations/{id}/confirm` | `expectedVersion` |
| POST `/reservations/{id}/cancel` | `expectedVersion,reason` |
| POST `/reservations/{id}/seat` | `tableId,expectedVersion` |

### FR-06 — KDS
Permisos de referencia: `fulfillment-lines.read`, `fulfillment-lines.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/fulfillment-lines` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/fulfillment-lines/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/fulfillment-lines/{id}/transition` | `targetState,expectedVersion` |

### FR-07 — Caja
Permisos de referencia: `cash-sessions.read`, `cash-sessions.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/cash-sessions` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/cash-sessions/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/cash-sessions` | `branchId,registerId,openingAmounts` |
| POST `/cash-sessions/{id}/movements` | `direction,amount,currency,reason,expectedVersion` |
| POST `/cash-sessions/{id}/close` | `counts,expectedVersion` |

### FR-08 — Productos
Permisos de referencia: `products.read`, `products.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/products` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/products/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/products` | `name,categoryId` |
| PATCH `/products/{id}` | `name,expectedVersion` |
| POST `/products/{id}/archive` | `expectedVersion` |

### FR-09 — Categorías
Permisos de referencia: `categories.read`, `categories.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/categories` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/categories/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/categories` | `name` |
| PATCH `/categories/{id}` | `name,expectedVersion` |
| POST `/categories/{id}/archive` | `expectedVersion` |

### FR-10 — Variantes
Permisos de referencia: `variants.read`, `variants.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/variants` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/variants/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/variants` | `productId,name,sku` |
| PATCH `/variants/{id}` | `name,expectedVersion` |
| POST `/variants/{id}/prices` | `currency,amount,effectiveAt,expectedVersion` |
| POST `/variants/{id}/archive` | `expectedVersion` |

### FR-11 — Modificadores
Permisos de referencia: `modifier-groups.read`, `modifier-groups.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/modifier-groups` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/modifier-groups/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/modifier-groups` | `name,minSelections,maxSelections` |
| PATCH `/modifier-groups/{id}` | `name,expectedVersion` |
| POST `/modifier-groups/{id}/options` | `options,expectedVersion` |
| POST `/modifier-groups/{id}/archive` | `expectedVersion` |

### FR-12 — Recetas
Permisos de referencia: `recipes.read`, `recipes.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/recipes` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/recipes/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/recipes` | `variantId` |
| POST `/recipes/{id}/versions` | `ingredients,yieldQuantity,yieldUnit` |
| POST `/recipes/{id}/publish` | `versionId,expectedVersion` |

### FR-13 — Subrecetas
Permisos de referencia: `subrecipes.read`, `subrecipes.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/subrecipes` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/subrecipes/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/subrecipes` | `name` |
| POST `/subrecipes/{id}/versions` | `ingredients,yieldQuantity,yieldUnit` |
| POST `/subrecipes/{id}/publish` | `versionId,expectedVersion` |

### FR-14 — Inventario
Permisos de referencia: `inventory.read`, `inventory.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/inventory/balances` | Proyección autorizada de balances; filtros y cursor si colección |
| GET `/inventory/movements` | Proyección autorizada de movements; filtros y cursor si colección |
| GET `/inventory/lots` | Proyección autorizada de lots; filtros y cursor si colección |
| POST `/inventory/adjustments` | `warehouseId,itemId,quantity,unit,reason` |

### FR-15 — Almacenes
Permisos de referencia: `warehouses.read`, `warehouses.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/warehouses` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/warehouses/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/warehouses` | `branchId,name` |
| PATCH `/warehouses/{id}` | `name,expectedVersion` |
| POST `/warehouses/{id}/archive` | `expectedVersion` |

### FR-16 — Producción
Permisos de referencia: `production-orders.read`, `production-orders.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/production-orders` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/production-orders/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/production-orders` | `branchId,recipeVersionId,quantity` |
| POST `/production-orders/{id}/start` | `expectedVersion` |
| POST `/production-orders/{id}/complete` | `expectedVersion,actualInputs,actualYield` |
| POST `/production-orders/{id}/cancel` | `expectedVersion,reason` |

### FR-17 — Caducidades
Permisos de referencia: `expiry.read`, `expiry.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/expiry/lots` | Proyección autorizada de lots; filtros y cursor si colección |
| GET `/expiry/alerts` | Proyección autorizada de alerts; filtros y cursor si colección |
| POST `/expiry/quarantine` | `lotId,reason,expectedVersion` |
| POST `/expiry/release` | `lotId,reason,expectedVersion` |

### FR-18 — Mermas
Permisos de referencia: `waste.read`, `waste.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/waste` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/waste/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/waste` | `warehouseId,lotId,quantity,reason` |
| POST `/waste/{id}/approve` | `expectedVersion` |
| POST `/waste/{id}/reject` | `expectedVersion,reason` |

### FR-19 — Proveedores
Permisos de referencia: `suppliers.read`, `suppliers.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/suppliers` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/suppliers/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/suppliers` | `name` |
| PATCH `/suppliers/{id}` | `name,expectedVersion` |
| POST `/suppliers/{id}/archive` | `expectedVersion` |

### FR-20 — Compras
Permisos de referencia: `purchase-orders.read`, `purchase-orders.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/purchase-orders` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/purchase-orders/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/purchase-orders` | `branchId,supplierId,currency,lines` |
| PATCH `/purchase-orders/{id}` | `lines,expectedVersion` |
| POST `/purchase-orders/{id}/approve` | `expectedVersion` |
| POST `/purchase-orders/{id}/receipts` | `expectedVersion,warehouseId,lines` |
| POST `/purchase-orders/{id}/cancel` | `expectedVersion,reason` |

### FR-21 — Transferencias
Permisos de referencia: `transfers.read`, `transfers.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/transfers` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/transfers/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/transfers` | `sourceWarehouseId,targetWarehouseId,lines` |
| POST `/transfers/{id}/dispatch` | `expectedVersion,lines` |
| POST `/transfers/{id}/receive` | `expectedVersion,lines` |
| POST `/transfers/{id}/cancel` | `expectedVersion,reason` |

### FR-22 — Finanzas
Permisos de referencia: `finance.read`, `finance.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/finance/journals` | Proyección autorizada de journals; filtros y cursor si colección |
| GET `/finance/accounts` | Proyección autorizada de accounts; filtros y cursor si colección |
| GET `/finance/receivables` | Proyección autorizada de receivables; filtros y cursor si colección |
| GET `/finance/payables` | Proyección autorizada de payables; filtros y cursor si colección |
| GET `/finance/cash-flow` | Proyección autorizada de cash-flow; filtros y cursor si colección |
| GET `/finance/profit-loss` | Proyección autorizada de profit-loss; filtros y cursor si colección |
| POST `/finance/journals` | `periodId,currency,lines` |
| POST `/finance/post-journal` | `journalId,expectedVersion` |
| POST `/finance/reverse-journal` | `journalId,reason,expectedVersion` |
| POST `/finance/settlements` | `obligationId,amount,currency` |
| POST `/finance/close-period` | `periodId,expectedVersion` |

### FR-23 — Costos
Permisos de referencia: `costs.read`, `costs.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/costs/products` | Proyección autorizada de products; filtros y cursor si colección |
| GET `/costs/recipes` | Proyección autorizada de recipes; filtros y cursor si colección |
| GET `/costs/history` | Proyección autorizada de history; filtros y cursor si colección |
| POST `/costs/simulations` | `variantId,assumptions` |

### FR-24 — Presupuestos
Permisos de referencia: `budgets.read`, `budgets.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/budgets` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/budgets/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/budgets` | `branchId,periodId,currency,lines` |
| PATCH `/budgets/{id}` | `lines,expectedVersion` |
| POST `/budgets/{id}/publish` | `expectedVersion` |

### FR-25 — CRM
Permisos de referencia: `customers.read`, `customers.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/customers` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/customers/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/customers` | `name` |
| PATCH `/customers/{id}` | `name,expectedVersion` |
| POST `/customers/{id}/consents` | `purpose,granted,expectedVersion` |
| POST `/customers/{id}/privacy-requests` | `type` |

### FR-26 — Fidelización
Permisos de referencia: `loyalty.read`, `loyalty.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/loyalty/accounts` | Proyección autorizada de accounts; filtros y cursor si colección |
| GET `/loyalty/transactions` | Proyección autorizada de transactions; filtros y cursor si colección |
| POST `/loyalty/redeem` | `customerId,orderId,points` |
| POST `/loyalty/adjustments` | `customerId,points,reason` |

### FR-27 — Promociones
Permisos de referencia: `promotions.read`, `promotions.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/promotions` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/promotions/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/promotions` | `name,rules,startAt,endAt` |
| PATCH `/promotions/{id}` | `rules,expectedVersion` |
| POST `/promotions/{id}/publish` | `expectedVersion` |
| POST `/promotions/{id}/disable` | `expectedVersion` |

### FR-28 — Tarjetas de regalo
Permisos de referencia: `gift-cards.read`, `gift-cards.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/gift-cards` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/gift-cards/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/gift-cards/issue` | `amount,currency,orderId` |
| POST `/gift-cards/{id}/redeem` | `orderId,amount,currency` |
| POST `/gift-cards/{id}/freeze` | `expectedVersion,reason` |

### FR-29 — Empleados
Permisos de referencia: `employees.read`, `employees.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/employees` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/employees/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/employees` | `name,branchId` |
| PATCH `/employees/{id}` | `name,expectedVersion` |
| POST `/employees/{id}/deactivate` | `expectedVersion,reason` |

### FR-30 — Turnos
Permisos de referencia: `shifts.read`, `shifts.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/shifts` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/shifts/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/shifts` | `employeeId,branchId,startAt,endAt` |
| PATCH `/shifts/{id}` | `startAt,endAt,expectedVersion` |
| POST `/shifts/clock-in` | `employeeId,deviceId` |
| POST `/shifts/clock-out` | `employeeId,deviceId` |
| POST `/shifts/{id}/approve` | `expectedVersion` |

### FR-31 — Roles y permisos
Permisos de referencia: `roles.read`, `roles.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/roles` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/roles/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| GET `/roles/permissions` | Proyección autorizada de permissions; filtros y cursor si colección |
| POST `/roles` | `name,permissions` |
| PATCH `/roles/{id}` | `permissions,expectedVersion` |
| POST `/roles/{id}/assignments` | `userId,branchIds,expectedVersion` |
| POST `/roles/{id}/revoke` | `userId,expectedVersion` |

### FR-32 — Sucursales
Permisos de referencia: `branches.read`, `branches.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/branches` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/branches/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/branches` | `name,timezone` |
| PATCH `/branches/{id}` | `name,expectedVersion` |
| POST `/branches/{id}/archive` | `expectedVersion` |

### FR-33 — Menú digital
Permisos de referencia: `menus.read`, `menus.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/menus` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/menus/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/menus` | `branchId,name` |
| PATCH `/menus/{id}` | `sections,expectedVersion` |
| POST `/menus/{id}/publish` | `expectedVersion` |
| POST `/menus/{id}/unpublish` | `expectedVersion` |

### FR-34 — Pedidos en línea
Permisos de referencia: `online-orders.read`, `online-orders.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/online-orders` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/online-orders/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/online-orders/{id}/accept` | `expectedVersion` |
| POST `/online-orders/{id}/reject` | `expectedVersion,reason` |

### FR-35 — Delivery
Permisos de referencia: `deliveries.read`, `deliveries.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/deliveries` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/deliveries/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/deliveries` | `orderId,provider` |
| POST `/deliveries/{id}/dispatch` | `expectedVersion` |
| POST `/deliveries/{id}/transition` | `targetState,expectedVersion` |
| POST `/deliveries/{id}/cancel` | `expectedVersion,reason` |

### FR-36 — Facturación
Permisos de referencia: `invoices.read`, `invoices.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/invoices` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/invoices/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/invoices/{id}/cancel` | `expectedVersion,reason` |
| POST `/invoices/{id}/retry` | `expectedVersion` |

### FR-37 — Reportes
Permisos de referencia: `reports.read`, `reports.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/reports/sales` | Proyección autorizada de sales; filtros y cursor si colección |
| GET `/reports/inventory` | Proyección autorizada de inventory; filtros y cursor si colección |
| GET `/reports/finance` | Proyección autorizada de finance; filtros y cursor si colección |
| GET `/reports/workforce` | Proyección autorizada de workforce; filtros y cursor si colección |

### FR-38 — Integraciones
Permisos de referencia: `integrations.read`, `integrations.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/integrations` | Proyección autorizada de list; filtros y cursor si colección |
| GET `/integrations/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/integrations/connect` | `provider,authorizationCode` |
| POST `/integrations/{id}/disconnect` | `expectedVersion` |
| POST `/integrations/{id}/test` | `expectedVersion` |

### FR-39 — Configuración
Permisos de referencia: `settings.read`, `settings.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/settings/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| PATCH `/settings/{id}` | `changes,expectedVersion` |

### FR-40 — Auditoría
Permisos de referencia: `audit.read`, `audit.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/audit/events` | Proyección autorizada de events; filtros y cursor si colección |
| GET `/audit/{id}` | Proyección autorizada de detail; filtros y cursor si colección |

### FR-41 — Superadministración SaaS
Permisos de referencia: `platform.read`, `platform.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/platform/tenants` | Proyección autorizada de tenants; filtros y cursor si colección |
| GET `/platform/plans` | Proyección autorizada de plans; filtros y cursor si colección |
| GET `/platform/subscriptions` | Proyección autorizada de subscriptions; filtros y cursor si colección |
| GET `/platform/usage` | Proyección autorizada de usage; filtros y cursor si colección |
| POST `/platform/change-plan` | `tenantId,planId,expectedVersion` |
| POST `/platform/suspend` | `tenantId,reason,expectedVersion` |
| POST `/platform/restore` | `tenantId,reason,expectedVersion` |

### FR-42 — Inteligencia asistida
Permisos de referencia: `ai.read`, `ai.write` y permisos de acción independientes; mapear a matriz SECX antes de implementar.

| Método y ruta | Campos mínimos / contrato |
|---|---|
| GET `/ai/jobs` | Proyección autorizada de jobs; filtros y cursor si colección |
| GET `/ai/{id}` | Proyección autorizada de detail; filtros y cursor si colección |
| POST `/ai/jobs` | `task,scope` |
| POST `/ai/{id}/cancel` | `expectedVersion` |

## 05. Contratos transversales y rutas canónicas
Las siguientes rutas complementan el catálogo. No crear alias con lógica divergente. Las acciones de colección se muestran sin identificador en §04; las acciones sobre agregados usan identificador de ruta. Los comandos financieros de colección reciben el ID explícito y verifican su pertenencia.

| Método y ruta | Entrada mínima | Resultado |
|---|---|---|
| POST /orders/{id}/payments | method, amount, currency, expectedVersion, cashSessionId si efectivo | paymentId, status, version; 202 si proveedor pendiente |
| GET /payments/{id} | — | estado, importe, moneda, asignaciones autorizadas |
| POST /payments/{id}/refunds | amount, currency, reason, expectedVersion, approvalId cuando aplique | refundId, status, refundableRemaining |
| GET /refunds/{id} | — | estado y referencia no sensible |
| POST /orders/{id}/invoices | fiscalProfileId, expectedVersion | invoiceId, status pending; 202 |
| POST /sync/batch | deviceId, operations | resultados por operación |
| GET /sync/changes | cursor, limit | changes, nextCursor, hasMore |
| POST /exports | reportType, filters, format | exportId, status; 202 |
| GET /exports/{id} | — | estado y enlace temporal si autorizado |
| POST /webhooks/{provider} | cuerpo original y firma según proveedor | acuse según proveedor |
| GET /public/menus/{slug} | — | catálogo publicado sin costos ni stock exacto |
| POST /public/orders | menuToken, lines, fulfillment, contact mínimo | referencia opaca y estado provisional |
| GET /public/orders/{token} | — | estado limitado, sin datos de terceros |
| GET /me | — | identidad, membresías y capacidades vigentes |
| POST /devices | branchId, enrollmentToken, publicKey si soportada | deviceId, estado |
| POST /devices/{id}/revoke | reason, expectedVersion | estado revocado |
| GET /health/live | — | estado mínimo sin detalles internos |
| GET /health/ready | acceso operativo restringido | disponibilidad de dependencias |

## 06. Esquemas de dominio y validación
- OrderLineInput: clientLineId UUID, variantId UUID, quantity decimal positiva, modifierOptionIds UUID[], note opcional limitada. El servidor resuelve precios, impuestos, receta y disponibilidad; nunca acepta total calculado como autoridad. Para efectivo offline se conserva snapshot recibido como evidencia, no como precio oficial automático.
- Money: amount decimal string, currency enum MXN/USD. Importes de pagos positivos; reversión mediante comando específico. FX: rate decimal positiva, source, effectiveAt, baseCurrency, quoteCurrency; congelar tasa y dirección.
- InventoryLine: itemId, lotId cuando obligatorio, quantity decimal positiva, unitId; conversiones validadas por dominio. Ajuste usa cantidad con signo y motivo, no edición directa de saldo.
- JournalLine: accountId, debit, credit, currency, baseAmount según política financiera; un solo lado positivo, suma base balanceada, período abierto. Valores derivados se recalculan en servidor.
- Approval: approvalId, action, aggregateId, payloadHash, approver, expiresAt; un solo uso, distinto solicitante donde aplique.
- Error y evento: contratos estrictos; campos desconocidos en comandos sensibles rechazados. Campos opcionales se distinguen de null; PATCH ausente no modifica, null solo si expresamente permitido. Límites de longitud, arrays y profundidad por esquema; normalizar Unicode sin alterar datos fiscales originales.

## 07. Flujos transaccionales
### 07.1 Venta presencial
POST orders crea borrador; PATCH actualiza versión; confirm bloquea pedido y saldos en orden global, congela precios/recetas/impuestos, reserva stock y asigna folio. Si no hay disponibilidad devuelve 409 sin efectos parciales. Pago efectivo valida caja abierta y registra captura, asignación y movimiento en una transacción. Pago externo crea intención antes de llamar al proveedor; 202 no significa cobrado. KDS consume reserva una sola vez al iniciar preparación según regla de producto; fulfill reconoce cumplimiento. Factura independiente del estado de pago y preparación. Cancelación libera reservas no consumidas; consumo real permanece y se concilia mediante merma/recuperación.
### 07.2 Devolución
Bloquear pago y devoluciones pendientes; máximo = capturado menos devoluciones confirmadas y reservadas. Validar moneda, aprobación y razón. Crear intención y reservar importe; confirmación externa produce reversión contable y movimiento correspondiente. Timeout conserva estado incierto, consulta proveedor; no crear segundo reembolso. No reincorporar ingredientes automáticamente.
### 07.3 Compra, producción y transferencia
Recepción valida pendiente por línea, lotes, caducidad y costo; entrada y obligación juntas. Producción registra consumo real, rendimiento y lote de salida, evita doble consumo. Transferencia despacha a tránsito y recibe parcialmente sin exceder pendiente; conserva valor y cantidad. Cada comando escribe auditoría y outbox en la misma transacción.
### 07.4 Caja y contabilidad
Cierre bloquea cobros concurrentes, calcula esperado por moneda, compara conteo y registra diferencia; no modifica histórico. Asiento publicado inmutable, corrección por reversión. Reportes usan motor financiero común; no recalculan costos históricos con catálogo actual.

## 08. Idempotencia y concurrencia
La clave de idempotencia es única por tenant, comando canónico y clave; el sujeto estable (p. ej. dispositivo para sincronización) se incorpora al scope solo cuando el contrato lo exige. El actor de sesión se audita, pero no crea un namespace nuevo para operaciones económicas. Revalidar autorización antes de devolver resultados; si no está autorizado, no revelar su existencia. Hash canónico de ruta, parámetros y payload inmutable, sin tokens ni metadatos de transporte. Igual clave y hash devuelve resultado previo; hash distinto: 409 IDEMPOTENCY_CONFLICT; en curso: 409 OPERATION_IN_PROGRESS. Persistir efectos y resultado atómicamente. Referencias económicas y PSP únicas independientemente del actor; expiración de caché no habilita repetir efectos. Ante estado externo incierto, conciliar antes de reintentar. Locks ordenados, reintentos limitados con misma clave; no mantener transacción abierta durante red externa. Sin last-write-wins. Retención general de 30 días propuesta.

## 09. Eventos, Realtime y webhooks
Sobre: eventId UUID, type, schemaVersion entero, tenantId, branchId nullable, aggregateId, aggregateVersion, occurredAt UTC, correlationId, payload. Eventos iniciales: order.confirmed, order.cancelled, fulfillment.started, fulfillment.ready, order.fulfilled, payment.captured, refund.completed, stock.moved, production.completed, purchase.received, cash.closed, invoice.issued, subscription.changed. Payload mínimo: IDs, estado y versión; importes solo en canales autorizados. No PII innecesaria ni secretos. Outbox transaccional, entrega al menos una vez, inbox deduplicado por consumidor, leases recuperables, DLQ y replay autorizado. Orden por agregado, no global; si hay salto consultar snapshot. Realtime es notificación, no fuente de verdad; reconectar y recuperar cambios con cursor.
Webhooks entrantes: verificar firma sobre bytes originales, timestamp según proveedor, cuenta vinculada a tenant, deduplicación por proveedor/cuenta/eventId. Persistir antes de acuse; procesar fuera de solicitud; consultar proveedor ante estado incierto. Webhooks salientes: HTTPS, destinos autorizados y controles SSRF, firma y timestamp, rotación, backoff y DLQ; no incluir secretos en payload. Contratos específicos pendientes de proveedor.

## 10. Sincronización offline
Batch propuesto máximo 50 operaciones y 1 MiB. Operation: operationId, deviceId, sequence, grantId, snapshotId, baseVersion, command, payload, createdAt, dependencies. Actor y tenant se verifican contra sesión y autorización offline emitida; no confiar en valores locales. Procesar orden topológico, rechazar ciclos y dependencias ajenas. Resultado por operación: acknowledged, conflict, rejected, pending_dependency; incluir code, serverVersion y referencia de conciliación cuando aplique. HTTP 200 para lote válido con resultados mixtos, 400 para estructura inválida, 401 para sesión inválida. Reintentar solo operaciones recuperables con misma clave. Efectivo provisional rechazado conserva expediente, no se pierde ni se reconoce automáticamente como venta válida. Offline máximo propuesto 8h; no tarjetas sin proveedor, CFDI, cambios de permisos, transferencias ni canjes globales. Cursor de cambios incluye tombstones y alcance; expiración 410 SYNC_RESET_REQUIRED obliga snapshot nuevo sin borrar cola local. Revocación offline no es instantánea; limitar datos y autorización local.

## 11. Límites, caché y operación
Propuestas iniciales: JSON 256 KiB, batch 1 MiB, máximo 100 líneas por pedido, 100 registros por página; exportaciones asíncronas; cuotas distribuidas por tenant/actor/IP y operación, ajustar mediante pruebas. 429 con Retry-After. Datos autenticados private/no-store; menú público cacheable con versión y purga al publicar; no cache compartida de información sensible. Timeout externo no implica fracaso. Logs estructurados con requestId, tenant, acción, duración y resultado, sin tokens ni cuerpos sensibles. Métricas p95, errores por código, lag outbox, conflictos, conciliaciones, cuotas y disponibilidad. SLO objetivo 99.9% sujeto a infraestructura. No devolver detalles de dependencias en health público.

## 12. OpenAPI 3.1 — ejemplo normativo parcial
El siguiente fragmento ilustra un contrato completo de confirmación. El archivo OpenAPI integral se generará y validará por fase; este fragmento no sustituye los esquemas restantes.

```yaml
openapi: 3.1.0
info:
  title: TAVORA API
  version: 1.0.0
servers:
  - url: /api/v1
paths:
  /orders/{id}/confirm:
    post:
      operationId: confirmOrder
      security:
        - sessionCookie: []
        - integrationToken: []
      parameters:
        - {name: id, in: path, required: true, schema: {type: string, format: uuid}}
        - {name: X-Tenant-Id, in: header, required: true, schema: {type: string, format: uuid}}
        - {name: Idempotency-Key, in: header, required: true, schema: {type: string, format: uuid}}
      requestBody:
        required: true
        content:
          application/json:
            schema:
              type: object
              additionalProperties: false
              required: [expectedVersion]
              properties:
                expectedVersion: {type: integer, minimum: 0}
      responses:
        '200':
          description: Confirmación persistida
          content:
            application/json:
              schema:
                type: object
                required: [orderId, status, version, requestId]
                properties:
                  orderId: {type: string, format: uuid}
                  status: {const: confirmed}
                  version: {type: integer, minimum: 1}
                  requestId: {type: string}
        '409':
          description: Conflicto de versión, stock o idempotencia
          content:
            application/json:
              schema: {$ref: '#/components/schemas/Error'}
        default:
          description: Error estructurado
          content:
            application/json:
              schema: {$ref: '#/components/schemas/Error'}
components:
  securitySchemes:
    sessionCookie: {type: apiKey, in: cookie, name: tavora_session}
    integrationToken: {type: http, scheme: bearer}
  schemas:
    Error:
      type: object
      required: [code, message, fieldErrors, requestId]
      properties:
        code: {type: string}
        message: {type: string}
        fieldErrors:
          type: array
          items:
            type: object
            required: [path, code]
            properties:
              path: {type: string}
              code: {type: string}
        requestId: {type: string}
```
Nombre de cookie ilustrativo; mecanismo real debe ajustarse al proveedor de identidad. La autorización de integración para confirmar pedidos depende de scope aprobado.

## 13. Pruebas de aceptación
- API-T001: Sin sesión devuelve 401. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T002: Tenant ajeno devuelve 404 sin revelar existencia. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T003: Sucursal ajena denegada. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T004: Permiso de lectura no permite escritura. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T005: Campo privilegiado adicional rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T006: CSRF inválido rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T007: Origen CORS no autorizado rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T008: Decimal inválido rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T009: Moneda incompatible rechazada. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T010: Cursor alterado rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T011: Cursor de otro tenant rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T012: Paginación estable sin duplicados en conjunto fijo. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T013: Misma clave y cuerpo devuelve resultado previo. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T014: Misma clave y cuerpo distinto devuelve 409. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T015: Dos confirmaciones compiten por última unidad: solo una acepta. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T016: Versión obsoleta no modifica agregado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T017: Fallo transaccional no deja outbox huérfano. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T018: Timeout de pago no duplica captura. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T019: Webhook firma inválida rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T020: Webhook repetido no duplica efecto. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T021: Webhook de cuenta ajena no afecta tenant. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T022: Eventos fuera de orden no retroceden estado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T023: Devoluciones concurrentes no exceden captura. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T024: Cierre concurrente no admite cobro posterior. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T025: Cancelación preparada no restaura ingredientes. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T026: Recepción parcial no excede pendiente. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T027: Transferencia conserva valor en tránsito. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T028: Asiento desbalanceado rechazado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T029: Período cerrado impide publicación. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T030: Menú público no expone costos. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T031: Exportación revalida permisos al descargar. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T032: CSV neutraliza fórmulas. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T033: Lote offline mixto conserva resultados individuales. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T034: Dependencia offline cíclica rechazada. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T035: Efectivo rechazado genera conciliación. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T036: Cursor offline expirado exige snapshot. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T037: Revocación impide nuevas operaciones online. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T038: Rate limit devuelve 429. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T039: Error no filtra secretos. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T040: Reporte coincide con libro financiero. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T041: Reintento de worker deduplicado. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T042: Cambio incompatible de contrato bloquea CI. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T043: Payload excesivo devuelve 413. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T044: IA no ejecuta mutación sin autorización. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.
- API-T045: Suscripción suspendida conserva historial. Evidencia: prueba automatizada con fixture aislado, respuesta HTTP y verificación de efectos persistidos cuando corresponda.

## 14. Versionado, entrega y decisiones pendientes
Cambios aditivos compatibles en v1; eliminación, cambio de tipo, semántica o requisito obligatorio nuevo exige versión mayor o migración acordada. Publicar changelog, período de transición y pruebas de consumidores. CI valida OpenAPI, ejemplos, tipos generados, contratos positivos/negativos, autorización y pruebas concurrentes; no habilitar endpoints incompletos. Cada FR conserva trazabilidad a ruta, permiso, servicio, tablas, evento y prueba. Fases según Master Prompt; primero infraestructura y auth, luego catálogo/POS, caja, KDS, inventario, finanzas, canales, fiscal, SaaS, offline y hardening. No simular proveedores en producción.
Pendientes: confirmar nombres definitivos de permisos, estados y campos opcionales contra diccionario físico; seleccionar PAC, pagos y delivery; aprobar cuotas, retención, política de versionado y mecanismo de sesión; completar OpenAPI integral, DTO de respuesta por ruta y contratos de proveedores. Las rutas nuevas son propuestas, no cambios ejecutados. No se han ejecutado pruebas de integración ni creado servicios. Referencias para validación: https://spec.openapis.org/oas/v3.1.0 ; https://www.rfc-editor.org/rfc/rfc9110 ; https://owasp.org/www-project-api-security/ .

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H02/H04/H06: aplicar el scope canónico de §08. Antes de publicar cada ruta, completar OpenAPI 3.1 con esquemas, permisos, errores, ejemplos y pruebas contractuales. Para offline, formalizar concesión, bootstrap/snapshot, batch, feed y conciliación; no se asignan rutas nuevas hasta aprobar contrato. Escritura offline deshabilitada hasta certificación.
