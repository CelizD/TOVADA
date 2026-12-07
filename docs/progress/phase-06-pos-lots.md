# Fase 06 · RD-06.03 · Reserva de lotes en el POS

El candidato `candidate/fase-6-rd-06.03-lots` parte del POS táctil validado en `4a54ddc471c0f115b2c5effba8f52591822ba018` ([CI #94](https://github.com/CelizD/TOVADA/actions/runs/47819832315)).

La confirmación de una variante de reventa con seguimiento de lotes usa los saldos del artículo y almacén asignados a la sucursal. Elige primero el lote con vencimiento más cercano y desempata por fecha de ingreso e identificador. Excluye lotes vencidos, en cuarentena y retirados. Puede dividir una partida entre lotes y registra cada reserva con su saldo de origen. Ante existencias insuficientes, PostgreSQL revierte las reservas parciales, el folio y el evento. Los reintentos conservan el recibo de confirmación.

La caducidad se evalúa en la fecha calendario de la zona horaria de la sucursal. El folio y la fecha operativa conservan el cálculo del corte comercial. Las FK mantienen el lote ligado al artículo, al almacén y a la sucursal correctos. Los comandos futuros de retiro o cuarentena deben coordinar sus escrituras con el bloqueo de los saldos afectados. Esta fase usa saldos sintéticos para las pruebas de lotes.

## Prueba reproducible

1. Inicia Supabase desechable y aplica las migraciones con `supabase db reset --no-seed` sobre ese entorno.
2. Ejecuta `bash scripts/check-phase02-supabase.sh`. La prueba `tests/security/phase06-pos-lots.sql` prepara lotes elegibles y excluidos, confirma un pedido con reserva dividida, repite la operación y verifica que un pedido sin existencias suficientes no deja reservas parciales.
3. La misma prueba archiva la variante y el producto vendidos y vuelve a consultar el pedido confirmado. Deben conservarse su folio, partidas y valores históricos. Esto aporta evidencia del caso AT-08.
4. Para comprobar el punto de venta en navegador con la referencia aprobada, sigue la [guía táctil](phase-06-pos-touch.md) y la [prueba de confirmación](phase-06-pos-confirmation.md).

La gestión de lotes desde la interfaz, la reserva de ingredientes de recetas y la sustitución de ingredientes siguen pendientes.
