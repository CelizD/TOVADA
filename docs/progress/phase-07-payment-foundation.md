# Fase 07 · RD-07.02 · Primer corte de pagos

Estado: implementing (parcial). Base: RD-07.01 `9e9a19c` y main `fe2f170`. Sin proveedor ni cobros reales. FR-07, BRD-037/038/039, BR-F02, ADR-011, AT-02 y AT-X05.

- `quoteCashPayment` calcula recibido, aplicado, cambio y saldo con unidades menores exactas, en una misma moneda. Rechaza importes inválidos y sobreaplicación.
- `PaymentAdapter` separa intención, captura y consulta; una observación incierta solo consulta la operación original. No registra un proveedor ficticio ni expone rutas HTTP.
- Pruebas unitarias de cálculo y consulta sin recaptura. Smoke directo con Node v24.22.3: cálculo exacto, 4 rechazos y consulta única aprobados (no sustituye Vitest ni Node 22). CI integral pendiente; el entorno de esta sesión no permite clonar por HTTPS sin credenciales ni ejecutar Supabase.

Pendiente: persistencia atómica con caja abierta, permisos y saldo del pedido bajo locks, libro de cobros y outbox, idempotencia durable, pruebas SQL de concurrencia, FX, HTTP y POS. Webhooks firmados, reconciliación durable y devoluciones corresponden a los cortes posteriores; no se afirma AT-X03/05 verificado. No se modifican migraciones ni ambientes.

## Segundo corte: persistencia del efectivo

CI #110 (`410bddf`) aprobado para el primer corte. Migración incremental `20261207124500_cash_payments.sql`: captura contra pedido confirmado, moneda del pedido y turno abierto con fondo declarado; permiso `payments.capture`, recibo inmutable, bloqueo de pedido y caja, clave de operación y hash, cálculo exacto desde snapshot, movimiento neto y evento outbox en una transacción. Los retiros manuales incluyen los cobros netos. Prueba SQL conectada al CI: pago parcial, cambio, 20 reintentos, conflicto de payload, sobrepago, borrador, moneda, fracción de centavo, aislamiento y conteo de efectos. No se ejecutó PostgreSQL localmente (sin cliente ni Docker); CI pendiente. Mantener pendiente la prueba de concurrencia independiente, FX, contrato HTTP/UI y adaptador de proveedor real; no activar pagos reales ni producción.

CI #111 (`0548c7e`) falló en `phase04-onboarding-rollback.sql`: el nuevo trigger usaba un objetivo explícito de conflicto que requería SELECT sobre `core.role_permissions`. Se conserva `ON CONFLICT DO NOTHING` sin objetivo y no se amplían los privilegios del aprovisionador; nueva validación integral pendiente.

CI #112 (`30e71f2`): onboarding y las pruebas de caja RD-07.01 aprobaron; también se ejecutó el bloque de captura parcial/final, reintentos y conciliación. El segundo bloque de prueba (caja cerrada) falló al analizar un delimitador SQL `$` en vez de `$$`. Se corrigen ambos delimitadores sin cambiar las aserciones ni la migración; nueva ejecución pendiente.

## Tercer corte: concurrencia de captura

CI #113 (`eedc6ad`) aprobado, 48 pasos exitosos; ver https://github.com/CelizD/TOVADA/actions/runs/47972176273. Se incorpora prueba concurrente con dos conexiones al Supabase desechable: mismo identificador y payload retorna el recibo idéntico; claves distintas y dos cajas compiten por el mismo saldo, solo una captura se consolida. Se comprueba suma exacta, dos recibos, dos movimientos y dos eventos. `bash -n` aprobado; ejecución PostgreSQL pendiente en CI. FX, HTTP/POS y proveedor continúan pendientes. Sin efectos productivos.

## Cuarto corte: contrato HTTP efectivo

