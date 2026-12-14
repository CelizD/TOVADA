# ADR-022 — Inventario: administración, libro de movimientos y valoración

- ID: ADR-022
- Fecha: 2026-12-09
- Estado: **approved (provisional)** para las decisiones 5 y 6 (corte RD-10.02): el propietario las aprobó expresamente el 2026-12-10 («aprueba las decisiones 5 y 6 y haz el corte 2»). Las decisiones 1 a 4 (corte RD-10.01, ya integrado en `main`) quedaron **approved (provisional)** el 2026-12-14: el propietario respondió «Apruebo D1, D2 y D4, D5 diferido» al paquete D1 de [phase-11-decisions.md](../progress/phase-11-decisions.md). La decisión 7 (corte RD-10.03) la confirmó el propietario el 2026-12-10 («Confirmo», tras pedirle confirmar la decisión 7): queda **approved (provisional)**; el uso contable de los valores espera la validación del contador y los asientos son de la fase 13. La decisión 8 (corte RD-10.04) la aprobó el propietario el 2026-12-10 («si hazlo», tras pedirle aprobarla): queda **approved (provisional)**; los umbrales siguen siendo una propuesta configurable por empresa que el propietario debe validar con su operación.
- Aprobador: propietario (provisional, decisiones 5 a 8, 2026-12-10; decisiones 1 a 4, 2026-12-14)
- Relacionados: MS FR-14, FR-15, FR-17, AT-14, AT-15, AT-17, AT-X04, AT-X15; BRD-052 a BRD-059; FE-022, FE-026; SECX-019, SECX-064; Roadmap fase 10 (RD-10.01 a RD-10.04); ADR-021
- Implementación del corte 2: [phase-10-ledger.md](../progress/phase-10-ledger.md). Corte 3: [phase-10-valuation.md](../progress/phase-10-valuation.md). Corte 4: [phase-10-adjustments.md](../progress/phase-10-adjustments.md).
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
7. *(Corte 3)* **Valoración** por promedio ponderado por artículo y almacén con el valor del libro como fuente; la última salida absorbe el residuo (FE-022). No hay asientos contables de inventario hasta la fase 13. Precisiones del corte 3: el costo desconocido no entra al promedio (`costed_qty` distingue las unidades con costo conocido; el resto queda sin valorar y se informa aparte); una salida retira el promedio `valor / costed_qty` y la parte proporcional de unidades con costo; el valor tiene 8 decimales y se redondea por movimiento; la salida FEFO por artículo (`issue_stock_fefo`) toma primero el lote que vence antes entre los activos y vigentes; si la proyección de valoración quedara por detrás de los saldos, el movimiento se registra con costo desconocido y `valuation_check` informa la diferencia en lugar de detener la cocina.
8. *(Corte 4)* **Conteos, ajustes y mermas** con aprobación por una persona distinta del solicitante; los umbrales son configurables por empresa y quedan como propuesta a validar. Precisiones del corte 4: la política por empresa guarda un umbral de aprobación automática en dinero (0 = todo espera) y los días de alerta de caducidad (1 a 90); una solicitud se aplica sola solo si su valor es conocido y no supera un umbral positivo, y queda marcada como automática; en cualquier otro caso la decide una persona distinta de quien la solicitó (restricción en la base de datos, no solo en la función); un ajuste que nace de un conteo solo vale mientras el saldo siga como se contó; el rechazo exige motivo; una merma es una salida con causa y puede descartar un lote vencido o en cuarentena, pero ningún ajuste deja menos que lo reservado o en cuarentena.

## Consecuencias
- La API devuelve cantidades como cadenas decimales de hasta 6 decimales; no hay flotantes.
- Los comandos son idempotentes por empresa y operación, versionados y auditados sin importes.
- La lectura de artículos y lotes es de datos maestros de la empresa para cualquier miembro con `stock.read` en la sucursal.

## Riesgos
- «Fecha local» usa la zona horaria de la sucursal sin el corte de día comercial; un lote que vence hoy se considera disponible hasta la medianoche local.
- Mientras no exista el corte 2, nada llena los saldos: la administración no puede probarse de extremo a extremo con existencias reales.
- Las carreras de archivado contra movimientos solo podrán probarse cuando existan los movimientos.
