# TAVORA | Financial Engine v1.1

**Documento 06/13 · Especificación normativa · 5 de diciembre de 2026**

Estado: propuesta para aprobación e implementación. Mercado inicial México; moneda base por empresa, MXN por defecto. Aplicable a los 42 módulos cuando generen o consuman información económica.

## 0. Autoridad y alcance

Este anexo desarrolla BR-F01–07 de Master Specification v1.0 (MS), BRD-070–079 de Business Rules v1.0 (BR), el esquema finance de Database Architecture v1.0 (DA) y los controles financieros de Security Specification v1.0 (SS). Master Prompt gobierna el proceso de ejecución. Una contradicción se registra como decisión pendiente; no se cambia silenciosamente una regla superior. DEBE significa requisito obligatorio. Los ejemplos son datos de prueba, no tasas fiscales prescritas. El libro es contabilidad operativa de devengo; no sustituye contabilidad fiscal certificada, nómina legal ni declaraciones tributarias.

## 1. Contrato numérico y temporal

- FE-001. Usar decimal exacto en TypeScript mediante biblioteca decimal con versión fijada y PostgreSQL numeric. API transmite decimales como cadenas; no usar Number para operaciones monetarias. Rechazar NaN, infinito, exponentes no admitidos y valores fuera de rango.
- FE-002. Cantidad numeric(20,6), costo unitario numeric(20,8), importes internos numeric(20,6), conforme a MS. Calcular intermedios con al menos 38 dígitos significativos; validar desbordamiento antes de persistir. Tipo de cambio positivo, precisión propuesta de 10 decimales; requiere ajuste explícito del tipo C de DA si difiere.
- FE-003. Moneda ISO 4217 y exponente por moneda versionado. MXN/USD: dos decimales para cobro. Redondeo comercial half-up sobre magnitud y restauración de signo, salvo norma fiscal o proveedor distinta. Nunca redondear cada ingrediente prematuramente. Asientos publicados balancean exactamente a precisión contable definida.
- FE-004. Distribuir descuentos y residuos mediante mayor resto: calcular cuotas exactas, truncar a unidad de distribución, repartir unidades restantes por fracción descendente y UUID ascendente; para negativos distribuir magnitud y restaurar signo. No exceder bruto elegible; redistribuir entre líneas con capacidad. Suma asignada = total autorizado.
- FE-005. Guardar occurred_at, recorded_at, business_date, timezone IANA, período contable y fecha de liquidación independientes. Día comercial por sucursal con corte configurable. Intervalos de consulta [inicio, fin). Cambiar zona horaria no modifica fechas históricas. Consolidar por fecha de negocio o instante UTC explícitamente, nunca mezclar criterios.
- FE-006. Cada cálculo guarda versión de fórmula, configuración fiscal, moneda, FX, precio, descuento, receta y costo aplicable. El servidor es autoridad; cotización local no equivale a asiento publicado.

## 2. Precios, descuentos, impuestos y saldo

FE-010. Para línea i: G_i = q_i × (precio_variante + suma de modificadores unitarios). Cargos por pedido se modelan como líneas independientes con tratamiento fiscal propio. Cantidad positiva; devolución es documento separado, no cantidad negativa arbitraria.

FE-011. D_i = descuento directo + cuota del descuento global; 0 <= D_i <= G_i. N_i = G_i − D_i. Aplicar promociones elegibles según prioridad, exclusividad, vigencia, límites y autorización de BR. No aplicar descuentos a propina, impuestos explícitos ni tarjetas de regalo salvo regla aprobada. Congelar asignación por línea al confirmar; devoluciones parciales usan esa asignación original.

FE-012. Impuesto simple incluido: B_i = N_i/(1+t), T_i = N_i−B_i. Excluido: B_i=N_i, T_i=B_i×t. Tasa cero y exención son categorías distintas. Impuestos compuestos, IEPS, retenciones y bases especiales requieren configuración fiscal versionada con orden de evaluación y reglas de redondeo verificadas. No deducir tasas por código postal ni asumir tasa fronteriza. Un cargo imponible forma parte de la base correspondiente; no sumarlo otra vez al total.

FE-013. Total = suma bases + trasladados − retenciones + cargos no incluidos previamente + propina. Propina voluntaria se registra como obligación, no ingreso propio, sujeto a política laboral/fiscal validada. Total no negativo; registrar ajuste autorizado si hay residuo. El efectivo entregado puede superar total únicamente con cambio registrado.

FE-014. Obligación vigente O = total original + cargos posteriores autorizados − notas de crédito. Aplicaciones netas A = pagos capturados aplicados − aplicaciones revertidas. Saldo = O−A. Saldo negativo representa crédito a favor/reembolso pendiente, no venta adicional. Autorización bancaria no es captura; intento incierto no reduce saldo. Pago excedente se rechaza o registra como anticipo separado con autorización.

