# Fase 09 / RD-09.01 a RD-09.04 — Cocina (KDS)

- Fecha UTC: 2026-12-09
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` en `d1cd065`
- Commit final: ver el historial de la rama (no se cita un SHA que aún no existe)
- Estado normativo: **implementing**. Nada está `verified`: faltan CI, E2E y aceptación.
- Alcance: FR-06; AT-X14 (pedido con dos estaciones) y AT-06; BRD-026 y BRD-027; DB-05 y SECX-076. Decisiones en [ADR-021](../adr/ADR-021-kitchen-display-system.md).
- Documentos leídos: AGENTS.md, Roadmap fase 09, MS FR-06 y AT-X14, Business Rules §3, Database (stations, kitchen_tickets, DB-05), API FR-06, UI §07, Security (SECX-076) y Offline OF-033.

## Qué se construyó
- **Base de datos** (`supabase/migrations/20261209180000_kitchen_display.sql`): `sales.kitchen_stations`, `station_routes`, `station_members`, `kitchen_tickets`, `kitchen_ticket_lines`, `kitchen_ticket_events` (cursor `seq`) y recibos de idempotencia; rol restringido `tavora_kds_writer`; permisos `stations.manage`, `kds.read`, `kds.operate`, `kds.recover`; disparador que emite un ticket por estación al confirmar; comandos para crear/archivar estaciones, enrutar, asignar miembros, avanzar o recuperar tickets y priorizar; lecturas de cola, cursor, métricas y estado del pedido.
- **API** `/api/v1/kds/*` (config, estaciones, rutas, miembros, tickets, transición, prioridad, feed, métricas y estado de pedido) con Zod en entrada y salida, `Idempotency-Key`, verificación de origen y errores canónicos. OpenAPI ampliado (47 rutas).
- **Pantalla** `/kds`: columnas por estado, tiempo del servidor, retraso con texto e icono, filtro por estación, última actualización y aviso de desconexión sin ocultar la cola; acciones aceptar, iniciar, terminar, entregar y regresar con motivo.

## Verificación (local, PostgreSQL 16 desechable)
| Comando | Resultado |
|---|---|
| `psql … -f tests/security/phase09-kitchen.sql` | pasa: permisos, visibilidad por asignación, AT-X14, consumo una sola vez, idempotencia, versiones, recuperación con motivo, cursor sin huecos, métricas, auditoría y outbox sin datos personales, aislamiento de dos tenants, invariantes con superusuario y mínimo privilegio |
| `scripts/check-phase09-kitchen-race.sh` | pasa: dos inicios y dos cierres simultáneos del mismo ticket dejan exactamente uno y un evento cada uno |
| suites SQL de fases 06, 07 y 08 | pasan sin regresión |
| `pnpm lint`, `pnpm typecheck`, `pnpm test` | pasan (88 pruebas Vitest, 6 nuevas de contratos KDS) |
| `scripts/check-phase02-supabase.sh` completo | **NO EJECUTADO** localmente (sin CLI de Supabase); se ejecuta en CI |
| E2E Playwright con axe | **NO EJECUTADO** localmente (solo CI) |
| Latencia p95 ≤ 2 s con conexión estable | **NO MEDIDA** con carga: solo existe el endpoint de métricas y el sondeo de 4 s |

El fixture del E2E de POS pasó de 4 a 5 unidades en existencias para que la confirmación de cocina no agote la última unidad que prueba la carrera de stock.

## Migraciones por ambiente
Ninguna aplicada a un ambiente remoto. Solo la base local desechable; compatible hacia atrás (tablas, funciones, permisos y un disparador nuevos; reemplaza la función de permisos del propietario).

## Riesgos y bloqueos
- Un fallo al emitir tickets revierte la confirmación del pedido.
- Umbral de retraso de 15 minutos, sondeo de 4 s y latencia sin validar en una cocina real.
- Sin alérgenos ni notas por línea (el pedido no los captura), sin modificaciones posteriores al envío (BRD-025), sin Realtime ni modo sin conexión (fase 21).
- `consumed_qty` sin movimiento de inventario: la existencia se descuenta en la fase 10.
- Sin interfaz para configurar estaciones y rutas: solo API (RD-09.01 queda sin pantalla de administración).

## Cambios ajenos preservados
Ninguno presente.

## Próxima tarea propuesta
Abrir el PR cuando el propietario lo pida, vigilar CI y corregir; después aceptación de la fase 09 con una cocina piloto.
