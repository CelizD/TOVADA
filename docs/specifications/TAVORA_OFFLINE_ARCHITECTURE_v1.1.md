# TAVORA — OFFLINE ARCHITECTURE v1.1

**Estado:** especificación normativa propuesta, pendiente de aprobación y validación técnica. **Fecha:** 2026-12-05. **Alcance:** fase 21 y requisitos transversales desde fases 01–20. **Formato:** Markdown para repositorio y agentes de desarrollo.

## 00. Autoridad y alcance

Complementa Master Specification, Master Prompt, Database Architecture, Business Rules, Security Specification, Financial Engine, API Specification y UI/UX Design System v1.0. Referencias principales: DB-10, BRD-118–121, E2E-15, API §10 y API-T033–036. Ante contradicción, abrir decisión de arquitectura (ADR); no modificar silenciosamente contratos previos. Los requisitos de este documento son objetivos de implementación, no afirmaciones de capacidades ya disponibles.

Offline First significa continuidad limitada, no replicación completa de PostgreSQL ni autorización ilimitada. El servidor es autoridad de inventario, permisos, contabilidad y estados definitivos. El dispositivo es custodio temporal de hechos locales, incluyendo efectivo realmente recibido. Nunca descartar un hecho económico porque no se pudo validar una venta.

## 01. Arquitectura y límites

```mermaid
flowchart TD
 UI[POS React / Next.js] --> D[Servicio de dominio local]
 D --> I[(IndexedDB: snapshot + outbox)]
 SW[Service Worker: shell versionado] --> UI
 I --> S[Coordinador de sincronizacion]
 S --> A[API v1: sync batch / changes]
 A --> T[Autorizacion y comandos transaccionales]
 T --> P[(PostgreSQL)]
 P --> F[Outbox y feed durable]
 F --> A
 A --> S
 D --> H[Cola de impresion local]
```

- OF-001. Separar shell instalable, datos locales, dominio, transporte y adaptadores de hardware. El service worker no contiene reglas financieras alternativas.
- OF-002. Usar HTTPS, PWA, IndexedDB con migraciones versionadas, TypeScript y validación de contratos compartidos. Adaptador IndexedDB nativo o biblioteca evaluada; fijar versiones y lockfile.
- OF-003. No almacenar respuestas autenticadas indiscriminadamente en Cache Storage. Cachear únicamente recursos estáticos permitidos; persistir proyecciones de datos mediante repositorio local explícito.
- OF-004. La primera instalación, registro de dispositivo, autenticación inicial, apertura de caja y descarga inicial requieren conexión. No prometer funcionamiento offline en un navegador que nunca cargó la aplicación.
- OF-005. Una tablet aislada no conoce ventas de otras terminales. No afirmar stock global exacto ni sincronización LAN sin infraestructura adicional aprobada.
- OF-006. Un apagón impide operar mientras no exista energía; la recuperación posterior depende de almacenamiento conservado. No garantizar supervivencia ante borrado de datos, pérdida física o corrupción total. Solicitar almacenamiento persistente cuando esté disponible y verificar resultado.

## 02. Estados de conectividad y operación

| Estado | Condición | Conducta |
|---|---|---|
| INITIALIZING | Sin snapshot verificado | Bloquear venta offline |
| ONLINE | API autenticada responde | Comandos centrales normales |
| DEGRADED | Timeouts o fallos parciales | Mostrar incertidumbre; no repetir cobros |
| OFFLINE_READY | API inaccesible, autorización y snapshot válidos | Efectivo provisional dentro de límites |
| OFFLINE_LOCKED | Autorización vencida, cuota o almacenamiento inseguro | Bloquear nuevas operaciones; conservar cola |
| SYNCING | API recuperada | Enviar pendientes y descargar cambios |
| RECONCILIATION | Existen conflictos | Mostrar expedientes; no ocultar diferencias |
| REVOKED | Servidor confirma revocación | Bloquear operación y proteger evidencia |

