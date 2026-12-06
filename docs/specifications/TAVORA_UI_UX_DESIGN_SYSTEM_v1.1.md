# TAVORA — UI/UX Design System v1.1

**Estado:** especificación normativa propuesta · 2026-12-05 · Documento 08/13

## 00. Autoridad y alcance

Complementa Master Specification, Master Prompt, Database Architecture, Business Rules, Security Specification, Financial Engine y API Specification v1.0. Las reglas de negocio, seguridad y contratos prevalecen sobre decisiones visuales. Una discrepancia bloquea la implementación afectada hasta documentar su resolución. No introducir estados de dominio nuevos desde la interfaz. Los nombres de componentes, rutas de interfaz y tokens de este documento son propuestas de implementación; no son endpoints. Objetivo: experiencia profesional, rápida, accesible, coherente y adaptable a los diez perfiles gastronómicos. No afirmar conformidad WCAG ni rendimiento sin pruebas.

## 01. Dirección de arte

Estética editorial comercial: superficies marfil, verde profundo, acento terracota moderado, líneas finas y espacios ordenados. Evitar gradientes ornamentales, glassmorphism, sombras fuertes, tarjetas anidadas, emojis como iconografía funcional, exceso de cápsulas, ilustraciones de stock y titulares gigantes. El contenido operativo es protagonista. Fotografías reales de productos, opcionales; si faltan, usar un bloque neutro con nombre, no inventar imágenes. Logo provisional: wordmark TAVORA sin ornamentos, isotipo pendiente de aprobación. No sustituirlo por una marca definitiva sin revisión.

### Tokens semánticos

| Token | Claro | Oscuro | Uso |
|---|---|---|---|
| background | #F7F6F2 | #141B17 | Fondo general |
| surface | #FFFFFF | #1D2822 | Paneles |
| surface-muted | #EFEEE8 | #26342C | Agrupación |
| foreground | #202923 | #F1F4F0 | Texto principal |
| muted-foreground | #526057 | #B8C6BD | Texto secundario |
| primary | #23483B | #A8D4BC | Acción principal |
| primary-foreground | #FFFFFF | #142C21 | Texto sobre acción |
| accent | #B66A45 | #E6A985 | Detalle no esencial |
| accent-foreground | #202923 | #202923 | Validar combinación antes de uso |
| border | #D6DBD4 | #46564C | Separadores decorativos |
| control-border | #748178 | #87978D | Límites de controles |
| focus | #235E91 | #A8D4FF | Anillo de foco |
| success | #216345 | #A8D4BC | Confirmado |
| warning | #80500A | #F5CE87 | Requiere atención |
| danger | #A52C32 | #FFB4B7 | Error o riesgo |
| info | #235E91 | #A8D4FF | Información |

No usar terracota como texto pequeño sobre marfil sin verificar contraste. Estados semánticos siempre con texto o icono y no solo color. Fondos de estado claros: éxito #E7F3EB, aviso #FFF1D6, error #FCEBEC, info #E8F1FA; oscuros: #233C2D, #42341D, #49292B, #24394B. Validar todas las parejas, estados hover, foco y deshabilitado. El modo oscuro no invierte fotografías ni códigos QR. Impresión siempre fondo blanco y texto negro.

### Tipografía y geometría

Propuesta: Inter con fallback system-ui, sans-serif; números tabulares en importes, cantidades y tiempos. Cargar localmente si licencia y distribución lo permiten. Escala: 12/16 metadata, 14/20 cuerpo denso, 16/24 cuerpo y formularios, 18/26 subtítulo, 22/30 sección, 28/36 título, 32/40 KPI destacado. POS precio 20/28; KDS tiempo 24/32. Pesos 400, 500, 600, 700. No usar 12 px para instrucciones críticas. Espaciado 4, 8, 12, 16, 20, 24, 32, 40, 48, 64 px. Radios 6 controles, 8 paneles, 12 diálogos; cápsula solo para estados o filtros breves. Sombra discreta únicamente en overlays. Iconos Lucide de 16/20/24 px, con etiqueta accesible. Animación 120–200 ms, respetar prefers-reduced-motion. No animar importes ni retrasar cobros por efectos visuales.

## 02. Implementación de tokens