FE-015. Reconocimiento al cumplimiento de cada línea o entrega aceptada; no al mero cobro. Pedidos parciales reconocen exclusivamente porciones cumplidas. Descuentos reducen ingreso; impuestos trasladados y propinas no forman venta neta. No duplicar reconocimiento cuando se emite CFDI o se liquida tarjeta.

Ejemplo: 2 bebidas de 58 con impuesto incluido ilustrativo de 16%, descuento total 11.60. Neto 104.40, base 90.00, impuesto 14.40. Propina 10.00, total 114.40. Pago 100 efectivo y 14.40 tarjeta: saldo cero.

## 3. Costos de ingredientes, recetas y producción

FE-020. Cada artículo tiene unidad base y dimensión. Convertir kg→g ×1000; L→ml ×1000; oz masa→g ×28.349523125; fl oz estadounidense→ml ×29.5735295625. No convertir masa a volumen sin densidad versionada específica. Piezas y empaques requieren factor por presentación. Guardar cantidad original y convertida.

FE-021. Costo de adquisición = precio neto de descuento + flete y costos directamente atribuibles + impuestos no recuperables − bonificaciones atribuibles. Impuesto recuperable no es costo. Distribuir flete por peso, cantidad o valor según política aprobada, conservando suma exacta. Factura posterior con diferencia requiere ajuste de valoración; no reescribir salidas históricas.

FE-022. Promedio ponderado por tenant, artículo y almacén: Cnuevo=(Vprev+Ventrada)/(Qprev+Qentrada). V es saldo del libro de valoración, no cantidad multiplicada por un promedio previamente redondeado. Si cantidad resultante es cero, promedio indefinido; conciliar residuo de valor con ajuste autorizado. No permitir división por cero ni promedio negativo. Salida q: costo=q×Cvigente; última salida absorbe residuo del saldo. FEFO selecciona lote físico, no método contable.

FE-023. Receta teórica = suma(q_base × costo_unitario) + empaques + mano de obra directa y costos de producción asignables aprobados. Si rendimiento de ingrediente y es fracción positiva <=1, cantidad bruta requerida = cantidad neta/y; no aplicar pérdida técnica dos veces. Subrecetas forman grafo acíclico; rechazar ciclos, unidad incompatible o rendimiento cero. Versionar receta, porción y sustituciones.

FE-024. Lote real: costo total = consumo real + costos directos + indirectos de producción asignables según política. Costo por porción = costo capitalizable/rendimiento vendible real positivo. Merma normal puede integrar costo; merma anormal se reconoce como pérdida separada. Si no hay producción vendible, no cerrar como lote exitoso; resolver pérdida con autorización. Producto terminado entra al inventario y al venderse consume producto terminado, no nuevamente ingredientes.

FE-025. Producto preparado al momento: reservar al confirmar, consumir al iniciar preparación conforme a BR, reconocer costo de venta al cumplimiento. Si existe desfase, usar cuenta de preparación en proceso. Cancelación antes de consumo libera reserva; después del consumo registra merma o recuperación física verificada. No devolver automáticamente ingredientes. Devolución de producto revendible reintegra costo histórico sujeto a inspección; no revendible conserva costo/pérdida sin duplicarlo.

FE-026. Transferencia: salida a ubicación virtual de tránsito al costo histórico; recepción conserva valor y actualiza promedio destino. Diferencia física se investiga y registra ajuste. Consolidado no genera ingreso ni utilidad por transferencia interna. Transferencias entre empresas son operaciones comerciales distintas y no están cubiertas por esta regla.

FE-027. Conteo físico: diferencia = cantidad contada−cantidad libro. Ajuste aprobado con motivo, unidad, costo y evidencia. Cuarentena no implica baja contable automática; deterioro o caducidad requiere reconocimiento de pérdida. Disponible = físico−reservado−cuarentena no disponible, sin doble deducción.

Ejemplo de producción: ingredientes 240, empaque 24, mano de obra directa 60, costo asignable 36; 12 porciones vendibles, costo 30 por porción. Si se venden 5 a 80 sin impuesto, venta neta 400, costo 150, utilidad bruta 250; inventario restante 210.

## 4. Libro de partida doble

FE-030. Cada evento económico publicable crea un asiento balanceado, atómico e inmutable. Débitos y créditos no negativos, exactamente uno positivo por línea; suma débitos = suma créditos en moneda base. Identificador único por tenant/source_type/source_id/posting_kind; reversión referencia original y conserva trazabilidad. No editar ni borrar asientos publicados.

