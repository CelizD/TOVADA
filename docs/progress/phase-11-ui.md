# Fase 11 / RD-11.05 — Pantallas de recetas y producción

- Fecha UTC: 2026-12-11
- Rama: `ccr-f5e32433-j9qjqt`; base `7588924`. Commit final: ver historial de la rama (sin PR todavía).
- Estado normativo: **implementing** (fase 11 no aceptada).
- Alcance: FR-12, FR-13, FR-14 (interfaz), FE-022 (parcial). Solo interfaz sobre rutas ya existentes; sin migraciones ni rutas nuevas.

## Qué hace
- `/inventory/recetas`: lista de recetas (publicada y borrador), detalle de una versión con ingredientes, rendimiento por línea, subrecetas y costo teórico. Si falta algún costo se dice "incompleto" y no se muestra costo por unidad. Publicar y descartar borrador usan las rutas existentes con versión esperada; los botones se deshabilitan sin permiso (`recipes.publish`, `recipes.manage`) o sin conexión. No se declara éxito hasta que el servidor confirma.
- `/inventory/produccion`: formulario (receta publicada, almacén de insumos, saldo sin lote que recibe lo producido, tandas, cantidad real opcional) y historial de las últimas 20. Valida decimales en cliente, un solo envío a la vez, una clave de idempotencia nueva por intento, y avisa si el costo quedó incompleto.
- Enlaces desde `/inventory`.

## Pruebas
- Local, con código de salida real: typecheck 0, lint 0, format:check 0, vitest 0, build 0.

## NO EJECUTADO / límites
- Playwright, axe y verificación visual de las dos pantallas (no hay E2E con sesión de inventario); sin captura en móvil.
- Edición del contenido del borrador (ingredientes, subrecetas), crear receta y nueva revisión desde la pantalla: las rutas existen, la interfaz no.
- Producción con saldo de salida con lote; paginación de recetas más allá de 100 y del historial más allá de 20.
- CI remoto (sin PR).

## Riesgos
- Sin prueba automatizada de interfaz, la accesibilidad (WCAG 2.2 AA) no está verificada.
- Los saldos se cargan hasta 100 por página; con más, la lista de saldos de salida puede quedar incompleta.

## Siguiente
Edición de borradores de receta en pantalla, o prueba E2E/axe de ambas pantallas, o cierre de la fase 11.