React, Next.js, TypeScript, Tailwind y componentes accesibles estilo shadcn/ui; verificar versiones al implementar. CSS variables semánticas, no hex dispersos. Tema por atributo data-theme y preferencia del sistema como valor inicial; persistir elección no sensible. Render inicial consistente SSR para evitar destellos. Ejemplo parcial:

```css
:root { --background: #F7F6F2; --foreground: #202923; --surface: #fff; --primary: #23483B; --primary-foreground: #fff; --radius: 8px; --focus: #235E91; }
[data-theme="dark"] { --background: #141B17; --foreground: #F1F4F0; --surface: #1D2822; --primary: #A8D4BC; --primary-foreground: #142C21; --focus: #A8D4FF; }
:focus-visible { outline: 2px solid var(--focus); outline-offset: 3px; }
@media (prefers-reduced-motion: reduce) { *, *::before, *::after { animation-duration: 0.01ms !important; transition-duration: 0.01ms !important; } }
```

Separar `components/ui` (primitivos), `components/patterns` (composiciones), `features/<domain>` (pantallas y flujos), `lib/format`, `lib/i18n`, `styles/tokens.css`. Los componentes de presentación no calculan impuestos, permisos ni saldos. Catálogo de componentes con ejemplos de estados y pruebas visuales; Storybook opcional. No instalar bibliotecas duplicadas para la misma función.

## 03. Layout y navegación

Breakpoints propuestos: 360–639 móvil, 640–1023 tablet, 1024–1279 escritorio compacto, 1280+ escritorio amplio. Soportar reflow a 320 CSS px salvo superficies inherentemente bidimensionales, con alternativa accesible. Administración: sidebar 240 px expandido/64 px compacto; cabecera 56–64 px; contenido padding 16 móvil/24 escritorio; ancho de formularios 720 px y reportes fluidos. Menú móvil en drawer, no replicar toda la navegación en barra inferior. Cabecera: empresa/sucursal, fecha operativa cuando aplique, conexión, notificaciones, perfil. Mostrar alcance de filtros y moneda en cada reporte. Cambiar empresa limpia caché y suscripciones del contexto anterior; si hay operaciones pendientes, preservar cola aislada y advertir antes de salir.

Grupos: Inicio; Operación (POS, pedidos, mesas, reservas, cocina, caja); Catálogo; Inventario y abastecimiento; Finanzas; Clientes y marketing; Personal; Canales digitales; Reportes; Configuración. Superadministración en shell separado con señalización inequívoca. Menú público sin navegación interna. Acceso directo por URL siempre autorizado por servidor; ocultar menú no es seguridad. Mostrar funciones de plan no disponibles con explicación y enlace de gestión solo a quien corresponda. No confundir falta de permiso con falta de suscripción.

## 04. Componentes y contratos de interacción

| Componente | Variantes y comportamiento |
|---|---|
| Button | primary, secondary, ghost, destructive; normal, hover, focus, disabled, pending; 40 px normal, 48–56 POS; evitar doble envío sin perder idempotencia |
| Input/NumberField | etiqueta persistente, ayuda, error asociado; decimal como texto validado; teclado decimal móvil; no coerción silenciosa |
| Select/Combobox | búsqueda, opción vacía explícita, teclado, paginación remota; no seleccionar primer valor automáticamente |
| Checkbox/Radio/Switch | etiqueta y estado accesible; switch solo cambios inmediatos reversibles |
| Dialog/Drawer | foco inicial, retorno de foco, escape salvo operación crítica en curso; no ocultar resultado incierto |
| DataTable | encabezados semánticos, orden, filtros, paginación servidor, selección explícita, columnas autorizadas |
| StatusBadge | texto de estado real, icono opcional, color semántico; no inventar estado de negocio |
| Money/Quantity | moneda/unidad visibles, números tabulares, formato local, precisión según contrato |
| DateRange | zona horaria de sucursal, fecha operativa, intervalo explícito, comparación opcional |
| Toast/InlineAlert | toast para éxito breve; errores accionables persistentes en contexto; no depender de toast para pagos |
| Skeleton/EmptyState | dimensiones estables, mensaje contextual, CTA autorizado; distinguir vacío de error |
| ConfirmAction | resumen, motivo, impacto, aprobación cuando aplique; no pedir confirmación genérica para todo |
| ApprovalDialog | solicitante, aprobador distinto si exigido, alcance, vigencia y resultado; no compartir credenciales |
| SyncIndicator | online, offline, sincronizando, conflicto, rechazo; contador y última sincronización |
| AuditTimeline | actor autorizado, fecha, acción, motivo y referencia; ocultar secretos y datos no permitidos |
| Chart | título, unidad, periodo, leyenda, alternativa tabular y descripción; no usar solo color |
| FileUpload | tipo/tamaño permitidos, progreso, cancelación y resultado de validación; no mostrar URL privada permanente |
| Pagination | cursor opaco, anterior/siguiente, sin total inventado; preservar filtros |