Plan de cuentas operativo propuesto (códigos configurables):

| Código | Cuenta | Naturaleza |
|---|---|---|
| 1100 | Caja por moneda | Activo |
| 1110 | Bancos | Activo |
| 1120 | Cobros en tránsito PSP | Activo |
| 1130 | Clientes por cobrar | Activo |
| 1140 | Inventario | Activo |
| 1141 | Producción en proceso | Activo |
| 1142 | Inventario en tránsito | Activo |
| 1150 | Impuesto recuperable | Activo |
| 1160 | Anticipos a proveedores | Activo |
| 1200 | Activo fijo | Activo |
| 1290 | Depreciación acumulada | Contraactivo |
| 2100 | Proveedores por pagar | Pasivo |
| 2110 | Impuestos por pagar | Pasivo |
| 2120 | Anticipos de clientes | Pasivo |
| 2130 | Tarjetas de regalo | Pasivo |
| 2140 | Propinas por entregar | Pasivo |
| 2150 | Reembolsos por pagar | Pasivo |
| 2160 | Recepciones no facturadas | Pasivo |
| 2170 | Nómina y otras obligaciones | Pasivo |
| 3100 | Capital y resultados | Patrimonio |
| 4100 | Ventas | Ingreso |
| 4190 | Devoluciones y descuentos | Contraingreso |
| 5100 | Costo de venta | Costo |
| 5200 | Mermas anormales | Gasto |
| 6100 | Gastos operativos | Gasto |
| 6110 | Comisiones de pago | Gasto |
| 6120 | Depreciación | Gasto |
| 6130 | Diferencias de caja | Resultado |
| 7100 | Diferencias cambiarias | Resultado |
| 7200 | Otros resultados | Resultado |

FE-031. Plantillas de publicación (importes en base, sin impuesto salvo indicado):

| Evento | Debe | Haber |
|---|---|---|
| Anticipo recibido 200 | Caja/PSP 200 | Anticipos clientes 200 |
| Entrega 500 + impuesto 80 | Clientes 580 | Ventas 500; impuestos 80 |
| Aplicación anticipo 200 | Anticipos 200 | Clientes 200 |
| Cobro restante 380 | Caja/PSP 380 | Clientes 380 |
| Costo entrega 150 | Costo venta 150 | Inventario/proceso 150 |
| Recepción compra 300 | Inventario 300 | Recepciones no facturadas 300 |
| Factura compra 300 + recuperable 48 | Recepciones 300; impuesto recuperable 48 | Proveedores 348 |
| Pago proveedor 348 | Proveedores 348 | Banco 348 |
| Consumo producción 120 | Producción proceso 120 | Inventario 120 |
| Cierre lote 120 | Inventario terminado 120 | Producción proceso 120 |
| Merma anormal 20 | Mermas 20 | Inventario/proceso 20 |
| Captura tarjeta 100 | PSP 100 | Clientes 100 |
| Liquidación neta 97 | Banco 97; comisión 3 | PSP 100 |
| Venta tarjeta regalo 200 | Caja 200 | Tarjetas regalo 200 |
| Canje 80 | Tarjetas regalo 80 | Clientes 80 |
| Propina cobrada 15 | Caja/PSP 15 | Propinas por entregar 15 |
| Entrega propinas 15 | Propinas por entregar 15 | Caja/banco 15 |
| Nota crédito 116 de venta pagada | Devoluciones 100; impuesto 16 | Clientes 116 |
| Reclasificación crédito | Clientes 116 | Reembolsos por pagar 116 |
| Reembolso confirmado | Reembolsos por pagar 116 | Caja/PSP/banco 116 |
| Gasto devengado 90 | Gasto 90 | Obligaciones 90 |
| Pago gasto 90 | Obligaciones 90 | Banco 90 |
| Depreciación 50 | Depreciación 50 | Depreciación acumulada 50 |

La propina de la tabla se contabiliza separadamente; si ya está incluida en la obligación de cliente, acreditar pasivo al reconocer obligación y no repetir al cobro. Una nota de crédito sobre venta no pagada reduce clientes sin generar reembolso. La reclasificación del crédito y la reversión de aplicación deben conciliarse con el sublibro sin duplicar saldo. Los impuestos de anticipos, tarjetas y notas de crédito dependen de política fiscal validada; las plantillas no prescriben momento fiscal legal.

FE-032. Períodos abiertos/cerrados: cierre exige conciliaciones, operaciones pendientes clasificadas y autorización. Correcciones posteriores mediante asiento compensatorio en período abierto con referencia al original; reapertura excepcional con doble aprobación, motivo y nueva versión de reportes. No cambiar fecha para ocultar fraude. Balance de comprobación por cuenta y período; saldo inicial + movimientos = saldo final.

