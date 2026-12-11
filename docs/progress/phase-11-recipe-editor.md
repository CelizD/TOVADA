# Fase 11 / RD-11.06 — Edición de recetas en pantalla

- Fecha UTC: 2026-12-11
- Rama: `ccr-f5e32433-j9qjqt`; base `f666a13`. Commit final: ver historial de la rama (sin PR todavía).
- Estado normativo: **implementing** (fase 11 no aceptada).
- Alcance: FR-12 (interfaz). Solo interfaz y validación en cliente sobre rutas existentes; sin migraciones ni rutas nuevas.

## Qué hace
- `/inventory/recetas`: crear una receta (nombre, artículo que produce, rendimiento y unidad), crear un nuevo borrador a partir de la versión publicada y editar el borrador: rendimiento, instrucciones, ingredientes (artículo, cantidad neta, unidad, rendimiento por ingrediente) y subrecetas (receta publicada, cantidad, unidad, almacenada o virtual).
- Las reglas viven en `apps/web/src/lib/recipe-draft.ts` (función pura): decimales hasta 6 posiciones, rendimiento por ingrediente en (0, 1], sin artículos ni subrecetas repetidos, límites 60/30/2000. Un borrador inválido nunca se convierte en cuerpo de solicitud.
- El servidor sigue siendo la autoridad (versión esperada, ciclos, permisos `recipes.manage`/`recipes.publish`). La pantalla no declara éxito hasta que el servidor confirma y recarga la versión.

## Pruebas
- `tests/unit/recipe-draft.test.ts` (5 pruebas): borrador válido acepta el esquema del comando, instrucciones vacías a null, errores listados y sin cuerpo, más de 6 decimales, subrecetas repetidas, ida y vuelta.
- Local, con código de salida real: typecheck 0, lint 0, format:check 0, vitest 0, build 0.

## NO EJECUTADO / límites
- Playwright, axe y verificación visual de las pantallas de recetas y producción (no hay Supabase local ni pruebas de componentes en el repositorio; queda pendiente un E2E con sesión).
- La interfaz no previene ciclos de subrecetas ni unidades incompatibles: lo rechaza el servidor y se muestra el mensaje genérico.
- Selectores limitados a 100 artículos y 100 recetas. La receta se crea con artículo de salida, no con variante.
- CI remoto (sin PR).

## Riesgos
- Sin E2E ni axe, la accesibilidad (WCAG 2.2 AA) de estas pantallas no está verificada.

## Siguiente
E2E con axe de recetas y producción (requiere fixture con sesión de inventario), o cierre de la fase 11.
