# TAVORA | Master Specification v1.1

**Especificación maestra de producto e ingeniería**\
Mercado inicial: México · Idiomas: es-MX / en-US · Estado: propuesta para aprobación · 5 de diciembre de 2026

## 0. Control normativo

DEBE indica requisito obligatorio; DEBERÍA indica recomendación; PUEDE indica opción. Los identificadores FR, BR, SEC, NFR y AT son estables y deben vincularse a tickets, migraciones y pruebas. Ninguna fase puede declararse terminada con botones ficticios, datos simulados en producción, permisos únicamente visuales o cálculos sin pruebas. Las decisiones pendientes del apartado 24 bloquean únicamente las funcionalidades afectadas. Esta especificación es la línea base de alcance; los contratos detallados y migraciones se versionarán junto al código.

## 1. Visión y alcance

TAVORA centraliza ventas, preparación, inventario, producción, compras, clientes, personal y rentabilidad de negocios gastronómicos. Soporta cafeterías, panaderías, reposterías, bubble tea, heladerías, juguerías, restaurantes, comida rápida, food trucks y franquicias. Un negocio puede combinar perfiles y activar módulos sin duplicar su base de datos. El objetivo es reducir errores de caja, desperdicios, tiempos de servicio y desconocimiento de costos.

No incluye inicialmente contabilidad fiscal certificada, nómina fiscal, adquirencia bancaria propia, marketplace de terceros ni certificación sanitaria. Las integraciones no se anuncian como disponibles hasta superar pruebas reales. El sistema no garantiza rentabilidad ni sustituye asesoría fiscal.

Indicadores de éxito: tiempo de captura de pedido, discrepancia de caja, exactitud de inventario, tiempo de preparación, tasa de pedidos fallidos, retención de empresas y disponibilidad. Medir línea base en pilotos antes de fijar objetivos comerciales.

## 2. Perfiles de operación

| Giro | Configuración destacada |
|---|---|
| Cafetería | Tamaños, leches, extras, estación barista, consumo por receta |
| Panadería | Producción por lotes, rendimiento, venta por pieza o peso, caducidad |
| Repostería | Encargos, anticipos, fecha de entrega, decoración, subrecetas |
| Bubble tea | Tamaño, azúcar, hielo, toppings y combinaciones válidas |
| Heladería | Sabores, porciones, peso, conos, combinaciones |
| Juguería | Recetas por tamaño, rendimiento de fruta y merma |
| Restaurante | Mesas, comandas, cursos, cuentas divididas, reservas |
| Food truck | Venta rápida, operación offline, ubicación operativa y caja móvil |
| Comida rápida | Combos, pantallas de preparación, turnos y entrega |
| Franquicia | Catálogo central, excepciones locales, consolidación y permisos |

Los perfiles son plantillas de configuración, no aplicaciones separadas. Cambiar de perfil no elimina datos históricos. Cada sucursal define zona horaria, horario comercial, estaciones, moneda base de operación, almacenes, impuestos y dispositivos.

## 3. Actores y autorización

Roles iniciales: administrador de plataforma, soporte de plataforma, propietario, administrador de empresa, gerente de sucursal, cajero, mesero, barista/cocinero, almacenista, comprador, contador, supervisor de personal, repartidor, cliente y proveedor. Una persona puede tener varias membresías independientes. No se permite autoasignación de roles privilegiados.

| Acción | Propietario | Gerente | Cajero | Cocina | Almacén | Contador |
|---|---|---|---|---|---|---|
| Configuración empresa | Sí | No | No | No | No | Lectura limitada |
| Venta/cobro | Sí | Sí | Sí | No | No | Lectura |
| Reembolso | Sí | Aprobación | Solicitud | No | No | Lectura |
| Preparación | Sí | Sí | Lectura | Sí | No | No |
| Ajuste de stock | Sí | Aprobación | No | No | Solicitud | Lectura |
| Costos y finanzas | Sí | Configurable | No | No | Limitado | Sí |
| Cierre de caja | Sí | Sí | Propia | No | No | Lectura |
| Gestión de usuarios | Sí | Sucursal limitada | No | No | No | No |

SEC-01: denegación por defecto. Permisos expresados como recurso.acción y alcance empresa/sucursal/propio. Verificar en servidor y base de datos. Los planes comerciales limitan capacidades, no reemplazan permisos. El propietario no puede borrar el último propietario activo. Soporte de plataforma accede a datos de clientes solo mediante autorización temporal, motivo, alcance, MFA y auditoría; nunca mediante acceso indiscriminado desde el navegador.

## 4. Requisitos funcionales por módulo

Cada módulo debe implementar estados vacío, carga, error, éxito, falta de permisos y, cuando corresponda, desconexión. Las operaciones de escritura requieren validación, autorización, trazabilidad y tratamiento de concurrencia. Los criterios siguientes son mínimos verificables.

### FR-01 · Dashboard
Filtros por sucursal, fecha comercial, canal y moneda base; comparación con período anterior; ventas netas, tickets, ticket promedio, costo de venta, utilidad bruta, gastos, merma y alertas. Mostrar fecha de actualización y datos incompletos. Acceso a detalle según permiso. AT-01: totales coinciden con reportes para los mismos filtros; no sumar monedas sin conversión.

### FR-02 · Punto de venta
Búsqueda por nombre/SKU/código, categorías, variantes, modificadores, combos, notas, cantidades, descuentos autorizados, cliente opcional, consumo local/para llevar/entrega, carrito persistente, cobro parcial o total y ticket. Teclado y pantalla táctil. Precios e impuestos se congelan al confirmar. AT-02: doble clic o reintento no duplica venta ni cobro; carrito inválido identifica líneas afectadas.

