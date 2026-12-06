# TAVORA — Development Roadmap v1.1

**Documento 11/13 · 5 de diciembre de 2026 · Estado: propuesta normativa pendiente de aprobación**

## 00. Autoridad y alcance
Este roadmap operacionaliza la Master Specification §19 y el Master Prompt §3 sin cambiar su numeración. Los 13 documentos maestros son referencias de diseño, no evidencia de implementación. En caso de conflicto, registrar un ADR y obtener aprobación; no cambiar una regla financiera, fiscal o de seguridad por conveniencia. Las fases son puertas de entrega, no fechas prometidas. Ningún despliegue, cobro real o modificación de producción queda autorizado por este documento.

## 01. Estrategia y versiones comerciales
- Fundación: 00–05. Sin ventas reales.
- Núcleo operativo: 06–13. POS, caja, cocina, inventario y finanzas en ambientes de prueba.
- Expansión: 14–20. CRM, personal, canales, fiscal, reportes y SaaS.
- Certificación: 21–25. Offline, IA, hardening, piloto y lanzamiento.

El MVP comercial conserva el alcance de MS §19: 00–07, 09–13, reportes básicos, offline mínimo y seguridad aprobada. Requiere piloto y autorización de lanzamiento específicos aunque se difieran módulos posteriores. Para restaurante se agrega fase 08; para panadería la producción de fase 11 es indispensable. Si se requieren CFDI, pagos electrónicos o suscripciones para operar legal o comercialmente, sus capacidades deben adelantarse y certificarse antes de cobrar. No confundir un MVP interno con uno comercial. La V1 completa exige los 42 FR verificados y fases 00–25 aprobadas; funcionalidades no certificadas quedan deshabilitadas mediante controles de servidor. Versiones posteriores: integraciones adicionales, LAN offline y optimizaciones solo mediante cambio aprobado.

## 02. Dependencias y ruta de ejecución
La secuencia canónica es 00→01→02→03→04→05→06→07→08→09→10→11→12→13→14→15→16→17→18→19→20→21→22→23→24→25. Las dependencias de la tabla son mínimas de dominio, no autorización automática de paralelismo. Cualquier trabajo paralelo requiere interfaces congeladas, responsables y pruebas de integración. Auditoría FR-40, configuración FR-39, idempotencia, contratos offline y seguridad empiezan en la primera fase que los necesite. Fase 06 necesita reserva de stock mínima; fase 07 necesita registro financiero mínimo; fase 09 necesita consumo mínimo. Estos cortes verticales se amplían en 10–13 sin duplicar libros ni reescribir historia. La ruta crítica temporal no puede calcularse sin estimaciones y capacidad del equipo.

## 03. Matriz maestra
| Fase | Entrega | Dependencias mínimas | FR principales | Puerta específica |
|---|---|---|---|---|
| 00 | Gobierno y alcance | — | — | Alcance aprobado y bloqueos críticos identificados |
| 01 | Fundación del repositorio | 00 | — | Instalación limpia y pipeline verde |
| 02 | Persistencia y aislamiento | 01 | — | AT-X01 y migración reproducible |
| 03 | Identidad y autorización | 02 | 31 | AT-X12 y revocación comprobada |
| 04 | Empresas y sucursales | 03 | 32,39 | Alta completa sin fuga entre empresas |
| 05 | Catálogo | 04 | 08,09,10,11 | AT-08 a AT-11 |
| 06 | POS y pedidos | 05 | 02,03 | AT-X02/18; no habilitar producción sin stock y pagos |
| 07 | Caja y pagos | 06 | 07 | AT-X03/05/07/09 |
| 08 | Mesas y reservaciones | 06 | 04,05 | AT-04/05 y concurrencia |
| 09 | Cocina KDS | 06 | 06 | AT-X14 |
| 10 | Inventario | 06,09 | 14,15,17 | AT-X04/15 |
| 11 | Recetas y producción | 10 | 12,13,16,18 | AT-X08 y conciliación de cantidades |
| 12 | Compras y transferencias | 10,11 | 19,20,21 | Recepción parcial y conservación de valor |
| 13 | Finanzas | 07,11,12 | 22,23,24 | Asientos balanceados y conciliación exacta |
| 14 | CRM y fidelización | 07,13 | 25,26,27,28 | AT-X11 |
| 15 | Personal y turnos | 03,04 | 29,30 | AT-29/30 y revocación |
| 16 | Menú QR y tienda | 05,06,07 | 33,34 | Pedido público validado sin exposición privada |
| 17 | Delivery | 16 | 35 | AT-35 y trazabilidad |
| 18 | Fiscal e integraciones | 07,13 | 36,38 | AT-X17 y sandbox aprobado |
| 19 | Dashboard y reportes | 13 | 01,37 | AT-X16 |
| 20 | SaaS y suscripciones | 04,07 | 41 | Derechos y vencimientos verificados |
| 21 | Offline y hardware | 07,09,10,11,13 | — | AT-X06/13 y pruebas físicas |
| 22 | IA asistida | 13,19 | 42 | AT-42 y evaluación de seguridad |
| 23 | Hardening | 01–22 | 40 | SEC/NFR verificados con evidencia |
| 24 | Piloto | 23 | — | AT-X10 y aceptación comercial |
| 25 | Producción | 24 | — | Go/no-go firmado y monitoreo activo |

