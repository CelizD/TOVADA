# Fase 07 / RD-07.04 — Cierre de turno de caja (corte A: SQL; corte A2: HTTP, UI y concurrencia)

- Fecha UTC: 2026-12-09
- Rama y commit base: `ccr-f5e32433-j9qjqt`, `c2831d6` (main)
- Commit final: ver historial de la rama (no se cita SHA aquí)
- Estado normativo: implementing (parcial; solo corte A, base de datos). Sin producción.
- Alcance: BRD-041..044, BR-05, FE-030/040, SECX-031/061/062/083, AT-X03/05/09, E2E-04, TF-12, BRD-049.
- Documentos leídos: Master Spec, Business Rules, Security, Financial Engine, Database, Testing, Roadmap (caja y cierre).

## Entregado (solo base de datos)
Migración incremental `20261208133000_cash_session_close.sql`:
- Permiso `cash.close` (incluido en el rol propietario, con respaldo para propietarios existentes).
- `sales.close_cash_session` (SECURITY DEFINER, propietario `tavora_cash_writer`) y envoltorios `api.close_cash_session` / `api.cash_session_closure` (INVOKER).
- Esperado = fondo inicial + suma de movimientos de caja por moneda; diferencia = contado − esperado; conteo por moneda (1–2) que debe coincidir con las monedas del fondo.
- Tabla `sales.cash_closures` inmutable y tabla paramétrica `sales.cash_close_policies` (umbral sin motivo, sin valores fijos en código).
- Cierre bajo bloqueo del turno (serializa con cobros, devoluciones y movimientos), versión esperada, idempotencia por (tenant, operación) con hash, outbox `cash.closed` sin importes, auditoría append-only con diferencias.
- Turno cerrado rechaza nuevas escrituras (`cash_session_closed`, PT409).

## Decisiones tomadas con valor conservador (pendientes de confirmación del usuario)
- Sin política vigente, toda diferencia distinta de cero exige motivo (BRD-049); el umbral aprobado se parametriza en `cash_close_policies`.
- Cierre ciego NO implementado: el cliente envía conteo y recibe esperado y diferencia en la respuesta.
- Sin libro de USD ni asientos contables en este corte (dependen de ADR de plan de cuentas y fuente FX; corte B).

## Pruebas
- `tests/security/phase07-cash-close.sql`, conectada a `scripts/check-phase02-supabase.sh`.
- Local: PostgreSQL 16 desechable con `auth` simulado y 32 migraciones desde cero. Las cuatro suites SQL de fase 07 (sesiones, pagos, devoluciones, cierre) rc=0. Cuatro mutaciones (umbral de motivo, fórmula de esperado, guarda de turno cerrado, validación de estado abierto) hacen fallar la prueba.
- NO EJECUTADO: Supabase real aislado ni CI; script de concurrencia cierre vs cobro (pendiente); HTTP, OpenAPI, UI y E2E (cortes posteriores).

## Próximo
Corte A HTTP/UI (apertura y cierre de turno), concurrencia cierre/cobro; corte B (asientos) bloqueado por aprobación del plan de cuentas (ADR-019); corte C (conciliación).

## Corte A2: concurrencia, HTTP y turno en el POS
- Fecha UTC: 2026-12-09. Base: `main` en `95d259d` (PR #15). Estado: implementing (parcial).
- Decisiones aprobadas por el usuario: (1) sin cierre ciego, el servidor devuelve esperado y diferencia tras el conteo; (2) política vacía, toda diferencia distinta de cero exige motivo; (3) la UI incluye apertura y cierre.
- Migración incremental `20261209120000_cash_shift_overview.sql`: `api.cash_shift_overview` (INVOKER) sobre `sales.cash_shift_overview` (DEFINER, propietario `tavora_cash_writer`); cajas activas con su turno abierto y saldos calculados por el servidor; visible con `cash.open` o `cash.close`; tres políticas de lectura adicionales para esos permisos.
- Rutas: `POST /api/v1/cash-sessions` (cash.open), `POST /api/v1/cash-sessions/{id}/close` (cash.close, `Idempotency-Key`, `expectedVersion`), `GET /api/v1/cash-sessions/{id}`. Origen verificado en escrituras, tenant oculto con 404, errores canónicos (409 `VERSION_CONFLICT` / `INVALID_STATE` / `IDEMPOTENCY_CONFLICT`, 422 `VALIDATION_FAILED`). OpenAPI actualizado.
- UI `/pos`: panel «Turno de caja» (abrir con fondo por moneda; cerrar con conteo por moneda, diferencia en vista previa, motivo obligatorio si hay diferencia, resultado confirmado por el servidor, recuperación de respuesta perdida con la misma clave, bloqueo sin conexión). El cierre definitivo nunca se hace offline.
- Pruebas: `tests/security/phase07-cash-shift-overview.sql`; `scripts/check-phase07-close-race.sh` (cobro sostiene el turno y el cierre pierde con `cash_version_conflict`; cierre sostiene el turno y el cobro es rechazado sin movimiento; reintento idéntico concurrente; cierre tardío rechazado; ningún movimiento posterior al cierre); `tests/unit/cash-session.test.ts` y `tests/unit/cash-shift-ui.test.ts`; E2E añadido a `tests/e2e/pos-cart.spec.ts` (403 por origen, 404 por tenant ajeno, 422, 409, motivo, respuesta perdida, cierre confirmado, reapertura y axe).
- Local (PostgreSQL 16 con `auth` simulado, 33 migraciones desde cero): overview rc=0; carrera rc=0 y, al quitar el `FOR UPDATE` del cierre, la carrera falla (rc=1); `pnpm -r typecheck`, `lint`, `format:check`, 66 pruebas unitarias y `pnpm build` (con las tres rutas nuevas) correctos.
- NO EJECUTADO: E2E de Playwright (requiere el stack de Supabase del CI), Supabase real y CI.
- Abierto: sin UI de configuración del umbral (`cash_close_policies`), sin asignación de `cash.close` a roles de cajero, cierre ciego, USD en libro y asientos (corte B, ADR del plan de cuentas), conciliación (corte C).

## Corte B: propuesta
[ADR-019](../adr/ADR-019-cash-ledger-postings-and-fx.md) (approved provisional por el propietario, 2026-12-09; validación del contador pendiente) fija las decisiones contables y de FX del corte B. Se implementa de forma configurable; no se usa con datos reales ni se certifica sin la validación del contador.