Conectividad y conciliación son dimensiones independientes: se puede estar online con conflictos. `navigator.onLine` es señal orientativa, no prueba. Probar endpoint autenticado liviano con timeout; distinguir 401/403, 429, 503, fallo DNS, portal cautivo y error de aplicación. Propuesta: timeout 5 s, sondeo cada 30 s mientras visible, reacción a eventos online/offline y foco; backoff con jitter. Un 401 no habilita automáticamente offline. Mostrar última comunicación exitosa y antigüedad de datos.

## 03. Identidad, autorización y reloj

OF-007. Registrar terminal mediante POST /api/v1/devices, vincular tenant, sucursal y dispositivo; revocar mediante ruta canónica. El identificador local no es credencial. Si se adopta clave de dispositivo, usar desafío y prueba de posesión; no sustituye identidad del operador.

OF-008. Emitir autorización offline firmada por servidor, limitada a operador, terminal, sucursal, sesión de caja, comandos, versiones de política, fecha de emisión/expiración, identificador de concesión y cuotas. La firma se verifica con clave pública confiable; no incluir secretos de firma en cliente. El contrato de emisión/renovación es ampliación pendiente de API §10. Una concesión no es token de acceso a la API.

OF-009. Propuesta de máximo 8 horas desde última autorización central, sin renovación local. Cuotas monetarias, número de operaciones, límites por SKU y antigüedad de catálogo deben aprobarse antes de activar producción; si faltan, bloquear venta offline. Cuotas se consumen atómicamente con la operación y no se restauran por borrar borradores o cambiar operador.

OF-010. Usar hora central de emisión y estimación monotónica durante ejecución. El reloj de pared del dispositivo es evidencia no confiable. Ante retroceso, reinicio sin continuidad temporal verificable o manipulación detectable, exigir revalidación online. En navegador no existe garantía de reloj seguro ni resistencia completa a manipulación local. Servidor evalúa antigüedad, concesión y permisos al recibir; las operaciones tardías se concilian, no se pierden.

OF-011. No almacenar contraseñas, PIN en claro, claves privilegiadas ni tokens de proveedores en IndexedDB. Desbloqueo local, si se aprueba, no equivale a MFA ni inicio de sesión central. No permitir cambiar operador offline salvo mecanismo previamente autorizado y aislado. Al cerrar sesión, bloquear acceso a datos; conservar pendientes en partición protegida para recuperación supervisada.

OF-012. Revocación central no puede alcanzar dispositivo desconectado instantáneamente. Reducir exposición mediante expiración, cuotas y minimización; al reconectar, verificar autorización actual antes de aceptar comandos. Evidencia de efectivo de operador revocado se tramita por supervisor autorizado, no mediante reactivación automática de su sesión.

## 04. Persistencia local y modelo de datos

Todos los almacenes se particionan por tenant, sucursal y dispositivo; cuando aplique, operador. No reutilizar caché al cambiar de empresa. Índices locales no constituyen autorización.

| Store | Clave / campos principales | Política |
|---|---|---|
| meta | scope, schemaVersion, activeSnapshot, cursor, lastServerTime | Sin secretos |
| grants | grantId, signedGrant, expiry, quotaUsed | Acceso limitado |
| snapshots | snapshotId, manifest, scope, versions, checksum | Activación atómica |
| catalog | snapshotId, variantId, price, tax, modifiers, availability | Proyección mínima |
| recipes | snapshotId, recipeVersion, consumptionProjection | Solo si necesaria; ocultar costos |
| cash_context | registerId, cashSessionId, grantId, currency | Apertura central previa |
| drafts | draftId, lines, updatedAt | Editable, no hecho económico |
| outbox | operationId, sequence, command, payload, dependencies, status, attempts | No eliminar pendientes |
| receipts | localReceiptId, operationId, tender, printState | Provisional, sin datos de tarjeta |
| results | operationId, result, serverVersion, reconciliationId | Confirmación durable |
| conflicts | operationId, code, evidence, resolutionRef | Solo resolución central |
| print_jobs | jobId, receiptId, state, attempts | Independiente de venta |
| leases | scope, owner, expiresAt, fencingToken | Coordinación local |

