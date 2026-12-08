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
