# Fase 05 · RD-05.04

Las categorías pueden activarse después de que su categoría superior esté activa. El catálogo permite archivar categorías, productos y variantes con confirmación, alcance de empresa y comprobación de versión. Una categoría con productos o subcategorías activos queda protegida contra el archivado. Los SKU continúan reservados y las revisiones históricas de precio conservan sus referencias.

Al archivar un producto se bloquea la resolución de sus ofertas operativas, la programación de precios para sus variantes y el alta de nuevas variantes. Los registros históricos siguen disponibles en sus proyecciones administrativas. Los cambios de estado quedan en la auditoría privada con su versión, actor y valores anterior y nuevo.

Para probar el archivado, entra en **Catálogo**, abre **Cambiar estado** en el registro y confirma. El registro debe mostrarse como archivado al recargar y su SKU debe seguir reservado. Las pruebas cubren protección de categorías, aislamiento, conservación del precio, auditoría e invalidación para operaciones nuevas.

## Publicación

En **Catálogo → Publicación**, un usuario autorizado puede registrar una regla fiscal inicial con código, jurisdicción, tratamiento, tasa e inclusión explícitos. La aplicación no propone tasas por ubicación. Para publicar una variante debe existir una categoría activa, una versión fiscal efectiva, precio vigente en la moneda de la sucursal y disponibilidad vigente en el canal seleccionado. Los grupos obligatorios de modificadores deben tener opciones utilizables. La publicación activa el producto y la variante dentro de la misma transacción y registra los identificadores de las revisiones fiscal y de precio consultadas.

Para probar el flujo completo, activa la categoría, crea la regla fiscal con datos sintéticos, programa un precio y disponibilidad y, cuando sus vigencias hayan comenzado, intenta publicar. La prueba SQL realiza la publicación válida y los rechazos de configuración. La prueba del navegador confirma la captura de la regla y el rechazo cuando la categoría está en borrador.

La aprobación técnica de toda la Fase 05 requiere revisar los contratos y criterios restantes, incluidos los casos de referencia histórica y consumo de ingredientes ligados a POS y recetas. En este corte no hay cálculo fiscal comercial ni integración de venta.