## 04. Plan de trabajo por fase

### Fase 00 — Gobierno y alcance

**Entrada:** dependencias — verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** —.

- RD-00.01: Inventariar los 13 documentos y sus versiones.
- RD-00.02: Resolver contradicciones de estados, nombres y contratos.
- RD-00.03: Aprobar ADR de proveedor, fiscalidad, moneda y alcance.
- RD-00.04: Definir perfiles piloto y responsables.

**Entregables:** Registro de decisiones y matriz de requisitos; pruebas, documentación y registro de decisiones. **Salida:** Alcance aprobado y bloqueos críticos identificados. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 01 — Fundación del repositorio

**Entrada:** dependencias 00 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** —.

- RD-01.01: Crear monorepo y lockfile.
- RD-01.02: Configurar TypeScript estricto, lint y build.
- RD-01.03: Crear contratos de error, dinero y eventos.
- RD-01.04: Configurar CI, tokens UI y pruebas smoke.

**Entregables:** Repositorio reproducible y CI; pruebas, documentación y registro de decisiones. **Salida:** Instalación limpia y pipeline verde. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 02 — Persistencia y aislamiento

**Entrada:** dependencias 01 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** —.

- RD-02.01: Diseñar migraciones por dominio.
- RD-02.02: Crear tenants, membresías y claves compuestas.
- RD-02.03: Implementar políticas RLS y permisos mínimos.
- RD-02.04: Probar dos empresas y restauración local.

**Entregables:** Migraciones SQL y pruebas de aislamiento; pruebas, documentación y registro de decisiones. **Salida:** AT-X01 y migración reproducible. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 03 — Identidad y autorización

**Entrada:** dependencias 02 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 31.

- RD-03.01: Implementar login, recuperación y sesiones.
- RD-03.02: Crear roles, permisos y alcance por sucursal.
- RD-03.03: Implementar revocación y MFA según política.
- RD-03.04: Probar accesos negativos y auditoría.

**Entregables:** Auth y matriz de permisos; pruebas, documentación y registro de decisiones. **Salida:** AT-X12 y revocación comprobada. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 04 — Empresas y sucursales

**Entrada:** dependencias 03 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 32,39.

- RD-04.01: Crear onboarding transaccional.
- RD-04.02: Configurar moneda, zona horaria y día operativo.
- RD-04.03: Implementar selector de empresa y sucursal.
- RD-04.04: Auditar cambios de configuración.

**Entregables:** Onboarding y configuración; pruebas, documentación y registro de decisiones. **Salida:** Alta completa sin fuga entre empresas. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 05 — Catálogo

**Entrada:** dependencias 04 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 08,09,10,11.