OF-013. Guardar operación, secuencia, consumo de cuota, recibo y proyección local en una sola transacción IndexedDB. Mostrar venta registrada únicamente después de completar la transacción. Si falla, no imprimir éxito; si efectivo ya cambió de manos, abrir procedimiento manual de incidencia y conservar evidencia disponible.

OF-014. UUID generado con CSPRNG; secuencia incremental persistente por dispositivo. Dos pestañas no pueden asignar misma secuencia. Usar transacción readwrite y, cuando disponible, Web Locks; alternativa con lease y fencing. La idempotencia central sigue siendo obligatoria.

OF-015. No borrar operaciones pendientes por TTL, logout, actualización o reset de caché. Compactar únicamente resultados terminales persistidos y reconciliados según política aprobada. Ante cuota insuficiente, purgar primero assets y snapshots inactivos; si no basta, bloquear nuevas ventas antes de recibir efectivo.

OF-016. Cifrado local sujeto a modelo de amenazas: Web Crypto con claves no exportables cuando viable, sin prometer protección contra XSS o usuario con control del dispositivo. Preferir dispositivos gestionados, cifrado de disco y bloqueo de pantalla. No guardar datos fiscales, nómina, costos sensibles ni PII innecesaria. Borrado remoto solo efectivo al reconectar y tras preservar evidencia autorizada.

## 05. Bootstrap, snapshots y cambios

1. Autenticar operador y comprobar dispositivo, sucursal, caja y permiso offline.
2. Obtener concesión y snapshot autorizado, con manifiesto, versión de esquema, política, catálogo, precios, impuestos, recetas necesarias y cursor consistente. El endpoint de bootstrap debe formalizarse como ampliación API; no asumir que ya existe.
3. Descargar páginas a staging; validar alcance, tipos, integridad y completitud. El cursor debe representar el mismo corte lógico del snapshot, sin huecos entre snapshot y feed.
4. Activar snapshot y cursor en una transacción local; mantener anterior hasta confirmar éxito. No reemplazar outbox ni recibos.
5. Consultar GET /api/v1/sync/changes?cursor=...&limit=...; aplicar cambios y tombstones con cursor en una transacción. Si se interrumpe, repetir página de forma idempotente.
6. Ante HTTP 410 SYNC_RESET_REQUIRED, descargar nuevo snapshot; conservar operaciones y snapshots referenciados por evidencia pendiente. Revalidar dependencias antes de reenviar.

OF-017. Cursor opaco, ligado a alcance y permisos; no usar timestamps del cliente ni secuencia SQL asignada antes de commit como orden global. Feed durable con orden de publicación consistente o solapamiento deduplicado según DB-10. Realtime solo despierta sincronización. Cambios de permisos obligan invalidar proyecciones afectadas.

OF-018. No aplicar cambios de precio retroactivamente a evidencia local. El servidor verifica snapshot y política aplicable; si no puede aceptar el precio cobrado, abre conciliación. No modificar automáticamente efectivo recibido ni cobrar diferencias sin autorización.

## 06. Contrato de comandos y sincronización

Ruta canónica POST /api/v1/sync/batch. Máximo propuesto 50 operaciones y 1 MiB por lote (API §10). Campos obligatorios de diseño: sequence, grantId y snapshotId, pendientes de formalización OpenAPI. Actor y alcance se derivan de sesión y concesión verificadas, nunca de un campo libre.

