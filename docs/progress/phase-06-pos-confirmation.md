# Fase 06 · RD-06.03 · Reserva inicial de existencias

El contrato HTTP de los borradores aprobó en `346542f76aba0a131002e25c87b28d322d25ad51` ([CI #88](https://github.com/CelizD/TOVADA/actions/runs/47805996296)). El comando transaccional `api.confirm_pos_order` aprobó en `27150df02295f2fdccd5aa0bb818fb4bdf7e7c2c` ([CI #90](https://github.com/CelizD/TOVADA/actions/runs/47808588934)). Su conexión al POS y a la API aprobó en `6f360ab6d57e1c6e694e1b02c3d73ae2d81900a5` ([CI #92](https://github.com/CelizD/TOVADA/actions/runs/47817130226)).

El corte permite confirmar variantes de reventa en piezas, sin modificadores, con un saldo activo asignado a la sucursal y sin seguimiento por lote. La confirmación valida versión, sesión, permisos, catálogo, precio, impuestos y disponibilidad. Si cambió la oferta se requiere actualizar el borrador. El comando reserva las partidas en orden de UUID del saldo, asigna folio, congela fecha operativa y registra `order.confirmed` y el resultado del reintento en la misma transacción. El saldo físico y la cantidad en cuarentena conservan sus cantidades. La recepción de existencias, la configuración operativa, las recetas y los lotes todavía requieren su propio corte.

## Prueba aislada

1. Inicia Supabase desechable y aplica las migraciones con `supabase db reset --no-seed` sobre ese entorno.
2. Ejecuta `bash scripts/check-phase02-supabase.sh` desde la raíz. Usa las dos identidades ficticias que crea el script.
3. La prueba `tests/security/phase06-pos-confirm.sql` crea una oferta sintética, asigna dos piezas al saldo y pone una en cuarentena. Confirma un borrador, repite veinte veces la misma clave y verifica un folio, una reserva y un evento. También comprueba que un pedido que compite por la última unidad, un cambio de disponibilidad y una preparación sin receta se rechazan sin efectos parciales.
4. Para probar por navegador, aplica los pasos del CI de Playwright con el Supabase desechable y `TAVORA_E2E_DB_URL` del mismo stack. La prueba crea una variante sintética con saldo, abre el borrador en `/pos`, selecciona **Confirmar pedido** y **Confirmar y reservar**. Comprueba que se conserva el folio al recargar.
5. El [contrato HTTP](../api/orders-v1.openapi.yaml) incluye `POST /api/v1/orders/{id}/confirm` con `expectedVersion`, sesión, contexto de sucursal, origen y clave de idempotencia. El caso Playwright verifica reintentos y dos solicitudes simultáneas por la última pieza vendible.
6. El cierre de la fase aún requiere la ampliación a recetas y lotes, el resto de la interfaz táctil y la evidencia integral de aceptación.

La vista del POS y el contrato HTTP de borradores se pueden probar con la [guía de pedidos](phase-06-pos-drafts.md).