### FR-03 · Pedidos
Crear, editar borrador, confirmar, enviar a estaciones, consultar, cancelar con motivo, reabrir solo mediante flujo autorizado, imprimir y rastrear eventos. Pedidos programados con hora prometida. AT-03: cancelar un pedido preparado no restaura automáticamente ingredientes consumidos.

### FR-04 · Mesas
Plano por área, capacidad, estados libre/ocupada/reservada/limpieza, asignación de mesero, traslado y unión de cuentas, división por artículos o importes. AT-04: dos dispositivos no pueden asignar simultáneamente una mesa exclusiva; dividir conserva suma e impuestos.

### FR-05 · Reservaciones
Calendario, disponibilidad, número de comensales, contacto, depósito opcional, confirmación, llegada, cancelación y no presentación. Política de tolerancia configurable. AT-05: impedir reservas solapadas de una misma mesa salvo autorización explícita y registrada.

### FR-06 · KDS
Colas por estación, prioridad, tiempo transcurrido, notas y alérgenos declarados; aceptar, iniciar, terminar, entregar y recuperar ticket por error autorizado. Cada modificación posterior al envío genera evento visible. AT-06: pedido con bebida y alimento se divide entre estaciones sin duplicar cobro; pedido completo solo cuando todas las líneas requeridas estén listas.

### FR-07 · Caja
Apertura con fondo, entradas/salidas justificadas, ventas en efectivo, retiros, devoluciones, conteo por denominación y moneda, cierre ciego opcional, diferencia y aprobación. Un turno activo por caja física salvo configuración controlada. AT-07: una venta con tarjeta no incrementa efectivo esperado; cierre bloquea operaciones tardías hasta conciliación.

### FR-08 · Productos
SKU único por empresa, nombre, descripción, imágenes, categoría, precio, unidad, impuesto, disponibilidad, tipo inventariable/preparado/servicio, alérgenos y canal. Importación CSV con previsualización y errores por fila. AT-08: archivar producto no elimina líneas de ventas históricas.

### FR-09 · Categorías
Jerarquía sin ciclos, orden, visibilidad por canal y sucursal. AT-09: impedir eliminar categoría con productos activos sin reasignación.

### FR-10 · Variantes
Combinaciones de tamaño, sabor y presentación; SKU, precio, receta y disponibilidad propios. AT-10: combinación desactivada no puede confirmarse desde POS ni tienda.

### FR-11 · Modificadores
Grupos obligatorios/opcionales, mínimo/máximo, selección múltiple, exclusiones, recargos y ajustes de ingredientes. AT-11: leche alternativa sustituye ingrediente original cuando la regla es reemplazo, no lo suma.

### FR-12 · Recetas
Versiones publicadas, ingredientes, unidad, cantidad, rendimiento, pérdida técnica, instrucciones y costo. Asociar receta a variante. AT-12: actualizar receta no altera consumo ni costo histórico de una venta.

### FR-13 · Subrecetas
Preparaciones base reutilizables, costo y rendimiento propios; modo producción almacenada o elaboración directa. AT-13: detectar ciclos y evitar descontar insumos dos veces cuando se consume una subreceta ya producida.

### FR-14 · Inventario
Existencias por almacén, movimientos inmutables, reservas, disponibilidad, conteos, ajustes y alertas. Política inicial: stock negativo prohibido; excepciones autorizadas con alerta y conciliación. AT-14: dos consumos concurrentes de la última unidad no generan saldo negativo silencioso.

### FR-15 · Almacenes
Almacenes por sucursal, ubicaciones, responsables, stock mínimo/máximo y restricciones de acceso. AT-15: no archivar almacén con stock, reservas o transferencias pendientes.

### FR-16 · Producción
Orden planificada, insumos reservados, consumo real, rendimiento real, lote resultante, costos, responsable y aprobación. AT-16: producir 10 unidades a costo total 200 registra costo unitario 20; venta posterior descuenta producto terminado, no insumos originales.

### FR-17 · Caducidades
Lotes, fechas de recepción/elaboración/vencimiento, cuarentena, alertas y selección FEFO para artículos perecederos. AT-17: lote vencido o en cuarentena no puede asignarse a consumo normal; rastrear ventas afectadas por retiro de lote cuando exista trazabilidad.

### FR-18 · Mermas
Motivo, cantidad, lote, evidencia opcional, responsable y costo; separar pérdida normal, daño, caducidad y devolución no reutilizable. AT-18: registrar merma genera una única salida y costo sin duplicar gasto.

### FR-19 · Proveedores
Datos comerciales, contactos, catálogo, unidades de compra, plazos, condiciones y estado. AT-19: proveedor archivado conserva historial y no admite nuevas órdenes.

### FR-20 · Compras
Solicitud, aprobación, orden, recepción parcial, discrepancias, factura de proveedor, devolución y saldo pendiente. AT-20: recibir parcialmente actualiza solo cantidad recibida; reintento no duplica stock ni obligación.

### FR-21 · Transferencias
Solicitud, autorización, despacho, tránsito, recepción parcial, diferencia y cierre. AT-21: stock en tránsito no está disponible en origen ni destino; recepción conserva lote y costo.

### FR-22 · Finanzas
Ingresos devengados, cobros, gastos, cuentas por pagar/cobrar, conciliación, flujo de efectivo y resultado operativo. Separar propinas, anticipos, impuestos y pasivos. AT-22: anticipo no se reconoce como venta hasta cumplimiento; reembolso revierte según su naturaleza.

### FR-23 · Costos
Costo teórico de receta, costo real registrado, margen por variante/canal, comisiones y simulación de precio. AT-23: cambiar costo de compra actualiza estimaciones futuras, no costo de ventas cerradas.

