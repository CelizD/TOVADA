# TAVORA — DEPLOYMENT GUIDE v1.1

**Documento 12/13 | Estado: especificación propuesta, no ejecutada | 2026-12-05**

## 00. Autoridad y alcance

Complementa Master Specification §§08, 12, 16, 18–20, Master Prompt, Database Architecture, Business Rules, Security Specification, Financial Engine, API Specification, UI/UX Design System, Offline Architecture, Testing Specification y Development Roadmap v1.0. No modifica sus invariantes. Las fases 01, 02, 21, 23, 24 y 25 concentran la preparación y certificación de infraestructura; cada fase intermedia debe mantener el pipeline verde. No autoriza compras, cambios de DNS, migraciones remotas ni despliegues. Los ejemplos son plantillas que requieren implementación y revisión contra versiones reales; no son scripts certificados.

DG-001. Un release identifica commit, artefacto inmutable, versión de esquema, contrato API, protocolo offline, configuración y aprobaciones. DG-002. La infraestructura no puede sustituir controles de autorización de dominio. DG-003. Nunca sacrificar registros económicos para revertir código. DG-004. Todo cambio de producción requiere autorización explícita y evidencia. DG-005. El proveedor final, región, presupuesto y capacidad permanecen pendientes.

## 01. Topologías y portabilidad

| Componente | A: administrada | B: híbrida | C: propia |
|---|---|---|---|
| Web/API | Vercel Next.js | VPS Docker Next.js | VPS Docker Next.js |
| PostgreSQL/Auth/Storage/Realtime | Supabase administrado | Supabase administrado | Supabase self-hosted compatible |
| Worker durable | Contenedor administrado independiente | VPS privado | VPS privado |
| TLS/entrada | Plataforma | Caddy o equivalente | Caddy o equivalente |
| Backups | PITR contratado + exportación | Igual que A | Base backup + WAL + objetos |
| Monitoreo | Externo + plataforma | Externo + agentes | Externo + agentes |

Recomendación inicial: A o B para piloto, C únicamente con capacidad de operación demostrada. PostgreSQL solo no reemplaza Auth, Storage y Realtime: migrar a PostgreSQL sin Supabase requiere adaptadores, migración de identidades y pruebas de paridad. No prometer portabilidad instantánea. Mantener servicios de dominio independientes de proveedores, contratos de almacenamiento y pagos, SQL versionado, exportaciones verificables y un worker que no dependa de la duración de una petición HTTP. No usar disco efímero de funciones para persistir ventas, sesiones o trabajos.

```mermaid
flowchart TD
  U[POS / KDS / Admin / QR] --> E[HTTPS / Entrada]
  E --> W[Next.js web y API]
  W --> D[(PostgreSQL)]
  W --> A[Auth / Storage / Realtime]
  D --> Q[Outbox durable]
  Q --> J[Worker]
  J --> P[PSP / PAC / otros proveedores]
  D --> B[Backups cifrados externos]
  A --> B
  W --> M[Observabilidad]
  J --> M
```

## 02. Ambientes y acceso

| Ambiente | Datos | Despliegue | Acceso |
|---|---|---|---|
| Local | Sintéticos | Desarrollador | Localhost |
| Desarrollo | Sintéticos | CI por rama autorizada | Equipo |
| Preview | Sintéticos aislados | PR | Protección de acceso |
| Staging | Sintéticos representativos | Release candidato | QA y operación |
| Producción | Reales | Release aprobado | Clientes y operadores autorizados |

Cada ambiente tiene proyecto de base de datos, credenciales, buckets, webhooks, claves de cifrado y configuración propios. Nunca apuntar previews a producción. Evitar copias de datos reales; cualquier excepción exige autorización, minimización y anonimización verificable. MFA para administradores de infraestructura; cuentas individuales, permisos mínimos, acceso de emergencia auditado, revisión trimestral y revocación inmediata al salir del equipo. Separar identidad de migración, runtime y worker. Registrar responsables y suplentes antes del piloto.

