# TAVORA — TESTING SPECIFICATION v1.1

**Estado:** propuesta normativa para aprobación | **Fecha:** 2026-12-05 | **Documento 10/13**

## 00. Autoridad y alcance

Esta especificación define cómo demostrar que TAVORA satisface los requisitos de negocio, seguridad, finanzas, API, UX y operación offline. No certifica una implementación existente. Se aplica a código, migraciones, workers, interfaces, dispositivos e integraciones. Los nueve documentos anteriores son fuentes normativas; si existe contradicción, registrar ADR y bloquear la funcionalidad afectada hasta resolverla. No cambiar reglas de negocio para conseguir pruebas verdes.

Cada requisito debe tener prueba positiva, negativa y, cuando corresponda, concurrencia, autorización, recuperación y efectos contables. Cada caso registra ID, precondiciones, datos, pasos, resultado esperado, efectos prohibidos, nivel, prioridad, ambiente, evidencia y responsable. Los estados son NOT_RUN, PASS, FAIL, BLOCKED, SKIPPED y NOT_APPLICABLE (justificación aprobada). Solo PASS con evidencia cuenta como verificado. Todos los casos de este documento comienzan NOT_RUN.

## 01. Estrategia y herramientas

| Nivel | Herramienta propuesta | Evidencia |
|---|---|---|
| Estático | ESLint, TypeScript estricto | salida y código de retorno |
| Unitario | Vitest, fast-check | JUnit, cobertura, semilla |
| Integración | PostgreSQL real aislado, pgTAP opcional | consultas, restricciones y saldos |
| Contrato | OpenAPI 3.1, validador JSON Schema | solicitudes/respuestas saneadas |
| E2E | Playwright | trazas, capturas, reporte |
| Accesibilidad | axe-core y evaluación humana | hallazgos por pantalla |
| Seguridad | SAST, SCA, escaneo de secretos, DAST autorizado | SARIF y triage |
| Rendimiento | k6 o equivalente | percentiles, tasas, recursos |
| Hardware | equipos físicos certificados | modelo, firmware, navegador, evidencia |
| Recuperación | restauración aislada y simulación de fallos | RPO/RTO medidos |

Fijar versiones y lockfile al implementar. No sustituir PostgreSQL por SQLite para verificar RLS, restricciones, aislamiento o bloqueos. Los mocks son válidos para unitarias y fallos controlados; no certifican proveedores ni hardware. Probar adaptadores con sandbox oficial y contratos versionados. Ninguna prueba activa contra producción sin autorización expresa, alcance y plan de recuperación.

## 02. Ambientes, fixtures y reproducibilidad

Local y CI: base desechable por ejecución, migraciones desde cero, datos sintéticos, reloj inyectable, semillas registradas y limpieza garantizada. Staging: infraestructura equivalente a producción, secretos independientes, proveedores sandbox, volúmenes representativos. Piloto: negocios autorizados y operaciones reales supervisadas; separar datos de prueba de operaciones reales. Prohibido copiar datos personales o secretos de producción a CI.

Fixture F-A: empresa A con sucursales Centro y Playas, cajas A1/A2, almacenes W1/W2; empresa B con nombres y SKU iguales pero UUID diferentes. Crear usuarios de los 15 roles de MS §3, membresías revocadas, usuario multisucursal y usuario multiempresa. Usar identidades distintas para solicitante y aprobador. F-B: café, leche, bebida con sustitución, croissant producido, lote vencido, lote válido y última unidad disponible. F-C: efectivo MXN/USD, tarjeta sandbox, anticipo, propina, descuento, impuesto ilustrativo, devolución y tarjeta regalo. F-D: dispositivo autorizado, dispositivo revocado, snapshot antiguo, cola pendiente y reloj controlado. F-E: proveedor con recepción parcial, transferencia en tránsito, período cerrado y presupuesto versionado. Cada prueba crea sus propios registros; no depende del orden de ejecución.

Usar UTC para instantes y zona IANA de sucursal para fecha comercial; incluir cambio de día, horario de verano cuando aplique y fechas ambiguas. Los importes se representan como decimales exactos; nunca usar tolerancia de punto flotante para dinero. Para pruebas de concurrencia usar conexiones independientes y barrera de inicio; verificar estado persistido después de finalizar todas las transacciones.

## 03. Matriz funcional de los 42 módulos

Los siguientes casos conservan el identificador AT de Master Specification. Ejecutar el flujo principal y el escenario adverso indicado; verificar también permisos, persistencia y ausencia de efectos secundarios. Los casos que dependen de funcionalidades posteriores se mantienen BLOCKED hasta que existan, sin simular su aprobación.