CI #114 (`79f802a`) aprobado, 48 pasos; concurrencia y reintentos independientes verificados. `POST /api/v1/orders/{id}/payments` acepta solo efectivo en la moneda del pedido, importe recibido y aplicado exactos, turno, versión del pedido y clave de idempotencia; autorización y Origin, errores canónicos y contrato OpenAPI. Migración incremental agrega versión esperada al hash y la valida bajo el lock del pedido, conserva hashes y RPC anterior. E2E de origen, sucursal, versión, importes, replay, sobrepago y saldo de caja. Pruebas integrales pendientes en CI; sin cliente PostgreSQL/Docker ni dependencias del monorepo en esta sesión. UI de cobro, consulta de recibo, FX, proveedor y cierre permanecen pendientes. Sin producción ni cobros reales.

## Quinto corte: interfaz POS de efectivo

CI #115 (`ca6c5bc`) aprobado: 48 pasos, contrato HTTP e integración verificados. Se incorpora modelo de lectura por pedido confirmado y sucursal, cajas abiertas de la moneda y total aplicado. POS muestra saldo, selección de caja, importe recibido, cambio exacto y recibo confirmado. Conserva payload y UUID en sessionStorage antes de enviar; recuperación explícita con la misma clave tras pérdida de respuesta, bloquea nuevos cobros sin conexión. E2E simula respuesta perdida tras confirmación real, reintento, segundo cobro, recarga y saldo cero. Pendiente ejecución CI del corte, recuperación fuera de la pestaña, FX, proveedor y devolución. No producción ni pagos reales.

CI #116 (`4cc3de5`) aprobó migraciones, pruebas SQL, TypeScript y ESLint; falló únicamente la puerta de formato de `cash-checkout.tsx`. Se simplifican expresiones y presentación sin cambiar el comportamiento del cobro; revalidación integral pendiente. Prettier no está instalado en el entorno local de esta sesión.

CI #117 (`dd0d3d7`) siguió fallando solamente en Prettier para `cash-checkout.tsx`. Se agrega diagnóstico de diferencias al paso de formato: sigue fallando si el formato no coincide, sin modificar archivos ni relajar la puerta. La corrección exacta se aplicará con la diferencia del runner.

CI #118 (`05f6707`) produjo el diff exacto de Prettier: cuatro párrafos JSX deben distribuir sus expresiones en líneas separadas. Se aplicó exactamente el parche del runner. No se alteró lógica ni se debilitó CI; nueva validación pendiente.

CI #119 (`892d632`) terminó con fallo en dos intentos; GitHub no devolvió pasos, artefactos ni logs recuperables (`BlobNotFound`). No se puede atribuir el fallo al código ni acreditar la corrección hasta ejecutar el pipeline. Se solicita una ejecución nueva sin cambios funcionales ni relajación de puertas.

CI #120 (`7527be6`) aprobado tras cambio de visibilidad a público: 48 pasos exitosos, incluyendo formato, SQL, E2E, accesibilidad y escaneo de contenedor. https://github.com/CelizD/TOVADA/actions/runs/47986677073

## Sexto corte: cotización multimoneda (FX)

FE-003/050/051, BRD-005/039, SECX-060, TF-13: cálculo puro en unidades menores y tasa dirigida (moneda del pedido por unidad recibida), hasta diez decimales como límite candidato; cambio en la moneda recibida y redondeo half-up una sola vez. Rechaza pares iguales, tasas inválidas, cambios inválidos, sobreaplicación y cero redondeado. Smoke Node 24.22.3: 15 aserciones aprobadas; Vitest, Node 22 y CI completo pendientes. Integra la licencia de main mediante merge no destructivo. No se registra ni aplica un pago FX: fuente, vigencia, permisos, tasa persistida, cambio de moneda, conciliación y aprobación contable siguen pendientes. No se habilita un proveedor ni producción.

CI #123 (`65279c3`) aprobó migraciones, validaciones SQL, TypeScript y ESLint. Falló exclusivamente Prettier en `tests/unit/cash-fx.test.ts`: la última aserción debe ocupar una línea. Se aplica exactamente el diff del runner; no se cambian lógica, pruebas ni puertas. Validación integral pendiente.