Formularios: validar al salir del campo y al enviar; mostrar resumen de errores con enlaces al campo; preservar borrador si es seguro. No bloquear pegado de contraseñas ni gestores. Errores del servidor prevalecen. Botones destructivos separados de acciones frecuentes. Si hay cambios sin guardar, ofrecer guardar, descartar o continuar editando. Acciones masivas muestran número y alcance exactos; nunca seleccionar implícitamente todas las páginas.

## 05. Identidad, onboarding y roles

Login sobrio: marca, correo, contraseña, mostrar/ocultar, recuperación y MFA según política; sin mensajes que revelen existencia de cuenta. Alta de empresa por pasos: negocio, sucursal, moneda/zona horaria, configuración inicial, invitaciones y revisión. No asumir tasa fiscal por ubicación. Selector de sucursal muestra únicamente asignaciones autorizadas. Roles y permisos: matriz por acción y alcance, permisos efectivos, cambios con confirmación y auditoría. Cajero no recibe costos ni márgenes en payload; KDS no recibe información financiera innecesaria. Sesión expirada: preservar solo borrador permitido, solicitar autenticación, verificar contexto antes de reanudar. PIN local no sustituye identidad central. Soporte temporal muestra banner de alcance y expiración; sin acceso silencioso.

## 06. POS táctil y cobro

Escritorio/tablet horizontal: catálogo flexible 60–65%, carrito 35–40% (mínimo sugerido 320 px); búsqueda y categorías arriba, productos en cuadrícula con nombre, precio y disponibilidad. Carrito persistente con cantidades, variantes, modificadores, notas, descuentos autorizados, subtotal, impuestos, total y CTA de cobro. Tablet vertical/móvil: catálogo y carrito en vistas alternables con resumen fijo y acceso al total; no comprimir dos columnas. Objetivos táctiles mínimos 44 px, preferidos 48–56 px; teclado y escáner sin capturar teclas mientras se edita un campo. No depender de arrastrar. Acceso a pedidos abiertos y mesa/servicio visibles.

Flujo: seleccionar canal/mesa si aplica → agregar producto → elegir variante/modificadores obligatorios → revisar pedido → confirmar según contrato → preparación/entrega y cobro según modalidad. Confirmación reserva inventario, no equivale necesariamente a pago ni ingreso reconocido. El servidor valida precios, disponibilidad y permisos. Ante cambio de precio o stock, mostrar diferencia y pedir revisión; no sustituir artículos automáticamente. En pago dividido, mostrar total, pagos confirmados, pendientes y saldo. Efectivo: recibido, cambio, moneda y tipo de cambio autorizado; tarjeta: estado del proveedor, sin almacenar PAN/CVV. Si timeout, mostrar «Estamos verificando el pago. No vuelvas a cobrar» y consulta de estado. No emitir éxito hasta confirmación; impresión fallida no revierte venta. Ticket copia marcado, reimpresión autorizada. Cancelación y devolución muestran impacto en pago, stock y merma; no restaurar ingredientes consumidos automáticamente.

Atajos propuestos: F2 búsqueda, F4 carrito, F8 cobro, Escape cerrar overlay; configurables y documentados, sin interferir con navegador o tecnología asistiva. Prueba con cajeros reales antes de aprobar.

## 07. KDS, mesas y reservaciones

KDS a pantalla completa: columnas por estado autorizado, tarjetas con folio, canal, mesa, tiempo transcurrido, artículos, modificadores, alergias declaradas y notas. Orden por prioridad y antigüedad según regla; tiempo desde servidor, no reloj local como autoridad. Acciones de avance explícitas, deshacer solo si regla permite. Aviso de retraso con texto e icono, sonido opcional, sin parpadeos. Realtime reconecta y reconcilia snapshot; mostrar última actualización. No mostrar «sin pedidos» si conexión está caída. Estación de cocina filtrada por permiso y asignación.

