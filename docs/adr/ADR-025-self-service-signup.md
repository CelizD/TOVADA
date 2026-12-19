# ADR-025 — Registro de cuentas con confirmación por correo, cerrado por defecto

- ID: ADR-025
- Fecha: 2026-12-19
- Estado: **proposed**. El propietario pidió la pantalla («Ambas cosas», 2026-12-19) pero no revisó el diseño; se registra como propuesta y se activa solo con una variable explícita. **Falta la aprobación del propietario y del técnico** antes de habilitarlo con negocios reales.
- Aprobador: pendiente (propietario y técnico)
- Relacionados: AGENTS.md §6 (seguridad), §8; SECX de autenticación; `apps/web/src/app/auth/*`

## Contexto
La aplicación solo permitía iniciar sesión; las cuentas se creaban a mano en el panel de Supabase. Para el piloto se pidió una pantalla de «Crear cuenta». Abrir el registro permite que cualquier persona cree una cuenta y, después, una empresa, así que es una decisión de seguridad y de negocio.

## Alternativas
1. Mantener altas manuales (sin cambio de código).
2. Registro abierto siempre activo.
3. **Registro con confirmación por correo, cerrado por defecto y activable con `TAVORA_SIGNUP_ENABLED=true`.**
4. Solo invitaciones por rol (requiere más trabajo; fase 03/04).

## Decisión propuesta
Alternativa 3.
- Sin la variable (o con cualquier valor distinto de `true`) la pantalla `/auth/registro` informa que está cerrado y la acción del servidor rechaza el alta.
- Contraseña de 12 a 72 caracteres (la misma regla que la recuperación) y confirmación idéntica.
- La respuesta es la misma exista o no el correo, para no revelar cuentas.
- El registro nunca deja una sesión abierta: si Supabase devuelve sesión (confirmación desactivada) se cierra localmente. El inicio de sesión ya exige correo confirmado.
- El enlace de confirmación usa `/auth/callback?flow=signup`, descarta la sesión temporal y lleva a `/auth?status=confirmed`.
- La confirmación por correo la impone la configuración del proyecto de Supabase (no el código): debe estar activa en el hosted y los límites del correo integrado son bajos; se recomienda SMTP propio.

## Consecuencias
- Cualquiera con el registro abierto puede crear cuenta y empresa: no se debe abrir con datos reales sin captcha o limitación de tasa (no incluidos aquí).
- El stack local de CI tiene la confirmación desactivada, así que la prueba E2E verifica validación, respuesta uniforme y entrada con la cuenta creada, **pero no el enlace de confirmación**, que queda NO EJECUTADO en CI y debe probarse a mano en el ambiente alojado.

## Riesgos
Abuso del registro (spam de correos y de empresas), agotamiento del límite de correo, y correos de confirmación que no llegan. Mitigación pendiente: captcha de Supabase, límite de tasa y SMTP propio.
