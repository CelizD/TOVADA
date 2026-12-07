# Fase 05 · RD-05.03

**Catálogo → Precios y disponibilidad** permite programar un precio base por moneda y una excepción para la sucursal seleccionada. Una revisión posterior puede devolver la sucursal al precio base. La disponibilidad se programa por variante, sucursal y canal de venta. La pantalla usa horas UTC, muestra las revisiones recientes y permite cargar la variante en su contexto autorizado.

Cada revisión conserva su fecha efectiva, creador, moneda y valor exacto. La base usa importes decimales y solo acepta dos decimales en MXN y USD. El cambio exige la versión vigente de la variante y añade el historial y la auditoría en la misma transacción. Fechas duplicadas en el mismo alcance generan un conflicto, y la operación rechaza revisiones retroactivas. Para resolver el valor en un instante, la última excepción vigente de la sucursal prevalece sobre el precio base. Una revisión de retorno activa la herencia y los canales permanecen deshabilitados hasta recibir una revisión aplicable.

Las listas aplican precios temporales a una variante, moneda y sucursal, con prioridad explícita entre 1 y 100. Mientras esté vigente, la lista de mayor prioridad prevalece sobre las revisiones de sucursal y empresa. Se rechazan los periodos superpuestos de igual prioridad para la misma variante, sucursal y moneda. Al vencer la lista se vuelve a evaluar el precio vigente de sucursal o empresa. Una disponibilidad configurada no publica una variante. La publicación tiene sus propias [validaciones](phase-05-catalog-lifecycle.md) y la elegibilidad de venta volverá a comprobarse en POS y los canales.

## Prueba manual

1. Sigue la [guía de prueba del catálogo](phase-05-catalog-modifiers.md) y crea una variante.
2. Abre **Precios y disponibilidad** y selecciona su SKU. Programa un precio en MXN con una hora UTC futura.
3. Programa otra revisión para la sucursal, y habilita el punto de venta para la misma variante. El historial debe mostrar las revisiones por separado. Que dos precios del mismo alcance tengan el mismo inicio debe devolver un conflicto.
4. Abre **Listas de precios**, crea una lista con fecha futura y prioridad, selecciona la variante y asígnale un precio en la sucursal. En la lista de la variante debe aparecer el importe y la prioridad.
5. Las pruebas aisladas verifican importe exacto, prioridad, herencia, vencimiento, disponibilidad por canal, conflictos, auditoría y separación entre empresas.
