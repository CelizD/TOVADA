# Runbook de staging y ensayos del piloto

- Fecha UTC: 2026-12-15
- Rama y commit base: `ccr-f5e32433-j9qjqt`, sobre `main` 7c9094d
- Modo: PLAN (guía preparada en local; **nada de esto se ha ejecutado contra un ambiente remoto**)
- Estado: **propuesta**. Cada paso remoto exige la autorización específica de [pilot-launch-plan.md](pilot-launch-plan.md) §5 y §7.
- Referencias: Deployment Guide §04, §05, §07, §11 y §15; AGENTS.md §6 y §12; `supabase/migrations/README.md`.

## 0. Reglas antes de tocar un ambiente remoto
1. Nombrar el destino por escrito (proyecto de Supabase, equipo y proyecto de Vercel, ambiente) y que el propietario lo confirme. Una autorización para **staging** no cubre el ambiente del piloto.
2. Verificar el destino antes de cada comando: el nombre del proyecto vinculado y la región deben coincidir con lo autorizado. Si no coinciden, parar.
3. Ningún token ni contraseña va en argumentos de línea de comandos, commits, logs ni capturas. Usar variables de entorno de un secreto protegido o el canal seguro de credenciales.
4. Respaldo restaurable **antes** de aplicar migraciones. Sin respaldo comprobado no se aplica nada.
5. Prohibido en esta etapa: `DROP`, `TRUNCATE`, `db reset` remoto, restaurar sobre el origen, y cualquier comando que no sea el listado aquí.

