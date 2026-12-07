# Fase 02 — Acta de cierre técnico

- Fecha UTC: 2026-12-07
- Rama y commit base: `feature/fase-2` / `5769e2c7577e6a8c936f8ee6754065bcd135f738`
- Commit técnico validado: `9bf6d246fcab48a834f30177ac51a1c78970c4c1`
- Estado normativo: verified; integración a `main` pendiente de PR protegido
- Alcance: RD-02.01–04, BR-01, SEC-02, SECX-010–018, DB-01–06, DB-T01–20 y AT-X01

## Entrega preparada

- Historial de tres migraciones creado con Supabase CLI 3.5.0.
- Configuración local versionada con exposición exclusiva del esquema de proyecciones `api`; `core` no se expone.
- Reproducción desde cero con `supabase db reset --no-seed`.
- Dos usuarios creados mediante Supabase Auth local y consultas reales mediante Data API con sus JWT.
- AT-X01 cubre acceso directo por ID de tenant y sucursal ajenos, aislamiento positivo de ambos usuarios, anonimato, escritura denegada, esquema privado y revocación inmediata de membresía.
- Conservación de las pruebas PostgreSQL sintéticas de constraints, RLS y restauración como defensa adicional.

## Ambientes y límites

El stack de Supabase se crea dentro del runner desechable de GitHub Actions. No se vincula ningún proyecto remoto, no se ejecuta `db push --remote` y no se modifica producción. La restauración acreditada sigue siendo local y no establece RPO/RTO productivos. La matriz completa de roles y sesiones corresponde a fase 03.

## Evidencia firmada

- [CI #47](https://github.com/CelizD/TOVADA/actions/runs/47729652126) aprobó el commit técnico exacto.
- Supabase Auth, Data API, AT-X01, migraciones desde cero, constraints, RLS y restauración: aprobados.
- Lint, TypeScript, formato, 24 pruebas unitarias, build, E2E y accesibilidad: aprobados.
- Contenedor endurecido, Trivy, Docker Scout, SBOM, licencias e identidad de build: aprobados.
- Manifiesto raíz SHA256 regenerado y verificado.

## Integración autorizada

El propietario autorizó explícitamente el cierre y merge. La fase queda técnicamente verificada; sólo se declarará integrada cuando el commit documental y el Pull Request hacia `main` conserven todos los checks verdes. No se autoriza despliegue ni cambio de base productiva.
