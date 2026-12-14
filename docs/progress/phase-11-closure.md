# Fase 11 · Expediente de revisión de cierre (recetas y producción)

- Fecha UTC: 2026-12-12
- Modo: AUDITAR (revisión de lo construido contra Roadmap y especificaciones; sin cambios de código ni de migraciones).
- Rama y commit base: `main` en `6957f21` (PR #34); la rama de trabajo tiene el mismo árbol (`5816fc2`, fusión de sincronización).
- Estado normativo: **implementing**. La fase **no está aceptada** y este documento no la acepta. No autoriza producción, costeo contable ni uso fiscal.
- Documentos leídos: AGENTS.md, Roadmap (Fase 11), Master Specification (FR-12, 13, 14, 16, 18; AT-X08), Business Rules (BRD-020, 027, 052), Financial Engine (FE-022, 024), API Specification (FR-12, 13), ADR-022, ADR-023, `REGISTER.md` y los registros `phase-11-*.md`. No se reconstruyó ninguna especificación de memoria.

## 1. Qué se entregó y dónde

| Corte | PR (commit de fusión) | Contenido | Registro |
|---|---|---|---|
| RD-11.01 | #28 (`7bbb906`) | recetas y subrecetas versionadas, sin ciclos, publicación inmutable | [recipes](phase-11-recipes.md) |
| RD-11.02 | #29 (`1c073e7`) | rendimiento por ingrediente, costo teórico, costo desconocido nunca es cero | [costing](phase-11-costing.md) |
| RD-11.03 | #30 (`e9e0253`) | órdenes de producción con costo real, consumo FEFO, salida con costo, tablas inmutables | [production](phase-11-production.md) |
| RD-11.04 | #31 (`e810727`) | el POS reserva con rendimiento y subrecetas sin descontar dos veces | [pos-expansion](phase-11-pos-expansion.md) |
| RD-11.05 a 07 | #32, #33, #34 (`f666a13`, `830eed9`, `6957f21`) | pantallas de recetas y producción, edición de borradores, E2E con axe | [ui](phase-11-ui.md), [recipe-editor](phase-11-recipe-editor.md), [e2e](phase-11-e2e.md) |

Nota de trazabilidad: el Roadmap define solo RD-11.01 a RD-11.04. Los cortes que aquí se llaman RD-11.05 a RD-11.07 (interfaz y E2E) **no son tareas del Roadmap**; son cortes de trabajo añadidos para dar interfaz a lo anterior. Además, los cuatro primeros cortes no coinciden uno a uno con el texto del Roadmap: RD-11.03 pide «producción y merma» y la merma no se vinculó (ver §3).

Migraciones de la fase (reproducibles desde cero; **solo aplicadas en bases desechables de CI y local**, ninguna en un ambiente remoto): `20261211120000_recipes_authoring`, `20261211150000_recipe_costing`, `20261211180000_production_orders`, `20261211210000_pos_recipe_expansion` (4 archivos; el arnés local reconstruye 47 migraciones en total).

## 2. Evidencia reproducida en esta revisión

Ejecutada sobre el árbol de `main` (`6957f21`), PostgreSQL 16 local, el 2026-12-12:

| Comando | Resultado |
|---|---|
| Reconstrucción desde cero de todas las migraciones | OK, 47 migraciones |
| `tests/security/`: phase11-recipes, phase11-recipe-cost, phase11-production, phase11-pos-recipe | rc=0 las cuatro |
| `tests/security/`: phase06-pos-recipe, phase06-pos-confirm, phase09-kitchen, phase10-inventory, phase10-ledger, phase10-valuation, phase10-adjustments | rc=0 las siete |
| `scripts/check-phase11-production-race.sh` | pasa (una sola tanda de harina va a una sola producción; la misma operación enviada dos veces tiene un efecto) |
| typecheck, lint, format:check, `sha256sum -c SHA256SUMS.txt` | código de salida 0 las cuatro |
| `pnpm test` (Vitest) | 112 pruebas pasan |

CI remoto: verde en el PR #28 a #34 antes de cada fusión (en #34, en `5ba59d8`, tras los arreglos descritos en [e2e](phase-11-e2e.md)). El E2E `tests/e2e/inventory-recipes.spec.ts` (crear receta, editar borrador, costo, publicar, producir, historial; axe WCAG 2.0/2.1/2.2 A y AA en cada estado y a 375 px) pasó en CI.

## 3. Cobertura frente a la especificación

| Requisito | Estado | Evidencia y brecha |
|---|---|---|
| FR-12 Recetas | **Cubierto con brechas** | Versiones publicadas inmutables, ingredientes con unidad, cantidad, rendimiento por ingrediente (pérdida técnica), instrucciones y costo teórico: SQL de recetas y costo. La receta se asocia a un artículo de salida y a una variante; la pantalla solo crea por artículo de salida. |
| AT-12 / AT-X08 (cambio de receta posterior) | **Cubierto con prueba SQL** | Verificado en `phase11-pos-recipe.sql`: se publican las revisiones 2 de pan y masa entre la confirmación y la preparación; las reservas de la venta no cambian, la línea conserva su revisión, la orden de producción terminada es idéntica a su foto previa, el costo de la masa revisión 2 difiere del de la 1 y el consumo posterior usa las reservas congeladas. Al apuntar el producto a la revisión 2, una venta confirmada antes conserva la 1 y una confirmada después usa la 2. Mutaciones de valores esperados hacen fallar la prueba. No ejecutado en CI todavía.
| FR-13 Subrecetas, AT-13 | **Cubierto** | Ciclos directos e indirectos rechazados; modo almacenada y virtual; no se descuentan dos veces los insumos de una subreceta ya producida (producción y POS). |
| FR-16 Producción, AT-16 | **Parcial** | Verificado: producción inmediata con consumo FEFO, salida con costo real (costo total / salida real), responsable registrado, venta posterior descuenta el producto terminado y no los insumos originales. **No existe**: orden planificada, reserva previa de insumos, aprobación, anulación de órdenes, creación de un lote resultante dentro de la orden (la salida puede ir a un saldo con lote que ya existe, la pantalla solo ofrece saldos sin lote), costos directos e indirectos (FE-024: solo se costean los insumos). |
| FR-18 Mermas, AT-18 | **Parcial, fuera de esta fase** | Las mermas de ajuste (motivo, cantidad, lote, responsable, aprobación, libro) vienen de la fase 10. En la fase 11 la merma normal de producción integra el costo del lote. **No se vinculó** la merma anormal ni el costo de la merma frente al gasto (AT-18, sin duplicar gasto); depende de una decisión contable de la fase 13. No revisé si existe evidencia opcional ni la separación de devolución no reutilizable. |
| Salida del Roadmap: AT-X08 y conciliación de cantidades | **Parcial** | AT-X08 cubierto por prueba SQL (arriba). La prueba de producción comprueba que libro y valoración quedan consistentes; no ejecuté `reconcile_inventory` completa sobre un escenario con subrecetas. |
| BRD-020, BRD-027, BRD-052 | **Cubierto** | Receta inmutable y acíclica con unidades compatibles; el consumo se aplica una vez (repetirlo devuelve 0); el consumo de producción usa solo lo disponible (físico menos reservado menos cuarentena). |
| FE-022 | **Cubierto** | Promedio ponderado por artículo y almacén, la producción entra por el libro de valoración. |
| FE-024 | **Parcial** | Costo de lote con insumos reales y merma normal; sin costos directos ni indirectos, sin política de asignación. |
| SECX-019 | **Cubierto en lo implementado** | Movimientos, órdenes y líneas inmutables incluso para el dueño de la tabla; comandos atómicos con idempotencia y bloqueo en orden. |
| Aislamiento entre empresas | **Cubierto en SQL** | Pruebas con usuarios de dos empresas y con un lector sin `stock.move`. |

## 4. Divergencias y decisiones por registrar

1. **Contrato de API distinto del de la especificación (no registrado antes).** La API Specification §FR-12/13 define `/recipes`, `/recipes/{id}/versions`, `/recipes/{id}/publish`, `/subrecipes…` y los permisos `recipes.write` y `subrecipes.*`. Lo implementado usa `/api/v1/inventory/recipes`, `/recipes/versions/{id}` (con `/publish`, `/discard`, `/cost`), `/recipes/{id}/revisions`, no tiene rutas `/subrecipes` (una subreceta es una receta con modo) y usa los permisos `recipes.read`, `recipes.manage` y `recipes.publish`. `POST /recipes` acepta `outputItemId` además de `variantId`. Impacto: un cliente escrito contra la especificación no funcionaría. Propuesta: decidir por ADR si se actualiza la especificación a lo implementado o se agregan alias; ninguna de las dos se hizo. Requiere decisión del propietario y del técnico. Propuesta formal: [ADR-024](../adr/ADR-024-inventory-api-contract-divergence.md) (proposed, sin aprobar).
2. **Decisión 8 del ADR-023** (un modificador con cantidad propia reemplaza la línea y su rendimiento): propuesta, sin aprobar.
3. **ADR-022**, decisiones 1 a 4: propuestas. **ADR-023**: aprobado solo de forma provisional (decisión 7, producir con `stock.move`, aceptada por el propietario el 2026-12-11).
4. **Merma anormal y costo de la merma**: clasificación contable pendiente de la fase 13.

## 5. Pendiente para aceptar la fase

1. Resolver la divergencia de contrato de API (§4.1) con ADR aprobado.
2. Decidir si FR-16 exige orden planificada, reserva de insumos, aprobación y anulación en esta fase o se difieren con fecha de revisión (un `deferred` exige aprobación, motivo y fecha).
3. ~~Prueba de AT-X08 sobre una venta confirmada~~ — hecha en `phase11-pos-recipe.sql` (pendiente de CI).
4. Decisión 8 del ADR-023 y decisiones 1 a 4 del ADR-022.
5. Vínculo con mermas y asiento de la merma anormal (fase 13).
6. E2E de roles distintos al propietario (lector, sin `recipes.publish`), conflicto de versión, subrecetas y saldos con lote en las pantallas; sin conexión.
7. Aprobación formal de la fase por el propietario, con aprobador y fecha en el REGISTER.
8. Migraciones aún sin aplicar en staging o producción; requieren plan de restauración y autorización específica.

## 6. Riesgos conocidos

- Al desplegar, las recetas publicadas con subrecetas empezarán a reservar la subreceta: una subreceta almacenada exige existencias del artículo terminado en el almacén de origen del producto, y sin ellas la confirmación del pedido se rechaza.
- Redondear hacia arriba puede reservar hasta 1e-6 de más por línea.
- Redondeo por línea (8 decimales) entre el total de una orden y el valor de existencias.
- **Intermitencia de `tests/e2e/pos-cart.spec.ts:739`** (espera "Pedido confirmado" 5 s): falló en los PR #27, #32 y #34 (3 de 5 intentos en este último) y pasa al repetir. **No se conoce su causa**; no se atribuye a la fase 11 sin evidencia. El CI ahora conserva `error-context.md` y capturas cuando un E2E falla.
- La accesibilidad cubre un flujo con rol de propietario y dos anchos de pantalla; no hay revisión manual con lector de pantalla.
- Sin pruebas de carga, sin offline (fase 21), sin eventos en el outbox para producción.

## 7. Continuidad

- Estado del trabajo: todo lo de la fase está en `main`. Con este documento no queda código de la fase 11 pendiente en la rama de trabajo.
- Próxima tarea sugerida, sin ejecutarla: la prueba de AT-X08 (§5.3) y la decisión de contrato de API (§4.1) antes de pedir la aceptación; después, la fase 12 (compras y transferencias) solo si el propietario decide avanzar sin cerrar los puntos anteriores.

## Actualización 2026-12-14: decisiones del propietario
Ver [phase-11-decisions.md](phase-11-decisions.md). Aprobadas de forma provisional: ADR-022 (decisiones 1 a 4), ADR-023 (decisión 8) y ADR-024 (opción A, falta el técnico). **FR-16 queda `deferred`** con revisión al terminar la fase 12 (motivo y fecha propuestos por mí, a confirmar). La fase 11 sigue **sin aceptarse**: faltan el cotejo de cuerpos y permisos de la API, la edición de la especificación, las migraciones en staging, la evidencia de un piloto y el seguimiento de la prueba intermitente.
