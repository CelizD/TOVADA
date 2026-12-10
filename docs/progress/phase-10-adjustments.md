# Fase 10 / RD-10.04 — Conteos, ajustes y mermas con aprobación, alertas y conciliación

- Fecha UTC: 2026-12-10
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` tras el PR #24
- Commit final: ver el historial de la rama (no se cita un SHA que aún no existe)
- Estado normativo: **implementing** (último corte de la fase 10). Nada está `verified`: faltan CI y aceptación; no hay pantalla de inventario.
- Alcance: FR-14; AT-14, AT-17; BRD-052, BRD-056, BRD-059; SECX-019, SECX-064. Decisión 8 de [ADR-022](../adr/ADR-022-inventory-administration-and-ledger.md), aprobada por el propietario el 2026-12-10 («si hazlo»).
- Documentos leídos: AGENTS.md, ADR-022 y las migraciones de los cortes 1 a 3. Business Rules, Security y Testing completos no se releyeron.

## Qué se construyó (`supabase/migrations/20261210140000_inventory_adjustments.sql`)
- **Permisos nuevos** `stock.adjust` (contar, solicitar ajustes y mermas) y `stock.approve` (aprobar o rechazar); el propietario recibe ambos.
- **Política por empresa** (`stock_policies`): umbral de aprobación automática en dinero (0 por defecto: todo espera) y días de alerta de caducidad (7 por defecto, de 1 a 90). Versionada; requiere `stock.manage`.
- **Ajustes y mermas** (`stock_adjustments`): una solicitud nunca cambia el saldo por sí sola. Se aplica solo cuando la aprueba una persona distinta de quien la pidió (el `CHECK` de la tabla lo impone) o, si su valor es conocido y no supera un umbral positivo, de inmediato como automática. Sin costo conocido siempre espera. Al aprobar se registra un movimiento `adjustment` o `waste` en el libro; las decididas no se reescriben ni se borran. Una merma puede descartar un lote vencido o en cuarentena; ningún ajuste deja menos que lo reservado o en cuarentena.
- **Conteos** (`stock_counts`, `stock_count_lines`): se abre uno por almacén con la cantidad esperada de cada saldo, se registra lo contado y al cerrar cada diferencia se vuelve una solicitud. Un ajuste de conteo solo vale mientras el saldo siga como se contó (`inventory_count_stale`).
- **Alertas de caducidad:** lotes con existencias vencidos o por vencer en la ventana de la empresa; el disponible de uno vencido es cero.
- **Conciliación:** un solo informe con la comparación de saldos contra el libro, de la valoración contra los saldos y las solicitudes pendientes; no corrige nada.
- **Libro:** los tipos `adjustment` y `waste` y el origen `adjustment` entran al libro inmutable.
- **API** bajo `/api/v1/inventory`: `policy`, `adjustments`, `adjustments/{id}/decision`, `counts`, `counts/{id}`, `counts/{id}/lines`, `counts/{id}/close`, `expiry-alerts`, `reconciliation`; OpenAPI de 73 rutas. Sin pantalla.

## Verificación (local, PostgreSQL 16 desechable)
| Comando | Resultado |
|---|---|
| `psql … -f tests/security/phase10-adjustments.sql` | pasa: aislamiento entre empresas; política con versión y validación; solicitud pendiente sin efecto en el saldo; repetición idéntica y conflicto de idempotencia; quien solicita no puede decidir; aprobación por otra persona con movimiento al costo promedio; rechazo con motivo sin mover stock; aplicación automática bajo el umbral y espera sin costo o sobre el umbral; merma de un lote vencido; aprobación que falla por falta de saldo y deja la solicitud pendiente; conteo (instantánea, uno abierto por almacén, cierre con diferencias, conteo viejo rechazado); alertas de caducidad y su ventana; conciliación; filas decididas inmutables; eventos y auditoría sin valores; mínimos privilegios |
| `scripts/check-phase10-adjustments-race.sh` (3 corridas) | pasa: dos mermas automáticas por la última unidad dejan una aplicada y la otra pendiente, saldo y valor en cero; la misma operación enviada dos veces tiene un solo efecto |
| `phase10-valuation.sql`, `phase10-ledger.sql`, `phase10-inventory.sql`, `phase09-kitchen.sql`, `phase06-pos-confirm.sql`, `phase06-pos-lots.sql`, `phase06-pos-recipe.sql`, `phase08-dining.sql` | pasan |
| carreras `check-phase10-valuation-race.sh`, `check-phase10-ledger-race.sh`, `check-phase09-kitchen-race.sh` | pasan |
| `pnpm lint`, `pnpm typecheck`, `pnpm test` | pasan (100 pruebas Vitest) |
| `scripts/check-phase02-supabase.sh` completo | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI |
| E2E Playwright con axe | **NO EJECUTADO** localmente (solo CI); este corte no agrega pantalla |
| Migración como `postgres` sin superusuario | **NO EJECUTADO** localmente (mi base es superusuario); la migración concede la membresía del rol escritor al inicio, como en los cortes 2 y 3 |
| Aprobación concurrente por dos aprobadores | **NO EJECUTADO**: la carrera cubre solicitudes automáticas; el bloqueo de la fila de la solicitud se probó solo en serie |

## Defecto encontrado y corregido durante el corte
La carrera detectó un interbloqueo real: insertar la solicitud toma un candado de clave sobre el saldo y luego se pedía el candado de actualización; dos solicitudes simultáneas se esperaban entre sí. La solicitud ahora bloquea almacén, artículo y saldo antes de insertar.

## Cambios en pruebas anteriores
- `tests/unit/inventory-api.test.ts`: el contrato genérico ya no exige rechazar el cuerpo vacío en un comando cuyo contrato es un cuerpo vacío (`closeStockCount`); `adjustment` deja de ser un tipo de movimiento inválido.

## Migraciones por ambiente
Ninguna aplicada a un ambiente remoto. Solo bases locales desechables.

## Riesgos y bloqueos
- Los umbrales son una propuesta; con cero (por defecto) toda solicitud espera a otra persona, lo que puede ser lento en una sucursal con una sola persona con permisos.
- La aplicación automática no exige dos personas por diseño; el umbral y el costo promedio de ese momento determinan qué entra. Un costo promedio erróneo puede dejar pasar mermas mayores a lo previsto.
- Un conteo se vuelve viejo si el saldo se mueve entre contar y aprobar; hay que repetirlo. Con mucha rotación en la sucursal esto será frecuente.
- Al aprobar una merma sobre un lote vencido el valor estimado usa el promedio del artículo, no el costo del lote.
- Las solicitudes pendientes no caducan ni avisan: faltan notificaciones y una pantalla de bandeja.
- No hay lista de conteos (solo consulta por id), ni cancelación de conteos o de solicitudes.
- Los costos los ve quien tenga `stock.read` o aprobar; no hay permiso de costos separado.
- Los valores no son contables hasta la fase 13 y la validación del contador.

## Fase 10 en conjunto
Los cuatro cortes están implementados. La fase **no está aceptada**: falta pantalla de inventario, CI de este corte, la prueba de carga/p95 del libro, el piloto con datos reales y la validación del contador. Decisiones 1 a 4 de ADR-022 siguen propuestas.

## Siguiente
Cierre de la fase 10 (pantalla de inventario y bandeja de aprobaciones) o fase 11 (recetas, producción y mermas) según decida el propietario; ninguna se ejecuta sin su orden.