## 1. Configuración de la aplicación
Variables de `apps/web` (de `.env.example`): `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `TAVORA_AUTH_ORIGIN` (origen público HTTPS del ambiente) y `TAVORA_ORDER_CURSOR_SECRET` (secreto aleatorio por ambiente; por ejemplo `openssl rand -hex 32`, distinto en staging y en el piloto).
- Solo la clave **publicable** va en la aplicación. La clave de servicio no se configura en la web.
- Ninguna variable con credenciales lleva el prefijo `NEXT_PUBLIC` (el código no usa ninguno).
- La imagen del contenedor escucha en el puerto 3000, corre como usuario 1000 y expone `/api/v1/health` para la comprobación de salud.
- Auth: `TAVORA_AUTH_ORIGIN` debe coincidir con el origen real; la protección de `Origin` de las mutaciones depende de ello.

## 2. Aplicar las migraciones solo en staging
El historial son **47 migraciones** versionadas en `supabase/migrations`. CI las reproduce desde cero sobre Supabase local en cada PR, pero **no** se han aplicado a un entorno alojado.

Diferencias a verificar en el entorno alojado (no se pueden probar en CI):
- `supabase/config.jsonc` solo expone el esquema `api` en la API de datos; la exposición de esquemas del proyecto alojado se configura aparte. Confirmar en el panel del proyecto que **solo `api`** esté expuesto, y comprobarlo con una petición anónima.
- El rol `postgres` del servicio alojado no es superusuario: las migraciones usan `GRANT <rol> TO postgres` y roles de escritura `NOLOGIN` (probado en CI con la misma restricción, no en el servicio real).
- Extensiones, límites de conexiones y región según el plan contratado.

Pasos, con la CLI fijada en la versión del historial (3.5.0, revisar su documentación vigente antes de usar cualquier opción):
1. Comprobar el destino: `supabase projects list` y el proyecto enlazado deben ser el de **staging** autorizado.
2. Respaldo previo (sección 4) con suma de verificación registrada.
3. Simulación: `supabase db push --dry-run` y revisar que la lista de migraciones pendientes sea exactamente la esperada y en orden.
4. Aplicar: `supabase db push` (solo si 1 a 3 pasan).
5. Verificar: `supabase migration list` sin diferencias local/remoto; consultas de solo lectura de conteo de tablas por esquema, políticas RLS por tabla y roles creados; petición anónima a la API que no devuelva datos de dominio.
6. Registrar fecha UTC, commit, ambiente, ejecutor y resultado (plantilla en la sección 6).

**Reversa.** No se editan migraciones aplicadas. Si falla a mitad: detener, no repetir a ciegas, conservar la salida redactada, y decidir entre migración correctiva hacia adelante o restauración desde el respaldo **en un entorno aislado**. Revertir el código de la aplicación no revierte los datos.

## 3. Humo funcional y aislamiento (día 17, tenant técnico)
Los E2E de CI usan una base aislada, conexión directa y un buzón de correo local, así que **no** se pueden apuntar a staging. El humo en staging es manual, con datos sintéticos y un tenant técnico:
1. Alta de empresa y de sucursal; confirmar que el selector de sucursal funciona.
2. Alta de dos usuarios con roles distintos (propietario y cajero).
3. Catálogo: producto, variante y precio publicados.
4. POS: borrador, confirmar pedido (folio y reserva), cobro en **efectivo**, ticket.
5. Caja: abrir turno, cobrar, devolución de efectivo con su aprobación, cerrar y conciliar.
6. KDS: el pedido aparece, pasa a preparación y listo.
7. Inventario: entrada, conteo, ajuste con aprobación de otra persona; receta publicada y una producción.
8. Mesas y reservaciones: abrir y cerrar una sesión de mesa.
9. **Aislamiento entre dos inquilinos (DG-AT-03):** crear un segundo tenant con su propio usuario; con la sesión del segundo, intentar leer y mutar (por API y por identificador conocido) pedidos, almacenes y recetas del primero. Resultado esperado: 404 o lista vacía, sin diferencias de forma entre «no existe» y «es ajeno». Una prueba con la clave de servicio **no** demuestra aislamiento.
10. Revisar que los logs del hosting no contengan secretos ni datos personales (DG-AT-24).

## 4. Respaldo y restauración (DG-AT-08 y DG-AT-09)
Se ensaya **antes** de aplicar migraciones y otra vez con datos del humo:
1. Confirmar qué respaldos ofrece el plan (diarios, PITR). Un respaldo diario no cumple RPO 15 min; el RPO y el RTO objetivo son metas, no garantías.
2. Generar un volcado cifrado o protegido del staging con `pg_dump --format=custom` (por conexión autorizada, sin imprimir la cadena de conexión) y registrar su `sha256sum`. El volcado vive fuera del repositorio.
3. Restaurar en un proyecto o base **aislada y distinta** del origen (nunca sobre el origen), con `pg_restore --exit-on-error --single-transaction`.
4. Comparar origen y restauración como lo hace `scripts/check-phase02-restore.sh` en CI: esquema completo (incluidos ACL, políticas y restricciones) y filas de identidad, más conteos por tenant, claves foráneas, saldos de stock, caja y libro de movimientos.
5. Medir el tiempo de la restauración (RTO observado) y el desfase de datos (RPO observado) y registrarlos tal cual, aunque queden fuera del objetivo.
6. Auth y Storage: confirmar si la restauración recupera identidades y objetos; si no, anotarlo como brecha (DG-AT-10 y DG-AT-11).

## 5. Puertas del piloto y estado actual
| Puerta | Estado |
|---|---|
| DG-AT-02 instalación limpia, DG-AT-05 migración limpia | Verificado en CI de forma repetida; no en un entorno alojado |
| DG-AT-01, 03, 04, 06, 07, 08, 09, 14, 16, 19, 24, 29, 30 | **NO EJECUTADO** (esperan staging y el negocio del piloto) |
| DG-AT-17, 18, 20, 21, 22, 27 | Fuera del piloto (cobros con PSP, CFDI, offline, hardware, carga, SaaS) |

## 6. Plantilla de evidencia
```
- Prueba / paso:
- Fecha UTC:
- Commit y ambiente (nombre del proyecto):
- Ejecutor:
- Comando o acción (sin secretos):
- Resultado:
- Evidencia redactada (ruta):
- Responsable:
```

## 7. Pendiente
- Autorizaciones, identificadores y plan de restauración del propietario (ver el plan de lanzamiento).
- Ejecutar las secciones 2 a 4 solo después, y registrar el resultado real; si un paso falla se informa como falla, no se adapta el criterio.
