# Estado vigente — 2026-12-07

- Fase 00: diseño aprobado; auditoría exhaustiva pendiente.
- Fase 01: candidato de cierre técnico; aprobación formal pendiente.
- Fase 02: cierre técnico en validación; no cerrada hasta CI y PR protegidos.

Última ejecución íntegra verificada de fase 02: [CI #45](https://github.com/CelizD/TOVADA/actions/runs/47724549062), commit `5769e2c7577e6a8c936f8ee6754065bcd135f738`. Esa ejecución cubrió PostgreSQL sintético; la validación real de Supabase preparada en `phase-02-closure.md` aún debe aprobar CI.

Las pruebas previas de constraints, RLS y restauración aprobaron. Las nuevas puertas reproducen migraciones versionadas y ejercitan Supabase Auth y Data API en un stack local desechable, sin conexión a producción.

Consultar `phase-02-closure.md` para alcance, resultados y pendientes. Los documentos anteriores son históricos cuando contradicen este estado. Existe autorización explícita para PR y merge a `main` después de todas las puertas verdes; no existe autorización para modificar una base productiva ni desplegar producción.
