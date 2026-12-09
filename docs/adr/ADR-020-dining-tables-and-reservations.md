# ADR-020 — Mesas, sesiones de mesa y reservaciones

- ID: ADR-020
- Fecha: 2026-12-09
- Estado: **approved (provisional)**. El propietario aprobó las seis propuestas de esta decisión en la sesión de trabajo del 2026-12-09 («Sí a todo») para poder implementar la fase 08. Quedan pendientes la validación operativa con una sucursal real y la aprobación formal de fase.
- Aprobador: propietario (provisional, 2026-12-09)
- Relacionados: MS fase 08 (RD-08.01 a RD-08.04); Business Rules (mesas y reservas); Database Architecture (RLS, constraints); ADR-002 (aislamiento por tenant)
- Alcance: áreas, mesas, sesiones de mesa, transferencia, reservaciones con control de traslape, no-show y plano/agenda del POS. **Fuera de alcance:** depósito de reservación, división y unión de cuentas (corte E), mesas visibles solo para el mesero asignado, tiempo real y modo sin conexión.

## Contexto
La fase 08 necesita saber qué mesa está libre, ocupada, reservada o en limpieza sin inventar un segundo estado que se desincronice del pedido. La especificación deja abiertas la política de traslape, la tolerancia de no-show, el depósito y la vinculación pedido-mesa.

## Alternativas
**Traslape de reservaciones.** (1) Rechazar siempre: simple, pero impide el caso real de dos grupos que comparten mesa por turnos acordados. (2) Permitirlo solo con permiso y motivo auditado (elegida). (3) Permitirlo sin control: contradice AT-05.

**Estado de la mesa.** (1) Columna de estado mantenida por comandos: se desincroniza. (2) Estado derivado de sesión abierta, limpieza y reservación vigente (elegida): una sola fuente de verdad.

**Vínculo con pedidos.** (1) Mover `sales.orders.channel` a mesa: altera el contrato de fase 06. (2) Tabla `table_session_orders` sin tocar el pedido (elegida).

## Decisión
1. **Permisos.** `tables.read`, `tables.manage` (configurar), `tables.assign` (abrir, transferir, cerrar, sentar, marcar lista), `reservations.read`, `reservations.write` y `reservations.override` (autorizar traslape). El propietario los recibe al crear la empresa y por relleno retroactivo; ningún otro rol cambia.
2. **Traslape.** Una restricción `EXCLUDE USING gist` por tenant y mesa impide que dos reservaciones vigentes (solicitada, confirmada o sentada) se crucen. Solo con `reservations.override` y un motivo se crea la excepción (`overlap_authorized`), que queda en auditoría con el motivo. Intervalos que solo se tocan no cuentan como traslape.
3. **Tolerancia de no-show.** Parámetro por sucursal con vigencia y auditoría; **15 minutos por defecto** (0 a 240). Marcar no-show antes de inicio más tolerancia responde 409.
4. **Depósito.** Diferido: no hay cobro ni anticipo de reservación en esta fase.
5. **División y unión de cuentas.** Diferidas (corte E); cada pedido se vincula a una sesión sin tocar el pedido.
6. **Estado derivado.** Mesa ocupada si tiene sesión abierta; en limpieza hasta marcarla lista; reservada si una reservación solicitada o confirmada abarca el instante actual; libre en otro caso. Cerrar una sesión deja la mesa en limpieza y completa la reservación vinculada.

## Consecuencias
- Una mesa tiene a lo sumo una sesión abierta (índice único parcial) y una franja ocupada por una sola reservación vigente (restricción de exclusión): ambos invariantes los impone la base de datos, no solo la aplicación.
- Nombre y teléfono del contacto son datos personales: no entran en eventos del outbox ni en auditoría; solo los leen quienes tienen `reservations.read`.
- Reservaciones y sesiones nunca se borran; solo cambian de estado. Mesas y áreas se archivan y liberan su código.
- Las horas del formulario del POS se interpretan en la zona del navegador; la zona horaria por sucursal en la captura queda como mejora.

## Riesgos
- La tolerancia de 15 minutos y el flujo de traslape son propuestas operativas sin validar en una sucursal real.
- La restricción de exclusión requiere la extensión `btree_gist`; se verificó solo en PostgreSQL 16 local y en CI, no en un proyecto Supabase remoto.
- Sin tiempo real: dos pantallas abiertas se ven desactualizadas hasta refrescar; los conflictos se detectan por versión (409).
