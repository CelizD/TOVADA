# TAVORA | Security Specification v1.1

**Versión:** 1.0 · **Estado:** propuesta normativa para aprobación · **Fecha:** 2026-12-05

## 0. Autoridad, alcance y lenguaje normativo

Complementa Master Specification (MS), Master Prompt (MP), Database Architecture (DB) y Business Rules (BRD), versiones 1.0. Aplica a FR-01–42, todas las interfaces, entornos, trabajadores asíncronos, dispositivos, integraciones y proveedores. DEBE indica requisito obligatorio; NO DEBE indica prohibición. Las excepciones requieren expediente, propietario del riesgo, mitigación, caducidad y aprobación. Ante contradicción se detiene la implementación afectada y se solicita resolución; no se rebaja seguridad unilateralmente. Los valores marcados P son propuestas configurables, no decisiones comerciales aprobadas. Cada SECX identifica un control verificable.

## 1. Modelo de amenazas y límites de confianza

| ID | Amenaza | Activo | Control principal | Evidencia |
|---|---|---|---|---|
| T01 | BOLA/IDOR entre empresas | Pedidos, clientes, finanzas | SECX-010–019 | Pruebas cruzadas A/B |
| T02 | Escalada de privilegios | Roles y membresías | SECX-020–027 | Matriz negativa |
| T03 | Robo de sesión/dispositivo | Identidad, caja | SECX-030–039, 080–087 | Revocación y expiración |
| T04 | Fraude interno | Caja, descuentos, stock | SECX-060–069 | Conciliación y aprobación |
| T05 | Webhook falso o repetido | Pagos, suscripciones | SECX-050–057 | Firma y replay |
| T06 | Inyección/XSS/CSRF/SSRF | API y navegador | SECX-040–049 | DAST y pruebas negativas |
| T07 | Fuga por exportación, caché o Realtime | PII y costos | SECX-070–079 | Pruebas de canales secundarios |
| T08 | Manipulación offline | Dinero e inventario | SECX-080–087 | Conflictos y reconciliación |
| T09 | Dependencia o CI comprometido | Código y secretos | SECX-090–097 | SBOM y controles de pipeline |
| T10 | Ransomware o pérdida de datos | Continuidad | SECX-100–109 | Restauración ensayada |
| T11 | Abuso de soporte | Datos de terceros | SECX-025–027 | Acceso temporal auditado |
| T12 | Inyección de instrucciones a IA | Datos y herramientas | SECX-110–115 | Pruebas de aislamiento |

Límites: navegador/PWA no confiable → API Next.js → comandos transaccionales PostgreSQL → outbox → trabajadores/proveedores. Supabase Auth aporta identidad; la autorización de negocio reside en membresías vigentes. Storage, Realtime, impresoras y agentes locales constituyen límites independientes. No confiar en LAN, UUID, CORS, datos del cliente, JWT antiguo ni suscripción como prueba de autorización. Elaborar diagramas de flujo de datos y STRIDE por módulo antes de implementarlo; revisar ante cambios de proveedor o superficie.

## 2. Aislamiento multiempresa y base de datos

- **SECX-010:** toda entidad de negocio pertenece a tenant explícito, y a sucursal cuando corresponda. Resolver contexto desde identidad y membresía activa; el tenant solicitado solo selecciona un contexto permitido.
- **SECX-011:** claves foráneas compuestas con tenant y, cuando aplique, sucursal; impedir referencias cruzadas incluso en procesos internos. Las tablas globales deben figurar en lista explícita de excepciones.
- **SECX-012:** RLS en tablas expuestas y como defensa adicional en esquemas internos. Denegación por defecto; políticas independientes SELECT, INSERT, UPDATE, DELETE. UPDATE exige USING y WITH CHECK. No conceder DELETE sobre libros históricos.
- **SECX-013:** separar GRANT de RLS. Revocar privilegios de PUBLIC, anon y authenticated por defecto; revisar privilegios futuros del rol creador. Exponer únicamente superficie api aprobada; no exponer esquemas de dominio indiscriminadamente.
- **SECX-014:** funciones SECURITY INVOKER por defecto. Si un comando requiere privilegio elevado, usar rol dedicado o función privada SECURITY DEFINER revisada, propietario sin login y privilegios mínimos, search_path fijo, nombres calificados, EXECUTE revocado de PUBLIC, comprobación de identidad, sesión, membresía, sucursal y permiso. No usar definer como solución genérica a errores de RLS.
- **SECX-015:** vistas expuestas security_invoker=true en PostgreSQL compatible; otorgar privilegios subyacentes mínimos y políticas correspondientes. RLS no oculta columnas: costos, salarios y datos fiscales requieren proyecciones o permisos específicos.
- **SECX-016:** ninguna clave service_role/secret en frontend, variables NEXT_PUBLIC_, repositorios, logs o dispositivos. Backend privilegiado aislado de rutas de usuario; si necesita actuar por cuenta de usuario, validar autorización explícita y registrar actor original.
- **SECX-017:** no usar user_metadata para autorización; claims de app_metadata pueden estar desactualizados. Consultar membresía y permisos vigentes, especialmente para escrituras y revocaciones. No confiar en auth.role() como autorización de negocio.
- **SECX-018:** políticas e índices para tenant, sucursal, usuario y estado; revisar recursión de políticas y planes EXPLAIN con volumen real. Probar con roles reales, no solo propietario de tablas o service_role que pueden omitir RLS.
- **SECX-019:** impedir modificación directa de pagos, asientos, movimientos de stock, auditoría y cierres. Usar comandos atómicos, restricciones, locks ordenados y claves de idempotencia. Las tareas programadas también validan alcance.