### FR-24 · Presupuestos
Presupuesto mensual por categoría y sucursal, escenarios y comparación real contra plan. AT-24: cambios conservan versión; desviación usa misma moneda y período.

### FR-25 · CRM
Cliente opcional, contacto, consentimiento, historial, preferencias declaradas y exportación autorizada. AT-25: retirar consentimiento comercial bloquea campañas sin borrar documentos que deban conservarse legalmente.

### FR-26 · Fidelización
Reglas versionadas de acumulación, canje, vencimiento, ajustes y reversión; libro de puntos inmutable. AT-26: reembolso revierte puntos correspondientes; impedir doble canje concurrente.

### FR-27 · Promociones
Cupones, combos, descuentos por horario, canal y segmento; vigencia, límite, prioridad y compatibilidad. AT-27: descuento no supera importe elegible; última redención no puede consumirse dos veces.

### FR-28 · Tarjetas de regalo
Emisión, activación tras pago, saldo, canje parcial, bloqueo y auditoría; código no predecible. AT-28: emisión genera pasivo, no venta de alimentos; canje reduce saldo de forma atómica.

### FR-29 · Empleados
Perfil laboral mínimo, asignaciones, estado y permisos separados del expediente. AT-29: baja revoca sesiones y acceso sin borrar historial operativo.

### FR-30 · Turnos
Horarios, asistencia, pausas, incidencias y aprobación de correcciones. No sustituye nómina fiscal. AT-30: turno que cruza medianoche conserva horas reales y fecha comercial definida.

### FR-31 · Roles y permisos
Roles base, roles personalizados, alcance por sucursal y revocación inmediata. AT-31: llamada directa a API sin permiso devuelve denegación incluso si se manipula interfaz.

### FR-32 · Sucursales
Alta, configuración, catálogo central con excepciones, horarios, cajas y almacenes. AT-32: gerente local no consulta otra sucursal sin membresía autorizada.

### FR-33 · Menú digital
URL/QR público, marca, categorías, precios, disponibilidad, idiomas y alérgenos declarados. AT-33: solo publicar campos públicos; QR de mesa no concede acceso administrativo.

### FR-34 · Pedidos en línea
Carrito, modalidad, dirección cuando proceda, horario, confirmación, pago mediante proveedor y seguimiento con token limitado. AT-34: servidor recalcula precios y disponibilidad; no confía en totales enviados por cliente.

### FR-35 · Delivery
Zonas, tarifas, asignación, despacho, entrega, incidencias y prueba de entrega cuando proceda. AT-35: pedido fuera de zona se rechaza antes de cobrar; repartidor solo ve datos necesarios para su entrega.

### FR-36 · Facturación
Datos fiscales, solicitud, emisión mediante PAC, XML/PDF, consulta, cancelación y sustitución según reglas aplicables. AT-36: timeout del PAC queda pendiente de conciliación, no provoca timbrado duplicado.

### FR-37 · Reportes
Ventas por producto/canal/turno, impuestos, pagos, inventario, compras, mermas, costos, personal y clientes autorizados. Exportar CSV/XLSX; trabajos grandes asíncronos. AT-37: exportación respeta filtros y permisos; neutralizar fórmulas maliciosas en CSV.

### FR-38 · Integraciones
Adaptadores versionados para pagos, PAC, impresión, correo, webhooks y dispositivos; credenciales cifradas y rotación. AT-38: fallo externo no pierde evento; reintentos con límite y cola de revisión.

### FR-39 · Configuración
Marca, idioma, zona horaria, impuestos, moneda, folios, tickets, horarios, políticas y módulos. AT-39: cambios fiscales o de precios aplican prospectivamente y registran versión.

### FR-40 · Auditoría
Eventos de acceso y cambios sensibles, actor, empresa, sucursal, recurso, motivo, fecha, correlación y diferencias redactadas. AT-40: usuario ordinario no puede editar ni eliminar auditoría; no almacenar contraseñas ni datos completos de tarjeta.

### FR-41 · Superadministración SaaS
Empresas, planes, límites, suscripciones, facturas del SaaS, estado de servicio, soporte, métricas agregadas y gestión de incidentes. AT-41: suspensión comercial no borra datos ni bloquea exportación autorizada según política; no interrumpe un cobro ya iniciado.

### FR-42 · Inteligencia asistida
Pronóstico, compras sugeridas, anomalías, análisis y extracción de facturas. Mostrar origen, fecha, incertidumbre y aprobación humana. AT-42: salida del modelo nunca ejecuta cambios financieros o de inventario sin autorización y validación determinista; el POS funciona sin IA.

## 5. Invariantes y estados del dominio

BR-01. Todo registro empresarial pertenece a una empresa; toda referencia entre entidades empresariales debe verificar pertenencia mediante claves compuestas o restricciones equivalentes. Nunca aceptar tenant_id del cliente como prueba de autorización.

BR-02. Estados independientes: pedido (draft, confirmed, in_progress, ready, fulfilled, cancelled), pago (unpaid, partial, paid, partially_refunded, refunded), factura (not_requested, pending, issued, cancellation_pending, cancelled, failed). El estado de pago se deriva de transacciones confirmadas; el de preparación de líneas. Una devolución no cambia automáticamente el estado de preparación.

BR-03. Confirmación congela precio, descuento, impuesto, receta y moneda. Cambios posteriores generan revisión y diferencias explícitas. No editar ni borrar ventas cerradas; emitir reversión o ajuste referenciado. Folios internos únicos por empresa/sucursal/serie; UUID técnico independiente. Los huecos de folio se auditan, no se reutilizan.

