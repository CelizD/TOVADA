# ADR-019 — Asientos de caja, plan de cuentas operativo y fuente de tipo de cambio

- ID: ADR-019
- Fecha: 2026-12-09
- Estado: **approved (provisional)**. El propietario aprobó la propuesta en la sesión de trabajo del 2026-12-09 «por ahora» para poder implementar. La validación del contador responsable sigue **pendiente** y es condición previa a cualquier uso con datos reales; los valores de esta decisión son configurables para poder corregirlos sin migrar el libro.
- Aprobador: propietario (provisional, 2026-12-09); contador responsable (pendiente)
- Relacionados: Financial Engine FE-003, FE-030..032, FE-050..053, FE-090..094; ADR-004, ADR-005, ADR-006, ADR-007, ADR-011; RD-07.04 (corte B)
- Alcance de esta propuesta: **solo** los eventos de efectivo de caja (apertura, cobro, devolución, retiro/ingreso, cierre y diferencia de caja). No cubre inventario, compras, nómina, fiscal ni CFDI. No es asesoría contable ni fiscal.

## Contexto
RD-07.04 corte A ya cierra turnos y calcula esperado, contado y diferencia, pero los movimientos viven solo en el subledger `sales.cash_movements`. FE-030 exige que cada evento económico publicable cree un asiento balanceado, atómico e inmutable, y FE-092 que subledger, asiento y outbox se persistan en una transacción. Para escribir esos asientos hacen falta decisiones que la especificación deja pendientes (FE §14): plan de cuentas, precisión y fuente de FX, redondeo y tratamiento de diferencias. Sin ellas el corte B no se puede construir sin inventar criterios contables.

## Alternativas
**Momento de publicación**
1. Asiento en la misma transacción que el hecho de caja (recomendada): cumple FE-030/092; un fallo del asiento revierte el cobro.
2. Asiento asíncrono desde el outbox: el cobro puede existir sin asiento durante un tiempo y exige reconciliación; contradice FE-092.
3. Reportes derivados de `cash_movements` sin libro: no cumple FE-030 ni sirve a finanzas (fase 13).

**Fuente de FX (USD→MXN)**
1. Tasa manual autorizada por sucursal y día, con vigencia explícita y auditoría (recomendada para el piloto): no depende de un proveedor externo; FE-050 ya la contempla.
2. Tasa publicada por una fuente oficial consumida por integración: más objetiva, pero exige verificar contrato, vigencia y disponibilidad; no se ha verificado ninguna fuente en esta versión.
3. Tasa fija por tenant y periodo: simple, pero distorsiona la diferencia cambiaria.

## Decisión propuesta (a aprobar o corregir por el contador)
1. **Plan de cuentas.** Adoptar como base la tabla de FE-030 con códigos configurables por tenant, y para efectivo usar solo: 1100 Caja por moneda (una subcuenta por moneda), 6130 Diferencias de caja, 4190 Devoluciones y descuentos, 2110 Impuestos por pagar, 2120 Anticipos de clientes, 2140 Propinas por entregar, 2150 Reembolsos por pagar y 7100 Diferencias cambiarias. **Falta una cuenta** para retiros a caja fuerte y depósitos (propuesta: 1105 Efectivo en tránsito o en caja fuerte); la tabla de FE no la trae.
2. **Plantillas de caja** (importes en base, sin impuestos salvo indicado; los impuestos siguen la política fiscal validada, no esta tabla):

| Evento | Debe | Haber |
|---|---|---|
| Cobro en efectivo de pedido confirmado, aún no cumplido | 1100 Caja | 2120 Anticipos de clientes |
| Cumplimiento del pedido (ADR-007) | 2120 Anticipos | 4100 Ventas; 2110 impuestos |
| Retiro a caja fuerte | 1105 | 1100 |
| Ingreso de efectivo (cambio, fondo adicional) | 1100 | 1105 |
| Devolución en efectivo | 4190 Devoluciones (e impuesto) | 1100 Caja |
| Propina cobrada en efectivo | 1100 | 2140 |
| Diferencia al cierre: faltante | 6130 | 1100 |
| Diferencia al cierre: sobrante | 1100 | 6130 |

   El fondo inicial no genera ingreso: es un traspaso de 1105 (o del banco) a 1100 al abrir y de vuelta al cerrar o depositar.