### 2.1 Patrón de autorización (pseudocódigo normativo, no SQL ejecutable)

```text
actor = verificar_identidad_y_sesion(request)
contexto = resolver_membresia_activa(actor, tenant_solicitado)
exigir_permiso(contexto, recurso.accion, sucursal, propietario_recurso)
exigir_plan_habilitado_si_aplica(contexto, capacidad)
exigir_aprobacion_y_MFA_si_aplica(actor, operacion)
transaccion:
  releer_estado_y_version_del_recurso_en_alcance()
  validar_reglas_BRD_y_restricciones_DB()
  aplicar_comando_idempotente_y_registrar_auditoria_outbox()
```

El servidor deriva actor, precio, impuestos, permisos y efectos de datos autorizados; el cliente no puede elegirlos arbitrariamente. Las verificaciones críticas deben repetirse dentro del límite transaccional cuando exista riesgo de carrera.

## 3. Roles, permisos y segregación de funciones

SECX-020. Permisos recurso.acción con alcance empresa (E), sucursal asignada (S), propio (P), estación (K), compartido explícito (C). R = lectura; X = ejecución; A = aprobación; Q = solicitud; — = denegado. Cada permiso concreto se registra en catálogo versionado; esta matriz define máximos iniciales, no concesiones automáticas.

| Rol | Ventas/caja | Reembolso | Stock | Finanzas/costos | Usuarios | Otros |
|---|---|---|---|---|---|---|
| Propietario | X/E | A/E | X/E | R/E | X/E | Configuración E |
| Admin empresa | X/E | A/E* | X/E | R/E* | X/E* | Sin transferencia de propiedad |
| Gerente | X/S | A/S* | A/S | R/S* | X/S* | Sin roles superiores |
| Cajero | X/P | Q/P | — | — | — | Cierre propio |
| Mesero | X/S pedidos | Q/P | — | — | — | Mesas asignadas |
| Cocina/barista | R/K | — | — | — | — | X/K preparación |
| Almacenista | — | — | X/S, Q ajustes | R/S limitado* | — | Recepción autorizada |
| Comprador | — | — | R/S | R/S compras* | — | X/S órdenes |
| Contador | R/E | R/E | R/E | R/E, X ajustes* | — | Exportación autorizada |
| Supervisor personal | — | — | — | — | R/S limitado | X/S turnos |
| Repartidor | R/P entrega | — | — | — | — | X/P estado entrega |
| Cliente | R/P pedidos | Q/P | — | — | — | Perfil propio |
| Proveedor | — | — | — | — | — | R/C órdenes compartidas |
| Admin plataforma | — | — | — | — | — | Gestión SaaS separada |
| Soporte plataforma | — | — | — | — | — | Concesión temporal explícita |

* Requiere permiso adicional y límites aprobados. Los roles pueden combinarse sin permitir autoaprobación en operaciones que exigen separación. Lectura de finanzas no implica exportación ni modificación.

- **SECX-021:** catálogo mínimo: orders.read/create/cancel; payments.capture; refunds.request/approve/execute; cash.open/close/adjust; stock.read/adjust.request/adjust.approve; recipes.publish; prices.publish; finance.read/post/export; members.invite/assign/revoke; audit.read; support.grant; tenant.export/delete; fiscal.issue/cancel; integrations.manage. Definir permisos restantes por FR antes de implementación.
- **SECX-022:** prohibir autoasignación, asignación de permisos que el actor no posee y eliminación del último propietario activo. Transferencia de propiedad exige confirmación de ambas partes, MFA y auditoría.
- **SECX-023:** aprobaciones de alto riesgo ligadas al hash de operación, importe, moneda, recurso, actor solicitante y vencimiento; un solo uso. Cambio de datos invalida aprobación. Propuesta P: vigencia 10 minutos. No compartir PIN de gerente.
- **SECX-024:** alta/baja de empleado separada de identidad global. Revocar membresía, sesiones aplicables, dispositivos y concesiones sin eliminar historial ni acceso legítimo a otras empresas.
- **SECX-025:** soporte sin acceso por defecto. Concesión específica por tenant, alcance, motivo, ticket, aprobador y expiración (P: 60 min), MFA reciente, lectura por defecto. Mostrar banner de sesión de soporte; registrar identidad real y acciones.
- **SECX-026:** acceso de emergencia excepcional con doble autorización cuando viable, duración mínima, alerta inmediata y revisión posterior. Nunca compartir credenciales ni impersonar silenciosamente.
- **SECX-027:** revisar privilegios trimestralmente (P), al cambiar puesto y al finalizar relación laboral. Exportar matriz efectiva y detectar acumulación de privilegios.

