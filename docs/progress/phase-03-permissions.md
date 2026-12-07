# Fase 03 · RD-03.02

Base `465c22cfed521690e3cac44cd2104a650bae4c39` y [CI #51](https://github.com/CelizD/TOVADA/actions/runs/47733332022). Rama `feature/fase-3`. Trazabilidad FR-31, DB-05/06, SECX-010–018 y SECX-020–022.

La migración `20261207021447_branch_role_permissions.sql` incorpora el catálogo
de SECX-021 y los permisos de referencia de roles y sucursales. Los roles son
propios de cada empresa y cada permiso se concede explícitamente. Una asignación
de alcance sucursal requiere pertenecer a esa sucursal y respeta las claves
compuestas de empresa. Para retirar esa pertenencia primero se retiran sus
asignaciones de rol en la misma operación administrativa.

`api.has_permission(p_tenant_id, p_permission, p_branch_id)` devuelve una decisión
booleana para la identidad autenticada. Con sucursal evalúa su estado y la
visibilidad asignada. Un rol de empresa puede ampliar la visibilidad a todas
las sucursales activas de su empresa si se le concede `branches.read`.
Omitir sucursal consulta permisos concedidos a nivel empresa. Los comandos
sobre recursos de sucursal deben pasar la sucursal real del recurso.

RLS limita las lecturas subyacentes a asignaciones propias vigentes. La función
se ejecuta con los privilegios del llamante. Los roles administrativos, sus
asignaciones y el catálogo permanecen protegidos contra modificaciones de los
clientes. Los comandos administrativos tendrán que aplicar las reglas sobre
autoasignación, el último propietario y la auditoría antes de habilitar escrituras.
Cada comando de negocio también debe comprobar el recurso concreto, su
propietario, estación o concesión compartida y los requisitos de MFA y sesión
que correspondan. Una capacidad de empresa o sucursal por sí sola no sustituye
esas reglas.

CI reconstruye la base aislada con Supabase CLI 3.5.0. Las pruebas consultan la
Data API con dos identidades de Auth y comprueban permisos explícitos, separación
entre empresas, sucursal no asignada e inactiva, ausencia de escalada, acceso
anónimo denegado y cambio de rol con el JWT vigente. RD-03.03 y RD-03.04
conservan el alcance de revocación de sesión, MFA y auditoría.
