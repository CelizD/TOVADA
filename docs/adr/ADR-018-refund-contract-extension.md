# ADR-018 — Extensión del contrato de devoluciones de efectivo

- ID: ADR-018
- Fecha: 2026-12-09
- Estado: **approved (provisional)**. El propietario aprobó el contrato en la sesión de trabajo del 2026-12-09 «por ahora». Falta la aprobación del técnico y actualizar la API Specification.
- Aprobador: propietario (provisional, 2026-12-09); técnico (pendiente)
- Relacionados: API Specification §05, BRD-041/042/044, SECX-061/062, FE-042/094, ADR-008, ADR-009, ADR-011

## Contexto
La API Specification v1.1 §05 define `POST /payments/{id}/refunds` (con `approvalId` cuando aplique) y `GET /refunds/{id}`. La implementación de RD-07.03 separa solicitud, decisión y entrega para cumplir la segregación solicitante/aprobador (FE-094) y el step-up MFA de aprobar y entregar (SECX-031/062), lo que la tabla no contempla.

## Alternativas
1. Un solo `POST` con `approvalId` previo: exige un recurso de aprobación aparte y no aclara quién entrega el efectivo ni de qué caja.
2. Extender el contrato con comandos explícitos sobre la devolución (elegida).
3. Aprobación y entrega en la misma llamada: impide separar permisos y MFA de aprobar y de entregar.

## Decisión
- Se conservan `POST /payments/{id}/refunds` (sin `approvalId`; entrada `amount`, `currency`, `reason`, `lines?`; la clave de idempotencia identifica la operación) y `GET /refunds/{id}`.
- Se añaden `POST /refunds/{id}/decision` (`expectedVersion`, `decision: approve|reject`, `note?`, permiso `refunds.approve`, MFA), `POST /refunds/{id}/execute` (`expectedVersion`, `cashSessionId`, permiso `refunds.execute`, MFA) y `POST /refunds/{id}/cancel` (`expectedVersion`; solicitante o `refunds.approve`).
- Toda devolución requiere aprobación salvo política aprobada y vigente en tabla paramétrica; solicitante y aprobador deben ser distintos.
- Solo efectivo, misma moneda del pago, sin reembolsos FX; sin reposición de inventario ni asientos (RD-07.04, fase 10).
- Importes como cadenas decimales de dos posiciones; versiones enteras; errores canónicos (`REFUND_LIMIT`, `VERSION_CONFLICT`, `IDEMPOTENCY_CONFLICT`, `INVALID_STATE`, `FORBIDDEN`).

## Consecuencias
- El contrato OpenAPI parcial `docs/api/orders-v1.openapi.yaml` ya documenta las cinco rutas; la API Specification debe actualizarse cuando este ADR se apruebe.
- Un propietario único no puede aprobar su propia solicitud (decisión abierta, abajo).

## Riesgos y decisiones abiertas
- Propietario único bloqueado; reembolsabilidad de propinas (`cash_payments` no las separa); residuos de redondeo (ADR-005); vencimiento de reservas de solicitudes sin resolver (requiere política paramétrica y migración); proveedor (ADR-011).
- Las reservas de `requested`/`approved` no vencen; cualquier aprobador puede cancelarlas.

## Evidencia
Pruebas SQL y de concurrencia (PR #10), contrato y E2E (PR #11), interfaz POS (PR #12), conciliación con doble de pruebas (PR #13); ver `docs/progress/phase-07-refunds.md`.
