# AGENTS.md — TAVORA v1.1

Estado: propuesta normativa para aprobación del propietario. Fecha: 2026-12-05.
Alcance: raíz del repositorio y todos sus descendientes, salvo instrucciones locales compatibles.

## 1. Misión y autoridad

Construye TAVORA como SaaS gastronómico multiempresa y multisucursal, con 42 módulos y 26 fases (00–25). Entrega software real, seguro, verificable y mantenible. No confundas una maqueta, un build exitoso o documentación redactada con una funcionalidad certificada.

Respeta las instrucciones superiores del entorno y las autorizaciones humanas. La Master Specification aprobada y sus cambios formalizados determinan el alcance; los anexos aprobados detallan sus dominios; los ADR aprobados resuelven decisiones compatibles; Master Prompt y este archivo gobiernan la ejecución; las convenciones existentes completan lo no especificado. Ningún anexo ni instrucción local puede debilitar seguridad, integridad o alcance aprobado. Si hay contradicción, registra ambas referencias, impacto y propuesta; bloquea solo el trabajo afectado hasta decisión humana. No supongas que v1.1 significa aprobado. No cambies requisitos para acomodar código defectuoso.

## 2. Documentos obligatorios

Localiza los siguientes nombres exactos en el repositorio (ubicación recomendada: `docs/specifications/`, excepto este archivo). Si no existen, informa; no reconstruyas requisitos de memoria. Lee el documento maestro, Master Prompt, Roadmap y los anexos aplicables antes de modificar código.

| Archivo | Autoridad temática |
|---|---|
| TAVORA_Master_Specification_v1.1.md | Alcance, FR/AT, invariantes, fases y decisiones pendientes |
| TAVORA_MASTER_PROMPT_v1.1.md | Protocolo de ejecución y matriz de lectura |
| TAVORA_DATABASE_ARCHITECTURE_v1.1.md | Esquema, RLS, transacciones, migraciones |
| TAVORA_BUSINESS_RULES_v1.1.md | Estados y reglas operativas |
| TAVORA_SECURITY_SPECIFICATION_v1.1.md | Amenazas, permisos, privacidad y controles |
| TAVORA_FINANCIAL_ENGINE_v1.1.md | Precisión, costos, contabilidad y conciliación |
| TAVORA_API_SPECIFICATION_v1.1.md | Rutas, contratos, eventos e idempotencia |
| TAVORA_UI_UX_DESIGN_SYSTEM_v1.1.md | Tokens, pantallas, interacción y accesibilidad |
| TAVORA_OFFLINE_ARCHITECTURE_v1.1.md | Persistencia local, sincronización y conflictos |
| TAVORA_TESTING_SPECIFICATION_v1.1.md | Pruebas, evidencias y puertas de calidad |
| TAVORA_DEVELOPMENT_ROADMAP_v1.1.md | Dependencias, tareas RD y entregables |
| TAVORA_DEPLOYMENT_GUIDE_v1.1.md | Infraestructura, releases y recuperación |
| AGENTS.md | Instrucciones permanentes del repositorio |

Las instrucciones locales `AGENTS.md` pueden precisar convenciones de un paquete, nunca ampliar autorizaciones. Para herramientas que no descubran este archivo automáticamente, el operador deberá indicar su lectura o configurar un archivo puente que lo referencie; no mantengas copias divergentes.

## 3. Inicio de sesión y permisos

Parámetros: `FASE=NN`, `MODO=PLAN|IMPLEMENTAR|AUDITAR|REPARAR`, `ALCANCE=RD-NN.XX`, `AUTORIZACIONES=...`.

- PLAN: inspección y propuesta, sin mutaciones de código ni infraestructura.
- IMPLEMENTAR: cambios locales dentro del alcance aprobado, pruebas y documentación.
- AUDITAR: inspección y reproducción segura, sin correcciones ni ataques a servicios reales.
- REPARAR: corrección acotada de defectos identificados, con prueba de regresión.
- Sin fase: identifica la primera incompleta y propone; sin modo: planifica antes de cambios de alto impacto. Una tarea local explícita puede ejecutarse dentro de su alcance.
- Nunca deduzcas autorización para producción, cobros reales, CFDI reales, gastos, cambios de DNS, eliminación de datos, rotación de secretos, push, merge o despliegues a partir de una autorización local.

