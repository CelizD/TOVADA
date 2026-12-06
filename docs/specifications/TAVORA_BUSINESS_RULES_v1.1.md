# TAVORA | Business Rules v1.1

Contrato funcional normativo · 5 de diciembre de 2026 · Propuesta para aprobación

## 0. Autoridad y aplicación
Complementa Master Specification v1.0 (MS), Database Architecture v1.0 (DB) y Master Prompt v1.0. Conserva BR-01–06 y BR-F01–07 de MS; los identificadores BRD siguientes son extensiones, no sustituciones. DEBE es obligatorio. Los parámetros propuestos requieren aprobación antes de producción. Si existe contradicción, detener el módulo afectado, registrar decisión y actualizar documentos y pruebas; no resolver silenciosamente en código.

Cada regla de las tablas contiene condición, efecto obligatorio y prueba de aceptación (la última columna). Todas las escrituras requieren actor autorizado, tenant, alcance de sucursal cuando corresponda, validación de servidor, transacción para efectos internos, auditoría e idempotencia para comandos repetibles. Los rechazos no deben producir efectos parciales. Los efectos externos se gestionan por intención persistida y conciliación, no mediante una supuesta transacción distribuida.

## 1. Invariantes transversales

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-001 | Toda referencia pertenece al mismo tenant; una sucursal solo opera recursos autorizados. El tenant recibido no demuestra autorización. | Una FK o comando cruzado entre empresas falla sin revelar datos. |
| BRD-002 | Permisos por recurso, acción y alcance; denegar por defecto. Validar membresía vigente y capacidad del plan por separado. | Cajero no puede publicar recetas aunque el plan las incluya. |
| BRD-003 | Comandos con UUID idempotente, hash de contenido y versión esperada; misma clave y hash devuelve resultado previo, otro hash produce conflicto. | Dos solicitudes concurrentes producen un único efecto. |
| BRD-004 | Instantes UTC; fecha comercial congelada al confirmar según zona IANA y corte local. Registrar instante real y fecha contable de ajustes. | Venta antes del corte pertenece al día comercial correcto. |
| BRD-005 | Dinero decimal exacto; moneda y FX histórico obligatorios; cantidades en unidad base. No usar float ni sumar monedas sin conversión. | 0.10 + 0.20 = 0.30 exactos. |
| BRD-006 | Hechos publicados inmutables; corregir por reversión o revisión referenciada. Catálogos se archivan sin destruir historia. | Archivar variante no altera ticket previo. |
| BRD-007 | Estados terminales no se reabren por CRUD. Transición inválida devuelve conflicto y estado vigente. | Pedido entregado no vuelve a borrador. |
| BRD-008 | Auditoría de cambios sensibles con actor, motivo, alcance, request_id y diferencias saneadas. | No aparecen tokens, PAN, CVV ni secretos en registros. |
| BRD-009 | Fallos de impresión, notificación o Realtime no revierten una operación confirmada; outbox durable y consumidores deduplicados. | Reimpresión no crea una venta. |
| BRD-010 | Las aprobaciones sensibles identifican solicitante y aprobador; separación de funciones cuando la política lo exige. Sin autoaprobación en esos casos. | Solicitud propia no puede aprobarse con el mismo actor. |