BR-04. Reserva de stock al confirmar; consumo al iniciar preparación o entregar producto listo, según tipo. Cancelar antes del consumo libera reserva; después registra desperdicio o recuperación autorizada. La venta offline puede quedar pendiente de validación de stock, nunca fingir aceptación central.

BR-05. El cierre de caja exige resolver pagos pendientes o documentar excepción supervisada. Cada pago externo tiene identificador único de proveedor; una autorización no equivale a captura. Reembolso acumulado no excede importe capturado menos devoluciones previas. Propinas separadas de venta.

BR-06. Los cambios de estado usan comandos específicos, versión esperada y transacción. Estados terminales no se reabren mediante edición genérica. Una transición inválida devuelve conflicto y estado vigente.

| Entidad | Transiciones principales |
|---|---|
| Pedido | borrador → confirmado → preparación → listo → entregado; cancelación autorizada antes de entrega |
| Pago externo | iniciado → pendiente → autorizado → capturado; fallido/expirado; devolución parcial/total posterior |
| Compra | borrador → aprobada → enviada → recepción parcial → recibida → cerrada |
| Producción | planificada → reservada → en proceso → terminada → aprobada |
| Transferencia | solicitada → aprobada → despachada → recepción parcial → recibida |
| Caja | abierta → cierre pendiente → cerrada; ajustes posteriores referenciados |
| Suscripción | prueba → activa → vencida → gracia → suspendida → cancelada; reactivación según política |

## 6. Flujos críticos

### 6.1 Venta presencial
1. Identificar operador, sucursal, caja y turno. Cargar catálogo vigente.
2. Validar variantes, modificadores, promociones, stock y restricciones de canal.
3. Confirmar pedido con clave idempotente; reservar stock; emitir evento a KDS mediante outbox.
4. Registrar cobro efectivo o iniciar intención de pago externo. Confirmar solo con evidencia válida.
5. Preparar, consumir insumos, entregar y reconocer venta según cumplimiento. Emitir ticket y permitir factura.
6. Conciliar pago, movimientos de inventario y registro financiero. Un fallo de impresión no revierte venta.

### 6.2 Devolución
Seleccionar venta y líneas; calcular máximo reembolsable e impuestos originales; exigir motivo y aprobación según umbral; iniciar devolución; esperar confirmación externa; registrar contrapartida financiera y puntos. Inspeccionar producto antes de devolver a stock. Si proveedor queda incierto, consultar estado antes de reintentar.

### 6.3 Compra y producción
Orden aprobada → recepción física por lote → registro de costo y obligación → reserva de insumos → consumo real → lote terminado → aprobación de rendimiento → venta de producto terminado. Diferencias de factura generan ajuste trazable. No duplicar costo al pasar de materia prima a producto terminado.

### 6.4 Encargos y pedidos programados
Cotización con vigencia → confirmación y anticipo → reserva de capacidad/insumos → preparación → entrega y liquidación. Anticipo se mantiene como pasivo hasta cumplimiento. Cancelación aplica política informada y registra devolución o importe retenido autorizado.

## 7. Motor financiero y unidades

Usar decimal exacto en servidor y PostgreSQL (numeric); nunca float binario para dinero. Importes de pago en unidades menores enteras cuando el proveedor lo requiera. Cantidades numeric(20,6), costos unitarios numeric(20,8), importes internos numeric(20,6); redondear según moneda y reglas fiscales en puntos definidos. Guardar moneda ISO 4217, tipo de cambio, origen y momento. Distribuir residuos de redondeo por mayor resto con desempate estable por ID.

BR-F01. Importe bruto de línea = cantidad × (precio variante + modificadores). Descuento de línea y parte proporcional del descuento global no exceden bruto. Base neta = bruto − descuentos. Si precio incluye impuesto simple de tasa t, base sin impuesto = importe neto / (1+t); impuesto = importe neto − base. Si excluye impuesto, impuesto = base × t. Múltiples impuestos, retenciones y bases especiales requieren reglas fiscales versionadas, no suma indiscriminada de tasas.

BR-F02. Total a pagar = bases + impuestos trasladados − retenciones + cargos aplicables + propina. Saldo = total − pagos capturados aplicados + reembolsos aplicados, considerando notas de crédito y ajustes para no duplicar reversión. Cambio en efectivo no es ingreso. Pagos mixtos conservan moneda original y equivalente base; diferencias cambiarias se registran separadamente.

BR-F03. Venta neta = ingresos reconocidos sin impuestos ni propinas − descuentos y devoluciones reconocidos (sin restar dos veces descuentos ya incluidos). Costo de venta = costo histórico de unidades consumidas/vendidas atribuibles. Utilidad bruta = venta neta − costo de venta. Margen bruto = utilidad bruta / venta neta × 100; si denominador ≤ 0, mostrar N/A. Ticket promedio = venta neta / tickets cumplidos elegibles; documentar tratamiento de devoluciones.

BR-F04. Costo receta = suma de cantidades base × costo unitario + empaques y costos directos asignables. Costo por porción = costo total del lote / rendimiento vendible. No dividir si rendimiento cero; bloquear cierre. Pérdida técnica se incorpora una sola vez. Costo promedio ponderado = (stock previo × costo previo + entrada × costo entrada)/(stock previo + entrada); devoluciones y ajustes usan política contable explícita. FEFO decide lote físico; no confundir con método de valoración.

BR-F05. Margen de contribución = venta neta − costos variables (incluidas comisiones). Utilidad operativa = utilidad bruta − gastos operativos no incluidos en costo de venta. Punto de equilibrio en unidades = costos fijos / contribución unitaria positiva; para mezcla de productos usar contribución ponderada. Precio sugerido sin impuesto = costo variable unitario / (1 − margen objetivo − comisión proporcional), válido si denominador positivo y comisión calculada sobre esa base; otros cargos requieren fórmula ajustada.