## 5. Caja, pagos, conciliaciones y contracargos

FE-040. Una sesión de caja tiene dispositivo, operador, sucursal, fondo por moneda y apertura/cierre. Efectivo esperado = fondo + efectivo bruto recibido − cambio + entradas − devoluciones − salidas. Si se registra efectivo neto no restar cambio nuevamente. Traspaso caja a banco es movimiento de activo, no gasto. Diferencia = conteo real−esperado. Cierre ciego: operador declara conteo antes de ver esperado cuando política lo exige. Diferencia no se convierte automáticamente en gasto de empleado.

FE-041. Cada pago conserva importe original, moneda, tasa, equivalente base, método, proveedor, referencia, estado y aplicaciones. Estados mínimos: iniciado, autorizado, capturado, fallido, incierto, cancelado; reembolso y liquidación son entidades independientes. Captura parcial permitida según proveedor. Nunca repetir captura incierta sin consulta. No almacenar PAN completo, CVV ni datos de banda.

FE-042. Máximo reembolsable por captura = capturado−reembolsos confirmados−reservas de reembolso pendientes−importes ya revertidos por contracargo, sin contar dos veces la misma reversión. Bloquear transaccionalmente captura y aplicaciones. Devolución comercial y devolución de dinero son eventos diferentes. No reconocer ingreso por devolución fallida; mantener obligación pendiente y alertar.

FE-043. Conciliar por proveedor, cuenta, moneda y referencia. Neto esperado = capturas incluidas−reembolsos−comisiones−retenciones−contracargos+ajustes. Comparar con liquidación real y extracto bancario; diferencia abierta hasta clasificación. Una liquidación puede cubrir múltiples días y sucursales. Asignar comisiones por referencia o regla documentada; evitar duplicar comisión estimada y real. Retenciones recuperables son activo, no gasto automático.

FE-044. Contracargo: registrar disputa, importe retenido y comisión por separado. Si el ingreso sigue válido, reclasificar a cuenta por cobrar/disputa según recuperabilidad; si pérdida definitiva, reconocer pérdida o reversión de ingreso según causa. Recuperación posterior revierte la pérdida o reclasificación correspondiente. Nunca crear reembolso automático adicional.

## 6. Multimoneda

FE-050. FX se expresa como unidades de moneda base por una unidad extranjera. Equivalente base = importe original × tasa. Registrar fuente, instante, tipo (venta, contable, liquidación) y autorización manual. No invertir tasa por error; par inverso se calcula con precisión suficiente. Sin tasa válida bloquear nueva operación extranjera o usar última tasa autorizada dentro de vigencia explícita.

FE-051. Cobro mixto: pedido 300 MXN; 10 USD a 18 MXN/USD = 180 MXN, resto 120 MXN. Caja USD aumenta 10, caja MXN aumenta 120. Cambio en moneda diferente requiere autorización y movimiento explícito en ambas monedas. No sumar 10+120 como efectivo consolidado.

FE-052. Cuenta por cobrar 100 USD reconocida a 18 = 1800 MXN; cobro a 18.50 = 1850; ganancia realizada 50, no venta adicional. Obligación en USD genera pérdida si aumenta tasa al pagar. Revaluación de partidas monetarias abiertas al cierre, si política aprobada, se registra como diferencia no realizada; no modificar valor histórico de inventario por FX posterior. Evitar duplicar diferencia realizada al liquidar partidas revaluadas.

FE-053. Moneda base no se cambia retroactivamente. Migración excepcional requiere período de corte, saldos de apertura, tasa aprobada, auditoría y plan de reportes comparativos. Consolidación de empresas distintas no equivale a sumar sus monedas base.

## 7. Rentabilidad, indicadores y precios

FE-060. Venta neta = ingreso reconocido sin impuestos ni propinas, neto de descuentos y devoluciones reconocidas. Costo de venta = costo histórico atribuible neto de reintegros válidos. Utilidad bruta = venta neta−costo de venta. Margen bruto = utilidad bruta/venta neta ×100 si venta neta >0; de otro modo N/A.

FE-061. Contribución = venta neta−costos variables (incluye costos de venta variables, comisiones, empaque no incluido y otros variables). Utilidad operativa = utilidad bruta−gastos operativos no incluidos en costo de venta. Utilidad antes de impuestos = utilidad operativa + otros ingresos−otros gastos financieros/no operativos. Utilidad neta = resultado antes de impuestos−impuesto sobre utilidad reconocido. Si falta impuesto o gasto relevante, etiquetar resultado como parcial/estimado; no afirmar utilidad neta definitiva. No sumar costo de mano de obra dos veces si fue capitalizado en producción.