```json
{
  "deviceId": "00000000-0000-4000-8000-000000000001",
  "operations": [{
    "operationId": "00000000-0000-4000-8000-000000000002",
    "deviceId": "00000000-0000-4000-8000-000000000001",
    "sequence": 42,
    "grantId": "00000000-0000-4000-8000-000000000003",
    "snapshotId": "00000000-0000-4000-8000-000000000004",
    "baseVersion": null,
    "command": "offline.cash_sale",
    "createdAt": "2026-12-05T20:00:00Z",
    "dependencies": [],
    "payload": {"currency":"MXN","cashReceived":"100.00","changeGiven":"15.00","lines":[{"variantId":"00000000-0000-4000-8000-000000000005","quantity":"1","snapshotUnitPrice":"85.00"}]}
  }]
}
```

Ejemplo ilustrativo, no esquema completo. El payload definitivo incluye identificadores de línea, caja, impuestos, descuentos autorizados, versiones y evidencia de cálculo. Importes son cadenas decimales; nunca float como autoridad. `offline.cash_sale` es nombre propuesto del comando compuesto, no endpoint existente.

| Resultado por operación | Acción local |
|---|---|
| acknowledged | Persistir resultado y referencias centrales; no reenviar como nueva venta |
| conflict | Conservar evidencia y expediente; no reintentar automáticamente |
| rejected | Mostrar motivo; si hubo efectivo, exigir conciliación |
| pending_dependency | Esperar resolución de dependencia; no ejecutar descendientes |

OF-019. Servidor registra clave única tenant/device/operation y secuencia única por dispositivo según ops.sync_operations. Comparar hash canónico de payload y metadatos inmutables; misma clave con contenido distinto es conflicto de seguridad. Repetición idéntica devuelve resultado previo autorizado. Resultado y efectos de negocio se confirman atómicamente; si respuesta se pierde, reintentar misma operación.

OF-020. Procesar dependencias topológicamente, rechazar ciclos y referencias fuera de alcance. Cada operación tiene transacción independiente; un lote HTTP 200 puede contener resultados mixtos. No asumir atomicidad de todo el lote. Operaciones dependientes de un conflicto permanecen bloqueadas hasta resolución explícita.

OF-021. Reintentos de red, 429 y 503 con backoff exponencial y jitter, respetando Retry-After; propuesta 1 s a 60 s. 401 requiere renovar sesión online; 403 bloquea y deriva a recuperación. 400/413 requieren corregir transporte o dividir lote sin alterar operación original. No reintentar indefinidamente errores de dominio.

OF-022. Coordinador único por alcance local; reanudar leases vencidos tras crash. Background Sync es mejora opcional, no requisito de disponibilidad universal. Sincronizar al abrir, recuperar conexión, recuperar foco y pulsar acción manual. No prometer ejecución con navegador cerrado.

## 07. Venta provisional y conciliación financiera

Flujo obligatorio: verificar concesión, caja y cuotas; seleccionar productos del snapshot; calcular total con biblioteca decimal compartida; mostrar precio e impuestos del snapshot; confirmar efectivo recibido y cambio; persistir comando compuesto; emitir recibo provisional; actualizar proyección local; sincronizar cuando exista conexión.

OF-023. El comando compuesto registra pedido, pago en efectivo y efectos correspondientes de forma atómica en servidor si resulta válido. Revalidar permisos, caja, stock, versiones, impuestos y política. Reserva al confirmar y consumo al preparar/entregar según Master Specification; si el flujo de mostrador entrega inmediatamente, registrar ambos hechos una sola vez. No deducir ingredientes dos veces en productos fabricados.

OF-024. Si el servidor rechaza por stock, caja cerrada, precio, revocación o antigüedad, preservar efectivo neto recibido, cambio, líneas y evidencia. Crear expediente de conciliación sin contabilizar automáticamente una venta inválida. Supervisor decide regularización, devolución documentada u otro ajuste autorizado según Financial Engine. Registrar hechos y asientos compensatorios, no borrar historial.

OF-025. No emitir CFDI offline. Recibo local lleva folio provisional único, sucursal, terminal, fecha local indicada, moneda, total, efectivo, cambio y leyenda «Pendiente de sincronización; no es CFDI». No reutilizar folio fiscal ni fingir timbrado.