## 03. Repositorio e instalación local

Respetar apps/web, apps/worker, packages/domain, contracts, database, ui, integrations, offline, supabase/migrations, tests, docs/adr, docs/progress y .github/workflows. Propuesta: pnpm workspace, Node LTS compatible con Next.js y versiones exactas en packageManager, lockfile y CI. No elegir versiones sin verificar compatibilidad y vulnerabilidades. Los scripts siguientes son contratos a implementar en fase 01, no afirmación de existencia.

```bash
node --version
pnpm --version
docker version
docker compose version
supabase --version
supabase --help
pnpm install --frozen-lockfile
supabase start
pnpm dev
```

Inicializar Supabase CLI solo si falta su configuración y se ha revisado el repositorio. Usar `supabase db reset --local` exclusivamente sobre entorno local desechable, tras verificar flags con ayuda. Semillas deterministas sin credenciales reales. Crear dos tenants, varias sucursales, cajas y roles para comprobar aislamiento. Ejecutar lint, typecheck, test, test:integration, build y test:e2e mediante scripts raíz acordados. Documentar puertos, requisitos de memoria y diagnóstico de conflictos. No publicar puertos de DB en interfaces externas del equipo.

## 04. Configuración y secretos

Nombres propuestos; consolidar un esquema de validación por proceso y ambiente, con `.env.example` sin valores sensibles. Fallar al iniciar si falta una variable obligatoria; no imprimir su valor. Distinguir variables de build y runtime. En Next.js, las NEXT_PUBLIC se incorporan al cliente durante build: construir por ambiente si cambian.

| Variable | Alcance | Finalidad |
|---|---|---|
| NEXT_PUBLIC_APP_URL | Público | Origen canónico |
| NEXT_PUBLIC_SUPABASE_URL | Público | Endpoint Auth/API |
| NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY | Público | Cliente limitado por permisos/RLS |
| DATABASE_URL | Servidor/worker | Conexión runtime de mínimo privilegio |
| MIGRATION_DATABASE_URL | CI protegido | Conexión directa de migración |
| SUPABASE_SECRET_KEY | Servidor restringido | Solo tareas administrativas justificadas |
| PSP_API_KEY / PSP_WEBHOOK_SECRET | Integración | Pago y autenticidad de eventos |
| PAC_API_KEY | Integración | CFDI |
| APP_ENCRYPTION_KEY_ID | Servidor | Referencia a clave en gestor |
| CRON_SECRET | Servidor | Autenticación de disparador |
| OTEL_EXPORTER_OTLP_ENDPOINT | Servidor | Telemetría |
| RELEASE_SHA | Todos | Trazabilidad |
| OFFLINE_ENABLED | Servidor | Activación controlada por tenant |

No incluir secretos en NEXT_PUBLIC, repositorio, imágenes Docker, argumentos de build, logs, artefactos CI o capturas. Usar gestor de secretos, rotación programada y de emergencia, auditoría de lectura y expiración. Claves de CSD fiscal bajo custodia cifrada con acceso restringido; no guardarlas en frontend ni IndexedDB. Separar claves sandbox y reales. Probar rotación de webhooks con ventana de coexistencia cuando el proveedor lo permita. Si se filtra una clave: revocar, rotar, investigar alcance y verificar que la antigua ya no funciona.

## 05. Base de datos, migraciones y conexiones

Supabase: verificar changelog y documentación vigente antes de implementar; comprobar exposición Data API y GRANT explícitos, RLS en tablas expuestas, vistas security_invoker cuando corresponda, funciones privilegiadas en esquema privado y permisos mínimos. Nunca utilizar service_role como cliente ordinario. No confiar en user_metadata editable para autorización. La revocación de sesión y membresía debe probarse incluso con JWT previo. Las FKs compuestas y reglas de dominio permanecen obligatorias.