## 2. Catálogo, precios y personalización (FR-08–13, 39)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-011 | SKU único por empresa en registro compartido de productos y variantes; no reutilizar por defecto. | SKU archivado sigue reservado. |
| BRD-012 | Producto vendible requiere variante activa, precio vigente, regla fiscal y disponibilidad por canal/sucursal. | Producto sin precio no se confirma. |
| BRD-013 | Precio de sucursal/lista vigente prevalece sobre precio base según prioridad explícita; solapamientos ambiguos se rechazan. | Dos listas de igual prioridad no generan precio aleatorio. |
| BRD-014 | Cambios de precio antes de confirmar requieren mostrar diferencia y reconfirmar; después se preserva snapshot. | Actualización de catálogo no cambia pedido confirmado. |
| BRD-015 | Modificadores cumplen mínimos, máximos, exclusiones y cantidades; precio final no negativo. | Dos opciones mutuamente excluyentes se rechazan. |
| BRD-016 | Extras y sustituciones modifican receta y costo según ajuste publicado; nota libre no sustituye modificador estructurado. | Leche alternativa descuenta el insumo correcto. |
| BRD-017 | Combos congelan componentes, cantidades y reparto de precio; prohibir ciclos. | Combo anidado circular no se publica. |
| BRD-018 | Venta por peso exige cantidad positiva, unidad compatible y precisión configurada; tara se resta una sola vez. | Peso bruto 0.550 kg menos tara 0.050 = 0.500 kg. |
| BRD-019 | Categorías no admiten ciclos; archivar categoría con productos activos requiere reasignación o archivo explícito. | No quedan productos activos inaccesibles. |
| BRD-020 | Receta publicada inmutable, rendimiento positivo, componentes compatibles y grafo acíclico. | Cambiar 18 g a 20 g crea revisión nueva. |
| BRD-021 | Subreceta almacenada consume producto semielaborado; subreceta virtual explota componentes. No ambos. | Venta de pastel terminado no vuelve a consumir harina. |
| BRD-022 | Alérgenos declarados y riesgo de contacto cruzado se muestran según configuración validada; no prometer ausencia por inferencia. | Sustitución actualiza declaración aplicable. |

## 3. Pedidos, POS y preparación (FR-02–06)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-023 | Borrador editable sin asiento ni consumo; confirmar valida catálogo, stock, permisos, precios y canal, asigna folio y reserva atómicamente. | Stock insuficiente impide confirmación central. |
| BRD-024 | Folio único por empresa/sucursal/serie; UUID independiente. Huecos auditados, nunca reutilizados. | Dos terminales no emiten mismo folio. |
| BRD-025 | Pedido confirmado se modifica mediante revisión con diferencias de importe, reserva y preparación; líneas consumidas no se sobrescriben. | Añadir bebida genera nueva línea y evento KDS. |
| BRD-026 | Enviar a KDS por estación configurada; cada tarea tiene línea, cantidad y estado; reenvío deduplicado. | Una bebida y un alimento aparecen en estaciones correctas. |
| BRD-027 | Inicio de preparación consume reserva una vez; producto listo de reventa consume al entregar. | Dos baristas no descuentan dos veces el mismo insumo. |
| BRD-028 | Pedido listo cuando todas las líneas activas requeridas están listas; entregado cuando se confirma cumplimiento de todas. Entregas parciales se registran por línea. | Una línea pendiente impide marcar todo listo. |
| BRD-029 | Cancelar antes de consumo libera reserva; después registra disposición física, merma o recuperación autorizada. | Cancelar café preparado no devuelve leche al almacén. |
| BRD-030 | Cancelación de pedido con cobro exige resolución financiera separada; estado de preparación no equivale a estado de pago. | Cancelado con reembolso pendiente sigue visible para conciliación. |
| BRD-031 | Entrega con saldo pendiente solo si política de crédito autorizada o cuenta abierta permitida; registrar cuenta por cobrar cuando corresponda. | Cliente sin crédito no puede cerrar entrega impaga por defecto. |
| BRD-032 | Mesas tienen ocupación derivada de cuentas activas y reservas; mover o unir cuentas bajo lock de ambas mesas. | Dos meseros no asignan simultáneamente mesa exclusiva. |
| BRD-033 | Dividir cuenta por líneas o importes conserva total, impuestos y descuentos; residuos asignados de forma determinista. | Tres divisiones de 100 suman 100, no 99.99. |
| BRD-034 | Reservaciones validan capacidad, intervalo y recursos; tolerancia/no-show configurable; cancelación libera capacidad. | Dos reservas incompatibles no ocupan el mismo recurso. |
| BRD-035 | Encargos: cotización vigente, fecha prometida, anticipo y capacidad; reservar insumos según horizonte aprobado. | Anticipo no se reconoce como venta antes de cumplimiento. |
| BRD-036 | Rehacer producto crea tarea y consumo nuevos con motivo; costo y merma se atribuyen sin duplicar ingreso. | Rehacer latte no genera segundo cobro. |