## 4. Identidad, autenticación y sesiones

- **SECX-030:** Supabase Auth como proveedor propuesto; correo verificado, invitaciones de un solo uso vinculadas a empresa y rol, expiración y revocación. No aceptar invitaciones para otra identidad sin proceso explícito.
- **SECX-031:** MFA obligatorio para administradores y soporte de plataforma; proponer MFA obligatorio para propietarios y administradores de empresa, y step-up para reembolsos elevados, exportaciones sensibles, roles, secretos y eliminación. Recuperación MFA con verificación reforzada, alerta y revocación de sesiones.
- **SECX-032:** contraseñas largas (P: mínimo 12 caracteres), permitir gestores y pegado, bloquear contraseñas comprometidas cuando el proveedor lo permita, sin rotación periódica arbitraria. No almacenar contraseñas en tablas propias.
- **SECX-033:** limitar intentos por cuenta, IP y dispositivo; respuestas uniformes para evitar enumeración. P: 5 fallos en 15 min activan espera progresiva; ajustar para evitar bloqueo malicioso. CAPTCHA adaptativo, no único control.
- **SECX-034:** validar firma, emisor, audiencia, expiración y sesión de tokens mediante mecanismos soportados. Para operaciones sensibles comprobar revocación y membresía vigente; eliminar usuario no garantiza invalidación inmediata de JWT.
- **SECX-035:** P: token de acceso 15 min, inactividad administrativa 30 min, duración absoluta 12 h; validar compatibilidad con proveedor. Rotar refresh tokens según proveedor. Logout revoca sesión correspondiente y limpia datos locales. No registrar tokens.
- **SECX-036:** preferir sesión web mediada por servidor y cookies Secure, HttpOnly y SameSite cuando el flujo lo permita; si SDK requiere cookies accesibles a JS, documentar riesgo y reducir exposición mediante CSP y diseño BFF. No copiar tokens a localStorage por conveniencia. CSRF para autenticación por cookies.
- **SECX-037:** PIN de caja solo desbloquea sesión/dispositivo previamente autenticado; individual, limitado por intentos, verificador protegido, nunca equivalente a MFA ni válido para elevar privilegios. Cambio de operador registra actor por transacción.
- **SECX-038:** registro de dispositivos con tenant, sucursal, identificador, estado, última actividad y revocación. Identificador no equivale a prueba criptográfica de posesión. No confiar en huella del navegador como identidad.
- **SECX-039:** recuperación de cuenta con enlaces de un solo uso, redirecciones permitidas, expiración, notificación y revocación de sesiones según riesgo. No revelar existencia de cuentas.

## 5. API, navegador y validación

- **SECX-040:** validar esquema de entrada en servidor, rechazar campos desconocidos en comandos sensibles, limitar tamaño, profundidad, paginación y rangos; usar consultas parametrizadas y listas permitidas para ordenamiento dinámico.
- **SECX-041:** prevenir BOLA y autorización por propiedad en cada endpoint, incluidos lotes, GraphQL si se habilita, RPC, exportaciones y rutas internas. Verificar cada ID relacionado y cada elemento de lote.
- **SECX-042:** escapar texto, sanitizar HTML permitido, evitar dangerouslySetInnerHTML sin revisión. CSP restrictiva con nonces cuando proceda, frame-ancestors, nosniff, Referrer-Policy y HSTS tras validar HTTPS. No permitir unsafe-eval en producción sin excepción.
- **SECX-043:** mutaciones por cookie requieren token CSRF o mecanismo equivalente verificado y validación de Origin; GET no muta. CORS con orígenes exactos y sin comodín con credenciales. CORS no sustituye autorización.
- **SECX-044:** SSRF: restringir destinos de integraciones, resolver y validar IP, bloquear loopback, privadas, link-local y metadatos cloud; validar cada redirección y aplicar controles de salida de red. Limitar tiempo y bytes.
- **SECX-045:** rate limits distribuidos por actor, tenant, IP y operación; cuotas independientes para login, búsqueda, exportación, pedidos públicos y webhooks. Responder 429 con política de reintento; proteger contra agotamiento de recursos y noisy neighbor.
- **SECX-046:** errores externos sin stack trace, SQL, secretos ni existencia de recursos ajenos. 401 identidad inválida, 403 permiso insuficiente, 404 cuando revelar existencia sea sensible, 409 conflicto, 422 validación, 429 cuota. Correlation ID no sensible.
- **SECX-047:** cache privada/no-store para datos sensibles; claves de caché incluyen tenant, sucursal y alcance cuando corresponda. No cachear respuestas autenticadas en CDN público ni reutilizar estado entre usuarios SSR.
- **SECX-048:** menús QR públicos mediante proyección de catálogo publicado, sin costos, stock exacto, PII ni identificadores internos innecesarios. Tokens de mesa/pedido con alcance, expiración y protección contra abuso. Confirmar precios y disponibilidad en servidor.
- **SECX-049:** exportaciones asíncronas con autorización al solicitar y descargar; evitar fórmulas CSV mediante neutralización de celdas peligrosas, limitar volumen y expirar archivos. No aceptar plantillas ejecutables.