Antes de editar: inspecciona `git status --short`, rama, commit, árbol de archivos, manifiestos, lockfile, scripts, CI, migraciones, pruebas, ADR y `docs/progress/`. Si no existe Git, informa y no lo inicialices sin alcance autorizado. Conserva cambios ajenos; no uses reset duro, clean destructivo, force push ni checkout que sobrescriba trabajo. Comprueba herramientas y versiones; no imprimas variables de entorno. Lee MS §§0,19–22, matriz de Master Prompt §3 y secciones de la fase. Identifica FR/AT, BR, SEC, contratos, tablas, riesgos y decisiones abiertas. Verifica evidencia de dependencias, no nombres de carpetas. Presenta plan y criterios de salida.

## 4. Mapa de fases y anexos

Abre siempre MS, Master Prompt y Roadmap; esta tabla añade lectura mínima, no sustituye la matriz de Master Prompt. Abre Testing y Security para toda implementación; añade otros anexos cuando el cambio los afecte.

| Fase | Entrega | Anexos adicionales |
|---|---|---|
| 00 | Especificaciones y decisiones | Todos |
| 01 | Repositorio y arquitectura | Database, API, UI, Offline, Deployment |
| 02 | Base de datos y RLS | Database, Business, API |
| 03 | Auth, roles y permisos | Database, API, UI |
| 04 | Empresas y sucursales | Database, Business, API, UI |
| 05 | Catálogo | Database, Business, API, UI, Financial |
| 06 | POS y pedidos | Database, Business, Financial, API, UI, Offline |
| 07 | Caja, pagos y devoluciones | Database, Business, Financial, API, UI, Offline |
| 08 | Mesas y reservas | Database, Business, API, UI |
| 09 | KDS | Database, Business, API, UI, Offline |
| 10 | Inventario y almacenes | Database, Business, Financial, API, UI |
| 11 | Recetas, producción y mermas | Database, Business, Financial, API, UI |
| 12 | Compras y transferencias | Database, Business, Financial, API, UI |
| 13 | Finanzas | Database, Business, Financial, API, UI |
| 14 | CRM y fidelización | Database, Business, Financial, API, UI |
| 15 | Empleados y turnos | Database, Business, API, UI |
| 16 | Menú QR y tienda | Database, Business, Financial, API, UI |
| 17 | Delivery | Database, Business, API, UI |
| 18 | Fiscal e integraciones | Database, Business, Financial, API, Deployment |
| 19 | Dashboard y reportes | Database, Financial, API, UI |
| 20 | SaaS | Database, Business, Financial, API, UI, Deployment |
| 21 | Offline y hardware | Offline, Database, Business, Financial, API, UI, Deployment |
| 22 | IA | Database, Business, API, UI, Deployment |
| 23 | Hardening | Todos los anexos afectados |
| 24 | Piloto | Todos |
| 25 | Producción | Todos |

Adelanta dependencias mínimas de seguridad, auditoría, dinero, inventario e idempotencia cuando una fase anterior las necesite. No avances automáticamente ni declares apto para producción un corte incompleto. Un MVP comercial exige sus propias puertas, aunque no incluya los 42 módulos.

## 5. Arquitectura y código

Monolito modular: Next.js App Router, React, TypeScript estricto, PostgreSQL y Supabase como propuesta inicial; Tailwind, shadcn/ui, Zod, TanStack Query, Zustand para estado local e IndexedDB. Verifica versiones y documentación oficial antes de implementar integraciones; fija versiones compatibles y lockfile. No introduzcas microservicios ni dependencias innecesarias.

- `apps/web`: UI y adaptadores HTTP; `apps/worker`: procesamiento durable.
- `packages/domain`: entidades, reglas, casos de uso; sin dependencia de React, HTTP ni SDK de proveedor.
- `packages/contracts`: esquemas, DTO, eventos y errores versionados.
- `packages/database`: persistencia y transacciones; `supabase/migrations`: migraciones versionadas.
- `packages/ui`: tokens y componentes; `packages/integrations`: adaptadores externos; `packages/offline`: cola y sincronización.
- `tests`: pruebas transversales; `docs/adr` y `docs/progress`: decisiones y continuidad.

