# Fase 04 · RD-04.01

- Modo implementar. Rama `feature/fase-4`.
- Base `f6611d02d017c822822180e7ed5dfb3193bfcfc2`, validada en [CI #58](https://github.com/CelizD/TOVADA/actions/runs/47739795985).
- Alcance parcial de FR-32 y FR-39, invariantes BR-01 y BRD-111, aislamiento y controles SECX-010–018.

Desde la cuenta autenticada se puede abrir `/onboarding` y registrar empresa,
identificador y primera sucursal. El usuario elige moneda base, zona IANA y
hora de corte. El comando usa `es-MX` como idioma inicial y hereda la moneda
base en la sucursal. La configuración fiscal, la edición de estos valores y
las invitaciones quedan fuera de este bloque.

El RPC de Data API `api.onboard_company` recibe una clave UUID de idempotencia,
los datos de la empresa y los de la primera sucursal. Deriva la identidad del
JWT verificado, comprueba la sesión vigente y exige AAL2 cuando la cuenta
tiene un factor verificado. El comando privado usa un rol sin login, con
permisos limitados y RLS. La transacción crea empresa, sucursal, propietario,
asignaciones, permisos iniciales y evento de auditoría. No puede asignar
roles en una empresa existente.

Dos solicitudes concurrentes de la misma identidad con igual clave y datos
devuelven el mismo resultado. Reusar la clave con otro contenido o intentar
un identificador ocupado devuelve conflicto. La clave pertenece al actor
porque todavía no existe un tenant al iniciar el alta.

La prueba de navegador y Data API usa dos identidades reales de un Supabase
desechable. Comprueba alta, rol propietario, acceso a la sucursal, reintentos,
entrada inválida, conflictos y aislamiento. Las migraciones se reproducen
desde cero en CI. Una prueba SQL induce un fallo tardío y verifica que el alta
no deja empresa, comprobante ni auditoría parcial. Producción queda fuera del alcance.