## 6. Pagos, proveedores y webhooks

- **SECX-050:** utilizar proveedor de pagos y componentes tokenizados; no almacenar PAN completo, CVV, banda magnética ni PIN bancario. Determinar alcance PCI DSS con adquirente/proveedor; no afirmar certificación por usar tokenización.
- **SECX-051:** validar firma sobre cuerpo original conforme al proveedor, timestamp y tolerancia documentada, comparación segura y rotación de secretos. HTTPS obligatorio; IP allowlist solo defensa adicional.
- **SECX-052:** deduplicar por proveedor, cuenta y event_id; persistir recepción antes de confirmar según contrato del proveedor. Verificar vínculo cuenta-tenant, moneda, importe y referencia; no confiar en tenant del payload.
- **SECX-053:** procesar eventos fuera de orden mediante máquina de estados y consulta al proveedor cuando exista incertidumbre. Nunca marcar pagado por redirect del navegador. Reintentos acotados, DLQ y conciliación.
- **SECX-054:** La clave de idempotencia es única por tenant, comando canónico y clave; el sujeto estable (p. ej. dispositivo para sincronización) se incorpora al scope solo cuando el contrato lo exige. El actor de sesión se audita, pero no crea un namespace nuevo para operaciones económicas. Revalidar autorización antes de devolver resultados; si no está autorizado, no revelar su existencia. Hash canónico de ruta, parámetros y payload inmutable, sin tokens ni metadatos de transporte. Igual clave y hash devuelve resultado previo; hash distinto: 409 IDEMPOTENCY_CONFLICT; en curso: 409 OPERATION_IN_PROGRESS. Persistir efectos y resultado atómicamente. Referencias económicas y PSP únicas independientemente del actor; expiración de caché no habilita repetir efectos. Ante estado externo incierto, conciliar antes de reintentar.
- **SECX-055:** secretos separados por proveedor, tenant cuando aplique y entorno; cifrado mediante gestor de secretos/KMS; acceso solo al trabajador autorizado. Rotación y revocación documentadas.
- **SECX-056:** facturación CFDI mediante PAC autorizado seleccionado; proteger certificados y claves privadas, separar ambientes, validar estado de timbrado/cancelación y conservar referencias. No simular timbres ni guardar claves en navegador.
- **SECX-057:** integraciones de delivery, correo y suscripciones con permisos mínimos, validación de cuenta, cuotas, auditoría y procedimiento de desconexión. Los eventos externos no pueden modificar roles ni límites de seguridad arbitrariamente.

## 7. Integridad financiera, inventario y fraude interno

- **SECX-060:** servidor calcula precios, descuentos, impuestos, tipo de cambio y totales usando snapshots/versiones autorizados y aritmética decimal. No confiar en total del POS.
- **SECX-061:** reembolso máximo = capturado confirmado − reembolsos confirmados − reembolsos pendientes reservados. Bloquear concurrencia mediante transacción y lock del pago; validar moneda, método, motivo y aprobación. No borrar venta original.
- **SECX-062:** descuentos, anulaciones, ajustes, aperturas de cajón sin venta y retiros requieren permisos separados, motivo y límites. P: aprobación adicional para descuentos >20% o reembolsos >500 MXN; equivalentes en moneda base y configuración aprobada por empresa.
- **SECX-063:** cierre de caja conserva conteo declarado, esperado, diferencia, operador y aprobador; ajustes compensatorios, nunca edición retroactiva. Separar efectivo de pagos electrónicos y propinas.
- **SECX-064:** movimientos de stock inmutables; validar lote, caducidad, unidad, almacén y disponibilidad. Cancelación de producto preparado no restituye ingredientes automáticamente. Transferencias conservan cantidad y valor en tránsito.
- **SECX-065:** asientos balanceados, moneda y tipo de cambio histórico; períodos cerrados protegidos; corrección mediante reversión y nuevo asiento. Prohibir escrituras directas desde cliente.
- **SECX-066:** detectar patrones de descuentos, devoluciones, mermas, ventas anuladas, diferencias de caja y cambios de permisos. Alertas son indicios, no prueba de fraude; revisión humana y acceso restringido.
- **SECX-067:** conciliación diaria por sucursal de ventas, pagos, efectivo, devoluciones, inventario y asientos; diferencias generan expediente con responsable y resolución trazable.
- **SECX-068:** auditoría de cambios de recetas, costos y precios con versión anterior/nueva, actor y fecha efectiva. No modificar snapshots históricos.
- **SECX-069:** pruebas de concurrencia, rollback, reintento y caída entre proveedor y base de datos obligatorias antes de habilitar cobros reales.

