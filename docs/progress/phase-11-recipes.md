# Fase 11 / RD-11.01 — Recetas y subrecetas versionadas sin ciclos

- Fecha UTC: 2026-12-11
- Rama y commit base: `ccr-f5e32433-j9qjqt` sobre `main` 825c34f
- Estado normativo: **implementing** (corte 1 de 4). Nada está `verified`: falta CI y aceptación.
- Alcance: FR-12, FR-13; AT-12, AT-13 (ciclos) y base de AT-X08; BRD-002, BRD-020, BRD-021 (modo), BRD-055 (unidades compatibles); SECX-019. Decisiones en [ADR-023](../adr/ADR-023-recipes-and-production.md).
- Documentos leídos: AGENTS.md, Roadmap fase 11, MS FR-12/13/16/18 y AT, Business Rules §4–5, Financial Engine FE-023/024, Database Architecture (tablas de recetas), Master Prompt (matriz) y el código de las fases 06 y 10. Security, API, UI y Testing completos no se releyeron: lo que dependa de ellos queda por confirmar.

## Qué se construyó
- **Base de datos** (`supabase/migrations/20261211120000_recipes_authoring.sql`): permisos `recipes.read` y `recipes.manage` (el propietario los recibe; `recipes.publish` ya existía); ampliación solo-expand de `recipes` (destino por artículo terminado) y `recipe_versions` (unidad de rendimiento, instrucciones, versión de fila, autor); tabla `recipe_subrecipes` con trigger de guardia (versión publicada, sin ciclos, modo almacenado solo con artículo de salida); comandos `create_recipe`, `set_recipe_draft`, `new_recipe_revision`, `publish_recipe`, `discard_recipe_draft`; lecturas `list_recipes` y `get_recipe_version`; envoltorios `api.*`; propiedad del rol restringido `tavora_inventory_writer`, RLS y auditoría.
- **API** `/api/v1/inventory/recipes*` (5 rutas nuevas, 78 en total en OpenAPI): crear, listar, consultar versión, reemplazar borrador, publicar, descartar y crear revisión. Zod en entrada y salida, `Idempotency-Key`, decimales como cadenas.
- **Sin pantalla** en este corte. **Sin costo** en las lecturas.

## Verificación (local, PostgreSQL 16 desechable)
| Comando | Resultado |
|---|---|
| `psql … -f tests/security/phase11-recipes.sql` | pasa: aislamiento entre empresas, lector sin escritura ni publicación, idempotencia (misma clave igual / otra carga conflicto), borrador con versión esperada, validación de unidades, duplicados y cantidades, subrecetas almacenada y virtual con unidades, subreceta no publicada, ciclos directo e indirecto, revisión que no altera la versión 1 ni la subreceta fijada, inmutabilidad también para el dueño de la tabla, descarte, artículo archivado, paginación, auditoría sin costos y mínimo privilegio |
| suites SQL de fases 06, 08, 09 y 10 | pasan sin regresión |
| `pnpm test` | 103 pruebas Vitest pasan (3 nuevas de contratos de recetas) |
| `scripts/check-phase02-supabase.sh` completo | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI |

## Migraciones por ambiente
Ninguna aplicada a un ambiente remoto. Solo la base local desechable. Compatible hacia atrás: columnas nuevas con valor por defecto o nulas, tabla y funciones nuevas, y `variant_id` deja de ser obligatorio (el POS sigue uniendo por variante).

## NO EJECUTADO
- Cadena completa de `check-phase02-supabase.sh`, E2E, axe.
- Receta con variante de catálogo real (el destino por variante solo se probó con una variante inexistente); modo almacenado sobre una receta sin artículo de salida (no se puede construir sin variante; lo cubre el trigger).
- Concurrencia: dos borradores a la vez los frena el índice único parcial, sin prueba de carrera.

## Riesgos y límites
- Subrecetas fijadas a una versión: cambiarlas exige republicar las recetas que las usan.
- El POS y el KDS siguen con recetas directas; descontar subrecetas sin duplicar es el corte 3.
- Sin eventos en el outbox ni interfaz todavía.

## Siguiente
Corte 2 (RD-11.02): rendimiento y costo de una versión publicada (pérdida técnica FT-09, subrecetas expandidas, promedio ponderado), solo lectura.