FE-062. Margen de contribución % = contribución/venta neta ×100. Punto de equilibrio unidades = techo(costos fijos/contribución unitaria positiva). Punto de equilibrio monetario = costos fijos/ratio de contribución positivo. Mezcla de productos: contribución ponderada por proporciones de unidades, suma pesos=1; si mezcla inestable, mostrar escenario y supuestos. Si contribución <=0, no existe equilibrio finito bajo esos supuestos. Costos fijos incluyen solo gastos no incluidos en contribución.

FE-063. Precio sugerido sin impuesto P = c/(1−m−r), donde c costo variable unitario no proporcional, m margen de contribución objetivo y r comisión proporcional sobre P. Si comisión se cobra sobre total con impuesto t, P=c/(1−m−r×(1+t)); incluir cargo fijo por transacción en c según unidades esperadas. Denominador debe ser positivo. Redondear hacia arriba a incremento comercial y recalcular margen efectivo. No confundir markup=(P−c)/c con margen=(P−c)/P. Precio sugerido no se publica sin autorización.

FE-064. Ticket promedio = venta neta del conjunto de tickets cumplidos elegibles / número de tickets distintos cumplidos. Devoluciones de otros períodos se muestran por separado para no distorsionar cohorte; indicador de período general puede incluirlas con etiqueta explícita. Ventas por hora, canal, categoría y sucursal usan snapshots históricos; categorías actuales no reescriben historia.

FE-065. Rentabilidad por producto: costos directos históricos; gastos comunes asignados por base explícita (ventas, horas, unidades, superficie) en vista analítica separada. Suma asignaciones = gasto total; sin base positiva dejar sin asignar. No crear asientos duplicados por asignación analítica. Rentabilidad de sucursal excluye transferencias internas del consolidado.

FE-066. Indicadores adicionales: food cost %=costo alimentos/venta neta alimentos; labor cost %=mano de obra atribuible/venta neta; prime cost=costo de venta+mano de obra no incluida; merma %=valor merma/valor de insumos disponibles según período; rotación=COGS/inventario promedio; días inventario=días período/rotación positiva. Definir denominadores y mostrar N/A si no positivos. No mezclar costo teórico con real sin etiqueta.

## 8. Flujo de efectivo, obligaciones y presupuestos

FE-070. Flujo directo = cobros y pagos efectivamente liquidados por actividad operativa, inversión y financiación. Caja final = caja inicial + flujo neto + efecto FX sobre efectivo. Transferencias internas entre cuentas de efectivo se eliminan del consolidado. Captura pendiente de liquidación es activo PSP, no banco disponible. Saldo disponible excluye fondos restringidos; reservas para impuestos, propinas y proveedores se muestran aparte, sin descontar dos veces.

FE-071. Cuentas por cobrar/pagar: saldo original + ajustes−aplicaciones netas. Vencimiento por fecha contractual; antigüedad 0–30, 31–60, 61–90, >90 días vencidos y no vencido. Pagos parciales asignados explícitamente o por política FIFO aprobada. Anticipo a proveedor es activo hasta aplicación. Incobrable requiere autorización y asiento; no borrar deuda. Compra de equipo capitalizable no es gasto inmediato; depreciación según vida útil y política aprobada, sin pretender cálculo fiscal.

FE-072. Presupuesto versionado por sucursal, cuenta, período y moneda base. Desviación absoluta = real−presupuesto; % = desviación/abs(presupuesto) si presupuesto distinto de cero. Favorabilidad depende de naturaleza (ingreso mayor favorable, gasto mayor desfavorable). Proyección de caja = saldo inicial + cobros esperados−pagos esperados; separar confirmados de estimados y escenarios. No publicar proyecciones al libro real.

FE-073. Tarjetas regalo y anticipos son pasivos hasta aplicación/cumplimiento. Expiración, saldo no reclamado y reconocimiento de breakage requieren política legal/contable aprobada; no reconocer ingreso automáticamente. Puntos de fidelización no equivalen automáticamente a dinero; si constituyen obligación de desempeño, asignar contraprestación según política contable validada. Cupones reducen ingreso o se financian por tercero según contrato; no duplicar descuento y gasto.

## 9. Impuestos y facturación mexicana

FE-080. Separar motor fiscal versionado de motor contable. Guardar clasificación fiscal, base, tasa/cuota, objeto de impuesto, trasladados, retenciones, moneda y versión por línea. No fijar IVA fronterizo por defecto. Validar con contador y PAC reglas vigentes de CFDI 4.0, anticipos, notas de crédito, complementos de pago, cancelaciones, facturas globales, redondeo y moneda antes de producción.

