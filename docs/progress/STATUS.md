# Estado vigente — 2026-12-07

- Fase 00: diseño aprobado; auditoría exhaustiva pendiente.
- Fase 01: candidato de cierre técnico; aprobación formal pendiente.
- Fase 02: integrada en `main` por el [PR #2](https://github.com/CelizD/TOVADA/pull/2).
- Fase 03: RD-03.01 verificado en [CI #51](https://github.com/CelizD/TOVADA/actions/runs/47733332022). RD-03.02 en validación en `feature/fase-3`. Ver [registro de roles y permisos](phase-03-permissions.md).

Validación de fase 02 en `main` por [CI #50](https://github.com/CelizD/TOVADA/actions/runs/47731744808), commit `773d9ea3662fd0ff2399c78e0071e6ee4ed7d7ca`.

Migraciones versionadas, Supabase Auth, Data API, AT-X01, constraints, RLS, restauración y todas las puertas heredadas aprobaron en un stack local desechable, sin conexión a producción.

Consultar `phase-02-closure.md` para el alcance y evidencias de fase 02. Las pruebas de fase 03 usan servicios desechables.
