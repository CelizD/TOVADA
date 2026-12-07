# Fase 04 · RD-04.04

- Rama: `feature/fase-4`. Base: `171cb2fda429f60f502b7be9695a37f74b6f2499` ([CI #64](https://github.com/CelizD/TOVADA/actions/runs/47756164449)).
- Estado: verificado en [CI #65](https://github.com/CelizD/TOVADA/actions/runs/47757764251). Alcance incremental de FR-39 y FR-40, AT-40, BRD-008/109/110 y SECX-077–079.

Cada cambio efectivo de moneda de operación, zona horaria o corte local de una sucursal agrega un evento `branch.settings.update` en `ops.audit_events` dentro de la misma transacción. El registro incluye empresa, sucursal, recurso, actor, sesión o usuario de base de datos, timestamp del servidor, identificador de solicitud, resultado y motivo `operating_settings_adjustment`. El motivo es un código generado por el sistema. No se captura texto libre.

El evento conserva la versión anterior y la nueva de la fila y, para cada valor modificado, sus valores anterior y posterior. La lista de campos permitidos excluye direcciones, datos de perfil y otros parámetros. Las zonas horarias ajenas al catálogo de PostgreSQL se redactan. Si falla la inserción del evento, se revierte el cambio de configuración. Los guardados con versión anterior o sin cambios efectivos no agregan eventos de configuración.

La migración añade una columna opcional al historial y un trigger que reutiliza los controles append-only y el rol de configuración de sucursales. Los eventos previos se conservan. El historial permanece en el esquema privado `ops`. Las pruebas ejercitan el RPC con una identidad Auth y verifican metadatos, cambios exactos, redacción, permisos y rollback. El CI agrega un resumen sin valores de negocio a su artefacto de seguridad.
