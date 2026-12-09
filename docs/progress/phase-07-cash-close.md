# Fase 07 / RD-07.04 — Cierre de turno de caja (corte A: SQL)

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