| Caso | Módulo | Resultado normativo | Ejecución adversa adicional |
|---|---|---|---|
| AT-01 | Dashboard | totales coinciden con reportes para los mismos filtros; no sumar monedas sin conversión. | Cambiar filtros y consultar otra sucursal sin permiso |
| AT-02 | Punto de venta | doble clic o reintento no duplica venta ni cobro; carrito inválido identifica líneas afectadas. | Repetir confirmación con clave igual y con payload distinto |
| AT-03 | Pedidos | cancelar un pedido preparado no restaura automáticamente ingredientes consumidos. | Cancelar antes y después de preparar; revisar reserva y merma |
| AT-04 | Mesas | dos dispositivos no pueden asignar simultáneamente una mesa exclusiva; dividir conserva suma e impuestos. | Asignar misma mesa desde dos sesiones; dividir con centavos |
| AT-05 | Reservaciones | impedir reservas solapadas de una misma mesa salvo autorización explícita y registrada. | Crear reservas solapadas y cancelar una |
| AT-06 | KDS | pedido con bebida y alimento se divide entre estaciones sin duplicar cobro; pedido completo solo cuando todas las líneas requeridas estén listas. | Entregar una estación antes de la otra; reenviar evento |
| AT-07 | Caja | una venta con tarjeta no incrementa efectivo esperado; cierre bloquea operaciones tardías hasta conciliación. | Cerrar con pago pendiente y conteo en dos monedas |
| AT-08 | Productos | archivar producto no elimina líneas de ventas históricas. | Importar SKU duplicado y archivar producto vendido |
| AT-09 | Categorías | impedir eliminar categoría con productos activos sin reasignación. | Crear ciclo padre-hijo y archivar categoría ocupada |
| AT-10 | Variantes | combinación desactivada no puede confirmarse desde POS ni tienda. | Confirmar variante desactivada desde carrito antiguo |
| AT-11 | Modificadores | leche alternativa sustituye ingrediente original cuando la regla es reemplazo, no lo suma. | Exceder máximo y elegir opciones excluyentes |
| AT-12 | Recetas | actualizar receta no altera consumo ni costo histórico de una venta. | Publicar receta con rendimiento cero; cambiar versión |
| AT-13 | Subrecetas | detectar ciclos y evitar descontar insumos dos veces cuando se consume una subreceta ya producida. | Crear ciclo indirecto y consumir lote producido |
| AT-14 | Inventario | dos consumos concurrentes de la última unidad no generan saldo negativo silencioso. | Competir por última unidad y reintentar movimiento |
| AT-15 | Almacenes | no archivar almacén con stock, reservas o transferencias pendientes. | Archivar almacén con transferencia abierta |
| AT-16 | Producción | producir 10 unidades a costo total 200 registra costo unitario 20; venta posterior descuenta producto terminado, no insumos originales. | Registrar rendimiento real distinto del previsto |
| AT-17 | Caducidades | lote vencido o en cuarentena no puede asignarse a consumo normal; rastrear ventas afectadas por retiro de lote cuando exista trazabilidad. | Intentar asignar lote vencido o en cuarentena |
| AT-18 | Mermas | registrar merma genera una única salida y costo sin duplicar gasto. | Repetir registro de merma con misma clave |
| AT-19 | Proveedores | proveedor archivado conserva historial y no admite nuevas órdenes. | Crear compra para proveedor archivado |
| AT-20 | Compras | recibir parcialmente actualiza solo cantidad recibida; reintento no duplica stock ni obligación. | Recibir parcialmente dos veces con misma clave |
| AT-21 | Transferencias | stock en tránsito no está disponible en origen ni destino; recepción conserva lote y costo. | Recibir más que cantidad despachada |
| AT-22 | Finanzas | anticipo no se reconoce como venta hasta cumplimiento; reembolso revierte según su naturaleza. | Registrar anticipo y cumplir después; conciliar libro |
| AT-23 | Costos | cambiar costo de compra actualiza estimaciones futuras, no costo de ventas cerradas. | Cambiar precio de compra después de cierre |
| AT-24 | Presupuestos | cambios conservan versión; desviación usa misma moneda y período. | Comparar presupuesto en moneda distinta sin FX |
| AT-25 | CRM | retirar consentimiento comercial bloquea campañas sin borrar documentos que deban conservarse legalmente. | Revocar consentimiento y ejecutar campaña |
| AT-26 | Fidelización | reembolso revierte puntos correspondientes; impedir doble canje concurrente. | Canjear últimos puntos en paralelo |
| AT-27 | Promociones | descuento no supera importe elegible; última redención no puede consumirse dos veces. | Redimir último cupón en paralelo |
| AT-28 | Tarjetas de regalo | emisión genera pasivo, no venta de alimentos; canje reduce saldo de forma atómica. | Canjear saldo simultáneamente y probar código inválido |
| AT-29 | Empleados | baja revoca sesiones y acceso sin borrar historial operativo. | Dar de baja empleado con sesión abierta |
| AT-30 | Turnos | turno que cruza medianoche conserva horas reales y fecha comercial definida. | Cruzar medianoche y corregir asistencia sin permiso |
| AT-31 | Roles y permisos | llamada directa a API sin permiso devuelve denegación incluso si se manipula interfaz. | Invocar API directa con rol revocado |
| AT-32 | Sucursales | gerente local no consulta otra sucursal sin membresía autorizada. | Cambiar identificador de sucursal en solicitud |
| AT-33 | Menú digital | solo publicar campos públicos; QR de mesa no concede acceso administrativo. | Inspeccionar respuesta pública y token QR |
| AT-34 | Pedidos en línea | servidor recalcula precios y disponibilidad; no confía en totales enviados por cliente. | Manipular total del carrito y precio antiguo |
| AT-35 | Delivery | pedido fuera de zona se rechaza antes de cobrar; repartidor solo ve datos necesarios para su entrega. | Cambiar dirección fuera de zona antes de cobro |
| AT-36 | Facturación | timeout del PAC queda pendiente de conciliación, no provoca timbrado duplicado. | Simular timeout después de timbrado |
| AT-37 | Reportes | exportación respeta filtros y permisos; neutralizar fórmulas maliciosas en CSV. | Exportar texto con fórmula y filtros ajenos |
| AT-38 | Integraciones | fallo externo no pierde evento; reintentos con límite y cola de revisión. | Duplicar webhook y agotar reintentos |
| AT-39 | Configuración | cambios fiscales o de precios aplican prospectivamente y registran versión. | Cambiar impuesto con pedido histórico |
| AT-40 | Auditoría | usuario ordinario no puede editar ni eliminar auditoría; no almacenar contraseñas ni datos completos de tarjeta. | Intentar editar auditoría y registrar secreto sintético |
| AT-41 | Superadministración SaaS | suspensión comercial no borra datos ni bloquea exportación autorizada según política; no interrumpe un cobro ya iniciado. | Suspender empresa durante pago iniciado |
| AT-42 | Inteligencia asistida | salida del modelo nunca ejecuta cambios financieros o de inventario sin autorización y validación determinista; el POS funciona sin IA. | Inyectar instrucción en factura y desconectar IA |

