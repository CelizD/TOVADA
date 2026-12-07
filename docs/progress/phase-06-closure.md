# Fase 06 · Evidencia de aceptación técnica del POS

El corte para pruebas es `fdfd7337e76ab2bdfdc68e57bff52d0b8c5b2b2e` en `feature/fase-6`. Ver [CI #101](https://github.com/CelizD/TOVADA/actions/runs/47841670094).

| Caso | Resultado acreditado | Evidencia y prueba |
|---|---|---|
| AT-X02 | Veinte reintentos de la confirmación conservan un pedido, una reserva y un evento. | `tests/security/phase06-pos-confirm.sql`, ejecutado por CI con Supabase desechable |
| AT-X18 | El descuento de dos centavos se distribuye entre tres líneas y el total reconcilia. | `tests/unit/quote.test.ts`, ejecutado por CI |
| AT-08, corte POS | Archivar el producto vendido conserva el pedido confirmado y su folio. | `tests/security/phase06-pos-lots.sql`, ejecutado por CI |
| AT-10, corte POS | Una oferta archivada o que perdió disponibilidad impide confirmar un borrador anterior. | `tests/security/phase06-pos-confirm.sql`, ejecutado por CI |
| AT-11, corte directo | La opción de avena sustituye la leche original y queda registrada la versión de receta. | `tests/security/phase06-pos-recipe.sql`, ejecutado por CI |

La [guía táctil](phase-06-pos-touch.md) reproduce el flujo básico. Las guías de [confirmación](phase-06-pos-confirmation.md), [lotes](phase-06-pos-lots.md) y [receta](phase-06-pos-recipe.md) describen los datos sintéticos y las verificaciones especializadas.

El [PR #5](https://github.com/CelizD/TOVADA/pull/5) sigue en borrador hasta resolver la aceptación integral de tienda, que el roadmap asigna a RD-16.03. Falta la aprobación de cierre y la integración del catálogo. El hito técnico de este corte permite probar el primer caso de caja en un stack desechable. La gestión de recetas y las pruebas en terminal física siguen pendientes.