OF-026. No mezclar MXN y USD sin tipo de cambio autorizado vigente y política aprobada. En v1 se propone permitir únicamente efectivo en moneda de caja; multimoneda offline queda deshabilitada hasta definir snapshot FX, redondeos y límites.

OF-027. Caja no se cierra definitivamente mientras existan operaciones pendientes de esa sesión. Permitir conteo local informativo y solicitud de cierre pendiente si se aprueba; cierre central exige conciliación o excepción supervisada. Nunca transferir venta automáticamente a otra sesión.

Ejemplo: total $85, recibido $100, cambio $15, efectivo neto $85. Si se agota stock central, el expediente conserva $85 como hecho reportado; no se convierte en ingreso reconocido hasta resolución. Dos terminales pueden vender la última unidad offline: una confirmación central válida y otra en conflicto, salvo política de stock reservada previamente aprobada.

## 08. Matriz de capacidades

L = lectura local mínima si autorizada; P = escritura provisional; O = requiere conexión; N = no disponible offline. No habilitar P sin concesión y política aprobadas.

| FR | Módulo | Lectura / escritura offline | Restricción |
|---|---|---|---|
| FR-01 | Dashboard | L/O | Solo estado local, no KPI global |
| FR-02 | POS | L/P | Venta efectivo provisional |
| FR-03 | Pedidos | L/P | Solo pedido local de mostrador |
| FR-04 | Mesas | N/O | Requiere autoridad central |
| FR-05 | Reservaciones | N/O | Requiere autoridad central |
| FR-06 | KDS | L/O | Solo tickets locales; sin coordinación remota |
| FR-07 | Caja | L/P | Pago efectivo ligado a caja abierta; no cierre |
| FR-08 | Productos | L/O | Catálogo autorizado, sin edición |
| FR-09 | Categorías | L/O | Catálogo autorizado, sin edición |
| FR-10 | Variantes | L/O | Catálogo autorizado, sin edición |
| FR-11 | Modificadores | L/O | Catálogo autorizado, sin edición |
| FR-12 | Recetas | L/O | Proyección de consumo sin costos sensibles |
| FR-13 | Subrecetas | L/O | Proyección mínima |
| FR-14 | Inventario | L/O | Disponibilidad estimada, no ajuste |
| FR-15 | Almacenes | L/O | Catálogo autorizado, sin edición |
| FR-16 | Producción | N/O | Requiere autoridad central |
| FR-17 | Caducidad | N/O | Requiere autoridad central |
| FR-18 | Merma | N/O | Requiere autoridad central |
| FR-19 | Proveedores | N/O | Requiere autoridad central |
| FR-20 | Compras | N/O | Requiere autoridad central |
| FR-21 | Transferencias | N/O | Requiere autoridad central |
| FR-22 | Finanzas | N/O | Requiere autoridad central |
| FR-23 | Costos | N/O | Requiere autoridad central |
| FR-24 | Presupuestos | N/O | Requiere autoridad central |
| FR-25 | CRM | N/O | Requiere autoridad central |
| FR-26 | Fidelización | N/O | Requiere autoridad central |
| FR-27 | Promociones | L/O | Solo reglas simples preautorizadas; sin cupos globales |
| FR-28 | Tarjetas regalo | N/O | Requiere autoridad central |
| FR-29 | Empleados | N/O | Requiere autoridad central |
| FR-30 | Turnos | N/O | Requiere autoridad central |
| FR-31 | Permisos | N/O | Requiere autoridad central |
| FR-32 | Sucursales | L/O | Catálogo autorizado, sin edición |
| FR-33 | Menú QR | N/O | Requiere autoridad central |
| FR-34 | Pedidos online | N/O | Requiere autoridad central |
| FR-35 | Delivery | N/O | Requiere autoridad central |
| FR-36 | Fiscal | N/O | Requiere autoridad central |
| FR-37 | Reportes | N/O | Requiere autoridad central |
| FR-38 | Integraciones | N/O | Requiere autoridad central |
| FR-39 | Configuración | N/O | Requiere autoridad central |
| FR-40 | Auditoría | L/P | Evidencia local automática, consulta central online |
| FR-41 | SaaS | N/O | Requiere autoridad central |
| FR-42 | IA | N/O | Requiere autoridad central |