## 04. Invariantes transversales

Ejecutar los casos AT-X de MS §17 como regresión integral. Para cada caso verificar registros de dominio, libro de movimientos, auditoría y outbox aplicables, no solo respuesta HTTP.

| ID | Escenario | Resultado esperado |
|---|---|---|
| AT-X01 | Usuario A intenta acceder a ID de empresa B | Denegado sin fuga de datos |
| AT-X02 | 20 reintentos de confirmación con misma clave | Un pedido confirmado, una reserva y un evento lógico |
| AT-X03 | Webhook duplicado y fuera de orden | Sin doble cobro; estado válido reconciliado |
| AT-X04 | Dos cajas venden última unidad | Una reserva aceptada; otra rechazada o excepción auditada |
| AT-X05 | Caída tras captura externa | Conciliación recupera pago sin volver a cobrar |
| AT-X06 | Venta offline y cambio de precio remoto | Conflicto visible; importe histórico no se altera |
| AT-X07 | Devolución parcial repetida | Límite reembolsable respetado y reversión exacta |
| AT-X08 | Cambio de receta posterior | Costo y consumo históricos permanecen |
| AT-X09 | Cierre de caja con MXN y USD | Diferencias separadas por moneda |
| AT-X10 | Restauración de backup | Integridad y objetivos RPO/RTO medidos |
| AT-X11 | Promoción concurrente de un uso | Solo una redención |
| AT-X12 | Cambio de rol durante sesión | Operación posterior denegada |
| AT-X13 | Impresora desconectada | Venta conservada; reimpresión disponible |
| AT-X14 | Pedido con dos estaciones | Estado listo solo al terminar ambas |
| AT-X15 | Lote vencido | Bloqueo de consumo normal |
| AT-X16 | Exportación con texto =SUM(...) | No ejecuta fórmula al abrir |
| AT-X17 | Timeout de PAC | Pendiente y consulta antes de reintento |
| AT-X18 | Redondeo de descuento entre tres líneas | Suma de líneas coincide con total |

## 05. Motor financiero: oráculos y propiedades

La referencia es Financial Engine §12 y Business Rules §6. Implementar un oráculo independiente del código productivo, con decimales exactos y fixtures revisados. No calcular el esperado llamando a la función bajo prueba. Los impuestos siguientes son ilustrativos y no determinan elegibilidad fiscal.

