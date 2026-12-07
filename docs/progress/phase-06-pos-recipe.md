# Fase 06 · RD-06.03 · Sustitución de ingredientes en el POS

La rama candidata `candidate/fase-6-rd-06.03-recipe` parte de la reserva por lotes aprobada en `dea3880c473ab402411d0a0ecd3341129a6842a0` ([CI #99](https://github.com/CelizD/TOVADA/actions/runs/47838772039)). Integra el primer corte de AT-11.

Una preparación puede confirmar con una receta directa publicada y asignada a su variante y almacén de sucursal. El modificador requiere una regla de sustitución de esa versión de receta. La reserva usa la cantidad del ingrediente alternativo y guarda la versión en la partida. La cantidad se escala por rendimiento en la unidad base del artículo. Una selección ambigua, una unidad incompatible o una cantidad que exceda la precisión de inventario impide confirmar. Los saldos con lote usan la misma selección por caducidad de reventa.

## Prueba en Supabase desechable

1. Aplica las migraciones con `supabase db reset --no-seed` en un stack local desechable.
2. Ejecuta `bash scripts/check-phase02-supabase.sh`. La prueba `tests/security/phase06-pos-recipe.sql` publica una receta sintética y confirma una bebida con avena y otra con leche.
3. Comprueba que la primera reserva solo avena, que la segunda reserva leche, y que ambas conservan la versión de la receta. Repite la confirmación con la misma clave y verifica que el recibo y los efectos se conservan.
4. La prueba rechaza una opción sin ajuste publicado y comprueba la inmutabilidad de los componentes publicados.

Quedan la gestión de recetas desde la interfaz, los ajustes de añadir o retirar ingredientes, las subrecetas y la aceptación integral de tienda.
