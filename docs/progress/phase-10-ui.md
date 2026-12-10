# Fase 10 / RD-10.05 — pantalla de inventario

- Fecha UTC: 2026-12-10
- Rama y commit base: `ccr-f5e32433-j9qjqt` sobre `main` b4779cd
- Estado normativo: **implementing** (fase 10 NO aceptada)
- Alcance: ruta `/inventory` (servidor + tablero cliente) que consume los contratos de los cortes 1 a 4. Sin migraciones ni rutas API nuevas.

## Qué muestra

- Saldos por artículo y lote (existencia, reservado, disponible) con avisos: caducado, en cuarentena, retirado, bajo mínimo.
- Alertas de caducidad según la política del tenant.
- Formulario de merma o ajuste (solo con `stock.adjust`). Si la solicitud queda pendiente lo dice explícitamente; no muestra éxito antes de la confirmación del servidor.
- Bandeja de solicitudes pendientes (con `stock.approve` o `stock.adjust`): aprobar o rechazar con motivo. La autoaprobación se deshabilita en pantalla y además la rechaza la base de datos.
- Estados: sin permiso, error de carga, vacío, sin conexión (conserva los últimos datos y avisa que pueden estar desactualizados), conflicto de versión y estado inválido con mensajes en español.
- Cada comando lleva `Idempotency-Key` nueva y un solo envío a la vez.

## Evidencia local

| Comprobación | Resultado |
|---|---|
| `pnpm lint` | OK |
| `pnpm typecheck` | OK |
| `pnpm build` (aparece `/inventory`) | OK |

## NO EJECUTADO

- E2E de la pantalla con usuario real (no hay fixture autenticado para inventario; los E2E solo corren en CI).
- Auditoría axe de `/inventory` y revisión visual en móvil/tablet.
- Prueba de aprobación concurrente desde dos navegadores.

## Riesgos y límites

- Sin pantallas de conteos físicos, alta de artículos/almacenes/lotes, entradas ni política: solo API.
- El selector de saldo usa los primeros 100 saldos; sin paginación en pantalla.
- Los costos estimados son visibles para quien tenga `stock.read` (ver corte 4).
- Los valores no son contables hasta la fase 13 y validación de contador.

## Siguiente

Pantallas de conteo físico y administración (RD-10.06) o cierre de fase 10 con revisión de ADR-022.