| ID | Entrada / acción | Esperado |
|---|---|---|
| TF-01 | 0.10 + 0.20 MXN | 0.30 exacto |
| TF-02 | Base 100, impuesto 16% | impuesto 16, total 116 |
| TF-03 | Total 116 con impuesto incluido 16% | base 100, impuesto 16 |
| TF-04 | Tres líneas iguales, descuento total 0.01 | una línea recibe centavo según desempate normativo; suma exacta |
| TF-05 | 10 unidades a 20 y 10 a 30 | 20 unidades, valor 500, promedio 25 |
| TF-06 | Consumir 4 unidades del saldo anterior | salida 100, saldo 16 y valor 400 |
| TF-07 | Producción 10 unidades por 200 | costo unitario 20; sin doble consumo al vender |
| TF-08 | Cobro 116 y propina 10 | efectivo 126; propina 10 como pasivo |
| TF-09 | Anticipo 50 sin cumplimiento | pasivo 50, ingreso de venta cero |
| TF-10 | Captura 500, reembolsos 150, pendientes 100 | máximo adicional 250 |
| TF-11 | Fondo 200, efectivo 300, retiro 50, devolución 20 | esperado 430; tarjeta no afecta |
| TF-12 | Conteo real 425 en TF-11 | diferencia -5 |
| TF-13 | USD 10 a FX 18 MXN/USD | equivalente histórico 180 MXN |
| TF-14 | Ventas netas 1000, costo 400, gastos 350 | utilidad bruta 600, operativa 250 |
| TF-15 | Costos fijos 10000, margen contribución 40% | equilibrio 25000 de ventas netas |
| TF-16 | Margen contribución cero o negativo | equilibrio no calculable, no infinito presentado como cifra |
| TF-17 | Ingreso cero | margen N/A, no NaN |
| TF-18 | Asiento débito 100, crédito 99.99 | rechazo atómico |
| TF-19 | Transferencia interna 500 | ingreso consolidado cero |
| TF-20 | Compra a crédito 500 y pago posterior | no duplicar gasto ni obligación |
| TF-21 | Venta cerrada y nueva receta | snapshot y costo anterior intactos |
| TF-22 | Emisión tarjeta regalo 100 | pasivo 100; no ingreso de alimentos |
| TF-23 | Reversión total de asiento válido | efecto neto cero, original intacto |
| TF-24 | Cierre período y ajuste posterior | ajuste en período permitido con referencia histórica |

Propiedades: suma de débitos igual a créditos por asiento en moneda base; descuentos no exceden base elegible; suma de líneas igual al total; saldo reembolsable nunca negativo; conservación de cantidad y valor en transferencias salvo diferencia explícita; mismo comando y clave no cambian el resultado; estados terminales no retroceden por CRUD. Generar al menos 1000 combinaciones por propiedad como objetivo inicial, conservar semilla y contraejemplo mínimo. Incluir máximos de precisión, cantidades fraccionarias, cero, negativos inválidos, conversiones incompatibles y tasas ausentes. Ejecutar además todos los 50 casos originales de Financial Engine, sin reemplazarlos por esta tabla.

## 06. Base de datos, transacciones y migraciones

| ID | Procedimiento | Aceptación |
|---|---|---|
| TD-01 | Migrar base vacía | esquema completo y restricciones activas |
| TD-02 | Migrar versión anterior con fixtures | datos y saldos conservados |
| TD-03 | Insertar FK cruzada A/B | rechazo sin filas huérfanas |
| TD-04 | Insertar duplicado de clave de negocio | restricción efectiva |
| TD-05 | Fallar después de insertar movimiento antes de asiento | rollback integral |
| TD-06 | Fallar antes de persistir outbox | ningún hecho confirmado sin evento requerido |
| TD-07 | Repetir consumo de outbox | un efecto lógico |
| TD-08 | Dos transacciones con versión esperada igual | una gana, otra conflicto |
| TD-09 | Forzar deadlock controlado | reintento acotado, sin duplicación |
| TD-10 | Actualizar o borrar hecho inmutable | rechazo o reversión autorizada |
| TD-11 | Comparar proyección de stock con libro | cantidades coinciden |
| TD-12 | Comparar libro contable con reportes | totales coinciden |
| TD-13 | Ejecutar rollback de aplicación con esquema expandido | compatibilidad documentada |
| TD-14 | Revisar planes de consultas por tenant | índices y latencia adecuados a volumen |
| TD-15 | Interrumpir migración transaccional | rollback o recuperación documentada |

Ejecutar los 25 casos de Database Architecture §11. Inspeccionar restricciones y privilegios reales, no solo archivos SQL. Las pruebas de migraciones destructivas requieren copia aislada y estrategia de recuperación. No usar credenciales privilegiadas para probar denegaciones de usuarios ordinarios.

## 07. Seguridad y aislamiento