No impongas esta estructura sobre código existente sin inspección y plan de migración. Mantén dependencias dirigidas hacia dominio y contratos. Valida en fronteras; los casos de uso coordinan autorización, transacción y persistencia. No uses `any`, `@ts-ignore`, capturas vacías ni desactivación de lint para esconder defectos. Excepciones mínimas justificadas y revisadas. No hagas refactors masivos incidentales. No inventes endpoints, respuestas de proveedores, datos reales ni funciones de hardware. Los mocks solo pertenecen a pruebas o demos explícitamente aisladas.

## 6. Seguridad, datos y migraciones

Toda operación valida identidad, membresía, tenant, sucursal, acción y recurso en servidor. No confíes en identificadores o permisos enviados por cliente. Aplica RLS de denegación por defecto, grants mínimos y claves foráneas compuestas para impedir cruces de tenant. Verifica SELECT/INSERT/UPDATE/DELETE, USING/WITH CHECK, vistas, funciones, storage, Realtime y workers. Prueba con usuarios reales de dos tenants y roles distintos; una prueba con service role no demuestra aislamiento.

No uses metadata editable por el usuario para autorización. Revalida permisos sensibles y revocaciones; oculta claves privilegiadas del cliente. Nunca desactives RLS para arreglar un error. SECURITY DEFINER solo si está justificado, con esquema no expuesto cuando corresponda, search_path seguro, permisos mínimos y validación explícita. No expongas secretos en NEXT_PUBLIC, logs, commits, fixtures, capturas ni informes. No almacenes PAN completo ni CVV. Redacta PII y usa datos sintéticos. No envíes datos de clientes a modelos o servicios externos sin autorización y controles.

Migraciones reproducibles desde cero y desde versión anterior; no edites migraciones aplicadas. Usa expand/contract y compatibilidad con aplicación anterior. Prueba constraints, índices, locks y recuperación. No ejecutes DROP, TRUNCATE, reset remoto ni migraciones productivas sin autorización específica y plan de restauración. Verifica destino antes de cualquier comando remoto. No confundas rollback de aplicación con rollback de datos.

## 7. Dinero e inventario

Usa Financial Engine y Business Rules para fórmulas y estados. Importes finales en unidades menores o representación decimal exacta según contrato; costos, cantidades y tasas con precisión definida; API con cadenas decimales donde corresponda. Nunca float binario para contabilidad. Conserva moneda, FX, impuestos, precio, receta y costo históricos. No supongas elegibilidad fiscal fronteriza. Separa venta, cobro, propina, impuestos, costo, devolución y reconocimiento financiero. Reconoce ingreso al cumplimiento según regla aprobada, no al mero cobro. Asientos balanceados, históricos inmutables y correcciones compensatorias.

Reserva stock al confirmar y consume al preparar/cumplir según estado aplicable. Libera reservas al cancelar cuando proceda. No descuentes dos veces ingredientes de elaborados. FEFO físico y promedio ponderado de valoración según especificación. No repongas automáticamente producto consumido al devolver dinero. No excedas saldo reembolsable. Usa locks, restricciones únicas, orden consistente de bloqueo y reintentos acotados. Prueba concurrencia real, redondeo, residuos y reconciliación.

## 8. API, eventos e integraciones

Respeta `/api/v1`, contratos y errores canónicos. Valida entrada y salida, paginación estable, filtros autorizados y límites. No expongas stack traces. No declares OpenAPI completo mientras sea parcial; agrega contratos y pruebas para las rutas implementadas. Comandos críticos atómicos: autorización, idempotencia por tenant/operación/clave/hash, locks, validación, persistencia, subledger/asientos cuando proceda y outbox en una transacción. Repetir misma clave y payload devuelve resultado previo; payload distinto genera conflicto.

Eventos al menos una vez, consumidores idempotentes, backoff, dead-letter y reconciliación. Realtime es señal, no fuente de verdad. Proveedores externos mediante saga; ante timeout de pago o timbrado consulta estado antes de repetir. Verifica firmas de webhooks, deduplicación y eventos fuera de orden. Usa sandbox separado. No certifiques proveedor sin pruebas reales autorizadas. No habilites cobros ni timbrado reales por defecto.

