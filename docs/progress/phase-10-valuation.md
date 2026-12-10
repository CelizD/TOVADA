# Fase 10 / RD-10.03 — Valoración por promedio ponderado y salida FEFO por artículo

- Fecha UTC: 2026-12-10
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` tras el PR #23
- Commit final: ver el historial de la rama (no se cita un SHA que aún no existe)
- Estado normativo: **implementing** (corte 3 de 4). Nada está `verified`: faltan CI y aceptación; el corte 4 no existe.
- Alcance: FR-14; BRD-052 (FEFO), BRD-056; FE-022 (promedio ponderado, residuo en la última salida); SECX-019. Decisión 7 de [ADR-022](../adr/ADR-022-inventory-administration-and-ledger.md), confirmada por el propietario el 2026-12-10 («Confirmo»).
- Documentos leídos: AGENTS.md, ADR-022, la migración del libro (corte 2) y las de reserva FEFO de la fase 06. Financial Engine, Database y Testing completos no se releyeron.

## Qué se construyó (`supabase/migrations/20261210120000_inventory_valuation.sql`)

- **Valoración** `inventory.stock_valuations` por almacén y artículo: cantidad total, cantidad con costo conocido y valor (8 decimales). Una entrada con costo suma valor; una entrada sin costo suma solo cantidad. Una salida o consumo retira el costo promedio (`valor / cantidad con costo`) y la parte proporcional de unidades con costo; la última salida absorbe el residuo y deja el valor en cero exacto. Las unidades sin costo conocido nunca se muestran como costo cero.
- **Libro:** columna nueva `cost_total` en cada movimiento (valor movido; nulo si no se registró). Las salidas y el consumo del KDS ahora registran el costo promedio cuando existe. Los movimientos anteriores conservan su costo desconocido (el libro es inmutable).
- **Relleno:** la migración reproduce el libro existente, en orden, sobre la valoración y falla en voz alta si la cantidad valorada no coincide con los saldos.
- **Salida FEFO por artículo** (`issue_stock_fefo`): toma primero el lote que vence antes entre los activos y vigentes, sin reservado ni cuarentena; todo o nada, idempotente, auditada, evento `stock.moved` sin costos.
- **Orden de candados:** reservas, saldos por id y valoraciones por almacén y artículo, siempre en ese orden; el consumo del KDS ahora bloquea todo antes de registrar.
- **Lecturas:** `list_stock_valuation` (cursor compuesto) y `valuation_check` (compara cantidad valorada con la suma de saldos); `list_stock_movements` añade `costTotal`.
- **API:** `POST /api/v1/inventory/movements/fefo-issues`, `GET /valuation`, `GET /valuation-check`; OpenAPI de 64 rutas.

## Verificación (local, PostgreSQL 16 desechable)

| Comando                                                                                                                                                                 | Resultado                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `psql … -f tests/security/phase10-valuation.sql`                                                                                                                        | pasa: promedio 6 con 10@5 y 10@7; salida al costo promedio; entrada sin costo que no diluye el promedio; salida proporcional; residuo exacto en la última salida; costo desconocido sin mostrarse como cero; FEFO en orden (SOON, luego OK), sin lote vencido ni en cuarentena; todo o nada; repetición idéntica y conflicto con otro payload; paginación; consistencia con saldos y libro; costos fuera de eventos y auditoría; aislamiento y mínimos privilegios |
| `phase10-ledger.sql`, `phase10-inventory.sql`, `phase09-kitchen.sql`, `phase06-pos-confirm.sql`, `phase06-pos-lots.sql`, `phase06-pos-recipe.sql`, `phase08-dining.sql` | pasan                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| `scripts/check-phase10-valuation-race.sh`                                                                                                                               | pasa: cuatro transacciones por dos unidades dejan exactamente dos salidas FEFO y dos rechazos; valor en cero y valoración consistente                                                                                                                                                                                                                                                                                                                              |
| `scripts/check-phase10-ledger-race.sh`, `scripts/check-phase09-kitchen-race.sh`                                                                                         | pasan                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| `pnpm lint`, `pnpm typecheck`, `pnpm test`                                                                                                                              | pasan (98 pruebas Vitest)                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| `scripts/check-phase02-supabase.sh` completo                                                                                                                            | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI                                                                                                                                                                                                                                                                                                                                                                                                |
| E2E Playwright con axe                                                                                                                                                  | **NO EJECUTADO** localmente (solo CI); este corte no agrega pantalla                                                                                                                                                                                                                                                                                                                                                                                               |
| Interbloqueo entre cocina y salida FEFO bajo carga mixta                                                                                                                | **NO EJECUTADO**: solo se razonó el orden de candados; no hay prueba de carrera que combine ambos                                                                                                                                                                                                                                                                                                                                                                  |

## Cambios en pruebas anteriores

- `phase09-kitchen.sql`: el fixture que inserta saldos directamente ahora inserta también su valoración (una fila por saldo sembrado).
- `phase10-ledger.sql`: ya no exige costo nulo en toda salida; exige que un movimiento con costo desconocido nunca muestre un costo numérico.

## Migraciones por ambiente

Ninguna aplicada a un ambiente remoto. Solo bases locales desechables.

## Riesgos y bloqueos

- La valoración no es contable: no hay asientos hasta la fase 13 y el contador no ha validado el método de redondeo (8 decimales por movimiento) ni la regla de unidades sin costo.
- Si la proyección de valoración quedara por detrás de los saldos, el movimiento se registra con costo desconocido y la valoración se vacía para ese artículo; `valuation_check` lo informa. Se eligió no detener la cocina; queda como decisión revisable.
- `list_stock_movements` y la valoración muestran costos a quien tenga `stock.read`; no se separó un permiso de costos.
- Con costos mezclados, el promedio se calcula solo sobre unidades con costo conocido; el valor puede subestimar el inventario real hasta conciliar los costos desconocidos.
- Sin conteos, ajustes con aprobación, mermas ni alertas de caducidad todavía (corte 4). Decisión 8 de ADR-022 pendiente.

## Siguiente

Corte 4 (RD-10.04): conteos, ajustes con aprobación de otra persona, mermas, alertas de caducidad y reconstrucción. Requiere decisión 8 de ADR-022 y umbrales configurables por empresa.