## 09. Conflictos y resolución

| Código propuesto | Causa | Resolución |
|---|---|---|
| STOCK_INSUFFICIENT | Stock central insuficiente | Revisar evidencia, regularizar o devolver |
| PRICE_VERSION_MISMATCH | Precio no aceptado | Validar política histórica; ajuste autorizado |
| CASH_SESSION_CLOSED | Caja cerrada | Conciliar con sesión original |
| GRANT_EXPIRED | Concesión fuera de plazo | Revisión supervisada |
| DEVICE_REVOKED | Terminal revocada | Recuperación por supervisor |
| PERMISSION_CHANGED | Permiso retirado | No ejecutar; preservar evidencia |
| IDEMPOTENCY_MISMATCH | Misma clave, distinto contenido | Bloquear y alertar seguridad |
| DEPENDENCY_FAILED | Antecedente no aceptado | Bloquear descendientes |
| POLICY_LIMIT_EXCEEDED | Cuota excedida | Conciliación y auditoría |
| SNAPSHOT_UNAVAILABLE | Versión histórica no recuperable | Revisión manual |

OF-028. No usar last-write-wins para dinero, inventario, permisos ni estados. Resolución central exige permiso granular, motivo, evidencia, versión esperada, idempotencia y segregación de funciones según Security Specification. Conservar vínculo operación original → expediente → resolución → asientos/movimientos. La ruta y tablas de conciliación deben formalizarse antes de implementación.

## 10. Service worker, actualizaciones y hardware

OF-029. Precache shell y assets con manifiesto versionado. No interceptar escrituras para reintentar sin pasar por outbox. Navegación offline devuelve shell compatible, no páginas administrativas cacheadas con datos sensibles. Evitar cachear respuestas de auth, API financiera y URLs firmadas.

OF-030. Instalar versión nueva en paralelo; activar cuando no exista transacción local activa y se verifique compatibilidad de cola. Migraciones IndexedDB deben conservar payload original, resultados y recibos. Si falla migración, bloquear escritura y conservar datos; ofrecer recuperación supervisada. No usar clear storage como reparación.

OF-031. Mantener compatibilidad servidor con versiones de comandos pendientes durante ventana aprobada. Si versión ya no es aceptada, tramitar recuperación de evidencia. Actualización crítica de seguridad puede bloquear nuevas ventas, pero no destruir pendientes.

OF-032. Impresión es efecto independiente: estados queued, printing, printed, unknown, failed. Si no hay confirmación fiable del hardware, mostrar unknown; reimpresión manual marcada copia. Nunca repetir venta para imprimir. Adaptadores WebUSB/WebSerial sujetos a navegador, permisos y hardware; alternativa agente local firmado o diálogo de impresión. No asumir compatibilidad universal.

OF-033. KDS local solo muestra pedidos originados en la misma terminal o recibidos previamente; no simular coordinación entre dispositivos. Si se requiere LAN real, diseñar gateway local con autenticación, persistencia, elección de autoridad, recuperación y sincronización en ADR separado. No incluido en v1 base.

## 11. UX y recuperación operativa

Mostrar banner persistente con estado, última sincronización, pendientes, conflictos y tiempo restante estimado. Diferenciar «registrado en dispositivo» de «aceptado por servidor». No usar solo color; anunciar cambios mediante texto accesible. Deshabilitar acciones no permitidas con explicación. Mostrar recibos pendientes y botón de sincronización manual; no presentar saldo global como actual.