- RD-05.01: Crear productos, categorías y variantes.
- RD-05.02: Configurar modificadores y restricciones.
- RD-05.03: Versionar precios y disponibilidad.
- RD-05.04: Validar publicación y archivado.

**Entregables:** Catálogo y contratos de precios; pruebas, documentación y registro de decisiones. **Salida:** AT-08 a AT-11. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 06 — POS y pedidos

**Entrada:** dependencias 05 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 02,03.

- RD-06.01: Crear carrito y cálculo central de totales.
- RD-06.02: Implementar estados y snapshots de pedido.
- RD-06.03: Implementar confirmación idempotente y reserva mínima de stock.
- RD-06.04: Construir POS táctil y recuperación de errores.

**Entregables:** POS integrado y pedidos persistentes; pruebas, documentación y registro de decisiones. **Salida:** AT-X02/18; no habilitar producción sin stock y pagos. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 07 — Caja y pagos

**Entrada:** dependencias 06 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 07.

- RD-07.01: Abrir turnos y registrar movimientos.
- RD-07.02: Implementar efectivo y adaptador de pagos.
- RD-07.03: Gestionar devoluciones y estados inciertos.
- RD-07.04: Conciliar cierres y asientos mínimos.

**Entregables:** Caja, pagos y devoluciones; pruebas, documentación y registro de decisiones. **Salida:** AT-X03/05/07/09. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 08 — Mesas y reservaciones

**Entrada:** dependencias 06 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 04,05.

- RD-08.01: Crear zonas y mesas.
- RD-08.02: Gestionar ocupación y traslado.
- RD-08.03: Implementar reservas con control de solapamiento.
- RD-08.04: Probar concurrencia y cancelaciones.

**Entregables:** Plano de mesas y agenda; pruebas, documentación y registro de decisiones. **Salida:** AT-04/05 y concurrencia. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 09 — Cocina KDS

**Entrada:** dependencias 06 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 06.

- RD-09.01: Configurar estaciones y enrutamiento.
- RD-09.02: Emitir tickets desde outbox.
- RD-09.03: Registrar preparación y consumo mínimo.
- RD-09.04: Recuperar eventos perdidos y medir latencia.

**Entregables:** KDS y eventos de preparación; pruebas, documentación y registro de decisiones. **Salida:** AT-X14. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 10 — Inventario

**Entrada:** dependencias 06,09 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 14,15,17.

- RD-10.01: Crear almacenes, lotes y unidades.
- RD-10.02: Implementar reservas y movimientos.
- RD-10.03: Aplicar FEFO físico y costo promedio.
- RD-10.04: Conciliar existencias y caducidad.

**Entregables:** Libro de inventario y saldos; pruebas, documentación y registro de decisiones. **Salida:** AT-X04/15. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 11 — Recetas y producción

**Entrada:** dependencias 10 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 12,13,16,18.

- RD-11.01: Versionar recetas y subrecetas sin ciclos.
- RD-11.02: Calcular rendimientos y costos.
- RD-11.03: Registrar producción y merma.
- RD-11.04: Evitar consumo doble de ingredientes.

**Entregables:** Motor de recetas y producción; pruebas, documentación y registro de decisiones. **Salida:** AT-X08 y conciliación de cantidades. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 12 — Compras y transferencias

**Entrada:** dependencias 10,11 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 19,20,21.

- RD-12.01: Crear proveedores y órdenes de compra.
- RD-12.02: Registrar recepciones parciales y diferencias.
- RD-12.03: Controlar mercancía en tránsito.
- RD-12.04: Conciliar costos y cuentas por pagar.

**Entregables:** Compras y transferencias auditables; pruebas, documentación y registro de decisiones. **Salida:** Recepción parcial y conservación de valor. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 13 — Finanzas

**Entrada:** dependencias 07,11,12 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 22,23,24.

- RD-13.01: Completar libro de partida doble.
- RD-13.02: Implementar costos, gastos y presupuestos.
- RD-13.03: Conciliar pagos, inventario y moneda.
- RD-13.04: Construir estados financieros y pruebas de redondeo.

