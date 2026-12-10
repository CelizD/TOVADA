# ADR-022 — Inventario: administración, libro de movimientos y valoración

- ID: ADR-022
- Fecha: 2026-12-09
- Estado: **approved (provisional)** para las decisiones 5 y 6 (corte RD-10.02): el propietario las aprobó expresamente el 2026-12-10 («aprueba las decisiones 5 y 6 y haz el corte 2»). Las decisiones 1 a 4 (corte RD-10.01, ya integrado en `main`) siguen **proposed**: se aprobó el plan, no sus decisiones técnicas. Las decisiones 7 y 8 (cortes 3 y 4) siguen pendientes; la valoración también espera al contador.
- Aprobador: propietario (provisional, decisiones 5 y 6, 2026-12-10)
- Relacionados: MS FR-14, FR-15, FR-17, AT-14, AT-15, AT-17, AT-X04, AT-X15; BRD-052 a BRD-059; FE-022, FE-026; SECX-019, SECX-064; Roadmap fase 10 (RD-10.01 a RD-10.04); ADR-021
- Implementación del corte 2: [phase-10-ledger.md](../progress/phase-10-ledger.md).
- Alcance del corte 1: almacenes, artículos, lotes, unidades, saldos abiertos en cero y límites mínimo/máximo. **Fuera de alcance de este corte:** entradas, salidas, ajustes, libro de movimientos, costo, conteos, mermas y alertas (cortes 2 a 4).

## Contexto
Las fases 06 y 09 ya reservan y marcan consumo sobre `inventory.stock_balances`, pero los saldos solo se podían sembrar con SQL: no había comandos de administración, ni libro de movimientos, ni valoración.

## Alternativas
**Quién administra.** (1) Un solo permiso de inventario: no separa sucursal de empresa. (2) `warehouses.manage` por sucursal y `stock.manage` con alcance de empresa (elegida): los almacenes son de una sucursal; artículos y lotes son datos maestros de la empresa. `stock.read` (ya existente) solo lee.

**Estado de lote.** (1) Mover la cantidad a `quarantined` del saldo: choca con las reservas vigentes. (2) Estado del lote con disponibilidad derivada (elegida): un lote no activo o vencido tiene disponibilidad cero sin tocar existencias ni reservas.

**Saldo inicial.** (1) Crear saldos con cantidad: salta el libro. (2) Abrir en cero y mover solo por movimientos (elegida).

## Decisión
1. **Permisos nuevos:** `warehouses.manage` (sucursal) y `stock.manage` (empresa). El propietario los recibe, y `stock.read`, al crear la empresa y por relleno de las existentes.
2. **Archivar:** un almacén o artículo con existencias, reservas o cuarentena no se archiva (AT-15, BRD-059). Se bloquea la fila del almacén o del artículo; los movimientos del corte 2 deberán tomar ese mismo candado en modo compartido y exigir estado activo.
3. **Lotes:** `active ↔ quarantined`; `recalled` es terminal; todo cambio exige motivo y queda auditado. Disponible = físico − reservado − cuarentena; **cero** si el lote no está activo o venció (fecha local de la sucursal) (BRD-052, BRD-054, AT-17, AT-X15).
4. **Unidades:** g, kg, ml, l y EA; la conversión solo ocurre dentro de la misma dimensión (BRD-055); masa a volumen necesita una densidad que aún no se modela. Ubicaciones dentro del almacén y restricciones de acceso por usuario quedan diferidas.
5. *(Corte 2)* **Libro `stock_movements` inmutable** con delta distinto de cero, origen y costo; el saldo pasa a ser proyección reconstruible (BRD-056); ningún saldo cambia fuera de un comando (SECX-019).
6. *(Corte 2)* **Saldo inicial:** un movimiento de apertura por saldo existente con el costo que el propietario indique o cero marcado como «sin costo» hasta conciliar.
7. *(Corte 3)* **Valoración** por promedio ponderado por artículo y almacén con el valor del libro como fuente; la última salida absorbe el residuo (FE-022). No hay asientos contables de inventario hasta la fase 13.
8. *(Corte 4)* **Conteos, ajustes y mermas** con aprobación por una persona distinta del solicitante; los umbrales son configurables por empresa y quedan como propuesta a validar.

## Consecuencias
- La API devuelve cantidades como cadenas decimales de hasta 6 decimales; no hay flotantes.
- Los comandos son idempotentes por empresa y operación, versionados y auditados sin importes.
- La lectura de artículos y lotes es de datos maestros de la empresa para cualquier miembro con `stock.read` en la sucursal.

## Riesgos
- «Fecha local» usa la zona horaria de la sucursal sin el corte de día comercial; un lote que vence hoy se considera disponible hasta la medianoche local.
- Mientras no exista el corte 2, nada llena los saldos: la administración no puede probarse de extremo a extremo con existencias reales.
- Las carreras de archivado contra movimientos solo podrán probarse cuando existan los movimientos.