FE-081. Estados fiscales independientes del pago: pendiente, timbrado, error, cancelación solicitada, cancelado según respuesta del PAC. Reintento idempotente; no duplicar ingreso ni asiento al timbrar. Conservar XML y UUID fiscal con acceso restringido. Impuesto contable devengado y exigibilidad fiscal pueden diferir; sublibro fiscal debe reconciliar ambos. No estimar ISR como porcentaje fijo de ventas.

## 10. Contrato de implementación y datos

FE-090. Usar entidades DA: finance.accounts, journal_entries, journal_lines, expenses, receivables, payables, settlements, settlement_lines, exchange_rates, budgets, budget_lines, accounting_periods; enlazar a sales.orders/payments/refunds y movimientos inventory según claves compuestas tenant. No crear segundo libro independiente en frontend. Propuestas de extensión a aprobar: aplicaciones de obligaciones, líneas de notas de crédito, snapshots de valoración, revisiones de presupuesto, conciliación bancaria, activos fijos, sublibro fiscal y asignaciones analíticas. Si DA carece de campos, abrir cambio de esquema antes de implementar.

FE-091. Contratos conceptuales: quote_order(input) → líneas, bases, impuestos, descuentos, total, version; post_fulfillment(order_id, line_quantities, idempotency_key) → entry_ids, costs; apply_payment(payment_id, allocations, key) → balances; refund_payment(payment_id, amount, reason, key) → refund_id/status; close_cash(session_id, counts, version) → differences; reconcile_settlement(provider_ref, lines, key) → matched/unmatched; close_period(period_id, approval) → snapshot. No son endpoints definitivos; API Specification formalizará tipos y errores.

FE-092. Flujo transaccional: autenticar y verificar permiso/sucursal; validar versión y clave idempotente con hash de payload; bloquear recursos en orden estable; recalcular servidor; validar invariantes; persistir evento, sublibro, asiento y outbox en una transacción; confirmar; devolver resultado persistido. Misma clave y payload retorna resultado anterior; payload distinto conflicto. Reintentar deadlock/serialización de forma acotada. Llamada externa PSP fuera de transacción, con saga, referencia estable y conciliación de estados inciertos.

FE-093. Offline: cotización y efectivo permitidos solo bajo política BR/SS y autorización vigente; marcar provisional, preservar UUID, moneda, tasa y snapshots. No publicar asientos definitivos localmente. Al sincronizar, deduplicar y validar autorización, versión y stock; conflicto no borra efectivo físicamente recibido: registrar incidente y obligación de conciliación. No simular captura bancaria ni inventario confirmado. Reportes separan pendientes de publicados.

FE-094. Seguridad: RLS y autorización por recurso; cajero no accede a costos/márgenes salvo permiso; reembolso, ajuste, reapertura y FX manual requieren permisos y límites aprobados; segregación solicitante/aprobador; auditoría con actor, motivo, antes/después, correlación y fecha. Exportación con filtros, permisos y protección contra fórmulas CSV. No incluir secretos o datos de tarjeta en logs.

## 11. Reportes y consistencia

| Reporte | Fuente autorizada | Control |
|---|---|---|
| Estado de resultados | Asientos publicados | Ingreso y costo conciliados con ventas |
| Balance operativo | Saldos de cuentas | Activo=pasivo+patrimonio incluyendo resultado |
| Flujo efectivo | Movimientos de cuentas efectivo | Inicial+flujo+FX=final |
| Rentabilidad SKU | Snapshots de cumplimiento/costo | Suma coincide con sublibro de ventas |
| Inventario valorizado | Libro de valoración | Saldo conciliado con cuenta inventario |
| Caja | Sesiones y movimientos | Esperado vs conteo por moneda |
| Cuentas pendientes | Obligaciones y aplicaciones | Saldos coinciden con cuentas control |
| Liquidaciones | Capturas, ajustes, extractos | Diferencias clasificadas |
| Presupuesto | Versión aprobada y libro | Mismo período, moneda y alcance |

FE-100. Dashboard, exportación y API deben compartir servicio de métricas, filtros, versión y fecha de corte. Mostrar fecha de actualización, moneda, sucursales, criterio de reconocimiento y pendientes. Agregados materializados son caché reconstruible; nunca fuente de verdad. Recalcular desde eventos publicados sin duplicar. Correcciones generan nueva versión del reporte cerrado. Exportaciones grandes asíncronas y con acceso temporal.

## 12. Casos matemáticos y criterios de aceptación

Todos los importes son MXN salvo indicación. Comparar decimal exacto en puntos de redondeo; cada caso debe convertirse en prueba automatizada. Los resultados son vectores esperados, no evidencia de ejecución del software.

