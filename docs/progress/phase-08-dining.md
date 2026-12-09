# Fase 08 / RD-08.01 a RD-08.04 — Mesas y reservaciones

- Fecha UTC: 2026-12-09
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` en `db768ae`
- Commit final: ver el historial de la rama (no se cita un SHA que aún no existe)
- Estado normativo: **implementing**. Nada está `verified`: faltan CI, E2E y aceptación.
- Alcance: FR de mesas y reservas de MS fase 08; AT-04 (mesa ocupada), AT-05 (traslape); decisiones en [ADR-020](../adr/ADR-020-dining-tables-and-reservations.md).
- Documentos leídos: AGENTS.md, ADR-018/019, cierre de fase 07; el plan de fase 08 se presentó y el propietario lo aprobó.

## Qué se construyó
- **Base de datos** (`supabase/migrations/20261209170000_dining_tables_reservations.sql`): `sales.dining_areas`, `dining_tables`, `table_sessions`, `table_session_orders`, `reservations`, `reservation_policies` y recibos de idempotencia; rol restringido `tavora_dining_writer`; comandos `SECURITY DEFINER` con envoltorios `api.*` `SECURITY INVOKER`; permisos nuevos; restricción `EXCLUDE USING gist` contra traslapes; índice único de una sesión abierta por mesa; guardas contra cambios de identidad, borrado y transiciones ilegales; auditoría y outbox sin datos personales ni importes.
- **API** `/api/v1/dining/*` (plano, áreas, mesas, sesiones, reservaciones, política) con Zod en entrada y salida, `Idempotency-Key`, verificación de origen y errores canónicos (`VERSION_CONFLICT`, `IDEMPOTENCY_CONFLICT`, `INVALID_STATE`…). OpenAPI ampliado (36 rutas, referencias resueltas).
- **POS**: panel «Mesas y reservaciones» con plano por área (estado en texto, no solo color), abrir/cerrar/transferir/marcar lista, agenda, creación, confirmación, cancelación con motivo, sentar y no-show; reintento con la misma clave ante fallo del servidor.

## Verificación (local, PostgreSQL 16 desechable)
| Comando | Resultado |
|---|---|
| `psql … -f tests/security/phase08-dining.sql` | pasa: permisos, aislamiento de dos tenants, idempotencia, versiones, AT-04, AT-05, override con auditoría, tolerancia, archivo, inmutabilidad, restricciones con superusuario, propietario de funciones, `anon`/`service_role` sin EXECUTE |
| `scripts/check-phase08-dining-race.sh` | pasa: dos aperturas simultáneas de la misma mesa y dos reservaciones simultáneas del mismo horario dejan exactamente una |
| suites SQL de fases 06 y 07 | pasan sin regresión (la función de permisos del propietario se reemplazó) |
| `pnpm lint`, `pnpm typecheck`, `pnpm test` | pasan (82 pruebas Vitest, 6 nuevas de contratos de dining) |
| `scripts/check-phase02-supabase.sh` completo | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI |
| E2E Playwright con axe | **NO EJECUTADO** localmente (solo CI) |

## Migraciones por ambiente
Ninguna aplicada a un ambiente remoto. Solo la base local desechable; compatible hacia atrás (solo tablas, funciones y permisos nuevos; reemplaza la función de permisos del propietario).

## Riesgos y bloqueos
- Tolerancia de no-show, flujo de traslape y duración por defecto sin validar en una sucursal real.
- `btree_gist` verificado en PostgreSQL 16 local; falta confirmar en el proyecto Supabase remoto.
- Formulario de reservaciones usa la zona del navegador, no la de la sucursal.
- Sin tiempo real ni modo sin conexión (fase 21); conflictos por versión.
- Diferidos: depósito, división y unión de cuentas, mesas visibles solo al mesero asignado.

## Cambios ajenos preservados
Ninguno presente.

## Próxima tarea propuesta
Abrir el PR cuando el propietario lo pida, vigilar CI y corregir; después aceptación de fase 08 con una sucursal piloto.
