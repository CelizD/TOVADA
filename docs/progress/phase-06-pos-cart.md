# Fase 06 · RD-06.01, corte inicial

`feature/fase-6` parte del catálogo de `feature/fase-5` y agrega una cotización autenticada en **Mi cuenta → Punto de venta**. El carrito conserva líneas en el navegador para la sesión y sucursal actuales. Puede recargarse y volver a cotizar aunque haya cambiado un precio. Los importes anteriores no quedan como autoridad de venta.

Para cotizar, el servidor verifica empresa y sucursal, permiso `orders.create`, variante publicada, categoría activa, disponibilidad POS, precio vigente y regla fiscal efectiva. Los modificadores se comprueban con los límites, alcances y exclusiones del grupo. El cliente envía cantidades e identificadores. El servidor obtiene importes y tasas desde Supabase en el mismo instante y calcula con decimales racionales exactos. Los centavos residuales se asignan por mayor resto con desempate de UUID.

## Prueba manual en el entorno local

1. Sigue la [guía de prueba del catálogo](phase-05-catalog-modifiers.md). Activa una categoría y prepara una variante con precio, disponibilidad POS y una regla fiscal sintética.
2. En **Publicación**, confirma la variante cuando el precio y la disponibilidad estén vigentes.
3. Abre **Punto de venta**, agrega la variante y elige una cantidad. Pulsa **Calcular cotización** para ver subtotal, impuestos y total en la moneda de la sucursal.
4. Recarga el navegador para comprobar que las líneas se conservan. Cotiza otra vez para consultar los valores vigentes. Archiva la variante desde Catálogo y verifica que una nueva cotización la rechace.

Esta entrega es una cotización de borrador. El pedido persistente, sus snapshots, la reserva idempotente de stock, los cobros y la ejecución comercial pertenecen a los siguientes bloques. Las pruebas de aceptación de esos flujos siguen pendientes.
