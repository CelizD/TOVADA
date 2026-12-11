# Fase 11 / RD-11.04 — El POS reserva con rendimiento y subrecetas

- Fecha UTC: 2026-12-11
- Rama: `ccr-f5e32433-j9qjqt`; base `c07679d`. Commit final: ver historial de la rama (sin PR todavía).
- Estado normativo: **implementing** (fase 11 no aceptada). Decisión 7 aprobada de forma provisional; decisión 8 propuesta ([ADR-023](../adr/ADR-023-recipes-and-production.md)).
- Alcance: FR-12, FR-13, FR-14, BRD-027, FE-023, AT-11.

## Qué hace
- Migración `20261211210000_pos_recipe_expansion.sql`: `inventory.recipe_sub_plan` (lo que piden las subrecetas de una tanda, mismo recorrido que `production_plan`) y nueva `prepared_pos_demands` (rendimiento por ingrediente, subrecetas almacenadas y virtuales).
- El KDS no cambia: consume las reservas de la línea del pedido.
- Sin rutas nuevas ni cambios de contrato HTTP.

## Pruebas
- `tests/security/phase11-pos-recipe.sql` (en el script de CI): pan de 2 piezas reserva harina 0.25 kg (0.1 kg neto con rendimiento 0.8), azúcar 0.1 y masa 0.4 sin reservar otra vez la harina de la masa; pastel con masa virtual reserva harina 0.00625 y azúcar 0.025 sin tocar la masa; pedido de 100 panes rechazado completo y sin reservas; consumo de la cocina: 3 reservas, saldos exactos, masa al costo real (0.4 kg × 1.8125 = 0.725), segundo consumo sin efecto; cajero sin permisos de inventario ni recetas confirma; privilegios. Se comprobó que falla al cambiar un valor esperado.
- Regresión local con rc=0: phase06-pos-recipe, phase06-pos-confirm, phase06-pos-lots, phase09-kitchen, phase10-inventory/ledger/valuation/adjustments, phase11-recipes/recipe-cost/production, phase08-dining; carrera de producción 2 veces.

## NO EJECUTADO / límites
- CI remoto (sin PR); carreras de fases 06 a 10 contra el stack Supabase local; Playwright/E2E del POS y axe; migración en ambientes remotos.
- Productos con lotes en ingredientes de subrecetas dentro de un pedido; modificadores combinados con subrecetas.
- Vínculo con mermas (decisión contable pendiente, fase 13).

## Riesgos
- Reservar «hacia arriba» a 6 decimales puede retener hasta 10⁻⁶ de más por línea; nunca de menos.
- Recetas ya publicadas con subrecetas empiezan a reservar subrecetas al desplegar la migración: pedidos de productos con subreceta almacenada pueden rechazarse si no se produjo la masa.

## Siguiente
RD-11.05 propuesto: pantallas de recetas y producción (o cerrar la revisión de la fase 11 antes de seguir).