BR-F06. Efectivo esperado por moneda = fondo inicial + cobros efectivo + entradas − cambio entregado − devoluciones efectivo − salidas. Si cobros se registran netos de cambio, no restarlo nuevamente. Diferencia = conteo real − esperado. Conciliación bancaria separa fecha de captura y liquidación, comisiones y contracargos.

BR-F07. Stock físico = entradas − salidas; disponible = físico − reservado − cuarentena no disponible. Transferencia usa ubicación virtual de tránsito. Unidad base por artículo: g, ml, pieza u otra dimensión definida; conversiones solo entre dimensiones compatibles. Densidad y rendimiento específicos permiten masa/volumen cuando se configuran; distinguir oz de masa y fl oz de volumen.

Ejemplos de aceptación: latte de 85 MXN sin impuesto incluido, costo 25.50, utilidad bruta 59.50, margen 70%. Caja con fondo 500, cobros netos 900, retiro 100 y devolución 50: esperado 1250; conteo 1240: diferencia −10. Compra de 2 kg a 200 MXN: costo por g 0.10; consumo 18 g: 1.80. Existencia 1000 g a 0.10 más 1000 g a 0.14: promedio 0.12.

## 8. Arquitectura de aplicación

Monolito modular inicial: Next.js + React + TypeScript estricto, Tailwind y componentes accesibles; PostgreSQL y Supabase como backend propuesto; TanStack Query para estado remoto, Zustand para estado local, Zod para contratos, IndexedDB para cola offline. PWA para POS y KDS. Separar UI, casos de uso, dominio, persistencia e integraciones. No introducir microservicios hasta justificar aislamiento o escala.

Estructura propuesta:

```text
apps/web/                 rutas, layouts y composición
apps/worker/              outbox, reportes, conciliación
packages/domain/          entidades, reglas, dinero, unidades
packages/contracts/       esquemas y DTO versionados
packages/database/        acceso tipado, migraciones y políticas
packages/ui/              componentes y tokens
packages/integrations/    pagos, PAC, impresión, correo
packages/offline/         cola, sincronización, conflictos
supabase/migrations/      SQL reproducible
 tests/                   unit, integration, e2e, security
```

El navegador no recibe claves privilegiadas. Lecturas permitidas pueden usar RLS; escrituras críticas pasan por comandos de servidor y transacciones SQL/RPC con permisos explícitos. Realtime notifica cambios, no sustituye persistencia; al reconectar recuperar cambios por cursor y reconciliar. Outbox transaccional garantiza que evento y cambio de dominio se confirmen juntos. Consumidores deduplican por event_id; entrega al menos una vez, no prometer exactamente una vez.

## 9. Modelo lógico de datos

Convención: UUID PK, tenant_id obligatorio en entidades empresariales, branch_id cuando corresponda, created_at/updated_at UTC, created_by, version para concurrencia. Historial financiero y de stock inmutable; catálogos archivables. FK compuestas tenant_id/id, índices por tenant y filtros frecuentes; unicidad de claves externas dentro de su ámbito. Los datos globales de plataforma tienen políticas separadas.

| Dominio | Entidades y campos esenciales |
|---|---|
| Identidad | profiles(user_id, locale); tenants(name,status,base_currency); branches(tenant_id,timezone,settings); memberships(user_id,tenant_id,status); branch_memberships; roles; permissions; role_permissions; membership_roles |
| Catálogo | categories(parent_id); products(sku,type,status); variants(product_id,sku,price); price_lists; branch_prices; modifier_groups(min,max); modifier_options(price_delta); product_modifier_groups; allergens; product_allergens |
| Recetas | ingredients(base_unit,valuation_method); units(dimension,factor); recipes(product_variant_id); recipe_versions(yield,status); recipe_lines(component_id,qty,unit); modifier_recipe_adjustments |
| Pedidos | orders(channel,status,customer_id,currency,fx_rate,business_date); order_lines(variant_id,qty,price_snapshot,recipe_version_id); order_line_modifiers; order_discounts; order_taxes; order_events; fulfillment_lines; stations; kitchen_tickets |
| Pagos | payment_intents(order_id,provider,status); payments(amount,currency,provider_ref); payment_allocations; refunds(payment_id,amount,status); refund_lines; cash_registers; cash_sessions; cash_movements; cash_counts |
| Servicio | dining_areas; dining_tables; table_sessions; reservations(start_at,end_at,status); delivery_zones; deliveries; delivery_events |
| Inventario | warehouses; stock_items; lots(expiry,status); stock_balances(qty,reserved,version); stock_movements(qty_delta,unit_cost,source_type,source_id); stock_reservations; inventory_counts; inventory_count_lines; waste_records |
| Producción | production_orders; production_inputs; production_outputs; production_lots; quality_checks |
| Compras | suppliers; supplier_items; purchase_orders; purchase_order_lines; goods_receipts; receipt_lines; supplier_invoices; supplier_payments; transfers; transfer_lines; transfer_receipts |
| Finanzas | accounts; journal_entries; journal_lines(debit,credit,currency); expenses; receivables; payables; settlements; exchange_rates; budgets; budget_lines |
| Clientes | customers; consents; customer_addresses; loyalty_programs; loyalty_accounts; loyalty_entries; promotions; coupons; coupon_redemptions; gift_cards; gift_card_entries |
| Personal | employees; employee_assignments; shifts; attendance_events; attendance_adjustments |
| Fiscal | tax_rules; tax_rule_versions; fiscal_profiles; invoices; invoice_lines; invoice_events; fiscal_documents |
| SaaS | plans; plan_entitlements; subscriptions; subscription_events; usage_counters; support_grants |
| Infraestructura | devices; idempotency_keys; outbox_events; inbox_events; webhook_deliveries; sync_operations; audit_events; export_jobs; notifications |