## 4. Pagos, devoluciones y caja (FR-02, 07, 22)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-037 | Cobro efectivo requiere sesión abierta y moneda admitida; registrar recibido, aplicado y cambio por separado. | Recibir 100 por venta de 85 registra 15 de cambio. |
| BRD-038 | Pago externo pasa por intención y evidencia de proveedor; autorización no equivale a captura. Timeout queda incierto y se consulta antes de reintentar. | Webhook repetido no duplica captura. |
| BRD-039 | Pagos mixtos aplican importes a obligaciones en moneda base con FX congelado; no exceder saldo salvo cambio efectivo o anticipo explícito. | 50 efectivo + 35 tarjeta liquidan 85. |
| BRD-040 | Propina voluntaria y separada de ingreso e impuesto de venta según regla fiscal validada; no imponer por defecto. | Reporte de ventas excluye propina. |
| BRD-041 | Reembolso requiere venta/pago original, motivo, líneas o asignación, autorización y máximo disponible. Reservar importe pendiente bajo lock. | Dos devoluciones simultáneas de 60 sobre 100 no pueden aprobarse ambas. |
| BRD-042 | Devolución externa se confirma solo con evidencia; fallo libera reserva de reembolso; incertidumbre conserva reserva. | Timeout no habilita otro reembolso por el mismo importe. |
| BRD-043 | Devolución física independiente del dinero; inspección decide reingreso vendible, cuarentena o merma. | Alimento no apto nunca vuelve a disponible. |
| BRD-044 | Devolución usa impuestos, descuentos y costo histórico asignados a unidades originales; no precio vigente. | Cambio de precio posterior no aumenta devolución. |
| BRD-045 | Contracargo es evento financiero separado; no implica retorno de mercancía ni cancelación fiscal automática. | Disputa bancaria no incrementa inventario. |
| BRD-046 | Una sesión activa por caja física; operador y fondo inicial identificados; reapertura de turno crea sesión nueva. | Dos aperturas concurrentes: una sola aceptada. |
| BRD-047 | Entradas/retiros requieren tipo, motivo, moneda y permiso; no clasificarlos automáticamente como venta/gasto. | Retiro a caja fuerte no reduce utilidad. |
| BRD-048 | Cierre bloquea nuevos cobros de esa sesión, concilia por moneda y resuelve pendientes o excepción supervisada. | Cobro concurrente queda incluido o rechazado, nunca perdido. |
| BRD-049 | Conteo real independiente del esperado; diferencia firmada y motivo cuando excede umbral aprobado. | Esperado 1250, real 1240: diferencia -10. |
| BRD-050 | Caja cerrada inmutable; ajustes posteriores referencian sesión y fecha contable vigente. | No se altera cierre histórico para ocultar faltante. |
| BRD-051 | Ticket y factura son documentos distintos; reimpresión conserva folio y marca copia cuando corresponda. | Reimpresión no vuelve a cobrar. |