Mesas: plano con número, capacidad y estado; alternativa lista accesible; selección por teclado y botón para mover/unir cuando autorizado. Diferenciar reservada, ocupada y bloqueada según estado real. Mostrar pedido asociado y responsable sin datos innecesarios. Reservaciones: calendario y lista, zona horaria, capacidad, estado, anticipo y conflictos; confirmar servidor antes de asegurar disponibilidad. No depender de drag-and-drop para cambiar horario.

## 08. Inventario, compras y producción

Tablas densas con búsqueda, filtros por sucursal/almacén, unidad, lote, caducidad y estado. Diferenciar existencia física, reservada, disponible y tránsito; no sumar cantidades de unidades incompatibles. Ajuste: motivo, cantidad, unidad, lote, antes/después y aprobación. Conteo ciego si política lo exige. Receta: editor de ingredientes, rendimiento, unidades, subrecetas y versión; vista de costo solo autorizada; detectar ciclos y conversiones inválidas desde servidor. Producción: orden, insumos previstos/reales, rendimiento, lotes y merma; confirmar consumo una sola vez. Compras: orden, recepción parcial, factura, pago y diferencias separados. Transferencias: origen, destino, despacho, tránsito, recepción y discrepancias; no mostrar como recibido hasta confirmación. Caducidad: fecha, lote y FEFO; bloqueo de lotes vencidos. Merma: motivo, evidencia opcional, costo y aprobación. Historial inmutable con reversión cuando proceda.

## 09. Finanzas y dashboard

Dashboard: periodo y sucursal visibles, KPIs autorizados, comparación con periodo equivalente, ventas por canal, alertas operativas y acceso a detalle. No mostrar variación porcentual cuando base es cero; usar N/A y explicación. Finanzas: estado de resultados, flujo de efectivo, cuentas por cobrar/pagar, conciliación, costos, presupuestos y rentabilidad. Distinguir ventas netas, impuestos, propinas, anticipos, dinero disponible y utilidad. Moneda base y original visibles, tipo de cambio y fecha en detalle; nunca sumar MXN/USD sin conversión. Mostrar fuente, fecha de actualización, filtros y si resultado es provisional. Gráficos de barras con cero como base; series temporales con huecos explícitos; tablas accesibles y exportación autorizada. Valores negativos con signo, no solo rojo. No recalcular fórmulas financieras en UI; consumir resultados del motor central. Exportación asíncrona con estado y descarga temporal.

## 10. Canales digitales, CRM y SaaS

Menú QR móvil: categorías, búsqueda, disponibilidad, variantes, alérgenos declarados, precio final y moneda; imágenes optimizadas, sin login obligatorio para explorar. Carrito público con resumen y validación de disponibilidad al enviar. Mostrar cargos, entrega, impuestos y total antes de confirmar; no prometer hora sin respaldo. Seguimiento público mediante token de alcance limitado, sin exponer datos internos. Delivery: cola, asignación, estado y contacto mínimo; no publicar ubicación de cliente a usuarios no autorizados. CRM: consentimiento, historial permitido, preferencias y derechos de privacidad. Fidelización: saldo, movimientos, vencimiento y canje confirmado; offline no canje global. Promociones: vigencia, condiciones, prioridad y simulación no vinculante. Gift cards: enmascarar códigos y separar saldo de ingreso. SaaS: plan, uso, límites, facturas, renovación y cancelación; no borrar datos por vencimiento. IA: marcar resultados como sugerencias, indicar periodo/fuente, permitir revisión y nunca ejecutar cambios financieros automáticamente.

## 11. Matriz de pantallas y aceptación por módulo

Cada fila exige estados loading, vacío, error, permiso, éxito y offline cuando corresponda; los criterios son adicionales. Rutas propuestas relativas al shell administrativo salvo indicación.

