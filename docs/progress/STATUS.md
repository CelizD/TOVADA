# Estado vigente — 2026-12-07

- Fase 00: diseño aprobado; auditoría exhaustiva pendiente.
- Fase 01: candidato de cierre técnico; aprobación formal pendiente.
- Fase 02: integrada en `main` por el [PR #2](https://github.com/CelizD/TOVADA/pull/2).
- Fase 03: cierre técnico verificado. RD-03.01 a RD-03.04, revocación y AT-X12 aprobados en [CI #55](https://github.com/CelizD/TOVADA/actions/runs/47737898031). El [acta de cierre](phase-03-closure.md) registra la evidencia y las condiciones de integración a `main`.
- Fase 04: RD-04.01 validado por [CI #60](https://github.com/CelizD/TOVADA/actions/runs/47745963781) y RD-04.02 por [CI #61](https://github.com/CelizD/TOVADA/actions/runs/47751532935). RD-04.03 validado por [CI #64](https://github.com/CelizD/TOVADA/actions/runs/47756164449). RD-04.04 enviado a validación en `feature/fase-4`. Ver [auditoría de configuración](phase-04-configuration-audit.md).

Validación de fase 02 en `main` por [CI #50](https://github.com/CelizD/TOVADA/actions/runs/47731744808), commit `773d9ea3662fd0ff2399c78e0071e6ee4ed7d7ca`.

Migraciones versionadas, Supabase Auth, Data API, AT-X01, constraints, RLS, restauración y todas las puertas heredadas aprobaron en un stack local desechable, sin conexión a producción.

Consultar `phase-02-closure.md` para el alcance y evidencias de fase 02. Las pruebas de fase 03 usan servicios desechables.