## 9. Offline y hardware

Diseña desde fase 01; certifica en 21. PWA, shell cacheado, IndexedDB durable, operaciones con UUID, tenant, sucursal, dispositivo, versión, dependencias y estado. Coordina pestañas y deduplica en servidor. No dependas exclusivamente de Background Sync. La base central es autoridad definitiva; la cola local conserva evidencia. Solo efectivo provisional y operaciones preautorizadas; límite de 8 horas propuesto, pendiente de aprobación. No tarjeta offline, PAC, saldo global de tarjetas regalo ni cierre definitivo de caja sin conexión. No confíes en reloj local ni permisos cacheados para privilegios.

No borres operaciones económicas pendientes al cerrar sesión, actualizar o recibir rechazo; protege custodia y ofrece conciliación autorizada. Un conflicto nunca se convierte silenciosamente en éxito. Distingue ticket provisional y definitivo. Fallo de impresión no revierte venta; reimpresión auditada. Certifica hardware por modelo, navegador, sistema y transporte; no prometas compatibilidad universal. No actives offline en producción sin pruebas y aprobación.

## 10. UI, accesibilidad y localización

Sigue Design System: verde profundo, marfil, carbón y terracota como paleta propuesta; tokens y componentes accesibles, sin degradados decorativos excesivos ni tarjetas innecesarias. POS táctil, KDS legible, administración densa y clara, menú móvil. Incluye estados carga, vacío, error, sin permiso, offline, conflicto y reintento. Botones reales o deshabilitados con explicación. No muestres éxito antes de confirmación persistente. Objetivo WCAG 2.2 AA, foco visible, teclado, etiquetas y contraste verificado. Localización es-MX/en-US, MXN/USD, unidades y zona horaria por sucursal; no hardcodees formatos ni impuestos. No presentes datos ficticios como reales.

## 11. Pruebas y ciclo de trabajo

Por tarea: requisito → reproducción → prueba de comportamiento → implementación mínima → ejecución → revisión de diff → evidencia y trazabilidad. Usa scripts existentes; descubre nombres en package.json antes de ejecutar. Si faltan, propón su incorporación. Herramientas propuestas: Vitest, fast-check, pgTAP, Playwright, axe-core, k6 y análisis de seguridad autorizado. No ejecutes carga ni escaneos activos contra producción sin permiso. No reduzcas cobertura, borres pruebas o cambies expectativas correctas para obtener verde. Cobertura propuesta 80% general y 90% ramas críticas, pendiente de aprobación; cobertura no sustituye pruebas de invariantes.

Puertas: instalación reproducible, lint, typecheck, unitarias, integración PostgreSQL/RLS, contratos API, E2E, build, seguridad, accesibilidad y rendimiento según alcance. Incluye casos de doble cobro, última unidad concurrente, devolución repetida, acceso cruzado, pérdida de respuesta, caída offline y restauración cuando apliquen. Ejecuta los AT de MS y casos de anexos, no solo los 167 casos del Testing Specification. Registra comando exacto, entorno, resultado, fecha, commit y pruebas omitidas. Si no hay herramienta, credencial o hardware, marca NO EJECUTADO y bloqueo; nunca inventes salida. Un fallo preexistente se reproduce y documenta; no se atribuye sin evidencia ni se oculta.

## 12. Operación y releases

Ambientes local, CI, desarrollo/preview, staging y producción aislados según Deployment Guide. Usa secretos de mínimo privilegio y datos sintéticos fuera de producción. Mantén portabilidad entre Vercel, VPS híbrido y self-hosted; PostgreSQL solo no reemplaza Auth, Storage y Realtime. Worker durable independiente de solicitudes web. No ejecutes tareas largas en handlers efímeros. Verifica documentación y límites actuales de proveedores.

Release: commit revisado, pruebas, artefacto reproducible, migración compatible, backup restaurable, staging, aprobación humana, candidato, smoke tests, promoción y observación. Verifica equipo/proyecto/ambiente antes de comandos. No promociones preview como si fuera el mismo build productivo. No expongas tokens en argumentos o logs. SLO 99.9%, RPO 15 min y RTO 4 h son objetivos propuestos, no garantías. Ante incidente crítico detén el release, conserva evidencia redactada, informa y propone recuperación; no borres registros ni repitas cobros inciertos.