3. **Momento de ingreso.** El cobro antes del cumplimiento se registra como anticipo (2120) y se reconoce como venta al cumplir, como exige ADR-007. Si el contador acepta que en mostrador el cobro y el cumplimiento coinciden, la plantilla se simplifica a Caja contra Ventas.
4. **Diferencia de caja.** Se registra en 6130 a la fecha del cierre; el motivo declarado queda en la auditoría. Si la política interna trata el faltante como cuenta por cobrar al empleado en vez de gasto, se necesita otra plantilla y otra cuenta.
5. **FX.** Fuente inicial: tasa manual autorizada por sucursal y día (alternativa 1), con permiso propio, vigencia, fuente y actor guardados (FE-050). Sin tasa vigente se bloquea la operación en USD en lugar de usar una tasa implícita. Moneda base MXN (ADR-004). La caja USD se lleva en USD con su equivalente base a la tasa del movimiento.
6. **Revaluación.** No revaluar el efectivo en USD automáticamente en este corte. La diferencia cambiaria no realizada (7100) queda como política opcional del contador (FE-052).
7. **Redondeo.** Cada línea en base se redondea half-up a 2 decimales (ADR-005, FE-003). Si el redondeo deja un residuo en un asiento mixto, se registra en 7100 o 7200 según decida el contador; ningún asiento puede publicarse desbalanceado.
8. **Libro.** Tablas del dominio `finance` ya previstas en FE-090 (`accounts`, `journal_entries`, `journal_lines`, `exchange_rates`, `accounting_periods`); identificador único por tenant, tipo de origen, id de origen y tipo de publicación; reversión por asiento compensatorio referenciado, nunca edición. Escritura solo desde funciones del servidor; sin asientos manuales en este corte.
9. **Periodos.** Un hecho de caja cuyo periodo está cerrado se rechaza; la corrección es un asiento compensatorio en periodo abierto (FE-032).
10. **Arranque.** Sin datos productivos aún, el libro empieza en una fecha de corte por tenant; los movimientos anteriores al corte no se republican. Si hubiera datos reales antes, se necesita un plan de migración aparte.

## Consecuencias
- Cobros, devoluciones, movimientos y cierres pasan a escribir su asiento en la misma transacción; cambian las funciones SQL ya entregadas (migración incremental, sin editar las aplicadas) y su batería de pruebas.
- Hace falta un permiso de FX y de lectura del libro, y una interfaz mínima para registrar la tasa del día.
- Costo: el fallo de un asiento (cuenta sin configurar, periodo cerrado, sin tasa) bloquea la operación de caja; debe haber un estado claro de «caja no configurada contablemente» antes de habilitar cobros.

## Riesgos y decisiones abiertas (para el contador)
- Confirmar plan de cuentas, la cuenta nueva de caja fuerte, ingreso por anticipo o directo, tratamiento de faltantes, propinas y diferencia cambiaria.
- Fuente oficial de FX y vigencia máxima de la tasa manual; no verificadas aquí.
- Impuestos en cobros anticipados y devoluciones: dependen de la política fiscal validada con especialista; esta propuesta no fija el momento fiscal legal.
- Redondeo fiscal y cuenta del residuo.
- Aprobación provisional del propietario registrada; sin validación del contador no se usa con datos reales ni se certifica tratamiento contable o fiscal.

## Plan de implementación posterior (RD-07.04 corte B, si se aprueba)
1. Migración de `finance.*` con RLS, FK compuestas y restricciones de balance.
2. Plantillas de publicación como funciones SECURITY DEFINER con propietario restringido; llamadas desde cobro, devolución, movimiento y cierre.
3. Pruebas: balance por propiedad (fast-check), idempotencia FT-36, aislamiento FT-43, vectores E2E-04 (1250, diferencia −10) y FT-25, periodos cerrados, tasa ausente y concurrencia.
4. Reportes de caja conciliados contra el subledger.

## Evidencia
Corte A (PR #15) y A2 (PR #16), `docs/progress/phase-07-cash-close.md`. Esta propuesta no modifica código ni datos.
