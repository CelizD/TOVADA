# Fase 07 / RD-07.03 — Devoluciones de efectivo (corte 1: SQL y reglas)

- Fecha UTC: 2026-12-08
- Rama y commit base: `ccr-f5e32433-j9qjqt`, `2c1b667` (main)
- Commit final: ver historial de la rama (no se cita SHA aquí)
- Estado normativo: implementing (parcial; corte 1 de 5). Sin producción ni reembolsos reales.
- Alcance: BRD-041/042/043/044, BR-05, FE-042/094, SECX-031/061/062/083, AT-X07, TF-10/11, FT-19/20.
- Documentos leídos: Master Spec, Business Rules, Security, Financial Engine, Database, Testing, Roadmap (secciones de devoluciones y caja).

## Entregado (solo base de datos)
Migración incremental `20261207133000_cash_refunds.sql`: solicitud, decisión (aprobar/rechazar), cancelación y ejecución de devolución en efectivo; funciones `sales.*` SECURITY DEFINER con propietario de rol de escritura restringido y envoltorios `api.*` SECURITY INVOKER.

- Toda devolución requiere aprobación salvo política aprobada y vigente en tabla paramétrica (sin valores fijos en código).
- Importe obligatorio; líneas opcionales calculadas desde el snapshot congelado de `order_lines` (últimas unidades absorben el residuo; impuesto por redondeo a 2 decimales).
- Límite reembolsable con reservas bajo bloqueo; rechazo y cancelación liberan la reserva.
- Separación de funciones (solicitante ≠ aprobador), MFA AAL2 en aprobar/ejecutar, idempotencia por (tenant, operación) con hash y recibos, auditoría append-only, outbox y movimiento de caja negativo en turno abierto de la misma moneda.
- Sin reembolsos FX, sin reposición de inventario, sin asientos (RD-07.04), sin CFDI, sin proveedor.

## Pruebas
- `tests/security/phase07-cash-refunds.sql` y `scripts/check-phase07-refund-race.sh` (+ fixture), conectados a `scripts/check-phase02-supabase.sh`.
- Ejecución local: PostgreSQL 16 desechable con esquema `auth` simulado (stub) y 30 migraciones reproducidas desde cero: ambas pruebas rc=0; pruebas de mutación confirmaron que las aserciones detectan regresiones.
- NO EJECUTADO: Supabase real aislado ni CI (las pruebas con MFA AAL2 reales dependen del runner). Pendiente de CI tras abrir PR.

## Decisiones abiertas
Reembolsabilidad de propinas (cash_payments no la separa), bloqueo por propietario único (solicitante ≠ aprobador), política de residuos de redondeo (ADR-005), proveedor (ADR-011). Rutas approve/execute requieren aprobación de contrato en el corte 2.

## Próximo
Corte 2: HTTP `/api/v1/payments/{id}/refunds`, OpenAPI y E2E. Luego UI POS, consulta de estados inciertos y cierre documental.

## Corte 2: HTTP, OpenAPI y E2E (RD-07.03)
- Fecha UTC: 2026-12-08. Base: `main` `7521e8e` (PR #10, CI aprobado).
- Contrato aprobado por el propietario: rutas `decision`, `execute` y `cancel` como extensión de la especificación; `approvalId` se omite (la aprobación se liga al `refundId`). Desviación a registrar en la API Specification al cerrar la fase.
- Rutas: `POST /api/v1/payments/{id}/refunds`, `GET /api/v1/refunds/{id}`, `POST /api/v1/refunds/{id}/decision|execute|cancel`. Todas validan sucursal, permiso (`refunds.request|approve|execute`), `Origin`, `Idempotency-Key` y JSON estricto; el GET exige acceso a devoluciones en SQL. La moneda se contrasta con el pago antes de mutar.
- Errores: `REFUND_LIMIT`, `FORBIDDEN` (incluye MFA y autoaprobación), `VERSION_CONFLICT`, `IDEMPOTENCY_CONFLICT`, `INVALID_STATE`, `NOT_FOUND`, `VALIDATION_FAILED`. `APPROVAL_REQUIRED` queda sin uso.
- Archivos: `apps/web/src/lib/order-refund.ts`, `refunds-api.ts`, cinco `route.ts`, `orders-api.ts` (exporta helpers; `authorize` admite permiso nulo para lecturas), `docs/api/orders-v1.openapi.yaml`, `tests/unit/order-refund.test.ts`, `tests/e2e/pos-cart.spec.ts`.
- Ejecutado localmente: `pnpm lint`, `pnpm typecheck`, `pnpm test` (46 pruebas), `pnpm format:check` y `pnpm build` aprobados (Node 22.23.5).
- NO EJECUTADO: E2E (requiere Next + Supabase) y SQL en Supabase real; pendientes de CI. El E2E cubre solicitud, replay, conflicto, límite, detalle, cancelación y la negativa de aprobar/ejecutar con sesión AAL1; el camino feliz con AAL2 solo está cubierto en SQL.
- Sin migraciones nuevas. Sin producción ni reembolsos reales.
- Siguiente: corte 3 (UI POS).