| FR | Pantalla / ruta UI | Acción principal | Aceptación específica |
|---|---|---|---|
| FR-01 | Dashboard | /dashboard | Cambiar periodo | KPIs autorizados y alcance visible |
| FR-02 | POS | /pos | Crear pedido | Carrito persistente y cobro sin duplicación |
| FR-03 | Pedidos | /orders | Consultar y gestionar | Estados de pedido, pago y fiscal separados |
| FR-04 | Mesas | /tables | Abrir mesa | Plano y lista equivalentes |
| FR-05 | Reservaciones | /reservations | Reservar | Conflicto de capacidad visible |
| FR-06 | KDS | /kds | Avanzar preparación | Reconexión sin ocultar pedidos |
| FR-07 | Caja | /cash | Abrir o cerrar turno | Esperado, contado y diferencia separados |
| FR-08 | Productos | /catalog/products | Editar producto | Precio y disponibilidad validados |
| FR-09 | Categorías | /catalog/categories | Ordenar categorías | Alternativa a arrastrar |
| FR-10 | Variantes | /catalog/variants | Configurar variante | Selección obligatoria respetada |
| FR-11 | Modificadores | /catalog/modifiers | Configurar grupo | Mínimo y máximo visibles |
| FR-12 | Recetas | /recipes | Versionar receta | Rendimiento y unidad visibles |
| FR-13 | Subrecetas | /recipes/subrecipes | Editar composición | Ciclo inválido rechazado |
| FR-14 | Inventario | /inventory | Consultar stock | Físico, reservado y disponible separados |
| FR-15 | Almacenes | /warehouses | Gestionar almacén | Alcance por sucursal |
| FR-16 | Producción | /production | Completar lote | Consumo y rendimiento confirmados |
| FR-17 | Caducidades | /inventory/expiry | Revisar lotes | Vencidos no seleccionables |
| FR-18 | Mermas | /inventory/waste | Registrar merma | Motivo obligatorio |
| FR-19 | Proveedores | /suppliers | Editar proveedor | Datos sensibles restringidos |
| FR-20 | Compras | /purchases | Recibir compra | Recepción parcial diferenciada |
| FR-21 | Transferencias | /transfers | Despachar o recibir | Tránsito visible |
| FR-22 | Finanzas | /finance | Consultar resultado | No confundir caja con utilidad |
| FR-23 | Costos | /finance/costs | Analizar costo | Costo histórico preservado |
| FR-24 | Presupuestos | /finance/budgets | Comparar presupuesto | Desviación y periodo explícitos |
| FR-25 | CRM | /customers | Consultar cliente | Consentimiento y acceso restringido |
| FR-26 | Fidelización | /loyalty | Consultar o canjear | Saldo confirmado por servidor |
| FR-27 | Promociones | /promotions | Publicar promoción | Condiciones y vigencia visibles |
| FR-28 | Tarjetas de regalo | /gift-cards | Emitir o canjear | Código enmascarado |
| FR-29 | Empleados | /staff | Gestionar empleado | Revocación sin borrar historial |
| FR-30 | Turnos | /staff/shifts | Registrar turno | Zona horaria y conflictos visibles |
| FR-31 | Roles | /settings/roles | Asignar permisos | Alcance y permisos efectivos |
| FR-32 | Sucursales | /settings/branches | Configurar sucursal | Cambio de contexto seguro |
| FR-33 | Menú digital | /menu-editor y público /m/{slug} | Publicar menú | Vista previa y disponibilidad |
| FR-34 | Pedidos en línea | /online-orders | Aceptar pedido | No confirmar stock sin servidor |
| FR-35 | Delivery | /delivery | Asignar entrega | Datos mínimos y estado real |
| FR-36 | Facturación | /invoices | Solicitar CFDI | Pendiente, timbrado y cancelación separados |
| FR-37 | Reportes | /reports | Exportar | Filtros y moneda en exportación |
| FR-38 | Integraciones | /settings/integrations | Conectar proveedor | Secretos no visibles |
| FR-39 | Configuración | /settings | Guardar cambios | Validación y auditoría |
| FR-40 | Auditoría | /audit | Consultar historial | Sin edición de eventos |
| FR-41 | SaaS | /platform | Gestionar suscripción | Shell y permisos separados |
| FR-42 | IA | /insights | Solicitar análisis | Sugerencias sin ejecución automática |

## 12. Estados de interfaz y recuperación