Procedimiento ante pérdida de red: verificar indicador, continuar únicamente si autorizado, registrar efectivo y entregar recibo provisional. Ante reinicio: abrir misma instalación y perfil, comprobar integridad y cola; si reloj no verificable, bloquear nuevas ventas hasta reconexión. Ante pérdida de dispositivo: revocar centralmente, inventariar recibos físicos y efectivo, reconstruir hechos mediante conciliación supervisada sin inventar ventas. Ante almacenamiento lleno: detener nuevas ventas y conservar evidencia. Ante error de servidor: no reinstalar ni borrar datos; escalar con identificador de incidencia.

## 12. Observabilidad, seguridad y operación

Métricas: edad máxima de cola, operaciones pendientes por terminal, tasa de conflictos, latencia de sincronización, duplicados deduplicados, expiraciones, fallos de persistencia, versiones activas, fallos de impresión y expedientes abiertos. No enviar payloads completos ni PII a telemetría. CorrelationId enlaza comando y resultado; logs locales limitados y exportación protegida. Alertar por cola envejecida, dispositivo revocado con pendientes y secuencias anómalas. Umbrales deben aprobarse en piloto.

Amenazas: XSS, robo de terminal, manipulación de reloj, replay, cambio de tenant, alteración de precios, extracción de caché, actualización maliciosa. Controles: CSP, validación, firma de concesión, cuotas, RLS y autorización central, idempotencia, minimización, aislamiento local, versiones y auditoría. Ninguna firma de dispositivo prueba por sí sola que el efectivo fue recibido físicamente.

## 13. Pruebas obligatorias

Cada caso requiere fixture aislado, evidencia de estado local y central, y verificación de dinero/inventario cuando aplique. Ejecutar con navegador real y hardware objetivo; mocks no sustituyen piloto.

| ID | Escenario | Resultado esperado |
|---|---|---|
| OF-T001 | Primera carga sin red | Bloqueo explícito |
| OF-T002 | Snapshot incompleto | No activar staging |
| OF-T003 | Cambio de tenant | No mostrar datos anteriores |
| OF-T004 | Concesión vencida | Bloquear nuevas ventas |
| OF-T005 | Reloj retrocede | Exigir revalidación |
| OF-T006 | Reinicio sin tiempo verificable | Bloquear nuevas ventas; conservar cola |
| OF-T007 | Venta efectivo válida | Persistencia atómica y recibo provisional |
| OF-T008 | Cuota agotada | Bloqueo antes de cobro |
| OF-T009 | IndexedDB falla | No declarar éxito |
| OF-T010 | Disco lleno | No eliminar pendientes |
| OF-T011 | Dos pestañas venden | Secuencias únicas |
| OF-T012 | Crash tras commit local | Recuperar operación y recibo |
| OF-T013 | Crash antes de commit | Sin operación parcial |
| OF-T014 | Respuesta perdida tras commit central | Reintento sin duplicar efectos |
| OF-T015 | Misma clave y payload distinto | Conflicto de seguridad |
| OF-T016 | Lote mixto | Resultados independientes |
| OF-T017 | Dependencia cíclica | Rechazo |
| OF-T018 | Dependencia fallida | Descendiente bloqueado |
| OF-T019 | Última unidad en dos terminales | Conflicto explícito sin perder efectivo |
| OF-T020 | Precio cambiado | Conservar evidencia histórica |
| OF-T021 | Caja cerrada | Expediente ligado a caja original |
| OF-T022 | Operador revocado | No aceptar automáticamente |
| OF-T023 | Dispositivo revocado | Bloqueo al reconectar |
| OF-T024 | Tarjeta offline | No simular autorización |
| OF-T025 | CFDI offline | No emitir |
| OF-T026 | Canje global offline | Bloqueo |
| OF-T027 | Cursor expirado | Reset sin borrar outbox |
| OF-T028 | Página de cambios interrumpida | Repetición idempotente |
| OF-T029 | Tombstone | Retirar registro local autorizado |
| OF-T030 | Realtime perdido | Recuperar por feed |
| OF-T031 | HTTP 429 | Respetar Retry-After |
| OF-T032 | HTTP 401 | Reautenticar sin perder cola |
| OF-T033 | Portal cautivo | No declarar API online |
| OF-T034 | Sin Background Sync | Sincronizar al abrir |
| OF-T035 | Actualización con pendientes | Preservar payload y resultados |
| OF-T036 | Migración local falla | Bloqueo recuperable |
| OF-T037 | Impresora desconectada | Venta intacta |
| OF-T038 | Impresión incierta | Copia manual sin nueva venta |
| OF-T039 | Cambio de moneda no autorizado | Bloqueo |
| OF-T040 | Cierre con pendientes | No cierre definitivo |
| OF-T041 | Resolución duplicada | Un único ajuste |
| OF-T042 | Logout con pendientes | Evidencia protegida |
| OF-T043 | Permiso de lectura retirado | Invalidar proyección |
| OF-T044 | Pérdida física de terminal | Procedimiento de conciliación sin garantía de recuperación |
| OF-T045 | Red intermitente prolongada | Sin duplicados ni pérdida silenciosa |