Crear migraciones con CLI revisada (`supabase migration new <nombre>`); ensayar desde cero y desde versión anterior con datos sintéticos. Revisar SQL, locks, índices, políticas y tiempo de ejecución. Un único ejecutor de migraciones por ambiente, con bloqueo de concurrencia. No aplicar cambios desde cada instancia web. Verificar destino por identificador y nombre de base antes de cualquier push; usar `supabase db push --help` y revisar plan/dry-run si disponible en versión fijada. Conexión directa o modo sesión para migraciones según red; pool transaccional para cargas cortas cuando sea compatible con driver y prepared statements. TLS con verificación de certificado; presupuesto total de conexiones para web, worker, administración y reserva.

Expand/contract: (1) agregar columnas/tablas compatibles; (2) desplegar código que entienda ambos esquemas; (3) backfill idempotente por lotes con checkpoint; (4) validar conteos, totales y restricciones; (5) cambiar lecturas; (6) retirar estructuras antiguas en release separado tras ventana de rollback y compatibilidad offline. Evitar locks prolongados; índices concurrentes requieren tratamiento separado de transacciones. Nunca ejecutar DROP/TRUNCATE automático en producción. Backup y ensayo de restauración antes de cambios de riesgo. Si falla una migración, detener promoción, inspeccionar estado real, reparar hacia adelante o restaurar bajo procedimiento de incidente; no manipular historial para aparentar éxito.

## 06. CI/CD y control de releases

PR: checkout sin credenciales persistentes, instalación congelada, lint, tipos, unitarias, propiedades financieras, integración PostgreSQL/RLS, contratos OpenAPI, build, E2E, accesibilidad, escaneo de secretos, dependencias e imagen. No exponer secretos a PR no confiables. Fijar acciones por SHA revisado y herramientas por versión exacta. Proteger main con revisiones y checks obligatorios. Separar workflows de validación sin secretos y release protegido. No usar pull_request_target para ejecutar código no confiable con credenciales.

| Puerta | Evidencia | Bloqueo |
|---|---|---|
| G1 código | Commit, lockfile, lint, tipos | Fallo o dependencia no revisada |
| G2 dominio | Pruebas y vectores financieros | Invariante incumplida |
| G3 seguridad | RLS, SAST/SCA, secretos | S0/S1 o vulnerabilidad alta/crítica |
| G4 staging | E2E, carga, migración, restore | Regresión o objetivo no aprobado |
| G5 release | Artefacto, aprobación, plan rollback | Falta de responsable o backup |
| G6 producción | Smoke y métricas | Incidente crítico o conciliación fallida |

Objetivos de cobertura propuestos: 80% general, 90% ramas críticas; no sustituyen casos de aceptación. Publicar reportes sanitizados y SBOM; conservar digest de imagen y procedencia. Un release a la vez por ambiente. Las aprobaciones deben referirse al commit exacto, no a una rama mutable. Pipeline de referencia (pseudocódigo, no YAML ejecutable):

```text
PR -> validate -> integration -> build -> e2e -> security -> review
main aprobado -> build candidato -> staging -> migration rehearsal -> acceptance
release autorizado -> backup check -> expand migration -> verify -> stage prod
-> smoke protegido -> promote -> observe -> close release
```

## 07. Despliegue administrado (Vercel + Supabase)

Crear proyectos separados por ambiente; configurar raíz apps/web y acceso a paquetes workspace, comandos de instalación/build y versión Node compatibles. Elegir región de funciones próxima a DB y verificar latencia desde Tijuana y regiones objetivo. Configurar dominios, protección de previews, variables por ambiente, límites de ejecución, tamaño de petición y cuotas reales del plan. No asumir que un plan gratuito admite uso comercial, PITR o SLA requerido. Worker durable fuera de funciones; cron únicamente dispara trabajo idempotente y acotado, no sustituye cola durable.