| ID | Entrada / operación | Resultado esperado |
|---|---|---|
| FT-01 | 85 venta neta, costo 25.50 | Bruta 59.50; margen 70% |
| FT-02 | 116 incluido t=.16 | Base 100; impuesto 16 |
| FT-03 | 100 excluido t=.16 | Total 116 |
| FT-04 | 3 líneas iguales, descuento .01 | Una recibe .01 por UUID; suma .01 |
| FT-05 | Bruto 20, descuento 21 | Rechazo |
| FT-06 | 2 kg por 200; consumo 18 g | .10/g; costo 1.80 |
| FT-07 | 1000 g a .10 + 1000 g a .14 | 2000 g; valor 240; promedio .12 |
| FT-08 | Salida 500 g del caso anterior | Costo 60; saldo 1500 g/180 |
| FT-09 | 100 g netos, rendimiento .8 | Consumo bruto 125 g |
| FT-10 | Lote 360, 12 porciones | 30 por porción |
| FT-11 | Lote con rendimiento cero | Bloquear cierre exitoso |
| FT-12 | Transferencia 10 unidades costo 3 | Origen −30; tránsito +30; recepción tránsito −30/destino +30 |
| FT-13 | Cancelación sin consumo | Liberar reserva; costo cero |
| FT-14 | Cancelación tras consumo 25 sin recuperación | Pérdida 25; sin reintegro ficticio |
| FT-15 | Fondo 500, cobros netos 900, retiro 100, devolución 50 | Esperado 1250 |
| FT-16 | Conteo 1240 en FT-15 | Diferencia −10 |
| FT-17 | Cobro bruto 200, cambio 30 | Incremento caja 170 |
| FT-18 | Captura 100, depósito 97 | Comisión 3; PSP saldo cero |
| FT-19 | Captura 500, devolución 150, pendiente 100 | Reembolsable 250 |
| FT-20 | Dos reembolsos simultáneos de 200 sobre saldo 250 | Solo uno aceptado |
| FT-21 | Anticipo 200 sin entrega | Pasivo 200; venta cero |
| FT-22 | Tarjeta regalo 200, canje 80 | Pasivo restante 120 |
| FT-23 | Compra crédito 348 y pago 348 | Proveedores cero; sin duplicar costo |
| FT-24 | Pedido 300; 10 USD a 18 + 120 MXN | Saldo cero |
| FT-25 | Cobro 100 USD a 18.50 de deuda a 18 | Ganancia FX 50 |
| FT-26 | Venta neta 0 | Margen N/A |
| FT-27 | Venta 100, costo 40, comisión 3, gasto fijo asignado 20 | Bruta 60; contribución 57; operativa 37 |
| FT-28 | Fijos 1000, contribución unitaria 30 | Equilibrio 34 unidades |
| FT-29 | Fijos 1000, contribución cero | Sin equilibrio finito |
| FT-30 | c=30, m=.40, r=.10 | Precio 60 |
| FT-31 | c=30, m=.90, r=.10 | Denominador cero; rechazo |
| FT-32 | c=30, m=.40, r=.10, t=.16 | Precio mínimo 61.99 al redondear hacia arriba a centavo |
| FT-33 | Presupuesto gasto 100, real 120 | Desviación +20; desfavorable |
| FT-34 | Presupuesto cero | Desviación porcentual N/A |
| FT-35 | Débitos 100, créditos 99 | Rechazo atómico |
| FT-36 | Mismo evento publicado dos veces | Un asiento |
| FT-37 | Clave idempotente repetida con otro importe | Conflicto |
| FT-38 | Publicación ordinaria en período cerrado | Rechazo |
| FT-39 | Nota crédito 116 sobre venta pagada 116 y reembolso 116 | Obligación y aplicaciones netas cero; saldo cero |
| FT-40 | Venta 100, impuesto 16, propina 10 | Total 126; ingreso 100 |
| FT-41 | Cobro tarjeta 100 no liquidado | PSP 100; banco cero |
| FT-42 | Cajero consulta margen sin permiso | Denegado |
| FT-43 | Tenant A consulta asiento tenant B | Denegado |
| FT-44 | Factura timbrada reintentada | Sin segundo ingreso |
| FT-45 | Venta offline repetida al sincronizar | Un evento y un asiento |
| FT-46 | Compra 100 + impuesto recuperable 16 | Inventario 100; impuesto activo 16 |
| FT-47 | Compra 100 + impuesto no recuperable 16 | Inventario 116 |
| FT-48 | Pago de obligación devengada 90 | Gasto adicional cero |
| FT-49 | Transferencia caja a banco 200 | Flujo consolidado cero |
| FT-50 | Venta 100 y costo 40; devolución revendible completa | Venta neta cero; costo neto cero; inventario +40 |