Restricciones: qty positiva en líneas; movimientos con delta distinto de cero; débito/crédito no negativos y excluyentes por línea; asiento balanceado en moneda base antes de publicar; stock reservado no negativo; fechas de vigencia ordenadas; exclusión de reservas solapadas; referencia externa única por proveedor y cuenta; una sesión activa por caja. Usar locks de filas en saldos, canjes y pagos, orden consistente de bloqueo y reintento limitado de serialización. Proyecciones de saldos se reconstruyen desde libros de movimientos y se concilian periódicamente.

## 10. API y eventos

API /api/v1, JSON UTF-8, autenticación por sesión segura o token de integración limitado. Validar payload y respuesta con contratos compartidos; paginación por cursor estable; filtros permitidos explícitos; errores estructurados {code,message,fieldErrors,requestId}. 400 sintaxis, 401 no autenticado, 403 no autorizado, 404 recurso no visible, 409 conflicto, 422 regla de negocio, 429 límite, 503 dependencia temporal. No filtrar existencia de recursos de otra empresa.

| Método y ruta | Comando |
|---|---|
| POST /orders | Crear borrador |
| PATCH /orders/{id} | Editar borrador con versión |
| POST /orders/{id}/confirm | Confirmar y reservar |
| POST /orders/{id}/cancel | Cancelar con motivo |
| POST /orders/{id}/payments | Iniciar/registrar pago |
| POST /payments/{id}/refunds | Solicitar devolución |
| POST /fulfillment-lines/{id}/transition | Cambiar preparación |
| POST /cash-sessions | Abrir caja |
| POST /cash-sessions/{id}/close | Cerrar con conteo |
| POST /purchase-orders/{id}/receipts | Recibir compra |
| POST /production-orders/{id}/complete | Finalizar lote |
| POST /inventory/adjustments | Ajustar stock |
| POST /transfers/{id}/dispatch | Despachar transferencia |
| POST /transfers/{id}/receive | Recibir transferencia |
| POST /orders/{id}/invoices | Solicitar CFDI |
| POST /sync/batch | Sincronizar operaciones |
| GET /sync/changes | Recuperar cambios |
| POST /exports | Crear exportación |
| POST /webhooks/{provider} | Recibir evento firmado |

Ejemplo de confirmación: encabezado Idempotency-Key UUID; cuerpo {expectedVersion:3}; respuesta {orderId,status:"confirmed",version:4,requestId}. La clave se asocia a actor/empresa/comando y hash de payload; mismo contenido devuelve resultado previo, contenido diferente devuelve 409. Retención superior al máximo período offline permitido. Nunca reutilizar clave para una operación nueva.

Eventos versionados: order.confirmed, order.cancelled, fulfillment.started, fulfillment.ready, order.fulfilled, payment.captured, refund.completed, stock.moved, production.completed, purchase.received, cash.closed, invoice.issued, subscription.changed. Sobre común: eventId, type, schemaVersion, tenantId, branchId, aggregateId, aggregateVersion, occurredAt, correlationId, payload. No incluir secretos ni datos de tarjeta.

## 11. Offline y sincronización

Cache local por usuario/empresa/sucursal/dispositivo, con expiración y limpieza al cerrar sesión; limitar datos personales. Cola durable con operationId, actor, deviceId, baseVersion, payload, createdAt, status y dependencias. Estados pending, sending, acknowledged, conflict, rejected. Reintento exponencial con jitter y límite; mostrar operaciones pendientes y errores. Sincronizar en orden de dependencias; no depender exclusivamente de Background Sync.

Offline permitido: consultar catálogo cacheado, capturar pedido y efectivo provisional dentro de turno autorizado, imprimir ticket provisional si hardware lo permite. Offline prohibido inicialmente: tarjetas sin autorización de proveedor, emisión CFDI, cambios de roles, transferencias, ajustes financieros y canjes de saldo global. KDS entre dispositivos sin internet requiere red local y servicio local específico; no prometerlo con PWA sola.

Conflictos: catálogo y precios vigentes del servidor; conservar snapshot local para revisión, no cambiar silenciosamente importe cobrado. Stock insuficiente se escala a gerente; duplicado se deduplica; turno cerrado requiere conciliación; usuario revocado no obtiene nuevas autorizaciones. No descartar operaciones rechazadas. Política inicial propuesta: autorización offline hasta 8 horas, límite monetario configurable y revisión al reconectar. No almacenar PAN/CVV ni tokens privilegiados en IndexedDB.

## 12. Seguridad y privacidad

SEC-02. RLS habilitada en todas las tablas expuestas con políticas por operación y alcance; probar SELECT/INSERT/UPDATE/DELETE, vistas, funciones y almacenamiento. SECURITY DEFINER solo cuando indispensable, search_path fijo y EXECUTE restringido. Service role exclusivamente en backend aislado; no usarlo para saltar autorización de usuarios.

SEC-03. MFA obligatorio para administradores de plataforma y recomendado/activable para propietarios; sesiones revocables, cookies Secure/HttpOnly/SameSite cuando proceda, protección CSRF para mutaciones por cookie, rotación de credenciales, rate limiting y prevención de enumeración. PIN de caja solo como desbloqueo local limitado, no reemplaza identidad fuerte.