Elegir una estrategia de release: integración Git con Deployment Checks obligatorios o CI manual con build prebuilt y promoción. Evitar dos pipelines que publiquen producción simultáneamente. Para CI manual, desactivar autoasignación no deseada y verificar proyecto, equipo, commit y ambiente. VERCEL_TOKEN solo en pasos que lo requieren, como secreto protegido; VERCEL_ORG_ID y VERCEL_PROJECT_ID como configuración. Fijar versión CLI. Ejemplo orientativo desde raíz configurada, tras aprobación y migración compatible:

```bash
vercel --version
vercel pull --environment=production
vercel build --prod
vercel deploy --prebuilt --prod --skip-domain
# Registrar URL candidata, ejecutar smoke protegido y obtener aprobacion.
vercel promote <deployment-url-o-id>
```

Los marcadores entre ángulos no son argumentos literales. No promover preview esperando el mismo build de producción; la candidata debe construirse con configuración de producción. Los tests de candidata no deben emitir pagos o CFDI reales: usar tenant técnico controlado y pruebas no mutantes; flujos completos en staging sandbox. No publicar secretos de protección de deployment. Verificar límites de prebuilt, variables de sistema y skew protection en documentación de la versión elegida. Tras promover, comprobar dominios, logs, métricas, jobs y versión. Rollback de código mediante `vercel rollback <deployment-url-o-id>` solo si esquema y protocolo son compatibles; revisar autoasignación posterior. Nunca interpretar rollback de Vercel como rollback de DB.

## 08. Infraestructura propia: VPS, Docker y red

Perfil inicial orientativo para piloto híbrido: 2–4 vCPU, 4–8 GiB RAM para web/worker, almacenamiento SSD y margen medido; no garantía de capacidad. Para self-hosted completo dimensionar por separado DB, Auth, Storage, Realtime y backups; evitar una única máquina como diseño de alta disponibilidad. Sistema operativo soportado, parches, SSH con claves, acceso administrativo por VPN o IP permitida, firewall con 80/443 públicos y SSH restringido. No publicar 5432, puertos de worker ni paneles administrativos. Usar red privada y TLS entre hosts. Configurar NTP, alertas de disco, límites de recursos, reinicio controlado y usuario no root.

Construir Next.js con output standalone y tracing del monorepo; copiar static/public según estructura real generada. Imagen multi-stage, base fijada por digest, usuario sin privilegios, sin secretos de build, escaneo y SBOM. Worker con imagen separada y shutdown que libera o deja expirar leases. Ejemplo Compose híbrido (requiere imágenes ya construidas y secretos montados mediante mecanismo aprobado; no incluye Supabase self-hosted):

```yaml
services:
  web:
    image: ${WEB_IMAGE:?set reviewed image digest}
    restart: unless-stopped
    env_file: /etc/tavora/web.env
    expose: ["3000"]
    security_opt: ["no-new-privileges:true"]
    networks: [edge, backend]
  worker:
    image: ${WORKER_IMAGE:?set reviewed image digest}
    restart: unless-stopped
    env_file: /etc/tavora/worker.env
    security_opt: ["no-new-privileges:true"]
    networks: [backend]
  proxy:
    image: ${PROXY_IMAGE:?set reviewed image digest}
    restart: unless-stopped
    ports: ["80:80", "443:443"]
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    networks: [edge]
networks:
  edge: {}
  backend: {}
volumes:
  caddy_data: {}
  caddy_config: {}
```

Los env_file son alternativa básica, con permisos 0600, fuera del repo; operadores con acceso Docker pueden leer variables. Preferir secretos montados o gestor con identidad. Las imágenes deben declarar usuario no root y healthchecks compatibles. La red backend permite salida hacia servicios administrados; restringir egress según proveedor. Caddyfile de ejemplo:

```text
app.example.invalid {
    reverse_proxy web:3000
}
```