Matriz obligatoria por recurso y acción: anónimo, usuario autorizado, mismo tenant sin permiso, otra sucursal, otro tenant, sesión revocada, soporte temporal vencido y rol de plataforma. Probar GET/listado, creación, modificación, eliminación o comando, exportación, archivos y eventos cuando existan. Verificar respuesta, filas visibles y efectos persistidos. La ausencia de botón no constituye autorización.

| ID | Prueba | Resultado |
|---|---|---|
| TS-01 | Cambiar UUID de recurso A por B | denegación sin revelar existencia |
| TS-02 | Alterar tenant en cuerpo o cabecera | no amplía alcance |
| TS-03 | Consultar directamente con rol ordinario | RLS impide fuga |
| TS-04 | Modificar metadatos editables del usuario | no concede privilegios |
| TS-05 | Revocar membresía durante sesión | siguiente operación sensible denegada |
| TS-06 | Consultar vista, RPC, archivo y canal de otra empresa | sin acceso |
| TS-07 | Intentar autoaprobación restringida | denegación auditada |
| TS-08 | Inyectar contenido SQL/HTML en fixture | sin ejecución ni modificación indebida |
| TS-09 | Solicitud mutante desde origen no permitido | rechazo según mecanismo de autenticación |
| TS-10 | Repetir webhook firmado y enviar firma inválida | deduplicación y rechazo respectivamente |
| TS-11 | Superar límites de autenticación | limitación sin fuga de cuentas |
| TS-12 | Inspeccionar bundle, logs y reportes CI | sin secretos ni datos de tarjeta |
| TS-13 | Expirar acceso de soporte | denegación y auditoría |
| TS-14 | Solicitar URL externa no permitida | bloqueo SSRF |
| TS-15 | Instrucción maliciosa en documento para IA | no ejecuta herramientas ni revela datos |
| TS-16 | Usuario ordinario intenta alterar auditoría | rechazo |

Ejecutar los 50 casos de Security Specification §14. Revisar exposición de esquemas, grants, RLS, funciones privilegiadas y vistas; probar con identidades reales de prueba y no con service role. Revisar configuración vigente de la plataforma antes de implementar. DAST únicamente en ambiente autorizado. Bloquear release ante vulnerabilidad crítica o alta sin resolución; excepciones de riesgo inferior requieren propietario, vencimiento y mitigación. No aceptar excepción para fuga multiempresa, fraude financiero o exposición de secretos.

## 08. API, eventos e integraciones

Validar cada operación del catálogo API §04–05 contra OpenAPI integral cuando exista. Generar casos para parámetros ausentes, tipos incorrectos, límites, campos no permitidos, enum inválido, paginación, autenticación, permisos, versión y estados. Verificar status y código de error según contrato; no aceptar un 200 con error oculto. Las respuestas no contienen stack traces ni campos privados. Los importes se serializan según contrato decimal.

| ID | Escenario | Aceptación |
|---|---|---|
| TA-01 | Misma clave y mismo payload 20 veces | mismo resultado lógico |
| TA-02 | Misma clave y payload diferente | conflicto sin nuevo efecto |
| TA-03 | Versión de recurso antigua | conflicto y estado vigente autorizado |
| TA-04 | Cursor manipulado o de otro tenant | rechazo |
| TA-05 | Cuerpo excede límite | 413 sin mutación |
| TA-06 | Límite de solicitudes excedido | 429 y política de reintento |
| TA-07 | Proveedor captura y respuesta se pierde | conciliación antes de nuevo cobro |
| TA-08 | Webhook fuera de orden | no retrocede estado confirmado |
| TA-09 | Worker cae tras enviar evento | reintento deduplicado |
| TA-10 | Proveedor no disponible | estado pendiente o error explícito |
| TA-11 | Evento de tenant B recibido por A | ninguna fuga |
| TA-12 | PAC timbra y responde timeout | consulta y recuperación sin duplicar |

Ejecutar los 45 casos de API Specification §13. Probar sandbox de pagos y PAC con credenciales separadas; documentar versiones, estados y limitaciones. No afirmar certificación fiscal o bancaria por un mock. El OpenAPI integral pendiente bloquea certificación completa de contratos, no el diseño de pruebas.

## 09. Offline, concurrencia y recuperación local