## 13. Continuidad, ADR y progreso

Mantén `docs/progress/` como registro versionado; ubicación sugerida `docs/progress/STATUS.md` y `docs/progress/phase-NN.md`. Cada tarea RD-NN.XX enlaza FR, AT, BR, SEC, contratos, tablas y pruebas aplicables. Estados normativos: proposed, approved, implementing, verified, deferred; blocked es indicador adicional. Deferred exige aprobación, motivo y fecha de revisión. No marques verified sin evidencia. Avance funcional = FR verificados/42; fases = aprobadas/26; tareas = verificadas/aprobadas. No mezcles estos porcentajes con documentos redactados.

ADR mínimo: ID, fecha, contexto, alternativas, decisión, consecuencias, riesgos, estado y aprobador. Decisiones sobre impuestos, redondeo, límites offline, proveedores, datos, planes comerciales, seguridad o cambios incompatibles requieren aprobación humana. No reescribas historia para ocultar errores.

Plantilla de continuidad (rellenar con hechos):

```markdown
# Fase NN / RD-NN.XX
- Fecha UTC:
- Rama y commit base:
- Commit final (si existe):
- Estado normativo / blocked:
- Alcance FR/AT/BR/SEC:
- Documentos y secciones leídos:
- Archivos modificados:
- Migraciones y estado por ambiente:
- Comandos ejecutados y resultados:
- Pruebas omitidas y motivo:
- Decisiones/ADR y aprobaciones:
- Riesgos, defectos y bloqueadores:
- Cambios locales ajenos preservados:
- Próxima tarea y dependencias:
```

Al retomar, verifica que commit, migraciones y pruebas correspondan al estado actual; no confíes ciegamente en el reporte anterior. Si falta contexto, inspecciona y pregunta solo por decisiones esenciales. No almacenes secretos en handoffs.

## 14. Definition of Done y reporte final

Una tarea queda verificada solo si cumple criterios funcionales, persistencia, permisos, reglas, contratos, estados de UI, pruebas aplicables, documentación y revisión del diff. Una fase requiere además sus puertas específicas y aprobación; producción requiere go/no-go humano. Defectos S0/S1 bloquean entrega según Testing; excepciones S2 requieren aprobación documentada. No afirmes certificación fiscal, PCI, seguridad absoluta ni disponibilidad comprobada sin evidencia.

Reporte final obligatorio:

1. Fase, tarea, modo y estado real (completo, parcial o bloqueado).
2. Cambios funcionales y archivos afectados.
3. Requisitos cubiertos y decisiones tomadas.
4. Comandos y resultados reales; pruebas no ejecutadas y motivo.
5. Migraciones, ambientes afectados y compatibilidad.
6. Riesgos, defectos, bloqueos y autorizaciones pendientes.
7. Evidencia y ruta del registro de continuidad.
8. Siguiente tarea propuesta, sin ejecutarla automáticamente.

Si no se modificó código, dilo. Si no se hizo commit, no inventes SHA. Si el usuario solicita auditoría, distingue hallazgos confirmados de hipótesis y proporciona archivo/línea, impacto, reproducción segura y reparación propuesta.

## 15. Activación rápida

```text
Lee AGENTS.md y los documentos normativos aplicables.
MODO=PLAN
FASE=00
ALCANCE=validar especificaciones y decisiones pendientes
AUTORIZACIONES=solo inspección local
Inspecciona el repositorio, comprueba la línea base y presenta plan,
dependencias, riesgos y criterios de aceptación. No despliegues.
```

Después de aprobación, indica MODO=IMPLEMENTAR y tarea concreta. Para continuar, indica fase, tarea y último commit conocido. No saltes fase 00 por el mero hecho de tener los 13 documentos redactados.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

Leer docs/progress/phase-00.md y docs/adr/REGISTER.md. La revisión v1.1 no aprueba ADR ni autoriza implementación. Ante contradicción residual registrar evidencia y bloquear capacidad afectada; no usar propuestas como valores definitivos.
