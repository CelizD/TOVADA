# ADR-021 — Cocina (KDS): estaciones, tickets y consumo mínimo

- ID: ADR-021
- Fecha: 2026-12-09
- Estado: **approved (provisional)**. El propietario aprobó las seis propuestas de esta decisión en la sesión de trabajo del 2026-12-09 («aprueba todo y hazlo de una vez»), con la alternativa de no tocar `sales.orders.status` en la decisión 3. Quedan pendientes la validación en una cocina real y la aprobación formal de fase.
- Aprobador: propietario (provisional, 2026-12-09)
- Relacionados: MS FR-06, AT-X14; BRD-026, BRD-027; DB-05, SECX-076; Roadmap fase 09 (RD-09.01 a RD-09.04); ADR-020
- Alcance: estaciones, enrutamiento por categoría, tickets emitidos al confirmar, estados de preparación, consumo mínimo de la reserva, lectura por cursor y métricas. **Fuera de alcance:** modificaciones posteriores al envío (BRD-025), Realtime, KDS sin conexión (fase 21), alérgenos y notas por línea (el pedido aún no los captura), consumo FEFO y costo (fase 10).

## Contexto
La confirmación del pedido ya reserva stock y emite `order.confirmed`, pero ninguna cocina recibe trabajo. `sales.orders.status` solo admite `draft` y `confirmed`, y lo usan caja, pagos y devoluciones.

## Alternativas
**Emisión.** (1) Worker asíncrono desde el outbox: un fallo deja pedidos sin ticket hasta reconciliar. (2) En la misma transacción que la confirmación (elegida): atómica, sin tickets perdidos; el worker queda para reconciliar.

**Estado del pedido.** (1) Extender `orders.status` con `in_progress`, `ready`, `fulfilled`: cambia un contrato de las fases 06 y 07. (2) Derivarlo de los tickets (elegida): `ready` solo cuando todas las estaciones terminaron, sin tocar el pedido.

**Tiempo real.** (1) Realtime: exige autorización de canal y reconexión. (2) Sondeo con cursor durable (elegida): sencillo y recuperable; Realtime queda para la fase 21.

## Decisión
1. **Enrutamiento** por categoría de catálogo hacia una estación; toda línea sin ruta, o con ruta a una estación archivada, va a la estación predeterminada. La primera estación de una sucursal es la predeterminada.
2. **Emisión en la transacción de confirmación** mediante un disparador en `sales.orders` (borrador a confirmado). Un ticket por estación y pedido, deduplicado por clave única. Una sucursal sin estaciones no emite nada: confirmar sigue funcionando.
3. **Estado del pedido derivado:** sin tickets `none`; `new` hasta que alguna estación inicia; `in_progress`; `ready` cuando todas las estaciones terminaron; `delivered` cuando todas entregaron. `sales.orders.status` no cambia.
4. **Consumo mínimo:** al iniciar un ticket por primera vez se marca `consumed_qty = qty − released_qty` de las reservas de sus líneas, una sola vez. No se mueve `stock_balances` ni se calcula costo; eso corresponde a la fase 10. **Actualizado por ADR-022 (RD-10.02):** el consumo ya genera movimientos del libro y descuenta el saldo físico y lo reservado; el costo sigue pendiente del corte 3.
5. **Sondeo** con cursor creciente; el orden del cursor es el de confirmación (los eventos de una sucursal se escriben bajo un candado por transacción).
6. **Modificaciones posteriores al envío (BRD-025):** diferidas.

Permisos nuevos: `stations.manage`, `kds.read`, `kds.operate`, `kds.recover`. Un miembro solo ve y opera las estaciones a las que está asignado; quien administra estaciones ve todas. Estados: `new → accepted → in_progress → ready → delivered`; retroceder (`ready → in_progress`, `delivered → ready`) exige `kds.recover` y un motivo, queda auditado y nunca vuelve a consumir ni repone stock.

## Consecuencias
- La proyección de cocina es saneada: folio, estación, tiempos, cantidades, nombres y modificadores; sin cliente, pagos ni costos. Los eventos del outbox y la auditoría no llevan datos personales ni importes.
- El tiempo transcurrido lo calcula el servidor; la pantalla solo suma el tiempo local desde la última lectura para no depender del reloj como autoridad.
- La lista nunca se vacía por una desconexión: la pantalla conserva la última cola y avisa.

## Riesgos
- Un fallo al emitir tickets revierte la confirmación del pedido (es la contrapartida de la atomicidad).
- El umbral de retraso (15 minutos) y el sondeo de 4 s son propuestas sin validar en una cocina real; la meta p95 ≤ 2 s en actualización no está medida con carga real.
- La escritura de eventos por sucursal es serial; en una sucursal de alto volumen podría requerir otra estrategia.
- `consumed_qty` sin movimiento de inventario deja la existencia sin descontar hasta la fase 10.