Reemplazar dominio reservado por dominio autorizado. Validar configuración antes de activar. Para producción usar dos stacks blue/green o balanceador con readiness; Compose up en una sola instancia puede causar interrupción. Ejemplo de preparación: `docker compose config --quiet`, `docker compose pull`, `docker compose up -d`, `docker compose ps`. Ejecutar únicamente sobre stack candidato identificado; no imprimir config expandida con secretos. Probar readiness y smoke antes de cambiar proxy. Mantener imagen previa por digest. Nunca usar `docker compose down -v` en producción.

Supabase propio: partir de distribución oficial revisada, no inventar compose parcial; configurar secretos JWT/API, URLs Auth, SMTP, Storage, Realtime, roles, volúmenes persistentes, actualizaciones y backups de todos los componentes. Aislar Studio y administración. Validar paridad con políticas y pruebas del servicio administrado. La instalación de Docker no equivale a certificación de seguridad o alta disponibilidad.

## 09. Dominios, TLS y canales externos

Propuesta: app.dominio para aplicación, staging.dominio protegido, status.dominio en proveedor independiente, API bajo mismo origen /api/v1 inicialmente. QR público con rutas y permisos explícitos; evitar cookies compartidas entre ambientes. Registrar DNS, titular, renovación, MFA y responsables. Reducir TTL antes de migración planificada; validar A/AAAA/CNAME según proveedor, certificados y redirección HTTPS. HSTS después de verificar subdominios y renovación. CORS por allowlist exacta; CSRF para sesiones cookie, cookies Secure/HttpOnly/SameSite según flujo, CSP compatible con integraciones aprobadas. Configurar redirect URLs de Auth exactas, sin comodines amplios en producción. Webhooks PSP/PAC con firma sobre cuerpo original, tolerancia temporal, deduplicación y persistencia antes de ACK. SMTP con SPF/DKIM/DMARC y monitoreo de entregabilidad. No almacenar PAN/CVV ni registrar tokens o XML fiscales completos en logs.

## 10. Worker, colas, Realtime y offline

Outbox en misma transacción que cambio de dominio; entrega al menos una vez y consumidores idempotentes. Worker reclama lotes con lease y locking, registra intentos, próximo reintento y error sanitizado; recupera leases vencidos. Backoff con jitter, límite de intentos y cola de revisión; no descartar trabajos financieros. Ante timeout de PSP/PAC consultar estado antes de reintentar; reconciliar por referencia externa. Escalar workers sin duplicar efectos. Medir edad del trabajo más antiguo y backlog, no solo cantidad. Realtime no es fuente de verdad: reconectar, recuperar cursor o snapshot autorizado, y deduplicar eventos. Mantener compatibilidad de API y protocolo offline durante ventana aprobada; no borrar IndexedDB al actualizar. El permiso offline propuesto de 8 h y ventas provisionales en efectivo no son garantía de recuperación ni reemplazan backup. Bloquear nuevos comandos incompatibles, conservar cola y ofrecer recuperación supervisada. Activar por tenant después de pruebas de hardware y apagón. Evitar caché compartida de respuestas privadas; service worker solo cachea recursos y datos autorizados según Offline Architecture.

## 11. Backups, restauración y continuidad

Objetivos propuestos: RPO 15 min, RTO 4 h, SLO 99.9% mensual. No afirmar cumplimiento hasta contratar capacidades y medir simulacros. RPO mide pérdida temporal de datos centrales; RTO tiempo hasta restaurar servicio aceptable. Backups diarios solos no cumplen RPO 15 min. Contratar PITR o implementar base backup y archivado continuo WAL, con alerta de retraso. Copias cifradas fuera del dominio de fallo y cuenta principal, retención propuesta 30 días y copias mensuales según política legal aprobada. Incluir DB, identidades, objetos Storage, metadatos, configuración y claves recuperables bajo custodia separada. Un dump lógico no contiene necesariamente objetos ni configuración completa de Auth. Verificar checksums, restaurabilidad y acceso a claves; backup exitoso sin restore no es evidencia suficiente.