## 5. Inventario, compras y producción (FR-14–21)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-052 | Disponible = físico − reservado − cuarentena; categorías no se solapan. No permitir saldo negativo por defecto. | Físico 100, reservado 30, cuarentena 20: disponible 50. |
| BRD-053 | Reserva y consumo bloquean saldos en orden estable; consumo y liberación acumulados no exceden reserva. | Dos pedidos por última unidad: uno se rechaza. |
| BRD-054 | FEFO selecciona lotes aptos por vencimiento, luego ingreso e ID; lote vencido o en cuarentena no es vendible. | Lote más próximo a vencer se usa primero. |
| BRD-055 | Conversiones entre dimensiones compatibles; masa/volumen solo con densidad específica; rendimiento se aplica una vez. | kg a g válido; g a ml sin densidad inválido. |
| BRD-056 | Libro de movimientos inmutable; proyección de saldos reconstruible; cada movimiento tiene origen y costo. | Reconstrucción coincide con saldo operativo. |
| BRD-057 | Conteo físico congela versión esperada; si hubo movimientos, recalcular o repetir conteo antes de aprobar. | Conteo obsoleto no sobrescribe venta posterior. |
| BRD-058 | Merma exige cantidad, lote cuando aplique, motivo y aprobación según umbral; movimiento único. | Reintento de merma no descuenta nuevamente. |
| BRD-059 | Almacén con stock o reservas no se archiva hasta transferir o resolver saldos. | Archivo de almacén ocupado falla. |
| BRD-060 | Proveedor archivado no admite nuevas órdenes, pero conserva obligaciones y recepciones autorizadas existentes. | Historial de compra sigue consultable. |
| BRD-061 | Compra aprobada congela moneda, cantidades, precio y condiciones; cambios posteriores requieren revisión. | Recepción no cambia unilateralmente precio pactado. |
| BRD-062 | Recepción parcial por línea y lote; exceso requiere autorización explícita; rechazo de calidad va a cuarentena o devolución. | Orden de 10, recepción de 6: pendiente 4. |
| BRD-063 | Recepción registra entrada y obligación según política contable; factura posterior concilia diferencias, no duplica entrada. | Factura de compra ya recibida no suma stock. |
| BRD-064 | Producción reserva insumos, registra consumo real y rendimiento vendible; costo se transfiere a salida sin doble gasto. | Lote con rendimiento cero no se cierra como terminado. |
| BRD-065 | Producto elaborado permanece en cuarentena hasta aprobación cuando el perfil exige control de calidad. | Lote pendiente no se vende. |
| BRD-066 | Transferencia despachada mueve stock a tránsito; recepción parcial mueve solo cantidad aceptada al destino. | Enviar 10 y recibir 8 deja 2 en tránsito. |
| BRD-067 | Diferencia en tránsito exige investigación y ajuste autorizado; no crear stock para cuadrar. | Pérdida de 2 genera movimiento y costo trazable. |
| BRD-068 | Transferencias entre empresas no son movimientos internos; requieren flujo comercial independiente. | Tenant A no transfiere directamente a tenant B. |
| BRD-069 | Retiro sanitario bloquea lote y rastrea productos derivados y ventas afectadas; no borra historial. | Lote retirado no puede reservarse. |

## 6. Finanzas y costos (FR-01, 22–24, 37)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-070 | Confirmar congela precios, impuestos, descuentos y receta; reconocer ingreso al cumplimiento, no al mero cobro. | Anticipo de 200 se registra como pasivo. |
| BRD-071 | Asiento publicado balanceado en moneda base; corrección por reversión; período cerrado no admite publicación retroactiva ordinaria. | Débitos 100 y créditos 99 se rechazan. |
| BRD-072 | Costo promedio ponderado por artículo/almacén; FEFO físico independiente. Salida conserva costo vigente. | 1000 g a .10 + 1000 g a .14 = .12/g. |
| BRD-073 | Transferencia conserva valor; recepción no crea utilidad. Ajustes de valor sin cantidad tienen libro separado. | Valor origen + tránsito + destino se conserva. |
| BRD-074 | Gastos y pagos de obligaciones son eventos distintos; pagar factura no duplica gasto. | Compra a crédito y pago posterior generan una obligación liquidada. |
| BRD-075 | Comisiones, liquidaciones, diferencias FX y contracargos se concilian por separado. | Captura 100 y depósito 97 registra comisión 3. |
| BRD-076 | Presupuesto versionado por período, sucursal y categoría; real y presupuesto comparables en moneda base. | Presupuesto editado no altera versión aprobada. |
| BRD-077 | Reportes comparten filtros, definición de fecha, reconocimiento y moneda; indicar datos pendientes y actualización. | Dashboard y exportación coinciden con mismos filtros. |
| BRD-078 | Margen con venta neta no positiva se muestra N/A; no dividir entre cero. | Venta neta 0 no produce infinito. |
| BRD-079 | Exportación respeta permisos, filtros y minimización de datos; proteger CSV contra fórmulas inyectadas. | Nombre que empieza con = no se ejecuta como fórmula. |

