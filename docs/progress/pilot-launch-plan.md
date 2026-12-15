# Plan de lanzamiento: piloto administrado del 20 de diciembre de 2026

- Fecha UTC: 2026-12-15
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` f34f432
- Modo: PLAN (sin cambios de código; solo este documento)
- Estado: **propuesta**. Nada de lo siguiente está verificado como apto para producción.
- Decisiones del propietario (2026-12-15): el lanzamiento es el **20 de diciembre**; significa **piloto administrado**; ya existen proyectos de Supabase y Vercel. Esa es también la lectura de ADR-003 (piloto administrado, worker durable independiente, Docker portable).
- Referencias: Deployment Guide §07, §11, §15 (DG-AT-01 a 30); Roadmap fases 23 y 24; [phase-11-decisions.md](phase-11-decisions.md).

## 1. Qué es un piloto administrado y qué no
Un negocio (o pocos), elegido y acompañado, en un entorno aislado de producción abierta, **solo con efectivo**, sin facturación electrónica real, con soporte directo y un plan para volver atrás. No es producción abierta (fase 25) ni sustituye el endurecimiento completo de la fase 23: lo que no se haga queda registrado como riesgo aceptado por el propietario.

**No se habilita** para el piloto, y no se afirma: cobros con tarjeta, facturación electrónica (CFDI), offline de escritura, hardware certificado, planes comerciales ni cobro por suscripción, IA, tienda en línea, delivery, fiscal, nómina, finanzas y reportes avanzados (fases 12 a 22 sin hacer). Tampoco se afirma SLO 99.9 %, RPO 15 min ni RTO 4 h: son objetivos, y exigen PITR contratado y simulacros medidos.

## 2. Qué hay hoy en `main` (verificado en CI, no en un ambiente remoto)
Autenticación y permisos, empresas y sucursales, catálogo, POS y pedidos, caja con pagos en efectivo, devoluciones de efectivo, mesas y reservaciones, KDS, inventario (movimientos, lotes, valoración, conteos, ajustes), recetas y producción, con pruebas SQL y E2E en bases aisladas. Ninguna migración se ha aplicado a un ambiente remoto.

## 3. Ruta crítica (5 días)
| Día | Entrega | Depende de |
|---|---|---|
| 15 dic | Este plan; lista de insumos al propietario | — |
| 16 dic | Staging: proyecto Supabase y Vercel de staging identificados; **migraciones aplicadas solo en staging**, con respaldo previo | Tu autorización específica, identificadores y plan de restauración (AGENTS.md §6) |
| 17 dic | Humo en staging con tenant técnico: alta de empresa, catálogo, pedido, cobro en efectivo, cierre de caja, KDS, inventario; aislamiento entre dos inquilinos con usuarios reales; ensayo de respaldo y restauración medido | Día 16 |
| 18 dic | Corrección de defectos S0/S1 de staging; ambiente del piloto (aislado de staging) con secretos propios y datos solo autorizados | Día 17; negocio elegido |
| 19 dic | Capacitación de operadores; ensayo general; documento de soporte y de reversa | Día 18 |
| 20 dic | Go/no-go (ingeniería, seguridad, producto y operación) y, si procede, arranque del piloto | Todo lo anterior |

Si un paso se retrasa, la fecha se mueve; no se recortan las puertas de seguridad, restauración ni aislamiento.

## 4. Puertas mínimas del piloto (de la Deployment Guide §15)
Deben estar ejecutadas con evidencia (commit, ambiente, fecha, ejecutor, resultado): DG-AT-01 (ambientes aislados), 02 (instalación limpia), 03 (RLS con dos inquilinos), 04 (credenciales), 05 y 06 (migración limpia e incremental), 07 (reversa de código), 08 y 09 (respaldo y restauración medidos), 14 (sin base ni administración públicas), 16 (idempotencia del outbox), 19 (KDS reconecta), 24 (logs sin secretos), 29 (conciliación de caja e inventario) y 30 (operadores capacitados y aceptación firmada). Las demás (PSP, PAC, offline, hardware, SaaS, carga) quedan **fuera del piloto** y marcadas como NO EJECUTADO.

Cero defectos S0/S1 abiertos, respaldo restaurado y conciliación sin diferencias inexplicadas son condición del go/no-go.

## 5. Lo que necesito de ti
1. **Identificadores** de los proyectos de Supabase (staging y piloto) y de Vercel (equipo y proyecto de cada uno). No me pases claves ni tokens por el chat; si hacen falta, las pido por el canal seguro de credenciales.
2. **Autorización específica** para aplicar las migraciones **solo en staging** (destino nombrado) y para el respaldo previo. Para el ambiente del piloto, otra autorización cuando staging esté verificado.
3. **El negocio del piloto**: giro, número de sucursales y usuarios, y qué datos reales autorizas cargar (menú, precios, inventario inicial).
4. **Plan de Supabase y Vercel contratados**: no se debe asumir que uno gratuito admita uso comercial, PITR ni el SLA; hay que revisarlo antes del día 18.
5. **Quién aprueba** ingeniería, seguridad, producto y operación en el go/no-go (puedes ser tú en todos, pero debe quedar escrito).
6. Decisión sobre cobros: el piloto es solo efectivo; si el negocio necesita tarjeta, el piloto no incluirá ese cobro.

## 6. Riesgos
- **Aplicar migraciones por primera vez en un entorno real** puede revelar diferencias con CI (permisos del rol `postgres`, extensiones, límites del plan). Mitigación: staging primero, ensayo de restauración y reversa de código.
- **Prueba E2E intermitente** (`pos-cart.spec.ts:739`): el arreglo del botón está en `main` sin causa confirmada.
- **Cinco días**: el cotejo de la API, los puntos del ADR-024 y la fase 12 no entran; se difieren con registro.
- **Operación de un negocio real** sin certificación fiscal ni de tarjetas: se limita a efectivo y se documenta que no hay CFDI.
- **Datos personales de clientes**: usar solo datos autorizados y sin enviarlos a servicios externos sin controles.

## 7. Qué NO voy a hacer sin tu autorización específica
Aplicar migraciones o comandos en cualquier ambiente remoto; crear o rotar secretos; cambiar DNS; promover despliegues; cargar datos reales; habilitar cobros o CFDI reales; borrar o restaurar datos. Verifico equipo, proyecto y ambiente antes de cualquier comando remoto.