Pruebas de propiedades: conservación de valor en transferencias, balance de asientos para secuencias aleatorias, suma de asignaciones exacta, no exceder reembolso bajo concurrencia, invariancia frente a reintentos, equivalencia entre reportes con filtros idénticos, rechazo de acceso cruzado, límites numéricos, fechas de cambio horario y reconstrucción desde libro. Ejecutar pruebas unitarias, integración PostgreSQL, concurrencia y E2E; usar datos sintéticos aislados.

## 13. Fases, trazabilidad y puerta de entrega

| Bloque | Dependencia | Evidencia requerida |
|---|---|---|
| Núcleo decimal y cotización | Catálogo, impuestos | FT-01–05, 40 |
| Pagos y caja | POS, permisos | FT-15–24, 39, 41 |
| Valoración y producción | Inventario, recetas | FT-06–14, 46–47, 50 |
| Libro y obligaciones | Base de datos, compras | FT-21–23, 35–38, 48–49 |
| Finanzas y métricas | Libro, costos | FT-25–34 |
| Integraciones y offline | PSP, PAC, sincronización | FT-44–45 |
| Seguridad transversal | SS, RLS | FT-42–43 y pruebas negativas |

La numeración de fases oficial permanece en Master Prompt; esta tabla no la sustituye. FR-01/22/23/24/37 consumen métricas; FR-02–07 originan ventas/caja; FR-08–21 originan precios y costos; FR-25–28 originan promociones/pasivos; FR-29–32 aportan mano de obra y dimensiones; FR-33–36 canales y fiscal; FR-38–42 integraciones, auditoría, plataforma e IA. Contabilidad de suscripción del SaaS separada de la contabilidad de cada tenant. IA solo lectura/recomendación, no publica asientos.

Definition of Done: migraciones revisadas, permisos probados, invariantes en servidor y base, pruebas FT ejecutadas con evidencia, conciliación de escenarios completos, documentación API, observabilidad sin datos sensibles, revisión contable/fiscal, aprobación de parámetros y ausencia de defectos críticos. No declarar completado por UI o datos mock.

## 14. Decisiones pendientes y referencias

- Aprobar plan de cuentas, precisión FX, redondeo fiscal, método de asignación de indirectos, reconocimiento de mermas normales/anormales, política de devoluciones y cierre.
- Aprobar fuentes FX, vigencia offline, límites de aprobación, comisiones reales, proveedores PSP/PAC y tratamiento de contracargos.
- Validar tratamiento fiscal mexicano vigente, impuestos recuperables, anticipos, fidelización, propinas, activos y retenciones con especialista. No se ha realizado certificación fiscal.
- Formalizar extensiones físicas de DA y contratos API; no ejecutar migraciones hasta revisión. No se ha conectado una base real ni ejecutado pruebas del producto.
- Referencias internas: TAVORA_Master_Specification_v1.1.md §7; TAVORA_BUSINESS_RULES_v1.1.md §4–6,12; TAVORA_DATABASE_ARCHITECTURE_v1.1.md §2.5,5–7; TAVORA_SECURITY_SPECIFICATION_v1.1.md §6–9; TAVORA_MASTER_PROMPT_v1.1.md §6,10. Referencias externas para validación futura: SAT (sat.gob.mx), documentación PostgreSQL numeric (postgresql.org/docs/current/datatype-numeric.html), ISO 4217 y documentación contractual de PSP/PAC. No se afirma haber verificado su vigencia en esta versión.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H02/H03/H08: La clave de idempotencia es única por tenant, comando canónico y clave; el sujeto estable (p. ej. dispositivo para sincronización) se incorpora al scope solo cuando el contrato lo exige. El actor de sesión se audita, pero no crea un namespace nuevo para operaciones económicas. Revalidar autorización antes de devolver resultados; si no está autorizado, no revelar su existencia. Hash canónico de ruta, parámetros y payload inmutable, sin tokens ni metadatos de transporte. Igual clave y hash devuelve resultado previo; hash distinto: 409 IDEMPOTENCY_CONFLICT; en curso: 409 OPERATION_IN_PROGRESS. Persistir efectos y resultado atómicamente. Referencias económicas y PSP únicas independientemente del actor; expiración de caché no habilita repetir efectos. Ante estado externo incierto, conciliar antes de reintentar. Validar plan de cuentas, FX, redondeos fiscales y mermas con responsable contable antes de habilitar cada operación afectada. Los cortes mínimos de fases 06–09 comparten el libro definitivo, no un registro paralelo.