## 14. Implementación por etapas y Definition of Done

| Etapa | Entregable | Puerta de salida |
|---|---|---|
| A | Contratos, ADR y modelo de amenazas | Políticas y cuotas aprobadas |
| B | Shell PWA y almacenamiento | Bootstrap y migración verificadas |
| C | Concesión y contexto de caja | Expiración, aislamiento y revocación probados |
| D | POS provisional y outbox | Atomicidad y recibos probados |
| E | Sync central y feed | Idempotencia y cursor sin huecos |
| F | Conciliación y auditoría | Efectos financieros verificables |
| G | Hardware y actualización | Matriz de dispositivos validada |
| H | Piloto y hardening | Pruebas de red, seguridad y recuperación aprobadas |

Fases 01–20 deben preparar identificadores, versiones, transacciones, snapshots, eventos y permisos; fase 21 integra offline/hardware; fase 23 endurece; fase 24 piloto. Feature flag por tenant/sucursal/dispositivo, deshabilitada por defecto. Desactivación bloquea nuevas operaciones, no impide recuperación autorizada de pendientes. No declarar terminado hasta ejecutar los 45 casos, verificar trazabilidad, documentar limitaciones reales por navegador y demostrar conciliación sin diferencias inexplicadas.

## 15. Decisiones pendientes y referencias

Propuestas no aprobadas: 8 h, 50 operaciones/1 MiB por lote, timeout 5 s, sondeo 30 s, moneda única de caja, límites monetarios y por SKU, antigüedad máxima de snapshot, retención de resultados, compatibilidad de versiones, navegadores y hardware certificados, estrategia de cifrado y recuperación. No implementar valores críticos faltantes como constantes arbitrarias. Contratos adicionales necesarios: emisión de concesión, bootstrap consistente, recuperación de evidencia, resolución de conflictos, consulta de estado y política de cuotas; actualizar OpenAPI y diccionario físico antes de codificar. No se modifica ningún documento anterior en esta entrega.

Referencias internas: Master Specification §§05, 08, 11, 12, 19; Database Architecture §8 DB-10 y ops.devices/sync_operations; Business Rules BRD-118–121 y E2E-15; API Specification §§08–10; Security Specification seguridad offline; Financial Engine reglas de caja, reconocimiento y reversión; UI/UX Design System estados offline. Referencias externas para verificar antes de implementar: MDN IndexedDB, Service Worker API, Storage API, Web Locks API, Background Synchronization API y Web Crypto API; OWASP ASVS y documentación del proveedor de base de datos. No se ha comprobado compatibilidad actual de navegadores ni ejecutado código o pruebas de hardware.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H06/H07: sequence, grantId y snapshotId son campos obligatorios del contrato de diseño de batch. Validar correspondencia de deviceId exterior e interior, concesión, snapshot, secuencia y dependencias. Escritura offline apagada por defecto hasta aprobación de cuotas por dispositivo/caja, expiración, custodia y pruebas; 8 horas sigue siendo propuesta. Preservar evidencia de efectivo y outbox incluso ante revocación o reset.