SEC-04. CSP, escape de contenido, consultas parametrizadas, validación de archivos por tipo/tamaño, URLs firmadas de corta duración, almacenamiento privado por empresa, escaneo de dependencias y secretos. Webhooks con firma, tolerancia temporal, deduplicación y verificación de cuenta. Evitar SSRF en integraciones y exportaciones.

SEC-05. Datos de tarjeta manejados por proveedor certificado mediante componentes/tokenización; no almacenar PAN completo ni CVV. Determinar alcance PCI con proveedor. Cifrado TLS, cifrado de almacenamiento y gestión de secretos por ambiente. Logs redactados y auditoría append-only con acceso restringido.

SEC-06. Aviso de privacidad, consentimiento comercial separado, minimización, solicitudes de acceso/rectificación/cancelación/oposición conforme a normativa aplicable, retención configurable y borrado/anónimo sujeto a obligaciones fiscales y legales. Revisar legislación mexicana vigente antes de producción. Exportación y eliminación de empresa requieren autorización reforzada, período de recuperación y trazabilidad.

SEC-07. Amenazas prioritarias: fuga entre empresas, fraude de caja, manipulación de precios, doble cobro, reembolso indebido, abuso de soporte, robo de dispositivo, webhook falso, stock inconsistente y dependencia comprometida. Pruebas negativas obligatorias; ninguna vulnerabilidad crítica o alta sin mitigación aprobada antes de lanzamiento.

## 13. UX y accesibilidad

Identidad provisional: fondo marfil #F7F6F2, texto #202923, verde profundo #23483B, acento terracota #B66A45; validar contraste WCAG 2.2 AA antes de aprobar. Tipografía sans legible, jerarquía sobria, evitar decoración innecesaria. Tokens semánticos para estados, no depender solo de color. Navegación lateral en administración, POS táctil con carrito persistente, KDS por columnas y menú público móvil.

Pantallas mínimas: login, recuperación, alta de empresa, selector de sucursal, dashboard, catálogo, POS, cobro, ticket, caja, pedidos, KDS, mesas, reservas, inventario, recetas, producción, compras, finanzas, clientes, personal, reportes, configuración y administración SaaS. Cada pantalla debe incluir permisos, acciones reales, validación, estados de carga/error/vacío y confirmación de acciones irreversibles. Objetivos táctiles POS de 44 px o mayores, navegación teclado, foco visible, lectores de pantalla, formatos locales y traducciones sin textos hardcodeados. Evitar mostrar costos al cajero sin permiso.

## 14. Integraciones y hardware

Adaptadores para pagos, PAC, impresión ESC/POS, correo, escáner, báscula y terminal. El navegador puede imprimir mediante diálogo; impresión silenciosa, cajón y báscula pueden requerir agente local autenticado, drivers o SDK. Certificar modelos específicos antes de anunciar compatibilidad. El agente local solo acepta comandos autorizados, valida origen, registra estado y permite reimpresión marcada como copia.

Pagos: tokenización, captura, devolución, conciliación, contracargo, webhooks y consulta de estado. CFDI: integración con PAC autorizado, CFDI 4.0 como objetivo inicial sujeto a validación vigente, datos fiscales y catálogos oficiales, XML/PDF, UUID fiscal, cancelación/sustitución y factura global cuando aplique. No fijar IVA fronterizo automáticamente por ubicación: elegibilidad y tratamiento deben configurarse con asesor fiscal. Probar sandbox y certificación real; secretos fuera del repositorio.

## 15. SaaS y comercialización

Planes preliminares Starter, Professional, Business y Enterprise. Entitlements por módulo, sucursales, dispositivos y uso; límites verificados en servidor. No borrar datos al bajar plan; impedir nuevas altas excedentes y permitir exportación según política. Suscripción del software separada de pagos de consumidores. Facturación del SaaS, períodos de prueba, renovación, gracia, cancelación, reactivación y conciliación. Precios no aprobados: 349/699/1299 MXN mensuales y Enterprise por cotización. Validar costos de infraestructura, soporte, impuestos y mercado antes de publicar.

## 16. Requisitos no funcionales

NFR-01. Objetivos iniciales sujetos a prueba: p95 lecturas API ≤ 500 ms y comandos internos ≤ 1000 ms bajo carga de referencia, excluyendo proveedores externos; actualización KDS p95 ≤ 2 s con conexión estable. Medir desde cliente y servidor.

NFR-02. Carga de referencia propuesta: 100 empresas, 3 sucursales por empresa, 5 dispositivos activos por sucursal en pico y 20 pedidos/minuto por sucursal en prueba de estrés; ajustar capacidad con piloto. Probar picos, aislamiento de vecinos ruidosos y degradación controlada. No afirmar capacidad hasta medir.

NFR-03. SLO mensual inicial 99.9% para API crítica; RPO objetivo 15 min y RTO 4 h, sujetos a plan de base de datos y restauración comprobada. Backups cifrados, recuperación a punto en tiempo si disponible, simulacro trimestral. Operación offline no sustituye respaldo.

NFR-04. Observabilidad: requestId, métricas de latencia/error, colas, pagos pendientes, stock inconsistente, sincronización, alertas y runbooks. No registrar PII innecesaria. Reportes grandes asíncronos y paginación; índices verificados con planes de ejecución.

## 17. Pruebas y aceptación transversal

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

Unitarias: dinero, unidades, impuestos, promociones, transiciones, permisos. Integración: PostgreSQL real, RLS, transacciones, locks, outbox, migraciones. E2E: Playwright para roles y flujos críticos, modo offline, dispositivos y accesibilidad. Contratos: mocks solo en pruebas, sandbox de proveedores y pruebas de webhook. Seguridad: SAST, dependencias, DAST autorizado, aislamiento multiempresa. Rendimiento: carga, estrés y recuperación. Cada FR tiene al menos su AT asociado y pruebas de errores; cobertura de ramas críticas obligatoria, objetivo inicial 90% para motor financiero y reglas de dominio.

