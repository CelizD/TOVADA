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

## Corte 3: interfaz POS de devoluciones (RD-07.03)
- Fecha UTC: 2026-12-09. Base: `main` `bdc3ab3` (PR #11). Decisiones aprobadas por el propietario: migración de resumen de solo lectura; parámetro `next` validado en `/auth`; selección de líneas fuera de este corte (solo importe y motivo).
- Migración incremental `20261208120000_cash_refund_overview.sql`: `sales.order_cash_refund_overview` (propietario `tavora_refund_writer`, SECURITY DEFINER) y envoltorio `api.order_cash_refund_overview` (INVOKER). Devuelve pagos con saldo reembolsable confirmado por el servidor (UX-33), devoluciones con `requestedByMe` y turnos abiertos; sin texto libre. Aislamiento por `has_refund_access`; solo concede lectura mínima de `cash_registers` (id, código). Prueba SQL añadida a `phase07-cash-refunds.sql`.
- UI: `RefundSection` (servidor) y `RefundPanel` (cliente) bajo el cobro de pedidos confirmados. Solicitar, aprobar/rechazar, entregar efectivo (caja abierta de la misma moneda) y cancelar. Conserva la clave de idempotencia en `sessionStorage` para recuperar respuestas perdidas; bloquea acciones sin conexión; mensajes canónicos sin eco de texto del servidor.
- Segundo factor: aprobar y entregar exigen AAL2; con sesión AAL1 `has_permission` es falso, por lo que la interfaz no ofrece esas acciones y muestra un enlace a `/auth?next=/pos?pedido=<id>`; `safeReturnPath` solo admite `/pos?pedido=<uuid>`.
- Hallazgo: un aprobador con sesión AAL1 no tiene acceso a devoluciones en SQL (el resumen devuelve `refund_forbidden`); la interfaz lo trata como paso de verificación pendiente.
- Pruebas locales (Node 22): lint, typecheck, test (49), build y prueba SQL en PostgreSQL 16 con auth simulado (31 migraciones desde cero) aprobados. E2E de panel (solicitud con respuesta perdida, reintento, recarga, axe, cancelación) añadido a `pos-cart.spec.ts`: NO EJECUTADO localmente; pendiente de CI.
- No cubierto: aprobar/entregar desde la interfaz con AAL2 (E2E) y segundo usuario; selección de líneas; estados inciertos (corte 4). Decisión abierta: propietario único no puede aprobar su propia solicitud.

## Corte 4: estados inciertos, opción A (RD-07.03)
- Fecha UTC: 2026-12-09. Base: `main` `aabe276` (PR #12). Decisión del propietario: opción A (contrato y conciliación sin proveedor real, sin migración).
- Hallazgo: para efectivo `uncertain` no ocurre (la entrega es una transacción única y la respuesta perdida se cubre con idempotencia). El estado existe en el `CHECK` de `sales.refunds`, pero el trigger no permite transiciones hacia o desde `uncertain`/`failed`; las reservas ya lo cuentan como saldo retenido.
- `packages/integrations/src/refund-adapter.ts`: contrato `RefundAdapter` (`refund`, `lookupRefund` con el mismo `operationId` como clave), `submitRefund` (un error o timeout es `uncertain`, nunca reenvía), `reconcileUncertainRefund` (solo consulta la operación original, máximo 10 consultas, sin acceso a `refund` por tipo) y `resolveRefundObservation` (el éxito exige referencia del proveedor).
- Pruebas `tests/unit/refund-adapter.test.ts` con doble de pruebas: timeout y resolución, falla definitiva, consultas acotadas, éxito sin evidencia rechazado, entradas inválidas y 300 corridas aleatorias con semilla fija (invariantes: un solo envío, solo se consulta la operación original, éxito solo con evidencia). `fast-check` no está instalado; añadirlo requiere aprobación de dependencia.
- Local (Node 22): test (55), lint y tsc `--incremental false` en todos los paquetes aprobados. CI pendiente.
- Pendiente (depende de ADR-011): reembolso por proveedor real, transiciones SQL hacia/desde `uncertain`, webhooks firmados y reconciliación durable en el worker. No se afirma AT-X07 verificado para proveedor.
- Riesgo a revisar en el corte 5: una devolución `requested`/`approved` retiene saldo sin vencimiento; verificar quién puede cancelarla si el solicitante ya no está.

## Corte 5: registro de continuidad (AGENTS §13)

# Fase 07 / RD-07.03
- Fecha UTC: 2026-12-09
- Rama y commit base: `ccr-f5e32433-j9qjqt`, `757e162` (main, merge del PR #13)
- Commit final (si existe): ver historial de la rama
- Estado normativo / blocked: **implementing** (parcial) / blocked para el tramo de proveedor (ADR-011)
- Alcance FR/AT/BR/SEC: BRD-041/042/044, BR-05, FE-042/094, SECX-031/061/062/083, AT-X07, TF-10/11, FT-19/20 (ver trazabilidad)
- Documentos y secciones leídos: Master Spec (AT), Business Rules (BRD-041 a 044), Security (SECX), Financial Engine (FE-042/094), API Specification §05, Testing, Roadmap RD-07.03, UI UX-33
- Archivos modificados: ver cortes 1 a 5 arriba
- Migraciones y estado por ambiente: `20261207133000_cash_refunds.sql` y `20261208120000_cash_refund_overview.sql`, aplicadas solo en Supabase aislado del CI y en PostgreSQL local; ningún ambiente productivo ni remoto tocado
- Comandos ejecutados y resultados: CI de los cuatro PR aprobado ([#10](https://github.com/CelizD/TOVADA/actions/runs/48111444312), [#11](https://github.com/CelizD/TOVADA/actions/runs/48153422931), [#12](https://github.com/CelizD/TOVADA/actions/runs/48197139275), [#13](https://github.com/CelizD/TOVADA/actions/runs/48215329716)); local: lint, tsc `--incremental false`, test (56), format:check, build
- Pruebas omitidas y motivo: E2E de aprobar y entregar con AAL2 (falta segundo usuario con TOTP); proveedor real (ADR-011); selección de líneas en la interfaz (fuera de alcance acordado); vencimiento de reservas (sin política)
- Decisiones/ADR y aprobaciones: [ADR-018](../adr/ADR-018-refund-contract-extension.md) approved provisional (propietario, 2026-12-09)
- Riesgos, defectos y bloqueadores: propietario único no puede aprobar su propia solicitud; propinas; residuos de redondeo (ADR-005); reservas sin vencimiento; `uncertain`/`failed` sin transiciones SQL
- Cambios locales ajenos preservados: ninguno
- Próxima tarea y dependencias: RD-07.04 (conciliar cierres y asientos mínimos) y decisiones abiertas; reembolso por proveedor tras ADR-011

### Trazabilidad

| Requisito | Prueba / evidencia | Estado |
|---|---|---|
| BRD-041 máximo disponible, reserva bajo lock, aprobación | `tests/security/phase07-cash-refunds.sql`, `scripts/check-phase07-refund-race.sh` (CI #10) | verificado en CI para efectivo |
| FE-042 / SECX-061 / TF-10 máximo reembolsable | SQL (límites y reservas); resumen en `order_cash_refund_overview` y E2E del panel (PR #12) | verificado en CI para efectivo |
| BRD-042 evidencia y reserva ante incertidumbre | `tests/unit/refund-adapter.test.ts` (doble de pruebas) | contrato y conciliación; sin proveedor real |
| BRD-044 impuestos e importes históricos por línea | SQL (líneas desde snapshot congelado) | verificado en CI; UI sin líneas |
| FE-094 / SECX-062 segregación, límites, auditoría | SQL (autoaprobación, política, auditoría) | verificado en CI |
| SECX-031 step-up MFA | SQL con claims AAL; E2E con AAL1 negado (PR #11) | AAL2 solo en SQL |
| SECX-083 sin devoluciones offline | UI bloquea sin conexión | revisado; sin E2E offline |
| TF-11 efectivo y devolución en caja | SQL (movimiento negativo, saldos) | verificado en CI |
| AT-X07 devolución parcial repetida | SQL y concurrencia | límite verificado; "reversión exacta" depende de RD-07.04 |
| BRD-043 devolución física | — | fuera de alcance (fase 10) |
| FT-19 / FT-20 | SQL | verificados para efectivo |

### Decisiones abiertas de RD-07.03 (2026-12-09, aprobación provisional del propietario)

Migración `20261209140000_refund_policy_and_expiry.sql`; prueba `tests/security/phase07-cash-refunds.sql` (bloque final); rutas `PUT/GET /api/v1/refund-policies`, `POST /api/v1/refund-policies/expire`; `tests/unit/refund-policy.test.ts`.

- **Propietario único.** La segregación se mantiene (nadie aprueba su propia solicitud por encima del tope). Un aprobador con segundo factor (AAL2) puede fijar un tope de autoaprobación por moneda (`sales.set_refund_policy`, auditado como `refund.policy`, idempotente por contenido); hasta el tope se autoaprueba, por encima hace falta otro aprobador. Sin política el tope es 0.
- **Vencimiento.** `request_expires_after_hours` (1–720, nulo = nunca). Las solicitudes pedidas o aprobadas vencidas se cancelan como una cancelación normal y auditada (`expired: true`) antes de cada comando de devolución y al abrir el panel (`SKIP LOCKED`, idempotente).
- **Propinas.** No hay propina separada en los pagos en efectivo; el máximo reembolsable es el monto aplicado.
- **Residuo de redondeo.** Se conserva la regla por línea de ADR-005, pendiente de validación contable.
- **Verificado localmente:** suite SQL de devoluciones (rc=0), 73 pruebas unitarias, typecheck, lint, formato. **No ejecutado:** CI (solo corre en PR) y E2E de aprobar/ejecutar con AAL2 real (TOTP), que sigue sin cubrirse.