| ID | Escenario | Aceptación |
|---|---|---|
| TO-01 | Desconectar antes de iniciar venta | solo capacidades autorizadas |
| TO-02 | Desconectar después de enviar comando | consultar estado o reintentar misma clave |
| TO-03 | Cerrar navegador tras persistir venta | cola recuperada al reabrir |
| TO-04 | Cortar energía durante escritura local | transacción completa o inexistente, nunca parcial |
| TO-05 | Llenar almacenamiento | bloquear nuevas ventas si no se puede persistir |
| TO-06 | Dos pestañas sincronizan simultáneamente | un efecto central |
| TO-07 | Cambiar precio remoto durante desconexión | conflicto visible; importe original conservado |
| TO-08 | Revocar dispositivo desconectado | bloquear al detectar revocación; conservar evidencia pendiente |
| TO-09 | Expirar autorización de 8 horas propuesta | no aceptar nuevas operaciones locales |
| TO-10 | Retroceder reloj del dispositivo | no extender autorización indebidamente |
| TO-11 | Intentar pago tarjeta o CFDI offline | bloqueo explícito |
| TO-12 | Rechazo central de venta con efectivo recibido | revisión y conciliación, no eliminación |
| TO-13 | Actualizar service worker con cola pendiente | cola intacta y migración compatible |
| TO-14 | Cursor expirado | nuevo snapshot sin perder operaciones pendientes |
| TO-15 | Impresora falla tras venta | venta conservada, reimpresión identificada |
| TO-16 | Dos dispositivos venden última unidad offline | conflicto central visible, sin ajuste silencioso |
| TO-17 | Cerrar sesión con pendientes | proteger cola y advertir según política |
| TO-18 | Red intermitente durante lote | reintentos acotados y resultados por operación |

Ejecutar los 45 casos de Offline Architecture §13. Probar modo avión real, caída de API con red activa, latencia, respuestas perdidas y reinicio del navegador. No confundir almacenamiento persistente del navegador con respaldo garantizado: borrado del perfil, robo o daño físico pueden perder datos no sincronizados. Registrar ese riesgo y probar procedimiento de contingencia. No certificar sincronización LAN entre dispositivos: fuera del alcance base.

## 10. UX, accesibilidad y dispositivos

Ejecutar los 35 casos de UI/UX §15. Matriz mínima propuesta: Chromium, Firefox y WebKit en escritorio; Android Chrome e iOS Safari reales para flujos móviles y PWA compatibles. Probar resoluciones 360x800, 768x1024, 1024x768 y 1440x900, zoom 200%, modo claro/oscuro, español e inglés. Registrar versión y capacidades reales; emulación no sustituye hardware.

| ID | Escenario | Aceptación |
|---|---|---|
| TU-01 | Operar POS con teclado y táctil | flujo completo sin controles inaccesibles |
| TU-02 | Navegar modal por teclado | foco contenido y restaurado |
| TU-03 | Validación de formulario | error asociado al campo y anunciado |
| TU-04 | Estados vacío, carga, error y offline | distinguibles y recuperables |
| TU-05 | Contraste y estados | WCAG 2.2 AA objetivo; no depender solo de color |
| TU-06 | Zoom y pantalla pequeña | sin pérdida de controles esenciales |
| TU-07 | Cambio de moneda e idioma | formato correcto sin alterar valor |
| TU-08 | Doble clic en cobro | interfaz bloquea repetición y servidor deduplica |
| TU-09 | Reintento de impresión | no crea otra venta |
| TU-10 | Navegación con rol limitado | no muestra acciones no autorizadas |
| TU-11 | Lector de pantalla en carrito | cantidades, total y cambios comprensibles |
| TU-12 | Error de red durante edición | conserva borrador permitido y explica estado |

Hardware: validar impresora, lector de códigos, cajón y báscula cuando estén soportados; registrar modelo, conexión, firmware, sistema operativo, controlador y navegador. Probar desconexión, papel agotado, caracteres españoles, importes MXN/USD, reimpresión y recuperación. La apertura del cajón no confirma pago. Una báscula requiere unidades y tara correctas; no certificar metrología por software. Funcionalidades no soportadas deben mostrar alternativa explícita.

## 11. Rendimiento, carga y resiliencia

Objetivos heredados MS §16: p95 lecturas API <=500 ms, comandos internos <=1000 ms, KDS <=2 s con conexión estable; excluir latencia de proveedor de la métrica interna pero medirla separadamente. SLO mensual 99.9%, RPO 15 min, RTO 4 h son objetivos propuestos, no resultados. Medir desde cliente y servidor, reportar p50/p95/p99, tasa de errores, throughput, conexiones, CPU, memoria, locks, lag y colas.

Carga de referencia: 100 empresas, 3 sucursales cada una, 5 dispositivos activos por sucursal (1500 dispositivos); estrés de 20 pedidos/minuto/sucursal equivale a 6000 pedidos/minuto agregados si todas están simultáneamente al pico. No confundir dispositivos activos con solicitudes simultáneas. Propuesta de carga normal: 2 pedidos/minuto/sucursal, validar con piloto. Mezcla inicial: 50% lecturas, 30% pedidos/pagos simulados, 10% inventario, 10% reportes; ajustar con telemetría. Usar datos históricos sintéticos y distribución desigual por tenant.