**Entregables:** Motor financiero y reportes base; pruebas, documentación y registro de decisiones. **Salida:** Asientos balanceados y conciliación exacta. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 14 — CRM y fidelización

**Entrada:** dependencias 07,13 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 25,26,27,28.

- RD-14.01: Crear clientes y consentimientos.
- RD-14.02: Implementar puntos y promociones.
- RD-14.03: Registrar tarjetas de regalo como pasivo.
- RD-14.04: Probar redenciones simultáneas y reversos.

**Entregables:** CRM y saldos de fidelidad; pruebas, documentación y registro de decisiones. **Salida:** AT-X11. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 15 — Personal y turnos

**Entrada:** dependencias 03,04 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 29,30.

- RD-15.01: Crear expedientes con acceso restringido.
- RD-15.02: Gestionar horarios y asistencia.
- RD-15.03: Separar turnos laborales y caja.
- RD-15.04: Probar baja y privacidad.

**Entregables:** Personal y turnos; pruebas, documentación y registro de decisiones. **Salida:** AT-29/30 y revocación. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 16 — Menú QR y tienda

**Entrada:** dependencias 05,06,07 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 33,34.

- RD-16.01: Publicar catálogo autorizado.
- RD-16.02: Crear sesiones públicas de pedido.
- RD-16.03: Validar precios y disponibilidad en servidor.
- RD-16.04: Proteger tokens y limitar abuso.

**Entregables:** Canales públicos de pedido; pruebas, documentación y registro de decisiones. **Salida:** Pedido público validado sin exposición privada. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 17 — Delivery

**Entrada:** dependencias 16 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 35.

- RD-17.01: Definir zonas, tarifas y asignación.
- RD-17.02: Implementar estados de entrega.
- RD-17.03: Proteger datos de dirección.
- RD-17.04: Conciliar cobros y cancelaciones.

**Entregables:** Flujo de entrega; pruebas, documentación y registro de decisiones. **Salida:** AT-35 y trazabilidad. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 18 — Fiscal e integraciones

**Entrada:** dependencias 07,13 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 36,38.

- RD-18.01: Seleccionar PAC y proveedores aprobados.
- RD-18.02: Implementar adaptadores y webhooks.
- RD-18.03: Gestionar emisión, cancelación y estados inciertos.
- RD-18.04: Probar sandbox y conciliación.

**Entregables:** Integraciones fiscales y externas; pruebas, documentación y registro de decisiones. **Salida:** AT-X17 y sandbox aprobado. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 19 — Dashboard y reportes

**Entrada:** dependencias 13 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 01,37.

- RD-19.01: Definir métricas y fuentes canónicas.
- RD-19.02: Crear filtros por sucursal, moneda y fecha.
- RD-19.03: Implementar exportaciones asíncronas.
- RD-19.04: Conciliar cada total con libros de origen.

**Entregables:** Dashboard y reportes; pruebas, documentación y registro de decisiones. **Salida:** AT-X16. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 20 — SaaS y suscripciones

**Entrada:** dependencias 04,07 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 41.

- RD-20.01: Configurar planes y derechos.
- RD-20.02: Implementar suscripciones y eventos de facturación.
- RD-20.03: Aplicar límites en servidor.
- RD-20.04: Gestionar vencimientos y soporte temporal.

**Entregables:** Administración SaaS; pruebas, documentación y registro de decisiones. **Salida:** Derechos y vencimientos verificados. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 21 — Offline y hardware

**Entrada:** dependencias 07,09,10,11,13 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** —.

- RD-21.01: Implementar autorización offline y snapshots.
- RD-21.02: Persistir cola y sincronización idempotente.
- RD-21.03: Resolver conflictos sin borrar efectivo recibido.
- RD-21.04: Probar impresoras, apagones y actualizaciones.

**Entregables:** PWA offline y matriz de hardware; pruebas, documentación y registro de decisiones. **Salida:** AT-X06/13 y pruebas físicas. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 22 — IA asistida

