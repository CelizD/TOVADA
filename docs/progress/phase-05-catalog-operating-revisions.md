# Fase 05 · RD-05.03

**Catálogo → Precios y disponibilidad** permite programar un precio base por moneda y una excepción para la sucursal seleccionada. Una revisión posterior puede devolver la sucursal al precio base. La disponibilidad se programa por variante, sucursal y canal de venta. La pantalla usa horas UTC, muestra las revisiones recientes y permite cargar la variante en su contexto autorizado.

Cada revisión conserva su fecha efectiva, creador, moneda y valor exacto. La base usa importes decimales y solo acepta dos decimales en MXN y USD. El cambio exige la versión vigente de la variante y añade el historial y la auditoría en la misma transacción. Fechas duplicadas en el mismo alcance generan un conflicto, y la operación rechaza revisiones retroactivas. Para resolver el valor en un instante, la última excepción vigente de la sucursal prevalece sobre el precio base. Una revisión de retorno activa la herencia y los canales permanecen deshabilitados hasta recibir una revisión aplicable.

Esta entrega cubre las revisiones base y por sucursal. Las listas con prioridades configurables aún no se habilitan. Una disponibilidad configurada no publica una variante. Las reglas de publicación se desarrollan en RD-05.04, y la elegibilidad de venta se vuelve a validar al implementar POS y los canales.

## Prueba manual

1. Sigue la [guía de prueba del catálogo](phase-05-catalog-modifiers.md) y crea una variante.
2. Abre **Precios y disponibilidad** y selecciona su SKU. Programa un precio en MXN con una hora UTC futura.
3. Programa otra revisión para la sucursal, y habilita el punto de venta para la misma variante. El historial debe mostrar las revisiones por separado. Que dos precios del mismo alcance tengan el mismo inicio debe devolver un conflicto.
4. Las pruebas aisladas verifican importe exacto, prioridad por sucursal, herencia, disponibilidad por canal, conflictos, auditoría y separación entre empresas.
