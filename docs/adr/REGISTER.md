# Registro ADR v1.1 — aprobados como base de diseño

| ADR | Propuesta | Alternativa / motivo | Responsable de aprobación | Límite |
|---|---|---|---|---|
| 001 | Monolito modular Next.js/React/TS estricto, pnpm workspace | Microservicios: mayor complejidad inicial | Propietario + técnico | 01 |
| 002 | PostgreSQL/Supabase, ambientes aislados; versiones exactas tras verificar documentación | Self-hosted si residencia/costo exige | Técnico + propietario | 02 |
| 003 | Piloto administrado, worker durable independiente; Docker portable | VPS híbrido si presupuesto/control prima | Propietario + operaciones | 02/24 |
| 004 | MXN base por defecto, USD autorizado, es-MX/en-US, zona IANA por sucursal | Moneda única simplifica pero limita mercado | Producto + contador | 06 |
| 005 | Decimal exacto, importes API string, cantidad 6, costo 8, importe interno 6, FX 10 decimales propuestos | No usar float; verificar máximos y redondeo fiscal | Técnico + contador | 06 |
| 006 | Promedio ponderado para valoración, FEFO físico, snapshots inmutables | FIFO contable si revisión lo exige | Contador + producto | 06/10 |
| 007 | Reserva al confirmar, consumo al preparar/cumplir, ingreso al cumplimiento, reversión explícita | No confundir captura con ingreso | Contador + producto | 06 |
| 008 | REST /api/v1, OpenAPI 3.1, outbox durable, idempotencia transaccional | Realtime no sustituye persistencia | Técnico | 01 |
| 009 | RLS y FK compuestas, autorización central, MFA propietarios propuesto, mínimo privilegio | No confiar solo en UI o JWT obsoleto | Seguridad | 02/03 |
| 010 | Offline efectivo provisional, máximo 8h propuesto, apagado hasta cuotas y pruebas | Solo lectura si riesgo no aceptable | Producto + seguridad | 21 |
| 011 | PSP/PAC agnósticos, sandbox, no almacenar PAN/CVV, no asumir tasa fronteriza | Selección tras contratos y normativa | Propietario + fiscal | 07/18 |
| 012 | Piloto cafetería de mostrador, restaurante después; MVP con reportes, offline y seguridad certificados | Panadería requiere producción | Producto | 00 |
| 013 | Vitest, Playwright, pgTAP, fast-check; cobertura ramas 80% general/90% crítica propuesta | Ajuste justificado sin reducir invariantes | Técnico + QA | 01 |
| 014 | SLO 99.9%, RPO 15 min, RTO 4h como objetivos | Ajustar a presupuesto y evidencia | Operaciones | 24 |
| 015 | Paleta original, Inter, WCAG 2.2 AA objetivo | Revisar contraste y usabilidad | Producto + diseño | 01 |
| 016 | Retención por clase, backups cifrados, restauración ensayada | No fijar retención legal sin revisión | Legal + operaciones | 02/25 |
| 017 | Precios 349/699/1299 MXN preliminares, sin activación automática | Validar costos y mercado | Propietario | 20 |



Aprobación expresa del propietario en esta sesión: ADR-001 a ADR-017 como base de diseño, sujetas a validaciones pendientes. No equivale a certificación ni autorización de producción.

Aprobados provisionalmente por el propietario el 2026-12-09, pendientes de validación formal: [ADR-018](ADR-018-refund-contract-extension.md) (contrato de devoluciones de efectivo; falta técnico) y [ADR-019](ADR-019-cash-ledger-postings-and-fx.md) (asientos de caja, plan de cuentas operativo y fuente de FX; falta contador). No equivale a certificación contable ni fiscal.

Aprobado provisionalmente por el propietario el 2026-12-09, pendiente de validación operativa: [ADR-020](ADR-020-dining-tables-and-reservations.md) (mesas, sesiones de mesa, reservaciones, traslape con permiso y tolerancia de no-show). No equivale a aceptación de la fase 08.

Aprobado provisionalmente por el propietario el 2026-12-09, pendiente de validación operativa: [ADR-021](ADR-021-kitchen-display-system.md) (estaciones, tickets emitidos al confirmar, estados de preparación y consumo mínimo). No equivale a aceptación de la fase 09.

Propuesto el 2026-12-09, pendiente de aprobación expresa del propietario: [ADR-022](ADR-022-inventory-administration-and-ledger.md) (administración de inventario, libro de movimientos y valoración). El propietario aprobó el plan de la fase 10 y, expresamente y de forma provisional el 2026-12-10, las decisiones 5 y 6 (libro y saldo inicial), la 7 (valoración) y la 8 (conteos, ajustes y mermas); las decisiones 1 a 4 siguen propuestas.

Aprobado de forma provisional el 2026-12-11: [ADR-023](ADR-023-recipes-and-production.md) (recetas, subrecetas y producción; corte RD-11.01). El propietario aprobó el plan y las seis decisiones al pedir el corte 1; la aprobación definitiva sigue pendiente y los cortes 2 a 4 detallarán el costo, la producción y la merma. El 2026-12-11 el propietario aceptó también la decisión 7 (producir con `stock.move`); la decisión 8 (modificadores y rendimiento, corte 4) queda propuesta.

Propuesto el 2026-12-12, pendiente de aprobación del propietario y del técnico: [ADR-024](ADR-024-inventory-api-contract-divergence.md) (contrato de API de inventario, recetas y producción frente a la API Specification). Hasta decidirlo, la especificación sigue siendo la norma y la implementación diverge; no se ha editado la especificación.

Actualización 2026-12-14, respuesta del propietario al paquete de decisiones de la fase 11 («Apruebo D1, D2 y D4, D5 diferido»): ADR-022 decisiones 1 a 4 y ADR-023 decisión 8 quedan **approved (provisional)**; [ADR-024](ADR-024-inventory-api-contract-divergence.md) queda **approved (provisional)** con la opción A para todos los módulos, pendiente del técnico y sin editar aún la API Specification; FR-16 queda diferido (`deferred`) con revisión propuesta al terminar la fase 12. No equivale a aceptación de la fase 11.

Propuesto el 2026-12-19, pendiente de aprobación del propietario y del técnico: [ADR-025](ADR-025-self-service-signup.md) (registro de cuentas con confirmación por correo, cerrado por defecto con `TAVORA_SIGNUP_ENABLED`).
