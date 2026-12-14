# Fase 11 — paquete de decisiones para el propietario

- Fecha UTC: 2026-12-13
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` f333ff3
- Estado: respuesta del propietario el 2026-12-14 («Apruebo D1, D2 y D4, D5 diferido»). D1, D2 y D4 aprobadas de forma provisional; D5 diferida; D3, D6 y D7 sin cambio. Este documento no acepta la fase 11.
- Insumos: [phase-11-closure.md](phase-11-closure.md), [api-contract-comparison.md](api-contract-comparison.md), ADR-022, ADR-023, ADR-024.

Cada fila indica qué se decide, mi recomendación, qué pasa si se aprueba y qué si se rechaza. Para responder basta indicar el número y «apruebo», «rechazo» o «cambio X». Las decisiones de impuestos, datos, seguridad y cambios incompatibles requieren aprobación humana (AGENTS.md §13); aquí las que aplican son 3 y 4.

## D1. ADR-022, decisiones 1 a 4 (administración de inventario)
- **Contenido:** permisos `warehouses.manage` y `stock.manage`; no archivar almacenes o artículos con existencias, reservas o cuarentena; estados de lote `active ↔ quarantined` con `recalled` terminal y disponible cero si no está activo o venció; unidades g, kg, ml, l y EA con conversión solo dentro de la misma dimensión.
- **Estado:** implementadas desde la fase 10 y cubiertas por pruebas SQL y unitarias; las decisiones 5 a 8 ya se aprobaron de forma provisional.
- **Recomendación:** aprobar de forma provisional, igual que las demás.
- **Si se aprueba:** el ADR-022 queda `approved (provisional)` completo. No cambia código.
- **Si se rechaza:** hay que replantear permisos, estados de lote o unidades, con migraciones nuevas (expand/contract).

## D2. ADR-023, decisión 8 (modificadores y rendimiento)
- **Contenido:** un modificador con cantidad propia reemplaza la línea y su rendimiento; si solo cambia el artículo, la línea conserva su rendimiento.
- **Estado:** implementada en RD-11.04 y probada (`phase11-pos-recipe.sql`).
- **Recomendación:** aprobar.
- **Si se rechaza:** cambiaría el cálculo de reservas de modificadores y habría que rehacer pruebas y reservas esperadas.

## D3. ADR-023, aprobación definitiva
- **Contenido:** el ADR-023 está aprobado de forma provisional (decisiones 1 a 7). Falta la aprobación definitiva, que según el propio ADR pide al técnico y la validación operativa.
- **Recomendación:** mantener provisional hasta la validación operativa con datos reales de un piloto; no hay evidencia aún de uso real.
- **Nota:** costo de mano de obra e indirectos sigue fuera (FE-024) hasta aprobar una política de costos; no se inventaron valores.

## D4. ADR-024 (contrato de API)
- **Contenido:** ver el ADR; el cotejo muestra 11 coincidencias exactas de 217 operaciones y 81 implementadas sin equivalente en la especificación, también en mesas, KDS, caja y devoluciones.
- **Opciones:** (A) actualizar la especificación a lo implementado en todos los módulos, sin alias; (B) alinear el código con la especificación; (C) alias.
- **Recomendación:** A, ampliando el ADR a todos los módulos. B cambia permisos sembrados, rutas, pantallas y E2E sin clientes que lo justifiquen.
- **Si se aprueba A:** el siguiente paso es editar la especificación (cambio de documento) y completar antes el cotejo de cuerpos, errores y permisos, que aún no se hizo.
- **Requiere:** propietario y técnico.

## D5. Alcance de FR-16 (producción)
- **Brecha:** falta orden planificada, reserva de insumos, aprobación, anulación y crear un lote como resultado; hoy `produce` es un comando atómico.
- **Opciones:** (A) diferir con aprobación, motivo y fecha de revisión (AGENTS.md §13); (B) implementarlo como corte 5 de la fase 11 antes de aceptarla; (C) moverlo a una fase posterior.
- **Recomendación:** A con revisión al terminar la fase 12, porque compras y transferencias alimentan el mismo flujo de insumos. Si el piloto necesita planificar producción, pasar a B.
- **Efecto:** sin esta decisión la fase 11 no puede cerrarse limpia; con A, FR-16 consta como diferido y no como cumplido.

## D6. Migraciones en ambientes remotos
- **Estado:** las migraciones de las fases 10 y 11 solo se probaron en bases locales y de CI; no se aplicaron a staging ni producción.
- **Necesita:** tu autorización específica, el destino (staging) y un plan de restauración (AGENTS.md §6). No toco ambientes remotos sin eso.
- **Recomendación:** aplicar primero en staging con una copia restaurable, y solo después hablar de producción. Riesgo conocido: las recetas con subrecetas empiezan a reservar la subreceta al desplegar, y una subreceta almacenada sin existencias en el almacén fuente hace rechazar el pedido.

## D7. Falla intermitente `pos-cart.spec.ts:739`
- **Estado:** falló en 3 de 5 intentos del PR #34 y en los PR #27 y #32; sin causa identificada. No se atribuye a la fase 11.
- **Recomendación:** investigarla cuando vuelva a fallar, con la evidencia que ahora conserva el CI, antes de aceptar la fase, porque oculta fallas reales.
- **No** se debe saltar ni desactivar la prueba.

## Resumen de recomendaciones
| # | Decisión | Recomendación |
|---|---|---|
| D1 | ADR-022, 1 a 4 | Aprobar (provisional) |
| D2 | ADR-023, 8 | Aprobar |
| D3 | ADR-023 definitivo | Mantener provisional |
| D4 | ADR-024 | Opción A, para todos los módulos |
| D5 | FR-16 | Diferir con revisión al terminar la fase 12 |
| D6 | Migraciones remotas | Staging primero, con plan de restauración |
| D7 | Prueba intermitente | Investigar al repetirse |

Aprobar D1 a D5 no acepta la fase 11: faltan además el cotejo completo de la API, la aplicación en staging y la evidencia de una prueba piloto.

## Respuesta del propietario (2026-12-14)
| # | Resultado | Registro |
|---|---|---|
| D1 | **Aprobada (provisional)** | ADR-022, decisiones 1 a 4 |
| D2 | **Aprobada (provisional)** | ADR-023, decisión 8 |
| D3 | Sin decisión: el ADR-023 sigue provisional (mi recomendación, sin cambio) | — |
| D4 | **Aprobada (provisional)**, opción A para todos los módulos; falta el técnico | ADR-024 |
| D5 | **Diferida** (FR-16); estado `deferred` | [phase-11-closure.md](phase-11-closure.md) |
| D6 | Sin autorización: no se tocan ambientes remotos | — |
| D7 | Abierta: el arreglo del botón está en `main` (PR #40); sin causa confirmada | — |

**D5, `deferred` (AGENTS.md §13):** el diferimiento es decisión del propietario. El motivo y la fecha de revisión no los dijo; son los que propuse: FR-16 (orden planificada, reserva de insumos, aprobación, anulación y lote resultado) se difiere porque `produce` cubre el flujo actual y compras y transferencias (fase 12) alimentan los mismos insumos; **revisión al terminar la fase 12**. Se pueden cambiar.

**Lo que no se hizo:** no se editó la API Specification (D4 pide antes completar el cotejo de cuerpos, errores y permisos), ni se aceptó la fase 11, ni se aplicaron migraciones remotas.
