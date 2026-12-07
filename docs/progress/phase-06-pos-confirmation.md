# Fase 06 · RD-06.03 · Reserva inicial de existencias

El contrato HTTP de los borradores aprobó en `346542f76aba0a131002e25c87b28d322d25ad51` ([CI #88](https://github.com/CelizD/TOVADA/actions/runs/47805996296)). El candidato `candidate/fase-6-rd-06.03-stock` agrega el comando transaccional `api.confirm_pos_order`.

El corte permite confirmar variantes de reventa en piezas, sin modificadores, con un saldo activo asignado a la sucursal y sin seguimiento por lote. La confirmación valida versión, sesión, permisos, catálogo, precio, impuestos y disponibilidad. Si cambió la oferta se requiere actualizar el borrador. El comando reserva las partidas en orden de UUID del saldo, asigna folio, congela fecha operativa y registra `order.confirmed` y el resultado del reintento en la misma transacción. El saldo físico y la cantidad en cuarentena conservan sus cantidades. La recepción de existencias, la configuración operativa, las recetas, los lotes y el botón de confirmación todavía requieren su propio corte.

## Prueba aislada

1. Inicia Supabase desechable y aplica las migraciones con `supabase db reset --no-seed` sobre ese entorno.
2. Ejecuta `bash scripts/check-phase02-supabase.sh` desde la raíz. Usa las dos identidades ficticias que crea el script.
3. La prueba `tests/security/phase06-pos-confirm.sql` crea una oferta sintética, asigna dos piezas al saldo y pone una en cuarentena. Confirma un borrador, repite veinte veces la misma clave y verifica un folio, una reserva y un evento. También comprueba que un pedido que compite por la última unidad, un cambio de disponibilidad y una preparación sin receta se rechazan sin efectos parciales.
4. Antes de cerrar la fase faltan la prueba concurrente con transacciones independientes, el contrato HTTP de confirmación, la interfaz táctil y evidencia integral de los casos de aceptación.

La vista del POS y el contrato HTTP de borradores se pueden probar con la [guía de pedidos](phase-06-pos-drafts.md).