### 6.1 Fórmulas normativas (MS BR-F01–07)
- Bruto línea = cantidad × (precio variante + modificadores). Descuento total de línea <= bruto. Base neta = bruto − descuentos.
- Impuesto simple incluido: base = neto/(1+t); impuesto = neto − base. Excluido: impuesto = base × t. Reglas compuestas, retenciones y cargos requieren versión fiscal aprobada.
- Total = bases + impuestos trasladados − retenciones + cargos + propina. Saldo = obligaciones vigentes − aplicaciones netas de pagos. Una nota de crédito reduce obligación; un reembolso revierte aplicación. No descontar dos veces el mismo ajuste.
- Venta neta = ingreso reconocido sin impuestos ni propinas, neto de descuentos y devoluciones reconocidas. Costo de venta = costo histórico atribuible. Utilidad bruta = venta neta − costo de venta.
- Margen bruto = utilidad bruta/venta neta × 100 si venta neta > 0. Contribución = venta neta − costos variables; utilidad operativa = utilidad bruta − gastos operativos no incluidos en costo de venta.
- Punto de equilibrio = costos fijos/contribución unitaria positiva. Mezcla de productos requiere ponderación documentada. Precio sugerido sin impuesto = costo variable unitario/(1 − margen objetivo − comisión proporcional sobre esa base), solo si denominador positivo.
- Costo por porción = costo total de lote/rendimiento vendible positivo. Promedio ponderado = (valor anterior + valor entrada)/(cantidad anterior + cantidad entrada). Al agotar saldo, conciliar residuo de valor mediante ajuste autorizado.
- Efectivo esperado por moneda = fondo + efectivo recibido − cambio + entradas − devoluciones − salidas. Si cobro se registra neto, no restar cambio nuevamente.
- Redondear en puntos fiscales y de pago definidos; distribuir residuos por mayor resto con desempate estable por ID. No redondear cada conversión de insumo prematuramente.

## 7. Clientes, promociones y fidelización (FR-25–28)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-080 | Cliente opcional en venta presencial salvo requisito fiscal/crédito; consentimiento comercial separado del servicio. | Rechazar marketing no impide comprar. |
| BRD-081 | Fusión de duplicados requiere permiso y conserva referencias, saldos e historial; no fusionar entre tenants. | Dos cuentas fusionadas no duplican puntos. |
| BRD-082 | Promoción valida vigencia, canal, sucursal, productos, mínimos, límites y combinabilidad; prioridad determinista. | Cupón vencido no se aplica. |
| BRD-083 | Cupón de uso limitado se reserva al confirmar y consume según política; cancelación libera si elegible. | Último cupón concurrente se usa una vez. |
| BRD-084 | Descuento manual requiere permiso y motivo según umbral; nunca total negativo. | Descuento superior al bruto se rechaza. |
| BRD-085 | Puntos se acreditan sobre base elegible de venta cumplida según política versionada; reversión proporcional en devolución. | Devolución parcial revierte puntos correspondientes. |
| BRD-086 | Canje bloquea saldo y registra libro; no saldo negativo por canje. Reversión de puntos ya gastados genera deuda de puntos explícita si política aprobada. | Dos canjes simultáneos no gastan el mismo saldo. |
| BRD-087 | Tarjeta regalo emitida con cobro confirmado representa pasivo; canje reduce saldo y aplica pago, no nuevo cobro. | Venta de tarjeta 500 no reconoce ingreso gastronómico. |
| BRD-088 | Caducidad, devolución y reactivación de puntos/tarjetas requieren política legal y comercial aprobada; no confiscar saldo por defecto. | Sin política aprobada no se ejecuta expiración automática. |

## 8. Personal, permisos y sucursales (FR-29–32)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-089 | Empleado y usuario autenticado son entidades distintas; baja laboral revoca acceso sin borrar historial. | Ex empleado no puede cobrar. |
| BRD-090 | Turnos y asistencia conservan instantes y zona; corrección requiere motivo y aprobación; evitar solapamientos incompatibles. | Turno nocturno conserva duración real. |
| BRD-091 | No autoasignar privilegios ni eliminar último propietario activo. | Baja del único propietario se rechaza. |
| BRD-092 | Gerente solo administra sucursales asignadas y roles delegables; no eleva privilegios por encima de su alcance. | Gerente no crea administrador de plataforma. |
| BRD-093 | Cambio de sucursal en interfaz no concede acceso; validar cada comando. | Manipular branch_id no permite ver caja ajena. |
| BRD-094 | Sucursal con pedidos, caja o transferencias pendientes no se cierra sin resolución. | Archivo no pierde operaciones en tránsito. |
| BRD-095 | Datos laborales y costos salariales restringidos; asistencia no equivale a nómina fiscal certificada. | Cajero no consulta salarios ajenos. |