**Entrada:** dependencias 13,19 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 42.

- RD-22.01: Definir casos de uso de lectura.
- RD-22.02: Filtrar datos por permisos y tenant.
- RD-22.03: Validar salidas y límites de consumo.
- RD-22.04: Evaluar errores y desactivar sin afectar POS.

**Entregables:** Asistente aislado; pruebas, documentación y registro de decisiones. **Salida:** AT-42 y evaluación de seguridad. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 23 — Hardening

**Entrada:** dependencias 01–22 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** 40.

- RD-23.01: Completar auditoría transversal.
- RD-23.02: Ejecutar pruebas de seguridad y carga.
- RD-23.03: Verificar restauración y observabilidad.
- RD-23.04: Resolver defectos críticos y altos.

**Entregables:** Informe de certificación interna; pruebas, documentación y registro de decisiones. **Salida:** SEC/NFR verificados con evidencia. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 24 — Piloto

**Entrada:** dependencias 23 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** —.

- RD-24.01: Seleccionar negocios y perfiles.
- RD-24.02: Capacitar y migrar datos autorizados.
- RD-24.03: Conciliar jornadas reales y registrar incidentes.
- RD-24.04: Obtener aceptación y plan de soporte.

**Entregables:** Informe piloto y acta de aceptación; pruebas, documentación y registro de decisiones. **Salida:** AT-X10 y aceptación comercial. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

### Fase 25 — Producción

**Entrada:** dependencias 24 verificadas cuando correspondan; alcance y contratos aprobados; repositorio inspeccionado. **FR:** —.

- RD-25.01: Validar respaldo y plan de reversión.
- RD-25.02: Ejecutar checklist de lanzamiento.
- RD-25.03: Obtener autorización humana y desplegar gradualmente.
- RD-25.04: Monitorear y revisar conciliación.

**Entregables:** Release y runbooks; pruebas, documentación y registro de decisiones. **Salida:** Go/no-go firmado y monitoreo activo. Aplicar además los controles comunes de §06 y las pruebas de Testing Specification §13. No marcar verificado si falta evidencia.

## 05. Estructura del repositorio y propiedad
| Ruta propuesta | Responsabilidad | Fase inicial |
|---|---|---|
| apps/web | Next.js, UI, API y adaptadores HTTP | 01 |
| apps/worker | Outbox, trabajos y reintentos | 01/06 |
| packages/domain | Casos de uso, reglas y cálculos puros | 01 |
| packages/contracts | Zod, tipos, eventos y OpenAPI | 01 |
| packages/database | Repositorios, transacciones y tipos generados | 02 |
| packages/ui | Tokens y componentes accesibles | 01 |
| packages/integrations | Adaptadores de proveedores | 07 |
| packages/offline | Cola, persistencia y reconciliación | 06/21 |
| supabase/migrations | Migraciones versionadas si se aprueba proveedor | 02 |
| tests | Fixtures, integración, E2E y carga | 01 |
| docs/adr | Decisiones aprobadas | 00 |
| docs/progress | Evidencia y continuidad | 00 |

El dominio no depende de React ni HTTP. Cada módulo debe declarar dependencias permitidas y exportaciones públicas. Evitar acceso directo a tablas desde componentes. Las rutas son propuestas alineadas con Master Prompt; conservar convenciones existentes si el repositorio ya existe y documentar diferencias. No crear carpetas vacías para simular avance.

## 06. Puertas comunes de calidad
Entrada: confirmar commit base, estado de Git, alcance, FR/AT/BR/SEC/NFR aplicables, decisiones aprobadas y datos de prueba. Salida: instalación reproducible, lint, typecheck, build, pruebas positivas y negativas, revisión de permisos, transacciones y auditoría; migraciones ensayadas cuando correspondan; pruebas de regresión de dependencias; documentación y evidencia por commit. Aplicar objetivos de cobertura propuestos por Testing Specification (80% general y 90% ramas críticas) una vez aprobados; nunca sustituir pruebas de invariantes por cobertura. No permitir S0/S1 abiertos, vulnerabilidades críticas/altas sin resolver, secretos, datos ficticios en producción ni botones sin función. S2 requiere excepción aprobada con fecha de vencimiento; S3 se registra. Un test omitido no cuenta como aprobado.