Runbook DR: declarar incidente y hora; detener escrituras si riesgo de corrupción; preservar logs, WAL y evidencia; elegir punto de recuperación autorizado; restaurar en entorno aislado; verificar esquema, roles, RLS, conteos por tenant, FKs, balances contables, stock, caja, pagos y CFDI; reconciliar eventos externos y operaciones offline posteriores al punto; evitar replay ciego; aprobar cambio de tráfico; monitorizar; registrar pérdida real y tiempo de recuperación. No restaurar sobre origen sin autorización. Ensayo trimestral y antes de cambios de alto riesgo; registrar RPO/RTO observados, discrepancias y acciones. Si no se alcanza objetivo, bloquear producción o aprobar explícitamente un objetivo revisado con comunicación comercial adecuada.

## 12. Observabilidad, capacidad y costos

Logs estructurados con requestId, release, tenant pseudonimizado, operación y duración; sin secretos ni datos sensibles. Métricas: p50/p95/p99, errores 5xx, saturación CPU/RAM/disco, conexiones DB, locks, replication/WAL lag, backlog, pagos inciertos, CFDI pendientes, conflictos offline, latencia KDS y backups. Trazas correlacionadas web-worker con muestreo; monitoreo sintético externo. Endpoints propuestos /health/live y /health/ready, sin detalles internos públicos; readiness verifica dependencias críticas con timeout, liveness no depende de proveedores externos. No reiniciar todo por fallo PAC. Alertas con responsable y escalamiento; umbrales iniciales a validar: disco 80% advertencia/90% crítico, conexiones 80%, error 5xx >1% durante 5 min, atraso outbox crítico >5 min, WAL >15 min. Pagos duplicados, fuga tenant o asiento desbalanceado: incidente inmediato aunque sea un solo caso.

Objetivos de Testing Specification: lecturas API p95 <=500 ms, comandos internos <=1 s, KDS <=2 s; medir bajo perfil aprobado, excluir latencia externa solo cuando se reporte por separado. Escalar por mediciones: optimizar consultas e índices, pool, paginación y reportes asíncronos antes de aumentar nodos; usar réplicas solo para lecturas tolerantes a retraso, nunca confirmar pagos desde réplica. Cachear recursos públicos y estáticos, no datos financieros sin aislamiento. Estimar costo mensual = web + worker + DB + PITR + storage + egreso + observabilidad + correo + dominios + soporte + redundancia + comisiones variables. Comparar MXN/USD con tipo de cambio fechado, impuestos y costo de operación humana. No presentar precios actuales sin cotización. Alertas presupuestarias 50/80/100% propuestas; nunca cortar pagos o backups automáticamente al alcanzar presupuesto. Revisar cuotas de despliegue, builds, conexiones, almacenamiento y tráfico antes de vender planes SaaS.

## 13. Runbooks operativos

| Incidente | Acción inmediata | Recuperación y evidencia |
|---|---|---|
| API caída | Confirmar alcance, detener rollout | Revisar salud, DB y release; rollback compatible; smoke |
| Pago incierto | Bloquear reintento ciego | Consultar PSP, conciliar referencia, auditar |
| PAC caído | Mantener venta, marcar fiscal pendiente | Consultar estado y reintentar idempotente |
| KDS atrasado | Mostrar estado degradado | Recuperar cursor/snapshot y comparar pedidos |
| Stock inconsistente | Bloquear ajuste automático | Conciliar ledger y movimientos; corrección autorizada |
| Dispositivo perdido | Revocar dispositivo/sesiones | Revisar operaciones pendientes, conciliación y auditoría |
| Fuga de datos | Contener acceso, preservar evidencia | Rotar secretos, investigar alcance y notificar según obligación |
| DB indisponible | Detener escrituras centrales | Failover/restore aprobado, validar integridad |
| Worker detenido | Alertar por edad de cola | Recuperar leases, reprocesar idempotente |
| Disco lleno | Detener crecimiento no esencial | Ampliar capacidad; no borrar ledger ni WAL requerido |
| Certificado vencido | Activar incidente TLS | Renovar, verificar cadena y automatización |
| Release defectuoso | Pausar cohortes | Revertir código compatible o reparar hacia adelante |