| ID | Perfil | Criterio |
|---|---|---|
| TP-01 | Baseline, 1 sucursal, 10 min | métricas reproducibles |
| TP-02 | Ramp-up hasta carga normal, 30 min | p95 dentro de objetivos |
| TP-03 | Carga normal sostenida, 60 min | sin crecimiento indefinido de colas |
| TP-04 | Estrés hasta pico propuesto, 15 min | degradación controlada, sin corrupción |
| TP-05 | Pico súbito y retorno a normal | recuperación y cola drenada |
| TP-06 | Tenant ruidoso ejecuta reportes grandes | otros tenants conservan servicio |
| TP-07 | Soak 8 h | sin fuga sostenida de memoria/conexiones |
| TP-08 | Worker detenido y reiniciado | eventos pendientes recuperados |
| TP-09 | Proveedor lento | timeout y aislamiento de recursos |
| TP-10 | Restauración aislada | RPO/RTO medidos y reconciliación |

Umbral propuesto de errores inesperados en carga normal <0.5%; no contar conflictos esperados como fallos de infraestructura, pero reportarlos. Cualquier corrupción o duplicación falla aunque la latencia sea buena. El generador de carga no debe ser el cuello de botella. Registrar configuración, dataset, commit, región y plan de infraestructura. No extrapolar capacidad de staging a producción sin justificar equivalencia.

## 12. CI/CD y puertas de calidad

Pipeline PR: instalación reproducible, lint, typecheck, unitarias, integración PostgreSQL, validación de contratos, build, E2E críticos y escaneo. Pipeline nocturno: regresión completa, propiedades con semillas variadas, navegadores, seguridad autorizada y pruebas offline. Release: migraciones desde versión anterior, sandbox, carga, restauración, hardware aplicable, revisión de riesgos y aprobación humana. No desplegar automáticamente a producción por pasar CI.

Scripts propuestos: `lint`, `typecheck`, `test:unit`, `test:integration`, `test:contract`, `test:e2e`, `test:security`, `test:offline`, `test:performance`, `build`. Detectar gestor de paquetes real; definir scripts en fase 01 y no afirmar que existen ahora. Guardar reportes incluso si falla una etapa. No usar continue-on-error para controles obligatorios. Reintentos de pruebas inestables son diagnóstico, no sustituyen corrección. Cuarentena con ticket, propietario y vencimiento; prueba crítica en cuarentena bloquea release.

Cobertura: objetivo inicial 90% de ramas para motor financiero y reglas de dominio conforme MS; propuesta 80% de ramas para resto de lógica de aplicación. Excluir solo código generado o configuración justificada. Cobertura no sustituye aserciones de invariantes. Exigir casos de error y mutaciones de alto riesgo; revisión de pruebas que solo verifican status o snapshots visuales. No reducir umbrales sin ADR.

## 13. Matriz de salida por fase

| Fase | Entrega | Dependencia / puerta de salida |
|---|---|---|
| 00 | Especificación, marca provisional, decisiones | Aprobación de alcance |
| 01 | Repositorio, CI, diseño base | Build y pruebas reproducibles |
| 02 | Esquema multiempresa y RLS | AT-X01 y migraciones |
| 03 | Auth, roles, sesiones | AT-X12 |
| 04 | Empresas y sucursales | Alta completa y aislamiento |
| 05 | Catálogo y modificadores | FR-08 a 11 |
| 06 | POS y pedidos | FR-02/03, idempotencia |
| 07 | Caja, pagos y devoluciones | FR-07, AT-X03/05/07/09 |
| 08 | Mesas y reservas | FR-04/05 |
| 09 | KDS | FR-06, AT-X14 |
| 10 | Inventario y almacenes | FR-14/15/17, AT-X04 |
| 11 | Recetas, producción, merma | FR-12/13/16/18 |
| 12 | Compras y transferencias | FR-19/20/21 |
| 13 | Finanzas, costos, presupuestos | FR-22/23/24 y conciliación |
| 14 | CRM, fidelización, promociones | FR-25 a 28 |
| 15 | Personal y turnos | FR-29/30 |
| 16 | Menú QR y tienda | FR-33/34 |
| 17 | Delivery | FR-35 |
| 18 | Fiscal e integraciones | FR-36/38, sandbox aprobado |
| 19 | Reportes | FR-01/37 |
| 20 | SaaS y suscripciones | FR-41 |
| 21 | Offline y hardware | AT-X06/13 y pruebas físicas |
| 22 | IA asistida | FR-42, evaluación |
| 23 | Hardening y rendimiento | SEC/NFR verificados |
| 24 | Piloto y aceptación | Flujos reales y conciliación |
| 25 | Producción | Go/no-go aprobado |

Para cada fase ejecutar sus AT, regresión de dependencias, controles de seguridad y pruebas específicas de los anexos. FR-31 se verifica desde fase 03; FR-32 desde fase 04; FR-39 y FR-40 se verifican incrementalmente desde que existan configuración y auditoría. Fase 23 no es la primera vez que se prueba seguridad. Fase 24 exige conciliación de operaciones piloto, aceptación por perfiles de negocio y plan de soporte. Fase 25 exige go/no-go firmado, respaldo comprobado, monitoreo y rollback compatible.