## 07. Migraciones y contratos
Fase 02 crea infraestructura y aislamiento; 03–05 agregan identidad, configuración y catálogo; 06–09 agregan pedidos, caja, mesas y cocina; 10–12 completan stock y compras; 13 agrega libro y presupuestos; 14–20 extienden dominios; 21 agrega soporte de sincronización; 22–23 completan IA y auditoría. Este orden es de entrega, no sustituye las diez etapas de Database Architecture §9. Cada cambio usa migración versionada, pruebas de instalación limpia y actualización desde versión anterior, revisión de locks, backfill idempotente y plan de recuperación. Aplicar expand/contract para cambios incompatibles. Nunca ejecutar migraciones destructivas en producción sin respaldo, ensayo y aprobación. Generar OpenAPI integral y validar contratos por cada endpoint antes de exponerlo; el catálogo Markdown anterior no es suficiente. Cambios incompatibles requieren versión nueva o transición documentada.

## 08. Trazabilidad y progreso
Cada ticket RD-NN.NN enlaza FR, AT, reglas BR, controles SEC, contratos API, tablas y pruebas aplicables. Mantener estados proposed, approved, implementing, verified, deferred; añadir blocked como indicador operativo sin sustituir el estado normativo. Registro mínimo: ID, fase, responsable, dependencias, alcance, criterios, commit, pruebas ejecutadas, resultados, riesgos y fecha. Un requisito diferido necesita aprobación, motivo y fecha de revisión. El avance funcional se calcula como FR verificados / 42; avance de fases como fases aprobadas / 26; avance de tareas como tareas verificadas / tareas aprobadas. No combinar porcentajes ni equiparar documentos redactados con software. Los denominadores cambian solo con control de alcance.

## 09. Protocolo para agentes
Antes de cada sesión leer Master Prompt, MS y anexos aplicables. Inspeccionar cambios locales sin revertirlos. Planificar una fase o subfase, identificar riesgos y pedir decisiones críticas. Implementar un corte vertical con pruebas; revisar diff y registrar evidencia. Si una dependencia no existe, proponer el mínimo requerido y no inventar resultados. No avanzar automáticamente a la fase siguiente. Al terminar reportar archivos, comandos, resultados, pruebas omitidas, bloqueos y siguiente tarea. Guardar continuidad en docs/progress con commit base y estado de migraciones. No almacenar secretos en reportes.

Plantilla de inicio:
```text
Lee TAVORA_MASTER_PROMPT_v1.1.md, TAVORA_Master_Specification_v1.1.md y TAVORA_DEVELOPMENT_ROADMAP_v1.1.md.
MODO=PLAN
FASE=NN
ALCANCE=RD-NN.XX
AUTORIZACIONES=solo desarrollo local
Inspecciona el repositorio, verifica dependencias, identifica anexos aplicables y presenta plan con pruebas y criterios de salida. No despliegues ni declares verificado sin evidencia.
```
Después de aprobación usar MODO=IMPLEMENTAR. Para fallos usar AUDITAR y REPARAR según Master Prompt. Para retomar, indicar fase y commit del último reporte; verificar el estado real antes de continuar.

## 10. Riesgos y bloqueadores
| Riesgo | Prevención | Responsable propuesto | Puerta |
|---|---|---|---|
| Fuga multiempresa | RLS, claves compuestas y pruebas negativas | Seguridad/datos | 02 y cada fase |
| Doble cobro | Idempotencia, conciliación y estado incierto | Pagos | 07 |
| Stock inconsistente | Reservas, locks y libro de movimientos | Inventario | 06/10 |
| Error financiero | Decimal exacto y oráculos independientes | Finanzas | 07/13 |
| Pérdida offline | Cola durable, reconciliación y pruebas de apagón | Offline | 21 |
| Dependencia fiscal no aprobada | Sandbox y revisión profesional | Fiscal | 18 |
| Hardware incompatible | Matriz física por dispositivo | QA | 21 |
| Costos de infraestructura | Medición y presupuestos de carga | Operación | 23 |
| Migración irreversible | Ensayo, respaldo y expand/contract | Datos | Cada cambio |
| Alcance excesivo | MVP acotado y control de cambios | Producto | 00/24 |
| IA con datos sensibles | Permisos, evaluación y apagado independiente | Seguridad | 22 |

