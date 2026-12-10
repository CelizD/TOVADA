# Fase 10 / RD-10.01 — Almacenes, artículos, lotes y unidades

- Fecha UTC: 2026-12-09
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` en `224d34e`
- Commit final: ver el historial de la rama (no se cita un SHA que aún no existe)
- Estado normativo: **implementing** (corte 1 de 4). Nada está `verified`: faltan CI y aceptación; los cortes 2 a 4 no existen.
- Alcance: FR-14, FR-15, FR-17; AT-15, AT-17 y AT-X15 (parcial, solo disponibilidad); BRD-052, BRD-054, BRD-055, BRD-059; SECX-019. Decisiones en [ADR-022](../adr/ADR-022-inventory-administration-and-ledger.md).
- Documentos leídos: AGENTS.md, Roadmap fase 10, MS FR-14/15/17 y AT, Business Rules §5, Financial Engine FE-022/026, Security SECX-019/064 y Testing §13 (casos AT). Database, API y UI no se releyeron completos: lo que dependa de ellos queda por confirmar.

## Qué se construyó
- **Base de datos** (`supabase/migrations/20261209190000_inventory_administration.sql`): permisos `warehouses.manage` y `stock.manage`; unidades g, kg, ml y l; columnas de versión y responsable; `inventory.stock_limits` y recibos de idempotencia; rol restringido `tavora_inventory_writer` con permisos por columna; comandos para crear, renombrar y archivar almacenes, crear y archivar artículos, crear lotes y cambiar su estado con motivo, abrir saldos en cero y fijar mínimo y máximo; lecturas de almacenes, artículos, lotes y saldos con disponibilidad derivada; conversión de unidades dentro de una dimensión.
- **API** `/api/v1/inventory/*` (almacenes, artículos, lotes, saldos y límites) con Zod en entrada y salida, `Idempotency-Key`, verificación de origen y errores canónicos. OpenAPI ampliado (57 rutas).
- **Sin pantalla** en este corte: la interfaz de inventario se hará con los cortes de movimientos y conciliación para no entregar una pantalla que no puede mostrar existencias reales.

## Verificación (local, PostgreSQL 16 desechable)
| Comando | Resultado |
|---|---|
| `psql … -f tests/security/phase10-inventory.sql` | pasa: aislamiento de dos empresas, idempotencia, versiones, conversiones válidas e inválidas, archivado bloqueado con existencias, estados de lote con motivo y auditoría, disponibilidad cero para lote en cuarentena o vencido, paginación, lector sin permisos de escritura y mínimo privilegio del rol |
| suites SQL de fases 06, 08 y 09 | pasan sin regresión |
| `pnpm lint`, `pnpm typecheck`, `pnpm test` | pasan (94 pruebas Vitest, 6 nuevas de contratos de inventario) |
| `scripts/check-phase02-supabase.sh` completo | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI |
| Carrera de archivado contra movimientos | **NO EJECUTADO**: los movimientos llegan en el corte 2 |
| E2E Playwright | **NO EJECUTADO**: este corte no tiene pantalla |

## Migraciones por ambiente
Ninguna aplicada a un ambiente remoto. Solo la base local desechable; compatible hacia atrás (columnas con valor por defecto, tablas, funciones y permisos nuevos; reemplaza la función de permisos del propietario).

## Riesgos y bloqueos
- Sin movimientos no hay existencias reales: las pruebas plantan cantidades como dueño de la tabla.
- La fecha local de vencimiento no considera el corte del día comercial.
- Ubicaciones, restricciones de acceso y responsables con permisos propios están diferidos.

## Siguiente
Corte 2 (RD-10.02): libro `stock_movements`, entradas, salidas y ajustes, movimiento de apertura, y consumo real desde el KDS. Requiere confirmar las decisiones 5 y 6 de ADR-022.
