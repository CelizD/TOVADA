# Estado vigente — 2026-12-07

- Fase 00: diseño aprobado; auditoría exhaustiva pendiente.
- Fase 01: candidato de cierre técnico; aprobación formal pendiente.
- Fase 02: verificada en CI; integración a `main` pendiente de PR protegido.

Última ejecución íntegra verificada de fase 02: [CI #47](https://github.com/CelizD/TOVADA/actions/runs/47729652126), commit `9bf6d246fcab48a834f30177ac51a1c78970c4c1`.

Migraciones versionadas, Supabase Auth, Data API, AT-X01, constraints, RLS, restauración y todas las puertas heredadas aprobaron en un stack local desechable, sin conexión a producción.

Consultar `phase-02-closure.md` para alcance, resultados y pendientes. Los documentos anteriores son históricos cuando contradicen este estado. Existe autorización explícita para PR y merge a `main` después de todas las puertas verdes; no existe autorización para modificar una base productiva ni desplegar producción.
