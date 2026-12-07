# Fase 06 · RD-06.04 · POS táctil y recuperación

La base de confirmación y consulta de folios aprobó en `6f360ab6d57e1c6e694e1b02c3d73ae2d81900a5` ([CI #92](https://github.com/CelizD/TOVADA/actions/runs/47817130226)). El candidato táctil es `candidate/fase-6-rd-06.04-touch`.

En teléfonos se puede alternar entre catálogo y carrito. En pantallas amplias se muestran juntas ambas vistas. El catálogo busca por nombre, variante o SKU dentro de la sucursal activa y mantiene la búsqueda al paginar. Cada operación de servidor se vuelve a validar con el inventario y catálogo vigentes. La desconexión conserva el carrito de la pestaña y deja el guardado, la cotización y la confirmación disponibles cuando vuelve la conexión. El guardado y la confirmación conservan la clave de reintento de la misma operación.

## Prueba manual en Supabase local

1. Inicia el stack desechable según la [guía de cotización](phase-06-pos-cart.md) y publica una variante sintética con precio, disponibilidad y regla fiscal.
2. Abre `/pos` en un teléfono o en una ventana de unos 360 píxeles. Busca por nombre o SKU, selecciona una variante, ajusta la cantidad y usa **Agregar variante**.
3. Abre **Carrito** y verifica que puedas cotizar y guardar. Desconecta la red con el carrito abierto. Debe permanecer visible y el guardado se desactiva. Restablece la red, verifica que los controles se reactiven y guarda el pedido.
4. Para probar la confirmación y el folio, sigue la [guía de inventario sintético](phase-06-pos-confirmation.md).

`pnpm test` verifica la asignación de un descuento de dos centavos entre tres partidas en AT-X18. `tests/e2e/pos-cart.spec.ts` comprueba búsqueda, vista de 360 píxeles, área táctil de guardado, caída y recuperación de red, persistencia y confirmación. Todavía quedan la evidencia de cierre con los casos pendientes del catálogo y la reserva para preparaciones con receta y productos por lote.