## 9. Canales digitales y delivery (FR-33–35)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-096 | Menú público muestra solo catálogo publicado, precios y disponibilidad del canal; nunca costos ni datos privados. | API pública no devuelve costo de receta. |
| BRD-097 | Carrito en línea no garantiza stock/precio; servidor revalida al confirmar. | Producto agotado genera respuesta accionable. |
| BRD-098 | QR de mesa identifica contexto, no autoriza acceso a cuentas ajenas; sesión de cliente limitada y revocable. | QR manipulado no revela historial de otra mesa. |
| BRD-099 | Pedido remoto exige horario, capacidad, zona y modalidad válidos; pago incierto no se anuncia confirmado como pagado. | Fuera de zona no se promete entrega. |
| BRD-100 | Tarifa de entrega y dirección se congelan al confirmar; cambios requieren recálculo y consentimiento. | Cambio de domicilio no altera cargo silenciosamente. |
| BRD-101 | Repartidor solo ve pedidos asignados y datos necesarios; entrega/fallo con evidencia proporcional. | Repartidor no exporta base de clientes. |
| BRD-102 | Entrega fallida conserva estado, motivo y disposición de producto; reembolso sigue flujo financiero. | Fallo no genera devolución automática sin política. |

## 10. Fiscal, integraciones y configuración (FR-36, 38–40)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-103 | Factura fiscal independiente del ticket; timbrado mediante PAC validado, con datos y reglas vigentes al emitir. | Ticket no se presenta como CFDI timbrado. |
| BRD-104 | Solicitud fiscal idempotente; incertidumbre consulta PAC antes de repetir. Conservar UUID fiscal y XML autorizado. | Reintento no duplica comprobante. |
| BRD-105 | Cancelación fiscal requiere flujo y evidencia del proveedor; devolución financiera no cancela CFDI automáticamente. | Estado pendiente no se muestra cancelado. |
| BRD-106 | Impuestos por vigencia, producto y jurisdicción; no fijar tasa fronteriza universal. Cambios no alteran históricos. | Venta antigua conserva regla fiscal original. |
| BRD-107 | Webhooks autenticados, deduplicados y vinculados a tenant por configuración confiable; no confiar en tenant del payload. | Evento falso no registra pago. |
| BRD-108 | Hardware falla de forma recuperable; impresión, báscula y terminal no sustituyen confirmación central. | Impresora desconectada permite reimpresión posterior. |
| BRD-109 | Configuración sensible versionada; cambio de moneda base tras primer asiento requiere migración aprobada. | Usuario no cambia moneda histórica con un selector. |
| BRD-110 | Auditoría append-only con acceso restringido y retención por clase; solicitudes de privacidad respetan conservación legal. | Borrado de cliente no elimina asiento obligatorio. |

## 11. SaaS e inteligencia asistida (FR-41–42)

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-111 | Alta de empresa crea tenant, propietario y configuración inicial de forma atómica o mediante proceso recuperable. | Alta repetida no crea dos empresas. |
| BRD-112 | Suscripción y permisos independientes; límites de plan se verifican en servidor, también bajo concurrencia. | Dos altas de sucursal no exceden límite contratado. |
| BRD-113 | Vencimiento aplica gracia/suspensión según contrato; no borrar datos ni impedir conciliación de cobros pendientes. | Suspensión bloquea nuevas ventas según política, conserva exportación autorizada. |
| BRD-114 | Cambio de plan no elimina datos; exceso de capacidad se resuelve con política comunicada. | Downgrade no borra sucursales. |
| BRD-115 | Soporte de plataforma con acceso temporal, motivo, alcance, MFA y auditoría; revocación efectiva. | Soporte sin autorización no consulta ventas. |
| BRD-116 | IA ofrece recomendaciones explicables con período, fuente y limitaciones; no ejecuta cambios financieros ni operativos sin aprobación. | Precio sugerido no cambia catálogo automáticamente. |
| BRD-117 | Datos enviados a IA minimizados y aislados por tenant; fallo de IA no bloquea operación principal. | POS funciona sin proveedor de IA. |