| Estado | Presentación | Acción |
|---|---|---|
| Carga inicial | Skeleton con aria-busy | Esperar sin bloquear navegación no relacionada |
| Actualización | Indicador discreto, datos anteriores marcados | Evitar salto de layout |
| Vacío real | Mensaje contextual | Crear o limpiar filtros si autorizado |
| 401 | Sesión expirada | Autenticar y verificar contexto |
| 403 | Acción no permitida | Solicitar acceso por canal autorizado |
| 404 | Recurso no disponible | Volver a lista sin revelar existencia ajena |
| 409 | Conflicto de versión/negocio | Comparar, recargar o conciliar |
| 422 | Validación | Corregir campos o regla incumplida |
| 429 | Límite temporal | Respetar Retry-After |
| 503 | Servicio no disponible | Reintentar cuando sea seguro |
| Pago incierto | Alerta persistente | Consultar estado, no repetir cobro |
| Offline | Banner y última sincronización | Solo operaciones autorizadas localmente |
| Conflicto offline | Cola y detalle autorizado | Conciliar sin eliminar evidencia |

No mostrar stack traces, SQL, secretos ni datos de terceros. Incluir requestId copiable para soporte. Mensajes en lenguaje operativo, no códigos aislados. Ejemplo: «No se pudo confirmar el pedido porque cambió la disponibilidad. Revisa los artículos». Los errores de impresora se muestran separados del estado de venta.

## 13. Offline y hardware

PWA con IndexedDB según arquitectura futura; mostrar autorización local restante y dispositivo registrado. Límite provisional 8 horas, efectivo provisional únicamente según reglas aprobadas; sin CFDI, tarjeta no autorizada, cambios de permisos, transferencias ni canje global. Diferenciar guardado local, enviado, confirmado, conflicto y rechazado; mapear a acknowledged/conflict/rejected/pending_dependency del contrato API. Mostrar contador de pendientes por contexto, último éxito y acción de sincronización. No borrar cola al cerrar sesión, cambiar empresa, recibir 410 o actualizar PWA; protegerla y recuperar con autorización. No prometer revocación instantánea offline. No presentar efectivo provisional como ingreso central confirmado. Rechazo conserva expediente y permite conciliación autorizada. Hardware: estado de impresora, terminal, escáner y cajón; diagnóstico y prueba explícita; no anunciar compatibilidad sin certificación. Impresión 58/80 mm propuesta, folio, fecha, moneda, partidas, total, pagos y leyendas según configuración; ticket no sustituye CFDI. No imprimir secretos ni datos de tarjeta completos.

## 14. Accesibilidad, localización y rendimiento

Objetivo WCAG 2.2 AA: contraste texto normal 4.5:1, grande 3:1, controles y gráficos esenciales 3:1; foco visible y no oculto; navegación completa por teclado; landmarks, headings, nombres accesibles y live regions moderadas. Objetivos mínimos 24 CSS px según criterio aplicable, estándar interno 44 px en operación táctil. Alternativas a gestos, arrastre y color. Zoom 200% y reflow 320 CSS px; pruebas con lector de pantalla. Autenticación compatible con gestores y pegado. Evitar anuncios repetitivos de temporizadores KDS. No desactivar zoom. Respetar reducción de movimiento. Formularios con errores identificables y revisión de transacciones financieras.

Idiomas iniciales es-MX y en-US, catálogos de traducción, pluralización, fechas y moneda con Intl, zona horaria IANA de sucursal y fecha operativa explícita. MXN/USD con código cuando exista ambigüedad; decimal de entrada según locale, serialización canónica del API sin float para dinero. No truncar nombres o importes críticos sin acceso al valor completo. Probar expansión de traducciones 30%. No traducir códigos técnicos ni folios. Horario de verano se resuelve con zona configurada, no offset fijo.

Objetivos propuestos de UX web: LCP <=2.5 s, INP <=200 ms, CLS <=0.1 en p75 de visitas elegibles; medir por dispositivo y red. API p95 según Master Specification, KDS p95 <=2 s en conexión estable. Dividir bundles por dominio, imágenes responsivas, virtualización accesible solo cuando necesaria, paginación servidor, evitar polling agresivo. No cachear información privada en CDN ni service worker indiscriminadamente. Medir POS en tablet de gama media y red degradada. No afirmar métricas sin evidencia.

## 15. Pruebas y Definition of Done

