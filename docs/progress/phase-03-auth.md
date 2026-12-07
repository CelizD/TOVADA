# Fase 03 · RD-03.01

- Base de integración `773d9ea3662fd0ff2399c78e0071e6ee4ed7d7ca` (FASE 02).
- Rama `feature/fase-3`. Modo implementar. Estado `implementing` hasta comprobar CI.
- Alcance FR-31, SEC-03 y SECX-030, 032–035, 039 para el flujo base de identidad.

La entrada desde la aplicación es `/auth`. Supabase Auth verifica la identidad y
gestiona las credenciales. La sesión se conserva con cookies HttpOnly y SameSite
Lax, Secure en HTTPS, y se revalida en el servidor. Cerrar sesión revoca la
sesión actual. La recuperación usa PKCE y un almacenamiento de sesión separado.
El enlace debe abrirse en el navegador que lo solicitó. Al cambiar la contraseña
se solicita revocación global de los tokens de refresco. Los JWT ya emitidos
pueden durar hasta su expiración. La revocación efectiva para operaciones
protegidas se valida en RD-03.03.

Para desarrollo, configurar `apps/web/.env.local` según `.env.example` con el
stack local de Supabase CLI 3.5.0. El entorno de prueba permite confirmación
automática y captura el correo en Mailpit. Un entorno alojado debe habilitar
verificación de correo y registrar la URL HTTPS exacta de `/auth/callback`.
Los mensajes públicos de recuperación son uniformes y el proveedor aplica sus
límites de solicitudes. La política de sesiones, MFA y límites por dispositivo
queda pendiente de los controles correspondientes de la fase.

CI usa `pnpm test:smoke auth.spec.ts` con Supabase y Mailpit locales. Comprueba
login válido e inválido, persistencia, logout, recuperación por correo, rechazo
de la contraseña anterior y uso único del enlace. Roles, permisos, alcance por
sucursal y AT-X12 quedan en RD-03.02–04. Este bloque no agrega migraciones.