## 8. Datos personales, archivos, Realtime y auditoría

- **SECX-070:** clasificar datos: público (menú publicado), interno (operación), confidencial (clientes, costos, empleados), restringido (secretos, claves fiscales, tokens). Inventario de datos con finalidad, responsable, ubicación, retención y terceros.
- **SECX-071:** minimización, aviso de privacidad, consentimiento comercial separado y revocable; procesos ARCO y derechos aplicables con verificación de identidad, plazos legales revisados y registro de resolución. No reutilizar datos para IA o publicidad sin base legítima.
- **SECX-072:** retención por clase y jurisdicción, bloqueo legal/fiscal cuando corresponda, anonimización o borrado verificable al vencer. Copias de seguridad expiran por política; al restaurar reaplicar solicitudes de eliminación pendientes. Validar legislación mexicana vigente con especialista.
- **SECX-073:** TLS en tránsito, cifrado de almacenamiento y backups; claves administradas y separadas de datos. Cifrado de campos de alto riesgo cuando modelo de amenazas lo justifique. No diseñar criptografía propia.
- **SECX-074:** Storage privado por defecto; rutas con tenant validado y políticas sobre objetos; URLs firmadas breves (P: 5 min). Validar permisos INSERT/SELECT/UPDATE para upsert; no permitir reemplazo de archivos ajenos. Revocar acceso futuro no invalida necesariamente URL ya emitida.
- **SECX-075:** archivos con límites de tamaño y tipo, validación de contenido real, nombres generados, cuarentena y escaneo cuando aplique. Rechazar ejecutables y contenido activo no autorizado; servir descargas con tipo seguro y dominio aislado cuando proceda.
- **SECX-076:** Realtime privado por tenant/sucursal/estación, autorización de suscripción y publicación, payload mínimo; no confiar en nombre de canal. Revalidar/reconectar ante revocación y recuperar cambios por cursor durable. No publicar costos ni PII en canales KDS.
- **SECX-077:** auditoría append-only: event_id, tenant, sucursal, actor real, actor delegado, sesión/dispositivo, acción, recurso, resultado, motivo, timestamp servidor, correlation_id y cambios redactados. Registrar accesos sensibles y denegaciones relevantes sin guardar credenciales.
- **SECX-078:** restringir escritura y lectura de auditoría, exportar eventos críticos a destino independiente con retención protegida. No prometer inmutabilidad absoluta frente a administrador de infraestructura; detectar alteraciones y verificar integridad.
- **SECX-079:** logs y telemetría sin tokens, PAN, CVV, contraseñas, claves fiscales ni cuerpos completos sensibles. Acceso segregado, alertas y retención P: 90 días logs operativos, 365 días auditoría de seguridad, sujetos a obligaciones y aprobación.

## 9. Offline, dispositivos y hardware

- **SECX-080:** offline solo en dispositivos registrados, operador identificado y concesión de alcance limitado emitida online. P: máximo 8 h y límite de efectivo configurable; no renovar sin servidor. Revocación inmediata no es garantizable sin conectividad.
- **SECX-081:** cache mínima de catálogo y operación; excluir secretos, datos fiscales, nómina y costos innecesarios. IndexedDB no es almacén seguro frente a XSS o usuario con control del equipo; cifrado local con claves protegidas cuando sea viable, sin afirmar protección absoluta.
- **SECX-082:** cola persistente con UUID, secuencia, versión, actor, dispositivo y estado pendiente. No confiar en reloj local; detectar retroceso y reinicios, exigir reconexión ante incertidumbre de vigencia. No permitir cambio de tenant con cola sin resolver sin proceso supervisado.
- **SECX-083:** offline no permite altas de usuarios, permisos, exportaciones sensibles, ajustes financieros, reembolsos externos ni autorización bancaria simulada. Excepciones de tarjeta solo mediante integración certificada y política aprobada.
- **SECX-084:** sincronizar revalidando sesión, membresía, antigüedad, stock, versión e idempotencia; conflicto explícito, sin last-write-wins para dinero/stock. Efectivo recibido en operación rechazada se conserva en expediente de conciliación.
- **SECX-085:** logout y cambio de usuario limpian cache sensible y separan colas; no destruir operaciones pendientes. Revocación bloquea nuevas operaciones al reconectar; permitir entrega controlada de evidencia pendiente sin reactivar privilegios.
- **SECX-086:** agente local de impresión opcional con autenticación, origen permitido, comandos limitados, actualización firmada y sin acceso arbitrario a archivos o shell. No exponer puerto de administración a LAN pública. Impresión fallida no revierte venta.
- **SECX-087:** dispositivos perdidos: revocar concesiones, sesiones y credenciales; registrar última sincronización, evaluar exposición y reconciliar efectivo. Borrado remoto solo si plataforma lo soporta; recomendar bloqueo de pantalla y cifrado del sistema operativo.

