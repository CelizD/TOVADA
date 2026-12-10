# Fase 10 / RD-10.02 — Libro de movimientos, entradas, salidas y consumo real

- Fecha UTC: 2026-12-10
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` en `5800019`
- Commit final: ver el historial de la rama (no se cita un SHA que aún no existe)
- Estado normativo: **implementing** (corte 2 de 4). Nada está `verified`: faltan CI y aceptación; los cortes 3 y 4 no existen.
- Alcance: FR-14; AT-14 y AT-X04 (última unidad), AT-17 y AT-X15 (lote no disponible); BRD-052, BRD-053, BRD-056, BRD-027; SECX-019 y SECX-064. Decisiones 5 y 6 de [ADR-022](../adr/ADR-022-inventory-administration-and-ledger.md), aprobadas expresamente por el propietario el 2026-12-10.
- Documentos leídos: AGENTS.md, Roadmap fase 10, MS FR-14 y AT, Business Rules §3 y §5, Financial Engine FE-022, Security SECX-019/064 y la migración de cocina de la fase 09. Database, API y Testing completos no se releyeron.

## Qué se construyó
- **Libro** `inventory.stock_movements` (`supabase/migrations/20261210100000_inventory_ledger.sql`): inmutable (sin UPDATE, DELETE ni TRUNCATE, ni para el dueño de la tabla), con delta distinto de cero, signo según el tipo (`opening`, `receipt`, `issue`, `consumption`), saldo posterior, origen, motivo y costo con bandera de costo conocido. Un disparador rechaza todo movimiento cuyo saldo posterior no coincida con el saldo real, y un índice único impide consumir dos veces la misma línea.
- **Comandos:** `receive_stock` (entrada manual, costo opcional) e `issue_stock` (salida con motivo; nunca deja saldo negativo, no toma stock reservado y rechaza lotes en cuarentena, retirados o vencidos). Idempotentes, auditados y con evento `stock.moved` en el outbox sin costos. Permiso nuevo `stock.move` (el propietario lo recibe).
- **Consumo real del KDS:** el primer inicio de un ticket ya no solo marca `consumed_qty`: genera movimientos de consumo y descuenta del saldo físico y de lo reservado, en la misma transacción y con candados en orden de saldo. El rol de cocina ya no puede actualizar reservas.
- **Apertura (decisión 6):** la migración crea un movimiento `opening` por cada saldo existente con cantidad, con costo desconocido, y convierte en movimientos las reservas que la versión anterior solo había marcado como consumidas.
- **Verificación del libro:** `ledger_check` compara cada saldo con la suma de sus movimientos y reporta diferencias sin corregirlas (BRD-056).
- **API** `/api/v1/inventory/movements/receipts`, `/movements/issues`, `/movements` y `/ledger-check`; OpenAPI de 61 rutas.

## Verificación (local, PostgreSQL 16 desechable)
| Comando | Resultado |
|---|---|
| `psql … -f tests/security/phase10-ledger.sql` | pasa: aislamiento de dos empresas, idempotencia, validación decimal, salidas sin saldo negativo, reservas respetadas, lotes vencido, en cuarentena y retirado, inmutabilidad, saldo posterior verificado, lectura con paginación, costo desconocido sin mostrarse como cero, outbox y auditoría sin costos, lector sin escritura y mínimo privilegio |
| `psql … -f tests/security/phase10-inventory.sql` y suites de fases 06, 08 y 09 | pasan; la de fase 09 ahora comprueba que el consumo del KDS queda en el libro una sola vez |
| `scripts/check-phase10-ledger-race.sh` | pasa: dos transacciones independientes por la última unidad dejan exactamente una salida y un rechazo `inventory_insufficient_stock`; la misma operación enviada dos veces tiene un solo efecto |
| `scripts/check-phase09-kitchen-race.sh` | pasa |
| Migración con datos previos (base local aparte con saldos y una reserva ya consumida) | pasa: un `opening` por saldo con cantidad, un consumo por la reserva marcada, ninguno para el saldo en cero, saldo igual a la suma del libro |
| `pnpm lint`, `pnpm typecheck`, `pnpm test` | pasan (96 pruebas Vitest) |
| `scripts/check-phase02-supabase.sh` completo | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI |
| E2E Playwright con axe | **NO EJECUTADO** localmente (solo CI); este corte no agrega pantalla |

## Migraciones por ambiente
Ninguna aplicada a un ambiente remoto. Solo bases locales desechables. Compatible hacia atrás para la aplicación anterior salvo el rol de cocina, que pierde la escritura directa de reservas (la aplicación solo la usa por la función de transición).

## Riesgos y bloqueos
- Si el libro rechaza un consumo, la transición del ticket falla y la cocina no avanza; en condiciones normales no ocurre porque la reserva ya retiene el stock.
- Las políticas internas del rol de inventario solo exigen un miembro activo de la empresa: el control de permiso lo hace cada comando antes de tocar las tablas. Es una concesión para que el consumo de cocina (sin permisos de stock) use el mismo código; se revisará al cerrar la fase.
- El libro registra el costo pero no valora: el promedio ponderado es del corte 3. Los saldos anteriores quedan con costo desconocido hasta conciliar.
- Cancelar un pedido ya consumido no repone nada (BRD-029): eso es merma o recuperación autorizada del corte 4.
- Sin ajustes con aprobación, conteos ni mermas todavía (corte 4).

## Siguiente
Corte 3 (RD-10.03): FEFO físico en el consumo y promedio ponderado por artículo y almacén con el valor del libro como fuente (FE-022). Requiere confirmar la decisión 7 de ADR-022 y, para la valoración, la validación del contador.
