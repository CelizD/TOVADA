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

## Corte B: libro de asientos de caja
- Fecha UTC: 2026-12-09. Base: `main` en `85928b2`. Estado: implementing. [ADR-019](../adr/ADR-019-cash-ledger-postings-and-fx.md) aprobado provisionalmente por el propietario; **validación del contador pendiente**: no usar con datos reales ni certificar tratamiento contable o fiscal.
- Migración `20261209133000_cash_ledger.sql` (rol `tavora_ledger_writer`): `finance.accounts` (plan de cuentas por defecto de FE-030 más 1105, sembrado en el primer uso y editable por datos), `accounting_periods`, `exchange_rates`, `ledgered_cash_sessions`, `journal_entries`, `journal_lines`. Asientos de dos líneas por moneda, inmutables, con una línea positiva por lado y balance verificado al confirmar; identidad única por tenant, origen y tipo de publicación.
- Publicación por disparadores `AFTER INSERT` sobre apertura, movimientos y cierres de caja: en la misma transacción del hecho (si el asiento falla, la operación de caja se revierte). Plantillas: apertura 1100/1105; cobro 1100/2120; devolución 2120/1100; retiro e ingreso 1105/1100 y 1100/1105; diferencia 6130; devolución del efectivo contado a 1105.
- Desviaciones documentadas del ADR-019: el reconocimiento de venta (2120 a 4100) queda para la fase con cumplimiento (no existe hecho de cumplimiento todavía), por lo que las devoluciones descuentan 2120; propinas no se separan (los pagos no las distinguen); sin revaluación de USD.
- Tasa de cambio manual: `api.record_exchange_rate` / `api.current_exchange_rates`, permiso `finance.post` (los propietarios lo reciben), vigencia de hasta 7 días, fuente obligatoria, auditoría, inmutable. Sin tasa vigente, abrir turno o registrar movimientos con importe en una moneda distinta de la base falla con `ledger_fx_rate_required` (409 `INVALID_STATE`). Un periodo cerrado rechaza el hecho (`ledger_period_closed`). Un turno sin apertura publicada nunca se publica a medias.
- API: `GET/POST /api/v1/exchange-rates` y OpenAPI; panel «Tasa de cambio USD» en el POS.
- Pruebas: `tests/security/phase07-cash-ledger.sql` (vector E2E-04 y USD a 18.5, balance, cajón en cero tras el cierre, reintentos sin duplicar, sin tasa o tasa vencida, periodo cerrado, inmutabilidad, aislamiento entre tenants, privilegios y propietarios; cuatro mutaciones la hacen fallar); aserciones del libro en `scripts/check-phase07-close-race.sh`; las pruebas de caja existentes registran la tasa por la ruta real; `tests/unit/exchange-rate.test.ts`; E2E ampliado.
- Local (PostgreSQL 16 con `auth` simulado, 34 migraciones desde cero): las suites SQL de fase 05 a 07 y las cuatro carreras pasan. Cinco suites antiguas no corren en este arnés (`restore-isolation`, `phase04-onboarding-rollback`, `phase04-configuration-audit`, `phase03-audit`, `core-rls`) y fallan igual sin la migración nueva; las ejecuta el CI.
- NO EJECUTADO: E2E de Playwright, Supabase real y CI.
- Abierto: validación del contador, MFA para registrar tasas, reconocimiento de venta al cumplir, propinas, reversión de asientos (la estructura `reversal_of` existe sin función), cierre de periodos y reportes del libro.

### Corte C (2026-12-09): umbral de motivo y conciliación

Migración `20261209150000_cash_close_policy_and_reconciliation.sql`; prueba `tests/security/phase07-cash-close.sql` (bloque final); rutas `PUT/GET /api/v1/cash-close-policies` y `GET /api/v1/cash-reconciliation`; `tests/unit/cash-reconciliation.test.ts`.

- **Umbral de motivo:** `sales.set_cash_close_policy` (finance.post, auditado como `cash.close_policy`, idempotente por contenido). Sin política, toda diferencia exige motivo (comportamiento previo conservado).
- **Conciliación:** `finance.cash_reconciliation` compara, por turno y moneda, apertura + movimientos del subledger con la cuenta 1100 (finance.read). Un turno cerrado debe quedar en cero (el cierre vacía 1100); la prueba simula una deriva y comprueba que se marca.
- **Permiso `cash.close` para cajeros:** es asignación de rol por administración (el permiso ya existe y el propietario lo recibe); no se concede por defecto a cajeros. Pendiente de decisión del propietario.
- **No hay UI** para umbral ni conciliación todavía: solo API. **No ejecutado:** CI y E2E.

### Interfaz de umbral y conciliación (2026-12-09)

Panel «Control de caja» en el POS (`apps/web/src/app/pos/cash-control-panel.tsx`, montado por `cash-shift-section.tsx`): muestra el umbral de motivo por moneda, permite fijarlo con finance.post (PUT idempotente por contenido) y lista la conciliación subcuenta/libro con aviso de discrepancias (finance.read). Oculto sin permisos. Estados: sin umbral, sin turnos, discrepancia, error, sin conexión (botón deshabilitado). E2E de contrato y pantalla con axe añadido en `tests/e2e/pos-cart.spec.ts`; solo CI puede ejecutarlo.