## 12. Offline y concurrencia

| ID | Condición y regla | Aceptación |
|---|---|---|
| BRD-118 | Dispositivo registrado, operador identificado y caché limitada; propuesta máximo 8 h y efectivo limitado, pendiente de aprobación. | Sesión offline vencida no admite nuevas operaciones. |
| BRD-119 | Venta offline marcada pendiente de validación; UUID y secuencia local persistentes; no fingir aceptación central. | Reinicio conserva cola y estado pendiente. |
| BRD-120 | No capturar tarjeta ni reembolsar externamente offline salvo integración certificada y política aprobada. | Sin conectividad no se simula autorización bancaria. |
| BRD-121 | Sincronización revalida permisos, antigüedad, stock y versión; conflicto explícito, sin last-write-wins para dinero/stock. | Dos ventas offline por última unidad requieren conciliación de la excedente. |
| BRD-122 | Efectivo recibido en operación rechazada centralmente no desaparece: expediente de conciliación, resolución supervisada y registro compensatorio. | Rechazo de stock no borra dinero recibido. |
| BRD-123 | Realtime solo notifica; recuperar cambios por cursor durable y deduplicación. | Desconexión no pierde pedido confirmado. |
| BRD-124 | Reintentar deadlock/serialización con límite y misma clave; no repetir efectos externos inciertos. | Reintento de confirmación conserva folio y movimiento único. |

## 13. Matriz de estados y efectos

| Entidad | Transición | Condición / efecto |
|---|---|---|
| Pedido | draft → confirmed | Validación, snapshot, reserva, folio, outbox |
| Pedido | confirmed → in_progress → ready → fulfilled | Consumo según línea, preparación completa, cumplimiento y reconocimiento |
| Pedido | confirmed/in_progress/ready → cancelled | Permiso, motivo, disposición física y resolución financiera |
| Pago externo | initiated → pending → authorized → captured | Evidencia de proveedor; algunos proveedores omiten autorización separada |
| Pago externo | initiated/pending/authorized → failed/expired | Solo evidencia definitiva; timeout conserva incertidumbre |
| Pago | captured → partially_refunded/refunded | Derivado de devoluciones confirmadas; no mutar captura original |
| Caja | open → closing_pending → closed | Bloqueo de nuevos cobros, conciliación, aprobación cuando aplique |
| Compra | draft → approved → sent → partially_received/received → closed | Recepción acumulada y resolución de diferencias |
| Producción | planned → reserved → in_progress → finished → approved | Consumo real, rendimiento, costo, liberación de lote |
| Transferencia | requested → approved → dispatched → partially_received/received | Reserva, tránsito, recepción y conciliación |
| Factura | not_requested → pending → issued → cancellation_pending → cancelled | Evidencia PAC; failed admite reintento controlado |
| Suscripción | trial → active → overdue → grace → suspended → cancelled | Contrato, notificación, acceso residual autorizado |

Los nombres exactos de estados no definidos por MS §5 deben fijarse en contratos API y migraciones antes de implementar. Cancelación de compra/producción/transferencia después de movimientos requiere comando compensatorio, no borrado. Estados de pago, fiscal y preparación son independientes. La reapertura de una cuenta comercial no reabre un pedido terminal: se crea operación referenciada.

## 14. Casos integrales de aceptación