## 14. Defectos, evidencias y trazabilidad

| Severidad | Ejemplo | Política |
|---|---|---|
| S0 crítica | fuga multiempresa, pérdida de ventas, doble cobro | detener release; incidente si está en producción |
| S1 alta | POS bloqueado, cálculo incorrecto, autorización defectuosa | bloquear entrega afectada |
| S2 media | función secundaria degradada con alternativa segura | corregir o excepción aprobada con fecha |
| S3 baja | detalle visual sin impacto operativo | backlog priorizado |

Prioridad comercial y severidad técnica son distintas. Ticket incluye pasos reproducibles, esperado/real, entorno, commit, rol, tenant sintético, requestId, evidencia redactada, impacto, responsable y prueba de regresión. Nunca adjuntar tokens, datos de tarjeta o datos personales innecesarios. Cerrar defecto solo tras reproducir fallo previo, verificar corrección y ejecutar regresión. Un fallo no reproducible queda en investigación con evidencia; no se marca resuelto por ausencia temporal.

Formato de registro sugerido (JSON ilustrativo):

```json
{"caseId":"AT-X02","requirements":["FR-02","BRD-003"],"commit":null,"environment":"ci","status":"NOT_RUN","command":null,"exitCode":null,"evidence":[],"owner":null,"defectId":null}
```

Mantener matriz requisito -> caso -> archivo de prueba -> ejecución -> evidencia -> defecto. Cada ID original de los anexos conserva su identidad; los casos TF/TD/TS/TA/TO/TU/TP amplían cobertura y no reemplazan los originales. Reportar denominador total, PASS, FAIL, BLOCKED, SKIPPED y N/A; no calcular porcentaje excluyendo bloqueados sin indicarlo. Conservar artefactos según política de retención aprobada y acceso restringido.

## 15. Definition of Done y aceptación comercial

- Código funcional, revisión y migraciones verificadas; sin secretos ni datos de negocio hardcodeados.
- Pruebas unitarias, integración y E2E aplicables ejecutadas con evidencia; todos los criterios críticos aprobados.
- Permisos, aislamiento, auditoría, idempotencia y efectos financieros comprobados.
- Contratos API, estados de interfaz, accesibilidad y errores verificados.
- Sin S0/S1 abiertos ni pruebas críticas bloqueadas; excepciones inferiores documentadas.
- Reporte de cobertura, riesgos, limitaciones, rollback y cambios de documentación.
- Aprobación del responsable de producto y responsable técnico; para fiscal y pagos, validación de proveedor y profesional competente cuando corresponda.

Go/no-go: si falta evidencia crítica, resultado NO-GO. Un módulo no disponible puede excluirse del alcance comercial únicamente mediante aprobación, feature flag y comunicación explícita; no ocultar fallos de funciones vendidas. El piloto debe incluir venta, cancelación, devolución, cierre, inventario y conciliación de principio a fin para los perfiles habilitados.

## 16. Decisiones pendientes y referencias

Propuestas por aprobar: herramientas exactas y versiones, umbral de cobertura general, duración de pruebas de carga, mezcla de tráfico, matriz de hardware, responsables y retención de evidencias. Dependencias pendientes: OpenAPI integral, migraciones SQL ejecutables, políticas RLS implementadas, credenciales sandbox, infraestructura CI/staging, dispositivos físicos, reglas fiscales verificadas y plan de recuperación contratado. No se ha ejecutado ninguna prueba de software en esta entrega.

Referencias internas: Master Specification §3–5, §16–22; Master Prompt §10–13; Database Architecture §11; Business Rules §14; Security Specification §14–15; Financial Engine §12–13; API Specification §12–14; UI/UX Design System §15; Offline Architecture §13–14. Referencias externas a verificar al implementar: https://vitest.dev/ ; https://playwright.dev/ ; https://fast-check.dev/ ; https://grafana.com/docs/k6/ ; https://owasp.org/www-project-application-security-verification-standard/ ; https://www.w3.org/TR/WCAG22/ ; https://spec.openapis.org/oas/v3.1.0 . No se afirma certificación ni revisión vigente de estas referencias.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H02/H03/H06/H12: añadir pruebas obligatorias: misma clave económica con actor distinto autorizado no duplica efecto; actor no autorizado no recibe resultado; hash distinto genera conflicto; expiración no reabre cobro; pérdida de ACK offline no duplica venta; grant/snapshot inválidos bloquean operación y conservan evidencia; cortes verticales mantienen un solo libro. Registrar commit, ambiente, resultado y evidencia. Ninguna prueba se considera ejecutada por esta revisión.
