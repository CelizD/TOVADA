# Fase 03 · RD-03.04

Base `e5770d4b3a6b5d58a5f52a60fc2f089f0a64429a` validada en [CI #54](https://github.com/CelizD/TOVADA/actions/runs/47736592673). Rama `feature/fase-3`. Alcance FR-31, AT-X12, SECX-017, SECX-077–079 y controles ST-05, ST-07, ST-08, ST-12, ST-13 y ST-19 aplicables a identidad.

La migración incorpora `ops.audit_events` con acceso restringido y registro
transaccional de cambios de autorización. Conserva el actor, la sesión, la
empresa, el resultado y los identificadores necesarios. Registra sólo campos
de autorización seleccionados. La tabla impide UPDATE, DELETE y TRUNCATE y
el rol de registro de cambios no inicia sesión ni puede leer la tabla.
La administración de infraestructura conserva sus facultades de DDL.

`api.my_role_assignments` consulta únicamente asignaciones propias en el
alcance autorizado. Registra el resultado para intentos de miembros activos
en su empresa, incluso una denegación por sucursal o permiso. Una empresa
ajena o una sesión inválida recibe una respuesta vacía uniforme. El identificador
de sucursal solicitado en un rechazo se distingue de una sucursal autorizada.

AT-X12 ejecuta la misma operación con el mismo JWT antes y después de retirar
`roles.read`. Comprueba que la lectura posterior se deniega, que un permiso
independiente sigue activo y que la otra empresa mantiene su acceso. La prueba
verifica el orden de los tres eventos, la identidad de sesión, la denegación
de consultas directas de auditoría y la ausencia de eventos para un cambio
revertido. CI guarda un resumen sin tokens ni datos personales en
`security-evidence/authorization-audit.json`.

Resultado PASS en [CI #55](https://github.com/CelizD/TOVADA/actions/runs/47737898031),
commit `241998fadb3616d973c9243576a558ef95b7f6c0`. El runner verificó el SHA256
de la evidencia antes de publicar el artefacto.

La exportación a un destino independiente, la retención y los escenarios
de módulos de negocio requieren sus propios controles de operación.
