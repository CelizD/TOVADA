# Fase 11 / RD-11.07 — E2E y accesibilidad de recetas y producción

- Fecha UTC: 2026-12-11
- Rama: `ccr-f5e32433-j9qjqt`; base `830eed9`. Commit final: ver historial de la rama (sin PR todavía).
- Estado normativo: **implementing** (fase 11 no aceptada).
- Alcance: evidencia de interfaz para FR-12, FR-13, FR-14; AGENTS.md §10 (WCAG 2.2 AA, estados, no mostrar éxito antes de confirmación).

## Qué agrega
- `tests/e2e/inventory-recipes.spec.ts`, incluido en el paso E2E de Supabase aislado de `.github/workflows/ci.yml`. Una sola persona propietaria recorre, con datos sintéticos creados por los mismos comandos `api.*` que usan las pantallas (almacén, harina con 50 kg a 2.00, artículo de masa, saldos):
  1. `/inventory/recetas` vacía (estado vacío) con axe.
  2. Crear receta, abrir el borrador, ver que un ingrediente sin artículo se rechaza en cliente sin enviar nada, completar el ingrediente, guardar, ver el costo teórico (6 kg × 2.00 = 12), axe.
  3. Publicar, recargar y comprobar que sigue publicada, axe.
  4. `/inventory/produccion` vacía con axe, registrar una tanda (confirmación "con costo completo"), recargar, ver la fila del historial con 10 (el servidor devuelve la cantidad sin ceros sobrantes), axe.
  5. Axe de nuevo en viewport móvil 375 px (producción y recetas).
- Axe con las etiquetas WCAG 2.0/2.1/2.2 A y AA, igual que `accessibility.spec.ts`; cualquier violación falla la prueba.

## Verificación
- Local, con código de salida real: typecheck 0, lint 0, format:check 0.
- **NO EJECUTADO**: la propia prueba. No hay daemon de Docker ni Supabase CLI en este entorno, así que nunca se ha corrido, ni contra la base ni contra el navegador. Su primer resultado real fue el CI del PR #34 en `d68f2b8`: falló en el primer encabezado de `/inventory/recetas` (no apareció) porque la prueba navegaba antes de que se confirmara la sucursal elegida; los otros 7 E2E pasaron. Se corrigió esperando la confirmación, como hace el E2E del POS. Esa corrección tampoco se ha ejecutado todavía. Puede fallar por selectores o por violaciones de axe que aún no conozco; cualquier violación se corrige en la interfaz, no se relaja la prueba.

## Límites
- No cubre permisos distintos al de propietario (lector sin `stock.move`, sin `recipes.publish`), ni conflicto de versión, ni sin conexión.
- No cubre subrecetas ni producción con saldo con lote, ni la paginación.
- Solo dos viewports (escritorio por defecto y 375 px).

## Siguiente
Si el CI aprueba, la fase 11 queda con interfaz verificada y le falta el vínculo con mermas (decisión contable, fase 13), decisiones pendientes de ADR y aprobación humana.

## Historial de ejecución del CI (PR #34)
- `d68f2b8`: falló al abrir `/inventory/recetas` (se navegaba antes de confirmar la sucursal).
- `b567a80`: pasó la creación, el borrador, el costo, la publicación y la producción, con axe en cada paso; falló al comprobar la cantidad del historial porque esperaba `10.000000` y el servidor devuelve `10` (`trim_scale`). Defecto de la expectativa de la prueba, no del producto. Corregido a la celda exacta `10`.
- `f3f2652`, primer intento: pasó `inventory-recipes` (7 de 8); falló `pos-cart.spec.ts:739` ("Pedido confirmado", 5 s), la tercera vez que esa prueba falla en ese punto (PR #27, #32 y #34). Un re-run, que falló en otro paso: `tests/security/phase08-dining.sql:271`. Esa prueba buscaba la subcadena `664` en el JSON de eventos de reservación, y los UUID aleatorios en hexadecimal pueden contenerla por azar. Se cambió a las cadenas exactas del teléfono sintético (`664 555`, `555 01`) y se demostró en local que la condición vieja daba falso positivo con un UUID y la nueva no, sin dejar de detectar un teléfono filtrado.
- **Sigue abierto, sin causa de fondo identificada**: la intermitencia de `pos-cart.spec.ts:739` (no se ha investigado; no se atribuye a este PR sin evidencia).
- `2f02755`: pasó el SQL de la fase 08; volvió a fallar `pos-cart.spec.ts:739` (cuarta vez en ese punto; 2 de 3 intentos en este PR). El log no tiene detalle y el job no conservaba evidencia de los E2E que fallan, así que no se conoce la causa. Para que el próximo fallo sea diagnosticable se agregó, sin cambiar ninguna prueba: captura de pantalla en fallo (`playwright.config.ts`) y un paso `Upload failed E2E evidence` (solo en fallo) que sube `error-context.md` (con la instantánea de la página) y las capturas. Hipótesis sin verificar: espera de 5 s insuficiente bajo carga, o clic antes de la hidratación del botón "Confirmar y reservar".
