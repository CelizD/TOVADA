# Fase 07 · RD-07.02 · Primer corte de pagos

Estado: implementing (parcial). Base: RD-07.01 `9e9a19c` y main `fe2f170`. Sin proveedor ni cobros reales. FR-07, BRD-037/038/039, BR-F02, ADR-011, AT-02 y AT-X05.

- `quoteCashPayment` calcula recibido, aplicado, cambio y saldo con unidades menores exactas, en una misma moneda. Rechaza importes inválidos y sobreaplicación.
- `PaymentAdapter` separa intención, captura y consulta; una observación incierta solo consulta la operación original. No registra un proveedor ficticio ni expone rutas HTTP.
- Pruebas unitarias de cálculo y consulta sin recaptura. Smoke directo con Node v24.22.3: cálculo exacto, 4 rechazos y consulta única aprobados (no sustituye Vitest ni Node 22). CI integral pendiente; el entorno de esta sesión no permite clonar por HTTPS sin credenciales ni ejecutar Supabase.

Pendiente: persistencia atómica con caja abierta, permisos y saldo del pedido bajo locks, libro de cobros y outbox, idempotencia durable, pruebas SQL de concurrencia, FX, HTTP y POS. Webhooks firmados, reconciliación durable y devoluciones corresponden a los cortes posteriores; no se afirma AT-X03/05 verificado. No se modifican migraciones ni ambientes.
