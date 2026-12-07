# Fase 03 · RD-03.03

Rama `feature/fase-3`. Base `cac06e285d485ffd3ec378150c0bff8c8388a701` validada por [CI #52](https://github.com/CelizD/TOVADA/actions/runs/47734613371).
Trazabilidad SECX-031, SECX-034–036 y ST-19.

En `/auth` se configura una aplicación TOTP y se confirma con un código de
seis dígitos. Las cuentas con un autenticador verificado ven el desafío al
volver a iniciar sesión. Los permisos sensibles del catálogo requieren AAL2
también en la Data API. La comprobación usa el nivel firmado por Supabase y
los permisos vigentes. MFA general para propietarios y administradores de
empresa sigue sujeto a la política de ADR-009. Los futuros accesos de
administración y soporte de plataforma requieren MFA obligatorio.

La aplicación permite cerrar la sesión actual o todas las sesiones propias.
La recuperación de contraseña aplica revocación global. Las proyecciones de
identidad y el evaluador de permisos verifican el registro vigente de la sesión
por usuario e ID en `auth.sessions`. La vista privada usa los permisos de su
propietario sobre la tabla protegida por Supabase y proyecta únicamente un
booleano derivado del JWT del llamante. La revocación corta el
acceso a esas superficies aunque el JWT conserve su fecha de expiración.

La prueba SQL/HTTP comprueba la denegación AAL1 para un permiso sensible
concedido y el rechazo del mismo JWT tras revocar una sesión. Playwright
comprueba alta TOTP, desafío posterior y cierre global con sesiones paralelas.
Recuperación de un autenticador perdido, auditoría operativa y las políticas
de duración e inactividad necesitan su validación antes de producción.