## 18. Despliegue y operación

Ambientes local, desarrollo, staging y producción con bases y secretos independientes. GitHub Actions: lint, typecheck, unitarias, integración, build, E2E, escaneo y aprobación de producción. Migraciones SQL versionadas, estrategia expand/contract, backup previo a cambios destructivos y rollback de aplicación compatible con esquema. Nunca ejecutar migraciones destructivas automáticas sin revisión. Vercel o servidor propio para web; worker durable separado para trabajos largos; proveedor definitivo pendiente.

Runbooks mínimos: caída de API, pagos inciertos, atraso KDS, fallo PAC, stock negativo, pérdida de dispositivo, incidente de seguridad, restauración, reversión de release. Definir responsables, escalamiento, comunicación y postmortem. Feature flags por empresa para piloto y despliegue gradual; no usarlas como sustituto de permisos.

## 19. Roadmap y dependencias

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

Aunque offline y seguridad tienen fases de certificación, sus contratos, idempotencia, permisos y auditoría deben diseñarse desde fase 01. MVP comercial: fases 00–07, 09–13 y reportes básicos, con offline mínimo y seguridad aprobados; no vender funciones no terminadas. Mesas necesarias para piloto de restaurante; producción necesaria para piloto de panadería.

## 20. Definition of Done

Cada entrega incluye código funcional, migración reversible o estrategia documentada, validación servidor, permisos, auditoría cuando aplique, UI completa, pruebas positivas/negativas, documentación y revisión. No dejar TODO crítico, botones sin handler, datos hardcodeados de negocio, errores silenciosos ni secretos. CI verde no sustituye aceptación funcional. Evidencia: commit, migración, reporte de pruebas, capturas cuando útiles, lista de riesgos y criterios FR/AT satisfechos.

## 21. Instrucciones para agentes de programación

Leer esta especificación y ADR vigentes antes de editar. Implementar una fase por vez, inspeccionar repositorio existente y no reescribir módulos estables sin justificación. Presentar plan, archivos afectados, dependencias, migraciones y pruebas. Mantener TypeScript estricto, no usar any para ocultar errores, no desactivar RLS ni validaciones para hacer pasar pruebas. No inventar API de proveedores; consultar documentación oficial al integrar. No ejecutar cambios en producción sin aprobación. Si requisito ambiguo afecta dinero, seguridad o integridad, detener ese cambio y solicitar decisión. Al finalizar informar qué funciona, qué se probó, qué no se probó y bloqueadores.

## 22. Matriz de trazabilidad

FR-01 a FR-42 se vinculan uno a uno con AT-01 a AT-42 definidos en sección 4. Los AT-X de sección 17 cubren invariantes transversales. Cada ticket debe declarar FR/BR/SEC/NFR aplicables, alcance, prueba y evidencia. El registro de requisitos tendrá estado proposed, approved, implementing, verified o deferred; deferred requiere motivo, responsable y fecha de revisión. No marcar verified por existencia de interfaz.

## 23. Glosario

Tenant: empresa aislada. Sucursal: unidad operativa. POS: punto de venta. KDS: pantalla de preparación. PAC: proveedor autorizado de certificación fiscal. CFDI: comprobante fiscal digital. RLS: seguridad a nivel de fila. FEFO: primero en vencer, primero en salir. Outbox: eventos persistidos en la misma transacción del dominio. Idempotencia: repetir una operación no genera efectos adicionales. Fecha comercial: día operativo de la sucursal, independiente de UTC. SKU: identificador comercial de artículo. RPO/RTO: objetivos de pérdida de datos y recuperación.

## 24. Decisiones pendientes y criterios de lanzamiento

| Decisión | Propuesta | Validación requerida |
|---|---|---|
| Marca | TAVORA | Búsqueda de marca y dominio |
| Backend | Supabase/PostgreSQL | Costos, residencia, backups y carga |
| Hosting | Vercel o propio | Presupuesto, worker, SLA |
| Pagos | Adaptador agnóstico | Seleccionar proveedor y certificar |
| PAC | Adaptador agnóstico | Contrato, normativa y pruebas fiscales |
| Valoración | Promedio ponderado, FEFO físico | Contador y reglas de inventario |
| Offline | 8 h y efectivo limitado | Riesgo, hardware y piloto |
| Retención | Por clase de dato | Revisión legal y fiscal |
| Planes | Precios preliminares | Investigación comercial |
| Hardware | Matriz de modelos | Pruebas físicas |
| SLO/capacidad | Objetivos sección 16 | Benchmark y restauración |

Go/no-go: flujos de venta, caja, preparación e inventario aceptados por negocios piloto; conciliación sin diferencias inexplicadas; aislamiento probado; cero defectos críticos abiertos; recuperación ensayada; soporte y privacidad preparados; integraciones fiscales y bancarias verificadas cuando se ofrezcan. Las definiciones físicas de cada tabla, contratos OpenAPI completos, diseños de pantalla y certificaciones de proveedores se desarrollarán como anexos versionados antes de implementar sus módulos; esta versión no constituye evidencia de software ya construido.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H01–H15: conservar FR01–42 y fases 00–25. Los cortes mínimos transaccionales preceden a toda operación que los necesite. MVP comercial exige reportes, offline, seguridad, piloto y autorización de producción certificados; no equivale al cierre de fase 13. Marca, precios, PSP/PAC, fiscalidad, permisos y políticas de privacidad requieren aprobación y validación antes de activar capacidades afectadas.
