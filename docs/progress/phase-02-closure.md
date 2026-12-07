# Fase 02 — Acta de cierre técnico

- Fecha UTC: 2026-12-07
- Rama y commit base: `feature/fase-2` / `5769e2c7577e6a8c936f8ee6754065bcd135f738`
- Commit final: pendiente de CI y PR protegido
- Estado normativo: implementing; cierre condicionado a todas las puertas verdes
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

## Puertas pendientes para firma

- CI del commit de cierre con migraciones, Auth, Data API, AT-X01 y controles heredados.
- Manifiesto raíz SHA256 regenerado y verificado.
- Pull Request hacia `main` con protección y checks obligatorios.
- Merge únicamente si el commit exacto del PR conserva todas las puertas verdes.

Hasta entonces esta acta no declara la fase cerrada.
