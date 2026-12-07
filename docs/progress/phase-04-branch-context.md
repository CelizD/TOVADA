# Fase 04 · RD-04.03

- Rama: `feature/fase-4`. Base: `e1465641e733b4c517c705d7c6fb28821bb179eb` ([CI #61](https://github.com/CelizD/TOVADA/actions/runs/47751532935)).
- Alcance: selector de empresa y sucursal, FR-32, AT-32 para el selector, BRD-093 y SECX-010–018.
- Estado: implementación enviada a validación en CI.

En **Mi cuenta → Elegir empresa y sucursal**, el usuario puede elegir entre las empresas con sucursales disponibles y confirmar la sucursal. Cambiar la empresa en el formulario restablece la sucursal propuesta. Configuración de sucursales filtra por la selección vigente. Una sesión que todavía no ha hecho una selección puede consultar su lista de sucursales autorizadas en Configuración.

La vista `api.my_branch_contexts` expone solo identificadores y etiquetas mediante las proyecciones existentes, con RLS y una sesión activa. Se reutilizan los alcances vigentes de asignación a sucursal y permiso de lectura de sucursales a nivel empresa. El servidor valida el par completo antes de guardar y vuelve a resolverlo al usarlo. La selección queda en una cookie HttpOnly ligada al `session_id` verificado. El inicio y el cierre de sesión limpian la selección. Una membresía revocada, una sucursal archivada o la pérdida de permiso invalidan un contexto que deje de estar autorizado. Los controles de cada comando siguen gobernando el acceso y la escritura.

La migración agrega una vista y su permiso de lectura para sesiones autenticadas. El CI valida con Supabase desechable el aislamiento entre empresas, la sucursal no asignada, el par inconsistente, la revocación, el cambio desde el navegador, la persistencia al recargar, la configuración filtrada y el aislamiento entre sesiones. Los cambios de configuración auditados corresponden a RD-04.04.