| ID | Escenario | Resultado esperado |
|---|---|---|
| UX-01 | Tema claro/oscuro | Contraste validado en estados y componentes |
| UX-02 | Teclado completo | Acciones sin ratón, foco visible |
| UX-03 | Diálogo | Foco contenido y restaurado |
| UX-04 | Zoom y reflow | Sin pérdida de controles a 320 CSS px |
| UX-05 | Lector de pantalla | Etiquetas, errores y estados anunciados |
| UX-06 | POS táctil | Objetivos >=44 px y total visible |
| UX-07 | Doble clic cobro | Una operación lógica, estado coherente |
| UX-08 | Timeout de tarjeta | No invita a repetir cobro |
| UX-09 | Impresora desconectada | Venta confirmada permanece |
| UX-10 | Stock concurrente | Conflicto visible, revisión requerida |
| UX-11 | Cambio de precio | Diferencia visible antes de confirmar |
| UX-12 | Cajero sin permiso | Costos ausentes de UI y respuesta |
| UX-13 | Cambio de tenant | Sin datos residuales ni cola mezclada |
| UX-14 | Offline permitido | Venta provisional claramente marcada |
| UX-15 | Offline expirado | Bloqueo y explicación |
| UX-16 | Cursor expirado | Snapshot nuevo sin borrar pendientes |
| UX-17 | KDS desconectado | Última actualización y alerta visibles |
| UX-18 | Mesa sin arrastre | Gestión equivalente por teclado |
| UX-19 | Reserva concurrente | No promete disponibilidad falsa |
| UX-20 | Receta inválida | Error asociado y borrador preservado |
| UX-21 | Transferencia parcial | Cantidades y tránsito diferenciados |
| UX-22 | Reporte multimoneda | Código y conversión visibles |
| UX-23 | Base comparativa cero | N/A en lugar de infinito |
| UX-24 | Exportación | Estado asíncrono y alcance correcto |
| UX-25 | Menú QR móvil | Total y condiciones antes de confirmar |
| UX-26 | CFDI pendiente | No muestra timbrado falso |
| UX-27 | Plan vencido | Datos conservados y explicación |
| UX-28 | IA | Sugerencia marcada, sin acción automática |
| UX-29 | Traducción extensa | Sin recorte de controles críticos |
| UX-30 | Movimiento reducido | Animaciones no esenciales eliminadas |
| UX-31 | Error 429 | Respeta tiempo de reintento |
| UX-32 | Cierre de caja | Diferencia y aprobación visibles |
| UX-33 | Devolución | Importe máximo confirmado por servidor |
| UX-34 | Sesión expirada | Reautenticación sin fuga de contexto |
| UX-35 | Rendimiento | Evidencia de métricas en dispositivos objetivo |

Pruebas unitarias de formatos y componentes; integración con contratos reales; E2E de flujos críticos con Playwright propuesto; axe como apoyo, revisión manual obligatoria; regresión visual claro/oscuro en 360, 768, 1024, 1440 px; pruebas de impresión y dispositivos reales. Usar fixtures sintéticos únicamente en pruebas, nunca como sustituto de funcionalidad. DoD: pantalla conectada a API real de entorno de prueba, autorización verificada, estados completos, traducciones, accesibilidad, pruebas aprobadas, evidencia y revisión de diseño. Registrar defectos y bloquear lanzamiento ante fallos críticos.

## 16. Entregables y decisiones pendientes

Fase 01: tokens, shell, componentes y catálogo; fases 03–22: pantallas por dominio según roadmap maestro; fase 21: offline/hardware; fase 23: auditoría accesibilidad, rendimiento y seguridad; fase 24: piloto con usuarios reales. Cada fase conserva trazabilidad FR, contrato API, regla de negocio y prueba UX. Entregables posteriores: biblioteca React, prototipos de alta fidelidad, catálogo de componentes, archivos de traducción, pruebas visuales y manual operativo. No se consideran creados por este documento.

Decisiones propuestas sin aprobación: Inter, escala tipográfica, tokens oscuros, breakpoints, rutas UI, atajos, dimensiones de POS y objetivos Core Web Vitals. Mantener paleta original de Master Specification; logo final, fotografías, densidad, hardware y pruebas de contraste quedan pendientes. Validar con cajeros, gerentes, cocina y usuarios con discapacidad. No se han ejecutado pruebas ni creado pantallas funcionales. Referencias para validar durante implementación: https://www.w3.org/TR/WCAG22/ ; https://www.w3.org/WAI/ARIA/apg/ ; https://web.dev/vitals/ ; https://ui.shadcn.com/ . No se ha verificado en línea la versión vigente de estas referencias en esta entrega.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H13: paleta, tipografía, logo y atajos son propuestas; validar contraste WCAG 2.2 AA, teclado, lectores de pantalla, cajeros y hardware antes de certificar. No representar operaciones provisionales como definitivas.