Escalar bloqueos de dinero, seguridad, cumplimiento o integridad antes de implementar la parte afectada. Continuar solo tareas independientes. Los responsables son funciones, no personas asignadas.

## 11. Planificación y estimaciones
No hay equipo, presupuesto, disponibilidad ni repositorio confirmado en esta entrega. Estimar cada tarea con alcance, incertidumbre, dependencias y esfuerzo de revisión/pruebas; registrar rango optimista, probable y pesimista. Reestimar al cerrar cada fase con velocidad observada. Separar espera de proveedores, hardware y aprobaciones del esfuerzo de ingeniería. No comprometer fecha comercial hasta contar con capacidad, piloto y ruta crítica calculada. Reservar capacidad para defectos, seguridad y soporte sin reducir criterios de salida.

## 12. Lanzamiento y operación
Preparar ambientes aislados de desarrollo, pruebas, staging y producción; datos sintéticos fuera de producción. Pilotar con negocios autorizados, capacitación y conciliación diaria. Verificar restauración y objetivos propuestos RPO 15 min/RTO 4 h; medir SLO 99.9% y latencias de MS §16. El go/no-go exige aprobación de producto, ingeniería, seguridad y operación, además de validación fiscal cuando aplique. Desplegar por cohortes, observar errores, pagos inciertos, colas y stock; detener expansión si hay incidentes críticos. Revertir código compatible con esquema y conservar registros económicos; nunca borrar ventas para restaurar. El Deployment Guide pendiente detallará comandos, proveedores y runbooks.

## 13. Registro de decisiones pendientes
Proveedor y plan de base de datos; alojamiento y costos; PAC y procesadores de pago; reglas fiscales y privacidad; límites offline y hardware; catálogo de cuentas y redondeo; marca definitiva; precios y planes; perfiles piloto; equipo y calendario. Antes de cada fase identificar cuáles son bloqueantes. La aprobación de este roadmap no equivale a aprobar automáticamente estos parámetros.

## 14. Referencias y entrega
- `TAVORA_API_SPECIFICATION_v1.1.md`
- `TAVORA_BUSINESS_RULES_v1.1.md`
- `TAVORA_DATABASE_ARCHITECTURE_v1.1.md`
- `TAVORA_FINANCIAL_ENGINE_v1.1.md`
- `TAVORA_MASTER_PROMPT_v1.1.md`
- `TAVORA_Master_Specification_v1.1.md`
- `TAVORA_OFFLINE_ARCHITECTURE_v1.1.md`
- `TAVORA_SECURITY_SPECIFICATION_v1.1.md`
- `TAVORA_TESTING_SPECIFICATION_v1.1.md`
- `TAVORA_UI_UX_DESIGN_SYSTEM_v1.1.md`

Pendientes documentales: DEPLOYMENT_GUIDE v1.0 y AGENTS.md. Pendientes técnicos: SQL ejecutable, OpenAPI integral, implementación, pruebas y certificaciones. Este documento no modifica repositorios ni infraestructura.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H01/H03/H10: inventariar 13 documentos. En fase 01 diseñar contratos de reserva, consumo, costo, asiento y conciliación; en 06 implementar los mínimos necesarios antes de confirmar/cumplir, en 07 antes de cobrar, en 09 antes de preparar. Ampliar en 10–13 sin duplicar libros. MVP comercial requiere puertas equivalentes de reportes, offline y seguridad (19/21/23), piloto 24 y autorización de producción 25, aunque se difieran otros módulos. No hay autorización automática de adelantar fases.