Severidades S0–S3 conforme Testing Specification. S0/S1 bloquean expansión y lanzamiento. Incident commander coordina, operador ejecuta, seguridad evalúa exposición, finanzas concilia, soporte comunica. Registrar hora UTC, impacto, responsables, decisiones, evidencias, recuperación y postmortem sin culpas. No divulgar datos de clientes en canales públicos. Definir contactos reales y tiempos de escalamiento antes del piloto.

## 14. Migración entre proveedores y rollback

Inventariar DB, extensiones, roles, identidades, objetos, secretos, webhooks, jobs, DNS, versiones y dependencias. Ensayar destino con datos sintéticos y luego copia autorizada cifrada; verificar compatibilidad de Auth (usuarios, hashes, MFA, sesiones), Storage y Realtime; si sesiones no son portables, planificar reautenticación. Mantener origen como único escritor hasta corte; replicación o export/import según volumen y RPO; congelar escrituras en ventana acordada, drenar jobs, sincronizar delta, comparar conteos y totales, cambiar webhooks/DNS, activar destino y observar. No permitir dos escritores independientes. Rollback antes de escrituras destino puede devolver tráfico al origen; después exige reconciliar delta y eventos externos, no simple cambio DNS. Conservar origen protegido y sin escrituras hasta aprobación de eliminación y retención. Documentar downtime real y compatibilidad de colas offline. No cambiar simultáneamente proveedor, esquema destructivo y versión mayor de API.

## 15. Checklist de lanzamiento y aceptación

Cada prueba requiere commit, ambiente, fecha UTC, ejecutor, resultado, evidencia y responsable. Estado inicial de todas: pendiente.

| ID | Prueba | Resultado esperado |
|---|---|---|
| DG-AT-01 | Ambientes aislados | Preview no alcanza DB ni secretos de producción |
| DG-AT-02 | Instalación limpia | Lockfile y build reproducibles |
| DG-AT-03 | RLS | Dos tenants no pueden leer ni mutar datos ajenos |
| DG-AT-04 | Credenciales | Rotación y revocación verificadas |
| DG-AT-05 | Migración limpia | Esquema creado desde cero |
| DG-AT-06 | Migración incremental | Datos y totales preservados |
| DG-AT-07 | Rollback código | Versión previa compatible con esquema |
| DG-AT-08 | Backup | Copia cifrada y checksum verificable |
| DG-AT-09 | Restore | RPO y RTO medidos |
| DG-AT-10 | Storage | Objetos y metadatos recuperados |
| DG-AT-11 | Auth | Identidades y permisos recuperados |
| DG-AT-12 | TLS | Certificado válido y renovación probada |
| DG-AT-13 | DNS | Dominio y redirecciones correctos |
| DG-AT-14 | Firewall | DB y administración no públicos |
| DG-AT-15 | Worker | Reinicio recupera leases sin duplicar efectos |
| DG-AT-16 | Outbox | Evento repetido no duplica venta |
| DG-AT-17 | PSP | Timeout conciliado sin doble cobro |
| DG-AT-18 | PAC | Timeout conciliado sin doble CFDI |
| DG-AT-19 | KDS | Reconexión recupera pedidos |
| DG-AT-20 | Offline | Actualización conserva operaciones pendientes |
| DG-AT-21 | Hardware | Impresora falla sin perder venta |
| DG-AT-22 | Carga | Latencias y saturación dentro de objetivos aprobados |
| DG-AT-23 | Alertas | Incidente sintético llega al responsable |
| DG-AT-24 | Logs | Sin secretos ni datos sensibles |
| DG-AT-25 | CI | PR no confiable sin secretos |
| DG-AT-26 | Promoción | Solo artefacto aprobado llega a producción |
| DG-AT-27 | SaaS | Cuotas y permisos no se eluden |
| DG-AT-28 | Migración proveedor | Corte ensayado sin dos escritores |
| DG-AT-29 | Conciliación | Caja, inventario y contabilidad consistentes |
| DG-AT-30 | Piloto | Operadores capacitados y aceptación firmada |