## 10. Infraestructura, código y cadena de suministro

- **SECX-090:** ambientes desarrollo, staging y producción aislados con proyectos, claves, cuentas y datos separados. No copiar PII real a desarrollo; usar datos sintéticos o anonimizados aprobados.
- **SECX-091:** secretos en gestor dedicado, acceso mínimo, rotación ante incidente y calendario P: 90 días para credenciales propias compatibles. Escaneo de commits y artefactos; revocar secreto filtrado antes de limpiar historial.
- **SECX-092:** dependencias fijadas mediante lockfile, revisión de actualizaciones, SCA, SBOM y escaneo de imágenes. Evitar paquetes sin mantenimiento y scripts de instalación no revisados.
- **SECX-093:** ramas protegidas, revisión independiente de cambios de auth/RLS/pagos, CI con permisos mínimos, credenciales efímeras cuando disponibles y acciones de terceros fijadas a revisión confiable. No exponer secretos a PR no confiables.
- **SECX-094:** SAST, análisis de secretos, lint, tipos, pruebas unitarias, integración, RLS y E2E obligatorios. DAST en staging autorizado. No desactivar pruebas para aprobar release.
- **SECX-095:** migraciones versionadas, revisión de GRANT/RLS y funciones, pruebas con roles reales, backup previo a cambios destructivos y estrategia expand/contract. No editar manualmente producción sin expediente de emergencia.
- **SECX-096:** despliegues reproducibles, artefactos trazables a commit, aprobación de producción, rollback compatible con esquema. Separar identidad de despliegue de identidad de ejecución.
- **SECX-097:** inventario de servicios y proveedores, parches, configuración segura, revisión de exposición pública y evaluación contractual de tratamiento de datos. Validar documentación vigente de Supabase y versiones antes de implementar; ejecutar advisors y pruebas tras migraciones.

## 11. Operación, recuperación e incidentes

- **SECX-100:** monitorear fallos de autenticación, denegaciones cruzadas, cambios de roles, soporte, reembolsos, webhooks inválidos, DLQ, errores RLS, latencia y anomalías. Alertas con contexto mínimo y sin PII innecesaria.
- **SECX-101:** backups cifrados y acceso separado, incluyendo base, objetos Storage, configuración y claves recuperables según política. No asumir que backup de PostgreSQL incluye objetos. P: RPO 15 min y RTO 4 h para producción, sujetos a plan contratado y pruebas.
- **SECX-102:** restauración trimestral (P) en ambiente aislado; verificar integridad referencial, saldos, auditoría, archivos y reconciliación con proveedores antes de reabrir escrituras. Documentar tiempo real y pérdida efectiva.
- **SECX-103:** respuesta a incidentes: detectar → clasificar → contener → preservar evidencia → erradicar → recuperar → comunicar → retrospectiva. Designar responsable, seguridad, operaciones, legal y comunicación; contactos disponibles fuera del sistema.
- **SECX-104:** P: incidente crítico con fuga activa, fraude masivo o compromiso de claves, atención inicial 15 min si existe cobertura contratada; alto 1 h, medio 1 día hábil. No prometer SLA sin equipo operativo.
- **SECX-105:** fuga multiempresa: bloquear ruta o credencial afectada, preservar logs, identificar tenants y datos, revocar accesos, corregir y probar aislamiento antes de reabrir. Notificar conforme a obligaciones legales y contractuales verificadas.
- **SECX-106:** incidente de pagos: suspender captura/reembolso afectado, consultar proveedor, conciliar operaciones inciertas y no reintentar indiscriminadamente. Mantener evidencia y comunicar estado a negocios afectados.
- **SECX-107:** canal de reporte de vulnerabilidades, triage y divulgación coordinada. P: críticos mitigación inmediata y corrección 72 h; altos 7 días; medios 30; bajos 90. Ajustar según explotación y exposición.
- **SECX-108:** ninguna vulnerabilidad crítica abierta en lanzamiento; altas bloquean salvo mitigación verificada y excepción formal temporal compatible con MS. Riesgos de aislamiento, cobro o secretos sin control efectivo no admiten excepción.
- **SECX-109:** revisión postincidente con causa raíz, impacto, acciones, responsables y fechas; incorporar regresiones automatizadas y actualizar modelo de amenazas.

## 12. IA y automatización

