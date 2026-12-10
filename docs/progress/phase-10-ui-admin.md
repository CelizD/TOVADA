# Fase 10 / RD-10.06 — pantallas de conteo físico y administración

- Fecha UTC: 2026-12-10
- Rama y commit base: `ccr-f5e32433-j9qjqt` sobre `main` fd93893
- Estado normativo: **implementing** (fase 10 NO aceptada)
- Alcance: `/inventory/conteos` y `/inventory/administracion`, más enlaces desde `/inventory`. Sin migraciones ni rutas API nuevas.

## Conteo físico (`stock.adjust`)

Abrir conteo por almacén, registrar la cantidad contada por renglón y cerrar. Al cerrar muestra cuántas diferencias generó y cuántas esperan aprobación (la bandeja está en `/inventory`). Los renglones sin contar no generan ajuste; cerrar sin ningún renglón contado se bloquea.

## Administración

- Almacenes: crear (`warehouses.manage`).
- Artículos y lotes: crear (`stock.manage`).
- Política: valor máximo de aplicación automática y días de alerta, con versión esperada (`stock.manage`).
- Abrir saldo de artículo en almacén (`warehouses.manage`) y registrar entradas con costo opcional (`stock.move`).
- Cada sección aparece solo con su permiso; el servidor vuelve a validar. Comandos con `Idempotency-Key` nueva, un envío a la vez, sin éxito antes de la confirmación.

## Evidencia local

| Comprobación | Resultado |
|---|---|
| `pnpm lint`, `pnpm typecheck`, `pnpm build` | OK (ver reporte de sesión) |

## NO EJECUTADO

- E2E con usuario real, auditoría axe y revisión visual móvil/tablet de las dos pantallas.
- Aprobación/conteo concurrente desde dos navegadores.

## Riesgos y límites

- No existe ruta para listar conteos. El identificador del conteo abierto se recuerda en `localStorage` del navegador (por sucursal y almacén): otro dispositivo no lo ve. Si el conteo sigue abierto y se perdió el identificador, la pantalla lo indica pero no puede recuperarlo. Propuesta: ruta de lectura de conteos abiertos (requiere decisión y una migración).
- No hay edición ni archivado de almacenes, artículos o lotes en pantalla, ni salidas manuales, cuarentena de lotes o mínimos/máximos.
- Selectores limitados a los primeros 100 registros.
- Los valores no son contables hasta la fase 13 y validación de contador.
