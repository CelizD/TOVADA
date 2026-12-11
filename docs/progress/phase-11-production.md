# Fase 11 / RD-11.03 — Órdenes de producción, consumo sin duplicar y foto de costo

- Fecha UTC: 2026-12-11
- Rama: `ccr-f5e32433-j9qjqt`; base `74efc20`. Commit final: ver historial de la rama (sin PR todavía).
- Estado normativo: **implementing** (fase 11 no aceptada). Decisión 7 de [ADR-023](../adr/ADR-023-recipes-and-production.md) propuesta.
- Alcance: FR-12, FR-13, FR-14, BRD-020, BRD-052, FE-022, FE-024 (parcial), SECX-019.

## Qué hace
- Migración `20261211180000_production_orders.sql`: tipos de movimiento `production_out`/`production_in`, tablas inmutables `production_orders` y `production_order_lines`, `inventory.production_plan` (qué necesita una tanda sin contar dos veces), `inventory.produce`, lecturas `get_production_order` y `list_production_orders`, wrappers `api.*`, auditoría `inventory.production`.
- Rutas: `POST/GET /api/v1/inventory/production`, `GET /api/v1/inventory/production/{id}`; OpenAPI y esquemas.
- Orden de bloqueo: almacenes, artículos, saldos por id, valoraciones por (almacén, artículo).

## Pruebas
- `tests/security/phase11-production.sql` (en el script de CI): validaciones, todo o nada, idempotencia y conflicto, masa (2 tandas: 36.25 → 1.8125/kg), merma normal en el costo (19 de 20 kg → 1.90789474), pan con subreceta almacenada (la harina no se descuenta otra vez), pastel con subreceta virtual (5 % de la tanda), costo desconocido que queda nulo, ledger y valoración consistentes, movimientos con origen, paginación, permisos (lector no produce; con `stock.move` sí), otro tenant, inmutabilidad (incluso para el dueño de la tabla), auditoría sin costos y privilegios. Se comprobó que la prueba falla al cambiar un valor esperado.
- `scripts/check-phase11-production-race.sh` (en el script de CI): dos producciones compiten por la única tanda de harina (exactamente una gana, la otra no cambia nada) y la misma operación enviada dos veces tiene un efecto. Ejecutado 3 veces en local contra PostgreSQL 16 por 127.0.0.1.
- Regresión local con rc=0: phase11-recipes, phase11-recipe-cost, phase06-pos-recipe, phase06-pos-confirm, phase06-pos-lots, phase09-kitchen, phase10-inventory/ledger/valuation/adjustments, phase08-dining. Vitest 107 pruebas, lint, typecheck, build y format:check correctos.

## NO EJECUTADO / límites
- CI remoto (sin PR); las carreras de fases anteriores contra el stack Supabase local (solo ejecuté la nueva); Playwright/axe (no hay pantalla); migración en ambientes remotos.
- FEFO con lotes dentro de una producción (cubierto en fase 10 para salidas, no repetido aquí); salida a un saldo con lote.
- Anulación de órdenes; vínculo con mermas; POS/KDS con subrecetas y rendimiento (siguiente corte); asientos contables (fase 13).

## Riesgos
- POS/KDS siguen sin descontar subrecetas ni rendimiento: el stock de insumos puede divergir del teórico hasta el corte 4.
- Redondeo por línea (8 decimales) entre el total de la orden y el valor de existencias.
- Defecto de esquema de costos (6 vs 8 decimales) existía desde la fase 10; corregido aquí con prueba de regresión.

## Siguiente
RD-11.04: que el POS/KDS consuman subrecetas y rendimiento sin duplicar, y vínculo con mermas.