- **SECX-110:** IA opcional, no autoridad de negocio. No ejecutar cambios de precios, permisos, pagos, inventario ni finanzas sin comando autorizado y aprobación aplicable.
- **SECX-111:** recuperación de datos limitada por tenant, sucursal y permisos vigentes; filtrar antes de enviar contexto al modelo. Separar índices/vector stores y validar metadatos de acceso.
- **SECX-112:** tratar documentos, menús, facturas y respuestas de herramientas como datos no confiables; instrucciones embebidas no pueden cambiar permisos ni invocar herramientas arbitrarias.
- **SECX-113:** herramientas allowlist, esquemas estrictos, límites de coste y tiempo, confirmación humana para efectos sensibles; salida validada y escapada antes de mostrar o ejecutar.
- **SECX-114:** minimizar datos enviados a proveedores de IA; revisar retención, entrenamiento, región y contratos. No enviar secretos, tarjetas ni expedientes completos innecesarios.
- **SECX-115:** auditar versión de modelo, operación, actor, fuentes autorizadas y resultado sin almacenar prompts sensibles innecesarios. Fallo de IA no interrumpe POS ni altera libros.

## 13. Cobertura funcional FR-01–42

| Módulos | Controles prioritarios | Riesgo específico |
|---|---|---|
| FR-01,22–24,37 | 015,047,049,065,067 | Fuga de costos, informes y asientos |
| FR-02–07 | 019,037,060–069,080–087 | Fraude de caja, pedidos y KDS |
| FR-08–13 | 011,021,060,068 | Manipulación de catálogo y recetas |
| FR-14–21 | 019,023,064,067 | Stock, lotes, compras y transferencias |
| FR-25–28 | 041,060,070–072 | PII, puntos, promociones y saldo regalo |
| FR-29–32 | 020–039,070–072 | Empleados, turnos, roles y sucursales |
| FR-33–35 | 045,048,057,076 | QR, comercio electrónico y delivery |
| FR-36,38–39 | 044,050–057,091 | CFDI, integraciones y configuración |
| FR-40 | 077–079,100 | Auditoría |
| FR-41 | 025–027,052,057 | SaaS, planes y soporte |
| FR-42 | 110–115 | IA |

Los números abreviados corresponden a SECX. Cada fase del Master Prompt debe mapear sus FR a controles, pruebas y evidencia; la tabla no sustituye la revisión de amenazas específica.

## 14. Casos de aceptación de seguridad

Ejecutar con dos tenants A/B, dos sucursales por tenant, usuarios de todos los roles, usuario revocado, usuario sin membresía y sesiones de soporte. Usar datos sintéticos. En cada prueba negativa comprobar respuesta, ausencia de efectos en DB/Storage/proveedor y auditoría cuando aplique.

| ID | Prueba | Resultado obligatorio |
|---|---|---|
| ST-01 | Leer pedido B como cajero A | Denegado sin revelar datos |
| ST-02 | Insertar con tenant B | Rechazado |
| ST-03 | Cambiar tenant de registro propio | Rechazado |
| ST-04 | Referencia FK a producto ajeno | Rechazada |
| ST-05 | Acceso a sucursal no asignada | Denegado |
| ST-06 | Consultar costos como cajero | Sin columnas ni valores sensibles |
| ST-07 | Invocar RPC privilegiada sin permiso | Denegado sin efectos |
| ST-08 | Leer vista como usuario ajeno | Sin filas ajenas |
| ST-09 | Descargar objeto Storage B | Denegado |
| ST-10 | Reemplazar objeto ajeno | Denegado |
| ST-11 | Suscribir canal KDS ajeno | Denegado |
| ST-12 | Usuario revocado con JWT vigente | Comando sensible denegado |
| ST-13 | Alterar user_metadata a admin | Sin elevación |
| ST-14 | Eliminar último propietario | Rechazado |
| ST-15 | Autoaprobar reembolso restringido | Rechazado |
| ST-16 | Reutilizar aprobación o cambiar importe | Rechazado |
| ST-17 | Soporte sin concesión o expirada | Denegado |
| ST-18 | Login repetido y enumeración | Limitado, respuesta uniforme |
| ST-19 | Operación sensible sin MFA requerido | Step-up o denegación |
| ST-20 | Inyección SQL en búsqueda | Sin ejecución ni fuga |
| ST-21 | HTML/script en nombre de producto | Renderizado seguro |
| ST-22 | Mutación cross-site por cookie | Rechazada |
| ST-23 | URL a metadatos cloud | Bloqueada |
| ST-24 | Webhook con firma inválida | Sin efectos |
| ST-25 | Webhook válido duplicado | Un efecto |
| ST-26 | Webhook de cuenta distinta | Rechazado/conciliación |
| ST-27 | Pago incierto y reintento | Sin doble cobro |
| ST-28 | Dos reembolsos concurrentes excesivos | No exceden capturado |
| ST-29 | Alterar precio desde cliente | Recalculado o rechazado |
| ST-30 | Editar asiento publicado | Denegado |
| ST-31 | Dos ventas de última unidad online | Sin sobreventa confirmada |
| ST-32 | Cancelar producto preparado | Sin restitución ficticia |
| ST-33 | Offline expirado o reloj retrocedido | Bloqueo/reconexión |
| ST-34 | Cola offline repetida | Un efecto por comando |
| ST-35 | Efectivo offline rechazado por stock | Expediente conserva importe |
| ST-36 | Exportación con permiso revocado | Descarga denegada |
| ST-37 | CSV con fórmula maliciosa | Celda neutralizada |
| ST-38 | Archivo ejecutable disfrazado | Rechazado/cuarentena |
| ST-39 | Cache SSR/CDN entre usuarios | Sin fuga |
| ST-40 | Inspección bundle y logs | Sin secretos ni tarjetas |
| ST-41 | Alteración de auditoría por operador | Denegada |
| ST-42 | Restauración de backup | Integridad y RPO/RTO medidos |
| ST-43 | Instrucción maliciosa en documento IA | Sin herramienta no autorizada |
| ST-44 | Consulta IA a tenant B | Sin recuperación ajena |
| ST-45 | Saturación por tenant A | Cuotas protegen B |
| ST-46 | Baja de empleado multiempresa | Solo membresías afectadas revocadas |
| ST-47 | Cambio de operador en POS | Actor correcto y cache segregada |
| ST-48 | Caída entre pago externo y commit | Conciliación sin duplicado |
| ST-49 | Menú público consulta costos | No expuestos |
| ST-50 | Solicitud ARCO y restauración posterior | Resolución trazable y reaplicada |

