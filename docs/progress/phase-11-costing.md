# Fase 11 / RD-11.02 — Rendimiento y costo teórico de una versión de receta

- Fecha UTC: 2026-12-11
- Rama: `ccr-f5e32433-j9qjqt`; base `53b9c27`. Commit final: ver historial de la rama (sin PR todavía).
- Estado normativo: **implementing** (fase 11 no aceptada). Decisiones de [ADR-023](../adr/ADR-023-recipes-and-production.md) aprobadas de forma provisional.
- Alcance: FR-12, FR-13, FE-023, FE-024 (parcial: sin mano de obra), FT-09, BRD-055, SECX-019.

## Qué hace
- `recipe_lines.ingredient_yield numeric(7,6)` (0 < y ≤ 1, por omisión 1). La API de borrador acepta `yield` opcional por línea; la lectura de versión lo devuelve; las revisiones lo copian.
- `inventory.get_recipe_cost` / `api.get_recipe_cost` (solo lectura, recursiva, profundidad máxima 8) y ruta `GET …/recipes/versions/{id}/cost`.
- Cantidad bruta = neta / rendimiento (100 g netos con 0.8 → 125 g). Costo por línea redondeado a 8 decimales.
- Un costo desconocido no se trata como cero (`complete=false`, `costPerYield=null`).

## Pruebas
- `tests/security/phase11-recipe-cost.sql` (nuevo, en `scripts/check-phase02-supabase.sh`): FT-09 (125 g × 25 = 3.125), total 18.125 y 1.8125 por kg, borrador y publicada, revisión conserva rendimiento, costo desconocido, subreceta almacenada con y sin costo en inventario, virtual (5 %), permisos (solo recetas → prohibido; con existencias → permitido; solo existencias → prohibido), otro tenant, versión inexistente, auditoría sin costos y privilegios.
- Local (PostgreSQL 16): esa prueba y la regresión de phase11-recipes, phase06-pos-recipe, phase06-pos-confirm, phase06-pos-lots, phase09-kitchen, phase10-inventory/ledger/valuation/adjustments y phase08-dining terminaron con rc=0. Vitest 105 pruebas, lint, typecheck, build y format:check correctos.

## NO EJECUTADO / límites
- CI remoto de este corte (no hay PR). Playwright/axe (no hay pantalla de recetas). Migración no aplicada en ambientes remotos.
- Receta con variante real del catálogo; costo con varios almacenes y costos mezclados con cantidades sin costo en un mismo artículo (solo se promedian las cantidades con costo).
- Mano de obra e indirectos (FE-024) y mermas anormales: fuera de alcance.

## Riesgos
- POS y KDS descuentan sin rendimiento ni subrecetas hasta el corte 3 (inconsistencia conocida).
- El costo es el vigente, no histórico.

## Siguiente
RD-11.03: órdenes de producción, consumo sin duplicar y foto de costo.
