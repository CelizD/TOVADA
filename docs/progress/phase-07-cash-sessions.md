# Fase 07 · RD-07.01 · Apertura de caja y movimientos manuales

El candidato `candidate/fase-7-rd-07.01-cash` parte de `fdfd7337e76ab2bdfdc68e57bff52d0b8c5b2b2e`, el POS con sustitución de ingredientes aprobado en el [CI #101](https://github.com/CelizD/TOVADA/actions/runs/47841670094). El cierre de catálogo continúa como [PR #5](https://github.com/CelizD/TOVADA/pull/5), con la validación de la tienda pendiente en el bloque RD-16.03. El alcance de este corte es probar en un stack desechable la apertura, las entradas y los retiros internos.

## Operación disponible en la API SQL

- `api.open_cash_session` recibe empresa, sucursal, caja, fondos y un UUID de operación. Solo admite una sesión abierta por caja física.
- `api.record_cash_movement` recibe turno, dirección `in` o `out`, moneda, importe decimal como cadena, motivo, versión esperada y UUID de operación. Conciliación, pagos y cierres tienen sus propios bloques.
- `api.cash_session_state` devuelve el turno y los totales por moneda. Una moneda declarada con fondo cero puede recibir entradas. El disponible se calcula a partir del fondo inicial y de los movimientos firmados del turno.
- Un reintento con la misma clave y contenido devuelve el recibo original. El cambio de contenido o de versión se rechaza. El registro del movimiento, la versión y el evento de caja se guardan en una sola transacción. Los permisos se comprueban por empresa y sucursal.

## Prueba reproducible

1. Inicia un Supabase desechable y aplica las migraciones con `supabase db reset --no-seed` sobre ese entorno.
2. Desde la raíz ejecuta `bash scripts/check-phase02-supabase.sh`. La prueba `tests/security/phase07-cash-sessions.sql` usa dos empresas ficticias, abre con MXN 100.00 y USD 0.00, y verifica los saldos MXN 102.05 y USD 5.50 tras tres movimientos.
3. La misma ejecución llama `scripts/check-phase07-cash-race.sh` con dos conexiones independientes por caso. Comprueba dos aperturas de la misma caja y dos retiros simultáneos con la misma versión y fondos insuficientes para aplicar ambos.
4. Las pruebas revisan aislamiento, solicitudes repetidas y conflictos, exactitud monetaria, persistencia y rechazo de escritura directa.

Quedan la provisión y consulta de cajas desde la interfaz, los contratos HTTP y la validación del resto de RD-07. La política de aprobación de retiros y los servicios de cobro requieren sus autorizaciones antes de habilitar la operación productiva.
