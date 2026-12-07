# Fase 06 · RD-06.02 · Borradores persistentes

La referencia de partida es `ecf1e28b06c9ec54af6a42503a63db4b5ce7a8c6`, con el [CI #81](https://github.com/CelizD/TOVADA/actions/runs/47793768895) aprobado. El guardado y la consulta aprobaron en `d8444c86f23f6354d6727192af5cd0ac8470856e` ([CI #84](https://github.com/CelizD/TOVADA/actions/runs/47797976491)). La edición aprobó en `35dc81d4d693d28c0018328a5ac506a21f670b8a` ([CI #86](https://github.com/CelizD/TOVADA/actions/runs/47800417022)).

La acción de `/pos` guarda un pedido en estado `draft`, versión inicial 1. PostgreSQL resuelve productos, precio vigente, tasa, modificadores y fecha operativa de la sucursal. Las partidas conservan los nombres, los identificadores de origen y los importes exactos usados por el cálculo del servidor. La lectura de un borrador usa esa captura incluso cuando la variante se archiva. El permiso de consulta se valida de forma independiente del permiso de creación.

La clave de guardado es única por empresa. La misma clave con los mismos datos normalizados devuelve el ID original. El reintento conserva la clave en la pestaña al recargar. El borrador y sus partidas se guardan en una transacción. La edición actualiza las partidas con el catálogo vigente, valida la versión esperada y conserva la versión anterior en PostgreSQL. El [contrato HTTP de borradores](../api/orders-v1.openapi.yaml) aprobó en `346542f76aba0a131002e25c87b28d322d25ad51` ([CI #88](https://github.com/CelizD/TOVADA/actions/runs/47805996296)). Los estados posteriores siguen pendientes. RD-06.03 aborda la confirmación y la reserva de stock.

## Prueba local

1. Usa el stack desechable y los pasos de [la guía de cotización](phase-06-pos-cart.md) para publicar una variante sintética con un precio y una regla fiscal.
2. Abre `/pos`, elige la variante, ajusta la cantidad y guarda el pedido.
3. Abre el borrador desde el enlace de guardado. Anota su referencia y el total. Recarga y verifica la misma referencia y total.
4. Regresa a `/pos` y abre la referencia desde la lista de borradores recientes, que muestra hasta 20.
5. Abre el borrador y elige **Editar borrador**. Ajusta la cantidad, selecciona **Actualizar cantidad** y **Guardar cambios al borrador**, y confirma que el identificador es el mismo, que la versión avanzó y que cambió el total. Si dos pestañas abren la misma versión antes de guardar, la segunda recibe un conflicto después de que la primera guarda.
6. Archiva la variante sintética y vuelve al enlace guardado. El borrador sigue mostrando las partidas y los importes originales.

Los casos SQL verifican guardado atómico, reintentos, conflicto, aislamiento y bloqueo de escritura directa. El flujo Playwright verifica persistencia tras limpiar el almacenamiento de sesión y reintentos concurrentes contra la Data API desechable. AT-X02 requiere la confirmación de RD-06.03.


## Prueba del contrato HTTP

En el stack desechable configura `TAVORA_AUTH_ORIGIN` con el origen de la aplicación y `TAVORA_ORDER_CURSOR_SECRET` con una clave aleatoria de al menos 32 bytes, solo del servidor. Usa la sesión del navegador y los encabezados `X-Tenant-Id` y `X-Branch-Id`. Para crear o editar envía JSON desde el mismo origen y una `Idempotency-Key` UUID. Una edición requiere la versión vigente. La clave de paginación se comparte entre instancias del mismo entorno.

Con una variante sintética publicada, crea el borrador mediante `POST /api/v1/orders`, consulta su detalle mediante `GET /api/v1/orders/{id}` y modifica sus líneas con `PATCH`. Comprueba HTTP 409 al repetir la edición con una clave nueva y versión vieja. En `GET /api/v1/orders?limit=1` usa `meta.nextCursor` para la página siguiente cuando haya más borradores. El caso Playwright `pos-cart.spec.ts` cubre estos pasos y verifica autorización, origen y cambio de sucursal o empresa.
