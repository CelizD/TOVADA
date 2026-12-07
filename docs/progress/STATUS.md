# Estado vigente — 2026-12-07

- Fase 00: diseño aprobado; auditoría exhaustiva pendiente.
- Fase 01: candidato de cierre técnico; aprobación formal pendiente.
- Fase 02: integrada en `main` por el [PR #2](https://github.com/CelizD/TOVADA/pull/2).
- Fase 03: integrada en `main` por el [PR #3](https://github.com/CelizD/TOVADA/pull/3). Ver [acta de cierre](phase-03-closure.md).
- Fase 04: integrada en `main` por el [PR #4](https://github.com/CelizD/TOVADA/pull/4), con [CI #70](https://github.com/CelizD/TOVADA/actions/runs/47779897471) aprobado. Ver [acta de cierre](phase-04-closure.md).
- Fase 05: candidato de cierre técnico en [PR #5](https://github.com/CelizD/TOVADA/pull/5), con [CI #95](https://github.com/CelizD/TOVADA/actions/runs/47830414647) aprobado. Cierre definitivo pendiente de AT-08 a AT-11 según evidencia disponible. Ver [acta candidata](phase-05-closure.md).

Validación de fase 02 en `main` por [CI #50](https://github.com/CelizD/TOVADA/actions/runs/47731744808), commit `773d9ea3662fd0ff2399c78e0071e6ee4ed7d7ca`.

Migraciones versionadas, Supabase Auth, Data API, AT-X01, constraints, RLS, restauración y todas las puertas heredadas aprobaron en un stack local desechable, sin conexión a producción.

Consultar `phase-02-closure.md` para el alcance y evidencias de fase 02. Las pruebas de fase 03 usan servicios desechables.