Go/no-go: aprobación de ingeniería, seguridad, producto y operación; validación fiscal y financiera cuando aplique; cero S0/S1 abiertos; pruebas obligatorias ejecutadas; backup restaurado; conciliación sin diferencias inexplicadas; soporte y privacidad listos. Piloto por cohortes con flags por tenant, sin sustituir autorización. Ventana de observación propuesta 24–72 h según volumen y riesgo, con revisión de métricas y conciliación diaria. No ampliar cohortes si hay incidentes críticos.

## 16. Entregables, decisiones y referencias

Entregables futuros: Dockerfiles web/worker, compose por topología, configuración proxy, scripts de bootstrap, workflows CI/release, esquema de variables, migraciones SQL, OpenAPI integral, dashboard de monitoreo, política de backup, runbooks ejecutables, inventario de infraestructura y registro de releases. Guardar ADR para proveedor/región, versiones, estrategia CI, secretos, retención, worker, límites y objetivos SLO. El siguiente documento AGENTS.md deberá exigir lectura de este anexo antes de modificar infraestructura.

| Decisión pendiente | Responsable propuesto | Bloquea |
|---|---|---|
| Proveedor, región y presupuesto | Producto/infraestructura | Compra y producción |
| Versiones Node, Next, pnpm, CLI | Ingeniería | Bootstrap reproducible |
| Plan PITR y retención | Infraestructura/privacidad | Piloto |
| PSP/PAC y credenciales sandbox | Finanzas/integraciones | Certificación |
| Dominio y correo | Operación | Lanzamiento |
| Perfil de carga y hardware | QA/producto | Certificación |
| Responsables y escalamiento | Operación | Producción |
| Portabilidad Auth/Storage | Ingeniería | Migración propia |

Referencias oficiales a verificar al implementar (no se ha comprobado su vigencia en esta entrega):
- https://nextjs.org/docs/app/guides/self-hosting
- https://vercel.com/docs/deployments
- https://vercel.com/docs/deployment-checks
- https://vercel.com/docs/cli
- https://supabase.com/changelog.md
- https://supabase.com/docs/guides/self-hosting/docker
- https://supabase.com/docs/guides/platform/backups
- https://supabase.com/docs/guides/api/securing-your-api
- https://docs.docker.com/compose/
- https://docs.github.com/en/actions/reference/security/secure-use
- https://www.postgresql.org/docs/current/continuous-archiving.html
- https://caddyserver.com/docs/

**Estado final:** documento normativo de planificación. No se ha inspeccionado un repositorio ejecutable, contratado infraestructura, probado comandos, desplegado servicios ni ejecutado las 30 pruebas. Los ejemplos, nombres de variables, umbrales, tamaños y decisiones de proveedor son propuestas sujetas a validación. Ningún agente debe convertir esta guía en autorización de producción.

## Revisión v1.1 — aplicación de fase 00

Estado: propuesta consolidada, pendiente de aprobación humana. Esta sección precisa el texto anterior en los puntos indicados; cualquier conflicto residual debe registrarse y resolverse antes de implementar la capacidad afectada.

H11/H14: topología, región, presupuesto y versiones siguen pendientes de aprobación. Verificar documentación vigente, restauración, capacidad y aislamiento antes de producción; SLO/RPO/RTO son objetivos no certificados. No habilitar despliegue automático ni usar credenciales reales en pruebas.