| Caso | Entrada | Resultado obligatorio |
|---|---|---|
| E2E-01 | Latte 85 sin impuesto, costo 25.50 | Utilidad bruta 59.50; margen 70% |
| E2E-02 | Precio 116 con impuesto simple ilustrativo 16% incluido | Base 100; impuesto 16; no asumir tasa legal aplicable |
| E2E-03 | Venta 100 dividida en tres partes | 33.34 + 33.33 + 33.33; asignación estable |
| E2E-04 | Fondo 500, cobros netos 900, retiro 100, devolución 50 | Esperado 1250; conteo 1240: -10 |
| E2E-05 | 2 kg de insumo por 200 | .10/g; consumo 18 g cuesta 1.80 |
| E2E-06 | 1000 g a .10 y entrada 1000 g a .14 | Valor 240; promedio .12; salida 18 g cuesta 2.16 |
| E2E-07 | Pedido cancelado antes de preparación | Reserva liberada; sin consumo ni costo de venta |
| E2E-08 | Pedido cancelado después de preparar | Consumo permanece; disposición registrada; reembolso independiente |
| E2E-09 | Anticipo 200 para encargo 500 | Pasivo 200 antes de entrega; al cumplir, aplicar anticipo y reconocer ingreso según impuestos |
| E2E-10 | Captura 100, devolución confirmada 30, pendiente 40 | Máximo adicional 30 |
| E2E-11 | Transferencia 10 unidades a costo 2; recepción 8 | Destino 16 de valor; tránsito 4; sin ingreso |
| E2E-12 | Webhook duplicado y respuesta HTTP perdida | Un solo efecto financiero, resultado recuperable |
| E2E-13 | Usuario de empresa A intenta operar pedido B | Denegación sin datos ni efectos |
| E2E-14 | Cierre de caja concurrente con cobro | Cobro incluido o rechazado; conciliación exacta |
| E2E-15 | Offline recibe efectivo pero stock central insuficiente | Conflicto visible y expediente de conciliación; no pérdida del efectivo |
| E2E-16 | Venta de tarjeta regalo y canje posterior | Pasivo al emitir; aplicación de saldo al canjear; ingreso solo por cumplimiento |
| E2E-17 | Producción de 12 porciones con costo 240 | Costo 20 por porción; venta no vuelve a consumir ingredientes |
| E2E-18 | Cambio de receta tras confirmar pedido | Pedido conserva versión y costo de consumo histórico según política |
| E2E-19 | Factura PAC incierta | Consultar estado antes de reintentar; no duplicar UUID |
| E2E-20 | Suscripción suspendida con pago externo pendiente | Conciliación sigue disponible a actores autorizados |

## 15. Parámetros pendientes y control de cambios

No inventar valores en código. Registrar cada parámetro con alcance, vigencia, autor, aprobación y valor histórico aplicado. Pendientes: límites de descuento/reembolso/merma, tolerancia de caja, crédito, cancelación y anticipos, prioridad de promociones, caducidad de recompensas, horarios de reserva, límites offline y efectivo, retención, tasas fiscales, reglas de propinas, planes, gracia y suspensión, proveedor de pagos/PAC, política de costos y devoluciones. El valor de 8 h offline es propuesta de MS, no autorización de producción. Si falta política crítica, bloquear únicamente el flujo afectado y mostrar motivo.

## 16. Trazabilidad y entrega

FR-01/22–24/37 → §6; FR-02–06 → §3–4; FR-07 → §4; FR-08–13/39 → §2 y §10; FR-14–21 → §5; FR-25–28 → §7; FR-29–32 → §8; FR-33–35 → §9; FR-36/38–40 → §10; FR-41–42 → §11. §1 y §12 aplican transversalmente. DB §5–8 define comandos, libros y sincronización relacionados. Cada ticket debe enlazar BRD, FR, AT de MS, prueba automatizada y migración o contrato afectado. Probar éxito, rechazo, concurrencia, reintento y aislamiento cuando corresponda. No declarar una regla implementada sin evidencia reproducible.

Este documento no sustituye la revisión fiscal, laboral, sanitaria o contractual ni certifica integraciones. Las políticas comerciales y los contratos físicos pendientes deben aprobarse antes de habilitar sus funcionalidades en producción.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H03/H08: antes de confirmar pedidos, disponer de reserva y costo mínimo; antes de cumplir, consumo y reconocimiento contable; antes de cobrar, registro financiero y conciliación. Usar los mismos libros que se ampliarán en fases 10–13. No habilitar reglas fiscales sin validación especializada.