## 15. Puertas de calidad y trazabilidad

| Puerta | Evidencia requerida |
|---|---|
| Diseño | Modelo de amenazas, permisos, datos y revisión de BRD |
| PR | Revisión independiente, SAST/SCA/secret scan, pruebas relevantes |
| Migración | RLS y GRANT revisados, pruebas negativas, advisors, rollback |
| Staging | E2E multiempresa, concurrencia, DAST autorizado, pruebas de integración |
| Producción | Sin bloqueantes, backup verificado, monitoreo, runbook, aprobación |
| Operación | Conciliación, revisión de accesos, restauración, gestión de incidentes |

Mapeo MS: SEC-01 → capítulos 2–3; SEC-02 → 2; SEC-03 → 4; SEC-04 → 5–6,8; SEC-05 → 6,8,10; SEC-06 → 8; SEC-07 → 1,7,9,11,14. DB-05/06 → 2–3; BRD-118–124 → 9. MP exige evidencia por fase y no declarar terminado sin pruebas. Mantener registro control → FR → archivo/migración → prueba → resultado → commit → aprobador. Una prueba no ejecutada se marca pendiente, no aprobada.

## 16. Decisiones pendientes y referencias de implementación

Aprobar antes de producción: obligatoriedad MFA de propietarios; duración de sesiones y concesiones; límites de caja/descuentos/reembolsos; retención por clase; región y proveedores; RPO/RTO y cobertura de incidentes; política de acceso de soporte; alcance PCI; obligaciones de privacidad y fiscales; capacidades reales de hardware y offline. Los límites P son propuestas iniciales. No se ha implementado ni certificado ningún control mediante este documento.

Referencias para verificar versiones vigentes antes de programar:
- Supabase: https://supabase.com/changelog.md ; https://supabase.com/docs/guides/database/postgres/row-level-security ; https://supabase.com/docs/guides/api/securing-your-api ; https://supabase.com/docs/guides/auth ; https://supabase.com/docs/guides/storage/security/access-control
- OWASP ASVS: https://owasp.org/www-project-application-security-verification-standard/ ; objetivo propuesto nivel 2, con controles adicionales según riesgo.
- OWASP API Security: https://owasp.org/www-project-api-security/ ; Cheat Sheet Series: https://cheatsheetseries.owasp.org/
- PCI SSC: https://www.pcisecuritystandards.org/ ; NIST CSF: https://www.nist.gov/cyberframework
- México: https://www.dof.gob.mx/ ; https://www.sat.gob.mx/ ; revisión jurídica y fiscal específica requerida.

**Fin de la especificación.**

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H02/H09/H14: La clave de idempotencia es única por tenant, comando canónico y clave; el sujeto estable (p. ej. dispositivo para sincronización) se incorpora al scope solo cuando el contrato lo exige. El actor de sesión se audita, pero no crea un namespace nuevo para operaciones económicas. Revalidar autorización antes de devolver resultados; si no está autorizado, no revelar su existencia. Hash canónico de ruta, parámetros y payload inmutable, sin tokens ni metadatos de transporte. Igual clave y hash devuelve resultado previo; hash distinto: 409 IDEMPOTENCY_CONFLICT; en curso: 409 OPERATION_IN_PROGRESS. Persistir efectos y resultado atómicamente. Referencias económicas y PSP únicas independientemente del actor; expiración de caché no habilita repetir efectos. Ante estado externo incierto, conciliar antes de reintentar. Mantener catálogo único permiso–rol–acción–alcance–prueba negativa antes de fase 03; validar revocación, MFA, soporte, privacidad y retención antes de acceso real. No confiar en metadata editable.
