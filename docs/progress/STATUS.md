# Estado vigente — 2026-12-07

- Fase 00: diseño aprobado; auditoría exhaustiva pendiente.
- Fase 01: candidato de cierre técnico; aprobación formal pendiente.
- Fase 02: integrada en `main` por el [PR #2](https://github.com/CelizD/TOVADA/pull/2).
- Fase 03: integrada en `main` por el [PR #3](https://github.com/CelizD/TOVADA/pull/3). Ver [acta de cierre](phase-03-closure.md).
- Fase 04: integrada en `main` por el [PR #4](https://github.com/CelizD/TOVADA/pull/4), con [CI #70](https://github.com/CelizD/TOVADA/actions/runs/47779897471) aprobado. Ver [acta de cierre](phase-04-closure.md).
- Fase 05: RD-05.01 validado en [CI #74](https://github.com/CelizD/TOVADA/actions/runs/47784871914), RD-05.02 en [CI #75](https://github.com/CelizD/TOVADA/actions/runs/47786241810) y las revisiones de precio y disponibilidad en [CI #76](https://github.com/CelizD/TOVADA/actions/runs/47787671452). Archivado, publicación y listas de precios aprobaron en `11a890aa5b8c6c368bdd3a328f5f888347a33290` ([CI #80](https://github.com/CelizD/TOVADA/actions/runs/47792990929)). Los casos de venta histórica, disponibilidad al confirmar y sustitución de ingredientes dependen de la integración con POS y recetas. Ver [guía de prueba](phase-05-catalog-modifiers.md) y [publicación y archivado](phase-05-catalog-lifecycle.md).
- Fase 06: corte de cotización de RD-06.01 en `feature/fase-6`, sobre el candidato de catálogo. Ver [guía de punto de venta](phase-06-pos-cart.md). El guardado y la consulta de borradores de RD-06.02 aprobaron en `d8444c86f23f6354d6727192af5cd0ac8470856e` ([CI #84](https://github.com/CelizD/TOVADA/actions/runs/47797976491)). La edición versionada aprobó en `35dc81d4d693d28c0018328a5ac506a21f670b8a` ([CI #86](https://github.com/CelizD/TOVADA/actions/runs/47800417022)). El contrato HTTP de borradores aprobó en `346542f76aba0a131002e25c87b28d322d25ad51` ([CI #88](https://github.com/CelizD/TOVADA/actions/runs/47805996296)). La reserva inicial de RD-06.03 aprobó en `27150df02295f2fdccd5aa0bb818fb4bdf7e7c2c` ([CI #90](https://github.com/CelizD/TOVADA/actions/runs/47808588934)). Su conexión HTTP y al POS aprobó en `6f360ab6d57e1c6e694e1b02c3d73ae2d81900a5` ([CI #92](https://github.com/CelizD/TOVADA/actions/runs/47817130226)). El POS táctil y la recuperación ante desconexión de RD-06.04 están en validación en `candidate/fase-6-rd-06.04-touch`. Ver [guía táctil](phase-06-pos-touch.md). Ver [alcance y evidencia](phase-06-pos-confirmation.md). Ver [pasos de prueba](phase-06-pos-drafts.md).

Validación de fase 02 en `main` por [CI #50](https://github.com/CelizD/TOVADA/actions/runs/47731744808), commit `773d9ea3662fd0ff2399c78e0071e6ee4ed7d7ca`.

Migraciones versionadas, Supabase Auth, Data API, AT-X01, constraints, RLS, restauración y todas las puertas heredadas aprobaron en un stack local desechable, sin conexión a producción.

Consultar `phase-02-closure.md` para el alcance y evidencias de fase 02. Las pruebas de fase 03 usan servicios desechables.
